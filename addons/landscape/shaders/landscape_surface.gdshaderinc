// Layer blending shared by the landscape shaders. With the ps_process addon,
// LandscapeMaterial defines LANDSCAPE_RETRO and includes that addon's uniforms first.
#include "res://addons/landscape/shaders/landscape_common.gdshaderinc"

const int MAX_LAYERS = 8;

uniform vec4 base_color : source_color = vec4(0.36, 0.38, 0.32, 1.0);
uniform sampler2DArray layer_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2DArray layer_normal : filter_linear_mipmap_anisotropic, repeat_enable;
uniform int layer_count = 0;
uniform float height_blend = 0.5;
uniform ivec2 layer_slices[MAX_LAYERS]; // Albedo and normal; -1 without a texture.
uniform vec4 layer_tint[MAX_LAYERS]; // Already linear.
uniform vec4 layer_surface[MAX_LAYERS]; // Repeats per metre, triplanar, roughness, plain normal map.
uniform vec4 layer_rules[MAX_LAYERS]; // Slope range in degrees, height range in metres.
uniform float layer_auto_blend[MAX_LAYERS];
uniform int debug_weight_layer = -1;

varying vec3 v_ground;
// Position times clip w, for the affine texture warp.
varying vec4 v_ground_affine;

vec4 sample_albedo(int slice, vec2 uv, vec2 dx, vec2 dy) {
#ifdef LANDSCAPE_RETRO
	if (!ps_mipmaps || ps_texel_snap) {
		vec2 size = vec2(textureSize(layer_albedo, 0).xy);
		float lod = 0.0;
		if (ps_mipmaps) {
			lod = max(0.5 * log2(max(dot(dx * size, dx * size), dot(dy * size, dy * size))) + ps_mip_bias, 0.0);
		}
		if (ps_texel_snap) {
			lod = floor(lod + 0.5);
			vec2 msize = max(floor(size / exp2(lod)), vec2(1.0));
			uv = (floor(uv * msize) + 0.5) / msize;
		}
		return textureLod(layer_albedo, vec3(uv, float(slice)), lod);
	}
	float bias = exp2(ps_mip_bias);
	return textureGrad(layer_albedo, vec3(uv, float(slice)), dx * bias, dy * bias);
#else
	return textureGrad(layer_albedo, vec3(uv, float(slice)), dx, dy);
#endif
}

float in_range(float value, vec2 range, float blend) {
	blend = max(blend, 0.001);
	return smoothstep(range.x - blend, range.x, value) * (1.0 - smoothstep(range.y, range.y + blend, value));
}

// Must match LandscapeLayer::get_auto_share().
float auto_share(int i, float height, float slope) {
	vec4 rules = layer_rules[i];
	bool by_slope = any(notEqual(rules.xy, vec2(0.0)));
	bool by_height = any(notEqual(rules.zw, vec2(0.0)));
	if (!by_slope && !by_height) {
		return 0.0;
	}
	float share = by_slope ? in_range(slope, rules.xy, layer_auto_blend[i]) : 1.0;
	return by_height ? share * in_range(height, rules.zw, layer_auto_blend[i]) : share;
}

// One layer projected along one axis. tangent and bitangent are the directions of
// the texture's right and up.
void add_projection(int i, float share, vec2 p, vec2 dx, vec2 dy, vec3 tangent, vec3 bitangent, vec3 ground_normal, inout vec4 albedo, inout vec3 normal, inout float rough) {
	float scale = layer_surface[i].x;
	ivec2 slices = layer_slices[i];
	vec2 uv = p * scale;
	albedo += share * (slices.x < 0 ? vec4(1.0, 1.0, 1.0, 0.5) : sample_albedo(slices.x, uv, dx * scale, dy * scale));
	if (slices.y < 0) {
		normal += share * ground_normal;
		rough += share * layer_surface[i].z;
		return;
	}
	vec4 n = textureGrad(layer_normal, vec3(uv, float(slices.y)), dx * scale, dy * scale);
	vec2 bump = n.xy * 2.0 - 1.0;
	vec3 t = normalize(tangent - ground_normal * dot(tangent, ground_normal));
	vec3 b = normalize(bitangent - ground_normal * dot(bitangent, ground_normal));
	normal += share * (t * bump.x + b * bump.y + ground_normal * sqrt(max(1.0 - dot(bump, bump), 0.0)));
	rough += share * (layer_surface[i].w > 0.5 ? layer_surface[i].z : n.a);
}

