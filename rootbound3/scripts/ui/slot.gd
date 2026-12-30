extends Control
## Один слот инвентаря, снаряжения или сундука с редкостью, сравнением и легендарным блеском.

signal clicked(slot, button, shift)

const UiTheme = preload("res://scripts/ui/ui_theme.gd")

const SIDE = 44.0
const WEAPONS = ["tool", "melee", "greatsword", "axe", "dagger", "bow", "staff", "artifact"]
const AFFIX_DEFS = {
	"crit_dmg": ["крит. урон", true],
	"crit_damage": ["крит. урон", true],
	"atk_spd": ["скор. атаки", true],
	"atk_speed": ["скор. атаки", true],
	"attack_speed": ["скор. атаки", true],
	"hp_pct": ["здоровья", true],
	"max_hp_pct": ["здоровья", true],
	"elem_dmg": ["стих. урон", true],
	"elem": ["стих. урон", true],
	"move_spd": ["скор. бега", true],
	"move_speed": ["скор. бега", true],
	"speed": ["скор. бега", true],
	"armor_flat": ["броня", false],
	"armor": ["броня", false],
	"crit_chance": ["шанс крита", true],
	"crit": ["шанс крита", true],
	"mana_pct": ["мана", true],
	"max_mana_pct": ["мана", true],
	"hp": ["здоровье", false],
	"mana": ["мана", false],
	"damage": ["урон", false],
	"magic": ["сила магии", true],
	"regen": ["восстановление", false],
	"block": ["блок", true],
}

var client = null
var container: String = ""
var index: int = 0
var entry = null
var marked: bool = false
var highlighted: bool = false
var placeholder: String = ""
var key_label: String = ""
var _shimmer: float = 0.0


func _init() -> void:
	custom_minimum_size = Vector2(SIDE, SIDE)
	mouse_filter = Control.MOUSE_FILTER_STOP


static func entry_rarity(item_entry: Variant) -> int:
	if not item_entry is Dictionary:
		return 0
	var id = str(item_entry.get("id", ""))
	var base_rarity = int(Db.item(id).get("rarity", 0))
	var rarity = int(item_entry.get("rarity", base_rarity))
	return clampi(rarity, 0, Db.RARITY_COLORS.size() - 1)


static func format_affix(affix: Variant) -> String:
	if not affix is Dictionary:
		return ""
	var key = str(affix.get("k", affix.get("key", "")))
	var raw_val = affix.get("v", affix.get("value", 0.0))
	if typeof(raw_val) != TYPE_INT and typeof(raw_val) != TYPE_FLOAT:
		return ""
	var val = float(raw_val)
	var sign_str = "+" if val >= 0.0 else ""
	if AFFIX_DEFS.has(key):
		var meta = AFFIX_DEFS[key]
		var label: String = meta[0]
		var is_pct: bool = meta[1]
		if is_pct:
			var pct = int(round(val * 100.0)) if absf(val) <= 2.0 else int(round(val))
			return "%s%d%% %s" % [sign_str, pct, label]
		if absf(val - round(val)) > 0.05:
			return "%s%.1f %s" % [sign_str, val, label]
		return "%s%d %s" % [sign_str, int(round(val)), label]
	if absf(val) <= 2.0 and val != floorf(val):
		return "%s%d%% %s" % [sign_str, int(round(val * 100.0)), key]
	return "%s%d %s" % [sign_str, int(round(val)), key]


static func describe_entry(item_entry: Variant) -> String:
	if not item_entry is Dictionary:
		return ""
	var id = str(item_entry.get("id", ""))
	var it = Db.item(id)
	if it.is_empty():
		return ""
	var rarity = entry_rarity(item_entry)
	var lines = ["%s  [%s]" % [it["name"], Db.RARITY_NAMES[rarity]]]
	for pair in [["damage", "Урон"], ["armor", "Броня"], ["hp", "Здоровье"], ["mana", "Мана"], ["power", "Сила кирки"], ["heal", "Лечение"], ["mana_heal", "Восполняет маны"]]:
		if it.has(pair[0]):
			lines.append("%s: %d" % [pair[1], int(it[pair[0]])])
	if it.has("cd"):
		lines.append("Перезарядка: %.2f с" % float(it["cd"]))
	for pair in [["crit", "Шанс крита"], ["block", "Блок"], ["magic", "Сила магии"]]:
		if it.has(pair[0]):
			lines.append("%s: +%d%%" % [pair[1], int(round(float(it[pair[0]]) * 100.0))])
	if it.has("regen"):
		lines.append("Восстановление: +%.1f/с" % float(it["regen"]))
	var affixes = item_entry.get("affixes", [])
	if affixes is Array and not affixes.is_empty():
		lines.append("Свойства:")
		for af in affixes:
			var text = format_affix(af)
			if text != "":
				lines.append("  • " + text)
	if it.has("desc"):
		lines.append(str(it["desc"]))
	return "\n".join(lines)


