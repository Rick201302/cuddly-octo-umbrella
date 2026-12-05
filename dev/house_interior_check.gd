extends Node3D

## 房型室内可达性自检：每栋 house_4x4 / house_8x4 / house_2story 都按本地坐标取几个
## 必须走得到的点（门内、房间中部、二层楼面），检查 ① 点上有导航面 ② 从玩家出生点寻路可达。
## 加家具前后各跑一次对比。
## 用法: godot --headless --path . --quit-after 4000 res://dev/house_interior_check.tscn -- [map=district]

const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")

## 各房型的本地探测点（y=0.1 是一层楼面，3.1 是二层楼面）。
const PROBES := {
	"house_4x4": [
		["南门内", Vector3(0.0, 0.1, 1.3)],
		["房间中部", Vector3(0.0, 0.1, 0.3)],
		["西南角", Vector3(-0.9, 0.1, 0.9)],
	],
	"house_8x4": [
		["南门内", Vector3(0.0, 0.1, 1.3)],
		["西门内", Vector3(-3.2, 0.1, 0.0)],
		["西间中部", Vector3(-2.7, 0.1, 0.3)],
		["东间中部", Vector3(0.3, 0.1, 0.5)],
		["东间南侧", Vector3(1.2, 0.1, 0.9)],
		["东间中南", Vector3(0.3, 0.1, 0.9)],
		["东间正南", Vector3(1.2, 0.1, 0.5)],
	],
	"house_2story": [
		["一层锚点", Vector3(0.7, 0.1, 0.9)],
		["二层锚点", Vector3(0.7, 3.1, 0.9)],
	],
}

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
	var map_key := "district"
	for a in OS.get_cmdline_user_args():
		if String(a).begins_with("map="):
			map_key = String(a).substr(4)
	var g := GridMapBuilderScript.new()
	if map_key == "district":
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
	var start := NavigationServer3D.map_get_closest_point(_nav_map, _level.player_spawn)
	var total := 0
	var no_nav := 0
	var unreachable := 0
	var bad: Array = []
	var counts: Dictionary = {}
	for b: Dictionary in _level.buildings:
		var kind := String(b.get("kind", ""))
		if not PROBES.has(kind):
			continue
		counts[kind] = int(counts.get(kind, 0)) + 1
		var center: Vector3 = b["center"]
		var rot := float(b.get("rot", 0.0))
		for pr: Array in PROBES[kind]:
			total += 1
			var world: Vector3 = center + (pr[1] as Vector3).rotated(Vector3.UP, rot)
			var q := NavigationServer3D.map_get_closest_point(_nav_map, world)
			# 判据是"AI 能不能走到这个点附近"：0.6 米内有导航面且可达就算过。
			# （贴家具边的点会被腐蚀掉几十厘米，那是家具该有的样子，不是孤岛。）
			if q.distance_to(world) > 0.6:
				no_nav += 1
				bad.append("%s %s 无导航面(最近 %.2f @ %s 本地 %s)" % [kind, pr[0], q.distance_to(world),
					str(q), str((q - center).rotated(Vector3.UP, -rot))])
				continue
			var path := NavigationServer3D.map_get_path(_nav_map, start, q, true)
			if path.is_empty() or path[path.size() - 1].distance_to(q) > 0.3:
				unreachable += 1
				bad.append("%s %s 不可达" % [kind, pr[0]])
	print("HOUSE_CHECK %s 栋数=%s 探测点=%d 无导航面=%d 不可达=%d"
		% [map_key, str(counts), total, no_nav, unreachable])
	for s in bad:
		print("HOUSE_CHECK   %s" % s)
	_drop_nav()
	get_tree().quit(0 if bad.is_empty() else 1)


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
