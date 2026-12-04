extends Node3D

## 方形全息模型检查：前侧 3/4、后上方、正前窗、特写各一张。
## 只验证外观（外壳 / 镜片 / 旋钮 / QD 扳手 / 内衬），不涉及开镜链路。

func _ready() -> void:
	var cam := Camera3D.new()
	cam.fov = 32.0
	add_child(cam)
	cam.current = true

	var key := DirectionalLight3D.new()
	key.light_energy = 2.1
	key.rotation_degrees = Vector3(-42, -62, 0)
	add_child(key)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.9
	fill.rotation_degrees = Vector3(-18, 120, 0)
	add_child(fill)
	var rim := DirectionalLight3D.new()
	rim.light_energy = 0.8
	rim.rotation_degrees = Vector3(-70, 20, 0)
	add_child(rim)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.16, 0.17, 0.18)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.78, 0.78, 0.80)
	env.ambient_light_energy = 0.65
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var floor_mesh := MeshInstance3D.new()
	var plane := BoxMesh.new()
	plane.size = Vector3(1.8, 0.02, 1.4)
	floor_mesh.mesh = plane
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.40, 0.40, 0.42)
	floor_mesh.material_override = floor_mat
	floor_mesh.position = Vector3(0.0, -0.16, 0.0)
	add_child(floor_mesh)

	var def: WeaponDef = WeaponDefs.by_id("ar15")
	if def == null:
		print("HOLOSHOT: 缺少 ar15")
		get_tree().quit(2)
		return
	def.optic = "holo_sq"
	var model: Node3D = WeaponModel.build(def)
	add_child(model)
	print("HOLOSHOT: tris=%d optic=%s" % [_count(model), def.optic])

	cam.fov = 32.0
	cam.position = Vector3(0.34, 0.17, 0.16)
	cam.look_at(Vector3(0.0, 0.075, -0.10))
	await _shoot("res://dev/holo_side.png")

	cam.position = Vector3(0.10, 0.22, 0.26)
	cam.look_at(Vector3(0.0, 0.090, -0.06))
	await _shoot("res://dev/holo_rear.png")

	cam.fov = 26.0
	cam.position = Vector3(0.0, 0.095, 0.20)
	cam.look_at(Vector3(0.0, 0.093, -0.20))
	await _shoot("res://dev/holo_front.png")

	cam.fov = 24.0
	cam.position = Vector3(0.16, 0.15, 0.05)
	cam.look_at(Vector3(0.0, 0.092, -0.07))
	await _shoot("res://dev/holo_close.png")

	print("HOLOSHOT: 完成")
	get_tree().quit(0)


func _shoot(path: String) -> void:
	await get_tree().create_timer(0.35).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("HOLOSHOT: %s" % path)


func _count(n: Node) -> int:
	var total := 0
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh != null:
			total += mi.mesh.get_faces().size() / 3
	return total
