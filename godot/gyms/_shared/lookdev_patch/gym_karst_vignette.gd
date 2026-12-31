@tool
class_name GymKarstVignette
extends Node3D

## Modular <= 12.0 m^3 Karst Haven 3D environment vignette mounted around
## DoorwayArchway. Generates deterministic boulders, stepping stones, curved
## grass clumps, Liora wildflowers, a Jadewater ether crystal accent, and
## 3 primitive boulder colliders without bloating its .tscn file.
const VIGNETTE_BUILDER := preload("res://gyms/_shared/lookdev_patch/gym_karst_vignette_builder.gd")
const MAT_BOULDER: Material = preload("res://gyms/_shared/materials/mat_karst_boulder.tres")
const MAT_STONE: Material = preload("res://gyms/_shared/materials/mat_karst_stepping_stone.tres")
const MAT_FOLIAGE: Material = preload("res://gyms/_shared/materials/mat_karst_foliage.tres")
const MAT_CRYSTAL: Material = preload("res://gyms/_shared/materials/mat_karst_ether_crystal.tres")

const PROCEDURAL_COLLIDER_META: StringName = &"_gym_vignette_procedural_collider"
const EMISSION_ENERGY_PARAM: StringName = &"emission_energy"
const PRESET_DAYLIGHT: int = 0
const PRESET_SUNSET: int = 1
const PRESET_NIGHT: int = 2
const PRESET_EMIT: PackedFloat32Array = [0.25, 0.55, 1.55]
const PRESET_LIGHT: PackedFloat32Array = [0.0, 0.10, 0.62]

@export var seed_value: int = VIGNETTE_BUILDER.DEFAULT_SEED:
	set(value):
		if seed_value != value:
			seed_value = value
			_queue_rebuild()

@export var boulder_material: Material = MAT_BOULDER:
	set(value):
		if boulder_material != value:
			boulder_material = value
			_queue_rebuild()

@export var stepping_stone_material: Material = MAT_STONE:
	set(value):
		if stepping_stone_material != value:
			stepping_stone_material = value
			_queue_rebuild()

@export var foliage_material: Material = MAT_FOLIAGE:
	set(value):
		if foliage_material != value:
			foliage_material = value
			_queue_rebuild()

@export var ether_crystal_material: Material = MAT_CRYSTAL:
	set(value):
		if ether_crystal_material != value:
			ether_crystal_material = value
			_queue_rebuild()

var _rebuild_queued: bool = false
var _vignette_active: bool = true
var _lighting_preset: int = PRESET_DAYLIGHT
var _crystal_material_instance: ShaderMaterial = null
var _cached_bounds: AABB = AABB()
var _cached_volume: float = 0.0

@onready var _boulders_mesh: MeshInstance3D = get_node_or_null("BouldersMesh") as MeshInstance3D
@onready var _stones_mesh: MeshInstance3D = get_node_or_null("SteppingStonesMesh") as MeshInstance3D
@onready var _crystal_mesh: MeshInstance3D = get_node_or_null("EtherCrystalMesh") as MeshInstance3D
@onready var _grass_mm: MultiMeshInstance3D = (
	get_node_or_null("GrassMultiMesh") as MultiMeshInstance3D
)
@onready var _flower_mm: MultiMeshInstance3D = (
	get_node_or_null("WildflowerMultiMesh") as MultiMeshInstance3D
)
@onready var _boulder_body: StaticBody3D = get_node_or_null("BoulderColliders") as StaticBody3D
@onready var _crystal_light: OmniLight3D = get_node_or_null("CrystalNightLight") as OmniLight3D


static func _mat_or(m: Material, fallback: Material) -> Material:
	return m if m != null else fallback


static func _mesh_tri_count(arr_mesh: ArrayMesh) -> int:
	var tris: int = 0
	for si: int in range(arr_mesh.get_surface_count()):
		var arrays: Array = arr_mesh.surface_get_arrays(si)
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		tris += floori(float(indices.size() if indices.size() > 0 else verts.size()) / 3.0)
	return tris


func _ready() -> void:
	if _boulder_body != null:
		_boulder_body.collision_layer = 1
		_boulder_body.collision_mask = 0
	rebuild()


func _notification(what: int) -> void:
	if what == NOTIFICATION_EDITOR_PRE_SAVE:
		_rebuild_queued = false
		_clear_generated_geometry()
	elif what == NOTIFICATION_EDITOR_POST_SAVE:
		rebuild()


## Rebuilds all procedural vignette meshes, MultiMeshes, and primitive sphere colliders.
func rebuild() -> void:
	_rebuild_queued = false
	var data: GymKarstVignetteBuilder.VignetteData = VIGNETTE_BUILDER.new(seed_value).build_all()
	var c_src: Material = _mat_or(ether_crystal_material, MAT_CRYSTAL)
	_crystal_material_instance = null
	if c_src is ShaderMaterial:
		_crystal_material_instance = c_src.duplicate() as ShaderMaterial
	var c_mat: Material = _mat_or(_crystal_material_instance, c_src)
	var f_mat: Material = _mat_or(foliage_material, MAT_FOLIAGE)

	_assign_mesh(_boulders_mesh, data.boulders_mesh, _mat_or(boulder_material, MAT_BOULDER))
	_assign_mesh(
		_stones_mesh,
		data.stepping_stones_mesh,
		_mat_or(stepping_stone_material, MAT_STONE),
	)
	_assign_mesh(_crystal_mesh, data.ether_crystal_mesh, c_mat)
	_assign_multimesh(_grass_mm, data.grass_multimesh, f_mat)
	_assign_multimesh(_flower_mm, data.wildflower_multimesh, f_mat)

	_cached_bounds = data.bounds
	_cached_volume = data.volume
	_rebuild_colliders(data.colliders)
	if _crystal_light != null:
		_crystal_light.position = VIGNETTE_BUILDER.CRYSTAL_LIGHT_POS
	_apply_active_and_lighting()


