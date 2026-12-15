extends Node3D

## 临城街区的门扇系统：建图完成后扫一遍关卡里已经建好的房屋节点，
## 在它们的门洞里生成能开合的门扇（网格 + StaticBody 碰撞），并接管交互。
##
## 为什么运行时探测而不是在生成器里记门位：门洞是 tile_kit 建房时挖出来的
## （_house_shell 的 wall_run 挖出 1.5 米真洞口），位置随房型、朝向、楼层偏置变化，
## 复制一份偏移表很容易和 tile_kit 改动作脱节。这里改成沿墙打射线找「墙上的连续空段」，
## 门宽 1.0~1.9 米、0.35 米与 1.6 米两个高度都不挡射线的空段就是门。

## 开启角度（弧度，约 88°）。
const OPEN_ANGLE := 1.5359
## 开合用时（秒）。
const SWING_TIME := 0.4
## 玩家开门的距离（米）。
const PLAYER_RANGE := 3.0
## 敌人靠近多远自动开（米）。
const AI_RANGE := 2.6
## 敌人离开后多久自动关（秒）。
const AI_HOLD := 1.5
## 玩家手动开过的门，至少保持开启这么久（秒）。
const MANUAL_HOLD := 6.0
## 扫描敌人 / 玩家附近的间隔（秒）。
const TICK := 0.15
## 门扇厚度、高度（米）。
const LEAF_T := 0.06
const LEAF_H := 2.05
## 外墙厚度（与 TileDefs 的 WALL_T 一致）。
const WALL_T := 0.24
## 沿墙探测步长（米）。
const PROBE_STEP := 0.2
## 判定为门的空段长度范围（米）。
const DOOR_MIN := 1.0
const DOOR_MAX := 1.9

## 房型 → 本地尺寸（x 宽、y 深）。
const HOUSE_DIMS := {
	"house_4x4": Vector2(4.0, 4.0),
	"house_2story": Vector2(4.0, 4.0),
	"house_awning": Vector2(8.0, 4.0),
	"house_8x4": Vector2(8.0, 4.0),
	"house_8x8": Vector2(8.0, 8.0),
	"house_3story": Vector2(8.0, 8.0),
	"house_shopflat": Vector2(8.0, 4.0),
	"house_cornerstore": Vector2(8.0, 4.0),
	"wall_door": Vector2(4.0, 4.0),
}

## 房型 → 本地哪几面有门。0=-Z 1=+Z 2=-X 3=+X（与 tile_kit 的 side 编号一致）。
const HOUSE_DOOR_SIDES := {
	"house_4x4": [1],
	"house_2story": [1],
	"house_awning": [1],
	"house_8x4": [1, 2],
	"house_8x8": [0, 1],
	"house_3story": [0, 1],
	"house_shopflat": [1],
	"house_cornerstore": [1, 3],
	"wall_door": [0, 1, 2, 3],
}


## 一扇门扇的运行时状态。
class DoorLeaf:
	## 铰链节点：位置在门洞一侧的门轴上，rotation.y 就是开合角。
	var hinge: Node3D
	## 关门时的朝向（弧度）。
	var closed_yaw := 0.0
	## 从关到开转过的角度（带符号，±OPEN_ANGLE）。
	var delta := 0.0
	var open := false
	## 剩余保持时间（秒）：>0 时不自动关。
	var hold := 0.0
	## 0=关到底 1=全开。
	var progress := 0.0

## 调试用：扫描时把每段量到的空段长度打出来（自检脚本会打开）。
var scan_debug := false

var _doors: Array[DoorLeaf] = []
## 已经生成过门的位置（世界坐标取两位小数），防止记录扫描与名字兜底重复建门。
var _placed: Dictionary = {}
var _tick := 0.0
var _space: PhysicsDirectSpaceState3D


func _ready() -> void:
	# 建图是分帧的，等两帧物理再扫：碰撞体和节点这时才齐。
	await get_tree().physics_frame
	await get_tree().physics_frame
	if not is_inside_tree():
		return
	_scan()


