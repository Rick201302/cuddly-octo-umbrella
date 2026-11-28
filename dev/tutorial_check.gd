extends Node

## 教程局验证：不生成敌人、教程层正常出现。
## 用法: godot --path . res://dev/tutorial_check.tscn


func _ready() -> void:
	var tutorial_script := preload("res://scripts/ui/tutorial.gd")
	var tutorial_was_seen: bool = tutorial_script.has_seen()
	tutorial_script.set_seen(false)
	GameState.skip_save_load = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy:
		deploy._deploy()
	await get_tree().create_timer(1.0).timeout
	var enemies := get_tree().get_nodes_in_group("enemies")
	var layer = main.get_node_or_null("Tutorial")
	print("TUTORIAL: enemies=%d layer=%s" % [enemies.size(), str(layer != null)])
	await _capture("res://dev/tutorial_safe.png")
	tutorial_script.set_seen(tutorial_was_seen)
	var ok := enemies.is_empty() and layer != null
	print("TUTORIAL: %s" % ("OK" if ok else "FAIL"))
	get_tree().quit(0 if ok else 1)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("TUTORIAL: shot %s" % path)
