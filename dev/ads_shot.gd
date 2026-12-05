extends Node

## 开镜白边复现：装不同瞄具、按住右键开镜各拍一张。
## 用法: godot --path . --resolution 1280x720 res://dev/ads_shot.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().process_frame
	var deploy := main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.4).timeout
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = false
	var player: Node = main.get_node_or_null("Player")
	if player == null:
		print("ADS: 没有玩家")
		get_tree().quit(1)
		return
	var wc: Variant = player.get("weapon")
	if wc == null:
		print("ADS: 没有武器")
		get_tree().quit(1)
		return

	for optic_id in ["lpvo_1_4", "scope4x", "scope6x", "reddot_micro"]:
		GameState.equip_attachment("ar15", "optic", optic_id)
		wc.call("refresh_optic")
		await get_tree().process_frame
		await _shot("ads_%s_hip" % optic_id)
		Input.action_press("aim")
		await get_tree().create_timer(0.9).timeout
		await _shot("ads_%s_ads" % optic_id)
		Input.action_release("aim")
		await get_tree().create_timer(0.4).timeout
	get_tree().quit(0)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png("res://dev/%s.png" % name)
	print("ADS: res://dev/%s.png err=%d" % [name, err])
