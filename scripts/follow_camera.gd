extends Camera3D

@export var target_path: NodePath
@export var offset: Vector3 = Vector3(4, 3, 6)  # Side offset for better view of rider position
@export var smooth_speed: float = 3.0  # Slower for more stability
@export var vertical_smooth: float = 1.0  # Extra smooth for vertical to reduce wobble
@export var look_ahead: float = 2.0  # Look slightly ahead of board

var target: Node3D
var smoothed_y: float = 0.0  # Smoothed vertical position


func _ready() -> void:
	if target_path:
		target = get_node(target_path)
	smoothed_y = global_position.y


func _process(delta: float) -> void:
	if not target:
		return

	var target_pos: Vector3 = target.global_position

	# Get board's YAW rotation only (ignore pitch/roll for stable camera)
	var yaw: float = target.rotation.y
	var forward: Vector3 = Vector3(sin(yaw), 0, cos(yaw))
	var right: Vector3 = Vector3(cos(yaw), 0, -sin(yaw))

	# Camera follows horizontal position closely, but vertical very smoothly
	var base_pos: Vector3 = Vector3(target_pos.x, 0, target_pos.z)
	var desired_pos: Vector3 = base_pos + forward * offset.z + right * offset.x

	# Very slow vertical tracking - camera stays mostly at fixed height
	smoothed_y = lerp(smoothed_y, target_pos.y + offset.y, vertical_smooth * delta)
	desired_pos.y = smoothed_y

	# Smoothly interpolate camera position
	global_position = global_position.lerp(desired_pos, smooth_speed * delta)

	# Look at board position (not ahead, since we want to see the rider)
	var look_target: Vector3 = target_pos
	look_at(look_target, Vector3.UP)
