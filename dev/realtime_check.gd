extends Node

## 实机口径性能采样：**保持垂直同步**（不关），玩家自动开火 + 前进，
## 敌人 AI 全开，采样真实战斗时的帧率与帧时间分布。
## 之前的 fps_check 是关 vsync 测"最大帧率"，那个数字不能代表手感。
##
## 用法:
##   godot --path . --log-file dev\realtime.log res://dev/realtime_check.tscn
##   环境变量: TS_RT_MAP=district  TS_RT_ENEMIES=32  TS_RT_SECONDS=12

const DEFAULT_SECONDS := 12.0

var _main: Node
var _squad
var _player


func _ready() -> void:
	# 硬关一次 vsync 并打印真实状态：用来区分"是 vsync 没关成功"还是"CPU 真跑不动"。
	if OS.get_environment("TS_RT_FORCE_NOVSYNC") == "1":
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		Engine.max_fps = 0
		print("REALTIME: 强制关 vsync，当前 get_vsync_mode=%d max_fps=%d refresh=%.1f" % [
			DisplayServer.window_get_vsync_mode(), Engine.max_fps,
			DisplayServer.screen_get_refresh_rate()])
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.set_time_mode("day")
	LevelBuilder.forced_seed = 20261122
	var enemies := int(OS.get_environment("TS_RT_ENEMIES"))
	if enemies > 0:
		GameState.enemy_count_override = enemies
	var map_id := OS.get_environment("TS_RT_MAP")
	if map_id != "":
		GameState.map_id = map_id
	var quality := OS.get_environment("TS_RT_QUALITY")
	if quality != "":
		GameState.quality_level = clampi(int(quality), 0, 3)
	var seconds := float(OS.get_environment("TS_RT_SECONDS"))
	if seconds <= 0.0:
		seconds = DEFAULT_SECONDS

	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.5).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(3.0).timeout

	_squad = _main.get_node_or_null("Squad")
	_player = _main.get_node_or_null("Player")
	if _player == null:
		push_error("REALTIME: 没有拿到 Player")
		get_tree().quit(1)
		return
	# 站街心，朝街道方向，自动持续开火（真实游戏里玩家一直在打）。
	_player.global_position = Vector3(0.0, 0.25, 30.0)
	_player.rotation.y = PI
	_player.set("_pitch", -0.02)
	# TS_RT_NOAI=1：把所有敌人 AI 关掉，用来分离"敌人逻辑"与"其它固定开销"。
	if OS.get_environment("TS_RT_NOAI") == "1" and _squad != null:
		for e in _squad.enemies:
			if is_instance_valid(e):
				e.set_physics_process(false)
				e.set_process(false)
	await get_tree().create_timer(1.0).timeout
	Input.action_press("fire")
	Input.action_press("move_forward")

	var frame_ms: Array[float] = []
	var fps_samples: Array[float] = []
	var draw_calls := 0.0
	var objects := 0.0
	var prims := 0.0
	var script_usec := 0.0
	var physics_usec := 0.0
	var navi_usec := 0.0
	var last_usec := Time.get_ticks_usec()
	var frames := int(seconds * 120.0)
	for i in frames:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		frame_ms.append(float(now - last_usec) / 1000.0)
		last_usec = now
		fps_samples.append(Engine.get_frames_per_second())
		draw_calls += float(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
		objects += float(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
		prims += float(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
		script_usec += float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000000.0
		physics_usec += float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000000.0
		navi_usec += float(Performance.get_monitor(Performance.TIME_NAVIGATION_PROCESS)) * 1000000.0
	Input.action_release("fire")
	Input.action_release("move_forward")

	frame_ms.sort()
	var total := 0.0
	for v in frame_ms:
		total += v
	var avg_ms := total / maxf(float(frame_ms.size()), 1.0)
	var p50 := frame_ms[int(float(frame_ms.size()) * 0.50)]
	var p95 := frame_ms[int(float(frame_ms.size()) * 0.95)]
	var p99 := frame_ms[int(float(frame_ms.size()) * 0.99)]
	var worst := frame_ms[frame_ms.size() - 1]
	print("REALTIME: 帧数=%d 平均帧时间=%.2f ms -> %.1f fps" % [
		frame_ms.size(), avg_ms, 1000.0 / maxf(avg_ms, 0.01)])
	print("REALTIME: 帧时间 P50=%.2f P95=%.2f P99=%.2f 最差=%.2f ms" % [
		p50, p95, p99, worst])
	print("REALTIME: draw_call=%.0f 对象=%.0f 三角=%.0f 敌人=%d 存活=%d" % [
		draw_calls / float(frame_ms.size()),
		objects / float(frame_ms.size()),
		prims / float(frame_ms.size()),
		_squad.total_count() if _squad != null else -1,
		_squad.alive_count() if _squad != null else -1])
	# 把一帧拆成"脚本 / 物理 / 其余(渲染+引擎)"三段，直接看瓶颈在哪。
	var count := maxf(float(frame_ms.size()), 1.0)
	print("REALTIME: 脚本=%.2f ms 物理=%.2f ms 导航=%.2f ms 其余(渲染)=%.2f ms" % [
		script_usec / count / 1000.0,
		physics_usec / count / 1000.0,
		navi_usec / count / 1000.0,
		avg_ms - (script_usec + physics_usec) / count / 1000.0])
	get_tree().quit(0)
