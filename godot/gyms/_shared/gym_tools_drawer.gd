class_name GymToolsDrawer
extends CanvasLayer

## Collapsible corner tools drawer for isolated test gyms.
## Provides live performance telemetry, optional simulation/player readouts,
## and hotkeys (F1/backtick toggle, F2 reset, F3 latency profile, F4 smoke pass, F5 floor patch).
signal reset_requested
signal latency_profile_changed(
	profile: LatencyProfile,
	rtt_ms: int,
	jitter_ms: int,
	loss_pct: float,
)
signal lighting_cycle_requested
signal smoke_pass_requested
signal patch_toggle_requested

enum LatencyProfile {
	LAN_0MS,
	REGIONAL_80MS,
	HIGH_200MS,
}

const TELEMETRY_UPDATE_INTERVAL_SEC: float = 0.15

const GLASS_BG: Color = Color(0.08, 0.10, 0.13, 0.88)
const GLASS_BORDER: Color = Color(0.76, 0.72, 0.64, 0.48)
const INSET_BG: Color = Color(0.05, 0.06, 0.09, 0.78)
const INSET_BORDER: Color = Color(0.42, 0.47, 0.54, 0.34)
const BUTTON_BG_NORMAL: Color = Color(0.16, 0.19, 0.25, 0.94)
const BUTTON_BG_HOVER: Color = Color(0.24, 0.29, 0.37, 0.98)
const BUTTON_BG_PRESSED: Color = Color(0.12, 0.15, 0.20, 0.98)
const BUTTON_BORDER_NORMAL: Color = Color(0.56, 0.61, 0.69, 0.42)
const BUTTON_BORDER_HOVER: Color = Color(0.86, 0.80, 0.66, 0.78)
const FOCUS_RING_COLOR: Color = Color(0.48, 0.76, 0.98, 0.95)
const TEXT_PRIMARY: Color = Color(0.95, 0.96, 0.98, 1.0)
const TEXT_SECONDARY: Color = Color(0.85, 0.88, 0.92, 1.0)
const TEXT_ACCENT: Color = Color(0.89, 0.83, 0.70, 1.0)

const DRAWER_VBOX_PATH: String = "HudRoot/DrawerPanel/ContentMargin/MainVBox"
const HEADER_ROW_PATH: String = DRAWER_VBOX_PATH + "/HeaderRow"
const TELEMETRY_VBOX_PATH: String = (
	DRAWER_VBOX_PATH + "/TelemetryBox/TelemetryMargin/TelemetryVBox"
)
const CONTROLS_VBOX_PATH: String = DRAWER_VBOX_PATH + "/ControlsVBox"

var _drawer_open: bool = false
var _ui_hidden: bool = false
var _latency_profile: LatencyProfile = LatencyProfile.LAN_0MS
var _lighting_label: String = "Daylight"
var _patch_enabled: bool = true
var _rust_tick_ms: float = -1.0
var _player_telemetry_text: String = ""
var _telemetry_accum: float = 0.0
var _last_frame_ms: float = 0.0

@onready var _hud_root: Control = get_node_or_null("HudRoot") as Control
@onready var _toggle_pill_button: Button = (get_node_or_null("HudRoot/TogglePillButton") as Button)
@onready var _drawer_panel: PanelContainer = (
	get_node_or_null("HudRoot/DrawerPanel") as PanelContainer
)
@onready var _title_label: Label = get_node_or_null(HEADER_ROW_PATH + "/TitleLabel") as Label
@onready var _hide_button: Button = get_node_or_null(HEADER_ROW_PATH + "/HideButton") as Button
@onready var _close_button: Button = get_node_or_null(HEADER_ROW_PATH + "/CloseButton") as Button
@onready var _telemetry_heading: Label = (
	get_node_or_null(DRAWER_VBOX_PATH + "/TelemetryHeading") as Label
)
@onready var _telemetry_box: PanelContainer = (
	get_node_or_null(DRAWER_VBOX_PATH + "/TelemetryBox") as PanelContainer
)
@onready var _perf_label: Label = get_node_or_null(TELEMETRY_VBOX_PATH + "/PerfLabel") as Label
@onready var _rust_tick_label: Label = (
	get_node_or_null(TELEMETRY_VBOX_PATH + "/RustTickLabel") as Label
)
@onready var _player_telemetry_label: Label = (
	get_node_or_null(TELEMETRY_VBOX_PATH + "/PlayerTelemetryLabel") as Label
)
@onready var _controls_heading: Label = (
	get_node_or_null(DRAWER_VBOX_PATH + "/ControlsHeading") as Label
)
@onready var _reset_button: Button = (
	get_node_or_null(CONTROLS_VBOX_PATH + "/ResetButton") as Button
)
@onready var _latency_button: Button = (
	get_node_or_null(CONTROLS_VBOX_PATH + "/LatencyButton") as Button
)
@onready var _lighting_button: Button = (
	get_node_or_null(CONTROLS_VBOX_PATH + "/LightingButton") as Button
)
@onready var _smoke_pass_button: Button = (
	get_node_or_null(CONTROLS_VBOX_PATH + "/SmokePassButton") as Button
)
@onready var _patch_button: Button = (
	get_node_or_null(CONTROLS_VBOX_PATH + "/PatchButton") as Button
)


