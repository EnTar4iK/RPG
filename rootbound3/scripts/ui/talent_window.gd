extends PanelContainer
## Радиальное дерево талантов, специализация, атрибуты и живые характеристики персонажа.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const Progression = preload("res://scripts/systems/progression.gd")
const Inventory = preload("res://scripts/systems/inventory.gd")
const Combat = preload("res://scripts/server/combat.gd")

const ATTRS = [
	["vitality", "Живучесть", "+8 HP, +0.25 реген HP за очко"],
	["endurance", "Стойкость", "+6 выносливость, +1 броня, +1.5% блок"],
	["intelligence", "Интеллект", "+8 мана, +4% магия, +0.35 реген маны"],
	["accuracy", "Меткость", "+1.5% крит, +3% дальний, +2% скор. атаки"],
]

const BRANCH_COLORS = [
	Color("#e05a47"),
	Color("#4ecf72"),
	Color("#6b8cff"),
]
const BRANCH_ANGLES = [-PI * 0.5, PI / 6.0, 5.0 * PI / 6.0]
const SPEC_ORDER = ["warrior", "hunter", "mage"]

var client = null

var _canvas: Control
var _zoom_lbl: Label
var _spec_buttons: Dictionary = {}
var _level_lbl: Label
var _xp_bar: Control
var _pts_lbl: Label
var _attr_labels: Dictionary = {}
var _attr_buttons: Dictionary = {}
var _stats_rtl: RichTextLabel
var _respec_btn: Button

var _node_positions: Dictionary = {}
var _talent_by_id: Dictionary = {}
var _pan: Vector2 = Vector2.ZERO
var _target_pan: Vector2 = Vector2.ZERO
var _has_target_pan: bool = false
var _zoom: float = 1.0
var _dragging: bool = false
var _drag_start: Vector2 = Vector2.ZERO
var _drag_moved: bool = false
var _hovered_id: String = ""
var _mouse_local: Vector2 = Vector2.ZERO
var _time: float = 0.0
var _pulses: Array = []
var _confirm_respec: bool = false
var _tmp_equip = null
var _tmp_inv = null


