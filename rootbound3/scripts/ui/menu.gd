extends Control
## Главное меню: анимированный подземный фон, персонаж, миры, подключение, настройки и выход.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const SaveSystem = preload("res://scripts/systems/save_system.gd")
const SettingsWindow = preload("res://scripts/ui/settings_window.gd")
const PROFILE = "user://profile.cfg"

signal host_requested(info)
signal join_requested(info)

var _bg: Control
var _emblem: Control
var _nick: LineEdit
var _hero: OptionButton
var _world: LineEdit
var _seed: LineEdit
var _port: LineEdit
var _ip: LineEdit
var _join_port: LineEdit
var _saves: ItemList
var _servers: ItemList
var _join_btn: Button
var _cancel_btn: Button
var _settings_window: PanelContainer
var _status: Label
var _refresh_left: float = 0.0
var _server_keys: Array = []
var _server_rows: Array = []
var _connecting: bool = false
var _time: float = 0.0
var _motes: Array = []


func _ready() -> void:
	SettingsWindow.load_and_apply(null)
	theme = UiTheme.make()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_init_motes()

	_bg = Control.new()
	_bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_bg)
	_bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_bg.draw.connect(_draw_cavern_bg)

	var center = CenterContainer.new()
	add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var column = VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	center.add_child(column)

	_emblem = Control.new()
	_emblem.custom_minimum_size = Vector2(820, 72)
	_emblem.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_emblem.draw.connect(_draw_emblem)
	column.add_child(_emblem)

	# --- Персонаж и быстрые действия ---
	var char_panel = PanelContainer.new()
	column.add_child(char_panel)
	var who = HBoxContainer.new()
	who.add_theme_constant_override("separation", 10)
	char_panel.add_child(who)
	who.add_child(UiTheme.label("Персонаж — Ник:", 14, Color("#d9a455")))
	_nick = _edit("Игрок", 170)
	who.add_child(_nick)
	who.add_child(UiTheme.label("Класс:", 14, Color("#d9a455")))
	_hero = OptionButton.new()
	_hero.focus_mode = Control.FOCUS_NONE
	_hero.add_item("Разведчик (быстрый)")
	_hero.add_item("Страж (крепкий)")
	who.add_child(_hero)
	var spacer = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	who.add_child(spacer)
	who.add_child(UiTheme.button("Настройки", _open_settings))
	var quit_btn = UiTheme.button("Выход", _quit_game)
	quit_btn.add_theme_color_override("font_color", Color("#f08080"))
	who.add_child(quit_btn)

	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 16)
	column.add_child(row)

	var host_box = _panel(row, "Играть / Создать мир")
	host_box.add_child(UiTheme.label("Название (есть сохранение — загрузится)", 13))
	_world = _edit("Мир 1", 390)
	host_box.add_child(_world)
	_saves = ItemList.new()
	_saves.custom_minimum_size = Vector2(390, 96)
	_saves.focus_mode = Control.FOCUS_NONE
	_saves.item_selected.connect(_pick_save)
	host_box.add_child(_saves)
	host_box.add_child(UiTheme.label("Seed (пусто — случайный)", 13))
	_seed = _edit("", 390)
	host_box.add_child(_seed)
	var port_row = HBoxContainer.new()
	host_box.add_child(port_row)
	port_row.add_child(UiTheme.label("Порт:"))
	_port = _edit(str(Net.PORT), 100)
	port_row.add_child(_port)
	host_box.add_child(UiTheme.button("Играть одному", _host.bind(false)))
	host_box.add_child(UiTheme.button("Создать сервер (LAN / интернет)", _host.bind(true)))

	var join_box = _panel(row, "Подключиться к игре")
	join_box.add_child(UiTheme.label("Найдены в локальной сети:", 13))
	_servers = ItemList.new()
	_servers.custom_minimum_size = Vector2(390, 156)
	_servers.focus_mode = Control.FOCUS_NONE
	_servers.item_selected.connect(_pick_server)
	_servers.item_activated.connect(_activate_server)
	join_box.add_child(_servers)
	join_box.add_child(UiTheme.label("IP-адрес хоста", 13))
	_ip = _edit("127.0.0.1", 390)
	join_box.add_child(_ip)
	var join_row = HBoxContainer.new()
	join_box.add_child(join_row)
	join_row.add_child(UiTheme.label("Порт:"))
	_join_port = _edit(str(Net.PORT), 100)
	join_row.add_child(_join_port)
	var action_row = HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 8)
	join_box.add_child(action_row)
	_join_btn = UiTheme.button("Подключиться", _join)
	_join_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_row.add_child(_join_btn)
	_cancel_btn = UiTheme.button("Отмена", _cancel_connect)
	_cancel_btn.visible = false
	action_row.add_child(_cancel_btn)

	_status = UiTheme.label("", 14, Color(1.0, 0.72, 0.45))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(_status)

	var settings_center = CenterContainer.new()
	settings_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(settings_center)
	settings_center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_settings_window = SettingsWindow.new()
	_settings_window.visible = false
	settings_center.add_child(_settings_window)

	_load_profile()
	for world_name in SaveSystem.list_worlds():
		_saves.add_item(world_name)
	Net.start_listen()


