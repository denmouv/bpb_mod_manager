extends Reference

# 记录所有可管理项的位置，含停用项和桌面预装的卸载标记。
# 旧版只按 items 的字典迭代次序加载。新记录让数组和字典具有相同顺序，
# 回退到旧客户端仍能识别原有安装与加载次序。
var draft = []
var blocked = {}
var deferred = false

func valid(doc):
	if typeof(doc) != TYPE_DICTIONARY or doc.get("schema") != "bpb.installed.v1" or typeof(doc.get("items")) != TYPE_DICTIONARY:
		return false
	if not doc.has("order"):
		return true
	if typeof(doc.order) != TYPE_ARRAY or doc.order.size() != doc.items.size():
		return false
	var seen = {}
	for id in doc.order:
		if typeof(id) != TYPE_STRING or not doc.items.has(id) or seen.has(id):
			return false
		seen[id] = true
	return true

func reorder(record, ids):
	var result = {}
	for id in ids:
		result[id] = record[id]
	return result

func original(m):
	var ids = m.items.keys()
	for id in m.edits:
		if not m.items.has(id):
			ids.append(id)
	return ids

func plan(m):
	var ids = original(m)
	if draft.empty():
		return ids
	var result = []
	for id in draft:
		if id in ids:
			result.append(id)
	for id in ids:
		if not id in result:
			result.append(id)
	return result

func enabled(m):
	var result = []
	for id in plan(m):
		var target = m._target(id)
		if (m._present(id) or m.edits.has(id)) and target.enabled and not target.get("removed", false):
			result.append(id)
	return result

func changed(m):
	return not draft.empty() and plan(m) != original(m)

func move(m, id, delta):
	if m.busy or m.store.error != "" or typeof(delta) != TYPE_INT or not delta in [-1,1]:
		return false
	var visible = enabled(m)
	var i = visible.find(id)
	if i < 0 or i + delta < 0 or i + delta >= visible.size():
		return false
	var other = visible[i + delta]
	draft = plan(m)
	var a = draft.find(id)
	var b = draft.find(other)
	draft[a] = other
	draft[b] = id
	if not changed(m):
		draft.clear()
	m._notify("加载顺序已暂存，保存并重启后生效" if changed(m) else "已恢复原加载顺序")
	return true

func start(m):
	var first = ""
	for id in m.items:
		if not m._present(id):
			continue
		var item = m.items[id]
		if not item.enabled:
			if item.has("release") and not m._valid_cache(id):
				m._failure(id, "缓存缺失或损坏")
		elif first != "":
			blocked[id] = first
		elif not m._load_mod(id) or not m._running(id):
			first = id
			if not m.failures.has(id):
				m._failure(id, "入口未能启动")
	if first != "":
		m._notify("")

# 热启用只能在保留的运行前缀之后追加。已有缺口时整批等待重启，
# 防止反复热启用越过失败项；不会为了重排强制释放已加载插件。
func must_restart(m):
	if deferred or changed(m):
		return true
	if m.edits.empty():
		return false
	if not blocked.empty():
		return true
	for id in m.failures:
		if m.items.has(id) and m.items[id].enabled:
			return true
	var want = enabled(m)
	var next = 0
	for id in m.active:
		if id in want:
			if not m._running(id) or next >= want.size() or want[next] != id:
				return true
			next += 1
	for id in want:
		if not m._running(id) and not m.edits.has(id):
			return true
	return false

func proposed(m):
	var result = {}
	for id in plan(m):
		var item = m._target(id)
		if not item.get("removed", false):
			result[id] = item.duplicate(true)
		elif m.embedded.has(id):
			result[id] = {"enabled":false,"removed":true,"fingerprint":m.embedded[id].fingerprint}
	return result

func rows(m):
	var result = []
	var ids = []
	var visible = enabled(m)
	var original_ids = original(m)
	var all = plan(m)
	var wait = must_restart(m)
	for id in m.embedded:
		if m.embedded[id].builtin:
			ids.append(id)
	ids.append_array(visible)
	for group in [all, m.catalog, m.pending, m.edits]:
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
		# 登记版本与本次启动结果分开。坏包仍可离线卸载和按原版本修复。
		var installed = builtin or dirty or m._present(id)
		var desired = builtin or id in visible
		var position = visible.find(id) if m.store.error == "" and not m.busy else -1
		var moved = desired and all.find(id) != original_ids.find(id)
		var skip = blocked.get(id, "") if desired else ""
		var restart = (wait and (dirty or desired or m._running(id)) and not builtin) or m._restart(id)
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
			description = "本机已安装的扩展。检查 Mod 更新后可查看版本和作者信息。"
		if problem != "":
			description = problem + "。可停用或卸载，目录中仍有该版本时可修复。"
		elif skip != "":
			description = "排在前面的 " + skip + " 加载失败，本次未尝试启动。可上移或停用故障插件后重启。"
		elif dirty or restart:
			var now = "当前运行 v" + actual if running else "当前未运行"
			var target = "启用 v" + version if desired else ("移除" if removing else "停用")
			description = now + ("，重启后" if restart else "，保存后") + target + "。"
		result.append({
			"id":id, "name":meta.get("name", local.get("name", fixed.get("name", id))),
			"author":meta.get("author", ""), "description":fixed.get("description", description) if builtin else description,
			"github":meta.get("github", local.get("github", "")),
			"version":version, "versions":versions, "installed":installed,
			"enabled":running, "active_version":actual, "builtin":builtin,
			"desired_enabled":desired, "dirty":dirty, "removing":removing,
			"load_error":problem, "blocked_by":skip, "order_dirty":moved,
			"can_move_up":position > 0, "can_move_down":position >= 0 and position + 1 < visible.size(),
			"configurable":m.get_mod_settings(id) != null, "pending_restart":restart,
			"update_available":installed and not versions.empty() and m.store._newer(versions[0], version)
		})
	return result
