extends GdUnitTestSuite

const BEVEL_KIT := preload("res://gyms/_shared/kits/gym_bevel_mesh_kit.gd")
const ARCHWAY_BUILDER := preload("res://gyms/_shared/pieces/archway/gym_archway_mesh_builder.gd")
const ARCHWAY_SCENE: PackedScene = preload(
	"res://gyms/_shared/pieces/archway/gym_stylized_archway.tscn",
)
const ARCHWAY_SCRIPT := preload("res://gyms/_shared/pieces/archway/gym_stylized_archway.gd")
const MASONRY_MATERIAL: Material = preload(
	"res://gyms/_shared/materials/mat_karst_arch_masonry.tres",
)
const TRIM_MATERIAL: Material = preload("res://gyms/_shared/materials/mat_karst_arch_trim.tres")

const MAX_MODULAR_TRIS: int = 1500
const GEOMETRY_EPSILON: float = 0.001
const INTRUSION_EPSILON: float = 0.0005
const COLOR_UNORM8_EPSILON: float = 0.005


func test_bevel_mesh_kit_box_normals_tangents_aabb_and_colors() -> void:
	var center: Vector3 = Vector3(0.4, 0.85, -0.15)
	var size: Vector3 = Vector3(0.44, 0.62, 0.34)
	var ref_height: float = 2.0
	var block_hash: float = 0.37

	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	BEVEL_KIT.add_beveled_box(st, center, size, 0.025, block_hash, ref_height)
	var mesh: ArrayMesh = BEVEL_KIT.commit_surface(st)

	@warning_ignore("return_value_discarded")
	assert_int(mesh.get_surface_count()).is_equal(1)

	var arrays: Array = mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var uvs: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]

	@warning_ignore("return_value_discarded")
	assert_int(indices.size()).is_equal(44 * 3)
	@warning_ignore("return_value_discarded")
	assert_int(normals.size()).is_equal(verts.size())
	@warning_ignore("return_value_discarded")
	assert_int(uvs.size()).is_equal(verts.size())
	@warning_ignore("return_value_discarded")
	assert_int(colors.size()).is_equal(verts.size())
	@warning_ignore("return_value_discarded")
	assert_int(tangents.size()).is_equal(verts.size() * 4)

	var aabb: AABB = mesh.get_aabb()
	var expected_min: Vector3 = center - size * 0.5
	var expected_max: Vector3 = center + size * 0.5
	@warning_ignore("return_value_discarded")
	assert_float(aabb.position.distance_to(expected_min)).is_less(GEOMETRY_EPSILON)
	@warning_ignore("return_value_discarded")
	assert_float(aabb.end.distance_to(expected_max)).is_less(GEOMETRY_EPSILON)

	var saw_flat_crest: bool = false
	var saw_bevel_crest: bool = false
	for i: int in range(verts.size()):
		var n: Vector3 = normals[i]
		@warning_ignore("return_value_discarded")
		assert_float(n.length()).is_equal_approx(1.0, 0.002)
		@warning_ignore("return_value_discarded")
		assert_float((verts[i] - center).dot(n)).is_greater(0.0)

		var t_vec: Vector3 = Vector3(tangents[i * 4], tangents[i * 4 + 1], tangents[i * 4 + 2])
		var t_sign: float = tangents[i * 4 + 3]
		@warning_ignore("return_value_discarded")
		assert_float(t_vec.length()).is_equal_approx(1.0, 0.01)
		@warning_ignore("return_value_discarded")
		assert_float(absf(t_sign)).is_equal_approx(1.0, 0.001)

		var c: Color = colors[i]
		@warning_ignore("return_value_discarded")
		assert_bool(c.r >= 0.0 and c.r <= 1.0).is_true()
		@warning_ignore("return_value_discarded")
		assert_float(c.g).is_equal_approx(
			clampf(verts[i].y / ref_height, 0.0, 1.0),
			COLOR_UNORM8_EPSILON,
		)
		@warning_ignore("return_value_discarded")
		assert_bool(c.b >= 0.0 and c.b <= 1.0).is_true()
		@warning_ignore("return_value_discarded")
		assert_float(c.a).is_equal_approx(block_hash, COLOR_UNORM8_EPSILON)
		if c.b <= 0.01:
			saw_flat_crest = true
		if c.b >= 0.70:
			saw_bevel_crest = true

	@warning_ignore("return_value_discarded")
	assert_bool(saw_flat_crest).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(saw_bevel_crest).is_true()

	_assert_outward_cw_winding(verts, normals, indices, center)