func _ready() -> void:
	layer = 100
	_apply_styles()
	_wire_signals()
	_sync_ui()
	_refresh_perf_telemetry(0.0)


func _process(delta: float) -> void:
	_last_frame_ms = delta * 1000.0
	_telemetry_accum += delta
	if _telemetry_accum >= TELEMETRY_UPDATE_INTERVAL_SEC:
		_telemetry_accum = 0.0
		_refresh_perf_telemetry(_last_frame_ms)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event: InputEventKey = event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return

	var code: Key = key_event.keycode
	if code == KEY_NONE:
		code = key_event.physical_keycode

	match code:
		KEY_F1, KEY_QUOTELEFT:
			if _ui_hidden:
				set_ui_hidden(false)
				set_drawer_open(true)
			else:
				toggle_drawer()
			_mark_input_handled()
		KEY_F2:
			trigger_reset()
			_mark_input_handled()
		KEY_F3:
			cycle_latency_profile()
			_mark_input_handled()
		KEY_F4:
			trigger_smoke_pass()
			_mark_input_handled()
		KEY_F5:
			trigger_patch_toggle()
			_mark_input_handled()


func is_drawer_open() -> bool:
	return _drawer_open


func set_drawer_open(open: bool) -> void:
	_drawer_open = open
	_sync_ui()


func toggle_drawer() -> void:
	if _ui_hidden:
		_ui_hidden = false
		_drawer_open = true
	else:
		_drawer_open = not _drawer_open
	_sync_ui()


func is_ui_hidden() -> bool:
	return _ui_hidden


func set_ui_hidden(hidden: bool) -> void:
	_ui_hidden = hidden
	_sync_ui()


func get_latency_profile() -> LatencyProfile:
	return _latency_profile


func get_latency_label() -> String:
	match _latency_profile:
		LatencyProfile.LAN_0MS:
			return "0ms LAN"
		LatencyProfile.REGIONAL_80MS:
			return "80ms / 10ms / 0.5%"
		LatencyProfile.HIGH_200MS:
			return "200ms / 40ms / 2.0%"
	return "0ms LAN"


func cycle_latency_profile() -> void:
	match _latency_profile:
		LatencyProfile.LAN_0MS:
			_latency_profile = LatencyProfile.REGIONAL_80MS
		LatencyProfile.REGIONAL_80MS:
			_latency_profile = LatencyProfile.HIGH_200MS
		LatencyProfile.HIGH_200MS:
			_latency_profile = LatencyProfile.LAN_0MS
	_sync_latency_button()
	_emit_latency_profile_changed()


func trigger_reset() -> void:
	reset_requested.emit()


func trigger_smoke_pass() -> void:
	smoke_pass_requested.emit()


func trigger_patch_toggle() -> void:
	patch_toggle_requested.emit()


func set_patch_enabled(enabled: bool) -> void:
	_patch_enabled = enabled
	_sync_patch_button()


func is_patch_enabled() -> bool:
	return _patch_enabled


func get_patch_button_text() -> String:
	var state_label: String = "On" if _patch_enabled else "Off"
	return "Patch: %s (F5)" % state_label


func set_lighting_label(label: String) -> void:
	_lighting_label = label
	_sync_lighting_button()


func get_lighting_label() -> String:
	return _lighting_label


func set_rust_tick_ms(ms: float) -> void:
	_rust_tick_ms = ms
	_sync_optional_telemetry()


func get_rust_tick_text() -> String:
	if _rust_tick_ms < 0.0:
		return ""
	return "Sim Tick: %.2f ms" % _rust_tick_ms


func set_player_telemetry(
	pos: Vector3,
	speed_mps: float,
	grounded: bool,
	view_name: String,
	gate_flags: String,
) -> void:
	var ground_str: String = "Yes" if grounded else "No"
	var view_str: String = view_name if not view_name.is_empty() else "Default"
	var flags_str: String = gate_flags if not gate_flags.is_empty() else "None"
	_player_telemetry_text = (
		"Pos: (%.1f, %.1f, %.1f)  |  Speed: %.1f m/s\nGrounded: %s  |  View: %s\nFlags: %s"
		% [pos.x, pos.y, pos.z, speed_mps, ground_str, view_str, flags_str]
	)
	_sync_optional_telemetry()


