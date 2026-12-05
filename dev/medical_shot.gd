extends Node

## 医疗快捷菜单 + 新配色的背包截图。
## 用法: godot --path . --resolution 1600x900 res://dev/medical_shot.tscn
## （--headless 不渲染，await RenderingServer.frame_post_draw 会一直等下去）


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(1.6).timeout
	var player = main.get_node_or_null("Player")
	if player == null:
		print("SHOT: 失败 没有玩家")
		get_tree().quit(1)
		return

	# 塞几件医疗物资，菜单才有内容可看。
	for item_id in ["medkit", "bandage", "hemostatic", "painkiller", "energy_drink"]:
		GameState.set_item_count(item_id, 2)
	GameState.set_item_count("energy_drink", 3)
	GameState.deployed_medical["energy_drink"] = 3

	InventoryUI.open()
	await get_tree().create_timer(0.4).timeout
	await _shot("res://dev/inv_theme.png")
	InventoryUI.close()

	MedicalMenu.open()
	await get_tree().create_timer(0.5).timeout
	print("SHOT: menu open=%s rows=%d" % [
		str(MedicalMenu.is_open()), (MedicalMenu.get("_rows") as Array).size()])
	await _shot("res://dev/medical_menu.png")
	# 指针挪到轮盘右侧扇区：确认高亮跟着鼠标走。
	var motion := InputEventMouseMotion.new()
	motion.position = get_viewport().get_visible_rect().size * 0.5 + Vector2(160.0, 0.0)
	get_viewport().push_input(motion)
	await get_tree().create_timer(0.25).timeout
	print("SHOT: hover=%d" % int(MedicalMenu.get("_hover")))
	await _shot("res://dev/medical_menu_hover.png")
	MedicalMenu.close()

	# 喝一瓶：看体力变化与用药读条。
	player.stamina = 100.0
	var before := float(player.stamina)
	player.use_medical("energy_drink")
	await get_tree().create_timer(0.3).timeout
	print("SHOT: 用药中 healing=%s 移速倍率=%.2f 体力=%.1f" % [
		str(player.healing), float(player.get("_healing_move_mult")), player.stamina])
	await _shot("res://dev/medical_drinking.png")
	await get_tree().create_timer(3.4).timeout
	print("SHOT: 喝完 healing=%s 体力 %.1f -> %.1f paused=%s" % [
		str(player.healing), before, float(player.stamina), str(get_tree().paused)])
	await _shot("res://dev/medical_done.png")

	print("SHOT: done")
	get_tree().quit(0)


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("SHOT: %s (%s)" % [path, "ok" if err == OK else "失败"])
