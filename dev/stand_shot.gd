extends Node

## 隔离渲染：单独摆一具 CharacterStand，验证模型本体是否可见（不经过游戏关卡的相机/遮挡）。

const StandScript := preload("res://scripts/game/character_stand.gd")

var _stand: Node3D
var _cam: Camera3D


func _ready() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.10, 0.12, 0.15)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.60, 0.70)
	e.ambient_light_energy = 1.0
	env.environment = e
	add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, -35, 0)
	sun.light_energy = 1.4
	add_child(sun)
	_stand = StandScript.new()
	_stand.name = "Stand"
	add_child(_stand)
	_stand.setup(StandScript.new() if false else _default_cfg())
	_cam = Camera3D.new()
	_cam.fov = 40.0
	add_child(_cam)
	_cam.look_at_from_position(Vector3(0.0, 1.4, 3.2), Vector3(0.0, 1.0, 0.0))
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	_shot("stand_base")
	var ok: bool = _stand.set_body_mode("real")
	print("STANDSHOT: 切真人=", ok)
	await get_tree().process_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	_shot("stand_real")
	print("STANDSHOT: 完成")
	get_tree().quit()


func _default_cfg() -> Dictionary:
	var P := preload("res://scripts/player/player_visual.gd")
	return P.default_cfg()


func _shot(tag: String) -> void:
	var img := get_viewport().get_texture().get_image()
	var path := "res://dev/shots/%s.png" % tag
	img.save_png(path)
	print("STANDSHOT: ", path, " ", img.get_width(), "x", img.get_height())
