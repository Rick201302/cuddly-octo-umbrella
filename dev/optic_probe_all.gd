extends Node

## 全部 GLB 枪 × 默认瞄具 的眼位/3/4 取证，确认「模型自带机瞄 vs 携带瞄具」冲突范围。
## 用法：godot --path . res://dev/optic_probe_all.tscn（窗口模式）

const WEAPONS := ["ak47", "ak12", "qbz191", "qbz192", "qbz95", "qjb95", "qbu191", "ump45", "vector"]

var cam: Camera3D


func _ready() -> void:
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.6
	sun.rotation_degrees = Vector3(-40, -55, 0)
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.7
	fill.rotation_degrees = Vector3(-12, 125, 0)
	add_child(fill)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.31, 0.32, 0.34)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.78, 0.80, 0.84)
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	cam = Camera3D.new()
	cam.near = 0.005
	add_child(cam)
	cam.current = true

	for wid: String in WEAPONS:
		await _probe(wid)
	get_tree().quit(0)


func _probe(wid: String) -> void:
	var base: WeaponDef = WeaponDefs.by_id(wid)
	if base == null:
		return
	var oid: String = base.optic
	var def: WeaponDef = base.duplicate() as WeaponDef
	def.sight_height = Optics.sight_height_of(oid)
	def.ads_pos = Vector3(def.ads_pos.x, -def.sight_height, def.ads_pos.z)
	var model := WeaponModel.build(def, false, {})
	add_child(model)
	await get_tree().process_frame
	await get_tree().process_frame
	var h: float = def.sight_height
	var win: Vector3 = Optics.by_id(oid)["window_pos"]
	print("OPTIC_PROBE_ALL: %s optic=%s h=%.3f" % [wid, oid, h])

	cam.fov = 50.0
	cam.position = Vector3(0.0, h, win.z + 0.25)
	cam.look_at(Vector3(0.0, h, -3.0), Vector3.UP)
	await _snap("res://dev/optic_%s_%s_eye.jpg" % [wid, oid])

	cam.fov = 42.0
	cam.position = Vector3(0.30, h + 0.11, win.z - 0.36)
	cam.look_at(Vector3(0.0, h - 0.005, win.z + 0.03), Vector3.UP)
	await _snap("res://dev/optic_%s_%s_quarter.jpg" % [wid, oid])
	model.queue_free()
	await get_tree().process_frame


func _snap(file: String) -> void:
	await get_tree().create_timer(0.3).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_jpg(file, 0.92)
	print("OPTIC_PROBE_ALL: saved " + file)
