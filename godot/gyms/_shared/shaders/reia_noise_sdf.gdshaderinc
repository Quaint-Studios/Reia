// Reusable pure-ASCII 2D procedural noise, domain-warped SDF, Voronoi cobble,
// and height-blend helpers for stylized lookdev floor shaders.

const mat2 REIA_FBM_ROT = mat2(vec2(0.80, -0.60), vec2(0.60, 0.80));


float hash21(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}


vec2 hash22(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * vec3(0.1031, 0.1030, 0.0973));
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.xx + p3.yz) * p3.zy);
}


float value_noise_2d(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

	float a = hash21(i + vec2(0.0, 0.0));
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));

	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}


float fbm_2d(vec2 p, int octaves) {
	int count = clamp(octaves, 1, 4);
	float sum = 0.0;
	float amp = 0.5;
	float norm = 0.0;
	vec2 q = p;

	for (int i = 0; i < count; i++) {
		sum += amp * value_noise_2d(q);
		norm += amp;
		q = REIA_FBM_ROT * q * 2.03 + vec2(17.3, 9.7);
		amp *= 0.5;
	}

	return sum / max(norm, 0.0001);
}


float smin_poly(float a, float b, float k) {
	float safe_k = max(k, 0.0001);
	float h = clamp(0.5 + 0.5 * (b - a) / safe_k, 0.0, 1.0);
	return mix(b, a, h) - safe_k * h * (1.0 - h);
}


float sd_rounded_box(vec2 p, vec2 half_size, float radius) {
	float r = min(radius, min(half_size.x, half_size.y));
	vec2 q = abs(p) - max(half_size - vec2(r), vec2(0.0));
	return length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r;
}


float sd_ellipse(vec2 p, vec2 radii) {
	vec2 r = max(radii, vec2(0.0001));
	float k0 = length(p / r);
	float k1 = length(p / (r * r));
	if (k0 < 0.0001) {
		return -min(r.x, r.y);
	}
	return k0 * (k0 - 1.0) / max(k1, 0.0001);
}


float sd_warped_rounded_box(
	vec2 p,
	vec2 half_size,
	float radius,
	float warp_freq,
	float warp_amp
) {
	vec2 w = vec2(
		fbm_2d(p * warp_freq + vec2(3.7, 11.3), 2) - 0.5,
		fbm_2d(p * warp_freq + vec2(-14.2, 6.1), 2) - 0.5
	) * (2.0 * warp_amp);
	return sd_rounded_box(p + w, half_size, radius);
}


// Jittered Voronoi cobble evaluator with smooth-min corner rounding.
// Returns vec3(edge_dist, center_dist, cell_hash) and writes the winning
// cell center in cell-space coordinates to out_cell_center.
vec3 voronoi_cobble_ex(
	vec2 p,
	float jitter,
	float corner_roundness,
	out vec2 out_cell_center
) {
	vec2 n = floor(p);
	vec2 f = fract(p);
	float j_clamped = clamp(jitter, 0.0, 0.82);
	float j_margin = 0.5 * (1.0 - j_clamped);

	vec2 best_offset = vec2(0.0);
	vec2 best_r = vec2(0.0);
	vec2 best_cell = n;
	vec2 best_site = n + vec2(0.5);
	float min_d2 = 8.0;

	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			vec2 g = vec2(float(x), float(y));
			vec2 cell = n + g;
			vec2 o = j_margin + hash22(cell) * j_clamped;
			vec2 r = g + o - f;
			float d2 = dot(r, r);
			if (d2 < min_d2) {
				min_d2 = d2;
				best_offset = g;
				best_r = r;
				best_cell = cell;
				best_site = cell + o;
			}
		}
	}

	float edge_dist = 8.0;
	for (int y = -1; y <= 1; y++) {
		for (int x = -1; x <= 1; x++) {
			if (x == 0 && y == 0) {
				continue;
			}
			vec2 g = best_offset + vec2(float(x), float(y));
			vec2 cell = n + g;
			vec2 o = j_margin + hash22(cell) * j_clamped;
			vec2 r = g + o - f;
			vec2 diff = r - best_r;
			float diff_len = length(diff);
			if (diff_len > 0.0001) {
				float d_plane = dot(0.5 * (best_r + r), diff / diff_len);
				edge_dist = smin_poly(edge_dist, d_plane, corner_roundness);
			}
		}
	}

	out_cell_center = best_site;
	return vec3(max(edge_dist, 0.0), sqrt(min_d2), hash21(best_cell));
}


