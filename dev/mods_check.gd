extends Node

## 一次性自检：主菜单「模组」页 —— 目录约定、配装文件扫描、导入去重、格式识别。
## 用法: godot --headless --path . res://dev/mods_check.tscn
##
## 会往 user://mods/loadouts/ 里临时写两个文件，跑完删掉；
## user://loadout_presets.json 先备份再还原，不会动玩家真的配装。

const ModsPageScript := preload("res://scripts/ui/mods_page.gd")

const LOADOUT_DIR := "user://mods/loadouts"
const MODS_DIR := "user://mods"

const GOOD_FILE := "zz_mods_check_good.json"
const BAD_FILE := "zz_mods_check_bad.json"
const NOT_JSON := "zz_mods_check_note.txt"

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	# headless 下 GameState 把配装写到 *_test.json，备份/还原要跟着用同一个文件，
	# 否则会漏掉自己写进去的测试配装（踩过一次：测试名残留在测试文件里导致重名）。
	var presets_path := "user://loadout_presets_test.json" \
			if DisplayServer.get_name() == "headless" else "user://loadout_presets.json"
	var backup := _read_text(presets_path)
	_remove_test_files()
	DirAccess.make_dir_recursive_absolute(LOADOUT_DIR)

	var page := ModsPageScript.new()
	page.setup(Callable())
	add_child(page)

	_check_dirs(page)
	_check_file_scan(page)
	_check_import(page)
	_check_entries_of(page)

	_remove_test_files()
	page.queue_free()
	if backup == "":
		DirAccess.remove_absolute(presets_path)
	else:
		_write_text(presets_path, backup)
	print("MODS: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fail += 1
	print("%s %s" % ["OK " if ok else "失败", label])


# ---------------------------------------------------------------- 目录

func _check_dirs(page: Node) -> void:
	_check("模组文件夹已建好", DirAccess.dir_exists_absolute(MODS_DIR))
	_check("配装文件夹已建好", DirAccess.dir_exists_absolute(LOADOUT_DIR))
	# 页面上不留解释性文字：路径、操作说明、空列表提示都不该有。
	var texts := _all_label_texts(page)
	_check("页面上没有解释性文字",
			not ("文件夹" in texts) and not ("配装导入" in texts)
			and not ("打开文件夹，把" in texts) and not ("刷新列表」再导入" in texts)
			and not ("user://" in texts))


## 把整页所有 Label 的文字拼起来，供上面那条断言用。
func _all_label_texts(node: Node) -> String:
	var out := ""
	for child in node.get_children():
		if child is Label:
			out += String((child as Label).text) + "\n"
		out += _all_label_texts(child)
	return out


func _check_file_scan(page: Node) -> void:
	_write_text(LOADOUT_DIR.path_join(GOOD_FILE), JSON.stringify(_good_entry("扫描用配装")))
	_write_text(LOADOUT_DIR.path_join(NOT_JSON), "this is not a loadout")
	page.call("_refresh")
	var files: Array = page.call("_list_loadout_files")
	_check("列表里出现刚写的 .json", GOOD_FILE in files)
	_check("列表不收录非 .json 文件", not (NOT_JSON in files))
	_check("每个文件一行", _row_count(page) == files.size())


func _row_count(page: Node) -> int:
	var box: VBoxContainer = page.get("_list_box")
	return box.get_child_count()


# ---------------------------------------------------------------- 导入

func _check_import(page: Node) -> void:
	var before := GameState.list_loadout_presets().size()
	var weapons_before := GameState.deployed_weapon_ids.duplicate(true)

	var entry := _good_entry("模组测试配装")
	var first := GameState.import_loadout_preset(entry)
	_check("导入成功返回配装名", first == "模组测试配装")
	_check("配装列表多了一套", GameState.list_loadout_presets().size() == before + 1)
	_check("列表里能看到新配装", "模组测试配装" in GameState.list_loadout_presets())
	_check("导入不碰当前手上这套配装",
			GameState.deployed_weapon_ids == weapons_before)

	var second := GameState.import_loadout_preset(entry)
	_check("重名导入自动加后缀", second == "模组测试配装 (2)")
	var third := GameState.import_loadout_preset(entry)
	_check("第三次导入继续递增", third == "模组测试配装 (3)")

	# 内置配装名被占用：导入同名文件必须改名，不能盖掉内置那套。
	var builtin_name := String(GameState.BUILTIN_LOADOUT_PRESETS[0].get("name", ""))
	var clash := GameState.import_loadout_preset(_good_entry(builtin_name))
	_check("内置名冲突时改名保存",
			clash != builtin_name and clash.begins_with(builtin_name))
	_check("内置配装没被覆盖",
			not GameState.load_loadout_preset(builtin_name).is_empty())

	# 只认 weapons 是字典的条目。
	_check("没有 weapons 的条目被拒绝",
			GameState.import_loadout_preset({"name": "坏配装"}) == "")
	_check("weapons 不是字典也被拒绝",
			GameState.import_loadout_preset({"name": "坏配装", "weapons": []}) == "")
	_check("空名字会补默认名",
			GameState.import_loadout_preset(_good_entry("")).begins_with("导入配装"))

	# 页面上的「导入」按钮走同一条路，顺带验证状态行。
	_write_text(LOADOUT_DIR.path_join(GOOD_FILE),
			JSON.stringify({"presets": [_good_entry("文件里的甲"), _good_entry("文件里的乙")]}))
	page.call("_import_file", GOOD_FILE)
	var status: String = page.get("_status").text
	_check("文件里的两套都导入了", "导入 2 套" in status)
	_check("状态行报出配装名",
			"文件里的甲" in status and "文件里的乙" in status)

	_write_text(LOADOUT_DIR.path_join(BAD_FILE), JSON.stringify({"name": "空壳"}))
	page.call("_import_file", BAD_FILE)
	_check("非配装文件给出错误提示",
			"不是有效的配装文件" in String(page.get("_status").text))


# ---------------------------------------------------------------- 格式

func _check_entries_of(page: Node) -> void:
	var single: Array = page.call("_entries_of", _good_entry("单套"))
	_check("单个配装对象识别 1 套", single.size() == 1)
	var wrapped: Array = page.call("_entries_of",
			{"presets": [_good_entry("甲"), _good_entry("乙")]})
	_check("presets 包装识别 2 套", wrapped.size() == 2)
	var array_form: Array = page.call("_entries_of",
			[_good_entry("甲"), _good_entry("乙"), _good_entry("丙")])
	_check("数组形式识别 3 套", array_form.size() == 3)
	var mixed: Array = page.call("_entries_of",
			[_good_entry("甲"), {"no_weapons": true}, 42])
	_check("数组里的坏条目被跳过", mixed.size() == 1)
	var junk: Array = page.call("_entries_of", "not a loadout")
	_check("字符串输入不算配装", junk.is_empty())


# ---------------------------------------------------------------- 工具

## 一套最小可用配装：import_loadout_preset 只校验 weapons，其余交给读取方兜。
func _good_entry(preset_name: String) -> Dictionary:
	return {
		"name": preset_name,
		"weapons": {"primary": "ar15", "secondary": "", "sidearm": "pistol"},
		"rig": "rig_light",
		"plate": "plate_ceramic",
	}


func _remove_test_files() -> void:
	for file_name in [GOOD_FILE, BAD_FILE, NOT_JSON]:
		var path := LOADOUT_DIR.path_join(file_name)
		if FileAccess.file_exists(path):
			DirAccess.remove_absolute(path)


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
