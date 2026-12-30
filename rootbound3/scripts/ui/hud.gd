extends CanvasLayer
## Игровой интерфейс: полоски, быстрая панель, навыки, баннер редкого лута и окна.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const Slot = preload("res://scripts/ui/slot.gd")
const InventoryWindow = preload("res://scripts/ui/inventory_window.gd")
const MapWindow = preload("res://scripts/ui/map_window.gd")
const TalentWindow = preload("res://scripts/ui/talent_window.gd")
const SettingsWindow = preload("res://scripts/ui/settings_window.gd")
const Progression = preload("res://scripts/systems/progression.gd")

const GOALS = [
	["workbench", "Нарубите корней (дерево) и сделайте верстак"],
	["copper_bar", "Добудьте медь, поставьте плавильню и выплавьте слиток"],
	["copper_pickaxe", "Сделайте наковальню и медную кирку"],
	["iron_bar", "Найдите железо вдали от лагеря и выплавьте слиток"],
	["iron_pickaxe", "Скуйте железную кирку"],
	["crystal_shard", "Добудьте голубые кристаллы в глубине"],
	["root_totem", "Сделайте «Тотем пробуждения» на верстаке"],
	["boss", "Дойдите до арены (красная точка на карте) и победите Сердцекорня"],
]
const HELP = "WASD — движение    ЛКМ — удар / добыча / стройка\nПКМ — щит или взаимодействие    E — взаимодействие, поднять союзника\nПробел — уклонение    R / F — активные навыки    1–0, колесо — выбор предмета\nTab / I — инвентарь и крафт    M — карта    J — задания    K — таланты\nQ — выбросить (передать другу)    Esc — меню"

var client = null
var inventory_window: PanelContainer
var map_window: PanelContainer
var talent_window: PanelContainer
var settings_window: PanelContainer
var journal: PanelContainer
var pause: PanelContainer

var _canvas: Control
var _slots: Array = []
var _ability_hits: Array = []
var _log: Label
var _quest: Label
var _hint: Label
var _journal_text: Label
var _messages: Array = []
var _loot_banner: Dictionary = {}
var _known_rare: Dictionary = {}
var _inv_initialized: bool = false


func _ready() -> void:
	SettingsWindow.load_and_apply(client)
	var root = Control.new()
	root.theme = UiTheme.make()
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_canvas = Control.new()
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_canvas)
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.draw.connect(_draw_status)

	var bar = HBoxContainer.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_constant_override("separation", 4)
	root.add_child(bar)
	_anchor(bar, 0.5, 1.0, -238.0, -54.0, 238.0, -10.0)
	for i in 10:
		var slot = Slot.new()
		slot.client = client
		slot.container = "inv"
		slot.index = i
		slot.key_label = "0" if i == 9 else str(i + 1)
		slot.clicked.connect(_hotbar_clicked)
		bar.add_child(slot)
		_slots.append(slot)

	var ab_bar = HBoxContainer.new()
	ab_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ab_bar.add_theme_constant_override("separation", 4)
	root.add_child(ab_bar)
	_anchor(ab_bar, 0.5, 1.0, 250.0, -54.0, 342.0, -10.0)
	for i in 2:
		var hit = Control.new()
		hit.custom_minimum_size = Vector2(44, 44)
		hit.mouse_filter = Control.MOUSE_FILTER_STOP
		hit.gui_input.connect(_on_ability_gui_input.bind(i))
		ab_bar.add_child(hit)
		_ability_hits.append(hit)

	_log = UiTheme.label("", 13)
	root.add_child(_log)
	_log.position = Vector2(12, 108)

	_quest = UiTheme.label("", 13, Color(1.0, 0.85, 0.5))
	_quest.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_quest.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	root.add_child(_quest)
	_anchor(_quest, 1.0, 0.0, -300.0, 10.0, -12.0, 70.0)

	_hint = UiTheme.label("", 14)
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	root.add_child(_hint)
	_anchor(_hint, 0.5, 1.0, -400.0, -82.0, 400.0, -60.0)

	inventory_window = InventoryWindow.new()
	inventory_window.client = client
	_add_window(root, inventory_window)
	map_window = MapWindow.new()
	map_window.client = client
	_add_window(root, map_window)
	talent_window = TalentWindow.new()
	talent_window.client = client
	_add_window(root, talent_window)
	settings_window = SettingsWindow.new()
	settings_window.client = client
	settings_window.closed.connect(_on_settings_closed)
	_add_window(root, settings_window)

	journal = PanelContainer.new()
	_journal_text = UiTheme.label("", 16)
	journal.add_child(_journal_text)
	_add_window(root, journal)

	pause = PanelContainer.new()
	var column = VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	pause.add_child(column)
	column.add_child(UiTheme.label("Меню", 22, Color("#f5c85c")))
	column.add_child(UiTheme.label(HELP, 14))
	column.add_child(UiTheme.button("Продолжить", escape))
	if client.game.server != null:
		column.add_child(UiTheme.button("Сохранить мир", client.request.bind("save")))
	column.add_child(UiTheme.button("Настройки", open_settings))
	column.add_child(UiTheme.button("Выйти в главное меню", _exit_to_menu))
	_add_window(root, pause)

	add_message("Нажмите Esc, чтобы увидеть управление.")


