extends RefCounted

## 用脚本常量引用飞行模型，不靠新增的全局 class_name：
## 新 class_name 要等编辑器扫一遍 global_script_class_cache.cfg 才生效，
## 而 dev/lint.tscn、冒烟、探针都是直接拿引擎跑的，不能因此编译不过。
const HeliFlightScript := preload("res://scripts/combat/heli_flight.gd")

## 支援直升机的连续飞行模型：进场 → 盘旋 → 离场共用一套每帧积分，不再拼接三段动画。
##
## 为什么重写：以前进场是一条 EASE_OUT 补间（到位那一刻速度已经趋近 0），盘旋是另一条
## 恒定角速度的转轴补间（一上来就有 2π×15/8 ≈ 11.8 m/s 的切向速度），姿态再用 0.5 秒
## 补间硬掰到侧飞。三段各用一套模型，接缝处速度方向、航向、坡度三样同时断，观感就是
## "停一下 → 横着冲 → 弹一下机头"。
##
## 现在整条航线是一条连续的"引导圆"：
##   径向误差  d = 到圆心的水平距离 − 盘旋半径
##   内切角    α = atan(GAIN · d)        远处 dx 大 → α 接近上限（几乎正对圆心切进来），
##                                       逼近圆时 α→0，航向自然转成切线
##   航向      = 盘旋切线方向朝圆心侧偏 α
## 这条引导场的好性质：d>0 时航向永远含有向内的分量、d<0 时向外，而 α 随 d→0 归零，
## 于是轨迹只是渐近贴圆，不会冲进圈里再兜回来——不需要 PID 调参，也没有过冲。
##
## 姿态全部由轨迹反算，不另设补间：
##   航向角速度 ω → 坡度 tanφ = v·ω/g（协调转弯，真实物理关系）
##   高度误差     → 垂直速度 → 俯仰角
## 离场仍然交给 HeliFlight.depart()（它本来就是协调转弯积分），起点姿态与盘旋严格连续。

## 进场巡航速度（米/秒）。15 米半径、34° 坡度下能飞的最大速度约 √(g·R·tan34°) ≈ 10 m/s，
## 所以 22 m/s 进场只能靠收油门贴圆；这也是真实直升机进螺旋航线前要减速的原因。
const APPROACH_SPEED := 22.0
## 松油门/加油门的速度变化率（米/秒²）。0.25g 量级，3 秒左右从巡航收到盘旋速度。
const APPROACH_DECEL := 4.0
## 引导增益：α = atan(GAIN·d)。0.12 时 d=100 米→85°（钳到 74°），d=8 米→44°，d=1 米→7°。
const GUIDE_GAIN := 0.12
## 内切角上限（约 74°）：再大就等于垂直撞向圆心，进场看着像俯冲而不是盘旋进场。
const GUIDE_MAX_ANGLE := 1.29
## 离圆多少米内开始从巡航速度收到盘旋速度。
const SLOW_WINDOW := 60.0
## 垂直速度上限（米/秒）与高度误差增益：34 米高差 5 秒左右压下来，俯仰约 15°。
const CLIMB_RATE := 7.0
const ALTITUDE_GAIN := 0.5
## 俯仰/坡度的平滑率（1/秒）：坡度跟着航向角速度走，数值微分的一点点毛刺在这里滤掉。
const PITCH_BLEND := 2.0
const BANK_BLEND := 8.0
## 判定"已经贴住盘旋圆"的容差（米）：进圈后才能开始扫射，否则枪口指向还在乱转。
const ORBIT_TOLERANCE := 4.0

var tree: SceneTree
var heli: Node3D
var center: Vector3
var exit_dir: Vector3
var orbit_dir: float
var radius: float
var altitude: float
var orbit_speed: float
var exit_distance: float
## 已经贴住盘旋圆（可以开火）
var in_orbit := false
## 离场飞完、机体已释放
var finished := false

var _pos := Vector3.ZERO
var _yaw := 0.0
var _pitch := 0.0
var _bank := 0.0
var _speed := APPROACH_SPEED
var _depart_requested := false


## 起飞：把机体摆到 start_pos，然后开始每帧积分。调用方持有 pilot，
## 通过 in_orbit / finished 两个标志跟它同步，不需要 await。
func begin(p_tree: SceneTree, p_heli: Node3D, p_center: Vector3, p_exit_dir: Vector3,
		p_orbit_dir: float, p_radius: float, p_altitude: float, p_orbit_speed: float,
		p_start_pos: Vector3, p_exit_distance: float) -> void:
	tree = p_tree
	heli = p_heli
	center = p_center
	exit_dir = p_exit_dir
	orbit_dir = 1.0 if p_orbit_dir >= 0.0 else -1.0
	radius = p_radius
	altitude = p_altitude
	orbit_speed = p_orbit_speed
	exit_distance = p_exit_distance
	_pos = p_start_pos
	_speed = APPROACH_SPEED
	var off := Vector2(p_start_pos.x - p_center.x, p_start_pos.z - p_center.z)
	_yaw = _guide_yaw(off.length() - p_radius)
	_pitch = atan2(_vertical_rate(), APPROACH_SPEED)
	_apply()
	_run()


