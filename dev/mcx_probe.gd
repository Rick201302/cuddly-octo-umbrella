extends SceneTree

const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const WeaponGlbScript := preload("res://scripts/weapons/weapon_glb.gd")

func _init() -> void:
	var def: WeaponDef = WeaponDefsScript.by_id("mcx")
	if def == null:
		print("MCXPROBE: no def")
		quit(1)
		return
	for cfg: Dictionary in [{}, {"mag": "extended"}, {"mag": "drum_45"}, {"mag": "drum_60"}, {"mag": "quick"},
			{"muzzle": "flash_hider"}, {"grip": "vertical"}, {"stock": "stock_sniper"}]:
		var info: Dictionary = WeaponGlbScript.build(def, cfg)
		if info.is_empty():
			print("MCXPROBE: build failed %s" % str(cfg))
			continue
		var root: Node3D = info["root"]
		var names: Array[String] = []
		var mag_info := "no-mag"
		for node in root.find_children("*", "MeshInstance3D", true, false):
			var mi := node as MeshInstance3D
			var box: AABB = mi.get_aabb()
			names.append("%s(%d)" % [mi.name, mi.mesh.get_faces().size() / 3])
			if mi.name == "Mag":
				mag_info = "Mag aabb pos=%s size=%s" % [str(box.position), str(box.size)]
		print("MCXPROBE cfg=%s children=%s %s" % [str(cfg), str(names), mag_info])
		root.free()
	quit(0)
