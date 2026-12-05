extends Node

## 部署物的进程内注册表。AI、破坏判定、回合清理都查这里，不遍历场景树。
## 与 JammerField / SmokeField 同一套写法：静态数组 + 注册/注销。

static var _objects: Array = []


static func register(obj: Node) -> void:
	if obj == null or _objects.has(obj):
		return
	_objects.append(obj)


static func unregister(obj: Node) -> void:
	_objects.erase(obj)


static func objects() -> Array:
	_objects = _objects.filter(func(o): return is_instance_valid(o) and not o.is_queued_for_deletion())
	return _objects


static func count_for_team(team: String) -> int:
	var total := 0
	for obj in objects():
		if String(obj.get("team")) == team:
			total += 1
	return total


static func count_of(def_id: String, team: String) -> int:
	var total := 0
	for obj in objects():
		if String(obj.get("team")) == team and String(obj.get("def_id")) == def_id:
			total += 1
	return total


## 放置前的间距检查：避免把部署物叠成一坨不可通行区。
static func has_neighbour(pos: Vector3, radius: float) -> bool:
	for obj in objects():
		if obj is Node3D and pos.distance_to(obj.global_position) < radius:
			return true
	return false


## 离 pos 最近、且在 radius 内的可剪切对象（断线钳用）。
static func nearest_cuttable(pos: Vector3, radius: float) -> Node:
	var best: Node = null
	var best_dist := radius
	for node in objects():
		if not node.has_method("can_cut") or not bool(node.can_cut()):
			continue
		var dist := pos.distance_to(node.global_position)
		if dist <= best_dist:
			best_dist = dist
			best = node
	return best


## 回合/任务结束时清场：地雷、铁丝网、摄像头都不跨局保留。
## 联机时注册表与 Net 的 net_id 映射必须一起清，否则重开一局会把旧编号认成新对象。
static func clear_all() -> void:
	for obj in _objects.duplicate():
		if is_instance_valid(obj):
			obj.queue_free()
	_objects.clear()
	_clear_net_mirrors()


## 只清掉某一边的部署物（客户端重连/换边时用）。
static func clear_team(team: String) -> void:
	for obj in _objects.duplicate():
		if is_instance_valid(obj) and String(obj.get("team")) == team:
			obj.queue_free()
			_objects.erase(obj)
	_clear_net_mirrors(team)


## 静态函数里不直接引用 Net 这个 autoload 名，改成从场景树取节点，
## 这样单独跑自检场景（没有主场景）时也不会因为符号缺失炸掉。
static func _clear_net_mirrors(team := "") -> void:
	var loop := Engine.get_main_loop()
	if loop == null or not (loop is SceneTree):
		return
	var tree := loop as SceneTree
	if tree.root == null:
		return
	var net := tree.root.get_node_or_null("Net")
	if net != null and net.has_method("clear_deploy_mirrors"):
		net.call("clear_deploy_mirrors", team)
