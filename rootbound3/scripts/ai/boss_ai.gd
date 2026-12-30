extends RefCounted
## «Сердцекорень»: три фазы, комбинации атак, призыв и изменение арены.

const World = preload("res://scripts/world/world.gd")
const Combat = preload("res://scripts/server/combat.gd")

## Комбинации атак по фазам (индекс = фаза - 1) и отдельный набор для ярости.
const COMBOS = [
	[["slam"], ["lines"], ["volley"], ["eruption"], ["summon"], ["spores"]],
	[["charge", "slam"], ["lines", "lines"], ["volley", "slam"], ["eruption"], ["summon"], ["cage"], ["spores", "lines"]],
	[["lines", "volley"], ["charge", "charge", "slam"], ["eruption", "volley"], ["summon", "eruption"], ["cage", "eruption"], ["spores", "charge"]],
]
const ENRAGE_COMBOS = [["charge", "charge", "slam"], ["cage", "volley"], ["spores", "lines", "eruption"], ["volley", "charge"]]
## Пауза между комбинациями по фазам.
const GAPS = [1.4, 1.0, 0.7]

## Параметры атак: r — радиус (px), t — время предупреждения (с), dmg — урон, wait — пауза после атаки.
const ATTACKS = {
	"slam": {"r": 60.0, "t": 0.9, "dmg": 30.0, "wait": 1.1, "max_range": 90.0},
	"lines": {"r": 8.0, "t": 0.85, "dmg": 26.0, "wait": 1.1, "length": 220.0, "spread": [[0.0], [-0.4, 0.0, 0.4], [-0.4, 0.0, 0.4]]},
	"volley": {"dmg": 16.0, "speed": 80.0, "amount": 22, "gap": 4, "first": 0.5, "interval": 0.55, "wait": 0.8},
	"eruption": {"r": 22.0, "t": 0.7, "dmg": 24.0, "interval": 0.45, "count": [3, 3, 5], "wait": 0.9},
	"charge": {"r": 18.0, "t": 0.7, "length": 180.0, "speed": 340.0, "time": 0.55, "dmg": 32.0, "hit_range": 22.0, "crash_r": 56.0, "crash_t": 0.6, "crash_dmg": 22.0, "wait": 0.9, "miss_wait": 0.4},
	"summon": {"base": 1, "max_minions": 5, "spread": 40.0, "wait": 0.8},
	"cage": {"warn_r": 40.0, "t": 0.9, "ring": 2.2, "segments": 12, "gap": 3, "life": 3.5, "burst_r": 26.0, "burst_t": 1.2, "burst_dmg": 28.0, "max_targets": 2, "wait": 1.0},
	"spores": {"r": 26.0, "t": 1.0, "dmg": 12.0, "pulses": 2, "count": [3, 4, 5], "scatter": 56.0, "status": {"kind": "poison", "dps": 5.0, "t": 4.0}, "wait": 0.9},
}
## Ярость: включается в третьей фазе ниже доли здоровья ENRAGE_HP.
const ENRAGE_HP = 0.15
const ENRAGE_GAP = 0.35
const ENRAGE_SPEED = 1.6
const ENRAGE_DAMAGE = 1.2
const PHASE_HP = [0.66, 0.33]
const MINIONS = ["beetle", "root_slime"]


static func think(server, e: Dictionary, delta: float) -> void:
	_tick_cage(server, e, delta)
	_tick_spores(server, e, delta)
	var targets = []
	for p in server.players.values():
		if not p["downed"] and p["pos"].distance_to(server.arena) < server.arena_radius * 1.5:
			targets.append(p)
	if targets.is_empty():
		e["lonely"] += delta
		if e["lonely"] > 5.0:
			server.end_boss(false)
		return
	e["lonely"] = 0.0
	var ratio = e["hp"] / e["max_hp"]
	if (e["phase"] == 1 and ratio <= PHASE_HP[0]) or (e["phase"] == 2 and ratio <= PHASE_HP[1]):
		_next_phase(server, e)
		return
	if e["phase"] == 3 and ratio <= ENRAGE_HP and not e.get("enraged", false):
		_enrage(server, e)
		return
	match e["act"]:
		"idle":
			_drift(server, e, targets, delta)
			e["t"] -= delta
			if e["t"] <= 0.0:
				_next_attack(server, e, targets)
		"wait":
			e["t"] -= delta
			if e["t"] <= 0.0:
				e["act"] = "idle"
				e["t"] = _gap(e) if e["queue"].is_empty() else 0.15
		"windup":
			e["t"] -= delta
			if e["t"] <= 0.0:
				e["act"] = "charge"
				e["t"] = ATTACKS["charge"]["time"]
		"charge":
			_charge(server, e, targets, delta)
		"volley":
			e["t"] -= delta
			if e["t"] <= 0.0:
				_ring(server, e)
				e["n"] -= 1
				e["t"] = ATTACKS["volley"]["interval"]
				if e["n"] <= 0:
					_wait(e, ATTACKS["volley"]["wait"])
		"eruption":
			e["t"] -= delta
			if e["t"] <= 0.0:
				var erupt: Dictionary = ATTACKS["eruption"]
				for p in targets:
					server.add_hazard({"shape": "circle", "a": p["pos"], "b": p["pos"], "r": erupt["r"], "t": erupt["t"], "dmg": _dmg(e, erupt["dmg"])})
				e["n"] -= 1
				e["t"] = erupt["interval"]
				if e["n"] <= 0:
					_wait(e, erupt["wait"])


