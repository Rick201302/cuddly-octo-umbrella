extends Node3D

## 临时探针：单独烘一栋房型，打印室内导航多边形的高度分布（查家具顶上有没有被烘出导航面）。
## 用法: godot --headless --path . --quit-after 3000 res://dev/_house_nav_probe.tscn -- [house_8x4]

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")

var _nav_map := RID()
var _nav_region := RID()


func _ready() -> void:
	var id := "house_8x4"
	for a in OS.get_cmdline_user_args():
		if String(a).begins_with("id="):
			id = String(a).substr(3)
	GameState.skip_save_load = true
	var kit = TileKitScript.new()
	var root := Node3D.new()
	add_child(root)
	# 垫一块大地面，模拟地图里的地坪
	kit.add_box(root, Vector3(0, -0.08, 0), Vector3(20.0, 0.16, 20.0),
		kit.mat_simple(Color(0.5, 0.5, 0.5), "concrete"))
	kit.build(root, id, Vector3.ZERO, 0.0)
	for _i in 4:
		await get_tree().physics_frame
	var nav := NavigationMesh.new()
	nav.cell_size = 0.25
	nav.cell_height = 0.25
	nav.agent_radius = 0.5
	nav.agent_height = 2.0
	nav.agent_max_climb = 0.5
	nav.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav.geometry_collision_mask = 1
	_nav_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_use_async_iterations(_nav_map, false)
	NavigationServer3D.map_set_cell_size(_nav_map, nav.cell_size)
	NavigationServer3D.map_set_cell_height(_nav_map, nav.cell_height)
	NavigationServer3D.map_set_up(_nav_map, Vector3.UP)
	NavigationServer3D.map_set_active(_nav_map, true)
	NavigationServer3D.region_create()
	_nav_region = NavigationServer3D.region_create()
	NavigationServer3D.region_set_use_async_iterations(_nav_region, false)
	NavigationServer3D.region_set_map(_nav_region, _nav_map)
	var src := NavigationMeshSourceGeometryData3D.new()
	NavigationServer3D.parse_source_geometry_data(nav, src, root)
	NavigationServer3D.bake_from_source_geometry_data(nav, src)
	NavigationServer3D.region_set_navigation_mesh(_nav_region, nav)
	NavigationServer3D.map_force_update(_nav_map)
	var buckets: Dictionary = {}
	for i in nav.get_polygon_count():
		var vs := nav.get_polygon(i)
		var lo := 1e9
		var hi := -1e9
		var cx := 0.0
		var cz := 0.0
		for v in vs:
			var p := nav.get_vertices()[v]
			lo = minf(lo, p.y)
			hi = maxf(hi, p.y)
			cx += p.x
			cz += p.z
		cx /= float(vs.size())
		cz /= float(vs.size())
		var key := "%.2f..%.2f" % [lo, hi]
		if not buckets.has(key):
			buckets[key] = {"n": 0, "x": [], "z": []}
		buckets[key]["n"] += 1
		if (buckets[key]["x"] as Array).size() < 6:
			(buckets[key]["x"] as Array).append(snappedf(cx, 0.01))
			(buckets[key]["z"] as Array).append(snappedf(cz, 0.01))
	print("HOUSE_NAV %s 多边形=%d 顶点=%d" % [id, nav.get_polygon_count(), nav.get_vertices().size()])
	for pt: Vector3 in [Vector3(1.2, 0.1, 0.5), Vector3(1.2, 0.1, 0.9), Vector3(0.3, 0.1, 0.9),
			Vector3(2.0, 0.1, 0.9), Vector3(2.9, 0.1, 0.9), Vector3(1.2, 0.1, 1.2)]:
		var q := NavigationServer3D.map_get_closest_point(_nav_map, pt)
		print("HOUSE_NAV   探测 %s 最近导航 %s 距离=%.3f" % [str(pt), str(q), q.distance_to(pt)])
	for key: String in buckets:
		var b: Dictionary = buckets[key]
		print("HOUSE_NAV   y=%s 数量=%d 样例中心 x=%s z=%s" % [key, b["n"], str(b["x"]), str(b["z"])])
	NavigationServer3D.free_rid(_nav_region)
	NavigationServer3D.free_rid(_nav_map)
	get_tree().quit(0)