func _ready() -> void:
	_tmp_equip = Inventory.new(9)
	_tmp_inv = Inventory.new(40)
	custom_minimum_size = Vector2(1140, 620)
	_layout_nodes()

	var split = HBoxContainer.new()
	split.add_theme_constant_override("separation", 12)
	add_child(split)

	# --- Левая часть (~70%): управление фокусом, специализация и радиальное дерево ---
	var left = VBoxContainer.new()
	left.add_theme_constant_override("separation", 6)
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.size_flags_stretch_ratio = 2.35
	split.add_child(left)

	var top_bar = HBoxContainer.new()
	top_bar.add_theme_constant_override("separation", 6)
	left.add_child(top_bar)
	top_bar.add_child(UiTheme.label("Дерево талантов", 17, Color(0.95, 0.82, 0.52)))
	var spacer = Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_bar.add_child(spacer)
	top_bar.add_child(_focus_btn("Центр", Color(0.55, 0.88, 1.0), -1))
	top_bar.add_child(_focus_btn("Воин", BRANCH_COLORS[0], 0))
	top_bar.add_child(_focus_btn("Охотник", BRANCH_COLORS[1], 1))
	top_bar.add_child(_focus_btn("Маг", BRANCH_COLORS[2], 2))
	_zoom_lbl = UiTheme.label("100%", 12, Color(0.8, 0.78, 0.88))
	_zoom_lbl.custom_minimum_size = Vector2(44, 0)
	_zoom_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	top_bar.add_child(_zoom_lbl)

	var spec_bar = HBoxContainer.new()
	spec_bar.add_theme_constant_override("separation", 6)
	left.add_child(spec_bar)
	spec_bar.add_child(UiTheme.label("Спец.:", 13, Color(0.9, 0.78, 0.5)))
	for i in SPEC_ORDER.size():
		var key: String = SPEC_ORDER[i]
		var info: Dictionary = Progression.SPECS.get(key, {})
		var sname = str(info.get("name", key))
		var btn = UiTheme.button(sname, _on_pick_spec.bind(key))
		btn.add_theme_font_size_override("font_size", 12)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		var tip_parts = [sname + " — " + str(info.get("desc", "")), "Пассивка: " + str(info.get("passive", ""))]
		for ab in info.get("abilities", []):
			tip_parts.append("[%s] %s (КД %.0f с): %s" % [ab.get("key", ""), ab.get("name", ""), float(ab.get("cd", 0.0)), ab.get("desc", "")])
		btn.tooltip_text = "\n".join(tip_parts)
		spec_bar.add_child(btn)
		_spec_buttons[key] = btn

	var canvas_frame = PanelContainer.new()
	canvas_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	canvas_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	canvas_frame.add_theme_stylebox_override("panel", UiTheme.box(Color("#0c0a14"), Color("#8b6b43"), 2))
	left.add_child(canvas_frame)

	_canvas = Control.new()
	_canvas.clip_contents = true
	_canvas.custom_minimum_size = Vector2(740, 490)
	_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.draw.connect(_draw_tree)
	_canvas.gui_input.connect(_on_canvas_input)
	_canvas.mouse_exited.connect(_on_canvas_exit)
	canvas_frame.add_child(_canvas)

	# --- Правая часть (~30%): уровень, XP, атрибуты, живые статы и сброс ---
	var right_panel = PanelContainer.new()
	right_panel.custom_minimum_size = Vector2(330, 0)
	right_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right_panel.size_flags_stretch_ratio = 1.0
	right_panel.add_theme_stylebox_override("panel", UiTheme.box(Color("#12101b"), Color("#8b6b43"), 2))
	split.add_child(right_panel)

	var right_col = VBoxContainer.new()
	right_col.add_theme_constant_override("separation", 7)
	right_panel.add_child(right_col)

	_level_lbl = UiTheme.label("Уровень 1", 18, Color(0.96, 0.84, 0.52))
	right_col.add_child(_level_lbl)

	_xp_bar = Control.new()
	_xp_bar.custom_minimum_size = Vector2(0, 18)
	_xp_bar.draw.connect(_draw_xp_bar)
	right_col.add_child(_xp_bar)

	_pts_lbl = UiTheme.label("", 13, Color(0.65, 0.92, 0.8))
	right_col.add_child(_pts_lbl)

	right_col.add_child(UiTheme.label("Основные характеристики", 14, Color(0.95, 0.8, 0.48)))
	for meta in ATTRS:
		var key: String = meta[0]
		var row = HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		right_col.add_child(row)
		var lbl = UiTheme.label("%s: 0" % meta[1], 13)
		lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		lbl.tooltip_text = meta[2]
		lbl.mouse_filter = Control.MOUSE_FILTER_STOP
		row.add_child(lbl)
		_attr_labels[key] = lbl
		var plus = UiTheme.button("+", _on_add_attr.bind(key))
		plus.custom_minimum_size = Vector2(28, 24)
		plus.tooltip_text = meta[2]
		row.add_child(plus)
		_attr_buttons[key] = plus

	right_col.add_child(UiTheme.label("Параметры персонажа", 14, Color(0.95, 0.8, 0.48)))
	var stats_scroll = ScrollContainer.new()
	stats_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stats_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right_col.add_child(stats_scroll)

	_stats_rtl = RichTextLabel.new()
	_stats_rtl.bbcode_enabled = true
	_stats_rtl.fit_content = true
	_stats_rtl.scroll_active = false
	_stats_rtl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_stats_rtl.add_theme_font_size_override("normal_font_size", 12)
	stats_scroll.add_child(_stats_rtl)

	_respec_btn = UiTheme.button("Сбросить (3 осколка кристалла)", _on_respec_pressed)
	_respec_btn.add_theme_font_size_override("font_size", 12)
	right_col.add_child(_respec_btn)