## 扫描本节点的父节点（关卡根）下所有房屋，生成门扇。
##
## 不能靠节点名定位：Godot 会给同名兄弟节点改名成 "@Node3D@67"（按类名生成，
## 不是 "@house_4x4@2"），所以一份地图里只有每种房型的第一个 pivot 还留着
## house_* 这个名字，其余全是无名节点。建图器把每栋楼都记进了自己的
## buildings 数组（center / rot / kind），那里才是可靠的门位来源。
func _scan() -> void:
	var root := get_parent()
	if root == null:
		return
	_space = get_world_3d().direct_space_state
	_placed.clear()
	var records: Variant = root.get("buildings")
	if records is Array:
		for item in records:
			if item is Dictionary:
				_scan_record(item as Dictionary)
	# 兜底：不是 GridMapBuilder 建的图（没有 buildings 记录）时按节点名扫。
	if _doors.is_empty():
		for item in root.find_children("*", "Node3D", true, false):
			var node := item as Node3D
			if node == null:
				continue
			var key := _base_name(node.name)
			if not HOUSE_DIMS.has(key) or not HOUSE_DOOR_SIDES.has(key):
				continue
			for side in HOUSE_DOOR_SIDES[key]:
				_probe_wall(node.global_transform, HOUSE_DIMS[key], int(side))


## 用建图器记录的一栋楼定位门：center 是世界坐标，rot 是绕 Y 的弧度。
func _scan_record(rec: Dictionary) -> void:
	var kind := String(rec.get("kind", ""))
	if not HOUSE_DIMS.has(kind) or not HOUSE_DOOR_SIDES.has(kind):
		return
	var center: Variant = rec.get("center")
	if not center is Vector3:
		return
	var rot := float(rec.get("rot", 0.0))
	var xf := Transform3D(Basis(Vector3.UP, rot), center as Vector3)
	for side in HOUSE_DOOR_SIDES[kind]:
		_probe_wall(xf, HOUSE_DIMS[kind], int(side))


## 还原瓦片 id：同名兄弟节点被 Godot 自动改名成 "@house_4x4@2" 这种带前缀和后缀的样子。
func _base_name(node_name: String) -> String:
	var s := node_name
	while s.begins_with("@"):
		s = s.substr(1)
	var at := s.find("@")
	if at >= 0:
		s = s.substr(0, at)
	return s


## 沿一面墙按步长打射线，找 1.0~1.9 米的门洞并生成门扇。xf 是这栋楼的世界变换。
func _probe_wall(xf: Transform3D, dims: Vector2, side: int) -> void:
	var along_x := side < 2
	var along := Vector3(1.0, 0.0, 0.0) if along_x else Vector3(0.0, 0.0, 1.0)
	var out := Vector3.ZERO
	match side:
		0:
			out = Vector3(0.0, 0.0, -1.0)
		1:
			out = Vector3(0.0, 0.0, 1.0)
		2:
			out = Vector3(-1.0, 0.0, 0.0)
		_:
			out = Vector3(1.0, 0.0, 0.0)
	var half_along := (dims.x if along_x else dims.y) * 0.5 - WALL_T * 0.5
	var half_out := (dims.y if along_x else dims.x) * 0.5 - WALL_T * 0.5
	var wall := out * half_out
	var steps := int(floor((half_along * 2.0) / PROBE_STEP))
	var run_start := 0.0
	var run := 0
	for i in steps + 1:
		var t := -half_along + float(i) * PROBE_STEP
		if _blocked(xf, wall + along * t, out):
			if run > 0:
				_add_slot(xf, along, out, wall, run_start, float(run) * PROBE_STEP)
				run = 0
		else:
			if run == 0:
				run_start = t
			run += 1
	if run > 0:
		_add_slot(xf, along, out, wall, run_start, float(run) * PROBE_STEP)


## 从墙外侧往里打一枪：两个高度都不命中才算这里是空段（门洞或窗洞）。
## wall_point / out 是这栋楼的本地坐标，xf 负责换到世界。
func _blocked(xf: Transform3D, wall_point: Vector3, out: Vector3) -> bool:
	if _space == null:
		_space = get_world_3d().direct_space_state
	var outer := xf * (wall_point + out * 0.55)
	var inner := xf * (wall_point - out * 0.45)
	for h: float in [0.35, 1.6]:
		var query := PhysicsRayQueryParameters3D.create(
			outer + Vector3(0.0, h, 0.0), inner + Vector3(0.0, h, 0.0), 1)
		query.collide_with_areas = false
		if not _space.intersect_ray(query).is_empty():
			return true
	return false


