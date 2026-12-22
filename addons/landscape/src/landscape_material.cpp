#include "landscape_material.h"

#include "landscape_data.h"

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/project_settings.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/classes/resource_loader.hpp>
#include <godot_cpp/variant/callable_method_pointer.hpp>

using namespace godot;

namespace {
constexpr int MAX_TEXTURE_SIZE = 2048;
const char *SHADER_DIR = "res://addons/landscape/shaders/";
const char *RETRO_INCLUDE = "res://addons/ps_process/shaders/ps_surface.gdshaderinc";
// Same bands as ps_opaque_stepped.gdshader of ps_process.
const char *STEPPED_LIGHT = R"(
void light() {
	float ndl = clamp(dot(NORMAL, LIGHT), 0.0, 1.0);
	if (ps_light_steps > 0.0) {
		ndl = ceil(ndl * ps_light_steps) / ps_light_steps;
	}
	DIFFUSE_LIGHT += ndl * ATTENUATION * LIGHT_COLOR;
}
)";
Ref<Shader> retro_shaders[6]; // Shared by all materials; released with the module.

// Texture arrays need equal size, format and mipmaps. Matching images are used as
// they are, so compressed textures stay compressed.
Ref<Texture2DArray> pack_images(std::vector<Ref<Image>> &r_images) {
	if (r_images.empty()) {
		return Ref<Texture2DArray>();
	}
	bool same = true;
	Vector2i size;
	for (const Ref<Image> &image : r_images) {
		same = same && image->has_mipmaps() && image->get_size() == r_images[0]->get_size() && image->get_format() == r_images[0]->get_format();
		size = size.max(image->get_size());
	}
	size = size.min(Vector2i(MAX_TEXTURE_SIZE, MAX_TEXTURE_SIZE));
	TypedArray<Image> packed;
	for (const Ref<Image> &source : r_images) {
		Ref<Image> image = source;
		if (!same) {
			image = source->duplicate();
			if (image->is_compressed()) {
				ERR_FAIL_COND_V_MSG(image->decompress() != OK, Ref<Texture2DArray>(), "A landscape layer texture cannot be decompressed. Import all layer textures with the same size and compression.");
			}
			image->clear_mipmaps();
			image->convert(Image::FORMAT_RGBA8);
			if (image->get_size() != size) {
				image->resize(size.x, size.y, Image::INTERPOLATE_CUBIC);
			}
			image->generate_mipmaps();
		}
		packed.push_back(image);
	}
	Ref<Texture2DArray> array;
	array.instantiate();
	ERR_FAIL_COND_V(array->create_from_images(packed) != OK, Ref<Texture2DArray>());
	return array;
}
} // namespace

void LandscapeMaterial::set_layers(const TypedArray<LandscapeLayer> &p_layers) {
	const Callable changed = callable_mp(this, &LandscapeMaterial::on_layer_changed);
	for (int i = 0; i < layers.size(); i++) {
		const Ref<LandscapeLayer> layer = layers[i];
		if (layer.is_valid() && layer->is_connected("changed", changed)) {
			layer->disconnect("changed", changed);
		}
	}
	// A copy: the caller may go on editing its array.
	layers = p_layers.duplicate();
	if (layers.size() > LandscapeData::MAX_LAYERS) {
		ERR_PRINT("A landscape material holds at most 8 layers; the rest are dropped.");
		layers.resize(LandscapeData::MAX_LAYERS);
	}
	for (int i = 0; i < layers.size(); i++) {
		const Ref<LandscapeLayer> layer = layers[i];
		if (layer.is_valid() && !layer->is_connected("changed", changed)) {
			layer->connect("changed", changed);
		}
	}
	emit_changed();
}

void LandscapeMaterial::on_layer_changed() {
	emit_changed();
}

void LandscapeMaterial::set_base_color(const Color &p_color) {
	base_color = p_color;
	emit_changed();
}

void LandscapeMaterial::set_height_blend(float p_value) {
	height_blend = CLAMP(p_value, 0.0f, 1.0f);
	emit_changed();
}

