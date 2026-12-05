extends Node3D

## 房型室内特写：把三种房型各盖一栋，相机放进屋里拍一张（自带补光，白天室内太暗）。
## 用法: godot --path . res://dev/house_shot.tscn
## 产出 res://dev/four/house_*.png

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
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
	kit.add_box(root, Vector3(0, -0.08, 0), Vector3(60.0, 0.16, 60.0),
		kit.mat_simple(Color(0.75, 0.75, 0.77), "concrete", 0.25, true))
	var spots := {
		"house_4x4": Vector3(0, 0, 0),
		"house_8x4": Vector3(12, 0, 0),
		"house_2story": Vector3(24, 0, 0),
	}
	for id: String in spots:
		var holder := Node3D.new()
		holder.position = spots[id]
		root.add_child(holder)
		kit.build(holder, id, Vector3.ZERO, 0.0)
		var fill := OmniLight3D.new()
		fill.position = spots[id] + Vector3(0, 2.4, 0)
		fill.light_energy = 2.2
		fill.omni_range = 9.0
		add_child(fill)
	_cam = Camera3D.new()
	_cam.fov = 75.0
	_cam.near = 0.05
	add_child(_cam)
	_cam.current = true
	for _i in 6:
		await get_tree().process_frame
	await _shot("house_4x4", Vector3(-1.55, 2.3, 1.55), Vector3(0.6, 0.5, -1.2))
	await _shot("house_8x4_east", Vector3(12.0 - 1.1, 2.3, 1.55), Vector3(12.0 + 2.2, 0.5, -1.0))
	await _shot("house_8x4_west", Vector3(12.0 - 3.55, 2.3, 1.55), Vector3(12.0 - 2.4, 0.5, -1.2))
	await _shot("house_2story_2f", Vector3(24.0 + 1.55, 5.3, 1.55), Vector3(24.0 + 0.4, 3.4, -1.2))
	get_tree().quit(0)


func _shot(tag: String, from: Vector3, look: Vector3) -> void:
	_cam.position = from
	_cam.look_at(look, Vector3.UP)
	for _i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [OUT_DIR, tag])
	print("SHOT %s" % tag)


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
	we.environment = _env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-26, -52, 0)
	sun.light_color = Color(1.0, 0.94, 0.86)
	sun.light_energy = 1.9
	sun.shadow_enabled = true
	add_child(sun)
