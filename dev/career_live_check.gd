extends Node
## 真实引擎生涯回归入口（只读式验证，不写真实 user 存档）。
##
## 每张合同都走真实主场景链路：
##   GameState.career_plan() -> main.tscn -> DeployScreen(headless 自动 _deploy)
##   -> main._on_deployed()(career_begin / 扣整备费与押金) -> MissionDirector.start()
##   -> 真实 MissionDirector 引擎处理目标 / 撤离倒计时(_update_extraction，约 12.5 秒)
##   -> mission_ended -> main._settle() -> GameState.career_settle() -> CareerResult 面板
##
## 测试替身边界（重要）：
##   * 目标推进使用 MissionDirector._complete_objective(index)（导演级推进）：它跳过清怪、
##     靠近按住 F、QTE 等输入操作，不是真实玩家输入/真实战斗；但保留导演自身的完整状态联动
##     （career_run_intel 写入、可选目标奖金、必需目标清零后自动进入撤离等）。
##   * 终局（slot 60）用导演级推进跳过 180 秒真实守点，只验证 holdout 完成后弹三选一、
##     面板按钮可用性、选「叫船撤离/摊开情报」后的扣费/结局映射；不验证 180 秒实时守点。
##   * 玩家传输到撤离区、人质传输到撤离区是测试定位捷径；撤离倒计时本身由引擎按帧真实累计。
##   * 失败分支（--include-fail）调用 Player._die() 触发真实死亡信号与 main._settled(false) 账务。
##
## 存档隔离：_ready 先设 GameState.skip_save_load = true，CareerState/GameProfile 等的 save()
## 均以此短路；main._settle 的写盘分支也要求非 headless 且未 skip。本脚本不读写真实存档文件。
##
## 用法（自定义参数写在 -- 之后）：
##   godot --headless --path . res://dev/career_live_check.tscn -- [--seed=7727] [--slots=2,6,10,60]
##   常用参数：
##     --slot=N / --slots=2,6,60   指定合同槽位（1..60）
##     --all                        1..60 全量（训练 1/3/4 与未覆盖机制会明确 SKIP）
##     --count=N                    只跑选中列表的前 N 个
##     --timeout=秒                 进程内看门狗总超时（默认 420）
##     --final-choice=escape|intel  终局选择（默认 escape：叫船撤离）
##     --include-fail               追加一条失败结算（_die -> career_settle(false)）
##     --fail-slot=N                失败用例用的合同槽位（默认第一张选中的非训练合同）
##     --list                       只打印 60 张合同的类型/地图/情报，不运行
## 默认代表集：[2, 6, 10, 60] = 训练 slot2 基线 + 随机普通合同（seed 7727 下 #06）+
##            固定 Boss #10（斩首 + 可选情报）+ 终局 #60（holdout -> 三选一 -> 撤离结算）。

const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const CareerStateScript := preload("res://scripts/game/career_state.gd")
const MAIN_SCENE := "res://scenes/main.tscn"
const START_CREDITS := 100000
const DEFAULT_SEED := 7727
const DEFAULT_SLOTS: Array[int] = [2, 6, 10, 60]
const DEPLOY_TIMEOUT_S := 75.0
const EXTRACT_TIMEOUT_S := 50.0
const DEFAULT_TIMEOUT_S := 420.0
const EXTRACT_STATE := 2
const ACTIVE_STATE := 1

var _opts: Dictionary = {}
var _slot_failures: Array[String] = []
var _results: Array[Dictionary] = []
var _main: Node = null
var _watchdog: Timer = null
var _prev_invincible := false
var _intel_completed_flag := false


func _ready() -> void:
	_opts = _parse_args(OS.get_cmdline_user_args())
	if String(_opts.get("error", "")) != "":
		print("CAREER_LIVE: 参数错误 - %s" % String(_opts["error"]))
		get_tree().quit(2)
		return
	if bool(_opts.get("list", false)):
		_print_contract_table()
		get_tree().quit(0)
		return
	# 存档隔离：所有存档写盘函数均以此标志短路（CareerState.save 等）。
	GameState.skip_save_load = true
	_prev_invincible = GameState.test_invincible
	_arm_watchdog(float(_opts["timeout"]))
	await _run_all()
	_disarm_watchdog()
	var passed := 0
	var failed := 0
	var skipped := 0
	for row in _results:
		match String(row["status"]):
			"PASS": passed += 1
			"FAIL": failed += 1
			_: skipped += 1
	print("CAREER_LIVE: 通过=%d 失败=%d 跳过=%d" % [passed, failed, skipped])
	get_tree().quit(1 if failed > 0 or passed == 0 else 0)


# ---------------------------------------------------------------- 参数与清单

