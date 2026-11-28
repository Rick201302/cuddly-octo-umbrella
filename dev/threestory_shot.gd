extends Node3D

## 三层公寓视觉验收：空地上摆一栋 house_3story，从 1F 室内 / 2F 室内 / 3F 室内 / 屋面
## 各拍一张（相机放在人眼高度 1.6 米），看隔墙门洞、家具、楼梯口、屋面洞口。
## 必须带窗口跑（headless 下 get_image() 拿不到渲染结果）：
##   godot --path D:\deepseek\AI_NAS\TacticalStrike --log-file dev\threestory_shot.log res://dev/threestory_shot.tscn

const TileKitScript := preload("res://scripts/game/tile_kit.gd")

var _kit


func _ready() -> void:
	GameState.skip_save_load = true
	_kit = TileKitScript.new()
	_build_env()
	# 一整块地面 + 一栋楼
	_kit.add_box(self, Vector3(0, -0.14, 0), Vector3(40, 0.24, 40),
		_kit.mat_simple(Color(0.24, 0.24, 0.25), "asphalt", 0.2))
	_kit.build(self, "house_3story", Vector3.ZERO, 0.0)

	var cam := Camera3D.new()
	cam.fov = 78.0
	cam.near = 0.04
	cam.far = 400.0
	add_child(cam)
	cam.current = true
	# 室内补光：只给截图用，几何本身每间房有自己的顶灯。
	var torch := OmniLight3D.new()
	torch.light_energy = 1.5
	torch.omni_range = 8.0
	torch.light_color = Color(1.0, 0.95, 0.88)
	add_child(torch)

	var shots := [
		# 1F：站在门厅西南角往西北看，能同时看到东侧隔墙的门洞和西侧客厅
		["3s_1f", Vector3(1.55, 1.62, 2.60), Vector3(-2.40, 1.15, -1.80), true],
		# 2F：走廊南段往北看，正对两间卧室的门洞
		["3s_2f", Vector3(1.55, 3.0 + 1.62, 2.70), Vector3(-2.20, 3.0 + 1.15, -2.20), true],
		# 3F：南侧阁楼往西北看储物间的门
		["3s_3f", Vector3(1.40, 6.0 + 1.62, 2.80), Vector3(-2.60, 6.0 + 1.05, -2.00), true],
		# 屋面：站在洞口南侧往北下看，直接看梯 3 从洞口里升上来（顶楼能上的证据）
		["3s_roof", Vector3(2.95, 9.0 + 2.10, 2.20), Vector3(3.00, 7.60, -2.60), false],
		# 屋面上方俯看整片屋面（复核洞口位置、女儿墙闭合、屋面满铺）
		["3s_roof2", Vector3(-2.40, 9.0 + 4.60, 3.60), Vector3(1.20, 9.0, -1.20), false],
	]
	for shot in shots:
		cam.position = shot[1]
		cam.look_at(shot[2], Vector3.UP)
		var use_torch: bool = shot[3]
		torch.visible = use_torch
		torch.position = shot[1]
		await _settle(14)
		print("THREESTORY_SHOT: %s cam=%s" % [String(shot[0]), str(cam.global_position)])
		await _capture("res://dev/%s.png" % String(shot[0]))

	print("THREESTORY_SHOT: 完成")
	get_tree().quit()


## 天空 + 平行光（参数照抄 dune_shot 的白天档），雾全关。
func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
	sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	sky_mat.ground_bottom_color = Color(0.12, 0.11, 0.09)
	sky_mat.ground_horizon_color = Color(0.52, 0.47, 0.38)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 0.85
	env.fog_enabled = false
	env.volumetric_fog_enabled = false
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.05
	env.ssao_enabled = true
	env.ssao_radius = 1.0
	env.ssao_intensity = 1.8
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 2.0
	sun.light_color = Color(1.0, 0.95, 0.88)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 90.0
	sun.rotation_degrees = Vector3(-42.0, -38.0, 0.0)
	add_child(sun)


func _settle(frames: int) -> void:
	for _i in frames:
		await get_tree().process_frame


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("THREESTORY_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("THREESTORY_SHOT: %s" % path)
