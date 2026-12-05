extends Node

## 临城街区建筑生成自检：按预设 JSON 自己摆一遍瓦片（不过建图器的合批，
## 每块瓦片的可见几何保持独立，包围盒才算得准），逐块断言三件事：
##   1. 不互相穿插 —— 道具/模型卡进房子或卡进彼此（卡模型）
##   2. 不超出占格 —— 住宅、屋顶附件没有错位到隔壁格
##   3. 不悬空也不沉地 —— 道具底面贴着实地面
##
## 用法: godot --headless --path . --quit-after 3000 res://dev/district_build_check.tscn -- 临城街区_medium

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const TileKitScript := preload("res://scripts/game/tile_kit.gd")

## 两块瓦片的可见几何互相穿插多少米算问题。
## 0.4 米这一档是相邻房子互压的挑檐/檐口：两栋贴着的楼檐口咬在一起，
## 看上去就是一条通长的檐线，是可以接受的。
const OVERLAP_TOL := 0.45
## 建筑几何超出占格范围多少米算错位（挑檐/女儿墙允许一点）
const OVERHANG_TOL := 0.3
## 道具底面与地面高差允许多少米
const GROUND_TOL := 0.07

var _failures := 0
var _ground_clash := 0
var _neighbour_clash := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var map_name := "临城街区_medium"
	for a in OS.get_cmdline_user_args():
		var s := String(a)
		if s != "" and not s.begins_with("-"):
			map_name = s
			break
	var data: Dictionary = MapStoreScript.load_named(map_name)
	if data.is_empty():
		push_error("DISTRICT: 读不到地图 %s" % map_name)
		get_tree().quit(2)
		return
	# 先让建图器真建一遍：它会算出房屋朝向纠正结果（_building_cells 也就填好了）。
	var grid = GridMapBuilderScript.new()
	grid.name = "DistrictRef"
	add_child(grid)
	grid.configure(data)
	grid.build()
	for _i in 3:
		await get_tree().physics_frame
	var tiles := _place_all(data, grid)
	print("DISTRICT: %s 共摆 %d 块瓦片" % [map_name, tiles.size()])
	_check_overlap(tiles)
	_check_overhang(tiles)
	_check_ground(tiles)
	if _failures == 0:
		print("DISTRICT: 全部通过，失败 0")
	get_tree().quit(0 if _failures == 0 else 1)


## 按 JSON 摆瓦片（用建图器纠正后的朝向），返回每块的信息。
func _place_all(data: Dictionary, grid: Node) -> Array:
	var kit = TileKitScript.new()
	var root := Node3D.new()
	add_child(root)
	var cell := float(data.get("cell", TileDefsScript.CELL))
	var cols := int(data.get("cols", 16))
	var rows := int(data.get("rows", 16))
	var origin := Vector3(-cols * cell * 0.5, 0.0, -rows * cell * 0.5)
	var out: Array = []
	for ti in data.get("tiles", []).size():
		var entry: Dictionary = data.get("tiles", [])[ti]
		var id := String(entry.get("id", ""))
		if not TileDefsScript.has_tile(id):
			continue
		var gx := int(entry.get("x", 0))
		var gz := int(entry.get("y", 0))
		var rot := int(entry.get("rot", 0))
		# 朝向纠正：正面撞到别的房子时建图器会转方向，自检要用同一个结果。
		rot = int(grid.call("_fix_front_rotation", id, gx, gz, rot, ti))
		var fp := TileDefsScript.footprint(id)
		if rot % 2 == 1:
			fp = Vector2i(fp.y, fp.x)
		var pos := origin + Vector3((float(gx) + float(fp.x) * 0.5) * cell, 0.0,
			(float(gz) + float(fp.y) * 0.5) * cell)
		var meta = kit.build(root, id, pos, float(rot) * PI * 0.5)
		var node = meta.get("node", null)
		if node == null:
			continue
		var box := _tile_aabb(node)
		if box.size.length_squared() < 0.000001:
			continue
		out.append({
			"id": id,
			"cat": String(TileDefsScript.tile(id).get("cat", "")),
			"aabb": box,
			"rect": Rect2(Vector2(origin.x + gx * cell, origin.z + gz * cell),
				Vector2(float(fp.x) * cell, float(fp.y) * cell)),
			"cell": Vector2i(gx, gz),
		})
	return out


## 一块瓦片所有可见几何的世界包围盒。
func _tile_aabb(node: Node) -> AABB:
	var out := AABB()
	var has := false
	for n in _walk(node):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if mi.mesh == null or mi.mesh.get_surface_count() == 0:
			continue
		var box: AABB = mi.get_aabb()
		if box.size.length_squared() < 0.000001:
			continue
		var world: AABB = mi.global_transform * box
		if not has:
			out = world
			has = true
		else:
			out = out.merge(world)
	return out


func _walk(node: Node) -> Array:
	var out: Array = [node]
	for c in node.get_children():
		out.append_array(_walk(c))
	return out


