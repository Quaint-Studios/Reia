## Thin typed wrapper around RustCore movement simulation and Jolt RID host (non-zero net_id).
## Exposes topology and profile enums, flag constants, and space binding with zero physics math.
class_name MovementSimBridge
extends RefCounted

enum SimMode {
	STANDALONE = 0,
	ONLINE_CLIENT = 1,
	DEDICATED_SERVER = 2,
	LISTEN_HOST = 3,
}

enum ProfileId {
	HUMAN = 0,
	SPIRIT = 1,
}

const FLAG_SPRINT: int = 1 << 0
const FLAG_JUMP_PRESSED: int = 1 << 1
const FLAG_STRAFE_LOCK: int = 1 << 2
const STATE_ON_FLOOR: int = 1 << 0
const STATE_HARD_SNAP: int = 1 << 1
const STATE_DEAD: int = 1 << 2
const STATE_STUNNED: int = 1 << 3

var _core: RustCore = null


func setup(core: RustCore, mode: SimMode, seed_id: int, fixed_dt: float) -> bool:
	shutdown()
	var ok: bool = is_instance_valid(core) and core.init_movement_sim(int(mode), seed_id, fixed_dt)
	_core = core if ok else null
	return ok


func bind_world(world_3d: World3D) -> bool:
	var ok: bool = is_instance_valid(_core) and world_3d != null
	return _core.bind_physics_space(world_3d.space) if ok else false


func spawn_entity(net_id: int, pos: Vector3, profile: ProfileId, local: bool) -> bool:
	var ok: bool = is_instance_valid(_core)
	return _core.spawn_entity(net_id, pos, int(profile), local) if ok else false


func despawn_entity(net_id: int) -> bool:
	return _core.despawn_entity(net_id) if is_instance_valid(_core) else false


func push_intent(net_id: int, tick: int, axis: Vector2, yaw: float, flags: int = 0) -> bool:
	var ok: bool = is_instance_valid(_core)
	return _core.push_local_move_intent(net_id, tick, axis.x, axis.y, yaw, flags) if ok else false


func push_correction(
	net_id: int,
	ack: int,
	pos: Vector3,
	vel: Vector3,
	yaw: float,
	on_floor: bool,
) -> bool:
	var ok: bool = is_instance_valid(_core)
	return _core.push_movement_correction(net_id, ack, pos, vel, yaw, on_floor) if ok else false


func set_profile(net_id: int, profile: ProfileId) -> bool:
	return _core.queue_movement_profile(net_id, int(profile)) if is_instance_valid(_core) else false


func set_speed_multiplier(net_id: int, mult: float) -> bool:
	return _core.queue_speed_multiplier(net_id, mult) if is_instance_valid(_core) else false


func apply_knockback(net_id: int, impulse: Vector3) -> bool:
	return _core.queue_knockback(net_id, impulse) if is_instance_valid(_core) else false


func step() -> int:
	return _core.step_movement() if is_instance_valid(_core) else -1


func get_snapshot() -> MovementSnapshot:
	return _core.get_movement_snapshot() if is_instance_valid(_core) else null


func active_body_count() -> int:
	return _core.active_physics_body_count() if is_instance_valid(_core) else 0


func active_shape_count() -> int:
	return _core.active_physics_shape_count() if is_instance_valid(_core) else 0


func shutdown() -> void:
	if is_instance_valid(_core):
		_core.shutdown_movement_sim()
	_core = null
