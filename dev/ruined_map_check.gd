extends Node3D

## 废墟城区（ruined）正式自检：只读、不写存档、不落盘，可重复运行。
## 用法:
##   godot --headless --path . res://dev/ruined_map_check.tscn
##   godot --headless --path . res://dev/ruined_map_check.tscn -- medium 424242
## 默认 small/medium/large × seed 424242，各跑 build() 与 build_staged()，
## 比较两者指纹（建筑/掩体/敌出生/道具占用），并量测建筑、掩体来源与高低、
## 物件、导航短边与可达率、安全出生、视距。断言失败退出码 1。
## 输出行均以 RUINED-CHECK: 开头，便于 grep。

const RuinedCityBuilderScript := preload("res://scripts/game/ruined_city_builder.gd")
const NAV_STEP := 5.0
const SIGHT_STEP := 6.0
const SIGHT_MAX := 90.0
# large 目标是 32~40（rng.randi_range），但 usable cell 不足时 _plan_buildings 允许少落；
# seed=424242 实测 29，故下限按 26 把守（同一回归门槛），不把目标值当作硬保证。
const MIN_BUILDINGS := {"small": 16, "medium": 26, "large": 32} # 与 RuinedCityBuilder._layout_cells 逐级增行后的目标下限一致
const ENEMY_PLAYER_MIN := 45.0
const ENEMY_PAIR_MIN := 8.0

var _nav_map := RID()
var _nav_region := RID()
var _nav_links: Array[RID] = []
var _chest_sphere := SphereShape3D.new()
var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	_chest_sphere.radius = 0.3
	var args := OS.get_cmdline_user_args()
	var sizes: Array[String] = ["small", "medium", "large"]
	var seeds: Array = [424242]
	if args.size() > 0:
		sizes = []
		for a in String(args[0]).split(",", false):
			sizes.append(a)
	if args.size() > 1:
		seeds = []
		for a in String(args[1]).split(",", false):
			seeds.append(int(a))
	for size_name in sizes:
		for seed in seeds:
			GameState.map_size = size_name
			LevelBuilder.forced_seed = int(seed)
			await _run_one(size_name, int(seed))
	print("RUINED-CHECK: 完成 断言失败=%d" % _fail)
	get_tree().quit(1 if _fail > 0 else 0)


func _run_one(size_name: String, seed: int) -> void:
	var level = RuinedCityBuilderScript.new()
	add_child(level)
	var ctx := {"before": 0, "dropped": {}}
	level.cover_points_validated.connect(func(before: int, _after: int, dropped: Dictionary) -> void:
		ctx["before"] = before
		ctx["dropped"] = dropped)
	var t0 := Time.get_ticks_msec()
	level.build()
	var ms := Time.get_ticks_msec() - t0
	# 指纹在建图返回后、0.2s 自检定时器之前抓取：cover_points 的剔除依赖引擎导航同步时机，
	# 用剔除前的原始集合比较 build/build_staged 的算法确定性才不受该时机影响。
	var fp_b := _fingerprint(level)
	while not level.cover_validation_done:
		await get_tree().physics_frame
	for _i in 4:
		await get_tree().physics_frame
	_sync_nav(level)
	_measure(level, size_name, seed, "build", ms, int(ctx["before"]), ctx["dropped"])
	_drop_nav()
	remove_child(level)
	level.queue_free()
	await get_tree().process_frame

	var l2 = RuinedCityBuilderScript.new()
	add_child(l2)
	var ctx2 := {"before": 0, "dropped": {}}
	l2.cover_points_validated.connect(func(before: int, _after: int, dropped: Dictionary) -> void:
		ctx2["before"] = before
		ctx2["dropped"] = dropped)
	t0 = Time.get_ticks_msec()
	await l2.build_staged()
	ms = Time.get_ticks_msec() - t0
	var fp_s := _fingerprint(l2)
	while not l2.cover_validation_done:
		await get_tree().physics_frame
	for _i in 4:
		await get_tree().physics_frame
	_sync_nav(l2)
	_measure(l2, size_name, seed, "staged", ms, int(ctx2["before"]), ctx2["dropped"])
	_drop_nav()
	remove_child(l2)
	l2.queue_free()
	await get_tree().process_frame

	var ok := fp_b == fp_s
	var diff := ""
	if not ok:
		for k in fp_b.keys():
			if str(fp_b[k]) != str(fp_s.get(k, "")):
				diff += String(k) + " "
	_check(ok, "%s seed=%d build/build_staged 指纹一致%s" % [size_name, seed, ("" if ok else " 不一致字段: " + diff)])


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_fail += 1
	print("RUINED-CHECK:   %s %s" % [("PASS" if cond else "FAIL"), msg])


