extends Node

## 组合瞄具准星截图：flip_1_3 / stack_1_6 各两档，开镜后各拍一张。
## 用法: godot --path . res://dev/optic_ret_shot.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().create_timer(1.2).timeout
	var deploy: Node = main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.6).timeout
	for child in main.get_children():
		if child is CanvasLayer and String(child.name) in ["DeployScreen", "TerminalOverlay", "PauseMenu"]:
			(child as CanvasLayer).visible = false
	var player: Node = main.get_node_or_null("Player")
	if player == null:
		print("RET: 找不到玩家")
		get_tree().quit(1)
		return
	if player.get("weapon") == null:
		player.call("equip_weapons", PackedStringArray(["ar15"]))
		await get_tree().create_timer(0.6).timeout
	var w: Node = player.get("weapon")
	GameState.debug_unlock_everything()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	for optic_id in ["flip_1_3", "stack_1_6"]:
		for mode in 2:
			
			GameState.force_attachment("ar15", "optic", optic_id)
			w.set("mode_index", 0)
			w.call("_rebuild_weapon_model", 0, optic_id, 0)
			if mode == 1:
				w.call("adjust_zoom", 1)
			print("RET: def.optic=", w.get("defs")[0].optic, " optic_mode=", w.get("defs")[0].optic_mode)
			Input.action_press("aim")
			await get_tree().create_timer(0.55).timeout
			print("RET: %s mode=%d zoom=%s reticle=%s scoped=%s blend=%.2f" % [
				optic_id, mode, str(w.call("effective_zoom")), str(w.call("effective_reticle")),
				str(w.call("is_scoped")), float(w.get("_ads_blend"))])
			await RenderingServer.frame_post_draw
			var img: Image = get_viewport().get_texture().get_image()
			var path := "res://dev/optic_ret_%s_m%d.png" % [optic_id, mode]
			print("RET: %s err=%d" % [path, img.save_png(path)])
			Input.action_release("aim")
			await get_tree().create_timer(0.2).timeout
	get_tree().quit(0)
