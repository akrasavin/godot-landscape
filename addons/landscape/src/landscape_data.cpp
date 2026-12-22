#include "landscape_data.h"

#include <godot_cpp/classes/dir_access.hpp>
#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/project_settings.hpp>
#include <godot_cpp/classes/resource_loader.hpp>
#include <godot_cpp/classes/resource_saver.hpp>
#include <godot_cpp/classes/resource_uid.hpp>

#include <cmath>
#include <cstring>
#include <limits>

using namespace godot;

namespace {
struct SnapshotHeader {
	uint32_t magic;
	int32_t x, z, width, depth;
	int32_t raw_size;
};
constexpr uint32_t SNAPSHOT_MAGIC = 0x504E534C; // "LSNP"
constexpr int BYTES_PER_VERTEX = sizeof(float) + LandscapeData::MAX_LAYERS + 1;
} // namespace

String LandscapeData::get_size_problem(int p_quads, const Vector2i &p_components) {
	if (p_quads != 31 && p_quads != 63 && p_quads != 127 && p_quads != 255) {
		return "Landscape component size must be 31, 63, 127 or 255 quads.";
	}
	if (p_components.x < 1 || p_components.y < 1) {
		return "A landscape needs at least one chunk.";
	}
	if (int64_t(p_components.x) * p_components.y > MAX_COMPONENTS) {
		return "A landscape can have at most 2048 chunks. Use larger chunks.";
	}
	if ((int64_t(p_components.x) * p_quads + 1) * (int64_t(p_components.y) * p_quads + 1) > MAX_VERTICES) {
		return "This landscape would be too large. Use fewer chunks or more space between points.";
	}
	return String();
}

void LandscapeData::create(int p_quads, const Vector2i &p_components, float p_spacing) {
	const String problem = get_size_problem(p_quads, p_components);
	ERR_FAIL_COND_MSG(!problem.is_empty(), problem);
	ERR_FAIL_COND_MSG(!(p_spacing > 0.0f), "Landscape vertex spacing must be above zero.");
	component_quads = p_quads;
	components = p_components;
	vertex_spacing = p_spacing;
	layer_count = 1;
	const Vector2i count = get_vertex_count();
	const int64_t total = int64_t(count.x) * count.y;
	heights.resize(total);
	heights.fill(0.0f);
	weights.resize(total * MAX_LAYERS);
	weights.fill(0);
	uint8_t *w = weights.ptrw();
	for (int64_t i = 0; i < total; i++) {
		w[i * MAX_LAYERS] = 255;
	}
	holes.resize(total);
	holes.fill(0);
	hole_version = 1;
	component_active.resize(int64_t(components.x) * components.y);
	component_active.fill(1);
	emit_changed();
	emit_changed_region(Rect2i(Vector2i(), count), CHANNEL_ALL);
}

bool LandscapeData::is_valid() const {
	if (component_quads < 1 || components.x < 1 || components.y < 1) {
		return false;
	}
	const Vector2i count = get_vertex_count();
	const int64_t total = int64_t(count.x) * count.y;
	return heights.size() == total && weights.size() == total * MAX_LAYERS && holes.size() == total && component_active.size() == int64_t(components.x) * components.y;
}

void LandscapeData::set_layer_count(int p_value) {
	layer_count = CLAMP(p_value, 1, MAX_LAYERS);
}

Vector2i LandscapeData::get_vertex_count() const {
	return components * component_quads + Vector2i(1, 1);
}

bool LandscapeData::has_vertex(int p_x, int p_z) const {
	return is_valid() && p_x >= 0 && p_z >= 0 && p_x <= components.x * component_quads && p_z <= components.y * component_quads;
}

float LandscapeData::get_height(int p_x, int p_z) const {
	return has_vertex(p_x, p_z) ? heights[int64_t(p_z) * get_vertex_count().x + p_x] : 0.0f;
}

void LandscapeData::set_height(int p_x, int p_z, float p_height) {
	if (!has_vertex(p_x, p_z)) {
		return;
	}
	heights.ptrw()[int64_t(p_z) * get_vertex_count().x + p_x] = p_height;
	emit_changed_region(Rect2i(p_x, p_z, 1, 1), CHANNEL_HEIGHT);
}

int LandscapeData::get_weight(int p_x, int p_z, int p_layer) const {
	if (!has_vertex(p_x, p_z) || p_layer < 0 || p_layer >= MAX_LAYERS) {
		return 0;
	}
	return weights[(int64_t(p_z) * get_vertex_count().x + p_x) * MAX_LAYERS + p_layer];
}

