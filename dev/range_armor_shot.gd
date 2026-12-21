extends Node

## 训练场窗口截图：射击线视角（靶子朝向） + 近距离实弹命中护甲/穿透/击倒飘字。
## 用法: godot --path . res://dev/range_armor_shot.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.training_range = true
	GameState.enemy_count_override = 0
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().create_timer(1.2).timeout
	var deploy: CanvasLayer = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
		await get_tree().create_timer(1.0).timeout
	var player = main.get_node_or_null("Player")
	var cam: Camera3D = player.get("camera") if player != null else null
	var weapon = player.get("weapon") if player != null else null
	if cam == null:
		print("RANGEARMORSHOT: no camera")
		get_tree().quit(1)
		return

	var targets := get_tree().get_nodes_in_group("training_targets")
	if targets.is_empty():
		print("RANGEARMORSHOT: no targets")
		get_tree().quit(1)
		return

	# 1) 射击线视角：正前方一排人形靶（应露出面罩/胸挂正面）
	await RenderingServer.frame_post_draw
	_save("res://dev/rangearmor_view.png")
	print("RANGEARMORSHOT: view saved player=%s" % str(player.global_position))

	if weapon == null:
		print("RANGEARMORSHOT: no weapon")
		get_tree().quit(0)
		return

	# 2) 近距实弹：挑静态靶，正对靶心连射，分别截挡下(火花)与穿透/击倒(血雾+飘字)
	var probe: Node3D = null
	for t in targets:
		if not bool(t.get_meta("popup", false)) and not bool(t.get_meta("moving", false)):
			probe = t
			break
	if probe == null:
		probe = targets[0]
	var aim_point: Vector3 = probe.global_position + Vector3(0.0, 1.28, 0.0)
	var got_block := false
	var got_pen := false
	for shot in 24:
		if int(weapon.get("ammo")) <= 0 and weapon.has_method("start_reload"):
			weapon.call("start_reload")
			await get_tree().create_timer(2.2).timeout
		player.global_position = Vector3(probe.global_position.x, probe.global_position.y + 0.05, probe.global_position.z + 5.0)
		player.rotation.y = 0.0
		cam.look_at(aim_point, Vector3.UP)
		await get_tree().physics_frame
		cam.look_at(aim_point, Vector3.UP)
		var prev_log: int = (probe.get("hit_log") as Array).size()
		weapon.call("try_fire")
		await get_tree().create_timer(0.06).timeout
		var log: Array = probe.get("hit_log")
		if log.size() <= prev_log:
			continue
		var entry := String(log[log.size() - 1])
		await RenderingServer.frame_post_draw
		if entry.begins_with("blocked:") and not got_block:
			_save("res://dev/rangearmor_block.png")
			got_block = true
			print("RANGEARMORSHOT: block entry=%s floats=%s" % [entry, str(probe.call("active_float_texts"))])
		elif not entry.begins_with("blocked:") and not got_pen:
			_save("res://dev/rangearmor_pen.png")
			got_pen = true
			print("RANGEARMORSHOT: pen entry=%s floats=%s" % [entry, str(probe.call("active_float_texts"))])
		if got_block and not got_pen:
			# 等挡下飘字淡出，避免穿透/击倒的飘字被旧字盖住。
			await get_tree().create_timer(1.15).timeout
		if got_block and got_pen:
			break
	print("RANGEARMORSHOT: done block=%s pen=%s" % [str(got_block), str(got_pen)])
	get_tree().quit(0)


func _save(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("RANGEARMORSHOT: save %s -> %d" % [path, err])
