class_name GymArchwayMeshBuilder
extends RefCounted

## Procedural sculpted Karst Haven masonry archway mesh and compound collision builder.
## Pivot sits at bottom-center (0, 0, 0) facing +Z, preserving an unobstructed
## semicircular clear opening (default 1.60m W x 2.40m H).
const BEVEL_KIT := preload("res://gyms/_shared/kits/gym_bevel_mesh_kit.gd")

const SURFACE_MASONRY: int = 0
const SURFACE_TRIM: int = 1

const DEFAULT_CLEAR_WIDTH: float = 1.6
const DEFAULT_CLEAR_HEIGHT: float = 2.4
const DEFAULT_DEPTH: float = 0.42
const DEFAULT_PIER_WIDTH: float = 0.40
const DEFAULT_VOUSSOIR_COUNT: int = 9
const DEFAULT_BEVEL_SIZE: float = 0.025
const DEFAULT_SEED_VALUE: int = 17

const PLINTH_HEIGHT: float = 0.22
const PLINTH_OUTER_EXTRA: float = 0.060
const PLINTH_DEPTH_EXTRA: float = 0.080
const PLINTH_BATTER: float = 0.018

const IMPOST_TRIM_HEIGHT: float = 0.054
const IMPOST_CAP_HEIGHT: float = 0.072
const IMPOST_TRIM_OUTER_EXTRA: float = 0.024
const IMPOST_TRIM_DEPTH_EXTRA: float = 0.036
const IMPOST_CAP_OUTER_EXTRA: float = 0.058
const IMPOST_CAP_DEPTH_EXTRA: float = 0.084
const IMPOST_CAP_FLARE: float = 0.016

const SEAM_OVERLAP: float = 0.002
const ANGLE_SEAM_OVERLAP: float = 0.003
const KEYSTONE_EXTRA_OUT: float = 0.110
const KEYSTONE_EXTRA_DEPTH: float = 0.080
const KEYSTONE_ANGLE_WEIGHT: float = 1.24

const CROWN_BAND_THICKNESS: float = 0.058
const CROWN_BAND_DEPTH_EXTRA: float = 0.052
const CROWN_CAP_THICKNESS: float = 0.052
const CROWN_CAP_DEPTH_EXTRA: float = 0.034
const CROWN_FLANK_SEGMENTS: int = 3

const LEFT_JAMB_RATIOS: PackedFloat32Array = [0.27, 0.23, 0.27, 0.23]
const RIGHT_JAMB_RATIOS: PackedFloat32Array = [0.24, 0.27, 0.22, 0.27]

var clear_width: float = DEFAULT_CLEAR_WIDTH
var clear_height: float = DEFAULT_CLEAR_HEIGHT
var depth: float = DEFAULT_DEPTH
var pier_width: float = DEFAULT_PIER_WIDTH
var voussoir_count: int = DEFAULT_VOUSSOIR_COUNT
var bevel_size: float = DEFAULT_BEVEL_SIZE
var seed_value: int = DEFAULT_SEED_VALUE


static func _make_tapered_pier_corners(
	x_min_bot: float,
	x_max_bot: float,
	x_min_top: float,
	x_max_top: float,
	y_bot: float,
	y_top: float,
	hz_bot: float,
	hz_top: float,
) -> PackedVector3Array:
	var corners: PackedVector3Array = PackedVector3Array()
	var _err: int = corners.resize(8)
	corners[0] = Vector3(x_min_bot, y_bot, -hz_bot)
	corners[1] = Vector3(x_max_bot, y_bot, -hz_bot)
	corners[2] = Vector3(x_min_top, y_top, -hz_top)
	corners[3] = Vector3(x_max_top, y_top, -hz_top)
	corners[4] = Vector3(x_min_bot, y_bot, hz_bot)
	corners[5] = Vector3(x_max_bot, y_bot, hz_bot)
	corners[6] = Vector3(x_min_top, y_top, hz_top)
	corners[7] = Vector3(x_max_top, y_top, hz_top)
	return corners


