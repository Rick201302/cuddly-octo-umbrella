extends Node

## 迫击炮弹外观 + 烟雾贴图截图检查（需要窗口）。
##   godot --path . --log-file dev\mortar_shot.log res://dev/mortar_shot.tscn
##
## 拍两张：炮弹在空中的瞬间、落地后铺开的烟团。

const FALL_TIME := 3.0
const IMPACT := Vector3(0.0, 0.1, 22.0)


func _ready() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.set_time_mode("day")
	LevelBuilder.forced_seed = 424242
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.5).timeout

	var player = main.get_node_or_null("Player")
	var squad = main.get_node_or_null("Squad")
	if squad != null:
		for e in squad.enemies:
			if is_instance_valid(e):
				e.set_physics_process(false)
				e.set_process(false)
	if player != null:
		# 站在落点后方 22 米：玩家默认朝 -Z，所以朝 +Z 要转 180°。
		player.global_position = Vector3(0.0, 0.25, -2.0)
		player.rotation.y = PI
		player.set("_pitch", 0.38)
		await get_tree().create_timer(0.8).timeout

	Support.call("_spawn_mortar_shell", IMPACT, FALL_TIME)
	# 拍到 80% 落程：炮弹离地约 9 米，正好在视野中间。
	await get_tree().create_timer(FALL_TIME * 0.8).timeout
	await _capture("res://dev/mortar_incoming.png")

	await get_tree().create_timer(FALL_TIME * 0.25 + 1.2).timeout
	# 落地后直接铺一团迫击炮烟，检查贴图是否与烟雾弹一致（软边而不是方块）。
	SmokeField.register(IMPACT, 9.0, 40.0)
	Support.call("_spawn_smoke_cloud", IMPACT)
	await get_tree().create_timer(1.6).timeout
	await _capture("res://dev/mortar_cloud.png")
	print("MORTAR_SHOT: 完成")
	get_tree().quit(0)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("MORTAR_SHOT: 保存失败 %s (%d)" % [path, err])
	else:
		print("MORTAR_SHOT: %s" % path)
