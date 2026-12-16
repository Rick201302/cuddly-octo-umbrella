extends Node
## Boss 遭遇节奏 + 入场演出 + 产品 plumbing 的无渲染自检（不写真实存档）。
## 用法: godot --headless --path . res://dev/boss_encounter_check.tscn

const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const CinematicScript := preload("res://scripts/ui/cinematic.gd")

var _pass := 0
var _fail := 0
var _triggered: Array[String] = []


func _check(ok: bool, label: String, detail: String = "") -> void:
	if ok:
		_pass += 1
		print("BOSS_CHECK: PASS %s%s" % [label, (" — " + detail) if detail != "" else ""])
	else:
		_fail += 1
		push_error("BOSS_CHECK: FAIL %s%s" % [label, (" — " + detail) if detail != "" else ""])


func _on_boss_intro(title: String) -> void:
	_triggered.append(title)


func _ready() -> void:
	GameState.skip_save_load = true
	_check_cadence()
	_check_faction()
	_check_settle_stats()
	_check_final_choice()
	await _check_cinematic_intro()
	await _check_main_trigger()
	print("BOSS_CHECK: 通过=%d 失败=%d" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


func _check_cadence() -> void:
	var slots: Array = CareerContractsScript.boss_slots()
	_check(slots == [10, 27, 47, 60], "cadence 默认 Boss 槽 = [10, 27, 47, 60]", str(slots))
	_check(slots.has(10) and slots.has(60), "保留固定 #10 与终局 #60")
	_check(typeof(CareerContractsScript.BOSS_CADENCE_ACTS) == TYPE_ARRAY, "cadence 由 BOSS_CADENCE_ACTS 配置")
	for raw_act in CareerContractsScript.BOSS_CADENCE_ACTS:
		var act: int = int(raw_act)
		var s: int = CareerContractsScript.extra_boss_slot(act)
		_check(s > 0 and CareerContractsScript.act_of(s) == act, "额外 Boss 位落在配置幕内", "act=%d slot=%d" % [act, s])
	# 默认每幕一场，相邻 Boss 间隔 1~3 幕。
	var prev_act := -1
	for s in slots:
		var act2: int = CareerContractsScript.act_of(int(s))
		if prev_act >= 0:
			var gap: int = act2 - prev_act
			_check(gap >= 1 and gap <= 3, "Boss 间隔 1~3 幕", "#%d→#%d gap=%d" % [prev_act, act2, gap])
		prev_act = act2
	var css_gap: int = CareerContractsScript.act_of(60) - CareerContractsScript.act_of(47)
	_check(css_gap >= 1 and css_gap <= 3, "末段额外 Boss → 终局间隔合规", "gap=%d" % css_gap)
	var seed := 7727
	var boss_count := 0
	for slot in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
		var row: Dictionary = CareerContractsScript.contract_at(seed, slot)
		var is_boss := String(row.get("kind", "")) == "boss"
		if is_boss:
			boss_count += 1
		_check(is_boss == CareerContractsScript.is_boss_slot(slot), "#%d boss 标记与 cadence 一致" % slot)
		if CareerContractsScript.is_extra_boss_slot(slot):
			_check(bool(row.get("boss_cadence", false)), "#%d 额外 Boss 带 boss_cadence" % slot)
			_check(row == CareerContractsScript.contract_at(seed, slot), "#%d 同种子可复现" % slot)
			_check(int(row.get("pay", 0)) > 0 and int(row.get("xp", 0)) > 0, "#%d 额外 Boss 佣金/经验为正" % slot, "pay=%d xp=%d" % [int(row.get("pay", 0)), int(row.get("xp", 0))])
			var boss_obj: Array = CareerContractsScript.KINDS["boss"].get("objectives", [])
			var boss_label: Array = [CareerContractsScript.objective_text(String(boss_obj[0]))] if not boss_obj.is_empty() else []
			_check(row.get("objectives", []) == boss_label and row.get("objectives", []) == ["定点清除"], "#%d 额外 Boss 复用斩首目标" % slot, str(row.get("objectives", [])))
			_check(String(row.get("title", "")).findn("暗影处决者") >= 0, "#%d 额外 Boss 标题" % slot, String(row.get("title", "")))
	_check(boss_count == slots.size(), "全 60 张仅 cadence Boss 槽为 boss", "boss_count=%d" % boss_count)
	var f59: Dictionary = CareerContractsScript.contract_at(seed, 59)
	var f11: Dictionary = CareerContractsScript.contract_at(seed, 11)
	_check(String(f59.get("kind", "")) == "recover" and int(f59.get("pay", 0)) == 3800 and int(f59.get("xp", 0)) == 17600, "#59 固定合同经济不变")
	_check(String(f11.get("kind", "")) == "clear" and int(f11.get("pay", 0)) == 1700 and int(f11.get("xp", 0)) == 8400, "#11 固定合同经济不变")
	var f60: Dictionary = CareerContractsScript.contract_at(seed, 60)
	_check(String(f60.get("kind", "")) == "boss" and int(f60.get("pay", 0)) == 9000 and int(f60.get("xp", 0)) == 30000, "#60 终局合同保持原样")


func _check_faction() -> void:
	var seed := 7727
	var seen := {}
	for slot in [5, 15, 35, 55]:
		var c: Dictionary = CareerContractsScript.contract_at(seed, slot)
		var ok := GameState.career_plan(c)
		_check(ok and c.has("faction_id") and typeof(c["faction_id"]) == TYPE_STRING, "#%d 普通合同写入 String faction_id" % slot, str(c.get("faction_id", "<缺失>")))
		var fid := String(c.get("faction_id", ""))
		var act: int = CareerContractsScript.act_of(slot)
		_check(fid == String(GameState.CAREER_ACT_FACTIONS[act]), "#%d 派系按幕映射" % slot, "act=%d %s" % [act, fid])
		_check(GameState.faction_id == fid and not GameState.boss_wars, "#%d 全局派系应用且非 Boss 战" % slot)
		seen[act] = fid
	# 同幕第二张固定。
	var c2: Dictionary = CareerContractsScript.contract_at(seed, 16)
	GameState.career_plan(c2)
	_check(String(GameState.career_contract.get("faction_id", "")) == String(seen[CareerContractsScript.act_of(16)]), "同幕内派系固定", str(seen))
	_check(seen.size() == 4, "四幕派系各不相同", str(seen))
	for slot in [10, 27, 47, 60]:
		var cb: Dictionary = CareerContractsScript.contract_at(seed, slot)
		GameState.career_plan(cb)
		var want := "shadow_final" if slot >= CareerContractsScript.CONTRACT_TOTAL else "boss_squad"
		_check(String(cb.get("faction_id", "")) == want and GameState.faction_id == want and GameState.boss_wars, "#%d Boss 派系保留" % slot, "faction=%s boss_wars=%s" % [String(cb.get("faction_id", "")), str(GameState.boss_wars)])


func _choice_item(items: Array, id: String) -> Dictionary:
	for it in items:
		if String((it as Dictionary).get("id", "")) == id:
			return it
	return {}


func _check_final_choice() -> void:
	var rain := String(CareerContractsScript.WEATHER_LINE.get("rain", ""))
	_check(rain != "" and rain.findn("枪声") < 0 and rain.findn("脚步") < 0 and rain.findn("雨声盖") < 0, "WEATHER_LINE.rain 只写氛围，不承诺未实现机制", rain)
	var ending_map: Dictionary = CareerContractsScript.RESOLUTION_ENDINGS
	_check(String(ending_map.get("escape", "")) == "A" and String(ending_map.get("intel", "")) == "C" and String(ending_map.get("kill", "")) == "B", "RESOLUTION_ENDINGS 映射 escape→A/intel→C/kill→B", str(ending_map))
	var name_a := String(CareerContractsScript.ENDING_NAMES["A"])
	var name_b := String(CareerContractsScript.ENDING_NAMES["B"])
	var name_c := String(CareerContractsScript.ENDING_NAMES["C"])
	var main_script: GDScript = load("res://scripts/main.gd")
	if main_script == null:
		_check(false, "main.gd 可加载以校验终局选项")
		return
	# 未达标/钱不够：三选项都带结局名，情报与档案分别写明差额。
	var low: Array = main_script.call("final_choice_items", 1000, 5, 3)
	_check(low.size() == 3, "终局三选一返回 3 项")
	var low_escape: Dictionary = _choice_item(low, "escape")
	var low_intel: Dictionary = _choice_item(low, "intel")
	var low_fight: Dictionary = _choice_item(low, "fight")
	_check(String(low_escape.get("detail", "")).find(name_a) >= 0 and String(low_escape.get("detail", "")).find("还差 $24000") >= 0 and not bool(low_escape.get("enabled", true)), "钱不够：escape 选项附结局A名与差额", String(low_escape.get("detail", "")))
	_check(String(low_intel.get("detail", "")).find(name_c) >= 0 and String(low_intel.get("detail", "")).find("情报还差 10 份（5/15）") >= 0 and String(low_intel.get("detail", "")).find("档案还差 7 件（3/10）") >= 0 and not bool(low_intel.get("enabled", true)), "情报未达标：intel 选项附结局C名与情报/档案差额", String(low_intel.get("detail", "")))
	_check(String(low_fight.get("detail", "")).find(name_b) >= 0 and bool(low_fight.get("enabled", false)), "fight 选项附结局B名且可点", String(low_fight.get("detail", "")))
	# 达标：不出现「还差」，选项可用。
	var high: Array = main_script.call("final_choice_items", 30000, 15, 10)
	var high_escape: Dictionary = _choice_item(high, "escape")
	var high_intel: Dictionary = _choice_item(high, "intel")
	var high_fight: Dictionary = _choice_item(high, "fight")
	_check(bool(high_escape.get("enabled", false)) and String(high_escape.get("detail", "")).find(name_a) >= 0, "钱够：escape 可用并附结局A名")
	_check(bool(high_intel.get("enabled", false)) and String(high_intel.get("detail", "")).find(name_c) >= 0 and String(high_intel.get("detail", "")).find("还差") < 0, "情报达标：intel 可用、附结局C名且无差额")
	_check(String(high_fight.get("detail", "")).find(name_b) >= 0, "fight 仍附结局B名")


func _check_settle_stats() -> void:
	var c: Dictionary = CareerContractsScript.contract_at(7727, 5)
	GameState.career_plan(c)
	GameState.career_begin(100)
	var stats := {"kills": 7, "elapsed": 12.5, "shots": 20, "hits": 9}
	var out: Dictionary = GameState.career_settle(true, -1, "D", stats)
	_check(int(out.get("kills", -1)) == 7 and typeof(out.get("kills")) == TYPE_INT, "结算 out.kills=int(7)", str(out.get("kills", "缺失")))
	_check(absf(float(out.get("elapsed", -1.0)) - 12.5) < 0.001 and typeof(out.get("elapsed")) == TYPE_FLOAT, "结算 out.elapsed=float(12.5)", str(out.get("elapsed", "缺失")))
	_check(int(out.get("shots", -1)) == 20 and typeof(out.get("shots")) == TYPE_INT, "结算 out.shots=int(20)", str(out.get("shots", "缺失")))
	_check(int(out.get("hits", -1)) == 9 and typeof(out.get("hits")) == TYPE_INT, "结算 out.hits=int(9)", str(out.get("hits", "缺失")))
	# 旧调用方式不带 stats 时字段仍存在且为 0，不破坏既有调用方。
	GameState.career_plan(CareerContractsScript.contract_at(7727, 6))
	GameState.career_begin(100)
	var out2: Dictionary = GameState.career_settle(true)
	_check(out2.has("kills") and out2.has("elapsed") and out2.has("shots") and out2.has("hits") and int(out2["shots"]) == 0 and typeof(out2["elapsed"]) == TYPE_FLOAT, "旧调用方式字段齐全且默认 0")


func _check_cinematic_intro() -> void:
	var cam := Camera3D.new()
	add_child(cam)
	cam.current = true
	var player := Node3D.new()
	add_child(player)
	var cin: CanvasLayer = CinematicScript.new()
	add_child(cin)
	cin.call("bind_player", player)
	var kinds: Array[String] = []
	var finished := [false]
	cin.connect("shot_started", func(kind: String) -> void: kinds.append(kind))
	cin.connect("finished", func() -> void: finished[0] = true)
	var boss_pos := Vector3(10.0, 0.0, 0.0)
	var focus: Vector3 = boss_pos + Vector3.UP * 1.35
	var pts: Array = [
		{"pos": boss_pos + Vector3(4.2, 2.6, -2.0), "look": focus},
		{"pos": boss_pos + Vector3(2.4, 1.9, -1.2), "look": focus},
		{"pos": boss_pos + Vector3(0.4, 1.55, 0.8), "look": focus},
	]
	var t0 := Time.get_ticks_msec()
	var ok := bool(cin.call("play_boss_intro", pts, "暗影 · 处决者", "Boss 遭遇 ｜ 击毙目标后撤离", 2.4))
	_check(ok and bool(cin.call("is_playing")), "play_boss_intro 启动演出")
	_check(kinds == ["boss_intro"] and String(cin.get("_kind")) == "boss_intro", "shot_started(kind=boss_intro)", str(kinds))
	var card: Control = cin.get("_boss_card")
	var title_label: Label = cin.get("_boss_title_label")
	_check(card != null and card.visible and title_label.text == "暗影 · 处决者", "Boss 名卡显示且标题正确", title_label.text if title_label != null else "null")
	_check(float(cin.get("_shake_strength")) > 0.0, "震屏已启动", str(cin.get("_shake_strength")))
	_check(absf(float(cin.get("_duration")) - 2.4) < 0.01, "默认时长 2.4s", str(cin.get("_duration")))
	var cam0: Vector3 = (cin.get("_camera") as Camera3D).global_position
	await get_tree().create_timer(0.35).timeout
	var cam1: Vector3 = (cin.get("_camera") as Camera3D).global_position
	_check(cam1.distance_to(cam0) > 0.05, "镜头在推进/移动", "%.3f→%.3f moved=%.2f" % [cam0.x, cam1.x, cam1.distance_to(cam0)])
	var top_bar: ColorRect = cin.get("_top_bar")
	_check(top_bar != null and top_bar.offset_bottom > 0.0, "黑边已上拉", str(top_bar.offset_bottom if top_bar != null else -1.0))
	while not finished[0]:
		await get_tree().process_frame
	var elapsed := float(Time.get_ticks_msec() - t0) / 1000.0
	_check(elapsed >= 1.8 and elapsed <= 4.8, "演出短促结束（1.8~3.2s 设计窗）", "实测 %.2fs" % elapsed)
	_check(not bool(cin.call("is_playing")) and not card.visible and not bool(cin.get("_player_blocked")), "结束后名卡收起、玩家解锁")
	_check(cam.current, "原相机已恢复 current")
	# 时长钳制 + 跳过。
	finished[0] = false
	var ok2 := bool(cin.call("play_boss_intro", pts, "暗影指挥官", "终局", 99.0))
	_check(ok2 and absf(float(cin.get("_duration")) - 3.2) < 0.01, "超长时长钳制到 3.2s", str(cin.get("_duration")))
	cin.call("skip")
	await get_tree().process_frame
	_check(finished[0] and not bool(cin.call("is_playing")) and cam.current, "skip() 立即交还相机并 finished")
	cin.queue_free()
	cam.queue_free()
	player.queue_free()
	await get_tree().process_frame


func _check_main_trigger() -> void:
	# 真实主场景 + 真实 Boss 小队：headless 自动部署，只验证 boss_intro_triggered 与计数。
	var c: Dictionary = CareerContractsScript.contract_at(7727, 27)
	_check(String(c.get("kind", "")) == "boss", "入场用例 #27 为额外 Boss")
	_check(GameState.career_plan(c), "入场用例合同可接")
	_triggered.clear()
	var packed: PackedScene = load("res://scenes/main.tscn")
	if packed == null:
		_check(false, "main.tscn 可加载")
		return
	var main_node: Node = packed.instantiate()
	main_node.connect("boss_intro_triggered", Callable(self, "_on_boss_intro"))
	add_child(main_node)
	var deadline := Time.get_ticks_msec() + 45000
	while _triggered.is_empty() and Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.2).timeout
	_check(_triggered.size() == 1, "真实 Boss 局发出 boss_intro_triggered 一次", str(_triggered))
	if not _triggered.is_empty():
		_check(_triggered[0] == "暗影 · 处决者", "额外 Boss 入场标题正确", _triggered[0])
		_check(int(main_node.get("_boss_intro_count")) == 1, "_boss_intro_count == 1")
		main_node.call("_maybe_play_boss_intro")
		await get_tree().process_frame
		_check(_triggered.size() == 1 and int(main_node.get("_boss_intro_count")) == 1, "同一局不会重复触发入场")
		# 本局统计口径：weapon_controller.gd 在每颗弹丸开火/命中时调用 career_bump("shots"/"hits")；
		# main 部署时快照基线，结算时 _collect_career_run_stats 取差值并统一四项字段。
		_check(int(main_node.get("_career_stats_shots0")) <= GameState.career_stat_int("shots") and int(main_node.get("_career_stats_hits0")) <= GameState.career_stat_int("hits"), "部署时已快照 shots/hits 基线")
		GameState.career_bump("shots", 12)
		GameState.career_bump("hits", 5)
		var run_stats: Dictionary = main_node.call("_collect_career_run_stats", {"kills": 3})
		_check(int(run_stats.get("kills", -1)) == 3 and int(run_stats.get("shots", -1)) == 12 and int(run_stats.get("hits", -1)) == 5, "本局统计取武器累计差值：kills=3 shots=12 hits=5", str(run_stats))
		_check(typeof(run_stats.get("kills")) == TYPE_INT and typeof(run_stats.get("shots")) == TYPE_INT and typeof(run_stats.get("hits")) == TYPE_INT and typeof(run_stats.get("elapsed")) == TYPE_FLOAT and float(run_stats.get("elapsed", -1.0)) >= 0.0, "四项字段类型为 int/int/int/float 秒", str(run_stats))
	main_node.queue_free()
	await get_tree().process_frame