func get_player_telemetry_text() -> String:
	return _player_telemetry_text


func get_latency_button_text() -> String:
	return "Latency: %s (F3)" % get_latency_label()


func _wire_signals() -> void:
	if _toggle_pill_button != null:
		Signals.safe_connect(
			_toggle_pill_button.pressed,
			_on_toggle_pill_pressed,
			"GymToolsDrawer.toggle_pill_button",
		)
	if _hide_button != null:
		Signals.safe_connect(_hide_button.pressed, _on_hide_pressed, "GymToolsDrawer.hide_button")
	if _close_button != null:
		Signals.safe_connect(
			_close_button.pressed,
			_on_close_pressed,
			"GymToolsDrawer.close_button",
		)
	if _reset_button != null:
		Signals.safe_connect(_reset_button.pressed, trigger_reset, "GymToolsDrawer.reset_button")
	if _latency_button != null:
		Signals.safe_connect(
			_latency_button.pressed,
			cycle_latency_profile,
			"GymToolsDrawer.latency_button",
		)
	if _lighting_button != null:
		Signals.safe_connect(
			_lighting_button.pressed,
			_on_lighting_pressed,
			"GymToolsDrawer.lighting_button",
		)
	if _smoke_pass_button != null:
		Signals.safe_connect(
			_smoke_pass_button.pressed,
			trigger_smoke_pass,
			"GymToolsDrawer.smoke_pass_button",
		)
	if _patch_button != null:
		Signals.safe_connect(
			_patch_button.pressed,
			trigger_patch_toggle,
			"GymToolsDrawer.patch_button",
		)


func _apply_styles() -> void:
	if _toggle_pill_button != null:
		_style_pill_button(_toggle_pill_button)

	if _drawer_panel != null:
		var drawer_style: StyleBoxFlat = _make_box_style(GLASS_BG, GLASS_BORDER, 2, 12, 0, 0)
		_drawer_panel.add_theme_stylebox_override("panel", drawer_style)

	if _telemetry_box != null:
		var inset_style: StyleBoxFlat = _make_box_style(INSET_BG, INSET_BORDER, 1, 8, 0, 0)
		_telemetry_box.add_theme_stylebox_override("panel", inset_style)

	if _title_label != null:
		_title_label.add_theme_color_override("font_color", TEXT_PRIMARY)
		_title_label.add_theme_font_size_override("font_size", 20)

	for heading: Label in [_telemetry_heading, _controls_heading]:
		if heading != null:
			heading.add_theme_color_override("font_color", TEXT_ACCENT)
			heading.add_theme_font_size_override("font_size", 13)

	for body: Label in [_perf_label, _rust_tick_label, _player_telemetry_label]:
		if body != null:
			body.add_theme_color_override("font_color", TEXT_SECONDARY)
			body.add_theme_font_size_override("font_size", 14)

	var action_buttons: Array[Button] = [
		_hide_button,
		_close_button,
		_reset_button,
		_latency_button,
		_lighting_button,
		_smoke_pass_button,
		_patch_button,
	]
	for btn: Button in action_buttons:
		if btn != null:
			_style_action_button(btn)


func _style_pill_button(btn: Button) -> void:
	var normal: StyleBoxFlat = _make_box_style(GLASS_BG, GLASS_BORDER, 2, 22, 18, 10)
	var hover: StyleBoxFlat = _make_box_style(BUTTON_BG_HOVER, BUTTON_BORDER_HOVER, 2, 22, 18, 10)
	var pressed: StyleBoxFlat = _make_box_style(BUTTON_BG_PRESSED, GLASS_BORDER, 2, 22, 18, 10)
	var focus: StyleBoxFlat = _make_box_style(GLASS_BG, FOCUS_RING_COLOR, 2, 22, 18, 10)
	_apply_button_theme(btn, normal, hover, pressed, focus, 17)


func _style_action_button(btn: Button) -> void:
	var normal: StyleBoxFlat = _make_box_style(BUTTON_BG_NORMAL, BUTTON_BORDER_NORMAL, 1, 8, 14, 10)
	var hover: StyleBoxFlat = _make_box_style(BUTTON_BG_HOVER, BUTTON_BORDER_HOVER, 1, 8, 14, 10)
	var pressed: StyleBoxFlat = _make_box_style(
		BUTTON_BG_PRESSED,
		BUTTON_BORDER_NORMAL,
		1,
		8,
		14,
		10,
	)
	var focus: StyleBoxFlat = _make_box_style(BUTTON_BG_NORMAL, FOCUS_RING_COLOR, 2, 8, 14, 10)
	_apply_button_theme(btn, normal, hover, pressed, focus, 15)


