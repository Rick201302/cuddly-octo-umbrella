extends Node3D

## 四张内置地图统一取证与布局诊断（画面 + 玩法）。
## 用法:
##   godot --path . res://dev/four_maps_shot.tscn -- <ruined|ind04|district|longstreet> [small|medium|large] [day|night|both|diag]
## 产出 res://dev/four/<key>_<size>_<机位>_<day|night>.png（dev/**/*.png 已被 .gitignore 排除）
## stdout 打 FOUR: 开头的诊断行 + 两张 ASCII 图（布局 / 视距暴露）。
## 只读工具：不改任何地图数据，不写存档（GameState.skip_save_load）。

const RuinedCityBuilderScript := preload("res://scripts/game/ruined_city_builder.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")

const OUT_DIR := "res://dev/four"
const EYE := 1.65
const SEED := 424242
## ASCII 图与采样的格距（米）。
const ASCII_STEP := 4.0
const NAV_STEP := 5.0
const SIGHT_STEP := 6.0
const SIGHT_MAX := 90.0

var _key := "district"
var _size := "medium"
var _mode := "day"
## 调试用：drop=id1,id2 从布局里去掉这些瓦片（定位导航 edge error 的来源）。
var _drop: Array[String] = []
var _cam: Camera3D
var _sun: DirectionalLight3D
var _env: Environment
var _sky_mat: ProceduralSkyMaterial
var _level
var _bounds := Rect2()
var _nav_map := RID()
var _nav_region := RID()
var _nav_links: Array[RID] = []
var _omnis: Array[OmniLight3D] = []
## 地面采样里玩家走不到的导航点（非瓦片地图用）。
var _unreach: Array[Vector3] = []
## 建图后自检（level_builder._validate_after_build）剔除的掩体点统计。
var _cover_before := 0
var _cover_dropped := {}
## 视距采样的胸口探测球（半径 0.3 米，和掩体点自检同一口径）。
var _chest_sphere := SphereShape3D.new()


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	var args := OS.get_cmdline_user_args()
	if args.size() > 0:
		_key = String(args[0])
	if args.size() > 1:
		_size = String(args[1])
	if args.size() > 2:
		_mode = String(args[2])
	if args.size() > 3 and String(args[3]).begins_with("drop="):
		for id in String(args[3]).substr(5).split(",", false):
			_drop.append(id)
	# breakers=off：关掉废墟街区的视线遮挡，用来对比改造前后（其余地图忽略）。
	for a in args:
		if String(a) == "breakers=off":
			RuinedCityBuilderScript.sight_breakers_enabled = false
	if not _key in ["ruined", "ind04", "district", "longstreet"]:
		push_error("FOUR: 未知地图 %s" % _key)
		get_tree().quit(1)
		return
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	GameState.map_size = _size
	LevelBuilder.forced_seed = SEED
	_setup_environment()
	_chest_sphere.radius = 0.3
	var started := Time.get_ticks_msec()
	_level = _make_level()
	if _level == null:
		push_error("FOUR: 建图失败 %s" % _key)
		get_tree().quit(1)
		return
	add_child(_level)
	_level.cover_points_validated.connect(func(before: int, _after: int, dropped: Dictionary) -> void:
		_cover_before = before
		_cover_dropped = dropped)
	_level.build()
	var build_ms := Time.get_ticks_msec() - started
	# 等建图后自检跑完（0.2 秒后的物理/导航查询），再统计，否则读到的是剔除前的点。
	while not _level.cover_validation_done:
		await get_tree().physics_frame
	for _i in 4:
		await get_tree().physics_frame
	_sync_nav()
	_bounds = _level.play_bounds
	_collect_lights()
	_print_diag(build_ms)
	if _mode != "diag":
		if _mode in ["day", "both"]:
			_apply_day()
			await _shots("day")
		if _mode in ["night", "both"]:
			_apply_night()
			await _shots("night")
	_drop_nav()
	get_tree().quit(0)


func _make_level() -> Node3D:
	match _key:
		"ruined":
			return RuinedCityBuilderScript.new()
		"ind04":
			var g := GridMapBuilderScript.new()
			g.configure(Ind04GenScript.new().build(_size))
			return g
		"district":
			var g2 := GridMapBuilderScript.new()
			g2.configure(MapStoreScript.load_named("临城街区_%s" % _size))
			return g2
		"longstreet":
			# 三档只改长度：32×48 / 32×64 / 32×96 格，各对应一份预设。
			var g3 := GridMapBuilderScript.new()
			var ls := MapStoreScript.load_named("远郊长街_%s" % _size)
			if ls.is_empty():
				ls = MapStoreScript.load_named("远郊长街")
			g3.configure(_filtered(ls))
			return g3
	return null


