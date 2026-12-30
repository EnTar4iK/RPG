extends RefCounted
## Уровни, опыт и таланты. Изменяет только сервер, интерфейс читает.

const MAX_LEVEL = 30
const MAX_RANK = 3
## По умолчанию достаточно одного ранга любого родителя.
const REQUIRED_RANK = 1
const BRANCHES = ["Воин", "Охотник", "Маг"]
const ATTRS = ["vitality", "endurance", "intelligence", "accuracy"]
const ATTR_POINTS_PER_LEVEL = 2
const RESPEC_ITEM = "crystal_shard"
const RESPEC_COST = 3
const SPECS = {
	"warrior": {
		"name": "Воин", "desc": "Держит переднюю линию и оглушает врагов.",
		"passive": "+15% к блоку. Успешный блок наносит ответный удар вокруг воина.",
		"abilities": [
			{"key": "R", "name": "Сокрушение", "cd": 6.0, "stamina": 30.0,
				"desc": "Широкий удар перед собой оглушает на 1,2 с."},
			{"key": "F", "name": "Парирование", "cd": 10.0, "stamina": 25.0,
				"desc": "Отражает первый удар за 0,8 с и контратакует. +20 брони на 4 с."},
		],
	},
	"hunter": {
		"name": "Охотник", "desc": "Сражается на расстоянии и контролирует проходы.",
		"passive": "+10% к скорости движения и +6% к шансу критического удара.",
		"abilities": [
			{"key": "R", "name": "Веерный залп", "cd": 5.0, "stamina": 25.0,
				"desc": "Выпускает веером три стрелы без расхода боеприпасов."},
			{"key": "F", "name": "Капкан", "cd": 10.0, "stamina": 30.0,
				"desc": "На 6 с ставит ловушку. Обездвиживает на 2 с и вызывает кровотечение."},
		],
	},
	"mage": {
		"name": "Маг", "desc": "Сочетает мороз и огонь в бою с группами.",
		"passive": "+25% к восстановлению маны. Огненная вспышка сильнее по замедленным целям.",
		"abilities": [
			{"key": "R", "name": "Кольцо мороза", "cd": 7.0, "mana": 15.0,
				"desc": "Ледяная волна вокруг мага замедляет врагов на 4 с."},
			{"key": "F", "name": "Огненная вспышка", "cd": 8.0, "mana": 22.0,
				"desc": "Взрыв в точке прицела. +35% урона по замедленным целям."},
		],
	},
}


static func respec_cost(current_spec: String, next_spec: String = "") -> int:
	if SPECS.has(next_spec) and (current_spec == "" or current_spec == next_spec):
		return 0
	return RESPEC_COST


static func _attr_rank(attrs: Dictionary, attr: String) -> int:
	var value = attrs.get(attr, 0)
	if not (value is int or value is float) or not is_finite(value):
		return 0
	return clampi(int(value), 0, (MAX_LEVEL - 1) * ATTR_POINTS_PER_LEVEL)


static func free_attr_points(level: int, attrs: Dictionary) -> int:
	var remaining = (clampi(level, 1, MAX_LEVEL) - 1) * ATTR_POINTS_PER_LEVEL
	for attr in ATTRS:
		remaining -= _attr_rank(attrs, attr)
	return maxi(0, remaining)


static func can_add_attr(level: int, attrs: Dictionary, attr: String) -> bool:
	return attr in ATTRS and free_attr_points(level, attrs) > 0


static func attr_bonuses(attrs: Dictionary) -> Dictionary:
	var vitality = _attr_rank(attrs, "vitality")
	var endurance = _attr_rank(attrs, "endurance")
	var intelligence = _attr_rank(attrs, "intelligence")
	var accuracy = _attr_rank(attrs, "accuracy")
	return {
		"max_hp": vitality * 8.0, "regen": vitality * 0.25,
		"max_stamina": endurance * 6.0, "armor": endurance * 1.0, "block": endurance * 0.015,
		"max_mana": intelligence * 8.0, "magic": intelligence * 0.04, "mana_regen": intelligence * 0.35,
		"crit": accuracy * 0.015, "ranged": accuracy * 0.03, "atk_spd": accuracy * 0.02,
	}


static func xp_needed(level: int) -> int:
	return 40 + 30 * (level - 1)


static func spent(talents: Dictionary) -> int:
	var total = 0
	for id in talents:
		total += int(talents[id])
	return total


static func free_points(level: int, talents: Dictionary) -> int:
	return level - 1 - spent(talents)


static func max_rank_of(talent: Dictionary) -> int:
	return int(talent.get("max_rank", MAX_RANK))


## Пустая строка означает, что талант можно изучить.
static func blocked(level: int, learned: Dictionary, talent: Dictionary) -> String:
	if int(learned.get(talent["id"], 0)) >= max_rank_of(talent):
		return "Изучено полностью"
	var parents: Array = talent.get("requires", [])
	var needed = int(talent.get("req_rank", REQUIRED_RANK))
	if not parents.is_empty() and not parents.any(func(id): return int(learned.get(id, 0)) >= needed):
		var names = PackedStringArray()
		for parent in Db.talents:
			if parent["id"] in parents:
				names.append("«%s»" % parent["name"])
		return "Сначала %s, ранг %d" % [" или ".join(names), needed]
	if free_points(level, learned) <= 0:
		return "Нет свободных очков"
	return ""


## Добавляет опыт персонажу и возвращает, сколько уровней он получил.
static func add_xp(p: Dictionary, amount: int) -> int:
	if p["level"] >= MAX_LEVEL:
		return 0
	var gained = 0
	p["xp"] += amount
	while p["level"] < MAX_LEVEL and p["xp"] >= xp_needed(p["level"]):
		p["xp"] -= xp_needed(p["level"])
		p["level"] += 1
		gained += 1
	if p["level"] >= MAX_LEVEL:
		p["xp"] = 0
	return gained
