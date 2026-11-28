extends Node

## 热成像 + 4 倍镜开镜验证：镜内应为不透明白盘，且不画任何准星。
## 用法: godot --path . res://dev/thermal_shot.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(2.0).timeout

	var player: Node3D = main.get_node("Player") as Node3D
	player.set("_pitch", 0.0)
	await get_tree().create_timer(0.8).timeout

	var weapon = player.get("weapon")
	print("TS: player=%s weapon=%s" % [player != null, weapon != null])
	if weapon == null or weapon.def == null:
		get_tree().quit(1)
		return
	var wid := String(weapon.def.id)
	var ok: bool = GameState.force_attachment(wid, "optic", "scope4x")
	print("TS: 装 4 倍镜 %s -> %s" % [wid, ok])

	# 等 refresh_optic 把模型重建出来。
	await get_tree().create_timer(1.2).timeout
	print("TS: 当前瞄具=%s is_scoped=%s" % [weapon.current_optic(), weapon.is_scoped()])

	Input.action_press("aim")
	await get_tree().create_timer(1.5).timeout
	print("TS: ads=%.2f is_scoped=%s" % [weapon.ads_blend(), weapon.is_scoped()])
	await _capture("thermal_1_day")

	# 切热成像：镜内应变成不透明白盘。
	GameState.optic_device = "thermal"
	await get_tree().create_timer(1.2).timeout
	print("TS: 热成像 ads=%.2f is_scoped=%s" % [weapon.ads_blend(), weapon.is_scoped()])
	await _capture("thermal_2_on")

	Input.action_release("aim")
	await get_tree().create_timer(0.8).timeout
	await _capture("thermal_3_hip")
	GameState.optic_device = ""
	get_tree().quit(0)


func _capture(fname: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://dev/%s.png" % fname
	var err := img.save_png(path)
	if err != OK:
		push_error("TS: 保存失败 %s" % path)
	else:
		print("TS: %s" % path)
