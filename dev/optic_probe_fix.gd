extends Node

## 修后复拍：GLB 机瞄整块摘除之后再看眼位 / 3/4 视角。
## 对 ak47 / qbz191 / vector 各建两套状态（默认机瞄 iron_ar、装 reddot_tube），
## 从射手眼位（光轴后方 0.25m、眼高 = sight_height）与 3/4 前侧各拍一张。
## 用法：godot --path . res://dev/optic_probe_fix.tscn（窗口模式，不要 --headless）

const WEAPONS := ["ak47", "qbz191", "vector", "qbz95", "qjb95", "qbu191"]
const OPTICS := ["iron_ar", "reddot_tube"]
const OUT := "res://dev/fix_"

var cam: Camera3D


func _ready() -> void:
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.6
	sun.rotation_degrees = Vector3(-40, -55, 0)
	sun.shadow_enabled = true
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
	cam.fov = 50.0
	cam.near = 0.005
	add_child(cam)
	cam.current = true

	for wid: String in WEAPONS:
		for oid: String in OPTICS:
			await _probe(wid, oid)
	get_tree().quit(0)


func _probe(wid: String, oid: String) -> void:
	var base: WeaponDef = WeaponDefs.by_id(wid)
	if base == null:
		push_error("OPTIC_PROBE: 没有武器 " + wid)
		return
	var def: WeaponDef = base.duplicate() as WeaponDef
	def.optic = oid
	def.sight_height = Optics.sight_height_of(oid)
	def.ads_pos = Vector3(def.ads_pos.x, -def.sight_height, def.ads_pos.z)
	# 默认弹匣/枪托/枪口，不引入配件变量。
	var model := WeaponModel.build(def, false, {})
	add_child(model)
	await get_tree().process_frame
	await get_tree().process_frame

	var tag := "%s_%s" % [wid, oid]
	var h: float = def.sight_height
	var win: Vector3 = Optics.by_id(oid)["window_pos"]
	print("OPTIC_PROBE: %s h=%.3f win=%s model_len=%.2f" % [tag, h, str(win), def.model_len])
	_dump_aabb(model, tag)

	# 射手眼位：光轴后方 0.25m，眼高 = 光轴高。
	cam.fov = 50.0
	cam.position = Vector3(0.0, h, win.z + 0.25)
	cam.look_at(Vector3(0.0, h, -3.0), Vector3.UP)
	await _snap("res://dev/fix_%s_eye.jpg" % tag)

	# 3/4 侧前方：从枪口一侧往机匣看，专门看镜座和导轨/机瞄的穿插。
	cam.fov = 42.0
	cam.position = Vector3(0.30, h + 0.11, win.z - 0.36)
	cam.look_at(Vector3(0.0, h - 0.005, win.z + 0.03), Vector3.UP)
	await _snap("res://dev/fix_%s_quarter.jpg" % tag)

	model.queue_free()
	await get_tree().process_frame


func _snap(file: String) -> void:
	await get_tree().create_timer(0.35).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_jpg(file, 0.92)
	print("OPTIC_PROBE: saved " + file)


func _dump_aabb(root: Node, tag: String) -> void:
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var bb: AABB = mi.global_transform * mi.mesh.get_aabb()
		print("OPTIC_PROBE:   %s %s y[%.3f,%.3f] z[%.3f,%.3f] x[%.3f,%.3f]" % [
			tag, mi.name,
			bb.position.y, bb.position.y + bb.size.y,
			bb.position.z, bb.position.z + bb.size.z,
			bb.position.x, bb.position.x + bb.size.x,
		])