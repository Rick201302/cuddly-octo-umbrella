extends Node3D

## 硬核废墟街区实验场：战损、烧毁、浓雾，全部程序化生成。
## 和 map_lab 的分工：那边验证外部地图资产，这边验证一条 60×80m 的可走废墟街道。

const SEED := 20261116
const BUILDING_COUNT := 8
const SPAWN_POS := Vector3(0, 0.3, 37)
# 每侧 4 栋，中心 Z 固定；楼本体进深 14m、沿街面宽 12m（世界 X 宽 14m / Z 宽 12m）。
const BUILDING_Z := [-30.0, -10.0, 10.0, 30.0]
# 5 根墙墩分成 4 个窗间；缺一根就是一层通高的破洞。
const PIER_X := [-5.6, -2.8, 0.0, 2.8, 5.6]
const STREET_HALF_W := 6.0
const SIDEWALK_W := 2.0
const SIDEWALK_H := 0.15
const RUBBLE_COUNT := 150
# 出生点周围这个半径内不放任何道具，免得一睁眼就卡在碎石里。
const SPAWN_CLEAR := 7.5

var _rng := RandomNumberGenerator.new()
var _colliders := 0
var _time := 0.0

var player: Player

# 复用同一批网格和材质；每个盒子都新建资源会把内存和加载时间白白翻几倍。
var _unit_box: BoxMesh
var _unit_cylinder: CylinderMesh
var _flame_mesh: CylinderMesh
var _noise_tex: NoiseTexture2D

var _mat_asphalt: StandardMaterial3D
var _mat_dirt: StandardMaterial3D
var _mat_sidewalk: StandardMaterial3D
var _mat_concrete: StandardMaterial3D
var _mat_brick: StandardMaterial3D
var _mat_burnt: StandardMaterial3D
var _mat_char: StandardMaterial3D
var _mat_metal: StandardMaterial3D
var _mat_glass: StandardMaterial3D
var _mat_sandbag: StandardMaterial3D
var _mat_warm: StandardMaterial3D
var _mat_window: StandardMaterial3D
var _mat_fire: StandardMaterial3D
var _mat_line: StandardMaterial3D
var _mat_bg: StandardMaterial3D

var _flicker_lights: Array[OmniLight3D] = []
var _flicker_base: Array[float] = []
var _flicker_phase: Array[float] = []


func _ready() -> void:
	_rng.seed = SEED
	_setup_resources()
	_setup_materials()
	_setup_environment()
	_build_ground()
	_build_buildings()
	_build_street_props()
	_build_rubble()
	_build_background_city()
	_spawn_player()
	_build_overlay()

	if DisplayServer.get_name() == "headless":
		await get_tree().create_timer(1.0).timeout
		print("MAP_LAB_HARDCORE: buildings=8 colliders=%d player_y=%.2f" % [
			_colliders, player.global_position.y if player != null else -1.0])
		get_tree().quit()


func _setup_resources() -> void:
	_unit_box = BoxMesh.new()
	_unit_box.size = Vector3.ONE

	_unit_cylinder = CylinderMesh.new()
	_unit_cylinder.top_radius = 0.5
	_unit_cylinder.bottom_radius = 0.5
	_unit_cylinder.height = 1.0
	_unit_cylinder.radial_segments = 12
	_unit_cylinder.rings = 1

	# 火焰用锥形：顶半径接近 0，底部收在油桶口径内。
	_flame_mesh = CylinderMesh.new()
	_flame_mesh.top_radius = 0.02
	_flame_mesh.bottom_radius = 0.5
	_flame_mesh.height = 1.0
	_flame_mesh.radial_segments = 10
	_flame_mesh.rings = 1

	# 程序化噪声当脏污贴图，避免整条街是纯色盒子；不依赖外部纹理。
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.035
	noise.fractal_octaves = 4
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.45, 0.43, 0.40))
	ramp.set_color(1, Color(1.0, 1.0, 1.0))
	_noise_tex = NoiseTexture2D.new()
	_noise_tex.width = 256
	_noise_tex.height = 256
	_noise_tex.seamless = true
	_noise_tex.noise = noise
	_noise_tex.color_ramp = ramp


