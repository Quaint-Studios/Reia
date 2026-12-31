class_name GymBevelMeshKit
extends RefCounted

## Deterministic stylized beveled geometry kit for procedural gym architecture.
## Builds 1-segment chamfered convex hexahedra and four-pointed relief emblems
## with analytical face-area-weighted normals (FWN), canonical linear 4-channel
## vertex colors (R=AO, G=height, B=bevel crest, A=block hash), and isometric UVs.
const FACE_LEFT: int = 0
const FACE_RIGHT: int = 1
const FACE_BOTTOM: int = 2
const FACE_TOP: int = 3
const FACE_BACK: int = 4
const FACE_FRONT: int = 5

const MAX_BEVEL_EDGE_RATIO: float = 0.35
const MIN_BEVEL_SIZE: float = 0.0005
const MIN_EDGE_LENGTH: float = 0.0002
const FWN_AREA_EXPONENT: float = 1.5
const DEFAULT_RADIAL_SOFTNESS: float = 0.12
const DEFAULT_UV_SCALE: float = 1.0
const EDGE_BEVEL_CREST_MASK: float = 0.85
const CORNER_BEVEL_CREST_MASK: float = 1.0

const DEFAULT_FACE_AO: PackedFloat32Array = [0.92, 0.92, 0.50, 0.98, 0.96, 1.0]

# Six main faces in outward Godot CW winding: stride 6 [c0, c1, c2, c3, axis, face_id].
const MAIN_FACES: PackedInt32Array = [
	0,
	2,
	6,
	4,
	0,
	FACE_LEFT,
	5,
	7,
	3,
	1,
	0,
	FACE_RIGHT,
	0,
	4,
	5,
	1,
	1,
	FACE_BOTTOM,
	6,
	2,
	3,
	7,
	1,
	FACE_TOP,
	1,
	3,
	2,
	0,
	2,
	FACE_BACK,
	4,
	6,
	7,
	5,
	2,
	FACE_FRONT,
]

# Twelve edge bevel quads in outward CW winding: stride 8 [c0, a0, c1, a1, c2, a2, c3, a3].
const EDGE_BEVELS: PackedInt32Array = [
	7,
	2,
	6,
	2,
	6,
	1,
	7,
	1,
	4,
	2,
	5,
	2,
	5,
	1,
	4,
	1,
	6,
	2,
	4,
	2,
	4,
	0,
	6,
	0,
	5,
	2,
	7,
	2,
	7,
	0,
	5,
	0,
	2,
	2,
	3,
	2,
	3,
	1,
	2,
	1,
	1,
	2,
	0,
	2,
	0,
	1,
	1,
	1,
	0,
	2,
	2,
	2,
	2,
	0,
	0,
	0,
	3,
	2,
	1,
	2,
	1,
	0,
	3,
	0,
	2,
	1,
	6,
	1,
	6,
	0,
	2,
	0,
	7,
	1,
	3,
	1,
	3,
	0,
	7,
	0,
	4,
	1,
	0,
	1,
	0,
	0,
	4,
	0,
	1,
	1,
	5,
	1,
	5,
	0,
	1,
	0,
]

# Eight corner bevel triangles in outward CW winding: stride 4 [corner, axis0, axis1, axis2].
const CORNER_BEVELS: PackedInt32Array = [
	0,
	0,
	1,
	2,
	1,
	0,
	2,
	1,
	2,
	0,
	2,
	1,
	3,
	0,
	1,
	2,
	4,
	0,
	2,
	1,
	5,
	0,
	1,
	2,
	6,
	0,
	1,
	2,
	7,
	0,
	2,
	1,
]


## Returns a deterministic float in [0.0, 1.0] from an integer seed and block index.
static func hash_unit(seed_value: int, index: int) -> float:
	var h: int = (seed_value * 374761393 + index * 668265263) & 0x7fffffff
	h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff
	h = h ^ (h >> 16)
	return float(h & 0x00ffffff) / float(0x00ffffff)


## Returns a deterministic signed float in [-1.0, 1.0] from an integer seed and index.
static func hash_signed(seed_value: int, index: int) -> float:
	return hash_unit(seed_value, index) * 2.0 - 1.0