func test_bevel_mesh_kit_clamps_oversized_bevel_on_tapered_wedge() -> void:
	var corners: PackedVector3Array = PackedVector3Array(
		[
			Vector3(-0.18, 2.40, -0.21),
			Vector3(0.18, 2.40, -0.21),
			Vector3(-0.28, 2.90, -0.21),
			Vector3(0.28, 2.90, -0.21),
			Vector3(-0.18, 2.40, 0.21),
			Vector3(0.18, 2.40, 0.21),
			Vector3(-0.28, 2.90, 0.21),
			Vector3(0.28, 2.90, 0.21),
		]
	)
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	BEVEL_KIT.add_beveled_prism(st, corners, 9.5, 0.62, 3.0)
	var mesh: ArrayMesh = BEVEL_KIT.commit_surface(st)

	var arrays: Array = mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	@warning_ignore("return_value_discarded")
	assert_int(indices.size()).is_equal(44 * 3)
	_assert_outward_cw_winding(verts, normals, indices, Vector3(0.0, 2.65, 0.0))


func test_archway_mesh_surfaces_budget_and_determinism() -> void:
	var builder: ARCHWAY_BUILDER = ARCHWAY_BUILDER.new()
	var mesh_a: ArrayMesh = builder.build_mesh()
	var mesh_b: ArrayMesh = builder.build_mesh()

	@warning_ignore("return_value_discarded")
	assert_object(mesh_a).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_int(mesh_a.get_surface_count()).is_equal(2)
	@warning_ignore("return_value_discarded")
	assert_int(mesh_b.get_surface_count()).is_equal(2)

	var total_tris: int = 0
	for surf_idx: int in range(2):
		var arr_a: Array = mesh_a.surface_get_arrays(surf_idx)
		var arr_b: Array = mesh_b.surface_get_arrays(surf_idx)
		var verts_a: PackedVector3Array = arr_a[Mesh.ARRAY_VERTEX]
		var verts_b: PackedVector3Array = arr_b[Mesh.ARRAY_VERTEX]
		var norms_a: PackedVector3Array = arr_a[Mesh.ARRAY_NORMAL]
		var norms_b: PackedVector3Array = arr_b[Mesh.ARRAY_NORMAL]
		var colors_a: PackedColorArray = arr_a[Mesh.ARRAY_COLOR]
		var colors_b: PackedColorArray = arr_b[Mesh.ARRAY_COLOR]
		var tangents_a: PackedFloat32Array = arr_a[Mesh.ARRAY_TANGENT]
		var indices_a: PackedInt32Array = arr_a[Mesh.ARRAY_INDEX]
		var indices_b: PackedInt32Array = arr_b[Mesh.ARRAY_INDEX]

		var surf_tris: int = floori(float(indices_a.size()) / 3.0)
		@warning_ignore("return_value_discarded")
		assert_int(surf_tris).is_greater(0)
		total_tris += surf_tris

		@warning_ignore("return_value_discarded")
		assert_int(verts_a.size()).is_equal(verts_b.size())
		@warning_ignore("return_value_discarded")
		assert_int(indices_a.size()).is_equal(indices_b.size())
		@warning_ignore("return_value_discarded")
		assert_int(tangents_a.size()).is_equal(verts_a.size() * 4)

		for i: int in range(verts_a.size()):
			@warning_ignore("return_value_discarded")
			assert_float(verts_a[i].distance_to(verts_b[i])).is_equal_approx(0.0, 1e-6)
			@warning_ignore("return_value_discarded")
			assert_float(norms_a[i].distance_to(norms_b[i])).is_equal_approx(0.0, 1e-6)
			@warning_ignore("return_value_discarded")
			assert_float(norms_a[i].length()).is_equal_approx(1.0, 0.002)
			var c: Color = colors_a[i]
			@warning_ignore("return_value_discarded")
			assert_bool(c.r >= 0.0 and c.r <= 1.0).is_true()
			@warning_ignore("return_value_discarded")
			assert_bool(c.g >= 0.0 and c.g <= 1.0).is_true()
			@warning_ignore("return_value_discarded")
			assert_bool(c.b >= 0.0 and c.b <= 1.0).is_true()
			@warning_ignore("return_value_discarded")
			assert_bool(c.a >= 0.0 and c.a <= 1.0).is_true()
			@warning_ignore("return_value_discarded")
			assert_bool(c.is_equal_approx(colors_b[i])).is_true()

		for i: int in range(indices_a.size()):
			@warning_ignore("return_value_discarded")
			assert_int(indices_a[i]).is_equal(indices_b[i])

		_assert_surface_cw_alignment(verts_a, norms_a, indices_a)

	@warning_ignore("return_value_discarded")
	assert_int(total_tris).is_less_equal(MAX_MODULAR_TRIS)

	var aabb: AABB = mesh_a.get_aabb()
	@warning_ignore("return_value_discarded")
	assert_float(aabb.position.y).is_equal_approx(0.0, 0.005)
	@warning_ignore("return_value_discarded")
	assert_float(aabb.end.y).is_greater(2.40)


