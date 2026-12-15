extends Node3D

## 临城街区取景：建一张预设图，摆相机拍街景，用于对比外立面改造前后。
## 用法: godot --path . res://dev/district_shot.tscn   （非 headless，需要真实渲染）
## 输出: dev/shots/district_<name>.png

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

const PRESET := "临城街区_small"


func _ready() -> void:
	GameState.skip_save_load = true
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var data: Dictionary = MapStoreScript.load_named(PRESET)
	if data.is_empty():
		push_error("SHOT: 预设读取失败 " + PRESET)
		get_tree().quit(1)
		return
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()
	while grid.get("cover_validation_done") != true:
		await get_tree().physics_frame
	_make_env()
	for i in 4:
		await get_tree().process_frame
	var spawn: Vector3 = grid.player_spawn
	var views := [
		{"name": "a_street", "pos": spawn + Vector3(0.0, 1.7, 6.0), "look": spawn + Vector3(0.0, 1.5, -8.0)},
		{"name": "b_cross", "pos": spawn + Vector3(9.0, 1.7, 2.0), "look": spawn + Vector3(-6.0, 1.5, -6.0)},
		{"name": "c_aerial", "pos": spawn + Vector3(14.0, 16.0, 18.0), "look": spawn + Vector3(0.0, 0.0, -4.0)},
		{"name": "d_close", "pos": spawn + Vector3(-4.0, 1.6, -2.0), "look": spawn + Vector3(-9.0, 2.6, -10.0)},
	]
	DirAccess.make_dir_recursive_absolute("res://dev/shots")
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.near = 0.05
	cam.far = 400.0
	cam.current = true
	add_child(cam)
	for v in views:
		cam.position = v["pos"]
		cam.look_at(v["look"], Vector3.UP)
		for i in 6:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path := "res://dev/shots/district_%s.png" % v["name"]
		img.save_png(path)
		print("SHOT: ", path)
	get_tree().quit()


func _make_env() -> void:
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.29, 0.42, 0.62)
	sm.sky_horizon_color = Color(0.72, 0.74, 0.76)
	sm.ground_bottom_color = Color(0.20, 0.19, 0.18)
	sky.sky_material = sm
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.glow_enabled = true
	env.glow_intensity = 0.25
	env.ssao_enabled = true
	env.fog_enabled = true
	env.fog_light_color = Color(0.62, 0.66, 0.70)
	env.fog_density = 0.004
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-42.0, 34.0, 0.0)
	sun.light_energy = 1.35
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 160.0
	add_child(sun)