## Builds canonical 8-corner array for an axis-aligned box:
## bit 0 (+1) = +X, bit 1 (+2) = +Y, bit 2 (+4) = +Z.
static func make_box_corners(center: Vector3, size: Vector3) -> PackedVector3Array:
	var hx: float = absf(size.x) * 0.5
	var hy: float = absf(size.y) * 0.5
	var hz: float = absf(size.z) * 0.5
	var corners: PackedVector3Array = PackedVector3Array()
	var _err: int = corners.resize(8)
	corners[0] = center + Vector3(-hx, -hy, -hz)
	corners[1] = center + Vector3(hx, -hy, -hz)
	corners[2] = center + Vector3(-hx, hy, -hz)
	corners[3] = center + Vector3(hx, hy, -hz)
	corners[4] = center + Vector3(-hx, -hy, hz)
	corners[5] = center + Vector3(hx, -hy, hz)
	corners[6] = center + Vector3(-hx, hy, hz)
	corners[7] = center + Vector3(hx, hy, hz)
	return corners


## Appends an axis-aligned beveled box to an active PRIMITIVE_TRIANGLES SurfaceTool.
static func add_beveled_box(
	st: SurfaceTool,
	center: Vector3,
	size: Vector3,
	bevel_size: float = 0.025,
	block_hash: float = 0.5,
	reference_height: float = 2.8,
	face_ao: PackedFloat32Array = DEFAULT_FACE_AO,
	radial_softness: float = DEFAULT_RADIAL_SOFTNESS,
	uv_scale: float = DEFAULT_UV_SCALE,
) -> void:
	var corners: PackedVector3Array = make_box_corners(center, size)
	add_beveled_prism(
		st,
		corners,
		bevel_size,
		block_hash,
		reference_height,
		face_ao,
		radial_softness,
		uv_scale,
		Vector3.UP,
	)


