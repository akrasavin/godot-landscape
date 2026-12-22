#include "landscape.h"

#include <godot_cpp/classes/camera3d.hpp>
#include <godot_cpp/classes/editor_interface.hpp>
#include <godot_cpp/classes/engine.hpp>
#include <godot_cpp/classes/navigation_server3d.hpp>
#include <godot_cpp/classes/scene_tree.hpp>
#include <godot_cpp/classes/sub_viewport.hpp>
#include <godot_cpp/classes/window.hpp>
#include <godot_cpp/classes/world3d.hpp>
#include <godot_cpp/variant/callable_method_pointer.hpp>

#include <cmath>
#include <limits>

using namespace godot;

RID *Landscape::nav_parser = nullptr;
int Landscape::nav_users = 0;

Landscape::Landscape() {
	set_notify_transform(true);
	set_process_internal(true);
	// The terrain shader draws the retro look itself; the converter must leave it alone.
	set_meta("ps_process_skip", true);
}

void Landscape::_notification(int p_what) {
	switch (p_what) {
		case NOTIFICATION_ENTER_WORLD:
			rebuild();
			break;
		case NOTIFICATION_EXIT_WORLD:
			renderer.clear();
			collision.clear();
			break;
		case NOTIFICATION_ENTER_TREE:
			if (nav_users++ == 0) {
				nav_parser = memnew(RID(NavigationServer3D::get_singleton()->source_geometry_parser_create()));
				NavigationServer3D::get_singleton()->source_geometry_parser_set_callback(*nav_parser, callable_mp_static(&Landscape::parse_navigation));
			}
			break;
		case NOTIFICATION_EXIT_TREE:
			if (--nav_users == 0) {
				NavigationServer3D::get_singleton()->free_rid(*nav_parser);
				memdelete(nav_parser);
				nav_parser = nullptr;
			}
			break;
		case NOTIFICATION_TRANSFORM_CHANGED:
			renderer.set_transform(get_global_transform());
			collision.set_transform(get_global_transform());
			break;
		case NOTIFICATION_VISIBILITY_CHANGED:
			renderer.set_visible(is_visible_in_tree());
			break;
		case NOTIFICATION_INTERNAL_PROCESS:
			process_frame();
			break;
	}
}

void Landscape::rebuild() {
	rebuild_queued = false;
	const Ref<World3D> world = get_world_3d();
	if (!is_inside_tree() || world.is_null()) {
		return;
	}
	renderer.build(data, world->get_scenario(), get_global_transform(), is_visible_in_tree());
	lighting = find_retro_lighting();
	apply_material();
	collision.build(data, world->get_space(), get_global_transform(), get_instance_id(), collision_layer, collision_mask);
}

void Landscape::process_frame() {
	if (rebuild_queued) {
		rebuild();
	}
	if (!renderer.is_built()) {
		return;
	}
	renderer.flush();
	const int wanted = find_retro_lighting();
	if (wanted != lighting) {
		lighting = wanted;
		apply_material();
	}
	Camera3D *camera = nullptr;
	if (Engine::get_singleton()->is_editor_hint()) {
		SubViewport *viewport = EditorInterface::get_singleton()->get_editor_viewport_3d(0);
		camera = viewport ? viewport->get_camera_3d() : nullptr;
	} else {
		camera = get_viewport()->get_camera_3d();
	}
	if (camera != nullptr) {
		renderer.update_lod(get_global_transform().affine_inverse().xform(camera->get_global_position()), lod_base_distance, lod_levels);
	}
}

void Landscape::set_data(const Ref<LandscapeData> &p_data) {
	if (data == p_data) {
		return;
	}
	const Callable changed = callable_mp(this, &Landscape::on_data_changed);
	const Callable region = callable_mp(this, &Landscape::on_region_changed);
	if (data.is_valid()) {
		data->disconnect("changed", changed);
		data->disconnect("region_changed", region);
	}
	data = p_data;
	if (data.is_valid()) {
		data->connect("changed", changed);
		data->connect("region_changed", region);
	}
	on_data_changed();
}

void Landscape::set_material(const Ref<LandscapeMaterial> &p_material) {
	if (material == p_material) {
		return;
	}
	const Callable changed = callable_mp(this, &Landscape::on_material_changed);
	if (material.is_valid()) {
		material->disconnect("changed", changed);
	}
	material = p_material;
	if (material.is_valid()) {
		material->connect("changed", changed);
	}
	on_material_changed();
}

