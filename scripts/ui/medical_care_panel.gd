extends CanvasLayer

## 基地医疗室：撤离时带回来的黑肢/骨折在这里花钱治好。
## 按快节奏设计：点一下当场治好，不读条、不占出击时间；没钱可以选免费，代价是占掉一个账单周期。

signal closed

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const MedicalCareScript := preload("res://scripts/game/medical_care.gd")

var _open := false
var _player: Node
var _root: Control
var _list: VBoxContainer
var _cash: Label
var _hint: Label


func setup(player_ref: Node) -> void:
	_player = player_ref


func _ready() -> void:
	layer = 131
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build()


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.025, 0.03, 0.72)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(560, 0)
	TacticalUIScript.style_card(panel)
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)

	var title := Label.new()
	title.text = "医疗室"
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_LG)
	title.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	box.add_child(title)

	_cash = Label.new()
	_cash.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	box.add_child(_cash)

	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	box.add_child(_list)

	_hint = Label.new()
	_hint.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	_hint.add_theme_color_override("font_color", Color(0.72, 0.75, 0.78))
	box.add_child(_hint)


func is_open() -> bool:
	return _open


func open(_path := "") -> void:
	if _open:
		return
	_open = true
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _player != null:
		_player.set("weapons_locked", true)
	_refresh()


func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if _player != null:
		_player.set("weapons_locked", false)
	closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	# F 键在基地里同时是「使用」键：不吞掉的话按下开窗的那一下立刻又关掉。
	if _open and event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_ESCAPE:
			close()
			get_viewport().set_input_as_handled()


func _refresh() -> void:
	for child in _list.get_children():
		child.queue_free()
	var cash := int(GameState.credits)
	_cash.text = "现金 $%d    医疗险额度 $%d" % [cash, GameState.career_medical_cover()]
	var injuries: Array = GameState.career_injuries()
	if injuries.is_empty():
		var ok := Label.new()
		ok.text = "身上没有遗留战伤。"
		ok.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
		_list.add_child(ok)
	else:
		for i in injuries.size():
			_list.add_child(_row(i, injuries[i], cash))
	_hint.text = "免费处理会占掉一个账单周期。ESC 离开。"


func _row(index: int, inj: Dictionary, cash: int) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var name_label := Label.new()
	name_label.text = MedicalCareScript.label(inj)
	name_label.custom_minimum_size = Vector2(150, 0)
	name_label.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	row.add_child(name_label)

	var price := MedicalCareScript.price_of(inj)
	var treat := Button.new()
	treat.text = "治疗 $%d" % price
	treat.custom_minimum_size = Vector2(130, 34)
	treat.disabled = cash < price
	TacticalUIScript.style_choice_button(treat, false)
	treat.pressed.connect(_on_treat.bind(index, false))
	row.add_child(treat)

	var free := Button.new()
	free.text = "免费（占周期）"
	free.custom_minimum_size = Vector2(150, 34)
	TacticalUIScript.style_choice_button(free, false)
	free.pressed.connect(_on_treat.bind(index, true))
	row.add_child(free)
	return row


func _on_treat(index: int, free_treatment: bool) -> void:
	var result: Dictionary = GameState.career_treat_injury(index, free_treatment)
	if not bool(result.get("ok", false)):
		_hint.text = "钱不够：治疗 %s 需要 $%d。" % ["这条伤", int(result.get("price", 0))]
		return
	if bool(result.get("periods", 0) > 0):
		_hint.text = "免费处理完成，账单周期提前一轮。"
	elif int(result.get("covered", 0)) > 0:
		_hint.text = "治疗完成，医疗险报了 $%d。" % int(result.get("covered", 0))
	else:
		_hint.text = "治疗完成。"
	_refresh()
