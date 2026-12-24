class_name SettingsPanel extends CanvasLayer
## In-game settings, built from regular Godot controls so that it also works when the game runs
## embedded in the editor (where ImGui doesn't get the right mouse position).

const WIDTH := 330.0
## Ambiances: [vent, hauteur des vagues, écume] de la couche principale.
const WEATHER := { 'Calme': [4.0, 0.5, 1.0], 'Normal': [10.0, 1.0, 8.0], 'Tempête': [20.0, 1.5, 10.0] }
## [nom, propriété, min, max, pas, aide]
const CASCADE_SETTINGS := [
	['Vent (m/s)', &'wind_speed', 0.5, 40.0, 0.5, 'Plus de vent : vagues plus raides et chaotiques.'],
	['Direction du vent (°)', &'wind_direction', -180.0, 180.0, 1.0, ''],
	['Hauteur des vagues', &'displacement_scale', 0.0, 2.0, 0.05, ''],
	['Relief de surface', &'normal_scale', 0.0, 2.0, 0.05, 'Intensité des petits reliefs dans les reflets.'],
	['Écume', &'foam_amount', 0.0, 10.0, 0.1, ''],
	['Seuil d\'écume', &'whitecap', 0.0, 2.0, 0.05, 'Plus haut : l\'écume apparaît plus facilement.'],
	['Distance de la côte (km)', &'fetch_length', 1.0, 1000.0, 1.0, 'Plus loin : vagues plus raides, moins hachées.'],
	['Houle', &'swell', 0.0, 2.0, 0.05, 'Vagues plus allongées et parallèles.'],
	['Dispersion', &'spread', 0.0, 1.0, 0.05, 'Effet du vent et de la houle sur la direction.'],
	['Détail', &'detail', 0.0, 1.0, 0.05, 'Quantité de petites vagues.'],
	['Taille du motif (m)', &'tile_length', 8.0, 200.0, 1.0, 'Distance après laquelle le motif se répète.'],
]

var main : Node3D
var _panel : PanelContainer
var _info : Label
var _quality_buttons : Array[Button] = []
var _auto_button : Button
var _auto_report : Label
var _cascade_rows : VBoxContainer
var _cascade := 0
var _info_timer := 0.0
var _map_size : OptionButton
var _mesh_quality : OptionButton
var _updates : HSlider

func _init(main_ : Node3D) -> void:
	main = main_
	layer = 200

func _ready() -> void:
	_panel = PanelContainer.new()
	_panel.position = Vector2(12, 12)
	_panel.custom_minimum_size = Vector2(WIDTH, 0)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.05, 0.07, 0.1, 0.85)
	style.set_corner_radius_all(8)
	style.set_content_margin_all(12)
	_panel.add_theme_stylebox_override(&'panel', style)
	add_child(_panel)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size.y = 600.0
	_panel.add_child(scroll)
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override(&'separation', 6)
	scroll.add_child(box)

	_info = _add_label(box, '')
	_add_label(box, 'Tab : afficher / masquer ce panneau').modulate.a = 0.6

	_add_title(box, 'Qualité')
	var row := _add_row(box)
	for quality in main.QUALITY_NAMES.size():
		_quality_buttons.push_back(_add_button(row, main.QUALITY_NAMES[quality], func(): main.apply_quality(quality)))

	_auto_button = _add_button(box, 'Trouver le meilleur réglage pour 30 FPS', func(): main.auto_quality.run())
	_auto_report = _add_label(box, '')
	_auto_report.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_auto_report.visible = false

	_add_title(box, 'Ambiance')
	row = _add_row(box)
	for weather in WEATHER:
		_add_button(row, weather, _apply_weather.bind(weather))

	_add_title(box, 'Vagues')
	row = _add_row(box)
	var group := ButtonGroup.new()
	for i in main.water.parameters.size():
		var button := _add_button(row, 'Couche %d' % (i + 1), _show_cascade.bind(i))
		button.toggle_mode = true
		button.button_group = group
		button.button_pressed = i == 0
	_cascade_rows = VBoxContainer.new()
	box.add_child(_cascade_rows)
	_show_cascade(0)

	_add_title(box, 'Apparence')
	_add_color(box, 'Couleur de l\'eau', main.water.water_color, func(c : Color): main.water.water_color = c)
	_add_color(box, 'Couleur de l\'écume', main.water.foam_color, func(c : Color): main.water.foam_color = c)
	var spray := CheckButton.new()
	spray.text = 'Embruns'
	spray.button_pressed = true
	spray.focus_mode = Control.FOCUS_NONE
	spray.toggled.connect(func(on : bool): main.water.get_node(^'WaterSprayEmitter').visible = on)
	box.add_child(spray)
	_add_slider(box, 'Champ de vision (°)', main.camera.fov, 20.0, 120.0, 1.0, func(v : float): main.camera.fov = v)

	_add_title(box, 'Avancé')
	_map_size = _add_options(box, 'Finesse des vagues', ['128', '256', '512', '1024'], func(i : int): main.water.map_size = 128 << i)
	_mesh_quality = _add_options(box, 'Finesse du maillage', main.QUALITY_NAMES.slice(0, 3), func(i : int): main.water.mesh_quality = i)
	_updates = _add_slider(box, 'Calculs par seconde (0 : max)', main.water.updates_per_second, 0.0, 60.0, 1.0, func(v : float): main.water.updates_per_second = v)
	sync_quality()

