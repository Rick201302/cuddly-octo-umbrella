extends Node

## headless 自检：真实气动演示场能不能靠桨叶升力离地、转速是否跟得上。
## 断言：桨叶转速 > 0、总距拉满后机体确实上升、松总距后会掉高度（有重量）。

const SCENE := preload("res://dev/aero_demo.tscn")

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	# 看门狗：任何断言/调用异常都不能让 headless 进程挂住。
	var watchdog := Timer.new()
	watchdog.wait_time = 45.0
	watchdog.one_shot = true
	watchdog.timeout.connect(func() -> void:
		printerr("AERO: 看门狗超时，强制退出")
		get_tree().quit(2))
	add_child(watchdog)
	watchdog.start()
	var demo := SCENE.instantiate()
	add_child(demo)
	await get_tree().process_frame
	await get_tree().physics_frame
	var body: RigidBody3D = demo.get_body()
	var rotor = demo.get_rotor()
	_check(body != null, "机体存在")
	_check(rotor != null, "旋翼节点存在")
	if body == null or rotor == null:
		print("AERO: 失败=%d" % _fail)
		get_tree().quit(1)
		return

	var motor = body.find_child("MainMotor", true, false)
	print("AERO: 诊断 motor=%s thrusters=%s body_motors=%s body_rotors=%s pitch=%s enabled=%s" % [
		str(motor != null), str(motor.get("_thrusters").size()) if motor != null else "n/a",
		str(body.get("_motors").size()), str(body.get("_rotors").size()),
		str(rotor.pitch), str(motor.get("enabled")) if motor != null else "n/a"])
	print("AERO: 类名诊断 rotor_is_class=%s motor_is_class=%s rotor_global=%s motor_global=%s body_global=%s" % [
		str(rotor.is_class("VehicleThruster3D")), str(motor.is_class("Motor")),
		str(rotor.get_script().get_global_name()), str(motor.get_script().get_global_name()),
		str(body.get_script().get_global_name())])
	print("AERO: ClassDB motor=%s rotor=%s node3d=%s motor_base_global=%s" % [
		str(ClassDB.class_exists("Motor")), str(ClassDB.class_exists("VehicleRotor3D")),
		str(ClassDB.class_exists("Node3D")), str(motor.get_script().get_base_script().get_global_name())])
	print("AERO: 递归诊断 rotor_parent=%s motor_children=%d body_children=%d" % [
		rotor.get_parent().name, motor.get_child_count(), body.get_child_count()])
	var start_y := body.global_position.y
	# 总距拉满，等旋翼加速并产生升力。
	demo.set_collective(1.0)
	var peak := start_y
	var waited := 0.0
	while waited < 12.0:
		await get_tree().physics_frame
		waited += 1.0 / 60.0
		peak = maxf(peak, body.global_position.y)
	var blades: Array = rotor.get("_blades")
	var blade_forces := ""
	var lift_sum := 0.0
	for b in blades:
		var f: Vector3 = b.call("get_force")
		lift_sum += f.dot(Vector3.UP)
		blade_forces += ("%.0f " % f.length())
	print("AERO: 旋翼合力=%s 叶片=|%s| 叶片向上合力=%.0f 机体质量=%.0f" % [
		str(rotor.get("_force")), blade_forces, lift_sum, body.mass])
	print("AERO: 12 秒后 高度=%.1f 峰值=%.1f 转速=%.0f 总距=%.2f" % [
		body.global_position.y, peak, rotor.rpm, body.input_throttle])
	_check(absf(rotor.rpm) > 5.0, "旋翼转起来了（rpm>5）")
	_check(peak > start_y + 3.0, "总距拉满后离地上升 3 米以上")
	_check(body.input_throttle > 0.99, "总距输入传到旋转翼")

	# 收总距，机体应该开始掉高度（说明是真重量，不是运动学悬停）。
	demo.set_collective(0.0)
	var high := body.global_position.y
	var waited2 := 0.0
	while waited2 < 6.0:
		await get_tree().physics_frame
		waited2 += 1.0 / 60.0
	print("AERO: 收总距 6 秒后 高度=%.1f" % body.global_position.y)
	_check(body.global_position.y < high - 1.0, "收总距后掉高度")

	print("AERO: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("AERO: OK  " + what)
	else:
		_fail += 1
		printerr("AERO: 失败 " + what)