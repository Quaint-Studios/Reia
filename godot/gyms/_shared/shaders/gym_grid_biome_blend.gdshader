shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

#include "res://gyms/_shared/shaders/reia_noise_sdf.gdshaderinc"

// Single-pass metric floor shader that blends a localized Karst woodland grass
// and beveled cobble patch into the standard 1m / 4m studio grid.
// Setting patch_blend = 0.0 reproduces gym_grid.gdshader output identically.

// Metric grid parameters (matching gym_grid.gdshader).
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

// Lookdev patch footprint and painterly height-blended dissolve controls.
uniform float patch_blend : hint_range(0.0, 1.0) = 1.0;
uniform vec2 patch_center = vec2(-4.0, 0.0);
uniform vec2 patch_half_size = vec2(1.60, 1.40);
uniform float patch_corner_radius : hint_range(0.1, 1.4) = 0.72;
uniform float patch_warp_freq : hint_range(0.1, 2.0) = 0.56;
uniform float patch_warp_amp : hint_range(0.0, 0.45) = 0.24;
uniform float patch_edge_feather : hint_range(0.05, 1.0) = 0.62;
uniform float height_blend_weight : hint_range(0.0, 0.95) = 0.72;
uniform float height_blend_width : hint_range(0.05, 0.9) = 0.34;
uniform float grid_fringe_ghost : hint_range(0.0, 0.7) = 0.44;

// Woodland meadow grass palette, brushwork clumps, and worn footpath loam.
uniform vec3 grass_color_sunlit : source_color = vec3(0.49, 0.60, 0.23);
uniform vec3 grass_color_mid : source_color = vec3(0.24, 0.41, 0.19);
uniform vec3 grass_color_moss : source_color = vec3(0.11, 0.25, 0.16);
uniform vec3 grass_color_warm_accent : source_color = vec3(0.59, 0.58, 0.27);
uniform vec3 path_earth_color : source_color = vec3(0.43, 0.35, 0.24);
uniform vec3 path_earth_deep : source_color = vec3(0.29, 0.24, 0.18);
uniform float grass_roughness_min : hint_range(0.6, 1.0) = 0.84;
uniform float grass_roughness_max : hint_range(0.6, 1.0) = 0.90;
uniform float grass_specular : hint_range(0.0, 1.0) = 0.28;

// Scattered sculpted Karst cobbles (harmonized with mat_karst_arch_masonry.tres).
uniform vec3 cobble_color_sandstone : source_color = vec3(0.72, 0.59, 0.45);
uniform vec3 cobble_color_terracotta : source_color = vec3(0.58, 0.38, 0.27);
uniform vec3 cobble_color_cream : source_color = vec3(0.83, 0.74, 0.59);
uniform vec3 cobble_bevel_highlight : source_color = vec3(0.96, 0.90, 0.78);
uniform float cobble_bevel_highlight_strength : hint_range(0.0, 0.4) = 0.05;
uniform float cobble_scale : hint_range(1.2, 5.0) = 2.65;
uniform float cobble_jitter : hint_range(0.1, 0.8) = 0.64;
uniform float cobble_corner_roundness : hint_range(0.02, 0.25) = 0.15;
uniform float cobble_roughness_min : hint_range(0.5, 1.0) = 0.70;
uniform float cobble_roughness_max : hint_range(0.5, 1.0) = 0.82;
uniform float cobble_specular : hint_range(0.0, 1.0) = 0.46;

// Archway plinth grounding, crevices, and analytical normal depth.
uniform float plinth_offset_x : hint_range(0.4, 2.0) = 1.03;
uniform vec2 plinth_half_size = vec2(0.24, 0.26);
uniform vec3 crevice_tint : source_color = vec3(0.29, 0.31, 0.45);
uniform float crevice_tint_strength : hint_range(0.0, 1.0) = 0.38;
uniform float plinth_ao_strength : hint_range(0.0, 1.0) = 0.52;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.68;
uniform float ao_light_affect : hint_range(0.0, 1.0) = 0.22;
uniform float cobble_height_meters : hint_range(0.0, 0.12) = 0.048;
uniform float grass_height_meters : hint_range(0.0, 0.04) = 0.014;
uniform float normal_strength : hint_range(0.0, 2.5) = 1.45;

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


