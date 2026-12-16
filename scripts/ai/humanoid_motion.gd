extends RefCounted

## 程序化人形动画层：状态机 + 弹簧，只产出「躯干/头/腿该是多少」，不碰骨骼底层数学。
##
## 分工：
##   - HumanoidRig 负责把姿态量写进骨骼（关节角、骨盆偏移、腿折叠）。
##   - 本文件负责「该摆多少」：速度 → 步频/摆幅/前倾，受击 → 冲量晃动，
##     换弹 → 躯干下沉侧转，死亡 → 倒地过渡进度。
##
## 为什么要有这一层：旧版 enemy.gd 直接 lerp 到目标角再写骨骼，是没有惯性的
## 位置插值 —— 停下就立刻定住、被子弹打中身体纹丝不动，3A 感全无。这里所有
## 连续量都过一遍二阶阻尼弹簧（半隐式欧拉），加速度、过冲、回摆都自然出现。
##
## 手臂和枪故意不在这套骨架里（见 humanoid_rig.gd 顶部注释）：动画层只驱动
## pelvis / spine / head / 两条腿，绝不动枪口 Marker 和护甲板。
##
## 每帧零分配：弹簧池是 PackedFloat32Array，所有量都是值类型，不 new 对象、
## 不拼字符串、不碰节点查询。调用方（enemy.gd）每帧只做 update + apply_to。

## 状态机。速度阈值带迟滞：卡在阈值上时不会来回抖（走路/站立切换不闪）。
enum Mode {
	IDLE = 0,
	WALK = 1,
	RUN = 2,
	SPRINT = 3,
	DEAD = 4,
}

## 弹簧槽位。加槽位要同时改 SPRING_COUNT，否则 _spr_pos 越界。
const SPRING_COUNT := 14
const S_SP_PITCH := 0
const S_SP_ROLL := 1
const S_SP_YAW := 2
const S_BOB := 3
const S_SWAY_FWD := 4
const S_SWAY_LAT := 5
const S_HEAD_X := 6
const S_HEAD_Y := 7
const S_HEAD_Z := 8
const S_HIT_PITCH := 9
const S_HIT_ROLL := 10
const S_CROUCH := 11
const S_MOVE := 12
const S_RELOAD := 13

## —— 弹簧参数：omega 是固有频率（越大越硬），zeta 是阻尼比（<1 才有回摆） —— ##
## 躯干：偏硬、接近临界阻尼。跟着速度变化走，但不许晃成一条软面条。
const SPR_TORSO_OMEGA := 12.0
const SPR_TORSO_ZETA := 0.82
## 骨盆 sway：比躯干软，重心横移和前后惯性看得见一点余量。
const SPR_SWAY_OMEGA := 7.0
const SPR_SWAY_ZETA := 0.55
## 上下颠簸：最硬，台阶感和落地的重量靠它。
const SPR_BOB_OMEGA := 16.0
const SPR_BOB_ZETA := 0.72
## 受击冲量：阻尼比故意低（0.32），被打中会晃两下再收住，不是慢慢缩回去。
const SPR_HIT_OMEGA := 9.0
const SPR_HIT_ZETA := 0.32
## 头：跟得比躯干快一点点，看人时先转头再转身体。
const SPR_HEAD_OMEGA := 11.0
const SPR_HEAD_ZETA := 0.9
## 蹲/换弹这类「模式切换」量：偏慢，让过渡有呼吸感。
const SPR_MODE_OMEGA := 9.0
const SPR_MODE_ZETA := 0.9

