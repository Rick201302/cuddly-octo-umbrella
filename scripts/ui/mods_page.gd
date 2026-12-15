extends Control

## 模组页：整屏子页，放主菜单「退出游戏」上面。
##
## 现在的用途只有两件：告诉玩家模组文件夹在哪、把放进去的配装文件导进游戏。
## 没有任何脚本执行、没有下载：所有"模组"都是**数据文件**，读进来只当配装用。
##
## 约定：
##   user://mods/                 ← 打开文件夹打开的就是这里
##   user://mods/loadouts/*.json  ← 每份文件一套或几套配装，点「导入」进游戏
## 文件格式三种都认：
##   1. 单个配装对象（字段同 loadout_presets.json 里的一项）
##   2. {"presets": [ ... ]}
##   3. [ { ... }, { ... } ]
## 只校验"weapons 是字典"，其它字段交给 GameState.load_loadout_preset() 逐项校验：
## 没买断的枪/配件、不存在的 id 在读取时会被静默跳过，不会白送装备。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const LoadoutWorkshopScript := preload("res://scripts/ui/loadout_workshop.gd")
const MatchPresetWorkshopScript := preload("res://scripts/ui/match_preset_workshop.gd")
const DlcManagerScript := preload("res://scripts/game/dlc_manager.gd")

const MODS_DIR := "user://mods"
const LOADOUT_DIR := "user://mods/loadouts"
const MATCH_PRESET_DIR := "user://mods/match_presets"
const SAVE_DIR := "user://"

const COLOR_BG := Color(0.02, 0.03, 0.04, 1.0)

var _on_back := Callable()
var _status: Label
var _list_box: VBoxContainer
# 二级页「制作配装」：第一次点开才创建，返回时只隐藏不销毁（再做一次不用重建）。
var _workshop: Control
# 二级页「制作模式」：同上，编对局规则（武器/槽位/携带物白名单）。
var _match_workshop: Control


## 大厅把「返回主页」的回调交进来：模组页不认识大厅的页面表。
func setup(on_back: Callable) -> void:
	_on_back = on_back


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = TacticalUI.get_theme()
	_build_layout()
	_ensure_dirs()
	_refresh()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		# 二级页开着时先退回模组页，别一下跳回主菜单。
		if _workshop != null and _workshop.visible:
			_hide_workshop()
			return
		if _match_workshop != null and _match_workshop.visible:
			_hide_match_workshop()
			return
		_request_back()


# ---------------------------------------------------------------- 版面

func _build_layout() -> void:
	var bg := ColorRect.new()
	bg.color = COLOR_BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 64)
	margin.add_theme_constant_override("margin_right", 64)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 32)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 16)
	margin.add_child(root)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	root.add_child(head)

	var back := Button.new()
	back.name = "ModsBack"
	back.text = "返回"
	back.focus_mode = Control.FOCUS_NONE
	back.custom_minimum_size = Vector2(84, 34)
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.add_theme_font_size_override("font_size", 14)
	TacticalUI.style_choice_button(back, false)
	back.pressed.connect(_request_back)
	head.add_child(back)

	var title := Label.new()
	title.text = "模组"
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", TacticalUI.TEXT_PRIMARY)
	head.add_child(title)

	root.add_child(TacticalUI.hline(TacticalUI.ACCENT))

	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 28)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	# ---- 左栏：目录操作
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", 10)
	side.custom_minimum_size = Vector2(320, 0)
	body.add_child(side)

	side.add_child(_wide_button("制作配装", _open_workshop))
	side.add_child(_wide_button("制作模式", _open_match_workshop))
	side.add_child(_wide_button("打开文件夹", _open_mods_folder))
	side.add_child(_wide_button("打开存档文件夹", _open_save_folder))
	side.add_child(_wide_button("刷新列表", _refresh))

	# ---- 右栏：配装导入
	var right := VBoxContainer.new()
	right.add_theme_constant_override("separation", 10)
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_child(right)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)

	_list_box = VBoxContainer.new()
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 8)
	scroll.add_child(_list_box)

	_status = Label.new()
	_status.name = "ModsStatus"
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", TacticalUI.TEXT_MUTED)
	right.add_child(_status)


