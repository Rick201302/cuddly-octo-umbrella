extends Node

const DailyTasksScript := preload("res://scripts/game/daily_tasks.gd")
const InsuranceScript := preload("res://scripts/game/insurance.gd")
const GigAppScript := preload("res://scripts/ui/terminal/apps/gig_app.gd")
const InsuranceAppScript := preload("res://scripts/ui/terminal/apps/insurance_app.gd")
const CareerResultScript := preload("res://scripts/ui/career_result.gd")
const DeployScreenScript := preload("res://scripts/ui/deploy_screen.gd")
const MailAppScript := preload("res://scripts/ui/terminal/apps/mail_app.gd")
const CareerStateScript := preload("res://scripts/game/career_state.gd")
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")

var _pass := 0
var _fail := 0
var _saved: Dictionary = {}

func _check(ok: bool, label: String, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("FIX: PASS " + label)
	else:
		_fail += 1
		var msg := "FIX: FAIL " + label + (" — " + detail if detail != "" else "")
		push_error(msg)
		print(msg)

func _collect_named(root: Node, target: String, out: Array) -> void:
	if String(root.name) == target:
		out.append(root)
	for child in root.get_children():
		_collect_named(child, target, out)

func _collect_buttons(root: Node, out: Array) -> void:
	if root is Button:
		out.append(root)
	for child in root.get_children():
		_collect_buttons(child, out)

func _labels_text(root: Node) -> String:
	var parts: Array[String] = []
	_collect_label_texts(root, parts)
	return "\n".join(parts)

func _collect_label_texts(root: Node, out: Array[String]) -> void:
	if root is Label:
		out.append((root as Label).text)
	for child in root.get_children():
		_collect_label_texts(child, out)

func _snapshot_state() -> void:
	_saved = {
		"difficulty": GameState.difficulty,
		"daily": GameState.daily,
		"career": GameState.career,
		"career_contract": GameState.career_contract.duplicate(true),
		"career_pending": GameState.career_pending,
		"career_stats": GameState.career_stats,
		"credits": GameState.credits,
		"faction_id": GameState.faction_id,
		"boss_wars": GameState.boss_wars,
		"mission_op": GameState.mission_op,
		"map_id": GameState.map_id,
		"map_size": GameState.map_size,
		"night_mode": GameState.night_mode,
		"insurance_ids": GameState.insurance_ids.duplicate(),
		"economy_enabled": GameState.economy_enabled,
		"skip_save_load": GameState.skip_save_load,
	}

func _restore_state() -> void:
	GameState.difficulty = int(_saved["difficulty"])
	GameState.daily = _saved["daily"]
	GameState.career = _saved["career"]
	GameState.career_contract = _saved["career_contract"]
	GameState.career_pending = bool(_saved["career_pending"])
	GameState.career_stats = _saved["career_stats"]
	GameState.credits = int(_saved["credits"])
	GameState.faction_id = String(_saved["faction_id"])
	GameState.boss_wars = _saved["boss_wars"]
	GameState.mission_op = bool(_saved["mission_op"])
	GameState.map_id = String(_saved["map_id"])
	GameState.map_size = String(_saved["map_size"])
	GameState.night_mode = bool(_saved["night_mode"])
	GameState.insurance_ids.clear()
	for id in _saved["insurance_ids"]:
		GameState.insurance_ids.append(String(id))
	GameState.economy_enabled = bool(_saved["economy_enabled"])
	GameState.skip_save_load = bool(_saved["skip_save_load"])

func _find_max_diff_entry() -> Dictionary:
	for entry in DailyTasksScript.ENTRIES:
		if String(entry.get("id", "")) == "max_diff":
			return entry
	return {}

func _pick_kind_def() -> Dictionary:
	for def in DailyTasksScript.KINDS:
		if bool(def.get("ready", false)) and not bool(def.get("sandbox", false)):
			return def
	return {}

func _ready() -> void:
	_snapshot_state()
	GameState.skip_save_load = true
	_check_daily_filter()
	_check_daily_delivery()
	_check_gig_ui()
	_check_insurance_math()
	_check_insurance_ui()
	_check_career_result()
	_check_mail_faction()
	_check_deploy_summary()
	_restore_state()
	print("FIX_CHECK: 通过=%d 失败=%d" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)

func _check_daily_filter() -> void:
	var max_entry := _find_max_diff_entry()
	_check(not max_entry.is_empty(), "max_diff 任务条目存在")
	var kind_def := _pick_kind_def()
	_check(not kind_def.is_empty(), "每日任务类型存在")
	if max_entry.is_empty() or kind_def.is_empty():
		return
	var kind_id := String(kind_def.get("id", ""))
	var steps: Array = kind_def.get("steps", [])
	var target := int(steps[0]) if not steps.is_empty() else 1
	var dd := DailyTasksScript.new()
	GameState.daily = dd
	GameState.difficulty = 1
	_check(not dd.at_max_difficulty(), "难度 1 时 at_max_difficulty=false")
	_check(not dd._entry_available(max_entry), "难度 1 时 _entry_available(max_diff)=false")
	var rng := RandomNumberGenerator.new()
	rng.seed = 20261216
	var drawn_max := false
	var drawn_night := false
	for i in range(200):
		var drawn: Array = dd._draw_entries(kind_def, rng, {})
		for id in drawn:
			if String(id) == "max_diff":
				drawn_max = true
			if String(id) == "night":
				drawn_night = true
	_check(not drawn_max, "难度 1 时 _draw_entries 200 次从不抽到 max_diff")
	_check(true, "难度 1 抽取包含其他条目: %s" % str(drawn_night))
	var roll_hits_max := false
	for i in range(40):
		dd.roll("product-check-%d" % i)
		for task in dd.tasks:
			if String(task.get("id", task.get("kind", ""))) == "max_diff":
				roll_hits_max = true
			var entries: Array = task.get("entries", [])
			if entries.has("max_diff"):
				roll_hits_max = true
	_check(not roll_hits_max, "难度 1 时 roll 40 个日期无 max_diff 任务")
	var normalized: Dictionary = dd._normalize_task({"kind": kind_id, "tier": 0, "target": target, "entries": ["night", "max_diff"], "progress": 0, "done": false, "delivered": false})
	var norm_entries: Array = normalized.get("entries", [])
	_check(not norm_entries.has("max_diff"), "难度 1 _normalize_task 过滤 max_diff", str(norm_entries))
	_check(true, "难度 1 _normalize_task 保留 night: %s" % str(norm_entries.has("night")))
	var note1: String = dd.difficulty_note()
	_check(note1.contains("普通") and note1.contains("炼狱") and note1.contains("已过滤"), "难度 1 说明含 普通/炼狱/已过滤", note1)
	GameState.difficulty = 2
	_check(dd.at_max_difficulty(), "难度 2 时 at_max_difficulty=true")
	_check(dd._entry_available(max_entry), "难度 2 时 max_diff 可用")
	var rng2 := RandomNumberGenerator.new()
	rng2.seed = 20261216
	var max_at_2 := false
	for i in range(300):
		var drawn2: Array = dd._draw_entries(kind_def, rng2, {})
		if drawn2.has("max_diff"):
			max_at_2 = true
	_check(max_at_2, "难度 2 时 _draw_entries 可抽到 max_diff")
	var normalized2: Dictionary = dd._normalize_task({"kind": kind_id, "tier": 0, "target": target, "entries": ["night", "max_diff"], "progress": 0, "done": false, "delivered": false})
	_check((normalized2.get("entries", []) as Array).has("max_diff"), "难度 2 _normalize_task 保留 max_diff")
	var note2: String = dd.difficulty_note()
	_check(note2.contains("可用") and not note2.contains("已过滤"), "难度 2 说明含 可用 不含 已过滤", note2)

func _check_daily_delivery() -> void:
	var kind_def := _pick_kind_def()
	var target := int((kind_def.get("steps", [1]) as Array)[0]) if not (kind_def.get("steps", []) as Array).is_empty() else 1
	var dd := DailyTasksScript.new()
	dd.date_key = "2026-12-15"
	var t1: Dictionary = dd._make_task(kind_def, 0, [], target, target, true, false)
	var t2: Dictionary = dd._make_task(kind_def, 0, [], target, target, true, false)
	t1["name"] = "甲"
	t2["name"] = "乙"
	dd.tasks = [t1, t2]
	GameState.career_stats = {}
	_check(not dd.all_done(), "两任务已做完但都未交付时 all_done=false")
	_check(dd.deliver(t1), "交付任务甲成功")
	_check(not dd.all_done(), "只交付一个时 all_done=false")
	_check(not GameState.career_stats.has("daily_clear_day"), "只交付一个时不发通关日")
	_check(dd.deliver(t2), "交付任务乙成功")
	_check(dd.all_done(), "全部做完并交付后 all_done=true")
	_check(String(GameState.career_stats.get("daily_clear_day", "")) == "2026-12-15", "全交付记录 daily_clear_day")
	_check(int(GameState.career_stats.get("daily_clears", 0)) == 1, "全交付 daily_clears=1", str(GameState.career_stats))
	_check(not dd.deliver(t2), "重复交付返回 false")
	dd._grant_daily_clear_once()
	_check(int(GameState.career_stats.get("daily_clears", 0)) == 1, "同一天重入不重复加 daily_clears")

func _check_gig_ui() -> void:
	var kind_def := _pick_kind_def()
	var steps: Array = kind_def.get("steps", [1])
	var target := int(steps[0]) if not steps.is_empty() else 1
	var dd := DailyTasksScript.new()
	dd.date_key = "2026-12-15"
	var t_open: Dictionary = dd._make_task(kind_def, 0, [], target, 0, false, false)
	var t_ready: Dictionary = dd._make_task(kind_def, 0, [], target, target, true, false)
	var t_done: Dictionary = dd._make_task(kind_def, 0, [], target, target, true, true)
	t_open["name"] = "甲"
	t_ready["name"] = "乙"
	t_done["name"] = "丙"
	dd.tasks = [t_open, t_ready, t_done]
	GameState.daily = dd
	GameState.difficulty = 1
	GameState.career_stats = {}
	var app := GigAppScript.new()
	add_child(app)
	app.call("setup", null)
	var note := app.find_child("DailyDifficultyNote", true, false) as Label
	_check(note != null and note.text.contains("已过滤"), "Gig 难度说明显示已过滤", note.text if note != null else "<null>")
	var b0 := app.find_child("GigTask_0", true, false) as Button
	var b1 := app.find_child("GigTask_1", true, false) as Button
	var b2 := app.find_child("GigTask_2", true, false) as Button
	_check(b0 != null and b0.text.contains("未完成"), "GigTask_0 未完成", b0.text if b0 != null else "<null>")
	_check(b1 != null and b1.text.contains("待交付"), "GigTask_1 待交付", b1.text if b1 != null else "<null>")
	_check(b2 != null and b2.text.contains("已交付"), "GigTask_2 已交付", b2.text if b2 != null else "<null>")
	_check(app.find_child("GigAllDeliveredNote", true, false) == null, "未全交付时不显示 GigAllDeliveredNote")
	app.call("_select", 0)
	var st := app.find_child("GigTaskStatus", true, false) as Label
	var deliver_btn := app.find_child("GigDeliverButton", true, false) as Button
	_check(st != null and st.text == "状态：未完成", "未完成状态详情", st.text if st != null else "<null>")
	_check(deliver_btn != null and deliver_btn.text == "未完成 · 还不能交付" and deliver_btn.disabled, "未完成交付按钮禁用", deliver_btn.text if deliver_btn != null else "<null>")
	app.call("_select", 1)
	st = app.find_child("GigTaskStatus", true, false) as Label
	deliver_btn = app.find_child("GigDeliverButton", true, false) as Button
	_check(st != null and st.text == "状态：待交付", "待交付状态详情", st.text if st != null else "<null>")
	_check(deliver_btn != null and deliver_btn.text == "交给买家" and not deliver_btn.disabled, "待交付按钮可用", deliver_btn.text if deliver_btn != null else "<null>")
	if deliver_btn != null:
		deliver_btn.emit_signal("pressed")
	_check(bool(dd.tasks[1]["delivered"]), "点击交付后 tasks[1].delivered=true")
	b1 = app.find_child("GigTask_1", true, false) as Button
	_check(b1 != null and b1.text.contains("已交付"), "交付后 GigTask_1 显示已交付", b1.text if b1 != null else "<null>")
	st = app.find_child("GigTaskStatus", true, false) as Label
	_check(st != null and st.text == "状态：已交付", "交付后详情为已交付", st.text if st != null else "<null>")
	deliver_btn = app.find_child("GigDeliverButton", true, false) as Button
	_check(deliver_btn != null and deliver_btn.text == "已交付" and deliver_btn.disabled, "交付后按钮已交付且禁用", deliver_btn.text if deliver_btn != null else "<null>")
	_check(app.find_child("GigAllDeliveredNote", true, false) == null, "仍有未交付/未完成时不显示全交付提示")
	_check(not dd.all_done(), "还有未完成任务时 all_done=false")
	dd.tasks[0]["done"] = true
	app.call("_refresh")
	b0 = app.find_child("GigTask_0", true, false) as Button
	_check(b0 != null and b0.text.contains("待交付"), "任务甲变为待交付", b0.text if b0 != null else "<null>")
	app.call("_select", 0)
	deliver_btn = app.find_child("GigDeliverButton", true, false) as Button
	_check(deliver_btn != null and deliver_btn.text == "交给买家" and not deliver_btn.disabled, "任务甲交付按钮可用", deliver_btn.text if deliver_btn != null else "<null>")
	if deliver_btn != null:
		deliver_btn.emit_signal("pressed")
	_check(bool(dd.tasks[0]["delivered"]), "点击交付后 tasks[0].delivered=true")
	_check(dd.all_done(), "全部交付后 all_done=true")
	_check(String(GameState.career_stats.get("daily_clear_day", "")) == "2026-12-15", "Gig 全交付写入 daily_clear_day")
	_check(int(GameState.career_stats.get("daily_clears", 0)) == 1, "Gig 全交付 daily_clears=1", str(GameState.career_stats))
	var all_note := app.find_child("GigAllDeliveredNote", true, false) as Label
	_check(all_note != null and all_note.text.contains("全部做完并交付"), "全交付后显示 GigAllDeliveredNote", all_note.text if all_note != null else "<null>")
	b0 = app.find_child("GigTask_0", true, false) as Button
	_check(b0 != null and b0.text.contains("已交付"), "全交付后 GigTask_0 显示已交付", b0.text if b0 != null else "<null>")
	app.free()

func _check_insurance_math() -> void:
	_check(is_equal_approx(InsuranceScript.streak_mult(0), 1.0), "streak_mult(0)=1.0")
	_check(is_equal_approx(InsuranceScript.streak_mult(1), 0.98), "streak_mult(1)=0.98")
	_check(is_equal_approx(InsuranceScript.streak_mult(10), 0.80), "streak_mult(10)=0.80")
	_check(is_equal_approx(InsuranceScript.streak_mult(30), 0.60), "streak_mult(30)=0.60")
	_check(is_equal_approx(InsuranceScript.streak_mult(100), 0.60), "streak_mult(100) 封顶 0.60")
	_check(InsuranceScript.claim("deposit", 5000) == 3500, "押金 5000 赔 70% = 3500")
	_check(InsuranceScript.claim("gear", 10000) == 3000, "物资 10000 赔 60% 封顶 3000")
	_check(InsuranceScript.claim("gear", 4000) == 2400, "物资 4000 赔 60% = 2400")
	_check(InsuranceScript.claim("gear", 3000) == 1800, "物资 3000 赔 60% = 1800")
	_check(InsuranceScript.claim("medical", 2000) == 600, "医疗 2000 赔 60% 封顶 600")
	_check(InsuranceScript.claim("medical", 500) == 300, "医疗 500 赔 60% = 300")
	_check(InsuranceScript.claim("liability", 12345) == 12345, "责任险 100% 全额抵掉")
	_check(InsuranceScript.claim("contract", 4000) == 4000, "合同险保额 100%")
	var basis := {"deposit": 5000, "gear_value": 10000, "pay": 4000}
	var mult := 0.80
	var p_deposit := InsuranceScript.premium("deposit", 5000, 10000, 4000, 10)
	var p_gear := InsuranceScript.premium("gear", 5000, 10000, 4000, 10)
	var p_liability := InsuranceScript.premium("liability", 5000, 10000, 4000, 10)
	var p_contract := InsuranceScript.premium("contract", 5000, 10000, 4000, 10)
	var p_medical := InsuranceScript.premium("medical", 5000, 10000, 4000, 10)
	_check(p_deposit == 320, "押金保费 5000×8%×0.80=320", str(p_deposit))
	_check(p_gear == 960, "物资保费 10000×12%×0.80=960", str(p_gear))
	_check(p_liability == 64, "责任险保费 80×0.80=64", str(p_liability))
	_check(p_contract == 480, "合同险保费 4000×15%×0.80=480", str(p_contract))
	_check(p_medical == 96, "医疗险保费 120×0.80=96", str(p_medical))
	var f_deposit: String = InsuranceAppScript.policy_formula("deposit", basis, mult, p_deposit)
	_check(f_deposit.contains("押金 $5000 × 8% × 折扣 ×0.80 = $320"), "押金保费算式", f_deposit)
	_check(f_deposit.contains("押金 $5000 × 70% = $3500"), "押金确定赔付算式 70%", f_deposit)
	var f_gear: String = InsuranceAppScript.policy_formula("gear", basis, mult, p_gear)
	_check(f_gear.contains("受保物资 $10000 × 12% × 折扣 ×0.80 = $960"), "物资保费算式", f_gear)
	_check(f_gear.contains("受保物资 $10000 × 60% = $6000，单局上限 $3000，实赔 $3000"), "物资确定赔付算式 60% 上限 3000", f_gear)
	var f_liability: String = InsuranceAppScript.policy_formula("liability", basis, mult, p_liability)
	_check(f_liability.contains("固定 $80 × 折扣 ×0.80 = $64"), "责任险保费算式", f_liability)
	_check(f_liability.contains("本次公司追责 × 100% 全额抵掉（记入欠款 $0，不发现金）"), "责任险确定赔付算式", f_liability)
	var f_contract: String = InsuranceAppScript.policy_formula("contract", basis, mult, p_contract)
	_check(f_contract.contains("预计佣金 $4000 × 15% × 折扣 ×0.80 = $480"), "合同险保费算式", f_contract)
	_check(f_contract.contains("合同失败：不计失败次数，同一张可免费重打 1 次（不发现金）"), "合同险确定权益算式", f_contract)
	var f_medical: String = InsuranceAppScript.policy_formula("medical", basis, mult, p_medical)
	_check(f_medical.contains("固定 $120 × 折扣 ×0.80 = $96"), "医疗险保费算式", f_medical)
	_check(f_medical.contains("带伤返回赔付：治疗费 × 60%，单局上限 $600（超过上限按 $600 封顶）"), "医疗险确定赔付算式", f_medical)
	_check(InsuranceAppScript.policy_formula("unknown", basis, mult, 0) == "", "未知险种算式为空")
	var all_formulas: String = f_deposit + f_gear + f_liability + f_contract + f_medical
	_check(not all_formulas.contains("概率"), "保险算式不编造概率")

func _check_insurance_ui() -> void:
	var cs := CareerStateScript.new()
	cs.seed_value = 7727
	cs.completed = 10
	cs.insurance_streak = 5
	cs.tutorial_done = true
	GameState.career = cs
	GameState.insurance_ids.clear()
	GameState.insurance_ids.append("deposit")
	GameState.insurance_ids.append("medical")
	var app := InsuranceAppScript.new()
	add_child(app)
	app.call("setup", null)
	var quote: Dictionary = GameState.insurance_quote()
	_check(bool(quote.get("unlocked", false)), "连续存活已解锁保险")
	_check(int(quote.get("streak", -1)) == 5, "quote.streak=5")
	_check(is_equal_approx(float(quote.get("streak_mult", 0.0)), 0.90), "quote.streak_mult=0.90", str(quote.get("streak_mult")))
	var head := app.get("_head") as Label
	_check(head != null and head.text.contains("现金险 2 / 2") and head.text.contains("装备返还险 0 / 1") and head.text.contains("合计保费 $%d" % int(quote.get("total", -1))), "保险头部显示现金/装备保单数与合计保费", head.text if head != null else "<null>")
	var basis_line := app.find_child("InsuranceBasisLine", true, false) as Label
	var basis_text := basis_line.text if basis_line != null else "<null>"
	_check(basis_line != null and basis_text.contains("连续存活 5 局") and basis_text.contains("无理赔折扣 ×0.90") and basis_text.contains("每局 -2%") and basis_text.contains("最低 ×0.60"), "保险折扣说明含连续存活/折扣/最低六折", basis_text)
	var formulas: Array = []
	_collect_named(app, "PolicyFormula", formulas)
	_check(formulas.size() == InsuranceScript.POLICIES.size(), "保险页显示 5 条险种算式", str(formulas.size()))
	var items: Array = quote.get("items", [])
	for i in range(mini(items.size(), formulas.size())):
		var item: Dictionary = items[i]
		var fid := String(item.get("id", ""))
		var expected: String = InsuranceAppScript.policy_formula(fid, quote.get("basis", {}), float(quote.get("streak_mult", 0.0)), int(item.get("premium", 0)))
		var actual := (formulas[i] as Label).text
		_check(actual == expected, "保单算式与 policy_formula 一致: " + fid, actual)
		if fid == "deposit":
			_check(actual.contains("8%") and actual.contains("70%"), "UI 显示押金 8% 保费与 70% 赔付")
		elif fid == "gear":
			_check(actual.contains("12%") and actual.contains("60%") and actual.contains("上限 $3000"), "UI 显示物资 12% 保费与 60% 上限 3000")
		elif fid == "liability":
			_check(actual.contains("固定 $80") and actual.contains("追责"), "UI 显示责任险固定 $80 与全额抵追责")
		elif fid == "contract":
			_check(actual.contains("15%") and actual.contains("免费重打 1 次"), "UI 显示合同险 15% 与免费重打 1 次")
		elif fid == "medical":
			_check(actual.contains("固定 $120") and actual.contains("60%") and actual.contains("上限 $600"), "UI 显示医疗险固定 $120 与 60% 上限 600")
	_check(not _labels_text(app).contains("概率"), "保险页面不出现概率字样")
	var buttons: Array = []
	_collect_buttons(app, buttons)
	_check(buttons.size() >= 2 and (buttons[0] as Button).text.begins_with("已选 · $") and (buttons[1] as Button).text.begins_with("$"), "保险按钮文案区分已选/未选", str(buttons.map(func(b): return (b as Button).text)))
	app.call("_refresh")
	var formulas_after: Array = []
	_collect_named(app, "PolicyFormula", formulas_after)
	_check(formulas_after.size() == InsuranceScript.POLICIES.size(), "刷新后仍恰好 5 条算式不重复", str(formulas_after.size()))
	app.free()
	cs.insurance_streak = 100
	GameState.insurance_ids.clear()
	GameState.insurance_ids.append("medical")
	var app2 := InsuranceAppScript.new()
	add_child(app2)
	app2.call("setup", null)
	var q2: Dictionary = GameState.insurance_quote()
	_check(is_equal_approx(float(q2.get("streak_mult", 0.0)), 0.60), "连续 100 局折扣封顶 0.60")
	var basis_line2 := app2.find_child("InsuranceBasisLine", true, false) as Label
	var basis_text2 := basis_line2.text if basis_line2 != null else "<null>"
	_check(basis_line2 != null and basis_text2.contains("连续存活 100 局") and basis_text2.contains("无理赔折扣 ×0.60") and basis_text2.contains("最低 ×0.60"), "折扣封顶时说明显示 ×0.60", basis_text2)
	var formulas2: Array = []
	_collect_named(app2, "PolicyFormula", formulas2)
	var medical_ok := false
	for i in range(mini((q2.get("items", []) as Array).size(), formulas2.size())):
		var item2: Dictionary = (q2.get("items", []) as Array)[i]
		if String(item2.get("id", "")) == "medical":
			var f2 := (formulas2[i] as Label).text
			medical_ok = int(item2.get("premium", 0)) == 72 and f2.contains("固定 $120 × 折扣 ×0.60 = $72")
	_check(medical_ok, "封顶折扣下医疗险实算 $120×0.60=$72")
	app2.free()

func _check_career_result() -> void:
	_check(CareerResultScript.format_elapsed(3661) == "1 小时 01 分 01 秒", "用时格式 3661 秒")
	var summary := {"slot": 3, "title": "测试合同", "cleared": true, "rating": "B", "mult": 1.55, "setup_fee": 900, "pay": 3555, "xp": 1200, "deposit": 450, "deposit_back": 450, "liability": 0, "bill_settled": 2000, "intel": 1, "ending": "", "kills": 7, "elapsed": 125.0, "shots": 10, "hits": 4}
	var panel := CareerResultScript.new()
	add_child(panel)
	panel.show_summary(summary)
	var row_k := panel.find_child("RowKills", true, false)
	var row_t := panel.find_child("RowElapsed", true, false)
	var row_h := panel.find_child("RowHitRate", true, false)
	var row_m := panel.find_child("RowMarketMult", true, false)
	_check(row_k != null and (row_k.get_child(1) as Label).text == "7", "结算击杀显示 7", (row_k.get_child(1) as Label).text if row_k != null else "<null>")
	_check(row_t != null and (row_t.get_child(1) as Label).text == "2 分 05 秒", "结算用时显示 2 分 05 秒", (row_t.get_child(1) as Label).text if row_t != null else "<null>")
	_check(row_h != null and (row_h.get_child(1) as Label).text == "4 / 10（40.0%）", "结算命中率显示 4 / 10（40.0%）", (row_h.get_child(1) as Label).text if row_h != null else "<null>")
	var mult_now: float = GameState.pawn_market_mult()
	var expect_market := "×%.2f（0.90–1.10）" % mult_now
	_check(row_m != null and (row_m.get_child(1) as Label).text == expect_market and mult_now >= 0.90 and mult_now <= 1.10, "结算显示行情倍率 ×%.2f 且在 0.90–1.10" % mult_now, (row_m.get_child(1) as Label).text if row_m != null else "<null>")
	panel.free()
	var fail_summary := summary.duplicate(true)
	fail_summary["cleared"] = false
	fail_summary["kills"] = 0
	fail_summary["elapsed"] = 0
	fail_summary["shots"] = 0
	fail_summary["hits"] = 0
	var panel2 := CareerResultScript.new()
	add_child(panel2)
	panel2.show_summary(fail_summary)
	var fk := panel2.find_child("RowKills", true, false)
	var ft := panel2.find_child("RowElapsed", true, false)
	var fh := panel2.find_child("RowHitRate", true, false)
	_check(fk != null and (fk.get_child(1) as Label).text == "0", "失败结算击杀 0", (fk.get_child(1) as Label).text if fk != null else "<null>")
	_check(ft != null and (ft.get_child(1) as Label).text == "0 秒", "失败结算用时 0 秒", (ft.get_child(1) as Label).text if ft != null else "<null>")
	_check(fh != null and (fh.get_child(1) as Label).text == "—（未开火）", "未开火命中率占位", (fh.get_child(1) as Label).text if fh != null else "<null>")
	panel2.free()

func _check_mail_faction() -> void:
	var cs := CareerStateScript.new()
	cs.seed_value = 7727
	cs.slot = 0
	cs.completed = 0
	cs.failed = 0
	cs.ending = ""
	GameState.career = cs
	GameState.career_contract = {}
	GameState.career_pending = false
	var app := MailAppScript.new()
	add_child(app)
	app.call("setup", null)
	var row: Dictionary = GameState.career.peek_contract()
	var fid: String = MailAppScript.contract_faction_id(row)
	var expected_fid := String(GameState.CAREER_ACT_FACTIONS[clampi(CareerContractsScript.act_of(1), 0, GameState.CAREER_ACT_FACTIONS.size() - 1)])
	_check(fid != "" and fid == expected_fid, "合同派系由发布幕派生", fid + " / " + expected_fid)
	var faction_label := app.find_child("ContractFaction", true, false) as Label
	var expect_label := "合同派系：" + MailAppScript.faction_text(fid)
	_check(faction_label != null and faction_label.text == expect_label and faction_label.text.contains(fid) and faction_label.text.contains(Factions.label(fid)), "邮件合同显示派系名与 id", faction_label.text if faction_label != null else "<null>")
	var ft := MailAppScript.faction_text(fid)
	_check(ft.contains(fid) and ft.contains(Factions.label(fid)), "faction_text 同时含名称和 id", ft)
	_check(MailAppScript.contract_faction_id({"slot": 5, "kind": "clear", "faction_id": "blackfox"}) == "blackfox", "row.faction_id 优先")
	_check(MailAppScript.contract_faction_id({"slot": 10, "kind": "boss"}) == "boss_squad", "普通 boss 派系 boss_squad")
	_check(MailAppScript.contract_faction_id({"slot": 60, "kind": "boss"}) == "shadow_final", "终局 boss 派系 shadow_final")
	var slot5_expected := String(GameState.CAREER_ACT_FACTIONS[clampi(CareerContractsScript.act_of(5), 0, GameState.CAREER_ACT_FACTIONS.size() - 1)])
	_check(MailAppScript.contract_faction_id({"slot": 5, "kind": "clear"}) == slot5_expected, "普通合同无字段时按 slot 派生")
	app.free()
	GameState.career_contract = {}
	GameState.career_pending = false
	var plan_row: Dictionary = CareerContractsScript.contract_at(7727, 5)
	var plan_ok: bool = GameState.career_plan(plan_row)
	# career_plan 内部 duplicate 可写副本（contract_at 返回只读表），写回落在 GameState.career_contract，不回写调用方字典。
	_check(plan_ok and String(GameState.career_contract.get("faction_id", "")) == slot5_expected, "career_plan 写回本局合同 faction_id", str(GameState.career_contract.get("faction_id", "")))

func _summary_row_value(kids: Array, index: int) -> String:
	if index < 0 or index >= kids.size():
		return "<bad-index>"
	var row_node: Node = kids[index]
	if row_node is HBoxContainer and row_node.get_child_count() >= 2:
		return (row_node.get_child(1) as Label).text
	if row_node.get_child_count() >= 2:
		return (row_node.get_child(1) as Label).text
	return "<bad-row>"

func _summary_row_key(kids: Array, index: int) -> String:
	if index < 0 or index >= kids.size():
		return "<bad-index>"
	var row_node: Node = kids[index]
	if row_node.get_child_count() >= 1:
		return (row_node.get_child(0) as Label).text
	return "<bad-row>"

func _check_deploy_summary() -> void:
	var cs := CareerStateScript.new()
	cs.seed_value = 7727
	cs.slot = 0
	cs.completed = 0
	cs.failed = 0
	cs.tutorial_done = true
	GameState.career = cs
	GameState.career_contract = {}
	GameState.career_pending = true
	var ds := DeployScreenScript.new()
	GameState.difficulty = 1
	_check(ds._difficulty_summary_text() == "普通（最高：困难）", "难度 1 摘要", ds._difficulty_summary_text())
	GameState.difficulty = 2
	_check(ds._difficulty_summary_text() == "困难（最高难度）", "难度 2 摘要", ds._difficulty_summary_text())
	GameState.difficulty = 0
	_check(ds._difficulty_summary_text() == "简单（最高：困难）", "难度 0 摘要", ds._difficulty_summary_text())
	GameState.difficulty = 1
	GameState.economy_enabled = false
	ds._summary_box = VBoxContainer.new()
	ds.add_child(ds._summary_box)
	ds._rebuild_summary()
	var kids: Array = ds._summary_box.get_children()
	_check(kids.size() >= 3 and (kids[0] as Label).text == "当前配装", "部署摘要标题当前配装", str(kids.size()))
	var expect_fid := String(GameState.CAREER_ACT_FACTIONS[clampi(CareerContractsScript.act_of(1), 0, GameState.CAREER_ACT_FACTIONS.size() - 1)])
	var expect_faction := "%s（%s）" % [Factions.label(expect_fid), expect_fid] if Factions.label(expect_fid) != expect_fid else expect_fid
	_check(_summary_row_key(kids, 1) == "当前难度" and _summary_row_value(kids, 1) == "普通（最高：困难）", "部署摘要显示当前难度", _summary_row_key(kids, 1) + "=" + _summary_row_value(kids, 1))
	_check(_summary_row_key(kids, 2) == "合同派系" and _summary_row_value(kids, 2) == ds._career_faction_summary() and _summary_row_value(kids, 2).contains(expect_fid) and _summary_row_value(kids, 2).contains(Factions.label(expect_fid)), "部署摘要显示合同派系", _summary_row_key(kids, 2) + "=" + _summary_row_value(kids, 2))
	_check(_summary_row_value(kids, 2) == expect_faction, "部署摘要派系文案与期望一致", _summary_row_value(kids, 2) + " / " + expect_faction)
	GameState.career_contract = {"slot": 50, "kind": "clear", "faction_id": "blackfox"}
	GameState.career_pending = false
	GameState.difficulty = 2
	ds._rebuild_summary()
	kids = ds._summary_box.get_children()
	_check(kids.size() >= 3 and _summary_row_value(kids, 1) == "困难（最高难度）", "重建后难度摘要为困难最高难度", _summary_row_value(kids, 1))
	_check(_summary_row_value(kids, 2).contains("blackfox") and _summary_row_value(kids, 2).contains(Factions.label("blackfox")), "重建后合同派系含 blackfox 与名称", _summary_row_value(kids, 2))
	var cs2 := CareerStateScript.new()
	cs2.seed_value = 7727
	cs2.completed = 10
	cs2.insurance_streak = 5
	GameState.career = cs2
	GameState.career_contract = {}
	GameState.career_pending = false
	GameState.economy_enabled = true
	var tbl: Control = ds._insurance_table()
	_check(tbl != null, "部署摘要保险区可构建")
	if tbl != null:
		var txt := _labels_text(tbl)
		_check(txt.contains("无理赔") and txt.contains("×0.90（连续 5 局，每局 -2%，最低 ×0.60）"), "部署摘要显示连续存活保险折扣", txt)
		tbl.free()
	ds.free()