func _focus_btn(title: String, col: Color, branch_idx: int) -> Button:
	var btn = UiTheme.button(title, _focus_branch.bind(branch_idx))
	btn.add_theme_font_size_override("font_size", 12)
	btn.add_theme_color_override("font_color", col)
	return btn


func _branch_index(val: Variant) -> int:
	if typeof(val) == TYPE_STRING:
		var idx = ["Воин", "Охотник", "Маг"].find(str(val))
		if idx >= 0:
			return idx
	return clampi(int(val), 0, BRANCH_COLORS.size() - 1)


func _layout_nodes() -> void:
	_node_positions.clear()
	_talent_by_id.clear()
	var buckets: Dictionary = {}
	for t in Db.talents:
		_talent_by_id[t["id"]] = t
		if t.has("pos") and t["pos"] is Array and t["pos"].size() >= 2:
			_node_positions[t["id"]] = Vector2(float(t["pos"][0]), float(t["pos"][1]))
		else:
			var bk = "%d_%d" % [_branch_index(t.get("branch", 0)), int(t.get("tier", 0))]
			if not buckets.has(bk):
				buckets[bk] = []
			buckets[bk].append(t)
	for bk in buckets:
		var list: Array = buckets[bk]
		var n = list.size()
		for i in n:
			var t = list[i]
			var br = _branch_index(t.get("branch", 0))
			var tier = int(t.get("tier", 0))
			var base_angle = BRANCH_ANGLES[br]
			var spread = 0.0 if n == 1 else (float(i) - float(n - 1) * 0.5) * 0.38
			var radius = 92.0 + float(tier) * 78.0
			_node_positions[t["id"]] = Vector2.from_angle(base_angle + spread) * radius


func _focus_branch(branch_idx: int) -> void:
	if branch_idx < 0:
		_target_pan = Vector2.ZERO
		_has_target_pan = true
		return
	var sum = Vector2.ZERO
	var count = 0
	for t in Db.talents:
		if _branch_index(t.get("branch", 0)) == branch_idx and _node_positions.has(t["id"]):
			sum += _node_positions[t["id"]]
			count += 1
	if count > 0:
		_target_pan = -(sum / float(count)) * _zoom * 0.72
		_has_target_pan = true


func reset_confirmation() -> void:
	_confirm_respec = false
	if _respec_btn != null:
		_respec_btn.text = "Сбросить (3 осколка кристалла)"
		_respec_btn.remove_theme_stylebox_override("normal")


func _on_add_attr(attr_key: String) -> void:
	reset_confirmation()
	client.request("stat", {"attr": attr_key})


func _on_pick_spec(spec_key: String) -> void:
	reset_confirmation()
	client.request("spec", {"spec": spec_key})


func _on_respec_pressed() -> void:
	if not _confirm_respec:
		_confirm_respec = true
		_respec_btn.text = "Подтвердить сброс? (нажмите ещё раз)"
		_respec_btn.add_theme_stylebox_override("normal", UiTheme.box(Color(0.45, 0.14, 0.18), Color(1.0, 0.45, 0.45), 2))
		return
	reset_confirmation()
	client.request("respec", {})


func _talent_kind(talent: Dictionary) -> String:
	if talent.has("kind"):
		return str(talent["kind"])
	var tier = int(talent.get("tier", 0))
	if tier >= 3:
		return "keystone"
	if tier == 2:
		return "major"
	return "minor"


func _node_radius(kind: String) -> float:
	match kind:
		"keystone":
			return 32.0
		"major":
			return 25.0
		_:
			return 20.0


func _talent_parents(talent: Dictionary) -> Array:
	if talent.has("requires") and talent["requires"] is Array:
		return talent["requires"]
	var tier = int(talent.get("tier", 0))
	if tier <= 0:
		return []
	var out: Array = []
	var br = _branch_index(talent.get("branch", 0))
	for other in Db.talents:
		if _branch_index(other.get("branch", 0)) == br and int(other.get("tier", 0)) == tier - 1:
			out.append(other["id"])
	return out


func _world_to_screen(pt: Vector2) -> Vector2:
	return _canvas.size * 0.5 + _pan + pt * _zoom


