extends CanvasLayer

## 演出相机：开场推轨 / 撤离拉远 / Boss 入场（推进 + 名卡 + 震屏）。
##
## 相机运动用 Curve 采样（慢起 → 中段加速 → 收尾减速），注视点再用指数弹簧
## 跟一次，避免轨道转折处镜头「甩头」。播放期间屏蔽玩家输入与物理，结束
## 一定把 current 交还给原来的相机，并发出 finished。
##
## 用法：
##   cinematic.bind_player(player)
##   cinematic.play_intro([Vector3(...), {"pos": Vector3(...), "look": Vector3(...)}])
##   cinematic.play_dialogue(points, ["你终于来了。"], 6.0)
##   await cinematic.finished
##   cinematic.play_outro(enemy_or_position)

signal finished
signal shot_started(kind: String)

## 字幕字号/配色直接取界面主题，避免演出层自己写一套色号。
const UIConstants := preload("res://scripts/ui/tactical_ui.gd")

const BAR_RATIO := 0.11
const INTRO_MIN := 3.0
const INTRO_MAX := 6.0
const OUTRO_MIN := 2.0
const OUTRO_MAX := 3.0
const AIM_SPRING := 9.0
const BAR_SHOW_TIME := 0.35
const BAR_HIDE_TIME := 0.30
## 字幕：底黑边之上的一条横幅，只压黑边不挡演出。
const DIALOGUE_BG := Color(0.0, 0.0, 0.0, 0.55)
const DIALOGUE_WIDTH := 720.0
const DIALOGUE_BAND_H := 120.0
const DIALOGUE_GAP := 16.0
const DIALOGUE_PAD_X := 18
const DIALOGUE_PAD_Y := 10
## Boss 入场：短促有力，默认 2.4 秒，硬性钳制在 1.8~3.2 秒，ESC 可跳过。
const BOSS_INTRO_DEFAULT := 2.4
const BOSS_INTRO_MIN := 1.8
const BOSS_INTRO_MAX := 3.2
const BOSS_SHAKE_STRENGTH := 0.16
const BOSS_SHAKE_DECAY := 8.0

var _camera: Camera3D = null
var _player: Node = null
var _prev_camera: Camera3D = null
var _prev_mouse_mode: int = Input.MOUSE_MODE_VISIBLE
var _playing: bool = false
var _kind: String = ""
var _path: Array[Vector3] = []
var _looks: Array[Vector3] = []
var _duration: float = INTRO_MAX
var _curve: Curve = null
var _tween: Tween = null
var _bars_tween: Tween = null
var _aim: Vector3 = Vector3.ZERO
var _aim_ready: bool = false
var _top_bar: ColorRect = null
var _bottom_bar: ColorRect = null
var _blocker: Control = null
var _dialogue_center: CenterContainer = null
var _line_label: Label = null
var _line_tween: Tween = null
var _player_blocked: bool = false
var _stored_physics: bool = true
var _stored_process: bool = true
var _stored_input: bool = true
var _stored_unhandled: bool = true
var _boss_card: Control = null
var _boss_card_tween: Tween = null
var _boss_title_label: Label = null
var _boss_sub_label: Label = null
var _shake_strength: float = 0.0
var _shot_clock: float = 0.0


func _ready() -> void:
	add_to_group("cinematic")
	layer = 128
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	_curve = _make_curve()
	set_process(false)


## 绑定玩家：播放期间关掉它的物理、_process 与输入，结束后按原状态恢复。
func bind_player(player_node: Node) -> void:
	_player = player_node


func is_playing() -> bool:
	return _playing