## —— 步态参数 —— ##
## 速度低于这个值算站住（改状态机时带 0.7 倍迟滞）。
const IDLE_SPEED := 0.35
## 迈步相位角速度：基础值 + 速度系数（米/秒 → rad/秒）。人越快步频越高。
const STRIDE_BASE := 3.0
const STRIDE_PER_SPEED := 1.55
## 冲刺步频再乘一点；蹲着走步子碎，乘一个小系数。
const SPRINT_STRIDE_MULT := 1.18
const CROUCH_STRIDE_MULT := 0.82
## 大腿摆动峰值（弧度）：走 vs 跑。跑起来步子大得多。
const SWING_WALK := 0.34
const SWING_RUN := 0.58
## 步态膝屈峰值（弧度）。跑起来腿抬得高，膝折得更多。
const KNEE_WALK := 0.42
const KNEE_RUN := 0.72
## 骨盆上下颠簸幅度（米）：一个步幅里身体沉一次。
const BOB_WALK := 0.016
const BOB_RUN := 0.030
## 骨盆左右重心转移 + 顺着步态的躯干侧倾/髋部扭转（弧度）。
const SWAY_LAT := 0.028
const SWAY_ROLL := 0.09
const HIP_YAW := 0.075
## 侧向速度带来的重心滞后（每 m/s 换算成米）与上限。
const SWAY_LAT_PER_VEL := 0.008
const SWAY_LAT_MAX := 0.030
## 前后惯性：加速度换算成骨盆前后位移的上限（米）。
const SWAY_FWD_PER_ACC := 0.0016
const SWAY_FWD_MAX := 0.030

## —— 姿态参数 —— ##
## 每 m/s 前倾多少（弧度）：跑起来身体压向速度方向。
const LEAN_PER_SPEED := 0.042
## 冲刺额外前倾。跑得越猛压得越低。
const SPRINT_LEAN := 0.14
## 蹲下时的躯干前倾（负 = 前倾，见下面的符号约定）。
const CROUCH_TORSO := -0.22
## 换弹时躯干前倾/侧转的幅度（w=1 时的满量）。
const RELOAD_TORSO_PITCH := -0.16
const RELOAD_TORSO_ROLL := 0.10
## 受击晃动的最大倾角（弧度，约 23°）。再多就像骨折了。
const HIT_MAX := 0.40
## 受击冲量初速：正面/背面（pitch）比侧面（roll）更明显。
const HIT_PITCH_VEL := 7.0
const HIT_ROLL_VEL := 5.0
## 把「自己速度大小」映射成 0..1 的参考速度（跑起来的样子）。
const RUN_SPEED_REF := 4.4
## 倒地过渡时长（秒）。enemy.gd 用它算 set_death_collapse 的 t。
const DEATH_TIME := 0.45

## 符号约定（和 humanoid_rig.gd 一致，别搞反）：
##   pitch > 0 = 后仰（绕 +X 正角把 -Z 抬向 +Y），pitch < 0 = 前倾；
##   roll 绕 +Z，正值让身体倒向自己的左侧；
##   yaw 绕 +Y；角色朝向是 -Z。
## 所以「往前冲」写负 pitch，「被背后打中」写正 pitch。

## 当前状态（外部只读）。
var mode: int = Mode.IDLE
## 踏步相位（0..TAU）。由本层积分，调用方不再自己累加：
## 摆幅／步频都归这里管，外面再算一次相位会两边打架。
var step_phase := 0.0

## 弹簧池：位置与速度。索引见 S_* 常量。
var _spr_pos := PackedFloat32Array()
var _spr_vel := PackedFloat32Array()

## 上一帧沿朝向的速度分量，用来近似加速度（前后惯性）。
var _last_v_fwd := 0.0
## 本帧实际用的帧时长（收紧后），apply_to 传给 rig 做帧率无关的平滑。
var _dt := 1.0 / 60.0
## 本帧水平速度（length），状态机与摆幅都用它。
var _speed := 0.0
## 头要看的点（骨架局部坐标）。由 set_look_target 写，弹簧平滑后交给 rig。
var _look_local := Vector3(0.0, 1.56, -5.0)
## 死亡过渡进度 0→1（线性时间，缓动在 rig 的 set_death_collapse 里做）。
var _death_t := 0.0

## 本帧算出来、准备写给 rig 的量（注释里说明单位/正负）。
var _sp_pitch := 0.0
var _sp_roll := 0.0
var _sp_yaw := 0.0
var _bob := 0.0
var _sway_fwd := 0.0
var _sway_lat := 0.0
var _swing_l := 0.0
var _swing_r := 0.0
var _knee_l := 0.0
var _knee_r := 0.0
var _head_target := Vector3(0.0, 1.56, -5.0)
var _reload_w := 0.0


func _init() -> void:
	_spr_pos.resize(SPRING_COUNT)
	_spr_vel.resize(SPRING_COUNT)
	reset()


