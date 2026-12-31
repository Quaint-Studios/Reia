class_name GymMetricsStage
extends Node3D

## Shared 64m x 64m greybox stage with metric scale rulers, three lighting presets,
## an embedded GymToolsDrawer, and a deterministic delta-driven preview showcase.
enum LightingPreset {
	NEUTRAL_DAYLIGHT,
	WARM_SUNSET,
	COOL_NIGHT,
}

const QA_SHOWCASE_ARG: String = "--qa-showcase"
const QA_DURATION_SEC: float = 6.0
const CAMERA_TARGET: Vector3 = Vector3(0.55, 1.7, 0.0)
const CAMERA_DISTANCE: float = 8.6
const CAMERA_HEIGHT: float = 2.65
const FLOOR_EXTENT_METERS: float = 64.0
const MANNEQUIN_HEIGHT: float = 1.75
const MANNEQUIN_RADIUS: float = 0.35

@export var show_scale_rulers: bool = true:
	set(value):
		show_scale_rulers = value
		_apply_scale_rulers_visibility()

@export var show_tools_drawer: bool = true:
	set(value):
		show_tools_drawer = value
		_apply_tools_drawer_visibility()

@export var enable_preview_camera: bool = true:
	set(value):
		enable_preview_camera = value
		_apply_preview_camera_state()

var _lighting_preset: LightingPreset = LightingPreset.NEUTRAL_DAYLIGHT
var _qa_showcase_active: bool = false
var _qa_elapsed_sec: float = 0.0
var _qa_last_phase: int = -1

@onready var _stage_environment: WorldEnvironment = (
	get_node_or_null("EnvironmentRig/StageEnvironment") as WorldEnvironment
)
@onready var _sun_light: DirectionalLight3D = (
	get_node_or_null("EnvironmentRig/SunLight") as DirectionalLight3D
)
@onready var _rim_light: DirectionalLight3D = (
	get_node_or_null("EnvironmentRig/RimLight") as DirectionalLight3D
)
@onready var _scale_rulers: Node3D = get_node_or_null("ScaleRulers") as Node3D
@onready var _mannequin_body_mesh: MeshInstance3D = (
	get_node_or_null("ScaleRulers/ScaleMannequin/BodyMesh") as MeshInstance3D
)
@onready var _preview_camera: Camera3D = get_node_or_null("PreviewCamera") as Camera3D
@onready var _tools_drawer: GymToolsDrawer = (get_node_or_null("GymToolsDrawer") as GymToolsDrawer)


func _ready() -> void:
	if _preview_camera != null:
		_preview_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	if _rim_light != null:
		_rim_light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY

	_wire_drawer_signals()
	_apply_scale_rulers_visibility()
	_apply_tools_drawer_visibility()
	_apply_preview_camera_state()
	_apply_camera_orbit_deg(0.0)
	set_lighting_preset(_lighting_preset)

	if _has_cmdline_flag(QA_SHOWCASE_ARG):
		start_qa_showcase()


func _process(delta: float) -> void:
	if not _qa_showcase_active:
		return
	_qa_elapsed_sec += delta
	_update_qa_showcase(_qa_elapsed_sec)
	if _qa_elapsed_sec >= QA_DURATION_SEC:
		_qa_showcase_active = false


func get_lighting_preset() -> LightingPreset:
	return _lighting_preset


func get_lighting_label() -> String:
	match _lighting_preset:
		LightingPreset.NEUTRAL_DAYLIGHT:
			return "Daylight"
		LightingPreset.WARM_SUNSET:
			return "Sunset"
		LightingPreset.COOL_NIGHT:
			return "Night"
	return "Daylight"


func set_lighting_preset(preset: LightingPreset) -> void:
	_lighting_preset = preset
	_apply_lighting_preset()
	if _tools_drawer != null:
		_tools_drawer.set_lighting_label(get_lighting_label())


func cycle_lighting_preset() -> void:
	match _lighting_preset:
		LightingPreset.NEUTRAL_DAYLIGHT:
			set_lighting_preset(LightingPreset.WARM_SUNSET)
		LightingPreset.WARM_SUNSET:
			set_lighting_preset(LightingPreset.COOL_NIGHT)
		LightingPreset.COOL_NIGHT:
			set_lighting_preset(LightingPreset.NEUTRAL_DAYLIGHT)


func set_scale_rulers_visible(visible_flag: bool) -> void:
	show_scale_rulers = visible_flag


func is_scale_rulers_visible() -> bool:
	return show_scale_rulers


func get_mannequin_height() -> float:
	if _mannequin_body_mesh != null and _mannequin_body_mesh.mesh is CapsuleMesh:
		var capsule: CapsuleMesh = _mannequin_body_mesh.mesh as CapsuleMesh
		return capsule.height
	return MANNEQUIN_HEIGHT


func get_mannequin_radius() -> float:
	if _mannequin_body_mesh != null and _mannequin_body_mesh.mesh is CapsuleMesh:
		var capsule: CapsuleMesh = _mannequin_body_mesh.mesh as CapsuleMesh
		return capsule.radius
	return MANNEQUIN_RADIUS


