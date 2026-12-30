extends Node
## Авторитетная симуляция мира. Клиенты присылают только намерения;
## здоровье, урон, добыча, инвентари, стройка, боссы и сохранения решаются здесь.

const World = preload("res://scripts/world/world.gd")
const WorldGen = preload("res://scripts/world/world_gen.gd")
const Inventory = preload("res://scripts/systems/inventory.gd")
const SaveSystem = preload("res://scripts/systems/save_system.gd")
const Combat = preload("res://scripts/server/combat.gd")
const Actions = preload("res://scripts/server/actions.gd")
const EnemyAI = preload("res://scripts/ai/enemy_ai.gd")
const BossAI = preload("res://scripts/ai/boss_ai.gd")
const Progression = preload("res://scripts/systems/progression.gd")

const EQUIP_SLOTS = ["helmet", "chest", "legs", "boots", "gloves", "offhand", "amulet", "ring", "ring"]
const VIEW_DIST = 420.0
const MAX_ENEMIES = 45
## Опыт получают все игроки рядом с побеждённым врагом, без деления.
const XP_RANGE = 360.0
## Версия формата сохранения. При смене формата миграция добавляется в _migrate_save.
const SAVE_VERSION = 2
## Проверка движения: бюджет перемещения игрока (px) без фиксированной прибавки за пакет.
const MOVE_ELAPSED_CAP = 0.25
const MOVE_CREDIT_TIME = 0.15
const MOVE_CREDIT_SLACK = 4.0
const MOVE_START_CREDIT = 8.0
const INPUT_MIN_DT = 0.008
## Клиент уклоняется 0.18 с; сервер даёт запас на пинг и порядок пакетов.
const DODGE_MOVE_TIME = 0.22
const DODGE_SPEED = 230.0
## Сетевая безопасность: таймаут hello, лимиты частоты и задержка отключения после reject.
const HELLO_TIMEOUT = 10.0
const MSG_RATE = 30.0
const MSG_BURST = 60.0
const PENDING_RATE = 5.0
const PENDING_BURST = 10.0
const KICK_DELAY = 0.25
## Подбор добычи с земли и бросок Q.
const DROP_PICKUP_RADIUS = 24.0
const DROP_REACH = 9.0
const DROP_MAGNET_SPEED = 140.0

var game = null
var world = null
var world_name: String = ""
var seed_value: int = 0
var spawn: Vector2 = Vector2.ZERO
var arena: Vector2 = Vector2.ZERO
var arena_radius: float = 192.0
var players: Dictionary = {}
var records: Dictionary = {}
var enemies: Dictionary = {}
var projectiles: Dictionary = {}
var drops: Dictionary = {}
var hazards: Array = []
var chests: Dictionary = {}
var damage_map: Dictionary = {}
var flags: Dictionary = {}
var explored: PackedByteArray = PackedByteArray()
var boss_id: int = 0
var boss_kills: int = 0
var arena_backup: Dictionary = {}
## Пиры, ещё не вошедшие в мир: peer → {since, tokens, time}.
var _pending: Dictionary = {}
## Запланированные отключения после reject: peer → время (сек).
var _kick_at: Dictionary = {}

var _next_id: int = 1
var _tile_queue: Array = []
var _snap_left: float = 0.0
var _spawn_left: float = 3.0
var _save_left: float = 60.0
var _explore_left: float = 0.0


# ---------------- мир и сохранения ----------------

func open_world(new_name: String, seed_if_new: int) -> bool:
	if not SaveSystem.has_save(new_name):
		_generate(seed_if_new)
		if world == null:
			return false
		world_name = new_name
		if not save():
			world = null
			return false
		_populate()
		return true
	# Инспектируем .sav и .bak с защитой от отката более новой версии мира.
	var inspected = SaveSystem.read_inspect(new_name, SAVE_VERSION)
	if int(inspected.get("future_version", 0)) > 0:
		push_warning("Мир «%s» создан в более новой версии (v%d > v%d)." % [new_name, int(inspected["future_version"]), SAVE_VERSION])
		return false
	for candidate in inspected.get("candidates", []):
		if _restore(candidate["data"]):
			world_name = new_name
			if candidate["source"] == "bak":
				SaveSystem.promote_backup(new_name)
			_populate()
			return true
	return false


func _generate(value: int) -> void:
	seed_value = value
	var result = WorldGen.generate(value)
	world = result["world"]
	spawn = result["spawn"]
	arena = result["arena"]
	explored.resize(World.W * World.H)
	explored.fill(0)
	for idx in result["chests"]:
		var box = Inventory.new(20)
		for entry in result["chests"][idx]:
			var item_id = str(entry[0])
			var cnt = int(entry[1])
			if cnt == 1 and Inventory.max_stack(item_id) == 1:
				box.add_slot(Inventory.roll_equipment(item_id))
			else:
				box.add(item_id, cnt)
		chests[idx] = box


## Миграции формата сохранения. Возвращает {} при ошибке или неизвестной версии.
## Новые миграции добавляются сюда; каждая версия преобразует данные из предыдущей.
func _migrate_save(data: Dictionary, ver: int) -> Dictionary:
	if ver > SAVE_VERSION or ver < 1:
		return {}
	var out = data.duplicate(true)
	if ver == 1:
		out["version"] = 2
	return out


## Проверяет, что значение — конечный Vector2 в границах карты. Возвращает Vector2 или null.
func _valid_point(value: Variant) -> Variant:
	if typeof(value) != TYPE_VECTOR2:
		return null
	var point: Vector2 = value
	if not point.is_finite():
		return null
	if point.x < 0.0 or point.y < 0.0 or point.x > World.W * World.T or point.y > World.H * World.T:
		return null
	return point


