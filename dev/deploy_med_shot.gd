extends Node

## 部署台截图：物资页的医疗列表（9 项）与购买页的医疗分组，确认加了止血带/吗啡没挤爆版面。
## 用法: godot --path . res://dev/deploy_med_shot.tscn （要窗口，不能 --headless）

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 12000
	GameState.unlock_all = true
	GameState.training_range = false
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.8).timeout

	ds.call("_set_tab", "supplies")
	ds.call("_set_subtab", "medical")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("DEPLOY_MED: supplies %s" % ("ok" if img.save_png("res://dev/deploy_medical.png") == OK else "失败"))

	ds.call("_set_tab", "purchase")
	ds.call("_set_subtab", "medical")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("DEPLOY_MED: purchase %s" % ("ok" if img.save_png("res://dev/deploy_medical_shop.png") == OK else "失败"))
	get_tree().quit(0)
