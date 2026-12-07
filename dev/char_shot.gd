extends Node3D

## 人物模型特写摄影棚。
##
## 把普通兵 / Boss / 第一人称手摆进受光环境里拍近景，用来判断人物像不像 3D 游戏。
## 改造前后跑同一个场景，输出同名 PNG，直接对比。
##
## 用法: godot --path . res://dev/char_shot.tscn
## 注意：截图必须带窗口（不能 --headless），否则 frame_post_draw 不会返回。

const EnemyScript := preload("res://scripts/ai/enemy.gd")
const FPHandsScript := preload("res://scripts/player/fp_hands.gd")
const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")

const OUT_DIR := "res://dev/"

var cam_char: Camera3D
var cam_fp: Camera3D
var cam_hand: Camera3D
var fp_rig: Node3D
var fp_hands: FPHands
var soldier_root: Node3D
var boss_root: Node3D
var tag := "after"


func _ready() -> void:
	GameState.skip_save_load = true
	if OS.has_environment("CHAR_TAG"):
		tag = OS.get_environment("CHAR_TAG")
	_build_studio()
	soldier_root = await _spawn_character(EnemyTypesScript.by_kind("rifleman"),
		Vector3(-0.62, 0.0, 0.0), 0.0)
	boss_root = await _spawn_character(EnemyTypesScript.by_kind("boss"),
		Vector3(0.72, 0.0, 0.0), 0.0)
	await _spawn_first_person()
	await get_tree().process_frame
	await _shoot_all()
	print("CHAR: 完成 %s" % tag)
	get_tree().quit(0)


## ---- 摄影棚：天空环境光 + 主光 + 补光 + 地面 ----
func _build_studio() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.30, 0.42, 0.62)
	sky_mat.sky_horizon_color = Color(0.58, 0.62, 0.68)
	sky_mat.ground_bottom_color = Color(0.14, 0.14, 0.16)
	sky_mat.ground_horizon_color = Color(0.40, 0.40, 0.43)
	sky_mat.ground_curve = 0.15
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.85
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.0
	env.ssao_enabled = true
	env.ssao_intensity = 1.6
	env.ssao_radius = 0.6
	env.glow_enabled = true
	env.glow_intensity = 0.25
	env.glow_bloom = 0.05
	var we := WorldEnvironment.new()
	we.name = "StudioEnv"
	we.environment = env
	add_child(we)

	var key := DirectionalLight3D.new()
	key.name = "Key"
	key.rotation_degrees = Vector3(-38.0, 38.0, 0.0)
	key.light_energy = 1.9
	key.light_color = Color(1.0, 0.96, 0.90)
	key.shadow_enabled = true
	add_child(key)

	var fill := DirectionalLight3D.new()
	fill.name = "Fill"
	fill.rotation_degrees = Vector3(-18.0, -135.0, 0.0)
	fill.light_energy = 0.85
	fill.light_color = Color(0.72, 0.80, 1.0)
	fill.shadow_enabled = false
	add_child(fill)

	var rim := DirectionalLight3D.new()
	rim.name = "Rim"
	rim.rotation_degrees = Vector3(-62.0, 168.0, 0.0)
	rim.light_energy = 1.1
	rim.light_color = Color(0.85, 0.92, 1.0)
	rim.shadow_enabled = false
	add_child(rim)

	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	var pm := PlaneMesh.new()
	pm.size = Vector2(24.0, 24.0)
	ground.mesh = pm
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.21, 0.21, 0.23)
	gm.roughness = 0.95
	ground.material_override = gm
	ground.position = Vector3(0.0, 0.0, 0.0)
	add_child(ground)

	cam_char = Camera3D.new()
	cam_char.name = "CamChar"
	cam_char.fov = 38.0
	cam_char.near = 0.02
	cam_char.current = true
	add_child(cam_char)

	cam_fp = Camera3D.new()
	cam_fp.name = "CamFP"
	cam_fp.fov = 75.0
	cam_fp.near = 0.02
	add_child(cam_fp)

	cam_hand = Camera3D.new()
	cam_hand.name = "CamHand"
	cam_hand.fov = 42.0
	cam_hand.near = 0.01
	add_child(cam_hand)


## 用敌人自己的建模代码造一个角色（和联机替身同一条路径）。
## agent 只是建模器，不进场景树，避免 AI 逻辑跑起来。
func _spawn_character(type_def: Dictionary, pos: Vector3, yaw: float) -> Node3D:
	var root := Node3D.new()
	root.name = "Char_" + String(type_def.get("kind", "x"))
	root.position = pos
	root.rotation.y = yaw
	add_child(root)
	await get_tree().process_frame
	var agent := EnemyScript.new()
	agent.kind = String(type_def.get("kind", "rifleman"))
	agent.build_proxy_visual(root, type_def)
	agent.free()
	return root