## Полностью валидирует сохранение до любого изменения полей сервера.
func _restore(data: Dictionary) -> bool:
	# Версия формата.
	var raw_ver = data.get("version", 1)
	if typeof(raw_ver) != TYPE_INT and typeof(raw_ver) != TYPE_FLOAT:
		return false
	var ver_value = float(raw_ver)
	if not is_finite(ver_value) or ver_value != floorf(ver_value):
		return false
	var migrated = _migrate_save(data, int(ver_value))
	if migrated.is_empty():
		return false
	data = migrated
	# Seed, точка появления и арена.
	var raw_seed = data.get("seed")
	if typeof(raw_seed) != TYPE_INT and typeof(raw_seed) != TYPE_FLOAT:
		return false
	var seed_f = float(raw_seed)
	if not is_finite(seed_f):
		return false
	var new_seed = int(seed_f)
	var new_spawn = _valid_point(data.get("spawn"))
	if new_spawn == null:
		return false
	var new_arena = _valid_point(data.get("arena"))
	if new_arena == null:
		return false
	# Карта в отдельном объекте: текущий world не трогаем до успеха.
	var new_world = World.new()
	if not new_world.deserialize(data):
		return false
	# Индексы тайлов должны существовать в Db, иначе мир упадёт при первом обращении.
	for i in World.W * World.H:
		if new_world.floor_t[i] >= Db.floors.size() or new_world.block_t[i] >= Db.blocks.size():
			return false
	# Исследованная область.
	var raw_explored = data.get("explored")
	if typeof(raw_explored) != TYPE_PACKED_BYTE_ARRAY:
		return false
	var packed_explored: PackedByteArray = raw_explored
	var new_explored: PackedByteArray = packed_explored.decompress(World.W * World.H, FileAccess.COMPRESSION_DEFLATE)
	if new_explored.size() != World.W * World.H:
		return false
	# Записи игроков (безопасно читаются при входе в join) и флаги.
	var raw_players = data.get("players")
	if not raw_players is Dictionary:
		return false
	var raw_flags = data.get("flags")
	if not raw_flags is Dictionary:
		return false
	var raw_boss_kills = data.get("boss_kills", 0)
	if typeof(raw_boss_kills) != TYPE_INT and typeof(raw_boss_kills) != TYPE_FLOAT:
		return false
	var boss_f = float(raw_boss_kills)
	if not is_finite(boss_f) or boss_f < 0.0:
		return false
	var new_boss_kills = int(boss_f)
	# Сундуки: ключ — номер тайла в диапазоне карты, значение — массив слотов.
	var raw_chests = data.get("chests")
	if not raw_chests is Dictionary:
		return false
	var new_chests = {}
	for raw_idx in raw_chests:
		if typeof(raw_idx) != TYPE_INT and typeof(raw_idx) != TYPE_FLOAT:
			continue
		var idx_value = float(raw_idx)
		if not is_finite(idx_value) or idx_value != floorf(idx_value):
			continue
		var idx = int(idx_value)
		if idx < 0 or idx >= World.W * World.H:
			continue
		var raw_box = raw_chests[raw_idx]
		if not raw_box is Array:
			continue
		var box = Inventory.new(20)
		box.from_data(raw_box)
		new_chests[idx] = box
	# Добыча на земле: [item, n, pos] или [slot_dict, n, pos]; некорректные записи пропускаем.
	var raw_drops = data.get("drops", [])
	if not raw_drops is Array:
		return false
	var new_drops = []
	for raw_drop in raw_drops:
		if not raw_drop is Array or raw_drop.size() < 3:
			continue
		var drop_pos = _valid_point(raw_drop[2])
		if drop_pos == null:
			continue
		if raw_drop[0] is Dictionary:
			var tmp = Inventory.new(1)
			tmp.from_data([raw_drop[0]])
			if tmp.slots[0] != null:
				new_drops.append(tmp.slots[0])
				new_drops[new_drops.size() - 1] = [tmp.slots[0], drop_pos]
			continue
		var raw_item = raw_drop[0]
		if typeof(raw_item) != TYPE_STRING and typeof(raw_item) != TYPE_STRING_NAME:
			continue
		var item_id = str(raw_item)
		if not Db.items.has(item_id):
			continue
		var raw_count = raw_drop[1]
		if typeof(raw_count) != TYPE_INT and typeof(raw_count) != TYPE_FLOAT:
			continue
		var count_f = float(raw_count)
		if not is_finite(count_f) or count_f < 1.0:
			continue
		new_drops.append([Inventory.make_slot(item_id, int(count_f)), drop_pos])
	# Все проверки пройдены — только теперь применяем состояние.
	seed_value = new_seed
	world = new_world
	spawn = new_spawn
	arena = new_arena
	records = raw_players
	flags = raw_flags
	boss_kills = new_boss_kills
	explored = new_explored
	chests = new_chests
	for d in new_drops:
		spawn_slot(d[0], d[1], 1.0)
	return true


func save() -> bool:
	if world == null:
		return false
	var floor_copy = world.floor_t.duplicate()
	var block_copy = world.block_t.duplicate()
	# Незаконченный бой не должен попасть в сохранение: пишем арену в исходном виде.
	for idx in arena_backup:
		floor_copy[idx] = arena_backup[idx][0]
		block_copy[idx] = arena_backup[idx][1]
	var all_records = records.duplicate(true)
	for p in players.values():
		var rec = _record(p)
		if SaveSystem.is_valid_token(p.get("token", "")):
			rec["claimed_by"] = true
			all_records["tok:" + p["token"]] = {"pos": p["pos"], "downed": p["downed"], "bleed": p["bleed"], "nick": p["nick"]}
		all_records[p["nick"]] = rec
	var chest_data = {}
	for idx in chests:
		chest_data[idx] = chests[idx].to_data()
	var drop_data = []
	for d in drops.values():
		if d.has("slot") and d["slot"] is Dictionary and (d["slot"].has("rarity") or d["slot"].has("affixes")):
			drop_data.append([d["slot"].duplicate(true), d["n"], d["pos"]])
		else:
			drop_data.append([d["item"], d["n"], d["pos"]])
	var world_ok = SaveSystem.write(world_name, {
		"version": SAVE_VERSION, "seed": seed_value, "spawn": spawn, "arena": arena,
		"floor": floor_copy.compress(FileAccess.COMPRESSION_DEFLATE),
		"block": block_copy.compress(FileAccess.COMPRESSION_DEFLATE),
		"explored": explored.compress(FileAccess.COMPRESSION_DEFLATE),
		"players": all_records, "chests": chest_data, "drops": drop_data,
		"flags": flags, "boss_kills": boss_kills,
	})
	var chars_ok = true
	if world_ok:
		for p in players.values():
			if SaveSystem.is_valid_token(p.get("token", "")):
				if not SaveSystem.save_character(p["token"], _char_record(p)):
					chars_ok = false
	var ok = world_ok and chars_ok
	if not ok and players.has(1):
		notify(players[1], "Ошибка сохранения! Проверьте место на диске.")
	return ok


func _record(p: Dictionary) -> Dictionary:
	return {"version": SAVE_VERSION, "hero": p["hero"], "pos": p["pos"], "hp": p["hp"],
		"downed": p["downed"], "bleed": p["bleed"],
		"inv": p["inv"].to_data(), "equip": p["equip"].to_data(),
		"level": p["level"], "xp": p["xp"], "talents": p["talents"].duplicate(),
		"attrs": p["attrs"].duplicate(), "spec": p["spec"]}


func _char_record(p: Dictionary) -> Dictionary:
	return {"version": SAVE_VERSION, "nick": p["nick"], "hero": p["hero"], "hp": p["hp"],
		"downed": p["downed"], "bleed": p["bleed"],
		"inv": p["inv"].to_data(), "equip": p["equip"].to_data(),
		"level": p["level"], "xp": p["xp"], "talents": p["talents"].duplicate(),
		"attrs": p["attrs"].duplicate(), "spec": p["spec"]}


