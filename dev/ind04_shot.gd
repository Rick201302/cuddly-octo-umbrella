extends Node3D

## IND-04 程序化版视觉验收：中图总览、厂房、货场、办公楼、维修走廊、剖屋顶。
## 用法: godot --path . res://dev/ind04_shot.tscn
## 尺寸可通过命令行追加：-- small / medium / large

const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

var _cam: Camera3D
var _sun: DirectionalLight3D
var _env: Environment
var _size := "medium"


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	# LightControl 默认给体积雾；验收图要看清结构，先关掉。
	GameState.fog_quality = 0
	for arg in OS.get_cmdline_user_args():
		if String(arg) in ["small", "medium", "large"]:
			_size = String(arg)
	_setup_environment()
	var data: Dictionary = Ind04GenScript.new().build(_size)
	var zones: Dictionary = data.get("zones", {})
	var hall: Dictionary = zones.get("hall", {})
	var yard: Dictionary = zones.get("yard", {})
	var office: Dictionary = zones.get("office", {})
	# 关合批：剖屋顶按高度隐藏单独网格，合批后没法只藏屋顶。
	data["debug_no_merge"] = true
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()
	await get_tree().create_timer(1.2).timeout

	var suffix := "_" + _size
	await _shot_top("res://dev/ind04_overview%s.png" % suffix)
	if _size == "medium":
		await _shot(_hall_cam(hall, 0.12, 0.92), _hall_target(hall, 0.82, 0.24),
			"res://dev/ind04_factory.png")
		# 顺光看货场：太阳在西北，从货场西南往东北拍，卡车和货柜才不是剪影。
		await _shot(Vector3(float(yard.get("x", 0)) + 8.0, 2.5,
			float(yard.get("z", 0)) + float(yard.get("d", 0)) - 2.5),
			Vector3(float(yard.get("x", 0)) + float(yard.get("w", 0)) * 0.82, 1.9,
				float(yard.get("z", 0)) + float(yard.get("d", 0)) * 0.26),
			"res://dev/ind04_yard.png")
		await _shot(Vector3(float(office.get("x", 0)) - 9.0, 5.0,
			float(office.get("z", 0)) + float(office.get("d", 0)) + 9.0),
			Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.5, 3.2,
				float(office.get("z", 0)) + float(office.get("d", 0)) * 0.45),
			"res://dev/ind04_office.png")
		# 室外通道：厂房南门 → 停车场 → 办公楼西门，检查中距离掩体密度。
		await _shot(Vector3(float(hall.get("x", 0)) + float(hall.get("w", 0)) * 0.55,
			2.2, float(hall.get("z", 0)) + float(hall.get("d", 0)) + 3.0),
			Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.35,
				2.2, float(office.get("z", 0)) + float(office.get("d", 0)) * 0.7),
			"res://dev/ind04_courtyard.png")
		await _shot(_hall_cam(hall, 0.25, 0.18), Vector3(
			float(hall.get("x", 0)) + float(hall.get("w", 0)) * 0.55, 4.2,
			float(hall.get("z", 0)) + 4.0), "res://dev/ind04_catwalk.png")
		await _shot(Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.72, 1.7,
			float(office.get("z", 0)) + float(office.get("d", 0)) * 0.9),
			Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.15, 1.5,
				float(office.get("z", 0)) + float(office.get("d", 0)) * 0.72),
			"res://dev/ind04_office_inside.png")
		# 楼梯间：从二层走廊西端看向东端楼梯口，检查洞口、栏杆和梯段。
		# 楼梯间内部：站在一层门口往北看整段楼梯和二层洞口。
		var ox1 := float(office.get("x", 0)) + float(office.get("w", 0))
		var oz1 := float(office.get("z", 0)) + float(office.get("d", 0))
		await _shot(Vector3(ox1 - 1.0, 1.7, oz1 - 0.25),
			Vector3(ox1 - 1.0, 3.4, oz1 - 6.0),
			"res://dev/ind04_office_stairs.png")
		await _shot(Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.72, 5.2,
			float(office.get("z", 0)) + float(office.get("d", 0)) * 0.9),
			Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.15, 5.0,
				float(office.get("z", 0)) + float(office.get("d", 0)) * 0.72),
			"res://dev/ind04_office_upper.png")

	# 剖屋顶俯视：隐去 y>6.8 的屋面板、女儿墙与吊车梁，拍完恢复。
	var hidden: Array[MeshInstance3D] = []
	for mi: MeshInstance3D in _find_meshes(grid):
		if mi.global_position.y > 6.4:
			hidden.append(mi)
			mi.visible = false
	# 剖屋顶是诊断图：远距离斜视会被雾糊住，先关雾再补一盏高位补光。
	_env.fog_enabled = false
	var fill := DirectionalLight3D.new()
	fill.rotation_degrees = Vector3(-64, 140, 0)
	fill.light_energy = 0.75
	fill.shadow_enabled = false
	add_child(fill)
	await _shot(Vector3(64, 50, 72), Vector3(-2, 0, -4), "res://dev/ind04_cutaway%s.png" % suffix)
	fill.queue_free()
	_env.fog_enabled = true
	for mi in hidden:
		mi.visible = true

	if _size == "medium":
		# 夜战：环境压暗，验证模块灯/路灯确实由场景灯光组接管。
		GameState.night_mode = true
		GameState.lights_enabled = true
		LightControl._rebuild_light_cache()
		LightControl._apply_lights()
		# 天空必须一起压黑：BG_SKY 下 background_color 不生效，只改环境光的话
		# 天窗会继续透着白天蓝天，夜战图直接失真。
		var night_sky: ProceduralSkyMaterial = _env.sky.sky_material
		night_sky.sky_top_color = Color(0.006, 0.010, 0.024)
		night_sky.sky_horizon_color = Color(0.028, 0.036, 0.058)
		night_sky.ground_horizon_color = Color(0.012, 0.014, 0.022)
		night_sky.ground_bottom_color = Color(0.004, 0.004, 0.006)
		night_sky.sky_energy_multiplier = 0.5
		_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		_env.ambient_light_color = Color(0.26, 0.32, 0.46)
		_env.ambient_light_energy = 0.045
		_env.tonemap_exposure = 1.4
		_env.fog_enabled = true
		_env.fog_density = 0.003
		_env.fog_light_color = Color(0.03, 0.04, 0.07)
		_env.fog_sky_affect = 0.15
		_sun.light_energy = 0.05
		await get_tree().process_frame
		await _shot(_hall_cam(hall, 0.12, 0.92), _hall_target(hall, 0.82, 0.24),
			"res://dev/ind04_night_factory.png")
		await _shot(Vector3(float(yard.get("x", 0)) + 8.0, 2.5,
			float(yard.get("z", 0)) + float(yard.get("d", 0)) - 2.5),
			Vector3(float(yard.get("x", 0)) + float(yard.get("w", 0)) * 0.82, 1.9,
				float(yard.get("z", 0)) + float(yard.get("d", 0)) * 0.26),
			"res://dev/ind04_night_yard.png")
		await _shot(Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.72, 1.7,
			float(office.get("z", 0)) + float(office.get("d", 0)) * 0.9),
			Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.15, 1.5,
				float(office.get("z", 0)) + float(office.get("d", 0)) * 0.72),
			"res://dev/ind04_night_office.png")

	print("IND04_SHOT: 完成 size=%s" % _size)
	get_tree().quit(0)


