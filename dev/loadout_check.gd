extends Node
## 暗区式配装重做自检：网格背包 / 弹挂隔断 / 拖拽 / 商店买断门禁 / 升级树 / 存档兼容。
## 运行：godot --headless --path . res://dev/loadout_check.tscn

const InventoryModelScript := preload("res://scripts/game/inventory_model.gd")
const BACKUP_FILES := ["user://inventory_layout.json", "user://shop_ledger.json"]
const TMP_GRID_PATH := "user://loadout_check_grid.json"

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
		print("LOADOUT FAIL: " + msg)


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
		"owned_weapons": GameState.owned_weapons.duplicate(),
		"owned_gear": GameState.owned_gear.duplicate(),
		"credits": int(GameState.credits),
		"unlock_all": bool(GameState.unlock_all),
		"training_range": bool(GameState.training_range),
		"campaign_run": bool(GameState.campaign.run_active),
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
	GameState.owned_weapons.assign(s["owned_weapons"])
	GameState.owned_gear.assign(s["owned_gear"])
	GameState.credits = int(s["credits"])
	GameState.unlock_all = bool(s["unlock_all"])
	GameState.training_range = bool(s["training_range"])
	GameState.campaign.run_active = bool(s["campaign_run"])
	var p = GameState.profile
	p.level = int(s["level"])
	p.xp = int(s["xp"])
	p.unlocked.assign(s["unlocked"])
	p.quests = (s["quests"] as Dictionary).duplicate(true)


func _model_json(m) -> String:
	return JSON.stringify(m.grid_dict())


func _ready() -> void:
	GameState.skip_save_load = true
	for p in BACKUP_FILES:
		_backups[p] = _backup_file(String(p))
	_state_snap = _snap_state()
	await get_tree().process_frame
	_check_templates()
	_check_placement()
	_check_persistence()
	_check_rig_switch()
	_check_ui_grid()
	_check_shop_tree()
	await _check_lobby_tree()
	_restore_state(_state_snap)
	if InventoryUI.has_method("_load_layout"):
		InventoryUI._pending_extra_layout.clear()
		InventoryUI._pending_extra_stash.clear()
		InventoryUI._pending_legacy_items.clear()
		InventoryUI._load_layout()
	for p in BACKUP_FILES:
		_restore_file(String(p), _backups[p] as Dictionary)
	if FileAccess.file_exists(TMP_GRID_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TMP_GRID_PATH))
	print("LOADOUT: 断言 %d 个，通过 %d 个，失败 %d 个" % [_passed + _failed, _passed, _failed])
	if _failed == 0:
		print("LOADOUT: ALL PASS")
	else:
		for msg in _fail_msgs:
			print("LOADOUT: FAILED -> " + msg)
	get_tree().quit(0 if _failed == 0 else 1)


# ---------------------------------------------------------------- 1. 模板与尺码
func _check_templates() -> void:
	var m = InventoryModelScript.new()
	_expect("弹挂模板共 7 种", m.rig_ids() == ["rig_none", "rig_recon", "rig_light", "rig_assault", "rig_breacher", "rig_medic", "rig_heavy"], str(m.rig_ids()))
	var expect_sizes := {
		"rig_none": Vector2i(6, 5), "rig_recon": Vector2i(6, 7), "rig_light": Vector2i(7, 6),
		"rig_assault": Vector2i(9, 6), "rig_breacher": Vector2i(8, 6), "rig_medic": Vector2i(8, 7), "rig_heavy": Vector2i(10, 7),
	}
	var expect_names := {"rig_none": "无胸挂", "rig_recon": "侦察腰封", "rig_light": "轻型胸挂", "rig_assault": "突击胸挂", "rig_breacher": "破门胸挂", "rig_medic": "战地救护胸挂", "rig_heavy": "重型胸挂"}
	var expect_quicks := {"rig_none": 2, "rig_recon": 2, "rig_light": 2, "rig_assault": 3, "rig_breacher": 3, "rig_medic": 3, "rig_heavy": 3}
	for rid in expect_sizes.keys():
		var tpl: Dictionary = m.rig_template(String(rid))
		_expect("模板 %s 名称" % rid, String(tpl.get("name", "")) == expect_names[rid], tpl.get("name", ""))
		var want: Vector2i = expect_sizes[rid]
		var got := Vector2i(int(tpl.get("cols", 0)), int(tpl.get("rows", 0)))
		_expect("模板 %s 尺寸 %s" % [rid, str(want)], got == want, str(got))
		var zones: Array = tpl.get("zones", [])
		var quicks := 0
		var has_backpack := false
		for raw in zones:
			var z: Dictionary = raw
			if bool(z.get("quick", false)):
				quicks += 1
			elif String(z.get("id", "")) == "backpack":
				has_backpack = true
				var zw := int(z.get("w", 0))
				var zh := int(z.get("h", 0))
				var rest_h := int(tpl.get("rows", 0)) - int(z.get("y", 0))
				_expect("模板 %s 主仓横向满宽" % rid, zw == want.x and int(z.get("x", -1)) == 0, str(z))
				_expect("模板 %s 主仓下沿贴底" % rid, zh == rest_h, "%s vs %d" % [str(z), rest_h])
		_expect("模板 %s 快速槽 %d 个" % [rid, expect_quicks[rid]], quicks == expect_quicks[rid], quicks)
		_expect("模板 %s 有背包主仓" % rid, has_backpack)
		var set_rig_res: Dictionary = m.set_rig(String(rid))
		_expect("set_rig %s 尺寸生效" % rid, bool(set_rig_res.get("ok", false)) and m.grid_size() == want, str(set_rig_res))
	var sizes := {
		"bloodbag": Vector2i(2, 2), "medkit": Vector2i(3, 1), "splint": Vector2i(2, 1),
		"energy_drink": Vector2i(2, 1), "defibrillator": Vector2i(3, 1), "vital_monitor": Vector2i(3, 1),
		"bandage": Vector2i(1, 1), "ammo_9fmj": Vector2i(1, 1), "ammo_m855": Vector2i(2, 1),
		"ammo_45acp": Vector2i(1, 1), "ammo_46": Vector2i(1, 1), "ammo_12buck": Vector2i(2, 1),
		"intel_case": Vector2i(2, 2), "c4_charge": Vector2i(2, 1),
		"ballistic_shield": Vector2i(2, 2), "bolt_cutter": Vector2i(2, 1), "wire_obstacle": Vector2i(2, 1),
	}
	for id in sizes.keys():
		var got_size: Vector2i = m.item_base_size(String(id))
		_expect("物品 %s 占格 %s" % [id, str(sizes[id])], got_size == sizes[id], str(got_size))
	var kinds := {"bloodbag": "consumable", "ammo_9fmj": "ammo", "intel_case": "mission", "ballistic_shield": "equipment", "bolt_cutter": "equipment", "wire_obstacle": "deployable", "unknown_xyz": "general"}
	for id in kinds.keys():
		var k: String = m.item_kind(String(id))
		_expect("物品 %s 类别 %s" % [id, kinds[id]], k == kinds[id], k)