# ---------------- игроки ----------------

func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _safe_hero(value: Variant) -> String:
	if typeof(value) == TYPE_STRING and Db.HEROES.has(value):
		return value
	return "scout"


## Оставляет только известные таланты с целым рангом в допустимых пределах.
func _safe_talents(raw: Variant) -> Dictionary:
	var result = {}
	if not raw is Dictionary:
		return result
	var known = {}
	for talent in Db.talents:
		known[talent["id"]] = true
	for key in raw:
		if typeof(key) != TYPE_STRING and typeof(key) != TYPE_STRING_NAME:
			continue
		var id = str(key)
		if not known.has(id):
			continue
		var raw_rank = raw[key]
		if typeof(raw_rank) != TYPE_INT and typeof(raw_rank) != TYPE_FLOAT:
			continue
		var rank_f = float(raw_rank)
		if not is_finite(rank_f) or rank_f <= 0.0:
			continue
		var rank = clampi(int(rank_f), 0, Progression.MAX_RANK)
		if rank > 0:
			result[id] = rank
	return result


func _safe_attrs(raw: Variant) -> Dictionary:
	var result = {"vitality": 0, "endurance": 0, "intelligence": 0, "accuracy": 0}
	if not raw is Dictionary:
		return result
	for key in Progression.ATTRS:
		var v = Actions._as_int(raw.get(key), 0)
		result[key] = maxi(0, v)
	return result


func _safe_spec(raw: Variant) -> String:
	if typeof(raw) == TYPE_STRING and Progression.SPECS.has(raw):
		return raw
	return ""


func join(peer: int, nick: String, hero: String, token: String = "") -> void:
	nick = nick.strip_edges().left(16)
	if nick == "":
		nick = "Игрок"
	if peer == 1 and not SaveSystem.is_valid_token(token):
		token = Net.get_client_token()
	# Вытесняем зависшее соединение того же клиента по токену (мгновенный перезаход после обрыва).
	if SaveSystem.is_valid_token(token):
		for other_peer in players.keys():
			if players[other_peer].get("token", "") == token:
				if other_peer == 1:
					_reject(peer, "Этот персонаж уже в игре на хосте.")
					return
				remove_player(other_peer)
				game.kick_peer(other_peer)
				break
	for other in players.values():
		if other["nick"] == nick:
			_reject(peer, "Ник «%s» уже занят в этом мире. Укажите другой." % nick)
			return
	if players.size() >= Net.MAX_PLAYERS:
		_reject(peer, "Сервер заполнен.")
		return
	_pending.erase(peer)
	var now = _now()
	var char_rec: Dictionary = {}
	var has_char = SaveSystem.is_valid_token(token) and SaveSystem.has_character(token)
	if has_char:
		char_rec = SaveSystem.load_character(token)
		if char_rec.is_empty():
			_reject(peer, "Файл персонажа повреждён.")
			return
	var tok_key = "tok:" + token
	var world_pos_rec: Dictionary = records[tok_key] if (SaveSystem.is_valid_token(token) and records.has(tok_key) and records[tok_key] is Dictionary) else {}
	var legacy_known = false
	if not has_char and records.has(nick) and records[nick] is Dictionary:
		var cand: Dictionary = records[nick]
		if int(cand.get("version", 1)) < 2 and not cand.get("claimed_by", false):
			legacy_known = true
			cand["claimed_by"] = true
	var known = has_char or legacy_known
	var record: Dictionary = char_rec if has_char else (records[nick] if legacy_known else {})
	if known:
		hero = _safe_hero(record.get("hero"))
	else:
		hero = _safe_hero(hero)
	var p = {
		"peer": peer, "nick": nick, "token": token, "hero": hero, "pos": spawn, "aim": Vector2.RIGHT, "target": spawn,
		"inv": Inventory.new(40), "equip": Inventory.new(EQUIP_SLOTS.size(), EQUIP_SLOTS),
		"sel": 0, "cd": 0.0, "use": false, "blocking": false, "reviving": false,
		"downed": false, "bleed": 0.0, "revive": 0.0, "invuln": 2.0, "dodge": 0.0, "floor_cd": 0.0,
		"effects": {}, "chest": -1, "dirty": false, "last_input": now,
		"stats": {}, "hp": 1.0, "mana": 0.0, "stamina": 0.0,
		"level": 1, "xp": 0, "talents": {}, "attrs": _safe_attrs({}), "spec": "", "ability_cd": [0.0, 0.0],
		# Транзиентные поля: в сохранение не пишутся.
		"move_credit": MOVE_START_CREDIT, "last_tile": World.tile_of(spawn), "dodge_move": 0.0,
		"msg_tokens": MSG_BURST, "msg_time": now, "respec_cd": 0.0, "save_cd": 0.0,
	}
	if known:
		# Записи из сохранения читаем безопасно: любое некорректное поле заменяется значением по умолчанию.
		p["level"] = clampi(Actions._as_int(record.get("level"), 1), 1, Progression.MAX_LEVEL)
		p["xp"] = maxi(0, Actions._as_int(record.get("xp"), 0))
		p["talents"] = _safe_talents(record.get("talents"))
		p["attrs"] = _safe_attrs(record.get("attrs"))
		p["spec"] = _safe_spec(record.get("spec"))
		var raw_inv = record.get("inv")
		if raw_inv is Array:
			p["inv"].from_data(raw_inv)
		var raw_equip = record.get("equip")
		if raw_equip is Array:
			p["equip"].from_data(raw_equip)
		var pos_src = world_pos_rec if not world_pos_rec.is_empty() else record
		var saved_pos = _valid_point(pos_src.get("pos"))
		if saved_pos != null and world.box_free(saved_pos, 5.0):
			p["pos"] = saved_pos
	else:
		for entry in [["old_pickaxe", 1], ["club", 1], ["torch", 5], ["mushroom", 3]]:
			p["inv"].add(entry[0], entry[1])
	p["last_tile"] = World.tile_of(p["pos"])
	p["stats"] = Combat.compute_stats(p)
	var max_hp = p["stats"]["max_hp"]
	p["hp"] = max_hp
	if known:
		var down_src = world_pos_rec if world_pos_rec.has("downed") else record
		if Actions._as_bool(down_src.get("downed"), false):
			p["downed"] = true
			p["hp"] = 0.0
			var raw_bleed = down_src.get("bleed", 15.0)
			var bleed_f = float(raw_bleed) if (typeof(raw_bleed) == TYPE_INT or typeof(raw_bleed) == TYPE_FLOAT) and is_finite(float(raw_bleed)) else 15.0
			p["bleed"] = clampf(bleed_f, 3.0, 25.0)
		else:
			var raw_hp = record.get("hp")
			if typeof(raw_hp) == TYPE_INT or typeof(raw_hp) == TYPE_FLOAT:
				var hp_f = float(raw_hp)
				if is_finite(hp_f):
					p["hp"] = clampf(hp_f, max_hp * 0.25, max_hp)
	p["mana"] = p["stats"]["max_mana"]
	p["stamina"] = p["stats"]["max_stamina"]
	players[peer] = p

	# Игрок получает только исследованную часть карты; новые тайлы уйдут через tiles.
	_reveal_around(p, true)
	var data = world.serialize_masked(explored)
	data["pos"] = p["pos"]
	data["spawn"] = spawn
	data["arena"] = arena
	data["explored"] = explored.compress(FileAccess.COMPRESSION_DEFLATE)
	data["flags"] = flags.duplicate()
	game.to_peer(peer, "welcome", data)
	_send_self(p)
	message("%s присоединяется к экспедиции." % nick)


