extends Node

## 一次性自检：PVP 预设模式 —— 内置套、白名单、导入目录、规则裁剪、主机校验。
## 用法: godot --headless --path . res://dev/match_presets_check.tscn
##
## 只在 user://mods/match_presets/ 下写一个临时文件，跑完删掉；
## 规则与配装改动会还原，不会污染玩家的存档。

const MatchPresetsScript := preload("res://scripts/game/match_presets.gd")

const IMPORT_DIR := "user://mods/match_presets"
const TEST_FILE := "zz_match_presets_check.json"

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	MatchPresetsScript.ensure_import_dir()
	_remove_test_file()

	var backup_ids: Array[String] = []
	var backup_keys: Array[String] = []
	for wid in GameState.deployed_weapon_ids:
		backup_ids.append(String(wid))
	for key in GameState.deployed_slot_keys:
		backup_keys.append(String(key))

	_check_builtin()
	_check_pistol_preset()
	_check_sanitize()
	_check_import_dir()
	_check_rules_prune()
	_check_validate_loadout()
	_check_sources()

	_remove_test_file()
	GameState.set_match_rules({})
	GameState.deployed_weapon_ids = backup_ids
	GameState.deployed_slot_keys = backup_keys
	print("MATCHPRESETS: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fail += 1
	print("%s %s" % ["OK " if ok else "失败", label])


func _remove_test_file() -> void:
	var path := IMPORT_DIR.path_join(TEST_FILE)
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))


# ---------------------------------------------------------------- 内置套

func _check_builtin() -> void:
	var all: Array[Dictionary] = MatchPresetsScript.builtin_presets()
	_check("内置预设 6 套", all.size() == 6)
	var seen := {}
	for preset in all:
		seen[String(preset.get("id", ""))] = true
	_check("内置 id 不重复", seen.size() == all.size())
	_check("有标准对局", seen.has("standard"))
	_check("有手枪对局", seen.has("pistol"))
	_check("内置项都标了 builtin", bool(all[0].get("builtin", false)))
	_check("find 能按 id 取回", String(MatchPresetsScript.find("pistol").get("id", "")) == "pistol")
	_check("find 未知 id 返回空", MatchPresetsScript.find("没有这套").is_empty())


func _check_pistol_preset() -> void:
	var preset: Dictionary = MatchPresetsScript.find("pistol")
	var weapons: Array = preset.get("weapons", [])
	_check("手枪对局白名单非空", not weapons.is_empty())
	var all_pistol := true
	for wid in weapons:
		var def: WeaponDef = WeaponDefs.by_id(String(wid))
		if def == null or def.model_style != "pistol":
			all_pistol = false
	_check("白名单里全是手枪", all_pistol)
	_check("放行 p320", MatchPresetsScript.allows_weapon(preset, "p320"))
	_check("挡掉 dmr", not MatchPresetsScript.allows_weapon(preset, "dmr"))
	_check("只允许手枪位", MatchPresetsScript.allows_slot(preset, "sidearm") 			and not MatchPresetsScript.allows_slot(preset, "large1"))
	var light: Dictionary = MatchPresetsScript.find("pistol_light")
	_check("轻装版不允许护具", not MatchPresetsScript.allows_gear(light))
	_check("标准对局不限制枪", MatchPresetsScript.allows_weapon(
			MatchPresetsScript.find("standard"), "dmr"))


func _check_sanitize() -> void:
	_check("缺 id 判非法", MatchPresetsScript.sanitize({"name": "无名"}).is_empty())
	_check("缺 name 判非法", MatchPresetsScript.sanitize({"id": "x"}).is_empty())
	var clean := MatchPresetsScript.sanitize({
		"id": " custom ",
		"name": " 自制 ",
		"weapons": ["p320", "不存在的枪", "p320"],
		"slots": ["sidearm", "bogus", "sidearm"],
	})
	_check("id/name 去空白", String(clean.get("id", "")) == "custom" 			and String(clean.get("name", "")) == "自制")
	var weapons: Array = clean.get("weapons", [])
	_check("非法武器被丢掉且去重", weapons.size() == 1 and weapons[0] == "p320")
	var slots: Array = clean.get("slots", [])
	_check("非法槽位被丢掉", slots.size() == 1 and slots[0] == "sidearm")
	_check("导入项不算内置", not bool(clean.get("builtin", true)))
	_check("没写的开关默认允许", bool(clean.get("allow_gear", false)))


