extends SceneTree

## 默认瞄具自检：非特殊武器一律机瞄，特殊武器保留固定配置。

const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")

func _initialize() -> void:
	var bad := 0
	var special_seen: Array[String] = []
	for def: WeaponDef in WeaponDefsScript.all():
		var id := String(def.id)
		var optic := String(def.optic)
		var special := WeaponDefsScript.is_special(id)
		if special:
			special_seen.append("%s=%s" % [id, optic])
			continue
		print("OPTIC %s %s" % [id, optic])
		if not optic.begins_with("iron"):
			bad += 1
			printerr("BAD 非特殊武器自带光学镜: %s=%s" % [id, optic])
	print("SPECIAL %s" % ", ".join(special_seen))
	print("PROBE: 非特殊武器自带光学镜 %d" % bad)
	quit(0)
