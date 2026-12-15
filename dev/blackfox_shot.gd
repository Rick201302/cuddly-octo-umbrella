extends Node3D

## 黑杰克小队（faction_id = "blackfox"）人物摄影棚。
##
## 按 Factions._blackfox() 的编成摆三个人：重装 / 指挥官 / 狙击手，
## 派系标记（全黑护目带 + 胸口识别片）、热成像仪和定制枪（配件锁死、带皮肤）都按游戏里的
## 同一条路径生成 —— 这里只是把 Squad 的生成步骤抄了一遍，不进 AI 逻辑。
##
## 用法: godot --path . res://dev/blackfox_shot.tscn
## 注意：截图必须带窗口（不能 --headless），否则 frame_post_draw 不会返回。

const EnemyScript := preload("res://scripts/ai/enemy.gd")
const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")

const OUT_DIR := "res://dev/"
const FACTION := "blackfox"

var cam: Camera3D


func _ready() -> void:
	GameState.skip_save_load = true
	_build_studio()
	await _spawn("heavy", Vector3(-1.15, 0.0, 0.0), "ump45x")
	await _spawn("commander", Vector3(0.0, 0.0, 0.0), "hk416x")
	await _spawn("sniper", Vector3(1.15, 0.0, 0.0), "dmrx")
	await get_tree().process_frame
	await _shoot_all()
	print("BFOX: 完成")
	get_tree().quit(0)


## 摄影棚：天空环境光 + 主光 + 补光 + 轮廓光 + 地面（和 char_shot.gd 同一套）。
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
	add_child(ground)

	cam = Camera3D.new()
	cam.name = "Cam"
	cam.fov = 38.0
	cam.near = 0.02
	cam.current = true
	add_child(cam)


## 用敌人自己的建模代码造一个黑杰克队员，再把他手里的枪换成定制枪。
## agent 只是建模器，不进场景树，避免 AI 逻辑跑起来。
func _spawn(kind: String, pos: Vector3, weapon_id: String) -> void:
	var root := Node3D.new()
	root.name = "Fox_" + kind
	root.position = pos
	add_child(root)
	await get_tree().process_frame
	var type_def := Factions.apply_modifiers(FACTION, EnemyTypesScript.by_kind(kind))
	var agent := EnemyScript.new()
	agent.kind = kind
	# 派系必须在建模前写入：黑色标记是在 _build_rig 里按 faction_id 加的。
	agent.faction_id = FACTION
	var info := agent.build_proxy_visual(root, type_def)
	# 黑杰克全员热成像：镜筒 + 暗红镜片。
	agent.add_thermal_device()
	var old_gun := info.get("gun") as Node3D
	if old_gun != null:
		WorldWeaponScript.replace_gun(old_gun.get_parent(), old_gun, weapon_id, "",
				float(type_def.get("weapon_length", 0.55)))
	else:
		print("BFOX: %s 没有 Gun 节点" % kind)
	agent.free()


func _shoot_all() -> void:
	# 1) 小队三人全身
	cam.position = Vector3(0.0, 1.05, -3.55)
	cam.look_at(Vector3(0.0, 0.95, 0.0), Vector3.UP)
	await _shot("blackfox_squad.png")

	# 2) 指挥官上半身：头盔 / 全黑护目带 / 胸口识别片 / HK416·破晓
	cam.position = Vector3(-1.25, 1.42, -1.75)
	cam.look_at(Vector3(0.0, 1.22, 0.0), Vector3.UP)
	await _shot("blackfox_commander.png")

	# 3) 重装兵：三层甲 + UMP45·玄鸦
	cam.position = Vector3(-2.40, 1.42, -1.75)
	cam.look_at(Vector3(-1.15, 1.22, 0.0), Vector3.UP)
	await _shot("blackfox_heavy.png")

	# 4) 狙击手：MK14·猎手
	cam.position = Vector3(2.40, 1.42, -1.75)
	cam.look_at(Vector3(1.15, 1.22, 0.0), Vector3.UP)
	await _shot("blackfox_sniper.png")


func _shot(file_name: String) -> void:
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := OUT_DIR + file_name
	var err := img.save_png(path)
	print("BFOX: %s %s" % [path, "ok" if err == OK else "失败"])