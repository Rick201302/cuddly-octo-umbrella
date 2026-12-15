extends Node

## 打印每把 GLB 枪的网格节点与 AABB，找出「模型自带机瞄」是否单独成节点。
## 用法：godot --headless --path . res://dev/optic_tree.tscn

const WEAPONS := ["ak47", "ak12", "qbz191", "qbz192", "qbz95", "qjb95", "qbu191", "ump45", "vector"]


func _ready() -> void:
	for wid: String in WEAPONS:
		_dump(wid)
	get_tree().quit(0)


func _dump(wid: String) -> void:
	var base: WeaponDef = WeaponDefs.by_id(wid)
	if base == null:
		return
	var def: WeaponDef = base.duplicate() as WeaponDef
	var model := WeaponModel.build(def, false, {})
	add_child(model)
	print("OPTIC_TREE: ==== %s len=%.2f" % [wid, def.model_len])
	for c in model.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null:
			continue
		var bb: AABB = mi.global_transform * mi.mesh.get_aabb()
		print("OPTIC_TREE:   %-22s surf=%d y[%.3f,%.3f] z[%.3f,%.3f] x[%.3f,%.3f]" % [
			mi.name, mi.mesh.get_surface_count(),
			bb.position.y, bb.position.y + bb.size.y,
			bb.position.z, bb.position.z + bb.size.z,
			bb.position.x, bb.position.x + bb.size.x])
	model.queue_free()