// low and high are the painted weights; wrap projects every layer from the sides
// too, for shapes that a projection from above would stretch.
void landscape_blend(vec4 low, vec4 high, vec3 ground, vec3 ground_normal, float wrap, out vec3 albedo, out vec3 normal, out float rough) {
	albedo = base_color.rgb;
	normal = ground_normal;
	rough = 1.0;
	if (layer_count == 0) {
		return;
	}
	float weights[MAX_LAYERS];
	float rest = low.x;
	float slope = degrees(acos(clamp(ground_normal.y, 0.0, 1.0)));
	for (int i = 1; i < MAX_LAYERS; i++) {
		weights[i] = 0.0;
		if (i < layer_count) {
			// Automatic layers only claim ground that nobody painted.
			float share = rest * auto_share(i, ground.y, slope);
			weights[i] = (i < 4 ? low[i] : high[i - 4]) + share;
			rest -= share;
		}
	}
	weights[0] = rest;

	vec3 dx = dFdx(ground);
	vec3 dy = dFdy(ground);
	vec3 axes = pow(abs(ground_normal), vec3(4.0));
	axes /= axes.x + axes.y + axes.z;
	vec4 layer_color[MAX_LAYERS];
	vec3 layer_bump[MAX_LAYERS];
	float layer_rough[MAX_LAYERS];
	float score[MAX_LAYERS];
	float best = 0.0;
	for (int i = 0; i < layer_count; i++) {
		score[i] = 0.0;
		if (weights[i] < 0.003) {
			continue;
		}
		vec4 color = vec4(0.0);
		vec3 bump = vec3(0.0);
		float r = 0.0;
		vec3 share = mix(vec3(0.0, 1.0, 0.0), axes, max(step(0.5, layer_surface[i].y), wrap));
		if (share.y > 0.01) {
			add_projection(i, share.y, ground.xz, dx.xz, dy.xz, vec3(1.0, 0.0, 0.0), vec3(0.0, 0.0, -1.0), ground_normal, color, bump, r);
		}
		if (share.x > 0.01) {
			add_projection(i, share.x, vec2(ground.z, -ground.y), vec2(dx.z, -dx.y), vec2(dy.z, -dy.y), vec3(0.0, 0.0, 1.0), vec3(0.0, 1.0, 0.0), ground_normal, color, bump, r);
		}
		if (share.z > 0.01) {
			add_projection(i, share.z, vec2(ground.x, -ground.y), vec2(dx.x, -dx.y), vec2(dy.x, -dy.y), vec3(1.0, 0.0, 0.0), vec3(0.0, 1.0, 0.0), ground_normal, color, bump, r);
		}
		layer_color[i] = vec4(color.rgb * layer_tint[i].rgb, color.a);
		layer_bump[i] = bump;
		layer_rough[i] = r;
		// High parts of a texture win near a border. The height counts less for a
		// faint layer, so nothing pops up where painting just began.
		score[i] = weights[i] + color.a * smoothstep(0.0, 0.25, weights[i]);
		best = max(best, score[i]);
	}
	float depth = mix(1.0, 0.1, height_blend);
	float total = 0.0;
	vec3 color_sum = vec3(0.0);
	vec3 bump_sum = vec3(0.0);
	float rough_sum = 0.0;
	for (int i = 0; i < layer_count; i++) {
		if (score[i] <= 0.0) {
			continue;
		}
		float w = weights[i];
		if (height_blend > 0.0) {
			w *= max(score[i] - best + depth, 0.0);
		}
		total += w;
		color_sum += layer_color[i].rgb * w;
		bump_sum += layer_bump[i] * w;
		rough_sum += layer_rough[i] * w;
	}
	if (total > 0.0) {
		albedo = color_sum / total;
		normal = normalize(bump_sum);
		rough = rough_sum / total;
	}
	if (debug_weight_layer >= 0 && debug_weight_layer < layer_count) {
		float w = weights[debug_weight_layer];
		albedo = mix(vec3(0.02, 0.03, 0.08), mix(vec3(0.8, 0.05, 0.02), vec3(1.0, 0.85, 0.1), w), smoothstep(0.0, 0.5, w));
	}
}

