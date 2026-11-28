extends Node

## 画质档对比探针：同一机位依次切「极高(3)」与「高(2)」，各截一张图并测平均帧时间。
## 用法: godot --path . res://dev/gfx_shot.tscn
##
## 注意：这台机器是 50Hz 虚拟显示 + 远程串流，vsync 可能把帧率锁在 50。
## 所以同时打印 CPU 帧时间，GPU 侧的差别看帧间隔是否被顶到 33ms 一档。

const MEASURE_SECONDS := 3.0

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(2.0).timeout

	var player: Node3D = main.get_node("Player") as Node3D
	_face_open_direction(player)
	# 站到街心、抬头平视：画面里同时有楼、天空和地面，改画质时最容易看出差别。
	player.set("_pitch", -0.02)
	await get_tree().create_timer(0.6).timeout

	# 测量前解除帧率上限与 vsync：否则两档都被锁在 62/50，看不出 GPU 差别。
	# 这台机器是虚拟 50Hz 显示，vsync 可能被驱动忽略——所以同时打印 CPU 帧时间。
	Engine.max_fps = 0
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)

	for level in [3, 2]:
		GameState.set_quality(level)
		await get_tree().create_timer(1.2).timeout
		var fps := await _measure(MEASURE_SECONDS)
		print("GFX: quality=%d fps=%.1f cpu=%.2fms draw=%d" % [
			level, fps,
			Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0,
			int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))])
		await _capture("res://dev/gfx_q%d.png" % level)

	# 补一张贴墙近景：法线/凹凸只有在掠射光近景下才看得出来。
	_shoot_wall_closeup(player)
	await get_tree().create_timer(0.6).timeout
	await _capture("res://dev/gfx_normal_closeup.png")

	get_tree().quit(0)


## 找最近的墙，站到它前面 1.6 米拍一张。
func _shoot_wall_closeup(player: Node3D) -> void:
	var space := player.get_world_3d().direct_space_state
	var eye := player.global_position + Vector3(0, 1.5, 0)
	var best := Vector3.ZERO
	var best_d := 14.0
	for i in 32:
		var yaw := TAU * float(i) / 32.0
		var dir := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var q := PhysicsRayQueryParameters3D.create(eye, eye + dir * 14.0)
		q.collision_mask = 1
		q.exclude = [player.get_rid()]
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			continue
		var hp: Vector3 = hit["position"]
		# 只认"墙"：命中点至少 2 米高，排除地面、桌面、路缘、终端机。
		if hp.y < 2.0:
			continue
		var d := eye.distance_to(hp)
		if d > 2.5 and d < best_d:
			best_d = d
			best = hp
	if best == Vector3.ZERO:
		return
	var face := best - eye
	face.y = 0.0
	if face.length() < 0.1:
		return
	face = face.normalized()
	player.global_position = best - face * 3.5
	player.rotation.y = atan2(-face.x, -face.z)
	player.set("_pitch", 0.12)


## 转一圈射线选最开阔的朝向，保证两档拍的是同一个机位。
func _face_open_direction(player: Node3D) -> void:
	var space := player.get_world_3d().direct_space_state
	var cam: Camera3D = player.get("camera")
	var eye: Vector3 = cam.global_position if cam != null else player.global_position + Vector3(0, 1.55, 0)
	var best_dir := Vector3(0, 0, -1)
	var best := -1.0
	for i in 16:
		var yaw := TAU * float(i) / 16.0
		var dir := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var query := PhysicsRayQueryParameters3D.create(eye, eye + dir * 220.0)
		query.collision_mask = 1
		query.exclude = [player.get_rid()]
		var hit: Dictionary = space.intersect_ray(query)
		var dist := 220.0
		if not hit.is_empty():
			dist = eye.distance_to(hit["position"])
		if dist > best:
			best = dist
			best_dir = dir
	player.rotation.y = atan2(-best_dir.x, -best_dir.z)
	print("GFX: 观测朝向 yaw=%.0f° 通视=%.0f 米" % [rad_to_deg(player.rotation.y), best])


func _measure(seconds: float) -> float:
	var start := Time.get_ticks_usec()
	var frames := 0
	while Time.get_ticks_usec() - start < int(seconds * 1e6):
		await get_tree().process_frame
		frames += 1
	var elapsed := float(Time.get_ticks_usec() - start) / 1e6
	return float(frames) / maxf(elapsed, 0.001)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("GFX: 保存失败 %s" % path)
	else:
		print("GFX: %s" % path)
