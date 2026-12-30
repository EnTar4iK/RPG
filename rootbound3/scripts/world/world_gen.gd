extends RefCounted
## Детерминированная генерация мира по Seed: три биом-зоны, структуры и проверка связности.
## Правила биомов (полы, стены, руды, таблицы появления врагов, лут) лежат в data/biomes.json.

const World = preload("res://scripts/world/world.gd")
const ARENA_R = 12
const DIRS = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
const BIOMES_PATH = "res://data/biomes.json"
## Минимальное расстояние между центрами структур (тайлы).
const SITE_GAP = 10.0

static var _biomes: Dictionary = {}
static var _floor_biome: Dictionary = {}


## Содержимое data/biomes.json (читается один раз и кэшируется).
static func load_biomes() -> Dictionary:
	if not _biomes.is_empty():
		return _biomes
	var data = JSON.parse_string(FileAccess.get_file_as_string(BIOMES_PATH))
	if not data is Dictionary or not data.get("biomes") is Dictionary:
		push_error("Не удалось прочитать " + BIOMES_PATH)
		return {}
	_biomes = data
	_floor_biome = {}
	var default_id = str(data.get("default", ""))
	var default_floors = data["biomes"].get(default_id, {}).get("floors", {}).values()
	for id in data["biomes"]:
		if id == default_id:
			continue
		for key in data["biomes"][id].get("floors", {}).values():
			if not key in default_floors and Db.floor_ids.has(key):
				_floor_biome[Db.fid(key)] = id
	return _biomes


## Id биома в тайле. Определяется по полу, поэтому в сохранении ничего дополнительно не хранится.
## Полы игрока, арена и неизвестные тайлы относятся к биому по умолчанию.
static func biome_at(world, tx: int, ty: int) -> String:
	var cfg = load_biomes()
	if cfg.is_empty():
		return ""
	return _floor_biome.get(world.get_floor(tx, ty), cfg["default"])


## Тип врага для биома и глубины (тайлы от точки старта). roll — случайное число 0..1.
## Пустая строка означает, что таблицы появления нет.
static func pick_spawn(biome: String, depth: float, roll: float) -> String:
	var cfg = load_biomes()
	if cfg.is_empty() or not cfg["biomes"].has(biome):
		return ""
	for band in cfg["biomes"][biome].get("spawns", []):
		if depth > float(band["max_depth"]):
			continue
		var total = 0.0
		for entry in band["table"]:
			total += float(entry[1])
		var at = clampf(roll, 0.0, 1.0) * total
		for entry in band["table"]:
			at -= float(entry[1])
			if at <= 0.0:
				return str(entry[0])
		return str(band["table"][-1][0])
	return ""


## Предел одновременно живущих врагов этого типа в биоме (0 — без предела).
static func spawn_limit(biome: String, kind: String) -> int:
	var cfg = load_biomes()
	if cfg.is_empty() or not cfg["biomes"].has(biome):
		return 0
	for band in cfg["biomes"][biome].get("spawns", []):
		for entry in band["table"]:
			if str(entry[0]) == kind and entry.size() > 2:
				return int(entry[2])
	return 0