static func _nearest(e: Dictionary, targets: Array) -> Dictionary:
	var best = targets[0]
	for p in targets:
		if p["pos"].distance_to(e["pos"]) < best["pos"].distance_to(e["pos"]):
			best = p
	return best


static func _wait(e: Dictionary, time: float) -> void:
	e["act"] = "wait"
	e["t"] = time


static func _gap(e: Dictionary) -> float:
	return ENRAGE_GAP if e.get("enraged", false) else GAPS[e["phase"] - 1]


static func _dmg(e: Dictionary, amount: float) -> float:
	return amount * (ENRAGE_DAMAGE if e.get("enraged", false) else 1.0)


static func _inside_arena(server, point: Vector2) -> bool:
	return point.distance_to(server.arena) < server.arena_radius - 14.0


static func _drift(server, e: Dictionary, targets: Array, delta: float) -> void:
	var goal = _nearest(e, targets)["pos"]
	if e["pos"].distance_to(goal) <= 46.0:
		return
	var speed = Db.enemies[e["type"]]["speed"] * (0.6 if e["effects"].has("slow") else 1.0)
	if e.get("enraged", false):
		speed *= ENRAGE_SPEED
	var next = server.world.move_box(e["pos"], (goal - e["pos"]).normalized() * speed * delta, 12.0)
	if _inside_arena(server, next):
		e["pos"] = next


static func _next_attack(server, e: Dictionary, targets: Array) -> void:
	if e["queue"].is_empty():
		var options = ENRAGE_COMBOS if e.get("enraged", false) else COMBOS[e["phase"] - 1]
		e["queue"] = options[randi() % options.size()].duplicate()
	var attack = e["queue"].pop_front()
	if attack == "slam" and e["pos"].distance_to(_nearest(e, targets)["pos"]) > ATTACKS["slam"]["max_range"]:
		attack = "lines"
	if attack == "summon" and server.count_minions() >= ATTACKS["summon"]["max_minions"]:
		attack = "eruption"
	if attack == "cage" and not e.get("cage", []).is_empty():
		attack = "spores"
	var cfg: Dictionary = ATTACKS[attack]
	match attack:
		"slam":
			server.add_hazard({"shape": "circle", "a": e["pos"], "b": e["pos"], "r": cfg["r"], "t": cfg["t"], "dmg": _dmg(e, cfg["dmg"])})
			_wait(e, cfg["wait"])
		"lines":
			for p in targets:
				var dir = (p["pos"] - e["pos"]).normalized()
				for offset in cfg["spread"][e["phase"] - 1]:
					var end = e["pos"] + dir.rotated(offset) * cfg["length"]
					server.add_hazard({"shape": "line", "a": e["pos"], "b": end, "r": cfg["r"], "t": cfg["t"], "dmg": _dmg(e, cfg["dmg"])})
			_wait(e, cfg["wait"])
		"volley":
			e["act"] = "volley"
			e["n"] = e["phase"] + (1 if e.get("enraged", false) else 0)
			e["t"] = cfg["first"]
			server.fx({"kind": "text", "pos": e["pos"], "text": "!!!", "color": Color.ORANGE})
		"eruption":
			e["act"] = "eruption"
			e["n"] = cfg["count"][e["phase"] - 1]
			e["t"] = 0.0
		"charge":
			var victim = targets[randi() % targets.size()]
			e["dir"] = (victim["pos"] - e["pos"]).normalized()
			# Урон 0: это только предупреждение, бьёт само тело босса.
			server.add_hazard({"shape": "line", "a": e["pos"], "b": e["pos"] + e["dir"] * cfg["length"], "r": cfg["r"], "t": cfg["t"], "dmg": 0.0})
			e["act"] = "windup"
			e["t"] = cfg["t"]
		"summon":
			for k in cfg["base"] + e["phase"]:
				var at = e["pos"] + Vector2.from_angle(randf() * TAU) * cfg["spread"]
				server.spawn_minion(MINIONS[k % MINIONS.size()], at, targets[k % targets.size()])
			_wait(e, cfg["wait"])
		"cage":
			_cage(server, e, targets)
			_wait(e, cfg["wait"])
		"spores":
			_spores(server, e, targets)
			_wait(e, cfg["wait"])


