class_name LobbyBackdrop
extends Control

## 大厅 / 部署台的背景场景：几个程序化绘制的可动场景，自动轮播。
##
## 全部用 _draw() 画矢量线条和色块，不用任何贴图、渐变或着色器：
## 既保持 2000 年代菜单那种"平面 + 直线"的观感，又比一张静态封面有生气。
## 绘制内容整体压在低亮度上，文字永远比背景亮，菜单可读性优先。
##
## 场景清单：
##   0 雷达扫描    —— 同心环 + 旋转扫描线 + 闪烁目标点
##   1 夜间天际线  —— 视差楼群剪影 + 探照灯光柱 + 飞行器航灯
##   2 等高线地形  —— 缓慢平移的等高线 + 测绘网格 + 移动标定十字
##   3 夜间公路    —— 透视路面向后流动 + 车队尾灯 + 远山
##
## 每个场景停留 SCENE_HOLD 秒，切换时 SCENE_FADE 秒线性淡入淡出（不用缓动）。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

const SCENE_COUNT := 4
## 单个场景停留时长（秒）。
const SCENE_HOLD := 18.0
## 淡入淡出时长（秒）。
const SCENE_FADE := 1.6

## 背景底色：和面板底同族但更暗，线条才能压得住。
const C_BASE := Color(0.02, 0.03, 0.04, 1.0)
## 远景线条：最弱。
const C_FAR := Color(0.09, 0.115, 0.14, 1.0)
## 中景线条。
const C_MID := Color(0.14, 0.175, 0.21, 1.0)
## 近景线条 / 主要图形。
const C_NEAR := Color(0.20, 0.25, 0.30, 1.0)
## 强调：只给"活的"东西用（扫描线、探照灯、尾灯、当前标定点）。
const C_ACCENT := Color(0.96, 0.71, 0.24, 1.0)

var _time := 0.0
var _scene := 0
## 是否给左侧菜单区压暗。大厅要（左栏菜单），部署台不要（全宽内容）。
var menu_scrim := true
## 当前场景已播放的秒数。
var _held := 0.0
## 上一场景在淡出阶段继续画，保证切换不是硬切。
var _prev_scene := -1
var _prev_alpha := 0.0
var _rng := RandomNumberGenerator.new()

## 每个场景的随机种子数据：只生成一次，避免每帧重算导致抖动。
var _skyline: Array = []
var _blips: Array = []
var _contours: Array = []
var _traffic: Array = []


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_rng.seed = 20261204
	_gen_skyline()
	_gen_blips()
	_gen_contours()
	_gen_traffic()


func _process(delta: float) -> void:
	if not is_visible_in_tree():
		return
	_time += delta
	_held += delta
	if _held >= SCENE_HOLD:
		_held = 0.0
		_prev_scene = _scene
		_prev_alpha = 1.0
		_scene = (_scene + 1) % SCENE_COUNT
	queue_redraw()


## 当前场景的显示权重：淡入阶段从 0 线性升到 1。
func _fade_in() -> float:
	return clampf(_held / SCENE_FADE, 0.0, 1.0)


func _draw() -> void:
	var view := size
	if view.x <= 1.0 or view.y <= 1.0:
		return
	draw_rect(Rect2(Vector2.ZERO, view), C_BASE)
	var cur := _fade_in()
	if _prev_scene >= 0 and _prev_alpha > 0.0:
		_draw_scene(_prev_scene, view, _prev_alpha)
		# 上一场景在本次淡入期间线性退场。
		_prev_alpha = maxf(0.0, 1.0 - cur)
	if cur > 0.0:
		_draw_scene(_scene, view, cur)
	_draw_menu_scrim(view)