func _parse_args(args: PackedStringArray) -> Dictionary:
	var out := {
		"seed": DEFAULT_SEED, "slots": [], "count": 0, "all": false,
		"timeout": DEFAULT_TIMEOUT_S, "include_fail": false, "fail_slot": -1,
		"final_choice": "escape", "list": false, "error": "",
	}
	for raw in args:
		var a := String(raw)
		if not a.begins_with("--"):
			continue
		var body := a.substr(2)
		var key := body
		var val := "true"
		var eq := body.find("=")
		if eq >= 0:
			key = body.substr(0, eq)
			val = body.substr(eq + 1)
		match key:
			"seed":
				if not val.is_valid_int():
					out["error"] = "--seed 需要整数"
				else:
					out["seed"] = int(val)
			"slot", "slots":
				for tok in val.split(",", false):
					var t := String(tok).strip_edges()
					if not t.is_valid_int():
						out["error"] = "--slot/--slots 需要逗号分隔的整数"
						break
					(out["slots"] as Array).append(int(t))
			"count":
				if not val.is_valid_int() or int(val) <= 0:
					out["error"] = "--count 需要正整数"
				else:
					out["count"] = int(val)
			"all":
				out["all"] = val.to_lower() != "false"
			"timeout":
				if not val.is_valid_float() or float(val) <= 0.0:
					out["error"] = "--timeout 需要正数秒"
				else:
					out["timeout"] = float(val)
			"include-fail":
				out["include_fail"] = val.to_lower() != "false"
			"fail-slot":
				if not val.is_valid_int():
					out["error"] = "--fail-slot 需要整数"
				else:
					out["fail_slot"] = int(val)
			"final-choice":
				if val != "escape" and val != "intel":
					out["error"] = "--final-choice 仅支持 escape 或 intel"
				else:
					out["final_choice"] = val
			"list":
				out["list"] = val.to_lower() != "false"
			_:
				out["error"] = "未知参数 --%s" % key
		if String(out.get("error", "")) != "":
			break
	if String(out.get("error", "")) != "":
		return out
	for s in (out["slots"] as Array):
		if int(s) < 1 or int(s) > CareerContractsScript.CONTRACT_TOTAL:
			out["error"] = "槽位超出范围 1..%d：%d" % [CareerContractsScript.CONTRACT_TOTAL, int(s)]
			break
	if int(out["fail_slot"]) == 0 or int(out["fail_slot"]) < -1 or int(out["fail_slot"]) > CareerContractsScript.CONTRACT_TOTAL:
		out["error"] = "--fail-slot 超出范围 -1/1..%d" % CareerContractsScript.CONTRACT_TOTAL
	return out


func _select_slots() -> Array[int]:
	var slots: Array[int] = []
	var given: Array = _opts["slots"]
	if not given.is_empty():
		for s in given:
			if not slots.has(int(s)):
				slots.append(int(s))
	elif bool(_opts["all"]):
		for i in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
			slots.append(i)
	else:
		for s in DEFAULT_SLOTS:
			slots.append(s)
	var n := int(_opts["count"])
	if n > 0 and slots.size() > n:
		slots.resize(n)
	return slots


func _print_contract_table() -> void:
	var seed_value := int(_opts["seed"])
	print("CAREER_LIVE: 合同清单 seed=%d" % seed_value)
	for slot in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
		var c: Dictionary = CareerContractsScript.contract_at(seed_value, slot)
		print("CAREER_LIVE:   #%02d %-11s %-15s %-2s intel=%-5s pay=%-5d xp=%-5d title=%s" % [
			slot, String(c.get("kind", "")), String(c.get("map", "")), String(c.get("rating", "")),
			str(bool(c.get("intel", false))), int(c.get("pay", 0)), int(c.get("xp", 0)), String(c.get("title", ""))])


# ---------------------------------------------------------------- 执行与记录

func _run_all() -> void:
	var slots := _select_slots()
	print("CAREER_LIVE: 开始 seed=%d slots=%s timeout=%.0fs final_choice=%s skip_save_load=%s headless=%s" % [
		int(_opts["seed"]), str(slots), float(_opts["timeout"]), String(_opts["final_choice"]),
		str(GameState.skip_save_load), str(DisplayServer.get_name() == "headless")])
	for slot in slots:
		await _run_slot(slot)
	if bool(_opts["include_fail"]):
		var fail_slot := int(_opts["fail_slot"])
		if fail_slot < 0:
			for slot in slots:
				if not _is_training_slot(slot):
					fail_slot = slot
					break
			if fail_slot < 0:
				fail_slot = 6
		await _run_fail_slot(fail_slot)


func _run_slot(slot: int) -> void:
	_slot_failures.clear()
	var t0 := _now_s()
	print("CAREER_LIVE: ---- slot #%02d ----" % slot)
	if _is_training_slot(slot) and slot != 2:
		print("CAREER_LIVE: slot #%02d SKIP（训练 slot1/3/4 需要真实清靶/布防输入，本脚本只收编训练 slot2 基线）" % slot)
		_results.append({"slot": slot, "status": "SKIP", "fails": [], "elapsed": _now_s() - t0})
		return
	await _run_slot_inner(slot)
	await _finish_case(slot, "CAREER_LIVE", _now_s() - t0)


func _run_fail_slot(slot: int) -> void:
	_slot_failures.clear()
	var t0 := _now_s()
	print("CAREER_LIVE: ---- fail-case slot #%02d ----" % slot)
	if _is_training_slot(slot):
		print("CAREER_LIVE: fail-case SKIP（训练合同零死亡，不测失败账务）")
		_results.append({"slot": slot, "status": "SKIP", "fails": [], "elapsed": _now_s() - t0})
		return
	await _run_fail_inner(slot)
	await _finish_case(slot, "FAIL_CASE", _now_s() - t0)


