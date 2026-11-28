extends Node

## 第一人称实拍 + 手臂/武器树诊断。
## 用法: godot --path . res://dev/fp_shot.tscn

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
	_face_open(player)
	player.set("_pitch", 0.0)
	await get_tree().create_timer(1.0).timeout

	_dump(player, "站立")
	await _capture("fp_1_stand")

	# 蹲下：必须按住 crouch，否则 crouch_amount 每帧 move_toward 回 0。
	Input.action_press("crouch")
	await get_tree().create_timer(0.7).timeout
	_dump(player, "蹲下")
	await _capture("fp_2_crouch")
	Input.action_release("crouch")
	await get_tree().create_timer(0.6).timeout

	# 侧身：按住 lean_right
	Input.action_press("lean_right")
	await get_tree().create_timer(0.6).timeout
	_dump(player, "侧身右")
	await _capture("fp_3_lean")
	Input.action_release("lean_right")
	await get_tree().create_timer(0.5).timeout

	# 换弹：按阶段各拍一张，0.4 秒时还在准备段（手在画面外），必须等到中后段。
	var weapon = player.get("weapon")
	if weapon != null and weapon.has_method("start_reload"):
		# 满匣时 start_reload 会直接 return，先打掉一部分子弹再换。
		weapon.ammo = 10
		weapon.ammo_changed.emit()
		weapon.start_reload()
		await get_tree().create_timer(0.75).timeout
		_dump(player, "换弹·取匣上顶")
		await _capture("fp_4a_reload_rise")
		await get_tree().create_timer(0.40).timeout
		_dump(player, "换弹·顶匣入位")
		await _capture("fp_4b_reload_push")
		await get_tree().create_timer(0.40).timeout
		_dump(player, "换弹·拍匣底")
		await _capture("fp_4c_reload_tap")
		await get_tree().create_timer(1.4).timeout
		_dump(player, "换弹后")

	# 走动
	Input.action_press("move_forward")
	await get_tree().create_timer(0.9).timeout
	_dump(player, "走动")
	await _capture("fp_5_walk")
	Input.action_release("move_forward")

	# 正对太阳：复现"对着太阳时枪变透明"。方向直接从灯自己的 basis 反推，
	# 不猜时间/角度；抬头量也算出来，保证相机确实朝着光源。
	var best_sun: DirectionalLight3D = null
	for node in main.find_children("*", "DirectionalLight3D", true, false):
		var dl := node as DirectionalLight3D
		if best_sun == null or dl.light_energy > best_sun.light_energy:
			best_sun = dl
	if best_sun != null:
		var to_sun: Vector3 = best_sun.global_transform.basis.z.normalized()
		player.rotation.y = atan2(-to_sun.x, -to_sun.z)
		player.set("_pitch", -asin(clampf(to_sun.y, -1.0, 1.0)))
		await get_tree().create_timer(0.7).timeout
		_dump(player, "正对太阳")
		await _capture("fp_7_sun")

	get_tree().quit(0)


## 诊断：手臂挂在哪、全树有几个 Arms、有哪些透明材质、武器子树形状。
func _dump(player: Node3D, tag: String) -> void:
	var cam: Camera3D = player.get("camera")
	var arms: Node3D = player.get("_body_arms")
	var parent_name := "<null>"
	if arms != null and is_instance_valid(arms) and arms.get_parent() != null:
		parent_name = String(arms.get_parent().name)
	print("FP[%s]: arms.parent=%s arms重复数=%d" % [tag, parent_name, _count_named(player, "Arms")])
	if cam != null and arms != null:
		print("FP[%s]: cam_gp=%s arms_gp=%s rot=%s" % [
			tag, cam.global_position, arms.global_position,
			arms.global_rotation])
	var alphas := []
	for mi in player.find_children("*", "MeshInstance3D", true, false):
		var m: Material = (mi as MeshInstance3D).material_override
		if m is StandardMaterial3D:
			var a := (m as StandardMaterial3D).albedo_color.a
			if a < 0.999:
				alphas.append("%s(a=%.2f)" % [mi.name, a])
	print("FP[%s]: 透明材质=%s" % [tag, str(alphas)])
	_dump_gun(player, tag)


## 把枪的包围盒、枪口、弹匣换到相机空间打印出来：手要握上去，得先知道枪在哪。
func _dump_gun(player: Node3D, tag: String) -> void:
	var weapon = player.get("weapon")
	if weapon == null:
		return
	var cam: Camera3D = player.get("camera")
	var inv: Transform3D = cam.global_transform.affine_inverse()
	var models: Array = weapon.get("models")
	var idx: int = weapon.get("index")
	if idx < 0 or idx >= models.size():
		return
	var model: Node3D = models[idx]
	var box := AABB()
	var first := true
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		var g: AABB = mi.global_transform * mi.mesh.get_aabb()
		box = g if first else box.merge(g)
		first = false
	if first:
		return
	print("FP[%s]: 枪包围盒(相机空间) min=%s max=%s" % [tag, inv * box.position, inv * box.end])
	for nm in ["Muzzle", "Mag"]:
		var n := model.find_child(nm, true, false) as Node3D
		if n != null:
			print("FP[%s]: %s(相机空间)=%s" % [tag, nm, inv * n.global_position])
	print("FP[%s]: hip=%s ads=%s weapon_pos=%s" % [
		tag, weapon.def.hip_pos, weapon.def.ads_pos, weapon.position])
	var hand: Node3D = weapon.get("hand")
	if hand != null and is_instance_valid(hand):
		print("FP[%s]: 换弹手 visible=%s pos=%s rot=%s" % [
			tag, hand.visible, hand.position, hand.rotation])


func _count_named(root: Node, wanted: String) -> int:
	var c := 0
	for node in root.find_children("*", "", true, false):
		if String(node.name) == wanted:
			c += 1
	return c


func _face_open(player: Node3D) -> void:
	var space := player.get_world_3d().direct_space_state
	var cam: Camera3D = player.get("camera")
	var eye: Vector3 = cam.global_position
	var best_dir := Vector3(0, 0, -1)
	var best := -1.0
	for i in 16:
		var yaw := TAU * float(i) / 16.0
		var dir := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var q := PhysicsRayQueryParameters3D.create(eye, eye + dir * 220.0)
		q.collision_mask = 1
		q.exclude = [player.get_rid()]
		var hit: Dictionary = space.intersect_ray(q)
		var dist := 220.0
		if not hit.is_empty():
			dist = eye.distance_to(hit["position"])
		if dist > best:
			best = dist
			best_dir = dir
	player.rotation.y = atan2(-best_dir.x, -best_dir.z)
	print("FP: 观测朝向 yaw=%.0f° 通视=%.0f 米" % [rad_to_deg(player.rotation.y), best])


func _capture(fname: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://dev/%s.png" % fname
	var err := img.save_png(path)
	if err != OK:
		push_error("FP: 保存失败 %s" % path)
	else:
		print("FP: %s" % path)
