extends Node
## 生涯 60 张合同的灰测：数据面多种子校验 + 三套玩法档案的完整模拟。
## 跑法：godot --headless --path . res://dev/career_gray_run.tscn
## 只读数据、不写存档（skip_save_load），报告写到 dev/career_gray_report.md。

const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const CareerStateScript := preload("res://scripts/game/career_state.gd")
const ProgressionScript := preload("res://scripts/game/progression.gd")
const StoryItemsScript := preload("res://scripts/game/story_items.gd")
const InsuranceScript := preload("res://scripts/game/insurance.gd")

const SEEDS := [7727, 991, 20260111, 4242, 315]
const REPORT_PATH := "res://dev/career_gray_report.md"

var _failed := 0
var _issues: Array[String] = []
var _lines: Array[String] = []


func _ready() -> void:
	GameState.skip_save_load = true
	await get_tree().process_frame
	_say("# 生涯 60 合同灰测报告")
	_say("")
	_check_contract_table()
	await _run_profiles()
	_say("")
	if _failed == 0:
		_say("结论：失败=0")
	else:
		_say("结论：失败=%d" % _failed)
		for issue in _issues:
			_say("- " + issue)
	_write_report()
	print("GRAY: 失败=%d" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)


func _say(line: String) -> void:
	_lines.append(line)
	print("GRAY: " + line)


func _expect(label: String, ok: bool, actual: Variant = "") -> void:
	if not ok:
		_failed += 1
		_issues.append("%s（实际 %s）" % [label, str(actual)])
		print("GRAY: 失败 · %s（实际 %s）" % [label, str(actual)])