func _init_motes() -> void:
	_motes.clear()
	var rng = RandomNumberGenerator.new()
	rng.seed = 42077
	var colors = [
		Color("#6fd8ff"),
		Color("#58e6a8"),
		Color("#ffbe55"),
		Color("#c490ff"),
	]
	for i in 30:
		_motes.append({
			"nx": rng.randf(),
			"ny": rng.randf(),
			"vx": rng.randf_range(-0.008, 0.008),
			"vy": rng.randf_range(-0.018, -0.004),
			"size": rng.randf_range(1.5, 3.2),
			"phase": rng.randf() * TAU,
			"color": colors[i % colors.size()],
		})


func _draw_emblem() -> void:
	var s = _emblem.size
	var cx = s.x * 0.5
	var font = _emblem.get_theme_default_font()
	var pulse = 0.5 + 0.5 * sin(_time * 2.5)
	# Тёмная каменная плашка с медным обрамлением
	var frame = Rect2(cx - 260.0, 4.0, 520.0, 64.0)
	_emblem.draw_rect(frame, Color(0.06, 0.05, 0.1, 0.88))
	_emblem.draw_rect(frame, Color("#8b6b43"), false, 2.0)
	_emblem.draw_rect(frame.grow(-4.0), Color(0.85, 0.64, 0.33, 0.5), false, 1.0)
	# Боковые кристальные ромбы
	for side in [-1.0, 1.0]:
		var dx = cx + side * 224.0
		var dy = 36.0
		var dpts = PackedVector2Array([Vector2(dx, dy - 11), Vector2(dx + 8, dy), Vector2(dx, dy + 11), Vector2(dx - 8, dy)])
		_emblem.draw_circle(Vector2(dx, dy), 14.0, Color(0.4, 0.85, 1.0, 0.12 + 0.1 * pulse))
		_emblem.draw_colored_polygon(dpts, Color("#5ce1ff"))
		dpts.append(dpts[0])
		_emblem.draw_polyline(dpts, Color("#fff2c0"), 1.5)
	_emblem.draw_string_outline(font, Vector2(0, 41), "ROOTBOUND", HORIZONTAL_ALIGNMENT_CENTER, s.x, 34, 6, Color.BLACK)
	_emblem.draw_string(font, Vector2(0, 41), "ROOTBOUND", HORIZONTAL_ALIGNMENT_CENTER, s.x, 34, Color("#f5c85c"))
	_emblem.draw_string_outline(font, Vector2(0, 60), "ЗАБЫТЫЕ КОРНИ  •  ПОДЗЕМНАЯ RPG", HORIZONTAL_ALIGNMENT_CENTER, s.x, 12, 3, Color.BLACK)
	_emblem.draw_string(font, Vector2(0, 60), "ЗАБЫТЫЕ КОРНИ  •  ПОДЗЕМНАЯ RPG", HORIZONTAL_ALIGNMENT_CENTER, s.x, 12, Color("#98d8e8"))