func _anchor(node: Control, ax: float, ay: float, left: float, top: float, right: float, bottom: float) -> void:
	node.anchor_left = ax
	node.anchor_right = ax
	node.anchor_top = ay
	node.anchor_bottom = ay
	node.offset_left = left
	node.offset_top = top
	node.offset_right = right
	node.offset_bottom = bottom


func _add_window(root: Control, window: Control) -> void:
	var center = CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(center)
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	window.visible = false
	center.add_child(window)


func _hotbar_clicked(slot, button: int, shift: bool) -> void:
	if inventory_window.visible:
		inventory_window.on_slot(slot, button, shift)
	else:
		client.sel = slot.index


func _on_ability_gui_input(event: InputEvent, slot_idx: int) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		client.request("ability", {"slot": slot_idx})
		get_viewport().set_input_as_handled()


func open_settings() -> void:
	pause.visible = false
	settings_window.sync_from_config()
	settings_window.visible = true


func _on_settings_closed() -> void:
	pause.visible = true


func _exit_to_menu() -> void:
	client.game.request_leave("")


func open_inventory() -> void:
	map_window.visible = false
	talent_window.visible = false
	talent_window.reset_confirmation()
	journal.visible = false
	pause.visible = false
	settings_window.visible = false
	inventory_window.visible = true
	inventory_window.refresh()


func toggle_inventory() -> void:
	if not inventory_window.visible:
		open_inventory()
		return
	inventory_window.visible = false
	inventory_window.clear_selection()
	if client.chest >= 0:
		client.request("close_chest")


func toggle_map() -> void:
	var opening = not map_window.visible
	if inventory_window.visible:
		toggle_inventory()
	journal.visible = false
	talent_window.visible = false
	talent_window.reset_confirmation()
	pause.visible = false
	settings_window.visible = false
	map_window.visible = opening


func toggle_journal() -> void:
	var opening = not journal.visible
	if inventory_window.visible:
		toggle_inventory()
	map_window.visible = false
	talent_window.visible = false
	talent_window.reset_confirmation()
	pause.visible = false
	settings_window.visible = false
	journal.visible = opening
	_refresh_journal()


func toggle_talents() -> void:
	var opening = not talent_window.visible
	if inventory_window.visible:
		toggle_inventory()
	map_window.visible = false
	journal.visible = false
	pause.visible = false
	settings_window.visible = false
	talent_window.reset_confirmation()
	talent_window.visible = opening
	if opening:
		talent_window.refresh()


func escape() -> void:
	if settings_window.visible:
		settings_window.visible = false
		pause.visible = true
	elif inventory_window.visible:
		toggle_inventory()
	elif map_window.visible:
		map_window.visible = false
	elif talent_window.visible:
		talent_window.visible = false
		talent_window.reset_confirmation()
	elif journal.visible:
		journal.visible = false
	else:
		pause.visible = not pause.visible


func add_message(text: String) -> void:
	_messages.append([text, 10.0])
	if _messages.size() > 6:
		_messages.pop_front()


func show_loot_banner(item_id: String, rarity: int) -> void:
	var r = clampi(rarity, 0, Db.RARITY_COLORS.size() - 1)
	_loot_banner = {
		"id": item_id,
		"name": Db.item_name(item_id),
		"rarity": r,
		"t": 3.4,
		"dur": 3.4,
	}