func _wide_button(text: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0, 40)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.add_theme_font_size_override("font_size", 15)
	TacticalUI.style_choice_button(button, false)
	button.pressed.connect(on_press)
	return button


# ---------------------------------------------------------------- 二级页

## 「制作配装」：在游戏里改配装、导出成 .json。整屏盖在模组页上。
func _open_workshop() -> void:
	if _workshop == null:
		_workshop = LoadoutWorkshopScript.new()
		_workshop.setup(_hide_workshop)
		add_child(_workshop)
	_workshop.visible = true
	_workshop.call("reload")


func _hide_workshop() -> void:
	if _workshop != null:
		_workshop.visible = false


## 「制作模式」：编一条对局预设（这一局允许带什么），导出成 .json。
func _open_match_workshop() -> void:
	if _match_workshop == null:
		_match_workshop = MatchPresetWorkshopScript.new()
		_match_workshop.setup(_hide_match_workshop)
		add_child(_match_workshop)
	_match_workshop.visible = true
	_match_workshop.call("reload")


func _hide_match_workshop() -> void:
	if _match_workshop != null:
		_match_workshop.visible = false


# ---------------------------------------------------------------- 目录

func _ensure_dirs() -> void:
	DirAccess.make_dir_recursive_absolute(MODS_DIR)
	DirAccess.make_dir_recursive_absolute(LOADOUT_DIR)
	DirAccess.make_dir_recursive_absolute(MATCH_PRESET_DIR)
	DirAccess.make_dir_recursive_absolute("user://dlc")


func _open_mods_folder() -> void:
	_ensure_dirs()
	var err := OS.shell_open(ProjectSettings.globalize_path(MODS_DIR))
	if err != OK:
		_set_status("打开文件夹失败（错误 %d）" % err)


func _open_save_folder() -> void:
	DirAccess.make_dir_recursive_absolute(SAVE_DIR)
	var err := OS.shell_open(ProjectSettings.globalize_path(SAVE_DIR))
	if err != OK:
		_set_status("打开文件夹失败（错误 %d）" % err)


# ---------------------------------------------------------------- 配装导入

## 重新扫一遍 loadouts 目录，一行一个文件。
func _refresh() -> void:
	for child in _list_box.get_children():
		_list_box.remove_child(child)
		child.queue_free()

	# 上半：剧情 DLC（每个包一行，开关立刻生效）。
	_list_box.add_child(_list_header("剧情 DLC"))
	for pack: Dictionary in DlcManagerScript.all_packs():
		_list_box.add_child(_make_dlc_row(pack))

	# 下半：配装文件。
	_list_box.add_child(_list_header("配装文件"))
	var files := _list_loadout_files()
	for file_name in files:
		_list_box.add_child(_make_file_row(file_name))


func _list_header(title_text: String) -> Control:
	var label := Label.new()
	label.text = title_text
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", TacticalUI.TEXT_MUTED)
	return label


## 一个 DLC 一行：名称/版本/来源目录 + 启用开关。被停用的包整行压暗。
func _make_dlc_row(pack: Dictionary) -> Control:
	var id := String(pack.get("id", ""))
	var enabled := bool(pack.get("enabled", false))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.custom_minimum_size = Vector2(0, 44)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.add_theme_constant_override("separation", 2)
	row.add_child(info)

	var name_label := Label.new()
	var version := String(pack.get("version", ""))
	name_label.text = String(pack.get("name", id)) + ("" if version == "" else "  " + version)
	name_label.add_theme_font_size_override("font_size", 15)
	name_label.add_theme_color_override("font_color",
			TacticalUI.TEXT_PRIMARY if enabled else TacticalUI.TEXT_MUTED)
	info.add_child(name_label)

	var sub := Label.new()
	var chapters: Array = pack.get("chapters", [])
	var where := "内置" if String(pack.get("source", "")) == "res://dlc" else "玩家"
	var error := String(pack.get("error", ""))
	if error != "":
		sub.text = error
	elif chapters.is_empty():
		sub.text = "%s · 不含剧情" % where
	else:
		sub.text = "%s · %d 章" % [where, chapters.size()]
	sub.add_theme_font_size_override("font_size", 12)
	sub.add_theme_color_override("font_color", TacticalUI.TEXT_MUTED)
	info.add_child(sub)

	var toggle := Button.new()
	toggle.name = "Dlc_" + id
	toggle.text = "停用" if enabled else "启用"
	toggle.focus_mode = Control.FOCUS_NONE
	toggle.custom_minimum_size = Vector2(88, 32)
	toggle.add_theme_font_size_override("font_size", 14)
	TacticalUI.style_choice_button(toggle, false)
	toggle.pressed.connect(_toggle_dlc.bind(id))
	row.add_child(toggle)
	return row


