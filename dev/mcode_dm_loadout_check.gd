extends Node

## 死斗手枪规则 / 小局部署物清场 自检（headless）：
##   1. 死亡竞赛部署台只保留任务页，枪械/装备/物资等分页隐藏；
##   2. 死亡竞赛走 _deploy() 会强制重置成只手枪（装备全靠局内拾取）；
##   3. main._clear_round_temp_objects() 真的清掉 DeployField 注册的部署物。
## 运行：godot --headless --path <repo> res://dev/mcode_dm_loadout_check.tscn

const DeployScreenScript := preload("res://scripts/ui/deploy_screen.gd")

var _total := 0
var _failed := 0


func _ok(cond: bool, label: String, detail: Variant = "") -> void:
	_total += 1
	if cond:
		print("DMLOADOUT: ok  %s" % label)
	else:
		_failed += 1
		printerr("DMLOADOUT: FAIL  %s | %s" % [label, str(detail)])


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.session_mode = "deathmatch"
	GameState.training_range = false
	GameState.map_id = "ruined"
	GameState.infinite_funds = true
	GameState.enemy_count_override = -1
	Net.leave()
	await get_tree().process_frame
	await _check_deploy_tabs()
	await _check_deploy_forces_pistol()
	await _check_main_clears_deploy_field()
	GameState.session_mode = "coop"
	GameState.enemy_count_override = -1
	print("DMLOADOUT: total=%d failed=%d" % [_total, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _check_deploy_tabs() -> void:
	var ds: CanvasLayer = DeployScreenScript.new()
	add_child(ds)
	ds.call("_build")
	await get_tree().process_frame
	var tabs: Dictionary = ds.get("_tab_buttons")
	_ok(tabs.size() == 6, "死亡竞赛部署台仍建出 6 个分页按钮", tabs.keys())
	for raw in ["weapons", "gear", "supplies", "purchase", "presets"]:
		var id := String(raw)
		var btn: Button = tabs.get(id) as Button
		_ok(btn != null and not btn.visible, "死亡竞赛部署台分页 %s 应隐藏" % id)
	var mission_btn: Button = tabs.get("mission") as Button
	_ok(mission_btn != null and mission_btn.visible, "死亡竞赛部署台任务页应可见")
	ds.queue_free()
	await get_tree().process_frame


func _check_deploy_forces_pistol() -> void:
	var ds: CanvasLayer = DeployScreenScript.new()
	add_child(ds)
	ds.call("_build")
	await get_tree().process_frame
	ds.set("_loadout_ids", {"large1": "ar15", "large2": "smg", "sidearm": "pistol"})
	ds.set("_magazines", {"large1": 2, "large2": 2, "sidearm": 2})
	ds.call("_sync_deployed_weapons")
	ds.call("_deploy")
	var ids: Array = GameState.deployed_weapon_ids.duplicate()
	_ok(ids == ["pistol"], "死亡竞赛 _deploy() 应强制重置为只手枪", ids)
	_ok(String(GameState.player_loadout.carrier_id) == "carrier_none",
		"死亡竞赛 _deploy() 应清空装具（无甲无胸挂）", GameState.player_loadout.carrier_id)
	_ok(GameState.inventory.is_empty(), "死亡竞赛 _deploy() 应清空背包", GameState.inventory.size())
	ds.queue_free()
	await get_tree().process_frame


func _check_main_clears_deploy_field() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	var main_node: Node = packed.instantiate()
	add_child(main_node)
	await get_tree().create_timer(0.5).timeout
	var dummy := Node.new()
	add_child(dummy)
	DeployField.register(dummy)
	_ok(DeployField.objects().size() >= 1, "部署物注册表先放入一件占位部署物")
	main_node.call("_clear_round_temp_objects")
	_ok(DeployField.objects().is_empty(), "main._clear_round_temp_objects() 应清空 DeployField 注册表",
		DeployField.objects().size())
	if is_instance_valid(dummy) and not dummy.is_queued_for_deletion():
		dummy.queue_free()
	main_node.queue_free()
	await get_tree().process_frame
