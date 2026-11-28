class_name HeliFlight
extends RefCounted

## 直升机的"假气动"：一个每帧积分的极简飞行模型，只给支援直升机用。
##
## 为什么不用补间摆姿势：真实直升机离场不会"停在原地把机头掰到航向再平移出去"。
## 它是带着盘旋的切线速度继续飞，先压坡度转弯（协调转弯），对准航向后改平、
## 抬头、加油门爬升脱离。这段弧线必须靠积分推，补间只能描一条直线或绕远路。
##
## 用到的两条真公式：
##   协调转弯   tanφ = v² / (R·g)      → 给定速度与半径能算出该压多少坡度
##   转弯角速度 ω = g·tanφ / v          → 坡度越大、速度越慢，转得越紧
## 其余（爬升率 = v·sin(pitch)、速度插值）是常规的简化，够用且不会穿帮。

const GRAVITY := 9.81
## 盘旋坡度钳位：太小像平着飘，太大侧舱视野会被机身挡住、观感也像要翻。
const MIN_BANK_DEG := 10.0
const MAX_BANK_DEG := 34.0
## 撤离转弯的目标坡度（直升机"标准转弯"量级）与改平后的爬升角/巡航速度。
const DEPART_BANK_DEG := 30.0
const DEPART_CLIMB_DEG := 7.0
const DEPART_SPEED := 34.0
## 兜底：24 秒还没飞够距离就直接收，绝不留在场地中央凭空消失。
const DEPART_MAX_TIME := 24.0


## 协调转弯该压多少坡度：tanφ = v²/(R·g)，钳到 10°~34°。
static func bank_deg(speed: float, radius: float) -> float:
	if radius < 0.5:
		return MIN_BANK_DEG
	return clampf(rad_to_deg(atan(speed * speed / (radius * GRAVITY))),
		MIN_BANK_DEG, MAX_BANK_DEG)


## 当前坡度下的转弯半径：R = v²/(g·tanφ)。给探针与文档换算用。
static func turn_radius(speed: float, bank: float) -> float:
	var phi := clampf(absf(bank), deg_to_rad(1.0), deg_to_rad(60.0))
	return maxf(speed * speed / (GRAVITY * tan(phi)), 1.0)


## 撤离转向：每帧积分航向、坡度、速度、高度，直到飞出场地或超时。
##
## 调用前提：heli 已经 reparent 到场景根（脱离盘旋转轴），否则写 global_position 会和父节点打架。
## 参数：
##   center        落点（水平距离从这里量，用来判断"飞出去了"）
##   exit_dir      撤离方向（= 最近的场地边外法线）
##   orbit_dir     盘旋方向（+1 / -1），决定入弯往哪边压
##   orbit_speed   盘旋时的切线速度（入弯初速）
##   orbit_radius  盘旋半径（算入弯坡度用）
##   exit_distance 水平飞出多远算离场
static func depart(tree: SceneTree, heli: Node3D, center: Vector3, exit_dir: Vector3,
		orbit_dir: float, orbit_speed: float, orbit_radius: float,
		exit_distance: float) -> void:
	if tree == null or heli == null or not is_instance_valid(heli):
		return
	var exit_yaw := atan2(-exit_dir.x, -exit_dir.z)
	var yaw := heli.rotation.y
	var turned := wrapf(exit_yaw - yaw, -PI, PI)
	var turn_sign := 1.0 if orbit_dir >= 0.0 else -1.0
	# 飞行员不会在目标头顶反着掰：只有顺着盘旋方向要绕大半个圈时，才改走另一侧。
	if turned * turn_sign < 0.0 and absf(turned) > PI * 0.75:
		turn_sign = -turn_sign
	var speed := maxf(orbit_speed, 1.0)
	var bank := deg_to_rad(bank_deg(speed, orbit_radius)) * turn_sign
	var pitch := deg_to_rad(-4.0)
	var world := heli.global_position
	var elapsed := 0.0
	var last := Time.get_ticks_msec() / 1000.0
	while is_instance_valid(heli):
		await tree.process_frame
		var now := Time.get_ticks_msec() / 1000.0
		var dt := clampf(now - last, 0.0, 0.05)
		last = now
		if dt <= 0.0:
			continue
		elapsed += dt
		var remaining := absf(wrapf(exit_yaw - yaw, -PI, PI))
		var aligned := remaining <= deg_to_rad(6.0)
		var bank_target := 0.0 if aligned else deg_to_rad(DEPART_BANK_DEG) * turn_sign
		bank = lerpf(bank, bank_target, clampf(dt * 2.2, 0.0, 1.0))
		if not aligned:
			# 协调转弯：转弯率随坡度与速度变，不是常量角速度。
			var rate := GRAVITY * tan(absf(bank)) / maxf(speed, 1.0)
			yaw += signf(turn_sign) * rate * dt
		else:
			pitch = lerpf(pitch, deg_to_rad(DEPART_CLIMB_DEG), clampf(dt * 2.0, 0.0, 1.0))
		var speed_target := orbit_speed if not aligned else DEPART_SPEED
		speed = lerpf(speed, speed_target, clampf(dt * 0.9, 0.0, 1.0))
		# 前向 = 机头方向（局部 -Z），航向 yaw 对应 (-sin, 0, -cos)。
		world += Vector3(-sin(yaw), 0.0, -cos(yaw)) * speed * dt
		world.y += sin(pitch) * speed * dt
		heli.global_position = world
		# 符号约定（和 HeliPilot 一致，别改）：rotation 是 YXZ 序，basis = Ry·Rx·Rz，
		# 所以 rotation.z > 0 是「向右压坡度」，正好配 yaw 增大（右转）。
		# bank 已经带了 turn_sign：turn_sign=+1 时 bank>0 → 右转 + 右压，协调；
		# 写成 -bank 会让机身朝转弯外侧倒（观感像要被甩出去）。
		heli.rotation = Vector3(pitch, yaw, bank)
		if Vector2(world.x - center.x, world.z - center.z).length() > exit_distance:
			break
		if elapsed > DEPART_MAX_TIME:
			break
	if is_instance_valid(heli):
		heli.queue_free()
