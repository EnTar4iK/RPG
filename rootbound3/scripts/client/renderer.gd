extends Node2D
## Отрисовка тайлов и существ — всего, на что действует освещение.

const World = preload("res://scripts/world/world.gd")

var client = null
var _floor_regions: Array = []
var _block_regions: Array = []
var _item_regions: Dictionary = {}
var _actor_regions: Dictionary = {}
var _boss_regions: Dictionary = {}
var _floor_mote_colors: Array = []
var _torch_bid: int = -1
var _ambient: Array = []
var _amb_rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	_amb_rng.seed = 90811
	_torch_bid = int(Db.block_ids.get("torch", -1))
	for f in Db.floors:
		_floor_regions.append(Db.cell("tiles", f["tile"]))
		var key = str(f.get("key", f.get("tile", "")))
		if key == "crystal_floor":
			_floor_mote_colors.append(Color("#6fd8ff"))
		elif key == "mycelium" or key == "spore_bog":
			_floor_mote_colors.append(Color("#5ce89b"))
		else:
			_floor_mote_colors.append(Color("#ffcf7a"))
	for b in Db.blocks:
		_block_regions.append(Db.cell("tiles", b["key"]))
	for i in 24:
		_ambient.append({
			"pos": Vector2(-9999.0, -9999.0),
			"vel": Vector2(_amb_rng.randf_range(-5.0, 5.0), _amb_rng.randf_range(-8.0, -2.0)),
			"phase": _amb_rng.randf() * TAU,
			"size": _amb_rng.randf_range(0.8, 1.5),
		})


func _item_region(id: String) -> Rect2:
	if not _item_regions.has(id):
		_item_regions[id] = Db.cell("items", id)
	return _item_regions[id]


func _actor_region(key: String) -> Rect2:
	if not _actor_regions.has(key):
		_actor_regions[key] = Db.cell("actors", key)
	return _actor_regions[key]


func _boss_region(key: String) -> Rect2:
	if not _boss_regions.has(key):
		_boss_regions[key] = Db.cell("boss", key, 48)
	return _boss_regions[key]


static func _sort_by_y(a: Array, b: Array) -> bool:
	return a[0] < b[0]


func _process(delta: float) -> void:
	if client != null and client.world != null:
		var view = client.view_rect().grow(24.0)
		for p in _ambient:
			var pos: Vector2 = p["pos"] + p["vel"] * delta
			if not view.has_point(pos):
				pos = Vector2(
					_amb_rng.randf_range(view.position.x, view.end.x),
					_amb_rng.randf_range(view.position.y, view.end.y)
				)
			p["pos"] = pos
	queue_redraw()


func _draw() -> void:
	var world = client.world
	if world == null:
		return
	var view = client.view_rect()
	var tiles = Db.textures["tiles"]
	var total = World.W * World.H
	var has_explored = client.explored.size() == total
	for y in range(floori(view.position.y / 16.0) - 1, ceili(view.end.y / 16.0) + 1):
		for x in range(floori(view.position.x / 16.0) - 1, ceili(view.end.x / 16.0) + 1):
			if not world.inside(x, y):
				continue
			var i = y * World.W + x
			var rect = Rect2(x * 16, y * 16, 16, 16)
			# Неисследованные тайлы не рисуем: только тёмный фон.
			if not has_explored or client.explored[i] != 1:
				draw_rect(rect, Color(0.02, 0.02, 0.04))
				continue
			draw_texture_rect_region(tiles, rect, _floor_regions[world.floor_t[i]])
			if not world.is_solid(x, y) and world.is_solid(x, y - 1):
				draw_rect(Rect2(x * 16, y * 16, 16, 3), Color(0, 0, 0, 0.3))
			var block = world.block_t[i]
			if block != 0:
				draw_texture_rect_region(tiles, rect, _block_regions[block])
				if block == _torch_bid:
					var flick = 0.78 + 0.22 * sin(client.time * 7.5 + x * 1.9 + y * 2.7)
					var flame = Vector2(x * 16.0 + 8.0, y * 16.0 + 4.0)
					draw_circle(flame, 5.5 * flick, Color(1.0, 0.62, 0.2, 0.22 * flick))
					draw_circle(flame, 2.2 * flick, Color(1.0, 0.9, 0.45, 0.65 * flick))
	_draw_drops()
	var actors: Array = []
	for e in client.enemies.values():
		actors.append([e["draw"].y, false, e])
	for p in client.players.values():
		actors.append([p["draw"].y, true, p])
	actors.sort_custom(_sort_by_y)
	for a in actors:
		if a[1]:
			_draw_player(a[2])
		else:
			_draw_enemy(a[2])
	_draw_shots()
	_draw_ambient(world, has_explored)