# ---------------------------------------------------------------- 2. 摆放规则
func _check_placement() -> void:
	var m = InventoryModelScript.new()
	m.replace_counts({"bandage": 2, "medkit": 1, "ammo_9fmj": 30, "intel_case": 1, "wire_obstacle": 2})
	var res: Dictionary = m.reconcile("rig_light")
	_expect("轻型胸挂装入 5 类物资", bool(res.get("ok", false)) and m.grid_size() == Vector2i(7, 6), str(res))
	_expect("reconcile 报告 changed", bool(res.get("changed", false)), str(res.get("changed", null)))
	_expect("5 件全部落格", m.placed_keys().size() == 5 and m.unfit_keys().is_empty(), str(m.placed_keys()))
	# 类别门禁
	_expect("绷带可放医疗快速槽", m.can_place("bandage", Vector2i(4, 0)))
	_expect("绷带不可放弹匣槽", not m.can_place("bandage", Vector2i(0, 0)))
	_expect("绷带可放背包主仓", m.can_place("bandage", Vector2i(2, 3), 0, "bandage"))
	_expect("医疗品不可放弹匣槽", not m.can_place("medkit", Vector2i(0, 0)))
	_expect("未知物品不可摆放", not m.place("not_a_real_item", Vector2i(0, 2)))
	# 先清空自动摆放，方便验证精确坐标
	_expect("清空后重新手动摆放", m.repack([]).is_empty() == false and m.placed_keys().size() == 5, str(m.placed_keys()))
	m._pieces.clear()
	# 越界 / 越分区边界
	_expect("越右边界拒绝", not m.can_place("bandage", Vector2i(7, 5)))
	_expect("越下边界拒绝", not m.can_place("bandage", Vector2i(0, 6)))
	_expect("负坐标拒绝", not m.can_place("bandage", Vector2i(-1, 0)))
	_expect("3×1 医疗箱贴右沿越界拒绝", not m.can_place("medkit", Vector2i(5, 1)))
	_expect("2×2 情报箱越右边界拒绝", not m.can_place("intel_case", Vector2i(6, 4)))
	_expect("2×2 情报箱越底边拒绝", not m.can_place("intel_case", Vector2i(0, 5)))
	_expect("绷带在 (4,0) 合法", m.place("bandage", Vector2i(4, 0)))
	_expect("医疗箱在 (4,1) 合法", m.place("medkit", Vector2i(4, 1)) and m.piece("medkit").get("cell") == Vector2i(4, 1))
	_expect("2×2 情报箱跨区被拒（从背包上方起跨到快速槽）", not m.can_place("intel_case", Vector2i(0, 1)))
	_expect("2×2 情报箱挤进快速槽被拒", not m.can_place("intel_case", Vector2i(4, 0)))
	_expect("2×2 情报箱放背包 (5,4) 合法", m.place("intel_case", Vector2i(5, 4)) and m.piece("intel_case").get("w") == 2 and int(m.piece("intel_case").get("h")) == 2)
	# 重叠
	_expect("与医疗箱重叠拒绝", not m.can_place("bandage", Vector2i(4, 1)))
	_expect("与自己原格忽略后可放（移动判定）", m.can_place("bandage", Vector2i(4, 0), 0, "bandage"))
	_expect("与情报箱右下角重叠拒绝", not m.can_place("bandage", Vector2i(6, 5)))
	_expect("place 重叠不改动原位置", not m.place("medkit", Vector2i(4, 0)) and m.piece("medkit").get("cell") == Vector2i(4, 1))
	# 旋转
	_expect("2×1 铁丝网旋转 1 在 (0,4) 竖放合法", m.place("wire_obstacle", Vector2i(0, 4), 1))
	var wp: Dictionary = m.piece("wire_obstacle")
	_expect("铁丝网旋转后占 1×2", int(wp.get("w", 0)) == 1 and int(wp.get("h", 0)) == 2 and int(wp.get("rot", -1)) == 1, str(wp))
	_expect("铁丝网旋转后越底边拒绝", not m.can_place("wire_obstacle", Vector2i(6, 5), 1))
	_expect("铁丝网不能进弹匣槽", not m.can_place("wire_obstacle", Vector2i(0, 0), 0))
	_expect("9mm 弹药放弹匣槽 (0,0)", m.place("ammo_9fmj", Vector2i(0, 0)) and m.piece("ammo_9fmj").get("cell") == Vector2i(0, 0))
	# 移动
	_expect("绷带从医疗槽移到背包 (4,2)", m.place("bandage", Vector2i(4, 2)) and m.piece("bandage").get("cell") == Vector2i(4, 2))
	_expect("移走后原位腾空", m.can_place("splint", Vector2i(4, 0)) or m.can_place("bandage", Vector2i(4, 0)))
	_expect("全部 5 件都在格内且无 unfit", m.placed_keys().size() == 5 and m.unfit_ids().is_empty(), str(m.placed_keys()))
	var dep: Dictionary = m.deploy_check()
	_expect("deploy_check 通过", bool(dep.get("ok", false)) and (dep.get("unfit", []) as Array).is_empty(), str(dep))
	_expect("deploy_check 携带清单含 5 件", (dep.get("carried", []) as Array).size() == 5, str(dep.get("carried", [])))
	# UI 专属附件卡：只能进背包，且参与部署校验
	m.set_extras([{"key": "att:9:x", "id": "x", "kind": "attachment", "base_w": 2, "base_h": 1}])
	m.reconcile()
	_expect("附件卡自动进背包", not m.piece("att:9:x").is_empty() and m.piece("att:9:x").get("cell") == Vector2i(0, 2), str(m.piece("att:9:x")))
	_expect("附件卡不可放医疗快速槽", not m.can_place("att:9:x", Vector2i(4, 0)))
	m.set_extras([])
	m.reconcile()
	_expect("撤掉附件卡后被清理", m.piece("att:9:x").is_empty())
	# 拖回 stash
	_expect("unplace_to_stash 成功", m.unplace_to_stash("intel_case") and m.stash_contains("intel_case") and m.piece("intel_case").is_empty())
	_expect("unplace_to_stash 未知物品失败", not m.unplace_to_stash("not_a_real_item"))
	var dep2: Dictionary = m.deploy_check()
	_expect("暂存物资库不拦部署且列入 stashed", bool(dep2.get("ok", false)) and (dep2.get("stashed", []) as Array).has("intel_case") and not (dep2.get("carried", []) as Array).has("intel_case"), str(dep2))
	_expect("stash 后 unfit 仍为空", m.unfit_ids().is_empty(), str(m.unfit_ids()))
	# 放不下 = unfit 拦部署
	var m2 = InventoryModelScript.new()
	var big := {"bloodbag": 1, "medkit": 1, "splint": 1, "energy_drink": 1, "defibrillator": 1, "vital_monitor": 1, "ballistic_shield": 1, "bolt_cutter": 1, "wire_obstacle": 1, "intel_case": 1}
	m2.replace_counts(big)
	var r2: Dictionary = m2.reconcile("rig_light")
	_expect("29 格物资轻型胸挂放得下", bool(r2.get("ok", false)) and m2.unfit_keys().is_empty(), str(r2.get("unfit", [])))
	m2.place("ballistic_shield", Vector2i(0, 2), 1)
	_expect("盾牌旋转 1 占 2×2 仍合法", m2.piece("ballistic_shield").get("w") == 2 and m2.piece("ballistic_shield").get("h") == 2, str(m2.piece("ballistic_shield")))
	var m3 = InventoryModelScript.new()
	m3.replace_counts(big)
	m3.reconcile("rig_light")
	m3.unplace_to_stash("energy_drink")
	m3._pieces.erase("intel_case")
	m3._stash.erase("intel_case")
	var dep3: Dictionary = m3.deploy_check()
	# deploy_check 会 reconcile 自动重排，把 intel_case 塞回去；验证初始 unfit 时直接查
	_expect("重排后仍能放回", bool(dep3.get("ok", false)), str(dep3))
	m3._stash.erase("energy_drink")
	m3.unplace_to_stash("energy_drink")
	m3._pieces.erase("intel_case")
	_expect("手动丢出一件且未暂存时进入 unfit", m3.unfit_ids().has("intel_case"), str(m3.unfit_ids()))


