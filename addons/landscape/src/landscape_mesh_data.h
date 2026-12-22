#pragma once
#include "landscape_data.h"

#include <godot_cpp/classes/resource.hpp>

#include <vector>

namespace godot {

// A block of ground that can take any shape: caves, overhangs, arches. It stores
// how solid every point of a 3D grid is. The grid columns stand on the terrain below
// the block, so an untouched block is exactly the terrain, and so is every border.
class LandscapeMeshData : public Resource {
	GDCLASS(LandscapeMeshData, Resource)

public:
	enum Shape { SHAPE_ELLIPSOID, SHAPE_BOX };
	static constexpr int LAYERS = LandscapeData::MAX_LAYERS;
	static constexpr int64_t MAX_POINTS = 4000000;

private:
	Vector2i footprint; // In cells of the terrain.
	int subdivisions = 2;
	int below = 0; // Grid levels under and over the terrain.
	int above = 0;
	float spacing = 1.0f;
	float seam = 2.0f;
	bool modified = false;
	PackedFloat32Array values; // Metres to the surface, roughly; above 0 is solid.
	PackedByteArray paint; // Eight weights per point; what is missing up to 255 is the terrain's paint.

	// The terrain under the block, sampled by fit().
	struct Column {
		float height;
		float slope_x, slope_z;
		float weights[LAYERS];
		float mask; // 0 at the border: terrain only.
		float at_x, at_z; // Where this is in the grid of the shape, when that is turned.
		float lift; // Metres from the terrain to the ground that the shape stands on.
		float gap; // Metres to the flat part of the nearest road, negative inside it.
		float falloff; // Width of the sides of that road.
		float cover; // How much the road lies over the shape here.
	};
	std::vector<Column> columns;
	float base_y = 0.0f;

	// A turned shape keeps its own grid. The block then is the upright rectangle of
	// terrain cells around it, and reads the shape at the turned places.
	bool turned = false;
	Vector2i block;
	float turn_cos = 1.0f, turn_sin = 0.0f;
	Vector2 middle; // Of the shape, in the block, in metres.
	std::vector<float> shape_heights; // Ground under the points of the turned shape.

	// A shape that is scaled, lifted or crossed by roads. Each point then takes the
	// difference that the shape makes to its own ground, and applies it to the terrain.
	bool warped = false;
	float scale = 1.0f;
	int fineness = 2; // Subdivisions, levels under and over the terrain of the block.
	int block_below = 0, block_above = 0;
	std::vector<float> shape_lifts;
	std::vector<float> own_weights; // Paint of the terrain without the roads, per column.

	// Of the block, and of the stored shape; the same unless it is turned.
	Vector3i size() const { return turned ? Vector3i(block.x * fineness, block_below + block_above, block.y * fineness) : shape_size(); }
	Vector3i shape_size() const { return Vector3i(footprint.x * subdivisions, below + above, footprint.y * subdivisions); }
	float cell() const { return spacing / (turned ? fineness : subdivisions); }
	float raw_cell() const { return spacing / subdivisions; } // Of the stored shape,
	float shape_cell() const { return raw_cell() * scale; } // and of that as it is placed.
	int ground_level() const { return turned ? block_below : below; }
	int64_t index(int x, int y, int z) const; // In the block.
	int64_t shape_index(int x, int y, int z) const; // In values and paint.
	float shape_height(int x, int z) const;
	Vector2 to_shape(float x, float z) const; // From metres in the block to grid points.
	Vector2 from_shape(float x, float z) const;
	// Calls p_add(index, share) for the stored points that make up a point of the block.
	template <typename F>
	void read_shape(int x, int y, int z, F p_add) const;
	// Four stored columns that make up one of the block, or one alone.
	struct Mix {
		int64_t first[4];
		float share[4];
		int count;
	};
	Mix mix(const Column &p_column) const;
	float difference(const Mix &p_mix, float p_level) const;
	float warp(float p_difference, float p_foot, float p_head, float p_ground, float p_lift) const;
	float warped_solid(const Column &p_column, const Mix &p_mix, float p_foot, float p_head, float p_ground) const;
	float under_road(float p_solid, float p_ground, const Column &p_column) const;
	float road_depth() const { return MAX(2.0f, 3.0f * cell()); }
	// Changes a stored point so that the placed shape gets the value p_change returns.
	template <typename F>
	void edit(int64_t p_index, const Vector3i &p_grid, F p_change);
	const Column &column(int x, int z) const { return columns[size_t(z) * (size().x + 1) + x]; }
	Vector3 point(int x, int y, int z) const;
	float solid(int x, int y, int z) const;
	float sample(const Vector3 &p_local) const;
	void update_masks();
	struct Grid;
	Grid resampled_grid(float p_spacing) const;
	struct Part;
	void fill_column(int x, int z, float *r_field) const;
	void warped_weights(int x, int y, int z, float *r_weights) const;
	Vector3 field_normal(const float *p_field, int x, int y, int z) const;
	void build_part(const float *p_field, int p_from, int p_to, Part &r_part) const;
	void touch();
	// Calls p_edit(index, position) for every point in a box; true when there are any.
	template <typename F>
	bool each_point(const AABB &p_box, F p_edit);
	void add_paint(uint8_t *r_weights, int p_layer, float p_amount) const;

protected:
	static void _bind_methods();

public:
	void create(const Vector2i &p_footprint, float p_spacing, int p_subdivisions, float p_depth, float p_height);
	bool is_valid() const;
	// Reads the terrain under the block, which starts at a vertex of the terrain.
	void fit(const Ref<LandscapeData> &p_data, const Vector2i &p_origin);
	// The same for a shape turned around its middle. Positions are in terrain cells.
	// The arrays have one value, or eight weights, for each vertex of get_cells(): the
	// terrain as it was before roads were built, and how much roads cover the shape.
	// Empty ones mean that there are no roads. False when it would need too many points.
	bool place(const Ref<LandscapeData> &p_data, const Vector2 &p_middle, float p_turn, float p_lift = 0.0f, float p_scale = 1.0f, const PackedFloat32Array &p_ground = PackedFloat32Array(), const PackedByteArray &p_weights = PackedByteArray(), const PackedFloat32Array &p_gap = PackedFloat32Array());
	// The terrain cells that a turned or scaled shape needs.
	Rect2i get_cells(const Vector2 &p_middle, float p_turn, float p_scale = 1.0f) const;
	bool is_fitted() const { return !columns.empty(); }
	float get_base_y() const { return base_y; }
	AABB get_bounds() const;

