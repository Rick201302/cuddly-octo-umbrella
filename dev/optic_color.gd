extends Node

## 染色取证：GLB 机体（Base/Stock/Mag/Muzzle）= 红色，程序瞄具几何 = 绿色，
## 看清「模型自带机瞄」与「程序瞄具」各自的占位与相互穿插。
## 用法：godot --path . res://dev/optic_color.tscn

const CASES := [["ak47", "reddot_tube"], ["qbz192", "reddot_micro"], ["qbz95", "reddot_tube"],
	["qjb95", "reddot_tube"], ["qbz191", "reddot_tube"], ["vector", "reddot_tube"]]

var cam: Camera3D
var red: StandardMaterial3D
var green: StandardMaterial3D


func _ready() -> void:
	red = StandardMaterial3D.new()
	red.albedo_color = Color(0.75, 0.10, 0.10)
	red.roughness = 0.7
	green = StandardMaterial3D.new()
	green.albedo_color = Color(0.10, 0.80, 0.25)
	green.roughness = 0.6
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.8
	sun.rotation_degrees = Vector3(-40, -55, 0)
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.5, 0.52, 0.55)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.9, 0.9, 0.9)
	env.ambient_light_energy = 0.8
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	cam = Camera3D.new()
	cam.near = 0.005
	add_child(cam)
	cam.current = true
	for c in CASES:
		await _probe(String(c[0]), String(c[1]))
	get_tree().quit(0)


func _probe(wid: String, oid: String) -> void:
	var base: WeaponDef = WeaponDefs.by_id(wid)
	if base == null:
		return
	var def: WeaponDef = base.duplicate() as WeaponDef
	def.optic = oid
	def.sight_height = Optics.sight_height_of(oid)
	def.ads_pos = Vector3(def.ads_pos.x, -def.sight_height, def.ads_pos.z)
	var model := WeaponModel.build(def, false, {})
	add_child(model)
	for c in model.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null:
			continue
		var is_gun: bool = mi.name.begins_with("Base") or mi.name.begins_with("Stock") 			or mi.name.begins_with("Mag") or mi.name.begins_with("Muzzle")
		for s in mi.mesh.get_surface_count():
			mi.set_surface_override_material(s, red if is_gun else green)
	await get_tree().process_frame
	await get_tree().process_frame
	var h: float = def.sight_height
	var win: Vector3 = Optics.by_id(oid)["window_pos"]
	cam.fov = 50.0
	cam.position = Vector3(0.0, h, win.z + 0.25)
	cam.look_at(Vector3(0.0, h, -3.0), Vector3.UP)
	await _snap("res://dev/color_%s_%s_eye.jpg" % [wid, oid])
	cam.fov = 42.0
	cam.position = Vector3(0.24, h + 0.09, win.z - 0.30)
	cam.look_at(Vector3(0.0, h - 0.005, win.z + 0.03), Vector3.UP)
	await _snap("res://dev/color_%s_%s_quarter.jpg" % [wid, oid])
	model.queue_free()
	await get_tree().process_frame


func _snap(file: String) -> void:
	await get_tree().create_timer(0.25).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_jpg(file, 0.92)
	print("COLOR: saved " + file)
