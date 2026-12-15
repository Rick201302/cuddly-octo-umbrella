extends SceneTree

## 量 soldier_body.glb 的头部包围盒（骨骼空间 = 网格空间），用来给派系头饰定尺寸。

func _init() -> void:
	var scene := load("res://assets/characters/soldier_body.glb") as PackedScene
	if scene == null:
		print("PROBE: no scene")
		quit(1)
		return
	var inst := scene.instantiate()
	var mi := inst.find_child("SoldierMesh", true, false) as MeshInstance3D
	if mi == null or mi.mesh == null:
		print("PROBE: no mesh")
		quit(1)
		return
	var mesh := mi.mesh
	print("PROBE aabb=", mesh.get_aabb())
	var mn := Vector3(999, 999, 999)
	var mx := Vector3(-999, -999, -999)
	for s in mesh.get_surface_count():
		var arr := mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
		for v in verts:
			if v.y < 1.42 or v.y > 1.90:
				continue
			mn.x = minf(mn.x, v.x)
			mn.y = minf(mn.y, v.y)
			mn.z = minf(mn.z, v.z)
			mx.x = maxf(mx.x, v.x)
			mx.y = maxf(mx.y, v.y)
			mx.z = maxf(mx.z, v.z)
	print("PROBE head_min=", mn, " head_max=", mx, " center=", (mn + mx) * 0.5, " size=", mx - mn)
	var sk := inst.find_child("Skeleton3D", true, false) as Skeleton3D
	if sk != null:
		for i in sk.get_bone_count():
			var bn := sk.get_bone_name(i)
			if bn.findn("head") >= 0 or bn.findn("neck") >= 0:
				print("PROBE bone ", bn, " rest=", sk.get_bone_global_rest(i).origin)
	inst.free()
	quit(0)
