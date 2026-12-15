extends Control

## 画出来的人体：极简椭圆拼装，七个部位各自可命中、悬停提亮、点击选中。
##
## 不用贴图，也不画解剖轮廓：头是一个圆，颈是一个圆角小方块，胸腹各一个椭圆，
## 上臂/前臂合成一根细长椭圆、腿也是一根细长椭圆，左右各一块。
## 全部纯色填充 + 1px 描边，远看就是个人形。
## 部位颜色跟耐久走（绿→黄→红→灰）；出血画三道斜纹、骨折画折线；
## 选中的部位描金边，悬停时整块提亮。鼠标移出控件就撤掉悬停高亮。
##
## 生理微动由调用方每帧喂值（set_vitals）：呼吸让躯干轻微鼓缩，
## 心跳让双臂轻微起伏；从来没喂过值时保持静止。

signal zone_picked(zone: String)

## 设计坐标系：所有图形按这个尺寸画，再整体缩放到控件实际大小。
const DESIGN := Vector2(220.0, 360.0)

const ZONES := ["head", "thorax", "abdomen", "arm_l", "arm_r", "leg_l", "leg_r"]

## 绘制顺序：先腿和臂（压在身后），再头颈，最后躯干盖住接缝。
const DRAW_ORDER := ["leg_l", "leg_r", "arm_l", "arm_r", "head", "abdomen", "thorax"]

const COLOR_DEAD := Color(0.36, 0.37, 0.40, 1.0)
const COLOR_HURT := Color(0.88, 0.34, 0.30, 1.0)
const COLOR_WORN := Color(0.90, 0.72, 0.26, 1.0)
const COLOR_SOUND := Color(0.46, 0.78, 0.55, 1.0)

const COLOR_SELECT := Color(0.96, 0.71, 0.24, 1.0)
const COLOR_HOVER := Color(0.95, 0.96, 0.93, 1.0)
const COLOR_BLEED := Color(1.0, 0.30, 0.26, 1.0)
const COLOR_FRACTURE := Color(1.0, 0.55, 0.20, 1.0)

## 躯干最多鼓缩 1.5%，双臂最多偏 1.3 设计像素——再大就晃眼了。
const VITALS_BREATH := 0.015
const VITALS_ARM_SWAY := Vector2(1.2, 0.6)

## 部位 → Array[PackedVector2Array]：一个部位由几块图元拼成（头 = 圆 + 颈）。
var _shapes: Dictionary = {}
## 部位 → 中心点：出血斜纹、骨折折线画在这附近，也是生理微动的支点。
var _marks: Dictionary = {}

var _ratios: Dictionary = {}
var _bleed_zone := ""
var _fracture_zone := ""
var _selected := "thorax"
var _hover := ""

## 心跳相位强度与呼吸幅度（0..1），由 set_vitals 写入；默认 0 = 完全静止。
var _vitals_pulse: float = 0.0
var _vitals_breath: float = 0.0


func _init() -> void:
	custom_minimum_size = DESIGN
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE
	_build_shapes()
	mouse_exited.connect(_on_mouse_exited)


# ================================================================ 数据

## 刷新部位耐久（0..1）与出血/骨折位置。
func set_state(ratios: Dictionary, bleed_zone: String, fracture_zone: String) -> void:
	_ratios = ratios
	_bleed_zone = bleed_zone
	_fracture_zone = fracture_zone
	queue_redraw()


## 生理微动：pulse 是心跳相位强度（0..1），breath 是呼吸幅度（0..1）。
## 调用方每帧喂值，这里只记下来给 _draw 用，不自己计时；
## 没人调过就等于 0，人形完全静止。
func set_vitals(pulse: float, breath: float) -> void:
	var next_pulse: float = clampf(pulse, 0.0, 1.0)
	var next_breath: float = clampf(breath, 0.0, 1.0)
	if is_equal_approx(next_pulse, _vitals_pulse) and is_equal_approx(next_breath, _vitals_breath):
		return
	_vitals_pulse = next_pulse
	_vitals_breath = next_breath
	queue_redraw()


func set_selected(zone: String) -> void:
	if zone == _selected:
		return
	_selected = zone
	queue_redraw()


## 控件坐标 → 部位名；不落在人体上就返回 ""。
## 命中判定走与绘制同一套缩放/位移的逆变换，微动时也不会错位。
func zone_at(local_pos: Vector2) -> String:
	var p: Vector2 = _to_design(local_pos)
	for zone: String in ZONES:
		var squash: float = _zone_squash(zone)
		var pivot: Vector2 = _zone_pivot(zone)
		var shift: Vector2 = _zone_shift(zone)
		var hit_pos: Vector2 = pivot + (p - shift - pivot) / squash
		var parts: Array = _shapes.get(zone, [])
		for poly: PackedVector2Array in parts:
			if Geometry2D.is_point_in_polygon(hit_pos, poly):
				return zone
	return ""


