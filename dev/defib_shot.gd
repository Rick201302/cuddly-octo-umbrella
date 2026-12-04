extends Node

## 倒地电击小游戏居中自检（截图）：出图 dev/defib_center.png。
## 用法: godot --path <项目> --resolution 1280x720 res://dev/defib_shot.tscn

var _main: Node


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.debug_unlock_everything()
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.5).timeout
	var deploy: Node = _main.get_node_or_null("DeployScreen")
	GameState.deployed_medical["defibrillator"] = 1
	deploy._deploy()
	await get_tree().create_timer(1.5).timeout
	var player = _main.get_node_or_null("Player")
	player._enter_downed()
	await get_tree().process_frame
	player._try_self_revive()
	await get_tree().create_timer(0.6).timeout
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/defib_center.png")
	print("DEBIFSHOT: 保存 dev/defib_center.png %dx%d 小游戏=%s size=%s" % [
		img.get_width(), img.get_height(), player._defib_game != null,
		str((player._defib_game as Control).size) if player._defib_game != null else "-"])
	await get_tree().create_timer(0.2).timeout
	get_tree().quit(0)
