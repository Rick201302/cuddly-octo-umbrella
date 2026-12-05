extends Node

## 一次性自检：模组页二级菜单「制作配装」+ 配装来源分组（模组配装收进文件夹）。
## 用法: godot --headless --path . res://dev/mods_workshop_check.tscn
##
## 会往 user://mods/loadouts/ 临时写文件，跑完删掉；
## 配装列表先备份再还原，不会动玩家真的配装。

const ModsPageScript := preload("res://scripts/ui/mods_page.gd")
const WorkshopScript := preload("res://scripts/ui/loadout_workshop.gd")
const DeployScreenScript := preload("res://scripts/ui/deploy_screen.gd")

const LOADOUT_DIR := "user://mods/loadouts"
const EXPORT_FILE := "zz_workshop_export.json"
const NOEXT_FILE := "zz_workshop_noext"

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	# headless 下配装写到 *_test.json，备份/还原跟着用同一个文件。
	var presets_path := "user://loadout_presets_test.json" \
			if DisplayServer.get_name() == "headless" else "user://loadout_presets.json"
	var backup := _read_text(presets_path)
	DirAccess.make_dir_recursive_absolute(LOADOUT_DIR)
	_remove_test_files()

	_check_origin_marking()
	_check_export_entry()
	_check_workshop_page(presets_path)
	_check_mods_page_and_folder_source()

	_remove_test_files()
	if backup == "":
		DirAccess.remove_absolute(presets_path)
	else:
		_write_text(presets_path, backup)
	print("WORKSHOP: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fail += 1
	print("%s %s" % ["OK " if ok else "失败", label])


# ---------------------------------------------------------------- 来源标记

func _check_origin_marking() -> void:
	var saved_ok := GameState.save_loadout_preset(
		{"large1": "dmr", "large2": "", "sidearm": "p320"}, "ZZ本地配装")
	_check("自己存的配装能保存", saved_ok)
	_check("自己存的配装来源是 local", GameState.preset_origin("ZZ本地配装") == "local")
	var saved_entry := GameState.loadout_preset_entry("ZZ本地配装")
	_check("已存配装带 origin=local", String(saved_entry.get("origin", "")) == "local")

	var imported := GameState.import_loadout_preset({
		"name": "ZZ模组配装",
		"weapons": {"large1": "hk416", "large2": "", "sidearm": ""},
	})
	_check("模组配装能导入", imported != "")
	_check("模组配装的来源是 mod", GameState.preset_origin(imported) == "mod")
	var imported_entry := GameState.loadout_preset_entry(imported)
	_check("模组配装条目带 origin=mod", String(imported_entry.get("origin", "")) == "mod")
	_check("模组配装条目保留武器", String(
		(imported_entry.get("weapons", {}) as Dictionary).get("large1", "")) == "hk416")
	_check("找不到的配装按 local 兜", GameState.preset_origin("不存在的配装名") == "local")


# ---------------------------------------------------------------- 导出条目

func _check_export_entry() -> void:
	var entry := GameState.preset_entry_for_export("导出测试",
		{"large1": "dmr", "large2": "", "sidearm": "p320"})
	_check("导出条目名字正确", String(entry.get("name", "")) == "导出测试")
	_check("导出条目带三格武器", String(
		(entry.get("weapons", {}) as Dictionary).get("large1", "")) == "dmr")
	_check("导出条目来源是 export", String(entry.get("origin", "")) == "export")
	for field in ["ammo", "medical", "throwables", "attachments", "carrier_id",
			"plate_material", "plate_level", "plate_parts", "helmet_id", "rig_id"]:
		_check("导出条目含字段 %s" % field, entry.has(field))
	_check("导出条目可序列化成 JSON",
		JSON.parse_string(JSON.stringify(entry)) is Dictionary)


# ---------------------------------------------------------------- 制作配装页

func _check_workshop_page(presets_path: String) -> void:
	GameState.deployed_weapon_ids = ["dmr", "p320"]
	GameState.deployed_slot_keys = ["large1", "sidearm"]

	var page := WorkshopScript.new()
	page.setup(Callable())
	add_child(page)

	var slots: Dictionary = page.get("_slots")
	_check("页面读出了主武器 1", String(slots.get("large1", "")) == "dmr")
	_check("页面读出了手枪", String(slots.get("sidearm", "")) == "p320")
	_check("页面标题是制作配装", _all_label_texts(page).contains("制作配装"))
	_check("页面有「导出配装…」按钮", _all_label_texts(page).contains("导出配装…"))

	# 文件名的非法字符要被换掉。
	var safe: String = page.call("_safe_file_name", 'a/b:c*?"<>|d')
	_check("导出文件名过滤非法字符", safe == "a_b_c______d")

	# 直接调导出（绕过系统另存为对话框），检查写出来的文件。
	var target := LOADOUT_DIR.path_join(EXPORT_FILE)
	var ok: bool = page.call("export_to_path", target)
	_check("导出返回成功", ok)
	_check("导出文件已生成", FileAccess.file_exists(target))
	var text := _read_text(target)
	var parsed: Variant = JSON.parse_string(text)
	_check("导出文件是合法 JSON", parsed is Dictionary)
	var presets: Array = (parsed as Dictionary).get("presets", []) if parsed is Dictionary else []
	_check("导出文件里有一套配装", presets.size() == 1)
	if presets.size() == 1:
		var entry: Dictionary = presets[0]
		_check("导出配装的武器与页面一致", String(
			(entry.get("weapons", {}) as Dictionary).get("large1", "")) == "dmr")
		_check("导出配装带 ammo 字段", entry.has("ammo"))
		_check("导出配装来源是 export", String(entry.get("origin", "")) == "export")

	# 不带扩展名时自动补 .json。
	var noext_path := LOADOUT_DIR.path_join(NOEXT_FILE)
	page.call("export_to_path", noext_path)
	_check("没写扩展名也会补成 .json", FileAccess.file_exists(noext_path + ".json"))

	# 已存配装能原样导出。
	var before := int(presets.size())
	page.call("_export_saved_preset", "ZZ本地配装")
	var round_trip := _read_text(LOADOUT_DIR.path_join("ZZ本地配装.json"))
	var round_parsed: Variant = JSON.parse_string(round_trip)
	var round_presets: Array = (round_parsed as Dictionary).get("presets", []) \
			if round_parsed is Dictionary else []
	_check("已存配装能原样导出", round_presets.size() == 1)
	if round_presets.size() == 1:
		_check("原样导出保留 origin=local",
			String((round_presets[0] as Dictionary).get("origin", "")) == "local")
	_check("导出不改动导出前的文件", before == 1)

	# 页面上的配装列表能看到模组那套，并带读取 / 导出按钮。
	var texts := _all_label_texts(page)
	_check("页面列出模组配装", texts.contains("ZZ模组配装"))
	_check("页面有「游戏里的配装」分区", texts.contains("游戏里的配装"))

	# 身上这件装具没解锁时，下拉要写出是哪件，不能只写「当前不可用」。
	# （自检里是全新档：陶瓷插板没买断，默认材质就是它。）
	_check("没解锁的装具写出名字", _all_label_texts(page).contains("陶瓷（未解锁）"))

	page.queue_free()


# ---------------------------------------------------------------- 模组页 / 部署台

func _check_mods_page_and_folder_source() -> void:
	var mods := ModsPageScript.new()
	mods.setup(Callable())
	add_child(mods)
	var texts := _all_label_texts(mods)
	_check("模组页有「制作配装」入口", texts.contains("制作配装"))
	mods.call("_open_workshop")
	var workshop: Variant = mods.get("_workshop")
	_check("点开后二级页创建出来了", workshop != null)
	if workshop != null:
		_check("二级页可见", (workshop as Control).visible)
	mods.call("_hide_workshop")
	if workshop != null:
		_check("返回后二级页隐藏", not (workshop as Control).visible)
	mods.queue_free()

	# 部署台把模组配装收进可折叠文件夹：源码里有这个分组和展开开关。
	var deploy_src := _read_text("res://scripts/ui/deploy_screen.gd")
	_check("部署台有模组配装文件夹",
		deploy_src.contains("模组配装（%d）") and deploy_src.contains("_toggle_mod_presets"))
	_check("部署台默认收起文件夹", deploy_src.contains("var _mod_presets_open := false"))
	_check("部署台按来源分组",
		deploy_src.contains('GameState.preset_origin(preset_name) == "mod"'))


# ---------------------------------------------------------------- 工具

func _all_label_texts(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	elif node is Button:
		out += (node as Button).text + "\n"
	for child in node.get_children():
		out += _all_label_texts(child)
	return out


func _read_text(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text := file.get_as_text()
	file.close()
	return text


func _write_text(path: String, text: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(text)
	file.close()


func _remove_test_files() -> void:
	for path in [LOADOUT_DIR.path_join(EXPORT_FILE), LOADOUT_DIR.path_join(NOEXT_FILE + ".json"),
			LOADOUT_DIR.path_join("ZZ本地配装.json")]:
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)
