extends Node

## 屋顶梯子验证：找第一部梯子，先拍外观，再把玩家放到梯底按住前进爬上去。
## 用法: godot --path . res://dev/ladder_check.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy:
		deploy._deploy()
	await get_tree().create_timer(0.6).timeout

	var player = main.get_node_or_null("Player")
	# 验证攀爬时关掉敌人，避免被打断干扰结果。
	var squad = main.get_node_or_null("Squad")
	if squad:
		for e in squad.enemies:
			e.set_physics_process(false)
			e.set_process(false)
	var ladders := get_tree().get_nodes_in_group("ladder")
	print("LADDER: count=%d" % ladders.size())
	if player == null or ladders.is_empty():
		print("LADDER: FAIL")
		get_tree().quit(1)
		return

	var ladder: Area3D = ladders[0]
	var pos := ladder.global_position
	var inward: Vector3 = ladder.get_meta("roof_dir", Vector3.ZERO)
	var outward := -inward
	# 站在梯子外侧 2.5 米，面朝墙拍一张外观。
	player.global_position = Vector3(pos.x, 0.1, pos.z) + outward * 2.5
	player.rotation.y = atan2(-inward.x, -inward.z)
	await get_tree().create_timer(0.5).timeout
	await _capture("res://dev/ladder.png")

	# 回到梯底，按住前进爬 6 秒，检查能否到顶。
	player.global_position = Vector3(pos.x, 0.1, pos.z)
	player.velocity = Vector3.ZERO
	await get_tree().physics_frame
	Input.action_press("move_forward")
	var top_y: float = float(ladder.get_meta("top_y", 0.0))
	var start_xz := Vector2(player.global_position.x, player.global_position.z)
	var peak := 0.0
	var reached_top := false
	for i in 360:
		await get_tree().physics_frame
		peak = maxf(peak, player.global_position.y)
		if i % 30 == 0:
			print("LADDER: t=%d y=%.2f climbing=%s has_ladder=%s blood=%.0f" % [
				i, player.global_position.y, str(player._climbing),
				str(player._ladder != null), player.blood])
		if player.global_position.y >= top_y - 0.01:
			reached_top = true
			break
	Input.action_release("move_forward")
	# 到顶后梯子逻辑会把玩家向屋顶内侧推，等 1 秒看他是否落在屋面上。
	for i in 60:
		await get_tree().physics_frame
	var roof_y := top_y - 0.15
	var inward_move := Vector2(player.global_position.x, player.global_position.z).distance_to(start_xz)
	var on_roof: bool = player.global_position.y > roof_y - 0.4
	print("LADDER: top=%.2f peak=%.2f now=%.2f inward=%.2f blood=%.0f alive=%s" % [
		top_y, peak, player.global_position.y, inward_move, player.blood,
		str(player.is_alive())])
	var ok: bool = reached_top and on_roof and inward_move > 0.6
	print("LADDER: %s" % ("OK" if ok else "FAIL"))
	get_tree().quit(0 if ok else 1)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("LADDER: shot %s" % path)
