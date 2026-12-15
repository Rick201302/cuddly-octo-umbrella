extends Control

## 主菜单的加载画面：复用启动图 cover.png，挡在菜单前面直到预加载跑完。
## 设计要求（用户）：在这张图的时候如果没加载完，就不能进游戏。
## 所以它是全屏 Control、mouse_filter 吃掉所有点击，菜单在它下面是不可交互的。

const COVER := "res://assets/ui/cover.png"

var _status: Label
var _bar: ProgressBar
var _done := false
## 正在等实景背景建图：这期间别再让阶段进度把状态文字改回去。
var _waiting_live := false


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_ALL
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	# 抢一次键盘焦点：否则回车/空格会打到下面菜单里默认聚焦的按钮上。
	grab_focus()
	Preloader.phase_progress.connect(_on_progress)
	_start()


func _build() -> void:
	var bg := TextureRect.new()
	bg.texture = load(COVER)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bg.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	# 封面本身够暗，压一层薄纱就够；再叠一条从底部往上的黑渐变，
	# 保证状态文字不管压到画面哪块都读得清。
	var scrim := ColorRect.new()
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	scrim.color = Color(0.03, 0.035, 0.04, 0.30)
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(scrim)

	var grad := Gradient.new()
	grad.set_color(0, Color(0.0, 0.0, 0.0, 0.0))
	grad.set_color(1, Color(0.0, 0.0, 0.0, 0.88))
	var grad_tex := GradientTexture2D.new()
	grad_tex.gradient = grad
	grad_tex.fill_from = Vector2(0.5, 0.0)
	grad_tex.fill_to = Vector2(0.5, 1.0)
	var fade := TextureRect.new()
	fade.texture = grad_tex
	fade.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	fade.offset_top = -300
	fade.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	fade.stretch_mode = TextureRect.STRETCH_SCALE
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(fade)

	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	box.offset_left = -260
	box.offset_right = 260
	box.offset_top = -150
	box.offset_bottom = -46
	box.add_theme_constant_override("separation", 10)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(box)

	var title := Label.new()
	title.text = "TACTICAL STRIKE"
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", Color(0.92, 0.9, 0.84))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	_status = Label.new()
	_status.text = "正在准备战场…"
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", Color(0.72, 0.74, 0.72))
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_status)

	_bar = ProgressBar.new()
	_bar.min_value = 0.0
	_bar.max_value = 1.0
	_bar.value = 0.0
	_bar.show_percentage = false
	_bar.custom_minimum_size = Vector2(0, 8)
	_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 默认主题的进度条在深色封面上几乎看不见，这里给一条明确的底槽 + 琥珀色填充。
	var trough := StyleBoxFlat.new()
	trough.bg_color = Color(1, 1, 1, 0.16)
	trough.set_corner_radius_all(4)
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color(0.96, 0.71, 0.24, 0.95)
	fill.set_corner_radius_all(4)
	_bar.add_theme_stylebox_override("background", trough)
	_bar.add_theme_stylebox_override("fill", fill)
	box.add_child(_bar)


func _start() -> void:
	await Preloader.run_phase_one()
	await _wait_live_backdrop()
	_done = true
	_status.text = "就绪"
	_bar.value = 1.0
	# 留半秒让"就绪"被看见，再淡出；直接消失会显得像闪了一下。
	await get_tree().create_timer(0.45).timeout
	var tween := create_tween()
	tween.tween_property(self, "modulate:a", 0.0, 0.25)
	await tween.finished
	queue_free()


## 菜单后面那张实景背景（真跑一局的小世界）也在这里建完再放行。
## 它是大厅里最慢的一步：建图会卡主线程两三秒。原来等遮罩消失后才建，
## 玩家会先看到一张空矢量图、几秒后实景才淡入；现在这团时间同样被启动图盖住，
## 遮罩撤掉的第一帧就是跑起来的实景。设置里关掉实景背景则不等待。
func _wait_live_backdrop() -> void:
	if not GameState.lobby_live_bg:
		return
	var node: Node = null
	# 菜单是在遮罩挂上一帧之后才建的，LiveBackdrop 还没进树，先等它出现。
	for i in 240:
		node = get_tree().root.find_child("LiveBackdrop", true, false)
		if node != null:
			break
		await get_tree().process_frame
	if node == null or node.get("world_ready_emitted") == null:
		return
	_waiting_live = true
	_status.text = "正在布置实景背景…"
	_bar.value = 0.97
	# 先把这句话画到屏幕上，再去让主线程建图（建图期间画面不会重绘）。
	await RenderingServer.frame_post_draw
	var deadline := Time.get_ticks_msec() + 30000
	while Time.get_ticks_msec() < deadline:
		if not is_instance_valid(node) or bool(node.get("world_ready_emitted")):
			break
		await get_tree().process_frame
	_waiting_live = false


func _on_progress(_phase: int, ratio: float, text: String) -> void:
	if _done or _waiting_live:
		return
	_bar.value = clampf(ratio, 0.0, 1.0)
	# 0% 的那一两秒里保持"正在准备战场…"，免得像卡死了。
	if text != "" and ratio > 0.01:
		_status.text = text


## 吃掉落在这个画面上的点击/按键，防止菜单被"隔着"操作。
func _gui_input(event: InputEvent) -> void:
	accept_event()
