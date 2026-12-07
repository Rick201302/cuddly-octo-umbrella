extends Control

## 模组 → 制作模式：编一条「对局预设」（PVP 的武器 / 槽位 / 携带物限制），导出成 .json。
##
## 与「制作配装」的关系：
##   - 制作配装编的是"我这一身带什么"，导出到 mods/loadouts；
##   - 制作模式编的是"这一局允许带什么"，导出到 mods/match_presets，
##     部署台（PVP）点「刷新导入」就能选到。
## 文件格式与 match_presets.gd 读的一致：
##   {"version": 1, "presets": [{"id": "...", "name": "...", "weapons": [...], ...}]}
## 导出这一段（文件名清洗 / 外层结构 / 另存为对话框）走 preset_export.gd，
## 与制作配装是同一份代码。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const MatchPresetsScript := preload("res://scripts/game/match_presets.gd")
const PresetExportScript := preload("res://scripts/ui/preset_export.gd")

const EXPORT_DIR := "user://mods/match_presets"
const COLOR_BG := Color(0.02, 0.03, 0.04, 1.0)
const SLOT_KEYS := ["large1", "large2", "sidearm"]
const SLOT_LABELS := {"large1": "主武器 1", "large2": "主武器 2", "sidearm": "手枪"}
const STYLE_LABELS := {
	"rifle": "步枪", "smg": "冲锋枪", "shotgun": "霰弹枪",
	"sniper": "精确射手", "pistol": "手枪", "lmg": "轻机枪",
}
const FALLBACK_ID := "my_preset"

var _on_back := Callable()
var _id_edit: LineEdit
var _name_edit: LineEdit
var _desc_edit: LineEdit
var _slot_checks := {}
var _weapon_checks := {}
var _weapon_box: VBoxContainer
var _gear_check: CheckBox
var _throw_check: CheckBox
var _medical_check: CheckBox
var _summary: Label
var _status: Label
var _file_dialog: FileDialog
var _applied_once := false


## 大厅 → 模组 → 制作模式：返回回调层层传下来。
func setup(on_back: Callable) -> void:
	_on_back = on_back


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = TacticalUI.get_theme()
	_build_layout()
	_build_file_dialog()
	reload()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_request_back()


# ---------------------------------------------------------------- 读取

## 第一次打开套一份内置「标准对局」当起点；之后只重建武器列表，不冲掉正在编的内容。
func reload() -> void:
	_rebuild_weapon_list()
	if not _applied_once:
		var builtins := MatchPresetsScript.builtin_presets()
		if not builtins.is_empty():
			_apply_preset(builtins[0])
		_applied_once = true
	_refresh_summary()


## 把一套预设灌进控件（模板按钮、以及首次打开的默认值都走这里）。
func _apply_preset(preset: Dictionary) -> void:
	var pid := String(preset.get("id", ""))
	var pname := String(preset.get("name", ""))
	_id_edit.text = pid
	_name_edit.text = pname
	_desc_edit.text = String(preset.get("desc", ""))

	var weapons: Array = preset.get("weapons", [])
	for wid in _weapon_checks:
		_weapon_checks[wid].button_pressed = weapons.has(wid)

	# 空 slots 在规则里代表"三格都行"，所以界面上也不勾任何一格，由摘要说明。
	var slots: Array = preset.get("slots", [])
	for key in _slot_checks:
		_slot_checks[key].button_pressed = slots.has(key)

	_gear_check.button_pressed = bool(preset.get("allow_gear", true))
	_throw_check.button_pressed = bool(preset.get("allow_throwables", true))
	_medical_check.button_pressed = bool(preset.get("allow_medical", true))
	_refresh_summary()