func _check_rare_pickups() -> void:
	var current: Dictionary = {}
	for entry in client.inv:
		if not entry is Dictionary:
			continue
		var r = Slot.entry_rarity(entry)
		if r < 2:
			continue
		var sig = "%s|%d" % [str(entry.get("id", "")), r]
		current[sig] = int(current.get(sig, 0)) + int(entry.get("n", 1))
	if _inv_initialized:
		var best_id = ""
		var best_r = -1
		for sig in current:
			if int(current[sig]) > int(_known_rare.get(sig, 0)):
				var parts = sig.split("|")
				var r = int(parts[1])
				if r > best_r:
					best_r = r
					best_id = parts[0]
		if best_r >= 2 and best_id != "":
			show_loot_banner(best_id, best_r)
	_known_rare = current
	_inv_initialized = true


func refresh() -> void:
	_check_rare_pickups()
	for i in _slots.size():
		_slots[i].show_entry(client.inv[i] if i < client.inv.size() else null)
	if inventory_window.visible:
		inventory_window.refresh()
	if journal.visible:
		_refresh_journal()
	if talent_window.visible:
		talent_window.refresh()


func _refresh_journal() -> void:
	var lines = ["Журнал заданий", ""]
	for goal in GOALS:
		var mark = "[x] " if client.flags.has(goal[0]) else "[  ] "
		lines.append(mark + goal[1])
	_journal_text.text = "\n".join(lines)


func _process(delta: float) -> void:
	var kept: Array = []
	var texts: Array = []
	for entry in _messages:
		entry[1] -= delta
		if entry[1] > 0.0:
			kept.append(entry)
			texts.append(entry[0])
	_messages = kept
	var log_str = "\n".join(texts)
	if _log.text != log_str:
		_log.text = log_str
	if not _loot_banner.is_empty():
		_loot_banner["t"] = float(_loot_banner["t"]) - delta
		if float(_loot_banner["t"]) <= 0.0:
			_loot_banner.clear()
	for i in _slots.size():
		var active = i == client.sel
		if _slots[i].highlighted != active:
			_slots[i].highlighted = active
			_slots[i].queue_redraw()
	var current = "Все задания выполнены!"
	for goal in GOALS:
		if not client.flags.has(goal[0]):
			current = goal[1]
			break
	if _quest.text != current:
		_quest.text = current
	var hint = client.hint_text()
	if _hint.text != hint:
		_hint.text = hint
	_canvas.queue_redraw()


func _bar(at: Vector2, value: float, maximum: float, color: Color, title: String) -> void:
	var width = 220.0
	var part = clampf(value / maxf(1.0, maximum), 0.0, 1.0)
	_canvas.draw_rect(Rect2(at, Vector2(width, 16)), Color(0.06, 0.05, 0.09, 0.92))
	_canvas.draw_rect(Rect2(at, Vector2(width * part, 16)), color)
	_canvas.draw_rect(Rect2(at, Vector2(width, 16)), Color("#8b6b43"), false, 1.0)
	var font = _canvas.get_theme_default_font()
	_canvas.draw_string(font, at + Vector2(6, 13), "%s %d/%d" % [title, ceili(value), int(maximum)], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 12, Color.WHITE)


func _draw_held_badge(font: Font) -> void:
	if client.sel < 0 or client.sel >= client.inv.size():
		return
	var held = client.inv[client.sel]
	if not held is Dictionary:
		return
	var id = str(held.get("id", ""))
	var rarity = Slot.entry_rarity(held)
	var rcol: Color = Db.RARITY_COLORS[rarity] if rarity > 0 else Color("#d9a455")
	var title = Db.item_name(id)
	var w = clampf(44.0 + title.length() * 7.2, 118.0, 220.0)
	var bx = _canvas.size.x * 0.5 - 238.0 - w - 10.0
	var by = _canvas.size.y - 50.0
	var rect = Rect2(bx, by, w, 36.0)
	_canvas.draw_rect(rect, Color(0.07, 0.06, 0.11, 0.92))
	_canvas.draw_rect(rect, rcol if rarity > 0 else Color("#8b6b43"), false, 1.5)
	_canvas.draw_texture_rect_region(Db.textures["items"], Rect2(bx + 5.0, by + 4.0, 28.0, 28.0), Db.cell("items", id))
	_canvas.draw_string(font, Vector2(bx + 37.0, by + 22.0), title, HORIZONTAL_ALIGNMENT_LEFT, w - 42.0, 12, rcol)


