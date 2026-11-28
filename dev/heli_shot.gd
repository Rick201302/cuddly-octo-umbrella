extends Node

## 直升机姿态与侧舱炮手检查：按真实盘旋摆位（半径 15 m、高 26 m），
## 机头沿航线、机身向圆心压坡度、炮手舱门朝圆心。从地面和近距离各拍几张。
## 用法: godot --path . res://dev/heli_shot.tscn

const ORBIT := 15.0
const ALT := 26.0
const HeliFlightScript := preload("res://scripts/combat/heli_flight.gd")


func _ready() -> void:
	GameState.skip_save_load = true
	_build_env()

	# 复刻 _run_heli_strike 的挂法：heli 挂在以落点为圆心的 pivot 上。
	# 盘旋走侧飞（pylon turn）：机头沿切线、机身向圆心压坡度，舱门朝圆心。
	var pivot := Node3D.new()
	pivot.name = "ProbeOrbit"
	add_child(pivot)
	# 机体在 +X 侧、绕行方向 +1 → 舱门开在 -X 侧（gun_side = -orbit_dir）。
	var heli: Node3D = Support._build_helicopter(-1.0)
	pivot.add_child(heli)
	heli.position = Vector3(ORBIT, ALT, 0.0)
	# 切线 = (out_dir.z, 0, -out_dir.x) * orbit_dir，u = +X、orbit_dir = +1 → (0,0,-1)：
	# 机头 -Z 就是切线方向，yaw = 0；坡度按协调转弯算（约 34°），机头下压 8°。
	var bank := HeliFlightScript.bank_deg((TAU / 8.0) * ORBIT, ORBIT)
	heli.rotation = Vector3(deg_to_rad(-8.0), 0.0, deg_to_rad(bank))

	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	cam.fov = 70.0

	# 地面视角：pivot 转到三个角度，机头应始终沿切线（侧飞），舱门朝向圆心。
	for i in 3:
		pivot.rotation.y = deg_to_rad(45.0 * float(i))
		var world_pos: Vector3 = pivot.to_global(heli.position)
		cam.position = Vector3(0.0, 1.7, 0.0)
		cam.look_at(world_pos + Vector3(0.0, -3.0, 0.0), Vector3.UP)
		await get_tree().process_frame
		await _capture("res://dev/heli_side_%d.png" % i)

	# 近景三视图：从圆心方向看机头、沿切线方向看侧面、斜上方看整体。
	pivot.rotation.y = 0.0
	var near: Vector3 = pivot.to_global(heli.position)
	cam.fov = 50.0
	var views := [
		["front", Vector3(8.5, 0.5, 0.0)],
		["gunner", Vector3(-8.5, 0.5, 0.0)],
		["side", Vector3(0.0, 0.5, 8.5)],
		["top", Vector3(6.0, 7.0, 6.0)],
	]
	for v in views:
		cam.position = near + (v[1] as Vector3)
		cam.look_at(near, Vector3.UP)
		await get_tree().process_frame
		await _capture("res://dev/heli_%s.png" % v[0])

	print("HELI_SHOT: 完成")
	get_tree().quit()


func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.42, 0.55, 0.68)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.6, 0.68)
	env.ambient_light_energy = 0.8
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.3
	sun.rotation = Vector3(deg_to_rad(-48.0), deg_to_rad(35.0), 0.0)
	add_child(sun)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("HELI_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("HELI_SHOT: %s" % path)
