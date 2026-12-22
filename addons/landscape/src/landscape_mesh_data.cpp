#include "landscape_mesh_data.h"

#include "landscape_ops.h"

#include <godot_cpp/classes/mesh.hpp>
#include <godot_cpp/classes/worker_thread_pool.hpp>

#include <algorithm>
#include <cstring>
#include <cmath>
#include <memory>

using namespace godot;

namespace {
constexpr float SHAPE_MARGIN = 3.0f;

float smooth_step(float t) {
	t = CLAMP(t, 0.0f, 1.0f);
	return t * t * (3.0f - 2.0f * t);
}

float brush_weight(float p_distance, float p_radius, float p_falloff) {
	const float inner = p_radius * (1.0f - p_falloff);
	if (p_distance >= p_radius) {
		return 0.0f;
	}
	return p_distance <= inner ? 1.0f : smooth_step((p_radius - p_distance) / MAX(p_radius - inner, 0.0001f));
}

// Union of two solids with a rounded joint.
float smooth_max(float a, float b, float k) {
	if (k <= 0.0001f) {
		return MAX(a, b);
	}
	const float h = MAX(k - std::fabs(a - b), 0.0f) / k;
	return MAX(a, b) + h * h * k * 0.25f;
}

float hash(int x, int y, int z, int seed) {
	uint32_t h = uint32_t(x) * 374761393u + uint32_t(y) * 668265263u + uint32_t(z) * 2147483647u + uint32_t(seed) * 1274126177u;
	h = (h ^ (h >> 13)) * 1274126177u;
	h ^= h >> 16;
	return float(h & 0xffffff) / float(0x7fffff) - 1.0f;
}

float noise(const Vector3 &p, int seed) {
	const float fx = std::floor(p.x), fy = std::floor(p.y), fz = std::floor(p.z);
	const float tx = smooth_step(p.x - fx), ty = smooth_step(p.y - fy), tz = smooth_step(p.z - fz);
	const int x = int(fx), y = int(fy), z = int(fz);
	float r = 0.0f;
	for (int i = 0; i < 8; i++) {
		const int ox = i & 1, oy = i >> 1 & 1, oz = i >> 2;
		r += hash(x + ox, y + oy, z + oz, seed) * (ox ? tx : 1.0f - tx) * (oy ? ty : 1.0f - ty) * (oz ? tz : 1.0f - tz);
	}
	return r;
}

float rough_noise(const Vector3 &p, float size) {
	return noise(p / size, 1) * 0.65f + noise(p / size * 2.3f, 2) * 0.35f;
}

// How the surface cuts through a cube, for each of the 256 ways its corners can be
// solid. Built from the faces: on every face, solid corners that only touch
// diagonally stay apart, so neighbouring cubes always agree and leave no gaps.
struct CubeTable {
	uint8_t edge_corners[12][2];
	std::vector<uint8_t> triangles[256];

	CubeTable() {
		int count = 0;
		int edge_of[8][8] = {};
		for (int axis = 0; axis < 3; axis++) {
			for (int c = 0; c < 8; c++) {
				if (!(c >> axis & 1)) {
					const int d = c | 1 << axis;
					edge_corners[count][0] = uint8_t(c);
					edge_corners[count][1] = uint8_t(d);
					edge_of[c][d] = edge_of[d][c] = count++;
				}
			}
		}
		// Corners of each face, counter-clockwise seen from outside.
		const int faces[6][4] = { { 0, 4, 6, 2 }, { 1, 3, 7, 5 }, { 0, 1, 5, 4 }, { 2, 6, 7, 3 }, { 0, 2, 3, 1 }, { 4, 5, 7, 6 } };
		for (int mask = 1; mask < 255; mask++) {
			int next[12];
			std::fill(next, next + 12, -1);
			for (const int(&face)[4] : faces) {
				for (int i = 0; i < 4; i++) {
					// A run of solid corners starts at i.
					if (!(mask >> face[i] & 1) || (mask >> face[(i + 3) % 4] & 1)) {
						continue;
					}
					int last = i;
					while (mask >> face[(last + 1) % 4] & 1) {
						last = (last + 1) % 4;
					}
					const int enter = edge_of[face[(i + 3) % 4]][face[i]];
					const int leave = edge_of[face[last]][face[(last + 1) % 4]];
					next[leave] = enter;
				}
			}
			bool done[12] = {};
			for (int e = 0; e < 12; e++) {
				if (next[e] < 0 || done[e]) {
					continue;
				}
				std::vector<int> loop;
				for (int at = e; !done[at]; at = next[at]) {
					done[at] = true;
					loop.push_back(at);
				}
				for (size_t i = 1; i + 1 < loop.size(); i++) {
					// Godot's front faces run clockwise.
					triangles[mask].push_back(uint8_t(loop[0]));
					triangles[mask].push_back(uint8_t(loop[i]));
					triangles[mask].push_back(uint8_t(loop[i + 1]));
				}
			}
		}
	}
};

// Squared distance from a point to a triangle.
float triangle_distance_squared(const Vector3 &p, const Vector3 &a, const Vector3 &b, const Vector3 &c) {
	const Vector3 ab = b - a, ac = c - a, ap = p - a;
	const float d1 = ab.dot(ap), d2 = ac.dot(ap);
	if (d1 <= 0.0f && d2 <= 0.0f) {
		return ap.length_squared();
	}
	const Vector3 bp = p - b;
	const float d3 = ab.dot(bp), d4 = ac.dot(bp);
	if (d3 >= 0.0f && d4 <= d3) {
		return bp.length_squared();
	}
	const float vc = d1 * d4 - d3 * d2;
	if (vc <= 0.0f && d1 >= 0.0f && d3 <= 0.0f) {
		return (ap - ab * (d1 / MAX(d1 - d3, 1e-12f))).length_squared();
	}
	const Vector3 cp = p - c;
	const float d5 = ab.dot(cp), d6 = ac.dot(cp);
	if (d6 >= 0.0f && d5 <= d6) {
		return cp.length_squared();
	}
	const float vb = d5 * d2 - d1 * d6;
	if (vb <= 0.0f && d2 >= 0.0f && d6 <= 0.0f) {
		return (ap - ac * (d2 / MAX(d2 - d6, 1e-12f))).length_squared();
	}
	const float va = d3 * d6 - d5 * d4;
	if (va <= 0.0f && d4 - d3 >= 0.0f && d5 - d6 >= 0.0f) {
		return (bp - (c - b) * ((d4 - d3) / MAX((d4 - d3) + (d5 - d6), 1e-12f))).length_squared();
	}
	const float sum = va + vb + vc;
	if (sum <= 1e-20f) {
		return MIN(ap.length_squared(), MIN(bp.length_squared(), cp.length_squared()));
	}
	return (ap - ab * (vb / sum) - ac * (vc / sum)).length_squared();
}

// Calls p_run(0) to p_run(p_count - 1), on several threads when that is worth it.
template <typename F>
void run_parallel(int p_count, bool p_is_large, F p_run) {
	if (!p_is_large || p_count < 2) {
		for (int i = 0; i < p_count; i++) {
			p_run(i);
		}
		return;
	}
	WorkerThreadPool *pool = WorkerThreadPool::get_singleton();
	pool->wait_for_group_task_completion(pool->add_native_group_task([](void *p_self, uint32_t p_index) { (*static_cast<F *>(p_self))(int(p_index)); }, &p_run, p_count, -1, true));
}

const CubeTable &cube_table() {
	static const CubeTable table;
	return table;
}
} // namespace

int64_t LandscapeMeshData::index(int x, int y, int z) const {
	const Vector3i s = size();
	return (int64_t(z) * (s.x + 1) + x) * (s.y + 1) + y;
}

int64_t LandscapeMeshData::shape_index(int x, int y, int z) const {
	const Vector3i s = shape_size();
	return (int64_t(z) * (s.x + 1) + x) * (s.y + 1) + y;
}

float LandscapeMeshData::shape_height(int x, int z) const {
	return turned ? shape_heights[size_t(z) * (shape_size().x + 1) + x] : column(x, z).height;
}

Vector2 LandscapeMeshData::to_shape(float x, float z) const {
	const Vector3i s = shape_size();
	const float dx = (x - middle.x) / shape_cell(), dz = (z - middle.y) / shape_cell();
	return Vector2(dx * turn_cos - dz * turn_sin + s.x * 0.5f, dx * turn_sin + dz * turn_cos + s.z * 0.5f);
}

Vector2 LandscapeMeshData::from_shape(float x, float z) const {
	const Vector3i s = shape_size();
	const float dx = (x - s.x * 0.5f) * shape_cell(), dz = (z - s.z * 0.5f) * shape_cell();
	return Vector2(dx * turn_cos + dz * turn_sin + middle.x, -dx * turn_sin + dz * turn_cos + middle.y);
}

template <typename F>
void LandscapeMeshData::read_shape(int x, int y, int z, F p_add) const {
	if (!turned) {
		p_add(shape_index(x, y, z), 1.0f);
		return;
	}
	const Vector3i s = shape_size();
	const Column &c = column(x, z);
	const float gx = CLAMP(c.at_x, 0.0f, float(s.x)), gz = CLAMP(c.at_z, 0.0f, float(s.z));
	const int x0 = MIN(int(gx), s.x - 1), z0 = MIN(int(gz), s.z - 1);
	for (int i = 0; i < 4; i++) {
		const float share = ((i & 1) ? gx - x0 : 1.0f - (gx - x0)) * ((i >> 1) ? gz - z0 : 1.0f - (gz - z0));
		p_add(shape_index(x0 + (i & 1), y, z0 + (i >> 1)), share);
	}
}

Vector3 LandscapeMeshData::point(int x, int y, int z) const {
	const float c = cell();
	return Vector3(x * c, column(x, z).height + (y - ground_level()) * c, z * c);
}

LandscapeMeshData::Mix LandscapeMeshData::mix(const Column &p_column) const {
	const Vector3i s = shape_size();
	const float gx = CLAMP(p_column.at_x, 0.0f, float(s.x)), gz = CLAMP(p_column.at_z, 0.0f, float(s.z));
	const int x0 = MIN(int(gx), s.x - 1), z0 = MIN(int(gz), s.z - 1);
	Mix m;
	m.count = 4;
	for (int i = 0; i < 4; i++) {
		m.first[i] = shape_index(x0 + (i & 1), 0, z0 + (i >> 1));
		m.share[i] = ((i & 1) ? gx - x0 : 1.0f - (gx - x0)) * ((i >> 1) ? gz - z0 : 1.0f - (gz - z0));
	}
	return m;
}

// What the shape adds to its own ground at a level of its grid, in metres as placed.
float LandscapeMeshData::difference(const Mix &p_mix, float p_level) const {
	const int top = below + above;
	if (p_level < 0.0f || p_level > top) {
		return 0.0f;
	}
	const int y = MIN(int(p_level), top - 1);
	const float t = p_level - y, half = raw_cell() * 0.5f;
	const float *v = values.ptr();
	float a = 0.0f, b = 0.0f;
	for (int i = 0; i < p_mix.count; i++) {
		a += v[p_mix.first[i] + y] * p_mix.share[i];
		b += v[p_mix.first[i] + y + 1] * p_mix.share[i];
	}
	a = y == 0 ? MAX(a, half) : a;
	b = y + 1 == top ? MIN(b, -half) : b;
	return (a + (b - a) * t - (below - p_level) * raw_cell()) * scale;
}

