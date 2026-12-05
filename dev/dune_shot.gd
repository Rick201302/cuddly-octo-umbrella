extends Node3D

## 沙丘视觉验收场景：按「远郊长街」的规则摆 4 条东西向沙丘脊（脊顶 + 南北坡 + 两端收口坡），
## 拍三张图判断像不像现实沙丘：
##   dune_ground     — 地面 1.7 米平视，看坡脚 → 脊顶的整体轮廓
##   dune_ridge_low  — 贴地斜看脊线，看坡面是否平滑、脊线是否成立
##   dune_high       — 高处俯看整片沙丘，看排列、坡脚、有没有破面/阶梯
## 用法: godot --path . --log-file dev\dune_shot.log res://dev/dune_shot.tscn

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const CELL := 4.0
const COLS := 28
const ROWS := 36

var kit


func _ready() -> void:
	GameState.skip_save_load = true
	kit = TileKitScript.new()
	_build_env()
	_build_field()

	var cam := Camera3D.new()
	cam.fov = 60.0
	cam.near = 0.05
	cam.far = 2000.0
	add_child(cam)
	cam.current = true

	var shots := [
		# 地面平视：站在脊 2 南侧 10 米、眼睛 1.65 米，看坡脚到脊顶的整体轮廓。
		["dune_ground", _world(8, 20) + Vector3(0.0, 1.7, 0.0), _world(11, 16) + Vector3(0.0, 1.9, 0.0), 55.0],
		# 低角度斜看脊线：贴着坡脚南侧 1.1 米高，沿脊线看过去。
		["dune_ridge_low", _world(14, 28) + Vector3(0.0, 1.1, 0.0), _world(22, 25) + Vector3(0.0, 1.9, 0.0), 50.0],
		# 高处俯看：从东南上方看整片沙丘。
		["dune_high", _world(13, 20) + Vector3(40.0, 60.0, 60.0), _world(13, 20) + Vector3(0.0, 0.5, 0.0), 60.0],
	]
	for shot in shots:
		cam.fov = float(shot[3])
		cam.position = shot[1]
		cam.look_at(shot[2], Vector3.UP)
		await _settle(12)
		print("DUNE_SHOT: %s cam=%s target=%s" % [String(shot[0]), str(cam.global_position), str(shot[2])])
		await _capture("res://dev/%s.png" % String(shot[0]))

	print("DUNE_SHOT: 完成")
	get_tree().quit()


## 铺一片沙地 + 4 条脊，尺寸和朝向与 tools/gen_presets.py 的 _dune_ridge 一致。
func _build_field() -> void:
	for gz in ROWS:
		for gx in COLS:
			kit.build(self, "ground_sand", _world(gx, gz), 0.0, true)
	# 外层再铺一张大沙面：地图边界之外也是沙，俯拍时远处是沙漠地平线而不是空气。
	kit.add_box(self, Vector3(0, -0.45, 0), Vector3(700.0, 0.5, 700.0), kit.mat_sand())
	# 最长的一条放在中景，错开位置，避免四条脊排成等距条纹。
	_ridge(8, 3, 14)
	_ridge(16, 2, 9)
	_ridge(25, 12, 23)
	_ridge(32, 4, 8)


func _ridge(gz: int, gx0: int, gx1: int, with_ends := true) -> void:
	# 段末用收口件（脊背收平），和 gen_presets._dune_segment 一致：
	# 不收口的话脊背在段末会悬出一堵竖墙（鳍）。
	for gx in range(gx0, gx1 + 1):
		if gx == gx0:
			kit.build(self, "dune_crest_cap", _world(gx, gz), 0.0)   # 西端收口
		elif gx == gx1:
			kit.build(self, "dune_crest_cap", _world(gx, gz), PI)    # 东端收口（rot 2）
		else:
			kit.build(self, "dune_crest", _world(gx, gz), 0.0)
		kit.build(self, "dune_slope", _world(gx, gz - 1), PI)       # 脊北侧：坡脚朝北、往南抬
		kit.build(self, "dune_slope", _world(gx, gz + 1), 0.0)      # 脊南侧：坡脚朝南、往北抬
	if with_ends:
		kit.build(self, "dune_slope", _world(gx0 - 1, gz), PI * 1.5)  # 西端：坡脚朝西、往东抬
		kit.build(self, "dune_slope", _world(gx1 + 1, gz), PI * 0.5)  # 东端：坡脚朝东、往西抬


func _world(gx: int, gz: int) -> Vector3:
	return Vector3(
		(float(gx) + 0.5) * CELL - float(COLS) * CELL * 0.5,
		0.0,
		(float(gz) + 0.5) * CELL - float(ROWS) * CELL * 0.5)


## 天空 + 平行光，参数照抄 main.gd 的白天档；不开雾（雾会把远处沙丘洗成一片）。
func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
	sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	sky_mat.ground_bottom_color = Color(0.12, 0.11, 0.09)
	sky_mat.ground_horizon_color = Color(0.52, 0.47, 0.38)
	sky_mat.sky_curve = 0.11
	sky_mat.ground_curve = 0.04
	sky_mat.sun_angle_max = 12.0
	sky_mat.sun_curve = 0.12
	sky_mat.sky_energy_multiplier = 1.0
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.15
	# 雾全关：体积雾的默认密度是 0.05，LightControl 每秒又会把 volumetric_fog 打开，
	# 不显式压成 0 的话整个画面会被洗成一片奶白（实测过）。
	env.fog_enabled = false
	env.fog_density = 0.0
	env.volumetric_fog_enabled = false
	env.volumetric_fog_density = 0.0
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.05
	env.ssao_enabled = true
	env.ssao_radius = 1.2
	env.ssao_intensity = 2.0
	env.ssao_power = 1.6
	env.ssao_detail = 0.6
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.06
	env.adjustment_saturation = 0.9
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.9
	sun.light_color = Color(1.0, 0.94, 0.86)
	sun.light_angular_distance = 0.6
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.05
	sun.directional_shadow_split_2 = 0.12
	sun.directional_shadow_split_3 = 0.32
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_max_distance = 160.0
	sun.shadow_bias = 0.03
	sun.shadow_normal_bias = 1.0
	sun.shadow_blur = 1.1
	sun.rotation_degrees = Vector3(-38.0, -46.0, 0.0)
	add_child(sun)


func _settle(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("DUNE_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("DUNE_SHOT: %s" % path)