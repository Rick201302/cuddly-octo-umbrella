extends Node3D

## 临时验收场景（factory-facade 自用，验收完删除）。
## 用法: gml_engine.exe --path . res://dev/ff_shot.tscn --windowed --resolution 1600x900

const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

var _cam: Camera3D
var _sun: DirectionalLight3D
var _env: Environment


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	_setup_environment()
	var data: Dictionary = Ind04GenScript.new().build("medium")
	var zones: Dictionary = data.get("zones", {})
	var hall: Dictionary = zones.get("hall", {})
	var yard: Dictionary = zones.get("yard", {})
	data["debug_no_merge"] = true
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()
	await get_tree().create_timer(1.2).timeout

	var hx := float(hall.get("x", 0))
	var hz := float(hall.get("z", 0))
	var hw := float(hall.get("w", 0))
	var hd := float(hall.get("d", 0))
	var yx := float(yard.get("x", 0))
	var yz := float(yard.get("z", 0))
	var yd := float(yard.get("d", 0))

	# 1) 东南角看厂房外墙与南门
	await _shot(Vector3(hx + hw * 0.35, 6.0, hz + hd + 26.0),
		Vector3(hx + hw * 0.35, 4.0, hz + hd), "res://dev/ff_south.png")
	# 2) 北墙近看卷帘门
	await _shot(Vector3(hx + hw * 0.17, 2.6, hz - 15.0),
		Vector3(hx + hw * 0.17, 2.2, hz), "res://dev/ff_north.png")
	# 3) 东墙装卸区
	await _shot(Vector3(yx + 20.0, 5.0, yz + yd * 0.45),
		Vector3(hx + hw, 3.4, yz + yd * 0.45), "res://dev/ff_east.png")
	# 4) 西南角楼（塔身与贴板交接）
	await _shot(Vector3(hx - 17.0, 8.5, hz + hd + 12.0),
		Vector3(hx - 1.6, 4.2, hz + hd - 1.6), "res://dev/ff_tower.png")
	# 4b) 装卸雨棚平视（看是否悬空/穿板）
	await _shot(Vector3(yx + 9.0, 2.6, yz + yd * 0.2),
		Vector3(hx + hw, 3.9, yz + yd * 0.2), "res://dev/ff_canopy.png")
	# 5) 屋面通风罩（略高，俯一点看屋顶）
	await _shot(Vector3(hx + hw * 0.15, 16.0, hz + hd * 0.9),
		Vector3(hx + hw * 0.5, 7.5, hz + hd * 0.45), "res://dev/ff_roof.png")
	# 6) 南门正脸（看厂牌与卷帘门）
	await _shot(Vector3(hx + hw * 0.5, 3.4, hz + hd + 12.0),
		Vector3(hx + hw * 0.5, 3.6, hz + hd), "res://dev/ff_door.png")

	print("FF_SHOT: 完成")
	get_tree().quit(0)


func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	_env = Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
	sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	sky_mat.ground_horizon_color = Color(0.34, 0.34, 0.33)
	sky_mat.ground_bottom_color = Color(0.09, 0.09, 0.09)
	sky_mat.sky_curve = 0.11
	sky_mat.ground_curve = 0.04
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
	_env.fog_sky_affect = 0.3
	_env.ssao_enabled = true
	_env.ssao_radius = 1.2
	_env.ssao_intensity = 2.0
	we.environment = _env
	add_child(we)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-26, -52, 0)
	_sun.light_color = Color(1.0, 0.94, 0.86)
	_sun.light_energy = 1.9
	_sun.light_angular_distance = 0.6
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = 180.0
	add_child(_sun)
	_cam = Camera3D.new()
	_cam.fov = 66.0
	_cam.far = 500.0
	add_child(_cam)
	_cam.make_current()


func _shot(pos: Vector3, target: Vector3, path: String) -> void:
	_cam.position = pos
	_cam.look_at(target, Vector3.UP)
	for _i in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("FF_SHOT: %s err=%d %dx%d" % [path, err, img.get_width(), img.get_height()])
