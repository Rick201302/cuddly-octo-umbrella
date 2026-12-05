extends Node

## 部署台「物资 · 支援标记弹」页截图：确认每种各自计数、−/+ 与统计行排版。
## 用法: godot --path . res://dev/deploy_support_shot.tscn （要窗口，不能 --headless）

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 20000
	GameState.unlock_all = false
	GameState.training_range = false
	for id in GameState.SUPPORT_PRICES.keys():
		GameState.owned_supports[String(id)] = true
	GameState.set_rig("rig_heavy")
	GameState.player_loadout.fill_plates()
	GameState.support_carry_by_type = {"marker_smoke": 2, "marker_heli": 1, "marker_chaff": 3}
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.6).timeout
	ds.call("_set_tab", "supplies")
	ds.call("_set_subtab", "supports")
	await get_tree().create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("DEPLOY_SUPPORT_SHOT: %s" % ("ok" if img.save_png("res://dev/deploy_support.png") == OK else "失败"))
	get_tree().quit(0)
