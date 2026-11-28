class_name TerminalView
extends Control

## 终端表现层：字符网格、输出缓冲、块状光标、命令历史。
## 只负责「显示」和「输入」，所有判定交给 BreachCore。
## 用 preload 常量而不是全局类名：整块复制进别的项目时不需要类缓存。

const BreachCoreScript := preload("res://addons/darkport/core/breach_core/breach_core.gd")

const COLOR_TEXT := "#c8c8c8"
const COLOR_PROMPT := "#4af626"
const COLOR_DIM := "#5a5a5a"
const COLOR_ERROR := "#ff3b3b"
const BLINK_CYCLE := 1.1
const BLINK_ON := 0.62

@export var font_size: int = 18
@export var line_spacing: float = 1.18
## 关卡数据；留空则用 core 内置的 sandbox 环境。
@export var level_path: String = ""

var _core
var _font: SystemFont
var _char_w: float = 10.0
var _line_h: float = 21.0
var _cols: int = 100
var _rows: int = 30
var _blink_t: float = 0.0
var _caret_on: bool = true
var _history: PackedStringArray = PackedStringArray()
var _hist_idx: int = 0

@onready var _output: RichTextLabel = $Output
@onready var _input_line: LineEdit = $Input
@onready var _prompt_label: Label = $Prompt
@onready var _caret: ColorRect = $Caret


func _ready() -> void:
	_core = BreachCoreScript.new(_load_level())
	_font = SystemFont.new()
	_font.font_names = PackedStringArray(["Consolas", "Cascadia Mono", "Courier New"])

	_measure()
	_setup_style()
	_relayout()
	call_deferred("_relayout")

	resized.connect(_relayout)
	_input_line.text_submitted.connect(_on_submit)
	_input_line.gui_input.connect(_on_input_gui)

	_banner()
	_update_prompt()
	_input_line.grab_focus()


func _process(delta: float) -> void:
	_blink_t += delta
	var on := fmod(_blink_t, BLINK_CYCLE) < BLINK_ON
	if on != _caret_on:
		_caret_on = on
		_caret.visible = on
	if _input_line.has_focus():
		_update_caret()


# --- 对外（宿主游戏 / 自检用）--------------------------------------------

func grab_terminal_focus() -> void:
	_input_line.grab_focus()


## 等效于玩家敲一行并回车，返回规则层输出。表现层会一并刷新。
func submit_line(text: String) -> PackedStringArray:
	return _on_submit(text)


func _load_level() -> Dictionary:
	if level_path == "" or not FileAccess.file_exists(level_path):
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(level_path))
	return parsed if parsed is Dictionary else {}


## 换关卡：重建规则层并清屏（宿主游戏一台机柜对应一关时用）。
func load_level(path: String) -> void:
	level_path = path
	_core = BreachCoreScript.new(_load_level())
	if _output != null:
		_output.clear()
		_banner()
		_update_prompt()


# --- 布局 ---------------------------------------------------------------

func _measure() -> void:
	var probe := _font.get_char_size("M".unicode_at(0), font_size)
	# headless 下没有字体渲染，取不到宽度时按等宽经验值兜底
	_char_w = probe.x if probe.x > 0.0 else float(font_size) * 0.6
	var h := _font.get_height(font_size)
	_line_h = (h if h > 0.0 else float(font_size) * 1.2) * line_spacing


func _relayout() -> void:
	var vp := size
	if vp.x <= 0.0 or vp.y <= 0.0:
		return
	_cols = maxi(20, int(vp.x / _char_w))
	_rows = maxi(4, int(vp.y / _line_h))
	_core.set_term_cols(_cols)

	var pad := _char_w * 0.6
	var input_top := _line_h * float(_rows - 1)

	_output.position = Vector2(pad, pad)
	_output.size = Vector2(vp.x - pad * 2.0, input_top - pad)
	_update_prompt()


func _update_prompt() -> void:
	_prompt_label.text = _core.prompt()
	var pw := _font.get_string_size(
		_prompt_label.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
	).x

	var pad := _char_w * 0.6
	var input_top := _line_h * float(_rows - 1)

	_prompt_label.position = Vector2(pad, input_top)
	_prompt_label.size = Vector2(pw + _char_w, _line_h)
	_input_line.position = Vector2(pad + pw, input_top)
	_input_line.size = Vector2(maxf(_char_w * 4.0, size.x - pad * 2.0 - pw), _line_h)
	_update_caret()


