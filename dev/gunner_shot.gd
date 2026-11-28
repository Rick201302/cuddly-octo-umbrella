extends Node3D

## 舱门机枪手近景：只拍"人 + 机枪"这一块，确认从地面看得清是个人在打枪。
##
## 三张图：
##   gunner_door   — 舱门正侧 4.2 米（略低于门沿，避开旋翼盘遮挡）
##   gunner_low    — 斜下方 6 米（玩家在地面抬头看的角度）
##   gunner_orbit  — 20 米外看侧飞姿态（机头沿切线、舱门朝圆心）
##
## 用法: godot --path . res://dev/gunner_shot.tscn

const FlightScript := preload("res://scripts/combat/heli_flight.gd")


func _ready() -> void:
	GameState.skip_save_load = true
	_build_env()
	var heli: Node3D = Support._build_helicopter(-1.0)
	add_child(heli)
	heli.position = Vector3(0.0, 0.0, 0.0)
	heli.rotation = Vector3.ZERO
	# 两侧炮塔都摆到"枪口朝外下方"，截图里能同时看到门内的人和悬在外面的枪身。
	for suffix in ["L", "R"]:
		var gun := heli.get_node_or_null("HeliDoorGun" + suffix) as Node3D
		if gun == null:
			continue
		var out_x := -6.0 if suffix == "L" else 6.0
		gun.look_at(heli.to_global(Vector3(out_x, -4.0, 1.5)), Vector3.UP)
	await get_tree().process_frame

	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	cam.fov = 45.0
	var shots := [
		# 舱门正侧：视线与门框齐平，能看到门里长凳、门外的人与枪。
		["gunner_door", Vector3(-5.6, 0.55, -1.05), Vector3(-0.9, 0.12, -1.05)],
		# 地面视角：从斜下往上看，玩家的真实观感。
		["gunner_low", Vector3(-6.0, -2.4, -3.6), Vector3(0.0, 0.05, -1.0)],
		# 后侧：看舱内长凳、弹箱与后隔板。
		["gunner_rear", Vector3(-3.4, 1.3, 4.0), Vector3(0.0, 0.05, 0.3)],
		# 侧挂架急射小机枪近景。
		["minigun", Vector3(-4.4, -0.3, 2.6), Vector3(-1.4, -0.62, 0.55)],
		# 整机侧面：舱门、侧挂架、滑橇的相对位置。
		["heli_side", Vector3(-10.0, 3.4, -3.2), Vector3(0.0, 0.1, 0.1)],
	]
	for shot in shots:
		cam.position = shot[1]
		cam.look_at(shot[2], Vector3.UP)
		await get_tree().process_frame
		await _capture("res://dev/%s.png" % String(shot[0]))

	# 侧飞姿态：机体在 +X 侧绕着原点转，舱门朝圆心。
	heli.position = Vector3(15.0, 0.0, 0.0)
	var bank := FlightScript.bank_deg((TAU / 8.0) * 15.0, 15.0)
	heli.rotation = Vector3(deg_to_rad(-8.0), 0.0, deg_to_rad(bank))
	cam.fov = 40.0
	cam.position = Vector3(0.0, -6.0, 0.0)
	cam.look_at(Vector3(15.0, 0.0, 0.0), Vector3.UP)
	await get_tree().process_frame
	await _capture("res://dev/gunner_orbit.png")

	print("GUNNER_SHOT: 完成")
	get_tree().quit()


func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.55, 0.62, 0.70)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.66, 0.72)
	env.ambient_light_energy = 1.0
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.5
	sun.rotation = Vector3(deg_to_rad(-40.0), deg_to_rad(140.0), 0.0)
	add_child(sun)
	# 补一盏从 -X 打过来的光：截图都从左侧拍，只有主光时舱门里会糊成黑块。
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.9
	fill.rotation = Vector3(deg_to_rad(-25.0), deg_to_rad(-60.0), 0.0)
	add_child(fill)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("GUNNER_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("GUNNER_SHOT: %s" % path)
