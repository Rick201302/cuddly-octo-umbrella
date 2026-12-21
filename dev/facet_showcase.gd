extends Node3D
## 折面全兵种 / 暗影小队 / 终局 Boss 预览与截图（窗口模式；headless 不出图）。
## 用法：godot --path D:/deepseek/AI_NAS/TacticalStrike --resolution 1600x900 res://dev/facet_showcase.tscn
## 输出：tools/blender/facet_variants/review/*.png

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const OUT_DIR := "D:/deepseek/AI_NAS/TacticalStrike/tools/blender/facet_variants/review"
const BODIES_DIR := "res://tools/blender/facet_variants/bodies/"
const BOSS_GLB := "res://tools/blender/facet_variants/boss/boss_body_elite.glb"
const NORMALS := [
	{"kind": "rifleman", "glb": "soldier_body.glb", "faction": "bandit"},
	{"kind": "heavy", "glb": "soldier_body_heavy.glb", "faction": "bandit"},
	{"kind": "scout", "glb": "soldier_body_scout.glb", "faction": "bandit"},
]
const SHADOWS := [
	{"kind": "commander", "glb": "soldier_body_shadow_std.glb"},
	{"kind": "heavy", "glb": "soldier_body_shadow_heavy.glb"},
	{"kind": "sniper", "glb": "soldier_body_shadow_scout.glb"},
	{"kind": "rifleman", "glb": "soldier_body_shadow_std.glb"},
]