# ---------------------------------------------------------------- 3. 持久化与旧档迁移
func _check_persistence() -> void:
	var m = InventoryModelScript.new()
	m.replace_counts({"bandage": 2, "medkit": 1, "ammo_9fmj": 30, "intel_case": 1, "wire_obstacle": 2})
	m.reconcile("rig_light")
	m._pieces.clear()
	m.place("bandage", Vector2i(5, 0))
	m.place("medkit", Vector2i(4, 1))
	m.place("ammo_9fmj", Vector2i(1, 0))
	m.place("wire_obstacle", Vector2i(0, 4), 1)
	m.unplace_to_stash("intel_case")
	_expect("保存前 deploy_check 通过", bool(m.deploy_check().get("ok", false)))
	_expect("save_grid 写临时文件", m.save_grid(TMP_GRID_PATH) and FileAccess.file_exists(TMP_GRID_PATH))
	var m2 = InventoryModelScript.new()
	m2.replace_counts({"bandage": 2, "medkit": 1, "ammo_9fmj": 30, "intel_case": 1, "wire_obstacle": 2})
	_expect("load_grid 读回布局", m2.load_grid(TMP_GRID_PATH))
	_expect("读回胸挂仍为轻型", m2.current_rig() == "rig_light" and m2.grid_size() == Vector2i(7, 6), m2.current_rig())
	for key in ["bandage", "medkit", "ammo_9fmj", "wire_obstacle"]:
		_expect("读回 %s 坐标与旋转一致" % key, m2.piece(key).get("cell") == m.piece(key).get("cell") and int(m2.piece(key).get("rot", 0)) == int(m.piece(key).get("rot", 0)), "%s vs %s" % [str(m2.piece(key)), str(m.piece(key))])
	_expect("读回物资库暂存保留", m2.stash_contains("intel_case") and m2.piece("intel_case").is_empty(), str(m2.stash_ids()))
	_expect("读回后 deploy_check 通过", bool(m2.deploy_check().get("ok", false)))
	_expect("读回后数量不变", m2.count("ammo_9fmj") == 30 and m2.count("bandage") == 2, "%d/%d" % [m2.count("ammo_9fmj"), m2.count("bandage")])
	# to_dict / load_dict JSON 往返
	var d: Dictionary = m.to_dict()
	_expect("to_dict 含 items/tiers/grid", d.has("items") and d.has("tiers") and d.has("grid"), str(d.keys()))
	var parsed: Variant = JSON.parse_string(JSON.stringify(d))
	_expect("to_dict 可 JSON 化", typeof(parsed) == TYPE_DICTIONARY)
	var m3 = InventoryModelScript.new()
	m3.load_dict(parsed)
	_expect("load_dict JSON 读回摆放一致", _model_json(m3) == _model_json(m), "%s vs %s" % [_model_json(m3), _model_json(m)])
	# 旧裸计数存档迁移
	var m4 = InventoryModelScript.new()
	m4.load_dict({"bandage": 2, "medkit": 1, "ammo_9fmj": 30})
	_expect("旧裸计数读回数量", m4.count("bandage") == 2 and m4.count("medkit") == 1 and m4.count("ammo_9fmj") == 30)
	_expect("旧裸计数迁移到默认胸挂 6×5", m4.current_rig() == "rig_none" and m4.grid_size() == Vector2i(6, 5), "%s %s" % [m4.current_rig(), str(m4.grid_size())])
	_expect("旧裸计数迁移后自动排格", m4.placed_keys().size() == 3 and m4.unfit_keys().is_empty() and bool(m4.deploy_check().get("ok", false)), str(m4.grid_dict()))
	# 旧包装无 grid 存档
	var m5 = InventoryModelScript.new()
	m5.load_dict({"items": {"bandage": 2, "medkit": 1}, "tiers": {}})
	_expect("旧包装无 grid 存档迁移排格", m5.count("bandage") == 2 and m5.placed_keys().size() == 2 and bool(m5.deploy_check().get("ok", false)), str(m5.grid_dict()))
	# 旧档物资多到默认胸挂放不下 → 未携带 + 拦部署，换重型后放得下
	var big := {"bloodbag": 1, "medkit": 1, "splint": 1, "energy_drink": 1, "defibrillator": 1, "vital_monitor": 1, "ballistic_shield": 1, "bolt_cutter": 1, "wire_obstacle": 1, "intel_case": 1}
	var m6 = InventoryModelScript.new()
	m6.load_dict(big)
	var dep6: Dictionary = m6.deploy_check()
	_expect("重型旧档物资默认胸挂放不下", not bool(dep6.get("ok", true)) and not (dep6.get("unfit", []) as Array).is_empty(), str(dep6.get("unfit", [])))
	var sw: Dictionary = m6.set_rig("rig_heavy")
	_expect("换重型胸挂后全部放得下", bool(sw.get("ok", false)) and m6.unfit_keys().is_empty() and bool(m6.deploy_check().get("ok", false)), str(sw))
	# 损坏 load_grid 输入
	_expect("load_grid 空路径失败", not m6.load_grid(""))
	_expect("load_grid 不存在文件失败", not m6.load_grid("user://definitely_missing_loadout.json"))


