extends Node2D
## Динамическое освещение: маска темноты, один пиксель на тайл, сглаживается при растяжении.

const World = preload("res://scripts/world/world.gd")
const DARK_R: int = 5
const DARK_G: int = 4
const DARK_B: int = 15

var client = null
var _image: Image = null
var _texture: ImageTexture = null
var _light: PackedFloat32Array = PackedFloat32Array()
var _pixels: PackedByteArray = PackedByteArray()
var _block_lights: PackedFloat32Array = PackedFloat32Array()
var _x0: int = 0
var _y0: int = 0
var _w: int = 0
var _h: int = 0
var _left: float = 0.0
var _flicker_t: float = 0.0
var _torch_bid: int = -1


func _ready() -> void:
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	_torch_bid = int(Db.block_ids.get("torch", -1))
	_block_lights.resize(Db.blocks.size())
	for i in Db.blocks.size():
		_block_lights[i] = float(Db.blocks[i].get("light", 0.0))


func _process(delta: float) -> void:
	_flicker_t += delta
	_left -= delta
	if _left <= 0.0 and client.world != null:
		_left = 0.05
		_rebuild()
		queue_redraw()


func _rebuild() -> void:
	var view = client.view_rect()
	_x0 = floori(view.position.x / 16.0) - 2
	_y0 = floori(view.position.y / 16.0) - 2
	_w = ceili(view.size.x / 16.0) + 5
	_h = ceili(view.size.y / 16.0) + 5
	var ambient = 0.1
	if client.pos.distance_to(client.arena_point) < 210.0:
		ambient = 0.4
	var count = _w * _h
	if _light.size() != count:
		_light.resize(count)
	_light.fill(ambient)
	for p in client.players.values():
		_add_light(p["draw"] / 16.0, 8.5)
	var block_t: PackedByteArray = client.world.block_t
	var light_count = _block_lights.size()
	var min_y = maxi(0, _y0 - 7)
	var max_y = mini(World.H, _y0 + _h + 7)
	var min_x = maxi(0, _x0 - 7)
	var max_x = mini(World.W, _x0 + _w + 7)
	for y in range(min_y, max_y):
		var row_off = y * World.W
		for x in range(min_x, max_x):
			var bid = block_t[row_off + x]
			if bid < light_count:
				var radius = _block_lights[bid]
				if radius > 0.0:
					if bid == _torch_bid:
						var flick = 0.93 + 0.08 * sin(_flicker_t * 6.5 + x * 1.7 + y * 2.3) + 0.04 * sin(_flicker_t * 14.3 + x * 3.1)
						radius *= flick
					_add_light(Vector2(x + 0.5, y + 0.5), radius)
	var byte_len = count * 4
	if _pixels.size() != byte_len:
		_pixels.resize(byte_len)
	for i in count:
		var base = i * 4
		_pixels[base] = DARK_R
		_pixels[base + 1] = DARK_G
		_pixels[base + 2] = DARK_B
		_pixels[base + 3] = clampi(int((1.0 - _light[i]) * 239.7), 0, 255)
	if _image == null or _image.get_width() != _w or _image.get_height() != _h:
		_image = Image.create_from_data(_w, _h, false, Image.FORMAT_RGBA8, _pixels)
		_texture = ImageTexture.create_from_image(_image)
	else:
		_image.set_data(_w, _h, false, Image.FORMAT_RGBA8, _pixels)
		_texture.update(_image)


func _add_light(center: Vector2, radius: float) -> void:
	var inv_r = 1.0 / radius
	var y_start = maxi(0, floori(center.y - radius) - _y0)
	var y_end = mini(_h, ceili(center.y + radius) - _y0 + 1)
	var x_start = maxi(0, floori(center.x - radius) - _x0)
	var x_end = mini(_w, ceili(center.x + radius) - _x0 + 1)
	for y in range(y_start, y_end):
		var dy = (y + _y0 + 0.5) - center.y
		var dy2 = dy * dy
		var row_off = y * _w
		for x in range(x_start, x_end):
			var dx = (x + _x0 + 0.5) - center.x
			var d = sqrt(dx * dx + dy2)
			var value = minf(1.0, (1.0 - d * inv_r) * 1.7)
			var i = row_off + x
			if value > _light[i]:
				_light[i] = value


func _draw() -> void:
	if _texture != null:
		draw_texture_rect(_texture, Rect2(Vector2(_x0, _y0) * 16.0, Vector2(_w, _h) * 16.0), false)
