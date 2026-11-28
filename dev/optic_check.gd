extends Node

## 倍率探针：同一机位依次装 2x / 4x / 8x，打印每档的取景圆、有效视场与人形目标占屏，
## 并各存一张截图。
## 用法: godot --path . res://dev/optic_check.tscn
##
## 判据是"人形目标在屏幕上占多少像素"：1.75 米立姿目标在 230 米（远郊长街的对穿射界）
## 也要有 24 像素以上，否则高倍镜在大图上是摆设。截图用来确认放大画面没有被拉糊。

const CASES := [
	{"optic": "prism2x", "tag": "2x"},
	{"optic": "scope4x", "tag": "4x"},
	{"optic": "scope6x", "tag": "8x"},
]

## 只按立姿目标算，蹲姿/趴下会比这个数更小。
const TARGET_H := 1.75
const DISTANCES := [50.0, 100.0, 150.0, 230.0]
## 人形目标在屏幕上的及格线（像素），按探针窗口高度换算。
const MIN_FAR_PX := 24.0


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

	var player = main.get_node_or_null("Player")
	if player == null:
		push_error("OPTIC: 场景里没有 Player")
		get_tree().quit(1)
		return

	# 停掉 AI：这张图要的是静止的靶场视角，不是一场交火。
	var squad = main.get_node_or_null("Squad")
	if squad != null:
		for e in squad.enemies:
			e.set_physics_process(false)

	player._pitch = 0.0
	player.rotation.y = 0.0
	player.weapon.switch_to(0)
	await get_tree().create_timer(0.4).timeout
	var wid: String = player.weapon.def.id
	var screen_h: float = get_viewport().get_visible_rect().size.y

	# 朝最长的一条通视方向看：截图要能看出远处的人形/建筑，不要对着一面墙。
	_face_open_direction(player)
	# 等部署提示条淡出，不然会盖在取景圆上。
	await get_tree().create_timer(2.5).timeout
	# 150 米外放一块人形大小的靶板：验证"看得见、分得清"，而不只是算得对。
	# 不用 TargetDummy——它加进 enemies 组会惊动 AI，这里只要一个静止的视觉参照物。
	var board := MeshInstance3D.new()
	var board_mesh := BoxMesh.new()
	board_mesh.size = Vector3(0.45, 1.75, 0.25)
	board.mesh = board_mesh
	var board_mat := StandardMaterial3D.new()
	board_mat.albedo_color = Color(0.85, 0.55, 0.15)
	board_mat.roughness = 0.9
	board.material_override = board_mat
	main.add_child(board)
	board.global_position = player.global_position + -player.global_basis.z * 150.0 + Vector3(0, 0.88, 0)
	await get_tree().create_timer(0.3).timeout

	var failures := 0
	var last_zoom := 0.0
	for c in CASES:
		var optic_id := String(c["optic"])
		var ok: bool = GameState.force_attachment(wid, "optic", optic_id)
		player.weapon.refresh_optic()
		await get_tree().create_timer(0.6).timeout
		Input.action_press("aim")
		await get_tree().create_timer(1.2).timeout
		# 开镜偶尔会被上一发的收枪动作吃掉一次，补按一次再等。
		if not player.weapon.is_aiming():
			Input.action_release("aim")
			await get_tree().create_timer(0.15).timeout
			Input.action_press("aim")
			await get_tree().create_timer(1.0).timeout

		var zoom: float = maxf(1.0, Optics.zoom_of(optic_id))
		var ads_fov: float = player.camera.fov
		var radius: float = player.weapon.scope_screen_radius()
		var scope_fov: float = ads_fov / zoom
		if not ok:
			failures += 1
			print("OPTIC: %s 装不上（force_attachment 拒绝）" % optic_id)
		if zoom <= last_zoom:
			failures += 1
			print("OPTIC: %s 倍率没有沿着阶梯往上走" % optic_id)
		last_zoom = zoom
		# 倍率必须真的作用在画中画相机上：以前 prism2x 走不到这条路，zoom=2.0 是死数据。
		if not player.weapon.is_scoped():
			failures += 1
			print("OPTIC: %s 开镜没有进入倍镜模式" % optic_id)
		else:
			var cam_fov: float = player.weapon._scope_camera.fov
			if absf(cam_fov - scope_fov) > 0.05:
				failures += 1
				print("OPTIC: %s 镜内视场 %.2f° 与 ads_fov/zoom=%.2f° 不符" % [optic_id, cam_fov, scope_fov])
		if radius < 0.15 or radius > 0.35:
			failures += 1
			print("OPTIC: %s 取景圆半径 %.3f 超出可用区间" % [optic_id, radius])

		var line := "OPTIC: zoom=%.1f ads_fov=%.1f 镜内视场=%.2f° 取景圆=%.0f%%屏高 (#%s)" % [
			zoom, ads_fov, scope_fov, radius * 200.0, c["tag"]]
		for d in DISTANCES:
			var frac: float = rad_to_deg(atan(TARGET_H / float(d))) / scope_fov
			line += "  %.0fm=%.1f%%/%.0fpx" % [float(d), frac * 100.0, frac * radius * 2.0 * screen_h]
		print(line)
		var far_frac: float = rad_to_deg(atan(TARGET_H / 230.0)) / scope_fov
		var far_px: float = far_frac * radius * 2.0 * screen_h
		if zoom >= 8.0 and far_px < MIN_FAR_PX:
			failures += 1
			print("OPTIC: %s 在 230 米人形只有 %.0f 像素，大图远段仍不可用" % [optic_id, far_px])

		await _capture("res://dev/optic_%s.png" % String(c["tag"]))
		Input.action_release("aim")
		await get_tree().create_timer(0.8).timeout

	print("OPTIC: 完成，异常=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


## 转一圈射线，挑最开阔的朝向。地图是随机生成的，固定朝向经常正对一堵墙。
func _face_open_direction(player: Player) -> void:
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var eye: Vector3 = player.camera.global_position
	var best_dir := Vector3(0, 0, -1)
	var best_dist := -1.0
	for i in 16:
		var yaw: float = TAU * float(i) / 16.0
		var dir := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var query := PhysicsRayQueryParameters3D.create(eye, eye + dir * 260.0)
		query.collision_mask = 1
		query.exclude = [player.get_rid()]
		var hit: Dictionary = space.intersect_ray(query)
		var dist: float = 260.0
		if not hit.is_empty():
			dist = eye.distance_to(hit["position"])
		if dist > best_dist:
			best_dist = dist
			best_dir = dir
	player.rotation.y = atan2(-best_dir.x, -best_dir.z)
	print("OPTIC: 观测朝向 yaw=%.0f° 通视=%.0f 米" % [rad_to_deg(player.rotation.y), best_dist])


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("OPTIC: 保存失败 %s -> %s" % [path, err])
	else:
		print("OPTIC: %s" % path)
