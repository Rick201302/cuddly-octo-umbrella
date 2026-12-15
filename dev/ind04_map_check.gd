extends Node

## IND-04 附属建筑 / 掩体结构验收（可复跑）。
## 用法: godot --headless --path . res://dev/ind04_map_check.tscn
## 验证三档布局都生出「备件库 + 动力站」两个 annex：zones / 壳体模块 / 室内 fitout 一致、
## 壳体互不重叠；实建后输出建筑数、可用掩体、高掩体占比、导航短边数。

const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

const EXPECT := {
	"small": {"store": Rect2i(9, 17, 5, 3), "util": Rect2i(18, 21, 3, 3)},
	"medium": {"store": Rect2i(12, 20, 6, 4), "util": Rect2i(22, 26, 5, 4)},
	"large": {"store": Rect2i(15, 23, 8, 5), "util": Rect2i(26, 30, 5, 5)},
}
const OLD_ZONES := ["factory", "hall", "strip", "yard", "office", "road"]
const SHELL_KINDS := ["factory_shell", "office_shell", "gatehouse"]

var _fails := 0
var _tag := ""


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("IND04MAP: %s %s OK %s" % [_tag, label, detail])
	else:
		_fails += 1
		print("IND04MAP: %s %s 失败 %s" % [_tag, label, detail])


func _rect_of_zone(zz: Dictionary, origin: Array, cell: float) -> Rect2i:
	return Rect2i(
		int(round((float(zz.get("x", 0.0)) - float(origin[0])) / cell)),
		int(round((float(zz.get("z", 0.0)) - float(origin[2])) / cell)),
		int(round(float(zz.get("w", 0.0)) / cell)),
		int(round(float(zz.get("d", 0.0)) / cell)))


func _module_rect(m: Dictionary) -> Rect2i:
	return Rect2i(int(m.get("x", 0)), int(m.get("y", 0)),
		int(m.get("w", 1)), int(m.get("d", 1)))


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collision_mask = 1
	return space.intersect_ray(q)


func _ready() -> void:
	GameState.skip_save_load = true
	for size_name in ["small", "medium", "large"]:
		_tag = size_name
		await _check_size(size_name)
	print("IND04MAP: 完成，失败 %d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _check_size(size_name: String) -> void:
	var data: Dictionary = Ind04GenScript.new().build(size_name)
	var zones: Dictionary = data.get("zones", {})
	var origin: Array = data.get("origin", [0.0, 0.0, 0.0])
	var cell := float(data.get("cell", 2.5))
	var old_ok := true
	for z: String in OLD_ZONES:
		if not zones.has(z):
			old_ok = false
	_check("原有 zones 键齐全", old_ok)
	var expect: Dictionary = EXPECT[size_name]
	var store_rc: Rect2i = expect["store"]
	var util_rc: Rect2i = expect["util"]
	var zs := _rect_of_zone(zones.get("annex_store", {}), origin, cell)
	var zu := _rect_of_zone(zones.get("annex_utility", {}), origin, cell)
	_check("annex_store 区域", zs == store_rc, str(zs))
	_check("annex_utility 区域", zu == util_rc, str(zu))

	var modules: Array = data.get("modules", [])
	var shells: Array = []
	var shell_kinds: Array = []
	var has_store_shell := false
	var has_util_shell := false
	var has_store_fitout := false
	for m: Dictionary in modules:
		var kind := String(m.get("kind", ""))
		if kind in SHELL_KINDS:
			var rc := _module_rect(m)
			shells.append(rc)
			shell_kinds.append(kind)
			if kind == "factory_shell" and rc == store_rc:
				has_store_shell = true
			if kind == "office_shell" and rc == util_rc:
				has_util_shell = true
		if kind == "fitout" and String(m.get("room", "")) == "storage" and _module_rect(m) == store_rc:
			has_store_fitout = true
	_check("备件库壳体", has_store_shell)
	_check("动力站壳体", has_util_shell)
	_check("备件库 storage 陈设", has_store_fitout)
	var overlap_pairs: Array = []
	for i in shells.size():
		for j in range(i + 1, shells.size()):
			if (shells[i] as Rect2i).intersects(shells[j] as Rect2i):
				overlap_pairs.append("%d-%d" % [i, j])
	_check("壳体互不重叠", overlap_pairs.is_empty(), "壳=%d 重叠=%s" % [shells.size(), str(overlap_pairs)])

	var grid = GridMapBuilderScript.new()
	grid.name = "IND04MapCheck_" + size_name
	add_child(grid)
	grid.configure(data)
	var t0 := Time.get_ticks_msec()
	grid.build()
	var ms := Time.get_ticks_msec() - t0
	while grid.get("cover_validation_done") != true:
		await get_tree().physics_frame
	for _i in 3:
		await get_tree().physics_frame
	var space := grid.get_world_3d().direct_space_state
	var covers: Array = grid.cover_points
	var high := 0
	for cp: Dictionary in covers:
		var p: Vector3 = cp["pos"]
		var block: Vector3 = cp.get("block_center", p)
		var dir := block - p
		dir.y = 0.0
		if dir.length() > 0.2:
			var to := p + dir.normalized() * minf(dir.length() + 1.5, 4.0)
			if not _ray(space, p + Vector3(0.0, 0.9, 0.0),
					to + Vector3(0.0, 0.9, 0.0)).is_empty():
				high += 1
	var high_pct := 0.0
	if not covers.is_empty():
		high_pct = float(high) / float(covers.size()) * 100.0
	var mesh: NavigationMesh = grid.get("navigation_mesh")
	var short_edges := 0
	var total_edges := 0
	var short_samples: Array[String] = []
	if mesh != null:
		var verts := mesh.get_vertices()
		var limit := maxf(0.05, mesh.cell_size)
		for pi in mesh.get_polygon_count():
			var poly := mesh.get_polygon(pi)
			for k in poly.size():
				var a := poly[k]
				var b := poly[(k + 1) % poly.size()]
				total_edges += 1
				if verts[a].distance_to(verts[b]) < limit:
					short_edges += 1
					if short_samples.size() < 8:
						short_samples.append("(%.2f,%.2f,%.2f)-(%.2f,%.2f,%.2f) %.3fm" % [verts[a].x, verts[a].y, verts[a].z, verts[b].x, verts[b].y, verts[b].z, verts[a].distance_to(verts[b])])
	var area := grid.world_size().x * grid.world_size().y
	print("IND04MAP: %s 建筑=%d 掩体=%d(%.1f/1000m²) 高掩体=%d(%.1f%%) 低掩体=%d 导航边=%d 短边=%d 构建=%dms" % [
		size_name, grid.buildings.size(), covers.size(), float(covers.size()) / area * 1000.0,
		high, high_pct, covers.size() - high, total_edges, short_edges, ms])
	_check("高掩体占比 > 35%", high_pct > 35.0, "%.1f%%" % high_pct)
	for ss: String in short_samples:
		print("IND04MAP: %s 短边样本 %s" % [size_name, ss])
	# large 在基线（git HEAD）就有 2 条 unique / 4 条计入的 0.14–0.21m 短边（yard 平台东侧与西南角），
	# 不是本次改动引入的；这里守「不新增」底线，small/medium 必须为 0。
	_check("导航网格无新增超短边", short_edges <= (4 if size_name == "large" else 0), str(short_edges))
	if size_name == "medium":
		_check("medium 掩体 >= 基线 239", covers.size() >= 239, str(covers.size()))
		_check("medium 建筑 = 5", grid.buildings.size() == 5, str(grid.buildings.size()))
	grid.queue_free()
	await get_tree().process_frame