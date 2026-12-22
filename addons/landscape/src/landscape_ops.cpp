#include "landscape_ops.h"
#include "landscape_ops_shared.h"

#include <godot_cpp/classes/fast_noise_lite.hpp>

#include <cmath>
#include <vector>

using namespace godot;

namespace {
constexpr float SCULPT_RATE = 10.0f; // Metres per second at full strength.

// Mean of a square of vertices around each vertex of p_rect, taken from the state
// before the brush writes. Rows are summed up front, columns on demand.
class BoxAverage {
	Rect2i rect;
	int k;
	std::vector<float> row_sum;

public:
	template <typename F>
	BoxAverage(const Ref<LandscapeData> &p_data, const Rect2i &p_rect, int p_kernel, F p_read) :
			rect(p_rect), k(CLAMP(p_kernel, 1, 32)) {
		const Vector2i last = p_data->get_vertex_count() - Vector2i(1, 1);
		const int width = rect.size.x + 2 * k, depth = rect.size.y + 2 * k;
		row_sum.resize(size_t(rect.size.x) * depth);
		std::vector<float> row(width);
		for (int z = 0; z < depth; z++) {
			const int64_t base = int64_t(CLAMP(rect.position.y - k + z, 0, last.y)) * (last.x + 1);
			for (int x = 0; x < width; x++) {
				row[x] = p_read(base + CLAMP(rect.position.x - k + x, 0, last.x));
			}
			for (int x = 0; x < rect.size.x; x++) {
				float sum = 0.0f;
				for (int o = 0; o <= 2 * k; o++) {
					sum += row[x + o];
				}
				row_sum[size_t(z) * rect.size.x + x] = sum;
			}
		}
	}

	float at(int p_x, int p_z) const {
		float sum = 0.0f;
		for (int o = 0; o <= 2 * k; o++) {
			sum += row_sum[size_t(p_z - rect.position.y + o) * rect.size.x + (p_x - rect.position.x)];
		}
		return sum / float((2 * k + 1) * (2 * k + 1));
	}
};

// Runs p_target(x, z, index, weight, current) -> new weight (0 to 255) for one layer
// and lets the other layers share what is left.
template <typename F>
Rect2i for_layer(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, int p_layer, F p_target) {
	// Weights are bytes, and a light dab changes them by less than one. Rounding
	// up or down at random keeps the right pace on average.
	static uint32_t dab = 0;
	dab++;
	uint8_t *weights = p_data->weights_ptrw();
	const Rect2i changed = for_brush(p_data, p_center, p_brush, [&](int x, int z, int64_t i, float w) {
		uint8_t *vertex = weights + i * LandscapeData::MAX_LAYERS;
		const float target = CLAMP(p_target(x, z, i, w, float(vertex[p_layer])), 0.0f, 255.0f);
		uint32_t h = uint32_t(i) * 0x9E3779B1u ^ dab * 0x85EBCA77u;
		h = (h ^ (h >> 15)) * 0x2C1B3C6Du;
		h ^= h >> 13;
		const int value = MIN(int(target + float(h & 0xFFFF) / 65536.0f), 255);
		if (value == vertex[p_layer]) {
			return;
		}
		if (p_layer == 0 && vertex[0] == 255) {
			return; // Erasing the only layer: nothing else to show.
		}
		vertex[p_layer] = value;
		LandscapeData::normalize_weights(vertex, 255 - value, p_layer);
	});
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_WEIGHT);
	return changed;
}

bool can_paint(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, int p_layer) {
	return p_layer >= 0 && p_layer < LandscapeData::MAX_LAYERS && LandscapeOps::brush_rect(p_data, p_center, p_brush).has_area();
}
} // namespace

Rect2i LandscapeOps::brush_rect(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush) {
	if (p_data.is_null() || p_brush.is_null() || !p_data->is_valid() || !p_center.is_finite()) {
		return Rect2i();
	}
	const float spacing = p_data->get_vertex_spacing();
	const Vector2 reach(p_brush->get_radius(), p_brush->get_radius());
	const Vector2 last = Vector2(p_data->get_vertex_count() - Vector2i(1, 1));
	const Vector2 from = ((p_center - reach) / spacing).ceil().max(Vector2());
	const Vector2 to = ((p_center + reach) / spacing).floor().min(last);
	if (to.x < from.x || to.y < from.y) {
		return Rect2i();
	}
	return Rect2i(Vector2i(from), Vector2i(to - from) + Vector2i(1, 1));
}

Rect2i LandscapeOps::sculpt(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta) {
	if (!brush_rect(p_data, p_center, p_brush).has_area()) {
		return Rect2i();
	}
	float *heights = p_data->heights_ptrw();
	const float amount = p_brush->get_strength() * p_delta * SCULPT_RATE * (p_brush->is_inverted() ? -1.0f : 1.0f);
	const Rect2i changed = for_brush(p_data, p_center, p_brush, [&](int, int, int64_t i, float w) {
		heights[i] += amount * w;
	});
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_HEIGHT);
	return changed;
}