namespace {
// From the difference to the shape's own ground to the difference to a terrain that is
// p_lift lower. Where the shape is plain ground the result is plain terrain, elsewhere
// the surface stays where the shape has it. p_ramp is the width of the step between.
float shift(float d, float p_lift, float p_ramp) {
	const float a = std::fabs(p_lift);
	if (a < 1e-4f) {
		return d;
	}
	const float side = p_lift > 0.0f ? 1.0f : -1.0f;
	const float q = d * side; // Above 0 it moves away from the ground.
	const float r = q <= -a ? q + a : (q <= 0.0f ? 0.0f : (q < p_ramp ? q * (1.0f + a / p_ramp) : q + a));
	return r * side;
}

float unshift(float e, float p_lift, float p_ramp) {
	const float a = std::fabs(p_lift);
	if (a < 1e-4f) {
		return e;
	}
	const float side = p_lift > 0.0f ? 1.0f : -1.0f;
	const float q = e * side;
	return (q < 0.0f ? q - a : (q < p_ramp + a ? q * p_ramp / (p_ramp + a) : q - a)) * side;
}
} // namespace

// p_foot and p_head are the differences one level over and under the shape's ground. A
// raised rock is extended down to the terrain, and a lowered pit up to it: what the
// shape would have there was never stored.
float LandscapeMeshData::warp(float p_difference, float p_foot, float p_head, float p_ground, float p_lift) const {
	const float ramp = 2.0f * cell(), step = shape_cell(), a = std::fabs(p_lift);
	const float r = p_ground + shift(p_difference, p_lift, ramp);
	const float side = p_lift > 0.0f ? 1.0f : -1.0f;
	const float end = (p_lift > 0.0f ? p_foot : p_head) * side;
	if (a < 1e-4f || end <= 0.0f || -p_ground * side >= a + step) {
		return r;
	}
	const float goal = MIN(-(a + step) + shift(end * side, p_lift, ramp) * side, -p_ground * side + step);
	const float share = MIN(a / step, 1.0f) * MAX(1.0f - std::fabs(p_difference) / ramp, 0.0f);
	return goal > r * side ? r + (goal * side - r) * share : r;
}

// A road lies on ground of its own, so that it also bridges a cave; farther down the
// shape stays as it is. Over the road and its sides the shape is cut away. The rest of
// it is not touched, however close it is.
float LandscapeMeshData::under_road(float p_solid, float p_ground, const Column &p_column) const {
	float out = p_solid;
	if (p_column.cover > 0.0f) {
		out += (MAX(out, MIN(p_ground, road_depth() - p_ground)) - out) * p_column.cover;
	}
	// The walls of the cut lean back over the sides of the road. Rounding their edge
	// removes the thin splinters where a wall just touches the surface of the shape.
	const float wall = MAX(p_ground, p_column.gap - MIN(MAX(-p_ground, 0.0f) * 0.5f, p_column.falloff));
	const float width = 1.5f * cell(), near = MAX(width - std::fabs(out - wall), 0.0f);
	const float cut = MIN(out, wall) - near * near / (4.0f * width);
	return MAX(cut, MIN(MIN(out, wall), p_ground));
}

float LandscapeMeshData::warped_solid(const Column &p_column, const Mix &p_mix, float p_foot, float p_head, float p_ground) const {
	const float d = difference(p_mix, below + (-p_ground - p_column.lift) / shape_cell());
	const float own = warp(d, p_foot, p_head, p_ground, p_column.lift);
	return under_road(p_ground + (own - p_ground) * p_column.mask, p_ground, p_column);
}

template <typename F>
void LandscapeMeshData::edit(int64_t p_index, const Vector3i &p_grid, F p_change) {
	float &v = values.ptrw()[p_index];
	if (!warped) {
		v = p_change(v);
		return;
	}
	const float lift = shape_lifts[size_t(p_grid.z) * (shape_size().x + 1) + p_grid.x];
	const float plain = (below - p_grid.y) * raw_cell(), ground = plain * scale - lift;
	const Mix m = { { p_index - p_grid.y }, { 1.0f }, 1 };
	const float now = warp((v - plain) * scale, difference(m, below + 1), difference(m, below - 1), ground, lift);
	const float then = p_change(now);
	if (then != now) {
		v = plain + unshift(then - ground, lift, 2.0f * cell()) / scale;
	}
}

// The block's own shape, fading into plain terrain towards the border. The bottom is
// always solid and the top always open, so the surface can never end in mid-air.
float LandscapeMeshData::solid(int x, int y, int z) const {
	const float ground = (ground_level() - y) * cell();
	const Column &c = column(x, z);
	const float mask = c.mask;
	float v = ground;
	if (warped) {
		if (mask > 0.0f) {
			const Mix m = mix(c);
			v = warped_solid(c, m, difference(m, below + 1), difference(m, below - 1), ground);
		}
	} else if (mask > 0.0f) {
		float own = 0.0f;
		read_shape(x, y, z, [&](int64_t i, float p_share) { own += values.ptr()[i] * p_share; });
		v += (own - ground) * mask;
	}
	if (y == 0) {
		return MAX(v, cell() * 0.5f);
	}
	return y == size().y ? MIN(v, -cell() * 0.5f) : v;
}

// All of solid() for one column of the block.
void LandscapeMeshData::fill_column(int x, int z, float *r_field) const {
	const int top = size().y, level = ground_level();
	const Column &c = column(x, z);
	const float step = cell(), mask = c.mask;
	for (int y = 0; y <= top; y++) {
		r_field[y] = (level - y) * step;
	}
	if (warped) {
		if (mask > 0.0f) {
			const Mix m = mix(c);
			const float foot = difference(m, below + 1), head = difference(m, below - 1);
			for (int y = 0; y <= top; y++) {
				r_field[y] = warped_solid(c, m, foot, head, r_field[y]);
			}
		}
	} else if (mask > 0.0f) {
		const float *v = values.ptr();
		if (turned) {
			const float *corners[4];
			float shares[4];
			int k = 0;
			read_shape(x, 0, z, [&](int64_t i, float p_share) {
				corners[k] = v + i;
				shares[k++] = p_share;
			});
			for (int y = 0; y <= top; y++) {
				const float own = corners[0][y] * shares[0] + corners[1][y] * shares[1] + corners[2][y] * shares[2] + corners[3][y] * shares[3];
				r_field[y] += (own - r_field[y]) * mask;
			}
		} else {
			const float *own = v + shape_index(x, 0, z);
			for (int y = 0; y <= top; y++) {
				r_field[y] += (own[y] - r_field[y]) * mask;
			}
		}
	}
	r_field[0] = MAX(r_field[0], step * 0.5f);
	r_field[top] = MIN(r_field[top], -step * 0.5f);
}

Vector3 LandscapeMeshData::field_normal(const float *p_field, int x, int y, int z) const {
	const Vector3i s = size();
	const Column &c = column(x, z);
	if (x == 0 || z == 0 || x == s.x || z == s.z) {
		return Vector3(-c.slope_x, 1.0f, -c.slope_z).normalized();
	}
	const int64_t i = index(x, y, z), along_x = s.y + 1, along_z = along_x * (s.x + 1);
	const int up = y < s.y ? 1 : 0, down = y > 0 ? 1 : 0;
	const float two = 2.0f * cell();
	const float dy = (p_field[i + up] - p_field[i - down]) / ((up + down) * cell());
	// The columns are shifted against each other by the slope of the terrain.
	const float dx = (p_field[i + along_x] - p_field[i - along_x]) / two - dy * c.slope_x;
	const float dz = (p_field[i + along_z] - p_field[i - along_z]) / two - dy * c.slope_z;
	const Vector3 n(-dx, -dy, -dz);
	return n.length_squared() > 1e-10f ? n.normalized() : Vector3(0, 1, 0);
}

void LandscapeMeshData::create(const Vector2i &p_footprint, float p_spacing, int p_subdivisions, float p_depth, float p_height) {
	const float c = p_spacing / MAX(p_subdivisions, 1);
	const int down = MAX(int(std::ceil(p_depth / c)), 2), up = MAX(int(std::ceil(p_height / c)), 2);
	const int64_t points = (int64_t(p_footprint.x) * p_subdivisions + 1) * (int64_t(p_footprint.y) * p_subdivisions + 1) * (down + up + 1);
	ERR_FAIL_COND_MSG(p_footprint.x < 2 || p_footprint.y < 2 || p_spacing <= 0.0f || p_subdivisions < 1, "A mesh piece needs at least 2 x 2 cells.");
	ERR_FAIL_COND_MSG(points > MAX_POINTS, "This mesh piece is too large. Make it smaller or coarser.");
	footprint = p_footprint;
	spacing = p_spacing;
	subdivisions = p_subdivisions;
	below = down;
	above = up;
	values.resize(points);
	float *v = values.ptrw();
	for (int64_t i = 0; i < points; i++) {
		v[i] = (below - int(i % (below + above + 1))) * c;
	}
	paint.resize(points * LAYERS);
	paint.fill(0);
	columns.clear();
	turned = warped = false;
	scale = 1.0f;
	touch();
}

bool LandscapeMeshData::is_valid() const {
	const Vector3i s = shape_size();
	const int64_t points = int64_t(s.x + 1) * (s.y + 1) * (s.z + 1);
	return s.x > 0 && s.z > 0 && s.y > 1 && points <= MAX_POINTS && values.size() == points && paint.size() == points * LAYERS;
}

void LandscapeMeshData::fit(const Ref<LandscapeData> &p_data, const Vector2i &p_origin) {
	place(p_data, Vector2(p_origin) + Vector2(footprint) * 0.5f, 0.0f);
}

namespace {
// Exact for quarter turns, so that those lose nothing.
Vector2 turn_vector(float p_turn) {
	Vector2 v(std::cos(p_turn), std::sin(p_turn));
	for (int k = 0; k < 2; k++) {
		if (std::fabs(v[k]) < 1e-4f) {
			v[k] = 0.0f;
			v[1 - k] = v[1 - k] > 0.0f ? 1.0f : -1.0f;
		}
	}
	return v;
}
} // namespace

Rect2i LandscapeMeshData::get_cells(const Vector2 &p_middle, float p_turn, float p_scale) const {
	const Vector2 v = turn_vector(p_turn) * p_scale;
	if (v.x == 1.0f && v.y == 0.0f) {
		return Rect2i(Vector2i((p_middle - Vector2(footprint) * 0.5f).round()), footprint);
	}
	const Vector2 half = Vector2(std::fabs(footprint.x * v.x) + std::fabs(footprint.y * v.y), std::fabs(footprint.x * v.y) + std::fabs(footprint.y * v.x)) * 0.5f;
	const float e = 0.001f;
	const Vector2i from((p_middle - half + Vector2(e, e)).floor()), to((p_middle + half - Vector2(e, e)).ceil());
	return Rect2i(from, to - from);
}

