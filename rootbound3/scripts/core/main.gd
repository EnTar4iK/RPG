extends Node
## Точка входа: меню, запуск мира, подключение и выход.

const Menu = preload("res://scripts/ui/menu.gd")
const Game = preload("res://scripts/core/game.gd")

var menu = null
var game = null
var _join_info: Dictionary = {}


func _ready() -> void:
	get_tree().set_auto_accept_quit(false)
	multiplayer.connected_to_server.connect(_on_connected)
	multiplayer.connection_failed.connect(_on_connect_failed)
	multiplayer.server_disconnected.connect(_on_server_lost)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_left)
	show_menu("")


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST:
		_save_if_host()
		Net.leave()
		get_tree().quit()


func show_menu(status: String) -> void:
	menu = Menu.new()
	menu.name = "Menu"
	add_child(menu)
	menu.host_requested.connect(_start_host, CONNECT_DEFERRED)
	menu.join_requested.connect(_start_join, CONNECT_DEFERRED)
	menu.set_status(status)


func _close_menu() -> void:
	if menu != null:
		remove_child(menu)
		menu.queue_free()
		menu = null


func _new_game() -> void:
	game = Game.new()
	game.name = "Game"
	add_child(game)
	game.leave_requested.connect(leave_game, CONNECT_DEFERRED)


func _start_host(info: Dictionary) -> void:
	if info["networked"]:
		var err = Net.host(info["port"])
		if err != OK:
			menu.set_status("Не удалось открыть порт %d (ошибка %d). Возможно, он занят." % [info["port"], err])
			return
	else:
		Net.leave()
	Net.stop_listen()
	_new_game()
	if not game.start_host(info["world"], info["seed"], info["nick"], info["hero"]):
		remove_child(game)
		game.queue_free()
		game = null
		if info["networked"]:
			Net.leave()
		if menu != null:
			menu.set_status("Не удалось загрузить мир: сохранение повреждено.")
		return
	_close_menu()
	if info["networked"]:
		Net.start_announce(_server_info.bind(info["world"], info["port"]))
		var text = "Сервер открыт. Адрес для друга: %s, порт %d" % [", ".join(Net.local_ips()), info["port"]]
		game.client.handle("msg", {"text": text})


func _server_info(world_name: String, port: int) -> Dictionary:
	var count = 0
	if game != null and game.server != null:
		count = game.server.players.size()
	return {"game": Net.MAGIC, "name": world_name, "port": port, "players": count}


func _start_join(info: Dictionary) -> void:
	var err = Net.join(info["ip"], info["port"])
	if err != OK:
		menu.set_status("Неверный адрес (ошибка %d)." % err)
		return
	_join_info = info
	menu.set_status("Подключение к %s:%d..." % [info["ip"], info["port"]])


func _on_connected() -> void:
	Net.stop_listen()
	_close_menu()
	_new_game()
	game.start_client(_join_info["nick"], _join_info["hero"])


func _on_connect_failed() -> void:
	Net.leave()
	if menu != null:
		menu.set_status("Не удалось подключиться. Проверьте адрес, порт и брандмауэр.")


func _on_server_lost() -> void:
	leave_game("Соединение с сервером потеряно.")


func _on_peer_connected(peer: int) -> void:
	if game != null and game.server != null:
		game.server.peer_connected(peer)


func _on_peer_left(peer: int) -> void:
	if game != null and game.server != null:
		game.server.remove_player(peer)


func _save_if_host() -> bool:
	if game != null and game.server != null:
		return game.server.save()
	return true


func leave_game(reason: String) -> void:
	if game == null:
		return
	var saved = _save_if_host()
	remove_child(game)
	game.queue_free()
	game = null
	Net.leave()
	if not saved:
		reason = "Внимание: не удалось сохранить мир! " + reason
	show_menu(reason)