func _filtered(data: Dictionary) -> Dictionary:
	if _drop.is_empty():
		return data
	var kept: Array = []
	for e: Dictionary in data.get("tiles", []):
		if not _drop.has(String(e.get("id", ""))):
			kept.append(e)
	data["tiles"] = kept
	return data


# ---------------------------------------------------------------- 诊断

func _print_diag(build_ms: int) -> void:
	var size := _bounds.size
	var area := size.x * size.y
	var buildings: Array = _level.buildings
	var covers: Array = _level.cover_points
	var spawns: Array = _level.enemy_spawns
	var meshes := 0
	var bodies := 0
	var stack: Array[Node] = [_level]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is MeshInstance3D:
			meshes += 1
		elif n is StaticBody3D:
			bodies += 1
	var polys := 0
	var nav_mesh: NavigationMesh = _level.get("navigation_mesh")
	if nav_mesh != null:
		polys = nav_mesh.get_polygon_count()
	print("FOUR: %s/%s 尺寸=%.0fx%.0f 面积=%.0fm² 构建=%dms" % [
		_key, _size, size.x, size.y, area, build_ms])
	print("FOUR: 建筑=%d 掩体点=%d(%.1f/1000m²) 敌出生=%d 导航面=%d Mesh=%d StaticBody=%d Omni灯=%d" % [
		buildings.size(), covers.size(), float(covers.size()) / area * 1000.0,
		spawns.size(), polys, meshes, bodies, _omnis.size()])

	# 掩体点有效性：卡在实体里 / 没有依托物 / 离导航面太远。
	var space := get_world_3d().direct_space_state
	var sphere := SphereShape3D.new()
	sphere.radius = 0.3
	var sq := PhysicsShapeQueryParameters3D.new()
	sq.shape = sphere
	sq.collision_mask = 1
	var inside := 0
	var no_blocker := 0
	var off_nav := 0
	var usable := 0
	var low_blocker := 0
	var bad_src := {}
	var low_src := {}
	var samples: Array[String] = []
	var src_count := {}
	for cp: Dictionary in covers:
		var p: Vector3 = cp["pos"]
		var block: Vector3 = cp.get("block_center", p)
		var src := String(cp.get("src", "?"))
		src_count[src] = int(src_count.get(src, 0)) + 1
		sq.transform = Transform3D(Basis(), p + Vector3(0.0, 0.9, 0.0))
		var bad_inside := not space.intersect_shape(sq, 1).is_empty()
		var dir := block - p
		dir.y = 0.0
		var has_blocker := false
		var blocker_low := false
		var blocker_high := false
		if dir.length() > 0.2:
			var to := p + dir.normalized() * minf(dir.length() + 1.5, 4.0)
			blocker_high = not _ray(space, p + Vector3(0.0, 0.9, 0.0),
				to + Vector3(0.0, 0.9, 0.0)).is_empty()
			blocker_low = not _ray(space, p + Vector3(0.0, 0.45, 0.0),
				to + Vector3(0.0, 0.45, 0.0)).is_empty()
			has_blocker = blocker_high or blocker_low
		var nav_p := NavigationServer3D.map_get_closest_point(_nav_map, p)
		var bad_nav := nav_p.distance_to(p) > 1.0
		if bad_inside:
			inside += 1
		if not has_blocker:
			no_blocker += 1
		elif not blocker_high:
			low_blocker += 1
		if bad_nav:
			off_nav += 1
		if not bad_inside and has_blocker and not bad_nav:
			usable += 1
		if not blocker_high:
			low_src[src] = int(low_src.get(src, 0)) + 1
		if bad_inside or not has_blocker or bad_nav:
			bad_src[src] = int(bad_src.get(src, 0)) + 1
			if samples.size() < 10:
				var why := "卡实体" if bad_inside else ("无依托" if not has_blocker else "离导航")
				samples.append("%s %s pos=(%.1f,%.1f,%.1f) block=(%.1f,%.1f,%.1f)" % [
					why, src, p.x, p.y, p.z, block.x, block.y, block.z])
	# 可用 = 不卡实体、面前有依托（0.9 米或 0.45 米任一高度被挡）、在导航面上。
	# 0.9 米被挡 = 站姿也挡得住；只有 0.45 米被挡 = 低掩体（蹲下才安全）。
	print("FOUR: 掩体点 可用=%d 卡实体=%d 完全无依托=%d 离导航>1m=%d" % [
		usable, inside, no_blocker, off_nav])
	print("FOUR: 掩体点 高掩体(0.9m被挡)=%d 低掩体(仅0.45m被挡)=%d 低掩体来源=%s" % [
		usable - low_blocker, low_blocker, str(low_src)])
	print("FOUR: 掩体点来源 %s" % str(src_count))
	print("FOUR: 掩体点问题来源 %s" % str(bad_src))
	for s in samples:
		print("FOUR:   样本 " + s)
	print("FOUR: 掩体点自检 剔除前=%d 剔除后=%d 卡实体=%d 无依托=%d 离导航=%d" % [
		_cover_before, covers.size(), int(_cover_dropped.get("inside", 0)),
		int(_cover_dropped.get("no_blocker", 0)), int(_cover_dropped.get("off_nav", 0))])

	# 敌出生点分布。
	var ps: Vector3 = _level.player_spawn
	if not spawns.is_empty():
		var dmin := INF
		var dmax := 0.0
		var dsum := 0.0
		var pair_min := INF
		# 同层最近两两：跨楼层的两个点（办公楼一层前台 + 二层走廊）三维距离只有 3 米多，
		# 但它们不在同一层，不算"贴脸"；两个数都打出来。
		var pair_same := INF
		for i in spawns.size():
			var d := (spawns[i] as Vector3).distance_to(ps)
			dmin = minf(dmin, d)
			dmax = maxf(dmax, d)
			dsum += d
			for j in range(i + 1, spawns.size()):
				var a := spawns[i] as Vector3
				var b := spawns[j] as Vector3
				pair_min = minf(pair_min, a.distance_to(b))
				if absf(a.y - b.y) <= 1.5:
					pair_same = minf(pair_same, a.distance_to(b))
		print("FOUR: 敌出生 距玩家 min=%.0f avg=%.0f max=%.0f 最近两两=%.1f 同层最近两两=%.1f" % [
			dmin, dsum / float(spawns.size()), dmax, pair_min, pair_same])

	# 导航连通：从玩家出生点出发，能走到多少采样格。
	var spawn_nav := NavigationServer3D.map_get_closest_point(_nav_map, ps)
	var nav_cells := 0
	var unreachable := 0
	var upper_cells := 0
	var upper_unreachable := 0
	var nx := int(ceil(size.x / NAV_STEP))
	var nz := int(ceil(size.y / NAV_STEP))
	for iz in nz:
		for ix in nx:
			var p := Vector3(_bounds.position.x + (float(ix) + 0.5) * NAV_STEP, 0.1,
				_bounds.position.y + (float(iz) + 0.5) * NAV_STEP)
			var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
			if q.distance_to(p) > 1.5:
				continue
			var path := NavigationServer3D.map_get_path(_nav_map, spawn_nav, q, true)
			var bad := path.size() <= 1 or path[path.size() - 1].distance_to(q) > 2.0
			# 楼面/屋顶上的导航面（y > 1.2）本来就不该和地面连通，单独计数。
			if q.y > 1.2:
				upper_cells += 1
				if bad:
					upper_unreachable += 1
				continue
			nav_cells += 1
			if bad:
				unreachable += 1
				_unreach.append(q)
	print("FOUR: 导航 地面采样格=%d 玩家走不到=%d(%.1f%%) 楼面/屋顶格=%d(其中走不到=%d)" % [
		nav_cells, unreachable, 100.0 * float(unreachable) / maxf(1.0, float(nav_cells)),
		upper_cells, upper_unreachable])

	# 视距暴露：空地上 1.5 米高向 8 个方向能看多远。
	var sight: Array[float] = []
	var open_long := 0
	# 出界射线在边界处截断后的口径：地图外只有树林和远景剪影，不构成威胁。
	var sight_in: Array[float] = []
	var open_long_in := 0
	var sight_by_cat := {}
	var sight_dirs := {}
	var sx := int(ceil(size.x / SIGHT_STEP))
	var sz := int(ceil(size.y / SIGHT_STEP))
	for iz in sz:
		for ix in sx:
			var p := Vector3(_bounds.position.x + (float(ix) + 0.5) * SIGHT_STEP, 0.1,
				_bounds.position.y + (float(iz) + 0.5) * SIGHT_STEP)
			var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
			# 只统计真能站人的格子：离导航面 0.75 米以内，且胸口没卡在实体里
			# （沙丘脊内部、集装箱内部那种"导航烘进了实体"的格子站不进去）。
			if q.distance_to(p) > 0.75:
				continue
			var probe := PhysicsShapeQueryParameters3D.new()
			probe.shape = _chest_sphere
			probe.transform = Transform3D(Basis(), q + Vector3(0.0, 0.9, 0.0))
			probe.collision_mask = 1
			if not space.intersect_shape(probe, 1).is_empty():
				continue
			var from := q + Vector3(0.0, 1.5, 0.0)
			var best := 0.0
			var best_in := 0.0
			var best_k := 0
			for k in 8:
				var ang := TAU * float(k) / 8.0
				var dir := Vector3(sin(ang), 0.0, cos(ang))
				var hit := _ray(space, from, from + dir * SIGHT_MAX)
				var d := SIGHT_MAX if hit.is_empty() else from.distance_to(hit["position"])
				if d > best:
					best = d
				var d_in := minf(d, _bounds_exit(from, dir))
				if d_in > best_in:
					best_in = d_in
					best_k = k
			sight.append(best)
			sight_in.append(best_in)
			if best >= 60.0:
				open_long += 1
			if best_in >= 60.0:
				open_long_in += 1
			# 长视线来源分类：楼内 / 街道 / 街巷空地。按界内口径统计。
			var cat := _sight_category(q)
			var st: Dictionary = sight_by_cat.get(cat, {"n": 0, "long": 0, "sum": 0.0})
			st["n"] = int(st["n"]) + 1
			st["sum"] = float(st["sum"]) + best_in
			if best_in >= 60.0:
				st["long"] = int(st["long"]) + 1
				var key := "%s#%d" % [cat, best_k]
				sight_dirs[key] = int(sight_dirs.get(key, 0)) + 1
			sight_by_cat[cat] = st
	if not sight.is_empty():
		sight.sort()
		var sum := 0.0
		for v in sight:
			sum += v
		print("FOUR: 视距 采样=%d 最长视线均值=%.1f p95=%.1f max=%.1f ≥60m格=%d(%.1f%%)" % [
			sight.size(), sum / float(sight.size()),
			sight[int(float(sight.size()) * 0.95)], sight[sight.size() - 1],
			open_long, 100.0 * float(open_long) / float(sight.size())])
	if not sight_in.is_empty():
		sight_in.sort()
		var sum_in := 0.0
		for v in sight_in:
			sum_in += v
		print("FOUR: 视距界内 采样=%d 均值=%.1f p95=%.1f ≥60m格=%d(%.1f%%)" % [
			sight_in.size(), sum_in / float(sight_in.size()),
			sight_in[int(float(sight_in.size()) * 0.95)], open_long_in,
			100.0 * float(open_long_in) / float(sight_in.size())])

	var cat_keys: Array = sight_by_cat.keys()
	cat_keys.sort()
	for k: String in cat_keys:
		var st: Dictionary = sight_by_cat[k]
		print("FOUR: 视距分类 %s 格=%d 均值=%.1f ≥60m=%d(%.1f%%)" % [
			k, int(st["n"]), float(st["sum"]) / float(st["n"]), int(st["long"]),
			100.0 * float(st["long"]) / float(st["n"])])
	var dir_keys: Array = sight_dirs.keys()
	dir_keys.sort()
	var dir_line := ""
	for k: String in dir_keys:
		dir_line += "%s×%d " % [k, int(sight_dirs[k])]
	print("FOUR: 视距长线方向 %s" % dir_line)

	_ascii_layout()
	_ascii_reach()
	_ascii_sight()
	if _level is GridMapBuilderScript:
		_dump_unreachable()
	else:
		_dump_unreachable_generic()
	_nav_edge_report()