bool LandscapeMeshData::place(const Ref<LandscapeData> &p_data, const Vector2 &p_middle, float p_turn, float p_lift, float p_scale, const PackedFloat32Array &p_ground, const PackedByteArray &p_weights, const PackedFloat32Array &p_gap) {
	ERR_FAIL_COND_V(!is_valid() || p_data.is_null() || !p_data->is_valid() || p_scale <= 0.0f, false);
	const Rect2i cells = get_cells(p_middle, p_turn, p_scale);
	const Vector2i origin = cells.position;
	const int64_t corners = int64_t(cells.size.x + 1) * (cells.size.y + 1);
	const bool has_ground = p_ground.size() == corners, has_gap = p_gap.size() == int64_t(cells.size.x * LandscapeOps::GAP_PARTS + 1) * (cells.size.y * LandscapeOps::GAP_PARTS + 1) * 2, has_weights = p_weights.size() == corners * LAYERS;
	const Vector2i last = p_data->get_vertex_count() - Vector2i(1, 1);
	const float *h = p_data->heights_ptr();
	const uint8_t *w = p_data->weights_ptr();
	const int64_t stride = last.x + 1;
	const auto at = [&](int x, int z) { return int64_t(CLAMP(z, 0, last.y)) * stride + CLAMP(x, 0, last.x); };
	const auto corner = [&](int vx, int vz) { return int64_t(CLAMP(vz - origin.y, 0, cells.size.y)) * (cells.size.x + 1) + CLAMP(vx - origin.x, 0, cells.size.x); };
	const Vector2 v = turn_vector(p_turn);
	const bool will_warp = p_scale != 1.0f || std::fabs(p_lift) > 1e-4f || has_ground || has_gap;
	int new_fineness = subdivisions, new_below = below, new_above = above;
	if (will_warp) {
		float low = p_lift, high = p_lift;
		for (int z = 0; has_ground && z <= cells.size.y; z++) {
			for (int x = 0; x <= cells.size.x; x++) {
				const float off = p_lift + p_ground[corner(origin.x + x, origin.y + z)] - h[at(origin.x + x, origin.y + z)];
				low = MIN(low, off);
				high = MAX(high, off);
			}
		}
		// About as fine as the shape, and coarser rather than too large.
		for (new_fineness = CLAMP(int(std::ceil(subdivisions / p_scale - 0.01f)), 1, MAX(subdivisions, 4));; new_fineness--) {
			const float c = spacing / new_fineness;
			new_below = MAX(int(std::ceil((below * raw_cell() * p_scale + MAX(-low, 0.0f)) / c - 0.001f)), 2);
			new_above = MAX(int(std::ceil((above * raw_cell() * p_scale + MAX(high, 0.0f)) / c - 0.001f)), 2);
			if (double(cells.size.x * new_fineness + 1) * (cells.size.y * new_fineness + 1) * (new_below + new_above + 1) <= MAX_POINTS) {
				break;
			}
			if (new_fineness == 1) {
				return false;
			}
		}
	}
	warped = will_warp;
	turned = v.x != 1.0f || warped;
	scale = p_scale;
	fineness = new_fineness;
	block_below = new_below;
	block_above = new_above;
	block = cells.size;
	turn_cos = v.x;
	turn_sin = v.y;
	middle = (p_middle - Vector2(origin)) * spacing;
	const Vector3i s = size();
	base_y = h[at(int(std::floor(p_middle.x + 0.001f)), int(std::floor(p_middle.y + 0.001f)))];
	// The same two triangles that the terrain draws.
	const auto height_at = [&](int vx, int vz, float fx, float fz) {
		const float a = h[at(vx, vz)], b = h[at(vx + 1, vz)], cc = h[at(vx + 1, vz + 1)], d = h[at(vx, vz + 1)];
		return (fx >= fz ? a + (b - a) * fx + (cc - b) * fz : a + (d - a) * fz + (cc - d) * fx) - base_y;
	};
	const auto on_corners = [&](const float *p_from, int vx, int vz, float fx, float fz) {
		const float a = p_from[corner(vx, vz)], b = p_from[corner(vx + 1, vz)], cc = p_from[corner(vx + 1, vz + 1)], d = p_from[corner(vx, vz + 1)];
		return fx >= fz ? a + (b - a) * fx + (cc - b) * fz : a + (d - a) * fz + (cc - d) * fx;
	};
	const auto lift_at = [&](int vx, int vz, float fx, float fz) {
		return p_lift + (has_ground ? on_corners(p_ground.ptr(), vx, vz, fx, fz) - base_y - height_at(vx, vz, fx, fz) : 0.0f);
	};
	// Room for a player beside the road, before the shape begins.
	const float room = 0.25f * spacing;
	const auto read_gap = [&](float p_x, float p_z, Column &r_column) {
		r_column.gap = 1e6f;
		r_column.falloff = r_column.cover = 0.0f;
		if (!has_gap) {
			return;
		}
		const Vector2i most = cells.size * LandscapeOps::GAP_PARTS;
		const float gx = p_x * LandscapeOps::GAP_PARTS, gz = p_z * LandscapeOps::GAP_PARTS;
		const int x0 = CLAMP(int(gx + 0.001f), 0, most.x - 1), z0 = CLAMP(int(gz + 0.001f), 0, most.y - 1);
		const float tx = gx - x0, tz = gz - z0;
		float outside = 0.0f;
		for (int i = 0; i < 4; i++) {
			const float *from = p_gap.ptr() + (int64_t(z0 + (i >> 1)) * (most.x + 1) + x0 + (i & 1)) * 2;
			const float share = ((i & 1) ? tx : 1.0f - tx) * ((i >> 1) ? tz : 1.0f - tz);
			outside += from[0] * share;
			r_column.falloff += from[1] * share;
		}
		r_column.gap = outside - room;
		r_column.cover = outside <= 0.001f ? 1.0f : (r_column.falloff > 0.0f ? smooth_step(1.0f - outside / r_column.falloff) : 0.0f);
	};
	const int parts = turned ? fineness : subdivisions;
	columns.resize(size_t(s.x + 1) * (s.z + 1));
	own_weights.assign(warped && has_weights ? columns.size() * LAYERS : 0, 0.0f);
	const float point_spacing = p_data->get_vertex_spacing();
	run_parallel(s.z + 1, columns.size() > 8000, [&](int z) {
		for (int x = 0; x <= s.x; x++) {
			Column &c = columns[size_t(z) * (s.x + 1) + x];
			const int cx = MIN(x / parts, cells.size.x - 1), cz = MIN(z / parts, cells.size.y - 1);
			const float fx = float(x) / parts - cx, fz = float(z) / parts - cz;
			const int vx = origin.x + cx, vz = origin.y + cz;
			c.height = height_at(vx, vz, fx, fz);
			c.lift = lift_at(vx, vz, fx, fz);
			read_gap(cx + fx, cz + fz, c);
			const Vector2 place_in_shape = turned ? to_shape(x * cell(), z * cell()) : Vector2(x, z);
			c.at_x = place_in_shape.x;
			c.at_z = place_in_shape.y;
			c.slope_x = c.slope_z = 0.0f;
			for (int l = 0; l < LAYERS; l++) {
				c.weights[l] = 0.0f;
			}
			for (int i = 0; i < 4; i++) {
				const int ox = vx + (i & 1), oz = vz + (i >> 1);
				const float share = ((i & 1) ? fx : 1.0f - fx) * ((i >> 1) ? fz : 1.0f - fz);
				c.slope_x += share * (h[at(ox + 1, oz)] - h[at(ox - 1, oz)]) / (2.0f * point_spacing);
				c.slope_z += share * (h[at(ox, oz + 1)] - h[at(ox, oz - 1)]) / (2.0f * point_spacing);
				for (int l = 0; l < LAYERS; l++) {
					c.weights[l] += share * w[at(ox, oz) * LAYERS + l] / 255.0f;
				}
				for (int l = 0; l < LAYERS && !own_weights.empty(); l++) {
					own_weights[(size_t(z) * (s.x + 1) + x) * LAYERS + l] += share * p_weights[corner(ox, oz) * LAYERS + l] / 255.0f;
				}
			}
		}
	});
	shape_heights.clear();
	shape_lifts.clear();
	if (turned) {
		const Vector3i own = shape_size();
		shape_heights.resize(size_t(own.x + 1) * (own.z + 1));
		shape_lifts.resize(shape_heights.size());
		for (int z = 0; z <= own.z; z++) {
			for (int x = 0; x <= own.x; x++) {
				const Vector2 p = from_shape(x, z) / spacing;
				const float px = std::floor(p.x), pz = std::floor(p.y);
				const size_t i = size_t(z) * (own.x + 1) + x;
				shape_lifts[i] = lift_at(origin.x + int(px), origin.y + int(pz), p.x - px, p.y - pz);
				shape_heights[i] = height_at(origin.x + int(px), origin.y + int(pz), p.x - px, p.y - pz) + shape_lifts[i];
			}
		}
	}
	update_masks();
	emit_changed();
	return true;
}

void LandscapeMeshData::update_masks() {
	const Vector3i s = size(), own = shape_size();
	for (int z = 0; z <= s.z && !columns.empty(); z++) {
		for (int x = 0; x <= s.x; x++) {
			Column &c = columns[size_t(z) * (s.x + 1) + x];
			const float border = MIN(MIN(c.at_x, own.x - c.at_x), MIN(c.at_z, own.z - c.at_z));
			const bool on_edge = x == 0 || z == 0 || x == s.x || z == s.z;
			c.mask = on_edge || border <= 0.001f ? 0.0f : smooth_step(border * (turned ? shape_cell() : cell()) / MAX(seam, 0.01f));
		}
	}
}

void LandscapeMeshData::touch() {
	// Without columns it is only being loaded.
	modified = modified || !columns.empty();
	emit_changed();
}

AABB LandscapeMeshData::get_bounds() const {
	if (columns.empty()) {
		return AABB();
	}
	float low = columns[0].height, high = low;
	for (const Column &c : columns) {
		low = MIN(low, c.height);
		high = MAX(high, c.height);
	}
	low -= ground_level() * cell();
	high += (size().y - ground_level()) * cell();
	return AABB(Vector3(0, low, 0), Vector3(size().x * cell(), high - low, size().z * cell()));
}

// The surface in a few layers of the grid. Neighbouring parts have the same vertices
// where they meet, each its own copy.
struct LandscapeMeshData::Part {
	std::vector<Vector3> vertices, normals;
	std::vector<Vector2> wraps; // How far a vertex is from being plain terrain.
	std::vector<uint8_t> low, high;
	std::vector<int32_t> indices;

	void push_weights(const float *p_weights) {
		for (int l = 0; l < LAYERS; l++) {
			(l < 4 ? low : high).push_back(uint8_t(CLAMP(p_weights[l], 0.0f, 1.0f) * 255.0f + 0.5f));
		}
	}
};

