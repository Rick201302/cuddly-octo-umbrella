extends Node3D

## 联机激光探针：对方替身能不能看见激光。
## 可见激光（laser_red）任何人不戴夜视都看得见落点；红外激光（laser_ir）只有本地
## 戴夜视仪时才画光束。落点由开枪端算好再同步过来，这里不重建射线。

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("NETLASER: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("NETLASER: %s 失败 %s" % [label, detail])


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.optic_device = ""
	GameState.equipped_device = ""
	_build_wall(Vector3(0, 0, -20))
	var cam := Camera3D.new()
	add_child(cam)
	cam.global_position = Vector3(0, 1.6, 0)
	cam.fov = 75.0

	var remote := RemotePlayer.new()
	remote.name = "RemoteProbe"
	add_child(remote)
	remote.setup(2, "队员")
	remote.apply_state(Vector3.ZERO, 0.0, 100.0, false, "ar15", 0.0, 0.0, false, {})

	await _case_visible(cam, remote)
	await _case_ir(cam, remote)
	await _case_off(remote)

	print("NETLASER: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


## 替身的可见性在它自己的 _process 里刷新，而 await process_frame 会在子节点
## _process 之前恢复协程，所以每次改完状态要等两帧才看得到结果。
func _settle() -> void:
	await get_tree().process_frame
	await get_tree().process_frame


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


func _make_weapon(cam: Camera3D, laser_id: String) -> WeaponController:
	GameState.attachments_by_weapon.clear()
	if not GameState.equipped_attachments.has(laser_id):
		GameState.equipped_attachments.append(laser_id)
	GameState.equip_attachment("ar15", "light", laser_id)
	var wc := WeaponController.new()
	add_child(wc)
	wc.setup_with(null, cam, ["ar15"])
	wc.toggle_light()
	return wc


func _case_visible(cam: Camera3D, remote: RemotePlayer) -> void:
	var wc := _make_weapon(cam, "laser_red")
	await get_tree().process_frame
	await get_tree().physics_frame
	wc._update_light_nodes()
	var state := wc.laser_public_state()
	_check("可见激光随包发出", bool(state.get("on", false)) and not bool(state.get("ir", false)),
		str(state))
	var hit_z: float = float((state.get("end", Vector3.ZERO) as Vector3).z)
	_check("可见激光落点正确", absf(hit_z + 20.0) < 0.8, "z=%.2f" % hit_z)
	_check("可见激光带枪口起点", (state.get("origin", Vector3.ZERO) as Vector3).z < -0.2,
		"origin=%s" % str(state.get("origin", Vector3.ZERO)))

	remote.apply_state(Vector3.ZERO, 0.0, 100.0, false, "ar15", 0.0, 0.0, false, state)
	await _settle()
	_check("替身画可见激光落点", remote._laser_dot.visible and not remote._laser_beam.visible,
		"dot=%s beam=%s" % [remote._laser_dot.visible, remote._laser_beam.visible])
	_check("替身落点贴住墙面", absf(remote._laser_dot.global_position.z + 20.0) < 0.8,
		"z=%.2f" % remote._laser_dot.global_position.z)
	wc.queue_free()
	await get_tree().process_frame


func _case_ir(cam: Camera3D, remote: RemotePlayer) -> void:
	var wc := _make_weapon(cam, "laser_ir")
	await get_tree().process_frame
	await get_tree().physics_frame
	wc._update_light_nodes()
	var state := wc.laser_public_state()
	_check("红外激光标记为 IR", bool(state.get("on", false)) and bool(state.get("ir", false)),
		str(state))

	# 裸眼：红外激光完全不可见。
	GameState.optic_device = ""
	remote.apply_state(Vector3.ZERO, 0.0, 100.0, false, "ar15", 0.0, 0.0, false, state)
	await _settle()
	_check("裸眼看不到红外激光", not remote._laser_beam.visible and not remote._laser_dot.visible,
		"beam=%s dot=%s" % [remote._laser_beam.visible, remote._laser_dot.visible])

	# 戴夜视仪：红外激光以光束形式出现，落点没有圆点。
	GameState.optic_device = "nvg_standard"
	await _settle()
	_check("夜视下看见红外光束", remote._laser_beam.visible and not remote._laser_dot.visible,
		"beam=%s dot=%s" % [remote._laser_beam.visible, remote._laser_dot.visible])
	var mid_z: float = remote._laser_beam.global_transform.origin.z
	_check("红外光束横跨枪口到墙面", mid_z < -4.0 and mid_z > -16.0, "中段 z=%.2f" % mid_z)
	wc.queue_free()
	await get_tree().process_frame


func _case_off(remote: RemotePlayer) -> void:
	remote.apply_state(Vector3.ZERO, 0.0, 100.0, false, "ar15", 0.0, 0.0, false, {})
	await _settle()
	_check("关激光后替身不再显示", not remote._laser_beam.visible and not remote._laser_dot.visible,
		"beam=%s dot=%s" % [remote._laser_beam.visible, remote._laser_dot.visible])
