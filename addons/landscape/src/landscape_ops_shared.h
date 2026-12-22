#pragma once
// Helpers shared by the source files of LandscapeOps.
#include "landscape_ops.h"

namespace godot {

constexpr float BLEND_RATE = 10.0f; // Share of the way per second at full strength.

inline float blend_factor(const Ref<LandscapeBrush> &p_brush, float p_delta) {
	return p_brush.is_valid() ? p_brush->get_strength() * p_delta * BLEND_RATE : 0.0f;
}

// Calls p_apply(x, z, index, weight) for every editable vertex of an already clipped
// rect where p_weight(x, z) is above zero. Returns the touched part.
template <typename W, typename F>
Rect2i for_rect(const Ref<LandscapeData> &p_data, const Rect2i &p_rect, W p_weight, F p_apply) {
	if (!p_rect.has_area()) {
		return Rect2i();
	}
	const Rect2i range = p_data->component_range(p_rect);
	bool all_active = true;
	for (int z = range.position.y; z < range.position.y + range.size.y; z++) {
		for (int x = range.position.x; x < range.position.x + range.size.x; x++) {
			all_active = all_active && p_data->is_component_active(Vector2i(x, z));
		}
	}
	const int64_t stride = p_data->get_vertex_count().x;
	Vector2i low(INT32_MAX, INT32_MAX), high(-1, -1);
	for (int z = p_rect.position.y; z < p_rect.position.y + p_rect.size.y; z++) {
		for (int x = p_rect.position.x; x < p_rect.position.x + p_rect.size.x; x++) {
			const float weight = p_weight(x, z);
			if (weight <= 0.0f || (!all_active && !p_data->is_vertex_active(x, z))) {
				continue;
			}
			p_apply(x, z, z * stride + x, weight);
			low = Vector2i(MIN(low.x, x), MIN(low.y, z));
			high = Vector2i(MAX(high.x, x), MAX(high.y, z));
		}
	}
	return high.x < 0 ? Rect2i() : Rect2i(low, high - low + Vector2i(1, 1));
}

// The same for everything under the brush.
template <typename F>
Rect2i for_brush(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, F p_apply) {
	const Rect2i rect = LandscapeOps::brush_rect(p_data, p_center, p_brush);
	if (!rect.has_area()) {
		return Rect2i();
	}
	const float spacing = p_data->get_vertex_spacing();
	return for_rect(p_data, rect, [&](int x, int z) {
		const Vector2 ground(x * spacing, z * spacing);
		return p_brush->weight_at(ground - p_center, ground); }, p_apply);
}

} // namespace godot