void LandscapeData::set_weights(int p_x, int p_z, const PackedByteArray &p_weights) {
	ERR_FAIL_COND_MSG(p_weights.size() != MAX_LAYERS, "set_weights needs 8 values.");
	if (!has_vertex(p_x, p_z)) {
		return;
	}
	memcpy(weights.ptrw() + (int64_t(p_z) * get_vertex_count().x + p_x) * MAX_LAYERS, p_weights.ptr(), MAX_LAYERS);
	emit_changed_region(Rect2i(p_x, p_z, 1, 1), CHANNEL_WEIGHT);
}

void LandscapeData::normalize_weights(uint8_t *r_weights, int p_total, int p_skip) {
	int sum = 0;
	for (int l = 0; l < MAX_LAYERS; l++) {
		sum += l == p_skip ? 0 : r_weights[l];
	}
	if (sum == p_total) {
		return;
	}
	if (sum == 0) {
		r_weights[p_skip == 0 ? 1 : 0] = p_total;
		return;
	}
	int remainder[MAX_LAYERS];
	int rest = p_total;
	for (int l = 0; l < MAX_LAYERS; l++) {
		remainder[l] = -1;
		if (l != p_skip) {
			const int scaled = r_weights[l] * p_total;
			remainder[l] = r_weights[l] > 0 ? scaled % sum : -1;
			r_weights[l] = scaled / sum;
			rest -= r_weights[l];
		}
	}
	for (; rest > 0; rest--) {
		int best = 0;
		for (int l = 1; l < MAX_LAYERS; l++) {
			best = remainder[l] > remainder[best] ? l : best;
		}
		r_weights[best]++;
		remainder[best] = -1;
	}
}

void LandscapeData::remap_layers(const PackedInt32Array &p_order) {
	ERR_FAIL_COND_MSG(!is_valid() || p_order.size() > MAX_LAYERS, "remap_layers needs up to 8 layers.");
	uint8_t *w = weights.ptrw();
	for (int64_t i = 0; i < weights.size(); i += MAX_LAYERS) {
		uint8_t old[MAX_LAYERS];
		memcpy(old, w + i, MAX_LAYERS);
		for (int l = 0; l < MAX_LAYERS; l++) {
			const int from = l < p_order.size() ? p_order[l] : -1;
			w[i + l] = from >= 0 && from < MAX_LAYERS ? old[from] : 0;
		}
		normalize_weights(w + i, 255);
	}
	emit_changed_region(Rect2i(Vector2i(), get_vertex_count()), CHANNEL_WEIGHT);
}

bool LandscapeData::is_hole(int p_x, int p_z) const {
	return has_vertex(p_x, p_z) && holes[int64_t(p_z) * get_vertex_count().x + p_x] != 0;
}

bool LandscapeData::is_user_hole(int p_x, int p_z) const {
	return has_vertex(p_x, p_z) && (holes[int64_t(p_z) * get_vertex_count().x + p_x] & HOLE_USER) != 0;
}

TypedArray<Vector2i> LandscapeData::get_cut_cells() const {
	TypedArray<Vector2i> out;
	const int64_t stride = MAX(get_vertex_count().x, 1);
	const uint8_t *o = holes.ptr();
	for (int64_t i = 0; i < holes.size(); i++) {
		if (o[i] & HOLE_PIECE) {
			out.push_back(Vector2i(int(i % stride), int(i / stride)));
		}
	}
	return out;
}

void LandscapeData::set_hole(int p_x, int p_z, bool p_hole) {
	if (!has_vertex(p_x, p_z)) {
		return;
	}
	uint8_t &hole = holes.ptrw()[int64_t(p_z) * get_vertex_count().x + p_x];
	hole = (hole & HOLE_PIECE) | (p_hole ? HOLE_USER : 0);
	emit_changed_region(Rect2i(p_x, p_z, 1, 1), CHANNEL_HOLE);
}

void LandscapeData::set_holes(const PackedByteArray &p_value) {
	const PackedByteArray before = holes;
	holes = p_value;
	uint8_t *o = holes.ptrw();
	const bool same_grid = before.size() == holes.size();
	for (int64_t i = 0; i < holes.size(); i++) {
		o[i] = (o[i] ? HOLE_USER : 0) | (same_grid ? before[i] & HOLE_PIECE : 0);
	}
}

PackedByteArray LandscapeData::get_holes() const {
	PackedByteArray out = holes;
	uint8_t *o = out.ptrw();
	for (int64_t i = 0; i < out.size(); i++) {
		o[i] &= HOLE_USER;
	}
	return out;
}

