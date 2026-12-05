extends Node

## 结算面板取证：确认"下一局配装"不再是黑白配色，和部署台同一套配色。
## 用法: godot --path . res://dev/round_shot.tscn （要窗口）

const PanelScript := preload("res://scripts/ui/round_result.gd")


func _ready() -> void:
	GameState.skip_save_load = true
	var panel: Control = PanelScript.new()
	add_child(panel)
	var payload := {
		"round_index": 2,
		"winner_id": 1,
		"winner_slot": 0,
		"winner_name": "房主",
		"team_wins": {"slot_0": 1, "slot_1": 1},
		"target_wins": 3,
		"round_scores": {
			1: {"kills": 7, "deaths": 3, "assists": 1, "damage": 812, "taken": 470},
			2: {"kills": 5, "deaths": 6, "assists": 0, "damage": 640, "taken": 720},
		},
		"deadline_unix_msec": int(Time.get_unix_time_from_system() * 1000.0) + 10000,
		"match_over": false,
	}
	panel.show_result(payload, "slot_0")
	await get_tree().create_timer(0.8).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("ROUND_SHOT: %s" % ("ok" if img.save_png("res://dev/round_panel.png") == OK else "失败"))
	get_tree().quit(0)
