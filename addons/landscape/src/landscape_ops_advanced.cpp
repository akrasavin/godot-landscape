// Ramp, noise, holes, mirror, copy and paste, erosion.
#include "landscape_ops.h"
#include "landscape_ops_shared.h"

#include <godot_cpp/classes/fast_noise_lite.hpp>

#include <godot_cpp/classes/file_access.hpp>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <unordered_map>
#include <vector>

using namespace godot;

namespace {
constexpr int LAYERS = LandscapeData::MAX_LAYERS;

float smooth_step(float p_t) {
	const float t = CLAMP(p_t, 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

bool usable(const Ref<LandscapeData> &p_data) {
	return p_data.is_valid() && p_data->is_valid();
}

// Mixes two sets of weights so that they still add up to 255.
void mix_weights(const uint8_t *p_from, const uint8_t *p_to, float p_share, uint8_t *r_out) {
	int sum = 0;
	for (int i = 0; i < LAYERS; i++) {
		r_out[i] = uint8_t(std::lround(p_from[i] + (float(p_to[i]) - p_from[i]) * p_share));
		sum += r_out[i];
	}
	if (sum != 255) {
		LandscapeData::normalize_weights(r_out, 255);
	}
}

struct Random {
	uint32_t state;
	explicit Random(uint32_t p_seed) :
			state(p_seed * 0x9E3779B1u ^ 0x6C8E9CF5u) {}
	// Xorshift with a scrambled seed; 0 to 1, 1 excluded.
	float next() {
		if (state == 0) {
			state = 0x1234567u;
		}
		state ^= state << 13;
		state ^= state >> 17;
		state ^= state << 5;
		return float((state * 0x2C1B3C6Du) >> 8) / 16777216.0f;
	}
};
} // namespace

Rect2i LandscapeOps::ramp_rect(const Ref<LandscapeData> &p_data, const Vector3 &p_from, const Vector3 &p_to, float p_width, float p_falloff) {
	if (!usable(p_data) || !p_from.is_finite() || !p_to.is_finite()) {
		return Rect2i();
	}
	const float spacing = p_data->get_vertex_spacing();
	const float reach = MAX(p_width, 0.0f) * 0.5f + MAX(p_falloff, 0.0f);
	const Vector2 low(MIN(p_from.x, p_to.x) - reach, MIN(p_from.z, p_to.z) - reach);
	const Vector2 high(MAX(p_from.x, p_to.x) + reach, MAX(p_from.z, p_to.z) + reach);
	const Vector2 limit = Vector2(p_data->get_vertex_count());
	const Vector2i first((low / spacing).floor().clamp(Vector2(-1, -1), limit));
	const Vector2i last((high / spacing).ceil().clamp(Vector2(-1, -1), limit));
	return p_data->clip_rect(Rect2i(first, last - first + Vector2i(1, 1)));
}

Rect2i LandscapeOps::ramp(const Ref<LandscapeData> &p_data, const Vector3 &p_from, const Vector3 &p_to, float p_width, float p_falloff) {
	const Rect2i rect = ramp_rect(p_data, p_from, p_to, p_width, p_falloff);
	const Vector2 from(p_from.x, p_from.z);
	const Vector2 line = Vector2(p_to.x, p_to.z) - from;
	const float length = line.length();
	if (!rect.has_area() || length < 0.01f) {
		return Rect2i();
	}
	const Vector2 along = line / length;
	const float spacing = p_data->get_vertex_spacing();
	const float half = MAX(p_width, 0.0f) * 0.5f, falloff = MAX(p_falloff, 0.0f);
	constexpr float MARGIN = 0.001f; // Keeps points exactly on the outline.
	float *heights = p_data->heights_ptrw();
	const Rect2i changed = for_rect(p_data, rect, [&](int x, int z) {
		const Vector2 offset = Vector2(x * spacing, z * spacing) - from;
		const float distance = offset.dot(along);
		if (distance < -MARGIN || distance > length + MARGIN) {
			return 0.0f;
		}
		const float side = std::fabs(offset.cross(along)) - half;
		if (side <= MARGIN) {
			return 1.0f;
		}
		return falloff > 0.0f ? smooth_step(1.0f - side / falloff) : 0.0f; }, [&](int x, int z, int64_t i, float w) {
		const float distance = (Vector2(x * spacing, z * spacing) - from).dot(along);
		const float target = p_from.y + (p_to.y - p_from.y) * CLAMP(distance / length, 0.0f, 1.0f);
		heights[i] += (target - heights[i]) * w; });
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_HEIGHT);
	return changed;
}

Rect2i LandscapeOps::noise(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, int p_seed, float p_scale, float p_amplitude) {
	if (!brush_rect(p_data, p_center, p_brush).has_area()) {
		return Rect2i();
	}
	Ref<FastNoiseLite> source;
	source.instantiate();
	source->set_seed(p_seed);
	source->set_frequency(1.0f / MAX(p_scale, 0.1f));
	source->set_fractal_octaves(3);
	const float spacing = p_data->get_vertex_spacing();
	const float amount = p_amplitude * p_brush->get_strength() * p_delta * (p_brush->is_inverted() ? -1.0f : 1.0f);
	float *heights = p_data->heights_ptrw();
	const Rect2i changed = for_brush(p_data, p_center, p_brush, [&](int x, int z, int64_t i, float w) {
		// Simplex noise rarely leaves +-0.5, so stretch it a little.
		heights[i] += CLAMP(source->get_noise_2d(x * spacing, z * spacing) * 2.0f, -1.0f, 1.0f) * amount * w;
	});
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_HEIGHT);
	return changed;
}

Rect2i LandscapeOps::hole_rect(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush) {
	if (!usable(p_data) || p_brush.is_null() || !p_center.is_finite()) {
		return Rect2i();
	}
	// A cell belongs to its lowest corner, which can lie just outside the circle.
	const float spacing = p_data->get_vertex_spacing();
	const Vector2 reach(p_brush->get_radius(), p_brush->get_radius());
	const Vector2 limit = Vector2(p_data->get_vertex_count());
	const Vector2i first(((p_center - reach) / spacing).floor().clamp(Vector2(-2, -2), limit) - Vector2(1, 1));
	const Vector2i last(((p_center + reach) / spacing).ceil().clamp(Vector2(-2, -2), limit));
	const Rect2i cells(Vector2i(), p_data->get_vertex_count() - Vector2i(1, 1));
	return Rect2i(first, last - first + Vector2i(1, 1)).intersection(cells);
}

Rect2i LandscapeOps::paint_hole(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, bool p_hole) {
	const Rect2i rect = hole_rect(p_data, p_center, p_brush);
	if (!rect.has_area()) {
		return Rect2i();
	}
	const float spacing = p_data->get_vertex_spacing();
	const float radius = p_brush->get_radius();
	const int quads = p_data->get_component_quads();
	const uint8_t value = p_hole ? 1 : 0;
	uint8_t *holes = p_data->holes_ptrw();
	const Rect2i changed = for_rect(p_data, rect, [&](int x, int z) {
		const Vector2 middle((x + 0.5f) * spacing, (z + 0.5f) * spacing);
		const bool inside = middle.distance_to(p_center) <= radius && p_data->is_component_active(Vector2i(x / quads, z / quads));
		return inside && ((holes[int64_t(z) * p_data->get_vertex_count().x + x] & LandscapeData::HOLE_USER) != value) ? 1.0f : 0.0f; }, [&](int, int, int64_t i, float) { holes[i] = (holes[i] & LandscapeData::HOLE_PIECE) | value; });
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_HOLE);
	return changed;
}

