extends Node
## 装备返还险自检：保费确定算术、阵亡入队延迟 1 局返还到物资库、枪恢复买断权、
## 旧五张现金合同险数值不变、现金险 2 张与装备险 1 张各算各的。
## 运行：godot --headless --path . res://dev/insurance_gear_check.tscn

const InsuranceScript := preload("res://scripts/game/insurance.gd")
const BACKUP_FILES := ["user://insurance_return.json", "user://career_state.cfg"]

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
		print("INSGEAR FAIL: " + msg)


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
	var c = GameState.career
	return {
		"inventory": GameState.inventory.duplicate(true),
		"tiers": GameState._inv.raw_tiers().duplicate(true),
		"credits": int(GameState.credits),
		"equipped_attachments": GameState.equipped_attachments.duplicate(),
		"attachments_by_weapon": GameState.attachments_by_weapon.duplicate(true),
		"owned_weapons": GameState.owned_weapons.duplicate(),
		"deployed_weapon_ids": GameState.deployed_weapon_ids.duplicate(),
		"deployed_slot_keys": GameState.deployed_slot_keys.duplicate(),
		"insurance_ids": GameState.insurance_ids.duplicate(),
		"insurance_returns": GameState.insurance_returns.duplicate(true),
		"career_contract": GameState.career_contract.duplicate(true),
		"career_deposit": int(GameState.career_deposit),
		"career_deposit_paid": bool(GameState.career_deposit_paid),
		"career_setup_fee": int(GameState.career_setup_fee),
		"career_insurance_premium": int(GameState.career_insurance_premium),
		"career_gear_value": int(GameState.career_gear_value),
		"unlock_all": bool(GameState.unlock_all),
		"training_range": bool(GameState.training_range),
		"campaign_run": bool(GameState.campaign.run_active),
		"c_slot": int(c.slot), "c_completed": int(c.completed), "c_failed": int(c.failed),
		"c_streak": int(c.insurance_streak), "c_bill_idx": int(c.bill_period_index),
		"c_bill_owed": int(c.bill_owed), "c_injuries": c.injuries.duplicate(true),
		"c_medical_cover": int(c.medical_cover),
		"c_run_contract": c.run_contract.duplicate(true),
		"c_run_insurance_ids": c.run_insurance_ids.duplicate(),
		"c_run_insurance_premium": int(c.run_insurance_premium),
		"c_run_gear_value": int(c.run_gear_value),
	}


func _restore_state(s: Dictionary) -> void:
	GameState._inv.replace_counts((s["inventory"] as Dictionary).duplicate(true))
	GameState._inv.replace_tiers((s["tiers"] as Dictionary).duplicate(true))
	GameState.credits = int(s["credits"])
	GameState.equipped_attachments.assign(s["equipped_attachments"])
	GameState.attachments_by_weapon = (s["attachments_by_weapon"] as Dictionary).duplicate(true)
	GameState.owned_weapons.assign(s["owned_weapons"])
	GameState.deployed_weapon_ids.assign(s["deployed_weapon_ids"])
	GameState.deployed_slot_keys.assign(s["deployed_slot_keys"])
	GameState.insurance_ids.assign(s["insurance_ids"])
	GameState.insurance_returns = (s["insurance_returns"] as Array).duplicate(true)
	GameState.career_contract = (s["career_contract"] as Dictionary).duplicate(true)
	GameState.career_deposit = int(s["career_deposit"])
	GameState.career_deposit_paid = bool(s["career_deposit_paid"])
	GameState.career_setup_fee = int(s["career_setup_fee"])
	GameState.career_insurance_premium = int(s["career_insurance_premium"])
	GameState.career_gear_value = int(s["career_gear_value"])
	GameState.unlock_all = bool(s["unlock_all"])
	GameState.training_range = bool(s["training_range"])
	GameState.campaign.run_active = bool(s["campaign_run"])
	var c = GameState.career
	c.slot = int(s["c_slot"]); c.completed = int(s["c_completed"]); c.failed = int(s["c_failed"])
	c.insurance_streak = int(s["c_streak"]); c.bill_period_index = int(s["c_bill_idx"])
	c.bill_owed = int(s["c_bill_owed"]); c.injuries = (s["c_injuries"] as Array).duplicate(true)
	c.medical_cover = int(s["c_medical_cover"])
	c.run_contract = (s["c_run_contract"] as Dictionary).duplicate(true)
	c.run_insurance_ids.assign(s["c_run_insurance_ids"])
	c.run_insurance_premium = int(s["c_run_insurance_premium"])
	c.run_gear_value = int(s["c_run_gear_value"])