# ================================================================ 输入

func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		var motion := event as InputEventMouseMotion
		_set_hover(zone_at(motion.position))
	elif event is InputEventMouseButton:
		var click := event as InputEventMouseButton
		if click.button_index == MOUSE_BUTTON_LEFT and click.pressed:
			var zone := zone_at(click.position)
			if zone != "":
				_selected = zone
				queue_redraw()
				zone_picked.emit(zone)
				accept_event()


func _set_hover(zone: String) -> void:
	if zone == _hover:
		return
	_hover = zone
	queue_redraw()


func _on_mouse_exited() -> void:
	_set_hover("")


# ================================================================ 绘制

func _draw() -> void:
	if size.x <= 0.0 or size.y <= 0.0:
		return
	for zone: String in DRAW_ORDER:
		_draw_zone(zone)
	# 标记不跟随微动，回到基础变换再画。
	_apply_transform(Vector2.ONE, Vector2.ZERO, Vector2.ZERO)
	for zone: String in ZONES:
		_draw_marks(zone)


func _draw_zone(zone: String) -> void:
	var base: Color = _zone_color(float(_ratios.get(zone, 1.0)))
	var fill: Color = base
	var edge: Color = base.darkened(0.45)
	var width: float = 1.0
	if zone == _selected:
		edge = COLOR_SELECT
		width = 2.2
	elif zone == _hover:
		fill = base.lightened(0.18)
		edge = COLOR_HOVER
		width = 1.6
	_apply_transform(Vector2.ONE * _zone_squash(zone), _zone_pivot(zone), _zone_shift(zone))
	var parts: Array = _shapes.get(zone, [])
	for poly: PackedVector2Array in parts:
		draw_colored_polygon(poly, fill)
	for poly: PackedVector2Array in parts:
		var loop: PackedVector2Array = poly.duplicate()
		loop.append(poly[0])
		draw_polyline(loop, edge, width, true)


## 出血：三道斜纹；骨折：一道折线。都按部位中心的设计坐标画。
func _draw_marks(zone: String) -> void:
	var center: Vector2 = _marks.get(zone, DESIGN * 0.5)
	if zone == _bleed_zone and zone == _fracture_zone:
		center = center + Vector2(0.0, 6.0)
	if zone == _bleed_zone:
		for i in 3:
			var y := center.y - 7.0 + float(i) * 6.0
			draw_line(Vector2(center.x - 6.5, y + 4.0),
				Vector2(center.x + 6.5, y - 4.0), COLOR_BLEED, 1.7, true)
	if zone == _fracture_zone:
		var zig := PackedVector2Array([
			Vector2(center.x - 8.0, center.y + 1.0),
			Vector2(center.x - 4.0, center.y - 6.0),
			Vector2(center.x, center.y + 2.0),
			Vector2(center.x + 4.0, center.y - 6.0),
			Vector2(center.x + 8.0, center.y + 1.0),
		])
		draw_polyline(zig, COLOR_FRACTURE, 1.7, true)


func _zone_color(ratio: float) -> Color:
	if ratio <= 0.0:
		return COLOR_DEAD
	if ratio < 0.34:
		return COLOR_HURT
	if ratio < 0.67:
		return COLOR_WORN
	return COLOR_SOUND


## 控件坐标 → 设计坐标（与 _draw 的缩放/居中一致）。
func _to_design(local_pos: Vector2) -> Vector2:
	var factor := minf(size.x / DESIGN.x, size.y / DESIGN.y)
	if factor <= 0.0:
		return local_pos
	var offset := (size - DESIGN * factor) * 0.5
	return (local_pos - offset) / factor


# ================================================================ 微动

## 躯干的呼吸鼓缩：只有胸腹两块跟着呼吸放大，最大 1.5%。
func _zone_squash(zone: String) -> float:
	if zone == "thorax" or zone == "abdomen":
		return 1.0 + VITALS_BREATH * _vitals_breath
	return 1.0


## 双臂的心跳位移：左臂往左下、右臂往右下，幅度不超过 1.3 设计像素。
func _zone_shift(zone: String) -> Vector2:
	if zone == "arm_l":
		return Vector2(-VITALS_ARM_SWAY.x, -VITALS_ARM_SWAY.y) * _vitals_pulse
	if zone == "arm_r":
		return VITALS_ARM_SWAY * _vitals_pulse
	return Vector2.ZERO


## 微动支点：取部位中心，缩放围绕中心发生，不会把图形顶出原位。
func _zone_pivot(zone: String) -> Vector2:
	var pivot: Vector2 = _marks.get(zone, DESIGN * 0.5)
	return pivot


