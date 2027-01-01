extends "res://mods/bpb_market_manager/market_widgets.gd"

onready var game = get_node("/root/Game")

var backend

var page
var shade
var body
var notice = ""
var confirm = ""
var settings_draft = {}
var settings_owner
var asking
var close_after = false
var restart = false
var outside = false
var progress_text = ""
var progress_ratio = -1.0
var feedback
var track
const FILTER = "better_hide_id"
const FILTER_SET = "bpb_set_filter_enabled"
const ALL_SET = "bpb_set_hide_all"

const MOD_NOTICE = "Mod 由玩家自行发布，未经人工审核。请核对来源和权限，自行判断是否安全。"
const PERMISSIONS = {"network":"联网","upload":"上传数据","files":"读写文件","process":"启动程序","save":"存档"}

func _content_area(detail, area, height):
    # 提示固定在滚动区上方，查看历史版或滚到列表末尾时也能看到。
    var shift = 0
    if detail == null or (not detail.builtin and _repair_available(detail)):
        var warning = _label(body,MOD_NOTICE,478,146,940,38,20)
        warning.name = "PlayerReleaseNotice"
        warning.add_color_override("font_color",WARN_COLOR)
        shift = 30
    return _scroll(body,"Content",Vector2(462,163+shift),area-Vector2(0,shift),height)

func _source_hint(row,version):
    var meta = backend.catalog.get(row.id,{})
    var source = row.github+"  ·  v"+version
    var missing = source+"\n请到 GitHub 核对本版本的权限声明。"
    var declared = meta.get("permissions")
    if meta.get("version") != version or typeof(declared) != TYPE_ARRAY or declared.empty():
        return missing
    var names = PoolStringArray()
    for code in declared:
        if typeof(code)!=TYPE_STRING or not PERMISSIONS.has(code):
            return missing
        if not PERMISSIONS[code] in names:
            names.append(PERMISSIONS[code])
    return source+"\n作者声明的权限    "+names.join("、")

func _discovery(parent, row, x, y, wide):
    var width = 940 if wide else 446
    var font_size = 34 if wide else 26
    var title = _short_name(row.name, _font(font_size, false), width-120)
    _label(parent, title, x, y, width-110, 48, font_size)
    _label(parent, "仅收录", x+width-100, y, 100, 48, 21, true).add_color_override("font_color", DETAIL_COLOR)
    var meta = "v" + row.version + "   ·   来源 " + row.author
    _label(parent, meta, x, y+51, width, 31, 19).add_color_override("font_color", DETAIL_COLOR)
    var info = _label(parent, row.description, x, y+83, width, 66, 19)
    info.hint_tooltip = row.description
    info.mouse_filter = Control.MOUSE_FILTER_PASS
    _button(parent, "Discover_" + row.id, "查看 GitHub  ›", x-12, y+152, 180, "discover", row.id, 23).hint_tooltip = row.github

func _dirty():
    return backend.has_changes() or not settings_draft.empty()

func _highlight(button):
    var panel = Panel.new()
    panel.name = "SaveGlow"
    panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
    panel.show_behind_parent = true
    var style = StyleBoxFlat.new()
    style.bg_color = Color(0.97, 0.62, 0.15, 0.44)
    style.border_color = Color(0.67, 0.34, 0.05, 0.65)
    style.set_border_width_all(2)
    style.set_corner_radius_all(10)
    panel.add_stylebox_override("panel", style)
    button.add_child(panel)
    panel.set_anchors_and_margins_preset(Control.PRESET_WIDE)
    var pulse = Tween.new()
    panel.add_child(pulse)
    pulse.pause_mode = Node.PAUSE_MODE_PROCESS
    pulse.repeat = true
    pulse.interpolate_property(panel, "modulate:a", 0.52, 1.0, 2.0, Tween.TRANS_SINE, Tween.EASE_IN_OUT)
    pulse.interpolate_property(panel, "modulate:a", 1.0, 0.52, 2.0, Tween.TRANS_SINE, Tween.EASE_IN_OUT, 2.0)
    pulse.start()

