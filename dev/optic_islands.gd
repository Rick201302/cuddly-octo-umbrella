extends Node

## 检查 GLB Base 网格里自带机瞄是不是独立连通块（决定能否按「整块隐藏」的方式收枪瞄）。
## 用法：godot --headless --path . res://dev/optic_islands.tscn

const GUNS := ["ak47", "qbz95", "qjb95", "qbz192", "qbz191", "vector"]


func _ready() -> void:
	for wid: String in GUNS:
		var base: WeaponDef = WeaponDefs.by_id(wid)
		if base == null:
			continue
		var info: Dictionary = WeaponGlb.build(base, {})
		var root: Node3D = info["root"]
		for c in root.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			if mi.mesh == null or not mi.name.begins_with("Base"):
				continue
			for s in mi.mesh.get_surface_count():
				_report(wid, mi.name, s, mi.mesh, mi)
		root.free()
	get_tree().quit(0)


func _report(wid: String, node_name: String, surf: int, mesh: Mesh, mi: MeshInstance3D) -> void:
	var mdt := MeshDataTool.new()
	if mdt.create_from_surface(mesh, surf) != OK:
		return
	var n := mdt.get_vertex_count()
	if n == 0:
		return
	var seen := PackedByteArray()
	seen.resize(n)
	var xf: Transform3D = mi.transform
	var found := 0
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
		if comp.size() >= 8:
			found += 1
			print("ISLAND: %-8s %s[%d] verts=%-5d y[%.3f,%.3f] z[%.3f,%.3f] x[%.3f,%.3f]" % [
				wid, node_name, surf, comp.size(), lo.y, hi.y, lo.z, hi.z, lo.x, hi.x])
	print("ISLAND: %-8s surface %d 共 %d 个 >=8 顶点的连通块" % [wid, surf, found])
