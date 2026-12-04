extends Node

## 地图编辑器尺寸面板截图自检。用法：godot --path . res://dev/map_editor_shot.tscn


func _ready() -> void:
	var editor = load("res://dev/map_editor.gd").new()
	editor.skip_headless_quit = true
	editor._map_name = "__editor_shot__"
	add_child(editor)
	await get_tree().process_frame
	editor._selected_id = "house_8x8"
	editor._fixed_mode = true
	var fp: Vector2i = editor._placement_footprint()
	editor._place_fixed(Vector2i(3, 4), fp)
	editor._selected_id = "wall_concrete"
	editor._fixed_mode = false
	editor._place_fixed(Vector2i(8, 4), Vector2i(1, 1))
	editor._cols_input.value = 24
	editor._rows_input.value = 20
	editor._preview_resize()
	editor._update_camera()
	for i in 8:
		await get_tree().process_frame
	var image := get_viewport().get_texture().get_image()
	var path := "res://dev/map_editor_resize.png"
	var err := image.save_png(path)
	print("MAP_EDITOR_SHOT: %s err=%d cols=%d rows=%d preview_ok=%s" % [
		path, err, editor._cols, editor._rows, str(editor._pending_preview.get("ok", false))])
	get_tree().quit(0 if err == OK else 1)
