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
@export var foil_cd0: float = 0.020              # Kompromiss: genug für Bremsen, nicht zu viel für Aufbau

@export_group("Stabilizer: Balance 240")
@export var stab_area_m2: float = 0.035          # Increased for stability (350 cm²)
@export var stab_AR: float = 4.0                 # Niedriger AR für Stabilität
@export var stab_angle_deg: float = -2.0         # Negative for pitch stability (creates nose-up when nose drops)

@export_group("Heave Pump")
@export var heave_amplitude_m: float = 0.25      # ±25cm knee movement
@export var optimal_pump_freq_hz: float = 2.0    # Optimal frequency (2-3 Hz typical)
@export var freq_tolerance_hz: float = 0.3       # Tolerance for "good" rhythm
@export var extend_ratio: float = 0.35           # Fast push phase (35%)
@export var flex_ratio: float = 0.65             # Slow recovery (65%)
@export var rider_mass_fraction: float = 0.9     # How much rider mass participates in pump

@export_group("Kinematic Pump Model")
@export var phase_shift_deg: float = 90.0        # Phase between heave and pitch (90 = standard)
@export var pitch_amplitude_deg: float = 4.0     # Board pitch variation during pump
@export var swing_ratio: float = 0.4             # Fraction of rider mass moving with board

@export_group("Physics")
@export var stall_deg: float = 12.0              # Balance Wing stallt früher (niedrigerer AR)
@export var vent_depth_m: float = 0.10           # Ventilation näher an Oberfläche
@export var takeoff_speed_mps: float = 3.5       # 12-16 km/h target (physics.md)

@export_group("Damping")
@export var linear_damp_displacement: float = 1.0   # Original
@export var linear_damp_foiling: float = 0.01       # Leicht reduziert (war 0.05)
@export var linear_damp_pumping: float = 0.05       # Niedrig für guten Pump-Aufbau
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
@export var mast_drag_cd: float = 0.015          # Mast Widerstandsbeiwert
@export var mast_frontal_area_m2: float = 0.03   # 61cm × 5cm
@export var fuselage_drag_cd: float = 0.02       # Fuselage Widerstandsbeiwert
@export var fuselage_frontal_area_m2: float = 0.012  # 39cm × 3cm

@export_group("Steering")
@export var pitch_trim_speed: float = 0.8   # How fast W/S shifts rider base position
@export var yaw_torque_strength: float = 50.0

# ========================
# Node References
# ========================

@onready var foil_front_point: Marker3D = $FoilFrontPoint
@onready var foil_stab_point: Marker3D = $FoilStabPoint
@onready var rider_mesh: Node3D = $RiderMesh
@onready var rider_anim: AnimationPlayer = $RiderMesh/AnimationPlayer

# ========================
# State Variables
# ========================

enum BoardState { DISPLACEMENT, FOILING }
var current_state: BoardState = BoardState.DISPLACEMENT

# Heave pump state machine
enum PumpState { IDLE, EXTEND, FLEX }
var pump_state: PumpState = PumpState.IDLE

var rider_heave_pos: float = 0.0       # Rider position relative to board (m), negative = down
var rider_heave_vel: float = 0.0       # Rider velocity (m/s)
var pump_cycle_time: float = 0.0       # Time in current cycle phase
var pump_cycle_duration: float = 0.77  # Cycle duration (1/1.3Hz)

# Kinematic pump model state
var pump_phase: float = 0.0            # Current phase (0 to 2*PI)
var pump_pitch_offset: float = 0.0     # Current pitch offset from pump (radians)

# Rhythm tracking
var last_pump_time: float = 0.0
var pump_intervals: Array[float] = []
var rhythm_quality: float = 0.5        # 0.0-1.0, how well timed the pumps are

# Legacy trim (still used for W/S pitch adjustment)
var rider_base_offset_z: float = -0.30  # Base trim: rider slightly back for nose-up tendency

# Store initial rider Y position (feet on board)
var _rider_base_y: float = 0.15

