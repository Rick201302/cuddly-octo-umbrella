extends Node3D

## 战役数据层自检：章节顺序、固定参数、配装、奖励一次性、任务强制计划。
## 不加载 main.tscn，也不写 user:// 存档。

const MissionDirectorScript := preload("res://scripts/game/mission_director.gd")
const CampaignTutorialScript := preload("res://scripts/game/campaign_tutorial.gd")

class StubHud extends Node:
	var shown: Array[String] = []

	func show_banner(text: String, _duration := 0.0) -> void:
		shown.append(text)

var _failures := 0
var _old_skip := false

func _ready() -> void:
	_old_skip = GameState.skip_save_load
	GameState.skip_save_load = true
	_reset_campaign()

	var campaign = GameState.campaign
	_check(campaign.CHAPTERS.size() == 4, "章节数应为 4，实际 %d" % campaign.CHAPTERS.size())
	_check(campaign.chapter_at(0).get("id", "") == "01", "第一章应为 01")
	_check(campaign.chapter_at(3).get("name", "") == "清算", "第四章应为清算")
	_check(campaign.is_unlocked("01"), "第一章默认解锁")
	_check(not campaign.is_unlocked("02"), "第二章默认锁定")

	# 第 1 章：固定地图/时段/派系/人数/配装。
	_check(GameState.start_campaign_chapter("01"), "第 1 章应能开始")
	_check(GameState.campaign_active(), "战役应处于激活状态")
	_check(GameState.map_id == "ruined", "第 1 章地图应为废墟街区")
	_check(GameState.map_size == "small", "第 1 章地图尺寸应为小")
	_check(GameState.faction_id == "bandit", "第 1 章派系应为土匪")
	_check(GameState.enemy_count_override == 6, "第 1 章敌人应为 6")
	_check(GameState.mission_op and not GameState.boss_wars, "第 1 章应开任务、非 Boss 战")
	_check(GameState.deployment_cost() == 0, "战役部署费应为 0")
	_check(GameState.weapon_available("ar15"), "战役内 M4A1 应可用")
	_check(GameState.weapon_available("m110"), "战役内未解锁武器也应放行")
	_check(GameState.equipped_device == "" and GameState.optic_device == "", "非第 2 章不应装备夜视仪")
	var ids: Array[String] = GameState.campaign_loadout_ids()
	_check(ids.size() == 2 and ids[0] == "ar15" and ids[1] == "pistol", "第 1 章武器应为 M4A1 + M9，实际 %s" % str(ids))
	_check(GameState.player_loadout.carrier_id == "carrier_light", "第 1 章载体应为轻量携板背心")
	_check(GameState.player_loadout.plate_material == "composite", "第 1 章插板应为复合")
	_check(GameState.player_loadout.plate_level == 2, "第 1 章插板应为 II 级")
	_check(GameState.player_loadout.helmet_id == "helmet_ssh68", "第 1 章头盔应为 SSh-68")
	_check(int(GameState.deployed_medical.get("medkit", 0)) == 1, "第 1 章医疗包应为 1")
	_check(int(GameState.deployed_throwables.get("smoke", 0)) == 1, "第 1 章烟雾弹应为 1")

	# 第 2 章锁着；通关第 1 章后才开，且前三章不发钱。
	var credits_before: int = int(GameState.credits)
	var points_before: int = int(GameState.profile.points)
	_check(not GameState.start_campaign_chapter("02"), "第 2 章通关前不应能开始")
	var first := GameState.complete_campaign_chapter()
	_check(bool(first.get("first_clear", false)), "第 1 章应记为首通")
	_check(not bool(first.get("all_clear", false)), "第 1 章不应触发全通")
	_check(int(first.get("credits", 0)) == 0, "第 1 章不应单独发钱")
	_check(GameState.credits == credits_before, "第 1 章不应改动余额")
	_check(GameState.profile.points == points_before, "第 1 章不应改动技能点")
	_check(GameState.campaign.is_unlocked("02"), "第 1 章通关后第 2 章应解锁")

	# 第 2 章：夜战 + 标准夜视仪。
	_check(GameState.start_campaign_chapter("02"), "第 2 章应能开始")
	_check(GameState.map_size == "large" and GameState.night_mode, "第 2 章应是大图夜战")
	_check(GameState.faction_id == "irregular" and GameState.enemy_count_override == 16, "第 2 章应为非正规军 16 人")
	_check(GameState.device_owned("nvg_standard"), "第 2 章应放行标准夜视仪")
	_check(GameState.weapon_available("smg"), "第 2 章应放行 MP5A3")
	_check(GameState.equipped_device == "nvg_standard", "第 2 章应默认装备夜视仪")
	GameState.complete_campaign_chapter()

	# 第 3 章：临城街区、营救 + 防守。
	_check(GameState.start_campaign_chapter("03"), "第 3 章应能开始")
	_check(GameState.map_id == "district" and GameState.map_size == "medium", "第 3 章应为临城街区·中")
	_check(GameState.faction_id == "taliban" and GameState.enemy_count_override == 10, "第 3 章应为塔利班 10 人")
	_check(GameState.player_loadout.carrier_id == "carrier_assault", "第 3 章载体应为突击背心")
	GameState.complete_campaign_chapter()

	# 第 4 章：长街 + Boss + 额外 14 人；无撤离；M110 4 倍。
	_check(GameState.start_campaign_chapter("04"), "第 4 章应能开始")
	_check(GameState.map_id == "longstreet" and GameState.map_size == "large", "第 4 章应为远郊长街")
	_check(GameState.faction_id == "boss_squad" and GameState.enemy_count_override < 0, "第 4 章应保留 Boss 精确编制")
	_check(int(GameState.campaign_chapter().get("extra_count", 0)) == 14, "第 4 章应额外 14 人")
	_check(GameState.boss_wars, "第 4 章应开 Boss 战")
	_check(not bool(GameState.campaign_chapter().get("extraction", true)), "第 4 章不应要求撤离")
	_check(GameState.player_loadout.carrier_id == "carrier_heavy", "第 4 章载体应为重型背心")
	_check(GameState.player_loadout.helmet_id == "helmet_altyn", "第 4 章头盔应为 Altyn")
	_check(GameState.player_loadout.mask_id == "mask_altyn", "第 4 章面罩应为 Altyn")
	var atts: Dictionary = GameState.attachments_by_weapon.get("m110", {})
	_check(String(atts.get("optic", "")) == "scope4x", "第 4 章 M110 应装 4 倍镜")
	_check(GameState.weapon_available("m110"), "第 4 章应放行 M110")

	# 四章全通：一次性 +5 技能点 / ¥10000。
	credits_before = GameState.credits
	points_before = GameState.profile.points
	var final := GameState.complete_campaign_chapter()
	_check(bool(final.get("all_clear", false)), "第 4 章应触发全通")
	_check(int(final.get("points", 0)) == 5, "全通应发 5 技能点")
	_check(int(final.get("credits", 0)) == 10000, "全通应发 ¥10000")
	_check(GameState.profile.points == points_before + 5, "技能点应直接加到 profile.points")
	_check(GameState.credits == credits_before + 10000, "资金应直接加到 credits")
	_check(not GameState.campaign_active(), "结算后战役应结束")

	# 重玩：允许进关，但不再发任何奖励。
	_check(GameState.start_campaign_chapter("04"), "已通关章节应可重玩")
	credits_before = GameState.credits
	points_before = GameState.profile.points
	var replay := GameState.complete_campaign_chapter()
	_check(not bool(replay.get("first_clear", false)), "重玩不应算首通")
	_check(int(replay.get("points", 0)) == 0 and int(replay.get("credits", 0)) == 0, "重玩不应发奖")
	_check(GameState.credits == credits_before and GameState.profile.points == points_before, "重玩不应改动余额/技能点")

	# 任务导演强制计划：目标顺序固定，可关闭撤离。
	var director := MissionDirectorScript.new()
	director.set_forced_plan(["clear_area", "intel"] as Array[String], "第 01 章 入城", true)
	var plan: Dictionary = director._build_plan()
	var kinds: Array[String] = []
	for raw in plan.get("objectives", []):
		kinds.append(String((raw as Dictionary).get("kind", "")))
	_check(kinds.size() == 2 and kinds[0] == "clear_area" and kinds[1] == "intel", "强制计划应保持目标顺序，实际 %s" % str(kinds))
	_check(int(plan.get("required_count", 0)) == 2, "强制计划应有 2 个必做目标")
	director.set_forced_plan(["assassinate"] as Array[String], "第 04 章 清算", false)
	var plan2: Dictionary = director._build_plan()
	_check(int(plan2.get("required_count", 0)) == 1, "第 4 章应只有 1 个必做目标")
	director.free()

	# 教学：按 at 秒逐条弹一次。
	var hud := StubHud.new()
	add_child(hud)
	var tutorial := CampaignTutorialScript.new()
	add_child(tutorial)
	tutorial.setup(hud, [
		{"at": 1.0, "text": "提示 A"},
		{"at": 3.0, "text": "提示 B"},
	])
	tutorial._process(1.1)
	tutorial._process(2.0)
	tutorial._process(10.0)
	_check(hud.shown.size() == 2, "教学应只弹 2 条，实际 %d" % hud.shown.size())
	_check(hud.shown[0] == "提示 A" and hud.shown[1] == "提示 B", "教学文本或顺序不对")
	tutorial.stop()
	tutorial.free()
	hud.free()

	GameState.skip_save_load = _old_skip
	print("CAMPAIGN: 失败=%d" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _reset_campaign() -> void:
	var c = GameState.campaign
	c.completed.clear()
	c.active_chapter = ""
	c.run_active = false
	c.reward_claimed = false


func _check(ok: bool, message: String) -> void:
	if ok:
		print("CAMPAIGN: OK  " + message)
	else:
		_failures += 1
		printerr("CAMPAIGN: 失败 " + message)
