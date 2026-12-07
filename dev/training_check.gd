extends Node

## 训练场回归：确认训练场地图能建起来、钢靶可被打倒并自动复位。
## 用法: godot --headless --path . res://dev/training_check.tscn
## 退出码 0 表示通过；任何断言失败以 1 退出。


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.training_range = true
	GameState.enemy_count_override = 0
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().create_timer(0.8).timeout

	var level = main.get_node_or_null("Level")
	var targets := get_tree().get_nodes_in_group("training_targets")
	print("RANGE: level=%s targets=%d enemies=%d" % [
		level.get_script().resource_path if level != null else "null",
		targets.size(), 0 if main.squad == null else main.squad.enemies.size()])
	var ok: bool = level != null \
		and String(level.get_script().resource_path).ends_with("training_range_builder.gd") \
		and targets.size() == 24 \
		and (main.squad == null or main.squad.enemies.is_empty())
	if not ok:
		print("RANGE: FAIL build")
		get_tree().quit(1)
		return

	# 命中：靶面倒下，1.6 秒后自动复位。
	# 真实射击射线必须打到靶本体（脚本在 StaticBody3D 上，才能收到 take_damage）。
	var target: Node3D = targets[0]
	var ray_ok := false
	var player = main.get_node_or_null("Player")
	if player != null and player.camera != null:
		var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
		var query := PhysicsRayQueryParameters3D.create(
			player.camera.global_position,
			target.global_position + Vector3(0.0, 1.2, 0.0), 1 | 4)
		query.exclude = [player.get_rid()]
		var hit: Dictionary = space.intersect_ray(query)
		ray_ok = not hit.is_empty() and hit.get("collider") == target
	print("RANGE: ray_hit=%s" % str(ray_ok))

	# 脚本挂在 StaticBody3D 上，铰链是第二个子节点（第一个是碰撞形状）。
	var hinge: Node3D = target.get_child(1)
	target.take_damage(10.0)
	await get_tree().create_timer(0.4).timeout
	var down := absf(hinge.rotation.x) > 1.0
	await get_tree().create_timer(1.8).timeout
	var up := absf(hinge.rotation.x) < 0.05
	print("RANGE: down=%s up=%s" % [str(down), str(up)])
	if not (ray_ok and down and up):
		print("RANGE: FAIL target reset")
		get_tree().quit(1)
		return

	# 头盔遮挡：全罩盔必须明显大于高切盔，且都不能为 0。
	var altyn := Items.helmet_occlusion("helmet_altyn")
	var fast := Items.helmet_occlusion("helmet_fast")
	print("RANGE: occlusion altyn=%.2f fast=%.2f" % [altyn, fast])
	if altyn < 0.15 or fast < 0.04 or altyn <= fast * 3.0:
		print("RANGE: FAIL helmet occlusion")
		get_tree().quit(1)
		return

	# 靶场挑战：直接调开始，确认弹出靶升起、爆头 2 分、结束时收起。
	var popups: Array = []
	for t in targets:
		if bool(t.get_meta("popup", false)):
			popups.append(t)
	level.call("_start_challenge")
	await get_tree().create_timer(0.5).timeout
	var first_popup: Node3D = popups[0] if not popups.is_empty() else null
	var popup_up: bool = first_popup != null and first_popup.visible \
		and absf(first_popup.position.y) < 0.05
	level.call("_on_target_hit", true, first_popup)
	level.call("_on_target_hit", false, first_popup)
	var score: int = int(level.get("_challenge_score"))
	level.call("_finish_challenge")
	await get_tree().create_timer(0.1).timeout
	var popup_home: bool = first_popup == null or not first_popup.visible
	print("RANGE: popups=%d up=%s score=%d stowed=%s" % [
		popups.size(), str(popup_up), score, str(popup_home)])
	if not (popups.size() == 6 and popup_up and score == 3 and popup_home):
		print("RANGE: FAIL challenge")
		get_tree().quit(1)
		return

	GameState.training_range = false
	print("RANGE: 通过")
	get_tree().quit(0)