func _finish_case(slot: int, tag: String, elapsed: float) -> void:
	# 清理主场景，等两帧让 queue_free 生效；恢复全局暂停与测试标志。
	_free_main()
	await get_tree().process_frame
	await get_tree().process_frame
	get_tree().paused = false
	GameState.test_invincible = _prev_invincible
	if GameState.career_active() or GameState.career_pending:
		GameState.career_abort()
	GameState.career_final_resolution = ""
	var status := "PASS" if _slot_failures.is_empty() else "FAIL"
	for line in _slot_failures:
		print("CAREER_LIVE:   [失败] %s" % line)
	print("%s: slot #%02d %s elapsed=%.2fs 失败=%d" % [tag, slot, status, elapsed, _slot_failures.size()])
	_results.append({"slot": slot, "tag": tag, "status": status, "fails": _slot_failures.duplicate(), "elapsed": elapsed})


func _free_main() -> void:
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
	_main = null


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_slot_failures.append(msg)


func _slot_fail(msg: String) -> void:
	_slot_failures.append(msg)


func _is_training_slot(slot: int) -> bool:
	return slot >= 1 and slot <= CareerContractsScript.TRAINING_COUNT


func _prepare_career(slot: int, seed_value: int, final_choice: String) -> Dictionary:
	# 每个用例都在同一进程内重置成干净生涯档并注入测试资金；不落盘。
	get_tree().paused = false
	if GameState.career_active() or GameState.career_pending:
		GameState.career_abort()
	GameState.insurance_clear()
	# 隔离每日任务：进程启动时 GameState 已从真实 user://daily_1.cfg 载入今日任务；
	# 本测试用 skip_save_load 只挡写盘、不挡已载入内存的任务，局内完成每日会直接
	# 往 credits 入账，而这里的现金逐项对账只算生涯账。每个用例前清空，测试不继承
	# 真实存档的每日进度，也不在槽位之间互相累计。
	GameState.daily.tasks.clear()
	GameState.daily.completed_kinds.clear()
	GameState.daily.date_key = ""
	GameState.career_final_resolution = ""
	GameState.training_range = false
	GameState.test_invincible = true
	var c = GameState.career
	c.roll_new()
	c.set_seed(seed_value)
	c.slot = slot
	GameState.credits = START_CREDITS
	var is_final: bool = slot >= CareerContractsScript.CONTRACT_TOTAL
	if is_final and final_choice == "intel":
		# 仅用于让终局「摊开情报」按钮变为可用：要求情报 15 + 档案 10。这里是测试状态注入，
		# 并不代表真实收集了 15 份情报 / 10 份档案。
		c.intel_found = CareerContractsScript.INTEL_TOTAL
		var st: Array[String] = []
		for i in CareerContractsScript.STORY_REQUIRED:
			st.append("live_stub_%d" % i)
		c.story_found = st
	# 记录基线（必须在 career_plan / 部署扣费之前）。
	return {
		"completed": int(c.completed), "failed": int(c.failed), "intel": int(c.intel_found),
		"bill_period_index": int(c.bill_period_index), "bill_owed": int(c.bill_owed),
		"credits": int(GameState.credits), "story": c.story_found.size(),
	}


# ---------------------------------------------------------------- 单局：成功路径