func download_progress(text, ratio):
    # 更新页脚即可，避免每次进度变化重建列表、打断滚动或重置焦点。
    progress_text = text
    progress_ratio = ratio
    if not is_instance_valid(track) or not track.is_inside_tree():
        return
    feedback.text = _short_name(text, feedback.get_font("font"), feedback.rect_size.x - 10)
    feedback.hint_tooltip = text
    track.visible = ratio >= 0
    track.get_node("Fill").rect_size.x = track.rect_size.x * clamp(ratio, 0.0, 1.0)

func _footer():
    var dirty = _dirty()
    if not backend.busy and progress_text != "":
        notice = ""
    var status = notice if notice != "" else backend.status
    if status.begins_with("已检查更新") and not backend.store.discovery.empty():
        status = "可安装 %d    ·    仅收录 %d" % [backend.catalog.size(), backend.store.discovery.size()]
    if dirty:
        var save = _button(body, "SaveChanges", "保存更改", 1088, 658, 176, "save", "", 27)
        save.disabled = backend.busy
        if not save.disabled:
            _highlight(save)
        if notice == "" and not backend.busy and not ("失败" in status or "不符合" in status or "错误" in status):
            status = "有未保存的更改" + ("  ·  需重启" if backend.needs_restart() else "")
    var width = 640 if dirty else 780
    feedback = _label(body, _short_name(status, _font(20, false), width-10), 410, 658, width, 52, 20, true)
    feedback.hint_tooltip = status
    feedback.mouse_filter = Control.MOUSE_FILTER_PASS
    if backend.busy:
        track = ColorRect.new()
        track.name = "DownloadTrack"
        track.color = Color(0.33, 0.2, 0.06, 0.21)
        track.rect_position = Vector2(420, 711)
        track.rect_size = Vector2(width - 20, 6)
        track.mouse_filter = Control.MOUSE_FILTER_IGNORE
        body.add_child(track)
        var fill = ColorRect.new()
        fill.name = "Fill"
        fill.color = Color(0.21, 0.45, 0.32)
        fill.rect_size.y = 6
        fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
        track.add_child(fill)
        download_progress(progress_text if progress_text != "" else status, progress_ratio)
    else:
        progress_text = ""
        progress_ratio = -1.0

# Capability belongs to this implementation of the whole-pair save and rollback.
func supports_hiding_mode_transaction():
    return true


func _setting(value, method):
    var mod = backend.get_mod_settings(FILTER)
    if not is_instance_valid(mod):
        return
    notice = ""
    settings_owner = mod
    if mod.has_method("bpb_set_hiding_mode") and method in [FILTER_SET, ALL_SET]:
        var filter = settings_draft.get(FILTER_SET, mod.bpb_filter_enabled())
        var all_names = settings_draft.get(ALL_SET, mod.bpb_hide_all())
        if method == FILTER_SET:
            filter = value
            if value:
                all_names = false
        else:
            all_names = value
            if value:
                filter = false
        settings_draft.erase(FILTER_SET)
        settings_draft.erase(ALL_SET)
        if filter != mod.bpb_filter_enabled():
            settings_draft[FILTER_SET] = filter
        if all_names != mod.bpb_hide_all():
            settings_draft[ALL_SET] = all_names
    elif mod.call(method.replace("_set_", "_")) == value:
        settings_draft.erase(method)
    else:
        settings_draft[method] = value
    call("_changed")