func _ascii_layout() -> void:
	var space := get_world_3d().direct_space_state
	var cols := int(ceil(_bounds.size.x / ASCII_STEP))
	var rows := int(ceil(_bounds.size.y / ASCII_STEP))
	var cover_cells := {}
	for cp: Dictionary in _level.cover_points:
		var p: Vector3 = cp["pos"]
		cover_cells[Vector2i(int((p.x - _bounds.position.x) / ASCII_STEP),
			int((p.z - _bounds.position.y) / ASCII_STEP))] = true
	var spawn_cells := {}
	for s: Vector3 in _level.enemy_spawns:
		spawn_cells[Vector2i(int((s.x - _bounds.position.x) / ASCII_STEP),
			int((s.z - _bounds.position.y) / ASCII_STEP))] = true
	var ps: Vector3 = _level.player_spawn
	var player_cell := Vector2i(int((ps.x - _bounds.position.x) / ASCII_STEP),
		int((ps.z - _bounds.position.y) / ASCII_STEP))
	print("FOUR: 布局图 每格%.0fm  B=屋顶/楼体 o=实体掩体 c=掩体点 .=空地 P=玩家出生 E=敌出生（北在上）" % ASCII_STEP)
	for rz in rows:
		var line := ""
		for cx in cols:
			var wx := _bounds.position.x + (float(cx) + 0.5) * ASCII_STEP
			var wz := _bounds.position.y + (float(rz) + 0.5) * ASCII_STEP
			var ch := "."
			if _ray_down(space, wx, wz, 40.0) > 2.6:
				ch = "B"
			elif _ray_down(space, wx, wz, 2.4) > 0.45:
				ch = "o"
			elif cover_cells.has(Vector2i(cx, rz)):
				ch = "c"
			if spawn_cells.has(Vector2i(cx, rz)):
				ch = "E"
			if player_cell == Vector2i(cx, rz):
				ch = "P"
			line += ch
		print("FOUR: " + line)


