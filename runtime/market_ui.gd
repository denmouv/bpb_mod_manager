extends "res://mods/bpb_market_manager/market_dialog.gd"
# 市场只负责显示和收集选择。所有目录、版本、加载操作交给运行时。
const SUBMIT = "https://bpb.iotun.com/mods/submit"
const PAGE = Vector2(1560, 792)
const PANE = Vector2(1004, 466)

var nav
var right

var versions = {}
var confirm = ""
var queued = false
var initialized = false

var more = ""


func _tab(menu, id, title, y):
    var key = "MarketTab" if id == "" else "Mod_" + id
    var caption = _short_name(title, _font(24, true), 196)
    var btn = _button(menu, key, caption, 13, y, 233, "tab", id, 28 if id == "" else 24)
    btn.align = Button.ALIGN_LEFT
    btn.hint_tooltip = title
    if selected == id:
        _label(menu, "›", 255, y-2, 24, 51, 35, true)

func setup(runtime):
    backend = runtime
    pause_mode = Node.PAUSE_MODE_PROCESS
    game.connect("menu_opened", self, "_entry")
    game.connect("menu_close", self, "_close")
    backend.connect("changed", self, "_changed")
    _entry()

func _entry():
    var options = game.options
    if not is_instance_valid(options) or not options.is_inside_tree():
        return
    sheet = options.get_node("Sheet")
    if sheet.has_node("ModManager"):
        return
    credits = sheet.get_node("CreditsButton")
    var point = credits.rect_position + Vector2(credits.rect_size.x + 50, 0)
    _button(sheet, "ModManager", "Mod 管理器", point.x, point.y, 195, "open")

func _create():
    var layer = CanvasLayer.new()
    layer.layer = 85
    add_child(layer)
    shade = ColorRect.new()
    var dim = game.options.get_node("ColorRect").color
    dim.a = max(dim.a, 0.66)
    shade.color = dim
    shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
    layer.add_child(shade)
    shade.set_anchors_and_margins_preset(Control.PRESET_WIDE)
    page = Popup.new()
    page.name = "MarketPage"
    page.popup_exclusive = true
    page.connect("popup_hide", shade, "hide")
    layer.add_child(page)
    var native = load("res://Interface/PatchNotes.tscn").instance()
    ink = native.get_node("Label4").get_color("font_color")
    var paper = native.get_node("Sheet").duplicate(0)
    paper.position = PAGE / 2
    var texture_size = paper.texture.get_size()
    paper.scale = Vector2(PAGE.y / texture_size.x, PAGE.x / texture_size.y)
    page.add_child(paper)
    native.free()
    _label(page, "Mod 管理器", 142, 58, 545, 77, 40)
    _divider(page, 122, 138, 1310)
    _divider(page, 425, 161, 465, true)
    _divider(page, 122, 642, 1310)
    _quiet(page, "CreateMod", "制作与投稿  ›", 120, 658, 192, "create")
    _quiet(page, "Community", "关于", 314, 658, 84, "community", "", 21).hint_tooltip = "背包乱斗补给站 · bpb.iotun.com"
    _button(page, "CloseMarket", "关闭", 1280, 658, 152, "close", "", 27)

func _open():
    if not is_instance_valid(page):
        _create()
    selected = ""
    notice = ""
    confirm = ""
    versions.clear()
    more = ""
    shade.show()
    page.popup_centered(PAGE)
    _draw(true)
    if not initialized and not backend.busy:
        initialized = true
        backend.refresh()

func _changed():
    if not queued:
        queued = true
        call_deferred("_draw")

func _draw(reset_scroll = false):
    queued = false
    if not is_instance_valid(page) or not page.visible:
        return
    var prev_left = 0
    var prev_right = 0
    if is_instance_valid(body):
        prev_left = nav.scroll_vertical
        if not reset_scroll:
            prev_right = right.scroll_vertical
        page.remove_child(body)
        body.queue_free()
    body = Control.new()
    body.mouse_filter = Control.MOUSE_FILTER_IGNORE
    page.add_child(body)
    var active = []
    var public_rows = []
    var detail = null
    for row in backend.get_rows():
        row.symbol = backend.catalog.get(row.id, {}).get("icon", "")
        if row.enabled:
            active.append(row)
            if row.id == selected:
                detail = row
        if not row.builtin:
            public_rows.append(row)
    if detail == null:
        selected = ""
    nav = _scroll(body, "Navigation", Vector2(124, 162), Vector2(309, 466), 136 + 65 * active.size())
    var menu = nav.get_node("Items")
    _tab(menu, "", "Mod 市场", 0)
    _divider(menu, 5, 63, 250)
    _label(menu, "已启用  ·  " + str(active.size()), 12, 74, 240, 40, 20)
    for i in active.size():
        _tab(menu, active[i].id, active[i].name, 127 + 65*i)
    for entry in backend.store.discovery:
        var listing = entry.duplicate()
        listing.installable = false
        public_rows.append(listing)
    var height = 452 if detail != null else 228 * int((public_rows.size()+1)/2) + (94 if more != "" else 0)
    right = _scroll(body, "Content", Vector2(462, 163), PANE, height)
    var content = right.get_node("Items")
    if detail != null:
        _details(content, detail)
    else:
        _market(content, public_rows)
    _footer()
    _quiet(body, "CheckUpdates", "正在处理…" if backend.busy else "检查更新", 1248, 70, 176, "refresh", "", 24).disabled = backend.busy
    nav.set_deferred("scroll_vertical", prev_left)
    right.set_deferred("scroll_vertical", prev_right)

