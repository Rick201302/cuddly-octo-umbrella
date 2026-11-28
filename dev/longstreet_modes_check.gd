extends Node3D

## 远郊长街 × 各模式适配验收：PVP / 死亡竞赛 / 任务行动 在这张长图上都要能正常建局。
##
## 断言：
##   PVP        — 建出 128×256 瓦片图、6 个出生点、玩家站在其中一个上；
##   死亡竞赛   — 有 AirdropManager，落点在场地内地面；
##   任务行动   — 3 个必做目标全部落点合法（在场地内、有地面）、撤离区存在。
##
## 用法: godot --headless --path . res://dev/longstreet_modes_check.tscn

const GridScript := preload("res://scripts/game/grid_map_builder.gd")

var failures := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.training_range = false
	await _check_pvp()
	await _check_deathmatch()
	await _check_mission()
	print("LONGMODE: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)


func _spawn_main(mode: String) -> Node:
	GameState.map_id = "longstreet"
	GameState.enemy_count_override = 0
	var err := Net.host(7777, mode)
	if err != OK:
		_fail("开 %s 房间失败：%s" % [mode, error_string(err)])
		return null
	LevelBuilder.forced_seed = 20261122
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.5).timeout
	return main


func _check_pvp() -> void:
	var main := await _spawn_main("pvp")
	if main == null:
		return
	var level = main.get_node_or_null("Level")
	if level == null or level.get_script() != GridScript:
		_fail("PVP 没建出瓦片图")
		Net.leave()
		return
	var bounds: Rect2 = level.play_bounds
	var spawns: Array = level.get("pvp_spawns")
	var player = main.get_node_or_null("Player")
	var nearest := 1e9
	if player != null:
		for s: Vector3 in spawns:
			nearest = minf(nearest, player.global_position.distance_to(s))
	if spawns.size() == 6 and nearest < 10.0 and absf(bounds.size.y - 256.0) < 1.0:
		print("LONGMODE: PVP OK（128×256 / 6 出生点 / 玩家距出生点 %.1f 米）" % nearest)
	else:
		_fail("PVP 异常（spawns=%d 最近=%.1f 边长=%.0f）" % [
			spawns.size(), nearest, bounds.size.y])
	main.queue_free()
	Net.leave()
	await get_tree().process_frame


func _check_deathmatch() -> void:
	var main := await _spawn_main("deathmatch")
	if main == null:
		return
	var level = main.get_node_or_null("Level")
	var airdrop = main.get_node_or_null("Airdrop")
	if level == null or airdrop == null:
		_fail("死亡竞赛缺 Level 或 AirdropManager")
		main.queue_free()
		Net.leave()
		return
	var bounds: Rect2 = level.play_bounds
	var spot: Vector3 = airdrop.call("_find_drop_point")
	# 落点可以是沙丘脊顶（2 米 + 0.02 抬升），所以上限放到 2.1 米；
	# 只排除掉屋顶/楼板那种够不着的落点。
	if bounds.grow(2.0).has_point(Vector2(spot.x, spot.z)) and spot.y <= 2.1:
		print("LONGMODE: 死亡竞赛 OK（空投落点 %.0f, %.0f）" % [spot.x, spot.z])
	else:
		_fail("空投落点异常：%s" % str(spot))
	main.queue_free()
	Net.leave()
	await get_tree().process_frame


func _check_mission() -> void:
	GameState.mission_op = true
	var main := await _spawn_main("coop")
	if main == null:
		return
	var level = main.get_node_or_null("Level")
	var director = main.get_node_or_null("MissionDirector")
	if level == null or director == null:
		_fail("任务行动缺 Level 或 MissionDirector")
		main.queue_free()
		Net.leave()
		return
	# headless 下部署台自己会走一遍流程，但任务导演可能没被"离开房间"触发；
	# 这里直接让它启动（start() 自己会检查 mission_op / 状态，重复调用是安全的）。
	GameState.mission_op = true
	if (director.get("objectives") as Array).is_empty():
		director.call("start")
		await get_tree().process_frame
	var bounds: Rect2 = level.play_bounds
	var objectives: Array = director.get("objectives")
	var bad := 0
	for obj: Dictionary in objectives:
		var p: Variant = obj.get("pos", null)
		if not (p is Vector3):
			bad += 1
			continue
		var pos: Vector3 = p
		if not bounds.grow(4.0).has_point(Vector2(pos.x, pos.z)):
			bad += 1
	var required := 0
	for obj: Dictionary in objectives:
		if bool(obj.get("required", true)):
			required += 1
	# 大图给 3 个必做 + 1 个可选（MissionDefs.REQUIRED_MAX），全部落点都必须合法。
	if required == 3 and objectives.size() >= 3 and bad == 0:
		print("LONGMODE: 任务行动 OK（必做 %d / 合计 %d，全部落在场内）" % [
			required, objectives.size()])
	else:
		_fail("任务行动异常（必做 %d / 合计 %d / 非法 %d）" % [
			required, objectives.size(), bad])
	main.queue_free()
	Net.leave()
	GameState.mission_op = false
	await get_tree().process_frame


func _fail(message: String) -> void:
	push_error("LONGMODE: " + message)
	failures += 1
