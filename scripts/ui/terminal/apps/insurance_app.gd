extends "res://scripts/ui/terminal/terminal_app.gd"

## INS：出战前买本局的保单。每局最多两张，第 10 张主线合同之后才在桌面上出现。
## 选择存在 GameState.insurance_ids，部署台随整备费一起扣，结算时自动理赔。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

var _head: Label
var _list: VBoxContainer


func _build() -> void:
	_head = Label.new()
	_head.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	_head.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	add_child(_head)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_list)

	_refresh()


func _refresh() -> void:
	for c in _list.get_children():
		c.queue_free()
	var quote := GameState.insurance_quote()
	var basis: Dictionary = quote.get("basis", {})
	if not bool(quote.get("unlocked", false)):
		_head.text = "未开放"
		return

	_head.text = "本局保单 %d / %d　｜　合计保费 $%d" % [
		GameState.insurance_ids.size(), int(quote.get("max", 2)),
		int(quote.get("total", 0))]

	var basis_line := Label.new()
	basis_line.text = "押金 $%d　｜　受保物资 $%d　｜　预计佣金 $%d　｜　无理赔折扣 ×%.2f" % [
		int(basis.get("deposit", 0)), int(basis.get("gear_value", 0)),
		int(basis.get("pay", 0)), float(quote.get("streak_mult", 1.0))]
	basis_line.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	basis_line.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	basis_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list.add_child(basis_line)

	for raw in quote.get("items", []):
		_list.add_child(_policy_row(raw))


## 一张保单：左边是名字与条款，右边是保费；选中时按钮换成「已选」。
func _policy_row(raw: Dictionary) -> Control:
	var row := PanelContainer.new()
	row.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE_CARD, TacticalUIScript.BORDER, 0, 1, 14, 10))

	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 12)
	row.add_child(line)

	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 2)
	line.add_child(text)

	var id := String(raw.get("id", ""))
	var selected := bool(raw.get("selected", false))
	var title := Label.new()
	title.text = String(raw.get("name", id))
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	title.add_theme_color_override("font_color",
		TacticalUIScript.ACCENT if selected else TacticalUIScript.TEXT_PRIMARY)
	text.add_child(title)

	var detail := Label.new()
	detail.text = String(raw.get("detail", ""))
	detail.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	detail.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(detail)

	var btn := Button.new()
	btn.custom_minimum_size = Vector2(130, 40)
	btn.text = "已选 · $%d" % int(raw.get("premium", 0)) if selected else "$%d" % int(raw.get("premium", 0))
	btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	if selected:
		TacticalUIScript.style_primary_button(btn)
	else:
		TacticalUIScript.style_choice_button(btn, false)
	btn.pressed.connect(_on_toggle.bind(id))
	line.add_child(btn)
	return row


func _on_toggle(id: String) -> void:
	GameState.insurance_toggle(id)
	_refresh()
