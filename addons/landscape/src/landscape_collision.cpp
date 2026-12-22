#include "landscape_collision.h"

#include <godot_cpp/classes/physics_server3d.hpp>

#include <cmath>

using namespace godot;

void LandscapeCollision::clear() {
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	if (ps == nullptr) {
		return;
	}
	if (body.is_valid()) {
		ps->free_rid(body);
		body = RID();
	}
	for (const RID &shape : shapes) {
		if (shape.is_valid()) {
			ps->free_rid(shape);
		}
	}
	shapes.clear();
	slots.clear();
}

void LandscapeCollision::append_faces(const Ref<LandscapeData> &p_data, const Vector2i &p_component, PackedVector3Array &r_faces) {
	const int quads = p_data->get_component_quads();
	const float s = p_data->get_vertex_spacing();
	const int64_t stride = p_data->get_vertex_count().x;
	const float *h = p_data->heights_ptr();
	const uint8_t *holes = p_data->holes_ptr();
	const Vector2i from = p_component * quads;
	int64_t at = r_faces.size();
	r_faces.resize(at + int64_t(quads) * quads * 6);
	Vector3 *out = r_faces.ptrw();
	for (int z = from.y; z < from.y + quads; z++) {
		for (int x = from.x; x < from.x + quads; x++) {
			const int64_t v = z * stride + x;
			if (holes[v]) {
				continue;
			}
			const Vector3 a(x * s, h[v], z * s);
			const Vector3 b((x + 1) * s, h[v + 1], z * s);
			const Vector3 c((x + 1) * s, h[v + stride + 1], (z + 1) * s);
			const Vector3 d(x * s, h[v + stride], (z + 1) * s);
			for (const Vector3 &p : { a, b, c, a, c, d }) {
				out[at++] = p;
			}
		}
	}
	r_faces.resize(at);
}

RID LandscapeCollision::create_shape(const Ref<LandscapeData> &p_data, const Vector2i &p_component, Transform3D &r_transform) {
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	const int quads = p_data->get_component_quads();
	const float s = p_data->get_vertex_spacing();
	const int64_t stride = p_data->get_vertex_count().x;
	const Vector2i from = p_component * quads;
	const uint8_t *holes = p_data->holes_ptr();
	bool has_holes = false;
	for (int z = from.y; z < from.y + quads && !has_holes; z++) {
		for (int x = from.x; x < from.x + quads && !has_holes; x++) {
			has_holes = holes[z * stride + x] != 0;
		}
	}
	Dictionary shape_data;
	if (has_holes) {
		PackedVector3Array faces;
		append_faces(p_data, p_component, faces);
		shape_data["faces"] = faces;
		shape_data["backface_collision"] = false;
		r_transform = Transform3D();
		const RID shape = ps->concave_polygon_shape_create();
		ps->shape_set_data(shape, shape_data);
		return shape;
	}
	// Height map shapes have a fixed spacing of 1 and only scale evenly, so the
	// heights are divided by the spacing the shape is scaled with.
	const int size = quads + 1;
	PackedFloat32Array heights;
	heights.resize(size * size);
	float *dst = heights.ptrw();
	const float *src = p_data->heights_ptr();
	float low = INFINITY, high = -INFINITY;
	for (int z = 0; z < size; z++) {
		for (int x = 0; x < size; x++) {
			const float h = src[(from.y + z) * stride + from.x + x] / s;
			*dst++ = h;
			low = MIN(low, h);
			high = MAX(high, h);
		}
	}
	shape_data["width"] = size;
	shape_data["depth"] = size;
	shape_data["heights"] = heights;
	shape_data["min_height"] = low;
	shape_data["max_height"] = high;
	const Vector2 centre = (Vector2(from) + Vector2(quads, quads) * 0.5f) * s;
	r_transform = Transform3D(Basis().scaled(Vector3(s, s, s)), Vector3(centre.x, 0, centre.y));
	const RID shape = ps->heightmap_shape_create();
	ps->shape_set_data(shape, shape_data);
	return shape;
}

void LandscapeCollision::build(const Ref<LandscapeData> &p_data, const RID &p_space, const Transform3D &p_transform, uint64_t p_owner, uint32_t p_layer, uint32_t p_mask) {
	clear();
	if (p_data.is_null() || !p_data->is_valid()) {
		return;
	}
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	body = ps->body_create();
	ps->body_set_mode(body, PhysicsServer3D::BODY_MODE_STATIC);
	ps->body_attach_object_instance_id(body, p_owner);
	set_layers(p_layer, p_mask);
	const Vector2i grid = p_data->get_components();
	for (int z = 0; z < grid.y; z++) {
		for (int x = 0; x < grid.x; x++) {
			if (!p_data->is_component_active(Vector2i(x, z))) {
				shapes.push_back(RID());
				slots.push_back(-1);
				continue;
			}
			Transform3D local;
			const RID shape = create_shape(p_data, Vector2i(x, z), local);
			ps->body_add_shape(body, shape, local);
			shapes.push_back(shape);
			slots.push_back(ps->body_get_shape_count(body) - 1);
		}
	}
	set_transform(p_transform);
	ps->body_set_space(body, p_space);
}

void LandscapeCollision::rebuild_component(const Ref<LandscapeData> &p_data, const Vector2i &p_component) {
	const Vector2i grid = p_data->get_components();
	const size_t i = size_t(p_component.y) * grid.x + p_component.x;
	if (p_component.x < 0 || p_component.y < 0 || p_component.x >= grid.x || i >= shapes.size() || !shapes[i].is_valid()) {
		return;
	}
	PhysicsServer3D *ps = PhysicsServer3D::get_singleton();
	Transform3D local;
	const RID shape = create_shape(p_data, p_component, local);
	ps->body_set_shape(body, slots[i], shape);
	ps->body_set_shape_transform(body, slots[i], local);
	ps->free_rid(shapes[i]);
	shapes[i] = shape;
}

void LandscapeCollision::set_transform(const Transform3D &p_transform) {
	if (body.is_valid()) {
		PhysicsServer3D::get_singleton()->body_set_state(body, PhysicsServer3D::BODY_STATE_TRANSFORM, p_transform);
	}
}

void LandscapeCollision::set_layers(uint32_t p_layer, uint32_t p_mask) {
	if (body.is_valid()) {
		PhysicsServer3D::get_singleton()->body_set_collision_layer(body, p_layer);
		PhysicsServer3D::get_singleton()->body_set_collision_mask(body, p_mask);
	}
}
