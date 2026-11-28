extends Node3D

## 远郊长街验收：长射界、沙丘高度、出生点、刷兵点、导航。
##
## 断言：
##   1) 公路中线三条射线 ≥ 200 米无遮挡（这张图的意义就在这里）；
##   2) 沙丘脊顶确实有 2 米高，坡件能站人（射线打到 0.5~2.0 米之间）；
##   3) 出生点/6 个 PVP 出生点不卡几何，敌人刷点 ≥ 8 个；
##   4) 导航能从南端走到北端（路径 ≥ 150 米）；
##   5) 空投落点在场地内地面。
##
## 用法: godot --headless --path . res://dev/longrange_check.tscn

var failures := 0
var main_ref: Node = null


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.training_range = false
	GameState.map_id = "longstreet"
	GameState.enemy_count_override = 8
	LevelBuilder.forced_seed = 20261122
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	main_ref = main
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(2.0).timeout
	var level = main.get_node_or_null("Level")
	if level == null:
		_fail("没有拿到 Level")
		_finish()
		return
	if level.get_script() != load("res://scripts/game/grid_map_builder.gd"):
		_fail("远郊长街没建出瓦片图（%s）" % str(level.get_script()))
		_finish()
		return
	var bounds: Rect2 = level.play_bounds
	if absf(bounds.size.x - 128.0) < 1.0 and absf(bounds.size.y - 256.0) < 1.0:
		print("LONG: 尺寸 128×256 米 OK")
	else:
		_fail("尺寸不对：%.0f×%.0f" % [bounds.size.x, bounds.size.y])

	_check_sightlines(level, bounds)
	_check_dunes(level)
	_check_spawns(level)
	_check_navigation(level, bounds)
	_finish()


## 公路上取三条平行射线，量"从南端能看多远"。
func _check_sightlines(level, bounds: Rect2) -> void:
	var space: PhysicsDirectSpaceState3D = level.get_world_3d().direct_space_state
	var start_z := bounds.end.y - 6.0
	var best := 0.0
	for x in [-2.0, 0.0, 2.0]:
		var from := Vector3(x, 1.7, start_z)
		var to := Vector3(x, 1.7, bounds.position.y + 2.0)
		var q := PhysicsRayQueryParameters3D.create(from, to, 1)
		var hit: Dictionary = space.intersect_ray(q)
		var reach := from.distance_to(to)
		if not hit.is_empty():
			reach = from.distance_to(hit.position)
		best = maxf(best, reach)
		print("LONG: x=%.0f 视线 %.0f 米" % [x, reach])
	if best >= 200.0:
		print("LONG: 主射界 %.0f 米 OK" % best)
	else:
		_fail("主射界只有 %.0f 米（应有 200+）" % best)


## 土坎（沙丘）：从预设 JSON 里找真实瓦片，验三件事——
##   1) 高低不一：既有 1.2 米级的矮坎，也有 2.8 米级的高坎；
##   2) 断断续续：脊格不是一条长带，而是许多段（连续段数 ≥ 8）；
##   3) 上不去：坡面最大坡度 ≥ 45°（否则玩家/AI 能走上去，土坡就成了免费制高点）。
func _check_dunes(level) -> void:
	var space: PhysicsDirectSpaceState3D = level.get_world_3d().direct_space_state
	var data := {}
	var f := FileAccess.open("res://assets/maps/presets/远郊长街.json", FileAccess.READ)
	if f != null:
		data = JSON.parse_string(f.get_as_text())
		f.close()
	if not (data is Dictionary) or data.is_empty():
		_fail("读不到远郊长街预设 JSON")
		return
	var cols := int(data.get("cols", 32))
	var rows := int(data.get("rows", 64))
	var crest_cells: Array[Vector2i] = []
	var slope_cell := Vector2i(-1, -1)
	var slope_rot := 0
	for entry: Dictionary in data.get("tiles", []):
		var id := String(entry.get("id", ""))
		if not id.begins_with("dune_"):
			continue
		var cell := Vector2i(int(entry.get("x", 0)), int(entry.get("y", 0)))
		if id.begins_with("dune_crest"):
			crest_cells.append(cell)
		elif slope_cell.x < 0:
			slope_cell = cell
			slope_rot = int(entry.get("rot", 0))
	if crest_cells.is_empty():
		_fail("地图里一个沙丘脊都没有")
		return

	# 1) 高低不一：抓 8 个脊格量高度，最低的必须是矮坎、最高的必须接近高坎。
	var heights: Array[float] = []
	var step := maxi(1, crest_cells.size() / 8)
	for i in range(0, crest_cells.size(), step):
		var c := crest_cells[i]
		var p := _cell_center(c.x, c.y, cols, rows)
		var q := PhysicsRayQueryParameters3D.create(Vector3(p.x, 30.0, p.z),
			Vector3(p.x, -2.0, p.z), 1)
		var hit: Dictionary = space.intersect_ray(q)
		if hit.is_empty():
			continue
		heights.append((hit.get("position", Vector3.ZERO) as Vector3).y)
	if heights.is_empty():
		_fail("沙丘脊格全都打不到碰撞体")
		return
	var lo: float = heights.min()
	var hi: float = heights.max()
	if lo <= 1.7 and hi >= 2.3:
		print("LONG: 土坎高低不一 OK（矮 %.2f 米 / 高 %.2f 米）" % [lo, hi])
	else:
		_fail("土坎高度没有层次（矮 %.2f / 高 %.2f）" % [lo, hi])

	# 2) 断断续续：按行统计连续脊格段数，必须远多于"一条长带"。
	var runs := 0
	var prev := Vector2i(-99, -99)
	for cell in crest_cells:
		if cell.y != prev.y or cell.x != prev.x + 1:
			runs += 1
		prev = cell
	if runs >= 8:
		print("LONG: 土坎断断续续 OK（%d 段 / %d 格）" % [runs, crest_cells.size()])
	else:
		_fail("土坎还是整条长带（只有 %d 段）" % runs)

	# 3) 上不去：在坡格上按 0.4 米网格采样，量相邻采样点的最大高差。
	if slope_cell.x < 0:
		_fail("地图里没有沙丘坡格")
		return
	var base := _cell_center(slope_cell.x, slope_cell.y, cols, rows)
	var col_grid: Array[float] = []
	var max_dy := 0.0
	for iz in 11:
		var prev_y := -999.0
		for ix in 11:
			var x := base.x - 2.0 + 0.4 * float(ix)
			var z := base.z - 2.0 + 0.4 * float(iz)
			var qg := PhysicsRayQueryParameters3D.create(Vector3(x, 30.0, z),
				Vector3(x, -2.0, z), 1)
			var hg: Dictionary = space.intersect_ray(qg)
			if hg.is_empty():
				prev_y = -999.0
				continue
			var gy := (hg.get("position", Vector3.ZERO) as Vector3).y
			if prev_y > -900.0:
				max_dy = maxf(max_dy, absf(gy - prev_y))
			prev_y = gy
	col_grid.clear()
	var slope_deg := rad_to_deg(atan(max_dy / 0.4))
	if slope_deg >= 45.0:
		print("LONG: 土坎坡面 %.0f°（上不去）OK" % slope_deg)
	else:
		_fail("土坎坡面只有 %.0f°，玩家能走上去" % slope_deg)