// The paint moves with the shape. Under a road there is only the terrain's.
void LandscapeMeshData::warped_weights(int x, int y, int z, float *r_weights) const {
	const Column &c = column(x, z);
	const float ground = (ground_level() - y) * cell();
	const Mix m = mix(c);
	const float own_level = below + (-ground - c.lift) / shape_cell();
	float level = own_level;
	// The parts that warp() adds look like the shape where they start.
	if (c.lift > 0.0f && level < below + 1 && difference(m, below + 1) > 0.0f) {
		level = below + 1;
	} else if (c.lift < 0.0f && level > below - 1 && difference(m, below - 1) < 0.0f) {
		level = below - 1;
	}
	level = CLAMP(level, 0.0f, float(below + above));
	const int y0 = MIN(int(level), below + above - 1);
	const float t = level - y0;
	// Plain ground beside a raised or lowered shape has the paint of the ground, not
	// what is stored in the air or the earth at that height.
	const float plain = std::fabs(c.lift) > 1e-4f ? 1.0f - MIN(std::fabs(shift(difference(m, own_level), c.lift, 2.0f * cell())) / cell(), 1.0f) : 0.0f;
	const float shown = c.mask * (1.0f - c.cover * CLAMP((road_depth() - ground) / cell() + 1.0f, 0.0f, 1.0f));
	const uint8_t *painted = paint.ptr();
	float rest = 1.0f;
	for (int l = 0; l < LAYERS; l++) {
		for (int i = 0; i < m.count; i++) {
			const uint8_t *from = painted + (m.first[i] + y0) * LAYERS + l;
			const float ground_paint = painted[(m.first[i] + below) * LAYERS + l], shape_paint = from[0] * (1.0f - t) + from[LAYERS] * t;
			r_weights[l] += (shape_paint + (ground_paint - shape_paint) * plain) * m.share[i] * shown / 255.0f;
		}
		rest -= r_weights[l];
	}
	// A shape that stands over a road hides the paint of the road too.
	const float off = own_weights.empty() ? 0.0f : MIN(std::fabs(difference(m, own_level)) / cell(), 1.0f) * shown;
	const float *own = own_weights.empty() ? c.weights : &own_weights[(size_t(z) * (size().x + 1) + x) * LAYERS];
	for (int l = 0; l < LAYERS; l++) {
		r_weights[l] += (c.weights[l] + (own[l] - c.weights[l]) * off) * MAX(rest, 0.0f);
	}
}

void LandscapeMeshData::build_part(const float *p_field, int p_from, int p_to, Part &r_part) const {
	const CubeTable &table = cube_table();
	const Vector3i s = size();
	const int64_t layer = int64_t(s.x + 1) * (s.y + 1);
	// Vertex on the edge that leaves a grid point along each axis, for the near and the
	// far side of the layer that is being built.
	std::vector<int32_t> cache[2];
	cache[0].assign(size_t(layer) * 3, -1);
	cache[1].assign(size_t(layer) * 3, -1);
	const uint8_t *painted = paint.ptr();
	const auto weights_at = [&](int x, int y, int z, float *r_weights) {
		const Column &c = column(x, z);
		float rest = 1.0f;
		std::fill(r_weights, r_weights + LAYERS, 0.0f);
		if (warped) {
			warped_weights(x, y, z, r_weights);
			return;
		}
		read_shape(x, y, z, [&](int64_t i, float p_share) {
			for (int l = 0; l < LAYERS; l++) {
				r_weights[l] += painted[i * LAYERS + l] * p_share;
			}
		});
		for (int l = 0; l < LAYERS; l++) {
			r_weights[l] *= c.mask / 255.0f;
			rest -= r_weights[l];
		}
		for (int l = 0; l < LAYERS; l++) {
			r_weights[l] += c.weights[l] * MAX(rest, 0.0f);
		}
	};
	const auto vertex_on = [&](Vector3i p, int axis, int32_t &r_slot) -> int32_t {
		if (r_slot >= 0) {
			return r_slot;
		}
		const int64_t i = index(p.x, p.y, p.z);
		Vector3i q = p;
		q[axis]++;
		const int64_t j = index(q.x, q.y, q.z);
		const float a = p_field[i], b = p_field[j];
		float t = CLAMP(a / (a - b), 0.0f, 1.0f);
		// The border has exactly the vertices of the terrain. Any in between would
		// leave the seam when the retro look snaps vertices to its grid.
		const auto on_border = [&](int k) {
			return (p[k] == 0 && (axis != k || t == 0.0f)) || p[k] == s[k] || (axis == k && q[k] == s[k] && t == 1.0f);
		};
		const bool on_x = on_border(0), on_z = on_border(2);
		if (on_x || on_z) {
			// The surface crosses the border at one height only, that of the terrain.
			p = t < 0.5f ? p : q;
			p.y = ground_level();
			(on_x ? p.z : p.x) -= (on_x ? p.z : p.x) % (turned ? fineness : subdivisions);
			q = p;
			t = 0.0f;
		}
		r_part.vertices.push_back(point(p.x, p.y, p.z).lerp(point(q.x, q.y, q.z), t));
		r_part.normals.push_back(field_normal(p_field, p.x, p.y, p.z).lerp(field_normal(p_field, q.x, q.y, q.z), t).normalized());
		float wa[LAYERS], wb[LAYERS];
		weights_at(p.x, p.y, p.z, wa);
		weights_at(q.x, q.y, q.z, wb);
		for (int l = 0; l < LAYERS; l++) {
			wa[l] += (wb[l] - wa[l]) * t;
		}
		r_part.push_weights(wa);
		// And how far it is from the ground, for split_arrays().
		const float over = (p.y + (q.y - p.y) * t - ground_level()) * cell();
		r_part.wraps.push_back(Vector2(column(p.x, p.z).mask + (column(q.x, q.z).mask - column(p.x, p.z).mask) * t, over));
		r_slot = int32_t(r_part.vertices.size()) - 1;
		return r_slot;
	};
	for (int z = p_from; z < p_to; z++) {
		if (z > p_from) {
			std::swap(cache[0], cache[1]);
			std::fill(cache[1].begin(), cache[1].end(), -1);
		}
		for (int x = 0; x < s.x; x++) {
			const float *f00 = p_field + index(x, 0, z), *f10 = f00 + s.y + 1, *f01 = f00 + layer, *f11 = f01 + s.y + 1;
			// The four corners of a cube at one height; two of these make its mask.
			const auto level = [&](int y) {
				return int(f00[y] > 0.0f) | int(f10[y] > 0.0f) << 1 | int(f01[y] > 0.0f) << 4 | int(f11[y] > 0.0f) << 5;
			};
			int lower = level(0);
			for (int y = 0; y < s.y; y++) {
				const int upper = level(y + 1);
				const int mask = lower | upper << 2;
				lower = upper;
				if (mask == 0 || mask == 255) {
					continue;
				}
				const std::vector<uint8_t> &triangles = table.triangles[mask];
				for (size_t t = 0; t < triangles.size(); t += 3) {
					int32_t v[3];
					for (int k = 0; k < 3; k++) {
						const int e = triangles[t + k], corner = table.edge_corners[e][0], axis = e / 4;
						const Vector3i p(x + (corner & 1), y + (corner >> 1 & 1), z + (corner >> 2));
						v[k] = vertex_on(p, axis, cache[corner >> 2][size_t(int64_t(p.x) * (s.y + 1) + p.y) * 3 + axis]);
					}
					const Vector3 a = r_part.vertices[v[0]], b = r_part.vertices[v[1]], c = r_part.vertices[v[2]];
					if (a != b && b != c && c != a) { // Thin ones stay, or there would be cracks.
						r_part.indices.push_back(v[0]);
						r_part.indices.push_back(v[1]);
						r_part.indices.push_back(v[2]);
					}
				}
			}
		}
	}
}

Array LandscapeMeshData::build_arrays() const {
	Array arrays;
	ERR_FAIL_COND_V(!is_valid() || columns.empty(), arrays);
	const Vector3i s = size();
	const int64_t points = int64_t(s.x + 1) * (s.y + 1) * (s.z + 1);
	const bool is_large = points > 40000;
	// Without being cleared first: every point is written below.
	const std::unique_ptr<float[]> field(new float[size_t(points)]);
	run_parallel(s.z + 1, is_large, [&](int z) {
		for (int x = 0; x <= s.x; x++) {
			fill_column(x, z, field.get() + index(x, 0, z));
		}
	});
	constexpr int PART_LAYERS = 8;
	const int part_count = (s.z + PART_LAYERS - 1) / PART_LAYERS;
	std::vector<Part> parts(size_t(part_count) + 1); // The last is for the skirt.
	(void)cube_table(); // Made once, before the threads need it.
	run_parallel(part_count, is_large, [&](int i) {
		build_part(field.get(), i * PART_LAYERS, MIN((i + 1) * PART_LAYERS, s.z), parts[size_t(i)]);
	});
	int64_t vertex_count = 0, surface_indices = 0;
	for (const Part &part : parts) {
		vertex_count += int64_t(part.vertices.size());
		surface_indices += int64_t(part.indices.size());
	}
	Part &border = parts.back();
	std::vector<Vector3> &vertices = border.vertices, &normals = border.normals;
	std::vector<Vector2> &wraps = border.wraps;
	std::vector<int32_t> &indices = border.indices;
	const auto push_weights = [&](const float *p_weights) { border.push_weights(p_weights); };
	// A skirt under the border covers the thin gaps where the distant terrain is coarser.
	const int stride = turned ? fineness : subdivisions;
	const auto skirt = [&](int x0, int z0, int x1, int z1) {
		const int32_t first = int32_t(vertices.size());
		for (int k = 0; k < 4; k++) {
			const int x = k & 1 ? x1 : x0, z = k & 1 ? z1 : z0;
			const Column &c = column(x, z);
			vertices.push_back(point(x, ground_level(), z) - Vector3(0, k >> 1 ? spacing : 0.0f, 0));
			normals.push_back(Vector3(-c.slope_x, 1.0f, -c.slope_z).normalized());
			push_weights(c.weights);
			wraps.push_back(Vector2());
		}
		for (int k : { 0, 1, 2, 1, 3, 2 }) {
			indices.push_back(first + k);
		}
	};
	for (int x = 0; x < s.x; x += stride) {
		skirt(x + stride, 0, x, 0);
		skirt(x, s.z, x + stride, s.z);
	}
	for (int z = 0; z < s.z; z += stride) {
		skirt(0, z, 0, z + stride);
		skirt(s.x, z + stride, s.x, z);
	}
	vertex_count += int64_t(vertices.size());
	PackedVector3Array all_vertices, all_normals;
	PackedVector2Array all_wraps;
	PackedByteArray all_low, all_high;
	PackedInt32Array all_indices;
	all_vertices.resize(vertex_count);
	all_normals.resize(vertex_count);
	all_wraps.resize(vertex_count);
	all_low.resize(vertex_count * 4);
	all_high.resize(vertex_count * 4);
	all_indices.resize(surface_indices + int64_t(indices.size()));
	int32_t *out = all_indices.ptrw();
	int64_t at = 0;
	for (const Part &part : parts) {
		std::copy(part.vertices.begin(), part.vertices.end(), all_vertices.ptrw() + at);
		std::copy(part.normals.begin(), part.normals.end(), all_normals.ptrw() + at);
		std::copy(part.wraps.begin(), part.wraps.end(), all_wraps.ptrw() + at);
		std::copy(part.low.begin(), part.low.end(), all_low.ptrw() + at * 4);
		std::copy(part.high.begin(), part.high.end(), all_high.ptrw() + at * 4);
		for (const int32_t i : part.indices) {
			*out++ = i + int32_t(at);
		}
		at += int64_t(part.vertices.size());
	}
	arrays.resize(Mesh::ARRAY_MAX);
	arrays[Mesh::ARRAY_VERTEX] = all_vertices;
	arrays[Mesh::ARRAY_NORMAL] = all_normals;
	arrays[Mesh::ARRAY_TEX_UV] = all_wraps;
	arrays[Mesh::ARRAY_CUSTOM0] = all_low;
	arrays[Mesh::ARRAY_CUSTOM1] = all_high;
	arrays[Mesh::ARRAY_INDEX] = all_indices;
	arrays.push_back(surface_indices);
	return arrays;
}

