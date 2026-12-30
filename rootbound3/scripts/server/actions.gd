extends RefCounted
## Проверка и выполнение действий игроков на сервере: добыча, бой, стройка, инвентарь.

const World = preload("res://scripts/world/world.gd")
const Inventory = preload("res://scripts/systems/inventory.gd")
const Crafting = preload("res://scripts/systems/crafting.gd")
const Combat = preload("res://scripts/server/combat.gd")
const Progression = preload("res://scripts/systems/progression.gd")

const REACH = 52.0
const DROP_THROW = 36.0


## Строгие проверки типов для данных, пришедших от клиента.
static func _as_bool(value: Variant, def: bool) -> bool:
	if typeof(value) == TYPE_BOOL:
		return value
	return def


static func _as_int(value: Variant, def: int) -> int:
	if typeof(value) == TYPE_INT:
		return value
	if typeof(value) == TYPE_FLOAT:
		var f = float(value)
		if is_finite(f):
			return int(f)
	return def


static func _as_string(value: Variant, def: String) -> String:
	if typeof(value) == TYPE_STRING:
		return value
	if typeof(value) == TYPE_STRING_NAME:
		return str(value)
	return def


static func held_id(p: Dictionary) -> String:
	var slots: Array = p["inv"].slots
	if slots.is_empty():
		return ""
	var slot = slots[clampi(int(p["sel"]), 0, slots.size() - 1)]
	if slot == null:
		return ""
	return str(slot["id"])


static func use_item(server, p: Dictionary) -> void:
	if p["downed"] or p["cd"] > 0.0:
		return
	var it = Db.item(held_id(p))
	var kind = it.get("type", "")
	if it.get("subtype", "") in ["greatsword", "axe", "dagger", "artifact"]:
		kind = it["subtype"]
	match kind:
		"tool":
			p["cd"] = it["cd"]
			if not _mine(server, p, it):
				p["cd"] /= p["stats"]["atk_spd"]
				_melee(server, p, it)
		"melee", "greatsword", "axe", "dagger":
			p["cd"] = it["cd"] / p["stats"]["atk_spd"]
			_melee(server, p, it)
		"bow":
			_shoot_bow(server, p, it)
		"staff", "artifact":
			_cast(server, p, it)
		"block", "floor":
			p["cd"] = 0.15
			_place(server, p, it)
		"food":
			p["cd"] = 0.8
			_eat(server, p, it)
		"summon":
			p["cd"] = 1.0
			summon(server, p)
		_:
			p["cd"] = 0.4
			if not _mine(server, p, {"power": 4, "tier": 0}):
				p["cd"] /= p["stats"]["atk_spd"]
				_melee(server, p, {"damage": 3, "reach": 18, "arc": 1.4, "dtype": "blunt"})


static func _mine(server, p: Dictionary, pick: Dictionary) -> bool:
	var world = server.world
	var t = World.tile_of(p["target"])
	var center = World.center_of(t.x, t.y)
	if not world.inside(t.x, t.y) or center.distance_to(p["pos"]) > REACH:
		return false
	var block = world.get_block(t.x, t.y)
	if block == 0:
		var floor_def = Db.floors[world.get_floor(t.x, t.y)]
		if not floor_def.has("item"):
			return false
		server.set_tile(t.x, t.y, Db.fid("dirt"), 0)
		server.spawn_drop(floor_def["item"], 1, center)
		return true
	var def = Db.blocks[block]
	if not def.has("hp"):
		return false
	if pick["tier"] < def.get("tier", 0):
		server.fx({"kind": "text", "pos": center, "text": "нужна кирка получше", "color": Color.ORANGE})
		return true
	var idx = t.y * World.W + t.x
	server.damage_map[idx] = server.damage_map.get(idx, 0.0) + pick["power"]
	server.fx({"kind": "hit", "pos": center})
	server.noise(p["pos"], 120.0)
	if server.damage_map[idx] >= def["hp"]:
		break_block(server, t.x, t.y)
		server.grant_xp(p, int(def.get("xp", 0)))
	return true


