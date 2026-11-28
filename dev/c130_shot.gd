extends Node

## C130 螺旋桨视觉检查：把飞机摆成固定姿态，从三个角度各拍一张，
## 再对内侧桨盘连拍三张（间隔 0.25 秒）看桨叶相位有没有推进。
## 用法: godot --path . res://dev/c130_shot.tscn

const C130Script := preload("res://scripts/vehicles/c130.gd")


func _ready() -> void:
	GameState.skip_save_load = true
	_build_env()

	var plane: Node3D = C130Script.new()
	add_child(plane)
	plane.global_position = Vector3.ZERO
	# 机头朝 -Z 的同时向右偏 25°，方便同时看到机头锥和桨盘正面。
	plane.rotation = Vector3(0.0, deg_to_rad(25.0), 0.0)
	# 停住：_process 里 _ended 直接 return，机位保持不动方便重复取景。
	plane.set("_ended", true)

	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	cam.fov = 60.0

	# 全景：左前 3/4，看得到整机轮廓、四台短舱和桨盘。
	cam.position = Vector3(-38.0, 16.0, -34.0)
	cam.look_at(Vector3(0.0, 1.5, -4.0), Vector3.UP)
	await get_tree().process_frame
	await _capture("res://dev/c130_overview.png")

	# 正前方：机头正对镜头，四个桨盘应全部正对镜头（盘面垂直于机身纵轴）。
	cam.position = Vector3(0.0, 3.0, -42.0)
	cam.look_at(Vector3(0.0, 1.5, -4.0), Vector3.UP)
	await get_tree().process_frame
	await _capture("res://dev/c130_front.png")

	# 侧上方：看短舱与桨盘的前后位置关系。
	cam.position = Vector3(10.0, 12.0, -6.0)
	cam.look_at(Vector3(6.0, 1.5, -3.0), Vector3.UP)
	await get_tree().process_frame
	await _capture("res://dev/c130_side.png")

	# 俯视：四个桨盘应各在左右机翼上呈 2+2 分布，桨盘中心落在短舱轴线上。
	cam.fov = 55.0
	cam.position = Vector3(0.0, 46.0, 0.0)
	cam.look_at(Vector3(0.0, 0.0, -1.0), Vector3.FORWARD)
	await get_tree().process_frame
	await _capture("res://dev/c130_top.png")

	# 内侧桨盘特写：连拍三张，间隔 0.25 秒看桨叶是否在转。
	cam.fov = 40.0
	cam.position = Vector3(5.6 + 8.0, 4.6, -4.1 - 9.0)
	cam.look_at(Vector3(5.6, 1.30, -4.1), Vector3.UP)
	var props: Array = plane.get("_propellers")
	for i in 3:
		var angles: Array[String] = []
		for pr in props:
			angles.append("%.1f" % rad_to_deg((pr as Node3D).rotation.z))
		print("C130_SHOT: 桨叶相位 %s" % " / ".join(angles))
		await _capture("res://dev/c130_prop_%d.png" % i)
		await get_tree().create_timer(0.25).timeout

	print("C130_SHOT: 完成")
	get_tree().quit()


func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.42, 0.55, 0.68)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.68)
	env.ambient_light_energy = 0.8
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.3
	sun.rotation = Vector3(deg_to_rad(-48.0), deg_to_rad(35.0), 0.0)
	add_child(sun)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("C130_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("C130_SHOT: %s" % path)