## Appends an arbitrary 8-corner 1-segment chamfered convex hexahedron to SurfaceTool.
## Corner layout: bit 0 = +X, bit 1 = +Y, bit 2 = +Z (right-handed).
## Computes analytical face-area-weighted normals before UV splits and writes
## canonical 4-channel linear COLOR (R=AO, G=height, B=bevel crest, A=block hash).
static func add_beveled_prism(
	st: SurfaceTool,
	corners: PackedVector3Array,
	bevel_size: float = 0.025,
	block_hash: float = 0.5,
	reference_height: float = 2.8,
	face_ao: PackedFloat32Array = DEFAULT_FACE_AO,
	radial_softness: float = DEFAULT_RADIAL_SOFTNESS,
	uv_scale: float = DEFAULT_UV_SCALE,
	uv_up: Vector3 = Vector3.UP,
) -> void:
	assert(corners.size() == 8, "add_beveled_prism requires exactly 8 corners.")
	if corners.size() != 8:
		return

	var safe_ao: PackedFloat32Array = face_ao if face_ao.size() == 6 else DEFAULT_FACE_AO
	var safe_hash: float = clampf(block_hash, 0.0, 1.0)
	var safe_ref_h: float = maxf(reference_height, 0.001)
	var safe_softness: float = clampf(radial_softness, 0.0, 0.5)
	var safe_uv_scale: float = maxf(uv_scale, 0.001)

	var min_edge: float = _compute_min_edge_length(corners)
	if min_edge <= MIN_EDGE_LENGTH:
		return
	var clamped_bevel: float = clampf(
		bevel_size,
		minf(MIN_BEVEL_SIZE, min_edge * MAX_BEVEL_EDGE_RATIO),
		min_edge * MAX_BEVEL_EDGE_RATIO,
	)

	var verts: PackedVector3Array = _build_chamfer_vertices(corners, clamped_bevel)
	var center: Vector3 = _compute_centroid(corners)
	var normals: PackedVector3Array = _compute_fwn_normals(verts, center, safe_softness)
	var vert_ao: PackedFloat32Array = _compute_vertex_ao(safe_ao)

	for f_idx: int in range(6):
		var base: int = f_idx * 6
		var axis: int = MAIN_FACES[base + 4]
		var i0: int = _vid(MAIN_FACES[base], axis)
		var i1: int = _vid(MAIN_FACES[base + 1], axis)
		var i2: int = _vid(MAIN_FACES[base + 2], axis)
		var i3: int = _vid(MAIN_FACES[base + 3], axis)
		var quad_idx: PackedInt32Array = PackedInt32Array([i0, i1, i2, i3])
		_emit_quad(
			st,
			verts,
			normals,
			vert_ao,
			quad_idx,
			0.0,
			safe_hash,
			safe_ref_h,
			safe_uv_scale,
			uv_up,
		)

	for e_idx: int in range(12):
		var base: int = e_idx * 8
		var i0: int = _vid(EDGE_BEVELS[base], EDGE_BEVELS[base + 1])
		var i1: int = _vid(EDGE_BEVELS[base + 2], EDGE_BEVELS[base + 3])
		var i2: int = _vid(EDGE_BEVELS[base + 4], EDGE_BEVELS[base + 5])
		var i3: int = _vid(EDGE_BEVELS[base + 6], EDGE_BEVELS[base + 7])
		var avg_ao: float = (vert_ao[i0] + vert_ao[i1] + vert_ao[i2] + vert_ao[i3]) * 0.25
		var crest_attenuation: float = clampf((avg_ao - 0.50) * 2.5, 0.0, 1.0)
		var crest_mask: float = EDGE_BEVEL_CREST_MASK * crest_attenuation
		var quad_idx: PackedInt32Array = PackedInt32Array([i0, i1, i2, i3])
		_emit_quad(
			st,
			verts,
			normals,
			vert_ao,
			quad_idx,
			crest_mask,
			safe_hash,
			safe_ref_h,
			safe_uv_scale,
			uv_up,
		)

	for c_idx: int in range(8):
		var base: int = c_idx * 4
		var c: int = CORNER_BEVELS[base]
		var i0: int = _vid(c, CORNER_BEVELS[base + 1])
		var i1: int = _vid(c, CORNER_BEVELS[base + 2])
		var i2: int = _vid(c, CORNER_BEVELS[base + 3])
		var avg_ao: float = (vert_ao[i0] + vert_ao[i1] + vert_ao[i2]) / 3.0
		var crest_attenuation: float = clampf((avg_ao - 0.50) * 2.5, 0.0, 1.0)
		var crest_mask: float = CORNER_BEVEL_CREST_MASK * crest_attenuation
		_emit_triangle(
			st,
			verts,
			normals,
			vert_ao,
			i0,
			i1,
			i2,
			crest_mask,
			safe_hash,
			safe_ref_h,
			safe_uv_scale,
			uv_up,
		)