## 菜单区压暗：左栏是菜单，背景图形再好看也不能跟文字抢。
## 用几层逐渐收窄的半透明色块叠出阶梯式衰减——不做平滑渐变，保持平面感。
## 部署台是全宽布局，不需要这层，关掉即可。
func _draw_menu_scrim(view: Vector2) -> void:
	if not menu_scrim:
		return
	var bands := 6
	for i in bands:
		var width := view.x * 0.70 * (1.0 - float(i) / float(bands))
		draw_rect(Rect2(0.0, 0.0, width, view.y), Color(C_BASE.r, C_BASE.g, C_BASE.b, 0.20))


## 画一个场景。alpha 是整体亮度权重：切换时靠它淡入淡出。
func _draw_scene(id: int, view: Vector2, alpha: float) -> void:
	match id:
		0:
			_draw_radar(view, alpha)
		1:
			_draw_skyline(view, alpha)
		2:
			_draw_contours(view, alpha)
		3:
			_draw_highway(view, alpha)


# ================================================================ 场景 0：雷达扫描

func _gen_blips() -> void:
	_blips.clear()
	for i in 9:
		_blips.append({
			"angle": _rng.randf_range(0.0, TAU),
			"radius": _rng.randf_range(0.18, 0.92),
			"phase": _rng.randf_range(0.0, 1.0),
			"drift": _rng.randf_range(-0.05, 0.05),
		})


func _draw_radar(size: Vector2, alpha: float) -> void:
	# 雷达盘放在右侧：左栏是菜单，右侧留给背景图形，两边不抢。
	var center := Vector2(size.x * 0.70, size.y * 0.52)
	var radius := minf(size.x, size.y) * 0.40
	var col_ring := _fade(C_MID, alpha)
	var col_ring_far := _fade(C_FAR, alpha)

	for i in 5:
		var r := radius * (float(i + 1) / 5.0)
		draw_arc(center, r, 0.0, TAU, 72, col_ring if i == 4 else col_ring_far, 1.0, false)
	# 十字与 45° 斜线。
	for k in 8:
		var a := TAU * float(k) / 8.0
		var dir := Vector2(cos(a), sin(a))
		draw_line(center + dir * radius * 0.08, center + dir * radius, col_ring_far, 1.0, false)
	draw_circle(center, 3.0, col_ring)

	# 扫描线：匀速旋转，尾迹用几段逐渐变淡的扇形叠出来。
	var sweep := fmod(_time * 0.9, TAU)
	for i in 14:
		var tail := sweep - float(i) * 0.045
		var strength := (1.0 - float(i) / 14.0) * 0.30 * alpha
		var c := Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, strength)
		draw_line(center, center + Vector2(cos(tail), sin(tail)) * radius, c, 2.0, false)

	# 目标点：扫描线扫过时亮一下，然后慢慢暗下去。
	for b: Dictionary in _blips:
		var ang := float(b["angle"]) + float(b["drift"]) * _time
		var r := float(b["radius"]) * radius
		var pos := center + Vector2(cos(ang), sin(ang)) * r
		var since := fposmod(sweep - ang, TAU) / TAU
		var glow := clampf(1.0 - since * 2.2, 0.0, 1.0)
		var a := (0.16 + 0.84 * glow) * alpha
		draw_circle(pos, 2.5 + 2.0 * glow, Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, a))
		if glow > 0.6:
			draw_arc(pos, 8.0, 0.0, TAU, 24,
				Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, (glow - 0.6) * 1.2 * alpha), 1.0, false)


# ================================================================ 场景 1：夜间天际线

func _gen_skyline() -> void:
	_skyline.clear()
	# 三层视差：远层楼多而矮，近层楼少而高。
	for layer in 3:
		var buildings: Array = []
		var x := -40.0
		while x < 2200.0:
			var w := _rng.randf_range(46.0, 110.0) * (1.0 + float(layer) * 0.35)
			var h := _rng.randf_range(60.0, 190.0) * (0.55 + float(layer) * 0.45)
			var windows: Array = []
			var cols := int(w / 16.0)
			var rows := int(h / 22.0)
			for cx in cols:
				for ry in rows:
					if _rng.randf() < 0.24:
						windows.append(Vector2i(cx, ry))
			buildings.append({"x": x, "w": w, "h": h, "windows": windows,
				"blink": _rng.randf_range(0.0, 6.0)})
			x += w + _rng.randf_range(4.0, 22.0)
		_skyline.append(buildings)


