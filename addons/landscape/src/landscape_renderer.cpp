#include "landscape_renderer.h"

#include <godot_cpp/classes/display_server.hpp>
#include <godot_cpp/classes/rendering_server.hpp>

#include <cmath>
#include <cstring>

using namespace godot;

namespace {
const char *MAP_PARAMS[] = { "height_map", "weight_map_0", "weight_map_1", "hole_map" };
const int MAP_CHANNELS[] = { LandscapeData::CHANNEL_HEIGHT, LandscapeData::CHANNEL_WEIGHT, LandscapeData::CHANNEL_WEIGHT, LandscapeData::CHANNEL_HOLE };
} // namespace

void LandscapeRenderer::clear() {
	RenderingServer *rs = RenderingServer::get_singleton();
	if (rs == nullptr) {
		return;
	}
	for (Component &c : components) {
		if (c.instance.is_valid()) {
			rs->free_rid(c.instance);
		}
	}
	components.clear();
	for (const RID &mesh : meshes) {
		rs->free_rid(mesh);
	}
	meshes.clear();
	if (material.is_valid()) {
		rs->free_rid(material);
		material = RID();
	}
	for (int m = 0; m < MAP_COUNT; m++) {
		if (maps[m].is_valid()) {
			rs->free_rid(maps[m]);
			maps[m] = RID();
		}
		uploaded[m].clear();
	}
	data.unref();
	any_dirty = false;
}

// A layer holds the component's vertices plus one vertex around them, so normals
// and filtering at the border see the neighbour.
Ref<Image> LandscapeRenderer::build_layer(int p_index, Map p_map) {
	const int size = quads + 3;
	const int pixel = p_map == MAP_HOLE ? 1 : 4;
	const Vector2i last = grid * quads;
	const int64_t stride = last.x + 1;
	const Vector2i origin = Vector2i(p_index % grid.x, p_index / grid.x) * quads - Vector2i(1, 1);
	PackedByteArray bytes;
	bytes.resize(int64_t(size) * size * pixel);
	uint8_t *dst = bytes.ptrw();
	const float *heights = data->heights_ptr();
	const uint8_t *weights = data->weights_ptr();
	const uint8_t *holes = data->holes_ptr();
	float low = INFINITY, high = -INFINITY;
	for (int z = 0; z < size; z++) {
		const int64_t row = int64_t(CLAMP(origin.y + z, 0, last.y)) * stride;
		for (int x = 0; x < size; x++) {
			const int64_t v = row + CLAMP(origin.x + x, 0, last.x);
			switch (p_map) {
				case MAP_HEIGHT:
					memcpy(dst, heights + v, 4);
					low = MIN(low, heights[v]);
					high = MAX(high, heights[v]);
					break;
				case MAP_WEIGHT0:
					memcpy(dst, weights + v * LandscapeData::MAX_LAYERS, 4);
					break;
				case MAP_WEIGHT1:
					memcpy(dst, weights + v * LandscapeData::MAX_LAYERS + 4, 4);
					break;
				default:
					*dst = holes[v] ? 255 : 0;
			}
			dst += pixel;
		}
	}
	if (p_map == MAP_HEIGHT) {
		components[p_index].min_height = low;
		components[p_index].max_height = high;
	}
	const Image::Format format = p_map == MAP_HEIGHT ? Image::FORMAT_RF : (p_map == MAP_HOLE ? Image::FORMAT_R8 : Image::FORMAT_RGBA8);
	return Image::create_from_data(size, size, false, format, bytes);
}

// Grid lines at multiples of 2^lod plus the last one: component sizes are one less
// than a power of two, so they do not halve evenly.
RID LandscapeRenderer::build_mesh(int p_lod) const {
	std::vector<int> lines;
	for (int i = 0; i < quads; i += 1 << p_lod) {
		lines.push_back(i);
	}
	lines.push_back(quads);
	const int n = int(lines.size());
	PackedVector3Array vertices;
	vertices.resize(n * n);
	Vector3 *v = vertices.ptrw();
	for (int z = 0; z < n; z++) {
		for (int x = 0; x < n; x++) {
			*v++ = Vector3(lines[x], 0, lines[z]);
		}
	}
	PackedInt32Array indices;
	indices.resize((n - 1) * (n - 1) * 6);
	int32_t *i = indices.ptrw();
	for (int z = 0; z < n - 1; z++) {
		for (int x = 0; x < n - 1; x++) {
			const int a = z * n + x;
			for (int k : { a, a + 1, a + n + 1, a, a + n + 1, a + n }) {
				*i++ = k;
			}
		}
	}
	Array arrays;
	arrays.resize(RenderingServer::ARRAY_MAX);
	arrays[RenderingServer::ARRAY_VERTEX] = vertices;
	arrays[RenderingServer::ARRAY_INDEX] = indices;
	RenderingServer *rs = RenderingServer::get_singleton();
	const RID mesh = rs->mesh_create();
	rs->mesh_add_surface_from_arrays(mesh, RenderingServer::PRIMITIVE_TRIANGLES, arrays);
	return mesh;
}

