shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Stylized Forward+ PBR surface shader for sculpted Karst/Liora architecture.
// Consumes canonical linear 4-channel vertex color masks (COLOR):
//   R = crevice/contact AO (0.45..0.55 seams -> 1.0 open face)
//   G = local vertical height gradient (0.0 base -> 1.0 crown)
//   B = convex bevel crest mask (0.0 flat face -> 1.0 chamfer edge)
//   A = deterministic per-block warmth/value hash (0.0..1.0)

uniform vec3 base_color_bottom : source_color = vec3(0.56, 0.37, 0.28);
uniform vec3 base_color_top : source_color = vec3(0.84, 0.72, 0.56);
uniform float height_gradient_min : hint_range(0.0, 1.0) = 0.0;
uniform float height_gradient_max : hint_range(0.0, 1.0) = 1.0;

uniform vec3 crevice_tint : source_color = vec3(0.32, 0.30, 0.44);
uniform float crevice_tint_strength : hint_range(0.0, 1.5) = 0.85;
uniform float ao_strength : hint_range(0.0, 1.0) = 0.75;
uniform float ao_light_affect : hint_range(0.0, 1.0) = 0.25;

uniform vec3 bevel_highlight_color : source_color = vec3(0.95, 0.89, 0.77);
uniform float bevel_highlight_strength : hint_range(0.0, 0.4) = 0.16;
uniform float bevel_roughness_delta : hint_range(0.0, 0.25) = 0.06;

uniform float variation_strength : hint_range(0.0, 0.2) = 0.05;

uniform float painterly_wavelength : hint_range(0.5, 2.5) = 1.25;
uniform float painterly_value_strength : hint_range(0.0, 0.1) = 0.03;
uniform float painterly_roughness_strength : hint_range(0.0, 0.15) = 0.05;

uniform float base_roughness : hint_range(0.0, 1.0) = 0.78;
uniform float roughness_min : hint_range(0.0, 1.0) = 0.68;
uniform float roughness_max : hint_range(0.0, 1.0) = 0.88;
uniform float metallic_value : hint_range(0.0, 1.0) = 0.0;
uniform float specular_value : hint_range(0.0, 1.0) = 0.40;

uniform bool use_vertex_masks = true;
uniform bool use_orm_texture = false;
uniform sampler2D orm_texture : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform float orm_uv_scale : hint_range(0.1, 16.0) = 1.0;

varying vec3 v_world_pos;


float hash31(vec3 p) {
	vec3 q = fract(p * 0.1031);
	q += dot(q, q.yzx + 33.33);
	return fract((q.x + q.y) * q.z);
}


float value_noise_3d(vec3 p) {
	vec3 i = floor(p);
	vec3 f = fract(p);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);

	float n000 = hash31(i + vec3(0.0, 0.0, 0.0));
	float n100 = hash31(i + vec3(1.0, 0.0, 0.0));
	float n010 = hash31(i + vec3(0.0, 1.0, 0.0));
	float n110 = hash31(i + vec3(1.0, 1.0, 0.0));
	float n001 = hash31(i + vec3(0.0, 0.0, 1.0));
	float n101 = hash31(i + vec3(1.0, 0.0, 1.0));
	float n011 = hash31(i + vec3(0.0, 1.0, 1.0));
	float n111 = hash31(i + vec3(1.0, 1.0, 1.0));

	float nx00 = mix(n000, n100, u.x);
	float nx10 = mix(n010, n110, u.x);
	float nx01 = mix(n001, n101, u.x);
	float nx11 = mix(n011, n111, u.x);
	float nxy0 = mix(nx00, nx10, u.y);
	float nxy1 = mix(nx01, nx11, u.y);
	return mix(nxy0, nxy1, u.z);
}


float painterly_fbm_2oct(vec3 world_pos, float wavelength) {
	float inv_wave = 1.0 / max(wavelength, 0.5);
	float oct1 = value_noise_3d(world_pos * inv_wave);
	float oct2 = value_noise_3d(world_pos * (inv_wave * 2.05) + vec3(17.3, 9.1, 23.7));
	return oct1 * 0.68 + oct2 * 0.32;
}


void vertex() {
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}


void fragment() {
	vec4 masks = use_vertex_masks ? clamp(COLOR, vec4(0.0), vec4(1.0)) : vec4(1.0, 0.5, 0.0, 0.5);

	float ao_mask = masks.r;
	float height_mask = masks.g;
	float bevel_mask = masks.b;
	float block_signed = (masks.a - 0.5) * 2.0;

	// Vertical height gradient from grounded base to sunlit crown.
	float grad_hi = max(height_gradient_max, height_gradient_min + 0.001);
	float height_t = smoothstep(height_gradient_min, grad_hi, height_mask);
	vec3 albedo = mix(base_color_bottom, base_color_top, height_t);

	// Per-block warm/cool hue and value variation.
	vec3 block_hue_tilt = vec3(1.0, 0.35, -0.65) * (block_signed * variation_strength * 0.75);
	vec3 block_scale = vec3(1.0 + block_signed * variation_strength) + block_hue_tilt;
	albedo *= max(block_scale, vec3(0.0));

	// Low-frequency world-space painterly breakup (0.5m to 1.5m band).
	float painterly_signed = (painterly_fbm_2oct(v_world_pos, painterly_wavelength) - 0.5) * 2.0;
	albedo *= (1.0 + painterly_signed * (painterly_value_strength * 2.0));

	// Convex bevel edge catchlight.
	albedo = mix(albedo, bevel_highlight_color, clamp(bevel_mask * bevel_highlight_strength, 0.0, 1.0));

	// Cool color-tinted crevice blending (never black).
	float crevice_weight = clamp((1.0 - ao_mask) * crevice_tint_strength, 0.0, 1.0);
	albedo = mix(albedo, crevice_tint, crevice_weight);

	// Optional packed ORM texture (R=Occlusion, G=Roughness, B=Metallic).
	float orm_ao = 1.0;
	float surface_roughness = base_roughness;
	float surface_metallic = metallic_value;
	if (use_orm_texture) {
		vec3 orm = texture(orm_texture, UV * orm_uv_scale).rgb;
		orm_ao = orm.r;
		surface_roughness = orm.g;
		surface_metallic = orm.b;
	}

	surface_roughness += painterly_signed * painterly_roughness_strength;
	surface_roughness -= bevel_mask * bevel_roughness_delta;

	ALBEDO = clamp(albedo, vec3(0.0), vec3(1.0));
	ROUGHNESS = clamp(surface_roughness, roughness_min, roughness_max);
	METALLIC = clamp(surface_metallic, 0.0, 1.0);
	SPECULAR = specular_value;
	AO = mix(1.0, clamp(ao_mask * orm_ao, 0.0, 1.0), ao_strength);
	AO_LIGHT_AFFECT = ao_light_affect;
}
