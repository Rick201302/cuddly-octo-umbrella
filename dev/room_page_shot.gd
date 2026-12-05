extends Node

## 多人"部署"房间页取证：确认合作/对抗房间里不再出现空投设置，
## 死亡竞赛房间里保留。用法:
##   godot --path . res://dev/room_page_shot.tscn -- pvp
##   godot --path . res://dev/room_page_shot.tscn -- deathmatch

func _ready() -> void:
	GameState.skip_save_load = true
	var args := OS.get_cmdline_user_args()
	var mode := String(args[0]) if args.size() > 0 else "pvp"
	var lobby: Control = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().process_frame
	lobby.set("_game_mode", mode)
	lobby.call("_on_host")
	await get_tree().create_timer(0.8).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://dev/room_%s.png" % mode
	print("ROOM_SHOT: %s %s" % [mode, "ok" if img.save_png(path) == OK else "失败"])
	get_tree().quit(0)
