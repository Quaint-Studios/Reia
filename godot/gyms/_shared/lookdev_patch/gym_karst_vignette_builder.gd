class_name GymKarstVignetteBuilder
extends RefCounted

## Deterministic procedural builder for the <= 12.0 m^3 Karst Haven 3D environment
## vignette mounted around DoorwayArchway: pillowy mossy boulders, recessed 3D
## stepping stones, 3D curved grass clumps, curated Liora wildflower bouquets,
## a Jadewater ether crystal accent, and primitive sphere colliders.
const BEVEL_KIT := preload("res://gyms/_shared/kits/gym_bevel_mesh_kit.gd")

const DEFAULT_SEED: int = 29
const TARGET_GRASS_CLUMPS: int = 440
const WIND_SWAY_PAD_M: float = 0.04
const STONE_BOTTOM_Y: float = -0.025
const CRYSTAL_ORIGIN: Vector3 = Vector3(-1.08, -0.015, 0.42)
const CRYSTAL_LIGHT_POS: Vector3 = CRYSTAL_ORIGIN + Vector3(0.0, 0.34, 0.0)

# Boulder centers and (rx, ry, rz, yaw) outside doorway opening and >= 0.40m from mannequin.
const BOULDER_CENTERS: Array[Vector3] = [
	Vector3(-1.37, 0.30, -0.58),
	Vector3(-1.39, 0.16, 0.46),
	Vector3(-1.08, 0.08, 0.88),
	Vector3(1.33, 0.22, -0.48),
	Vector3(1.29, 0.12, 0.46),
]
const BOULDER_RADII_YAW: Array[Vector4] = [
	Vector4(0.43, 0.53, 0.42, 0.38),
	Vector4(0.35, 0.27, 0.33, -0.58),
	Vector4(0.26, 0.17, 0.24, 0.82),
	Vector4(0.36, 0.39, 0.35, -0.42),
	Vector4(0.29, 0.20, 0.26, 0.64),
]

# Primitive sphere colliders strictly at |x| - radius >= 1.05: (px, py, pz, radius).
const COLLIDER_IDS: PackedStringArray = ["L1", "L2", "R1"]
const COLLIDER_SPHERES: Array[Vector4] = [
	Vector4(-1.40, 0.36, -0.58, 0.33),
	Vector4(-1.38, 0.18, 0.46, 0.26),
	Vector4(1.36, 0.24, -0.48, 0.28),
]

# Recessed stepping stones along path_x = sin(z * 1.40 + 0.25) * 0.16: (x, z, rx, rz).
const STONE_POS_RAD: Array[Vector4] = [
	Vector4(-0.18, -0.96, 0.18, 0.14),
	Vector4(0.18, -0.74, 0.17, 0.14),
	Vector4(-0.22, -0.46, 0.20, 0.16),
	Vector4(0.20, -0.22, 0.21, 0.17),
	Vector4(-0.20, 0.04, 0.22, 0.17),
	Vector4(0.24, 0.26, 0.20, 0.16),
	Vector4(-0.16, 0.52, 0.22, 0.18),
	Vector4(0.26, 0.76, 0.19, 0.15),
	Vector4(-0.14, 1.00, 0.19, 0.16),
	Vector4(0.16, 1.28, 0.17, 0.14),
]
# Per-stone (sides, y_top, yaw) matching STONE_POS_RAD order.
const STONE_META: Array[Vector3] = [
	Vector3(6.0, 0.028, 0.22),
	Vector3(5.0, 0.032, -0.48),
	Vector3(6.0, 0.036, 0.61),
	Vector3(7.0, 0.038, -0.18),
	Vector3(6.0, 0.040, 0.34),
	Vector3(6.0, 0.038, -0.62),
	Vector3(7.0, 0.036, 0.14),
	Vector3(5.0, 0.032, -0.35),
	Vector3(6.0, 0.030, 0.52),
	Vector3(5.0, 0.027, -0.27),
]

# Six curated wildflower bouquets (56 sprigs): (cx, cz, radius, count) + primary/secondary palettes.
const BOUQUET_LAYOUT: Array[Vector4] = [
	Vector4(-1.14, 0.64, 0.20, 11.0),
	Vector4(-0.82, 0.52, 0.18, 10.0),
	Vector4(-1.04, -0.78, 0.22, 9.0),
	Vector4(0.92, 0.48, 0.20, 10.0),
	Vector4(1.06, 0.84, 0.19, 8.0),
	Vector4(0.94, -0.68, 0.20, 8.0),
]
const BOUQUET_P0: PackedFloat32Array = [0.90, 0.20, 0.90, 0.90, 0.20, 0.55]
const BOUQUET_P1: PackedFloat32Array = [0.55, 0.55, 0.90, 0.20, 0.55, 0.90]

