extends GdUnitTestSuite

const BEVEL_KIT := preload("res://gyms/_shared/kits/gym_bevel_mesh_kit.gd")
const VIGNETTE_BUILDER := preload("res://gyms/_shared/lookdev_patch/gym_karst_vignette_builder.gd")
const VIGNETTE_SCENE: PackedScene = preload(
	"res://gyms/_shared/lookdev_patch/gym_karst_vignette.tscn",
)
const STAGE_SCENE: PackedScene = preload("res://gyms/_shared/gym_metrics_stage.tscn")
const SHARED_MASONRY_MATERIAL: ShaderMaterial = preload(
	"res://gyms/_shared/materials/mat_karst_arch_masonry.tres",
)
const SHARED_CRYSTAL_MATERIAL: ShaderMaterial = preload(
	"res://gyms/_shared/materials/mat_karst_ether_crystal.tres",
)

const MAX_VOLUME_M3: float = 12.0
const MAX_TOTAL_TRIS: int = 13500
const EXPECTED_DRAW_CALLS: int = 5
const MANNEQUIN_PLINTH_LOCAL_X: float = 2.11
const MIN_MANNEQUIN_MARGIN_M: float = 0.40
const CLEAR_OPENING_HALF_W: float = 0.80


func test_bevel_ngon_slab_winding_normals_tangents_and_colors() -> void:
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var radii: PackedFloat32Array = PackedFloat32Array([0.20, 0.18, 0.21, 0.17, 0.19, 0.18])
	BEVEL_KIT.add_beveled_ngon_slab(
		st,
		Vector3(0.1, 0.0, -0.2),
		radii,
		-0.025,
		0.036,
		0.032,
		0.008,
		0.3,
		0.62,
		0.07,
	)
	var mesh: ArrayMesh = BEVEL_KIT.commit_surface(st)

	var arrays: Array = mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var tangents: PackedFloat32Array = arrays[Mesh.ARRAY_TANGENT]
	var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]

	@warning_ignore("return_value_discarded")
	assert_int(indices.size()).is_equal(30 * 3)
	@warning_ignore("return_value_discarded")
	assert_int(tangents.size()).is_equal(verts.size() * 4)

	for i: int in range(verts.size()):
		@warning_ignore("return_value_discarded")
		assert_float(normals[i].length()).is_equal_approx(1.0, 0.003)
		var c: Color = colors[i]
		@warning_ignore("return_value_discarded")
		assert_bool(c.r >= 0.0 and c.r <= 1.0).is_true()
		@warning_ignore("return_value_discarded")
		assert_bool(c.g >= 0.0 and c.g <= 1.0).is_true()
		@warning_ignore("return_value_discarded")
		assert_bool(c.b >= 0.0 and c.b <= 1.0).is_true()
		@warning_ignore("return_value_discarded")
		assert_float(c.a).is_equal_approx(0.62, 0.01)

	for t: int in range(0, indices.size(), 3):
		var p0: Vector3 = verts[indices[t]]
		var p1: Vector3 = verts[indices[t + 1]]
		var p2: Vector3 = verts[indices[t + 2]]
		var tri_n: Vector3 = (p2 - p0).cross(p1 - p0).normalized()
		var avg_n: Vector3 = (
			normals[indices[t]] + normals[indices[t + 1]] + normals[indices[t + 2]]
		).normalized()
		@warning_ignore("return_value_discarded")
		assert_float(tri_n.dot(avg_n)).is_greater(0.20)


