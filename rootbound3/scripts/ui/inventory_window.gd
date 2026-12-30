extends PanelContainer
## Окно инвентаря: снаряжение, характеристики, рюкзак, сундук и крафт с ×1/×5.

const Slot = preload("res://scripts/ui/slot.gd")
const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const Inventory = preload("res://scripts/systems/inventory.gd")
const Crafting = preload("res://scripts/systems/crafting.gd")
const Combat = preload("res://scripts/server/combat.gd")

const EQUIP_NAMES = ["Шлем", "Грудь", "Ноги", "Обувь", "Перчатки", "Щит", "Амулет", "Кольцо", "Кольцо"]
const STATION_TABS = [
	["__all__", "Все", Color("#d9a455")],
	["", "Руками", Color("#a8c8b0")],
	["workbench", "Верстак", Color("#e09852")],
	["furnace", "Плавильня", Color("#ff7242")],
	["anvil", "Наковальня", Color("#7cb8e8")],
	["cookpot", "Котёл", Color("#6ee07a")],
]

var client = null

var _inv_slots: Array = []
var _equip_slots: Array = []
var _chest_slots: Array = []
var _craft_buttons: Array = []
var _tab_buttons: Dictionary = {}
var _tab_colors: Dictionary = {}
var _qty_buttons: Dictionary = {}
var _chest_box: VBoxContainer
var _stats_label: Label
var _stations_label: Label
var _search: LineEdit
var _only_ready: CheckBox
var _selected = null
var _half: bool = false
var _station_filter: String = "__all__"
var _search_query: String = ""
var _craft_qty: int = 1
var _craft_dirty: bool = true
var _last_tile: Vector2i = Vector2i(-9999, -9999)
var _tmp_inv = null
var _tmp_equip = null


func _ready() -> void:
	_tmp_inv = Inventory.new(40)
	_tmp_equip = Inventory.new(9)
	var row = HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	add_child(row)

	var gear = VBoxContainer.new()
	gear.add_theme_constant_override("separation", 8)
	row.add_child(gear)
	gear.add_child(UiTheme.label("Снаряжение", 17, Color("#f5c85c")))
	var equip_grid = GridContainer.new()
	equip_grid.columns = 3
	gear.add_child(equip_grid)
	for i in EQUIP_NAMES.size():
		var slot = _make_slot("equip", i, _equip_slots)
		slot.placeholder = EQUIP_NAMES[i]
		equip_grid.add_child(slot)

	var stats_panel = PanelContainer.new()
	stats_panel.custom_minimum_size = Vector2(150, 0)
	gear.add_child(stats_panel)
	var stats_box = VBoxContainer.new()
	stats_box.add_theme_constant_override("separation", 3)
	stats_panel.add_child(stats_box)
	stats_box.add_child(UiTheme.label("Характеристики", 14, Color("#d9a455")))
	_stats_label = UiTheme.label("", 12, Color(0.92, 0.9, 0.96))
	stats_box.add_child(_stats_label)

	var middle = VBoxContainer.new()
	row.add_child(middle)
	middle.add_child(UiTheme.label("Инвентарь (верхний ряд — быстрая панель)", 17, Color("#f5c85c")))
	var grid = GridContainer.new()
	grid.columns = 10
	middle.add_child(grid)
	for i in 40:
		var slot = _make_slot("inv", i, _inv_slots)
		if i < 10:
			slot.key_label = "0" if i == 9 else str(i + 1)
		grid.add_child(slot)
	var tools = HBoxContainer.new()
	middle.add_child(tools)
	tools.add_child(UiTheme.button("Сортировать", client.request.bind("sort", {"which": "inv"})))
	tools.add_child(UiTheme.button("Выбросить выбранное", _drop_selected))
	middle.add_child(UiTheme.label("ЛКМ — взять / положить, ПКМ — половина,\nShift+ЛКМ — быстрый перенос", 12))

	_chest_box = VBoxContainer.new()
	middle.add_child(_chest_box)
	_chest_box.add_child(UiTheme.label("Сундук", 17, Color("#f5c85c")))
	var chest_grid = GridContainer.new()
	chest_grid.columns = 10
	_chest_box.add_child(chest_grid)
	for i in 20:
		chest_grid.add_child(_make_slot("chest", i, _chest_slots))
	_chest_box.add_child(UiTheme.button("Сортировать сундук", client.request.bind("sort", {"which": "chest"})))

	var craft = VBoxContainer.new()
	craft.add_theme_constant_override("separation", 5)
	row.add_child(craft)
	var craft_head = HBoxContainer.new()
	craft_head.add_theme_constant_override("separation", 6)
	craft.add_child(craft_head)
	var craft_title = UiTheme.label("Крафт", 17, Color("#f5c85c"))
	craft_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	craft_head.add_child(craft_title)
	for q in [1, 5]:
		var qb = UiTheme.button("×%d" % q, _select_qty.bind(q))
		qb.add_theme_font_size_override("font_size", 12)
		qb.custom_minimum_size = Vector2(36, 24)
		craft_head.add_child(qb)
		_qty_buttons[q] = qb
	_update_qty_styles()

	_stations_label = UiTheme.label("Станции рядом: —", 12, Color("#6ef0a4"))
	_stations_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_stations_label.custom_minimum_size = Vector2(316, 0)
	craft.add_child(_stations_label)

	var tabs_grid = GridContainer.new()
	tabs_grid.columns = 3
	tabs_grid.add_theme_constant_override("h_separation", 4)
	tabs_grid.add_theme_constant_override("v_separation", 4)
	craft.add_child(tabs_grid)
	for tab in STATION_TABS:
		var tab_key: String = tab[0]
		var tab_btn = UiTheme.button(tab[1], _select_station_tab.bind(tab_key))
		tab_btn.add_theme_font_size_override("font_size", 12)
		tab_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tabs_grid.add_child(tab_btn)
		_tab_buttons[tab_key] = tab_btn
		_tab_colors[tab_key] = tab[2]
	_update_tab_styles()

	var filter_row = HBoxContainer.new()
	filter_row.add_theme_constant_override("separation", 6)
	craft.add_child(filter_row)
	_search = LineEdit.new()
	_search.placeholder_text = "Поиск рецепта..."
	_search.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_search.text_changed.connect(_on_search_changed)
	filter_row.add_child(_search)
	_only_ready = CheckBox.new()
	_only_ready.text = "доступные"
	_only_ready.focus_mode = Control.FOCUS_NONE
	_only_ready.toggled.connect(_on_filter)
	filter_row.add_child(_only_ready)

	var scroll = ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(316, 320)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	craft.add_child(scroll)
	var recipe_list = VBoxContainer.new()
	recipe_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(recipe_list)
	for i in Db.recipes.size():
		var recipe = Db.recipes[i]
		var lv = Crafting.recipe_level(recipe)
		var lv_tag = "  [Ур. %d]" % lv if lv > 1 else ""
		var text = "%s ×%d%s" % [Db.item_name(recipe["out"]), int(recipe["n"]), lv_tag]
		var button = UiTheme.button(text, _do_craft.bind(i))
		button.icon = Db.icon_texture(recipe["out"])
		button.expand_icon = true
		button.add_theme_constant_override("icon_max_width", 24)
		button.alignment = HORIZONTAL_ALIGNMENT_LEFT
		button.custom_minimum_size = Vector2(0, 36)
		recipe_list.add_child(button)
		_craft_buttons.append(button)


