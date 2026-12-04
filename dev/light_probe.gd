extends Node

## 光影专项检查：固定 seed、无敌人、无敌，站到街心拍三张。
## 用法: godot --path . --log-file dev\light_probe.log res://dev/light_probe.tscn
## 用途：改 Environment / 阴影 / 体积光 / 第一人称补光后，用固定机位对比前后。

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.enemy_count_override = 0
	GameState.set_time_mode("day")
	LevelBuilder.forced_seed = 424242
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.5).timeout

	var player = main.get_node_or_null("Player")
	if player == null:
		push_error("LIGHT_PROBE: 没有 Player")
		get_tree().quit(1)
		return

	# 顺光：太阳在背后，看楼体受光面与地面投影。
	_place(player, Vector3(0.0, 0.3, 40.0), 0.0, -0.02)
	await get_tree().create_timer(1.2).timeout
	await _capture("res://dev/probe_day_front.png")

	# 逆光：面向太阳，看阴影朝镜头、雾的散射与光柱。
	_place(player, Vector3(0.0, 0.3, 40.0), PI, 0.02)
	await get_tree().create_timer(1.2).timeout
	await _capture("res://dev/probe_day_backlit.png")

	# 侧光：贴着一栋楼的墙根，看接触阴影和墙面明暗交界。
	var level = main.get("level")
	if level != null and not level.buildings.is_empty():
		var b: Dictionary = level.buildings[0]
		var c: Vector3 = b["center"]
		_place(player, Vector3(c.x + 5.0, 0.3, c.z + 16.0), 0.0, 0.05)
		await get_tree().create_timer(1.2).timeout
		await _capture("res://dev/probe_day_side.png")

	# 光追模式：SDFGI + SSIL + 128 步 SSR，同一机位再拍一张。
	GameState.set_graphics_option("rt", true)
	_place(player, Vector3(0.0, 0.3, 40.0), PI, 0.02)
	await get_tree().create_timer(2.0).timeout
	await _capture("res://dev/probe_rt_on.png")
	print("LIGHT_PROBE: rt=%s gi=%d ssr_steps=128" % [
		str(GameState.rt_mode), GameState.gi_mode])

	await get_tree().create_timer(1.0).timeout
	print("LIGHT_PROBE: fps=%.1f draw=%d" % [
		Engine.get_frames_per_second(),
		int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))])
	get_tree().quit(0)


func _place(player: Node, pos: Vector3, yaw: float, pitch: float) -> void:
	player.global_position = pos
	player.rotation.y = yaw
	player.set("_pitch", pitch)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("LIGHT_PROBE: %s" % path)
