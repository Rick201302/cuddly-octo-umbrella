extends Node3D

## 启动封面拍摄场景（v2）：ASH-12 主视觉 + 后排剪影，覆盖 res://assets/ui/cover.png。
## 运行：gml_engine.exe --path . res://dev/title_shot.tscn（窗口模式，headless 不出图）。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")

const SHOT_W := 1600
const SHOT_H := 900

## 后排只做剪影：三个派系各一人，站得远、压暗、被雾吃掉一半。
const CAST := [
	{"faction": "bandit", "kind": "rifleman", "pos": Vector3(-2.35, 0.0, -2.20), "yaw": 0.35},
	{"faction": "taliban", "kind": "heavy", "pos": Vector3(-0.35, 0.0, -2.90), "yaw": 0.05},
	{"faction": "irregular", "kind": "commander", "pos": Vector3(1.85, 0.0, -2.35), "yaw": -0.30},
]

var _cam: Camera3D


func _ready() -> void:
	# 先切回窗口模式：这台机器上窗口可能被拉成整屏，get_window().size 会被忽略。
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(SHOT_W, SHOT_H)
	_build_stage()
	for entry: Dictionary in CAST:
		_spawn_actor(entry)
	_build_table()
	_build_hero_weapon()
	for i in 20:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := _crop_16x9(get_viewport().get_texture().get_image())
	var path := "res://assets/ui/cover.png"
	var err := img.save_png(path)
	print("TITLE: save %s err=%d size=%s" % [path, err, str(img.get_size())])
	get_tree().quit(0 if err == OK else 1)


func _spawn_actor(entry: Dictionary) -> void:
	var faction := str(entry["faction"])
	var kind := str(entry["kind"])
	var type_def: Dictionary = FactionsScript.apply_modifiers(
		faction, EnemyTypesScript.by_kind(kind))
	var holder := Node3D.new()
	holder.name = "Actor_%s_%s" % [faction, kind]
	holder.position = entry["pos"]
	holder.rotation.y = float(entry["yaw"]) + PI
	add_child(holder)
	var agent = EnemyAgentScript.new()
	agent.kind = kind
	agent.faction_id = faction
	agent.is_commander = kind == "commander" or kind == "boss"
	agent.duty = str(type_def.get("role", ""))
	agent.build_proxy_visual(holder, type_def)
	agent.free()


## 前景木箱工作台：一块厚板 + 两条腿 + 几道铁箍。
func _build_table() -> void:
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color(0.16, 0.14, 0.12)
	wood.roughness = 0.88
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.22, 0.23, 0.24)
	steel.roughness = 0.44
	steel.metallic = 0.75
	_add_box(Vector3(1.62, 0.10, 0.78), Vector3(0.0, 0.60, 0.55), wood)
	_add_box(Vector3(0.10, 0.55, 0.10), Vector3(-0.70, 0.28, 0.20), wood)
	_add_box(Vector3(0.10, 0.55, 0.10), Vector3(0.70, 0.28, 0.20), wood)
	_add_box(Vector3(0.10, 0.55, 0.10), Vector3(-0.70, 0.28, 0.90), wood)
	_add_box(Vector3(0.10, 0.55, 0.10), Vector3(0.70, 0.28, 0.90), wood)
	_add_box(Vector3(1.66, 0.035, 0.80), Vector3(0.0, 0.665, 0.55), steel)


func _add_box(size: Vector3, pos: Vector3, mat: Material) -> void:
	var mi := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mi.mesh = box
	mi.material_override = mat
	mi.position = pos
	add_child(mi)


