extends SceneTree
## Проверка сохранений, токена игрока и сетевых ограничений без окна.
## Запуск: godot --headless --path . -s tools/net_test.gd
## Код выхода 0 — все проверки прошли. Строки ERROR от движка ожидаемы: тест читает битые файлы.

const SaveSystem = preload("res://scripts/systems/save_system.gd")
const PREFIX = "__net_test"
const PORT = 24599

var _passed = 0
var _failed = 0
var _tokens = []


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args = OS.get_cmdline_user_args()
	if args.size() == 2 and args[0] == "--limited-write":
		# Дочерний процесс с ограничением размера файла: 0 — запись честно вернула false.
		quit(1 if SaveSystem.write(args[1], _big_save()) else 0)
		return
	_cleanup()
	_test_write()
	_test_corruption()
	_test_limited_write()
	_test_inspect()
	_test_names()
	_test_characters()
	_test_token()
	_test_rpc_guard()
	await _test_extra_peer()
	_cleanup()
	print("ИТОГ: %s — пройдено %d, ошибок %d" % ["PASS" if _failed == 0 else "FAIL", _passed, _failed])
	quit(0 if _failed == 0 else 1)


func _check(title: String, ok: bool) -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
	print("[%s] %s" % ["PASS" if ok else "FAIL", title])


func _save(mark: int, version: int = 1) -> Dictionary:
	return {"version": version, "mark": mark, "pos": Vector2(1, 2), "items": [{"id": "torch", "n": 5}, null]}


func _big_save() -> Dictionary:
	var data = _save(3)
	data["blob"] = Crypto.new().generate_random_bytes(200000)
	return data


func _put(path: String, bytes: PackedByteArray) -> void:
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_buffer(bytes)
	file.close()


func _put_save(path: String, data: Dictionary) -> void:
	var file = FileAccess.open(path, FileAccess.WRITE)
	file.store_var(data)
	file.close()


func _bytes(path: String) -> PackedByteArray:
	return FileAccess.get_file_as_bytes(path)


func _cleanup() -> void:
	for file_name in DirAccess.get_files_at(SaveSystem.DIR):
		if file_name.begins_with(PREFIX):
			DirAccess.remove_absolute(SaveSystem.DIR + "/" + file_name)
	for token in _tokens:
		for suffix in ["", ".bak", ".tmp"]:
			SaveSystem._remove_file(SaveSystem.character_path(token) + suffix)
	SaveSystem._remove_file("user://%s_token.cfg" % PREFIX)


func _test_write() -> void:
	var w = PREFIX + "_write"
	_check("первая запись", SaveSystem.write(w, _save(1)) and SaveSystem.read(w) == _save(1))
	_check("вторая запись", SaveSystem.write(w, _save(2)) and SaveSystem.read(w) == _save(2))
	_check("предыдущая версия лежит в .bak", SaveSystem._read_file(SaveSystem.path_for(w) + ".bak") == _save(1))
	_check(".tmp не остаётся", not FileAccess.file_exists(SaveSystem.path_for(w) + ".tmp"))


func _test_corruption() -> void:
	var w = PREFIX + "_corrupt"
	var path = SaveSystem.path_for(w)
	SaveSystem.write(w, _save(1))
	SaveSystem.write(w, _save(2))
	var full = _bytes(path)
	var tmp = path + ".tmp"
	var rejected = true
	for size in [0, 3, 4, 8, full.size() / 2, full.size() - 4]:
		_put(tmp, full.slice(0, size))
		rejected = rejected and not SaveSystem._verify_file(tmp, _save(2))
	_check("обрезанный .tmp не проходит проверку", rejected)
	_put_save(tmp, _save(2, 7))
	_check(".tmp с другой version не проходит проверку", not SaveSystem._verify_file(tmp, _save(2)))
	_put(tmp, full)
	_check("целый .tmp проходит проверку", SaveSystem._verify_file(tmp, _save(2)))
	SaveSystem._remove_file(tmp)

	_put(path, full.slice(0, full.size() / 2))
	_check("при битом .sav читается .bak", SaveSystem.read(w) == _save(1))
	_check("запись поверх битого .sav", SaveSystem.write(w, _save(3)) and SaveSystem.read(w) == _save(3))
	_check("битый .sav не вытеснил исправный .bak", SaveSystem._read_file(path + ".bak") == _save(1))