# Debug info
var debug_speed_kmh: float = 0.0
var debug_pitch_deg: float = 0.0
var debug_aoa_deg: float = 0.0
var debug_lift_ratio: float = 0.0
var debug_foil_depth: float = 0.0
var debug_is_stall: bool = false
var debug_is_vent: bool = false
var debug_thrust: float = 0.0  # Current pump thrust

# Physics constants
const GRAVITY: float = 9.81
const WATER_Y: float = 0.0

# Debug frame counter
var _frame_count: int = 0
var _auto_pump_test: bool = false  # Toggle with P key
var _initial_velocity_test: bool = false  # Give initial velocity for testing foil physics

# Initial state for restart
var _initial_position: Vector3
var _initial_rotation: Vector3


# ========================
# Godot Callbacks
# ========================

func _ready() -> void:
	# Store initial state for restart
	_initial_position = position
	_initial_rotation = rotation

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

	# Debug: Check rider animation setup
	if rider_anim:
		print("[RIDER] AnimationPlayer found at: ", rider_anim.get_path())
		print("[RIDER] Animations: ", rider_anim.get_animation_list())
	else:
		print("[RIDER] WARNING: No AnimationPlayer found at $RiderMesh/AnimationPlayer")
		# Try to find AnimationPlayer anywhere in RiderMesh
		if rider_mesh:
			print("[RIDER] RiderMesh children: ")
			for child in rider_mesh.get_children():
				print("  - ", child.name, " (", child.get_class(), ")")
				for subchild in child.get_children():
					print("    - ", subchild.name, " (", subchild.get_class(), ")")


