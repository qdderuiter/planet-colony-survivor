shader_type spatial;
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled;
// Expanding scanner pulse ring projected onto the terrain heightmap: hugs hills, shores and ponds
// while keeping a constant physical ring thickness in metres across both zoom 1.25 and zoom 2.0.

uniform sampler2D height_tex : filter_linear, repeat_disable;
uniform float map_cells = 256.0;
uniform float cell_m = 1.47;
uniform vec2 pulse_center_m = vec2(188.0, 188.0);
uniform float ring_radius_m = 6.0;
uniform float progress = 0.2;
uniform float lift_m = 0.07;
uniform vec4 ring_color : source_color = vec4(0.32, 0.96, 0.90, 1.0);
uniform vec4 wake_color : source_color = vec4(0.18, 0.78, 0.88, 1.0);

varying vec2 v_world_xz;

float sample_ground_height(vec2 world_xz) {
	vec2 cell_pos = world_xz / max(cell_m, 0.001);
	vec2 uv = clamp(cell_pos / max(map_cells, 1.0), vec2(0.001), vec2(0.999));
	return texture(height_tex, uv).r;
}

void vertex() {
	vec3 world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	v_world_xz = world_pos.xz;
	VERTEX.y = sample_ground_height(world_pos.xz) + lift_m;
}

void fragment() {
	float dist_m = length(v_world_xz - pulse_center_m);
	float delta = dist_m - ring_radius_m;

	// Crisp glowing leading edge (~0.45 m half-width) + warm trailing sonar wake (~2.4 m inside the front).
	float core = smoothstep(0.48, 0.0, abs(delta));
	float outer_halo = smoothstep(0.95, 0.0, abs(delta)) * 0.42;
	float wake = smoothstep(-2.4, 0.0, delta) * (1.0 - smoothstep(-0.05, 0.22, delta)) * 0.34;
	// Subtle secondary echo ripple 1.35 m behind the main wave front.
	float echo = smoothstep(0.28, 0.0, abs(delta + 1.35)) * step(1.6, ring_radius_m) * 0.32;

	float fade_in = smoothstep(0.0, 0.05, progress);
	float fade_out = 1.0 - smoothstep(0.76, 1.0, progress);
	float envelope = fade_in * fade_out;

	float intensity = clamp(core * 0.92 + outer_halo + wake + echo, 0.0, 1.0) * envelope;
	vec3 col = mix(wake_color.rgb, ring_color.rgb, clamp(core + echo * 0.6, 0.0, 1.0));
	col = mix(col, vec3(0.92, 1.0, 0.99), core * core * 0.65);

	ALBEDO = col;
	ALPHA = intensity;
}