void LandscapeMaterial::update_pack(Pack &r_pack, bool p_normal) const {
	std::vector<int64_t> key;
	for (int i = 0; i < layers.size(); i++) {
		const Ref<LandscapeLayer> layer = layers[i];
		const Ref<Texture2D> texture = layer.is_null() ? Ref<Texture2D>() : (p_normal ? layer->get_normal_roughness() : layer->get_albedo_height());
		key.push_back(texture.is_valid() ? int64_t(texture->get_instance_id()) : 0);
		key.push_back(texture.is_valid() ? layer->get_texture_version() : 0);
	}
	if (key == r_pack.key) {
		return;
	}
	r_pack.key = key;
	r_pack.slices.assign(layers.size(), -1);
	std::vector<Ref<Image>> images;
	for (int i = 0; i < layers.size(); i++) {
		if (key[i * 2] == 0) {
			continue;
		}
		const Ref<LandscapeLayer> layer = layers[i];
		const Ref<Image> image = (p_normal ? layer->get_normal_roughness() : layer->get_albedo_height())->get_image();
		if (image.is_valid() && !image->is_empty()) {
			r_pack.slices[i] = int(images.size());
			images.push_back(image);
		}
	}
	r_pack.array = pack_images(images);
	if (r_pack.array.is_null()) {
		r_pack.slices.assign(layers.size(), -1);
	}
}

Ref<Texture2DArray> LandscapeMaterial::get_albedo_array() const {
	update_pack(albedo, false);
	return albedo.array;
}

Ref<Texture2DArray> LandscapeMaterial::get_normal_array() const {
	update_pack(normal, true);
	return normal.array;
}

// The addon works without ps_process, so no file of it may refer to that addon.
// The shaders that follow its uniforms are put together here, when it is there.
Ref<Shader> LandscapeMaterial::get_retro_shader(int p_lighting, bool p_mesh_piece) {
	Ref<Shader> &shader = retro_shaders[p_lighting * 2 + (p_mesh_piece ? 1 : 0)];
	if (shader.is_valid()) {
		return shader;
	}
	String code = "shader_type spatial;\nrender_mode cull_back";
	code += p_lighting == LIGHTING_VERTEX ? ", vertex_lighting;\n" : ";\n";
	if (p_mesh_piece) {
		code += "#define LANDSCAPE_MESH\n";
	}
	// Its vertex() is replaced; only the snapping function and the uniforms are used.
	code += "#define LANDSCAPE_RETRO\n#define PS_CUSTOM_VERTEX\n";
	code += String("#include \"") + RETRO_INCLUDE + "\"\n";
	code += String("#include \"") + SHADER_DIR + "landscape_surface.gdshaderinc\"\n";
	if (p_lighting == LIGHTING_STEPPED) {
		code += STEPPED_LIGHT;
	}
	shader.instantiate();
	shader->set_name(String("landscape_retro_") + (p_mesh_piece ? "mesh_" : "") + itos(p_lighting));
	shader->set_code(code);
	return shader;
}

void LandscapeMaterial::clear_retro_shaders() {
	for (Ref<Shader> &shader : retro_shaders) {
		shader.unref();
	}
}

Ref<Shader> LandscapeMaterial::get_shader(int p_lighting, bool p_mesh_piece) const {
	ResourceLoader *loader = ResourceLoader::get_singleton();
	if (ProjectSettings::get_singleton()->has_setting("shader_globals/ps_snap_px") && loader->exists(RETRO_INCLUDE)) {
		return get_retro_shader(CLAMP(p_lighting, 0, 2), p_mesh_piece);
	}
	return loader->load(String(SHADER_DIR) + (p_mesh_piece ? "landscape_mesh.gdshader" : "landscape.gdshader"), "Shader");
}

