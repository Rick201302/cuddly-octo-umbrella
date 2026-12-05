extends Node3D

## 道具模型特写：把 10 个接了 glb 的道具摆成一排，窗口模式下拍三张（顺光 / 逆光 / 小件近景）。
## 用法: godot --path . res://dev/prop_shot.tscn
## 产出 res://dev/four/props_*.png（dev/**/*.png 已被 .gitignore 排除）

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const TilePropsScript := preload("res://scripts/game/tile_props.gd")
const OUT_DIR := "res://dev/four"

var _cam: Camera3D
var _env: Environment


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	_setup_environment()
	var kit = TileKitScript.new()
	var root := Node3D.new()
	add_child(root)
	var ground = kit.mat_simple(Color(0.75, 0.75, 0.77), "concrete", 0.25, true)
	kit.add_box(root, Vector3(0, -0.1, 3.0), Vector3(46.0, 0.2, 26.0), ground)
	# 大件一排
	_place(kit, root, "container", Vector3(-6.0, 0, 0))
	_place(kit, root, "bus_wreck", Vector3(4.5, 0, 0))
	_place(kit, root, "car_wreck", Vector3(12.0, 0, 0))
	# 小件一排
	_place(kit, root, "sandbag", Vector3(-8.0, 0, 6.0))
	_place(kit, root, "crates", Vector3(-4.5, 0, 6.0))
	_place(kit, root, "barricade", Vector3(-1.0, 0, 6.0))
	_place(kit, root, "tire_stack", Vector3(2.0, 0, 6.0))
	_place(kit, root, "oil_drum", Vector3(4.5, 0, 6.0))
	_place(kit, root, "cable_spool", Vector3(7.0, 0, 6.0))
	_place(kit, root, "generator", Vector3(9.5, 0, 6.0))
	_cam = Camera3D.new()
	_cam.fov = 55.0
	_cam.far = 300.0
	add_child(_cam)
	_cam.current = true
	for _i in 6:
		await get_tree().process_frame
	await _shot("props_all_a", Vector3(2.0, 6.5, 19.0), Vector3(2.0, 1.0, 2.5))
	await _shot("props_all_b", Vector3(2.0, 6.5, -15.0), Vector3(2.0, 1.0, 3.0))
	await _shot("props_small", Vector3(0.8, 2.6, 12.5), Vector3(0.8, 0.7, 6.0))
	await _shot("props_bags", Vector3(-6.5, 1.8, 10.5), Vector3(-7.6, 0.4, 6.0))
	get_tree().quit(0)


func _place(kit, root: Node3D, id: String, pos: Vector3) -> void:
	var holder := Node3D.new()
	holder.position = pos
	root.add_child(holder)
	TilePropsScript.build(kit, holder, id)


func _shot(tag: String, from: Vector3, look: Vector3) -> void:
	_cam.position = from
	_cam.look_at(look, Vector3.UP)
	for _i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [OUT_DIR, tag])
	print("SHOT %s" % tag)


## 复刻 main.gd 的白天环境（程序化天空 + SKY 环境光 + AgX + 1.12 曝光）。
func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	_env = Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
	sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	sky_mat.ground_horizon_color = Color(0.34, 0.34, 0.33)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	_env.sky = sky
	_env.background_mode = Environment.BG_SKY
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_energy = 1.15
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX
	_env.tonemap_exposure = 1.12
	_env.fog_enabled = true
	_env.fog_density = 0.0018
	_env.fog_light_color = Color(0.58, 0.62, 0.66)
	we.environment = _env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-26, -52, 0)
	sun.light_color = Color(1.0, 0.94, 0.86)
	sun.light_energy = 1.9
	sun.light_angular_distance = 0.6
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 180.0
	sun.shadow_blur = 1.1
	sun.shadow_normal_bias = 1.0
	add_child(sun)