func _draw_cavern_bg() -> void:
	var s = _bg.size
	var w = s.x
	var h = s.y
	# Глубокий слоистый фон пещеры
	_bg.draw_rect(Rect2(0, 0, w, h), Color("#090810"))
	_bg.draw_rect(Rect2(0, h * 0.25, w, h * 0.5), Color("#100d1a"))
	_bg.draw_rect(Rect2(0, h * 0.68, w, h * 0.32), Color("#151120"))

	# Мерцающий свет факелов по краям пещеры
	var flick_l = 0.85 + 0.15 * sin(_time * 7.3) + 0.08 * sin(_time * 17.1)
	var flick_r = 0.85 + 0.15 * sin(_time * 6.7 + 1.4) + 0.08 * sin(_time * 15.3)
	var torch_l = Vector2(w * 0.07, h * 0.42)
	var torch_r = Vector2(w * 0.93, h * 0.42)
	for pair in [[torch_l, flick_l], [torch_r, flick_r]]:
		var tp: Vector2 = pair[0]
		var fl: float = pair[1]
		_bg.draw_circle(tp, 160.0 * fl, Color(1.0, 0.55, 0.18, 0.09))
		_bg.draw_circle(tp, 82.0 * fl, Color(1.0, 0.68, 0.24, 0.14))
		_bg.draw_rect(Rect2(tp.x - 3, tp.y + 4, 6, 22), Color("#6e4827"))
		_bg.draw_circle(tp, 8.0 * fl, Color("#ff9a2e"))
		_bg.draw_circle(tp - Vector2(0, 1), 4.0 * fl, Color("#fff2a0"))

	# Силуэты сталактитов сверху
	var top_poly = PackedVector2Array([
		Vector2(0, 0), Vector2(w, 0), Vector2(w, h * 0.12),
		Vector2(w * 0.92, h * 0.2), Vector2(w * 0.84, h * 0.07),
		Vector2(w * 0.75, h * 0.15), Vector2(w * 0.64, h * 0.05),
		Vector2(w * 0.52, h * 0.11), Vector2(w * 0.41, h * 0.04),
		Vector2(w * 0.28, h * 0.14), Vector2(w * 0.17, h * 0.07),
		Vector2(w * 0.08, h * 0.22), Vector2(0, h * 0.14),
	])
	_bg.draw_colored_polygon(top_poly, Color("#07060c"))

	# Силуэт каменного дна снизу
	var bot_poly = PackedVector2Array([
		Vector2(0, h), Vector2(0, h * 0.84),
		Vector2(w * 0.12, h * 0.78), Vector2(w * 0.24, h * 0.88),
		Vector2(w * 0.38, h * 0.83), Vector2(w * 0.52, h * 0.9),
		Vector2(w * 0.67, h * 0.84), Vector2(w * 0.82, h * 0.89),
		Vector2(w * 0.92, h * 0.77), Vector2(w, h * 0.84), Vector2(w, h),
	])
	_bg.draw_colored_polygon(bot_poly, Color("#0a0812"))

	# Мерцающие кластеры кристаллов
	var shimmer = 0.5 + 0.5 * sin(_time * 2.9)
	_draw_crystal_cluster(Vector2(w * 0.09, h * 0.82), 1.0, Color("#5ce1ff"), shimmer)
	_draw_crystal_cluster(Vector2(w * 0.91, h * 0.81), 1.1, Color("#9a72ff"), 1.0 - shimmer)

	# Светящиеся грибы
	var mpulse = 0.5 + 0.5 * sin(_time * 2.1 + 0.8)
	_draw_glow_mushroom(Vector2(w * 0.17, h * 0.86), 1.0, Color("#4ef0c8"), mpulse)
	_draw_glow_mushroom(Vector2(w * 0.84, h * 0.88), 0.85, Color("#5ce08a"), 1.0 - mpulse)
	_draw_glow_mushroom(Vector2(w * 0.21, h * 0.89), 0.65, Color("#4ef0c8"), mpulse)

	# Пылинки и светлячки
	for m in _motes:
		var glow = 0.35 + 0.65 * (0.5 + 0.5 * sin(_time * 3.0 + float(m["phase"])))
		var pt = Vector2(float(m["nx"]) * w, float(m["ny"]) * h)
		var col: Color = m["color"]
		var sz = float(m["size"])
		_bg.draw_circle(pt, sz * 2.2, Color(col, 0.14 * glow))
		_bg.draw_rect(Rect2(pt - Vector2(sz * 0.5, sz * 0.5), Vector2(sz, sz)), Color(col, 0.78 * glow))


func _draw_crystal_cluster(base: Vector2, sc: float, col: Color, shimmer: float) -> void:
	_bg.draw_circle(base - Vector2(0, 18 * sc), 44.0 * sc, Color(col, 0.09 + 0.06 * shimmer))
	for spec in [[-14.0, 26.0, 7.0], [0.0, 38.0, 9.0], [13.0, 22.0, 6.0]]:
		var ox = float(spec[0]) * sc
		var hh = float(spec[1]) * sc
		var ww = float(spec[2]) * sc
		var poly = PackedVector2Array([
			base + Vector2(ox - ww, 4),
			base + Vector2(ox - ww * 0.4, -hh * 0.75),
			base + Vector2(ox, -hh),
			base + Vector2(ox + ww * 0.5, -hh * 0.7),
			base + Vector2(ox + ww, 4),
		])
		_bg.draw_colored_polygon(poly, col.darkened(0.25 - 0.18 * shimmer))
		_bg.draw_line(base + Vector2(ox, -hh), base + Vector2(ox - ww * 0.25, -hh * 0.2), col.lightened(0.45), 1.5)


func _draw_glow_mushroom(base: Vector2, sc: float, col: Color, pulse: float) -> void:
	_bg.draw_circle(base - Vector2(0, 12 * sc), 28.0 * sc, Color(col, 0.1 + 0.08 * pulse))
	_bg.draw_rect(Rect2(base.x - 2.5 * sc, base.y - 12.0 * sc, 5.0 * sc, 14.0 * sc), Color("#cfdcd8"))
	var cap = PackedVector2Array([
		base + Vector2(-12 * sc, -10 * sc),
		base + Vector2(-8 * sc, -20 * sc),
		base + Vector2(0, -23 * sc),
		base + Vector2(8 * sc, -20 * sc),
		base + Vector2(12 * sc, -10 * sc),
	])
	_bg.draw_colored_polygon(cap, col.darkened(0.15 - 0.15 * pulse))


