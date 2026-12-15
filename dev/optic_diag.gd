extends Node

## 机瞄几何诊断：把 GLB Base 网格里高于机匣的顶点按 z 分箱，找出模型自带照门/准星的位置。
## 用法：godot --headless --path . res://dev/optic_diag.tscn

const WEAPONS := ["ak47", "qbz191", "vector", "qbz192", "qjb95", "ak12", "ump45", "qbz95"]


func _ready() -> void:
	for wid: String in WEAPONS:
		_diag(wid)
	get_tree().quit(0)


func _diag(wid: String) -> void:
	var base: WeaponDef = WeaponDefs.by_id(wid)
	if base == null:
		return
	var def: WeaponDef = base.duplicate() as WeaponDef
	var model := WeaponModel.build(def, false, {})
	add_child(model)
	var root_xf: Transform3D = model.global_transform
	var bins := {}
	var top := -99.0
	var top_z: Array[float] = []
	for c in model.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null or not mi.name.begins_with("Base"):
			continue
		var xf: Transform3D = mi.global_transform
		for s in mi.mesh.get_surface_count():
			var arr: Array = mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			for v: Vector3 in verts:
				var w: Vector3 = xf * v
				if w.y < 0.040:
					continue
				var k: int = int(round(w.z / 0.02))
				var rec: Array = bins.get(k, [-99.0, 0, 99.0, -99.0])
				rec[0] = maxf(rec[0], w.y)
				rec[1] = int(rec[1]) + 1
				rec[2] = minf(rec[2], w.x)
				rec[3] = maxf(rec[3], w.x)
				bins[k] = rec
				if w.y > top:
					top = w.y
					top_z.clear()
				if absf(w.y - top) < 0.0005:
					top_z.append(w.z)
	print("OPTIC_DIAG: ==== %s BASE_TOP=%.3f at z=%s" % [wid, top, _zrange(top_z)])
	var keys: Array = bins.keys()
	keys.sort()
	for k: int in keys:
		var rec: Array = bins[k]
		print("OPTIC_DIAG:   z[%.3f,%.3f] maxY=%.3f n=%d x[%.3f,%.3f]" % [
			k * 0.02 - 0.02, k * 0.02 + 0.02, rec[0], int(rec[1]), rec[2], rec[3]])
	model.queue_free()


func _zrange(zs: Array[float]) -> String:
	if zs.is_empty():
		return "-"
	var lo: float = zs[0]
	var hi: float = zs[0]
	for z: float in zs:
		lo = minf(lo, z)
		hi = maxf(hi, z)
	return "%.3f..%.3f" % [lo, hi]