## Appends a sculpted four-pointed diamond relief emblem facing +Z (or rotated via transform).
## Uses 24 triangles with analytical FWN normals, canonical 4-channel COLOR, and isometric UVs.
static func add_four_point_emblem(
	st: SurfaceTool,
	xform: Transform3D,
	radius_x: float = 0.09,
	radius_y: float = 0.12,
	skirt_depth: float = 0.012,
	peak_depth: float = 0.024,
	waist_ratio: float = 0.36,
	block_hash: float = 0.5,
	reference_height: float = 2.8,
	uv_scale: float = DEFAULT_UV_SCALE,
) -> void:
	var rx: float = maxf(radius_x, 0.005)
	var ry: float = maxf(radius_y, 0.005)
	var w_ratio: float = clampf(waist_ratio, 0.18, 0.65)
	var rim_scale: float = 0.78
	var safe_hash: float = clampf(block_hash, 0.0, 1.0)
	var safe_ref_h: float = maxf(reference_height, 0.001)
	var safe_uv_scale: float = maxf(uv_scale, 0.001)

	var ring_xy: PackedVector2Array = PackedVector2Array(
		[
			Vector2(0.0, ry),
			Vector2(rx * w_ratio, ry * w_ratio),
			Vector2(rx, 0.0),
			Vector2(rx * w_ratio, -ry * w_ratio),
			Vector2(0.0, -ry),
			Vector2(-rx * w_ratio, -ry * w_ratio),
			Vector2(-rx, 0.0),
			Vector2(-rx * w_ratio, ry * w_ratio),
		]
	)

	# 0..7 = base ring, 8..15 = raised bevel rim, 16 = center peak.
	var verts: PackedVector3Array = PackedVector3Array()
	var _v_err: int = verts.resize(17)
	var ao_vals: PackedFloat32Array = PackedFloat32Array()
	var _ao_err: int = ao_vals.resize(17)
	var crest_vals: PackedFloat32Array = PackedFloat32Array()
	var _c_err: int = crest_vals.resize(17)

	for i: int in range(8):
		var pt: Vector2 = ring_xy[i]
		verts[i] = xform * Vector3(pt.x, pt.y, 0.0)
		verts[8 + i] = xform * Vector3(pt.x * rim_scale, pt.y * rim_scale, skirt_depth)
		ao_vals[i] = 0.48
		ao_vals[8 + i] = 0.96
		crest_vals[i] = 0.15
		crest_vals[8 + i] = 0.90

	verts[16] = xform * Vector3(0.0, 0.0, peak_depth)
	ao_vals[16] = 1.0
	crest_vals[16] = 1.0

	var accum: PackedVector3Array = PackedVector3Array()
	var _n_err: int = accum.resize(17)
	for i: int in range(17):
		accum[i] = Vector3.ZERO

	for i: int in range(8):
		var next_i: int = (i + 1) % 8
		_accumulate_quad_fwn(accum, verts, i, next_i, 8 + next_i, 8 + i)
		_accumulate_tri_fwn(accum, verts, 16, 8 + i, 8 + next_i)

	var normals: PackedVector3Array = PackedVector3Array()
	var _fn_err: int = normals.resize(17)
	var local_out: Vector3 = (xform.basis * Vector3.BACK).normalized()
	for i: int in range(17):
		var n: Vector3 = accum[i]
		normals[i] = n.normalized() if n.length_squared() > 1e-10 else local_out

	var uv_up: Vector3 = (xform.basis * Vector3.UP).normalized()
	var uv_cfg: Vector4 = Vector4(safe_hash, 0.0, safe_ref_h, safe_uv_scale)
	for i: int in range(8):
		var next_i: int = (i + 1) % 8
		var q_n: Vector3 = (
			(verts[8 + next_i] - verts[i]).cross(verts[next_i] - verts[i])
			+ (verts[8 + i] - verts[i]).cross(verts[8 + next_i] - verts[i])
		)
		_emit_indexed_facet(
			st,
			verts,
			normals,
			ao_vals,
			crest_vals,
			PackedInt32Array([i, next_i, 8 + next_i, i, 8 + next_i, 8 + i]),
			q_n,
			uv_cfg,
			uv_up,
		)
		var t_n: Vector3 = (verts[8 + next_i] - verts[16]).cross(verts[8 + i] - verts[16])
		_emit_indexed_facet(
			st,
			verts,
			normals,
			ao_vals,
			crest_vals,
			PackedInt32Array([16, 8 + i, 8 + next_i]),
			t_n,
			uv_cfg,
			uv_up,
		)