## Builds a right-handed tapered radial arch wedge whose inner flat face lies strictly
## on the tangent line at t_mid at distance r_in_tangent from (0, spring_y).
static func _make_radial_wedge_corners(
	spring_y: float,
	t0: float,
	t1: float,
	t_mid: float,
	r_in_tangent: float,
	r_out_tangent: float,
	half_z: float,
) -> PackedVector3Array:
	var cos_d0: float = maxf(cos(t0 - t_mid), 0.25)
	var cos_d1: float = maxf(cos(t1 - t_mid), 0.25)
	var r_in_0: float = r_in_tangent / cos_d0
	var r_in_1: float = r_in_tangent / cos_d1
	var r_out_0: float = r_out_tangent / cos_d0
	var r_out_1: float = r_out_tangent / cos_d1

	var p_in_0: Vector2 = Vector2(cos(t0) * r_in_0, spring_y + sin(t0) * r_in_0)
	var p_in_1: Vector2 = Vector2(cos(t1) * r_in_1, spring_y + sin(t1) * r_in_1)
	var p_out_0: Vector2 = Vector2(cos(t0) * r_out_0, spring_y + sin(t0) * r_out_0)
	var p_out_1: Vector2 = Vector2(cos(t1) * r_out_1, spring_y + sin(t1) * r_out_1)

	# Local -X = t1 (CCW), local +X = t0 (CW), local -Y = intrados, local +Y = extrados.
	var corners: PackedVector3Array = PackedVector3Array()
	var _err: int = corners.resize(8)
	corners[0] = Vector3(p_in_1.x, p_in_1.y, -half_z)
	corners[1] = Vector3(p_in_0.x, p_in_0.y, -half_z)
	corners[2] = Vector3(p_out_1.x, p_out_1.y, -half_z)
	corners[3] = Vector3(p_out_0.x, p_out_0.y, -half_z)
	corners[4] = Vector3(p_in_1.x, p_in_1.y, half_z)
	corners[5] = Vector3(p_in_0.x, p_in_0.y, half_z)
	corners[6] = Vector3(p_out_1.x, p_out_1.y, half_z)
	corners[7] = Vector3(p_out_0.x, p_out_0.y, half_z)
	return corners


static func _pier_face_ao(
	side: int,
	bottom_ao: float,
	top_ao: float,
	inner_ao: float,
	outer_ao: float,
	front_back_ao: float,
) -> PackedFloat32Array:
	var left_ao: float = outer_ao if side < 0 else inner_ao
	var right_ao: float = inner_ao if side < 0 else outer_ao
	return PackedFloat32Array([left_ao, right_ao, bottom_ao, top_ao, front_back_ao, front_back_ao])


static func _make_tangent_arch_box(
	box_name: String,
	theta: float,
	spring_y: float,
	mid_radius: float,
	box_size: Vector3,
) -> Dictionary:
	var radial: Vector3 = Vector3(cos(theta), sin(theta), 0.0)
	var center: Vector3 = Vector3(0.0, spring_y, 0.0) + radial * mid_radius
	var rot_z: float = theta - PI * 0.5
	return {
		"name": box_name,
		"size": box_size,
		"position": center,
		"rotation": Vector3(0.0, 0.0, rot_z),
	}


func _init(
	p_clear_width: float = DEFAULT_CLEAR_WIDTH,
	p_clear_height: float = DEFAULT_CLEAR_HEIGHT,
	p_depth: float = DEFAULT_DEPTH,
	p_pier_width: float = DEFAULT_PIER_WIDTH,
	p_voussoir_count: int = DEFAULT_VOUSSOIR_COUNT,
	p_bevel_size: float = DEFAULT_BEVEL_SIZE,
	p_seed_value: int = DEFAULT_SEED_VALUE,
) -> void:
	clear_width = p_clear_width
	clear_height = p_clear_height
	depth = p_depth
	pier_width = p_pier_width
	voussoir_count = p_voussoir_count
	bevel_size = p_bevel_size
	seed_value = p_seed_value


## Returns the arch intrados radius (half of the sanitized clear width).
func get_arch_radius() -> float:
	return _safe_clear_width() * 0.5


## Returns the springline Y coordinate where straight jambs transition into the semicircle.
func get_springline_y() -> float:
	return _safe_clear_height() - get_arch_radius()


## Returns the approximate top crown height used to normalize vertical COLOR.g gradients.
func get_total_height() -> float:
	var r_in: float = get_arch_radius()
	var spring_y: float = get_springline_y()
	var r_out: float = r_in + _safe_pier_width()
	return spring_y + r_out + KEYSTONE_EXTRA_OUT + CROWN_CAP_THICKNESS


