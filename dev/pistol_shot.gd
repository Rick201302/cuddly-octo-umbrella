extends Node3D

## P320 / 沙漠之鹰模型检查：侧面与后上方各拍一张，
## 确认轮廓、军绿套筒、以及机瞄是否露出套筒顶面。

func _ready() -> void:
	var cam := Camera3D.new()
	cam.fov = 38.0
	add_child(cam)
	cam.current = true

	var key := DirectionalLight3D.new()
	key.light_energy = 2.0
	key.rotation_degrees = Vector3(-42, -62, 0)
	add_child(key)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.9
	fill.rotation_degrees = Vector3(-18, 120, 0)
	add_child(fill)
	var rim := DirectionalLight3D.new()
	rim.light_energy = 0.7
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

	# 一块浅灰台面，靠明暗关系看出套筒顶面与准星的高度差。
	var floor_mesh := MeshInstance3D.new()
	var plane := BoxMesh.new()
	plane.size = Vector3(1.6, 0.02, 1.2)
	floor_mesh.mesh = plane
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.42, 0.42, 0.44)
	floor_mesh.material_override = floor_mat
	# 台面压低到握把以下：握把竖着往下伸约 0.16 米，台面高了会把整个握把埋进去。
	floor_mesh.position = Vector3(0.0, -0.19, 0.0)
	add_child(floor_mesh)

	# 两把手枪并排：P320 在 +Z 侧，沙漠之鹰在 -Z 侧，枪口都朝 -Z。
	var ids := ["p320", "deagle"]
	for i in ids.size():
		var def: WeaponDef = WeaponDefs.by_id(String(ids[i]))
		if def == null:
			print("PISTOLSHOT: 缺少武器 %s" % ids[i])
			continue
		var model: Node3D = WeaponModel.build(def)
		model.position = Vector3(0.0, -0.02, 0.13 - 0.26 * float(i))
		model.rotation_degrees = Vector3(0, 12, 0)
		add_child(model)
		print("PISTOLSHOT: %s tris=%d" % [def.id, _count(model)])

	# 第一张：右侧面，两把枪的轮廓与套筒厚度。
	cam.position = Vector3(0.52, 0.02, 0.0)
	cam.look_at(Vector3(0.0, -0.04, 0.0))
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/pistol_side.png")

	# 第二张：右上后方，看机瞄是否露出套筒顶面（沙漠之鹰套筒顶面 0.048 < 机瞄 0.060）。
	cam.position = Vector3(0.26, 0.16, 0.30)
	cam.look_at(Vector3(0.0, -0.03, -0.08))
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/pistol_sights.png")

	# 第三张：沙漠之鹰单把特写，确认军绿套筒与制退器。
	for child in get_children():
		if child is Node3D and child.name == "p320":
			child.visible = false
	print("PISTOLSHOT: 完成")
	get_tree().quit(0)


func _count(n: Node) -> int:
	var total := 0
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh != null:
			total += mi.mesh.get_faces().size() / 3
	return total
