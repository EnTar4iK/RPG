#!/usr/bin/env python3
"""Проверяет целостность игровых данных и пересобирает docs/RECIPES.md.

Запуск из корня проекта: python3 tools/check_data.py
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def load(name):
    return json.loads((ROOT / "data" / f"{name}.json").read_text(encoding="utf-8"))


def source(path):
    return (ROOT / path).read_text(encoding="utf-8")


items = {i["id"]: i for i in load("items")}
recipes = load("recipes")
enemies = load("enemies")
tiles = load("blocks")
atlas = load("atlas")
biome_cfg = load("biomes")
biomes = biome_cfg["biomes"]
blocks = {b["key"]: b for b in tiles["blocks"]}
floors = {f["key"]: f for f in tiles["floors"]}
STATIONS = {"": "Руками", "workbench": "Верстак", "furnace": "Плавильня",
            "anvil": "Наковальня", "cookpot": "Котёл"}
# Порядок полов и блоков в v0.6: номера лежат в сохранениях, поэтому новые записи — только в конец.
V06_FLOORS = ["dirt", "moss", "roots", "arena", "wood_floor", "stone_floor", "thorns"]
V06_BLOCKS = ["air", "bedrock", "dirt_wall", "stone", "root_wall", "copper_ore", "iron_ore", "crystal_ore",
              "wood_wall", "stone_wall", "door", "door_open", "torch", "chest", "loot_chest", "workbench",
              "furnace", "anvil", "cookpot", "altar", "mushroom", "grass", "glowcap", "barrier"]
# Материалы первого биома: поздние рецепты обязаны опираться хотя бы на один из них.
FIRST_BIOME = {"wood", "stone", "fiber", "glowcap", "mushroom", "slime_gel", "chitin", "venom_sac",
               "copper_ore", "iron_ore", "crystal_shard"}
OLD_METALS = {"copper_ore", "iron_ore"}
errors = []


def need(condition, message):
    if not condition:
        errors.append(message)


# ---------- совместимость сохранений: блоки и полы только добавляются в конец ----------
floor_order = [f["key"] for f in tiles["floors"]]
block_order = [b["key"] for b in tiles["blocks"]]
need(floor_order[:len(V06_FLOORS)] == V06_FLOORS, "полы v0.6 сдвинуты: новые полы добавляются только в конец")
need(block_order[:len(V06_BLOCKS)] == V06_BLOCKS, "блоки v0.6 сдвинуты: новые блоки добавляются только в конец")
need(len(set(floor_order)) == len(floor_order), "повторяющиеся ключи полов")
need(len(set(block_order)) == len(block_order), "повторяющиеся ключи блоков")
need(len(floor_order) <= 256 and len(block_order) <= 256, "больше 256 полов или блоков: номер тайла хранится в байте")

# ---------- станции и их уровни ----------
station_levels = {}
for key, block in blocks.items():
    if "station" in block:
        need(block["station"] in STATIONS and block["station"] != "", f"блок {key}: нет станции {block['station']}")
        level = block.get("station_level", 1)
        need(isinstance(level, int) and level >= 1, f"блок {key}: некорректный station_level")
        station_levels[block["station"]] = max(station_levels.get(block["station"], 0), level)
    else:
        need("station_level" not in block, f"блок {key}: station_level без station")


def recipe_level(recipe):
    return recipe.get("level", 1)


# ---------- ссылки между файлами ----------
need(len(items) == len(load("items")), "повторяющиеся id предметов")
for r in recipes:
    need(r["out"] in items, f"рецепт: нет предмета {r['out']}")
    need(r["station"] in STATIONS, f"рецепт {r['out']}: нет станции {r['station']}")
    level = recipe_level(r)
    need(isinstance(level, int) and level >= 1, f"рецепт {r['out']}: некорректный level")
    if level > 1:
        need(r["station"] != "", f"рецепт {r['out']}: level без станции")
        need(station_levels.get(r["station"], 0) >= level,
             f"рецепт {r['out']}: нет станции {r['station']} уровня {level}")
    for ingredient in r["in"]:
        need(ingredient in items, f"рецепт {r['out']}: нет ингредиента {ingredient}")
for owner, table in (("блок", blocks), ("враг", enemies)):
    for key, value in table.items():
        for drop in value.get("drops", []):
            need(drop[0] in items, f"{owner} {key}: нет добычи {drop[0]}")
for item in items.values():
    if "place" in item:
        table = floors if item["type"] == "floor" else blocks
        need(item["place"] in table, f"{item['id']}: нельзя поставить {item['place']}")
    need(item["id"] in atlas["items"], f"нет иконки: {item['id']}")
for key in blocks:
    need(key == "air" or key in atlas["tiles"], f"нет тайла блока: {key}")
for floor in floors.values():
    need(floor["tile"] in atlas["tiles"], f"нет тайла пола: {floor['tile']}")
for key, enemy in enemies.items():
    if enemy["ai"] != "boss":
        for frame in (0, 1):
            need(f"{key}_{frame}" in atlas["actors"], f"нет спрайта: {key}_{frame}")

for script in ROOT.glob("scripts/**/*.gd"):
    text = script.read_text(encoding="utf-8")
    for key in re.findall(r'Db\.bid\("(\w+)"\)', text):
        need(key in blocks, f"{script.name}: нет блока {key}")
    for key in re.findall(r'Db\.fid\("(\w+)"\)', text):
        need(key in floors, f"{script.name}: нет пола {key}")

# ---------- биомы ----------
world_gen = source("scripts/world/world_gen.gd")
for helper in ("static func load_biomes() -> Dictionary", "static func biome_at(world, tx: int, ty: int) -> String"):
    need(helper in world_gen, f"world_gen.gd: нет помощника «{helper}»")
default_biome = biome_cfg.get("default")
need(default_biome in biomes, f"biomes: нет биома по умолчанию {default_biome}")
need(biomes.get(default_biome, {}).get("zone") == "center", "biomes: биом по умолчанию должен быть центральным")
need(0 < biome_cfg.get("deep_start", 0) < 60, "biomes: deep_start вне карты")
sides = [b.get("side") for b in biomes.values() if b.get("zone") == "sector"]
need(sorted(sides) == [-1, 1], "biomes: нужны ровно два сектора с side 1 и -1")
default_floors = set(biomes.get(default_biome, {}).get("floors", {}).values())
floor_owner = {}
biome_blocks = set()
biome_enemies = set()


def check_loot(owner, pool, ranged=True):
    for entry in pool:
        need(entry[0] in items, f"{owner}: нет предмета {entry[0]}")
        if entry[0] in items:
            top = entry[2] if ranged else entry[1]
            need(1 <= entry[1] <= top <= items[entry[0]].get("stack", 1), f"{owner}: количество {entry[0]} вне стака")


for bid, biome in biomes.items():
    need(biome.get("zone") in ("center", "sector"), f"биом {bid}: неизвестная зона")
    for part in ("base", "high", "low"):
        need(biome["floors"].get(part) in floors, f"биом {bid}: нет пола {biome['floors'].get(part)}")
        wall_key = biome["walls"].get(part)
        need(wall_key in blocks and blocks.get(wall_key, {}).get("solid") and "hp" in blocks.get(wall_key, {}),
             f"биом {bid}: стена {wall_key} должна быть сплошной и ломаемой")
        biome_blocks.add(wall_key)
    if bid != default_biome:
        own = set(biome["floors"].values())
        need(not own & default_floors, f"биом {bid}: полы совпадают с биомом по умолчанию, biome_at его не узнает")
        for key in own:
            need(floor_owner.setdefault(key, bid) == bid, f"пол {key} принадлежит двум биомам")
    need(sum(d[1] for d in biome.get("decor", [])) < 0.5, f"биом {bid}: слишком плотный декор")
    for decor in biome.get("decor", []):
        need(decor[0] in blocks and not blocks.get(decor[0], {}).get("solid"), f"биом {bid}: декор {decor[0]}")
        biome_blocks.add(decor[0])
    for ore in biome.get("ores", []):
        need(ore[0] in blocks and blocks.get(ore[0], {}).get("drops"), f"биом {bid}: руда {ore[0]}")
        need(ore[1] > 0 and 0 < ore[2] < ore[3], f"биом {bid}: жилы {ore[0]}")
        biome_blocks.add(ore[0])
    bands = biome.get("spawns", [])
    need(bands and bands[-1]["max_depth"] >= 91, f"биом {bid}: таблица появления не покрывает всю глубину")
    need([b["max_depth"] for b in bands] == sorted(b["max_depth"] for b in bands), f"биом {bid}: пояса глубины не по порядку")
    for band in bands:
        need(band["table"], f"биом {bid}: пустая таблица появления")
        for entry in band["table"]:
            need(entry[0] in enemies and enemies.get(entry[0], {}).get("ai") != "boss", f"биом {bid}: враг {entry[0]}")
            need(entry[1] > 0, f"биом {bid}: вес {entry[0]}")
            biome_enemies.add(entry[0])
    check_loot(f"биом {bid}, loot_bonus", biome.get("loot_bonus", []))
loot_tiers = biome_cfg.get("loot_tiers", [])
need(len(loot_tiers) >= 3 and loot_tiers[-1]["max_depth"] >= 91, "biomes: нужно три пула лута на всю глубину")
for n, tier in enumerate(loot_tiers):
    check_loot(f"лут {n + 1}", tier["pool"])
    need(1 <= tier.get("rolls", 3) <= len(tier["pool"]), f"лут {n + 1}: rolls больше пула")
structures = biome_cfg.get("structures", {})
need(structures.get("secret_rooms", 0) >= 12, "biomes: секретных комнат меньше 12")
check_loot("стартовый сундук", structures.get("start_chest", []), False)
for kind in ("forge", "geode"):
    need(structures.get(kind, {}).get("count", 0) >= 1, f"biomes: нет структуры {kind}")
    check_loot(f"структура {kind}", structures.get(kind, {}).get("loot", []))
need(structures.get("geode", {}).get("biome", default_biome) in biomes, "biomes: жеода в неизвестном биоме")
ai_source = source("scripts/ai/enemy_ai.gd")
for key, enemy in enemies.items():
    need(enemy["ai"] == "boss" or f'"{enemy["ai"]}":' in ai_source, f"враг {key}: нет поведения {enemy['ai']}")

# ---------- таланты и звуки ----------
talents = load("talents")
need(len({t["id"] for t in talents}) == len(talents), "повторяющиеся id талантов")
combat = source("scripts/server/combat.gd")
stat_names = set(re.findall(r'"(\w+)": ', re.search(r'var st = \{(.*)\}', combat).group(1)))
talent_ids = {t["id"] for t in talents}
for t in talents:
    need(t["branch"] in (0, 1, 2, "Воин", "Охотник", "Маг"), f"талант {t['id']}: нет ветки {t['branch']}")
    if "requires" in t:
        for req in t["requires"]:
            need(req in talent_ids, f"талант {t['id']}: неизвестная зависимость {req}")
    else:
        need(t["tier"] == 0 or any(o["branch"] == t["branch"] and o["tier"] == t["tier"] - 1 for o in talents),
             f"талант {t['id']}: нет предыдущего в ветке")
    for stat in t["stats"]:
        need(stat in stat_names, f"талант {t['id']}: неизвестная характеристика {stat}")
sound_list = re.findall(r'"(\w+)"', re.search(r'const NAMES = \[(.*)\]', source("scripts/client/audio.gd")).group(1))
for sound in sound_list:
    need((ROOT / "assets" / "sfx" / f"{sound}.wav").exists(), f"нет звука: {sound}")
for script in ROOT.glob("scripts/**/*.gd"):
    text = script.read_text(encoding="utf-8")
    for sound in re.findall(r'(?:sfx|audio\.play)\("(\w+)"', text) + re.findall(r'"kind": "sfx", "name": "(\w+)"', text):
        need(sound in sound_list, f"{script.name}: неизвестный звук {sound}")

# ---------- достижимость: всё ли можно получить в игре ----------
server = source("scripts/server/server.gd")


def pairs(text):
    return re.findall(r'\["(\w+)", \d+', text)


starter = pairs(re.search(r'for entry in \[(\[.*?\])\]:', server).group(1))
start_chest = [e[0] for e in structures.get("start_chest", [])]
loot = [e[0] for tier in loot_tiers for e in tier["pool"]]
loot += [e[0] for b in biomes.values() for e in b.get("loot_bonus", [])]
loot += [e[0] for kind in ("forge", "geode") for e in structures.get(kind, {}).get("loot", [])]
need(starter and start_chest and loot, "не удалось прочитать стартовые предметы")
for item_id in starter + start_chest + loot:
    need(item_id in items, f"стартовые предметы/сундуки: нет {item_id}")

# Блоки мира: названные в генераторе и перечисленные в biomes.json.
world_blocks = (set(re.findall(r'"(\w+)"', world_gen)) & set(blocks)) | (biome_blocks & set(blocks))
# Враги: из server._try_spawn, призывы в ИИ и таблицы появления биомов (их подключает сервер через WorldGen.pick_spawn).
spawned = set(re.findall(r'kind = "(\w+)"', server)) | set(re.findall(r'spawn_enemy\("(\w+)"', server))
spawned |= set(re.findall(r'spawn_enemy\("(\w+)"', ai_source))
spawned |= biome_enemies & set(enemies)
for key, enemy in enemies.items():
    need(enemy["ai"] == "boss" or key in spawned, f"враг {key} нигде не появляется")


def station_ready(recipe, owned):
    """Станция нужного уровня есть, если получен предмет, ставящий такой блок."""
    if recipe["station"] == "":
        return True
    for item_id in owned:
        block = blocks.get(items[item_id].get("place", ""), {}) if items[item_id]["type"] == "block" else {}
        if block.get("station") == recipe["station"] and block.get("station_level", 1) >= recipe_level(recipe):
            return True
    return False


# Сундуки структур лежат за стенами: их лут не считается стартовым, кроме стартового сундука.
have = set(starter) | set(start_chest)
changed = True
while changed:
    before = len(have)
    tier = max(items[i].get("tier", 0) for i in have if items[i]["type"] == "tool")
    for key in world_blocks:
        block = blocks[key]
        if "hp" in block and block.get("tier", 0) <= tier:
            have |= {d[0] for d in block.get("drops", [])}
    mobs = set(spawned) | ({"root_guardian"} if "root_totem" in have else set())
    for key in mobs:
        have |= {d[0] for d in enemies[key]["drops"]}
    for r in recipes:
        if station_ready(r, have) and all(i in have for i in r["in"]):
            have.add(r["out"])
    changed = len(have) != before

for item_id in items:
    need(item_id in have, f"невозможно получить: {item_id}")

# ---------- у каждого предмета есть назначение ----------
used = {i for r in recipes for i in r["in"]}
ACTIVE = {"tool", "melee", "bow", "staff", "ammo", "armor", "food", "block", "floor", "summon"}
for item in items.values():
    need(item["type"] in ACTIVE or item["id"] in used, f"бесполезный предмет: {item['id']}")

# ---------- экономика: старые руды не устаревают ----------
by_out = {}
for r in recipes:
    by_out.setdefault(r["out"], []).append(r)


def base_materials(item_id, seen=None):
    """Исходные ресурсы предмета: всё, что нельзя разложить по рецептам дальше."""
    seen = seen if seen is not None else set()
    if item_id in seen:
        return set()
    seen.add(item_id)
    if item_id not in by_out:
        return {item_id}
    result = set()
    for r in by_out[item_id]:
        for ingredient in r["in"]:
            result |= base_materials(ingredient, seen)
    return result


for r in recipes:
    if recipe_level(r) < 2:
        continue
    base = set()
    for ingredient in r["in"]:
        base |= base_materials(ingredient)
    need(base & FIRST_BIOME, f"поздний рецепт {r['out']}: нет материала первого биома")
    if items[r["out"]]["type"] != "food":
        need(base & OLD_METALS, f"поздний рецепт {r['out']}: не требует меди или железа")
for item_id, minimum in (("gear", 6), ("copper_wire", 6), ("copper_bar", 6), ("iron_bar", 6)):
    uses = sum(1 for r in recipes if item_id in r["in"])
    need(uses >= minimum, f"{item_id}: всего {uses} рецептов, нужно не меньше {minimum}")
late_uses = {i: sum(1 for r in recipes if recipe_level(r) >= 2 and i in r["in"]) for i in ("gear", "copper_wire", "iron_bar")}
for item_id, uses in late_uses.items():
    need(uses >= 1, f"{item_id}: не используется в поздних рецептах")


# ---------- дерево рецептов ----------
def name(item_id):
    return items[item_id]["name"]


def consumers(item_id, seen):
    """Все предметы, в цепочке крафта которых участвует ресурс."""
    for r in recipes:
        if item_id in r["in"] and r["out"] not in seen:
            seen.add(r["out"])
            consumers(r["out"], seen)
    return seen


lines = ["# Рецепты", "", "Файл создаётся командой `python3 tools/check_data.py`.", ""]
for station, title in STATIONS.items():
    lines += [f"## {title}", "", "| Результат | Нужно |", "|---|---|"]
    for r in recipes:
        if r["station"] == station:
            cost = ", ".join(f"{name(i)} ×{n}" for i, n in r["in"].items())
            mark = f" (станция ур. {recipe_level(r)})" if recipe_level(r) > 1 else ""
            lines.append(f"| {name(r['out'])} ×{r['n']}{mark} | {cost} |")
    lines.append("")
lines += ["## Где используется каждый ресурс", ""]
for item in items.values():
    if item["type"] == "material":
        chain = [name(r["out"]) for r in recipes if r["out"] in consumers(item["id"], set())]
        lines.append(f"- **{item['name']}**: {', '.join(dict.fromkeys(chain)) or '—'}")
(ROOT / "docs").mkdir(exist_ok=True)
(ROOT / "docs" / "RECIPES.md").write_text("\n".join(lines) + "\n", encoding="utf-8")

for error in errors:
    print("ОШИБКА:", error)
print(f"предметов {len(items)}, рецептов {len(recipes)}, врагов {len(enemies)}, биомов {len(biomes)}, "
      f"полов {len(floors)}, блоков {len(blocks)}, ошибок {len(errors)}")
sys.exit(1 if errors else 0)
