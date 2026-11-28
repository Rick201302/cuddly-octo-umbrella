extends Node

## 按键映射逻辑自检：改绑、冲突摘除、按钮文字刷新。
## 用法: godot --path . res://dev/keys_check.tscn


func _ready() -> void:
	# 跳过存盘，别把自检用的键位写进玩家配置。
	GameState.skip_save_load = true
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().process_frame

	print("KEY: 默认 前进=%s 后退=%s" % [
		lobby.call("_key_text", "move_forward"),
		lobby.call("_key_text", "move_back")])

	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_K
	lobby.call("_bind_event", "move_forward", ev)
	print("KEY: 改绑后 前进=%s" % lobby.call("_key_text", "move_forward"))

	# 同一个键绑给别的动作：应该从旧动作上被摘掉，只留一个。
	lobby.call("_bind_event", "move_back", ev)
	print("KEY: 冲突后 前进=%s 后退=%s" % [
		lobby.call("_key_text", "move_forward"),
		lobby.call("_key_text", "move_back")])

	var row_button = lobby.find_child("Key_move_back", true, false)
	print("KEY: 后退按钮=%s" % ("找不到" if row_button == null else row_button.text))

	# 鼠标键也要能绑（开火默认就是鼠标左键）。
	var mb := InputEventMouseButton.new()
	mb.button_index = MOUSE_BUTTON_RIGHT
	lobby.call("_bind_event", "aim", mb)
	print("KEY: 瞄准=%s" % lobby.call("_key_text", "aim"))
	get_tree().quit(0)