#ifndef LANDSCAPE_MESH
void landscape_surface(vec2 grid, int component, vec3 ground, vec3 ground_normal, out vec3 albedo, out vec3 normal, out float rough) {
	vec3 map_uv = vec3((grid + 1.5) / float(component_quads + 3), float(component));
	landscape_blend(textureLod(weight_map_0, map_uv, 0.0), textureLod(weight_map_1, map_uv, 0.0), ground, ground_normal, 0.0, albedo, normal, rough);
}

void vertex() {
	vec2 morphed_grid;
	VERTEX = landscape_vertex(VERTEX.xz, morphed_grid);
	v_grid = morphed_grid;
	v_layer = component_layer;
	v_ground = VERTEX;
	NORMAL = landscape_normal(v_grid, component_layer);
#ifdef LANDSCAPE_RETRO
	vec4 clip = ps_snap_clip(MODELVIEW_MATRIX * vec4(VERTEX, 1.0), PROJECTION_MATRIX, IN_SHADOW_PASS);
	POSITION = clip;
	v_uvw = vec3(0.0, 0.0, 1.0);
	v_ground_affine = vec4(VERTEX * clip.w, clip.w);
#else
	v_ground_affine = vec4(VERTEX, 1.0);
#endif
}

void fragment() {
	if (landscape_hole(v_grid, v_layer)) {
		discard;
	}
	vec3 ground = v_ground;
#ifdef LANDSCAPE_RETRO
	ground = mix(ground, v_ground_affine.xyz / v_ground_affine.w, clamp(ps_affine, 0.0, 1.0));
#endif
	vec3 surface_albedo;
	vec3 surface_normal;
	float surface_roughness;
	landscape_surface(v_grid, v_layer, ground, landscape_normal(v_grid, v_layer), surface_albedo, surface_normal, surface_roughness);
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(surface_normal, 0.0)).xyz);
	ALBEDO = surface_albedo;
	ROUGHNESS = surface_roughness;
	SPECULAR = 0.2;
}
#else
// A mesh piece: any shape, with its weights in the vertices.
uniform vec3 piece_origin = vec3(0.0);

varying vec4 v_low;
varying vec4 v_high;
varying vec3 v_normal;
varying float v_wrap;

void vertex() {
	v_ground = VERTEX + piece_origin;
	v_low = CUSTOM0;
	v_high = CUSTOM1;
	v_normal = NORMAL;
	v_wrap = UV.x;
#ifdef LANDSCAPE_RETRO
	vec4 clip = ps_snap_clip(MODELVIEW_MATRIX * vec4(VERTEX, 1.0), PROJECTION_MATRIX, IN_SHADOW_PASS);
	POSITION = clip;
	v_uvw = vec3(0.0, 0.0, 1.0);
	v_ground_affine = vec4(v_ground * clip.w, clip.w);
#else
	v_ground_affine = vec4(v_ground, 1.0);
#endif
}

void fragment() {
	vec3 ground = v_ground;
#ifdef LANDSCAPE_RETRO
	ground = mix(ground, v_ground_affine.xyz / v_ground_affine.w, clamp(ps_affine, 0.0, 1.0));
#endif
	vec3 surface_albedo;
	vec3 surface_normal;
	float surface_roughness;
	landscape_blend(v_low, v_high, ground, normalize(v_normal), v_wrap, surface_albedo, surface_normal, surface_roughness);
	NORMAL = normalize((VIEW_MATRIX * MODEL_MATRIX * vec4(surface_normal, 0.0)).xyz);
	ALBEDO = surface_albedo;
	ROUGHNESS = surface_roughness;
	SPECULAR = 0.2;
}
#endif
