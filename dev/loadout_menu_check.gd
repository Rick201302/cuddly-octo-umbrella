extends Node3D

const InventoryModelScript := preload("res://scripts/game/inventory_model.gd")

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


func _drag_pointer(view: Variant, cell: Vector2i, grab: Vector2) -> Vector2:
	var rect: Rect2 = view._grid_global_rect()
	var size_cells: Vector2i = view.grid_cell_size()
	if rect.size.x <= 0.0 or rect.size.y <= 0.0:
		return Vector2.ZERO
	var scale := rect.size.x / (float(size_cells.x) * float(view.cell_size))
	return rect.position + (Vector2(cell) * float(view.cell_size) + grab) * scale


func _ready() -> void:
	GameState.skip_save_load = true
	# 默认已改为非硬核（手点配装）；本套回归的是塔科夫式网格配装。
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

	# ---- H. 拖拽升级：浮框不被滚动裁切、预览在卡片上层、精确抓取/旋转、原子换位与跨盘拒收回弹 ----
	await get_tree().process_frame
	stash = ds._stash_view
	grid = ds._grid_view
	var overlay: Control = ds._grid_drag_overlay
	_expect("双盘拖拽浮框挂全场景顶层而非滚动裁切区", overlay != null and is_instance_valid(overlay) and stash._ghost.get_parent() == overlay and grid._ghost.get_parent() == overlay and overlay.z_index == 0, str(stash._ghost.get_parent()))
	_expect("双盘放置预览层均在卡片上方且不拦截鼠标", stash._preview_layer.get_parent() == stash._grid and grid._preview_layer.get_parent() == grid._grid and stash._preview_layer.get_index() == stash._grid.get_child_count() - 1 and grid._preview_layer.get_index() == grid._grid.get_child_count() - 1 and stash._preview_layer.mouse_filter == Control.MOUSE_FILTER_IGNORE)
	var one_by_one: Array = []
	for raw in stash.placed_keys():
		var k := String(raw)
		var card: Dictionary = stash.card_for(k)
		if int(card.get("base_w", 1)) == 1 and int(card.get("base_h", 1)) == 1 and int(card.get("rot", 0)) == 0:
			one_by_one.append(k)
	_expect("仓库具备两件单格物品验证同盘换位", one_by_one.size() >= 2, str(one_by_one))
	var swap_a := String(one_by_one[0])
	var swap_b := String(one_by_one[1])
	var a_cell: Vector2i = stash.piece(swap_a).get("cell", Vector2i.ZERO)
	var b_cell: Vector2i = stash.piece(swap_b).get("cell", Vector2i.ZERO)
	var inventory_before_swap: Array = GameState.owned_weapons.duplicate()
	var gear_before_swap: Array = GameState.owned_gear.duplicate()
	var a_node: Control = stash.card_node(swap_a)
	stash._press_key = swap_a
	stash._press_pos = a_node.position + Vector2(7, 5)
	stash.begin_drag(swap_a)
	var drag_info: Dictionary = stash.active_drag_info()
	_expect("从按压处抓起：记录真实抓取偏移而非强行圆心", Vector2(drag_info.get("grab", Vector2.ZERO)).is_equal_approx(Vector2(7, 5)) and stash.is_dragging() and String(drag_info.get("key", "")) == swap_a, str(drag_info))
	_expect("拖动时浮框显示且已移出原滚动父子链", stash._ghost.visible and stash._ghost.get_parent() == overlay)
	var swapped: bool = stash.finish_drag_at(b_cell)
	_expect("同盘落在一件占位物上原子互换位置", swapped and stash.piece(swap_a).get("cell", Vector2i(-1, -1)) == b_cell and stash.piece(swap_b).get("cell", Vector2i(-1, -1)) == a_cell and not stash.is_dragging(), "swapped=%s dragging=%s key=%s a=%s b=%s cells=%s/%s notice=%s" % [str(swapped), str(stash.is_dragging()), String(stash.drag_key()), swap_a, swap_b, str(a_cell), str(b_cell), String(stash._last_feedback)])

	# 旋转换位边界：扩大后的新占地不能与换到旧位的邻物重叠；能错开时旋转互换完整保留两件物品。
	var edge_model = InventoryModelScript.new()
	edge_model.set_extras([{"key": "edge_a", "id": "edge_a", "kind": "weapon", "base_w": 2, "base_h": 1}, {"key": "edge_b", "id": "edge_b", "kind": "general", "base_w": 1, "base_h": 1}])
	edge_model.reconcile("rig_assault")
	edge_model._pieces.clear()
	edge_model._stash.clear()
	_expect("旋转换位模型摆入横向武器与脚下邻物", edge_model.place("edge_a", Vector2i(1, 2), 0) and edge_model.place("edge_b", Vector2i(1, 3), 0), "%s / %s" % [str(edge_model.piece("edge_a")), str(edge_model.piece("edge_b"))])
	var before_edge: Dictionary = edge_model._pieces.duplicate(true)
	var bad_rot: Dictionary = edge_model.move_or_swap("edge_a", Vector2i(1, 2), 1)
	_expect("原地旋转会压到邻物时拒绝且两件占位、旋转全部不变", not bool(bad_rot.get("ok", true)) and String(bad_rot.get("reason", "")) == "swap_no_fit" and edge_model._pieces == before_edge, "%s / %s" % [str(bad_rot), str(edge_model.piece("edge_a"))])
	_expect("邻物移到旋转后右侧不重叠的占位", edge_model.place("edge_b", Vector2i(5, 2), 0), str(edge_model.piece("edge_b")))
	var good_rot: Dictionary = edge_model.move_or_swap("edge_a", Vector2i(5, 2), 1)
	_expect("旋转换位错开后互换成功：武器 1×2 落目标、邻物回旧位", bool(good_rot.get("ok", false)) and bool(good_rot.get("swapped", false)) and String(good_rot.get("swapped_key", "")) == "edge_b" and edge_model.piece("edge_a").get("cell", Vector2i(-1, -1)) == Vector2i(5, 2) and int(edge_model.piece("edge_a").get("rot", -1)) == 1 and int(edge_model.piece("edge_a").get("w", 0)) == 1 and int(edge_model.piece("edge_a").get("h", 0)) == 2 and edge_model.piece("edge_b").get("cell", Vector2i(-1, -1)) == Vector2i(1, 2), "%s / %s / %s" % [str(good_rot), str(edge_model.piece("edge_a")), str(edge_model.piece("edge_b"))])
	_expect("交换仅移动卡片不改变实物持有", GameState.owned_weapons == inventory_before_swap and GameState.owned_gear == gear_before_swap)
	_expect("拖放结束浮框隐藏", not stash._ghost.visible)

	var gun_key := "stash:w:ak74:0"
	_expect("仓库中有未装备的 AK-74 可用于跨盘验证", stash.card_for(gun_key).size() > 0, str(stash.placed_keys()))
	stash.begin_drag(gun_key)
	if stash.drag_rot() == 0:
		stash.rotate_drag()
	var rot: int = stash.drag_rot()
	var info2: Dictionary = stash.active_drag_info()
	var dims: Vector2i = info2.get("dims", Vector2i.ZERO)
	var grab: Vector2 = info2.get("grab", Vector2.ZERO)
	var expected_slot: String = ds._stash_weapon_slot("ak74")
	var target_ok := Vector2i(-1, -1)
	var target_bad := Vector2i(-1, -1)
	for gy in grid.model().grid_size().y:
		for gx in grid.model().grid_size().x:
			var q := Vector2i(gx, gy)
			if bool(ds._stash_drop_plan(gun_key, rot, q).get("ok", false)):
				if target_ok.x < 0:
					target_ok = q
			elif target_bad.x < 0:
				target_bad = q
	_expect("旋转后的武器有可落格也有会拒收的隔断格", target_ok.x >= 0 and target_bad.x >= 0 and dims.x != dims.y, "%s %s %s" % [str(target_ok), str(target_bad), str(dims)])
	var ptr_ok := _drag_pointer(grid, target_ok, grab)
	var ptr_bad := _drag_pointer(grid, target_bad, grab)
	var prev_ok: Dictionary = ds._drag_preview_for(grid, false, ptr_ok)
	var prev_bad: Dictionary = ds._drag_preview_for(grid, false, ptr_bad)
	_expect("跨盘绿色预览复用实际抓取偏移和旋转尺寸", bool(prev_ok.get("active", false)) and bool(prev_ok.get("ok", false)) and bool(prev_ok.get("external", false)) and Vector2i(prev_ok.get("cell", Vector2i(-1, -1))) == target_ok and Vector2i(prev_ok.get("dims", Vector2i.ZERO)) == dims, str(prev_ok))
	_expect("跨盘非法隔断显示红框而不是假可放", bool(prev_bad.get("active", false)) and not bool(prev_bad.get("ok", true)) and Vector2i(prev_bad.get("cell", Vector2i(-1, -1))) == target_bad, str(prev_bad))
	var credits_before_cross := int(GameState.credits)
	var equipped_ok: bool = stash.finish_drag_at(Vector2i(-1, -1), ptr_ok)
	_expect("武器按松手指针精确落在预览格且保持旋转", equipped_ok and String(ds._loadout_ids.get(expected_slot, "")) == "ak74" and not grid.piece("gun:%s:ak74" % expected_slot).is_empty() and grid.piece("gun:%s:ak74" % expected_slot).get("cell", Vector2i(-1, -1)) == target_ok and posmod(int(grid.piece("gun:%s:ak74" % expected_slot).get("rot", 0)), 2) == rot, "%s / %s / %s / rot=%d dims=%s" % [str(equipped_ok), str(ds._loadout_ids), str(grid.piece("gun:%s:ak74" % expected_slot)), rot, str(dims)])
	_expect("跨盘装备不消费实物、不扣款", int(GameState.credits) == credits_before_cross and GameState.weapon_copies("ak74") == 2 and not grid.piece("gun:%s:ak74" % expected_slot).is_empty(), "%d / %d" % [int(GameState.credits), GameState.weapon_copies("ak74")])
	await get_tree().process_frame
	stash = ds._stash_view
	grid = ds._grid_view
	var gun_in_grid := "gun:%s:ak74" % expected_slot
	var gun_cell_in_grid: Vector2i = grid.piece(gun_in_grid).get("cell", Vector2i.ZERO)
	grid.begin_drag(gun_in_grid)
	var back_rot: int = grid.drag_rot()
	var back_target := Vector2i(-1, -1)
	for sy in stash.model().grid_size().y:
		for sx in stash.model().grid_size().x:
			if back_target.x < 0 and bool(ds._return_to_stash_plan(gun_in_grid, back_rot, Vector2i(sx, sy)).get("ok", false)):
				back_target = Vector2i(sx, sy)
	_expect("出战武器可找到回仓的合法空位", back_target.x >= 0, str(back_rot))
	var gun_stash_ptr := _drag_pointer(stash, back_target, grid.active_drag_info().get("grab", Vector2.ZERO))
	var prev_back: Dictionary = ds._drag_preview_for(stash, true, gun_stash_ptr)
	_expect("仓库对拖入的武器显示同款绿色预览", bool(prev_back.get("active", false)) and bool(prev_back.get("ok", false)) and Vector2i(prev_back.get("cell", Vector2i(-1, -1))) == back_target, str(prev_back))
	var owned_before_back: Array = GameState.owned_weapons.duplicate()
	var back_ok: bool = grid.finish_drag_at(Vector2i(-1, -1), gun_stash_ptr)
	await get_tree().process_frame
	stash = ds._stash_view
	grid = ds._grid_view
	var back_key := ""
	for raw in stash.placed_keys():
		if String(raw).begins_with("stash:w:ak74:") and String(raw) != "stash:w:ak74:0":
			back_key = String(raw)
	_expect("把出战武器拖回仓库：槽位清空、实物保留且落在指定格并保留旋转", back_ok and String(ds._loadout_ids.get(expected_slot, "")) == "" and grid.piece(gun_in_grid).is_empty() and GameState.owned_weapons == owned_before_back and back_key != "" and stash.piece(back_key).get("cell", Vector2i(-1, -1)) == back_target and posmod(int(stash.piece(back_key).get("rot", 0)), 2) == back_rot, "%s / %s / key=%s / %s" % [str(back_ok), str(ds._loadout_ids), back_key, str(stash.piece(back_key))])
	_expect("出战盘未丢未携行的旧位置被清理", not grid.is_dragging() and not grid._ghost.visible and not stash.is_dragging() and not stash._ghost.visible)

	# 出战盘 → 仓库被占格拒收：必须退回原位，仍算携带，不能从两盘同时消失。
	if grid.piece("grenade").is_empty():
		# 若本机布局使破片未在盘上，先按生产入口携带一次。
		ds._on_stash_card_activated("stash:t:grenade:0")
		await get_tree().process_frame
		grid = ds._grid_view
		stash = ds._stash_view
	var grenade_cell: Vector2i = grid.piece("grenade").get("cell", Vector2i(-1, -1))
	var carried_t := int(GameState.deployed_throwables.get("grenade", 0))
	var blocker_cell := Vector2i(-1, -1)
	for raw in stash.placed_keys():
		var kk := String(raw)
		if not kk.begins_with("stash:t:grenade:"):
			blocker_cell = stash.piece(kk).get("cell", Vector2i(-1, -1))
			break
	var blocker_store_key := ""
	for raw in stash.placed_keys():
		if stash.piece(String(raw)).get("cell", Vector2i(-1, -1)) == blocker_cell and not String(raw).begins_with("stash:t:grenade:"):
			blocker_store_key = String(raw)
			break
	_expect("已携带破片在盘上且仓库有其它占位物用于拒收", grenade_cell.x >= 0 and carried_t > 0 and blocker_cell.x >= 0 and blocker_store_key != "", "%s / %d / %s" % [str(grenade_cell), carried_t, str(blocker_cell)])
	grid.begin_drag("grenade")
	var bad_ptr := _drag_pointer(stash, blocker_cell, grid.active_drag_info().get("grab", Vector2.ZERO))
	var bad_prev: Dictionary = ds._drag_preview_for(stash, true, bad_ptr)
	_expect("拖向仓库已占格显示红框", bool(bad_prev.get("active", false)) and not bool(bad_prev.get("ok", true)), str(bad_prev))
	var rejected: bool = grid.finish_drag_at(Vector2i(-1, -1), bad_ptr)
	_expect("仓库拒收后出战盘物品退回原位且携带数不变", not rejected and grid.piece("grenade").get("cell", Vector2i(-1, -1)) == grenade_cell and int(GameState.deployed_throwables.get("grenade", 0)) == carried_t and stash.piece(blocker_store_key).get("cell", Vector2i(-1, -1)) == blocker_cell, "%s / %s / %d" % [str(rejected), str(grid.piece("grenade")), int(GameState.deployed_throwables.get("grenade", 0))])
	_expect("拒收后双盘均退出拖拽并给出可读反馈", not grid.is_dragging() and not grid._ghost.visible and not stash.is_dragging() and String(ds._stash_notice).find("放不下") >= 0, String(ds._stash_notice))

	ds.queue_free()
	await get_tree().process_frame
	print("LOADOUT_MENU: 通过=%d 失败=%d" % [_ok, _fail])
	get_tree().quit(0 if _fail == 0 else 1)
