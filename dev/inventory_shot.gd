extends Node

## 背包界面现状截图。用法: godot --path . --resolution 1600x900 res://dev/inventory_shot.tscn
## 先拍默认布局，再塞一批物资、选中一张卡，拍"有内容 + 选中态"的样子。


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(1.6).timeout
	var player = main.get_node_or_null("Player")
	if player == null or player.weapon == null:
		print("SHOT: 失败 没有玩家")
		get_tree().quit(1)
		return

	InventoryUI.open()
	await get_tree().create_timer(0.4).timeout
	print("SHOT: cols=%d rows=%d viewport=%s scale=%s" % [
		InventoryUI._cols, InventoryUI._rows, str(get_viewport().get_visible_rect().size),
		str(get_window().content_scale_factor)])
	print("SHOT: panel=%s grid=%s scroll=%s" % [
		str(InventoryUI._panel.get_global_rect()),
		str(InventoryUI._grid.get_global_rect()),
		str(InventoryUI._grid_scroll.get_global_rect())])
	if not InventoryUI._grid.get_children().is_empty():
		var first := InventoryUI._grid.get_child(0) as Control
		var last := InventoryUI._grid.get_child(InventoryUI._grid.get_child_count() - 1) as Control
		print("SHOT: card0=%s cardN=%s" % [str(first.get_global_rect()),
			str(last.get_global_rect())])
	await _shot("res://dev/inv_default.png")

	# 塞一些各类物品，看满格时的密度和可读性。
	for item_id in ["scope4x", "reddot_micro", "suppressor", "vertical", "medkit", "bandage"]:
		GameState.add_item(item_id, 1)
	InventoryUI._refresh()
	await get_tree().create_timer(0.4).timeout
	await _shot("res://dev/inv_full.png")

	# 选中第一张卡：看选中态和信息区。
	if not InventoryUI._cards.is_empty():
		var key := String(InventoryUI._cards[0].get("key", ""))
		for card: Dictionary in InventoryUI._cards:
			if String(card.get("kind", "")) != "mag":
				key = String(card.get("key", ""))
				break
		InventoryUI._selected_key = key
		InventoryUI._refresh()
		await get_tree().create_timer(0.4).timeout
		await _shot("res://dev/inv_selected.png")

	print("SHOT: done")
	get_tree().quit(0)


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("SHOT: %s (%s)" % [path, "ok" if err == OK else "失败"])
