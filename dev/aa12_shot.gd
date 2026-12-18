extends Node

## AA-12 外观验收：模型侧/正/斜 + 第一人称腰射与开镜机位各拍一张。
## 用法: godot --path . --resolution 1280x720 res://dev/aa12_shot.tscn


func _ready() -> void:
	var def: WeaponDef = WeaponDefs.by_id("aa12")
	if def == null:
		print("AA12SHOT: 没有 aa12 定义")
		get_tree().quit(1)
		return
	var cam := Camera3D.new()
	cam.fov = 45.0
	add_child(cam)
	cam.current = true

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.6
	sun.rotation_degrees = Vector3(-35, -55, 0)
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.7
	fill.rotation_degrees = Vector3(-20, 130, 0)
	add_child(fill)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.22, 0.22, 0.22)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.7, 0.7, 0.7)
	env.ambient_light_energy = 0.5
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var model: Node3D = WeaponModel.build(def)
	add_child(model)

	# 模型三视图：枪口朝 -z，相机放 +x 侧看右侧面，放 -z 侧正对枪口
	await _shot(cam, Vector3(1.05, 0.05, -0.10), Vector3(0, -0.03, -0.10), 45.0, "aa12_side")
	await _shot(cam, Vector3(0.0, -0.05, -1.15), Vector3(0, -0.05, 0.0), 45.0, "aa12_front")
	await _shot(cam, Vector3(0.75, 0.30, -0.85), Vector3(0, -0.03, -0.08), 45.0, "aa12_quarter")
	# 第一人称腰射机位：模型相对相机在 def.hip_pos，相机在模型坐标系里就是它的相反数
	await _shot(cam, -def.hip_pos, -def.hip_pos + Vector3(0, 0, -1), 70.0, "aa12_hip")
	# 开镜机位：相机落在光轴上（y = sight_height），正对 -z 看穿瞄具
	await _shot(cam, -def.ads_pos, -def.ads_pos + Vector3(0, 0, -1), def.ads_fov, "aa12_ads")
	get_tree().quit(0)


func _shot(cam: Camera3D, pos: Vector3, target: Vector3, fov: float, shot_name: String) -> void:
	cam.position = pos
	cam.fov = fov
	cam.look_at(target)
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png("res://dev/%s.png" % shot_name)
	print("AA12SHOT: res://dev/%s.png err=%d" % [shot_name, err])