bool LandscapeData::set_cut(const Rect2i &p_cells, bool p_open, bool p_from_file) {
	const Rect2i r = clip_rect(p_cells);
	const int64_t stride = get_vertex_count().x;
	const bool is_old = hole_version == 0 && p_from_file;
	bool any = false;
	uint8_t *o = r.has_area() ? holes.ptrw() : nullptr;
	for (int z = r.position.y; z < r.position.y + r.size.y; z++) {
		for (int x = r.position.x; x < r.position.x + r.size.x; x++) {
			uint8_t &hole = o[z * stride + x];
			const uint8_t wanted = p_open ? (is_old ? 0 : hole & HOLE_USER) | HOLE_PIECE : hole & HOLE_USER;
			any = any || (wanted != 0) != (hole != 0);
			hole = wanted;
		}
	}
	// The old file still has this hole.
	modified = modified || (any && is_old && !p_open);
	if (any) {
		emit_signal("region_changed", r, CHANNEL_HOLE);
	}
	return any;
}

bool LandscapeData::is_component_active(const Vector2i &p_component) const {
	if (p_component.x < 0 || p_component.y < 0 || p_component.x >= components.x || p_component.y >= components.y) {
		return false;
	}
	const int64_t i = int64_t(p_component.y) * components.x + p_component.x;
	return i < component_active.size() && component_active[i] != 0;
}

void LandscapeData::set_component_active(const Vector2i &p_component, bool p_active) {
	ERR_FAIL_COND_MSG(!is_valid() || p_component.x < 0 || p_component.y < 0 || p_component.x >= components.x || p_component.y >= components.y, "Landscape component is outside the grid.");
	component_active.ptrw()[int64_t(p_component.y) * components.x + p_component.x] = p_active ? 1 : 0;
	emit_changed();
	emit_changed_region(component_rect(p_component), CHANNEL_ALL);
}

Vector2i LandscapeData::component_of_vertex(int p_x, int p_z) const {
	if (component_quads < 1) {
		return Vector2i();
	}
	return Vector2i(CLAMP(p_x / component_quads, 0, components.x - 1), CLAMP(p_z / component_quads, 0, components.y - 1));
}

Rect2i LandscapeData::clip_rect(const Rect2i &p_rect) const {
	return is_valid() ? p_rect.intersection(Rect2i(Vector2i(), get_vertex_count())) : Rect2i();
}

Rect2i LandscapeData::component_range(const Rect2i &p_rect) const {
	const Rect2i r = clip_rect(p_rect);
	if (!r.has_area()) {
		return Rect2i();
	}
	const Vector2i last = r.position + r.size - Vector2i(1, 1);
	// A vertex on a border also belongs to the component before it.
	const Vector2i from((MAX(r.position.x - 1, 0)) / component_quads, (MAX(r.position.y - 1, 0)) / component_quads);
	const Vector2i to = component_of_vertex(last.x, last.y);
	return Rect2i(from, to - from + Vector2i(1, 1));
}

TypedArray<Vector2i> LandscapeData::components_in_rect(const Rect2i &p_rect) const {
	TypedArray<Vector2i> out;
	const Rect2i range = component_range(p_rect);
	for (int z = range.position.y; z < range.position.y + range.size.y; z++) {
		for (int x = range.position.x; x < range.position.x + range.size.x; x++) {
			out.push_back(Vector2i(x, z));
		}
	}
	return out;
}

Rect2i LandscapeData::component_rect(const Vector2i &p_component) const {
	return Rect2i(p_component * component_quads, Vector2i(component_quads + 1, component_quads + 1));
}

bool LandscapeData::is_vertex_active(int p_x, int p_z) const {
	const Rect2i range = component_range(Rect2i(p_x, p_z, 1, 1));
	for (int z = range.position.y; z < range.position.y + range.size.y; z++) {
		for (int x = range.position.x; x < range.position.x + range.size.x; x++) {
			if (is_component_active(Vector2i(x, z))) {
				return true;
			}
		}
	}
	return false;
}

bool LandscapeData::find_cell(const Vector2 &p_local, Vector2i &r_cell, Vector2 &r_fraction, bool p_ignore_holes) const {
	if (!is_valid()) {
		return false;
	}
	const Vector2 v = p_local / vertex_spacing;
	const Vector2i last = components * component_quads;
	// Written so that NAN fails too.
	if (!(v.x >= 0.0f && v.y >= 0.0f && v.x <= last.x && v.y <= last.y)) {
		return false;
	}
	const Vector2i base(MIN(int(v.x), last.x - 1), MIN(int(v.y), last.y - 1));
	// On a component border the cell before it counts as well.
	for (int dz = 0; dz <= (v.y == base.y && base.y > 0 ? 1 : 0); dz++) {
		for (int dx = 0; dx <= (v.x == base.x && base.x > 0 ? 1 : 0); dx++) {
			const Vector2i cell = base - Vector2i(dx, dz);
			if (!is_component_active(cell / component_quads)) {
				continue;
			}
			if (!p_ignore_holes && is_hole(cell.x, cell.y)) {
				return false;
			}
			r_cell = cell;
			r_fraction = v - Vector2(cell);
			return true;
		}
	}
	return false;
}