Rect2i LandscapeOps::mirror(const Ref<LandscapeData> &p_data, int p_axis, bool p_rotate, float p_blend) {
	if (!usable(p_data)) {
		return Rect2i();
	}
	ERR_FAIL_INDEX_V(p_axis, 4, Rect2i());
	const Vector2i size = p_data->get_vertex_count();
	const bool along_x = p_axis < 2;
	const float sign = p_axis % 2 == 0 ? 1.0f : -1.0f;
	const float middle = (along_x ? size.x - 1 : size.y - 1) * 0.5f;
	const float blend = MAX(p_blend, 0.0f) / p_data->get_vertex_spacing();
	// Shared copies: writing below gives the terrain its own arrays.
	const PackedFloat32Array old_heights = p_data->get_heights();
	const PackedByteArray old_weights = p_data->get_weights_array(), old_holes = p_data->get_holes();
	const float *from_heights = old_heights.ptr();
	const uint8_t *from_weights = old_weights.ptr(), *from_holes = old_holes.ptr();
	float *heights = p_data->heights_ptrw();
	uint8_t *weights = p_data->weights_ptrw(), *holes = p_data->holes_ptrw();
	// Share of the image at a signed distance from the middle, in vertices.
	const auto share_at = [&](float p_distance) {
		if (blend > 0.0f) {
			return smooth_step(p_distance / (2.0f * blend) + 0.5f);
		}
		return p_distance > 0.0f ? 1.0f : 0.0f;
	};
	for (int z = 0; z < size.y; z++) {
		for (int x = 0; x < size.x; x++) {
			const int64_t i = int64_t(z) * size.x + x;
			const int mx = along_x || p_rotate ? size.x - 1 - x : x;
			const int mz = !along_x || p_rotate ? size.y - 1 - z : z;
			const int64_t other = int64_t(mz) * size.x + mx;
			const float share = share_at(((along_x ? x : z) - middle) * sign);
			if (share > 0.0f) {
				heights[i] = share >= 1.0f ? from_heights[other] : from_heights[i] + (from_heights[other] - from_heights[i]) * share;
				if (share >= 1.0f) {
					memcpy(weights + i * LAYERS, from_weights + other * LAYERS, LAYERS);
				} else {
					mix_weights(from_weights + i * LAYERS, from_weights + other * LAYERS, share, weights + i * LAYERS);
				}
			}
			// Holes sit between the vertices, so their image is one further.
			if (x < size.x - 1 && z < size.y - 1 && ((along_x ? x : z) + 0.5f - middle) * sign > 0.0f) {
				const int hx = along_x || p_rotate ? size.x - 2 - x : x;
				const int hz = !along_x || p_rotate ? size.y - 2 - z : z;
				holes[i] = (holes[i] & LandscapeData::HOLE_PIECE) | from_holes[int64_t(hz) * size.x + hx];
			}
		}
	}
	const Rect2i all(Vector2i(), size);
	p_data->emit_changed_region(all, LandscapeData::CHANNEL_ALL);
	return all;
}

Ref<LandscapeRegion> LandscapeOps::copy_region(const Ref<LandscapeData> &p_data, const Rect2i &p_rect) {
	Ref<LandscapeRegion> region;
	region.instantiate();
	if (!usable(p_data)) {
		return region;
	}
	const Rect2i rect = p_data->clip_rect(p_rect);
	if (!rect.has_area()) {
		return region;
	}
	const int64_t count = int64_t(rect.size.x) * rect.size.y;
	PackedFloat32Array heights;
	PackedByteArray weights, holes;
	heights.resize(count);
	weights.resize(count * LAYERS);
	holes.resize(count);
	const int64_t stride = p_data->get_vertex_count().x;
	for (int z = 0; z < rect.size.y; z++) {
		const int64_t from = (rect.position.y + z) * stride + rect.position.x, to = int64_t(z) * rect.size.x;
		memcpy(heights.ptrw() + to, p_data->heights_ptr() + from, rect.size.x * sizeof(float));
		memcpy(weights.ptrw() + to * LAYERS, p_data->weights_ptr() + from * LAYERS, int64_t(rect.size.x) * LAYERS);
		for (int x = 0; x < rect.size.x; x++) {
			holes.ptrw()[to + x] = p_data->holes_ptr()[from + x] & LandscapeData::HOLE_USER;
		}
	}
	region->set_size(rect.size);
	region->set_heights(heights);
	region->set_weights(weights);
	region->set_holes(holes);
	return region;
}

Rect2i LandscapeOps::paste_region(const Ref<LandscapeData> &p_data, const Ref<LandscapeRegion> &p_region, const Vector2i &p_at, int p_turns, float p_height_offset, float p_blend) {
	if (!usable(p_data) || p_region.is_null() || !p_region->is_valid()) {
		return Rect2i();
	}
	const Vector2i source = p_region->get_size();
	const int turns = ((p_turns % 4) + 4) % 4;
	const Vector2i size = turns % 2 == 1 ? Vector2i(source.y, source.x) : source;
	// Where a point of the pasted area comes from, for a grid of p_size points.
	const auto origin = [turns](int x, int z, const Vector2i &p_size) {
		switch (turns) {
			case 1:
				return Vector2i(z, p_size.y - 1 - x);
			case 2:
				return Vector2i(p_size.x - 1 - x, p_size.y - 1 - z);
			case 3:
				return Vector2i(p_size.x - 1 - z, x);
			default:
				return Vector2i(x, z);
		}
	};
	const PackedFloat32Array region_heights = p_region->get_heights();
	const PackedByteArray region_weights = p_region->get_weights(), region_holes = p_region->get_holes();
	const float blend = MAX(p_blend, 0.0f) / p_data->get_vertex_spacing();
	const int quads = p_data->get_component_quads();
	const Vector2i cells = p_data->get_vertex_count() - Vector2i(1, 1);
	float *heights = p_data->heights_ptrw();
	uint8_t *weights = p_data->weights_ptrw(), *holes = p_data->holes_ptrw();
	const Rect2i changed = for_rect(p_data, p_data->clip_rect(Rect2i(p_at, size)), [&](int x, int z) {
		if (blend <= 0.0f) {
			return 1.0f;
		}
		const int border = MIN(MIN(x - p_at.x, p_at.x + size.x - 1 - x), MIN(z - p_at.y, p_at.y + size.y - 1 - z));
		// Never quite zero, so holes on the border are pasted as well.
		return MAX(smooth_step(border / blend), 1e-6f); }, [&](int x, int z, int64_t i, float w) {
		const Vector2i from = origin(x - p_at.x, z - p_at.y, source);
		const int64_t j = int64_t(from.y) * source.x + from.x;
		const float target = region_heights[j] + p_height_offset;
		heights[i] = w >= 1.0f ? target : heights[i] + (target - heights[i]) * w;
		uint8_t mixed[LAYERS];
		mix_weights(weights + i * LAYERS, region_weights.ptr() + j * LAYERS, w, mixed);
		memcpy(weights + i * LAYERS, mixed, LAYERS);
		if (x < cells.x && z < cells.y && x - p_at.x < size.x - 1 && z - p_at.y < size.y - 1 && p_data->is_component_active(Vector2i(x / quads, z / quads))) {
			const Vector2i cell = origin(x - p_at.x, z - p_at.y, source - Vector2i(1, 1));
			holes[i] = (holes[i] & LandscapeData::HOLE_PIECE) | (region_holes[int64_t(cell.y) * source.x + cell.x] ? LandscapeData::HOLE_USER : 0);
		} });
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_ALL);
	return changed;
}