func _draw_skyline(size: Vector2, alpha: float) -> void:
	var horizon := size.y * 0.80
	# 远处一道低矮山脊线。
	var ridge := PackedVector2Array()
	var steps := 48
	for i in steps + 1:
		var t := float(i) / float(steps)
		var y := horizon - 26.0 - 18.0 * sin(t * 5.2 + 1.3) - 9.0 * sin(t * 13.0)
		ridge.append(Vector2(t * size.x, y))
	draw_polyline(ridge, _fade(C_FAR, alpha), 1.0, false)

	# 探照灯：两束光柱缓慢摆动，从地平线往上打。
	for i in 2:
		var base := Vector2(size.x * (0.58 + 0.22 * float(i)), horizon)
		var swing := sin(_time * (0.22 + 0.07 * float(i)) + float(i) * 2.1) * 0.55
		var dir := Vector2(sin(swing), -cos(swing))
		var length := size.y * 0.95
		var spread := 0.055
		var left := base + dir.rotated(-spread) * length
		var right := base + dir.rotated(spread) * length
		var beam := Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, 0.055 * alpha)
		draw_colored_polygon(PackedVector2Array([base, left, right]), beam)

	for layer in 3:
		var depth := float(layer)
		var parallax := 6.0 + depth * 9.0
		var offset := fmod(_time * parallax, 2400.0)
		var fill := _fade(C_BASE.lerp(C_FAR, 0.35 + depth * 0.18), alpha)
		var edge := _fade(C_FAR.lerp(C_NEAR, depth * 0.42), alpha)
		var buildings: Array = _skyline[layer]
		for b: Dictionary in buildings:
			var bx := fposmod(float(b["x"]) - offset + 2400.0, 2400.0) - 200.0
			if bx > size.x + 40.0:
				continue
			var bw := float(b["w"])
			var bh := float(b["h"])
			var top := horizon - bh
			draw_rect(Rect2(bx, top, bw, bh), fill)
			draw_line(Vector2(bx, top), Vector2(bx + bw, top), edge, 1.0, false)
			draw_line(Vector2(bx, top), Vector2(bx, horizon), edge, 1.0, false)
			# 亮窗：整栋楼共用一个闪烁相位，少数窗随机明灭。
			var blink := float(b["blink"])
			for win: Vector2i in b["windows"]:
				var wx := bx + 6.0 + float(win.x) * 16.0
				var wy := top + 8.0 + float(win.y) * 22.0
				if wx > bx + bw - 10.0 or wy > horizon - 12.0:
					continue
				var lit := 0.5 + 0.5 * sin(_time * 0.6 + blink + float(win.x * 7 + win.y * 13))
				var wa := (0.10 + 0.30 * lit) * alpha
				draw_rect(Rect2(wx, wy, 7.0, 10.0),
					Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, wa))

	# 地平线本身。
	draw_line(Vector2(0.0, horizon), Vector2(size.x, horizon), _fade(C_NEAR, alpha), 1.0, false)

	# 高空航灯：一架慢速飞过的飞行器，红灯规律闪烁。
	var plane_x := fposmod(_time * 26.0 + size.x * 0.4, size.x * 1.4) - size.x * 0.2
	var plane_y := size.y * 0.16 + sin(_time * 0.3) * 6.0
	var blink := 1.0 if fmod(_time, 1.2) < 0.18 else 0.18
	draw_circle(Vector2(plane_x, plane_y), 2.5,
		Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, blink * alpha))
	draw_line(Vector2(plane_x - 22.0, plane_y), Vector2(plane_x + 22.0, plane_y),
		_fade(C_MID, alpha), 1.0, false)


# ================================================================ 场景 2：等高线地形

