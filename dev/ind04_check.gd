extends Node

## 废弃工厂 IND-04 专项验收：小/中/大三张程序化布局各建一遍，
## 检查尺寸、模块数、区域连通、两层办公楼、维修走廊、门洞、玻璃与灯光。
## 用法: godot --headless --path . res://dev/ind04_check.tscn

const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapPlanScript := preload("res://scripts/game/map_plan.gd")

const SIZES := {
	"small": {"cols": 32, "rows": 28, "strip": 3},
	"medium": {"cols": 40, "rows": 34, "strip": 4},
	"large": {"cols": 48, "rows": 40, "strip": 5},
}

var _fails := 0
var _nav_map := RID()
var _nav_region := RID()
var _space: PhysicsDirectSpaceState3D
var _nav_links: Array[RID] = []
var _tag := ""


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("IND04: %s %s OK %s" % [_tag, label, detail])
	else:
		_fails += 1
		print("IND04: %s %s 失败 %s" % [_tag, label, detail])


func _ready() -> void:
	GameState.skip_save_load = true
	for size_name in ["small", "medium", "large"]:
		_tag = size_name
		await _check_size(size_name)
	print("IND04: 完成，失败 %d" % _fails)
	_drop_nav()
	get_tree().quit(1 if _fails > 0 else 0)


## 外围围栏必须是一圈闭合的铁丝网：四边逐格都落在某个 wire_run 段里。
func _check_wire_ring(modules: Array, cols: int, rows: int) -> void:
	var covered := {}
	var segs := 0
	for m: Dictionary in modules:
		if String(m.get("kind", "")) != "wire_run":
			continue
		segs += 1
		var x := int(m.get("x", 0))
		var y := int(m.get("y", 0))
		for gx in range(x, x + int(m.get("w", 1))):
			for gy in range(y, y + int(m.get("d", 1))):
				if gx == 0 or gy == 0 or gx == cols - 1 or gy == rows - 1:
					covered[Vector2i(gx, gy)] = true
	var missing := 0
	for gx in cols:
		if not covered.has(Vector2i(gx, 0)):
			missing += 1
		if not covered.has(Vector2i(gx, rows - 1)):
			missing += 1
	for gy in rows:
		if not covered.has(Vector2i(0, gy)):
			missing += 1
		if not covered.has(Vector2i(cols - 1, gy)):
			missing += 1
	_check("外围铁丝网闭环", missing == 0, "段 %d，缺 %d 格" % [segs, missing])