func _screen_to_world(pt: Vector2) -> Vector2:
	return (pt - _canvas.size * 0.5 - _pan) / _zoom


func _hit_test(local_pos: Vector2) -> String:
	var best_id = ""
	var best_d = INF
	for t in Db.talents:
		var id = str(t["id"])
		if not _node_positions.has(id):
			continue
		var center = _world_to_screen(_node_positions[id])
		var r = _node_radius(_talent_kind(t)) * _zoom + 4.0
		var d = local_pos.distance_to(center)
		if d <= r and d < best_d:
			best_d = d
			best_id = id
	return best_id


func _on_canvas_exit() -> void:
	_hovered_id = ""
	_dragging = false


func _on_canvas_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP and event.pressed:
			_apply_zoom(1.12, event.position)
			_canvas.accept_event()
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN and event.pressed:
			_apply_zoom(1.0 / 1.12, event.position)
			_canvas.accept_event()
		elif event.button_index == MOUSE_BUTTON_LEFT:
			if event.pressed:
				_dragging = true
				_drag_start = event.position
				_drag_moved = false
				_has_target_pan = false
			else:
				var was_click = _dragging and not _drag_moved
				_dragging = false
				if was_click:
					var hit = _hit_test(event.position)
					if hit != "":
						_try_learn(hit)
			_canvas.accept_event()
	elif event is InputEventMouseMotion:
		_mouse_local = event.position
		if _dragging:
			_pan += event.relative
			if event.position.distance_to(_drag_start) > 6.0:
				_drag_moved = true
		_hovered_id = _hit_test(event.position)


func _apply_zoom(factor: float, pivot: Vector2) -> void:
	var old_world = _screen_to_world(pivot)
	_zoom = clampf(_zoom * factor, 0.6, 1.8)
	_pan = pivot - _canvas.size * 0.5 - old_world * _zoom
	_has_target_pan = false
	_zoom_lbl.text = "%d%%" % int(round(_zoom * 100.0))


func _try_learn(talent_id: String) -> void:
	if not _talent_by_id.has(talent_id):
		return
	var talent = _talent_by_id[talent_id]
	var reason = Progression.blocked(client.level, client.talents, talent)
	if reason != "":
		return
	reset_confirmation()
	var br = _branch_index(talent.get("branch", 0))
	_pulses.append({"pos": _node_positions[talent_id], "color": BRANCH_COLORS[br], "t": 0.0, "dur": 0.55})
	client.request("talent", {"id": talent_id})


func _process(delta: float) -> void:
	if not visible:
		return
	_time += delta
	if _has_target_pan:
		_pan = _pan.lerp(_target_pan, clampf(delta * 9.0, 0.0, 1.0))
		if _pan.distance_to(_target_pan) < 0.8:
			_pan = _target_pan
			_has_target_pan = false
	var kept: Array = []
	for p in _pulses:
		p["t"] += delta
		if p["t"] < p["dur"]:
			kept.append(p)
	_pulses = kept
	_canvas.queue_redraw()


func _draw_xp_bar() -> void:
	var rect = Rect2(Vector2.ZERO, _xp_bar.size)
	var needed = Progression.xp_needed(client.level)
	var part = 1.0 if client.level >= Progression.MAX_LEVEL else clampf(float(client.xp) / float(maxi(1, needed)), 0.0, 1.0)
	_xp_bar.draw_rect(rect, Color("#0a0812"))
	_xp_bar.draw_rect(Rect2(Vector2.ZERO, Vector2(rect.size.x * part, rect.size.y)), Color("#d9a455"))
	_xp_bar.draw_rect(rect, Color("#8b6b43"), false, 1.0)
	var font = _xp_bar.get_theme_default_font()
	var text = "MAX" if client.level >= Progression.MAX_LEVEL else "XP %d / %d" % [client.xp, needed]
	_xp_bar.draw_string_outline(font, Vector2(0, 13), text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 11, 3, Color.BLACK)
	_xp_bar.draw_string(font, Vector2(0, 13), text, HORIZONTAL_ALIGNMENT_CENTER, rect.size.x, 11, Color.WHITE)


