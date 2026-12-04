extends Node3D

## 展示台：一张新支援设备/弹体全景 + 一张铝箔烟雾近景，出图给用户看外观。

const JammerScript := preload("res://scripts/combat/jammer_device.gd")

var _cam: Camera3D


func _ready() -> void:
	_build_stage()
	var jammer: Node3D = JammerScript.new()
	add_child(jammer)
	jammer.global_position = Vector3(-2.6, 0.0, 0.0)

	var can_j := MarkerModels.build("marker_jammer")
	can_j.scale = Vector3.ONE * 4.0
	add_child(can_j)
	can_j.global_position = Vector3(0.4, 0.2, 1.6)
	var can_c := MarkerModels.build("marker_chaff")
	can_c.scale = Vector3.ONE * 4.0
	add_child(can_c)
	can_c.global_position = Vector3(1.4, 0.2, 1.6)

	await get_tree().create_timer(0.6).timeout
	_shot("res://dev/support_show.png")

	# 铝箔烟：相机挪到场边看一团，和普通白烟一样挡眼，但热像也压不淡。
	_cam.global_position = Vector3(11.5, 6.2, 13.5)
	_cam.look_at(Vector3(3.4, 2.2, -1.8))
	Support._burst_chaff(Vector3(3.4, 0.2, -1.8), false)
	await get_tree().create_timer(2.8).timeout
	_shot("res://dev/support_chaff.png")

	await get_tree().create_timer(0.2).timeout
	get_tree().quit()


func _shot(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("SUPPORT_SHOW: 已存图 %s" % path)


func _build_stage() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.30, 0.34, 0.40)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.50, 0.53, 0.58)
	e.ambient_light_energy = 0.40
	env.environment = e
	add_child(env)

	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-46.0, -38.0, 0.0)
	light.light_energy = 1.25
	add_child(light)

	var ground := MeshInstance3D.new()
	var pm := PlaneMesh.new()
	pm.size = Vector2(36.0, 36.0)
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.34, 0.35, 0.34)
	gmat.roughness = 0.95
	pm.material = gmat
	ground.mesh = pm
	add_child(ground)

	_cam = Camera3D.new()
	_cam.fov = 58.0
	add_child(_cam)
	_cam.global_position = Vector3(4.6, 2.4, 6.6)
	_cam.look_at(Vector3(0.0, 1.9, 0.6))
