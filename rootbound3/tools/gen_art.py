#!/usr/bin/env python3
"""Генерирует оригинальный пиксель-арт проекта. Запуск из корня: python3 tools/gen_art.py"""
import json
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
COLS = 8
OUT = (22, 14, 30, 255)


def rgb(h, k=1.0):
    h = h.lstrip("#")
    return tuple(max(0, min(255, int(int(h[i:i + 2], 16) * k))) for i in (0, 2, 4)) + (255,)


def new(s=16):
    return Image.new("RGBA", (s, s), (0, 0, 0, 0))


def outline(img):
    src = img.copy()
    p = src.load()
    q = img.load()
    w, h = img.size
    for y in range(h):
        for x in range(w):
            if p[x, y][3] == 0:
                for dx, dy in ((1, 0), (-1, 0), (0, 1), (0, -1)):
                    nx, ny = x + dx, y + dy
                    if 0 <= nx < w and 0 <= ny < h and p[nx, ny][3] > 0:
                        q[x, y] = OUT
                        break
    return img


def sheet(name, cells, size, atlas):
    rows = (len(cells) + COLS - 1) // COLS
    img = Image.new("RGBA", (COLS * size, rows * size), (0, 0, 0, 0))
    atlas[name] = {}
    for i, (key, cell) in enumerate(cells):
        c, r = i % COLS, i // COLS
        img.paste(cell, (c * size, r * size))
        atlas[name][key] = [c, r]
    img.save(ROOT / "assets" / f"{name}.png")


# ---------------- тайлы ----------------
def noise(base, seed, var=0.14, n=55):
    r = random.Random(seed)
    img = Image.new("RGBA", (16, 16), rgb(base))
    p = img.load()
    for _ in range(n):
        x, y = r.randrange(16), r.randrange(16)
        p[x, y] = rgb(base, 1 + r.uniform(-var, var) * 1.6)
    return img


def wall(base, seed):
    img = noise(base, seed, 0.22, 70)
    d = ImageDraw.Draw(img)
    d.rectangle([0, 11, 15, 15], fill=rgb(base, 0.62))
    d.line([0, 11, 15, 11], fill=rgb(base, 0.45))
    d.line([0, 0, 15, 0], fill=rgb(base, 1.3))
    for x in (3, 9, 13):
        d.line([x, 12, x, 15], fill=rgb(base, 0.48))
    return img


def ore(color, seed):
    img = wall("#54505e", seed)
    d = ImageDraw.Draw(img)
    for x, y in ((3, 3), (10, 2), (7, 7), (12, 8), (3, 9)):
        d.polygon([(x, y - 2), (x + 2, y), (x, y + 2), (x - 2, y)], fill=rgb(color))
        d.point((x - 1, y - 1), fill=rgb(color, 1.45))
        d.point((x, y + 2), fill=rgb(color, 0.55))
    return img


def obj(draw_fn):
    img = new()
    draw_fn(ImageDraw.Draw(img))
    return outline(img)