func _draw_polygon_shape(center: Vector2, radius: float, sides: int, angle_offset: float, fill: Color, edge: Color, edge_w: float) -> void:
	var pts = PackedVector2Array()
	for i in sides:
		var a = angle_offset + TAU * float(i) / float(sides)
		pts.append(center + Vector2.from_angle(a) * radius)
	_canvas.draw_colored_polygon(pts, fill)
	pts.append(pts[0])
	_canvas.draw_polyline(pts, edge, edge_w)


func _draw_star_shape(center: Vector2, outer_r: float, inner_r: float, points: int, fill: Color, edge: Color, edge_w: float) -> void:
	var pts = PackedVector2Array()
	for i in points * 2:
		var a = -PI * 0.5 + TAU * float(i) / float(points * 2)
		var r = outer_r if i % 2 == 0 else inner_r
		pts.append(center + Vector2.from_angle(a) * r)
	_canvas.draw_colored_polygon(pts, fill)
	pts.append(pts[0])
	_canvas.draw_polyline(pts, edge, edge_w)


func _draw_tree() -> void:
	if _node_positions.size() != Db.talents.size():
		_layout_nodes()
	var font = _canvas.get_theme_default_font()
	var core_pos = _world_to_screen(Vector2.ZERO)

	# Фоновая каменная сетка и кольца
	for r in [92.0, 170.0, 248.0, 326.0]:
		_canvas.draw_arc(core_pos, r * _zoom, 0.0, TAU, 48, Color(0.55, 0.44, 0.3, 0.14), 1.0)
	for br in BRANCH_ANGLES.size():
		var dir = Vector2.from_angle(BRANCH_ANGLES[br])
		_canvas.draw_line(core_pos, core_pos + dir * 360.0 * _zoom, Color(BRANCH_COLORS[br], 0.12), 1.5)

	# Линии связей
	var pulse = 0.5 + 0.5 * sin(_time * 4.2)
	for t in Db.talents:
		var id = str(t["id"])
		if not _node_positions.has(id):
			continue
		var dst = _world_to_screen(_node_positions[id])
		var br = _branch_index(t.get("branch", 0))
		var bcol: Color = BRANCH_COLORS[br]
		var rank = int(client.talents.get(id, 0))
		var avail = Progression.blocked(client.level, client.talents, t) == ""
		var parents = _talent_parents(t)
		if parents.is_empty():
			var learned = rank > 0
			if learned:
				_canvas.draw_line(core_pos, dst, Color(bcol, 0.35), 6.0 * _zoom)
				_canvas.draw_line(core_pos, dst, bcol.lightened(0.25), 2.5 * _zoom)
			elif avail:
				_canvas.draw_line(core_pos, dst, Color(bcol, 0.35 + 0.45 * pulse), 2.5 * _zoom)
			else:
				_canvas.draw_line(core_pos, dst, Color(0.3, 0.27, 0.36, 0.5), 1.5 * _zoom)
		else:
			for pid in parents:
				if not _node_positions.has(pid):
					continue
				var src = _world_to_screen(_node_positions[pid])
				var p_learned = int(client.talents.get(pid, 0)) > 0
				if rank > 0 and p_learned:
					_canvas.draw_line(src, dst, Color(bcol, 0.35), 6.0 * _zoom)
					_canvas.draw_line(src, dst, bcol.lightened(0.25), 2.5 * _zoom)
				elif avail:
					_canvas.draw_line(src, dst, Color(bcol, 0.35 + 0.45 * pulse), 2.5 * _zoom)
				else:
					_canvas.draw_line(src, dst, Color(0.3, 0.27, 0.36, 0.5), 1.5 * _zoom)

	# Центральное Древнее Кристальное Ядро
	var core_r = 26.0 * _zoom
	var aura = 0.5 + 0.5 * sin(_time * 2.8)
	_canvas.draw_circle(core_pos, core_r * (1.45 + 0.18 * aura), Color(0.35, 0.82, 1.0, 0.12 + 0.08 * aura))
	_canvas.draw_circle(core_pos, core_r * (1.18 + 0.1 * aura), Color(0.95, 0.78, 0.38, 0.2))
	_draw_polygon_shape(core_pos, core_r, 6, -PI * 0.5, Color("#1a3448"), Color("#6fd8ff"), 2.5)
	_draw_polygon_shape(core_pos, core_r * 0.55, 6, 0.0, Color("#7ae8ff"), Color("#fff0b5"), 1.5)
	_canvas.draw_string_outline(font, core_pos + Vector2(-36, core_r + 14), "ЯДРО", HORIZONTAL_ALIGNMENT_CENTER, 72, 11, 3, Color.BLACK)
	_canvas.draw_string(font, core_pos + Vector2(-36, core_r + 14), "ЯДРО", HORIZONTAL_ALIGNMENT_CENTER, 72, 11, Color(0.75, 0.94, 1.0))

	# Узлы талантов
	for t in Db.talents:
		var id = str(t["id"])
		if not _node_positions.has(id):
			continue
		var center = _world_to_screen(_node_positions[id])
		var br = _branch_index(t.get("branch", 0))
		var bcol: Color = BRANCH_COLORS[br]
		var kind = _talent_kind(t)
		var r = _node_radius(kind) * _zoom
		var rank = int(client.talents.get(id, 0))
		var max_r = int(t.get("max_rank", Progression.MAX_RANK))
		var maxed = rank >= max_r
		var reason = Progression.blocked(client.level, client.talents, t)
		var avail = reason == ""
		var hovered = id == _hovered_id

		var fill = Color("#181523")
		var edge = Color("#4a4259")
		if maxed:
			fill = bcol.darkened(0.45)
			edge = Color("#f5c85c")
		elif rank > 0:
			fill = bcol.darkened(0.6)
			edge = bcol.lightened(0.15)
		elif avail:
			fill = bcol.darkened(0.74)
			edge = Color(bcol, 0.65 + 0.35 * pulse)

		if kind == "keystone":
			var kaura = 0.5 + 0.5 * sin(_time * 3.4)
			var aura_col = Color("#f5c85c") if (maxed or rank > 0) else bcol
			_canvas.draw_circle(center, r * (1.28 + 0.1 * kaura), Color(aura_col, 0.18 if (maxed or avail) else 0.06))
			_draw_star_shape(center, r, r * 0.72, 8, fill, edge, 2.5 if not hovered else 3.5)
		elif kind == "major":
			_draw_polygon_shape(center, r, 6, -PI * 0.5, fill, edge, 2.2 if not hovered else 3.2)
		else:
			_canvas.draw_circle(center, r, fill)
			_canvas.draw_arc(center, r, 0.0, TAU, 28, edge, 2.0 if not hovered else 3.0)

		if hovered:
			_canvas.draw_arc(center, r + 4.0, 0.0, TAU, 32, Color(1.0, 0.95, 0.8, 0.9), 1.5)

		var badge = "%d/%d" % [rank, max_r]
		var fsize = maxi(10, int(round(12.0 * _zoom)))
		_canvas.draw_string_outline(font, center + Vector2(-24, fsize * 0.35), badge, HORIZONTAL_ALIGNMENT_CENTER, 48, fsize, 3, Color.BLACK)
		_canvas.draw_string(font, center + Vector2(-24, fsize * 0.35), badge, HORIZONTAL_ALIGNMENT_CENTER, 48, fsize, Color.WHITE if (rank > 0 or avail) else Color(0.65, 0.62, 0.72))

		if _zoom >= 0.8:
			var nsize = maxi(9, int(round(10.5 * _zoom)))
			var ntxt = str(t.get("name", ""))
			_canvas.draw_string_outline(font, center + Vector2(-56, r + nsize + 2), ntxt, HORIZONTAL_ALIGNMENT_CENTER, 112, nsize, 3, Color.BLACK)
			_canvas.draw_string(font, center + Vector2(-56, r + nsize + 2), ntxt, HORIZONTAL_ALIGNMENT_CENTER, 112, nsize, Color(0.95, 0.93, 0.98) if (rank > 0 or avail) else Color(0.6, 0.58, 0.68))

	# Анимация пульсации при изучении узла
	for p in _pulses:
		var prog = clampf(p["t"] / p["dur"], 0.0, 1.0)
		var c = _world_to_screen(p["pos"])
		var pr = (18.0 + 48.0 * prog) * _zoom
		var col: Color = p["color"]
		_canvas.draw_arc(c, pr, 0.0, TAU, 36, Color(col.lightened(0.35), 1.0 - prog), 3.5 * (1.0 - prog * 0.5))

	# Всплывающая подсказка узла
	if _hovered_id != "" and _talent_by_id.has(_hovered_id):
		_draw_hover_tooltip(font, _talent_by_id[_hovered_id])