static func generate(seed_value: int) -> Dictionary:
	var cfg = load_biomes()
	var biomes: Dictionary = cfg["biomes"]
	var default_id = str(cfg["default"])
	var rng = RandomNumberGenerator.new()
	rng.seed = seed_value
	var world = World.new()
	var w = World.W
	var h = World.H
	var spawn = Vector2i(64, 64)
	var angle = rng.randf() * TAU
	var arena = spawn + Vector2i(roundi(cos(angle) * 42.0), roundi(sin(angle) * 42.0))
	# Глубинные биомы лежат по обе стороны от оси, перпендикулярной направлению на арену.
	var axis = angle + PI * 0.5

	var walls = _caves(rng)
	var rock = FastNoiseLite.new()
	rock.seed = seed_value % 2000000000
	rock.frequency = 0.06
	var ground = FastNoiseLite.new()
	ground.seed = (seed_value + 101) % 2000000000
	ground.frequency = 0.08
	var edge = FastNoiseLite.new()
	edge.seed = (seed_value + 202) % 2000000000
	edge.frequency = 0.05
	var zone = _zones(cfg, spawn, axis, edge)

	for y in h:
		for x in w:
			var i = y * w + x
			var biome: Dictionary = biomes[zone[i]]
			var g = ground.get_noise_2d(x, y)
			var floors: Dictionary = biome["floors"]
			var floor_key = floors["base"]
			if g > 0.22:
				floor_key = floors["high"]
			elif g < -0.24:
				floor_key = floors["low"]
			world.floor_t[i] = Db.fid(floor_key)
			if walls[i] == 1:
				var m = rock.get_noise_2d(x, y)
				var wall_set: Dictionary = biome["walls"]
				var wall_key = wall_set["base"]
				if m > 0.18:
					wall_key = wall_set["high"]
				elif m < -0.2:
					wall_key = wall_set["low"]
				world.block_t[i] = Db.bid(wall_key)
			else:
				var roll = rng.randf()
				for decor in biome.get("decor", []):
					roll -= float(decor[1])
					if roll < 0.0:
						world.block_t[i] = Db.bid(decor[0])
						break

	for id in biomes:
		for ore in biomes[id].get("ores", []):
			_veins(world, rng, zone, id, ore[0], int(ore[1]), float(ore[2]), float(ore[3]), spawn, arena)

	# Стартовая поляна.
	for y in range(spawn.y - 6, spawn.y + 7):
		for x in range(spawn.x - 6, spawn.x + 7):
			if Vector2(x - spawn.x, y - spawn.y).length() <= 6.0:
				world.block_t[y * w + x] = 0

	# Клетки, которые нельзя прорезать коридором: край карты, кольцо арены, структуры.
	var locked = PackedByteArray()
	locked.resize(w * h)
	for y in h:
		for x in w:
			if not _interior(Vector2i(x, y)):
				locked[y * w + x] = 1

	# Арена босса: круг в кольце из корней с тремя проходами.
	for y in range(arena.y - ARENA_R - 2, arena.y + ARENA_R + 3):
		for x in range(arena.x - ARENA_R - 2, arena.x + ARENA_R + 3):
			if not _interior(Vector2i(x, y)):
				continue
			var d = Vector2(x - arena.x, y - arena.y).length()
			if d <= ARENA_R:
				world.floor_t[y * w + x] = Db.fid("arena")
				world.block_t[y * w + x] = 0
			elif d <= ARENA_R + 2.0:
				world.block_t[y * w + x] = Db.bid("root_wall")
				locked[y * w + x] = 1
	var to_spawn = Vector2(spawn - arena).angle()
	for k in 3:
		var a = to_spawn + k * TAU / 3.0
		for r in range(ARENA_R - 1, ARENA_R + 6):
			var c = arena + Vector2i(roundi(cos(a) * r), roundi(sin(a) * r))
			for offset in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
				var cell = c + offset
				if _interior(cell):
					world.block_t[cell.y * w + cell.x] = 0
					locked[cell.y * w + cell.x] = 0
	world.block_t[arena.y * w + arena.x] = Db.bid("altar")
	for k in 8:
		var a = k * TAU / 8.0 + 0.39
		var c = arena + Vector2i(roundi(cos(a) * 9.0), roundi(sin(a) * 9.0))
		world.block_t[c.y * w + c.x] = Db.bid("torch")

	# Входы в глубинные биомы: небольшие поляны на оси каждого сектора.
	var entrances = {}
	var deep = float(cfg.get("deep_start", 34))
	for id in biomes:
		if biomes[id].get("zone", "") != "sector":
			continue
		var dir_angle = axis if float(biomes[id].get("side", 1)) > 0.0 else axis + PI
		var c = spawn + Vector2i(roundi(cos(dir_angle) * (deep + 8.0)), roundi(sin(dir_angle) * (deep + 8.0)))
		c = Vector2i(clampi(c.x, 8, w - 9), clampi(c.y, 8, h - 9))
		entrances[id] = c
		for dy in range(-2, 3):
			for dx in range(-2, 3):
				if Vector2(dx, dy).length() <= 2.3:
					world.block_t[(c.y + dy) * w + c.x + dx] = 0

	var chests = {}
	var sites = []
	var avoid = entrances.values()
	var structures: Dictionary = cfg.get("structures", {})

	# Кристальная жеода: запечатанная сфера с рудой и сундуком в центре.
	var geode: Dictionary = structures.get("geode", {})
	var geodes = []
	var tries = 0
	while geodes.size() < int(geode.get("count", 0)) and tries < 400:
		tries += 1
		var c = Vector2i(rng.randi_range(9, w - 10), rng.randi_range(9, h - 10))
		if zone[c.y * w + c.x] != geode.get("biome", default_id) or not _site_ok(c, spawn, arena, sites, avoid):
			continue
		sites.append(c)
		geodes.append(c)
		for dy in range(-4, 5):
			for dx in range(-4, 5):
				var i = (c.y + dy) * w + c.x + dx
				var d = Vector2(dx, dy).length()
				if d > 4.6:
					continue
				locked[i] = 1
				world.floor_t[i] = Db.fid("crystal_floor")
				if d > 3.0:
					world.block_t[i] = Db.bid("crystal_wall")
				elif d > 2.0 and rng.randf() < 0.5:
					world.block_t[i] = Db.bid("crystal_ore")
				else:
					world.block_t[i] = 0
		world.block_t[c.y * w + c.x] = Db.bid("geode_chest")
		chests[c.y * w + c.x] = _roll_all(rng, geode.get("loot", []))

	# Заброшенные кузницы: каменная комната с плавильней, наковальней и сундуком.
	var forge: Dictionary = structures.get("forge", {})
	var forges = []
	tries = 0
	while forges.size() < int(forge.get("count", 0)) and tries < 400:
		tries += 1
		var c = Vector2i(rng.randi_range(8, w - 9), rng.randi_range(8, h - 9))
		if Vector2(c - spawn).length() < float(forge.get("min_depth", 0)) or not _site_ok(c, spawn, arena, sites, avoid):
			continue
		sites.append(c)
		forges.append(c)
		for dy in range(-3, 4):
			for dx in range(-3, 4):
				var i = (c.y + dy) * w + c.x + dx
				locked[i] = 1
				world.floor_t[i] = Db.fid("stone_floor")
				world.block_t[i] = Db.bid("stone_wall") if maxi(absi(dx), absi(dy)) == 3 else 0
		# Дверной проём смотрит в сторону точки старта.
		var door = c + (Vector2i(0, 3) if spawn.y > c.y else Vector2i(0, -3))
		var back = c.y - 2 if spawn.y > c.y else c.y + 2
		world.block_t[door.y * w + door.x] = 0
		world.block_t[back * w + c.x - 2] = Db.bid("furnace")
		world.block_t[back * w + c.x + 2] = Db.bid("anvil")
		world.block_t[back * w + c.x] = Db.bid("loot_chest")
		chests[back * w + c.x] = _roll_all(rng, forge.get("loot", []))

	# Секретные комнаты с сундуками: лут зависит от глубины и биома.
	var rooms = []
	tries = 0
	while rooms.size() < int(structures.get("secret_rooms", 12)) and tries < 900:
		tries += 1
		var c = Vector2i(rng.randi_range(8, w - 9), rng.randi_range(8, h - 9))
		if not _site_ok(c, spawn, arena, sites, avoid):
			continue
		sites.append(c)
		rooms.append(c)
		var biome_id: String = zone[c.y * w + c.x]
		var biome: Dictionary = biomes[biome_id]
		for dy in range(-3, 4):
			for dx in range(-3, 4):
				var i = (c.y + dy) * w + c.x + dx
				locked[i] = 1
				if absi(dx) <= 1 and absi(dy) <= 1:
					world.block_t[i] = 0
					world.floor_t[i] = Db.fid(biome["floors"]["low"])
				else:
					world.block_t[i] = Db.bid(biome["walls"]["base"])
		world.block_t[c.y * w + c.x] = Db.bid("loot_chest")
		chests[c.y * w + c.x] = _loot(rng, cfg, Vector2(c - spawn).length(), biome)

	var start_chest = spawn + Vector2i(2, -2)
	world.block_t[start_chest.y * w + start_chest.x] = Db.bid("chest")
	chests[start_chest.y * w + start_chest.x] = structures.get("start_chest", [])
	world.block_t[(spawn.y - 2) * w + spawn.x - 2] = Db.bid("torch")

	for y in h:
		for x in w:
			if x < 2 or y < 2 or x >= w - 2 or y >= h - 2:
				world.block_t[y * w + x] = Db.bid("bedrock")

	# Связность: от старта должны быть достижимы арена и входы в биомы.
	var targets = [arena + Vector2i(roundi(cos(to_spawn) * 4.0), roundi(sin(to_spawn) * 4.0))]
	targets.append_array(entrances.values())
	var carved = _connect(world, locked, spawn, targets)
	var reach = _flood(world, spawn)
	var connected = true
	for t in targets:
		if reach[t.y * w + t.x] != 1:
			connected = false

	return {
		"world": world,
		"spawn": World.center_of(spawn.x, spawn.y),
		"arena": World.center_of(arena.x, arena.y),
		"chests": chests,
		"entrances": entrances,
		"rooms": rooms,
		"forges": forges,
		"geodes": geodes,
		"carved": carved,
		"connected": connected,
	}


