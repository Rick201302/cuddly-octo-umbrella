extends Node3D

## 真实气动演示场：用 addons/aircraft 插件（wmigor/godot-aircraft-plugin, MIT）的
## VehicleBody3D + MotorRotor + VehicleRotor3D 做一架真正靠桨叶气动升空的直升机。
## 与 dev/smooth_demo 的区别：那个是运动学假飞机（无重量、无惯性），这个是物理体，
## 升力来自桨叶翼型（NACA0012）在真实转速下产生的气动力，因此有滞后、有惯性、
## 有地效、有扭矩反作用——这就是「3D 真实气动」。

const BodyScript := preload("res://addons/aircraft/scripts/aircraft_body_3d.gd")
const MotorScript := preload("res://addons/aircraft/scripts/motor_rotor.gd")
const RotorScript := preload("res://addons/aircraft/scripts/vehicle_rotor_3d.gd")
const FuselageScript := preload("res://addons/aircraft/scripts/vehicle_fuselage_3d.gd")
const BLADE_AIRFOIL := preload("res://addons/aircraft/airfoils/naca0012.tres")

## 机体总重（与 MI-8 同量级，插件作者验证过的参数区间）
const MASS := 9000.0
const ROTOR_RADIUS := 11.0
const ROTOR_RPM := 210.0
## 3400 马力时满总距只有 149 rpm、升力 89.6 kN，撑不住 9 吨（88 kN 就已打平，留不出余量）；
## 4200 马力能把转速带到接近额定，升力翻倍，总距 0.55 左右即可悬停。
const ENGINE_HP := 4200.0
const COLLECTIVE_RATE := 0.35
const CAM_OFFSET := Vector3(0.0, 9.0, 26.0)

var _body: VehicleBody3D
var _motor: Motor
var _rotor: VehicleRotor3D
var _rotor_visual: Node3D
var _camera: Camera3D
var _hint: Label
var _collective := 0.0
var _engine_on := true

var _cam_pos := Vector3.ZERO
var _cam_look := Vector3.ZERO


func _ready() -> void:
	_build_light()
	_build_ground()
	_build_helicopter()
	_build_camera()
	_build_hint()
	_cam_pos = _body.global_position + CAM_OFFSET
	_cam_look = _body.global_position


func get_body() -> VehicleBody3D:
	return _body


func get_rotor() -> VehicleRotor3D:
	return _rotor


func set_collective(value: float) -> void:
	_collective = clampf(value, 0.0, 1.0)
	if _body != null:
		_body.input_throttle = _collective


func _process(delta: float) -> void:
	_handle_input(delta)
	_spin_visual(delta)
	_follow_camera(delta)


func _handle_input(delta: float) -> void:
	if _body == null:
		return
	var cyclic := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	# 循环变距：前后推杆让桨盘前倾，左右压杆让桨盘侧倾。
	_body.input_elevator = cyclic.y
	_body.input_ailerons = -cyclic.x
	# 尾桨：Q/E（lean_left / lean_right）抵消反扭矩并转向。
	var rudder := Input.get_axis("lean_left", "lean_right")
	_body.input_rudder = clampf(rudder, -1.0, 1.0)
	# 总距：空格提桨距，Ctrl 放桨距。
	if Input.is_action_pressed("jump"):
		_collective = minf(_collective + COLLECTIVE_RATE * delta, 1.0)
	if Input.is_action_pressed("crouch"):
		_collective = maxf(_collective - COLLECTIVE_RATE * delta, 0.0)
	_body.input_throttle = _collective
	if Input.is_action_just_pressed("interact"):
		_engine_on = not _engine_on
		_body.input_engine_running = _engine_on


func _spin_visual(delta: float) -> void:
	if _rotor == null or _rotor_visual == null:
		return
	_rotor_visual.rotate_y(_rotor.angular_velocity * delta)


func _follow_camera(delta: float) -> void:
	if _body == null or _camera == null:
		return
	var want_pos := _body.global_position + CAM_OFFSET
	var want_look := _body.global_position + Vector3(0.0, 2.0, 0.0)
	_cam_pos = _cam_pos.lerp(want_pos, 1.0 - exp(-delta * 4.0))
	_cam_look = _cam_look.lerp(want_look, 1.0 - exp(-delta * 6.0))
	_camera.global_position = _cam_pos
	_camera.look_at(_cam_look, Vector3.UP)
	if _hint != null:
		_hint.text = "总距 %d%%   转速 %d rpm   高度 %d m   引擎 %s\n空格/Ctrl 增减总距 · WASD 周期变距 · Q/E 尾桨 · F 开关引擎" % [
			int(round(_collective * 100.0)), int(round(_rotor.rpm if _rotor != null else 0.0)),
			int(round(_body.global_position.y)), "开" if _engine_on else "关"]


