#pragma once
#include "landscape_collision.h"
#include "landscape_data.h"
#include "landscape_material.h"
#include "landscape_renderer.h"

#include <godot_cpp/classes/navigation_mesh.hpp>
#include <godot_cpp/classes/navigation_mesh_source_geometry_data3d.hpp>
#include <godot_cpp/classes/node3d.hpp>

namespace godot {

// Terrain node. The grid starts at the node's origin and grows along +X and +Z.
class Landscape : public Node3D {
	GDCLASS(Landscape, Node3D)

	Ref<LandscapeData> data;
	Ref<LandscapeMaterial> material;
	int lod_levels = 4;
	float lod_base_distance = 64.0f;
	uint32_t collision_layer = 1;
	uint32_t collision_mask = 1;

	LandscapeRenderer renderer;
	LandscapeCollision collision;
	bool rebuild_queued = false;
	int lighting = 0;
	int debug_weight_layer = -1;

	// A pointer: Godot types cannot be constructed while the library is loading.
	static RID *nav_parser;
	static int nav_users;
	static void parse_navigation(const Ref<NavigationMesh> &p_mesh, const Ref<NavigationMeshSourceGeometryData3D> &p_source, Node *p_node);

	void rebuild();
	void on_data_changed();
	void on_material_changed();
	void on_region_changed(const Rect2i &p_rect, int p_channels);
	void process_frame();
	void apply_material();
	int find_retro_lighting() const;
	Vector2 to_grid(const Vector3 &p_world) const;

protected:
	static void _bind_methods();
	void _notification(int p_what);

public:
	Landscape();

	void set_data(const Ref<LandscapeData> &p_data);
	Ref<LandscapeData> get_data() const { return data; }
	void set_material(const Ref<LandscapeMaterial> &p_material);
	Ref<LandscapeMaterial> get_material() const { return material; }
	void set_lod_levels(int p_value) { lod_levels = CLAMP(p_value, 1, 8); }
	int get_lod_levels() const { return lod_levels; }
	void set_lod_base_distance(float p_value) { lod_base_distance = MAX(p_value, 1.0f); }
	float get_lod_base_distance() const { return lod_base_distance; }
	void set_collision_layer(uint32_t p_value);
	uint32_t get_collision_layer() const { return collision_layer; }
	void set_collision_mask(uint32_t p_value);
	uint32_t get_collision_mask() const { return collision_mask; }

	float get_height(const Vector3 &p_world) const;
	Vector3 get_normal(const Vector3 &p_world) const;
	PackedFloat32Array get_layer_weights(const Vector3 &p_world) const;
	Dictionary raycast_terrain(const Vector3 &p_from, const Vector3 &p_direction, float p_max_distance, bool p_ignore_holes = false) const;
	Vector2 world_to_vertex(const Vector3 &p_world) const;
	Vector3 vertex_to_world(const Vector2i &p_vertex) const;
	void set_debug_weight_layer(int p_layer);
	int get_debug_weight_layer() const { return debug_weight_layer; }
	// Lighting of the PS-Process look that the terrain follows at the moment.
	// Areas in vertices around which the terrain keeps its full detail at any distance.
	void set_fine_areas(const TypedArray<Rect2i> &p_areas);
	int get_lighting() const { return lighting; }
	void rebuild_collision(const TypedArray<Vector2i> &p_components);
	Color debug_get_layer_pixel(int p_channel, const Vector2i &p_component, const Vector2i &p_pixel) const;
};

} // namespace godot
