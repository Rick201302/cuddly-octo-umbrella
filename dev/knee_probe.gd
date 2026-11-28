extends Node

## 一次性探针（跑完删）：强制一个敌人全蹲，打印关节角 + 鞋底高度 + 头高，
## 确认蹲姿是"真屈膝"（大腿前摆 > 40°、小腿后折、鞋底仍贴地），并拍两张近景截图。
## 用法: godot --path . res://dev/knee_probe.tscn   （要截图，所以不能 headless）


func _ready() -> void:
	GameState.test_invincible = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout

	# 部署界面会挡镜头，直接藏掉；HUD 也一起收起来，画面里只剩人形。
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.visible = false
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = false

	var squad = main.get_node_or_null("Squad")
	if squad == null or squad.enemies.is_empty():
		print("PROBE: 没有敌人")
		get_tree().quit(1)
		return
	var enemy: EnemyAgent = null
	for e in squad.enemies:
		if is_instance_valid(e) and not e.is_dead():
			enemy = e
			break
	if enemy == null:
		print("PROBE: 没有活着的敌人")
		get_tree().quit(1)
		return

	# 冻住 AI，免得它自己把 _crouch 拉回去；姿态由我们手写。
	enemy.set_physics_process(false)
	var skel: Skeleton3D = enemy.rig.skeleton
	print("PROBE: 骨头数=%d 名字=%s" % [skel.get_bone_count(), _bone_names(skel)])

	enemy._crouch = 0.0
	enemy._apply_crouch_pose()
	await get_tree().physics_frame
	await get_tree().physics_frame
	enemy._crouch = 0.0
	enemy._apply_crouch_pose()
	_report("站姿", enemy, skel)
	await _shoot(enemy, "res://dev/knee_shot_stand.png", 2.6, 0.0)

	enemy._crouch = 1.0
	enemy._apply_crouch_pose()
	await get_tree().physics_frame
	await get_tree().physics_frame
	enemy._crouch = 1.0
	enemy._apply_crouch_pose()
	_report("全蹲", enemy, skel)
	await _shoot(enemy, "res://dev/knee_shot.png", 2.2, 0.0)
	await _shoot(enemy, "res://dev/knee_shot_side.png", 3.0, PI * 0.5)
	await _shoot(enemy, "res://dev/knee_shot_side2.png", 3.0, -PI * 0.5)
	get_tree().quit(0)


func _bone_names(skel: Skeleton3D) -> String:
	var out := PackedStringArray()
	for i in skel.get_bone_count():
		out.append("%s(父:%s)" % [skel.get_bone_name(i), skel.get_bone_name(skel.get_bone_parent(i))])
	return " ".join(out)


func _report(tag: String, enemy: EnemyAgent, skel: Skeleton3D) -> void:
	var thigh := rad_to_deg(skel.get_bone_pose_rotation(skel.find_bone("thigh_l")).get_euler().x)
	var shin := rad_to_deg(skel.get_bone_pose_rotation(skel.find_bone("shin_l")).get_euler().x)
	var foot := rad_to_deg(enemy.left_foot.rotation.x)
	# 脚下的地面参考就是 CharacterBody3D 原点（胶囊底面），模型根蹲下会低于它。
	var ground := enemy.global_position.y
	print("PROBE: %s 大腿=%.1f° 小腿=%.1f° 脚掌补偿=%.1f° 鞋底高出地面=%.3f 头高=%.3f 模型根=%.3f" % [
		tag, thigh, shin, foot, _lowest_y(enemy.left_foot) - ground,
		enemy.head.global_position.y - ground, enemy.body_root.global_position.y - ground])


## 节点下所有 MeshInstance3D 的最低世界 y（鞋底）。
func _lowest_y(node: Node3D) -> float:
	var low := INF
	for child in node.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			if mi.mesh == null:
				continue
			var aabb: AABB = mi.get_aabb()
			for i in 8:
				low = minf(low, (mi.global_transform * aabb.get_endpoint(i)).y)
		elif child is Node3D:
			low = minf(low, _lowest_y(child as Node3D))
	return low


## 在敌人正面（yaw 偏移）摆一台相机拍近景。
func _shoot(enemy: EnemyAgent, path: String, dist: float, yaw: float) -> void:
	var cam := Camera3D.new()
	add_child(cam)
	var fwd: Vector3 = -enemy.global_basis.z
	fwd = fwd.rotated(Vector3.UP, yaw)
	cam.global_position = enemy.global_position + fwd * dist + Vector3(0.0, 0.75, 0.0)
	cam.look_at(enemy.global_position + Vector3(0.0, 0.7, 0.0), Vector3.UP)
	cam.current = true
	cam.fov = 42.0
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("PROBE: 截图 %s -> %s" % [path, error_string(img.save_png(path))])
	cam.queue_free()