func _make_slot(cname: String, i: int, bucket: Array) -> Control:
	var slot = Slot.new()
	slot.client = client
	slot.container = cname
	slot.index = i
	slot.clicked.connect(on_slot)
	bucket.append(slot)
	return slot


func _select_qty(qty: int) -> void:
	_craft_qty = qty
	_update_qty_styles()


func _update_qty_styles() -> void:
	var active = UiTheme.box(Color("#36261d"), Color("#f5c85c"), 2)
	for q in _qty_buttons:
		var btn: Button = _qty_buttons[q]
		if q == _craft_qty:
			btn.add_theme_stylebox_override("normal", active)
		else:
			btn.remove_theme_stylebox_override("normal")


func _do_craft(recipe_idx: int) -> void:
	if client.world == null or recipe_idx < 0 or recipe_idx >= Db.recipes.size():
		return
	var recipe = Db.recipes[recipe_idx]
	if _craft_qty <= 1:
		client.request("craft", {"recipe": recipe_idx})
		return
	var sim = Inventory.new(40)
	sim.from_data(client.inv)
	var stations = Crafting.stations_near(client.world, client.pos)
	var times = 0
	for _k in _craft_qty:
		if not Crafting.craft(sim, recipe, stations):
			break
		times += 1
	for _k in maxi(1, times):
		client.request("craft", {"recipe": recipe_idx})


func _select_station_tab(tab_key: String) -> void:
	_station_filter = tab_key
	_update_tab_styles()
	_craft_dirty = true
	_refresh_craft()


func _update_tab_styles() -> void:
	for key in _tab_buttons:
		var btn: Button = _tab_buttons[key]
		var accent: Color = _tab_colors.get(key, Color("#d9a455"))
		if key == _station_filter:
			btn.add_theme_stylebox_override("normal", UiTheme.box(accent.darkened(0.72), accent, 2))
			btn.add_theme_color_override("font_color", accent.lightened(0.35))
		else:
			btn.remove_theme_stylebox_override("normal")
			btn.remove_theme_color_override("font_color")


func _on_search_changed(new_text: String) -> void:
	_search_query = new_text.strip_edges().to_lower()
	_craft_dirty = true
	_refresh_craft()


func on_slot(slot, button: int, shift: bool) -> void:
	var target = [slot.container, slot.index]
	if button == MOUSE_BUTTON_LEFT and shift:
		client.request("quick", {"src": target})
		_selected = null
	elif _selected == null:
		if slot.entry != null:
			_selected = target
			_half = button == MOUSE_BUTTON_RIGHT
	else:
		if target != _selected:
			client.request("move", {"src": _selected, "dst": target, "half": _half or button == MOUSE_BUTTON_RIGHT})
		_selected = null
	refresh()