func _market(parent, rows):
    if rows.empty():
        _label(parent, "正在获取市场目录…" if backend.busy else "暂无可用项目，请检查更新。", 0, 96, 965, 86, 26, true)
    var y = 0
    var expanded = false
    for i in rows.size():
        if i > 0 and i % 2 == 0:
            y += 322 if expanded else 228
            _divider(parent, 16, y-12, 940)
            expanded = false
        var x = 16 + 493 * (i % 2)
        expanded = expanded or (rows[i].id == more and not rows[i].get("dirty", false))
        if not rows[i].get("installable", true):
            _discovery(parent, rows[i], x, y, rows.size() == 1)
        else:
            _item(parent, rows[i], x, y, rows.size() == 1)
    if rows.size() == 2 and not backend.store.discovery.empty():
        var base = 322 if expanded else 233
        _divider(parent, 16, base, 940)
        _label(parent, "「仅收录」项目可前往 GitHub 查看源码，管理器不会安装或运行它。", 16, base+18, 944, 62, 20).add_color_override("font_color", DETAIL_COLOR)

func _item(parent, row, x, y, wide):
    var id = row.id
    var width = 940 if wide else 446
    var state = "已启用" if row.enabled else ("已停用" if row.installed else "未安装")
    if row.update_available:
        state = "可更新"
    if row.dirty:
        state = "待卸载" if row.removing else ("待启用" if row.desired_enabled else "待停用")
        if row.desired_enabled and row.enabled:
            state = "待切换"
    if row.load_error != "":
        state = "加载失败"
    var inset = _author_icon(parent, row, x, y+10)
    var start = x + inset
    var title_size = 34 if wide else 26
    var room = width - inset - 118
    _label(parent, _short_name(row.name, _font(title_size, false), room), start, y, room, 48, title_size)
    var mark = _label(parent, state, x+width-100, y, 100, 48, 21, true)
    mark.add_color_override("font_color", READY_COLOR if state == "已启用" else WARN_COLOR)
    var current = row.active_version if row.enabled else row.version
    if row.dirty and row.desired_enabled:
        current = row.version
    if not row.installed and not row.versions.empty():
        current = versions.get(id, row.versions[0])
    var meta = PoolStringArray()
    if current != "":
        meta.append("v" + current)
    if row.author != "":
        meta.append(row.author)
    _label(parent, _short_name(meta.join("   ·   "), _font(19, false), width-5), x, y+46, width, 34, 19).add_color_override("font_color", DETAIL_COLOR)
    var left = x
    var baseline = y + (164 if wide else 152)
    _label(parent, row.description, left, y+76, x+width-left, 68, 22 if wide else 20)
    var choice = versions.get(id, "")
    var chosen = choice if choice in row.versions else ("" if row.versions.empty() else row.versions[0])
    versions[id] = chosen
    if row.dirty:
        _button(parent, "Toggle_" + id, "撤销" + state.substr(1), left-15, baseline, 140, "undo", id)
        _label(parent, "需重启" if row.pending_restart else "保存后生效", left+142, baseline, 162, 50, 20).add_color_override("font_color", DETAIL_COLOR)
        return
    if row.installed:
        var action = "停用" if row.desired_enabled else "启用"
        if row.enabled and row.configurable:
            _button(parent, "Settings_" + id, "设置", left-15, baseline, 96, "tab", id, 26)
            _quiet(parent, "Toggle_" + id, action, left+93, baseline, 136, "toggle", id)
        else:
            _button(parent, "Toggle_" + id, action, left-12, baseline, 133, "toggle", id)
    elif chosen != "":
        _button(parent, "Add_" + id, "修复此版" if row.load_error != "" else "下载安装", left-12, baseline, 136, "install", id)
    _quiet(parent, "More_" + id, "收起  ‹" if more == id else "版本与管理  ›", x+width-144, baseline, 144, "more", id)
    if more == id:
        _actions(parent, row, chosen, x, baseline+56, width)
    elif wide:
        _divider(parent, x, baseline+78, width)
        var hint = "在左侧选择已启用的 Mod，打开它的设置。"
        if row.update_available:
            hint = "发现新版本。打开「版本与管理」即可更新。"
        elif not row.installed:
            hint = "安装包中的脚本随游戏运行。请只安装你信任的 Mod。"
        _label(parent, hint, x, baseline+99, width, 56, 21).add_color_override("font_color", DETAIL_COLOR)

