extends RigidBody3D

## Foilboard Physics Controller
## Implements: Buoyancy, Pump mechanics with dynamic CoM, Foil hydrodynamics, Stall/Ventilation

# ========================
# Export Variables
# ========================

@export_group("Mass")
@export var rider_mass_kg: float = 75.0          # Passend für 4'8" Board (72kg+ empfohlen)
@export var board_mass_kg: float = 8.5           # Board (5kg) + Foil-Setup (3.5kg)

@export_group("Front Wing: Balance 1300")
@export var foil_area_m2: float = 0.13           # 1300 cm²
@export var foil_AR: float = 5.0                 # Medium AR für Stabilität
@export var foil_cd0: float = 0.015              # Typisch für Hybrid-Carbon Foil

@export_group("Stabilizer: Balance 240")
@export var stab_area_m2: float = 0.035          # Increased for stability (350 cm²)
@export var stab_AR: float = 4.0                 # Niedriger AR für Stabilität
@export var stab_angle_deg: float = 0.0          # Neutral angle - creates lift proportional to board pitch

@export_group("Pump (Dynamic CoM)")
@export var pump_frequency_hz: float = 1.3       # Typische Pump-Frequenz
@export var pump_force_N: float = 800.0          # Erhöht für besseren Speed-Aufbau
@export var pump_rider_amplitude_m: float = 0.30 # Rider bewegt sich ±30cm for higher pitch
@export var rider_height_m: float = 0.9          # Rider-CoM Höhe über Board
@export var phase_shift_deg: float = -90.0  # Start with rider back (nose UP) for positive AoA

@export_group("Physics")
@export var stall_deg: float = 12.0              # Balance Wing stallt früher (niedrigerer AR)
@export var vent_depth_m: float = 0.10           # Ventilation näher an Oberfläche
@export var takeoff_speed_mps: float = 3.5       # 12-16 km/h target (physics.md)

@export_group("Damping")
@export var linear_damp_displacement: float = 1.0
@export var linear_damp_foiling: float = 0.05
@export var angular_damp_value: float = 0.8

@export_group("Water")
@export var water_density: float = 1025.0        # kg/m³ (saltwater)
@export var board_volume_m3: float = 0.0198      # 19.8 Liter (Ronix Koal Surface 727)
@export var rider_body_volume_m3: float = 0.073  # ~73 Liter (75kg Mensch, Dichte ~1.03)
@export var rider_submerged_fraction: float = 1.9 # 85% des Riders im Wasser bei Deep-Water-Start

@export_group("Board Geometry: Ronix Koal Surface 727")
@export var board_length_m: float = 1.42         # 4'8"
@export var board_width_m: float = 0.48          # ~19"

@export_group("Mast & Foil Geometry")
@export var mast_height_m: float = 0.61          # 24" Mast
@export var fuselage_length_m: float = 0.39      # 39 cm Fuselage

@export_group("Steering")
@export var pitch_trim_speed: float = 0.8   # How fast W/S shifts rider base position
@export var yaw_torque_strength: float = 50.0

# ========================
# Node References
# ========================

@onready var foil_front_point: Marker3D = $FoilFrontPoint
@onready var foil_stab_point: Marker3D = $FoilStabPoint
@onready var rider_mesh: MeshInstance3D = $RiderMesh

# ========================
# State Variables
# ========================

enum BoardState { DISPLACEMENT, FOILING }
var current_state: BoardState = BoardState.DISPLACEMENT

var pump_phase: float = 0.0
var rider_base_offset_z: float = -0.30  # Base trim: rider slightly back for nose-up tendency
var current_rider_offset_z: float = 0.0  # Current rider position for visualization

# Debug info
var debug_speed_kmh: float = 0.0
var debug_pitch_deg: float = 0.0
var debug_aoa_deg: float = 0.0
var debug_lift_ratio: float = 0.0
var debug_foil_depth: float = 0.0
var debug_is_stall: bool = false
var debug_is_vent: bool = false

# Physics constants
const GRAVITY: float = 9.81
const WATER_Y: float = 0.0