def tiles():
    t = []
    t.append(("floor_dirt", noise("#3d2f2c", 1)))
    moss = noise("#2f3b2c", 2, 0.2, 80)
    t.append(("floor_moss", moss))
    roots = noise("#3b2c2a", 3)
    d = ImageDraw.Draw(roots)
    d.line([0, 5, 5, 7, 9, 4, 15, 6], fill=rgb("#5a3f30"))
    d.line([3, 15, 6, 11, 12, 12, 15, 10], fill=rgb("#513829"))
    t.append(("floor_roots", roots))
    ar = noise("#34283a", 4, 0.12, 30)
    d = ImageDraw.Draw(ar)
    d.rectangle([0, 0, 15, 15], outline=rgb("#443450"))
    d.point((8, 8), fill=rgb("#7a5a8a"))
    t.append(("floor_arena", ar))
    wf = Image.new("RGBA", (16, 16), rgb("#76502f"))
    d = ImageDraw.Draw(wf)
    for y in (0, 5, 10, 15):
        d.line([0, y, 15, y], fill=rgb("#553820"))
    for x, y in ((4, 1), (11, 6), (6, 11)):
        d.line([x, y, x, y + 3], fill=rgb("#553820"))
    t.append(("floor_wood", wf))
    sf = noise("#5c5a66", 6, 0.1, 30)
    d = ImageDraw.Draw(sf)
    d.line([0, 7, 15, 7], fill=rgb("#44424e"))
    d.line([0, 15, 15, 15], fill=rgb("#44424e"))
    d.line([7, 0, 7, 7], fill=rgb("#44424e"))
    d.line([12, 8, 12, 15], fill=rgb("#44424e"))
    t.append(("floor_stone", sf))
    th = noise("#3a1f2c", 7)
    d = ImageDraw.Draw(th)
    for x, y in ((3, 5), (11, 4), (7, 11), (13, 13), (2, 13)):
        d.polygon([(x - 2, y + 1), (x, y - 4), (x + 2, y + 1)], fill=rgb("#c2476a"))
        d.point((x, y - 4), fill=rgb("#ffb0c0"))
    t.append(("floor_thorns", th))

    br = wall("#1d1a24", 8)
    t.append(("bedrock", br))
    t.append(("dirt_wall", wall("#6b4a3a", 9)))
    st = wall("#6a6676", 10)
    d = ImageDraw.Draw(st)
    d.line([2, 6, 7, 4, 9, 8], fill=rgb("#4c4858"))
    t.append(("stone", st))
    rw = wall("#5f4128", 11)
    d = ImageDraw.Draw(rw)
    for x in (2, 7, 12):
        d.line([x, 0, x + 2, 4, x, 8, x + 1, 10], fill=rgb("#8a6038"), width=2)
    t.append(("root_wall", rw))
    t.append(("copper_ore", ore("#e0874a", 12)))
    t.append(("iron_ore", ore("#d8c8c0", 13)))
    t.append(("crystal_ore", ore("#6fd0ff", 14)))
    ww = wall("#8a5c34", 15)
    d = ImageDraw.Draw(ww)
    for x in (0, 5, 10, 15):
        d.line([x, 0, x, 11], fill=rgb("#5d3d22"))
    t.append(("wood_wall", ww))
    sw = wall("#7a7886", 16)
    d = ImageDraw.Draw(sw)
    for y in (4, 8):
        d.line([0, y, 15, y], fill=rgb("#53515e"))
    for x, y in ((5, 0), (11, 4), (4, 8)):
        d.line([x, y, x, y + 4], fill=rgb("#53515e"))
    t.append(("stone_wall", sw))

    def door(d):
        d.rectangle([2, 1, 13, 14], fill=rgb("#8a5c34"))
        for x in (6, 10):
            d.line([x, 1, x, 14], fill=rgb("#5d3d22"))
        d.point((11, 8), fill=rgb("#ffd34d"))

    def door_open(d):
        d.rectangle([1, 1, 3, 14], fill=rgb("#8a5c34"))
        d.rectangle([12, 1, 14, 3], fill=rgb("#5d3d22"))

    def torch(d):
        d.rectangle([7, 7, 8, 14], fill=rgb("#8a5c34"))
        d.ellipse([5, 2, 10, 8], fill=rgb("#ff9a2e"))
        d.rectangle([7, 4, 8, 6], fill=rgb("#fff2a0"))

    def chest(c):
        def f(d):
            d.rectangle([2, 4, 13, 13], fill=rgb(c))
            d.rectangle([2, 4, 13, 7], fill=rgb(c, 1.25))
            d.line([2, 8, 13, 8], fill=OUT)
            d.rectangle([7, 7, 8, 10], fill=rgb("#ffd34d"))
        return f

    def bench(d):
        d.rectangle([1, 4, 14, 8], fill=rgb("#a9743f"))
        d.rectangle([2, 9, 4, 14], fill=rgb("#6e4827"))
        d.rectangle([11, 9, 13, 14], fill=rgb("#6e4827"))
        d.line([4, 3, 8, 3], fill=rgb("#c4c4d0"), width=2)

    def furnace(d):
        d.rectangle([2, 3, 13, 14], fill=rgb("#6a6676"))
        d.rectangle([4, 1, 11, 3], fill=rgb("#53515e"))
        d.rectangle([5, 8, 10, 13], fill=rgb("#2a1a20"))
        d.rectangle([6, 10, 9, 13], fill=rgb("#ff8a2e"))

    def anvil(d):
        d.rectangle([1, 4, 14, 7], fill=rgb("#8e93a8"))
        d.rectangle([5, 8, 10, 10], fill=rgb("#666b80"))
        d.rectangle([3, 11, 12, 14], fill=rgb("#4d5266"))

    def pot(d):
        d.ellipse([2, 5, 13, 14], fill=rgb("#4d5266"))
        d.ellipse([3, 4, 12, 8], fill=rgb("#c97a3e"))
        d.point((6, 2), fill=rgb("#dddddd"))
        d.point((9, 1), fill=rgb("#dddddd"))

    def altar(d):
        d.rectangle([2, 9, 13, 14], fill=rgb("#54406a"))
        d.rectangle([4, 5, 11, 9], fill=rgb("#6d5488"))
        d.polygon([(8, 0), (11, 3), (8, 6), (5, 3)], fill=rgb("#ff5a6e"))

    def mush(d):
        d.rectangle([7, 9, 8, 13], fill=rgb("#efe2cc"))
        d.pieslice([4, 5, 11, 12], 180, 360, fill=rgb("#d9835f"))
        d.point((6, 7), fill=rgb("#fff0d8"))

    def grass(d):
        for x, h in ((4, 6), (6, 9), (8, 5), (10, 8), (12, 6)):
            d.line([x, 14, x + (1 if x % 4 else -1), 14 - h], fill=rgb("#7fbf4f"))

    def glow(d):
        for x, y, s in ((5, 9, 3), (11, 11, 2), (9, 6, 2)):
            d.line([x, y, x, 14], fill=rgb("#cfeee9"))
            d.ellipse([x - s, y - s, x + s, y], fill=rgb("#58e6d9"))

    t += [("door", obj(door)), ("door_open", obj(door_open)), ("torch", obj(torch)),
          ("chest", obj(chest("#8a5c34"))), ("loot_chest", obj(chest("#7a3f7a"))),
          ("workbench", obj(bench)), ("furnace", obj(furnace)), ("anvil", obj(anvil)),
          ("cookpot", obj(pot)), ("altar", obj(altar)), ("mushroom", obj(mush)),
          ("grass", obj(grass)), ("glowcap", obj(glow))]
    bar = wall("#4a2a3a", 17)
    d = ImageDraw.Draw(bar)
    for x in (1, 6, 11):
        d.line([x, 15, x + 3, 8, x, 0], fill=rgb("#a0485e"), width=2)
    t.append(("barrier", bar))

    # ---- Phase 2: новые тайлы добавляются только в конец, чтобы не сдвигать старые ячейки ----
    cf = noise("#2c3a55", 18, 0.16, 60)
    d = ImageDraw.Draw(cf)
    for x, y in ((3, 4), (11, 2), (7, 10), (13, 12)):
        d.line([x, y, x + 2, y + 2], fill=rgb("#6fd0ff", 0.75))
        d.point((x, y), fill=rgb("#c8f0ff"))
    t.append(("floor_crystal", cf))
    mf = noise("#3a2c44", 19, 0.18, 70)
    d = ImageDraw.Draw(mf)
    d.line([0, 4, 4, 6, 8, 3, 12, 6, 15, 5], fill=rgb("#8a6aa0"))
    d.line([2, 15, 5, 11, 10, 13, 15, 10], fill=rgb("#75588c"))
    for x, y in ((6, 8), (13, 2), (2, 10)):
        d.point((x, y), fill=rgb("#e6c8f0"))
    t.append(("floor_mycelium", mf))
    bog = noise("#2a3a2c", 20, 0.2, 70)
    d = ImageDraw.Draw(bog)
    for x, y, r in ((4, 4, 2), (11, 6, 3), (6, 12, 2)):
        d.ellipse([x - r, y - r, x + r, y + r], fill=rgb("#3f6a3a"))
        d.point((x - 1, y - 1), fill=rgb("#b4d63a"))
    t.append(("floor_spore_bog", bog))

    cw = wall("#3d5578", 21)
    d = ImageDraw.Draw(cw)
    for x, y in ((3, 5), (9, 3), (13, 7)):
        d.polygon([(x, y - 3), (x + 2, y + 2), (x - 2, y + 2)], fill=rgb("#6fd0ff"))
        d.point((x, y - 2), fill=rgb("#d8f6ff"))
    t.append(("crystal_wall", cw))
    mw = wall("#6a4a78", 22)
    d = ImageDraw.Draw(mw)
    for x, y in ((4, 4), (11, 6)):
        d.pieslice([x - 3, y - 3, x + 3, y + 3], 180, 360, fill=rgb("#c96ad0"))
        d.point((x - 1, y - 2), fill=rgb("#f6d8fa"))
        d.line([x, y, x, y + 2], fill=rgb("#e8dcc8"))
    t.append(("mushroom_wall", mw))
    t.append(("tin_ore", ore("#b9c7c9", 23)))
    t.append(("silver_ore", ore("#e6edf7", 24)))
    t.append(("obsidian_ore", ore("#7a55c8", 25)))

    def pod(d):
        d.ellipse([4, 6, 11, 14], fill=rgb("#8a4a96"))
        d.ellipse([5, 4, 10, 9], fill=rgb("#c96ad0"))
        d.point((7, 5), fill=rgb("#f6d8fa"))
        d.point((3, 3), fill=rgb("#b4d63a"))
        d.point((12, 2), fill=rgb("#b4d63a"))

    def forge(d):
        d.rectangle([1, 6, 14, 14], fill=rgb("#4d5266"))
        d.rectangle([3, 2, 12, 6], fill=rgb("#666b80"))
        d.rectangle([4, 9, 11, 13], fill=rgb("#2a1a20"))
        d.rectangle([5, 10, 10, 13], fill=rgb("#ff8a2e"))
        d.rectangle([6, 11, 9, 13], fill=rgb("#fff2a0"))
        d.line([2, 6, 13, 6], fill=rgb("#c98f3c"))
        d.rectangle([6, 0, 9, 2], fill=rgb("#8e93a8"))

    def alchemy(d):
        d.rectangle([1, 8, 14, 10], fill=rgb("#a9743f"))
        d.rectangle([2, 11, 4, 14], fill=rgb("#6e4827"))
        d.rectangle([11, 11, 13, 14], fill=rgb("#6e4827"))
        d.ellipse([3, 3, 8, 8], fill=rgb("#c96ad0"))
        d.rectangle([5, 1, 6, 3], fill=rgb("#d8e8f0"))
        d.ellipse([10, 4, 13, 8], fill=rgb("#58e6d9"))
        d.point((11, 3), fill=rgb("#d8e8f0"))

    def geode(d):
        chest("#3d5578")(d)
        d.polygon([(8, 1), (10, 4), (8, 6), (6, 4)], fill=rgb("#8fe4ff"))

    t += [("spore_pod", obj(pod)), ("forge", obj(forge)), ("alchemy_table", obj(alchemy)),
          ("geode_chest", obj(geode))]
    return t