func _gen_contours() -> void:
	_contours.clear()
	# 每条等高线是一圈闭合曲线：半径 + 若干谐波，绘制时按时间缓慢平移。
	for i in 7:
		var harmonics: Array = []
		for k in 4:
			harmonics.append({
				"freq": float(k + 2),
				"amp": _rng.randf_range(0.04, 0.16) / float(k + 1),
				"phase": _rng.randf_range(0.0, TAU),
			})
		_contours.append({
			"cx": _rng.randf_range(0.15, 0.85),
			"cy": _rng.randf_range(0.20, 0.80),
			"r": 0.08 + float(i) * 0.055,
			"harmonics": harmonics,
		})


func _draw_contours(size: Vector2, alpha: float) -> void:
	# 测绘网格：整屏缓慢向左上平移。
	var grid := 64.0
	var shift := Vector2(fmod(_time * 9.0, grid), fmod(_time * 5.0, grid))
	var col_grid := _fade(C_FAR, alpha)
	var x := -grid + shift.x
	while x < size.x + grid:
		draw_line(Vector2(x, 0.0), Vector2(x, size.y), col_grid, 1.0, false)
		x += grid
	var y := -grid + shift.y
	while y < size.y + grid:
		draw_line(Vector2(0.0, y), Vector2(size.x, y), col_grid, 1.0, false)
		y += grid

	var scale := minf(size.x, size.y)
	for idx in _contours.size():
		var c: Dictionary = _contours[idx]
		var center := Vector2(float(c["cx"]) * size.x, float(c["cy"]) * size.y)
		center += Vector2(-_time * 4.0, -_time * 2.2)
		center.x = fposmod(center.x + size.x * 0.3, size.x * 1.6) - size.x * 0.3
		var base_r := float(c["r"]) * scale
		var points := PackedVector2Array()
		var segs := 96
		for s in segs + 1:
			var a := TAU * float(s) / float(segs)
			var r := base_r
			for h: Dictionary in c["harmonics"]:
				r += base_r * float(h["amp"]) * sin(a * float(h["freq"]) + float(h["phase"]))
			points.append(center + Vector2(cos(a), sin(a) * 0.62) * r)
		var col := _fade(C_MID if idx % 2 == 0 else C_FAR, alpha)
		draw_polyline(points, col, 1.0, false)

	# 标定十字：一个沿等高线区域缓慢巡游的测量点。
	var mark := Vector2(
		size.x * 0.70 + cos(_time * 0.13) * size.x * 0.12,
		size.y * 0.50 + sin(_time * 0.17) * size.y * 0.16)
	var ma := 0.75 * alpha
	draw_line(mark + Vector2(-16.0, 0.0), mark + Vector2(16.0, 0.0),
		Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, ma), 1.0, false)
	draw_line(mark + Vector2(0.0, -16.0), mark + Vector2(0.0, 16.0),
		Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, ma), 1.0, false)
	draw_arc(mark, 9.0, 0.0, TAU, 24,
		Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, ma), 1.0, false)


# ================================================================ 场景 3：夜间公路

func _gen_traffic() -> void:
	_traffic.clear()
	for i in 7:
		_traffic.append({
			"lane": _rng.randi_range(0, 1),
			"z": _rng.randf(),
			"speed": _rng.randf_range(0.10, 0.18),
		})