## Appends a beveled N-sided pillowy stone slab (open bottom) with analytical FWN,
## canonical 4-channel linear COLOR, and projected UVs for MikkTSpace tangents.
static func add_beveled_ngon_slab(
	st: SurfaceTool,
	center: Vector3,
	radii: PackedFloat32Array,
	y_bottom: float,
	y_top: float,
	bevel_size: float = 0.032,
	crown_lift: float = 0.008,
	yaw_rad: float = 0.0,
	block_hash: float = 0.5,
	reference_height: float = 0.08,
	uv_scale: float = DEFAULT_UV_SCALE,
) -> void:
	var n: int = radii.size()
	if n < 3:
		return

	var slab_h: float = maxf(y_top - y_bottom, 0.004)
	var bevel_h: float = clampf(bevel_size * 0.58, 0.002, slab_h * 0.62)
	var min_r: float = INF
	for r_val: float in radii:
		min_r = minf(min_r, maxf(r_val, 0.01))
	var bevel_r: float = clampf(bevel_size, 0.002, min_r * 0.45)

	var total_verts: int = n * 3 + 1
	var verts: PackedVector3Array = PackedVector3Array()
	var _v_err: int = verts.resize(total_verts)
	var ao_vals: PackedFloat32Array = PackedFloat32Array()
	var _ao_err: int = ao_vals.resize(total_verts)
	var crest_vals: PackedFloat32Array = PackedFloat32Array()
	var _c_err: int = crest_vals.resize(total_verts)

	for i: int in range(n):
		var theta: float = yaw_rad + TAU * float(i) / float(n)
		var dir_x: float = cos(theta)
		var dir_z: float = sin(theta)
		var r_mid: float = maxf(radii[i], 0.01)
		var r_base: float = r_mid * 1.03
		var r_top: float = maxf(r_mid - bevel_r, r_mid * 0.45)

		verts[i] = Vector3(center.x + dir_x * r_base, y_bottom, center.z + dir_z * r_base)
		verts[n + i] = Vector3(center.x + dir_x * r_mid, y_top - bevel_h, center.z + dir_z * r_mid)
		verts[2 * n + i] = Vector3(center.x + dir_x * r_top, y_top, center.z + dir_z * r_top)

		ao_vals[i] = 0.48
		ao_vals[n + i] = 0.86
		ao_vals[2 * n + i] = 0.98
		crest_vals[i] = 0.0
		crest_vals[n + i] = 0.42
		crest_vals[2 * n + i] = 0.90

	var crown_idx: int = n * 3
	verts[crown_idx] = Vector3(center.x, y_top + maxf(crown_lift, 0.0), center.z)
	ao_vals[crown_idx] = 1.0
	crest_vals[crown_idx] = 0.12

	var mid_center: Vector3 = Vector3(center.x, (y_bottom + y_top) * 0.5, center.z)
	append_three_ring_cap(
		st,
		verts,
		n,
		ao_vals,
		crest_vals,
		block_hash,
		y_bottom,
		reference_height,
		uv_scale,
		Vector3.UP,
		DEFAULT_RADIAL_SOFTNESS,
		mid_center,
	)


## Appends a 3-ring + apex open-bottom N-gon mesh (verts size = 3*n + 1) with FWN normals,
## optional radial softening, canonical 4-channel linear COLOR, and projected UVs.
static func append_three_ring_cap(
	st: SurfaceTool,
	verts: PackedVector3Array,
	n: int,
	ao_vals: PackedFloat32Array,
	crest_vals: PackedFloat32Array,
	block_hash: float,
	y_base: float,
	reference_height: float,
	uv_scale: float,
	uv_up: Vector3,
	radial_softness: float = 0.0,
	radial_center: Vector3 = Vector3.ZERO,
) -> void:
	var total_verts: int = n * 3 + 1
	var crown_idx: int = n * 3
	var safe_hash: float = clampf(block_hash, 0.0, 1.0)
	var safe_ref_h: float = maxf(reference_height, 0.001)
	var safe_uv_scale: float = maxf(uv_scale, 0.001)

	var accum: PackedVector3Array = PackedVector3Array()
	var _a_err: int = accum.resize(total_verts)
	for i: int in range(total_verts):
		accum[i] = Vector3.ZERO

	for i: int in range(n):
		var next_i: int = (i + 1) % n
		_accumulate_quad_fwn(accum, verts, i, next_i, n + next_i, n + i)
		_accumulate_quad_fwn(accum, verts, n + i, n + next_i, 2 * n + next_i, 2 * n + i)
		_accumulate_tri_fwn(accum, verts, crown_idx, 2 * n + i, 2 * n + next_i)

	var normals: PackedVector3Array = PackedVector3Array()
	var _n_err: int = normals.resize(total_verts)
	for i: int in range(total_verts):
		var fwn: Vector3 = (
			accum[i].normalized() if accum[i].length_squared() > 1e-12 else Vector3.UP
		)
		if radial_softness > 0.0:
			var radial: Vector3 = (verts[i] - radial_center).normalized()
			normals[i] = fwn.lerp(radial, radial_softness).normalized()
		else:
			normals[i] = fwn

	var uv_cfg: Vector4 = Vector4(safe_hash, y_base, safe_ref_h, safe_uv_scale)
	for i: int in range(n):
		var next_i: int = (i + 1) % n
		for ring: int in range(2):
			var lo: int = ring * n
			var hi: int = (ring + 1) * n
			var i0: int = lo + i
			var i1: int = lo + next_i
			var i2: int = hi + next_i
			var i3: int = hi + i
			var q_n: Vector3 = (
				(verts[i2] - verts[i0]).cross(verts[i1] - verts[i0])
				+ (verts[i3] - verts[i0]).cross(verts[i2] - verts[i0])
			)
			_emit_indexed_facet(
				st,
				verts,
				normals,
				ao_vals,
				crest_vals,
				PackedInt32Array([i0, i1, i2, i0, i2, i3]),
				q_n,
				uv_cfg,
				uv_up,
			)
		var c1: int = 2 * n + i
		var c2: int = 2 * n + next_i
		var t_n: Vector3 = (verts[c2] - verts[crown_idx]).cross(verts[c1] - verts[crown_idx])
		_emit_indexed_facet(
			st,
			verts,
			normals,
			ao_vals,
			crest_vals,
			PackedInt32Array([crown_idx, c1, c2]),
			t_n,
			uv_cfg,
			uv_up,
		)


