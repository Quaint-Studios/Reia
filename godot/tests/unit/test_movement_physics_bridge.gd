## Live headless Jolt physics integration suite for MovementSimBridge and RustCore.
## Verifies capsule pooling, floor landing, wall sliding, 30-degree ramp snap, ceiling bonk,
## OnlineClient/DedicatedServer parity, _exit_tree() teardown, and FFI boundary guards.
extends GdUnitTestSuite

const FIXED_DT: float = 1.0 / 60.0
const CAPSULE_HEIGHT: float = 1.75
const WALL_X: float = 2.0
const WALL_LIMIT_X: float = 1.66
const RAMP_X: float = -8.0
const RAMP_DEG: float = 30.0
const CEILING_X: float = -16.0
const CEILING_Y: float = 2.4

var _rust_core: RustCore = null
var _bridge: MovementSimBridge = null
var _peer_core: RustCore = null
var _peer_bridge: MovementSimBridge = null
var _arena: Node3D = null
var _stepper: PhysicsStepper = null


func before_test() -> void:
	_rust_core = RustCore.new()
	_bridge = MovementSimBridge.new()
	_arena = _build_arena()
	add_child(_arena)
	_stepper = PhysicsStepper.new()
	add_child(_stepper)
	await _flush_physics_frames(2)


func after_test() -> void:
	if _stepper != null:
		_stepper.stop()
	_dispose_pair(_bridge, _rust_core)
	_bridge = null
	_rust_core = null
	_dispose_pair(_peer_bridge, _peer_core)
	_peer_bridge = null
	_peer_core = null
	if _stepper != null:
		remove_child(_stepper)
		_stepper.free()
		_stepper = null
	if _arena != null:
		remove_child(_arena)
		_arena.free()
		_arena = null


func test_shared_capsule_pool_and_zero_rid_leaks() -> void:
	_init_sim(MovementSimBridge.SimMode.STANDALONE, 101)
	for i: int in range(4):
		var profile: MovementSimBridge.ProfileId = (
			MovementSimBridge.ProfileId.HUMAN
			if i % 2 == 0
			else MovementSimBridge.ProfileId.SPIRIT
		)
		_spawn_checked(i + 1, Vector3(float(i) * -1.5, 0.2, 4.0), profile, true)

	_assert_rid_counts(4, 1)
	var tick: int = await _step_ticks(3)
	@warning_ignore("return_value_discarded")
	assert_int(tick).is_equal(3)

	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.despawn_entity(2)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.despawn_entity(4)).is_true()
	_assert_rid_counts(2, 1)

	_bridge.shutdown()
	_assert_zero_rids_everywhere()


func test_live_jolt_floor_landing_and_gravity_zeroing() -> void:
	_init_sim(MovementSimBridge.SimMode.STANDALONE, 202)
	_spawn_checked(1, Vector3(0.0, 1.5, 0.0), MovementSimBridge.ProfileId.HUMAN, true)

	var tracked: TrackedRow = TrackedRow.new()
	var tick: int = await _step_ticks(
		45,
		Callable(),
		func() -> void:
			_record_row(_bridge.get_snapshot(), 1, tracked),
	)
	@warning_ignore("return_value_discarded")
	assert_int(tick).is_equal(45)
	@warning_ignore("return_value_discarded")
	assert_bool(tracked.seen).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(_has_flag(tracked, MovementSimBridge.STATE_ON_FLOOR)).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(tracked.vel.y).is_equal_approx(0.0, 1e-4)
	@warning_ignore("return_value_discarded")
	assert_float(tracked.pos.y).is_equal_approx(0.0, 0.02)


