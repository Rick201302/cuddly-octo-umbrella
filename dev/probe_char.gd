extends Node

## 临时探针：看人物 GLB 里有什么，跑完即删。

func _ready() -> void:
	for path in ["res://assets/characters/soldier_body.glb", "res://assets/characters/boss_body.glb", "res://assets/models/shadow_boss.glb"]:
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		var err := doc.append_from_file(ProjectSettings.globalize_path(path), state)
		print("FILE ", path, " err=", err)
		if err != OK:
			continue
		var root := doc.generate_scene(state)
		if root == null:
			print("  no scene")
			continue
		_dump(root, 0)
		root.free()
	get_tree().quit(0)


func _dump(node: Node, depth: int) -> void:
	var pad := ""
	for i in depth:
		pad += "  "
	var info := node.name + " (" + node.get_class() + ")"
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			info += " tris=" + str(mi.mesh.get_faces().size() / 3)
		info += " surf=" + str(mi.mesh.get_surface_count() if mi.mesh != null else 0)
		if mi.mesh != null:
			var mats: Array[String] = []
			for s in mi.mesh.get_surface_count():
				var m := mi.mesh.surface_get_material(s)
				mats.append(String(m.resource_name) if m != null else "null")
			info += " mats=" + str(mats)
	if node is Skeleton3D:
		var sk := node as Skeleton3D
		info += " bones=" + str(sk.get_bone_count())
		var names: Array[String] = []
		for b in sk.get_bone_count():
			names.append(sk.get_bone_name(b))
		info += " " + str(names)
	print(pad, info)
	for child in node.get_children():
		_dump(child, depth + 1)
