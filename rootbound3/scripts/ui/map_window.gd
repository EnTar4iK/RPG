extends PanelContainer
## Карта исследованной части мира с пользовательскими метками (ПКМ) и легендой.

const UiTheme = preload("res://scripts/ui/ui_theme.gd")
const World = preload("res://scripts/world/world.gd")

const ZOOM = 4.0
const BLOCK_COLORS = {
	"bedrock": "1d1a24",
	"dirt_wall": "8a5e4a",
	"stone": "7a7886",
	"root_wall": "6e4827",
	"crystal_wall": "4a78a8",
	"mushroom_wall": "6b4c7a",
	"copper_ore": "ff9a4a",
	"iron_ore": "f0e4dc",
	"crystal_ore": "6fd0ff",
	"tin_ore": "c9d4d8",
	"silver_ore": "e6f2ff",
	"obsidian_ore": "4a2a66",
	"wood_wall": "b5854f",
	"stone_wall": "9a98a8",
	"door": "d8a060",
	"door_open": "d8a060",
	"torch": "ffd34d",
	"chest": "ffd34d",
	"loot_chest": "d070ff",
	"geode_chest": "5ce1ff",
	"workbench": "ff9a2e",
	"furnace": "ff9a2e",
	"anvil": "ff9a2e",
	"cookpot": "ff9a2e",
	"forge": "ff6b2e",
	"alchemy_table": "88e06c",
	"altar": "ff5a6e",
	"barrier": "a0485e",
}
const FLOOR_COLORS = {
	"crystal_floor": "26354a",
	"mycelium": "3a2d47",
	"spore_bog": "274237",
}

static var _pins: Array = []
static var _pin_seq: int = 1

var client = null
var _view: Control
var _image: Image = null
var _texture: ImageTexture = null
var _pixels: PackedByteArray = PackedByteArray()
var _block_rgba: PackedByteArray = PackedByteArray()
var _floor_rgba: PackedByteArray = PackedByteArray()
var _left: float = 0.0
var _dirty: bool = true
var _last_tile: Vector2i = Vector2i(-9999, -9999)


func _ready() -> void:
	_build_palettes()
	var column = VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	add_child(column)
	column.add_child(UiTheme.label("Карта (M)   •   ПКМ по исследованной области — поставить / убрать метку", 14, Color("#f5c85c")))
	_view = Control.new()
	_view.custom_minimum_size = Vector2(World.W, World.H) * ZOOM
	_view.mouse_filter = Control.MOUSE_FILTER_STOP
	_view.draw.connect(_draw_map)
	_view.gui_input.connect(_on_map_input)
	column.add_child(_view)
	var legend = UiTheme.label("Белый — лагерь  |  Красный — арена  |  Зелёный — игроки  |  Золотой — метки  |  Фиол./Гол. — сундуки  |  Оранж. — станции", 11, Color(0.84, 0.82, 0.9))
	legend.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	legend.custom_minimum_size = Vector2(World.W * ZOOM, 0)
	column.add_child(legend)


func _notification(what: int) -> void:
	if what == NOTIFICATION_VISIBILITY_CHANGED and visible:
		_dirty = true
		_left = 0.0


func mark_dirty() -> void:
	_dirty = true


func _on_map_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT):
		return
	if client == null or client.world == null:
		return
	var click_at = event.position
	# Сначала проверяем, не нажали ли рядом с существующей меткой, чтобы удалить её.
	for i in range(_pins.size() - 1, -1, -1):
		var pin_screen = Vector2(_pins[i]["pos"]) / 16.0 * ZOOM
		if pin_screen.distance_to(click_at) <= 10.0:
			_pins.remove_at(i)
			_view.queue_redraw()
			_view.accept_event()
			return
	var tx = int(floorf(click_at.x / ZOOM))
	var ty = int(floorf(click_at.y / ZOOM))
	if tx < 0 or tx >= World.W or ty < 0 or ty >= World.H:
		return
	var idx = ty * World.W + tx
	if client.explored.size() != World.W * World.H or client.explored[idx] != 1:
		return
	_pins.append({"pos": Vector2(tx * 16.0 + 8.0, ty * 16.0 + 8.0), "label": "М%d" % _pin_seq})
	_pin_seq += 1
	if _pins.size() > 16:
		_pins.pop_front()
	_view.queue_redraw()
	_view.accept_event()