func _physics_process(delta: float) -> void:
	_handle_input(delta)

	# Rider Y position is now fixed - the squat animation handles the visual movement
	if rider_mesh:
		rider_mesh.position.y = _rider_base_y

	# Update rider squat animation based on pump phase
	# EXTEND (sin=+1, standing) -> animation at start (0)
	# FLEX (sin=-1, crouching) -> animation at halfway point (50%)
	if rider_anim and rider_anim.has_animation("mixamo_com"):
		var anim_length: float = rider_anim.get_animation("mixamo_com").length
		var anim_position: float = (1.0 - sin(pump_phase)) / 2.0 * anim_length * 0.5
		rider_anim.play("mixamo_com")
		rider_anim.seek(anim_position, true)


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
	# 2. Heave Pump Mechanics
	# ================
	_apply_heave_pump(state, delta)

	# ================
	# 3. Foil Hydrodynamics
	# ================
	var foil_result: Dictionary = _calculate_foil_forces(state, foil_front_point.position, foil_area_m2, foil_AR, foil_cd0, 0.0)
	var stab_result: Dictionary = _calculate_foil_forces(state, foil_stab_point.position, stab_area_m2, stab_AR, foil_cd0, deg_to_rad(stab_angle_deg))

	# Apply foil forces (drag always applies when foil is in water)
	if foil_result.drag > 0:
		state.apply_force(foil_result.force, foil_front_point.position)
	if stab_result.drag > 0:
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
	# 6. Mast & Fuselage Drag
	# ================
	_apply_mast_drag(state)

	# ================
	# 7. Steering
	# ================
	_apply_steering(state)

	# Detailed foiling status log (every 47 frames - prime number avoids sync with pump cycle)
	if _frame_count % 47 == 0:
		var state_str: String = "DISP" if current_state == BoardState.DISPLACEMENT else "FOIL"
		var pump_str: String = "PUMP" if (_auto_pump_test or pump_state != PumpState.IDLE) else "----"
		var lift_status: String = "LOW"
		if debug_lift_ratio > 0.95:
			lift_status = "FOIL!"
		elif debug_lift_ratio > 0.7:
			lift_status = "RISING"
		elif debug_lift_ratio > 0.3:
			lift_status = "PARTIAL"

		# Determine nose position relative to water
		var nose_world: Vector3 = global_transform * Vector3(0, 0, 0.7)  # Front of board
		var tail_world: Vector3 = global_transform * Vector3(0, 0, -0.7)  # Back of board
		var nose_depth: float = WATER_Y - nose_world.y  # Positive = underwater
		var tail_depth: float = WATER_Y - tail_world.y

		var pitch_status: String = "LEVEL"
		if nose_depth > 0.1 and tail_depth < 0:
			pitch_status = "NOSE-DIVE!"
		elif nose_depth < 0 and tail_depth > 0.1:
			pitch_status = "TAIL-DIVE"
		elif nose_depth < -0.1:
			pitch_status = "NOSE-UP"
		elif tail_depth < -0.1:
			pitch_status = "TAIL-UP"

		# Target pitch for foiling attitude
		var target_pitch_display: float = clampf(speed * 1.5, 0.0, 8.0)

		print("=== FOIL STATUS [%.1fs] ===" % [_frame_count / 60.0])
		print("  Board: y=%.2f pitch=%.1f°/%.1f° | Nose:%.2f Tail:%.2f [%s]" % [
			global_position.y, rad_to_deg(pitch), target_pitch_display, nose_depth, tail_depth, pitch_status
		])
		print("  Speed: %.1f m/s (%.1f km/h) | vel_y=%.2f" % [
			speed, speed * 3.6, velocity.y
		])
		print("  Foil: depth=%.2fm AoA=%.1f° lift=%.0fN/%.0fN (%.0f%%) [%s] %s%s" % [
			debug_foil_depth, debug_aoa_deg,
			foil_result.lift, total_lift, debug_lift_ratio * 100,
			lift_status,
			"STALL " if debug_is_stall else "",
			"VENT " if debug_is_vent else ""
		])
		print("  Pump: %s heave=%.0fcm thrust=%.0fN" % [
			pump_str, rider_heave_pos * 100, debug_thrust
		])
		print("")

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
	# Reduced to allow pitch-up for foiling (was speed * 15.0)
	var speed_pitch_damping: float = speed * 5.0  # Gentler damping
	state.apply_torque(Vector3(-state.angular_velocity.x * speed_pitch_damping, 0, 0))

	# Hard pitch limits to prevent runaway - apply strong corrective torque at extremes
	var pitch: float = rotation.x
	var min_pitch_rad: float = deg_to_rad(-5.0)  # Max 5° nose down
	var max_pitch_rad: float = deg_to_rad(15.0)  # Max 15° nose up
	if pitch < min_pitch_rad:
		var pitch_error: float = min_pitch_rad - pitch
		var correction_torque: float = pitch_error * 200.0  # Strong correction
		state.apply_torque(Vector3(correction_torque, 0, 0))
	elif pitch > max_pitch_rad:
		var pitch_error: float = pitch - max_pitch_rad
		var correction_torque: float = pitch_error * 200.0
		state.apply_torque(Vector3(-correction_torque, 0, 0))

	if submerged > 0:
		var submerged_fraction: float = clampf(submerged / 0.1, 0.0, 1.0)

		# Angular damping for pitch/roll stability in water
		var angular_damp_force: float = 50.0 * submerged_fraction  # Increased damping
		state.apply_torque(-state.angular_velocity * angular_damp_force)

		# Pitch restoring torque - targets a speed-dependent foiling attitude
		# At rest: target level (0°)
		# At foiling speed: target nose-up (~5°) for positive AoA
		var pitch_angle: float = rotation.x
		var is_pumping: bool = pump_state != PumpState.IDLE or _auto_pump_test

		# Target pitch increases with speed for foiling
		# At 3.5 m/s (takeoff), target ~5° nose up
		var target_pitch_deg: float = clampf(speed * 1.5, 0.0, 8.0)  # Max 8° at high speed
		var target_pitch_rad: float = deg_to_rad(target_pitch_deg)
		var pitch_error: float = pitch_angle - target_pitch_rad

		# Restoring strength - very strong to overcome foil moments
		var restoring_strength: float = 300.0 * submerged_fraction  # Strong base
		# Don't reduce much at speed - we need to reach target pitch for foiling
		if is_pumping:
			restoring_strength *= 0.8  # 80% restoring during pump

		state.apply_torque(Vector3(-pitch_error * restoring_strength, 0, 0))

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


