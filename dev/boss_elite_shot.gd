extends Node3D
## 终局 Boss（shadow_final + elite_boss）写实防毒面具重甲的「游戏内组装链路」审阅图（窗口模式；headless 不出图）。
## 用法：godot --path <repo> --resolution 1600x900 res://dev/boss_elite_shot.tscn
## 走 EnemyAgent.build_proxy_visual + Factions.apply_modifiers + EnemyTypes.by_kind，与实战同一套组装代码；
## 材质由运行时 _override_boss_surfaces 按 MatBoss* 槽名覆写。只使用冷色钢光，不点亮任何红色。
## 运行时终局 Boss 的 body_scale = 1.4（模型高约 2.8m），相机位置按骨架实际世界缩放换算。
## 机枪是 _build_boss_gun 另建的 UpperBody/Gun 节点（不属于皮肤），除 boss_elite_ingame_gun.png 外
## 审阅图里把 Gun 隐藏，单独看盔甲/面罩皮肤本身；持枪手臂/手套保持运行时姿态不动。
## 输出：tools/blender/facet_variants/review/boss_elite_*.png

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const OUT_DIR := "res://tools/blender/facet_variants/review"

var _cam: Camera3D
var _env: Environment
var _sun: DirectionalLight3D
var _fill: DirectionalLight3D
var _rim: DirectionalLight3D
var _back: DirectionalLight3D
var _mood_lights: Array[Light3D] = []

func _back_light(on: bool) -> void:
	_back.light_energy = 1.15 if on else 0.0

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_setup_world()
	await get_tree().process_frame

	var brow := Node3D.new()
	add_child(brow)
	var boss_holder := _spawn("boss", "", 0.0, brow, "shadow_final", true)
	await _wait(0.6)
	var skel := _find_skeleton(boss_holder)
	var s: float = skel.global_transform.basis.get_scale().y if skel != null else 1.4
	var fx := skel.global_transform * Vector3(0.0, 1.74, 0.0) if skel != null else Vector3(0.0, 1.74 * s, 0.0)
	var head := Vector3(fx.x, fx.y, fx.z)
	var cy := 1.25 * s
	print("BOSS_ELITE_SHOT: scale=%.3f head=%s cy=%.3f" % [s, str(head), cy])

	# 1) 真实运行时外观（含 Boss 专属机枪，机枪会挡住部分胸甲）
	await _shot_cam("boss_elite_ingame_gun.png", Vector3(3.1 * s, cy + 0.12 * s, 5.0 * s), Vector3(0.0, cy, 0.0), 26.0)

	# 2) 皮肤审阅：隐藏 UpperBody/Gun（保留 IK 手臂与手套）
	var gun := boss_holder.find_child("Gun", true, false)
	if gun != null:
		gun.visible = false
	await _wait(0.1)

	# 全身：正面 / 3/4 左前 / 3/4 右前 / 背面（身体中心约 1.28m，总高 1.928m*缩放）
	await _shot_cam("boss_elite_front.png", Vector3(0.0, cy + 0.03 * s, 5.80 * s), Vector3(0.0, cy, 0.0), 26.0)
	await _shot_cam("boss_elite_angle.png", Vector3(2.65 * s, cy + 0.14 * s, 5.05 * s), Vector3(0.0, cy, 0.0), 26.0)
	await _shot_cam("boss_elite_angle_left.png", Vector3(-2.65 * s, cy + 0.14 * s, 5.05 * s), Vector3(0.0, cy, 0.0), 26.0)
	_back_light(true)
	await _shot_cam("boss_elite_back.png", Vector3(2.2 * s, cy + 0.16 * s, -5.6 * s), Vector3(0.0, cy, 0.0), 26.0)
	await _shot_cam("boss_elite_back_straight.png", Vector3(0.0, cy + 0.06 * s, -5.80 * s), Vector3(0.0, cy, 0.0), 26.0)
	_back_light(false)

	# 头部特写：正面 / 斜侧（左右）/ 后侧
	_cam.fov = 18.0
	_cam.position = head + Vector3(0.0, 0.015, 2.20 * s)
	_cam.look_at(head)
	await _capture("boss_elite_head.png")
	_cam.position = head + Vector3(1.05 * s, 0.05 * s, 2.00 * s)
	_cam.look_at(head)
	await _capture("boss_elite_head_angle.png")
	_cam.position = head + Vector3(-1.05 * s, 0.05 * s, 2.00 * s)
	_cam.look_at(head)
	await _capture("boss_elite_head_angle_left.png")
	_back_light(true)
	_cam.position = head + Vector3(1.25 * s, 0.16 * s, -1.80 * s)
	_cam.look_at(head)
	await _capture("boss_elite_head_back.png")
	_back_light(false)

	# 胸甲细节（躯干上半）
	_cam.fov = 22.0
	_cam.position = Vector3(0.95 * s, 1.52 * s, 2.95 * s)
	_cam.look_at(Vector3(0.0, 1.40 * s, 0.0))
	await _capture("boss_elite_bust.png")

	# 暗场：冷色轮廓光 + 弱冷补光（无红色）
	_set_mood(true)
	await _shot_cam("boss_elite_dark.png", Vector3(2.3 * s, cy + 0.10 * s, 5.05 * s), Vector3(0.0, cy, 0.0), 26.0)
	_cam.fov = 18.0
	_cam.position = head + Vector3(1.0 * s, 0.06 * s, 2.08 * s)
	_cam.look_at(head)
	await _capture("boss_elite_head_dark.png")
	_set_mood(false)
	brow.queue_free()

	print("BOSS_ELITE_SHOT: DONE")
	get_tree().quit(0)

