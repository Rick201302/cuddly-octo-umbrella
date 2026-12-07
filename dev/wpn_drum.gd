extends Node

## 弹鼓朝向对照：同一把 M4A1 + 同样尺寸的鼓身，四种摆法并排，标 A/B/C/D。
## 用法：godot --path <项目> res://dev/wpn_drum.tscn
## 鼓身由 tools/blender/gen_weapons.py --drum-debug 导出到 dev/drum_dbg.glb。
## 字母含义见 tools/blender/gen_weapons.py 的 export_drum_debug()。

const CANDS := ["a", "b", "c", "d"]
const GAP := 0.32


func _ready() -> void:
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

	var scene := load("res://dev/drum_dbg.glb") as PackedScene
	if scene == null:
		print("DRUM: 缺少 res://dev/drum_dbg.glb，先跑 blender --drum-debug")
		get_tree().quit(1)
		return

	var i := 0
	for key: String in CANDS:
		var inst := scene.instantiate() as Node3D
		add_child(inst)
		inst.position = Vector3(0.0, GAP * (CANDS.size() - 1 - i), 0.0)
		for node in inst.find_children("*", "Node3D", true, false):
			var nm := String(node.name).to_lower()
			var keep := nm == "base" or nm == "stock_standard" or nm == "muzzle_none"
			keep = keep or nm == "magdbg_" + key
			if not keep:
				node.get_parent().remove_child(node)
				node.free()
		for mi in inst.find_children("*", "MeshInstance3D", true, false):
			WeaponGlb._apply_materials(mi as MeshInstance3D)
		var lab := Label3D.new()
		lab.text = key.to_upper()
		lab.font_size = 220
		lab.outline_size = 24
		lab.pixel_size = 0.0005
		lab.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		lab.no_depth_test = true
		lab.modulate = Color(1.0, 0.86, 0.35)
		lab.position = Vector3(0.0, 0.02, 0.50)
		inst.add_child(lab)
		i += 1

	var mid := GAP * (CANDS.size() - 1) * 0.5 - 0.06
	cam.position = Vector3(2.35, mid, -0.05)
	cam.look_at(Vector3(0.0, mid, -0.05))
	await _snap("wpn_drumcmp_side.png")
	cam.position = Vector3(1.55, mid + 0.95, 1.95)
	cam.look_at(Vector3(0.0, mid - 0.02, -0.05))
	await _snap("wpn_drumcmp_rear.png")
	get_tree().quit(0)


func _snap(file: String) -> void:
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/" + file)
	print("DRUM: saved res://dev/" + file)
