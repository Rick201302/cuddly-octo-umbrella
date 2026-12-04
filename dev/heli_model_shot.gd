extends Node

## 直升机模型取景探针（新模型验收用）：把机体摆在原点，用轨道相机从几个固定角度拍，
## 另外拍两张「可隐藏部件」的对照图（关炮手 / 关外挂架+武器）。
## 用法: godot --path . res://dev/heli_model_shot.tscn

var _world_env: WorldEnvironment


func _ready() -> void:
	GameState.skip_save_load = true
	_build_env()
	# LightControl 在启动后 1 秒左右往环境里写一次画质档（含体积雾/辉光），
	# 先等它写完再拍，否则第一张永远是雾蒙蒙的。
	await get_tree().create_timer(1.3).timeout

	# 一架满挂状态的机体，悬停在原点之上 3.2 米（相机绕它转）。
	var heli: Node3D = Support._build_helicopter(-1.0)
	add_child(heli)
	heli.position = Vector3(0.0, 3.2, 0.0)

	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	cam.fov = 45.0
	var target := Vector3(0.0, 3.6, 0.0)

	# 六视图：方位角（度，0 = 正后方 +Z）、仰角（度）、距离。
	var views := [
		["model_front_left", 215.0, 16.0, 11.6],
		["model_left", 270.0, 9.0, 11.6],
		["model_rear_left", 130.0, 17.0, 11.6],
		["model_top", 240.0, 55.0, 13.6],
		["model_nose", 180.0, 7.0, 11.0],
		["model_gunner_close", 250.0, 4.0, 5.6],
		["model_pylon_left", 255.0, -8.0, 5.0],
		["model_pylon_right", 105.0, -8.0, 5.0],
	]
	for v in views:
		_place(cam, target, float(v[1]), float(v[2]), float(v[3]))
		await _capture("res://dev/%s.png" % String(v[0]))

	# 对照：关掉炮手（火力会自动改到挂架武器上，见 _heli_attack_mount）。
	Support.set_heli_part_visible(heli, Support.HELI_PART_GUNNER, false)
	_place(cam, target, 250.0, 10.0, 9.0)
	await _capture("res://dev/model_no_gunners.png")
	Support.set_heli_part_visible(heli, Support.HELI_PART_GUNNER, true)

	# 对照：只留机体（外挂架 + 武器全关）。
	Support.set_heli_part_visible(heli, Support.HELI_PART_PYLON, false)
	Support.set_heli_part_visible(heli, Support.HELI_PART_WEAPON, false)
	_place(cam, target, 250.0, 10.0, 9.0)
	await _capture("res://dev/model_bare.png")

	print("HELI_MODEL_SHOT: 完成")
	get_tree().quit()


func _place(cam: Camera3D, target: Vector3, azimuth_deg: float, elevation_deg: float,
		radius: float) -> void:
	var az := deg_to_rad(azimuth_deg)
	var el := deg_to_rad(elevation_deg)
	cam.position = target + Vector3(sin(az) * cos(el), sin(el), cos(az) * cos(el)) * radius
	cam.look_at(target, Vector3.UP)


func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.20, 0.40, 0.72)
	sky_mat.sky_horizon_color = Color(0.74, 0.80, 0.88)
	sky_mat.ground_horizon_color = Color(0.56, 0.54, 0.50)
	sky_mat.ground_bottom_color = Color(0.22, 0.21, 0.20)
	sky_mat.sun_angle_max = 12.0
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.12
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.1
	env.adjustment_saturation = 1.0
	# 探针必须显式关掉这些：LightControl 自动加载会往当前场景的环境里写
	# glow / SSIL / SDFGI / 体积雾，那是给真实地图调的；拿来拍模型会把黑色洗成灰。
	env.glow_enabled = false
	env.ssil_enabled = false
	env.sdfgi_enabled = false
	env.volumetric_fog_enabled = false
	env.fog_enabled = false
	_world_env = WorldEnvironment.new()
	_world_env.environment = env
	add_child(_world_env)
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.5
	sun.rotation = Vector3(deg_to_rad(-42.0), deg_to_rad(-35.0), 0.0)
	add_child(sun)


## LightControl 每秒往环境里回写一次画质档参数，拍照前把它们按上面的设定按回去。
func _settle_env() -> void:
	var env := _world_env.environment
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.12
	env.glow_enabled = false
	env.ssil_enabled = false
	env.sdfgi_enabled = false
	env.volumetric_fog_enabled = false
	env.fog_enabled = false


func _capture(path: String) -> void:
	# LightControl 每秒回写一次画质档参数，所以拍照前连续两帧都按回去，
	# 等它真正进到渲染里再取图（一帧不够，会拍到上一帧的雾/泛光）。
	_settle_env()
	await get_tree().process_frame
	_settle_env()
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("HELI_MODEL_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("HELI_MODEL_SHOT: %s" % path)