float eval_patch_sdf(vec2 xz) {
	vec2 lp = xz - patch_center;

	// Broad lobe warp plus medium scalloped turf lobes for a hand-painted organic outline.
	vec2 detail_warp = vec2(
		fbm_2d(lp * 1.60 + vec2(-6.2, 8.7), 2) - 0.5,
		fbm_2d(lp * 1.60 + vec2(9.4, -5.1), 2) - 0.5
	) * 0.24;

	float base_sdf = sd_warped_rounded_box(
		lp + detail_warp,
		patch_half_size,
		patch_corner_radius,
		patch_warp_freq,
		patch_warp_amp
	);

	// Modest +Z stepping-path tongue while preserving clean grid margin before the mannequin plinth.
	float front_tongue = exp(-lp.x * lp.x * 1.35) * smoothstep(-0.2, 1.2, lp.y) * 0.22;
	float back_tongue = exp(-lp.x * lp.x * 1.65) * smoothstep(0.2, -1.0, lp.y) * 0.12;
	float right_tuck = smoothstep(0.75, 1.65, lp.x) * 0.34;
	return base_sdf - front_tongue - back_tongue + right_tuck;
}


float eval_base_perimeter_mask(float sdf) {
	// Asymmetric feather keeps the core lush while creating a wide ~0.55m feathered outer fringe.
	return 1.0 - smoothstep(-patch_edge_feather * 0.85, patch_edge_feather * 0.58, sdf);
}


float eval_path_wear(vec2 xz) {
	vec2 lp = xz - patch_center;
	vec2 p_plinth = vec2(abs(lp.x) - plinth_offset_x, lp.y);
	float d_plinth = length(p_plinth / vec2(0.66, 0.58));
	float wear_plinth = 1.0 - smoothstep(0.32, 1.15, d_plinth);

	float path_x = lp.x - sin(lp.y * 1.40 + 0.25) * 0.16;
	float d_path = length(vec2(path_x / 0.86, (lp.y - 0.22) / 1.42));
	float wear_path = (1.0 - smoothstep(0.26, 1.08, d_path)) * 0.92;
	return clamp(max(wear_plinth, wear_path), 0.0, 1.0);
}


float eval_cobble_density(vec2 cell_world_xz) {
	vec2 lp = cell_world_xz - patch_center;

	// Dense cobblestone apron anchoring both archway plinth bases.
	vec2 p_plinth = vec2(abs(lp.x) - plinth_offset_x, lp.y);
	float d_plinth = length(p_plinth / vec2(0.74, 0.64));
	float dens_plinth = 1.0 - smoothstep(0.50, 1.28, d_plinth);

	// Stepped threshold path flowing through the archway out onto the front fringe (+Z).
	float path_x = lp.x - sin(lp.y * 1.40 + 0.25) * 0.16;
	float d_path = length(vec2(path_x / 0.84, (lp.y - 0.30) / 1.54));
	float dens_path = (1.0 - smoothstep(0.36, 1.12, d_path)) * 0.90;

	// Sparse whole stepping cobbles tapering outward into meadow grass.
	float d_meadow = length(lp / vec2(1.40, 1.28));
	float dens_outer = (1.0 - smoothstep(0.66, 1.12, d_meadow)) * 0.28;

	// Relax perimeter gate slightly along the +Z stepping corridor so 1-2 whole outer cobbles
	// peek organically into the feathered grid dissolve while keeping right side clear of mannequin.
	float cell_sdf = eval_patch_sdf(cell_world_xz);
	float front_corridor = smoothstep(0.30, 1.10, lp.y) * (1.0 - smoothstep(0.35, 1.05, abs(lp.x)));
	float gate_outer = mix(0.02, 0.28, front_corridor);
	float gate_inner = mix(-0.24, -0.06, front_corridor);
	float patch_gate = smoothstep(gate_outer, gate_inner, cell_sdf);

	// Hard safety tuck so no stray stone ever approaches the mannequin plinth.
	float mannequin_guard = 1.0 - smoothstep(1.25, 1.55, lp.x);

	return clamp(max(max(dens_plinth, dens_path), dens_outer), 0.0, 1.0) * patch_gate * mannequin_guard;
}


