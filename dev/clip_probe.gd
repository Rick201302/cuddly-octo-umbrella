extends Node3D

const FpHandsScript := preload("res://scripts/player/fp_hands.gd")


func _ready() -> void:
	FpHandsScript._ensure_fp_hand_glb()
	print("=== FP HAND SLEEVES ===")
	var specs: Array = [["fore", FpHandsScript._fp_sleeve_fore],
		["upper", FpHandsScript._fp_sleeve_upper],
		["seam", FpHandsScript._fp_sleeve_seam]]
	for spec: Array in specs:
		var m: Mesh = spec[1]
		if m == null:
			print("  %s = null" % spec[0])
			continue
		print("  %s aabb=%s" % [spec[0], str(m.get_aabb())])
		var arrays: Array = m.surface_get_arrays(0)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for band: float in [-0.49, -0.45, -0.30, 0.0, 0.30, 0.45, 0.49]:
			var r := 0.0
			var n := 0
			for v in verts:
				if absf(v.y - band) < 0.02:
					r = maxf(r, sqrt(v.x * v.x + v.z * v.z))
					n += 1
			print("    y=%.2f r=%.4f n=%d" % [band, r, n])
	print("=== FP GLOVE PARTS ===")
	for k in FpHandsScript._fp_glove_parts.keys():
		var spec: Dictionary = FpHandsScript._fp_glove_parts[k]
		var m: Mesh = spec["mesh"]
		print("  %s tag=%s aabb=%s" % [k, spec["tag"], str(m.get_aabb())])
	get_tree().quit(0)
