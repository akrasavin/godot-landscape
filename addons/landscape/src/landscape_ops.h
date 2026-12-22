#pragma once
#include "landscape_brush.h"
#include "landscape_data.h"
#include "landscape_region.h"

namespace godot {

// Brush operations. Positions are in landscape space, in metres. Each returns the
// changed vertex rect (empty when nothing changed) and emits region_changed.
class LandscapeOps : public RefCounted {
	GDCLASS(LandscapeOps, RefCounted)

public:
	enum FlattenMode { FLATTEN_BOTH, FLATTEN_RAISE, FLATTEN_LOWER };
	// Which half is copied onto the other one.
	enum MirrorAxis { MIRROR_X_LOW_TO_HIGH, MIRROR_X_HIGH_TO_LOW, MIRROR_Z_LOW_TO_HIGH, MIRROR_Z_HIGH_TO_LOW };

private:
	static void bind_advanced();

protected:
	static void _bind_methods();

public:
	// Vertices the brush can touch; take undo snapshots of this before applying it.
	static Rect2i brush_rect(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush);
	static Rect2i sculpt(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta);
	// Averages over a square of p_kernel vertices to each side.
	static Rect2i smooth(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_kernel);
	// Pulls towards the plane through p_anchor.
	static Rect2i flatten(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, const Vector3 &p_anchor, int p_mode, const Vector3 &p_normal);

	// Paint operations on one layer. The eight weights of a vertex always add up to 255.
	// Paint stops at p_limit (0 to 1); stronger paint already there stays.
	static Rect2i paint_weight(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_layer, float p_limit);
	static Rect2i smooth_weight(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_layer, int p_kernel);
	// Adds and removes in patches of about p_scale metres.
	static Rect2i noise_weight(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_layer, int p_seed, float p_scale);

	// Flattens a strip onto the line between two points. The sides blend into the
	// ground over p_falloff metres.
	static Rect2i ramp(const Ref<LandscapeData> &p_data, const Vector3 &p_from, const Vector3 &p_to, float p_width, float p_falloff);
	static Rect2i ramp_rect(const Ref<LandscapeData> &p_data, const Vector3 &p_from, const Vector3 &p_to, float p_width, float p_falloff);
	// Adds bumps of about p_scale metres, up to p_amplitude metres per second high.
	static Rect2i noise(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_seed, float p_scale, float p_amplitude);
	// Opens or closes every cell whose middle is inside the brush circle.
	static Rect2i paint_hole(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, bool p_hole);
	static Rect2i hole_rect(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush);
	// Makes the terrain symmetric: reflected, or turned by half a turn. A turned half does
	// not meet the other one by itself, so both blend over p_blend metres around the middle.
	static Rect2i mirror(const Ref<LandscapeData> &p_data, int p_axis, bool p_rotate, float p_blend);
	static Ref<LandscapeRegion> copy_region(const Ref<LandscapeData> &p_data, const Rect2i &p_rect);
	// p_at is the lowest corner of the pasted area after p_turns quarter turns (+X to +Z).
	static Rect2i paste_region(const Ref<LandscapeData> &p_data, const Ref<LandscapeRegion> &p_region, const Vector2i &p_at, int p_turns, float p_height_offset, float p_blend);

	// Shapes the ground along a line of points, with a full width and a side falloff in
	// metres at each of them, and paints p_layer there unless it is negative.
	static Rect2i apply_spline(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, bool p_raise, bool p_lower, int p_layer, float p_strength);
	// The same, but returns a record of every vertex it changed, for take_back().
	static PackedByteArray build_spline(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, bool p_raise, bool p_lower, int p_layer, float p_strength);
	// Puts back the ground from before a build wherever it has not been changed since.
	// Returns how many vertices were left as they are, or -1 when the grid is another one.
	static int take_back(const Ref<LandscapeData> &p_data, const PackedByteArray &p_record);
	static TypedArray<Vector2i> record_components(const Ref<LandscapeData> &p_data, const PackedByteArray &p_record);
	static Rect2i record_rect(const PackedByteArray &p_record);
	// Heights and weights in a rectangle as they were before some builds, given from the
	// last to the first. What has been changed since a build stays.
	static Dictionary ground_before(const Ref<LandscapeData> &p_data, const Array &p_records, const Rect2i &p_rect);
	static constexpr int GAP_PARTS = 4; // Places of spline_gap() per cell and direction.
	// Metres to the flat part of a road and the road's falloff, for places in a rectangle
	// of cells. Of several roads the nearest counts: p_gap has the earlier ones, and is
	// returned as it is when the road is elsewhere.
	// Where the path crosses itself or ends on its own road, both parts get the same height
	// with a ramp on each side. Parts further apart in height than the limit stay as they are.
	static PackedVector3Array join_crossings(const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, float p_spacing, float p_limit);
	static PackedFloat32Array spline_gap(const Ref<LandscapeData> &p_data, const Rect2i &p_cells, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, const PackedFloat32Array &p_gap);
	// Gives the vertices of a road that were changed after it was built their earlier
	// values, except where one of the other records has been at work.
	static void keep_changes(const Ref<LandscapeData> &p_data, const PackedByteArray &p_record, const PackedFloat32Array &p_heights, const PackedByteArray &p_weights, const Array &p_except);
	// Chunks it can change. A path often crosses a large area but few of its chunks.
	static TypedArray<Vector2i> spline_components(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs);

	// Lets ground steeper than p_talus degrees slide down. Nothing gets lost.
	static Rect2i erode_thermal(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, float p_talus, int p_iterations);
	// Rain drops that carry ground downhill, only inside the brush. Keys of p_params:
	// droplets (per second), inertia, capacity, deposition, erosion, evaporation, max_steps, seed.
	static Rect2i erode_hydraulic(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, const Dictionary &p_params);
};

} // namespace godot

VARIANT_ENUM_CAST(godot::LandscapeOps::FlattenMode);
VARIANT_ENUM_CAST(godot::LandscapeOps::MirrorAxis);
