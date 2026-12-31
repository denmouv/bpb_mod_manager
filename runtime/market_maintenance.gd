extends Node
# 管理器更新独立于 Mod 目录，不接收投稿仓库提供的可执行文件。
const VERSION = "1.2.1"
const FEED = "/api/manager-update"
const EXE = "/mods/files/BPB-Mods.exe"
const RELEASE = "https://github.com/denmouv/bpb_mod_manager/releases/tag/v"
var manager
var ui
var request
var release_info = {}
var launched = false

func setup(runtime):
	manager = runtime
	ui = manager.ui
	pause_mode = Node.PAUSE_MODE_PROCESS
	get_tree().connect("node_added", self, "_added")

func _added(node):
	if node.name == "MarketPage" and ui.is_a_parent_of(node):
		call_deferred("_attach", node)

func _attach(page):
	if not is_instance_valid(page) or page != ui.page or page.has_node("ManagerVersion"):
		return
	_control(page, "ManagerVersion", "管理器 " + VERSION + " · 检查更新", 590, 70, 313, "check")
	_control(page, "CleanCache", "清理缓存", 918, 70, 138, "clean")
	_control(page, "RemoveHelp", "卸载说明", 1076, 70, 143, "help")
	page.connect("about_to_show", self, "_report_update", [page], CONNECT_DEFERRED)
	_report_update(page)

func _report_update(page):
	if not is_instance_valid(page) or not page.visible or is_instance_valid(ui.asking):
		return
	var summary = manager.update_notice()
	if summary != "":
		_prompt("插件更新结果", summary + "\n不再使用的缓存会自动清理，也可点「清理缓存」。", false)

func _control(parent, key, text, x, y, width, action):
	var button = ui._quiet(parent, key, text, x, y, width, "", "", 22)
	button.disconnect("pressed", ui, "_act")
	button.connect("pressed", self, "_act", [action])

func _notice(text):
	ui.notice = ""
	manager._notify(text)

func _act(action):
	if action == "cancel":
		ui.asking.hide()
		return
	if manager.busy or is_instance_valid(request):
		_notice("正在处理其他操作，请稍后重试。")
		return
	if action == "help":
		_prompt("卸载与恢复", "移除插件：在右侧点卸载，再保存更改。\n如需清理共享 AI 运行环境，请先在 AI 辅助设置中操作。\n移除管理器：退出游戏，打开 BPB-Mods.exe，点恢复原版。\n本机专用组合请用原管理器恢复。个人数据和备份会保留。", false)
		return
	if ui._dirty():
		_notice("请先保存或放弃尚未提交的更改。")
		return
	if action == "clean":
		if launched:
			_notice("更新程序正在等待退出，完成后再清理。")
			return
		var count = manager.collect_cache()
		_notice("已清理 %d 个缓存文件，保留使用中和备份引用的文件。" % count if count >= 0 else "安装记录异常或正在写入，未清理。")
		return
	if launched:
		_notice("已启动更新程序，请退出游戏并等待更新结果。")
		return
	if action == "check":
		var base = OS.get_executable_path().get_base_dir()
		var dir = Directory.new()
		if not dir.dir_exists(base + "/.bpb-win-v1") and not dir.dir_exists(base + "/.bpb-private/local-v1"):
			_notice("请通过原桌面管理器维护此安装。")
			return
		release_info.clear()
		_fetch(FEED, 4096)
	elif action == "install" and is_instance_valid(ui.asking) and _valid(release_info):
		ui.asking.hide()
		_fetch(EXE, int(release_info.bytes))

func _prompt(title, text, upgrade):
	if not is_instance_valid(ui.page) or not ui.page.visible or is_instance_valid(ui.asking):
		return
	var overlay = CanvasLayer.new()
	overlay.layer = 92
	add_child(overlay)
	var dialog = Popup.new()
	dialog.name = "ManagerPrompt"
	dialog.popup_exclusive = true
	ui.asking = dialog
	overlay.add_child(dialog)
	dialog.connect("popup_hide", ui, "_dismiss", [overlay])
	var native = load("res://Interface/PopupMessage.tscn").instance()
	var paper = native.get_node("Label/Sheet").duplicate(0)
	dialog.add_child(paper)
	paper.show_behind_parent = false
	paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
	paper.set_anchors_and_margins_preset(Control.PRESET_WIDE)
	native.free()
	ui._label(dialog, title, 60, 50, 860, 62, 32, true)
	ui._divider(dialog, 128, 122, 724)
	ui._label(dialog, text, 56, 136, 868, 210, 22, true)
	if upgrade:
		_control(dialog, "ConfirmUpdate", "下载并在退出后更新", 175, 354, 296, "install")
	_control(dialog, "DismissUpdate", "稍后再说" if upgrade else "知道了", 566 if upgrade else 390, 354, 200, "cancel")
	dialog.popup_centered(Vector2(980, 472))

