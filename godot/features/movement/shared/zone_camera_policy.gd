## Camera view rules and movement bounds for a zone or parcel.
## Matches Rust's ZoneCameraPolicy layout (u32 view masks and XZ pan limits).
class_name ZoneCameraPolicy
extends Resource

const VIEW_THIRD_PERSON: int = 1 << 0
const VIEW_TACTICAL: int = 1 << 1
const MAX_VIEW_MASK: int = 0xFFFFFFFF
const DEFAULT_MIN_ZOOM: float = 2.0
const DEFAULT_MAX_ZOOM: float = 12.0
const DEFAULT_MIN_PITCH_DEG: float = -65.0
const DEFAULT_MAX_PITCH_DEG: float = 75.0
const MAX_ABS_PITCH_DEG: float = 89.0

@export_flags("Third Person:1", "Tactical:2") var allowed_view_mask: int = VIEW_THIRD_PERSON
@export var default_view_id: int = VIEW_THIRD_PERSON
@export var bounds_min_xz: Vector2 = Vector2.ZERO
@export var bounds_max_xz: Vector2 = Vector2.ZERO
@export var min_zoom: float = DEFAULT_MIN_ZOOM
@export var max_zoom: float = DEFAULT_MAX_ZOOM
@export var min_pitch_deg: float = DEFAULT_MIN_PITCH_DEG
@export var max_pitch_deg: float = DEFAULT_MAX_PITCH_DEG


static func is_single_view_bit(view_bit: int) -> bool:
	return view_bit > 0 and view_bit <= MAX_VIEW_MASK and (view_bit & (view_bit - 1)) == 0


static func create_explore_only() -> ZoneCameraPolicy:
	var policy: ZoneCameraPolicy = ZoneCameraPolicy.new()
	policy.allowed_view_mask = VIEW_THIRD_PERSON
	policy.default_view_id = VIEW_THIRD_PERSON
	return policy


static func create_buildable_parcel(min_xz: Vector2, max_xz: Vector2) -> ZoneCameraPolicy:
	var policy: ZoneCameraPolicy = ZoneCameraPolicy.new()
	policy.allowed_view_mask = VIEW_THIRD_PERSON | VIEW_TACTICAL
	policy.default_view_id = VIEW_THIRD_PERSON
	policy.bounds_min_xz = min_xz
	policy.bounds_max_xz = max_xz
	return policy


static func _clamp_finite(value: float, bound_a: float, bound_b: float, fallback: float) -> float:
	var a_ok: bool = is_finite(bound_a)
	var b_ok: bool = is_finite(bound_b)
	if not a_ok and not b_ok:
		return value if is_finite(value) else fallback
	var lo: float = minf(bound_a, bound_b) if a_ok and b_ok else (bound_a if a_ok else bound_b)
	var hi: float = maxf(bound_a, bound_b) if a_ok and b_ok else lo
	return _clamp_ordered(value, lo, hi, fallback)


static func _clamp_ordered(value: float, lo: float, hi: float, fallback: float) -> float:
	if is_nan(value):
		return clampf(fallback, lo, hi)
	if not is_finite(value):
		return hi if value > 0.0 else lo
	return clampf(value, lo, hi)


func is_view_allowed(view_bit: int) -> bool:
	return (
		allowed_view_mask > 0 and allowed_view_mask <= MAX_VIEW_MASK
		and is_single_view_bit(view_bit) and (allowed_view_mask & view_bit) != 0
	)


func resolve_view_id(requested_bit: int, current_bit: int) -> int:
	if is_view_allowed(requested_bit):
		return requested_bit
	if is_view_allowed(current_bit):
		return current_bit
	if is_view_allowed(default_view_id):
		return default_view_id
	return VIEW_THIRD_PERSON


func clamp_pan_xz(pos_xz: Vector2) -> Vector2:
	return Vector2(
		_clamp_finite(pos_xz.x, bounds_min_xz.x, bounds_max_xz.x, 0.0),
		_clamp_finite(pos_xz.y, bounds_min_xz.y, bounds_max_xz.y, 0.0),
	)


func clamp_zoom(distance: float) -> float:
	if not is_finite(min_zoom) and not is_finite(max_zoom):
		return _clamp_ordered(distance, DEFAULT_MIN_ZOOM, DEFAULT_MAX_ZOOM, DEFAULT_MIN_ZOOM)
	return _clamp_finite(distance, min_zoom, max_zoom, DEFAULT_MIN_ZOOM)


func clamp_pitch_deg(pitch_deg: float) -> float:
	if not is_finite(min_pitch_deg) and not is_finite(max_pitch_deg):
		return _clamp_ordered(pitch_deg, DEFAULT_MIN_PITCH_DEG, DEFAULT_MAX_PITCH_DEG, 0.0)
	return _clamp_finite(pitch_deg, min_pitch_deg, max_pitch_deg, 0.0)


func is_valid() -> bool:
	var bounds_ok: bool = (
		is_finite(bounds_min_xz.x) and is_finite(bounds_min_xz.y)
		and is_finite(bounds_max_xz.x) and is_finite(bounds_max_xz.y)
		and bounds_min_xz.x <= bounds_max_xz.x and bounds_min_xz.y <= bounds_max_xz.y
	)
	var zoom_ok: bool = (
		is_finite(min_zoom) and is_finite(max_zoom) and min_zoom > 0.0 and min_zoom <= max_zoom
	)
	var pitch_ok: bool = (
		is_finite(min_pitch_deg) and is_finite(max_pitch_deg)
		and min_pitch_deg >= -MAX_ABS_PITCH_DEG
		and max_pitch_deg <= MAX_ABS_PITCH_DEG and min_pitch_deg <= max_pitch_deg
	)
	return (
		bounds_ok and zoom_ok and pitch_ok and allowed_view_mask > 0
		and allowed_view_mask <= MAX_VIEW_MASK and is_view_allowed(default_view_id)
	)