AABB LandscapeMeshData::get_box(const PackedVector3Array &p_points) {
	if (p_points.is_empty()) {
		return AABB();
	}
	const Vector3 *p = p_points.ptr();
	Vector3 low = p[0], high = p[0];
	for (int64_t i = 1; i < p_points.size(); i++) {
		low = low.min(p[i]);
		high = high.max(p[i]);
	}
	return AABB(low, high - low);
}

struct LandscapeMeshData::Grid {
	Vector2i footprint;
	int subdivisions, below, above;
	int64_t points() const { return (int64_t(footprint.x) * subdivisions + 1) * (int64_t(footprint.y) * subdivisions + 1) * (below + above + 1); }
};

// As fine as now where the point limit allows it, and never smaller than now.
LandscapeMeshData::Grid LandscapeMeshData::resampled_grid(float p_spacing) const {
	const auto cover = [](float p_length, float p_step) { return MAX(int(std::ceil(p_length / p_step - 0.001f)), 2); };
	Grid g;
	g.footprint = Vector2i(cover(footprint.x * spacing, p_spacing), cover(footprint.y * spacing, p_spacing));
	for (g.subdivisions = MAX(int(std::round(p_spacing / raw_cell())), 1);; g.subdivisions--) {
		const float c = p_spacing / g.subdivisions;
		g.below = cover(below * raw_cell(), c);
		g.above = cover(above * raw_cell(), c);
		if (g.subdivisions == 1 || g.points() <= MAX_POINTS) {
			return g;
		}
	}
}

bool LandscapeMeshData::can_resample(float p_spacing) const {
	return is_valid() && p_spacing > 0.0f && resampled_grid(p_spacing).points() <= MAX_POINTS;
}

bool LandscapeMeshData::resample(float p_spacing) {
	if (!can_resample(p_spacing)) {
		return false;
	}
	const Grid g = resampled_grid(p_spacing);
	const Vector3i from = shape_size(), to(g.footprint.x * g.subdivisions, g.below + g.above, g.footprint.y * g.subdivisions);
	const float old_cell = raw_cell(), new_cell = p_spacing / g.subdivisions, ratio = new_cell / old_cell;
	PackedFloat32Array new_values;
	PackedByteArray new_paint;
	new_values.resize(g.points());
	new_paint.resize(g.points() * LAYERS);
	new_paint.fill(0);
	const float *v = values.ptr();
	const uint8_t *w = paint.ptr();
	float *out_v = new_values.ptrw();
	uint8_t *out_w = new_paint.ptrw();
	run_parallel(to.z + 1, true, [&](int z) {
		for (int x = 0; x <= to.x; x++) {
			const float gx = (x - to.x * 0.5f) * ratio + from.x * 0.5f, gz = (z - to.z * 0.5f) * ratio + from.z * 0.5f;
			const bool inside = gx > -0.001f && gz > -0.001f && gx < from.x + 0.001f && gz < from.z + 0.001f;
			const float cx = CLAMP(gx, 0.0f, float(from.x)), cz = CLAMP(gz, 0.0f, float(from.z));
			const int x0 = MIN(int(cx), from.x - 1), z0 = MIN(int(cz), from.z - 1);
			for (int y = 0; y <= to.y; y++) {
				const int64_t i = (int64_t(z) * (to.x + 1) + x) * (to.y + 1) + y;
				out_v[i] = (g.below - y) * new_cell;
				if (!inside) {
					continue; // Plain ground around the shape.
				}
				const float gy = CLAMP((y - g.below) * ratio + below, 0.0f, float(from.y));
				const int y0 = MIN(int(gy), from.y - 1);
				float layers[LAYERS] = {};
				for (int k = 0; k < 8; k++) {
					const float share = ((k & 1) ? cx - x0 : 1.0f - (cx - x0)) * ((k >> 1 & 1) ? gy - y0 : 1.0f - (gy - y0)) * ((k >> 2) ? cz - z0 : 1.0f - (cz - z0));
					if (share <= 0.0f) {
						continue;
					}
					const int oy = y0 + (k >> 1 & 1);
					const int64_t j = shape_index(x0 + (k & 1), oy, z0 + (k >> 2));
					out_v[i] += (v[j] - (below - oy) * old_cell) * share; // What it differs from plain ground.
					for (int l = 0; l < LAYERS; l++) {
						layers[l] += w[j * LAYERS + l] * share;
					}
				}
				for (int l = 0; l < LAYERS; l++) {
					out_w[i * LAYERS + l] = uint8_t(MIN(layers[l], 255.0f)); // Rounded down: together at most 255.
				}
			}
		}
	});
	Dictionary state;
	state["footprint"] = g.footprint;
	state["spacing"] = p_spacing;
	state["subdivisions"] = g.subdivisions;
	state["below"] = g.below;
	state["above"] = g.above;
	state["values"] = new_values;
	state["paint"] = new_paint;
	set_state(state);
	return true;
}

Dictionary LandscapeMeshData::get_state() const {
	Dictionary state;
	state["footprint"] = footprint;
	state["spacing"] = spacing;
	state["subdivisions"] = subdivisions;
	state["below"] = below;
	state["above"] = above;
	state["values"] = values;
	state["paint"] = paint;
	return state;
}

void LandscapeMeshData::set_state(const Dictionary &p_state) {
	footprint = p_state["footprint"];
	spacing = p_state["spacing"];
	subdivisions = p_state["subdivisions"];
	below = p_state["below"];
	above = p_state["above"];
	values = p_state["values"];
	paint = p_state["paint"];
	columns.clear(); // Has to be placed on the terrain again.
	turned = warped = false;
	scale = 1.0f;
	modified = true;
	emit_changed();
}

Dictionary LandscapeMeshData::get_changes(const PackedFloat32Array &p_values, const PackedByteArray &p_paint) const {
	Dictionary out;
	ERR_FAIL_COND_V(p_values.size() != values.size() || p_paint.size() != paint.size(), out);
	const Vector3i s = shape_size();
	const bool same_values = p_values.ptr() == values.ptr(), same_paint = p_paint.ptr() == paint.ptr();
	Vector3i low = s, high(-1, -1, -1);
	for (int z = 0; z <= s.z; z++) {
		for (int x = 0; x <= s.x; x++) {
			const int64_t i = shape_index(x, 0, z);
			const auto differs = [&](int64_t p_at, int64_t p_count) {
				return (!same_values && memcmp(values.ptr() + p_at, p_values.ptr() + p_at, size_t(p_count) * sizeof(float)) != 0) ||
						(!same_paint && memcmp(paint.ptr() + p_at * LAYERS, p_paint.ptr() + p_at * LAYERS, size_t(p_count) * LAYERS) != 0);
			};
			if (!differs(i, s.y + 1)) {
				continue;
			}
			for (int y = 0; y <= s.y; y++) {
				if (differs(i + y, 1)) {
					low = low.min(Vector3i(x, y, z));
					high = high.max(Vector3i(x, y, z));
				}
			}
		}
	}
	if (high.x < 0) {
		return out;
	}
	const Vector3i box = high - low + Vector3i(1, 1, 1);
	out["from"] = low;
	out["size"] = box;
	const auto cut_values = [&](const PackedFloat32Array &p_from) {
		PackedFloat32Array part;
		part.resize(int64_t(box.x) * box.y * box.z);
		float *to = part.ptrw();
		for (int z = 0; z < box.z; z++) {
			for (int x = 0; x < box.x; x++, to += box.y) {
				memcpy(to, p_from.ptr() + shape_index(low.x + x, low.y, low.z + z), size_t(box.y) * sizeof(float));
			}
		}
		return part;
	};
	const auto cut_paint = [&](const PackedByteArray &p_from) {
		PackedByteArray part;
		part.resize(int64_t(box.x) * box.y * box.z * LAYERS);
		uint8_t *to = part.ptrw();
		for (int z = 0; z < box.z; z++) {
			for (int x = 0; x < box.x; x++, to += box.y * LAYERS) {
				memcpy(to, p_from.ptr() + shape_index(low.x + x, low.y, low.z + z) * LAYERS, size_t(box.y) * LAYERS);
			}
		}
		return part;
	};
	if (!same_values) {
		out["values_before"] = cut_values(p_values);
		out["values_after"] = cut_values(values);
	}
	if (!same_paint) {
		out["paint_before"] = cut_paint(p_paint);
		out["paint_after"] = cut_paint(paint);
	}
	return out;
}

void LandscapeMeshData::apply_changes(const Dictionary &p_changes, bool p_after) {
	const Vector3i low = p_changes.get("from", Vector3i()), box = p_changes.get("size", Vector3i()), s = shape_size();
	ERR_FAIL_COND(!is_valid() || box.x < 1 || box.y < 1 || box.z < 1 || low.min(Vector3i()) != Vector3i() || low.x + box.x > s.x + 1 || low.y + box.y > s.y + 1 || low.z + box.z > s.z + 1);
	const int64_t count = int64_t(box.x) * box.y * box.z;
	const PackedFloat32Array new_values = p_changes.get(p_after ? "values_after" : "values_before", PackedFloat32Array());
	const PackedByteArray new_paint = p_changes.get(p_after ? "paint_after" : "paint_before", PackedByteArray());
	float *v = new_values.size() == count ? values.ptrw() : nullptr;
	uint8_t *w = new_paint.size() == count * LAYERS ? paint.ptrw() : nullptr;
	int64_t at = 0;
	for (int z = 0; z < box.z; z++) {
		for (int x = 0; x < box.x; x++, at += box.y) {
			const int64_t i = shape_index(low.x + x, low.y, low.z + z);
			if (v != nullptr) {
				memcpy(v + i, new_values.ptr() + at, size_t(box.y) * sizeof(float));
			}
			if (w != nullptr) {
				memcpy(w + i * LAYERS, new_paint.ptr() + at * LAYERS, size_t(box.y) * LAYERS);
			}
		}
	}
	touch();
}