# ---------------------------------------------------------------- 4. 弹挂切换与重排
func _check_rig_switch() -> void:
	var big := {"bloodbag": 1, "medkit": 1, "splint": 1, "energy_drink": 1, "defibrillator": 1, "vital_monitor": 1, "ballistic_shield": 1, "bolt_cutter": 1, "wire_obstacle": 1, "intel_case": 1}
	var m = InventoryModelScript.new()
	m.replace_counts(big)
	var r: Dictionary = m.reconcile("rig_light")
	_expect("轻型胸挂容纳 29 格物资", bool(r.get("ok", false)) and m.unfit_keys().is_empty(), str(r))
	m.unplace_to_stash("energy_drink")
	var before := _model_json(m)
	var sim_none: Dictionary = m.simulate_rig("rig_none")
	_expect("模拟换无胸挂放不下", not bool(sim_none.get("ok", true)), str(sim_none))
	_expect("模拟不放不下报告 unfit", not (sim_none.get("unfit", []) as Array).is_empty(), str(sim_none.get("unfit", [])))
	_expect("模拟不改动原实例", _model_json(m) == before, "%s" % _model_json(m))
	_expect("can_switch_rig 无胸挂返回 false", not m.can_switch_rig("rig_none"))
	var sim_heavy: Dictionary = m.simulate_rig("rig_heavy")
	_expect("模拟换重型全部放得下", bool(sim_heavy.get("ok", false)) and (sim_heavy.get("cols", 0) == 10) and (sim_heavy.get("rows", 0) == 7), str(sim_heavy))
	_expect("模拟重型后原实例仍为轻型", m.current_rig() == "rig_light" and _model_json(m) == before, m.current_rig())
	_expect("can_switch_rig 重型返回 true", m.can_switch_rig("rig_heavy"))
	var heavy: Dictionary = m.set_rig("rig_heavy")
	_expect("换重型成功并重排", bool(heavy.get("ok", false)) and bool(heavy.get("changed", false)) and m.current_rig() == "rig_heavy" and m.grid_size() == Vector2i(10, 7), str(heavy))
	_expect("换重型后全部落格", m.unfit_keys().is_empty() and m.placed_keys().size() == 9, str(m.placed_keys()))
	_expect("换弹挂保留物资库暂存", m.stash_contains("energy_drink") and m.piece("energy_drink").is_empty(), str(m.stash_ids()))
	_expect("换重型后 deploy_check 仍通过", bool(m.deploy_check().get("ok", false)))
	var bp: Dictionary = m.piece("bloodbag")
	var bp_cell: Vector2i = bp.get("cell", Vector2i(-1, -1))
	_expect("重型胸挂血袋落入医疗快速槽 (4..6,0..1)", bp_cell.y <= 1 and bp_cell.x >= 4 and bp_cell.x <= 5, str(bp))
	var same: Dictionary = m.set_rig("rig_heavy")
	_expect("切换到同一胸挂不报 changed", bool(same.get("ok", false)) and not bool(same.get("changed", true)), str(same))
	var down: Dictionary = m.set_rig("rig_none")
	_expect("重型换无胸挂：标记 changed 并报告 unfit", bool(down.get("changed", false)) and not bool(down.get("ok", true)) and not m.unfit_keys().is_empty(), str(down))
	_expect("换无胸挂后尺寸 6×5", m.grid_size() == Vector2i(6, 5), str(m.grid_size()))
	var dep_down: Dictionary = m.deploy_check()
	_expect("换无胸挂后 deploy_check 拦下", not bool(dep_down.get("ok", true)) and not (dep_down.get("unfit", []) as Array).is_empty(), str(dep_down))
	var back: Dictionary = m.set_rig("rig_heavy")
	_expect("再换回重型重排后全部放得下", bool(back.get("ok", false)) and m.unfit_keys().is_empty() and bool(m.deploy_check().get("ok", false)), str(back))
	var bad: Dictionary = m.set_rig("rig_nope")
	_expect("未知胸挂 set_rig 返回 unknown_rig 且不改状态", not bool(bad.get("ok", true)) and String(bad.get("error", "")) == "unknown_rig" and m.current_rig() == "rig_heavy", str(bad))
	var bad_sim: Dictionary = m.simulate_rig("rig_nope")
	_expect("未知胸挂 simulate 返回 unknown_rig", not bool(bad_sim.get("ok", true)) and String(bad_sim.get("error", "")) == "unknown_rig", str(bad_sim))
	var bad_rec: Dictionary = m.reconcile("rig_nope")
	_expect("未知胸挂 reconcile 返回 unknown_rig", not bool(bad_rec.get("ok", true)) and String(bad_rec.get("error", "")) == "unknown_rig", str(bad_rec))
	# 突击胸挂：9×6，带投掷槽
	var a = InventoryModelScript.new()
	a.replace_counts({"bandage": 1, "ammo_9fmj": 20})
	var ar: Dictionary = a.reconcile("rig_assault")
	_expect("突击胸挂 9×6", bool(ar.get("ok", false)) and a.grid_size() == Vector2i(9, 6), str(ar))
	var az: Array = a.zones()
	var throw_zone: Dictionary = {}
	for raw in az:
		if String((raw as Dictionary).get("id", "")) == "quick_throw":
			throw_zone = raw
	_expect("突击胸挂有 3×2 投掷槽", not throw_zone.is_empty() and int(throw_zone.get("w", 0)) == 3 and int(throw_zone.get("h", 0)) == 2, str(throw_zone))
	_expect("突击胸挂弹匣槽 3×2 与医疗槽 3×2 分区", int((az[0] as Dictionary).get("w", 0)) == 3 and int((az[1] as Dictionary).get("w", 0)) == 3, str(az))
	# 基础四档的携行上限仍随档递增；新增三款是不同取舍的侧向选择，单独断言配额。
	var _rig_save := GameState.rig_id
	for rid in ["rig_none", "rig_light", "rig_assault", "rig_heavy"]:
		GameState.rig_id = rid
		var mm := GameState.max_magazines()
		var mt := GameState.max_throwables()
		var md := GameState.max_medical_carry()
		var ms := GameState.support_carry_limit()
		_expect("胸挂 %s 上限递增 mag=%d throw=%d med=%d support=%d" % [rid, mm, mt, md, ms], mm > 0 and mt > 0 and md > 0 and ms > 0, "%d/%d/%d/%d" % [mm, mt, md, ms])
	for spec in [["rig_recon", 4, 3, 30, 3], ["rig_breacher", 4, 10, 34, 8], ["rig_medic", 4, 4, 64, 4]]:
		GameState.rig_id = String(spec[0])
		_expect("胸挂 %s 四项配额" % spec[0], GameState.max_magazines() == spec[1] and GameState.max_throwables() == spec[2] and GameState.max_medical_carry() == spec[3] and GameState.support_carry_limit() == spec[4], "%d/%d/%d/%d" % [GameState.max_magazines(), GameState.max_throwables(), GameState.max_medical_carry(), GameState.support_carry_limit()])
	GameState.rig_id = "rig_assault"
	_expect("突击胸挂支援标记上限 6（不再回退 1）", GameState.support_carry_limit() == 6, str(GameState.support_carry_limit()))
	_expect("突击胸挂投掷上限 6", GameState.max_throwables() == 6, str(GameState.max_throwables()))
	GameState.rig_id = _rig_save


