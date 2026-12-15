extends SceneTree

func _init() -> void:
	for id in ["window_surround", "door_surround", "cornice_4m", "downpipe", "roof_tank", "fire_escape", "signboard"]:
		var path := "res://assets/maps/models/facade/%s.glb" % id
		var ok := ResourceLoader.exists(path)
		var line := "PROBE %s exists=%s" % [id, str(ok)]
		if ok:
			var ps: PackedScene = load(path)
			var node: Node = ps.instantiate()
			var names: Array = []
			var stack: Array = [node]
			while not stack.is_empty():
				var n: Node = stack.pop_back()
				for c in n.get_children():
					stack.append(c)
				if n is MeshInstance3D:
					var mi := n as MeshInstance3D
					for s in mi.mesh.get_surface_count():
						var m := mi.mesh.surface_get_material(s)
						names.append(String(m.resource_name) if m != null else "<null>")
					var bb: AABB = mi.get_aabb()
					line += " aabb=%s" % str(bb.size)
			line += " mats=%s" % str(names)
			node.free()
		print(line)
	quit(0)