## 请求离场：下一帧离开引导场，接 HeliFlight.depart() 的协调转弯飞出去。
func request_depart() -> void:
	_depart_requested = true


## 当前姿态与速度，给探针/调试用。
func state() -> Dictionary:
	var off := Vector2(_pos.x - center.x, _pos.z - center.z)
	return {
		"position": _pos,
		"yaw": _yaw,
		"pitch": _pitch,
		"bank": _bank,
		"speed": _speed,
		"orbit_error": off.length() - radius,
		"in_orbit": in_orbit,
	}


func _run() -> void:
	var last := Time.get_ticks_msec() / 1000.0
	while is_instance_valid(heli) and not _depart_requested:
		await tree.process_frame
		var now := Time.get_ticks_msec() / 1000.0
		var dt := minf(now - last, 0.05)
		last = now
		if dt <= 0.0:
			continue
		_step(dt)
	if not is_instance_valid(heli):
		finished = true
		return
	# 离场：姿态/速度都是当前的真实状态，depart() 从这里接着积分，接缝处不跳。
	await HeliFlightScript.depart(tree, heli, center, exit_dir, orbit_dir,
		maxf(orbit_speed, _speed), radius, exit_distance)
	finished = true


func _step(dt: float) -> void:
	var off := Vector2(_pos.x - center.x, _pos.z - center.z)
	var distance := maxf(off.length(), 0.001)
	var d := distance - radius
	# 速度：离圆远就巡航，逼近圆时线性收到盘旋速度（贴住圆时正好等于盘旋速度）。
	var speed_target := APPROACH_SPEED
	if d < SLOW_WINDOW:
		speed_target = orbit_speed + (APPROACH_SPEED - orbit_speed) \
			* clampf(d / SLOW_WINDOW, 0.0, 1.0)
	_speed = move_toward(_speed, speed_target, APPROACH_DECEL * dt)

	# 航向：引导场方向。航向角速度就是这个方向每帧转了多少。
	var new_yaw := _guide_yaw(d)
	var rate := wrapf(new_yaw - _yaw, -PI, PI) / dt
	_yaw = new_yaw

	# 坡度：协调转弯 tanφ = v·ω/g。机身因此永远朝转弯内侧倒，不会出现"平着飘"。
	var bank_limit := deg_to_rad(HeliFlightScript.MAX_BANK_DEG)
	var bank_target := clampf(atan(_speed * rate / HeliFlightScript.GRAVITY),
		-bank_limit, bank_limit)
	_bank = lerpf(_bank, bank_target, clampf(dt * BANK_BLEND, 0.0, 1.0))

	# 高度：按高度误差给垂直速度，俯仰跟着垂直速度走（爬升抬头、下压机头）。
	var vy := _vertical_rate()
	var pitch_target := atan2(vy, maxf(_speed, 1.0))
	_pitch = lerpf(_pitch, pitch_target, clampf(dt * PITCH_BLEND, 0.0, 1.0))

	# 前向 = 机头方向（机体局部 -Z），航向 yaw 对应 (-sin, 0, -cos)。
	_pos += Vector3(-sin(_yaw), 0.0, -cos(_yaw)) * _speed * dt
	_pos.y += vy * dt
	_apply()

	if not in_orbit and absf(d) < ORBIT_TOLERANCE and _speed <= orbit_speed + 3.0:
		in_orbit = true


## 引导场给的目标航向：盘旋切线朝圆心侧偏 α 之后的方向。
func _guide_yaw(d: float) -> float:
	var off := Vector2(_pos.x - center.x, _pos.z - center.z)
	var phi := atan2(off.y, off.x)
	var alpha := clampf(atan(GUIDE_GAIN * d), -GUIDE_MAX_ANGLE, GUIDE_MAX_ANGLE)
	# 切线方向（沿 orbit_dir 绕圆心）与向心方向，都在 XZ 平面里。
	var tangent := Vector2(-sin(phi), cos(phi)) * orbit_dir
	var inward := Vector2(-cos(phi), -sin(phi))
	var dir := (tangent * cos(alpha) + inward * sin(alpha))
	if dir.length() < 0.001:
		return _yaw
	dir = dir.normalized()
	return atan2(-dir.x, -dir.y)


func _vertical_rate() -> float:
	return clampf((altitude - _pos.y) * ALTITUDE_GAIN, -CLIMB_RATE, CLIMB_RATE)


func _apply() -> void:
	if not is_instance_valid(heli):
		return
	heli.global_position = _pos
	heli.rotation = Vector3(_pitch, _yaw, _bank)
