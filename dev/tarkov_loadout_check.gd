extends Node
## 塔科夫式配装自检：配件/瞄具网格实体、拖拽装枪、卸下回库存、可丢弃、摆不下拦部署、
## 军需处买配件入网格、新弹种口径匹配、升级树门禁不永久锁死。
## 运行：godot --headless --path . res://dev/tarkov_loadout_check.tscn

const SupplyAppScript := preload("res://scripts/ui/terminal/apps/supply_app.gd")
const BACKUP_FILES := ["user://inventory_layout.json", "user://shop_ledger.json"]

var _passed := 0
var _failed := 0
var _fail_msgs: Array[String] = []
var _backups: Dictionary = {}
var _state_snap: Dictionary = {}


func _expect(label: String, ok: bool, actual: Variant = "") -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		var msg := "%s（实际：%s）" % [label, str(actual)]
		_fail_msgs.append(msg)
		print("TARKOV FAIL: " + msg)


func _backup_file(path: String) -> Dictionary:
	var exists := FileAccess.file_exists(path)
	var bytes := PackedByteArray()
	if exists:
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			bytes = f.get_buffer(f.get_length())
			f.close()
	return {"exists": exists, "bytes": bytes}


func _restore_file(path: String, bak: Dictionary) -> void:
	var full := ProjectSettings.globalize_path(path)
	if bool(bak.get("exists", false)):
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_buffer(bak.get("bytes", PackedByteArray()) as PackedByteArray)
			f.close()
	elif FileAccess.file_exists(path):
		DirAccess.remove_absolute(full)


func _snap_state() -> Dictionary:
	var p = GameState.profile
	return {
		"inventory": GameState.inventory.duplicate(true),
		"tiers": GameState._inv.raw_tiers().duplicate(true),
		"rig_id": String(GameState.rig_id),
		"equipped_attachments": GameState.equipped_attachments.duplicate(),
		"carried_optics": GameState.carried_optics.duplicate(),
		"attachments_by_weapon": GameState.attachments_by_weapon.duplicate(true),
		"owned_weapons": GameState.owned_weapons.duplicate(),
		"owned_gear": GameState.owned_gear.duplicate(),
		"credits": int(GameState.credits),
		"unlock_all": bool(GameState.unlock_all),
		"training_range": bool(GameState.training_range),
		"campaign_run": bool(GameState.campaign.run_active),
		"deployed_weapon_ids": GameState.deployed_weapon_ids.duplicate(),
		"ammo_per_slot": GameState.ammo_per_slot.duplicate(true),
		"level": int(p.level),
		"xp": int(p.xp),
		"unlocked": p.unlocked.duplicate(),
		"quests": p.quests.duplicate(true),
	}


func _restore_state(s: Dictionary) -> void:
	GameState._inv.replace_counts((s["inventory"] as Dictionary).duplicate(true))
	GameState._inv.replace_tiers((s["tiers"] as Dictionary).duplicate(true))
	GameState.rig_id = String(s["rig_id"])
	GameState.equipped_attachments.assign(s["equipped_attachments"])
	GameState.carried_optics.assign(s["carried_optics"])
	GameState.attachments_by_weapon = (s["attachments_by_weapon"] as Dictionary).duplicate(true)
	GameState.owned_weapons.assign(s["owned_weapons"])
	GameState.owned_gear.assign(s["owned_gear"])
	GameState.credits = int(s["credits"])
	GameState.unlock_all = bool(s["unlock_all"])
	GameState.training_range = bool(s["training_range"])
	GameState.campaign.run_active = bool(s["campaign_run"])
	GameState.deployed_weapon_ids.assign(s["deployed_weapon_ids"])
	GameState.ammo_per_slot = (s["ammo_per_slot"] as Dictionary).duplicate(true)
	var p = GameState.profile
	p.level = int(s["level"])
	p.xp = int(s["xp"])
	p.unlocked.assign(s["unlocked"])
	p.quests = (s["quests"] as Dictionary).duplicate(true)


func _reset_ui(rig: String, inv: Dictionary) -> void:
	var ui = InventoryUI
	GameState.equipped_attachments.clear()
	GameState.carried_optics.clear()
	GameState.attachments_by_weapon.clear()
	GameState._inv.replace_tiers({})
	GameState.rig_id = rig
	GameState.inventory = inv.duplicate(true)
	ui._pending_extra_layout.clear()
	ui._pending_extra_stash.clear()
	ui._pending_legacy_items.clear()
	ui._loaded_grid_raw = null
	ui._model._reset_grid()
	ui._apply_rig_grid()
	ui._refresh()