# Four beveled hexagonal spires composing the Jadewater ether crystal cluster.
const SPIRE_OFF_RAD: Array[Vector4] = [
	Vector4(0.0, 0.0, 0.0, 0.056),
	Vector4(-0.048, 0.0, 0.032, 0.042),
	Vector4(0.044, 0.0, 0.026, 0.036),
	Vector4(-0.015, 0.0, -0.042, 0.030),
]
const SPIRE_TILT_H: Array[Vector4] = [
	Vector4(0.08, 0.22, -0.10, 0.36),
	Vector4(0.24, 1.05, 0.22, 0.23),
	Vector4(-0.18, -0.64, -0.26, 0.18),
	Vector4(-0.26, 2.10, 0.14, 0.13),
]

# Twenty icosahedron faces packed 4 per Vector4i as 12-bit (a<<8 | b<<4 | c).
const ICO_PACKED: Array[Vector4i] = [
	Vector4i(0x0b5, 0x051, 0x017, 0x07a),
	Vector4i(0x0ab, 0x159, 0x5b4, 0xba2),
	Vector4i(0xa76, 0x718, 0x394, 0x342),
	Vector4i(0x326, 0x368, 0x389, 0x495),
	Vector4i(0x24b, 0x62a, 0x867, 0x981),
]
const CUSHION_D: PackedFloat32Array = [0.54, 0.68, 0.72, 0.71, 0.72, 0.74]
const CUSHION_K: PackedFloat32Array = [0.15, 0.095, 0.09, 0.09, 0.095, 0.095]

var seed_value: int = DEFAULT_SEED
var _grass_xfs: Array[Transform3D] = []
var _grass_cust: Array[Color] = []


static func _smoothstep(edge0: float, edge1: float, x: float) -> float:
	var t: float = clampf((x - edge0) / maxf(edge1 - edge0, 1e-6), 0.0, 1.0)
	return t * t * (3.0 - 2.0 * t)


static func _organic_noise_3d(d: Vector3, phase: float) -> float:
	var a: float = sin(d.x * 2.1 + phase) * cos(d.y * 1.9 - phase * 0.7)
	var n1: float = a * cos(d.z * 2.2 + phase * 0.5)
	var n2: float = sin((d.x + d.z) * 3.4 - phase * 1.3) * cos((d.y - d.x) * 3.1 + phase)
	return n1 * 0.65 + n2 * 0.35


static func _patch_sdf_approx(xz: Vector2) -> float:
	var q: Vector2 = xz.abs() - Vector2(0.84, 0.64)
	var base_d: float = q.max(Vector2.ZERO).length() + minf(maxf(q.x, q.y), 0.0) - 0.68
	var ft: float = exp(-xz.x * xz.x * 1.35) * _smoothstep(-0.2, 1.2, xz.y) * 0.20
	var bt: float = exp(-xz.x * xz.x * 1.65) * _smoothstep(0.2, -1.0, xz.y) * 0.10
	return base_d - ft - bt + _smoothstep(0.75, 1.60, xz.x) * 0.34


static func _ring_average(pts: PackedVector3Array, ring: PackedInt32Array) -> Vector3:
	var avg: Vector3 = Vector3.ZERO
	for nb: int in ring:
		avg += pts[nb]
	return avg / float(maxi(ring.size(), 1))


static func _v3(n: int) -> PackedVector3Array:
	var arr: PackedVector3Array = PackedVector3Array()
	var _err: int = arr.resize(n)
	return arr


static func _v(st: SurfaceTool, p: Vector3, n: Vector3, col: Color, uv: Vector2) -> void:
	st.set_normal(n)
	st.set_color(col)
	st.set_uv(uv)
	st.add_vertex(p)


static func _commit_named(st: SurfaceTool, surf_name: String, with_tangents: bool) -> ArrayMesh:
	if not with_tangents:
		st.index()
	var mesh: ArrayMesh = BEVEL_KIT.commit_surface(st) if with_tangents else st.commit()
	mesh.surface_set_name(0, surf_name)
	return mesh


func _init(p_seed_value: int = DEFAULT_SEED) -> void:
	seed_value = p_seed_value


## Builds all vignette geometry, MultiMeshes, sphere colliders, and volume metadata.
func build_all() -> VignetteData:
	var data: VignetteData = VignetteData.new()
	data.boulders_mesh = build_boulders_mesh()
	data.stepping_stones_mesh = build_stepping_stones_mesh()
	data.ether_crystal_mesh = build_ether_crystal_mesh()
	data.grass_multimesh = build_grass_multimesh()
	data.wildflower_multimesh = build_wildflower_multimesh()
	data.colliders = build_boulder_colliders()
	data.bounds = compute_vignette_bounds(data)
	data.volume = compute_aabb_volume(data.bounds)
	return data


