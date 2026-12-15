extends Node

## 升级树截图：解锁几档后拍一张，确认颜色/连线/文字没挤在一起。
## 用法: godot --path . res://dev/tree_shot.tscn （要窗口，不能 --headless）

func _ready() -> void:
	GameState.skip_save_load = true
	var profile = GameState.profile
	profile.level = 12
	# 技能点已删除：树里解锁按档扣美金，给足 9 档的钱让节点处于可点状态。
	GameState.credits = 9 * Progression.NODE_PRICE_UNIT
	profile.unlocked.clear()
	for id in ["gun_ak74", "gun_akm", "opt_reddot", "opt_tube", "med_hemostatic",
			"med_splint", "att_suppressor", "mag_extended", "dev_nvg_mono", "sup_ir"]:
		profile.unlocked.append(String(id))
	profile.quests.clear()
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().create_timer(0.8).timeout
	lobby.call("_show_page", "tree")
	await get_tree().create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://dev/tree_shot.png"
	print("TREE_SHOT: %s (%s)" % [path, "ok" if img.save_png(path) == OK else "失败"])
	get_tree().quit(0)