## Returns true if a point lies strictly inside the semicircular doorway clear opening.
func is_point_inside_clear_opening(point: Vector3, tolerance: float = 0.0) -> bool:
	var r_in: float = get_arch_radius()
	var spring_y: float = get_springline_y()
	var limit: float = maxf(r_in - tolerance, 0.0)
	if point.y < -tolerance:
		return false
	if point.y < spring_y:
		return absf(point.x) < limit
	var delta: Vector2 = Vector2(point.x, point.y - spring_y)
	return delta.length() < limit


## Builds the 2-surface ArrayMesh (Surface 0 = masonry, Surface 1 = trim/timber accent).
func build_mesh() -> ArrayMesh:
	var r_in: float = get_arch_radius()
	var spring_y: float = get_springline_y()
	var safe_depth: float = _safe_depth()
	var safe_pier: float = _safe_pier_width()
	var safe_bevel: float = _safe_bevel_size()
	var n_voussoirs: int = _safe_voussoir_count()
	var ref_height: float = get_total_height()

	var st_masonry: SurfaceTool = SurfaceTool.new()
	st_masonry.begin(Mesh.PRIMITIVE_TRIANGLES)

	var st_trim: SurfaceTool = SurfaceTool.new()
	st_trim.begin(Mesh.PRIMITIVE_TRIANGLES)

	var block_idx: int = 0
	block_idx = _append_plinths(
		st_masonry,
		r_in,
		safe_pier,
		safe_depth,
		safe_bevel,
		ref_height,
		block_idx,
	)
	block_idx = _append_jamb_courses(
		st_masonry,
		r_in,
		spring_y,
		safe_pier,
		safe_depth,
		safe_bevel,
		ref_height,
		block_idx,
	)
	block_idx = _append_imposts(
		st_masonry,
		st_trim,
		r_in,
		spring_y,
		safe_pier,
		safe_depth,
		safe_bevel,
		ref_height,
		block_idx,
	)
	block_idx = _append_arch_and_trim(
		st_masonry,
		st_trim,
		r_in,
		spring_y,
		safe_pier,
		safe_depth,
		safe_bevel,
		n_voussoirs,
		ref_height,
		block_idx,
	)

	var mesh: ArrayMesh = BEVEL_KIT.commit_surface(st_masonry)
	mesh = BEVEL_KIT.commit_surface(st_trim, mesh)
	mesh.surface_set_name(SURFACE_MASONRY, "KarstMasonry")
	mesh.surface_set_name(SURFACE_TRIM, "KarstTrim")
	return mesh


## Builds 5 unscaled primitive Jolt box collision descriptors guaranteed outside the clear opening.
## Each Dictionary contains keys: "name" (String), "size" (Vector3),
## "position" (Vector3), "rotation" (Vector3).
func build_collision_boxes() -> Array[Dictionary]:
	var r_in: float = get_arch_radius()
	var spring_y: float = get_springline_y()
	var safe_depth: float = _safe_depth()
	var safe_pier: float = _safe_pier_width()

	var boxes: Array[Dictionary] = []

	var pier_size: Vector3 = Vector3(safe_pier, spring_y, safe_depth)
	var pier_center_x: float = r_in + safe_pier * 0.5
	var pier_center_y: float = spring_y * 0.5

	boxes.append(
		{
			"name": "LeftPierCollision",
			"size": pier_size,
			"position": Vector3(-pier_center_x, pier_center_y, 0.0),
			"rotation": Vector3.ZERO,
		}
	)
	boxes.append(
		{
			"name": "RightPierCollision",
			"size": pier_size,
			"position": Vector3(pier_center_x, pier_center_y, 0.0),
			"rotation": Vector3.ZERO,
		}
	)

	# Three tangent arch boxes at 150 deg (left), 90 deg (crown), and 30 deg (right).
	# Every inner face sits strictly on the tangent plane to R_in, guaranteeing zero intrusion.
	var tan_30: float = tan(PI / 6.0)
	var span_half: float = (r_in + safe_pier * 0.25) * tan_30
	var arch_box_size: Vector3 = Vector3(span_half * 2.0, safe_pier, safe_depth)
	var arch_mid_r: float = r_in + safe_pier * 0.5

	boxes.append(
		_make_tangent_arch_box(
			"ArchSpandrelLeft",
			deg_to_rad(150.0),
			spring_y,
			arch_mid_r,
			arch_box_size,
		)
	)
	boxes.append(
		_make_tangent_arch_box("ArchCrown", deg_to_rad(90.0), spring_y, arch_mid_r, arch_box_size)
	)
	boxes.append(
		_make_tangent_arch_box(
			"ArchSpandrelRight",
			deg_to_rad(30.0),
			spring_y,
			arch_mid_r,
			arch_box_size,
		)
	)
	return boxes


