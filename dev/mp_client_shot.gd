extends Node

## 联机客户端部署台取证：把 Net 伪装成"已连上主机的客户端"（游戏模式 pvp），
## 然后照常建 DeployScreen，逐页截图，看客户端到底看到什么。
## 用法: godot --path . res://dev/mp_client_shot.tscn （要窗口）

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.training_range = false
	GameState.session_mode = "coop"
	# 伪装客户端：ENet client peer 未连上时 unique_id = 0 → is_server() = false，
	# 而 multiplayer_peer 又不是 OfflineMultiplayerPeer → Net.online() = true。
	var peer := ENetMultiplayerPeer.new()
	peer.create_client("127.0.0.1", 59991)
	multiplayer.multiplayer_peer = peer
	Net.game_mode = "pvp"
	Net.world_seed = 12345
	Net.world_map_id = "district"
	Net.world_map_size = "medium"
	Net.player_slot = 1
	GameState.infinite_funds = true
	GameState.map_id = "district"
	GameState.map_size = "medium"
	GameState.enemy_count_override = 0

	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.5).timeout

	for entry: Array in [["mission", "world", "mp_client_mission"],
			["weapons", "large1", "mp_client_weapons"],
			["gear", "protection", "mp_client_gear"],
			["supplies", "throwables", "mp_client_supplies"]]:
		ds.call("_set_tab", String(entry[0]))
		ds.call("_set_subtab", String(entry[1]))
		await get_tree().create_timer(0.45).timeout
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path := "res://dev/%s.png" % String(entry[2])
		print("MP_CLIENT_SHOT: %s %s" % [entry[2], "ok" if img.save_png(path) == OK else "失败"])
	get_tree().quit(0)