func _run_slot_inner(slot: int) -> void:
	var contract: Dictionary = CareerContractsScript.contract_at(int(_opts["seed"]), slot)
	var kind := String(contract.get("kind", ""))
	var is_final: bool = slot >= CareerContractsScript.CONTRACT_TOTAL and kind == "boss"
	print("CAREER_LIVE: 合同 #%02d kind=%s map=%s rating=%s intel=%s random=%s title=%s" % [
		slot, kind, String(contract.get("map", "")), String(contract.get("rating", "")),
		str(bool(contract.get("intel", false))), str(bool(contract.get("random", false))), String(contract.get("title", ""))])
	var baseline := _prepare_career(slot, int(_opts["seed"]), String(_opts["final_choice"]))
	if not GameState.career_plan(contract):
		_slot_fail("GameState.career_plan(contract) 返回 false")
		return
	var main: Node = load(MAIN_SCENE).instantiate()
	_main = main
	add_child(main)
	if not await _wait_until(func(): return bool(main.get("_world_ready")), DEPLOY_TIMEOUT_S, "main._world_ready（真实部署 + 建图 + 导航）"):
		return
	await get_tree().process_frame
	var director = main.get("mission_director")
	var player = main.get("player")
	var level = main.get("level")
	if director == null or player == null or level == null:
		_slot_fail("main 缺少 mission_director/player/level")
		return
	if not bool(main.get("_deploy_done")):
		_slot_fail("main._deploy_done 应为 true（DeployScreen headless 自动部署应已触发）")
	if not GameState.career_active():
		_slot_fail("真实部署后 GameState.career_active() 应变为 true（career_begin 未执行或扣费失败）")
		return
	# ---- 部署扣费与押金（career_begin / charge_deployment / career_charge_deposit 实账）
	var fee := int(GameState.career_setup_fee)
	var deposit := int(GameState.career_deposit)
	var premium := int(GameState.insurance_premium())
	var credits_after_deploy := int(GameState.credits)
	var level_at_deploy := int(GameState.profile.level)
	_check(fee == GameState.deployment_setup_fee(), "career_setup_fee=%d 应等于 deployment_setup_fee()=%d（只作押金/佣金/保险计价基准）" % [fee, GameState.deployment_setup_fee()])
	_check(GameState.deployment_cost() == 0, "部署费已取消：deployment_cost() 应为 0，实际 %d" % GameState.deployment_cost())
	_check(deposit == int(round(float(fee) * CareerStateScript.deposit_rate(level_at_deploy))),
		"押金 %d 应等于 round(整备费 %d × 比例 %.2f)，level=%d" % [deposit, fee, CareerStateScript.deposit_rate(level_at_deploy), level_at_deploy])
	_check(credits_after_deploy == int(baseline["credits"]) - deposit - premium,
		"部署后现金 %d 应等于 起始 %d - 押金 %d - 保费 %d（部署费已取消，不扣计价整备费 %d）" % [credits_after_deploy, int(baseline["credits"]), deposit, premium, fee])
	_check(deposit == 0 or bool(GameState.career_deposit_paid), "押金 %d 应已实扣（career_deposit_paid=true）" % deposit)
	if kind == "training":
		_check(fee == 0 and deposit == 0, "训练 slot2 整备费与押金应为 0，实际 fee=%d deposit=%d" % [fee, deposit])
	print("CAREER_LIVE:   部署实账 credits %d -> %d (整备费=%d 押金=%d 保费=%d level=%d)" % [
		int(baseline["credits"]), credits_after_deploy, fee, deposit, premium, level_at_deploy])

	var intel_obj_completed := false
	var choice_cost := 0

	if kind == "training":
		# 训练 slot2 与 dev/career_check.gd 既有实测路径一致：按真实部署进入靶场，拾取两份训练物资
		# 触发导演激活，再传送到撤离点让引擎 _update_extraction 倒数。
		await get_tree().create_timer(0.2).timeout
		var loot_count := 0
		for child in level.get_children():
			if String(child.name).begins_with("CareerTrainingLoot"):
				loot_count += 1
				var picked: Variant = child.call("pick_up")
				_check(bool(picked), "训练物资 %s 的 pick_up() 应返回 true" % String(child.name))
		_check(loot_count >= 2, "训练 slot2 应有 2 个 CareerTrainingLoot，实际 %d" % loot_count)
		if not await _wait_until(func(): return bool(director.call("is_active")), 20.0, "训练拾取物资后 mission_director.is_active()"):
			return
	else:
		if not await _wait_until(func(): return bool(director.call("is_active")), 20.0, "部署后 mission_director.is_active()"):
			return
		if is_final:
			choice_cost = await _drive_final(main, director, credits_after_deploy)
			if choice_cost < 0:
				return
		else:
			await _drive_objectives(director, player)
			intel_obj_completed = _intel_completed_flag
			if not _slot_failures.is_empty():
				return

	# ---- 真实撤离：只传送到撤离区；倒计时与结算完全由引擎 _process / mission_ended 驱动。
	if not await _wait_until(func(): return int(director.get("state")) == EXTRACT_STATE or int(director.get("state")) >= 3 or bool(main.get("_settled")), 20.0, "mission_director 进入 EXTRACTION"):
		return
	_check(int(director.get("state")) == EXTRACT_STATE or bool(main.get("_settled")), "必做目标完成后导演应处于 EXTRACTION（或已结算），实际 state=%s" % str(director.get("state")))
	var ext_pos: Vector3 = director.get("_extraction_pos")
	_check(ext_pos != Vector3.ZERO, "_extraction_pos 不应为零向量")
	player.global_position = ext_pos + Vector3(0.0, 0.1, 0.0)
	print("CAREER_LIVE:   进入撤离，等引擎真实倒计时（约 12.5s）…")
	if not await _wait_until(func(): return bool(main.get("_settled")) and not GameState.career_active() and int(GameState.career.last_summary.get("slot", -1)) == slot, EXTRACT_TIMEOUT_S, "真实撤离倒计时 → mission_ended → main._settle"):
		return
	await get_tree().process_frame
	_validate_success(slot, contract, baseline, fee, deposit, credits_after_deploy, choice_cost, intel_obj_completed, is_final, director)