func _update_caret() -> void:
	var w := _font.get_string_size(
		_input_line.text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
	).x
	var x := _input_line.position.x + w
	var max_x := _input_line.position.x + _input_line.size.x - _char_w
	_caret.position = Vector2(minf(x, max_x), _input_line.position.y)
	_caret.size = Vector2(_char_w, _line_h)


# --- 外观 ---------------------------------------------------------------

func _setup_style() -> void:
	var h := _font.get_height(font_size)
	var sep := maxi(0, int(round(_line_h - h)))

	_output.add_theme_font_override("normal_font", _font)
	_output.add_theme_font_override("bold_font", _font)
	_output.add_theme_font_override("mono_font", _font)
	_output.add_theme_font_size_override("normal_font_size", font_size)
	_output.add_theme_font_size_override("bold_font_size", font_size)
	_output.add_theme_font_size_override("mono_font_size", font_size)
	_output.add_theme_constant_override("line_separation", sep)

	_input_line.add_theme_font_override("font", _font)
	_input_line.add_theme_font_size_override("font_size", font_size)
	_input_line.add_theme_color_override("font_color", Color(COLOR_TEXT))
	# 隐藏 LineEdit 自带竖线光标，改用自绘方块
	_input_line.add_theme_color_override("caret_color", Color(0, 0, 0, 0))
	var blank := StyleBoxEmpty.new()
	_input_line.add_theme_stylebox_override("normal", blank)
	_input_line.add_theme_stylebox_override("focus", blank)

	_prompt_label.add_theme_font_override("font", _font)
	_prompt_label.add_theme_font_size_override("font_size", font_size)
	_prompt_label.add_theme_color_override("font_color", Color(COLOR_PROMPT))
	_prompt_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	_caret.color = Color(COLOR_TEXT)


# --- 输出 ---------------------------------------------------------------

func _banner() -> void:
	_append("Darkport shell (tty1)", COLOR_DIM)
	_append("", COLOR_DIM)
	_append("输入 help 查看可用命令。", COLOR_DIM)
	_append("", COLOR_DIM)


func _append(text: String, color: String = COLOR_TEXT) -> void:
	_output.append_text("[color=%s]%s[/color]\n" % [color, _escape(text)])
	_output.scroll_to_line(maxi(0, _output.get_line_count() - 1))


func _append_inline(text: String, color: String) -> void:
	_output.append_text("[color=%s]%s[/color]" % [color, _escape(text)])


func _escape(text: String) -> String:
	return text.replace("[", "[lb]")


# --- 输入 ---------------------------------------------------------------

func _on_submit(text: String) -> PackedStringArray:
	if _core == null:
		return PackedStringArray()
	if text != "":
		_history.append(text)
	_hist_idx = _history.size()

	_append_inline(_core.prompt(), COLOR_PROMPT)
	_append_inline(text, COLOR_TEXT)
	_output.append_text("\n")
	_input_line.clear()

	var res: Dictionary = _core.execute(text)
	if str(res.get("action", "")) == "clear":
		_output.clear()
	var lines: PackedStringArray = res.get("lines", PackedStringArray())
	for line in lines:
		var s := str(line)
		var color := COLOR_ERROR if s.begins_with("bash:") else COLOR_TEXT
		_append(s, color)

	_update_prompt()
	return lines


func _on_input_gui(event: InputEvent) -> void:
	if not (event is InputEventKey) or not event.pressed:
		return
	var key := (event as InputEventKey).keycode
	if key == KEY_UP:
		_hist_idx = maxi(0, _hist_idx - 1)
		_recall()
		accept_event()
	elif key == KEY_DOWN:
		_hist_idx = mini(_history.size(), _hist_idx + 1)
		_recall()
		accept_event()


func _recall() -> void:
	if _history.is_empty():
		return
	if _hist_idx >= _history.size():
		_input_line.clear()
	else:
		_input_line.text = _history[_hist_idx]
	_input_line.caret_column = _input_line.text.length()
	_update_caret()
