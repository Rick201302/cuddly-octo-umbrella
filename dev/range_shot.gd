extends Node

## 训练场/头盔遮挡/面罩裂痕的截图检查。
## 用法: godot --path . res://dev/range_shot.tscn
## 输出: dev/range_altyn.png / range_crack1.png / range_crack2.png


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.training_range = true
	GameState.enemy_count_override = 0
	var tutorial_script := preload("res://scripts/ui/tutorial.gd")
	var was_seen: bool = tutorial_script.has_seen()
	tutorial_script.set_seen(true)
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(0.8).timeout
	var player = main.get_node_or_null("Player")
	if player == null:
		tutorial_script.set_seen(was_seen)
		get_tree().quit(1)
		return
	player.global_position = Vector3(0.0, 0.3, 78.0)
	player.rotation.y = 0.0

	# 全罩盔：应该能看出四周明显的纯黑边。
	GameState.set_helmet("helmet_altyn")
	GameState.set_mask("mask_altyn")
	GameState.player_loadout.mask_hits = 0
	await get_tree().create_timer(0.7).timeout
	await _capture("res://dev/range_altyn.png")

	# 面罩 1 / 2 级裂痕。
	GameState.player_loadout.mask_hits = 2
	await get_tree().create_timer(0.5).timeout
	await _capture("res://dev/range_crack1.png")
	GameState.player_loadout.mask_hits = 4
	await get_tree().create_timer(0.5).timeout
	await _capture("res://dev/range_crack2.png")

	GameState.training_range = false
	tutorial_script.set_seen(was_seen)
	get_tree().quit(0)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("SHOT: %s" % path)
