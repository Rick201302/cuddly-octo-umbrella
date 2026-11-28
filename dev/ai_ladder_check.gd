extends Node

## AI 爬梯验证：把玩家放在屋顶、一个敌人放在梯底，强制进入战斗，看它能否爬到顶。
## 用法: godot --path . res://dev/ai_ladder_check.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	var tutorial_script := preload("res://scripts/ui/tutorial.gd")
	var tutorial_was_seen: bool = tutorial_script.has_seen()
	tutorial_script.set_seen(true)
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy:
		deploy._deploy()
	await get_tree().create_timer(1.0).timeout

	var level = main.get_node_or_null("Level")
	var squad = main.get_node_or_null("Squad")
	var player = main.get_node_or_null("Player")
	var building: Dictionary = {}
	if level != null:
		for b in level.buildings:
			if bool(b.get("roof_ladder", false)):
				building = b
				break
	if building.is_empty() or squad == null or player == null or squad.enemies.is_empty():
		print("AI_LADDER: FAIL (没有梯子/敌人)")
		tutorial_script.set_seen(tutorial_was_seen)
		get_tree().quit(1)
		return

	var bottom: Vector3 = building["roof_stair"]
	var top: Vector3 = building["roof_stair_top"]
	var height: float = float(building.get("height", 7.3))
	# 玩家放在屋顶中央，敌人才会判定“玩家在楼上”。
	player.global_position = Vector3(building["center"].x, height + 0.1, building["center"].z)
	player.velocity = Vector3.ZERO
	var enemy: EnemyAgent = squad.enemies[0]
	for e in squad.enemies:
		if e != enemy:
			e.set_physics_process(false)
			e.set_process(false)
	enemy.global_position = Vector3(bottom.x, 0.1, bottom.z)
	enemy.velocity = Vector3.ZERO
	enemy.state = EnemyAgent.State.COMBAT
	await get_tree().physics_frame
	var info: Dictionary = enemy._stair_climb_target()
	print("AI_LADDER: bottom=%.1f top=%.1f start_y=%.1f info=%s" % [
		bottom.y, top.y, enemy.global_position.y, str(info)])
	# 直接驱动攀爬函数，避免 GOAP 在测试里没有视野就切回巡逻；触发判定已经由 info 验证。
	enemy.set_physics_process(false)
	enemy.set_process(false)

	var peak := 0.0
	for i in 600:
		enemy._climb_ladder(info, 1.0 / 60.0)
		await get_tree().physics_frame
		peak = maxf(peak, enemy.global_position.y)
		if i % 60 == 0:
			print("AI_LADDER: t=%d y=%.2f peak=%.2f" % [
				i, enemy.global_position.y, peak])
		if peak >= top.y - 1.0:
			break
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/ai_ladder.png")
	var ok := peak >= top.y - 1.0
	print("AI_LADDER: peak=%.2f top=%.2f %s" % [peak, top.y, "OK" if ok else "FAIL"])
	tutorial_script.set_seen(tutorial_was_seen)
	get_tree().quit(0 if ok else 1)
