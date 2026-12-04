extends Node

## 曳光/血雾池化自检：连续"开火"60 发，确认只复用固定槽位、节点数不增长、播完回池。
## 跑法：godot --headless --path <项目> res://dev/pool_probe.tscn

const SHOTS := 60

var _main: Node


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.0).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(2.0).timeout

	var player = _main.get_node_or_null("Player")
	if player == null:
		print("POOL: 失败 没有 Player")
		get_tree().quit(1)
		return
	var w = player.weapon
	w.switch_to(0)
	await get_tree().create_timer(0.6).timeout

	var fails: int = 0
	var children_before: int = w.get_child_count()
	var organs_before: int = get_tree().get_node_count()

	var from: Vector3 = player.global_position + Vector3(0, 1.6, 0)
	for i in SHOTS:
		var to: Vector3 = from + Vector3(0, 0, -80).rotated(Vector3.UP, float(i) * 0.1)
		w._spawn_tracer(from, to, i % 2 == 0)
		w._spawn_blood(to, (to - from).normalized())
		if i % 10 == 0:
			await get_tree().process_frame

	if w._tracer_pool.size() != 16:
		print("POOL: 失败 曳光池大小=%d" % w._tracer_pool.size())
		fails += 1
	if w._blood_pool.size() != 24:
		print("POOL: 失败 血雾池大小=%d" % w._blood_pool.size())
		fails += 1
	var children_after: int = w.get_child_count()
	if children_after != children_before:
		print("POOL: 失败 子节点增长 %d -> %d" % [children_before, children_after])
		fails += 1
	var organs_after: int = get_tree().get_node_count()
	print("POOL: 发射 %d 发后 武器子节点 %d->%d 场景节点 %d->%d" % [
		SHOTS, children_before, children_after, organs_before, organs_after])
	# 池子规模决定节点上限：60 发不应让节点数增加超过池容量 + 少量粒子内部节点。
	if organs_after - organs_before > 80:
		print("POOL: 失败 场景节点增长过多 %d" % (organs_after - organs_before))
		fails += 1

	await get_tree().create_timer(1.0).timeout
	var visible_tracers: int = 0
	for mesh in w._tracer_pool:
		if is_instance_valid(mesh) and mesh.visible:
			visible_tracers += 1
	if visible_tracers > 0:
		print("POOL: 失败 1 秒后仍有 %d 条曳光可见" % visible_tracers)
		fails += 1
	var emitting_blood: int = 0
	for p in w._blood_pool:
		if is_instance_valid(p) and p.emitting:
			emitting_blood += 1
	print("POOL: 1 秒后曳光可见=%d 血雾发射中=%d" % [visible_tracers, emitting_blood])

	print("POOL: 失败=%d" % fails)
	if fails == 0:
		print("POOL: 通过")
	await get_tree().create_timer(0.2).timeout
	get_tree().quit(1 if fails > 0 else 0)
