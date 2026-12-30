extends Reference
# 只回收本安装目录、内容与名称可相互核验的文件。配置、用户数据和未知文件不参与。

func _references(store, path, keep):
	if not File.new().file_exists(path):
		return true
	var doc = store.load_json(path)
	if typeof(doc) != TYPE_DICTIONARY or doc.get("schema") != "bpb.installed.v1" or typeof(doc.get("items")) != TYPE_DICTIONARY:
		return false
	for id in doc.items:
		var item = doc.items[id]
		if not store.valid_id(id) or typeof(item) != TYPE_DICTIONARY or typeof(item.get("enabled")) != TYPE_BOOL:
			return false
		if item.has("release"):
			if not store.valid_release(id, item.get("github"), item.release):
				return false
			keep[item.release.sha256] = true
		elif not store.matches(item.get("fingerprint"), "[a-f0-9]{64}"):
			return false
	return true

func _known_zip(store, path, sha):
	var file = File.new()
	if file.open(path, File.READ) != OK:
		return false
	var ok = file.get_len() >= 52 and file.get_len() <= store.MAX_ZIP and file.get_32() == 0x04034b50
	if ok:
		file.seek(26)
		var length = file.get_16()
		file.seek(30)
		if length > 160 or length > file.get_len() - 30:
			ok = false
		else:
			var first = file.get_buffer(length).get_string_from_ascii()
			var parts = first.split("/")
			ok = parts.size() >= 3 and parts[0] == "mods" and store.valid_id(parts[1])
			if ok:
				ok = store._check_headers(file, "mods/" + parts[1] + "/", first)
	file.close()
	return ok and file.get_sha256(path) == sha

func _stale(path, pid):
	if int(pid) == OS.get_process_id():
		return false
	if OS.has_method("is_process_running"):
		return not OS.call("is_process_running", int(pid))
	# 无进程查询能力时留出完整的一天，当前会话仍始终保留。
	return OS.get_unix_time() - File.new().get_modified_time(path) > 86400

func _removable(store, name, keep, manual):
	var path = store.folder + name
	if store.matches(name, "[0-9a-f]{64}\\.zip"):
		var sha = name.substr(0, 64)
		return not keep.has(sha) and (manual or OS.get_unix_time() - File.new().get_modified_time(path) > 86400) and _known_zip(store, path, sha)
	if store.matches(name, "session-[0-9]{1,10}-[0-9a-f]{64}\\.zip"):
		var parts = name.split("-")
		var sha = parts[2].substr(0,64)
		if not _stale(path, parts[1]) or not _known_zip(store, path, sha):
			return false
		return not keep.has(sha) or _known_zip(store, store.folder + sha + ".zip", sha)
	if store.matches(name, "[0-9a-f]{64}\\.zip\\.pending-[0-9]{1,10}(?:\\.before)?"):
		var sha = name.substr(0,64)
		var pid = name.split("-")[1].split(".")[0]
		if not _stale(path, pid) or not _known_zip(store, path, sha):
			return false
		# 发生中断时，已登记版本的最后一个有效来源须保留。
		return not keep.has(sha) or _known_zip(store, store.folder + sha + ".zip", sha)
	if store.matches(name, "manager-[0-9a-f]{64}\\.exe(?:\\.part-[0-9a-f]{24})?"):
		var file = File.new()
		if file.open(path, File.READ) != OK:
			return false
		var ok = file.get_len() >= 2 and file.get_len() <= store.MAX_ZIP and file.get_16() == 0x5a4d
		file.close()
		return ok and file.get_sha256(path) == name.substr(8,64) and _owned_exe(store, name.substr(8,64))
	return false

func _owned_exe(store, sha):
	var receipt = store.folder + "manager-" + sha + ".json"
	var record = store.load_json(receipt)
	return typeof(record) == TYPE_DICTIONARY and record.size() == 3 and record.get("schema") == "bpb.manager-cache.v1" and record.get("sha256") == sha and store.valid_version(record.get("version"))

