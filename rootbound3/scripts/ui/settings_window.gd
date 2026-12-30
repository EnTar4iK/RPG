extends PanelContainer
## Окно настроек: звук, полноэкранный режим и масштаб камеры.

signal closed
signal zoom_changed(zoom: float)

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const CONFIG_PATH = "user://settings.cfg"
const ZOOM_OPTIONS = [2.0, 3.0, 4.0]

var client = null

var _vol_slider: HSlider
var _vol_value: Label
var _mute_check: CheckBox
var _full_check: CheckBox
var _zoom_opt: OptionButton
var _loading: bool = false


func _ready() -> void:
	custom_minimum_size = Vector2(360, 0)
	var col = VBoxContainer.new()
	col.add_theme_constant_override("separation", 10)
	add_child(col)

	col.add_child(UiTheme.label("Настройки", 22, Color(1.0, 0.85, 0.5)))

	var vol_row = HBoxContainer.new()
	vol_row.add_theme_constant_override("separation", 8)
	col.add_child(vol_row)
	vol_row.add_child(UiTheme.label("Громкость:", 14))
	_vol_slider = HSlider.new()
	_vol_slider.min_value = 0.0
	_vol_slider.max_value = 100.0
	_vol_slider.step = 1.0
	_vol_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vol_slider.focus_mode = Control.FOCUS_NONE
	_vol_slider.value_changed.connect(_on_volume_changed)
	vol_row.add_child(_vol_slider)
	_vol_value = UiTheme.label("100%", 14)
	_vol_value.custom_minimum_size = Vector2(46, 0)
	_vol_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	vol_row.add_child(_vol_value)

	_mute_check = CheckBox.new()
	_mute_check.text = "Выключить звук (Mute)"
	_mute_check.focus_mode = Control.FOCUS_NONE
	_mute_check.toggled.connect(_on_mute_toggled)
	col.add_child(_mute_check)

	_full_check = CheckBox.new()
	_full_check.text = "Полноэкранный режим"
	_full_check.focus_mode = Control.FOCUS_NONE
	_full_check.toggled.connect(_on_fullscreen_toggled)
	col.add_child(_full_check)

	var zoom_row = HBoxContainer.new()
	zoom_row.add_theme_constant_override("separation", 8)
	col.add_child(zoom_row)
	zoom_row.add_child(UiTheme.label("Масштаб камеры:", 14))
	_zoom_opt = OptionButton.new()
	_zoom_opt.focus_mode = Control.FOCUS_NONE
	_zoom_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	for z in ZOOM_OPTIONS:
		_zoom_opt.add_item("%dx" % int(z))
	_zoom_opt.item_selected.connect(_on_zoom_selected)
	zoom_row.add_child(_zoom_opt)

	col.add_child(UiTheme.button("Закрыть", _on_close))
	sync_from_config()


func sync_from_config() -> void:
	_loading = true
	var data = read_settings()
	var vol_pct = clampf(float(data["volume"]) * 100.0, 0.0, 100.0)
	_vol_slider.value = vol_pct
	_vol_value.text = "%d%%" % int(round(vol_pct))
	_mute_check.button_pressed = bool(data["mute"])
	_full_check.button_pressed = bool(data["fullscreen"])
	var zoom = float(data["zoom"])
	var idx = 1
	for i in ZOOM_OPTIONS.size():
		if absf(ZOOM_OPTIONS[i] - zoom) < 0.1:
			idx = i
			break
	_zoom_opt.select(idx)
	_loading = false


static func read_settings() -> Dictionary:
	var cfg = ConfigFile.new()
	var result = {"volume": 1.0, "mute": false, "fullscreen": false, "zoom": 3.0}
	if cfg.load(CONFIG_PATH) != OK:
		return result
	result["volume"] = clampf(float(cfg.get_value("audio", "volume", 1.0)), 0.0, 1.0)
	result["mute"] = bool(cfg.get_value("audio", "mute", false))
	result["fullscreen"] = bool(cfg.get_value("video", "fullscreen", false))
	var z = float(cfg.get_value("video", "zoom", 3.0))
	if not (z in ZOOM_OPTIONS):
		z = 3.0
	result["zoom"] = z
	return result


static func apply_settings(data: Dictionary, client_ref = null) -> void:
	var vol = clampf(float(data.get("volume", 1.0)), 0.0, 1.0)
	var db = -80.0 if vol <= 0.001 else linear_to_db(vol)
	AudioServer.set_bus_volume_db(0, db)
	AudioServer.set_bus_mute(0, bool(data.get("mute", false)))
	var want_full = bool(data.get("fullscreen", false))
	var cur_mode = DisplayServer.window_get_mode()
	var is_full = cur_mode == DisplayServer.WINDOW_MODE_FULLSCREEN or cur_mode == DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN
	if want_full != is_full:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN if want_full else DisplayServer.WINDOW_MODE_WINDOWED)
	var zoom = float(data.get("zoom", 3.0))
	if client_ref != null and client_ref.camera != null:
		client_ref.camera.zoom = Vector2(zoom, zoom)


static func load_and_apply(client_ref = null) -> Dictionary:
	var data = read_settings()
	apply_settings(data, client_ref)
	return data


func _save_and_apply() -> void:
	if _loading:
		return
	var zoom = ZOOM_OPTIONS[clampi(_zoom_opt.selected, 0, ZOOM_OPTIONS.size() - 1)]
	var data = {
		"volume": clampf(_vol_slider.value / 100.0, 0.0, 1.0),
		"mute": _mute_check.button_pressed,
		"fullscreen": _full_check.button_pressed,
		"zoom": zoom,
	}
	var cfg = ConfigFile.new()
	cfg.set_value("audio", "volume", data["volume"])
	cfg.set_value("audio", "mute", data["mute"])
	cfg.set_value("video", "fullscreen", data["fullscreen"])
	cfg.set_value("video", "zoom", data["zoom"])
	cfg.save(CONFIG_PATH)
	apply_settings(data, client)
	zoom_changed.emit(zoom)


func _on_volume_changed(val: float) -> void:
	_vol_value.text = "%d%%" % int(round(val))
	_save_and_apply()


func _on_mute_toggled(_pressed: bool) -> void:
	_save_and_apply()


func _on_fullscreen_toggled(_pressed: bool) -> void:
	_save_and_apply()


func _on_zoom_selected(_index: int) -> void:
	_save_and_apply()


func _on_close() -> void:
	visible = false
	closed.emit()