namespace {
bool spline_usable(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs) {
	if (!usable(p_data) || p_points.size() < 2 || p_widths.size() != p_points.size() || p_falloffs.size() != p_points.size()) {
		return false;
	}
	for (int64_t i = 0; i < p_points.size(); i++) {
		if (!p_points[i].is_finite() || !std::isfinite(p_widths[i]) || !std::isfinite(p_falloffs[i])) {
			return false;
		}
	}
	return true;
}

// A line narrower than the grid can pass between all vertices. Its flat part then
// reaches at least p_least of a cell to each side, and its sides end softly.
struct Profile {
	PackedFloat32Array widths, falloffs;
	Profile(const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, float p_spacing, float p_least) :
			widths(p_widths), falloffs(p_falloffs) {
		for (int64_t i = 0; i < widths.size(); i++) {
			const float half = MAX(widths[i], 0.0f) * 0.5f, missing = 0.75f * p_spacing - half;
			if (missing <= 0.0f) {
				continue;
			}
			widths.set(i, MAX(half, p_least * p_spacing) * 2.0f);
			falloffs.set(i, MAX(falloffs[i], MIN(missing * 2.0f, p_spacing)));
		}
	}
};
constexpr float LEAST_GROUND = 0.75f; // Both sides of every cell that the line crosses.
constexpr float LEAST_PAINT = 0.4f; // Paint may stay narrower, but without gaps.

// A negative width marks points without a road, as inside a tunnel.
bool is_gap(const PackedFloat32Array &p_widths, int64_t p_index) {
	return p_widths[p_index] < 0.0f || p_widths[p_index + 1] < 0.0f;
}

// Where a gap begins the road ends in a straight line instead of a half circle, and
// nothing beyond that line belongs to it.
struct Mouths {
	struct Mouth {
		Vector2 place, into;
		float reach;
	};
	std::vector<Mouth> list;
	Mouths(const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const Profile &p_profile, float p_spacing) {
		const auto add = [&](int64_t p_end, int64_t p_beyond) {
			const Vector2 place(p_points[p_end].x, p_points[p_end].z);
			const Vector2 into = Vector2(p_points[p_beyond].x, p_points[p_beyond].z) - place;
			list.push_back({ place, into.normalized(), MAX(p_profile.widths[p_end], 0.0f) * 0.5f + MAX(p_profile.falloffs[p_end], 0.0f) + p_spacing });
		};
		for (int64_t i = 0; i + 1 < p_points.size(); i++) {
			if (p_widths[i] >= 0.0f && p_widths[i + 1] < 0.0f) {
				add(i, i + 1);
			} else if (p_widths[i] < 0.0f && p_widths[i + 1] >= 0.0f) {
				add(i + 1, i);
			}
		}
	}
	bool is_beyond(const Vector2 &p_at) const {
		for (const Mouth &mouth : list) {
			const Vector2 offset = p_at - mouth.place;
			if (offset.dot(mouth.into) > 0.001f && offset.length() < mouth.reach) {
				return true;
			}
		}
		return false;
	}
};

// Vertices one piece of the line can reach.
Rect2i piece_rect(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, int64_t p_index) {
	const float width = MAX(MAX(p_widths[p_index], p_widths[p_index + 1]), 0.0f);
	const float falloff = MAX(MAX(p_falloffs[p_index], p_falloffs[p_index + 1]), 0.0f);
	return LandscapeOps::ramp_rect(p_data, p_points[p_index], p_points[p_index + 1], width, falloff);
}
} // namespace

TypedArray<Vector2i> LandscapeOps::spline_components(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs) {
	TypedArray<Vector2i> out;
	if (!spline_usable(p_data, p_points, p_widths, p_falloffs)) {
		return out;
	}
	const Vector2i size = p_data->get_components();
	std::vector<uint8_t> listed(size_t(size.x) * size.y, 0);
	const Profile profile(p_widths, p_falloffs, p_data->get_vertex_spacing(), LEAST_GROUND);
	for (int64_t i = 0; i + 1 < p_points.size(); i++) {
		const Rect2i rect = is_gap(p_widths, i) ? Rect2i() : piece_rect(p_data, p_points, profile.widths, profile.falloffs, i);
		if (!rect.has_area()) {
			continue;
		}
		const TypedArray<Vector2i> touched = p_data->components_in_rect(rect);
		for (int64_t c = 0; c < touched.size(); c++) {
			const Vector2i component = touched[c];
			uint8_t &flag = listed[size_t(component.y) * size.x + component.x];
			if (flag == 0) {
				flag = 1;
				out.push_back(component);
			}
		}
	}
	return out;
}

namespace {
struct ChangedVertex {
	int64_t index;
	float height_before, height_after;
	uint8_t weights_before[8], weights_after[8];
};

struct RecordHeader {
	int32_t magic, stride, rows, x, z, width, depth, count, raw_size;
};
constexpr int32_t RECORD_MAGIC = 0x3152534c; // "LSR1"
constexpr int RECORD_BYTES = 4 + 4 + 4 + 8 + 8;

// Values of one kind lie together and indices as distances, which packs well.
PackedByteArray pack_record(const Ref<LandscapeData> &p_data, std::vector<ChangedVertex> &p_changed, const Rect2i &p_rect) {
	std::sort(p_changed.begin(), p_changed.end(), [](const ChangedVertex &a, const ChangedVertex &b) { return a.index < b.index; });
	const size_t count = p_changed.size();
	PackedByteArray raw;
	raw.resize(int64_t(count) * RECORD_BYTES);
	uint8_t *out = raw.ptrw();
	int64_t previous = 0;
	for (size_t i = 0; i < count; i++) {
		const ChangedVertex &vertex = p_changed[i];
		const int32_t distance = int32_t(vertex.index - previous);
		previous = vertex.index;
		memcpy(out + i * 4, &distance, 4);
		memcpy(out + count * 4 + i * 4, &vertex.height_before, 4);
		memcpy(out + count * 8 + i * 4, &vertex.height_after, 4);
		memcpy(out + count * 12 + i * 8, vertex.weights_before, 8);
		memcpy(out + count * 20 + i * 8, vertex.weights_after, 8);
	}
	const PackedByteArray packed = raw.compress(FileAccess::COMPRESSION_ZSTD);
	const Vector2i size = p_data->get_vertex_count();
	const RecordHeader header = { RECORD_MAGIC, size.x, size.y, p_rect.position.x, p_rect.position.y, p_rect.size.x, p_rect.size.y, int32_t(count), int32_t(raw.size()) };
	PackedByteArray record;
	record.resize(sizeof(header) + packed.size());
	memcpy(record.ptrw(), &header, sizeof(header));
	memcpy(record.ptrw() + sizeof(header), packed.ptr(), packed.size());
	return record;
}

bool read_header(const PackedByteArray &p_record, RecordHeader &r_header) {
	if (p_record.size() <= int64_t(sizeof(RecordHeader))) {
		return false;
	}
	memcpy(&r_header, p_record.ptr(), sizeof(RecordHeader));
	return r_header.magic == RECORD_MAGIC && r_header.count > 0 && int64_t(r_header.raw_size) == int64_t(r_header.count) * RECORD_BYTES;
}

// Empty when the record is damaged or belongs to another grid.
std::vector<ChangedVertex> unpack_record(const Ref<LandscapeData> &p_data, const PackedByteArray &p_record) {
	std::vector<ChangedVertex> out;
	RecordHeader header;
	if (!usable(p_data) || !read_header(p_record, header) || Vector2i(header.stride, header.rows) != p_data->get_vertex_count()) {
		return out;
	}
	const PackedByteArray raw = p_record.slice(sizeof(header)).decompress(header.raw_size, FileAccess::COMPRESSION_ZSTD);
	if (raw.size() != header.raw_size) {
		return out;
	}
	const uint8_t *in = raw.ptr();
	const size_t count = header.count;
	const int64_t total = int64_t(header.stride) * header.rows;
	out.resize(count);
	int64_t index = 0;
	for (size_t i = 0; i < count; i++) {
		ChangedVertex &vertex = out[i];
		int32_t distance;
		memcpy(&distance, in + i * 4, 4);
		index += distance;
		if (distance < 0 || index >= total) {
			return {};
		}
		vertex.index = index;
		memcpy(&vertex.height_before, in + count * 4 + i * 4, 4);
		memcpy(&vertex.height_after, in + count * 8 + i * 4, 4);
		memcpy(vertex.weights_before, in + count * 12 + i * 8, 8);
		memcpy(vertex.weights_after, in + count * 20 + i * 8, 8);
	}
	return out;
}

Rect2i shape_spline(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, bool p_raise, bool p_lower, int p_layer, float p_strength, std::vector<ChangedVertex> *r_changed);
} // namespace