Array LandscapeMeshData::split_arrays(const Array &p_arrays) {
	Array out;
	ERR_FAIL_COND_V(p_arrays.size() < Mesh::ARRAY_MAX, out);
	const PackedVector3Array vertices = p_arrays[Mesh::ARRAY_VERTEX];
	const PackedVector2Array wraps = p_arrays[Mesh::ARRAY_TEX_UV];
	const PackedInt32Array indices = p_arrays[Mesh::ARRAY_INDEX];
	constexpr float PLAIN = 0.05f; // Metres from the ground.
	PackedInt32Array kinds[2];
	for (PackedInt32Array &kind : kinds) {
		kind.resize(indices.size());
	}
	int64_t counts[2] = {};
	const int32_t *from = indices.ptr();
	const Vector2 *wrap = wraps.ptr();
	int32_t *to[2] = { kinds[0].ptrw(), kinds[1].ptrw() };
	for (int64_t i = 0; i + 2 < indices.size(); i += 3) {
		bool is_shaped = false;
		for (int k = 0; k < 3; k++) {
			is_shaped = is_shaped || std::fabs(wrap[from[i + k]].y) > PLAIN;
		}
		for (int k = 0; k < 3; k++) {
			to[is_shaped][counts[is_shaped]++] = from[i + k];
		}
	}
	for (int k = 0; k < 2; k++) {
		kinds[k].resize(counts[k]);
		Array part = p_arrays.duplicate();
		part.resize(Mesh::ARRAY_MAX);
		part[Mesh::ARRAY_INDEX] = kinds[k];
		if (k == 1) {
			PackedVector2Array uv;
			uv.resize(vertices.size());
			for (int64_t i = 0; i < vertices.size(); i++) {
				uv.set(i, Vector2(vertices[i].x, vertices[i].z));
			}
			part[Mesh::ARRAY_TEX_UV] = uv;
			part[Mesh::ARRAY_CUSTOM0] = Variant();
			part[Mesh::ARRAY_CUSTOM1] = Variant();
		}
		out.push_back(counts[k] > 0 ? part : Array());
	}
	return out;
}

void LandscapeMeshData::cover_with(int p_layer) {
	ERR_FAIL_COND(!is_valid() || p_layer >= LAYERS);
	const Vector3i s = shape_size();
	const float *v = values.ptr();
	const float least = raw_cell() * 0.02f;
	// One point around the shape too, because the surface lies between two points. In a
	// ring around that, where new shapes fade their paint out, the ground is cleaned.
	constexpr int RINGS = 3;
	std::vector<uint8_t> ring(size_t(values.size()), 255);
	std::vector<Vector3i> reached;
	for (int z = 0; z <= s.z; z++) {
		for (int x = 0; x <= s.x; x++) {
			for (int y = 0; y <= s.y; y++) {
				const int64_t i = shape_index(x, y, z);
				// Only what the shape has filled or dug out: air near it can be over the
				// ground beside it.
				const float change = v[i] - (below - y) * raw_cell();
				if (v[i] > 0.0f ? change > least : change < -least) {
					ring[size_t(i)] = 0;
					reached.push_back(Vector3i(x, y, z));
				}
			}
		}
	}
	for (int r = 1; r <= RINGS; r++) {
		std::vector<Vector3i> next;
		for (const Vector3i &p : reached) {
			for (int k = 0; k < 27; k++) {
				const Vector3i q = p + Vector3i(k % 3 - 1, k / 3 % 3 - 1, k / 9 - 1);
				if (q.min(Vector3i()) != Vector3i() || q.max(s) != s) {
					continue;
				}
				uint8_t &here = ring[size_t(shape_index(q.x, q.y, q.z))];
				if (here == 255) {
					here = uint8_t(r);
					next.push_back(q);
				}
			}
		}
		reached.swap(next);
	}
	uint8_t *w = paint.ptrw();
	for (size_t i = 0; i < ring.size(); i++) {
		for (int l = 0; l < LAYERS && ring[i] != 255; l++) {
			w[i * LAYERS + l] = ring[i] <= 1 && l == p_layer ? 255 : 0;
		}
	}
	touch();
}

// Triangles for the collision, without the skirt.
PackedVector3Array LandscapeMeshData::get_faces(const Array &p_arrays) {
	PackedVector3Array faces;
	ERR_FAIL_COND_V(p_arrays.size() != Mesh::ARRAY_MAX + 1, faces);
	const PackedVector3Array vertices = p_arrays[Mesh::ARRAY_VERTEX];
	const PackedInt32Array indices = p_arrays[Mesh::ARRAY_INDEX];
	const int64_t count = p_arrays[Mesh::ARRAY_MAX];
	faces.resize(count);
	const Vector3 *from = vertices.ptr();
	const int32_t *order = indices.ptr();
	Vector3 *to = faces.ptrw();
	for (int64_t i = 0; i < count; i++) {
		to[i] = from[order[i]];
	}
	return faces;
}

// Solidity at any position; far outside it counts as air.
float LandscapeMeshData::sample(const Vector3 &p_local) const {
	const Vector3i s = size();
	const float c = cell();
	const float gx = p_local.x / c, gz = p_local.z / c;
	if (gx < 0.0f || gz < 0.0f || gx > s.x || gz > s.z) {
		return -1.0f;
	}
	const int x = MIN(int(gx), s.x - 1), z = MIN(int(gz), s.z - 1);
	const float fx = gx - x, fz = gz - z;
	float height = 0.0f;
	float share[4];
	for (int i = 0; i < 4; i++) {
		share[i] = ((i & 1) ? fx : 1.0f - fx) * ((i >> 1) ? fz : 1.0f - fz);
		height += share[i] * column(x + (i & 1), z + (i >> 1)).height;
	}
	const float gy = (p_local.y - height) / c + ground_level();
	if (gy < 0.0f || gy > s.y) {
		return gy < 0.0f ? 1.0f : -1.0f;
	}
	const int y = MIN(int(gy), s.y - 1);
	const float fy = gy - y;
	float r = 0.0f;
	for (int i = 0; i < 4; i++) {
		const int ox = x + (i & 1), oz = z + (i >> 1);
		r += share[i] * (solid(ox, y, oz) * (1.0f - fy) + solid(ox, y + 1, oz) * fy);
	}
	return r;
}

Dictionary LandscapeMeshData::raycast(const Vector3 &p_from, const Vector3 &p_direction, float p_max_distance) const {
	Dictionary result;
	result["hit"] = false;
	if (!is_valid() || columns.empty() || p_direction.is_zero_approx()) {
		return result;
	}
	const Vector3 direction = p_direction.normalized();
	const AABB box = get_bounds();
	float near = 0.0f, far = p_max_distance;
	for (int a = 0; a < 3; a++) {
		if (std::fabs(direction[a]) < 1e-6f) {
			if (p_from[a] < box.position[a] || p_from[a] > box.position[a] + box.size[a]) {
				return result;
			}
			continue;
		}
		float t0 = (box.position[a] - p_from[a]) / direction[a], t1 = (box.position[a] + box.size[a] - p_from[a]) / direction[a];
		if (t0 > t1) {
			std::swap(t0, t1);
		}
		near = MAX(near, t0);
		far = MIN(far, t1);
	}
	const float step = cell() * 0.5f;
	bool open = false; // Only from air into ground: the camera may be inside rock.
	for (float t = near + 0.001f; t <= far; t += step) {
		if (sample(p_from + direction * t) <= 0.0f) {
			open = true;
			continue;
		}
		if (!open && near > 0.0f) {
			return result; // Enters through the side, below the terrain.
		}
		if (!open) {
			continue;
		}
		float a = t - step, b = t;
		for (int i = 0; i < 12; i++) {
			const float m = (a + b) * 0.5f;
			(sample(p_from + direction * m) > 0.0f ? b : a) = m;
		}
		const Vector3 hit = p_from + direction * a;
		const float e = cell() * 0.5f;
		Vector3 n;
		for (int k = 0; k < 3; k++) {
			Vector3 o;
			o[k] = e;
			n[k] = sample(hit - o) - sample(hit + o);
		}
		result["hit"] = true;
		result["position"] = hit;
		result["normal"] = n.is_zero_approx() ? Vector3(0, 1, 0) : n.normalized();
		result["distance"] = a;
		return result;
	}
	return result;
}

template <typename F>
bool LandscapeMeshData::each_point(const AABB &p_box, F p_edit) {
	ERR_FAIL_COND_V(!is_valid() || columns.empty(), false);
	const Vector3i s = shape_size();
	const float c = turned ? shape_cell() : cell();
	const Vector3 end = p_box.position + p_box.size;
	Rect2 area(p_box.position.x / c, p_box.position.z / c, p_box.size.x / c, p_box.size.z / c);
	if (turned) {
		area = Rect2(to_shape(p_box.position.x, p_box.position.z), Vector2());
		area.expand_to(to_shape(end.x, p_box.position.z));
		area.expand_to(to_shape(p_box.position.x, end.z));
		area.expand_to(to_shape(end.x, end.z));
	}
	const int x0 = MAX(int(std::ceil(area.position.x)), 0), x1 = MIN(int(std::floor(area.position.x + area.size.x)), s.x);
	const int z0 = MAX(int(std::ceil(area.position.y)), 0), z1 = MIN(int(std::floor(area.position.y + area.size.y)), s.z);
	bool any = false;
	for (int z = z0; z <= z1; z++) {
		for (int x = x0; x <= x1; x++) {
			const float height = shape_height(x, z);
			const Vector2 place = turned ? from_shape(x, z) : Vector2(x * c, z * c);
			const int y0 = MAX(int(std::ceil((p_box.position.y - height) / c)) + below, 0);
			const int y1 = MIN(int(std::floor((end.y - height) / c)) + below, s.y);
			for (int y = y0; y <= y1; y++) {
				p_edit(shape_index(x, y, z), Vector3(place.x, height + (y - below) * c, place.y), Vector3i(x, y, z));
				any = true;
			}
		}
	}
	if (any) {
		touch();
	}
	return any;
}

static AABB ball(const Vector3 &p_center, float p_radius) {
	return AABB(p_center - Vector3(p_radius, p_radius, p_radius), Vector3(p_radius, p_radius, p_radius) * 2.0f);
}

bool LandscapeMeshData::sculpt(const Vector3 &p_center, float p_radius, float p_falloff, float p_amount) {
	if (p_amount == 0.0f) {
		return false;
	}
	return each_point(ball(p_center, p_radius), [&](int64_t i, const Vector3 &p, const Vector3i &g) {
		const float add = p_amount * brush_weight(p.distance_to(p_center), p_radius, p_falloff);
		edit(i, g, [&](float v) { return v + add; });
	});
}

bool LandscapeMeshData::smooth(const Vector3 &p_center, float p_radius, float p_falloff, float p_amount) {
	if (p_amount == 0.0f) {
		return false;
	}
	if (warped) {
		// First all results, because each depends on its neighbours.
		struct Result {
			int64_t index;
			Vector3i grid;
			float average, share;
		};
		std::vector<Result> results;
		const float c = cell();
		(void)each_point(ball(p_center, p_radius), [&](int64_t i, const Vector3 &p, const Vector3i &g) {
			const float share = p_amount * brush_weight(p.distance_to(p_center), p_radius, p_falloff);
			if (share <= 0.0f) {
				return;
			}
			float sum = 0.0f;
			for (int k = 0; k < 27; k++) {
				sum += sample(p + Vector3(k % 3 - 1, k / 3 % 3 - 1, k / 9 - 1) * c);
			}
			results.push_back({ i, g, sum / 27.0f, MIN(share, 1.0f) });
		});
		for (const Result &r : results) {
			edit(r.index, r.grid, [&](float v) { return v + (r.average - v) * r.share; });
		}
		return !results.empty();
	}
	const PackedFloat32Array before = values;
	const float *from = before.ptr();
	float *v = values.ptrw();
	const Vector3i s = shape_size();
	return each_point(ball(p_center, p_radius), [&](int64_t i, const Vector3 &p, const Vector3i &g) {
		const float share = p_amount * brush_weight(p.distance_to(p_center), p_radius, p_falloff);
		if (share <= 0.0f) {
			return;
		}
		// Neighbours at the same height, not at the same grid level.
		const float own = shape_height(g.x, g.z);
		float sum = 0.0f, count = 0.0f;
		for (int dz = -1; dz <= 1; dz++) {
			for (int dx = -1; dx <= 1; dx++) {
				const int x = CLAMP(g.x + dx, 0, s.x), z = CLAMP(g.z + dz, 0, s.z);
				const float shift = (own - shape_height(x, z)) / cell();
				for (int dy = -1; dy <= 1; dy++) {
					const float y = CLAMP(g.y + dy + shift, 0.0f, float(s.y));
					const int y0 = MIN(int(y), s.y - 1);
					const float a = from[shape_index(x, y0, z)], b = from[shape_index(x, y0 + 1, z)];
					sum += a + (b - a) * (y - y0);
					count += 1.0f;
				}
			}
		}
		v[i] += (sum / count - v[i]) * MIN(share, 1.0f);
	});
}