float LandscapeData::sample_height(const Vector2 &p_local, bool p_ignore_holes) const {
	Vector2i c;
	Vector2 f;
	if (!find_cell(p_local, c, f, p_ignore_holes)) {
		return std::numeric_limits<float>::quiet_NaN();
	}
	const float a = Math::lerp(get_height(c.x, c.y), get_height(c.x + 1, c.y), float(f.x));
	const float b = Math::lerp(get_height(c.x, c.y + 1), get_height(c.x + 1, c.y + 1), float(f.x));
	return Math::lerp(a, b, float(f.y));
}

float LandscapeData::clamped_height(const Vector2 &p_local) const {
	if (!is_valid()) {
		return 0.0f;
	}
	const Vector2i last = components * component_quads;
	const Vector2 v = p_local / vertex_spacing;
	return get_height(int(CLAMP(v.x, 0.0f, float(last.x)) + 0.5f), int(CLAMP(v.y, 0.0f, float(last.y)) + 0.5f));
}

Vector3 LandscapeData::sample_normal(const Vector2 &p_local) const {
	Vector2i c;
	Vector2 f;
	if (!find_cell(p_local, c, f)) {
		return Vector3(0, 1, 0);
	}
	const float h00 = get_height(c.x, c.y), h10 = get_height(c.x + 1, c.y);
	const float h01 = get_height(c.x, c.y + 1), h11 = get_height(c.x + 1, c.y + 1);
	const float dx = Math::lerp(h10 - h00, h11 - h01, float(f.y));
	const float dz = Math::lerp(h01 - h00, h11 - h10, float(f.x));
	return Vector3(-dx, vertex_spacing, -dz).normalized();
}

void LandscapeData::regrid(int p_quads, const Vector2i &p_components, float p_spacing, double p_scale, const Vector2i &p_shift, const PackedByteArray &p_active) {
	const Vector2i old_last = components * component_quads;
	const int64_t old_stride = old_last.x + 1;
	const Vector2i count = p_components * p_quads + Vector2i(1, 1);
	const int64_t total = int64_t(count.x) * count.y;
	PackedFloat32Array new_heights;
	PackedByteArray new_weights, new_holes;
	new_heights.resize(total);
	new_weights.resize(total * MAX_LAYERS);
	new_holes.resize(total);
	const float *h = heights.ptr();
	const uint8_t *w = weights.ptr();
	float *out_h = new_heights.ptrw();
	uint8_t *out_w = new_weights.ptrw();
	uint8_t *out_o = new_holes.ptrw();
	for (int z = 0; z < count.y; z++) {
		const double vz = CLAMP(z * p_scale - p_shift.y, 0.0, double(old_last.y));
		const int z0 = MIN(int(vz), old_last.y - 1);
		const float fz = float(vz - z0);
		const double cell_z = std::floor((z + 0.5) * p_scale - p_shift.y);
		for (int x = 0; x < count.x; x++, out_h++, out_o++, out_w += MAX_LAYERS) {
			const double vx = CLAMP(x * p_scale - p_shift.x, 0.0, double(old_last.x));
			const int x0 = MIN(int(vx), old_last.x - 1);
			const float fx = float(vx - x0);
			const int64_t i = z0 * old_stride + x0;
			const int64_t corner[4] = { i, i + 1, i + old_stride, i + old_stride + 1 };
			const float share[4] = { (1.0f - fx) * (1.0f - fz), fx * (1.0f - fz), (1.0f - fx) * fz, fx * fz };
			float height = 0.0f;
			float paint[MAX_LAYERS] = {};
			for (int c = 0; c < 4; c++) {
				height += h[corner[c]] * share[c];
				for (int l = 0; l < MAX_LAYERS; l++) {
					paint[l] += w[corner[c] * MAX_LAYERS + l] * share[c];
				}
			}
			*out_h = height;
			for (int l = 0; l < MAX_LAYERS; l++) {
				out_w[l] = uint8_t(MIN(paint[l] + 0.5f, 255.0f));
			}
			normalize_weights(out_w, 255);
			const double cell_x = std::floor((x + 0.5) * p_scale - p_shift.x);
			const bool inside = cell_x >= 0.0 && cell_z >= 0.0 && cell_x < old_last.x && cell_z < old_last.y;
			*out_o = inside ? holes[int64_t(cell_z) * old_stride + int64_t(cell_x)] & HOLE_USER : 0;
		}
	}
	component_quads = p_quads;
	components = p_components;
	vertex_spacing = p_spacing;
	heights = new_heights;
	weights = new_weights;
	holes = new_holes;
	component_active = p_active;
	emit_changed();
	emit_changed_region(Rect2i(Vector2i(), count), CHANNEL_ALL);
}