func _safe_clear_width() -> float:
	return maxf(clear_width, 0.4)


func _safe_clear_height() -> float:
	var r_in: float = _safe_clear_width() * 0.5
	return maxf(clear_height, r_in + 0.5)


func _safe_depth() -> float:
	return maxf(depth, 0.16)


func _safe_pier_width() -> float:
	return maxf(pier_width, 0.16)


func _safe_bevel_size() -> float:
	return maxf(bevel_size, 0.004)


func _safe_voussoir_count() -> int:
	var clamped: int = maxi(voussoir_count, 3)
	return clamped | 1


func _append_plinths(
	st_masonry: SurfaceTool,
	r_in: float,
	safe_pier: float,
	safe_depth: float,
	safe_bevel: float,
	ref_height: float,
	start_block_idx: int,
) -> int:
	var block_idx: int = start_block_idx
	var plinth_bevel: float = safe_bevel * 1.15
	var y_bot: float = 0.0
	var y_top: float = PLINTH_HEIGHT + SEAM_OVERLAP
	var outer_bot: float = r_in + safe_pier + PLINTH_OUTER_EXTRA
	var outer_top: float = outer_bot - PLINTH_BATTER
	var hz_bot: float = (safe_depth + PLINTH_DEPTH_EXTRA) * 0.5
	var hz_top: float = hz_bot - PLINTH_BATTER * 0.75

	for side: int in [-1, 1]:
		var x_in_bot: float = float(side) * r_in
		var x_out_bot: float = float(side) * outer_bot
		var x_in_top: float = float(side) * r_in
		var x_out_top: float = float(side) * outer_top
		var corners: PackedVector3Array = _make_tapered_pier_corners(
			minf(x_in_bot, x_out_bot),
			maxf(x_in_bot, x_out_bot),
			minf(x_in_top, x_out_top),
			maxf(x_in_top, x_out_top),
			y_bot,
			y_top,
			hz_bot,
			hz_top,
		)
		var face_ao: PackedFloat32Array = _pier_face_ao(side, 0.45, 0.54, 0.82, 0.96, 0.98)
		var b_hash: float = BEVEL_KIT.hash_unit(seed_value, block_idx)
		BEVEL_KIT.add_beveled_prism(st_masonry, corners, plinth_bevel, b_hash, ref_height, face_ao)
		block_idx += 1
	return block_idx


func _append_jamb_courses(
	st_masonry: SurfaceTool,
	r_in: float,
	spring_y: float,
	safe_pier: float,
	safe_depth: float,
	safe_bevel: float,
	ref_height: float,
	start_block_idx: int,
) -> int:
	var block_idx: int = start_block_idx
	var jamb_start_y: float = PLINTH_HEIGHT
	var impost_trim_bot: float = spring_y - IMPOST_CAP_HEIGHT - IMPOST_TRIM_HEIGHT
	var jamb_span: float = maxf(impost_trim_bot - jamb_start_y, 0.2)

	for side: int in [-1, 1]:
		var ratios: PackedFloat32Array = LEFT_JAMB_RATIOS if side < 0 else RIGHT_JAMB_RATIOS
		var cursor_y: float = jamb_start_y
		for course_i: int in range(ratios.size()):
			var h: float = jamb_span * ratios[course_i]
			var y0: float = cursor_y - SEAM_OVERLAP
			var y1: float = cursor_y + h + SEAM_OVERLAP
			cursor_y += h

			var alt: float = 1.0 if ((course_i + (0 if side < 0 else 1)) % 2 == 0) else -1.0
			var jitter_x: float = BEVEL_KIT.hash_signed(seed_value + 31, block_idx) * 0.005
			var jitter_z: float = BEVEL_KIT.hash_signed(seed_value + 73, block_idx) * 0.005
			var inner_relief: float = BEVEL_KIT.hash_unit(seed_value + 109, block_idx) * 0.008

			# Inner face sits at >= r_in so staggered organic relief never intrudes into opening.
			var inner_abs_x: float = r_in + inner_relief
			var outer_abs_x: float = r_in + safe_pier + alt * 0.010 + jitter_x
			var block_depth: float = safe_depth + alt * 0.018 + jitter_z * 2.0
			var z_shift: float = BEVEL_KIT.hash_signed(seed_value + 149, block_idx) * 0.004

			var x_min: float = -outer_abs_x if side < 0 else inner_abs_x
			var x_max: float = -inner_abs_x if side < 0 else outer_abs_x
			var center: Vector3 = Vector3((x_min + x_max) * 0.5, (y0 + y1) * 0.5, z_shift)
			var size: Vector3 = Vector3(x_max - x_min, y1 - y0, block_depth)
			var face_ao: PackedFloat32Array = _pier_face_ao(side, 0.48, 0.52, 0.82, 0.96, 0.98)
			var b_hash: float = BEVEL_KIT.hash_unit(seed_value, block_idx)
			BEVEL_KIT.add_beveled_box(
				st_masonry,
				center,
				size,
				safe_bevel,
				b_hash,
				ref_height,
				face_ao,
			)
			block_idx += 1
	return block_idx