## Computes exact merged local-space AABB across all meshes and MultiMeshes (with wind padding).
func compute_vignette_bounds(data: VignetteData) -> AABB:
	var merged: AABB = AABB()
	var has_bounds: bool = false
	for m: ArrayMesh in [data.boulders_mesh, data.stepping_stones_mesh, data.ether_crystal_mesh]:
		if m != null:
			merged = m.get_aabb() if not has_bounds else merged.merge(m.get_aabb())
			has_bounds = true
	for mm: MultiMesh in [data.grass_multimesh, data.wildflower_multimesh]:
		if mm != null and mm.instance_count > 0:
			merged = mm.custom_aabb if not has_bounds else merged.merge(mm.custom_aabb)
			has_bounds = true
	return merged


## Computes scalar AABB volume in cubic meters.
func compute_aabb_volume(aabb: AABB) -> float:
	var s: Vector3 = aabb.size
	return maxf(s.x, 0.0) * maxf(s.y, 0.0) * maxf(s.z, 0.0)


## Builds 1 merged ArrayMesh containing 5 pillowy mossy Karst boulders (1,600 tris total).
func build_boulders_mesh() -> ArrayMesh:
	var ico: IcoMesh = _build_subdivided_icosahedron(2)
	var vc: int = ico.verts.size()
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for b_idx: int in range(BOULDER_CENTERS.size()):
		var center: Vector3 = BOULDER_CENTERS[b_idx]
		var ry: Vector4 = BOULDER_RADII_YAW[b_idx]
		var yaw_b: Basis = Basis(Vector3.UP, ry.w)
		var b_hash: float = _h(0, b_idx * 19 + 3)
		var phase: float = _h(71, b_idx) * TAU
		var s1: float = _hs(101, b_idx)
		var s2: float = _hs(137, b_idx)
		var s3: float = _hs(163, b_idx)
		var cn: Array[Vector3] = [
			Vector3.DOWN,
			Vector3(0.32 * s1, 0.88, 0.34 * s2).normalized(),
			Vector3(0.36 * s2, 0.54, 0.76).normalized(),
			Vector3(0.80, 0.46, 0.38 * s3).normalized(),
			Vector3(-0.78, 0.50, -0.36 * s1).normalized(),
			Vector3(0.30 * s3, 0.52, -0.80).normalized(),
		]
		var sculpted: PackedVector3Array = _v3(vc)
		for vi: int in range(vc):
			var d: Vector3 = ico.verts[vi]
			var r: float = 1.0 + _organic_noise_3d(d, phase) * 0.075
			for ci: int in range(6):
				var proj: float = d.dot(cn[ci])
				if proj > 0.14:
					var sk: float = maxf(CUSHION_K[ci], 0.0001)
					var pl: float = CUSHION_D[ci] / proj
					var h: float = clampf(0.5 + 0.5 * (pl - r) / sk, 0.0, 1.0)
					r = lerpf(pl, r, h) - sk * h * (1.0 - h)
			var yt: float = lerpf(1.10, 0.72, _smoothstep(-0.35, 0.85, d.y))
			var lp: Vector3 = Vector3(d.x * ry.x * yt, d.y * ry.y, d.z * ry.z * yt) * r
			var wp: Vector3 = center + yaw_b * lp
			sculpted[vi] = Vector3(wp.x, maxf(wp.y, -0.026), wp.z)
		var smoothed: PackedVector3Array = _v3(vc)
		var y_min: float = INF
		var y_max: float = -INF
		for vi: int in range(vc):
			var p: Vector3 = sculpted[vi].lerp(_ring_average(sculpted, ico.neighbors[vi]), 0.06)
			p.y = maxf(p.y, -0.026)
			smoothed[vi] = p
			y_min = minf(y_min, p.y)
			y_max = maxf(y_max, p.y)
		var accum: PackedVector3Array = _v3(vc)
		for t: int in range(0, ico.indices.size(), 3):
			var i0: int = ico.indices[t]
			var i1: int = ico.indices[t + 1]
			var i2: int = ico.indices[t + 2]
			var cv: Vector3 = (smoothed[i2] - smoothed[i0]).cross(smoothed[i1] - smoothed[i0])
			var area: float = cv.length() * 0.5
			if area > 1e-9:
				var w: Vector3 = cv.normalized() * pow(area, BEVEL_KIT.FWN_AREA_EXPONENT)
				accum[i0] += w
				accum[i1] += w
				accum[i2] += w
		var colors: PackedColorArray = PackedColorArray()
		var uvs: PackedVector2Array = PackedVector2Array()
		var _c_err: int = colors.resize(vc)
		var _u_err: int = uvs.resize(vc)
		var y_span: float = maxf(y_max - y_min, 0.05)
		for vi: int in range(vc):
			var p: Vector3 = smoothed[vi]
			var av: Vector3 = accum[vi]
			var n: Vector3 = (av if av.length_squared() > 1e-12 else p - center).normalized()
			accum[vi] = n
			var d_avg: Vector3 = p - _ring_average(smoothed, ico.neighbors[vi])
			var crest: float = clampf(d_avg.dot(n) * 12.0, 0.0, 1.0)
			var g_ao: float = _smoothstep(-0.02, 0.22, p.y)
			var ao: float = clampf(0.48 + 0.52 * g_ao * (0.76 + 0.24 * maxf(n.y, 0.0)), 0.46, 1.0)
			var h01: float = clampf((p.y - y_min) / y_span, 0.0, 1.0)
			colors[vi] = Color(ao, h01, crest, b_hash)
			uvs[vi] = Vector2((atan2(p.z - center.z, p.x - center.x) / TAU + 0.5) * 2.0, h01)
		for idx: int in ico.indices:
			_v(st, smoothed[idx], accum[idx], colors[idx], uvs[idx])
	return _commit_named(st, "KarstBoulders", true)


