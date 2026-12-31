extends GdUnitTestSuite

const DRAWER_SCENE: PackedScene = preload("res://gyms/_shared/gym_tools_drawer.tscn")
const STAGE_SCENE: PackedScene = preload("res://gyms/_shared/gym_metrics_stage.tscn")
const SHARED_FLOOR_MATERIAL: ShaderMaterial = preload(
	"res://gyms/_shared/materials/mat_gym_floor_karst.tres",
)


func test_drawer_default_state() -> void:
	var drawer: GymToolsDrawer = _spawn_drawer()

	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_drawer_open()).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_ui_hidden()).is_false()
	@warning_ignore("return_value_discarded")
	assert_int(drawer.get_latency_profile()).is_equal(GymToolsDrawer.LatencyProfile.LAN_0MS)
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_latency_label()).is_equal("0ms LAN")
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_patch_enabled()).is_true()
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_patch_button_text()).is_equal("Patch: On (F5)")
	@warning_ignore("return_value_discarded")
	assert_int(drawer.layer).is_equal(100)

	var patch_btn: Button = (
		drawer.get_node("HudRoot/DrawerPanel/ContentMargin/MainVBox/ControlsVBox/PatchButton")
		as Button
	)
	@warning_ignore("return_value_discarded")
	assert_object(patch_btn).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_float(patch_btn.custom_minimum_size.y).is_greater_equal(44.0)


func test_drawer_toggle_and_hide_restore() -> void:
	var drawer: GymToolsDrawer = _spawn_drawer()

	drawer.toggle_drawer()
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_drawer_open()).is_true()

	drawer.set_ui_hidden(true)
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_ui_hidden()).is_true()

	drawer.toggle_drawer()
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_ui_hidden()).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_drawer_open()).is_true()

	drawer.toggle_drawer()
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_drawer_open()).is_false()


func test_drawer_latency_profile_cycle_and_signal() -> void:
	var drawer: GymToolsDrawer = _spawn_drawer()
	var profiles: Array[int] = []
	var rtts: Array[int] = []
	var jitters: Array[int] = []
	var losses: Array[float] = []

	var on_changed: Callable = func(
		profile: GymToolsDrawer.LatencyProfile,
		rtt_ms: int,
		jitter_ms: int,
		loss_pct: float,
	) -> void:
		profiles.append(profile)
		rtts.append(rtt_ms)
		jitters.append(jitter_ms)
		losses.append(loss_pct)

	Signals.safe_connect(
		drawer.latency_profile_changed,
		on_changed,
		"test_drawer_latency_profile_cycle_and_signal",
	)

	drawer.cycle_latency_profile()
	@warning_ignore("return_value_discarded")
	assert_int(drawer.get_latency_profile()).is_equal(GymToolsDrawer.LatencyProfile.REGIONAL_80MS)
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_latency_label()).is_equal("80ms / 10ms / 0.5%")

	drawer.cycle_latency_profile()
	@warning_ignore("return_value_discarded")
	assert_int(drawer.get_latency_profile()).is_equal(GymToolsDrawer.LatencyProfile.HIGH_200MS)
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_latency_label()).is_equal("200ms / 40ms / 2.0%")

	drawer.cycle_latency_profile()
	@warning_ignore("return_value_discarded")
	assert_int(drawer.get_latency_profile()).is_equal(GymToolsDrawer.LatencyProfile.LAN_0MS)
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_latency_label()).is_equal("0ms LAN")

	@warning_ignore("return_value_discarded")
	assert_int(profiles.size()).is_equal(3)
	@warning_ignore("return_value_discarded")
	assert_int(rtts[0]).is_equal(80)
	@warning_ignore("return_value_discarded")
	assert_int(jitters[0]).is_equal(10)
	@warning_ignore("return_value_discarded")
	assert_float(losses[0]).is_equal_approx(0.5, 0.001)
	@warning_ignore("return_value_discarded")
	assert_int(rtts[1]).is_equal(200)
	@warning_ignore("return_value_discarded")
	assert_int(jitters[1]).is_equal(40)
	@warning_ignore("return_value_discarded")
	assert_float(losses[1]).is_equal_approx(2.0, 0.001)
	@warning_ignore("return_value_discarded")
	assert_int(rtts[2]).is_equal(0)
	@warning_ignore("return_value_discarded")
	assert_int(jitters[2]).is_equal(0)
	@warning_ignore("return_value_discarded")
	assert_float(losses[2]).is_equal_approx(0.0, 0.001)


