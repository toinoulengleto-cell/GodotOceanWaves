@tool
extends Node3D

@onready var viewport : Variant = Engine.get_singleton(&'EditorInterface').get_editor_viewport_3d(0) if Engine.is_editor_hint() else get_viewport()
@onready var camera : Variant = viewport.get_camera_3d()
@onready var water := $Water

## Quality presets, switchable from the settings panel. HIGH is the default and targets 30 FPS, ULTRA
## restores the original demo's settings and needs a powerful GPU. The 3D resolution is limited to
## `max_pixels` (0 is unlimited), whatever the window's size.
enum Quality { LIGHT, MEDIUM, HIGH, ULTRA, AUTO }
const QUALITY_NAMES := ['Léger', 'Moyen', 'Élevé', 'Ultra']
const QUALITY_SETTINGS := {
	Quality.LIGHT: { map_size = 256, mesh_quality = 0, updates = 30.0, alternate = true, particles = 4096, volumetric_fog = false, max_pixels = 1024*576, msaa = Viewport.MSAA_DISABLED, fxaa = false, max_fps = 60 },
	Quality.MEDIUM: { map_size = 512, mesh_quality = 1, updates = 30.0, alternate = true, particles = 8192, volumetric_fog = false, max_pixels = 1600*900, msaa = Viewport.MSAA_DISABLED, fxaa = true, max_fps = 30 },
	Quality.HIGH: { map_size = 1024, mesh_quality = 2, updates = 30.0, alternate = true, particles = 16384, volumetric_fog = false, max_pixels = 1920*1080, msaa = Viewport.MSAA_DISABLED, fxaa = true, max_fps = 30 },
	Quality.ULTRA: { map_size = 1024, mesh_quality = 2, updates = 50.0, alternate = false, particles = 32768, volumetric_fog = true, max_pixels = 0, msaa = Viewport.MSAA_2X, fxaa = false, max_fps = 0 },
}

var current_quality := Quality.HIGH
var settings_panel : SettingsPanel
var auto_quality : AutoQuality
var _settings : Dictionary

func _ready() -> void:
	if Engine.is_editor_hint(): return
	# Apple's upscaler keeps the image sharper at lower 3D resolutions.
	if RenderingServer.get_rendering_device().has_feature(RenderingDevice.SUPPORTS_METALFX_SPATIAL):
		get_viewport().scaling_3d_mode = Viewport.SCALING_3D_MODE_METALFX_SPATIAL
	var auto_settings := AutoQuality.load_settings()
	if auto_settings.is_empty(): apply_quality(Quality.HIGH)
	else: apply_settings(auto_settings)
	auto_quality = AutoQuality.new(self)
	add_child(auto_quality)
	settings_panel = SettingsPanel.new(self)
	add_child(settings_panel)
	get_viewport().size_changed.connect(_update_render_scale)
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)

func apply_quality(quality : Quality) -> void:
	apply_settings(QUALITY_SETTINGS[quality], quality)

func apply_settings(settings : Dictionary, quality := Quality.AUTO) -> void:
	if water.map_size != settings.map_size: water.map_size = settings.map_size # Rebuilds the wave pipelines!
	water.mesh_quality = settings.mesh_quality
	water.updates_per_second = settings.updates
	water.alternate_cascades = settings.alternate

	var spray : GPUParticles3D = $Water/WaterSprayEmitter
	spray.amount = settings.particles
	spray.process_material.set_shader_parameter(&'num_particles', settings.particles)
	$Environment.environment.volumetric_fog_enabled = settings.volumetric_fog

	current_quality = quality
	_settings = settings
	_update_render_scale()
	get_viewport().msaa_3d = settings.msaa
	get_viewport().screen_space_aa = Viewport.SCREEN_SPACE_AA_FXAA if settings.fxaa else Viewport.SCREEN_SPACE_AA_DISABLED
	Engine.max_fps = settings.max_fps
	if settings_panel: settings_panel.sync_quality()

## The 3D resolution only changes along with the window's size or quality, as doing so causes a hitch.
func _update_render_scale() -> void:
	var window_size := get_window().size
	var scale := 1.0
	if _settings.max_pixels > 0:
		scale = clampf(sqrt(float(_settings.max_pixels) / maxi(1, window_size.x * window_size.y)), 0.25, 1.0)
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