void Landscape::on_data_changed() {
	rebuild_queued = true;
}

void Landscape::on_material_changed() {
	apply_material();
	emit_signal("material_changed");
}

void Landscape::apply_material() {
	if (data.is_valid() && material.is_valid()) {
		data->set_layer_count(material->get_layers().size());
	}
	renderer.set_material(material, lighting);
	renderer.set_debug_layer(debug_weight_layer);
}

void Landscape::set_fine_areas(const TypedArray<Rect2i> &p_areas) {
	ERR_FAIL_COND(data.is_null());
	if (p_areas.size() > LandscapeRenderer::MAX_FINE_AREAS) {
		WARN_PRINT_ONCE("More than 32 mesh pieces on one landscape: thin gaps can show around the others from far away.");
	}
	std::vector<Rect2> areas;
	for (int i = 0; i < MIN(int(p_areas.size()), LandscapeRenderer::MAX_FINE_AREAS); i++) {
		const Rect2i r = p_areas[i];
		areas.push_back(Rect2(Vector2(r.position) * data->get_vertex_spacing(), Vector2(r.size) * data->get_vertex_spacing()));
	}
	renderer.set_fine_areas(areas);
}

void Landscape::set_debug_weight_layer(int p_layer) {
	debug_weight_layer = p_layer;
	renderer.set_debug_layer(p_layer);
}

// The ps_process addon has a shader per lighting mode and no uniform for it, so
// the running style has to be asked.
int Landscape::find_retro_lighting() const {
	if (Engine::get_singleton()->is_editor_hint() || !is_inside_tree()) {
		return LandscapeMaterial::LIGHTING_PIXEL;
	}
	Node *manager = get_tree()->get_root()->get_node_or_null(NodePath("PSProcess"));
	if (manager == nullptr || !manager->has_method("get_shown_values")) {
		return LandscapeMaterial::LIGHTING_PIXEL;
	}
	const Dictionary look = manager->call("get_shown_values");
	return bool(look.get("materials", false)) ? int(look.get("lighting_mode", 0)) : 0;
}

void Landscape::on_region_changed(const Rect2i &p_rect, int p_channels) {
	// A queued rebuild uploads everything, and the grid may no longer match.
	if (!rebuild_queued) {
		renderer.mark_dirty(p_rect, p_channels);
	}
}

void Landscape::set_collision_layer(uint32_t p_value) {
	collision_layer = p_value;
	collision.set_layers(collision_layer, collision_mask);
}

void Landscape::set_collision_mask(uint32_t p_value) {
	collision_mask = p_value;
	collision.set_layers(collision_layer, collision_mask);
}

Vector2 Landscape::to_grid(const Vector3 &p_world) const {
	const Vector3 local = get_global_transform().affine_inverse().xform(p_world);
	return Vector2(local.x, local.z);
}

float Landscape::get_height(const Vector3 &p_world) const {
	const Vector2 local = to_grid(p_world);
	const float h = data.is_valid() ? data->sample_height(local) : std::numeric_limits<float>::quiet_NaN();
	return std::isnan(h) ? h : float(get_global_transform().xform(Vector3(local.x, h, local.y)).y);
}

Vector3 Landscape::get_normal(const Vector3 &p_world) const {
	if (data.is_null()) {
		return Vector3(0, 1, 0);
	}
	return get_global_transform().basis.xform(data->sample_normal(to_grid(p_world))).normalized();
}

PackedFloat32Array Landscape::get_layer_weights(const Vector3 &p_world) const {
	PackedFloat32Array out;
	Vector2i c;
	Vector2 f;
	if (data.is_null() || !data->find_cell(to_grid(p_world), c, f)) {
		return out;
	}
	out.resize(LandscapeData::MAX_LAYERS);
	for (int l = 0; l < LandscapeData::MAX_LAYERS; l++) {
		const float a = Math::lerp(float(data->get_weight(c.x, c.y, l)), float(data->get_weight(c.x + 1, c.y, l)), float(f.x));
		const float b = Math::lerp(float(data->get_weight(c.x, c.y + 1, l)), float(data->get_weight(c.x + 1, c.y + 1, l)), float(f.x));
		out[l] = Math::lerp(a, b, float(f.y)) / 255.0f;
	}
	if (material.is_valid()) {
		const Vector2 local = to_grid(p_world);
		material->add_auto_weights(out, data->sample_height(local, true), data->sample_normal(local).y);
	}
	return out;
}

