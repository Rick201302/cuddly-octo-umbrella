extends Node

## 玩家蒙皮身体截图：第一人称（相机放在眼睛位置，验证不看穿）与第三人称自建相机。
## 输出 res://dev/pvis_fp.png / res://dev/pvis_tp.png。

const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")

var _cam: Camera3D


func _ready() -> void:
	_build_world()
	var pv_a = PlayerVisualScript.new()
	pv_a.name = "PlayerA"
	add_child(pv_a)
	pv_a.build({
		"team": "blue",
		"faction": "player",
		"kind": "player",
		"armor_level": 2,
		"helmet_level": 2,
		"armor_parts": ["chest", "back", "thighs", "knees"],
		"helmet_parts": ["face", "ears"],
		"rig_id": "rig_light",
		"backpack": "backpack_small",
	})
	pv_a.set_layers(1)
	pv_a.set_cast_shadow(true)

	# 旁边站一个"联机替身"外观（别的派系 + 重甲 + 大背包），
	# 用来证明外观包真的能换派系/装备，而不是永远土匪步枪兵。
	var pv_b = PlayerVisualScript.new()
	pv_b.name = "PlayerB"
	add_child(pv_b)
	pv_b.position = Vector3(1.35, 0.0, 0.1)
	pv_b.rotation_degrees = Vector3(0, 18, 0)
	pv_b.build({
		"team": "red",
		"faction": "taliban",
		"kind": "rifleman",
		"body_color": Color(0.24, 0.22, 0.17),
		"gear_color": Color(0.15, 0.15, 0.13),
		"armor_level": 3,
		"helmet_level": 3,
		"armor_parts": ["chest", "back", "shoulders"],
		"helmet_parts": ["face", "jaw"],
		"rig_id": "rig_heavy",
		"backpack": "backpack_large",
	})
	pv_b.set_layers(1)
	pv_b.set_cast_shadow(true)
	pv_b.set_first_person(false)

	# 第一人称：相机放在眼位，身体切到第一人称（上半身隐藏、头骨缩到 2%）。
	pv_a.set_first_person(true)
	_cam.global_position = Vector3(0.0, 1.60, -0.24)
	_cam.rotation_degrees = Vector3(-12.0, 0.0, 0.0)
	await _shoot("res://dev/pvis_fp.png")

	# 第三人称：自建相机拉到侧后方，看整具蒙皮 + 装备。
	pv_a.set_first_person(false)
	_cam.global_position = Vector3(1.55, 1.50, 1.85)
	_cam.look_at(Vector3(0.62, 1.05, 0.0))
	await _shoot("res://dev/pvis_tp.png")

	print("PVIS_SHOT: done")
	get_tree().quit(0)


func _build_world() -> void:
	var world_env := WorldEnvironment.new()
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.42, 0.48, 0.56)
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.72, 0.76, 0.82)
	environment.ambient_light_energy = 0.9
	world_env.environment = environment
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -38.0, 0.0)
	sun.light_energy = 1.5
	sun.shadow_enabled = true
	add_child(sun)
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(30.0, 30.0)
	ground.mesh = plane
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.30, 0.32, 0.29)
	ground.material_override = gmat
	add_child(ground)
	_cam = Camera3D.new()
	_cam.name = "PvisCam"
	_cam.near = 0.03
	_cam.far = 200.0
	add_child(_cam)
	_cam.current = true


func _shoot(path: String) -> void:
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	var image := get_viewport().get_texture().get_image()
	image.save_png(path)
	print("PVIS_SHOT: %s %dx%d" % [path, image.get_width(), image.get_height()])
