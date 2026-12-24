@tool
extends Node3D

@onready var viewport : Variant = Engine.get_singleton(&'EditorInterface').get_editor_viewport_3d(0) if Engine.is_editor_hint() else get_viewport()
@onready var camera : Variant = viewport.get_camera_3d()
@onready var water := $Water

## Quality presets, switchable from the settings panel. MEDIUM is the default, HIGH restores the original demo's
## settings. The 3D resolution is limited to `max_pixels` (0 is unlimited), whatever the window's size. It
## can then drop down to `min_scale` times that limit to hold the target FPS.
enum Quality { LIGHT, MEDIUM, HIGH }
const QUALITY_NAMES := ['Léger', 'Moyen', 'Élevé']
const QUALITY_SETTINGS := {
	Quality.LIGHT: { map_size = 256, mesh_quality = 0, updates = 30.0, particles = 4096, volumetric_fog = false, max_pixels = 1024*576, min_scale = 0.7, msaa = Viewport.MSAA_DISABLED, max_fps = 60 },
	Quality.MEDIUM: { map_size = 512, mesh_quality = 1, updates = 30.0, particles = 8192, volumetric_fog = false, max_pixels = 1600*900, min_scale = 0.5, msaa = Viewport.MSAA_DISABLED, max_fps = 60 },
	Quality.HIGH: { map_size = 1024, mesh_quality = 2, updates = 50.0, particles = 32768, volumetric_fog = true, max_pixels = 0, min_scale = 1.0, msaa = Viewport.MSAA_2X, max_fps = 0 },
}
const LOW_FPS := 54.0             # Lower the 3D resolution below this...
const STABLE_FPS := 58.0          # ...and try raising it again above this.
const RENDER_SCALE_STEP := 0.1
const RENDER_SCALE_WARMUP := 3.0  # Seconds to ignore after a change (e.g., shader compilation).
const RENDER_SCALE_RETRY := 20.0  # Seconds of stable FPS before trying a higher resolution.

var current_quality := Quality.MEDIUM
var settings_panel : SettingsPanel
var _min_render_scale := 1.0
var _max_render_scale := 1.0
var _render_scale_warmup := 0.0
var _render_scale_timer := 0.0
var _stable_time := 0.0

func _ready() -> void:
	if Engine.is_editor_hint(): return
	apply_quality(Quality.MEDIUM)
	settings_panel = SettingsPanel.new(self)
	add_child(settings_panel)
	get_viewport().size_changed.connect(_reset_render_scale)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)

func apply_quality(quality : Quality) -> void:
	var settings : Dictionary = QUALITY_SETTINGS[quality]
	if water.map_size != settings.map_size: water.map_size = settings.map_size # Rebuilds the wave pipelines!
	water.mesh_quality = settings.mesh_quality
	water.updates_per_second = settings.updates

	var spray : GPUParticles3D = $Water/WaterSprayEmitter
	spray.amount = settings.particles
	spray.process_material.set_shader_parameter(&'num_particles', settings.particles)
	$Environment.environment.volumetric_fog_enabled = settings.volumetric_fog

	current_quality = quality
	_reset_render_scale()
	get_viewport().msaa_3d = settings.msaa
	Engine.max_fps = settings.max_fps
	if settings_panel: settings_panel.sync_quality()

func _reset_render_scale() -> void:
	var settings : Dictionary = QUALITY_SETTINGS[current_quality]
	var window_size := get_window().size
	_max_render_scale = 1.0
	if settings.max_pixels > 0:
		_max_render_scale = clampf(sqrt(float(settings.max_pixels) / maxi(1, window_size.x * window_size.y)), 0.25, 1.0)
	_min_render_scale = maxf(0.25, _max_render_scale * settings.min_scale)
	get_viewport().scaling_3d_scale = _max_render_scale
	_render_scale_warmup = RENDER_SCALE_WARMUP
	_render_scale_timer = 0.0
	_stable_time = 0.0

## Adapts the 3D resolution once per second to hold the target FPS.
func _update_render_scale(delta : float) -> void:
	if _min_render_scale == _max_render_scale: return
	if _render_scale_warmup > 0.0:
		_render_scale_warmup -= delta
		return
	_render_scale_timer += delta
	if _render_scale_timer < 1.0: return
	_render_scale_timer = 0.0

	var fps := Engine.get_frames_per_second()
	var scale := get_viewport().scaling_3d_scale
	_stable_time = _stable_time + 1.0 if fps >= STABLE_FPS else 0.0
	if fps < LOW_FPS:
		scale = maxf(_min_render_scale, scale - RENDER_SCALE_STEP)
		_stable_time = 0.0
	elif _stable_time >= RENDER_SCALE_RETRY:
		scale = minf(_max_render_scale, scale + RENDER_SCALE_STEP)
		_stable_time = 0.0
	if not is_equal_approx(scale, get_viewport().scaling_3d_scale):
		get_viewport().scaling_3d_scale = scale

func _init() -> void:
	if Engine.is_editor_hint(): return
	if DisplayServer.window_get_vsync_mode() == DisplayServer.VSYNC_ENABLED:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	DisplayServer.window_set_size(DisplayServer.screen_get_size() * 0.75)
	DisplayServer.window_set_position(DisplayServer.screen_get_size() * 0.25 / 2.0)

func _process(delta : float) -> void:
	if not Engine.is_editor_hint():
		_update_render_scale(delta)
		camera.enable_camera_movement = not settings_panel.is_mouse_over()

func _physics_process(delta: float) -> void:
	# Shift water mesh whenever player moves into a new tile.
	var snapped_position := Vector3(camera.global_position.x, 0.0, camera.global_position.z).snappedf(water.get_snap_size())
	if not snapped_position.is_equal_approx(water.global_position):
		water.global_position = snapped_position

	# Vary audio samples based on total wind speed across all cascades.
	var total_wind_speed := 0.0
	for params in water.parameters:
		total_wind_speed += params.wind_speed
	$OceanAudioPlayer.volume_db = lerpf(-30.0, 15.0, minf(total_wind_speed/15.0, 1.0))
	$WindAudioPlayer.volume_db = lerpf(5.0, -30.0, minf(total_wind_speed/15.0, 1.0))

func _input(event: InputEvent) -> void:
	if event.is_action_pressed(&'toggle_imgui'):
		settings_panel.visible = not settings_panel.visible
	elif event.is_action_pressed(&'toggle_fullscreen'):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED else DisplayServer.WINDOW_MODE_WINDOWED)
	elif event.is_action_pressed(&'ui_cancel'):
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