## Builds 3 unscaled primitive SphereShape3D descriptors strictly outside the clear opening.
func build_boulder_colliders() -> Array[ColliderSpec]:
	var out: Array[ColliderSpec] = []
	for i: int in range(COLLIDER_SPHERES.size()):
		var s: Vector4 = COLLIDER_SPHERES[i]
		var spec: ColliderSpec = ColliderSpec.new()
		spec.name = "Boulder%sCollision" % COLLIDER_IDS[i]
		spec.position = Vector3(s.x, s.y, s.z)
		spec.radius = s.w
		out.append(spec)
	return out


## Builds 1 merged ArrayMesh containing 10 recessed pillowy 5-to-7 sided 3D stepping stones.
func build_stepping_stones_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for si: int in range(STONE_POS_RAD.size()):
		var pr: Vector4 = STONE_POS_RAD[si]
		var m: Vector3 = STONE_META[si]
		var sides: int = int(m.x)
		var radii: PackedFloat32Array = PackedFloat32Array()
		var _r_err: int = radii.resize(sides)
		for i: int in range(sides):
			var th: float = TAU * float(i) / float(sides)
			var cx: float = cos(th)
			var cz: float = sin(th)
			var denom: float = sqrt(pr.w * pr.w * cx * cx + pr.z * pr.z * cz * cz)
			radii[i] = (pr.z * pr.w / maxf(denom, 0.001)) * (0.90 + _h(313, si * 13 + i) * 0.20)
		var top: float = m.y + 0.006
		BEVEL_KIT.add_beveled_ngon_slab(
			st,
			Vector3(pr.x, 0.0, pr.y),
			radii,
			STONE_BOTTOM_Y,
			top,
			0.032,
			0.011,
			m.z,
			_h(409, si),
			(top - STONE_BOTTOM_Y) + 0.012,
			1.5,
		)
	return _commit_named(st, "KarstSteppingStones", true)


## Builds 1 beveled Jadewater ether crystal cluster mesh nestled between L2 and the left plinth.
func build_ether_crystal_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var r_mul: PackedFloat32Array = [1.06, 0.86, 0.64]
	var y_mul: PackedFloat32Array = [0.0, 0.72, 0.80]
	var r_ao: PackedFloat32Array = [0.52, 0.94, 0.98]
	var r_cr: PackedFloat32Array = [0.35, 0.82, 0.94]
	for ci: int in range(SPIRE_OFF_RAD.size()):
		var o: Vector4 = SPIRE_OFF_RAD[ci]
		var t: Vector4 = SPIRE_TILT_H[ci]
		var base_p: Vector3 = CRYSTAL_ORIGIN + Vector3(o.x, o.y, o.z)
		var xf: Transform3D = Transform3D(Basis.from_euler(Vector3(t.x, t.y, t.z)), base_p)
		var verts: PackedVector3Array = _v3(19)
		var ao_v: PackedFloat32Array = PackedFloat32Array()
		var cr_v: PackedFloat32Array = PackedFloat32Array()
		var _ae: int = ao_v.resize(19)
		var _ce: int = cr_v.resize(19)
		for i: int in range(6):
			var ang: float = TAU * float(i) / 6.0
			var cx: float = cos(ang)
			var cz: float = sin(ang)
			for r_i: int in range(3):
				var idx: int = r_i * 6 + i
				var sy: float = t.w * y_mul[r_i]
				verts[idx] = xf * Vector3(cx * o.w * r_mul[r_i], sy, cz * o.w * r_mul[r_i])
				ao_v[idx] = r_ao[r_i]
				cr_v[idx] = r_cr[r_i]
		verts[18] = xf * Vector3(0.0, t.w, 0.0)
		ao_v[18] = 1.0
		cr_v[18] = 1.0
		BEVEL_KIT.append_three_ring_cap(
			st,
			verts,
			6,
			ao_v,
			cr_v,
			_h(521, ci),
			base_p.y,
			t.w,
			2.5,
			(xf.basis * Vector3.UP).normalized(),
		)
	return _commit_named(st, "KarstEtherCrystal", true)


