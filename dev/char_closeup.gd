extends Node3D

## 近景检查：三个派系的步枪兵，重点看头部件、胸前小件和持枪手。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")

const FACTION := ["bandit", "irregular", "taliban"]


func _ready() -> void:
	_build_stage()
	for i in FACTION.size():
		var faction := str(FACTION[i])
		var type_def: Dictionary = FactionsScript.apply_modifiers(
			faction, EnemyTypesScript.by_kind("rifleman"))
		var holder := Node3D.new()
		holder.position = Vector3((float(i) - 1.0) * 0.62, 0.0, 0.0)
		holder.rotation.y = PI - 0.42
		add_child(holder)
		var agent = EnemyAgentScript.new()
		agent.kind = "rifleman"
		agent.faction_id = faction
		agent.build_proxy_visual(holder, type_def)
		agent.free()
	for i in 12:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/shots/char_closeup.png")
	print("CLOSEUP: saved size=", img.get_size())
	get_tree().quit(0)


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.06, 0.065, 0.075)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.45, 0.48, 0.56)
	env.ambient_light_energy = 1.2
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.glow_enabled = true
	env.glow_intensity = 0.3

	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8.0, 6.0)
	ground.mesh = plane
	add_child(ground)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38.0, 150.0, 0.0)
	key.light_energy = 3.6
	key.shadow_enabled = true
	add_child(key)

	var rim := OmniLight3D.new()
	rim.position = Vector3(0.0, 2.0, -2.0)
	rim.light_energy = 4.0
	rim.omni_range = 6.0
	rim.light_color = Color(0.45, 0.62, 1.0)
	add_child(rim)

	var fill := OmniLight3D.new()
	fill.position = Vector3(0.0, 1.6, 2.2)
	fill.light_energy = 2.6
	fill.omni_range = 6.0
	fill.light_color = Color(1.0, 0.9, 0.78)
	add_child(fill)

	var cam := Camera3D.new()
	cam.position = Vector3(0.30, 1.46, 3.25)
	cam.fov = 30.0
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.14, 0.0))
