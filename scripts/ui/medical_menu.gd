extends CanvasLayer

## 医疗快捷菜单（H 键）——转轮式。
##
## 作为 autoload 常驻，和背包（TAB）一样不暂停游戏：补药的那几秒敌人仍在逼近。
## 打开后屏幕中央是一圈半透明轮盘，背包里现在有库存的医疗品按扇区排开，
## 鼠标扫到哪个扇区就高亮哪个，点一下立刻开始用药；数字键 1-9 仍然可用。
## 用药读条与药效完全交给 Player.use_medical 处理，这里只是快捷入口。
## 心脏起搏器不在这里：它只能在倒地时按 F 自救。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

## 不列进快捷菜单的医疗品（起搏器有独立的倒地自救流程）。
const EXCLUDED := ["defibrillator"]

## 轮盘几何：整块 560x560，扇区从内圈 84 伸到外圈 244，文字摆在半径 168 上。
const WHEEL_SIZE := 560.0
const OUTER_R := 244.0
const INNER_R := 84.0
const LABEL_R := 168.0
const LABEL_W := 200.0
const LABEL_H := 40.0

var _is_open := false
var _root: Control
var _wheel: Control
var _hint: Label
var _labels: Array[Label] = []
## 当前列表的 id 顺序，数字键按这个下标取。
var _rows: Array[String] = []
## 鼠标所在的扇区下标，-1 = 没指向任何扇区。
var _hover := -1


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
	_hover = -1
	_refresh()


func close() -> void:
	_is_open = false
	visible = false
	_hover = -1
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

	# 只压一层很淡的暗色：轮盘本身才是主体，底下的战场要能看见。
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.32)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	_wheel = Control.new()
	_wheel.custom_minimum_size = Vector2(WHEEL_SIZE, WHEEL_SIZE)
	_wheel.size = Vector2(WHEEL_SIZE, WHEEL_SIZE)
	_wheel.mouse_filter = Control.MOUSE_FILTER_STOP
	_wheel.draw.connect(_draw_wheel)
	_wheel.gui_input.connect(_on_wheel_input)
	_wheel.mouse_exited.connect(_on_wheel_exit)
	center.add_child(_wheel)

	# 失败提示（例如已经用完 / 正在用药）。正常打开时是空的，不算说明文字。
	_hint = Label.new()
	_hint.text = ""
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", TacticalUIScript.DANGER)
	_hint.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	_hint.offset_left = 0.0
	_hint.offset_right = 0.0
	_hint.offset_top = -160.0
	_hint.offset_bottom = -120.0
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_hint)


# ================================================================ 轮盘绘制

func _draw_wheel() -> void:
	if _wheel == null:
		return
	var c := Vector2(WHEEL_SIZE, WHEEL_SIZE) * 0.5
	var n := _rows.size()

	# 外圈底：半透明，战场要能透出来，但暗到文字仍清楚。
	_wheel.draw_circle(c, OUTER_R + 14.0, Color(0.02, 0.03, 0.04, 0.34))
	_wheel.draw_arc(c, OUTER_R + 14.0, 0.0, TAU, 96,
			Color(TacticalUIScript.BORDER.r, TacticalUIScript.BORDER.g,
					TacticalUIScript.BORDER.b, 0.55), 1.0, true)

	if n > 0:
		var step := TAU / float(n)
		for i in n:
			var a0 := -PI * 0.5 + step * float(i)
			# 每个扇区自己铺一层底，隔一个稍亮一点，扇区边界才分得开。
			# 往亮里做而不是往暗里做：底下的战场本来就黑，暗底铺上去等于看不见。
			var plate_alpha := 0.40 if i % 2 == 0 else 0.30
			_wheel.draw_colored_polygon(_sector(c, a0, a0 + step),
					Color(0.13, 0.15, 0.18, plate_alpha))
			if i == _hover:
				_wheel.draw_colored_polygon(_sector(c, a0, a0 + step),
						Color(TacticalUIScript.ACCENT.r, TacticalUIScript.ACCENT.g,
								TacticalUIScript.ACCENT.b, 0.28))
				_wheel.draw_arc(c, OUTER_R - 1.5, a0, a0 + step, 28,
						Color(TacticalUIScript.ACCENT.r, TacticalUIScript.ACCENT.g,
								TacticalUIScript.ACCENT.b, 0.95), 2.0, true)
			var dir := Vector2(cos(a0), sin(a0))
			_wheel.draw_line(c + dir * INNER_R, c + dir * OUTER_R,
					Color(TacticalUIScript.BORDER.r, TacticalUIScript.BORDER.g,
							TacticalUIScript.BORDER.b, 0.6), 1.0, true)
		_wheel.draw_arc(c, OUTER_R, 0.0, TAU, 96,
				Color(TacticalUIScript.BORDER.r, TacticalUIScript.BORDER.g,
						TacticalUIScript.BORDER.b, 0.7), 1.0, true)

	# 内圈：也半透明，中心留空不写字。
	_wheel.draw_circle(c, INNER_R, Color(0.10, 0.12, 0.15, 0.55))
	_wheel.draw_arc(c, INNER_R, 0.0, TAU, 64,
			Color(TacticalUIScript.ACCENT_DIM.r, TacticalUIScript.ACCENT_DIM.g,
					TacticalUIScript.ACCENT_DIM.b, 0.8), 1.0, true)