func test_live_jolt_wall_slide_and_zero_tunneling() -> void:
	_init_sim(MovementSimBridge.SimMode.STANDALONE, 303)
	_spawn_checked(1, Vector3(0.6, 0.05, 0.0), MovementSimBridge.ProfileId.HUMAN, true)
	var tracked: TrackedRow = await _settle_on_floor(1)

	var input_tick: Array[int] = [0]
	var max_x: Array[float] = [-INF]
	await _step_ticks(
		60,
		func() -> void:
			input_tick[0] += 1
			_push_checked(1, input_tick[0], Vector2(1.0, -1.0), MovementSimBridge.FLAG_SPRINT),
		func() -> void:
			_record_row(_bridge.get_snapshot(), 1, tracked)
			max_x[0] = maxf(max_x[0], tracked.pos.x),
	)

	@warning_ignore("return_value_discarded")
	assert_float(max_x[0]).is_less_equal(WALL_LIMIT_X)
	@warning_ignore("return_value_discarded")
	assert_float(tracked.pos.x).is_greater_equal(1.55)
	@warning_ignore("return_value_discarded")
	assert_float(tracked.pos.x).is_less_equal(WALL_LIMIT_X)
	@warning_ignore("return_value_discarded")
	assert_float(tracked.pos.z).is_less(-2.5)
	@warning_ignore("return_value_discarded")
	assert_bool(_has_flag(tracked, MovementSimBridge.STATE_ON_FLOOR)).is_true()


func test_live_jolt_ramp_uphill_and_downhill_floor_snap() -> void:
	_init_sim(MovementSimBridge.SimMode.STANDALONE, 404)
	_spawn_checked(1, Vector3(RAMP_X, 0.05, 1.2), MovementSimBridge.ProfileId.HUMAN, true)
	var tracked: TrackedRow = await _settle_on_floor(1)

	var input_tick: Array[int] = [0]
	var airborne_ticks: Array[int] = [0]
	await _drive_grounded(1, 55, Vector2(0.0, -1.0), input_tick, tracked, airborne_ticks)
	var summit_y: float = tracked.pos.y
	@warning_ignore("return_value_discarded")
	assert_float(summit_y).is_greater(1.0)
	@warning_ignore("return_value_discarded")
	assert_int(airborne_ticks[0]).is_equal(0)

	await _drive_grounded(1, 45, Vector2(0.0, 1.0), input_tick, tracked, airborne_ticks)
	@warning_ignore("return_value_discarded")
	assert_float(tracked.pos.y).is_less(summit_y - 0.8)
	@warning_ignore("return_value_discarded")
	assert_int(airborne_ticks[0]).is_equal(0)
	@warning_ignore("return_value_discarded")
	assert_bool(_has_flag(tracked, MovementSimBridge.STATE_ON_FLOOR)).is_true()


func test_live_jolt_ceiling_bonk_without_sticking() -> void:
	_init_sim(MovementSimBridge.SimMode.STANDALONE, 505)
	_spawn_checked(1, Vector3(CEILING_X, 0.05, 0.0), MovementSimBridge.ProfileId.HUMAN, true)
	var tracked: TrackedRow = await _settle_on_floor(1)

	var input_tick: Array[int] = [0]
	var max_feet_y: Array[float] = [0.0]
	var saw_bonk: Array[bool] = [false]
	await _step_ticks(
		45,
		func() -> void:
			input_tick[0] += 1
			var flags: int = MovementSimBridge.FLAG_JUMP_PRESSED if input_tick[0] == 1 else 0
			_push_checked(1, input_tick[0], Vector2.ZERO, flags),
		func() -> void:
			_record_row(_bridge.get_snapshot(), 1, tracked)
			max_feet_y[0] = maxf(max_feet_y[0], tracked.pos.y)
			if tracked.pos.y >= 0.50 and tracked.vel.y <= 0.0:
				saw_bonk[0] = true,
	)

	@warning_ignore("return_value_discarded")
	assert_float(max_feet_y[0]).is_greater_equal(0.55)
	@warning_ignore("return_value_discarded")
	assert_float(max_feet_y[0] + CAPSULE_HEIGHT).is_less_equal(CEILING_Y + 0.02)
	@warning_ignore("return_value_discarded")
	assert_bool(saw_bonk[0]).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(tracked.vel.y).is_less_equal(0.0)
	@warning_ignore("return_value_discarded")
	assert_float(tracked.pos.y).is_equal_approx(0.0, 0.02)
	@warning_ignore("return_value_discarded")
	assert_bool(_has_flag(tracked, MovementSimBridge.STATE_ON_FLOOR)).is_true()