func _drive_objectives(director: Node, player: Node) -> void:
	_intel_completed_flag = false
	var objs: Array = director.get("objectives")
	_check(objs.size() > 0, "非 training/extract 合同应有导演目标，实际为空")
	if objs.is_empty():
		return
	var optional_indices: Array[int] = []
	var required_indices: Array[int] = []
	for i in objs.size():
		var o: Dictionary = objs[i]
		if bool(o.get("required", true)):
			required_indices.append(i)
		else:
			optional_indices.append(i)
	print("CAREER_LIVE:   导演目标: %s" % _objectives_brief(objs))
	# 可选目标只完成 intel（验证导演写 career_run_intel → 结算计入 intel_found）；
	# 其他可选目标（例如可选清场/刺杀）不碰。
	for i in optional_indices:
		var o: Dictionary = objs[i]
		if String(o.get("kind", "")) == "intel":
			# 【导演级推进】直接标完成，跳过靠近 + 按住 F 的交互；不是真实输入。
			director.call("_complete_objective", i)
			if String(o.get("status", "")) == "completed":
				_intel_completed_flag = true
	# 必做目标：【导演级推进】逐个调 _complete_objective，跳过清怪/按住 F/QTE。
	# rescue/recover 第一次调用只登记 _carrying（delivered），需带回撤离区由导演二次完成。
	for i in required_indices:
		var o: Dictionary = objs[i]
		_check(String(o.get("status", "pending")) != "completed", "目标 #%d 在推进前不应已完成" % i)
		director.call("_complete_objective", i)
		if String(o.get("kind", "")) == "intel" and String(o.get("status", "")) == "completed":
			_intel_completed_flag = true
	await get_tree().process_frame
	var pending_carry: Array[int] = []
	for i in required_indices:
		if String((objs[i] as Dictionary).get("status", "pending")) != "completed":
			pending_carry.append(i)
	if not pending_carry.is_empty():
		print("CAREER_LIVE:   携带类目标需回撤离区：%s" % str(pending_carry))
		var ext_pos: Vector3 = director.get("_extraction_pos")
		if ext_pos == Vector3.ZERO:
			_slot_fail("携带类目标等待回撤离区，但 _extraction_pos 为零")
			return
		# 测试定位捷径：把玩家（以及人质）放到撤离区，让导演自己 _update_carry_returns 二次完成。
		player.global_position = ext_pos + Vector3(0.0, 0.1, 0.0)
		for i in pending_carry:
			var o: Dictionary = objs[i]
			if String(o.get("kind", "")) == "rescue":
				var esc: Dictionary = director.get("_escort")
				var hn: Variant = esc.get("node", null)
				if hn != null and is_instance_valid(hn):
					(hn as Node3D).global_position = ext_pos + Vector3(0.8, 0.0, 0.0)
		var all_done := await _wait_until(func(): return _all_required_completed(objs), 15.0, "携带类目标回到撤离区后由导演二次完成")
		if not all_done:
			return
	# 最终核对：必做目标都已 completed（由导演状态标记）
	var remaining := int(director.call("_required_remaining"))
	_check(remaining == 0, "必做目标应全部完成，剩余 %d；状态: %s" % [remaining, _objectives_brief(objs)])


func _all_required_completed(objs: Array) -> bool:
	for o in objs:
		if bool((o as Dictionary).get("required", true)) and String((o as Dictionary).get("status", "pending")) != "completed":
			return false
	return true


func _drive_final(main: Node, director: Node, credits_after_deploy: int) -> int:
	# 返回实际选择成本（escape=25000, intel=0）；出错返回 -1。
	var objs: Array = director.get("objectives")
	var hold_idx := -1
	for i in objs.size():
		if String((objs[i] as Dictionary).get("kind", "")) == "holdout":
			hold_idx = i
	_check(hold_idx >= 0, "终局强制计划应包含 holdout 目标，实际: %s" % _objectives_brief(objs))
	_check(bool(director.get("manual_extraction")), "终局 director.manual_extraction 应为 true")
	var is_final_battle := bool(main.get("_final_battle"))
	_check(is_final_battle, "slot60 boss 应设 main._final_battle=true")
	if hold_idx < 0:
		return -1
	print("CAREER_LIVE:   终局目标: %s" % _objectives_brief(objs))
	# 【导演级推进】直接完成 holdout，跳过 180 秒真实守点计时；不是真实输入，也不验证守点时长。
	# 导演 emit objective_completed → main._on_final_objective_completed → main._open_final_choice（弹面板并暂停树）。
	director.call("_complete_objective", hold_idx)
	await get_tree().process_frame
	await get_tree().process_frame
	var choice := String(_opts["final_choice"])
	var btn_text := "叫船撤离" if choice == "escape" else "摊开情报"
	var btn := await _wait_button(main, btn_text, 8.0)
	if btn == null:
		return -1
	_check(get_tree().paused, "三选一面板打开时树应处于暂停态")
	_check(bool(main.get("_final_choice_open")), "main._final_choice_open 应为 true")
	_check(not btn.disabled, "终局选项「%s」应为可用（enabled）状态" % btn_text)
	if btn.disabled:
		return -1
	# 通过真实按钮 pressed 信号 → ChoicePanel._pick() → close()（恢复树暂停）→ main._on_final_choice(id)。
	btn.emit_signal("pressed")
	await get_tree().process_frame
	await get_tree().process_frame
	_check(not get_tree().paused, "选择后面板应关闭并恢复树暂停")
	_check(String(GameState.career_final_resolution) == choice, "选择后 career_final_resolution 应为 %s，实际 %s" % [choice, String(GameState.career_final_resolution)])
	var cost: int = int(CareerContractsScript.ESCAPE_COST) if choice == "escape" else 0
	_check(int(GameState.credits) == credits_after_deploy - cost, "终局选择 %s 后现金应为部署后现金 %d - %d = %d，实际 %d" % [choice, credits_after_deploy, cost, credits_after_deploy - cost, int(GameState.credits)])
	return cost