func _ready() -> void:
	GameState.skip_save_load = true
	for p in BACKUP_FILES:
		_backups[p] = _backup_file(String(p))
	_state_snap = _snap_state()
	await get_tree().process_frame
	_check_old_policies()
	_check_equipment_policy()
	_check_quote_arithmetic()
	_check_toggle_limits()
	_check_death_return()
	_check_survive_no_return()
	_restore_state(_state_snap)
	for p in BACKUP_FILES:
		_restore_file(String(p), _backups[p] as Dictionary)
	print("INSGEAR: 断言 %d 个，通过 %d 个，失败 %d 个" % [_passed + _failed, _passed, _failed])
	if _failed == 0:
		print("INSGEAR: ALL PASS")
	else:
		for msg in _fail_msgs:
			print("INSGEAR: FAILED -> " + msg)
	get_tree().quit(1 if _failed > 0 else 0)


# ---------------------------------------------------------------- 1. 旧五险数值不变
func _check_old_policies() -> void:
	_expect("保单共 6 张", InsuranceScript.POLICIES.size() == 6, str(InsuranceScript.POLICIES.size()))
	_expect("deposit 费率 0.08", float(InsuranceScript.policy("deposit").get("rate", 0)) == 0.08, "")
	_expect("deposit 赔付 0.70", float(InsuranceScript.policy("deposit").get("claim_rate", 0)) == 0.70, "")
	_expect("gear 费率 0.12", float(InsuranceScript.policy("gear").get("rate", 0)) == 0.12, "")
	_expect("gear 赔付 0.60 上限 3000", float(InsuranceScript.policy("gear").get("claim_rate", 0)) == 0.60 and int(InsuranceScript.policy("gear").get("claim_cap", 0)) == 3000, "")
	_expect("liability 固定 80", int(InsuranceScript.policy("liability").get("flat", 0)) == 80, "")
	_expect("contract 费率 0.15", float(InsuranceScript.policy("contract").get("rate", 0)) == 0.15, "")
	_expect("medical 固定 120 上限 600", int(InsuranceScript.policy("medical").get("flat", 0)) == 120 and int(InsuranceScript.policy("medical").get("claim_cap", 0)) == 600, "")
	_expect("MAX_PER_RUN 仍为 2", InsuranceScript.MAX_PER_RUN == 2, str(InsuranceScript.MAX_PER_RUN))
	# 旧保费算术抽查：deposit 基准 1000 × 8% = 80；streak=5 → ×0.9 = 72
	_expect("deposit 保费算术", InsuranceScript.premium("deposit", 1000, 0, 0, 0) == 80, str(InsuranceScript.premium("deposit", 1000, 0, 0, 0)))
	_expect("deposit streak 折扣", InsuranceScript.premium("deposit", 1000, 0, 0, 5) == 72, str(InsuranceScript.premium("deposit", 1000, 0, 0, 5)))
	_expect("gear 理赔封顶", InsuranceScript.claim("gear", 100000) == 3000, str(InsuranceScript.claim("gear", 100000)))


# ---------------------------------------------------------------- 2. 装备返还险条目与常量
func _check_equipment_policy() -> void:
	var def := InsuranceScript.policy("equipment")
	_expect("equipment 保单存在", not def.is_empty(), "")
	_expect("equipment 费率 0.10", float(def.get("rate", 0)) == 0.10, str(def.get("rate", 0)))
	_expect("EQUIPMENT_MAX_PER_RUN=1", InsuranceScript.EQUIPMENT_MAX_PER_RUN == 1, str(InsuranceScript.EQUIPMENT_MAX_PER_RUN))
	_expect("EQUIPMENT_ITEM_CAP=12", InsuranceScript.EQUIPMENT_ITEM_CAP == 12, str(InsuranceScript.EQUIPMENT_ITEM_CAP))
	_expect("EQUIPMENT_RETURN_DELAY=1", InsuranceScript.EQUIPMENT_RETURN_DELAY == 1, str(InsuranceScript.EQUIPMENT_RETURN_DELAY))
	# 保费算术：标的 5000 × 10% = 500；streak=10 → ×0.8 = 400
	_expect("equipment 保费算术", InsuranceScript.premium("equipment", 0, 0, 0, 0, 5000) == 500, str(InsuranceScript.premium("equipment", 0, 0, 0, 0, 5000)))
	_expect("equipment streak 折扣", InsuranceScript.premium("equipment", 0, 0, 0, 10, 5000) == 400, str(InsuranceScript.premium("equipment", 0, 0, 0, 10, 5000)))
	_expect("equipment 无标的零保费", InsuranceScript.premium("equipment", 0, 0, 0, 0, 0) == 0, "")


