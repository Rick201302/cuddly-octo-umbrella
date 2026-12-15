extends Node3D

## 临城街区的门扇取景：建图 → 挂 DoorSystem → 拍关门/开门同一机位，验证门扇几何与开合。
## 用法: gml_engine.exe --path . res://dev/door_shot.tscn   （非 headless）
## 输出: dev/shots/door_closed.png / door_open.png

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const DoorSystemScript := preload("res://scripts/game/door_system.gd")

const PRESET := "临城街区_medium"


func _ready() -> void:
	GameState.skip_save_load = true
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var data: Dictionary = MapStoreScript.load_named(PRESET)
	if data.is_empty():
		push_error("DOORSHOT: 预设读取失败 " + PRESET)
		get_tree().quit(1)
		return
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()
	while grid.get("cover_validation_done") != true:
		await get_tree().physics_frame
	var doors = DoorSystemScript.new()
	grid.add_child(doors)
	await get_tree().create_timer(1.2).timeout
	var count: int = doors.door_count()
	print("DOORSHOT: doors=", count)
	var leaves: Array = doors.get("_doors")
	if leaves.is_empty():
		push_error("DOORSHOT: 没有门")
		get_tree().quit(1)
		return
	var leaf = leaves[0]
	var hinge: Node3D = leaf.get("hinge")
	var hp := hinge.global_position
	var yaw := float(leaf.get("closed_yaw"))
	# 门扇朝外（-z 侧）的法线
	var normal := Vector3(sin(yaw), 0.0, cos(yaw))
	var spawn: Vector3 = grid.player_spawn
	var cam_pos := hp + normal * 3.4 + Vector3(0.0, 1.45, 0.0)
	_make_env()
	for i in 4:
		await get_tree().process_frame
	var cam := Camera3D.new()
	cam.fov = 60.0
	cam.near = 0.05
	cam.far = 400.0
	cam.current = true
	add_child(cam)
	cam.position = cam_pos
	cam.look_at(hp + Vector3(0.0, 1.05, 0.0), Vector3.UP)
	for i in 8:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/shots/door_closed.png")
	print("SHOT: res://dev/shots/door_closed.png hinge=", hp, " spawn=", spawn)
	leaf.set("open", true)
	leaf.set("hold", 8.0)
	await get_tree().create_timer(1.0).timeout
	for i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/shots/door_open.png")
	print("SHOT: res://dev/shots/door_open.png angle=", hinge.rotation.y)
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