bool LandscapeMeshData::flatten(const Vector3 &p_center, const Vector3 &p_normal, const Vector3 &p_on_plane, float p_radius, float p_falloff, float p_amount) {
	if (p_amount == 0.0f) {
		return false;
	}
	const Vector3 n = p_normal.normalized();
	return each_point(ball(p_center, p_radius), [&](int64_t i, const Vector3 &p, const Vector3i &g) {
		const float share = p_amount * brush_weight(p.distance_to(p_center), p_radius, p_falloff);
		edit(i, g, [&](float v) { return v + (n.dot(p_on_plane - p) - v) * MIN(share, 1.0f); });
	});
}

bool LandscapeMeshData::roughen(const Vector3 &p_center, float p_radius, float p_falloff, float p_amount, float p_bump_size, int p_seed) {
	if (p_amount == 0.0f) {
		return false;
	}
	const float size = MAX(p_bump_size, cell());
	return each_point(ball(p_center, p_radius), [&](int64_t i, const Vector3 &p, const Vector3i &g) {
		const float add = p_amount * brush_weight(p.distance_to(p_center), p_radius, p_falloff) * noise(p / size, p_seed);
		edit(i, g, [&](float v) { return v + add; });
	});
}

// Scales the other layers down so that together they never exceed 255.
void LandscapeMeshData::add_paint(uint8_t *r_weights, int p_layer, float p_amount) const {
	const float keep = 1.0f - CLAMP(p_amount, 0.0f, 1.0f);
	for (int l = 0; l < LAYERS; l++) {
		const float v = r_weights[l] * keep + (l == p_layer ? 255.0f * (1.0f - keep) : 0.0f);
		// Round towards the goal, or weak strokes would never finish.
		r_weights[l] = uint8_t(l == p_layer ? std::ceil(v - 0.001f) : std::floor(v));
	}
}

bool LandscapeMeshData::paint_layer(const Vector3 &p_center, float p_radius, float p_falloff, float p_amount, int p_layer) {
	if (p_amount == 0.0f) {
		return false;
	}
	ERR_FAIL_COND_V(p_layer >= LAYERS, false);
	uint8_t *w = paint.ptrw();
	return each_point(ball(p_center, p_radius), [&](int64_t i, const Vector3 &p, const Vector3i &) {
		const float share = p_amount * brush_weight(p.distance_to(p_center), p_radius, p_falloff);
		if (share > 0.0f) {
			add_paint(w + i * LAYERS, p_layer, share);
		}
	});
}

bool LandscapeMeshData::add_shape(int p_shape, const Transform3D &p_transform, const Vector3 &p_size, bool p_dig, float p_blend, float p_roughness, int p_layer) {
	ERR_FAIL_COND_V(p_size.x <= 0.0f || p_size.y <= 0.0f || p_size.z <= 0.0f || p_layer >= LAYERS, false);
	const Transform3D frame = Transform3D(p_transform.basis.orthonormalized(), p_transform.origin);
	const Transform3D inverse = frame.affine_inverse();
	const Vector3 half = p_size * 0.5f;
	const float margin = SHAPE_MARGIN * cell() + p_blend + p_roughness;
	const AABB box = frame.xform(AABB(-half, p_size)).grow(margin);
	const float shortest = MIN(half.x, MIN(half.y, half.z));
	uint8_t *w = paint.ptrw();
	return each_point(box, [&](int64_t i, const Vector3 &p, const Vector3i &g) {
		const Vector3 q = inverse.xform(p);
		float inside;
		if (p_shape == SHAPE_BOX) {
			const Vector3 d = q.abs() - half;
			const Vector3 out(MAX(d.x, 0.0f), MAX(d.y, 0.0f), MAX(d.z, 0.0f));
			inside = -(out.length() + MIN(MAX(d.x, MAX(d.y, d.z)), 0.0f));
		} else {
			const float k0 = (q / half).length(), k1 = (q / (half * half)).length();
			inside = k1 < 1e-6f ? shortest : k0 * (1.0f - k0) / k1;
		}
		inside += rough_noise(p, 3.0f) * p_roughness;
		edit(i, g, [&](float v) { return p_dig ? -smooth_max(-v, inside, p_blend) : smooth_max(v, inside, p_blend); });
		if (p_layer >= 0) {
			add_paint(w + i * LAYERS, p_layer, smooth_step((inside + cell() * 2.5f) / cell()));
		}
	});
}

bool LandscapeMeshData::add_mesh(const PackedVector3Array &p_faces, bool p_dig, float p_blend, int p_layer) {
	ERR_FAIL_COND_V(!is_valid() || columns.empty() || p_layer >= LAYERS || turned, false);
	const int64_t count = p_faces.size() / 3;
	if (count == 0) {
		return false;
	}
	const Vector3 *f = p_faces.ptr();
	AABB box(f[0], Vector3());
	for (int64_t i = 0; i < count * 3; i++) {
		ERR_FAIL_COND_V(!f[i].is_finite(), false);
		box.expand_to(f[i]);
	}
	const float c = cell();
	const float band = SHAPE_MARGIN * c + p_blend;
	box = box.grow(band).intersection(get_bounds().grow(band));
	if (!box.has_volume()) {
		return false;
	}
	// The distance is found on a plain upright grid first. It shares x and z with the
	// block, whose columns only are shifted up and down by the terrain.
	const Vector3i s = size();
	int lo[3], n[3];
	for (int k = 0; k < 3; k++) {
		lo[k] = int(std::floor(box.position[k] / c));
		int hi = int(std::ceil((box.position[k] + box.size[k]) / c));
		if (k != 1) {
			lo[k] = MAX(lo[k], 0);
			hi = MIN(hi, s[k]);
		}
		n[k] = hi - lo[k] + 1;
		if (n[k] < 2) {
			return false;
		}
	}
	const auto at = [&](int x, int y, int z) { return (size_t(z) * n[0] + x) * n[1] + y; };
	std::vector<float> nearest(size_t(n[0]) * n[1] * n[2], band * band);
	// Per point, along each axis: surfaces entered minus surfaces left on the way here.
	std::vector<int16_t> winding[3];
	for (std::vector<int16_t> &w : winding) {
		w.assign(nearest.size(), 0);
	}
	// Every task has layers of its own, so none writes where another one does.
	constexpr int TASK_LAYERS = 4;
	run_parallel((n[2] + TASK_LAYERS - 1) / TASK_LAYERS, count > 500, [&](int p_task) {
		const int first = p_task * TASK_LAYERS, last = MIN(first + TASK_LAYERS, n[2]) - 1;
		for (int64_t t = 0; t < count; t++) {
			const Vector3 v[3] = { f[t * 3] / c, f[t * 3 + 1] / c, f[t * 3 + 2] / c };
			const int z0 = MAX(int(std::ceil(MIN(v[0].z, MIN(v[1].z, v[2].z)) - band / c)) - lo[2], first);
			const int z1 = MIN(int(std::floor(MAX(v[0].z, MAX(v[1].z, v[2].z)) + band / c)) - lo[2], last);
			if (z0 > z1) {
				continue;
			}
			const int x0 = MAX(int(std::ceil(MIN(v[0].x, MIN(v[1].x, v[2].x)) - band / c)) - lo[0], 0);
			const int x1 = MIN(int(std::floor(MAX(v[0].x, MAX(v[1].x, v[2].x)) + band / c)) - lo[0], n[0] - 1);
			const int y0 = MAX(int(std::ceil(MIN(v[0].y, MIN(v[1].y, v[2].y)) - band / c)) - lo[1], 0);
			const int y1 = MIN(int(std::floor(MAX(v[0].y, MAX(v[1].y, v[2].y)) + band / c)) - lo[1], n[1] - 1);
			const Vector3 plane = (v[1] - v[0]).cross(v[2] - v[0]).normalized();
			for (int z = z0; z <= z1; z++) {
				for (int x = x0; x <= x1; x++) {
					for (int y = y0; y <= y1; y++) {
						const Vector3 p(x + lo[0], y + lo[1], z + lo[2]);
						float &best = nearest[at(x, y, z)];
						const float away = plane.dot(p - v[0]) * c;
						if (away * away < best) {
							best = MIN(best, triangle_distance_squared(p, v[0], v[1], v[2]) * c * c);
						}
					}
				}
			}
		}
	});
	for (int64_t t = 0; t < count; t++) {
		const Vector3 v[3] = { f[t * 3] / c, f[t * 3 + 1] / c, f[t * 3 + 2] / c };
		// Where grid lines along each axis pass through the triangle. The lines are a
		// little off the grid, so they do not run exactly along the edges of models.
		for (int k = 0; k < 3; k++) {
			const int a = (k + 1) % 3, b = (k + 2) % 3;
			const double oa = 0.00137 - lo[a], ob = 0.00091 - lo[b];
			double u[3], w[3];
			for (int i = 0; i < 3; i++) {
				u[i] = v[i][a] + oa;
				w[i] = v[i][b] + ob;
			}
			const double area = (u[1] - u[0]) * (w[2] - w[0]) - (u[2] - u[0]) * (w[1] - w[0]);
			if (std::fabs(area) < 1e-12) {
				continue;
			}
			const int a0 = MAX(int(std::ceil(MIN(u[0], MIN(u[1], u[2])))), 0), a1 = MIN(int(std::floor(MAX(u[0], MAX(u[1], u[2])))), n[a] - 1);
			const int b0 = MAX(int(std::ceil(MIN(w[0], MIN(w[1], w[2])))), 0), b1 = MIN(int(std::floor(MAX(w[0], MAX(w[1], w[2])))), n[b] - 1);
			for (int i = a0; i <= a1; i++) {
				for (int j = b0; j <= b1; j++) {
					const double s0 = ((u[2] - u[1]) * (j - w[1]) - (w[2] - w[1]) * (i - u[1])) / area;
					const double s1 = ((u[0] - u[2]) * (j - w[2]) - (w[0] - w[2]) * (i - u[2])) / area;
					const double s2 = 1.0 - s0 - s1;
					if (s0 < 0.0 || s1 < 0.0 || s2 < 0.0) {
						continue;
					}
					const double cross = s0 * v[0][k] + s1 * v[1][k] + s2 * v[2][k] - lo[k];
					// Counted from the far end, so that upwards a model may be open below.
					const int last = MIN(int(std::floor(cross)), n[k] - 1);
					if (last < 0) {
						continue;
					}
					int g[3];
					g[k] = last;
					g[a] = i;
					g[b] = j;
					winding[k][at(g[0], g[1], g[2])] += area > 0.0 ? 1 : -1;
				}
			}
		}
	}
	// Sum up from the far end of every line.
	const size_t step[3] = { size_t(n[1]), 1, size_t(n[0]) * n[1] };
	for (int k = 0; k < 3; k++) {
		for (int z = n[2] - 1; z >= 0; z--) {
			for (int x = n[0] - 1; x >= 0; x--) {
				for (int y = n[1] - 1; y >= 0; y--) {
					const int g[3] = { x, y, z };
					if (g[k] + 1 < n[k]) {
						const size_t i = at(x, y, z);
						winding[k][i] += winding[k][i + step[k]];
					}
				}
			}
		}
	}
	bool any = false;
	std::vector<float> &inside = nearest;
	for (size_t i = 0; i < nearest.size(); i++) {
		// Two of three directions decide, which makes up for gaps in a model.
		const bool is_inside = int(winding[0][i] != 0) + int(winding[1][i] != 0) + int(winding[2][i] != 0) >= 2;
		any = any || is_inside;
		inside[i] = std::sqrt(nearest[i]) * (is_inside ? 1.0f : -1.0f);
	}
	if (!any) {
		return false;
	}
	float *out = values.ptrw();
	uint8_t *w = paint.ptrw();
	return each_point(box, [&](int64_t i, const Vector3 &p, const Vector3i &g) {
		const float y = CLAMP(p.y / c - lo[1], 0.0f, float(n[1] - 1));
		const int y0 = MIN(int(y), n[1] - 2);
		const int x = CLAMP(g.x - lo[0], 0, n[0] - 1), z = CLAMP(g.z - lo[2], 0, n[2] - 1);
		const float d = inside[at(x, y0, z)] + (inside[at(x, y0 + 1, z)] - inside[at(x, y0, z)]) * (y - y0);
		out[i] = p_dig ? -smooth_max(-out[i], d, p_blend) : smooth_max(out[i], d, p_blend);
		if (p_layer >= 0) {
			add_paint(w + i * LAYERS, p_layer, smooth_step((d + c * 2.5f) / c));
		}
	});
}