func _hall_cam(hall: Dictionary, fx: float, fz: float) -> Vector3:
	return Vector3(float(hall.get("x", 0)) + float(hall.get("w", 0)) * fx, 2.0,
		float(hall.get("z", 0)) + float(hall.get("d", 0)) * fz)


func _hall_target(hall: Dictionary, fx: float, fz: float) -> Vector3:
	return Vector3(float(hall.get("x", 0)) + float(hall.get("w", 0)) * fx, 2.6,
		float(hall.get("z", 0)) + float(hall.get("d", 0)) * fz)


func _setup_environment() -> void:
	# 完整复刻 main.gd 的白天环境（程序化天空 + SKY 环境光 + AgX + 1.12 曝光），
	# 验收图和实际游戏才会是同一套曝光；否则容易把正常材质看成黑块。
	var we := WorldEnvironment.new()
	_env = Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
	sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	sky_mat.ground_horizon_color = Color(0.34, 0.34, 0.33)
	sky_mat.ground_bottom_color = Color(0.09, 0.09, 0.09)
	sky_mat.sky_curve = 0.11
	sky_mat.ground_curve = 0.04
	sky_mat.sky_energy_multiplier = 1.0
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
	_env.fog_light_energy = 1.0
	_env.fog_sky_affect = 0.3
	_env.volumetric_fog_enabled = false
	_env.ssao_enabled = true
	_env.ssao_radius = 1.2
	_env.ssao_intensity = 2.0
	_env.glow_enabled = true
	_env.glow_intensity = 0.45
	_env.glow_hdr_threshold = 1.15
	_env.adjustment_enabled = true
	_env.adjustment_contrast = 1.1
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
	_sun.shadow_blur = 1.1
	_sun.shadow_normal_bias = 1.0
	add_child(_sun)
	_cam = Camera3D.new()
	_cam.fov = 66.0
	_cam.far = 500.0
	add_child(_cam)
	_cam.make_current()


func _shot_top(path: String) -> void:
	# 正交俯视是诊断图：95 m 高空穿雾会让整张图发灰，拍的时候先关雾。
	var fog_was := _env.fog_enabled
	_env.fog_enabled = false
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = 118.0 if _size == "medium" else (100.0 if _size == "small" else 132.0)
	_cam.near = 0.1
	_cam.far = 300.0
	_cam.position = Vector3(0, 95, 0)
	_cam.rotation_degrees = Vector3(-90, 0, 0)
	for _i in 4:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("IND04_SHOT: %s err=%d %dx%d" % [path, err, img.get_width(), img.get_height()])
	_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	_env.fog_enabled = fog_was


func _find_meshes(node: Node) -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for child in node.get_children():
		if child is MeshInstance3D:
			out.append(child)
		out.append_array(_find_meshes(child))
	return out


func _shot(pos: Vector3, target: Vector3, path: String) -> void:
	_cam.position = pos
	_cam.look_at(target, Vector3.UP)
	for _i in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("IND04_SHOT: %s err=%d %dx%d" % [path, err, img.get_width(), img.get_height()])
