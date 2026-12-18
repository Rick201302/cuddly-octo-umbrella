extends Node3D

## 配装菜单：搜索/筛选只影响显示、可逆密排整理、护具槽拖放门禁、物品检视与单/双击输入。
## 全程使用真实 InventoryGridView/DeployScreen，skip_save_load=true 不写玩家存档。

var _ok := 0
var _fail := 0


func _expect(label: String, cond: bool, detail: Variant = "") -> void:
	if cond:
		_ok += 1
	else:
		_fail += 1
		print("LOADOUT_MENU: FAIL %s (%s)" % [label, str(detail)])


func _visible_keys(view: Variant) -> Array:
	var out: Array = []
	for raw in view.placed_keys():
		out.append(String(raw))
	for raw in view.unfit_keys():
		if not out.has(String(raw)):
			out.append(String(raw))
	return out


func _card_category(card: Dictionary) -> String:
	var k := String(card.get("kind", ""))
	if k == "weapon":
		return "weapon"
	if k == "gear":
		return "gear"
	if k in ["throwable", "general", "consumable"]:
		return "supply"
	if k in ["equipment", "deployable"]:
		return "device"
	return ""


func _rect_of(card: Dictionary) -> Rect2i:
	var cell: Vector2i = card.get("cell", Vector2i.ZERO)
	var w := int(card.get("base_w", 1))
	var h := int(card.get("base_h", 1))
	if posmod(int(card.get("rot", 0)), 2) == 1:
		var t := w
		w = h
		h = t
	return Rect2i(cell, Vector2i(w, h))


func _cards_by_position(view: Variant) -> Array:
	var rows: Array = []
	for raw in view.placed_keys():
		var key := String(raw)
		var card: Dictionary = view.card_for(key)
		var rect := _rect_of(card)
		rows.append({"key": key, "card": card, "cell": rect.position, "area": rect.get_area(), "index": rect.position.y * 8 + rect.position.x})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if int(a["index"]) != int(b["index"]):
			return int(a["index"]) < int(b["index"])
		return String(a["key"]) < String(b["key"])
	)
	return rows