## 开场推轨。points 支持两种写法混用：
##   Vector3                        → 相机位置，注视点自动取下一个点
##   {"pos": Vector3, "look": Vector3} → 位置 + 明确注视点
## duration <= 0 时按路径长度自动取 3~6 秒。
func play_intro(points: Array, duration: float = -1.0) -> bool:
	if _playing:
		return false
	if not _prepare_path(points, true):
		return false
	_kind = "intro"
	if duration > 0.0:
		_duration = clampf(duration, INTRO_MIN, INTRO_MAX)
	else:
		var length: float = 0.0
		for i: int in range(1, _path.size()):
			length += _path[i].distance_to(_path[i - 1])
		_duration = clampf(1.4 + length / 8.0, INTRO_MIN, INTRO_MAX)
	return _begin()


## 撤离拉远。camera_hint 可以是：
##   Vector3          → 镜头最终拉到的位置
##   Node3D           → 镜头围绕它后撤（撤离点/直升机）
##   {"pos", "look"}  → 位置 + 注视点
##   null             → 沿当前镜头正后方拉远 9 米
func play_outro(camera_hint: Variant = null, duration: float = -1.0) -> bool:
	if _playing:
		return false
	var current_camera: Camera3D = get_viewport().get_camera_3d()
	var start: Vector3 = Vector3(0.0, 3.0, 0.0)
	var forward: Vector3 = Vector3(0.0, 0.0, -1.0)
	if current_camera != null:
		start = current_camera.global_position
		forward = -current_camera.global_transform.basis.z
	var end: Vector3 = start + Vector3.UP * 3.0 + forward * -9.0
	var look: Vector3 = start + forward * 20.0
	if camera_hint is Vector3:
		end = camera_hint as Vector3
	elif camera_hint is Node3D:
		var target: Node3D = camera_hint as Node3D
		var away: Vector3 = start - target.global_position
		away.y = 0.0
		if away.length() < 0.5:
			away = forward * -1.0
		end = start + away.normalized() * 9.0 + Vector3.UP * 3.0
		look = target.global_position + Vector3.UP * 1.2
	elif camera_hint is Dictionary:
		var info: Dictionary = camera_hint
		var pos_value: Variant = info.get("pos", null)
		if pos_value is Vector3:
			end = pos_value as Vector3
		var look_value: Variant = info.get("look", null)
		if look_value is Vector3:
			look = look_value as Vector3
	var positions: Array[Vector3] = [start, start.lerp(end, 0.55) + Vector3.UP * 1.2, end]
	var looks: Array[Vector3] = [look, look.lerp(start, 0.15), look]
	var points: Array = []
	for i: int in range(positions.size()):
		points.append({"pos": positions[i], "look": looks[i]})
	if not _prepare_path(points, false):
		return false
	_kind = "outro"
	_duration = clampf(duration if duration > 0.0 else 2.6, OUTRO_MIN, OUTRO_MAX)
	return _begin()


## 对白演出：复用开场推轨的路径与时长机制（运镜照走、黑边照拉），
## 同时把 lines 按句均分到演出时长里，逐句顶在屏幕底部。
## total 是台词总秒数；<=0 时跟镜头同长。运动被 play_intro 的 3~6 秒钳制时
## 字幕跟着实际时长走，不会出现镜头已经收尾、字幕还在跑。
func play_dialogue(points: Array, lines: Array, total: float = -1.0) -> bool:
	if _playing:
		return false
	if lines.is_empty():
		return play_intro(points, total)
	if not play_intro(points, total):
		return false
	var span: float = total if total > 0.0 else _duration
	_lay_out_dialogue()
	_show_dialogue(lines, minf(span, _duration))
	return true


## Boss 入场演出：沿 points 把镜头推到 Boss（推进 / 环绕），同时上黑边、落名卡、
## 前段叠加逐渐衰减的镜头震屏。时长默认 2.4 秒并钳制在 1.8~3.2 秒，期间 ESC 可跳过，
## 收尾统一走 _finish_shot：交还相机、恢复玩家输入、收掉名卡，不会长时间阻塞操作。
func play_boss_intro(points: Array, boss_title: String, subtitle: String = "", duration: float = -1.0) -> bool:
	if _playing:
		return false
	if not _prepare_path(points, true):
		return false
	_kind = "boss_intro"
	_duration = clampf(duration if duration > 0.0 else BOSS_INTRO_DEFAULT, BOSS_INTRO_MIN, BOSS_INTRO_MAX)
	if not _begin():
		return false
	_shake_strength = BOSS_SHAKE_STRENGTH
	_shot_clock = 0.0
	_show_boss_card(boss_title, subtitle, _duration)
	return true


