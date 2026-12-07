extends Node

## 验证重建后竖向滚动位置不被甩回顶部（任务页内容一定比可视区高）。

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 60000
	GameState.unlock_all = true
	GameState.training_range = false
	GameState.profile.unlocked.clear()
	GameState.player_loadout.fill_plates()
	var ds: Node = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.6).timeout
	ds.call("_set_tab", "mission")
	await get_tree().create_timer(0.6).timeout
	var sc: ScrollContainer = ds.get("_scroll")
	if sc == null:
		print("SCROLL: 没有 _scroll")
		get_tree().quit()
		return
	var bar := sc.get_v_scroll_bar()
	print("SCROLL: 可视高=%d 内容高=%d" % [int(sc.size.y), int(bar.max_value)])
	sc.scroll_vertical = 260
	await get_tree().create_timer(0.2).timeout
	var before := sc.scroll_vertical
	# 切时段会整页重建
	ds.call("_on_time_mode", "night")
	for i in 8:
		await get_tree().process_frame
	await get_tree().create_timer(0.25).timeout
	var sc2: ScrollContainer = ds.get("_scroll")
	var after := sc2.scroll_vertical if sc2 != null else -1
	print("SCROLL: 重建前=%d 重建后=%d（应相等且 > 0）" % [before, after])
	# 再触发一次配件重建（4 参数：weapon_id, loadout_key, slot, aid）
	ds.call("_set_tab", "weapons")
	await get_tree().create_timer(0.5).timeout
	var d1: ScrollContainer = ds.get("_weapon_detail_scroll")
	var keep := d1.scroll_vertical if d1 != null else -1
	ds.call("_on_equip_attachment", "m4a1", "large1", "muzzle", "muzzle_comp")
	for i in 8:
		await get_tree().process_frame
	await get_tree().create_timer(0.25).timeout
	var d2: ScrollContainer = ds.get("_weapon_detail_scroll")
	print("SCROLL: 换配件 detail 之前=%d 之后=%d" % [keep, d2.scroll_vertical if d2 != null else -1])
	get_tree().quit()