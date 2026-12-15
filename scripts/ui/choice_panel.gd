extends CanvasLayer

## Boss 战的选择面板：一屏两三张卡，点一下把 id 交回给调用方。
## 只负责「暂停 + 选项 + 回调」，选完干什么、剧情怎么写都不在这里。
## 视觉壳与生涯结算面板同一套：BG_DIM 遮罩 + 居中 SURFACE 卡片 + 1px 描边。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

## 卡片宽度：标题与条目共用同一条文字宽，避免每行各写一个数。
const CARD_W := 460
const TEXT_W := 420

var _root: Control
var _card: PanelContainer
var _body: VBoxContainer
var _on_pick: Callable = Callable()
var _prev_paused: bool = false
var _prev_mouse_mode: int = Input.MOUSE_MODE_VISIBLE
var _closed: bool = false


## 打开面板并锁住世界。items 每项 {id, label, detail, enabled}；
## 选中后先收面板再回调 on_pick(id)，回调里可以直接开下一屏或换场景。
func show_choices(title: String, subtitle: String, items: Array[Dictionary],
		on_pick: Callable) -> void:
	# 已经开着就别叠第二层：下面的按钮永远点不到，暂停状态也会被覆盖。
	if _root != null:
		return
	if items.is_empty():
		return
	_closed = false
	_on_pick = on_pick
	layer = 120
	# 面板自己必须在暂停中继续跑，否则打开后就再也点不动了。
	process_mode = Node.PROCESS_MODE_ALWAYS
	var tree := get_tree()
	if tree != null:
		_prev_paused = tree.paused
		tree.paused = true
	_prev_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_build(title, subtitle, items)


## 外部取消：不回调，只恢复暂停并收掉面板（例如战斗被打断、剧情跳过）。
func close() -> void:
	if _closed:
		return
	_closed = true
	_on_pick = Callable()
	if is_inside_tree():
		Input.mouse_mode = _prev_mouse_mode
		var tree := get_tree()
		if tree != null:
			# 只还原「自己关掉的那一次暂停」：暂停菜单本来就开着的话保持暂停。
			tree.paused = _prev_paused
	queue_free()


func _build(title: String, subtitle: String, items: Array[Dictionary]) -> void:
	_root = Control.new()
	_root.name = "ChoicePanelRoot"
	_root.theme = TacticalUIScript.get_theme()
	# STOP：模态面板，点空白处不能穿透到下面的世界与 HUD。
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_root)

	var scrim := ColorRect.new()
	scrim.color = TacticalUIScript.BG_DIM
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(scrim)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	_card = PanelContainer.new()
	_card.custom_minimum_size = Vector2(CARD_W, 0)
	_card.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE, TacticalUIScript.BORDER))
	center.add_child(_card)

	_body = VBoxContainer.new()
	_body.add_theme_constant_override("separation", TacticalUIScript.GAP_S)
	_card.add_child(_body)

	var head := Label.new()
	head.text = title
	head.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	head.custom_minimum_size = Vector2(TEXT_W, 0)
	head.add_theme_font_size_override("font_size", TacticalUIScript.FONT_TITLE)
	head.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_body.add_child(head)

	if subtitle != "":
		var sub := Label.new()
		sub.text = subtitle
		sub.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		sub.custom_minimum_size = Vector2(TEXT_W, 0)
		sub.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
		sub.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
		_body.add_child(sub)

	_body.add_child(TacticalUIScript.hline())

	var first: Button = null
	for item in items:
		var btn := _make_entry(item)
		if btn == null:
			continue
		if first == null and not btn.disabled:
			first = btn
	if first != null:
		first.grab_focus()


## 一条选项：按钮只放 label，detail 走下面一行小字（禁用时的原因也在这里说清）。
func _make_entry(item: Dictionary) -> Button:
	var id := String(item.get("id", ""))
	if id == "":
		return null
	var label_text := String(item.get("label", id))
	var detail_text := String(item.get("detail", ""))
	var enabled := bool(item.get("enabled", true))

	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	_body.add_child(row)

	var btn := Button.new()
	btn.text = label_text
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size = Vector2(TEXT_W, TacticalUIScript.BTN_H)
	btn.disabled = not enabled
	# 选中描边留给「当前项」，多选面板没有默认项，一律按未选中画。
	TacticalUIScript.style_choice_button(btn, false)
	if enabled:
		btn.pressed.connect(_pick.bind(id))
	row.add_child(btn)

	if detail_text != "":
		var detail := Label.new()
		detail.text = detail_text
		detail.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		detail.custom_minimum_size = Vector2(TEXT_W, 0)
		detail.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		detail.add_theme_color_override("font_color",
			TacticalUIScript.TEXT_DIM if enabled else TacticalUIScript.TEXT_DISABLED)
		row.add_child(detail)
	return btn


func _pick(id: String) -> void:
	if _closed:
		return
	# 先收面板（恢复暂停）再回调：回调里可能立刻再开一屏或换场景。
	var cb := _on_pick
	close()
	if cb.is_valid():
		cb.call(id)


func _unhandled_input(event: InputEvent) -> void:
	if _closed or _root == null:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		close()