func test_drawer_action_signals() -> void:
	var drawer: GymToolsDrawer = _spawn_drawer()
	var counts: Array[int] = [0, 0, 0, 0]

	Signals.safe_connect(
		drawer.reset_requested,
		func() -> void:
			counts[0] += 1,
		"test_drawer_action_signals.reset",
	)
	Signals.safe_connect(
		drawer.smoke_pass_requested,
		func() -> void:
			counts[1] += 1,
		"test_drawer_action_signals.smoke",
	)
	Signals.safe_connect(
		drawer.lighting_cycle_requested,
		func() -> void:
			counts[2] += 1,
		"test_drawer_action_signals.lighting",
	)
	Signals.safe_connect(
		drawer.patch_toggle_requested,
		func() -> void:
			counts[3] += 1,
		"test_drawer_action_signals.patch",
	)

	drawer.trigger_reset()
	drawer.trigger_smoke_pass()
	var lighting_btn: Button = (
		drawer.get_node("HudRoot/DrawerPanel/ContentMargin/MainVBox/ControlsVBox/LightingButton")
		as Button
	)
	lighting_btn.pressed.emit()
	var patch_btn: Button = (
		drawer.get_node("HudRoot/DrawerPanel/ContentMargin/MainVBox/ControlsVBox/PatchButton")
		as Button
	)
	patch_btn.pressed.emit()

	@warning_ignore("return_value_discarded")
	assert_int(counts[0]).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_int(counts[1]).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_int(counts[2]).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_int(counts[3]).is_equal(1)


func test_drawer_optional_telemetry() -> void:
	var drawer: GymToolsDrawer = _spawn_drawer()

	drawer.set_rust_tick_ms(1.45)
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_rust_tick_text()).contains("1.45 ms")

	drawer.set_player_telemetry(Vector3(1.5, 0.0, -2.5), 6.4, true, "ThirdPerson", "None")
	var telemetry: String = drawer.get_player_telemetry_text()
	@warning_ignore("return_value_discarded")
	assert_str(telemetry).contains("6.4 m/s")
	@warning_ignore("return_value_discarded")
	assert_str(telemetry).contains("Grounded: Yes")
	@warning_ignore("return_value_discarded")
	assert_str(telemetry).contains("View: ThirdPerson")


func test_drawer_hotkeys() -> void:
	var drawer: GymToolsDrawer = _spawn_drawer()
	var reset_count: Array[int] = [0]
	var smoke_count: Array[int] = [0]
	var patch_count: Array[int] = [0]

	Signals.safe_connect(
		drawer.reset_requested,
		func() -> void:
			reset_count[0] += 1,
		"test_drawer_hotkeys.reset",
	)
	Signals.safe_connect(
		drawer.smoke_pass_requested,
		func() -> void:
			smoke_count[0] += 1,
		"test_drawer_hotkeys.smoke",
	)
	Signals.safe_connect(
		drawer.patch_toggle_requested,
		func() -> void:
			patch_count[0] += 1,
		"test_drawer_hotkeys.patch",
	)

	var vp: Viewport = drawer.get_viewport()
	vp.push_input(_make_key_press(KEY_F1))
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_drawer_open()).is_true()

	vp.push_input(_make_key_press(KEY_QUOTELEFT))
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_drawer_open()).is_false()

	drawer.set_ui_hidden(true)
	vp.push_input(_make_key_press(KEY_F1))
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_ui_hidden()).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_drawer_open()).is_true()

	vp.push_input(_make_key_press(KEY_F2))
	vp.push_input(_make_key_press(KEY_F3))
	vp.push_input(_make_key_press(KEY_F4))
	vp.push_input(_make_key_press(KEY_F5))

	@warning_ignore("return_value_discarded")
	assert_int(reset_count[0]).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_int(drawer.get_latency_profile()).is_equal(GymToolsDrawer.LatencyProfile.REGIONAL_80MS)
	@warning_ignore("return_value_discarded")
	assert_int(smoke_count[0]).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_int(patch_count[0]).is_equal(1)