func _validate_success(slot: int, contract: Dictionary, baseline: Dictionary, fee: int, deposit: int, credits_after_deploy: int, choice_cost: int, intel_obj_completed: bool, is_final: bool, director: Node) -> void:
	var c = GameState.career
	var csum: Dictionary = c.last_summary.duplicate(true)
	_check(int(csum.get("slot", -1)) == slot, "last_summary.slot 应为 %d，实际 %s" % [slot, str(csum.get("slot", null))])
	_check(bool(csum.get("cleared", false)), "last_summary.cleared 应为 true")
	_check(String(csum.get("title", "")) == String(contract.get("title", "")), "last_summary.title 应与合同一致")
	_check(String(csum.get("rating", "")) == String(contract.get("rating", "")), "last_summary.rating 应为合同评级 %s" % String(contract.get("rating", "")))
	_check(int(csum.get("setup_fee", -1)) == fee, "last_summary.setup_fee 应为计价整备费 %d，实际 %s" % [fee, str(csum.get("setup_fee", null))])
	var expected_xp := int(contract.get("xp", 0))
	_check(int(csum.get("xp", -1)) == expected_xp, "last_summary.xp 应为合同 xp %d，实际 %s" % [expected_xp, str(csum.get("xp", null))])
	var expected_pay := 0
	if slot > CareerContractsScript.TRAINING_COUNT:
		if bool(contract.get("random", true)):
			expected_pay = CareerContractsScript.settle_pay(fee, String(contract.get("rating", "D")))
		else:
			expected_pay = int(contract.get("pay", 0))
	_check(int(csum.get("pay", -1)) == expected_pay, "last_summary.pay 应为 %d（训练为0；随机合同按 settle_pay(fee,rating)；固定合同按合同 pay），实际 %s" % [expected_pay, str(csum.get("pay", null))])
	_check(fee == 0 or expected_pay > 0, "非训练合同佣金应 > 0")
	_check(int(csum.get("deposit", -1)) == deposit, "last_summary.deposit 应为 %d，实际 %s" % [deposit, str(csum.get("deposit", null))])
	_check(int(csum.get("deposit_back", -1)) == deposit, "成功局押金应原额退回 %d，实际 %s" % [deposit, str(csum.get("deposit_back", null))])
	# 情报只在「合同带 intel 且真的从局内带出」时 +1；
	_check(int(csum.get("story_found", -1)) == int(baseline["story"]), "成功局不应凭空改动档案数量")
	_check(int(csum.get("insurance_claim", -1)) == 0, "无保险时不应有理赔")
	_check(int(csum.get("liability", -1)) == 0, "成功局不应有责任扣款")
	# 账单周期：基线 0 → 成功后 1，未到 5 不划扣。
	_check(int(csum.get("bill_settled", -1)) == 0, "第一个账单周期未满 5，不应划扣，实际 %s" % str(csum.get("bill_settled", null)))
	_check(c.bill_owed == int(baseline["bill_owed"]), "成功局 bill_owed 应不变")
	# 生涯状态字段
	var expected_intel := int(baseline["intel"])
	if bool(contract.get("intel", false)) and intel_obj_completed:
		expected_intel = mini(CareerContractsScript.INTEL_TOTAL, expected_intel + 1)
	_check(int(csum.get("intel", -1)) == expected_intel, "last_summary.intel 应为 %d（合同 intel=%s，局内完成情报目标=%s），实际 %s" % [expected_intel, str(bool(contract.get("intel", false))), str(intel_obj_completed), str(csum.get("intel", null))])
	_check(int(c.intel_found) == expected_intel, "career.intel_found 应为 %d，实际 %d" % [expected_intel, int(c.intel_found)])
	_check(c.completed == int(baseline["completed"]) + 1, "career.completed 应 +1，实际 %d → %d" % [int(baseline["completed"]), int(c.completed)])
	_check(c.slot == slot + 1, "career.slot 应推进到 %d，实际 %d" % [slot + 1, int(c.slot)])
	_check(c.failed == int(baseline["failed"]), "成功局 career.failed 不应增加")
	_check(c.bill_period_index == int(baseline["bill_period_index"]) + 1, "bill_period_index 应 +1，实际 %d → %d" % [int(baseline["bill_period_index"]), int(c.bill_period_index)])
	_check(not GameState.career_active(), "结算后 GameState.career_active() 应为 false")
	_check(GameState.career_contract.is_empty(), "结算后 GameState.career_contract 应已清空")
	_check(int(GameState.career_deposit) == 0, "结算后 GameState.career_deposit 应清零")
	_check(not bool(GameState.career_deposit_paid), "结算后 career_deposit_paid 应为 false")
	# 结局与终局选择
	var expected_ending := ""
	if is_final:
		var choice := String(_opts["final_choice"])
		expected_ending = "C" if choice == "intel" else "A"
		_check(String(csum.get("resolution", "")) == choice, "终局 last_summary.resolution 应为 %s，实际 %s" % [choice, str(csum.get("resolution", null))])
		_check(String(c.last_resolution) == choice, "career.last_resolution 应为 %s，实际 %s" % [choice, str(c.last_resolution)])
		_check(String(c.ending) == expected_ending, "终局 career.ending 应为 %s，实际 %s" % [expected_ending, String(c.ending)])
		_check(GameState.career_final_resolution == "", "结算后 GameState.career_final_resolution 应清空")
	_check(String(csum.get("ending", "")) == expected_ending, "last_summary.ending 应为「%s」，实际「%s」" % [expected_ending, String(csum.get("ending", ""))])
	if not is_final:
		_check(String(c.ending) == "", "非终局不应写 career.ending，实际 %s" % String(c.ending))
	# 现金逐项对账：
	#   credits_after_deploy（部署已扣整备费+押金+保费）
	#   + 局内可选目标奖金（GameState.objective_bonus，完成即入账）
	#   - 终局选择扣费（escape=25000）
	#   + settle_mission 的清场奖(500+kills*50)+时间奖(int(round(time_bonus)))
	#   + career_settle 的佣金 pay + 押金退回 deposit_back + 战利品/缴获变现 + 保险理赔 - 账单划扣
	# 时间奖必须用「结算那一刻」的 elapsed 复算：director.time_bonus() 随 mission_elapsed
	# 持续衰减，结算后再读会少 1 信用点（round6b slot10  off-by-1 根因）。
	# 公式与常量同 mission_director.gd:53-54,290-292；elapsed 由 main 结算时冻结进 last_summary。
	var settle_elapsed := float(csum.get("elapsed", float(director.call("time_bonus"))))
	var time_reward := int(round(clampf((600.0 - settle_elapsed) * 0.5, 0.0, 300.0)))
	var clear_bonus := 500 + int(GameState.kills) * 50
	var expected_credits: int = credits_after_deploy - choice_cost + int(GameState.objective_bonus) + clear_bonus + time_reward \
		+ int(csum.get("pay", 0)) + int(csum.get("deposit_back", 0)) + int(csum.get("loot_sold", 0)) \
		+ int(csum.get("weapons_sold", 0)) + int(csum.get("insurance_claim", 0)) - int(csum.get("bill_settled", 0))
	_check(int(GameState.credits) == expected_credits,
		"结算后现金 %d != 逐项推算 %d（部署后 %d，选择扣费 %d，目标奖金 %d，清场奖 %d，时间奖 %d，佣金 %d，押金退回 %d，战利品 %d，缴获变现 %d，理赔 %d，账单 %d）" % [
			int(GameState.credits), expected_credits, credits_after_deploy, choice_cost, int(GameState.objective_bonus),
			clear_bonus, time_reward, int(csum.get("pay", 0)), int(csum.get("deposit_back", 0)), int(csum.get("loot_sold", 0)),
			int(csum.get("weapons_sold", 0)), int(csum.get("insurance_claim", 0)), int(csum.get("bill_settled", 0))])
	_check(GameState.profile.xp >= 0, "profile 仍可读")
	# 结果面板：CareerResultScript 节点挂在 main 下，结算摘要已生成
	_check(not csum.is_empty(), "last_summary 非空")
	print("CAREER_LIVE:   结算 slot=%d cleared=%s pay=%d xp=%d deposit=%d/%d intel=%d ending=%s resolution=%s payday_bonus=%d+%d credits=%d" % [
		slot, str(bool(csum.get("cleared", false))), int(csum.get("pay", 0)), int(csum.get("xp", 0)),
		int(csum.get("deposit", 0)), int(csum.get("deposit_back", 0)), int(csum.get("intel", 0)),
		String(csum.get("ending", "")), String(csum.get("resolution", "")), clear_bonus, time_reward, int(GameState.credits)])