func _setup_materials() -> void:
	_mat_asphalt = _make_mat(Color(0.14, 0.145, 0.15), 0.96)
	_mat_dirt = _make_mat(Color(0.20, 0.18, 0.16), 0.98)
	_mat_sidewalk = _make_mat(Color(0.34, 0.32, 0.29), 0.94)
	_mat_concrete = _make_mat(Color(0.50, 0.48, 0.44), 0.93)
	_mat_brick = _make_mat(Color(0.42, 0.36, 0.31), 0.95)
	_mat_burnt = _make_mat(Color(0.19, 0.18, 0.16), 0.98)
	_mat_char = _make_mat(Color(0.10, 0.10, 0.10), 0.88, 0.15)
	_mat_metal = _make_mat(Color(0.28, 0.26, 0.23), 0.72, 0.55)
	_mat_glass = _make_mat(Color(0.07, 0.09, 0.10), 0.32, 0.35)
	_mat_sandbag = _make_mat(Color(0.34, 0.31, 0.23), 0.97)
	_mat_line = _make_mat(Color(0.30, 0.24, 0.12), 1.0)
	# 远景楼群只用纯色剪影，带噪点会像贴了一张迷彩贴图。
	_mat_bg = _make_mat(Color(0.13, 0.13, 0.13), 1.0)
	_mat_bg.albedo_texture = null
	_mat_warm = _make_glow(Color(0.55, 0.36, 0.16), Color(1.0, 0.55, 0.18), 2.6)
	_mat_window = _make_glow(Color(0.45, 0.30, 0.14), Color(1.0, 0.55, 0.20), 1.0)
	_mat_fire = _make_glow(Color(0.6, 0.25, 0.06), Color(1.0, 0.34, 0.05), 3.2)
	# 沥青的脏污颗粒要更大，免得近看像均匀的灰板；近景墙面也不能太糊。
	_mat_asphalt.uv1_scale = Vector3(6, 6, 6)
	_mat_concrete.uv1_scale = Vector3(4, 4, 4)
	_mat_brick.uv1_scale = Vector3(4, 4, 4)
	_mat_sidewalk.uv1_scale = Vector3(4, 4, 4)


