extends Node

## 本轮 UI 统一升级取证（图形窗口）：
##   大厅主页 / 大厅对局设置 / 死亡竞赛部署台（全部分页）/ 军需处装具区 / 结算面板。
## 运行：godot --path . --resolution 1280x720 res://dev/mcode_ui_shot.tscn

const OUT_DIR := "D:/MiniMax/游戏/_mcode_shots/"
const DeployScreenScript := preload("res://scripts/ui/deploy_screen.gd")
const TerminalDesktopScript := preload("res://scripts/ui/terminal/terminal_desktop.gd")
const RoundResultScript := preload("res://scripts/ui/round_result.gd")


func _ready() -> void:
	GameState.skip_save_load = true
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	await _shot_lobby()
	await _shot_deploy()
	await _shot_deploy_loadout()
	await _shot_supply()
	await _shot_round()
	print("UISHOT: done")
	get_tree().quit(0)


func _grab(file_name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := OUT_DIR + file_name
	print("UISHOT: %s %s" % [path, "ok" if img.save_png(path) == OK else "失败"])


func _shot_lobby() -> void:
	var lobby: Control = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().create_timer(0.9).timeout
	lobby.call("_show_page", "home")
	await get_tree().create_timer(0.45).timeout
	await _grab("ui_lobby_home.png")
	lobby.call("_show_page", "match")
	await get_tree().create_timer(0.45).timeout
	await _grab("ui_lobby_match.png")
	lobby.call("_show_page", "career")
	await get_tree().create_timer(0.45).timeout
	await _grab("ui_lobby_career.png")
	lobby.queue_free()
	await get_tree().process_frame


func _shot_deploy() -> void:
	GameState.session_mode = "deathmatch"
	GameState.training_range = false
	GameState.map_id = "ruined"
	GameState.infinite_funds = true
	GameState.enemy_count_override = -1
	Net.leave()
	var ds: CanvasLayer = DeployScreenScript.new()
	add_child(ds)
	ds.call("_build")
	await get_tree().create_timer(0.5).timeout
	ds.call("_set_tab", "weapons")
	await get_tree().create_timer(0.45).timeout
	await _grab("ui_deploy_dm_weapons.png")
	ds.call("_set_tab", "gear")
	ds.call("_set_subtab", "protection")
	await get_tree().create_timer(0.45).timeout
	await _grab("ui_deploy_dm_gear.png")
	ds.queue_free()
	await get_tree().process_frame


func _shot_deploy_loadout() -> void:
	# 塔科夫式配装台：仓库网格（实物枪/装具）→ 出战物品栏网格
	GameState.session_mode = "standard"
	GameState.economy_enabled = true
	GameState.infinite_funds = false
	GameState.credits = 50000
	GameState.training_range = false
	GameState.unlock_all = false
	GameState.abort_campaign_chapter()
	GameState.campaign.run_active = false
	Net.leave()
	GameState.profile.unlocked.append("gun_ak74")
	GameState.profile.unlocked.append("gear_helmet_t4")
	GameState.profile.unlocked.append("gear_carrier_assault")
	GameState.profile.unlocked.append("gear_rig_assault")
	GameState.owned_weapons.clear()
	GameState.owned_weapons.append("ak74")
	GameState.owned_weapons.append("ak74")
	GameState.owned_weapons.append("m24")
	GameState.owned_gear.clear()
	GameState.owned_gear.append("helmet_altyn")
	GameState.owned_gear.append("helmet_altyn")
	GameState.owned_gear.append("carrier_assault")
	GameState.owned_gear.append("rig_assault")
	# 物资样例也铺进仓库盘：投掷物 / 医疗 / 支援弹 / 手持道具 / 部署物。
	GameState.owned_throwables.clear()
	GameState.owned_throwables.append("grenade")
	GameState.owned_throwables.append("smoke")
	GameState.owned_medical.clear()
	GameState.owned_medical.append("medkit")
	GameState.owned_medical.append("bandage")
	GameState.owned_medical.append("hemostatic")
	GameState.owned_supports["marker_smoke"] = true
	GameState.owned_supports["marker_ir"] = true
	for pair: Array in [["equipment", "ballistic_shield"], ["deployable", "ap_mine"]]:
		var node: Dictionary = GameState.profile.unlock_node_for(String(pair[0]), String(pair[1]))
		if not node.is_empty() and not GameState.profile.unlocked.has(String(node["id"])):
			GameState.profile.unlocked.append(String(node["id"]))
		if not GameState.owned_gear.has(String(pair[1])):
			GameState.owned_gear.append(String(pair[1]))
	for raw in GameState.THROWABLE_IDS:
		GameState.deployed_throwables[String(raw)] = 0
	for raw in GameState.MEDICAL_IDS:
		GameState.deployed_medical[String(raw)] = 0
	GameState.support_carry_by_type.clear()
	GameState.equipped_equipment = ""
	GameState.carried_deployables.clear()
	GameState.carry_deployables = false
	GameState.equipped_deployable = ""
	GameState.set_carrier("carrier_assault")
	GameState.set_helmet("helmet_steel")
	GameState.set_rig("rig_assault")
	GameState.set_plate_material("composite")
	GameState.set_plate_level(1)
	GameState.player_loadout.set_plate_parts(["chest", "back"])
	GameState.sanitize_gear()
	var ds: CanvasLayer = DeployScreenScript.new()
	add_child(ds)
	ds._loadout_ids = {"large1": "ar15", "large2": "smg", "sidearm": "pistol"}
	ds._weapon_slot = "large1"
	ds.call("_sync_deployed_weapons")
	ds.call("_build")
	await get_tree().create_timer(0.5).timeout
	ds.call("_set_tab", "weapons")
	await get_tree().create_timer(0.6).timeout
	await _grab("ui_deploy_loadout.png")
	ds.queue_free()
	await get_tree().process_frame


func _shot_supply() -> void:
	var desktop := TerminalDesktopScript.new()
	add_child(desktop)
	await get_tree().process_frame
	desktop.call("open")
	await get_tree().create_timer(1.4).timeout
	desktop.open_app("supply")
	await get_tree().create_timer(0.5).timeout
	var body: Variant = desktop.get("_window_body")
	var app: Node = null
	if body is Node and (body as Node).get_child_count() > 0:
		app = (body as Node).get_child(0)
	var vp: SubViewport = desktop.get("_viewport") as SubViewport
	if app != null and vp != null:
		app.call("_set_category", "gear")
		await get_tree().create_timer(0.45).timeout
		await _grab_viewport(vp, "ui_supply_gear.png")
		app.call("_set_gear_filter", "plate")
		await get_tree().create_timer(0.4).timeout
		await _grab_viewport(vp, "ui_supply_gear_plate.png")
		app.call("_set_gear_filter", "helmet")
		await get_tree().create_timer(0.4).timeout
		await _grab_viewport(vp, "ui_supply_gear_helmet.png")
	else:
		print("UISHOT: 拿不到军需处 app 或 SubViewport")
	desktop.queue_free()
	await get_tree().process_frame


func _grab_viewport(vp: SubViewport, file_name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := vp.get_texture().get_image()
	var path := OUT_DIR + file_name
	print("UISHOT: %s %s" % [path, "ok" if img.save_png(path) == OK else "失败"])


func _shot_round() -> void:
	var panel: Control = RoundResultScript.new()
	add_child(panel)
	var payload := {
		"round_index": 2,
		"winner_id": 1,
		"winner_slot": 0,
		"winner_name": "房主",
		"team_wins": {"slot_0": 1, "slot_1": 1},
		"target_wins": 3,
		"scores": {
			1: {"kills": 7, "deaths": 3, "assists": 1, "damage": 812, "taken": 470},
			2: {"kills": 5, "deaths": 6, "assists": 0, "damage": 640, "taken": 720},
		},
		"deadline_unix_msec": int(Time.get_unix_time_from_system() * 1000.0) + 10000,
		"match_over": false,
	}
	panel.show_result(payload, "slot_0")
	await get_tree().create_timer(0.7).timeout
	await _grab("ui_round_result.png")
	panel.queue_free()
	await get_tree().process_frame
