extends Node3D

## 直升机撤离转弯：验证它真的在"飞一条弧线"，而不是原地掰机头再平移。
##
## 三条断言：
##   1) 前 3 秒位移 ≥ 20 米（旧实现前 1.2 秒是原地转身，位移≈0）；
##   2) 转弯过程中压了 ≥ 20° 的坡度，转完又改平；
##   3) 按协调转弯的角速度转，最后飞出场地并自毁（不会留在场地中央消失）。
##
## 用法: godot --headless --path . res://dev/heli_flight_check.tscn

const FlightScript := preload("res://scripts/combat/heli_flight.gd")

var failures := 0


func _ready() -> void:
	var heli := Node3D.new()
	heli.name = "ProbeHeli"
	add_child(heli)
	# 复刻真实离场瞬间：机体在盘旋圆 (15, 26, 0)，机头朝圆心（-X）。
	heli.global_position = Vector3(15.0, 26.0, 0.0)
	heli.rotation = Vector3(deg_to_rad(-8.0), PI * 0.5, 0.0)
	var start_yaw := heli.rotation.y
	var start_pos := heli.global_position
	# 盘旋切线速度 11.8 m/s、半径 15 米、撤离方向 +X、盘旋方向 +1。
	FlightScript.depart(get_tree(), heli, Vector3.ZERO, Vector3.RIGHT, 1.0,
		11.78, 15.0, 60.0)

	var traveled := 0.0
	var max_bank := 0.0
	var final_bank := 0.0
	var final_pitch := 0.0
	var turned := 0.0
	var last := start_pos
	for _i in 60:
		await get_tree().create_timer(0.05).timeout
		if not is_instance_valid(heli):
			break
		traveled += heli.global_position.distance_to(last)
		last = heli.global_position
		max_bank = maxf(max_bank, absf(heli.rotation.z))
		turned = absf(wrapf(heli.rotation.y - start_yaw, -PI, PI))
		final_bank = absf(heli.rotation.z)
		final_pitch = heli.rotation.x
	if traveled >= 20.0:
		print("HELI_FLIGHT: 前 3 秒飞了 %.1f 米（不是原地转身）OK" % traveled)
	else:
		_fail("前 3 秒只飞了 %.1f 米，像在原地掰机头" % traveled)
	if rad_to_deg(max_bank) >= 20.0:
		print("HELI_FLIGHT: 转弯压坡度 %.0f° OK" % rad_to_deg(max_bank))
	else:
		_fail("转弯坡度只有 %.0f°" % rad_to_deg(max_bank))
	if turned >= 0.5:
		print("HELI_FLIGHT: 机头已经转开 %.0f° OK" % rad_to_deg(turned))
	else:
		_fail("3 秒内机头只转了 %.0f°" % rad_to_deg(turned))

	# 等它飞够距离自毁：最多再等 15 秒，同时记录"改平阶段"的姿态。
	var deadline := Time.get_ticks_msec() + 15000
	while is_instance_valid(heli) and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.1).timeout
		if is_instance_valid(heli):
			final_bank = absf(heli.rotation.z)
			final_pitch = heli.rotation.x
	if not is_instance_valid(heli):
		print("HELI_FLIGHT: 飞离场地后自毁 OK")
	else:
		_fail("15 秒内没有飞出场地（停在 %s）" % str(heli.global_position))
	# 转完必须改平并抬头爬升：改平后坡度 < 10°，俯仰 > +3°。
	if rad_to_deg(final_bank) < 10.0 and rad_to_deg(final_pitch) > 3.0:
		print("HELI_FLIGHT: 转完改平并抬头爬升 OK（坡度 %.0f° / 抬头 %.0f°）" % [
			rad_to_deg(final_bank), rad_to_deg(final_pitch)])
	else:
		_fail("离场姿态不对（坡度 %.0f° / 抬头 %.0f°）" % [
			rad_to_deg(final_bank), rad_to_deg(final_pitch)])
	print("HELI_FLIGHT: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)


func _fail(message: String) -> void:
	push_error("HELI_FLIGHT: " + message)
	failures += 1