void LandscapeRenderer::build(const Ref<LandscapeData> &p_data, const RID &p_scenario, const Transform3D &p_transform, bool p_visible) {
	clear();
	if (p_data.is_null() || !p_data->is_valid()) {
		return;
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	data = p_data;
	quads = data->get_component_quads();
	grid = data->get_components();
	spacing = data->get_vertex_spacing();
	components.resize(size_t(grid.x) * grid.y);
	const bool headless = DisplayServer::get_singleton()->get_name() == "headless";

	material = rs->material_create();
	for (int m = 0; m < MAP_COUNT; m++) {
		TypedArray<Image> layers;
		for (int i = 0; i < int(components.size()); i++) {
			const Ref<Image> layer = build_layer(i, Map(m));
			layers.push_back(layer);
			if (headless) {
				uploaded[m].push_back(layer);
			}
		}
		maps[m] = rs->texture_2d_layered_create(layers, RenderingServer::TEXTURE_LAYERED_2D_ARRAY);
		rs->material_set_param(material, MAP_PARAMS[m], maps[m]);
	}
	rs->material_set_param(material, "component_quads", quads);
	rs->material_set_param(material, "vertex_spacing", spacing);

	for (int lod = 0; (quads + 1) >> lod >= 2; lod++) {
		meshes.push_back(build_mesh(lod));
	}
	for (int i = 0; i < int(components.size()); i++) {
		const Vector2i c(i % grid.x, i / grid.x);
		if (!data->is_component_active(c)) {
			continue;
		}
		const RID instance = rs->instance_create();
		components[i].instance = instance;
		rs->instance_geometry_set_material_override(instance, material);
		rs->instance_geometry_set_shader_parameter(instance, "component_layer", i);
		rs->instance_geometry_set_shader_parameter(instance, "component_origin", Vector2(c * quads) * spacing);
		rs->instance_set_scenario(instance, p_scenario);
		rs->instance_set_transform(instance, p_transform);
		rs->instance_set_visible(instance, p_visible);
		rs->instance_set_base(instance, meshes[0]);
		components[i].lod = 0;
		update_aabb(i);
	}
}

void LandscapeRenderer::update_aabb(int p_index) {
	const Component &c = components[p_index];
	if (!c.instance.is_valid()) {
		return;
	}
	const float side = quads * spacing;
	const Vector3 from(p_index % grid.x * side, c.min_height - 0.01f, p_index / grid.x * side);
	RenderingServer::get_singleton()->instance_set_custom_aabb(c.instance, AABB(from, Vector3(side, c.max_height - c.min_height + 0.02f, side)));
}

void LandscapeRenderer::set_material(const Ref<LandscapeMaterial> &p_material, int p_lighting) {
	if (!material.is_valid()) {
		return;
	}
	Ref<LandscapeMaterial> source = p_material;
	if (source.is_null()) {
		source.instantiate();
	}
	shader = source->get_shader(p_lighting);
	if (shader.is_valid()) {
		RenderingServer::get_singleton()->material_set_shader(material, shader->get_rid());
	}
	source->apply_to(material);
}

void LandscapeRenderer::set_debug_layer(int p_layer) {
	if (material.is_valid()) {
		RenderingServer::get_singleton()->material_set_param(material, "debug_weight_layer", p_layer);
	}
}

void LandscapeRenderer::set_transform(const Transform3D &p_transform) {
	for (const Component &c : components) {
		if (c.instance.is_valid()) {
			RenderingServer::get_singleton()->instance_set_transform(c.instance, p_transform);
		}
	}
}

void LandscapeRenderer::set_visible(bool p_visible) {
	for (const Component &c : components) {
		if (c.instance.is_valid()) {
			RenderingServer::get_singleton()->instance_set_visible(c.instance, p_visible);
		}
	}
}

void LandscapeRenderer::mark_dirty(const Rect2i &p_rect, int p_channels) {
	if (components.empty()) {
		return;
	}
	const Rect2i range = data->component_range(p_rect.grow(1)); // The apron reaches one vertex further.
	for (int z = range.position.y; z < range.position.y + range.size.y; z++) {
		for (int x = range.position.x; x < range.position.x + range.size.x; x++) {
			components[size_t(z) * grid.x + x].dirty |= p_channels;
		}
	}
	any_dirty = true;
}

void LandscapeRenderer::flush() {
	if (!any_dirty) {
		return;
	}
	any_dirty = false;
	for (int i = 0; i < int(components.size()); i++) {
		const int dirty = components[i].dirty;
		if (dirty == 0) {
			continue;
		}
		components[i].dirty = 0;
		for (int m = 0; m < MAP_COUNT; m++) {
			if ((dirty & MAP_CHANNELS[m]) == 0) {
				continue;
			}
			const Ref<Image> layer = build_layer(i, Map(m));
			RenderingServer::get_singleton()->texture_2d_update(maps[m], layer, i);
			if (!uploaded[m].empty()) {
				uploaded[m][i] = layer;
			}
		}
		if (dirty & LandscapeData::CHANNEL_HEIGHT) {
			update_aabb(i);
		}
	}
}

// Must match lod_level() in the shader. The camera height is measured from the
// ground below it, so high terrain is not treated as far away.
void LandscapeRenderer::update_lod(const Vector3 &p_local_camera, float p_base_distance, int p_levels) {
	if (components.empty()) {
		return;
	}
	RenderingServer *rs = RenderingServer::get_singleton();
	const float ground = data->clamped_height(Vector2(p_local_camera.x, p_local_camera.z));
	const Vector3 camera(p_local_camera.x, MAX(p_local_camera.y - ground, 0.0f), p_local_camera.z);
	const float base = MAX(p_base_distance, spacing * 8.0f);
	const int top = CLAMP(p_levels, 1, int(meshes.size())) - 1;
	rs->material_set_param(material, "lod_camera", camera);
	rs->material_set_param(material, "lod_base", base);
	rs->material_set_param(material, "lod_max", float(top));
	PackedVector4Array areas;
	areas.resize(MAX_FINE_AREAS);
	for (int i = 0; i < int(fine_areas.size()); i++) {
		const Rect2 &r = fine_areas[i];
		areas.set(i, Vector4(r.position.x, r.position.y, r.position.x + r.size.x, r.position.y + r.size.y));
	}
	rs->material_set_param(material, "fine_areas", areas);
	rs->material_set_param(material, "fine_area_count", int(fine_areas.size()));
	const float side = quads * spacing;
	for (int i = 0; i < int(components.size()); i++) {
		Component &c = components[i];
		if (!c.instance.is_valid()) {
			continue;
		}
		const float x0 = i % grid.x * side, z0 = i / grid.x * side;
		const float dx = MAX(MAX(x0 - camera.x, camera.x - x0 - side), 0.0f);
		const float dz = MAX(MAX(z0 - camera.z, camera.z - z0 - side), 0.0f);
		const float distance = std::sqrt(dx * dx + dz * dz + camera.y * camera.y) / base;
		float level = distance < 1.0f ? distance : 1.0f + std::log2(distance);
		for (const Rect2 &r : fine_areas) {
			const float ax = MAX(MAX(x0 - r.position.x - r.size.x, r.position.x - x0 - side), 0.0f);
			const float az = MAX(MAX(z0 - r.position.y - r.size.y, r.position.y - z0 - side), 0.0f);
			level = MIN(level, std::log2(1.0f + std::sqrt(ax * ax + az * az) / (4.0f * spacing)));
		}
		// Rounded towards the finer mesh: a finer one can always show a coarser level.
		const int lod = CLAMP(int(std::floor(level - 0.01f)), 0, top);
		if (lod != c.lod) {
			c.lod = lod;
			rs->instance_set_base(c.instance, meshes[lod]);
		}
	}
}

Color LandscapeRenderer::get_layer_pixel(int p_channel, const Vector2i &p_component, const Vector2i &p_pixel) const {
	const int m = p_channel == LandscapeData::CHANNEL_HEIGHT ? MAP_HEIGHT : (p_channel == LandscapeData::CHANNEL_WEIGHT ? MAP_WEIGHT0 : MAP_HOLE);
	const int i = p_component.y * grid.x + p_component.x;
	ERR_FAIL_COND_V(i < 0 || i >= int(components.size()), Color());
	const Ref<Image> image = uploaded[m].empty() ? RenderingServer::get_singleton()->texture_2d_layer_get(maps[m], i) : uploaded[m][i];
	ERR_FAIL_COND_V(image.is_null(), Color());
	return image->get_pixelv(p_pixel);
}