Vector2i LandscapeData::get_resampled_components(const Vector2 &p_size, int p_quads, float p_spacing) {
	const double side = double(p_quads) * p_spacing;
	if (!(side > 0.0)) {
		return Vector2i();
	}
	// The margin keeps rounding from adding a chunk to an even fit.
	const double x = std::ceil(p_size.x / side - 0.0001), z = std::ceil(p_size.y / side - 0.0001);
	return Vector2i(int(CLAMP(x, 1.0, 1000000.0)), int(CLAMP(z, 1.0, 1000000.0)));
}

void LandscapeData::resample(int p_quads, float p_spacing) {
	ERR_FAIL_COND_MSG(!is_valid(), "The landscape has no terrain data.");
	ERR_FAIL_COND_MSG(!(p_spacing > 0.0f), "Landscape vertex spacing must be above zero.");
	const float old_side = component_quads * vertex_spacing;
	const Vector2i target = get_resampled_components(Vector2(components) * old_side, p_quads, p_spacing);
	const String problem = get_size_problem(p_quads, target);
	ERR_FAIL_COND_MSG(!problem.is_empty(), problem);
	const double ratio = double(p_quads) * p_spacing / old_side;
	PackedByteArray active;
	active.resize(int64_t(target.x) * target.y);
	uint8_t *a = active.ptrw();
	for (int z = 0; z < target.y; z++) {
		for (int x = 0; x < target.x; x++) {
			// Kept when any ground that was there lies inside it.
			bool on = false;
			for (int oz = int(z * ratio + 0.001); oz < MIN((z + 1) * ratio - 0.001, components.y); oz++) {
				for (int ox = int(x * ratio + 0.001); ox < MIN((x + 1) * ratio - 0.001, components.x); ox++) {
					on = on || is_component_active(Vector2i(ox, oz));
				}
			}
			*a++ = on ? 1 : 0;
		}
	}
	regrid(p_quads, target, p_spacing, double(p_spacing) / vertex_spacing, Vector2i(), active);
}

Vector2i LandscapeData::expand_to_include(const Vector2i &p_component) {
	ERR_FAIL_COND_V_MSG(!is_valid(), Vector2i(), "The landscape has no terrain data.");
	const Vector2i offset(MAX(-p_component.x, 0), MAX(-p_component.y, 0));
	const Vector2i size(MAX(components.x, p_component.x + 1) + offset.x, MAX(components.y, p_component.y + 1) + offset.y);
	const Vector2i target = p_component + offset;
	if (size == components) {
		set_component_active(target, true);
		return Vector2i();
	}
	const String problem = get_size_problem(component_quads, size);
	ERR_FAIL_COND_V_MSG(!problem.is_empty(), Vector2i(), problem);
	PackedByteArray active;
	active.resize(int64_t(size.x) * size.y);
	uint8_t *a = active.ptrw();
	for (int z = 0; z < size.y; z++) {
		for (int x = 0; x < size.x; x++) {
			*a++ = Vector2i(x, z) == target || is_component_active(Vector2i(x, z) - offset) ? 1 : 0;
		}
	}
	regrid(component_quads, size, vertex_spacing, 1.0, offset * component_quads, active);
	return offset;
}

void LandscapeData::stretch(const float *p_from, const Vector2i &p_from_size, float *r_to, const Vector2i &p_to_size) {
	const Vector2i last = p_from_size - Vector2i(1, 1);
	for (int z = 0; z < p_to_size.y; z++) {
		const double vz = double(z) * last.y / MAX(p_to_size.y - 1, 1);
		const int z0 = int(vz), z1 = MIN(z0 + 1, last.y);
		const float *row0 = p_from + int64_t(z0) * p_from_size.x;
		const float *row1 = p_from + int64_t(z1) * p_from_size.x;
		for (int x = 0; x < p_to_size.x; x++) {
			const double vx = double(x) * last.x / MAX(p_to_size.x - 1, 1);
			const int x0 = int(vx), x1 = MIN(x0 + 1, last.x);
			const float a = Math::lerp(row0[x0], row0[x1], float(vx - x0));
			const float b = Math::lerp(row1[x0], row1[x1], float(vx - x0));
			*r_to++ = Math::lerp(a, b, float(vz - z0));
		}
	}
}

void LandscapeData::set_heights_image(const Ref<Image> &p_image) {
	ERR_FAIL_COND_MSG(!is_valid(), "The landscape has no terrain data.");
	ERR_FAIL_COND_MSG(p_image.is_null() || p_image->is_empty() || p_image->get_format() != Image::FORMAT_RF, "set_heights_image needs an image in the RF format.");
	const PackedByteArray bytes = p_image->get_data();
	stretch(reinterpret_cast<const float *>(bytes.ptr()), p_image->get_size(), heights.ptrw(), get_vertex_count());
	emit_changed_region(Rect2i(Vector2i(), get_vertex_count()), CHANNEL_HEIGHT);
}

