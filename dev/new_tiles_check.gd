extends Node3D

## 新瓦片实图自检：用 GridMapBuilder 真正铺一张小图（两张新房屋 + 四种新道具），
## 再按现有 house_interior_check.gd 的方式同步导航，从出生点寻路验证楼层可达。
## 用法: godot --headless --path . res://dev/new_tiles_check.tscn
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const DoorSystemScript := preload("res://scripts/game/door_system.gd")

const HOUSES := [
	{"id": "house_shopflat", "x": 1, "y": 1, "rot": 0},
	{"id": "house_cornerstore", "x": 7, "y": 1, "rot": 0},
]
const PROPS := [
	{"id": "vending_machine", "x": 1, "y": 3, "rot": 0},
	{"id": "phone_booth", "x": 2, "y": 3, "rot": 0},
	{"id": "dumpster", "x": 3, "y": 3, "rot": 0},
	{"id": "utility_transformer", "x": 4, "y": 3, "rot": 0},
]
const PROBES := {
	"house_shopflat": [
		["一层南门内", Vector3(2.6, 0.1, 1.35)],
		["一层中部", Vector3(1.1, 0.1, 0.3)],
		["二层锚点", Vector3(0.7, 3.1, 0.9)],
		["二层中部", Vector3(1.8, 3.1, 0.0)],
	],
	"house_cornerstore": [
		["南门内", Vector3(1.2, 0.1, 1.3)],
		["东门内", Vector3(3.1, 0.1, -0.95)],
		["店内中部", Vector3(0.4, 0.1, 0.2)],
	],
}

var _level
var _nav_map := RID()
var _nav_region := RID()
var _nav_links: Array[RID] = []
var _bad: Array = []


func _fail(s: String) -> void:
	_bad.append(s)
	print("NEW_TILES_FAIL " + s)


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	GameState.map_size = "medium"
	LevelBuilder.forced_seed = 424242
	var tiles: Array = []
	for gz in 10:
		for gx in 14:
			tiles.append({"id": "ground_concrete", "x": gx, "y": gz, "rot": 0})
	for e in HOUSES:
		tiles.append(e)
	for e in PROPS:
		tiles.append(e)
	var layout := {
		"version": 2, "cell": 4.0, "cols": 14, "rows": 10,
		"origin": [0.0, 0.0, 0.0],
		"player_spawn": [30.0, 0.1, 26.0],
		"tiles": tiles,
	}
	var g = GridMapBuilderScript.new()
	g.configure(layout)
	_level = g
	add_child(g)
	g.build()
	while not g.cover_validation_done:
		await get_tree().physics_frame
	for _i in 4:
		await get_tree().physics_frame
	var kinds := {}
	for b: Dictionary in g.buildings:
		kinds[String(b.get("kind", ""))] = int(kinds.get(String(b.get("kind", "")), 0)) + 1
	print("NEW_TILES buildings=", kinds, " instances=", g.get_child_count())
	if int(kinds.get("house_shopflat", 0)) != 1:
		_fail("house_shopflat 没进入 buildings")
	if int(kinds.get("house_cornerstore", 0)) != 1:
		_fail("house_cornerstore 没进入 buildings")
	# 屋子元数据：两层店铺必须有楼梯记录/二层导航锚点，且可直接导航到各探测点。
	for b: Dictionary in g.buildings:
		var kind := String(b.get("kind", ""))
		if kind == "house_shopflat":
			if int(b.get("floors", 0)) != 2 or (b.get("stair_runs", []) as Array).is_empty():
				_fail("house_shopflat building_meta 缺两层/楼梯: " + str(b.keys()))
			if (b.get("nav_levels", []) as Array).size() < 2:
				_fail("house_shopflat 缺二层 nav_levels")
		if not PROBES.has(kind):
			continue
		var center: Vector3 = b["center"]
		var rot := float(b.get("rot", 0.0))
		# 只检查世界与导航，不凭本地坐标猜。
		_sync_nav()
		var start := NavigationServer3D.map_get_closest_point(_nav_map, g.player_spawn)
		for pr: Array in PROBES[kind]:
			var world: Vector3 = center + (pr[1] as Vector3).rotated(Vector3.UP, rot)
			var q := NavigationServer3D.map_get_closest_point(_nav_map, world)
			if q.distance_to(world) > 0.6:
				_fail("%s %s 无导航面(距 %.2f)" % [kind, pr[0], q.distance_to(world)])
				continue
			var path := NavigationServer3D.map_get_path(_nav_map, start, q, true)
			if path.is_empty() or path[path.size() - 1].distance_to(q) > 0.3:
				_fail("%s %s 从出生点不可达" % [kind, pr[0]])
			else:
				print("NEW_TILES_OK %s %s path_points=%d" % [kind, pr[0], path.size()])
		_drop_nav()
	_check_prop_colliders(g)
	await _check_doors(g)
	print("NEW_TILES_RESULT bad=", _bad.size())
	for s in _bad:
		print("NEW_TILES_BAD " + String(s))
	get_tree().quit(0 if _bad.is_empty() else 1)


