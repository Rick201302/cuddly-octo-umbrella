extends Node3D

## 沙丘件近景：单独摆一段土坎，近拍脊端、脊顶和坡脚，
## 用来查端面是不是黑的（法线反了 / 阴影瑕疵）。
## 用法: godot --path . res://dev/dune_close_shot.tscn
## 产出 res://dev/four/dune_close_*.png

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const OUT_DIR := "res://dev/four"

var _cam: Camera3D


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	_setup_environment()
	var kit = TileKitScript.new()
	var root := Node3D.new()
	add_child(root)
	for gx in range(-4, 9):
		for gy in range(-4, 5):
			kit.build(root, "ground_sand", Vector3(gx * 4.0, 0.0, gy * 4.0), 0.0)
	# 脊顶 4 格（x=0..12），南北两条陡坡，东端一个收口坡
	for gx in range(0, 4):
		if gx == 0:
			kit.build(root, "dune_crest_cap", Vector3(gx * 4.0, 0.0, 0.0), 0.0)
		elif gx == 3:
			kit.build(root, "dune_crest_cap", Vector3(gx * 4.0, 0.0, 0.0), PI)
		else:
			kit.build(root, "dune_crest", Vector3(gx * 4.0, 0.0, 0.0), 0.0)
		kit.build(root, "dune_slope", Vector3(gx * 4.0, 0.0, -4.0), PI)
		kit.build(root, "dune_slope", Vector3(gx * 4.0, 0.0, 4.0), 0.0)
	kit.build(root, "dune_slope", Vector3(-4.0, 0.0, 0.0), PI * 1.5)
	kit.build(root, "dune_slope", Vector3(16.0, 0.0, 0.0), PI * 0.5)
	_cam = Camera3D.new()
	_cam.fov = 50.0
	_cam.far = 400.0
	add_child(_cam)
	_cam.current = true
	for _i in 6:
		await get_tree().process_frame
	# 东端收口：从东边看脊端
	await _shot("dune_close_end", Vector3(26.0, 4.0, 6.0), Vector3(15.0, 1.6, 0.0))
	# 对照：关掉平行光阴影，黑楔形若消失就是影子，若还在就是反面/破面。
	var sun := get_tree().get_first_node_in_group("__none__")
	for node in get_children():
		if node is DirectionalLight3D:
			(node as DirectionalLight3D).shadow_enabled = false
	await _shot("dune_close_noshadow", Vector3(26.0, 4.0, 6.0), Vector3(15.0, 1.6, 0.0))
	# 脊顶：低角度看脊线起伏
	await _shot("dune_close_crest", Vector3(6.0, 3.2, 9.0), Vector3(6.0, 2.2, 0.0))
	# 俯视脊端
	await _shot("dune_close_top", Vector3(16.0, 14.0, 8.0), Vector3(15.0, 1.0, 0.0))
	get_tree().quit(0)


func _shot(tag: String, from: Vector3, look: Vector3) -> void:
	_cam.position = from
	_cam.look_at(look, Vector3.UP)
	for _i in 5:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [OUT_DIR, tag])
	print("SHOT %s" % tag)


func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
	sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	sky_mat.ground_horizon_color = Color(0.34, 0.34, 0.33)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.12
	env.fog_enabled = false
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, -46.0, 0.0)
	sun.light_color = Color(1.0, 0.94, 0.86)
	sun.light_energy = 1.9
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 160.0
	sun.shadow_blur = 1.1
	sun.shadow_normal_bias = 1.0
	add_child(sun)