func set_status(text: String) -> void:
	_status.text = text
	if _connecting and not text.begins_with("Подключение к"):
		_set_connecting(false)


func _set_connecting(state: bool) -> void:
	_connecting = state
	if _cancel_btn != null:
		_cancel_btn.visible = state
	if _join_btn != null:
		_join_btn.disabled = state


func _open_settings() -> void:
	_settings_window.sync_from_config()
	_settings_window.visible = true


func _quit_game() -> void:
	Net.leave()
	get_tree().quit()


func _cancel_connect() -> void:
	Net.leave()
	_set_connecting(false)
	set_status("Подключение отменено.")


func _edit(value: String, width: int) -> LineEdit:
	var node = LineEdit.new()
	node.text = value
	node.custom_minimum_size = Vector2(width, 0)
	return node


func _panel(parent: Control, title: String) -> VBoxContainer:
	var panel = PanelContainer.new()
	parent.add_child(panel)
	var content = VBoxContainer.new()
	content.add_theme_constant_override("separation", 6)
	panel.add_child(content)
	content.add_child(UiTheme.label(title, 19, Color("#f5c85c")))
	return content


func _hero_key() -> String:
	return "scout" if _hero.selected == 0 else "guard"


func _pick_save(i: int) -> void:
	_world.text = _saves.get_item_text(i)


func _host(networked: bool) -> void:
	var world_name = _world.text.strip_edges()
	if world_name == "":
		set_status("Введите название мира.")
		return
	var port = _port.text.to_int()
	if networked and (port < 1024 or port > 65535):
		set_status("Порт должен быть от 1024 до 65535.")
		return
	var seed_text = _seed.text.strip_edges()
	var value = randi()
	if seed_text.is_valid_int():
		value = seed_text.to_int()
	elif seed_text != "":
		value = seed_text.hash()
	_save_profile()
	host_requested.emit({"world": world_name, "seed": value, "port": port, "networked": networked, "nick": _nick.text, "hero": _hero_key()})


func _join() -> void:
	var ip = _ip.text.strip_edges()
	var port_text = _join_port.text.strip_edges()
	var port = port_text.to_int() if port_text.is_valid_int() else -1
	if ip == "" or port < 1 or port > 65535:
		set_status("Введите корректный IP-адрес и порт (1–65535).")
		return
	_save_profile()
	_set_connecting(true)
	join_requested.emit({"ip": ip, "port": port, "nick": _nick.text, "hero": _hero_key()})


func _pick_server(i: int) -> void:
	if i >= _server_keys.size() or not Net.found.has(_server_keys[i]):
		return
	var info = Net.found[_server_keys[i]]
	_ip.text = info["ip"]
	_join_port.text = str(int(info.get("port", Net.PORT)))


func _activate_server(i: int) -> void:
	_pick_server(i)
	_join()


func _process(delta: float) -> void:
	_time += delta
	for m in _motes:
		m["nx"] = wrapf(float(m["nx"]) + float(m["vx"]) * delta, 0.0, 1.0)
		m["ny"] = wrapf(float(m["ny"]) + float(m["vy"]) * delta, 0.0, 1.0)
	_bg.queue_redraw()
	_emblem.queue_redraw()

	_refresh_left -= delta
	if _refresh_left > 0.0:
		return
	_refresh_left = 0.7
	# Порт поиска мог быть занят вторым окном игры на этом же ПК — пробуем снова.
	if not Net.is_listening():
		Net.start_listen()
	var keys = Net.found.keys()
	keys.sort()
	var rows: Array = []
	for key in keys:
		var info = Net.found[key]
		rows.append("%s — %s (игроков: %d)" % [str(info.get("name", "?")), key, int(info.get("players", 0))])
	if rows == _server_rows:
		return
	_server_keys = keys
	_server_rows = rows
	_servers.clear()
	for line in rows:
		_servers.add_item(line)


func _load_profile() -> void:
	var config = ConfigFile.new()
	if config.load(PROFILE) != OK:
		return
	_nick.text = config.get_value("player", "nick", "Игрок")
	_hero.select(config.get_value("player", "hero", 0))
	_ip.text = config.get_value("player", "ip", "127.0.0.1")
	_join_port.text = str(int(config.get_value("player", "port", Net.PORT)))


func _save_profile() -> void:
	var config = ConfigFile.new()
	config.set_value("player", "nick", _nick.text)
	config.set_value("player", "hero", _hero.selected)
	config.set_value("player", "ip", _ip.text)
	config.set_value("player", "port", _join_port.text.to_int())
	config.save(PROFILE)
