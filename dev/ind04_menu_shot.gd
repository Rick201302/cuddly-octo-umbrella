extends Node

## 部署台地图列表截图 + 校验：废弃工厂必须在常规地图按钮组，不在自定义下拉里。
## 用法: godot --path . res://dev/ind04_menu_shot.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.map_id = "ind04"
	GameState.map_size = "medium"
	GameState.time_mode = "day"
	GameState.night_mode = false
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().process_frame
	ds.call("_set_tab", "mission")
	ds.call("_set_subtab", "world")
	# 地图行在时间区下面，滚到中段再截。
	for i in 4:
		await get_tree().process_frame
	var scroll := _find_scroll(ds)
	if scroll != null:
		scroll.scroll_vertical = 260
	for i in 6:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var found_ok := false
	for bb in ds.find_children("*", "Button", true, false):
		if String((bb as Button).text).contains("废弃工厂"):
			found_ok = true
			break
	var small := _find_button_exact(ds, "小")
	var medium := _find_button_exact(ds, "中")
	var large := _find_button_exact(ds, "大")
	var size_ok := small != null and medium != null and large != null \
		and not small.disabled and not medium.disabled and not large.disabled
	var before := GameState.map_size
	if large != null:
		large.pressed.emit()
		await get_tree().process_frame
		await get_tree().process_frame
	var label_ok := _find_label_contains(ds, "当前 120×100 m") != null
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/ind04_deploy_list.png")
	var duplicated := _option_has(ds, "废弃工厂IND-04")
	print("IND04_MENU: button=%s size_buttons=%s size_before=%s size_after=%s label=%s duplicate=%s" % [
		str(found_ok), str(size_ok), before, GameState.map_size,
		str(label_ok), str(duplicated)])
	get_tree().quit(0)


func _find_scroll(node: Node) -> ScrollContainer:
	for child in node.get_children():
		if child is ScrollContainer:
			return child
		var found := _find_scroll(child)
		if found != null:
			return found
	return null


func _option_has(node: Node, text: String) -> bool:
	for child in node.get_children():
		if child is OptionButton:
			for i in (child as OptionButton).item_count:
				if String((child as OptionButton).get_item_text(i)) == text:
					return true
		if _option_has(child, text):
			return true
	return false


func _find_button_exact(node: Node, text: String) -> Button:
	for child in node.get_children():
		if child is Button and String((child as Button).text) == text:
			return child
		var found := _find_button_exact(child, text)
		if found != null:
			return found
	return null


func _find_label_contains(node: Node, text: String) -> Label:
	for child in node.get_children():
		if child is Label and String((child as Label).text).contains(text):
			return child
		var found := _find_label_contains(child, text)
		if found != null:
			return found
	return null


func _find_button_contains(node: Node, text: String) -> Button:
	for child in node.get_children():
		if child is Button and String((child as Button).text).contains(text):
			return child
		var found := _find_button_contains(child, text)
		if found != null:
			return found
	return null


func _find_label(node: Node, text: String) -> Label:
	for child in node.get_children():
		if child is Label and String((child as Label).text) == text:
			return child
		var found := _find_label(child, text)
		if found != null:
			return found
	return null


func _find_button(node: Node, text: String) -> Button:
	for child in node.get_children():
		if child is Button and String((child as Button).text).begins_with(text):
			return child
		var found := _find_button(child, text)
		if found != null:
			return found
	return null
