## Unit tests for ZoneCameraPolicy and MovementInputGate.
extends GdUnitTestSuite

var _spawned_controls: Array[Control] = []


func after_test() -> void:
	for control: Control in _spawned_controls:
		if not is_instance_valid(control):
			continue
		if control.get_parent() == self:
			remove_child(control)
		control.free()
	_spawned_controls.clear()


func test_policy_single_view_bit_and_allow_mask() -> void:
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(ZoneCameraPolicy.VIEW_THIRD_PERSON)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(ZoneCameraPolicy.VIEW_TACTICAL)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(1 << 2)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(0)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(-1)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(-2)).is_false()

	var both: int = ZoneCameraPolicy.VIEW_THIRD_PERSON | ZoneCameraPolicy.VIEW_TACTICAL
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(both)).is_false()

	var policy: ZoneCameraPolicy = ZoneCameraPolicy.create_buildable_parcel(
		Vector2(-10.0, -10.0),
		Vector2(10.0, 10.0),
	)
	@warning_ignore("return_value_discarded")
	assert_bool(policy.is_view_allowed(ZoneCameraPolicy.VIEW_THIRD_PERSON)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(policy.is_view_allowed(ZoneCameraPolicy.VIEW_TACTICAL)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(policy.is_view_allowed(both)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(policy.is_view_allowed(0)).is_false()

	policy.allowed_view_mask = -1
	@warning_ignore("return_value_discarded")
	assert_bool(policy.is_view_allowed(ZoneCameraPolicy.VIEW_THIRD_PERSON)).is_false()


func test_policy_enforces_u32_view_mask_range() -> void:
	var bit_31: int = 1 << 31
	var bit_32: int = 1 << 32
	var high_mixed: int = bit_32 | ZoneCameraPolicy.VIEW_THIRD_PERSON

	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(bit_31)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(bit_32)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(ZoneCameraPolicy.is_single_view_bit(high_mixed)).is_false()

	var high_valid: ZoneCameraPolicy = ZoneCameraPolicy.new()
	high_valid.allowed_view_mask = bit_31
	high_valid.default_view_id = bit_31
	@warning_ignore("return_value_discarded")
	assert_bool(high_valid.is_view_allowed(bit_31)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(high_valid.is_valid()).is_true()

	var high_overflow: ZoneCameraPolicy = ZoneCameraPolicy.new()
	high_overflow.allowed_view_mask = bit_32
	high_overflow.default_view_id = bit_32
	@warning_ignore("return_value_discarded")
	assert_bool(high_overflow.is_view_allowed(bit_32)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(high_overflow.is_valid()).is_false()

	var mixed_overflow: ZoneCameraPolicy = ZoneCameraPolicy.new()
	mixed_overflow.allowed_view_mask = high_mixed
	mixed_overflow.default_view_id = ZoneCameraPolicy.VIEW_THIRD_PERSON
	@warning_ignore("return_value_discarded")
	assert_bool(mixed_overflow.is_view_allowed(ZoneCameraPolicy.VIEW_THIRD_PERSON)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(mixed_overflow.is_valid()).is_false()


func test_policy_resolve_view_id_fallbacks() -> void:
	var tp: int = ZoneCameraPolicy.VIEW_THIRD_PERSON
	var tac: int = ZoneCameraPolicy.VIEW_TACTICAL
	var parcel: ZoneCameraPolicy = ZoneCameraPolicy.create_buildable_parcel(
		Vector2(-20.0, -20.0),
		Vector2(20.0, 20.0),
	)
	@warning_ignore("return_value_discarded")
	assert_int(parcel.resolve_view_id(tac, tp)).is_equal(tac)
	@warning_ignore("return_value_discarded")
	assert_int(parcel.resolve_view_id(tp | tac, tac)).is_equal(tac)

	var explore: ZoneCameraPolicy = ZoneCameraPolicy.create_explore_only()
	@warning_ignore("return_value_discarded")
	assert_int(explore.resolve_view_id(tac, tp)).is_equal(tp)
	@warning_ignore("return_value_discarded")
	assert_int(explore.resolve_view_id(tac, tac)).is_equal(tp)

	var tac_only: ZoneCameraPolicy = ZoneCameraPolicy.new()
	tac_only.allowed_view_mask = tac
	tac_only.default_view_id = tac
	@warning_ignore("return_value_discarded")
	assert_int(tac_only.resolve_view_id(tp, tp)).is_equal(tac)

	var broken: ZoneCameraPolicy = ZoneCameraPolicy.new()
	broken.allowed_view_mask = 0
	broken.default_view_id = tac
	@warning_ignore("return_value_discarded")
	assert_int(broken.resolve_view_id(tac, tac)).is_equal(tp)


func test_policy_clamps_normal_and_non_finite_inputs() -> void:
	var policy: ZoneCameraPolicy = ZoneCameraPolicy.create_buildable_parcel(
		Vector2(-15.0, -25.0),
		Vector2(30.0, 40.0),
	)
	var pan_ok: Vector2 = policy.clamp_pan_xz(Vector2(50.0, -90.0))
	@warning_ignore("return_value_discarded")
	assert_vector(pan_ok).is_equal(Vector2(30.0, -25.0))

	var pan_bad: Vector2 = policy.clamp_pan_xz(Vector2(NAN, INF))
	@warning_ignore("return_value_discarded")
	assert_bool(is_finite(pan_bad.x) and is_finite(pan_bad.y)).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(pan_bad.x).is_between(-15.0, 30.0)
	@warning_ignore("return_value_discarded")
	assert_float(pan_bad.y).is_equal_approx(40.0, 1e-5)

	@warning_ignore("return_value_discarded")
	assert_float(policy.clamp_zoom(0.5)).is_equal_approx(2.0, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(policy.clamp_zoom(INF)).is_equal_approx(12.0, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(policy.clamp_zoom(-INF)).is_equal_approx(2.0, 1e-5)
	var zoom_nan: float = policy.clamp_zoom(NAN)
	@warning_ignore("return_value_discarded")
	assert_bool(is_finite(zoom_nan)).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(zoom_nan).is_between(2.0, 12.0)

	@warning_ignore("return_value_discarded")
	assert_float(policy.clamp_pitch_deg(-90.0)).is_equal_approx(-65.0, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(policy.clamp_pitch_deg(INF)).is_equal_approx(75.0, 1e-5)
	var pitch_nan: float = policy.clamp_pitch_deg(NAN)
	@warning_ignore("return_value_discarded")
	assert_bool(is_finite(pitch_nan)).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(pitch_nan).is_between(-65.0, 75.0)


func test_policy_clamps_inverted_bounds_safely() -> void:
	var inverted: ZoneCameraPolicy = ZoneCameraPolicy.new()
	inverted.bounds_min_xz = Vector2(20.0, 10.0)
	inverted.bounds_max_xz = Vector2(-5.0, -10.0)
	inverted.min_zoom = 18.0
	inverted.max_zoom = 4.0
	inverted.min_pitch_deg = 50.0
	inverted.max_pitch_deg = -20.0

	@warning_ignore("return_value_discarded")
	assert_vector(inverted.clamp_pan_xz(Vector2(100.0, -100.0))).is_equal(Vector2(20.0, -10.0))
	@warning_ignore("return_value_discarded")
	assert_float(inverted.clamp_zoom(1.0)).is_equal_approx(4.0, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(inverted.clamp_zoom(99.0)).is_equal_approx(18.0, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(inverted.clamp_pitch_deg(0.0)).is_equal_approx(0.0, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(inverted.clamp_pitch_deg(-80.0)).is_equal_approx(-20.0, 1e-5)


func test_policy_clamps_corrupt_non_finite_bounds_safely() -> void:
	var corrupt: ZoneCameraPolicy = ZoneCameraPolicy.new()
	corrupt.bounds_min_xz = Vector2(NAN, INF)
	corrupt.bounds_max_xz = Vector2(10.0, -INF)
	var corrupt_pan: Vector2 = corrupt.clamp_pan_xz(Vector2(3.0, INF))
	@warning_ignore("return_value_discarded")
	assert_float(corrupt_pan.x).is_equal_approx(10.0, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_bool(is_finite(corrupt_pan.y)).is_true()

	corrupt.min_zoom = NAN
	corrupt.max_zoom = INF
	corrupt.min_pitch_deg = NAN
	corrupt.max_pitch_deg = -INF
	@warning_ignore("return_value_discarded")
	assert_float(corrupt.clamp_zoom(-5.0)).is_equal_approx(ZoneCameraPolicy.DEFAULT_MIN_ZOOM, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(corrupt.clamp_zoom(50.0)).is_equal_approx(ZoneCameraPolicy.DEFAULT_MAX_ZOOM, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(corrupt.clamp_zoom(NAN)).is_equal_approx(ZoneCameraPolicy.DEFAULT_MIN_ZOOM, 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(corrupt.clamp_pitch_deg(-120.0)).is_equal_approx(
		ZoneCameraPolicy.DEFAULT_MIN_PITCH_DEG,
		1e-5,
	)
	@warning_ignore("return_value_discarded")
	assert_float(corrupt.clamp_pitch_deg(120.0)).is_equal_approx(
		ZoneCameraPolicy.DEFAULT_MAX_PITCH_DEG,
		1e-5,
	)
	@warning_ignore("return_value_discarded")
	assert_float(corrupt.clamp_pitch_deg(NAN)).is_equal_approx(0.0, 1e-5)


func test_policy_validation_and_factory_presets() -> void:
	var explore: ZoneCameraPolicy = ZoneCameraPolicy.create_explore_only()
	@warning_ignore("return_value_discarded")
	assert_bool(explore.is_valid()).is_true()
	@warning_ignore("return_value_discarded")
	assert_int(explore.allowed_view_mask).is_equal(ZoneCameraPolicy.VIEW_THIRD_PERSON)
	@warning_ignore("return_value_discarded")
	assert_int(explore.default_view_id).is_equal(ZoneCameraPolicy.VIEW_THIRD_PERSON)

	var parcel: ZoneCameraPolicy = ZoneCameraPolicy.create_buildable_parcel(
		Vector2(-40.0, -30.0),
		Vector2(40.0, 30.0),
	)
	@warning_ignore("return_value_discarded")
	assert_bool(parcel.is_valid()).is_true()
	@warning_ignore("return_value_discarded")
	assert_int(parcel.allowed_view_mask).is_equal(
		ZoneCameraPolicy.VIEW_THIRD_PERSON | ZoneCameraPolicy.VIEW_TACTICAL,
	)
	@warning_ignore("return_value_discarded")
	assert_int(parcel.default_view_id).is_equal(ZoneCameraPolicy.VIEW_THIRD_PERSON)
	@warning_ignore("return_value_discarded")
	assert_vector(parcel.bounds_min_xz).is_equal(Vector2(-40.0, -30.0))
	@warning_ignore("return_value_discarded")
	assert_vector(parcel.bounds_max_xz).is_equal(Vector2(40.0, 30.0))


func test_policy_is_valid_rejects_bad_mask_and_bounds() -> void:
	var zero_mask: ZoneCameraPolicy = ZoneCameraPolicy.new()
	zero_mask.allowed_view_mask = 0
	@warning_ignore("return_value_discarded")
	assert_bool(zero_mask.is_valid()).is_false()

	var neg_mask: ZoneCameraPolicy = ZoneCameraPolicy.new()
	neg_mask.allowed_view_mask = -1
	@warning_ignore("return_value_discarded")
	assert_bool(neg_mask.is_valid()).is_false()

	var bad_default: ZoneCameraPolicy = ZoneCameraPolicy.create_explore_only()
	bad_default.default_view_id = ZoneCameraPolicy.VIEW_TACTICAL
	@warning_ignore("return_value_discarded")
	assert_bool(bad_default.is_valid()).is_false()

	var multi_default: ZoneCameraPolicy = ZoneCameraPolicy.create_buildable_parcel(
		Vector2.ZERO,
		Vector2.ONE,
	)
	multi_default.default_view_id = (
		ZoneCameraPolicy.VIEW_THIRD_PERSON | ZoneCameraPolicy.VIEW_TACTICAL
	)
	@warning_ignore("return_value_discarded")
	assert_bool(multi_default.is_valid()).is_false()

	var bad_bounds: ZoneCameraPolicy = ZoneCameraPolicy.create_buildable_parcel(
		Vector2(10.0, 0.0),
		Vector2(-10.0, 0.0),
	)
	@warning_ignore("return_value_discarded")
	assert_bool(bad_bounds.is_valid()).is_false()

	var nan_bounds: ZoneCameraPolicy = ZoneCameraPolicy.create_buildable_parcel(
		Vector2(NAN, 0.0),
		Vector2(10.0, 10.0),
	)
	@warning_ignore("return_value_discarded")
	assert_bool(nan_bounds.is_valid()).is_false()


func test_policy_is_valid_rejects_bad_zoom_and_pitch() -> void:
	var zero_zoom: ZoneCameraPolicy = ZoneCameraPolicy.new()
	zero_zoom.min_zoom = 0.0
	@warning_ignore("return_value_discarded")
	assert_bool(zero_zoom.is_valid()).is_false()

	var inverted_zoom: ZoneCameraPolicy = ZoneCameraPolicy.new()
	inverted_zoom.min_zoom = 10.0
	inverted_zoom.max_zoom = 5.0
	@warning_ignore("return_value_discarded")
	assert_bool(inverted_zoom.is_valid()).is_false()

	var inf_zoom: ZoneCameraPolicy = ZoneCameraPolicy.new()
	inf_zoom.max_zoom = INF
	@warning_ignore("return_value_discarded")
	assert_bool(inf_zoom.is_valid()).is_false()

	var pitch_low: ZoneCameraPolicy = ZoneCameraPolicy.new()
	pitch_low.min_pitch_deg = -90.0
	@warning_ignore("return_value_discarded")
	assert_bool(pitch_low.is_valid()).is_false()

	var pitch_high: ZoneCameraPolicy = ZoneCameraPolicy.new()
	pitch_high.max_pitch_deg = 89.5
	@warning_ignore("return_value_discarded")
	assert_bool(pitch_high.is_valid()).is_false()

	var pitch_inv: ZoneCameraPolicy = ZoneCameraPolicy.new()
	pitch_inv.min_pitch_deg = 30.0
	pitch_inv.max_pitch_deg = 10.0
	@warning_ignore("return_value_discarded")
	assert_bool(pitch_inv.is_valid()).is_false()


func test_gate_modal_blocker_token_lifecycle() -> void:
	var gate: MovementInputGate = MovementInputGate.new()
	gate.push_modal_blocker(&"", true)
	@warning_ignore("return_value_discarded")
	assert_bool(gate.has_modal_blockers()).is_false()
	@warning_ignore("return_value_discarded")
	assert_int(gate.modal_blocker_count()).is_equal(0)

	gate.push_modal_blocker(&"inventory", true)
	gate.push_modal_blocker(&"inventory", true)
	@warning_ignore("return_value_discarded")
	assert_int(gate.modal_blocker_count()).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_bool(gate.has_modal_blocker(&"inventory")).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.has_movement_blocking_modal()).is_true()

	gate.push_modal_blocker(&"inventory", false)
	@warning_ignore("return_value_discarded")
	assert_int(gate.modal_blocker_count()).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_bool(gate.has_movement_blocking_modal()).is_false()

	gate.push_modal_blocker(&"inventory", true)
	@warning_ignore("return_value_discarded")
	assert_int(gate.modal_blocker_count()).is_equal(1)
	@warning_ignore("return_value_discarded")
	assert_bool(gate.has_movement_blocking_modal()).is_true()

	gate.pop_modal_blocker(&"unknown_modal")
	gate.push_modal_blocker(&"dialog", true)
	@warning_ignore("return_value_discarded")
	assert_int(gate.modal_blocker_count()).is_equal(2)
	gate.pop_modal_blocker(&"inventory")
	@warning_ignore("return_value_discarded")
	assert_bool(gate.has_modal_blocker(&"inventory")).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.has_modal_blocker(&"dialog")).is_true()

	gate.clear_modal_blockers()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.has_modal_blockers()).is_false()
	@warning_ignore("return_value_discarded")
	assert_int(gate.modal_blocker_count()).is_equal(0)


func test_gate_non_movement_blocking_modal_releases_cursor_only() -> void:
	var gate: MovementInputGate = MovementInputGate.new()
	var tp: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.third_person()
	var tac: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.tactical()

	gate.push_modal_blocker(&"radial_menu", false)
	@warning_ignore("return_value_discarded")
	assert_bool(gate.should_release_cursor()).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_camera_look()).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_mmb_orbit(tp)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_view_toggle()).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_scroll_zoom(tp)).is_false()

	var move: MovementInputGate.AvatarInput = gate.gate_avatar_input(
		Vector2(0.0, -1.0),
		true,
		false,
		false,
		tp,
	)
	@warning_ignore("return_value_discarded")
	assert_bool(move.blocked).is_false()
	@warning_ignore("return_value_discarded")
	assert_vector(move.move_axis).is_equal(Vector2(0.0, -1.0))
	@warning_ignore("return_value_discarded")
	assert_int(move.flags).is_equal(MovementSimBridge.FLAG_SPRINT)
	@warning_ignore("return_value_discarded")
	assert_vector(gate.gate_pan_input(Vector2(1.0, 0.0), tac)).is_equal(Vector2(1.0, 0.0))


func test_gate_movement_blocking_modal_precedence() -> void:
	var gate: MovementInputGate = MovementInputGate.new()
	var tp: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.third_person()

	gate.push_modal_blocker(&"radial_menu", false)
	gate.push_modal_blocker(&"pause_menu", true)
	var blocked: MovementInputGate.AvatarInput = gate.gate_avatar_input(
		Vector2(0.0, -1.0),
		true,
		true,
		true,
		tp,
	)
	@warning_ignore("return_value_discarded")
	assert_bool(blocked.blocked).is_true()
	@warning_ignore("return_value_discarded")
	assert_vector(blocked.move_axis).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_int(blocked.flags).is_equal(0)

	gate.pop_modal_blocker(&"pause_menu")
	var resumed: MovementInputGate.AvatarInput = gate.gate_avatar_input(
		Vector2(0.0, -1.0),
		false,
		false,
		false,
		tp,
	)
	@warning_ignore("return_value_discarded")
	assert_bool(resumed.blocked).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.should_release_cursor()).is_true()


func test_gate_text_focus_controls_in_scene_tree() -> void:
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_control(null)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_active(null)).is_false()

	var line_edit: LineEdit = _spawn_control(LineEdit.new()) as LineEdit
	var text_edit: TextEdit = _spawn_control(TextEdit.new()) as TextEdit
	var code_edit: CodeEdit = _spawn_control(CodeEdit.new()) as CodeEdit
	var button: Button = _spawn_control(Button.new()) as Button
	var vp: Viewport = get_viewport()

	line_edit.grab_focus()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_control(line_edit)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_active(vp)).is_true()

	text_edit.grab_focus()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_control(text_edit)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_active(vp)).is_true()

	code_edit.grab_focus()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_control(code_edit)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_active(vp)).is_true()

	button.grab_focus()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_control(button)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_active(vp)).is_false()

	line_edit.grab_focus()
	line_edit.queue_free()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_control(line_edit)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(MovementInputGate.is_text_focus_active(vp)).is_false()


func test_gate_avatar_diagonal_clamp_and_flag_packing() -> void:
	var gate: MovementInputGate = MovementInputGate.new()
	var tp: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.third_person()

	var diag: MovementInputGate.AvatarInput = gate.gate_avatar_input(
		Vector2(1.0, 1.0),
		true,
		true,
		true,
		tp,
	)
	@warning_ignore("return_value_discarded")
	assert_bool(diag.blocked).is_false()
	@warning_ignore("return_value_discarded")
	assert_float(diag.move_axis.length()).is_less_equal(1.0 + 1e-5)
	@warning_ignore("return_value_discarded")
	assert_float(diag.move_axis.length()).is_equal_approx(1.0, 1e-5)
	var all_flags: int = (
		MovementSimBridge.FLAG_SPRINT | MovementSimBridge.FLAG_JUMP_PRESSED
		| MovementSimBridge.FLAG_STRAFE_LOCK
	)
	@warning_ignore("return_value_discarded")
	assert_int(diag.flags).is_equal(all_flags)

	var sprint_only: MovementInputGate.AvatarInput = gate.gate_avatar_input(
		Vector2(0.3, -0.4),
		true,
		false,
		false,
		tp,
	)
	@warning_ignore("return_value_discarded")
	assert_vector(sprint_only.move_axis).is_equal(Vector2(0.3, -0.4))
	@warning_ignore("return_value_discarded")
	assert_int(sprint_only.flags).is_equal(MovementSimBridge.FLAG_SPRINT)


func test_gate_sanitize_move_axis_and_avatar_zero_factory() -> void:
	@warning_ignore("return_value_discarded")
	assert_vector(MovementInputGate.sanitize_move_axis(Vector2(NAN, 1.0))).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_vector(MovementInputGate.sanitize_move_axis(Vector2(0.0, INF))).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_vector(MovementInputGate.sanitize_move_axis(Vector2(-INF, 0.0))).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_vector(MovementInputGate.sanitize_move_axis(Vector2(-INF, -INF))).is_equal(Vector2.ZERO)

	var zero_unblocked: MovementInputGate.AvatarInput = MovementInputGate.AvatarInput.zero(false)
	@warning_ignore("return_value_discarded")
	assert_bool(zero_unblocked.blocked).is_false()
	@warning_ignore("return_value_discarded")
	assert_vector(zero_unblocked.move_axis).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_int(zero_unblocked.flags).is_equal(0)


func test_gate_avatar_blocks_tactical_null_and_text_focus() -> void:
	var gate: MovementInputGate = MovementInputGate.new()
	var tp: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.third_person()
	var tac: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.tactical()

	var tac_res: MovementInputGate.AvatarInput = gate.gate_avatar_input(
		Vector2(0.0, -1.0),
		true,
		true,
		false,
		tac,
	)
	_assert_blocked_avatar(tac_res)

	var null_res: MovementInputGate.AvatarInput = gate.gate_avatar_input(
		Vector2(1.0, 0.0),
		false,
		true,
		false,
		null,
	)
	_assert_blocked_avatar(null_res)

	var focus_res: MovementInputGate.AvatarInput = gate.gate_avatar_input(
		Vector2(1.0, 0.0),
		true,
		true,
		true,
		tp,
		true,
	)
	_assert_blocked_avatar(focus_res)


func test_gate_pan_routing_and_blockers() -> void:
	var gate: MovementInputGate = MovementInputGate.new()
	var tp: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.third_person()
	var tac: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.tactical()

	var tac_pan: Vector2 = gate.gate_pan_input(Vector2(1.0, -1.0), tac)
	@warning_ignore("return_value_discarded")
	assert_float(tac_pan.length()).is_equal_approx(1.0, 1e-5)

	@warning_ignore("return_value_discarded")
	assert_vector(gate.gate_pan_input(Vector2(1.0, 0.0), tp)).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_vector(gate.gate_pan_input(Vector2(1.0, 0.0), null)).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_vector(gate.gate_pan_input(Vector2(1.0, 0.0), tac, true)).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_vector(gate.gate_pan_input(Vector2(NAN, 1.0), tac)).is_equal(Vector2.ZERO)

	gate.push_modal_blocker(&"build_confirm", true)
	@warning_ignore("return_value_discarded")
	assert_vector(gate.gate_pan_input(Vector2(1.0, 0.0), tac)).is_equal(Vector2.ZERO)


func test_gate_camera_look_orbit_zoom_and_live_samplers() -> void:
	var gate: MovementInputGate = MovementInputGate.new()
	var tp: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.third_person()
	var tac: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.tactical()

	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_camera_look()).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_mmb_orbit(tp)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_mmb_orbit(null)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_scroll_zoom(tp)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_scroll_zoom(tp, true, false, false)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_scroll_zoom(tp, false, true, false)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_scroll_zoom(tp, false, false, true)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_view_toggle()).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_view_toggle(true)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.should_release_cursor()).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.should_release_cursor(true)).is_true()

	var edit: LineEdit = _spawn_control(LineEdit.new()) as LineEdit
	edit.grab_focus()
	var live_blocked: MovementInputGate.AvatarInput = gate.sample_live_avatar_input(
		tp,
		get_viewport(),
	)
	@warning_ignore("return_value_discarded")
	assert_bool(live_blocked.blocked).is_true()
	@warning_ignore("return_value_discarded")
	assert_vector(gate.sample_live_pan_input(tac, get_viewport())).is_equal(Vector2.ZERO)

	edit.release_focus()
	var live_open: MovementInputGate.AvatarInput = gate.sample_live_avatar_input(tp, get_viewport())
	@warning_ignore("return_value_discarded")
	assert_bool(live_open.blocked).is_false()