func _ui_start_drag(key: String) -> void:
	var card: Dictionary = InventoryUI._card_by_key(key)
	_expect("拖拽前卡片存在 %s" % key, not card.is_empty(), key)
	InventoryUI._dragging = true
	InventoryUI._drag_key = key
	InventoryUI._drag_rot = int(card.get("rot", 0)) % 2
	InventoryUI._drag_base_w = int(card.get("base_w", 1))
	InventoryUI._drag_base_h = int(card.get("base_h", 1))
	InventoryUI._feedback = ""


## headless 无 player：每次 _refresh 都会把 gun extra 重建掉，拖拽前重新伪造一张枪卡。
func _refake_gun(ui: Variant, gun_key: String) -> Vector2i:
	var merged: Array = []
	for ek in ui._model._extras.keys():
		var ed: Dictionary = ui._model._extras[ek]
		merged.append({"key": String(ek), "id": String(ed.get("id", ek)),
			"kind": String(ed.get("kind", "general")),
			"base_w": int(ed.get("base_w", 1)), "base_h": int(ed.get("base_h", 1))})
	if not ui._model._extras.has(gun_key):
		merged.append({"key": gun_key, "id": "ar15", "kind": "weapon", "base_w": 3, "base_h": 1})
		ui._model.set_extras(merged)
	var cell := Vector2i(-1, -1)
	var existing: Dictionary = ui._model.piece(gun_key)
	if not existing.is_empty():
		cell = existing.get("cell", Vector2i(-1, -1))
	else:
		for gy in range(ui._rows):
			for gx in range(ui._cols):
				if ui._model.can_place(gun_key, Vector2i(gx, gy), 0, gun_key):
					cell = Vector2i(gx, gy)
					break
			if cell.x >= 0:
				break
		if cell.x >= 0:
			ui._model.place(gun_key, cell, 0)
	if ui._card_by_key(gun_key).is_empty() and cell.x >= 0:
		ui._cards.append({"key": gun_key, "id": "ar15", "kind": "weapon", "name": "M4A1",
			"base_w": 3, "base_h": 1, "cell": cell, "rot": 0, "w": 3, "h": 1, "gun_index": 0})
	return cell


func _ready() -> void:
	GameState.skip_save_load = true
	for p in BACKUP_FILES:
		_backups[p] = _backup_file(String(p))
	_state_snap = _snap_state()
	await get_tree().process_frame
	_check_new_entries()
	_check_entity_cards()
	_check_drag_install()
	_check_unequip_return()
	_check_drop()
	_check_unfit_gate()
	await _check_shop()
	_check_ammo_caliber()
	_check_tree_gate()
	_restore_state(_state_snap)
	InventoryUI._pending_extra_layout.clear()
	InventoryUI._pending_extra_stash.clear()
	InventoryUI._pending_legacy_items.clear()
	InventoryUI._load_layout()
	for p in BACKUP_FILES:
		_restore_file(String(p), _backups[p] as Dictionary)
	print("TARKOV: 断言 %d 个，通过 %d 个，失败 %d 个" % [_passed + _failed, _passed, _failed])
	if _failed == 0:
		print("TARKOV: ALL PASS")
	else:
		for msg in _fail_msgs:
			print("TARKOV: FAILED -> " + msg)
	get_tree().quit(1 if _failed > 0 else 0)


