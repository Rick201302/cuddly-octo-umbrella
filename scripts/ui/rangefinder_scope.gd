class_name RangefinderScope
extends CanvasLayer

## 激光测距仪的画中画画面源。
##
## 这里不再往屏幕上贴一个 2D 窗口：画面是一块 SubViewport 拍出来的窄视场世界，
## 贴图交给 GearHoldView 的测距仪目镜屏。准星、测距读数、测距读条全都画在
## 这块画中画里，所以永远跟目镜屏幕对齐。
##
## 倍率 4/8/16 可用滚轮切换，默认 8 倍；按右键手持测距仪时生效。

const VIEW_SIZE := Vector2i(1024, 768)
const RED := Color(1.0, 0.28, 0.22, 1.0)
const ZOOM_LEVELS := [4.0, 8.0, 16.0]

var player: Player = null
var zoom := 8.0

var _active := false
var _viewport: SubViewport
var _camera: Camera3D
var _hud: Control
var _label: Label
var _measuring := false
var _measure_progress := 0.0


func setup(owner: Player) -> void:
	player = owner
	name = "RangefinderScope"
	layer = 12
	_build()
	visible = false


func _build() -> void:
	_viewport = SubViewport.new()
	_viewport.size = VIEW_SIZE
	_viewport.own_world_3d = false
	_viewport.gui_disable_input = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(_viewport)

	_camera = Camera3D.new()
	_camera.fov = 20.0
	_camera.near = 0.05
	_camera.far = 900.0
	# 镜内只拍世界：枪模在 VIEWMODEL_LAYER(1<<2)、倍镜目镜在 SCOPE_LAYER(1<<1)、
	# 测距仪机身也在 VIEWMODEL_LAYER，都必须剔掉，否则机身会被自己拍进画面里。
	_camera.cull_mask = 0xFFFFF & ~(1 << 1) & ~(1 << 2)
	_viewport.add_child(_camera)

	_hud = Control.new()
	_hud.size = Vector2(VIEW_SIZE)
	_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_hud.draw.connect(_draw_hud)
	_viewport.add_child(_hud)

	# 画中画最终在屏幕上只有两三百像素宽，字号和线宽都要按"缩下去还看得清"来定。
	_label = Label.new()
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 64)
	_label.add_theme_color_override("font_color", RED)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_label.add_theme_constant_override("outline_size", 10)
	_label.position = Vector2(0.0, VIEW_SIZE.y - 170.0)
	_label.size = Vector2(VIEW_SIZE.x, 80.0)
	_viewport.add_child(_label)


## 贴在目镜屏上的贴图。
func feed_texture() -> Texture2D:
	return _viewport.get_texture()


func set_active(active: bool) -> void:
	if active == _active:
		return
	_active = active
	visible = active
	_viewport.render_target_update_mode = \
			SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
	if not active:
		_measuring = false
		_measure_progress = 0.0
		_hud.queue_redraw()


func is_active() -> bool:
	return _active


## 滚轮换倍率：上滚拉近，下滚放远，到 4/16 两端就停住。
func _input(event: InputEvent) -> void:
	if not _active:
		return
	if event is InputEventMouseButton and event.pressed:
		var button := (event as InputEventMouseButton).button_index
		if button == MOUSE_BUTTON_WHEEL_UP:
			step_zoom(1)
			get_viewport().set_input_as_handled()
		elif button == MOUSE_BUTTON_WHEEL_DOWN:
			step_zoom(-1)
			get_viewport().set_input_as_handled()


## dir > 0 拉近一档，< 0 放远一档。返回新的倍率。
func step_zoom(dir: int) -> float:
	var index := ZOOM_LEVELS.find(zoom)
	if index < 0:
		index = 1
	index = clampi(index + (1 if dir > 0 else -1), 0, ZOOM_LEVELS.size() - 1)
	zoom = float(ZOOM_LEVELS[index])
	return zoom


## 每帧同步相机姿态与画面内容；镜内相机比主相机窄 zoom 倍的视场。
func sync_camera() -> void:
	if not _active or player == null:
		return
	var cam := player.get_viewport().get_camera_3d()
	if cam == null:
		return
	_camera.global_transform = cam.global_transform
	_viewport.world_3d = cam.get_world_3d()
	var base_fov := float(GameState.fov_setting)
	_camera.fov = clampf(base_fov / maxf(1.0, zoom), 1.2, 60.0)
	if player.equipment != null:
		var state := player.equipment.state()
		_measuring = bool(state.get("measuring", false))
		_measure_progress = float(state.get("measure_progress", 0.0))
		_set_reading_label(state.get("last_measure", {}))
	_hud.queue_redraw()


func set_reading(measure: Dictionary) -> void:
	_set_reading_label(measure)


func _set_reading_label(measure: Dictionary) -> void:
	if bool(measure.get("ok", false)):
		_label.text = "%.1f m" % float(measure.get("distance", 0.0))
	else:
		_label.text = "--"


func _draw_hud() -> void:
	var center := Vector2(VIEW_SIZE) * 0.5
	var white := Color(1, 1, 1, 0.95)
	var dark := Color(0, 0, 0, 0.75)
	var gap := 30.0
	var arm := 96.0
	# 先描一层黑：天空太亮时纯白准星会糊掉。
	for pass_index in 2:
		var color := dark if pass_index == 0 else white
		var width := 10.0 if pass_index == 0 else 6.0
		_hud.draw_line(center + Vector2(-gap - arm, 0), center + Vector2(-gap, 0), color, width)
		_hud.draw_line(center + Vector2(gap, 0), center + Vector2(gap + arm, 0), color, width)
		_hud.draw_line(center + Vector2(0, -gap - arm), center + Vector2(0, -gap), color, width)
		_hud.draw_line(center + Vector2(0, gap), center + Vector2(0, gap + arm), color, width)
	# 四个刻度点，方便估距。
	for off in [Vector2(-150, 0), Vector2(150, 0), Vector2(0, -150), Vector2(0, 150)]:
		_hud.draw_circle(center + off, 10.0, dark)
		_hud.draw_circle(center + off, 7.0, white)
	if _measuring:
		_draw_measure_bar(center)


## 测距读条：竖条贴在准星左侧，细到不挡视野，只占左边一小条。
func _draw_measure_bar(center: Vector2) -> void:
	var bar_w := 14.0
	var bar_h := 320.0
	var x := center.x - 210.0 - bar_w
	var top := center.y - bar_h * 0.5
	var track := Rect2(x, top, bar_w, bar_h)
	_hud.draw_rect(Rect2(x - 5.0, top - 5.0, bar_w + 10.0, bar_h + 10.0),
			Color(0, 0, 0, 0.45), true)
	var filled := clampf(_measure_progress, 0.0, 1.0) * bar_h
	_hud.draw_rect(Rect2(x, top + bar_h - filled, bar_w, filled), RED, true)
