extends Node

## 封面拍摄探针：进游戏、隐藏 HUD、拍 1920×1080 的电影机位。
## 用法: godot --path . res://dev/cover_shot.tscn
##
## A 第一人称顺光街景 / B 第一人称逆光 / C 第三人称士兵剪影（最像封面）。

func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(2.0).timeout

	var hud = main.get("hud")
	if hud is CanvasLayer:
		hud.visible = false
	if deploy is CanvasLayer:
		deploy.visible = false
	var crosshair = main.get_node_or_null("Crosshair")
	if crosshair is CanvasLayer:
		crosshair.visible = false

	var player: Node3D = main.get_node("Player") as Node3D
	var sun: DirectionalLight3D = null
	for node in main.find_children("*", "DirectionalLight3D", true, false):
		sun = node as DirectionalLight3D
		break

	var to_sun := Vector3(0, 0, -1)
	if sun != null:
		to_sun = -sun.global_transform.basis.z
		to_sun.y = 0.0
		to_sun = to_sun.normalized()

	# A：顺光，拍建筑与武器（正面光，细节最清楚）。
	var away := -to_sun
	player.global_position = _open_street_point(player, away)
	player.rotation.y = atan2(-away.x, -away.z)
	player.set("_pitch", -0.05)
	await get_tree().create_timer(0.8).timeout
	await _shoot("res://dev/cover_a.png")

	# B：逆光，太阳在正前方（光晕 + 剪影）。
	player.global_position = _open_street_point(player, to_sun)
	player.rotation.y = atan2(-to_sun.x, -to_sun.z)
	player.set("_pitch", -0.02)
	await get_tree().create_timer(0.8).timeout
	await _shoot("res://dev/cover_b.png")

	# C：第三人称士兵剪影——一个敌人站在街心，太阳在他背后，相机从侧后方低角度拍。
	var soldier: Node3D = _first_enemy(main)
	if soldier != null:
		soldier.set_physics_process(false)
		soldier.global_position = player.global_position + to_sun * 7.0
		soldier.rotation.y = atan2(to_sun.x, to_sun.z)
		var cam := Camera3D.new()
		cam.fov = 50.0
		main.add_child(cam)
		var side := Vector3(-to_sun.z, 0.0, to_sun.x)
		# 相机站到士兵左侧再看他：士兵自然落在画面右三分之一，左边留给标题。
		cam.global_position = soldier.global_position - to_sun * 5.8 - side * 1.8 + Vector3(0, 1.25, 0)
		cam.look_at(soldier.global_position + Vector3(0, 1.0, 0))
		cam.current = true
		await get_tree().create_timer(0.8).timeout
		await _shoot("res://dev/cover_c.png")

	get_tree().quit(0)


## 从 encounter 或组里拿第一个敌人。
func _first_enemy(main: Node) -> Node3D:
	var squad = main.get("squad")
	if squad != null:
		var raw = squad.get("enemies")
		if raw is Array:
			for e in raw:
				if e is Node3D and is_instance_valid(e):
					return e
	for e in get_tree().get_nodes_in_group("enemies"):
		if e is Node3D:
			return e
	for e in get_tree().get_nodes_in_group("enemy"):
		if e is Node3D:
			return e
	return null


## 沿通视方向找一段空旷街面：站在街心，前方 45 米没有墙。
func _open_street_point(player: Node3D, dir: Vector3) -> Vector3:
	var space := player.get_world_3d().direct_space_state
	var eye := player.global_position + Vector3(0, 1.55, 0)
	var query := PhysicsRayQueryParameters3D.create(eye, eye + dir * 45.0)
	query.collision_mask = 1
	query.exclude = [player.get_rid()]
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return player.global_position
	var wall: Vector3 = hit["position"]
	var dist := eye.distance_to(wall)
	var back := clampf(dist - 22.0, 0.0, 16.0)
	return player.global_position + dir * back


func _shoot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("COVER: %s %dx%d" % [path, img.get_width(), img.get_height()])
