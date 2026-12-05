extends CanvasLayer

## 医疗快捷菜单（H 键）。
##
## 作为 autoload 常驻，和背包（TAB）一样不暂停游戏：补药的那几秒敌人仍在逼近。
## 只列出背包里现在有库存的医疗品，点一行或按数字键 1-9 立刻开始用药，
## 用药读条与药效完全交给 Player.use_medical 处理，这里只是快捷入口。
## 心脏起搏器不在这里：它只能在倒地时按 F 自救。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

## 不列进快捷菜单的医疗品（起搏器有独立的倒地自救流程）。
const EXCLUDED := ["defibrillator"]

var _is_open := false
var _root: Control
var _list: VBoxContainer
var _hint: Label
## 当前列表的 id 顺序，数字键按这个下标取。
var _rows: Array[String] = []


func _ready() -> void:
	layer = 69
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build()


func is_open() -> bool:
	return _is_open


func can_open() -> bool:
	var player := _player()
	return player != null and player.is_alive() \
		and not GameState.deploying and not GameState.cheat_mode \
		and not get_tree().paused


# ================================================================ 输入

func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	var code := key_event.physical_keycode
	if _is_open:
		if key_event.is_action_pressed("medical_menu") \
				or key_event.is_action_pressed("pause"):
			close()
			get_viewport().set_input_as_handled()
			return
		# 数字键直接用药：1-9 对应列表从上到下的顺序。
		if code >= KEY_1 and code <= KEY_9:
			var index := int(code - KEY_1)
			if index >= 0 and index < _rows.size():
				_use(_rows[index])
				get_viewport().set_input_as_handled()
		return
	if key_event.is_action_pressed("medical_menu") and can_open():
		open()
		get_viewport().set_input_as_handled()


## 读取医疗菜单动作当前键名：玩家在暂停菜单改键后，界面提示跟着变。
func _key_text() -> String:
	for ev in InputMap.action_get_events("medical_menu"):
		if ev is InputEventKey:
			var key := ev as InputEventKey
			var code: int = key.physical_keycode
			if code == 0:
				code = key.keycode
			if code != 0:
				var text := OS.get_keycode_string(code)
				return "Esc" if text == "Escape" else text
	return "H"


func _process(_delta: float) -> void:
	if not _is_open:
		return
	# 打开背包、角色倒地或阵亡时自动收起，避免两层界面叠在一起。
	var player := _player()
	if player == null or not player.is_alive():
		close()
		return
	if InventoryUI != null and InventoryUI.visible:
		close()


# ================================================================ 开关

func open() -> void:
	var player := _player()
	if player == null:
		return
	# 和背包互斥：两层面板都吃鼠标，同时开会互相挡。
	if InventoryUI != null and InventoryUI.visible:
		InventoryUI.close()
	_is_open = true
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_hint.text = ""
	_refresh()


func close() -> void:
	_is_open = false
	visible = false
	var player := _player()
	if player != null and player.is_alive():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _player() -> Player:
	return get_tree().get_first_node_in_group("player") as Player


# ================================================================ 构建

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.theme = TacticalUIScript.get_theme()
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = TacticalUIScript.BG_DIM
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE, TacticalUIScript.BORDER,
				0, 1, 22, 18))
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.custom_minimum_size = Vector2(560, 0)
	panel.add_child(box)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	box.add_child(head)
	var title := Label.new()
	title.text = "医疗物资"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	var close_hint := Label.new()
	close_hint.text = "%s / ESC 关闭" % _key_text()
	close_hint.add_theme_font_size_override("font_size", 11)
	close_hint.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	close_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(close_hint)

	box.add_child(TacticalUIScript.hline(TacticalUIScript.ACCENT_DIM))

	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	box.add_child(_list)

	_hint = Label.new()
	_hint.text = ""
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	box.add_child(_hint)

	var footer := Label.new()
	footer.text = "数字键 1-9 或点击使用 · 用药期间不能冲刺、移速下降"
	footer.add_theme_font_size_override("font_size", 11)
	footer.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	box.add_child(footer)


# ================================================================ 列表

func _refresh() -> void:
	for child in _list.get_children():
		_list.remove_child(child)
		child.queue_free()
	_rows.clear()

	for raw_id in GameState.MEDICAL_IDS:
		var id := String(raw_id)
		if id in EXCLUDED:
			continue
		var count := GameState.item_count(id)
		if count <= 0:
			continue
		var item := Items.consumable(id)
		if item.is_empty():
			continue
		_rows.append(id)
		_list.add_child(_make_row(_rows.size(), id, item, count))

	if _rows.is_empty():
		var empty := Label.new()
		empty.text = "背包里没有医疗物资"
		empty.add_theme_font_size_override("font_size", 13)
		empty.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
		_list.add_child(empty)


## 一行 = 序号 + 名字 + 余量 + 效果摘要。整行是按钮，点哪都能用。
func _make_row(index: int, id: String, item: Dictionary, count: int) -> Button:
	var btn := Button.new()
	btn.text = "%d　%s　×%d　　　%s" % [
		index, String(item.get("name", id)), count, _effect_text(item)]
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size = Vector2(560, 36)
	btn.add_theme_font_size_override("font_size", 13)
	btn.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	btn.add_theme_color_override("font_hover_color",
		TacticalUIScript.ACCENT_HOVER)
	btn.add_theme_stylebox_override("normal",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE_CARD,
				TacticalUIScript.BORDER_SUBTLE, 0, 1, 12, 8))
	btn.add_theme_stylebox_override("hover",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE_HOVER,
				TacticalUIScript.BORDER, 0, 1, 12, 8))
	btn.add_theme_stylebox_override("pressed",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE_PRESSED,
				TacticalUIScript.ACCENT, 0, 1, 12, 8))
	btn.pressed.connect(_use.bind(id))
	return btn


## 把数据表里的效果字段拼成一行短说明，和背包/图鉴用的是同一套字段。
func _effect_text(item: Dictionary) -> String:
	var parts: Array[String] = []
	if item.has("heal"):
		parts.append("+%d 生命" % int(item["heal"]))
	if bool(item.get("stop_bleed", false)):
		parts.append("止血")
	if bool(item.get("fix_fracture", false)):
		parts.append("固定骨折")
	if bool(item.get("stop_pain", false)):
		parts.append("止痛")
	if bool(item.get("pain_block", false)):
		parts.append("镇痛 %.0f 秒" % float(item["pain_block"]))
	if item.has("stamina"):
		parts.append("+%d 体力" % int(item["stamina"]))
	if item.has("blood"):
		parts.append("补血")
	if bool(item.get("adrenaline", false)):
		parts.append("短时加速")
	if item.has("use_time"):
		parts.append("%.1f 秒" % float(item["use_time"]))
	return " · ".join(parts)


func _use(id: String) -> void:
	var player := _player()
	if player == null:
		return
	if player.use_medical(id):
		# 关掉菜单才能看到 HUD 底部的读条；读条本身在 Player 里继续推进。
		close()
		return
	_hint.text = "现在不能用 %s（倒地、正在用药或已用完）" % \
			String(Items.consumable(id).get("name", id))
