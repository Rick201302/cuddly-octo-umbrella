extends Node3D

## 直升机航线连续性：进场 → 盘旋 → 离场必须是同一条曲线，不能有「停一下 / 横着冲 / 弹机头」的接缝。
##
## 旧实现是三段拼的（EASE_OUT 直线补间 + pivot 匀速转 + 积分离场），两个接缝各跳一次：
## 到位那刻速度归零、转轴一上来就是 11.8 m/s 的切向速度还差 90° 航向、坡度 0→34° 硬跳。
## 现在整条航线由 HeliPilot 每帧积分，本探针逐帧采机体位姿验证这件事。
##
## 断言：
##   1) 单帧位移不跳变，也不出现「停住」的帧（接缝处速度不再归零）；
##   2) 单帧航向 / 坡度变化连续（不出现瞬间掰机头、弹坡度）；
##   3) 稳态盘旋半径 ≈ 15 米，坡度朝圆心压（协调转弯），机头对准速度方向（不侧滑）；
##   4) 进场在 Support.HELI_APPROACH_MAX 内贴住盘旋圆；
##   5) 离场从当前姿态接着飞：首帧位移 / 航向不跳。
##
## 用法: godot --headless --path . res://dev/heli_smooth_check.tscn

const PilotScript := preload("res://scripts/combat/heli_pilot.gd")

const RADIUS := 15.0
const ALTITUDE := 26.0
const ORBIT_SPEED := 9.0
## 进场起点：和实战一样，落点最近那条边外 50 米、再抬高 34 米。
const START := Vector3(115.0, 60.0, 0.0)
## 单帧位移上限：进场合速度上限 sqrt(22² + 7²) ≈ 23.1 m/s，60 帧下 0.38 米，留足余量。
const MAX_STEP := 2.0
## 单帧航向 / 坡度变化上限：60 帧下 12° ≈ 720°/秒，正常协调转弯只用到 30~60°/秒。
const MAX_DYAW_DEG := 12.0
const MAX_DBANK_DEG := 8.0

var failures := 0

var _heli: Node3D
var _pilot
var _prev := Vector3.ZERO
var _prev_yaw := 0.0
var _prev_bank := 0.0
var _phase := "approach"
var _max_step := 0.0
var _max_dyaw := 0.0
var _max_dbank := 0.0
var _still_run := 0
var _still_run_max := 0
## 进圈后先让它稳 1.5 秒再量半径/坡度：刚贴圆那几秒坡度还在从 0 爬到 29°，
## 半径也还在收（进圈容差 4 米），把这段算进"稳态"必然误报。
var _orbit_metrics := false
var _in_orbit_at := -1.0
var _orbit_error_max := 0.0
var _inward_min := 1.0
var _nose_min := 1.0
var _depart_step := 0.0
var _depart_dyaw := 0.0


