shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

uniform vec3 base_color_a : source_color = vec3(0.24, 0.25, 0.27);
uniform vec3 base_color_b : source_color = vec3(0.27, 0.28, 0.30);
uniform vec3 minor_line_color : source_color = vec3(0.40, 0.41, 0.44);
uniform vec3 major_line_color : source_color = vec3(0.78, 0.74, 0.64);
uniform float minor_spacing : hint_range(0.1, 8.0) = 1.0;
uniform float major_spacing : hint_range(1.0, 32.0) = 4.0;
uniform float minor_line_width : hint_range(0.005, 0.15) = 0.025;
uniform float major_line_width : hint_range(0.01, 0.25) = 0.06;
uniform float surface_roughness : hint_range(0.0, 1.0) = 0.85;
uniform float surface_metallic : hint_range(0.0, 1.0) = 0.0;

varying vec3 world_pos;


void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}


float filtered_grid(vec2 coord, float spacing, float line_width) {
	vec2 p = coord / spacing;
	vec2 uv_deriv = max(fwidth(p), vec2(0.0001));
	float target_width = clamp(line_width / spacing, 0.0001, 0.5);
	vec2 draw_width = clamp(vec2(target_width), uv_deriv, vec2(0.5));
	vec2 line_aa = uv_deriv * 1.5;
	vec2 grid_uv = abs(fract(p + 0.5) - 0.5) * 2.0;
	vec2 grid_axes = 1.0 - smoothstep(draw_width - line_aa, draw_width + line_aa, grid_uv);
	grid_axes *= clamp(vec2(target_width) / draw_width, vec2(0.0), vec2(1.0));
	vec2 nyquist_blend = clamp(uv_deriv * 2.0 - 1.0, vec2(0.0), vec2(1.0));
	grid_axes = mix(grid_axes, vec2(target_width), nyquist_blend);
	return mix(grid_axes.x, 1.0, grid_axes.y);
}


void fragment() {
	vec2 xz = world_pos.xz;

	vec2 macro_coord = xz / major_spacing;
	vec2 macro_tile = floor(macro_coord);
	float checker = mod(macro_tile.x + macro_tile.y, 2.0);
	vec2 macro_deriv = fwidth(macro_coord);
	float checker_fade = clamp(1.0 - max(macro_deriv.x, macro_deriv.y) * 2.0, 0.0, 1.0);
	vec3 avg_base = mix(base_color_a, base_color_b, 0.5);
	vec3 checker_base = mix(base_color_a, base_color_b, checker);
	vec3 surface = mix(avg_base, checker_base, checker_fade);

	float minor_mask = filtered_grid(xz, minor_spacing, minor_line_width);
	float major_mask = filtered_grid(xz, major_spacing, major_line_width);

	surface = mix(surface, minor_line_color, minor_mask * 0.72);
	surface = mix(surface, major_line_color, major_mask * 0.92);

	ALBEDO = surface;
	ROUGHNESS = surface_roughness;
	METALLIC = surface_metallic;
}
