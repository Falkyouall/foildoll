extends CanvasLayer

@onready var speed_label: Label = $VBoxContainer/SpeedLabel
@onready var pitch_label: Label = $VBoxContainer/PitchLabel
@onready var aoa_label: Label = $VBoxContainer/AoALabel
@onready var freq_label: Label = $VBoxContainer/FreqLabel
@onready var manual_freq_label: Label = $VBoxContainer/ManualFreqLabel
@onready var lift_ratio_label: Label = $VBoxContainer/LiftRatioLabel
@onready var foil_depth_label: Label = $VBoxContainer/FoilDepthLabel
@onready var rider_pos_label: Label = $VBoxContainer/RiderPosLabel
@onready var rider_base_label: Label = $VBoxContainer/RiderBaseLabel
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
	freq_label.text = "Pump Freq: %.2f Hz" % info.get("pump_freq_hz", 0.0)
	manual_freq_label.text = "Manual: %.2f Hz [8←→9]" % info.get("manual_pump_freq_hz", 0.0)
	lift_ratio_label.text = "Lift/Weight: %.2f" % info.get("lift_ratio", 0.0)
	foil_depth_label.text = "Foil Depth: %.2f m" % info.get("foil_depth_m", 0.0)

	# Rider position: negative = back (nose up), positive = forward (nose down)
	var rider_cm: float = info.get("rider_offset_cm", 0.0)
	var rider_dir: String = "back" if rider_cm < 0 else "fwd"
	rider_pos_label.text = "Rider: %.0f cm %s" % [absf(rider_cm), rider_dir]

	# Rider base trim (W/S adjustment)
	var base_cm: float = info.get("rider_base_cm", 0.0)
	var base_dir: String = "back" if base_cm < 0 else "fwd"
	rider_base_label.text = "Trim: %.0f cm %s" % [absf(base_cm), base_dir]

	var flags: PackedStringArray = []
	if info.get("is_foiling", false):
		flags.append("FOILING")
	if info.get("is_stall", false):
		flags.append("STALL")
	if info.get("is_vent", false):
		flags.append("VENT")

	flags_label.text = "Flags: %s" % (" | ".join(flags) if flags.size() > 0 else "DISPLACEMENT")
