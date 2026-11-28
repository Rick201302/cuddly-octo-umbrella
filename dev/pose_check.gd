extends Node3D
## 离线验证联机替身的蹲姿和侧身：头到底有没有跟着降、跟着移。
## 不联网，只把 apply_state 的数值灌进去，看模型骨骼的实际世界坐标。


func _ready() -> void:
	var rp := RemotePlayer.new()
	add_child(rp)
	await get_tree().process_frame
	var head := rp.find_child("Head", true, false) as Node3D
	if head == null:
		print("POSE: 找不到 Head 节点")
		get_tree().quit(1)
		return

	var stand_y := await _settle(rp, head, 0.0, 0.0)
	var crouch_y := await _settle(rp, head, 0.0, 1.0)
	var lean_x := await _settle_lean(rp, head, 1.0, 0.0)

	print("POSE: 站立头高=%.3f 蹲下头高=%.3f 降幅=%.3f" % [stand_y, crouch_y, stand_y - crouch_y])
	print("POSE: 站立头横移=%.3f 右倾头横移=%.3f" % [0.0, lean_x])
	get_tree().quit(0)


func _settle(rp, head: Node3D, lean: float, crouch: float) -> float:
	rp.apply_state(Vector3.ZERO, 0.0, 100.0, false, "", lean, crouch)
	for i in 60:
		await get_tree().process_frame
	return head.global_position.y


func _settle_lean(rp, head: Node3D, lean: float, crouch: float) -> float:
	rp.apply_state(Vector3.ZERO, 0.0, 100.0, false, "", lean, crouch)
	for i in 60:
		await get_tree().process_frame
	return head.global_position.x