	// The same shape for terrain with another point spacing. False when that would need
	// too many points.
	bool resample(float p_spacing);
	bool can_resample(float p_spacing) const;
	Dictionary get_state() const;
	void set_state(const Dictionary &p_state);
	// The box of points that differ from earlier arrays, before and after; empty when
	// none do.
	Dictionary get_changes(const PackedFloat32Array &p_values, const PackedByteArray &p_paint) const;
	void apply_changes(const Dictionary &p_changes, bool p_after);

	Array build_arrays() const;
	static AABB get_box(const PackedVector3Array &p_points);
	static PackedVector3Array get_faces(const Array &p_arrays);
	// Two sets of arrays: plain ground, and everything that rises from it or goes below.
	static Array split_arrays(const Array &p_arrays);
	// Paints everything that is not plain ground; -1 gives it back the terrain's paint.
	void cover_with(int p_layer);
	Dictionary raycast(const Vector3 &p_from, const Vector3 &p_direction, float p_max_distance) const;

	// Brushes. Positions are relative to the block's corner, amounts in metres.
	bool sculpt(const Vector3 &p_center, float p_radius, float p_falloff, float p_amount);
	bool smooth(const Vector3 &p_center, float p_radius, float p_falloff, float p_amount);
	bool flatten(const Vector3 &p_center, const Vector3 &p_normal, const Vector3 &p_on_plane, float p_radius, float p_falloff, float p_amount);
	bool roughen(const Vector3 &p_center, float p_radius, float p_falloff, float p_amount, float p_bump_size, int p_seed);
	bool paint_layer(const Vector3 &p_center, float p_radius, float p_falloff, float p_amount, int p_layer);
	// Shapes, added or dug out at once. p_layer paints their surface; -1 leaves it.
	bool add_shape(int p_shape, const Transform3D &p_transform, const Vector3 &p_size, bool p_dig, float p_blend, float p_roughness, int p_layer);
	// Triangles of a model, in the block's space. Works for meshes that are not closed or
	// that overlap. False when nothing in it is thick enough for the grid.
	bool add_mesh(const PackedVector3Array &p_faces, bool p_dig, float p_blend, int p_layer);
	bool add_tube(const PackedVector3Array &p_points, float p_radius, float p_floor, bool p_dig, float p_blend, float p_roughness, int p_layer);

	void set_footprint(const Vector2i &p_value) { footprint = p_value; }
	Vector2i get_footprint() const { return footprint; }
	void set_subdivisions(int p_value) { subdivisions = MAX(p_value, 1); }
	int get_subdivisions() const { return subdivisions; }
	void set_below(int p_value) { below = p_value; }
	int get_below() const { return below; }
	void set_above(int p_value) { above = p_value; }
	int get_above() const { return above; }
	void set_spacing(float p_value) { spacing = MAX(p_value, 0.01f); }
	float get_spacing() const { return spacing; }
	void set_seam(float p_value);
	float get_seam() const { return seam; }
	void set_values(const PackedFloat32Array &p_value);
	PackedFloat32Array get_values() const { return values; }
	void set_paint(const PackedByteArray &p_value);
	PackedByteArray get_paint() const { return paint; }
	bool is_modified() const { return modified; }
	void set_modified(bool p_value) { modified = p_value; }
};

} // namespace godot

VARIANT_ENUM_CAST(godot::LandscapeMeshData::Shape);