Dictionary LandscapeData::get_state(bool p_cells) const {
	Dictionary state;
	state["active"] = component_active;
	if (p_cells) {
		state["quads"] = component_quads;
		state["components"] = components;
		state["spacing"] = vertex_spacing;
		state["cells"] = snapshot(Rect2i(Vector2i(), get_vertex_count()));
	}
	return state;
}

void LandscapeData::set_state(const Dictionary &p_state) {
	if (p_state.has("cells")) {
		component_quads = p_state["quads"];
		components = p_state["components"];
		vertex_spacing = p_state["spacing"];
		const Vector2i count = get_vertex_count();
		const int64_t total = int64_t(count.x) * count.y;
		heights.resize(total);
		weights.resize(total * MAX_LAYERS);
		holes.resize(total);
		holes.fill(0); // Pieces open their ground again on "changed".
	}
	component_active = p_state["active"];
	emit_changed();
	if (p_state.has("cells")) {
		(void)restore(p_state["cells"]);
	} else {
		emit_changed_region(Rect2i(Vector2i(), get_vertex_count()), CHANNEL_ALL);
	}
}

void LandscapeData::emit_changed_region(const Rect2i &p_rect, int p_channels) {
	const Rect2i r = clip_rect(p_rect);
	if (r.has_area()) {
		modified = true;
		emit_signal("region_changed", r, p_channels);
	}
}

PackedByteArray LandscapeData::snapshot(const Rect2i &p_rect) const {
	const Rect2i r = clip_rect(p_rect);
	if (!r.has_area()) {
		return PackedByteArray();
	}
	PackedByteArray raw;
	raw.resize(int64_t(r.size.x) * r.size.y * BYTES_PER_VERTEX);
	uint8_t *dst = raw.ptrw();
	const int64_t stride = get_vertex_count().x;
	for (int z = r.position.y; z < r.position.y + r.size.y; z++) {
		const int64_t row = z * stride + r.position.x;
		memcpy(dst, heights.ptr() + row, r.size.x * sizeof(float));
		dst += r.size.x * sizeof(float);
		memcpy(dst, weights.ptr() + row * MAX_LAYERS, r.size.x * MAX_LAYERS);
		dst += r.size.x * MAX_LAYERS;
		for (int x = 0; x < r.size.x; x++) {
			*dst++ = holes.ptr()[row + x] & HOLE_USER;
		}
	}
	const PackedByteArray packed = raw.compress(FileAccess::COMPRESSION_ZSTD);
	const SnapshotHeader header = { SNAPSHOT_MAGIC, r.position.x, r.position.y, r.size.x, r.size.y, int32_t(raw.size()) };
	PackedByteArray out;
	out.resize(sizeof(header) + packed.size());
	memcpy(out.ptrw(), &header, sizeof(header));
	memcpy(out.ptrw() + sizeof(header), packed.ptr(), packed.size());
	return out;
}

Rect2i LandscapeData::restore(const PackedByteArray &p_snapshot) {
	SnapshotHeader header = {};
	if (p_snapshot.size() > int64_t(sizeof(header))) {
		memcpy(&header, p_snapshot.ptr(), sizeof(header));
	}
	ERR_FAIL_COND_V_MSG(header.magic != SNAPSHOT_MAGIC, Rect2i(), "Not a landscape snapshot.");
	const Rect2i r(header.x, header.z, header.width, header.depth);
	ERR_FAIL_COND_V_MSG(clip_rect(r) != r || header.raw_size != int64_t(r.size.x) * r.size.y * BYTES_PER_VERTEX, Rect2i(), "The snapshot does not fit this landscape.");
	const PackedByteArray raw = p_snapshot.slice(sizeof(header)).decompress(header.raw_size, FileAccess::COMPRESSION_ZSTD);
	ERR_FAIL_COND_V_MSG(raw.size() != header.raw_size, Rect2i(), "The landscape snapshot is damaged.");
	const uint8_t *src = raw.ptr();
	float *h = heights.ptrw();
	uint8_t *w = weights.ptrw();
	uint8_t *o = holes.ptrw();
	const int64_t stride = get_vertex_count().x;
	for (int z = r.position.y; z < r.position.y + r.size.y; z++) {
		const int64_t row = z * stride + r.position.x;
		memcpy(h + row, src, r.size.x * sizeof(float));
		src += r.size.x * sizeof(float);
		memcpy(w + row * MAX_LAYERS, src, r.size.x * MAX_LAYERS);
		src += r.size.x * MAX_LAYERS;
		for (int x = 0; x < r.size.x; x++) {
			o[row + x] = (o[row + x] & HOLE_PIECE) | (*src++ & HOLE_USER);
		}
	}
	emit_changed_region(r, CHANNEL_ALL);
	return r;
}

