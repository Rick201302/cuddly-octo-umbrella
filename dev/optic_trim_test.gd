extends Node

## 试算「隐藏 GLB 自带机瞄」：按连通块（岛）整块剔除导轨以上的瞄具，
## 不改 production 代码，先看每把枪会删掉哪些块、删多少三角形。
## 用法：godot --headless --path . res://dev/optic_trim_test.tscn

const GUNS := ["ak47", "ak12", "qbz191", "qbz192", "qbz95", "qjb95", "qbu191", "ump45", "vector"]


func _ready() -> void:
	for wid: String in GUNS:
		var base: WeaponDef = WeaponDefs.by_id(wid)
		if base == null:
			continue
		var info: Dictionary = WeaponGlb.build(base, {})
		var root: Node3D = info["root"]
		var mount: Vector3 = info["optic"]
		var rail := _rail_top(root, mount.z)
		var total := 0
		var removed := 0
		var lo_z := 9.0
		var hi_z := -9.0
		var lo_y := 9.0
		var hi_y := -9.0
		var kept_n := 0
		for c in root.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			if mi.mesh == null or not mi.name.begins_with("Base"):
				continue
			for s in mi.mesh.get_surface_count():
				var mdt := MeshDataTool.new()
				if mdt.create_from_surface(mi.mesh, s) != OK:
					continue
				var n := mdt.get_vertex_count()
				var seen := PackedByteArray()
				seen.resize(n)
				var xf: Transform3D = mi.transform
				for i in n:
					if seen[i] != 0:
						continue
					var comp: Array[int] = [i]
					seen[i] = 1
					var k := 0
					var lo := Vector3(INF, INF, INF)
					var hi := Vector3(-INF, -INF, -INF)
					while k < comp.size():
						var v := comp[k]
						k += 1
						var w: Vector3 = xf * mdt.get_vertex(v)
						lo = Vector3(minf(lo.x, w.x), minf(lo.y, w.y), minf(lo.z, w.z))
						hi = Vector3(maxf(hi.x, w.x), maxf(hi.y, w.y), maxf(hi.z, w.z))
						for e: int in mdt.get_vertex_edges(v):
							var a := mdt.get_edge_vertex(e, 0)
							var b := mdt.get_edge_vertex(e, 1)
							var o := b if a == v else a
							if seen[o] == 0:
								seen[o] = 1
								comp.append(o)
					var wide := hi.x - lo.x
					var tall := hi.y > rail + 0.004
					var base_ok := lo.y > rail - 0.016
					var narrow := wide <= 0.09 and absf((lo.x + hi.x) * 0.5) <= 0.05
					if tall and base_ok and narrow:
						removed += 1
						lo_z = minf(lo_z, lo.z)
						hi_z = maxf(hi_z, hi.z)
						lo_y = minf(lo_y, lo.y)
						hi_y = maxf(hi_y, hi.y)
					else:
						kept_n += 1
					total += 1
		print("TRIM: %-8s rail=%.4f mount=(%.3f,%.3f) 岛=%d 删除=%d 保留=%d 删除块 y[%.3f,%.3f] z[%.3f,%.3f]" % [
			wid, rail, mount.y, mount.z, total, removed, kept_n, lo_y, hi_y, lo_z, hi_z])
		root.free()
	get_tree().quit(0)


## 导轨顶面：瞄具锚点 z 附近、中线上的最高点
func _rail_top(root: Node3D, at_z: float) -> float:
	var top := -9.0
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null or not mi.name.begins_with("Base"):
			continue
		var xf: Transform3D = mi.transform
		for s in mi.mesh.get_surface_count():
			var verts: PackedVector3Array = (mi.mesh.surface_get_arrays(s) as Array)[Mesh.ARRAY_VERTEX]
			for v: Vector3 in verts:
				var w: Vector3 = xf * v
				if absf(w.z - at_z) > 0.050 or absf(w.x) > 0.030:
					continue
				top = maxf(top, w.y)
	return top