func test_vignette_builder_determinism_volume_and_clearances() -> void:
	var builder_a: VIGNETTE_BUILDER = VIGNETTE_BUILDER.new()
	var builder_b: VIGNETTE_BUILDER = VIGNETTE_BUILDER.new()
	var data_a: GymKarstVignetteBuilder.VignetteData = builder_a.build_all()
	var data_b: GymKarstVignetteBuilder.VignetteData = builder_b.build_all()

	var bounds_a: AABB = data_a.bounds
	var bounds_b: AABB = data_b.bounds
	var volume_a: float = data_a.volume
	var volume_b: float = data_b.volume

	@warning_ignore("return_value_discarded")
	assert_bool(bounds_a.is_equal_approx(bounds_b)).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(volume_a).is_equal_approx(volume_b, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(volume_a).is_greater(4.0)
	@warning_ignore("return_value_discarded")
	assert_float(volume_a).is_less_equal(MAX_VOLUME_M3)

	# Keep >= 0.40m clean studio grid before 1.75m mannequin plinth at local x = +2.11.
	var mannequin_margin: float = MANNEQUIN_PLINTH_LOCAL_X - bounds_a.end.x
	@warning_ignore("return_value_discarded")
	assert_float(mannequin_margin).is_greater_equal(MIN_MANNEQUIN_MARGIN_M)

	# Determinism across boulders mesh vertices & foliage MultiMesh CPU-computed custom_aabb.
	var boulders_a: ArrayMesh = data_a.boulders_mesh
	var boulders_b: ArrayMesh = data_b.boulders_mesh
	var verts_a: PackedVector3Array = boulders_a.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	var verts_b: PackedVector3Array = boulders_b.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
	@warning_ignore("return_value_discarded")
	assert_int(verts_a.size()).is_equal(verts_b.size())
	for i: int in range(verts_a.size()):
		@warning_ignore("return_value_discarded")
		assert_float(verts_a[i].distance_to(verts_b[i])).is_equal_approx(0.0, 1e-6)
		# All boulder vertices stay strictly outside doorway opening; |x| >= 0.94 inside threshold.
		@warning_ignore("return_value_discarded")
		assert_float(absf(verts_a[i].x)).is_greater_equal(CLEAR_OPENING_HALF_W + 0.02)
		if absf(verts_a[i].z) <= 0.45:
			@warning_ignore("return_value_discarded")
			assert_float(absf(verts_a[i].x)).is_greater_equal(0.94)

	# Primitive sphere colliders stay strictly at |x| - radius >= 1.05 outside opening.
	var colliders: Array[GymKarstVignetteBuilder.ColliderSpec] = data_a.colliders
	@warning_ignore("return_value_discarded")
	assert_int(colliders.size()).is_equal(3)
	for col: GymKarstVignetteBuilder.ColliderSpec in colliders:
		@warning_ignore("return_value_discarded")
		assert_float(absf(col.position.x) - col.radius).is_greater_equal(1.05)

	# MultiMesh instance counts, custom data, real CPU-side XZ spread, and determinism.
	var grass_mm: MultiMesh = data_a.grass_multimesh
	var flower_mm: MultiMesh = data_a.wildflower_multimesh
	@warning_ignore("return_value_discarded")
	assert_bool(grass_mm.use_custom_data).is_true()
	@warning_ignore("return_value_discarded")
	assert_int(grass_mm.instance_count).is_equal(VIGNETTE_BUILDER.TARGET_GRASS_CLUMPS)
	@warning_ignore("return_value_discarded")
	assert_float(grass_mm.custom_aabb.size.x).is_greater(2.0)
	@warning_ignore("return_value_discarded")
	assert_float(grass_mm.custom_aabb.size.z).is_greater(1.8)
	@warning_ignore("return_value_discarded")
	assert_float(grass_mm.custom_aabb.size.y).is_less(0.6)
	@warning_ignore("return_value_discarded")
	assert_bool(grass_mm.custom_aabb.is_equal_approx(data_b.grass_multimesh.custom_aabb)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(flower_mm.use_custom_data).is_true()
	@warning_ignore("return_value_discarded")
	assert_int(flower_mm.instance_count).is_equal(56)
	@warning_ignore("return_value_discarded")
	assert_float(flower_mm.custom_aabb.size.x).is_greater(1.8)
	@warning_ignore("return_value_discarded")
	assert_float(flower_mm.custom_aabb.size.z).is_greater(1.2)
	var flower_eq: bool = flower_mm.custom_aabb.is_equal_approx(
		data_b.wildflower_multimesh.custom_aabb,
	)
	@warning_ignore("return_value_discarded")
	assert_bool(flower_eq).is_true()


func test_vignette_scene_budgets_and_editor_save_cycle() -> void:
	var instance: Node = VIGNETTE_SCENE.instantiate()
	@warning_ignore("return_value_discarded")
	auto_free(instance)
	add_child(instance)

	var vignette: GymKarstVignette = instance as GymKarstVignette
	@warning_ignore("return_value_discarded")
	assert_object(vignette).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_int(vignette.get_draw_call_count()).is_equal(EXPECTED_DRAW_CALLS)
	@warning_ignore("return_value_discarded")
	assert_int(vignette.get_total_triangle_count()).is_greater(8000)
	@warning_ignore("return_value_discarded")
	assert_int(vignette.get_total_triangle_count()).is_less_equal(MAX_TOTAL_TRIS)
	@warning_ignore("return_value_discarded")
	assert_float(vignette.get_vignette_volume()).is_less_equal(MAX_VOLUME_M3)

	var cols: Array[CollisionShape3D] = vignette.get_collision_shapes()
	@warning_ignore("return_value_discarded")
	assert_int(cols.size()).is_equal(3)
	for col: CollisionShape3D in cols:
		@warning_ignore("return_value_discarded")
		assert_object(col.owner).is_null()
		@warning_ignore("return_value_discarded")
		assert_bool(col.shape is SphereShape3D).is_true()
		@warning_ignore("return_value_discarded")
		assert_bool(col.scale.is_equal_approx(Vector3.ONE)).is_true()
		@warning_ignore("return_value_discarded")
		assert_bool(col.disabled).is_false()

	# Preset switch mutates per-instance crystal material only, never shared .tres.
	vignette.set_lighting_preset(GymKarstVignette.PRESET_NIGHT)
	var crystal_mat: ShaderMaterial = vignette.get_crystal_material_instance()
	@warning_ignore("return_value_discarded")
	assert_object(crystal_mat).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_bool(crystal_mat != SHARED_CRYSTAL_MATERIAL).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(_read_shader_float(crystal_mat, &"emission_energy")).is_equal_approx(1.55, 0.01)
	@warning_ignore("return_value_discarded")
	assert_float(_read_shader_float(SHARED_CRYSTAL_MATERIAL, &"emission_energy")).is_equal_approx(
		0.25,
		0.01,
	)

	# PRE_SAVE clears all generated meshes & colliders; POST_SAVE restores them cleanly.
	vignette.notification(Node.NOTIFICATION_EDITOR_PRE_SAVE)
	@warning_ignore("return_value_discarded")
	assert_int(vignette.get_draw_call_count()).is_equal(0)
	@warning_ignore("return_value_discarded")
	assert_int(vignette.get_collision_shapes().size()).is_equal(0)

	vignette.notification(Node.NOTIFICATION_EDITOR_POST_SAVE)
	@warning_ignore("return_value_discarded")
	assert_int(vignette.get_draw_call_count()).is_equal(EXPECTED_DRAW_CALLS)
	@warning_ignore("return_value_discarded")
	assert_int(vignette.get_collision_shapes().size()).is_equal(3)


func test_stage_f5_toggle_vignette_colliders_and_plinth_moss_isolation() -> void:
	var instance: Node = STAGE_SCENE.instantiate()
	@warning_ignore("return_value_discarded")
	auto_free(instance)
	add_child(instance)

	var stage: GymMetricsStage = instance as GymMetricsStage
	var vignette: GymKarstVignette = stage.get_karst_vignette()
	var archway: GymStylizedArchway = (
		stage.get_node("ScaleRulers/DoorwayArchway") as GymStylizedArchway
	)
	var arch_mesh: MeshInstance3D = archway.get_arch_mesh_instance()
	var arch_mat: ShaderMaterial = arch_mesh.get_surface_override_material(0) as ShaderMaterial
	var probe: ReflectionProbe = (stage.get_node("EnvironmentRig/LookdevProbe") as ReflectionProbe)

	@warning_ignore("return_value_discarded")
	assert_object(vignette).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_object(arch_mat).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_bool(arch_mat != SHARED_MASONRY_MATERIAL).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(vignette.visible).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(probe.visible).is_true()
	@warning_ignore("return_value_discarded")
	assert_int(probe.update_mode).is_equal(ReflectionProbe.UPDATE_ONCE)
	@warning_ignore("return_value_discarded")
	assert_float(_read_shader_float(arch_mat, &"ground_moss_strength")).is_greater(0.5)
	for col: CollisionShape3D in vignette.get_collision_shapes():
		@warning_ignore("return_value_discarded")
		assert_bool(col.disabled).is_false()

	# F5 Patch Off hides vignette, disables boulder colliders, clears plinth moss,
	# and never mutates shared mat_karst_arch_masonry.tres.
	stage.set_lookdev_patch_visible(false)
	@warning_ignore("return_value_discarded")
	assert_bool(vignette.visible).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(probe.visible).is_false()
	@warning_ignore("return_value_discarded")
	assert_float(_read_shader_float(arch_mat, &"ground_moss_strength")).is_equal_approx(0.0, 0.001)
	var shared_moss: float = _read_shader_float(SHARED_MASONRY_MATERIAL, &"ground_moss_strength")
	@warning_ignore("return_value_discarded")
	assert_float(shared_moss).is_equal_approx(0.0, 0.001)
	for col: CollisionShape3D in vignette.get_collision_shapes():
		@warning_ignore("return_value_discarded")
		assert_bool(col.disabled).is_true()

	# F5 Patch On restores vignette, colliders, probe, and archway plinth moss.
	stage.set_lookdev_patch_visible(true)
	@warning_ignore("return_value_discarded")
	assert_bool(vignette.visible).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(probe.visible).is_true()
	@warning_ignore("return_value_discarded")
	assert_int(probe.update_mode).is_equal(ReflectionProbe.UPDATE_ONCE)
	@warning_ignore("return_value_discarded")
	assert_float(_read_shader_float(arch_mat, &"ground_moss_strength")).is_greater(0.5)
	for col: CollisionShape3D in vignette.get_collision_shapes():
		@warning_ignore("return_value_discarded")
		assert_bool(col.disabled).is_false()

	# Lighting preset switch nudges ReflectionProbe origin_offset.y to refresh UPDATE_ONCE.
	var offset_before: float = probe.origin_offset.y
	stage.set_lighting_preset(GymMetricsStage.LightingPreset.COOL_NIGHT)
	@warning_ignore("return_value_discarded")
	assert_bool(not is_equal_approx(probe.origin_offset.y, offset_before)).is_true()


func _read_shader_float(mat: ShaderMaterial, param: StringName) -> float:
	var val: Variant = mat.get_shader_parameter(param)
	if val is float:
		var out_f: float = val
		return out_f
	if val is int:
		var out_i: int = val
		return float(out_i)
	return 0.0