## 跳过当前演出（ESC）。直接跳到终点并交还相机。
func skip() -> void:
	if not _playing:
		return
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_finish_shot()


func _begin() -> bool:
	# 上一段字幕 / 名卡哪怕还没收（被外部打断），新演出开始前一律清干净。
	_hide_dialogue()
	_hide_boss_card()
	_prev_camera = get_viewport().get_camera_3d()
	_prev_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_block_player()
	if _camera == null:
		_camera = Camera3D.new()
		_camera.name = "CinematicCamera"
		_camera.near = 0.03
		_camera.far = 1200.0
		_camera.top_level = true
		add_child(_camera)
	if _prev_camera != null and is_instance_valid(_prev_camera):
		_camera.fov = _prev_camera.fov
	_camera.global_position = _path[0]
	_aim = _looks[0]
	_aim_ready = false
	if _camera.global_position.distance_to(_aim) > 0.05:
		_camera.look_at(_aim, Vector3.UP)
	_camera.current = true
	_playing = true
	set_process(true)
	_show_bars()
	emit_signal("shot_started", _kind)
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = create_tween()
	_tween.set_trans(Tween.TRANS_LINEAR)
	_tween.tween_method(_on_progress, 0.0, 1.0, _duration)
	_tween.tween_callback(_finish_shot)
	return true


func _on_progress(t: float) -> void:
	if _camera == null:
		return
	var clamped: float = clampf(t, 0.0, 1.0)
	var eased: float = _curve.sample_baked(clamped) if _curve != null else clamped
	var delta: float = maxf(get_process_delta_time(), 0.0001)
	var pos: Vector3 = _sample(_path, eased)
	if _shake_strength > 0.001:
		_shot_clock += delta
		var decay: float = exp(-BOSS_SHAKE_DECAY * _shot_clock)
		# 双频正弦模拟镜头被冲击后的抖动：垂直分量更明显，随开场时间指数衰减。
		pos += Vector3(sin(_shot_clock * 71.0) * _shake_strength * decay,
			sin(_shot_clock * 53.0 + 1.3) * _shake_strength * decay * 0.8, 0.0)
		if decay < 0.02:
			_shake_strength = 0.0
	_camera.global_position = pos
	var look: Vector3 = _sample(_looks, eased)
	if not _aim_ready:
		_aim = look
		_aim_ready = true
	else:
		var k: float = 1.0 - exp(-AIM_SPRING * delta)
		_aim = _aim.lerp(look, k)
	if _camera.global_position.distance_to(_aim) > 0.02:
		_camera.look_at(_aim, Vector3.UP)


func _finish_shot() -> void:
	if not _playing:
		return
	_playing = false
	set_process(false)
	# 先撤掉自己的 current，再让原相机回来；顺序反过来会有一帧黑屏。
	if _camera != null:
		_camera.current = false
	if _prev_camera != null and is_instance_valid(_prev_camera):
		_prev_camera.make_current()
	_restore_mouse_mode()
	_restore_player()
	_hide_bars()
	_hide_dialogue()
	_hide_boss_card()
	_shake_strength = 0.0
	emit_signal("finished")


## 还原鼠标时不能盖掉演出期间别人刚设好的模式：部署流程会在开场推轨开始之后才把鼠标
## 捕获回去，直接写回 _prev_mouse_mode（当时还是 VISIBLE）就再也拿不到捕获，开火和瞄准全部失效。
func _restore_mouse_mode() -> void:
	var current := Input.mouse_mode
	if current != Input.MOUSE_MODE_VISIBLE:
		return
	if _prev_mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = _prev_mouse_mode