func _apply_heave_pump(state: PhysicsDirectBodyState3D, delta: float) -> void:
	# Simplified pump physics based on physics.md
	# Pumping generates THRUST through oscillating the hydrofoil

	# Only pump when active
	if pump_state == PumpState.IDLE and not _auto_pump_test:
		pump_phase = 0.0
		pump_pitch_offset = 0.0
		rider_heave_pos = 0.0
		rider_heave_vel = 0.0
		return

	# Angular frequency
	var omega: float = TAU * optimal_pump_freq_hz

	# Phase behavior depends on autopump vs manual mode
	if _auto_pump_test:
		# Autopump: auto-advance phase continuously
		var phase_increment: float = omega * delta
		pump_phase += phase_increment

		if pump_phase > TAU:
			pump_phase -= TAU

		# Track pump state for HUD
		pump_state = PumpState.EXTEND if pump_phase < PI else PumpState.FLEX
	else:
		# Manual mode: phase is set by spacebar press, interpolate smoothly toward target
		# Use PI/2 and 3*PI/2 for maximum visual difference (sin extremes)
		# EXTEND: rider UP (sin = +1), FLEX: rider DOWN (sin = -1)
		var target_phase: float = PI / 2.0 if pump_state == PumpState.EXTEND else 3.0 * PI / 2.0
		var phase_speed: float = omega * 1.5  # Fast transition for responsive feel

		# Handle wrap-around when going from FLEX (3*PI/2) to EXTEND (PI/2)
		if pump_state == PumpState.EXTEND and pump_phase > PI:
			pump_phase -= TAU  # Wrap to negative to go the short way
		elif pump_state == PumpState.FLEX and pump_phase < PI:
			pump_phase += TAU  # Wrap to go the short way

		pump_phase = move_toward(pump_phase, target_phase, phase_speed * delta)

		# Only normalize once we've reached the target (not during transition)
		if is_equal_approx(pump_phase, target_phase):
			if pump_phase < 0:
				pump_phase += TAU
			elif pump_phase > TAU:
				pump_phase -= TAU

	# ========================================
	# 1. KINEMATIC HEAVE (rider position)
	# ========================================
	# Track previous phase to calculate actual phase velocity
	var prev_heave_pos: float = rider_heave_pos

	# Heave motion shifted UP so rider never goes below base position
	# FLEX (sin=-1): heave = 0 (at base, crouched)
	# EXTEND (sin=+1): heave = +0.50m (fully extended up)
	# This gives full range of motion without clipping through board
	var raw_heave_pos: float = heave_amplitude_m * (sin(pump_phase) + 1.0)  # Range: 0 to 2*amplitude
	rider_heave_pos = raw_heave_pos

	# Calculate actual heave velocity from position change (not theoretical)
	# This ensures velocity is zero when phase stops changing (manual mode holding position)
	if delta > 0:
		rider_heave_vel = (rider_heave_pos - prev_heave_pos) / delta
	else:
		rider_heave_vel = 0.0

	# Store pitch offset for debug
	pump_pitch_offset = 0.0  # No longer artificially controlling pitch

	# ========================================
	# 2. CALCULATE PUMP THRUST
	# ========================================
	# Simplified thrust from pumping based on Strouhal number
	# Ct_avg ≈ (π × k² × A₀²) / 4
	# k = Strouhal number = (ω × chord) / velocity

	var speed: float = state.linear_velocity.length()
	var chord_length: float = 0.18  # Typical foil chord ~18cm

	# At low speeds, use direct pumping thrust (like paddling)
	# At higher speeds, use aerodynamic thrust model
	var thrust: float = 0.0
	var k: float = 0.0

	# Thrust from pumping motion - based on heave VELOCITY, not position
	# Thrust is generated by the motion of pumping, not by holding a position
	# Physics: thrust comes from the oscillating motion pushing water backward
	var pump_force: float = rider_mass_kg * 5.0  # ~375N thrust at peak
	var normalized_vel: float = absf(rider_heave_vel) / (heave_amplitude_m * omega)

	# Minimum thrust when actively pumping allows restart from stopped state
	var min_thrust_fraction: float = 0.15  # 15% of max thrust when starting pump
	var is_actively_pumping: bool = pump_state != PumpState.IDLE or _auto_pump_test
	var thrust_fraction: float = clampf(normalized_vel, 0.0, 1.0)
	if is_actively_pumping and thrust_fraction < min_thrust_fraction:
		thrust_fraction = min_thrust_fraction
	thrust = pump_force * thrust_fraction

	# Pitch-up torque during pump: rider leans back during push phase
	# Adaptive: reduce when already pitched up, increase when nose is down
	var current_pitch: float = rotation.x
	var target_foil_pitch: float = deg_to_rad(4.0)  # Target 4° for foiling

	# Base pitch-up torque from pumping - reduced for stability
	var pitch_up_torque: float = 20.0 * sin(pump_phase)  # Reduced from 30

	# Aggressively reduce if already pitched up enough
	if current_pitch > target_foil_pitch:
		var excess: float = current_pitch - target_foil_pitch
		pitch_up_torque *= maxf(0.0, 1.0 - excess * 15.0)  # More aggressive reduction

	# Height-based pitch regulation to prevent porpoising
	# If foil is getting too shallow, pitch DOWN strongly to descend
	var foil_world_y: float = global_transform.origin.y - mast_height_m
	var foil_depth: float = WATER_Y - foil_world_y
	var min_safe_depth: float = 0.25  # Want foil at least 25cm underwater for margin

	if foil_depth < min_safe_depth and foil_depth > 0:
		# Foil too shallow - pitch nose down to descend
		var depth_error: float = min_safe_depth - foil_depth
		var descent_torque: float = -depth_error * 300.0  # Very strong nose-down correction
		pitch_up_torque += descent_torque

	# Foiling pitch stabilizer: maintain target pitch during flight
	# Height stability comes from stable pitch → stable AoA → stable lift
	if global_position.y > 0.05:  # Board is above water (potentially foiling)
		var foil_target_pitch: float = deg_to_rad(4.0)  # Target 4° for stable foiling

		# Strong pitch correction to target (current_pitch already defined above)
		var foil_pitch_error: float = foil_target_pitch - current_pitch
		var foil_pitch_correction: float = foil_pitch_error * 150.0  # Strong pitch correction

		# Pitch rate damping to prevent oscillation
		var foil_pitch_damping: float = -state.angular_velocity.x * 80.0

		state.apply_torque(Vector3(foil_pitch_correction + foil_pitch_damping, 0, 0))

		# Gentle vertical velocity damping only (no height forcing)
		var vert_damping: float = -state.linear_velocity.y * 50.0
		state.apply_central_force(Vector3.UP * vert_damping)

	state.apply_torque(Vector3(pitch_up_torque, 0, 0))

	# Store k for debug
	if speed > 0.5:
		k = (omega * chord_length) / speed

	# Clamp thrust to reasonable value
	thrust = minf(thrust, mass * GRAVITY * 0.5)  # Max 0.5g
	debug_thrust = thrust  # Store for logging

	# ========================================
	# 3. APPLY FORCES
	# ========================================
	# Thrust in world-space forward direction (negative Z)
	# Using world-space prevents pitch feedback loop
	var forward_dir: Vector3 = Vector3(0, 0, -1)
	state.apply_central_force(forward_dir * thrust)

	# Rider weight - DISABLED for now, causes pitch instability
	# TODO: Implement proper pitch control through foil angle changes instead
	#var weight_shift: float = 0.08 * sin(pump_phase)
	#var rider_weight: float = rider_mass_kg * GRAVITY * 0.2
	#var force_point: Vector3 = Vector3(0, 0, rider_base_offset_z + weight_shift)
	#var local_down: Vector3 = -global_transform.basis.y
	#state.apply_force(local_down * rider_weight, force_point)

	# Debug output (every 37 frames to avoid phase sync)
	if _auto_pump_test and _frame_count % 37 == 0:
		var state_str: String = "EXT" if pump_state == PumpState.EXTEND else "FLX"
		print("[PUMP] %s phase=%.0f° heave=%.2fm thrust=%.0fN k=%.2f | y=%.2f spd=%.1fm/s" % [
			state_str,
			rad_to_deg(pump_phase),
			rider_heave_pos,
			thrust,
			k,
			global_position.y,
			speed
		])

	# Autopump: restart cycle
	if _auto_pump_test and pump_state == PumpState.IDLE:
		pump_state = PumpState.EXTEND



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
	var is_pumping: bool = pump_state != PumpState.IDLE or _auto_pump_test

	match current_state:
		BoardState.DISPLACEMENT:
			if total_lift > 0.95 * total_weight and speed > takeoff_speed_mps and debug_foil_depth > 0.05:
				current_state = BoardState.FOILING
				linear_damp = linear_damp_foiling
			elif is_pumping:
				linear_damp = linear_damp_pumping
			else:
				linear_damp = linear_damp_displacement

		BoardState.FOILING:
			if total_lift < 0.7 * total_weight or debug_is_stall or debug_foil_depth <= 0:
				current_state = BoardState.DISPLACEMENT
				linear_damp = linear_damp_pumping if is_pumping else linear_damp_displacement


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