# ---------------------------------------------------------------- 3. quote 估值与确定算术
func _check_quote_arithmetic() -> void:
	GameState.unlock_all = true
	GameState.career.completed = 10
	GameState.career.insurance_streak = 0
	GameState.insurance_ids.clear()
	GameState.insurance_returns.clear()
	GameState.career_contract = {"slot": 5, "title": "自检", "rating": "C", "pay": 1000, "xp": 10, "random": false}
	GameState.career_setup_fee = 1000
	GameState.career_deposit = 450
	GameState.deployed_weapon_ids.assign(["ar15"])
	GameState.attachments_by_weapon = {"ar15": {"muzzle": "suppressor", "optic": "reddot_micro"}}
	# 标的 = ar15 买断价 3300 + suppressor 820 + reddot_micro 360 = 4480
	var value := GameState._equipment_insured_value()
	_expect("标的估值 4480", value == 4480, str(value))
	var items := GameState._equipment_insured_items()
	_expect("被保清单 3 件", items.size() == 3, str(items))
	var quote := GameState.insurance_quote()
	var basis: Dictionary = quote.get("basis", {})
	_expect("quote.basis.equipment_value", int(basis.get("equipment_value", 0)) == 4480, str(basis.get("equipment_value", 0)))
	var eq_premium := 0
	for raw in quote.get("items", []):
		var it: Dictionary = raw
		if String(it.get("id", "")) == "equipment":
			eq_premium = int(it.get("premium", 0))
	# streak=0 → 4480 × 10% = 448
	_expect("equipment 报价 448", eq_premium == 448, str(eq_premium))
	_expect("quote 含 equipment_max", int(quote.get("equipment_max", 0)) == 1, str(quote.get("equipment_max", 0)))
	# 选中后 total 计入
	GameState.insurance_toggle("equipment")
	var quote2 := GameState.insurance_quote()
	_expect("选中后 total 含 448", int(quote2.get("total", 0)) >= 448, str(quote2.get("total", 0)))
	_expect("insurance_premium 同步", GameState.insurance_premium() == int(quote2.get("total", 0)), str(GameState.insurance_premium()))


# ---------------------------------------------------------------- 4. 选保上限：现金 2 + 装备 1 各算各的
func _check_toggle_limits() -> void:
	GameState.career.completed = 10
	GameState.insurance_ids.clear()
	_expect("选 deposit", GameState.insurance_toggle("deposit"), "")
	_expect("选 gear", GameState.insurance_toggle("gear"), "")
	_expect("第三张现金险被拒", not GameState.insurance_toggle("liability"), "")
	_expect("装备险不占现金名额", GameState.insurance_toggle("equipment"), "")
	# 上限语义：toggle 是选/取消开关，已选时再按 = 取消，永远不会出现第二张 equipment。
	_expect("再按一次是取消", GameState.insurance_toggle("equipment"), "")
	_expect("取消后名单无 equipment", not GameState.insurance_ids.has("equipment"), str(GameState.insurance_ids))
	GameState.insurance_toggle("equipment")
	var eq_count := 0
	for id in GameState.insurance_ids:
		if String(id) == "equipment":
			eq_count += 1
	_expect("装备险计数 1", eq_count == 1, str(eq_count))
	_expect("取消装备险", GameState.insurance_toggle("equipment"), "")
	_expect("取消后可再选", GameState.insurance_toggle("equipment"), "")
	GameState.insurance_ids.clear()


