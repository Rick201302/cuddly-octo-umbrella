class_name CareerState
extends RefCounted

## 生涯进度：种子、做到第几张、情报数、结局标记、押金与责任账单周期。
##
## 存档只记「做到第几张 + 情报数 + 结局 + 种子」，合同内容按种子现算，
## 所以调平衡不会钉死旧档。钱不在这里：钱是 GameState.credits，唯一账户。

const ProgressStoreScript := preload("res://scripts/game/progress_store.gd")

## 按存档槽分开存：换槽就是另一套进度。
func _path() -> String:
	return ProgressStoreScript.path_for("career")


## 种子：新档随机，读档不变。
var seed_value := 0
## 下一次要接的合同序号（1 起）。0 = 还没接单。
var slot := 0
## 已经完成（结算过）的合同数。
var completed := 0
## 失败次数（押金没收的次数）。
var failed := 0
## 情报文件已收集数。
var intel_found := 0
## 已达成结局："A" / "B" / "C" / ""。
var ending := ""
## 第 58–60 张之间任一时刻现金过 9.5 万（A 线资格），结局仍在第 60 张才判。
var a_window_met := false
## 训练合同 1–4 是否已走完（走完才开始真实合同）。
var tutorial_done := false
## 责任账单周期：每 5 张合同结算一次，跨重启不清零。
var bill_period_index := 0
var bill_owed := 0
var bill_settled := 0
## 本局押金（出击时写入，结算时退回或没收）。
var deposit := 0
## 最近一次结算摘要，供结算面板 / 大厅读。
var last_summary: Dictionary = {}
## 连续没死一局的次数：INS 保费按它打折（最高六折），阵亡清零。
var insurance_streak := 0
## 前情提要是否已经看过。新档重置，老档保持已读。
var intro_seen := false
## 二周目序号：0 = 一周目。通关后「继续故事」加一，进度另起一套。
var ng_plus := 0
## 终局收场方式："escape" 付钱离场 / "intel" 亮情报 / "kill" 斩首；只写不读盘外的逻辑。
var last_resolution := ""
## 已拾取的剧情物品 id（十五件，见 story_items.gd）。跨局保留，换槽另算。
var story_found: Array[String] = []
## 带伤回基地：撤离时没处理的黑肢/骨折，下一局开局就带着（见 medical_care.gd）。
## 每项 {"zone": "leg_l", "kind": "black"}，最多 MAX_INJURIES 条。
var injuries: Array = []
## 医疗险额度：买了医疗险的那一局受了伤，保险公司留下的报销额度，治疗时先扣这里。
var medical_cover := 0

## 出击中那一单的现场快照：关掉游戏后「继续游戏」要接着这一单，不能再退回清剿。
## 合同、整备费、押金、保险、带出去的枪全在这里；结算或中止时清空。
var run_contract: Dictionary = {}
var run_setup_fee := 0
var run_deposit := 0
var run_deposit_paid := false
var run_insurance_ids: Array[String] = []
var run_insurance_premium := 0
var run_gear_value := 0
var run_weapon_ids: Array[String] = []
var run_slot_keys: Array[String] = []


## 有一单正在局内（快照非空）。
func has_active_run() -> bool:
	return not run_contract.is_empty()


func clear_active_run() -> void:
	run_contract = {}
	run_setup_fee = 0
	run_deposit = 0
	run_deposit_paid = false
	run_insurance_ids.clear()
	run_insurance_premium = 0
	run_gear_value = 0
	run_weapon_ids.clear()
	run_slot_keys.clear()


func next_slot() -> int:
	return maxi(1, slot if slot > 0 else completed + 1)


const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")


## 生涯是否已经走完：出了结局，或 60 张全部完成。走完之后不再派单。
func is_finished() -> bool:
	return ending != "" or completed >= CareerContractsScript.CONTRACT_TOTAL


func peek_contract() -> Dictionary:
	if is_finished():
		return {}
	return CareerContractsScript.contract_at(seed_value, next_slot())


## 把所有进度字段清回新档默认值（种子留着，由调用方决定是否重掷）。
## 换到空槽 / 删档之后必须走这里：不重置的话上一档的生涯进度会跟过来。
func reset_fields() -> void:
	slot = 0
	completed = 0
	failed = 0
	intel_found = 0
	ending = ""
	a_window_met = false
	tutorial_done = false
	bill_period_index = 0
	bill_owed = 0
	bill_settled = 0
	deposit = 0
	last_summary = {}
	insurance_streak = 0
	intro_seen = false
	ng_plus = 0
	last_resolution = ""
	story_found.clear()
	injuries.clear()
	medical_cover = 0
	clear_active_run()


