extends Node3D

## 临时探针：查指定世界点上的碰撞面与导航多边形，或查从玩家出生点到这些点的寻路。
## 用法: godot --headless --path . res://dev/_nav_probe.tscn -- [path] x,y,z [x,y,z ...]
##   不带 path：打印该点上的碰撞面、重叠体、导航多边形顶点（定位导航孤岛来源）。
##   带 path：打印从玩家出生点出发的寻路结果（可达/不可达 + 路径长度）。

const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")

var _level
var _nav_map := RID()
var _nav_region := RID()
var _nav_links: Array[RID] = []


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	GameState.map_size = "medium"
	LevelBuilder.forced_seed = 424242
	var pts: Array[Vector3] = []
	var path_mode := false
	var map_key := "longstreet"
	for a in OS.get_cmdline_user_args():
		if String(a) == "path":
			path_mode = true
			continue
		if String(a).begins_with("map="):
			map_key = String(a).substr(4)
			continue
		var parts := String(a).split(",")
		if parts.size() == 3:
			pts.append(Vector3(float(parts[0]), float(parts[1]), float(parts[2])))
	if pts.is_empty():
		push_error("PROBE: 没给点")
		get_tree().quit(1)
		return
	var g := GridMapBuilderScript.new()
	if map_key == "ind04":
		g.configure(Ind04GenScript.new().build("medium"))
	elif map_key == "district":
		g.configure(MapStoreScript.load_named("临城街区_medium"))
	else:
		g.configure(MapStoreScript.load_named("远郊长街"))
	_level = g
	add_child(_level)
	_level.build()
	while not _level.cover_validation_done:
		await get_tree().physics_frame
	for _i in 4:
		await get_tree().physics_frame
	_sync_nav()
	for p in pts:
		if path_mode:
			_path(p)
		else:
			_probe(p)
	_drop_nav()
	get_tree().quit(0)


## 从玩家出生点寻路到 p：打印是否连通、路径长度、路径点数。
func _path(p: Vector3) -> void:
	var start := NavigationServer3D.map_get_closest_point(_nav_map, _level.player_spawn)
	var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
	var path := NavigationServer3D.map_get_path(_nav_map, start, q, true)
	var total := 0.0
	for i in range(1, path.size()):
		total += path[i - 1].distance_to(path[i])
	var ok := path.size() > 1 and path[path.size() - 1].distance_to(q) <= 1.0
	print("PROBE 寻路 目标=(%.1f,%.1f,%.1f) 导航点=(%.2f,%.2f,%.2f) 离导航=%.2f 可达=%s 点数=%d 长度=%.1f" % [
		p.x, p.y, p.z, q.x, q.y, q.z, q.distance_to(p), str(ok), path.size(), total])


var _printed_aabb := false


func _probe(p: Vector3) -> void:
	print("PROBE ==== 点 (%.2f,%.2f,%.2f)" % [p.x, p.y, p.z])
	if not _printed_aabb:
		_printed_aabb = true
		var mm: NavigationMesh = _level.get("navigation_mesh")
		var vs := mm.get_vertices()
		var lo := Vector3(INF, INF, INF)
		var hi := Vector3(-INF, -INF, -INF)
		for v in vs:
			lo = lo.min(v)
			hi = hi.max(v)
		print("PROBE   导航网格 多边形=%d 顶点=%d 包围盒=(%.2f,%.2f,%.2f)..(%.2f,%.2f,%.2f)" % [
			mm.get_polygon_count(), vs.size(), lo.x, lo.y, lo.z, hi.x, hi.y, hi.z])
	var wq := NavigationServer3D.map_get_closest_point(get_world_3d().navigation_map, p)
	print("PROBE   世界图最近导航点=(%.2f,%.2f,%.2f) 距离=%.3f" % [wq.x, wq.y, wq.z, wq.distance_to(p)])
	var space := get_world_3d().direct_space_state
	var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
	print("PROBE   最近导航点=(%.2f,%.2f,%.2f) 距离=%.3f" % [q.x, q.y, q.z, q.distance_to(p)])
	var y0 := 6.0
	for _i in 8:
		var rq := PhysicsRayQueryParameters3D.create(Vector3(p.x, y0, p.z), Vector3(p.x, -2.0, p.z))
		rq.collision_mask = 1
		var hit := space.intersect_ray(rq)
		if hit.is_empty():
			break
		var pos: Vector3 = hit["position"]
		print("PROBE   面 y=%.3f %s" % [pos.y, _desc(hit["collider"])])
		y0 = pos.y - 0.02
		if y0 < -1.0:
			break
	var sq := PhysicsShapeQueryParameters3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.1, 0.1, 0.1)
	sq.shape = box
	sq.transform = Transform3D(Basis(), q)
	sq.collision_mask = 1
	for r in space.intersect_shape(sq, 8):
		print("PROBE   重叠 %s" % _desc(r["collider"]))
	var mesh: NavigationMesh = _level.get("navigation_mesh")
	var verts := mesh.get_vertices()
	for pi in mesh.get_polygon_count():
		var poly := mesh.get_polygon(pi)
		var minx := INF
		var maxx := -INF
		var minz := INF
		var maxz := -INF
		var miny := INF
		var maxy := -INF
		for idx in poly:
			var v := verts[idx]
			minx = minf(minx, v.x)
			maxx = maxf(maxx, v.x)
			minz = minf(minz, v.z)
			maxz = maxf(maxz, v.z)
			miny = minf(miny, v.y)
			maxy = maxf(maxy, v.y)
		if q.x < minx - 0.05 or q.x > maxx + 0.05 or q.z < minz - 0.05 or q.z > maxz + 0.05:
			continue
		var s := ""
		for idx in poly:
			var v := verts[idx]
			s += "(%.2f,%.2f,%.2f) " % [v.x, v.y, v.z]
		print("PROBE   多边形#%d y=%.2f..%.2f 顶点 %s" % [pi, miny, maxy, s])


func _desc(c: Object) -> String:
	if c == null or not is_instance_valid(c):
		return "null"
	var s := String(c.get_class())
	if c is Node3D:
		var n := c as Node3D
		s += " pos=(%.2f,%.2f,%.2f) rot=(%.0f,%.0f,%.0f) scale=%.2f" % [
			n.global_position.x, n.global_position.y, n.global_position.z,
			n.global_rotation_degrees.x, n.global_rotation_degrees.y, n.global_rotation_degrees.z,
			n.scale.x]
		for ch in n.get_children():
			if ch is CollisionShape3D:
				var sh = ch.shape
				if sh is BoxShape3D:
					s += " [box %.2fx%.2fx%.2f]" % [sh.size.x, sh.size.y, sh.size.z]
				elif sh is CylinderShape3D:
					s += " [cyl r=%.2f h=%.2f]" % [sh.radius, sh.height]
				else:
					s += " [%s]" % String(sh.get_class())
	return s


func _sync_nav() -> void:
	var mesh: NavigationMesh = _level.get("navigation_mesh")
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
	if _nav_map.is_valid():
		NavigationServer3D.free_rid(_nav_map)
	_nav_region = RID()
	_nav_map = RID()