# ---------------------------------------------------------------- 单局：失败路径

func _run_fail_inner(slot: int) -> void:
	var contract: Dictionary = CareerContractsScript.contract_at(int(_opts["seed"]), slot)
	var kind := String(contract.get("kind", ""))
	print("CAREER_LIVE: 失败合同 #%02d kind=%s title=%s" % [slot, kind, String(contract.get("title", ""))])
	var baseline := _prepare_career(slot, int(_opts["seed"]), "escape")
	if not GameState.career_plan(contract):
		_slot_fail("GameState.career_plan(contract) 返回 false")
		return
	var main: Node = load(MAIN_SCENE).instantiate()
	_main = main
	add_child(main)
	if not await _wait_until(func(): return bool(main.get("_world_ready")), DEPLOY_TIMEOUT_S, "main._world_ready（真实部署 + 建图 + 导航）"):
		return
	await get_tree().process_frame
	var director = main.get("mission_director")
	var player = main.get("player")
	if director == null or player == null:
		_slot_fail("main 缺少 mission_director/player")
		return
	if not GameState.career_active():
		_slot_fail("真实部署后 career_active 应为 true")
		return
	if not await _wait_until(func(): return bool(director.call("is_active")), 20.0, "失败用例：部署后 mission_director.is_active()"):
		return
	var fee := int(GameState.career_setup_fee)
	var deposit := int(GameState.career_deposit)
	var level_at_deploy := int(GameState.profile.level)
	var credits_after_deploy := int(GameState.credits)
	_check(fee > 0, "失败用例应选非训练合同（计价整备费 > 0），实际 fee=%d" % fee)
	_check(deposit > 0, "失败用例押金应 > 0，实际 deposit=%d" % deposit)
	_check(credits_after_deploy == int(baseline["credits"]) - deposit - int(GameState.insurance_premium()), "部署扣费应为押金+保费（部署费已取消，不扣计价整备费 %d）" % fee)
	# 【引擎真实死亡信号】走 Player._die() → died.emit() → main._on_player_died → _settle(false)；
	# 不是模拟账户调用 career_settle。
	player.call("_die")
	if not await _wait_until(func(): return bool(main.get("_settled")) and not GameState.career_active() and int(GameState.career.last_summary.get("slot", -1)) == slot, 20.0, "玩家死亡 → main._settle(false) → career_settle(false)"):
		return
	await get_tree().process_frame
	var c = GameState.career
	var csum: Dictionary = c.last_summary.duplicate(true)
	var expected_liability: int = int(GameState.career.late_liability_amount(deposit, level_at_deploy))
	_check(int(csum.get("slot", -1)) == slot, "失败 last_summary.slot 应为 %d" % slot)
	_check(not bool(csum.get("cleared", true)), "失败结算 cleared 应为 false")
	_check(int(csum.get("pay", -1)) == 0, "失败结算 pay 应为 0")
	_check(int(csum.get("xp", -1)) == 0, "失败结算 xp 应为 0")
	_check(int(csum.get("deposit", -1)) == deposit, "失败 last_summary.deposit 应为已扣押金 %d" % deposit)
	_check(int(csum.get("deposit_back", -1)) == 0, "失败不得退押金（无押金险）")
	_check(int(csum.get("liability", -1)) == expected_liability, "失败责任扣款应为 late_liability_amount(%d, %d)=%d，实际 %s" % [deposit, level_at_deploy, expected_liability, str(csum.get("liability", null))])
	_check(int(c.bill_owed) == int(baseline["bill_owed"]) + expected_liability, "career.bill_owed 应累加责任扣款 %d，实际 %d" % [expected_liability, int(c.bill_owed)])
	_check(int(c.failed) == int(baseline["failed"]) + 1, "career.failed 应 +1，实际 %d → %d" % [int(baseline["failed"]), int(c.failed)])
	_check(int(c.completed) == int(baseline["completed"]), "失败不得增加 completed")
	_check(int(c.intel_found) == int(baseline["intel"]), "失败不得增加 intel_found（即使完成了情报目标也带不出来）")
	_check(int(c.slot) == slot, "失败后 career.slot 应停在原合同 %d 供重打，实际 %d" % [slot, int(c.slot)])
	_check(int(c.bill_period_index) == int(baseline["bill_period_index"]) + 1, "失败账单周期应 +1")
	_check(int(csum.get("bill_settled", -1)) == 0, "第一个账单周期未满 5，不应划扣")
	_check(int(GameState.credits) == credits_after_deploy, "失败且未到账单周期：现金应等于部署后余额 %d（无清场/时间/佣金/押金退回），实际 %d" % [credits_after_deploy, int(GameState.credits)])
	_check(String(csum.get("ending", "")) == "" and String(c.ending) == "", "失败不应写结局")
	_check(not GameState.career_active() and GameState.career_contract.is_empty(), "失败结算后应清空当前合同")
	_check(int(GameState.career_deposit) == 0 and not bool(GameState.career_deposit_paid), "失败结算后当前局押金状态应清零")
	_check(int(csum.get("intel", -1)) == int(baseline["intel"]), "失败 last_summary.intel 应保持基线值 %d，实际 %s" % [int(baseline["intel"]), str(csum.get("intel", null))])
	print("CAREER_LIVE:   失败结算 cleared=false liability=%d bill_owed=%d failed=%d slot=%d credits=%d" % [int(csum.get("liability", 0)), int(c.bill_owed), int(c.failed), int(c.slot), int(GameState.credits)])


