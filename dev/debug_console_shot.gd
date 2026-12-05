extends Node

## 调试终端外观截图：打开终端、输入 debug 与 help，各拍一张。
## 用法: godot --path . --resolution 1280x720 res://dev/debug_console_shot.tscn

var _main: Node


func _ready() -> void:
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	_main = scene.instantiate()
	add_child(_main)
	await get_tree().create_timer(1.6).timeout
	var console: DebugConsole = _main.get_node_or_null("DebugConsole")
	if console == null:
		print("CONSOLE_SHOT: 没有终端")
		get_tree().quit(1)
		return

	for other in _main.get_children():
		if other is CanvasLayer and other != console:
			(other as CanvasLayer).visible = false
	console.call("_toggle", true)
	await get_tree().create_timer(0.3).timeout
	await _shot("debug_console_locked")

	console.call("_on_submit", "debug")
	console.call("_on_submit", "help")
	await get_tree().create_timer(0.3).timeout
	await _shot("debug_console_help")

	console.call("_on_submit", "give medk")
	console.call("_complete")
	console.call("_on_submit", "speed 2")
	await get_tree().create_timer(0.2).timeout
	await _shot("debug_console_complete")

	print("CONSOLE_SHOT: done")
	get_tree().quit(0)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://dev/%s.png" % name
	var err := img.save_png(path)
	print("CONSOLE_SHOT: %s err=%d" % [path, err])
