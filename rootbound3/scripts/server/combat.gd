extends RefCounted
## Урон, эффекты, снаряды и опасные зоны. Выполняется только на сервере.

const Progression = preload("res://scripts/systems/progression.gd")
const World = preload("res://scripts/world/world.gd")
const WEAPONS = ["tool", "melee", "greatsword", "axe", "dagger", "bow", "staff", "artifact"]
const AFFIX_STATS = {
	"crit_dmg": "crit_mult", "atk_spd": "atk_spd", "elem_dmg": "elem_dmg", "move_spd": "move_spd",
	"armor_flat": "armor", "crit_chance": "crit", "hp_pct": "hp_pct", "mana_pct": "mana_pct",
}


static func _apply_affixes(st: Dictionary, slot: Dictionary) -> void:
	for mod in slot.get("affixes", []):
		var stat = AFFIX_STATS.get(mod["k"])
		if stat != null:
			st[stat] += mod["v"]


static func compute_stats(p: Dictionary) -> Dictionary:
	var hero = Db.HEROES[p["hero"]]
	var st = {"max_hp": hero["hp"], "max_mana": hero["mana"], "max_stamina": hero["stamina"], "armor": 0.0, "crit": 0.05, "regen": 0.3, "magic": 1.0, "block": 0.0, "melee": 1.0, "ranged": 1.0, "mana_regen": 4.0, "dodge_cost": 25.0, "crit_mult": 1.5, "atk_spd": 1.0, "move_spd": 1.0, "elem_dmg": 1.0, "hp_pct": 0.0, "mana_pct": 0.0, "cleave_crit": 0.0, "counter_dmg": 1.0, "status_resist": 0.0}
	# Каждый уровень даёт немного здоровья и урона.
	var above = p["level"] - 1
	st["max_hp"] += 5.0 * above
	for key in ["melee", "ranged", "magic"]:
		st[key] += 0.02 * above
	for slot in p["equip"].slots:
		if slot == null:
			continue
		var it = Db.item(slot["id"])
		st["armor"] += it.get("armor", 0.0)
		st["max_hp"] += it.get("hp", 0.0)
		st["crit"] += it.get("crit", 0.0)
		st["regen"] += it.get("regen", 0.0)
		st["max_mana"] += it.get("mana", 0.0)
		st["magic"] += it.get("magic", 0.0)
		st["block"] = maxf(st["block"], it.get("block", 0.0))
		_apply_affixes(st, slot)
	var greatsword = false
	var selected = p.get("sel", 0)
	if p.has("inv") and selected >= 0 and selected < p["inv"].slots.size():
		var held = p["inv"].slots[selected]
		if held != null and Db.item(held["id"]).get("type", "") in WEAPONS:
			_apply_affixes(st, held)
			# Двуручники v0.7 помечены как melee без подтипа.
			var weapon = Db.item(held["id"])
			greatsword = weapon.get("subtype", weapon["type"]) == "greatsword" or held["id"].ends_with("_greatsword")
	var bonuses = Progression.attr_bonuses(p.get("attrs", {}))
	for key in bonuses:
		st[key] += bonuses[key]
	for talent in Db.talents:
		var rank = clampi(int(p["talents"].get(talent["id"], 0)), 0, Progression.max_rank_of(talent))
		for key in talent["stats"]:
			st[key] += talent["stats"][key] * rank
	match p.get("spec", ""):
		"warrior":
			st["block"] += 0.15
		"hunter":
			st["move_spd"] += 0.10
			st["crit"] += 0.06
		"mage":
			st["mana_regen"] *= 1.25
	st["max_hp"] *= 1.0 + st["hp_pct"]
	st["max_mana"] *= 1.0 + st["mana_pct"]
	if greatsword:
		st["crit"] += st["cleave_crit"]
	st["crit"] = clampf(st["crit"], 0.0, 1.0)
	st["block"] = clampf(st["block"], 0.0, 0.9)
	return st


## У пола свой интервал, независимый от защиты после попадания.
static func damage_floor(server, p: Dictionary, amount: float) -> void:
	if p.get("floor_cd", 0.0) > 0.0 or p["downed"] or p["invuln"] > 0.0:
		return
	p["floor_cd"] = 0.35
	damage_player(server, p, amount, p["pos"], {}, false, false)