static func _escape_bbcode(text: String) -> String:
	return text.replace("[", "[lb]")


func _find_compare_target(it: Dictionary) -> Variant:
	if client == null or container == "equip":
		return null
	var slot_kind = str(it.get("slot", ""))
	if slot_kind != "":
		for eq in client.equip:
			if eq is Dictionary and Db.item(str(eq.get("id", ""))).get("slot", "") == slot_kind:
				return eq
		return null
	if str(it.get("type", "")) in WEAPONS:
		var sel_idx = int(client.sel)
		if sel_idx >= 0 and sel_idx < client.inv.size():
			var held = client.inv[sel_idx]
			if held is Dictionary and not (container == "inv" and index == sel_idx):
				if str(Db.item(str(held.get("id", ""))).get("type", "")) in WEAPONS:
					return held
	return null


static func _stat_with_affixes(item_entry: Dictionary, stat: String) -> float:
	var it = Db.item(str(item_entry.get("id", "")))
	var val = float(it.get(stat, 0.0))
	var affixes = item_entry.get("affixes", [])
	if affixes is Array:
		for af in affixes:
			if not af is Dictionary:
				continue
			var k = str(af.get("k", ""))
			var v = float(af.get("v", 0.0))
			if stat == "armor" and (k == "armor_flat" or k == "armor"):
				val += v
			elif stat == "crit" and (k == "crit_chance" or k == "crit"):
				val += v
	return val


func _build_compare_bb(it: Dictionary) -> Array:
	var cmp = _find_compare_target(it)
	if not cmp is Dictionary:
		return []
	var cmp_name = Db.item_name(str(cmp.get("id", "")))
	var diffs: Array = []
	for meta in [["damage", "Урон", false], ["armor", "Броня", false], ["hp", "Здоровье", false], ["mana", "Мана", false], ["crit", "Шанс крита", true]]:
		var key: String = meta[0]
		var lbl: String = meta[1]
		var is_pct: bool = meta[2]
		var a = _stat_with_affixes(entry, key)
		var b = _stat_with_affixes(cmp, key)
		var delta = a - b
		if absf(delta) < 0.001:
			continue
		var col = "#6ef08c" if delta > 0.0 else "#f06c6c"
		var sign_s = "+" if delta > 0.0 else ""
		if is_pct:
			diffs.append("[color=%s]%s%d%% %s[/color]" % [col, sign_s, int(round(delta * 100.0)), lbl])
		else:
			diffs.append("[color=%s]%s%d %s[/color]" % [col, sign_s, int(round(delta)), lbl])
	if diffs.is_empty():
		return []
	var out = ["[color=#b5a8cc]— vs %s —[/color]" % _escape_bbcode(cmp_name)]
	out.append("  " + ", ".join(diffs))
	return out


func _make_custom_tooltip(_for_text: String) -> Object:
	if entry == null or not entry is Dictionary:
		return null
	var id = str(entry.get("id", ""))
	var it = Db.item(id)
	if it.is_empty():
		return null
	var rarity = entry_rarity(entry)
	var rcolor: Color = Db.RARITY_COLORS[rarity]
	var rhex = rcolor.to_html(false)
	var panel = PanelContainer.new()
	panel.add_theme_stylebox_override("panel", UiTheme.box(Color(0.06, 0.05, 0.09, 0.98), rcolor, 2))
	var rtl = RichTextLabel.new()
	rtl.bbcode_enabled = true
	rtl.fit_content = true
	rtl.scroll_active = false
	rtl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rtl.custom_minimum_size = Vector2(248, 0)
	rtl.add_theme_font_size_override("normal_font_size", 13)
	rtl.add_theme_font_size_override("bold_font_size", 14)
	var bb = ["[color=#%s][b]%s[/b]  [%s][/color]" % [rhex, _escape_bbcode(str(it["name"])), _escape_bbcode(Db.RARITY_NAMES[rarity])]]
	for pair in [["damage", "Урон"], ["armor", "Броня"], ["hp", "Здоровье"], ["mana", "Мана"], ["power", "Сила кирки"], ["heal", "Лечение"], ["mana_heal", "Восполняет маны"]]:
		if it.has(pair[0]):
			bb.append("%s: [color=#fff2cc]%d[/color]" % [pair[1], int(it[pair[0]])])
	if it.has("cd"):
		bb.append("Перезарядка: [color=#fff2cc]%.2f с[/color]" % float(it["cd"]))
	for pair in [["crit", "Шанс крита"], ["block", "Блок"], ["magic", "Сила магии"]]:
		if it.has(pair[0]):
			bb.append("%s: [color=#fff2cc]+%d%%[/color]" % [pair[1], int(round(float(it[pair[0]]) * 100.0))])
	if it.has("regen"):
		bb.append("Восстановление: [color=#fff2cc]+%.1f/с[/color]" % float(it["regen"]))
	var affixes = entry.get("affixes", [])
	if affixes is Array and not affixes.is_empty():
		bb.append("[color=#b5a8cc]— Аффиксы —[/color]")
		for af in affixes:
			var text = format_affix(af)
			if text != "":
				bb.append("[color=#7fd8ff]• %s[/color]" % _escape_bbcode(text))
	var cmp_lines = _build_compare_bb(it)
	for line in cmp_lines:
		bb.append(line)
	if it.has("desc"):
		bb.append("[color=#a69eb5]%s[/color]" % _escape_bbcode(str(it["desc"])))
	rtl.text = "\n".join(bb)
	panel.add_child(rtl)
	return panel