bool LandscapeMeshData::add_tube(const PackedVector3Array &p_points, float p_radius, float p_floor, bool p_dig, float p_blend, float p_roughness, int p_layer) {
	ERR_FAIL_COND_V(p_points.size() < 2 || p_radius <= 0.0f || p_layer >= LAYERS, false);
	AABB box(p_points[0], Vector3());
	for (int i = 1; i < p_points.size(); i++) {
		box.expand_to(p_points[i]);
	}
	box = box.grow(p_radius + SHAPE_MARGIN * cell() + p_blend + p_roughness);
	uint8_t *w = paint.ptrw();
	return each_point(box, [&](int64_t i, const Vector3 &p, const Vector3i &g) {
		float best = INFINITY, middle = 0.0f;
		for (int k = 0; k + 1 < p_points.size(); k++) {
			const Vector3 a = p_points[k], ab = p_points[k + 1] - a;
			const float t = CLAMP(float((p - a).dot(ab) / MAX(ab.length_squared(), 1e-6)), 0.0f, 1.0f);
			const Vector3 on = a + ab * t;
			const float d = p.distance_to(on);
			if (d < best) {
				best = d;
				middle = on.y;
			}
		}
		float inside = p_radius - best + rough_noise(p, 3.0f) * p_roughness;
		// A flat floor, p_floor metres below the middle of the tube.
		if (p_floor > 0.0f) {
			inside = MIN(inside, p.y - (middle - p_floor));
		}
		edit(i, g, [&](float v) { return p_dig ? -smooth_max(-v, inside, p_blend) : smooth_max(v, inside, p_blend); });
		if (p_layer >= 0) {
			add_paint(w + i * LAYERS, p_layer, smooth_step((inside + cell() * 2.5f) / cell()));
		}
	});
}

void LandscapeMeshData::set_seam(float p_value) {
	seam = MAX(p_value, 0.0f);
	update_masks();
	touch();
}

void LandscapeMeshData::set_values(const PackedFloat32Array &p_value) {
	values = p_value;
	touch();
}

void LandscapeMeshData::set_paint(const PackedByteArray &p_value) {
	paint = p_value;
	touch();
}

void LandscapeMeshData::_bind_methods() {
	ClassDB::bind_method(D_METHOD("create", "footprint", "spacing", "subdivisions", "depth", "height"), &LandscapeMeshData::create);
	ClassDB::bind_method(D_METHOD("is_valid"), &LandscapeMeshData::is_valid);
	ClassDB::bind_method(D_METHOD("fit", "terrain", "origin"), &LandscapeMeshData::fit);
	ClassDB::bind_method(D_METHOD("place", "terrain", "middle", "turn", "lift", "scale", "ground", "weights", "gap"), &LandscapeMeshData::place, DEFVAL(0.0f), DEFVAL(1.0f), DEFVAL(PackedFloat32Array()), DEFVAL(PackedByteArray()), DEFVAL(PackedFloat32Array()));
	ClassDB::bind_static_method("LandscapeMeshData", D_METHOD("split_arrays", "arrays"), &LandscapeMeshData::split_arrays);
	ClassDB::bind_method(D_METHOD("cover_with", "layer"), &LandscapeMeshData::cover_with);
	ClassDB::bind_method(D_METHOD("get_cells", "middle", "turn", "scale"), &LandscapeMeshData::get_cells, DEFVAL(1.0f));
	ClassDB::bind_method(D_METHOD("is_fitted"), &LandscapeMeshData::is_fitted);
	ClassDB::bind_method(D_METHOD("get_base_y"), &LandscapeMeshData::get_base_y);
	ClassDB::bind_method(D_METHOD("get_bounds"), &LandscapeMeshData::get_bounds);
	ClassDB::bind_method(D_METHOD("resample", "spacing"), &LandscapeMeshData::resample);
	ClassDB::bind_method(D_METHOD("can_resample", "spacing"), &LandscapeMeshData::can_resample);
	ClassDB::bind_method(D_METHOD("get_state"), &LandscapeMeshData::get_state);
	ClassDB::bind_method(D_METHOD("set_state", "state"), &LandscapeMeshData::set_state);
	ClassDB::bind_method(D_METHOD("get_changes", "old_values", "old_paint"), &LandscapeMeshData::get_changes);
	ClassDB::bind_method(D_METHOD("apply_changes", "changes", "after"), &LandscapeMeshData::apply_changes);
	ClassDB::bind_static_method("LandscapeMeshData", D_METHOD("get_box", "points"), &LandscapeMeshData::get_box);
	ClassDB::bind_method(D_METHOD("build_arrays"), &LandscapeMeshData::build_arrays);
	ClassDB::bind_static_method("LandscapeMeshData", D_METHOD("get_faces", "arrays"), &LandscapeMeshData::get_faces);
	ClassDB::bind_method(D_METHOD("raycast", "from", "direction", "max_distance"), &LandscapeMeshData::raycast);
	ClassDB::bind_method(D_METHOD("sculpt", "center", "radius", "falloff", "amount"), &LandscapeMeshData::sculpt);
	ClassDB::bind_method(D_METHOD("smooth", "center", "radius", "falloff", "amount"), &LandscapeMeshData::smooth);
	ClassDB::bind_method(D_METHOD("flatten", "center", "normal", "on_plane", "radius", "falloff", "amount"), &LandscapeMeshData::flatten);
	ClassDB::bind_method(D_METHOD("roughen", "center", "radius", "falloff", "amount", "bump_size", "seed"), &LandscapeMeshData::roughen);
	ClassDB::bind_method(D_METHOD("paint_layer", "center", "radius", "falloff", "amount", "layer"), &LandscapeMeshData::paint_layer);
	ClassDB::bind_method(D_METHOD("add_shape", "shape", "transform", "size", "dig", "blend", "roughness", "layer"), &LandscapeMeshData::add_shape);
	ClassDB::bind_method(D_METHOD("add_tube", "points", "radius", "floor", "dig", "blend", "roughness", "layer"), &LandscapeMeshData::add_tube);
	ClassDB::bind_method(D_METHOD("add_mesh", "faces", "dig", "blend", "layer"), &LandscapeMeshData::add_mesh);
	ClassDB::bind_method(D_METHOD("is_modified"), &LandscapeMeshData::is_modified);
	ClassDB::bind_method(D_METHOD("set_modified", "value"), &LandscapeMeshData::set_modified);
#define PIECE_PROPERTY(m_type, m_name)                                                        \
	ClassDB::bind_method(D_METHOD("set_" #m_name, "value"), &LandscapeMeshData::set_##m_name); \
	ClassDB::bind_method(D_METHOD("get_" #m_name), &LandscapeMeshData::get_##m_name);
	PIECE_PROPERTY(Variant::VECTOR2I, footprint)
	PIECE_PROPERTY(Variant::FLOAT, spacing)
	PIECE_PROPERTY(Variant::INT, subdivisions)
	PIECE_PROPERTY(Variant::INT, below)
	PIECE_PROPERTY(Variant::INT, above)
	PIECE_PROPERTY(Variant::FLOAT, seam)
	PIECE_PROPERTY(Variant::PACKED_FLOAT32_ARRAY, values)
	PIECE_PROPERTY(Variant::PACKED_BYTE_ARRAY, paint)
#undef PIECE_PROPERTY
	const uint32_t hidden = PROPERTY_USAGE_STORAGE;
	ADD_PROPERTY(PropertyInfo(Variant::VECTOR2I, "footprint", PROPERTY_HINT_NONE, "", hidden), "set_footprint", "get_footprint");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "spacing", PROPERTY_HINT_NONE, "", hidden), "set_spacing", "get_spacing");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "subdivisions", PROPERTY_HINT_NONE, "", hidden), "set_subdivisions", "get_subdivisions");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "below", PROPERTY_HINT_NONE, "", hidden), "set_below", "get_below");
	ADD_PROPERTY(PropertyInfo(Variant::INT, "above", PROPERTY_HINT_NONE, "", hidden), "set_above", "get_above");
	ADD_PROPERTY(PropertyInfo(Variant::FLOAT, "seam", PROPERTY_HINT_RANGE, "0,16,0.1,suffix:m"), "set_seam", "get_seam");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_FLOAT32_ARRAY, "values", PROPERTY_HINT_NONE, "", hidden), "set_values", "get_values");
	ADD_PROPERTY(PropertyInfo(Variant::PACKED_BYTE_ARRAY, "paint", PROPERTY_HINT_NONE, "", hidden), "set_paint", "get_paint");
	BIND_ENUM_CONSTANT(SHAPE_ELLIPSOID);
	BIND_ENUM_CONSTANT(SHAPE_BOX);
	BIND_CONSTANT(MAX_POINTS);
}