## 导航网格里的超短边（< 0.2 米）：同步时的 edge error 基本都来自这种密集碎边。
func _nav_edge_report() -> void:
	var mesh: NavigationMesh = _level.get("navigation_mesh")
	if mesh == null:
		return
	var verts := mesh.get_vertices()
	# 短边阈值取导航栅格边长：短于 cell_size 的边在同步时可能撞进同一个栅格
	# （"More than 2 edges tried to occupy the same map rasterization space"）。
	var limit := maxf(0.05, mesh.cell_size)
	var short := 0
	var total := 0
	var worst := 0.0
	var spots := {}
	var samples: Array[String] = []
	for pi in mesh.get_polygon_count():
		var poly := mesh.get_polygon(pi)
		for k in poly.size():
			var a := verts[poly[k]]
			var b := verts[poly[(k + 1) % poly.size()]]
			var d := a.distance_to(b)
			total += 1
			worst = maxf(worst, d)
			if d < limit:
				short += 1
				var key := Vector2i(int(floor(a.x / 4.0)), int(floor(a.z / 4.0)))
				spots[key] = int(spots.get(key, 0)) + 1
				if samples.size() < 8:
					samples.append("(%.2f,%.2f,%.2f)-(%.2f,%.2f,%.2f) 长%.3f" % [
						a.x, a.y, a.z, b.x, b.y, b.z, d])
	var top: Array = spots.keys()
	top.sort_custom(func(x: Vector2i, y: Vector2i) -> bool: return int(spots[x]) > int(spots[y]))
	var head := ""
	for i in mini(12, top.size()):
		head += "(%d,%d)×%d " % [top[i].x, top[i].y, int(spots[top[i]])]
	print("FOUR: 导航边 总数=%d 短边(<%.2fm)=%d 最长边=%.2f 短边聚集格=%s" % [total, limit, short, worst, head])
	for s in samples:
		print("FOUR:   短边 " + s)


