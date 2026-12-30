extends RefCounted
## Набор слотов. У штучных вещей могут быть собственные редкость и модификаторы.

## Доли единицы, кроме брони, которая прибавляется в очках.
const AFFIX_RANGES = {
	"crit_dmg": [0.05, 0.18], "atk_spd": [0.02, 0.08],
	"hp_pct": [0.02, 0.08], "elem_dmg": [0.03, 0.10],
	"move_spd": [0.01, 0.04], "armor_flat": [1.0, 4.0],
	"crit_chance": [0.01, 0.04], "mana_pct": [0.03, 0.10],
}

var slots: Array = []
var filters: Array = []


func _init(size: int = 40, slot_filters: Array = []) -> void:
	slots.resize(size)
	filters = slot_filters


static func max_stack(id: String) -> int:
	return int(Db.item(id).get("stack", 1))


static func make_slot(id: String, n: int = 1, rarity: int = -1, affixes: Array = []) -> Dictionary:
	var limit = max_stack(id)
	var slot = {"id": id, "n": clampi(n, 1, limit)}
	if limit != 1:
		return slot
	if rarity >= 0:
		slot["rarity"] = mini(rarity, 4)
	var mods = []
	for mod in affixes:
		if not mod is Dictionary or not AFFIX_RANGES.has(mod.get("k")):
			continue
		var value = mod.get("v")
		if not (value is float or value is int) or not is_finite(value) or value <= 0:
			continue
		mods.append({"k": str(mod["k"]), "v": float(value)})
		if mods.size() == 4:
			break
	if rarity >= 0 or not mods.is_empty():
		slot["affixes"] = mods
	return slot


## Вызывать только при создании новой вещи на сервере, а не при её переносе.
static func roll_equipment(id: String, min_rarity: int = -1) -> Dictionary:
	if max_stack(id) != 1:
		return make_slot(id)
	var base = int(Db.item(id).get("rarity", 0))
	# Отклонения от базовой редкости: -1 (10%), 0 (60%), +1/+2/+3/+4 (20/7/2/1%).
	var roll = randi_range(1, 100)
	var rarity = base - 1
	for threshold in [10, 70, 90, 97, 99]:
		if roll > threshold:
			rarity += 1
	rarity = clampi(rarity, clampi(min_rarity, 0, 4), 4)
	var keys = AFFIX_RANGES.keys()
	keys.shuffle()
	var mods = []
	for i in rarity:
		var key = keys[i]
		var bounds = AFFIX_RANGES[key]
		var step = 1.0 if key == "armor_flat" else 0.01
		var value = snappedf(randf_range(bounds[0], bounds[1]), step)
		mods.append({"k": key, "v": value})
	return make_slot(id, 1, rarity, mods)


func accepts(i: int, id: String) -> bool:
	if filters.is_empty():
		return true
	return Db.item(id).get("slot", "") == filters[i]


func is_empty() -> bool:
	for s in slots:
		if s != null:
			return false
	return true


func count(id: String) -> int:
	var total = 0
	for s in slots:
		if s != null and s["id"] == id:
			total += int(s["n"])
	return total


## Добавляет предметы и возвращает остаток, которому не хватило места.
func add(id: String, n: int) -> int:
	return add_slot({"id": id, "n": n})


func add_slot(slot: Dictionary) -> int:
	var id: String = slot["id"]
	var n = int(slot["n"])
	var limit = max_stack(id)
	for s in slots:
		if n > 0 and s != null and s["id"] == id and int(s["n"]) < limit:
			var put = mini(n, limit - int(s["n"]))
			s["n"] += put
			n -= put
	for i in slots.size():
		if n > 0 and slots[i] == null and accepts(i, id):
			var put = mini(n, limit)
			slots[i] = make_slot(id, put, slot.get("rarity", -1), slot.get("affixes", []))
			n -= put
	return n


