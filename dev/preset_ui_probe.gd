extends Node

## 配装界面自检：卡片上是否出现"保存/重命名"，同名保存会不会弹覆盖确认，
## 重命名弹窗能否真的改名。
## 用法: godot --headless --path . res://dev/preset_ui_probe.tscn

var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(1.8).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy == null:
		push_error("PRESETUI: 没找到部署台")
		get_tree().quit(1)
		return
	deploy._tab = "presets"
	deploy._rebuild_content()
	await get_tree().process_frame

	# 先存一套，让卡片出现。走的是顶部输入框那条真实路径。
	GameState.delete_loadout_preset("界面探针")
	GameState.delete_loadout_preset("界面探针改")
	deploy._preset_name_edit.text = "界面探针"
	deploy._on_save_preset()
	await get_tree().process_frame
	_check(GameState.has_loadout_preset_named("界面探针"), "输入框名字保存成功")

	var labels := _collect_buttons(deploy._content)
	_check("保存" in labels, "卡片上有保存按钮")
	_check("重命名" in labels, "卡片上有重命名按钮")
	_check("读取" in labels, "原有读取按钮还在")
	_check("删除" in labels, "原有删除按钮还在")

	# 用同名再存一次：应该弹"是否覆盖"，而不是直接写盘
	deploy._preset_name_edit.text = "界面探针"
	deploy._on_save_preset()
	await get_tree().process_frame
	_check(deploy._confirm_layer != null and is_instance_valid(deploy._confirm_layer), "同名保存弹出了确认层")
	var words: String = _collect_text(deploy._confirm_layer)
	_check(words.contains("此配装跟「界面探针」同名 是否覆盖"), "提示文案与需求一致：%s" % words.replace("\n", " ").strip_edges())
	deploy._close_confirm()
	await get_tree().process_frame
	_check(deploy._confirm_layer == null, "确认层可关闭")

	# 重命名：弹窗里改名字，再点"改名"
	deploy._open_rename_dialog("界面探针")
	await get_tree().process_frame
	_check(deploy._confirm_layer != null, "重命名弹窗打开")
	var edit: LineEdit = _find_line_edit(deploy._confirm_layer)
	if edit == null:
		_check(false, "重命名弹窗里有输入框")
	else:
		edit.text = "界面探针改"
		var confirm: Button = _find_button(deploy._confirm_layer, "改名")
		if confirm == null:
			_check(false, "重命名弹窗里有改名按钮")
		else:
			confirm.pressed.emit()
	await get_tree().process_frame
	var names := GameState.list_loadout_presets()
	_check("界面探针改" in names, "重命名后新名字在列表里")
	_check(not "界面探针" in names, "重命名后旧名字消失")

	GameState.delete_loadout_preset("界面探针改")
	print("PRESETUI: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _collect_buttons(node: Node) -> Array[String]:
	var out: Array[String] = []
	if node == null:
		return out
	for child in node.get_children():
		if child is Button:
			out.append((child as Button).text)
		out.append_array(_collect_buttons(child))
	return out


func _collect_text(node: Node) -> String:
	if node == null:
		return ""
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	for child in node.get_children():
		out += _collect_text(child)
	return out


func _find_line_edit(node: Node) -> LineEdit:
	if node == null:
		return null
	if node is LineEdit:
		return node as LineEdit
	for child in node.get_children():
		var found := _find_line_edit(child)
		if found != null:
			return found
	return null


func _find_button(node: Node, text: String) -> Button:
	if node == null:
		return null
	for child in node.get_children():
		if child is Button and (child as Button).text == text:
			return child as Button
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


func _check(cond: bool, what: String) -> void:
	if cond:
		print("PRESETUI: OK   %s" % what)
	else:
		_fails += 1
		push_error("PRESETUI: 失败 %s" % what)