func _draw_ambient(world, has_explored: bool) -> void:
	var floor_count = _floor_mote_colors.size()
	for p in _ambient:
		var pos: Vector2 = p["pos"]
		var tx = floori(pos.x / 16.0)
		var ty = floori(pos.y / 16.0)
		if not world.inside(tx, ty):
			continue
		var idx = ty * World.W + tx
		if not has_explored or client.explored[idx] != 1 or world.is_solid(tx, ty):
			continue
		var fid = world.floor_t[idx]
		var col: Color = _floor_mote_colors[fid] if fid < floor_count else Color("#ffcf7a")
		var glow = 0.28 + 0.55 * (0.5 + 0.5 * sin(client.time * 2.6 + float(p["phase"])))
		var sz = float(p["size"])
		draw_circle(pos, sz * 1.9, Color(col, 0.16 * glow))
		draw_rect(Rect2(pos - Vector2(sz * 0.5, sz * 0.5), Vector2(sz, sz)), Color(col, 0.72 * glow))


func _draw_drops() -> void:
	var sheet = Db.textures["items"]
	for d in client.drops:
		var at = d[0]
		var bob = sin(client.time * 4.0 + at.x) * 1.5
		draw_circle(at + Vector2(0, 4), 3.0, Color(0, 0, 0, 0.3))
		draw_texture_rect_region(sheet, Rect2(at + Vector2(-5.0, -7.0 + bob), Vector2(10, 10)), _item_region(d[1]))


func _draw_enemy(e: Dictionary) -> void:
	var at = e["draw"]
	var frame = int(client.time * 4.0) % 2
	var tint = Color(3, 3, 3) if e["flash"] else Color.WHITE
	if e["type"] == "root_guardian":
		var phase = client.boss.get("phase", 1)
		draw_circle(at + Vector2(0, 14), 18.0, Color(0, 0, 0, 0.35))
		var region = _boss_region("p%d_%d" % [phase, frame])
		draw_texture_rect_region(Db.textures["boss"], Rect2(at - Vector2(24, 28), Vector2(48, 48)), region, tint)
		return
	var size = 22.0 if e["type"] in ["elite_beetle", "brute", "crystal_golem", "crystal_matriarch"] else 16.0
	draw_circle(at + Vector2(0, size * 0.35), size * 0.3, Color(0, 0, 0, 0.3))
	var rect = Rect2(at - Vector2(size, size) * 0.5, Vector2(size, size))
	draw_texture_rect_region(Db.textures["actors"], rect, _actor_region("%s_%d" % [e["type"], frame]), tint)


func _draw_player(p: Dictionary) -> void:
	var at = p["draw"]
	var aim = p["aim"]
	var frame = "down"
	if not p["downed"]:
		frame = "0"
		if p["walk"] > 0.0:
			frame = str(1 + int(client.time * 8.0) % 2)
	var tint = Color.WHITE
	if p["invuln"] and int(client.time * 16.0) % 2 == 0:
		tint = Color(1, 1, 1, 0.5)
	draw_circle(at + Vector2(0, 6), 5.0, Color(0, 0, 0, 0.35))
	# Отрицательная ширина отражает спрайт влево; сдвигаем X на +8, чтобы центр оставался на at.x.
	var rect: Rect2
	if aim.x < 0.0:
		rect = Rect2(at + Vector2(8.0, -10.0), Vector2(-16.0, 16.0))
	else:
		rect = Rect2(at + Vector2(-8.0, -10.0), Vector2(16.0, 16.0))
	draw_texture_rect_region(Db.textures["actors"], rect, _actor_region("%s_%s" % [p["hero"], frame]), tint)
	if p["held"] != "" and not p["downed"]:
		draw_set_transform(at + aim * 9.0, aim.angle() + PI * 0.25, Vector2.ONE)
		draw_texture_rect_region(Db.textures["items"], Rect2(-6, -6, 12, 12), _item_region(p["held"]))
		draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if p["blocking"]:
		draw_arc(at, 11.0, aim.angle() - 0.9, aim.angle() + 0.9, 10, Color(0.6, 0.8, 1.0), 2.0)


func _draw_shots() -> void:
	for s in client.shots:
		var at = s["pos"]
		var forward = s["vel"].normalized()
		match s["kind"]:
			"arrow":
				draw_line(at - forward * 9.0, at, Color(0.85, 0.75, 0.55), 1.5)
				draw_circle(at, 1.5, Color.WHITE)
			"bolt":
				draw_circle(at - forward * 5.0, 2.0, Color(0.4, 0.6, 1.0, 0.6))
				draw_circle(at, 3.5, Color(0.6, 0.85, 1.0))
			"spit":
				draw_circle(at, 3.0, Color(0.75, 0.95, 0.2))
			"seed":
				draw_circle(at, 4.0, Color(0.9, 0.35, 0.25))
				draw_circle(at, 2.0, Color(1.0, 0.8, 0.4))
