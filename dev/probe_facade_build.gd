extends Node3D

const TileKitScript := preload("res://scripts/game/tile_kit.gd")

func _ready() -> void:
	var kit = TileKitScript.new()
	var holder := Node3D.new()
	add_child(holder)
	kit.build(holder, "house_4x4", Vector3.ZERO, 0.0)
	var total := 0
	var facade_n := 0
	var other := {}
	var stack: Array = [holder]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if not (n is MeshInstance3D):
			continue
		total += 1
		var mi := n as MeshInstance3D
		var tags: Array = []
		for s in mi.mesh.get_surface_count():
			var m := mi.mesh.surface_get_material(s)
			tags.append(String(m.resource_name) if m != null else "<null>")
		var hit := false
		for t in tags:
			if String(t).begins_with("facade_"):
				hit = true
		if hit:
			facade_n += 1
		else:
			other[str(tags)] = int(other.get(str(tags), 0)) + 1
	print("PROBE total=%d facade=%d" % [total, facade_n])
	for k in other.keys():
		print("OTHER %s x%d" % [k, other[k]])
	print("PROBE direct=", kit._facade_model(holder, "window_surround", Vector3(0, 1.6, 2.5), Vector3(0, 0, 1)))
	get_tree().quit(0)