## 新档：随机种子，其余归零。
func roll_new() -> void:
	seed_value = int(Time.get_unix_time_from_system()) ^ randi()
	reset_fields()


func ensure_seed() -> void:
	if seed_value == 0:
		seed_value = int(Time.get_unix_time_from_system()) ^ randi()


## 押金比例：等级越高越薄（1–5 级 45%，26–30 级 12%）。
static func deposit_rate(level: int) -> float:
	var table := [0.45, 0.38, 0.30, 0.24, 0.18, 0.12]
	var idx := clampi(int((level - 1) / 5), 0, table.size() - 1)
	return float(table[idx])


## 责任扣款：基础 = 本局押金 × 20%，再按等级减免（1 级 ×1.0，30 级 ×0.3）。
func late_liability_amount(deposit_value: int, level: int) -> int:
	var relief := lerpf(1.0, 0.3, clampf(float(level - 1) / float(Progression.MAX_LEVEL - 1), 0.0, 1.0))
	return int(round(float(deposit_value) * 0.2 * relief))


## 合同结算：成功入账、失败只登记，钱与经验都由调用方（GameState.career_settle）处理。
## free_retry：合同违约险赔的那一次免费重打，不计失败次数、也不推账单周期。
func note_contract_done(contract: Dictionary, cleared: bool, free_retry := false,
		intel_got := false) -> void:
	if cleared:
		completed += 1
		# 情报必须真的从局里带出来：合同带 intel 标记只说明「有情报可拿」。
		if bool(contract.get("intel", false)) and intel_got:
			intel_found = mini(CareerContractsScript.INTEL_TOTAL, intel_found + 1)
		if int(contract.get("slot", 0)) <= CareerContractsScript.TRAINING_COUNT:
			tutorial_done = int(contract.get("slot", 0)) >= CareerContractsScript.TRAINING_COUNT
		slot = int(contract.get("slot", completed)) + 1
	else:
		if not free_retry:
			failed += 1
	if not free_retry:
		bill_period_index += 1
	save()


## 责任账单：每 5 张合同结算一次，把周期内累计的扣款一次性划走。
## 返回本次真正划走的金额（现金见底就停在本局为 0）。
func settle_bill_if_due(cash: int) -> int:
	if bill_period_index < 5:
		return 0
	var amount := mini(bill_owed, maxi(cash, 0))
	bill_settled += amount
	bill_owed = maxi(0, bill_owed - amount)
	bill_period_index = 0
	save()
	return amount


func save() -> void:
	if GameState.skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value("career", "seed", seed_value)
	cfg.set_value("career", "slot", slot)
	cfg.set_value("career", "completed", completed)
	cfg.set_value("career", "failed", failed)
	cfg.set_value("career", "intel_found", intel_found)
	cfg.set_value("career", "ending", ending)
	cfg.set_value("career", "a_window_met", a_window_met)
	cfg.set_value("career", "tutorial_done", tutorial_done)
	cfg.set_value("career", "bill_period_index", bill_period_index)
	cfg.set_value("career", "bill_owed", bill_owed)
	cfg.set_value("career", "bill_settled", bill_settled)
	cfg.set_value("career", "deposit", deposit)
	cfg.set_value("career", "last_summary", last_summary)
	cfg.set_value("career", "insurance_streak", insurance_streak)
	cfg.set_value("career", "intro_seen", intro_seen)
	cfg.set_value("career", "ng_plus", ng_plus)
	cfg.set_value("career", "last_resolution", last_resolution)
	cfg.set_value("career", "story_found", story_found)
	cfg.set_value("career", "injuries", injuries)
	cfg.set_value("career", "medical_cover", medical_cover)
	cfg.set_value("career", "run_contract", run_contract)
	cfg.set_value("career", "run_setup_fee", run_setup_fee)
	cfg.set_value("career", "run_deposit", run_deposit)
	cfg.set_value("career", "run_deposit_paid", run_deposit_paid)
	cfg.set_value("career", "run_insurance_ids", run_insurance_ids)
	cfg.set_value("career", "run_insurance_premium", run_insurance_premium)
	cfg.set_value("career", "run_gear_value", run_gear_value)
	cfg.set_value("career", "run_weapon_ids", run_weapon_ids)
	cfg.set_value("career", "run_slot_keys", run_slot_keys)
	cfg.save(_path())