Rect2i LandscapeOps::record_rect(const PackedByteArray &p_record) {
	RecordHeader header;
	return read_header(p_record, header) ? Rect2i(header.x, header.z, header.width, header.depth) : Rect2i();
}

TypedArray<Vector2i> LandscapeOps::record_components(const Ref<LandscapeData> &p_data, const PackedByteArray &p_record) {
	TypedArray<Vector2i> out;
	const std::vector<ChangedVertex> changed = unpack_record(p_data, p_record);
	if (changed.empty()) {
		return out;
	}
	// Neighbouring chunks share their edge, so a vertex can belong to four of them.
	const int quads = p_data->get_component_quads();
	const Vector2i size = p_data->get_components();
	const int64_t stride = p_data->get_vertex_count().x;
	std::vector<uint8_t> listed(size_t(size.x) * size.y, 0);
	for (const ChangedVertex &vertex : changed) {
		const int x = int(vertex.index % stride), z = int(vertex.index / stride);
		for (int cz = (z % quads == 0 ? z / quads - 1 : z / quads); cz <= z / quads; cz++) {
			for (int cx = (x % quads == 0 ? x / quads - 1 : x / quads); cx <= x / quads; cx++) {
				if (cx < 0 || cz < 0 || cx >= size.x || cz >= size.y) {
					continue;
				}
				uint8_t &flag = listed[size_t(cz) * size.x + cx];
				if (flag == 0) {
					flag = 1;
					out.push_back(Vector2i(cx, cz));
				}
			}
		}
	}
	return out;
}

int LandscapeOps::take_back(const Ref<LandscapeData> &p_data, const PackedByteArray &p_record) {
	const std::vector<ChangedVertex> changed = unpack_record(p_data, p_record);
	if (changed.empty()) {
		return -1;
	}
	float *heights = p_data->heights_ptrw();
	uint8_t *weights = p_data->weights_ptrw();
	int kept = 0;
	for (const ChangedVertex &vertex : changed) {
		const bool same_height = memcmp(&heights[vertex.index], &vertex.height_after, 4) == 0;
		uint8_t *layers = weights + vertex.index * LAYERS;
		const bool same_weights = memcmp(layers, vertex.weights_after, LAYERS) == 0;
		if (same_height) {
			heights[vertex.index] = vertex.height_before;
		}
		if (same_weights) {
			memcpy(layers, vertex.weights_before, LAYERS);
		}
		kept += same_height && same_weights ? 0 : 1;
	}
	p_data->emit_changed_region(record_rect(p_record), LandscapeData::CHANNEL_HEIGHT | LandscapeData::CHANNEL_WEIGHT);
	return kept;
}

Dictionary LandscapeOps::ground_before(const Ref<LandscapeData> &p_data, const Array &p_records, const Rect2i &p_rect) {
	Dictionary out;
	if (!usable(p_data) || !p_rect.has_area() || !Rect2i(Vector2i(), p_data->get_vertex_count()).encloses(p_rect)) {
		return out;
	}
	const int64_t stride = p_data->get_vertex_count().x;
	const int width = p_rect.size.x;
	PackedFloat32Array heights;
	PackedByteArray weights;
	heights.resize(int64_t(width) * p_rect.size.y);
	weights.resize(heights.size() * LAYERS);
	float *h = heights.ptrw();
	uint8_t *w = weights.ptrw();
	for (int z = 0; z < p_rect.size.y; z++) {
		const int64_t from = (p_rect.position.y + z) * stride + p_rect.position.x;
		memcpy(h + int64_t(z) * width, p_data->heights_ptr() + from, size_t(width) * 4);
		memcpy(w + int64_t(z) * width * LAYERS, p_data->weights_ptr() + from * LAYERS, size_t(width) * LAYERS);
	}
	for (int64_t r = 0; r < p_records.size(); r++) {
		for (const ChangedVertex &vertex : unpack_record(p_data, p_records[r])) {
			const Vector2i place(int(vertex.index % stride), int(vertex.index / stride));
			if (!p_rect.has_point(place)) {
				continue;
			}
			const int64_t i = int64_t(place.y - p_rect.position.y) * width + place.x - p_rect.position.x;
			if (memcmp(h + i, &vertex.height_after, 4) == 0) {
				h[i] = vertex.height_before;
			}
			if (memcmp(w + i * LAYERS, vertex.weights_after, LAYERS) == 0) {
				memcpy(w + i * LAYERS, vertex.weights_before, LAYERS);
			}
		}
	}
	out["heights"] = heights;
	out["weights"] = weights;
	return out;
}