func remove(id: String, n: int) -> bool:
	if count(id) < n:
		return false
	for i in range(slots.size() - 1, -1, -1):
		var s = slots[i]
		if n > 0 and s != null and s["id"] == id:
			var take = mini(n, int(s["n"]))
			s["n"] -= take
			n -= take
			if s["n"] <= 0:
				slots[i] = null
	return true


static func move(src, si: int, dst, di: int, half: bool) -> void:
	if si < 0 or si >= src.slots.size() or di < 0 or di >= dst.slots.size():
		return
	if src == dst and si == di:
		return
	var a = src.slots[si]
	if a == null or not dst.accepts(di, a["id"]):
		return
	var b = dst.slots[di]
	var n = int(a["n"])
	if half:
		n = ceili(n / 2.0)
	if b == null:
		dst.slots[di] = a.duplicate(true)
		dst.slots[di]["n"] = n
	elif b["id"] == a["id"] and max_stack(a["id"]) > 1:
		n = mini(n, max_stack(a["id"]) - int(b["n"]))
		b["n"] += n
	else:
		if not half and src.accepts(si, b["id"]):
			src.slots[si] = b
			dst.slots[di] = a
		return
	a["n"] -= n
	if a["n"] <= 0:
		src.slots[si] = null


## Быстрый перенос всего стака в другой контейнер (Shift+клик).
func quick_to(si: int, dst) -> void:
	if si < 0 or si >= slots.size() or slots[si] == null:
		return
	var a = slots[si]
	if dst.filters.is_empty():
		var left = dst.add_slot(a)
		if left <= 0:
			slots[si] = null
		else:
			a["n"] = left
		return
	var fallback = -1
	for i in dst.slots.size():
		if dst.accepts(i, a["id"]):
			if dst.slots[i] == null:
				move(self, si, dst, i, false)
				return
			fallback = i
	if fallback >= 0:
		move(self, si, dst, fallback, false)


func sort_slots(start: int) -> void:
	var totals = {}
	var entries = []
	for i in range(start, slots.size()):
		var s = slots[i]
		if s != null:
			if max_stack(s["id"]) == 1:
				entries.append(s)
			else:
				totals[s["id"]] = totals.get(s["id"], 0) + int(s["n"])
			slots[i] = null
	for id in totals:
		var left = totals[id]
		while left > 0:
			var n = mini(left, max_stack(id))
			entries.append(make_slot(id, n))
			left -= n
	entries.sort_custom(func(a, b):
		if a["id"] != b["id"]:
			return _sort_key(a["id"]) < _sort_key(b["id"])
		if a["n"] != b["n"]:
			return a["n"] > b["n"]
		return a.get("rarity", 0) > b.get("rarity", 0)
	)
	for i in entries.size():
		slots[start + i] = entries[i]


static func _sort_key(id: String) -> String:
	return str(Db.item(id).get("type", "")) + "/" + id


func to_data() -> Array:
	return slots.duplicate(true)


## Устойчиво восстанавливает слоты из сохранения: всё некорректное заменяется пустым слотом.
func from_data(data: Variant) -> void:
	for i in slots.size():
		slots[i] = null
	if not data is Array:
		return
	var entries: Array = data
	for i in slots.size():
		if i >= entries.size():
			break
		var entry = entries[i]
		if not entry is Dictionary:
			continue
		var raw_id = entry.get("id")
		if typeof(raw_id) != TYPE_STRING and typeof(raw_id) != TYPE_STRING_NAME:
			continue
		var id = str(raw_id)
		if not Db.items.has(id) or not accepts(i, id):
			continue
		var raw_n = entry.get("n")
		if typeof(raw_n) != TYPE_INT and typeof(raw_n) != TYPE_FLOAT:
			continue
		var n_value = float(raw_n)
		if not is_finite(n_value):
			continue
		var rarity = entry.get("rarity", -1)
		if not (rarity is int or rarity is float) or not is_finite(rarity):
			rarity = -1
		var mods = entry.get("affixes", [])
		slots[i] = make_slot(id, int(n_value), int(rarity), mods if mods is Array else [])
