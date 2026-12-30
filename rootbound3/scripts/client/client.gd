extends Node2D
## Клиент: зеркало состояния сервера, ввод и предсказание движения своего героя.

const World = preload("res://scripts/world/world.gd")
const Renderer = preload("res://scripts/client/renderer.gd")
const Lighting = preload("res://scripts/client/lighting.gd")
const Overlay = preload("res://scripts/client/overlay.gd")
const Hud = preload("res://scripts/ui/hud.gd")
const Audio = preload("res://scripts/client/audio.gd")

const ZOOM = 3.0

var game = null
var world = null
var hud = null
var audio = null
var shake: float = 0.0
var camera: Camera2D
var my_id: int = 1
var pos: Vector2 = Vector2.ZERO
var spawn_point: Vector2 = Vector2.ZERO
var arena_point: Vector2 = Vector2.ZERO
var sel: int = 0
var time: float = 0.0
var me: Dictionary = {}
var players: Dictionary = {}
var enemies: Dictionary = {}
var shots: Array = []
var drops: Array = []
var boss: Dictionary = {}
var hazards: Array = []
var effects: Array = []
var flags: Dictionary = {}
var inv: Array = []
var equip: Array = []
var chest: int = -1
var chest_items: Array = []
var level: int = 1
var xp: int = 0
var talents: Dictionary = {}
var attrs: Dictionary = {}
var stat_pts: int = 0
var spec: String = ""
var ab_cd: Array = [0.0, 0.0]
var ab_max: Array = [0.0, 0.0]
var dodge_cd: float = 0.0
var explored: PackedByteArray = PackedByteArray()

var _lmb: bool = false
var _rmb: bool = false
var _dodge_left: float = 0.0
var _dodge_cd: float = 0.0
var _dodge_dir: Vector2 = Vector2.ZERO
var _send_left: float = 0.0
var _last_move: Vector2 = Vector2.DOWN


func _ready() -> void:
	my_id = multiplayer.get_unique_id()
	camera = Camera2D.new()
	camera.zoom = Vector2(ZOOM, ZOOM)
	add_child(camera)
	camera.make_current()
	var renderer = Renderer.new()
	renderer.client = self
	add_child(renderer)
	var lighting = Lighting.new()
	lighting.client = self
	lighting.z_index = 10
	add_child(lighting)
	var overlay = Overlay.new()
	overlay.client = self
	overlay.z_index = 20
	add_child(overlay)
	audio = Audio.new()
	add_child(audio)
	hud = Hud.new()
	hud.client = self
	add_child(hud)


func request(kind: String, data: Dictionary = {}) -> void:
	game.to_server(kind, data)


# ---------------- сообщения сервера ----------------

