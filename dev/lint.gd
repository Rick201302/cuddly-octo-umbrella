extends Node

## 编译检查：加载全部脚本与主场景，发现解析错误就退出码 1。
## 用法: godot --headless --path . res://dev/lint.tscn


func _ready() -> void:
	var failures := 0

	var main_scene := load("res://scenes/main.tscn")
	if main_scene == null:
		push_error("LINT: 无法加载 main.tscn")
		failures += 1
	else:
		print("LINT: main.tscn OK")

	var script_paths := _collect_scripts("res://scripts")
	for path in script_paths:
		var res := load(path)
		if res == null:
			push_error("LINT: 无法加载 %s" % path)
			failures += 1
		elif res is GDScript and not res.can_instantiate():
			push_error("LINT: 编译失败 %s" % path)
			failures += 1
		else:
			print("LINT: %s OK" % path)

	print("LINT: %d 个脚本, %d 个失败" % [script_paths.size(), failures])
	get_tree().quit(1 if failures > 0 else 0)


func _collect_scripts(root: String) -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(root)
	if dir == null:
		return out
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if name.begins_with("."):
			name = dir.get_next()
			continue
		var full := root.path_join(name)
		if dir.current_is_dir():
			out.append_array(_collect_scripts(full))
		elif name.ends_with(".gd"):
			out.append(full)
		name = dir.get_next()
	dir.list_dir_end()
	return out
