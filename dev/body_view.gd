extends Node3D
## 人物模型特写：近景多角度，用来肉眼判断模型精致度（头/躯干/手/腿/装备）。
## 用法: godot --path . res://dev/body_view.tscn

func _ready() -> void:
	var cam := Camera3D.new()
	cam.fov = 32.0
	add_child(cam)
	cam.current = true
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.6
	sun.rotation_degrees = Vector3(-38, -42, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.30, 0.31, 0.33)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.82, 0.84, 0.88)
	env.ambient_light_energy = 0.75
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# 地面：没有地面阴影会飘，地面反光也能衬出靴子。
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(20, 20)
	ground.mesh = plane
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.36, 0.36, 0.37)
	gmat.roughness = 0.95
	ground.material_override = gmat
	add_child(ground)

	var rp := RemotePlayer.new()
	add_child(rp)
	rp.apply_state(Vector3.ZERO, 0.0, 100.0, false, "akm",
		0.0, 0.0, false, {}, "scope4x")
	await get_tree().create_timer(0.5).timeout

	# 正面全身
	cam.position = Vector3(1.2, 1.25, 3.4)
	cam.look_at(Vector3(0.0, 0.95, 0.0))
	await _capture("body_front")

	# 侧前方上半身特写
	cam.position = Vector3(0.95, 1.5, 1.45)
	cam.look_at(Vector3(0.0, 1.32, 0.0))
	await _capture("body_upper")

	# 侧后方全身
	cam.position = Vector3(-2.6, 1.3, -1.9)
	cam.look_at(Vector3(0.0, 0.95, 0.0))
	await _capture("body_back")

	# 腿脚特写
	cam.position = Vector3(0.9, 0.45, 1.6)
	cam.look_at(Vector3(0.0, 0.38, 0.0))
	await _capture("body_legs")

	get_tree().quit(0)


func _capture(fname: String) -> void:
	await get_tree().create_timer(0.25).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/%s.png" % fname)
	print("BODYVIEW: res://dev/%s.png" % fname)
