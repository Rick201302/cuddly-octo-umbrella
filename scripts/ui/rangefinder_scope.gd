class_name RangefinderScope
extends CanvasLayer

## 激光测距仪的画中画瞄准镜。
##
## 只在手持测距仪并按住右键时显示：中间一块独立 SubViewport 拍的窄视场画面，
## 画面里有准星；按左键测距后，距离以红字显示在镜内下部。
## 其它道具一律不显示（用户要求"别的不行"）。

const VIEW_SIZE := Vector2i(720, 540)
const WINDOW_SIZE := Vector2(660, 495)
const RED := Color(1.0, 0.28, 0.22, 1.0)

var player: Player = null
var _active := false
var _viewport: SubViewport
var _camera: Camera3D
var _root: Control
var _tex: TextureRect
var _frame: Control
var _cross: Control
var _label: Label


func setup(owner: Player) -> void:
	player = owner
	name = "RangefinderScope"
	layer = 12
	_build()
	visible = false


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_root)

	_viewport = SubViewport.new()
	_viewport.size = VIEW_SIZE
	_viewport.own_world_3d = false
	_viewport.gui_disable_input = true
	_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_root.add_child(_viewport)

	_camera = Camera3D.new()
	_camera.fov = 24.0
	_camera.near = 0.05
	_camera.far = 900.0
	# 镜内只拍世界。枪模在 VIEWMODEL_LAYER(1<<2)、倍镜目镜在 SCOPE_LAYER(1<<1)，
	# 相机和主相机同位，不排除的话枪身会贴着近平面糊住画面（见 weapon_model.gd:1977 同款做法）。
	_camera.cull_mask = 0xFFFFF & ~(1 << 1) & ~(1 << 2)
	_viewport.add_child(_camera)

	_frame = Control.new()
	_frame.set_anchors_preset(Control.PRESET_CENTER)
	_frame.custom_minimum_size = WINDOW_SIZE
	_frame.size = WINDOW_SIZE
	_frame.position = -WINDOW_SIZE * 0.5
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.draw.connect(_draw_frame)
	_root.add_child(_frame)

	_tex = TextureRect.new()
	_tex.set_anchors_preset(Control.PRESET_FULL_RECT)
	_tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_tex.stretch_mode = TextureRect.STRETCH_SCALE
	_tex.texture = _viewport.get_texture()
	_tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_frame.add_child(_tex)

	_cross = Control.new()
	_cross.set_anchors_preset(Control.PRESET_FULL_RECT)
	_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cross.draw.connect(_draw_cross)
	_frame.add_child(_cross)

	_label = Label.new()
	_label.set_anchors_preset(Control.PRESET_CENTER_BOTTOM)
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_label.add_theme_font_size_override("font_size", 20)
	_label.add_theme_color_override("font_color", RED)
	_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_label.add_theme_constant_override("outline_size", 5)
	_label.position = Vector2(-120, -96)
	_label.size = Vector2(240, 28)
	_frame.add_child(_label)


func set_active(active: bool) -> void:
	if active == _active:
		return
	_active = active
	visible = active
	_viewport.render_target_update_mode = \
			SubViewport.UPDATE_ALWAYS if active else SubViewport.UPDATE_DISABLED
	if active:
		_refresh_label()
	else:
		_label.text = ""


## 每帧同步相机姿态；镜内相机比主相机窄视场，等于"看远处"。
func sync_camera() -> void:
	if not _active or player == null:
		return
	var cam := player.get_viewport().get_camera_3d()
	if cam == null:
		return
	_camera.global_transform = cam.global_transform
	_viewport.world_3d = cam.get_world_3d()


func set_reading(measure: Dictionary) -> void:
	if not _active:
		return
	if bool(measure.get("ok", false)):
		_label.text = "%.1f m" % float(measure.get("distance", 0.0))
	else:
		_label.text = "--"


func _refresh_label() -> void:
	if not _active:
		return
	if player == null or player.equipment == null:
		_label.text = ""
		return
	var last: Dictionary = player.equipment.state().get("last_measure", {})
	if bool(last.get("ok", false)):
		_label.text = "%.1f m" % float(last.get("distance", 0.0))
	else:
		_label.text = "--"


func _draw_frame() -> void:
	var rect := Rect2(Vector2.ZERO, _frame.size)
	# 外框 2px 白线 + 四角取景角标，2000 年代观感。
	_frame.draw_rect(rect, Color(1, 1, 1, 0.9), false, 2.0)
	var corner := 26.0
	var white := Color(1, 1, 1, 1)
	for x in [0.0, rect.size.x]:
		for y in [0.0, rect.size.y]:
			var sx := 1.0 if x == 0.0 else -1.0
			var sy := 1.0 if y == 0.0 else -1.0
			_frame.draw_line(Vector2(x, y), Vector2(x + corner * sx, y), white, 3.0)
			_frame.draw_line(Vector2(x, y), Vector2(x, y + corner * sy), white, 3.0)


func _draw_cross() -> void:
	var c := _cross.size * 0.5
	var white := Color(1, 1, 1, 0.95)
	var dark := Color(0, 0, 0, 0.75)
	var gap := 10.0
	var arm := 26.0
	# 先描一层黑：天空太亮时纯白准星会糊掉。
	for pass_index in 2:
		var color := dark if pass_index == 0 else white
		var width := 4.0 if pass_index == 0 else 2.0
		_cross.draw_line(c + Vector2(-gap - arm, 0), c + Vector2(-gap, 0), color, width)
		_cross.draw_line(c + Vector2(gap, 0), c + Vector2(gap + arm, 0), color, width)
		_cross.draw_line(c + Vector2(0, -gap - arm), c + Vector2(0, -gap), color, width)
		_cross.draw_line(c + Vector2(0, gap), c + Vector2(0, gap + arm), color, width)
	# 四个刻度点，方便估距。
	for off in [Vector2(-58, 0), Vector2(58, 0), Vector2(0, -58), Vector2(0, 58)]:
		_cross.draw_circle(c + off, 3.0, dark)
		_cross.draw_circle(c + off, 2.0, white)
