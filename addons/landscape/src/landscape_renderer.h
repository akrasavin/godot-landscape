#pragma once
#include "landscape_data.h"
#include "landscape_material.h"

#include <godot_cpp/classes/image.hpp>

#include <vector>

namespace godot {

// Draws a LandscapeData through the RenderingServer: one texture array layer and
// one instance per component, displaced on the GPU.
class LandscapeRenderer {
	enum Map { MAP_HEIGHT, MAP_WEIGHT0, MAP_WEIGHT1, MAP_HOLE, MAP_COUNT };
	struct Component {
		RID instance;
		float min_height = 0.0f;
		float max_height = 0.0f;
		int lod = -1;
		uint8_t dirty = 0;
	};

	Ref<LandscapeData> data;
	Ref<Shader> shader;
	RID material;
	RID maps[MAP_COUNT];
	std::vector<RID> meshes; // One per LOD.
	std::vector<Component> components;
	// Headless runs have no GPU textures to read back; tests look at these.
	std::vector<Ref<Image>> uploaded[MAP_COUNT];
	int quads = 0;
	Vector2i grid;
	float spacing = 1.0f;
	bool any_dirty = false;
	std::vector<Rect2> fine_areas; // In metres.

	Ref<Image> build_layer(int p_index, Map p_map);
	RID build_mesh(int p_lod) const;
	void update_aabb(int p_index);

public:
	~LandscapeRenderer() { clear(); }
	void clear();
	void build(const Ref<LandscapeData> &p_data, const RID &p_scenario, const Transform3D &p_transform, bool p_visible);
	void set_material(const Ref<LandscapeMaterial> &p_material, int p_lighting);
	// Shows one layer's weight instead of the surface; -1 turns it off.
	void set_debug_layer(int p_layer);
	void set_transform(const Transform3D &p_transform);
	void set_visible(bool p_visible);
	void mark_dirty(const Rect2i &p_rect, int p_channels);
	void flush();
	// Full detail next to these areas, so that a mesh piece in them meets the terrain.
	void set_fine_areas(const std::vector<Rect2> &p_areas) { fine_areas = p_areas; }
	static constexpr int MAX_FINE_AREAS = 32;
	void update_lod(const Vector3 &p_local_camera, float p_base_distance, int p_levels);
	Color get_layer_pixel(int p_channel, const Vector2i &p_component, const Vector2i &p_pixel) const;
	bool is_built() const { return !components.empty(); }
};

} // namespace godot