func test_stage_floor_and_mannequin_metrics() -> void:
	var stage: GymMetricsStage = _spawn_stage()

	var floor_collision: CollisionShape3D = (
		stage.get_node("FloorBody/FloorCollision") as CollisionShape3D
	)
	var floor_box: BoxShape3D = floor_collision.shape as BoxShape3D
	@warning_ignore("return_value_discarded")
	assert_object(floor_box).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_float(floor_box.size.x).is_equal_approx(64.0, 0.001)
	@warning_ignore("return_value_discarded")
	assert_float(floor_box.size.z).is_equal_approx(64.0, 0.001)

	var floor_top_y: float = floor_collision.position.y + floor_box.size.y * 0.5
	@warning_ignore("return_value_discarded")
	assert_float(floor_top_y).is_equal_approx(0.0, 0.001)

	var mannequin_mesh: MeshInstance3D = (
		stage.get_node("ScaleRulers/ScaleMannequin/BodyMesh") as MeshInstance3D
	)
	var capsule: CapsuleMesh = mannequin_mesh.mesh as CapsuleMesh
	@warning_ignore("return_value_discarded")
	assert_object(capsule).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_float(capsule.height).is_equal_approx(1.75, 0.001)
	@warning_ignore("return_value_discarded")
	assert_float(capsule.radius).is_equal_approx(0.35, 0.001)

	var mannequin_bottom_y: float = mannequin_mesh.position.y - capsule.height * 0.5
	@warning_ignore("return_value_discarded")
	assert_float(mannequin_bottom_y).is_equal_approx(0.0, 0.001)

	var archway: Node3D = stage.get_node("ScaleRulers/DoorwayArchway") as Node3D
	@warning_ignore("return_value_discarded")
	assert_object(archway).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_float(archway.position.x).is_equal_approx(-4.0, 0.001)
	@warning_ignore("return_value_discarded")
	assert_float(archway.position.z).is_equal_approx(0.0, 0.001)


func test_stage_scale_rulers_toggle() -> void:
	var stage: GymMetricsStage = _spawn_stage()
	var rulers: Node3D = stage.get_node("ScaleRulers") as Node3D
	var archway: Node = stage.get_node("ScaleRulers/DoorwayArchway")
	var archway_colliders: Array[CollisionShape3D] = []
	for child: Node in archway.get_children():
		if child is CollisionShape3D:
			archway_colliders.append(child as CollisionShape3D)

	@warning_ignore("return_value_discarded")
	assert_int(archway_colliders.size()).is_equal(5)
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_scale_rulers_visible()).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(rulers.visible).is_true()
	for col: CollisionShape3D in archway_colliders:
		@warning_ignore("return_value_discarded")
		assert_bool(col.disabled).is_false()

	stage.set_scale_rulers_visible(false)
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_scale_rulers_visible()).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(rulers.visible).is_false()
	for col: CollisionShape3D in archway_colliders:
		@warning_ignore("return_value_discarded")
		assert_bool(col.disabled).is_true()

	stage.set_scale_rulers_visible(true)
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_scale_rulers_visible()).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(rulers.visible).is_true()
	for col: CollisionShape3D in archway_colliders:
		@warning_ignore("return_value_discarded")
		assert_bool(col.disabled).is_false()


func test_stage_lighting_preset_cycle() -> void:
	var stage: GymMetricsStage = _spawn_stage()

	@warning_ignore("return_value_discarded")
	assert_int(stage.get_lighting_preset()).is_equal(
		GymMetricsStage.LightingPreset.NEUTRAL_DAYLIGHT,
	)
	@warning_ignore("return_value_discarded")
	assert_str(stage.get_lighting_label()).is_equal("Daylight")

	stage.cycle_lighting_preset()
	@warning_ignore("return_value_discarded")
	assert_int(stage.get_lighting_preset()).is_equal(GymMetricsStage.LightingPreset.WARM_SUNSET)
	@warning_ignore("return_value_discarded")
	assert_str(stage.get_lighting_label()).is_equal("Sunset")

	stage.cycle_lighting_preset()
	@warning_ignore("return_value_discarded")
	assert_int(stage.get_lighting_preset()).is_equal(GymMetricsStage.LightingPreset.COOL_NIGHT)
	@warning_ignore("return_value_discarded")
	assert_str(stage.get_lighting_label()).is_equal("Night")

	stage.cycle_lighting_preset()
	@warning_ignore("return_value_discarded")
	assert_int(stage.get_lighting_preset()).is_equal(
		GymMetricsStage.LightingPreset.NEUTRAL_DAYLIGHT,
	)
	@warning_ignore("return_value_discarded")
	assert_str(stage.get_lighting_label()).is_equal("Daylight")


