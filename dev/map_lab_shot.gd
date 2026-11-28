extends Node

## 现有地图实验场截图：第一人称出生视角 + 俯视全景。
## 用法: godot --path . res://dev/map_lab_shot.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	var lab: Node = load("res://dev/map_lab.tscn").instantiate()
	add_child(lab)
	await get_tree().create_timer(2.5).timeout

	await _capture("res://dev/map_lab_spawn.png")

	var camera := Camera3D.new()
	lab.add_child(camera)
	camera.look_at_from_position(Vector3(30, 26, 30), Vector3(0, 0, 0), Vector3.UP)
	camera.current = true
	await get_tree().create_timer(0.5).timeout
	await _capture("res://dev/map_lab_overview.png")

	get_tree().quit()


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("MAP_LAB_SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("MAP_LAB_SHOT: %s" % path)
