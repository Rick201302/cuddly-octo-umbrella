extends CanvasLayer

## 进入对局时的过渡遮罩。
##
## 从点下「部署」到战场可操作之间，main.tscn 要建一整张地图、摆敌人、
## 烘焙导航、再提交首帧渲染，粗算 7～8 秒。这些全发生在主线程上，
## 没有遮罩的话玩家看到的是大厅画面直接冻住好几秒，像卡死。
##
## 所以 main._ready 第一件事就是挂上它、画出一帧，再把重活放到后面做；
## 建图分帧推进期间进度条会动，首帧编译完之后才淡出。
## 这样同样的耗时，观感从「卡住」变成「在加载」。

const COVER := "res://assets/ui/cover.png"

var _root: Control
var _bar: ProgressBar
var _status: Label
var _hint: Label


func _ready() -> void:
	layer = 128
	process_mode = Node.PROCESS_MODE_ALWAYS

	var root := Control.new()
	_root = root
	root.name = "Root"
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var bg := TextureRect.new()
	bg.texture = load(COVER)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bg)

	var scrim := ColorRect.new()
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.color = Color(0.02, 0.025, 0.03, 0.74)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(scrim)

	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	box.offset_left = -260
	box.offset_right = 260
	box.offset_top = -170
	box.offset_bottom = -60
	box.add_theme_constant_override("separation", 10)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(box)

	var title := Label.new()
	title.text = "TACTICAL STRIKE"
	title.add_theme_font_size_override("font_size", 20)
	title.add_theme_color_override("font_color", Color(0.92, 0.9, 0.84))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	_status = Label.new()
	_status.text = "正在部署战场…"
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.74, 0.76, 0.74))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_status)

	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.value = 0.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 8)
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var trough := StyleBoxFlat.new()
	trough.bg_color = Color(1, 1, 1, 0.16)
	trough.set_corner_radius_all(4)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.96, 0.71, 0.24, 0.95)
	fill.set_corner_radius_all(4)
	_bar.add_theme_stylebox_override("background", trough)
	_bar.add_theme_stylebox_override("fill", fill)
	box.add_child(_bar)

	_hint = Label.new()
	_hint.text = ""
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", Color(0.6, 0.62, 0.58))
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_hint)


## 建图分帧的进度回调。
func set_progress(ratio: float, text: String) -> void:
	if _bar == null:
		return
	_bar.value = clampf(ratio, 0.0, 1.0)
	if text != "":
		_status.text = text


func set_hint(text: String) -> void:
	if _hint != null:
		_hint.text = text


## 收尾：先让「就绪」露一下脸，再淡出释放。
func finish() -> void:
	if _bar == null:
		queue_free()
		return
	_status.text = "就绪"
	_bar.value = 1.0
	_hint.text = ""
	if DisplayServer.get_name() == "headless":
		queue_free()
		return
	await get_tree().create_timer(0.35).timeout
	# CanvasLayer 没有 modulate，淡出要作用在它的根 Control 上。
	var tween := create_tween()
	tween.tween_property(_root, "modulate:a", 0.0, 0.22)
	await tween.finished
	queue_free()