## 复用到新角色（对象池）时调用：弹簧归零、相位归零、死亡进度归零。
func reset() -> void:
	for i in SPRING_COUNT:
		_spr_pos[i] = 0.0
		_spr_vel[i] = 0.0
	mode = Mode.IDLE
	step_phase = 0.0
	_speed = 0.0
	_last_v_fwd = 0.0
	_death_t = 0.0
	_look_local = Vector3(0.0, 1.56, -5.0)
	_sp_pitch = 0.0
	_sp_roll = 0.0
	_sp_yaw = 0.0
	_bob = 0.0
	_sway_fwd = 0.0
	_sway_lat = 0.0
	_swing_l = 0.0
	_swing_r = 0.0
	_knee_l = 0.0
	_knee_r = 0.0
	_head_target = _look_local
	_reload_w = 0.0


## 指定头要看的点：骨架局部坐标（enemy.gd 用 body_root.to_local(目标 + 胸高) 得到）。
func set_look_target(local_point: Vector3) -> void:
	_look_local = local_point


## 受击冲量：dir_local 是「子弹飞的方向」在骨架局部坐标下的方向（单位向量）。
## 只给弹簧初速度，不直接改姿态 —— 这样晃动是带阻尼回摆的，而不是瞬间歪一下就定住。
func add_hit(dir_local: Vector3, strength: float) -> void:
	if _death_t > 0.0:
		return
	var s := clampf(strength, 0.0, 1.0)
	var dir := dir_local
	if dir.length_squared() > 0.000001:
		dir = dir.normalized()
	# 从背后打来（dir.z > 0）→ 躯干被打得往后仰（+pitch）；
	# 从右侧打来（dir.x > 0）→ 躯干被推向左侧（roll 取负）。
	_spr_vel[S_HIT_PITCH] += dir.z * HIT_PITCH_VEL * s
	_spr_vel[S_HIT_ROLL] -= dir.x * HIT_ROLL_VEL * s