func collect(store, items, edits, mounted, manual):
	if store.error != "" or not store.published.empty():
		return -1
	var keep = {}
	for source in [items, edits]:
		for item in source.values():
			if item.has("release"):
				keep[item.release.sha256] = true
	for key in mounted.values():
		keep[key.split(":")[-1]] = true
	for file in store.staged:
		keep[file.get_file().substr(0,64)] = true
	for suffix in ["", ".bak", ".part"]:
		if not _references(store, store.folder + "installed.json" + suffix, keep):
			return -1
	var dir = Directory.new()
	if dir.open(store.folder) != OK or dir.list_dir_begin(true, true) != OK:
		return -1
	var stale = []
	var name = dir.get_next()
	while name != "":
		if not dir.current_is_dir() and _removable(store, name, keep, manual):
			stale.append(name)
		name = dir.get_next()
	dir.list_dir_end()
	var count = 0
	for key in stale:
		if dir.remove(key) == OK:
			count += 1
			if key.begins_with("manager-") and key.ends_with(".exe"):
				var receipt = key.get_basename() + ".json"
				if dir.remove(receipt) != OK:
					push_warning("无法清理更新缓存记录 " + receipt)
		else:
			push_warning("无法清理缓存 " + key)
	return count

# 只有正式安装记录与运行中的入口相符才报告生效。上一份安装记录可能仍引用旧包。
func result_notice(manager):
	var store = manager.store
	if store.error != "" or manager.has_changes() or manager.needs_restart():
		return ""
	var path = store.folder + "installed.json"
	var file = File.new()
	if not file.file_exists(path) or not file.file_exists(path + ".bak"):
		return ""
	var receipt = store.folder + "update-receipt.txt"
	var current_hash = file.get_sha256(path)
	var previous_hash = file.get_sha256(path + ".bak")
	if current_hash.length() != 64 or previous_hash.length() != 64 or current_hash == previous_hash:
		return ""
	var key = (current_hash + previous_hash).sha256_text()
	if file.file_exists(receipt):
		if file.open(receipt, File.READ) != OK:
			return ""
		var last = file.get_as_text() if file.get_len() == 64 else ""
		file.close()
		if last == key or not store.matches(last, "[a-f0-9]{64}"):
			return ""
	var current = store.load_json(path)
	var previous = store.load_json(path + ".bak")
	for doc in [current, previous]:
		if typeof(doc) != TYPE_DICTIONARY or doc.get("schema") != "bpb.installed.v1" or typeof(doc.get("items")) != TYPE_DICTIONARY:
			return ""
	var activated = []
	var inactive = 0
	var skipped = 0
	var backup = false
	var upgrade = true
	for id in current.items:
		var item = current.items[id]
		var old = previous.items.get(id)
		if typeof(item) != TYPE_DICTIONARY or typeof(old) != TYPE_DICTIONARY:
			continue
		if not store.valid_release(id, item.get("github"), item.get("release")) or not store.valid_release(id, old.get("github"), old.get("release")):
			continue
		if old.github != item.github or old.release.version == item.release.version:
			continue
		var known = manager.items.get(id, {})
		if manager._key(known) != manager._key(item) or item.get("enabled") != known.get("enabled"):
			return ""
		if manager.failures.has(id) or not manager._valid_cache(id):
			skipped += 1
			continue
		if item.enabled:
			if not manager._running(id) or manager.active_versions.get(id) != item.release.version or manager.mounted.get(id) != manager._key(item):
				skipped += 1
				continue
			upgrade = upgrade and store._newer(item.release.version,old.release.version)
			activated.append(known.name if known.name.length() <= 8 else "插件")
		elif not manager._running(id):
			inactive += 1
		else:
			skipped += 1
			continue
		if store.checked(store.zip_path(old.release), old.release):
			backup = true
	if activated.empty() and inactive == 0:
		return ""
	if file.get_sha256(path) != current_hash or file.get_sha256(path + ".bak") != previous_hash:
		return ""
	if file.open(receipt, File.WRITE) == OK:
		file.store_string(key)
		file.close()
	return _summary(activated, inactive, skipped, backup, upgrade)

func _summary(activated, inactive, skipped, backup, upgrade):
	var parts = PoolStringArray()
	if not activated.empty():
		var label = activated[0] if activated.size() == 1 else "%d 个插件" % activated.size()
		var action = "旧版已卸载，新版已生效。" if upgrade else "原版本已卸载，所选版本已生效。"
		parts.append(label + " · " + action)
	if inactive > 0:
		parts.append("%d 个插件已更新，仍处于停用状态。" % inactive)
	if skipped > 0:
		parts.append("%d 个插件未确认生效，请检查加载状态。" % skipped)
	if backup:
		parts.append("上次安装包已保留作备份。")
	return parts.join("\n")