static func break_block(server, x: int, y: int) -> void:
	var world = server.world
	if not world.inside(x, y):
		return
	var def = world.block_def(x, y)
	var idx = y * World.W + x
	if def.get("interact", "") == "chest":
		if server.chests.has(idx) and not server.chests[idx].is_empty():
			server.damage_map.erase(idx)
			server.message("Сначала опустошите сундук.")
			return
		server.chests.erase(idx)
	server.set_tile(x, y, world.get_floor(x, y), 0)
	for drop in def.get("drops", []):
		if randf() <= drop[3]:
			server.spawn_drop(drop[0], randi_range(int(drop[1]), int(drop[2])), World.center_of(x, y))


## Крит оружия прибавляется один раз, бонусы множителя сохраняются и у кинжала.
static func _roll_hit(p: Dictionary, school: String, base: float, it: Dictionary = {}) -> Dictionary:
	var st = p["stats"]
	var crit = randf() < clampf(st["crit"] + it.get("crit", 0.0), 0.0, 1.0)
	var dmg = base * st[school]
	if school == "magic":
		dmg *= st["elem_dmg"]
	if p["effects"].has("fed"):
		dmg *= 1.1
	if crit:
		dmg *= it.get("crit_mult", 1.5) + st["crit_mult"] - 1.5
	return {"dmg": dmg, "crit": crit}


static func _melee(server, p: Dictionary, it: Dictionary) -> void:
	var subtype = it.get("subtype", it.get("type", "melee"))
	var reach = it.get("reach", 20.0)
	var arc = it.get("arc", 1.5)
	var knock = it.get("knock", 2.0)
	var hits = 1
	match subtype:
		"greatsword":
			arc = maxf(arc, 3.4)
			reach = maxf(reach, 36.0)
		"axe":
			arc = maxf(arc, 2.5)
			knock = maxf(knock, 12.0)
		"dagger":
			arc = minf(arc, 1.3)
			hits = 2
	var aim = p["aim"]
	server.fx({"kind": "swing", "pos": p["pos"], "dir": aim, "reach": reach, "arc": arc})
	for e in server.enemies.values():
		var radius = Db.enemies[e["type"]]["radius"]
		var to = e["pos"] - p["pos"]
		if to.length() > reach + radius:
			continue
		if to.length() > radius + 4.0 and absf(aim.angle_to(to)) > arc * 0.5:
			continue
		if not server.world.line_free(p["pos"], e["pos"]):
			continue
		for i in hits:
			var hit = _roll_hit(p, "melee", float(it.get("damage", 3.0)) / hits, it)
			Combat.damage_enemy(server, e, hit["dmg"], it.get("dtype", "blunt"), p["pos"],
				float(knock) / hits, it.get("status", {}), hit["crit"])
	var front = World.tile_of(p["pos"] + aim * 14.0)
	if server.world.block_def(front.x, front.y).get("key", "") in ["mushroom", "grass", "glowcap", "spore_pod"]:
		break_block(server, front.x, front.y)


static func _shoot_bow(server, p: Dictionary, it: Dictionary) -> void:
	var inv = p["inv"]
	for i in inv.slots.size():
		var slot = inv.slots[i]
		if slot == null or Db.item(slot["id"]).get("type", "") != "ammo":
			continue
		var ammo = Db.item(slot["id"])
		p["cd"] = it["cd"] / p["stats"]["atk_spd"]
		var hit = _roll_hit(p, "ranged", it["damage"] + ammo["damage"], it)
		Combat.shoot(server, p["pos"] + p["aim"] * 6.0, p["aim"] * it["speed"],
			"player", hit["dmg"], it["dtype"], "arrow", ammo.get("status", {}), hit["crit"])
		server.sfx("shoot", p["pos"])
		_consume(p, i)
		return
	p["cd"] = 0.6
	server.fx({"kind": "text", "pos": p["pos"], "text": "нет стрел", "color": Color.ORANGE})


