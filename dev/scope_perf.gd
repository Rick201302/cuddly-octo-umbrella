extends Node

## 画中画倍镜帧率探针：腰射 vs 开镜各测几秒，打印 FPS 与 SubViewport 尺寸。
## 必须窗口模式跑，并关掉垂直同步，否则帧率钉在 60 看不出差别：
##   godot --path . --disable-vsync res://dev/scope_perf.tscn

var _main: Node


func _ready() -> void:
	# 垂直同步交给命令行 --disable-vsync：在代码里关过一次会撞 std::bad_alloc。
	Engine.max_fps = 0
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.0).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(2.0).timeout

	var player = _main.get_node_or_null("Player")
	if player == null:
		print("PERF: 没有 Player")
		get_tree().quit(1)
		return
	var squad = _main.get_node_or_null("Squad")
	if squad != null:
		for e in squad.enemies:
			e.set_physics_process(false)
	player.weapon.switch_to(0)
	await get_tree().create_timer(0.6).timeout

	var w = player.weapon
	print("PERF: 当前镜=%s 武器=%s" % [w.current_optic(), w.def.id])
	if w.current_optic() != "scope4x":
		if not GameState.carried_optics.has("scope4x"):
			GameState.carried_optics.append("scope4x")
		print("PERF: 换镜返回=[%s]" % w.begin_optic_swap("scope4x"))
		var guard := 0
		while w.is_swapping_optic() and guard < 600:
			await get_tree().process_frame
			guard += 1
	await get_tree().create_timer(0.6).timeout
	print("PERF: 换镜后=%s" % w.current_optic())

	var hip: float = await _measure(3.0)
	Input.action_press("aim")
	await get_tree().create_timer(0.9).timeout
	var ads: float = await _measure(4.0)
	Input.action_release("aim")

	var vs: Vector2 = get_viewport().get_visible_rect().size
	var sub_size := Vector2i.ZERO
	var sub = w._scope_viewport
	if sub != null:
		sub_size = sub.size
	var ratio: float = float(sub_size.x * sub_size.y) / maxf(1.0, vs.x * vs.y)
	print("PERF: 主视口=%dx%d 画中画=%dx%d 额外像素=%.2f 倍主画面" % [
		int(vs.x), int(vs.y), sub_size.x, sub_size.y, ratio])
	print("PERF: 腰射 %.1f fps / 开镜 %.1f fps" % [hip, ads])
	await get_tree().create_timer(0.2).timeout
	get_tree().quit()


func _measure(seconds: float) -> float:
	var f0 := Engine.get_frames_drawn()
	await get_tree().create_timer(seconds).timeout
	var f1 := Engine.get_frames_drawn()
	return float(f1 - f0) / seconds