## 一个扇区的多边形：先沿内圈画弧，再沿外圈倒着回来。
func _sector(c: Vector2, a0: float, a1: float) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var steps := 16
	for i in steps + 1:
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(c + Vector2(cos(a), sin(a)) * INNER_R)
	for i in range(steps, -1, -1):
		var a := lerpf(a0, a1, float(i) / float(steps))
		pts.append(c + Vector2(cos(a), sin(a)) * OUTER_R)
	return pts


# ================================================================ 指针

func _on_wheel_input(event: InputEvent) -> void:
	if not (event is InputEventMouse):
		return
	var mouse := event as InputEventMouse
	_hover = _index_at(mouse.position)
	for i in _labels.size():
		_labels[i].add_theme_color_override("font_color",
				TacticalUIScript.ACCENT if i == _hover else TacticalUIScript.TEXT_PRIMARY)
	_wheel.queue_redraw()
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.pressed and button.button_index == MOUSE_BUTTON_LEFT:
			if _hover >= 0 and _hover < _rows.size():
				_use(_rows[_hover])


func _on_wheel_exit() -> void:
	if _hover == -1:
		return
	_hover = -1
	for label in _labels:
		label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_wheel.queue_redraw()


## 指针在哪个扇区：按角度切，半径范围之外一律算没指着。
func _index_at(local: Vector2) -> int:
	var n := _rows.size()
	if n <= 0:
		return -1
	var c := Vector2(WHEEL_SIZE, WHEEL_SIZE) * 0.5
	var offset := local - c
	var dist := offset.length()
	if dist < INNER_R * 0.6 or dist > OUTER_R + 14.0:
		return -1
	var ang := atan2(offset.y, offset.x) + PI * 0.5
	if ang < 0.0:
		ang += TAU
	return int(ang / (TAU / float(n))) % n


# ================================================================ 列表

func _refresh() -> void:
	for label in _labels:
		_wheel.remove_child(label)
		label.queue_free()
	_labels.clear()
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
		_labels.append(_make_label(_rows.size(), id, item, count))

	_layout_labels()
	_wheel.queue_redraw()


## 一项 = 一句「序号 名字 ×余量」，摆在扇区正中间那圈上。
func _make_label(index: int, id: String, item: Dictionary, count: int) -> Label:
	var label := Label.new()
	label.text = "%d　%s ×%d" % [index, String(item.get("name", id)), count]
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.size = Vector2(LABEL_W, LABEL_H)
	_wheel.add_child(label)
	return label


func _layout_labels() -> void:
	var n := _labels.size()
	if n <= 0:
		return
	var c := Vector2(WHEEL_SIZE, WHEEL_SIZE) * 0.5
	var step := TAU / float(n)
	for i in n:
		# 单个医疗品就摆在正上方，不然摆到正下方会挡住准星。
		var angle := -PI * 0.5 if n == 1 else -PI * 0.5 + step * (float(i) + 0.5)
		var pos := c + Vector2(cos(angle), sin(angle)) * LABEL_R
		_labels[i].position = pos - Vector2(LABEL_W, LABEL_H) * 0.5


func _use(id: String) -> void:
	var player := _player()
	if player == null:
		return
	if player.use_medical(id):
		# 关掉菜单才能看到 HUD 底部的读条；读条本身在 Player 里继续推进。
		close()
		return
	_hint.text = "现在不能用 %s" % String(Items.consumable(id).get("name", id))
