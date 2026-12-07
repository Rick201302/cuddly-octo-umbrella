extends Node

## PVP 预设模式截图：部署台任务页多出的「预设模式」一行，以及选完手枪对局后的武器页。
## 用法: godot --path . res://dev/match_presets_shot.tscn （要窗口，不能 --headless）

const MatchPresetsScript := preload("res://scripts/game/match_presets.gd")


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 18000
	GameState.unlock_all = true
	GameState.training_range = false
	# 只有真的开着一个 PVP 房间，"预设模式"那一行才会出现。
	var err := Net.host(7779, "pvp")
	print("MATCHPRESETS_SHOT: host=%s" % str(err))
	GameState.deployed_weapon_ids = ["dmr", "p320"]
	GameState.deployed_slot_keys = ["large1", "sidearm"]
	GameState.set_carrier("carrier_light")

	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.6).timeout
	ds.call("_set_tab", "mission")
	ds.call("_set_subtab", "world")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("MATCHPRESETS_SHOT: 未选 %s" % ("ok" if img.save_png("res://dev/match_presets_row.png") == OK else "失败"))

	ds.call("_on_match_preset", "pistol")
	await get_tree().create_timer(0.6).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("MATCHPRESETS_SHOT: 手枪对局 %s" % ("ok" if img.save_png("res://dev/match_presets_pistol.png") == OK else "失败"))
	print("MATCHPRESETS_SHOT: 裁完的枪 %s / 槽位 %s" % [str(GameState.deployed_weapon_ids), str(GameState.deployed_slot_keys)])

	ds.call("_set_tab", "weapons")
	ds.call("_set_subtab", "large1")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	img = get_viewport().get_texture().get_image()
	print("MATCHPRESETS_SHOT: 武器页 %s" % ("ok" if img.save_png("res://dev/match_presets_weapons.png") == OK else "失败"))

	GameState.set_match_rules({})
	Net.leave()
	get_tree().quit(0)
