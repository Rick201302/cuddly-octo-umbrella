extends Node3D

## 腕口隔离自检（clip-fix）：只摆前臂网格 + 手套零件，用纯色区分材质，
## 一眼就能看出「袖口有没有缝、过渡件盖住了哪一段」。
##   蓝 = 前臂网格（fp 袖子，girth 0.85）
##   红 = _mount_glove 里的腕口过渡件
##   绿 = 手套主体   黄 = 护片   橙 = 绑带

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const FpHandsScript := preload("res://scripts/player/fp_hands.gd")

var _mats: Dictionary = {}


func _ready() -> void:
	FpHandsScript._ensure_fp_hand_glb()
	var agent: Node = EnemyAgentScript.new()
	add_child(agent)

	var holder := Node3D.new()
	holder.position = Vector3(0, 1.0, 0)
	add_child(holder)
	var wrist := Transform3D(Basis(), Vector3.ZERO)
	agent.call("_mount_glove", holder, wrist, false,
		_mat("glove", Color(0.15, 0.55, 0.18)), _mat("pad", Color(0.85, 0.8, 0.15)),
		_mat("strap", Color(0.95, 0.55, 0.1)), _mat("sleeve", Color(0.12, 0.35, 0.85)))
	var fore: Mesh = FpHandsScript._fp_sleeve_fore
	if fore != null:
		agent.call("_arm_mesh_seg", holder, Vector3(0, 0, 0.34), Vector3(0, 0, 0.0),
			fore, _mat("arm", Color(0.2, 0.45, 0.95)), 0.85, true)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.08, 0.08, 0.09)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.72, 0.78)
	env.ambient_light_energy = 1.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-30.0, 160.0, 0.0)
	key.light_energy = 3.0
	add_child(key)

	var cam := Camera3D.new()
	cam.fov = 32.0
	add_child(cam)
	var views := [
		["side", Vector3(0.26, 1.06, 0.10), Vector3(0.0, 1.0, 0.05)],
		["back", Vector3(0.10, 1.10, 0.30), Vector3(0.0, 1.0, 0.06)],
		["front", Vector3(0.12, 1.02, -0.22), Vector3(0.0, 1.0, 0.04)],
	]
	for view: Array in views:
		cam.position = view[1]
		cam.look_at(view[2])
		for i in 6:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path := "res://dev/shots/clip_wrist_%s.png" % str(view[0])
		img.save_png(path)
		print("WRIST: ", path)
	get_tree().quit(0)


func _mat(key: String, color: Color) -> StandardMaterial3D:
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 0.65
	_mats[key] = m
	return m
