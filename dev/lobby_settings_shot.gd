extends Node

## 大厅设置页「大厅背景」取证：拍设置页、切矢量、再切回实景。
## 用法: godot --path . res://dev/lobby_settings_shot.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	# 提前加载遮罩会盖住整个大厅，取证时关掉。
	GameState.set("preload_enabled", false)
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	var t0 := Time.get_ticks_msec()
	while not _live_visible(lobby) and Time.get_ticks_msec() - t0 < 120000:
		await get_tree().process_frame
	print("SET: 实景层可见=%s 耗时=%d ms" % [str(_live_visible(lobby)), Time.get_ticks_msec() - t0])
	lobby.call("_show_page", "settings")
	# 「大厅背景」在「画面」分页（index 1），默认停在「显示」分页。
	lobby.call("_on_settings_tab", 1)
	await get_tree().create_timer(1.0).timeout
	var btns: Array = lobby.get("_lobby_bg_buttons")
	print("SET: 大厅背景按钮数=%d" % btns.size())
	for b in btns:
		var r: Rect2 = (b as Control).get_global_rect()
		print("SET: 按钮 '%s' 值=%d 位置=(%d,%d) 大小=(%d,%d) 可见=%s" % [
			(b as Button).text, int(b.get_meta("lobby_bg_value")), int(r.position.x), int(r.position.y),
			int(r.size.x), int(r.size.y), str((b as Control).is_visible_in_tree())])
	await _capture("lobby_set_live")
	_press(lobby, 0)
	await get_tree().create_timer(1.5).timeout
	print("SET: 切矢量后 实景层=%s 矢量层可见=%s GameState=%s" % [
		str(lobby.get_node_or_null("LiveBackdrop")), str(_vector_visible(lobby)), str(GameState.lobby_live_bg)])
	await _capture("lobby_set_vector")
	_press(lobby, 1)
	var t1 := Time.get_ticks_msec()
	while not _live_visible(lobby) and Time.get_ticks_msec() - t1 < 120000:
		await get_tree().process_frame
	await get_tree().create_timer(2.0).timeout
	print("SET: 切回实景 实景层可见=%s 矢量层可见=%s GameState=%s 耗时=%d ms" % [
		str(_live_visible(lobby)), str(_vector_visible(lobby)), str(GameState.lobby_live_bg),
		Time.get_ticks_msec() - t1])
	await _capture("lobby_set_back")
	get_tree().quit(0)


func _live_visible(lobby: Node) -> bool:
	var live := lobby.get_node_or_null("LiveBackdrop")
	return live != null and (live as Control).visible


func _vector_visible(lobby: Node) -> bool:
	var vec := lobby.get_node_or_null("Backdrop")
	return vec != null and (vec as Control).visible


func _press(lobby: Node, value: int) -> void:
	for b in lobby.get("_lobby_bg_buttons"):
		if int(b.get_meta("lobby_bg_value")) == value:
			(b as Button).pressed.emit()
			return


func _capture(fname: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/%s.png" % fname)
	print("SET: saved %s %dx%d" % [fname, img.get_width(), img.get_height()])