## Finalizes a SurfaceTool surface with indexing and MikkTSpace tangents while preserving FWN.
## Never calls SurfaceTool.generate_normals().
static func commit_surface(st: SurfaceTool, target_mesh: ArrayMesh = null) -> ArrayMesh:
	st.index()
	st.generate_tangents()
	return st.commit(target_mesh)


static func _vid(corner: int, axis: int) -> int:
	return corner * 3 + axis


static func _compute_min_edge_length(corners: PackedVector3Array) -> float:
	var min_len: float = INF
	for c: int in range(8):
		if (c & 1) == 0:
			min_len = minf(min_len, corners[c].distance_to(corners[c | 1]))
		if (c & 2) == 0:
			min_len = minf(min_len, corners[c].distance_to(corners[c | 2]))
		if (c & 4) == 0:
			min_len = minf(min_len, corners[c].distance_to(corners[c | 4]))
	return min_len


static func _compute_centroid(corners: PackedVector3Array) -> Vector3:
	var sum: Vector3 = Vector3.ZERO
	for p: Vector3 in corners:
		sum += p
	return sum / float(corners.size())


static func _build_chamfer_vertices(
	corners: PackedVector3Array,
	bevel: float,
) -> PackedVector3Array:
	var verts: PackedVector3Array = PackedVector3Array()
	var _err: int = verts.resize(24)
	for c: int in range(8):
		var origin: Vector3 = corners[c]
		var dir_x: Vector3 = (corners[c ^ 1] - origin).normalized()
		var dir_y: Vector3 = (corners[c ^ 2] - origin).normalized()
		var dir_z: Vector3 = (corners[c ^ 4] - origin).normalized()
		verts[_vid(c, 0)] = origin + (dir_y + dir_z) * bevel
		verts[_vid(c, 1)] = origin + (dir_x + dir_z) * bevel
		verts[_vid(c, 2)] = origin + (dir_x + dir_y) * bevel
	return verts


static func _compute_fwn_normals(
	verts: PackedVector3Array,
	center: Vector3,
	radial_softness: float,
) -> PackedVector3Array:
	var accum: PackedVector3Array = PackedVector3Array()
	var _a_err: int = accum.resize(24)
	for i: int in range(24):
		accum[i] = Vector3.ZERO

	for f_idx: int in range(6):
		var base: int = f_idx * 6
		var axis: int = MAIN_FACES[base + 4]
		_accumulate_quad_fwn(
			accum,
			verts,
			_vid(MAIN_FACES[base], axis),
			_vid(MAIN_FACES[base + 1], axis),
			_vid(MAIN_FACES[base + 2], axis),
			_vid(MAIN_FACES[base + 3], axis),
		)

	for e_idx: int in range(12):
		var base: int = e_idx * 8
		_accumulate_quad_fwn(
			accum,
			verts,
			_vid(EDGE_BEVELS[base], EDGE_BEVELS[base + 1]),
			_vid(EDGE_BEVELS[base + 2], EDGE_BEVELS[base + 3]),
			_vid(EDGE_BEVELS[base + 4], EDGE_BEVELS[base + 5]),
			_vid(EDGE_BEVELS[base + 6], EDGE_BEVELS[base + 7]),
		)

	for c_idx: int in range(8):
		var base: int = c_idx * 4
		var c: int = CORNER_BEVELS[base]
		_accumulate_tri_fwn(
			accum,
			verts,
			_vid(c, CORNER_BEVELS[base + 1]),
			_vid(c, CORNER_BEVELS[base + 2]),
			_vid(c, CORNER_BEVELS[base + 3]),
		)

	var normals: PackedVector3Array = PackedVector3Array()
	var _n_err: int = normals.resize(24)
	for i: int in range(24):
		var radial: Vector3 = (verts[i] - center).normalized()
		var fwn: Vector3 = accum[i].normalized() if accum[i].length_squared() > 1e-12 else radial
		if radial.length_squared() > 1e-12 and radial_softness > 0.0:
			normals[i] = fwn.lerp(radial, radial_softness).normalized()
		else:
			normals[i] = fwn
	return normals