# ---------------------------------------------------------------- 5. 阵亡 → 入队 → 延迟 1 局返还
func _check_death_return() -> void:
	GameState.unlock_all = true
	GameState.career.completed = 10
	GameState.career.insurance_streak = 3
	GameState.insurance_returns.clear()
	GameState.insurance_ids.clear()
	GameState.insurance_ids.append("equipment")
	GameState.career_contract = {"slot": 5, "title": "自检", "rating": "C", "pay": 1000, "xp": 10, "random": false}
	GameState.career_setup_fee = 1000
	GameState.career_deposit = 450
	GameState.career_deposit_paid = false
	GameState.deployed_weapon_ids.assign(["ar15"])
	GameState.attachments_by_weapon = {"ar15": {"muzzle": "suppressor"}}
	GameState.inventory = {}
	GameState.equipped_attachments.clear()
	# 模拟阵亡前枪与配件已被没收（不在库存/不在 owned）
	GameState.owned_weapons.erase("ar15")
	var out := GameState.career_settle(false, 1000, "C", {})
	_expect("结算返回非空", not out.is_empty(), str(out.keys()))
	var ins_list: Array = out.get("insurance", [])
	var eq_entry := {}
	for raw in ins_list:
		if String((raw as Dictionary).get("id", "")) == "equipment":
			eq_entry = raw
	_expect("结算含 equipment 条目", not eq_entry.is_empty(), str(ins_list))
	_expect("equipment 不折现 amount=0", int(eq_entry.get("amount", -1)) == 0, str(eq_entry.get("amount", -1)))
	_expect("return_delay=1", int(eq_entry.get("return_delay", 0)) == 1, str(eq_entry.get("return_delay", 0)))
	_expect("return_items=2（枪+消音器）", int(eq_entry.get("return_items", 0)) == 2, str(eq_entry.get("return_items", 0)))
	_expect("队列有 1 条待返还", GameState.insurance_returns.size() == 1, str(GameState.insurance_returns.size()))
	_expect("本局未返还（due_in=1）", int(out.get("insurance_returned", -1)) == 0, str(out.get("insurance_returned", -1)))
	_expect("阵亡 streak 清零", GameState.career.insurance_streak == 0, str(GameState.career.insurance_streak))
	# 下一局结算（无论生死）推进倒计时：到期原物入库
	GameState.career_contract = {"slot": 6, "title": "自检2", "rating": "C", "pay": 1000, "xp": 10, "random": false}
	GameState.insurance_ids.clear()
	var out2 := GameState.career_settle(true, 1000, "C", {})
	_expect("下一局返还 2 件", int(out2.get("insurance_returned", 0)) == 2, str(out2.get("insurance_returned", 0)))
	_expect("消音器回库存", GameState.item_count("suppressor") == 1, str(GameState.item_count("suppressor")))
	_expect("消音器记入已拥有", GameState.equipped_attachments.has("suppressor"), "")
	_expect("ar15 恢复买断权", GameState.owned_weapons.has("ar15") or GameState.weapon_owned("ar15"), str(GameState.owned_weapons))
	_expect("队列清空", GameState.insurance_returns.is_empty(), str(GameState.insurance_returns.size()))


# ---------------------------------------------------------------- 6. 存活不触发返还；没买装备险阵亡也不返还
func _check_survive_no_return() -> void:
	GameState.unlock_all = true
	GameState.career.completed = 10
	GameState.insurance_returns.clear()
	GameState.insurance_ids.clear()
	GameState.insurance_ids.append("equipment")
	GameState.career_contract = {"slot": 7, "title": "自检3", "rating": "C", "pay": 1000, "xp": 10, "random": false}
	GameState.deployed_weapon_ids.assign(["ar15"])
	GameState.attachments_by_weapon = {"ar15": {"muzzle": "suppressor"}}
	var out := GameState.career_settle(true, 1000, "C", {})
	_expect("存活不入返还队列", GameState.insurance_returns.is_empty(), str(GameState.insurance_returns.size()))
	var has_eq := false
	for raw in out.get("insurance", []):
		if String((raw as Dictionary).get("id", "")) == "equipment":
			has_eq = true
	_expect("存活结算无 equipment 赔付条目", not has_eq, str(out.get("insurance", [])))
	# 没买装备险阵亡：不入队
	GameState.insurance_ids.clear()
	GameState.career_contract = {"slot": 8, "title": "自检4", "rating": "C", "pay": 1000, "xp": 10, "random": false}
	var out2 := GameState.career_settle(false, 1000, "C", {})
	_expect("未投保阵亡不入队", GameState.insurance_returns.is_empty(), str(GameState.insurance_returns.size()))
	_expect("未投保无返还", int(out2.get("insurance_returned", -1)) == 0, str(out2.get("insurance_returned", -1)))