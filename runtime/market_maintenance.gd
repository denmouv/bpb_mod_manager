extends Node
# 管理器更新独立于 Mod 目录，不接收投稿仓库提供的可执行文件。
const VERSION = "1.2.3"
const FEED = "/api/manager-update"
const EXE = "/mods/files/BPB-Mods.exe"
const RELEASE = "https://github.com/denmouv/bpb_mod_manager/releases/tag/v"
var manager
var ui
var request
var release_info = {}
var staged = ""
var helper = 0
var ticket = ""
var until = 0
var exit_requested = false
var canceled = {}

func _header():
	if not is_instance_valid(ui.page):return
	var control = ui.page.get_node_or_null("ManagerVersion")
	if is_instance_valid(control):
		control.text = "管理器更新 · 待应用" if staged!="" else "检查管理器更新 · "+VERSION
		control.hint_tooltip = "管理器 "+VERSION+"，已下载 "+release_info.version if staged!="" else "只检查管理器本身"

func _ready_offer():
	_header()
	_prompt("管理器 "+release_info.version+" 已下载", "重启后应用更新，保留已安装的 Mod 和启停选择。\n游戏将正常退出，更新完成后自动打开。\n如需先保存其他修改，请选「稍后再说」。", "restart")

func _verified():
	if not _valid(release_info) or not manager.store._newer(release_info.version,VERSION):
		return false
	var path = manager.store.folder+"manager-"+release_info.sha256
	if staged!=path+".exe" or not manager.store.checked(staged,release_info):
		return false
	if not manager.store.cleaner._owned_exe(manager.store,release_info.sha256):
		return false
	var receipt = manager.store.load_json(path+".json")
	return typeof(receipt)==TYPE_DICTIONARY and receipt.get("version")==release_info.version

func _start_update():
	if not _verified():
		staged = ""
		_header()
		_notice("更新文件已变化，未启动。请重新检查管理器更新。")
		return
	ticket = Crypto.new().generate_random_bytes(16).hex_encode()
	if ticket.length()!=32:
		_notice("无法创建更新会话，未退出游戏。")
		return
	var args = ["--manager-restart",str(OS.get_process_id()),OS.get_executable_path(),release_info.sha256,release_info.version,ticket]
	var pid = OS.execute(ProjectSettings.globalize_path(staged),args,false)
	if pid<=0:
		_notice("无法启动更新程序，请稍后重试。")
		return
	helper = pid
	until = OS.get_ticks_msec()+30000
	manager.busy = true
	manager.job = {"maintenance":true}
	_notice("正在核对安装记录…")
	_prompt("正在核对安装记录","核验完成后将自动重启游戏。","wait")

func _ready_file():
	return manager.store.folder+"restart-"+ticket+"-"+str(helper)+".ready"

func _finish(message):
	# 玩家可能在助手完成安装核验前取消。只撤回匹配的一次性凭据，绝不杀进程。
	if not exit_requested and helper>0 and OS.is_process_running(helper):
		canceled[_ready_file()]={"ticket":ticket,"until":OS.get_ticks_msec()+35000}
	helper = 0
	exit_requested = false
	manager.busy = false
	manager.job = null
	if is_instance_valid(ui.asking) and ui.asking.name=="ManagerWait":
		ui.asking.hide()
	_notice(message)

func _revoke():
	var file=File.new()
	for path in canceled.keys():
		var auth=canceled[path]
		if file.file_exists(path) and file.open(path,File.READ)==OK:
			var matches=file.get_len()==32 and file.get_as_text()==auth.ticket
			file.close()
			if matches and Directory.new().remove(path)==OK:
				canceled.erase(path)
		if OS.get_ticks_msec()>auth.until:
			canceled.erase(path)

func _process(_delta):
	if not canceled.empty():_revoke()
	if helper<=0:return
	if not OS.is_process_running(helper) or OS.get_ticks_msec()>until:
		_finish("更新尚未完成，请稍后检查管理器版本。")
		return
	if exit_requested:return
	# 更新助手在核验调用者和原包后发回一次性凭据。取消、关页或新修改都不交还。
	var path = _ready_file()
	var file = File.new()
	var shown = is_instance_valid(ui.asking) and ui.asking.visible and ui.asking.name=="ManagerWait"
	if not shown or not ui.page.visible or ui._dirty():
		_finish("本次更新已取消，未退出游戏。")
		return
	if not file.file_exists(path):return
	if file.open(path,File.READ)!=OK:return
	var correct = file.get_len()==32 and file.get_as_text()==ticket
	file.close()
	if not correct or not _verified() or Directory.new().rename(path,path.get_basename()+".apply")!=OK:
		_finish("未能确认更新文件，未退出游戏。")
		return
	exit_requested = true
	until = OS.get_ticks_msec()+130000
	ui.asking.hide()
	OS.set_restart_on_exit(false,PoolStringArray())
	ui.game.quit()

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
	_control(page, "ManagerVersion", "检查管理器更新 · " + VERSION, 590, 70, 313, "check")
	_header()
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
	var button = ui._quiet(parent, key, text, x, y, width, "", "", 22) if parent==ui.page else ui._button(parent, key, text, x, y, width, "", "", 24)
	button.disconnect("pressed", ui, "_act")
	button.connect("pressed", self, "_act", [action])
	return button