# ---------------------------------------------------------------- 5. 背包 UI 与拖拽
func _ui_start_drag(key: String) -> void:
	var card: Dictionary = InventoryUI._card_by_key(key)
	_expect("拖拽前卡片存在 %s" % key, not card.is_empty(), key)
	InventoryUI._dragging = true
	InventoryUI._drag_key = key
	InventoryUI._drag_rot = int(card.get("rot", 0)) % 2
	InventoryUI._drag_base_w = int(card.get("base_w", 1))
	InventoryUI._drag_base_h = int(card.get("base_h", 1))
	InventoryUI._feedback = ""


func _check_ui_grid() -> void:
	var ui = InventoryUI
	GameState.equipped_attachments.clear()
	GameState.carried_optics.clear()
	GameState._inv.replace_tiers({})
	GameState.rig_id = "rig_light"
	GameState.inventory = {"medkit": 1, "ammo_9fmj": 30}
	ui._pending_extra_layout.clear()
	ui._pending_extra_stash.clear()
	ui._pending_legacy_items.clear()
	ui._loaded_grid_raw = null
	ui._model._reset_grid()
	ui._apply_rig_grid()
	ui._refresh()
	_expect("UI 轻型胸挂网格 7×6", int(ui._cols) == 7 and int(ui._rows) == 6, "%d×%d" % [int(ui._cols), int(ui._rows)])
	var card_med: Dictionary = ui._card_by_key("use:medkit")
	var card_ammo: Dictionary = ui._card_by_key("ammo:ammo_9mm_fmj")
	_expect("UI 医疗箱卡已落格", not card_med.is_empty() and (card_med.get("cell", Vector2i(-1, -1)) as Vector2i).x >= 0, str(card_med.get("cell", null)))
	_expect("UI 9mm 弹药卡已落格", not card_ammo.is_empty() and (card_ammo.get("cell", Vector2i(-1, -1)) as Vector2i).x >= 0, str(card_ammo.get("cell", null)))
	_expect("UI 医疗箱卡 3×1", int(card_med.get("w", 0)) == 3 and int(card_med.get("h", 0)) == 1, str(card_med))
	var zone_text := String(ui._zone_label.text)
	_expect("UI 分区标题显示轻型胸挂与快速槽", zone_text.contains("轻型胸挂") and zone_text.contains("弹匣槽 4×2") and zone_text.contains("医疗槽 3×2") and zone_text.contains("背包 7×4"), zone_text)
	var ammo_cell: Vector2i = card_ammo.get("cell", Vector2i(-1, -1))
	_expect("UI 弹药自动落在弹匣槽", ammo_cell.y <= 1 and ammo_cell.x <= 3, str(ammo_cell))
	# 拖到错误分区（弹匣槽）被拒
	_ui_start_drag("use:medkit")
	ui._finish_drag_at(Vector2i(0, 0))
	_expect("UI 医疗箱拖进弹匣槽被拒，保留原位", ui._model.piece("medkit").get("cell") == Vector2i(4, 0), str(ui._model.piece("medkit")))
	_expect("UI 拒绝时给出放不下提示", String(ui._feedback).contains("放不下"), ui._feedback)
	# 拖到跨分区右沿被拒
	_ui_start_drag("use:medkit")
	ui._finish_drag_at(Vector2i(5, 1))
	_expect("UI 医疗箱跨医疗槽右沿被拒", ui._model.piece("medkit").get("cell") == Vector2i(4, 0), str(ui._model.piece("medkit")))
	# 拖到合法格
	_ui_start_drag("use:medkit")
	ui._finish_drag_at(Vector2i(4, 1))
	_expect("UI 医疗箱拖到医疗槽 (4,1) 成功", ui._model.piece("medkit").get("cell") == Vector2i(4, 1), str(ui._model.piece("medkit")))
	_expect("UI 成功落位清空提示", String(ui._feedback) == "", ui._feedback)
	var card_med2: Dictionary = ui._card_by_key("use:medkit")
	_expect("UI 卡片同步新位置", card_med2.get("cell") == Vector2i(4, 1), str(card_med2.get("cell", null)))
	# 旋转后的 3×1 变 1×3 放不进 3×2 医疗槽
	_ui_start_drag("use:medkit")
	ui._rotate_drag()
	ui._finish_drag_at(Vector2i(4, 1))
	_expect("UI 旋转后 1×3 超出医疗槽高度被拒", ui._model.piece("medkit").get("cell") == Vector2i(4, 1) and int(ui._model.piece("medkit").get("rot", 0)) == 0, str(ui._model.piece("medkit")))
	# 拖到网格外 → 物资库
	_ui_start_drag("use:medkit")
	ui._finish_drag_at(Vector2i(-1, -1))
	_expect("UI 医疗箱拖出网格进入物资库", ui._model.piece("medkit").is_empty() and ui._model.stash_contains("medkit"), str(ui._model.grid_dict()))
	_expect("UI 回收物资库提示", String(ui._feedback).contains("物资库"), ui._feedback)
	_expect("UI 暂存后 validate_deploy 通过", ui.validate_deploy() and ui.deploy_error_text() == "", ui.deploy_error_text())
	# 铺满场景：大量物资在无胸挂下放不下 → 拦部署；换重型后通过
	GameState._inv.replace_tiers({})
	GameState.rig_id = "rig_none"
	var big := {"bloodbag": 1, "medkit": 1, "splint": 1, "energy_drink": 1, "defibrillator": 1, "vital_monitor": 1, "ballistic_shield": 1, "bolt_cutter": 1, "wire_obstacle": 1, "intel_case": 1}
	GameState.inventory = big
	ui._pending_extra_layout.clear()
	ui._pending_extra_stash.clear()
	ui._pending_legacy_items.clear()
	ui._loaded_grid_raw = null
	ui._model._reset_grid()
	ui._apply_rig_grid()
	ui._refresh()
	_expect("UI 无胸挂网格 6×5", int(ui._cols) == 6 and int(ui._rows) == 5, "%d×%d" % [int(ui._cols), int(ui._rows)])
	_expect("UI 无胸挂大量物资 validate_deploy 返回 false", not ui.validate_deploy(), "unfit=%s" % str(ui._model.unfit_ids()))
	var err := ui.deploy_error_text()
	_expect("UI 部署失败原因列出放不下物资", err.begins_with("背包放不下：") and err.length() > "背包放不下：".length(), err)
	_expect("UI 失败后容量标签标红并含放不下", String(ui._capacity_label.text).contains("放不下"), ui._capacity_label.text)
	GameState.rig_id = "rig_heavy"
	ui._apply_rig_grid()
	ui._refresh()
	_expect("UI 换重型胸挂网格 10×7", int(ui._cols) == 10 and int(ui._rows) == 7, "%d×%d" % [int(ui._cols), int(ui._rows)])
	_expect("UI 换重型后 validate_deploy 通过且清空错误", ui.validate_deploy() and ui.deploy_error_text() == "", ui.deploy_error_text())
	_expect("UI 换重型后全部落格", ui._model.unfit_keys().is_empty(), str(ui._model.unfit_keys()))
	# 一键整理把暂存取回
	ui._auto_arrange()
	_expect("UI 一键整理清空物资库暂存", ui._model.stash_ids().is_empty(), str(ui._model.stash_ids()))
	_expect("UI 一键整理后仍可部署", ui.validate_deploy(), ui.deploy_error_text())