PackedVector3Array LandscapeOps::join_crossings(const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, float p_spacing, float p_limit) {
	const int64_t count = p_points.size();
	if (count < 4 || p_widths.size() != count || p_falloffs.size() != count) {
		return p_points;
	}
	std::vector<Vector2> flat(count);
	std::vector<float> along(count, 0.0f);
	for (int64_t i = 0; i < count; i++) {
		flat[i] = Vector2(p_points[i].x, p_points[i].z);
		along[i] = i == 0 ? 0.0f : along[i - 1] + flat[i].distance_to(flat[i - 1]);
	}
	// An end that lies on the road has not reached its middle.
	const auto extend = [&](int64_t p_end, int64_t p_next) {
		flat[p_end] += (flat[p_end] - flat[p_next]).normalized() * (MAX(p_widths[p_end], 0.0f) * 0.5f + p_spacing);
	};
	extend(0, 1);
	extend(count - 1, count - 2);

	struct Part {
		float from, to; // Where the crossing lies, in metres along the path.
		int crossing;
	};
	std::vector<Part> parts;
	std::vector<float> heights;
	std::vector<int> group;
	constexpr int64_t CHUNK = 32;
	std::vector<Rect2> bounds;
	for (int64_t i = 0; i + 1 < count; i += CHUNK) {
		Rect2 box(flat[i], Vector2());
		for (int64_t k = i + 1; k <= MIN(i + CHUNK, count - 1); k++) {
			box.expand_to(flat[k]);
		}
		bounds.push_back(box.grow(0.01f));
	}
	for (int64_t i = 0; i + 3 < count; i++) {
		const Vector2 a = flat[i], first = flat[i + 1] - a;
		const Rect2 box = Rect2(a, Vector2()).expand(flat[i + 1]).grow(0.01f);
		for (int64_t c = (i + 2) / CHUNK; c < int64_t(bounds.size()); c++) {
			if (!bounds[c].intersects(box)) {
				continue;
			}
			for (int64_t j = MAX(i + 2, c * CHUNK); j < MIN((c + 1) * CHUNK, count - 1); j++) {
				const Vector2 second = flat[j + 1] - flat[j], between = flat[j] - a;
				const float cross = first.cross(second), lengths = first.length() * second.length();
				if (Math::abs(cross) <= 1e-4f * lengths || lengths <= 0.0f) {
					continue;
				}
				const float t = between.cross(second) / cross, u = between.cross(first) / cross;
				if (t < 0.0f || t >= 1.0f || u < 0.0f || u >= 1.0f) {
					continue;
				}
				const float low = Math::lerp(float(p_points[i].y), float(p_points[i + 1].y), t);
				const float high = Math::lerp(float(p_points[j].y), float(p_points[j + 1].y), u);
				if (Math::abs(high - low) > p_limit) {
					continue;
				}
				// Level over the whole place that both roads share.
				const float sine = MAX(Math::abs(cross) / lengths, 0.35f), cosine = Math::sqrt(1.0f - MIN(sine * sine, 1.0f));
				const float half_a = MAX(p_widths[i], p_spacing * 1.5f) * 0.5f, half_b = MAX(p_widths[j], p_spacing * 1.5f) * 0.5f;
				const float more = MAX(MAX(p_falloffs[i], p_falloffs[j]), 0.0f) * 0.5f + p_spacing;
				const float reach_a = (half_b + half_a * cosine) / sine + more, reach_b = (half_a + half_b * cosine) / sine + more;
				const float at_a = Math::lerp(along[i], along[i + 1], t), at_b = Math::lerp(along[j], along[j + 1], u);
				const int number = int(heights.size());
				parts.push_back({ at_a - reach_a, at_a + reach_a, number });
				parts.push_back({ at_b - reach_b, at_b + reach_b, number });
				heights.push_back((low + high) * 0.5f);
				group.push_back(number);
			}
		}
	}
	if (parts.empty()) {
		return p_points;
	}
	// Crossings that run into each other share one height.
	std::sort(parts.begin(), parts.end(), [](const Part &a, const Part &b) { return a.from < b.from; });
	const auto root = [&](int p_number) {
		while (group[p_number] != p_number) {
			p_number = group[p_number];
		}
		return p_number;
	};
	float end = parts[0].to;
	int last = parts[0].crossing;
	for (const Part &part : parts) {
		if (part.from <= end) {
			group[root(part.crossing)] = root(last);
		}
		if (part.to >= end) {
			end = part.to;
			last = part.crossing;
		}
	}
	std::vector<float> sums(heights.size(), 0.0f), members(heights.size(), 0.0f);
	for (size_t i = 0; i < heights.size(); i++) {
		sums[root(int(i))] += heights[i];
		members[root(int(i))] += 1.0f;
	}
	const auto height_of = [&](const Part &p_part) {
		const int number = root(p_part.crossing);
		return sums[number] / members[number];
	};

	PackedVector3Array out = p_points;
	Vector3 *points = out.ptrw();
	const auto own_height = [&](float p_at) {
		const int64_t k = CLAMP(int64_t(std::upper_bound(along.begin(), along.end(), p_at) - along.begin()), int64_t(1), count - 1);
		const float length = along[k] - along[k - 1];
		return Math::lerp(float(p_points[k - 1].y), float(p_points[k].y), length > 0.0f ? CLAMP((p_at - along[k - 1]) / length, 0.0f, 1.0f) : 0.0f);
	};
	for (size_t p = 0; p < parts.size(); p++) {
		const Part &part = parts[p];
		const float height = height_of(part);
		// About 11 degrees more than the path has by itself, if there is room up to the next crossing.
		constexpr float LENGTH_PER_METRE = 7.5f;
		float before = MAX(Math::abs(own_height(part.from) - height) * LENGTH_PER_METRE, p_spacing * 2.0f);
		float after = MAX(Math::abs(own_height(part.to) - height) * LENGTH_PER_METRE, p_spacing * 2.0f);
		for (const Part &other : parts) {
			if (root(other.crossing) == root(part.crossing)) {
				continue;
			}
			before = other.to <= part.from ? MIN(before, part.from - other.to) : before;
			after = other.from >= part.to ? MIN(after, other.from - part.to) : after;
		}
		for (int64_t i = std::lower_bound(along.begin(), along.end(), part.from - before) - along.begin(); i < count && along[i] < part.to + after; i++) {
			const float outside = along[i] < part.from ? (part.from - along[i]) / MAX(before, 1e-4f) : (along[i] > part.to ? (along[i] - part.to) / MAX(after, 1e-4f) : 0.0f);
			points[i].y = Math::lerp(float(points[i].y), height, smooth_step(1.0f - outside));
		}
	}
	return out;
}

// Between the vertices too, because a piece is finer than the terrain. Two values per
// place: metres to the flat part of the nearest road, negative inside it, and the
// falloff of that road.
PackedFloat32Array LandscapeOps::spline_gap(const Ref<LandscapeData> &p_data, const Rect2i &p_cells, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, const PackedFloat32Array &p_gap) {
	if (!spline_usable(p_data, p_points, p_widths, p_falloffs) || !p_cells.has_area()) {
		return p_gap;
	}
	const float spacing = p_data->get_vertex_spacing(), step = spacing / GAP_PARTS;
	const Profile profile(p_widths, p_falloffs, spacing, LEAST_GROUND);
	const Mouths mouths(p_points, p_widths, profile, spacing);
	const float *widths = profile.widths.ptr(), *falloffs = profile.falloffs.ptr();
	const Vector2i size = p_cells.size * GAP_PARTS + Vector2i(1, 1);
	const Vector2 corner = Vector2(p_cells.position) * spacing;
	const int64_t total = int64_t(size.x) * size.y * 2;
	float widest = 0.0f;
	for (int64_t i = 0; i < p_points.size(); i++) {
		widest = MAX(widest, falloffs[i]);
	}
	// Beyond this a road makes no difference, and no value may jump to infinity there.
	const float reach = widest + 4.0f * spacing;
	PackedFloat32Array out = p_gap;
	float *gap = nullptr;
	for (int64_t s = 0; s + 1 < p_points.size(); s++) {
		if (is_gap(p_widths, s)) {
			continue;
		}
		const Vector2 from = Vector2(p_points[s].x, p_points[s].z), to = Vector2(p_points[s + 1].x, p_points[s + 1].z), line = to - from;
		const float far = MAX(MAX(widths[s], widths[s + 1]), 0.0f) * 0.5f + reach;
		const Vector2 low = (from.min(to) - corner - Vector2(far, far)) / step, high = (from.max(to) - corner + Vector2(far, far)) / step;
		const int x0 = int(CLAMP(std::floor(low.x), 0.0f, float(size.x))), x1 = int(CLAMP(std::ceil(high.x) + 1.0f, 0.0f, float(size.x)));
		const int z0 = int(CLAMP(std::floor(low.y), 0.0f, float(size.y))), z1 = int(CLAMP(std::ceil(high.y) + 1.0f, 0.0f, float(size.y)));
		const float length_squared = line.length_squared();
		for (int z = z0; z < z1; z++) {
			for (int x = x0; x < x1; x++) {
				const Vector2 offset = corner + Vector2(x, z) * step - from;
				if (mouths.is_beyond(from + offset)) {
					continue;
				}
				const float t = length_squared > 1e-8f ? CLAMP(offset.dot(line) / length_squared, 0.0f, 1.0f) : 0.0f;
				const float outside = offset.distance_to(line * t) - MAX(Math::lerp(widths[s], widths[s + 1], t), 0.0f) * 0.5f;
				if (outside >= reach) {
					continue;
				}
				if (gap == nullptr) {
					if (out.size() != total) {
						out.resize(total);
						gap = out.ptrw();
						for (int64_t i = 0; i < total; i += 2) {
							gap[i] = reach;
							gap[i + 1] = 0.0f;
						}
					}
					gap = out.ptrw();
				}
				float *here = gap + (int64_t(z) * size.x + x) * 2;
				if (outside < here[0]) {
					here[0] = outside;
					here[1] = MAX(Math::lerp(falloffs[s], falloffs[s + 1], t), 0.0f);
				}
			}
		}
	}
	return out;
}

