#pragma once
#include <godot_cpp/classes/resource.hpp>

namespace godot {

// A copied piece of terrain: heights, paint and holes of size.x * size.y vertices.
class LandscapeRegion : public Resource {
	GDCLASS(LandscapeRegion, Resource)

	Vector2i size;
	PackedFloat32Array heights;
	PackedByteArray weights;
	PackedByteArray holes;

protected:
	static void _bind_methods();

public:
	void set_size(const Vector2i &p_value) { size = p_value; }
	Vector2i get_size() const { return size; }
	void set_heights(const PackedFloat32Array &p_value) { heights = p_value; }
	PackedFloat32Array get_heights() const { return heights; }
	void set_weights(const PackedByteArray &p_value) { weights = p_value; }
	PackedByteArray get_weights() const { return weights; }
	void set_holes(const PackedByteArray &p_value) { holes = p_value; }
	PackedByteArray get_holes() const { return holes; }
	bool is_valid() const;
	// Mean height along the outline: the level the piece stands on.
	float get_border_height() const;
};

} // namespace godot
