extends Node

## 物资页三个二级菜单 + 购买页道具区 + 光学页（去琥珀高亮）截图。
## 用法: godot --path . res://dev/gear_ui_shot.tscn （要窗口，不能 --headless）

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 18000
	GameState.unlock_all = true
	GameState.training_range = false
	# 六件都算已解锁：截的是"已买断能选"的样子，不是灰掉的样子。
	for id in GearDefs.equipment_ids() + GearDefs.deployable_ids():
		if not GameState.profile.unlocked.has(String(id)):
			GameState.profile.unlocked.append(String(id))
		if not GameState.owned_gear.has(String(id)):
			GameState.owned_gear.append(String(id))
	GameState.equipped_equipment = "ballistic_shield"
	GameState.equipped_deployable = "ap_mine"
	GameState.sync_carried_gear()
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.6).timeout

	ds.call("_set_tab", "supplies")
	ds.call("_set_subtab", "gear")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("GEAR_UI: supplies_gear %s" % ("ok" if img.save_png("res://dev/gear_ui_supplies_gear.png") == OK else "失败"))

	ds.call("_set_subtab", "supports")
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("GEAR_UI: supplies_supports %s" % ("ok" if img.save_png("res://dev/gear_ui_supplies_supports.png") == OK else "失败"))

	ds.call("_set_tab", "purchase")
	ds.call("_set_subtab", "extras")
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("GEAR_UI: purchase_extras %s" % ("ok" if img.save_png("res://dev/gear_ui_purchase_extras.png") == OK else "失败"))

	ds.call("_set_tab", "gear")
	ds.call("_set_subtab", "optics")
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("GEAR_UI: optics %s" % ("ok" if img.save_png("res://dev/gear_ui_optics.png") == OK else "失败"))
	get_tree().quit(0)
