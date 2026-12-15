extends Node3D

## 手部近景：单个步枪兵，从侧前方看持枪手（右手握把 / 左手护木）。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")


func _ready() -> void:
	_build_stage()
	var type_def: Dictionary = FactionsScript.apply_modifiers(
		"bandit", EnemyTypesScript.by_kind("rifleman"))
	var holder := Node3D.new()
	holder.rotation.y = PI - 0.55
	add_child(holder)
	var agent = EnemyAgentScript.new()
	agent.kind = "rifleman"
	agent.faction_id = "bandit"
	agent.build_proxy_visual(holder, type_def)
	agent.free()
	for i in 12:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/shots/hands_closeup.png")
	print("HANDS: saved size=", img.get_size())
	get_tree().quit(0)


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.06, 0.065, 0.075)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.50, 0.52, 0.58)
	env.ambient_light_energy = 1.3
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8.0, 6.0)
	ground.mesh = plane
	add_child(ground)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-34.0, 130.0, 0.0)
	key.light_energy = 3.8
	key.shadow_enabled = true
	add_child(key)

	var fill := OmniLight3D.new()
	fill.position = Vector3(-1.0, 1.7, 1.6)
	fill.light_energy = 2.4
	fill.omni_range = 5.0
	fill.light_color = Color(1.0, 0.92, 0.8)
	add_child(fill)

	# 相机放在枪身侧向（与枪轴垂直），否则镜头顺着枪管看进去只剩一个端面。
	var cam := Camera3D.new()
	cam.position = Vector3(1.02, 1.31, 0.70)
	cam.fov = 34.0
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.17, -0.06))