## 第一人称：把枪和 FPHands 按 player.gd 的层级摆好，再驱动一次握点。
func _spawn_first_person() -> void:
	fp_rig = Node3D.new()
	fp_rig.name = "FPRig"
	add_child(fp_rig)

	# 第一人称是近距离小物件，用一盏局部点光补亮，不然手全是黑剪影。
	var fp_light := OmniLight3D.new()
	fp_light.name = "FPLight"
	fp_light.position = Vector3(0.22, 0.16, 0.05)
	fp_light.light_energy = 1.4
	fp_light.light_color = Color(1.0, 0.95, 0.88)
	fp_light.omni_range = 0.95
	fp_light.shadow_enabled = false
	fp_rig.add_child(fp_light)

	var def := WorldWeaponScript.resolve_def("ar15", "")
	var holder := Node3D.new()
	holder.name = "GunHolder"
	holder.position = def.hip_pos
	fp_rig.add_child(holder)

	var gun := WorldWeaponScript.build("ar15", "", 0.55)
	holder.add_child(gun)

	fp_hands = FPHandsScript.new()
	fp_hands.name = "Arms"
	fp_hands.position = -def.hip_pos
	holder.add_child(fp_hands)
	fp_hands.setup()
	print("CHAR: hip_pos=%s model_style=%s" % [str(def.hip_pos), def.model_style])

	var rear := gun.find_child("GripRear", true, false) as Node3D
	var front := gun.find_child("GripFront", true, false) as Node3D
	if rear == null or front == null:
		print("CHAR: 枪模缺少握点标记")
		return
	var arms_inv := fp_hands.global_transform.affine_inverse()
	var style := String(def.model_style)
	var rp := FPHandsScript.grip_pose(arms_inv * rear.global_transform, true, style)
	var lp := FPHandsScript.grip_pose(arms_inv * front.global_transform, false, style)
	for i in 4:
		fp_hands.update(rp, lp, Transform3D.IDENTITY, false, 0.05)
	await get_tree().process_frame


func _shoot_all() -> void:
	# 1) 全身双人：士兵 + Boss 并排
	cam_char.current = true
	# Boss 体型 1.4 倍、头顶 2.5 米，取景要把他的头也框进来。
	cam_char.position = Vector3(0.05, 1.28, -4.55)
	cam_char.look_at(Vector3(0.05, 1.20, 0.0), Vector3.UP)
	await _shot("char_%s_full.png" % tag)

	# 2) 士兵上半身特写（头盔/护目镜/面罩/战术装具）
	cam_char.position = Vector3(-0.60, 1.36, -1.30)
	cam_char.look_at(Vector3(-0.62, 1.30, 0.0), Vector3.UP)
	await _shot("char_%s_soldier.png" % tag)

	# 3) Boss 头盔 + 双滤罐面具特写（Boss 体型放大 1.4 倍，头在 2.18 米）
	cam_char.position = Vector3(0.72, 2.42, -1.18)
	cam_char.look_at(Vector3(0.72, 2.30, 0.0), Vector3.UP)
	await _shot("char_%s_boss_head.png" % tag)

	# 4) Boss 全身
	cam_char.position = Vector3(0.72, 1.55, -3.70)
	cam_char.look_at(Vector3(0.72, 1.45, 0.0), Vector3.UP)
	await _shot("char_%s_boss_full.png" % tag)

	# 5) 第一人称：玩家实际看到的画面
	cam_fp.current = true
	cam_fp.position = Vector3(0.0, 0.0, 0.0)
	cam_fp.rotation = Vector3.ZERO
	await _shot("char_%s_fp.png" % tag)

	# 6) 第一人称右手特写：贴着手背拍，看清指节/护指/手套缝线
	var hand_node := fp_hands.find_child("RightHand", true, false) as Node3D
	if hand_node != null:
		var hp := hand_node.global_position
		var hb := hand_node.global_transform.basis
		print("CHAR: 右手 %s 手背=%s 拇指=%s" % [str(hp), str(hb.y), str(hb.x)])
		cam_hand.current = true
		cam_hand.position = hp + hb * Vector3(0.10, 0.19, 0.06)
		cam_hand.look_at(hp + hb * Vector3(0.0, 0.0, -0.02), hb.y)
		await _shot("char_%s_hand.png" % tag)

	# 7) 第一人称左手特写
	var lhand := fp_hands.find_child("LeftHand", true, false) as Node3D
	if lhand != null:
		var lp2 := lhand.global_position
		var lb := lhand.global_transform.basis
		cam_hand.current = true
		cam_hand.position = lp2 + lb * Vector3(-0.08, 0.19, 0.06)
		cam_hand.look_at(lp2 + lb * Vector3(0.0, 0.0, -0.02), lb.y)
		await _shot("char_%s_lhand.png" % tag)

	cam_char.current = true


func _shot(file_name: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := OUT_DIR + file_name
	var err := img.save_png(path)
	print("CHAR: %s %s" % [path, "ok" if err == OK else "失败"])