## 互相穿插：两块非地面瓦片的可见几何重叠。
func _check_overlap(tiles: Array) -> void:
	var hits := 0
	for i in tiles.size():
		var a: Dictionary = tiles[i]
		if String(a["cat"]) == "ground":
			continue
		for j in range(i + 1, tiles.size()):
			var b: Dictionary = tiles[j]
			if String(b["cat"]) == "ground":
				continue
			var d: float = _overlap_depth(a["aabb"], b["aabb"])
			if d > OVERLAP_TOL:
				var ra: Rect2 = a["rect"]
				var rb: Rect2 = b["rect"]
				var same_ground := ra.intersects(rb)
				if same_ground:
					_ground_clash += 1
				else:
					_neighbour_clash += 1
				hits += 1
				if hits <= 14:
					print("DISTRICT: 穿插 %.2f 米%s — %s %s 与 %s %s" % [
						d, "（占格重叠）" if same_ground else "（相邻挑檐）",
						a["id"], str(a["cell"]), b["id"], str(b["cell"])])
	if hits > 12:
		print("DISTRICT: …… 另有 %d 处穿插" % (hits - 12))
	_failures += hits
	print("DISTRICT: 互相穿插 %d 处（占格重叠 %d 处 / 相邻挑檐 %d 处）" % [
		hits, _ground_clash, _neighbour_clash])


## 错位：可见几何超出占格矩形。
func _check_overhang(tiles: Array) -> void:
	var hits := 0
	for t: Dictionary in tiles:
		if String(t["cat"]) == "ground":
			continue
		var box: AABB = t["aabb"]
		var rect: Rect2 = t["rect"]
		# 雨棚店铺的雨棚本来就该挑到人行道上方（高 2.55 米，罩住人行道不碰车），
		# 不按越界算。
		if String(t["id"]) == "house_awning":
			continue
		var over := 0.0
		if box.position.x < rect.position.x - OVERHANG_TOL:
			over = maxf(over, rect.position.x - box.position.x)
		if box.end.x > rect.end.x + OVERHANG_TOL:
			over = maxf(over, box.end.x - rect.end.x)
		if box.position.z < rect.position.y - OVERHANG_TOL:
			over = maxf(over, rect.position.y - box.position.z)
		if box.end.z > rect.end.y + OVERHANG_TOL:
			over = maxf(over, box.end.z - rect.end.y)
		if over > 0.0:
			hits += 1
			if hits <= 12:
				print("DISTRICT: 越界 %.2f 米 — %s %s" % [over, t["id"], str(t["cell"])])
	if hits > 12:
		print("DISTRICT: …… 另有 %d 处越界" % (hits - 12))
	_failures += hits
	print("DISTRICT: 越界 %d 处" % hits)


## 悬空 / 沉地：道具底面与脚下地面高差。
func _check_ground(tiles: Array) -> void:
	var grounds: Array = []
	for t: Dictionary in tiles:
		if String(t["cat"]) == "ground":
			grounds.append(t)
	var hits := 0
	for t: Dictionary in tiles:
		var cat := String(t["cat"])
		if cat == "ground" or cat == "wall" or cat == "house" or cat == "roof":
			continue
		var box: AABB = t["aabb"]
		var surface := _surface_under(grounds, box)
		if surface == -INF:
			continue
		var gap := box.position.y - surface
		if absf(gap) > GROUND_TOL:
			hits += 1
			if hits <= 12:
				print("DISTRICT: %s %s 底面离地 %.2f 米（%s）" % [
					t["id"], str(t["cell"]), gap,
					"悬空" if gap > 0.0 else "沉进地面"])
	if hits > 12:
		print("DISTRICT: …… 另有 %d 处离地" % (hits - 12))
	_failures += hits
	print("DISTRICT: 离地 %d 处" % hits)


## 找包围盒正下方最高的地面顶面高度。
func _surface_under(grounds: Array, box: AABB) -> float:
	var best := -INF
	for g: Dictionary in grounds:
		var gb: AABB = g["aabb"]
		if gb.position.x > box.end.x or gb.end.x < box.position.x:
			continue
		if gb.position.z > box.end.z or gb.end.z < box.position.z:
			continue
		var top := gb.end.y
		if top > best and top <= box.position.y + 0.6:
			best = top
	return best


## 两个 AABB 的最小重叠深度（相离时为 0）。
func _overlap_depth(a: AABB, b: AABB) -> float:
	var dx := minf(a.end.x, b.end.x) - maxf(a.position.x, b.position.x)
	if dx <= 0.0:
		return 0.0
	var dy := minf(a.end.y, b.end.y) - maxf(a.position.y, b.position.y)
	if dy <= 0.0:
		return 0.0
	var dz := minf(a.end.z, b.end.z) - maxf(a.position.z, b.position.z)
	if dz <= 0.0:
		return 0.0
	return minf(dx, minf(dy, dz))
