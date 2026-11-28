extends Node

## 一次性的真屈膝数值探针：站立/蹲下各打印一次脚底、骨骼、模型根的位置。

func _ready() -> void:
	GameState.skip_save_load = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(1.5).timeout

	var squad = main.get("squad")
	var e = null
	if squad != null:
		for x in squad.enemies:
			if is_instance_valid(x) and not x.is_dead() and x.get("left_foot") != null:
				e = x
				break
	if e == null:
		print("KNEE: 没有可测敌人")
		get_tree().quit(1)
		return

	print("KNEE: 站立 角色y=%.3f 脚节点y=%.3f 底部y=%.3f body_root.y=%.3f scale=%.2f" % [
		e.global_position.y, e.left_foot.global_position.y, _bottom(e.left_foot),
		e.body_root.position.y, e.body_root.scale.y])
	e._crouch = 1.0
	e._apply_crouch_pose()
	await get_tree().process_frame
	await get_tree().process_frame
	print("KNEE: 蹲下 角色y=%.3f 脚节点y=%.3f 底部y=%.3f body_root.y=%.3f" % [
		e.global_position.y, e.left_foot.global_position.y, _bottom(e.left_foot),
		e.body_root.position.y])
	var skel: Skeleton3D = e.rig.skeleton
	for b in ["thigh_l", "shin_l"]:
		var i := skel.find_bone(b)
		if i < 0:
			print("KNEE: 缺骨 %s" % b)
			continue
		var rot := skel.get_bone_pose_rotation(i).get_euler()
		var world := skel.get_bone_global_pose(i).origin
		print("KNEE: %s pose_rot_deg=(%.1f,%.1f,%.1f) world=(%.3f,%.3f,%.3f)" % [
			b, rad_to_deg(rot.x), rad_to_deg(rot.y), rad_to_deg(rot.z),
			world.x, world.y, world.z])
	get_tree().quit(0)


func _bottom(node: Node) -> float:
	var low := 1e9
	for c in node.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null:
			continue
		var aabb := mi.get_aabb()
		for corner in 8:
			var p := aabb.get_endpoint(corner)
			var w := mi.global_transform * p
			low = minf(low, w.y)
	return low
