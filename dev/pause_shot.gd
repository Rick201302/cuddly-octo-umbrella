extends Node
## 暂停菜单三级页面各拍一张，确认主面板只剩入口、设置页自成一级。


func _ready() -> void:
	print("PAUSE: start")
	GameState.skip_save_load = true
	var pm: CanvasLayer = load("res://scripts/ui/pause_menu.gd").new()
	print("PAUSE: loaded")
	add_child(pm)
	print("PAUSE: added")
	await get_tree().create_timer(0.6).timeout
	print("PAUSE: timer ok")
	# 不调 open()：它会 get_tree().paused = true，探针自己被挂住。
	pm.visible = true
	pm.call("_show_main")
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/pause_main.png")
	print("PAUSE: res://dev/pause_main.png")

	pm.call("_show_settings")
	await get_tree().create_timer(0.3).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/pause_settings.png")
	print("PAUSE: res://dev/pause_settings.png")

	pm.call("_show_rebind")
	await get_tree().create_timer(0.3).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/pause_keys.png")
	print("PAUSE: res://dev/pause_keys.png")

	pm.call("_show_slots", "save")
	await get_tree().create_timer(0.3).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("res://dev/pause_slots.png")
	print("PAUSE: res://dev/pause_slots.png")

	get_tree().quit(0)
