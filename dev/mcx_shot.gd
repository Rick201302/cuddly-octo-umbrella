extends Node3D

## MCX 三装配对比图：默认件 / 战术件 / 重装件。
## 运行：gml_engine.exe --path . res://dev/mcx_shot.tscn（窗口模式，headless 不出图）。

const WeaponModelScript := preload("res://scripts/weapons/weapon_model.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")

const W := 1600
const H := 900

const ROWS := [
	{"label": "default", "att": {}},
	{"label": "tactical", "att": {"muzzle": "flash_hider", "mag": "extended", "grip": "vertical", "stock": "stock_light"}},
	{"label": "heavy", "att": {"muzzle": "suppressor", "mag": "drum_60", "grip": "angled", "stock": "stock_sniper"}},
]


func _ready() -> void:
	get_window().mode = Window.MODE_WINDOWED
	get_window().size = Vector2i(W, H)
	_build_stage()
	var def: WeaponDef = WeaponDefsScript.by_id("mcx")
	if def == null:
		print("MCXSHOT: no def")
		get_tree().quit(1)
		return
	var y := 1.30
	for row: Dictionary in ROWS:
		var gun: Node3D = WeaponModelScript.build_world(def, row["att"])
		if gun == null:
			print("MCXSHOT: build failed for %s" % row["label"])
			get_tree().quit(1)
			return
		# 枪口朝 -Z；绕 Y 转 90° 后枪口朝向画面左侧，再从侧上方看。
		gun.rotation = Vector3(0.0, deg_to_rad(90.0), 0.0)
		gun.position = Vector3(0.0, y, 0.0)
		add_child(gun)
		print("MCXSHOT: %s tris=%d" % [row["label"], _tris(gun)])
		y -= 0.46
	for i in 24:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png("res://dev/shots/mcx_variants.png")
	print("MCXSHOT: save err=%d size=%s" % [err, str(img.get_size())])
	get_tree().quit(0 if err == OK else 1)


func _tris(root: Node) -> int:
	var n := 0
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var idx: Variant = arrays[Mesh.ARRAY_INDEX]
			if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
				n += (idx as PackedInt32Array).size() / 3
			else:
				var verts: Variant = arrays[Mesh.ARRAY_VERTEX]
				if verts is PackedVector3Array:
					n += (verts as PackedVector3Array).size() / 3
	return n


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.030, 0.033, 0.040)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.42, 0.46, 0.54)
	env.ambient_light_energy = 0.75
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.15
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_hdr_threshold = 1.0
	env.ssao_enabled = true
	env.ssao_radius = 0.8
	env.ssao_intensity = 1.8
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(20.0, 12.0)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.070, 0.074, 0.082)
	gm.roughness = 0.6
	ground.material_override = gm
	add_child(ground)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-38.0, 148.0, 0.0)
	key.light_energy = 2.6
	key.light_color = Color(1.0, 0.94, 0.86)
	key.shadow_enabled = true
	add_child(key)

	var rim := OmniLight3D.new()
	rim.position = Vector3(1.5, 1.6, -1.6)
	rim.light_energy = 6.0
	rim.omni_range = 5.0
	rim.light_color = Color(0.48, 0.64, 1.0)
	add_child(rim)

	var fill := OmniLight3D.new()
	fill.position = Vector3(-1.6, 0.9, 1.4)
	fill.light_energy = 3.2
	fill.omni_range = 4.5
	fill.light_color = Color(1.0, 0.82, 0.62)
	add_child(fill)

	var cam := Camera3D.new()
	cam.fov = 36.0
	cam.position = Vector3(0.0, 0.95, 2.75)
	add_child(cam)
	cam.look_at(Vector3(0.0, 0.85, 0.0))