## 主视觉：ASH-12 侧躺在台面上，枪口朝画面左前，弹匣与枪机在暖光里。
func _build_hero_weapon() -> void:
	var gun := WorldWeaponScript.build("ash12", "", 1.02)
	# 枪模的枪口是 -Z：绕 Y 转 96° 让枪口指向画面左侧，再侧翻 ——
	# 实枪摆在台面上是侧躺的，正视立着会显得是"粘"在桌上。
	gun.rotation = Vector3(0.0, deg_to_rad(96.0), deg_to_rad(-78.0))
	gun.position = Vector3(0.10, 0.735, 0.55)
	add_child(gun)
	# 侧躺后按包围盒落地：最低点压在钢板顶面（0.665 + 0.035 / 2 = 0.6825）上。
	# 原来写死的 0.735 让弹匣和握把插进台面，封面里「枪卡模型」就是这里。
	var box := _aabb_of(gun)
	gun.position.y += (0.6825 + 0.002) - box.position.y
	# 散落的弹壳，给台面一点人味。
	var brass := StandardMaterial3D.new()
	brass.albedo_color = Color(0.62, 0.45, 0.16)
	brass.metallic = 0.9
	brass.roughness = 0.3
	for i in 5:
		var mi := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.011
		cyl.bottom_radius = 0.011
		cyl.height = 0.055
		mi.mesh = cyl
		mi.material_override = brass
		mi.rotation = Vector3(deg_to_rad(90.0), 0.0, float(i) * 0.6)
		mi.position = Vector3(-0.62 + float(i) * 0.07, 0.672, 0.28 + float(i % 2) * 0.06)
		add_child(mi)

## 抓回来统一裁成 16:9：启动图必须是这个比例，窗口被系统拉成 ultrawide 时也不能变。
func _crop_16x9(img: Image) -> Image:
	var w := img.get_width()
	var h := img.get_height()
	var want_h := int(round(float(w) * 9.0 / 16.0))
	if want_h > h:
		var want_w := int(round(float(h) * 16.0 / 9.0))
		return img.get_region(Rect2i((w - want_w) / 2, 0, want_w, h))
	return img.get_region(Rect2i(0, (h - want_h) / 2, w, want_h))


## 整件武器在世界空间的包围盒（含所有可见网格），用来把枪落到台面上。
func _aabb_of(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null or not mi.visible:
			continue
		var b: AABB = mi.global_transform * mi.get_aabb()
		out = b if first else out.merge(b)
		first = false
	return out


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.018, 0.020, 0.026)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.24, 0.30, 0.42)
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.45
	env.glow_enabled = true
	env.glow_intensity = 0.72
	env.glow_bloom = 0.26
	env.glow_hdr_threshold = 0.95
	env.ssao_enabled = true
	env.ssao_radius = 1.1
	env.ssao_intensity = 2.4
	env.fog_enabled = true
	env.fog_light_color = Color(0.09, 0.10, 0.14)
	env.fog_density = 0.035
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.014
	env.volumetric_fog_length = 26.0
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.055, 0.058, 0.064)
	ground_mat.roughness = 0.55
	ground_mat.metallic = 0.12
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(40.0, 26.0)
	ground.mesh = plane
	ground.material_override = ground_mat
	add_child(ground)

	# 主光：右上方的暖色实用光（想象成头顶那盏工地灯）。
	var key := OmniLight3D.new()
	key.position = Vector3(1.55, 2.45, 1.35)
	key.light_energy = 11.0
	key.omni_range = 5.5
	key.light_color = Color(1.0, 0.86, 0.70)
	key.shadow_enabled = true
	add_child(key)

	# 逆光：后排人物只留轮廓。
	var back := SpotLight3D.new()
	back.position = Vector3(-0.6, 2.2, -4.6)
	back.rotation_degrees = Vector3(-24.0, 8.0, 0.0)
	back.light_energy = 10.0
	back.spot_range = 14.0
	back.spot_angle = 42.0
	back.light_color = Color(0.55, 0.70, 1.0)
	back.light_specular = 0.4
	add_child(back)

	# 枪身补一盏冷光，让金属部件有对比。
	var cool := OmniLight3D.new()
	cool.position = Vector3(-1.85, 1.15, 1.65)
	cool.light_energy = 4.5
	cool.omni_range = 6.5
	cool.light_color = Color(0.42, 0.60, 1.0)
	add_child(cool)

	_cam = Camera3D.new()
	_cam.position = Vector3(0.48, 1.16, 2.30)
	_cam.fov = 34.0
	add_child(_cam)
	_cam.look_at(Vector3(0.02, 0.80, 0.42))
	# 景深：后排人物化开，只留枪和台面清楚。
	var attrs := CameraAttributesPractical.new()
	attrs.dof_blur_far_enabled = true
	attrs.dof_blur_far_distance = 3.4
	attrs.dof_blur_far_transition = 1.6
	attrs.dof_blur_amount = 0.06
	_cam.attributes = attrs