## 门扇系统必须识别两张新房；商铺一层共 1+2=3 扇门，不把橱窗当门。
func _check_doors(g) -> void:
	var doors = DoorSystemScript.new()
	doors.name = "Doors"
	g.add_child(doors)
	for _i in 8:
		await get_tree().physics_frame
	var count: int = int(doors.call("door_count"))
	print("NEW_TILES doors=%d expected=3" % count)
	if count != 3:
		_fail("房门扇数量 %d != 3" % count)
	var leaves: Array = doors.get("_doors")
	var by_kind := {"house_shopflat": 0, "house_cornerstore": 0}
	for leaf in leaves:
		var hinge: Node3D = leaf.hinge
		var closest := ""
		var best := 1e9
		for b: Dictionary in g.buildings:
			var d: float = hinge.global_position.distance_to(b["center"])
			if d < best:
				best = d
				closest = String(b.get("kind", ""))
		if by_kind.has(closest):
			by_kind[closest] = int(by_kind[closest]) + 1
	print("NEW_TILES doors_by_kind=", by_kind)
	if int(by_kind["house_shopflat"]) != 1 or int(by_kind["house_cornerstore"]) != 2:
		_fail("新房分房门扇数不对: " + str(by_kind))


func _check_prop_colliders(g) -> void:
	var space := get_world_3d().direct_space_state
	for e in PROPS:
		var c: Vector3 = g.world_of_cell(int(e["x"]), int(e["y"]))
		var top := PhysicsRayQueryParameters3D.create(c + Vector3(0.0, 3.5, 0.0), c + Vector3(0.0, 0.05, 0.0), 1)
		top.collide_with_areas = false
		var hit: Dictionary = space.intersect_ray(top)
		if hit.is_empty():
			_fail("%s 无碰撞体" % e["id"])
		else:
			print("NEW_TILES_OK %s 顶部碰撞高=%.2f" % [e["id"], (hit["position"] as Vector3).y])
		if hit.is_empty() or (hit["position"] as Vector3).y < 0.5:
			_fail("%s 碰撞体过低/缺顶部" % e["id"])


func _sync_nav() -> void:
	var mesh: NavigationMesh = _level.get("navigation_mesh")
	if mesh == null:
		_fail("GridMapBuilder navigation_mesh 为空")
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
	_add_links(_level, _nav_map)
	NavigationServer3D.map_force_update(_nav_map)


func _add_links(node: Node, map: RID) -> void:
	for c in node.get_children():
		if c is NavigationLink3D:
			var link := NavigationServer3D.link_create()
			NavigationServer3D.link_set_map(link, map)
			NavigationServer3D.link_set_start_position(link, c.global_transform * c.start_position)
			NavigationServer3D.link_set_end_position(link, c.global_transform * c.end_position)
			NavigationServer3D.link_set_bidirectional(link, c.bidirectional)
			_nav_links.append(link)
		_add_links(c, map)


func _drop_nav() -> void:
	for link in _nav_links:
		NavigationServer3D.free_rid(link)
	_nav_links.clear()
	if _nav_region.is_valid():
		NavigationServer3D.free_rid(_nav_region)
		_nav_region = RID()
	if _nav_map.is_valid():
		NavigationServer3D.free_rid(_nav_map)
		_nav_map = RID()