## 走不到的地面格落在哪些瓦片上（最多列 60 条）：定位"门洞太窄/被围死"的具体位置。
## 非瓦片地图（废墟街区）：把走不到的地面格打出来，并给出该处上下表面高度。
func _dump_unreachable_generic() -> void:
	if _unreach.is_empty():
		return
	var space := get_world_3d().direct_space_state
	print("FOUR: 走不到格明细 %d 个" % _unreach.size())
	for q in _unreach:
		var top := _ray_down(space, q.x, q.z, 40.0)
		var low := _ray_down(space, q.x, q.z, 1.0)
		print("FOUR:   导航点=(%.1f,%.2f,%.1f) 40m下打=%.2f 1m下打=%.2f" % [
			q.x, q.y, q.z, top, low])


func _dump_unreachable() -> void:
	if not (_level is GridMapBuilderScript):
		return
	var layout: Dictionary = _level.get("layout")
	var cell := float(layout.get("cell", 4.0))
	var origin: Variant = layout.get("origin", null)
	var cols := int(layout.get("cols", 16))
	var rows := int(layout.get("rows", 16))
	var ox := 0.0
	var oz := 0.0
	if origin is Array and (origin as Array).size() >= 3:
		ox = float(origin[0])
		oz = float(origin[2])
	else:
		ox = -float(cols) * cell * 0.5
		oz = -float(rows) * cell * 0.5
	var tiles := {}
	for e: Dictionary in layout.get("tiles", []):
		var id := String(e.get("id", ""))
		if id.begins_with("ground_"):
			continue
		var gx := int(e.get("x", 0))
		var gy := int(e.get("y", 0))
		var fp := TileDefsScript.footprint(id)
		if int(e.get("rot", 0)) % 2 == 1:
			fp = Vector2i(fp.y, fp.x)
		for i in fp.x:
			for j in fp.y:
				tiles[Vector2i(gx + i, gy + j)] = id
	var spawn_nav := NavigationServer3D.map_get_closest_point(_nav_map, _level.player_spawn)
	var stats := {}
	var lines: Array[String] = []
	var nx := int(ceil(_bounds.size.x / NAV_STEP))
	var nz := int(ceil(_bounds.size.y / NAV_STEP))
	for iz in nz:
		for ix in nx:
			var p := Vector3(_bounds.position.x + (float(ix) + 0.5) * NAV_STEP, 0.1,
				_bounds.position.y + (float(iz) + 0.5) * NAV_STEP)
			var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
			if q.distance_to(p) > 1.5 or q.y > 1.2:
				continue
			var path := NavigationServer3D.map_get_path(_nav_map, spawn_nav, q, true)
			if path.size() > 1 and path[path.size() - 1].distance_to(q) <= 2.0:
				continue
			var c := Vector2i(int(floor((q.x - ox) / cell)), int(floor((q.z - oz) / cell)))
			var id := String(tiles.get(c, "."))
			stats[id] = int(stats.get(id, 0)) + 1
			if lines.size() < 60:
				var nb := ""
				for off: Vector2i in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
					nb += "%s " % String(tiles.get(c + off, "."))
				lines.append("格(%d,%d) 瓦片=%s 导航点=(%.1f,%.2f,%.1f) 四邻[+X -X +Z -Z]=%s" % [
					c.x, c.y, id, q.x, q.y, q.z, nb])
	print("FOUR: 走不到格所在瓦片 %s" % str(stats))
	for l in lines:
		print("FOUR:   " + l)