## Настоящий сбой записи: ОС обрывает файл на 8 КБ (RLIMIT_FSIZE).
func _test_limited_write() -> void:
	if OS.get_name() != "Linux":
		print("[SKIP] запись с ограничением размера файла: только Linux")
		return
	var w = PREFIX + "_limit"
	var path = SaveSystem.path_for(w)
	SaveSystem.write(w, _save(1))
	SaveSystem.write(w, _save(2))
	var sav = _bytes(path)
	var bak = _bytes(path + ".bak")
	# Без $: OS.execute передаёт аргументы через sh, и переменные раскрылись бы раньше времени.
	var command = "trap '' XFSZ; ulimit -f 8; exec '%s' --headless --path '%s' -s tools/net_test.gd -- --limited-write %s" % [
		OS.get_executable_path(), ProjectSettings.globalize_path("res://"), w]
	var out = []
	var code = OS.execute("bash", ["-c", command], out, true)
	_check("оборванная запись возвращает false", code == 0)
	_check("запись дошла до проверки .tmp", "Ошибка записи сохранения" in "".join(out))
	_check(".sav не изменился", _bytes(path) == sav)
	_check(".bak не изменился", _bytes(path + ".bak") == bak)


func _test_inspect() -> void:
	var w = PREFIX + "_future"
	var path = SaveSystem.path_for(w)
	_put_save(path, _save(20, 2))
	_put_save(path + ".bak", _save(10, 1))
	var info = SaveSystem.read_inspect(w, 1)
	_check("future_version = 2", info["future_version"] == 2)
	_check("в candidates только .bak v1", info["candidates"].size() == 1 and info["candidates"][0]["source"] == "bak")
	var sav = _bytes(path)
	_check("promote_backup не затирает новый .sav", not SaveSystem.promote_backup(w) and _bytes(path) == sav)
	_check("write не затирает новый .sav", not SaveSystem.write(w, _save(11, 1)) and _bytes(path) == sav)
	info = SaveSystem.read_inspect(w, 2)
	_check("поддерживаемая v2 открывается", info["future_version"] == 0 and info["candidates"].size() == 2)
	_check("обновление v1 → v2 разрешено", SaveSystem.write(PREFIX + "_up", _save(1)) and SaveSystem.write(PREFIX + "_up", _save(2, 2)))
	info = SaveSystem.read_inspect(PREFIX + "_missing", 1)
	_check("нет файлов — нет кандидатов", info == {"candidates": [], "future_version": 0})


func _test_names() -> void:
	_check("простое имя сохраняет прежний путь", SaveSystem.path_for("Мир 1") == "user://saves/Мир 1.sav")
	_check("a:b и a?b не совпадают", SaveSystem.path_for("a:b") != SaveSystem.path_for("a?b"))
	_check("a:b и a_b не совпадают", SaveSystem.path_for("a:b") != SaveSystem.path_for("a_b"))
	var w = PREFIX + "_n:1"
	SaveSystem.write(w, _save(1))
	SaveSystem.write(w, _save(2))
	var listed = SaveSystem.list_worlds().filter(func(n): return n.begins_with(PREFIX + "_n"))
	_check("мир с .sav и .bak указан один раз", listed.size() == 1)
	_check("имя из списка открывает тот же мир", listed.size() == 1 and SaveSystem.read(listed[0]) == _save(2))
	DirAccess.remove_absolute(SaveSystem.path_for(w))
	listed = SaveSystem.list_worlds().filter(func(n): return n.begins_with(PREFIX + "_n"))
	_check("мир с одним .bak есть в списке", listed.size() == 1 and SaveSystem.read(listed[0]) == _save(1))