func _draw_hover_tooltip(font: Font, t: Dictionary) -> void:
	var id = str(t["id"])
	var br = _branch_index(t.get("branch", 0))
	var bcol: Color = BRANCH_COLORS[br]
	var rank = int(client.talents.get(id, 0))
	var max_r = int(t.get("max_rank", Progression.MAX_RANK))
	var reason = Progression.blocked(client.level, client.talents, t)
	var status = "Изучено" if rank >= max_r else ("Доступно (клик — изучить)" if reason == "" else "Заблокировано")
	var scol = Color("#f5c85c") if rank >= max_r else (Color("#6ef08c") if reason == "" else Color("#f06c6c"))
	var kind_ru = {"minor": "Малый", "major": "Крупный", "keystone": "Ключевой"}.get(_talent_kind(t), "Талант")
	var lines = [
		[str(t.get("name", "")), bcol.lightened(0.2), 14],
		["%s  •  %s  •  Ранг %d/%d" % [Progression.BRANCHES[br], kind_ru, rank, max_r], Color(0.8, 0.78, 0.88), 11],
		[str(t.get("desc", "")), Color.WHITE, 12],
		[status, scol, 12],
	]
	if reason != "" and rank < max_r:
		lines.append([reason, Color(0.95, 0.62, 0.55), 11])
	var parents = _talent_parents(t)
	if not parents.is_empty():
		var req_names = []
		for pid in parents:
			req_names.append(str(_talent_by_id[pid].get("name", pid)) if _talent_by_id.has(pid) else str(pid))
		lines.append(["Требует: " + ", ".join(req_names), Color(0.75, 0.72, 0.82), 11])

	var box_w = 270.0
	var box_h = 16.0 + lines.size() * 18.0
	var pos = _mouse_local + Vector2(16, 16)
	if pos.x + box_w > _canvas.size.x - 6.0:
		pos.x = _mouse_local.x - box_w - 14.0
	if pos.y + box_h > _canvas.size.y - 6.0:
		pos.y = _canvas.size.y - box_h - 6.0
	pos.x = maxf(6.0, pos.x)
	pos.y = maxf(6.0, pos.y)

	var rect = Rect2(pos, Vector2(box_w, box_h))
	_canvas.draw_rect(rect, Color(0.06, 0.05, 0.1, 0.96))
	_canvas.draw_rect(rect, bcol, false, 2.0)
	var y = pos.y + 18.0
	for row in lines:
		_canvas.draw_string(font, Vector2(pos.x + 10.0, y), row[0], HORIZONTAL_ALIGNMENT_LEFT, box_w - 20.0, row[2], row[1])
		y += 18.0


