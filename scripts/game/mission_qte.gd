extends CanvasLayer

## 任务 QTE 小游戏：破坏类"接线"、拆弹类"剪线"。
##
## 设计原则：破坏和拆弹都不能是"按住 F 等进度条自己走完"。
##  - 接线：屏幕上给出 5 个箭头（↑ ← ↓ →），玩家要按同样的方向键按完；
##    按错扣 3 秒并从头再来，总时限 18 秒。做完才起爆。
##  - 剪线：3 根线各绑一个方向键（↑ 红 / ← 蓝 / → 黄），界面直接画出"哪根线配哪个键"，
##    只告诉你该剪哪根颜色，剪错当场失败。
##
## 关键约定：显示什么就按什么。以前面板上写"1=↑"，玩家必须把箭头翻译成数字键，
## 现在按的是方向键本身，屏幕上画的就是键帽。
##
## 由 MissionDirector 创建并 start_*()；结束发 finished(success)。

signal finished(success: bool)

enum Kind { WIRE, CUT }

const WIRE_TIME := 18.0
const CUT_TIME := 25.0
## 接线要按几步。
const WIRE_STEPS := 5

## 接线：四个方向键，显示的字形和要按的键完全一致。
const DIR_GLYPHS := ["↑", "←", "↓", "→"]
const DIR_KEYS := [KEY_UP, KEY_LEFT, KEY_DOWN, KEY_RIGHT]
## 剪线：三根线各绑一个方向键（避开 ↓，三根线只需要三个方向）。
const LINE_LABELS := ["红", "蓝", "黄"]
const LINE_GLYPHS := ["↑", "←", "→"]
const LINE_KEYS := [KEY_UP, KEY_LEFT, KEY_RIGHT]
const LINE_COLORS := [
	Color(1.0, 0.36, 0.32),
	Color(0.42, 0.68, 1.0),
	Color(1.0, 0.86, 0.32),
]

var _kind: int = Kind.WIRE
var _left := 0.0
var _running := false
var _sequence: Array[int] = []
var _progress := 0
var _cut_target := 0

var _panel: PanelContainer
var _title: Label
var _prompt: Label
var _row: HBoxContainer
var _state: Label


func _ready() -> void:
	layer = 60
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	set_process(false)
	_build()


func is_running() -> bool:
	return _running


## 接线：随机生成 5 步方向，18 秒内按完。
func start_wire() -> void:
	_kind = Kind.WIRE
	_left = WIRE_TIME
	_sequence.clear()
	for i in WIRE_STEPS:
		_sequence.append(randi_range(0, 3))
	_progress = 0
	_title.text = "C4 接线"
	_prompt.text = "按顺序按下屏幕上的方向键"
	_rebuild_row()
	_refresh_state()
	_begin()


## 剪线：随机指定一根正确线，25 秒内剪对。
func start_cut() -> void:
	_kind = Kind.CUT
	_left = CUT_TIME
	_cut_target = randi_range(0, 2)
	_title.text = "拆除爆炸物"
	_prompt.text = "剪断 %s 色引线 — 按 %s" % [
		LINE_LABELS[_cut_target], LINE_GLYPHS[_cut_target]]
	_rebuild_row()
	_refresh_state()
	_begin()


func stop() -> void:
	_running = false
	visible = false
	set_process(false)


func _begin() -> void:
	_running = true
	visible = true
	set_process(true)


func _process(delta: float) -> void:
	if not _running:
		return
	_left = maxf(0.0, _left - delta)
	_refresh_state()
	if _left <= 0.0:
		_finish(false)


func _refresh_state() -> void:
	if _kind == Kind.WIRE:
		_state.text = "剩余 %.1f 秒　进度 %d/%d" % [_left, _progress, _sequence.size()]
	else:
		_state.text = "剩余 %.1f 秒" % _left