## Клетка: вокруг игрока вырастает кольцо корней с одним проходом, затем центр взрывается.
## Сначала показывается предупреждение; кольцо появляется, когда оно истекает.
static func _cage(server, e: Dictionary, targets: Array) -> void:
	var cfg: Dictionary = ATTACKS["cage"]
	var pending: Array = e.get("cage_pending", [])
	var order = targets.duplicate()
	order.shuffle()
	for i in mini(order.size(), cfg["max_targets"]):
		var center: Vector2 = order[i]["pos"]
		if not _inside_arena(server, center):
			continue
		server.add_hazard({"shape": "circle", "a": center, "b": center, "r": cfg["warn_r"], "t": cfg["t"], "dmg": 0.0})
		pending.append({"pos": center, "t": cfg["t"], "open": randi() % int(cfg["segments"])})
	e["cage_pending"] = pending
	server.fx({"kind": "text", "pos": e["pos"], "text": "корни!", "color": Color.ORANGE})


static func _tick_cage(server, e: Dictionary, delta: float) -> void:
	var cfg: Dictionary = ATTACKS["cage"]
	var pending: Array = e.get("cage_pending", [])
	for item in pending.duplicate():
		item["t"] -= delta
		if item["t"] > 0.0:
			continue
		pending.erase(item)
		var center: Vector2 = item["pos"]
		var segments = int(cfg["segments"])
		var cells: Array = e.get("cage", [])
		for k in segments:
			if (k - int(item["open"]) + segments) % segments < int(cfg["gap"]):
				continue
			var point = center + Vector2.from_angle(TAU * k / segments) * cfg["ring"] * World.T
			if point.distance_to(server.arena) >= server.arena_radius - 8.0:
				continue
			var tile = World.tile_of(point)
			if server.world.get_block(tile.x, tile.y) != 0:
				continue
			server.arena_block(point, "barrier")
			if server.world.block_def(tile.x, tile.y).get("key", "") == "barrier":
				cells.append(tile)
		e["cage"] = cells
		e["cage_t"] = cfg["life"]
		server.add_hazard({"shape": "circle", "a": center, "b": center, "r": cfg["burst_r"], "t": cfg["burst_t"], "dmg": _dmg(e, cfg["burst_dmg"])})
	e["cage_pending"] = pending
	if e.get("cage", []).is_empty():
		return
	e["cage_t"] = float(e.get("cage_t", 0.0)) - delta
	if e["cage_t"] <= 0.0:
		_drop_cage(server, e)


## Убирает только корни клетки; барьеры второй фазы остаются.
static func _drop_cage(server, e: Dictionary) -> void:
	for tile in e.get("cage", []):
		if server.world.block_def(tile.x, tile.y).get("key", "") == "barrier":
			server.set_tile(tile.x, tile.y, server.world.get_floor(tile.x, tile.y), 0)
	e["cage"] = []


## Споры: ядовитые зоны возле игроков. Каждая зона срабатывает несколько раз и отравляет.
static func _spores(server, e: Dictionary, targets: Array) -> void:
	var cfg: Dictionary = ATTACKS["spores"]
	var zones: Array = e.get("spores", [])
	for k in cfg["count"][e["phase"] - 1]:
		var victim = targets[k % targets.size()]
		var at: Vector2 = victim["pos"]
		if k >= targets.size():
			at += Vector2.from_angle(randf() * TAU) * randf_range(20.0, cfg["scatter"])
		if not _inside_arena(server, at):
			continue
		server.add_hazard({"shape": "circle", "a": at, "b": at, "r": cfg["r"], "t": cfg["t"], "dmg": 0.0})
		zones.append({"pos": at, "t": cfg["t"], "left": int(cfg["pulses"])})
	e["spores"] = zones
	server.fx({"kind": "text", "pos": e["pos"], "text": "споры!", "color": Color.YELLOW_GREEN})