## Activates or hides the vignette, cleanly disabling its boulder colliders and crystal light.
func set_vignette_active(active: bool) -> void:
	_vignette_active = active
	_apply_active_and_lighting()


func is_vignette_active() -> bool:
	return _vignette_active


## Scales Jadewater ether crystal emission and Night fill light for Daylight/Sunset/Night.
func set_lighting_preset(preset: int) -> void:
	_lighting_preset = preset
	_apply_active_and_lighting()


func get_vignette_bounds() -> AABB:
	return _cached_bounds


func get_vignette_volume() -> float:
	return _cached_volume


func get_collision_shapes() -> Array[CollisionShape3D]:
	var shapes: Array[CollisionShape3D] = []
	if _boulder_body == null:
		return shapes
	for child: Node in _boulder_body.get_children():
		if child is CollisionShape3D and child.has_meta(PROCEDURAL_COLLIDER_META):
			shapes.append(child as CollisionShape3D)
	return shapes


func get_draw_call_count() -> int:
	var count: int = 0
	for n: MeshInstance3D in [_boulders_mesh, _stones_mesh, _crystal_mesh]:
		if n != null and n.mesh != null:
			count += 1
	for mn: MultiMeshInstance3D in [_grass_mm, _flower_mm]:
		if mn != null and mn.multimesh != null:
			count += 1
	return count


func get_total_triangle_count() -> int:
	var total: int = 0
	for n: MeshInstance3D in [_boulders_mesh, _stones_mesh, _crystal_mesh]:
		if n != null and n.mesh is ArrayMesh:
			total += _mesh_tri_count(n.mesh as ArrayMesh)
	for mn: MultiMeshInstance3D in [_grass_mm, _flower_mm]:
		if mn != null and mn.multimesh != null and mn.multimesh.mesh is ArrayMesh:
			total += _mesh_tri_count(mn.multimesh.mesh as ArrayMesh) * mn.multimesh.instance_count
	return total


func get_crystal_material_instance() -> ShaderMaterial:
	return _crystal_material_instance


func _assign_mesh(node: MeshInstance3D, arr_mesh: ArrayMesh, mat: Material) -> void:
	if node == null:
		return
	node.mesh = arr_mesh
	node.set_surface_override_material(0, mat)


func _assign_multimesh(node: MultiMeshInstance3D, mm: MultiMesh, mat: Material) -> void:
	if node == null:
		return
	node.multimesh = mm
	node.material_override = mat
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _queue_rebuild() -> void:
	if not is_node_ready() or _rebuild_queued:
		return
	_rebuild_queued = true
	rebuild.call_deferred()


func _rebuild_colliders(specs: Array[GymKarstVignetteBuilder.ColliderSpec]) -> void:
	_clear_procedural_colliders()
	if _boulder_body == null:
		return
	for spec: GymKarstVignetteBuilder.ColliderSpec in specs:
		var col: CollisionShape3D = CollisionShape3D.new()
		col.name = spec.name
		var sphere: SphereShape3D = SphereShape3D.new()
		sphere.radius = spec.radius
		col.shape = sphere
		col.position = spec.position
		col.scale = Vector3.ONE
		col.disabled = not _vignette_active
		col.set_meta(PROCEDURAL_COLLIDER_META, true)
		_boulder_body.add_child(col)


func _clear_generated_geometry() -> void:
	for n: MeshInstance3D in [_boulders_mesh, _stones_mesh, _crystal_mesh]:
		if n != null:
			if n.get_surface_override_material_count() > 0:
				n.set_surface_override_material(0, null)
			n.mesh = null
	for mn: MultiMeshInstance3D in [_grass_mm, _flower_mm]:
		if mn != null:
			mn.multimesh = null
			mn.material_override = null
	_crystal_material_instance = null
	_clear_procedural_colliders()


func _clear_procedural_colliders() -> void:
	for col: CollisionShape3D in get_collision_shapes():
		if col.get_parent() != null:
			col.get_parent().remove_child(col)
		col.free()


func _apply_active_and_lighting() -> void:
	visible = _vignette_active
	for col: CollisionShape3D in get_collision_shapes():
		col.disabled = not _vignette_active
	var idx: int = clampi(_lighting_preset, 0, PRESET_EMIT.size() - 1)
	if _crystal_material_instance != null:
		_crystal_material_instance.set_shader_parameter(EMISSION_ENERGY_PARAM, PRESET_EMIT[idx])
	if _crystal_light != null:
		_crystal_light.light_energy = PRESET_LIGHT[idx]
		_crystal_light.visible = _vignette_active and PRESET_LIGHT[idx] > 0.001