func _ready() -> void:
	GameState.skip_save_load = true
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
	if GameState.player_loadout.has_method("clear_plate_parts"):
		GameState.player_loadout.clear_plate_parts()
	GameState.profile.unlocked.append_array(["gear_rig_light", "gun_ak74", "gear_helmet_t4", "gear_rig_assault"])
	GameState.owned_gear.append("rig_light")
	_expect("购买两把 AK-74 实物", GameState.buy_weapon("ak74") and GameState.buy_weapon("ak74") and GameState.weapon_copies("ak74") == 2, str(GameState.owned_weapons))
	_expect("购买两件 Altyn 实物", GameState.buy_gear("helmet_altyn") and GameState.buy_gear("helmet_altyn") and GameState.gear_copies("helmet_altyn") == 2, str(GameState.owned_gear))
	_expect("购买突击胸挂以验证容器切换", GameState.buy_gear("rig_assault") and GameState.gear_available("rig_assault"), str(GameState.owned_gear))
	for tid in ["grenade"]:
		if not GameState.owned_throwables.has(tid):
			GameState.owned_throwables.append(tid)
	if not GameState.owned_medical.has("medkit"):
		GameState.owned_medical.append("medkit")
	GameState.owned_supports["marker_smoke"] = true
	for pair: Array in [["equipment", "ballistic_shield"], ["deployable", "ap_mine"]]:
		var node: Dictionary = GameState.profile.unlock_node_for(String(pair[0]), String(pair[1]))
		if not node.is_empty() and not GameState.profile.unlocked.has(String(node["id"])):
			GameState.profile.unlocked.append(String(node["id"]))
		if not GameState.owned_gear.has(String(pair[1])):
			GameState.owned_gear.append(String(pair[1]))

	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds._loadout_ids = {"large1": "", "large2": "", "sidearm": ""}
	ds.call("_sync_deployed_weapons")
	ds.call("_build")
	ds.call("_set_tab", "weapons")
	await get_tree().process_frame
	await get_tree().process_frame

	var stash: Variant = ds._stash_view
	var grid: Variant = ds._grid_view
	_expect("双盘和检视卡均建出", stash != null and is_instance_valid(stash) and grid != null and is_instance_valid(grid) and is_instance_valid(ds._inspect_name) and ds.find_child("ItemInspector", true, false) != null)
	if stash == null or grid == null or not is_instance_valid(stash):
		print("LOADOUT_MENU: 通过=%d 失败=%d" % [_ok, _fail])
		get_tree().quit(1)
		return
	_expect("初始选中提示可读", String(ds._inspect_meta.text).find("悬停或点选") >= 0, String(ds._inspect_meta.text))

	# ---- A. 搜索栏、五类筛选与库存摘要 ----
	var edit: LineEdit = ds._stash_search_edit as LineEdit
	var sort_btn: Button = ds.find_child("StashSortButton", true, false) as Button
	_expect("搜索框、整理按钮、五个筛选签均存在", edit != null and edit.is_inside_tree() and sort_btn != null and sort_btn.is_inside_tree() and ds._stash_filter_chip_refs.size() == 5, str(ds._stash_filter_chip_refs.keys()))
	var all_keys := _visible_keys(stash)
	_expect("仓库预备了多种物品", all_keys.has("stash:w:ar15:0") and all_keys.has("stash:w:ak74:0") and all_keys.has("stash:w:ak74:1") and all_keys.has("stash:g:helmet_altyn:0") and all_keys.has("stash:t:grenade:0"), str(all_keys))
	var total_cards := all_keys.size()
	var owned_weapons_before: Array = GameState.owned_weapons.duplicate()
	var owned_gear_before: Array = GameState.owned_gear.duplicate()
	var credits_before := int(GameState.credits)

	ds.call("_on_stash_query_changed", "  AK-74  ")
	var keys := _visible_keys(stash)
	var only_ak := keys.size() == 2
	for k: String in keys:
		if not k.begins_with("stash:w:ak74:"):
			only_ak = false
	_expect("搜索名称/型号带空白大小写且保留两把实物", only_ak and String(ds._stash_query) == "AK-74", keys)
	_expect("搜索隐藏其它武器", stash.card_for("stash:w:ar15:0").is_empty() and stash.card_for("stash:g:helmet_altyn:0").is_empty(), _visible_keys(stash))
	_expect("筛选摘要显示命中数与总数", String(ds._stash_info_label.text) == "显示 2 / %d 件" % total_cards, String(ds._stash_info_label.text))
	_expect("搜索不消耗持有或金钱", GameState.owned_weapons == owned_weapons_before and GameState.owned_gear == owned_gear_before and int(GameState.credits) == credits_before)

	ds.call("_on_stash_query_changed", "钛合金")
	keys = _visible_keys(stash)
	var only_altyn := keys.size() == 2
	for k: String in keys:
		if not k.begins_with("stash:g:helmet_altyn:"):
			only_altyn = false
	_expect("中文名称搜索命中两件 Altyn", only_altyn, keys)

	ds.call("_on_stash_query_changed", "5.56 ar15")
	keys = _visible_keys(stash)
	_expect("多个词可同时匹配口径和型号", keys.has("stash:w:ar15:0") and not keys.has("stash:w:ak74:0"), keys)

	ds.call("_on_stash_query_changed", "")
	_expect("清空查询恢复全部库存", _visible_keys(stash).size() == total_cards, _visible_keys(stash).size())
	for raw: Array in [["weapon", "weapon"], ["gear", "gear"], ["supply", "supply"], ["device", "device"]]:
		var fid := String(raw[0])
		var want_cat := String(raw[1])
		ds.call("_on_stash_filter_selected", fid)
		keys = _visible_keys(stash)
		var category_ok := keys.size() > 0
		for k: String in keys:
			var card: Dictionary = stash.card_for(k)
			if _card_category(card) != want_cat:
				category_ok = false
		_expect("筛选「%s」仅显示该类且不空" % fid, category_ok and String(ds._stash_filter) == fid, keys)
	ds.call("_on_stash_filter_selected", "supply")
	ds.call("_on_stash_query_changed", "grenade")
	keys = _visible_keys(stash)
	_expect("搜索与类别筛选可叠加", keys == ["stash:t:grenade:0"], keys)
	ds.call("_on_stash_query_changed", "")
	ds.call("_on_stash_filter_selected", "all")
	_expect("回到全部库存且标签恢复", _visible_keys(stash).size() == total_cards and String(ds._stash_filter) == "all")

	# ---- B. 一键整理：恢复完整列表、稳定排序、密排不重叠、不改变实际持有 ----
	var reverse_keys := _visible_keys(stash)
	reverse_keys.reverse()
	stash.model().repack(reverse_keys)
	stash.rebuild()
	ds.call("_sort_stash_board")
	_expect("整理清除搜索和类别筛选", String(ds._stash_query) == "" and String(ds._stash_filter) == "all" and edit.text == "", "%s/%s/%s" % [String(ds._stash_query), String(ds._stash_filter), edit.text])
	var sorted_keys := _visible_keys(stash)
	_expect("整理不丢物品且全部摆下", sorted_keys.size() == total_cards and stash.unfit_keys().is_empty(), "%d/%d/%s" % [sorted_keys.size(), total_cards, str(stash.unfit_keys())])
	_expect("整理后持有和余额未变", GameState.owned_weapons == owned_weapons_before and GameState.owned_gear == owned_gear_before and int(GameState.credits) == credits_before)
	var rows := _cards_by_position(stash)
	# placed_keys() 是按 key 字典序返回，不能拿它推断装箱先后或按左上角排座位。
	# 独立构造期望顺序，再验实际摆放：合法、无重叠、按期望顺序稳定复现。
	var prefix_rank := {"w": 0, "g": 1, "t": 2, "m": 3, "s": 4, "e": 5, "p": 6}
	var expected_order := sorted_keys.duplicate()
	expected_order.sort_custom(func(a: String, b: String) -> bool:
		var ca: Dictionary = stash.card_for(a)
		var cb: Dictionary = stash.card_for(b)
		var ra := int(prefix_rank.get(a.get_slice(":", 1).right(1), 9))
		var rb := int(prefix_rank.get(b.get_slice(":", 1).right(1), 9))
		if ra != rb:
			return ra < rb
		var aa := int(ca.get("base_w", 1)) * int(ca.get("base_h", 1))
		var ab := int(cb.get("base_w", 1)) * int(cb.get("base_h", 1))
		if aa != ab:
			return aa > ab
		var na := String(ca.get("name", a))
		var nb := String(cb.get("name", b))
		if na != nb:
			return na < nb
		return a < b
	)
	var compare_ok := expected_order.size() == total_cards and expected_order != reverse_keys
	for i in range(1, expected_order.size()):
		var ka := String(expected_order[i - 1])
		var kb := String(expected_order[i])
		if not bool(ds.call("_stash_key_before", ka, kb)):
			compare_ok = false
	_expect("整理比较器严格按类别、基础占格降序、名称和 key 稳定排序", compare_ok, str(expected_order))
	var geometry_ok := rows.size() == total_cards
	for raw in rows:
		var row: Dictionary = raw
		var key := String(row["key"])
		var card: Dictionary = row["card"]
		var rect := _rect_of(card)
		if rect.position.x < 0 or rect.position.y < 0 or rect.end.x > 8 or rect.end.y > 24 or bool(card.get("stashed", false)):
			geometry_ok = false
		for other_raw in rows:
			if String(other_raw["key"]) == key:
				continue
			if rect.intersects(_rect_of(other_raw["card"])):
				geometry_ok = false
	_expect("整理后全部实物摆进仓库且无重叠越界", geometry_ok, str(rows.map(func(r: Dictionary) -> String: return String(r["key"]))))
	var canonical := {}
	for raw in rows:
		var row: Dictionary = raw
		var key := String(row["key"])
		var card: Dictionary = row["card"]
		var rect := _rect_of(card)
		canonical[key] = [rect.position, int(card.get("rot", 0)), _card_category(card), _rect_of(card).get_area()]
	stash.model().repack(reverse_keys)
	stash.rebuild()
	ds.call("_sort_stash_board")
	var replay_ok: bool = _visible_keys(stash).size() == total_cards and stash.unfit_keys().is_empty()
	for raw_key in canonical.keys():
		var ckey := String(raw_key)
		var card: Dictionary = stash.card_for(ckey)
		var rect := _rect_of(card)
		if card.is_empty() or rect.position != (canonical[ckey][0] as Vector2i) or int(card.get("rot", 0)) != int(canonical[ckey][1]):
			replay_ok = false
	_expect("从打乱的摆法再整理逐格复原同一有序密排结果", replay_ok, str(canonical))
	var first_keys := _cards_by_position(stash).map(func(r: Dictionary) -> String: return String(r["key"]))
	_expect("整理后的实际摆位覆盖全部武器与各类物资", first_keys.size() == total_cards and stash.card_for("stash:w:ar15:0").get("cell", Vector2i(-1, -1)) != Vector2i(-1, -1) and stash.card_for("stash:t:grenade:0").get("cell", Vector2i(-1, -1)) != Vector2i(-1, -1) and stash.card_for("stash:p:ap_mine:0").get("cell", Vector2i(-1, -1)) != Vector2i(-1, -1), str(first_keys))

	# ---- C. 检视卡：悬停优先、离开回落选中、数值来自真实定义 ----
	var ak_def := WeaponDefs.by_id("ak74")
	ds.call("_on_grid_card_hovered", "stash:w:ak74:0")
	_expect("悬停武器显示名称和真实参数", String(ds._inspect_name.text) == ak_def.display_name and String(ds._inspect_meta.text).find(String(ak_def.caliber).replace("x", "×")) >= 0 and String(ds._inspect_meta.text).find("弹匣 %d 发" % ak_def.mag_size) >= 0 and String(ds._inspect_kind.text).begins_with("武器"), "%s | %s | %s" % [ds._inspect_name.text, ds._inspect_kind.text, ds._inspect_meta.text])
	ds.call("_on_grid_card_hovered", "stash:g:helmet_altyn:0")
	var helmet_def := Items.helmet_def("helmet_altyn")
	_expect("悬停头盔显示真实挡弹率/视野与说明", String(ds._inspect_name.text) == String(helmet_def.name) and String(ds._inspect_meta.text).find("挡弹率 %d%%" % int(round(float(helmet_def.block) * 100.0))) >= 0 and String(ds._inspect_meta.text).find("视野遮挡") >= 0 and String(ds._inspect_desc.text) == String(helmet_def.desc), "%s | %s | %s" % [ds._inspect_name.text, ds._inspect_meta.text, ds._inspect_desc.text])
	ds.call("_on_grid_card_hovered", "")
	_expect("移出物品后回落到未选中提示", String(ds._inspect_hovered) == "" and String(ds._inspect_name.text) == "未选中物品" and String(ds._inspect_kind.text) == "物品检视", "%s / %s / %s" % [String(ds._inspect_hovered), String(ds._inspect_name.text), String(ds._inspect_kind.text)])

	# ---- D. 真实卡片输入：单击只选中、释放不装备、双击才装备 ----
	var select_key := "stash:w:ar15:0"
	var select_card: Dictionary = stash.card_for(select_key)
	var before_loadout: Dictionary = ds._loadout_ids.duplicate(true)
	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.button_mask = MOUSE_BUTTON_MASK_LEFT
	stash._on_card_input(press, select_card)
	_expect("单击只选中并点亮检视，不改变配装", ds._inspect_selected == select_key and ds._loadout_ids == before_loadout and GameState.deployed_weapon_ids.is_empty() and String(ds._inspect_name.text) == WeaponDefs.by_id("ar15").display_name, "%s / %s / %s" % [ds._inspect_selected, str(ds._loadout_ids), str(GameState.deployed_weapon_ids)])
	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	stash._input(release)
	_expect("释放鼠标不触发装备，选中仍在", ds._loadout_ids == before_loadout and String(ds._inspect_selected) == select_key and ds._inspect_name.text == WeaponDefs.by_id("ar15").display_name and not stash.is_dragging(), "%s / %s" % [str(ds._loadout_ids), ds._inspect_selected])
	ds.call("_on_grid_card_hovered", "stash:g:helmet_altyn:0")
	ds.call("_on_grid_card_hovered", "")
	_expect("悬停离开后保留单击选中武器", String(ds._inspect_name.text) == WeaponDefs.by_id("ar15").display_name and ds._inspect_selected == select_key, "%s / %s" % [ds._inspect_name.text, ds._inspect_selected])
	var dbl := InputEventMouseButton.new()
	dbl.button_index = MOUSE_BUTTON_LEFT
	dbl.pressed = true
	dbl.double_click = true
	dbl.button_mask = MOUSE_BUTTON_MASK_LEFT
	stash._on_card_input(dbl, stash.card_for(select_key))
	await get_tree().process_frame
	await get_tree().process_frame
	stash = ds._stash_view
	grid = ds._grid_view
	_expect("双击仓库武器实际装备到空主武器槽", String(ds._loadout_ids.get("large1", "")) == "ar15" and not GameState.deployed_weapon_ids.is_empty() and not grid.piece("gun:large1:ar15").is_empty(), "%s / %s / %s" % [str(ds._loadout_ids), str(GameState.deployed_weapon_ids), str(grid.placed_keys())])
	_expect("双击装备后检视自动回落到所配武器", String(ds._inspect_name.text) == WeaponDefs.by_id("ar15").display_name and is_instance_valid(ds._inspect_name) and ds._inspect_name.is_inside_tree(), String(ds._inspect_name.text) if is_instance_valid(ds._inspect_name) else "freed")

	# ---- E. 护具槽：拖放部位门禁、正确着装、悬停检视、点击卸下 ----
	var start_helmet := String(GameState.player_loadout.helmet_id)
	var start_carrier := String(GameState.player_loadout.carrier_id)
	var carrier_btn: Button = ds._gear_slot_nodes["carrier"] as Button
	var helmet_btn: Button = ds._gear_slot_nodes["helmet"] as Button
	_expect("装备区是结构化三列六槽，空槽显示引导", carrier_btn != null and helmet_btn != null and carrier_btn.is_inside_tree() and carrier_btn.get_meta("gear_role") == "carrier" and helmet_btn.get_meta("gear_role") == "helmet" and String(helmet_btn.text).find("空 · 拖入装备") >= 0 and ds._gear_slot_nodes.size() == 6, str(ds._gear_slot_nodes.keys()))
	var wrong_ok: bool = ds.call("_on_stash_external_drop", "stash:g:helmet_altyn:0", 0, carrier_btn.get_global_rect().get_center())
	_expect("头盔拖到护甲槽被拒且原装备不变", not wrong_ok and String(GameState.player_loadout.helmet_id) == start_helmet and String(GameState.player_loadout.carrier_id) == start_carrier, "%s / %s / %s" % [str(wrong_ok), String(GameState.player_loadout.helmet_id), String(GameState.player_loadout.carrier_id)])
	_expect("错槽拖放给出可见反馈", String(ds._grid_notice).find("槽位不匹配") >= 0 and ds._grid_hint_label.visible and String(ds._grid_hint_label.text).find("槽位不匹配") >= 0, "%s | %s | %s" % [str(ds._grid_notice), str(ds._grid_hint_label.visible), ds._grid_hint_label.text])
	var helmet_pos := (ds._gear_slot_nodes["helmet"] as Button).get_global_rect().get_center()
	var fit_ok: bool = ds.call("_on_stash_external_drop", "stash:g:helmet_altyn:0", 0, helmet_pos)
	await get_tree().process_frame
	_expect("头盔拖到正确头盔槽实际穿上", fit_ok and String(GameState.player_loadout.helmet_id) == "helmet_altyn", str(GameState.player_loadout.helmet_id))
	var worn_btn: Button = ds._gear_slot_nodes["helmet"] as Button
	_expect("槽位显示所穿装备且可操作", worn_btn != null and is_instance_valid(worn_btn) and not worn_btn.disabled and String(worn_btn.text).find("Altyn") >= 0 and String(worn_btn.tooltip_text).find("点击槽位卸下") >= 0, "%s | %s" % [worn_btn.text, worn_btn.tooltip_text] if is_instance_valid(worn_btn) else "freed")
	ds.call("_on_gear_slot_hover", "helmet", "helmet_altyn", true)
	_expect("悬停装备槽检视头盔详细信息", String(ds._inspect_name.text) == String(helmet_def.name) and String(ds._inspect_meta.text).find("挡弹率 72%") >= 0 and String(ds._inspect_meta.text).find("视野遮挡") >= 0 and String(ds._inspect_desc.text).find("全罩") >= 0, "%s | %s | %s" % [ds._inspect_name.text, ds._inspect_meta.text, ds._inspect_desc.text])
	ds.call("_on_gear_slot_hover", "helmet", "helmet_altyn", false)
	_expect("离开装备槽清掉悬停但不丢面板", String(ds._inspect_hovered_gear_id) == "" and is_instance_valid(ds._inspect_name))
	worn_btn.pressed.emit()
	await get_tree().process_frame
	var empty_helmet_btn: Button = ds._gear_slot_nodes["helmet"] as Button
	_expect("点击已装备槽位真正卸下并改回空槽样式", String(GameState.player_loadout.helmet_id) == "helmet_none" and empty_helmet_btn != null and is_instance_valid(empty_helmet_btn) and empty_helmet_btn.disabled and String(empty_helmet_btn.text).find("空 · 拖入装备") >= 0, "%s | %s | disabled=%s" % [str(GameState.player_loadout.helmet_id), empty_helmet_btn.text if is_instance_valid(empty_helmet_btn) else "freed", str(empty_helmet_btn.disabled) if is_instance_valid(empty_helmet_btn) else "?"])

	# ---- F. 携带物资并切换胸挂，模型和 UI 应同步重建而保留随身物品 ----
	ds.call("_on_stash_card_activated", "stash:t:grenade:0")
	ds.call("_on_stash_card_activated", "stash:m:medkit:0")
	await get_tree().process_frame
	grid = ds._grid_view
	_expect("双击路径携带破片手雷和急救包", int(GameState.deployed_throwables.get("grenade", 0)) == 1 and grid.placed_keys().has("grenade") and int(GameState.deployed_medical.get("medkit", 0)) >= 1 and grid.placed_keys().has("medkit"), "%s / %s / %s" % [str(GameState.deployed_throwables), str(GameState.deployed_medical), str(grid.placed_keys())])
	var rig_btn: Button = ds._gear_slot_nodes["rig"] as Button
	_expect("当前胸挂槽显示轻型胸挂", rig_btn != null and String(GameState.player_loadout.rig_id) == "rig_light" and String(rig_btn.text).find("轻型胸挂") >= 0, "%s | %s" % [String(GameState.player_loadout.rig_id), rig_btn.text if is_instance_valid(rig_btn) else "freed"])
	var rig_pos := rig_btn.get_global_rect().get_center()
	var rig_ok: bool = ds.call("_on_stash_external_drop", "stash:g:rig_assault:0", 0, rig_pos)
	await get_tree().process_frame
	grid = ds._grid_view
	_expect("拖入突击胸挂替换轻型胸挂", rig_ok and String(GameState.player_loadout.rig_id) == "rig_assault" and String(ds._current_rig_id()) == "rig_assault", "%s / %s" % [str(rig_ok), String(GameState.player_loadout.rig_id)])
	_expect("胸挂切换后网格尺寸与状态标题同步", grid.model().grid_size() == Vector2i(9, 6) and grid.grid_cell_size() == Vector2i(9, 6) and String(ds._grid_info_label.text).find("胸挂：突击胸挂") >= 0, "%s | %s" % [str(grid.model().grid_size()), String(ds._grid_info_label.text)])
	var carried_kept := int(GameState.deployed_throwables.get("grenade", 0)) == 1 and int(GameState.deployed_medical.get("medkit", 0)) >= 1
	for carried_key: String in ["grenade", "medkit"]:
		var present: bool = grid.placed_keys().has(carried_key) or grid.unfit_keys().has(carried_key)
		if not present:
			carried_kept = false
	_expect("切换胸挂不丢已在格子里的随身物品", carried_kept and grid.unfit_keys().is_empty(), "%s / %s / %s" % [str(grid.placed_keys()), str(grid.unfit_keys()), str(GameState.deployed_medical)])
	var worn_rig_btn: Button = ds._gear_slot_nodes["rig"] as Button
	_expect("胸挂槽随切换显示新容器名", worn_rig_btn != null and is_instance_valid(worn_rig_btn) and String(worn_rig_btn.text).find("突击胸挂") >= 0, worn_rig_btn.text if is_instance_valid(worn_rig_btn) else "freed")

	# ---- G. 其它物品定义也能读出真实属性（不依赖界面占位文本） ----
	var rig_info: Dictionary = ds.call("_inspect_item", {"id": "rig_light", "kind": "gear"})
	var rig_def := Items.rig("rig_light")
	_expect("胸挂检视显示真实弹匣/投掷/医疗容量", String(rig_info.get("meta", "")).find("弹匣上限 %d" % int(rig_def.max_magazines)) >= 0 and String(rig_info.get("meta", "")).find("医疗上限 %d" % int(rig_def.max_medical)) >= 0 and String(rig_info.get("desc", "")) == String(rig_def.desc), str(rig_info))
	var plate_id := GameState.plate_gear_id("composite", 2)
	var plate_info: Dictionary = ds.call("_inspect_item", {"id": plate_id, "kind": "gear"})
	_expect("插板检视读实际挡弹与耐久公式", String(plate_info.get("meta", "")).find("挡弹率 %d%%" % int(round(Items.plate_block("composite", 2) * 100.0))) >= 0 and String(plate_info.get("meta", "")).find("单块耐久 %.0f" % Items.plate_max_hp("composite", 2)) >= 0, str(plate_info))
	var med_info: Dictionary = ds.call("_inspect_item", {"id": "medkit", "kind": "consumable"})
	var med_def := Items.consumable("medkit")
	_expect("医疗检视显示效果说明和重量", String(med_info.get("title", "")) == String(med_def.name) and String(med_info.get("meta", "")).find("重量 %.2f kg" % float(med_def.weight)) >= 0 and String(med_info.get("desc", "")) == String(med_def.desc), str(med_info))

	ds.queue_free()
	await get_tree().process_frame
	print("LOADOUT_MENU: 通过=%d 失败=%d" % [_ok, _fail])
	get_tree().quit(0 if _fail == 0 else 1)