## Пещеры клеточным автоматом.
static func _caves(rng: RandomNumberGenerator) -> PackedByteArray:
	var w = World.W
	var h = World.H
	var cells = PackedByteArray()
	cells.resize(w * h)
	for i in w * h:
		cells[i] = 1 if rng.randf() < 0.47 else 0
	for pass_index in 4:
		var next = cells.duplicate()
		for y in range(1, h - 1):
			for x in range(1, w - 1):
				var n = 0
				for dy in range(-1, 2):
					for dx in range(-1, 2):
						n += cells[(y + dy) * w + x + dx]
				next[y * w + x] = 1 if n >= 5 else 0
		cells = next
	return cells


## Карта биомов при генерации: центр — биом по умолчанию, глубже deep_start — два сектора.
static func _zones(cfg: Dictionary, spawn: Vector2i, axis: float, edge: FastNoiseLite) -> Array:
	var w = World.W
	var h = World.H
	var default_id = str(cfg["default"])
	var deep = float(cfg.get("deep_start", 34))
	var half = float(cfg.get("sector_half", 0.95))
	var sectors = []
	for id in cfg["biomes"]:
		var biome: Dictionary = cfg["biomes"][id]
		if biome.get("zone", "") == "sector":
			sectors.append([id, axis if float(biome.get("side", 1)) > 0.0 else axis + PI])
	var zone = []
	zone.resize(w * h)
	for y in h:
		for x in w:
			var v = Vector2(x - spawn.x, y - spawn.y)
			var id = default_id
			if v.length() + edge.get_noise_2d(x, y) * 4.0 >= deep:
				var limit = half + edge.get_noise_2d(x + 500.0, y - 500.0) * 0.15
				for sector in sectors:
					if absf(wrapf(v.angle() - sector[1], -PI, PI)) <= limit:
						id = sector[0]
						break
			zone[y * w + x] = id
	return zone


