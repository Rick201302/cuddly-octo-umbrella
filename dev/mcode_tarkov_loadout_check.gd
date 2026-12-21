extends Node3D

## 塔科夫式实物库存自检（mcode）：武器/装具按实物份数买卖、仓库网格列出实物、
## 装备进/出出战盘、阵亡各掉一份、保险返还一份，且开局配发件不掉。

var _ok := 0
var _fail := 0
var _msgs: Array[String] = []
var _deployed := 0


func _expect(label: String, cond: bool, detail: Variant = "") -> void:
	if cond:
		_ok += 1
	else:
		_fail += 1
		var m := "%s（%s）" % [label, str(detail)]
		_msgs.append(m)
		print("TARKOV_B: FAIL " + m)


func _on_deployed() -> void:
	_deployed += 1


func _ready() -> void:
	GameState.skip_save_load = true
	# 本套回归硬核模式下的塔科夫式仓库/出战盘。
	GameState.set_hardcore_mode(true)
	GameState.economy_enabled = true
	GameState.infinite_funds = false
	GameState.credits = 500000
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.abort_campaign_chapter()
	GameState.campaign.completed.clear()
	GameState.campaign.active_chapter = ""
	GameState.campaign.run_active = false
	GameState.profile.unlocked.clear()
	GameState.owned_weapons.clear()
	GameState.owned_gear.clear()
	GameState.inventory = {}
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_slot_keys.clear()
	GameState.insurance_returns.clear()
	for raw in GameState.THROWABLE_IDS:
		GameState.deployed_throwables[String(raw)] = 0
	for raw in GameState.MEDICAL_IDS:
		GameState.deployed_medical[String(raw)] = 0
	GameState.support_carry_by_type.clear()
	GameState.equipped_equipment = ""
	GameState.carried_deployables.clear()
	GameState.carry_deployables = false
	GameState.equipped_deployable = ""
	GameState.player_loadout.set_carrier("carrier_none")
	GameState.player_loadout.set_helmet("helmet_none")
	GameState.player_loadout.set_mask("mask_none")
	GameState.player_loadout.set_headset("headset_none")
	GameState.player_loadout.set_rig("rig_light")
	GameState.player_loadout.clear_plate_parts() if GameState.player_loadout.has_method("clear_plate_parts") else null
	GameState.profile.unlocked.append("gear_rig_light")
	GameState.owned_gear.append("rig_light")

	# ---- 1. 实物份数：同款可重复买，开局枪/装具隐式各一份
	_expect("开局枪隐式一份", GameState.weapon_copies("ar15") == 1, GameState.weapon_copies("ar15"))
	_expect("开局装具隐式一份", GameState.gear_copies("carrier_light") == 1, GameState.gear_copies("carrier_light"))
	GameState.profile.unlocked.append("gun_ak74")
	var ak_price := int(GameState.weapon_price_of("ak74"))
	var before := int(GameState.credits)
	_expect("首次买 AK-74", GameState.buy_weapon("ak74"), GameState.credits)
	_expect("二次买同款 AK-74（实物制）", GameState.buy_weapon("ak74"), GameState.credits)
	_expect("AK-74 持有两把实物", GameState.weapon_copies("ak74") == 2 and GameState.owned_weapons.count("ak74") == 2,
		"%d/%s" % [GameState.weapon_copies("ak74"), str(GameState.owned_weapons)])
	_expect("两次购买各扣一次标价", before - int(GameState.credits) == ak_price * 2, before - int(GameState.credits))

	GameState.profile.unlocked.append("gear_helmet_t4")
	var helm_price := int(GameState.gear_price("helmet_altyn"))
	var gb := int(GameState.credits)
	_expect("首次买 Altyn", GameState.buy_gear("helmet_altyn"), GameState.credits)
	_expect("二次买同款 Altyn", GameState.buy_gear("helmet_altyn"), GameState.credits)
	_expect("Altyn 持有两件实物", GameState.gear_copies("helmet_altyn") == 2, GameState.gear_copies("helmet_altyn"))
	_expect("两次装具购买各扣一次标价", gb - int(GameState.credits) == helm_price * 2, gb - int(GameState.credits))

	# ---- 2. 仓库网格列出实物，拖进出战盘
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.deployed.connect(_on_deployed)
	ds._loadout_ids = {"large1": "", "large2": "", "sidearm": ""}
	ds.call("_sync_deployed_weapons")
	ds.call("_build")
	ds.call("_set_tab", "weapons")
	await get_tree().process_frame
	await get_tree().process_frame
	var stash = ds._stash_view
	expect_true(stash != null and is_instance_valid(stash) and stash.is_inside_tree(), "仓库网格已建出")
	if stash != null and is_instance_valid(stash):
		_expect("仓库网格 8×24 且按实物出卡", stash.grid_cell_size() == Vector2i(8, 24)
			and not stash.card_for("stash:w:ak74:0").is_empty()
			and not stash.card_for("stash:w:ak74:1").is_empty()
			and not stash.card_for("stash:w:ar15:0").is_empty(),
			str(stash.placed_keys()))
		_expect("仓库卡外部落点回调已接上", stash.external_drop_handler.is_valid(), str(stash.external_drop_handler))
		_expect("仓库按装具实物出卡（Altyn ×2）", not stash.card_for("stash:g:helmet_altyn:0").is_empty()
			and not stash.card_for("stash:g:helmet_altyn:1").is_empty(), str(stash.placed_keys()))

	ds._weapon_slot = "large1"
	var ok1: bool = ds.call("_equip_weapon_from_stash", "ak74", Vector2i(-1, -1))
	_expect("仓库拖 AK-74 到主武器 1", ok1 and String(ds._loadout_ids.get("large1", "")) == "ak74", str(ds._loadout_ids))
	ds._weapon_slot = "large2"
	var ok2: bool = ds.call("_equip_weapon_from_stash", "ak74", Vector2i(-1, -1))
	_expect("第二把 AK-74 拖到主武器 2", ok2 and String(ds._loadout_ids.get("large2", "")) == "ak74", str(ds._loadout_ids))
	_expect("部署武器列表含两把同款", GameState.deployed_weapon_ids.count("ak74") == 2, str(GameState.deployed_weapon_ids))
	ds._weapon_slot = "large1"
	ds.call("_equip_weapon_from_stash", "ak74", Vector2i(-1, -1))
	_expect("没有第三把实物时拖第三把被拒", String(ds._loadout_ids.get("large1", "")) == "ak74"
		and String(ds._loadout_ids.get("large2", "")) == "ak74" and String(ds._loadout_ids.get("sidearm", "")) == "",
		str(ds._loadout_ids))
	stash = ds._stash_view
	if stash != null and is_instance_valid(stash):
		_expect("两把 AK-74 都进配装后仓库不再显示 ak74", stash.card_for("stash:w:ak74:0").is_empty(), str(stash.placed_keys()))

	# 枪从出战网格拖出＝回仓库
	var grid = ds._grid_view
	_expect("出战盘里有两把 AK-74 枪卡", grid != null and is_instance_valid(grid)
		and not grid.piece("gun:large1:ak74").is_empty() and not grid.piece("gun:large2:ak74").is_empty(),
		str(grid.placed_keys()) if grid != null and is_instance_valid(grid) else "null")
	if grid != null and is_instance_valid(grid):
		grid.begin_drag("gun:large2:ak74")
		grid.finish_drag_at(Vector2i(-1, -1))
		_expect("拖出 AK-74 清空主武器 2", String(ds._loadout_ids.get("large2", "x")) == ""
			and String(ds._loadout_ids.get("large1", "")) == "ak74", str(ds._loadout_ids))
	stash = ds._stash_view
	if stash != null and is_instance_valid(stash):
		_expect("拖出的 AK-74 回到仓库网格", not stash.card_for("stash:w:ak74:0").is_empty(), str(stash.placed_keys()))

	# 装具拖进出战盘＝穿上，仓库隐藏一份
	var gok: bool = ds.call("_equip_gear_from_stash", "helmet_altyn")
	_expect("仓库拖 Altyn 到出战盘＝装备", gok and String(GameState.player_loadout.helmet_id) == "helmet_altyn",
		GameState.player_loadout.helmet_id)
	stash = ds._stash_view
	if stash != null and is_instance_valid(stash):
		_expect("穿上一件 Altyn 后仓库只剩一件", not stash.card_for("stash:g:helmet_altyn:0").is_empty()
			and stash.card_for("stash:g:helmet_altyn:1").is_empty(), str(stash.placed_keys()))

	# ---- 2b. 投掷物 / 医疗 / 支援弹 / 手持道具 / 部署物也进仓库盘与出战网格
	if not GameState.owned_throwables.has("grenade"):
		GameState.owned_throwables.append("grenade")
	if not GameState.owned_medical.has("medkit"):
		GameState.owned_medical.append("medkit")
	GameState.owned_supports["marker_smoke"] = true
	for pair: Array in [["equipment", "ballistic_shield"], ["deployable", "ap_mine"]]:
		var node: Dictionary = GameState.profile.unlock_node_for(String(pair[0]), String(pair[1]))
		if not node.is_empty() and not GameState.profile.unlocked.has(String(node["id"])):
			GameState.profile.unlocked.append(String(node["id"]))
		if not GameState.owned_gear.has(String(pair[1])):
			GameState.owned_gear.append(String(pair[1]))
	ds.call("_refresh_all_grids")
	stash = ds._stash_view
	_expect("仓库盘列出投掷物 / 医疗 / 支援弹 / 道具 / 部署物",
		not stash.card_for("stash:t:grenade:0").is_empty()
		and not stash.card_for("stash:m:medkit:0").is_empty()
		and not stash.card_for("stash:s:marker_smoke:0").is_empty()
		and not stash.card_for("stash:e:ballistic_shield:0").is_empty()
		and not stash.card_for("stash:p:ap_mine:0").is_empty(),
		str(stash.placed_keys()))
	var t_ok: bool = ds.call("_carry_throwable_from_stash", "grenade", Vector2i(-1, -1))
	_expect("仓库拖手雷＝携带 +1 并进网格", t_ok and int(GameState.deployed_throwables.get("grenade", 0)) == 1
		and not grid.piece("grenade").is_empty(), "%s / %s" % [str(GameState.deployed_throwables), str(grid.placed_keys())])
	var m_ok: bool = ds.call("_carry_medical_from_stash", "medkit", Vector2i(-1, -1))
	_expect("仓库拖急救包＝携带 +1 并进网格", m_ok and int(GameState.deployed_medical.get("medkit", 0)) == 1
		and not grid.piece("medkit").is_empty(), "%s / %s" % [str(GameState.deployed_medical), str(grid.placed_keys())])
	var s_ok: bool = ds.call("_carry_support_from_stash", "marker_smoke", Vector2i(-1, -1))
	_expect("仓库拖支援弹＝携带 +1 并进网格", s_ok and GameState.support_carry_count("marker_smoke") == 1
		and not grid.piece("supp:marker_smoke").is_empty(), "%s / %s" % [str(GameState.support_carry_count("marker_smoke")), str(grid.placed_keys())])
	var e_ok: bool = ds.call("_equip_equipment_from_stash", "ballistic_shield", Vector2i(-1, -1))
	_expect("仓库拖手持道具＝装备并进网格", e_ok and String(GameState.equipped_equipment) == "ballistic_shield"
		and not grid.piece("equip:ballistic_shield").is_empty(), "%s / %s" % [String(GameState.equipped_equipment), str(grid.placed_keys())])
	var p_ok: bool = ds.call("_carry_deployable_from_stash", "ap_mine", Vector2i(-1, -1))
	_expect("仓库拖部署物＝携带并进网格", p_ok and GameState.carried_deployables.has("ap_mine")
		and not grid.piece("dep:ap_mine").is_empty(), "%s / %s" % [str(GameState.carried_deployables), str(grid.placed_keys())])
	grid.begin_drag("supp:marker_smoke")
	grid.finish_drag_at(Vector2i(-1, -1))
	_expect("拖出支援弹＝取消携带", GameState.support_carry_count("marker_smoke") == 0, GameState.support_carry_count("marker_smoke"))
	grid.begin_drag("equip:ballistic_shield")
	grid.finish_drag_at(Vector2i(-1, -1))
	_expect("拖出手持道具＝卸下", String(GameState.equipped_equipment) == "", String(GameState.equipped_equipment))
	grid.begin_drag("dep:ap_mine")
	grid.finish_drag_at(Vector2i(-1, -1))
	_expect("拖出部署物＝取消携带", not GameState.carried_deployables.has("ap_mine"), str(GameState.carried_deployables))

	# ---- 3. 阵亡掉落：带进场的非开局武器/所穿非开局装具各掉一份，开局件不掉
	ds._loadout_ids = {"large1": "ar15", "large2": "ak74", "sidearm": "pistol"}
	ds.call("_sync_deployed_weapons")
	GameState.deployed_weapon_ids.assign(["ar15", "ak74", "pistol"])
	var lost: Array = GameState._lose_run_equipment()
	_expect("阵亡掉一把 AK-74（还剩一把实物）", GameState.weapon_copies("ak74") == 1 and GameState.owned_weapons.count("ak74") == 1,
		"%d/%s" % [GameState.weapon_copies("ak74"), str(GameState.owned_weapons)])
	_expect("开局枪不掉", GameState.weapon_copies("ar15") == 1 and GameState.weapon_copies("pistol") == 1,
		"%d/%d" % [GameState.weapon_copies("ar15"), GameState.weapon_copies("pistol")])
	_expect("阵亡掉一件所穿 Altyn（2→1）", GameState.gear_copies("helmet_altyn") == 1, GameState.gear_copies("helmet_altyn"))
	_expect("还有一件同款实物时头盔仍可穿", String(GameState.player_loadout.helmet_id) == "helmet_altyn", GameState.player_loadout.helmet_id)
	_expect("阵亡返还列表记录掉落物", lost.has("ak74") and lost.has("helmet_altyn"), str(lost))
	_expect("开局装具不掉", GameState.gear_copies("carrier_light") == 1, GameState.gear_copies("carrier_light"))

	# ---- 4. 保险返还：按实物补回一份
	GameState.insurance_returns.append({"due_in": 1, "items": [
		{"id": "ak74", "kind": "weapon"}, {"id": "helmet_altyn", "kind": "gear"}]})
	var returned: int = GameState.insurance_tick_returns()
	_expect("保险到期返还两件", returned == 2, returned)
	_expect("返还武器实物份数 +1（1→2）", GameState.weapon_copies("ak74") == 2, GameState.weapon_copies("ak74"))
	_expect("返还装具实物份数 +1（1→2）", GameState.gear_copies("helmet_altyn") == 2, GameState.gear_copies("helmet_altyn"))

	ds.queue_free()
	await get_tree().process_frame
	print("TARKOV_B: 断言 %d 个，通过 %d 个，失败 %d 个" % [_ok + _fail, _ok, _fail])
	if _fail == 0:
		print("TARKOV_B: ALL PASS")
	else:
		for m in _msgs:
			print("TARKOV_B: FAILED -> " + m)
	get_tree().quit(1 if _fail > 0 else 0)


func expect_true(cond: bool, label: String) -> void:
	_expect(label, cond, "")
