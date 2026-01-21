extends Node

## Parameter Sweep Test
## Runs automated tests to find optimal pump_frequency_hz and rider_base_offset_z
## for different speeds

# Test-Parameter
var test_speeds: Array[float] = [3.5, 4.5, 5.5, 6.5]
var test_frequencies: Array[float] = [1.0, 1.3, 1.6, 1.9]
var test_trims: Array[float] = [-0.15, -0.08, 0.0, 0.08]

# Aktueller Test-Index
var current_test: int = 0
var test_timer: float = 0.0
var test_duration: float = 8.0  # Sekunden pro Test

# Metriken-Sammlung
var metrics: Dictionary = {}
var current_metrics: Dictionary = {}

@onready var foil_board: RigidBody3D = $"../FoilBoard"

func _ready() -> void:
	print("\n========== PARAMETER SWEEP TEST ==========")
	print("Testing %d speeds x %d frequencies x %d trims = %d combinations" % [
		test_speeds.size(), test_frequencies.size(), test_trims.size(),
		test_speeds.size() * test_frequencies.size() * test_trims.size()
	])
	print("Test duration: %.1f seconds each\n" % test_duration)
	_start_next_test()


func _physics_process(delta: float) -> void:
	test_timer += delta
	_collect_metrics()

	if test_timer >= test_duration:
		_finish_test()
		_start_next_test()


func _start_next_test() -> void:
	# Berechne Parameter-Indices
	var total_tests: int = test_speeds.size() * test_frequencies.size() * test_trims.size()
	if current_test >= total_tests:
		_output_results()
		return

	var speed_idx: int = current_test / (test_frequencies.size() * test_trims.size())
	var freq_idx: int = (current_test / test_trims.size()) % test_frequencies.size()
	var trim_idx: int = current_test % test_trims.size()

	var speed: float = test_speeds[speed_idx]
	var freq: float = test_frequencies[freq_idx]
	var trim: float = test_trims[trim_idx]

	# Setze Parameter
	foil_board.pump_frequency_hz = freq
	foil_board.rider_base_offset_z = trim

	# Reset Board-Position: start at water level with slight nose-up pitch
	foil_board.global_position = Vector3(0, 0.0, 0)  # At water level
	foil_board.linear_velocity = Vector3(0, 0.3, -speed)  # Slight upward velocity
	foil_board.rotation = Vector3(deg_to_rad(3.0), 0, 0)  # 3° nose-up
	foil_board.angular_velocity = Vector3.ZERO
	foil_board._auto_pump_test = true

	# Reset Metriken
	current_metrics = {
		"speed": speed,
		"frequency": freq,
		"trim": trim,
		"lift_samples": [],
		"height_samples": [],
		"aoa_samples": [],
		"stall_count": 0,
		"max_speed": speed
	}

	test_timer = 0.0
	print("[TEST %d/%d] speed=%.1f m/s freq=%.1f Hz trim=%.2f m" % [
		current_test + 1, total_tests, speed, freq, trim
	])


func _collect_metrics() -> void:
	if not foil_board:
		return

	var info: Dictionary = foil_board.get_debug_info()
	current_metrics.lift_samples.append(info.lift_ratio)
	current_metrics.height_samples.append(foil_board.global_position.y)
	current_metrics.aoa_samples.append(info.aoa_deg)
	if info.is_stall:
		current_metrics.stall_count += 1
	current_metrics.max_speed = maxf(current_metrics.max_speed, info.speed_kmh / 3.6)


func _finish_test() -> void:
	# Berechne Durchschnitte
	var avg_lift: float = _average(current_metrics.lift_samples)
	var avg_height: float = _average(current_metrics.height_samples)
	var aoa_std: float = _std_dev(current_metrics.aoa_samples)

	var key: String = "%.1f_%.1f_%.2f" % [
		current_metrics.speed, current_metrics.frequency, current_metrics.trim
	]
	metrics[key] = {
		"speed": current_metrics.speed,
		"frequency": current_metrics.frequency,
		"trim": current_metrics.trim,
		"avg_lift_ratio": avg_lift,
		"avg_height": avg_height,
		"aoa_stability": aoa_std,
		"stall_count": current_metrics.stall_count,
		"max_speed_mps": current_metrics.max_speed
	}

	# Score berechnen (higher = better)
	var score: float = avg_lift * 100 - aoa_std * 10 - current_metrics.stall_count * 50
	if avg_height > 0.1 and avg_height < 0.3:
		score += 20  # Bonus for ideal height

	print("  -> lift=%.2f height=%.2fm aoa_std=%.1f stalls=%d max=%.1fm/s SCORE=%.0f" % [
		avg_lift, avg_height, aoa_std, current_metrics.stall_count,
		current_metrics.max_speed, score
	])

	current_test += 1


func _output_results() -> void:
	print("\n========== OPTIMALE PARAMETER PRO GESCHWINDIGKEIT ==========\n")

	for speed in test_speeds:
		var best_score: float = -999.0
		var best_key: String = ""
		var best_m: Dictionary = {}

		for key in metrics:
			var m: Dictionary = metrics[key]
			if absf(m.speed - speed) < 0.1:  # Match speed
				var score: float = m.avg_lift_ratio * 100 - m.aoa_stability * 10 - m.stall_count * 50
				if m.avg_height > 0.1 and m.avg_height < 0.3:
					score += 20
				if score > best_score:
					best_score = score
					best_key = key
					best_m = m

		if best_m.size() > 0:
			print("Speed %.1f m/s -> freq=%.1f Hz, trim=%.2fm | lift=%.2f, height=%.2fm, aoa_std=%.1f, score=%.0f" % [
				speed, best_m.frequency, best_m.trim,
				best_m.avg_lift_ratio, best_m.avg_height, best_m.aoa_stability, best_score
			])

	print("\n========== ALL RESULTS (sorted by score) ==========\n")

	# Sort all results by score
	var sorted_results: Array = []
	for key in metrics:
		var m: Dictionary = metrics[key]
		var score: float = m.avg_lift_ratio * 100 - m.aoa_stability * 10 - m.stall_count * 50
		if m.avg_height > 0.1 and m.avg_height < 0.3:
			score += 20
		sorted_results.append({"key": key, "m": m, "score": score})

	sorted_results.sort_custom(func(a, b): return a.score > b.score)

	print("| Speed | Freq | Trim   | Lift  | Height | AoA Std | Stalls | Score |")
	print("|-------|------|--------|-------|--------|---------|--------|-------|")
	for r in sorted_results:
		var m: Dictionary = r.m
		print("| %5.1f | %4.1f | %6.2f | %5.2f | %6.2f | %7.1f | %6d | %5.0f |" % [
			m.speed, m.frequency, m.trim, m.avg_lift_ratio, m.avg_height,
			m.aoa_stability, m.stall_count, r.score
		])

	print("\n========== TEST COMPLETE ==========")
	get_tree().quit()


func _average(arr: Array) -> float:
	if arr.is_empty():
		return 0.0
	var sum: float = 0.0
	for v in arr:
		sum += v
	return sum / arr.size()


func _std_dev(arr: Array) -> float:
	if arr.size() < 2:
		return 0.0
	var avg: float = _average(arr)
	var sum_sq: float = 0.0
	for v in arr:
		sum_sq += (v - avg) * (v - avg)
	return sqrt(sum_sq / arr.size())
