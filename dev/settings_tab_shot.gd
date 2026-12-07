extends Node

## 设置页分类截图（大厅 + 暂停菜单）。用法: godot --path . res://dev/settings_tab_shot.tscn

func _ready() -> void:
	GameState.skip_save_load = true

	# ---- 大厅 ----
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().create_timer(1.0).timeout
	lobby.call("_show_page", "settings")
	await get_tree().create_timer(0.4).timeout
	for i in 4:
		lobby.call("_on_settings_tab", i)
		await get_tree().create_timer(0.3).timeout
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path := "res://dev/settings_lobby_%d.png" % i
		print("STAB: %s (%s)" % [path, "ok" if img.save_png(path) == OK else "失败"])
	# 按键映射页：确认 H 那行显示中文（H 绑的是 medical_menu）。
	lobby.call("_show_page", "keys")
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	var keys_img := get_viewport().get_texture().get_image()
	print("STAB: res://dev/_keys_page.png (%s)" % [
		"ok" if keys_img.save_png("res://dev/_keys_page.png") == OK else "失败"])
	lobby.visible = false

	# ---- 暂停菜单 ----
	var pm: CanvasLayer = load("res://scripts/ui/pause_menu.gd").new()
	add_child(pm)
	await get_tree().create_timer(0.5).timeout
	pm.visible = true
	pm.call("_show_main")
	await get_tree().create_timer(0.2).timeout
	pm.call("_show_settings")
	await get_tree().create_timer(0.3).timeout
	for i in 4:
		pm.call("_set_settings_tab", i, false)
		await get_tree().create_timer(0.25).timeout
		await RenderingServer.frame_post_draw
		var img2 := get_viewport().get_texture().get_image()
		var path2 := "res://dev/settings_pause_%d.png" % i
		print("STAB: %s (%s)" % [path2, "ok" if img2.save_png(path2) == OK else "失败"])

	# ---- 草稿语义 ----
	# 进设置后改分辨率：只改字段，不该立刻落到窗口上。
	pm.call("_set_settings_tab", 0, false)
	await get_tree().create_timer(0.2).timeout
	var before := DisplayServer.window_get_size()
	GameState.set_resolution(0)
	print("STAB: 草稿中 resolution_index=%d window=%s draft=%s" % [
		GameState.resolution_index, str(DisplayServer.window_get_size()), str(GameState.settings_draft)])
	# 不点应用直接退出设置页：应回滚。
	pm.call("_show_main")
	await get_tree().create_timer(0.2).timeout
	print("STAB: 退出后 resolution_index=%d window=%s（应回到进入设置时的 %s）" % [
		GameState.resolution_index, str(DisplayServer.window_get_size()), str(before)])
	# 再进设置、改、点应用：应保存。
	pm.call("_show_settings")
	await get_tree().create_timer(0.2).timeout
	GameState.set_resolution(0)
	pm.call("_on_settings_apply")
	await get_tree().create_timer(0.3).timeout
	print("STAB: 应用后 resolution_index=%d（应为 0）" % GameState.resolution_index)
	GameState.set_resolution(2)
	GameState.commit_settings_draft()
	get_tree().quit(0)