static func damage_player(server, p: Dictionary, amount: float, source: Vector2, status: Dictionary = {}, ignore_invuln: bool = false, grant_invuln: bool = true) -> void:
	if p["downed"] or (not ignore_invuln and p["invuln"] > 0.0) or amount <= 0.0:
		return
	var st = p["stats"]
	var dmg = amount
	var warrior = p.get("spec", "") == "warrior"
	if warrior and source != p["pos"] and p["effects"].has("parry"):
		p["effects"].erase("parry")
		if grant_invuln:
			p["invuln"] = maxf(p["invuln"], 0.35)
		server.sfx("block", p["pos"])
		_counter(server, p, 35.0, 54.0)
		return
	var counter = false
	if p["blocking"] and p["stamina"] > 5.0:
		var from_dir = (source - p["pos"]).normalized()
		if from_dir.dot(p["aim"]) > 0.3:
			dmg *= 1.0 - st["block"]
			p["stamina"] = maxf(0.0, p["stamina"] - amount * 0.8)
			server.fx({"kind": "text", "pos": p["pos"], "text": "блок", "color": Color.SKY_BLUE})
			server.sfx("block", p["pos"])
			counter = warrior
	var armor = st["armor"]
	if warrior and p["effects"].has("guard"):
		armor += 20.0
	dmg *= 50.0 / (50.0 + armor)
	p["hp"] -= dmg
	if grant_invuln:
		p["invuln"] = maxf(p["invuln"], 0.35)
	server.fx({"kind": "text", "pos": p["pos"], "text": str(ceili(dmg)), "color": Color(1.0, 0.35, 0.35)})
	if not status.is_empty():
		_apply_effect(p, status, 1.0 - st["status_resist"])
	if p["hp"] <= 0.0:
		server.down_player(p)
	elif counter:
		_counter(server, p, 10.0, 32.0)


static func _counter(server, p: Dictionary, base: float, radius: float) -> void:
	var origin = p["pos"]
	var damage = base * p["stats"]["melee"] * p["stats"]["counter_dmg"]
	server.fx({"kind": "swing", "pos": origin, "dir": p["aim"], "reach": radius, "arc": TAU})
	for e in server.enemies.values():
		if origin.distance_to(e["pos"]) <= radius and server.world.line_free(origin, e["pos"]):
			damage_enemy(server, e, damage, "blunt", origin, 6.0)


static func _apply_effect(entity: Dictionary, status: Dictionary, duration_mult: float = 1.0) -> void:
	var kind = status["kind"]
	var previous = entity["effects"].get(kind, {})
	var dps = float(status.get("dps", 0.0))
	entity["effects"][kind] = {
		"t": maxf(status["t"] * duration_mult, previous.get("t", 0.0)),
		"dps": maxf(dps, previous.get("dps", dps)),
	}


static func damage_enemy(server, e: Dictionary, amount: float, dtype: String, source: Vector2, knock: float = 0.0, status: Dictionary = {}, crit: bool = false) -> void:
	if not server.enemies.has(e["id"]):
		return
	var def = Db.enemies[e["type"]]
	var dmg = amount * (1.0 - def.get("resist", {}).get(dtype, 0.0))
	e["hp"] -= dmg
	e["flash"] = 0.15
	var label = str(ceili(dmg)) + ("!" if crit else "")
	server.fx({"kind": "text", "pos": e["pos"], "text": label, "color": Color.GOLD if crit else Color.WHITE})
	var is_boss = def["ai"] == "boss"
	if knock > 0.0 and not is_boss:
		var push = (e["pos"] - source).normalized() * knock
		e["pos"] = server.world.move_box(e["pos"], push, def["radius"] * 0.7)
	if not status.is_empty():
		if status["kind"] == "stun":
			if not is_boss:
				e["stun"] = maxf(e["stun"], status["t"])
		else:
			_apply_effect(e, status)
	server.alert(e, source)
	if e["hp"] <= 0.0:
		server.kill_enemy(e)