func _draw_abilities(font: Font) -> void:
	var raw_spec = client.get("spec")
	var spec: String = str(raw_spec) if raw_spec is String else ""
	var raw_cd = client.get("ab_cd")
	var ab_cd: Array = raw_cd if raw_cd is Array else [0.0, 0.0]
	var raw_max = client.get("ab_max")
	var ab_max: Array = raw_max if raw_max is Array else [1.0, 1.0]
	var spec_info: Dictionary = Progression.SPECS.get(spec, {})
	var spec_abs: Array = spec_info.get("abilities", [])
	var keys = ["R", "F"]
	var base_x = _canvas.size.x * 0.5 + 250.0
	var base_y = _canvas.size.y - 54.0
	for i in 2:
		var ab_name = str(spec_abs[i].get("name", "Навык")) if i < spec_abs.size() else "Навык"
		var short_name = ab_name.left(6)
		var rect = Rect2(base_x + i * 48.0, base_y, 44.0, 44.0)
		var cd = float(ab_cd[i]) if i < ab_cd.size() else 0.0
		var cd_max = maxf(0.1, float(ab_max[i]) if i < ab_max.size() else 1.0)
		var ready = spec != "" and cd <= 0.01
		_canvas.draw_rect(rect, Color(0.08, 0.06, 0.13, 0.92))
		var border = Color("#d9a455") if ready else Color(0.35, 0.28, 0.42)
		_canvas.draw_rect(rect.grow(-1.0), border, false, 2.0)
		var label_col = Color(0.95, 0.95, 1.0) if ready else Color(0.6, 0.58, 0.68)
		_canvas.draw_string(font, rect.position + Vector2(2, 26), short_name, HORIZONTAL_ALIGNMENT_CENTER, 40.0, 10, label_col)
		if cd > 0.01:
			var part = clampf(cd / cd_max, 0.0, 1.0)
			var h = 40.0 * part
			_canvas.draw_rect(Rect2(rect.position.x + 2.0, rect.position.y + 2.0 + (40.0 - h), 40.0, h), Color(0.02, 0.02, 0.05, 0.72))
			var cd_text = "%.1f" % cd if cd < 10.0 else "%d" % ceili(cd)
			_canvas.draw_string_outline(font, rect.position + Vector2(2, 38), cd_text, HORIZONTAL_ALIGNMENT_CENTER, 40.0, 12, 3, Color.BLACK)
			_canvas.draw_string(font, rect.position + Vector2(2, 38), cd_text, HORIZONTAL_ALIGNMENT_CENTER, 40.0, 12, Color("#f5c85c"))
		_canvas.draw_string_outline(font, rect.position + Vector2(4, 13), keys[i], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, 3, Color.BLACK)
		_canvas.draw_string(font, rect.position + Vector2(4, 13), keys[i], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, Color("#f5c85c"))
		if i < _ability_hits.size():
			_ability_hits[i].tooltip_text = "[%s] %s%s" % [keys[i], ab_name, " (выберите специализацию [K])" if spec == "" else ""]

	var raw_dodge = client.get("dodge_cd")
	var dodge_cd = float(raw_dodge) if (raw_dodge is int or raw_dodge is float) else 0.0
	if dodge_cd > 0.01:
		var drect = Rect2(base_x + 98.0, base_y + 12.0, 56.0, 20.0)
		_canvas.draw_rect(drect, Color(0.07, 0.05, 0.1, 0.88))
		_canvas.draw_rect(drect, Color("#d9a455"), false, 1.0)
		_canvas.draw_string(font, drect.position + Vector2(4, 14), "Укл %.1f" % dodge_cd, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 11, Color("#f5c85c"))


