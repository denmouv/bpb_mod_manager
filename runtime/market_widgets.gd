extends Node
# 市场纸页公用的游戏原生字体、材质、图标、控件和滚动布局。

onready var util = get_node("/root/Util")

var credits

var sheet

var ink

var fonts = {}

var selected = ""

var images = {}
const DETAIL_COLOR = Color("#644124")
const READY_COLOR = Color("#29542e")
const WARN_COLOR = Color("#873217")
func _author_icon(parent, row, x, y):
    # 作者主动在独立资源目录提供小图时才显示。只读已挂载资源，不请求网络。
    if row.builtin:
        return 0
    var key = row.id + "@" + row.active_version
    if row.enabled and not images.has(key):
        images[key] = _read_icon("res://mods/" + row.id + "/icon.png")
    var texture = images.get(key) if row.enabled else null
    if texture == null and row.get("symbol") == "eye":
        texture = load("res://Interface/Combat/Eye_closed.png")
    if texture == null:
        return 0
    var icon = TextureRect.new()
    icon.name = "NameIcon_" + row.id
    icon.texture = texture
    icon.expand = true
    icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
    icon.rect_position = Vector2(x, y)
    icon.rect_size = Vector2(28, 28)
    icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
    parent.add_child(icon)
    return 38

func _read_icon(path):
    var file = File.new()
    if not file.file_exists(path):
        return null
    if file.open(path, File.READ) != OK:
        push_warning("无法读取 Mod 图标：" + path)
        return null
    var data = file.get_buffer(min(file.get_len(), 262145))
    file.close()
    var image = Image.new()
    if data.size() >= 33 and data.size() <= 262144:
        if data.subarray(0, 7).hex_encode() == "89504e470d0a1a0a" and data.subarray(12, 15).get_string_from_ascii() == "IHDR":
            if _valid_side(data, 16) and _valid_side(data, 20) and image.load_png_from_buffer(data) == OK:
                var texture = ImageTexture.new()
                texture.create_from_image(image, Texture.FLAG_FILTER)
                return texture
    push_warning("Mod 图标格式或尺寸不合规：" + path)
    return null

func _valid_side(data, start):
    var side = data[start + 2] * 256 + data[start + 3]
    return data[start] == 0 and data[start + 1] == 0 and side >= 1 and side <= 256

func _quiet(parent, key, text, x, y, width, action, id = "", size = 22):
    var button = _button(parent, key, text, x, y, width, action, id, size)
    button.add_font_override("font", _font(size, false))
    for state in ["font_color", "font_color_pressed"]:
        button.add_color_override(state, ink)
    for state in ["font_color_hover", "font_color_focus"]:
        button.add_color_override(state, WARN_COLOR)
    return button

func _font(size, outline):
    var key = str(size) + str(outline)
    if not fonts.has(key):
        var font = credits.get_font("font").duplicate()
        font.font_data = util.chineseFont1
        font.size = size
        font.outline_size = 3 if outline else 0
        font.extra_spacing_top = 0
        font.extra_spacing_bottom = 0
        fonts[key] = font
    return fonts[key]


func _button(parent, key, text, x, y, width, action, id = "", size = 24):
    var button = Button.new()
    button.name = key
    button.flat = true
    button.clip_text = true
    button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    button.text = text
    button.add_font_override("font", _font(size, true))
    for state in ["normal", "hover", "pressed", "focus", "disabled"]:
        button.add_stylebox_override(state, credits.get_stylebox("focus"))
    for state in ["font_color", "font_color_hover", "font_color_focus", "font_color_pressed", "font_color_disabled"]:
        button.add_color_override(state, credits.get_color(state))
    if action == "tab" and selected == id:
        button.add_color_override("font_color", credits.get_color("font_color_hover"))
    button.rect_position = Vector2(x, y)
    button.rect_size = Vector2(width, 51)
    button.connect("pressed", self, "_act", [action, id])
    parent.add_child(button)
    return button


func _label(parent, text, x, y, width, height, size = 24, center = false):
    var label = Label.new()
    label.add_font_override("font", _font(size, false))
    label.add_color_override("font_color", ink)
    label.autowrap = not center and height > size * 2
    label.clip_text = true
    label.align = Label.ALIGN_CENTER if center else Label.ALIGN_LEFT
    label.valign = Label.VALIGN_CENTER
    parent.add_child(label)
    label.rect_position = Vector2(x, y)
    label.rect_size = Vector2(width, height)
    label.text = text
    return label


func _divider(parent, x, y, length, vertical = false):
    var line = TextureRect.new()
    line.texture = sheet.get_node("Divider1").texture
    line.expand = true
    line.rect_position = Vector2(x, y)
    line.rect_size = Vector2(length, 3)
    if vertical:
        line.rect_rotation = 90
    line.mouse_filter = Control.MOUSE_FILTER_IGNORE
    parent.add_child(line)

func _scroll(parent, key, point, size, height):
    var scroll = ScrollContainer.new()
    scroll.name = key
    scroll.rect_position = point
    scroll.rect_size = size
    scroll.scroll_horizontal_enabled = false
    scroll.theme = load("res://Interface/ScrollbarTheme.tres")
    parent.add_child(scroll)
    var content = Control.new()
    content.name = "Items"
    # 原版滚动条材质含透明边，实际最小宽度超出默认主题的占位。
    var rail = max(28,ceil(scroll.get_v_scrollbar().get_combined_minimum_size().x))
    content.rect_min_size = Vector2(size.x-rail,height)
    scroll.add_child(content)
    return scroll