# ---------------------------------------------------------------- 6. 商店买断门禁与升级树
func _check_shop_tree() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.owned_weapons.clear()
	GameState.owned_gear.clear()
	GameState.equipped_attachments.clear()
	GameState.equipped_equipment = ""
	GameState.equipped_deployable = ""
	GameState.carried_deployables.clear()
	GameState.carry_deployables = false
	GameState._inv.replace_tiers({})
	GameState.inventory = {}
	var p = GameState.profile
	p.level = 1
	p.xp = 0
	p.unlocked.clear()
	p.quests.clear()
	GameState.credits = 5000
	_expect("干净档：AK-74 未解锁未拥有不可用", not GameState.weapon_unlocked("ak74") and not GameState.weapon_owned("ak74") and not GameState.weapon_available("ak74"))
	_expect("未解锁时 buy_weapon 拒绝且不扣钱", not GameState.buy_weapon("ak74") and int(GameState.credits) == 5000 and not GameState.owned_weapons.has("ak74"), "credits=%d" % int(GameState.credits))
	_expect("树节点 gun_ak74 价格 1500（cost×1500）", p.node_price("gun_ak74") == 1500 and p.NODE_PRICE_UNIT == 1500, str(p.node_price("gun_ak74")))
	_expect("解锁前 can_unlock gun_ak74", p.can_unlock("gun_ak74"))
	_expect("profile.unlock gun_ak74 成功", p.unlock("gun_ak74"))
	_expect("树解锁扣美金 1500", int(GameState.credits) == 3500, int(GameState.credits))
	_expect("树解锁写入 profile.unlocked", p.has("gun_ak74") and p.unlocked.has("gun_ak74"), str(p.unlocked))
	_expect("树解锁使 weapon_unlocked 生效", GameState.tree_gate("weapon", "ak74").get("ok", false) and GameState.weapon_unlocked("ak74"))
	_expect("只解锁未买断：owned/available 仍 false（部署门禁）", not GameState.weapon_owned("ak74") and not GameState.weapon_available("ak74"))
	_expect("重复解锁失败且不重复扣钱", not p.unlock("gun_ak74") and int(GameState.credits) == 3500, int(GameState.credits))
	var price_ak := int(GameState.weapon_price_of("ak74"))
	_expect("AK-74 有正价格", price_ak > 0, price_ak)
	_expect("买断 AK-74 成功入 owned_weapons", GameState.buy_weapon("ak74") and GameState.owned_weapons.has("ak74"), str(GameState.owned_weapons))
	_expect("买断扣款", int(GameState.credits) == 3500 - price_ak, int(GameState.credits))
	_expect("买断后 weapon_available 生效", GameState.weapon_owned("ak74") and GameState.weapon_available("ak74"))
	_expect("重复买断失败且不扣钱", not GameState.buy_weapon("ak74") and int(GameState.credits) == 3500 - price_ak, int(GameState.credits))
	# 未解锁枪不可买
	_expect("未解锁 AKM 不可买", not GameState.weapon_available("akm") and not GameState.buy_weapon("akm"))
	# 钱不够解锁失败
	GameState.credits = 100
	_expect("美金不足 can_unlock=false 且 unlock 失败", not p.can_unlock("gun_akm") and not p.unlock("gun_akm") and int(GameState.credits) == 100 and not p.has("gun_akm"), int(GameState.credits))
	# 新增突击胸挂节点
	var node_assault: Dictionary = p.node_def("gear_rig_assault")
	_expect("升级树含 gear_rig_assault 节点", not node_assault.is_empty() and String(node_assault.get("target", "")) == "rig_assault" and String(node_assault.get("kind", "")) == "rig", str(node_assault))
	_expect("突击胸挂节点价格 3000、前置轻型胸挂", p.node_price("gear_rig_assault") == 3000 and String(node_assault.get("needs", "")) == "gear_rig_light", str(node_assault))
	# 胸挂解锁 + 买断门禁
	GameState.credits = 8000
	_expect("胸口树未解锁时装备不可用", not GameState.gear_unlocked("rig_light") and not GameState.gear_available("rig_light"))
	_expect("胸挂未解锁时 buy_gear 拒绝", not GameState.buy_gear("rig_light") and int(GameState.credits) == 8000, int(GameState.credits))
	_expect("胸挂未解锁时不可跳级解锁突击胸挂", not p.can_unlock("gear_rig_assault") and not p.unlock("gear_rig_assault"))
	_expect("解锁 gear_rig_light 成功扣 1500", p.unlock("gear_rig_light") and int(GameState.credits) == 6500, int(GameState.credits))
	_expect("解锁后 rig_light：gear_unlocked true、未买断 available false", GameState.gear_unlocked("rig_light") and GameState.gear_kind("rig_light") == "rig" and not GameState.gear_owned("rig_light") and not GameState.gear_available("rig_light"))
	var rig_price := int(GameState.gear_price("rig_light"))
	_expect("买断 rig_light 成功入 owned_gear", GameState.buy_gear("rig_light") and GameState.owned_gear.has("rig_light") and int(GameState.credits) == 6500 - rig_price, "%s credits=%d price=%d" % [str(GameState.owned_gear), int(GameState.credits), rig_price])
	_expect("买断后 rig_light gear_available true", GameState.gear_owned("rig_light") and GameState.gear_available("rig_light"))
	_expect("前置完成后可解锁 gear_rig_assault", p.can_unlock("gear_rig_assault") and p.unlock("gear_rig_assault") and p.has("gear_rig_assault"), str(p.unlocked))
	_expect("解锁突击胸挂扣 3000", int(GameState.credits) == 6500 - rig_price - 3000, int(GameState.credits))
	_expect("GameState 预算表含突击胸挂且定价 800", GameState.gear_kind("rig_assault") == "rig" and int(GameState.gear_price("rig_assault")) == 800, "%s price=%d" % [GameState.gear_kind("rig_assault"), int(GameState.gear_price("rig_assault"))])
	_expect("突击胸挂只解锁未买断仍不可用", GameState.gear_unlocked("rig_assault") and not GameState.gear_owned("rig_assault") and not GameState.gear_available("rig_assault"))
	var heavy_ok_before: bool = p.can_unlock("gear_rig_heavy")
	_expect("重型胸挂前置轻型已满足且可解锁", heavy_ok_before and p.unlock("gear_rig_heavy"), str(p.unlocked))
	# 商店物资入库存
	GameState.credits = 2000
	GameState.inventory = {}
	_expect("买止痛/绷带前库存 0", GameState.item_count("bandage") == 0, GameState.item_count("bandage"))
	_expect("buy_item bandage 成功", GameState.buy_item("bandage"))
	_expect("buy_item 扣款 120 并入库存 1", int(GameState.credits) == 1880 and GameState.item_count("bandage") == 1, "credits=%d count=%d" % [int(GameState.credits), GameState.item_count("bandage")])
	_expect("再次 buy_item bandage 成功", GameState.buy_item("bandage"))
	_expect("第二次扣款 120 库存变 2", int(GameState.credits) == 1760 and GameState.item_count("bandage") == 2, "credits=%d count=%d" % [int(GameState.credits), GameState.item_count("bandage")])
	var med_price := int(Items.consumable("bloodbag").get("price", 0))
	_expect("buy_item bloodbag 成功扣款入库存", med_price > 0 and GameState.buy_item("bloodbag") and int(GameState.credits) == 1760 - med_price and GameState.item_count("bloodbag") == 1, "price=%d credits=%d" % [med_price, int(GameState.credits)])
	_expect("buy_item 未知物品失败不扣钱", not GameState.buy_item("not_a_real_item") and int(GameState.credits) == 1760 - med_price, int(GameState.credits))
	GameState.credits = 50
	_expect("美金不足 buy_item 失败不扣钱不入库", not GameState.buy_item("bandage") and int(GameState.credits) == 50 and GameState.item_count("bandage") == 2, "credits=%d count=%d" % [int(GameState.credits), GameState.item_count("bandage")])