# ---------------------------------------------------------------- 节点查找 / 计时

func _wait_button(main_node: Node, text: String, timeout_s: float) -> Button:
	var deadline := _now_s() + timeout_s
	while true:
		var found := _find_button_containing(main_node, text)
		if found != null:
			return found
		if _now_s() >= deadline:
			_slot_fail("等待超时(%.0fs): 终局三选一面板出现「%s」按钮" % [timeout_s, text])
			return null
		await get_tree().process_frame
	return null


func _find_button_containing(root: Node, text: String) -> Button:
	if root is Button and (root as Button).text.contains(text):
		return root as Button
	for child in root.get_children():
		var r := _find_button_containing(child, text)
		if r != null:
			return r
	return null


func _objectives_brief(objs: Array) -> String:
	var parts: Array[String] = []
	for o in objs:
		var d: Dictionary = o
		parts.append("%s(%s,%s)" % [String(d.get("kind", "?")), "必做" if bool(d.get("required", true)) else "可选", String(d.get("status", "pending"))])
	return ", ".join(parts)


func _now_s() -> float:
	return float(Time.get_ticks_msec()) / 1000.0


func _wait_until(cond: Callable, timeout_s: float, what: String) -> bool:
	var deadline := _now_s() + timeout_s
	while true:
		if bool(cond.call()):
			return true
		if _now_s() >= deadline:
			_slot_fail("等待超时(%.0fs): %s" % [timeout_s, what])
			return false
		await get_tree().process_frame
	return false


func _arm_watchdog(seconds: float) -> void:
	_watchdog = Timer.new()
	_watchdog.name = "Watchdog"
	_watchdog.one_shot = true
	_watchdog.wait_time = maxf(5.0, seconds)
	_watchdog.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(_watchdog)
	_watchdog.timeout.connect(_on_watchdog_timeout)
	_watchdog.start()


func _disarm_watchdog() -> void:
	if _watchdog != null and is_instance_valid(_watchdog):
		_watchdog.stop()
		_watchdog.queue_free()
		_watchdog = null


func _on_watchdog_timeout() -> void:
	print("CAREER_LIVE: TIMEOUT 超过 --timeout=%.0fs，仍未结束；已完成用例=%d" % [float(_opts["timeout"]), _results.size()])
	get_tree().paused = false
	get_tree().quit(124)
