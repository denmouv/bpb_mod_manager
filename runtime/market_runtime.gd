extends Node

signal changed

const ROOT = "res://mods/bpb_market_manager/"
const Store = preload("res://mods/bpb_market_manager/market_store.gd")
var store = Store.new()
var busy = false
var status = ""
var catalog = {}
var embedded = {}
var items = {}
var edits = {}
var active = {}
var active_versions = {}
var failures = {}
var mounted = {}
var cold = {}
var pending = {}
var request = null
var job = null
var ui = null
var maintenance = null

func _ready():
	call_deferred("_start")

func _exit_tree():
	store.tidy({})

func _start():
	var source = store.load_json(ROOT + "embedded.json")
	if typeof(source) != TYPE_ARRAY:
		_notify("市场安装不完整，请用桌面管理器重新安装")
		return
	items = store.read_state()
	for item in source:
		embedded[item.id] = item
		if item.builtin:
			continue
		var old = items.get(item.id, {})
		if not old.has("release") and old.get("fingerprint") != item.fingerprint:
			items[item.id] = {"enabled":true, "fingerprint":item.fingerprint}
	if store.error == "":
		for id in items:
			if _present(id):
				if items[id].enabled:
					_load_mod(id)
				elif items[id].has("release") and not _valid_cache(id):
					_failure(id, "缓存缺失或损坏")
	else:
		status = store.error
	ui = load(ROOT + "market_ui.gd").new()
	ui.name = "MarketUI"
	add_child(ui)
	ui.setup(self)
	maintenance = load(ROOT + "market_maintenance.gd").new()
	add_child(maintenance)
	maintenance.setup(self)
	collect_cache(false)

func collect_cache(manual = true):
	return store.cleaner.collect(store, items, edits, mounted, manual)

func _notify(text):
	status = text
	if store.error != "":
		status = store.error
	else:
		for id in failures:
			if not edits.has(id):
				status = id + " " + failures[id] + "，请重新添加。" + text
				break
	emit_signal("changed")

func _failure(id, message):
	failures[id] = message
	if not busy:
		_notify("")
	return false

func _running(id):
	var node = active.get(id)
	return is_instance_valid(node) and node.is_inside_tree() and not node.is_queued_for_deletion()

func _valid_cache(id):
	var entry = items[id].release
	var path = store.zip_path(entry)
	return store.checked(path, entry) and store.isolated(path, id, entry)

func _present(id):
	if not items.has(id):
		return false
	var item = items[id]
	return item.has("release") or (embedded.has(id) and item.get("fingerprint") == embedded[id].fingerprint and not item.get("removed", false))

func _version(id):
	if items.has(id) and items[id].has("release"):
		return items[id].release.version
	return embedded.get(id, {}).get("version", "")

func get_rows():
	return store.rows(self)

func get_mod_settings(id):
	if pending.has(id) or edits.has(id) or not _running(id):
		return null
	return active[id] if active[id].has_method("bpb_configure") else null

func configure_mod(id):
	var node = get_mod_settings(id)
	if node != null:
		node.bpb_configure()
	else:
		_notify("该版本没有可用设置")

func open_github(id):
	var url = catalog.get(id, {}).get("github", items.get(id, {}).get("github", ""))
	if store.valid_github(url):
		if OS.shell_open(url) != OK:
			_notify("无法打开 GitHub")

func _load_mod(id):
	var item = items[id]
	var path = ""
	if item.has("release"):
		var entry = item.release
		if not _valid_cache(id):
			return _failure(id, "缓存缺失或损坏")
		if not mounted.has(id):
			var archive = store.mount_path(entry)
			if archive == "" or not ProjectSettings.load_resource_pack(archive, true):
				return _failure(id, "无法挂载")
		path = entry.entrypoint
	else:
		path = embedded[id].entrypoint
	mounted[id] = _key(item)
	var script = ResourceLoader.load(path, "Script", true)
	if script == null or not script.can_instance():
		return _failure(id, "无法加载脚本")
	var node = script.new()
	if not node is Node:
		return _failure(id, "入口必须继承 Node")
	if not item.get("release", {}).get("hot_reload", true) or not node.has_method("bpb_can_unload") or not node.has_method("bpb_unload"):
		cold[id] = true
		if busy:
			node.free()
			return _failure(id, "当前版本需重启")
	node.name = "Mod_" + id
	active[id] = node
	get_parent().add_child(node)
	if not _running(id):
		return _failure(id, "入口节点未启动")
	active_versions[id] = _version(id)
	failures.erase(id)
	return true

func _deactivate(id):
	if not _running(id):
		return
	var node = active[id]
	if node.has_method("bpb_unload"):
		node.bpb_unload()
	active.erase(id)
	active_versions.erase(id)
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.queue_free()


func _target(id):
	return edits.get(id, items.get(id, {}))

func _key(item):
	if item.has("release"):
		return item.release.version + ":" + item.release.sha256
	return item.get("fingerprint", "")

func has_changes():
	return not edits.empty()

func _can_unload(id):
	if not _running(id):
		return true
	if cold.has(id):
		return false
	var node = active[id]
	return node.has_method("bpb_unload") and node.has_method("bpb_can_unload") and node.bpb_can_unload()

func _restart(id):
	if not edits.has(id):
		return pending.has(id)
	var item = edits[id]
	if not item.enabled:
		return not _can_unload(id)
	if mounted.has(id) and mounted[id] != _key(item):
		return true
	if _running(id):
		return false
	if cold.has(id):
		return true
	if item.has("release"):
		return not item.release.hot_reload
	return not store.hot_embedded(embedded[id].entrypoint)

