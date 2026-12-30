extends Node
## Автозагрузка: конфигурационные данные из data/*.json и текстуры.

const TILE = 16
const RARITY_NAMES = ["Обычный", "Необычный", "Редкий", "Эпический", "Легендарный"]
const RARITY_COLORS = [Color(0.9, 0.9, 0.9), Color(0.5, 0.9, 0.4), Color(0.4, 0.7, 1.0), Color(0.8, 0.5, 1.0), Color(1.0, 0.7, 0.2)]
const HEROES = {
	"scout": {"name": "Разведчик", "hp": 90.0, "speed": 92.0, "stamina": 120.0, "mana": 60.0},
	"guard": {"name": "Страж", "hp": 125.0, "speed": 78.0, "stamina": 100.0, "mana": 40.0},
}
const STATION_NAMES = {"": "Руками", "workbench": "Верстак", "furnace": "Плавильня", "anvil": "Наковальня", "cookpot": "Котёл"}

var floors: Array = []
var blocks: Array = []
var block_ids: Dictionary = {}
var floor_ids: Dictionary = {}
var items: Dictionary = {}
var recipes: Array = []
var enemies: Dictionary = {}
var talents: Array = []
var atlas: Dictionary = {}
var textures: Dictionary = {}


func _ready() -> void:
	var tile_data = _read("res://data/blocks.json")
	floors = tile_data["floors"]
	blocks = tile_data["blocks"]
	for i in floors.size():
		floor_ids[floors[i]["key"]] = i
	for i in blocks.size():
		block_ids[blocks[i]["key"]] = i
	for it in _read("res://data/items.json"):
		items[it["id"]] = it
	recipes = _read("res://data/recipes.json")
	enemies = _read("res://data/enemies.json")
	talents = _read("res://data/talents.json")
	atlas = _read("res://data/atlas.json")
	for sheet in ["tiles", "items", "actors", "boss"]:
		textures[sheet] = load("res://assets/%s.png" % sheet)


func _read(path: String) -> Variant:
	var data = JSON.parse_string(FileAccess.get_file_as_string(path))
	if data == null:
		push_error("Не удалось прочитать " + path)
	return data


func bid(key: String) -> int:
	return block_ids[key]


func fid(key: String) -> int:
	return floor_ids[key]


func item(id: String) -> Dictionary:
	return items.get(id, {})


func item_name(id: String) -> String:
	return item(id).get("name", id)


func cell(sheet: String, key: String, size: int = 16) -> Rect2:
	var c = atlas[sheet].get(key, [0, 0])
	return Rect2(c[0] * size, c[1] * size, size, size)


func icon_texture(id: String) -> AtlasTexture:
	var texture = AtlasTexture.new()
	texture.atlas = textures["items"]
	texture.region = cell("items", id)
	return texture


func describe(id: String) -> String:
	var it = item(id)
	if it.is_empty():
		return ""
	var lines = ["%s  [%s]" % [it["name"], RARITY_NAMES[int(it.get("rarity", 0))]]]
	for pair in [["damage", "Урон"], ["armor", "Броня"], ["hp", "Здоровье"], ["mana", "Мана"], ["power", "Сила кирки"], ["heal", "Лечение"], ["mana_heal", "Восполняет маны"]]:
		if it.has(pair[0]):
			lines.append("%s: %d" % [pair[1], int(it[pair[0]])])
	if it.has("cd"):
		lines.append("Перезарядка: %.2f с" % it["cd"])
	for pair in [["crit", "Шанс крита"], ["block", "Блок"], ["magic", "Сила магии"]]:
		if it.has(pair[0]):
			lines.append("%s: +%d%%" % [pair[1], int(round(it[pair[0]] * 100.0))])
	if it.has("regen"):
		lines.append("Восстановление: +%.1f/с" % it["regen"])
	if it.has("desc"):
		lines.append(it["desc"])
	return "\n".join(lines)