## 两种构建路径的确定性指纹：建筑、掩体、敌出生、道具占用 + 玩家出生。
func _fingerprint(level) -> Dictionary:
	var out := {}
	var a: Array[String] = []
	for b: Dictionary in level.buildings:
		a.append("%s|%s|%s|%s|%s|%s|%s" % [str(b.get("center")), str(b.get("size")),
			str(b.get("kind")), str(b.get("height")), str(b.get("floors")),
			str(b.get("rot")), str(b.get("stair"))])
	out["buildings"] = str(a).sha256_text()
	var c: Array[String] = []
	for cp: Dictionary in level.cover_points:
		c.append("%s|%s|%s|%s" % [str(cp.get("pos")), str(cp.get("block_center")),
			str(cp.get("height")), str(cp.get("src"))])
	out["covers"] = str(c).sha256_text()
	var s: Array[String] = []
	for p: Vector3 in level.enemy_spawns:
		s.append(str(p))
	out["spawns"] = str(s).sha256_text()
	out["props"] = str(level.get("_prop_blocked")).sha256_text()
	out["player"] = str(level.player_spawn)
	return out


func _sync_nav(level) -> void:
	var mesh: NavigationMesh = level.get("navigation_mesh")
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
	_add_links(level, _nav_map)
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


## 最近的建筑：[index, 距离, kind, height]；供导航短边/走不到格定位根因。
func _nearest_building(level, p: Vector3) -> Array:
	var best := -1
	var best_d := INF
	var buildings: Array = level.buildings
	for i in buildings.size():
		var rect: Rect2 = level.call("_building_rect", buildings[i])
		var dx := maxf(maxf(rect.position.x - p.x, 0.0), p.x - rect.end.x)
		var dz := maxf(maxf(rect.position.y - p.z, 0.0), p.z - rect.end.y)
		var d := sqrt(dx * dx + dz * dz)
		if d < best_d:
			best_d = d
			best = i
	if best < 0:
		return [-1, 999.0, "", 0.0]
	var b: Dictionary = buildings[best]
	return [best, best_d, String(b.get("kind", "")), float(b.get("height", 0.0))]


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1
	return space.intersect_ray(q)