func remove_player(peer: int) -> void:
	_pending.erase(peer)
	_kick_at.erase(peer)
	if not players.has(peer):
		return
	var p = players[peer]
	var rec = _record(p)
	if SaveSystem.is_valid_token(p.get("token", "")):
		rec["claimed_by"] = true
		records["tok:" + p["token"]] = {"pos": p["pos"], "downed": p["downed"], "bleed": p["bleed"], "nick": p["nick"]}
	records[p["nick"]] = rec
	var token = str(p.get("token", ""))
	var char_data = _char_record(p)
	players.erase(peer)
	message("%s отключился. Персонаж сохранён." % p["nick"])
	if save() and SaveSystem.is_valid_token(token):
		SaveSystem.save_character(token, char_data)


## Вызывается по сигналу peer_connected: заводим таймер ожидания hello.
func peer_connected(peer: int) -> void:
	if players.has(peer) or _pending.has(peer):
		return
	var now = _now()
	_pending[peer] = {"since": now, "tokens": PENDING_BURST, "time": now}


func _schedule_kick(peer: int) -> void:
	if peer == 1 or _kick_at.has(peer):
		return
	_kick_at[peer] = _now() + KICK_DELAY


func _reject(peer: int, reason: String) -> void:
	_pending.erase(peer)
	game.to_peer(peer, "reject", {"reason": reason})
	_schedule_kick(peer)


func _take_token(store: Dictionary, tokens_key: String, time_key: String, rate: float, burst: float) -> bool:
	var now = _now()
	var tokens = float(store.get(tokens_key, burst))
	var last = float(store.get(time_key, now))
	tokens = minf(burst, tokens + maxf(0.0, now - last) * rate)
	store[time_key] = now
	if tokens < 1.0:
		store[tokens_key] = tokens
		return false
	store[tokens_key] = tokens - 1.0
	return true


func handle(peer: int, kind: String, data: Dictionary) -> void:
	if world == null:
		return
	if kind == "hello":
		# После reject пир не принимаем; уже вошедшего игрока повторный hello игнорируем.
		if _kick_at.has(peer) or players.has(peer):
			return
		var raw_ver = data.get("ver")
		if typeof(raw_ver) != TYPE_INT and typeof(raw_ver) != TYPE_FLOAT:
			_reject(peer, "Версии игры не совпадают.")
			return
		var ver_value = float(raw_ver)
		if not is_finite(ver_value) or ver_value != float(Net.VERSION):
			_reject(peer, "Версии игры не совпадают.")
			return
		var raw_nick = data.get("nick")
		var raw_hero = data.get("hero")
		var raw_token = data.get("token")
		if typeof(raw_nick) != TYPE_STRING or typeof(raw_hero) != TYPE_STRING or not SaveSystem.is_valid_token(raw_token):
			_reject(peer, "Некорректные данные подключения.")
			return
		join(peer, raw_nick, raw_hero, str(raw_token))
		return
	if not players.has(peer):
		if _kick_at.has(peer):
			return
		# Пир без hello: ограничиваем частоту, при флуде отключаем.
		if not _pending.has(peer):
			var now0 = _now()
			_pending[peer] = {"since": now0, "tokens": PENDING_BURST, "time": now0}
		if not _take_token(_pending[peer], "tokens", "time", PENDING_RATE, PENDING_BURST):
			_reject(peer, "Превышен лимит запросов.")
		return
	var p = players[peer]
	# Надёжные сообщения ограничены token bucket; input (ненадёжный поток) его не тратит.
	if kind != "input" and not _take_token(p, "msg_tokens", "msg_time", MSG_RATE, MSG_BURST):
		return
	match kind:
		"input":
			_apply_input(p, data)
		"use":
			_apply_aim(p, data)
			Actions.use_item(self, p)
		"interact":
			var tile = data.get("tile")
			if typeof(tile) == TYPE_VECTOR2I:
				Actions.interact(self, p, tile)
		"dodge":
			_dodge(p)
		"move":
			Actions.move_item(self, p, data)
		"quick":
			Actions.quick_move(self, p, data)
		"sort":
			Actions.sort_container(self, p, data)
		"drop":
			Actions.drop_item(self, p, data)
		"craft":
			var recipe = data.get("recipe")
			if typeof(recipe) == TYPE_INT or typeof(recipe) == TYPE_FLOAT:
				var recipe_f = float(recipe)
				if is_finite(recipe_f):
					Actions.craft(self, p, int(recipe_f))
		"talent":
			var talent_id = data.get("id")
			if typeof(talent_id) == TYPE_STRING:
				learn_talent(p, talent_id)
		"stat":
			var attr = data.get("attr")
			if typeof(attr) == TYPE_STRING and Progression.can_add_attr(p["level"], p["attrs"], attr):
				p["attrs"][attr] = int(p["attrs"].get(attr, 0)) + 1
				inventory_changed(p)
		"spec":
			var sp = data.get("spec")
			if typeof(sp) == TYPE_STRING and Progression.SPECS.has(sp) and sp != p["spec"]:
				var cost = Progression.respec_cost(p["spec"], sp)
				if cost > 0:
					if p["inv"].count(Progression.RESPEC_ITEM) < cost or not p["inv"].remove(Progression.RESPEC_ITEM, cost):
						notify(p, "Для смены специализации нужно %d × %s." % [cost, Db.item_name(Progression.RESPEC_ITEM)])
						return
				p["spec"] = sp
				p["ability_cd"] = [0.0, 0.0]
				inventory_changed(p)
				notify(p, "Выбрана специализация: %s." % Progression.SPECS[sp]["name"])
		"ability":
			if not p["downed"]:
				var slot_idx = Actions._as_int(data.get("slot"), -1)
				if Actions.use_ability(self, p, slot_idx):
					p["dirty"] = true
		"respec":
			if p["downed"] or p["respec_cd"] > 0.0:
				return
			p["respec_cd"] = 0.5
			var cost = Progression.respec_cost(p["spec"])
			if cost > 0:
				if p["inv"].count(Progression.RESPEC_ITEM) < cost or not p["inv"].remove(Progression.RESPEC_ITEM, cost):
					notify(p, "Для сброса нужно %d × %s." % [cost, Db.item_name(Progression.RESPEC_ITEM)])
					return
			p["talents"] = {}
			p["attrs"] = _safe_attrs({})
			p["spec"] = ""
			p["ability_cd"] = [0.0, 0.0]
			inventory_changed(p)
			notify(p, "Таланты, характеристики и специализация сброшены.")
		"close_chest":
			p["chest"] = -1
			p["dirty"] = true
		"save":
			if peer != 1 or p["save_cd"] > 0.0:
				return
			p["save_cd"] = 1.0
			if save():
				notify(p, "Мир сохранён.")


