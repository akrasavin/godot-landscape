// Flowing water of a LandscapeRiver. UV is metres across and downstream; UV2 is the
// depth and the distance to the bank.
uniform vec4 water_color : source_color = vec4(0.09, 0.2, 0.2, 0.85);
uniform float flow_speed = 1.0;
uniform float foam = 0.55;

varying float v_steep;

float water_hash(vec2 p) {
	p = fract(p * vec2(0.1031, 0.1030));
	p += dot(p, p.yx + 33.33);
	return fract((p.x + p.y) * p.x);
}

float water_noise(vec2 p) {
	vec2 cell = floor(p);
	vec2 f = p - cell;
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(water_hash(cell), water_hash(cell + vec2(1.0, 0.0)), f.x), mix(water_hash(cell + vec2(0.0, 1.0)), water_hash(cell + vec2(1.0, 1.0)), f.x), f.y);
}

float water_waves(vec2 at, float moved) {
	return water_noise(vec2(at.x * 0.9, (at.y - moved) * 0.4)) + 0.5 * water_noise(vec2(at.x * 2.1 + 7.3, (at.y - moved * 1.3) * 1.1));
}

void vertex() {
	v_steep = 1.0 - NORMAL.y;
#ifdef LANDSCAPE_RETRO
	POSITION = ps_snap_clip(MODELVIEW_MATRIX * vec4(VERTEX, 1.0), PROJECTION_MATRIX, IN_SHADOW_PASS);
	v_uvw = vec3(0.0, 0.0, 1.0);
#endif
}

void fragment() {
	vec2 at = UV;
#ifdef LANDSCAPE_RETRO
	if (ps_texel_snap) {
		at = (floor(at * 12.0) + 0.5) / 12.0;
	}
#endif
	float moved = TIME * flow_speed;
	float here = water_waves(at, moved);
	vec2 rise = vec2(water_waves(at + vec2(0.15, 0.0), moved), water_waves(at + vec2(0.0, 0.15), moved)) - here;
	float shore = 1.0 - smoothstep(0.0, 0.9, UV2.y);
	float white = smoothstep(0.75, 1.15, here * 0.7 + shore * 0.65 + clamp(v_steep * 6.0, 0.0, 0.8)) * foam;
	float deep = smoothstep(0.0, 1.5, UV2.x);
	ALBEDO = mix(water_color.rgb * mix(1.5, 0.8, deep) * (0.85 + here * 0.25), vec3(0.8, 0.85, 0.85), white);
	ALPHA = clamp(mix(water_color.a * mix(0.55, 1.0, deep), 1.0, white), 0.0, 1.0);
	NORMAL_MAP = normalize(vec3(-rise * 1.1, 1.0)) * 0.5 + 0.5;
	ROUGHNESS = mix(0.12, 0.8, white);
	SPECULAR = 0.5;
}
