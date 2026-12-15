extends Node

## 打印每把 GLB 枪 WeaponGlb.build() 解析出的锚点（muzzle/grip/optic），
## 判断程序瞄具应该坐在哪个真实导轨高度上。
## 用法：godot --headless --path . res://dev/optic_anchor.tscn

const WEAPONS := ["ak47", "ak12", "qbz191", "qbz192", "qbz95", "qjb95", "qbu191", "ump45", "vector"]


func _ready() -> void:
	for wid: String in WEAPONS:
		var base: WeaponDef = WeaponDefs.by_id(wid)
		if base == null:
			continue
		var info: Dictionary = WeaponGlb.build(base, {})
		var root: Node3D = info["root"]
		print("OPTIC_ANCHOR: %-8s muzzle=%s grip_rear=%s grip_front=%s optic=%s" % [
			wid, str(info["muzzle"]), str(info["grip_rear"]), str(info["grip_front"]), str(info["optic"])])
		var has_irons := false
		for c in root.find_children("*", "MeshInstance3D", true, false):
			var mi := c as MeshInstance3D
			if mi.mesh != null and mi.name.begins_with("Base"):
				has_irons = true
		root.free()
		if not has_irons:
			print("OPTIC_ANCHOR:   (no Base)")
	get_tree().quit(0)