static func _cast(server, p: Dictionary, it: Dictionary) -> void:
	var cost = it.get("mana", 0.0)
	if p["mana"] < cost:
		p["cd"] = 0.4
		server.fx({"kind": "text", "pos": p["pos"], "text": "нет маны", "color": Color.ORANGE})
		return
	p["mana"] -= cost
	p["cd"] = it["cd"] / p["stats"]["atk_spd"]
	var artifact = it.get("subtype", it["type"]) == "artifact"
	var angles = [-0.16, 0.0, 0.16] if artifact else [0.0]
	for angle in angles:
		var dir = p["aim"].rotated(angle)
		var hit = _roll_hit(p, "magic", it["damage"] * (0.45 if artifact else 1.0), it)
		Combat.shoot(server, p["pos"] + dir * 6.0, dir * it.get("speed", 190.0),
			"player", hit["dmg"], "magic", "bolt", it.get("status", {}), hit["crit"])
	server.sfx("cast", p["pos"])


## 0 — R, 1 — F. Проверки выполняются до списания ресурсов.
static func use_ability(server, p: Dictionary, slot_idx: int) -> bool:
	var spec = p.get("spec", "")
	if p["downed"] or not Progression.SPECS.has(spec) or slot_idx < 0 or slot_idx > 1:
		return false
	var ability = Progression.SPECS[spec]["abilities"][slot_idx]
	var timers = p.get("ability_cd", [0.0, 0.0])
	var mana = ability.get("mana", 0.0)
	var stamina = ability.get("stamina", 0.0)
	if timers[slot_idx] > 0.0 or p["mana"] < mana or p["stamina"] < stamina:
		return false
	var at: Vector2 = p["pos"]
	if slot_idx == 1 and spec != "warrior":
		at += (p["target"] - at).limit_length(120.0)
		if not server.world.box_free(at, 1.0) or not server.world.line_free(p["pos"], at):
			return false
	p["mana"] -= mana
	p["stamina"] -= stamina
	timers[slot_idx] = ability["cd"]
	p["ability_cd"] = timers
	match spec:
		"warrior":
			if slot_idx == 0:
				_melee(server, p, {"damage": 44.0, "reach": 46.0, "arc": 3.5, "knock": 10.0,
					"dtype": "blunt", "status": {"kind": "stun", "t": 1.2}})
				server.sfx("slam", at)
			else:
				p["effects"]["parry"] = {"t": 0.8, "dps": 0.0}
				p["effects"]["guard"] = {"t": 4.0, "dps": 0.0}
				server.sfx("block", at)
		"hunter":
			if slot_idx == 0:
				for angle in [-0.25, 0.0, 0.25]:
					var dir = p["aim"].rotated(angle)
					var hit = _roll_hit(p, "ranged", 21.0)
					Combat.shoot(server, at + dir * 6.0, dir * 280.0, "player", hit["dmg"], "pierce", "arrow", {}, hit["crit"])
				server.sfx("shoot", at)
			else:
				server.add_hazard({"kind": "trap", "shape": "circle", "a": at, "b": at,
					"r": 22.0, "t": 6.0, "dmg": 14.0 * p["stats"]["ranged"], "caught": {}})
				server.sfx("place", at)
		"mage":
			_magic_burst(server, p, at, slot_idx == 0)
	return true


static func _magic_burst(server, p: Dictionary, at: Vector2, frost: bool) -> void:
	var radius = 72.0 if frost else 52.0
	var status = {"kind": "slow", "t": 4.0} if frost else {}
	server.sfx("cast", at)
	server.fx({"kind": "swing", "pos": at, "dir": p["aim"], "reach": radius, "arc": TAU})
	for e in server.enemies.values():
		if at.distance_to(e["pos"]) > radius or not server.world.line_free(at, e["pos"]):
			continue
		var base = 22.0 if frost else 40.0
		if not frost and e["effects"].has("slow"):
			base *= 1.35
		var hit = _roll_hit(p, "magic", base)
		Combat.damage_enemy(server, e, hit["dmg"], "magic", at, 0.0, status, hit["crit"])


static func _consume(p: Dictionary, i: int) -> void:
	var slot = p["inv"].slots[i]
	slot["n"] -= 1
	if slot["n"] <= 0:
		p["inv"].slots[i] = null
	p["dirty"] = true