func handle(kind: String, data: Dictionary) -> void:
	match kind:
		"welcome":
			# Сначала проверяем все поля, и только потом меняем состояние клиента.
			var raw_explored = data.get("explored")
			if typeof(raw_explored) != TYPE_PACKED_BYTE_ARRAY:
				return
			var packed: PackedByteArray = raw_explored
			var new_explored: PackedByteArray = packed.decompress(World.W * World.H, FileAccess.COMPRESSION_DEFLATE)
			if new_explored.size() != World.W * World.H:
				return
			var new_world = World.new()
			if not new_world.deserialize(data):
				return
			var raw_pos = data.get("pos")
			var raw_spawn = data.get("spawn")
			var raw_arena = data.get("arena")
			var raw_flags = data.get("flags")
			if typeof(raw_pos) != TYPE_VECTOR2 or typeof(raw_spawn) != TYPE_VECTOR2 or typeof(raw_arena) != TYPE_VECTOR2:
				return
			if not raw_flags is Dictionary:
				return
			var new_pos: Vector2 = raw_pos
			var new_spawn: Vector2 = raw_spawn
			var new_arena: Vector2 = raw_arena
			if not new_pos.is_finite() or not new_spawn.is_finite() or not new_arena.is_finite():
				return
			var new_flags: Dictionary = raw_flags
			world = new_world
			explored = new_explored
			pos = new_pos
			spawn_point = new_spawn
			arena_point = new_arena
			flags = new_flags
			camera.position = pos
		"self":
			if data.get("inv") is Array:
				inv = data["inv"]
			if data.get("equip") is Array:
				equip = data["equip"]
			var new_chest = int(data.get("chest", -1))
			var opened = new_chest >= 0 and new_chest != chest
			chest = new_chest
			if data.get("chest_items") is Array:
				chest_items = data["chest_items"]
			level = int(data.get("level", level))
			xp = int(data.get("xp", xp))
			if data.get("talents") is Dictionary:
				talents = data["talents"]
			if data.get("attrs") is Dictionary:
				attrs = data["attrs"]
			stat_pts = int(data.get("stat_pts", stat_pts))
			if data.get("spec") is String:
				spec = data["spec"]
			if data.get("ab_cd") is Array and data["ab_cd"].size() >= 2:
				ab_cd = [float(data["ab_cd"][0]), float(data["ab_cd"][1])]
			if data.get("ab_max") is Array and data["ab_max"].size() >= 2:
				ab_max = [float(data["ab_max"][0]), float(data["ab_max"][1])]
			if opened:
				hud.open_inventory()
			hud.refresh()
		"tiles":
			if world == null:
				return
			var list = data.get("list")
			if not list is Array:
				return
			var total = World.W * World.H
			# Новые тайлы приходят только для исследованной области — отмечаем её на клиенте.
			for entry in list:
				if not entry is Array or entry.size() < 3:
					continue
				var raw_idx = entry[0]
				var raw_floor = entry[1]
				var raw_block = entry[2]
				if typeof(raw_idx) != TYPE_INT and typeof(raw_idx) != TYPE_FLOAT:
					continue
				if typeof(raw_floor) != TYPE_INT and typeof(raw_floor) != TYPE_FLOAT:
					continue
				if typeof(raw_block) != TYPE_INT and typeof(raw_block) != TYPE_FLOAT:
					continue
				var idx_value = float(raw_idx)
				if not is_finite(idx_value) or idx_value < 0.0 or idx_value >= float(total):
					continue
				var floor_id = int(float(raw_floor))
				var block_id = int(float(raw_block))
				if floor_id < 0 or floor_id >= Db.floors.size() or block_id < 0 or block_id >= Db.blocks.size():
					continue
				var idx = int(idx_value)
				world.floor_t[idx] = floor_id
				world.block_t[idx] = block_id
				if explored.size() == total:
					explored[idx] = 1
			if hud != null and hud.map_window != null and hud.map_window.has_method("mark_dirty"):
				hud.map_window.mark_dirty()
		"hazard":
			hazards.append(data)
		"clear_hazards":
			hazards.clear()
		"fx":
			_add_fx(data)
		"msg":
			hud.add_message(data["text"])
		"flags":
			flags = data["flags"]
			hud.refresh()
		"correct":
			var corr = data.get("pos")
			if typeof(corr) == TYPE_VECTOR2 and corr.is_finite():
				pos = corr
		"reject":
			game.request_leave(str(data.get("reason", "Соединение разорвано.")))


func apply_snapshot(data: Dictionary) -> void:
	if world == null:
		return
	if not (data.get("players") is Array and data.get("enemies") is Array and data.get("shots") is Array and data.get("drops") is Array and data.get("boss") is Dictionary):
		return
	var present = {}
	for entry in data["players"]:
		if not entry is Dictionary or not entry.has("id") or typeof(entry.get("pos")) != TYPE_VECTOR2:
			continue
		var id = entry["id"]
		present[id] = true
		entry["draw"] = entry["pos"]
		entry["walk"] = 0.0
		if players.has(id):
			var old = players[id]
			entry["draw"] = old["draw"]
			entry["walk"] = 0.2 if old["pos"].distance_to(entry["pos"]) > 0.4 else old["walk"]
		players[id] = entry
	for id in players.keys():
		if not present.has(id):
			players.erase(id)
	var health_before = me.get("hp", 0.0)
	me = players.get(my_id, {})
	if not me.is_empty() and me.get("ab_cd") is Array and me["ab_cd"].size() >= 2:
		ab_cd = [float(me["ab_cd"][0]), float(me["ab_cd"][1])]
	# Порог отсекает медленный урон от яда и кровотечения.
	if not me.is_empty() and health_before - me["hp"] > 1.5:
		audio.play("hurt")
		shake = maxf(shake, 2.5)
	var alive = {}
	for row in data["enemies"]:
		if not row is Array or row.size() < 5:
			continue
		var id = row[0]
		var draw_at = row[2]
		if enemies.has(id):
			draw_at = enemies[id]["draw"]
		alive[id] = {"type": row[1], "pos": row[2], "hp": row[3], "flash": row[4], "draw": draw_at}
	enemies = alive
	shots = []
	for row in data["shots"]:
		if row is Array and row.size() >= 3:
			shots.append({"pos": row[0], "vel": row[1], "kind": row[2]})
	drops = data["drops"]
	boss = data["boss"]


# ---------------- эффекты ----------------

