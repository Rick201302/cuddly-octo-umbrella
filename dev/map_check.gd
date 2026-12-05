extends Node

## 地图完整性检查：把每张预设/自定义地图真正构建一遍，断言导航、掩体、出生点。
## 用法: godot --headless --path . --log-file dev\map_check.log res://dev/map_check.tscn
## 判据：能加载、瓦片 id 全在表里、导航有面、掩体点非空、敌人出生点 ≥8 且不落在建筑上。

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")


func _ready() -> void:
	GameState.skip_save_load = true
	var failures := 0
	var names: Array = MapStoreScript.list_names()
	print("MAP: 待检地图 %d 张 — %s" % [names.size(), ", ".join(names)])
	if names.is_empty():
		push_error("MAP: 一张地图都没有读取到")
		get_tree().quit(1)
		return

	for map_name in names:
		var data: Dictionary = MapStoreScript.load_named(String(map_name))
		if data.is_empty():
			push_error("MAP: %s 读取失败" % map_name)
			failures += 1
			continue

		# 瓦片 id 必须都在表里：写错的 id 运行时会静默丢掉，只看画面发现不了。
		var unknown := {}
		for entry: Dictionary in data.get("tiles", []):
			var tile_id := String(entry.get("id", ""))
			if not TileDefsScript.has_tile(tile_id):
				unknown[tile_id] = true

		var grid = GridMapBuilderScript.new()
		grid.name = "MapCheck"
		add_child(grid)
		grid.configure(data)
		var started := Time.get_ticks_msec()
		grid.build()
		var build_ms := Time.get_ticks_msec() - started
		# 碰撞体与导航地图都要等物理帧才进空间；下面的楼梯断言依赖这两样。
		# 建图后自检（掩体点剔除 / 敌出生点可达性）在 0.2 秒后跑完，先等它。
		while grid.get("cover_validation_done") != true:
			await get_tree().physics_frame
		for _i in 3:
			await get_tree().physics_frame
		# 一次性 headless 构建里 NavigationRegion3D 的网格是刚烘焙出来的，服务器这边
		# 还挂着空网格：不显式推一次，map_get_path / get_closest_point 恒返回空，
		# 所有楼梯断言都会假报「不连通」。
		_sync_nav(grid)

		var polys := 0
		if grid.navigation_mesh != null:
			polys = grid.navigation_mesh.get_polygon_count()
		var cols := int(data.get("cols", 16))
		var rows := int(data.get("rows", 16))
		var cell := float(data.get("cell", TileDefsScript.CELL))
		var size: Vector2 = grid.world_size()
		var spawn_ok: bool = bool(grid.play_bounds.has_point(
			Vector2(grid.player_spawn.x, grid.player_spawn.z)))
		var spawn_free: bool = not bool(grid.call("_blocked_at", grid.player_spawn))
		var spawns: Array = grid.enemy_spawns

		var lamp_count := _count_lights(grid)
		var problems: Array[String] = []
		problems.append_array(_check_stairs(grid))
		_drop_nav()
		if not unknown.is_empty():
			problems.append("未知瓦片 %s" % str(unknown.keys()))
		if polys <= 0:
			problems.append("导航为空")
		if grid.cover_points.is_empty():
			problems.append("没有掩体点")
		if spawns.size() < 8:
			problems.append("敌人出生点只有 %d 个" % spawns.size())
		if not is_equal_approx(size.x, float(cols) * cell):
			problems.append("宽 %.1f ≠ %d 格 × %.1fm" % [size.x, cols, cell])
		if not is_equal_approx(size.y, float(rows) * cell):
			problems.append("深 %.1f ≠ %d 格 × %.1fm" % [size.y, rows, cell])
		if not spawn_ok:
			problems.append("玩家出生点在图外")
		if not spawn_free:
			problems.append("玩家出生点被建筑占住")
		if lamp_count == 0:
			problems.append("没有任何室内光源")

		if problems.is_empty():
			print("MAP: %s OK — %d×%d (%.0f×%.0f m) 导航面=%d 掩体=%d 敌出生=%d 光源=%d 构建=%dms" % [
				map_name, cols, rows, size.x, size.y, polys,
				grid.cover_points.size(), spawns.size(), lamp_count, build_ms])
		else:
			push_error("MAP: %s 异常 — %s" % [map_name, ", ".join(problems)])
			failures += 1

		grid.queue_free()
		await get_tree().process_frame

	print("MAP: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)


## 楼梯能不能真的上去。几何尺寸直接从 building_meta 的 stair_runs 读，
## 不再在 tile_kit 和这里各写一份常量——改了踏步尺寸，断言跟着走，不会静默失配。
## 每段梯查四件事：
##   ① 每级踏面上方 1.85 米内不能有东西；② 末级与相邻上层楼面高差 ≤ 0.35 米
##   （自动登步范围）；③ 梯口到梯顶在导航网格上连通；④ 3story 三段各自都要通。
## 导航查询必须带真实楼层高度：把目标 y 压在地面高度会让最近点永远落在一楼，
## 于是所有多层楼都假报「不连通」。
const CAPSULE_H := 1.85

var _nav_map := RID()
var _nav_region := RID()
var _nav_links: Array[RID] = []


## 给刚烘焙好的导航网格建一张独立查询地图。
## 场景里那张 World3D 地图在 headless 一次性构建下走异步迭代，查询恒返回 (0,0,0)，
## 所有楼梯断言都会假报「不连通」。独立地图 + 关异步迭代 + 显式补 link，
## 量到的才是网格本身的连通性。
func _sync_nav(grid: Node3D) -> RID:
	_drop_nav()
	var mesh: NavigationMesh = grid.get("navigation_mesh")
	if mesh == null:
		return RID()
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
	return _nav_map


## 把场景里的 NavigationLink3D 复制成服务器 link，独立地图才能跨层寻路。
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


func _check_stairs(grid: Node3D) -> Array[String]:
	var problems: Array[String] = []
	var space: PhysicsDirectSpaceState3D = grid.get_world_3d().direct_space_state
	var nav_map: RID = _sync_nav(grid)
	var total := 0
	var ok := 0
	for b in grid.buildings:
		var bottom: Vector3 = b.get("stair", Vector3.ZERO)
		var top: Vector3 = b.get("stair_top", Vector3.ZERO)
		var runs: Array = b.get("stair_runs", [])
		var kind := String(b.get("kind", "?"))
		var center: Vector3 = b.get("center", Vector3.ZERO)
		var label := "%s@(%d,%d)" % [kind, int(center.x), int(center.z)]
		if runs.is_empty():
			# 非瓦片楼体（废墟街区的程序化楼、建筑工坊预制件）：只查元数据成不成套。
			if bottom == Vector3.ZERO and top == Vector3.ZERO:
				continue
			total += 1
			if bottom == Vector3.ZERO or top == Vector3.ZERO:
				problems.append("%s 只回了一个楼梯端点" % label)
			elif Vector2(top.x - bottom.x, top.z - bottom.z).length() < 1.0:
				problems.append("%s 楼梯起止点水平距离不足" % label)
			else:
				ok += 1
			continue
		total += 1
		var rot := float(b.get("rot", 0.0))
		var bad: Array[String] = []
		var levels: Array = b.get("nav_levels", [])
		for ri in runs.size():
			var run: Dictionary = runs[ri]
			bad.append_array(_check_run(space, nav_map, center, rot, kind, ri, run, levels))
		if bad.is_empty():
			ok += 1
		else:
			problems.append("%s %s" % [label, "；".join(bad)])

	if total > 0:
		print("MAP:   楼梯 %d 栋，通过 %d 栋" % [total, ok])
	return problems


## 单段梯的三项几何断言 + 一项导航连通断言。
func _check_run(space: PhysicsDirectSpaceState3D, nav_map: RID, center: Vector3, rot: float,
		kind: String, index: int, run: Dictionary, levels: Array) -> Array[String]:
	var bad: Array[String] = []
	var tag := "%s第%d段" % [kind, index + 1] if kind == "house_3story" else kind
	var x := float(run["x"])
	var z0 := float(run["z0"])
	var dir := float(run["dir"])
	var y0 := float(run["y0"])
	var rise := float(run["rise"])
	var run_len := float(run["run"])
	var steps := int(run["steps"])
	var landing_x := float(run["landing_x"])
	var blocked: Array[String] = []
	for i in steps:
		var tread := y0 + rise * float(i + 1)
		var local := Vector3(x, tread, z0 + dir * run_len * (float(i) + 0.5))
		var wpos := center + local.rotated(Vector3.UP, rot)
		var hit := _ray(space, wpos + Vector3(0, 0.06, 0), wpos + Vector3(0, CAPSULE_H, 0))
		if not hit.is_empty():
			blocked.append("%d(净空%.2f)" % [i, float(hit.position.y) - wpos.y])
	if not blocked.is_empty():
		bad.append("%s 踏面净空不足：%s" % [tag, ", ".join(blocked)])
		return bad
	var last_z := z0 + dir * run_len * (float(steps) - 0.5)
	var top_y := y0 + rise * float(steps)
	# 末级旁边必须真的是上一层楼面，高差落在自动登步范围内
	var landing := center + Vector3(landing_x, 0.0, last_z).rotated(Vector3.UP, rot)
	var floor_hit := _ray(space, landing + Vector3(0, top_y + 1.5, 0), landing + Vector3(0, y0 + 0.3, 0))
	if floor_hit.is_empty():
		bad.append("%s 末级旁边没有上一层楼面" % tag)
		return bad
	var lip := float(floor_hit.position.y) - top_y
	if lip > 0.35 or lip < -0.2:
		bad.append("%s 末级与楼面差 %.2f 米，上不去" % [tag, lip])
		return bad
	# 导航连通：本层楼面锚点 → 上一层楼面锚点。
	# 不能用梯口当地面锚点：踏面只有 0.3 米深（不到 agent_radius 0.5 的两倍），
	# 梯格在导航网格上不产面，梯口那个点会被吸到室外地面上，于是永远量不出跨层。
	if levels.size() <= index + 1:
		bad.append("%s 缺少楼面导航锚点" % tag)
		return bad
	var start := center + (levels[index] as Vector3).rotated(Vector3.UP, rot)
	var goal := center + (levels[index + 1] as Vector3).rotated(Vector3.UP, rot)
	var path := NavigationServer3D.map_get_path(nav_map, start, goal, true)
	if path.size() <= 1 or path[path.size() - 1].distance_to(goal) >= 2.0:
		bad.append("%s 梯口到梯顶在导航网格上不连通（%d 个路点）" % [tag, path.size()])
	return bad


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	return space.intersect_ray(q)


## 递归统计一棵子树里的点光源数量（室内灯 + 路灯）。
func _count_lights(node: Node) -> int:
	var count := 0
	for child in node.get_children():
		if child is OmniLight3D:
			count += 1
		count += _count_lights(child)
	return count
