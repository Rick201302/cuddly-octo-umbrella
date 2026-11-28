extends Node

## 夜战三态截图检查：裸眼 / 戴夜视仪 / 关灯。
## 用来确认四件事：夜间裸眼只剩灯照到的一小片、夜视仪戴上是能看清、
## 关灯后确实全黑（灯开关生效）、以及压暗不影响白天。
##
## 用法: godot --path . --log-file dev\light_check.log res://dev/light_check.tscn

const SEED := 424242


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.set_time_mode("night")
	LevelBuilder.forced_seed = SEED
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.5).timeout

	var player = main.get_node_or_null("Player")
	var squad = main.get_node_or_null("Squad")
	if player == null:
		push_error("LIGHT_CHECK: 没有拿到 Player")
		get_tree().quit(1)
		return
	# 敌人定住，避免截图时有人走动或开火改变曝光。
	if squad != null:
		for e in squad.enemies:
			if is_instance_valid(e):
				e.set_physics_process(false)
				e.set_process(false)
	player.global_position = Vector3(0.0, 0.25, 40.0)
	player.rotation.y = 0.0
	player.set("_pitch", -0.05)
	await get_tree().create_timer(1.2).timeout
	await _capture("res://dev/night_naked.png")

	# 戴夜视仪：main 会切回白天环境参数，由 HUD 滤镜负责风格化。
	GameState.optic_device = "nvg_standard"
	await get_tree().create_timer(1.0).timeout
	await _capture("res://dev/night_nvg.png")

	# 摘掉设备 + 关灯：确认开关真的把路灯和建筑灯都灭掉（开关是局外设置的）。
	GameState.optic_device = ""
	GameState.lights_enabled = false
	print("LIGHT_CHECK: 关灯后 lights_enabled=%s" % str(GameState.lights_enabled))
	await get_tree().create_timer(1.0).timeout
	await _capture("res://dev/night_lights_off.png")

	# 开手电：验收强化后的光斑（78 米 / 半角 46° / 能量 26）。
	var weapon = player.weapon
	if weapon != null and weapon.def != null:
		# 直接写配件槽：equip_attachment 会校验"是否已购买"，测试里不买。
		var wid: String = weapon.def.id
		if not GameState.attachments_by_weapon.has(wid):
			GameState.attachments_by_weapon[wid] = {}
		GameState.attachments_by_weapon[wid]["light"] = "light_tac"
		weapon._light_mode = 1
		weapon._update_light_nodes()
		await get_tree().create_timer(0.8).timeout
		await _capture("res://dev/night_flashlight.png")
		print("LIGHT_CHECK: 手电 energy=%.1f range=%.1f angle=%.1f" % [
			weapon._light_spot.light_energy, weapon._light_spot.spot_range,
			weapon._light_spot.spot_angle])
	print("LIGHT_CHECK: 完成")
	get_tree().quit(0)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("LIGHT_CHECK: 保存失败 %s (%d)" % [path, err])
	else:
		print("LIGHT_CHECK: %s" % path)