static func _place(server, p: Dictionary, it: Dictionary) -> void:
	var world = server.world
	var t = World.tile_of(p["target"])
	var center = World.center_of(t.x, t.y)
	if not world.inside(t.x, t.y) or center.distance_to(p["pos"]) > REACH:
		return
	if world.get_block(t.x, t.y) != 0:
		return
	if server.boss_id != 0 and center.distance_to(server.arena) <= server.arena_radius + 16.0:
		server.fx({"kind": "text", "pos": center, "text": "корни не дают строить", "color": Color.ORANGE})
		return
	var floor_id = world.get_floor(t.x, t.y)
	if it["type"] == "floor":
		var floor_def = Db.floors[floor_id]
		if floor_def.has("item") or floor_def.has("damage") or floor_def["key"] == "arena":
			return
		server.set_tile(t.x, t.y, Db.fid(it["place"]), 0)
	else:
		var key = it["place"]
		if Db.blocks[Db.bid(key)].get("solid", false) and server.is_occupied(center):
			return
		server.set_tile(t.x, t.y, floor_id, Db.bid(key))
		if key == "chest":
			server.chests[t.y * World.W + t.x] = Inventory.new(20)
	server.sfx("place", center)
	_consume(p, p["sel"])


static func _eat(server, p: Dictionary, it: Dictionary) -> void:
	var heal = it.get("heal", 0.0)
	var mana = it.get("mana_heal", 0.0)
	var buff = it.get("buff", 0.0)
	var st = p["stats"]
	var useful = (heal > 0.0 and p["hp"] < st["max_hp"]) or (mana > 0.0 and p["mana"] < st["max_mana"]) or buff > 0.0
	if not useful:
		return
	p["hp"] = minf(st["max_hp"], p["hp"] + heal)
	p["mana"] = minf(st["max_mana"], p["mana"] + mana)
	if buff > 0.0:
		p["effects"]["fed"] = {"t": buff, "dps": -2.0}
	server.fx({"kind": "text", "pos": p["pos"], "text": "ням", "color": Color.LIGHT_GREEN})
	server.sfx("eat", p["pos"])
	_consume(p, p["sel"])


static func summon(server, p: Dictionary) -> void:
	var t = World.tile_of(p["pos"])
	var altar = false
	for y in range(t.y - 3, t.y + 4):
		for x in range(t.x - 3, t.x + 4):
			if server.world.get_block(x, y) == Db.bid("altar"):
				altar = true
	if not altar:
		server.notify(p, "Тотем нужно использовать у алтаря на арене корней.")
		return
	if server.boss_id != 0 or held_id(p) != "root_totem":
		return
	_consume(p, p["sel"])
	server.start_boss()


static func interact(server, p: Dictionary, tile: Vector2i) -> void:
	if p["downed"]:
		return
	var world = server.world
	var center = World.center_of(tile.x, tile.y)
	if not world.inside(tile.x, tile.y) or center.distance_to(p["pos"]) > REACH:
		return
	var def = world.block_def(tile.x, tile.y)
	var idx = tile.y * World.W + tile.x
	match def.get("interact", ""):
		"door":
			var opened = def["key"] == "door_open"
			if opened and server.is_occupied(center):
				return
			var next_key = "door" if opened else "door_open"
			server.set_tile(tile.x, tile.y, world.get_floor(tile.x, tile.y), Db.bid(next_key))
		"chest":
			if not server.chests.has(idx):
				server.chests[idx] = Inventory.new(20)
			p["chest"] = idx
			p["dirty"] = true
		"altar":
			if held_id(p) == "root_totem":
				summon(server, p)
			else:
				server.notify(p, "Алтарь спит. Возьмите в руку «Тотем пробуждения» (крафт на верстаке).")


static func _container(server, p: Dictionary, cname: String) -> Variant:
	match cname:
		"inv":
			return p["inv"]
		"equip":
			return p["equip"]
		"chest":
			return server.chests.get(p["chest"])
	return null


