extends Node3D

## 直升机进场/离场截图：在一个空场地上真跑一次支援，按时间点拍 6 张。
## 检查点：进场是"压着下滑角切进来"、进圈后是侧飞、离场是一条压坡度的弧线。
##
## 用法: godot --path . res://dev/heli_flight_shot.tscn

const HELI_POS := Vector3(0.0, 0.0, 0.0)


func _ready() -> void:
	GameState.skip_save_load = true
	_build_env()
	# 摄像机跟着机体走（每张图重新摆位），否则进场时它在 60 米外只有几个像素。
	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	cam.fov = 50.0

	Support._run_heli_strike(HELI_POS, true, false, 0)
	# 时间点：4.5 秒（刚进场）、7 秒（下滑段）、10 秒（进圈侧飞）、
	# 18 秒（开始离场）、21 秒（转弯弧线中）、24 秒（爬升脱离）。
	var stamps: Array = [4.5, 7.0, 10.0, 18.0, 21.0, 24.0]
	var last := 0.0
	for stamp: float in stamps:
		await get_tree().create_timer(stamp - last).timeout
		last = stamp
		var heli := get_tree().current_scene.find_child("SupportHeli", true, false) as Node3D
		if heli != null:
			var pos := heli.global_position
			cam.position = pos + Vector3(26.0, 8.0, 30.0)
			cam.look_at(pos, Vector3.UP)
			await get_tree().process_frame
		await _capture("res://dev/heli_flight_%04.1f.png" % stamp)
	print("HELI_FLIGHT_SHOT: 完成")
	get_tree().quit()


func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.52, 0.60, 0.70)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.66)
	env.ambient_light_energy = 0.9
	# 不开雾：截图要看清姿态，雾会把机体糊掉一整片白。
	env.fog_enabled = false
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.4
	sun.rotation = Vector3(deg_to_rad(-42.0), deg_to_rad(120.0), 0.0)
	add_child(sun)
	# 地面：一块 400×400 的灰板，铺一排 20 米高的柱子当参照物。
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(400, 400)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.30, 0.31, 0.29)
	plane.material = mat
	ground.mesh = plane
	add_child(ground)
	for i in 7:
		var pillar := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(6.0, 20.0, 6.0)
		var pmat := StandardMaterial3D.new()
		pmat.albedo_color = Color(0.24, 0.25, 0.23)
		box.material = pmat
		pillar.mesh = box
		pillar.position = Vector3(-60.0 + 20.0 * float(i), 10.0, -50.0)
		add_child(pillar)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("HELI_FLIGHT_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("HELI_FLIGHT_SHOT: %s" % path)
