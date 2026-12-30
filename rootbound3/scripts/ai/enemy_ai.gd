extends RefCounted
## Поведение обычных и элитных противников.
## Патруль, преследование, групповая тревога, отступление, защита территории, реакция на шум.
## Типы поведения (поле ai): melee, fast, ranged, heavy, burst (подрыв с ядом), caster (залп и призыв).
## Необязательные поля врага: status — эффект при попадании, shot — описание снаряда.

const Combat = preload("res://scripts/server/combat.gd")

## Снаряд по умолчанию для ai = ranged (плевок с ядом).
const DEFAULT_SHOT = {"kind": "spit", "speed": 130.0, "dtype": "magic", "status": {"kind": "poison", "dps": 3.0, "t": 3.0}}
## Споровик: дистанция начала подрыва, время запала, радиус взрыва и остаточное облако.
const BURST_TRIGGER = 26.0
const BURST_FUSE = 0.7
const BURST_RADIUS = 30.0
const BURST_CLOUD_TIME = 1.4
const BURST_CLOUD_DAMAGE = 8.0
## Заклинатель: число снарядов в веере, угол между ними, пауза между призывами и предел свиты.
const CASTER_SHOTS = 5
const CASTER_SPREAD = 0.22
const CASTER_SUMMON_CD = 9.0
const CASTER_BROOD = 3


static func think(server, e: Dictionary, delta: float) -> void:
	var def = Db.enemies[e["type"]]
	e["cd"] -= delta
	var target = _pick_target(server, e, def)
	if target == null:
		_idle(server, e, def, delta)
		return
	var to = target["pos"] - e["pos"]
	var dist = to.length()
	var dir = to.normalized()
	match def["ai"]:
		"melee":
			_melee(server, e, def, target, dist, dir, delta)
		"fast":
			_fast(server, e, def, target, dist, dir, delta)
		"ranged":
			_ranged(server, e, def, dist, dir, delta)
		"heavy":
			_heavy(server, e, def, dist, dir, delta)
		"burst":
			_burst(server, e, def, dist, dir, delta)
		"caster":
			_caster(server, e, def, dist, dir, delta)


static func _pick_target(server, e: Dictionary, def: Dictionary) -> Variant:
	# Далеко от дома — бросает погоню и возвращается.
	if e["pos"].distance_to(e["home"]) > 300.0:
		e["target"] = 0
		e["investigate"] = e["home"]
		return null
	var aggro = def["aggro"] * 16.0
	var current = server.players.get(e["target"])
	if current != null and not current["downed"] and e["pos"].distance_to(current["pos"]) < aggro * 1.8:
		return current
	e["target"] = 0
	var best = null
	var best_d = aggro
	for p in server.players.values():
		var d = e["pos"].distance_to(p["pos"])
		if not p["downed"] and d < best_d and (d < 40.0 or server.world.line_free(e["pos"], p["pos"])):
			best = p
			best_d = d
	if best != null:
		e["target"] = best["peer"]
		server.alert(e, best["pos"])
	return best


static func _walk(server, e: Dictionary, def: Dictionary, dir: Vector2, speed: float, delta: float) -> void:
	if dir == Vector2.ZERO:
		return
	if e["effects"].has("slow"):
		speed *= 0.5
	var half = def["radius"] * 0.7
	var step = dir * speed * delta
	var moved = server.world.move_box(e["pos"], step, half)
	if moved.distance_to(e["pos"]) < step.length() * 0.3:
		var side = dir.rotated(PI * 0.5 if e["id"] % 2 == 0 else -PI * 0.5)
		moved = server.world.move_box(e["pos"], side * speed * delta, half)
	e["pos"] = moved


static func _idle(server, e: Dictionary, def: Dictionary, delta: float) -> void:
	if e["investigate"] != null:
		var goal = e["investigate"]
		if e["pos"].distance_to(goal) < 14.0:
			e["investigate"] = null
		else:
			_walk(server, e, def, (goal - e["pos"]).normalized(), def["speed"] * 0.7, delta)
		return
	e["t"] -= delta
	if e["t"] <= 0.0:
		e["t"] = randf_range(1.0, 3.0)
		e["dir"] = Vector2.from_angle(randf() * TAU) if randf() < 0.6 else Vector2.ZERO
		if e["pos"].distance_to(e["home"]) > 64.0:
			e["dir"] = (e["home"] - e["pos"]).normalized()
	_walk(server, e, def, e["dir"], def["speed"] * 0.35, delta)


static func _melee(server, e: Dictionary, def: Dictionary, target: Dictionary, dist: float, dir: Vector2, delta: float) -> void:
	if dist > def["radius"] + 6.0:
		_walk(server, e, def, dir, def["speed"], delta)
	elif e["cd"] <= 0.0:
		e["cd"] = def["cd"]
		Combat.damage_player(server, target, def["damage"], e["pos"], def.get("status", {}))


static func _fast(server, e: Dictionary, def: Dictionary, target: Dictionary, dist: float, dir: Vector2, delta: float) -> void:
	var elite = def.get("elite", false)
	if elite and not e["called"] and e["hp"] < e["max_hp"] * 0.5:
		e["called"] = true
		for k in 2:
			server.spawn_enemy("beetle", e["pos"])
	if e["lunge"] > 0.0:
		e["lunge"] -= delta
		_walk(server, e, def, e["dir"], def["speed"] * 2.8, delta)
		if not e["hit"] and e["pos"].distance_to(target["pos"]) <= def["radius"] + 6.0:
			e["hit"] = true
			Combat.damage_player(server, target, def["damage"], e["pos"] - e["dir"] * 10.0, def.get("status", {}))
		return
	if not elite and e["hp"] < e["max_hp"] * 0.3:
		_walk(server, e, def, -dir, def["speed"], delta)
		return
	if dist < 56.0 and e["cd"] <= 0.0:
		e["cd"] = def["cd"]
		e["lunge"] = 0.3
		e["dir"] = dir
		e["hit"] = false
	elif dist > 44.0:
		_walk(server, e, def, dir, def["speed"], delta)
	else:
		_walk(server, e, def, dir.orthogonal(), def["speed"] * 0.5, delta)