func test_archway_mesh_zero_clear_opening_intrusion() -> void:
	var builder: ARCHWAY_BUILDER = ARCHWAY_BUILDER.new()
	var mesh: ArrayMesh = builder.build_mesh()
	var half_clear: float = builder.get_arch_radius()
	var spring_y: float = builder.get_springline_y()

	@warning_ignore("return_value_discarded")
	assert_float(half_clear).is_equal_approx(0.80, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(spring_y).is_equal_approx(1.60, 1e-5)

	var min_jamb_abs_x: float = INF
	var min_crown_y: float = INF

	for surf_idx: int in range(mesh.get_surface_count()):
		var arrays: Array = mesh.surface_get_arrays(surf_idx)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]

		for v: Vector3 in verts:
			_assert_outside_clear_opening(v, half_clear, spring_y)
			if v.y >= 0.05 and v.y <= spring_y - 0.05:
				min_jamb_abs_x = minf(min_jamb_abs_x, absf(v.x))
			if absf(v.x) <= 0.12 and v.y >= spring_y:
				min_crown_y = minf(min_crown_y, v.y)

		for t: int in range(0, indices.size(), 3):
			var p0: Vector3 = verts[indices[t]]
			var p1: Vector3 = verts[indices[t + 1]]
			var p2: Vector3 = verts[indices[t + 2]]
			var m01: Vector3 = (p0 + p1) * 0.5
			var m12: Vector3 = (p1 + p2) * 0.5
			var m20: Vector3 = (p2 + p0) * 0.5
			var centroid: Vector3 = (p0 + p1 + p2) / 3.0
			for sample: Vector3 in [m01, m12, m20, centroid]:
				_assert_outside_clear_opening(sample, half_clear, spring_y)
				if absf(sample.x) <= 0.12 and sample.y >= spring_y:
					min_crown_y = minf(min_crown_y, sample.y)

	@warning_ignore("return_value_discarded")
	assert_float(min_jamb_abs_x).is_equal_approx(half_clear, 0.02)
	@warning_ignore("return_value_discarded")
	assert_float(min_crown_y).is_equal_approx(2.40, 0.01)


