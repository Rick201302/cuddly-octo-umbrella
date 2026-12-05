extends Node

## 背包里道具/部署物卡片的截图（要窗口，不能 --headless）。
## 用法: godot --path . --resolution 1600x900 res://dev/gear_bag_shot.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.credits = 18000
	GameState.unlock_all = true
	GameState.training_range = false
	for id in GearDefs.equipment_ids() + GearDefs.deployable_ids():
		if not GameState.profile.unlocked.has(String(id)):
			GameState.profile.unlocked.append(String(id))
		if not GameState.owned_gear.has(String(id)):
			GameState.owned_gear.append(String(id))
	GameState.equipped_equipment = "ballistic_shield"
	GameState.equipped_deployable = "ap_mine"
	GameState.sync_carried_gear()
	GameState.add_item("bandage", 3)
	GameState.add_item("ammo_556_m193", 60)

	# 背包 UI 是 CanvasLayer，自己实例化即可；没有玩家时枪位区会留空。
	var bag: CanvasLayer = load("res://scripts/ui/inventory_ui.gd").new()
	add_child(bag)
	bag.call("open")
	await get_tree().create_timer(0.8).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("GEAR_BAG: %s" % ("ok" if img.save_png("res://dev/gear_bag.png") == OK else "失败"))
	get_tree().quit(0)
