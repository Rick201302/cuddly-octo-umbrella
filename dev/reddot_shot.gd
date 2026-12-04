extends Node3D

## 两个红点瞄具的现状截图，用来确认"（ ）方形外壳"要改的是哪一只。
## 每只拍 3/4 侧视 + 后视两张。

const OPICS := ["reddot_micro", "reddot_tube"]


func _ready() -> void:
	var cam := Camera3D.new()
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

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.17, 0.18, 0.19)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.78, 0.78, 0.80)
	env.ambient_light_energy = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var holder := Node3D.new()
	add_child(holder)

	for id in OPICS:
		var def: WeaponDef = WeaponDefs.by_id("ar15").duplicate()
		def.optic = id
		var model: Node3D = WeaponModel.build(def)
		holder.add_child(model)
		var tag: String = id.replace("reddot_", "red_")
		cam.fov = 30.0
		cam.position = Vector3(0.30, 0.16, 0.14)
		cam.look_at(Vector3(0.0, 0.095, -0.10))
		await _shoot("res://dev/%s_side.png" % tag)
		cam.fov = 30.0
		cam.position = Vector3(0.0, 0.105, 0.24)
		cam.look_at(Vector3(0.0, 0.098, -0.10))
		await _shoot("res://dev/%s_rear.png" % tag)
		holder.remove_child(model)
		model.queue_free()

	print("RRDOT: 完成")
	get_tree().quit(0)


func _shoot(path: String) -> void:
	await get_tree().create_timer(0.35).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)
	print("RRDOT: %s" % path)
