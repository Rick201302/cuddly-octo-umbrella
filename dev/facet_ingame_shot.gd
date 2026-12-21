extends Node3D
## 折面全兵种 / 暗影小队 / 终局 Boss 的「游戏内组装链路」预览（窗口模式；headless 不出图）。
## 用法：godot --path <repo> --resolution 1600x900 res://dev/facet_ingame_shot.tscn
## 走 EnemyAgent.build_proxy_visual + Factions.apply_modifiers + EnemyTypes.by_kind，与实战同一套组装代码。
## 输出：tools/blender/facet_variants/review/ingame/*.png

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const OUT_DIR := "res://tools/blender/facet_variants/review/ingame"

var _cam: Camera3D
var _env: Environment
var _sun: DirectionalLight3D
var _fill: DirectionalLight3D
var _mood_lights: Array[Light3D] = []

func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_setup_world()
	await get_tree().process_frame

	# 0) 普通兵种：步枪兵=A，重装=B（保留原护目镜），狙击=C
	var row := Node3D.new()
	add_child(row)
	var normals := [["rifleman", 0.0], ["heavy", 1.0], ["sniper", 2.0]]
	for d in normals:
		_spawn(String(d[0]), "", (float(d[1]) - 1.0) * 0.86, row, "bandit", false)
	await _wait(0.5)
	await _shot_cam("normals_lineup.png", Vector3(0.0, 1.30, 5.20), Vector3(0.0, 1.08, 0.0), 25.0)
	await _shot_cam("normals_lineup_angle.png", Vector3(2.2, 1.55, 4.35), Vector3(0.0, 1.05, 0.0), 24.0)
	row.queue_free()
	await _wait(0.2)

	# 1) 暗影小队（blackfox）四人：游戏内组装（暗影 GLB + 红色镜缝/胸核）
	var srow := Node3D.new()
	add_child(srow)
	var shadows := [["commander", 0.0], ["heavy", 1.0], ["sniper", 2.0], ["rifleman", 3.0]]
	for d in shadows:
		_spawn(String(d[0]), "", (float(d[1]) - 1.5) * 0.84, srow, "blackfox", false)
	await _wait(0.5)
	await _shot_cam("shadow_lineup.png", Vector3(0.0, 1.30, 5.45), Vector3(0.0, 1.08, 0.0), 25.0)
	await _shot_cam("shadow_lineup_angle.png", Vector3(2.6, 1.55, 4.55), Vector3(0.0, 1.05, 0.0), 24.0)
	await _shot_cam("shadow_lineup_bust.png", Vector3(0.0, 1.60, 3.50), Vector3(0.0, 1.44, 0.0), 22.0)
	srow.queue_free()
	await _wait(0.2)

	# 2) 暗影·终局（shadow_final）普通成员：六人，验证 juggernaut/assassin/medic 也套暗影 GLB
	var frow := Node3D.new()
	add_child(frow)
	var finals := [["commander", 0.0], ["heavy", 1.0], ["juggernaut", 2.0], ["sniper", 3.0], ["assassin", 4.0], ["medic", 5.0]]
	for d in finals:
		_spawn(String(d[0]), "", (float(d[1]) - 2.5) * 0.80, frow, "shadow_final", false)
	await _wait(0.5)
	await _shot_cam("shadow_final_lineup.png", Vector3(0.0, 1.35, 6.55), Vector3(0.0, 1.10, 0.0), 26.0)
	await _shot_cam("shadow_final_lineup_angle.png", Vector3(3.3, 1.70, 5.40), Vector3(0.0, 1.06, 0.0), 25.0)
	frow.queue_free()
	await _wait(0.2)

	# 3) 普通 Boss（boss_squad，非精英）作为对照
	var nrow := Node3D.new()
	add_child(nrow)
	_spawn("boss", "", 0.0, nrow, "boss_squad", false)
	await _wait(0.5)
	await _shot_cam("boss_normal.png", Vector3(0.0, 1.28, 5.10), Vector3(0.0, 1.16, 0.0), 27.0)
	nrow.queue_free()
	await _wait(0.2)

	# 4) 生涯第 60 章终局 Boss（shadow_final + elite_boss）：游戏内组装，带手臂/手套/武器
	var brow := Node3D.new()
	add_child(brow)
	var boss_holder := _spawn("boss", "", 0.0, brow, "shadow_final", true)
	await _wait(0.5)
	var ht := _head_target(boss_holder)
	var h := ht.y - 0.055
	await _shot_cam("boss_elite_front.png", Vector3(0.0, h - 0.12, 6.95), Vector3(0.0, h - 0.24, 0.0), 28.0)
	await _shot_cam("boss_elite_angle.png", Vector3(2.95, h + 0.04, 6.15), Vector3(0.0, h - 0.24, 0.0), 28.0)
	await _shot_cam("boss_elite_angle_left.png", Vector3(-2.95, h + 0.04, 6.15), Vector3(0.0, h - 0.24, 0.0), 28.0)
	await _shot_cam("boss_elite_back.png", Vector3(2.05, h + 0.14, -6.35), Vector3(0.0, h - 0.24, 0.0), 28.0)
	_cam.fov = 15.0
	_cam.position = ht + Vector3(0.0, 0.03, 3.55)
	_cam.look_at(ht)
	await _capture("boss_elite_head.png")
	_cam.position = ht + Vector3(1.25, 0.08, 3.15)
	_cam.look_at(ht)
	await _capture("boss_elite_head_angle.png")
	# 暗调：冷色轮廓 + 红色自发光
	_set_mood(true)
	await _shot_cam("boss_elite_dark.png", Vector3(1.75, h + 0.02, 5.65), Vector3(0.0, h - 0.22, 0.0), 29.0)
	_cam.fov = 16.0
	_cam.position = ht + Vector3(1.00, 0.10, 3.30)
	_cam.look_at(ht)
	await _capture("boss_elite_head_dark.png")
	_set_mood(false)
	brow.queue_free()

	print("FACET_INGAME: DONE")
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
		# 冷光轮廓为主，红色只靠自发光与极弱低位补光，避免整身被染红。
		_sun.light_energy = 0.26
		_sun.light_color = Color(0.62, 0.74, 1.0)
		_sun.rotation_degrees = Vector3(-32.0, 48.0, 0.0)
		_fill.light_energy = 0.22
		_fill.light_color = Color(0.30, 0.50, 0.95)
		_env.background_color = Color(0.012, 0.016, 0.024)
		_env.ambient_light_color = Color(0.26, 0.34, 0.48)
		_env.ambient_light_energy = 0.16
		for i in range(4):
			var l := OmniLight3D.new()
			if i == 3:
				l.light_color = Color(0.35, 0.58, 1.0)
				l.light_energy = 1.6
				l.omni_range = 3.4
				l.position = Vector3(-0.6, 2.55, -1.15)
			else:
				l.light_color = Color(1.0, 0.14, 0.05) if i != 1 else Color(1.0, 0.30, 0.10)
				l.light_energy = 0.14 if i == 0 else 0.09
				l.omni_range = 1.5
				l.omni_attenuation = 1.8
				l.position = [Vector3(0.0, 1.45, 1.05), Vector3(1.6, 2.25, 0.90), Vector3(-1.7, 1.35, 0.90)][i]
			add_child(l)
			_mood_lights.append(l)
	else:
		_sun.light_energy = 1.55
		_sun.rotation_degrees = Vector3(-36.0, -36.0, 0.0)
		_fill.light_energy = 0.32
		_sun.light_color = Color(1, 1, 1)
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
	print("FACET_INGAME: spawn %s/%s elite=%s body_glb=%s" % [faction, kind, str(elite), str(type_def.get("body_glb", ""))])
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
	await _wait(0.25)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := ProjectSettings.globalize_path(OUT_DIR) + "/" + fname
	var err := img.save_png(path)
	print("FACET_INGAME: shot %s err=%d" % [path, err])