// Evaluates whole-stone sculpted pillowy cobble geometry at world XZ.
// Returns vec4(stone_height_01, bevel_crest_mask, stone_mask, cell_hash)
// and writes the soft outer soil/moss pocket to out_contact.
vec4 eval_cobble_field(vec2 xz, float turf_h01, out float out_contact) {
	out_contact = 0.0;
	vec2 stone_warp = vec2(
		value_noise_2d(xz * 1.18 + vec2(3.1, 7.4)) - 0.5,
		value_noise_2d(xz * 1.18 + vec2(-5.7, 13.2)) - 0.5
	) * 0.14;

	vec2 vor_p = xz * cobble_scale + stone_warp;
	vec2 cell_center = vec2(0.0);
	vec3 vor = voronoi_cobble_ex(vor_p, cobble_jitter, cobble_corner_roundness, cell_center);

	float edge_dist = vor.x;
	float center_dist = vor.y;
	float cell_hash = vor.z;

	// Evaluate spatial density at the constant cell center so stones are never sliced mid-cobble.
	vec2 cell_world_xz = cell_center / max(cobble_scale, 0.1);
	float density = eval_cobble_density(cell_world_xz);
	float scatter_hash = hash21(floor(cell_center) * 1.37 + vec2(37.1, 91.7));
	if (scatter_hash >= density) {
		return vec4(0.0, 0.0, 0.0, cell_hash);
	}

	float margin_hash = hash21(floor(cell_center) + vec2(19.4, -43.2));
	float height_hash = hash21(floor(cell_center) + vec2(-29.7, 11.8));
	vec2 tilt_vec = (hash22(floor(cell_center) + vec2(53.1, -17.9)) - 0.5) * 0.18;

	float stone_margin = mix(0.044, 0.096, margin_hash);
	float bevel_width = 0.27;
	float d_in = edge_dist - stone_margin;

	float t = clamp(d_in / bevel_width, 0.0, 1.0);
	// Quintic C2 wide pillowy chamfer profile produces smooth sculptural normals.
	float bevel_rise = t * t * t * (t * (t * 6.0 - 15.0) + 10.0);

	float crown = (1.0 - smoothstep(0.0, 0.62, center_dist)) * 0.34;
	float tilt = clamp(dot(vor_p - cell_center, tilt_vec), -0.10, 0.10);
	float stone_scale_h = mix(0.84, 1.12, height_hash);

	float h01 = bevel_rise * clamp((0.68 + crown + tilt) * stone_scale_h, 0.0, 1.30);
	float bevel_crest = smoothstep(0.56, 0.84, t) * (1.0 - smoothstep(0.89, 1.0, t));

	// Turf tufts lap softly up the lower stone skirt without creating a dark ink ring.
	float turf_lap = (turf_h01 - 0.48) * 0.08;
	float stone_mask = smoothstep(0.04 + turf_lap, 0.28 + turf_lap, t);
	out_contact = smoothstep(-0.046, 0.032, d_in) * (1.0 - stone_mask);

	return vec4(h01, bevel_crest, stone_mask, cell_hash);
}