func _apply_aim(p: Dictionary, data: Dictionary) -> void:
	var sel = data.get("sel")
	if typeof(sel) == TYPE_INT:
		var sel_int: int = clampi(sel, 0, 9)
		if sel_int != p["sel"]:
			p["sel"] = sel_int
			p["stats"] = Combat.compute_stats(p)
	var target = data.get("target")
	if typeof(target) == TYPE_VECTOR2:
		var t: Vector2 = target
		if t.is_finite():
			var clamped = Vector2(clampf(t.x, 0.0, World.W * World.T), clampf(t.y, 0.0, World.H * World.T))
			p["target"] = clamped
			var dir = clamped - p["pos"]
			if dir != Vector2.ZERO:
				p["aim"] = dir.normalized()


func _move_speed(p: Dictionary) -> float:
	if p["dodge_move"] > 0.0:
		return DODGE_SPEED
	var speed: float = Db.HEROES[p["hero"]]["speed"] * float(p["stats"].get("move_spd", 1.0))
	if p["blocking"]:
		speed *= 0.45
	if p["effects"].has("slow"):
		speed *= 0.6
	if world != null:
		var ft = World.tile_of(p["pos"])
		var fdef = Db.floors[world.get_floor(ft.x, ft.y)]
		if fdef.has("slow"):
			speed *= float(fdef["slow"])
	return speed


func _apply_input(p: Dictionary, data: Dictionary) -> void:
	var now = _now()
	if now - p["last_input"] < INPUT_MIN_DT:
		return
	var elapsed = clampf(now - p["last_input"], 0.0, MOVE_ELAPSED_CAP)
	p["last_input"] = now
	_apply_aim(p, data)
	var alive = not p["downed"]
	p["use"] = alive and Actions._as_bool(data.get("use"), false)
	p["blocking"] = alive and Actions._as_bool(data.get("block"), false) and p["stats"]["block"] > 0.0
	p["reviving"] = alive and Actions._as_bool(data.get("revive"), false)
	var raw_pos = data.get("pos")
	if typeof(raw_pos) != TYPE_VECTOR2:
		game.to_peer(p["peer"], "correct", {"pos": p["pos"]})
		return
	var new_pos: Vector2 = raw_pos
	if not new_pos.is_finite() or new_pos.x < 0.0 or new_pos.y < 0.0 or new_pos.x > World.W * World.T or new_pos.y > World.H * World.T:
		game.to_peer(p["peer"], "correct", {"pos": p["pos"]})
		return
	if not alive:
		return
	# Игрок застрял в стене (например, блок поставили прямо на него) — переносим в ближайший свободный тайл.
	if not world.box_free(p["pos"], 5.0):
		p["pos"] = world.nearest_free_spot(p["pos"], 5.0)
		_reveal_around(p, true)
		p["move_credit"] = 0.0
		game.to_peer(p["peer"], "correct", {"pos": p["pos"]})
		return
	# Бюджет перемещения: скорость считает сервер, фиксированной прибавки за пакет нет.
	var speed = _move_speed(p)
	var cap = speed * MOVE_CREDIT_TIME + MOVE_CREDIT_SLACK
	p["move_credit"] = minf(p["move_credit"] + elapsed * speed, cap)
	var dist = p["pos"].distance_to(new_pos)
	if dist <= p["move_credit"] + 0.001 and world.segment_free(p["pos"], new_pos, 5.0):
		p["pos"] = new_pos
		p["move_credit"] = maxf(0.0, p["move_credit"] - dist)
		_reveal_around(p)
	else:
		p["move_credit"] = 0.0
		game.to_peer(p["peer"], "correct", {"pos": p["pos"]})


func _dodge(p: Dictionary) -> void:
	var cost = p["stats"]["dodge_cost"]
	if p["downed"] or p["dodge"] > 0.0 or p["stamina"] < cost:
		return
	p["stamina"] -= cost
	p["invuln"] = maxf(p["invuln"], 0.32)
	p["dodge"] = 0.5
	p["dodge_move"] = DODGE_MOVE_TIME


func down_player(p: Dictionary) -> void:
	if p["downed"]:
		return
	p["downed"] = true
	sfx("down", p["pos"])
	p["hp"] = 0.0
	p["effects"].clear()
	p["use"] = false
	p["blocking"] = false
	p["reviving"] = false
	p["revive"] = 0.0
	var helpers = false
	for other in players.values():
		if not other["downed"]:
			helpers = true
	p["bleed"] = 25.0 if helpers else 5.0
	if not helpers:
		for other in players.values():
			other["bleed"] = minf(other["bleed"], 5.0)
	message("%s повержен!" % p["nick"] + (" Подойдите и держите E, чтобы поднять." if helpers else ""))


func _stand_up(p: Dictionary, ratio: float) -> void:
	p["downed"] = false
	p["hp"] = p["stats"]["max_hp"] * ratio
	p["invuln"] = 2.0
	p["revive"] = 0.0


func _tick_downed(p: Dictionary, delta: float) -> void:
	p["bleed"] -= delta
	var helped = false
	for other in players.values():
		if not other["downed"] and other["reviving"] and other["pos"].distance_to(p["pos"]) < 28.0:
			helped = true
	if helped:
		p["revive"] += delta / 3.0
		p["bleed"] += delta
	else:
		p["revive"] = maxf(0.0, p["revive"] - delta)
	if p["revive"] >= 1.0:
		_stand_up(p, 0.35)
	elif p["bleed"] <= 0.0:
		p["pos"] = spawn
		p["move_credit"] = 0.0
		_stand_up(p, 0.6)
		_reveal_around(p, true)
		game.to_peer(p["peer"], "correct", {"pos": spawn})