func _short_name(title, font, width):
    if font.get_string_size(title).x <= width:
        return title
    var result = ""
    for c in title:
        if font.get_string_size(result + c + "…").x > width:
            break
        result += c
    return result + "…"

func _check(parent, key, caption, value, x, y, method):
    var toggle = CheckBox.new()
    toggle.name = key
    toggle.text = caption
    toggle.flat = true
    toggle.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
    toggle.add_font_override("font", _font(26, true))
    toggle.rect_position = Vector2(x, y)
    toggle.rect_size = Vector2(405, 60)
    toggle.pressed = value
    var original = sheet.get_node("hide_names")
    for icon in ["checked", "unchecked"]:
        toggle.add_icon_override(icon, original.get_icon(icon))
    for color in ["font_color", "font_color_pressed", "font_color_hover", "font_color_hover_pressed"]:
        toggle.add_color_override(color, original.get_color(color))
    for style in ["normal", "hover", "focus", "pressed", "hover_pressed"]:
        toggle.add_stylebox_override(style, credits.get_stylebox("focus"))
    toggle.connect("toggled", self, "_setting", [method])
    parent.add_child(toggle)


# 左栏展示下次加载计划，状态只描述这次实际加载结果和已暂存的变更。
func _load_state(row):
    if row.builtin:
        return "基础组件 · 固定"
    if row.get("load_error","") != "":
        return "加载失败"
    if row.get("blocked_by","") != "":
        return "加载受阻"
    if not row.enabled:
        return "待启用" if row.dirty else "未加载"
    return "已加载"


func _order_button(parent,row,up,y,busy):
    var op = "up" if up else "down"
    var caption = "上移" if up else "下移"
    var key = ("MoveUp_" if up else "MoveDown_") + row.id
    var btn = _button(parent,key,caption,168 if up else 222,y+12,49,op,row.id,18)
    btn.rect_size.y = 43
    btn.disabled = busy or not row.get("can_move_"+op,false)
    btn.hint_tooltip = ("暂时无法调整" if busy else caption + "「" + row.name + "」")
    if btn.disabled:
        btn.mouse_default_cursor_shape = Control.CURSOR_ARROW
        btn.add_font_override("font",_font(18,false))
        btn.add_color_override("font_color_disabled",ink)
        btn.self_modulate.a = 0.59


func _planned_row(parent,row,y,busy):
    var width = 259 if row.builtin else 151
    var title_width = width - (21 if selected==row.id else 0)
    if selected==row.id:
        _label(parent,"›",10+title_width,y,21,37,26,true)
    var title = _short_name(row.name,_font(22,true),title_width-8)
    var tab = _button(parent,"Mod_"+row.id,title,10,y,title_width,"tab",row.id,22)
    tab.rect_size.y = 37
    tab.align = Button.ALIGN_LEFT
    tab.hint_tooltip = row.name
    var state = _load_state(row)
    var color = DETAIL_COLOR
    if state == "已加载":
        color = READY_COLOR
    elif row.get("load_error","") != "" or row.get("blocked_by","") != "":
        color = WARN_COLOR
    if row.get("order_dirty",false):
        state += " · 已调整"
    var text = _short_name(state,_font(17,false),width-2)
    var line = _label(parent,text,11,y+39,width,27,17)
    line.name = "LoadState_"+row.id
    line.add_color_override("font_color",color)
    if not row.builtin:
        _order_button(parent,row,true,y,busy)
        _order_button(parent,row,false,y,busy)


func _prompt_paper(overlay,dialog,area):
    # 复用原版纸张的旋转和透明边。控件坐标仍以弹窗的可用区域为准。
    var dark = ColorRect.new()
    dark.color = Color(0.08, 0.04, 0.02, 0.56)
    dark.mouse_filter = Control.MOUSE_FILTER_IGNORE
    overlay.add_child(dark)
    overlay.move_child(dark,0)
    dark.set_anchors_and_margins_preset(Control.PRESET_WIDE)
    var native = load("res://Interface/PatchNotes.tscn").instance()
    var paper = native.get_node("Sheet").duplicate(0)
    native.free()
    dialog.add_child(paper)
    var texture_size = paper.texture.get_size()
    paper.position = area / 2 - Vector2(6,0)
    paper.scale = Vector2(area.y * 1.06 / texture_size.x, area.x * 1.08 / texture_size.y)


func _fit_popup(dialog,screen,area):
    var ratio = min(screen.x/1920.0,screen.y/1080.0)
    if ratio<1.0:
        ratio = min(1.0,min(screen.x/1590.0,screen.y/820.0))
    dialog.rect_scale = Vector2(ratio,ratio)
    dialog.rect_position = ((screen-area*ratio)*0.5).floor()


func _restore_scroll(scroll,offset):
    # ScrollContainer 在子控件完成布局前会把非零位置钳回零。
    yield(get_tree(),"idle_frame")
    if is_instance_valid(scroll) and scroll.is_inside_tree():
        scroll.scroll_vertical = offset
