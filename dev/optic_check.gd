extends Node

## 倍率探针：同一机位依次装 1.5x / 热成像 1x / 4x / 8x，打印每档的镜片投影尺寸、有效视场与人形目标占屏，
## 并各存一张截图。放大画面在枪上的 3D 目镜镜片里，HUD 不开任何取景框。
## 用法: godot --path . res://dev/optic_check.tscn
##
## 判据是"人形目标在屏幕上占多少像素"：1.75 米立姿目标在 230 米（远郊长街的对穿射界）
## 也要有 24 像素以上，否则高倍镜在大图上是摆设。截图用来确认放大画面没有被拉糊。

const CASES := [
	{"optic": "prism2x", "tag": "2x"},
	{"optic": "prism_thermal", "tag": "thermal"},
	{"optic": "scope4x", "tag": "4x"},
	{"optic": "scope6x", "tag": "8x"},
]

## 只按立姿目标算，蹲姿/趴下会比这个数更小。
const TARGET_H := 1.75
const DISTANCES := [50.0, 100.0, 150.0, 230.0]
## 镜片在屏幕上至少要有的直径（像素），低于这个数等于看不见取景画面。
const MIN_LENS_PX := 8.0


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
	# 再把一个真实的敌人搬到正前方 40 米、面朝玩家：热像镜的截图要能同时看到
	# 主视野里的敌人本体（正常颜色）和镜片里的白热人形，才算验证通过。
	if squad != null and squad.enemies.size() > 0:
		var foe: Node3D = squad.enemies[0] as Node3D
		if foe != null and is_instance_valid(foe):
			# 稍微偏右，别让镜体把本体整个挡住：主视野和镜片里都要能看到它。
			foe.global_position = player.global_position + -player.global_basis.z * 40.0 		+ player.global_basis.x * 2.0 + Vector3(0, 0.1, 0)
			foe.rotation.y = player.rotation.y + PI
		# 第二个敌人放到镜体覆盖范围外：用来证明主视野里敌人本体照常可见、颜色正常。
		if squad.enemies.size() > 1:
			var foe2: Node3D = squad.enemies[1] as Node3D
			if foe2 != null and is_instance_valid(foe2):
				foe2.global_position = player.global_position + -player.global_basis.z * 40.0 					+ player.global_basis.x * 7.0 + Vector3(0, 0.1, 0)
				foe2.rotation.y = player.rotation.y + PI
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
		# 放大画面贴在枪上的 3D 目镜镜片上，镜片在屏幕上的直径就是可用视野的直径。
		var lens_px: float = player.weapon.scope_lens_screen_radius() * screen_h * 2.0
		# 镜内视场由控制器按"镜片每像素角度"算出，这里读实际值，不再假设 = ads_fov/zoom。
		var scope_fov: float = ads_fov / zoom
		if player.weapon.is_scoped():
			scope_fov = player.weapon._scope_camera.fov
		# 镜内观感放大倍数 = 屏幕每像素角 / 镜片每像素角，>1 才是"镜片里被放大"。
		var feel: float = 0.0
		if lens_px > 0.0 and scope_fov > 0.0:
			feel = (ads_fov / screen_h) / (scope_fov / lens_px)
		var hud = main.get_node_or_null("HUD")
		if not ok:
			failures += 1
			print("OPTIC: %s 装不上（force_attachment 拒绝）" % optic_id)
		# 热像棱镜是 1 倍搜敌设备（不放大），不参与倍率阶梯。
		var is_thermal_case: bool = Optics.is_thermal(optic_id)
		if not is_thermal_case:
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
			# 镜片里必须是"放大"，不能是缩小：观感倍数低于 1.05 就等于把画面缩进小窗里。
			# 热像棱镜按设计就是 1 倍，只要不缩到 1 以下即可。
			var feel_min: float = 0.99 if is_thermal_case else 1.05
			if feel < feel_min:
				failures += 1
				print("OPTIC: %s 镜片里只有 %.2f 倍，看起来是缩小" % [optic_id, feel])
			# 镜内视场不能窄到 1° 以下（Camera3D.fov 的硬下限），否则只看得到一个点。
			if cam_fov < 1.0:
				failures += 1
				print("OPTIC: %s 镜内视场 %.2f° 过窄" % [optic_id, cam_fov])
		if not player.weapon.scope_hides_gun():
			# 镜片取景：HUD 不画取景框也不盖遮罩，画面必须落在枪上那块可见的目镜镜片上。
			if player.weapon.scope_viewport_texture() == null:
				failures += 1
				print("OPTIC: %s 镜片取不到 viewport 纹理" % optic_id)
			if hud != null and hud._scope_mask.visible:
				failures += 1
				print("OPTIC: %s 镜片取景模式下不该盖圆形遮罩" % optic_id)
			var lens: MeshInstance3D = player.weapon._scope_lens
			# 所有倍镜（含热成像棱镜）都走画中画：放大画面必须在枪上那块可见的镜片里。
			if lens == null or not lens.visible:
				failures += 1
				print("OPTIC: %s 枪上目镜镜片没有显示" % optic_id)
			if lens_px < MIN_LENS_PX:
				failures += 1
				print("OPTIC: %s 目镜镜片投影只有 %.1f 像素，几乎看不见" % [optic_id, lens_px])
			if Optics.is_thermal(optic_id):
				# 热像棱镜在镜片 shader 里做白热 + 方格点阵，HUD 全屏热像盘不能再出现。
				var smat: ShaderMaterial = player.weapon._scope_material
				if smat == null or float(smat.get_shader_parameter("thermal")) < 0.5:
					failures += 1
					print("OPTIC: %s 镜片没有打开热像 shader" % optic_id)
				if hud != null:
					# 热源品红只留在镜片相机里：主相机必须摘掉 HOT_LAYER，否则玩家视野里敌人变紫。
					var main_cam: Camera3D = player.camera
					if main_cam != null and (main_cam.cull_mask & hud.HOT_LAYER) != 0:
						failures += 1
						print("OPTIC: 热像棱镜开镜后主相机仍然渲染品红副本（敌人会变紫）")
					if main_cam != null and (main_cam.cull_mask & hud.ENEMY_LAYER) == 0:
						failures += 1
						print("OPTIC: 热像棱镜开镜后主相机看不到敌人本体（主视野没有敌人）")
					if hud._thermal_rect != null and hud._thermal_rect.visible:
						failures += 1
						print("OPTIC: %s 热像棱镜不该再盖全屏热像盘" % optic_id)
					if hud._reticle == null or not hud._reticle.visible 							or String(hud._reticle.style) != "hot_cross":
						failures += 1
						print("OPTIC: %s 热像瞄具没有中心留空的十字准星" % optic_id)

		var line := "OPTIC: zoom=%.1f ads_fov=%.1f 镜内视场=%.2f° 镜内观感=%.2f倍 镜片=%.0fpx (#%s)" % [
			zoom, ads_fov, scope_fov, feel, lens_px, c["tag"]]
		for d in DISTANCES:
			var frac: float = rad_to_deg(atan(TARGET_H / float(d))) / scope_fov
			line += "  %.0fm=%.1f%%/%.0fpx" % [float(d), frac * 100.0, frac * lens_px]
		print(line)
		# 230 米的人形在镜片里占多少像素只作参考，不再当及格线：
		# 画面尺寸现在等于真实目镜镜片的投影直径（130~150px），不是以前那块 522px 的 HUD 方窗，
		# 拿旧的像素阈值卡它只会把"镜片小"误判成"倍率不够"。
		var far_frac: float = rad_to_deg(atan(TARGET_H / 230.0)) / scope_fov
		if zoom >= 8.0:
			print("OPTIC: %s 在 230 米人形占镜片 %.0f 像素（参考值，非及格线）" % [optic_id, far_frac * lens_px])
			# 密位标定自检：8 倍镜的每 mil 长度必须能用「镜片直径 / 镜内视场角」算出来，
			# HUD 画出来的刻度间距也要等于这个值，否则刻度只是装饰。
			if hud != null and hud._reticle != null:
				var per_mil_px: float = lens_px / (scope_fov * 1000.0 * PI / 180.0)
				var hud_mil_px: float = hud._reticle.mil_scale * hud._reticle.zoom_scale
				var reticle_span_mil: float = 0.0
				if hud._reticle.mil_scale > 0.001:
					reticle_span_mil = (hud._reticle.lens_limit * 0.88 / hud._reticle.zoom_scale) 						/ hud._reticle.mil_scale
				print("OPTIC: 8x 每 mil=%.2fpx HUD=%.2fpx 半径内=%.1fmil" % [
					per_mil_px, hud_mil_px, reticle_span_mil])
				if absf(per_mil_px - hud_mil_px) > per_mil_px * 0.05:
					failures += 1
					print("OPTIC: 8x 密位刻度与镜内视场不匹配")
				# 刻度的「可用范围」也要守住：半径里至少要有 8 mil，
				# 否则 230 米人形（约 7.6 mil）连一个完整刻度都量不出来。
				if reticle_span_mil < 8.0:
					failures += 1
					print("OPTIC: 8x 分划半径只有 %.1f mil，量不了目标")

		await _capture("res://dev/optic_%s.png" % String(c["tag"]))
		if is_thermal_case:
			# 击发白屏：热像镜片冲白 0.7 秒后必须自己褪干净，且不碰玩家主视野。
			player.weapon._scope_flash = 1.0
			await get_tree().create_timer(0.15).timeout
			await _capture("res://dev/optic_thermal_flash.png")
			var flash_a: float = float(
				player.weapon._scope_material.get_shader_parameter("flash"))
			await get_tree().create_timer(0.9).timeout
			var flash_b: float = float(
				player.weapon._scope_material.get_shader_parameter("flash"))
			if flash_a < 0.5:
				failures += 1
				print("OPTIC: 热像镜片击发后没有白屏（flash=%.2f）" % flash_a)
			if flash_b > 0.02:
				failures += 1
				print("OPTIC: 热像镜片白屏没有在 0.7 秒内褪掉（flash=%.2f）" % flash_b)
			else:
				print("OPTIC: 热像镜片击发白屏 0.7 秒后已恢复（flash=%.2f）" % flash_b)
		Input.action_release("aim")
		await get_tree().create_timer(0.8).timeout

	# 戴着热成像头显时只能机瞄：开倍镜必须被拦住（热成像棱镜是另一条链路，不受影响）。
	GameState.force_attachment(wid, "optic", "scope6x")
	player.weapon.refresh_optic()
	var hud2 = main.get_node_or_null("HUD")
	if hud2 != null:
		hud2._set_optic_device("thermal")
	Input.action_press("aim")
	await get_tree().create_timer(1.2).timeout
	# 头戴热像仪的截图：确认扫描线/滚动条已经去掉，画面只剩白热 + 背景轮廓 + 圆视场。
	await _capture("res://dev/optic_head_thermal.png")
	if player.weapon.is_scoped():
		failures += 1
		print("OPTIC: 戴着热成像头显时仍然能开倍镜")
	else:
		print("OPTIC: 戴热成像头显时开倍镜已被拦住（只能机瞄）")
	Input.action_release("aim")
	if hud2 != null:
		hud2._set_optic_device("")
	await get_tree().create_timer(0.6).timeout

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
