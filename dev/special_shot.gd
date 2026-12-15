extends Node

## 特殊武器皮肤取证场景：三把特殊枪各拍一张，看枪身与配件是不是同一套皮肤。
## 用法：godot --path <项目> res://dev/special_shot.tscn -- <shot> [输出前缀]
##   base  三把枪各自锁死的原配（枪身 + 消音管/加长匣/握把）
##   att   同一把枪换成一套满配件（弹鼓 / 消音器 / 重型托 / 垂直握把）

const SPECIAL := ["hk416x", "dmrx", "ump45x"]

## 满配件：每把枪都挑该枪真有的型号，皮肤要能盖住弹鼓、消音器、前握把和枪托。
const FULL := {
	"hk416x": {"mag": "drum_60", "muzzle": "suppressor", "stock": "stock_precision", "grip": "vertical"},
	"dmrx": {"mag": "drum_60", "muzzle": "muzzle_supp_heavy", "stock": "stock_sniper", "grip": "grip_ergo"},
	"ump45x": {"mag": "drum_60", "muzzle": "suppressor", "stock": "stock_heavy", "grip": "vertical"},
}


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var shot := "base" if args.is_empty() else String(args[0])
	var prefix := "special_" + shot
	if args.size() > 1:
		prefix = String(args[1])

	var cam := Camera3D.new()
	cam.fov = 36.0
	add_child(cam)
	cam.current = true

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.7
	sun.rotation_degrees = Vector3(-40, -58, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.9
	fill.rotation_degrees = Vector3(-12, 118, 0)
	add_child(fill)
	var rim := DirectionalLight3D.new()
	rim.light_energy = 1.1
	rim.rotation_degrees = Vector3(18, 30, 0)
	add_child(rim)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.26, 0.27, 0.30)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.76, 0.82)
	env.ambient_light_energy = 0.42
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8, 8)
	floor_mesh.mesh = plane
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.22, 0.23, 0.25)
	fm.roughness = 0.9
	floor_mesh.material_override = fm
	floor_mesh.position = Vector3(0, -0.42, 0)
	add_child(floor_mesh)

	var entries: Array = []
	if shot == "crow":
		entries = [["ump45x", {}], ["ump45x", Dictionary(FULL["ump45x"])],
				["ump45x", {"mag": "drum_60"}]]
	elif shot == "att":
		for id: String in SPECIAL:
			entries.append([id, Dictionary(FULL.get(id, {}))])
	else:
		for id: String in SPECIAL:
			entries.append([id, {}])

	var models: Array = []
	var y := 0.0
	var step := 0.34 if shot == "crow" else 0.32
	for entry: Array in entries:
		var def: WeaponDef = WeaponDefs.by_id(String(entry[0]))
		if def == null:
			continue
		var model := WeaponModel.build(def, false, entry[1])
		model.position = Vector3(0.0, y, 0.0)
		add_child(model)
		models.append(model)
		print("SPEC: %s %s tris=%d" % [def.id, def.display_name, _count(model)])
		y += step

	var mid := (models.size() - 1) * step * 0.5
	var span := maxf(0.5, (models.size() - 1) * step)
	cam.position = Vector3(0.95 + span * 1.35, mid + 0.08, -0.05)
	cam.look_at(Vector3(0.0, mid - 0.02, -0.05))
	await _snap(prefix + "_side.png")

	for m in models:
		(m as Node3D).rotation_degrees = Vector3(0, 38, 0)
	cam.fov = 40.0
	cam.position = Vector3(0.78 + span * 1.05, mid + 0.34 + span * 0.30, -0.70 - span * 0.55)
	cam.look_at(Vector3(0.0, mid - 0.02, -0.05))
	await _snap(prefix + "_quarter.png")
	get_tree().quit(0)


func _snap(file: String) -> void:
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/" + file)
	print("SPEC: saved res://dev/" + file)


func _count(n: Node) -> int:
	var total := 0
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh != null and mi.visible:
			total += mi.mesh.get_faces().size() / 3
	return total
