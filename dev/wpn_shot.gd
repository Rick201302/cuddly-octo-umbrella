extends Node

## 武器模型取证场景：把试点枪摆出来拍侧面 / 斜侧 / 第一人称。
## 用法：godot --path <项目> res://dev/wpn_shot.tscn -- <shot> [输出前缀]
##   base  默认配件并排（当前 GLB 枪 + 仍是程序化的枪，方便对比）
##   att   同一把枪换四套配件
##   fp    第一人称腰射视角

const BASE := [
	["ar15", {}], ["akm", {}], ["smg", {}], ["pistol", {}],
]
const ATT := [
	["ar15", {"grip": "vertical", "muzzle": "flash_hider", "mag": "standard", "stock": "standard"}],
	["ar15", {"grip": "angled", "muzzle": "suppressor", "mag": "extended", "stock": "light"}],
	["ar15", {"grip": "grip_ergo", "muzzle": "muzzle_brake", "mag": "drum_60", "stock": "stock_precision"}],
	["ar15", {"grip": "grip_handstop", "muzzle": "compensator", "mag": "quick", "stock": "stock_sniper"}],
]
const DRUMS := [
	["ar15", {"mag": "drum_60"}],
	["akm", {"mag": "drum_60"}],
	["smg", {"mag": "drum_60"}],
]


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var shot := "base" if args.is_empty() else String(args[0])
	var prefix := "wpn_" + shot
	if args.size() > 1:
		prefix = String(args[1])

	var cam := Camera3D.new()
	cam.fov = 40.0
	add_child(cam)
	cam.current = true

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.5
	sun.rotation_degrees = Vector3(-42, -60, 0)
	sun.shadow_enabled = true
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.8
	fill.rotation_degrees = Vector3(-15, 120, 0)
	add_child(fill)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.30, 0.31, 0.33)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.75, 0.78, 0.82)
	env.ambient_light_energy = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var floor_mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8, 8)
	floor_mesh.mesh = plane
	var fm := StandardMaterial3D.new()
	fm.albedo_color = Color(0.24, 0.25, 0.26)
	fm.roughness = 0.9
	floor_mesh.material_override = fm
	floor_mesh.position = Vector3(0, -0.55, 0)
	add_child(floor_mesh)

	if shot == "fp":
		await _shot_fp(cam, prefix)
		get_tree().quit(0)
		return
	if shot == "drum":
		await _shot_drum(cam, prefix)
		get_tree().quit(0)
		return
	if shot == "ak":
		await _shot_ak(cam, prefix)
		get_tree().quit(0)
		return

	var list: Array = BASE
	if shot == "att":
		list = ATT
	elif shot == "drums":
		list = DRUMS
	var y := 0.0
	var models: Array = []
	for entry: Array in list:
		var def: WeaponDef = WeaponDefs.by_id(String(entry[0]))
		if def == null:
			continue
		var model := WeaponModel.build(def, false, entry[1])
		model.position = Vector3(0.0, y, 0.0)
		add_child(model)
		models.append(model)
		print("WPN: %s glb=%s tris=%d" % [def.id, WeaponGlb.available(def.id), _count(model)])
		for c in model.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			if mi.mesh != null:
				var bb := mi.mesh.get_aabb()
				print("WPN:   %s aabb=%s size=%s" % [mi.name, bb.position, bb.size])
		y += 0.34 if def.model_style != "pistol" else 0.22

	# 侧面
	var top := (models[0] as Node3D).position.y
	var bottom := (models[models.size() - 1] as Node3D).position.y
	var mid := (top + bottom) * 0.5
	var dist := 1.30 + absf(top - bottom) * 1.05
	cam.position = Vector3(dist, mid, -0.10)
	cam.look_at(Vector3(0.0, mid, -0.10))
	await _snap(prefix + "_side.png")
	# 斜侧：枪口朝镜头方向转 35°
	for m in models:
		(m as Node3D).rotation_degrees = Vector3(0, 35, 0)
	cam.position = Vector3(dist * 0.8, mid + 0.35, -0.80)
	cam.look_at(Vector3(0.0, mid, -0.10))
	await _snap(prefix + "_quarter.png")
	get_tree().quit(0)


func _shot_fp(cam: Camera3D, prefix: String) -> void:
	cam.fov = 72.0
	cam.position = Vector3.ZERO
	var def: WeaponDef = WeaponDefs.by_id("ar15")
	var model := WeaponModel.build(def, false,
		{"grip": "vertical", "muzzle": "suppressor", "mag": "extended", "stock": "standard"})
	model.position = def.hip_pos
	add_child(model)
	print("WPN: fp %s tris=%d" % [def.id, _count(model)])
	await _snap(prefix + ".png")


## 弹鼓朝向对照：同一个 D-60 弹鼓转三种方向（绕枪身中心转，不改别的）。
## 自上而下：轴朝左右（现状）/ 轴朝前后 / 轴朝上下。
func _shot_drum(cam: Camera3D, prefix: String) -> void:
	var def: WeaponDef = WeaponDefs.by_id("ar15")
	var c := Vector3(0.0, -0.151, 0.036)
	var i := 0
	for basis: Basis in [Basis.IDENTITY, Basis(Vector3.UP, PI * 0.5), Basis(Vector3.BACK, PI * 0.5)]:
		var model := WeaponModel.build(def, false, {"mag": "drum_60"})
		model.position = Vector3(0.0, 0.34 * i, 0.0)
		add_child(model)
		var mag := model.get_node_or_null("Mag") as Node3D
		if mag != null:
			mag.transform = Transform3D(basis, c - basis * c)
		i += 1
	cam.fov = 32.0
	cam.position = Vector3(1.35, 0.34, 0.0)
	cam.look_at(Vector3(0.0, 0.34, 0.0))
	await _snap(prefix + "_side.png")
	cam.position = Vector3(0.55, 0.62, 0.95)
	cam.look_at(Vector3(0.0, 0.30, 0.0))
	await _snap(prefix + "_rear.png")


## AKM 近景：找"枪身中空"到底出在哪一段。
func _shot_ak(cam: Camera3D, prefix: String) -> void:
	var def: WeaponDef = WeaponDefs.by_id("akm")
	var model := WeaponModel.build(def, false, {})
	add_child(model)
	cam.fov = 30.0
	cam.position = Vector3(0.62, 0.10, -0.16)
	cam.look_at(Vector3(0.0, 0.0, -0.16))
	await _snap(prefix + "_side.png")
	cam.position = Vector3(0.42, 0.16, 0.22)
	cam.look_at(Vector3(0.0, 0.0, -0.10))
	await _snap(prefix + "_rear.png")
	cam.position = Vector3(0.36, 0.02, -0.62)
	cam.look_at(Vector3(0.0, 0.01, -0.20))
	await _snap(prefix + "_front.png")


func _snap(file: String) -> void:
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/" + file)
	print("WPN: saved res://dev/" + file)


func _count(n: Node) -> int:
	var total := 0
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh != null and mi.visible:
			total += mi.mesh.get_faces().size() / 3
	return total
