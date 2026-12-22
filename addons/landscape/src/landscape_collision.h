#pragma once
#include "landscape_data.h"

#include <vector>

namespace godot {

// One static body with one shape per active component.
class LandscapeCollision {
	RID body;
	std::vector<RID> shapes; // Per component; invalid when inactive.
	std::vector<int> slots; // Shape index in the body.

	static RID create_shape(const Ref<LandscapeData> &p_data, const Vector2i &p_component, Transform3D &r_transform);

public:
	~LandscapeCollision() { clear(); }
	void clear();
	void build(const Ref<LandscapeData> &p_data, const RID &p_space, const Transform3D &p_transform, uint64_t p_owner, uint32_t p_layer, uint32_t p_mask);
	void rebuild_component(const Ref<LandscapeData> &p_data, const Vector2i &p_component);
	void set_transform(const Transform3D &p_transform);
	void set_layers(uint32_t p_layer, uint32_t p_mask);
	// Triangles of the drawn cells of one component, three points each.
	static void append_faces(const Ref<LandscapeData> &p_data, const Vector2i &p_component, PackedVector3Array &r_faces);
};

} // namespace godot
