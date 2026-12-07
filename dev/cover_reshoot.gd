extends Node

## 启动封面重拍：直接用大厅的实时实景世界，拍一批候选图到 dev/。
## 用法: godot --path . res://dev/cover_reshoot.tscn

const LobbyLiveBackdropScript := preload("res://scripts/ui/lobby_live_backdrop.gd")

var _live: Control
var _ok := false

func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	_live = LobbyLiveBackdropScript.new()
	_live.set("menu_scrim", false)
	_live.set("debug_log", true)
	add_child(_live)
	_live.world_ready.connect(func() -> void: _ok = true)
	var t0 := Time.get_ticks_msec()
	while not _ok and Time.get_ticks_msec() - t0 < 120000:
		await get_tree().process_frame
	if not _ok:
		print("COVER: 世界没建好")
		get_tree().quit(1)
		return
	var vp: SubViewport = _live.get("_viewport")
	vp.scaling_3d_scale = 1.0
	_live.visible = true

	# 第一人称实机：手、枪、枪口焰、敌人。不同时间点各拍一张，挑构图最好的。
	_live.call("force_mode", 2)
	var waits := [2.0, 1.5, 1.5, 1.5]
	for i in waits.size():
		await get_tree().create_timer(float(waits[i])).timeout
		await _capture("cover_new_fp%d" % (i + 1))

	# 交火：背景自己的环绕机位。
	_live.call("force_mode", 1)
	await get_tree().create_timer(3.0).timeout
	await _capture("cover_new_fight1")
	await get_tree().create_timer(2.0).timeout
	await _capture("cover_new_fight2")
	get_tree().quit(0)


func _capture(fname: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/%s.png" % fname)
	print("COVER: saved %s %dx%d" % [fname, img.get_width(), img.get_height()])