func _toggle_dlc(id: String) -> void:
	var pack := DlcManagerScript.find_pack(id)
	if pack.is_empty():
		return
	var on := not bool(pack.get("enabled", false))
	DlcManagerScript.set_enabled(id, on)
	_set_status("%s：%s" % [String(pack.get("name", id)), "已启用" if on else "已停用"])
	_refresh()


func _list_loadout_files() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(LOADOUT_DIR)
	if dir == null:
		return out
	dir.list_dir_begin()
	var file_name := dir.get_next()
	while file_name != "":
		if not dir.current_is_dir() and file_name.to_lower().ends_with(".json"):
			out.append(file_name)
		file_name = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out


func _make_file_row(file_name: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.custom_minimum_size = Vector2(0, 44)

	var name_label := Label.new()
	name_label.text = file_name
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.add_theme_font_size_override("font_size", 15)
	name_label.add_theme_color_override("font_color", TacticalUI.TEXT_PRIMARY)
	row.add_child(name_label)

	var import_button := Button.new()
	import_button.text = "导入"
	import_button.focus_mode = Control.FOCUS_NONE
	import_button.custom_minimum_size = Vector2(96, 32)
	import_button.add_theme_font_size_override("font_size", 14)
	TacticalUI.style_choice_button(import_button, false)
	import_button.pressed.connect(_import_file.bind(file_name))
	row.add_child(import_button)

	return row


## 一个文件可以是：单套配装 / {"presets": [...]} / 数组。全部导进去。
func _import_file(file_name: String) -> void:
	var path := LOADOUT_DIR.path_join(file_name)
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		_set_status("读不到 %s" % file_name)
		return
	var text := file.get_as_text()
	file.close()
	var parsed: Variant = JSON.parse_string(text)
	var entries := _entries_of(parsed)
	if entries.is_empty():
		_set_status("%s 不是有效的配装文件" % file_name)
		return
	var imported: Array[String] = []
	for entry in entries:
		var got := GameState.import_loadout_preset(entry)
		if got != "":
			imported.append(got)
	if imported.is_empty():
		_set_status("%s 里没有可导入的配装" % file_name)
		return
	_set_status("已从 %s 导入 %d 套：%s" % [file_name, imported.size(), ", ".join(imported)])


func _entries_of(parsed: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if typeof(parsed) == TYPE_ARRAY:
		for item in parsed:
			_collect_entry(item, out)
		return out
	if typeof(parsed) != TYPE_DICTIONARY:
		return out
	var dict: Dictionary = parsed
	var presets: Variant = dict.get("presets", null)
	if typeof(presets) == TYPE_ARRAY:
		for item in presets:
			_collect_entry(item, out)
		return out
	_collect_entry(dict, out)
	return out


## 只有 weapons 是字典才算一套配装：别的字段缺了由读取方按默认值兜。
func _collect_entry(item: Variant, out: Array[Dictionary]) -> void:
	if typeof(item) != TYPE_DICTIONARY:
		return
	var dict: Dictionary = item
	if typeof(dict.get("weapons", null)) != TYPE_DICTIONARY:
		return
	out.append(dict)


func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text


func _request_back() -> void:
	if _on_back.is_valid():
		_on_back.call()
