extends Node

## 大厅（开始菜单）现状截图。用法: godot --path . res://dev/lobby_shot.tscn


func _ready() -> void:
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().create_timer(1.2).timeout

	# 主页 + 四个子页各拍一张：确认是"点进去"的独立页面，不是原地往下展开。
	for page_id in ["home", "solo", "multi", "settings", "keys", "match", "daily", "tree", "room"]:
		lobby.call("_show_page", page_id)
		await get_tree().create_timer(0.35).timeout
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path := "res://dev/lobby_%s.png" % page_id
		var err := img.save_png(path)
		print("LOBBY: %s (%s)" % [path, "ok" if err == OK else "失败"])
	get_tree().quit(0)