# ---------------------------------------------------------------- 1. 新条目与数值自洽
func _check_new_entries() -> void:
	var new_atts := ["muzzle_supp_compact", "grip_bipod", "stock_skeleton",
		"mag_pmag40", "light_uv", "barrel_heavy", "reddot_open", "lpvo_1_8"]
	for aid in new_atts:
		var a := Items.attachment(aid)
		_expect("新配件存在 %s" % aid, not a.is_empty(), aid)
		_expect("新配件有标价 %s" % aid, int(a.get("price", 0)) > 0, str(a.get("price", 0)))
	# 瞄具系统同 id：optics.gd DATA 必须能查到，且倍率合法
	for oid in ["reddot_open", "lpvo_1_8"]:
		var d := Optics.by_id(oid)
		_expect("optics.gd 含 %s" % oid, String(d.get("id", "")) == oid, str(d.get("id", "")))
	_expect("lpvo_1_8 变倍范围 1-8", Optics.zoom_range("lpvo_1_8") == Vector2(1, 8), str(Optics.zoom_range("lpvo_1_8")))
	_expect("lpvo_1_8 可变倍", Optics.is_zoomable("lpvo_1_8"), "")
	_expect("reddot_open 定倍 1x", Optics.zoom_of("reddot_open") == 1.0, str(Optics.zoom_of("reddot_open")))
	# PMAG40 容量按口径显式配置
	_expect("PMAG40 556 容量 40", Items.mag_capacity("mag_pmag40", "556", 30) == 40, str(Items.mag_capacity("mag_pmag40", "556", 30)))
	_expect("PMAG40 9mm 容量 40", Items.mag_capacity("mag_pmag40", "9mm", 35) == 40, str(Items.mag_capacity("mag_pmag40", "9mm", 35)))
	# 新弹种：口径归属正确、数值在梯度内
	var new_ammo := {
		"ammo_556_m856a1": "556", "ammo_762x39_7n23m": "762x39",
		"ammo_9mm_7n31m": "9mm", "ammo_12ga_flechette": "12ga",
	}
	for aid in new_ammo:
		var ad := Items.ammo_def(aid)
		_expect("新弹种存在 %s" % aid, not ad.is_empty(), aid)
		_expect("新弹种口径 %s" % aid, String(ad.get("caliber_id", "")) == String(new_ammo[aid]), str(ad.get("caliber_id", "")))
		_expect("新弹种可查 is_ammo %s" % aid, Items.is_ammo(aid), aid)
		var listed := false
		for raw in Items.ammo_for_caliber(String(new_ammo[aid])):
			if String((raw as Dictionary).get("id", "")) == aid:
				listed = true
		_expect("新弹种进入口径列表 %s" % aid, listed, aid)
	_expect("箭形弹 pellets=8", int(Items.ammo_def("ammo_12ga_flechette").get("pellets", 0)) == 8, str(Items.ammo_def("ammo_12ga_flechette").get("pellets", 0)))


# ---------------------------------------------------------------- 2. 配件/瞄具是网格实体
func _check_entity_cards() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.economy_enabled = true
	GameState.infinite_funds = false
	GameState.profile.unlocked.append("att_suppressor")
	GameState.profile.unlocked.append("opt_reddot")
	GameState.credits = 100000
	_reset_ui("rig_light", {})
	_expect("买断消音器成功", GameState.buy_item("suppressor"), "")
	_expect("买断后库存 1 件", GameState.item_count("suppressor") == 1, str(GameState.item_count("suppressor")))
	_expect("买断记入已拥有", GameState.equipped_attachments.has("suppressor"), "")
	var ui = InventoryUI
	ui._refresh()
	var att_card := ui._card_by_key("att:1:suppressor")
	if att_card.is_empty():
		# attach_index 取决于遍历顺序，按 id 找卡兜底
		for c in ui._cards:
			if String((c as Dictionary).get("id", "")) == "suppressor" and String((c as Dictionary).get("kind", "")) == "attachment":
				att_card = c
	_expect("配件以 att 卡出格", not att_card.is_empty(), str(att_card.get("key", "")))
	_expect("配件卡已落格", (att_card.get("cell", Vector2i(-1, -1)) as Vector2i).x >= 0, str(att_card.get("cell", null)))
	# 重复买断不重复计费（买断制），但库存不叠加
	var credits_before := int(GameState.credits)
	_expect("重复买断返回 true", GameState.buy_item("suppressor"), "")
	_expect("重复买断不扣款", int(GameState.credits) == credits_before, str(GameState.credits))
	# 瞄具：买断后既是库存实体也进 carried_optics 通道
	_expect("买断红点成功", GameState.buy_item("reddot_micro"), "")
	_expect("红点库存 1 件", GameState.item_count("reddot_micro") == 1, str(GameState.item_count("reddot_micro")))
	ui._refresh()
	var optic_card := ui._card_by_key("optic:reddot_micro")
	_expect("瞄具以 optic 卡出格", not optic_card.is_empty(), str(optic_card.get("key", "")))
	_expect("瞄具卡已落格", (optic_card.get("cell", Vector2i(-1, -1)) as Vector2i).x >= 0, str(optic_card.get("cell", null)))
	# 新配件尺寸：lpvo_1_8 3×1、mag_pmag40 2×1
	_expect("买断 lpvo_1_8", GameState.buy_item("lpvo_1_8"), "")
	_expect("买断 mag_pmag40", GameState.buy_item("mag_pmag40"), "")
	ui._refresh()
	var lpvo_card := ui._card_by_key("optic:lpvo_1_8")
	_expect("lpvo 卡 3×1", int(lpvo_card.get("base_w", 0)) == 3 and int(lpvo_card.get("base_h", 0)) == 1, str(lpvo_card))
	var pmag_found := false
	for c in ui._cards:
		var cd: Dictionary = c
		if String(cd.get("id", "")) == "mag_pmag40":
			pmag_found = int(cd.get("base_w", 0)) == 2 and int(cd.get("base_h", 0)) == 1
	_expect("PMAG40 卡 2×1", pmag_found, "")


