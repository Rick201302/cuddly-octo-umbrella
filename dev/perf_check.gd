extends Node

## 性能基准探针：加载真实主场景，采样整帧物理耗时，并对 AI 高频函数做微基准。
## 只测量、不改任何玩法数值；测完把敌人状态尽量还原。
##
## 用法:
##   godot --headless --path . --log-file dev\perf.log res://dev/perf_check.tscn
##
## 输出以 PERF: 开头，便于对比优化前后。第一个采样窗口是开局（世界刚建好），
## 第二个窗口在 8 秒后（AI 已经打起来），两个都要看。

const WARMUP_SECONDS := 3.0
const WINDOW_SECONDS := 5.0

var _main: Node
var _level
var _squad
var _player

var _phase := 0
var _window_frames := 0
var _window_usec := 0
var _window_max_usec := 0
var _window_physics_usec := 0
var _window_start_msec := 0
var _bench_done := false


func _ready() -> void:
	# 测试隔离：不读本机存档，避免设备/教程状态影响这局的敌人配置。
	GameState.skip_save_load = true
	GameState.test_invincible = true
	# 固定地图种子：每张图掩体点数、建筑数、敌人出生点都不同，不固定就没法
	# 对比优化前后（同一份代码两次跑都能差 30%）。20261122 是本轮基准用的种子。
	LevelBuilder.forced_seed = 20261122
	var packed := load("res://scenes/main.tscn")
	if packed == null:
		push_error("PERF: main.tscn 加载失败")
		get_tree().quit(1)
		return
	_main = packed.instantiate()
	add_child(_main)
	await get_tree().create_timer(WARMUP_SECONDS).timeout
	_level = _main.get_node_or_null("Level")
	_squad = _main.get_node_or_null("Squad")
	_player = _main.get_node_or_null("Player")
	if _squad == null or _player == null:
		push_error("PERF: 缺少 Squad/Player 节点，主场景没装好")
		get_tree().quit(1)
		return
	print("PERF: 敌人=%d 掩体点=%d 建筑=%d" % [
		_squad.total_count(),
		_level.cover_points.size() if _level != null else -1,
		_level.buildings.size() if _level != null else -1,
	])
	_begin_window(0)


func _begin_window(phase: int) -> void:
	_phase = phase
	_window_frames = 0
	_window_usec = 0
	_window_max_usec = 0
	_window_physics_usec = 0
	_window_start_msec = Time.get_ticks_msec()


## 每帧采样：本节点在树里排在 main 之后，所以"这次回调距上次回调"就是一整帧
## 物理步进 + 全部 _physics_process + 渲染命令提交（headless 无渲染）的墙钟时间。
func _physics_process(delta: float) -> void:
	if _phase < 0:
		return
	var physics_usec := int(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000000.0)
	_window_physics_usec += physics_usec
	_window_frames += 1
	if _window_max_usec < physics_usec:
		_window_max_usec = physics_usec
	if Time.get_ticks_msec() - _window_start_msec >= int(WINDOW_SECONDS * 1000.0):
		_report_window()
		_phase += 1
		if _phase <= 2:
			_begin_window(_phase)
		elif _phase == 3:
			# 窗口 3：关掉全体 AI 的物理帧，剩下的就是物理/导航/玩家侧成本。
			# 与窗口 2 的差值即 AI 逻辑在整帧物理里的占比。
			for e in _squad.enemies:
				if is_instance_valid(e):
					e.set_physics_process(false)
			_begin_window(_phase)
		else:
			for e in _squad.enemies:
				if is_instance_valid(e):
					e.set_physics_process(true)
			_phase = -1
			_dump_scene_stats()
			_run_microbench()


func _report_window() -> void:
	if _window_frames == 0:
		return
	var avg_ms := float(_window_physics_usec) / float(_window_frames) / 1000.0
	var max_ms := float(_window_max_usec) / 1000.0
	var enemies := maxi(_squad.total_count(), 1)
	print("PERF: 窗口%d 帧=%d 物理均值=%.3f ms 物理峰值=%.3f ms 每个敌人=%.3f ms" % [
		_phase, _window_frames, avg_ms, max_ms, avg_ms / float(enemies)])


