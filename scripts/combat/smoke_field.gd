class_name SmokeField
extends RefCounted

## 烟幕注册表：只存数据、不挂节点，手雷释放后烟团仍靠 expires 自然过期。
## 粒子视觉和 AI 判定从此解耦，AI 只查这里，看不到 GPUParticles3D。

## 线段离烟团球心多近才算挡住视线。0.65 而不是 1.0：擦着烟边还能看到一点轮廓，
## 全挡会让一颗烟雾弹变成一堵实心墙，玩家没有绕行空间。
const BLOCK_RATIO := 0.65
## 最后 3 秒浓度线性降到 0，烟是慢慢散开的，不是到点突然消失。
const FADE_SECONDS := 3.0
## 最后 1 秒不再遮断视线：已经稀薄到能看穿了。
const BLOCK_FADE_MIN := 1.0

static var _clouds: Array[Dictionary] = []


## 记录一团烟。pos 用落点（手雷此时还没 queue_free），duration 是秒。
static func register(pos: Vector3, radius: float, duration: float) -> void:
	if radius <= 0.0 or duration <= 0.0:
		return
	_clouds.append({
		"pos": pos,
		"radius": radius,
		"expires": Time.get_ticks_msec() / 1000.0 + duration,
	})


## 清掉过期烟团。每个查询前调一次，烟团数量本来就少，扫一遍远小于物理射线开销。
static func prune() -> void:
	if _clouds.is_empty():
		return
	var now := Time.get_ticks_msec() / 1000.0
	var alive: Array[Dictionary] = []
	for c in _clouds:
		if float(c["expires"]) > now:
			alive.append(c)
	_clouds = alive


## 某点的烟雾浓度 0..1：球心 1、边缘 0，多团重叠取最大值。
## 重叠烟团只按最浓的那团算，避免两颗烟叠在一起把散布乘到离谱。
static func density_at(pos: Vector3) -> float:
	prune()
	var now := Time.get_ticks_msec() / 1000.0
	var best := 0.0
	for c in _clouds:
		var center: Vector3 = c["pos"]
		var radius := float(c["radius"])
		if radius <= 0.0:
			continue
		# 最后 3 秒按剩余时间线性变淡，和粒子的透明度淡出一致。
		var fade := clampf((float(c["expires"]) - now) / FADE_SECONDS, 0.0, 1.0)
		var value := (1.0 - clampf(pos.distance_to(center) / radius, 0.0, 1.0)) * fade
		if value <= best:
			continue
		# 烟有体积、不穿墙：烟心和这一点中间隔着墙，说明在墙的另一侧，
		# 那里不该有烟。只在"这团烟确实更浓"时才打射线，正常查询大多提前返回。
		if _separated_by_geometry(center, pos):
			continue
		best = value
	return best


## 从 from 到 to 的视线是否被烟团挡住。线段到球心的最短距离超过半径 65% 才放行。
static func blocks_segment(from: Vector3, to: Vector3) -> bool:
	prune()
	if _clouds.is_empty():
		return false
	var now := Time.get_ticks_msec() / 1000.0
	var seg := to - from
	var seg_len_sq := seg.length_squared()
	for c in _clouds:
		var center: Vector3 = c["pos"]
		var radius := float(c["radius"])
		if radius <= 0.0:
			continue
		# 快散完的烟不再挡视线，否则玩家会觉得"烟都没了还看不见"。
		if float(c["expires"]) - now < BLOCK_FADE_MIN:
			continue
		var t := 0.0
		if seg_len_sq > 0.0001:
			t = clampf((center - from).dot(seg) / seg_len_sq, 0.0, 1.0)
		var closest := from + seg * t
		if closest.distance_to(center) < radius * BLOCK_RATIO:
			# 烟被墙隔开时它挡不住这条视线（隔着一栋楼看见烟不等于看不见人）。
			if _separated_by_geometry(center, from):
				continue
			return true
	return false


## 两点之间是否有静态几何。烟团是球形体积，但墙会把它切开：
## 云心到查询点被墙截断，就认为那一点在墙的另一侧，那里没有烟。
## 只在浓度/遮挡真正成立时才调用，所以每帧多出来的射线很少。
static func _separated_by_geometry(a: Vector3, b: Vector3) -> bool:
	var main := Engine.get_main_loop()
	if not (main is SceneTree):
		return false
	var scene := (main as SceneTree).current_scene
	if scene == null or not is_instance_valid(scene) or not (scene is Node3D):
		return false
	var space := (scene as Node3D).get_world_3d().direct_space_state
	if space == null:
		return false
	var query := PhysicsRayQueryParameters3D.create(
		a + Vector3(0, 0.6, 0), b + Vector3(0, 0.6, 0), 1)
	return not space.intersect_ray(query).is_empty()


## 最近的烟团（距离 <= max_dist），没有就返回 {}。
## 用水平距离：AI 在地面活动，落点几米高差不应让烟团"看不见"。
## 返回的 pos 已压到 y=0.1，AI 不会上楼追烟。
static func nearest_cloud(pos: Vector3, max_dist: float) -> Dictionary:
	prune()
	var best: Dictionary = {}
	var best_dist := max_dist
	for c in _clouds:
		var center: Vector3 = c["pos"]
		var flat := Vector2(pos.x - center.x, pos.z - center.z).length()
		if flat <= best_dist:
			best_dist = flat
			best = {
				"pos": Vector3(center.x, 0.1, center.z),
				"radius": float(c["radius"]),
				"expires": float(c["expires"]),
			}
	return best