# Debug frame counter
var _frame_count: int = 0
var _auto_pump_test: bool = false  # Set to false for manual play, true for headless testing
var _initial_velocity_test: bool = false  # Give initial velocity for testing foil physics

# Manual pump tracking
var _last_pump_key: String = ""  # "forward" or "back"
var _last_pump_time: float = 0.0
var _manual_pump_frequency: float = 0.0  # Calculated from key timing
var _manual_pump_active: bool = false

# ========================
# Godot Callbacks
# ========================

func _ready() -> void:
	# Set total mass (board + rider)
	mass = board_mass_kg + rider_mass_kg
	angular_damp = angular_damp_value
	gravity_scale = 1.0

	# Test: Give initial forward velocity to test foil physics without pump
	if _initial_velocity_test:
		# Start in a "flying" state - board above water, moving forward with slight upward velocity
		# This simulates the board at stable foiling equilibrium
		position.y = 0.15  # Board just above water, foil submerged
		rotation.x = deg_to_rad(5.0)  # 5° nose up for positive AoA
		linear_velocity = Vector3(0, 0.5, -5.0)  # 5 m/s forward, 0.5 m/s up
		angular_velocity = Vector3.ZERO  # No rotation
		print("[TEST] Starting foiling: y=0.15, pitch=5°, vel=(0, 0.5, -5)")

	# Calculate theoretical buoyancy (board + submerged rider body)
	var board_buoyancy_N: float = water_density * board_volume_m3 * GRAVITY
	var rider_buoyancy_N: float = water_density * rider_body_volume_m3 * rider_submerged_fraction * GRAVITY
	var total_buoyancy_N: float = board_buoyancy_N + rider_buoyancy_N
	var weight_N: float = mass * GRAVITY
	print("[FOIL] Ready - mass: %.1f kg, angular_damp: %.1f" % [mass, angular_damp])
	print("[FOIL] Board volume: %.4f m³ (%.1f L), Rider body: %.3f m³ (%.1f L, %.0f%% submerged)" % [
		board_volume_m3, board_volume_m3 * 1000,
		rider_body_volume_m3, rider_body_volume_m3 * 1000,
		rider_submerged_fraction * 100
	])
	print("[FOIL] Board buoyancy: %.1f N, Rider buoyancy: %.1f N, Total: %.1f N" % [
		board_buoyancy_N, rider_buoyancy_N, total_buoyancy_N
	])
	print("[FOIL] Weight: %.1f N, Buoyancy/Weight ratio: %.2f" % [weight_N, total_buoyancy_N / weight_N])


