extends Node3D

## 派系外观对比图：三个敌对派系 × 五种兵种，验证「同一套身体 + 派系小件」的差异是否够看。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")

const ROWS := [
	{"faction": "bandit", "kinds": ["rifleman", "rusher", "heavy", "sniper", "medic"]},
	{"faction": "irregular", "kinds": ["commander", "rifleman", "grenadier", "sniper", "medic"]},
	{"faction": "taliban", "kinds": ["commander", "rifleman", "heavy", "sniper", "medic"]},
]
const SPACING := 0.92
const ROW_DEPTH := 1.15

var _cam: Camera3D


func _ready() -> void:
	_build_stage()
	var row_count := ROWS.size()
	for r in row_count:
		var row: Dictionary = ROWS[r]
		var faction := str(row["faction"])
		var kinds: Array = row["kinds"]
		for i in kinds.size():
			var kind := str(kinds[i])
			var type_def: Dictionary = FactionsScript.apply_modifiers(
				faction, EnemyTypesScript.by_kind(kind))
			var holder := Node3D.new()
			holder.name = "Char_%s_%s" % [faction, kind]
			holder.position = Vector3(
				(float(i) - (float(kinds.size()) - 1.0) * 0.5) * SPACING,
				0.0, (float(r) - (float(row_count) - 1.0) * 0.5) * ROW_DEPTH)
			holder.rotation.y = PI - 0.16
			add_child(holder)
			var agent = EnemyAgentScript.new()
			agent.kind = kind
			agent.faction_id = faction
			agent.is_commander = kind == "commander" or kind == "boss"
			agent.duty = str(type_def.get("role", ""))
			agent.build_proxy_visual(holder, type_def)
			agent.free()
	for i in 12:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://dev/shots"))
	img.save_png("res://dev/shots/char_lineup.png")
	print("LINEUP: saved res://dev/shots/char_lineup.png size=", img.get_size())
	get_tree().quit(0)


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.055, 0.06, 0.07)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.42, 0.46, 0.55)
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.glow_enabled = true
	env.glow_intensity = 0.35
	env.ssao_enabled = true
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var ground_mat := StandardMaterial3D.new()
	ground_mat.albedo_color = Color(0.10, 0.10, 0.11)
	ground_mat.roughness = 0.75
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(16.0, 10.0)
	ground.mesh = plane
	ground.material_override = ground_mat
	add_child(ground)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-42.0, 160.0, 0.0)
	key.light_energy = 3.4
	key.light_color = Color(1.0, 0.94, 0.86)
	key.shadow_enabled = true
	add_child(key)

	var rim := OmniLight3D.new()
	rim.position = Vector3(0.0, 2.5, -2.6)
	rim.light_energy = 5.0
	rim.omni_range = 9.0
	rim.light_color = Color(0.42, 0.62, 1.0)
	add_child(rim)

	var fill := OmniLight3D.new()
	fill.position = Vector3(0.0, 2.4, 3.4)
	fill.light_energy = 3.4
	fill.omni_range = 12.0
	fill.light_color = Color(1.0, 0.88, 0.74)
	add_child(fill)

	_cam = Camera3D.new()
	_cam.position = Vector3(0.0, 2.05, 6.35)
	_cam.fov = 42.0
	add_child(_cam)
	_cam.look_at(Vector3(0.0, 0.98, -0.15))