func test_online_client_body_isolation_cached_snapshot_and_hard_snap() -> void:
	_init_sim(MovementSimBridge.SimMode.ONLINE_CLIENT, 606)
	var local_id: int = 10
	_spawn_checked(local_id, Vector3(0.0, 0.05, 0.0), MovementSimBridge.ProfileId.HUMAN, true)
	_spawn_checked(20, Vector3(-3.0, 0.0, 3.0), MovementSimBridge.ProfileId.HUMAN, false)
	_spawn_checked(30, Vector3(-5.0, 0.0, 3.0), MovementSimBridge.ProfileId.SPIRIT, false)
	_assert_rid_counts(1, 1)

	var input_tick: Array[int] = [0]
	await _step_intent(local_id, 1, Vector2(0.0, -1.0), input_tick)
	var snap_a: MovementSnapshot = _bridge.get_snapshot()
	var tick_a: int = snap_a.tick
	await _step_intent(local_id, 4, Vector2(0.0, -1.0), input_tick)
	var snap_b: MovementSnapshot = _bridge.get_snapshot()

	@warning_ignore("return_value_discarded")
	assert_int(tick_a).is_equal(0)
	@warning_ignore("return_value_discarded")
	assert_int(snap_b.tick).is_equal(4)
	_assert_same_snapshot(snap_a, snap_b)

	var snap_target: Vector3 = Vector3(-4.0, 0.0, -4.0)
	var pushed: bool = _bridge.push_correction(
		local_id,
		input_tick[0],
		snap_target,
		Vector3.ZERO,
		0.0,
		true,
	)
	@warning_ignore("return_value_discarded")
	assert_bool(pushed).is_true()

	await _step_intent(local_id, 1, Vector2.ZERO, input_tick)
	var snap_c: MovementSnapshot = _bridge.get_snapshot()
	_assert_same_snapshot(snap_a, snap_c)

	var row: TrackedRow = TrackedRow.new()
	_record_row(snap_c, local_id, row)
	@warning_ignore("return_value_discarded")
	assert_bool(row.seen).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(_has_flag(row, MovementSimBridge.STATE_HARD_SNAP)).is_true()
	@warning_ignore("return_value_discarded")
	assert_float(row.pos.distance_to(snap_target)).is_less(0.05)


func test_dedicated_server_ticks_without_snapshot_reads() -> void:
	_init_sim(MovementSimBridge.SimMode.DEDICATED_SERVER, 707)
	var ids: Array[int] = [101, 102, 103]
	for idx: int in range(ids.size()):
		var pos: Vector3 = Vector3(-2.0 * float(idx), 0.1, 4.0)
		_spawn_checked(ids[idx], pos, MovementSimBridge.ProfileId.HUMAN, false)
	_assert_rid_counts(3, 1)

	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.set_profile(102, MovementSimBridge.ProfileId.SPIRIT)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.set_speed_multiplier(101, 1.25)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.apply_knockback(103, Vector3(0.0, 2.0, -3.0))).is_true()

	var input_tick: Array[int] = [0]
	var final_tick: int = await _step_ticks(
		15,
		func() -> void:
			input_tick[0] += 1
			for nid: int in ids:
				_push_checked(nid, input_tick[0], Vector2(0.0, -1.0)),
	)

	@warning_ignore("return_value_discarded")
	assert_int(final_tick).is_equal(15)
	_assert_rid_counts(3, 1)
	_bridge.shutdown()
	_assert_zero_rids_everywhere()


