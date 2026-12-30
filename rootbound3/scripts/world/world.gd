extends RefCounted
## Сетка мира: полы, блоки и столкновения. Общая для сервера и клиента.

const W = 128
const H = 128
const T = 16.0
## Полуразмеры прямоугольника раскрытия карты вокруг игрока (в тайлах).
const REVEAL_HALF_X = 18
const REVEAL_HALF_Y = 11
## Предел длины запасного L-образного обхода в segment_free (px) для half = 5.
## Меньше 26 = 16 + 2 * 5, поэтому обход не может пересечь сплошной тайл стены.
const SEGMENT_L_MAX = 24.0

var floor_t: PackedByteArray = PackedByteArray()
var block_t: PackedByteArray = PackedByteArray()


func _init() -> void:
	floor_t.resize(W * H)
	block_t.resize(W * H)


static func tile_of(pos: Vector2) -> Vector2i:
	return Vector2i(floori(pos.x / T), floori(pos.y / T))


static func center_of(x: int, y: int) -> Vector2:
	return Vector2((x + 0.5) * T, (y + 0.5) * T)


## Открывает карту вокруг точки и возвращает обновлённый массив.
## Только что открытые индексы тайлов добавляются в out_new (если он передан).
static func reveal(seen: PackedByteArray, pos: Vector2, out_new = null) -> PackedByteArray:
	var t = tile_of(pos)
	for y in range(maxi(0, t.y - REVEAL_HALF_Y), mini(H, t.y + REVEAL_HALF_Y + 1)):
		for x in range(maxi(0, t.x - REVEAL_HALF_X), mini(W, t.x + REVEAL_HALF_X + 1)):
			var idx = y * W + x
			if seen[idx] == 0:
				seen[idx] = 1
				if out_new != null:
					out_new.append(idx)
	return seen


func inside(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < W and y < H


func get_block(x: int, y: int) -> int:
	if not inside(x, y):
		return Db.bid("bedrock")
	return block_t[y * W + x]


func get_floor(x: int, y: int) -> int:
	if not inside(x, y):
		return 0
	return floor_t[y * W + x]


func block_def(x: int, y: int) -> Dictionary:
	return Db.blocks[get_block(x, y)]


func is_solid(x: int, y: int) -> bool:
	return block_def(x, y).get("solid", false)


func box_free(pos: Vector2, half: float) -> bool:
	for y in range(floori((pos.y - half) / T), floori((pos.y + half - 0.01) / T) + 1):
		for x in range(floori((pos.x - half) / T), floori((pos.x + half - 0.01) / T) + 1):
			if is_solid(x, y):
				return false
	return true


func move_box(pos: Vector2, delta: Vector2, half: float) -> Vector2:
	# Если блок появился прямо на существе, даём ему выбраться.
	if not box_free(pos, half):
		return pos + delta
	var steps = maxi(1, ceili(delta.length() / 4.0))
	var step = delta / float(steps)
	for i in steps:
		var next = Vector2(pos.x + step.x, pos.y)
		if box_free(next, half):
			pos = next
		next = Vector2(pos.x, pos.y + step.y)
		if box_free(next, half):
			pos = next
	return pos


func line_free(a: Vector2, b: Vector2) -> bool:
	var n = ceili(a.distance_to(b) / 4.0)
	for i in range(1, n):
		var t = tile_of(a.lerp(b, float(i) / n))
		if is_solid(t.x, t.y):
			return false
	return true


## Проверяет допустимость пути бокса half из a в b: обе точки свободны,
## а движение не проходит сквозь стены. Основная проверка повторяет move_box.
## Запасная проверка — L-образный путь в пределах SEGMENT_L_MAX: клиент за интервал
## между пакетами мог сменить направление и обойти угол стены (скольжение).
func segment_free(a: Vector2, b: Vector2, half: float) -> bool:
	if not a.is_finite() or not b.is_finite():
		return false
	if not box_free(a, half) or not box_free(b, half):
		return false
	var delta = b - a
	var resolved = move_box(a, delta, half)
	if resolved.distance_to(b) <= 0.05:
		return true
	if absf(delta.x) + absf(delta.y) > SEGMENT_L_MAX:
		return false
	var r = move_box(a, Vector2(delta.x, 0.0), half)
	r = move_box(r, Vector2(0.0, b.y - r.y), half)
	if r.distance_to(b) <= 0.05:
		return true
	r = move_box(a, Vector2(0.0, delta.y), half)
	r = move_box(r, Vector2(b.x - r.x, 0.0), half)
	return r.distance_to(b) <= 0.05


## Ближайший к pos свободный тайл в квадрате ±max_tiles (центр тайла должен проходить box_free).
## При равном расстоянии выбирается меньший y, затем меньший x. Если свободного нет — возвращает pos.
func nearest_free_spot(pos: Vector2, half: float, max_tiles: int = 8) -> Vector2:
	var origin = tile_of(pos)
	var best = pos
	var best_dist = INF
	for dy in range(-max_tiles, max_tiles + 1):
		for dx in range(-max_tiles, max_tiles + 1):
			var x = origin.x + dx
			var y = origin.y + dy
			if not inside(x, y):
				continue
			var center = center_of(x, y)
			if not box_free(center, half):
				continue
			var d = center.distance_to(pos)
			if d < best_dist:
				best_dist = d
				best = center
	return best


func serialize() -> Dictionary:
	return {
		"floor": floor_t.compress(FileAccess.COMPRESSION_DEFLATE),
		"block": block_t.compress(FileAccess.COMPRESSION_DEFLATE),
	}


## Сериализация карты в том же формате, что serialize(), но тайлы вне исследованной
## области (mask[i] != 1) обнуляются. При некорректном размере маски скрывается вся карта.
func serialize_masked(mask: PackedByteArray) -> Dictionary:
	var floor_copy = floor_t.duplicate()
	var block_copy = block_t.duplicate()
	if mask.size() != W * H:
		floor_copy.fill(0)
		block_copy.fill(0)
	else:
		for i in W * H:
			if mask[i] != 1:
				floor_copy[i] = 0
				block_copy[i] = 0
	return {
		"floor": floor_copy.compress(FileAccess.COMPRESSION_DEFLATE),
		"block": block_copy.compress(FileAccess.COMPRESSION_DEFLATE),
	}


## Восстанавливает карту. При любой ошибке возвращает false и не меняет floor_t/block_t.
func deserialize(data: Dictionary) -> bool:
	var floor_raw = data.get("floor")
	var block_raw = data.get("block")
	if typeof(floor_raw) != TYPE_PACKED_BYTE_ARRAY or typeof(block_raw) != TYPE_PACKED_BYTE_ARRAY:
		return false
	var floor_bytes: PackedByteArray = floor_raw.decompress(W * H, FileAccess.COMPRESSION_DEFLATE)
	var block_bytes: PackedByteArray = block_raw.decompress(W * H, FileAccess.COMPRESSION_DEFLATE)
	if floor_bytes.size() != W * H or block_bytes.size() != W * H:
		return false
	floor_t = floor_bytes
	block_t = block_bytes
	return true