func _tick_player(p: Dictionary, delta: float) -> void:
	p["cd"] -= delta
	p["invuln"] -= delta
	p["dodge"] -= delta
	p["dodge_move"] = maxf(0.0, p["dodge_move"] - delta)
	p["respec_cd"] = maxf(0.0, p["respec_cd"] - delta)
	p["save_cd"] = maxf(0.0, p["save_cd"] - delta)
	if p["downed"]:
		_tick_downed(p, delta)
		return
	Combat.update_effects(p, delta)
	if p["hp"] <= 0.0:
		down_player(p)
		return
	var st = p["stats"]
	p["hp"] = minf(st["max_hp"], p["hp"] + st["regen"] * delta)
	p["stamina"] = minf(st["max_stamina"], p["stamina"] + 22.0 * delta)
	p["mana"] = minf(st["max_mana"], p["mana"] + st["mana_regen"] * delta)
	if p["use"] and p["cd"] <= 0.0:
		Actions.use_item(self, p)
	var t = World.tile_of(p["pos"])
	var floor_def = Db.floors[world.get_floor(t.x, t.y)]
	if floor_def.has("damage"):
		Combat.damage_floor(self, p, float(floor_def["damage"]))
	if p["chest"] >= 0:
		var cx = p["chest"] % World.W
		var cy = floori(p["chest"] / float(World.W))
		if not chests.has(p["chest"]) or World.center_of(cx, cy).distance_to(p["pos"]) > 72.0:
			p["chest"] = -1
			p["dirty"] = true


func inventory_changed(p: Dictionary) -> void:
	p["stats"] = Combat.compute_stats(p)
	p["hp"] = minf(p["hp"], p["stats"]["max_hp"])
	p["mana"] = minf(p["mana"], p["stats"]["max_mana"])
	p["dirty"] = true
	if p["chest"] >= 0:
		for other in players.values():
			if other["chest"] == p["chest"]:
				other["dirty"] = true


func nearest_player(pos: Vector2, max_dist: float) -> Variant:
	var best = null
	var best_d = max_dist
	for p in players.values():
		var d = p["pos"].distance_to(pos)
		if d < best_d:
			best = p
			best_d = d
	return best


func is_occupied(center: Vector2) -> bool:
	for p in players.values():
		if absf(p["pos"].x - center.x) < 13.0 and absf(p["pos"].y - center.y) < 13.0:
			return true
	for e in enemies.values():
		var reach = 8.0 + Db.enemies[e["type"]]["radius"] * 0.7
		if absf(e["pos"].x - center.x) < reach and absf(e["pos"].y - center.y) < reach:
			return true
	return false


# ---------------- опыт и таланты ----------------

func award_xp(pos: Vector2, amount: int) -> void:
	for p in players.values():
		if p["pos"].distance_to(pos) < XP_RANGE:
			grant_xp(p, amount)


func grant_xp(p: Dictionary, amount: int) -> void:
	if amount <= 0:
		return
	var gained = Progression.add_xp(p, amount)
	p["dirty"] = true
	if gained > 0:
		inventory_changed(p)
		if not p["downed"]:
			p["hp"] = p["stats"]["max_hp"]
		fx({"kind": "levelup", "pos": p["pos"]})
		message("%s: уровень %d! Таланты — клавиша K." % [p["nick"], p["level"]])


func learn_talent(p: Dictionary, id: String) -> void:
	for talent in Db.talents:
		if talent["id"] == id and Progression.blocked(p["level"], p["talents"], talent) == "":
			p["talents"][id] = int(p["talents"].get(id, 0)) + 1
			inventory_changed(p)
			return


# ---------------- тайлы и арена ----------------

func set_tile(x: int, y: int, floor_id: int, block_id: int) -> void:
	if not world.inside(x, y):
		return
	var i = y * World.W + x
	world.floor_t[i] = floor_id
	world.block_t[i] = block_id
	damage_map.erase(i)
	_tile_queue.append([i, floor_id, block_id])


func break_block(x: int, y: int) -> void:
	Actions.break_block(self, x, y)


func arena_set(x: int, y: int, floor_id: int, block_id: int) -> void:
	if not world.inside(x, y):
		return
	var i = y * World.W + x
	if not arena_backup.has(i):
		arena_backup[i] = [world.floor_t[i], world.block_t[i]]
	set_tile(x, y, floor_id, block_id)


func arena_block(pos: Vector2, key: String) -> void:
	var t = World.tile_of(pos)
	if not world.inside(t.x, t.y):
		return
	if world.get_block(t.x, t.y) == 0 and not is_occupied(World.center_of(t.x, t.y)):
		arena_set(t.x, t.y, world.get_floor(t.x, t.y), Db.bid(key))


func clear_barriers() -> void:
	var barrier = Db.bid("barrier")
	for i in arena_backup:
		if world.block_t[i] == barrier:
			set_tile(i % World.W, floori(i / float(World.W)), world.floor_t[i], 0)


func arena_thorns(safe_radius: float) -> void:
	var c = World.tile_of(arena)
	for y in range(c.y - 12, c.y + 13):
		for x in range(c.x - 12, c.x + 13):
			if not world.inside(x, y):
				continue
			var d = World.center_of(x, y).distance_to(arena)
			if d > safe_radius and d <= arena_radius and world.get_block(x, y) == 0:
				arena_set(x, y, Db.fid("thorns"), 0)


# ---------------- враги и босс ----------------

func new_id() -> int:
	_next_id += 1
	return _next_id


func spawn_enemy(type: String, pos: Vector2) -> Dictionary:
	var def = Db.enemies[type]
	var id = new_id()
	var e = {
		"id": id, "type": type, "pos": pos, "home": pos, "hp": float(def["hp"]), "max_hp": float(def["hp"]),
		"t": randf(), "dir": Vector2.ZERO, "cd": 1.0, "target": 0, "flash": 0.0, "stun": 0.0, "effects": {},
		"investigate": null, "lunge": 0.0, "hit": false, "called": false, "windup": 0.0, "minion": false,
		"phase": 1, "act": "idle", "queue": [], "n": 0, "lonely": 0.0,
	}
	enemies[id] = e
	return e


func spawn_minion(type: String, pos: Vector2, target: Dictionary) -> void:
	if not world.box_free(pos, 5.0) and enemies.has(boss_id):
		pos = enemies[boss_id]["pos"]
	var e = spawn_enemy(type, pos)
	e["minion"] = true
	e["target"] = target["peer"]


func count_minions() -> int:
	var total = 0
	for e in enemies.values():
		if e["minion"]:
			total += 1
	return total


func start_boss() -> void:
	arena_backup.clear()
	var t = World.tile_of(arena)
	arena_set(t.x, t.y, world.get_floor(t.x, t.y), 0)
	var boss = spawn_enemy("root_guardian", arena)
	boss["max_hp"] *= 1.0 + 0.7 * maxi(0, players.size() - 1)
	boss["hp"] = boss["max_hp"]
	boss["t"] = 2.0
	boss_id = boss["id"]
	message("Земля дрожит... Сердцекорень пробуждается!")
	sfx("roar", arena)