// Combined scalar height in meters used for analytical central-difference normals.
float eval_surface_height(vec2 xz, float blend_amount) {
	float sdf = eval_patch_sdf(xz);
	float base_mask = eval_base_perimeter_mask(sdf);
	if (base_mask <= 0.0001) {
		return 0.0;
	}

	vec2 turf = eval_painterly_turf(xz);
	float turf_h01 = clamp(turf.x * 0.58 + turf.y * 0.42, 0.0, 1.0);
	float unused_contact = 0.0;
	vec4 cobble = eval_cobble_field(xz, turf_h01, unused_contact);

	float dissolve_h = clamp(max(turf_h01, cobble.x * 1.15), 0.0, 1.0);
	float grass_dissolve = height_blend_mask(
		base_mask,
		dissolve_h,
		height_blend_weight,
		height_blend_width
	) * blend_amount;
	float stone_dissolve = cobble.z * smoothstep(0.06, 0.30, base_mask) * blend_amount;
	float dissolve = max(grass_dissolve, stone_dissolve);

	float height_m = mix(turf_h01 * grass_height_meters, cobble.x * cobble_height_meters, cobble.z);
	return height_m * smoothstep(0.0, 0.45, dissolve);
}


void fragment() {
	vec2 xz = world_pos.xz;
	// Compute screen-space footprint outside any divergent branch.
	float normal_eps = max(0.012, length(fwidth(xz)) * 1.5);

	// Standard 1m / 4m metric studio grid (identical to gym_grid.gdshader).
	vec2 macro_coord = xz / major_spacing;
	vec2 macro_tile = floor(macro_coord);
	float checker = mod(macro_tile.x + macro_tile.y, 2.0);
	vec2 macro_deriv = fwidth(macro_coord);
	float checker_fade = clamp(1.0 - max(macro_deriv.x, macro_deriv.y) * 2.0, 0.0, 1.0);
	vec3 avg_base = mix(base_color_a, base_color_b, 0.5);
	vec3 checker_base = mix(base_color_a, base_color_b, checker);
	vec3 grid_surface = mix(avg_base, checker_base, checker_fade);

	float minor_mask = filtered_grid(xz, minor_spacing, minor_line_width);
	float major_mask = filtered_grid(xz, major_spacing, major_line_width);

	grid_surface = mix(grid_surface, minor_line_color, minor_mask * 0.72);
	grid_surface = mix(grid_surface, major_line_color, major_mask * 0.92);

	vec3 final_albedo = grid_surface;
	float final_roughness = surface_roughness;
	float final_specular = 0.5;
	float final_ao = 1.0;
	float final_ao_light = 0.0;

	if (patch_blend > 0.001) {
		float base_mask = eval_base_perimeter_mask(eval_patch_sdf(xz));
		if (base_mask > 0.0001) {
			vec4 td = vec4(0.0);
			vec3 grass_albedo = eval_karst_turf_albedo_ex(
				xz, grass_color_sunlit, grass_color_mid, grass_color_moss, grass_color_warm_accent, td
			);
			float turf_h01 = clamp(td.x * 0.58 + td.y * 0.42, 0.0, 1.0);

			// Warm worn footpath soil / mossy loam bedding the closely packed threshold cobbles.
			float earth_pattern = smoothstep(0.18, 0.78, 1.0 - td.x * 0.68 - td.y * 0.22);
			float earth_blend = clamp(eval_path_wear(xz) * (0.36 + earth_pattern * 0.48), 0.0, 0.64);
			vec3 loam_albedo = mix(path_earth_deep, path_earth_color, smoothstep(0.25, 0.75, td.w));
			grass_albedo = mix(grass_albedo, loam_albedo, earth_blend);
			float grass_rough = mix(grass_roughness_max, grass_roughness_min, td.z);

			// Scattered sculpted pillowy Karst cobbles.
			float joint_rim = 0.0;
			vec4 cobble = eval_cobble_field(xz, turf_h01, joint_rim);
			vec3 stone_albedo = mix(
				cobble_color_terracotta, cobble_color_sandstone, smoothstep(0.14, 0.66, cobble.w)
			);
			stone_albedo = mix(
				stone_albedo, cobble_color_cream, smoothstep(0.60, 0.92, cobble.w) * 0.78
			);
			stone_albedo *= (1.0 + (td.w - 0.5) * 0.14 + cobble.x * 0.08);
			stone_albedo = mix(
				stone_albedo, cobble_bevel_highlight, clamp(cobble.y * cobble_bevel_highlight_strength, 0.0, 1.0)
			);
			float stone_rough = mix(
				cobble_roughness_max, cobble_roughness_min, clamp(cobble.x * 0.85 + cobble.y * 0.30, 0.0, 1.0)
			);

			vec3 pocket_color = mix(grass_color_moss, path_earth_deep, 0.52);
			vec3 biome_albedo = mix(mix(grass_albedo, pocket_color, joint_rim * 0.44), stone_albedo, cobble.z);
			float biome_rough = mix(grass_rough, stone_rough, cobble.z);
			float biome_spec = mix(grass_specular, cobble_specular, cobble.z);

			// Archway plinth contact grounding and cool-tinted shadow crevices (never black).
			vec2 lp = xz - patch_center;
			float d_plinth = sd_rounded_box(vec2(abs(lp.x) - plinth_offset_x, lp.y), plinth_half_size, 0.04);
			float plinth_ao = mix(1.0, 1.0 - plinth_ao_strength, 1.0 - smoothstep(0.0, 0.38, max(d_plinth, 0.0)));
			float surface_ao = clamp(mix(1.0, 0.88, joint_rim) * plinth_ao, 0.46, 1.0);
			biome_albedo = mix(biome_albedo, crevice_tint, clamp((1.0 - plinth_ao) * crevice_tint_strength, 0.0, 1.0));

			// Feathered multi-scale height-blended dissolve into the metric grid.
			float dissolve_h = clamp(max(turf_h01, cobble.x * 1.15), 0.0, 1.0);
			float grass_patch_mask = height_blend_mask(base_mask, dissolve_h, height_blend_weight, height_blend_width) * patch_blend;
			float patch_mask = max(grass_patch_mask, cobble.z * smoothstep(0.06, 0.30, base_mask) * patch_blend);

			float fringe_mask = grass_patch_mask * (1.0 - smoothstep(0.72, 0.96, grass_patch_mask)) * (1.0 - cobble.z * 0.85);
			vec3 blended_albedo = mix(grid_surface, biome_albedo, patch_mask);
			blended_albedo = mix(blended_albedo, minor_line_color, minor_mask * fringe_mask * grid_fringe_ghost);
			blended_albedo = mix(blended_albedo, major_line_color, major_mask * fringe_mask * (grid_fringe_ghost * 1.25));

			final_albedo = blended_albedo;
			final_roughness = mix(surface_roughness, biome_rough, patch_mask);
			final_specular = mix(0.5, biome_spec, patch_mask);
			final_ao = mix(1.0, mix(1.0, surface_ao, ao_strength), patch_mask);
			final_ao_light = ao_light_affect * patch_mask;

			// Analytical central-difference normal scaled by screen-space pixel footprint.
			float dh_dx = (eval_surface_height(xz + vec2(normal_eps, 0.0), patch_blend) - eval_surface_height(xz - vec2(normal_eps, 0.0), patch_blend)) / (2.0 * normal_eps);
			float dh_dz = (eval_surface_height(xz + vec2(0.0, normal_eps), patch_blend) - eval_surface_height(xz - vec2(0.0, normal_eps), patch_blend)) / (2.0 * normal_eps);
			vec3 world_n = normalize(vec3(-dh_dx * normal_strength, 1.0, -dh_dz * normal_strength));
			NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);
		}
	}

	ALBEDO = clamp(final_albedo, vec3(0.0), vec3(1.0));
	ROUGHNESS = clamp(final_roughness, 0.0, 1.0);
	METALLIC = surface_metallic;
	SPECULAR = final_specular;
	AO = final_ao;
	AO_LIGHT_AFFECT = final_ao_light;
}