func _prepare_path(points: Array, intro: bool) -> bool:
	var positions: Array[Vector3] = []
	var looks: Array[Vector3] = []
	var has_look: Array[bool] = []
	for item in points:
		if item is Vector3:
			positions.append(item as Vector3)
			looks.append(Vector3.ZERO)
			has_look.append(false)
		elif item is Dictionary:
			var info: Dictionary = item
			var pos_value: Variant = info.get("pos", null)
			if not (pos_value is Vector3):
				continue
			positions.append(pos_value as Vector3)
			var look_value: Variant = info.get("look", null)
			if look_value is Vector3:
				looks.append(look_value as Vector3)
				has_look.append(true)
			else:
				looks.append(Vector3.ZERO)
				has_look.append(false)
	if positions.is_empty():
		return false
	if positions.size() == 1:
		if not intro:
			return false
		positions.append(positions[0] + Vector3(0.0, 1.2, -2.5))
		looks.append(Vector3.ZERO)
		has_look.append(false)
	for i: int in range(positions.size()):
		if has_look[i]:
			continue
		var next_index: int = mini(i + 1, positions.size() - 1)
		var target: Vector3 = positions[next_index]
		if target.distance_to(positions[i]) < 0.1:
			target = positions[i] + Vector3(0.0, 0.0, -3.0)
		looks[i] = target
	_path = positions
	_looks = looks
	return true


## Catmull-Rom：曲线一定穿过控制点，转折处比 linear 圆滑，比 Bezier 好调。
func _sample(points: Array[Vector3], t: float) -> Vector3:
	var count: int = points.size()
	if count <= 1:
		return points[0] if count == 1 else Vector3.ZERO
	var scaled: float = clampf(t, 0.0, 1.0) * float(count - 1)
	var index: int = mini(int(scaled), count - 2)
	var f: float = scaled - float(index)
	var p0: Vector3 = points[maxi(index - 1, 0)]
	var p1: Vector3 = points[index]
	var p2: Vector3 = points[index + 1]
	var p3: Vector3 = points[mini(index + 2, count - 1)]
	return 0.5 * ((2.0 * p1) + (-p0 + p2) * f
			+ (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * f * f
			+ (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * f * f * f)


func _make_curve() -> Curve:
	var curve: Curve = Curve.new()
	curve.min_value = 0.0
	curve.max_value = 1.0
	curve.add_point(Vector2(0.0, 0.0), 0.0, 0.0)
	curve.add_point(Vector2(0.15, 0.05), 0.0, 0.25)
	curve.add_point(Vector2(0.55, 0.62), 1.0, 0.7)
	curve.add_point(Vector2(1.0, 1.0), 0.2, 0.0)
	curve.bake()
	return curve


func _build_ui() -> void:
	_blocker = Control.new()
	_blocker.name = "CinematicInputBlocker"
	_blocker.set_anchors_preset(Control.PRESET_FULL_RECT)
	_blocker.mouse_filter = Control.MOUSE_FILTER_STOP
	_blocker.visible = false
	add_child(_blocker)
	_top_bar = _make_bar(true)
	_bottom_bar = _make_bar(false)
	_build_dialogue()
	_build_boss_card()


func _make_bar(top: bool) -> ColorRect:
	var bar: ColorRect = ColorRect.new()
	bar.color = Color(0.0, 0.0, 0.0, 1.0)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	if top:
		bar.set_anchors_preset(Control.PRESET_TOP_WIDE)
		bar.offset_bottom = 0.0
	else:
		bar.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
		bar.offset_top = 0.0
	add_child(bar)
	return bar


## Boss 名卡：屏幕正中的一块暗色红边铭牌，标题 + 一行副标题。随演出淡入、停留、淡出；
## 由 _hide_boss_card 统一清零，跳过或异常退出都不会残留遮挡。
func _build_boss_card() -> void:
	_boss_card = Control.new()
	_boss_card.name = "BossNameCard"
	_boss_card.set_anchors_preset(Control.PRESET_FULL_RECT)
	_boss_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_card.visible = false
	_boss_card.modulate = Color(1.0, 1.0, 1.0, 0.0)
	add_child(_boss_card)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_card.add_child(center)
	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel",
		UIConstants.make_box(Color(0.02, 0.02, 0.03, 0.82), Color(0.78, 0.16, 0.12, 0.95), 2, 0, 34, 18))
	center.add_child(panel)
	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	_boss_title_label = Label.new()
	_boss_title_label.name = "BossTitle"
	_boss_title_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_boss_title_label.add_theme_font_size_override("font_size", 42)
	_boss_title_label.add_theme_color_override("font_color", Color(0.97, 0.94, 0.88))
	_boss_title_label.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.9))
	_boss_title_label.add_theme_constant_override("outline_size", 6)
	box.add_child(_boss_title_label)
	_boss_sub_label = Label.new()
	_boss_sub_label.name = "BossSubtitle"
	_boss_sub_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_boss_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_boss_sub_label.add_theme_font_size_override("font_size", UIConstants.FONT_LG)
	_boss_sub_label.add_theme_color_override("font_color", Color(0.86, 0.42, 0.34))
	box.add_child(_boss_sub_label)


