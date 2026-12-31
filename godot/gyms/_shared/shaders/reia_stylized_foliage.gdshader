shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

#include "res://gyms/_shared/shaders/reia_noise_sdf.gdshaderinc"

// Single Forward+ stylized foliage shader driving 3D grass clumps and Liora wildflowers
// via INSTANCE_CUSTOM: x=warmth, y=wind_phase, z=moss_bias, w=flower_palette (0=grass).

uniform vec3 grass_color_sunlit : source_color = vec3(0.49, 0.60, 0.23);
uniform vec3 grass_color_mid : source_color = vec3(0.24, 0.41, 0.19);
uniform vec3 grass_color_moss : source_color = vec3(0.11, 0.25, 0.16);
uniform vec3 grass_color_warm_accent : source_color = vec3(0.59, 0.58, 0.27);
uniform vec3 grass_tip_color : source_color = vec3(0.56, 0.66, 0.25);

uniform vec3 flower_color_gold : source_color = vec3(0.95, 0.80, 0.24);
uniform vec3 flower_color_cream : source_color = vec3(0.96, 0.94, 0.86);
uniform vec3 flower_color_lavender : source_color = vec3(0.58, 0.56, 0.92);
uniform vec3 flower_center_color : source_color = vec3(0.96, 0.72, 0.18);

uniform vec3 backlight_color : source_color = vec3(0.54, 0.66, 0.24);
uniform float backlight_strength : hint_range(0.0, 0.6) = 0.26;
uniform vec3 crevice_tint : source_color = vec3(0.29, 0.31, 0.45);
uniform float crevice_tint_strength : hint_range(0.0, 0.8) = 0.28;
uniform float roughness_root : hint_range(0.6, 1.0) = 0.88;
uniform float roughness_tip : hint_range(0.5, 1.0) = 0.74;
uniform float specular_value : hint_range(0.0, 0.5) = 0.22;

uniform float wind_speed : hint_range(0.0, 4.0) = 1.65;
uniform float wind_strength : hint_range(0.0, 0.08) = 0.032;
uniform vec2 wind_direction = vec2(0.84, 0.54);

varying vec3 v_world_normal;
varying vec2 v_clump_xz;
varying vec4 v_custom;
varying vec4 v_color;
varying float v_blade_t;


void vertex() {
	vec3 inst_origin = (MODEL_MATRIX * vec4(0.0, 0.0, 0.0, 1.0)).xyz;
	float blade_t = clamp(UV.y, 0.0, 1.0);
	float phase = TIME * wind_speed + dot(inst_origin.xz, vec2(0.75, 0.55)) + INSTANCE_CUSTOM.y;
	float sway = (sin(phase) * 0.65 + sin(phase * 1.9 + 1.3) * 0.35) * wind_strength * blade_t * blade_t;
	vec2 wind_dir = normalize(wind_direction + vec2(0.0001, 0.0));
	VERTEX += inverse(mat3(MODEL_MATRIX)) * vec3(wind_dir.x * sway, -abs(sway) * 0.18, wind_dir.y * sway);

	vec3 flare_world = normalize(MODEL_NORMAL_MATRIX * NORMAL);
	v_world_normal = normalize(mix(vec3(0.0, 1.0, 0.0), flare_world, mix(0.35 * blade_t, 0.52, clamp(COLOR.b, 0.0, 1.0))));
	v_clump_xz = inst_origin.xz;
	v_custom = INSTANCE_CUSTOM;
	v_color = COLOR;
	v_blade_t = blade_t;
}


void fragment() {
	// Overwrite view-space NORMAL post-DO_SIDE_CHECK so double-sided blades never flip dark.
	NORMAL = normalize((VIEW_MATRIX * vec4(normalize(v_world_normal), 0.0)).xyz);

	vec3 turf = eval_karst_turf_albedo(
		v_clump_xz, grass_color_sunlit, grass_color_mid, grass_color_moss, grass_color_warm_accent
	);
	vec3 root_col = mix(turf * 0.92, grass_color_moss * 0.90, v_custom.z * 0.55);
	vec3 tip_col = mix(turf * 1.18, grass_tip_color, clamp(0.42 + (v_custom.x - 0.5) * 0.28, 0.0, 1.0));
	vec3 albedo = mix(root_col, tip_col, smoothstep(0.08, 0.92, v_blade_t));

	float center_m = clamp(v_color.g, 0.0, 1.0);
	float blossom_m = max(clamp(v_color.b, 0.0, 1.0), center_m);
	if (v_custom.w > 0.05 && blossom_m > 0.01) {
		vec3 petal_col = v_custom.w > 0.72 ? flower_color_lavender : (v_custom.w > 0.38 ? flower_color_cream : flower_color_gold);
		albedo = mix(albedo, mix(petal_col * (0.94 + v_custom.x * 0.14), flower_center_color, center_m), blossom_m);
	}

	float root_ao = mix(0.62, 1.0, smoothstep(0.0, 0.55, v_blade_t)) * mix(0.84, 1.0, clamp(v_color.r, 0.0, 1.0));
	albedo = mix(albedo, crevice_tint, clamp((1.0 - root_ao) * crevice_tint_strength, 0.0, 0.45));

	BACKLIGHT = mix(backlight_color, albedo * 0.85, blossom_m) * (smoothstep(0.20, 0.95, v_blade_t) * backlight_strength);
	ALBEDO = clamp(albedo, vec3(0.0), vec3(1.0));
	ROUGHNESS = mix(roughness_root, roughness_tip, v_blade_t);
	METALLIC = 0.0;
	SPECULAR = specular_value;
	AO = clamp(root_ao, 0.55, 1.0);
	AO_LIGHT_AFFECT = 0.18;
}
