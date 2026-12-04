extends Node

## 疾跑举枪姿态实拍：站立与冲刺各拍一张，并打印武器的实际俯仰/位移，
## 用来确认疾跑复用了「贴墙举枪」的上翻动作（rotation.x 应为正、枪身上抬）。
## 用法: godot --path . --resolution 1280x720 res://dev/sprint_pose_shot.tscn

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

	_report(player, "站立")
	print("SPRINT[站立]: %s" % await _shot_test(player))
	await _capture("sprint_stand")

	Input.action_press("sprint")
	Input.action_press("move_forward")
	await get_tree().create_timer(1.3).timeout
	_report(player, "冲刺")
	print("SPRINT[冲刺]: %s" % await _shot_test(player))
	await _capture("sprint_run")
	Input.action_release("sprint")
	Input.action_release("move_forward")

	# 松手后 0.6 秒应回落到站立姿态，确认混合值能退回去。
	await get_tree().create_timer(0.6).timeout
	_report(player, "停下")
	get_tree().quit(0)


## 扣一次扳机，看弹药是否变化：站立应该能打，冲刺应该被拦住。
func _shot_test(player: Node3D) -> String:
	var weapon = player.get("weapon")
	if weapon == null:
		return "没有武器"
	await get_tree().create_timer(0.3).timeout
	var before: int = int(weapon.get("ammo"))
	weapon.try_fire()
	var after: int = int(weapon.get("ammo"))
	if before <= 0:
		return "弹匣是空的，测不了"
	return "弹药 %d→%d %s" % [before, after, "开火成功" if after < before else "被拦住"]


func _report(player: Node3D, tag: String) -> void:
	var weapon = player.get("weapon")
	if weapon == null:
		print("SPRINT[%s]: 没有武器" % tag)
		return
	var blend: float = float(weapon.get("_sprint_blend"))
	var speed: float = Vector2(player.velocity.x, player.velocity.z).length()
	print("SPRINT[%s]: 速度=%.2f m/s 冲刺混合=%.2f 武器俯仰=%.1f° 枪身=%.3f,%.3f,%.3f" % [
		tag, speed, blend, rad_to_deg(weapon.rotation.x),
		weapon.position.x, weapon.position.y, weapon.position.z])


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
	print("SPRINT: 观测朝向 yaw=%.0f° 通视=%.0f 米" % [rad_to_deg(player.rotation.y), best])


func _capture(fname: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://dev/%s.png" % fname
	var err := img.save_png(path)
	if err != OK:
		push_error("SPRINT: 保存失败 %s" % path)
	else:
		print("SPRINT: %s" % path)