func _input(event: InputEvent) -> void:
	if not _running:
		return
	if not (event is InputEventKey) or not event.pressed or event.echo:
		return
	var key := (event as InputEventKey).keycode
	if _kind == Kind.WIRE:
		var idx := DIR_KEYS.find(key)
		if idx < 0:
			return
		get_viewport().set_input_as_handled()
		# 按错：扣 3 秒并从头再接（不直接判死，接线本来就该允许重试）。
		if idx != _sequence[_progress]:
			_left = maxf(0.0, _left - 3.0)
			_progress = 0
			_rebuild_row()
			_refresh_state()
			if _left <= 0.0:
				_finish(false)
			return
		_progress += 1
		_rebuild_row()
		_refresh_state()
		if _progress >= _sequence.size():
			_finish(true)
	else:
		var idx2 := LINE_KEYS.find(key)
		if idx2 < 0:
			return
		get_viewport().set_input_as_handled()
		_finish(idx2 == _cut_target)


func _finish(success: bool) -> void:
	_running = false
	visible = false
	set_process(false)
	finished.emit(success)


# ---------------------------------------------------------------- 画面

func _build() -> void:
	_panel = PanelContainer.new()
	_panel.name = "QtePanel"
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.05, 0.05, 0.86)
	style.border_color = Color(0.75, 0.62, 0.25, 0.9)
	style.set_border_width_all(2)
	style.set_corner_radius_all(4)
	_panel.add_theme_stylebox_override("panel", style)
	_panel.set_anchors_preset(Control.PRESET_CENTER)
	_panel.custom_minimum_size = Vector2(460.0, 190.0)
	_panel.offset_left = -230.0
	_panel.offset_right = 230.0
	_panel.offset_top = 90.0
	_panel.offset_bottom = 280.0
	add_child(_panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	_panel.add_child(box)

	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 22)
	_title.add_theme_color_override("font_color", Color(0.95, 0.82, 0.45))
	_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_title)

	_prompt = Label.new()
	_prompt.add_theme_font_size_override("font_size", 16)
	_prompt.add_theme_color_override("font_color", Color(0.86, 0.9, 0.92))
	_prompt.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_prompt)

	_row = HBoxContainer.new()
	_row.add_theme_constant_override("separation", 8)
	_row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(_row)

	_state = Label.new()
	_state.add_theme_font_size_override("font_size", 18)
	_state.add_theme_color_override("font_color", Color(0.55, 1.0, 0.62))
	_state.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_state)


## 把这一局的键盘布局画出来：接线是一排进度键帽，剪线是三根线各配一个键帽。
func _rebuild_row() -> void:
	for child in _row.get_children():
		_row.remove_child(child)
		child.queue_free()
	if _kind == Kind.WIRE:
		for i in _sequence.size():
			var glyph: String = String(DIR_GLYPHS[_sequence[i]])
			var done := i < _progress
			var current := i == _progress
			_row.add_child(_keycap("✓" if done else glyph,
				Color(0.55, 1.0, 0.62) if done else Color(0.95, 0.9, 0.8),
				current, done))
	else:
		for i in LINE_LABELS.size():
			var target := i == _cut_target
			var keycap := _keycap("%s %s" % [LINE_GLYPHS[i], LINE_LABELS[i]],
				LINE_COLORS[i], target, false)
			keycap.tooltip_text = "%s 色引线：按 %s" % [LINE_LABELS[i], LINE_GLYPHS[i]]
			_row.add_child(keycap)


## 一个键帽：高亮的是现在要按的键，完成后变绿并打勾。
func _keycap(text: String, accent: Color, highlight: bool, done: bool) -> PanelContainer:
	var cap := PanelContainer.new()
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.1, 0.11, 0.12, 0.95)
	style.border_color = accent if (highlight or done) else Color(0.42, 0.43, 0.42, 0.9)
	style.set_border_width_all(3 if highlight else 1)
	style.set_corner_radius_all(6)
	cap.add_theme_stylebox_override("panel", style)
	cap.custom_minimum_size = Vector2(56.0, 48.0)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 22)
	label.add_theme_color_override("font_color",
		accent if (highlight or done) else Color(0.86, 0.87, 0.83))
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cap.add_child(label)
	return cap