func _append_imposts(
	st_masonry: SurfaceTool,
	st_trim: SurfaceTool,
	r_in: float,
	spring_y: float,
	safe_pier: float,
	safe_depth: float,
	safe_bevel: float,
	ref_height: float,
	start_block_idx: int,
) -> int:
	var block_idx: int = start_block_idx
	var cap_top_y: float = spring_y + SEAM_OVERLAP
	var cap_bot_y: float = spring_y - IMPOST_CAP_HEIGHT
	var trim_bot_y: float = cap_bot_y - IMPOST_TRIM_HEIGHT
	var trim_top_y: float = cap_bot_y + SEAM_OVERLAP

	for side: int in [-1, 1]:
		# Recessed dark-timber impost collar band (Surface 1).
		var trim_outer: float = r_in + safe_pier + IMPOST_TRIM_OUTER_EXTRA
		var trim_x_min: float = -trim_outer if side < 0 else r_in
		var trim_x_max: float = -r_in if side < 0 else trim_outer
		var trim_center: Vector3 = Vector3(
			(trim_x_min + trim_x_max) * 0.5,
			(trim_bot_y + trim_top_y) * 0.5,
			0.0,
		)
		var trim_size: Vector3 = Vector3(
			trim_x_max - trim_x_min,
			trim_top_y - trim_bot_y,
			safe_depth + IMPOST_TRIM_DEPTH_EXTRA,
		)
		var trim_ao: PackedFloat32Array = _pier_face_ao(side, 0.48, 0.46, 0.78, 0.92, 0.95)
		BEVEL_KIT.add_beveled_box(
			st_trim,
			trim_center,
			trim_size,
			safe_bevel * 0.65,
			BEVEL_KIT.hash_unit(seed_value + 211, block_idx),
			ref_height,
			trim_ao,
		)
		block_idx += 1

		# Overhanging flared masonry impost cornice cap at springline (Surface 0).
		var cap_outer_top: float = r_in + safe_pier + IMPOST_CAP_OUTER_EXTRA
		var cap_outer_bot: float = cap_outer_top - IMPOST_CAP_FLARE
		var cap_hz_top: float = (safe_depth + IMPOST_CAP_DEPTH_EXTRA) * 0.5
		var cap_hz_bot: float = cap_hz_top - IMPOST_CAP_FLARE * 0.75
		var x_in: float = float(side) * r_in
		var cap_corners: PackedVector3Array = _make_tapered_pier_corners(
			minf(x_in, float(side) * cap_outer_bot),
			maxf(x_in, float(side) * cap_outer_bot),
			minf(x_in, float(side) * cap_outer_top),
			maxf(x_in, float(side) * cap_outer_top),
			cap_bot_y,
			cap_top_y,
			cap_hz_bot,
			cap_hz_top,
		)
		var cap_ao: PackedFloat32Array = _pier_face_ao(side, 0.48, 0.54, 0.84, 0.98, 1.0)
		BEVEL_KIT.add_beveled_prism(
			st_masonry,
			cap_corners,
			safe_bevel * 0.88,
			BEVEL_KIT.hash_unit(seed_value, block_idx),
			ref_height,
			cap_ao,
		)
		block_idx += 1
	return block_idx