func _build_palettes() -> void:
	_block_rgba.resize(Db.blocks.size() * 4)
	for i in Db.blocks.size():
		var key = str(Db.blocks[i].get("key", ""))
		var base = i * 4
		if BLOCK_COLORS.has(key):
			var c = Color(BLOCK_COLORS[key])
			_block_rgba[base] = c.r8
			_block_rgba[base + 1] = c.g8
			_block_rgba[base + 2] = c.b8
			_block_rgba[base + 3] = 255
		else:
			_block_rgba[base + 3] = 0
	_floor_rgba.resize(Db.floors.size() * 4)
	for i in Db.floors.size():
		var f = Db.floors[i]
		var key = str(f.get("key", f.get("tile", "")))
		var c = Color("2f2628")
		if FLOOR_COLORS.has(key):
			c = Color(FLOOR_COLORS[key])
		elif f.has("damage"):
			c = Color("c2476a")
		var base = i * 4
		_floor_rgba[base] = c.r8
		_floor_rgba[base + 1] = c.g8
		_floor_rgba[base + 2] = c.b8
		_floor_rgba[base + 3] = 255


func _process(delta: float) -> void:
	if not visible or client.world == null:
		return
	var tile = Vector2i(floori(client.pos.x / 16.0), floori(client.pos.y / 16.0))
	if tile != _last_tile:
		_last_tile = tile
		_dirty = true
	_left -= delta
	if _dirty or _left <= 0.0:
		_left = 0.8
		if _dirty:
			_dirty = false
			_rebuild()
		_view.queue_redraw()


func _rebuild() -> void:
	var total = World.W * World.H
	if _pixels.size() != total * 4:
		_pixels.resize(total * 4)
	var world = client.world
	var explored: PackedByteArray = client.explored
	var has_explored = explored.size() == total
	var block_t: PackedByteArray = world.block_t
	var floor_t: PackedByteArray = world.floor_t
	var max_b = Db.blocks.size()
	var max_f = Db.floors.size()
	for i in total:
		var out = i * 4
		if not has_explored or explored[i] != 1:
			_pixels[out] = 5
			_pixels[out + 1] = 5
			_pixels[out + 2] = 10
			_pixels[out + 3] = 255
			continue
		var bid = block_t[i]
		var b_off = bid * 4
		if bid < max_b and _block_rgba[b_off + 3] == 255:
			_pixels[out] = _block_rgba[b_off]
			_pixels[out + 1] = _block_rgba[b_off + 1]
			_pixels[out + 2] = _block_rgba[b_off + 2]
			_pixels[out + 3] = 255
		else:
			var fid = floor_t[i]
			var f_off = (fid if fid < max_f else 0) * 4
			_pixels[out] = _floor_rgba[f_off]
			_pixels[out + 1] = _floor_rgba[f_off + 1]
			_pixels[out + 2] = _floor_rgba[f_off + 2]
			_pixels[out + 3] = 255
	if _image == null:
		_image = Image.create_from_data(World.W, World.H, false, Image.FORMAT_RGBA8, _pixels)
		_texture = ImageTexture.create_from_image(_image)
	else:
		_image.set_data(World.W, World.H, false, Image.FORMAT_RGBA8, _pixels)
		_texture.update(_image)


func _marker(point: Vector2, color: Color) -> void:
	var at = point / 16.0 * ZOOM
	_view.draw_circle(at, 5.0, Color.BLACK)
	_view.draw_circle(at, 3.5, color)


func _draw_pin(pin: Dictionary, font: Font) -> void:
	var at = Vector2(pin["pos"]) / 16.0 * ZOOM
	var diamond = PackedVector2Array([at + Vector2(0, -6), at + Vector2(5, 0), at + Vector2(0, 6), at + Vector2(-5, 0)])
	_view.draw_colored_polygon(diamond, Color("#f5c85c"))
	diamond.append(diamond[0])
	_view.draw_polyline(diamond, Color.BLACK, 1.5)
	_view.draw_string_outline(font, at + Vector2(-18, -8), str(pin["label"]), HORIZONTAL_ALIGNMENT_CENTER, 36, 10, 3, Color.BLACK)
	_view.draw_string(font, at + Vector2(-18, -8), str(pin["label"]), HORIZONTAL_ALIGNMENT_CENTER, 36, 10, Color("#fff2b2"))


func _draw_map() -> void:
	if _texture == null:
		return
	var font = _view.get_theme_default_font()
	_view.draw_texture_rect(_texture, Rect2(Vector2.ZERO, _view.custom_minimum_size), false)
	_marker(client.spawn_point, Color.WHITE)
	_marker(client.arena_point, Color(1.0, 0.2, 0.3))
	for pin in _pins:
		_draw_pin(pin, font)
	for p in client.players.values():
		_marker(p["draw"], Color(0.3, 1.0, 0.4))