var _cam: Camera3D
var _env: Environment
var _sun: DirectionalLight3D
var _fill: DirectionalLight3D
var _mood_lights: Array[Light3D] = []


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_setup_world()

	# 1) 三套普通兵体（A 步枪 / B 重装 / C 侦察）
	var row := Node3D.new()
	row.name = "RowNormals"
	add_child(row)
	for i in range(NORMALS.size()):
		var d: Dictionary = NORMALS[i]
		_spawn(String(d["kind"]), BODIES_DIR + String(d["glb"]), (float(i) - 1.0) * 0.80, row, String(d["faction"]))
	await get_tree().create_timer(0.6).timeout
	await _shot_cam("body_lineup_normals.png", Vector3(0.0, 1.16, 4.95), Vector3(0.0, 1.05, 0.0), 25.0)
	await _shot_cam("body_lineup_normals_angle.png", Vector3(2.1, 1.45, 4.2), Vector3(0.0, 1.02, 0.0), 24.0)
	row.queue_free()
	await get_tree().create_timer(0.2).timeout

	# 2) 暗影小队四人：黑甲 + 折面 + 红色眼缝/核心
	var shadow_row := Node3D.new()
	shadow_row.name = "RowShadow"
	add_child(shadow_row)
	for i in range(SHADOWS.size()):
		var d: Dictionary = SHADOWS[i]
		_spawn(String(d["kind"]), BODIES_DIR + String(d["glb"]), (float(i) - 1.5) * 0.80, shadow_row, "blackfox")
	await get_tree().create_timer(0.6).timeout
	await _shot_cam("shadow_lineup.png", Vector3(0.0, 1.16, 5.35), Vector3(0.0, 1.05, 0.0), 25.0)
	await _shot_cam("shadow_lineup_angle.png", Vector3(2.4, 1.50, 4.5), Vector3(0.0, 1.02, 0.0), 24.0)
	await _shot_cam("shadow_lineup_bust.png", Vector3(0.0, 1.58, 3.35), Vector3(0.0, 1.44, 0.0), 22.0)
	await _shot_cam("shadow_lineup_back.png", Vector3(0.0, 1.35, -4.85), Vector3(0.0, 1.20, 0.0), 25.0)
	shadow_row.queue_free()
	await get_tree().create_timer(0.2).timeout

	# 3) 暗影三兵体特写
	var solos := [
		{"tag": "shadow_std", "kind": "commander", "glb": "soldier_body_shadow_std.glb"},
		{"tag": "shadow_heavy", "kind": "heavy", "glb": "soldier_body_shadow_heavy.glb"},
		{"tag": "shadow_scout", "kind": "sniper", "glb": "soldier_body_shadow_scout.glb"},
	]
	for d: Dictionary in solos:
		var g := Node3D.new()
		g.name = "Solo_" + String(d["tag"])
		add_child(g)
		_spawn(String(d["kind"]), BODIES_DIR + String(d["glb"]), 0.0, g, "blackfox")
		await get_tree().create_timer(0.45).timeout
		var target := _head_target(g)
		_cam.fov = 9.5
		_cam.position = target + Vector3(0.0, 0.02, 2.55)
		_cam.look_at(target)
		await _capture(String(d["tag"]) + "_front.png")
		_cam.position = target + Vector3(1.25, 0.06, 2.25)
		_cam.look_at(target)
		await _capture(String(d["tag"]) + "_angle.png")
		_cam.fov = 15.0
		_cam.position = Vector3(0.65, 1.80, 3.10)
		_cam.look_at(Vector3(0.0, 1.42, 0.0))
		await _capture(String(d["tag"]) + "_bust.png")
		g.queue_free()
		await get_tree().create_timer(0.2).timeout

	# 4) 生涯第 60 章终局 Boss（原始 GLB 展示，游戏内组装由 enemy.gd 的精英 Boss 路径负责）
	var boss_root := Node3D.new()
	boss_root.name = "BossElite"
	add_child(boss_root)
	var ps := load(BOSS_GLB) as PackedScene
	if ps == null:
		push_error("BOSS_ELITE load failed: " + BOSS_GLB)
	else:
		var inst := ps.instantiate()
		boss_root.add_child(inst)
		boss_root.rotation.y = PI
		for hidden_name in ["BossUpperArm", "BossForeArm", "BossGloveR", "BossGloveL"]:
			var h := inst.find_child(hidden_name, true, false) as Node3D
			if h != null:
				h.visible = false
		await get_tree().create_timer(0.5).timeout
		await _shot_cam("boss_elite_front.png", Vector3(0.0, 1.22, 5.30), Vector3(0.0, 1.16, 0.0), 26.0)
		await _shot_cam("boss_elite_angle.png", Vector3(2.30, 1.48, 4.65), Vector3(0.0, 1.16, 0.0), 26.0)
		await _shot_cam("boss_elite_angle_left.png", Vector3(-2.30, 1.48, 4.65), Vector3(0.0, 1.16, 0.0), 26.0)
		await _shot_cam("boss_elite_side.png", Vector3(4.85, 1.30, 0.25), Vector3(0.0, 1.18, 0.0), 26.0)
		await _shot_cam("boss_elite_back.png", Vector3(1.65, 1.52, -4.95), Vector3(0.0, 1.18, 0.0), 27.0)
		await _shot_cam("boss_elite_head.png", Vector3(0.0, 1.78, 2.25), Vector3(0.0, 1.76, 0.0), 18.0)
		await _shot_cam("boss_elite_head_angle.png", Vector3(1.05, 1.84, 1.95), Vector3(0.0, 1.74, 0.0), 18.0)
		# 暗调压光：只留冷色轮廓和红色发光，突出压迫感
		_set_mood(true)
		await _shot_cam("boss_elite_dark.png", Vector3(1.35, 1.55, 4.20), Vector3(0.0, 1.28, 0.0), 30.0)
		_set_mood(false)
		boss_root.queue_free()

	print("FACET_SHOWCASE: DONE")
	get_tree().quit(0)