func _physics_process(delta: float) -> void:
	_handle_input(delta)

	# Update rider mesh position to visualize weight shift
	# Note: Board forward direction is -Z, so invert for correct visual
	if rider_mesh:
		rider_mesh.position.z = -current_rider_offset_z


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	var delta: float = state.step

	# Safety check: reset if physics exploded
	if not global_position.is_finite() or global_position.length() > 1000.0:
		print("[RESET] Position invalid: ", global_position)
		state.transform.origin = Vector3(0, 0.5, 0)
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		return

	# Check for velocity explosion
	if not state.linear_velocity.is_finite() or state.linear_velocity.length() > 100.0:
		print("[RESET] Velocity invalid: ", state.linear_velocity)
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		return

	# Get current velocities and orientation
	var velocity: Vector3 = state.linear_velocity
	var speed: float = velocity.length()
	var pitch: float = rotation.x  # Rotation around X axis

	# Clamp velocity to prevent runaway
	if speed > 30.0:
		state.linear_velocity = velocity.normalized() * 30.0
		velocity = state.linear_velocity
		speed = 30.0

	# Update debug values
	debug_speed_kmh = speed * 3.6
	debug_pitch_deg = rad_to_deg(pitch)

	# Calculate foil depth (front wing position)
	var foil_world_pos: Vector3 = global_transform * foil_front_point.position
	debug_foil_depth = WATER_Y - foil_world_pos.y  # Positive when submerged

	# ================
	# 1. Buoyancy
	# ================
	_apply_buoyancy(state)

	# ================
	# 2. Pump Mechanics
	# ================
	var is_pumping: bool = Input.is_action_pressed("pump") or _auto_pump_test or _manual_pump_active
	if is_pumping:
		_apply_pump(state, delta)
	else:
		# Reset phase when not pumping for smoother restart
		pump_phase = fmod(pump_phase, TAU)
		# Update rider visual position to show current trim
		current_rider_offset_z = rider_base_offset_z

	# ================
	# 3. Foil Hydrodynamics
	# ================
	var foil_result: Dictionary = _calculate_foil_forces(state, foil_front_point.position, foil_area_m2, foil_AR, foil_cd0, 0.0)
	var stab_result: Dictionary = _calculate_foil_forces(state, foil_stab_point.position, stab_area_m2, stab_AR, foil_cd0, deg_to_rad(stab_angle_deg))

	# Apply foil forces
	if foil_result.lift > 0:
		state.apply_force(foil_result.force, foil_front_point.position)
	if stab_result.lift > 0:
		state.apply_force(stab_result.force, foil_stab_point.position)

	# Update debug values
	debug_aoa_deg = rad_to_deg(foil_result.aoa)
	debug_is_stall = foil_result.is_stall
	debug_is_vent = foil_result.is_vent

	# Calculate total lift for ratio
	var total_lift: float = foil_result.lift + stab_result.lift
	var total_weight: float = mass * GRAVITY
	debug_lift_ratio = total_lift / total_weight if total_weight > 0 else 0.0

	# ================
	# 4. State Transitions
	# ================
	_update_state(total_lift, speed)

	# ================
	# 5. Hull Drag (state-dependent)
	# ================
	_apply_hull_drag(state)

	# ================
	# 6. Steering
	# ================
	_apply_steering(state)

	# Combined debug log (every 60 frames = ~1 second)
	if _frame_count % 60 == 0:
		var state_str: String = "DISP" if current_state == BoardState.DISPLACEMENT else "FOIL"
		var flags: String = ""
		if debug_is_stall: flags += "STALL "
		if debug_is_vent: flags += "VENT "
		print("[%s] y=%.2f spd=%.1f m/s pitch=%.1f° AoA=%.1f° lift=%.0fN (%.0f%%) foil_d=%.2fm %s" % [
			state_str,
			global_position.y,
			speed,
			rad_to_deg(pitch),
			debug_aoa_deg,
			total_lift,
			debug_lift_ratio * 100,
			debug_foil_depth,
			flags
		])


# ========================
# Physics Functions
# ========================

