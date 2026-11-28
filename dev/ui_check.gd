extends Node

## 本轮改动验证：装备页设备入口、武器页配件槽、夜间路灯、PVS-14 单筒夜视。
## 用法: godot --path . res://dev/ui_check.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	# 检查 HUD/暂停菜单时跳过教程，否则教程层会盖住截图。
	var tutorial_script := preload("res://scripts/ui/tutorial.gd")
	var tutorial_was_seen: bool = tutorial_script.has_seen()
	tutorial_script.set_seen(true)
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy:
		deploy._set_tab("gear")
		await get_tree().create_timer(0.4).timeout
		await _capture("res://dev/ui_gear.png")
		deploy._set_tab("weapons")
		await get_tree().create_timer(0.4).timeout
		await _capture("res://dev/ui_weapons.png")
		deploy._deploy()
		await get_tree().create_timer(0.6).timeout

	var player = main.get_node_or_null("Player")
	if player == null:
		tutorial_script.set_seen(tutorial_was_seen)
		get_tree().quit(1)
		return

	# 暂停菜单：确认“回到主菜单”按钮存在。
	var pause: Node = main.get_node_or_null("PauseMenu")
	if pause != null:
		pause.open()
		await get_tree().create_timer(0.4).timeout
		await _capture("res://dev/ui_pause.png")
		pause.close()

	# 手雷蓄力条 + 简单固定准心：用真实按键走一遍蓄力流程。
	GameState.add_item("grenade", 1)
	var press := InputEventKey.new()
	press.physical_keycode = KEY_G
	press.keycode = KEY_G
	press.pressed = true
	Input.parse_input_event(press)
	await get_tree().create_timer(0.6).timeout
	print("CHARGE: throwing=%s ratio=%.2f charge=%.2f count=%d" % [
		str(player.throwing), player.throw_charge_ratio(), player._throw_charge,
		GameState.item_count("grenade")])
	await _capture("res://dev/ui_throw_charge.png")

	# 支援标记弹 HUD 行：按 V 选好之后必须能看见「哪种 / 还剩几枚 / 冷却」。
	# 这里直接设置状态再截一张，不模拟按键（V 的按键路径冒烟已覆盖）。
	GameState.owned_supports["marker_heli"] = true
	player.support_marker = "marker_heli"
	player._support_left = 2
	await get_tree().create_timer(0.3).timeout
	print("SUPPORT_HUD: %s" % hud_node_text_for_check(main))
	await _capture("res://dev/ui_support_hud.png")
	var release := InputEventKey.new()
	release.physical_keycode = KEY_G
	release.keycode = KEY_G
	release.pressed = false
	Input.parse_input_event(release)
	await get_tree().create_timer(0.3).timeout

	# 夜间主街：路灯应该亮起来，灯头也有自发光。
	GameState.night_mode = true
	main.apply_time_of_day()
	player.global_position = Vector3(0.0, 0.2, 42.0)
	player.rotation.y = 0.0
	await get_tree().create_timer(0.8).timeout
	await _capture("res://dev/ui_street_night.png")

	# 单筒夜视：单个圆孔居中。
	GameState.optic_device = "nvg_mono"
	await get_tree().create_timer(0.6).timeout
	await _capture("res://dev/ui_nvg_mono.png")

	# 闪光惩罚：热成像免疫，夜视仪白屏时间翻倍且强闪很短。
	GameState.optic_device = "thermal"
	player.blind(5.0)
	print("FLASH: thermal blinded=%.1f" % player.blinded)
	GameState.optic_device = "nvg_mono"
	player.blind(5.0)
	print("FLASH: nvg blinded=%.1f peak=%.2f" % [player.blinded, player._blind_peak])
	tutorial_script.set_seen(tutorial_was_seen)
	get_tree().quit(0)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("UI: shot %s" % path)

## 读 HUD 支援行的实际文字，用来确认截图里那一行不是空的。
func hud_node_text_for_check(main_node) -> String:
	var hud = main_node.get_node_or_null("HUD")
	if hud == null or hud._support_label == null:
		return "<无 HUD>"
	return String(hud._support_label.text)