void LandscapeMaterial::apply_to(const RID &p_material) const {
	RenderingServer *rs = RenderingServer::get_singleton();
	const Ref<Texture2DArray> albedo_array = get_albedo_array();
	const Ref<Texture2DArray> normal_array = get_normal_array();
	PackedInt32Array slices; // Pairs: albedo, normal.
	PackedFloat32Array tints, surfaces, rules, blends;
	for (int i = 0; i < LandscapeData::MAX_LAYERS; i++) {
		const bool used = i < layers.size();
		Ref<LandscapeLayer> layer = used ? Ref<LandscapeLayer>(layers[i]) : Ref<LandscapeLayer>();
		if (layer.is_null()) {
			layer.instantiate();
		}
		slices.push_back(used ? albedo.slices[i] : -1);
		slices.push_back(used ? normal.slices[i] : -1);
		const Color tint = layer->get_tint().srgb_to_linear();
		for (float v : { float(tint.r), float(tint.g), float(tint.b), 1.0f }) {
			tints.push_back(v);
		}
		for (float v : { 1.0f / layer->get_tile_size(), layer->is_triplanar() ? 1.0f : 0.0f, layer->get_roughness(), layer->is_normal_standard() ? 1.0f : 0.0f }) {
			surfaces.push_back(v);
		}
		const Vector2 slope = layer->get_auto_slope(), height = layer->get_auto_height();
		for (float v : { float(slope.x), float(slope.y), float(height.x), float(height.y) }) {
			rules.push_back(v);
		}
		blends.push_back(layer->get_auto_blend());
	}
	rs->material_set_param(p_material, "base_color", base_color);
	rs->material_set_param(p_material, "layer_count", int(layers.size()));
	rs->material_set_param(p_material, "height_blend", height_blend);
	rs->material_set_param(p_material, "layer_albedo", albedo_array.is_valid() ? Variant(albedo_array->get_rid()) : Variant());
	rs->material_set_param(p_material, "layer_normal", normal_array.is_valid() ? Variant(normal_array->get_rid()) : Variant());
	rs->material_set_param(p_material, "layer_slices", slices);
	rs->material_set_param(p_material, "layer_tint", tints);
	rs->material_set_param(p_material, "layer_surface", surfaces);
	rs->material_set_param(p_material, "layer_rules", rules);
	rs->material_set_param(p_material, "layer_auto_blend", blends);
}

void LandscapeMaterial::add_auto_weights(PackedFloat32Array &r_weights, float p_height, float p_normal_y) const {
	float rest = r_weights[0];
	for (int i = 1; i < layers.size(); i++) {
		const Ref<LandscapeLayer> layer = layers[i];
		if (layer.is_valid()) {
			const float share = rest * layer->get_auto_share(p_height, p_normal_y);
			r_weights[i] += share;
			rest -= share;
		}
	}
	r_weights[0] = rest;
}

void LandscapeMaterial::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_layers", "layers"), &LandscapeMaterial::set_layers);
	ClassDB::bind_method(D_METHOD("get_layers"), &LandscapeMaterial::get_layers);
	ClassDB::bind_method(D_METHOD("set_base_color", "color"), &LandscapeMaterial::set_base_color);
	ClassDB::bind_method(D_METHOD("get_base_color"), &LandscapeMaterial::get_base_color);
	ClassDB::bind_method(D_METHOD("set_height_blend", "value"), &LandscapeMaterial::set_height_blend);
	ClassDB::bind_method(D_METHOD("get_height_blend"), &LandscapeMaterial::get_height_blend);
	ClassDB::bind_method(D_METHOD("get_albedo_array"), &LandscapeMaterial::get_albedo_array);
	ClassDB::bind_method(D_METHOD("get_normal_array"), &LandscapeMaterial::get_normal_array);
	ClassDB::bind_method(D_METHOD("get_shader", "lighting", "mesh_piece"), &LandscapeMaterial::get_shader, DEFVAL(LIGHTING_PIXEL), DEFVAL(false));
	ClassDB::bind_method(D_METHOD("apply_to", "material"), &LandscapeMaterial::apply_to);
	ADD_PROPERTY(PropertyInfo(Variant::ARRAY, "layers", PROPERTY_HINT_ARRAY_TYPE, vformat("%d/%d:LandscapeLayer", Variant::OBJECT, PROPERTY_HINT_RESOURCE_TYPE)), "set_layers", "get_layers");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "height_blend", PROPERTY_HINT_RANGE, "0,1,0.01"), "set_height_blend", "get_height_blend");
	ADD_PROPERTY(PropertyInfo(Variant::COLOR, "base_color"), "set_base_color", "get_base_color");
	BIND_ENUM_CONSTANT(LIGHTING_PIXEL);
	BIND_ENUM_CONSTANT(LIGHTING_STEPPED);
	BIND_ENUM_CONSTANT(LIGHTING_VERTEX);
}