func _show_boss_card(title: String, subtitle: String, span: float) -> void:
	if _boss_card == null or _boss_title_label == null or _boss_sub_label == null:
		return
	_boss_title_label.text = title
	_boss_sub_label.text = subtitle
	_boss_sub_label.visible = subtitle != ""
	_boss_card.visible = true
	_boss_card.modulate = Color(1.0, 1.0, 1.0, 0.0)
	if _boss_card_tween != null and _boss_card_tween.is_valid():
		_boss_card_tween.kill()
	var fade_in: float = minf(0.22, span * 0.2)
	var hold: float = maxf(span - fade_in - 0.35, 0.2)
	_boss_card_tween = create_tween()
	_boss_card_tween.tween_property(_boss_card, "modulate:a", 1.0, fade_in)
	_boss_card_tween.tween_interval(hold)
	_boss_card_tween.tween_property(_boss_card, "modulate:a", 0.0, 0.30)


func _hide_boss_card() -> void:
	if _boss_card_tween != null and _boss_card_tween.is_valid():
		_boss_card_tween.kill()
	_boss_card_tween = null
	if _boss_card != null:
		_boss_card.visible = false
		_boss_card.modulate = Color(1.0, 1.0, 1.0, 0.0)


## 字幕带：底部一条固定高度的透明区，居中放一块半透明底 + 单行自动换行的 Label。
## 全部放在本层（layer 128）里，黑边拉上来时字正好压在下黑边上。
func _build_dialogue() -> void:
	_dialogue_center = CenterContainer.new()
	_dialogue_center.name = "CinematicDialogue"
	_dialogue_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dialogue_center.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	_dialogue_center.visible = false
	add_child(_dialogue_center)

	var panel := PanelContainer.new()
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel",
		UIConstants.make_box(DIALOGUE_BG, Color.TRANSPARENT, 0, 0,
			DIALOGUE_PAD_X, DIALOGUE_PAD_Y))
	_dialogue_center.add_child(panel)

	_line_label = Label.new()
	_line_label.name = "DialogueLine"
	_line_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_line_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_line_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_line_label.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	_line_label.custom_minimum_size = Vector2(DIALOGUE_WIDTH, 0)
	_line_label.add_theme_font_size_override("font_size", UIConstants.FONT_MD)
	_line_label.add_theme_color_override("font_color", UIConstants.TEXT_PRIMARY)
	panel.add_child(_line_label)