func _apply_buoyancy(state: PhysicsDirectBodyState3D) -> void:
	var board_y: float = global_position.y

	# === 1. BOARD BUOYANCY (Multi-point for pitch stability) ===
	var buoyancy_points: Array[Vector3] = [
		Vector3(0, 0, 0.6),   # Front of board
		Vector3(0, 0, 0),     # Center
		Vector3(0, 0, -0.6),  # Back of board
	]

	var board_buoyancy: float = 0.0
	var volume_per_point: float = board_volume_m3 / buoyancy_points.size()

	for local_point in buoyancy_points:
		var world_point: Vector3 = global_transform * local_point
		var point_y: float = world_point.y
		var submerged: float = maxf(0.0, WATER_Y - point_y + 0.05)  # +0.05 for board thickness
		var submerged_fraction: float = clampf(submerged / 0.1, 0.0, 1.0)

		var point_buoyancy: float = water_density * volume_per_point * GRAVITY * submerged_fraction
		board_buoyancy += point_buoyancy

		if point_buoyancy > 0:
			state.apply_force(Vector3.UP * point_buoyancy, local_point)

	# === 2. RIDER BODY BUOYANCY (Deep-Water-Start support) ===
	# Rider body is partially submerged when board is at/below water level
	# As board rises (foiling), rider emerges and this buoyancy decreases
	var rider_buoyancy: float = 0.0

	# Rider submerged when board is below water surface
	# Full submersion at y <= -0.3m (rider hips in water)
	# Zero submersion at y >= 0.2m (rider fully out of water, foiling)
	var rider_submersion: float = smoothstep(0.2, -0.3, board_y) * rider_submerged_fraction

	if rider_submersion > 0:
		rider_buoyancy = water_density * rider_body_volume_m3 * rider_submersion * GRAVITY
		# Apply rider buoyancy at center of mass (no pitch moment)
		state.apply_central_force(Vector3.UP * rider_buoyancy)

	var total_buoyancy: float = board_buoyancy + rider_buoyancy

	# Debug buoyancy every 60 frames (less frequent for cleaner output)
	_frame_count += 1
	if _frame_count % 60 == 0:
		var weight_N: float = mass * GRAVITY
		print("[BUOY] y=%.3f board=%.0fN rider=%.0fN(%.0f%%) total=%.0fN weight=%.0fN ratio=%.2f" % [
			board_y,
			board_buoyancy,
			rider_buoyancy,
			rider_submersion * 100,
			total_buoyancy,
			weight_N,
			total_buoyancy / weight_N
		])

	# Water contact damping - only angular (for stability), NO artificial linear damping
	# Linear drag comes from hull_drag (physical) and foil drag (calculated)
	var submerged: float = maxf(0.0, WATER_Y - board_y + 0.05)
	var speed: float = state.linear_velocity.length()

	# Speed-proportional pitch damping to prevent porpoising at high speed
	# This represents the natural stability of foil systems at speed
	var speed_pitch_damping: float = speed * 15.0  # Increases with speed
	state.apply_torque(Vector3(-state.angular_velocity.x * speed_pitch_damping, 0, 0))

	if submerged > 0:
		var submerged_fraction: float = clampf(submerged / 0.1, 0.0, 1.0)

		# Angular damping for pitch/roll stability in water
		var angular_damp_force: float = 30.0 * submerged_fraction
		state.apply_torque(-state.angular_velocity * angular_damp_force)

		# Pitch restoring torque - level the board when in water
		# Significantly reduced when pumping to allow higher pitch for takeoff
		var pitch_angle: float = rotation.x
		var is_pumping: bool = Input.is_action_pressed("pump") or _auto_pump_test or _manual_pump_active
		var restoring_strength: float = 60.0 * submerged_fraction
		if is_pumping:
			restoring_strength *= 0.15  # Much less restoring during pump for higher pitch
		state.apply_torque(Vector3(-pitch_angle * restoring_strength, 0, 0))

		# Also stabilize roll
		var roll_angle: float = rotation.z
		state.apply_torque(Vector3(0, 0, -roll_angle * restoring_strength))

	# Depth restoring force - prevent sinking too deep
	# Target equilibrium at y=-0.04, push up if deeper
	var target_y: float = -0.04
	if board_y < target_y - 0.1:  # If more than 10cm below target
		var depth_error: float = target_y - board_y
		var depth_restore_force: float = depth_error * mass * 5.0  # Spring-like force
		state.apply_central_force(Vector3.UP * depth_restore_force)