# ---------------- иконки предметов ----------------
def icon(shape, color):
    img = new()
    d = ImageDraw.Draw(img)
    c, l, k = rgb(color), rgb(color, 1.4), rgb(color, 0.6)
    wood = rgb("#9a6b3f")
    if shape == "log":
        d.polygon([(2, 10), (10, 2), (14, 6), (6, 14)], fill=c)
        d.ellipse([9, 2, 14, 7], fill=l)
        d.point((11, 4), fill=k)
    elif shape == "chunk":
        d.polygon([(3, 6), (7, 2), (12, 4), (14, 10), (9, 14), (3, 12)], fill=c)
        d.polygon([(5, 6), (8, 4), (8, 7)], fill=l)
        d.line([9, 9, 12, 12], fill=k)
    elif shape == "leaf":
        d.polygon([(2, 14), (4, 6), (13, 2), (10, 11)], fill=c)
        d.line([2, 14, 12, 3], fill=k)
    elif shape == "mushroom":
        d.rectangle([6, 8, 9, 14], fill=rgb("#efe2cc"))
        d.pieslice([2, 2, 13, 14], 180, 360, fill=c)
        d.point((5, 5), fill=l)
        d.point((9, 4), fill=l)
    elif shape == "orb":
        d.ellipse([3, 4, 12, 13], fill=c)
        d.rectangle([5, 6, 6, 7], fill=l)
    elif shape == "plate":
        d.pieslice([2, 3, 13, 18], 180, 360, fill=c)
        d.line([7, 3, 7, 10], fill=k)
        d.point((5, 6), fill=l)
    elif shape == "sack":
        d.ellipse([3, 5, 12, 14], fill=c)
        d.rectangle([6, 2, 9, 5], fill=k)
        d.point((5, 8), fill=l)
    elif shape == "shard":
        d.polygon([(8, 1), (12, 8), (8, 14), (5, 8)], fill=c)
        d.line([8, 2, 7, 12], fill=l)
        d.polygon([(2, 9), (4, 7), (5, 13)], fill=k)
    elif shape == "ingot":
        d.polygon([(2, 9), (5, 5), (14, 5), (11, 9)], fill=l)
        d.polygon([(2, 9), (11, 9), (11, 12), (2, 12)], fill=c)
        d.polygon([(11, 9), (14, 5), (14, 8), (11, 12)], fill=k)
    elif shape == "wire":
        for r in (6, 4, 2):
            d.ellipse([8 - r, 8 - r, 7 + r, 7 + r], outline=c)
    elif shape == "gear":
        for a in range(8):
            x, y = 7.5 + 6 * math.cos(a * math.pi / 4), 7.5 + 6 * math.sin(a * math.pi / 4)
            d.rectangle([x - 1, y - 1, x + 1, y + 1], fill=c)
        d.ellipse([3, 3, 12, 12], fill=c)
        d.ellipse([6, 6, 9, 9], fill=k)
    elif shape == "heart":
        d.ellipse([2, 3, 8, 9], fill=c)
        d.ellipse([7, 3, 13, 9], fill=c)
        d.polygon([(2, 7), (13, 7), (8, 14), (7, 14)], fill=c)
        d.rectangle([4, 5, 5, 6], fill=l)
    elif shape == "pickaxe":
        d.line([3, 13, 10, 6], fill=wood, width=2)
        d.line([4, 3, 9, 3, 13, 7, 13, 12], fill=c, width=2)
    elif shape == "sword":
        d.line([5, 10, 13, 2], fill=c, width=3)
        d.line([6, 9, 13, 2], fill=l)
        d.line([3, 8, 8, 13], fill=rgb("#ffd34d"), width=2)
        d.line([2, 14, 5, 11], fill=wood, width=2)
    elif shape == "dagger":
        d.line([7, 9, 12, 4], fill=c, width=2)
        d.line([5, 8, 8, 11], fill=rgb("#ffd34d"))
        d.line([3, 13, 6, 10], fill=wood, width=2)
    elif shape == "hammer":
        d.line([2, 14, 9, 7], fill=wood, width=2)
        d.polygon([(6, 3), (9, 1), (15, 7), (12, 10)], fill=c)
        d.line([8, 3, 13, 8], fill=l)
    elif shape == "bow":
        d.arc([1, 1, 14, 14], 270, 180, fill=c, width=2)
        d.line([8, 2, 2, 8], fill=rgb("#dddddd"))
    elif shape == "staff":
        d.line([2, 14, 10, 6], fill=wood, width=2)
        d.polygon([(11, 1), (15, 5), (11, 9), (7, 5)], fill=c)
        d.point((10, 4), fill=l)
    elif shape == "arrow":
        d.line([3, 12, 11, 4], fill=wood)
        d.polygon([(9, 2), (14, 1), (13, 6)], fill=c)
        d.line([2, 10, 5, 13], fill=rgb("#e8e8e8"), width=2)
    elif shape == "helmet":
        d.pieslice([2, 2, 13, 17], 180, 360, fill=c)
        d.rectangle([2, 9, 4, 13], fill=c)
        d.rectangle([11, 9, 13, 13], fill=c)
        d.line([5, 4, 8, 3], fill=l)
    elif shape == "chestplate":
        d.polygon([(1, 3), (5, 2), (8, 4), (11, 2), (14, 3), (13, 8), (11, 7), (11, 14), (4, 14), (4, 7), (2, 8)], fill=c)
        d.line([8, 5, 8, 13], fill=k)
    elif shape == "legs":
        d.rectangle([3, 2, 12, 5], fill=c)
        d.rectangle([3, 6, 6, 14], fill=c)
        d.rectangle([9, 6, 12, 14], fill=c)
        d.line([3, 3, 12, 3], fill=l)
    elif shape == "boots":
        for x in (2, 9):
            d.rectangle([x, 4, x + 3, 12], fill=c)
            d.rectangle([x, 10, x + 5, 13], fill=k)
    elif shape == "gloves":
        d.rectangle([4, 5, 11, 12], fill=c)
        d.rectangle([4, 2, 5, 5], fill=c)
        d.rectangle([7, 1, 8, 5], fill=c)
        d.rectangle([10, 2, 11, 5], fill=c)
        d.rectangle([12, 7, 13, 10], fill=c)
        d.rectangle([5, 12, 10, 14], fill=k)
    elif shape == "shield":
        d.polygon([(2, 2), (13, 2), (13, 9), (8, 14), (7, 14), (2, 9)], fill=c)
        d.line([7, 3, 7, 12], fill=l)
        d.line([3, 7, 12, 7], fill=k)
    elif shape == "amulet":
        d.line([2, 1, 7, 8], fill=rgb("#ffd34d"))
        d.line([13, 1, 8, 8], fill=rgb("#ffd34d"))
        d.ellipse([4, 7, 11, 14], fill=c)
        d.point((6, 9), fill=l)
    elif shape == "ring":
        d.ellipse([3, 5, 12, 14], outline=rgb("#ffd34d"), width=2)
        d.polygon([(8, 1), (11, 4), (8, 7), (5, 4)], fill=c)
    elif shape == "bowl":
        d.pieslice([1, 1, 14, 14], 0, 180, fill=rgb("#9a6b3f"))
        d.ellipse([1, 5, 14, 9], fill=c)
        d.point((5, 3), fill=rgb("#eeeeee"))
        d.point((10, 2), fill=rgb("#eeeeee"))
    elif shape == "potion":
        d.rectangle([6, 1, 9, 5], fill=rgb("#d8e8f0"))
        d.ellipse([3, 5, 12, 14], fill=c)
        d.point((5, 8), fill=l)
    elif shape == "totem":
        d.rectangle([5, 2, 10, 14], fill=rgb("#6e4827"))
        d.rectangle([3, 4, 12, 6], fill=c)
        d.point((6, 9), fill=rgb("#ffffff"))
        d.point((9, 9), fill=rgb("#ffffff"))
        d.line([6, 12, 9, 12], fill=c)
    elif shape == "greatsword":
        d.line([4, 11, 14, 1], fill=c, width=4)
        d.line([6, 10, 14, 2], fill=l)
        d.line([2, 7, 8, 13], fill=rgb("#ffd34d"), width=2)
        d.line([1, 14, 4, 11], fill=wood, width=2)
    elif shape == "axe":
        d.line([2, 14, 11, 5], fill=wood, width=2)
        d.polygon([(8, 1), (14, 2), (15, 8), (11, 9), (7, 5)], fill=c)
        d.line([9, 2, 14, 3], fill=l)
        d.line([12, 8, 14, 7], fill=k)
    elif shape == "crossbow":
        d.line([2, 13, 12, 3], fill=wood, width=2)
        d.arc([4, -4, 20, 12], 90, 200, fill=c, width=2)
        d.line([5, 3, 13, 11], fill=rgb("#dddddd"))
        d.point((12, 3), fill=l)
    elif shape == "chip":
        d.rectangle([3, 3, 12, 12], fill=c)
        d.rectangle([6, 6, 9, 9], fill=k)
        for q in (5, 10):
            d.line([q, 1, q, 2], fill=rgb("#f09a55"))
            d.line([q, 13, q, 14], fill=rgb("#f09a55"))
            d.line([1, q, 2, q], fill=rgb("#f09a55"))
            d.line([13, q, 14, q], fill=rgb("#f09a55"))
        d.point((4, 4), fill=l)
    elif shape == "core":
        d.polygon([(8, 1), (14, 6), (11, 14), (4, 14), (1, 6)], fill=c)
        d.polygon([(8, 4), (11, 7), (8, 11), (5, 7)], fill=l)
        d.line([4, 13, 2, 7], fill=k)
        d.point((8, 7), fill=rgb("#ffffff"))
    else:
        raise SystemExit("неизвестная форма иконки: " + shape)
    return outline(img)