static func _interior(p: Vector2i) -> bool:
	return p.x > 2 and p.y > 2 and p.x < World.W - 3 and p.y < World.H - 3


## Место под структуру: не у старта, не у арены, не у входов в биомы и не вплотную к другим структурам.
static func _site_ok(c: Vector2i, spawn: Vector2i, arena: Vector2i, sites: Array, avoid: Array) -> bool:
	if Vector2(c - spawn).length() < 18.0 or Vector2(c - arena).length() < ARENA_R + 8.0:
		return false
	for other in sites:
		if Vector2(c - other).length() < SITE_GAP:
			return false
	for other in avoid:
		if Vector2(c - other).length() < SITE_GAP:
			return false
	return true


## Жилы руды биома: начало жилы должно лежать в этом биоме.
static func _veins(world, rng: RandomNumberGenerator, zone: Array, biome: String, key: String, amount: int, near: float, far: float, spawn: Vector2i, arena: Vector2i) -> void:
	var placed = 0
	var tries = 0
	while placed < amount and tries < amount * 60:
		tries += 1
		var angle = rng.randf() * TAU
		var dist = rng.randf_range(near, far)
		var p = spawn + Vector2i(roundi(cos(angle) * dist), roundi(sin(angle) * dist))
		if not _interior(p) or Vector2(p - arena).length() < ARENA_R + 4.0:
			continue
		if zone[p.y * World.W + p.x] != biome:
			continue
		for i in rng.randi_range(4, 8):
			if _interior(p) and Vector2(p - arena).length() >= ARENA_R + 3.0:
				world.block_t[p.y * World.W + p.x] = Db.bid(key)
			p += DIRS[rng.randi_range(0, 3)]
		placed += 1