## Builds the shared 4-blade curved grass clump mesh (20 triangles per clump).
func build_grass_clump_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var angles: PackedFloat32Array = [0.14, 1.71, 3.29, 4.86]
	var heights: PackedFloat32Array = [1.00, 0.88, 0.96, 0.82]
	var bends: PackedFloat32Array = [0.088, 0.072, 0.084, 0.068]
	var widths: PackedFloat32Array = [0.064, 0.058, 0.062, 0.056]
	var seg_t: PackedFloat32Array = [0.0, 0.36, 0.72, 1.0]
	var u: Vector3 = Vector3.UP
	for bi: int in range(4):
		var rd: Vector3 = Vector3(cos(angles[bi]), 0.0, sin(angles[bi]))
		var sd: Vector3 = Vector3(-rd.z, 0.0, rd.x)
		var base_o: Vector3 = rd * 0.020
		var fn: Vector3 = Vector3(rd.x * 0.82, 0.72, rd.z * 0.82).normalized()
		var lp: PackedVector3Array = _v3(3)
		var rp: PackedVector3Array = _v3(3)
		for s: int in range(3):
			var t: float = seg_t[s]
			var w: float = widths[bi] * 0.5 * (1.0 - pow(t, 1.35))
			var cp: Vector3 = base_o + rd * (bends[bi] * pow(t, 1.72)) + u * (heights[bi] * t)
			lp[s] = cp - sd * w
			rp[s] = cp + sd * w
		for s: int in range(2):
			var t0: float = seg_t[s]
			var t1: float = seg_t[s + 1]
			var q: PackedVector3Array = [lp[s], rp[s], rp[s + 1], lp[s + 1]]
			_emit_strip_quad(st, q, fn, Vector4(lerpf(0.52, 1.0, t0), lerpf(0.52, 1.0, t1), t0, t1))
		var tip: Vector3 = base_o + rd * (bends[bi] * 1.08) + Vector3.UP * heights[bi]
		var cm: Color = Color(lerpf(0.52, 1.0, seg_t[2]), 0.0, 0.0, 1.0)
		_v(st, lp[2], fn, cm, Vector2(0.0, seg_t[2]))
		_v(st, rp[2], fn, cm, Vector2(1.0, seg_t[2]))
		_v(st, tip, fn, Color(1.0, 0.0, 0.0, 1.0), Vector2(0.5, 1.0))
	return _commit_named(st, "KarstGrassClump", false)


## Builds the shared Liora wildflower sprig mesh (4-tri stem + 20-tri blossom = 24 tris).
func build_wildflower_sprig_mesh() -> ArrayMesh:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var sp: PackedVector3Array = [
		Vector3.ZERO,
		Vector3(0.010, 0.11, 0.005),
		Vector3(0.024, 0.21, 0.012),
	]
	var sw: PackedFloat32Array = [0.0065, 0.0052, 0.0040]
	var st_v: PackedFloat32Array = [0.0, 0.44, 0.84]
	var sn: Vector3 = Vector3(0.25, 0.94, 0.22).normalized()
	for s: int in range(2):
		var d0: Vector3 = Vector3(0.0, 0.0, sw[s])
		var d1: Vector3 = Vector3(0.0, 0.0, sw[s + 1])
		var q: PackedVector3Array = [sp[s] - d0, sp[s] + d0, sp[s + 1] + d1, sp[s + 1] - d1]
		var t0: float = st_v[s]
		var t1: float = st_v[s + 1]
		_emit_strip_quad(st, q, sn, Vector4(lerpf(0.56, 0.92, t0), lerpf(0.56, 0.92, t1), t0, t1))
	var hc: Vector3 = sp[2]
	var hb: Basis = Basis.from_euler(Vector3(0.18, 0.0, -0.14))
	var u: Vector3 = Vector3.UP
	var pc: Color = Color(0.96, 0.0, 1.0, 1.0)
	var cc: Color = Color(1.0, 1.0, 0.0, 1.0)
	var apex: Vector3 = hc + hb * (u * 0.013)
	var ring: PackedVector3Array = _v3(5)
	var p_uvs: PackedVector2Array = [
		Vector2(0.5, 0.88),
		Vector2(0.1, 0.94),
		Vector2(0.9, 0.94),
		Vector2(0.25, 1.0),
		Vector2(0.75, 1.0),
	]
	for pi: int in range(5):
		var a: float = TAU * float(pi) / 5.0
		var r: Vector3 = Vector3(cos(a), 0.0, sin(a))
		var tv: Vector3 = Vector3(-r.z, 0.0, r.x)
		ring[pi] = hc + hb * (r * 0.012 + u * 0.004)
		var mid: Vector3 = r * 0.026 + u * 0.007
		var tip: Vector3 = r * 0.044 + u * 0.014
		var pts: PackedVector3Array = [
			hc + hb * (r * 0.008),
			hc + hb * (mid - tv * 0.015),
			hc + hb * (mid + tv * 0.015),
			hc + hb * (tip - tv * 0.008),
			hc + hb * (tip + tv * 0.008),
		]
		var pn: Vector3 = (hb * (r * 0.45 + u * 0.90)).normalized()
		for idx: int in [0, 1, 2, 1, 3, 2, 2, 3, 4]:
			_v(st, pts[idx], pn, pc, p_uvs[idx])
	var un: Vector3 = (hb * u).normalized()
	for pi: int in range(5):
		_v(st, apex, un, cc, Vector2(0.5, 0.96))
		_v(st, ring[pi], un, cc, Vector2(0.3, 0.92))
		_v(st, ring[(pi + 1) % 5], un, cc, Vector2(0.7, 0.92))
	return _commit_named(st, "KarstWildflowerSprig", false)