Dictionary Landscape::raycast_terrain(const Vector3 &p_from, const Vector3 &p_direction, float p_max_distance, bool p_ignore_holes) const {
	Dictionary out;
	out["hit"] = false;
	out["position"] = Vector3();
	if (data.is_null() || !data->is_valid() || p_direction.is_zero_approx()) {
		return out;
	}
	const Transform3D inverse = get_global_transform().affine_inverse();
	const Vector3 from = inverse.xform(p_from);
	const Vector3 step = inverse.basis.xform(p_direction.normalized());
	// Only march where the ray is above the grid.
	const Vector2 size = Vector2(data->get_components() * data->get_component_quads()) * data->get_vertex_spacing();
	float t0 = 0.0f, t1 = p_max_distance;
	for (int axis = 0; axis < 2; axis++) {
		const float o = axis == 0 ? from.x : from.z;
		const float d = axis == 0 ? step.x : step.z;
		if (Math::abs(d) < 1e-6f) {
			if (o < 0.0f || o > size[axis]) {
				return out;
			}
			continue;
		}
		const float a = -o / d, b = (size[axis] - o) / d;
		t0 = MAX(t0, MIN(a, b));
		t1 = MIN(t1, MAX(a, b));
	}
	// Height of the ray above the ground; NAN where there is no ground.
	const auto gap = [&](float p_t) -> float {
		const Vector3 p = from + step * p_t;
		return p.y - data->sample_height(Vector2(p.x, p.z), p_ignore_holes);
	};
	const float flat = Vector2(step.x, step.z).length();
	// A steep ray crosses little ground per metre and can take longer steps.
	const float stride = data->get_vertex_spacing() * 0.5f / MAX(flat, 0.05f);
	float previous_t = t0;
	float previous = gap(t0);
	while (previous_t < t1) {
		const float t = MIN(previous_t + stride, t1);
		const float current = gap(t);
		if (previous >= 0.0f && current <= 0.0f) {
			float low = previous_t, high = t;
			for (int i = 0; i < 24; i++) {
				const float middle = (low + high) * 0.5f;
				(gap(middle) > 0.0f ? low : high) = middle;
			}
			out["hit"] = true;
			out["position"] = get_global_transform().xform(from + step * high);
			return out;
		}
		previous = current;
		previous_t = t;
	}
	return out;
}

Vector2 Landscape::world_to_vertex(const Vector3 &p_world) const {
	return data.is_valid() ? to_grid(p_world) / data->get_vertex_spacing() : Vector2();
}

Vector3 Landscape::vertex_to_world(const Vector2i &p_vertex) const {
	if (data.is_null()) {
		return get_global_position();
	}
	const float s = data->get_vertex_spacing();
	return get_global_transform().xform(Vector3(p_vertex.x * s, data->get_height(p_vertex.x, p_vertex.y), p_vertex.y * s));
}

void Landscape::rebuild_collision(const TypedArray<Vector2i> &p_components) {
	if (!is_inside_tree() || data.is_null()) {
		return;
	}
	if (p_components.is_empty() || rebuild_queued) {
		collision.build(data, get_world_3d()->get_space(), get_global_transform(), get_instance_id(), collision_layer, collision_mask);
		return;
	}
	for (int i = 0; i < p_components.size(); i++) {
		collision.rebuild_component(data, p_components[i]);
	}
}

void Landscape::parse_navigation(const Ref<NavigationMesh> &p_mesh, const Ref<NavigationMeshSourceGeometryData3D> &p_source, Node *p_node) {
	const Landscape *landscape = Object::cast_to<Landscape>(p_node);
	if (landscape == nullptr || landscape->data.is_null() || !landscape->data->is_valid()) {
		return;
	}
	const Vector2i grid = landscape->data->get_components();
	for (int z = 0; z < grid.y; z++) {
		for (int x = 0; x < grid.x; x++) {
			if (landscape->data->is_component_active(Vector2i(x, z))) {
				PackedVector3Array faces;
				LandscapeCollision::append_faces(landscape->data, Vector2i(x, z), faces);
				p_source->add_faces(faces, landscape->get_global_transform());
			}
		}
	}
}