static func _accumulate_quad_fwn(
	accum: PackedVector3Array,
	verts: PackedVector3Array,
	i0: int,
	i1: int,
	i2: int,
	i3: int,
) -> void:
	var p0: Vector3 = verts[i0]
	var cross_a: Vector3 = (verts[i2] - p0).cross(verts[i1] - p0)
	var cross_b: Vector3 = (verts[i3] - p0).cross(verts[i2] - p0)
	var poly_cross: Vector3 = cross_a + cross_b
	var area: float = (cross_a.length() + cross_b.length()) * 0.5
	if area <= 1e-9 or poly_cross.length_squared() <= 1e-16:
		return
	var weighted: Vector3 = poly_cross.normalized() * pow(area, FWN_AREA_EXPONENT)
	accum[i0] += weighted
	accum[i1] += weighted
	accum[i2] += weighted
	accum[i3] += weighted


static func _accumulate_tri_fwn(
	accum: PackedVector3Array,
	verts: PackedVector3Array,
	i0: int,
	i1: int,
	i2: int,
) -> void:
	var p0: Vector3 = verts[i0]
	var cross_vec: Vector3 = (verts[i2] - p0).cross(verts[i1] - p0)
	var area: float = cross_vec.length() * 0.5
	if area <= 1e-9:
		return
	var weighted: Vector3 = cross_vec.normalized() * pow(area, FWN_AREA_EXPONENT)
	accum[i0] += weighted
	accum[i1] += weighted
	accum[i2] += weighted


static func _compute_vertex_ao(face_ao: PackedFloat32Array) -> PackedFloat32Array:
	var vert_ao: PackedFloat32Array = PackedFloat32Array()
	var _err: int = vert_ao.resize(24)
	for c: int in range(8):
		var fx: int = FACE_RIGHT if (c & 1) != 0 else FACE_LEFT
		var fy: int = FACE_TOP if (c & 2) != 0 else FACE_BOTTOM
		var fz: int = FACE_FRONT if (c & 4) != 0 else FACE_BACK
		var ax: float = clampf(face_ao[fx], 0.0, 1.0)
		var ay: float = clampf(face_ao[fy], 0.0, 1.0)
		var az: float = clampf(face_ao[fz], 0.0, 1.0)
		vert_ao[_vid(c, 0)] = lerpf(ax, minf(ay, az), 0.10)
		vert_ao[_vid(c, 1)] = lerpf(ay, minf(ax, az), 0.10)
		vert_ao[_vid(c, 2)] = lerpf(az, minf(ax, ay), 0.10)
	return vert_ao


static func _compute_facet_uv_axes(facet_normal: Vector3, up_hint: Vector3) -> Array[Vector3]:
	var n: Vector3 = facet_normal.normalized()
	var up: Vector3 = up_hint.normalized() if up_hint.length_squared() > 1e-6 else Vector3.UP
	var u_axis: Vector3 = up.cross(n)
	if u_axis.length_squared() < 1e-4:
		var fallback: Vector3 = Vector3.RIGHT if absf(n.x) < 0.85 else Vector3.BACK
		u_axis = fallback.cross(n)
	u_axis = u_axis.normalized()
	var v_axis: Vector3 = n.cross(u_axis).normalized()
	return [u_axis, v_axis]


