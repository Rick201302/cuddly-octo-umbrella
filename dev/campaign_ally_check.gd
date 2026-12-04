extends Node3D

## 战役友军行为自检：第 1 章进关后把一名土匪放到玩家正前方，
## 看友军是否会自己开枪打掉他，并确认这笔击杀不结算给玩家。

const MainScene := preload("res://scenes/main.tscn")

var _failures := 0
var _main: Node


func _ready() -> void:
	GameState.skip_save_load = true
	var c = GameState.campaign
	c.completed.clear()
	c.active_chapter = ""
	c.run_active = false
	c.reward_claimed = false
	_check(GameState.start_campaign_chapter("01"), "第 1 章应能开始")
	_main = MainScene.instantiate()
	add_child(_main)
	for i in 40:
		await get_tree().process_frame
	await get_tree().create_timer(0.2).timeout

	var allies := get_tree().get_nodes_in_group("campaign_allies")
	_check(allies.size() == 2, "应有 2 名友军，实际 %d" % allies.size())
	_check(_main.squad != null and _main.squad.enemies.size() > 0, "应有敌人")
	if _main.squad == null or _main.squad.enemies.is_empty():
		_finish()
		return
	var enemy = _main.squad.enemies[0]
	# 只留一个靶子：其余敌人挪远并停 AI，避免它们先被友军打、或把玩家打死。
	for other in _main.squad.enemies:
		if other == enemy:
			continue
		other.set_physics_process(false)
		other.global_position = Vector3(1000.0, 0.0, 1000.0)
	enemy.set_physics_process(false)
	enemy.global_position = _main.player.global_position + Vector3(0.0, 0.15, -9.0)
	var kills_before := int(GameState.kills)
	var credits_before := int(GameState.credits)
	var dead := false
	for i in 160:
		await get_tree().create_timer(0.05).timeout
		if not is_instance_valid(enemy) or bool(enemy.is_dead()):
			dead = true
			break
	print("CAMPAIGNALLY: paused=%s 敌人=%d 玩家=%s" % [str(get_tree().paused), _main.squad.enemies.size(), str(_main.player.global_position)])
	for ally in allies:
		print("CAMPAIGNALLY: 友军 pos=%s 物理=%s 冷却=%.2f 看到=%d 开枪=%d 命中=%d" % [
			str(ally.global_position), str(ally.is_physics_processing()), float(ally.get("_cooldown")),
			int(ally.get("debug_seen")), int(ally.get("debug_shots")), int(ally.get("debug_hits"))])
	_check(dead, "友军应主动开火打掉玩家前方的敌人")
	await get_tree().create_timer(0.5).timeout
	_check(int(GameState.kills) == kills_before, "友军击杀不应计入玩家击杀")
	_check(int(GameState.credits) == credits_before, "友军击杀不应给玩家结算钱")
	_finish()


func _finish() -> void:
	GameState.campaign.end_run()
	print("CAMPAIGNALLY: 失败=%d" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _check(ok: bool, message: String) -> void:
	if ok:
		print("CAMPAIGNALLY: OK  " + message)
	else:
		_failures += 1
		printerr("CAMPAIGNALLY: 失败 " + message)
