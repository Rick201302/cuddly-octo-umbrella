extends Node

## 三层公寓几何探针：几何尺寸一律从 building_meta 的 stair_runs / floor_tops 读，
## 不在探针里另抄一份踏步参数。旧版抄的是「8 级 × rise 0.4、z -3.55 起步」，
## tile_kit 后来改成 12 级 × 0.2758，探针就一直在报 32 个假 blocker。
##
## 四种朝向各摆一栋，逐段查四件事：
##   ① 每一级踏面上方 1.85 米（胶囊高）内没有遮挡 —— 梯 3 的高位踏面能过，就等于
##      屋面洞口和梯顶对齐了；
##   ② 末级踏面与它西侧楼面的高差落在 -0.2..0.35 米（玩家/敌人登步范围）；
##   ③ 梯顶标高 == building_meta 声明的上一层楼面标高（±0.02 米）；
##   ④ 逐层导航连通 1F→2F→3F→屋面。
## 用法: godot --headless --path . --log-file dev\threestory_probe.log res://dev/threestory_probe.tscn

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

const CAPSULE_H := 1.85
const SLOT_X := [-40.0, -20.0, 0.0, 20.0]
const SLOT_Z := 0.0
const TIER := ["1F→2F", "2F→3F", "3F→屋面"]

var _problems := 0


func _ready() -> void:
	GameState.skip_save_load = true
	# 空图（只铺沥青地面），避免与真实布局叠放干扰判断。
	var data := {"cols": 24, "rows": 24, "tiles": []}
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()

	var kit = TileKitScript.new()
	var metas: Array[Dictionary] = []
	for i in 4:
		# 必须把格中心交给 build：building_meta 的 center 就是它，探针按 center + 局部坐标
		# 打射线。给 pivot 预置位置、再传 center=ZERO 会让四栋楼的探针全打在原点那栋上。
		var meta: Dictionary = kit.build(grid, "house_3story",
			Vector3(SLOT_X[i], 0, SLOT_Z), float(i) * PI * 0.5)
		metas.append(meta["building"] as Dictionary)
	for _i in 3:
		await get_tree().physics_frame
	grid._bake()
	for _i in 6:
		await get_tree().physics_frame

	var space := get_viewport().world_3d.direct_space_state
	# 导航查询必须走一张独立地图：场景 World3D 那张在 headless 一次性构建下走异步迭代，
	# map_get_closest_point 永远返回一楼地面（老版本探针因此假报「连通」）。
	var nav_map := _sync_nav(grid)

	for i in 4:
		_check(space, nav_map, metas[i], i)
	print("PROBE: 结论 problems=%d" % _problems)
	get_tree().quit(0 if _problems == 0 else 1)


