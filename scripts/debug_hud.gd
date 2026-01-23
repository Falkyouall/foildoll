extends CanvasLayer

@onready var speed_label: Label = $VBoxContainer/SpeedLabel
@onready var pitch_label: Label = $VBoxContainer/PitchLabel
@onready var aoa_label: Label = $VBoxContainer/AoALabel
@onready var pump_state_label: Label = $VBoxContainer/PumpStateLabel
@onready var rhythm_label: Label = $VBoxContainer/RhythmLabel
@onready var heave_label: Label = $VBoxContainer/HeaveLabel
@onready var lift_ratio_label: Label = $VBoxContainer/LiftRatioLabel
@onready var foil_depth_label: Label = $VBoxContainer/FoilDepthLabel
@onready var trim_label: Label = $VBoxContainer/TrimLabel
@onready var flags_label: Label = $VBoxContainer/FlagsLabel

var board: RigidBody3D


func _ready() -> void:
	board = get_parent()


func _process(_delta: float) -> void:
	if not board or not board.has_method("get_debug_info"):
		return

	var info: Dictionary = board.get_debug_info()

	speed_label.text = "Speed: %.1f km/h" % info.get("speed_kmh", 0.0)
	pitch_label.text = "Pitch: %.1f deg" % info.get("pitch_deg", 0.0)
	aoa_label.text = "AoA: %.1f deg" % info.get("aoa_deg", 0.0)

	# Pump state display
	var pump_state: String = info.get("pump_state", "IDLE")
	var autopump_str: String = " [AUTO]" if info.get("is_autopump", false) else ""
	pump_state_label.text = "Pump: %s%s [SPACE]" % [pump_state, autopump_str]

	# Rhythm quality display with frequency
	var current_freq: float = info.get("current_freq_hz", 0.0)
	var optimal_freq: float = info.get("optimal_freq_hz", 1.3)
	var rhythm_quality: float = info.get("rhythm_quality", 0.5)
	var quality_str: String = "---"
	if current_freq > 0:
		if rhythm_quality >= 1.0:
			quality_str = "GREAT"
		elif rhythm_quality >= 0.85:
			quality_str = "GOOD"
		elif rhythm_quality >= 0.7:
			quality_str = "OK"
		else:
			quality_str = "POOR"
	rhythm_label.text = "Rhythm: %.2f Hz (opt %.1f) %s" % [current_freq, optimal_freq, quality_str]

	# Heave position display
	var heave_cm: float = info.get("heave_pos_cm", 0.0)
	var heave_dir: String = "DOWN" if heave_cm < -1.0 else ("UP" if heave_cm > 1.0 else "---")
	heave_label.text = "Heave: %.0f cm %s" % [absf(heave_cm), heave_dir]

	lift_ratio_label.text = "Lift/Weight: %.2f" % info.get("lift_ratio", 0.0)
	foil_depth_label.text = "Foil Depth: %.2f m" % info.get("foil_depth_m", 0.0)

	# Rider base trim (W/S adjustment)
	var base_cm: float = info.get("rider_base_cm", 0.0)
	var base_dir: String = "back" if base_cm < 0 else "fwd"
	trim_label.text = "Trim: %.0f cm %s [W/S]" % [absf(base_cm), base_dir]

	var flags: PackedStringArray = []
	if info.get("is_foiling", false):
		flags.append("FOILING")
	if info.get("is_stall", false):
		flags.append("STALL")
	if info.get("is_vent", false):
		flags.append("VENT")

	flags_label.text = "Flags: %s" % (" | ".join(flags) if flags.size() > 0 else "DISPLACEMENT")
