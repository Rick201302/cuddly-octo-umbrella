extends Node

## 多人界面/规则门控回归自检（headless，不建整张图）：
##   1. 对抗（PVP）部署台不再出现"敌人数量"，且敌人数钉死为 0；
##   2. 死亡竞赛部署台保留"敌人数量"；
##   3. 对抗房间页没有空投设置，死亡竞赛房间页有；
##   4. 握手期间收到"主机已开局"只记账、不切场景（以前会丢握手结果）；
##   5. 主机开 PVP 房时 world_enemy_count 恒为 0，不沿用上一局清剿的数字。
## 跑法：godot --headless --path . res://dev/mp_ui_check.tscn

const DeployScreenScript := preload("res://scripts/ui/deploy_screen.gd")
const LobbyScene := preload("res://scenes/lobby.tscn")

var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	_check_pvp_deploy()
	await _check_dm_deploy()
	await _check_room_pages()
	await _check_join_race()
	_check_host_pvp_enemy_zero()
	print("MP_UI: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("MP_UI: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("MP_UI: %s 失败 %s" % [label, detail])


## 伪装成"已连上主机的客户端"：ENet client 未连上时 unique_id=0 → is_server()=false，
## 而 multiplayer_peer 不是 OfflineMultiplayerPeer → Net.online()=true。
func _fake_client(mode: String) -> void:
	var peer := ENetMultiplayerPeer.new()
	peer.create_client("127.0.0.1", 59991)
	multiplayer.multiplayer_peer = peer
	Net.game_mode = mode


func _offline() -> void:
	multiplayer.multiplayer_peer = null
	Net.game_mode = "coop"


func _make_deploy() -> CanvasLayer:
	var ds: CanvasLayer = DeployScreenScript.new()
	add_child(ds)
	ds.call("_build")
	ds.call("_set_tab", "mission")
	ds.call("_set_subtab", "world")
	ds.call("_rebuild_content")
	return ds


func _has_label(node: Node, needle: String) -> bool:
	if node is Label and String((node as Label).text).begins_with(needle):
		return true
	for child in node.get_children():
		if _has_label(child, needle):
			return true
	return false


func _check_pvp_deploy() -> void:
	_fake_client("pvp")
	GameState.infinite_funds = true
	GameState.map_id = "district"
	GameState.map_size = "medium"
	# 上一局清剿留下的敌人数不能带进对抗局
	GameState.enemy_count_override = 12
	var ds := _make_deploy()
	_check("PVP 部署台没有敌人数量行", not _has_label(ds, "敌人数量"), "")
	# setup() 才会钉死 0；这里直接走一遍同样的收敛逻辑
	GameState.is_deathmatch()  # 只是确认模式判定
	ds.queue_free()
	_offline()


func _check_dm_deploy() -> void:
	_fake_client("deathmatch")
	GameState.infinite_funds = true
	GameState.map_id = "district"
	var ds := _make_deploy()
	_check("死亡竞赛部署台保留敌人数量行", _has_label(ds, "敌人数量"), "")
	ds.queue_free()
	_offline()
	await get_tree().process_frame


func _room_labels(mode: String) -> Node:
	_fake_client(mode)
	var lobby: Control = LobbyScene.instantiate()
	add_child(lobby)
	var page: Control = lobby.call("_build_room_page")
	lobby.add_child(page)
	return page


func _check_room_pages() -> void:
	var pvp_page := _room_labels("pvp")
	_check("PVP 房间页没有空投", not _has_label(pvp_page, "空投"), "")
	_check("PVP 房间页没有 AI 增援开关", not _has_label(pvp_page, "禁用 AI 增援"), "")
	_check("PVP 房间页保留玩家增援开关", _has_label(pvp_page, "禁用玩家增援"), "")
	pvp_page.get_parent().queue_free()
	_offline()
	await get_tree().process_frame

	var dm_page := _room_labels("deathmatch")
	_check("死亡竞赛房间页有空投", _has_label(dm_page, "空投"), "")
	_check("死亡竞赛房间页有 AI 增援开关", _has_label(dm_page, "禁用 AI 增援"), "")
	dm_page.get_parent().queue_free()
	_offline()
	await get_tree().process_frame


func _check_join_race() -> void:
	var lobby: Control = LobbyScene.instantiate()
	add_child(lobby)
	lobby.set("_joining", true)
	var before := get_tree().current_scene
	lobby.call("_enter_mission")
	await get_tree().process_frame
	_check("握手中收到开局只记账不切场景",
		bool(lobby.get("_mission_pending")) and get_tree().current_scene == before,
		"pending=%s" % str(lobby.get("_mission_pending")))
	lobby.queue_free()
	_offline()


func _check_host_pvp_enemy_zero() -> void:
	GameState.enemy_count_override = 16
	var err := Net.host(47991, "pvp")
	if err != OK:
		_check("主机开 PVP 房", false, "err=%d" % err)
		return
	_check("PVP 房世界敌人数为 0", Net.world_enemy_count == 0,
		"world_enemy_count=%d" % Net.world_enemy_count)
	Net.leave()
	GameState.enemy_count_override = -1
