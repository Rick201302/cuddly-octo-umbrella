extends Node3D

## 部署台 / 军火库携行网格探针：暗区式拖拽摆枪、投掷物、医疗，拖出收回回写 loadout /
## 部署字典；未摆下的物资拦部署并回滚库存；战役固定配装不走网格。

var _checks := 0
var _fails := 0
var _deploy_signals := 0


func _check(label: String, ok: bool, detail := "") -> void:
	_checks += 1
	if ok:
		print("DEPLOY_GRID: OK %s %s" % [label, detail])
	else:
		_fails += 1
		print("DEPLOY_GRID: FAIL %s %s" % [label, detail])


func _same(actual, expected: Array) -> bool:
	if actual == null or actual.size() != expected.size():
		return false
	for i in expected.size():
		if actual[i] != expected[i]:
			return false
	return true


func _on_deployed() -> void:
	_deploy_signals += 1


func _finish() -> void:
	print("DEPLOY_GRID: checks=%d fails=%d" % [_checks, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


## 从右下往左上找第一个能放下 key（按 rot 旋转后）的格子；跳过它当前所在的格子，保证是换位。
func _find_free_cell(view, key: String, rot: int) -> Vector2i:
	var model = view.model()
	var size: Vector2i = model.grid_size()
	var cur := Vector2i(-9, -9)
	var p: Dictionary = model.piece(key)
	if not p.is_empty():
		cur = p.get("cell", Vector2i(-9, -9))
	for y in range(size.y - 1, -1, -1):
		for x in range(size.x - 1, -1, -1):
			var cell := Vector2i(x, y)
			if cell == cur:
				continue
			if model.can_place(key, cell, rot, key):
				return cell
	return Vector2i(-1, -1)


func _ready() -> void:
	GameState.skip_save_load = true
	# 默认已改为非硬核（手点配装）；本套回归的是硬核模式下的携行网格。
	GameState.set_hardcore_mode(true)
	GameState.economy_enabled = true
	GameState.credits = 500000
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.owned_weapons.clear()
	GameState.owned_medical.clear()
	GameState.owned_throwables.clear()
	GameState.owned_gear.clear()
	GameState.profile.unlocked.clear()
	GameState.abort_campaign_chapter()
	GameState.campaign.completed.clear()
	GameState.campaign.active_chapter = ""
	GameState.campaign.run_active = false
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_slot_keys.clear()
	GameState.set_rig("rig_heavy")
	GameState.debug_unlock_everything()
	GameState.deployed_throwables = {"grenade": 2, "smoke": 1, "flash": 0, "impact": 0}
	GameState.deployed_medical = {"medkit": 1, "bandage": 2, "hemostatic": 0, "tourniquet": 0,
		"bloodbag": 0, "splint": 0, "painkiller": 0, "morphine": 0, "adrenaline": 0,
		"energy_drink": 0, "defibrillator": 0}
	GameState.inventory = {}

	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.deployed.connect(_on_deployed)
	ds._loadout_ids = {"large1": "ar15", "large2": "smg", "sidearm": "pistol"}
	ds.call("_sync_deployed_weapons")
	ds.call("_build")
	var tab_buttons: Dictionary = ds.get("_tab_buttons")
	var tab_gear_btn := tab_buttons.get("gear") as Button
	var tab_sup_btn := tab_buttons.get("supplies") as Button
	var tab_wep_btn := tab_buttons.get("weapons") as Button
	var tab_buy_btn := tab_buttons.get("purchase") as Button
	var tab_pre_btn := tab_buttons.get("presets") as Button
	_check("旧页签「装备」「物资」已隐藏", tab_gear_btn != null and not tab_gear_btn.visible and tab_sup_btn != null and not tab_sup_btn.visible)
	_check("武器/购买/配装页签仍可见", tab_wep_btn != null and tab_wep_btn.visible and tab_buy_btn != null and tab_buy_btn.visible and tab_pre_btn != null and tab_pre_btn.visible)
	ds.call("_set_tab", "supplies")
	ds.call("_set_subtab", "medical")
	var view = ds._grid_view
	_check("配置台补给页建出携行网格", view != null and is_instance_valid(view))
	if view == null or not is_instance_valid(view):
		_finish()
		return
	_check("连续切页（投掷→医疗）后组件挂在当前内容树里", view.is_inside_tree() and ds._content.is_ancestor_of(view), "parent=%s" % str(view.get_parent()))
	_check("网格尺寸跟随重型胸挂 10×7", view.grid_cell_size() == Vector2i(10, 7), str(view.grid_cell_size()))
	_check("武器页默认走双网格配装（仓库 + 出战盘）", ds._weapon_grid_open == true)
	var info := String(ds._grid_info_label.text)
	_check("信息行显示胸挂与投掷上限", info.contains("重型胸挂") and info.contains("投掷 3/"), info)
	var pk: Array = view.placed_keys()
	var want_keys := ["gun:large1:ar15", "gun:large2:smg", "gun:sidearm:pistol", "grenade", "smoke", "medkit", "bandage"]
	var miss: Array = []
	for k in want_keys:
		if not pk.has(k):
			miss.append(k)
	_check("三把枪 + 投掷物 + 医疗默认全部摆进网格", miss.is_empty() and pk.size() == want_keys.size(), "placed=%s" % str(pk))
	_check("默认无未摆下物资", view.unfit_keys().is_empty(), str(view.unfit_keys()))

	# (a) 手枪 2×1 换位
	var target_a := _find_free_cell(view, "gun:sidearm:pistol", 0)
	view.begin_drag("gun:sidearm:pistol")
	_check("按下手枪卡进入拖拽", view.is_dragging() and target_a.x >= 0, "target=%s" % str(target_a))
	var ok_a: bool = view.finish_drag_at(target_a)
	var p_a: Dictionary = view.piece("gun:sidearm:pistol")
	_check("手枪拖到新格落子", ok_a and p_a.get("cell", Vector2i(-1, -1)) == target_a and not view.is_dragging(), "%s -> %s" % [str(p_a.get("cell", null)), str(target_a)])
	_check("摆手枪后槽位仍是 pistol", String(ds._loadout_ids.get("sidearm", "")) == "pistol" and GameState.deployed_weapon_ids.has("pistol"), str(ds._loadout_ids))

	# (b) 换成 AW50 狙击枪（4×2），拖拽中旋转成 2×4 再落格
	ds._loadout_ids["large1"] = "m24"
	ds.call("_sync_deployed_weapons")
	ds.call("_rebuild_content")
	await get_tree().process_frame
	await get_tree().process_frame
	view = ds._grid_view
	_check("换 AW50 后网格重建仍可用（跨帧未被旧面板带走）", view != null and is_instance_valid(view) and view.is_inside_tree() and ds._content.is_ancestor_of(view), "parent=%s" % str(view.get_parent()) if view != null and is_instance_valid(view) else "invalid")
	if view == null or not is_instance_valid(view):
		_finish()
		return
	var m0: Dictionary = view.piece("gun:large1:m24")
	_check("AW50 以 4×2 上盘", not m0.is_empty() and int(m0.get("w", 0)) == 4 and int(m0.get("h", 0)) == 2, str(m0))
	view.begin_drag("gun:large1:m24")
	view.rotate_drag()
	var dims: Vector2i = view.drag_dims()
	_check("拖拽中旋转成 2×4", dims == Vector2i(2, 4), str(dims))
	var target_b := _find_free_cell(view, "gun:large1:m24", 1)
	var ok_b: bool = view.finish_drag_at(target_b)
	var p_b: Dictionary = view.piece("gun:large1:m24")
	_check("AW50 旋转后落进新格", ok_b and target_b.x >= 0 and p_b.get("cell", Vector2i(-1, -1)) == target_b and int(p_b.get("rot", 0)) == 1 and int(p_b.get("w", 0)) == 2 and int(p_b.get("h", 0)) == 4, "%s target=%s" % [str(p_b), str(target_b)])
	_check("摆枪后 _loadout_ids 与部署武器一致", String(ds._loadout_ids.get("large1", "")) == "m24" and String(ds._loadout_ids.get("large2", "")) == "smg" and _same(GameState.deployed_weapon_ids, ["m24", "smg", "pistol"]), str(GameState.deployed_weapon_ids))

	# (c) 手雷 1×1 换位
	var target_c := _find_free_cell(view, "grenade", 0)
	view.begin_drag("grenade")
	var ok_c: bool = view.finish_drag_at(target_c)
	var p_c: Dictionary = view.piece("grenade")
	_check("手雷拖到新格", ok_c and target_c.x >= 0 and p_c.get("cell", Vector2i(-1, -1)) == target_c, "%s -> %s" % [str(p_c.get("cell", null)), str(target_c)])
	_check("摆投掷物不改携带数量", int(GameState.deployed_throwables.get("grenade", 0)) == 2 and int(GameState.deployed_throwables.get("smoke", 0)) == 1, str(GameState.deployed_throwables))

	# (d) 急救包 3×1 换位
	var target_d := _find_free_cell(view, "medkit", 0)
	view.begin_drag("medkit")
	var ok_d: bool = view.finish_drag_at(target_d)
	var p_d: Dictionary = view.piece("medkit")
	_check("急救包拖到新格", ok_d and target_d.x >= 0 and p_d.get("cell", Vector2i(-1, -1)) == target_d, "%s -> %s" % [str(p_d.get("cell", null)), str(target_d)])
	_check("摆医疗不改携带数量", int(GameState.deployed_medical.get("medkit", 0)) == 1 and int(GameState.deployed_medical.get("bandage", 0)) == 2, str(GameState.deployed_medical))

	# (e) 非法落点：绷带拖进弹匣槽（类别不符）被拒，退回原位并给提示
	var b_before: Dictionary = view.piece("bandage")
	var bandage_cell: Vector2i = b_before.get("cell", Vector2i(-1, -1))
	view.begin_drag("bandage")
	var ok_e: bool = view.finish_drag_at(Vector2i(0, 0))
	var b_after: Dictionary = view.piece("bandage")
	_check("绷带拖进弹匣槽被拒（类别不符）", not ok_e and not view.is_dragging() and bandage_cell.x >= 0 and b_after.get("cell", Vector2i(-2, -2)) == bandage_cell, "before=%s after=%s" % [str(bandage_cell), str(b_after.get("cell", null))])
	_check("非法落点给出退回原位提示", String(ds._grid_notice).contains("放不下"), String(ds._grid_notice))

	# (f)(g)(h) 拖出网格 = 收回不携带，回写 loadout / 部署字典
	view.begin_drag("gun:large2:smg")
	var ok_f: bool = view.finish_drag_at(Vector2i(-1, -1))
	_check("SMG 拖出网格＝收回（清空 large2）", ok_f and String(ds._loadout_ids.get("large2", "x")) == "" and String(ds._loadout_ids.get("large1", "")) == "m24" and String(ds._loadout_ids.get("sidearm", "")) == "pistol", "notice=%s loadout=%s" % [String(ds._grid_notice), str(ds._loadout_ids)])
	_check("拖出后部署武器列表同步去掉 smg", not GameState.deployed_weapon_ids.has("smg") and _same(GameState.deployed_weapon_ids, ["m24", "pistol"]), str(GameState.deployed_weapon_ids))
	view.begin_drag("smoke")
	var ok_g: bool = view.finish_drag_at(Vector2i(-1, -1))
	_check("烟雾弹拖出网格＝不携带", ok_g and int(GameState.deployed_throwables.get("smoke", 9)) == 0 and int(GameState.deployed_throwables.get("grenade", 0)) == 2, str(GameState.deployed_throwables))
	view.begin_drag("medkit")
	var ok_h: bool = view.finish_drag_at(Vector2i(-1, -1))
	_check("急救包拖出网格＝不携带", ok_h and int(GameState.deployed_medical.get("medkit", 9)) == 0 and int(GameState.deployed_medical.get("bandage", 0)) == 2, str(GameState.deployed_medical))
	ds.call("_refresh")
	_check("_refresh 后网格仍与部署字典一致", ds._grid_view == view and not view.placed_keys().has("smoke") and not view.placed_keys().has("medkit") and view.unfit_keys().is_empty(), str(view.placed_keys()))

	# 成功部署：写入的武器 / 投掷物 / 医疗与网格拖拽结果一致
	var res1: bool = ds._deploy()
	_check("拖拽调整后部署成功并发出 deployed", res1 and _deploy_signals == 1 and ds.visible == false, "res=%s signals=%d err=%s" % [str(res1), _deploy_signals, String(ds._deploy_error)])
	_check("部署写入 AW50 + 手枪两把枪", _same(GameState.deployed_weapon_ids, ["m24", "pistol"]) and _same(ds._deployed_slots, ["large1", "sidearm"]) and _same(GameState.deployed_slot_keys, ["large1", "sidearm"]), "ids=%s slots=%s" % [str(GameState.deployed_weapon_ids), str(ds._deployed_slots)])
	_check("部署发下的投掷物 / 医疗与网格一致", GameState.item_count("grenade") == 2 and GameState.item_count("smoke") == 0 and GameState.item_count("medkit") == 0 and GameState.item_count("bandage") == 2, "grenade=%d smoke=%d medkit=%d bandage=%d" % [GameState.item_count("grenade"), GameState.item_count("smoke"), GameState.item_count("medkit"), GameState.item_count("bandage")])

	# 武器页固定走塔科夫式双网格：仓库盘 + 出战盘，枪位卡照样在盘上
	ds.call("_set_tab", "weapons")
	view = ds._grid_view
	_check("武器页默认双网格且枪位在盘", ds._weapon_grid_open == true and ds._weapon_list_scroll == null and view != null and is_instance_valid(view) and not view.piece("gun:large1:m24").is_empty() and not view.piece("gun:sidearm:pistol").is_empty() and view.piece("gun:large2:smg").is_empty(), "placed=%s" % str(view.placed_keys() if view != null else []))
	_check("仓库网格建出并列出实物枪", ds._stash_view != null and is_instance_valid(ds._stash_view) and ds._stash_view.is_inside_tree() and ds._stash_view.grid_cell_size() == Vector2i(8, 24) and ds._stash_view.placed_keys().size() >= 3, "stash=%s" % str(ds._stash_view.placed_keys() if ds._stash_view != null and is_instance_valid(ds._stash_view) else []))
	_check("网格挂在武器页内容树里（未重复挂载报错）", view != null and is_instance_valid(view) and view.is_inside_tree() and ds._weapon_page.is_ancestor_of(view), "parent=%s" % str(view.get_parent()) if view != null and is_instance_valid(view) else "invalid")
	await get_tree().process_frame
	await get_tree().process_frame
	_check("武器页网格跨帧仍存活且可继续拖拽", is_instance_valid(view) and view.is_inside_tree() and ds._weapon_page.is_ancestor_of(view), "valid=%s" % str(is_instance_valid(view)))
	if is_instance_valid(view):
		var w_target := _find_free_cell(view, "gun:sidearm:pistol", 0)
		view.begin_drag("gun:sidearm:pistol")
		var w_ok: bool = view.finish_drag_at(w_target)
		_check("武器页网格里拖手枪照样落格", w_ok and w_target.x >= 0 and view.piece("gun:sidearm:pistol").get("cell", Vector2i(-1, -1)) == w_target, str(view.piece("gun:sidearm:pistol")))
	_check("武器页网格常驻（无列表切换）", ds._weapon_grid_open == true and ds._weapon_list_scroll == null and ds._grid_view == view and is_instance_valid(view) and view.is_inside_tree())

	# 军火库模式共用同一套网格
	var ads: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	ads._armory_mode = true
	add_child(ads)
	ads._loadout_ids = {"large1": "ar15", "large2": "smg", "sidearm": "pistol"}
	ads.call("_sync_deployed_weapons")
	ads.call("_build")
	ads.call("_set_tab", "supplies")
	var aview = ads._grid_view
	_check("军火库模式同样建出携行网格", aview != null and is_instance_valid(aview) and ads._deploy_button != null and ads._deploy_button.text == "完成", "btn=%s" % (String(ads._deploy_button.text) if ads._deploy_button != null else "null"))
	var a_placed: Array = aview.placed_keys() if aview != null and is_instance_valid(aview) else []
	_check("军火库网格同样摆上三枪与物资", a_placed.has("gun:large1:ar15") and a_placed.has("gun:large2:smg") and a_placed.has("gun:sidearm:pistol") and a_placed.has("grenade") and a_placed.has("bandage"), str(a_placed))
	if aview != null and is_instance_valid(aview):
		var a_target := _find_free_cell(aview, "gun:sidearm:pistol", 0)
		aview.begin_drag("gun:sidearm:pistol")
		var a_ok: bool = aview.finish_drag_at(a_target)
		_check("军火库网格拖拽手枪照样落格", a_ok and aview.piece("gun:sidearm:pistol").get("cell", Vector2i(-1, -1)) == a_target and String(ads._loadout_ids.get("sidearm", "")) == "pistol", str(aview.piece("gun:sidearm:pistol")))
	ads.queue_free()

	# 未摆下拦截：无胸挂 6×5 摆不下两把狙击枪 + 七种医疗（弹匣槽又拒收医疗），库存回滚
	ds._loadout_ids = {"large1": "m24", "large2": "dmr", "sidearm": "pistol"}
	ds.call("_sync_deployed_weapons")
	GameState.set_rig("rig_none")
	GameState.deployed_throwables = {"grenade": 1, "smoke": 1, "flash": 0, "impact": 0}
	GameState.deployed_medical = {"medkit": 1, "bandage": 1, "hemostatic": 1, "tourniquet": 1,
		"bloodbag": 1, "splint": 1, "painkiller": 1, "morphine": 0, "adrenaline": 0,
		"energy_drink": 0, "defibrillator": 0}
	GameState.inventory = {}
	ds.call("_set_tab", "supplies")
	view = ds._grid_view
	_check("无胸挂网格为 6×5", view != null and is_instance_valid(view) and view.grid_cell_size() == Vector2i(6, 5), str(view.grid_cell_size()) if view != null else "null")
	if view == null or not is_instance_valid(view):
		_finish()
		return
	_check("切回补给页后网格重新挂进内容树", view.is_inside_tree() and ds._content.is_ancestor_of(view), "parent=%s" % str(view.get_parent()))
	await get_tree().process_frame
	await get_tree().process_frame
	_check("跨帧后补给页网格仍存活", is_instance_valid(view) and view.is_inside_tree() and ds._content.is_ancestor_of(view), "valid=%s" % str(is_instance_valid(view)))
	if view == null or not is_instance_valid(view):
		_finish()
		return
	var unfit: Array = view.unfit_keys()
	_check("无胸挂下部分医疗摆不下，进「未摆下」", unfit.size() >= 2 and (unfit.has("medkit") or unfit.has("splint")), str(unfit))
	var hint := String(ds._grid_hint_label.text)
	_check("提示行明示未摆下的物资名", hint.contains("未摆下") and (hint.contains("IFAK") or hint.contains("夹板")), hint)
	for raw_u in unfit:
		var ukey := String(raw_u)
		if not ukey.begins_with("gun:"):
			_check("未摆下的 %s 有托盘卡片可再拖" % ukey, view.card_for(ukey) != null and not view.card_for(ukey).is_empty(), str(view.card_for(ukey).get("cell", "无")) if view.card_for(ukey) != null else "null")
	var names_in_error: Array = []
	for raw_u in unfit:
		names_in_error.append(String(ds._grid_card_names.get(String(raw_u), "")))
	var sig_before: int = _deploy_signals
	var res_bad: bool = ds._deploy()
	var err := String(ds._deploy_error)
	var named := false
	for nm in names_in_error:
		if String(nm) != "" and err.contains(String(nm)):
			named = true
	_check("未摆下时部署被拦下并报背包放不下", not res_bad and _deploy_signals == sig_before and err.contains("背包放不下") and err.contains("请打开背包整理或收回物资库"), "err=%s" % err)
	_check("拦截提示点名网格里未摆下的物资", named, "names=%s" % str(names_in_error))
	_check("拦截后不写入本次配装、不发 deployed", _same(ds._deployed_slots, ["large1", "sidearm"]) and ds.visible == false, str(ds._deployed_slots))
	_check("拦截后库存回滚（烟雾弹 / 急救包 / 血袋 / 绷带未入账）", GameState.item_count("smoke") == 0 and GameState.item_count("medkit") == 0 and GameState.item_count("bloodbag") == 0 and GameState.item_count("bandage") == 0, "smoke=%d medkit=%d bloodbag=%d bandage=%d" % [GameState.item_count("smoke"), GameState.item_count("medkit"), GameState.item_count("bloodbag"), GameState.item_count("bandage")])

	# 恢复：把托盘里未摆下的医疗逐件拖出＝收回，未摆下清空后可正常部署
	var out_all := true
	for raw_u in unfit.duplicate():
		var ukey := String(raw_u)
		view.begin_drag(ukey)
		var ok_out: bool = view.finish_drag_at(Vector2i(-1, -1))
		out_all = out_all and ok_out
	view = ds._grid_view
	_check("托盘里未摆下的医疗逐件拖出＝收回", out_all and view != null and is_instance_valid(view) and view.unfit_keys().is_empty(), "unfit=%s" % str(view.unfit_keys() if view != null else []))
	_check("拖出后回写 deployed_medical（急救包 / 夹板 / 止血带归零，绷带保留）", int(GameState.deployed_medical.get("medkit", 9)) == 0 and int(GameState.deployed_medical.get("splint", 9)) == 0 and int(GameState.deployed_medical.get("tourniquet", 9)) == 0 and int(GameState.deployed_medical.get("bandage", 0)) == 1 and int(GameState.deployed_medical.get("hemostatic", 0)) == 1, str(GameState.deployed_medical))
	_check("收回未摆下物资不影响枪位（m24 / dmr / pistol 都在）", _same(GameState.deployed_weapon_ids, ["m24", "dmr", "pistol"]) and String(ds._loadout_ids.get("large2", "")) == "dmr", str(GameState.deployed_weapon_ids))

	# 再把已摆好的 DMG 枪位拖出网格：清空 large2 并同步部署武器
	view.begin_drag("gun:large2:dmr")
	var ok_gun_out: bool = view.finish_drag_at(Vector2i(-1, -1))
	_check("DMG 枪位拖出网格＝收回（清空 large2）", ok_gun_out and String(ds._loadout_ids.get("large2", "x")) == "" and String(ds._loadout_ids.get("large1", "")) == "m24" and _same(GameState.deployed_weapon_ids, ["m24", "pistol"]), "loadout=%s ids=%s" % [str(ds._loadout_ids), str(GameState.deployed_weapon_ids)])
	view = ds._grid_view
	_check("清空未摆下后网格全部合法", view != null and is_instance_valid(view) and view.unfit_keys().is_empty() and view.piece("gun:large2:dmr").is_empty(), str(view.unfit_keys() if view != null else []))
	var res2: bool = ds._deploy()
	_check("整理好网格后部署成功", res2 and _deploy_signals == 2 and _same(GameState.deployed_weapon_ids, ["m24", "pistol"]) and _same(ds._deployed_slots, ["large1", "sidearm"]), "res=%s signals=%d err=%s ids=%s" % [str(res2), _deploy_signals, String(ds._deploy_error), str(GameState.deployed_weapon_ids)])
	_check("第二次部署发下的物资与收回结果一致", GameState.item_count("smoke") == 1 and GameState.item_count("grenade") == 1 and GameState.item_count("medkit") == 0 and GameState.item_count("bandage") == 1 and GameState.item_count("hemostatic") == 1 and GameState.item_count("bloodbag") == 1 and GameState.item_count("splint") == 0, "smoke=%d grenade=%d medkit=%d bandage=%d hemostatic=%d bloodbag=%d splint=%d" % [GameState.item_count("smoke"), GameState.item_count("grenade"), GameState.item_count("medkit"), GameState.item_count("bandage"), GameState.item_count("hemostatic"), GameState.item_count("bloodbag"), GameState.item_count("splint")])

	# 战役：固定配装不走网格
	GameState.abort_campaign_chapter()
	GameState.campaign.completed.clear()
	var started: bool = GameState.start_campaign_chapter("01")
	_check("战役第 01 章开始", started and GameState.campaign_active())
	var cds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(cds)
	cds.deployed.connect(_on_deployed)
	var sig_c: int = _deploy_signals
	cds.setup(null)
	_check("战役部署台不建网格（固定配装界面）", cds._grid_view == null, "grid=%s" % str(cds._grid_view))
	_check("战役出击发固定配装（ar15 + 手枪）", _deploy_signals == sig_c + 1 and _same(GameState.deployed_weapon_ids, ["ar15", "pistol"]) and _same(cds._deployed_slots, ["large1", "sidearm"]), "ids=%s slots=%s sig=%d" % [str(GameState.deployed_weapon_ids), str(cds._deployed_slots), _deploy_signals - sig_c])
	_check("战役携带固定投掷物 / 医疗（烟雾弹×1、急救包×1、绷带×2）", int(GameState.deployed_throwables.get("smoke", 0)) == 1 and int(GameState.deployed_throwables.get("grenade", 9)) == 0 and int(GameState.deployed_medical.get("medkit", 0)) == 1 and int(GameState.deployed_medical.get("bandage", 0)) == 2 and GameState.item_count("smoke") == 1 and GameState.item_count("medkit") == 1 and GameState.item_count("bandage") == 2, "item smoke=%d medkit=%d bandage=%d" % [GameState.item_count("smoke"), GameState.item_count("medkit"), GameState.item_count("bandage")])
	var res_c2: bool = cds._deploy()
	_check("战役重复部署仍是固定配装", res_c2 and _deploy_signals == sig_c + 2 and _same(GameState.deployed_weapon_ids, ["ar15", "pistol"]) and _same(cds._deployed_slots, ["large1", "sidearm"]), "res=%s sig=%d" % [str(res_c2), _deploy_signals - sig_c])

	GameState.abort_campaign_chapter()
	_finish()