## 字幕带要跟着黑边高度走：窗口尺寸变了、黑边还没拉满时都不会压到画面中间。
func _lay_out_dialogue() -> void:
	if _dialogue_center == null:
		return
	var bottom: float = _bar_height() + DIALOGUE_GAP
	_dialogue_center.offset_left = 0.0
	_dialogue_center.offset_right = 0.0
	_dialogue_center.offset_top = -(bottom + DIALOGUE_BAND_H)
	_dialogue_center.offset_bottom = -bottom


## 逐句上字幕：第一句立刻出，之后每 seg 秒换一句。
## 用 tween_callback 而不是 Timer，跳过演出时由 _finish_shot → _hide_dialogue 一起收。
func _show_dialogue(lines: Array, span: float) -> void:
	if _line_label == null or _dialogue_center == null:
		return
	_stop_line_tween()
	_line_label.text = String(lines[0])
	_dialogue_center.visible = true
	var seg: float = maxf(span, 0.2) / float(lines.size())
	_line_tween = create_tween()
	for i: int in range(1, lines.size()):
		_line_tween.tween_interval(seg)
		_line_tween.tween_callback(_set_line.bind(String(lines[i])))


func _set_line(text: String) -> void:
	if _line_label == null:
		return
	_line_label.text = text


func _stop_line_tween() -> void:
	if _line_tween != null and _line_tween.is_valid():
		_line_tween.kill()
	_line_tween = null


func _hide_dialogue() -> void:
	_stop_line_tween()
	if _line_label != null:
		_line_label.text = ""
	if _dialogue_center != null:
		_dialogue_center.visible = false


func _bar_height() -> float:
	var height: float = get_viewport().get_visible_rect().size.y * BAR_RATIO
	return maxf(48.0, height)


func _show_bars() -> void:
	if _top_bar == null or _bottom_bar == null or _blocker == null:
		return
	_blocker.visible = true
	var height: float = _bar_height()
	if _bars_tween != null and _bars_tween.is_valid():
		_bars_tween.kill()
	_bars_tween = create_tween()
	_bars_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_bars_tween.tween_property(_top_bar, "offset_bottom", height, BAR_SHOW_TIME)
	_bars_tween.parallel().tween_property(_bottom_bar, "offset_top", -height, BAR_SHOW_TIME)


func _hide_bars() -> void:
	if _top_bar == null or _bottom_bar == null or _blocker == null:
		return
	_blocker.visible = false
	if _bars_tween != null and _bars_tween.is_valid():
		_bars_tween.kill()
	_bars_tween = create_tween()
	_bars_tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	_bars_tween.tween_property(_top_bar, "offset_bottom", 0.0, BAR_HIDE_TIME)
	_bars_tween.parallel().tween_property(_bottom_bar, "offset_top", 0.0, BAR_HIDE_TIME)


func _block_player() -> void:
	if _player == null or not is_instance_valid(_player) or _player_blocked:
		return
	_stored_physics = _player.is_physics_processing()
	_stored_process = _player.is_processing()
	_stored_input = _player.is_processing_input()
	_stored_unhandled = _player.is_processing_unhandled_input()
	_player.set_physics_process(false)
	_player.set_process(false)
	_player.set_process_input(false)
	_player.set_process_unhandled_input(false)
	_player_blocked = true


func _restore_player() -> void:
	if _player == null or not is_instance_valid(_player) or not _player_blocked:
		return
	_player.set_physics_process(_stored_physics)
	_player.set_process(_stored_process)
	_player.set_process_input(_stored_input)
	_player.set_process_unhandled_input(_stored_unhandled)
	_player_blocked = false


func _unhandled_input(event: InputEvent) -> void:
	if not _playing:
		return
	if event.is_action_pressed("ui_cancel"):
		skip()
		get_viewport().set_input_as_handled()


func _exit_tree() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	if _bars_tween != null and _bars_tween.is_valid():
		_bars_tween.kill()
	if _boss_card_tween != null and _boss_card_tween.is_valid():
		_boss_card_tween.kill()
	_stop_line_tween()
	_shake_strength = 0.0
	_restore_player()
	if _camera != null:
		_camera.current = false
