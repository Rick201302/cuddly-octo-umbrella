extends Node

## 「制作模式」自检：规则编辑、导出文件、与「制作配装」共用的导出代码。
## 跑法：godot --headless --path . res://dev/mods_match_workshop_check.tscn

const MatchPresetWorkshopScript := preload("res://scripts/ui/match_preset_workshop.gd")
const ModsPageScript := preload("res://scripts/ui/mods_page.gd")
const LoadoutWorkshopScript := preload("res://scripts/ui/loadout_workshop.gd")
const PresetExportScript := preload("res://scripts/ui/preset_export.gd")
const MatchPresetsScript := preload("res://scripts/game/match_presets.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")

const TEST_PATH := "user://match_workshop_check.json"
const TEST_PATH_NO_EXT := "user://match_workshop_check_noext"

var failures := 0


func _ready() -> void:
	_check_shared_export()
	await _check_page_rules()
	await _check_export()
	await _check_workshop_still_shares()
	await _check_mods_page_entry()
	_cleanup()
	print("MATCHWORKSHOP: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _fail(text: String) -> void:
	failures += 1
	push_error("MATCHWORKSHOP: " + text)


func _ok(cond: bool, text: String) -> void:
	if not cond:
		_fail(text)


# ---------------------------------------------------------------- 共用导出

func _check_shared_export() -> void:
	_ok(PresetExportScript.safe_file_name("a/b:c*d") == "a_b_c_d", "文件名清洗")
	_ok(PresetExportScript.safe_file_name("   ", "配装") == "配装", "空名退回 fallback")
	_ok(PresetExportScript.normalize_path("x") == "x.json", "补扩展名")
	_ok(PresetExportScript.normalize_path("x.JSON") == "x.JSON", "已有扩展名不再补")
	_ok(PresetExportScript.normalize_path("  ") == "", "空路径返回空")
	var payload := PresetExportScript.build_payload([{"id": "a"}])
	var parsed: Variant = JSON.parse_string(payload)
	_ok(typeof(parsed) == TYPE_DICTIONARY, "payload 是对象")
	var dict: Dictionary = parsed
	_ok(int(dict.get("version", 0)) == 1, "payload version 1")
	_ok(typeof(dict.get("presets", null)) == TYPE_ARRAY, "payload 有 presets 数组")


# ---------------------------------------------------------------- 页面规则

var _page: Control


func _check_page_rules() -> void:
	_page = MatchPresetWorkshopScript.new()
	add_child(_page)
	await get_tree().process_frame

	_ok(_page.has_method("reload"), "有 reload")
	_ok(_page.has_method("export_to_path"), "有 export_to_path")
	_ok(_page.has_method("build_preset"), "有 build_preset")

	var slot_checks: Dictionary = _page.get("_slot_checks")
	var weapon_checks: Dictionary = _page.get("_weapon_checks")
	_ok(slot_checks.size() == 3, "三个槽位勾选框")
	_ok(weapon_checks.size() == WeaponDefsScript.all().size(), "武器勾选框数量 = 全部武器")

	# 默认套的是内置「标准对局」：全允许、id 可填。
	var preset: Dictionary = _page.call("build_preset")
	var standard := MatchPresetsScript.find("standard")
	_ok(String(preset.get("id", "")) == "standard", "默认 id 为标准对局")
	_ok(String(preset.get("name", "")) == String(standard.get("name", "")), "默认名称来自内置")
	_ok(bool(preset.get("allow_gear", false)), "默认允许护甲")
	_ok(bool(preset.get("allow_medical", false)), "默认允许医疗")
	var slots_list: Array = preset.get("slots", [])
	_ok(slots_list.is_empty(), "标准对局不限槽位")

	# 空白：名字/id 清空、白名单清空。
	_page.call("_apply_blank")
	var blank: Dictionary = _page.call("build_preset")
	_ok(String(blank.get("id", "x")) == "", "空白规则 id 为空")
	_ok((blank.get("weapons", []) as Array).is_empty(), "空白规则没有武器")

	# 只留手枪：勾中的全是手枪槽武器。
	_page.call("_only_pistols")
	var pistol: Dictionary = _page.call("build_preset")
	var pistol_weapons: Array = pistol.get("weapons", [])
	_ok(not pistol_weapons.is_empty(), "只留手枪后仍有武器")
	var sidearm_ids := {}
	for def: WeaponDef in WeaponDefsScript.by_slot("sidearm"):
		sidearm_ids[def.id] = true
	var all_sidearm := true
	for wid in pistol_weapons:
		if not sidearm_ids.has(String(wid)):
			all_sidearm = false
	_ok(all_sidearm, "只留手枪后没有步枪")
	var pistol_slots: Array = pistol.get("slots", [])
	_ok(pistol_slots.has("sidearm"), "只留手枪顺带勾上手枪槽")

	# 清空 / 全选
	_page.call("_clear_weapons")
	_ok(((_page.call("build_preset") as Dictionary).get("weapons", []) as Array).is_empty(), "清空武器")
	_page.call("_select_all_weapons")
	_ok(((_page.call("build_preset") as Dictionary).get("weapons", []) as Array).size() == WeaponDefsScript.all().size(), "全选武器")

	# 携带物开关
	var gear_check: CheckBox = _page.get("_gear_check")
	gear_check.button_pressed = false
	_ok(not bool((_page.call("build_preset") as Dictionary).get("allow_gear", true)), "关闭护甲写入规则")
	gear_check.button_pressed = true


# ---------------------------------------------------------------- 导出

func _check_export() -> void:
	var id_edit: LineEdit = _page.get("_id_edit")
	var name_edit: LineEdit = _page.get("_name_edit")
	name_edit.text = ""
	_ok(not bool(_page.call("export_to_path", TEST_PATH)), "没名称时拒绝导出")

	id_edit.text = "check_preset"
	name_edit.text = "自检模式"
	_page.call("_select_all_weapons")
	_ok(bool(_page.call("export_to_path", TEST_PATH_NO_EXT)), "导出成功（自动补 .json）")

	var text := FileAccess.get_file_as_string(TEST_PATH_NO_EXT + ".json")
	_ok(text != "", "导出文件非空")
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		_fail("导出内容不是 JSON 对象")
		return
	var dict: Dictionary = parsed
	_ok(int(dict.get("version", 0)) == 1, "导出 version 1")
	var presets: Array = dict.get("presets", [])
	_ok(presets.size() == 1, "导出只有一条预设")
	var entry: Dictionary = presets[0]
	_ok(String(entry.get("id", "")) == "check_preset", "导出 id")
	_ok(String(entry.get("name", "")) == "自检模式", "导出名称")
	_ok(not bool(entry.get("builtin", true)), "导入项不是内置")
	_ok((entry.get("weapons", []) as Array).size() == WeaponDefsScript.all().size(), "导出带上武器白名单")
	var clean := MatchPresetsScript.sanitize(entry)
	_ok(not clean.is_empty(), "导出的预设能过 sanitize")

	# 内置重名要给出提示（标准对局 id 不能被顶掉）
	id_edit.text = "standard"
	name_edit.text = "撞名模式"
	_page.call("export_to_path", TEST_PATH)
	var status: Label = _page.get("_status")
	_ok(status.text.contains("内置"), "重名时提示会跳过")


# ---------------------------------------------------------------- 制作配装仍可用

func _check_workshop_still_shares() -> void:
	var workshop: Control = LoadoutWorkshopScript.new()
	add_child(workshop)
	await get_tree().process_frame
	_ok(String(workshop.call("_safe_file_name", "a/b")) == "a_b", "制作配装文件名清洗仍可用")
	_ok(bool(workshop.call("export_to_path", "user://workshop_check_out")), "制作配装仍能导出")
	var text := FileAccess.get_file_as_string("user://workshop_check_out.json")
	var parsed: Variant = JSON.parse_string(text)
	var dict: Dictionary = parsed
	_ok(typeof(dict.get("presets", null)) == TYPE_ARRAY, "制作配装导出结构一致")
	workshop.queue_free()


# ---------------------------------------------------------------- 模组页入口

func _check_mods_page_entry() -> void:
	var mods: Control = ModsPageScript.new()
	add_child(mods)
	await get_tree().process_frame
	var texts := _all_button_texts(mods)
	_ok(texts.has("制作模式"), "模组页有「制作模式」按钮")
	var index_workshop := texts.find("制作配装")
	var index_match := texts.find("制作模式")
	_ok(index_workshop >= 0 and index_match == index_workshop + 1, "制作模式紧跟在制作配装下面")
	_ok(mods.get("_match_workshop") == null, "二级页懒加载")
	mods.call("_open_match_workshop")
	var page: Control = mods.get("_match_workshop")
	_ok(page != null and page.visible, "点开后二级页可见")
	mods.call("_hide_match_workshop")
	_ok(page != null and not page.visible, "隐藏后不可见")
	mods.queue_free()


func _all_button_texts(node: Node) -> Array[String]:
	var out: Array[String] = []
	if node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		out.append_array(_all_button_texts(child))
	return out


func _cleanup() -> void:
	for path in [TEST_PATH, "user://workshop_check_out.json"]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
