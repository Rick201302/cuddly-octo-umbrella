extends Node3D

## 激光圆点探针：可见激光（laser_red）不再画线，只在准星命中点留一个圆点；
## 红外激光（laser_ir）保持线条。用一堵 20 米外的墙做落点。

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("LASER: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("LASER: %s 失败 %s" % [label, detail])


func _ready() -> void:
	GameState.skip_save_load = true
	_build_wall(Vector3(0, 0, -20))
	var cam := Camera3D.new()
	add_child(cam)
	cam.global_position = Vector3(0, 1.6, 0)
	cam.fov = 75.0

	await _run_case(cam, "laser_red")
	await _run_case(cam, "laser_ir")
	print("LASER: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _build_wall(pos: Vector3) -> void:
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(40, 40, 1)
	shape.shape = box
	wall.add_child(shape)
	add_child(wall)
	wall.global_position = pos


func _run_case(cam: Camera3D, laser_id: String) -> void:
	# 清掉上一种激光的拥有/装配状态，重新装一件。
	GameState.attachments_by_weapon.clear()
	if not GameState.equipped_attachments.has(laser_id):
		GameState.equipped_attachments.append(laser_id)
	var ok := GameState.equip_attachment("ar15", "light", laser_id)
	_check("%s 装配" % laser_id, ok)

	var wc := WeaponController.new()
	add_child(wc)
	wc.setup_with(null, cam, ["ar15"])
	# 通过正常入口开激光：_apply_light_mode() 会从每把枪的档位表读回，直接写 _light_mode 会被覆盖。
	wc.toggle_light()
	await get_tree().process_frame
	await get_tree().physics_frame
	wc._update_light_nodes()

	var beam_on: bool = wc._laser_beam.visible
	var dot_on: bool = wc._laser_dot.visible
	var dot_z: float = wc._laser_dot.global_position.z
	if laser_id == "laser_red":
		_check("可见激光无线条", not beam_on)
		_check("可见激光有圆点", dot_on, "z=%.2f" % dot_z)
		_check("圆点落在墙上", absf(dot_z + 20.0) < 0.6, "z=%.2f" % dot_z)
		var dia: float = wc._laser_dot.scale.x * 2.0
		_check("圆点直径合理", dia > 0.02 and dia < 0.3, "%.3f 米" % dia)
	else:
		# 红外激光裸眼看不见：只在戴夜视仪时才有线。这里把夜视打开再验一次。
		GameState.equipped_device = "nvg_standard"
		GameState.optic_device = "nvg_standard"
		wc._update_light_nodes()
		_check("红外开夜视保留线条", wc._laser_beam.visible)
		_check("红外无圆点", not dot_on)
	wc.queue_free()
	await get_tree().process_frame