func test_stage_lookdev_patch_toggle_and_isolation() -> void:
	var stage: GymMetricsStage = _spawn_stage()
	var drawer: GymToolsDrawer = stage.get_tools_drawer()
	var floor_mesh: MeshInstance3D = stage.get_node("FloorBody/FloorMesh") as MeshInstance3D
	var floor_mat: ShaderMaterial = floor_mesh.get_surface_override_material(0) as ShaderMaterial

	@warning_ignore("return_value_discarded")
	assert_object(floor_mat).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_bool(floor_mat != SHARED_FLOOR_MATERIAL).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_lookdev_patch_visible()).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(_read_patch_blend(floor_mat)).is_equal_approx(1.0, 0.001)
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_patch_enabled()).is_true()
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_patch_button_text()).is_equal("Patch: On (F5)")

	# Toggling off updates the instance material without mutating the shared .tres resource.
	stage.set_lookdev_patch_visible(false)
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_lookdev_patch_visible()).is_false()
	@warning_ignore("return_value_discarded")
	assert_float(_read_patch_blend(floor_mat)).is_equal_approx(0.0, 0.001)
	@warning_ignore("return_value_discarded")
	assert_float(_read_patch_blend(SHARED_FLOOR_MATERIAL)).is_equal_approx(1.0, 0.001)
	@warning_ignore("return_value_discarded")
	assert_bool(drawer.is_patch_enabled()).is_false()
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_patch_button_text()).is_equal("Patch: Off (F5)")

	# F5 hotkey toggles the lookdev patch back on through the drawer signal.
	var vp: Viewport = stage.get_viewport()
	vp.push_input(_make_key_press(KEY_F5))
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_lookdev_patch_visible()).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(_read_patch_blend(floor_mat)).is_equal_approx(1.0, 0.001)
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_patch_button_text()).is_equal("Patch: On (F5)")

	# PatchButton press toggles the lookdev patch cleanly.
	var patch_btn: Button = (
		drawer.get_node("HudRoot/DrawerPanel/ContentMargin/MainVBox/ControlsVBox/PatchButton")
		as Button
	)
	patch_btn.pressed.emit()
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_lookdev_patch_visible()).is_false()
	@warning_ignore("return_value_discarded")
	assert_float(_read_patch_blend(floor_mat)).is_equal_approx(0.0, 0.001)
	@warning_ignore("return_value_discarded")
	assert_str(drawer.get_patch_button_text()).is_equal("Patch: Off (F5)")

	# Lookdev patch state stays independent of show_scale_rulers.
	stage.set_lookdev_patch_visible(true)
	stage.set_scale_rulers_visible(false)
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_lookdev_patch_visible()).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(_read_patch_blend(floor_mat)).is_equal_approx(1.0, 0.001)

	stage.set_scale_rulers_visible(true)
	stage.set_lookdev_patch_visible(false)
	var rulers: Node3D = stage.get_node("ScaleRulers") as Node3D
	@warning_ignore("return_value_discarded")
	assert_bool(stage.is_scale_rulers_visible()).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(rulers.visible).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(_read_patch_blend(floor_mat)).is_equal_approx(0.0, 0.001)


func _read_patch_blend(mat: ShaderMaterial) -> float:
	var val: Variant = mat.get_shader_parameter(&"patch_blend")
	if val is float:
		var out: float = val
		return out
	if val is int:
		var out_i: int = val
		return float(out_i)
	return -1.0


func _spawn_drawer() -> GymToolsDrawer:
	var instance: Node = DRAWER_SCENE.instantiate()
	@warning_ignore("return_value_discarded")
	auto_free(instance)
	add_child(instance)
	return instance as GymToolsDrawer


func _spawn_stage() -> GymMetricsStage:
	var instance: Node = STAGE_SCENE.instantiate()
	@warning_ignore("return_value_discarded")
	auto_free(instance)
	add_child(instance)
	return instance as GymMetricsStage


func _make_key_press(keycode: Key) -> InputEventKey:
	var event: InputEventKey = InputEventKey.new()
	event.keycode = keycode
	event.pressed = true
	event.echo = false
	return event