func _append_arch_and_trim(
	st_masonry: SurfaceTool,
	st_trim: SurfaceTool,
	r_in: float,
	spring_y: float,
	safe_pier: float,
	safe_depth: float,
	safe_bevel: float,
	n_voussoirs: int,
	ref_height: float,
	start_block_idx: int,
) -> int:
	var block_idx: int = start_block_idx
	var keystone_idx: int = n_voussoirs >> 1
	var total_weight: float = float(n_voussoirs - 1) + KEYSTONE_ANGLE_WEIGHT
	var regular_step: float = PI / total_weight
	var keystone_step: float = regular_step * KEYSTONE_ANGLE_WEIGHT

	var cursor_angle: float = 0.0
	var ks_theta_0: float = 0.0
	var ks_theta_1: float = 0.0
	var ks_r_out: float = r_in + safe_pier + KEYSTONE_EXTRA_OUT
	var ks_depth: float = safe_depth + KEYSTONE_EXTRA_DEPTH

	for i: int in range(n_voussoirs):
		var is_keystone: bool = (i == keystone_idx)
		var span: float = keystone_step if is_keystone else regular_step
		var raw_t0: float = cursor_angle
		var raw_t1: float = cursor_angle + span
		cursor_angle = raw_t1

		var t0: float = maxf(raw_t0 - ANGLE_SEAM_OVERLAP, 0.0)
		var t1: float = minf(raw_t1 + ANGLE_SEAM_OVERLAP, PI)
		var t_mid: float = (raw_t0 + raw_t1) * 0.5
		var uv_up: Vector3 = Vector3(cos(t_mid), sin(t_mid), 0.0)

		var block_r_in: float = r_in
		var block_r_out: float = r_in + safe_pier
		var block_depth: float = safe_depth
		var block_bevel: float = safe_bevel
		var face_ao: PackedFloat32Array = PackedFloat32Array([0.50, 0.50, 0.80, 0.98, 0.98, 1.0])

		if is_keystone:
			ks_theta_0 = raw_t0
			ks_theta_1 = raw_t1
			block_r_in = r_in
			block_r_out = ks_r_out
			block_depth = ks_depth
			block_bevel = safe_bevel * 1.22
			face_ao = PackedFloat32Array([0.54, 0.54, 0.84, 1.0, 1.0, 1.0])
		else:
			var alt: float = 1.0 if (i % 2 == 0) else -1.0
			var jitter_r: float = BEVEL_KIT.hash_signed(seed_value + 307, block_idx) * 0.007
			var jitter_d: float = BEVEL_KIT.hash_signed(seed_value + 353, block_idx) * 0.005
			block_r_in = r_in + (0.0 if alt > 0.0 else 0.005)
			block_r_out = r_in + safe_pier + (0.028 if alt > 0.0 else -0.010) + jitter_r
			block_depth = safe_depth + alt * 0.016 + jitter_d * 2.0

		var corners: PackedVector3Array = _make_radial_wedge_corners(
			spring_y,
			t0,
			t1,
			t_mid,
			block_r_in,
			block_r_out,
			block_depth * 0.5,
		)
		var b_hash: float = BEVEL_KIT.hash_unit(seed_value, block_idx)
		BEVEL_KIT.add_beveled_prism(
			st_masonry,
			corners,
			block_bevel,
			b_hash,
			ref_height,
			face_ao,
			BEVEL_KIT.DEFAULT_RADIAL_SOFTNESS,
			BEVEL_KIT.DEFAULT_UV_SCALE,
			uv_up,
		)
		block_idx += 1

	# Sculpted dark-timber hood-mold crown band (Surface 1): 3 right + 3 left + 1 keystone cap.
	var crown_r_in: float = r_in + safe_pier - 0.008
	var crown_r_out: float = r_in + safe_pier + CROWN_BAND_THICKNESS
	var crown_hz: float = (safe_depth + CROWN_BAND_DEPTH_EXTRA) * 0.5
	var crown_bevel: float = safe_bevel * 0.72
	var crown_ao: PackedFloat32Array = PackedFloat32Array([0.52, 0.52, 0.50, 0.98, 0.94, 0.98])

	block_idx = _append_crown_arc(
		st_trim,
		spring_y,
		0.0,
		ks_theta_0,
		CROWN_FLANK_SEGMENTS,
		crown_r_in,
		crown_r_out,
		crown_hz,
		crown_bevel,
		crown_ao,
		ref_height,
		block_idx,
	)
	block_idx = _append_crown_arc(
		st_trim,
		spring_y,
		ks_theta_1,
		PI,
		CROWN_FLANK_SEGMENTS,
		crown_r_in,
		crown_r_out,
		crown_hz,
		crown_bevel,
		crown_ao,
		ref_height,
		block_idx,
	)

	# Proud dark-timber cap crowning the keystone (Surface 1).
	var cap_t0: float = ks_theta_0 - 0.018
	var cap_t1: float = ks_theta_1 + 0.018
	var cap_corners: PackedVector3Array = _make_radial_wedge_corners(
		spring_y,
		cap_t0,
		cap_t1,
		PI * 0.5,
		ks_r_out - 0.008,
		ks_r_out + CROWN_CAP_THICKNESS,
		(ks_depth + CROWN_CAP_DEPTH_EXTRA) * 0.5,
	)
	BEVEL_KIT.add_beveled_prism(
		st_trim,
		cap_corners,
		crown_bevel,
		BEVEL_KIT.hash_unit(seed_value + 503, block_idx),
		ref_height,
		crown_ao,
		BEVEL_KIT.DEFAULT_RADIAL_SOFTNESS,
		BEVEL_KIT.DEFAULT_UV_SCALE,
		Vector3.UP,
	)
	block_idx += 1

	# Four-pointed diamond relief emblem on both front (+Z) and back (-Z) faces of keystone.
	var emblem_y: float = spring_y + (r_in + ks_r_out) * 0.5
	var emblem_rx: float = minf(safe_pier * 0.22, 0.095)
	var emblem_ry: float = minf((ks_r_out - r_in) * 0.24, 0.125)
	var emblem_z: float = ks_depth * 0.5 - SEAM_OVERLAP
	var emblem_hash: float = BEVEL_KIT.hash_unit(seed_value + 601, block_idx)

	var front_xform: Transform3D = Transform3D(Basis.IDENTITY, Vector3(0.0, emblem_y, emblem_z))
	BEVEL_KIT.add_four_point_emblem(
		st_trim,
		front_xform,
		emblem_rx,
		emblem_ry,
		0.012,
		0.024,
		0.36,
		emblem_hash,
		ref_height,
	)
	var back_basis: Basis = Basis(Vector3.UP, PI)
	var back_xform: Transform3D = Transform3D(back_basis, Vector3(0.0, emblem_y, -emblem_z))
	BEVEL_KIT.add_four_point_emblem(
		st_trim,
		back_xform,
		emblem_rx,
		emblem_ry,
		0.012,
		0.024,
		0.36,
		emblem_hash,
		ref_height,
	)
	block_idx += 1
	return block_idx