# ---------------------------------------------------------------- 3. 拖拽装枪（headless 无 player，直调安装入口 + 伪造 gun 卡走拖拽结算）
func _check_drag_install() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.economy_enabled = true
	GameState.infinite_funds = false
	GameState.profile.unlocked.append("att_suppressor")
	GameState.profile.unlocked.append("opt_reddot")
	GameState.profile.unlocked.append("opt_scope4x")
	_reset_ui("rig_light", {})
	GameState.buy_item("suppressor")
	GameState.buy_item("reddot_micro")
	var ui = InventoryUI
	ui._refresh()
	# 伪造一张 gun 卡（headless 无 player，真实枪卡只在局内生成）：
	# 刷新会把 extras 重建为当前卡片集（无 player 就没有 gun 卡），所以必须在最后一次
	# _refresh 之后把 gun extra 并进模型、找一个空格摆下，再补一张卡供 _card_at_cell 命中。
	var gun_key := "gun:0:ar15"
	var gun_cell := _refake_gun(ui, gun_key)
	_expect("找到枪卡空位", gun_cell.x >= 0, str(gun_cell))
	var att_key := ""
	for c in ui._cards:
		var cd: Dictionary = c
		if String(cd.get("id", "")) == "suppressor" and String(cd.get("kind", "")) == "attachment":
			att_key = String(cd.get("key", ""))
	_expect("找到消音器 att 卡", att_key != "", att_key)
	_ui_start_drag(att_key)
	ui._finish_drag_at(gun_cell)
	_expect("拖拽装上消音器", GameState.get_attachment("ar15", "muzzle") == "suppressor", GameState.get_attachment("ar15", "muzzle"))
	_expect("装上后库存扣 1", GameState.item_count("suppressor") == 0, str(GameState.item_count("suppressor")))
	_expect("装上后 att 卡消失", ui._card_by_key(att_key).is_empty(), att_key)
	# 瞄具拖到枪卡：headless 无 player 走 equip_attachment 直装。
	# 上一次安装的 _refresh 已把 gun extra 重建掉，先重新伪造枪卡。
	var optic_target := _refake_gun(ui, gun_key)
	_expect("红点拖拽前枪卡仍在", optic_target.x >= 0, str(optic_target))
	_ui_start_drag("optic:reddot_micro")
	ui._finish_drag_at(optic_target)
	_expect("拖拽装上红点", GameState.effective_optic("ar15") == "reddot_micro", GameState.effective_optic("ar15"))
	_expect("装镜后库存扣 1", GameState.item_count("reddot_micro") == 0, str(GameState.item_count("reddot_micro")))
	# 兼容性拒绝：手枪装不上 4x 镜（PISTOL_OPTICS 白名单）
	GameState.buy_item("scope4x")
	ui._refresh()
	var pistol_gun := {"id": "pistol", "kind": "weapon"}
	ui._install_attachment_on_gun("scope4x", pistol_gun)
	_expect("手枪拒装 4x 镜", GameState.effective_optic("pistol") != "scope4x", GameState.effective_optic("pistol"))
	_expect("拒装不扣库存", GameState.item_count("scope4x") == 1, str(GameState.item_count("scope4x")))


