extends Node

## 任务目标原型探针：强制让本局抽到破坏类目标，走到目标旁、拿到 C4、按 F 启动接线 QTE，
## 沿途截三张图（目标外观 / 装备箱 / QTE 面板）。
## 用法: godot --path . res://dev/qte_shot.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(1.5).timeout

	GameState.mission_op = true
	var director = main.get_node_or_null("MissionDirector")
	if director == null:
		push_error("QTE: 场景里没有 MissionDirector")
		get_tree().quit(1)
		return

	# 把敌人挪走：目标 18 米内有活敌时不许交互（清场前置），探针要的是静态画面。
	# 必须在 start() 之后再挪一次——守军是任务开始时才生成的。
	var squad = main.get_node_or_null("Squad")
	_clear_guards(squad)

	director.call("start")
	await get_tree().create_timer(0.6).timeout
	_clear_guards(squad)

	var objs: Array = director.get("objectives")
	var idx := -1
	for i in objs.size():
		if not (objs[i] is Dictionary):
			continue
		var k := String((objs[i] as Dictionary).get("kind", ""))
		if k in ["destroy", "sabotage", "sabotage_grid", "destroy_radio"]:
			idx = i
			break
	if idx < 0:
		print("QTE: 本局没抽到破坏类目标（洗牌随机），跳过")
		get_tree().quit(0)
		return

	var obj: Dictionary = objs[idx]
	var pos: Vector3 = obj.get("pos", Vector3.ZERO)
	var player: Node3D = main.get_node("Player") as Node3D
	# 站到目标西侧 2.2 米、面向目标。
	player.global_position = pos + Vector3(2.2, 0.15, 0.0)
	var dir: Vector3 = pos - player.global_position
	player.rotation.y = atan2(-dir.x, -dir.z)
	player.set("_pitch", -0.1)
	await get_tree().create_timer(0.5).timeout
	await _capture("res://dev/target_prop.png")

	# 装备箱（需要道具的目标旁边必然有一个）：把玩家放到它旁边并转向它。
	var caches: Array = director.get("_caches")
	if not caches.is_empty():
		var cache_pos: Vector3 = (caches[0] as Dictionary).get("pos", Vector3.ZERO)
		# 站到箱子外 3.5 米平视它：贴脸会因为近裁剪面只看到一片墙/地。
		player.global_position = cache_pos + Vector3(0.0, 0.15, 3.5)
		var cdir: Vector3 = cache_pos - player.global_position
		player.rotation.y = atan2(-cdir.x, -cdir.z)
		player.set("_pitch", 0.02)
		await get_tree().create_timer(0.4).timeout
		await _capture("res://dev/target_cache.png")
		player.global_position = pos + Vector3(2.2, 0.15, 0.0)
		player.rotation.y = atan2(-dir.x, -dir.z)
		player.set("_pitch", -0.1)

	# 拿 C4（正常流程是走过去自动拾取，这里直接给，省一步跑图）。
	GameState.add_mission_item("c4_charge", 1)
	await get_tree().create_timer(0.3).timeout

	# 按 F 启动接线 QTE。
	# 注意：just_pressed 的有效窗口只有"按下后的那一帧"，而探针的协程恢复晚于
	# MissionDirector 的 _process，所以这里直接驱动一帧任务逻辑，不靠时序赌。
	Input.action_press("interact")
	director.call("_update_hold_objective", 0.016)
	Input.action_release("interact")
	await get_tree().create_timer(0.4).timeout
	var qte = director.get("_qte")
	if qte != null and qte.call("is_running"):
		print("QTE: 接线小游戏已启动")
	else:
		push_error("QTE: 按下 F 后小游戏没有启动")
	await _capture("res://dev/qte_panel.png")

	get_tree().quit(0)


func _clear_guards(squad) -> void:
	if squad == null:
		return
	for e in squad.enemies:
		if is_instance_valid(e):
			e.global_position = Vector3(500.0, 0.0, 500.0)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("QTE: 保存失败 %s" % path)
	else:
		print("QTE: %s" % path)