func _apply_pump(state: PhysicsDirectBodyState3D, delta: float) -> void:
	# Accumulate phase
	pump_phase += TAU * pump_frequency_hz * delta

	# Phase shift converts rider position to board pitch timing
	var phase_shift_rad: float = deg_to_rad(phase_shift_deg)

	# Rider oscillates forward/backward on board
	var rider_offset_z: float = rider_base_offset_z + pump_rider_amplitude_m * sin(pump_phase + phase_shift_rad)
	current_rider_offset_z = rider_offset_z  # Store for visualization

	# Apply pitch torque based on rider position
	# Rider back (negative z) -> nose up | Rider forward (positive z) -> nose down
	var pitch_torque: float = -rider_offset_z * rider_mass_kg * GRAVITY * 0.35
	state.apply_torque(Vector3(pitch_torque, 0, 0))

	# Pitch limiting: soft limit at 10°, hard correction beyond 12° (stall angle)
	# Allow higher pitch to achieve higher AoA for takeoff lift
	var current_pitch: float = rotation.x
	var pitch_deg: float = rad_to_deg(absf(current_pitch))
	if pitch_deg > 10.0:
		# Progressive correction that gets stronger as we exceed 10°
		var excess: float = pitch_deg - 10.0
		var correction_strength: float = 100.0 + excess * 300.0  # Rapid increase to prevent stall
		var pitch_correction: float = -current_pitch * correction_strength
		state.apply_torque(Vector3(pitch_correction, 0, 0))

	# Heave force - small oscillation for rhythm (net zero over cycle)
	var phase_sin: float = sin(pump_phase)
	var heave_force: float = pump_force_N * 0.02 * phase_sin
	state.apply_central_force(Vector3.UP * heave_force)

	# Forward thrust - increased base thrust for faster speed buildup
	var base_thrust: float = pump_force_N * 0.18  # Increased from 0.12
	var pitch_boost: float = 0.0
	if phase_sin < 0:  # Downstroke
		pitch_boost = pump_force_N * 0.12 * absf(phase_sin)
	var forward_thrust: float = base_thrust + pitch_boost
	# Apply in horizontal forward direction
	var forward_dir: Vector3 = -global_transform.basis.z
	forward_dir.y = 0
	if forward_dir.length() > 0.01:
		forward_dir = forward_dir.normalized()
		state.apply_central_force(forward_dir * forward_thrust)