func _build_light() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	sky.sky_material = ProceduralSkyMaterial.new()
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.6
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	add_child(world_env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -38.0, 0.0)
	sun.light_energy = 1.1
	sun.shadow_enabled = true
	add_child(sun)


func _build_ground() -> void:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(1200.0, 1200.0)
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.30, 0.33, 0.30)
	material.roughness = 0.95
	mesh.material = material
	var ground := MeshInstance3D.new()
	ground.mesh = mesh
	ground.name = "GroundVisual"
	add_child(ground)
	var body := StaticBody3D.new()
	body.name = "Ground"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1200.0, 1.0, 1200.0)
	shape.shape = box
	shape.position = Vector3(0.0, -0.5, 0.0)
	body.add_child(shape)
	add_child(body)
	# 几个参照物，方便肉眼判断位移与高度。
	for i in 8:
		var angle := TAU * float(i) / 8.0
		var pylon := MeshInstance3D.new()
		var box_mesh := BoxMesh.new()
		box_mesh.size = Vector3(2.0, 24.0, 2.0)
		var pylon_mat := StandardMaterial3D.new()
		pylon_mat.albedo_color = Color(0.55, 0.55, 0.58)
		box_mesh.material = pylon_mat
		pylon.mesh = box_mesh
		pylon.position = Vector3(cos(angle) * 70.0, 12.0, sin(angle) * 70.0)
		add_child(pylon)


func _build_helicopter() -> void:
	var body := BodyScript.new()
	body.name = "AeroHeli"
	body.mass = MASS
	body.debug = false
	body.center_of_mass_mode = RigidBody3D.CENTER_OF_MASS_MODE_CUSTOM
	body.center_of_mass = Vector3(0.0, -0.6, 0.0)
	body.linear_damp = 0.0
	body.angular_damp = 0.0
	body.position = Vector3(0.0, 3.0, 0.0)
	_body = body

	var hull_shape := CollisionShape3D.new()
	var hull_box := BoxShape3D.new()
	hull_box.size = Vector3(2.4, 2.6, 8.0)
	hull_shape.shape = hull_box
	body.add_child(hull_shape)

	var fuselage := FuselageScript.new()
	fuselage.length = 8.0
	fuselage.front_width = 1.2
	fuselage.rear_width = 0.8
	fuselage.midpoint_width = 2.4
	fuselage.midpoint = 0.3
	body.add_child(fuselage)

	var motor := MotorScript.new()
	motor.name = "MainMotor"
	motor.inertia = 25000.0
	motor.max_rpm = ROTOR_RPM
	motor.max_engine_power = ENGINE_HP
	motor.enabled = true
	motor.position = Vector3(0.0, 1.4, 0.0)
	body.add_child(motor)
	_motor = motor

	var rotor := RotorScript.new()
	rotor.name = "MainRotor"
	rotor.blade_airfoil = BLADE_AIRFOIL
	rotor.radius = ROTOR_RADIUS
	rotor.blade_count = 4
	rotor.blade_chord = 0.55
	rotor.tail_arm = 9.0
	rotor.tail_radius = 2.0
	motor.add_child(rotor)
	_rotor = rotor

	_build_hull_visual(body)
	_build_rotor_visual(motor)
	# 整棵子树建好再入树：Motor._ready 与 AircraftBody3D._ready 都靠 _ready 时扫描子节点，
	# 先 add_child 再挂旋翼会让它们扫不到（转速恒 0、总距也传不出去）。
	add_child(body)