## 从生涯存档读回全部字段：没有文件时按新档重置，越界或手改过的值一律 clamp 或过滤，
## 列表型字段（战伤、剧情物品、出击快照）先清空再逐项收，避免残留上一档内容。
## 受 GameState.skip_save_load 短路；读完会补齐 seed，调用方不必再检查。
func load_from_disk() -> void:
	if GameState.skip_save_load:
		return
	var cfg := ConfigFile.new()
	if cfg.load(_path()) != OK:
		# 这一档没有任何文件：按新档对待，别把上一档的进度留在内存里。
		reset_fields()
		seed_value = 0
		ensure_seed()
		return
	seed_value = int(cfg.get_value("career", "seed", 0))
	# 旧档/手改档可能把 slot 写成越界值：clamp 到合法范围，免得 peek_contract 派到不存在的合同。
	slot = clampi(int(cfg.get_value("career", "slot", 0)), 0, CareerContractsScript.CONTRACT_TOTAL + 1)
	completed = maxi(0, int(cfg.get_value("career", "completed", 0)))
	failed = maxi(0, int(cfg.get_value("career", "failed", 0)))
	intel_found = clampi(int(cfg.get_value("career", "intel_found", 0)), 0, CareerContractsScript.INTEL_TOTAL)
	var loaded_ending := String(cfg.get_value("career", "ending", ""))
	ending = loaded_ending if loaded_ending in ["A", "B", "C"] else ""
	a_window_met = bool(cfg.get_value("career", "a_window_met", false))
	tutorial_done = bool(cfg.get_value("career", "tutorial_done", false))
	bill_period_index = maxi(0, int(cfg.get_value("career", "bill_period_index", 0)))
	bill_owed = maxi(0, int(cfg.get_value("career", "bill_owed", 0)))
	bill_settled = maxi(0, int(cfg.get_value("career", "bill_settled", 0)))
	insurance_streak = maxi(0, int(cfg.get_value("career", "insurance_streak", 0)))
	intro_seen = bool(cfg.get_value("career", "intro_seen", false))
	ng_plus = maxi(0, int(cfg.get_value("career", "ng_plus", 0)))
	var loaded_res := String(cfg.get_value("career", "last_resolution", ""))
	last_resolution = loaded_res if loaded_res in ["escape", "intel", "kill"] else ""
	story_found.clear()
	for raw_story in cfg.get_value("career", "story_found", []):
		var story_id := String(raw_story)
		if story_id != "" and not story_found.has(story_id):
			story_found.append(story_id)
	injuries.clear()
	for raw_inj in cfg.get_value("career", "injuries", []):
		if raw_inj is Dictionary and not (raw_inj as Dictionary).is_empty():
			injuries.append((raw_inj as Dictionary).duplicate(true))
	medical_cover = maxi(0, int(cfg.get_value("career", "medical_cover", 0)))
	deposit = maxi(0, int(cfg.get_value("career", "deposit", 0)))
	# 出击快照：合同是字典，其余是数字/布尔/字符串数组，逐项校验后再收。
	clear_active_run()
	var raw_run: Variant = cfg.get_value("career", "run_contract", {})
	if raw_run is Dictionary:
		run_contract = (raw_run as Dictionary).duplicate(true)
	run_setup_fee = maxi(0, int(cfg.get_value("career", "run_setup_fee", 0)))
	run_deposit = maxi(0, int(cfg.get_value("career", "run_deposit", 0)))
	run_deposit_paid = bool(cfg.get_value("career", "run_deposit_paid", false))
	for raw_policy in cfg.get_value("career", "run_insurance_ids", []):
		run_insurance_ids.append(String(raw_policy))
	run_insurance_premium = maxi(0, int(cfg.get_value("career", "run_insurance_premium", 0)))
	run_gear_value = maxi(0, int(cfg.get_value("career", "run_gear_value", 0)))
	for raw_wid in cfg.get_value("career", "run_weapon_ids", []):
		run_weapon_ids.append(String(raw_wid))
	for raw_key in cfg.get_value("career", "run_slot_keys", []):
		run_slot_keys.append(String(raw_key))
	var raw: Variant = cfg.get_value("career", "last_summary", {})
	last_summary = raw if raw is Dictionary else {}
	ensure_seed()


## 调试用：换种子重排整套随机合同。
func set_seed(value: int) -> void:
	seed_value = maxi(1, value)
	save()
