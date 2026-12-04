extends Node

## 光追模式开销拆解：同一机位分别测「SDFGI」「+SSIL」「+SSR」的帧率。
## 用法: godot --path . --log-file dev\rt_perf.log res://dev/rt_perf.tscn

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
	if player != null:
		player.global_position = Vector3(0.0, 0.3, 40.0)
		player.rotation.y = PI
		player.set("_pitch", 0.02)
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)

	var env := get_viewport().world_3d.environment
	await _label("baseline_sdfgi_only", 2.0)

	GameState.set_graphics_option("rt", true)
	await _label("rt_full", 2.0)

	env.ssil_enabled = false
	await _label("rt_no_ssil", 1.6)

	env.ssil_enabled = true
	env.ssr_enabled = false
	await _label("rt_no_ssr", 1.6)

	env.ssil_enabled = false
	env.ssr_enabled = false
	await _label("rt_sdfgi_only", 1.6)
	get_tree().quit(0)


func _label(tag: String, seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
	var total := 0.0
	var frames := 0
	var t0 := Time.get_ticks_msec()
	while Time.get_ticks_msec() - t0 < 1200:
		await get_tree().process_frame
		total += Engine.get_frames_per_second()
		frames += 1
	print("RT_PERF: %s fps=%.1f" % [tag, total / maxf(1.0, float(frames))])
