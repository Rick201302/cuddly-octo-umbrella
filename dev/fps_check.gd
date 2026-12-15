extends Node

## 真实渲染帧率基准：窗口模式跑主场景，敌人 AI 全开，夜间（路灯 + 室内灯全亮，
## 是本作渲染最贵的一档），玩家站街心保证视野里有最多的楼与灯。
##
## 用法（必须带窗口，headless 测不到渲染）:
##   godot --path . --log-file dev\fps.log res://dev/fps_check.tscn
##
## 输出 FPS_CHECK: 一行，用于对比渲染侧优化（投影灯数量、阴影件数、LOD）。
## 同一台机器、同一 seed（424242）下两次跑差异应小于 5 fps。

const WARMUP_SECONDS := 4.0
const SAMPLE_SECONDS := 6.0


func _ready() -> void:
	# 关垂直同步，否则帧率被刷新率锁死，测不出真实开销。
	# 复现玩家实际状态时用 TS_FPS_VSYNC=1 保持 vsync 开启。
	var use_vsync := OS.get_environment("TS_FPS_VSYNC") == "1"
	if not use_vsync:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	GameState.skip_save_load = true
	GameState.test_invincible = true
	# 压力档位用环境变量给，不改场景文件：
	#   TS_FPS_TIME=day|night   TS_FPS_ENEMIES=32   TS_FPS_SIZE=large
	#   TS_FPS_QUALITY=0..3     TS_FPS_VSYNC=1
	#   TS_FPS_SHADOW/GI/FOG/AA=0..2   TS_FPS_GPU=0|1   单项光影，配合 QUALITY 拆开销
	var quality := OS.get_environment("TS_FPS_QUALITY")
	if quality != "":
		GameState.quality_level = clampi(int(quality), 0, 3)
	var shadow := OS.get_environment("TS_FPS_SHADOW")
	if shadow != "":
		GameState.shadow_quality = clampi(int(shadow), 0, 2)
	var gi := OS.get_environment("TS_FPS_GI")
	if gi != "":
		GameState.gi_mode = clampi(int(gi), 0, 2)
	var fog := OS.get_environment("TS_FPS_FOG")
	if fog != "":
		GameState.fog_quality = clampi(int(fog), 0, 2)
	var aa := OS.get_environment("TS_FPS_AA")
	if aa != "":
		GameState.aa_mode = clampi(int(aa), 0, 2)
	var gpu := OS.get_environment("TS_FPS_GPU")
	if gpu != "":
		GameState.gpu_accel = gpu == "1"
	var time_mode := OS.get_environment("TS_FPS_TIME")
	if time_mode != "":
		GameState.set_time_mode(time_mode)
	else:
		GameState.set_time_mode("night")
	var enemy_count := int(OS.get_environment("TS_FPS_ENEMIES"))
	if enemy_count > 0:
		GameState.enemy_count_override = enemy_count
	var map_size := OS.get_environment("TS_FPS_SIZE")
	if map_size != "":
		GameState.map_size = map_size
	var map_id := OS.get_environment("TS_FPS_MAP")
	if map_id != "":
		GameState.map_id = map_id
	LevelBuilder.forced_seed = 424242
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(WARMUP_SECONDS).timeout

	var player = main.get_node_or_null("Player")
	var squad = main.get_node_or_null("Squad")
	if player == null:
		push_error("FPS_CHECK: 没有拿到 Player")
		get_tree().quit(1)
		return
	player.global_position = Vector3(0.0, 0.25, 30.0)
	player.rotation.y = 0.0
	player.set("_pitch", -0.02)
	await get_tree().create_timer(1.0).timeout

	# 统计场景里真正在渲染的东西，配合帧率一起看。
	var omni := 0
	var omni_shadow := 0
	var meshes := 0
	var shadow_meshes := 0
	var stack: Array[Node] = [main]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is OmniLight3D:
			omni += 1
			if (n as OmniLight3D).shadow_enabled:
				omni_shadow += 1
		elif n is MeshInstance3D:
			meshes += 1
			if (n as MeshInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				shadow_meshes += 1

	var samples: Array[float] = []
	var draw_calls := 0.0
	var frames: int = int(SAMPLE_SECONDS * 120.0)
	for i in frames:
		await get_tree().process_frame
		samples.append(Engine.get_frames_per_second())
		draw_calls += float(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	if samples.is_empty():
		print("FPS_CHECK: 没有采到样本")
		get_tree().quit(1)
		return
	samples.sort()
	var sum := 0.0
	for v in samples:
		sum += v
	var avg: float = sum / float(samples.size())
	var low: float = samples[int(float(samples.size()) * 0.01)]
	print("FPS_CHECK: 夜间街心 avg=%.1f 1%%low=%.1f min=%.1f max=%.1f" % [
		avg, low, samples[0], samples[samples.size() - 1]])
	print("FPS_CHECK: draw_call=%.0f 敌人=%d Mesh=%d(带影=%d) Omni灯=%d(带影=%d)" % [
		draw_calls / float(samples.size()),
		squad.total_count() if squad != null else -1,
		meshes, shadow_meshes, omni, omni_shadow])
	get_tree().quit(0)