func test_live_jolt_client_server_parity_zero_false_snaps_on_wall_and_ramp() -> void:
	_init_sim(MovementSimBridge.SimMode.ONLINE_CLIENT, 808)
	_init_peer_server(808)

	_spawn_checked(99, Vector3(-4.0, 0.0, 4.0), MovementSimBridge.ProfileId.HUMAN, false)
	var remote_ok: bool = _bridge.push_correction(99, 1, Vector3.ZERO, Vector3.ZERO, 0.0, true)
	@warning_ignore("return_value_discarded")
	assert_bool(remote_ok).is_false()

	var stats: ParityStats = ParityStats.new()
	_spawn_parity_pair(1, Vector3(0.6, 0.05, 0.0))
	await _run_parity_segment(1, 6, Vector2.ZERO, 0, stats)
	await _run_parity_segment(1, 45, Vector2(1.0, -1.0), MovementSimBridge.FLAG_SPRINT, stats)
	@warning_ignore("return_value_discarded")
	assert_float(stats.client.pos.x).is_greater_equal(1.55)
	@warning_ignore("return_value_discarded")
	assert_float(stats.client.pos.x).is_less_equal(WALL_LIMIT_X)
	@warning_ignore("return_value_discarded")
	assert_float(stats.client.pos.z).is_less(-1.5)

	_despawn_parity_pair(1)
	stats.reset_rows()
	_spawn_parity_pair(2, Vector3(RAMP_X, 0.05, 1.2))
	await _run_parity_segment(2, 6, Vector2.ZERO, 0, stats)
	await _run_parity_segment(2, 45, Vector2(0.0, -1.0), 0, stats)
	var summit_y: float = stats.client.pos.y
	await _run_parity_segment(2, 35, Vector2(0.0, 1.0), 0, stats)

	@warning_ignore("return_value_discarded")
	assert_float(summit_y).is_greater(0.7)
	@warning_ignore("return_value_discarded")
	assert_float(stats.client.pos.y).is_less(summit_y - 0.5)
	@warning_ignore("return_value_discarded")
	assert_int(stats.hard_snaps).is_equal(0)
	@warning_ignore("return_value_discarded")
	assert_float(stats.max_pos_err).is_less(0.01)


func test_exit_tree_auto_frees_rids_and_ffi_boundary_guards() -> void:
	add_child(_rust_core)
	@warning_ignore("return_value_discarded")
	assert_int(_bridge.step()).is_equal(-1)
	@warning_ignore("return_value_discarded")
	assert_object(_bridge.get_snapshot()).is_null()

	var bad_dt: bool = _bridge.setup(_rust_core, MovementSimBridge.SimMode.STANDALONE, 909, -1.0)
	@warning_ignore("return_value_discarded")
	assert_bool(bad_dt).is_false()
	@warning_ignore("return_value_discarded")
	assert_int(_bridge.step()).is_equal(-1)

	_init_sim(MovementSimBridge.SimMode.STANDALONE, 909)
	_spawn_checked(1, Vector3(0.0, 0.0, 0.0), MovementSimBridge.ProfileId.HUMAN, true)
	_spawn_checked(-7, Vector3(-2.0, 0.0, 0.0), MovementSimBridge.ProfileId.SPIRIT, true)
	_assert_rid_counts(2, 1)
	_assert_invalid_ffi_args()

	await _step_ticks(1)
	var snap_dirty: MovementSnapshot = _bridge.get_snapshot()
	@warning_ignore("return_value_discarded")
	assert_int(snap_dirty.len()).is_equal(2)

	await _step_ticks(3)
	var snap_quiet: MovementSnapshot = _bridge.get_snapshot()
	_assert_same_snapshot(snap_dirty, snap_quiet)
	@warning_ignore("return_value_discarded")
	assert_bool(snap_quiet.is_empty()).is_true()

	remove_child(_rust_core)
	_assert_zero_rids_everywhere()

	_init_sim(MovementSimBridge.SimMode.STANDALONE, 910)
	_spawn_checked(1, Vector3.ZERO, MovementSimBridge.ProfileId.HUMAN, true)
	_peer_core = RustCore.new()
	var mode: MovementSimBridge.SimMode = MovementSimBridge.SimMode.STANDALONE
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.setup(_peer_core, mode, 911, FIXED_DT)).is_true()
	@warning_ignore("return_value_discarded")
	assert_int(_rust_core.active_physics_body_count()).is_equal(0)
	@warning_ignore("return_value_discarded")
	assert_int(_rust_core.active_physics_shape_count()).is_equal(0)