## Builds the deterministic MultiMesh of 440 curved grass clumps tapering cleanly into the grid.
func build_grass_multimesh() -> MultiMesh:
	_grass_xfs.clear()
	_grass_cust.clear()
	_append_feature_hugging_grass()
	var cols: int = 29
	var rows: int = 27
	var total: int = cols * rows
	for step: int in range(total):
		if _grass_xfs.size() >= TARGET_GRASS_CLUMPS:
			break
		var cid: int = (step * 439 + 17) % total
		var r: int = floori(float(cid) / float(cols))
		var c: int = cid - r * cols
		var px: float = lerpf(-1.66, 1.54, (float(c) + _h(701, cid + 1)) / float(cols))
		var pz: float = lerpf(-1.12, 1.46, (float(r) + _h(733, cid + 1)) / float(rows))
		_try_grass(Vector2(px, pz), cid + 1, false)
	var mm: MultiMesh = _pack_multimesh(build_grass_clump_mesh(), _grass_xfs, _grass_cust)
	_grass_xfs.clear()
	_grass_cust.clear()
	return mm


## Builds the deterministic MultiMesh of 56 Liora wildflower sprigs in 6 curated bouquets.
func build_wildflower_multimesh() -> MultiMesh:
	var xfs: Array[Transform3D] = []
	var cust: Array[Color] = []
	var si: int = 0
	for bi: int in range(BOUQUET_LAYOUT.size()):
		var lay: Vector4 = BOUQUET_LAYOUT[bi]
		var bc: Vector2 = Vector2(lay.x, lay.y)
		for k: int in range(int(lay.w)):
			si += 1
			var placed: bool = false
			for att: int in range(8):
				var hi: int = si * 17 + att * 5
				var ang: float = _h(907, hi) * TAU
				var p2: Vector2 = bc + Vector2(cos(ang), sin(ang)) * (sqrt(_h(941, hi)) * lay.z)
				if p2.x < -1.62 or p2.x > 1.52 or p2.y < -1.06 or p2.y > 1.42:
					continue
				if _is_blocked_for_foliage(p2, 0.92, 0.95):
					continue
				var sh: float = lerpf(0.84, 1.24, _h(1031, hi))
				var sw: float = lerpf(0.90, 1.16, _h(1049, hi))
				xfs.append(_foliage_xform(p2, hi, Vector3i(991, 971, 1009), Vector2(sw, sh)))
				var pid: float = BOUQUET_P0[bi] if (k % 3 != 2) else BOUQUET_P1[bi]
				cust.append(Color(_h(1063, hi), _h(1087, hi) * TAU, 0.25, pid))
				placed = true
				break
			if not placed:
				xfs.append(Transform3D(Basis.IDENTITY, Vector3(bc.x, -0.008, bc.y)))
				cust.append(Color(0.5, float(si) * 0.37, 0.25, BOUQUET_P0[bi]))
	return _pack_multimesh(build_wildflower_sprig_mesh(), xfs, cust)


func _h(off: int, idx: int) -> float:
	return BEVEL_KIT.hash_unit(seed_value + off, idx)


func _hs(off: int, idx: int) -> float:
	return BEVEL_KIT.hash_signed(seed_value + off, idx)


func _foliage_xform(p2: Vector2, hi: int, o: Vector3i, sc: Vector2) -> Transform3D:
	var rot: Vector3 = Vector3(_hs(o.x, hi) * 0.14, _h(o.y, hi) * TAU, _hs(o.z, hi) * 0.14)
	var b: Basis = Basis.from_euler(rot).scaled(Vector3(sc.x, sc.y, sc.x))
	return Transform3D(b, Vector3(p2.x, -0.008, p2.y))