func _process(delta : float) -> void:
	_auto_button.disabled = main.auto_quality.running
	_auto_report.text = main.auto_quality.report
	_auto_report.visible = not _auto_report.text.is_empty()
	_info_timer -= delta
	if _info_timer > 0.0 or not visible: return
	_info_timer = 0.5
	var viewport := get_viewport()
	var rid := viewport.get_viewport_rid()
	var render_size := Vector2(get_window().size) * viewport.scaling_3d_scale
	_info.text = '%d FPS\nImage 3D : %dx%d (%d %%)\nCarte graphique : %.1f ms   Processeur : %.1f ms\nTriangles : %d k' % [
		Engine.get_frames_per_second(), render_size.x, render_size.y, roundi(viewport.scaling_3d_scale * 100.0),
		RenderingServer.viewport_get_measured_render_time_gpu(rid), RenderingServer.viewport_get_measured_render_time_cpu(rid),
		RenderingServer.viewport_get_render_info(rid, RenderingServer.VIEWPORT_RENDER_INFO_TYPE_VISIBLE, RenderingServer.VIEWPORT_RENDER_INFO_PRIMITIVES_IN_FRAME) / 1000]

func _unhandled_key_input(event : InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.physical_keycode == KEY_TAB:
		visible = not visible

func is_mouse_over() -> bool:
	return visible and _panel.get_global_rect().has_point(_panel.get_global_mouse_position())

## Updates the controls which depend on the current quality preset.
func sync_quality() -> void:
	if not _map_size: return
	for i in _quality_buttons.size():
		_quality_buttons[i].modulate = Color(0.5, 0.85, 1.0) if i == main.current_quality else Color.WHITE
	_map_size.select(roundi(log(main.water.map_size / 128.0) / log(2.0)))
	_mesh_quality.select(main.water.mesh_quality)
	_updates.value = main.water.updates_per_second

func _apply_weather(weather : String) -> void:
	var params : WaveCascadeParameters = main.water.parameters[0]
	params.wind_speed = WEATHER[weather][0]
	params.displacement_scale = WEATHER[weather][1]
	params.foam_amount = WEATHER[weather][2]
	_show_cascade(_cascade)

func _show_cascade(index : int) -> void:
	_cascade = index
	for child in _cascade_rows.get_children():
		child.queue_free()
	var params : WaveCascadeParameters = main.water.parameters[index]
	for setting in CASCADE_SETTINGS:
		var property : StringName = setting[1]
		var is_vector : bool = params.get(property) is Vector2
		var value : float = params.get(property).x if is_vector else params.get(property)
		var slider := _add_slider(_cascade_rows, setting[0], value, setting[2], setting[3], setting[4],
			func(v : float): params.set(property, Vector2(v, v) if is_vector else v))
		slider.tooltip_text = setting[5]

# --- CONTROL HELPERS ---
func _add_label(parent : Control, text : String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override(&'font_size', 13)
	parent.add_child(label)
	return label

func _add_title(parent : Control, text : String) -> void:
	parent.add_child(HSeparator.new())
	var label := _add_label(parent, text)
	label.add_theme_font_size_override(&'font_size', 16)
	label.modulate = Color(0.5, 0.85, 1.0)

func _add_row(parent : Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	parent.add_child(row)
	return row

func _add_button(parent : Control, text : String, on_pressed : Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE # Keeps the keyboard for the camera.
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.pressed.connect(on_pressed)
	parent.add_child(button)
	return button

func _add_slider(parent : Control, text : String, value : float, from : float, to : float, step : float, on_changed : Callable) -> HSlider:
	var row := _add_row(parent)
	_add_label(row, text).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var value_label := _add_label(row, '')
	var slider := HSlider.new()
	slider.min_value = from
	slider.max_value = to
	slider.step = step
	slider.value = value
	slider.custom_minimum_size.y = 20.0
	slider.focus_mode = Control.FOCUS_NONE
	slider.scrollable = false # The mouse wheel should scroll the panel instead.
	value_label.text = str(snappedf(value, step))
	slider.value_changed.connect(func(v : float):
		value_label.text = str(snappedf(v, step))
		on_changed.call(v))
	parent.add_child(slider)
	return slider

func _add_options(parent : Control, text : String, options : Array, on_selected : Callable) -> OptionButton:
	var row := _add_row(parent)
	_add_label(row, text).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var button := OptionButton.new()
	button.focus_mode = Control.FOCUS_NONE
	for option in options: button.add_item(option)
	button.item_selected.connect(on_selected)
	row.add_child(button)
	return button

func _add_color(parent : Control, text : String, color : Color, on_changed : Callable) -> void:
	var row := _add_row(parent)
	_add_label(row, text).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var button := ColorPickerButton.new()
	button.color = color
	button.edit_alpha = false
	button.custom_minimum_size = Vector2(80, 28)
	button.focus_mode = Control.FOCUS_NONE
	button.color_changed.connect(on_changed)
	row.add_child(button)