func _apply_mast_drag(state: PhysicsDirectBodyState3D) -> void:
	var velocity: Vector3 = state.linear_velocity
	var speed: float = velocity.length()
	if speed < 0.1:
		return

	# Mast depth: from board bottom to foil
	var board_y: float = global_position.y
	var mast_bottom_y: float = board_y - mast_height_m

	# How much of mast is submerged (0-1)
	var mast_submerged: float = clampf((WATER_Y - mast_bottom_y) / mast_height_m, 0.0, 1.0)

	if mast_submerged < 0.01:
		return

	# Dynamic pressure
	var q: float = 0.5 * water_density * speed * speed

	# Mast drag (proportional to submerged length)
	var mast_drag: float = q * mast_frontal_area_m2 * mast_drag_cd * mast_submerged

	# Fuselage drag (only when foil is submerged)
	var foil_submerged: float = clampf((WATER_Y - mast_bottom_y) / 0.1, 0.0, 1.0)
	var fuselage_drag: float = q * fuselage_frontal_area_m2 * fuselage_drag_cd * foil_submerged

	var total_drag: float = mast_drag + fuselage_drag
	var drag_direction: Vector3 = -velocity.normalized()

	state.apply_central_force(drag_direction * total_drag)


func _apply_steering(state: PhysicsDirectBodyState3D) -> void:
	# Yaw control with A/D
	var yaw_input: float = Input.get_action_strength("yaw_right") - Input.get_action_strength("yaw_left")
	if absf(yaw_input) > 0.01:
		state.apply_torque(Vector3.UP * yaw_torque_strength * yaw_input)


