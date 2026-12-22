// Displacement, level of detail and holes shared by the landscape shaders.
// Map layers hold one vertex around the component, hence the +1 offsets.

uniform sampler2DArray height_map : filter_linear, repeat_disable;
uniform sampler2DArray weight_map_0 : filter_linear, repeat_disable;
uniform sampler2DArray weight_map_1 : filter_linear, repeat_disable;
uniform sampler2DArray hole_map : filter_nearest, repeat_disable;
uniform int component_quads = 63;
uniform float vertex_spacing = 1.0;
// Camera in landscape space, with its height measured from the ground below it.
uniform vec3 lod_camera = vec3(0.0);
uniform float lod_base = 64.0;
uniform float lod_max = 0.0;
// Corners of areas with a mesh piece, where the terrain keeps its full detail.
uniform vec4 fine_areas[32];
uniform int fine_area_count = 0;

instance uniform int component_layer = 0;
instance uniform vec2 component_origin = vec2(0.0);

varying vec2 v_grid;
varying flat int v_layer;

// Must match LandscapeRenderer::update_lod().
float lod_level(vec2 grid) {
	vec2 to_camera = component_origin + grid * vertex_spacing - lod_camera.xz;
	float d = length(vec3(to_camera.x, lod_camera.y, to_camera.y)) / lod_base;
	float level = min(d < 1.0 ? d : 1.0 + log2(d), lod_max);
	vec2 place = component_origin + grid * vertex_spacing;
	for (int i = 0; i < fine_area_count; i++) {
		vec2 away = max(max(fine_areas[i].xy - place, place - fine_areas[i].zw), vec2(0.0));
		level = min(level, log2(1.0 + length(away) / (4.0 * vertex_spacing)));
	}
	return level;
}

// The last grid line stays: component sizes are one less than a power of two.
vec2 snap_grid(vec2 grid, float level) {
	float cell = exp2(level);
	vec2 snapped = floor(grid / cell + 0.001) * cell;
	return mix(snapped, grid, greaterThanEqual(grid, vec2(float(component_quads))));
}

float vertex_height(vec2 grid) {
	return texelFetch(height_map, ivec3(ivec2(grid + 0.5) + 1, component_layer), 0).r;
}

// Slides vertices onto the next coarser grid with distance. The result depends
// only on the position, so neighbours with different meshes still meet.
vec3 landscape_vertex(vec2 grid, out vec2 morphed_grid) {
	vec2 fine = snap_grid(grid, floor(lod_level(grid)));
	float level = lod_level(fine);
	vec2 coarse = snap_grid(fine, floor(level) + 1.0);
	float morph = smoothstep(0.5, 0.85, fract(level));
	// Not mix(): a border vertex that stays put has to stay there exactly.
	vec2 p = fine + (coarse - fine) * morph;
	float from = vertex_height(fine);
	float h = from + (vertex_height(coarse) - from) * morph;
	morphed_grid = p;
	vec2 local = component_origin + p * vertex_spacing;
	return vec3(local.x, h, local.y);
}

vec3 landscape_normal(vec2 grid, int layer) {
	vec2 size = vec2(float(component_quads + 3));
	vec2 uv = (grid + 1.5) / size;
	vec2 e = 1.0 / size;
	float x = textureLod(height_map, vec3(uv - vec2(e.x, 0.0), float(layer)), 0.0).r - textureLod(height_map, vec3(uv + vec2(e.x, 0.0), float(layer)), 0.0).r;
	float z = textureLod(height_map, vec3(uv - vec2(0.0, e.y), float(layer)), 0.0).r - textureLod(height_map, vec3(uv + vec2(0.0, e.y), float(layer)), 0.0).r;
	return normalize(vec3(x, 2.0 * vertex_spacing, z));
}

bool landscape_hole(vec2 grid, int layer) {
	ivec2 cell = clamp(ivec2(floor(grid)), ivec2(0), ivec2(component_quads - 1));
	if (texelFetch(hole_map, ivec3(cell + 1, layer), 0).r < 0.5) {
		return false;
	}
	// The ground reaches a little into the hole. Pixels right on the edge would
	// otherwise belong neither to it nor to the mesh piece that fills the hole.
	vec2 edge = vec2(0.02 / vertex_spacing);
	ivec2 low = max(ivec2(floor(grid - edge)), ivec2(-1)) + 1;
	ivec2 high = min(ivec2(floor(grid + edge)), ivec2(component_quads)) + 1;
	return min(min(texelFetch(hole_map, ivec3(low, layer), 0).r, texelFetch(hole_map, ivec3(high, layer), 0).r),
			min(texelFetch(hole_map, ivec3(low.x, high.y, layer), 0).r, texelFetch(hole_map, ivec3(high.x, low.y, layer), 0).r)) > 0.5;
}