func _check(space: PhysicsDirectSpaceState3D, nav_map: RID, b: Dictionary, index: int) -> void:
	var center: Vector3 = b["center"]
	var rot := float(b.get("rot", 0.0))
	var runs: Array = b.get("stair_runs", [])
	var tops: Array = b.get("floor_tops", [])
	var levels: Array = b.get("nav_levels", [])
	var bad: Array[String] = []
	var blocked := 0
	var min_clear := 99.0
	var lips: Array[String] = []
	for ri in runs.size():
		var run: Dictionary = runs[ri]
		var x := float(run["x"])
		var z0 := float(run["z0"])
		var dir := float(run["dir"])
		var y0 := float(run["y0"])
		var rise := float(run["rise"])
		var rl := float(run["run"])
		var steps := int(run["steps"])
		for i in steps:
			var tread := y0 + rise * float(i + 1)
			var local := Vector3(x, tread, z0 + dir * rl * (float(i) + 0.5))
			var wpos := center + local.rotated(Vector3.UP, rot)
			var hit := _ray(space, wpos + Vector3(0, 0.06, 0), wpos + Vector3(0, CAPSULE_H, 0))
			if not hit.is_empty():
				blocked += 1
				var clear := float(hit.position.y) - wpos.y
				min_clear = minf(min_clear, clear)
				bad.append("%s 第%d级净空仅 %.2f 米" % [TIER[ri], i, clear])
		# 梯顶标高必须等于声明的上一层楼面（屋面也是 floor_tops 的最后一项）
		var top_y := y0 + rise * float(steps)
		var want_top := float(tops[mini(ri + 1, tops.size() - 1)])
		if absf(top_y - want_top) > 0.02:
			bad.append("%s 梯顶 %.2f ≠ 楼面 %.2f" % [TIER[ri], top_y, want_top])
		# 末级旁边（局部 x = landing_x）必须真的是上一层楼面，且高差在登步范围内
		var last_z := z0 + dir * rl * (float(steps) - 0.5)
		var landing_x := float(run["landing_x"])
		var landing := center + Vector3(landing_x, 0.0, last_z).rotated(Vector3.UP, rot)
		var floor_hit := _ray(space, landing + Vector3(0, top_y + 1.2, 0),
			landing + Vector3(0, y0 + 0.3, 0))
		if floor_hit.is_empty():
			bad.append("%s 末级西侧没有楼面" % TIER[ri])
		else:
			var lip := float(floor_hit.position.y) - top_y
			lips.append("%s %+.2f" % [TIER[ri], lip])
			if lip > 0.35 or lip < -0.2:
				bad.append("%s 末级与楼面差 %.2f 米" % [TIER[ri], lip])
	# 逐层导航连通
	var nav_ok := ""
	for i in levels.size() - 1:
		var start := center + (levels[i] as Vector3).rotated(Vector3.UP, rot)
		var goal := center + (levels[i + 1] as Vector3).rotated(Vector3.UP, rot)
		var path := NavigationServer3D.map_get_path(nav_map, start, goal, true)
		var reach := 99.0
		if not path.is_empty():
			reach = path[path.size() - 1].distance_to(goal)
		nav_ok += "%s%s(%d点,%.2f)" % ["" if i == 0 else " ", TIER[mini(i, 2)], path.size(), reach]
		if path.size() <= 1 or reach >= 2.0:
			bad.append("%s 导航不连通（%d 点，端点误差 %.2f 米）" % [TIER[mini(i, 2)], path.size(), reach])
	print("PROBE: 楼%d rot=%d 层顶 %s | 踏面阻塞 %d/%d 最小净空 %.2f | 末级高差 %s" % [
		index, index, str(tops), blocked, runs.size() * 12, min_clear,
		" ".join(lips)])
	print("PROBE: 楼%d 导航 %s" % [index, nav_ok])
	if bad.is_empty():
		print("PROBE: 楼%d OK" % index)
	else:
		_problems += bad.size()
		for s in bad:
			print("PROBE: 楼%d %s" % [index, s])


## 用烘焙好的导航网格建一张独立查询地图，并把场景里的 NavigationLink3D 复制进来。
func _sync_nav(grid: Node3D) -> RID:
	var mesh: NavigationMesh = grid.get("navigation_mesh")
	if mesh == null:
		return RID()
	var map := NavigationServer3D.map_create()
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.map_set_cell_size(map, mesh.cell_size)
	NavigationServer3D.map_set_cell_height(map, mesh.cell_height)
	NavigationServer3D.map_set_up(map, Vector3.UP)
	NavigationServer3D.map_set_active(map, true)
	var region := NavigationServer3D.region_create()
	NavigationServer3D.region_set_use_async_iterations(region, false)
	NavigationServer3D.region_set_map(region, map)
	NavigationServer3D.region_set_navigation_mesh(region, mesh)
	_add_links(grid, map)
	NavigationServer3D.map_force_update(map)
	return map


func _add_links(node: Node, map: RID) -> void:
	for c in node.get_children():
		if c is NavigationLink3D:
			var link := NavigationServer3D.link_create()
			NavigationServer3D.link_set_map(link, map)
			NavigationServer3D.link_set_start_position(link, c.global_transform * c.start_position)
			NavigationServer3D.link_set_end_position(link, c.global_transform * c.end_position)
			NavigationServer3D.link_set_bidirectional(link, c.bidirectional)
		_add_links(c, map)


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	return space.intersect_ray(q)
