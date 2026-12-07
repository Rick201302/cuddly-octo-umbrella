extends Node

## 武器配装页截图。常规选中 / 打开配件槽；窗口尺寸可用环境变量 DW_SMALL=1 切 1600×900，
## 用来确认窄窗口下两栏不会被挤爆。
## 用法: godot --path . res://dev/deploy_weapon_shot.tscn

func _ready() -> void:
	var small := OS.get_environment("DW_SMALL") == "1"
	if small:
		DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
		DisplayServer.window_set_size(Vector2i(1600, 900))
		await get_tree().process_frame
		await get_tree().process_frame
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 60000
	GameState.unlock_all = true
	GameState.training_range = false
	GameState.profile.unlocked.clear()
	GameState.player_loadout.fill_plates()
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.6).timeout

	ds.set("_loadout_ids", {"large1": "ar15", "large2": "akm", "sidearm": "p320"})
	ds.call("_sync_deployed_weapons")
	ds.call("_set_tab", "weapons")
	await get_tree().create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var tag := "small" if small else "wide"
	print("DW_SHOT: %s %s win=%s" % [tag,
		"ok" if img.save_png("res://dev/dw_%s.png" % tag) == OK else "fail",
		str(get_viewport().get_visible_rect().size)])

	# 未解锁态：只留三把枪能用，其余收进"未解锁"开关里
	GameState.unlock_all = false
	for id in ["ar15", "akm", "smg", "pistol"]:
		GameState.profile.unlocked.append(String(id))
	ds.set("_loadout_ids", {"large1": "", "large2": "akm", "sidearm": "pistol"})
	ds.call("_sync_deployed_weapons")
	ds.set("_show_locked_weapons", true)
	ds.call("_rebuild_content")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("DW_SHOT: %s_locked %s" % [tag,
		"ok" if img.save_png("res://dev/dw_%s_locked.png" % tag) == OK else "fail"])

	GameState.unlock_all = true
	ds.set("_loadout_ids", {"large1": "ar15", "large2": "akm", "sidearm": "p320"})
	ds.set("_show_locked_weapons", false)
	ds.call("_sync_deployed_weapons")
	ds.call("_set_weapon_filter", "sniper")
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("DW_SHOT: %s_filter %s" % [tag,
		"ok" if img.save_png("res://dev/dw_%s_filter.png" % tag) == OK else "fail"])
	ds.call("_set_weapon_filter", "all")

	ds.call("_on_select_attach_slot", "large1", "optic")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("DW_SHOT: %s_attach %s" % [tag,
		"ok" if img.save_png("res://dev/dw_%s_attach.png" % tag) == OK else "fail"])
	get_tree().quit(0)