func end_boss(victory: bool) -> void:
	if boss_id == 0:
		return
	enemies.erase(boss_id)
	boss_id = 0
	hazards.clear()
	projectiles.clear()
	broadcast("clear_hazards", {})
	for e in enemies.values():
		if e["minion"]:
			enemies.erase(e["id"])
	for idx in arena_backup:
		set_tile(idx % World.W, floori(idx / float(World.W)), arena_backup[idx][0], arena_backup[idx][1])
	arena_backup.clear()
	if victory:
		boss_kills += 1
		quest("boss")
		message("Сердцекорень повержен! Новый тотем позволит вызвать его снова.")
		save()
	else:
		message("Сердцекорень затих. Арена восстановлена.")


func kill_enemy(e: Dictionary) -> void:
	if not enemies.has(e["id"]):
		return
	enemies.erase(e["id"])
	var is_boss = e["id"] == boss_id
	var extra = maxi(0, players.size() - 1) if is_boss else 0
	if not e["minion"]:
		award_xp(e["pos"], int(Db.enemies[e["type"]].get("xp", 0)))
	for drop in Db.enemies[e["type"]]["drops"]:
		if randf() <= drop[3]:
			var n = randi_range(int(drop[1]), int(drop[2]))
			if drop[0] == "root_heart":
				n += extra
			var offset = Vector2.from_angle(randf() * TAU) * randf_range(0.0, 10.0)
			if n == 1 and Inventory.max_stack(drop[0]) == 1:
				var min_r = 2 if is_boss else -1
				spawn_slot(Inventory.roll_equipment(drop[0], min_r), e["pos"] + offset)
			else:
				spawn_drop(drop[0], n, e["pos"] + offset)
	fx({"kind": "break", "pos": e["pos"]})
	if is_boss:
		end_boss(true)


func alert(e: Dictionary, source: Vector2) -> void:
	if e["id"] == boss_id:
		return
	if e["target"] == 0:
		var p = nearest_player(source, 220.0)
		if p == null or p["downed"]:
			return
		e["target"] = p["peer"]
	for other in enemies.values():
		if other["type"] == e["type"] and other["target"] == 0 and other["pos"].distance_to(e["pos"]) < 80.0:
			other["target"] = e["target"]


func noise(pos: Vector2, radius: float) -> void:
	for e in enemies.values():
		if e["target"] == 0 and e["pos"].distance_to(pos) < radius:
			e["investigate"] = pos


func _populate() -> void:
	var tries = 0
	while enemies.size() < MAX_ENEMIES and tries < 4000:
		tries += 1
		_try_spawn(true)


func _try_spawn(initial: bool) -> void:
	var x = randi_range(3, World.W - 4)
	var y = randi_range(3, World.H - 4)
	if world.get_block(x, y) != 0 or Db.floors[world.get_floor(x, y)].has("item"):
		return
	var pos = World.center_of(x, y)
	var depth = pos.distance_to(spawn) / 16.0
	if depth < 14.0 or pos.distance_to(arena) < arena_radius + 48.0:
		return
	if not initial:
		if nearest_player(pos, 280.0) != null:
			return
		# Свет факелов и станции защищают базу от появления врагов.
		for dy in range(-5, 6):
			for dx in range(-5, 6):
				var def = world.block_def(x + dx, y + dy)
				if def.get("key", "") == "torch" or def.has("station"):
					return
	var biome = WorldGen.biome_at(world, x, y)
	var kind = WorldGen.pick_spawn(biome, depth, randf())
	var cap = WorldGen.spawn_limit(biome, kind)
	if kind == "" or not Db.enemies.has(kind) or (cap > 0 and _count_type(kind) >= cap):
		return
	spawn_enemy(kind, pos)


func _count_type(type: String) -> int:
	var total = 0
	for e in enemies.values():
		if e["type"] == type:
			total += 1
	return total


func _tick_enemies(delta: float) -> void:
	for e in enemies.values():
		if not enemies.has(e["id"]):
			continue
		var is_boss = e["id"] == boss_id
		if not is_boss and nearest_player(e["pos"], VIEW_DIST) == null:
			continue
		e["flash"] -= delta
		Combat.update_effects(e, delta)
		if e["hp"] <= 0.0:
			kill_enemy(e)
			continue
		if e["stun"] > 0.0:
			e["stun"] -= delta
		elif is_boss:
			BossAI.think(self, e, delta)
		else:
			EnemyAI.think(self, e, delta)


# ---------------- добыча на земле ----------------

func spawn_drop(item: String, n: int, pos: Vector2, delay: float = 0.3) -> void:
	spawn_slot(Inventory.make_slot(item, n), pos, delay)


func spawn_slot(slot: Dictionary, pos: Vector2, delay: float = 0.3) -> void:
	if slot.is_empty() or not Db.items.has(str(slot.get("id", ""))):
		return
	var id = new_id()
	var item = str(slot["id"])
	var n = maxi(1, int(slot.get("n", 1)))
	drops[id] = {"id": id, "item": item, "n": n, "slot": slot.duplicate(true), "pos": pos, "delay": delay}


func _has_room(box, item: String) -> bool:
	for s in box.slots:
		if s == null or (s["id"] == item and s["n"] < Inventory.max_stack(item)):
			return true
	return false


func _tick_drops(delta: float) -> void:
	for d in drops.values():
		d["delay"] -= delta
		if d["delay"] > 0.0:
			continue
		var best = null
		var best_d = DROP_PICKUP_RADIUS
		for p in players.values():
			var dist = p["pos"].distance_to(d["pos"])
			if not p["downed"] and dist < best_d and _has_room(p["inv"], d["item"]):
				best = p
				best_d = dist
		if best == null:
			continue
		if best_d > DROP_REACH:
			d["pos"] = d["pos"].move_toward(best["pos"], DROP_MAGNET_SPEED * delta)
			continue
		var slot: Dictionary = d.get("slot", Inventory.make_slot(d["item"], d["n"]))
		slot["n"] = d["n"]
		var left = best["inv"].add_slot(slot)
		game.to_peer(best["peer"], "fx", {"kind": "sfx", "name": "pickup", "pos": best["pos"]})
		best["dirty"] = true
		quest(d["item"])
		if left <= 0:
			drops.erase(d["id"])
		else:
			d["n"] = left
			if d.has("slot"):
				d["slot"]["n"] = left
			d["delay"] = 1.0


# ---------------- опасные зоны и сообщения ----------------