func show_entry(value: Variant) -> void:
	entry = value
	tooltip_text = placeholder if entry == null else describe_entry(entry)
	set_process(entry != null and entry_rarity(entry) >= 4)
	queue_redraw()


func _process(delta: float) -> void:
	if not visible or entry == null or entry_rarity(entry) < 4:
		return
	_shimmer += delta * 2.8
	queue_redraw()


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT or event.button_index == MOUSE_BUTTON_RIGHT:
			clicked.emit(self, event.button_index, event.shift_pressed)
			accept_event()


func _draw() -> void:
	var rect = Rect2(Vector2.ZERO, Vector2(SIDE, SIDE))
	draw_rect(rect, Color(0.06, 0.05, 0.09, 0.92))
	var rarity = entry_rarity(entry)
	if entry != null and rarity >= 4:
		var pulse = 0.5 + 0.5 * sin(_shimmer)
		draw_rect(rect.grow(-2.0), Color(1.0, 0.78, 0.22, 0.1 + 0.14 * pulse))
		var sweep = fmod(_shimmer * 18.0, SIDE + 16.0) - 8.0
		draw_line(Vector2(clampf(sweep, 3.0, SIDE - 3.0), 3.0), Vector2(clampf(sweep - 10.0, 3.0, SIDE - 3.0), SIDE - 3.0), Color(1.0, 0.94, 0.6, 0.35), 2.0)
	var border = Color("#6e5538")
	if entry != null and rarity > 0:
		border = Db.RARITY_COLORS[rarity]
	if highlighted:
		border = Color("#f5c85c")
	if marked:
		border = Color(0.4, 1.0, 0.6)
	draw_rect(rect.grow(-1.0), border, false, 2.0)
	if entry != null and rarity > 0 and (highlighted or marked):
		draw_rect(rect.grow(-3.0), Db.RARITY_COLORS[rarity], false, 1.0)
	var font = get_theme_default_font()
	if entry != null:
		if rarity > 0:
			draw_rect(Rect2(3, SIDE - 5.0, SIDE - 6.0, 2.0), Db.RARITY_COLORS[rarity])
		draw_texture_rect_region(Db.textures["items"], Rect2(6, 6, 32, 32), Db.cell("items", entry["id"]))
		if int(entry["n"]) > 1:
			draw_string_outline(font, Vector2(2, SIDE - 4.0), str(entry["n"]), HORIZONTAL_ALIGNMENT_RIGHT, SIDE - 6.0, 13, 4, Color.BLACK)
			draw_string(font, Vector2(2, SIDE - 4.0), str(entry["n"]), HORIZONTAL_ALIGNMENT_RIGHT, SIDE - 6.0, 13, Color.WHITE)
	elif placeholder != "":
		draw_string(font, Vector2(2, 26), placeholder.left(5), HORIZONTAL_ALIGNMENT_CENTER, SIDE - 4.0, 11, Color(1, 1, 1, 0.3))
	if key_label != "":
		draw_string_outline(font, Vector2(4, 13), key_label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, 3, Color.BLACK)
		draw_string(font, Vector2(4, 13), key_label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 10, Color(0.95, 0.9, 0.78, 0.9))
