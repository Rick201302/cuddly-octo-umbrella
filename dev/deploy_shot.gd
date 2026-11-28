extends Node

## 部署台截图：护甲页的插板网格 + 购买页的装具分段，确认排版没挤爆。
## 用法: godot --path . res://dev/deploy_shot.tscn （要窗口，不能 --headless）

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 12000
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.profile.unlocked.clear()
	for id in ["gear_carrier_assault", "gear_plate_composite", "gear_plate_steel",
			"gear_helmet_t1", "gear_helmet_t2", "gear_mask_maska", "gear_headset_gssh"]:
		GameState.profile.unlocked.append(String(id))
	GameState.owned_gear.clear()
	GameState.owned_gear.append("helmet_kevlar")
	GameState.owned_gear.append("plate_steel_2")
	GameState.set_carrier("carrier_light")
	GameState.player_loadout.fill_plates()
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.6).timeout

	ds.call("_set_tab", "gear")
	ds.call("_set_subtab", "protection")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("DEPLOY_SHOT: protection %s" % ("ok" if img.save_png("res://dev/deploy_armor.png") == OK else "失败"))

	ds.call("_set_tab", "purchase")
	ds.call("_set_subtab", "gear")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("DEPLOY_SHOT: purchase %s" % ("ok" if img.save_png("res://dev/deploy_gear_shop.png") == OK else "失败"))
	print("DEPLOY_SHOT: 退出按钮=%s" % str(ds.find_child("ExitDeployButton", true, false) != null))
	get_tree().quit(0)