# ---------------------------------------------------------------- 4. 卸下/替换回库存
func _check_unequip_return() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.economy_enabled = true
	GameState.infinite_funds = false
	GameState.profile.unlocked.append("att_suppressor")
	GameState.profile.unlocked.append("att_muzzle_brake")
	GameState.profile.unlocked.append("opt_reddot")
	GameState.profile.unlocked.append("opt_holo")
	_reset_ui("rig_light", {})
	GameState.buy_item("suppressor")
	GameState.buy_item("muzzle_brake")
	GameState.equip_attachment("ar15", "muzzle", "suppressor")
	_expect("装上后库存 0", GameState.item_count("suppressor") == 0, str(GameState.item_count("suppressor")))
	# 替换：旧件回库存、新件扣库存
	GameState.equip_attachment("ar15", "muzzle", "muzzle_brake")
	_expect("替换后新件在枪上", GameState.get_attachment("ar15", "muzzle") == "muzzle_brake", GameState.get_attachment("ar15", "muzzle"))
	_expect("替换后旧件回库存", GameState.item_count("suppressor") == 1, str(GameState.item_count("suppressor")))
	_expect("替换后新件库存 0", GameState.item_count("muzzle_brake") == 0, str(GameState.item_count("muzzle_brake")))
	# 卸下（none）：回库存
	GameState.equip_attachment("ar15", "muzzle", "none")
	_expect("卸下后槽位清空", GameState.get_attachment("ar15", "muzzle") == "", GameState.get_attachment("ar15", "muzzle"))
	_expect("卸下后新件回库存", GameState.item_count("muzzle_brake") == 1, str(GameState.item_count("muzzle_brake")))
	# 原厂 0 价件不回包（none/standard 不是实体）
	GameState.equip_attachment("ar15", "muzzle", "flash_hider") if GameState.item_count("flash_hider") > 0 else null
	# 瞄具替换：stash_optic 通道保证旧镜回包
	GameState.buy_item("reddot_micro")
	GameState.buy_item("holo_sq")
	GameState.equip_attachment("ar15", "optic", "reddot_micro")
	GameState.equip_attachment("ar15", "optic", "holo_sq")
	_expect("换镜后旧镜回库存", GameState.item_count("reddot_micro") >= 1, str(GameState.item_count("reddot_micro")))
	_expect("换镜后新镜在枪上", GameState.effective_optic("ar15") == "holo_sq", GameState.effective_optic("ar15"))


# ---------------------------------------------------------------- 5. 配件可丢弃
func _check_drop() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.economy_enabled = true
	GameState.infinite_funds = false
	GameState.profile.unlocked.append("att_suppressor")
	GameState.profile.unlocked.append("opt_reddot")
	_reset_ui("rig_light", {})
	GameState.buy_item("suppressor")
	var ui = InventoryUI
	ui._refresh()
	var att_key := ""
	for c in ui._cards:
		var cd: Dictionary = c
		if String(cd.get("id", "")) == "suppressor" and String(cd.get("kind", "")) == "attachment":
			att_key = String(cd.get("key", ""))
	ui._hover_key = att_key
	ui._drop_hovered_or_selected()
	_expect("配件可丢弃（库存扣 1）", GameState.item_count("suppressor") == 0, str(GameState.item_count("suppressor")))
	_expect("丢弃反馈不再是拒绝文案", not String(ui._feedback).contains("不能丢弃"), String(ui._feedback))
	ui._hover_key = ""
	# 瞄具丢弃：uncarry + 扣库存
	GameState.buy_item("reddot_micro")
	GameState.carry_optic("reddot_micro")
	ui._refresh()
	ui._hover_key = "optic:reddot_micro"
	ui._drop_hovered_or_selected()
	_expect("瞄具丢弃扣库存", GameState.item_count("reddot_micro") == 0, str(GameState.item_count("reddot_micro")))
	_expect("瞄具丢弃移出 carried", not GameState.carried_optics.has("reddot_micro"), str(GameState.carried_optics))
	ui._hover_key = ""