void LandscapeOps::keep_changes(const Ref<LandscapeData> &p_data, const PackedByteArray &p_record, const PackedFloat32Array &p_heights, const PackedByteArray &p_weights, const Array &p_except) {
	const std::vector<ChangedVertex> changed = unpack_record(p_data, p_record);
	const int64_t total = int64_t(p_data->get_vertex_count().x) * p_data->get_vertex_count().y;
	if (changed.empty() || p_heights.size() != total || p_weights.size() != total * LAYERS) {
		return;
	}
	std::unordered_map<int64_t, bool> except;
	for (int64_t r = 0; r < p_except.size(); r++) {
		for (const ChangedVertex &vertex : unpack_record(p_data, p_except[r])) {
			except[vertex.index] = true;
		}
	}
	float *heights = p_data->heights_ptrw();
	uint8_t *weights = p_data->weights_ptrw();
	for (const ChangedVertex &vertex : changed) {
		if (except.count(vertex.index) > 0) {
			continue;
		}
		if (memcmp(p_heights.ptr() + vertex.index, &vertex.height_after, 4) != 0) {
			heights[vertex.index] = p_heights[vertex.index];
		}
		if (memcmp(p_weights.ptr() + vertex.index * LAYERS, vertex.weights_after, LAYERS) != 0) {
			memcpy(weights + vertex.index * LAYERS, p_weights.ptr() + vertex.index * LAYERS, LAYERS);
		}
	}
	p_data->emit_changed_region(record_rect(p_record), LandscapeData::CHANNEL_HEIGHT | LandscapeData::CHANNEL_WEIGHT);
}

Rect2i LandscapeOps::apply_spline(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, bool p_raise, bool p_lower, int p_layer, float p_strength) {
	return shape_spline(p_data, p_points, p_widths, p_falloffs, p_raise, p_lower, p_layer, p_strength, nullptr);
}

PackedByteArray LandscapeOps::build_spline(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, bool p_raise, bool p_lower, int p_layer, float p_strength) {
	std::vector<ChangedVertex> changed;
	const Rect2i rect = shape_spline(p_data, p_points, p_widths, p_falloffs, p_raise, p_lower, p_layer, p_strength, &changed);
	return changed.empty() ? PackedByteArray() : pack_record(p_data, changed, rect);
}

namespace {
Rect2i shape_spline(const Ref<LandscapeData> &p_data, const PackedVector3Array &p_points, const PackedFloat32Array &p_widths, const PackedFloat32Array &p_falloffs, bool p_raise, bool p_lower, int p_layer, float p_strength, std::vector<ChangedVertex> *r_changed) {
	if (!spline_usable(p_data, p_points, p_widths, p_falloffs)) {
		return Rect2i();
	}
	struct Hit {
		float outside; // Metres beyond the flat part; negative inside it.
		float distance; // From the middle line.
		float height;
		float weight;
		float paint;
	};
	// Only the vertices near the line, each with the piece it belongs to. On the road that is
	// the one with the nearest middle: a wider piece must not reach over its neighbours.
	std::unordered_map<int64_t, Hit> hits;
	const float spacing = p_data->get_vertex_spacing();
	constexpr float MARGIN = 0.001f; // Keeps points exactly on the outline.
	const Profile ground(p_widths, p_falloffs, spacing, LEAST_GROUND), paint(p_widths, p_falloffs, spacing, LEAST_PAINT);
	const Mouths mouths(p_points, p_widths, ground, spacing);
	const auto share = [&](const Profile &p_profile, int64_t p_s, float p_t, float p_distance, float &r_outside) {
		const float half = MAX(Math::lerp(p_profile.widths[p_s], p_profile.widths[p_s + 1], p_t), 0.0f) * 0.5f;
		const float falloff = MAX(Math::lerp(p_profile.falloffs[p_s], p_profile.falloffs[p_s + 1], p_t), 0.0f);
		r_outside = p_distance - half;
		if (r_outside <= MARGIN) {
			return 1.0f;
		}
		return falloff > 0.0f ? smooth_step(1.0f - r_outside / falloff) : 0.0f;
	};
	for (int64_t s = 0; s + 1 < p_points.size(); s++) {
		if (is_gap(p_widths, s)) {
			continue;
		}
		const Vector3 a = p_points[s], b = p_points[s + 1];
		const Vector2 from(a.x, a.z), line = Vector2(b.x, b.z) - from;
		const float length_squared = line.length_squared();
		(void)for_rect(p_data, piece_rect(p_data, p_points, ground.widths, ground.falloffs, s), [](int, int) { return 1.0f; }, [&](int x, int z, int64_t i, float) {
			const Vector2 offset = Vector2(x * spacing, z * spacing) - from;
			if (mouths.is_beyond(from + offset)) {
				return;
			}
			const float t = length_squared > 1e-8f ? CLAMP(offset.dot(line) / length_squared, 0.0f, 1.0f) : 0.0f;
			const float distance = offset.distance_to(line * t);
			float outside = 0.0f, unused = 0.0f;
			const float weight = share(ground, s, t, distance, outside);
			if (weight <= 0.0f) {
				return;
			}
			const auto found = hits.find(i);
			const bool is_on = outside <= MARGIN, was_on = found != hits.end() && found->second.outside <= MARGIN;
			if (found == hits.end() || (is_on && was_on ? distance < found->second.distance : outside < found->second.outside)) {
				hits[i] = Hit{ outside, distance, Math::lerp(float(a.y), float(b.y), t), weight, share(paint, s, t, distance, unused) };
			} });
	}
	if (hits.empty()) {
		return Rect2i();
	}
	const bool shapes = p_raise || p_lower;
	const bool paints = p_layer >= 0 && p_layer < LAYERS && p_strength > 0.0f;
	if (!shapes && !paints) {
		return Rect2i();
	}
	float *heights = shapes ? p_data->heights_ptrw() : nullptr;
	uint8_t *weights = paints ? p_data->weights_ptrw() : nullptr;
	const int64_t stride = p_data->get_vertex_count().x;
	const float strength = MIN(p_strength, 1.0f);
	const float *old_heights = p_data->heights_ptr();
	const uint8_t *old_weights = p_data->weights_ptr();
	Vector2i low(INT32_MAX, INT32_MAX), high(-1, -1);
	for (const auto &[i, hit] : hits) {
		ChangedVertex vertex_record;
		vertex_record.index = i;
		vertex_record.height_before = old_heights[i];
		memcpy(vertex_record.weights_before, old_weights + i * LAYERS, LAYERS);
		if (shapes) {
			const float difference = hit.height - heights[i];
			if (difference > 0.0f ? p_raise : p_lower) {
				heights[i] += difference * hit.weight;
			}
		}
		if (paints) {
			uint8_t *vertex = weights + i * LAYERS;
			const int value = int(std::lround(vertex[p_layer] + (255.0f - vertex[p_layer]) * hit.paint * strength));
			if (value != vertex[p_layer]) {
				vertex[p_layer] = uint8_t(value);
				LandscapeData::normalize_weights(vertex, 255 - value, p_layer);
			}
		}
		if (r_changed != nullptr) {
			vertex_record.height_after = old_heights[i];
			memcpy(vertex_record.weights_after, old_weights + i * LAYERS, LAYERS);
			if (vertex_record.height_before != vertex_record.height_after || memcmp(vertex_record.weights_before, vertex_record.weights_after, LAYERS) != 0) {
				r_changed->push_back(vertex_record);
			}
		}
		const Vector2i place(int(i % stride), int(i / stride));
		low = Vector2i(MIN(low.x, place.x), MIN(low.y, place.y));
		high = Vector2i(MAX(high.x, place.x), MAX(high.y, place.y));
	}
	const Rect2i changed(low, high - low + Vector2i(1, 1));
	p_data->emit_changed_region(changed, (shapes ? LandscapeData::CHANNEL_HEIGHT : 0) | (paints ? LandscapeData::CHANNEL_WEIGHT : 0));
	return changed;
}
} // namespace

