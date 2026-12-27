extends Reference

const BASE = "https://bpb.iotun.com"
const MAX_ZIP = 16777216
const HIDDEN_IDS = ["bridge", "bpb_enhance", "bpb_market_manager"]
var folder = "user://bpb_market_v1/" + OS.get_executable_path().sha256_text().substr(0, 16) + "/"
var error = ""
var discovery = []

func matches(value, pattern):
	if typeof(value) != TYPE_STRING or value.length() > 256 or "\n" in value:
		return false
	var regex = RegEx.new()
	return regex.compile("^" + pattern + "$") == OK and regex.search(value) != null

func valid_id(id):
	return matches(id, "[a-z][a-z0-9_-]{0,47}") and not (id in HIDDEN_IDS)

func valid_version(v):
	return matches(v, "[0-9]{1,5}\\.[0-9]{1,5}\\.[0-9]{1,5}")

func valid_github(url):
	return matches(url, "https://github\\.com/[A-Za-z0-9_-]+/[A-Za-z0-9_.-]+") and not "/.." in url and not url.ends_with("/.")

func valid_release(id, github, entry):
	if typeof(entry) != TYPE_DICTIONARY or not valid_id(id) or not valid_github(github):
		return false
	var version = entry.get("version")
	var size = entry.get("bytes")
	if not valid_version(version) or not matches(entry.get("sha256"), "[a-f0-9]{64}"):
		return false
	if not (typeof(size) in [TYPE_INT, TYPE_REAL]) or size != int(size) or size < 1 or size > MAX_ZIP:
		return false
	if typeof(entry.get("hot_reload")) != TYPE_BOOL:
		return false
	if entry.get("source") != github + "/releases/tag/v" + version:
		return false
	if entry.get("url") != "/mods/runtime/" + id + "-" + version + ".zip":
		return false
	return matches(entry.get("entrypoint"), "res://mods/" + id + "/(?:[a-zA-Z0-9_-]+/)*[a-zA-Z0-9_-]+\\.gd")

func parse_catalog(doc):
	if typeof(doc) != TYPE_DICTIONARY or doc.get("schema") != "bpb.market.v1":
		return null
	if typeof(doc.get("mods")) != TYPE_ARRAY or doc.mods.size() > 500:
		return null
	var result = {}
	for row in doc.mods:
		if typeof(row) != TYPE_DICTIONARY or not valid_id(row.get("id")) or result.has(row.id):
			return null
		if row.get("base_game_version") != "1.1.10":
			return null
		for field in ["name", "description", "author"]:
			if typeof(row.get(field)) != TYPE_STRING or row[field].length() > 1024:
				return null
		if typeof(row.get("versions")) != TYPE_ARRAY or row.versions.empty() or row.versions.size() > 100:
			return null
		var versions = {}
		for entry in row.versions:
			if not valid_release(row.id, row.get("github"), entry) or versions.has(entry.version):
				return null
			versions[entry.version] = entry
		result[row.id] = row
	var found = doc.get("discovery", [])
	if typeof(found) != TYPE_ARRAY or found.size() > 500:
		return null
	var seen = {}
	for row in found:
		if typeof(row) != TYPE_DICTIONARY or not valid_id(row.get("id")) or result.has(row.id) or seen.has(row.id):
			return null
		if not valid_github(row.get("github")) or not valid_version(row.get("version")):
			return null
		for field in ["name", "author", "description"]:
			if typeof(row.get(field)) != TYPE_STRING or row[field].length() > (1024 if field == "description" else 100):
				return null
		if row.name.strip_edges() == "" or row.author.strip_edges() == "":
			return null
		seen[row.id] = true
	discovery = found.duplicate(true)
	return result


func hot_embedded(path):
	var script = ResourceLoader.load(path, "Script", true)
	if script == null or not script.can_instance():
		return false
	var methods = {}
	for info in script.get_script_method_list():
		methods[info.name] = true
	return methods.has("bpb_can_unload") and methods.has("bpb_unload")

func load_json(path):
	var file = File.new()
	if file.open(path, File.READ) != OK:
		return null
	var doc = null
	if file.get_len() <= 2097152:
		doc = JSON.parse(file.get_as_text()).result
	file.close()
	return doc

func zip_path(entry):
	return folder + entry.sha256 + ".zip"

# Godot 在 Windows 上持有已挂载 ZIP 的文件句柄。批量保存时只挂载副本，
# 正式缓存保持可回滚；进程结束后由下一次启动回收这些只读副本。
func mount_path(entry):
	var path = zip_path(entry)
	if not staged.has(path):
		return path
	var copy = folder + "session-" + str(OS.get_process_id()) + "-" + entry.sha256 + ".zip"
	if not checked(copy, entry):
		if Directory.new().copy(path, copy) != OK or not checked(copy, entry):
			return ""
	return copy