func _check_size(size_name: String) -> void:
	var expect: Dictionary = SIZES[size_name]
	var data: Dictionary = Ind04GenScript.new().build(size_name)
	_check("尺寸", int(data.get("cols", 0)) == int(expect["cols"])
		and int(data.get("rows", 0)) == int(expect["rows"])
		and is_equal_approx(MapPlanScript.cell_of(data), 2.5),
		"%d×%d @ %.1fm" % [int(data.get("cols", 0)), int(data.get("rows", 0)),
			MapPlanScript.cell_of(data)])
	var modules: Array = data.get("modules", [])
	_check("模块化房间", modules.size() >= 30, str(modules.size()))
	var shells := 0
	var fitouts := 0
	for m: Dictionary in modules:
		match String(m.get("kind", "")):
			"factory_shell", "office_shell", "gatehouse":
				shells += 1
			"fitout":
				fitouts += 1
	_check("建筑外壳与房间", shells >= 2 and fitouts >= 8,
		"外壳%d 房间%d" % [shells, fitouts])
	_check_wire_ring(modules, int(data.get("cols", 0)), int(data.get("rows", 0)))

	var grid = GridMapBuilderScript.new()
	grid.name = "IND04Check_" + size_name
	add_child(grid)
	grid.configure(data)
	grid.build()
	# 建图后自检（掩体点剔除 / 敌出生点可达性）在 0.2 秒后跑完，先等它。
	while grid.get("cover_validation_done") != true:
		await get_tree().physics_frame
	for _i in 3:
		await get_tree().physics_frame
	_space = grid.get_world_3d().direct_space_state
	_sync_nav(grid)
	for _i in 3:
		await get_tree().physics_frame

	var polys := 0
	if grid.navigation_mesh != null:
		polys = grid.navigation_mesh.get_polygon_count()
	_check("导航已烘焙", polys > 400, "%d 面" % polys)
	var spawns: Array = grid.enemy_spawns
	_check("敌人出生点", spawns.size() >= 10, str(spawns.size()))
	var on_nav := 0
	for p: Vector3 in spawns:
		var near := NavigationServer3D.map_get_closest_point(_nav_map, p)
		if near.distance_to(p) < 2.0:
			on_nav += 1
	_check("敌出生点可走", on_nav == spawns.size(), "%d / %d" % [on_nav, spawns.size()])
	var clear := 0
	var cap := CapsuleShape3D.new()
	cap.radius = 0.35
	cap.height = 1.5
	for p: Vector3 in spawns:
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = cap
		q.transform = Transform3D(Basis(), p + Vector3(0, 1.05, 0))
		var hits := _space.intersect_shape(q, 1)
		if hits.is_empty():
			clear += 1
		else:
			print("IND04: %s 出生点卡实体 %s hit=%s" % [_tag, str(p), str(hits[0])])
	_check("敌出生点不卡实体", clear == spawns.size(), "%d / %d" % [clear, spawns.size()])
	_check("掩体点", grid.cover_points.size() >= 60, str(grid.cover_points.size()))

	var glasses := grid.find_children("*", "BreakableGlass", true, false)
	_check("可击破玻璃", glasses.size() >= 20, "%d 块" % glasses.size())
	if not glasses.is_empty():
		var glass = glasses[0]
		var mesh: MeshInstance3D = null
		for child in glass.get_children():
			if child is MeshInstance3D:
				mesh = child
		# 合批回归：穿过玻璃中心的射线，碎前应被挡、碎后应通。
		# 如果玻璃被并进整面墙的合并网格，碎后射线仍然会命中——这就是
		# “模型不消失”的真正原因。
		var normal: Vector3 = (glass.global_transform.basis.z as Vector3).normalized()
		var from: Vector3 = glass.global_position + normal * 1.5
		var to: Vector3 = glass.global_position - normal * 1.5
		var blocked_before := _ray_hit(from, to)
		glass.shatter()
		await get_tree().process_frame
		var blocked_after := _ray_hit(from, to)
		var solid := false
		for child in glass.get_children():
			if child is CollisionShape3D and not child.disabled:
				solid = true
		_check("玻璃碎后网格消失", mesh != null and not mesh.visible and not solid,
			"mesh=%s solid=%s" % [str(mesh != null), str(solid)])
		_check("玻璃碎后不再挡射线", blocked_before and not blocked_after,
			"before=%s after=%s" % [str(blocked_before), str(blocked_after)])

	# 灯光组：室内灯与路灯都要能被部署台总开关接管。
	var room_lights := get_tree().get_nodes_in_group("building_lights")
	var street_lights := get_tree().get_nodes_in_group("street_lights")
	_check("室内灯接入总开关", room_lights.size() >= 10, str(room_lights.size()))
	_check("路灯接入总开关", street_lights.size() >= 4, str(street_lights.size()))
	GameState.lights_enabled = false
	LightControl._rebuild_light_cache()
	LightControl._apply_lights()
	await get_tree().process_frame
	var off := true
	for lamp in room_lights + street_lights:
		if is_instance_valid(lamp) and (lamp as OmniLight3D).light_energy > 0.001:
			off = false
			break
	_check("关灯后全部熄灭", off)
	GameState.lights_enabled = true
	LightControl._rebuild_light_cache()
	LightControl._apply_lights()
	await get_tree().process_frame

	var zones: Dictionary = data.get("zones", {})
	var factory: Dictionary = zones.get("factory", {})
	var hall: Dictionary = zones.get("hall", {})
	var strip: Dictionary = zones.get("strip", {})
	var office: Dictionary = zones.get("office", {})
	var yard: Dictionary = zones.get("yard", {})
	var road: Dictionary = zones.get("road", {})
	var gate := Vector3(float(road.get("x", 0)) + float(road.get("w", 0)) * 0.5, 0.15,
		float(road.get("z", 0)) + float(road.get("d", 0)) * 0.4)
	var hall_p := Vector3(float(hall.get("x", 0)) + float(hall.get("w", 0)) * 0.5, 0.15,
		float(hall.get("z", 0)) + float(hall.get("d", 0)) * 0.55)
	var office_ground := Vector3(float(office.get("x", 0)) + float(office.get("w", 0)) * 0.55,
		0.15, float(office.get("z", 0)) + float(office.get("d", 0)) * 0.88)
	var office_upper := Vector3(office_ground.x, 3.9, office_ground.z)
	var catwalk := Vector3(float(hall.get("x", 0)) + float(hall.get("w", 0)) * 0.5,
		4.65, float(hall.get("z", 0)) + 3.75)
	var yard_p := Vector3(float(yard.get("x", 0)) + float(yard.get("w", 0)) * 0.55, 0.15,
		float(yard.get("z", 0)) + float(yard.get("d", 0)) * 0.55)

	_check("大门到厂房", _path_ok(gate, hall_p), _path_detail(gate, hall_p))
	_check("大门到办公楼", _path_ok(gate, office_ground), _path_detail(gate, office_ground))
	_check("厂房到办公楼", _path_ok(hall_p, office_ground), _path_detail(hall_p, office_ground))
	_check("厂房到货场", _path_ok(hall_p, yard_p), _path_detail(hall_p, yard_p))
	_check("办公楼一层到二层", _path_ok(office_ground, office_upper),
		_path_detail(office_ground, office_upper))
	_check("厂房地面到维修走廊", _path_ok(hall_p, catwalk),
		_path_detail(hall_p, catwalk))

	# 每个功能房都要能从大厅走进去（门是真的通，不是画上去的）。
	var n := int(expect["strip"])
	var strip_ok := 0
	for i in n:
		var p := Vector3(float(strip.get("x", 0)) + float(strip.get("w", 0)) * 0.5,
			0.15, float(strip.get("z", 0)) + float(strip.get("d", 0)) * (float(i) + 0.5) / float(n))
		if _path_ok(hall_p, p):
			strip_ok += 1
		else:
			print("IND04: %s 功能房%d 不可达 %s -> %s nearest=%s" % [_tag, i, str(hall_p), str(p),
				str(NavigationServer3D.map_get_closest_point(_nav_map, p))])
	_check("每间功能房可达", strip_ok == n, "%d / %d" % [strip_ok, n])

	# 门洞与实墙：厂房北墙、办公楼西墙各抽一处。
	var fx0 := float(factory.get("x", 0))
	var fz0 := float(factory.get("z", 0))
	var fw := float(factory.get("w", 0))
	var door_x := fx0 + fw * 0.16
	_check("厂房北门可通行", not _ray_hit(Vector3(door_x, 1.5, fz0 - 2.0),
		Vector3(door_x, 1.5, fz0 + 2.0)))
	_check("厂房实墙挡人", _ray_hit(Vector3(fx0 + fw * 0.08, 1.5, fz0 - 2.0),
		Vector3(fx0 + fw * 0.08, 1.5, fz0 + 2.0)))
	var ox0 := float(office.get("x", 0))
	var oz0 := float(office.get("z", 0))
	var od := float(office.get("d", 0))
	var office_door_z := oz0 + od * 0.28
	_check("办公楼西门可通行", not _ray_hit(Vector3(ox0 - 2.0, 1.5, office_door_z),
		Vector3(ox0 + 2.0, 1.5, office_door_z)))
	_check("办公楼实墙挡人", _ray_hit(Vector3(ox0 - 2.0, 1.5, oz0 + od * 0.75),
		Vector3(ox0 + 2.0, 1.5, oz0 + od * 0.75)))

	# 办公楼楼梯：碰撞面必须是一整块斜面（原来 12 级实体台阶会把玩家顶住），
	# 且楼梯正上方不能有楼板，否则爬到顶就卡在天花板下面。
	var ox1 := ox0 + float(office.get("w", 0))
	var oz1 := oz0 + od
	var scx := ox1 - 1.0
	var sb := oz1 - 1.2
	var st := oz1 - 6.2
	var slope_ok := true
	var last_y := -1.0
	var worst := 0.0
	for k in 9:
		var t := 0.08 + float(k) * 0.105
		var zz := lerpf(sb, st, t)
		var down := _space.intersect_ray(PhysicsRayQueryParameters3D.create(
			Vector3(scx, 7.0, zz), Vector3(scx, 0.05, zz)))
		var hy := -1.0
		if not down.is_empty():
			hy = float((down.get("position", Vector3.ZERO) as Vector3).y)
		var want := 3.4 * t
		worst = maxf(worst, absf(hy - want))
		if hy < 0.0 or absf(hy - want) > 0.28 or hy <= last_y:
			slope_ok = false
		last_y = hy
	_check("办公楼楼梯斜面连续", slope_ok, "最大误差 %.2f m" % worst)
	var mid := lerpf(sb, st, 0.5)
	# 从斜面中段的上方往上打，别从坡面以下开始（那样会先打到斜板底面）。
	var up := _space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(scx, 2.6, mid), Vector3(scx, 8.0, mid)))
	var up_y := 99.0
	if not up.is_empty():
		up_y = float((up.get("position", Vector3.ZERO) as Vector3).y)
	_check("楼梯上方无楼板", up_y > 6.4, "上沿 %.2f m" % up_y)
	# 从一层接待区走到楼梯口，全程必须能塞下玩家胶囊（半径 0.4）。
	# 沿楼梯门的中心线走，避免斜穿墙时把门框误判成堵路。
	var door_z := oz1 - 1.2
	var route_ok := true
	var blocked_at := ""
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.7
	for k in 13:
		var t := float(k) / 12.0
		var rp := Vector3(lerpf(ox1 - 5.0, scx, t), 1.08, door_z)
		var q := PhysicsShapeQueryParameters3D.new()
		q.shape = capsule
		q.transform = Transform3D(Basis(), rp)
		if not _space.intersect_shape(q, 1).is_empty():
			route_ok = false
			blocked_at = "(%.1f, %.1f)" % [rp.x, rp.z]
			break
	var top_q := PhysicsShapeQueryParameters3D.new()
	top_q.shape = capsule
	top_q.transform = Transform3D(Basis(), Vector3(scx, 4.48, st - 0.6))
	var top_free := _space.intersect_shape(top_q, 1).is_empty()
	_check("接待区到楼梯口可通行", route_ok, blocked_at)
	_check("楼梯顶端有落脚点", top_free)

	# 巡逻覆盖：每个出生点附近至少两个不同方位的掩体。
	var good := 0
	for p: Vector3 in spawns:
		var sectors := {}
		for cover: Dictionary in grid.cover_points:
			var cp: Vector3 = cover["pos"]
			var d := cp.distance_to(p)
			if d < 7.0 or d > 32.0 or absf(cp.y - p.y) > 2.5:
				continue
			var ang := atan2(cp.z - p.z, cp.x - p.x)
			sectors[int(fposmod(ang + PI, TAU) / (TAU * 0.25))] = true
		if sectors.size() >= 2:
			good += 1
	_check("AI巡逻掩体覆盖", good >= int(float(spawns.size()) * 0.8),
		"%d / %d" % [good, spawns.size()])

	_drop_nav()
	grid.queue_free()
	await get_tree().process_frame