## 导航可达性图：. = 玩家走得到；X = 有导航面但走不到；# = 没有导航面；P = 玩家出生格。
func _ascii_reach() -> void:
	var spawn_nav := NavigationServer3D.map_get_closest_point(_nav_map, _level.player_spawn)
	var nx := int(ceil(_bounds.size.x / NAV_STEP))
	var nz := int(ceil(_bounds.size.y / NAV_STEP))
	var ps: Vector3 = _level.player_spawn
	var pc := Vector2i(int((ps.x - _bounds.position.x) / NAV_STEP),
		int((ps.z - _bounds.position.y) / NAV_STEP))
	print("FOUR: 可达图 每格%.0fm  .=走得到 X=地面走不到 #=无导航面 u/U=楼面或屋顶(可达/不可达) P=玩家出生（北在上）" % NAV_STEP)
	for iz in nz:
		var line := ""
		for ix in nx:
			var p := Vector3(_bounds.position.x + (float(ix) + 0.5) * NAV_STEP, 0.1,
				_bounds.position.y + (float(iz) + 0.5) * NAV_STEP)
			var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
			var ch := "#"
			if q.distance_to(p) <= 1.5:
				var path := NavigationServer3D.map_get_path(_nav_map, spawn_nav, q, true)
				ch = "." if (path.size() > 1 and path[path.size() - 1].distance_to(q) <= 2.0) else "X"
				if q.y > 1.2:
					ch = "u" if ch == "." else "U"
			if pc == Vector2i(ix, iz):
				ch = "P"
			line += ch
		print("FOUR: " + line)


func _ascii_sight() -> void:
	var space := get_world_3d().direct_space_state
	var cols := int(ceil(_bounds.size.x / ASCII_STEP))
	var rows := int(ceil(_bounds.size.y / ASCII_STEP))
	print("FOUR: 视距图 每格%.0fm  数字=该格1.5m高界内最长无遮挡距离/10m  #=楼体/实体  （北在上）" % ASCII_STEP)
	for rz in rows:
		var line := ""
		for cx in cols:
			var wx := _bounds.position.x + (float(cx) + 0.5) * ASCII_STEP
			var wz := _bounds.position.y + (float(rz) + 0.5) * ASCII_STEP
			if _ray_down(space, wx, wz, 40.0) > 2.6 or _ray_down(space, wx, wz, 2.4) > 0.45:
				line += "#"
				continue
			var from := Vector3(wx, 1.5, wz)
			var best := 0.0
			for k in 8:
				var ang := TAU * float(k) / 8.0
				var dir := Vector3(sin(ang), 0.0, cos(ang))
				var hit := _ray(space, from, from + dir * SIGHT_MAX)
				var d := SIGHT_MAX if hit.is_empty() else from.distance_to(hit["position"])
				best = maxf(best, minf(d, _bounds_exit(from, dir)))
			line += str(clampi(int(best / 10.0), 0, 9))
		print("FOUR: " + line)


