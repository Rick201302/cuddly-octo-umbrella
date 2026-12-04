class_name DownedMinigame
extends Control

## 倒地自救小游戏：一根指针绕圈转，转到绿色扇区里按一下就算一次。
## 每失败一次扇区收窄、转速加快，所以拖得越久越难按。
## 成功次数够了自己爬起来，不需要外部再判定。

signal succeeded
signal failed

## 需要的成功次数。两次很克制：倒地本来就只有三十秒，还要留时间给队友救。
const NEED_HITS := 2
## 起始转速（弧度/秒）与每次失败后的加速。
const BASE_SPEED := 2.6
const SPEED_STEP := 0.55
## 起始扇区半角与每次失败后的收窄量。
const BASE_HALF := 0.52
const HALF_STEP := 0.08
const MIN_HALF := 0.16

var _angle := 0.0
var _speed := BASE_SPEED
var _zone := 0.0
var _half := BASE_HALF
var _hits := 0
## 判定后的短暂冷却，避免一次按键被算成两下。
var _cool := 0.0
var _flash := 0.0
var _flash_ok := false


func _ready() -> void:
	# anchors 和 offsets 都要铺满：父节点是 CanvasLayer 而不是 Control，
	# 只设 anchors 的话 size 会留在 (0,0)，_draw 的 center 就成了原点——
	# 圆盘会跑出屏幕外或缩到角落，而不是正中间。
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_zone = randf() * TAU


func _process(delta: float) -> void:
	_angle = fmod(_angle + _speed * delta, TAU)
	if _cool > 0.0:
		_cool = maxf(0.0, _cool - delta)
	if _flash > 0.0:
		_flash = maxf(0.0, _flash - delta)
	queue_redraw()


func _input(event: InputEvent) -> void:
	if _cool > 0.0:
		return
	var pressed := false
	if event.is_action_pressed("interact"):
		pressed = true
	elif event is InputEventKey and event.pressed and not event.echo \
			and (event as InputEventKey).physical_keycode == KEY_SPACE:
		pressed = true
	if not pressed:
		return
	accept_event()
	_judge()


func _judge() -> void:
	_cool = 0.28
	var diff := absf(wrapf(_angle - _zone, -PI, PI))
	if diff <= _half:
		_hits += 1
		_flash_ok = true
		_flash = 0.25
		if _hits >= NEED_HITS:
			succeeded.emit()
			return
		# 成功后换一个扇区位置，别让人记位置。
		_zone = randf() * TAU
	else:
		_flash_ok = false
		_flash = 0.25
		# 失败就变难：扇区更窄、指针更快。
		_half = maxf(MIN_HALF, _half - HALF_STEP)
		_speed += SPEED_STEP
		failed.emit()


func _draw() -> void:
	var center := size * 0.5
	var radius := minf(size.x, size.y) * 0.26
	if radius < 40.0:
		radius = 40.0
	# 底环
	draw_arc(center, radius, 0.0, TAU, 96, Color(0.16, 0.16, 0.17, 0.86), 10.0, true)
	# 绿色判定扇区
	var ok_color := Color(0.36, 0.78, 0.42, 0.95)
	if _flash > 0.0:
		ok_color = Color(0.55, 1.0, 0.6, 1.0) if _flash_ok else Color(0.95, 0.35, 0.30, 1.0)
	draw_arc(center, radius, _zone - _half, _zone + _half, 24, ok_color, 10.0, true)
	# 指针
	var tip := center + Vector2(cos(_angle), sin(_angle)) * (radius + 15.0)
	var back := center + Vector2(cos(_angle), sin(_angle)) * (radius - 15.0)
	draw_line(back, tip, Color(0.96, 0.96, 0.94, 1.0), 3.0, true)
	# 已成功次数：环内小圆点，避免写文字。
	for i in range(NEED_HITS):
		var dot := center + Vector2(0, (i - (NEED_HITS - 1) * 0.5) * 18.0)
		var on := i < _hits
		draw_circle(dot, 4.0, Color(0.36, 0.78, 0.42, 0.95) if on else Color(0.30, 0.30, 0.32, 0.9))