func _notice(text):
	ui.notice = ""
	manager._notify(text)

func _act(action):
	if action == "cancel":
		if is_instance_valid(ui.asking):ui.asking.hide()
		return
	if manager.busy or is_instance_valid(request) or helper>0:
		_notice("正在处理其他操作，请稍后重试。")
		return
	if action == "help":
		_prompt("卸载与恢复", "移除插件：在右侧点卸载，再保存更改。\n如需清理共享 AI 运行环境，请先在 AI 辅助设置中操作。\n移除管理器：退出游戏，打开 BPB-Mods.exe，点恢复原版。\n本机专用组合请用原管理器恢复。个人数据和备份会保留。", false)
		return
	if action in ["download","restart"]:
		var control = "ConfirmUpdate" if action=="download" else "RestartUpdate"
		if not is_instance_valid(ui.asking) or not ui.asking.visible or not ui.asking.has_node(control):
			return
		ui.asking.hide()
	if ui._dirty():
		_notice("请先保存或放弃尚未提交的更改。")
		return
	if action == "clean":
		var count = manager.collect_cache()
		if staged!="" and not File.new().file_exists(staged):
			staged=""
			_header()
		_notice("已清理 %d 个缓存文件，保留使用中和备份引用的文件。" % count if count >= 0 else "安装记录异常或正在写入，未清理。")
		return
	if action == "check":
		var base = OS.get_executable_path().get_base_dir()
		var dir = Directory.new()
		if not dir.dir_exists(base + "/.bpb-win-v1") and not dir.dir_exists(base + "/.bpb-private/local-v1"):
			_notice("请通过原桌面管理器维护此安装。")
			return
		if staged!="" and _verified():
			_ready_offer()
			return
		staged = ""
		release_info.clear()
		_header()
		_fetch(FEED,4096)
	elif action == "download" and _valid(release_info) and manager.store._newer(release_info.version,VERSION):
		_fetch(EXE,int(release_info.bytes))
	elif action == "restart":
		_start_update()

func _prompt(title, text, upgrade):
	if typeof(upgrade)==TYPE_BOOL:
		upgrade="download" if upgrade else ""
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
	var area = Vector2(980,472)
	ui._prompt_paper(overlay,dialog,area)
	ui._label(dialog, title, 60, 37, 860, 62, 32, true)
	ui._divider(dialog, 74, 111, 832)
	ui._label(dialog, text, 56, 120, 868, 216, 22, true)
	ui._divider(dialog, 74, 347, 832)
	if upgrade=="restart":
		dialog.name = "ManagerApply"
		var button = _control(dialog,"RestartUpdate","重启并应用",175,368,296,"restart")
		ui._highlight(button)
	elif upgrade=="wait":
		dialog.name = "ManagerWait"
		_control(dialog,"DismissUpdate","取消",390,368,200,"cancel")
	elif upgrade:
		_control(dialog,"ConfirmUpdate","下载更新",175,368,296,"download")
	if upgrade!="wait":
		_control(dialog, "DismissUpdate", "稍后再说" if upgrade else "知道了",566 if upgrade else 390,368,200,"cancel")
	dialog.popup_centered(area)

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
		_prompt("更新管理器至 " + meta.version + "？", "来源：背包乱斗补给站 · denmouv/bpb_mod_manager\n下载 Windows 安装器（可能未签名）。\n下载完成后，由你决定何时重启并应用更新。\nSHA-256  " + meta.sha256.substr(0,32) + "\n" + meta.sha256.substr(32), true)
		return
	var target = stage(body, release_info)
	if target == "":
		_notice("管理器文件校验或写入失败，未执行。")
		return
	staged = target
	_notice("管理器已下载，点击上方「管理器更新」可重启并应用。")
	_ready_offer()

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
