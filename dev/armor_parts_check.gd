extends Node3D

## 分部位插板自检：容量、部位判定、防护/耐久、负重与移动倍率、存档与联机序列化。
## 用法: godot --headless --path . res://dev/armor_parts_check.tscn

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("ARMOR: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("ARMOR: %s 失败 %s" % [label, detail])


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 99999
	GameState.unlock_all = true
	GameState.profile.unlocked.clear()
	var lo := GameState.player_loadout

	_check("容量表", Items.plate_part_capacity("chest") == 4
		and Items.plate_part_capacity("abdomen") == 2
		and Items.plate_part_capacity("back") == 4
		and Items.plate_part_capacity("left_shoulder") == 1
		and Items.plate_part_capacity("right_shoulder") == 1
		and Items.plate_part_capacity("left_side") == 1
		and Items.plate_part_capacity("right_side") == 1)

	# ---- 1. 各部位独立配置与上限 ----
	lo.set_carrier("carrier_heavy")
	_check("重型背心总容量", GameState.max_plates() == 14, "%d" % GameState.max_plates())
	var wanted: Array[String] = []
	for i in 6:
		wanted.append("chest")
	for i in 3:
		wanted.append("abdomen")
	for i in 2:
		wanted.append("left_shoulder")
	lo.set_plate_parts(wanted)
	_check("胸部上限 4", lo.part_count("chest") == 4, "%d" % lo.part_count("chest"))
	_check("腹部上限 2", lo.part_count("abdomen") == 2, "%d" % lo.part_count("abdomen"))
	_check("左肩上限 1", lo.part_count("left_shoulder") == 1, "%d" % lo.part_count("left_shoulder"))
	_check("重复加板被拒", not lo.add_plate("left_shoulder") and lo.add_plate("right_side"))
	_check("无防弹衣不能装板", _carrier_accepts_nothing())
	# _carrier_accepts_nothing 换回无甲时会清空插板，这里重新配一套再验证换甲裁剪。
	lo.set_carrier("carrier_heavy")
	lo.set_plate_parts(["chest", "chest", "chest", "chest",
		"abdomen", "left_shoulder"] as Array[String])
	lo.set_carrier("carrier_light")
	_check("轻型背心只剩胸背", lo.part_count("chest") == 4
		and lo.part_count("left_shoulder") == 0 and lo.part_count("abdomen") == 0
		and lo.part_count("back") == 0,
		"胸%d 肩%d 腹%d" % [
			lo.part_count("chest"), lo.part_count("left_shoulder"), lo.part_count("abdomen")])

	# ---- 2. 防护只覆盖对应部位 ----
	lo.set_carrier("carrier_heavy")
	lo.set_plate_material("ceramic")
	lo.set_plate_level(4)
	lo.set_plate_parts(["chest"] as Array[String])
	_check("只有胸板时护胸", lo.covers("chest") and lo.covers("torso"))
	_check("胸板不护腹部", not lo.covers("abdomen"))
	_check("胸板不护背", not lo.covers("back"))
	_check("胸板不护肩", not lo.covers("left_shoulder") and not lo.covers("right_shoulder"))
	lo.set_plate_parts(["abdomen", "left_shoulder"] as Array[String])
	_check("腹板护腹不护胸", lo.covers("abdomen") and not lo.covers("chest"))
	_check("肩板只护同侧", lo.covers("left_shoulder") and not lo.covers("right_shoulder"))

	# ---- 3. 叠板耐久：逐块打穿，最后一块报废才失去防护 ----
	lo.set_plate_parts(["chest", "chest", "chest", "chest"] as Array[String])
	lo.reset_durability()
	var blocks := 0
	while lo.part_live("chest") and blocks < 30:
		lo.register_block("chest", 100.0)
		blocks += 1
	_check("四块胸板打完才失效", not lo.part_live("chest") and blocks == 12,
		"%d 次挡弹" % blocks)
	_check("碎板仍计入重量", lo.part_count("chest") == 4)
	_check("其他部位不受影响", _fresh_part_live("back"))
	lo.register_block("chest", 100.0)
	_check("碎板不再吃伤害", not lo.part_live("chest"))

	# 拆掉一块后，耐久键要跟着重排，不能把剩下的板弄成满耐久。
	lo.set_plate_parts(["chest", "chest"] as Array[String])
	lo.plate_durability.clear()
	lo.plate_durability[Loadout.plate_slot_key("chest", 0)] = 0.0
	lo.plate_durability[Loadout.plate_slot_key("chest", 1)] = 60.0
	var removed := lo.remove_plate("chest")
	_check("卸掉报废板", removed and lo.part_count("chest") == 1
		and lo.plate_slot_hp("chest", 0) == 60.0,
		"剩余 %.0f" % lo.plate_slot_hp("chest", 0))

	# ---- 4. 重量影响移动 / 冲刺 / 耐力 ----
	lo.set_carrier("carrier_none")
	lo.set_plate_parts([] as Array[String])
	var base_weight := lo.total_weight()
	var base_walk := lo.armor_penalty()
	var base_sprint := lo.sprint_penalty()
	lo.set_carrier("carrier_heavy")
	lo.set_plate_parts(["chest", "chest", "chest", "chest",
		"abdomen", "abdomen", "back", "back"] as Array[String])
	var heavy_weight := lo.total_weight()
	# 轻量化后 8 块陶瓷板 ≈ 9.6kg + 重背心 3.0kg，阈值 10kg 仍然只有堆满板才过。
	_check("插板计入总重", heavy_weight - base_weight > 10.0,
		"%.1f → %.1f kg" % [base_weight, heavy_weight])
	_check("负重拖慢走路", lo.armor_penalty() < base_walk and lo.armor_penalty() < 1.0,
		"×%.2f" % lo.armor_penalty())
	_check("冲刺掉得更多", lo.sprint_penalty() < lo.armor_penalty(),
		"冲刺 ×%.2f / 走 ×%.2f" % [lo.sprint_penalty(), lo.armor_penalty()])
	_check("冲刺更费体力", lo.stamina_drain_mult() > 1.0,
		"×%.2f" % lo.stamina_drain_mult())
	_check("站定回复变慢", lo.stamina_regen_mult() < 1.0,
		"×%.2f" % lo.stamina_regen_mult())
	_check("冲刺倍率不会低于下限", base_sprint >= lo.sprint_penalty())

	# ---- 4.5 材质特化：耐久上限与磨损速度按材质/等级分开算 ----
	_check("耐久上限按材质分档",
		int(Items.plate_max_hp("ceramic", 3)) == 130
		and int(Items.plate_max_hp("steel", 3)) == 247
		and int(Items.plate_max_hp("pe", 3)) == 91
		and int(Items.plate_max_hp("composite", 3)) == 169,
		"陶%d 钢%d pe%d 复%d" % [
			int(Items.plate_max_hp("ceramic", 3)), int(Items.plate_max_hp("steel", 3)),
			int(Items.plate_max_hp("pe", 3)), int(Items.plate_max_hp("composite", 3))])
	_check("等级越厚耐久越高",
		Items.plate_max_hp("steel", 4) > Items.plate_max_hp("steel", 1))
	lo.set_carrier("carrier_assault")
	lo.set_plate_material("ceramic")
	lo.set_plate_level(3)
	lo.set_plate_parts(["chest"] as Array[String])
	lo.reset_durability()
	var ceramic_start := lo.plate_slot_hp("chest", 0)
	for i in 3:
		lo.register_block("chest", 60.0)
	var ceramic_after := lo.plate_slot_hp("chest", 0)
	lo.set_plate_material("steel")
	lo.reset_durability()
	var steel_start := lo.plate_slot_hp("chest", 0)
	for i in 3:
		lo.register_block("chest", 60.0)
	var steel_after := lo.plate_slot_hp("chest", 0)
	_check("陶瓷掉耐久比钢快",
		ceramic_start - ceramic_after > steel_start - steel_after,
		"陶 %.0f→%.0f 钢 %.0f→%.0f" % [
			ceramic_start, ceramic_after, steel_start, steel_after])
	_check("钢制更耐打", steel_after > ceramic_after,
		"钢 %.0f / 陶 %.0f" % [steel_after, ceramic_after])
	lo.register_block("chest", 60.0)
	_check("换材质按比例折算耐久", lo.plate_slot_hp("chest", 0) < steel_start
		and lo.plate_slot_hp("chest", 0) > 0.0,
		"%.0f / %.0f" % [lo.plate_slot_hp("chest", 0), steel_start])
	lo.set_plate_parts(["chest", "chest"] as Array[String])
	lo.reset_durability()
	_check("新板按型号满耐久",
		is_equal_approx(lo.plate_slot_hp("chest", 0), lo.plate_max_hp())
		and lo.plate_max_hp() == Items.plate_max_hp(lo.plate_material, lo.plate_level),
		"%.0f" % lo.plate_slot_hp("chest", 0))
	lo.set_plate_material("pe")
	lo.set_plate_level(1)
	lo.set_plate_parts(["chest"] as Array[String])
	var light_w := lo.total_weight()
	lo.set_plate_material("steel")
	lo.set_plate_level(1)
	var heavy_w := lo.total_weight()
	_check("材质重量差异留在负重里", heavy_w > light_w + 0.8,
		"pe %.1f → 钢 %.1f kg" % [light_w, heavy_w])

	# ---- 5. 命中部位解析 ----
	var target := Node3D.new()
	target.position = Vector3.ZERO
	add_child(target)
	_check("正面高位算胸", Loadout.resolve_part(Vector3(0.0, 1.25, -0.15), target) == "chest",
		Loadout.resolve_part(Vector3(0.0, 1.25, -0.15), target))
	_check("正面低位算腹", Loadout.resolve_part(Vector3(0.0, 1.00, -0.15), target) == "abdomen",
		Loadout.resolve_part(Vector3(0.0, 1.00, -0.15), target))
	_check("背面算背", Loadout.resolve_part(Vector3(0.0, 1.15, 0.15), target) == "back",
		Loadout.resolve_part(Vector3(0.0, 1.15, 0.15), target))
	_check("左上肩线算左肩",
		Loadout.resolve_part(Vector3(-0.15, 1.38, -0.06), target) == "left_shoulder",
		Loadout.resolve_part(Vector3(-0.15, 1.38, -0.06), target))
	_check("右上肩线算右肩",
		Loadout.resolve_part(Vector3(0.15, 1.38, -0.06), target) == "right_shoulder",
		Loadout.resolve_part(Vector3(0.15, 1.38, -0.06), target))
	_check("侧面算侧板",
		Loadout.resolve_part(Vector3(-0.18, 1.10, 0.0), target) == "left_side",
		Loadout.resolve_part(Vector3(-0.18, 1.10, 0.0), target))

	# ---- 6. 部署费按块计 ----
	lo.set_carrier("carrier_heavy")
	lo.set_plate_parts([] as Array[String])
	var fee_empty := GameState.deployment_cost()
	lo.set_plate_parts(["chest", "chest", "chest", "chest"] as Array[String])
	var fee_four := GameState.deployment_cost()
	var unit := GameState.gear_deploy_fee(Items.plate_price(lo.plate_material, lo.plate_level))
	_check("插板整备费按块累加", fee_four - fee_empty == unit * 4,
		"差 %d，单块 %d" % [fee_four - fee_empty, unit])

	# ---- 7. 存档 / 联机状态往返 ----
	var state := GameState.serialize_player_state()
	lo.set_plate_parts([] as Array[String])
	lo.set_carrier("carrier_none")
	GameState.apply_player_state(state)
	_check("序列化往返保住分部位配置",
		lo.carrier_id == "carrier_heavy" and lo.part_count("chest") == 4,
		"%s 胸%d" % [lo.carrier_id, lo.part_count("chest")])
	_check("序列化往返保住耐久键", lo.plate_durability.has("chest#0"))

	_check("配装预设往返", _preset_round_trip())
	_check("存档往返", _save_round_trip())
	_check("旧存档迁移", _legacy_migration())
	_check("部署台分部位增减接线", _deploy_screen_wiring())

	print("ARMOR: 完成，失败 %d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _carrier_accepts_nothing() -> bool:
	var lo := GameState.player_loadout
	var before := lo.plate_parts.size()
	lo.set_carrier("carrier_none")
	var ok := lo.add_plate("chest") == false and lo.plate_parts.is_empty()
	lo.set_carrier("carrier_heavy")
	return ok and before >= 0


func _fresh_part_live(part: String) -> bool:
	var lo := GameState.player_loadout
	lo.set_plate_parts([part] as Array[String])
	lo.reset_durability()
	return lo.part_live(part)


## 旧存档只有 armor_level / armor_parts / plate_id：迁移后要落成前后两块板，
## 旧部位名 shoulders / groin 折算到胸口 / 腹部，不能直接丢。
func _legacy_migration() -> bool:
	var lo := GameState.player_loadout
	lo.carrier_id = "carrier_none"
	lo.plate_parts.clear()
	lo.plate_durability.clear()
	lo.plate_id = "plate_pe"
	lo.armor_level = 2
	lo.armor_parts.clear()
	for part in ["chest", "shoulders", "groin"]:
		lo.armor_parts.append(String(part))
	GameState.sync_armor_from_legacy()
	return lo.carrier_id != "carrier_none" and lo.part_count("chest") >= 1 \
		and lo.part_count("abdomen") >= 1 and lo.plate_material == "pe"


## 部署台接线：行内 +/- 必须真的改到 GameState，不只是画得好看。
func _deploy_screen_wiring() -> bool:
	var lo := GameState.player_loadout
	lo.set_carrier("carrier_heavy")
	lo.set_plate_parts([] as Array[String])
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	ds.call("_set_tab", "gear")
	ds.call("_set_subtab", "protection")
	ds.call("_on_plate_part_delta", "chest", 1)
	ds.call("_on_plate_part_delta", "chest", 1)
	var ok := lo.part_count("chest") == 2
	ds.call("_on_plate_part_delta", "chest", -1)
	ok = ok and lo.part_count("chest") == 1
	ds.queue_free()
	return ok


## 配装预设：存一套带分部位叠板的配置，改掉再读回来，必须一模一样。
func _preset_round_trip() -> bool:
	var lo := GameState.player_loadout
	lo.set_carrier("carrier_assault")
	lo.set_plate_parts(["chest", "chest", "abdomen", "left_side"] as Array[String])
	GameState.save_loadout_preset({}, "__armor_check__")
	lo.set_carrier("carrier_light")
	lo.set_plate_parts([] as Array[String])
	GameState.load_loadout_preset("__armor_check__")
	var ok := lo.carrier_id == "carrier_assault" \
		and lo.part_count("chest") == 2 and lo.part_count("abdomen") == 1
	GameState.delete_loadout_preset("__armor_check__")
	return ok


## 存档往返：先备份 3 号槽原文，测完写回去，避免弄脏玩家存档。
func _save_round_trip() -> bool:
	var path := "user://save_3.json"
	var backup := ""
	var had := FileAccess.file_exists(path)
	if had:
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			backup = f.get_as_text()
	var lo := GameState.player_loadout
	lo.set_carrier("carrier_assault")
	lo.set_plate_material("pe")
	lo.set_plate_level(3)
	lo.set_plate_parts(["chest", "chest", "back", "right_side"] as Array[String])
	lo.plate_durability[Loadout.plate_slot_key("chest", 0)] = 40.0
	var saved := SaveSystem.save(3)
	lo.set_carrier("carrier_none")
	lo.set_plate_parts([] as Array[String])
	var loaded := SaveSystem.load(3)
	var ok := saved and loaded and lo.carrier_id == "carrier_assault" \
		and lo.part_count("chest") == 2 and lo.part_count("back") == 1 \
		and is_equal_approx(lo.plate_slot_hp("chest", 0), 40.0)
	if had:
		var w := FileAccess.open(path, FileAccess.WRITE)
		if w != null:
			w.store_string(backup)
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(path))
	return ok