func needs_restart():
	for group in [edits, pending]:
		for id in group:
			if _restart(id):
				return true
	return false

func discard_changes():
	if busy:
		return false
	edits.clear()
	store.tidy(edits)
	_notify("已放弃修改")
	return true

func undo_change(id):
	if busy or not edits.has(id):
		return false
	edits.erase(id)
	store.tidy(edits)
	_notify("已撤销该项修改")
	return true

func _stage(id, item):
	if busy or not store.valid_id(id) or store.error != "":
		return false
	var old = items.get(id)
	var replacing = item.get("removed", false) or failures.has(id) or old == null
	if not replacing and not old.get("removed", false) and _key(old) == _key(item) and old.enabled == item.enabled:
		edits.erase(id)
	else:
		edits[id] = item
	store.tidy(edits)
	_notify("修改已暂存，请保存或放弃" if has_changes() else "已撤销修改")
	return true

func set_enabled(id, enabled):
	var target = _target(id)
	if busy or target.empty() or target.get("removed", false) or typeof(enabled) != TYPE_BOOL:
		return false
	if failures.has(id) and not edits.has(id):
		return false
	var item = target.duplicate(true)
	item.enabled = enabled
	return _stage(id, item)

func uninstall_mod(id):
	if busy:
		return false
	if not _present(id):
		return undo_change(id)
	var item = items[id].duplicate(true)
	item.enabled = false
	item.removed = true
	return _stage(id, item)

func _proposed():
	var next = items.duplicate(true)
	for id in edits:
		if not edits[id].get("removed", false):
			next[id] = edits[id]
		elif embedded.has(id):
			next[id] = {"enabled":false, "removed":true, "fingerprint":embedded[id].fingerprint}
		else:
			next.erase(id)
	return next


func save_changes(allow_restart = false):
	if busy or not has_changes() or typeof(allow_restart) != TYPE_BOOL:
		return false
	if not allow_restart and needs_restart():
		_notify("部分修改需要重启，尚未保存")
		return false
	busy = true
	var error = _commit(allow_restart)
	var ok = error == ""
	if not store.finish_cache(ok):
		error = "缓存恢复或清理失败，请检查本地文件"
	if ok:
		edits.clear()
		store.tidy(edits)
	busy = false
	var done = "已保存，请重启游戏" if needs_restart() else "已保存"
	_notify(done if error == "" else error)
	return ok

func _commit(defer):
	if not store.prepare_cache(edits):
		return "安装包校验或写入失败，未保存"
	var previous = items
	var old_errors = failures.duplicate()
	items = _proposed()
	var started = []
	var error = ""
	# 保留在用节点，先完成所有新入口的加载。失败时逆序释放本批新节点。
	if not defer:
		for id in edits:
			if edits[id].enabled and not _running(id):
				if not _load_mod(id):
					error = id + " " + failures.get(id, "加载失败")
					break
				started.push_front(id)
		for id in edits:
			if not edits[id].enabled and not _can_unload(id):
				error = id + " 当前无法停用，请确认重启"
	if error == "" and not store.save_state(items):
		error = "安装记录保存失败"
	if error != "":
		for id in started:
			_deactivate(id)
		items = previous
		failures = old_errors
		return error + "，已保留修改"
	for id in edits:
		if not defer and not edits[id].enabled:
			_deactivate(id)
		failures.erase(id)
		pending.erase(id)
		if defer and (_running(id) != edits[id].enabled or (_running(id) and mounted[id] != _key(edits[id]))):
			pending[id] = true
	return ""

func refresh():
	if not busy:
		_request("/api/market", 1048576, null)

func install_mod(id, version):
	if busy or not catalog.has(id):
		return
	var row = catalog[id]
	for entry in row.versions:
		if entry.version == version and store.valid_release(id, row.github, entry):
			var selection = {"name":row.name,"github":row.github,"enabled":true,"release":entry}
			if _present(id) and not failures.has(id) and version == _version(id):
				return undo_change(id)
			if store.cached(id, entry):
				_activate_download(id, selection)
			else:
				_request(entry.url, int(entry.bytes), {"id":id, "selection":selection})
			return
	_notify("该版本不在审核目录中")

func _activate_download(id, selection):
	if not store.cached(id, selection.release):
		_notify("运行包路径或入口不符合要求")
		return
	selection.enabled = _target(id).get("enabled", true) if _present(id) else true
	_stage(id, selection)

func _request(path, limit, task):
	busy = true
	job = task
	request = HTTPRequest.new()
	add_child(request)
	request.pause_mode = Node.PAUSE_MODE_PROCESS
	request.max_redirects = 0
	request.body_size_limit = limit
	request.timeout = 25
	request.connect("request_completed", self, "_completed")
	_notify("检查更新中…" if job == null else "正在下载并校验…")
	var headers = PoolStringArray(["User-Agent: BPB-Mods/1.1.0", "Accept-Encoding: identity"])
	var err = request.request(Store.BASE + path, headers, true)
	if err != OK:
		_completed(-1, 0, [], PoolByteArray())

func _completed(result, code, _headers, body):
	var task = job
	request.queue_free()
	request = null
	job = null
	busy = false
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_notify("请求失败（%s / HTTP %s），保留当前版本" % [result, code])
		return
	if task == null:
		var rows = store.parse_catalog(JSON.parse(body.get_string_from_utf8()).result)
		if rows == null:
			_notify("目录格式错误，已保留本机数据")
			return
		catalog = rows
		_notify("已检查更新 · %d 个项目" % catalog.size())
	else:
		if not store.stage_zip(task.id, task.selection.release, body):
			_notify("下载包校验失败，未改变安装")
			return
		_activate_download(task.id, task.selection)
