extends Node

## 大厅实时背景取证：进大厅，等实景层建好，三个镜头各拍一张。
## 用法: godot --path . res://dev/lobby_bg_shot.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	# 提前加载的遮罩会盖住整个大厅，取证时关掉。
	GameState.set("preload_enabled", false)
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	var t0 := Time.get_ticks_msec()
	var live: Node = null
	while live == null and Time.get_ticks_msec() - t0 < 60000:
		await get_tree().process_frame
		live = lobby.get_node_or_null("LiveBackdrop")
	print("BG: 实时背景层=%s 建图耗时=%d ms" % [str(live), Time.get_ticks_msec() - t0])
	if live != null:
		live.set("debug_log", true)
	if live == null:
		get_tree().quit(1)
		return
	while not live.visible and Time.get_ticks_msec() - t0 < 120000:
		await get_tree().process_frame
	print("BG: 背景层可见=%s 总耗时=%d ms 模式=%d" % [
		str(live.visible), Time.get_ticks_msec() - t0, int(live.call("current_mode"))])
	await get_tree().create_timer(3.0).timeout
	await _capture("lobby_bg_0_fly")
	live.call("force_mode", 1)
	await get_tree().create_timer(5.0).timeout
	print("BG: 切到模式=%d" % int(live.call("current_mode")))
	await _capture("lobby_bg_1_fight")
	live.call("force_mode", 2)
	await get_tree().create_timer(5.0).timeout
	print("BG: 切到模式=%d" % int(live.call("current_mode")))
	await _capture("lobby_bg_2_first")
	get_tree().quit(0)


func _capture(fname: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/%s.png" % fname)
	print("BG: saved %s %dx%d" % [fname, img.get_width(), img.get_height()])