func _actions(parent, row, chosen, x, y, width):
    var id = row.id
    var wide = width > 500
    _divider(parent, x, y, width)
    if wide:
        _label(parent, "选择版本", x, y+16, 146, 51, 23)
    var start = x+147 if wide else x
    if chosen != "":
        var label = "v" + chosen + ("  ›" if row.versions.size() > 1 else "")
        var ver = _button(parent, "Version_" + id, label, start, y+12, 126, "version", id, 21)
        ver.hint_tooltip = "点击切换候选版本，再确认安装或应用"
        if row.installed and chosen != row.version:
            _button(parent, "Apply_" + id, "应用此版本", start+126, y+12, 120, "install", id, 21)
    if row.github != "":
        _quiet(parent, "GitHub_" + id, "GitHub", x+width-194, y+12, 89, "github", id, 20)
    if row.installed:
        var text = "确认卸载" if confirm == id else "卸载"
        _quiet(parent, "Remove_" + id, text, x+width-101, y+12, 101, "remove", id, 20).add_color_override("font_color", WARN_COLOR)

func _details(parent, row):
    var offset = _author_icon(parent, row, 18, 14)
    _label(parent, _short_name(row.name, _font(34, false), 752), 18+offset, 0, 760, 52, 34)
    _label(parent, "v" + row.active_version, 18, 52, 760, 32, 20).add_color_override("font_color", DETAIL_COLOR)
    _divider(parent, 18, 98, 925)
    _label(parent, row.description, 18, 108, 926, 82, 22)
    if not row.builtin:
        _quiet(parent, "DetailToggle_" + row.id, "撤销变更" if row.dirty else "停用", 804, 4, 134, "undo" if row.dirty else "toggle", row.id)
    if row.get("dirty", false):
        _label(parent, "有未保存的更改。撤销后可以继续配置。", 18, 215, 920, 75)
    elif row.builtin:
        _label(parent, "本机组件", 18, 215, 975, 75)
    elif row.configurable:
        var mod = backend.get_mod_settings(row.id)
        var caption = "打开设置"
        if row.id == "better_hide_id" and is_instance_valid(mod) and mod.has_method("bpb_filter_enabled"):
            _check(parent, "FilterEnabled", "根据词库隐藏ID", settings_draft.get("bpb_set_filter_enabled", mod.bpb_filter_enabled()), 18, 194, "bpb_set_filter_enabled")
            _check(parent, "HideAll", "始终隐藏全部", settings_draft.get("bpb_set_hide_all", mod.bpb_hide_all()), 18, 279, "bpb_set_hide_all")
            _label(parent, "原版全局设置，开启后忽略词库。", 28, 339, 915, 44, 20).add_color_override("font_color", DETAIL_COLOR)
            caption = "编辑词库"
        _button(parent, "Configure_" + row.id, caption, 721, 198, 180, "configure", row.id)
    else:
        _label(parent, "此版本没有独立配置页。", 18, 215, 975, 75)

func _act(action, id):
    if action in ["close", "save", "accept", "discard"]:
        _decide(action)
        return
    if backend.busy and not action in ["tab", "github", "open", "create", "community", "discover"]:
        return
    notice = ""
    if action != "remove" and confirm != "":
        confirm = ""
        _changed()
    match action:
        "open":
            _open()
        "undo":
            backend.undo_change(id)
        "discover":
            for entry in backend.store.discovery:
                if id == entry.id and backend.store.valid_github(entry.github) and OS.shell_open(entry.github) != OK:
                    notice = "无法打开 GitHub"
                    _changed()
        "more":
            more = "" if more == id else id
            _changed()
        "tab":
            more = ""
            selected = id
            call_deferred("_draw", true)
        "refresh":
            versions.clear()
            backend.refresh()
        "github":
            backend.open_github(id)
        "community":
            if OS.shell_open("https://bpb.iotun.com/") != OK:
                notice = "请访问 bpb.iotun.com"
                _changed()
        "create":
            if OS.shell_open(SUBMIT) != OK:
                notice = "无法打开浏览器，请访问 bpb.iotun.com/mods/submit"
                _changed()
        "install":
            backend.install_mod(id, versions[id])
        "configure":
            backend.configure_mod(id)
        "remove":
            if confirm == id:
                confirm = ""
                backend.uninstall_mod(id)
            else:
                confirm = id
                notice = "再次点击确认卸载。"
                _changed()
        "version", "toggle":
            for row in backend.get_rows():
                if row.id != id:
                    continue
                if action == "toggle":
                    backend.set_enabled(id, not row.desired_enabled)
                elif not row.versions.empty():
                    var index = row.versions.find(versions[id])
                    versions[id] = row.versions[(index + 1) % row.versions.size()]
                    _changed()
                return