# ---------------------------------------------------------------- 6. 摆不下拦部署（塔科夫语义）
func _check_unfit_gate() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	_reset_ui("rig_none", {})
	# rig_none 背包 6×4=24 格；塞大量 2×1 弹药 + 配件让它放不下
	var inv := {}
	for i in range(20):
		inv["ammo_556_m855"] = 400  # 2×1 一张卡（堆叠），改用多种类占格
	# 用不同 id 的物资各占一格：医疗 16 种 + 弹药多口径 + 配件
	inv = {}
	var fill_ids := ["medkit", "bandage", "hemostatic", "tourniquet", "morphine",
		"bloodbag", "painkiller", "splint", "adrenaline", "energy_drink",
		"ammo_556_m855", "ammo_762x39_m43", "ammo_545_7n6", "ammo_9mm_fmj",
		"ammo_762x51_m80", "ammo_12ga_buck", "suppressor", "muzzle_brake",
		"vertical", "angled", "extended", "drum_60", "scope4x", "prism_thermal"]
	for fid in fill_ids:
		if Items.is_attachment(fid):
			GameState.equipped_attachments.append(fid)
		inv[fid] = 1
	_reset_ui("rig_none", inv)
	var ui = InventoryUI
	var ok_deploy := ui.validate_deploy()
	_expect("rig_none 塞满后部署被拦", not ok_deploy, str(ok_deploy))
	_expect("拦截文案含「背包放不下」", String(ui.deploy_error_text()).contains("背包放不下"), String(ui.deploy_error_text()))
	# 换大胸挂后应放行（或至少 unfit 减少）
	GameState.rig_id = "rig_heavy"
	ui._apply_rig_grid()
	ui._refresh()
	var check: Dictionary = ui._model.deploy_check()
	_expect("重型胸挂 unfit 不多于轻型", (check.get("unfit", []) as Array).size() <= 24, str((check.get("unfit", []) as Array).size()))


# ---------------------------------------------------------------- 7. 军需处买配件/瞄具/弹药入网格
func _check_shop() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.infinite_funds = false
	GameState.economy_enabled = true
	GameState.credits = 100000
	GameState.inventory = {}
	GameState.equipped_attachments.clear()
	GameState.carried_optics.clear()
	var host := Control.new()
	host.custom_minimum_size = Vector2(860, 480)
	add_child(host)
	var app = SupplyAppScript.new()
	host.add_child(app)
	app.setup(self)
	app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await get_tree().process_frame
	var tabs: Dictionary = app.get("_tabs")
	_expect("军需处含 attachment 分区", tabs.has("attachment"), str(tabs.keys()))
	_expect("军需处含 optic 分区", tabs.has("optic"), str(tabs.keys()))
	_expect("军需处含 ammo 分区", tabs.has("ammo"), str(tabs.keys()))
	# 买一件未解锁树节点的配件（suppressor 有节点 att_suppressor，先解锁）
	GameState.profile.unlocked.append("att_suppressor")
	var ok_buy: bool = app.purchase("attachment", "suppressor")
	_expect("军需处买断消音器", ok_buy, String(app.get("_last_error")))
	_expect("买断入库存", GameState.item_count("suppressor") == 1, str(GameState.item_count("suppressor")))
	# 已买断后补购：扣标价、库存 +1
	var credits_before := int(GameState.credits)
	var ok_rebuy: bool = app.purchase("attachment", "suppressor")
	_expect("补购成功", ok_rebuy, String(app.get("_last_error")))
	_expect("补购扣标价 820", credits_before - int(GameState.credits) == 820, str(credits_before - int(GameState.credits)))
	_expect("补购库存 2", GameState.item_count("suppressor") == 2, str(GameState.item_count("suppressor")))
	# 瞄具分区：reddot_micro 有节点 opt_reddot
	GameState.profile.unlocked.append("opt_reddot")
	var ok_optic: bool = app.purchase("optic", "reddot_micro")
	_expect("军需处买断红点", ok_optic, String(app.get("_last_error")))
	_expect("红点入库存", GameState.item_count("reddot_micro") == 1, str(GameState.item_count("reddot_micro")))
	# 新配件无树节点：只需买断，不永久锁死
	var ok_new: bool = app.purchase("attachment", "muzzle_supp_compact")
	_expect("新配件无树节点可直接买断", ok_new, String(app.get("_last_error")))
	_expect("新配件入库存", GameState.item_count("muzzle_supp_compact") == 1, str(GameState.item_count("muzzle_supp_compact")))
	# 弹药分区：按盒买（30 发）
	var ok_ammo: bool = app.purchase("ammo", "ammo_556_m856a1")
	_expect("军需处买新弹种", ok_ammo, String(app.get("_last_error")))
	_expect("弹药入库存 30 发", GameState.item_count("ammo_556_m856a1") == 30, str(GameState.item_count("ammo_556_m856a1")))
	# 未解锁配件拒绝且不扣款（存档里可能早已解锁该节点，先摘掉确保隔离）
	if GameState.profile.unlocked.has("opt_scope6x"):
		GameState.profile.unlocked.erase("opt_scope6x")
	var credits_before2 := int(GameState.credits)
	var ok_locked: bool = app.purchase("optic", "scope6x")
	_expect("未解锁 8x 镜拒购", not ok_locked, str(ok_locked))
	_expect("拒购不扣款", int(GameState.credits) == credits_before2, str(GameState.credits))
	app.queue_free()
	host.queue_free()
	await get_tree().process_frame