func _calculate_foil_forces(state: PhysicsDirectBodyState3D, local_pos: Vector3, area: float, AR: float, cd0: float, base_angle: float) -> Dictionary:
	var result: Dictionary = {
		"force": Vector3.ZERO,
		"lift": 0.0,
		"drag": 0.0,
		"aoa": 0.0,
		"is_stall": false,
		"is_vent": false
	}

	var velocity: Vector3 = state.linear_velocity
	var speed: float = velocity.length()

	if speed < 0.1:
		return result

	# Calculate foil world position and depth
	var foil_world_pos: Vector3 = global_transform * local_pos
	var foil_depth: float = WATER_Y - foil_world_pos.y

	# Check if foil is in water
	if foil_depth <= 0:
		result.is_vent = true
		return result

	# AoA calculation: alpha = pitch + gamma (flight path angle) + base_angle
	# gamma = arctan(vertical_velocity / horizontal_velocity)
	# When moving DOWN (vel.y < 0): gamma is negative, so alpha = pitch + (-gamma) increases
	# When moving UP (vel.y > 0): gamma is positive, so alpha = pitch + (-gamma) decreases
	var pitch: float = rotation.x

	# Calculate flight path angle (gamma)
	var horizontal_speed: float = sqrt(velocity.x * velocity.x + velocity.z * velocity.z)
	var gamma: float = 0.0
	if horizontal_speed > 0.5:
		# gamma = atan(vel.y / horizontal_speed), but limited
		var gamma_raw: float = atan2(velocity.y, horizontal_speed)
		gamma = clampf(gamma_raw, -0.15, 0.15)  # Limit to ~±8.6°

	# AoA = pitch angle minus flight path angle (relative to flow, not ground)
	# Negative gamma (moving down) -> higher effective AoA
	var alpha: float = pitch - gamma + base_angle
	result.aoa = alpha

	# Check for stall
	var stall_rad: float = deg_to_rad(stall_deg)
	result.is_stall = absf(alpha) > stall_rad

	# Lift coefficient: CL = (2π * alpha) / (1 + 2/AR)
	var CL: float = (TAU * alpha) / (1.0 + 2.0 / AR)
	var CL_stall: float = (TAU * stall_rad) / (1.0 + 2.0 / AR)

	# Stall model: CL drops after stall angle, doesn't just clamp
	if result.is_stall:
		# Beyond stall: CL decreases as we go deeper into stall
		# At 2x stall angle, CL drops to 50% of max
		var stall_depth: float = (absf(alpha) - stall_rad) / stall_rad  # 0 at stall, 1 at 2x stall
		var stall_reduction: float = 1.0 / (1.0 + stall_depth * 2.0)  # Decreasing function
		CL = sign(alpha) * CL_stall * stall_reduction

	# Drag coefficient: CD = CD0 + (1/(π * AR)) * CL²
	var CD: float = cd0 + (1.0 / (PI * AR)) * CL * CL

	# Increase drag significantly in stall (flow separation)
	if result.is_stall:
		var stall_depth: float = (absf(alpha) - stall_rad) / stall_rad
		CD *= (3.0 + stall_depth * 5.0)  # Drag increases with stall depth

	# Dynamic pressure: q = 0.5 * ρ * v²
	# Clamp speed to prevent explosion at high velocities
	var clamped_speed: float = minf(speed, 20.0)  # Max ~72 km/h
	var q: float = 0.5 * water_density * clamped_speed * clamped_speed

	# Forces
	var lift_magnitude: float = q * area * absf(CL)
	var drag_magnitude: float = q * area * CD

	# Clamp forces to reasonable maximums
	var max_force: float = mass * GRAVITY * 3.0  # Max 3g
	lift_magnitude = minf(lift_magnitude, max_force)
	drag_magnitude = minf(drag_magnitude, max_force)

	# Ventilation reduction (smoothstep as foil approaches surface)
	if foil_depth < vent_depth_m:
		var vent_factor: float = smoothstep(0.0, vent_depth_m, foil_depth)
		lift_magnitude *= vent_factor
		result.is_vent = vent_factor < 0.9

	# Apply lift perpendicular to velocity (proper hydrodynamics)
	# Lift is perpendicular to flow, in the plane containing velocity and "up"
	var drag_direction: Vector3 = -velocity.normalized() if speed > 0.1 else Vector3.ZERO

	# Calculate lift direction: perpendicular to velocity, in vertical plane
	# This creates forward thrust component when foil is moving up/down
	var lift_direction: Vector3
	if speed > 0.3:
		# Cross product of velocity with horizontal to get perpendicular in vertical plane
		var horizontal_vel: Vector3 = Vector3(velocity.x, 0, velocity.z)
		if horizontal_vel.length() > 0.1:
			# Lift is perpendicular to velocity, pointing "up" relative to motion
			var side: Vector3 = velocity.cross(Vector3.UP).normalized()
			lift_direction = side.cross(velocity).normalized()
			# Ensure lift has positive y component (points generally upward)
			if lift_direction.y < 0:
				lift_direction = -lift_direction
		else:
			lift_direction = Vector3.UP
	else:
		lift_direction = Vector3.UP

	var lift_force: Vector3 = lift_direction * lift_magnitude * sign(CL)
	var drag_force: Vector3 = drag_direction * drag_magnitude

	result.force = lift_force + drag_force
	result.lift = lift_magnitude
	result.drag = drag_magnitude

	return result


func _update_state(total_lift: float, speed: float) -> void:
	var total_weight: float = mass * GRAVITY

	match current_state:
		BoardState.DISPLACEMENT:
			# Transition to FOILING
			if total_lift > 0.95 * total_weight and speed > takeoff_speed_mps and debug_foil_depth > 0.05:
				current_state = BoardState.FOILING
				linear_damp = linear_damp_foiling

		BoardState.FOILING:
			# Transition back to DISPLACEMENT
			if total_lift < 0.7 * total_weight or debug_is_stall or debug_foil_depth <= 0:
				current_state = BoardState.DISPLACEMENT
				linear_damp = linear_damp_displacement