## Лут секретной комнаты: пул по глубине без повторов и одна добавка от биома.
static func _loot(rng: RandomNumberGenerator, cfg: Dictionary, depth: float, biome: Dictionary) -> Array:
	var result = []
	for tier in cfg.get("loot_tiers", []):
		if depth > float(tier["max_depth"]):
			continue
		var pool: Array = tier["pool"].duplicate()
		for i in int(tier.get("rolls", 3)):
			if pool.is_empty():
				break
			var pick = pool.pop_at(rng.randi_range(0, pool.size() - 1))
			result.append([pick[0], rng.randi_range(int(pick[1]), int(pick[2]))])
		break
	var bonus: Array = biome.get("loot_bonus", [])
	if not bonus.is_empty():
		var pick = bonus[rng.randi_range(0, bonus.size() - 1)]
		result.append([pick[0], rng.randi_range(int(pick[1]), int(pick[2]))])
	return result


## Фиксированный набор лута структуры: каждая запись выпадает с количеством из диапазона.
static func _roll_all(rng: RandomNumberGenerator, pool: Array) -> Array:
	var result = []
	for pick in pool:
		result.append([pick[0], rng.randi_range(int(pick[1]), int(pick[2]))])
	return result


static func _solid(world, i: int) -> bool:
	return Db.blocks[world.block_t[i]].get("solid", false)


## Заливка от точки: 1 — тайл достижим пешком без копания.
static func _flood(world, from: Vector2i) -> PackedByteArray:
	var w = World.W
	var reach = PackedByteArray()
	reach.resize(w * World.H)
	var start = from.y * w + from.x
	if _solid(world, start):
		return reach
	reach[start] = 1
	var stack = [start]
	while not stack.is_empty():
		var i = stack.pop_back()
		var x = i % w
		var y = i / w
		for d in DIRS:
			var nx = x + d.x
			var ny = y + d.y
			if nx < 0 or ny < 0 or nx >= w or ny >= World.H:
				continue
			var n = ny * w + nx
			if reach[n] == 0 and not _solid(world, n):
				reach[n] = 1
				stack.append(n)
	return reach


## Проверяет достижимость целей от старта и прорезает коридоры к недостижимым.
## Путь ищется поиском в ширину с ценой 1 за каждую природную стену и 0 за свободный тайл;
## закрытые клетки (locked) и рукотворные блоки не трогаются. Возвращает число прорезанных тайлов.
static func _connect(world, locked: PackedByteArray, spawn: Vector2i, targets: Array) -> int:
	var w = World.W
	var h = World.H
	var natural = {}
	var cfg = load_biomes()
	for id in cfg["biomes"]:
		var biome: Dictionary = cfg["biomes"][id]
		for key in biome["walls"].values():
			natural[Db.bid(key)] = true
		for ore in biome.get("ores", []):
			natural[Db.bid(ore[0])] = true
	var carved = 0
	for target in targets:
		var goal = target.y * w + target.x
		var reach = _flood(world, spawn)
		if reach[goal] == 1:
			continue
		var parent = PackedInt32Array()
		parent.resize(w * h)
		parent.fill(-1)
		var layer = []
		for i in w * h:
			if reach[i] == 1:
				parent[i] = i
				layer.append(i)
		var found = false
		while not layer.is_empty() and not found:
			var next_layer = []
			var stack = layer
			while not stack.is_empty() and not found:
				var i = stack.pop_back()
				var x = i % w
				var y = i / w
				for d in DIRS:
					var nx = x + d.x
					var ny = y + d.y
					if nx < 0 or ny < 0 or nx >= w or ny >= h:
						continue
					var n = ny * w + nx
					if parent[n] != -1 or (locked[n] == 1 and n != goal):
						continue
					if not _solid(world, n):
						parent[n] = i
						stack.append(n)
					elif natural.has(world.block_t[n]):
						parent[n] = i
						next_layer.append(n)
					else:
						continue
					if n == goal:
						found = true
						break
			layer = next_layer
		if not found:
			continue
		var at = goal
		while parent[at] != at:
			if _solid(world, at):
				world.block_t[at] = 0
				carved += 1
				# Коридор шириной в два тайла, если сосед — тоже природная стена.
				for side in [at + 1, at + w]:
					if side < w * h and locked[side] == 0 and natural.has(world.block_t[side]):
						world.block_t[side] = 0
						carved += 1
			at = parent[at]
	return carved