func _dispose_pair(bridge: MovementSimBridge, core: RustCore) -> void:
	if bridge != null:
		bridge.shutdown()
	if core != null:
		if core.get_parent() != null:
			core.get_parent().remove_child(core)
		core.free()


func _init_sim(mode: MovementSimBridge.SimMode, sim_seed: int) -> void:
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.setup(_rust_core, mode, sim_seed, FIXED_DT)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.bind_world(_arena.get_world_3d())).is_true()


func _spawn_checked(
	net_id: int,
	pos: Vector3,
	profile: MovementSimBridge.ProfileId,
	local: bool,
) -> void:
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.spawn_entity(net_id, pos, profile, local)).is_true()


func _init_peer_server(seed_id: int) -> void:
	_peer_core = RustCore.new()
	_peer_bridge = MovementSimBridge.new()
	var mode: MovementSimBridge.SimMode = MovementSimBridge.SimMode.DEDICATED_SERVER
	@warning_ignore("return_value_discarded")
	assert_bool(_peer_bridge.setup(_peer_core, mode, seed_id, FIXED_DT)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(_peer_bridge.bind_world(_arena.get_world_3d())).is_true()


func _assert_invalid_ffi_args() -> void:
	var human: MovementSimBridge.ProfileId = MovementSimBridge.ProfileId.HUMAN
	var zero_id: bool = _bridge.spawn_entity(0, Vector3.ZERO, human, true)
	var nan_pos: bool = _bridge.spawn_entity(5, Vector3(NAN, 0.0, 0.0), human, true)
	@warning_ignore("return_value_discarded")
	assert_bool(zero_id).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(nan_pos).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.push_intent(1, -1, Vector2.ZERO, 0.0)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.push_intent(1, 0x100000000, Vector2.ZERO, 0.0)).is_false()
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.push_intent(1, 1, Vector2(NAN, 0.0), 0.0)).is_false()


func _spawn_parity_pair(net_id: int, pos: Vector3) -> void:
	var human: MovementSimBridge.ProfileId = MovementSimBridge.ProfileId.HUMAN
	_spawn_checked(net_id, pos, human, true)
	var peer_ok: bool = _peer_bridge.spawn_entity(net_id, pos, human, false)
	@warning_ignore("return_value_discarded")
	assert_bool(peer_ok).is_true()


func _despawn_parity_pair(net_id: int) -> void:
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.despawn_entity(net_id)).is_true()
	@warning_ignore("return_value_discarded")
	assert_bool(_peer_bridge.despawn_entity(net_id)).is_true()


func _run_parity_segment(
	net_id: int,
	ticks: int,
	axis: Vector2,
	flags: int,
	stats: ParityStats,
) -> void:
	await _step_ticks(
		ticks,
		func() -> void:
			stats.tick += 1
			_push_checked(net_id, stats.tick, axis, flags)
			@warning_ignore("return_value_discarded")
			assert_bool(_peer_bridge.push_intent(net_id, stats.tick, axis, 0.0, flags)).is_true(),
		func() -> void:
			_record_row(_peer_bridge.get_snapshot(), net_id, stats.server)
			_record_row(_bridge.get_snapshot(), net_id, stats.client)
			if _has_flag(stats.client, MovementSimBridge.STATE_HARD_SNAP):
				stats.hard_snaps += 1
			var err: float = stats.client.pos.distance_to(stats.server.pos)
			stats.max_pos_err = maxf(stats.max_pos_err, err)
			var on_floor: bool = _has_flag(stats.server, MovementSimBridge.STATE_ON_FLOOR)
			var ok: bool = _bridge.push_correction(
				net_id,
				stats.tick,
				stats.server.pos,
				stats.server.vel,
				stats.server.yaw,
				on_floor,
			)
			@warning_ignore("return_value_discarded")
			assert_bool(ok).is_true(),
		_peer_bridge,
	)