func _commit(cold):
    var before = {}
    var mod = settings_owner
    var ok = true
    var paired = is_instance_valid(mod) and mod.is_inside_tree() and mod.has_method("bpb_set_hiding_mode") and not settings_draft.empty()
    var pair_applied = false
    var before_pair = []
    if paired:
        before_pair = [mod.bpb_filter_enabled(), mod.bpb_hide_all()]
        ok = mod.bpb_set_hiding_mode(settings_draft.get(FILTER_SET, before_pair[0]), settings_draft.get(ALL_SET, before_pair[1]))
        pair_applied = ok
    else:
        # Old Mod versions retain the original per-setting contract.
        for key in settings_draft:
            if not is_instance_valid(mod) or not mod.is_inside_tree():
                ok = false
                break
            before[key] = mod.call(key.replace("_set_", "_"))
            if not mod.call(key, settings_draft[key]):
                ok = false
                break
    var saved_mods = ok and backend.has_changes()
    if saved_mods:
        ok = backend.save_changes(cold)
        if not ok:
            notice = backend.status
    elif not ok:
        notice = "设置未保存，请检查文件权限或撤销该 Mod 的更改。"
    if not ok:
        if paired:
            # A failed pair setter owns its internal rollback. If another manager
            # save failed after the pair succeeded, restore the whole prior pair.
            if pair_applied and (not is_instance_valid(mod) or not mod.bpb_set_hiding_mode(before_pair[0], before_pair[1])):
                notice = "未能恢复设置，请重新检查。"
            elif not pair_applied and is_instance_valid(mod) and mod.has_method("bpb_settings_warning") and mod.bpb_settings_warning() != "":
                notice = mod.bpb_settings_warning()
        else:
            for key in before:
                if not is_instance_valid(mod) or not mod.call(key, before[key]):
                    notice = "未能恢复设置，请重新检查。"
        call("_changed")
        return
    settings_draft.clear()
    notice = backend.status if saved_mods else "已保存"
    if saved_mods and not cold and not close_after and notice == "已保存" and backend.has_method("update_notice"):
        var outcome = backend.update_notice()
        if outcome != "":
            notice = outcome
    if cold:
        OS.set_restart_on_exit(true, OS.get_cmdline_args())
        game.quit()
    elif close_after:
        _close()
    else:
        call("_changed")

func _ask():
    if is_instance_valid(asking):
        return
    var overlay = CanvasLayer.new()
    overlay.layer = 92
    add_child(overlay)
    var dark = ColorRect.new()
    dark.color = Color(0.08, 0.04, 0.02, 0.56)
    dark.mouse_filter = Control.MOUSE_FILTER_IGNORE
    overlay.add_child(dark)
    dark.set_anchors_and_margins_preset(Control.PRESET_WIDE)
    asking = Popup.new()
    asking.name = "SavePrompt"
    asking.popup_exclusive = true
    overlay.add_child(asking)
    asking.connect("popup_hide", self, "_dismiss", [overlay])
    var native = load("res://Interface/PopupMessage.tscn").instance()
    var paper = native.get_node("Label/Sheet").duplicate(0)
    asking.add_child(paper)
    paper.show_behind_parent = false
    paper.mouse_filter = Control.MOUSE_FILTER_IGNORE
    paper.set_anchors_and_margins_preset(Control.PRESET_WIDE)
    native.free()
    var title = "需要重启游戏" if restart else "要保存更改吗？"
    _label(asking, title, 68, 57, 644, 60, 34, true)
    _divider(asking, 105, 126, 570)
    var text = "关闭前可以保存本次修改，或恢复到上次保存的状态。"
    if restart:
        var ordering = false
        var names = PoolStringArray()
        for row in backend.get_rows():
            ordering = ordering or row.get("order_dirty",false)
            if row.pending_restart:
                names.append(row.name)
        var caption = _short_name(names.join("、"), _font(24, false), 438)
        text = caption + " 需要重新加载。\n保存后将重启游戏。插件重载完成后可查看更新结果。"
        if ordering:
            text = "保存后会重启游戏，按左侧顺序从上到下加载。\n遇到错误时，仅运行出错项之前已加载的 Mod。"
    _label(asking, text, 54, 139, 672, 106, 23, true)
    _highlight(_button(asking, "ConfirmChanges", "保存并重启" if restart else "保存更改", 127, 263, 240, "accept", "", 28))
    _button(asking, "DiscardChanges", "放弃变更", 425, 263, 220, "discard", "", 25)
    asking.popup_centered(Vector2(780, 380))

func _dismiss(overlay):
    asking = null
    overlay.queue_free()

