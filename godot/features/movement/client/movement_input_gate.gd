## Decides when movement, pan, and camera controls are allowed.
## Blocks input when a modal token is active or a text field has focus.
class_name MovementInputGate
extends RefCounted

const MOVE_ACTIONS: Array[StringName] = [
	&"move_left",
	&"move_right",
	&"move_forward",
	&"move_backward",
]
const ACTION_RUN: StringName = &"run"
const ACTION_JUMP: StringName = &"jump"
const ACTION_AIM: StringName = &"aim"

var _modal_blockers: Dictionary[StringName, bool] = { }


static func is_text_focus_control(control: Control) -> bool:
	if not is_instance_valid(control) or control.is_queued_for_deletion():
		return false
	return control is LineEdit or control is TextEdit or control is CodeEdit


static func is_text_focus_active(viewport: Viewport) -> bool:
	if not is_instance_valid(viewport) or viewport.is_queued_for_deletion():
		return false
	return is_text_focus_control(viewport.gui_get_focus_owner())


static func sanitize_move_axis(raw_axis: Vector2) -> Vector2:
	if not is_finite(raw_axis.x) or not is_finite(raw_axis.y):
		return Vector2.ZERO
	var clamped: Vector2 = raw_axis.limit_length(1.0)
	return clamped if is_finite(clamped.x) and is_finite(clamped.y) else Vector2.ZERO


static func sample_live_move_axis() -> Vector2:
	for action: StringName in MOVE_ACTIONS:
		if not InputMap.has_action(action):
			return Vector2.ZERO
	return sanitize_move_axis(
		Input.get_vector(MOVE_ACTIONS[0], MOVE_ACTIONS[1], MOVE_ACTIONS[2], MOVE_ACTIONS[3]),
	)


func push_modal_blocker(source_id: StringName, locks_movement: bool = true) -> void:
	if source_id.is_empty():
		return
	_modal_blockers[source_id] = locks_movement


func pop_modal_blocker(source_id: StringName) -> void:
	var _erased: bool = _modal_blockers.erase(source_id)


func clear_modal_blockers() -> void:
	_modal_blockers.clear()


func has_modal_blockers() -> bool:
	return not _modal_blockers.is_empty()


func has_modal_blocker(source_id: StringName) -> bool:
	return _modal_blockers.has(source_id)


func has_movement_blocking_modal() -> bool:
	for locks_movement: bool in _modal_blockers.values():
		if locks_movement:
			return true
	return false


func modal_blocker_count() -> int:
	return _modal_blockers.size()


func gate_avatar_input(
	raw_axis: Vector2,
	sprint: bool,
	jump_pressed: bool,
	strafe_lock: bool,
	caps: ViewCapabilities,
	text_focus_active: bool = false,
) -> AvatarInput:
	if caps == null or not caps.allows_character_wasd or _is_movement_blocked(text_focus_active):
		return AvatarInput.zero(true)
	var out: AvatarInput = AvatarInput.new()
	out.move_axis = sanitize_move_axis(raw_axis)
	out.flags = (
		(MovementSimBridge.FLAG_SPRINT if sprint else 0)
		| (MovementSimBridge.FLAG_JUMP_PRESSED if jump_pressed else 0)
		| (MovementSimBridge.FLAG_STRAFE_LOCK if strafe_lock else 0)
	)
	out.blocked = false
	return out


func gate_pan_input(
	raw_axis: Vector2,
	caps: ViewCapabilities,
	text_focus_active: bool = false,
) -> Vector2:
	if caps == null or not caps.allows_wasd_pan or _is_movement_blocked(text_focus_active):
		return Vector2.ZERO
	return sanitize_move_axis(raw_axis)


func allows_camera_look(text_focus_active: bool = false) -> bool:
	return not should_release_cursor(text_focus_active)


func allows_mmb_orbit(caps: ViewCapabilities, text_focus_active: bool = false) -> bool:
	return (
		caps != null and caps.allows_mmb_yaw_orbit and not should_release_cursor(text_focus_active)
	)


func allows_scroll_zoom(
	caps: ViewCapabilities,
	pointer_over_scrollable_ui: bool = false,
	rotate_modifier_held: bool = false,
	text_focus_active: bool = false,
) -> bool:
	if caps == null or not caps.allows_scroll_zoom or should_release_cursor(text_focus_active):
		return false
	return not pointer_over_scrollable_ui and not rotate_modifier_held


func allows_view_toggle(text_focus_active: bool = false) -> bool:
	return not should_release_cursor(text_focus_active)


func should_release_cursor(text_focus_active: bool = false) -> bool:
	return text_focus_active or has_modal_blockers()


func sample_live_avatar_input(caps: ViewCapabilities, viewport: Viewport = null) -> AvatarInput:
	var sprint: bool = InputMap.has_action(ACTION_RUN) and Input.is_action_pressed(ACTION_RUN)
	var jump: bool = InputMap.has_action(ACTION_JUMP) and Input.is_action_just_pressed(ACTION_JUMP)
	var aim: bool = InputMap.has_action(ACTION_AIM) and Input.is_action_pressed(ACTION_AIM)
	var axis: Vector2 = sample_live_move_axis()
	return gate_avatar_input(axis, sprint, jump, aim, caps, is_text_focus_active(viewport))


func sample_live_pan_input(caps: ViewCapabilities, viewport: Viewport = null) -> Vector2:
	return gate_pan_input(sample_live_move_axis(), caps, is_text_focus_active(viewport))


func _is_movement_blocked(text_focus_active: bool) -> bool:
	return text_focus_active or has_movement_blocking_modal()


class ViewCapabilities extends RefCounted:
	var allows_character_wasd: bool = true
	var allows_wasd_pan: bool = false
	var allows_mmb_yaw_orbit: bool = true
	var allows_scroll_zoom: bool = true


	static func third_person() -> ViewCapabilities:
		return ViewCapabilities.new()


	static func tactical() -> ViewCapabilities:
		var caps: ViewCapabilities = ViewCapabilities.new()
		caps.allows_character_wasd = false
		caps.allows_wasd_pan = true
		return caps


class AvatarInput extends RefCounted:
	var move_axis: Vector2 = Vector2.ZERO
	var flags: int = 0
	var blocked: bool = false


	static func zero(is_blocked: bool = true) -> AvatarInput:
		var out: AvatarInput = AvatarInput.new()
		out.blocked = is_blocked
		return out
