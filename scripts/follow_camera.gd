extends Camera3D

@export var target_path: NodePath
@export var offset: Vector3 = Vector3(4, 3, 6)  # Side offset for better view of rider position
@export var smooth_speed: float = 3.0  # Slower for more stability
@export var vertical_smooth: float = 1.0  # Extra smooth for vertical to reduce wobble
@export var look_ahead: float = 2.0  # Look slightly ahead of board
@export var tilt_speed: float = 1.0  # How fast tilt changes
@export var min_tilt: float = -30.0  # Look up (degrees)
@export var max_tilt: float = 60.0  # Look down from above (degrees)
@export var shift_speed: float = 5.0  # How fast horizontal shift changes
@export var max_shift: float = 10.0  # Max horizontal shift distance

var target: Node3D
var smoothed_y: float = 0.0  # Smoothed vertical position
var tilt_angle: float = 0.0  # Current tilt in degrees (0 = default view)
var horizontal_shift: float = 0.0  # Current horizontal shift (negative = left, positive = right)
var base_distance: float = 0.0  # Distance from target (computed from offset)


func _ready() -> void:
	if target_path:
		target = get_node(target_path)
	smoothed_y = global_position.y
	base_distance = Vector3(offset.x, 0, offset.z).length()


func _process(delta: float) -> void:
	if not target:
		return

	# Handle tilt input (up/down arrows)
	if Input.is_action_pressed("ui_up"):
		tilt_angle -= tilt_speed * delta * 60.0
	if Input.is_action_pressed("ui_down"):
		tilt_angle += tilt_speed * delta * 60.0
	tilt_angle = clamp(tilt_angle, min_tilt, max_tilt)

	# Handle horizontal shift input (left/right arrows)
	if Input.is_action_pressed("ui_left"):
		horizontal_shift -= shift_speed * delta
	if Input.is_action_pressed("ui_right"):
		horizontal_shift += shift_speed * delta
	horizontal_shift = clamp(horizontal_shift, -max_shift, max_shift)

	var target_pos: Vector3 = target.global_position

	# Get board's YAW rotation only (ignore pitch/roll for stable camera)
	var yaw: float = target.rotation.y
	var forward: Vector3 = Vector3(sin(yaw), 0, cos(yaw))
	var right: Vector3 = Vector3(cos(yaw), 0, -sin(yaw))

	# Calculate tilt-adjusted offset
	var tilt_rad: float = deg_to_rad(tilt_angle)
	var height_offset: float = offset.y + sin(tilt_rad) * base_distance
	var distance_factor: float = cos(tilt_rad)

	# Camera follows horizontal position closely, but vertical very smoothly
	var base_pos: Vector3 = Vector3(target_pos.x, 0, target_pos.z)
	var desired_pos: Vector3 = base_pos + forward * offset.z * distance_factor + right * (offset.x + horizontal_shift) * distance_factor

	# Very slow vertical tracking - camera stays mostly at fixed height
	smoothed_y = lerp(smoothed_y, target_pos.y + height_offset, vertical_smooth * delta)
	desired_pos.y = smoothed_y

	# Smoothly interpolate camera position
	global_position = global_position.lerp(desired_pos, smooth_speed * delta)

	# Look at board position (always focused on surfer/board)
	var look_target: Vector3 = target_pos
	look_at(look_target, Vector3.UP)
