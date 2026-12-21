extends RefCounted

## 滑铲逻辑（纯状态机，不碰节点，不读输入）。
## 生命周期：idle → active（起步速度爆发 + 线性摩擦减速）→ stop() 进入短冷却。
## 何时允许起步、何时提前结束由 Player._update_slide 决定；这里只维护方向、速度、计时与冷却。

## 起步速度倍率：在起步瞬间的水平速度上乘算（冲刺 9.0 → 12.42 m/s）。
const START_SPEED_MULT := 1.38
## 起步速度保底加成：慢速（负重/腿伤后仍达到触发阈值）起步也至少快这么多。
const START_SPEED_BONUS := 2.4
## 触发所需的最低水平速度（m/s）。低于这个速度按蹲下就只是普通蹲下。
const MIN_TRIGGER_SPEED := 4.0
## 摩擦减速度（m/s²）。速度按线性衰减，不乘 delta 的次方，结果可预测。
const FRICTION := 14.0
## 减速到这个速度以下就结束滑铲。
const END_SPEED := 3.8
## 最长滑铲时长（秒），兜底防止极端速度下滑太久。
const MAX_TIME := 1.1
## 结束后的冷却（秒），期间不能再次触发，防止无限连滑。
const COOLDOWN := 0.75

var active := false
## 起步瞬间锁定的水平前进方向（单位向量，y = 0）。
var dir := Vector3.ZERO
## 当前滑铲水平速度（m/s）。
var speed := 0.0
## 本次滑铲已持续时间（秒）。
var time := 0.0
## 冷却剩余时间（秒），0 表示可再次触发。
var cooldown := 0.0


## 每物理帧推进计时与摩擦；返回本帧结束时是否仍处于滑铲中。
func tick(delta: float) -> bool:
	cooldown = maxf(0.0, cooldown - delta)
	if not active:
		return false
	time += delta
	speed = maxf(0.0, speed - FRICTION * delta)
	if speed <= END_SPEED or time >= MAX_TIME:
		stop()
	return active


## 能否起步：不在滑铲中、冷却已结束、贴地、有方向、当前水平速度达到阈值。
func can_start(flat_speed: float, on_floor: bool, has_dir: bool) -> bool:
	if active or cooldown > 0.0:
		return false
	if not on_floor or not has_dir:
		return false
	return flat_speed >= MIN_TRIGGER_SPEED


## 起步：锁定水平方向，按当前水平速度算爆发初速。调用前应先过 can_start。
func start(direction: Vector3, flat_speed: float) -> bool:
	if active or cooldown > 0.0:
		return false
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() < 0.000001:
		return false
	dir = flat.normalized()
	speed = maxf(flat_speed * START_SPEED_MULT, flat_speed + START_SPEED_BONUS)
	time = 0.0
	active = true
	return true


## 结束滑铲并开始冷却。未在滑铲中调用无效（不会凭空进冷却）。
func stop() -> void:
	if not active:
		return
	active = false
	speed = 0.0
	time = 0.0
	cooldown = COOLDOWN


## 硬重置：死亡/重生/切场景时清掉状态与冷却，不保留任何计时。
func reset() -> void:
	active = false
	dir = Vector3.ZERO
	speed = 0.0
	time = 0.0
	cooldown = 0.0
