class_name AutoQuality extends Node
## Measures the frame time of quality settings, from the best looking to the lightest, then applies the
## best one which holds the target FPS on this computer. The result is kept for the next launches.

const SAVE_PATH := 'user://auto_quality.cfg'
const SAVE_VERSION := 2
const TARGET_FPS := 30
const MAX_FRAME_TIME := 29.0 # In milliseconds. Slightly below 1/30 s to keep a margin.
const WARMUP_TIME := 1.5     # In seconds, per candidate.
const MEASURE_TIME := 3.0

const _BASE := { map_size = 1024, mesh_quality = 2, updates = 30.0, alternate = true, particles = 16384, volumetric_fog = false, msaa = Viewport.MSAA_DISABLED, fxaa = true, max_fps = TARGET_FPS }
## [nom, réglages (qui complètent ceux de _BASE)]. All candidates keep the full wave detail.
const CANDIDATES := [
	['Élevé, image complète', { max_pixels = 0, volumetric_fog = true, particles = 32768, msaa = Viewport.MSAA_2X, fxaa = false }],
	['Élevé 1440p + brume', { max_pixels = 2560*1440, volumetric_fog = true }],
	['Élevé 1440p', { max_pixels = 2560*1440 }],
	['Élevé 1080p', { max_pixels = 1920*1080 }],
	['Élevé 900p', { max_pixels = 1600*900 }],
	['Élevé 900p, moins d\'embruns', { max_pixels = 1600*900, particles = 4096 }],
	['Élevé 720p, moins d\'embruns', { max_pixels = 1280*720, particles = 4096 }],
]
## Only measured to find out the highest FPS which the system allows.
const REFERENCE := ['Témoin minimum', { map_size = 128, max_pixels = 640*360, mesh_quality = 0, particles = 256 }]

signal finished

var main : Node3D
var running := false
var report := ''
var _lost_focus := false

func _init(main_ : Node3D) -> void:
	main = main_

static func get_settings(candidate : Array) -> Dictionary:
	return _BASE.merged(candidate[1], true)

## Returns the settings found by a previous run, or an empty dictionary.
static func load_settings() -> Dictionary:
	var config := ConfigFile.new()
	if config.load(SAVE_PATH) != OK or config.get_value('auto', 'version', 0) != SAVE_VERSION: return {}
	var index : int = config.get_value('auto', 'candidate', -1)
	return get_settings(CANDIDATES[index]) if index >= 0 and index < CANDIDATES.size() else {}

func run() -> void:
	if running: return
	running = true
	_lost_focus = false
	var lines : PackedStringArray = []
	var average_times : Array[float] = []
	var tests := CANDIDATES + [REFERENCE]
	for i in tests.size():
		report = 'Test %d/%d : %s\nReste sur cette fenêtre.' % [i + 1, tests.size(), tests[i][0]]
		var settings := get_settings(tests[i])
		settings.max_fps = 0
		settings.updates = 0.0   # Updates waves every frame, which is the cost at the target FPS.
		main.apply_settings(settings)

		await _wait(WARMUP_TIME)
		var times : Array[float] = await _measure(MEASURE_TIME)
		var average : float = times.reduce(func(a, b): return a + b, 0.0) / times.size()
		times.sort()
		var slowest : float = times[mini(times.size() - 1, int(times.size() * 0.95))]
		average_times.push_back(average)
		var gpu := RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid())
		lines.push_back('%s : %d FPS (%.0f ms, pics %.0f, image %.0f)' % [tests[i][0], roundi(1000.0 / average), average, slowest, gpu])

	# The system may cap the FPS (e.g., low power mode), which even the lightest settings can't exceed.
	var floor_time : float = average_times.back()
	var is_capped := floor_time > MAX_FRAME_TIME
	var limit := maxf(MAX_FRAME_TIME, floor_time * 1.05)
	var best := 0
	while best < CANDIDATES.size() - 1 and average_times[best] > limit:
		best += 1

	main.apply_settings(get_settings(CANDIDATES[best]))
	report = 'Gardé : %s\n' % CANDIDATES[best][0]
	if average_times[best] > limit: report += 'Aucun réglage Élevé ne tient %d FPS, voici le plus fluide.\n' % TARGET_FPS
	if is_capped: report += 'Le Mac bride à %d FPS, quels que soient les réglages.\n' % roundi(1000.0 / floor_time)
	if _lost_focus: report += 'Fenêtre quittée pendant le test : à refaire.\n'
	report += '\n'.join(lines)
	print(report)
	if not is_capped and not _lost_focus:
		var config := ConfigFile.new()
		config.set_value('auto', 'version', SAVE_VERSION)
		config.set_value('auto', 'candidate', best)
		config.save(SAVE_PATH)
	running = false
	finished.emit()

func _wait(seconds : float) -> void:
	var end := Time.get_ticks_usec() + int(seconds * 1e6)
	while Time.get_ticks_usec() < end:
		await get_tree().process_frame

## Returns the duration of each frame (in milliseconds).
func _measure(seconds : float) -> Array[float]:
	var times : Array[float] = []
	var start := Time.get_ticks_usec()
	var last := start
	while last - start < seconds * 1e6 or times.is_empty():
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		times.push_back((now - last) / 1e3)
		last = now
	return times

func _notification(what : int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT: _lost_focus = true
