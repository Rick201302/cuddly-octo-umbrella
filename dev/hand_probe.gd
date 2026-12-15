extends SceneTree

const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")
const FpHandsScript := preload("res://scripts/player/fp_hands.gd")

func _init() -> void:
	var gun: Node3D = WorldWeaponScript.build("ak47", "", 0.9)
	get_root().add_child(gun)
	for nm in ["GripRear", "GripFront"]:
		var m: Node3D = gun.find_child(nm, true, false)
		print(nm, " origin=", m.transform.origin, " basis=", m.transform.basis)
	var rear: Node3D = gun.find_child("GripRear", true, false)
	var front: Node3D = gun.find_child("GripFront", true, false)
	var rt: Transform3D = gun.transform * rear.transform
	var ft: Transform3D = gun.transform * front.transform
	var rh: Transform3D = FpHandsScript.grip_pose(rt, true, "rifle")
	var lh: Transform3D = FpHandsScript.grip_pose(ft, false, "rifle")
	print("R hand origin=", rh.origin, " basis.x=", rh.basis.x, " y=", rh.basis.y, " z=", rh.basis.z)
	print("L hand origin=", lh.origin, " basis.x=", lh.basis.x, " y=", lh.basis.y, " z=", lh.basis.z)
	FpHandsScript._ensure_fp_hand_glb()
	print("PARTS=", FpHandsScript._fp_glove_parts.keys())
	for k in FpHandsScript._fp_glove_parts.keys():
		var p: Mesh = FpHandsScript._fp_glove_parts[k]["mesh"]
		print("  ", k, " aabb=", p.get_aabb(), " tag=", FpHandsScript._fp_glove_parts[k]["tag"])
	quit()
