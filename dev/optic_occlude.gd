extends Node

## 量化「模型自带机瞄挡镜窗」：把 GLB Base 顶点投影到眼位相机的镜窗圆盘里，
## 统计落在镜窗内、且位于眼睛与镜片之间的顶点（=射手视线被枪身/机瞄挡住的证据）。
## 用法：godot --headless --path . res://dev/optic_occlude.tscn

const WEAPONS := ["ak47", "ak12", "qbz191", "qbz192", "qbz95", "qjb95", "qbu191", "ump45", "vector"]
const EYE_BACK := 0.25


func _ready() -> void:
	for wid: String in WEAPONS:
		_test(wid, "")
		_test(wid, "reddot_tube")
	get_tree().quit(0)


func _test(wid: String, force_optic: String) -> void:
	var base: WeaponDef = WeaponDefs.by_id(wid)
	if base == null:
		return
	var def: WeaponDef = base.duplicate() as WeaponDef
	if force_optic != "":
		def.optic = force_optic
	if def.optic == "iron_ar" or def.optic == "iron_ak" or def.optic == "iron_pistol":
		return
	var oid: String = def.optic
	def.sight_height = Optics.sight_height_of(oid)
	def.ads_pos = Vector3(def.ads_pos.x, -def.sight_height, def.ads_pos.z)
	var model := WeaponModel.build(def, false, {})
	add_child(model)
	var h: float = def.sight_height
	var win: Vector3 = Optics.by_id(oid)["window_pos"]
	var rad: float = Optics.by_id(oid).get("window_radius", 0.022)
	var eye := Vector3(0.0, h, win.z + EYE_BACK)
	var dz_win: float = eye.z - win.z
	var focal: float = dz_win / rad   # 镜窗半径对应的屏幕半径单位
	var inside := 0
	var blocking := 0
	var block_z_lo := 9.0
	var block_z_hi := -9.0
	var block_y_hi := -9.0
	for c in model.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null or not mi.name.begins_with("Base"):
			continue
		var xf: Transform3D = mi.global_transform
		for s in mi.mesh.get_surface_count():
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			var idx: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
			# 只统计真正被三角面引用的顶点：整块剔除后顶点数组里还留着孤立顶点，
			# 按顶点数组数会把已删掉的机瞄又数一遍（假阴性）。
			var used := PackedByteArray()
			used.resize(verts.size())
			for i: int in idx:
				used[i] = 1
			for vi in verts.size():
				if idx.size() > 0 and used[vi] == 0:
					continue
				var w: Vector3 = xf * verts[vi]
				var dz: float = eye.z - w.z
				if dz <= 0.001:
					continue
				var sx: float = (w.x - eye.x) * focal / dz
				var sy: float = (h - w.y) * focal / dz
				if sx * sx + sy * sy > 1.0:
					continue
				inside += 1
				if dz < dz_win - 0.001:
					blocking += 1
					block_z_lo = minf(block_z_lo, w.z)
					block_z_hi = maxf(block_z_hi, w.z)
					block_y_hi = maxf(block_y_hi, w.y)
	var verdict := "干净"
	if blocking > 0:
		verdict = "被挡 %d 顶点（z %.3f..%.3f, 最高 y %.3f）" % [blocking, block_z_lo, block_z_hi, block_y_hi]
	print("OPTIC_OCCLUDE: %-8s %-13s 镜窗内顶点=%d %s" % [wid, oid, inside, verdict])
	model.queue_free()
