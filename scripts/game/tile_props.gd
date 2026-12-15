extends RefCounted

## 废土道具瓦片：沙袋、集装箱、车辆残骸、路障、油桶、废墟、灯杆、广告牌、轮胎、木箱、铁丝网。
## 由 TileKit 委托调用，复用 TileKit 的材质与几何方法。

## 自发光火焰材质（油桶火、灯板共用）。
static func _glow(kit, color: Color, energy: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.emission_enabled = true
	m.emission = color
	m.emission_energy_multiplier = energy
	m.roughness = 0.7
	return m


static func build(kit, parent: Node3D, id: String) -> void:
	match id:
		"sandbag": _sandbag(kit, parent)
		"container": _container(kit, parent)
		"car_wreck": _car_wreck(kit, parent)
		"bus_wreck": _bus_wreck(kit, parent)
		"barricade": _barricade(kit, parent)
		"barrel_fire": _barrel_fire(kit, parent)
		"rubble_pile": _rubble_pile(kit, parent)
		"light_pole": _light_pole(kit, parent)
		"billboard": _billboard(kit, parent)
		"tire_stack": _tire_stack(kit, parent)
		"crates": _crates(kit, parent)
		"wire_fence": _wire_fence(kit, parent)
		"table_ruined": _table_ruined(kit, parent)
		"chair_ruined": _chair_ruined(kit, parent)
		"locker": _locker(kit, parent)
		"fridge": _fridge(kit, parent)
		"mattress": _mattress(kit, parent)
		"trash_bin": _trash_bin(kit, parent)
		"pallet": _pallet(kit, parent)
		"oil_drum": _oil_drum(kit, parent)
		"ammo_crate": _ammo_crate(kit, parent)
		"generator": _generator(kit, parent)
		"plant_dead": _plant_dead(kit, parent)
		"street_sign": _street_sign(kit, parent)
		"hydrant": _hydrant(kit, parent)
		"concrete_block": _concrete_block(kit, parent)
		"cable_spool": _cable_spool(kit, parent)
		"tire_single": _tire_single(kit, parent)
		"dead_tree": _dead_tree(kit, parent)
		"traffic_cone": _traffic_cone(kit, parent)
		"vending_machine": _vending_machine(kit, parent)
		"phone_booth": _phone_booth(kit, parent)
		"dumpster": _dumpster(kit, parent)
		"utility_transformer": _utility_transformer(kit, parent)


## 空心盒的导航塞板：只带碰撞、没有网格，挂在车身/箱体自己的静态体上。
## Recast 只给面建体素，落地的大盒子内部在体素里是"空"的：盒内地面到盒顶的净空
## ≥ agent_height（2 米）时会被烘成一块走不进去的导航孤岛（远郊长街的大巴、集装箱里
## 就有）。塞一块比四壁小一圈的板，把净空压到 1 米以内，盒内两层都不再可行走；
## 板不与任何面共面，不会引出 edge error。外表面碰撞、视觉、掩体点都不受影响。
static func _nav_plug(body: StaticBody3D, size: Vector3) -> void:
	if body == null:
		return
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(maxf(size.x - 0.5, 0.2), maxf(size.y - 0.5, 0.2), maxf(size.z - 0.5, 0.2))
	shape.shape = box
	body.add_child(shape)


static func _sandbag(kit, p: Node3D) -> void:
	var boxes: Array = []
	for layer in 3:
		var y := 0.17 + float(layer) * 0.33
		var count := 3 if layer < 2 else 2
		for i in count:
			var x := -0.85 + float(i) * 0.85 + (0.42 if layer % 2 == 1 else 0.0)
			boxes.append([Vector3(x, y, 0), Vector3(0.8, 0.3, 0.62), Vector3.ZERO])
	# 散落沙袋
	boxes.append([Vector3(1.3, 0.15, 0.9), Vector3(0.7, 0.3, 0.5), Vector3(0, 0.5, 0)])
	if kit.add_model(p, "sandbag"):
		for b: Array in boxes:
			kit.add_collider(p, b[0], b[1], b[2])
		return
	var m = kit.mat_simple(Color(0.52, 0.47, 0.35), "fabric", 0.7)
	for b: Array in boxes:
		kit.add_box(p, b[0], b[1], m, b[2])


static func _container(kit, p: Node3D) -> void:
	var w := 7.6
	var h := 2.6
	var d := 2.5
	var body: StaticBody3D = null
	if kit.add_model(p, "container"):
		body = kit.add_collider(p, Vector3(0, h * 0.5 + 0.08, 0), Vector3(w, h, d))
	else:
		var m = kit.mat_corrugated()
		var dark = kit.mat_metal_dark()
		body = kit.add_box(p, Vector3(0, h * 0.5 + 0.08, 0), Vector3(w, h, d), m)
		# 顶底梁与门框
		kit.add_visual(p, Vector3(0, 0.08, 0), Vector3(w + 0.1, 0.16, d + 0.1), dark)
		kit.add_visual(p, Vector3(0, h + 0.08, 0), Vector3(w + 0.1, 0.16, d + 0.1), dark)
		for x in [-w * 0.5 + 0.1, w * 0.5 - 0.1]:
			kit.add_visual(p, Vector3(x, h * 0.5 + 0.08, 0), Vector3(0.16, h, d + 0.1), dark)
		# 端门与锁杆
		kit.add_visual(p, Vector3(w * 0.5 + 0.02, h * 0.5 + 0.08, 0), Vector3(0.06, h - 0.3, d - 0.2), dark)
		for z in [-0.6, 0.0, 0.6]:
			kit.add_visual(p, Vector3(w * 0.5 + 0.06, h * 0.5 + 0.08, z), Vector3(0.05, h - 0.5, 0.05), kit.mat_rust())
		kit.patch(p, Vector3(-2.2, 1.3, d * 0.5 + 0.012), Vector2(1.4, 1.6), Color(0.3, 0.15, 0.06))
		kit.patch(p, Vector3(1.8, 0.9, d * 0.5 + 0.012), Vector2(0.8, 0.6), Color(0.35, 0.17, 0.07))
	_nav_plug(body, Vector3(w, h, d))


static func _car_wreck(kit, p: Node3D) -> void:
	# 驾驶舱带碰撞：旧版是纯视觉件，子弹能直接穿过车身中段，车就只剩 0.93 米的
	# 引擎盖能挡人。现在中段是 1.5 米的真掩体，引擎盖/后备箱仍是低掩体。
	if kit.add_model(p, "car_wreck"):
		kit.add_collider(p, Vector3(0, 0.62, 0), Vector3(3.8, 0.62, 1.7))
		kit.add_collider(p, Vector3(-0.25, 1.2, 0), Vector3(1.9, 0.6, 1.55))
		for x in [-1.25, 1.25]:
			for z in [-0.78, 0.78]:
				kit.add_collider_cyl(p, Vector3(x, 0.34, z), 0.33, 0.2, Vector3(PI * 0.5, 0, 0))
		return
	var charred = kit.mat_simple(Color(0.14, 0.13, 0.12), "metal", 0.6)
	var rust = kit.mat_rust()
	kit.add_box(p, Vector3(0, 0.62, 0), Vector3(3.8, 0.62, 1.7), charred)
	kit.add_box(p, Vector3(-0.25, 1.2, 0), Vector3(1.9, 0.6, 1.55), charred)
	kit.add_visual(p, Vector3(0.95, 1.05, 0), Vector3(1.0, 0.45, 1.5), kit.mat_glass())
	for x in [-1.25, 1.25]:
		for z in [-0.78, 0.78]:
			kit.add_cylinder(p, Vector3(x, 0.34, z), 0.33, 0.2, charred, Vector3(PI * 0.5, 0, 0))
	kit.patch(p, Vector3(0.6, 1.0, 0.86), Vector2(0.9, 0.5), Color(0.38, 0.18, 0.07))
	kit.add_visual(p, Vector3(-1.7, 0.7, 0), Vector3(0.5, 0.2, 1.6), rust)


static func _bus_wreck(kit, p: Node3D) -> void:
	var body: StaticBody3D = null
	if kit.add_model(p, "bus_wreck"):
		body = kit.add_collider(p, Vector3(0, 1.15, 0), Vector3(7.6, 2.1, 2.4))
		for x in [-2.6, 2.6]:
			for z in [-1.1, 1.1]:
				kit.add_collider_cyl(p, Vector3(x, 0.5, z), 0.5, 0.25, Vector3(PI * 0.5, 0, 0))
	else:
		var charred = kit.mat_simple(Color(0.13, 0.12, 0.11), "metal", 0.5)
		var rust = kit.mat_rust()
		body = kit.add_box(p, Vector3(0, 1.15, 0), Vector3(7.6, 2.1, 2.4), charred)
		# 窗带
		kit.add_visual(p, Vector3(0, 1.85, 1.21), Vector3(6.8, 0.6, 0.04), kit.mat_glass())
		kit.add_visual(p, Vector3(0, 1.85, -1.21), Vector3(6.8, 0.6, 0.04), kit.mat_glass())
		for x in [-2.6, 2.6]:
			for z in [-1.1, 1.1]:
				kit.add_cylinder(p, Vector3(x, 0.5, z), 0.5, 0.25, charred, Vector3(PI * 0.5, 0, 0))
		kit.patch(p, Vector3(-1.5, 1.2, 1.21), Vector2(2.0, 1.4), Color(0.36, 0.17, 0.07))
		kit.add_visual(p, Vector3(2.8, 1.4, 0), Vector3(0.4, 1.4, 2.2), rust)
	_nav_plug(body, Vector3(7.6, 2.1, 2.4))


static func _barricade(kit, p: Node3D) -> void:
	if kit.add_model(p, "barricade"):
		kit.add_collider(p, Vector3(0, 0.45, 0), Vector3(2.6, 0.9, 0.8))
		kit.add_collider(p, Vector3(0, 0.95, 0), Vector3(2.2, 0.2, 0.5))
		return
	var m = kit.mat_simple(Color(0.58, 0.57, 0.53), "concrete")
	kit.add_box(p, Vector3(0, 0.45, 0), Vector3(2.6, 0.9, 0.8), m)
	kit.add_box(p, Vector3(0, 0.95, 0), Vector3(2.2, 0.2, 0.5), m)
	# 黄黑警示条
	var yellow = StandardMaterial3D.new()
	yellow.albedo_color = Color(0.78, 0.62, 0.12)
	kit.add_visual(p, Vector3(0, 0.72, 0.41), Vector3(2.4, 0.18, 0.02), yellow)
	kit.patch(p, Vector3(-0.7, 0.35, 0.41), Vector2(0.8, 0.4), Color(0.3, 0.29, 0.27))


static func _barrel_fire(kit, p: Node3D) -> void:
	var barrel = kit.mat_simple(Color(0.3, 0.16, 0.08), "metal", 0.5)
	var fire_mat := _glow(kit, Color(1.0, 0.48, 0.12), 2.2)
	for x in [-0.5, 0.5]:
		kit.add_cylinder(p, Vector3(x, 0.48, 0), 0.34, 0.95, barrel)
	# 火焰锥（无碰撞）
	var flame := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.02
	cone.bottom_radius = 0.3
	cone.height = 0.9
	cone.radial_segments = 8
	flame.mesh = cone
	flame.material_override = fire_mat
	flame.position = Vector3(0, 1.35, 0)
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.add_child(flame)
	var light := OmniLight3D.new()
	light.position = Vector3(0, 1.6, 0)
	light.light_color = Color(1.0, 0.55, 0.2)
	light.light_energy = 1.5
	light.omni_range = 8.0
	p.add_child(light)


static func _rubble_pile(kit, p: Node3D) -> void:
	# 塌下来的楼板和砖块：主块 1.2 米高，蹲下能完全挡住，站姿露头。
	# 旧版最高只有 0.8 米，AI 的 0.9 米遮挡射线直接穿过去，等于没有掩体。
	var m = kit.mat_simple(Color(0.36, 0.35, 0.32), "concrete", 0.5)
	var spots := [
		[Vector3(-0.8, 0.4, -0.7), Vector3(1.6, 0.8, 1.2)],
		[Vector3(0.7, 0.35, -0.5), Vector3(1.2, 0.7, 1.1)],
		[Vector3(-0.1, 0.6, 0.5), Vector3(1.2, 1.2, 1.0)],
		[Vector3(1.0, 0.22, 0.7), Vector3(0.9, 0.44, 0.8)],
		[Vector3(-1.1, 0.16, 0.8), Vector3(0.7, 0.32, 0.7)],
	]
	for s in spots:
		kit.add_box(p, s[0], s[1], m, Vector3(0, 0.3, 0.1))
	# 露出的钢筋
	kit.add_visual(p, Vector3(0.2, 1.5, 0.5), Vector3(0.04, 0.9, 0.04), kit.mat_rust(), Vector3(0.2, 0, 0.15))
	kit.add_visual(p, Vector3(-0.6, 1.25, 0.2), Vector3(0.04, 0.7, 0.04), kit.mat_rust(), Vector3(-0.15, 0, -0.2))


static func _light_pole(kit, p: Node3D) -> void:
	var metal = kit.mat_metal_dark()
	kit.add_cylinder(p, Vector3(0, 3.2, 0), 0.09, 6.4, metal)
	kit.add_visual(p, Vector3(0.75, 6.3, 0), Vector3(1.5, 0.1, 0.1), metal)
	var head := _glow(kit, Color(1.0, 0.9, 0.6), 1.6)
	var head_mesh: MeshInstance3D = kit.add_visual(p, Vector3(1.45, 6.22, 0),
		Vector3(0.6, 0.12, 0.3), head)
	# 灯头与光源都要进组：main.apply_time_of_day() 按组统一开关，
	# 白天全灭、夜里按 night_energy 点亮。瓦片地图不走废墟街区那套 _add_street_light，
	# 不自己进组的话自定义图夜战会一片死黑。
	head_mesh.add_to_group("street_light_heads")
	head_mesh.visible = false
	var light := OmniLight3D.new()
	light.position = Vector3(1.45, 6.0, 0)
	light.light_color = Color(1.0, 0.86, 0.6)
	light.light_energy = 0.0
	light.omni_range = 11.0
	light.add_to_group("street_lights")
	light.set_meta("night_energy", 1.2)
	p.add_child(light)


static func _billboard(kit, p: Node3D) -> void:
	var metal = kit.mat_metal_dark()
	var board = kit.mat_simple(Color(0.55, 0.5, 0.42), "wood", 0.4)
	kit.add_visual(p, Vector3(-1.3, 1.9, 0), Vector3(0.14, 3.8, 0.14), metal)
	kit.add_visual(p, Vector3(1.3, 1.9, 0), Vector3(0.14, 3.8, 0.14), metal)
	kit.add_visual(p, Vector3(0, 3.2, 0.08), Vector3(4.2, 2.4, 0.12), board)
	# 褪色广告色块
	var red = StandardMaterial3D.new()
	red.albedo_color = Color(0.55, 0.16, 0.12)
	var cream = StandardMaterial3D.new()
	cream.albedo_color = Color(0.72, 0.68, 0.55)
	kit.add_visual(p, Vector3(-0.9, 3.4, 0.15), Vector3(1.6, 1.2, 0.02), red)
	kit.add_visual(p, Vector3(1.0, 3.1, 0.15), Vector3(1.4, 0.8, 0.02), cream)
	# 弹孔与剥落
	kit.patch(p, Vector3(1.2, 3.6, 0.16), Vector2(0.3, 0.3), Color(0.05, 0.04, 0.03))
	kit.patch(p, Vector3(-1.6, 2.6, 0.16), Vector2(0.5, 0.9), Color(0.3, 0.28, 0.24))


static func _tire_stack(kit, p: Node3D) -> void:
	if kit.add_model(p, "tire_stack"):
		for i in 3:
			kit.add_collider_cyl(p, Vector3(0, 0.16 + float(i) * 0.3, 0), 0.46, 0.3)
		kit.add_collider_cyl(p, Vector3(0.9, 0.16, 0.3), 0.42, 0.3, Vector3(0.25, 0, 0))
		return
	var rubber = kit.mat_simple(Color(0.07, 0.07, 0.075), "metal", 0.8)
	for i in 3:
		kit.add_cylinder(p, Vector3(0, 0.16 + float(i) * 0.3, 0), 0.46, 0.3, rubber)
	kit.add_cylinder(p, Vector3(0.9, 0.16, 0.3), 0.42, 0.3, rubber, Vector3(0.25, 0, 0))


static func _crates(kit, p: Node3D) -> void:
	if kit.add_model(p, "crates"):
		kit.add_collider(p, Vector3(-0.55, 0.55, 0), Vector3(1.1, 1.1, 1.1))
		kit.add_collider(p, Vector3(0.6, 0.55, 0.1), Vector3(1.1, 1.1, 1.1), Vector3(0, 0.2, 0))
		kit.add_collider(p, Vector3(0.05, 1.6, 0.05), Vector3(1.0, 1.0, 1.0), Vector3(0, -0.3, 0))
		return
	var wood = kit.mat_wood()
	kit.add_box(p, Vector3(-0.55, 0.55, 0), Vector3(1.1, 1.1, 1.1), wood)
	kit.add_box(p, Vector3(0.6, 0.55, 0.1), Vector3(1.1, 1.1, 1.1), wood, Vector3(0, 0.2, 0))
	kit.add_box(p, Vector3(0.05, 1.6, 0.05), Vector3(1.0, 1.0, 1.0), wood, Vector3(0, -0.3, 0))
	# 木条与铁钉
	for x in [-0.55, 0.6]:
		kit.add_visual(p, Vector3(x, 0.55, 0.56), Vector3(1.0, 0.08, 0.02), kit.mat_metal_dark())
	kit.patch(p, Vector3(0.05, 1.6, 0.56), Vector2(0.4, 0.5), Color(0.2, 0.15, 0.1))


static func _wire_fence(kit, p: Node3D) -> void:
	var metal = kit.mat_metal_dark()
	var h := 1.4
	for x in [-2.0, 2.0]:
		kit.add_visual(p, Vector3(x, h * 0.5, 0), Vector3(0.07, h, 0.07), metal)
	var mesh := StandardMaterial3D.new()
	mesh.albedo_color = Color(0.65, 0.65, 0.65)
	mesh.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.uv1_scale = Vector3(4.0, 1.5, 1.0)
	mesh.cull_mode = BaseMaterial3D.CULL_DISABLED
	var panel = kit.add_visual(p, Vector3(0, h * 0.5, 0), Vector3(3.9, h, 0.03), mesh)
	panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 顶部与底部横杆
	kit.add_visual(p, Vector3(0, h - 0.04, 0), Vector3(3.9, 0.04, 0.04), metal)
	kit.add_visual(p, Vector3(0, 0.05, 0), Vector3(3.9, 0.04, 0.04), metal)


# ---------------------------------------------------------------- 室内小件

## 一件家具一个静态体：桌/椅的桌面、椅背、四条腿原本各建一个体，
## 临城 81 栋房各摆几件就是近千个静态体。碰撞外形完全不变（还是那些盒子、还是那些位置），
## 只是挂到同一个 StaticBody3D 上。
static func _one_body(p: Node3D) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	p.add_child(body)
	return body


static func _table_ruined(kit, p: Node3D) -> void:
	var wood = kit.mat_wood()
	var body := _one_body(p)
	kit.add_box(p, Vector3(0, 0.74, 0), Vector3(1.4, 0.08, 0.8), wood, Vector3.ZERO, body)
	for x in [-0.6, 0.6]:
		for z in [-0.3, 0.3]:
			kit.add_box(p, Vector3(x, 0.36, z), Vector3(0.08, 0.72, 0.08), wood, Vector3.ZERO, body)
	kit.patch(p, Vector3(0.25, 0.79, 0.2), Vector2(0.4, 0.3), Color(0.15, 0.1, 0.07))


static func _chair_ruined(kit, p: Node3D) -> void:
	var wood = kit.mat_wood()
	var body := _one_body(p)
	kit.add_box(p, Vector3(0, 0.45, 0), Vector3(0.45, 0.06, 0.45), wood, Vector3.ZERO, body)
	kit.add_box(p, Vector3(0, 0.72, -0.2), Vector3(0.45, 0.5, 0.05), wood, Vector3.ZERO, body)
	for x in [-0.18, 0.18]:
		for z in [-0.18, 0.18]:
			kit.add_box(p, Vector3(x, 0.22, z), Vector3(0.05, 0.44, 0.05), wood, Vector3.ZERO, body)


static func _locker(kit, p: Node3D) -> void:
	var metal = kit.mat_metal_dark()
	kit.add_box(p, Vector3(0, 1.0, 0), Vector3(0.9, 2.0, 0.5), metal)
	kit.add_visual(p, Vector3(0, 1.0, 0.26), Vector3(0.02, 1.9, 0.02), kit.mat_rust())
	kit.add_visual(p, Vector3(0.2, 1.0, 0.27), Vector3(0.06, 0.28, 0.04), kit.mat_metal())
	kit.patch(p, Vector3(-0.2, 0.5, 0.26), Vector2(0.3, 0.5), Color(0.35, 0.18, 0.08))


static func _fridge(kit, p: Node3D) -> void:
	var white = kit.mat_simple(Color(0.62, 0.62, 0.58), "metal", 0.5)
	kit.add_box(p, Vector3(0, 0.9, 0), Vector3(1.0, 1.8, 0.7), white)
	kit.add_visual(p, Vector3(0, 1.22, 0.36), Vector3(0.96, 0.03, 0.02), kit.mat_metal_dark())
	kit.add_visual(p, Vector3(0.35, 1.35, 0.38), Vector3(0.05, 0.3, 0.04), kit.mat_metal_dark())
	kit.patch(p, Vector3(-0.2, 0.3, 0.36), Vector2(0.4, 0.5), Color(0.35, 0.18, 0.08))


static func _mattress(kit, p: Node3D) -> void:
	# 用 concrete 贴图（中性灰）：hq 的 fabric 是蓝色牛仔布，床垫会变成一张蓝布。
	var fabric = kit.mat_simple(Color(0.42, 0.38, 0.32), "concrete", 0.6)
	kit.add_box(p, Vector3(0, 0.14, 0), Vector3(1.4, 0.24, 2.0), fabric)
	kit.patch(p, Vector3(0.2, 0.27, 0.3), Vector2(0.5, 0.4), Color(0.28, 0.2, 0.14))
	kit.patch(p, Vector3(-0.4, 0.27, -0.5), Vector2(0.3, 0.3), Color(0.32, 0.12, 0.1))


static func _trash_bin(kit, p: Node3D) -> void:
	var metal = kit.mat_metal_dark()
	kit.add_cylinder(p, Vector3(0, 0.45, 0), 0.32, 0.9, metal)
	kit.add_cylinder(p, Vector3(0, 0.92, 0), 0.35, 0.08, metal, Vector3.ZERO, false)
	kit.patch(p, Vector3(0.2, 0.5, 0.32), Vector2(0.25, 0.3), Color(0.35, 0.18, 0.08))


static func _pallet(kit, p: Node3D) -> void:
	var wood = kit.mat_wood()
	kit.add_box(p, Vector3(0, 0.07, 0), Vector3(1.2, 0.14, 1.0), wood)
	for i in 4:
		kit.add_visual(p, Vector3(-0.45 + float(i) * 0.3, 0.15, 0), Vector3(0.08, 0.03, 1.0), wood)
	kit.patch(p, Vector3(0.2, 0.16, 0.2), Vector2(0.3, 0.25), Color(0.18, 0.12, 0.08))


static func _oil_drum(kit, p: Node3D) -> void:
	if kit.add_model(p, "oil_drum"):
		kit.add_collider_cyl(p, Vector3(0, 0.48, 0), 0.34, 0.95)
		return
	var blue = kit.mat_simple(Color(0.18, 0.26, 0.4), "metal", 0.6)
	kit.add_cylinder(p, Vector3(0, 0.48, 0), 0.34, 0.95, blue)
	kit.add_cylinder(p, Vector3(0, 0.96, 0), 0.35, 0.05, kit.mat_metal_dark(), Vector3.ZERO, false)
	kit.patch(p, Vector3(0.2, 0.4, 0.33), Vector2(0.3, 0.4), Color(0.35, 0.18, 0.08))


static func _ammo_crate(kit, p: Node3D) -> void:
	var green = kit.mat_simple(Color(0.26, 0.3, 0.2), "metal", 0.7)
	kit.add_box(p, Vector3(0, 0.25, 0), Vector3(0.8, 0.5, 0.5), green)
	kit.add_visual(p, Vector3(0, 0.5, 0), Vector3(0.82, 0.05, 0.52), kit.mat_metal_dark())
	kit.add_visual(p, Vector3(0.2, 0.4, 0.26), Vector3(0.16, 0.1, 0.03), kit.mat_metal_dark())
	kit.patch(p, Vector3(-0.1, 0.3, 0.26), Vector2(0.3, 0.2), Color(0.1, 0.08, 0.05))


static func _generator(kit, p: Node3D) -> void:
	if kit.add_model(p, "generator"):
		kit.add_collider(p, Vector3(0, 0.5, 0), Vector3(1.1, 0.7, 0.6))
		kit.add_collider(p, Vector3(0.35, 0.85, 0), Vector3(0.25, 0.2, 0.3))
		return
	var body = kit.mat_simple(Color(0.32, 0.33, 0.3), "metal", 0.5)
	kit.add_box(p, Vector3(0, 0.5, 0), Vector3(1.1, 0.7, 0.6), body)
	kit.add_box(p, Vector3(0.35, 0.85, 0), Vector3(0.25, 0.2, 0.3), kit.mat_metal_dark())
	for x in [-0.35, 0.35]:
		kit.add_cylinder(p, Vector3(x, 0.2, 0.32), 0.16, 0.1, kit.mat_metal_dark(), Vector3(PI * 0.5, 0, 0), false)
	kit.add_visual(p, Vector3(-0.3, 1.0, 0), Vector3(0.08, 0.5, 0.08), kit.mat_metal_dark())
	kit.patch(p, Vector3(0.2, 0.5, 0.31), Vector2(0.3, 0.3), Color(0.35, 0.18, 0.08))


static func _plant_dead(kit, p: Node3D) -> void:
	var pot = kit.mat_simple(Color(0.4, 0.25, 0.18), "concrete", 0.8)
	kit.add_cylinder(p, Vector3(0, 0.18, 0), 0.24, 0.36, pot)
	var branch = kit.mat_simple(Color(0.22, 0.17, 0.12), "wood", 0.8)
	kit.add_visual(p, Vector3(0, 0.7, 0), Vector3(0.05, 0.7, 0.05), branch, Vector3(0.1, 0, 0.15))
	kit.add_visual(p, Vector3(0.12, 0.85, 0), Vector3(0.04, 0.5, 0.04), branch, Vector3(0.2, 0, 0.4))
	kit.add_visual(p, Vector3(-0.1, 0.8, 0.05), Vector3(0.04, 0.45, 0.04), branch, Vector3(-0.1, 0, -0.35))


# ---------------------------------------------------------------- 街道小件

static func _street_sign(kit, p: Node3D) -> void:
	var metal = kit.mat_metal_dark()
	kit.add_cylinder(p, Vector3(0, 1.4, 0), 0.06, 2.8, metal)
	var plate = kit.mat_simple(Color(0.72, 0.7, 0.62), "metal", 0.5)
	kit.add_visual(p, Vector3(0.1, 2.45, 0), Vector3(0.9, 0.5, 0.04), plate)
	kit.add_visual(p, Vector3(0.1, 2.45, 0.03), Vector3(0.7, 0.06, 0.01), kit.mat_rust())
	kit.patch(p, Vector3(0.05, 2.3, 0.05), Vector2(0.2, 0.2), Color(0.2, 0.18, 0.15))


static func _hydrant(kit, p: Node3D) -> void:
	var red = kit.mat_simple(Color(0.55, 0.16, 0.12), "metal", 0.7)
	kit.add_cylinder(p, Vector3(0, 0.3, 0), 0.16, 0.6, red)
	kit.add_cylinder(p, Vector3(0, 0.63, 0), 0.19, 0.08, red, Vector3.ZERO, false)
	kit.add_visual(p, Vector3(0.18, 0.4, 0), Vector3(0.12, 0.08, 0.08), red)
	kit.add_visual(p, Vector3(-0.18, 0.4, 0), Vector3(0.12, 0.08, 0.08), red)


static func _concrete_block(kit, p: Node3D) -> void:
	var m = kit.mat_simple(Color(0.56, 0.55, 0.51), "concrete")
	kit.add_box(p, Vector3(0, 0.55, 0), Vector3(1.6, 1.1, 1.1), m)
	kit.add_box(p, Vector3(0, 1.15, 0), Vector3(1.2, 0.2, 0.8), m)
	kit.patch(p, Vector3(-0.4, 0.5, 0.56), Vector2(0.6, 0.5), Color(0.3, 0.29, 0.27))


static func _cable_spool(kit, p: Node3D) -> void:
	if kit.add_model(p, "cable_spool"):
		for x in [-0.28, 0.28]:
			kit.add_collider_cyl(p, Vector3(x, 0.55, 0), 0.55, 0.08, Vector3(0, 0, PI * 0.5))
		kit.add_collider_cyl(p, Vector3(0, 0.55, 0), 0.34, 0.5, Vector3(0, 0, PI * 0.5))
		return
	var wood = kit.mat_wood()
	var cable = kit.mat_simple(Color(0.1, 0.1, 0.1), "metal", 0.8)
	for x in [-0.28, 0.28]:
		kit.add_cylinder(p, Vector3(x, 0.55, 0), 0.55, 0.08, wood, Vector3(0, 0, PI * 0.5))
	kit.add_cylinder(p, Vector3(0, 0.55, 0), 0.34, 0.5, cable, Vector3(0, 0, PI * 0.5))
	kit.add_cylinder(p, Vector3(0, 0.55, 0), 0.08, 0.7, kit.mat_metal_dark(), Vector3(0, 0, PI * 0.5), false)


static func _tire_single(kit, p: Node3D) -> void:
	var rubber = kit.mat_simple(Color(0.07, 0.07, 0.075), "metal", 0.8)
	kit.add_cylinder(p, Vector3(0, 0.14, 0), 0.45, 0.28, rubber)


static func _dead_tree(kit, p: Node3D) -> void:
	var bark = kit.mat_simple(Color(0.25, 0.2, 0.15), "wood", 0.7)
	kit.add_cylinder(p, Vector3(0, 2.1, 0), 0.18, 4.2, bark)
	kit.add_visual(p, Vector3(0.5, 3.2, 0), Vector3(0.08, 1.4, 0.08), bark, Vector3(0, 0, -0.9))
	kit.add_visual(p, Vector3(-0.45, 2.8, 0.2), Vector3(0.07, 1.2, 0.07), bark, Vector3(0.2, 0, 0.9))
	kit.add_visual(p, Vector3(0.1, 3.8, -0.4), Vector3(0.06, 1.0, 0.06), bark, Vector3(-0.7, 0, 0.1))


static func _traffic_cone(kit, p: Node3D) -> void:
	var orange = kit.mat_simple(Color(0.75, 0.32, 0.08), "metal", 0.8)
	kit.add_box(p, Vector3(0, 0.03, 0), Vector3(0.36, 0.06, 0.36), orange)
	var cone := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = 0.03
	cm.bottom_radius = 0.16
	cm.height = 0.6
	cm.radial_segments = 10
	cone.mesh = cm
	cone.material_override = orange
	cone.position = Vector3(0, 0.36, 0)
	p.add_child(cone)


## 自动售货机：1.0×0.7 米机身，正面自发光商品窗、按钮列和取货口；单块 1.95 米高碰撞。
static func _vending_machine(kit, p: Node3D) -> void:
	var body = kit.mat_simple(Color(0.11, 0.24, 0.25), "metal", 0.7)
	var trim = kit.mat_simple(Color(0.28, 0.33, 0.34), "metal", 0.6)
	var dark = kit.mat_metal_dark()
	kit.add_box(p, Vector3(0, 1.0, 0), Vector3(0.95, 1.95, 0.70), body)
	kit.add_box(p, Vector3(0, 0.07, 0), Vector3(1.0, 0.14, 0.76), dark)
	kit.add_box(p, Vector3(0, 2.0, 0), Vector3(1.02, 0.09, 0.78), trim)
	kit.add_visual(p, Vector3(-0.16, 1.30, 0.356), Vector3(0.50, 0.86, 0.02),
		kit.mat_simple(Color(0.05, 0.09, 0.11), "metal", 0.25))
	var lights := [Color(0.85, 0.36, 0.22), Color(0.86, 0.68, 0.28), Color(0.28, 0.58, 0.50)]
	for row in 3:
		for col in 3:
			var cm = _glow(kit, lights[(row + col) % 3], 1.0)
			kit.add_visual(p, Vector3(-0.33 + float(col) * 0.17, 1.04 + float(row) * 0.27, 0.372),
				Vector3(0.11, 0.21, 0.035), cm)
	kit.add_visual(p, Vector3(0, 1.84, 0.36), Vector3(0.80, 0.15, 0.025),
		_glow(kit, Color(0.38, 0.68, 0.70), 1.2))
	kit.add_visual(p, Vector3(0.34, 1.31, 0.36), Vector3(0.15, 0.64, 0.025), trim)
	for i in 6:
		kit.add_visual(p, Vector3(0.34, 1.56 - float(i) * 0.085, 0.378), Vector3(0.065, 0.04, 0.02),
			_glow(kit, Color(0.65, 0.65, 0.55), 0.4))
	kit.add_visual(p, Vector3(-0.18, 0.48, 0.365), Vector3(0.42, 0.22, 0.03), dark)
	kit.add_visual(p, Vector3(0.18, 0.48, 0.365), Vector3(0.14, 0.12, 0.03), trim)
	kit.add_visual(p, Vector3(0.30, 0.90, 0.36), Vector3(0.055, 0.22, 0.025), dark)
	kit.add_visual(p, Vector3(-0.30, 0.20, 0.36), Vector3(0.20, 0.16, 0.02),
		kit.mat_simple(Color(0.42, 0.22, 0.12), "metal", 0.9))


## 公用电话亭：0.98×0.98 米占地，四角金属框 + 深色玻璃围板 + 顶灯条，内部挂电话机。
## 碰撞用一个 0.92×2.08×0.92 的实心盒（亭子不可进入，和街机/电话亭玩法一致）。
static func _phone_booth(kit, p: Node3D) -> void:
	var frame = kit.mat_simple(Color(0.17, 0.29, 0.30), "metal", 0.7)
	var glass = kit.mat_glass()
	var dark = kit.mat_metal_dark()
	kit.add_box(p, Vector3(0, 0.06, 0), Vector3(0.98, 0.12, 0.98),
		kit.mat_simple(Color(0.24, 0.25, 0.24), "concrete", 0.8))
	kit.add_collider(p, Vector3(0, 1.16, 0), Vector3(0.92, 2.08, 0.92))
	for sx in [-0.43, 0.43]:
		for sz in [-0.43, 0.43]:
			kit.add_visual(p, Vector3(sx, 1.17, sz), Vector3(0.07, 2.1, 0.07), frame)
	kit.add_box(p, Vector3(0, 2.27, 0), Vector3(1.04, 0.14, 1.04), frame)
	kit.add_visual(p, Vector3(0, 1.20, -0.43), Vector3(0.80, 1.95, 0.035), glass)
	kit.add_visual(p, Vector3(-0.43, 1.20, 0), Vector3(0.035, 1.95, 0.80), glass)
	kit.add_visual(p, Vector3(0.43, 1.20, 0), Vector3(0.035, 1.95, 0.80), glass)
	kit.add_visual(p, Vector3(0, 0.50, 0.43), Vector3(0.80, 0.68, 0.035), glass)
	kit.add_visual(p, Vector3(0, 1.80, 0.43), Vector3(0.80, 0.70, 0.035), glass)
	kit.add_visual(p, Vector3(0.30, 1.12, 0.455), Vector3(0.035, 0.32, 0.035), dark)
	# 电话机：深色机身 + 亮屏 + 3×3 按键 + 橙色听筒
	kit.add_visual(p, Vector3(0, 1.42, -0.36), Vector3(0.36, 0.50, 0.14),
		kit.mat_simple(Color(0.10, 0.11, 0.12), "metal", 0.55))
	kit.add_visual(p, Vector3(0, 1.54, -0.28), Vector3(0.22, 0.14, 0.04),
		_glow(kit, Color(0.34, 0.66, 0.60), 0.9))
	for r in 3:
		for c in 3:
			kit.add_visual(p, Vector3(-0.055 + float(c) * 0.055, 1.34 - float(r) * 0.045, -0.28),
				Vector3(0.038, 0.026, 0.02), kit.mat_simple(Color(0.55, 0.56, 0.52), "metal", 0.6))
	kit.add_visual(p, Vector3(-0.28, 1.44, -0.35), Vector3(0.10, 0.34, 0.10),
		kit.mat_simple(Color(0.62, 0.24, 0.08), "metal", 0.7))
	for i in 3:
		kit.add_visual(p, Vector3(-0.24 + float(i) * 0.24, 2.28, 0.535), Vector3(0.18, 0.10, 0.03),
		_glow(kit, Color(0.45, 0.68, 0.72), 1.0))


## 废料垃圾斗：1.92×0.96 米箱体 + 斜盖、侧面加强筋、警示牌、四轮与锈斑；全高 1.25 米。
static func _dumpster(kit, p: Node3D) -> void:
	var green = kit.mat_simple(Color(0.16, 0.32, 0.23), "metal", 0.8)
	var lidmat = kit.mat_simple(Color(0.11, 0.24, 0.18), "metal", 0.8)
	var dark = kit.mat_metal_dark()
	var rib = kit.mat_simple(Color(0.22, 0.40, 0.29), "metal", 0.75)
	kit.add_box(p, Vector3(0, 0.56, 0), Vector3(1.92, 0.96, 0.96), green)
	kit.add_box(p, Vector3(0, 1.11, -0.05), Vector3(2.0, 0.12, 1.04), lidmat, Vector3(-0.16, 0.0, 0.0))
	for x in [-0.78, -0.39, 0.0, 0.39, 0.78]:
		kit.add_visual(p, Vector3(x, 0.56, 0.49), Vector3(0.065, 0.78, 0.045), rib)
		kit.add_visual(p, Vector3(x, 0.56, -0.49), Vector3(0.065, 0.78, 0.045), rib)
	for x in [-0.74, 0.74]:
		for z in [-0.33, 0.33]:
			kit.add_cylinder(p, Vector3(x, 0.15, z), 0.15, 0.10, dark, Vector3(PI * 0.5, 0.0, 0.0), false)
	kit.add_visual(p, Vector3(0.0, 0.68, 0.512), Vector3(0.58, 0.30, 0.025),
		kit.mat_simple(Color(0.78, 0.60, 0.14), "metal", 0.75))
	kit.add_visual(p, Vector3(0.0, 0.68, 0.53), Vector3(0.42, 0.055, 0.012), dark)
	kit.add_visual(p, Vector3(-0.26, 0.22, 0.512), Vector3(0.30, 0.16, 0.02),
		kit.mat_simple(Color(0.36, 0.20, 0.11), "metal", 0.95))
	kit.add_visual(p, Vector3(0.48, 1.01, 0.0), Vector3(0.12, 0.10, 0.05), dark)


## 箱式变压器：1.55×1.12 米混凝土基座、带散热片的钢箱、黄底警示牌与三只瓷绝缘子。
## 外观是街边独立电力设备，不是已有的小型室内 generator。
static func _utility_transformer(kit, p: Node3D) -> void:
	var tank = kit.mat_simple(Color(0.29, 0.36, 0.32), "metal", 0.7)
	var fin = kit.mat_simple(Color(0.21, 0.27, 0.25), "metal", 0.65)
	var dark = kit.mat_metal_dark()
	var insul = kit.mat_simple(Color(0.64, 0.60, 0.50), "concrete", 0.65)
	kit.add_box(p, Vector3(0, 0.09, 0), Vector3(1.55, 0.18, 1.12),
		kit.mat_simple(Color(0.50, 0.50, 0.47), "concrete", 0.8))
	kit.add_box(p, Vector3(0, 0.95, 0), Vector3(1.16, 1.42, 0.86), tank)
	kit.add_visual(p, Vector3(0, 1.68, 0), Vector3(1.22, 0.06, 0.92), fin)
	for sx in [-0.62, 0.62]:
		for i in 7:
			kit.add_visual(p, Vector3(sx, 0.96, -0.34 + float(i) * 0.11),
				Vector3(0.075, 1.16, 0.045), fin)
	kit.add_visual(p, Vector3(0, 0.88, 0.435), Vector3(1.0, 1.12, 0.02), fin)
	kit.add_visual(p, Vector3(0, 1.16, 0.452), Vector3(0.43, 0.34, 0.02),
		kit.mat_simple(Color(0.82, 0.62, 0.12), "metal", 0.7))
	kit.add_visual(p, Vector3(-0.012, 1.19, 0.468), Vector3(0.055, 0.17, 0.015), dark, Vector3(0, 0, -0.35))
	kit.add_visual(p, Vector3(0.018, 1.11, 0.468), Vector3(0.055, 0.17, 0.015), dark, Vector3(0, 0, -0.35))
	for i in 5:
		kit.add_visual(p, Vector3(0.0, 0.46 + float(i) * 0.055, 0.448), Vector3(0.72, 0.022, 0.02), dark)
	for ix in [-0.34, 0.0, 0.34]:
		kit.add_cylinder(p, Vector3(ix, 1.83, -0.20), 0.07, 0.30, insul, Vector3.ZERO, false)
		kit.add_visual(p, Vector3(ix, 1.98, -0.20), Vector3(0.12, 0.035, 0.12), dark)
	kit.add_visual(p, Vector3(0.61, 0.58, 0.20), Vector3(0.09, 0.72, 0.09), dark)
	kit.add_visual(p, Vector3(0.61, 0.97, 0.20), Vector3(0.09, 0.09, 0.28), dark)
	kit.add_visual(p, Vector3(-0.44, 1.26, 0.452), Vector3(0.14, 0.06, 0.02),
		kit.mat_simple(Color(0.62, 0.22, 0.10), "metal", 0.8))