Error LandscapeData::save_atomic(const String &p_path) {
	ERR_FAIL_COND_V_MSG(!is_valid(), ERR_INVALID_DATA, "Refusing to save an empty or damaged landscape.");
	ERR_FAIL_COND_V_MSG(p_path.get_extension() != "res", ERR_INVALID_PARAMETER, "Landscape data must be saved as a .res file.");
	const String temp = p_path.get_basename() + ".tmp.res";
	hole_version = 1;
	const int64_t uid = ResourceLoader::get_singleton()->exists(p_path) ? ResourceLoader::get_singleton()->get_resource_uid(p_path) : int64_t(ResourceUID::INVALID_ID);
	Error err = ResourceSaver::get_singleton()->save(Ref<Resource>(this), temp, ResourceSaver::FLAG_COMPRESS);
	ERR_FAIL_COND_V_MSG(err != OK, err, "Could not write landscape data to " + temp);
	if (uid != ResourceUID::INVALID_ID) {
		// Scenes point at the file by UID, so it has to survive the swap.
		ResourceSaver::get_singleton()->set_uid(temp, uid);
	}
	ProjectSettings *settings = ProjectSettings::get_singleton();
	err = DirAccess::rename_absolute(settings->globalize_path(temp), settings->globalize_path(p_path));
	ERR_FAIL_COND_V_MSG(err != OK, err, "Could not replace " + p_path + "; the new data is in " + temp);
	// Writing the temporary file registered the UID for it; point it at the real one,
	// or scenes opened later in this session would not find their terrain.
	const int64_t saved_uid = ResourceLoader::get_singleton()->get_resource_uid(p_path);
	if (saved_uid != ResourceUID::INVALID_ID) {
		ResourceUID *uids = ResourceUID::get_singleton();
		if (uids->has_id(saved_uid)) {
			uids->set_id(saved_uid, p_path);
		} else {
			uids->add_id(saved_uid, p_path);
		}
	}
	take_over_path(p_path);
	modified = false;
	return OK;
}

