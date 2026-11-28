extends Node

## 任务行动视觉检查：任务行动开关、目标光柱、按住 F 提示、撤离区圆盘。
## 用法: godot --path . res://dev/mission_shot.tscn
## 产出 dev/mission_deploy.png / mission_objective.png / mission_hint.png / mission_extraction.png


func _ready() -> void:
	# 截图会读真实存档，部署会扣款：跳过存档，避免把余额和配装写坏。
	GameState.skip_save_load = true
	GameState.mission_op = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy:
		await _capture("res://dev/mission_deploy.png")
		deploy.call("_deploy")
		await get_tree().create_timer(0.8).timeout

	# 关掉敌人物理，避免受击红闪和 AI 走动干扰取景。
	var squad = main.get_node_or_null("Squad")
	if squad:
		for enemy in squad.enemies:
			enemy.set_physics_process(false)

	var player = main.get_node_or_null("Player")
	var director = main.get_node_or_null("MissionDirector")
	if player == null or director == null:
		push_error("MISSION_SHOT: 缺少 Player/MissionDirector")
		get_tree().quit(1)
		return
	var objectives: Array = director.get("objectives")
	if objectives.is_empty():
		push_error("MISSION_SHOT: 任务没有生成目标（mission_op 是否生效）")
		get_tree().quit(1)
		return

	# 1) 远看目标光柱（站 9 米外，光柱与悬浮文字都要认得出）。
	var first: Dictionary = objectives[0]
	var first_pos: Vector3 = first.get("pos", player.global_position)
	_stand_and_look(player, first_pos + Vector3(9.0, 0.0, 9.0), first_pos)
	await get_tree().create_timer(0.6).timeout
	await _capture("res://dev/mission_objective.png")

	# 2) 近看「按住 F」提示：站在交互半径内，找第一个非 auto 目标。
	var hold_index := _first_hold_index(objectives)
	if hold_index >= 0:
		var hold_pos: Vector3 = objectives[hold_index].get("pos", first_pos)
		_stand_and_look(player, hold_pos + Vector3(2.0, 0.0, 2.0), hold_pos)
		await get_tree().create_timer(0.6).timeout
		await _capture("res://dev/mission_hint.png")

	# 3) 撤离区：直接结算必做目标，再站进圈子拍圆盘与倒计时。
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		if bool(obj.get("required", true)):
			director.call("_complete_objective", i)
	await get_tree().create_timer(0.5).timeout
	var zone: Vector3 = director.get("_extraction_pos")
	_stand_and_look(player, zone + Vector3(0.0, 0.0, 6.0), zone)
	await get_tree().create_timer(0.8).timeout
	await _capture("res://dev/mission_extraction.png")

	print("MISSION_SHOT: 完成 target=%s zone=%s" % [str(first_pos), str(zone)])
	get_tree().quit(0)


## 把玩家放到指定位置并让镜头朝向目标点（前向是 -Z）。
func _stand_and_look(player, stand: Vector3, look_at: Vector3) -> void:
	player.set_physics_process(false)
	player.global_position = Vector3(stand.x, maxf(stand.y, look_at.y) + 1.0, stand.z)
	var dir: Vector3 = look_at - player.global_position
	player.rotation.y = atan2(-dir.x, -dir.z)
	if player.get("camera") != null:
		player.camera.rotation.x = 0.0


func _first_hold_index(objectives: Array) -> int:
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		if String(obj.get("mode", "auto")) != "auto":
			return i
	return -1


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("MISSION_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("MISSION_SHOT: %s" % path)