func _handle_input(delta: float) -> void:
	# Restart with R
	if Input.is_action_just_pressed("restart"):
		_restart()
		return

	# Toggle autopump with P
	if Input.is_action_just_pressed("toggle_autopump"):
		_auto_pump_test = not _auto_pump_test
		print("[PUMP] Auto-pump: %s" % ("ON" if _auto_pump_test else "OFF"))

	# Pitch trim with W/S (shifts rider base position)
	var pitch_input: float = Input.get_action_strength("pitch_forward") - Input.get_action_strength("pitch_back")
	rider_base_offset_z += pitch_input * pitch_trim_speed * delta
	rider_base_offset_z = clampf(rider_base_offset_z, -0.3, 0.3)  # Limit trim range

	# Manual pump with SPACE key - player controls rhythm
	# Each press toggles between EXTEND and FLEX phase
	if Input.is_action_just_pressed("pump"):
		_record_pump_interval()
		_update_rhythm_quality()

		# Toggle between EXTEND and FLEX
		# Phase will animate toward target in _apply_heave_pump()
		if pump_state == PumpState.EXTEND:
			pump_state = PumpState.FLEX
		else:
			pump_state = PumpState.EXTEND


func _restart() -> void:
	# Reset position and rotation
	position = _initial_position
	rotation = _initial_rotation

	# Reset velocities
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO

	# Reset pump state
	pump_state = PumpState.IDLE
	pump_phase = 0.0
	pump_pitch_offset = 0.0
	rider_heave_pos = 0.0
	rider_heave_vel = 0.0
	pump_cycle_time = 0.0

	# Reset rhythm tracking
	last_pump_time = 0.0
	pump_intervals.clear()
	rhythm_quality = 0.5

	# Reset state
	current_state = BoardState.DISPLACEMENT

	# Reset debug values
	debug_speed_kmh = 0.0
	debug_pitch_deg = 0.0
	debug_aoa_deg = 0.0
	debug_lift_ratio = 0.0
	debug_foil_depth = 0.0
	debug_is_stall = false
	debug_is_vent = false
	debug_thrust = 0.0

	print("[RESTART] Board reset to initial position")


