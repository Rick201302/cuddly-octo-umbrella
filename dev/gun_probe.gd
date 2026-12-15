extends SceneTree

const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")

func _init() -> void:
	var gun: Node3D = WorldWeaponScript.build("ak47", "", 0.9)
	get_root().add_child(gun)
	gun.force_update_transform()
	print("GUN basis=", gun.transform.basis, " scale=", gun.scale)
	var mz: Node3D = gun.find_child("Muzzle", true, false)
	print("MUZZLE local=", mz.position if mz != null else Vector3.ZERO)
	var gr: Node3D = gun.find_child("GripRear", true, false)
	print("GRIPREAR local=", gr.position if gr != null else Vector3.ZERO)
	var gf: Node3D = gun.find_child("GripFront", true, false)
	print("GRIPFRONT local=", gf.position if gf != null else Vector3.ZERO)
	quit()