Rect2i LandscapeOps::erode_thermal(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, float p_talus, int p_iterations) {
	const Rect2i rect = brush_rect(p_data, p_center, p_brush);
	if (!rect.has_area()) {
		return Rect2i();
	}
	const int width = rect.size.x, depth = rect.size.y;
	std::vector<float> mask(size_t(width) * depth, 0.0f), moved(size_t(width) * depth);
	const auto local = [&](int x, int z) { return size_t(z) * width + x; };
	(void)for_brush(p_data, p_center, p_brush, [&](int x, int z, int64_t, float w) {
		mask[local(x - rect.position.x, z - rect.position.y)] = w;
	});
	const float slope = std::tan(Math::deg_to_rad(CLAMP(p_talus, 0.0f, 89.0f))) * p_data->get_vertex_spacing();
	const float factor = MIN(blend_factor(p_brush, p_delta), 1.0f);
	const int64_t stride = p_data->get_vertex_count().x;
	const int64_t base = rect.position.y * stride + rect.position.x;
	constexpr int OFFSETS[8][2] = { { 1, 0 }, { -1, 0 }, { 0, 1 }, { 0, -1 }, { 1, 1 }, { -1, 1 }, { 1, -1 }, { -1, -1 } };
	// Read first: asking for a writable pointer copies the arrays an undo step shares.
	const float *before = p_data->heights_ptr();
	float *heights = nullptr;
	Vector2i low(INT32_MAX, INT32_MAX), high(-1, -1);
	for (int round = 0; round < CLAMP(p_iterations, 1, 64); round++) {
		std::fill(moved.begin(), moved.end(), 0.0f);
		bool any = false;
		for (int z = 0; z < depth; z++) {
			for (int x = 0; x < width; x++) {
				const float w = mask[local(x, z)];
				if (w <= 0.0f) {
					continue;
				}
				const float height = before[base + z * stride + x];
				float excess[8], sum = 0.0f, most = 0.0f;
				for (int o = 0; o < 8; o++) {
					const int nx = x + OFFSETS[o][0], nz = z + OFFSETS[o][1];
					excess[o] = 0.0f;
					if (nx < 0 || nz < 0 || nx >= width || nz >= depth || mask[local(nx, nz)] <= 0.0f) {
						continue;
					}
					const float over = height - before[base + nz * stride + nx] - slope * (o < 4 ? 1.0f : 1.41421356f);
					if (over > 0.0001f) {
						excess[o] = over;
						sum += over;
						most = MAX(most, over);
					}
				}
				if (sum <= 0.0f) {
					continue;
				}
				any = true;
				const float amount = 0.5f * most * w * factor;
				moved[local(x, z)] -= amount;
				low = Vector2i(MIN(low.x, x), MIN(low.y, z));
				high = Vector2i(MAX(high.x, x), MAX(high.y, z));
				for (int o = 0; o < 8; o++) {
					if (excess[o] > 0.0f) {
						const int nx = x + OFFSETS[o][0], nz = z + OFFSETS[o][1];
						moved[local(nx, nz)] += amount * excess[o] / sum;
						low = Vector2i(MIN(low.x, nx), MIN(low.y, nz));
						high = Vector2i(MAX(high.x, nx), MAX(high.y, nz));
					}
				}
			}
		}
		if (!any) {
			break;
		}
		if (heights == nullptr) {
			heights = p_data->heights_ptrw();
			before = heights;
		}
		for (int z = 0; z < depth; z++) {
			for (int x = 0; x < width; x++) {
				heights[base + z * stride + x] += moved[local(x, z)];
			}
		}
	}
	if (high.x < 0) {
		return Rect2i();
	}
	const Rect2i changed(rect.position + low, high - low + Vector2i(1, 1));
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_HEIGHT);
	return changed;
}

