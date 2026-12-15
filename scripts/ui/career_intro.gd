extends CanvasLayer

## 前情提要：新档第一次进主菜单时盖在最上层，读完点「开始」写入存档。
## 只讲灰隼与暗影小队的旧账，不写玩法说明。

signal dismissed

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

const PARAGRAPHS := [
	"两年前，灰隼在边境丢了一整支小队。没有遗骸，没有解释，只有一份被涂黑的交接单。",
	"你在灰隼做后勤的第三年，接到一封只有一行字的调令：名字被划掉，换成了你的。",
	"档案室的白板上只剩一条线索——暗影小队。全黑装备，不挂旗，付得起价钱谁都雇得动。",
	"从今天起，你出外勤。训练场四个科目过关，合同板上就开始派真单子。",
]

var _closed := false


func _ready() -> void:
	layer = 150
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_build()


func _unhandled_input(event: InputEvent) -> void:
	if _closed:
		return
	if event.is_action_pressed("ui_cancel") or event.is_action_pressed("ui_accept"):
		get_viewport().set_input_as_handled()
		dismiss()


func dismiss() -> void:
	if _closed:
		return
	_closed = true
	GameState.career.intro_seen = true
	GameState.career.save()
	dismissed.emit()
	queue_free()


func _build() -> void:
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.94)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(880, 0)
	panel.add_theme_stylebox_override("panel",
			TacticalUIScript.make_box(TacticalUIScript.SURFACE, TacticalUIScript.ACCENT_DIM, 0, 1, 44, 34))
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 16)
	panel.add_child(box)

	var kicker := Label.new()
	kicker.text = "灰隼 · 外勤调令"
	kicker.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	kicker.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	box.add_child(kicker)

	var title := Label.new()
	title.text = "前情提要"
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_TITLE)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	box.add_child(title)

	var rule := ColorRect.new()
	rule.color = TacticalUIScript.ACCENT_DIM
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(rule)

	for text in PARAGRAPHS:
		var para := Label.new()
		para.text = String(text)
		para.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		para.custom_minimum_size = Vector2(792, 0)
		para.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
		para.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
		box.add_child(para)

	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 8)
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(gap)

	var start := Button.new()
	start.text = "开始"
	start.custom_minimum_size = Vector2(200, 46)
	TacticalUIScript.style_primary_button(start)
	start.pressed.connect(dismiss)
	box.add_child(start)
	start.grab_focus()