static func _ranged(server, e: Dictionary, def: Dictionary, dist: float, dir: Vector2, delta: float) -> void:
	var sees = server.world.line_free(e["pos"], e["pos"] + dir * dist)
	if dist < 64.0:
		_walk(server, e, def, -dir, def["speed"], delta)
	elif dist > 130.0 or not sees:
		_walk(server, e, def, dir, def["speed"], delta)
	else:
		_walk(server, e, def, dir.orthogonal(), def["speed"] * 0.4, delta)
	if e["cd"] <= 0.0 and sees and dist < 170.0:
		e["cd"] = def["cd"]
		_fire(server, e, def, dir)


static func _heavy(server, e: Dictionary, def: Dictionary, dist: float, dir: Vector2, delta: float) -> void:
	if e["windup"] > 0.0:
		e["windup"] -= delta
		return
	if dist < 34.0 and e["cd"] <= 0.0:
		e["cd"] = def["cd"]
		e["windup"] = 0.9
		server.add_hazard({"shape": "circle", "a": e["pos"], "b": e["pos"], "r": 32.0, "t": 0.9, "dmg": def["damage"]})
	elif dist > 18.0:
		_walk(server, e, def, dir, def["speed"], delta)


static func _fire(server, e: Dictionary, def: Dictionary, dir: Vector2) -> void:
	var shot: Dictionary = def.get("shot", DEFAULT_SHOT)
	Combat.shoot(server, e["pos"] + dir * 6.0, dir * float(shot.get("speed", 130.0)), "enemy", def["damage"], shot.get("dtype", "magic"), shot.get("kind", "spit"), shot.get("status", {}))


## Споровик: подбегает, после запала взрывается, отравляет всех рядом и оставляет облако.
static func _burst(server, e: Dictionary, def: Dictionary, dist: float, dir: Vector2, delta: float) -> void:
	if e["windup"] > 0.0:
		e["windup"] -= delta
		if e["windup"] <= 0.0:
			_explode(server, e, def)
		return
	if dist <= BURST_TRIGGER:
		e["windup"] = BURST_FUSE
		# Урон 0: зона только предупреждает, урон и яд наносит сам взрыв.
		server.add_hazard({"shape": "circle", "a": e["pos"], "b": e["pos"], "r": BURST_RADIUS, "t": BURST_FUSE, "dmg": 0.0})
		server.fx({"kind": "text", "pos": e["pos"], "text": "!", "color": Color.ORANGE})
	else:
		_walk(server, e, def, dir, def["speed"], delta)


static func _explode(server, e: Dictionary, def: Dictionary) -> void:
	var at: Vector2 = e["pos"]
	for p in server.players.values():
		if p["pos"].distance_to(at) <= BURST_RADIUS + 3.0:
			Combat.damage_player(server, p, def["damage"], at, def.get("status", {}))
	server.add_hazard({"shape": "circle", "a": at, "b": at, "r": BURST_RADIUS, "t": BURST_CLOUD_TIME, "dmg": BURST_CLOUD_DAMAGE})
	server.sfx("slam", at)
	# Самоподрыв не даёт опыта (как у призванных существ), добыча остаётся.
	e["minion"] = true
	server.kill_enemy(e)


## Заклинатель: держит дистанцию, бьёт веером снарядов и призывает свиту.
static func _caster(server, e: Dictionary, def: Dictionary, dist: float, dir: Vector2, delta: float) -> void:
	var sees = server.world.line_free(e["pos"], e["pos"] + dir * dist)
	if dist < 72.0:
		_walk(server, e, def, -dir, def["speed"], delta)
	elif dist > 140.0 or not sees:
		_walk(server, e, def, dir, def["speed"], delta)
	else:
		_walk(server, e, def, dir.orthogonal(), def["speed"] * 0.4, delta)
	e["summon_cd"] = float(e.get("summon_cd", 3.0)) - delta
	if e["summon_cd"] <= 0.0:
		e["summon_cd"] = CASTER_SUMMON_CD
		var brood = 0
		for other in server.enemies.values():
			if other.get("owner", 0) == e["id"]:
				brood += 1
		if brood < CASTER_BROOD:
			var at = e["pos"] + Vector2.from_angle(randf() * TAU) * 20.0
			if not server.world.box_free(at, 5.0):
				at = e["pos"]
			var child = server.spawn_enemy("shard_spitter", at)
			child["owner"] = e["id"]
			child["target"] = e["target"]
			server.fx({"kind": "text", "pos": e["pos"], "text": "призыв", "color": Color.SKY_BLUE})
	# Ниже половины здоровья веер становится шире и чаще.
	var angry = e["hp"] < e["max_hp"] * 0.5
	if e["cd"] <= 0.0 and sees and dist < 190.0:
		e["cd"] = def["cd"] * (0.7 if angry else 1.0)
		var count = CASTER_SHOTS + (2 if angry else 0)
		for i in count:
			_fire(server, e, def, dir.rotated((i - (count - 1) * 0.5) * CASTER_SPREAD))