func _write_report() -> void:
	var f := FileAccess.open(REPORT_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string("\n".join(_lines) + "\n")
	f.close()


# ---------------------------------------------------------------- 数据面

func _check_contract_table() -> void:
	_say("## 一、合同数据面")
	var total := 0
	var max_intel := 0
	for seed_value in SEEDS:
		var intel_count := 0
		var kinds := {}
		var maps := {}
		var slots_seen := {}
		for slot in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
			var c := CareerContractsScript.contract_at(int(seed_value), slot)
			total += 1
			_expect("seed %d slot %d 合同非空" % [seed_value, slot], not c.is_empty(), c)
			if c.is_empty():
				continue
			_expect("seed %d slot %d 序号一致" % [seed_value, slot], int(c.get("slot", 0)) == slot,
				c.get("slot", 0))
			_expect("seed %d slot %d 幕次正确" % [seed_value, slot],
				int(c.get("act", -1)) == CareerContractsScript.act_of(slot), c.get("act", -1))
			_expect("seed %d slot %d 标题非空" % [seed_value, slot],
				String(c.get("title", "")) != "", c.get("title", ""))
			var kind := String(c.get("kind", ""))
			_expect("seed %d slot %d 目标类型已知" % [seed_value, slot],
				CareerContractsScript.KINDS.has(kind), kind)
			kinds[kind] = int(kinds.get(kind, 0)) + 1
			_expect("seed %d slot %d 评级已知" % [seed_value, slot],
				CareerContractsScript.RATING_MULT.has(String(c.get("rating", ""))), c.get("rating", ""))
			_expect("seed %d slot %d 经验为正" % [seed_value, slot], int(c.get("xp", 0)) > 0, c.get("xp", 0))
			_expect("seed %d slot %d 场景可解析" % [seed_value, slot],
				String(CareerContractsScript.scene_of(c).get("map_id", "")) != "", c.get("map", ""))
			maps[String(c.get("map", ""))] = true
			slots_seen[slot] = true
			if bool(c.get("intel", false)):
				intel_count += 1
			if slot <= CareerContractsScript.TRAINING_COUNT:
				_expect("seed %d slot %d 训练合同不给钱" % [seed_value, slot],
					int(c.get("pay", 0)) == 0, c.get("pay", 0))
			else:
				_expect("seed %d slot %d 非训练合同有佣金" % [seed_value, slot],
					int(c.get("pay", 0)) > 0, c.get("pay", 0))
		_expect("seed %d 60 张不重号" % seed_value, slots_seen.size() == CareerContractsScript.CONTRACT_TOTAL,
			slots_seen.size())
		max_intel = maxi(max_intel, intel_count)
		_say("- seed %d：60 张 / 情报合同 %d 张 / 地图 %d 张 / 目标类型 %d 种" % [
			seed_value, intel_count, maps.size(), kinds.size()])

	var need := CareerContractsScript.INTEL_TOTAL
	_expect("每个种子都能凑齐情报结局所需（≥%d 张情报合同）" % need, max_intel >= need, max_intel)
	_say("- 合计校验 %d 张合同；单种子情报合同最多 %d 张，结局 C 需要 %d 份" % [total, max_intel, need])

	# 顺序与确定性：同一种子取两次必须完全一致。
	var a := CareerContractsScript.contract_at(7727, 33)
	var b := CareerContractsScript.contract_at(7727, 33)
	_expect("合同生成确定性", String(a.get("title", "")) == String(b.get("title", "")),
		"%s vs %s" % [a.get("title", ""), b.get("title", "")])
	_expect("固定骨架 10 是斩首" , String(CareerContractsScript.contract_at(991, 10).get("kind", "")) == "boss",
		CareerContractsScript.contract_at(991, 10).get("kind", ""))
	_expect("固定骨架 60 是侦察", String(CareerContractsScript.contract_at(991, 60).get("kind", "")) == "recon",
		CareerContractsScript.contract_at(991, 60).get("kind", ""))


# ---------------------------------------------------------------- 玩法模拟

func _run_profiles() -> void:
	_say("")
	_say("## 二、三套玩法档案的完整生涯模拟")
	_say("")
	var careful: Dictionary = await _simulate("稳健", {
		"fees": [300, 600, 900, 1200],
		"fails": [6, 23, 41],
		"insurance": ["liability", "gear"],
		"intel_rate": 0.95,
		"story_rate": 1.0,
		"loot": 2,
	})
	var normal: Dictionary = await _simulate("普通", {
		"fees": [600, 1200, 1800, 2400],
		"fails": [11, 30, 47],
		"insurance": ["contract"],
		"intel_rate": 0.8,
		"story_rate": 0.6,
		"loot": 1,
	})
	var risky: Dictionary = await _simulate("冒险", {
		"fees": [900, 1800, 2700, 3600],
		"fails": [7, 22, 38, 50],
		"insurance": [],
		"intel_rate": 0.7,
		"story_rate": 0.35,
		"loot": 3,
	})
	_expect("稳健档跑满 60 张", int(careful["completed"]) == 60, careful["completed"])
	_expect("普通档跑满 60 张", int(normal["completed"]) == 60, normal["completed"])
	_expect("冒险档跑满 60 张", int(risky["completed"]) == 60, risky["completed"])
	_expect("稳健档打出结局", String(careful["ending"]) != "", careful["ending"])
	_expect("普通档打出结局", String(normal["ending"]) != "", normal["ending"])
	_expect("冒险档打出结局", String(risky["ending"]) != "", risky["ending"])
	_expect("稳健档情报结局 C", String(careful["ending"]) == "C", careful["ending"])
	_expect("稳健档现金为正", int(careful["cash"]) > 0, careful["cash"])


func _reset_career() -> void:
	GameState.career_abort()
	GameState.career.reset_fields()
	GameState.career.set_seed(7727)
	GameState.career.slot = 0
	GameState.credits = 18000
	GameState.profile.level = 1
	GameState.profile.xp = 0
	GameState.inventory.clear()
	GameState._damaged_counts = {}
	GameState.insurance_clear()


func _simulate(name: String, cfg: Dictionary) -> Dictionary:
	_reset_career()
	var fees: Array = cfg["fees"]
	var fails: Array = cfg["fails"]
	var ins: Array = cfg["insurance"]
	var intel_rate: float = float(cfg["intel_rate"])
	var story_rate: float = float(cfg["story_rate"])
	var loot_rate: int = int(cfg["loot"])
	var attempts := 0
	var cleared_count := 0
	var failed_count := 0
	var retried := 0
	var total_pay := 0
	var total_fee := 0
	var total_deposit := 0
	var total_premium := 0
	var total_claims := 0
	var total_bill := 0
	var total_liability := 0
	var intel_got := 0
	var story_got := 0
	var min_cash := 999999
	var max_level := 1
	var deposit_refund_mismatch := 0
	var pay_mismatch := 0
	var negative_cash := 0
	var expected_failed := 0
	var pay_by_act := [0, 0, 0, 0]
	var fee_by_act := [0, 0, 0, 0]
	var fail_slots_used := []
	while not GameState.career.is_finished() and attempts < 90:
		attempts += 1
		var contract := GameState.career.peek_contract()
		if contract.is_empty():
			break
		var slot := int(contract.get("slot", 0))
		var act := clampi(int(contract.get("act", 0)), 0, 3)
		var fee: int = 0 if slot <= CareerContractsScript.TRAINING_COUNT else int(fees[mini(act, fees.size() - 1)])
		GameState.career_plan(contract)
		# 部署台先勾保单，再出击。
		GameState.insurance_clear()
		for pid in ins:
			if GameState.insurance_unlocked():
				GameState.insurance_toggle(String(pid))
		GameState.career_begin(fee)
		var premium := GameState.insurance_premium()
		var deposit_actual := int(GameState.career_deposit)
		var deposit_due := deposit_actual
		if not GameState.can_afford(GameState.deploy_total_cost() + deposit_due):
			_failed += 1
			_issues.append("%s：第 %d 张资金不足，无法出击（现金 %d，需 %d）" % [
				name, slot, GameState.credits, GameState.deploy_total_cost() + deposit_due])
			print("GRAY: %s 第 %d 张资金不足" % [name, slot])
			break
		GameState.charge_deployment()
		GameState.career_charge_deposit()
		total_fee += int(GameState.career_setup_fee)
		total_deposit += deposit_actual
		total_premium += premium
		var cleared := not fails.has(slot)
		if not cleared:
			fails.erase(slot)  # 只失败一次，重打这一单就算过
		# 局内行为：情报按概率带走，档案翻到就收，尸体上摸点战利品。
		GameState.career_run_intel = bool(contract.get("intel", false)) and randf() <= intel_rate
		if cleared and intel_rate > 0.0:
			var story_items := StoryItemsScript.items_for_slot(GameState.career.seed_value, slot)
			if not story_items.is_empty() and randf() <= story_rate:
				var item := story_items[0]
				if GameState.career_collect_story(String(item.get("id", ""))):
					story_got += 1
		if cleared:
			for i in loot_rate:
				GameState.add_item("bandage", 1)
		var res := GameState.career_settle(cleared)
		if cleared:
			cleared_count += 1
			total_pay += int(res.get("pay", 0))
			pay_by_act[act] += int(res.get("pay", 0))
			_expect("%s 第 %d 张押金按额退回" % [name, slot],
				int(res.get("deposit_back", 0)) == deposit_actual,
				"%d vs %d" % [res.get("deposit_back", 0), deposit_actual])
			var expect_pay: int = CareerContractsScript.settle_pay(int(res.get("setup_fee", 0)),
				String(res.get("rating", "D"))) if bool(contract.get("random", true)) else int(contract.get("pay", 0))
			if slot <= CareerContractsScript.TRAINING_COUNT:
				expect_pay = 0
			if int(res.get("pay", 0)) != expect_pay:
				pay_mismatch += 1
			if GameState.career.intel_found > intel_got:
				intel_got = GameState.career.intel_found
		else:
			failed_count += 1
			retried += 1
			if not ins.has("contract") or not GameState.insurance_unlocked():
				expected_failed += 1
			fail_slots_used.append(slot)
			total_liability += int(res.get("liability", 0))
		fee_by_act[act] += int(res.get("setup_fee", 0))
		total_claims += int(res.get("insurance_claim", 0))
		total_bill += int(res.get("bill_settled", 0))
		if GameState.credits < 0:
			negative_cash += 1
		min_cash = mini(min_cash, GameState.credits)
		max_level = maxi(max_level, int(GameState.profile.level))
	_expect("%s 从未出现负现金" % name, negative_cash == 0, negative_cash)
	_expect("%s 押金与退款逐单对齐" % name, deposit_refund_mismatch == 0, deposit_refund_mismatch)
	_expect("%s 佣金公式逐单对齐" % name, pay_mismatch == 0, pay_mismatch)
	_expect("%s 失败次数只计未投保的失败" % name, int(GameState.career.failed) == expected_failed,
		"%d vs %d" % [GameState.career.failed, expected_failed])
	_say("### %s（整备费 %s，失败点 %s，保单 %s）" % [name, str(fees), str(fails),
		str(ins) if not ins.is_empty() else "无"])
	_say("- 出击 %d 次，完成 %d 张，失败 %d 次（重打 %d 次）；现金 %d（最低 %d）" % [
		attempts, cleared_count, failed_count, retried, GameState.credits, min_cash])
	_say("- 整备费合计 $%d，押金合计 $%d，保费合计 $%d，理赔 $%d，账单划走 $%d，责任扣款 $%d" % [
		total_fee, total_deposit, total_premium, total_claims, total_bill, total_liability])
	_say("- 佣金合计 $%d（%s）；情报 %d/%d，档案 %d/%d；等级 %d；结局 %s" % [
		total_pay, str(pay_by_act),
		GameState.career.intel_found, CareerContractsScript.INTEL_TOTAL,
		GameState.career.story_found.size(), StoryItemsScript.TOTAL,
		int(GameState.profile.level), GameState.career.ending])
	_say("- 结局正文段落：%d 段" % CareerContractsScript.epilogue_of(GameState.career.ending).size())
	_say("")
	return {
		"attempts": attempts, "completed": GameState.career.completed,
		"failed": GameState.career.failed, "cash": GameState.credits,
		"ending": GameState.career.ending, "level": int(GameState.profile.level),
		"intel": GameState.career.intel_found, "story": GameState.career.story_found.size(),
		"pay": total_pay, "fee": total_fee, "premium": total_premium,
		"claims": total_claims, "bill": total_bill,
	}