func _test_characters() -> void:
	var token = Crypto.new().generate_random_bytes(16).hex_encode()
	var other = Crypto.new().generate_random_bytes(16).hex_encode()
	var evil = "../../" + PREFIX
	_tokens = [token, other, evil]
	_check("нового персонажа нет", not SaveSystem.has_character(token) and SaveSystem.load_character(token) == {})
	_check("персонаж сохраняется и читается", SaveSystem.save_character(token, _save(1)) and SaveSystem.load_character(token) == _save(1))
	_check("путь chars/<token>.char", FileAccess.file_exists("user://saves/chars/%s.char" % token))
	_check("чужой токен не видит персонажа", SaveSystem.load_character(other) == {})
	SaveSystem.save_character(token, _save(2))
	var path = SaveSystem.character_path(token)
	_put(path, _bytes(path).slice(0, 10))
	_check("битый .char восстанавливается из .bak", SaveSystem.load_character(token) == _save(1))
	_put(path + ".bak", PackedByteArray([1, 2, 3]))
	_check("повреждение отличимо от нового игрока", SaveSystem.has_character(token) and SaveSystem.load_character(token) == {})
	_check("токен с ../ не выходит из chars", SaveSystem.character_path(evil).get_base_dir() == SaveSystem.CHAR_DIR and not ".." in SaveSystem.character_path(evil))
	_check("пустой токен отклонён", not SaveSystem.save_character("", _save(1)))
	_check("персонажи не попадают в список миров", not SaveSystem.list_worlds().any(func(n): return token in n))


func _test_token() -> void:
	var net = root.get_node("Net")
	_check("Net.VERSION == 4", net.VERSION == 4)
	var path = "user://%s_token.cfg" % PREFIX
	var first = net._load_or_create_token(path)
	_check("токен — 32 hex-символа", SaveSystem.is_valid_token(first))
	_check("токен читается из файла повторно", net._load_or_create_token(path) == first)
	_put(path, "мусор".to_utf8_buffer())
	var second = net._load_or_create_token(path)
	_check("битый файл токена заменяется новым", SaveSystem.is_valid_token(second) and second != first and net._load_or_create_token(path) == second)
	var existed = FileAccess.file_exists(net.TOKEN_PATH)
	var real = net.get_client_token()
	net._token = ""
	_check("get_client_token одинаков после перезапуска", SaveSystem.is_valid_token(real) and net.get_client_token() == real)
	if not existed:
		SaveSystem._remove_file(net.TOKEN_PATH)
	net._token = ""


func _test_rpc_guard() -> void:
	var game = load("res://scripts/core/game.gd").new()
	var good = {"pos": Vector2(1, 2), "tile": Vector2i(1, 2), "from": ["inv", 3], "use": true, "nick": "Вася", "n": null}
	_check("обычное сообщение проходит", game.validate_rpc_dict(good) and game.validate_rpc_dict({}))
	var deep = []
	for i in 20:
		deep = [deep]
	var many = []
	many.resize(1000)
	var bad = [null, "text", [1], {1: "a"}, {"a": NAN}, {"a": INF}, {"a": Vector2(NAN, 0)}, {"a": "x".repeat(2000)},
		{"a": deep}, {"a": many}, {"a": PackedByteArray(many)}, {"a": RefCounted.new()}, {"a": Callable()}, {"a": {"b": [NAN]}}]
	for i in bad.size():
		_check("некорректное сообщение %d отклонено" % i, not game.validate_rpc_dict(bad[i]))
	_check("большая карта от сервера проходит", game.validate_rpc_dict({"floor": PackedByteArray(many)}, game.RPC_MAX_ITEMS_SERVER))
	game.free()


## Все MAX_PLAYERS удалённых пиров должны соединиться: последний получит отказ уже от server.join.
func _test_extra_peer() -> void:
	var net = root.get_node("Net")
	if net.host(PORT) != OK:
		_check("порт %d открыт" % PORT, false)
		return
	var peers = []
	for i in net.MAX_PLAYERS:
		var peer = ENetMultiplayerPeer.new()
		peer.create_client("127.0.0.1", PORT)
		peers.append(peer)
	var connected = 0
	var deadline = Time.get_ticks_msec() + 5000
	while connected < peers.size() and Time.get_ticks_msec() < deadline:
		await process_frame
		connected = 0
		for peer in peers:
			peer.poll()
			if peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
				connected += 1
	_check("соединились %d удалённых пира" % net.MAX_PLAYERS, connected == net.MAX_PLAYERS)
	for peer in peers:
		peer.close()
	net.leave()