## 场景对象统计：渲染侧瓶颈（draw call / 阴影 pass）在 headless 下测不到帧率，
## 但对象数量是硬指标——每盏开阴影的 OmniLight3D 每帧要渲染 6 面阴影贴图。
func _dump_scene_stats() -> void:
	var mesh_count := 0
	var shadow_mesh := 0
	var omni_count := 0
	var omni_shadow := 0
	var directional := 0
	var stack: Array[Node] = [_main]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D:
			mesh_count += 1
			if (n as MeshInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				shadow_mesh += 1
		elif n is OmniLight3D:
			omni_count += 1
			if (n as OmniLight3D).shadow_enabled:
				omni_shadow += 1
		elif n is DirectionalLight3D:
			directional += 1
	var enemy_meshes := 0
	for e in _squad.enemies:
		if not is_instance_valid(e):
			continue
		var estack: Array[Node] = [e]
		while not estack.is_empty():
			var n2: Node = estack.pop_back()
			for c2 in n2.get_children():
				estack.append(c2)
			if n2 is MeshInstance3D:
				enemy_meshes += 1
	print("PERF: 场景 Mesh=%d(带影=%d) Omni灯=%d(带影=%d) 平行光=%d 敌人Mesh=%d" % [
		mesh_count, shadow_mesh, omni_count, omni_shadow, directional, enemy_meshes])


## 微基准：直接按次调用可疑函数，给出"每次调用耗时"。数量级比绝对值更重要。
func _run_microbench() -> void:
	if _bench_done:
		return
	_bench_done = true
	var living: Array = []
	for e in _squad.enemies:
		if is_instance_valid(e) and not e.is_dead():
			living.append(e)
	if living.is_empty():
		print("PERF: 没有存活敌人，跳过微基准")
		_finish()
		return

	# 关掉引擎驱动的 AI 物理帧，避免和下面的手动调用叠加。
	var saved_process: Array = []
	for e in living:
		saved_process.append([e, e.is_physics_processing()])
		e.set_physics_process(false)

	var probe: Node = living[0]
	var origin: Vector3 = probe.global_position
	var saved_pos: Array = []
	for e in living:
		saved_pos.append([e, e.global_position, e.velocity])

	var n := 200
	_bench("A _check_sight", living, "_check_sight", n, [])
	_bench("A _choose_cover", living, "_choose_cover", n, [])
	_bench("A _stair_climb_target", living, "_stair_climb_target", n, [])
	_bench("A _perceive", living, "_perceive", n, [0.016])
	_bench("A _do_combat", living, "_do_combat", n, [0.016])
	_bench("A _do_patrol", living, "_do_patrol", n, [0.016])

	# squad 侧：指挥官分配与出入口扫描都是全队公摊，单独计时。
	_bench_single("S assign_orders", _squad, "assign_orders", 50, [])
	_bench_single("S _scan_entrances", _squad, "_scan_entrances", 100, [])
	_bench_single("S _tactical_scan", _squad, "_tactical_scan", 100, [0.0])

	# 还原位置与物理帧开关，别让基准把敌人挪到奇怪的地方影响后续断言。
	for row in saved_pos:
		var e = row[0]
		if is_instance_valid(e):
			e.global_position = row[1]
			e.velocity = row[2]
	for row in saved_process:
		var e = row[0]
		if is_instance_valid(e):
			e.set_physics_process(row[1])
	print("PERF: 微基准基准点=%s 敌人=%d 调用次数=%d" % [str(origin), living.size(), n])
	_finish()


func _bench(label: String, nodes: Array, method: String, times: int, args: Array) -> void:
	var t0 := Time.get_ticks_usec()
	var count := 0
	for i in times:
		for node in nodes:
			if node.has_method(method):
				node.callv(method, args)
				count += 1
	var usec := Time.get_ticks_usec() - t0
	if count == 0:
		print("PERF: %s 跳过（没有可调用节点）" % label)
		return
	print("PERF: %s 每次=%.3f us 总=%.1f ms 调用=%d" % [
		label, float(usec) / float(count), float(usec) / 1000.0, count])


func _bench_single(label: String, node, method: String, times: int, args: Array) -> void:
	var t0 := Time.get_ticks_usec()
	for i in times:
		node.callv(method, args)
	var usec := Time.get_ticks_usec() - t0
	print("PERF: %s 每次=%.1f us 总=%.1f ms 调用=%d" % [
		label, float(usec) / float(times), float(usec) / 1000.0, times])


func _finish() -> void:
	print("PERF: 完成")
	get_tree().quit(0)