func _decide(action):
    if backend.busy and (backend.job != null or _dirty()):
        notice = "正在处理，请稍后再保存或关闭。"
        call("_changed")
        return
    notice = ""
    if action in ["discard", "accept"]:
        if not is_instance_valid(asking):
            return
        asking.hide()
        if action == "discard":
            settings_draft.clear()
            backend.discard_changes()
            notice = "已放弃变更"
            if close_after:
                _close()
            else:
                call("_changed")
        elif not restart and backend.needs_restart():
            restart = true
            _ask()
        else:
            _commit(restart)
        return
    close_after = action != "save"
    if not _dirty():
        if close_after:
            _close()
        return
    restart = backend.needs_restart()
    if restart or action == "close":
        _ask()
    else:
        _commit(false)

func _input(event):
    if not is_instance_valid(page) or not page.visible:
        return
    var modal = get_viewport().get_modal_stack_top()
    if event.is_action_pressed("ui_cancel"):
        if is_instance_valid(asking):
            asking.hide()
        elif modal != page:
            var mod = backend.get_mod_settings(selected)
            if not is_instance_valid(mod) or not is_instance_valid(modal) or not mod.is_a_parent_of(modal):
                return
            modal.hide()
        else:
            _decide("close")
        get_tree().set_input_as_handled()
    elif modal == page and event is InputEventMouseButton and event.button_index == BUTTON_LEFT:
        var point = page.get_global_transform_with_canvas().affine_inverse().xform(event.position)
        var blank = not Rect2(95, 41, 1370, 710).has_point(point)
        if event.pressed:
            outside = blank
        if outside:
            get_tree().set_input_as_handled()
            if not event.pressed:
                outside = false
                if blank:
                    _decide("outside")

func _close():
    outside = false
    if is_instance_valid(asking):
        asking.hide()
    if is_instance_valid(page):
        page.hide()


func _explain_load(parent,row):
    var cause = "已列入加载顺序，当前尚未运行。"
    var help = "保存并重启游戏后，在这里查看加载结果。"
    var blocked = row.get("blocked_by","")
    if row.load_error!="":
        cause = "加载失败    "+row.load_error
        help = _repair_hint(row)
        if _repair_available(row):
            _button(parent,"DetailRepair_"+row.id,"修复此版",2,275,140,"repair",row.id).hint_tooltip = _source_hint(row,row.version)
        if row.installed:
            var text = "确认卸载" if confirm==row.id else "卸载"
            var x = 166 if _repair_available(row) else 2
            _quiet(parent,"DetailRemove_"+row.id,text,x,275,128,"remove",row.id).add_color_override("font_color",WARN_COLOR)
    elif blocked!="":
        var name = blocked
        for source in backend.get_rows():
            if source.id == blocked:
                name = source.name
                break
        var short = _short_name(name,_font(24,false),520)
        cause = "「"+short+"」加载失败，此项未加载。"
        help = "可调整顺序或停用出错的 Mod，再保存更改。"
    var top = 120 if blocked!="" or row.load_error!="" else 212
    var status = _label(parent,_short_name(cause,_font(24,false),918),18,top,926,54,24)
    status.name = "LoadReason"
    status.hint_tooltip = cause if blocked=="" else blocked+" · "+cause
    status.mouse_filter = Control.MOUSE_FILTER_PASS
    status.add_color_override("font_color",WARN_COLOR)
    _label(parent,help,18,top+68,926,56,21).add_color_override("font_color",DETAIL_COLOR)


func _repair_available(row):
    return row.installed and row.load_error!="" and not row.dirty and row.version!="" and row.version in row.versions


func _repair_hint(row):
    if _repair_available(row):
        return "可修复本机版本 v"+row.version+"，或调整顺序、停用、卸载后保存。"
    return "当前目录没有这个版本，可先停用或卸载。检查更新后可在市场选择可用版本。"


func _repair(id):
    for row in backend.get_rows():
        if row.id==id and _repair_available(row):
            backend.install_mod(id,row.version)
            return
    notice = "当前目录没有对应的本机版本，未开始修复。"
    call("_changed")