func _record_pump_interval() -> void:
	var current_time: float = Time.get_ticks_msec() / 1000.0

	if last_pump_time > 0.0:
		var interval: float = current_time - last_pump_time
		# Only record reasonable intervals (0.3s to 3s = 0.33Hz to 3.3Hz)
		if interval > 0.3 and interval < 3.0:
			pump_intervals.append(interval)
			# Keep only last 6 intervals
			while pump_intervals.size() > 6:
				pump_intervals.remove_at(0)

	last_pump_time = current_time


func _update_rhythm_quality() -> void:
	if pump_intervals.size() < 2:
		rhythm_quality = 0.5  # Neutral quality with insufficient data
		return

	# Calculate average frequency from intervals
	var sum: float = 0.0
	for interval in pump_intervals:
		sum += interval
	var avg_interval: float = sum / pump_intervals.size()
	var avg_freq: float = 1.0 / avg_interval

	# Calculate frequency error from optimal
	var freq_error: float = absf(avg_freq - optimal_pump_freq_hz)

	# Gaussian quality function: quality = exp(-(error/tolerance)²)
	# At optimal frequency: quality = 1.0
	# At tolerance boundary: quality ≈ 0.37
	var normalized_error: float = freq_error / freq_tolerance_hz
	rhythm_quality = exp(-normalized_error * normalized_error)

	# Scale to useful range: 0.6 (bad rhythm) to 1.2 (great rhythm)
	rhythm_quality = 0.6 + rhythm_quality * 0.6

	# Debug output
	if _frame_count % 30 == 0:
		print("[RHYTHM] freq=%.2f Hz (opt=%.2f) quality=%.2f" % [avg_freq, optimal_pump_freq_hz, rhythm_quality])


# ========================
# Debug Interface
# ========================

func get_debug_info() -> Dictionary:
	# Calculate current pump frequency from intervals
	var current_freq: float = 0.0
	if pump_intervals.size() > 0:
		var sum: float = 0.0
		for interval in pump_intervals:
			sum += interval
		current_freq = pump_intervals.size() / sum

	# Get pump state as string
	var pump_state_str: String = "IDLE"
	match pump_state:
		PumpState.EXTEND: pump_state_str = "EXTEND"
		PumpState.FLEX: pump_state_str = "FLEX"

	return {
		"speed_kmh": debug_speed_kmh,
		"pitch_deg": debug_pitch_deg,
		"aoa_deg": debug_aoa_deg,
		"optimal_freq_hz": optimal_pump_freq_hz,
		"current_freq_hz": current_freq,
		"rhythm_quality": rhythm_quality,
		"pump_state": pump_state_str,
		"heave_pos_cm": rider_heave_pos * 100.0,
		"lift_ratio": debug_lift_ratio,
		"foil_depth_m": debug_foil_depth,
		"rider_base_cm": rider_base_offset_z * 100.0,
		"is_foiling": current_state == BoardState.FOILING,
		"is_stall": debug_is_stall,
		"is_vent": debug_is_vent,
		"is_autopump": _auto_pump_test,
		"pump_phase_deg": rad_to_deg(pump_phase),
		"pitch_offset_deg": rad_to_deg(pump_pitch_offset)
	}