func refresh() -> void:
	var t_pts = Progression.free_points(client.level, client.talents)
	var raw_attrs = client.get("attrs")
	var attrs: Dictionary = raw_attrs if raw_attrs is Dictionary else {}
	var raw_stat_pts = client.get("stat_pts")
	var a_pts: int = int(raw_stat_pts) if (raw_stat_pts is int or raw_stat_pts is float) else Progression.free_attr_points(client.level, attrs)

	_level_lbl.text = "Уровень %d" % client.level
	_pts_lbl.text = "Таланты: %d   |   Атрибуты: %d" % [t_pts, a_pts]
	_xp_bar.queue_redraw()

	for meta in ATTRS:
		var key: String = meta[0]
		_attr_labels[key].text = "%s: %d" % [meta[1], int(attrs.get(key, 0))]
		_attr_buttons[key].disabled = a_pts <= 0

	var raw_spec = client.get("spec")
	var cur_spec: String = str(raw_spec) if raw_spec is String else ""
	_tmp_inv.from_data(client.inv)
	var shards = _tmp_inv.count(Progression.RESPEC_ITEM)
	var active_style = UiTheme.box(Color("#36261d"), Color("#f5c85c"), 2)
	for key in SPEC_ORDER:
		var btn: Button = _spec_buttons[key]
		if cur_spec == key:
			btn.disabled = true
			btn.add_theme_stylebox_override("disabled", active_style)
		else:
			btn.remove_theme_stylebox_override("disabled")
			var cost = Progression.respec_cost(cur_spec, key)
			btn.disabled = cur_spec != "" and shards < cost

	_refresh_live_stats(attrs, cur_spec)
	_canvas.queue_redraw()