func test_archway_collision_boxes_layout_and_zero_intrusion() -> void:
	var builder: ARCHWAY_BUILDER = ARCHWAY_BUILDER.new()
	var boxes: Array[Dictionary] = builder.build_collision_boxes()
	var half_clear: float = builder.get_arch_radius()
	var spring_y: float = builder.get_springline_y()

	@warning_ignore("return_value_discarded")
	assert_int(boxes.size()).is_equal(5)

	var expected_names: PackedStringArray = PackedStringArray(
		[
			"LeftPierCollision",
			"RightPierCollision",
			"ArchSpandrelLeft",
			"ArchCrown",
			"ArchSpandrelRight",
		]
	)

	for i: int in range(boxes.size()):
		var box: Dictionary = boxes[i]
		var box_name: String = str(box.get("name", ""))
		var box_size: Vector3 = _dict_vec3(box, "size")
		var box_pos: Vector3 = _dict_vec3(box, "position")
		var box_rot: Vector3 = _dict_vec3(box, "rotation")

		@warning_ignore("return_value_discarded")
		assert_str(box_name).is_equal(expected_names[i])
		@warning_ignore("return_value_discarded")
		assert_float(box_size.x).is_greater(0.0)
		@warning_ignore("return_value_discarded")
		assert_float(box_size.y).is_greater(0.0)
		@warning_ignore("return_value_discarded")
		assert_float(box_size.z).is_greater(0.0)

		if box_name == "LeftPierCollision":
			@warning_ignore("return_value_discarded")
			assert_float(box_pos.x + box_size.x * 0.5).is_equal_approx(-half_clear, 0.0005)
			@warning_ignore("return_value_discarded")
			assert_float(box_pos.y - box_size.y * 0.5).is_equal_approx(0.0, 0.0005)
		elif box_name == "RightPierCollision":
			@warning_ignore("return_value_discarded")
			assert_float(box_pos.x - box_size.x * 0.5).is_equal_approx(half_clear, 0.0005)
			@warning_ignore("return_value_discarded")
			assert_float(box_pos.y - box_size.y * 0.5).is_equal_approx(0.0, 0.0005)

		var xform: Transform3D = Transform3D(Basis.from_euler(box_rot), box_pos)
		var half_size: Vector3 = box_size * 0.5

		# Exact analytical closest point of the oriented box to the arch center (0, spring_y, 0).
		var arch_center_local: Vector3 = xform.affine_inverse() * Vector3(0.0, spring_y, 0.0)
		var clamped_local: Vector3 = Vector3(
			clampf(arch_center_local.x, -half_size.x, half_size.x),
			clampf(arch_center_local.y, -half_size.y, half_size.y),
			clampf(arch_center_local.z, -half_size.z, half_size.z),
		)
		var closest_world: Vector3 = xform * clamped_local
		var closest_xy: Vector2 = Vector2(closest_world.x, closest_world.y - spring_y)
		var min_dist: float = closest_xy.length()
		@warning_ignore("return_value_discarded")
		assert_float(min_dist).is_greater_equal(half_clear - INTRUSION_EPSILON)

		# Dense sample sweep verifying no box volume intrudes into the jamb or arch opening.
		for sx: int in range(5):
			var fx: float = lerpf(-half_size.x, half_size.x, float(sx) / 4.0)
			for sy: int in range(5):
				var fy: float = lerpf(-half_size.y, half_size.y, float(sy) / 4.0)
				for sz: int in range(3):
					var fz: float = lerpf(-half_size.z, half_size.z, float(sz) / 2.0)
					var sample: Vector3 = xform * Vector3(fx, fy, fz)
					_assert_outside_clear_opening(sample, half_clear, spring_y)


func test_archway_scene_materials_colliders_and_editor_save_cycle() -> void:
	var instance: Node = ARCHWAY_SCENE.instantiate()
	@warning_ignore("return_value_discarded")
	auto_free(instance)
	add_child(instance)

	var archway: ARCHWAY_SCRIPT = instance as ARCHWAY_SCRIPT
	@warning_ignore("return_value_discarded")
	assert_object(archway).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_int(archway.collision_layer).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_int(archway.collision_mask).is_equal(0)

	var arch_mesh_node: MeshInstance3D = archway.get_arch_mesh_instance()
	@warning_ignore("return_value_discarded")
	assert_object(arch_mesh_node).is_not_null()
	var arr_mesh: ArrayMesh = arch_mesh_node.mesh as ArrayMesh
	@warning_ignore("return_value_discarded")
	assert_object(arr_mesh).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_int(arr_mesh.get_surface_count()).is_equal(2)
	@warning_ignore("return_value_discarded")
	assert_object(arr_mesh.surface_get_material(0)).is_equal(MASONRY_MATERIAL)
	@warning_ignore("return_value_discarded")
	assert_object(arr_mesh.surface_get_material(1)).is_equal(TRIM_MATERIAL)
	@warning_ignore("return_value_discarded")
	assert_int(archway.get_triangle_count()).is_less_equal(MAX_MODULAR_TRIS)

	var colliders: Array[CollisionShape3D] = archway.get_collision_shapes()
	@warning_ignore("return_value_discarded")
	assert_int(colliders.size()).is_equal(5)
	for col: CollisionShape3D in colliders:
		@warning_ignore("return_value_discarded")
		assert_object(col.owner).is_null()
		@warning_ignore("return_value_discarded")
		assert_bool(col.shape is BoxShape3D).is_true()
		@warning_ignore("return_value_discarded")
		assert_bool(col.scale.is_equal_approx(Vector3.ONE)).is_true()
		@warning_ignore("return_value_discarded")
		assert_bool(col.disabled).is_false()

	archway.notification(Node.NOTIFICATION_EDITOR_PRE_SAVE)
	@warning_ignore("return_value_discarded")
	assert_object(arch_mesh_node.mesh).is_null()
	@warning_ignore("return_value_discarded")
	assert_int(archway.get_collision_shapes().size()).is_equal(0)

	archway.notification(Node.NOTIFICATION_EDITOR_POST_SAVE)
	var restored_mesh: ArrayMesh = arch_mesh_node.mesh as ArrayMesh
	@warning_ignore("return_value_discarded")
	assert_object(restored_mesh).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_int(restored_mesh.get_surface_count()).is_equal(2)
	@warning_ignore("return_value_discarded")
	assert_int(archway.get_collision_shapes().size()).is_equal(5)


