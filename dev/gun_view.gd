extends Node

## 纯模型查看器：不加载关卡，把 4 把枪并排正对侧面拍一张，用来确认
## "枪是一堆片片"到底是模型本身，还是场景里某个变换/缩放把模型压塌了。

func _ready() -> void:
	var cam := Camera3D.new()
	cam.fov = 45.0
	add_child(cam)
	cam.current = true

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.6
	sun.rotation_degrees = Vector3(-35, -55, 0)
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.7
	fill.rotation_degrees = Vector3(-20, 130, 0)
	add_child(fill)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.22, 0.22, 0.22)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.7, 0.7)
	env.ambient_light_energy = 0.5
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# 一排放 4 把，间隔 1.1 米（枪长约 0.85，够分开）
	var defs: Array = WeaponDefs.all()
	var picked: Array = []
	for d in defs:
		if picked.size() >= 4:
			break
		picked.append(d)
	for i in picked.size():
		var def: WeaponDef = picked[i]
		var model: Node3D = WeaponModel.build(def)
		model.position = Vector3((i - 1.5) * 1.15, 0.0, 0.0)
		# 稍微转一下，让侧面 + 斜上都能看到厚度
		model.rotation_degrees = Vector3(0, 20, 0)
		add_child(model)
		print("GUNVIEW: %s tris=%d" % [def.id, _count(model)])

	# 相机在 +X 侧，正对枪身侧面
	cam.position = Vector3(3.4, 0.55, 0.9)
	cam.look_at(Vector3(0, 0.05, 0))
	await get_tree().create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/gun_side.png")
	print("GUNVIEW: res://dev/gun_side.png")

	# 逆光：把主光转到相机对侧（枪背后），复现"对着太阳/手电筒时枪变透明"。
	# 如果这时能看到枪身后面的背景，说明是背面剔除 + 面片绕序，不是材质透明度。
	sun.rotation_degrees = Vector3(-22, 145, 0)
	sun.light_energy = 3.2
	fill.rotation_degrees = Vector3(-50, 30, 0)
	fill.light_energy = 1.4
	await get_tree().create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/gun_backlit.png")
	print("GUNVIEW: res://dev/gun_backlit.png")
	get_tree().quit(0)


func _count(n: Node) -> int:
	var total := 0
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh != null:
			total += mi.mesh.get_faces().size() / 3
	return total
