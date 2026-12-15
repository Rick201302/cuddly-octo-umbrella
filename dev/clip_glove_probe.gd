extends SceneTree


func _init() -> void:
	var ps: PackedScene = load("res://assets/characters/fp_hand.glb") as PackedScene
	if ps == null:
		print("PROBE: load fail")
		quit()
		return
	var root: Node = ps.instantiate()
	var meshes: Dictionary = {}
	_collect(root, meshes)
	print("PROBE parts=", meshes.keys())
	for key: String in ["Glove", "CuffStrap", "CuffStitch"]:
		if not meshes.has(key):
			continue
		_profile(key, meshes[key])
	root.free()
	quit()


func _collect(node: Node, out: Dictionary) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		var mi := node as MeshInstance3D
		if not out.has(mi.name):
			out[mi.name] = mi.mesh
	for c: Node in node.get_children():
		_collect(c, out)


func _profile(tag: String, mesh: Mesh) -> void:
	var arr: Array = mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
	var bins: int = 16
	var maxx: Array[float] = []
	var maxy: Array[float] = []
	var minz: float = 1.0e9
	var maxz: float = -1.0e9
	for v: Vector3 in verts:
		minz = minf(minz, v.z)
		maxz = maxf(maxz, v.z)
	for i: int in bins:
		maxx.append(0.0)
		maxy.append(0.0)
	for v: Vector3 in verts:
		var t: float = (v.z - minz) / maxf(maxz - minz, 0.0001)
		var idx: int = clampi(int(t * float(bins)), 0, bins - 1)
		maxx[idx] = maxf(maxx[idx], absf(v.x))
		maxy[idx] = maxf(maxy[idx], absf(v.y))
	print("PROBE ", tag, " z=[", snappedf(minz, 0.0001), ",", snappedf(maxz, 0.0001), "]")
	for i: int in bins:
		var z0: float = minz + (maxz - minz) * float(i) / float(bins)
		var z1: float = minz + (maxz - minz) * float(i + 1) / float(bins)
		print("PROBE   z ", snappedf(z0, 0.001), "..", snappedf(z1, 0.001),
			"  |x|<=", snappedf(maxx[i], 0.0001), "  |y|<=", snappedf(maxy[i], 0.0001))
