extends Node
## Автозагрузка: транспорт ENet и поиск серверов в локальной сети (UDP broadcast).

const VERSION = 4
const PORT = 24565
const DISCOVERY_PORT = 24566
const MAX_PLAYERS = 4
const MAGIC = "rootbound"
const TOKEN_PATH = "user://client_token.cfg"

const SaveSystem = preload("res://scripts/systems/save_system.gd")

var found: Dictionary = {}

var _announcer: PacketPeerUDP = null
var _listener: PacketPeerUDP = null
var _info: Callable
var _announce_left: float = 0.0
var _token: String = ""


func host(port: int) -> int:
	leave()
	var peer = ENetMultiplayerPeer.new()
	# Одно место сверх лимита: лишний игрок доходит до hello и сразу получает «Сервер заполнен».
	var err = peer.create_server(port, MAX_PLAYERS)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	return OK


func join(ip: String, port: int) -> int:
	leave()
	var peer = ENetMultiplayerPeer.new()
	var err = peer.create_client(ip, port)
	if err != OK:
		return err
	multiplayer.multiplayer_peer = peer
	return OK


func leave() -> void:
	stop_announce()
	var peer = multiplayer.multiplayer_peer
	if peer is ENetMultiplayerPeer:
		peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


## Постоянный секретный идентификатор этого игрока. Его нельзя показывать другим игрокам.
func get_client_token() -> String:
	if _token == "":
		_token = _load_or_create_token(TOKEN_PATH)
	return _token


func _load_or_create_token(path: String) -> String:
	var config = ConfigFile.new()
	if config.load(path) == OK:
		var saved = config.get_value("identity", "token", "")
		if SaveSystem.is_valid_token(saved):
			return saved
	var token = Crypto.new().generate_random_bytes(16).hex_encode()
	config = ConfigFile.new()
	config.set_value("identity", "token", token)
	if config.save(path) != OK:
		push_warning("Не удалось сохранить токен игрока: " + path)
	return token


func start_announce(info: Callable) -> void:
	_info = info
	_announcer = PacketPeerUDP.new()
	_announcer.set_broadcast_enabled(true)
	_announce_left = 0.0


func stop_announce() -> void:
	if _announcer != null:
		_announcer.close()
	_announcer = null


func start_listen() -> bool:
	stop_listen()
	found.clear()
	_listener = PacketPeerUDP.new()
	if _listener.bind(DISCOVERY_PORT) != OK:
		_listener = null
		return false
	return true


func is_listening() -> bool:
	return _listener != null


func stop_listen() -> void:
	if _listener != null:
		_listener.close()
	_listener = null


func local_ips() -> Array:
	var result = []
	for address in IP.get_local_addresses():
		if address.count(".") == 3 and not address.begins_with("127.") and not address.begins_with("169.254."):
			result.append(address)
	return result


func _process(delta: float) -> void:
	if _announcer != null:
		_announce_left -= delta
		if _announce_left <= 0.0:
			_announce_left = 1.0
			var packet = JSON.stringify(_info.call()).to_utf8_buffer()
			for address in ["255.255.255.255", "127.0.0.1"]:
				_announcer.set_dest_address(address, DISCOVERY_PORT)
				_announcer.put_packet(packet)
	if _listener == null:
		return
	while _listener.get_available_packet_count() > 0:
		var data = _listener.get_packet()
		var ip = _listener.get_packet_ip()
		# Валидация UDP-пакета: чужой, слишком большой или повреждённый пакет пропускаем.
		if data.size() > 512:
			continue
		var info = JSON.parse_string(data.get_string_from_utf8())
		if not info is Dictionary or info.get("game") != MAGIC:
			continue
		# JSON-числа приходят как float, поэтому проверяем тип и конечность явно.
		var raw_port = info.get("port")
		if typeof(raw_port) != TYPE_INT and typeof(raw_port) != TYPE_FLOAT:
			continue
		var port_value = float(raw_port)
		if not is_finite(port_value) or port_value != floorf(port_value) or port_value < 1.0 or port_value > 65535.0:
			continue
		var raw_players = info.get("players")
		if typeof(raw_players) != TYPE_INT and typeof(raw_players) != TYPE_FLOAT:
			continue
		var players_value = float(raw_players)
		if not is_finite(players_value) or players_value < 0.0:
			continue
		var raw_name = info.get("name")
		if typeof(raw_name) != TYPE_STRING:
			continue
		info["port"] = int(port_value)
		info["players"] = int(players_value)
		info["name"] = raw_name.left(64)
		info["ip"] = ip
		info["seen"] = Time.get_ticks_msec()
		found["%s:%d" % [ip, info["port"]]] = info
	for key in found.keys():
		if Time.get_ticks_msec() - found[key]["seen"] > 3500:
			found.erase(key)