func _check_import_dir() -> void:
	var before := MatchPresetsScript.list_all().size()
	var text := JSON.stringify({
		"presets": [
			{"id": "check_import", "name": "自检导入", "weapons": ["p320"],
				"slots": ["sidearm"], "allow_gear": false},
			{"id": "standard", "name": "想顶掉标准对局"},
		],
	}, "  ")
	var f := FileAccess.open(IMPORT_DIR.path_join(TEST_FILE), FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
	var after := MatchPresetsScript.list_all()
	_check("导入后多一套", after.size() == before + 1)
	var imported := MatchPresetsScript.find("check_import")
	_check("导入项可被 find", not imported.is_empty())
	_check("导入项读到了 allow_gear", not bool(imported.get("allow_gear", true)))
	_check("与内置撞 id 的导入项被跳过", MatchPresetsScript.find("standard").get("builtin", false))
	_remove_test_file()
	_check("删文件后恢复原样", MatchPresetsScript.list_all().size() == before)


func _check_rules_prune() -> void:
	# 先摆一套会被裁掉的配装：一把步枪在主武器位 + 一把手枪。
	var ids: Array[String] = ["dmr", "p320"]
	var keys: Array[String] = ["large1", "sidearm"]
	GameState.deployed_weapon_ids = ids
	GameState.deployed_slot_keys = keys
	GameState.attachments_by_weapon["dmr"] = {"optic": "scope4x"}
	GameState.set_match_rules({
		"id": "pistol", "weapons": ["p320"], "slots": ["sidearm"],
		"allow_gear": false, "allow_throwables": false, "allow_medical": false,
	})
	var expect_ids: Array[String] = ["p320"]
	var expect_keys: Array[String] = ["sidearm"]
	_check("步枪被裁掉", GameState.deployed_weapon_ids == expect_ids)
	_check("对的槽位保留", GameState.deployed_slot_keys == expect_keys)
	_check("被裁的枪配件一起清掉", not GameState.attachments_by_weapon.has("dmr"))
	_check("轻装对局脱掉防弹衣", GameState.player_loadout.carrier_id == "carrier_none")
	_check("轻装对局脱掉头盔", GameState.player_loadout.helmet_id == "helmet_none")
	_check("轻装对局脱掉胸挂", GameState.player_loadout.rig_id == "rig_none")
	var throwables_left := 0
	for id in GameState.THROWABLE_IDS:
		throwables_left += int(GameState.deployed_throwables.get(id, 0))
	_check("投掷物归零", throwables_left == 0)
	var medical_left := 0
	for id in GameState.MEDICAL_IDS:
		medical_left += int(GameState.deployed_medical.get(id, 0))
	_check("医疗归零", medical_left == 0)
	_check("规则下 p320 放行", GameState.match_weapon_allowed("p320"))
	_check("规则下 dmr 不许", not GameState.match_weapon_allowed("dmr"))
	_check("规则下 large1 不许", not GameState.match_slot_allowed("large1"))
	GameState.set_match_rules({})
	_check("清空规则后不限制", GameState.match_weapon_allowed("dmr") 			and GameState.match_slot_allowed("large1") and GameState.match_gear_allowed())


func _check_validate_loadout() -> void:
	GameState.set_match_rules({"id": "pistol", "weapons": ["p320"], "slots": ["sidearm"]})
	_check("主机拒绝白名单外的枪", Net.validate_loadout(["dmr"], ["large1"], {}).is_empty())
	_check("主机拒绝非法槽位", Net.validate_loadout(["p320"], ["large1"], {}).is_empty())
	var ok := Net.validate_loadout(["p320"], ["sidearm"], {})
	_check("主机放行合规提交", not ok.is_empty())
	GameState.set_match_rules({})
	_check("无常规则时主机放行步枪", not Net.validate_loadout(["dmr"], ["large1"], {}).is_empty())


func _check_sources() -> void:
	var deploy_src := FileAccess.get_file_as_string("res://scripts/ui/deploy_screen.gd")
	_check("部署台有预设分区", deploy_src.contains("func _build_match_preset_section("))
	_check("预设分区只对 PVP 生效", deploy_src.contains("if not _is_pvp():\n\t\treturn"))
	_check("部署台有切预设处理器", deploy_src.contains("func _on_match_preset("))
	_check("部署台按规则裁剪配装", deploy_src.contains("func _sanitize_loadout_for_rules("))
	_check("部署台订阅规则变化", deploy_src.contains("Net.rules_changed"))
	var round_src := FileAccess.get_file_as_string("res://scripts/ui/round_result.gd")
	_check("局间换枪也按规则过滤", round_src.contains("GameState.match_weapon_allowed(def.id)"))
	var net_src := FileAccess.get_file_as_string("res://scripts/net/net_manager.gd")
	_check("网络层有规则同步 RPC", net_src.contains("func _recv_world_rules("))
	_check("主机校验用规则", net_src.contains("if not GameState.match_weapon_allowed(wid):"))
	_check("世界同步夹带规则", net_src.contains("world_target_wins, world_rules"))
	var main_src := FileAccess.get_file_as_string("res://scripts/main.gd")
	_check("死亡竞赛不显示预设（主线不注入）", not main_src.contains("match_preset"))