Rect2i LandscapeOps::smooth(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_kernel) {
	const Rect2i rect = brush_rect(p_data, p_center, p_brush);
	if (!rect.has_area()) {
		return Rect2i();
	}
	float *heights = p_data->heights_ptrw();
	const BoxAverage average(p_data, rect, p_kernel, [&](int64_t i) { return heights[i]; });
	const float factor = blend_factor(p_brush, p_delta);
	const Rect2i changed = for_brush(p_data, p_center, p_brush, [&](int x, int z, int64_t i, float w) {
		heights[i] += (average.at(x, z) - heights[i]) * MIN(factor * w, 1.0f);
	});
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_HEIGHT);
	return changed;
}

Rect2i LandscapeOps::flatten(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, const Vector3 &p_anchor, int p_mode, const Vector3 &p_normal) {
	if (!brush_rect(p_data, p_center, p_brush).has_area()) {
		return Rect2i();
	}
	ERR_FAIL_COND_V_MSG(p_normal.y < 0.01f, Rect2i(), "Flatten needs a plane that is not vertical.");
	float *heights = p_data->heights_ptrw();
	const float spacing = p_data->get_vertex_spacing();
	const float factor = blend_factor(p_brush, p_delta);
	const Rect2i changed = for_brush(p_data, p_center, p_brush, [&](int x, int z, int64_t i, float w) {
		const float target = p_anchor.y - (p_normal.x * (x * spacing - p_anchor.x) + p_normal.z * (z * spacing - p_anchor.z)) / p_normal.y;
		const float difference = target - heights[i];
		if ((p_mode == FLATTEN_RAISE && difference < 0.0f) || (p_mode == FLATTEN_LOWER && difference > 0.0f)) {
			return;
		}
		heights[i] += difference * MIN(factor * w, 1.0f);
	});
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_HEIGHT);
	return changed;
}

Rect2i LandscapeOps::paint_weight(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_layer, float p_limit) {
	if (!can_paint(p_data, p_center, p_brush, p_layer)) {
		return Rect2i();
	}
	const float amount = blend_factor(p_brush, p_delta) * 255.0f * (p_brush->is_inverted() ? -1.0f : 1.0f);
	const float limit = std::round(CLAMP(p_limit, 0.0f, 1.0f) * 255.0f);
	return for_layer(p_data, p_center, p_brush, p_layer, [&](int, int, int64_t, float w, float current) {
		return amount > 0.0f ? MAX(current, MIN(current + amount * w, limit)) : current + amount * w;
	});
}

Rect2i LandscapeOps::smooth_weight(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_layer, int p_kernel) {
	if (!can_paint(p_data, p_center, p_brush, p_layer)) {
		return Rect2i();
	}
	const uint8_t *weights = p_data->weights_ptr();
	const BoxAverage average(p_data, brush_rect(p_data, p_center, p_brush), p_kernel, [&](int64_t i) {
		return float(weights[i * LandscapeData::MAX_LAYERS + p_layer]);
	});
	const float factor = blend_factor(p_brush, p_delta);
	return for_layer(p_data, p_center, p_brush, p_layer, [&](int x, int z, int64_t, float w, float current) {
		return current + (average.at(x, z) - current) * MIN(factor * w, 1.0f);
	});
}

Rect2i LandscapeOps::noise_weight(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_layer, int p_seed, float p_scale) {
	if (!can_paint(p_data, p_center, p_brush, p_layer)) {
		return Rect2i();
	}
	Ref<FastNoiseLite> noise;
	noise.instantiate();
	noise->set_seed(p_seed);
	noise->set_frequency(1.0f / MAX(p_scale, 0.1f));
	noise->set_fractal_octaves(3);
	const float spacing = p_data->get_vertex_spacing();
	const float amount = blend_factor(p_brush, p_delta) * 255.0f * (p_brush->is_inverted() ? -1.0f : 1.0f);
	return for_layer(p_data, p_center, p_brush, p_layer, [&](int x, int z, int64_t, float w, float current) {
		// Simplex noise rarely leaves +-0.5, so stretch it a little.
		return current + CLAMP(noise->get_noise_2d(x * spacing, z * spacing) * 2.0f, -1.0f, 1.0f) * amount * w;
	});
}

void LandscapeOps::_bind_methods() {
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("paint_weight", "data", "center", "brush", "delta", "layer", "limit"), &LandscapeOps::paint_weight, DEFVAL(1.0f));
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("smooth_weight", "data", "center", "brush", "delta", "layer", "kernel"), &LandscapeOps::smooth_weight, DEFVAL(4));
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("noise_weight", "data", "center", "brush", "delta", "layer", "seed", "scale"), &LandscapeOps::noise_weight);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("brush_rect", "data", "center", "brush"), &LandscapeOps::brush_rect);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("sculpt", "data", "center", "brush", "delta"), &LandscapeOps::sculpt);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("smooth", "data", "center", "brush", "delta", "kernel"), &LandscapeOps::smooth, DEFVAL(4));
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("flatten", "data", "center", "brush", "delta", "anchor", "mode", "normal"), &LandscapeOps::flatten, DEFVAL(FLATTEN_BOTH), DEFVAL(Vector3(0, 1, 0)));
	bind_advanced();
	BIND_ENUM_CONSTANT(FLATTEN_BOTH);
	BIND_ENUM_CONSTANT(FLATTEN_RAISE);
	BIND_ENUM_CONSTANT(FLATTEN_LOWER);
}
