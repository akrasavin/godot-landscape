#pragma once
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/resource.hpp>
#include <godot_cpp/variant/typed_array.hpp>

namespace godot {

// Terrain grid. Vertices are shared between neighbouring components, so there is
// one value per vertex and no seam to keep in sync. A hole flag belongs to the
// cell whose lowest corner is that vertex.
class LandscapeData : public Resource {
	GDCLASS(LandscapeData, Resource)

public:
	enum Channel {
		CHANNEL_HEIGHT = 1,
		CHANNEL_WEIGHT = 2,
		CHANNEL_HOLE = 4,
		CHANNEL_ALL = 7,
	};
	static constexpr int MAX_LAYERS = 8;
	static constexpr uint8_t HOLE_USER = 1;
	static constexpr uint8_t HOLE_PIECE = 2; // Open for a mesh piece.
	// One GPU texture array layer per component.
	static constexpr int MAX_COMPONENTS = 2048;
	// 8192 x 8192. Keeps a snapshot of everything within the 2 GB an array can hold.
	static constexpr int64_t MAX_VERTICES = 67108864;

private:
	int component_quads = 0;
	Vector2i components;
	float vertex_spacing = 1.0f;
	int layer_count = 1;
	bool modified = false;
	PackedFloat32Array heights;
	PackedByteArray weights;
	PackedByteArray holes; // HOLE_USER and HOLE_PIECE.
	int hole_version = 0; // 0: from before pieces had holes of their own.
	PackedByteArray component_active;

	// Moves everything onto another grid. New vertex v takes over old vertex
	// v * p_scale - p_shift; ground beyond the old edge continues the edge.
	void regrid(int p_quads, const Vector2i &p_components, float p_spacing, double p_scale, const Vector2i &p_shift, const PackedByteArray &p_active);

protected:
	static void _bind_methods();

public:
	void create(int p_quads, const Vector2i &p_components, float p_spacing);
	// Why such a grid cannot be made, as text for the user; empty when it can.
	static String get_size_problem(int p_quads, const Vector2i &p_components);
	// Changes the resolution and keeps the shape and place of the ground. When the new
	// chunks do not fit the old size evenly, the terrain grows to the next full chunk.
	void resample(int p_quads, float p_spacing);
	static Vector2i get_resampled_components(const Vector2 &p_size, int p_quads, float p_spacing);
	// Grows the grid until it holds the component and activates it. Returns how far
	// the older components have moved.
	Vector2i expand_to_include(const Vector2i &p_component);
	// Replaces all heights by an image in metres, stretched over the grid.
	void set_heights_image(const Ref<Image> &p_image);
	static void stretch(const float *p_from, const Vector2i &p_from_size, float *r_to, const Vector2i &p_to_size);
	// Everything needed to undo a change of the grid; without cells only which
	// components are active.
	Dictionary get_state(bool p_cells = true) const;
	void set_state(const Dictionary &p_state);
	// False while a file is still loading or when its arrays do not fit together.
	bool is_valid() const;

	void set_component_quads(int p_value) { component_quads = p_value; }
	int get_component_quads() const { return component_quads; }
	void set_components(const Vector2i &p_value) { components = p_value; }
	Vector2i get_components() const { return components; }
	void set_vertex_spacing(float p_value) { vertex_spacing = p_value > 0.0f ? p_value : 1.0f; }
	float get_vertex_spacing() const { return vertex_spacing; }
	void set_layer_count(int p_value);
	int get_layer_count() const { return layer_count; }
	void set_heights(const PackedFloat32Array &p_value) { heights = p_value; }
	PackedFloat32Array get_heights() const { return heights; }
	void set_weights_array(const PackedByteArray &p_value) { weights = p_value; }
	PackedByteArray get_weights_array() const { return weights; }
	// Only the user's holes: these are what is saved, copied and undone. The openings
	// for mesh pieces belong to the pieces, which make them again when they are loaded.
	void set_holes(const PackedByteArray &p_value);
	PackedByteArray get_holes() const;
	void set_hole_version(int p_value) { hole_version = p_value; }
	int get_hole_version() const { return hole_version; }
	void set_component_active_array(const PackedByteArray &p_value) { component_active = p_value; }
	PackedByteArray get_component_active_array() const { return component_active; }

	Vector2i get_vertex_count() const;
	bool has_vertex(int p_x, int p_z) const;
	float get_height(int p_x, int p_z) const;
	void set_height(int p_x, int p_z, float p_height);
	int get_weight(int p_x, int p_z, int p_layer) const;
	void set_weights(int p_x, int p_z, const PackedByteArray &p_weights);
	// Scales eight weights to add up to p_total exactly; the first one takes over
	// when there is nothing to scale.
	static void normalize_weights(uint8_t *r_weights, int p_total, int p_skip = -1);
	// Rearranges the painted layers: entry i names the old layer that becomes layer i.
	void remap_layers(const PackedInt32Array &p_order);
	bool is_hole(int p_x, int p_z) const;
	bool is_user_hole(int p_x, int p_z) const;
	// Cells that are open for a mesh piece or a tunnel.
	TypedArray<Vector2i> get_cut_cells() const;
	void set_hole(int p_x, int p_z, bool p_hole);
	// Opens or closes the ground for a mesh piece; true when anything changed. Pieces
	// from a file take over the holes that older versions saved in the terrain for them.
	bool set_cut(const Rect2i &p_cells, bool p_open, bool p_from_file = false);
	bool is_component_active(const Vector2i &p_component) const;
	void set_component_active(const Vector2i &p_component, bool p_active);
	Vector2i component_of_vertex(int p_x, int p_z) const;
	TypedArray<Vector2i> components_in_rect(const Rect2i &p_rect) const;
	// Range of components touching a vertex rect, as a rect of component indices.
	Rect2i component_range(const Rect2i &p_rect) const;
	// All vertices of a component, both borders included.
	Rect2i component_rect(const Vector2i &p_component) const;
	Rect2i clip_rect(const Rect2i &p_rect) const;
	// A vertex can be edited when any component that owns it is active.
	bool is_vertex_active(int p_x, int p_z) const;
	// Finds the drawn cell under a local position; false when there is none.
	bool find_cell(const Vector2 &p_local, Vector2i &r_cell, Vector2 &r_fraction, bool p_ignore_holes = false) const;
	float sample_height(const Vector2 &p_local, bool p_ignore_holes = false) const;
	// Height at the nearest point of the grid, even where nothing is drawn.
	float clamped_height(const Vector2 &p_local) const;
	Vector3 sample_normal(const Vector2 &p_local) const;

	void emit_changed_region(const Rect2i &p_rect, int p_channels);
	PackedByteArray snapshot(const Rect2i &p_rect) const;
	Rect2i restore(const PackedByteArray &p_snapshot);
	Error save_atomic(const String &p_path);
	// Edited since it was last loaded or saved.
	bool is_modified() const { return modified; }

	const float *heights_ptr() const { return heights.ptr(); }
	float *heights_ptrw() { return heights.ptrw(); }
	const uint8_t *weights_ptr() const { return weights.ptr(); }
	uint8_t *weights_ptrw() { return weights.ptrw(); }
	const uint8_t *holes_ptr() const { return holes.ptr(); }
	uint8_t *holes_ptrw() { return holes.ptrw(); }
};

} // namespace godot

VARIANT_ENUM_CAST(godot::LandscapeData::Channel);