func _draw_highway(size: Vector2, alpha: float) -> void:
	var horizon := size.y * 0.46
	var vanish := Vector2(size.x * 0.68, horizon)
	var bottom := size.y
	var half_w := size.x * 0.42

	# 远山。
	var ridge := PackedVector2Array()
	for i in 41:
		var t := float(i) / 40.0
		var y := horizon - 20.0 - 30.0 * absf(sin(t * 4.1 + 0.6)) - 12.0 * sin(t * 11.0)
		ridge.append(Vector2(t * size.x, y))
	draw_polyline(ridge, _fade(C_FAR, alpha), 1.0, false)
	draw_line(Vector2(0.0, horizon), Vector2(size.x, horizon), _fade(C_MID, alpha), 1.0, false)

	# 路面两侧边线。
	var left_bottom := Vector2(vanish.x - half_w, bottom)
	var right_bottom := Vector2(vanish.x + half_w, bottom)
	draw_line(vanish, left_bottom, _fade(C_NEAR, alpha), 1.0, false)
	draw_line(vanish, right_bottom, _fade(C_NEAR, alpha), 1.0, false)

	# 车道虚线：沿透视向观察者流动，越近越长越亮。
	var speed := 0.55
	for lane in 3:
		var lane_t := float(lane) / 2.0
		var base := left_bottom.lerp(right_bottom, lane_t)
		for k in 12:
			var z := fposmod(float(k) / 12.0 + _time * speed, 1.0)
			# z 从 0（地平线）到 1（屏幕底），用平方拉开透视。
			var z0 := z * z
			var z1 := minf(1.0, (z + 0.05) * (z + 0.05))
			var p0 := vanish.lerp(base, z0)
			var p1 := vanish.lerp(base, z1)
			var a := clampf(z * 1.4, 0.0, 1.0) * alpha
			draw_line(p0, p1, _fade(C_NEAR, a), 1.0 + z * 2.0, false)

	# 横向路面标线：等间距、随时间向观察者推。
	for k in 10:
		var z := fposmod(float(k) / 10.0 + _time * speed * 0.6, 1.0)
		var zz := z * z
		var l := vanish.lerp(left_bottom, zz)
		var r := vanish.lerp(right_bottom, zz)
		draw_line(l, r, _fade(C_FAR, clampf(z * 1.2, 0.0, 1.0) * alpha), 1.0, false)

	# 车队尾灯：每辆车一对亮点，远小近大。
	for car: Dictionary in _traffic:
		var z := fposmod(float(car["z"]) + _time * float(car["speed"]), 1.0)
		var zz := z * z
		var lane_t := 0.30 if int(car["lane"]) == 0 else 0.70
		var base := left_bottom.lerp(right_bottom, lane_t)
		var pos := vanish.lerp(base, zz)
		var gap := 5.0 + zz * 34.0
		var r := 1.2 + zz * 5.0
		var a := clampf(z * 1.6, 0.0, 1.0) * alpha
		var col := Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, a)
		draw_circle(pos + Vector2(-gap, 0.0), r, col)
		draw_circle(pos + Vector2(gap, 0.0), r, col)

	# 路灯：沿右侧等距排列，灯杆高度随透视变化。
	for k in 8:
		var z := fposmod(float(k) / 8.0 + _time * speed * 0.35, 1.0)
		var zz := z * z
		var foot := vanish.lerp(right_bottom, zz)
		var pole := 14.0 + zz * 150.0
		var top := foot + Vector2(0.0, -pole)
		draw_line(foot, top, _fade(C_MID, clampf(z * 1.5, 0.0, 1.0) * alpha), 1.0, false)
		draw_line(top, top + Vector2(-pole * 0.22, 0.0),
			_fade(C_MID, clampf(z * 1.5, 0.0, 1.0) * alpha), 1.0, false)
		draw_circle(top + Vector2(-pole * 0.22, 0.0), 1.5 + zz * 3.5,
			Color(C_ACCENT.r, C_ACCENT.g, C_ACCENT.b, clampf(z * 1.3, 0.0, 1.0) * 0.55 * alpha))


# ================================================================ 工具

## 把颜色按 alpha 压暗：切换场景时用它做线性淡入淡出。
func _fade(color: Color, alpha: float) -> Color:
	return Color(color.r, color.g, color.b, color.a * clampf(alpha, 0.0, 1.0))


## 手动切到指定场景（调试 / 截图用）。
func show_scene(index: int) -> void:
	_prev_scene = -1
	_prev_alpha = 0.0
	_scene = posmod(index, SCENE_COUNT)
	_held = SCENE_FADE
	queue_redraw()


## 当前场景编号。
func current_scene() -> int:
	return _scene