# ---------------- персонажи ----------------
def pixmap(rows, pal):
    img = new()
    p = img.load()
    for y, row in enumerate(rows[:16]):
        row = row.ljust(16, ".")[:16]
        for x, ch in enumerate(row):
            if ch != ".":
                p[x, y] = pal[ch]
    return img


SCOUT = [
    "",
    "......oooo",
    ".....oGGGGo",
    "....oGGGGGGo",
    "....oGssssGo",
    "....oGsesesGo",
    "....oGssssGo",
    ".....oGGGGo",
    "....obGGGGbo",
    "...osbbyybbso",
    "...osobbbboso",
    "....oobyyboo",
]
GUARD = [
    "",
    ".....oooooo",
    "....oMMMMMMo",
    "....oMMMMMMo",
    "....oMssssMo",
    "....osessesO",
    "....ossrrsso",
    "...oMorrrroMo",
    "..oMMbbbbbbMMo",
    "..osobbyybboso",
    "..osobbbbbboso",
    "....oobyyboo",
]
LEGS = [
    ["....oPPooPPo", "....oPo..oPo", "....ooo..ooo"],
    ["....oPPooPPo", "...oPo...oPo", "...ooo....ooo"],
    ["....oPPooPPo", ".....oPooPo", ".....oooooo"],
]