func _ready() -> void:
	_heli = Node3D.new()
	_heli.name = "SmoothProbeHeli"
	add_child(_heli)
	_pilot = PilotScript.new()
	var t0 := Time.get_ticks_msec()
	_pilot.begin(get_tree(), _heli, Vector3.ZERO, Vector3.RIGHT, 1.0,
		RADIUS, ALTITUDE, ORBIT_SPEED, START, 150.0)
	_prev = _heli.global_position
	_prev_yaw = _heli.rotation.y
	_prev_bank = _heli.rotation.z

	# ---- 进场 + 盘旋：贴住圆之后再稳定 3 秒 ----
	var orbit_since := -1.0
	var deadline := Time.get_ticks_msec() + 40000
	while Time.get_ticks_msec() < deadline:
		await get_tree().process_frame
		_sample()
		var now := (Time.get_ticks_msec() - t0) / 1000.0
		if _pilot.in_orbit:
			if _in_orbit_at < 0.0:
				_in_orbit_at = now
				orbit_since = now
			if now - orbit_since > 1.5:
				_orbit_metrics = true
			if now - orbit_since > 4.5:
				break
	_report_continuity()

	if _in_orbit_at < 0.0:
		_fail("40 秒内没有贴住盘旋圆")
	elif _in_orbit_at <= Support.HELI_APPROACH_MAX:
		print("HELI_SMOOTH: 进场 %.1f 秒贴住盘旋圆 OK（上限 %s）" % [
			_in_orbit_at, str(Support.HELI_APPROACH_MAX)])
	else:
		_fail("进场用了 %.1f 秒，超过上限 %s" % [
			_in_orbit_at, str(Support.HELI_APPROACH_MAX)])
	if _orbit_error_max <= 2.0:
		print("HELI_SMOOTH: 稳态半径误差 ≤ %.2f 米 OK" % _orbit_error_max)
	else:
		_fail("稳态盘旋半径偏了 %.2f 米（应 ≤ 2.0）" % _orbit_error_max)
	if _inward_min >= 0.25:
		print("HELI_SMOOTH: 坡度朝圆心压（up·inward 最小 %.2f）OK" % _inward_min)
	else:
		_fail("坡度没有朝圆心压（up·inward 最小 %.2f，机身朝转弯外侧倒）" % _inward_min)
	if _nose_min >= 0.9:
		print("HELI_SMOOTH: 机头对准速度方向（最小 cos %.2f，不侧滑）OK" % _nose_min)
	else:
		_fail("机头与速度方向偏差过大（最小 cos %.2f）" % _nose_min)

	# ---- 离场：从当前姿态接着飞，首帧不许跳 ----
	_phase = "depart"
	_pilot.request_depart()
	var frames := 0
	while is_instance_valid(_heli) and not _pilot.finished and frames < 900:
		await get_tree().process_frame
		_sample()
		frames += 1
	if _pilot.finished:
		print("HELI_SMOOTH: 离场飞完并自毁 OK")
	else:
		_fail("离场没有在预期时间内飞完")
	if _depart_step <= MAX_STEP:
		print("HELI_SMOOTH: 离场首帧位移 %.2f 米（无跳变）OK" % _depart_step)
	else:
		_fail("离场首帧位移 %.2f 米，接缝跳了" % _depart_step)
	if _depart_dyaw <= MAX_DYAW_DEG:
		print("HELI_SMOOTH: 离场首帧航向变化 %.1f°（无掰机头）OK" % _depart_dyaw)
	else:
		_fail("离场首帧航向变化 %.1f°，像在掰机头" % _depart_dyaw)

	print("HELI_SMOOTH: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)


## 每帧采样：位移 / 航向 / 坡度连续性；盘旋期额外看半径、坡度方向、机头是否对准速度。
func _sample() -> void:
	if not is_instance_valid(_heli):
		return
	var pos := _heli.global_position
	var yaw := _heli.rotation.y
	var bank := _heli.rotation.z
	var step := pos.distance_to(_prev)
	var dyaw := absf(rad_to_deg(wrapf(yaw - _prev_yaw, -PI, PI)))
	var dbank := absf(rad_to_deg(wrapf(bank - _prev_bank, -PI, PI)))
	var move := Vector2(pos.x - _prev.x, pos.z - _prev.z)
	if _phase == "depart":
		if step > _depart_step:
			_depart_step = step
		if dyaw > _depart_dyaw:
			_depart_dyaw = dyaw
	else:
		if step > _max_step:
			_max_step = step
		if dyaw > _max_dyaw:
			_max_dyaw = dyaw
		if dbank > _max_dbank:
			_max_dbank = dbank
		# 连续 0 位移的帧：接缝处"停一下"就是这个特征（单帧 0 是 dt 取整，不算）。
		if step < 0.0005 and _max_step > 0.0:
			_still_run += 1
			_still_run_max = maxi(_still_run_max, _still_run)
		else:
			_still_run = 0
		# 盘旋稳态姿态：半径、坡度方向、机头方向。
		if _orbit_metrics and move.length() > 0.01:
			var state: Dictionary = _pilot.state()
			_orbit_error_max = maxf(_orbit_error_max, absf(float(state["orbit_error"])))
			var inward := -Vector2(pos.x, pos.z).normalized()
			var up: Vector3 = _heli.global_transform.basis.y
			_inward_min = minf(_inward_min, Vector2(up.x, up.z).dot(inward))
			# 机头 = 机体局部 -Z；只比水平分量，俯仰不参与。
			var nose := -_heli.global_transform.basis.z
			_nose_min = minf(_nose_min, Vector2(nose.x, nose.z).normalized().dot(move.normalized()))
	_prev = pos
	_prev_yaw = yaw
	_prev_bank = bank


func _report_continuity() -> void:
	if _max_step <= MAX_STEP:
		print("HELI_SMOOTH: 进场+盘旋单帧位移最大 %.2f 米（无跳变）OK" % _max_step)
	else:
		_fail("单帧位移最大 %.2f 米，航线有跳变" % _max_step)
	if _still_run_max <= 1:
		print("HELI_SMOOTH: 没有「停住」（最长静止 %d 帧）OK" % _still_run_max)
	else:
		_fail("连续 %d 帧原地不动，像是接缝处停了" % _still_run_max)
	if _max_dyaw <= MAX_DYAW_DEG:
		print("HELI_SMOOTH: 单帧航向变化最大 %.1f°（无掰机头）OK" % _max_dyaw)
	else:
		_fail("单帧航向变化 %.1f°，像在瞬间掰机头" % _max_dyaw)
	if _max_dbank <= MAX_DBANK_DEG:
		print("HELI_SMOOTH: 单帧坡度变化最大 %.1f°（无弹坡度）OK" % _max_dbank)
	else:
		_fail("单帧坡度变化 %.1f°，坡度是弹过去的" % _max_dbank)


func _fail(message: String) -> void:
	push_error("HELI_SMOOTH: " + message)
	failures += 1
