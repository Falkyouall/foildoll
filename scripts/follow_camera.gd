extends Camera3D

@export var target_path: NodePath
@export var offset: Vector3 = Vector3(0, 3, 8)
@export var smooth_speed: float = 5.0

var target: Node3D


func _ready() -> void:
	if target_path:
		target = get_node(target_path)


func _process(delta: float) -> void:
	if not target:
		return

	# Calculate desired position (behind and above target)
	var target_pos: Vector3 = target.global_position
	var desired_pos: Vector3 = target_pos + offset

	# Smoothly interpolate camera position
	global_position = global_position.lerp(desired_pos, smooth_speed * delta)

	# Look at target
	look_at(target_pos, Vector3.UP)