ENEMIES = {
    "root_slime": ({"o": OUT, "g": rgb("#5fae4a"), "w": rgb("#cdf5b0"), "e": OUT, "m": rgb("#33662a")}, [
        "", "", "", "", "",
        "......oooo",
        "....ooggggoo",
        "...oggwgggggo",
        "..oggwggggggo",
        "..oggegggeggo",
        ".ogggegggegggo",
        ".oggggggggggggo",
        ".ogggggmmgggggo",
        "..oggggggggggo",
        "...oooooooooo",
    ]),
    "beetle": ({"o": OUT, "c": rgb("#8a5a9e"), "l": rgb("#c795dc"), "d": rgb("#5a356e"), "e": rgb("#ffd34d")}, [
        "", "",
        "....o......o",
        ".....o....o",
        ".....oooooo",
        "..o.oeddddeo.o",
        "...ooddddddoo",
        ".....oclccco",
        "..oooclcdccooo",
        ".o..occcdccco.o",
        "....occcdccco",
        "..oooccccccooo",
        ".o...occccco..o",
        "......ooooo",
    ]),
    "spitter": ({"o": OUT, "g": rgb("#4f8f3a"), "l": rgb("#8fd06a"), "p": rgb("#c2476a"), "y": rgb("#d8f04a"), "w": rgb("#ffffff")}, [
        "",
        ".....ooooo",
        "...ooppppppoo",
        "..oppwppppwppo",
        "..opppyyyypppo",
        "..oppyyyyyyppo",
        "...opwpwpwppo",
        "....oopppppoo",
        "......oggo",
        "..ooo.oggo.ooo",
        ".ollgooggoogllo",
        "..oggggggggggo",
        "...oooggggooo",
        "....ogo..ogo",
        "....oo....oo",
    ]),
    "brute": ({"o": OUT, "w": rgb("#7a5232"), "l": rgb("#a9743f"), "d": rgb("#52361f"), "e": rgb("#ff8a2e"), "g": rgb("#6fae4a")}, [
        ".....ogo..ogo",
        "....ooooooooo",
        "...owwllwwwwwo",
        "...owewwwwewwo",
        "..oowwddddwwwoo",
        ".owwowwwwwwowwo",
        "olwwowllwwwowwlo",
        "owwwowlwwdwowwwo",
        "owwdowwwddwodwwo",
        "oddoowwwwwwooddo",
        ".oo.owwddwwo.oo",
        "....owwoowwo",
        "...owwwoowwwo",
        "...oddo..oddo",
        "...ooo....ooo",
    ]),
}