func _add_fx(data: Dictionary) -> void:
	var at = data["pos"]
	var distance = at.distance_to(pos)
	match data["kind"]:
		"sfx":
			audio.play(data["name"], distance)
			if data["name"] == "roar":
				shake = maxf(shake, 4.0)
		"levelup":
			audio.play("levelup", distance)
			_particles(at, Color(1.0, 0.85, 0.3), 36, 60.0)
		"text":
			var start = at + Vector2(randf_range(-4.0, 4.0), -10.0)
			effects.append({"kind": "text", "pos": start, "vel": Vector2(0, -16), "t": 0.8, "text": data["text"], "color": data.get("color", Color.WHITE)})
		"hit":
			audio.play("hit", distance)
			_particles(at, Color(0.75, 0.68, 0.6), 6, 40.0)
		"break":
			audio.play("break", distance)
			_particles(at, Color(0.8, 0.7, 0.5), 16, 70.0)
		"swing":
			audio.play("swing", distance)
			effects.append({"kind": "swing", "pos": at, "vel": Vector2.ZERO, "t": 0.14, "dir": data["dir"], "reach": data["reach"], "arc": data["arc"]})


func _particles(at: Vector2, color: Color, amount: int, speed: float) -> void:
	for i in amount:
		var vel = Vector2.from_angle(randf() * TAU) * randf_range(speed * 0.3, speed)
		effects.append({"kind": "dot", "pos": at, "vel": vel, "t": randf_range(0.2, 0.5), "color": color})


func _burst(h: Dictionary) -> void:
	var distance = h["a"].distance_to(pos)
	audio.play("slam", distance)
	if distance < 160.0:
		shake = maxf(shake, 3.5)
	if h["shape"] == "circle":
		_particles(h["a"], Color(0.9, 0.45, 0.25), 24, h["r"] * 2.5)
	else:
		for i in 14:
			_particles(h["a"].lerp(h["b"], i / 13.0), Color(0.65, 0.4, 0.2), 3, 40.0)


# ---------------- кадр ----------------

func view_rect() -> Rect2:
	var z = camera.zoom.x if camera != null and camera.zoom.x > 0.0 else ZOOM
	var area = get_viewport_rect().size / z
	return Rect2(camera.position - area * 0.5, area)


func _process(delta: float) -> void:
	if world == null:
		return
	time += delta
	for i in 2:
		if i < ab_cd.size():
			ab_cd[i] = maxf(0.0, float(ab_cd[i]) - delta)
	dodge_cd = maxf(0.0, _dodge_cd)
	var blend = 1.0 - exp(-18.0 * delta)
	for id in players:
		var p = players[id]
		p["walk"] = maxf(0.0, p["walk"] - delta)
		if id == my_id:
			p["draw"] = pos
		else:
			p["draw"] = p["draw"].lerp(p["pos"], blend)
	for e in enemies.values():
		e["draw"] = e["draw"].lerp(e["pos"], blend)
	for s in shots:
		s["pos"] += s["vel"] * delta
	for h in hazards.duplicate():
		h["t"] -= delta
		if h["t"] <= 0.0:
			if h["dmg"] > 0.0:
				_burst(h)
			hazards.erase(h)
	for f in effects:
		f["t"] -= delta
		f["pos"] += f["vel"] * delta
	effects = effects.filter(func(f): return f["t"] > 0.0)
	var z = camera.zoom.x if camera != null and camera.zoom.x > 0.0 else ZOOM
	camera.position = (pos * z).round() / z
	shake = maxf(0.0, shake - 14.0 * delta)
	camera.offset = Vector2(randf_range(-shake, shake), randf_range(-shake, shake))


func _move_input() -> Vector2:
	var dir = Vector2.ZERO
	if Input.is_physical_key_pressed(KEY_A) or Input.is_physical_key_pressed(KEY_LEFT):
		dir.x -= 1.0
	if Input.is_physical_key_pressed(KEY_D) or Input.is_physical_key_pressed(KEY_RIGHT):
		dir.x += 1.0
	if Input.is_physical_key_pressed(KEY_W) or Input.is_physical_key_pressed(KEY_UP):
		dir.y -= 1.0
	if Input.is_physical_key_pressed(KEY_S) or Input.is_physical_key_pressed(KEY_DOWN):
		dir.y += 1.0
	return dir.normalized()


func _has_shield() -> bool:
	for s in equip:
		if s != null and Db.item(s["id"]).has("block"):
			return true
	return false