## 空白起点：允许全部，但 id / 名称留空等玩家填。
func _apply_blank() -> void:
	_apply_preset({
		"id": "", "name": "", "desc": "",
		"weapons": [], "slots": [],
		"allow_gear": true, "allow_throwables": true, "allow_medical": true,
	})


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
	back.name = "MatchWorkshopBack"
	back.text = "返回"
	back.focus_mode = Control.FOCUS_NONE
	back.custom_minimum_size = Vector2(84, 34)
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.add_theme_font_size_override("font_size", 14)
	TacticalUI.style_choice_button(back, false)
	back.pressed.connect(_request_back)
	head.add_child(back)

	var title := Label.new()
	title.text = "制作模式"
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", TacticalUI.TEXT_PRIMARY)
	head.add_child(title)

	root.add_child(TacticalUI.hline(TacticalUI.ACCENT))

	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 28)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	# ---- 左栏：标识与导出
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", 10)
	side.custom_minimum_size = Vector2(320, 0)
	body.add_child(side)

	side.add_child(_field_label("预设 id（导入时靠它区分）"))
	_id_edit = _line_edit(FALLBACK_ID)
	side.add_child(_id_edit)

	side.add_child(_field_label("名称（部署台上显示）"))
	_name_edit = _line_edit("")
	side.add_child(_name_edit)

	side.add_child(_field_label("说明（部署台上显示的一行）"))
	_desc_edit = _line_edit("")
	side.add_child(_desc_edit)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 6)
	side.add_child(gap)

	side.add_child(_wide_button("导出预设…", _open_export_dialog))
	side.add_child(_wide_button("打开预设文件夹", _open_export_folder))
	side.add_child(_wide_button("重新读取规则", reload))

	_status = Label.new()
	_status.name = "MatchWorkshopStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", TacticalUI.TEXT_MUTED)
	side.add_child(_status)

	# ---- 右栏：规则
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(scroll)

	var rules := VBoxContainer.new()
	rules.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rules.add_theme_constant_override("separation", 10)
	scroll.add_child(rules)

	# 模板
	rules.add_child(_section("模板"))
	var template_grid := GridContainer.new()
	template_grid.columns = 3
	template_grid.add_theme_constant_override("h_separation", 10)
	template_grid.add_theme_constant_override("v_separation", 8)
	rules.add_child(template_grid)
	for preset in MatchPresetsScript.builtin_presets():
		template_grid.add_child(_small_button(String(preset.get("name", "")), func() -> void:
			_apply_preset(preset)))
	template_grid.add_child(_small_button("空白规则", _apply_blank))

	# 槽位
	rules.add_child(_section("可用槽位"))
	var slot_row := HBoxContainer.new()
	slot_row.add_theme_constant_override("separation", 18)
	rules.add_child(slot_row)
	for key in SLOT_KEYS:
		var box := CheckBox.new()
		box.text = SLOT_LABELS[key]
		box.focus_mode = Control.FOCUS_NONE
		box.add_theme_font_size_override("font_size", 14)
		box.toggled.connect(_on_rule_changed)
		_slot_checks[key] = box
		slot_row.add_child(box)

	# 武器白名单
	rules.add_child(_section("武器白名单"))
	var quick := HBoxContainer.new()
	quick.add_theme_constant_override("separation", 10)
	rules.add_child(quick)
	quick.add_child(_small_button("全选", _select_all_weapons))
	quick.add_child(_small_button("清空", _clear_weapons))
	quick.add_child(_small_button("只留手枪", _only_pistols))

	_weapon_box = VBoxContainer.new()
	_weapon_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weapon_box.add_theme_constant_override("separation", 6)
	rules.add_child(_weapon_box)

	# 携带物
	rules.add_child(_section("可携带"))
	var gear_row := HBoxContainer.new()
	gear_row.add_theme_constant_override("separation", 18)
	rules.add_child(gear_row)
	_gear_check = _rule_check("护甲与装具", gear_row)
	_throw_check = _rule_check("投掷物", gear_row)
	_medical_check = _rule_check("医疗物资", gear_row)

	# 摘要
	_summary = Label.new()
	_summary.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary.add_theme_font_size_override("font_size", 13)
	_summary.add_theme_color_override("font_color", TacticalUI.ACCENT)
	rules.add_child(_summary)


## 每把枪一个勾选框，按槽位分组（large 一组、sidearm 一组）。
func _rebuild_weapon_list() -> void:
	if _weapon_box == null:
		return
	for child in _weapon_box.get_children():
		_weapon_box.remove_child(child)
		child.queue_free()
	_weapon_checks = {}
	for slot in ["large", "sidearm"]:
		var defs := WeaponDefs.by_slot(slot, true)
		if defs.is_empty():
			continue
		_weapon_box.add_child(_field_label("%s（%d）" % [WeaponDefs.slot_label(slot), defs.size()]))
		var grid := GridContainer.new()
		grid.columns = 3
		grid.add_theme_constant_override("h_separation", 16)
		grid.add_theme_constant_override("v_separation", 4)
		_weapon_box.add_child(grid)
		for def: WeaponDef in defs:
			var box := CheckBox.new()
			var style_label := String(STYLE_LABELS.get(def.model_style, def.model_style))
			box.text = "%s · %s" % [def.display_name, style_label]
			box.tooltip_text = def.id
			box.focus_mode = Control.FOCUS_NONE
			box.add_theme_font_size_override("font_size", 13)
			box.toggled.connect(_on_rule_changed)
			_weapon_checks[def.id] = box
			grid.add_child(box)


func _field_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", TacticalUI.TEXT_MUTED)
	return label