# Phase 2: враги глубинных биомов. Новые спрайты добавляются в конец листа.
ENEMIES_DEEP = {
    "shard_spitter": ({"o": OUT, "c": rgb("#6fd0ff"), "l": rgb("#d8f6ff"), "d": rgb("#3d6a9a"), "e": rgb("#ff5a6e"), "g": rgb("#54505e")}, [
        "",
        ".......oo",
        "......ollo",
        "...oo.olco.oo",
        "..olcooccoolco",
        "..occoocdoocdo",
        "...ocdocdocdo",
        "...oocccccdoo",
        "..ogcceccecgo",
        "..ogccccccdgo",
        "...ogcdddcgo",
        "..oggggggggo",
        ".ogo.oggo.ogo",
        ".oo...oo...oo",
    ]),
    "spore_burster": ({"o": OUT, "p": rgb("#c96ad0"), "l": rgb("#f6d8fa"), "d": rgb("#8a4a96"), "y": rgb("#b4d63a"), "e": OUT, "s": rgb("#e8dcc8")}, [
        "",
        "...y......y",
        "......oooo",
        "....oopppooo",
        "...oplppppypo",
        "..opllpppppppo",
        "..oppppyppppdo",
        "..opeppppepddo",
        "..oppppppppddo",
        "...opypppdddo",
        "....oodddddo",
        "......osso",
        ".....ossso",
        "....oso.oso",
        "....oo...oo",
    ]),
    "crystal_matriarch": ({"o": OUT, "c": rgb("#8fe4ff"), "l": rgb("#ffffff"), "d": rgb("#4a78b8"), "e": rgb("#ff3355"), "v": rgb("#6a4fa3"), "g": rgb("#3d5578")}, [
        ".o....oo....o",
        "olo..ollo..olo",
        "oco..occo..oco",
        "ocdo.occo.odco",
        ".ocdooccoodco",
        "..ocdvccvdco",
        "..ovvceecvvo",
        ".ovvccccccvvo",
        "ovvdcceeccdvvo",
        "ovgdccccccdgvo",
        ".ogddccccddgo",
        "..oggddddggo",
        ".ogo.oggo.ogo",
        "ogo...oo...ogo",
        "oo..........oo",
    ]),
}