## 每帧主入口。全部输入都是值类型，不持有任何节点引用。
##   delta     帧时长（秒）
##   velocity  CharacterBody3D 的世界速度（只用水平分量）
##   facing    角色朝外的方向（一般为 -global_basis.z，只用水平分量）
##   crouch    0..1 蹲姿权重
##   side_lean 外部给的侧倾（探头/侧身，弧度，正 = 倒向左）
##   sprint    是否在冲刺
##   reload_w  0..1 换弹进度权重
##   dead      是否已死（死亡时只推进倒地进度）
func update(delta: float, velocity: Vector3, facing: Vector3, crouch: float,
		side_lean: float, sprint: bool, reload_w: float, dead: bool) -> void:
	# 死亡：停止一切步态/弹簧，只把倒地进度推到 1。缓动在 rig 里做，
	# 这里保持线性，方便调用方按时间精确卡点（0.45 秒后拆碎块）。
	if dead:
		mode = Mode.DEAD
		_death_t = minf(1.0, _death_t + delta / DEATH_TIME)
		if _death_t >= 1.0:
			_spr_pos[S_MOVE] = 0.0
			_spr_vel[S_MOVE] = 0.0
		return

	# 帧时长收紧：切场景/断点造成的长帧不许把弹簧一帧推到天上去。
	var dt := clampf(delta, 0.0, 0.05)
	_dt = dt

	# 输入净化：物理过渡态（击退/爆炸/死亡切换）可能瞬时给出 NaN/INF 的速度或
	# 朝向。弹簧是积分器，一旦把 NaN 积进状态就永久中毒、逐帧污染整副骨架并刷屏
	# 几十万行。这里把非有限输入挡在弹簧之外：速度归零、朝向退回 -Z，姿态保持上一帧。
	if not velocity.is_finite():
		velocity = Vector3.ZERO
	if not facing.is_finite():
		facing = Vector3(0.0, 0.0, -1.0)

	var flat := Vector3(velocity.x, 0.0, velocity.z)
	_speed = flat.length()

	# 朝向可能退化（站着不动时外部传零向量），兜底成 -Z。
	var fwd := facing
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		fwd = Vector3(0.0, 0.0, -1.0)
	fwd = fwd.normalized()
	var right := Vector3(-fwd.z, 0.0, fwd.x)
	var v_fwd := flat.dot(fwd)
	var v_lat := flat.dot(right)

	_update_mode(sprint, crouch)

	# —— 步频与相位 —— 蹲着走步子碎，冲刺步子密。
	var stride := STRIDE_BASE + _speed * STRIDE_PER_SPEED
	if mode == Mode.SPRINT:
		stride *= SPRINT_STRIDE_MULT
	if crouch > 0.5:
		stride *= CROUCH_STRIDE_MULT
	step_phase = wrapf(step_phase + dt * stride, 0.0, TAU)

	# —— 权重弹簧 —— ## 站住/走起来的混合权重、蹲下权重、换弹权重。
	var move_w := _spring(S_MOVE, 1.0 if _speed > IDLE_SPEED else 0.0,
		SPR_TORSO_OMEGA, SPR_TORSO_ZETA, dt)
	var crouch_w := _spring(S_CROUCH, clampf(crouch, 0.0, 1.0),
		SPR_MODE_OMEGA, SPR_MODE_ZETA, dt)
	_reload_w = _spring(S_RELOAD, clampf(reload_w, 0.0, 1.0),
		SPR_MODE_OMEGA, SPR_MODE_ZETA, dt)

	var s := sin(step_phase)
	var speed_norm := clampf(_speed / RUN_SPEED_REF, 0.0, 1.0)

	# —— 躯干 —— ##
	# 前倾 = 速度项 + 蹲姿项 + 冲刺项 + 换弹下沉 + 受击晃动（弹回零）。
	var hit_pitch := clampf(_spr_pos[S_HIT_PITCH], -HIT_MAX, HIT_MAX)
	var hit_roll := clampf(_spr_pos[S_HIT_ROLL], -HIT_MAX, HIT_MAX)
	var pitch_t := -LEAN_PER_SPEED * _speed
	pitch_t += CROUCH_TORSO * crouch_w
	pitch_t += RELOAD_TORSO_PITCH * _reload_w
	if mode == Mode.SPRINT:
		pitch_t -= SPRINT_LEAN
	pitch_t += hit_pitch
	_sp_pitch = _spring(S_SP_PITCH, pitch_t, SPR_TORSO_OMEGA, SPR_TORSO_ZETA, dt)

	# 侧倾 = 外部侧身 + 步态重心左右摇 + 侧向速度的惯性 + 受击。
	var roll_t := side_lean * (1.0 - crouch_w * 0.35)
	roll_t += s * SWAY_ROLL * move_w
	roll_t -= clampf(v_lat * 0.03, -0.08, 0.08)
	roll_t += RELOAD_TORSO_ROLL * _reload_w
	roll_t += hit_roll
	_sp_roll = _spring(S_SP_ROLL, roll_t, SPR_TORSO_OMEGA, SPR_TORSO_ZETA, dt)

	# 髋部/肩部反向扭转：步态里躯干跟着腿转一点点，静止时为 0。
	var yaw_t := -s * HIP_YAW * move_w
	_sp_yaw = _spring(S_SP_YAW, yaw_t, SPR_TORSO_OMEGA, SPR_TORSO_ZETA, dt)

	# —— 骨盆 —— ##
	# 上下：每迈一步沉一次（|sin| 的波形，支撑相位最低）。
	var bob_amp := lerpf(BOB_WALK, BOB_RUN, speed_norm) * lerpf(1.0, 0.55, crouch_w)
	_bob = _spring(S_BOB, (absf(s) - 0.5) * bob_amp * move_w,
		SPR_BOB_OMEGA, SPR_BOB_ZETA, dt)
	# 左右：重心压向支撑腿，加上侧移速度造成的滞后。
	var lat_t := s * SWAY_LAT * move_w - clampf(v_lat * SWAY_LAT_PER_VEL, -SWAY_LAT_MAX, SWAY_LAT_MAX)
	_sway_lat = _spring(S_SWAY_LAT, lat_t, SPR_SWAY_OMEGA, SPR_SWAY_ZETA, dt)
	# 前后：用速度差近似加速度，加速/急停时重心往后甩一下。
	var acc := 0.0
	if dt > 0.0001:
		acc = (v_fwd - _last_v_fwd) / dt
	_last_v_fwd = v_fwd
	acc = clampf(acc, -40.0, 40.0)
	_sway_fwd = _spring(S_SWAY_FWD, clampf(acc * SWAY_FWD_PER_ACC, -SWAY_FWD_MAX, SWAY_FWD_MAX),
		SPR_SWAY_OMEGA, SPR_SWAY_ZETA, dt)

	# —— 腿 —— ## 摆幅跟状态机走：走是小步、跑是大步、蹲着收一半。
	var swing_amp := lerpf(SWING_WALK, SWING_RUN, speed_norm)
	swing_amp *= move_w * lerpf(1.0, 0.55, crouch_w)
	var knee_amp := lerpf(KNEE_WALK, KNEE_RUN, speed_norm) * move_w
	_swing_l = s * swing_amp
	_swing_r = -s * swing_amp
	# 和 humanoid_rig 原来的相位配比一致：腿往后摆的那半周期（sin<0）折膝抬脚。
	_knee_l = -knee_amp * maxf(0.0, -s)
	_knee_r = -knee_amp * maxf(0.0, s)

	# —— 头 —— ## 平滑追踪观察点，不瞬移。
	var hx := _spring(S_HEAD_X, _look_local.x, SPR_HEAD_OMEGA, SPR_HEAD_ZETA, dt)
	var hy := _spring(S_HEAD_Y, _look_local.y, SPR_HEAD_OMEGA, SPR_HEAD_ZETA, dt)
	var hz := _spring(S_HEAD_Z, _look_local.z, SPR_HEAD_OMEGA, SPR_HEAD_ZETA, dt)
	_head_target = Vector3(hx, hy, hz)