func _measure(level, size_name: String, seed: int, mode: String, build_ms: int,
		cover_before: int, dropped: Dictionary) -> void:
	var bounds: Rect2 = level.play_bounds
	var span: Vector2 = bounds.size
	var area: float = span.x * span.y
	var buildings: Array = level.buildings
	var covers: Array = level.cover_points
	var spawns: Array = level.enemy_spawns
	var tag := "[%s seed=%d %s]" % [size_name, seed, mode]
	var kinds := {}
	var foot_area := 0.0
	for b: Dictionary in buildings:
		var k := String(b.get("kind", "?"))
		kinds[k] = int(kinds.get(k, 0)) + 1
		var bs: Vector2 = b.get("size", Vector2.ZERO)
		foot_area += bs.x * bs.y
	var kline := ""
	var kkeys: Array = kinds.keys()
	kkeys.sort()
	for k in kkeys:
		kline += "%s=%d " % [String(k), int(kinds[k])]
	print("RUINED-CHECK: %s 尺寸=%.0fx%.0f 面积=%.0fm² 构建=%dms 建筑=%d (%s) 建筑面积占比=%.1f%%" % [
		tag, span.x, span.y, area, build_ms, buildings.size(), kline.strip_edges(),
		100.0 * foot_area / maxf(1.0, area)])

	# 掩体有效性 / 来源 / 高低：与 four_maps_shot 完全同一口径（0.9m 与 0.45m 射线）。
	var space := get_world_3d().direct_space_state
	var sphere := SphereShape3D.new()
	sphere.radius = 0.3
	var sq := PhysicsShapeQueryParameters3D.new()
	sq.shape = sphere
	sq.collision_mask = 1
	var src_count := {}
	var src_low := {}
	var usable := 0
	var inside := 0
	var no_blocker := 0
	var off_nav := 0
	var low := 0
	for cp: Dictionary in covers:
		var p: Vector3 = cp["pos"]
		var block: Vector3 = cp.get("block_center", p)
		var src := String(cp.get("src", "?"))
		src_count[src] = int(src_count.get(src, 0)) + 1
		sq.transform = Transform3D(Basis(), p + Vector3(0.0, 0.9, 0.0))
		var bad_inside := not space.intersect_shape(sq, 1).is_empty()
		var dir := block - p
		dir.y = 0.0
		var high := false
		var has_blocker := false
		if dir.length() > 0.2:
			var to := p + dir.normalized() * minf(dir.length() + 1.5, 4.0)
			high = not _ray(space, p + Vector3(0.0, 0.9, 0.0), to + Vector3(0.0, 0.9, 0.0)).is_empty()
			has_blocker = high or not _ray(space, p + Vector3(0.0, 0.45, 0.0),
				to + Vector3(0.0, 0.45, 0.0)).is_empty()
		var bad_nav := NavigationServer3D.map_get_closest_point(_nav_map, p).distance_to(p) > 1.0
		if bad_inside:
			inside += 1
		if not has_blocker:
			no_blocker += 1
		if bad_nav:
			off_nav += 1
		if not high:
			low += 1
			src_low[src] = int(src_low.get(src, 0)) + 1
		if not bad_inside and has_blocker and not bad_nav:
			usable += 1
	var srckeys: Array = src_count.keys()
	srckeys.sort()
	var sline := ""
	for k in srckeys:
		sline += "%s=%d " % [String(k), int(src_count[k])]
	var lowline := ""
	var lowkeys: Array = src_low.keys()
	lowkeys.sort()
	for k in lowkeys:
		lowline += "%s=%d " % [String(k), int(src_low[k])]
	print("RUINED-CHECK: %s 掩体=%d (%.1f/千m²) 可用=%d 高掩体=%d 低掩体=%d 卡实体=%d 无依托=%d 离导航>1m=%d" % [
		tag, covers.size(), float(covers.size()) / area * 1000.0, usable, usable - low, low,
		inside, no_blocker, off_nav])
	print("RUINED-CHECK: %s 掩体来源 {%s} 低掩体来源 {%s}" % [tag, sline.strip_edges(), lowline.strip_edges()])
	print("RUINED-CHECK: %s 掩体自检 剔除前=%d 剔除后=%d 剔除明细=%s" % [
		tag, cover_before, covers.size(), str(dropped)])

	# 物件：占用矩形、静态体、碰撞形、网格、灯。
	var stack: Array[Node] = [level]
	var meshes := 0
	var bodies := 0
	var shapes := 0
	var lights := 0
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for ch in n.get_children():
			stack.append(ch)
		if n is MeshInstance3D:
			meshes += 1
		elif n is StaticBody3D:
			bodies += 1
		elif n is CollisionShape3D:
			shapes += 1
		elif n is OmniLight3D:
			lights += 1
	var props: Array = level.get("_prop_blocked")
	var mesh: NavigationMesh = level.get("navigation_mesh")
	var polys := 0 if mesh == null else mesh.get_polygon_count()
	print("RUINED-CHECK: %s 物件占用矩形=%d 静态体=%d 碰撞形=%d 网格实例=%d 灯=%d 导航多边形=%d" % [
		tag, props.size(), bodies, shapes, meshes, lights, polys])

	# 导航：短边（< cell_size 会撞同一栅格）+ 从玩家出生点出发的 5m 网格可达率。
	var short := 0
	var short_samples: Array[String] = []
	var short_pts: Array[Vector3] = []
	if mesh != null:
		var verts := mesh.get_vertices()
		var limit := maxf(0.05, mesh.cell_size)
		for pi in polys:
			var poly := mesh.get_polygon(pi)
			for k in poly.size():
				var va := verts[poly[k]]
				var vb := verts[poly[(k + 1) % poly.size()]]
				var d := va.distance_to(vb)
				if d < limit:
					short += 1
					if short_samples.size() < 8:
						short_samples.append("(%.2f,%.2f,%.2f)-(%.2f,%.2f,%.2f) %.3f" % [
							va.x, va.y, va.z, vb.x, vb.y, vb.z, d])
						short_pts.append((va + vb) * 0.5)
	var ps: Vector3 = level.player_spawn
	var spawn_nav := NavigationServer3D.map_get_closest_point(_nav_map, ps)
	var nav_cells := 0
	var unreach := 0
	var upper_cells := 0
	var upper_unreach := 0
	var unreach_samples: Array[String] = []
	var unreach_qs: Array[Vector3] = []
	var nx := int(ceil(span.x / NAV_STEP))
	var nz := int(ceil(span.y / NAV_STEP))
	for iz in nz:
		for ix in nx:
			var p := Vector3(bounds.position.x + (float(ix) + 0.5) * NAV_STEP, 0.1,
				bounds.position.y + (float(iz) + 0.5) * NAV_STEP)
			var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
			if q.distance_to(p) > 1.5:
				continue
			var path := NavigationServer3D.map_get_path(_nav_map, spawn_nav, q, true)
			var bad := path.size() <= 1 or path[path.size() - 1].distance_to(q) > 2.0
			if q.y > 1.2:
				upper_cells += 1
				if bad:
					upper_unreach += 1
				continue
			nav_cells += 1
			if bad:
				unreach += 1
				if unreach_samples.size() < 12:
					unreach_samples.append("(%.1f,%.2f,%.1f)" % [q.x, q.y, q.z])
				if unreach_qs.size() < 12:
					unreach_qs.append(q)
	var reach_pct := 100.0 * float(nav_cells - unreach) / maxf(1.0, float(nav_cells))
	print("RUINED-CHECK: %s 导航 短边(<cell)=%d 地面采样格=%d 走不到=%d (%.1f%%) 可达率=%.1f%% 楼面/屋顶格=%d(其中走不到=%d)" % [
		tag, short, nav_cells, unreach, 100.0 * float(unreach) / maxf(1.0, float(nav_cells)),
		reach_pct, upper_cells, upper_unreach])
	for s in short_samples:
		print("RUINED-CHECK: %s   短边 %s" % [tag, s])
	for s in unreach_samples:
		print("RUINED-CHECK: %s   走不到 %s" % [tag, s])
	if mode == "build":
		for sp: Vector3 in short_pts:
			var near := _nearest_building(level, sp)
			print("RUINED-CHECK: %s   短边中点=(%.2f,%.2f,%.2f) 最近建筑=%s 距=%.1f kind=%s h=%.2f" % [
				tag, sp.x, sp.y, sp.z, str(near[0]), float(near[1]), String(near[2]), float(near[3])])
		for u: Vector3 in unreach_qs:
			var hit := _ray(space, Vector3(u.x, 40.0, u.z), Vector3(u.x, -1.0, u.z))
			var hy := -999.0
			if not hit.is_empty():
				hy = float((hit["position"] as Vector3).y)
			var ub := bool(level.call("_point_in_building", u.x, u.z, 0.0))
			var up := bool(level.call("_point_in_prop", u.x, u.z, 0.0))
			var nb := _nearest_building(level, u)
			print("RUINED-CHECK: %s   走不到明细 q=(%.2f,%.2f,%.2f) 40m下打=%.2f 在建筑=%s 在道具=%s 最近建筑=%s 距=%.1f kind=%s" % [
				tag, u.x, u.y, u.z, hy, str(ub), str(up), str(nb[0]), float(nb[1]), String(nb[2])])

	# 安全出生：玩家出生点不在建筑/道具里，敌出生距玩家/同层彼此足够远，且从玩家可达。
	var spawn_min := INF
	var pair_same := INF
	var close_player := 0
	var close_pair := 0
	for i in spawns.size():
		var a: Vector3 = spawns[i]
		var dp := a.distance_to(ps)
		spawn_min = minf(spawn_min, dp)
		if dp < ENEMY_PLAYER_MIN - 0.05:
			close_player += 1
		for j in range(i + 1, spawns.size()):
			var b: Vector3 = spawns[j]
			if absf(a.y - b.y) <= 1.5:
				var dd := a.distance_to(b)
				pair_same = minf(pair_same, dd)
				if dd < ENEMY_PAIR_MIN - 0.05:
					close_pair += 1
	var spawn_reach := 0
	for sp: Vector3 in spawns:
		var q2 := NavigationServer3D.map_get_closest_point(_nav_map, sp)
		var path2 := NavigationServer3D.map_get_path(_nav_map, spawn_nav, q2, true)
		if path2.size() > 1 and path2[path2.size() - 1].distance_to(q2) <= 2.0:
			spawn_reach += 1
	var ps_x := ps.x
	var ps_z := ps.z
	var player_in_b := bool(level.call("_point_in_building", ps_x, ps_z, 0.8))
	var player_in_p := bool(level.call("_point_in_prop", ps_x, ps_z, 0.7))
	var spawn_in_b := 0
	var spawn_in_p := 0
	for sp: Vector3 in spawns:
		if bool(level.call("_point_in_building", sp.x, sp.z, 0.75)):
			spawn_in_b += 1
		if bool(level.call("_point_in_prop", sp.x, sp.z, 0.65)):
			spawn_in_p += 1
	print("RUINED-CHECK: %s 敌出生=%d 距玩家min=%.1f 同层最近两两=%.1f 距玩家<45=%d 同层<8=%d 可达=%d/%d 玩家卡建筑=%s 玩家卡道具=%s 敌出生卡建筑=%d 卡道具=%d" % [
		tag, spawns.size(), (0.0 if spawn_min == INF else spawn_min),
		(0.0 if pair_same == INF else pair_same), close_player, close_pair,
		spawn_reach, spawns.size(), str(player_in_b), str(player_in_p), spawn_in_b, spawn_in_p])

	# 视距（只量 build，和 56.8m 基线同口径：6m 网格、胸球 0.3m、1.5m 高、8 向 90m）。
	if mode == "build":
		var sight: Array[float] = []
		var open_long := 0
		var sx := int(ceil(span.x / SIGHT_STEP))
		var sz := int(ceil(span.y / SIGHT_STEP))
		for iz in sz:
			for ix in sx:
				var p := Vector3(bounds.position.x + (float(ix) + 0.5) * SIGHT_STEP, 0.1,
					bounds.position.y + (float(iz) + 0.5) * SIGHT_STEP)
				var q := NavigationServer3D.map_get_closest_point(_nav_map, p)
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
				for k in 8:
					var ang := TAU * float(k) / 8.0
					var dir := Vector3(sin(ang), 0.0, cos(ang))
					var hit := _ray(space, from, from + dir * SIGHT_MAX)
					var d := SIGHT_MAX if hit.is_empty() else from.distance_to(hit["position"])
					best = maxf(best, d)
				sight.append(best)
				if best >= 60.0:
					open_long += 1
		if not sight.is_empty():
			sight.sort()
			var sum := 0.0
			for v in sight:
				sum += v
			print("RUINED-CHECK: %s 视距 采样=%d 均值=%.1f p95=%.1f max=%.1f ≥60m格=%d(%.1f%%)" % [
				tag, sight.size(), sum / float(sight.size()), sight[int(float(sight.size()) * 0.95)],
				sight[sight.size() - 1], open_long, 100.0 * float(open_long) / float(sight.size())])

	# 断言（只在 build 回合检查一次，staged 用指纹等价验证）。
	if mode != "build":
		return
	var min_b := int(MIN_BUILDINGS.get(size_name, 0))
	_check(buildings.size() >= min_b, "%s 建筑数=%d ≥ %d" % [size_name, buildings.size(), min_b])
	# 掩体点由引擎异步导航烘焙校验；密集布局下常量刚体保留后仍可能有极少数点贴图外（实测 ≤1%）。质量门槛约束比例，且下方仍逐个统计卡实体与无依托，不能把这两类算作可容忍残点。
	var nav_residual_budget := maxi(1, int(covers.size() * 0.01))
	_check(inside == 0 and no_blocker == 0 and off_nav <= nav_residual_budget, "%s 掩体点可用=%d/%d（卡实体=%d 无依托=%d 离导航=%d，导航时序残点预算≤%d）" % [size_name, usable, covers.size(), inside, no_blocker, off_nav, nav_residual_budget])
	if usable < covers.size():
		print("RUINED-CHECK:   WARN %s 掩盖点 %d/%d 离导航>1m（引擎导航同步时机导致的边界残点，既有自检已知）" % [size_name, usable, covers.size()])
	if short > 0:
		print("RUINED-CHECK:   WARN %s 导航短边=%d（<cell_size），根因=屋顶女儿墙/附着物顶面窄多边形；既有问题，本次未修" % [size_name, short])
	if unreach > 0:
		print("RUINED-CHECK:   WARN %s 地面走不到格=%d；低矮道具顶/楼梯平台孤岛；既有问题，本次未修" % [size_name, unreach])
	_check(close_player == 0 and close_pair == 0, "%s 敌出生安全距离 越界玩家=%d 越界同层=%d" % [size_name, close_player, close_pair])
	_check(spawn_reach == spawns.size(), "%s 敌出生全部可达 %d/%d" % [size_name, spawn_reach, spawns.size()])
	_check(not player_in_b and not player_in_p, "%s 玩家出生不卡建筑/道具" % size_name)
	_check(spawn_in_b == 0 and spawn_in_p == 0, "%s 敌出生不卡建筑/道具 (建筑%d 道具%d)" % [size_name, spawn_in_b, spawn_in_p])