func _push_checked(net_id: int, tick: int, axis: Vector2, flags: int = 0) -> void:
	@warning_ignore("return_value_discarded")
	assert_bool(_bridge.push_intent(net_id, tick, axis, 0.0, flags)).is_true()


func _assert_rid_counts(bodies: int, shapes: int) -> void:
	@warning_ignore("return_value_discarded")
	assert_int(_bridge.active_body_count()).is_equal(bodies)
	@warning_ignore("return_value_discarded")
	assert_int(_bridge.active_shape_count()).is_equal(shapes)


func _assert_same_snapshot(first: MovementSnapshot, second: MovementSnapshot) -> void:
	@warning_ignore("return_value_discarded")
	assert_object(first).is_not_null()
	@warning_ignore("return_value_discarded")
	assert_bool(first == second).is_true()
	@warning_ignore("return_value_discarded")
	assert_int(first.get_instance_id()).is_equal(second.get_instance_id())


func _assert_zero_rids_everywhere() -> void:
	_assert_rid_counts(0, 0)
	@warning_ignore("return_value_discarded")
	assert_int(_rust_core.active_physics_body_count()).is_equal(0)
	@warning_ignore("return_value_discarded")
	assert_int(_rust_core.active_physics_shape_count()).is_equal(0)


func _settle_on_floor(net_id: int) -> TrackedRow:
	var tracked: TrackedRow = TrackedRow.new()
	await _step_ticks(
		6,
		Callable(),
		func() -> void:
			_record_row(_bridge.get_snapshot(), net_id, tracked),
	)
	@warning_ignore("return_value_discarded")
	assert_bool(_has_flag(tracked, MovementSimBridge.STATE_ON_FLOOR)).is_true()
	return tracked


func _drive_grounded(
	net_id: int,
	ticks: int,
	axis: Vector2,
	input_tick: Array[int],
	tracked: TrackedRow,
	airborne_ticks: Array[int],
) -> void:
	await _step_ticks(
		ticks,
		func() -> void:
			input_tick[0] += 1
			_push_checked(net_id, input_tick[0], axis),
		func() -> void:
			_record_row(_bridge.get_snapshot(), net_id, tracked)
			if not _has_flag(tracked, MovementSimBridge.STATE_ON_FLOOR):
				airborne_ticks[0] += 1,
	)


func _step_intent(net_id: int, ticks: int, axis: Vector2, input_tick: Array[int]) -> void:
	await _step_ticks(
		ticks,
		func() -> void:
			input_tick[0] += 1
			_push_checked(net_id, input_tick[0], axis),
	)


func _has_flag(row: TrackedRow, bit: int) -> bool:
	return (row.flags & bit) != 0


func _step_ticks(
	count: int,
	pre_step: Callable = Callable(),
	post_step: Callable = Callable(),
	peer_bridge: MovementSimBridge = null,
) -> int:
	_stepper.start_ticks(_bridge, count, pre_step, post_step, peer_bridge)
	await _stepper.ticks_completed
	return _stepper.last_tick


func _flush_physics_frames(count: int) -> void:
	var tree: SceneTree = get_tree()
	for _i: int in range(count):
		await tree.physics_frame
	await tree.process_frame


func _record_row(snap: MovementSnapshot, net_id: int, out: TrackedRow) -> void:
	if snap == null or snap.is_empty():
		return
	var ids: PackedInt64Array = snap.net_ids
	for idx: int in range(ids.size()):
		if ids[idx] == net_id:
			out.seen = true
			out.pos = snap.positions[idx]
			out.vel = snap.velocities[idx]
			out.yaw = snap.facing_yaws[idx]
			out.flags = snap.state_flags[idx]
			out.tick = snap.tick
			return