func _valid(doc):
	if typeof(doc) != TYPE_DICTIONARY or doc.size() != 7 or doc.get("schema") != "bpb.manager-update.v1":
		return false
	var store = manager.store
	var version = doc.get("version")
	if not store.valid_version(version) or doc.get("game") != "1.1.10":
		return false
	for part in version.split("."):
		if str(int(part)) != part:
			return false
	if doc.get("source") != RELEASE + version or doc.get("url") != EXE:
		return false
	var size = doc.get("bytes")
	return typeof(size) in [TYPE_REAL, TYPE_INT] and size >= 2 and size <= store.MAX_ZIP and size == int(size) and store.matches(doc.get("sha256"), "[0-9a-f]{64}")

func _fetch(path, limit):
	manager.busy = true
	manager.job = {"maintenance":true}
	request = load(manager.ROOT + "market_transfer.gd").new()
	add_child(request)
	request.connect("progress", ui, "download_progress")
	request.connect("finished", self, "_complete", [path])
	var caption = "检查管理器更新" if path == FEED else "下载管理器"
	_notice(caption + "…")
	request.start(manager.store.BASE + path, "User-Agent: BPB-Mods/" + VERSION, caption, limit, path == EXE)

func _complete(result, code, _headers, body, path):
	request.queue_free()
	request = null
	manager.busy = false
	manager.job = null
	if result != HTTPRequest.RESULT_SUCCESS or code != 200:
		_notice("管理器更新失败（%s / HTTP %s），保留当前版本，可重试。" % [result, code])
		return
	if path == FEED:
		var meta = JSON.parse(body.get_string_from_utf8()).result
		if not _valid(meta):
			_notice("管理器更新清单校验失败，保留当前版本。")
			return
		if not manager.store._newer(meta.version, VERSION):
			_notice("当前管理器 " + VERSION + " 无需更新。")
			return
		release_info = meta
		_notice("可更新管理器至 " + meta.version)
		_prompt("更新管理器至 " + meta.version + "？", "来源：背包乱斗补给站 · denmouv/bpb_mod_manager\n下载并运行 Windows 安装器（可能未签名），退出游戏后更新。\n保留其他 Mod 和启停选择。请在两小时内退出游戏。\nSHA-256  " + meta.sha256.substr(0,32) + "\n" + meta.sha256.substr(32), true)
		return
	var target = stage(body, release_info)
	if target == "":
		_notice("管理器文件校验或写入失败，未执行。")
		return
	var args = ["--manager-update", str(OS.get_process_id()), OS.get_executable_path(), release_info.sha256, release_info.version]
	launched = OS.execute(ProjectSettings.globalize_path(target), args, false) > 0
	_notice("已启动更新程序，请正常退出游戏，等待更新完成后再打开。" if launched else "无法启动更新，请使用桌面管理器。")

func stage(bytes, doc):
	if not _valid(doc) or not manager.store._newer(doc.version, VERSION):
		return ""
	if bytes.size() != int(doc.bytes) or bytes[0] != 77 or bytes[1] != 90:
		return ""
	var store = manager.store
	var target = store.folder + "manager-" + doc.sha256 + ".exe"
	var file = File.new()
	if file.file_exists(target):
		return target if store.checked(target, doc) and _remember(target, doc) else ""
	var temp = target + ".part-" + Crypto.new().generate_random_bytes(12).hex_encode()
	if file.open(temp, File.WRITE) != OK:
		return ""
	file.store_buffer(bytes)
	file.close()
	var dir = Directory.new()
	if not store.checked(temp, doc) or dir.rename(temp, target) != OK:
		dir.remove(temp)
		return ""
	return target if store.checked(target, doc) and _remember(target, doc) else ""

func _remember(path, doc):
	var record = path.get_basename() + ".json"
	var file = File.new()
	if not file.file_exists(record):
		if file.open(record, File.WRITE) != OK:
			return false
		file.store_string(JSON.print({"schema":"bpb.manager-cache.v1", "version":doc.version, "sha256":doc.sha256}))
		file.close()
	return manager.store.cleaner._owned_exe(manager.store, doc.sha256)