func _apply_button_theme(
	btn: Button,
	normal: StyleBoxFlat,
	hover: StyleBoxFlat,
	pressed: StyleBoxFlat,
	focus: StyleBoxFlat,
	font_size: int,
) -> void:
	btn.add_theme_stylebox_override("normal", normal)
	btn.add_theme_stylebox_override("hover", hover)
	btn.add_theme_stylebox_override("pressed", pressed)
	btn.add_theme_stylebox_override("focus", focus)
	btn.add_theme_color_override("font_color", TEXT_PRIMARY)
	btn.add_theme_color_override("font_hover_color", TEXT_PRIMARY)
	btn.add_theme_color_override("font_pressed_color", TEXT_PRIMARY)
	btn.add_theme_color_override("font_focus_color", TEXT_PRIMARY)
	btn.add_theme_font_size_override("font_size", font_size)


func _make_box_style(
	bg: Color,
	border: Color,
	border_width: int,
	corner_radius: int,
	pad_x: int,
	pad_y: int,
) -> StyleBoxFlat:
	var box: StyleBoxFlat = StyleBoxFlat.new()
	box.bg_color = bg
	box.border_color = border
	box.border_width_left = border_width
	box.border_width_top = border_width
	box.border_width_right = border_width
	box.border_width_bottom = border_width
	box.corner_radius_top_left = corner_radius
	box.corner_radius_top_right = corner_radius
	box.corner_radius_bottom_left = corner_radius
	box.corner_radius_bottom_right = corner_radius
	box.content_margin_left = float(pad_x)
	box.content_margin_right = float(pad_x)
	box.content_margin_top = float(pad_y)
	box.content_margin_bottom = float(pad_y)
	return box


func _sync_ui() -> void:
	if _hud_root != null:
		_hud_root.visible = not _ui_hidden
	if _toggle_pill_button != null:
		_toggle_pill_button.visible = not _drawer_open
	if _drawer_panel != null:
		_drawer_panel.visible = _drawer_open
	_sync_latency_button()
	_sync_lighting_button()
	_sync_patch_button()
	_sync_optional_telemetry()


func _sync_latency_button() -> void:
	if _latency_button != null:
		_latency_button.text = get_latency_button_text()


func _sync_lighting_button() -> void:
	if _lighting_button != null:
		_lighting_button.text = "Lighting: %s" % _lighting_label


func _sync_patch_button() -> void:
	if _patch_button != null:
		_patch_button.text = get_patch_button_text()


func _sync_optional_telemetry() -> void:
	if _rust_tick_label != null:
		var rust_text: String = get_rust_tick_text()
		_rust_tick_label.visible = not rust_text.is_empty()
		_rust_tick_label.text = rust_text
	if _player_telemetry_label != null:
		_player_telemetry_label.visible = not _player_telemetry_text.is_empty()
		_player_telemetry_label.text = _player_telemetry_text


func _refresh_perf_telemetry(frame_ms: float) -> void:
	if _perf_label == null:
		return
	var fps: int = int(Engine.get_frames_per_second())
	var physics_tps: int = Engine.physics_ticks_per_second
	var draw_calls: int = int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	_perf_label.text = (
		"FPS: %d  |  Frame: %.1f ms\nPhysics: %d Hz  |  Draws: %d"
		% [fps, frame_ms, physics_tps, draw_calls]
	)


func _emit_latency_profile_changed() -> void:
	match _latency_profile:
		LatencyProfile.LAN_0MS:
			latency_profile_changed.emit(LatencyProfile.LAN_0MS, 0, 0, 0.0)
		LatencyProfile.REGIONAL_80MS:
			latency_profile_changed.emit(LatencyProfile.REGIONAL_80MS, 80, 10, 0.5)
		LatencyProfile.HIGH_200MS:
			latency_profile_changed.emit(LatencyProfile.HIGH_200MS, 200, 40, 2.0)


func _mark_input_handled() -> void:
	var vp: Viewport = get_viewport()
	if vp != null:
		vp.set_input_as_handled()


func _on_toggle_pill_pressed() -> void:
	set_drawer_open(true)


func _on_hide_pressed() -> void:
	set_ui_hidden(true)


func _on_close_pressed() -> void:
	set_drawer_open(false)


func _on_lighting_pressed() -> void:
	lighting_cycle_requested.emit()
