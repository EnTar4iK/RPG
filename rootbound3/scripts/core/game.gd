extends Node
## Связующий узел и единственная точка игрового сетевого обмена (все RPC здесь).
## У хоста есть и server, и client. У подключившегося игрока — только client.

const Server = preload("res://scripts/server/server.gd")
const Client = preload("res://scripts/client/client.gd")

const RPC_MAX_DEPTH = 8
const RPC_MAX_STRING = 1024
## Предел числа значений в одном сообщении: от клиента и от сервера (карта, снимки).
const RPC_MAX_ITEMS_CLIENT = 256
const RPC_MAX_ITEMS_SERVER = 262144

signal leave_requested(reason)

var server = null
var client = null


func request_leave(reason: String) -> void:
	leave_requested.emit(reason)


func start_host(world_name: String, seed_value: int, nick: String, hero: String) -> bool:
	server = Server.new()
	server.name = "Server"
	server.game = self
	add_child(server)
	if not server.open_world(world_name, seed_value):
		remove_child(server)
		server.queue_free()
		server = null
		if client != null:
			remove_child(client)
			client.queue_free()
			client = null
		return false
	_make_client()
	server.join(1, nick, hero)
	return true


## Отключает удалённого пира (после reject/таймаута) или завершает игру локально. Не RPC.
func kick_peer(peer: int) -> void:
	if peer == 1:
		request_leave("Соединение с сервером потеряно.")
		return
	var mp = multiplayer.multiplayer_peer
	if mp is ENetMultiplayerPeer and peer in multiplayer.get_peers():
		mp.disconnect_peer(peer, false)


func start_client(nick: String, hero: String) -> void:
	_make_client()
	_srv_msg.rpc_id(1, "hello", {"nick": nick, "hero": hero, "ver": Net.VERSION, "token": Net.get_client_token()})


func _make_client() -> void:
	client = Client.new()
	client.name = "Client"
	client.game = self
	add_child(client)


# --- проверка входящих RPC ---

## Проверяет строение сообщения: строковые ключи, простые типы, конечные числа, размер и вложенность.
## Смысл полей проверяют server.handle и client.handle.
func validate_rpc_dict(data: Variant, max_items: int = RPC_MAX_ITEMS_CLIENT) -> bool:
	if not data is Dictionary:
		return false
	for key in data:
		if typeof(key) != TYPE_STRING and typeof(key) != TYPE_STRING_NAME:
			return false
	return _rpc_budget(data, max_items, 1) >= 0


## Возвращает остаток лимита значений или -1, если значение недопустимо.
func _rpc_budget(value: Variant, left: int, depth: int) -> int:
	left -= 1
	if left < 0 or depth > RPC_MAX_DEPTH:
		return -1
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_VECTOR2I, TYPE_COLOR:
			return left
		TYPE_FLOAT:
			return left if is_finite(value) else -1
		TYPE_VECTOR2:
			return left if value.is_finite() else -1
		TYPE_STRING, TYPE_STRING_NAME:
			return left if value.length() <= RPC_MAX_STRING else -1
		TYPE_PACKED_BYTE_ARRAY:
			return maxi(-1, left - value.size())
		TYPE_ARRAY:
			for item in value:
				left = _rpc_budget(item, left, depth + 1)
				if left < 0:
					return -1
			return left
		TYPE_DICTIONARY:
			for key in value:
				left = _rpc_budget(key, left, depth + 1)
				if left < 0:
					return -1
				left = _rpc_budget(value[key], left, depth + 1)
				if left < 0:
					return -1
			return left
	return -1


# --- клиент -> сервер ---

func to_server(kind: String, data: Dictionary = {}) -> void:
	if server != null:
		server.handle(1, kind, data.duplicate(true))
	else:
		_srv_msg.rpc_id(1, kind, data)


func send_input(data: Dictionary) -> void:
	if server != null:
		server.handle(1, "input", data)
	else:
		_srv_input.rpc_id(1, data)


# --- сервер -> клиент ---

func to_peer(peer: int, kind: String, data: Dictionary) -> void:
	if peer == 1:
		client.handle(kind, data.duplicate(true))
	elif peer in multiplayer.get_peers():
		_cli_msg.rpc_id(peer, kind, data)


func snapshot_to(peer: int, data: Dictionary) -> void:
	if peer == 1:
		client.apply_snapshot(data)
	elif peer in multiplayer.get_peers():
		_cli_snapshot.rpc_id(peer, data)


@rpc("any_peer", "call_remote", "reliable")
func _srv_msg(kind: String, data: Dictionary) -> void:
	if server != null and validate_rpc_dict(data):
		server.handle(multiplayer.get_remote_sender_id(), kind, data)


@rpc("any_peer", "call_remote", "unreliable_ordered")
func _srv_input(data: Dictionary) -> void:
	if server != null and validate_rpc_dict(data):
		server.handle(multiplayer.get_remote_sender_id(), "input", data)


@rpc("authority", "call_remote", "reliable")
func _cli_msg(kind: String, data: Dictionary) -> void:
	if client == null:
		return
	if not validate_rpc_dict(data, RPC_MAX_ITEMS_SERVER):
		push_warning("Отброшено некорректное сообщение сервера: %s" % kind)
		return
	client.handle(kind, data)


@rpc("authority", "call_remote", "unreliable_ordered", 1)
func _cli_snapshot(data: Dictionary) -> void:
	if client == null:
		return
	if not validate_rpc_dict(data, RPC_MAX_ITEMS_SERVER):
		push_warning("Отброшено некорректное сообщение сервера: %s" % "snapshot")
		return
	client.apply_snapshot(data)