## 空段长度落在门宽区间才认成门，避免把窗洞、缺口当门。
func _add_slot(xf: Transform3D, along: Vector3, out: Vector3, wall: Vector3,
		run_start: float, width: float) -> void:
	if width < DOOR_MIN or width > DOOR_MAX:
		return
	var hinge_point := xf * (wall + along * run_start)
	var key := "%.2f,%.2f,%.2f" % [hinge_point.x, hinge_point.y, hinge_point.z]
	if _placed.has(key):
		return
	_placed[key] = true
	if scan_debug:
		print("DOORSCAN at=%s width=%.2f" % [str(hinge_point), width])
	var v := xf.basis * along
	var o := xf.basis * out
	var closed_yaw := atan2(-v.z, v.x)
	var open_yaw := atan2(-o.z, o.x)
	var diff := wrapf(open_yaw - closed_yaw, -PI, PI)
	var leaf := DoorLeaf.new()
	leaf.closed_yaw = closed_yaw
	leaf.delta = signf(diff) * OPEN_ANGLE
	leaf.hinge = _make_leaf(hinge_point, closed_yaw, width)
	_doors.append(leaf)


## 建铰链 + 门扇网格 + 碰撞体。铰链挂在本节点下，位置用世界坐标换算。
func _make_leaf(hinge_point: Vector3, closed_yaw: float, width: float) -> Node3D:
	var hinge := Node3D.new()
	hinge.name = "DoorHinge"
	add_child(hinge)
	hinge.global_position = hinge_point
	hinge.rotation.y = closed_yaw

	var leaf_w := maxf(width - 0.04, 0.6)
	var mesh := BoxMesh.new()
	mesh.size = Vector3(leaf_w, LEAF_H - 0.03, LEAF_T)
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.38, 0.27, 0.18)
	material.roughness = 0.85
	material.metallic = 0.05
	mesh.material = material
	var visual := MeshInstance3D.new()
	visual.name = "DoorLeaf"
	visual.mesh = mesh
	visual.position = Vector3(leaf_w * 0.5, (LEAF_H - 0.03) * 0.5, 0.0)
	hinge.add_child(visual)

	var body := StaticBody3D.new()
	body.name = "DoorBody"
	body.collision_layer = 1
	body.collision_mask = 0
	body.position = visual.position
	hinge.add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = mesh.size
	shape.shape = box
	body.add_child(shape)

	# 门把手：纯视觉，给玩家一眼看出这是个能开的东西。
	var knob := MeshInstance3D.new()
	var knob_mesh := SphereMesh.new()
	knob_mesh.radius = 0.05
	knob_mesh.height = 0.1
	knob.mesh = knob_mesh
	knob.position = Vector3(leaf_w - 0.18, LEAF_H * 0.5, -0.06)
	hinge.add_child(knob)
	return hinge


func _process(delta: float) -> void:
	if _doors.is_empty():
		return
	var step := delta / SWING_TIME
	for leaf in _doors:
		var target := 1.0 if leaf.open else 0.0
		leaf.progress = move_toward(leaf.progress, target, step)
		var eased := leaf.progress * leaf.progress * (3.0 - 2.0 * leaf.progress)
		leaf.hinge.rotation.y = leaf.closed_yaw + leaf.delta * eased
	_tick += delta
	if _tick < TICK:
		return
	var dt := _tick
	_tick = 0.0
	_update_ai(dt)


## 敌人靠近就开、走远一会儿再关：导航里没有门，AI 会直接按门洞寻路，
## 门如果不自动让开就会把小队卡死。
func _update_ai(dt: float) -> void:
	var enemies := get_tree().get_nodes_in_group("enemies")
	for leaf in _doors:
		if leaf.hold > 0.0:
			leaf.hold = maxf(leaf.hold - dt, 0.0)
			leaf.open = true
			continue
		var center := leaf.hinge.global_position
		var near := false
		for enemy in enemies:
			var body := enemy as Node3D
			if body == null:
				continue
			if body.global_position.distance_squared_to(center) < AI_RANGE * AI_RANGE:
				near = true
				break
		if near:
			leaf.open = true
		else:
			leaf.open = false


func _unhandled_input(event: InputEvent) -> void:
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	var code := key.physical_keycode
	if code != KEY_E and code != KEY_F:
		return
	if _toggle_for_player():
		get_viewport().set_input_as_handled()


## 帮玩家开/关最近的一扇门，返回是否真的动到门。
func _toggle_for_player() -> bool:
	var player := get_tree().get_first_node_in_group("player") as Node3D
	if player == null:
		return false
	var at := player.global_position
	var best: DoorLeaf = null
	var best_dist := PLAYER_RANGE * PLAYER_RANGE
	for leaf in _doors:
		var d := leaf.hinge.global_position.distance_squared_to(at)
		if d < best_dist:
			best_dist = d
			best = leaf
	if best == null:
		return false
	best.open = not best.open
	best.hold = MANUAL_HOLD if best.open else 0.0
	return true


## 门扇总数，给自检脚本用。
func door_count() -> int:
	return _doors.size()
