extends Node3D

## 基地房间观感截图：加载真正的 base_room，关掉玩家与界面，只拍房间。
## 用法：godot --path . res://dev/base_room_shot.tscn（必须窗口化，headless 不出图）

const BaseRoomScript := preload("res://scripts/game/base_room.gd")
const OUT_DIR := "res://dev/shots/"

var _room: Node3D
var _cam: Camera3D


func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT_DIR))
	_room = BaseRoomScript.new()
	add_child(_room)
	for i in range(20):
		await get_tree().process_frame
	if _room.get("player") != null:
		_room.get("player").visible = false
	# 关掉房间里的提示标签，截图里不要出现「[F] ...」
	for child in _room.get_children():
		if child is Label3D:
			child.visible = false
	_cam = Camera3D.new()
	_cam.fov = 62.0
	_cam.near = 0.03
	add_child(_cam)
	_cam.current = true
	var views := [
		["a_spawn", Vector3(0.0, 1.60, 3.40), Vector3(0.0, 1.30, -1.60)],
		["b_corner", Vector3(4.60, 2.10, 3.70), Vector3(-1.60, 1.05, -1.80)],
		["c_left", Vector3(-4.90, 1.70, 1.80), Vector3(0.40, 1.00, -2.00)],
		["d_desk", Vector3(0.0, 1.38, 0.20), Vector3(0.0, 1.36, -1.66)],
		["e_medical", Vector3(2.60, 1.70, -0.40), Vector3(5.70, 1.10, -2.60)],
		["f_door", Vector3(-1.40, 1.80, -2.40), Vector3(3.20, 1.10, 4.47)],
		["g_leftwall", Vector3(-1.20, 1.70, 0.60), Vector3(-5.90, 1.70, 3.30)],
		["h_behind", Vector3(0.10, 1.62, -3.30), Vector3(0.0, 1.40, -1.70)],
		["i_seated", Vector3(0.0, 1.44, -0.50), Vector3(0.0, 1.44, -1.66)],
	]
	for v in views:
		_cam.global_position = v[1]
		_cam.look_at(v[2], Vector3.UP)
		for i in range(6):
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png(OUT_DIR + v[0] + ".png")
		print("SHOT ", v[0])
	get_tree().quit()