static func _tick_spores(server, e: Dictionary, delta: float) -> void:
	var cfg: Dictionary = ATTACKS["spores"]
	var zones: Array = e.get("spores", [])
	for zone in zones.duplicate():
		zone["t"] -= delta
		if zone["t"] > 0.0:
			continue
		var at: Vector2 = zone["pos"]
		for p in server.players.values():
			if p["pos"].distance_to(at) <= cfg["r"] + 3.0:
				Combat.damage_player(server, p, _dmg(e, cfg["dmg"]), at, cfg["status"])
		zone["left"] -= 1
		if zone["left"] <= 0:
			zones.erase(zone)
		else:
			zone["t"] = cfg["t"]
			server.add_hazard({"shape": "circle", "a": at, "b": at, "r": cfg["r"], "t": cfg["t"], "dmg": 0.0})
	e["spores"] = zones


static func _ring(server, e: Dictionary) -> void:
	var cfg: Dictionary = ATTACKS["volley"]
	var amount = int(cfg["amount"])
	var gap = randi() % amount
	var shift = randf() * 0.2
	for i in amount:
		if (i - gap + amount) % amount < int(cfg["gap"]):
			continue
		var dir = Vector2.from_angle(TAU * i / amount + shift)
		Combat.shoot(server, e["pos"] + dir * 16.0, dir * cfg["speed"], "enemy", _dmg(e, cfg["dmg"]), "magic", "seed")


static func _charge(server, e: Dictionary, targets: Array, delta: float) -> void:
	var cfg: Dictionary = ATTACKS["charge"]
	e["t"] -= delta
	var step = e["dir"] * cfg["speed"] * delta
	_smash(server, e["pos"] + e["dir"] * 18.0)
	var before = e["pos"]
	var next = server.world.move_box(before, step, 12.0)
	if _inside_arena(server, next):
		e["pos"] = next
	for p in targets:
		if p["pos"].distance_to(e["pos"]) < cfg["hit_range"]:
			Combat.damage_player(server, p, _dmg(e, cfg["dmg"]), e["pos"] - e["dir"] * 20.0)
	var crashed = before.distance_to(e["pos"]) < step.length() * 0.4
	if crashed:
		server.add_hazard({"shape": "circle", "a": e["pos"], "b": e["pos"], "r": cfg["crash_r"], "t": cfg["crash_t"], "dmg": _dmg(e, cfg["crash_dmg"])})
		_wait(e, cfg["wait"])
	elif e["t"] <= 0.0:
		_wait(e, cfg["miss_wait"])


## Рывок ломает построенные игроками стены и двери.
static func _smash(server, point: Vector2) -> void:
	var t = World.tile_of(point)
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var key = server.world.block_def(t.x + dx, t.y + dy).get("key", "")
			if key in ["wood_wall", "stone_wall", "door", "door_open"]:
				server.break_block(t.x + dx, t.y + dy)


static func _next_phase(server, e: Dictionary) -> void:
	e["phase"] += 1
	server.sfx("roar", e["pos"])
	e["queue"] = []
	e["act"] = "wait"
	e["t"] = 1.8
	if e["phase"] == 2:
		server.message("Сердцекорень вырывает корни из пола! Фаза 2.")
		for diagonal in 4:
			var dir = Vector2.from_angle(PI * 0.25 + diagonal * PI * 0.5)
			for r in range(4, 10):
				server.arena_block(server.arena + dir * r * 16.0, "barrier")
	else:
		server.message("Корни рушатся, арену захватывают шипы! Фаза 3.")
		e["cage"] = []
		e["cage_pending"] = []
		server.clear_barriers()
		server.arena_thorns(8.0 * 16.0)


## Ярость: в третьей фазе ниже ENRAGE_HP босс ускоряется, бьёт сильнее и почти без пауз.
static func _enrage(server, e: Dictionary) -> void:
	e["enraged"] = true
	server.sfx("roar", e["pos"])
	server.message("Сердцекорень в ярости! Он бьёт быстрее и сильнее.")
	server.fx({"kind": "text", "pos": e["pos"], "text": "ЯРОСТЬ", "color": Color.RED})
	e["queue"] = []
	e["act"] = "wait"
	e["t"] = 1.0
