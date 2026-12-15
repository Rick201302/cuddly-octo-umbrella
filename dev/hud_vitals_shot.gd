extends Node

## 血条三档 + 伤情图标截图验证。
## 用法: godot --path . --resolution 1600x900 res://dev/hud_vitals_shot.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy:
		deploy._deploy()
		await get_tree().create_timer(0.8).timeout

	var player = main.get_node_or_null("Player")
	if player == null:
		print("VITALS: 没有 Player")
		get_tree().quit(1)
		return

	# 1) 满血：绿条、无图标。
	player.blood = player.MAX_BLOOD
	player.call("_reset_parts")
	player.fracture = false
	player.bleeding = false
	player.pain = 0.0
	player.limb_arm = player.LIMB_MAX
	player.limb_leg = player.LIMB_MAX
	player.stamina = 160.0
	await get_tree().create_timer(0.4).timeout
	_print_state(main, player)
	await _capture("res://dev/hud_vitals_ok.png")

	# 2) 半血 + 骨折 + 手脚伤：黄条、两个图标。
	player.blood = player.MAX_BLOOD * 0.48
	player.fracture = true
	player.limb_leg = player.LIMB_MAX * 0.4
	await get_tree().create_timer(0.3).timeout
	_print_state(main, player)
	await _capture("res://dev/hud_vitals_warn.png")

	# 3) 濒死 + 全部状态：红条、五个图标。
	player.blood = player.MAX_BLOOD * 0.16
	player.bleed_tier = 3
	player.bleeding = true
	player.pain = 72.0
	player.limb_arm = player.LIMB_MAX * 0.2
	player.stamina = 8.0
	await get_tree().create_timer(0.3).timeout
	_print_state(main, player)
	await _capture("res://dev/hud_vitals_bad.png")
	get_tree().quit(0)


func _print_state(main, player) -> void:
	var hud = main.get_node_or_null("HUD")
	var tier := -1
	if hud != null:
		tier = int(hud._health_tier)
	print("VITALS: blood=%.0f bp=%s tier=%d fracture=%s bleeding=%s pain=%.0f limb=%.2f stamina=%.0f" % [
		player.blood, player.blood_pressure_text(), tier, str(player.fracture), str(player.bleeding),
		player.pain, maxf(player.limb_severity(player.limb_arm),
			player.limb_severity(player.limb_leg)), player.stamina])


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("VITALS: shot %s" % path)