Color Landscape::debug_get_layer_pixel(int p_channel, const Vector2i &p_component, const Vector2i &p_pixel) const {
	return renderer.get_layer_pixel(p_channel, p_component, p_pixel);
}

void Landscape::_bind_methods() {
	ClassDB::bind_method(D_METHOD("set_data", "data"), &Landscape::set_data);
	ClassDB::bind_method(D_METHOD("get_data"), &Landscape::get_data);
	ClassDB::bind_method(D_METHOD("set_material", "material"), &Landscape::set_material);
	ClassDB::bind_method(D_METHOD("get_material"), &Landscape::get_material);
	ClassDB::bind_method(D_METHOD("set_lod_levels", "levels"), &Landscape::set_lod_levels);
	ClassDB::bind_method(D_METHOD("get_lod_levels"), &Landscape::get_lod_levels);
	ClassDB::bind_method(D_METHOD("set_lod_base_distance", "distance"), &Landscape::set_lod_base_distance);
	ClassDB::bind_method(D_METHOD("get_lod_base_distance"), &Landscape::get_lod_base_distance);
	ClassDB::bind_method(D_METHOD("set_collision_layer", "layer"), &Landscape::set_collision_layer);
	ClassDB::bind_method(D_METHOD("get_collision_layer"), &Landscape::get_collision_layer);
	ClassDB::bind_method(D_METHOD("set_collision_mask", "mask"), &Landscape::set_collision_mask);
	ClassDB::bind_method(D_METHOD("get_collision_mask"), &Landscape::get_collision_mask);
	ClassDB::bind_method(D_METHOD("get_height", "world_position"), &Landscape::get_height);
	ClassDB::bind_method(D_METHOD("get_normal", "world_position"), &Landscape::get_normal);
	ClassDB::bind_method(D_METHOD("get_layer_weights", "world_position"), &Landscape::get_layer_weights);
	ClassDB::bind_method(D_METHOD("raycast_terrain", "from", "direction", "max_distance", "ignore_holes"), &Landscape::raycast_terrain, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("world_to_vertex", "world_position"), &Landscape::world_to_vertex);
	ClassDB::bind_method(D_METHOD("vertex_to_world", "vertex"), &Landscape::vertex_to_world);
	ClassDB::bind_method(D_METHOD("rebuild_collision", "components"), &Landscape::rebuild_collision, DEFVAL(TypedArray<Vector2i>()));
	ClassDB::bind_method(D_METHOD("set_debug_weight_layer", "layer"), &Landscape::set_debug_weight_layer);
	ClassDB::bind_method(D_METHOD("get_debug_weight_layer"), &Landscape::get_debug_weight_layer);
	ClassDB::bind_method(D_METHOD("set_fine_areas", "areas"), &Landscape::set_fine_areas);
	ClassDB::bind_method(D_METHOD("get_lighting"), &Landscape::get_lighting);
	ClassDB::bind_method(D_METHOD("debug_get_layer_pixel", "channel", "component", "pixel"), &Landscape::debug_get_layer_pixel);

	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "data", PROPERTY_HINT_RESOURCE_TYPE, "LandscapeData"), "set_data", "get_data");
	ADD_PROPERTY(PropertyInfo(Variant::OBJECT, "material", PROPERTY_HINT_RESOURCE_TYPE, "LandscapeMaterial"), "set_material", "get_material");
	// Also sent when the material's layers change.
	ADD_SIGNAL(MethodInfo("material_changed"));
	ADD_GROUP("Level of Detail", "lod_");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "lod_levels", PROPERTY_HINT_RANGE, "1,8"), "set_lod_levels", "get_lod_levels");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "lod_base_distance", PROPERTY_HINT_RANGE, "8,512,1,or_greater,suffix:m"), "set_lod_base_distance", "get_lod_base_distance");
	ADD_GROUP("Collision", "collision_");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "collision_layer", PROPERTY_HINT_LAYERS_3D_PHYSICS), "set_collision_layer", "get_collision_layer");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "collision_mask", PROPERTY_HINT_LAYERS_3D_PHYSICS), "set_collision_mask", "get_collision_mask");
}
