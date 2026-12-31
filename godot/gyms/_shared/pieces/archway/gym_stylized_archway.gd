@tool
class_name GymStylizedArchway
extends StaticBody3D

## Reusable standalone stylized Karst Haven archway with parametric dimensions,
## procedural beveled ArrayMesh geometry, and unscaled compound Jolt box colliders.
const ARCHWAY_BUILDER := preload("res://gyms/_shared/pieces/archway/gym_archway_mesh_builder.gd")
const DEFAULT_MASONRY_MATERIAL: Material = preload(
	"res://gyms/_shared/materials/mat_karst_arch_masonry.tres",
)
const DEFAULT_TRIM_MATERIAL: Material = preload(
	"res://gyms/_shared/materials/mat_karst_arch_trim.tres",
)
const ARCH_MESH_NODE_NAME: String = "ArchMesh"
const PROCEDURAL_COLLIDER_META: StringName = &"_gym_archway_procedural_collider"

@export_range(0.6, 4.0, 0.05) var clear_width: float = 1.6:
	set(value):
		if is_equal_approx(clear_width, value):
			return
		clear_width = value
		_queue_rebuild()

@export_range(1.4, 5.0, 0.05) var clear_height: float = 2.4:
	set(value):
		if is_equal_approx(clear_height, value):
			return
		clear_height = value
		_queue_rebuild()

@export_range(0.2, 1.5, 0.02) var depth: float = 0.42:
	set(value):
		if is_equal_approx(depth, value):
			return
		depth = value
		_queue_rebuild()

@export_range(0.2, 1.2, 0.02) var pier_width: float = 0.40:
	set(value):
		if is_equal_approx(pier_width, value):
			return
		pier_width = value
		_queue_rebuild()

@export_range(3, 15, 2) var voussoir_count: int = 9:
	set(value):
		if voussoir_count == value:
			return
		voussoir_count = value
		_queue_rebuild()

@export_range(0.005, 0.06, 0.001) var bevel_size: float = 0.025:
	set(value):
		if is_equal_approx(bevel_size, value):
			return
		bevel_size = value
		_queue_rebuild()

@export var seed_value: int = 17:
	set(value):
		if seed_value == value:
			return
		seed_value = value
		_queue_rebuild()

@export var masonry_material: Material = DEFAULT_MASONRY_MATERIAL:
	set(value):
		if masonry_material == value:
			return
		masonry_material = value
		_queue_rebuild()

@export var trim_material: Material = DEFAULT_TRIM_MATERIAL:
	set(value):
		if trim_material == value:
			return
		trim_material = value
		_queue_rebuild()

var _rebuild_queued: bool = false


static func _dict_vec3(box: Dictionary, key: String) -> Vector3:
	var val: Variant = box.get(key, Vector3.ZERO)
	if val is Vector3:
		var out: Vector3 = val
		return out
	return Vector3.ZERO


func _ready() -> void:
	collision_layer = 1
	collision_mask = 0
	rebuild()


func _notification(what: int) -> void:
	if what == NOTIFICATION_EDITOR_PRE_SAVE:
		_rebuild_queued = false
		_clear_generated_geometry()
	elif what == NOTIFICATION_EDITOR_POST_SAVE:
		rebuild()


## Rebuilds the procedural ArrayMesh and 5 unscaled primitive BoxShape3D colliders.
func rebuild() -> void:
	_rebuild_queued = false
	var arch_mesh_node: MeshInstance3D = _ensure_arch_mesh_node()
	var builder: ARCHWAY_BUILDER = ARCHWAY_BUILDER.new(
		clear_width,
		clear_height,
		depth,
		pier_width,
		voussoir_count,
		bevel_size,
		seed_value,
	)

	var built_mesh: ArrayMesh = builder.build_mesh()
	var mat_masonry: Material = (
		masonry_material if masonry_material != null else DEFAULT_MASONRY_MATERIAL
	)
	var mat_trim: Material = trim_material if trim_material != null else DEFAULT_TRIM_MATERIAL
	if built_mesh.get_surface_count() > ARCHWAY_BUILDER.SURFACE_MASONRY:
		built_mesh.surface_set_material(ARCHWAY_BUILDER.SURFACE_MASONRY, mat_masonry)
	if built_mesh.get_surface_count() > ARCHWAY_BUILDER.SURFACE_TRIM:
		built_mesh.surface_set_material(ARCHWAY_BUILDER.SURFACE_TRIM, mat_trim)
	arch_mesh_node.mesh = built_mesh

	var disable_colliders: bool = _should_disable_colliders()
	_clear_procedural_colliders()

	var boxes: Array[Dictionary] = builder.build_collision_boxes()
	for box: Dictionary in boxes:
		var col: CollisionShape3D = CollisionShape3D.new()
		col.name = str(box.get("name", "ArchwayCollision"))
		var box_shape: BoxShape3D = BoxShape3D.new()
		box_shape.size = _dict_vec3(box, "size")
		col.shape = box_shape
		col.position = _dict_vec3(box, "position")
		col.rotation = _dict_vec3(box, "rotation")
		col.scale = Vector3.ONE
		col.disabled = disable_colliders
		col.set_meta(PROCEDURAL_COLLIDER_META, true)
		add_child(col)


## Returns the persistent ArchMesh MeshInstance3D child if present.
func get_arch_mesh_instance() -> MeshInstance3D:
	return get_node_or_null(ARCH_MESH_NODE_NAME) as MeshInstance3D


## Returns all currently attached procedural CollisionShape3D children.
func get_collision_shapes() -> Array[CollisionShape3D]:
	var shapes: Array[CollisionShape3D] = []
	for child: Node in get_children():
		if child is CollisionShape3D and child.has_meta(PROCEDURAL_COLLIDER_META):
			shapes.append(child as CollisionShape3D)
	return shapes


## Returns total triangle count across all surfaces of the generated ArchMesh.
func get_triangle_count() -> int:
	var arch_mesh_node: MeshInstance3D = get_arch_mesh_instance()
	if arch_mesh_node == null or not arch_mesh_node.mesh is ArrayMesh:
		return 0
	var arr_mesh: ArrayMesh = arch_mesh_node.mesh as ArrayMesh
	var total: int = 0
	for surf_idx: int in range(arr_mesh.get_surface_count()):
		var arrays: Array = arr_mesh.surface_get_arrays(surf_idx)
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		total += floori(float(indices.size()) / 3.0)
	return total


func _queue_rebuild() -> void:
	if not is_node_ready():
		return
	if _rebuild_queued:
		return
	_rebuild_queued = true
	call_deferred("_rebuild_if_queued")


func _rebuild_if_queued() -> void:
	if not _rebuild_queued:
		return
	_rebuild_queued = false
	rebuild()


func _ensure_arch_mesh_node() -> MeshInstance3D:
	var existing: MeshInstance3D = get_arch_mesh_instance()
	if existing != null:
		return existing
	var created: MeshInstance3D = MeshInstance3D.new()
	created.name = ARCH_MESH_NODE_NAME
	add_child(created)
	return created


func _clear_generated_geometry() -> void:
	var arch_mesh_node: MeshInstance3D = get_arch_mesh_instance()
	if arch_mesh_node != null:
		arch_mesh_node.mesh = null
	_clear_procedural_colliders()


func _clear_procedural_colliders() -> void:
	var to_remove: Array[CollisionShape3D] = get_collision_shapes()
	for col: CollisionShape3D in to_remove:
		remove_child(col)
		col.free()


func _should_disable_colliders() -> bool:
	if is_inside_tree():
		return not is_visible_in_tree()
	return not visible