func _make_mat(color: Color, roughness := 0.9, metallic := 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	if _noise_tex != null:
		mat.albedo_texture = _noise_tex
		mat.uv1_scale = Vector3(2.5, 2.5, 2.5)
	return mat


func _make_glow(albedo: Color, emission: Color, energy: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy_multiplier = energy
	mat.roughness = 0.7
	return mat


func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY

	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	# 冷灰天光压住整体色温，地平线留一点褐灰，和烧毁街区更贴。
	sky_mat.sky_top_color = Color(0.16, 0.18, 0.21)
	sky_mat.sky_horizon_color = Color(0.42, 0.40, 0.37)
	sky_mat.ground_bottom_color = Color(0.07, 0.07, 0.07)
	sky_mat.ground_horizon_color = Color(0.20, 0.19, 0.18)
	sky_mat.sun_angle_max = 18.0
	sky_mat.sun_curve = 0.18
	sky.sky_material = sky_mat
	env.sky = sky

	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.3
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_exposure = 1.22

	env.fog_enabled = true
	env.fog_light_color = Color(0.28, 0.29, 0.30)
	env.fog_light_energy = 0.9
	env.fog_density = 0.009
	env.fog_aerial_perspective = 0.2
	env.fog_sky_affect = 0.45

	env.ssao_enabled = true
	env.ssao_intensity = 1.0
	env.ssao_radius = 1.8
	env.ssao_power = 1.4

	env.glow_enabled = true
	env.glow_intensity = 0.55
	env.glow_bloom = 0.12
	env.glow_hdr_threshold = 0.9

	env.adjustment_enabled = true
	env.adjustment_brightness = 0.98
	env.adjustment_contrast = 1.15
	env.adjustment_saturation = 0.6

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.name = "Sun"
	sun.rotation_degrees = Vector3(-42, -55, 0)
	sun.light_color = Color(0.72, 0.76, 0.85)
	sun.light_energy = 1.2
	sun.shadow_enabled = true
	add_child(sun)

	# 反向补光只提亮阴影面，不投影；否则烧黑的墙会连轮廓都看不见。
	var fill := DirectionalLight3D.new()
	fill.name = "Fill"
	fill.rotation_degrees = Vector3(-25, 140, 0)
	fill.light_color = Color(0.55, 0.62, 0.75)
	fill.light_energy = 0.5
	fill.shadow_enabled = false
	add_child(fill)


func _build_ground() -> void:
	var body := _make_static(self, "Ground")
	_static_box(body, Vector3(0, -0.11, 0), Vector3(200, 0.2, 200))

	var outer := MeshInstance3D.new()
	outer.name = "OuterGround"
	var plane := PlaneMesh.new()
	plane.size = Vector2(200, 200)
	outer.mesh = plane
	outer.position.y = -0.02
	outer.material_override = _mat_dirt
	add_child(outer)

	# 主街 12m 宽、80m 长；顶面和兜底地面只差 2cm，走路时不会看出接缝。
	_box(self, Vector3(0, -0.1, 0), Vector3(12, 0.2, 80), _mat_asphalt)
	# 人行道只做视觉：0.15m 路缘没有台阶处理，挂碰撞会把整条街墙死。
	_box(self, Vector3(-7, SIDEWALK_H * 0.5, 0), Vector3(SIDEWALK_W, SIDEWALK_H, 80), _mat_sidewalk)
	_box(self, Vector3(7, SIDEWALK_H * 0.5, 0), Vector3(SIDEWALK_W, SIDEWALK_H, 80), _mat_sidewalk)
	# 少量褪色车道线，避免整条街是一块纯黑平面。
	for i in 6:
		var stripe := _box(self, Vector3(0, 0.012, -30.0 + i * 12.0),
				Vector3(0.16, 0.02, 2.4), _mat_line)
		stripe.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_buildings() -> void:
	for i in BUILDING_COUNT:
		var side := 1.0 if i < 4 else -1.0
		_build_building(side, BUILDING_Z[i % 4], i)


## side=1 是街道东侧（+X），-1 是西侧。楼在本地坐标里正面朝 -Z，
## 旋转后正面分别朝 -X / +X，正好对着主街。
func _build_building(side: float, z_center: float, index: int) -> void:
	var root := Node3D.new()
	root.name = "Building%02d" % index
	root.position = Vector3(15.0 * side, 0.0, z_center)
	root.rotation.y = PI * 0.5 * side
	add_child(root)

	var body := _make_static(root, "Collision")
	var height := _rng.randf_range(6.0, 9.0)
	var facade: StandardMaterial3D = [_mat_concrete, _mat_brick, _mat_burnt][_rng.randi_range(0, 2)]
	var missing := _rng.randi_range(0, 4)
	var missing_x: float = PIER_X[missing]
	var open_half := 1.4

	# 底层窗台。缺墙墩的那一跨连窗台一起打掉，玩家才能从街面走进烧黑的内部。
	var left_end := missing_x - open_half
	if left_end > -5.9:
		var w := left_end + 6.0
		var p := Vector3(-6.0 + w * 0.5, 0.5, -6.75)
		_box(root, p, Vector3(w, 1.0, 0.5), facade)
		_static_box(body, p, Vector3(w, 1.0, 0.5))
	var right_start := missing_x + open_half
	if right_start < 5.9:
		var w2 := 6.0 - right_start
		var p2 := Vector3(6.0 - w2 * 0.5, 0.5, -6.75)
		_box(root, p2, Vector3(w2, 1.0, 0.5), facade)
		_static_box(body, p2, Vector3(w2, 1.0, 0.5))

	# 层间横梁随机断一截，露出二层的黑洞。
	var gap_center := _rng.randf_range(-2.8, 2.8)
	var gap_w := _rng.randf_range(0.8, 2.2)
	var beam_y := 3.2
	var left_w := (gap_center - gap_w * 0.5) + 6.0
	var right_w := 6.0 - (gap_center + gap_w * 0.5)
	if left_w > 0.4:
		var bp := Vector3(-6.0 + left_w * 0.5, beam_y, -6.75)
		_box(root, bp, Vector3(left_w, 0.4, 0.55), facade)
		_static_box(body, bp, Vector3(left_w, 0.4, 0.55))
	if right_w > 0.4:
		var bp2 := Vector3(6.0 - right_w * 0.5, beam_y, -6.75)
		_box(root, bp2, Vector3(right_w, 0.4, 0.55), facade)
		_static_box(body, bp2, Vector3(right_w, 0.4, 0.55))

	# 顶部压顶梁不挂碰撞：6m 以上，玩家够不到，省一个碰撞形状。
	_box(root, Vector3(0, height - 0.225, -6.75), Vector3(12, 0.45, 0.5), facade)

	# 墙墩通高；缺的那一根整根消失，形成通高的破口。
	for i in PIER_X.size():
		if i == missing:
			continue
		var px: float = PIER_X[i]
		var pier_h := height - 1.0
		var pp := Vector3(px, 1.0 + pier_h * 0.5, -6.75)
		_box(root, pp, Vector3(0.8, pier_h, 0.55), facade)
		_static_box(body, pp, Vector3(0.8, pier_h, 0.55))

	# 侧面整墙；背面拆成两段，中间留一条能绕到后巷的破口。
	var sw := Vector3(0.5, height, 14.0)
	for sx: float in [-6.0, 6.0]:
		var sp := Vector3(sx, height * 0.5, 0)
		_box(root, sp, sw, _mat_concrete)
		_static_box(body, sp, sw)

	var back_gap_start := _rng.randf_range(-4.0, 1.5)
	var back_gap_w := _rng.randf_range(1.4, 2.8)
	var back_left := back_gap_start + 6.0
	var back_right := 6.0 - (back_gap_start + back_gap_w)
	if back_left > 0.4:
		var blp := Vector3(-6.0 + back_left * 0.5, height * 0.5, 6.75)
		_box(root, blp, Vector3(back_left, height, 0.5), _mat_burnt)
		_static_box(body, blp, Vector3(back_left, height, 0.5))
	if back_right > 0.4:
		var brp := Vector3(6.0 - back_right * 0.5, height * 0.5, 6.75)
		_box(root, brp, Vector3(back_right, height, 0.5), _mat_burnt)
		_static_box(body, brp, Vector3(back_right, height, 0.5))

	# 屋顶至少一块塌陷斜板；第二块留在另一角，避免每栋楼顶看起来一样。
	var roof_a := _box(root, Vector3(_rng.randf_range(-2.5, 2.0), height + 0.08,
			_rng.randf_range(-4.0, 3.0)), Vector3(5.5, 0.22, 5.0), _mat_char)
	roof_a.rotation.z = _rng.randf_range(-0.38, 0.38)
	roof_a.rotation.x = _rng.randf_range(-0.12, 0.12)
	var roof_b := _box(root, Vector3(_rng.randf_range(-3.5, 3.5), height - 0.12,
			_rng.randf_range(-2.0, 4.5)), Vector3(4.0, 0.2, 4.5), _mat_burnt)
	roof_b.rotation.z = _rng.randf_range(-0.28, 0.28)

	# 二层楼板留一块不规则塌洞，从街面仰视能看到烧穿的天花。
	_box(root, Vector3(0, 3.22, -3.6), Vector3(11.3, 0.24, 4.8), _mat_burnt)
	_box(root, Vector3(0, 3.22, 3.0), Vector3(8.0, 0.24, 4.4), _mat_burnt)

	# 楼内碎石和楼脚塌落的墙体。大块挂建筑共用的碰撞体，小块只做视觉。
	for i in 7:
		var rs := Vector3(_rng.randf_range(0.35, 1.3), _rng.randf_range(0.25, 0.9),
				_rng.randf_range(0.35, 1.3))
		var rp := Vector3(_rng.randf_range(-4.8, 4.8), rs.y * 0.5, _rng.randf_range(-4.8, 4.8))
		var rubble := _box(root, rp, rs, _mat_burnt if i % 2 == 0 else _mat_concrete)
		rubble.rotation = Vector3(_rng.randf_range(-0.2, 0.2), _rng.randf_range(0, TAU),
				_rng.randf_range(-0.2, 0.2))
		if maxf(rs.x, rs.z) >= 0.9:
			_static_box_rot(body, rp, rubble.rotation, rs)
		else:
			rubble.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 沿街楼脚堆一排碎墙，破坏后的碎片不会凭空消失。
	for i in 8:
		var bs := Vector3(_rng.randf_range(0.4, 1.4), _rng.randf_range(0.2, 0.7),
				_rng.randf_range(0.4, 1.3))
		var bp := Vector3(_rng.randf_range(-6.0, 6.0), bs.y * 0.5,
				-6.4 + _rng.randf_range(-1.0, 1.2))
		var chunk := _box(root, bp, bs, _mat_burnt if i % 3 == 0 else _mat_concrete)
		chunk.rotation = Vector3(_rng.randf_range(-0.2, 0.2), _rng.randf_range(0, TAU),
				_rng.randf_range(-0.2, 0.2))
		if maxf(bs.x, bs.z) >= 0.9:
			_static_box_rot(body, bp, chunk.rotation, bs)
		else:
			chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 断口伸出的钢筋，给轮廓一点不规则的毛刺。
	for i in 3:
		var rebar_pos := Vector3(_rng.randf_range(-5.2, 5.2),
				_rng.randf_range(1.1, maxf(1.4, height - 0.6)), -6.35)
		var rebar := _cylinder(root, rebar_pos, 0.022,
				_rng.randf_range(0.8, 1.7), _mat_metal)
		rebar.rotation = Vector3(_rng.randf_range(-0.9, 0.9), 0.0,
				_rng.randf_range(-0.9, 0.9))
		rebar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _build_street_props() -> void:
	# 4 辆烧毁汽车：两辆歪斜、一辆侧翻，挡出街道上的硬掩体。
	_build_car(Vector3(-3.2, 0.0, 20.0), 0.15, 0.0, 0.0)
	_build_car(Vector3(3.4, 0.0, 3.0), -0.5, 0.0, 0.18)
	_build_car(Vector3(-2.6, 0.95, -16.0), 0.35, 1.35, 0.0)
	_build_car(Vector3(2.9, 0.92, -31.0), 0.1, -1.3, 0.0)
	# 烧毁的公交车是街道中段的地标，也给玩家一个可绕行的长掩体。
	_build_bus(Vector3(3.7, 0.0, 15.0), -0.18)

	# 2 处沙袋墙 + 1 处混凝土路障。
	_build_sandbags(Vector3(0.4, 0.0, -5.0), 0.08)
	_build_sandbags(Vector3(4.4, 0.0, -23.0), -0.22)
	_build_concrete_barrier(Vector3(-4.4, 0.0, 13.0), 0.3)

	# 3 个燃烧油桶，分布在街道不同深度。
	_build_barrel(6.9, 35.0)
	_build_barrel(6.9, 24.0)
	_build_barrel(-6.6, -8.0)
	_build_barrel(5.9, -29.0)

	# 6 根路灯，3 根还亮着暖橙色；灯头会轻微闪烁。
	var lamp_data := [
		[7.45, -34.0, true], [7.45, -12.0, false], [7.45, 10.0, true],
		[7.45, 32.0, true], [-7.45, -23.0, true], [-7.45, 1.0, false],
		[-7.45, 34.0, true],
	]
	for data: Array in lamp_data:
		_build_lamp(float(data[0]), float(data[1]), bool(data[2]))


func _build_bus(pos: Vector3, yaw: float) -> void:
	var bus := Node3D.new()
	bus.name = "BurntBus"
	bus.position = pos
	bus.rotation.y = yaw
	add_child(bus)

	_box(bus, Vector3(0, 1.35, 0), Vector3(2.5, 2.2, 9.0), _mat_char)
	_box(bus, Vector3(0, 2.52, 0), Vector3(2.3, 0.18, 8.4), _mat_burnt)
	for side: float in [-1.0, 1.0]:
		_box(bus, Vector3(side * 1.27, 1.8, 0), Vector3(0.06, 0.85, 7.4), _mat_glass)
	for wz: float in [-3.1, 3.1]:
		for wx: float in [-1.05, 1.05]:
			var wheel := _cylinder(bus, Vector3(wx, 0.55, wz), 0.48, 0.32, _mat_char)
			wheel.rotation.z = PI * 0.5

	var body := _make_static(bus, "Collision")
	_static_box(body, Vector3(0, 1.4, 0), Vector3(2.6, 2.8, 9.1))


func _build_car(pos: Vector3, yaw: float, roll: float, pitch: float) -> void:
	var car := Node3D.new()
	car.name = "Car"
	car.position = pos
	car.rotation = Vector3(pitch, yaw, roll)
	add_child(car)

	_box(car, Vector3(0, 0.65, 0), Vector3(1.9, 0.65, 4.2), _mat_char)
	_box(car, Vector3(0, 1.22, -0.15), Vector3(1.65, 0.62, 1.9), _mat_glass)
	for wx: float in [-0.95, 0.95]:
		for wz: float in [-1.35, 1.35]:
			var wheel := _cylinder(car, Vector3(wx, 0.36, wz), 0.35, 0.26, _mat_char)
			wheel.rotation.z = PI * 0.5
	# 碰撞盒略大于车壳，翻转时轮廓大致对得上就行，反正是静态掩体。
	var body := _make_static(car, "Collision")
	_static_box(body, Vector3(0, 0.72, 0), Vector3(1.95, 1.4, 4.3))


func _build_sandbags(pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.name = "Sandbags"
	root.position = pos
	root.rotation.y = yaw
	add_child(root)

	for row in 2:
		for i in 4:
			var offset := 0.45 if row % 2 == 1 else 0.0
			var bag := _box(root, Vector3(-1.35 + i * 0.9 + offset, 0.16 + row * 0.3, 0),
					Vector3(0.85, 0.3, 0.55), _mat_sandbag)
			bag.rotation.y = _rng.randf_range(-0.12, 0.12)
	var body := _make_static(root, "Collision")
	_static_box(body, Vector3(0, 0.33, 0), Vector3(3.6, 0.66, 0.65))


func _build_concrete_barrier(pos: Vector3, yaw: float) -> void:
	var root := Node3D.new()
	root.name = "ConcreteBarrier"
	root.position = pos
	root.rotation.y = yaw
	add_child(root)

	var body := _make_static(root, "Collision")
	for i in 2:
		var x := -1.25 + i * 2.5
		_box(root, Vector3(x, 0.42, 0), Vector3(2.3, 0.84, 0.62), _mat_concrete)
		_static_box(body, Vector3(x, 0.42, 0), Vector3(2.3, 0.84, 0.62))


func _build_barrel(x: float, z: float) -> void:
	var base_y := SIDEWALK_H if absf(x) > STREET_HALF_W else 0.0
	var root := Node3D.new()
	root.name = "BurningBarrel"
	root.position = Vector3(x, base_y, z)
	add_child(root)

	_cylinder(root, Vector3(0, 0.48, 0), 0.32, 0.96, _mat_metal)
	_cylinder(root, Vector3(0, 0.97, 0), 0.28, 0.06, _mat_fire)
	var flame := MeshInstance3D.new()
	flame.mesh = _flame_mesh
	flame.scale = Vector3(0.42, 0.72, 0.42)
	flame.position = Vector3(0, 1.28, 0)
	flame.material_override = _mat_fire
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(flame)

	# 地面焦痕和黑烟让油桶不只是“发光的桶”。
	_box(root, Vector3(0, 0.015, 0), Vector3(2.4, 0.01, 2.4), _mat_char)
	var smoke := GPUParticles3D.new()
	smoke.name = "Smoke"
	smoke.amount = 20
	smoke.lifetime = 4.0
	smoke.preprocess = 1.5
	smoke.position = Vector3(0, 1.7, 0)
	smoke.visibility_aabb = AABB(Vector3(-4, -1, -4), Vector3(8, 8, 8))
	smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 15.0
	pm.initial_velocity_min = 0.4
	pm.initial_velocity_max = 1.1
	pm.gravity = Vector3(0, 0.12, 0)
	pm.scale_min = 0.5
	pm.scale_max = 1.1
	pm.color = Color(0.10, 0.10, 0.10, 0.28)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.2, 1.2)
	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.albedo_color = Color(0.12, 0.12, 0.12, 0.28)
	smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	quad.material = smoke_mat
	smoke.draw_pass_1 = quad
	smoke.process_material = pm
	root.add_child(smoke)

	var light := OmniLight3D.new()
	light.position = Vector3(0, 1.55, 0)
	light.light_color = Color(1.0, 0.45, 0.12)
	light.light_energy = 2.2
	light.omni_range = 7.0
	light.shadow_enabled = false
	root.add_child(light)
	_add_flicker(light, 2.2)

	var body := _make_static(root, "Collision")
	_static_box(body, Vector3(0, 0.48, 0), Vector3(0.7, 0.96, 0.7))


func _build_lamp(x: float, z: float, lit: bool) -> void:
	var root := Node3D.new()
	root.name = "Lamp"
	root.position = Vector3(x, SIDEWALK_H, z)
	root.rotation = Vector3(_rng.randf_range(-0.14, 0.14), _rng.randf_range(0, TAU),
			_rng.randf_range(-0.16, 0.16))
	add_child(root)

	_cylinder(root, Vector3(0, 2.5, 0), 0.085, 5.0, _mat_metal)
	# 灯头向街心探出半米，光才能照到路面而不是只照墙。
	var toward_street := -signf(x) * 0.34
	var head := _box(root, Vector3(toward_street, 4.95, 0), Vector3(0.62, 0.16, 0.3),
			_mat_warm if lit else _mat_char)
	head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if lit:
		var light := OmniLight3D.new()
		light.position = Vector3(toward_street, 4.65, 0)
		light.light_color = Color(1.0, 0.62, 0.28)
		light.light_energy = 1.5
		light.omni_range = 9.0
		light.shadow_enabled = false
		root.add_child(light)
		_add_flicker(light, 1.5)


func _build_rubble() -> void:
	var mats: Array[StandardMaterial3D] = [_mat_concrete, _mat_burnt, _mat_brick, _mat_char]
	# 所有大块碎石共用一个 StaticBody3D：上百个独立刚体会让节点数直接爆掉，
	# 碰撞形状按世界位置摆进同一个刚体，效果一样但只占一个节点。
	var rubble_body := _make_static(self, "RubbleCollision")
	for i in RUBBLE_COUNT:
		var sz := Vector3(_rng.randf_range(0.2, 1.5), _rng.randf_range(0.2, 1.0),
				_rng.randf_range(0.2, 1.5))
		var p := Vector3(_rng.randf_range(-7.9, 7.9), 0.0, _rng.randf_range(-38.0, 38.0))
		var tries := 0
		while tries < 10 and Vector2(p.x, p.z).distance_to(Vector2(SPAWN_POS.x, SPAWN_POS.z)) < SPAWN_CLEAR:
			p.z = _rng.randf_range(-38.0, 26.0)
			tries += 1
		var base_y := SIDEWALK_H if absf(p.x) >= STREET_HALF_W and absf(p.x) <= STREET_HALF_W + SIDEWALK_W else 0.0
		p.y = base_y + sz.y * 0.5
		var rot := Vector3(_rng.randf_range(-0.16, 0.16), _rng.randf_range(0, TAU),
				_rng.randf_range(-0.16, 0.16))
		var mat: StandardMaterial3D = mats[_rng.randi_range(0, mats.size() - 1)]

		var big := maxf(sz.x, sz.z) >= 0.9
		var mesh := _box(self, p, sz, mat)
		mesh.rotation = rot
		if big:
			# 只有大块碎石挂碰撞；小块全做视觉，免得街区里全是细碎物理体。
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			_static_box_rot(rubble_body, p, rot, sz)
		else:
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


## 远景只做轮廓，不挂碰撞；把实验场从“漂浮的盒子”补成一条城市街谷。
func _build_background_city() -> void:
	for i in 26:
		var side := -1.0 if i % 2 == 0 else 1.0
		var x := side * _rng.randf_range(26.0, 58.0)
		var z := _rng.randf_range(-58.0, 58.0)
		var w := _rng.randf_range(7.0, 16.0)
		var d := _rng.randf_range(7.0, 16.0)
		var h := _rng.randf_range(8.0, 26.0)
		var block := _box(self, Vector3(x, h * 0.5 - 0.2, z), Vector3(w, h, d), _mat_bg)
		block.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		# 少量还亮着的窗，给远景一点生气，也提示这不是废弃的布景。
		if i % 3 == 0:
			var wy := _rng.randf_range(0.25, 0.8) * h
			var wx := x - side * (w * 0.5 + 0.06)
			var win := _box(self, Vector3(wx, wy,
					z + _rng.randf_range(-d * 0.25, d * 0.25)),
					Vector3(0.08, _rng.randf_range(0.5, 1.2),
					_rng.randf_range(0.8, 2.0)), _mat_window)
			win.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _spawn_player() -> void:
	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.global_position = SPAWN_POS
	# 玩家默认朝 -Z，正好从街道南端看向整条街。
	player.rotation.y = 0.0


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var label := Label.new()
	label.text = "MAP LAB · Rubble Street (Hardcore)\nWASD 移动 · Shift 冲刺 · 左键射击 · R 换弹 · Esc 释放/捕获鼠标 · F1 重载"
	label.position = Vector2(24, 20)
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", Color(0.92, 0.90, 0.84))
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	label.add_theme_constant_override("outline_size", 4)
	layer.add_child(label)

	var cross := Label.new()
	cross.text = "+"
	cross.set_anchors_preset(Control.PRESET_CENTER)
	cross.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cross.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cross.add_theme_font_size_override("font_size", 22)
	cross.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	layer.add_child(cross)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and event.pressed and event.keycode == KEY_F1:
		get_tree().reload_current_scene()


# ================================================================ 小工具

## 所有盒子共用 1×1×1 网格，靠 scale 拉成不同尺寸。
func _box(parent: Node3D, pos: Vector3, sz: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.mesh = _unit_box
	mesh.scale = sz
	mesh.position = pos
	mesh.material_override = mat
	parent.add_child(mesh)
	return mesh


func _cylinder(parent: Node3D, pos: Vector3, radius: float, height: float,
		mat: Material) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.mesh = _unit_cylinder
	mesh.scale = Vector3(radius * 2.0, height, radius * 2.0)
	mesh.position = pos
	mesh.material_override = mat
	parent.add_child(mesh)
	return mesh


func _make_static(parent: Node3D, label: String) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = label
	body.collision_layer = 1
	body.collision_mask = 0
	parent.add_child(body)
	_colliders += 1
	return body


func _static_box(body: StaticBody3D, pos: Vector3, sz: Vector3) -> void:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = sz
	shape.shape = box
	shape.position = pos
	body.add_child(shape)


## 碎石共用一个刚体时，形状要自己带上世界位置和旋转。
func _static_box_rot(body: StaticBody3D, pos: Vector3, rot: Vector3, sz: Vector3) -> void:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = sz
	shape.shape = box
	shape.position = pos
	shape.rotation = rot
	body.add_child(shape)


func _add_flicker(light: OmniLight3D, base_energy: float) -> void:
	_flicker_lights.append(light)
	_flicker_base.append(base_energy)
	_flicker_phase.append(_rng.randf_range(0, TAU))


func _process(delta: float) -> void:
	_time += delta
	# 火光用两条不同频率的正弦叠出来，看起来比纯随机更像燃烧。
	for i in _flicker_lights.size():
		var light := _flicker_lights[i]
		if not is_instance_valid(light):
			continue
		var phase := _flicker_phase[i]
		var factor := 0.78 + 0.16 * sin(_time * 11.0 + phase) \
				+ 0.06 * sin(_time * 27.0 + phase * 2.3)
		light.light_energy = _flicker_base[i] * factor