## 按「围绕 pivot 缩放 squash、再平移 shift」重设绘制变换。
## draw_set_transform 只接受原点 + 缩放，所以把 pivot 折算进原点。
func _apply_transform(squash: Vector2, pivot: Vector2, shift: Vector2) -> void:
	var factor: float = minf(size.x / DESIGN.x, size.y / DESIGN.y)
	var offset: Vector2 = (size - DESIGN * factor) * 0.5
	var origin: Vector2 = offset + (pivot * (Vector2.ONE - squash) + shift) * factor
	draw_set_transform(origin, 0.0, factor * squash)


# ================================================================ 形状

func _build_shapes() -> void:
	# 头：一个正圆；颈：圆角小方块，下半截被胸盖住、上半截被头压住。
	_add_ellipse("head", Vector2(110.0, 43.0), Vector2(16.5, 16.5), 0.0)
	_add_round_rect("head", Rect2(103.5, 56.0, 13.0, 14.0), 5.5)

	# 胸：肩宽最大的椭圆；腹：略窄的椭圆，上缘接住胸下缘（相切不留缝）。
	# 头肩比按真人收窄了一档：原来头围直径 36 对肩宽 62 显得头大，现在 33 对 61。
	_add_ellipse("thorax", Vector2(110.0, 101.0), Vector2(29.0, 34.0), 0.0)
	_add_ellipse("abdomen", Vector2(110.0, 161.0), Vector2(21.5, 28.0), 0.0)

	# 手臂：一根细长椭圆，上端斜插进肩、下端垂到胯，左右各一块。
	# 往里倾 10°，根部藏在胸下面，看上去是长在肩膀上的。
	_add_ellipse("arm_l", Vector2(75.0, 140.0), Vector2(9.0, 58.0), deg_to_rad(10.0))
	_add_ellipse("arm_r", Vector2(145.0, 140.0), Vector2(9.0, 58.0), deg_to_rad(-10.0))

	# 腿：大腿、小腿各一根椭圆，膝弯处留一道缝（只改外观，命中仍是整条腿）。
	# 大腿根部塞进腹下，膝弯在 y≈250 相接，小腿略细、脚踝微微外撇。
	_add_ellipse("leg_l", Vector2(96.5, 219.0), Vector2(11.5, 36.0), deg_to_rad(2.5))
	_add_ellipse("leg_l", Vector2(97.0, 280.0), Vector2(8.5, 35.0), deg_to_rad(1.0))
	_add_ellipse("leg_r", Vector2(123.5, 219.0), Vector2(11.5, 36.0), deg_to_rad(-2.5))
	_add_ellipse("leg_r", Vector2(123.0, 280.0), Vector2(8.5, 35.0), deg_to_rad(-1.0))

	# 标记点取各自露在外面的中心：手臂避开胸、腿取大腿中段（小腿在膝下）。
	_marks["head"] = Vector2(110.0, 43.0)
	_marks["thorax"] = Vector2(110.0, 102.0)
	_marks["abdomen"] = Vector2(110.0, 162.0)
	_marks["arm_l"] = Vector2(69.0, 150.0)
	_marks["arm_r"] = Vector2(151.0, 150.0)
	_marks["leg_l"] = Vector2(96.5, 222.0)
	_marks["leg_r"] = Vector2(123.5, 222.0)


func _add_shape(zone: String, pts: PackedVector2Array) -> void:
	var parts: Array = _shapes.get(zone, [])
	parts.append(pts)
	_shapes[zone] = parts


## 椭圆：按段数取点围成闭合多边形，绘制和命中都用这一份点。
func _add_ellipse(zone: String, center: Vector2, radius: Vector2, angle: float, segments: int = 28) -> void:
	var pts: PackedVector2Array = PackedVector2Array()
	for i: int in range(segments):
		var a: float = TAU * float(i) / float(segments)
		pts.append(center + Vector2(cos(a) * radius.x, sin(a) * radius.y).rotated(angle))
	_add_shape(zone, pts)


## 圆角矩形：四个角各打一段圆弧，直线段靠相邻圆弧的端点自然连起来。
func _add_round_rect(zone: String, rect: Rect2, corner: float, segments: int = 8) -> void:
	var r: float = minf(corner, minf(rect.size.x, rect.size.y) * 0.5)
	var centers: Array[Vector2] = [
		Vector2(rect.end.x - r, rect.position.y + r),
		Vector2(rect.end.x - r, rect.end.y - r),
		Vector2(rect.position.x + r, rect.end.y - r),
		Vector2(rect.position.x + r, rect.position.y + r),
	]
	var starts: Array[float] = [-PI * 0.5, 0.0, PI * 0.5, PI]
	var pts: PackedVector2Array = PackedVector2Array()
	for i: int in range(centers.size()):
		for j: int in range(segments + 1):
			var a: float = starts[i] + PI * 0.5 * float(j) / float(segments)
			pts.append(centers[i] + Vector2(cos(a), sin(a)) * r)
	_add_shape(zone, pts)