static func _project_uv(pos: Vector3, u_axis: Vector3, v_axis: Vector3, uv_scale: float) -> Vector2:
	return Vector2(pos.dot(u_axis), -pos.dot(v_axis)) * uv_scale


static func _emit_quad(
	st: SurfaceTool,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	vert_ao: PackedFloat32Array,
	quad_idx: PackedInt32Array,
	crest_mask: float,
	block_hash: float,
	ref_height: float,
	uv_scale: float,
	uv_up: Vector3,
) -> void:
	var i0: int = quad_idx[0]
	var i1: int = quad_idx[1]
	var i2: int = quad_idx[2]
	var i3: int = quad_idx[3]
	var cross_a: Vector3 = (verts[i2] - verts[i0]).cross(verts[i1] - verts[i0])
	var cross_b: Vector3 = (verts[i3] - verts[i0]).cross(verts[i2] - verts[i0])
	var facet_n: Vector3 = cross_a + cross_b
	if facet_n.length_squared() <= 1e-14:
		return
	var axes: Array[Vector3] = _compute_facet_uv_axes(facet_n, uv_up)
	var u_axis: Vector3 = axes[0]
	var v_axis: Vector3 = axes[1]
	var tri_order: PackedInt32Array = PackedInt32Array([i0, i1, i2, i0, i2, i3])
	for idx: int in tri_order:
		var pos: Vector3 = verts[idx]
		var color: Color = Color(
			clampf(vert_ao[idx], 0.0, 1.0),
			clampf(pos.y / ref_height, 0.0, 1.0),
			clampf(crest_mask, 0.0, 1.0),
			block_hash,
		)
		st.set_normal(normals[idx])
		st.set_color(color)
		st.set_uv(_project_uv(pos, u_axis, v_axis, uv_scale))
		st.add_vertex(pos)


static func _emit_triangle(
	st: SurfaceTool,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	vert_ao: PackedFloat32Array,
	i0: int,
	i1: int,
	i2: int,
	crest_mask: float,
	block_hash: float,
	ref_height: float,
	uv_scale: float,
	uv_up: Vector3,
) -> void:
	var facet_n: Vector3 = (verts[i2] - verts[i0]).cross(verts[i1] - verts[i0])
	if facet_n.length_squared() <= 1e-14:
		return
	var axes: Array[Vector3] = _compute_facet_uv_axes(facet_n, uv_up)
	var u_axis: Vector3 = axes[0]
	var v_axis: Vector3 = axes[1]
	var tri_order: PackedInt32Array = PackedInt32Array([i0, i1, i2])
	for idx: int in tri_order:
		var pos: Vector3 = verts[idx]
		var color: Color = Color(
			clampf(vert_ao[idx], 0.0, 1.0),
			clampf(pos.y / ref_height, 0.0, 1.0),
			clampf(crest_mask, 0.0, 1.0),
			block_hash,
		)
		st.set_normal(normals[idx])
		st.set_color(color)
		st.set_uv(_project_uv(pos, u_axis, v_axis, uv_scale))
		st.add_vertex(pos)


static func _emit_indexed_facet(
	st: SurfaceTool,
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	ao_vals: PackedFloat32Array,
	crest_vals: PackedFloat32Array,
	tri_order: PackedInt32Array,
	facet_n: Vector3,
	uv_cfg: Vector4,
	uv_up: Vector3,
) -> void:
	if facet_n.length_squared() <= 1e-14:
		return
	var axes: Array[Vector3] = _compute_facet_uv_axes(facet_n, uv_up)
	for idx: int in tri_order:
		var pos: Vector3 = verts[idx]
		st.set_normal(normals[idx])
		st.set_color(
			Color(
				clampf(ao_vals[idx], 0.0, 1.0),
				clampf((pos.y - uv_cfg.y) / uv_cfg.z, 0.0, 1.0),
				clampf(crest_vals[idx], 0.0, 1.0),
				uv_cfg.x,
			)
		)
		st.set_uv(_project_uv(pos, axes[0], axes[1], uv_cfg.w))
		st.add_vertex(pos)
