extends Node2D
## То, что должно быть видно и в темноте: предупреждения об атаках, имена, числа, частицы.

var client = null


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	if client.world == null:
		return
	_draw_hazards()
	_draw_actors()
	_draw_effects()
	var mouse = get_global_mouse_position()
	var t = Vector2i(floori(mouse.x / 16.0), floori(mouse.y / 16.0))
	if Vector2(t.x * 16 + 8, t.y * 16 + 8).distance_to(client.pos) <= 52.0:
		draw_rect(Rect2(t.x * 16, t.y * 16, 16, 16), Color(0.95, 0.78, 0.38, 0.45), false, 1.0)


func _text(at: Vector2, value: String, color: Color, size: int) -> void:
	var font = ThemeDB.fallback_font
	var zoom = 3.0
	if client.camera != null and client.camera.zoom.x > 0.01:
		zoom = client.camera.zoom.x
	var inv_zoom = 1.0 / zoom
	var font_size = maxi(8, int(round(size * zoom)))
	var outline = maxi(2, int(round(2.5 * zoom)))
	var span = 160.0 * zoom
	# Масштабируем пропорционально текущему зуму камеры, чтобы текст оставался чётким.
	draw_set_transform(at, 0.0, Vector2(inv_zoom, inv_zoom))
	draw_string_outline(font, Vector2(-span * 0.5, 0), value, HORIZONTAL_ALIGNMENT_CENTER, span, font_size, outline, Color.BLACK)
	draw_string(font, Vector2(-span * 0.5, 0), value, HORIZONTAL_ALIGNMENT_CENTER, span, font_size, color)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


func _draw_hazards() -> void:
	for h in client.hazards:
		var progress = clampf(1.0 - h["t"] / h["dur"], 0.0, 1.0)
		var edge = Color(1.0, 0.25, 0.2, 0.9)
		var fill = Color(1.0, 0.2, 0.15, 0.2 + 0.25 * progress)
		if h["shape"] == "circle":
			draw_circle(h["a"], h["r"] * progress, fill)
			draw_arc(h["a"], h["r"], 0.0, TAU, 40, edge, 1.0)
		else:
			draw_line(h["a"], h["b"], Color(fill, 0.15), h["r"] * 2.0)
			draw_line(h["a"], h["a"].lerp(h["b"], progress), fill, h["r"] * 2.0)
			var side = (h["b"] - h["a"]).normalized().orthogonal() * h["r"]
			draw_line(h["a"] + side, h["b"] + side, edge, 1.0)
			draw_line(h["a"] - side, h["b"] - side, edge, 1.0)


func _draw_actors() -> void:
	for e in client.enemies.values():
		if e["hp"] < 1.0 and e["type"] != "root_guardian":
			var at = e["draw"] + Vector2(-8, -13)
			draw_rect(Rect2(at, Vector2(16, 2)), Color(0, 0, 0, 0.7))
			draw_rect(Rect2(at, Vector2(16.0 * e["hp"], 2)), Color(0.9, 0.25, 0.3))
	for id in client.players:
		var p = client.players[id]
		var at = p["draw"]
		if id != client.my_id:
			_text(at + Vector2(0, -16), p["nick"], Color(0.7, 1.0, 0.7), 7)
			draw_rect(Rect2(at + Vector2(-8, -14), Vector2(16, 2)), Color(0, 0, 0, 0.7))
			draw_rect(Rect2(at + Vector2(-8, -14), Vector2(16.0 * p["hp"] / maxf(1.0, float(p["max_hp"])), 2)), Color(0.4, 0.9, 0.4))
		if p["downed"]:
			draw_arc(at, 11.0, 0.0, TAU, 24, Color(1.0, 0.3, 0.3), 1.0)
			draw_arc(at, 11.0, -PI * 0.5, -PI * 0.5 + TAU * p["revive"], 24, Color(0.4, 1.0, 0.5), 2.0)
			_text(at + Vector2(0, 18), "%d с" % ceili(p["bleed"]), Color(1.0, 0.6, 0.6), 7)


func _draw_effects() -> void:
	for f in client.effects:
		match f["kind"]:
			"dot":
				draw_rect(Rect2(f["pos"] - Vector2(1, 1), Vector2(2, 2)), f["color"])
			"text":
				_text(f["pos"], f["text"], f["color"], 7)
			"swing":
				var angle = f["dir"].angle()
				draw_arc(f["pos"], f["reach"] - 4.0, angle - f["arc"] * 0.5, angle + f["arc"] * 0.5, 14, Color(1, 1, 1, 0.7), 3.0)