## 从 from 沿 dir 走到可行动区边界还有多远（出界的射线在边界处截断）。
func _bounds_exit(from: Vector3, dir: Vector3) -> float:
	var t := SIGHT_MAX
	if dir.x > 0.0001:
		t = minf(t, (_bounds.end.x - from.x) / dir.x)
	elif dir.x < -0.0001:
		t = minf(t, (_bounds.position.x - from.x) / dir.x)
	if dir.z > 0.0001:
		t = minf(t, (_bounds.end.y - from.z) / dir.z)
	elif dir.z < -0.0001:
		t = minf(t, (_bounds.position.y - from.z) / dir.z)
	return maxf(t, 0.0)


## 视距采样点的位置分类：楼内 / 主街 / 横街 / 街巷空地。
func _sight_category(p: Vector3) -> String:
	var pt := Vector2(p.x, p.z)
	for b: Dictionary in _level.buildings:
		var c: Vector3 = b["center"]
		var s: Vector2 = b["size"]
		if Rect2(c.x - s.x * 0.5, c.z - s.y * 0.5, s.x, s.y).has_point(pt):
			return "楼内"
	if _level.has_method("_road_rects"):
		var roads: Array = _level.call("_road_rects")
		if roads.size() > 0 and (roads[0] as Rect2).has_point(pt):
			return "主街"
		if roads.size() > 1 and (roads[1] as Rect2).has_point(pt):
			return "横街"
	return "街巷空地"


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1
	return space.intersect_ray(q)


## 从 from_y 往下打，返回命中高度；没命中返回 -INF。
func _ray_down(space: PhysicsDirectSpaceState3D, x: float, z: float, from_y: float) -> float:
	var hit := _ray(space, Vector3(x, from_y, z), Vector3(x, -1.0, z))
	if hit.is_empty():
		return -INF
	return float((hit["position"] as Vector3).y)


# ---------------------------------------------------------------- 导航（独立查询地图）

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


# ---------------------------------------------------------------- 截图

func _shots(tag: String) -> void:
	var center := Vector3(_bounds.get_center().x, 0.0, _bounds.get_center().y)
	var span := maxf(_bounds.size.x, _bounds.size.y)
	var fog_was := _env.fog_enabled
	# 俯视是诊断图：穿雾会整张发灰。
	_env.fog_enabled = false
	_cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	_cam.size = span * 1.04
	_cam.near = 0.5
	_cam.far = 400.0
	_cam.position = Vector3(center.x, 150.0, center.z)
	_cam.rotation_degrees = Vector3(-90, 0, 0)
	await _capture("top_" + tag)
	_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	_cam.near = 0.05
	_cam.far = 600.0
	_env.fog_enabled = fog_was
	_cam.position = center + Vector3(_bounds.size.x * 0.55, span * 0.62, _bounds.size.y * 0.72)
	_cam.look_at(center, Vector3.UP)
	await _capture("oblique_" + tag)

	var half := _bounds.size * 0.32
	var spots := [
		["spawn", _level.player_spawn, center],
		["c", center, _farthest_spawn(center)],
		["q1", center + Vector3(-half.x, 0.0, half.y), center],
		["q2", center + Vector3(half.x, 0.0, -half.y), center],
		["q3", center + Vector3(-half.x, 0.0, -half.y), center],
		["q4", center + Vector3(half.x, 0.0, half.y), center],
	]
	for s: Array in spots:
		var pos := _ground_point(s[1])
		var look := _ground_point(s[2])
		_cam.position = pos + Vector3(0.0, EYE, 0.0)
		_cam.look_at(Vector3(look.x, EYE - 0.15, look.z), Vector3.UP)
		await _capture("%s_%s" % [String(s[0]), tag])

	var buildings: Array = _level.buildings
	if not buildings.is_empty():
		var b: Dictionary = buildings[0]
		var bc: Vector3 = b.get("center", center)
		_cam.position = bc + Vector3(0.6, EYE, 0.6)
		_cam.look_at(bc + Vector3(-1.5, 1.2, -1.5), Vector3.UP)
		await _capture("interior_" + tag)


func _farthest_spawn(from: Vector3) -> Vector3:
	var best := from + Vector3(1.0, 0.0, 0.0)
	var best_d := -1.0
	for s: Vector3 in _level.enemy_spawns:
		var d := s.distance_to(from)
		if d > best_d:
			best_d = d
			best = s
	return best


