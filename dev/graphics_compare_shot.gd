extends Node

## 默认画质对比取证：同一机位、同一个 seed，各拍一张"性能档关掉全部效果"
## 与"当前默认（视觉优先）"，用于判断默认值到底把画面抬了多少。
## 用法（必须带窗口）：
##   godot --path . res://dev/graphics_compare_shot.tscn
## 输出 dev/shots/gfx_off.png 与 dev/shots/gfx_default.png。

var _main: Node
var _player: Node


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.set_time_mode("day")
	GameState.map_id = "district"
	LevelBuilder.forced_seed = 424242

	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.5).timeout
	var deploy: Node = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(5.0).timeout
	_player = _main.get_node_or_null("Player")
	if _player == null:
		push_error("GFXSHOT: 没有拿到 Player")
		get_tree().quit(1)
		return
	_player.global_position = Vector3(0.0, 0.25, 30.0)
	_player.rotation.y = PI
	_player.set("_pitch", -0.02)

	GameState.quality_level = 0
	GameState.shadow_quality = 0
	GameState.gi_mode = 0
	GameState.fog_quality = 0
	GameState.aa_mode = 0
	GameState.gpu_accel = false
	await _settle()
	await _shot("res://dev/shots/gfx_off.png")

	GameState.quality_level = 2
	GameState.shadow_quality = 2
	GameState.gi_mode = 0
	GameState.fog_quality = 1
	GameState.aa_mode = 1
	GameState.gpu_accel = true
	await _settle()
	await _shot("res://dev/shots/gfx_default.png")

	print("GFXSHOT: done")
	get_tree().quit(0)


func _settle() -> void:
	LightControl.apply_now()
	await get_tree().create_timer(1.5).timeout


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("GFXSHOT: " + path)