vec3 voronoi_cobble(vec2 p, float jitter) {
	vec2 unused_center = vec2(0.0);
	return voronoi_cobble_ex(p, jitter, 0.12, unused_center);
}


// Modulates a [0, 1] perimeter mask by normalized surface height so raised
// features extend past the perimeter while low hollows recede first.
float height_blend_mask(
	float base_mask,
	float height_val,
	float height_weight,
	float transition_width
) {
	float m = clamp(base_mask, 0.0, 1.0);
	float w = clamp(transition_width, 0.02, 0.92);
	float edge_env = sin(m * 3.14159265);
	float shifted = m + (height_val - 0.45) * height_weight * edge_env;
	return smoothstep(0.5 - w * 0.5, 0.5 + w * 0.5, shifted);
}


// Medium-scale directional painterly turf brushwork (0.22m to 0.45m smooth clumps).
// Returns vec2(brush_tuft_01, broad_turf_cushion_01).
vec2 eval_painterly_turf(vec2 xz) {
	float flow = (fbm_2d(xz * 0.44 + vec2(5.1, -3.7), 2) - 0.5) * 1.15;
	float cs = cos(flow);
	float sn = sin(flow);
	vec2 fp = mat2(vec2(cs, -sn), vec2(sn, cs)) * xz;
	float stroke_a = fbm_2d(fp * vec2(2.6, 4.7) + vec2(7.3, -11.4), 2);
	float stroke_b = fbm_2d((REIA_FBM_ROT * fp) * vec2(3.1, 2.2) + vec2(-13.2, 4.8), 2);
	float brush_tuft = smoothstep(0.30, 0.72, max(stroke_a * 0.92, stroke_b * 0.88));
	float broad = fbm_2d(xz * 0.54 + vec2(4.2, -7.8), 3);
	float pockets = fbm_2d(xz * 1.48 + vec2(-12.4, 5.6), 2);
	return vec2(brush_tuft, smoothstep(0.24, 0.76, broad * 0.55 + pockets * 0.45));
}


// Shared world-XZ Karst meadow turf albedo evaluated identically by floor and 3D grass roots.
// Writes vec4(brush_tuft, turf_cushion, sun_factor, grass_wave_b) to out_turf_data.
vec3 eval_karst_turf_albedo_ex(
	vec2 xz, vec3 sunlit_col, vec3 mid_col, vec3 moss_col, vec3 warm_col, out vec4 out_turf_data
) {
	float wave_a = fbm_2d(xz * 0.44 + vec2(2.3, -4.1), 3);
	float wave_b = fbm_2d(xz * 0.96 + vec2(-9.7, 6.4), 2);
	vec2 turf = eval_painterly_turf(xz);
	float sun_pool = smoothstep(0.26, 0.74, wave_a);
	float sun_factor = clamp(sun_pool * 0.52 + turf.x * 0.48, 0.0, 1.0);
	float moss_factor = 1.0 - smoothstep(0.18, 0.62, turf.y * 0.58 + turf.x * 0.42);
	float warm_accent = smoothstep(0.46, 0.84, wave_b) * turf.x * (0.25 + 0.75 * sun_pool) * 0.44;
	vec3 col = mix(mix(mid_col, sunlit_col, sun_factor), moss_col, moss_factor * 0.86);
	out_turf_data = vec4(turf.x, turf.y, sun_factor, wave_b);
	return mix(col, warm_col, warm_accent);
}


vec3 eval_karst_turf_albedo(vec2 xz, vec3 sunlit_col, vec3 mid_col, vec3 moss_col, vec3 warm_col) {
	vec4 unused_data = vec4(0.0);
	return eval_karst_turf_albedo_ex(xz, sunlit_col, mid_col, moss_col, warm_col, unused_data);
}
