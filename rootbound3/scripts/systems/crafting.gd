extends RefCounted
## Рецепты и станции. Сервер проверяет и выполняет, интерфейс только проверяет.
## У станции есть уровень (поле блока station_level, по умолчанию 1),
## у рецепта — необязательное поле level (минимальный уровень станции).

const REACH = 3


## Станции рядом: имя станции -> максимальный уровень (1 — обычная, 2 — улучшенная).
static func stations_near(world, pos: Vector2) -> Dictionary:
	var found = {}
	var cx = floori(pos.x / 16.0)
	var cy = floori(pos.y / 16.0)
	for y in range(cy - REACH, cy + REACH + 1):
		for x in range(cx - REACH, cx + REACH + 1):
			var def = world.block_def(x, y)
			var station = def.get("station", "")
			if station != "":
				found[station] = maxi(int(found.get(station, 0)), int(def.get("station_level", 1)))
	return found


## Требуемый уровень станции для рецепта.
static func recipe_level(recipe: Dictionary) -> int:
	return maxi(1, int(recipe.get("level", 1)))


## Пустая строка означает, что предмет можно создать.
static func missing(inv, recipe: Dictionary, stations: Dictionary) -> String:
	var station = recipe["station"]
	if station != "":
		if not stations.has(station):
			return "Нужна станция рядом: " + Db.STATION_NAMES[station]
		var level = recipe_level(recipe)
		# Старый формат (station -> true) считается первым уровнем.
		if level > 1 and int(stations[station]) < level:
			return "Нужна улучшенная станция (ур. %d): %s" % [level, Db.STATION_NAMES[station]]
	for id in recipe["in"]:
		if inv.count(id) < int(recipe["in"][id]):
			return "Не хватает: " + Db.item_name(id)
	return ""


static func can_craft(inv, recipe: Dictionary, stations: Dictionary) -> bool:
	return missing(inv, recipe, stations) == ""


static func craft(inv, recipe: Dictionary, stations: Dictionary) -> bool:
	if not can_craft(inv, recipe, stations):
		return false
	var backup = inv.to_data()
	for id in recipe["in"]:
		inv.remove(id, int(recipe["in"][id]))
	if inv.add(recipe["out"], int(recipe["n"])) > 0:
		inv.from_data(backup)
		return false
	return true