Rect2i LandscapeOps::erode_hydraulic(const Ref<LandscapeData> &p_data, const Vector2 &p_center, const Ref<LandscapeBrush> &p_brush, float p_delta, const Dictionary &p_params) {
	const Rect2i rect = brush_rect(p_data, p_center, p_brush);
	if (!rect.has_area() || rect.size.x < 3 || rect.size.y < 3) {
		return Rect2i();
	}
	const float inertia = CLAMP(float(p_params.get("inertia", 0.05f)), 0.0f, 0.99f);
	const float capacity = MAX(float(p_params.get("capacity", 1.0f)), 0.0f);
	const float deposition = CLAMP(float(p_params.get("deposition", 0.3f)), 0.0f, 1.0f);
	const float erosion = CLAMP(float(p_params.get("erosion", 0.1f)), 0.0f, 1.0f);
	const float evaporation = CLAMP(float(p_params.get("evaporation", 0.01f)), 0.0f, 1.0f);
	const int max_steps = CLAMP(int(p_params.get("max_steps", 64)), 1, 1024);
	Random random(uint32_t(int64_t(p_params.get("seed", 0))));
	// A dab is short, so the fraction of a drop is decided by chance.
	const int droplets = int(CLAMP(float(p_params.get("droplets", 2000.0f)) * p_delta, 0.0f, 1000000.0f) + random.next());
	// Low gravity, capacity and erosion make the water cut channels; high values plane
	// the whole slope off evenly.
	constexpr float GRAVITY = 1.0f, MIN_CAPACITY = 0.01f;

	// Works on a copy in units of the vertex spacing, where a height difference
	// between neighbours is the slope.
	const int width = rect.size.x, depth = rect.size.y;
	const float spacing = p_data->get_vertex_spacing(), strength = p_brush->get_strength();
	const int64_t stride = p_data->get_vertex_count().x;
	const int64_t base = rect.position.y * stride + rect.position.x;
	std::vector<float> ground(size_t(width) * depth), change(size_t(width) * depth, 0.0f), mask(size_t(width) * depth, 0.0f);
	const auto local = [&](int x, int z) { return size_t(z) * width + x; };
	for (int z = 0; z < depth; z++) {
		for (int x = 0; x < width; x++) {
			ground[local(x, z)] = p_data->heights_ptr()[base + z * stride + x] / spacing;
		}
	}
	(void)for_brush(p_data, p_center, p_brush, [&](int x, int z, int64_t, float w) {
		mask[local(x - rect.position.x, z - rect.position.y)] = w * strength;
	});
	const auto add = [&](size_t i, float amount) {
		ground[i] += amount;
		change[i] += amount;
	};
	// Height and slope at a point between four vertices.
	const auto height_at = [&](const Vector2 &p, Vector2 *r_slope) {
		const int x = MIN(int(p.x), width - 2), z = MIN(int(p.y), depth - 2);
		const float u = p.x - x, v = p.y - z;
		const float a = ground[local(x, z)], b = ground[local(x + 1, z)], c = ground[local(x, z + 1)], d = ground[local(x + 1, z + 1)];
		if (r_slope != nullptr) {
			*r_slope = Vector2((b - a) * (1.0f - v) + (d - c) * v, (c - a) * (1.0f - u) + (d - b) * u);
		}
		return (a * (1.0f - u) + b * u) * (1.0f - v) + (c * (1.0f - u) + d * u) * v;
	};
	for (int n = 0; n < droplets; n++) {
		Vector2 position(random.next() * (width - 1), random.next() * (depth - 1));
		if (random.next() * strength >= mask[local(int(position.x + 0.5f), int(position.y + 0.5f))]) {
			continue;
		}
		Vector2 direction;
		float speed = 1.0f, water = 1.0f, sediment = 0.0f;
		for (int step = 0; step < max_steps; step++) {
			const int x = MIN(int(position.x), width - 2), z = MIN(int(position.y), depth - 2);
			const float u = position.x - x, v = position.y - z;
			Vector2 slope;
			const float height = height_at(position, &slope);
			direction = direction * inertia - slope * (1.0f - inertia);
			const float length = direction.length();
			if (length < 1e-6f) {
				break;
			}
			direction /= length;
			const Vector2 next = position + direction;
			if (next.x < 0.0f || next.y < 0.0f || next.x >= width - 1 || next.y >= depth - 1 || mask[local(int(next.x + 0.5f), int(next.y + 0.5f))] <= 0.0f) {
				break;
			}
			const float fall = height - height_at(next, nullptr); // Positive downhill.
			const float limit = MAX(fall * speed * water * capacity, MIN_CAPACITY);
			const size_t corners[4] = { local(x, z), local(x + 1, z), local(x, z + 1), local(x + 1, z + 1) };
			const float shares[4] = { (1.0f - u) * (1.0f - v), u * (1.0f - v), (1.0f - u) * v, u * v };
			if (sediment > limit || fall < 0.0f) {
				// Fill the pit it just ran into, or drop what it cannot carry.
				const float amount = fall < 0.0f ? MIN(-fall, sediment) : (sediment - limit) * deposition;
				sediment -= amount;
				for (int c = 0; c < 4; c++) {
					if (mask[corners[c]] > 0.0f) {
						add(corners[c], amount * shares[c]);
					}
				}
			} else {
				// Spread over a small disc; digging single vertices leaves needles.
				const float amount = MIN((limit - sediment) * erosion, fall);
				constexpr float REACH = 2.5f;
				const int cx = int(position.x + 0.5f), cz = int(position.y + 0.5f);
				float total = 0.0f, weights[25];
				for (int o = 0; o < 25; o++) {
					const int px = cx + o % 5 - 2, pz = cz + o / 5 - 2;
					weights[o] = MAX(REACH - Vector2(px, pz).distance_to(position), 0.0f);
					total += weights[o];
				}
				for (int o = 0; o < 25; o++) {
					const int px = cx + o % 5 - 2, pz = cz + o / 5 - 2;
					if (weights[o] <= 0.0f || px < 0 || pz < 0 || px >= width || pz >= depth) {
						continue;
					}
					const size_t i = local(px, pz);
					const float dug = amount * weights[o] / total * mask[i];
					add(i, -dug);
					sediment += dug;
				}
			}
			speed = std::sqrt(MAX(speed * speed + fall * GRAVITY, 0.0f));
			water *= 1.0f - evaporation;
			position = next;
		}
	}
	float *heights = p_data->heights_ptrw();
	Vector2i low(INT32_MAX, INT32_MAX), high(-1, -1);
	for (int z = 0; z < depth; z++) {
		for (int x = 0; x < width; x++) {
			const float amount = change[local(x, z)];
			if (amount != 0.0f) {
				heights[base + z * stride + x] += amount * spacing;
				low = Vector2i(MIN(low.x, x), MIN(low.y, z));
				high = Vector2i(MAX(high.x, x), MAX(high.y, z));
			}
		}
	}
	if (high.x < 0) {
		return Rect2i();
	}
	const Rect2i changed(rect.position + low, high - low + Vector2i(1, 1));
	p_data->emit_changed_region(changed, LandscapeData::CHANNEL_HEIGHT);
	return changed;
}

void LandscapeOps::bind_advanced() {
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("ramp", "data", "from", "to", "width", "falloff"), &LandscapeOps::ramp);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("ramp_rect", "data", "from", "to", "width", "falloff"), &LandscapeOps::ramp_rect);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("noise", "data", "center", "brush", "delta", "seed", "scale", "amplitude"), &LandscapeOps::noise);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("paint_hole", "data", "center", "brush", "hole"), &LandscapeOps::paint_hole);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("hole_rect", "data", "center", "brush"), &LandscapeOps::hole_rect);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("mirror", "data", "axis", "rotate", "blend"), &LandscapeOps::mirror);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("copy_region", "data", "rect"), &LandscapeOps::copy_region);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("paste_region", "data", "region", "at", "turns", "height_offset", "blend"), &LandscapeOps::paste_region);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("erode_thermal", "data", "center", "brush", "delta", "talus", "iterations"), &LandscapeOps::erode_thermal, DEFVAL(35.0f), DEFVAL(4));
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("erode_hydraulic", "data", "center", "brush", "delta", "params"), &LandscapeOps::erode_hydraulic, DEFVAL(Dictionary()));
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("apply_spline", "data", "points", "widths", "falloffs", "raise", "lower", "layer", "strength"), &LandscapeOps::apply_spline);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("build_spline", "data", "points", "widths", "falloffs", "raise", "lower", "layer", "strength"), &LandscapeOps::build_spline);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("take_back", "data", "record"), &LandscapeOps::take_back);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("record_components", "data", "record"), &LandscapeOps::record_components);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("record_rect", "record"), &LandscapeOps::record_rect);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("ground_before", "data", "records", "rect"), &LandscapeOps::ground_before);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("join_crossings", "points", "widths", "falloffs", "spacing", "limit"), &LandscapeOps::join_crossings);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("spline_gap", "data", "cells", "points", "widths", "falloffs", "gap"), &LandscapeOps::spline_gap);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("keep_changes", "data", "record", "heights", "weights", "except"), &LandscapeOps::keep_changes);
	ClassDB::bind_static_method("LandscapeOps", D_METHOD("spline_components", "data", "points", "widths", "falloffs"), &LandscapeOps::spline_components);
	BIND_ENUM_CONSTANT(MIRROR_X_LOW_TO_HIGH);
	BIND_ENUM_CONSTANT(MIRROR_X_HIGH_TO_LOW);
	BIND_ENUM_CONSTANT(MIRROR_Z_LOW_TO_HIGH);
	BIND_ENUM_CONSTANT(MIRROR_Z_HIGH_TO_LOW);
}