func _path_ok(from: Vector3, to: Vector3) -> bool:
	var path := NavigationServer3D.map_get_path(_nav_map, from, to, true)
	return path.size() > 1 and path[path.size() - 1].distance_to(to) < 2.0


func _path_detail(from: Vector3, to: Vector3) -> String:
	var path := NavigationServer3D.map_get_path(_nav_map, from, to, true)
	var end := path[path.size() - 1] if not path.is_empty() else Vector3.INF
	var nearest := NavigationServer3D.map_get_closest_point(_nav_map, to)
	return "%d 点，终点误差 %.2f，最近面 %s" % [path.size(), end.distance_to(to), str(nearest)]


func _ray_hit(from: Vector3, to: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	return not _space.intersect_ray(q).is_empty()


func _sync_nav(grid: Node3D) -> void:
	_drop_nav()
	var mesh: NavigationMesh = grid.get("navigation_mesh")
	if mesh == null:
		return
	_nav_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_use_async_iterations(_nav_map, false)
	NavigationServer3D.map_set_cell_size(_nav_map, mesh.cell_size)
	NavigationServer3D.map_set_cell_height(_nav_map, mesh.cell_height)
	NavigationServer3D.map_set_up(_nav_map, Vector3.UP)
	NavigationServer3D.map_set_active(_nav_map, true)
	_nav_region = NavigationServer3D.region_create()
	NavigationServer3D.region_set_use_async_iterations(_nav_region, false)
	NavigationServer3D.region_set_map(_nav_region, _nav_map)
	NavigationServer3D.region_set_navigation_mesh(_nav_region, mesh)
	_add_links(grid, _nav_map)
	NavigationServer3D.map_force_update(_nav_map)


func _add_links(node: Node, map: RID) -> void:
	for child in node.get_children():
		if child is NavigationLink3D:
			var a: Vector3 = child.global_transform * child.start_position
			var b: Vector3 = child.global_transform * child.end_position
			# 独立查询地图上双向 link 偶尔只认一个方向；拆成两条单向 link 最稳。
			_add_link(map, a, b)
			if child.bidirectional:
				_add_link(map, b, a)
		_add_links(child, map)


func _add_link(map: RID, from: Vector3, to: Vector3) -> void:
	var link := NavigationServer3D.link_create()
	NavigationServer3D.link_set_map(link, map)
	NavigationServer3D.link_set_start_position(link, from)
	NavigationServer3D.link_set_end_position(link, to)
	NavigationServer3D.link_set_bidirectional(link, false)
	NavigationServer3D.link_set_enabled(link, true)
	_nav_links.append(link)


func _drop_nav() -> void:
	for link in _nav_links:
		NavigationServer3D.free_rid(link)
	_nav_links.clear()
	if _nav_region.is_valid():
		NavigationServer3D.free_rid(_nav_region)
	if _nav_map.is_valid():
		NavigationServer3D.free_rid(_nav_map)
	_nav_region = RID()
	_nav_map = RID()