func get_tools_drawer() -> GymToolsDrawer:
	return _tools_drawer


func get_preview_camera() -> Camera3D:
	return _preview_camera


func start_qa_showcase() -> void:
	_qa_showcase_active = true
	_qa_elapsed_sec = 0.0
	_qa_last_phase = -1
	_reset_drawer_latency_to_lan()
	_update_qa_showcase(0.0)


func is_qa_showcase_active() -> bool:
	return _qa_showcase_active


func _wire_drawer_signals() -> void:
	if _tools_drawer == null:
		return
	Signals.safe_connect(
		_tools_drawer.lighting_cycle_requested,
		cycle_lighting_preset,
		"GymMetricsStage.lighting_cycle_requested",
	)
	Signals.safe_connect(
		_tools_drawer.reset_requested,
		_on_reset_requested,
		"GymMetricsStage.reset_requested",
	)
	Signals.safe_connect(
		_tools_drawer.smoke_pass_requested,
		start_qa_showcase,
		"GymMetricsStage.smoke_pass_requested",
	)


func _on_reset_requested() -> void:
	_qa_showcase_active = false
	_qa_elapsed_sec = 0.0
	_qa_last_phase = -1
	set_lighting_preset(LightingPreset.NEUTRAL_DAYLIGHT)
	_apply_camera_orbit_deg(0.0)
	if _preview_camera != null:
		_preview_camera.reset_physics_interpolation()


func _apply_scale_rulers_visibility() -> void:
	if _scale_rulers == null:
		return
	_scale_rulers.visible = show_scale_rulers
	_set_collision_disabled_recursive(_scale_rulers, not show_scale_rulers)


func _set_collision_disabled_recursive(root: Node, disabled_flag: bool) -> void:
	for child: Node in root.get_children():
		if child is CollisionShape3D:
			var shape_node: CollisionShape3D = child as CollisionShape3D
			shape_node.disabled = disabled_flag
		_set_collision_disabled_recursive(child, disabled_flag)


func _apply_tools_drawer_visibility() -> void:
	if _tools_drawer == null:
		return
	_tools_drawer.visible = show_tools_drawer


func _apply_preview_camera_state() -> void:
	if _preview_camera == null:
		return
	_preview_camera.visible = enable_preview_camera
	_preview_camera.current = enable_preview_camera


func _apply_lighting_preset() -> void:
	if _sun_light == null or _stage_environment == null:
		return
	var env: Environment = _stage_environment.environment
	if env == null:
		return
	var sky: Sky = env.sky
	var sky_mat: ProceduralSkyMaterial = null
	if sky != null and sky.sky_material is ProceduralSkyMaterial:
		sky_mat = sky.sky_material as ProceduralSkyMaterial

	_configure_environment_lookdev(env)

	match _lighting_preset:
		LightingPreset.NEUTRAL_DAYLIGHT:
			_sun_light.rotation_degrees = Vector3(-42.0, -32.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.95, 0.86)
			_sun_light.light_energy = 1.5
			if _rim_light != null:
				_rim_light.light_energy = 0.0
			env.ambient_light_color = Color(0.46, 0.58, 0.88)
			env.ambient_light_energy = 0.7
			if sky_mat != null:
				sky_mat.sky_top_color = Color(0.2, 0.46, 0.86)
				sky_mat.sky_horizon_color = Color(0.7, 0.85, 0.97)
				sky_mat.ground_bottom_color = Color(0.28, 0.36, 0.58)
				sky_mat.ground_horizon_color = Color(0.56, 0.66, 0.82)
		LightingPreset.WARM_SUNSET:
			_sun_light.rotation_degrees = Vector3(-18.0, -52.0, 0.0)
			_sun_light.light_color = Color(1.0, 0.68, 0.4)
			_sun_light.light_energy = 1.55
			if _rim_light != null:
				_rim_light.light_energy = 0.24
				_rim_light.rotation_degrees = Vector3(-22.0, 140.0, 0.0)
				_rim_light.light_color = Color(0.5, 0.54, 0.88)
			env.ambient_light_color = Color(0.38, 0.34, 0.64)
			env.ambient_light_energy = 0.66
			if sky_mat != null:
				sky_mat.sky_top_color = Color(0.16, 0.2, 0.46)
				sky_mat.sky_horizon_color = Color(0.96, 0.54, 0.32)
				sky_mat.ground_bottom_color = Color(0.22, 0.2, 0.4)
				sky_mat.ground_horizon_color = Color(0.58, 0.4, 0.46)
		LightingPreset.COOL_NIGHT:
			_sun_light.rotation_degrees = Vector3(-34.0, 42.0, 0.0)
			_sun_light.light_color = Color(0.62, 0.78, 1.0)
			_sun_light.light_energy = 0.92
			if _rim_light != null:
				_rim_light.rotation_degrees = Vector3(-20.0, -148.0, 0.0)
				_rim_light.light_color = Color(0.46, 0.84, 0.98)
				_rim_light.light_energy = 0.58
			env.ambient_light_color = Color(0.22, 0.34, 0.6)
			env.ambient_light_energy = 0.76
			if sky_mat != null:
				sky_mat.sky_top_color = Color(0.05, 0.1, 0.24)
				sky_mat.sky_horizon_color = Color(0.14, 0.24, 0.44)
				sky_mat.ground_bottom_color = Color(0.11, 0.18, 0.36)
				sky_mat.ground_horizon_color = Color(0.16, 0.25, 0.42)