## Разбирает ссылку ["inv"|"equip"|"chest", номер]. Возвращает [контейнер, номер, имя] или [].
static func _slot_ref(server, p: Dictionary, value: Variant) -> Array:
	if p["downed"] or not value is Array or value.size() != 2:
		return []
	var raw_name = value[0]
	var raw_index = value[1]
	if typeof(raw_name) != TYPE_STRING and typeof(raw_name) != TYPE_STRING_NAME:
		return []
	if typeof(raw_index) != TYPE_INT and typeof(raw_index) != TYPE_FLOAT:
		return []
	var index_value = float(raw_index)
	if not is_finite(index_value):
		return []
	var cname = _as_string(raw_name, "")
	var box = _container(server, p, cname)
	var i = int(index_value)
	if box == null or i < 0 or i >= box.slots.size():
		return []
	return [box, i, cname]


static func move_item(server, p: Dictionary, data: Dictionary) -> void:
	var src = _slot_ref(server, p, data.get("src"))
	var dst = _slot_ref(server, p, data.get("dst"))
	if src.is_empty() or dst.is_empty():
		return
	Inventory.move(src[0], src[1], dst[0], dst[1], _as_bool(data.get("half"), false))
	server.inventory_changed(p)


static func quick_move(server, p: Dictionary, data: Dictionary) -> void:
	var src = _slot_ref(server, p, data.get("src"))
	if src.is_empty():
		return
	var box = src[0]
	var i = src[1]
	if box.slots[i] == null:
		return
	var chest = _container(server, p, "chest")
	if src[2] == "chest" or src[2] == "equip":
		box.quick_to(i, p["inv"])
	elif chest != null:
		box.quick_to(i, chest)
	elif Db.item(box.slots[i]["id"]).has("slot"):
		box.quick_to(i, p["equip"])
	else:
		# Между быстрой панелью и рюкзаком.
		var first = 10 if i < 10 else 0
		var last = box.slots.size() if i < 10 else 10
		for j in range(first, last):
			if box.slots[j] == null:
				Inventory.move(box, i, box, j, false)
				break
	server.inventory_changed(p)


static func sort_container(server, p: Dictionary, data: Dictionary) -> void:
	var raw_which = data.get("which", "inv")
	if typeof(raw_which) != TYPE_STRING and typeof(raw_which) != TYPE_STRING_NAME:
		return
	var cname = _as_string(raw_which, "inv")
	var box = _container(server, p, cname)
	if box == null or cname == "equip":
		return
	box.sort_slots(10 if cname == "inv" else 0)
	server.inventory_changed(p)


static func drop_item(server, p: Dictionary, data: Dictionary) -> void:
	var src = _slot_ref(server, p, data.get("src"))
	if src.is_empty():
		return
	var box = src[0]
	var slot = box.slots[src[1]]
	if slot == null:
		return
	# Бросок на DROP_THROW по прицелу, но только по свободному пути от игрока.
	var at: Vector2 = p["pos"]
	var steps = int(DROP_THROW / 4.0)
	for i in range(1, steps + 1):
		var cand = p["pos"] + p["aim"] * (4.0 * i)
		if not server.world.segment_free(p["pos"], cand, 4.0):
			break
		at = cand
	# Штучная вещь должна попасть на землю вместе с уже выпавшими свойствами.
	if slot.has("rarity") or slot.has("affixes"):
		if not server.has_method("spawn_slot"):
			server.notify(p, "Сервер не поддерживает передачу предметов с модификаторами.")
			return
		server.spawn_slot(slot.duplicate(true), at, 1.5)
	else:
		server.spawn_drop(slot["id"], int(slot["n"]), at, 1.5)
	box.slots[src[1]] = null
	server.inventory_changed(p)


static func craft(server, p: Dictionary, index: int) -> void:
	if p["downed"] or index < 0 or index >= Db.recipes.size():
		return
	var recipe = Db.recipes[index]
	var stations = Crafting.stations_near(server.world, p["pos"])
	if not Crafting.craft(p["inv"], recipe, stations):
		var reason = Crafting.missing(p["inv"], recipe, stations)
		server.notify(p, reason if reason != "" else "Нет места в инвентаре.")
		return
	server.fx({"kind": "text", "pos": p["pos"], "text": "+ " + Db.item_name(recipe["out"]), "color": Color.LIGHT_GREEN})
	server.sfx("craft", p["pos"])
	server.quest(recipe["out"])
	server.inventory_changed(p)