void LandscapeData::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create", "component_quads", "components", "vertex_spacing"), &LandscapeData::create);
	ClassDB::bind_static_method("LandscapeData", D_METHOD("get_size_problem", "component_quads", "components"), &LandscapeData::get_size_problem);
	ClassDB::bind_static_method("LandscapeData", D_METHOD("get_resampled_components", "size", "component_quads", "vertex_spacing"), &LandscapeData::get_resampled_components);
	ClassDB::bind_method(D_METHOD("resample", "component_quads", "vertex_spacing"), &LandscapeData::resample);
	ClassDB::bind_method(D_METHOD("expand_to_include", "component"), &LandscapeData::expand_to_include);
	ClassDB::bind_method(D_METHOD("set_heights_image", "image"), &LandscapeData::set_heights_image);
	ClassDB::bind_method(D_METHOD("get_state", "cells"), &LandscapeData::get_state, DEFVAL(true));
	ClassDB::bind_method(D_METHOD("set_state", "state"), &LandscapeData::set_state);
	ClassDB::bind_method(D_METHOD("clamped_height", "local_xz"), &LandscapeData::clamped_height);
	ClassDB::bind_method(D_METHOD("is_valid"), &LandscapeData::is_valid);
	ClassDB::bind_method(D_METHOD("set_component_quads", "value"), &LandscapeData::set_component_quads);
	ClassDB::bind_method(D_METHOD("get_component_quads"), &LandscapeData::get_component_quads);
	ClassDB::bind_method(D_METHOD("set_components", "value"), &LandscapeData::set_components);
	ClassDB::bind_method(D_METHOD("get_components"), &LandscapeData::get_components);
	ClassDB::bind_method(D_METHOD("set_vertex_spacing", "value"), &LandscapeData::set_vertex_spacing);
	ClassDB::bind_method(D_METHOD("get_vertex_spacing"), &LandscapeData::get_vertex_spacing);
	ClassDB::bind_method(D_METHOD("set_layer_count", "value"), &LandscapeData::set_layer_count);
	ClassDB::bind_method(D_METHOD("get_layer_count"), &LandscapeData::get_layer_count);
	ClassDB::bind_method(D_METHOD("set_heights", "value"), &LandscapeData::set_heights);
	ClassDB::bind_method(D_METHOD("get_heights"), &LandscapeData::get_heights);
	ClassDB::bind_method(D_METHOD("set_weights_array", "value"), &LandscapeData::set_weights_array);
	ClassDB::bind_method(D_METHOD("get_weights_array"), &LandscapeData::get_weights_array);
	ClassDB::bind_method(D_METHOD("set_holes", "value"), &LandscapeData::set_holes);
	ClassDB::bind_method(D_METHOD("get_holes"), &LandscapeData::get_holes);
	ClassDB::bind_method(D_METHOD("set_component_active_array", "value"), &LandscapeData::set_component_active_array);
	ClassDB::bind_method(D_METHOD("get_component_active_array"), &LandscapeData::get_component_active_array);
	ClassDB::bind_method(D_METHOD("get_vertex_count"), &LandscapeData::get_vertex_count);
	ClassDB::bind_method(D_METHOD("get_height", "x", "z"), &LandscapeData::get_height);
	ClassDB::bind_method(D_METHOD("set_height", "x", "z", "height"), &LandscapeData::set_height);
	ClassDB::bind_method(D_METHOD("get_weight", "x", "z", "layer"), &LandscapeData::get_weight);
	ClassDB::bind_method(D_METHOD("set_weights", "x", "z", "weights"), &LandscapeData::set_weights);
	ClassDB::bind_method(D_METHOD("set_hole_version", "value"), &LandscapeData::set_hole_version);
	ClassDB::bind_method(D_METHOD("get_hole_version"), &LandscapeData::get_hole_version);
	ClassDB::bind_method(D_METHOD("set_cut", "cells", "open", "from_file"), &LandscapeData::set_cut, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("is_hole", "x", "z"), &LandscapeData::is_hole);
	ClassDB::bind_method(D_METHOD("is_user_hole", "x", "z"), &LandscapeData::is_user_hole);
	ClassDB::bind_method(D_METHOD("get_cut_cells"), &LandscapeData::get_cut_cells);
	ClassDB::bind_method(D_METHOD("set_hole", "x", "z", "hole"), &LandscapeData::set_hole);
	ClassDB::bind_method(D_METHOD("remap_layers", "order"), &LandscapeData::remap_layers);
	ClassDB::bind_method(D_METHOD("is_component_active", "component"), &LandscapeData::is_component_active);
	ClassDB::bind_method(D_METHOD("set_component_active", "component", "active"), &LandscapeData::set_component_active);
	ClassDB::bind_method(D_METHOD("component_of_vertex", "x", "z"), &LandscapeData::component_of_vertex);
	ClassDB::bind_method(D_METHOD("components_in_rect", "rect"), &LandscapeData::components_in_rect);
	ClassDB::bind_method(D_METHOD("component_rect", "component"), &LandscapeData::component_rect);
	ClassDB::bind_method(D_METHOD("sample_height", "local_xz", "ignore_holes"), &LandscapeData::sample_height, DEFVAL(false));
	ClassDB::bind_method(D_METHOD("sample_normal", "local_xz"), &LandscapeData::sample_normal);
	ClassDB::bind_method(D_METHOD("emit_changed_region", "rect", "channels"), &LandscapeData::emit_changed_region);
	ClassDB::bind_method(D_METHOD("snapshot", "rect"), &LandscapeData::snapshot);
	ClassDB::bind_method(D_METHOD("restore", "snapshot"), &LandscapeData::restore);
	ClassDB::bind_method(D_METHOD("is_modified"), &LandscapeData::is_modified);
	ClassDB::bind_method(D_METHOD("save_atomic", "path"), &LandscapeData::save_atomic);

	const uint32_t stored = PROPERTY_USAGE_STORAGE;
	ADD_PROPERTY(PropertyInfo(Variant::INT, "component_quads", PROPERTY_HINT_NONE, "", stored), "set_component_quads", "get_component_quads");
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR2I, "components", PROPERTY_HINT_NONE, "", stored), "set_components", "get_components");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "vertex_spacing", PROPERTY_HINT_NONE, "", stored), "set_vertex_spacing", "get_vertex_spacing");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "layer_count", PROPERTY_HINT_NONE, "", stored), "set_layer_count", "get_layer_count");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_FLOAT32_ARRAY, "heights", PROPERTY_HINT_NONE, "", stored), "set_heights", "get_heights");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_BYTE_ARRAY, "weights", PROPERTY_HINT_NONE, "", stored), "set_weights_array", "get_weights_array");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_BYTE_ARRAY, "holes", PROPERTY_HINT_NONE, "", stored), "set_holes", "get_holes");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "hole_version", PROPERTY_HINT_NONE, "", stored), "set_hole_version", "get_hole_version");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_BYTE_ARRAY, "component_active", PROPERTY_HINT_NONE, "", stored), "set_component_active_array", "get_component_active_array");

	ADD_SIGNAL(MethodInfo("region_changed", PropertyInfo(Variant::RECT2I, "rect"), PropertyInfo(Variant::INT, "channels")));
	BIND_ENUM_CONSTANT(CHANNEL_HEIGHT);
	BIND_ENUM_CONSTANT(CHANNEL_WEIGHT);
	BIND_ENUM_CONSTANT(CHANNEL_HOLE);
	BIND_ENUM_CONSTANT(CHANNEL_ALL);
}