func _build_arena() -> Node3D:
	var root: Node3D = Node3D.new()
	root.name = "MovementPhysicsArena"
	root.add_child(_make_static_box("Floor", Vector3(80.0, 1.0, 80.0), Vector3(0.0, -0.5, 0.0)))
	root.add_child(
		_make_static_box("Wall", Vector3(1.0, 4.0, 20.0), Vector3(WALL_X + 0.5, 2.0, 0.0))
	)
	root.add_child(_make_ramp_box())
	var ceil_pos: Vector3 = Vector3(CEILING_X, CEILING_Y + 0.25, 0.0)
	root.add_child(_make_static_box("Ceiling", Vector3(6.0, 0.5, 6.0), ceil_pos))
	return root


func _make_ramp_box() -> StaticBody3D:
	var angle: float = deg_to_rad(RAMP_DEG)
	var hy: float = 0.25
	var hz: float = 4.0
	var foot_offset: Vector3 = Vector3(
		0.0,
		hy * cos(angle) - hz * sin(angle),
		hy * sin(angle) + hz * cos(angle),
	)
	var center: Vector3 = Vector3(RAMP_X, 0.0, 0.0) - foot_offset
	var body: StaticBody3D = _make_static_box("Ramp30", Vector3(4.0, hy * 2.0, hz * 2.0), center)
	body.rotation = Vector3(angle, 0.0, 0.0)
	return body


func _make_static_box(body_name: String, size: Vector3, pos: Vector3) -> StaticBody3D:
	var body: StaticBody3D = StaticBody3D.new()
	body.name = body_name
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = pos
	var shape_node: CollisionShape3D = CollisionShape3D.new()
	var box: BoxShape3D = BoxShape3D.new()
	box.size = size
	shape_node.shape = box
	body.add_child(shape_node)
	return body


class TrackedRow extends RefCounted:
	var seen: bool = false
	var pos: Vector3 = Vector3.ZERO
	var vel: Vector3 = Vector3.ZERO
	var yaw: float = 0.0
	var flags: int = 0
	var tick: int = 0


class ParityStats extends RefCounted:
	var tick: int = 0
	var hard_snaps: int = 0
	var max_pos_err: float = 0.0
	var server: TrackedRow = TrackedRow.new()
	var client: TrackedRow = TrackedRow.new()


	func reset_rows() -> void:
		server = TrackedRow.new()
		client = TrackedRow.new()


class PhysicsStepper extends Node:
	signal ticks_completed

	var last_tick: int = -1
	var peer_last_tick: int = -1
	var _bridge: MovementSimBridge = null
	var _peer_bridge: MovementSimBridge = null
	var _remaining: int = 0
	var _pre_step: Callable = Callable()
	var _post_step: Callable = Callable()


	func start_ticks(
		bridge: MovementSimBridge,
		count: int,
		pre_step: Callable,
		post_step: Callable,
		peer_bridge: MovementSimBridge = null,
	) -> void:
		_bridge = bridge
		_peer_bridge = peer_bridge
		_remaining = count
		_pre_step = pre_step
		_post_step = post_step


	func stop() -> void:
		_remaining = 0
		_bridge = null
		_peer_bridge = null
		_pre_step = Callable()
		_post_step = Callable()


	func _physics_process(_delta: float) -> void:
		if _remaining <= 0 or _bridge == null:
			return
		if _pre_step.is_valid():
			_pre_step.call()
		last_tick = _bridge.step()
		if _peer_bridge != null:
			peer_last_tick = _peer_bridge.step()
		if _post_step.is_valid():
			_post_step.call()
		_remaining -= 1
		if _remaining <= 0:
			ticks_completed.emit.call_deferred()