## 状态切换：速度带迟滞，避免在阈值上抖成走路/站立闪烁。
func _update_mode(sprint: bool, crouch: float) -> void:
	if _speed < IDLE_SPEED * (0.7 if mode == Mode.IDLE else 1.0):
		mode = Mode.IDLE
		return
	if sprint:
		mode = Mode.SPRINT
	elif crouch > 0.5 or _speed < RUN_SPEED_REF * 0.7:
		mode = Mode.WALK
	else:
		mode = Mode.RUN


## 二阶阻尼弹簧（半隐式欧拉）：返回平滑后的位置。
## 显式欧拉在 omega*dt 大时会发散，所以先积分速度再限幅，最后才加位置；
## 速度上限取 omega*3，是「一帧最多走多远」的保险丝，正常姿态下永远碰不到。
func _spring(i: int, target: float, omega: float, zeta: float, delta: float) -> float:
	# 目标非有限时不积分，保留上一帧好值——任何上游漏网的 NaN 都不许毒化弹簧状态。
	if not is_finite(target):
		return _spr_pos[i]
	var pos: float = _spr_pos[i]
	var vel: float = _spr_vel[i]
	vel += (target - pos) * omega * omega * delta
	vel -= vel * (2.0 * zeta * omega) * delta
	var limit := omega * 3.0
	vel = clampf(vel, -limit, limit)
	pos += vel * delta
	_spr_pos[i] = pos
	_spr_vel[i] = vel
	return pos


## 把本帧结果写进骨架。rig 参数不声明类型：本文件不依赖全局类名 HumanoidRig
## （项目里 class_name 的解析依赖 .godot 缓存，直接用类型名偶尔会炸 Parse Error）。
## 调用顺序有讲究：先换弹权重（它只是存进 rig），再写 spine（合成换弹偏移），
## 最后写头（头的反向补偿要读当前 spine）。
func apply_to(rig) -> void:
	if rig == null:
		return
	if mode == Mode.DEAD:
		rig.set_death_collapse(_death_t)
		return
	rig.set_leg_pose(_swing_l, _swing_r, _knee_l, _knee_r)
	rig.set_pelvis_sway(Vector3(_sway_lat, _bob, _sway_fwd))
	rig.set_reload_pose(_reload_w)
	rig.set_spine(_sp_pitch, _sp_roll, _sp_yaw)
	rig.set_head_look(_head_target, _dt)
