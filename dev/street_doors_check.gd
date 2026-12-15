extends Node

## 门系统自检：把临城街区三档尺寸各建一遍，挂上 DoorSystem，逐项断言：
## 1) 门扇生成数量 > 0；2) 关门时门扇挡得住 1 层的射线（视线/子弹都走这条）；
## 3) 敌人靠近 2.6 米内自动开、走开后自动关；4) 玩家按 E 走的 _toggle_for_player 能开能关。
## 用法: godot --headless --path . res://dev/street_doors_check.tscn

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const DoorSystemScript := preload("res://scripts/game/door_system.gd")

const MAPS := ["临城街区_small", "临城街区_medium", "临城街区_large"]
## 等动画走完的物理帧数（0.4 秒开合 + 余量）。
const SETTLE := 40

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	for map_name: String in MAPS:
		await _check(map_name)
	print("DOOR: 失败=%d" % _fail)
	if _fail > 0:
		get_tree().quit(1)
	else:
		get_tree().quit(0)


func _check(map_name: String) -> void:
	var data: Dictionary = MapStoreScript.load_named(map_name)
	if data.is_empty():
		print("DOOR: %s 读取失败" % map_name)
		_fail += 1
		return
	var grid = GridMapBuilderScript.new()
	grid.name = "DoorCheck"
	add_child(grid)
	grid.configure(data)
	grid.build()
	while grid.get("cover_validation_done") != true:
		await get_tree().physics_frame
	for _i in 3:
		await get_tree().physics_frame

	var doors = DoorSystemScript.new()
	doors.name = "Doors"
	grid.add_child(doors)
	for _i in 6:
		await get_tree().physics_frame
	var count: int = int(doors.call("door_count"))
	if count <= 0:
		print("DOOR: %s 门=0 生成失败" % map_name)
		_fail += 1
		grid.queue_free()
		await get_tree().physics_frame
		return

	var list: Array = doors.get("_doors")
	var leaf = list[0]
	var hinge: Node3D = leaf.hinge
	var closed_yaw: float = leaf.closed_yaw
	var delta: float = leaf.delta
	var dir := Vector3(cos(closed_yaw), 0.0, -sin(closed_yaw))
	var side := Vector3(-dir.z, 0.0, dir.x)
	var space: PhysicsDirectSpaceState3D = doors.get_world_3d().direct_space_state
	var notes: Array[String] = []

	# ---- 1. 关着的时候挡射线 ----
	var blocked_closed: bool = _hits_door(space, hinge, dir, side)
	if not blocked_closed:
		_fail += 1
		notes.append("关门不挡射线")
	else:
		notes.append("关门挡射线")

	# ---- 2. 敌人靠近自动开 ----
	var enemy := Node3D.new()
	enemy.name = "DoorCheckEnemy"
	add_child(enemy)
	enemy.global_position = hinge.global_position + side * 1.4 + Vector3(0.0, 1.0, 0.0)
	enemy.add_to_group("enemies")
	for _i in SETTLE:
		await get_tree().physics_frame
	var opened_by_ai: bool = float(leaf.progress) > 0.95
	if not opened_by_ai:
		_fail += 1
		notes.append("AI 没开门")
	else:
		notes.append("AI 自动开")

	# ---- 3. 敌人走开后自动关 ----
	enemy.global_position = hinge.global_position + Vector3(0.0, 1.0, 0.0) + side * 12.0
	for _i in SETTLE + 20:
		await get_tree().physics_frame
	var closed_by_ai: bool = float(leaf.progress) < 0.05
	if not closed_by_ai:
		_fail += 1
		notes.append("AI 离开没关门")
	else:
		notes.append("AI 离开关门")
	enemy.queue_free()

	# ---- 4. 玩家交互：等价于按 E ----
	var player := Node3D.new()
	player.name = "DoorCheckPlayer"
	add_child(player)
	player.global_position = hinge.global_position + side * 1.6 + Vector3(0.0, 1.0, 0.0)
	player.add_to_group("player")
	var toggled_open: bool = bool(doors.call("_toggle_for_player"))
	for _i in SETTLE:
		await get_tree().physics_frame
	var player_opened: bool = toggled_open and float(leaf.progress) > 0.95
	if not player_opened:
		_fail += 1
		notes.append("玩家开不了")
	else:
		notes.append("玩家可开")
	var toggled_close: bool = bool(doors.call("_toggle_for_player"))
	for _i in SETTLE:
		await get_tree().physics_frame
	var player_closed: bool = toggled_close and float(leaf.progress) < 0.05
	if not player_closed:
		_fail += 1
		notes.append("玩家关不上")
	else:
		notes.append("玩家可关")
	# 关回去以后射线又要被挡住
	if not _hits_door(space, hinge, dir, side):
		_fail += 1
		notes.append("重新关门不挡射线")
	player.queue_free()

	print("DOOR: %s 门=%d 开角=%.1f° 用时=%.2fs — %s" % [
		map_name, count, rad_to_deg(absf(delta)), 0.4, ", ".join(notes)])
	grid.queue_free()
	await get_tree().physics_frame


## 在门洞中间横着打一枪，命中 DoorBody 说明门扇挡住了这条线。
func _hits_door(space: PhysicsDirectSpaceState3D, hinge: Node3D,
		dir: Vector3, side: Vector3) -> bool:
	var p: Vector3 = hinge.global_position + Vector3(0.0, 1.0, 0.0) + dir * 0.75
	var query := PhysicsRayQueryParameters3D.create(p + side * 0.45, p - side * 0.45, 1)
	query.collide_with_areas = false
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return false
	var collider = hit.get("collider")
	if collider == null:
		return false
	var body := collider as Node
	return body != null and body.name == "DoorBody"