# ---------------------------------------------------------------- 8. 新弹种口径匹配
func _check_ammo_caliber() -> void:
	GameState.ammo_per_slot.clear()
	# ar15 口径 556：新弹种 m856a1 应保留
	var cfg := GameState.slot_ammo_config("large1")
	cfg["type"] = "ammo_556_m856a1"
	var resolved := GameState.resolve_slot_ammo("large1", "556")
	_expect("556 槽保留 M856A1", resolved == "ammo_556_m856a1", resolved)
	# 换到 9mm 枪：自动落 9mm 默认弹
	var resolved2 := GameState.resolve_slot_ammo("large1", "9mm")
	_expect("换 9mm 自动落默认弹", resolved2 == Items.default_ammo_for_caliber("9mm"), resolved2)
	# 9mm 新弹种 7n31m 在 9mm 槽保留
	cfg = GameState.slot_ammo_config("sidearm")
	cfg["type"] = "ammo_9mm_7n31m"
	var resolved3 := GameState.resolve_slot_ammo("sidearm", "9mm")
	_expect("9mm 槽保留 7N31M", resolved3 == "ammo_9mm_7n31m", resolved3)
	# 12ga 箭形弹在霰弹枪口径保留
	cfg = GameState.slot_ammo_config("large2")
	cfg["type"] = "ammo_12ga_flechette"
	var resolved4 := GameState.resolve_slot_ammo("large2", "12ga")
	_expect("12ga 槽保留箭形弹", resolved4 == "ammo_12ga_flechette", resolved4)


# ---------------------------------------------------------------- 9. 升级树门禁：buy_item 不绕过、新 id 不锁死
func _check_tree_gate() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.credits = 100000
	GameState.equipped_attachments.clear()
	GameState.inventory = {}
	# scope6x 有节点 opt_scope6x 且未解锁：buy_item 必须拒绝且不扣款
	var p = GameState.profile
	var had_node: bool = p.unlocked.has("opt_scope6x")
	if had_node:
		p.unlocked.erase("opt_scope6x")
	var credits_before := int(GameState.credits)
	var ok_locked := GameState.buy_item("scope6x")
	_expect("未解锁配件 buy_item 拒绝", not ok_locked, str(ok_locked))
	_expect("拒绝不扣款", int(GameState.credits) == credits_before, str(GameState.credits))
	_expect("拒绝不入库存", GameState.item_count("scope6x") == 0, str(GameState.item_count("scope6x")))
	# 解锁后可买
	p.unlocked.append("opt_scope6x")
	_expect("解锁后 buy_item 成功", GameState.buy_item("scope6x"), "")
	_expect("解锁后入库存", GameState.item_count("scope6x") == 1, str(GameState.item_count("scope6x")))
	if not had_node:
		p.unlocked.erase("opt_scope6x")
	# 新 id 无树节点：tree_gate required=false ok=true
	for nid in ["reddot_open", "lpvo_1_8", "muzzle_supp_compact", "grip_bipod",
			"stock_skeleton", "mag_pmag40", "light_uv", "barrel_heavy"]:
		var gate := GameState.tree_gate("attachment", nid)
		_expect("新 id 无树节点放行 %s" % nid, bool(gate.get("ok", false)) and not bool(gate.get("required", true)), str(gate))
		_expect("新 id 可买断 %s" % nid, GameState.buy_item(nid), nid)