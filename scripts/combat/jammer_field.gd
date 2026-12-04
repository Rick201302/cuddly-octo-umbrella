class_name JammerField
extends RefCounted

## 注意：这里不引用 JammerDevice 类型，只按方法名做鸭子判定 ——
## 两个文件互相 class_name 引用会在首次 headless 加载（global class 缓存还没刷新）时解析失败。
const JAMMER_ACTIVE_METHOD := "is_jammer_active"

## 信号干扰器注册表：只存数据、不挂节点，和 SmokeField 同一套写法。
## 干扰器本身是个可击毁的 3D 物体（见 jammer_device.gd），这里只记它「还在不在干活」。
##
## 作用：半径内的支援标记弹一律无效 —— 落地不频闪、不冒烟、不请支援（自己的也算）。
## 已经立起来的信标会被压制（灯灭、烟停），干扰器被打掉后自动恢复。

## 干扰半径（米）。60 米约等于一个街区，玩家扔在路口就能封掉两边的支援呼叫。
const JAM_RADIUS := 60.0

## 每项 {pos: Vector3, radius: float, node: Node}。node 用来看它是否还活着。
static var _jammers: Array[Dictionary] = []


static func register(pos: Vector3, radius: float, node: Node) -> void:
	if radius <= 0.0 or node == null:
		return
	_jammers.append({"pos": pos, "radius": radius, "node": node})


static func unregister(node: Node) -> void:
	if node == null:
		return
	var alive: Array[Dictionary] = []
	for entry in _jammers:
		if entry["node"] != node:
			alive.append(entry)
	_jammers = alive


## 清掉已经销毁或已被打掉的干扰器。
static func prune() -> void:
	if _jammers.is_empty():
		return
	var alive: Array[Dictionary] = []
	for entry in _jammers:
		var node: Node = entry["node"]
		if not is_instance_valid(node):
			continue
		# 设备被打爆后节点还在走爆烟动画，active 已经为 false，此时不再干扰。
		if node.has_method(JAMMER_ACTIVE_METHOD) and not bool(node.call(JAMMER_ACTIVE_METHOD)):
			continue
		alive.append(entry)
	_jammers = alive


## 这个点是否落在任何一台干扰器的作用半径内。
static func is_jammed(pos: Vector3) -> bool:
	prune()
	if _jammers.is_empty():
		return false
	for entry in _jammers:
		var center: Vector3 = entry["pos"]
		var radius := float(entry["radius"])
		# 用水平距离：干扰器装在地面，落点几米高差不该逃出作用范围。
		if Vector2(pos.x - center.x, pos.z - center.z).length() <= radius:
			return true
	return false


## 最近的干扰器中心（水平距离 <= max_dist），没有就返回 {}。小地图/调试用。
static func nearest(pos: Vector3, max_dist: float) -> Dictionary:
	prune()
	var best: Dictionary = {}
	var best_dist := max_dist
	for entry in _jammers:
		var center: Vector3 = entry["pos"]
		var flat := Vector2(pos.x - center.x, pos.z - center.z).length()
		if flat <= best_dist:
			best_dist = flat
			best = {"pos": center, "radius": float(entry["radius"])}
	return best


## 当前在工作的干扰器数量（自检用）。
static func active_count() -> int:
	prune()
	return _jammers.size()


## 自检用：清空注册表，避免上一个用例的干扰器影响下一个。
static func clear_all() -> void:
	_jammers.clear()