def actors():
    out = []
    heroes = {
        "scout": (SCOUT, {"o": OUT, "G": rgb("#4f9a57"), "s": rgb("#f0c39a"), "e": OUT, "b": rgb("#8a5c34"), "y": rgb("#ffd34d"), "P": rgb("#3d4a66")}),
        "guard": (GUARD, {"o": OUT, "O": OUT, "M": rgb("#aab4cc"), "s": rgb("#d9a577"), "e": OUT, "r": rgb("#a0452e"), "b": rgb("#3f62b0"), "y": rgb("#ffd34d"), "P": rgb("#4a3a3a")}),
    }
    for name, (body, pal) in heroes.items():
        for i, legs in enumerate(LEGS):
            out.append((f"{name}_{i}", pixmap(body + [""] * (12 - len(body)) + legs, pal)))
        out.append((f"{name}_down", out[-3][1].rotate(90)))

    def add(name, pal, rows):
        a = pixmap(rows, pal)
        b = new()
        b.paste(a.crop((0, 0, 16, 15)), (0, 1))
        out.append((f"{name}_0", a))
        out.append((f"{name}_1", b))

    for name, (pal, rows) in ENEMIES.items():
        add(name, pal, rows)
    pal, rows = ENEMIES["beetle"]
    elite = dict(pal, c=rgb("#b8483f"), l=rgb("#f08a6a"), d=rgb("#7a2a2a"))
    add("elite_beetle", elite, rows)
    pal, rows = ENEMIES["brute"]
    add("crystal_golem", dict(pal, w=rgb("#4a6a96"), l=rgb("#8fe4ff"), d=rgb("#2f4466"), e=rgb("#ffffff"), g=rgb("#6fd0ff")), rows)
    pal, rows = ENEMIES["beetle"]
    add("fungal_stalker", dict(pal, c=rgb("#5a8a4a"), l=rgb("#c96ad0"), d=rgb("#35552e"), e=rgb("#b4d63a")), rows)
    for name, (pal, rows) in ENEMIES_DEEP.items():
        add(name, pal, rows)
    return out


