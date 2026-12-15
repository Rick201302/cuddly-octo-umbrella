extends Node3D

## 战役实机接线自检：真正实例化 main.tscn，检查部署分支、任务强制计划、
## 固定配装、第 4 章额外敌人是否都接上。只跑 headless，不写存档。

const MainScene := preload("res://scenes/main.tscn")

var _failures := 0

func _ready() -> void:
	GameState.skip_save_load = true
	_reset_campaign()

	# 第 1 章：6 名土匪、清剿 + 情报、无额外敌人。
	var main1 := await _launch("01")
	if main1 != null:
		var ch1: Dictionary = GameState.campaign_chapter()
		_check(main1.squad != null and main1.squad.enemies.size() == 6,
			"第 1 章应生成 6 名敌人，实际 %d" % (0 if main1.squad == null else main1.squad.enemies.size()))
		_check(main1.mission_director != null and main1.mission_director.state != 0,
			"第 1 章任务应已启动")
		_check(main1._campaign_tutorial != null, "第 1 章应挂上教学提示")
		_check(get_tree().get_nodes_in_group("campaign_allies").size() == 2,
			"第 1 章应有 2 名友军，实际 %d" % get_tree().get_nodes_in_group("campaign_allies").size())
		var kinds1 := _objective_kinds(main1)
		_check(kinds1.size() == 2 and kinds1[0] == "clear_area" and kinds1[1] == "intel",
			"第 1 章目标顺序 %s（应为 clear_area,intel）" % str(kinds1))
		_check(main1.mission_director._forced_extraction, "第 1 章应要求撤离")
		_check(String(ch1.get("name", "")) == "入城", "第 1 章名称 %s（应为 入城）" % String(ch1.get("name", "")))
		main1.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame

	# 第 4 章：Boss 精确编制 4 人 + 14 名塔利班 = 18；无撤离。
	GameState.campaign.completed = ["01", "02", "03"] as Array[String]
	var main4 := await _launch("04")
	if main4 != null:
		_check(main4.squad != null and main4.squad.enemies.size() == 18,
			"第 4 章应有 18 名敌人，实际 %d" % (0 if main4.squad == null else main4.squad.enemies.size()))
		var kinds4 := _objective_kinds(main4)
		_check(kinds4.size() == 1 and kinds4[0] == "assassinate",
			"第 4 章目标应为定点清除，实际 %s" % str(kinds4))
		_check(not main4.mission_director._forced_extraction, "第 4 章不应要求撤离")
		var boss_count := 0
		for enemy in main4.squad.enemies:
			if String(enemy.kind) == "boss":
				boss_count += 1
		_check(boss_count == 1, "第 4 章应只有 1 个 Boss，实际 %d" % boss_count)
		_check(main4.mission_director.state != 0, "第 4 章任务应已启动")
		main4.queue_free()

	GameState.campaign.end_run()
	print("CAMPAIGNFLOW: 失败=%d" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _launch(id: String) -> Node:
	_check(GameState.start_campaign_chapter(id), "第 %s 章应能开始" % id)
	var main := MainScene.instantiate()
	add_child(main)
	# 冷启动第一次要等导航烘焙 + Squad.activate + 任务 start，固定 40 帧不够；
	# 轮询到敌人上齐、任务已启动为止（最多 15 秒）。
	var deadline := Time.get_ticks_msec() + 15000
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		var ready_squad: bool = main.squad != null and main.squad.enemies.size() > 0
		var ready_director: bool = main.mission_director != null and main.mission_director.state != 0
		if ready_squad and ready_director:
			break
	await get_tree().create_timer(0.2).timeout
	return main


func _objective_kinds(main: Node) -> Array[String]:
	var out: Array[String] = []
	if main.mission_director == null:
		return out
	for raw in main.mission_director.objectives:
		out.append(String((raw as Dictionary).get("kind", "")))
	return out


func _reset_campaign() -> void:
	var c = GameState.campaign
	c.completed.clear()
	c.active_chapter = ""
	c.run_active = false
	c.reward_claimed = false


func _check(ok: bool, message: String) -> void:
	if ok:
		print("CAMPAIGNFLOW: OK  " + message)
	else:
		_failures += 1
		printerr("CAMPAIGNFLOW: 失败 " + message)