func _clear_sessions(directory):
	if directory.open(folder) != OK or directory.list_dir_begin(true, true) != OK:
		return
	var name = directory.get_next()
	while name != "":
		if matches(name, "session-[0-9]+-[0-9a-f]{64}\\.zip") and not directory.current_is_dir():
			directory.remove(name)
		name = directory.get_next()
	directory.list_dir_end()

func checked(path, entry):
	var file = File.new()
	if file.open(path, File.READ) != OK:
		return false
	var size = file.get_len()
	file.close()
	return size == int(entry.bytes) and file.get_sha256(path) == entry.sha256


# 下载包仅在提交时进入正式缓存。修复损坏文件也可放弃和回滚。
var staged = {}
var published = {}

func stage_zip(id, entry, bytes):
	if bytes.size() != int(entry.bytes):
		return false
	var path = zip_path(entry) + ".pending-" + str(OS.get_process_id())
	var file = File.new()
	if file.open(path, File.WRITE) != OK:
		return false
	file.store_buffer(bytes)
	file.close()
	if not checked(path, entry) or not isolated(path, id, entry):
		Directory.new().remove(path)
		return false
	staged[zip_path(entry)] = path
	return true

func cached(id, entry):
	var path = zip_path(entry)
	path = staged.get(path, path)
	return checked(path, entry) and isolated(path, id, entry)

func prepare_cache(edits):
	for id in edits:
		var item = edits[id]
		if item.has("release") and not item.get("removed", false):
			if not valid_release(id, item.github, item.release) or not cached(id, item.release):
				return false
	var directory = Directory.new()
	for id in edits:
		var item = edits[id]
		if not item.has("release") or item.get("removed", false):
			continue
		var path = zip_path(item.release)
		if not staged.has(path):
			continue
		var backup = ""
		if directory.file_exists(path):
			backup = staged[path] + ".before"
			if directory.file_exists(backup) or directory.rename(path, backup) != OK:
				return false
		published[path] = backup
		if directory.rename(staged[path], path) != OK:
			return false
	return true

func finish_cache(success):
	var directory = Directory.new()
	var ok = true
	for path in published:
		var backup = published[path]
		if not success and directory.file_exists(path):
			if directory.rename(path, staged[path]) != OK:
				ok = false
		if backup != "":
			var err = directory.remove(backup) if success else directory.rename(backup, path)
			if err != OK:
				ok = false
	published.clear()
	return ok

func tidy(edits):
	var keep = {}
	for item in edits.values():
		if item.has("release") and not item.get("removed", false):
			keep[zip_path(item.release)] = true
	var directory = Directory.new()
	for path in staged.keys():
		if not keep.has(path):
			if directory.file_exists(staged[path]) and directory.remove(staged[path]) != OK:
				push_warning("无法清理暂存下载 " + staged[path])
			staged.erase(path)

func read_state():
	var directory = Directory.new()
	if not directory.dir_exists(folder) and directory.make_dir_recursive(folder) != OK:
		error = "无法创建本机市场目录"
		return {}
	_clear_sessions(directory)
	var current = folder + "installed.json"
	if not directory.file_exists(current):
		if not directory.file_exists(current + ".bak"):
			return {}
		current += ".bak"
	var doc = load_json(current)
	if typeof(doc) != TYPE_DICTIONARY or doc.get("schema") != "bpb.installed.v1" or typeof(doc.get("items")) != TYPE_DICTIONARY:
		error = "安装记录损坏，已停止加载和写入"
		return {}
	for id in doc.items:
		var item = doc.items[id]
		if not valid_id(id) or typeof(item) != TYPE_DICTIONARY or typeof(item.get("enabled")) != TYPE_BOOL:
			error = "安装记录中的标识无效"
			return {}
		if item.has("release"):
			if not valid_release(id, item.get("github"), item.release) or typeof(item.get("name")) != TYPE_STRING:
				error = "本机版本与来源不匹配"
				return {}
		elif not matches(item.get("fingerprint"), "[a-f0-9]{64}"):
			error = "本机安装摘要不匹配"
			return {}
	return doc.items

func save_state(items):
	if error != "":
		return false
	var path = folder + "installed.json"
	var directory = Directory.new()
	var file = File.new()
	var text = JSON.print({"schema":"bpb.installed.v1","items":items})
	if text.to_utf8().size() > 2097152 or file.open(path + ".part", File.WRITE) != OK:
		return false
	file.store_string(text)
	file.close()
	if file.get_sha256(path + ".part") != text.sha256_text():
		return false
	if directory.file_exists(path):
		if directory.file_exists(path + ".bak") and directory.remove(path + ".bak") != OK:
			return false
		if directory.rename(path, path + ".bak") != OK:
			return false
	if directory.rename(path + ".part", path) != OK:
		if directory.file_exists(path + ".bak"):
			directory.rename(path + ".bak", path)
		return false
	return true


