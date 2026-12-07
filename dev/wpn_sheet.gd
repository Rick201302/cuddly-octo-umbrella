extends Node

## 全部枪械总览：把有 GLB 的枪按 2 列 × 3 行摆成一张图，用来一次性验收建模结果。
## 用法：godot --path <项目> res://dev/wpn_sheet.tscn [-- id1,id2,...]
##   不带参数 = 所有有 GLB 的枪，每页 6 把，输出 dev/wpn_sheet_<页>.png
##   带参数 = 只摆指定的几把（逗号分隔），输出 dev/wpn_sheet_0.png
## 摆的是原厂配件（WeaponModel.build 缺省），瞄具仍由 Godot 侧按 Optics 建。

const COLS := 2
const ROWS := 3
const CELL_X := 1.55
const CELL_Y := 0.46


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	var ids: Array[String] = []
	if args.size() > 0 and String(args[0]) != "":
		for raw: String in String(args[0]).split(","):
			ids.append(raw.strip_edges())
	else:
		for def: WeaponDef in WeaponDefs.by_slot("large", true):
			if WeaponGlb.available(def.id):
				ids.append(def.id)
		for def: WeaponDef in WeaponDefs.by_slot("sidearm", true):
			if WeaponGlb.available(def.id):
				ids.append(def.id)

	var cam := Camera3D.new()
	cam.fov = 32.0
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

	var page := 0
	var i := 0
	while i < ids.size():
		var models: Array = []
		for slot in COLS * ROWS:
			if i >= ids.size():
				break
			var def: WeaponDef = WeaponDefs.by_id(ids[i])
			if def == null:
				print("SHEET: 未知枪 id=%s" % ids[i])
				i += 1
				continue
			var model := WeaponModel.build(def, false, {})
			var col := slot % COLS
			var row := slot / COLS
			model.position = Vector3(0.0, -CELL_Y * row, CELL_X * col - 0.35)
			add_child(model)
			models.append(model)
			print("SHEET: %s glb=%s tris=%d" % [def.id, WeaponGlb.available(def.id), _count(model)])
			i += 1
		var mid_y := -CELL_Y * (ROWS - 1) * 0.5
		var mid_z := CELL_X * (COLS - 1) * 0.5 - 0.35
		var dist := 2.45
		cam.position = Vector3(dist, mid_y, mid_z)
		cam.look_at(Vector3(0.0, mid_y, mid_z))
		await _snap("wpn_sheet_%d.png" % page)
		for m in models:
			(m as Node3D).queue_free()
		await get_tree().process_frame
		page += 1
	get_tree().quit(0)


func _snap(file: String) -> void:
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/" + file)
	print("SHEET: saved res://dev/" + file)


func _count(n: Node) -> int:
	var total := 0
	for c in n.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh != null and mi.visible:
			total += mi.mesh.get_faces().size() / 3
	return total
