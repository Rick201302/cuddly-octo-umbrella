extends Node
## 临城街区相邻瓦片穿插的细粒度探针：只比非地面瓦片，按瓦片对聚合，
## 列出到底是谁在咬谁（檐口板 / 女儿墙 / 雨落管弯头 / 雨棚）。

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const TileKitScript := preload("res://scripts/game/tile_kit.gd")


func _ready() -> void:
	GameState.skip_save_load = true
	var data: Dictionary = MapStoreScript.load_named("临城街区_medium")
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()
	for _i in 3:
		await get_tree().physics_frame
	var kit = TileKitScript.new()
	var root := Node3D.new()
	add_child(root)
	var cell := float(data.get("cell", TileDefsScript.CELL))
	var origin := Vector3(-int(data.get("cols", 16)) * cell * 0.5, 0.0, -int(data.get("rows", 16)) * cell * 0.5)
	var tiles: Array = []
	for ti in data.get("tiles", []).size():
		var entry: Dictionary = data.get("tiles", [])[ti]
		var id := String(entry.get("id", ""))
		if not TileDefsScript.has_tile(id):
			continue
		if String(TileDefsScript.tile(id).get("cat", "")) == "ground":
			continue
		var gx := int(entry.get("x", 0))
		var gz := int(entry.get("y", 0))
		var rot := int(grid.call("_fix_front_rotation", id, gx, gz, int(entry.get("rot", 0)), ti))
		var fp := TileDefsScript.footprint(id)
		if rot % 2 == 1:
			fp = Vector2i(fp.y, fp.x)
		var pos := origin + Vector3((float(gx) + float(fp.x) * 0.5) * cell, 0.0,
			(float(gz) + float(fp.y) * 0.5) * cell)
		var meta = kit.build(root, id, pos, float(rot) * PI * 0.5)
		var node = meta.get("node", null)
		if node == null:
			continue
		tiles.append({"id": id, "cell": Vector2i(gx, gz), "rot": rot, "node": node})
	print("PROBE: 非地面瓦片 %d 块" % tiles.size())
	for i in tiles.size():
		var a: Dictionary = tiles[i]
		for j in range(i + 1, tiles.size()):
			var b: Dictionary = tiles[j]
			var ma := _meshes(a["node"])
			var mb := _meshes(b["node"])
			var best := 0.0
			var detail: Array = []
			for x: Dictionary in ma:
				for y: Dictionary in mb:
					var d := _depth(x["box"], y["box"])
					if d > 0.03:
						detail.append([d, x["size"], y["size"], x["box"], y["box"]])
						if d > best:
							best = d
			if best <= 0.0:
				continue
			detail.sort_custom(func(p, q): return float(p[0]) > float(q[0]))
			print("PROBE: %s%s(rot%d) × %s%s(rot%d) 最大 %.2f 米" % [
				a["id"], str(a["cell"]), a["rot"], b["id"], str(b["cell"]), b["rot"], best])
			var n := mini(3, detail.size())
			for k in n:
				var e: Array = detail[k]
				print("    深 %.2f｜甲 %s @ %s｜乙 %s @ %s" % [
					e[0], _vec(e[1]), _str(e[3]), _vec(e[2]), _str(e[4])])
	get_tree().quit(0)


func _meshes(node: Node) -> Array:
	var out: Array = []
	for n in _walk(node):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if mi.mesh == null or mi.mesh.get_surface_count() == 0:
			continue
		var box: AABB = mi.get_aabb()
		if box.size.length_squared() < 0.000001:
			continue
		out.append({"box": mi.global_transform * box, "size": box.size})
	return out


func _walk(node: Node) -> Array:
	var out: Array = [node]
	for c in node.get_children():
		out.append_array(_walk(c))
	return out


func _str(b: AABB) -> String:
	return "(%.2f,%.2f,%.2f)-(%.2f,%.2f,%.2f)" % [
		b.position.x, b.position.y, b.position.z, b.end.x, b.end.y, b.end.z]


func _vec(v: Vector3) -> String:
	return "(%.2f,%.2f,%.2f)" % [v.x, v.y, v.z]


func _depth(a: AABB, b: AABB) -> float:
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