func clear_selection() -> void:
	_selected = null


func _drop_selected() -> void:
	if _selected != null:
		client.request("drop", {"src": _selected})
		_selected = null
		refresh()


func _on_filter(_pressed: bool) -> void:
	_craft_dirty = true
	_refresh_craft()


func _apply(slot, data: Array) -> void:
	slot.marked = _selected != null and _selected[0] == slot.container and _selected[1] == slot.index
	slot.show_entry(data[slot.index] if slot.index < data.size() else null)


func refresh() -> void:
	for slot in _inv_slots:
		_apply(slot, client.inv)
	for slot in _equip_slots:
		_apply(slot, client.equip)
	for slot in _chest_slots:
		_apply(slot, client.chest_items)
	_chest_box.visible = client.chest >= 0
	_refresh_stats()
	_craft_dirty = true
	_refresh_craft()


func _refresh_stats() -> void:
	if _stats_label == null:
		return
	var me: Dictionary = client.me if client.me is Dictionary else {}
	var hero_key = str(me.get("hero", "scout"))
	if not Db.HEROES.has(hero_key):
		hero_key = "scout"
	_tmp_equip.from_data(client.equip)
	_tmp_inv.from_data(client.inv)
	var raw_attrs = client.get("attrs")
	var raw_spec = client.get("spec")
	var st = Combat.compute_stats({
		"hero": hero_key,
		"level": client.level,
		"equip": _tmp_equip,
		"inv": _tmp_inv,
		"sel": client.sel,
		"attrs": raw_attrs if raw_attrs is Dictionary else {},
		"talents": client.talents,
		"spec": str(raw_spec) if raw_spec is String else "",
	})
	var hp_now = float(me.get("hp", st["max_hp"]))
	var move_speed = float(Db.HEROES[hero_key]["speed"]) * float(st["move_spd"])
	var lines = [
		"HP: %d / %d" % [ceili(hp_now), int(round(st["max_hp"]))],
		"Броня: %d" % int(round(st["armor"])),
		"Крит: %d%% (×%.2f)" % [int(round(float(st["crit"]) * 100.0)), float(st["crit_mult"])],
		"Ближний: ×%.2f" % float(st["melee"]),
		"Дальний: ×%.2f" % float(st["ranged"]),
		"Магия: ×%.2f" % float(st["magic"]),
		"Скорость: %d" % int(round(move_speed)),
	]
	_stats_label.text = "\n".join(lines)


static func _station_level(stations: Dictionary, key: String) -> int:
	if not stations.has(key):
		return 0
	var raw = stations[key]
	if raw is bool:
		return 1 if raw else 0
	if raw is int or raw is float:
		return int(raw)
	return 1


func _refresh_craft() -> void:
	if client.world == null:
		return
	var tile = Vector2i(floori(client.pos.x / 16.0), floori(client.pos.y / 16.0))
	if not _craft_dirty and tile == _last_tile:
		return
	_craft_dirty = false
	_last_tile = tile

	_tmp_inv.from_data(client.inv)
	var stations: Dictionary = Crafting.stations_near(client.world, client.pos)
	var near_parts = []
	for st_key in stations:
		var lv = _station_level(stations, st_key)
		if lv <= 0:
			continue
		var st_name = str(Db.STATION_NAMES.get(st_key, st_key))
		near_parts.append("%s [Ур. %d]" % [st_name, lv])
	near_parts.sort()
	if near_parts.is_empty():
		_stations_label.text = "Станции рядом: только руками"
	else:
		_stations_label.text = "Станции рядом: " + ", ".join(near_parts)

	for i in Db.recipes.size():
		var recipe = Db.recipes[i]
		var st_req = str(recipe.get("station", ""))
		var reason = Crafting.missing(_tmp_inv, recipe, stations)
		var button = _craft_buttons[i]
		button.disabled = reason != ""
		var matches_tab = _station_filter == "__all__" or st_req == _station_filter
		var item_name_str = Db.item_name(recipe["out"])
		var matches_search = _search_query == "" or item_name_str.to_lower().find(_search_query) != -1
		var matches_ready = reason == "" or not _only_ready.button_pressed
		button.visible = matches_tab and matches_search and matches_ready
		if not button.visible:
			continue
		var st_label = str(Db.STATION_NAMES.get(st_req, st_req))
		var req_lv = Crafting.recipe_level(recipe)
		if st_req != "" and req_lv > 1:
			st_label += " [Ур. %d]" % req_lv
		var parts = [Db.describe(recipe["out"]), "", "Где: " + st_label]
		for id in recipe["in"]:
			parts.append("• %s: %d / %d" % [Db.item_name(id), _tmp_inv.count(id), int(recipe["in"][id])])
		if reason != "":
			parts.append(reason)
		var tip = "\n".join(parts)
		if button.tooltip_text != tip:
			button.tooltip_text = tip


func _process(_delta: float) -> void:
	if not visible or client.world == null:
		return
	var tile = Vector2i(floori(client.pos.x / 16.0), floori(client.pos.y / 16.0))
	if _craft_dirty or tile != _last_tile:
		_refresh_craft()