## 只做外观：机体、尾梁、垂尾、起落架。气动全部由 addons/aircraft 计算。
func _build_hull_visual(body: Node3D) -> void:
	var hull_mat := StandardMaterial3D.new()
	hull_mat.albedo_color = Color(0.42, 0.46, 0.40)
	hull_mat.roughness = 0.6
	var dark_mat := StandardMaterial3D.new()
	dark_mat.albedo_color = Color(0.16, 0.17, 0.16)
	dark_mat.roughness = 0.6

	var hull := MeshInstance3D.new()
	var hull_mesh := BoxMesh.new()
	hull_mesh.size = Vector3(2.4, 2.4, 7.4)
	hull_mesh.material = hull_mat
	hull.mesh = hull_mesh
	hull.position = Vector3(0.0, 0.0, 0.4)
	body.add_child(hull)

	var nose := MeshInstance3D.new()
	var nose_mesh := BoxMesh.new()
	nose_mesh.size = Vector3(2.0, 1.8, 1.8)
	nose_mesh.material = hull_mat
	nose.mesh = nose_mesh
	nose.position = Vector3(0.0, -0.3, -4.0)
	body.add_child(nose)

	var boom := MeshInstance3D.new()
	var boom_mesh := BoxMesh.new()
	boom_mesh.size = Vector3(0.8, 0.8, 5.4)
	boom_mesh.material = hull_mat
	boom.mesh = boom_mesh
	boom.position = Vector3(0.0, 0.4, 6.6)
	body.add_child(boom)

	var fin := MeshInstance3D.new()
	var fin_mesh := BoxMesh.new()
	fin_mesh.size = Vector3(0.24, 2.4, 1.3)
	fin_mesh.material = hull_mat
	fin.mesh = fin_mesh
	fin.position = Vector3(0.0, 1.4, 9.0)
	body.add_child(fin)

	var stab := MeshInstance3D.new()
	var stab_mesh := BoxMesh.new()
	stab_mesh.size = Vector3(3.2, 0.16, 0.9)
	stab_mesh.material = hull_mat
	stab.mesh = stab_mesh
	stab.position = Vector3(0.0, 0.5, 8.4)
	body.add_child(stab)

	for side in [-1.0, 1.0]:
		var skid := MeshInstance3D.new()
		var skid_mesh := BoxMesh.new()
		skid_mesh.size = Vector3(0.22, 0.22, 5.6)
		skid_mesh.material = dark_mat
		skid.mesh = skid_mesh
		skid.position = Vector3(1.5 * side, -1.6, 0.0)
		body.add_child(skid)
		for z in [-1.8, 1.8]:
			var leg := MeshInstance3D.new()
			var leg_mesh := BoxMesh.new()
			leg_mesh.size = Vector3(0.18, 0.9, 0.18)
			leg_mesh.material = dark_mat
			leg.mesh = leg_mesh
			leg.position = Vector3(1.5 * side, -1.15, z)
			body.add_child(leg)


## 桨叶外观：插件内部会建 4 片 VehicleWing3D 参与气动计算，但它们没有网格；
## 这里单独建一组网格挂在桅杆上，按插件算出的真实转速旋转。
func _build_rotor_visual(motor: Node3D) -> void:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.12, 0.13, 0.12)
	var tip_mat := StandardMaterial3D.new()
	tip_mat.albedo_color = Color(0.72, 0.56, 0.10)

	var mast := MeshInstance3D.new()
	var mast_mesh := CylinderMesh.new()
	mast_mesh.top_radius = 0.16
	mast_mesh.bottom_radius = 0.22
	mast_mesh.height = 1.2
	mast_mesh.material = StandardMaterial3D.new()
	mast_mesh.material.albedo_color = Color(0.20, 0.20, 0.22)
	mast.mesh = mast_mesh
	mast.position = Vector3(0.0, 1.0, 0.0)
	motor.add_child(mast)

	var pivot := Node3D.new()
	pivot.name = "RotorVisual"
	pivot.position = Vector3(0.0, 1.7, 0.0)
	motor.add_child(pivot)
	for i in 4:
		var arm := Node3D.new()
		arm.rotation_degrees = Vector3(0.0, 90.0 * float(i), 0.0)
		pivot.add_child(arm)
		var blade := MeshInstance3D.new()
		var blade_mesh := BoxMesh.new()
		blade_mesh.size = Vector3(0.36, 0.08, ROTOR_RADIUS)
		blade_mesh.material = mat
		blade.mesh = blade_mesh
		blade.position = Vector3(0.0, 0.0, -ROTOR_RADIUS * 0.5)
		arm.add_child(blade)
		var tip := MeshInstance3D.new()
		var tip_mesh := BoxMesh.new()
		tip_mesh.size = Vector3(0.38, 0.09, 0.6)
		tip_mesh.material = tip_mat
		tip.mesh = tip_mesh
		tip.position = Vector3(0.0, 0.0, -ROTOR_RADIUS + 0.3)
		arm.add_child(tip)
	# 尾桨外观（插件里的尾桨只算扭矩，不画网格）
	var tail_pivot := Node3D.new()
	tail_pivot.name = "TailRotorVisual"
	tail_pivot.position = Vector3(0.3, 1.2, 9.0)
	motor.add_child(tail_pivot)
	for i in 3:
		var tarm := Node3D.new()
		tarm.rotation_degrees = Vector3(0.0, 0.0, 120.0 * float(i))
		tail_pivot.add_child(tarm)
		var tblade := MeshInstance3D.new()
		var tblade_mesh := BoxMesh.new()
		tblade_mesh.size = Vector3(0.06, 0.34, 1.9)
		tblade_mesh.material = mat
		tblade.mesh = tblade_mesh
		tarm.add_child(tblade)
	_rotor_visual = pivot


func _build_camera() -> void:
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.far = 2000.0
	add_child(cam)
	_camera = cam


func _build_hint() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var label := Label.new()
	label.position = Vector2(24.0, 20.0)
	label.add_theme_font_size_override("font_size", 18)
	label.text = ""
	layer.add_child(label)
	_hint = label