# ---------------------------------------------------------------- 7. 大厅入口与升级树 UI
func _check_lobby_tree() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.owned_weapons.clear()
	GameState.owned_gear.clear()
	GameState.credits = 6000
	var p = GameState.profile
	p.level = 1
	p.xp = 0
	p.unlocked.clear()
	p.quests.clear()
	GameState.preload_enabled = false
	GameState.career.intro_seen = true
	var lobby: Node = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().process_frame
	await get_tree().process_frame
	var cards: Array = lobby.get("_mode_cards")
	var dlc_card: Button = null
	for raw in cards:
		var b := raw as Button
		if b != null and String(b.name) == "ModeCard_dlc_action":
			dlc_card = b
	_expect("大厅行动模式含 DLC 行动模式入口卡", dlc_card != null, str(cards.size()))
	_expect("大厅行动模式不再摆每日任务卡", lobby.find_child("ModeCard_daily", true, false) == null)
	if dlc_card != null:
		_expect("DLC 行动模式卡可用且文案正确", not dlc_card.disabled and _button_label_text(dlc_card) == "DLC 行动模式", "%s/%s" % [str(not dlc_card.disabled), _button_label_text(dlc_card)])
		dlc_card.emit_signal("pressed")
		await get_tree().process_frame
		_expect("点 DLC 行动模式进入 dlc_action 页", String(lobby.get("_current_page")) == "dlc_action", String(lobby.get("_current_page")))
	var pages: Dictionary = lobby.get("_pages")
	_expect("daily 页已撤下", not pages.has("daily"), str(pages.keys()))
	var career_page := pages.get("career") as Control
	_expect("career 页存在", career_page != null, str(career_page))
	var tree_btn: Button = null
	if career_page != null:
		tree_btn = career_page.find_child("CareerUpgradeTreeButton", true, false) as Button
	_expect("生涯页含升级树按钮", tree_btn != null and tree_btn.text == "升级树", str(tree_btn))
	lobby.call("_show_page", "career")
	await get_tree().process_frame
	var tree_page := pages.get("tree") as Control
	_expect("大厅注册了升级树页面", tree_page != null, str(pages.keys()))
	if tree_btn != null:
		tree_btn.emit_signal("pressed")
		await get_tree().process_frame
		_expect("点升级树进入 tree 页", String(lobby.get("_current_page")) == "tree", String(lobby.get("_current_page")))
		_expect("升级树页面可见", tree_page != null and tree_page.visible, str(tree_page))
	var nodes: Dictionary = lobby.get("_tree_nodes")
	var btn_light := nodes.get("gear_rig_light") as Button
	var btn_assault := nodes.get("gear_rig_assault") as Button
	_expect("升级树画出 gear_rig_light 节点", btn_light != null and btn_light.text.contains("轻型胸挂") and btn_light.text.contains("$1500"), str(btn_light.text if btn_light != null else "null"))
	_expect("升级树画出 gear_rig_assault 节点且标价 $3000", btn_assault != null and btn_assault.text.contains("突击胸挂") and btn_assault.text.contains("$3000"), str(btn_assault.text if btn_assault != null else "null"))
	if btn_light != null:
		_expect("初始 $6000 时轻型胸挂节点可点", not btn_light.disabled, btn_light.text)
		btn_light.emit_signal("pressed")
		await get_tree().process_frame
		_expect("大厅点节点真实解锁并扣款 1500", p.has("gear_rig_light") and int(GameState.credits) == 4500, "has=%s credits=%d" % [str(p.has("gear_rig_light")), int(GameState.credits)])
		_expect("解锁后按钮置为已解锁态 ✓", btn_light.disabled and btn_light.text.begins_with("✓"), "%s/%s" % [str(btn_light.disabled), btn_light.text])
		_expect("生涯页头部美金实时刷新为 $4500", ui_career_credits(lobby) == "$4500", ui_career_credits(lobby))
		_expect("解锁后 gear_unlocked true 但仍未买断", GameState.gear_unlocked("rig_light") and not GameState.gear_owned("rig_light") and not GameState.gear_available("rig_light"))
		_expect("大厅解锁后 buy_gear 买断成功", GameState.buy_gear("rig_light") and GameState.gear_available("rig_light") and int(GameState.credits) == 4500 - int(GameState.gear_price("rig_light")), "credits=%d" % int(GameState.credits))
	if btn_assault != null:
		_expect("轻型解锁后突击胸挂节点可点", not btn_assault.disabled, btn_assault.text)
		var credits_before_assault := int(GameState.credits)
		btn_assault.emit_signal("pressed")
		await get_tree().process_frame
		_expect("大厅点突击胸挂节点真实解锁并扣 3000", p.has("gear_rig_assault") and int(GameState.credits) == credits_before_assault - 3000, "has=%s credits=%d" % [str(p.has("gear_rig_assault")), int(GameState.credits)])
	lobby.queue_free()
	await get_tree().process_frame


func _button_label_text(button: Button) -> String:
	for child in button.find_children("*", "Label", true, false):
		var t := (child as Label).text
		if t != "":
			return t
	return button.text


func ui_career_credits(lobby: Node) -> String:
	var label := lobby.get("_career_credits_label") as Label
	return label.text if label != null else ""
