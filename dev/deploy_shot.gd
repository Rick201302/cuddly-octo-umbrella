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
	GameState.owned_gear.append("helmet_uhmwpe")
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

	# 配装页：模组配装收在文件夹里，点开才展开。
	var presets_file := "user://loadout_presets.json"
	var had_file := FileAccess.file_exists(presets_file)
	var backup := FileAccess.get_file_as_string(presets_file) if had_file else ""
	var imported: Array[String] = []
	for sample_name in ["导展示例 A", "导展示例 B"]:
		var entry := {"name": sample_name, "weapons": {"large1": "dmr", "large2": "", "sidearm": "p320"}}
		var got := GameState.import_loadout_preset(entry)
		if got != "":
			imported.append(got)
	ds.call("_set_tab", "presets")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("DEPLOY_SHOT: presets_collapsed %s" % ("ok" if img.save_png("res://dev/deploy_presets.png") == OK else "失败"))
	ds.call("_toggle_mod_presets")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("DEPLOY_SHOT: presets_expanded %s" % ("ok" if img.save_png("res://dev/deploy_presets_open.png") == OK else "失败"))
	# 还原配装文件，别把示例留在真实存档里。
	if had_file:
		var f := FileAccess.open(presets_file, FileAccess.WRITE)
		if f != null:
			f.store_string(backup)
			f.close()
	elif FileAccess.file_exists(presets_file):
		DirAccess.remove_absolute(presets_file)
	get_tree().quit(0)