func _build_subdivided_icosahedron(subdivisions: int) -> IcoMesh:
	var t: float = (1.0 + sqrt(5.0)) * 0.5
	var verts: PackedVector3Array = _v3(12)
	for k: int in range(4):
		var s0: float = -1.0 if (k & 1) == 0 else 1.0
		var s1: float = 1.0 if (k & 2) == 0 else -1.0
		verts[k] = Vector3(s0, s1 * t, 0.0).normalized()
		verts[4 + k] = Vector3(0.0, s0, s1 * t).normalized()
		verts[8 + k] = Vector3(s1 * t, 0.0, s0).normalized()
	var indices: PackedInt32Array = PackedInt32Array()
	for quad: Vector4i in ICO_PACKED:
		for code: int in [quad.x, quad.y, quad.z, quad.w]:
			var a: int = (code >> 8) & 15
			var b: int = (code >> 4) & 15
			var c: int = code & 15
			var va: Vector3 = verts[a]
			if (verts[c] - va).cross(verts[b] - va).dot(va + verts[b] + verts[c]) < 0.0:
				var tmp: int = b
				b = c
				c = tmp
			indices.append_array(PackedInt32Array([a, b, c]))
	for _step: int in range(subdivisions):
		var cache: Dictionary[int, int] = { }
		var next_i: PackedInt32Array = PackedInt32Array()
		for i: int in range(0, indices.size(), 3):
			var a: int = indices[i]
			var b: int = indices[i + 1]
			var c: int = indices[i + 2]
			var ab: int = _mid(a, b, verts, cache)
			var bc: int = _mid(b, c, verts, cache)
			var ca: int = _mid(c, a, verts, cache)
			next_i.append_array(PackedInt32Array([a, ab, ca, b, bc, ab, c, ca, bc, ab, bc, ca]))
		indices = next_i
	var neighbors: Array[PackedInt32Array] = []
	for _i: int in range(verts.size()):
		neighbors.append(PackedInt32Array())
	for i: int in range(0, indices.size(), 3):
		_link(neighbors, indices[i], indices[i + 1])
		_link(neighbors, indices[i + 1], indices[i + 2])
		_link(neighbors, indices[i + 2], indices[i])
	var out: IcoMesh = IcoMesh.new()
	out.verts = verts
	out.indices = indices
	out.neighbors = neighbors
	return out


func _mid(a: int, b: int, verts: PackedVector3Array, cache: Dictionary[int, int]) -> int:
	var key: int = (mini(a, b) << 16) | maxi(a, b)
	if cache.has(key):
		return cache[key]
	var idx: int = verts.size()
	var _ok: bool = verts.append((verts[a] + verts[b]).normalized())
	cache[key] = idx
	return idx


func _link(neighbors: Array[PackedInt32Array], a: int, b: int) -> void:
	for pair: Vector2i in [Vector2i(a, b), Vector2i(b, a)]:
		var ring: PackedInt32Array = neighbors[pair.x]
		if not ring.has(pair.y):
			var _ok: bool = ring.append(pair.y)
			neighbors[pair.x] = ring


func _emit_strip_quad(st: SurfaceTool, q: PackedVector3Array, n: Vector3, at: Vector4) -> void:
	var cols: Array[Color] = [Color(at.x, 0.0, 0.0, 1.0), Color(at.y, 0.0, 0.0, 1.0)]
	for i: int in [0, 1, 2, 0, 2, 3]:
		var u: float = 1.0 if (i == 1 or i == 2) else 0.0
		_v(st, q[i], n, cols[i >> 1], Vector2(u, at.w if i >= 2 else at.z))


func _pack_multimesh(mesh: ArrayMesh, xfs: Array[Transform3D], cust: Array[Color]) -> MultiMesh:
	var mm: MultiMesh = MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = mesh
	mm.instance_count = xfs.size()
	for i: int in range(xfs.size()):
		mm.set_instance_transform(i, xfs[i])
		mm.set_instance_custom_data(i, cust[i])
	mm.custom_aabb = _compute_transforms_aabb(mesh, xfs, WIND_SWAY_PAD_M + 0.02)
	return mm


func _append_feature_hugging_grass() -> void:
	var idx: int = 0
	for side: int in [-1, 1]:
		var cx: float = float(side) * 1.03
		for k: int in range(18):
			idx += 1
			var ang: float = TAU * (float(k) + _h(601, idx) * 0.7) / 18.0
			var rx: float = 0.28 + _h(613, idx) * 0.14
			var rz: float = 0.30 + _h(619, idx) * 0.14
			_try_grass(Vector2(cx + cos(ang) * rx, sin(ang) * rz), idx + 5000, true)
	for bi: int in range(BOULDER_CENTERS.size()):
		var bc: Vector3 = BOULDER_CENTERS[bi]
		var br: Vector4 = BOULDER_RADII_YAW[bi]
		for k: int in range(14):
			idx += 1
			var ang: float = TAU * (float(k) + _h(641, idx) * 0.65) / 14.0
			var pad: float = 1.02 + _h(653, idx) * 0.26
			var bp: Vector2 = Vector2(bc.x + cos(ang) * br.x * pad, bc.z + sin(ang) * br.z * pad)
			_try_grass(bp, idx + 6000, true)