func _apply_hull_drag(state: PhysicsDirectBodyState3D) -> void:
	# Hull drag is proportional to how much hull is submerged
	# When foiling (board above water), hull drag → 0
	var board_y: float = global_position.y

	var velocity: Vector3 = state.linear_velocity
	var speed: float = velocity.length()

	if speed < 0.1:
		return

	# Calculate hull submersion (0 = out of water, 1 = fully submerged)
	# Board is "out" at y >= 0.05, "fully in" at y <= -0.05
	var hull_submersion: float = smoothstep(0.05, -0.05, board_y)

	if hull_submersion < 0.01:
		return  # Hull out of water, no hull drag

	# Hull drag coefficient (only when hull is in water)
	# This is the primary resistance in displacement mode
	# Foilboard hulls are optimized for low drag
	var base_drag_coeff: float = 10.0  # Wetted hull friction (low for foilboard)
	var effective_drag_coeff: float = base_drag_coeff * hull_submersion

	# Quadratic drag: F = -C * v²
	var drag_force: float = effective_drag_coeff * speed * speed
	var drag_direction: Vector3 = -velocity.normalized()

	state.apply_central_force(drag_direction * drag_force)

	# Debug hull drag (every 60 frames)
	if _frame_count % 60 == 0:
		print("[HULL] submersion=%.0f%% drag=%.1fN @ %.1fm/s" % [
			hull_submersion * 100,
			drag_force,
			speed
		])


func _apply_steering(state: PhysicsDirectBodyState3D) -> void:
	# Yaw control with A/D
	var yaw_input: float = Input.get_action_strength("yaw_right") - Input.get_action_strength("yaw_left")
	if absf(yaw_input) > 0.01:
		state.apply_torque(Vector3.UP * yaw_torque_strength * yaw_input)


func _handle_input(delta: float) -> void:
	# Toggle autopump with P
	if Input.is_action_just_pressed("toggle_autopump"):
		_auto_pump_test = not _auto_pump_test
		print("[PUMP] Auto-pump: %s" % ("ON" if _auto_pump_test else "OFF"))

	# Pitch trim with W/S (shifts rider base position)
	var pitch_input: float = Input.get_action_strength("pitch_forward") - Input.get_action_strength("pitch_back")
	rider_base_offset_z += pitch_input * pitch_trim_speed * delta
	rider_base_offset_z = clampf(rider_base_offset_z, -0.3, 0.3)  # Limit trim range

	# Manual pump with 8/9 keys
	var current_time: float = Time.get_ticks_msec() / 1000.0

	if Input.is_action_just_pressed("pump_forward"):
		if _last_pump_key == "back":
			# Calculate frequency from half-cycle time
			var half_cycle_time: float = current_time - _last_pump_time
			if half_cycle_time > 0.1 and half_cycle_time < 2.0:
				_manual_pump_frequency = 0.5 / half_cycle_time  # Full cycle = 2 half cycles
				_manual_pump_active = true
				print("[PUMP] Manual freq: %.2f Hz" % _manual_pump_frequency)
		_last_pump_key = "forward"
		_last_pump_time = current_time
		rider_base_offset_z = 0.15  # Rider forward -> nose down

	if Input.is_action_just_pressed("pump_back"):
		if _last_pump_key == "forward":
			var half_cycle_time: float = current_time - _last_pump_time
			if half_cycle_time > 0.1 and half_cycle_time < 2.0:
				_manual_pump_frequency = 0.5 / half_cycle_time
				_manual_pump_active = true
				print("[PUMP] Manual freq: %.2f Hz" % _manual_pump_frequency)
		_last_pump_key = "back"
		_last_pump_time = current_time
		rider_base_offset_z = -0.15  # Rider back -> nose up

	# Timeout: if no key for 1 second, deactivate manual pump
	if current_time - _last_pump_time > 1.0:
		_manual_pump_active = false


# ========================
# Debug Interface
# ========================

func get_debug_info() -> Dictionary:
	return {
		"speed_kmh": debug_speed_kmh,
		"pitch_deg": debug_pitch_deg,
		"aoa_deg": debug_aoa_deg,
		"pump_freq_hz": pump_frequency_hz,
		"manual_pump_freq_hz": _manual_pump_frequency,
		"lift_ratio": debug_lift_ratio,
		"foil_depth_m": debug_foil_depth,
		"rider_offset_cm": current_rider_offset_z * 100.0,
		"rider_base_cm": rider_base_offset_z * 100.0,
		"is_foiling": current_state == BoardState.FOILING,
		"is_stall": debug_is_stall,
		"is_vent": debug_is_vent
	}
