extends Node3D
## 第三人称姿态实拍：站 / 蹲 / 蹲+侧身，用来肉眼确认手臂、枪和脚的关系。
## 用法: godot --path . res://dev/pose_view.tscn

func _ready() -> void:
	var cam := Camera3D.new()
	cam.fov = 45.0
	add_child(cam)
	cam.current = true
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.8
	sun.rotation_degrees = Vector3(-40, -50, 0)
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.28, 0.29, 0.31)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.8, 0.8, 0.8)
	env.ambient_light_energy = 0.7
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var rp := RemotePlayer.new()
	add_child(rp)
	rp.apply_state(Vector3.ZERO, 0.0, 100.0, false, "akm",
		0.0, 0.0, false, {}, "scope4x")

	cam.position = Vector3(2.6, 1.65, 2.9)
	cam.look_at(Vector3(0.0, 1.1, 0.0))
	await get_tree().create_timer(0.5).timeout
	await _capture("pose_stand")

	rp.apply_state(Vector3.ZERO, 0.0, 100.0, false, "akm",
		0.0, 1.0, false, {}, "scope4x")
	await get_tree().create_timer(0.6).timeout
	await _capture("pose_crouch")

	rp.apply_state(Vector3.ZERO, 0.0, 100.0, false, "akm",
		1.0, 1.0, false, {}, "scope4x")
	await get_tree().create_timer(0.6).timeout
	await _capture("pose_crouch_lean")
	get_tree().quit(0)


func _capture(name: String) -> void:
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/%s.png" % name)
	print("POSEVIEW: res://dev/%s.png" % name)