func _configure_environment_lookdev(env: Environment) -> void:
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.65
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.04
	env.tonemap_agx_white = 8.0
	env.tonemap_agx_contrast = 1.16
	env.ssao_enabled = true
	env.ssao_radius = 0.8
	env.ssao_intensity = 1.25
	env.ssao_power = 1.4
	env.ssao_light_affect = 0.15
	env.ssil_enabled = true
	env.ssil_radius = 3.5
	env.ssil_intensity = 0.85
	env.ssil_sharpness = 0.9
	env.glow_enabled = true
	env.glow_normalized = true
	env.glow_intensity = 0.4
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 1.05
	env.adjustment_enabled = true
	env.adjustment_saturation = 1.12


func _update_qa_showcase(elapsed_sec: float) -> void:
	var phase: int = clampi(floori(elapsed_sec), 0, 5)
	if phase != _qa_last_phase:
		_enter_qa_phase(phase)
		_qa_last_phase = phase

	var phase_t: float = clampf(elapsed_sec - float(phase), 0.0, 1.0)
	match phase:
		3:
			_apply_camera_orbit_deg(lerpf(20.0, 24.0, phase_t))
		5:
			_apply_camera_orbit_deg(lerpf(-16.0, -20.0, phase_t))
		_:
			_apply_camera_orbit_deg(0.0)


func _enter_qa_phase(phase: int) -> void:
	match phase:
		0:
			set_lighting_preset(LightingPreset.NEUTRAL_DAYLIGHT)
			if _tools_drawer != null:
				_tools_drawer.set_ui_hidden(false)
				_tools_drawer.set_drawer_open(false)
			_apply_camera_orbit_deg(0.0)
		1:
			set_lighting_preset(LightingPreset.NEUTRAL_DAYLIGHT)
			if _tools_drawer != null:
				_tools_drawer.set_ui_hidden(false)
				_tools_drawer.set_drawer_open(true)
			_apply_camera_orbit_deg(0.0)
		2:
			set_lighting_preset(LightingPreset.WARM_SUNSET)
			if _tools_drawer != null:
				_tools_drawer.set_ui_hidden(false)
				_tools_drawer.set_drawer_open(true)
				if _tools_drawer.get_latency_profile() == GymToolsDrawer.LatencyProfile.LAN_0MS:
					_tools_drawer.cycle_latency_profile()
			_apply_camera_orbit_deg(0.0)
		3:
			set_lighting_preset(LightingPreset.COOL_NIGHT)
			if _tools_drawer != null:
				_tools_drawer.set_ui_hidden(false)
				_tools_drawer.set_drawer_open(true)
				var regional: GymToolsDrawer.LatencyProfile = (
					GymToolsDrawer.LatencyProfile.REGIONAL_80MS
				)
				if _tools_drawer.get_latency_profile() == regional:
					_tools_drawer.cycle_latency_profile()
			_apply_camera_orbit_deg(22.0)
		4:
			set_lighting_preset(LightingPreset.NEUTRAL_DAYLIGHT)
			if _tools_drawer != null:
				_tools_drawer.set_ui_hidden(true)
			_apply_camera_orbit_deg(0.0)
		5:
			set_lighting_preset(LightingPreset.NEUTRAL_DAYLIGHT)
			if _tools_drawer != null:
				_tools_drawer.set_ui_hidden(false)
				_tools_drawer.set_drawer_open(false)
			_apply_camera_orbit_deg(-18.0)


func _apply_camera_orbit_deg(yaw_deg: float) -> void:
	if _preview_camera == null or not enable_preview_camera:
		return
	var yaw_rad: float = deg_to_rad(yaw_deg)
	var offset: Vector3 = Vector3(
		sin(yaw_rad) * CAMERA_DISTANCE,
		CAMERA_HEIGHT - CAMERA_TARGET.y,
		cos(yaw_rad) * CAMERA_DISTANCE,
	)
	_preview_camera.position = CAMERA_TARGET + offset
	_preview_camera.look_at(CAMERA_TARGET, Vector3.UP)
	_preview_camera.reset_physics_interpolation()


func _reset_drawer_latency_to_lan() -> void:
	if _tools_drawer == null:
		return
	var guard: int = 0
	while (
		_tools_drawer.get_latency_profile() != GymToolsDrawer.LatencyProfile.LAN_0MS and guard < 4
	):
		_tools_drawer.cycle_latency_profile()
		guard += 1


func _has_cmdline_flag(flag: String) -> bool:
	var user_args: PackedStringArray = OS.get_cmdline_user_args()
	for arg: String in user_args:
		if arg == flag:
			return true
	return false