func _setup_world() -> void:
	var cam := Camera3D.new()
	cam.fov = 22.0
	cam.near = 0.05
	cam.far = 80.0
	add_child(cam)
	cam.current = true
	_cam = cam

	_sun = DirectionalLight3D.new()
	_sun.light_energy = 1.55
	_sun.rotation_degrees = Vector3(-36.0, -36.0, 0.0)
	_sun.shadow_enabled = true
	add_child(_sun)
	_fill = DirectionalLight3D.new()
	_fill.light_energy = 0.32
	_fill.rotation_degrees = Vector3(-12.0, 55.0, 0.0)
	_fill.shadow_enabled = false
	add_child(_fill)

	_env = Environment.new()
	_env.background_mode = Environment.BG_COLOR
	_env.background_color = Color(0.26, 0.27, 0.29)
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.78, 0.80, 0.84)
	_env.ambient_light_energy = 0.62
	_env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = _env
	add_child(we)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(24, 24)
	ground.mesh = plane
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.30, 0.31, 0.32)
	gmat.roughness = 0.95
	ground.material_override = gmat
	add_child(ground)


func _set_mood(on: bool) -> void:
	if on:
		_sun.light_energy = 0.55
		_sun.rotation_degrees = Vector3(-28.0, -58.0, 0.0)
		_fill.light_energy = 0.22
		_fill.light_color = Color(0.35, 0.55, 0.85)
		_env.background_color = Color(0.025, 0.03, 0.04)
		_env.ambient_light_color = Color(0.35, 0.42, 0.55)
		_env.ambient_light_energy = 0.20
		for i in range(3):
			var l := OmniLight3D.new()
			l.light_color = Color(1.0, 0.12, 0.04) if i != 1 else Color(1.0, 0.34, 0.10)
			l.light_energy = 2.2 if i == 0 else 1.4
			l.omni_range = 3.0
			l.omni_attenuation = 1.6
			l.position = [Vector3(0.0, 1.55, 0.55), Vector3(1.1, 1.95, 0.4), Vector3(-1.2, 1.1, 0.4)][i]
			add_child(l)
			_mood_lights.append(l)
	else:
		_sun.light_energy = 1.55
		_sun.rotation_degrees = Vector3(-36.0, -36.0, 0.0)
		_fill.light_energy = 0.32
		_fill.light_color = Color(1, 1, 1)
		_env.background_color = Color(0.26, 0.27, 0.29)
		_env.ambient_light_color = Color(0.78, 0.80, 0.84)
		_env.ambient_light_energy = 0.62
		for l in _mood_lights:
			l.queue_free()
		_mood_lights.clear()


func _shot_cam(fname: String, pos: Vector3, target: Vector3, fov: float) -> void:
	_cam.fov = fov
	_cam.position = pos
	_cam.look_at(target)
	await _capture(fname)


func _spawn(kind: String, glb: String, x: float, parent: Node3D, faction: String = "bandit") -> Node3D:
	var holder := Node3D.new()
	holder.name = "Holder_" + kind
	parent.add_child(holder)
	holder.position = Vector3(x, 0.0, 0.0)
	holder.rotation.y = PI
	var type_def: Dictionary = FactionsScript.apply_modifiers(faction, EnemyTypesScript.by_kind(kind)).duplicate(true)
	if glb != "":
		type_def["body_glb"] = glb
	var agent = EnemyAgentScript.new()
	agent.kind = kind
	agent.faction_id = faction
	agent.is_commander = false
	agent.duty = str(type_def.get("role", ""))
	agent.build_proxy_visual(holder, type_def)
	agent.free()
	print("FACET_SHOWCASE: spawn %s/%s body_glb=%s" % [faction, kind, glb])
	return holder


func _head_target(root: Node3D) -> Vector3:
	for n in root.find_children("*", "Skeleton3D", true, false):
		var skel := n as Skeleton3D
		var idx := skel.find_bone("head")
		if idx >= 0:
			var p: Vector3 = skel.global_transform * skel.get_bone_global_rest(idx).origin
			return Vector3(p.x, p.y + 0.055, p.z)
	return Vector3(0.0, 1.615, 0.0)


func _capture(fname: String) -> void:
	await get_tree().create_timer(0.25).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := OUT_DIR + "/" + fname
	var err := img.save_png(path)
	print("FACET_SHOWCASE: shot %s err=%d" % [path, err])