func _append_crown_arc(
	st_trim: SurfaceTool,
	spring_y: float,
	angle_start: float,
	angle_end: float,
	segments: int,
	r_in_band: float,
	r_out_band: float,
	half_z: float,
	band_bevel: float,
	face_ao: PackedFloat32Array,
	ref_height: float,
	start_block_idx: int,
) -> int:
	var block_idx: int = start_block_idx
	var step: float = (angle_end - angle_start) / float(segments)
	for i: int in range(segments):
		var raw_t0: float = angle_start + float(i) * step
		var raw_t1: float = raw_t0 + step
		var t0: float = maxf(raw_t0 - ANGLE_SEAM_OVERLAP, 0.0)
		var t1: float = minf(raw_t1 + ANGLE_SEAM_OVERLAP, PI)
		var t_mid: float = (raw_t0 + raw_t1) * 0.5
		var uv_up: Vector3 = Vector3(cos(t_mid), sin(t_mid), 0.0)
		var corners: PackedVector3Array = _make_radial_wedge_corners(
			spring_y,
			t0,
			t1,
			t_mid,
			r_in_band,
			r_out_band,
			half_z,
		)
		BEVEL_KIT.add_beveled_prism(
			st_trim,
			corners,
			band_bevel,
			BEVEL_KIT.hash_unit(seed_value + 401, block_idx),
			ref_height,
			face_ao,
			BEVEL_KIT.DEFAULT_RADIAL_SOFTNESS,
			BEVEL_KIT.DEFAULT_UV_SCALE,
			uv_up,
		)
		block_idx += 1
	return block_idx
