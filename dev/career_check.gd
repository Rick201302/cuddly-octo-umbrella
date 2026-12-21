extends Node
## 生涯累计 / 100 杀保底 / 手枪瞄具白名单 / 特殊枪固定配件 / 生涯合同结算 / 损坏词条 的自检。

## 新加的脚本还没进全局类缓存时，class_name 用不了，按 preload 引用（仓库既有约定）。
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const GearDamageScript := preload("res://scripts/game/gear_damage.gd")
const ItemsScript := preload("res://scripts/game/items.gd")
const InsuranceScript := preload("res://scripts/game/insurance.gd")
const MedicalCareScript := preload("res://scripts/game/medical_care.gd")
const CareerStateScript := preload("res://scripts/game/career_state.gd")
const MailAppScript := preload("res://scripts/ui/terminal/apps/mail_app.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const WeaponLoreScript := preload("res://scripts/weapons/weapon_lore.gd")
const RecoilModelScript := preload("res://scripts/weapons/recoil_model.gd")
const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")
const TrainingRangeScript := preload("res://scripts/game/training_range_builder.gd")
const CareerIntroScript := preload("res://scripts/ui/career_intro.gd")
const ProgressStoreScript := preload("res://scripts/game/progress_store.gd")
const StoryItemsScript := preload("res://scripts/game/story_items.gd")
const StoryCaseScript := preload("res://scripts/items/story_case.gd")
const MainScript := preload("res://scripts/main.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const AchievementScript := preload("res://scripts/game/achievements.gd")

var _failed := 0


## 等一张 main.tscn 真正建完：_world_ready 在导航烘焙、小队激活之后才置位。
## 固定帧数在慢机器上一定不够，等不到就返回 false 让断言自己报出来。
func _await_world_ready(main_node: Node, timeout_s := 60.0) -> bool:
	var deadline := Time.get_ticks_msec() + int(timeout_s * 1000.0)
	while Time.get_ticks_msec() < deadline:
		if main_node == null or not is_instance_valid(main_node):
			return false
		if bool(main_node.get("_world_ready")):
			return true
		await get_tree().create_timer(0.05).timeout
	print("CAREER: WORLD_READY 超时 %.0fs，测试继续跑会读到全零" % timeout_s)
	return false


func _ready() -> void:
	GameState.skip_save_load = true
	# 不继承真实存档槽里的临时开关（3 号槽可能留着 F1 的解锁全部），
	# 否则 tree_gate / armory_active 全真，「未解锁 / 不可用」类断言会整片反转。
	GameState.unlock_all = false
	GameState.training_range = false
	if GameState.campaign != null:
		GameState.campaign.run_active = false
		GameState.campaign.active_chapter = ""
	await get_tree().process_frame

	_check_career()
	_check_special_drop()
	_check_pistol_optics()
	_check_special_attachments()
	_check_special_weapon_gate()
	_check_rig_gate()
	_check_training_no_challenge()
	_check_career_contracts()
	_check_career_training()
	_check_training_free_and_kit()
	_check_training_layout()
	_check_career_pressure()
	_check_stealth()
	_check_career_settle()
	_check_bill_cycle()
	_check_career_abort()
	_check_career_resume()
	_check_slot_isolation()
	_check_intel_pickup()
	_check_economy_curve()
	_check_loot_autosell()
	_check_weapon_autosell()
	_check_insurance()
	_check_gear_damage()
	# 旧的七部位/黑肢/大出血自检针对硬核伤势；默认已改为单一血条，这里显式切到硬核。
	GameState.set_hardcore_mode(true)
	_check_wounds()
	GameState.set_hardcore_mode(false)
	_check_medical_side_effects()
	_check_injuries()
	_check_injury_settle()
	_check_story_items()
	_check_career_result_panel()
	_check_new_guns()
	_check_weapon_balance()
	_check_career_finished()
	await _check_career_intro()
	await _check_lobby_career_page()
	_check_armory()
	_check_gig()
	_check_pawn()
	await _check_raven_desktop()
	await _check_base_room()
	await _check_grid_map_staged()
	await _check_career_funds_gate()
	await _check_career_mission_plan()
	await _check_career_scene()
	_check_ash12()
	_check_final_battle_contract()
	_check_ng_plus()
	_check_device_ownership()

	print("CAREER: 失败=%d" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)


## 三个存档槽的成长数据不能共用一份文件。
## 「继续游戏」必须接着没打完的那一单：内存清空后靠生涯快照恢复，
## 且不能再收一次整备费/押金。
func _check_career_resume() -> void:
	GameState.career_abort()
	var st: Object = GameState.career
	st.roll_new()
	st.set_seed(77)
	st.slot = 6
	var contract: Dictionary = st.peek_contract()
	_expect("恢复测试有合同", not contract.is_empty())
	GameState.map_id = "ruined"
	_expect("恢复测试可接单", GameState.career_plan(contract))
	GameState.career_begin(1600)
	_expect("出击写入生涯快照", st.has_active_run())
	_expect("快照带整备费", int(st.run_setup_fee) == 1600, int(st.run_setup_fee))
	var saved_deposit := int(GameState.career_deposit)
	var credits_before := GameState.credits
	# 模拟关掉游戏：本局字段全丢，只剩存档里的快照。
	GameState.career_contract = {}
	GameState.career_deposit = 0
	GameState.career_deposit_paid = false
	GameState.career_setup_fee = 0
	GameState.insurance_ids.clear()
	GameState.career_pending = false
	_expect("内存清空后仍判定有未打完的单", GameState.career_has_live_run())
	_expect("能恢复那一单", GameState.career_resume())
	_expect("恢复出合同", GameState.career_active())
	_expect("恢复的是同一张合同",
		String(GameState.career_contract.get("title", "")) == String(contract.get("title", "")),
		String(GameState.career_contract.get("title", "")))
	_expect("恢复押金", GameState.career_deposit == saved_deposit,
		"%d vs %d" % [GameState.career_deposit, saved_deposit])
	_expect("恢复标记为继续", GameState.career_resuming)
	_expect("恢复不重复扣钱", GameState.credits == credits_before,
		"%d vs %d" % [GameState.credits, credits_before])
	var scene: Dictionary = CareerContractsScript.scene_of(contract)
	_expect("恢复按合同设地图", GameState.map_id == String(scene.get("map_id", "")),
		GameState.map_id)
	GameState.career_resuming = false
	GameState.career_abort()
	_expect("中止后快照清空", not GameState.career_has_live_run())


func _check_slot_isolation() -> void:
	ProgressStoreScript.set_slot(1)
	SaveSystem.current_slot = 1
	_expect("默认存档槽是 1", ProgressStoreScript.slot == 1, ProgressStoreScript.slot)
	_expect("成长数据文件带槽号",
		ProgressStoreScript.path_for("profile").ends_with("profile_1.cfg"),
		ProgressStoreScript.path_for("profile"))
	ProgressStoreScript.set_slot(3)
	_expect("换槽就换文件名",
		ProgressStoreScript.path_for("career").ends_with("career_3.cfg"),
		ProgressStoreScript.path_for("career"))
	ProgressStoreScript.set_slot(1)
	SaveSystem.select_slot(2)
	_expect("选槽同步成长数据槽",
		ProgressStoreScript.slot == 2 and SaveSystem.current_slot == 2,
		[ProgressStoreScript.slot, SaveSystem.current_slot])
	var armory_path := String(GameState.call("_armory_path"))
	_expect("军械库文件跟着槽走", armory_path.ends_with("armory_2.cfg"), armory_path)
	SaveSystem.select_slot(1)
	_expect("切回 1 号槽", ProgressStoreScript.slot == 1 and SaveSystem.current_slot == 1,
		[ProgressStoreScript.slot, SaveSystem.current_slot])


func _expect(label: String, ok: bool, actual: Variant = null) -> void:
	if ok:
		return
	_failed += 1
	print("CAREER: 失败 %s（%s）" % [label, str(actual)])


func _check_career() -> void:
	GameState.career_kills = 0
	GameState.career_kills_taliban = 0
	GameState.career_kills_blackfox = 0
	GameState.career_best_distance = 0.0
	GameState.career_by_weapon = {}
	GameState.career_maps = {}

	GameState.record_kill("taliban", "ar15", 120.0)
	GameState.record_kill("blackfox", "ar15", 40.0)
	GameState.record_kill("irregular", "hk416", 8.0)

	_expect("总击杀=3", GameState.career_kills == 3, GameState.career_kills)
	_expect("塔利班=1", GameState.career_kills_taliban == 1, GameState.career_kills_taliban)
	_expect("黑杰克=1", GameState.career_kills_blackfox == 1, GameState.career_kills_blackfox)
	_expect("最远=120", is_equal_approx(GameState.career_best_distance, 120.0), GameState.career_best_distance)
	_expect("枪械 m4a1=2", int(GameState.career_by_weapon.get("ar15", 0)) == 2, GameState.career_by_weapon)

	var ranking: Array = GameState.career_weapon_ranking(5)
	_expect("排行首位 m4a1", not ranking.is_empty() and String(ranking[0].get("name", "")) == "M4A1",
			ranking)
	var fav: Dictionary = GameState.career_favorite_weapon()
	_expect("最常用 M4A1", String(fav.get("name", "")) == "M4A1", fav)

	GameState.record_map_play("ruined_medium")
	GameState.record_map_win("ruined_medium")
	var rec: Dictionary = GameState.career_maps.get("ruined_medium", {})
	_expect("地图 1 局 1 胜", int(rec.get("plays", 0)) == 1 and int(rec.get("wins", 0)) == 1, rec)


func _check_special_drop() -> void:
	GameState.special_kill_progress = {"taliban": 0, "blackfox": 0}
	GameState.special_drop_pending = false
	for i in 99:
		GameState.record_kill("taliban", "ar15", 5.0)
	_expect("99 杀不掷骰", int(GameState.special_kill_progress.get("taliban", 0)) == 99, GameState.special_kill_progress)

	GameState.record_kill("taliban", "ar15", 5.0)
	_expect("满 100 归零", int(GameState.special_kill_progress.get("taliban", 0)) == 0, GameState.special_kill_progress)

	GameState.special_drop_pending = true
	var dropped := GameState.take_pending_special_drop()
	_expect("保底取出非空", dropped != "", dropped)
	_expect("取后清空", not GameState.special_drop_pending, GameState.special_drop_pending)
	_expect("取出的是特殊枪", WeaponDefs.is_special(dropped), dropped)


## 缴获限定武器开局不能白用：必须真正捡起来登记进 owned_weapons。
func _check_special_weapon_gate() -> void:
	var saved: Array[String] = GameState.owned_weapons.duplicate()
	GameState.owned_weapons.clear()
	var pool := WeaponDefs.special_ids()
	var special := String(pool[0]) if not pool.is_empty() else ""
	_expect("特殊武器数据存在", special != "")
	_expect("特殊武器开局不可用", not GameState.weapon_available(special), special)
	_expect("特殊武器不进商店", not GameState.buy_weapon(special), special)
	GameState.grant_special_weapon(special)
	_expect("缴获后登记", GameState.weapon_owned(special), special)
	_expect("登记后可用", GameState.weapon_available(special), special)
	GameState.owned_weapons = saved


## 胸挂走和护甲一样的门禁：升级树点过 + 买断才能穿。
func _check_rig_gate() -> void:
	var lo := GameState.player_loadout
	var saved_unlocked: Array = GameState.profile.unlocked.duplicate()
	var saved_owned: Array[String] = GameState.owned_gear.duplicate()
	var saved_carrier := lo.carrier_id
	var saved_material := lo.plate_material
	var saved_level := lo.plate_level
	var saved_parts: Array[String] = lo.plate_parts.duplicate()
	var saved_helmet := lo.helmet_id
	var saved_mask := lo.mask_id
	var saved_headset := lo.headset_id
	var saved_rig := lo.rig_id
	GameState.profile.unlocked.clear()
	GameState.owned_gear.clear()
	_expect("胸挂归类", GameState.gear_kind("rig_light") == "rig", GameState.gear_kind("rig_light"))
	_expect("胸挂有价格", GameState.gear_price("rig_light") == 500, GameState.gear_price("rig_light"))
	_expect("胸挂初始未解锁", not GameState.gear_unlocked("rig_light"))
	_expect("胸挂初始不可用", not GameState.gear_available("rig_light"))
	GameState.profile.unlocked.append("gear_rig_light")
	_expect("点树后解锁", GameState.gear_unlocked("rig_light"))
	_expect("解锁未买断不可用", not GameState.gear_available("rig_light"))
	GameState.owned_gear.append("rig_light")
	_expect("买断后可用", GameState.gear_available("rig_light"))
	lo.set_rig("rig_heavy")
	GameState.sanitize_gear()
	_expect("越权胸挂被降级", lo.rig_id != "rig_heavy", lo.rig_id)
	GameState.profile.unlocked = saved_unlocked
	GameState.owned_gear = saved_owned
	lo.set_carrier(saved_carrier)
	lo.set_plate_material(saved_material)
	lo.set_plate_level(saved_level)
	lo.set_plate_parts(saved_parts)
	lo.set_helmet(saved_helmet)
	lo.set_mask(saved_mask)
	lo.set_headset(saved_headset)
	lo.set_rig(saved_rig)


## 生涯训练合同不该出现靶场挑战台。
func _check_training_no_challenge() -> void:
	var range := TrainingRangeScript.new()
	add_child(range)
	range.call("configure_career", 2)
	range.call("_add_challenge_console")
	_expect("生涯训练不摆挑战台", range.get("_console_tip") == null)
	range.queue_free()


func _check_pistol_optics() -> void:
	_expect("手枪拒 4x", not Items.attachment_allowed("scope4x", "p320", "optic"), Items.attachment_allowed("scope4x", "p320", "optic"))
	_expect("手枪拒热像", not Items.attachment_allowed("thermal", "p320", "optic"), "")
	_expect("手枪收红点", Items.attachment_allowed("reddot_micro", "p320", "optic"), "")
	_expect("手枪收机瞄", Items.attachment_allowed("iron_pistol", "p320", "optic"), "")
	_expect("步枪收 4x", Items.attachment_allowed("scope4x", "ar15", "optic"), "")


# ---- 生涯合同（60 张 / 种子 / 幕 / 情报 / 结局）----

func _check_career_contracts() -> void:
	# 同一种子必须逐张一致，换种子必须不同：否则读档会看到另一套合同。
	var a := CareerContractsScript.contract_at(12345, 17)
	var b := CareerContractsScript.contract_at(12345, 17)
	var c := CareerContractsScript.contract_at(12346, 17)
	_expect("同种子同序号合同一致", String(a["title"]) == String(b["title"])
			and String(a["kind"]) == String(b["kind"]))
	_expect("换种子合同变化", String(a["title"]) != String(c["title"])
			or String(a["kind"]) != String(c["kind"]), "%s vs %s" % [a["title"], c["title"]])

	# 12 张固定骨架必须落位，训练 1–4 全部是 training 且不给钱。
	for slot in range(1, 5):
		var t := CareerContractsScript.contract_at(999, slot)
		_expect("训练 #%d 类型" % slot, String(t["kind"]) == "training", t["kind"])
		_expect("训练 #%d 无佣金" % slot, int(t["pay"]) == 0, t["pay"])
	for row in CareerContractsScript.FIXED:
		var slot := int(row["slot"])
		var got := CareerContractsScript.contract_at(999, slot)
		_expect("固定 #%d 标题" % slot, String(got["title"]) == String(row["title"]), got["title"])

	# 每张随机合同字段齐全，评级限定在本幕池内。
	for slot in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
		var k := CareerContractsScript.contract_at(424242, slot)
		for field in ["slot", "act", "kind", "rating", "map", "title", "objectives", "xp"]:
			_expect("#%d 缺字段 %s" % [slot, field], k.has(field))
		# 固定骨架（幕收尾）允许比本幕随机池高一档：那是给玩家的坎。
		if CareerContractsScript.fixed_def(slot).is_empty():
			var act := int(k["act"])
			var pool: Array = CareerContractsScript.ACT_RATINGS[clampi(act, 0, 3)]
			_expect("#%d 评级越幕" % slot, pool.has(String(k["rating"])), k["rating"])

	# 带情报的合同总数必须盖过结局 C 的门槛：只允许多出几张容错。
	var intel := 0
	for slot in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
		if bool(CareerContractsScript.contract_at(777, slot)["intel"]):
			intel += 1
	_expect("情报保底够结局 C 门槛", intel >= CareerContractsScript.INTEL_TOTAL,
		"%d/%d" % [intel, CareerContractsScript.INTEL_TOTAL])
	_expect("结局 C 要漏一张就断", CareerContractsScript.INTEL_TOTAL > 12,
		CareerContractsScript.INTEL_TOTAL)
	# 相邻两张随机合同不撞类型、不撞地图。
	var repeat_kind := 0
	var repeat_map := 0
	for slot_i in range(2, CareerContractsScript.CONTRACT_TOTAL + 1):
		var cur: Dictionary = CareerContractsScript.contract_at(777, slot_i)
		var pre: Dictionary = CareerContractsScript.contract_at(777, slot_i - 1)
		if not bool(cur.get("random", false)) or not bool(pre.get("random", false)):
			continue
		if String(cur.get("kind", "")) == String(pre.get("kind", "")):
			repeat_kind += 1
		if String(cur.get("map", "")) == String(pre.get("map", "")):
			repeat_map += 1
	_expect("相邻两张不撞类型", repeat_kind == 0, repeat_kind)
	_expect("相邻两张不撞地图", repeat_map == 0, repeat_map)
	# 简报是给玩家的：不能出现内部 id、设计者口径，也不能报对方编制。
	var god_words := ["判定顺序", "clear_area", "assassinate", "sabotage",
		"recon", "extract", "defend", "recover", "rescue", "杂兵", "精锐"]
	var bad_text: Array = []
	for slot_i in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
		var row := CareerContractsScript.contract_at(777, slot_i)
		var text := String(row.get("briefing", "")) + "\n" + String(row.get("meta", ""))
		for w in god_words:
			if text.contains(String(w)):
				bad_text.append("%d:%s" % [slot_i, w])
		for obj in row.get("objectives", []):
			var line := String(obj)
			if line.is_empty() or line.contains("_") or line == "按结局分支执行":
				bad_text.append("%d:obj=%s" % [slot_i, line])
	_expect("简报只说玩家能知道的", bad_text.is_empty(), str(bad_text).left(160))
	_expect("结局局不写判定流程",
			not String(CareerContractsScript.fixed_def(60).get("briefing", "")).contains("判定"))
	# 每张合同的建图参数必须落到真实存在的地图 id 与尺寸档，
	# 否则接单后 main.tscn 会拿一个没有生成器的 map_id 去建图。
	var bad_scene: Array = []
	# range 是训练单专用的靶场：main.tscn 认到 training 合同就建这块图，不走城区生成器。
	var known_maps := ["ruined", "ind04", "district", "longstreet", "range"]
	for slot_i in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
		var sc: Dictionary = CareerContractsScript.scene_of(CareerContractsScript.contract_at(777, slot_i))
		var mid := String(sc.get("map_id", ""))
		var msize := String(sc.get("map_size", ""))
		if not known_maps.has(mid) or not ["small", "medium", "large"].has(msize):
			bad_scene.append("%d:%s/%s" % [slot_i, mid, msize])
	_expect("60 张合同地图都可建图", bad_scene.is_empty(), str(bad_scene).left(120))
	# 每幕 4 个保底位，挪位时不能撞车（第 1 幕原来两个都落到 slot 5，只剩 2 个保底）。
	for act_i in 4:
		var guarantees := 0
		for slot_i in range(CareerContractsScript.ACT_BREAKS[act_i] + 1,
				CareerContractsScript.ACT_BREAKS[act_i + 1]):
			if CareerContractsScript._intel_slot(act_i, slot_i):
				guarantees += 1
		_expect("每幕情报保底 %d 个（幕 %d）" % [CareerContractsScript.INTEL_PER_ACT, act_i],
			guarantees == CareerContractsScript.INTEL_PER_ACT, guarantees)

	# 三结局判定优先级 C > A > B；C 要情报 + 档案双满足。
	var rich := {"intel_found": 0, "cash": CareerContractsScript.ENDING_A_CASH, "story_found": 0}
	var full := {"intel_found": CareerContractsScript.INTEL_TOTAL, "cash": 0,
		"story_found": CareerContractsScript.STORY_REQUIRED}
	_expect("结局C 情报与档案齐全", CareerContractsScript.ending_for(full, 60) == "C")
	_expect("结局C 缺档案不算", CareerContractsScript.ending_for(
		{"intel_found": CareerContractsScript.INTEL_TOTAL, "cash": 0,
			"story_found": CareerContractsScript.STORY_REQUIRED - 1}, 60) != "C")
	_expect("结局C 缺一份情报不算", CareerContractsScript.ending_for(
		{"intel_found": CareerContractsScript.INTEL_TOTAL - 1, "cash": 0,
			"story_found": CareerContractsScript.STORY_REQUIRED}, 60) != "C")
	_expect("结局A 钱够且末段", CareerContractsScript.ending_for(rich, 60) == "A")
	_expect("结局B 都不满足", CareerContractsScript.ending_for(
		{"intel_found": 0, "cash": 0, "story_found": 0}, 60) == "B")
	_expect("结局 A 不在窗口不触发", CareerContractsScript.ending_for(rich, 40) == "")
	# 情报集齐也不能在中途收尾：三个结局都只在第 60 张判。
	_expect("结局 C 不在中途触发", CareerContractsScript.ending_for(full, 50) == "")

	# 三结局都要有正文：结算面板与大厅结局页逐段读 EPILOGUE，缺一段就只剩一句话。
	for eid in ["A", "B", "C"]:
		var lines: Array = CareerContractsScript.epilogue_of(eid)
		_expect("结局 %s 有正文段落" % eid, lines.size() >= 2, lines.size())
		var joined := ""
		for one in lines:
			_expect("结局 %s 段落非空" % eid, String(one).length() >= 10, one)
			joined += String(one)
		_expect("结局 %s 正文接世界观" % eid, joined.contains("灰隼") or joined.contains("三号井"), joined)

	# 旧世界观的「塔利班」只留在派系 id 里，显示文本一律改曜石保安。
	_expect("曜石保安派系显示名", FactionsScript.label("taliban") == "曜石保安", FactionsScript.label("taliban"))
	_expect("曜石保安派系说明不写旧名", not FactionsScript.description("taliban").contains("塔利班"),
		FactionsScript.description("taliban"))
	var taliban_entries: Array = AchievementScript.ENTRIES
	var legacy_name_hits := 0
	for entry in taliban_entries:
		if String(entry.get("desc", "")).contains("塔利班"):
			legacy_name_hits += 1
	_expect("成就文案不写旧名", legacy_name_hits == 0, legacy_name_hits)

	# 难度线性：第 1 张 0.55 → 第 60 张 1.0，逐张递增，不按幕跳档。
	_expect("第一张强度 0.55", is_equal_approx(CareerContractsScript.threat_for(1), 0.55),
			CareerContractsScript.threat_for(1))
	_expect("最后一张强度 1.0", is_equal_approx(CareerContractsScript.threat_for(60), 1.0),
			CareerContractsScript.threat_for(60))
	var expected_mid := 0.55 + 0.45 * 29.0 / 59.0
	_expect("中段强度线性", is_equal_approx(CareerContractsScript.threat_for(30), expected_mid),
			CareerContractsScript.threat_for(30))
	var linear_ok := true
	for i in range(1, 60):
		if CareerContractsScript.threat_for(i + 1) <= CareerContractsScript.threat_for(i):
			linear_ok = false
			break
	_expect("强度严格递增", linear_ok)
	_expect("无序号按 1.0", is_equal_approx(CareerContractsScript.threat_for(0), 1.0))
	# 前情提要：新档必须重新见到，界面结构至少是 CanvasLayer + 四段正文。
	GameState.career.intro_seen = true
	GameState.career.roll_new()
	_expect("新档重置前情提要", not GameState.career.intro_seen)
	_expect("前情提要正文四段", CareerIntroScript.PARAGRAPHS.size() == 4,
			CareerIntroScript.PARAGRAPHS.size())


# ---- 潜行：发现进度渐进（不做背后处决） ----

func _check_stealth() -> void:
	_expect("潜行 近距发现快于远距", EnemyAgent.SPOT_TIME_NEAR < EnemyAgent.SPOT_TIME_FAR,
			EnemyAgent.SPOT_TIME_NEAR)
	_expect("潜行 进度会衰减", EnemyAgent.SPOT_DECAY > 0.0, EnemyAgent.SPOT_DECAY)
	_expect("潜行 有可疑阈值", EnemyAgent.SPOT_SUSPICIOUS > 0.0 and EnemyAgent.SPOT_SUSPICIOUS < 1.0,
			EnemyAgent.SPOT_SUSPICIOUS)
	var enemy := EnemyAgent.new()
	add_child(enemy)
	_expect("潜行 不提供背后处决", not enemy.has_method("stealth_kill")
			and not enemy.has_method("can_be_taken_down_by"))
	enemy.queue_free()
	var player_node: Node = Player.new()
	_expect("潜行 玩家无背后处决入口", not player_node.has_method("_try_stealth_kill"))
	player_node.free()
	var main_node: Node = MainScript.new()
	_expect("生涯 开局随机出生入口存在", main_node.has_method("_career_spawn_point"))
	main_node.free()


# ---- 训练合同零死亡：只对前 4 张生效，规则惩罚仍然穿透 ----

func _check_career_training() -> void:
	GameState.career_abort()
	_expect("训练免伤 无合同不生效", not GameState.career_training_safe())
	var contract := CareerContractsScript.contract_at(999, 1)
	GameState.career_plan(contract)
	GameState.career_begin(1000)
	_expect("训练免伤 第 1 张生效", GameState.career_training_safe())
	GameState.career_abort()
	var normal := CareerContractsScript.contract_at(999, 5)
	GameState.career_plan(normal)
	GameState.career_begin(1000)
	_expect("训练免伤 普通合同不生效", not GameState.career_training_safe())
	GameState.career_abort()


# ---- 训练合同不花钱、第 3 张配发铁丝网 ----

func _check_training_free_and_kit() -> void:
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.set_seed(77)
	GameState.career.slot = 3
	GameState.credits = 100
	_expect("训练 3 可接", GameState.career_plan(CareerContractsScript.fixed_def(3)))
	_expect("训练合同不收整备费", GameState.deployment_cost() == 0, GameState.deployment_cost())
	_expect("训练合同不收押金", GameState.career_deposit_due() == 0, GameState.career_deposit_due())
	GameState.career_begin(0)
	_expect("训练整备费锁定为 0", GameState.career_setup_fee == 0, GameState.career_setup_fee)
	GameState.career_training_grant_kit()
	_expect("训练 3 配发三卷铁丝网", GameState.deployable_left("wire_obstacle") >= 3,
		GameState.deployable_left("wire_obstacle"))
	_expect("训练 3 自动选中铁丝网", String(GameState.equipped_deployable) == "wire_obstacle",
		GameState.equipped_deployable)
	GameState.career_abort()


# ---- 训练撤离点：就在出发位旁边，不再横穿整条靶场 ----

func _check_training_layout() -> void:
	var range_node: Node = TrainingRangeScript.new()
	range_node.call("configure_career", 3)
	var spawn: Vector3 = TrainingRangeScript.CAREER_SPAWN
	var ext: Vector3 = range_node.call("career_extraction_point")
	var dist := spawn.distance_to(ext)
	_expect("训练撤离点不再横穿靶场", dist <= 40.0, dist)
	_expect("训练撤离点不压出生点", dist > MissionDefsScript.EXTRACTION_RADIUS, dist)
	range_node.free()


# ---- 前期压制：非生涯不动，幕一按 0.55 放宽敌人 ----

func _check_career_pressure() -> void:
	GameState.career_abort()
	var squad := Squad.new()
	add_child(squad)
	var neutral := {"reaction_time": 0.45, "fire_interval": 0.32, "spread_mult": 1.0}
	squad.call("_apply_career_threat", neutral)
	_expect("非生涯不改敌人参数", is_equal_approx(float(neutral["spread_mult"]), 1.0)
			and is_equal_approx(float(neutral["reaction_time"]), 0.45), neutral)
	_expect("非生涯压制系数 1.0", is_equal_approx(float(squad.call("_career_threat")), 1.0))

	GameState.career.roll_new()
	GameState.career.set_seed(2026)
	GameState.career.slot = 5
	GameState.credits = 20000
	GameState.career_plan(CareerContractsScript.contract_at(2026, 5))
	GameState.career_begin(1000)
	_expect("前期压制系数走线性曲线", is_equal_approx(
			float(squad.call("_career_threat")), CareerContractsScript.threat_for(5)),
			squad.call("_career_threat"))
	var softened := {"reaction_time": 0.45, "fire_interval": 0.32, "spread_mult": 1.0}
	squad.call("_apply_career_threat", softened)
	_expect("幕一反应变慢", float(softened["reaction_time"]) > 0.7, softened)
	_expect("幕一射速变慢", float(softened["fire_interval"]) > 0.5, softened)
	_expect("幕一枪法放宽", float(softened["spread_mult"]) > 1.5, softened)
	GameState.career_abort()
	squad.queue_free()


# ---- 合同结算（押金 / 佣金 / 责任账单 / 满级经验）----

func _check_career_settle() -> void:
	GameState.career.roll_new()
	GameState.career.set_seed(2026)
	GameState.career.slot = 5
	GameState.credits = 20000
	GameState.profile.level = 5
	GameState.profile.xp = 0
	var before := GameState.credits
	var contract := GameState.career_begin(2000)
	_expect("领到第 5 张", int(contract.get("slot", 0)) == 5, contract.get("slot"))
	_expect("押金按 5 级 45%", GameState.career_deposit == 900, GameState.career_deposit)
	_expect("部署台显示的押金与实扣一致", GameState.career_deposit_due() == 900,
		GameState.career_deposit_due())
	# 押金必须真的从现金扣走，否则就是空中楼阁。
	_expect("押金出击时实扣", GameState.career_charge_deposit() and GameState.career_deposit_paid)
	_expect("扣完余额少 900", GameState.credits == before - 900,
		"%d vs %d" % [GameState.credits, before - 900])

	var res := GameState.career_settle(true)
	_expect("结算后押金标记清空", not GameState.career_deposit_paid)
	_expect("结算成功", bool(res.get("cleared", false)))
	_expect("佣金为正", int(res.get("pay", 0)) > 0, res.get("pay"))
	_expect("佣金与押金无关地退款", int(res.get("deposit_back", 0)) == 900, res.get("deposit_back"))
	var expect_credits := before + int(res.get("pay", 0)) - int(res.get("bill_settled", 0))
	_expect("现金入账正确", GameState.credits == expect_credits,
			"%d vs %d" % [GameState.credits, expect_credits])
	_expect("进度推进到第 6 张", GameState.career.next_slot() == 6, GameState.career.next_slot())

	# 失败：押金不退、记责任扣款，5 张后周期结算一次性划走。
	GameState.career_begin(2000)
	var fail := GameState.career_settle(false)
	_expect("失败责任扣款 > 0", int(fail.get("liability", 0)) > 0, fail.get("liability"))
	_expect("失败不给佣金", int(fail.get("pay", 0)) == 0, fail.get("pay"))

	GameState.career.bill_period_index = 5
	GameState.career.bill_owed = 300
	var cash_before := GameState.credits
	var cleared_cash := mini(300, cash_before)
	GameState.career_begin(0)
	var res2 := GameState.career_settle(true)
	_expect("周结算划走责任金", int(res2.get("bill_settled", 0)) == cleared_cash,
			res2.get("bill_settled"))

	# 满级后经验继续涨但不再发点。
	GameState.profile.level = GameState.profile.MAX_LEVEL
	GameState.profile.xp = 0
	var levels := GameState.profile.add_xp(5000)
	_expect("满级不升级", levels == 0, levels)
	_expect("满级经验仍增长", int(GameState.profile.xp) == 5000, GameState.profile.xp)


# ---- 情报必须真从局里带出来才算数 ----

func _intel_contract_slot() -> int:
	for s in range(1, CareerContractsScript.CONTRACT_TOTAL + 1):
		if bool(CareerContractsScript.contract_at(2026, s).get("intel", false)):
			return s
	return 0


func _check_intel_pickup() -> void:
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.set_seed(2026)
	var slot := _intel_contract_slot()
	_expect("种子 2026 里有带情报的合同", slot > 0, slot)
	if slot <= 0:
		return
	GameState.career.intel_found = 0
	GameState.career.slot = slot
	GameState.credits = 5000
	GameState.career_begin(500)
	GameState.career_settle(true)
	_expect("没把情报带回来不计数", int(GameState.career.intel_found) == 0,
		GameState.career.intel_found)
	GameState.career.slot = slot
	GameState.career_begin(500)
	GameState.career_run_intel = true
	GameState.career_settle(true)
	_expect("情报带回来 +1", int(GameState.career.intel_found) == 1,
		GameState.career.intel_found)


# ---- M5 经济调平：60 张全程模拟，看 A 线门槛是否站得住 ----

## 按给定每幕整备费跑完一套 60 张，返回现金曲线与结局。
func _simulate_career(fees: Array) -> Dictionary:
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.set_seed(7727)
	GameState.career.slot = 0
	GameState.career.bill_owed = 0
	GameState.career.bill_period_index = 0
	GameState.career.intel_found = 0
	GameState.credits = 0
	GameState.profile.level = 1
	GameState.profile.xp = 0
	var cash_at := {}
	var total_pay := 0
	var guard := 0
	while not GameState.career.is_finished() and guard < 70:
		guard += 1
		var contract := GameState.career.peek_contract()
		if contract.is_empty():
			break
		var slot := int(contract.get("slot", 0))
		var kind := String(contract.get("kind", ""))
		var fee: int = 0 if kind == "training" else int(fees[mini(int(contract.get("act", 0)), fees.size() - 1)])
		GameState.career_begin(fee)
		if GameState.career_deposit > 0:
			GameState.career_charge_deposit()
		var res := GameState.career_settle(true)
		total_pay += int(res.get("pay", 0))
		cash_at[slot] = GameState.credits
	return {"guard": guard, "cash": cash_at, "pay": total_pay,
		"ending": GameState.career.ending, "completed": GameState.career.completed,
		"a_met": GameState.career.a_window_met}


func _check_economy_curve() -> void:
	# 中档配装：全程不买许可、不买枪、不投保，只付整备费。
	var mid := _simulate_career([0, 300, 600, 900, 1200])
	var cash_at: Dictionary = mid["cash"]
	var cash60 := int(cash_at.get(60, 0))
	print("CAREER: 经济曲线 中档配装 现金@58=%d @59=%d @60=%d 佣金合计=%d 情报=%d 结局=%s" % [
		int(cash_at.get(58, 0)), int(cash_at.get(59, 0)), cash60, int(mid["pay"]),
		GameState.career.intel_found, mid["ending"]])
	_expect("中档配装跑满 60 张", int(mid["guard"]) == 60, mid["guard"])
	_expect("中档配装现金为正", cash60 > 0, cash60)
	_expect("中档配装打不到 A 线（否则门槛形同虚设）", cash60 < CareerContractsScript.ENDING_A_CASH, cash60)
	_expect("中档配装现金落在校准区间", cash60 >= 80000 and cash60 <= 98000, cash60)

	# 高档配装：整备费高，佣金也高，A 线应该能达成，且必须在第 60 张才判。
	var rich_fees := [0, 800, 1600, 2400, 3200]
	var rich := _simulate_career(rich_fees)
	var rich_cash: Dictionary = rich["cash"]
	print("CAREER: 经济曲线 高档配装 现金@58=%d @60=%d 结局=%s 完成=%d" % [
		int(rich_cash.get(58, 0)), int(rich_cash.get(60, 0)), rich["ending"], int(rich["completed"])])
	_expect("高档配装跑满 60 张", int(rich["guard"]) == 60, rich["guard"])
	_expect("A 线不在中途触发", int(rich["completed"]) == 60, rich["completed"])
	_expect("高档配装达成 A 线", String(rich["ending"]) == "A" and bool(rich["a_met"]),
		"%s / %s" % [rich["ending"], str(rich["a_met"])])
	_expect("A 线现金过门槛", int(rich_cash.get(60, 0)) >= CareerContractsScript.ENDING_A_CASH,
		int(rich_cash.get(60, 0)))
	_expect("高档配装现金落在校准区间",
		int(rich_cash.get(60, 0)) >= 135000 and int(rich_cash.get(60, 0)) <= 150000,
		int(rich_cash.get(60, 0)))


# ---- 战利品自动出售：撤离成功变现，失败丢掉 ----

func _check_loot_autosell() -> void:
	GameState.career_abort()
	# 经济曲线跑完会留下 completed = 60 的「已完结」状态，这里要先清掉，否则接单会被拒。
	GameState.career.completed = 0
	GameState.career.ending = ""
	GameState.career.slot = 6
	GameState.career.bill_owed = 0
	GameState.career.bill_period_index = 0
	GameState.profile.level = 5
	GameState.profile.xp = 0
	GameState.inventory.clear()
	GameState._damaged_counts = {}
	GameState.credits = 5000

	var before := GameState.credits
	GameState.career_plan(CareerContractsScript.contract_at(999, 6))
	GameState.career_begin(1000)
	GameState.add_item("bandage", 3)
	var res := GameState.career_settle(true)
	var sold := int(res.get("loot_sold", 0))
	_expect("战利品自动出售有收入", sold > 0, sold)
	_expect("战利品卖出后清空库存", GameState.item_count("bandage") == 0,
			GameState.item_count("bandage"))
	var expect_credits := before + int(res.get("pay", 0)) + sold - int(res.get("bill_settled", 0))
	_expect("自动出售计入现金", GameState.credits == expect_credits,
			"%d vs %d" % [GameState.credits, expect_credits])

	# 失败局：捡到的东西不能留着下次用。
	GameState.career.bill_owed = 0
	GameState.career_plan(CareerContractsScript.contract_at(999, 6))
	GameState.career_begin(1000)
	GameState.add_item("bandage", 2)
	var fail := GameState.career_settle(false)
	_expect("失败不结算战利品", int(fail.get("loot_sold", 0)) == 0, fail.get("loot_sold"))
	_expect("失败丢弃局内战利品", GameState.item_count("bandage") == 0,
			GameState.item_count("bandage"))

	# 训练关「拾取物资」闸读的是 career_run_loot：开局清零，进包就加，跨局不串。
	GameState.inventory.clear()
	GameState.career_plan(CareerContractsScript.contract_at(999, 6))
	GameState.career_begin(1000)
	_expect("拾取计数开局归零", GameState.career_run_loot == 0, GameState.career_run_loot)
	GameState.add_item("bandage", 2)
	_expect("拾取计数按件累加", GameState.career_run_loot == 2, GameState.career_run_loot)
	GameState.career_abort()


func _check_career_abort() -> void:
	GameState.career_abort()
	GameState.career.slot = 6
	GameState.inventory.clear()
	GameState._damaged_counts = {}
	GameState.credits = 5000
	GameState.profile.level = 5
	GameState.deployed_weapon_ids.assign(["pistol"])
	GameState.deployed_slot_keys.assign(["sidearm"])

	var period_before := int(GameState.career.bill_period_index)
	var failed_before := int(GameState.career.failed)
	GameState.career_plan(CareerContractsScript.contract_at(999, 6))
	GameState.career_begin(1000)
	var dep := GameState.career_deposit
	_expect("押金出击前已算好", dep > 0, dep)
	GameState.career_charge_deposit()
	var after_charge := GameState.credits
	GameState.add_item("bandage", 3)
	_expect("中途退出前拾取在包里", GameState.item_count("bandage") == 3, GameState.item_count("bandage"))

	GameState.career_abort()
	_expect("中途退出不退还押金", GameState.credits == after_charge,
			"%d vs %d" % [GameState.credits, after_charge])
	_expect("中途退出丢弃局内拾取", GameState.item_count("bandage") == 0,
			GameState.item_count("bandage"))
	_expect("中途退出清空押金标记", not GameState.career_deposit_paid)
	_expect("中途退出清空合同", GameState.career_contract.is_empty())
	_expect("中途退出不算一单", int(GameState.career.bill_period_index) == period_before,
			"%d vs %d" % [GameState.career.bill_period_index, period_before])
	_expect("中途退出不算失败", int(GameState.career.failed) == failed_before,
			"%d vs %d" % [GameState.career.failed, failed_before])


# ---- INS 保险 ----

func _check_weapon_autosell() -> void:
	GameState.career_abort()
	# 经济曲线跑完会留下 completed = 60 的「已完结」状态，这里要先清掉，否则接单会被拒。
	GameState.career.completed = 0
	GameState.career.ending = ""
	GameState.career.slot = 6
	GameState.career.bill_owed = 0
	GameState.career.bill_period_index = 0
	GameState.profile.level = 5
	GameState.profile.xp = 0
	GameState.credits = 5000
	GameState.inventory.clear()
	GameState._damaged_counts = {}
	# 出击配装只有手枪；捡到的步枪在快照之外，结算后必须折现并还原配装。
	GameState.deployed_weapon_ids.assign(["pistol"])
	GameState.deployed_slot_keys.assign(["sidearm"])
	var gun_id := ""
	var gun_price := 0
	for def in WeaponDefsScript.all():
		if def != null and not def.special and def.price > 0:
			gun_id = def.id
			gun_price = def.price
			break
	_expect("有可折现的枪", gun_id != "", gun_id)
	if gun_id == "":
		return
	var resale := GameState.weapon_resale_price(gun_id)
	_expect("二手枪五折", resale == int(round(float(gun_price) * 0.5)), "%d vs %d" % [resale, gun_price])

	var before := GameState.credits
	GameState.career_plan(CareerContractsScript.contract_at(999, 6))
	GameState.career_begin(1000)
	GameState.career_note_weapon(gun_id)
	GameState.career_note_weapon(gun_id)
	GameState.career_note_weapon("pistol")
	_expect("捡枪只记一次", GameState._run_weapons.size() == 1, GameState._run_weapons.size())
	_expect("配装里的枪不算捡的", not GameState._run_weapons.has("pistol"))
	# 模拟拾枪：配装里多一把，结算应折现并还原。
	GameState.deployed_weapon_ids.assign([gun_id, "pistol"])
	GameState.deployed_slot_keys.assign(["large1", "sidearm"])
	var res := GameState.career_settle(true)
	_expect("缴获武器卖出有收入", int(res.get("weapons_sold", 0)) == resale, res.get("weapons_sold"))
	_expect("缴获武器单独结算", int(res.get("loot_sold", 0)) == 0, res.get("loot_sold"))
	var expect_credits := before + int(res.get("pay", 0)) + int(res.get("loot_sold", 0)) \
		+ int(res.get("weapons_sold", 0)) - int(res.get("bill_settled", 0))
	_expect("缴获武器钱进账", GameState.credits == expect_credits, "%d vs %d" % [GameState.credits, expect_credits])
	_expect("结算还原出击配装", GameState.deployed_weapon_ids.size() == 1 and GameState.deployed_weapon_ids[0] == "pistol",
		GameState.deployed_weapon_ids)

	# 失败局：缴获的枪也丢掉，配装照样还原。
	GameState.career.bill_owed = 0
	GameState.career_plan(CareerContractsScript.contract_at(999, 6))
	GameState.career_begin(1000)
	GameState.career_note_weapon(gun_id)
	GameState.deployed_weapon_ids.assign([gun_id, "pistol"])
	GameState.deployed_slot_keys.assign(["large1", "sidearm"])
	var fail := GameState.career_settle(false)
	_expect("失败不算缴获武器", int(fail.get("weapons_sold", 0)) == 0, fail.get("weapons_sold"))
	_expect("失败也还原出击配装", GameState.deployed_weapon_ids.size() == 1 and GameState.deployed_weapon_ids[0] == "pistol",
		GameState.deployed_weapon_ids)
	GameState.career_abort()


# ---- 责任账单：每 5 张合同划一次，失败也计数，提前不扣 ----
func _check_bill_cycle() -> void:
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.set_seed(555)
	GameState.career.completed = 0
	GameState.career.failed = 0
	GameState.career.ending = ""
	GameState.career.bill_owed = 0
	GameState.career.bill_settled = 0
	GameState.career.bill_period_index = 0
	GameState.profile.level = 5
	GameState.profile.xp = 0
	GameState.inventory.clear()
	GameState._damaged_counts = {}
	GameState.deployed_weapon_ids.assign(["pistol"])
	GameState.deployed_slot_keys.assign(["sidearm"])

	# 失败一单：slot 不前进、账单周期 +1、责任扣款记进 bill_owed。
	GameState.career.slot = 6
	GameState.credits = 5000
	GameState.career_plan(CareerContractsScript.contract_at(999, 6))
	GameState.career_begin(1000)
	var dep := GameState.career_deposit
	var fail := GameState.career_settle(false)
	_expect("失败不推合同游标", int(GameState.career.slot) == 6, GameState.career.slot)
	_expect("失败记一次", int(GameState.career.failed) == 1, GameState.career.failed)
	_expect("失败也推进账单周期", int(GameState.career.bill_period_index) == 1,
		GameState.career.bill_period_index)
	var liability := int(fail.get("liability", 0))
	_expect("失败记责任扣款", liability == GameState.career.late_liability_amount(dep, 5) \
		and liability > 0, liability)
	_expect("扣款进未结账单", int(GameState.career.bill_owed) == liability, GameState.career.bill_owed)

	# 失败已算第 1 单，再连续成功 3 单（累计 4 单）：满 5 单之前一分不扣。
	for i in 3:
		GameState.career_plan(CareerContractsScript.contract_at(999, int(GameState.career.slot)))
		GameState.career_begin(1000)
		var res := GameState.career_settle(true)
		_expect("周期未到不划账", int(res.get("bill_settled", 0)) == 0 and int(GameState.career.bill_owed) > 0,
			"第 %d 单：settled=%s owed=%s" % [i + 2, res.get("bill_settled"), GameState.career.bill_owed])
	# 第 5 单（失败那次也算 1 单）：一次性把账单划走，周期归零。
	GameState.career_plan(CareerContractsScript.contract_at(999, int(GameState.career.slot)))
	GameState.career_begin(1000)
	var last := GameState.career_settle(true)
	_expect("满 5 单划走账单", int(last.get("bill_settled", 0)) > 0, last.get("bill_settled"))
	_expect("账单划完清零", int(GameState.career.bill_owed) == 0, GameState.career.bill_owed)
	_expect("周期归零", int(GameState.career.bill_period_index) == 0, GameState.career.bill_period_index)
	GameState.career_abort()


func _check_insurance() -> void:
	_expect("无理赔折扣从 1.0 起", is_equal_approx(InsuranceScript.streak_mult(0), 1.0),
			InsuranceScript.streak_mult(0))
	_expect("连活 30 局折扣封顶",
			is_equal_approx(InsuranceScript.streak_mult(30), InsuranceScript.STREAK_FLOOR),
			InsuranceScript.streak_mult(30))

	var saved_ammo: Dictionary = GameState.ammo_per_slot.duplicate(true)
	GameState.ammo_per_slot = {"primary": {"magazines": 5, "loose": 0}}

	GameState.career.roll_new()
	GameState.career.set_seed(4096)
	GameState.career.slot = 9
	GameState.career.completed = 9
	GameState.profile.level = 5
	GameState.credits = 40000
	GameState.insurance_clear()
	_expect("9 张未解锁", not GameState.insurance_unlocked(), GameState.career.completed)
	_expect("未解锁投不了保", not GameState.insurance_toggle("deposit"), GameState.insurance_ids)

	GameState.career.completed = 10
	_expect("10 张解锁", GameState.insurance_unlocked(), GameState.career.completed)
	GameState.career.slot = 10
	var quote := GameState.insurance_quote()
	_expect("六张保单", (quote.get("items", []) as Array).size() == 6,
			(quote.get("items", []) as Array).size())
	# 第六条是装备返还险：不折现，阵亡延迟 1 局原物送回物资库。
	var has_equipment := false
	for raw_policy in quote.get("items", []):
		if String((raw_policy as Dictionary).get("id", "")) == "equipment":
			has_equipment = true
	_expect("保单含装备返还险", has_equipment, quote.get("items"))
	_expect("装备险每局限 1 张", int(quote.get("equipment_max", 0)) == InsuranceScript.EQUIPMENT_MAX_PER_RUN,
			quote.get("equipment_max"))
	_expect("未选时保费 0", int(quote.get("total", 0)) == 0, quote.get("total"))
	# 保单必须在出击前选好：career_begin() 那一刻把保费与受保估值锁死。
	_expect("押金险可投", GameState.insurance_toggle("deposit"), GameState.insurance_ids)
	_expect("装备险可投", GameState.insurance_toggle("gear"), GameState.insurance_ids)
	_expect("第三张被拒", not GameState.insurance_toggle("liability"), GameState.insurance_ids)
	_expect("选好两张就有报价", GameState.insurance_premium() > 0, GameState.insurance_premium())
	GameState.career_begin(2000)
	# 报价基准（整备费/押金）在出击那一刻才定下来，所以保费以锁定值为准。
	var premium := GameState.insurance_premium()
	_expect("出击锁定保费", int(GameState.career_insurance_premium) == premium,
			GameState.career_insurance_premium)
	_expect("两张保费 > 0", premium > 0, premium)
	_expect("保费算进部署总花费",
			GameState.deploy_total_cost() == GameState.deployment_cost() + premium,
			GameState.deploy_total_cost())

	var cash_before := GameState.credits
	var fail := GameState.career_settle(false)
	_expect("阵亡照收保费", int(fail.get("insurance_paid", 0)) == premium, fail.get("insurance_paid"))
	_expect("阵亡有理赔", int(fail.get("insurance_claim", 0)) > 0, fail.get("insurance_claim"))
	_expect("理赔现金入账", GameState.credits == cash_before + int(fail.get("insurance_claim", 0)),
			"%d vs %d" % [GameState.credits, cash_before])
	_expect("结算后清空保单", GameState.insurance_ids.is_empty(), GameState.insurance_ids)
	_expect("阵亡清空连活折扣", int(GameState.career.insurance_streak) == 0,
			GameState.career.insurance_streak)

	# 押金险只赔实扣过的押金：没扣过不能凭空赔。
	GameState.career.slot = 10
	GameState.career.completed = 10
	GameState.credits = 40000
	GameState.insurance_clear()
	_expect("押金险可投（未实扣用例）", GameState.insurance_toggle("deposit"), GameState.insurance_ids)
	GameState.career_begin(2000)
	var dep0 := int(GameState.career_deposit)
	_expect("押金基准 > 0", dep0 > 0, dep0)
	var unpaid := GameState.career_settle(false)
	var unpaid_deposit := false
	for it in (unpaid.get("insurance", []) as Array):
		if String(it.get("id", "")) == "deposit":
			unpaid_deposit = true
	_expect("未扣押金不赔押金险", not unpaid_deposit, unpaid.get("insurance"))

	# 实扣过才赔：金额等于 InsuranceScript.claim 的口径。
	GameState.career.slot = 10
	GameState.career.completed = 10
	GameState.credits = 40000
	GameState.insurance_clear()
	_expect("押金险可投（实扣用例）", GameState.insurance_toggle("deposit"), GameState.insurance_ids)
	GameState.career_begin(2000)
	var dep1 := int(GameState.career_deposit)
	_expect("押金实扣成功", GameState.career_charge_deposit(), GameState.career_deposit)
	var paid_res := GameState.career_settle(false)
	var paid_deposit := -1
	for it in (paid_res.get("insurance", []) as Array):
		if String(it.get("id", "")) == "deposit":
			paid_deposit = int(it.get("amount", 0))
	_expect("实扣押金按七成赔", paid_deposit == InsuranceScript.claim("deposit", dep1),
			"%d vs %d" % [paid_deposit, InsuranceScript.claim("deposit", dep1)])

	# 责任险：阵亡不记欠款。
	GameState.career.slot = 11
	GameState.career.completed = 10
	GameState.career.bill_owed = 0
	GameState.career_begin(2000)
	_expect("责任险可投", GameState.insurance_toggle("liability"), GameState.insurance_ids)
	var owed_before := int(GameState.career.bill_owed)
	var res := GameState.career_settle(false)
	_expect("责任险免追责", int(res.get("liability", 0)) == 0
			and int(GameState.career.bill_owed) == owed_before,
			"%s / %d" % [res.get("liability"), GameState.career.bill_owed])

	# 合同违约险：失败不计次数、不推账单周期。
	GameState.career.slot = 12
	GameState.career.completed = 10
	GameState.career.failed = 0
	GameState.career.bill_period_index = 0
	GameState.career_begin(2000)
	_expect("违约险可投", GameState.insurance_toggle("contract"), GameState.insurance_ids)
	var res3 := GameState.career_settle(false)
	_expect("违约险失败不计次", int(GameState.career.failed) == 0, GameState.career.failed)
	_expect("违约险不推账单周期", int(GameState.career.bill_period_index) == 0,
			GameState.career.bill_period_index)
	_expect("违约险写进结算", not (res3.get("insurance", []) as Array).is_empty(),
			res3.get("insurance"))

	# 活着回来：无理赔折扣 +1。
	GameState.career.slot = 13
	GameState.career.completed = 10
	GameState.career.bill_owed = 0
	GameState.career_begin(2000)
	GameState.career_settle(true)
	_expect("活下来折扣 +1", int(GameState.career.insurance_streak) == 1,
			GameState.career.insurance_streak)

	GameState.ammo_per_slot = saved_ammo


# ---- 合同 → 场景参数（大厅接单那一刻就要把地图和时段定下来）----

## 基地房间：大厅「生涯」页点进入之后的那间屋子，终端/显示器/机柜都得在。
func _check_base_room() -> void:
	var packed = load("res://scenes/base_room.tscn")
	_expect("基地场景可加载", packed != null, str(packed))
	if packed == null:
		return
	var room: Node = packed.instantiate()
	add_child(room)
	await get_tree().process_frame
	await get_tree().process_frame
	var desktop: Node = room.get_node_or_null("RavenDesktop")
	_expect("基地里有 RAVEN 桌面", desktop != null, str(desktop))
	var monitor: Node = room.get_node_or_null("RavenMonitor")
	_expect("基地里有房间显示器", monitor != null, str(monitor))
	if monitor != null:
		var quad: MeshInstance3D = monitor.get("screen")
		var mesh: QuadMesh = null
		if quad != null:
			mesh = quad.mesh as QuadMesh
		_expect("显示器屏幕够大", mesh != null and mesh.size.x >= 1.9, str(mesh))
	var prop: Node = room.get_node_or_null("RavenTerminal")
	_expect("基地里有终端机柜", prop != null, str(prop))
	var player: Node = room.get_node_or_null("Player")
	_expect("基地里有玩家", player != null, str(player))
	if player != null:
		# 基地不背枪：枪模挂在相机下，站着也会怼在视野正中。
		var wnode := player.get("weapon") as Node3D
		_expect("基地里枪已隐藏", wnode != null and not wnode.visible, str(wnode))
		_expect("基地里开火被锁", bool(player.get("weapons_locked")), player.get("weapons_locked"))
	var armory: Node = room.get_node_or_null("BaseArmory")
	_expect("基地里有军火库", armory != null, str(armory))
	if armory != null:
		var hint: Label3D = room.get("_armory_hint")
		_expect("军火库提示默认隐藏", hint != null and not hint.visible, str(hint))
		armory.call("open")
		_expect("军火库可打开", bool(armory.call("is_open")))
		# 军火库直接复用清剿模式的部署配置台，不再是另一套简化面板。
		var screen: Node = armory.get("_screen")
		_expect("军火库复用配置台", screen != null and bool(screen.get("_armory_mode")), str(screen))
		if screen != null:
			var tabs: Dictionary = screen.get("_tab_buttons")
			var mission_btn: Button = tabs.get("mission")
			_expect("军火库没有任务页", mission_btn != null and not mission_btn.visible)
			var weapons_btn: Button = tabs.get("weapons")
			_expect("军火库保留武器页", weapons_btn != null and weapons_btn.visible)
			# 军火库只负责已拥有装备的配装，购买统一回 RAVEN 终端的军需处。
			var purchase_btn: Button = tabs.get("purchase")
			_expect("军火库隐藏购买页，不提供基地内购买", purchase_btn != null and not purchase_btn.visible)
			var deploy_btn: Button = screen.get("_deploy_button")
			_expect("军火库底部按钮是完成", deploy_btn != null and deploy_btn.text == "完成", str(deploy_btn))
		armory.call("close")
		_expect("军火库可关闭", not bool(armory.call("is_open")))
		# ESC 从「直接退大厅」改成和局内同款暂停菜单；菜单开着时不再二次弹窗。
		var pause: Node = room.get_node_or_null("PauseMenu")
		_expect("基地有暂停菜单", pause != null, str(pause))
		_expect("基地 ESC 默认弹菜单", bool(room.call("_pause_allowed")))
		armory.call("open")
		_expect("军火库开着时 ESC 让给军火库", not bool(room.call("_pause_allowed")))
		armory.call("close")
	# 屋子要亮：环境光的强度直接决定观感，太暗时柜台和墙面全是黑的。
	var we: WorldEnvironment = null
	for child in room.get_children():
		if child is WorldEnvironment:
			we = child
			break
	_expect("基地有世界环境", we != null and we.environment != null, str(we))
	if we != null and we.environment != null:
		_expect("基地环境光足够亮", we.environment.ambient_light_energy >= 0.7,
			we.environment.ambient_light_energy)
	if desktop != null and monitor != null:
		var vp: SubViewport = desktop.get("_viewport")
		var bound: Node = monitor.get("_desktop")
		_expect("基地显示器绑在桌面上", vp != null and bound == desktop, str(bound))
		# 「进不去第一关」的入口就在这颗按钮上：MAIL 里没有可点的接单按钮，玩家就只会站在房间里。
		# 用一局全新的生涯来验，验完把字段还回去，不影响别的用例。
		var saved_career := {
			"completed": int(GameState.career.completed),
			"failed": int(GameState.career.failed),
			"ending": String(GameState.career.ending),
			"slot": int(GameState.career.slot),
			"seed_value": int(GameState.career.seed_value),
		}
		GameState.career.completed = 0
		GameState.career.failed = 0
		GameState.career.ending = ""
		GameState.career.slot = 1
		GameState.career.ensure_seed()
		desktop.call("open_app", "mail")
		var body: Node = desktop.get("_window_body")
		var has_accept := false
		var btn_texts: Array[String] = []
		if body != null:
			for b in body.find_children("*", "Button", true, false):
				btn_texts.append(String(b.get("text")))
				if String(b.get("text")).contains("接下"):
					has_accept = true
		_expect("基地 MAIL 有接单按钮", has_accept, str(btn_texts))
		desktop.call("close_app")
		# 收件箱换个条目不该把左侧列表弹回顶部：造一份长列表来验。
		GameState.career.completed = 30
		GameState.career.failed = 0
		GameState.career.ending = ""
		GameState.career.slot = 31
		desktop.call("open_app", "mail")
		await get_tree().process_frame
		var mail_body: Node = desktop.get("_window_body")
		var mail_app: Node = mail_body.get_child(0) if mail_body != null and mail_body.get_child_count() > 0 else null
		var list_scroll: ScrollContainer = mail_app.get("_list_scroll") if mail_app != null else null
		_expect("MAIL 有左侧滚动条", list_scroll != null, str(mail_app))
		if list_scroll != null:
			var bar := list_scroll.get_v_scroll_bar()
			_expect("MAIL 收件箱列表够长", bar.max_value > list_scroll.size.y + 20.0,
				[bar.max_value, list_scroll.size.y])
			list_scroll.scroll_vertical = 80
			await get_tree().process_frame
			mail_app.call("_show_slot", 1)
			await get_tree().process_frame
			await get_tree().process_frame
			_expect("MAIL 换条目保留滚动", list_scroll.scroll_vertical >= 80, list_scroll.scroll_vertical)
		desktop.call("close_app")
		GameState.career.completed = int(saved_career["completed"])
		GameState.career.failed = int(saved_career["failed"])
		GameState.career.ending = String(saved_career["ending"])
		GameState.career.slot = int(saved_career["slot"])
		GameState.career.seed_value = int(saved_career["seed_value"])
		# 按 F 前如果正低头，坐姿要把俯仰归零，否则屏幕上沿看不到。
		player.set("_pitch", -0.6)
		desktop.call("open")
		_expect("基地桌面可开机", bool(desktop.call("is_open")), "")
		var cam := player.get("camera") as Camera3D
		var head_node: Node3D = player.get("head") as Node3D
		if cam != null:
			# 打开桌面就把玩家摆到椅子上、并把视角收窄成「脸贴屏幕」。
			_expect("用电脑时坐进椅子", abs(player.global_position.z + 0.50) < 0.03,
				str(player.global_position))
			_expect("用电脑时视角收窄", abs(cam.fov - 56.0) < 0.01, cam.fov)
		_expect("用电脑时俯仰归零", absf(float(player.get("_pitch"))) < 0.001, player.get("_pitch"))
		if head_node != null:
			_expect("用电脑时头部不低头", absf(head_node.rotation.x) < 0.001, head_node.rotation.x)
		desktop.call("close")
		if cam != null:
			_expect("离开电脑恢复视角", abs(cam.fov - GameState.fov_setting) < 0.01, cam.fov)
		_expect("离开电脑恢复俯仰", absf(float(player.get("_pitch")) + 0.6) < 0.001, player.get("_pitch"))
	if prop != null and monitor != null and player != null:
		# 机柜自带的假屏幕必须让位，否则真显示器后面还有一块绿屏在发光。
		var own: Node = prop.get("_own_display")
		_expect("机柜假屏幕已让位", own != null and not bool(own.get("visible")), str(own))
		# 屏幕正面（局部 +Z 转到世界）必须朝着玩家，否则看到的是背面镜像。
		var scr: MeshInstance3D = monitor.get("screen")
		_expect("显示器有屏幕面", scr != null, str(scr))
		if scr != null:
			var to_player: Vector3 = (player.global_position + Vector3(0.0, 1.3, 0.0)) - scr.global_position
			_expect("显示器正面朝向玩家", scr.global_transform.basis.z.dot(to_player.normalized()) > 0.7, str(to_player))
			# 屏幕面要落在显示器外壳的前方，不能被外壳挡住。
			var face_z: float = monitor.to_local(scr.global_position).z
			_expect("屏幕面在显示器外壳外侧", face_z < -0.02, str(face_z))
	room.queue_free()
	await get_tree().process_frame


## 瓦片图必须走自己的 build_staged：以前没有这个方法，main 一路走到 LevelBuilder 的
## 都市程序化建图，瓦片布局被整张忽略，play_bounds / player_spawn 停在默认值，
## 玩家一出生就在行动区域外，开局立刻「请返回行动区域」。
func _check_grid_map_staged() -> void:
	var grid := GridMapBuilderScript.new()
	grid.configure(Ind04GenScript.new().build("medium"))
	add_child(grid)
	await grid.build_staged()
	await get_tree().process_frame
	var bounds: Rect2 = grid.get("play_bounds")
	var spawn: Vector3 = grid.get("player_spawn")
	_expect("瓦片图出生点不再是默认值", spawn != Vector3(0.0, 0.1, 137.0), str(spawn))
	_expect("瓦片图出生点在行动区域内", bounds.has_point(Vector2(spawn.x, spawn.z)),
		"%s / %s" % [str(spawn), str(bounds)])
	_expect("瓦片图铺了地面", int(grid.get("ground_cell_count")) > 0,
		grid.get("ground_cell_count"))
	var covers: Array = grid.get("cover_points")
	_expect("瓦片图有掩体", covers.size() > 0, covers.size())
	grid.queue_free()
	await get_tree().process_frame


# ---- 生涯局没钱不能出击（否则任务照开、佣金照发）----
func _check_career_funds_gate() -> void:
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.set_seed(4321)
	GameState.career.slot = 5
	GameState.career.bill_owed = 0
	GameState.profile.level = 5
	var prev_inf := GameState.infinite_funds
	var prev_credits := GameState.credits
	var prev_weapons: Array[String] = GameState.deployed_weapon_ids.duplicate()
	# 配装空着时整备费本来就是 0，资金闸按理不该拦——那样测不到闸。塞一把枪让费用为正。
	GameState.deployed_weapon_ids = ["pistol"] as Array[String]
	GameState.infinite_funds = false
	# 钱先归零再进场景：career_plan 现在会开任务行动，进场景后世界一就绪就自动开任务，
	# 晚一步清钱会让「有钱时已开出去」变成假失败。
	GameState.credits = 0
	var contract: Dictionary = GameState.career.peek_contract()
	_expect("资金闸用合同可接", GameState.career_plan(contract))
	# 不手动 career_begin：headless 下部署台会自动确认，_on_deployed 走 career_pending 分支；
	# 手动先 begin 会把它变成「非 pending」被 abort 掉，测的就不是资金闸了。
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	for i in 40:
		await get_tree().process_frame
	await get_tree().create_timer(0.2).timeout
	GameState.career_deposit = 500
	GameState.career_deposit_paid = false
	GameState.credits = 0
	# 不能手动再叫一次 _request_mission_begin：它只做「世界就绪后开局」，
	# 收费闸在 _on_deployed 里，绕过闸直接叫必然开局，测的就不是闸了。
	var director: Node = main.get("mission_director")
	for i in 8:
		await get_tree().process_frame
	_expect("没钱不开始任务", director == null or not bool(director.call("is_active")),
			"active=%s" % str(director.call("is_active") if director != null else "null"))
	_expect("没钱不扣押金", not GameState.career_deposit_paid)
	_expect("没钱余额不变", GameState.credits == 0, GameState.credits)
	# 部署台的「部署」按钮也要把押金算进可负担判断：否则按钮亮着、点下去才被拒。
	var deploy_screen: Node = main.get_node_or_null("DeployScreen")
	_expect("部署台存在", deploy_screen != null)
	if deploy_screen != null:
		deploy_screen.call("_update_credits")
		var deploy_button: Button = deploy_screen.get("_deploy_button")
		_expect("押金付不起时部署按钮禁用", deploy_button != null and deploy_button.disabled)
		_expect("押金计入部署台合计", GameState.deploy_total_cost() + GameState.career_deposit_due() > GameState.deploy_total_cost())
	main.queue_free()
	await get_tree().process_frame
	GameState.career_abort()
	GameState.infinite_funds = prev_inf
	GameState.credits = prev_credits
	GameState.deployed_weapon_ids = prev_weapons


# ---- 合同 kind → 局内目标：不能再用随机洗牌，否则简报和目标对不上 ----
func _check_career_mission_plan() -> void:
	# 斩首合同强制 Boss 派系；换回普通合同要把开关收干净。
	GameState.career.roll_new()
	GameState.career.set_seed(2026)
	var boss_contract: Dictionary = CareerContractsScript.contract_at(2026, 10)
	_expect("第 10 张是斩首", String(boss_contract.get("kind", "")) == "boss",
		boss_contract.get("kind"))
	_expect("斩首合同可接", GameState.career_plan(boss_contract))
	_expect("斩首合同开任务行动", GameState.mission_op)
	_expect("斩首合同强制 Boss 派系", GameState.faction_id == "boss_squad", GameState.faction_id)
	_expect("斩首合同开 Boss 战", GameState.boss_wars)
	var normal_contract: Dictionary = CareerContractsScript.contract_at(2026, 30)
	_expect("普通合同可接", GameState.career_plan(normal_contract))
	_expect("普通合同收回 Boss 派系", GameState.faction_id != "boss_squad", GameState.faction_id)
	_expect("普通合同关 Boss 战", not GameState.boss_wars)

	# 挑一张破坏合同进 main.tscn：任务目标必须是 sabotage，且带撤离。
	# 优先挑「带情报」的那张，这样顺带验证情报目标会被补进来。
	var slot := 0
	var intel_slot := 0
	for i in range(5, 60):
		var c: Dictionary = CareerContractsScript.contract_at(2026, i)
		if String(c.get("kind", "")) == "sabotage":
			if slot == 0:
				slot = i
			if intel_slot == 0 and bool(c.get("intel", false)):
				intel_slot = i
	if intel_slot > 0:
		slot = intel_slot
	_expect("种子 2026 有破坏合同", slot > 0, slot)
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.set_seed(2026)
	GameState.career.slot = slot
	GameState.profile.level = 10
	var prev_inf := GameState.infinite_funds
	var prev_credits := GameState.credits
	GameState.infinite_funds = true
	GameState.credits = maxi(GameState.credits, 99999)
	# 每种合同 kind 都必须有去处：要么在 CAREER_MISSION_KINDS 里映射成局内目标，
	# 要么明确走「无目标、直奔撤离」（training / extract）。以后加新 kind 忘了接线会在这里红。
	var mapped: Dictionary = (load("res://scripts/main.gd") as Script).CAREER_MISSION_KINDS
	var unmapped: Array = []
	for k in CareerContractsScript.KINDS:
		if k == "training" or k == "extract":
			continue
		if not mapped.has(k):
			unmapped.append(k)
	_expect("每种合同 kind 都有目标接线", unmapped.is_empty(), str(unmapped))
	var plan: Dictionary = GameState.career.peek_contract()
	_expect("破坏合同可接", GameState.career_plan(plan))
	# headless 部署台会自动确认并走 career_begin；手动 begin 会被 _on_deployed 当残留合同清掉。
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	for i in 60:
		await get_tree().process_frame
	await get_tree().create_timer(0.2).timeout
	# 部署确认时已经自己开过一遍；还没开（世界没就绪）再补一次。
	var early: Node = main.get("mission_director")
	if early == null or not bool(early.call("is_active")):
		main.call("_request_mission_begin")
	for i in 30:
		await get_tree().process_frame
	var director: Node = main.get("mission_director")
	var kinds: Array = []
	var intel_optional := false
	if director != null and bool(director.call("is_active")):
		for obj in director.get("objectives"):
			var ok_kind := String((obj as Dictionary).get("kind", ""))
			kinds.append(ok_kind)
			if ok_kind == "intel":
				intel_optional = not bool((obj as Dictionary).get("required", true))
	var expected_kinds: Array = ["sabotage"]
	if bool(plan.get("intel", false)):
		expected_kinds.append("intel")
	_expect("破坏合同目标钉死", kinds == expected_kinds, str(kinds))
	# 补进来的情报目标必须是可选的：清场顺路不能白送，结局 C 要自己绕过去拿。
	if bool(plan.get("intel", false)):
		_expect("破坏合同的情报目标是可选", intel_optional, intel_optional)
	_expect("第 48 张带情报", bool(CareerContractsScript.contract_at(2026, 48).get("intel", false)))
	main.queue_free()
	await get_tree().process_frame

	# 纯撤离合同（kind=extract，没有对应目标类型）如果被标了情报，也必须补情报目标，
	# 否则它走「无目标直奔撤离」的分支，标记永远拿不到。
	var ex_seed := 0
	var ex_slot := 0
	for seed_i in range(1, 80):
		for i in range(5, 60):
			var ec: Dictionary = CareerContractsScript.contract_at(seed_i, i)
			if String(ec.get("kind", "")) == "extract" and bool(ec.get("intel", false)):
				ex_seed = seed_i
				ex_slot = i
				break
		if ex_slot > 0:
			break
	_expect("能抽到带情报的撤离合同", ex_slot > 0, "%d/%d" % [ex_seed, ex_slot])
	if ex_slot > 0:
		GameState.career_abort()
		GameState.career.roll_new()
		GameState.career.set_seed(ex_seed)
		GameState.career.slot = ex_slot
		GameState.profile.level = 10
		var ex_plan: Dictionary = CareerContractsScript.contract_at(ex_seed, ex_slot)
		_expect("撤离合同可接", GameState.career_plan(ex_plan))
		var main2: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
		add_child(main2)
		for i in 60:
			await get_tree().process_frame
		await get_tree().create_timer(0.2).timeout
		var early2: Node = main2.get("mission_director")
		if early2 == null or not bool(early2.call("is_active")):
			main2.call("_request_mission_begin")
		for i in 30:
			await get_tree().process_frame
		# 任务目标由 MissionDirector 异步开局生成，按墙钟等它真的出目标再断言。
		var dir2: Node = null
		var kinds2: Array = []
		for _wait in 150:
			dir2 = main2.get("mission_director")
			kinds2.clear()
			if dir2 != null and bool(dir2.call("is_active")):
				for obj in dir2.get("objectives"):
					kinds2.append(String((obj as Dictionary).get("kind", "")))
			if not kinds2.is_empty():
				break
			await get_tree().create_timer(0.1).timeout
		_expect("带情报的撤离合同有情报目标", kinds2 == ["intel"], str(kinds2))
		var ex_required := true
		if dir2 != null:
			for obj in dir2.get("objectives"):
				if String((obj as Dictionary).get("kind", "")) == "intel":
					ex_required = bool((obj as Dictionary).get("required", true))
		_expect("撤离合同的情报目标可选，不做也能走", not ex_required, ex_required)
		main2.queue_free()
		await get_tree().process_frame
	GameState.career_abort()
	GameState.infinite_funds = prev_inf
	GameState.credits = prev_credits


func _check_career_scene() -> void:
	# ---- 实机接线：训练合同进 main.tscn，应零敌人、有训练靶、直进撤离 ----
	var range_row := CareerContractsScript.fixed_def(1)
	var scene := CareerContractsScript.scene_of(range_row)
	_expect("训练合同→靶场", String(scene.get("map_id", "")) == "range", scene.get("map_id"))
	_expect("训练合同白天", not bool(scene.get("night", true)))
	# 四张训练单共用一块靶场，靠合同号换靶位：靶数必须跟着表走。
	var want_targets := {1: 5, 2: 2, 3: 4, 4: 8}
	for slot in [1, 2, 3, 4]:
		var row := CareerContractsScript.fixed_def(slot)
		_expect("训练 #%d 转靶场" % slot, String(row.get("map", "")) == "range", row.get("map"))
		var total := 0
		for line in TrainingRangeScript.CAREER_TARGETS.get(slot, []):
			total += (line["xs"] as Array).size()
		if slot == 4:
			total += TrainingRangeScript.CAREER_POPUPS
		_expect("训练 #%d 靶数" % slot, total == int(want_targets[slot]), "%d vs %d" % [total, want_targets[slot]])
		_expect("训练 #%d 目标文案" % slot, not (row.get("objectives", []) as Array).is_empty(), "empty")
	var night_row := {"map": "night_street", "time": "night"}
	var nscene := CareerContractsScript.scene_of(night_row)
	_expect("长街→longstreet", String(nscene.get("map_id", "")) == "longstreet", nscene.get("map_id"))
	_expect("长街必是夜战", bool(nscene.get("night", false)))
	_expect("未知地图回落废墟", String(CareerContractsScript.scene_of({"map": "??"}).get("map_id", "")) == "ruined")

	# 接单只登记计划，不动钱；地图/时段这时就写进本局设置。
	GameState.training_range = false
	GameState.map_id = "ruined"
	GameState.map_size = "medium"
	GameState.map_id = "ruined"
	GameState.career.roll_new()
	GameState.career.set_seed(77)
	GameState.career.slot = 20
	var planned := GameState.career.peek_contract()
	var ok := GameState.career_plan(planned)
	_expect("接单成功", ok)
	_expect("接单后待进场", GameState.career_pending)
	_expect("地图已切到合同指定", GameState.map_id == String(CareerContractsScript.scene_of(planned).get("map_id", "")))
	# career_begin 必须沿用大厅那一张，不能偷偷换成下一张。
	var begun := GameState.career_begin(1200)
	_expect("进场沿用大厅那张", int(begun.get("slot", 0)) == 20, begun.get("slot"))
	_expect("进场清掉待进场标记", not GameState.career_pending)

	# 预告与真正结算同口径：同样的整备费必须算出同样的佣金。
	GameState.career.roll_new()
	GameState.career.set_seed(88)
	GameState.career.slot = 30
	GameState.profile.level = 10
	var c: Dictionary = GameState.career.peek_contract()
	var preview := GameState.career_preview(c)
	var expect_pay: int = CareerContractsScript.settle_pay(int(preview.get("setup_fee", 0)), String(c.get("rating", "D")))
	if bool(c.get("random", false)):
		_expect("预告佣金与结算一致", int(preview.get("pay", 0)) == expect_pay,
			"%d vs %d" % [int(preview.get("pay", 0)), expect_pay])
	GameState.career_abort()
	_expect("中止清空合同", not GameState.career_active())

	GameState.career.roll_new()
	GameState.career.set_seed(99)
	GameState.career.slot = 1
	_expect("训练合同可接", GameState.career_plan(CareerContractsScript.fixed_def(1)))
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	var ready_train := await _await_world_ready(main)
	_expect("训练合同局世界已建好", ready_train, ready_train)
	await get_tree().create_timer(0.2).timeout
	var squad: Node = main.get("squad")
	var enemies: int = -1 if squad == null else int(squad.enemies.size())
	_expect("训练合同零敌人", enemies == 0, enemies)
	var targets := 0
	var level: Node = main.get("level")
	_expect("训练单建的是靶场", level != null and level.has_method("career_target_count"),
		"level=%s" % str(level))
	# 靶节点全叫 Target，Godot 会自动改名加序号，只能按分组数。
	if level != null:
		for child in level.get_children():
			if child.is_in_group("training_targets"):
				targets += 1
	_expect("训练合同摆出训练靶", targets >= 5, targets)
	if level != null and level.has_method("career_target_count"):
		_expect("训练 #1 靶数与表一致", int(level.call("career_target_count")) == targets, targets)
	var director: Node = main.get("mission_director")
	_expect("打靶前任务未开始", director != null and not bool(director.call("is_active")), "state=%s" % str(director.get("state")))
	# 依次打掉全部靶：最后一下命中后应立刻切成撤离任务。
	if level != null:
		for child in level.get_children():
			if child.is_in_group("training_targets") and child.has_method("take_damage_at"):
				child.call("take_damage_at", 1.0, (child as Node3D).global_position + Vector3(0.0, 1.0, 0.0))
	for i in 10:
		await get_tree().process_frame
	_expect("打完靶任务开始", director != null and bool(director.call("is_active")))
	# 撤离点钉在靶场按合同号给的位置，不再按目标距离挑点。
	if director != null and level != null:
		var ext: Vector3 = director.get("_extraction_pos")
		var want: Vector3 = level.call("career_extraction_point")
		_expect("训练撤离点在靶场尽头", ext.distance_to(want) < 0.6, "%s vs %s" % [ext, want])
	var objs: Array = director.get("objectives") if director != null else []
	_expect("打完靶走空目标撤离", director != null and bool(director.get("_forced_empty")) and objs.is_empty())
	main.queue_free()
	await get_tree().process_frame
	# ---- slot 2：先拾取一件物资，才开放撤离 ----
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.set_seed(99)
	GameState.career.slot = 2
	_expect("训练合同 2 可接", GameState.career_plan(CareerContractsScript.fixed_def(2)))
	var main2: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main2)
	var ready_pick := await _await_world_ready(main2)
	_expect("拾取合同局世界已建好", ready_pick, ready_pick)
	await get_tree().create_timer(0.2).timeout
	var dir2: Node = main2.get("mission_director")
	_expect("拾取前任务未开始", dir2 != null and not bool(dir2.call("is_active")),
		"state=%s" % str(dir2.get("state") if dir2 != null else "null"))
	# 场上必须真的有东西可捡：零敌人关不刷掉落，没有这个点这张合同就打不完。
	var loot: Node = null
	var loot_count := 0
	var lv2: Node = main2.get("level")
	if lv2 != null:
		for child in lv2.get_children():
			if String(child.name).begins_with("CareerTrainingLoot"):
				loot_count += 1
				if loot == null:
					loot = child
	_expect("训练关摆出可拾取物资", loot != null, "missing")
	_expect("训练关两处物资", loot_count == 2, loot_count)
	if loot != null:
		_expect("物资可拾取", bool(loot.call("pick_up")))
	for i in 10:
		await get_tree().process_frame
	_expect("拾取后开放撤离", dir2 != null and bool(dir2.call("is_active")))
	# 走到撤离点站满读条：这是整条生涯链路（结算 → 佣金/经验/存档字段）唯一一次端到端跑通。
	if dir2 != null:
		var ext2: Vector3 = dir2.get("_extraction_pos")
		var p2: Node3D = main2.get("player")
		_expect("撤离测试拿到玩家", p2 != null, "player=null")
		if p2 != null:
			p2.global_position = ext2 + Vector3(0.0, 0.1, 0.0)
			_expect("玩家已进撤离圈",
				p2.global_position.distance_to(ext2) <= MissionDefsScript.EXTRACTION_RADIUS,
				"%s vs %s" % [p2.global_position, ext2])
		# 读条取 min/max 中值（10–15 秒 → 12.5 秒），留余量等完成信号。
		await get_tree().create_timer(15.0).timeout
		for i in 20:
			await get_tree().process_frame
		var csum2: Dictionary = GameState.career.last_summary
		_expect("撤离读条完成会结算", not csum2.is_empty(),
			"state=%s elapsed=%s" % [str(dir2.get("state")), str(dir2.get("_extraction_elapsed"))])
		_expect("生涯结算标记成功", bool(csum2.get("cleared", false)), str(csum2.get("cleared")))
		_expect("结算后合同清空", not GameState.career_active())
	main2.queue_free()
	await get_tree().process_frame

	# ---- 剧情物品：真建一张城区图，手提箱必须落在住宅 / 商铺室内 ----
	GameState.career.roll_new()
	GameState.career.set_seed(99)
	var story_slot := 0
	for s in range(5, 61):
		if not StoryItemsScript.items_for_slot(99, s).is_empty():
			story_slot = s
			break
	_expect("有合同挂剧情物品", story_slot > 0, story_slot)
	if story_slot > 0:
		GameState.career.slot = story_slot
		_expect("剧情合同可接", GameState.career_plan(GameState.career.peek_contract()))
		GameState.map_id = "district"
		GameState.map_size = "small"
		var main3: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
		add_child(main3)
		# 建图、烘焙导航、激活小队都是异步的：等 _world_ready，不数固定帧数。
		# 数帧会在机器忙的时候提前断言，出来的全是「玩家没动 / 没有敌人」的假失败。
		var ready3 := await _await_world_ready(main3)
		_expect("剧情物品局世界已建好", ready3, ready3)
		var lv3: Node = main3.get("level")
		# ---- 随机出生点：与固定出生点连通，且离所有敌人出生点足够远 ----
		var pl3: Node3D = main3.get("player") as Node3D
		# 出生点要等导航面同步后才定：按墙钟最多等 30 秒，别拿固定帧数赌建图速度。
		# 机器忙（比如刚跑完 lint 又起一个进程）时 15 秒会不够，出生点还停在原点。
		for _wait in 300:
			if pl3 == null or lv3 == null:
				break
			var anchor_now: Vector3 = lv3.get("player_spawn")
			var nav_now: RID = (main3 as Node3D).get_world_3d().navigation_map
			var snap_now := NavigationServer3D.map_get_closest_point(nav_now, anchor_now)
			var far_now := Vector2(pl3.global_position.x - anchor_now.x,
				pl3.global_position.z - anchor_now.z).length() >= 8.0
			if far_now and snap_now.distance_to(anchor_now) < 2.5:
				break
			await get_tree().create_timer(0.1).timeout
		_expect("生涯 有玩家实例", pl3 != null, "missing")
		if pl3 != null and lv3 != null:
			var anchor: Vector3 = lv3.get("player_spawn")
			var moved := Vector2(pl3.global_position.x - anchor.x, pl3.global_position.z - anchor.z).length()
			_expect("生涯 出生点随机（离开固定点 ≥ 8 m）", moved >= 8.0, "moved=%.2f" % moved)
			var nav_map: RID = (main3 as Node3D).get_world_3d().navigation_map
			var start_snap := NavigationServer3D.map_get_closest_point(nav_map, anchor)
			var end_snap := NavigationServer3D.map_get_closest_point(nav_map, pl3.global_position)
			var route := NavigationServer3D.map_get_path(nav_map, start_snap, end_snap, true)
			_expect("生涯 出生点与固定点连通", not route.is_empty()
					and route[route.size() - 1].distance_to(end_snap) < 3.0,
					"path=%d start=%s end=%s" % [route.size(), str(start_snap), str(end_snap)])
			var nearest_enemy := 9999.0
			for raw_e in (lv3.get("enemy_spawns") as Array):
				nearest_enemy = minf(nearest_enemy, Vector2(pl3.global_position.x - (raw_e as Vector3).x,
						pl3.global_position.z - (raw_e as Vector3).z).length())
			_expect("生涯 出生点不在敌人出生点旁边", nearest_enemy >= 25.0,
					"nearest=%.1f" % nearest_enemy)
		var spawned: Array = []
		if lv3 != null:
			for child in lv3.get_children():
				if String(child.name).begins_with("StoryCase_"):
					spawned.append(child)
		var want: int = StoryItemsScript.items_for_slot(99, story_slot).size()
		_expect("剧情物品数量与表一致", spawned.size() == want,
			"%d vs %d" % [spawned.size(), want])
		var inside := 0
		var blds: Array = lv3.get("buildings") if lv3 != null else []
		for raw_case in spawned:
			if not (raw_case is Node3D):
				continue
			var p3: Vector3 = (raw_case as Node3D).global_position
			for raw_b in blds:
				var b: Dictionary = raw_b
				var kind := String(b.get("kind", ""))
				if not (kind.begins_with("house") or kind.begins_with("shop")
						or kind.begins_with("apartment")):
					continue
				var center: Vector3 = b.get("center", Vector3.ZERO)
				var size: Vector2 = b.get("size", Vector2.ZERO)
				var rot := float(b.get("rot", 0.0))
				var dx := p3.x - center.x
				var dz := p3.z - center.z
				var lx := dx * cos(rot) - dz * sin(rot)
				var lz := dx * sin(rot) + dz * cos(rot)
				if absf(lx) <= size.x * 0.5 and absf(lz) <= size.y * 0.5:
					inside += 1
					break
		_expect("剧情物品都在室内", inside == spawned.size(),
			"%d/%d" % [inside, spawned.size()])
		if not spawned.is_empty():
			_expect("剧情物品可拾取", bool(spawned[0].call("pick_up")))
			_expect("拾取写进生涯进度", GameState.career.story_found.size() >= 1,
				GameState.career.story_found.size())
		main3.queue_free()
		await get_tree().process_frame
	GameState.career_abort()

	# ---- 敌人构成：合同写「杂兵 / 精锐 / 混合」，小队生成时得真的按这个洗 ----
	GameState.career.roll_new()
	GameState.career.set_seed(99)
	var mix_contract: Dictionary = {}
	for s in range(5, 16):
		GameState.career.slot = s
		var cc: Dictionary = GameState.career.peek_contract()
		var mm := String(cc.get("enemy_mix", "mixed"))
		if mm == "grunts" or mm == "elite":
			mix_contract = cc
			break
	_expect("找到杂兵/精锐合同", not mix_contract.is_empty())
	if not mix_contract.is_empty():
		var prev_inf2 := GameState.infinite_funds
		GameState.infinite_funds = true
		_expect("构成用例可接单", GameState.career_plan(mix_contract))
		var main6: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
		add_child(main6)
		var ready_mix := await _await_world_ready(main6)
		_expect("混编合同局世界已建好", ready_mix, ready_mix)
		var sq6: Node = main6.get("squad")
		var kinds := {}
		if sq6 != null:
			for e in sq6.enemies:
				var kk := String(e.kind)
				kinds[kk] = int(kinds.get(kk, 0)) + 1
		_expect("构成用例有敌人", kinds.size() > 0, str(kinds))
		var mix6 := String(mix_contract.get("enemy_mix", "mixed"))
		if mix6 == "grunts":
			_expect("杂兵不带狙击/重装/指挥",
				not (kinds.has("sniper") or kinds.has("heavy") or kinds.has("commander") or kinds.has("boss")),
				str(kinds))
		elif mix6 == "elite":
			_expect("精锐不带冲锋兵", not kinds.has("rusher"), str(kinds))
		main6.queue_free()
		await get_tree().process_frame
		GameState.career_abort()
		GameState.infinite_funds = prev_inf2


# ---- 损坏词条（三档倍率 / 抽取概率 / 优先消耗最破的）----

func _check_gear_damage() -> void:
	_expect("完好倍率 1.0", is_equal_approx(GearDamageScript.effect_mult("intact"), 1.0))
	_expect("磕碰倍率 0.55", is_equal_approx(GearDamageScript.effect_mult("worn"), 0.55))
	_expect("残破倍率 0.2", is_equal_approx(GearDamageScript.effect_mult("broken"), 0.2))

	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var tally := {"intact": 0, "worn": 0, "broken": 0}
	for i in 4000:
		tally[GearDamageScript.roll(rng)] += 1
	_expect("抽取概率偏完好", tally["intact"] > tally["broken"],
			"%d vs %d" % [tally["intact"], tally["broken"]])
	_expect("三档都抽得到", tally["worn"] > 0 and tally["broken"] > 0, str(tally))

	GameState.inventory.clear()
	GameState._damaged_counts.clear()
	GameState.add_item("bandage", 1)
	GameState.add_loot_item("bandage", 1, rng)
	var worn_total := 0
	for tier in GameState._damaged_counts.keys():
		worn_total += int((GameState._damaged_counts[tier] as Dictionary).get("bandage", 0))
	_expect("战利品记账", GameState.item_count("bandage") == 1 + 1, GameState.item_count("bandage"))
	if worn_total > 0:
		_expect("先消耗坏的那件", GameState.take_item_for_use("bandage") != "",
				str(GameState._damaged_counts))


# ---- 带伤回基地（二期）：撤离记伤 / 开局带伤 / 医疗室治疗 / 医疗险 ----

func _check_injuries() -> void:
	var prev_injuries: Array = GameState.career.injuries.duplicate(true)
	var prev_cover := int(GameState.career.medical_cover)
	var prev_credits := int(GameState.credits)
	var prev_period := int(GameState.career.bill_period_index)
	GameState.career.injuries.clear()
	GameState.career.medical_cover = 0

	var hurt: Player = Player.new()
	hurt.call("_reset_parts")
	hurt.blood = hurt.MAX_BLOOD
	hurt.part_hp["leg_l"] = 0.0
	hurt.fracture = true

	GameState.career_contract = {"slot": 12, "title": "带伤测试"}
	var added: Array = GameState.career_capture_injuries(hurt)
	_expect("撤离记下黑肢", added.size() >= 1 and GameState.career.injuries.size() == added.size(),
		str(GameState.career.injuries))
	_expect("黑肢种类正确", String((GameState.career.injuries[0] as Dictionary).get("kind", "")) == "black",
		str(GameState.career.injuries))
	_expect("骨折也记一条", GameState.career.injuries.size() >= 2, str(GameState.career.injuries))
	_expect("重复登记去重", GameState.career_capture_injuries(hurt).is_empty(),
		str(GameState.career_capture_injuries(hurt)))

	var fresh: Player = Player.new()
	fresh.call("_reset_parts")
	fresh.blood = fresh.MAX_BLOOD
	GameState.career_apply_injuries(fresh)
	_expect("开局带着黑肢", float(fresh.part_hp.get("leg_l", 100.0)) <= 0.0, fresh.part_hp.get("leg_l"))
	_expect("开局带着骨折", bool(fresh.get("fracture")), fresh.get("fracture"))

	var quote := 0
	for inj in GameState.career.injuries:
		quote += MedicalCareScript.price_of(inj)
	_expect("治疗价为正", quote > 0, quote)
	_expect("医疗险按六成赔", InsuranceScript.claim("medical", 1000) == 600,
		InsuranceScript.claim("medical", 1000))
	_expect("医疗险单局上限 600", InsuranceScript.claim("medical", 5000) == 600,
		InsuranceScript.claim("medical", 5000))

	GameState.credits = 20000
	var price0 := MedicalCareScript.price_of(GameState.career.injuries[0])
	var paid: Dictionary = GameState.career_treat_injury(0, false)
	_expect("花钱治疗成功", bool(paid.get("ok", false)) and int(paid.get("paid", 0)) == price0,
		str(paid))
	_expect("治疗扣现金", int(GameState.credits) == 20000 - price0, GameState.credits)
	_expect("治疗移除伤情", GameState.career.injuries.size() == added.size() - 1,
		"%d vs added %d %s" % [GameState.career.injuries.size(), added.size(), str(added)])

	GameState.credits = 10
	var poor: Dictionary = GameState.career_treat_injury(0, false)
	_expect("钱不够治不了", not bool(poor.get("ok", false)), str(poor))
	_expect("治不起还留着伤", GameState.career.injuries.size() == added.size() - 1,
		"%d vs added %d" % [GameState.career.injuries.size(), added.size()])

	var free_result: Dictionary = GameState.career_treat_injury(0, true)
	_expect("免费治疗成功", bool(free_result.get("ok", false)), str(free_result))
	_expect("免费治疗占一个周期",
		int(GameState.career.bill_period_index) == prev_period + 1,
		GameState.career.bill_period_index)

	hurt.free()
	fresh.free()
	GameState.career.injuries = prev_injuries
	GameState.career.medical_cover = prev_cover
	GameState.career.bill_period_index = prev_period
	GameState.credits = prev_credits
	GameState.career_contract = {}


## 带伤撤离的理赔链路：capture → settle 里走医疗险 → 结算摘要列伤。
func _check_injury_settle() -> void:
	var prev_completed := int(GameState.career.completed)
	var prev_slot := int(GameState.career.slot)
	var prev_credits := int(GameState.credits)
	var prev_cover := int(GameState.career.medical_cover)
	var prev_injuries: Array = GameState.career.injuries.duplicate(true)
	GameState.career.completed = 10
	GameState.career.slot = 11
	GameState.career.injuries.clear()
	GameState.career.medical_cover = 0
	GameState.credits = 40000
	GameState.insurance_clear()
	GameState.career_contract = {"slot": 11, "title": "医疗险测试", "kind": "clear"}
	_expect("医疗险可投", GameState.insurance_toggle("medical"), GameState.insurance_ids)
	GameState.career_begin(2000)

	var hurt: Player = Player.new()
	hurt.call("_reset_parts")
	hurt.blood = hurt.MAX_BLOOD
	hurt.part_hp["leg_l"] = 0.0
	GameState.career_capture_injuries(hurt)
	var expected_claim := InsuranceScript.claim("medical", MedicalCareScript.quote(GameState.career.injuries))
	var res: Dictionary = GameState.career_settle(true)
	var got_claim := -1
	for it in (res.get("insurance", []) as Array):
		if String(it.get("id", "")) == "medical":
			got_claim = int(it.get("amount", 0))
	_expect("撤离带伤走医疗险理赔", got_claim == expected_claim and got_claim > 0,
		"%d vs %d" % [got_claim, expected_claim])
	_expect("理赔进医疗险额度", int(res.get("medical_cover", 0)) == got_claim,
		res.get("medical_cover"))
	var listed: Array = res.get("injuries", [])
	_expect("结算摘要列出战伤", not listed.is_empty(), str(listed))

	hurt.free()
	GameState.career.completed = prev_completed
	GameState.career.slot = prev_slot
	GameState.career.injuries = prev_injuries
	GameState.career.medical_cover = prev_cover
	GameState.credits = prev_credits
	GameState.career_contract = {}


# ---- 受伤系统（七部位 / 三档出血 / 血压 / 医疗菜单）----

func _check_wounds() -> void:
	var p: Player = Player.new()
	p.call("_reset_parts")
	p.blood = p.MAX_BLOOD
	_expect("玩家不再有 HP 属性", p.get("health") == null, p.get("health"))
	_expect("七部位耐久初值满",
		p.part_hp.size() == 7 and int(p.part_hp.get("thorax", 0)) == 100, p.part_hp)
	_expect("满血血压≈122/78",
		absf(p.systolic_bp() - 122.0) < 6.0 and absf(p.diastolic_bp() - 78.0) < 6.0,
		p.blood_pressure_text())
	p.blood = p.MAX_BLOOD * 0.4
	_expect("失血后血压下降", p.systolic_bp() < 100.0, p.blood_pressure_text())
	p.blood = p.MAX_BLOOD
	p.downed_disabled = true
	_expect("头部倍率 2.2", is_equal_approx(float(p.PART_DAMAGE_MULT["head"]), 2.2))
	_expect("腿倍率 0.75", is_equal_approx(float(p.PART_DAMAGE_MULT["leg_l"]), 0.75))
	var head_before := float(p.part_hp["head"])
	p.take_damage(10.0, true, "head")
	_expect("头部按 2.2 倍扣耐久",
		is_equal_approx(float(p.part_hp["head"]), head_before - 22.0), p.part_hp["head"])
	var arm_before := float(p.part_hp["arm_l"])
	p.take_damage(10.0, true, "arm_l")
	_expect("手臂按 0.7 倍扣耐久",
		is_equal_approx(float(p.part_hp["arm_l"]), arm_before - 7.0), p.part_hp["arm_l"])

	var black: Player = Player.new()
	black.call("_reset_parts")
	black.blood = black.MAX_BLOOD
	black.downed_disabled = true
	var speed_before: float = black.limb_speed_mult()
	black.part_hp["leg_l"] = 1.0
	black.take_damage(10.0, true, "leg_l")
	_expect("腿耐久打空变黑肢",
		black.is_black_limb("leg") and float(black.part_hp["leg_l"]) <= 0.0, black.part_hp["leg_l"])
	_expect("黑肢不直接致死", black.is_alive(), black.blood)
	_expect("黑肢掉移速", black.limb_speed_mult() < speed_before,
		"%f vs %f" % [black.limb_speed_mult(), speed_before])

	var dead: Player = Player.new()
	dead.call("_reset_parts")
	dead.blood = dead.MAX_BLOOD
	dead.part_hp["thorax"] = 1.0
	dead.take_damage(10.0, true, "thorax")
	_expect("胸耐久打空直接死", not dead.is_alive() and dead.blood <= 0.0, dead.blood)

	var bleed: Player = Player.new()
	bleed.call("_reset_parts")
	bleed.blood = bleed.MAX_BLOOD
	bleed.downed_disabled = true
	bleed.call("_start_bleeding", 10.0, "arm_l")
	_expect("轻出血 14/s",
		bleed.bleed_tier == 1 and is_equal_approx(bleed.bleed_rate_of_tier(), 14.0),
		[bleed.bleed_tier, bleed.bleed_rate_of_tier()])
	bleed.call("_start_bleeding", 45.0, "thorax")
	_expect("重出血升档 38/s",
		bleed.bleed_tier == 2 and is_equal_approx(bleed.bleed_rate_of_tier(), 38.0),
		[bleed.bleed_tier, bleed.bleed_rate_of_tier()])
	bleed.part_hp["abdomen"] = 1.0
	bleed.call("_damage_part", "abdomen", 10.0)
	_expect("腹部打空算动脉出血 95/s",
		bleed.bleed_tier == 3 and is_equal_approx(bleed.bleed_rate_of_tier(), 95.0),
		[bleed.bleed_tier, bleed.bleed_rate_of_tier()])

	_expect("绷带只压轻出血", int(ItemsScript.consumable("bandage").get("stop_tier", 0)) == 1)
	_expect("止血粉压重出血", int(ItemsScript.consumable("hemostatic").get("stop_tier", 0)) == 2)
	_expect("止血带压动脉出血", int(ItemsScript.consumable("tourniquet").get("stop_tier", 0)) == 3)
	_expect("急救包全能止", int(ItemsScript.consumable("medkit").get("stop_tier", 0)) == 3)

	var menu: Node = get_tree().root.get_node_or_null("MedicalMenu")
	_expect("医疗菜单改成列表",
		menu != null and menu.get("_list") is VBoxContainer and menu.get("_wheel") == null,
		menu.get("_wheel"))
	for node in [p, black, dead, bleed]:
		(node as Player).free()


## 医疗品副作用全部走数据：每个能吃的药都要有 side_text（可为空串），
## 便携监护仪只进采购清单，不能混进 MEDICAL_IDS 被当成药吃。
func _check_medical_side_effects() -> void:
	for raw_id: String in GameState.MEDICAL_IDS:
		var item: Dictionary = ItemsScript.consumable(raw_id)
		_expect("医疗条目 %s 存在" % raw_id, not item.is_empty(), raw_id)
		_expect("医疗条目 %s 有 side_text" % raw_id,
			item.has("side_text") and typeof(item.get("side_text")) == TYPE_STRING,
			item.get("side_text"))
	var monitor: Dictionary = ItemsScript.item("vital_monitor")
	_expect("便携监护仪存在", not monitor.is_empty(), monitor)
	_expect("便携监护仪不是药", not monitor.has("heal") and not monitor.has("blood")
		and not monitor.has("stop_bleed") and not monitor.has("adrenaline"), monitor)
	_expect("便携监护仪价格 900", int(monitor.get("price", 0)) == 900, monitor.get("price"))
	_expect("便携监护仪不占医疗品清单", not "vital_monitor" in GameState.MEDICAL_IDS,
		GameState.MEDICAL_IDS)
	_expect("便携监护仪在采购清单里", "vital_monitor" in GameState.MEDICAL_SHOP_IDS,
		GameState.MEDICAL_SHOP_IDS)
	var before: int = GameState.item_count("vital_monitor")
	var credits_before: int = GameState.credits
	GameState.credits = maxi(GameState.credits, 5000)
	var bought: bool = GameState.buy_item("vital_monitor")
	_expect("便携监护仪能买到", bought and GameState.item_count("vital_monitor") == before + 1,
		[bought, GameState.item_count("vital_monitor")])
	GameState.set_item_count("vital_monitor", before)
	GameState.credits = credits_before


func _check_special_attachments() -> void:
	_expect("hk416x 枪口固定", GameState.get_attachment("hk416x", "muzzle") == "muzzle_supp_heavy",
			GameState.get_attachment("hk416x", "muzzle"))
	_expect("hk416x 不能改配件", not GameState.equip_attachment("hk416x", "muzzle", "suppressor"), "")
	_expect("普通枪可改配件", Items.attachment_allowed("suppressor", "ar15", "muzzle"), "")

const CareerResultScript := preload("res://scripts/ui/career_result.gd")


## 结算面板：给一份完整摘要，面板要把内容建出来不报错。
## 十五件剧情物品：只钉真实合同、同一档不重复、拾取写进度且不进背包。
func _check_story_items() -> void:
	var seen := {}
	var total := 0
	for slot in range(5, 61):
		for entry in StoryItemsScript.items_for_slot(4242, slot):
			var item_id := String(entry.get("id", ""))
			_expect("剧情物品 id 非空", item_id != "", item_id)
			_expect("剧情物品不重复", not seen.has(item_id), item_id)
			_expect("剧情物品有名字", String(entry.get("name", "")) != "", item_id)
			seen[item_id] = true
			total += 1
	_expect("十五件剧情物品全部钉进合同", total == StoryItemsScript.TOTAL, total)
	_expect("训练合同不刷剧情物品",
		StoryItemsScript.items_for_slot(4242, 1).is_empty()
		and StoryItemsScript.items_for_slot(4242, 4).is_empty(), null)
	var moved := false
	for slot in range(5, 61):
		if StoryItemsScript.items_for_slot(777, slot) != StoryItemsScript.items_for_slot(4242, slot):
			moved = true
			break
	_expect("换种子重排剧情物品", moved, null)
	_expect("未知剧情物品不认", StoryItemsScript.by_id("story_nope").is_empty(), null)

	# 世界观重写后的结构：5 件随身物件 + 10 件能读全文的档案，每件都要有描述。
	var readable := 0
	var objects := 0
	for entry in StoryItemsScript.ITEMS:
		var entry_id := String(entry.get("id", ""))
		_expect("剧情档案有描述", String(entry.get("desc", "")) != "", entry_id)
		_expect("剧情档案有类型", String(entry.get("kind", "")) != "", entry_id)
		var body := String(entry.get("body", ""))
		if body == "":
			objects += 1
		else:
			readable += 1
			_expect("可读档案正文够长", body.length() >= 40, "%s=%d" % [entry_id, body.length()])
			_expect("可读档案能读全文", StoryItemsScript.is_readable(entry_id), entry_id)
	_expect("剧情档案可阅读件数", readable == StoryItemsScript.READABLE_TOTAL, readable)
	_expect("剧情档案物件件数",
		objects == StoryItemsScript.TOTAL - StoryItemsScript.READABLE_TOTAL, objects)
	_expect("物件不算可阅读", not StoryItemsScript.is_readable("story_lighter"), null)
	_expect("世界观公司名非空", String(StoryItemsScript.COMPANY_NAME) != ""
		and String(StoryItemsScript.BOSS_SQUAD) != "", StoryItemsScript.COMPANY_NAME)

	GameState.career.story_found.clear()
	var case_node: Node = StoryCaseScript.new()
	add_child(case_node)
	case_node.call("setup", "story_usb_log", "加密 U 盘", 1)
	_expect("手提箱进入拾取组", case_node.is_in_group("dropped_item"), null)
	var labels := case_node.find_children("*", "Label3D", true, false)
	_expect("手提箱顶着拾取提示", labels.size() > 0
		and String((labels[0] as Label3D).text).contains("拾取"), labels.size())
	case_node.call("pick_up")
	_expect("拾取写进生涯进度",
		GameState.career.story_found.has("story_usb_log"), GameState.career.story_found)
	_expect("同一件不会重复计数", not GameState.career_collect_story("story_usb_log"), null)
	_expect("未知 id 不进进度", not GameState.career_collect_story("story_nope"), null)
	GameState.career.story_found.clear()


func _check_career_result_panel() -> void:
	var panel := CareerResultScript.new()
	add_child(panel)
	panel.show_summary({
		"slot": 3, "title": "测试合同", "cleared": true, "rating": "B", "mult": 1.55,
		"setup_fee": 900, "pay": 3555, "xp": 1200, "deposit": 450, "deposit_back": 450,
		"liability": 0, "bill_settled": 2000, "intel": 1, "ending": "",
	})
	_expect("面板有内容", panel.get_child_count() > 0, panel.get_child_count())
	panel.queue_free()

	var end_panel := CareerResultScript.new()
	add_child(end_panel)
	end_panel.show_summary({
		"slot": 60, "title": "结清", "cleared": true, "rating": "S", "mult": 2.3,
		"setup_fee": 1200, "pay": 9000, "xp": 16000, "deposit": 600, "deposit_back": 600,
		"liability": 0, "bill_settled": 0, "intel": 2, "ending": "A",
	})
	var texts := _label_texts(end_panel)
	_expect("结局显示名称", texts.contains("收网"), texts.length())
	_expect("结局显示描述", texts.contains("钱够了"), texts.length())
	_expect("结算面板显示结局正文", texts.contains("收网是双向的"), texts.length())
	end_panel.queue_free()


## 大厅生涯页从没被运行期验证过：这里真实例化 lobby.tscn，检查合同板与结束分支的文字/按钮。
## 前情提要：结构、正文与「开始」按钮，读完后写进存档标记。
func _check_career_intro() -> void:
	GameState.career.intro_seen = false
	var intro: CanvasLayer = CareerIntroScript.new()
	add_child(intro)
	await get_tree().process_frame
	var texts := _label_texts(intro)
	_expect("前情提要标题", texts.contains("前情提要"))
	_expect("前情提要抬头", texts.contains("灰隼 · 外勤调令"))
	_expect("前情提要有开始按钮", _button_texts(intro).contains("开始"))
	intro.call("dismiss")
	await get_tree().process_frame
	_expect("前情提要读完标记已读", bool(GameState.career.intro_seen))


func _check_lobby_career_page() -> void:
	var st: Object = GameState.career
	var old_seed := int(st.seed_value)
	var old_slot := int(st.slot)
	var old_ending := String(st.ending)
	var old_completed := int(st.completed)
	var old_failed := int(st.failed)
	var old_preload := GameState.preload_enabled
	GameState.preload_enabled = false
	st.roll_new()
	st.set_seed(2026)
	st.slot = 5
	st.ending = ""
	st.completed = 0
	st.failed = 0
	# 前情提要会盖在最上层，这里只测生涯页，先标记为已读。
	st.intro_seen = true

	var lobby: Node = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().process_frame
	await get_tree().process_frame
	lobby.call("_fill_career_contract")
	var texts := _label_texts(lobby)
	var title := String((st.peek_contract() as Dictionary).get("title", ""))
	_expect("大厅生涯页有当前合同", title != "" and texts.contains(title), title)
	_expect("大厅生涯页显示整备费", texts.contains("整备费"))
	_expect("大厅生涯页显示预计佣金", texts.contains("预计佣金"))
	_expect("大厅生涯页显示剧情档案行", texts.contains("剧情档案"), texts.length())
	_expect("大厅生涯页有进入基地按钮", _button_texts(lobby).contains("进入基地"))

	st.ending = "A"
	lobby.call("_fill_career_contract")
	var end_texts := _label_texts(lobby)
	_expect("大厅结局页显示结局名", end_texts.contains("收网"))
	_expect("大厅结局页显示结局描述", end_texts.contains("钱够了"))
	_expect("大厅结局页显示结局正文", end_texts.contains("没有人拦你"), end_texts.length())
	_expect("大厅结局页有重开按钮", _button_texts(lobby).contains("重新开始生涯"))

	# 「继续游戏」改成先选 3 个存档槽，再按选中的槽重载一局。
	lobby.call("_show_page", "saves")
	await get_tree().process_frame
	var slots_list: Node = lobby.get("_saves_list")
	_expect("继续游戏有存档槽列表", slots_list != null, str(slots_list))
	if slots_list != null:
		_expect("继续游戏有 3 个槽位", slots_list.get_child_count() == 3, slots_list.get_child_count())
		var slot_names: Array[String] = []
		var delete_names: Array[String] = []
		for row in slots_list.get_children():
			for slot_btn in row.get_children():
				slot_names.append(String(slot_btn.name))
				if String(slot_btn.name).begins_with("SaveDelete"):
					delete_names.append(String(slot_btn.name))
		_expect("槽位按钮齐全", slot_names.has("SaveSlot1") and slot_names.has("SaveSlot2")
			and slot_names.has("SaveSlot3"), str(slot_names))
		var with_save := 0
		for info in SaveSystem.list_slots():
			if bool(info["exists"]):
				with_save += 1
				_expect("有存档的槽有删除按钮",
					delete_names.has("SaveDelete%d" % int(info["slot"])), str(delete_names))
		_expect("空槽不显示删除按钮", delete_names.size() == with_save,
			"%d vs %d" % [delete_names.size(), with_save])
		_expect("删档接口存在", SaveSystem.has_method("delete_slot"))
		# 删档必须点两次：第一下只换成「确认删除？」，磁盘上的存档还在。
		var guarded := 0
		for info in SaveSystem.list_slots():
			if bool(info["exists"]):
				guarded = int(info["slot"])
				break
		if guarded > 0:
			var before := SaveSystem.has_save(guarded)
			lobby.call("_on_delete_save", guarded)
			_expect("删档第一下不删文件", before and SaveSystem.has_save(guarded), str(guarded))
			_expect("删档第一下进入确认态",
				int(lobby.get("_pending_delete_slot")) == guarded,
				str(lobby.get("_pending_delete_slot")))
			_expect("确认态按钮文案", _button_texts(lobby).contains("确认删除？"),
				_button_texts(lobby))
			lobby.set("_pending_delete_slot", 0)
			lobby.call("_refresh_saves")
		_expect("删档会留备份", SaveSystem.has_method("has_backup"))
		_expect("误删可恢复", SaveSystem.has_method("restore_slot"))
	SaveSystem.request_slot(3)
	_expect("选槽写入待读槽位", SaveSystem.pending_slot == 3, SaveSystem.pending_slot)
	_expect("待读槽位被取走并清空",
		SaveSystem.take_pending_slot() == 3 and SaveSystem.pending_slot == -1,
		SaveSystem.pending_slot)

	lobby.queue_free()
	GameState.preload_enabled = old_preload
	st.seed_value = old_seed
	st.slot = old_slot
	st.ending = old_ending
	st.completed = old_completed
	st.failed = old_failed


func _label_texts(node: Node) -> String:
	var out := ""
	if node is Label:
		out += (node as Label).text + "\n"
	for c in node.get_children():
		out += _label_texts(c)
	return out


func _button_texts(node: Node) -> String:
	var out := ""
	if node is Button:
		out += (node as Button).text + "\n"
	for c in node.get_children():
		out += _button_texts(c)
	return out

## 生涯走完（出了结局 / 60 张打完）：不再派单，MAIL 右栏出总结。
## 2026-12-12 新增的十把枪：定义、口径、弹种、解锁节点、建模文件都要对得上。
## Vector 的硬指标是 .45 口径 + 1000 发/分（fire_interval 0.06）。
func _check_new_guns() -> void:
	var expect_caliber := {
		"ak47": "762x39", "ak74m": "545", "ak12": "545",
		"qbz95": "58", "qjb95": "58", "qbz191": "58", "qbz192": "58", "qbu191": "58",
		"vector": "45", "ump45": "45",
	}
	for wid: String in expect_caliber.keys():
		var def: WeaponDef = WeaponDefsScript.by_id(wid)
		_expect("新枪 %s 有定义" % wid, def != null)
		if def == null:
			continue
		_expect("新枪 %s 口径对" % wid, def.caliber_id == String(expect_caliber[wid]), def.caliber_id)
		_expect("新枪 %s 在可装配清单" % wid, GameState.WEAPON_IDS.has(wid))
		_expect("新枪 %s 伤害为正" % wid, def.damage > 0.0, def.damage)
		_expect("新枪 %s 弹种存在" % wid,
			not ItemsScript.ammo_def(def.ammo_id).is_empty(), def.ammo_id)
		_expect("新枪 %s 有解锁节点" % wid,
			not GameState.profile.node_def("gun_" + wid).is_empty())
		_expect("新枪 %s 不是缴获限定" % wid, not WeaponDefsScript.is_special(wid))
		_expect("新枪 %s 有建模文件" % wid,
			FileAccess.file_exists("res://assets/weapons/%s.glb" % wid), wid)
		var built: Dictionary = WeaponGlb.build(def)
		_expect("新枪 %s 能装载 GLB" % wid, built.has("root"))
		if built.has("root"):
			var model_root: Node3D = built["root"]
			_expect("新枪 %s 模型有网格" % wid,
				model_root.find_children("*", "MeshInstance3D", true, false).size() > 0)
			var muzzle_pos: Vector3 = built["muzzle"]
			_expect("新枪 %s 有枪口锚点" % wid, muzzle_pos != Vector3.ZERO)
			model_root.free()
	var vec: WeaponDef = WeaponDefsScript.by_id("vector")
	_expect("Vector 是 1000 发/分", vec != null and absf(vec.fire_interval - 0.06) < 0.0005,
		vec.fire_interval if vec != null else -1.0)
	_expect("Vector 用 .45 弹", vec != null and vec.ammo_id == "ammo_45acp")
	_expect("Vector 是冲锋枪位", vec != null and vec.model_style == "smg")
	_expect("5.8 口径基数 44", is_equal_approx(ItemsScript.caliber_damage("58"), 44.0),
		ItemsScript.caliber_damage("58"))
	var lmg: WeaponDef = WeaponDefsScript.by_id("qjb95")
	_expect("QJB95-1 是 75 发弹鼓", lmg != null and lmg.mag_size == 75,
		lmg.mag_size if lmg != null else -1)
	var dmr: WeaponDef = WeaponDefsScript.by_id("qbu191")
	_expect("QBU191 是精确射手位", dmr != null and dmr.model_style == "sniper")
	# 图鉴简介：新枪与 ASH12 都得有背景文本，否则 ARCHIVE 里只剩数值。
	for wid: String in expect_caliber.keys():
		_expect("新枪 %s 有图鉴简介" % wid, WeaponLoreScript.text(wid).length() >= 10,
			WeaponLoreScript.text(wid))
	_expect("ASH12 有图鉴简介", WeaponLoreScript.text("ash12").length() >= 10,
		WeaponLoreScript.text("ash12"))
	# 特殊枪清单按缴获限定维护：新枪一个都不许进，终局缴获的 ASH12 必须在。
	var specials: Array[String] = WeaponDefsScript.special_ids()
	for wid: String in expect_caliber.keys():
		_expect("新枪 %s 不进特殊枪清单" % wid, not specials.has(wid), specials)
	_expect("特殊枪清单含 ASH12", specials.has("ash12"), specials)


## 2026-12-12 二次平衡：新枪既不能被更便宜的量产枪在所有维度上压制（"买亏了"），
## 也不能反过来把旧枪全压死（"旧枪成摆设"）。比较维度：
## 伤害、射速、弹容、换弹、腰射散布、举镜散布、射程。
## 另外每条弹道都必须在后坐模型里有真实火药冲量，否则抬枪角会算成 0 度。
func _check_weapon_balance() -> void:
	var new_ids := ["ak47", "ak74m", "ak12", "qbz95", "qjb95",
		"qbz191", "qbz192", "qbu191", "vector", "ump45", "mcx"]
	var pool: Array[WeaponDef] = []
	for def: WeaponDef in WeaponDefsScript.all():
		_expect("后坐模型覆盖 %s" % def.id, RecoilModelScript.pitch_deg(def) > 0.2,
			RecoilModelScript.pitch_deg(def))
		if def.special or def.price <= 0:
			continue
		pool.append(def)
	for wid: String in new_ids:
		var mine: WeaponDef = WeaponDefsScript.by_id(wid)
		if mine == null:
			continue
		for other: WeaponDef in pool:
			if other.id == mine.id or other.slot != mine.slot:
				continue
			# 更便宜或同价的枪全面更好 → 新枪没有存在理由。
			if other.price <= mine.price and _dominates(other, mine):
				_expect("新枪 %s 不被 %s（$%d）全面压制" % [wid, other.id, other.price], false)
			# 新枪全面更好且不比旧枪贵 → 旧枪被直接淘汰。
			if not new_ids.has(other.id) and mine.price <= other.price and _dominates(mine, other):
				_expect("新枪 %s 不淘汰旧枪 %s（$%d）" % [wid, other.id, other.price], false)


## a 在每一个维度上都不比 b 差，且至少一维严格更好。
func _dominates(a: WeaponDef, b: WeaponDef) -> bool:
	var better := 0
	var eps := 0.0001
	if a.damage > b.damage + eps:
		better += 1
	elif a.damage < b.damage - eps:
		return false
	var rpm_a := 1.0 / maxf(a.fire_interval, eps)
	var rpm_b := 1.0 / maxf(b.fire_interval, eps)
	if rpm_a > rpm_b + eps:
		better += 1
	elif rpm_a < rpm_b - eps:
		return false
	for pair: Array in [[a.mag_size, b.mag_size, 1],
		[a.reload_time, b.reload_time, -1],
		[a.spread_hip, b.spread_hip, -1],
		[a.spread_ads, b.spread_ads, -1],
		[a.max_range, b.max_range, 1]]:
		var va := float(pair[0]) * float(pair[2])
		var vb := float(pair[1]) * float(pair[2])
		if va > vb + eps:
			better += 1
		elif va < vb - eps:
			return false
	return better > 0

func _check_career_finished() -> void:
	var st: Object = GameState.career
	var old_ending := String(st.ending)
	var old_completed := int(st.completed)
	var old_slot := int(st.slot)
	st.ending = "A"
	st.completed = CareerContractsScript.CONTRACT_TOTAL
	_expect("结束后不再派单", (st.peek_contract() as Dictionary).is_empty())
	_expect("结束后不能接空合同", not GameState.career_plan({}))
	var stale: Dictionary = CareerContractsScript.contract_at(int(st.seed_value), 5)
	_expect("结束后拿着旧合同也接不了", not stale.is_empty() and not GameState.career_plan(stale))

	var app: Node = MailAppScript.new()
	add_child(app)
	app.call("setup", null)
	var texts := _label_texts(app)
	_expect("MAIL 显示生涯结束", texts.contains("生涯结束"))
	_expect("MAIL 显示结局名", texts.contains("收网"))
	_expect("MAIL 显示结局描述", texts.contains("钱够了"))
	_expect("MAIL 有重开按钮", _button_texts(app).contains("重新开始生涯"))
	app.queue_free()

	# 大厅「重新开始生涯」：新档要回到第 1 张，且清掉结局标记。
	var seed_before := int(st.seed_value)
	st.roll_new()
	st.ensure_seed()
	_expect("重开新档清掉结局", String(st.ending) == "", st.ending)
	_expect("重开新档从第 1 张开始", int(st.next_slot()) == 1, st.next_slot())
	_expect("重开新档有下一单", not (st.peek_contract() as Dictionary).is_empty())
	st.seed_value = seed_before

	st.ending = old_ending
	st.completed = old_completed
	st.slot = old_slot

const RavenDesktopScript := preload("res://scripts/ui/terminal/terminal_desktop.gd")
const RavenMonitorScript := preload("res://scripts/ui/terminal/raven_monitor.gd")
const TerminalPropScript := preload("res://scripts/game/terminal_prop.gd")


## ARMORY：配件按「已拥有」才装得上，装上之后 get_attachment 读得到同一件。
func _check_armory() -> void:
	var wid := "ar15"
	if not GameState.weapon_owned(wid):
		return
	var slot := ""
	var aid := ""
	for a: Dictionary in ItemsScript.all_attachments():
		var s := String(a.get("slot", ""))
		var id := String(a.get("id", ""))
		if s == "" or id == "" or id == "none":
			continue
		if not ItemsScript.attachment_allowed(id, wid, s):
			continue
		slot = s
		aid = id
		break
	_expect("ARMORY 找到可装的配件", aid != "", wid)
	if aid == "":
		return
	var had := GameState.equipped_attachments.has(aid)
	if not had:
		GameState.equipped_attachments.append(aid)
	_expect("ARMORY 装上配件", GameState.equip_attachment(wid, slot, aid), [wid, slot, aid])
	_expect("ARMORY 读回同一件", GameState.get_attachment(wid, slot) == aid,
			GameState.get_attachment(wid, slot))
	GameState.equip_attachment(wid, slot, "standard")
	if not had:
		GameState.equipped_attachments.erase(aid)


func _check_gig() -> void:
	GameState.daily.load_or_roll()
	var tasks: Array = GameState.daily.tasks
	_expect("GIG 有 4 条零工", tasks.size() == 4, tasks.size())
	if tasks.is_empty():
		return
	var task: Dictionary = tasks[0]
	_expect("GIG 未完成时不能交付", not GameState.daily.deliver(task), task)
	task["done"] = true
	_expect("GIG 买家有名字", String(GameState.daily.buyer_of(task)) != "", task)
	_expect("GIG 交付成功", GameState.daily.deliver(task), task)
	_expect("GIG 重复交付失败", not GameState.daily.deliver(task), task)
	_expect("GIG 已交付计数=1", GameState.daily.delivered_count() >= 1, GameState.daily.delivered_count())


func _check_pawn() -> void:
	GameState.inventory.clear()
	GameState.inventory["bandage"] = 3
	GameState._damaged_counts = {"broken": {"bandage": 1}}
	var listing: Array = GameState.pawn_listing()
	var entry := {}
	for e: Dictionary in listing:
		if String(e.get("id", "")) == "bandage":
			entry = e
	_expect("PAWN 列出绷带", not entry.is_empty(), listing)
	_expect("PAWN 件数=3", int(entry.get("count", 0)) == 3, entry)
	var tiers: Dictionary = entry.get("tiers", {})
	_expect("PAWN 完好 2 残破 1",
			int(tiers.get("intact", 0)) == 2 and int(tiers.get("broken", 0)) == 1, tiers)
	var p_ok := GameState.pawn_price("bandage", "intact")
	var p_bad := GameState.pawn_price("bandage", "broken")
	_expect("PAWN 完好价高于残破价", p_ok > p_bad and p_bad > 0, [p_ok, p_bad])
	var before := int(GameState.credits)
	var res: Dictionary = GameState.pawn_sell("bandage")
	_expect("PAWN 卖出成功", bool(res.get("ok", false)), res)
	_expect("PAWN 先卖残破", String(res.get("tier", "")) == "broken", res)
	_expect("PAWN 卖后剩 2 件", GameState.item_count("bandage") == 2, GameState.item_count("bandage"))
	_expect("PAWN 到账金额>0", int(res.get("income", 0)) > 0, res)
	if GameState.economy_enabled:
		_expect("PAWN 余额增加", int(GameState.credits) >= before, [before, GameState.credits])
	GameState.inventory.clear()
	GameState._damaged_counts = {}


func _check_raven_desktop() -> void:
	var desktop := RavenDesktopScript.new()
	add_child(desktop)
	await get_tree().process_frame
	_expect("桌面有图标层", desktop.get_child_count() > 0, desktop.get_child_count())
	desktop.open_app("mail")
	var window: Node = desktop.get("_window")
	_expect("MAIL 窗口打开", window != null and bool(window.get("visible")), str(window))
	var body: Node = desktop.get("_window_body")
	_expect("MAIL 有内容", body != null and body.get_child_count() > 0, body)
	desktop.close_app()
	_expect("关窗后清空", body != null and body.get_child_count() == 0, body.get_child_count() if body else -1)
	var permit_in_apps := false
	for app in desktop.APPS:
		if String(app.get("id", "")) == "permit":
			permit_in_apps = true
	_expect("终端桌面不再列出重复的 PERMIT / 许可入口", not permit_in_apps)
	desktop.open_app("permit")
	_expect("旧 PERMIT 入口已下架，不能打开许可应用", not bool(window.get("visible")), str(window))
	desktop.close_app()
	desktop.open_app("upgrade")
	_expect("删除重复入口后 TREE 升级树仍可打开", bool(window.get("visible")), str(window))
	_expect("TREE 升级树有内容", body.get_child_count() > 0, body.get_child_count())
	desktop.close_app()
	# 超市（supply）恢复为终端唯一购买入口；armory 为其兼容壳，默认落武器分区。
	desktop.open_app("supply")
	_expect("SUPPLY 超市打开", bool(window.get("visible")), str(window))
	_expect("SUPPLY 有内容", body.get_child_count() > 0, body.get_child_count())
	desktop.close_app()
	desktop.open_app("armory")
	_expect("ARMORY 不在桌面入口（兼容壳仅供代码复用）", not bool(window.get("visible")), str(window))
	desktop.close_app()
	desktop.open_app("gig")
	_expect("GIG 打开", bool(window.get("visible")), str(window))
	_expect("GIG 有内容", body.get_child_count() > 0, body.get_child_count())
	desktop.close_app()
	desktop.open_app("pawn")
	_expect("PAWN 已从桌面下架", not bool(window.get("visible")), str(window))
	desktop.close_app()
	desktop.open_app("archive")
	_expect("ARCHIVE 打开", bool(window.get("visible")), str(window))
	_expect("ARCHIVE 有内容", body.get_child_count() > 0, body.get_child_count())
	var archive_app: Node = body.get_child(0) if body.get_child_count() > 0 else null
	# 搜索：匹配范围要从「只看名称」扩到说明文本（"军械库"只出现在 ar15 的背景句里），
	# 空结果要明说「无匹配」；键盘事件现在由房间显示器转发进 SubViewport。
	if archive_app != null:
		archive_app.call("_set_category", "gun")
		await get_tree().process_frame
		var list: Node = archive_app.get("_list")
		var search: LineEdit = archive_app.get("_search")
		var count: Label = archive_app.get("_count")
		var total_rows := list.get_child_count() if list != null else -1
		_expect("ARCHIVE 有搜索框", search != null, str(search))
		if search != null and list != null:
			search.text = "军械库"
			archive_app.call("_rebuild_list")
			await get_tree().process_frame
			_expect("搜索能命中说明文本", list.get_child_count() > 0, list.get_child_count())
			search.text = "zzzz-没有这个"
			archive_app.call("_rebuild_list")
			await get_tree().process_frame
			_expect("无匹配时有提示",
				list.get_child_count() == 0 and count != null and count.text == "无匹配",
				"%d/%s" % [list.get_child_count(), count.text if count != null else "null"])
			search.text = ""
			archive_app.call("_rebuild_list")
			await get_tree().process_frame
			_expect("清空搜索恢复全部", list.get_child_count() == total_rows,
				"%d/%d" % [list.get_child_count(), total_rows])
	# 剧情档案：拾取过的那件必须能在终端里读到正文，而不只是一句描述。
	GameState.career.story_found.clear()
	GameState.career.story_found.append("story_usb_log")
	if archive_app != null:
		archive_app.call("_set_category", "story")
		archive_app.call("_select", 0)
		var detail: Node = archive_app.get("_detail")
		var detail_text := ""
		if detail != null:
			for c in detail.get_children():
				if c is Label:
					detail_text += String((c as Label).text) + "\n"
		_expect("剧情档案能读正文", detail_text.contains("按 B 方案封口"),
			detail_text.substr(0, 40))
	GameState.career.story_found.clear()
	desktop.close_app()

	# 画中画：桌面渲染在 SubViewport 里，显示器贴同一张纹理；
	# 切到画中画时全屏贴图让位、显示器接管鼠标。
	var vp: SubViewport = desktop.get("_viewport")
	_expect("桌面跑在 SubViewport 里", vp != null and vp.size == Vector2i(1280, 720), str(vp))
	_expect("SubViewport 一直渲染", vp != null and vp.render_target_update_mode == SubViewport.UPDATE_ALWAYS, "")
	var monitor: Node3D = RavenMonitorScript.new()
	add_child(monitor)
	await get_tree().process_frame
	monitor.call("bind_desktop", desktop)
	var screen: MeshInstance3D = monitor.get("screen")
	var mat: StandardMaterial3D = screen.material_override if screen != null else null
	_expect("显示器贴上桌面纹理", mat != null and mat.albedo_texture == vp.get_texture(), str(mat))
	desktop.open()
	# 只有画中画：不再有全屏贴图层，界面只出现在房间显示器上。
	_expect("没有全屏贴图层", desktop.get("_fullscreen") == null and not desktop.has_method("screen_rect"), "")
	_expect("打开后显示器接管鼠标", bool(monitor.get("_interactive")), "")
	desktop.close()
	_expect("关桌面后显示器失活", not bool(monitor.get("_interactive")), "")
	_expect("关桌面后 is_open 归零", not bool(desktop.call("is_open")), "")
	_expect("关桌面后 terminal_open 归零", not GameState.terminal_open, "")
	monitor.queue_free()
	desktop.queue_free()

	# 提示字必须压在显示器上沿（y≈1.65）之上，否则被屏幕挡住。
	var prop: Node3D = TerminalPropScript.new()
	add_child(prop)
	await get_tree().process_frame
	var hint: Label3D = prop.get("_hint")
	_expect("终端提示字在显示器上方", hint != null and hint.position.y > 1.66, str(hint.position) if hint else "")
	_expect("终端提示字默认隐藏", hint != null and not hint.visible, str(hint.visible) if hint else "")
	prop.queue_free()


## ASH-12 · 铁砧：终局 Boss 的缴获枪，数值是设计稿的一部分。
## 十发一匣、三十发备弹、5.2 公斤、12.7×55 VPS 重弹；弹道表里必须有这条口径，
## 否则抬枪角会算成 0 度（等价于一把没有后坐的枪）。
func _check_ash12() -> void:
	var def: WeaponDef = WeaponDefsScript.by_id("ash12")
	_expect("ASH12 有定义", def != null)
	if def == null:
		return
	_expect("ASH12 是缴获限定", def.special)
	_expect("ASH12 十发一匣", def.mag_size == 10, def.mag_size)
	_expect("ASH12 备弹三十发", def.reserve == 30, def.reserve)
	# DATA 写的是 3.4 秒，全局换弹基础修正 RELOAD_BASE_PENALTY(-0.4) 之前一律照它算。
	var reload_want: float = 3.4 + WeaponDefsScript.RELOAD_BASE_PENALTY
	_expect("ASH12 换弹 3.4 秒", is_equal_approx(def.reload_time, reload_want), def.reload_time)
	_expect("ASH12 五公斤以上", def.weight >= 5.0, def.weight)
	_expect("ASH12 走 127x55 口径", def.caliber_id == "127x55", def.caliber_id)
	_expect("ASH12 用 12.7×55 VPS", def.ammo_id == "ammo_127x55_vps", def.ammo_id)
	_expect("ASH12 弹种有定义", not ItemsScript.ammo_def(def.ammo_id).is_empty(), def.ammo_id)
	_expect("127x55 口径伤害为正", ItemsScript.caliber_damage("127x55") > 0.0,
		ItemsScript.caliber_damage("127x55"))
	_expect("ASH12 后坐有冲量", RecoilModelScript.pitch_deg(def) > 0.2,
		RecoilModelScript.pitch_deg(def))


## 终局 Boss 战：第 60 张固定是斩首合同，收场方式直接钉死结局（不看情报与现金）。
## 死守目标是终局专用，phase 必须落 F，绝不能混进 B/C 阶段的随机池，
## 否则普通合同也会派一张 180 秒的守点。
func _check_final_battle_contract() -> void:
	_expect("生涯共 60 张", CareerContractsScript.CONTRACT_TOTAL == 60,
		CareerContractsScript.CONTRACT_TOTAL)
	var last_slot: int = CareerContractsScript.CONTRACT_TOTAL
	var boss: Dictionary = CareerContractsScript.contract_at(90210, last_slot)
	_expect("第 60 张序号对", int(boss.get("slot", 0)) == last_slot, boss.get("slot", 0))
	_expect("第 60 张是 Boss 战", String(boss.get("kind", "")) == "boss", boss.get("kind", ""))
	for pair: Array in [["escape", "A"], ["intel", "C"], ["kill", "B"]]:
		var how := String(pair[0])
		var want := String(pair[1])
		var got: String = CareerContractsScript.ending_for({}, last_slot, how)
		_expect("收场 %s 判 %s" % [how, want], got == want, got)
	_expect("没到第 60 张不判结局",
		CareerContractsScript.ending_for({}, last_slot - 1, "kill") == "",
		CareerContractsScript.ending_for({}, last_slot - 1, "kill"))
	var holdout_def: Dictionary = MissionDefsScript.OBJECTIVE_TYPES.get(
		MissionDefsScript.OBJECTIVE_HOLDOUT, {})
	_expect("holdout 在目标类型表里", not holdout_def.is_empty())
	_expect("holdout 是驻留计时", String(holdout_def.get("mode", "")) == "timer",
		holdout_def.get("mode", ""))
	_expect("holdout 至少守 180 秒", float(holdout_def.get("hold_min", 0.0)) >= 180.0,
		holdout_def.get("hold_min", 0.0))
	var pool_b: Array = MissionDefsScript.types_for_phase("B")
	var pool_c: Array = MissionDefsScript.types_for_phase("C")
	_expect("B 阶段池不含死守", not pool_b.has(MissionDefsScript.OBJECTIVE_HOLDOUT), pool_b)
	_expect("C 阶段池不含死守", not pool_c.has(MissionDefsScript.OBJECTIVE_HOLDOUT), pool_c)
	_expect("二周目开场白非空", CareerContractsScript.ng_epilogue().size() > 0)


## 二周目「继续故事」：没出结局不能开；开了只继承特殊武器与剧情档案，
## 钱、等级、库存、情报、训练进度全部重来。
## career 与军械库是共享实例，改过的字段结尾一律原样还原；
## 探针里 skip_save_load 为真，career/军械库/成长档都不会落盘（设备档 headless 走 devices_test.cfg）。
## 本支跑在最后一支，配装表被 sanitize_gear 兜底改写过也不影响别的测试。
func _check_ng_plus() -> void:
	var st := GameState.career as CareerState
	var old_ending := String(st.ending)
	var old_ng := int(st.ng_plus)
	var old_slot := int(st.slot)
	var old_completed := int(st.completed)
	var old_failed := int(st.failed)
	var old_intel := int(st.intel_found)
	var old_tutorial := bool(st.tutorial_done)
	var old_window := bool(st.a_window_met)
	var old_seed := int(st.seed_value)
	var old_story: Array[String] = []
	old_story.assign(st.story_found)
	var old_injuries: Array = st.injuries.duplicate(true)
	var old_cover := int(st.medical_cover)
	var old_deposit := int(st.deposit)
	var old_summary: Dictionary = st.last_summary.duplicate(true)
	var old_bill_index := int(st.bill_period_index)
	var old_bill_owed := int(st.bill_owed)
	var old_bill_settled := int(st.bill_settled)
	var old_streak := int(st.insurance_streak)
	var old_intro := bool(st.intro_seen)
	var old_resolution := String(st.last_resolution)
	var old_run_contract: Dictionary = st.run_contract.duplicate(true)
	var old_run_fee := int(st.run_setup_fee)
	var old_run_deposit := int(st.run_deposit)
	var old_run_paid := bool(st.run_deposit_paid)
	var old_run_insurance: Array[String] = []
	old_run_insurance.assign(st.run_insurance_ids)
	var old_run_premium := int(st.run_insurance_premium)
	var old_run_gear := int(st.run_gear_value)
	var old_run_weapons: Array[String] = []
	old_run_weapons.assign(st.run_weapon_ids)
	var old_run_keys: Array[String] = []
	old_run_keys.assign(st.run_slot_keys)
	var old_credits := int(GameState.credits)
	var old_owned: Array[String] = []
	old_owned.assign(GameState.owned_weapons)
	var old_medical: Array[String] = []
	old_medical.assign(GameState.owned_medical)
	var old_throwables: Array[String] = []
	old_throwables.assign(GameState.owned_throwables)
	var old_gear: Array[String] = []
	old_gear.assign(GameState.owned_gear)
	var old_equipped: Array[String] = []
	old_equipped.assign(GameState.equipped_attachments)
	var old_carried: Array[String] = []
	old_carried.assign(GameState.carried_optics)
	var old_att_map: Dictionary = GameState.attachments_by_weapon.duplicate(true)
	var old_inventory: Dictionary = GameState.inventory.duplicate(true)
	var old_damaged: Dictionary = GameState._damaged_counts.duplicate(true)
	var old_device := String(GameState.equipped_device)
	var old_optic := String(GameState.optic_device)
	var old_profile = GameState.profile
	var old_insurance: Array[String] = []
	old_insurance.assign(GameState.insurance_ids)
	var old_premium := int(GameState.career_insurance_premium)
	var old_gear_value := int(GameState.career_gear_value)
	var old_career_contract: Dictionary = GameState.career_contract.duplicate(true)
	var old_career_deposit := int(GameState.career_deposit)
	var old_career_paid := bool(GameState.career_deposit_paid)
	var old_career_fee := int(GameState.career_setup_fee)
	var old_final := String(GameState.career_final_resolution)

	# 没出结局：开不了，也不许动 ng_plus。
	st.ending = ""
	_expect("没结局开不了二周目", not GameState.career_new_game_plus())
	_expect("失败不推进 ng_plus", int(st.ng_plus) == old_ng, st.ng_plus)

	# 出了结局：只带特殊武器与剧情档案进二周目。
	st.ending = "B"
	st.intel_found = 7
	var probe_story: Array[String] = ["story_01"]
	st.story_found = probe_story
	var probe_weapons: Array[String] = ["hk416x", "ak47"]
	GameState.owned_weapons = probe_weapons
	_expect("有结局能开二周目", GameState.career_new_game_plus())
	_expect("二周目序号 +1", int(st.ng_plus) == old_ng + 1, st.ng_plus)
	_expect("二周目从第 5 张接单",
		int(st.slot) == CareerContractsScript.TRAINING_COUNT + 1, st.slot)
	_expect("二周目跳过训练", bool(st.tutorial_done))
	_expect("二周目起始资金", GameState.credits == GameState.NG_START_CASH, GameState.credits)
	_expect("二周目只继承特殊武器",
		GameState.owned_weapons.size() == 1 and GameState.owned_weapons.has("hk416x"),
		GameState.owned_weapons)
	_expect("二周目留着剧情档案", st.story_found.has("story_01"), st.story_found)
	_expect("二周目情报归零", int(st.intel_found) == 0, st.intel_found)

	st.ending = old_ending
	st.ng_plus = old_ng
	st.slot = old_slot
	st.completed = old_completed
	st.failed = old_failed
	st.intel_found = old_intel
	st.tutorial_done = old_tutorial
	st.a_window_met = old_window
	st.seed_value = old_seed
	st.story_found = old_story
	st.injuries = old_injuries
	st.medical_cover = old_cover
	st.deposit = old_deposit
	st.last_summary = old_summary
	st.bill_period_index = old_bill_index
	st.bill_owed = old_bill_owed
	st.bill_settled = old_bill_settled
	st.insurance_streak = old_streak
	st.intro_seen = old_intro
	st.last_resolution = old_resolution
	st.run_contract = old_run_contract
	st.run_setup_fee = old_run_fee
	st.run_deposit = old_run_deposit
	st.run_deposit_paid = old_run_paid
	st.run_insurance_ids = old_run_insurance
	st.run_insurance_premium = old_run_premium
	st.run_gear_value = old_run_gear
	st.run_weapon_ids = old_run_weapons
	st.run_slot_keys = old_run_keys
	GameState.credits = old_credits
	GameState.owned_weapons = old_owned
	GameState.owned_medical = old_medical
	GameState.owned_throwables = old_throwables
	GameState.owned_gear = old_gear
	GameState.equipped_attachments = old_equipped
	GameState.carried_optics = old_carried
	GameState.attachments_by_weapon = old_att_map
	GameState.inventory = old_inventory
	GameState._damaged_counts = old_damaged
	GameState.equipped_device = old_device
	GameState.optic_device = old_optic
	GameState.profile = old_profile
	GameState.insurance_ids = old_insurance
	GameState.career_insurance_premium = old_premium
	GameState.career_gear_value = old_gear_value
	GameState.career_contract = old_career_contract
	GameState.career_deposit = old_career_deposit
	GameState.career_deposit_paid = old_career_paid
	GameState.career_setup_fee = old_career_fee
	GameState.career_final_resolution = old_final


## 生涯开局不该自带热成像：佩戴记录是内存字段，在射击场（全部解锁）戴上的设备
## 会跨模式留下来，进生涯后按 N 就能开。sanitize_equipped_device 负责摘掉不归你的那件。
func _check_device_ownership() -> void:
	var old_equipped := GameState.equipped_device
	var old_optic := GameState.optic_device
	var old_owned: Dictionary = GameState.owned_devices.duplicate()
	var old_unlock := bool(GameState.unlock_all)
	var old_range := bool(GameState.training_range)
	GameState.unlock_all = false
	GameState.training_range = false
	# 战役章节里设备由章节钉死（armory_active 为真），这条断言没有意义，别假红。
	if GameState.armory_active():
		GameState.unlock_all = old_unlock
		GameState.training_range = old_range
		return
	GameState.owned_devices["thermal"] = false
	GameState.equipped_device = "thermal"
	GameState.optic_device = "thermal"
	GameState.sanitize_equipped_device()
	_expect("没买热成像就不能戴", GameState.equipped_device == "" and GameState.optic_device == "",
		GameState.equipped_device)
	GameState.owned_devices["thermal"] = true
	GameState.equipped_device = "thermal"
	GameState.sanitize_equipped_device()
	_expect("买过的设备不会被摘", GameState.equipped_device == "thermal", GameState.equipped_device)
	GameState.owned_devices = old_owned
	GameState.equipped_device = old_equipped
	GameState.optic_device = old_optic
	GameState.unlock_all = old_unlock
	GameState.training_range = old_range