func _refresh_live_stats(attrs: Dictionary, cur_spec: String) -> void:
	var me: Dictionary = client.me if client.me is Dictionary else {}
	var hero_key = str(me.get("hero", "scout"))
	if not Db.HEROES.has(hero_key):
		hero_key = "scout"
	_tmp_equip.from_data(client.equip)
	_tmp_inv.from_data(client.inv)
	var sim_p = {
		"hero": hero_key,
		"level": client.level,
		"equip": _tmp_equip,
		"inv": _tmp_inv,
		"sel": client.sel,
		"attrs": attrs,
		"talents": client.talents,
		"spec": cur_spec,
	}
	var st = Combat.compute_stats(sim_p)
	var base_spd = float(Db.HEROES[hero_key]["speed"]) * float(st["move_spd"])
	var dmg_red = int(round(100.0 * float(st["armor"]) / (50.0 + float(st["armor"]))))
	var spec_name = str(Progression.SPECS.get(cur_spec, {}).get("name", "—"))
	var lines = [
		"[color=#d9a455]Специализация:[/color] %s" % spec_name,
		"[color=#f07078]Здоровье:[/color] %d  ([color=#80e090]+%.1f/с[/color])" % [int(round(st["max_hp"])), float(st["regen"])],
		"[color=#6ca4ff]Мана:[/color] %d  ([color=#8cc4ff]+%.1f/с[/color])" % [int(round(st["max_mana"])), float(st["mana_regen"])],
		"[color=#e8c45a]Выносливость:[/color] %d  (укл. %d)" % [int(round(st["max_stamina"])), int(round(st["dodge_cost"]))],
		"[color=#e05a47]Ближний бой:[/color] ×%.2f   [color=#4ecf72]Дальний:[/color] ×%.2f" % [float(st["melee"]), float(st["ranged"])],
		"[color=#6b8cff]Магия:[/color] ×%.2f   [color=#7fd8ff]Стихии:[/color] ×%.2f" % [float(st["magic"]), float(st["elem_dmg"])],
		"[color=#f5c85c]Крит:[/color] %d%%  (множ. ×%.2f)" % [int(round(float(st["crit"]) * 100.0)), float(st["crit_mult"])],
		"[color=#c4c0d4]Броня:[/color] %d  (-%d%% урона)   Блок: %d%%" % [int(round(st["armor"])), dmg_red, int(round(float(st["block"]) * 100.0))],
		"[color=#a8e0b8]Скор. атаки:[/color] ×%.2f   Бег: %d" % [float(st["atk_spd"]), int(round(base_spd))],
		"[color=#b5a8cc]Сопротивления:[/color] физ. %d%% | блок %d%%" % [dmg_red, int(round(float(st["block"]) * 100.0))],
	]
	_stats_rtl.text = "\n".join(lines)