def boss_frame(phase, frame):
    r = random.Random(5)
    heart = ["#7cff8a", "#ffb02e", "#ff3355"][phase]
    img = new(48)
    d = ImageDraw.Draw(img)
    for i in range(9):
        a = i / 9 * math.tau + 0.2
        wob = (frame * 2 - 1) * (1.5 if i % 2 else -1.5)
        mx, my = 24 + 15 * math.cos(a), 26 + 13 * math.sin(a)
        ex, ey = 24 + 22 * math.cos(a + 0.25) + wob, 26 + 20 * math.sin(a + 0.25)
        d.line([24, 26, mx, my], fill=rgb("#6e4827"), width=5)
        d.line([mx, my, ex, ey], fill=rgb("#8a6038"), width=3)
    d.ellipse([11, 12, 36, 40], fill=rgb("#6e4827"))
    d.ellipse([14, 14, 33, 36], fill=rgb("#8a6038"))
    for _ in range(45):
        x, y = r.randrange(14, 34), r.randrange(15, 37)
        d.line([x, y, x + r.randrange(-2, 3), y + 3], fill=rgb("#52361f"))
    for x in (15, 23, 31):
        d.polygon([(x - 3, 15), (x + (x - 23) // 3, 2 + abs(x - 23) // 2), (x + 3, 15)], fill=rgb("#a9743f"))
    for x in (17, 27):
        d.rectangle([x, 19, x + 3, 21], fill=rgb(heart, 1.3))
    s = 5 + phase + frame
    d.ellipse([24 - s, 30 - s, 23 + s, 30 + s], fill=rgb(heart, 0.7))
    d.ellipse([24 - s + 2, 30 - s + 2, 23 + s - 2, 30 + s - 2], fill=rgb(heart))
    d.rectangle([22, 27, 23, 28], fill=rgb("#ffffff"))
    return outline(img)


def main():
    (ROOT / "assets").mkdir(exist_ok=True)
    atlas = {}
    t = tiles()
    sheet("tiles", t, 16, atlas)
    tile_map = dict(t)
    items = json.loads((ROOT / "data/items.json").read_text(encoding="utf-8"))
    cells = []
    for it in items:
        if it["type"] == "block":
            cells.append((it["id"], tile_map[it["place"]]))
        elif it["type"] == "floor":
            cells.append((it["id"], tile_map["floor_wood" if it["place"] == "wood_floor" else "floor_stone"]))
        else:
            cells.append((it["id"], icon(*it["icon"])))
    sheet("items", cells, 16, atlas)
    sheet("actors", actors(), 16, atlas)
    sheet("boss", [(f"p{p + 1}_{f}", boss_frame(p, f)) for p in range(3) for f in range(2)], 48, atlas)
    ic = new(64)
    ic.paste(boss_frame(0, 0).resize((64, 64), Image.NEAREST), (0, 0))
    ic.save(ROOT / "assets/icon.png")
    (ROOT / "data/atlas.json").write_text(json.dumps(atlas), encoding="utf-8")


if __name__ == "__main__":
    main()