func _try_grass(p2: Vector2, hi: int, hug: bool) -> void:
	if _grass_xfs.size() >= TARGET_GRASS_CLUMPS:
		return
	if p2.x < -1.66 or p2.x > 1.54 or p2.y < -1.10 or p2.y > 1.38:
		return
	var sdf: float = _patch_sdf_approx(p2)
	if sdf > 0.08:
		return
	var ft: float = 1.0 - _smoothstep(-0.34, 0.08, sdf)
	if (not hug and _h(761, hi) > ft) or _is_blocked_for_foliage(p2, 0.84, 0.72):
		return
	var f_prox: float = _feature_proximity(p2)
	var hr: float = _h(787, hi)
	var bh: float = lerpf(0.14, 0.22, hr)
	if hug or f_prox > 0.35:
		bh = lerpf(0.22, 0.33, hr)
	else:
		for pr: Vector4 in STONE_POS_RAD:
			var d: float = p2.distance_to(Vector2(pr.x, pr.y)) - (pr.z + pr.w) * 0.5
			if 1.0 - _smoothstep(0.0, 0.24, d) > 0.35:
				bh = lerpf(0.07, 0.13, hr)
				break
	var ws: float = lerpf(0.82, 1.18, _h(809, hi))
	var sh: float = bh * lerpf(0.28, 1.0, ft)
	_grass_xfs.append(_foliage_xform(p2, hi, Vector3i(829, 823, 839), Vector2(ws, sh)))
	var mb: float = clampf(lerpf(0.18, 0.82, maxf(f_prox, 0.55 if hug else 0.0)), 0.0, 1.0)
	_grass_cust.append(Color(_h(853, hi), _h(863, hi) * TAU, mb, 0.0))


func _is_blocked_for_foliage(p2: Vector2, b_ratio: float, s_ratio: float) -> bool:
	if absf(p2.x) >= 0.78 and absf(p2.x) <= 1.28 and absf(p2.y) <= 0.27:
		return true
	if p2.distance_to(Vector2(CRYSTAL_ORIGIN.x, CRYSTAL_ORIGIN.z)) < 0.13:
		return true
	for bi: int in range(BOULDER_CENTERS.size()):
		var bc: Vector3 = BOULDER_CENTERS[bi]
		var br: Vector4 = BOULDER_RADII_YAW[bi]
		var dx: float = (p2.x - bc.x) / maxf(br.x * b_ratio, 0.05)
		var dz: float = (p2.y - bc.z) / maxf(br.z * b_ratio, 0.05)
		if dx * dx + dz * dz < 1.0:
			return true
	for pr: Vector4 in STONE_POS_RAD:
		var dx: float = (p2.x - pr.x) / maxf(pr.z * s_ratio, 0.04)
		var dz: float = (p2.y - pr.y) / maxf(pr.w * s_ratio, 0.04)
		if dx * dx + dz * dz < 1.0:
			return true
	return false


func _feature_proximity(p2: Vector2) -> float:
	var best: float = 0.0
	for side: int in [-1, 1]:
		var px: float = clampf(p2.x, float(side) * 1.03 - 0.25, float(side) * 1.03 + 0.25)
		var d: float = p2.distance_to(Vector2(px, clampf(p2.y, -0.26, 0.26)))
		best = maxf(best, 1.0 - _smoothstep(0.05, 0.34, d))
	for bi: int in range(BOULDER_CENTERS.size()):
		var bc: Vector3 = BOULDER_CENTERS[bi]
		var br: Vector4 = BOULDER_RADII_YAW[bi]
		var d: float = p2.distance_to(Vector2(bc.x, bc.z)) - maxf(br.x, br.z)
		best = maxf(best, 1.0 - _smoothstep(0.02, 0.34, d))
	return best


func _compute_transforms_aabb(mesh: ArrayMesh, xfs: Array[Transform3D], xz_pad: float) -> AABB:
	if mesh == null or xfs.is_empty():
		return AABB()
	var la: AABB = mesh.get_aabb()
	var corners: PackedVector3Array = _v3(8)
	for i: int in range(8):
		corners[i] = la.get_endpoint(i)
	var lo: Vector3 = Vector3(INF, INF, INF)
	var hi: Vector3 = Vector3(-INF, -INF, -INF)
	for xf: Transform3D in xfs:
		for corner: Vector3 in corners:
			var wp: Vector3 = xf * corner
			lo = lo.min(wp)
			hi = hi.max(wp)
	var pad: Vector3 = Vector3(xz_pad, 0.0, xz_pad)
	return AABB(lo - pad, (hi + pad) - (lo - pad))


class ColliderSpec extends RefCounted:
	var name: String = ""
	var position: Vector3 = Vector3.ZERO
	var radius: float = 0.25


class VignetteData extends RefCounted:
	var boulders_mesh: ArrayMesh
	var stepping_stones_mesh: ArrayMesh
	var ether_crystal_mesh: ArrayMesh
	var grass_multimesh: MultiMesh
	var wildflower_multimesh: MultiMesh
	var colliders: Array[ColliderSpec] = []
	var bounds: AABB = AABB()
	var volume: float = 0.0


class IcoMesh extends RefCounted:
	var verts: PackedVector3Array = PackedVector3Array()
	var indices: PackedInt32Array = PackedInt32Array()
	var neighbors: Array[PackedInt32Array] = []