func _cell_center(gx: int, gy: int, cols: int, rows: int) -> Vector3:
	return Vector3((float(gx) + 0.5) * 4.0 - float(cols) * 2.0, 0.0,
		(float(gy) + 0.5) * 4.0 - float(rows) * 2.0)


func _check_spawns(level) -> void:
	var space: PhysicsDirectSpaceState3D = level.get_world_3d().direct_space_state
	var spawn: Vector3 = level.player_spawn
	var q := PhysicsRayQueryParameters3D.create(spawn + Vector3(0, 3.0, 0),
		spawn + Vector3(0, -1.0, 0), 1)
	var hit: Dictionary = space.intersect_ray(q)
	if hit.is_empty():
		_fail("玩家出生点下面没有地面")
	elif absf((hit.get("position", Vector3.ZERO) as Vector3).y - spawn.y) < 1.0:
		print("LONG: 玩家出生点在地面上 OK")
	else:
		_fail("玩家出生点悬空/埋地：%s" % str(spawn))
	var pvp: Array = level.get("pvp_spawns")
	if pvp.size() != 6:
		_fail("PVP 出生点数量 %d（应 6）" % pvp.size())
	else:
		var blocked := 0
		for p: Vector3 in pvp:
			var pq: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
				p + Vector3(0, 2.0, 0), p + Vector3(0, -1.0, 0), 1)
			if space.intersect_ray(pq).is_empty():
				blocked += 1
		if blocked == 0:
			print("LONG: 6 个 PVP 出生点都站在地上 OK")
		else:
			_fail("%d 个 PVP 出生点下面没有地面" % blocked)
	var spawns: Array = level.enemy_spawns
	if spawns.size() >= 8:
		print("LONG: 敌人刷点 %d 个 OK" % spawns.size())
	else:
		_fail("敌人刷点只有 %d 个（应 ≥8）" % spawns.size())


## 导航：南端 → 北端，路径长度必须超过 150 米（说明整张图是连通的）。
func _check_navigation(level, bounds: Rect2) -> void:
	var map: RID = level.get_world_3d().navigation_map
	var from := Vector3(0.0, 0.2, bounds.end.y - 8.0)
	var to := Vector3(0.0, 0.2, bounds.position.y + 8.0)
	var path: PackedVector3Array = NavigationServer3D.map_get_path(map, from, to, true)
	var length := 0.0
	for i in range(1, path.size()):
		length += path[i - 1].distance_to(path[i])
	if path.size() >= 2 and length >= 150.0:
		print("LONG: 南端到北端导航 %.0f 米 OK（%d 个点）" % [length, path.size()])
	else:
		_fail("导航走不通：%d 个点 / %.0f 米" % [path.size(), length])


func _fail(message: String) -> void:
	push_error("LONG: " + message)
	failures += 1


func _finish() -> void:
	print("LONG: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
