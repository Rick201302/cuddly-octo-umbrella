extends Node

## 光影 A/B 截图：固定 seed + 固定机位，白天四张（街道/楼外/室内/天空）+ 夜间一张，并打印帧率。
## 用法: godot --path . --log-file dev\light_shot.log res://dev/light_shot.tscn
## 改 Environment / DirectionalLight3D 参数后跑一遍，对比 dev/light_*.png 判断明暗面和影子是否还成立。


func _ready() -> void:
	# 关垂直同步，否则帧率被刷新率锁死（本机 50Hz），测不出真实开销。
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	LevelBuilder.forced_seed = 424242
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.2).timeout

	var squad = main.get_node_or_null("Squad")
	if squad != null:
		for e in squad.enemies:
			if is_instance_valid(e):
				e.set_physics_process(false)
				e.set_process(false)

	var player = main.get_node_or_null("Player")
	var level = main.get("level")
	if player == null or level == null:
		push_error("LIGHT_SHOT: 没有拿到 Player / Level")
		get_tree().quit(1)
		return

	# 街道：站在主街上平视，能同时看到天空、楼体投影和地面反射亮度。
	player.global_position = Vector3(0.0, 0.25, 40.0)
	player.rotation.y = 0.0
	player.set("_pitch", -0.05)
	await get_tree().create_timer(1.0).timeout
	await _capture("res://dev/light_day_street.png")

	# 楼外：固定 seed 下第 0 栋楼位置稳定，看墙面明暗面和投影。
	if not level.buildings.is_empty():
		var b: Dictionary = level.buildings[0]
		var c: Vector3 = b["center"]
		player.global_position = Vector3(c.x + 4.0, 0.25, c.z + 22.0)
		player.rotation.y = 0.0
		player.set("_pitch", 0.08)
		await get_tree().create_timer(0.9).timeout
		await _capture("res://dev/light_day_building.png")

		# 室内：顶灯光池、窗光斑和墙角接触阴影是否自然。
		var s: Vector2 = b["size"]
		player.global_position = Vector3(c.x - s.x * 0.25, 0.25, c.z + s.y * 0.25)
		player.rotation.y = 0.8
		player.set("_pitch", -0.05)
		await get_tree().create_timer(0.9).timeout
		await _capture("res://dev/light_day_indoor.png")

	# 抬头看天：确认天空渐变、太阳盘和太阳角径（软影）。
	if level.buildings.size() > 1:
		var b2: Dictionary = level.buildings[1]
		var c2: Vector3 = b2["center"]
		player.global_position = Vector3(c2.x, 0.25, c2.z + 18.0)
		player.rotation.y = 2.4
		player.set("_pitch", 0.55)
		await get_tree().create_timer(0.9).timeout
		await _capture("res://dev/light_day_sky.png")

	# 帧率：先跑 2 秒预热再采样，避免把首帧的着色器编译算进去。
	await get_tree().create_timer(2.0).timeout
	var fps_sum := 0.0
	var fps_min := 9999.0
	for i in 60:
		await get_tree().process_frame
		var f := Engine.get_frames_per_second()
		fps_sum += f
		fps_min = min(fps_min, f)
	print("LIGHT_SHOT: fps avg=%.1f min=%.1f" % [fps_sum / 60.0, fps_min])

	# 夜间：夜战街道，确认月光、路灯和天空亮度的关系。
	GameState.set_time_mode("night")
	main.apply_time_of_day()
	player.global_position = Vector3(0.0, 0.25, 40.0)
	player.rotation.y = 0.0
	player.set("_pitch", -0.05)
	await get_tree().create_timer(1.0).timeout
	await _capture("res://dev/light_night_street.png")

	get_tree().quit(0)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("LIGHT_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("LIGHT_SHOT: %s" % path)