## Тикает яды, кровотечения и бонусы (отрицательный dps лечит).
static func update_effects(entity: Dictionary, delta: float) -> void:
	if entity.has("ability_cd"):
		var timers = entity["ability_cd"]
		for i in timers.size():
			timers[i] = maxf(0.0, timers[i] - delta)
	if entity.has("floor_cd"):
		entity["floor_cd"] = maxf(0.0, entity["floor_cd"] - delta)
	for kind in entity["effects"].keys():
		var effect = entity["effects"][kind]
		entity["hp"] -= effect["dps"] * minf(delta, effect["t"])
		effect["t"] -= delta
		if effect["t"] <= 0.0:
			entity["effects"].erase(kind)


static func shoot(server, pos: Vector2, vel: Vector2, team: String, dmg: float, dtype: String, kind: String, status: Dictionary = {}, crit: bool = false) -> void:
	var id = server.new_id()
	server.projectiles[id] = {"id": id, "pos": pos, "vel": vel, "team": team, "dmg": dmg, "dtype": dtype, "kind": kind, "status": status, "crit": crit, "ttl": 3.0}


static func update_projectiles(server, delta: float) -> void:
	for pr in server.projectiles.values():
		# Снаряд мог быть убран end_boss при убийстве босса другим снарядом в этом же тике.
		if not server.projectiles.has(pr["id"]):
			continue
		var start: Vector2 = pr["pos"]
		var finish: Vector2 = start + pr["vel"] * minf(delta, pr["ttl"])
		pr["ttl"] -= delta
		var friendly = pr["team"] == "player"
		var targets = server.enemies if friendly else server.players
		var hit = null
		var first = INF
		for target in targets.values():
			if not friendly and (target["downed"] or target["invuln"] > 0.0):
				continue
			var radius = Db.enemies[target["type"]]["radius"] + 3.0 if friendly else 7.0
			var fraction = 0.0
			if start.distance_squared_to(target["pos"]) > radius * radius:
				fraction = Geometry2D.segment_intersects_circle(start, finish, target["pos"], radius)
			if fraction >= 0.0 and fraction < first:
				hit = target
				first = fraction
		var end = finish if hit == null else start.lerp(finish, first)
		var tile = World.tile_of(end)
		if server.world.is_solid(tile.x, tile.y) or not server.world.line_free(start, end):
			server.projectiles.erase(pr["id"])
			continue
		pr["pos"] = end
		if hit == null:
			if pr["ttl"] <= 0.0:
				server.projectiles.erase(pr["id"])
			continue
		server.projectiles.erase(pr["id"])
		if friendly:
			damage_enemy(server, hit, pr["dmg"], pr["dtype"], end - pr["vel"] * 0.1, 3.0, pr["status"], pr["crit"])
		else:
			damage_player(server, hit, pr["dmg"], end - pr["vel"] * 0.2, pr["status"])


## Зона капкана действует один раз на каждого вошедшего врага.
static func _tick_trap(server, h: Dictionary) -> void:
	for e in server.enemies.values():
		if h["caught"].has(e["id"]) or h["a"].distance_to(e["pos"]) > h["r"] + Db.enemies[e["type"]]["radius"]:
			continue
		if not server.world.line_free(h["a"], e["pos"]):
			continue
		h["caught"][e["id"]] = true
		# Используем серверный таймер остановки AI. Босс невосприимчив к обездвиживанию.
		if Db.enemies[e["type"]]["ai"] != "boss":
			e["stun"] = maxf(e["stun"], 2.0)
		damage_enemy(server, e, h["dmg"], "pierce", h["a"], 0.0, {"kind": "bleed", "t": 4.0, "dps": 6.0})


static func update_hazards(server, delta: float) -> void:
	for h in server.hazards.duplicate():
		if server.hazards.is_empty():
			break
		h["t"] -= delta
		if h.get("kind") == "trap":
			_tick_trap(server, h)
			if h["t"] <= 0.0:
				server.hazards.erase(h)
			continue
		if h["t"] > 0.0:
			continue
		server.hazards.erase(h)
		if h["dmg"] <= 0.0:
			continue
		for p in server.players.values():
			var closest = h["a"]
			if h["shape"] == "line":
				closest = Geometry2D.get_closest_point_to_segment(p["pos"], h["a"], h["b"])
			if p["pos"].distance_to(closest) <= h["r"] + 3.0:
				damage_player(server, p, h["dmg"], h["a"])