func _assert_outside_clear_opening(point: Vector3, half_clear: float, spring_y: float) -> void:
	if point.y < -INTRUSION_EPSILON:
		return
	if point.y < spring_y - INTRUSION_EPSILON:
		@warning_ignore("return_value_discarded")
		assert_float(absf(point.x)).is_greater_equal(half_clear - INTRUSION_EPSILON)
	else:
		var radial_dist: float = Vector2(point.x, point.y - spring_y).length()
		@warning_ignore("return_value_discarded")
		assert_float(radial_dist).is_greater_equal(half_clear - INTRUSION_EPSILON)


func _assert_outward_cw_winding(
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	indices: PackedInt32Array,
	center: Vector3,
) -> void:
	for t: int in range(0, indices.size(), 3):
		var i0: int = indices[t]
		var i1: int = indices[t + 1]
		var i2: int = indices[t + 2]
		var p0: Vector3 = verts[i0]
		var p1: Vector3 = verts[i1]
		var p2: Vector3 = verts[i2]
		var cross_vec: Vector3 = (p2 - p0).cross(p1 - p0)
		@warning_ignore("return_value_discarded")
		assert_float(cross_vec.length()).is_greater(1e-7)
		var tri_n: Vector3 = cross_vec.normalized()
		var avg_n: Vector3 = (normals[i0] + normals[i1] + normals[i2]).normalized()
		var tri_center: Vector3 = (p0 + p1 + p2) / 3.0
		@warning_ignore("return_value_discarded")
		assert_float(tri_n.dot(avg_n)).is_greater(0.25)
		@warning_ignore("return_value_discarded")
		assert_float(tri_n.dot(tri_center - center)).is_greater(0.0)


func _assert_surface_cw_alignment(
	verts: PackedVector3Array,
	normals: PackedVector3Array,
	indices: PackedInt32Array,
) -> void:
	for t: int in range(0, indices.size(), 3):
		var i0: int = indices[t]
		var i1: int = indices[t + 1]
		var i2: int = indices[t + 2]
		var p0: Vector3 = verts[i0]
		var p1: Vector3 = verts[i1]
		var p2: Vector3 = verts[i2]
		var cross_vec: Vector3 = (p2 - p0).cross(p1 - p0)
		@warning_ignore("return_value_discarded")
		assert_float(cross_vec.length()).is_greater(1e-8)
		var tri_n: Vector3 = cross_vec.normalized()
		var avg_n: Vector3 = (normals[i0] + normals[i1] + normals[i2]).normalized()
		@warning_ignore("return_value_discarded")
		assert_float(tri_n.dot(avg_n)).is_greater(0.15)


func _dict_vec3(box: Dictionary, key: String) -> Vector3:
	var val: Variant = box.get(key, Vector3.ZERO)
	if val is Vector3:
		var out: Vector3 = val
		return out
	return Vector3.ZERO