func _wait(t: float) -> void:
	await get_tree().create_timer(t).timeout

func _setup_world() -> void:
	var cam := Camera3D.new()
	cam.fov = 22.0
	cam.near = 0.05
	cam.far = 80.0
	add_child(cam)
	cam.current = true
	_cam = cam
	_sun = DirectionalLight3D.new()
	_sun.light_energy = 1.50
	_sun.rotation_degrees = Vector3(-36.0, -32.0, 0.0)
	_sun.shadow_enabled = true
	add_child(_sun)
	_fill = DirectionalLight3D.new()
	_fill.light_energy = 0.36
	_fill.rotation_degrees = Vector3(-10.0, 58.0, 0.0)
	_fill.shadow_enabled = false
	add_child(_fill)
	_rim = DirectionalLight3D.new()
	_rim.light_energy = 0.55
	_rim.light_color = Color(0.72, 0.82, 1.0)
	_rim.rotation_degrees = Vector3(-18.0, 152.0, 0.0)
	_rim.shadow_enabled = false
	add_child(_rim)
	_back = DirectionalLight3D.new()
	_back.light_energy = 0.0
	_back.light_color = Color(0.80, 0.86, 0.96)
	_back.rotation_degrees = Vector3(-30.0, 205.0, 0.0)
	_back.shadow_enabled = false
	add_child(_back)
	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0.24, 0.25, 0.27)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.78, 0.80, 0.86)
	_env.ambient_light_energy = 0.58
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(40, 40)
	ground.mesh = plane
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.28, 0.29, 0.30)
	gmat.roughness = 0.95
	ground.material_override = gmat
	add_child(ground)

func _set_mood(on: bool) -> void:
	if on:
		_sun.light_energy = 0.34
		_sun.light_color = Color(0.58, 0.72, 1.0)
		_sun.rotation_degrees = Vector3(-30.0, 52.0, 0.0)
		_fill.light_energy = 0.18
		_fill.light_color = Color(0.32, 0.46, 0.85)
		_rim.light_energy = 1.5
		_rim.light_color = Color(0.50, 0.68, 1.0)
		_env.background_color = Color(0.014, 0.018, 0.026)
		_env.ambient_light_color = Color(0.24, 0.32, 0.46)
		_env.ambient_light_energy = 0.15
		for i in range(3):
			var l := OmniLight3D.new()
			if i == 0:
				l.light_color = Color(0.62, 0.78, 1.0)
				l.light_energy = 2.6
				l.omni_range = 5.0
				l.position = Vector3(-1.5, 3.5, -1.8)
			elif i == 1:
				l.light_color = Color(0.75, 0.85, 1.0)
				l.light_energy = 1.3
				l.omni_range = 3.6
				l.position = Vector3(2.1, 3.0, 2.1)
			else:
				l.light_color = Color(0.40, 0.52, 0.78)
				l.light_energy = 0.8
				l.omni_range = 3.4
				l.position = Vector3(-2.2, 1.8, 1.8)
			add_child(l)
			_mood_lights.append(l)
	else:
		_sun.light_energy = 1.50
		_sun.rotation_degrees = Vector3(-36.0, -32.0, 0.0)
		_sun.light_color = Color(1, 1, 1)
		_fill.light_energy = 0.36
		_fill.light_color = Color(1, 1, 1)
		_rim.light_energy = 0.55
		_rim.light_color = Color(0.72, 0.82, 1.0)
		_env.background_color = Color(0.24, 0.25, 0.27)
		_env.ambient_light_color = Color(0.78, 0.80, 0.86)
		_env.ambient_light_energy = 0.58
		for l in _mood_lights:
			l.queue_free()
		_mood_lights.clear()

func _shot_cam(fname: String, pos: Vector3, target: Vector3, fov: float) -> void:
	_cam.fov = fov
	_cam.position = pos
	_cam.look_at(target)
	await _capture(fname)

func _spawn(kind: String, glb: String, x: float, parent: Node3D, faction: String, elite: bool) -> Node3D:
	var holder := Node3D.new()
	holder.name = "Holder_%s_%s" % [faction, kind]
	parent.add_child(holder)
	holder.position = Vector3(x, 0.0, 0.0)
	holder.rotation.y = PI
	var type_def: Dictionary = FactionsScript.apply_modifiers(faction, EnemyTypesScript.by_kind(kind, elite)).duplicate(true)
	if glb != "":
		type_def["body_glb"] = glb
	var agent = EnemyAgentScript.new()
	agent.kind = kind
	agent.faction_id = faction
	agent.is_commander = false
	agent.duty = str(type_def.get("role", ""))
	agent.build_proxy_visual(holder, type_def)
	agent.free()
	print("BOSS_ELITE_SHOT: spawn %s/%s elite=%s body_glb=%s" % [faction, kind, str(elite), str(type_def.get("body_glb", ""))])
	return holder

func _find_skeleton(root: Node3D) -> Skeleton3D:
	for n in root.find_children("*", "Skeleton3D", true, false):
		return n as Skeleton3D
	return null

func _capture(fname: String) -> void:
	await _wait(0.25)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path(OUT_DIR) + "/" + fname
	var err := img.save_png(path)
	print("BOSS_ELITE_SHOT: shot %s err=%d" % [path, err])
