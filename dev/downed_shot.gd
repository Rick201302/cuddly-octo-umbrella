extends Node3D

## 倒地姿态视觉检查：直接拿一个 Player，倒地后从玩家自己的相机拍几张
## （平视前方 / 低头看自己 / 回头看身体），再从侧上方拍一张确认模型真的趴平。

var player: Player
var side_cam: Camera3D


func _ready() -> void:
	GameState.skip_save_load = true

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.38, 0.46, 0.58)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.58, 0.64)
	env.ambient_light_energy = 0.35
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.4
	sun.rotation_degrees = Vector3(-50, -35, 0)
	sun.shadow_enabled = true
	add_child(sun)

	var ground := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(60.0, 0.2, 60.0)
	ground.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.30, 0.30, 0.28)
	mat.roughness = 0.9
	ground.material_override = mat
	ground.position = Vector3(0, -0.1, 0)
	add_child(ground)

	# 地面必须有碰撞，否则玩家会一路掉到地面网格下面去。
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(60.0, 0.2, 60.0)
	shape.shape = box_shape
	body.add_child(shape)
	body.position = Vector3(0, -0.1, 0)
	add_child(body)

	# 两根 1 米高的柱子当尺度参考：低头时能看出眼高只有柱子的五分之一。
	for z in [-3.0, -6.0]:
		var post := MeshInstance3D.new()
		var pb := BoxMesh.new()
		pb.size = Vector3(0.12, 1.0, 0.12)
		post.mesh = pb
		var pm := StandardMaterial3D.new()
		pm.albedo_color = Color(0.75, 0.62, 0.35)
		post.material_override = pm
		post.position = Vector3(-1.2, 0.5, z)
		add_child(post)

	player = Player.new()
	player.name = "ShotPlayer"
	add_child(player)
	await get_tree().process_frame
	await get_tree().process_frame
	player.camera.current = true

	player.health = 60.0
	player.blood = 1400.0
	player._enter_downed()
	await get_tree().create_timer(1.0).timeout

	# 一：平视前方，看视点是否贴地、地面在画面里占多少。
	player.head.rotation.x = 0.0
	await _capture("res://dev/downed_fwd.png")
	print("DOWNEDSHOT: cam=%s rot=%s head=%s body=%s torso=%s" % [
		player.camera.global_position, player.camera.global_rotation_degrees,
		player.head.global_position, player.body.global_position,
		player._body_torso.global_position])
	for i in player._body_hips.size():
		print("DOWNEDSHOT: limb %d hip=%s knee=%s foot=%s" % [
			i, player._body_hips[i].global_position,
			player._body_knees[i].global_position, player._body_feet[i].global_position])

	# 二：低头，看自己趴在地上的身体。
	player.head.rotation.x = -0.95
	await _capture("res://dev/downed_down.png")

	# 三：回头看身体：头转 180 度，确认躯干与腿是平铺在地上的。
	player.head.rotation.x = -0.35
	player.head.rotation.y = PI
	await _capture("res://dev/downed_back.png")

	# 四：侧上方看整具模型，确认是趴平而不是斜插在地上。
	player.head.rotation.y = 0.0
	player.camera.current = false
	side_cam = Camera3D.new()
	side_cam.fov = 40.0
	add_child(side_cam)
	side_cam.current = true
	var focus: Vector3 = player.body.global_position
	side_cam.position = focus + Vector3(2.0, 0.85, -1.3)
	side_cam.look_at(focus)
	await _capture("res://dev/downed_side.png")

	# 五：起身后侧看，确认复原（对比用）。
	player.revive_from_downed(40.0)
	await get_tree().create_timer(0.4).timeout
	var focus2: Vector3 = player.global_position + Vector3(0.0, 0.9, 0.0)
	side_cam.position = focus2 + Vector3(2.6, 0.4, 2.0)
	side_cam.look_at(focus2)
	await _capture("res://dev/downed_stand.png")

	print("DOWNEDSHOT: 完成")
	get_tree().quit(0)


func _capture(path: String) -> void:
	await get_tree().create_timer(0.25).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("DOWNEDSHOT: %s" % path)