func _physics_process(delta: float) -> void:
	if world == null or me.is_empty():
		return
	_dodge_left -= delta
	_dodge_cd -= delta
	var dir = _move_input()
	if dir != Vector2.ZERO:
		_last_move = dir
	if not me["downed"]:
		var speed = Db.HEROES[me["hero"]]["speed"] * float(me.get("move_spd", 1.0))
		if _rmb and _has_shield():
			speed *= 0.45
		if me["effects"].has("slow"):
			speed *= 0.6
		var ft = World.tile_of(pos)
		var fdef = Db.floors[world.get_floor(ft.x, ft.y)]
		if fdef.has("slow"):
			speed *= float(fdef["slow"])
		if _dodge_left > 0.0:
			pos = world.move_box(pos, _dodge_dir * 230.0 * delta, 5.0)
		else:
			pos = world.move_box(pos, dir * speed * delta, 5.0)
	_send_left -= delta
	if _send_left <= 0.0:
		_send_left = 0.03
		_lmb = _lmb and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)
		_rmb = _rmb and Input.is_mouse_button_pressed(MOUSE_BUTTON_RIGHT)
		game.send_input({
			"pos": pos, "target": get_global_mouse_position(), "sel": sel,
			"use": _lmb, "block": _rmb, "revive": Input.is_physical_key_pressed(KEY_E),
		})


# ---------------- ввод ----------------

func _modal_open() -> bool:
	if hud == null:
		return false
	return hud.inventory_window.visible or hud.talent_window.visible or hud.map_window.visible or hud.journal.visible or hud.pause.visible or (hud.get("settings_window") != null and hud.settings_window.visible)


func _unhandled_input(event: InputEvent) -> void:
	if world == null:
		return
	if event is InputEventMouseButton and event.pressed:
		if _modal_open():
			return
		if event.button_index == MOUSE_BUTTON_LEFT:
			_lmb = true
			request("use", {"target": get_global_mouse_position(), "sel": sel})
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			var tile = World.tile_of(get_global_mouse_position())
			if _can_interact(tile):
				request("interact", {"tile": tile})
			else:
				_rmb = true
		elif event.button_index == MOUSE_BUTTON_WHEEL_UP:
			sel = posmod(sel - 1, 10)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			sel = posmod(sel + 1, 10)
	elif event is InputEventKey and event.pressed and not event.echo:
		_key(event.physical_keycode)


func _key(code: int) -> void:
	if code == KEY_ESCAPE:
		hud.escape()
		return
	if _modal_open():
		if code == KEY_TAB or code == KEY_I:
			hud.toggle_inventory()
		elif code == KEY_M:
			hud.toggle_map()
		elif code == KEY_K:
			hud.toggle_talents()
		elif code == KEY_J:
			hud.toggle_journal()
		return
	if code >= KEY_1 and code <= KEY_9:
		sel = code - KEY_1
		return
	match code:
		KEY_0:
			sel = 9
		KEY_SPACE:
			_dodge()
		KEY_R:
			request("ability", {"slot": 0})
		KEY_F:
			request("ability", {"slot": 1})
		KEY_E:
			_interact_nearest()
		KEY_TAB, KEY_I:
			hud.toggle_inventory()
		KEY_M:
			hud.toggle_map()
		KEY_K:
			hud.toggle_talents()
		KEY_J:
			hud.toggle_journal()
		KEY_Q:
			request("drop", {"src": ["inv", sel]})


func _can_interact(tile: Vector2i) -> bool:
	if not world.block_def(tile.x, tile.y).has("interact"):
		return false
	return World.center_of(tile.x, tile.y).distance_to(pos) <= 50.0


func _interact_nearest() -> void:
	var here = World.tile_of(pos)
	var mouse = get_global_mouse_position()
	var best = null
	var best_d = INF
	for y in range(here.y - 3, here.y + 4):
		for x in range(here.x - 3, here.x + 4):
			var tile = Vector2i(x, y)
			if _can_interact(tile):
				var d = World.center_of(x, y).distance_to(mouse)
				if d < best_d:
					best = tile
					best_d = d
	if best != null:
		request("interact", {"tile": best})


func _dodge() -> void:
	if me.is_empty() or me["downed"] or _dodge_cd > 0.0 or me["stamina"] < me["dodge_cost"]:
		return
	var dir = _move_input()
	_dodge_dir = dir if dir != Vector2.ZERO else _last_move
	_dodge_left = 0.18
	_dodge_cd = 0.55
	request("dodge")


func hint_text() -> String:
	if world == null or me.is_empty():
		return ""
	for id in players:
		if id != my_id and players[id]["downed"] and players[id]["pos"].distance_to(pos) < 28.0:
			return "Держите E — поднять союзника"
	var tile = World.tile_of(get_global_mouse_position())
	if _can_interact(tile):
		match world.block_def(tile.x, tile.y)["interact"]:
			"door":
				return "E / ПКМ — дверь"
			"chest":
				return "E / ПКМ — открыть сундук"
			"altar":
				return "E / ПКМ — алтарь (нужен тотем в руке)"
	return ""