func _draw_loot_banner(font: Font) -> void:
	if _loot_banner.is_empty():
		return
	var t = float(_loot_banner["t"])
	var dur = float(_loot_banner["dur"])
	var alpha = minf(1.0, minf((dur - t) * 4.0, t * 1.6))
	var r = int(_loot_banner["rarity"])
	var rcol: Color = Db.RARITY_COLORS[r]
	var w = 310.0
	var h = 42.0
	var bx = (_canvas.size.x - w) * 0.5
	var by = 56.0 if not client.boss.is_empty() else 16.0
	var rect = Rect2(bx, by, w, h)
	_canvas.draw_rect(rect, Color(0.06, 0.05, 0.1, 0.92 * alpha))
	_canvas.draw_rect(rect, Color(rcol, alpha), false, 2.0)
	_canvas.draw_texture_rect_region(Db.textures["items"], Rect2(bx + 7.0, by + 5.0, 32.0, 32.0), Db.cell("items", str(_loot_banner["id"])), Color(1, 1, 1, alpha))
	var tag = Db.RARITY_NAMES[r].to_upper()
	_canvas.draw_string(font, Vector2(bx + 46.0, by + 16.0), tag, HORIZONTAL_ALIGNMENT_LEFT, w - 54.0, 10, Color(rcol, alpha))
	_canvas.draw_string(font, Vector2(bx + 46.0, by + 33.0), str(_loot_banner["name"]), HORIZONTAL_ALIGNMENT_LEFT, w - 54.0, 14, Color(1, 1, 1, alpha))


func _draw_status() -> void:
	if client.me.is_empty():
		return
	var me = client.me
	var font = _canvas.get_theme_default_font()
	_bar(Vector2(12, 12), me["hp"], me["max_hp"], Color(0.8, 0.18, 0.28), "Здоровье")
	_bar(Vector2(12, 32), me["stamina"], me["max_stamina"], Color(0.7, 0.55, 0.12), "Выносливость")
	_bar(Vector2(12, 52), me["mana"], me["max_mana"], Color(0.2, 0.4, 0.85), "Мана")
	var xp_part = 1.0
	if client.level < Progression.MAX_LEVEL:
		xp_part = clampf(client.xp / float(Progression.xp_needed(client.level)), 0.0, 1.0)
	_canvas.draw_rect(Rect2(12, 72, 220, 5), Color(0.07, 0.05, 0.1, 0.9))
	_canvas.draw_rect(Rect2(12, 72, 220.0 * xp_part, 5), Color("#f5c85c"))
	var status = "Ур. %d   Броня: %d" % [client.level, int(me["armor"])]
	var points = Progression.free_points(client.level, client.talents)
	var raw_stat_pts = client.get("stat_pts")
	var stat_pts = int(raw_stat_pts) if (raw_stat_pts is int or raw_stat_pts is float) else 0
	if points > 0 or stat_pts > 0:
		status += "   [K] очки: %d" % (points + stat_pts)
	var names = {"poison": "яд", "bleed": "кровотечение", "slow": "замедление", "fed": "сытость"}
	for effect in me["effects"]:
		status += "   " + names.get(effect, effect)
	_canvas.draw_string(font, Vector2(12, 94), status, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 13, Color(0.88, 0.85, 0.92))

	_draw_held_badge(font)
	_draw_abilities(font)

	if not client.boss.is_empty():
		var width = minf(_canvas.size.x * 0.4, 520.0)
		var x = (_canvas.size.x - width) * 0.5
		var part = clampf(client.boss["hp"] / maxf(1.0, float(client.boss["max_hp"])), 0.0, 1.0)
		var boss_name = str(client.boss.get("name", "Сердцекорень, страж корней"))
		var title = "%s — фаза %d" % [boss_name, int(client.boss["phase"])]
		_canvas.draw_string_outline(font, Vector2(x, 22), title, HORIZONTAL_ALIGNMENT_CENTER, width, 15, 4, Color.BLACK)
		_canvas.draw_string(font, Vector2(x, 22), title, HORIZONTAL_ALIGNMENT_CENTER, width, 15, Color.WHITE)
		_canvas.draw_rect(Rect2(x, 28, width, 14), Color(0.1, 0.05, 0.08, 0.92))
		_canvas.draw_rect(Rect2(x, 28, width * part, 14), Color(0.85, 0.2, 0.35))
		_canvas.draw_rect(Rect2(x, 28, width, 14), Color("#d9a455"), false, 1.0)
		for mark in [0.33, 0.66]:
			_canvas.draw_line(Vector2(x + width * mark, 28), Vector2(x + width * mark, 42), Color.WHITE, 1.0)

	_draw_loot_banner(font)

	if me["downed"]:
		_canvas.draw_rect(Rect2(Vector2.ZERO, _canvas.size), Color(0.3, 0.0, 0.05, 0.35))
		var text = "Вы повержены — %d с" % ceili(me["bleed"])
		_canvas.draw_string(font, Vector2(0, _canvas.size.y * 0.35), text, HORIZONTAL_ALIGNMENT_CENTER, _canvas.size.x, 30, Color.WHITE)