# 只接收站点生成的无注释、无分卷 ZIP。挂载前同时检查中央目录和每个本地文件头。
func isolated(path, id, entry):
	var file = File.new()
	if not valid_id(id) or file.open(path, File.READ) != OK:
		return false
	var result = _check_headers(file, "mods/" + id + "/", entry.entrypoint.substr(6))
	file.close()
	return result

func _check_headers(file, prefix, script):
	var tail = file.get_len() - 22
	if tail < 0:
		return false
	file.seek(tail)
	if file.get_32() != 0x06054b50 or file.get_32() != 0:
		return false
	var count = file.get_16()
	if count < 1 or count > 256 or count != file.get_16():
		return false
	var length = file.get_32()
	var offset = file.get_32()
	if offset + length != tail or file.get_16() != 0:
		return false
	var files = {}
	var total = 0
	var found = false
	for i in range(count):
		if offset + 46 > tail:
			return false
		file.seek(offset)
		if file.get_32() != 0x02014b50:
			return false
		file.seek(offset + 8)
		var flags = file.get_16()
		var method = file.get_16()
		if flags & 1 or not (method in [0, 8]):
			return false
		file.seek(offset + 20)
		var compressed = file.get_32()
		total += file.get_32()
		var size = file.get_16()
		var advance = 46 + size + file.get_16() + file.get_16()
		if total > MAX_ZIP or size > 160 or offset + advance > tail:
			return false
		file.seek(offset + 42)
		var local = file.get_32()
		var name = file.get_buffer(size).get_string_from_ascii()
		if name.length() != size or not name.begins_with(prefix) or files.has(name.to_lower()):
			return false
		if not matches(name, "(?:[a-zA-Z0-9_-][a-zA-Z0-9_.-]*/)+[a-zA-Z0-9_-][a-zA-Z0-9_.-]*"):
			return false
		files[name.to_lower()] = true
		found = found or name == script
		if local + 30 + size + compressed > tail - length:
			return false
		file.seek(local)
		if file.get_32() != 0x04034b50:
			return false
		file.seek(local + 6)
		if file.get_16() != flags or file.get_16() != method:
			return false
		file.seek(local + 26)
		if file.get_16() != size or local + 30 + size + file.get_16() + compressed > tail - length:
			return false
		if file.get_buffer(size).get_string_from_ascii() != name:
			return false
		offset += advance
	return offset == tail and found

func _newer(version, current):
	if current == "":
		return false
	var a = version.split(".")
	var b = current.split(".")
	for index in range(3):
		if int(a[index]) != int(b[index]):
			return int(a[index]) > int(b[index])
	return false

func rows(m):
	var result = []
	var ids = m.embedded.keys()
	for group in [m.items, m.catalog, m.pending, m.edits]:
		for id in group:
			if not id in ids:
				ids.append(id)
	for id in ids:
		var fixed = m.embedded.get(id, {})
		var builtin = fixed.get("builtin", false)
		var local = m._target(id)
		var dirty = m.edits.has(id)
		var removing = dirty and local.get("removed", false)
		var problem = "" if dirty else m.failures.get(id, "")
		var installed = builtin or dirty or (m._present(id) and problem == "")
		var desired = builtin or (not removing and local.get("enabled", false))
		var restart = m._restart(id)
		if not installed and not m.catalog.has(id) and not m.pending.has(id) and not m.failures.has(id):
			continue
		var meta = m.catalog.get(id, {})
		var versions = []
		for entry in meta.get("versions", []):
			versions.append(entry.version)
		var version = local.get("release", {}).get("version", fixed.get("version", "")) if installed else ""
		var running = builtin or m._running(id)
		var actual = version if builtin else (m.active_versions.get(id, "") if running else "")
		var description = meta.get("description", "")
		if builtin:
			description = "本机扩展，需关闭游戏后在桌面管理器中启停。"
		elif not m.catalog.has(id):
			description = "本机已安装的扩展。检查更新后可查看版本和作者信息。"
		if problem != "":
			description = problem + "。请检查更新后重新添加该版本。"
		elif dirty or restart:
			var now = "当前运行 v" + actual if running else "当前未运行"
			var target = "启用 v" + version if desired else ("移除" if removing else "停用")
			description = now + ("，重启后" if restart else "，保存后") + target + "。"
		result.append({
			"id":id, "name":meta.get("name", local.get("name", fixed.get("name", id))),
			"author":meta.get("author", ""), "description":fixed.get("description", description),
			"github":meta.get("github", local.get("github", "")),
			"version":version, "versions":versions, "installed":installed,
			"enabled":running, "active_version":actual, "builtin":builtin,
			"desired_enabled":desired, "dirty":dirty, "removing":removing,
			"load_error":problem,
			"configurable":m.get_mod_settings(id) != null, "pending_restart":restart,
			"update_available":installed and not versions.empty() and _newer(versions[0], version)
		})
	return result