## 把机位吸到最近的导航面上，避免相机卡进实体；
## 贴着墙的机位拍出来全是墙面，再往四周挪到离实体 1.2 米以上的位置。
func _ground_point(p: Vector3) -> Vector3:
	var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
	if q.distance_to(p) > 6.0:
		return Vector3(p.x, 0.0, p.z)
	var space := get_world_3d().direct_space_state
	var sq := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = 1.2
	sq.shape = sphere
	sq.collision_mask = 1
	for ring: float in [0.0, 2.0, 4.0]:
		for k in 8:
			var ang := TAU * float(k) / 8.0
			var c := q + Vector3(sin(ang), 0.0, cos(ang)) * ring
			var nav := NavigationServer3D.map_get_closest_point(_nav_map, c)
			if nav.distance_to(c) > 1.0:
				continue
			sq.transform = Transform3D(Basis(), nav + Vector3(0.0, 1.5, 0.0))
			if space.intersect_shape(sq, 1).is_empty():
				return nav
	return q


func _capture(shot: String) -> void:
	for _i in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "%s/%s_%s_%s.png" % [OUT_DIR, _key, _size, shot]
	var err := img.save_png(path)
	print("FOUR: 截图 %s err=%d %dx%d" % [path, err, img.get_width(), img.get_height()])


# ---------------------------------------------------------------- 环境

func _collect_lights() -> void:
	var stack: Array[Node] = [_level]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if n is OmniLight3D:
			_omnis.append(n as OmniLight3D)


func _apply_day() -> void:
	for l in _omnis:
		l.visible = false


func _apply_night() -> void:
	GameState.night_mode = true
	GameState.lights_enabled = true
	LightControl._rebuild_light_cache()
	LightControl._apply_lights()
	for l in _omnis:
		l.visible = true
	_sky_mat.sky_top_color = Color(0.006, 0.010, 0.024)
	_sky_mat.sky_horizon_color = Color(0.028, 0.036, 0.058)
	_sky_mat.ground_horizon_color = Color(0.012, 0.014, 0.022)
	_sky_mat.ground_bottom_color = Color(0.004, 0.004, 0.006)
	_sky_mat.sky_energy_multiplier = 0.5
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	_env.ambient_light_color = Color(0.26, 0.32, 0.46)
	_env.ambient_light_energy = 0.045
	_env.tonemap_exposure = 1.4
	_env.fog_enabled = true
	_env.fog_density = 0.003
	_env.fog_light_color = Color(0.03, 0.04, 0.07)
	_env.fog_sky_affect = 0.15
	_sun.light_energy = 0.05
	await get_tree().process_frame


## 白天环境：复刻 main.gd（程序化天空 + SKY 环境光 + AgX + 1.12 曝光），
## 和游戏里看到的曝光一致，否则正常材质会被看成黑块。
func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	_env = Environment.new()
	_sky_mat = ProceduralSkyMaterial.new()
	_sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
	_sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	_sky_mat.ground_horizon_color = Color(0.34, 0.34, 0.33)
	_sky_mat.ground_bottom_color = Color(0.09, 0.09, 0.09)
	_sky_mat.sky_curve = 0.11
	_sky_mat.ground_curve = 0.04
	_sky_mat.sky_energy_multiplier = 1.0
	var sky := Sky.new()
	sky.sky_material = _sky_mat
	_env.sky = sky
	_env.background_mode = Environment.BG_SKY
	_env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_env.ambient_light_energy = 1.15
	_env.tonemap_mode = Environment.TONE_MAPPER_AGX
	_env.tonemap_exposure = 1.12
	_env.fog_enabled = true
	_env.fog_density = 0.0018
	_env.fog_light_color = Color(0.58, 0.62, 0.66)
	_env.fog_light_energy = 1.0
	_env.fog_sky_affect = 0.3
	_env.volumetric_fog_enabled = false
	_env.ssao_enabled = true
	_env.ssao_radius = 1.2
	_env.ssao_intensity = 2.0
	_env.glow_enabled = true
	_env.glow_intensity = 0.45
	_env.glow_hdr_threshold = 1.15
	_env.adjustment_enabled = true
	_env.adjustment_contrast = 1.1
	we.environment = _env
	add_child(we)
	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-26, -52, 0)
	_sun.light_color = Color(1.0, 0.94, 0.86)
	_sun.light_energy = 1.9
	_sun.light_angular_distance = 0.6
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = 180.0
	_sun.shadow_blur = 1.1
	_sun.shadow_normal_bias = 1.0
	add_child(_sun)
	_cam = Camera3D.new()
	_cam.fov = 66.0
	_cam.far = 600.0
	add_child(_cam)
	_cam.make_current()
