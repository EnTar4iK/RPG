extends RefCounted
## Сохранения миров (user://saves) и персонажей (user://saves/chars) на стороне хоста.
## Запись идёт через проверенный временный файл, есть резервная копия .bak.

const DIR = "user://saves"
const CHAR_DIR = "user://saves/chars"


## Простые имена дают прежний путь. Если в имени есть недопустимые символы, добавляется хеш:
## иначе «a:b» и «a?b» попали бы в один файл.
static func path_for(world_name: String) -> String:
	var safe = world_name.validate_filename()
	if safe != world_name:
		safe += "~" + world_name.sha256_text().left(12)
	return DIR + "/" + safe + ".sav"


## Миры, у которых есть .sav или хотя бы .bak. Имя из списка всегда открывает тот же файл.
static func list_worlds() -> Array:
	DirAccess.make_dir_recursive_absolute(DIR)
	var result = []
	for file_name in DirAccess.get_files_at(DIR):
		var base: String = file_name.trim_suffix(".bak")
		if not base.ends_with(".sav"):
			continue
		var world_name = base.get_basename()
		if not world_name in result:
			result.append(world_name)
	return result


static func has_save(world_name: String) -> bool:
	return _exists(path_for(world_name))


## Возвращает false при любом сбое; прежние .sav и .bak при этом остаются читаемыми.
## Файл более новой версии формата не перезаписывается.
static func write(world_name: String, data: Dictionary) -> bool:
	return _write_file(path_for(world_name), data)


## Кандидаты на загрузку по порядку: основной .sav, затем .bak.
## В результат попадают только читаемые словари; отсутствующие и битые файлы пропускаются.
static func read_candidates(world_name: String) -> Array:
	return _read_pair(path_for(world_name))


## Разбор .sav и .bak с учётом версии формата.
## candidates — как в read_candidates, но только с версией не выше max_supported_version.
## future_version — самая новая неподдерживаемая версия или 0. Если она не 0, мир открывать нельзя.
static func read_inspect(world_name: String, max_supported_version: int) -> Dictionary:
	var candidates = []
	var future_version = 0
	for candidate in read_candidates(world_name):
		var ver = version_of(candidate["data"])
		if ver > max_supported_version:
			future_version = maxi(future_version, ver)
		else:
			candidates.append(candidate)
	return {"candidates": candidates, "future_version": future_version}


## Версия формата: 1, если поля нет, и 0, если значение некорректно.
static func version_of(data: Dictionary) -> int:
	var raw = data.get("version", 1)
	if typeof(raw) == TYPE_INT:
		return maxi(0, raw)
	if typeof(raw) == TYPE_FLOAT and is_finite(raw) and raw == floorf(raw):
		return maxi(0, int(raw))
	return 0


## Копирует .bak на место .sav, не удаляя резервную копию. Более новый .sav не затирается.
static func promote_backup(world_name: String) -> bool:
	var path = path_for(world_name)
	var backup = _read_file(path + ".bak")
	if backup.is_empty() or version_of(_read_file(path)) > version_of(backup):
		return false
	return DirAccess.copy_absolute(path + ".bak", path) == OK


static func read(world_name: String) -> Dictionary:
	var candidates = read_candidates(world_name)
	if candidates.is_empty():
		return {}
	return candidates[0]["data"]


# ---------------- персонажи ----------------

## Токен игрока: 32 шестнадцатеричных символа в нижнем регистре.
static func is_valid_token(token: Variant) -> bool:
	if typeof(token) != TYPE_STRING or token.length() != 32:
		return false
	for c in token:
		if not c in "0123456789abcdef":
			return false
	return true


## Токен приходит по сети, поэтому в имя файла напрямую попадает только корректный.
static func character_path(token: String) -> String:
	var safe = token if is_valid_token(token) else "x" + token.sha256_text()
	return CHAR_DIR + "/" + safe + ".char"


## Есть ли файл персонажа. Если true, а load_character вернул {}, файл повреждён.
static func has_character(token: String) -> bool:
	return token != "" and _exists(character_path(token))


static func save_character(token: String, data: Dictionary) -> bool:
	if token == "":
		return false
	return _write_file(character_path(token), data)


## Данные персонажа из .char, а если он повреждён — из .bak. {} — персонажа нет или он не читается.
static func load_character(token: String) -> Dictionary:
	if token == "":
		return {}
	var candidates = _read_pair(character_path(token))
	return {} if candidates.is_empty() else candidates[0]["data"]


# ---------------- файлы ----------------

static func _exists(path: String) -> bool:
	return FileAccess.file_exists(path) or FileAccess.file_exists(path + ".bak")


## Словарь из файла или {}, если файла нет либо он не читается.
static func _read_file(path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {}
	var file = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var data = file.get_var()
	var read_err = file.get_error()
	file.close()
	if read_err != OK or not data is Dictionary:
		return {}
	return data


static func _read_pair(path: String) -> Array:
	var result = []
	for pair in [["sav", path], ["bak", path + ".bak"]]:
		var data = _read_file(pair[1])
		if not data.is_empty():
			result.append({"source": pair[0], "data": data})
	return result


## .tmp читается обратно до ротации: ошибка записи может проявиться только при закрытии файла.
static func _write_file(path: String, data: Dictionary) -> bool:
	var bak = path + ".bak"
	var tmp = path + ".tmp"
	var current = _read_file(path)
	if maxi(version_of(current), version_of(_read_file(bak))) > maxi(1, version_of(data)):
		push_error("Сохранение создано более новой версией игры, запись отменена: " + path)
		return false
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var file = FileAccess.open(tmp, FileAccess.WRITE)
	if file == null:
		push_error("Не удалось записать сохранение: " + tmp)
		return false
	file.store_var(data)
	var store_err = file.get_error()
	file.close()
	if store_err != OK or not _verify_file(tmp, data):
		_remove_file(tmp)
		push_error("Ошибка записи сохранения: " + tmp)
		return false
	# Повреждённый основной файл не должен вытеснить исправную резервную копию.
	if not current.is_empty() and DirAccess.rename_absolute(path, bak) != OK:
		_remove_file(tmp)
		push_error("Не удалось создать резервную копию: " + bak)
		return false
	if DirAccess.rename_absolute(tmp, path) != OK:
		_remove_file(tmp)
		if not FileAccess.file_exists(path) and FileAccess.file_exists(bak):
			DirAccess.copy_absolute(bak, path)
		push_error("Не удалось заменить сохранение: " + path)
		return false
	return true


static func _verify_file(path: String, data: Dictionary) -> bool:
	var saved = _read_file(path)
	return not saved.is_empty() and saved.size() == data.size() and saved.get("version") == data.get("version")


static func _remove_file(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)