func _section(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", TacticalUI.ACCENT)
	return label


func _line_edit(placeholder_text: String) -> LineEdit:
	var edit := LineEdit.new()
	edit.placeholder_text = placeholder_text
	edit.max_length = 40
	edit.add_theme_font_size_override("font_size", 14)
	return edit


func _rule_check(text: String, parent: Node) -> CheckBox:
	var box := CheckBox.new()
	box.text = text
	box.focus_mode = Control.FOCUS_NONE
	box.add_theme_font_size_override("font_size", 14)
	box.toggled.connect(_on_rule_changed)
	parent.add_child(box)
	return box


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


func _small_button(text: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0, 32)
	button.add_theme_font_size_override("font_size", 14)
	TacticalUI.style_choice_button(button, false)
	button.pressed.connect(on_press)
	return button


# ---------------------------------------------------------------- 规则

func _on_rule_changed(_pressed := false) -> void:
	_refresh_summary()


func _select_all_weapons() -> void:
	for wid in _weapon_checks:
		_weapon_checks[wid].button_pressed = true
	_refresh_summary()


func _clear_weapons() -> void:
	for wid in _weapon_checks:
		_weapon_checks[wid].button_pressed = false
	_refresh_summary()


## 只留手枪位能用的枪（连同手枪槽位一起勾上，避免出现"有枪没槽"的怪组合）。
func _only_pistols() -> void:
	var pistols := {}
	for def: WeaponDef in WeaponDefs.by_slot("sidearm", true):
		pistols[def.id] = true
	for wid in _weapon_checks:
		_weapon_checks[wid].button_pressed = pistols.has(wid)
	_slot_checks["sidearm"].button_pressed = true
	_refresh_summary()


func _selected_weapons() -> Array[String]:
	var out: Array[String] = []
	for wid in _weapon_checks:
		if _weapon_checks[wid].button_pressed:
			out.append(wid)
	return out


func _selected_slots() -> Array[String]:
	var out: Array[String] = []
	for key in SLOT_KEYS:
		if _slot_checks[key].button_pressed:
			out.append(key)
	return out


## 界面上这一份规则。
func build_preset(use_fallback_id := false) -> Dictionary:
	var pid := _id_edit.text.strip_edges()
	if pid == "" and use_fallback_id:
		pid = FALLBACK_ID
	return {
		"id": pid,
		"name": _name_edit.text.strip_edges(),
		"desc": _desc_edit.text.strip_edges(),
		"weapons": _selected_weapons(),
		"slots": _selected_slots(),
		"allow_gear": _gear_check.button_pressed,
		"allow_throwables": _throw_check.button_pressed,
		"allow_medical": _medical_check.button_pressed,
	}


func _refresh_summary() -> void:
	if _summary == null:
		return
	var weapons := _selected_weapons()
	var slots := _selected_slots()
	var slot_text := "全部槽位" if slots.is_empty() else "、".join(slots.map(func(k: String) -> String: return SLOT_LABELS.get(k, k)))
	var gear_text := "全带" if _gear_check.button_pressed else "不带护甲装具"
	var throw_text := "投掷物" if _throw_check.button_pressed else "无投掷物"
	var med_text := "医疗" if _medical_check.button_pressed else "无医疗"
	var weapon_text := "全部武器" if weapons.is_empty() else "%d 把武器" % weapons.size()
	_summary.text = "本局：%s · %s · %s / %s / %s" % [weapon_text, slot_text, gear_text, throw_text, med_text]


# ---------------------------------------------------------------- 导出

func _build_file_dialog() -> void:
	_file_dialog = FileDialog.new()
	add_child(_file_dialog)
	_file_dialog.file_selected.connect(_on_export_path_selected)


func _open_export_dialog() -> void:
	var preset_name := _name_edit.text.strip_edges()
	if preset_name == "":
		_set_status("先填名称再导出")
		return
	PresetExportScript.setup_save_dialog(_file_dialog, EXPORT_DIR,
		PresetExportScript.safe_file_name(preset_name) + ".json", "导出对局预设", "对局预设")
	_file_dialog.popup_centered_ratio(0.6)


func _on_export_path_selected(path: String) -> void:
	export_to_path(path)


## 把当前规则写成文件，返回是否成功；路径没带 .json 会自动补上。
func export_to_path(path: String) -> bool:
	var preset := build_preset()
	if String(preset["id"]) == "":
		_set_status("先填预设 id（导入时靠它区分）")
		return false
	if String(preset["name"]) == "":
		_set_status("先填预设名称")
		return false
	var clean := MatchPresetsScript.sanitize(preset)
	if clean.is_empty():
		_set_status("规则不完整，导出失败")
		return false
	var err := PresetExportScript.write_entries(path, [clean])
	if err != "":
		_set_status(err)
		return false
	var target := PresetExportScript.normalize_path(path)
	var note := ""
	var existing := MatchPresetsScript.find(String(clean["id"]))
	if not existing.is_empty() and bool(existing.get("builtin", false)):
		note = "（id 与内置预设重名，导入时会被跳过，建议换个 id）"
	_set_status("已导出：%s%s" % [target, note])
	return true


func _open_export_folder() -> void:
	DirAccess.make_dir_recursive_absolute(EXPORT_DIR)
	var err := OS.shell_open(ProjectSettings.globalize_path(EXPORT_DIR))
	if err != OK:
		_set_status("打开文件夹失败（错误 %d）" % err)


# ---------------------------------------------------------------- 杂项

func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text


func _request_back() -> void:
	if _on_back.is_valid():
		_on_back.call()