func test_gate_capability_toggles_and_null_viewport_samplers() -> void:
	var gate: MovementInputGate = MovementInputGate.new()
	var tp: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.third_person()
	var tac: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.tactical()

	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_scroll_zoom(null)).is_false()

	var custom: MovementInputGate.ViewCapabilities = MovementInputGate.ViewCapabilities.new()
	custom.allows_mmb_yaw_orbit = false
	custom.allows_scroll_zoom = false
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_mmb_orbit(custom)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(gate.allows_scroll_zoom(custom)).is_false()

	var null_vp_avatar: MovementInputGate.AvatarInput = gate.sample_live_avatar_input(tp, null)
	@warning_ignore("return_value_discarded")
	assert_bool(null_vp_avatar.blocked).is_false()
	@warning_ignore("return_value_discarded")
	assert_vector(null_vp_avatar.move_axis).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_vector(gate.sample_live_pan_input(tac, null)).is_equal(Vector2.ZERO)


func _spawn_control(control: Control) -> Control:
	add_child(control)
	_spawned_controls.append(control)
	return control


func _assert_blocked_avatar(result: MovementInputGate.AvatarInput) -> void:
	@warning_ignore("return_value_discarded")
	assert_bool(result.blocked).is_true()
	@warning_ignore("return_value_discarded")
	assert_vector(result.move_axis).is_equal(Vector2.ZERO)
	@warning_ignore("return_value_discarded")
	assert_int(result.flags).is_equal(0)
