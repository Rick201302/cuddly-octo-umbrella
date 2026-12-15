extends Node

## 修后侧视：整枪左侧照一张，检查整块剔除有没有在枪身上留下破洞。
## 用法：godot --path . res://dev/fix_side.tscn（窗口模式）

const SHOTS := [
	["ak47", "reddot_tube"],
	["ak12", "reddot_tube"],
	["qbz95", "reddot_tube"],
	["qjb95", "reddot_tube"],
	["qbz191", "reddot_tube"],
	["vector", "reddot_micro"],
]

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
	cam.fov = 42.0
	cam.near = 0.005
	add_child(cam)
	cam.current = true

	for pair: Array in SHOTS:
		await _shot(String(pair[0]), String(pair[1]))
	get_tree().quit(0)


func _shot(wid: String, oid: String) -> void:
	var base: WeaponDef = WeaponDefs.by_id(wid)
	if base == null:
		return
	var def: WeaponDef = base.duplicate() as WeaponDef
	def.optic = oid
	def.sight_height = Optics.sight_height_of(oid)
	def.ads_pos = Vector3(def.ads_pos.x, -def.sight_height, def.ads_pos.z)
	var model := WeaponModel.build(def, false, {})
	add_child(model)
	await get_tree().process_frame
	await get_tree().process_frame
	var h: float = def.sight_height
	var mid: float = (model.get_child(0) as Node3D).position.z if model.get_child_count() > 0 else 0.0
	cam.position = Vector3(1.05, h + 0.06, -0.18)
	cam.look_at(Vector3(0.0, h - 0.02, -0.18), Vector3.UP)
	await get_tree().create_timer(0.35).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_jpg("res://dev/side_%s_%s.jpg" % [wid, oid], 0.92)
	print("FIX_SIDE: saved %s %s" % [wid, oid])
	model.queue_free()
	await get_tree().process_frame
