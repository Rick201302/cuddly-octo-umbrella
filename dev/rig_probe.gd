extends Node

## 一次性探针：不加载 main.tscn（ruined_city_builder 可能正被别的会话改到编译不过），
## 只验证"替身上骨后躯干高度"这一件事：UpperBody 挂在胸椎骨上，局部原点就在 1.15 米，
## _apply_pose() 再写一次 1.15 会让人形向上飘一米多（用户截图里那副样子）。
## 用法: godot --headless --path . --log-file dev\rig_probe.log res://dev/rig_probe.tscn

const RemotePlayerScript := preload("res://scripts/net/remote_player.gd")


func _ready() -> void:
	var failures := 0
	var proxy = RemotePlayerScript.new()
	add_child(proxy)
	await get_tree().physics_frame

	var upper: Node3D = proxy.find_child("UpperBody", true, false) as Node3D
	var leg: Node3D = proxy._left_leg
	var rig = proxy._visual.find_child("Rig", true, false) as Skeleton3D
	if upper == null or leg == null:
		print("PROBE: 替身模型没建出来")
		get_tree().quit(1)
		return

	print("PROBE: 骨架骨头数=%d" % (rig.get_bone_count() if rig != null else -1))
	var rest_y := upper.global_position.y
	print("PROBE: 建好时躯干 y=%.3f（应 1.150）" % rest_y)
	if absf(rest_y - 1.15) > 0.05:
		failures += 1

	# 站姿再走一遍 pose（这就是每帧都会跑的路径）
	proxy._lean = 0.0
	proxy._crouch = 0.0
	proxy._apply_pose()
	var stand_y := upper.global_position.y
	print("PROBE: 站姿 pose 后躯干 y=%.3f" % stand_y)
	if absf(stand_y - 1.15) > 0.05:
		failures += 1

	# 蹲下：应下沉 0.42 米，而不是被抬高
	proxy._crouch = 1.0
	proxy._apply_pose()
	var crouch_y := upper.global_position.y
	print("PROBE: 蹲姿 pose 后躯干 y=%.3f（应 0.730）" % crouch_y)
	if absf(crouch_y - 0.73) > 0.06:
		failures += 1

	# 侧倾：只应横向移动 0.42 米，高度不变
	proxy._crouch = 0.0
	proxy._lean = 1.0
	proxy._apply_pose()
	var lean_x := upper.global_position.x
	print("PROBE: 侧倾 pose 后躯干 x=%.3f y=%.3f" % [lean_x, upper.global_position.y])
	if absf(lean_x - 0.42) > 0.06 or absf(upper.global_position.y - 1.15) > 0.05:
		failures += 1

	print("PROBE: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
