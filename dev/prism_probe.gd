extends SceneTree

func _init() -> void:
	var p := PrismMesh.new()
	p.size = Vector3(4.0, 0.45, 4.0)
	p.left_to_right = 0.5
	var f := p.get_faces()
	print("PRISM_FACES=", f.size())
	if f.size() > 0:
		var lo := Vector3(1e9, 1e9, 1e9)
		var hi := -lo
		for v in f:
			lo = Vector3(minf(lo.x, v.x), minf(lo.y, v.y), minf(lo.z, v.z))
			hi = Vector3(maxf(hi.x, v.x), maxf(hi.y, v.y), maxf(hi.z, v.z))
		print("AABB=", lo, " .. ", hi)
	quit()