func add_hazard(h: Dictionary) -> void:
	h["dur"] = h["t"]
	hazards.append(h)
	# Опасную зону получают только игроки в радиусе видимости от неё.
	var a: Vector2 = h["a"]
	var b: Vector2 = h["b"]
	var reach = VIEW_DIST + float(h.get("r", 0.0)) + 96.0
	for p in players.values():
		var closest = Geometry2D.get_closest_point_to_segment(p["pos"], a, b)
		if closest.distance_to(p["pos"]) < reach:
			game.to_peer(p["peer"], "hazard", h.duplicate())


func broadcast(kind: String, data: Dictionary) -> void:
	for peer in players:
		game.to_peer(peer, kind, data)


func fx(data: Dictionary) -> void:
	for p in players.values():
		if p["pos"].distance_to(data["pos"]) < VIEW_DIST:
			game.to_peer(p["peer"], "fx", data)


func sfx(sound: String, at: Vector2) -> void:
	fx({"kind": "sfx", "name": sound, "pos": at})


func message(text: String) -> void:
	broadcast("msg", {"text": text})


func notify(p: Dictionary, text: String) -> void:
	game.to_peer(p["peer"], "msg", {"text": text})


func quest(key: String) -> void:
	if flags.has(key):
		return
	flags[key] = true
	broadcast("flags", {"flags": flags.duplicate()})


# ---------------- тик ----------------

func _physics_process(delta: float) -> void:
	if world == null:
		return
	for p in players.values():
		_tick_player(p, delta)
	_tick_enemies(delta)
	Combat.update_projectiles(self, delta)
	Combat.update_hazards(self, delta)
	_tick_drops(delta)
	_tick_timers(delta)
	_flush(delta)


## Раскрывает карту вокруг игрока при смене тайла и ставит новые тайлы в очередь рассылки.
func _reveal_around(p: Dictionary, force: bool = false) -> void:
	var t = World.tile_of(p["pos"])
	if not force and t == p["last_tile"]:
		return
	p["last_tile"] = t
	if world == null or explored.size() != World.W * World.H:
		return
	var out = []
	explored = World.reveal(explored, p["pos"], out)
	for idx in out:
		_tile_queue.append([idx, world.floor_t[idx], world.block_t[idx]])


func _tick_timers(delta: float) -> void:
	_spawn_left -= delta
	if _spawn_left <= 0.0:
		_spawn_left = 2.5
		if enemies.size() < MAX_ENEMIES:
			var before = enemies.size()
			for i in 20:
				if enemies.size() == before:
					_try_spawn(false)
	_explore_left -= delta
	if _explore_left <= 0.0:
		_explore_left = 0.5
		# Страховка: раскрытие сработает, только если игрок сменил тайл.
		for p in players.values():
			_reveal_around(p)
	_tick_peers()
	_save_left -= delta
	if _save_left <= 0.0:
		_save_left = 60.0
		save()


## Отключает пиров после reject и отклоняет тех, кто не прислал hello за HELLO_TIMEOUT.
func _tick_peers() -> void:
	var now = _now()
	for peer in _kick_at.keys():
		if now >= _kick_at[peer]:
			_kick_at.erase(peer)
			game.kick_peer(peer)
	for peer in _pending.keys():
		if now - _pending[peer]["since"] > HELLO_TIMEOUT:
			_pending.erase(peer)
			_reject(peer, "Превышено время ожидания подключения.")


func _send_self(p: Dictionary) -> void:
	p["dirty"] = false
	var ab_max = [0.0, 0.0]
	if Progression.SPECS.has(p["spec"]):
		var abs_list = Progression.SPECS[p["spec"]]["abilities"]
		ab_max = [float(abs_list[0]["cd"]), float(abs_list[1]["cd"])]
	var data = {
		"inv": p["inv"].to_data(), "equip": p["equip"].to_data(), "chest": p["chest"], "chest_items": [],
		"level": p["level"], "xp": p["xp"], "talents": p["talents"].duplicate(),
		"attrs": p["attrs"].duplicate(), "stat_pts": Progression.free_attr_points(p["level"], p["attrs"]),
		"spec": p["spec"], "ab_cd": p["ability_cd"].duplicate(), "ab_max": ab_max,
	}
	if p["chest"] >= 0 and chests.has(p["chest"]):
		data["chest_items"] = chests[p["chest"]].to_data()
	game.to_peer(p["peer"], "self", data)


func _flush(delta: float) -> void:
	if not _tile_queue.is_empty():
		broadcast("tiles", {"list": _tile_queue})
		_tile_queue = []
	for p in players.values():
		if p["dirty"]:
			_send_self(p)
	_snap_left -= delta
	if _snap_left <= 0.0:
		_snap_left = 0.05
		for p in players.values():
			game.snapshot_to(p["peer"], _snapshot(p))


func _snapshot(viewer: Dictionary) -> Dictionary:
	var center = viewer["pos"]
	var viewer_id = viewer["peer"]
	var player_list = []
	for p in players.values():
		# Себя игрок получает всегда; остальные — только в радиусе видимости.
		if p["peer"] != viewer_id and p["pos"].distance_to(center) >= VIEW_DIST:
			continue
		var st = p["stats"]
		var entry = {
			"id": p["peer"], "nick": p["nick"], "hero": p["hero"], "pos": p["pos"], "aim": p["aim"],
			"hp": p["hp"], "max_hp": st["max_hp"], "mana": p["mana"], "max_mana": st["max_mana"],
			"stamina": p["stamina"], "max_stamina": st["max_stamina"], "armor": st["armor"],
			"level": p["level"], "dodge_cost": st["dodge_cost"], "move_spd": st.get("move_spd", 1.0),
			"held": Actions.held_id(p), "downed": p["downed"], "bleed": p["bleed"], "revive": p["revive"],
			"invuln": p["invuln"] > 0.0, "blocking": p["blocking"], "effects": p["effects"].keys(),
		}
		if p["peer"] == viewer_id:
			entry["ab_cd"] = p["ability_cd"].duplicate()
		player_list.append(entry)
	var enemy_list = []
	for e in enemies.values():
		if e["pos"].distance_to(center) < VIEW_DIST:
			enemy_list.append([e["id"], e["type"], e["pos"], e["hp"] / e["max_hp"], e["flash"] > 0.0])
	var shot_list = []
	for q in projectiles.values():
		if q["pos"].distance_to(center) < VIEW_DIST:
			shot_list.append([q["pos"], q["vel"], q["kind"]])
	var drop_list = []
	for d in drops.values():
		if d["pos"].distance_to(center) < VIEW_DIST:
			drop_list.append([d["pos"], d["item"]])
	var boss = {}
	if boss_id != 0 and enemies.has(boss_id):
		var b = enemies[boss_id]
		if b["pos"].distance_to(center) < VIEW_DIST:
			boss = {"hp": b["hp"], "max_hp": b["max_hp"], "phase": b["phase"]}
	return {"players": player_list, "enemies": enemy_list, "shots": shot_list, "drops": drop_list, "boss": boss}
