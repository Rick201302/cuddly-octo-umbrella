extends Node

## 冒烟检查：加载主场景，跑几秒，确认导航与 AI 初始化正常。
## 用法: godot --headless --path . res://dev/smoke.tscn

const Recoil := preload("res://scripts/weapons/recoil_model.gd")


var failures := 0

func _ready() -> void:
	# 新关卡出生点就在开放街道上，敌人 2.5 秒内就能开火；
	# 必须在主场景加载前开无敌，否则后续武器测试会对着尸体跑。
	GameState.test_invincible = true
	var packed := load("res://scenes/main.tscn")
	if packed == null:
		push_error("SMOKE: main.tscn 加载失败")
		get_tree().quit(1)
		return

	var main = packed.instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout



	# L 键动作必须在 InputMap 里，暂停菜单才能重绑。
	if not InputMap.has_action("toggle_light"):
		push_error("SMOKE: 缺少 toggle_light 输入动作")
		_fail()
	elif not InputMap.has_action("heal"):
		print("SMOKE: 手电/激光输入动作 OK（heal 已移除）")

	var level = main.get_node_or_null("Level")
	if level == null:
		push_error("SMOKE: 缺少 Level 节点")
		_fail()
	elif level.navigation_mesh == null or level.navigation_mesh.get_polygon_count() == 0:
		push_error("SMOKE: 导航网格为空")
		_fail()
	else:
		print("SMOKE: 导航多边形=%d 顶点=%d 掩体点=%d" % [
			level.navigation_mesh.get_polygon_count(),
			level.navigation_mesh.vertices.size(),
			level.cover_points.size(),
		])
		if level.play_bounds.size.x < 129.0 or level.play_bounds.size.y < 179.0:
			push_error("SMOKE: 地图没有扩到 130×180")
			_fail()
		else:
			print("SMOKE: 地图尺寸 %.0f×%.0f OK" % [
				level.play_bounds.size.x, level.play_bounds.size.y])
		# 刷怪点必须远离合作出生点，避免一落地就贴脸。
		var nearest_spawn := INF
		for p: Vector3 in level.enemy_spawns:
			nearest_spawn = minf(nearest_spawn, p.distance_to(level.player_spawn))
		if nearest_spawn < 44.9:
			push_error("SMOKE: 敌人出生点离玩家太近 (%.1f 米)" % nearest_spawn)
			_fail()
		else:
			print("SMOKE: 敌人出生最近 %.1f 米 OK" % nearest_spawn)

	var squad = main.get_node_or_null("Squad")
	if squad == null:
		push_error("SMOKE: 缺少 Squad 节点")
		_fail()
	else:
		print("SMOKE: 敌人=%d 存活=%d" % [squad.total_count(), squad.alive_count()])
		if squad.total_count() == 0:
			push_error("SMOKE: 没有生成敌人")
			_fail()

		var kinds := {}
		for e in squad.enemies:
			kinds[e.kind] = kinds.get(e.kind, 0) + 1
		print("SMOKE: 兵种=%s" % str(kinds))
		if kinds.size() < 5:
			push_error("SMOKE: 兵种不足 (%d)" % kinds.size())
			_fail()
		if commander_missing(squad):
			push_error("SMOKE: 指挥官缺失或指挥链未激活")
			_fail()

	var player = main.get_node_or_null("Player")
	if player == null:
		push_error("SMOKE: 缺少 Player 节点")
		_fail()
	else:
		print("SMOKE: 玩家位置=%s" % str(player.global_position))
		# 冒烟里玩家会被反复打伤；关掉随机倒地，否则 35% 概率会把血量断言搅成随机失败。
		player.set("downed_disabled", true)
		# 自动登步：从马路走向 0.24 米高的人行道，不按跳跃也必须上去。
		GameState.test_invincible = true
		player.global_position = Vector3(6.2, 0.1, 78.0)
		player.rotation.y = 0.0
		Input.action_press("move_right")
		await get_tree().create_timer(0.55).timeout
		Input.action_release("move_right")
		if player.global_position.y < 0.18:
			push_error("SMOKE: 小台阶无法自动登上 (y=%.2f)" % player.global_position.y)
			_fail()
		else:
			print("SMOKE: 路缘自动登步 OK (y=%.2f)" % player.global_position.y)
		player.global_position = level.player_spawn
		if player.weapon == null or player.weapon.defs.size() != 3:
			push_error("SMOKE: 武器未初始化")
			_fail()
		else:
			print("SMOKE: 武器=%d 当前=%s" % [player.weapon.defs.size(), player.weapon.def.display_name])

	var sfx = get_node_or_null("/root/Sfx")
	if sfx == null:
		push_error("SMOKE: 缺少 Sfx autoload")
		_fail()
	elif sfx._streams.size() < 8:
		push_error("SMOKE: 音效生成不足 (%d)" % sfx._streams.size())
		_fail()
	else:
		print("SMOKE: 合成音效=%d 实录音效组=%d" % [sfx._streams.size(), sfx._real.size()])
		if not sfx._real.has("rifle"):
			push_error("SMOKE: 实录音效未加载")
			_fail()
		if not sfx._real.has("breath_heavy") or not sfx._real.has("whiz"):
			push_error("SMOKE: 真实喘气/子弹掠空音效未加载")
			_fail()
		else:
			print("SMOKE: 真实喘气/子弹掠空音效 OK")

	# PVP 粗部位映射：满甲必须能挡住 weapon_controller 传来的 torso/head。
	var pvp_loadout := Loadout.new()
	pvp_loadout.set_carrier("carrier_assault")
	pvp_loadout.set_plate_material("ceramic")
	pvp_loadout.set_plate_level(4)
	pvp_loadout.set_plate_parts(["chest", "back", "left_side", "right_side"])
	pvp_loadout.set_helmet("helmet_altyn")
	var pvp_armor_ok: bool = pvp_loadout.covers("torso") \
		and pvp_loadout.covers("head") \
		and Loadout.block_chance(pvp_loadout.level_for("torso"), "ammo_9mm_fmj") > 0.8
	if not pvp_armor_ok:
		push_error("SMOKE: PVP 粗部位没有命中插板/头盔")
		_fail()
	else:
		print("SMOKE: PVP 躯干/头部护甲判定 OK")

	# 插板耐久：材质特化 —— 陶瓷连挡几发就碎，钢制同样的命中还能扛。
	var dura_lo := Loadout.new()
	dura_lo.set_carrier("carrier_assault")
	dura_lo.set_plate_material("ceramic")
	dura_lo.set_plate_level(3)
	dura_lo.set_plate_parts(["chest", "back"])
	var steel_lo := Loadout.new()
	steel_lo.set_carrier("carrier_assault")
	steel_lo.set_plate_material("steel")
	steel_lo.set_plate_level(3)
	steel_lo.set_plate_parts(["chest", "back"])
	for i in 8:
		dura_lo.register_block("chest", 60.0)
		steel_lo.register_block("chest", 60.0)
	var dura_ok: bool = not dura_lo.covers("chest") and dura_lo.covers("back") \
		and steel_lo.covers("chest")
	if not dura_ok:
		push_error("SMOKE: 插板材质耐久特化异常 (陶瓷=%.0f 钢=%.0f)" % [
			dura_lo.plate_hp("chest"), steel_lo.plate_hp("chest")])
		_fail()
	else:
		print("SMOKE: 插板材质耐久特化 OK (陶瓷碎 / 钢 %.0f)" % steel_lo.plate_hp("chest"))

	# 分部位插板：同一部位能叠到上限，且只保护自己这个部位。
	var part_lo := Loadout.new()
	part_lo.set_carrier("carrier_heavy")
	part_lo.set_plate_material("ceramic")
	part_lo.set_plate_level(4)
	part_lo.set_plate_parts(["chest", "chest", "chest", "chest", "chest",
		"abdomen", "abdomen", "abdomen"])
	var part_ok: bool = part_lo.part_count("chest") == 4 \
		and part_lo.part_count("abdomen") == 2 \
		and part_lo.covers("chest") and part_lo.covers("abdomen") \
		and not part_lo.covers("back") and not part_lo.covers("left_shoulder")
	if not part_ok:
		push_error("SMOKE: 分部位插板容量/覆盖异常 (胸%d 腹%d 背%s)" % [
			part_lo.part_count("chest"), part_lo.part_count("abdomen"),
			str(part_lo.covers("back"))])
		_fail()
	else:
		print("SMOKE: 分部位插板容量与覆盖 OK (胸 4 / 腹 2)")

	# 分部位叠板：胸 4 块要打 12 次才失效，重量按块数线性增加。
	var stack_lo := Loadout.new()
	stack_lo.set_carrier("carrier_heavy")
	stack_lo.set_plate_material("ceramic")
	stack_lo.set_plate_level(4)
	stack_lo.set_plate_parts([] as Array[String])
	var light_weight := stack_lo.total_weight()
	var walk_light := stack_lo.armor_penalty()
	stack_lo.set_plate_parts(["chest", "chest", "chest", "chest"] as Array[String])
	var hits := 0
	while stack_lo.covers("chest") and hits < 30:
		stack_lo.register_block("chest", 100.0)
		hits += 1
	# 4 块陶瓷板按现重 1.2kg/块正好 4.8kg，阈值放到 4.5kg 就不会因为轻量化调参误报。
	var stack_ok: bool = hits == 12 and stack_lo.total_weight() > light_weight + 4.5 \
		and stack_lo.armor_penalty() < walk_light \
		and stack_lo.sprint_penalty() < stack_lo.armor_penalty()
	if not stack_ok:
		push_error("SMOKE: 叠板耐久/重量异常 (挡弹 %d 次 / 负重 %.1f→%.1f)" % [
			hits, light_weight, stack_lo.total_weight()])
		_fail()
	else:
		print("SMOKE: 叠板耐久与负重 OK (4 块胸板挡 12 发 / %.1fkg)" % stack_lo.total_weight())

	# 面罩：挡脸、挡下 4 发后进入 2 级裂痕。
	var mask_lo := Loadout.new()
	mask_lo.set_helmet("helmet_uhmwpe")
	mask_lo.set_mask("mask_altyn")
	for i in 4:
		mask_lo.register_block("face", 40.0)
	var mask_ok: bool = mask_lo.covers("face") and mask_lo.mask_crack_stage() == 2
	if not mask_ok:
		push_error("SMOKE: 面罩挡弹/裂痕错误 (stage=%d)" % mask_lo.mask_crack_stage())
		_fail()
	else:
		print("SMOKE: 面罩挡弹与 2 级裂痕 OK")

	# 护甲挡弹与弹药类型。
	var block_fmj: float = Loadout.block_chance(2, "fmj")
	var block_ap: float = Loadout.block_chance(2, "ap")
	if absf(block_fmj - 0.5) > 0.01:
		push_error("SMOKE: 2 级甲 vs 普通弹挡弹率错误 (%f)" % block_fmj)
		_fail()
	elif block_ap >= block_fmj:
		push_error("SMOKE: 穿甲弹未降低挡弹率")
		_fail()
	else:
		print("SMOKE: 护甲挡弹 OK (普通 %d%% / 穿甲 %d%%)" % [int(block_fmj * 100), int(block_ap * 100)])

	if Loadout.ammo_damage_mult("hp") <= 1.0:
		push_error("SMOKE: 达姆弹伤害倍率错误")
		_fail()
	else:
		print("SMOKE: 弹药倍率 OK (达姆 %.1fx)" % Loadout.ammo_damage_mult("hp"))

	# 霰弹枪手动逐发：按一次 R 只 +1 发，且装完立即停止。
	# 玩家默认只带主/副/手三把，测试前先把霰弹枪换进副武器槽。
	if player and player.weapon:
		var test_ids: Array[String] = ["ar15", "m4s90", "pistol"]
		player.equip_weapons(test_ids)
		player.weapon.switch_to(1)
		player.weapon.set_loaded_ammo(0)
		player.weapon.start_reload()
		await get_tree().create_timer(0.8).timeout
		if player.weapon.ammo != 1 or player.weapon.reloading:
			push_error("SMOKE: 霰弹枪逐发装填异常 (ammo=%d reloading=%s)" % [
				player.weapon.ammo, str(player.weapon.reloading)
			])
			_fail()
		else:
			print("SMOKE: 霰弹枪逐发装填 OK (按一次 +1 发)")

		# 霰弹枪枪内备弹可以整叠丢出，拾取后补回同型号枪（不占背包弹匣）。
		var shell_before: int = player.weapon.shell_reserve_for(1)
		var shell_drop: Dictionary = player.weapon.drop_shells(1)
		var shell_emptied: bool = player.weapon.shell_reserve_for(1) == 0 \
			and shell_before > 0 and int(shell_drop.get("count", 0)) == shell_before
		var shell_restored: bool = player.weapon.add_shells(shell_drop) \
			and player.weapon.shell_reserve_for(1) == shell_before
		if shell_emptied and shell_restored:
			print("SMOKE: 霰弹备弹丢弃/拾回 OK (%d 发)" % shell_before)
		else:
			push_error("SMOKE: 霰弹备弹丢弃/拾回异常 (before=%d dropped=%d)" % [
				shell_before, int(shell_drop.get("count", 0))])
			_fail()
		player.weapon.switch_to(0)

	# 霰弹枪不能再额外带散装弹药：备弹只由部署台“备弹”挡位决定。
	var deploy_probe := DeployScreen.new()
	deploy_probe._loadout_ids["large1"] = "m4s90"
	deploy_probe._loadout_ids["large2"] = "ar15"
	var shell_loose: int = deploy_probe._loose_cap("large1")
	var rifle_loose: int = deploy_probe._loose_cap("large2")
	deploy_probe.free()
	if shell_loose == 0 and rifle_loose > 0:
		print("SMOKE: 霰弹不额外带散装弹 OK (步枪上限 %d 发)" % rifle_loose)
	else:
		push_error("SMOKE: 霰弹散装弹上限异常 (霰弹=%d 步枪=%d)" % [shell_loose, rifle_loose])
		_fail()

	# 弹匣：换弹是整匣替换并保留旧匣余弹；背包里能把散弹装入/取出弹匣。
	if player and player.weapon and not player.weapon.mags.is_empty():
		var w: WeaponController = player.weapon
		var old_index: int = w.loaded_mag_index
		var old_rounds: int = w.ammo
		w.set_loaded_ammo(maxi(0, old_rounds - 5))
		var swapped: bool = w._best_spare_mag() >= 0
		w.start_reload()
		if w.reloading:
			w._reload_timer = 0.0
			w._finish_reload()
		var swap_ok: bool = swapped and w.loaded_mag_index != old_index \
			and w.ammo > 0 and int(w.mags[old_index]["rounds"]) == maxi(0, old_rounds - 5)

		var test_mag: Dictionary = w.mags[w.loaded_mag_index]
		var ammo_id := String(test_mag["ammo_id"])
		var capacity := int(test_mag["capacity"])
		w.set_loaded_ammo(capacity - 5)
		var loose_before := GameState.item_count(ammo_id)
		GameState.add_item(ammo_id, 5)
		var loaded_rounds: int = w.load_mag_rounds(test_mag)
		var unloaded: int = w.unload_mag_rounds(test_mag)
		var loose_after := GameState.item_count(ammo_id)
		var io_ok: bool = loaded_rounds == 5 and unloaded == capacity \
			and loose_after == loose_before + capacity
		if not swap_ok or not io_ok:
			push_error("SMOKE: 弹匣系统异常 (swap=%s io=%s loaded=%d unloaded=%d loose %d->%d)" % [
				str(swap_ok), str(io_ok), loaded_rounds, unloaded, loose_before, loose_after])
			_fail()
		else:
			print("SMOKE: 弹匣换弹与装卸 OK")

		# 弹匣状态必须能随存档往返：否则读档回滚背包/资金、弹匣却仍是满的，
		# 可以反复退弹刷子弹。
		GameState.set_item_count(ammo_id, 3)
		var loaded_back: int = w.load_mag_rounds(test_mag)
		var snapshot: Dictionary = w.magazine_state()
		var snapshot_rounds: int = w.ammo
		var snapshot_mags: int = w.mags.size()
		w.set_loaded_ammo(0)
		var parsed_state: Variant = JSON.parse_string(JSON.stringify(snapshot))
		var restored := false
		if typeof(parsed_state) == TYPE_DICTIONARY:
			var state: Dictionary = parsed_state
			restored = w.apply_magazine_state(state)
		var roundtrip_ok: bool = restored and loaded_back == 3 \
			and w.ammo == snapshot_rounds and w.mags.size() == snapshot_mags
		if not roundtrip_ok:
			push_error("SMOKE: 弹匣存档往返异常 (restored=%s loaded=%d ammo=%d/%d mags=%d/%d)" % [
				str(restored), loaded_back, w.ammo, snapshot_rounds,
				w.mags.size(), snapshot_mags])
			_fail()
		else:
			print("SMOKE: 弹匣存档往返 OK")

		# SaveSystem 读档时必须把 magazines 真正应用到玩家武器，而不只是写进存档。
		var saved_for_apply: Dictionary = w.magazine_state()
		w.set_loaded_ammo(0)
		SaveSystem._apply({"magazines": saved_for_apply})
		if w.ammo != snapshot_rounds:
			push_error("SMOKE: 读档未恢复弹匣 (ammo=%d 期望 %d)" % [w.ammo, snapshot_rounds])
			_fail()
		else:
			print("SMOKE: 读档恢复弹匣 OK")

		# 部署重发满匣时，退弹留下的散装弹必须清掉，避免满匣之外多一套子弹。
		GameState.add_item(ammo_id, 7)
		GameState.clear_loose_ammo()
		if GameState.item_count(ammo_id) != 0:
			push_error("SMOKE: 散装弹清理失败 (剩余 %d)" % GameState.item_count(ammo_id))
			_fail()
		else:
			print("SMOKE: 部署清理散装弹 OK")

	# 射击模式：自动武器能在连发/单发之间切，再切回连发；按键动作必须已注册。
	if player and player.weapon and player.weapon.def.automatic:
		if not InputMap.has_action("fire_mode"):
			push_error("SMOKE: 缺少 fire_mode 输入动作")
			_fail()
		var rebind_ok := false
		for entry in PauseMenu.REBINDABLE:
			if String(entry[0]) == "fire_mode":
				rebind_ok = true
		if not rebind_ok:
			push_error("SMOKE: 暂停菜单按键设置里缺少射击模式")
			_fail()
		var mode_before: String = player.weapon.fire_mode
		player.weapon.toggle_fire_mode()
		var mode_ok: bool = player.weapon.fire_mode != mode_before \
			and not player.weapon.is_auto_mode()
		player.weapon.toggle_fire_mode()
		mode_ok = mode_ok and player.weapon.fire_mode == mode_before \
			and player.weapon.is_auto_mode()
		if not mode_ok:
			push_error("SMOKE: 射击模式切换异常 (%s -> %s)" % [
				mode_before, player.weapon.fire_mode])
			_fail()
		else:
			print("SMOKE: 射击模式切换 OK")

	# 武器数据：内部 id 仍是 m24，显示名 AW50；12.99mm / 单发 175；MK14 20 发弹匣。
	var aw50 := WeaponDefs.by_id("m24")
	var m14 := WeaponDefs.by_id("dmr")
	if aw50 == null or m14 == null or Items.ammo_def(aw50.ammo_id).is_empty():
		push_error("SMOKE: AW50/MK14 武器或弹种数据缺失")
		_fail()
	else:
		var aw50_damage: float = Items.caliber_damage(aw50.caliber_id) \
			* Loadout.ammo_damage_mult(aw50.ammo_id) * aw50.damage_scale
		var ammo_name := String(Items.ammo_def(aw50.ammo_id).get("name", ""))
		if aw50.display_name != "AW50" or aw50.caliber != "12.99mm" \
				or ammo_name != "12.99标准弹" or aw50.caliber_id != "127x99" \
				or absf(aw50_damage - 175.0) > 0.1 or m14.mag_size != 20 \
				or m14.display_name != "MK14":
			push_error("SMOKE: AW50/MK14 数值错误 (名字=%s 弹=%s %.1f 伤害 / MK14 %d 发)" % [
				aw50.display_name, ammo_name, aw50_damage, m14.mag_size])
			_fail()
		else:
			print("SMOKE: AW50 12.99mm / 175 伤害、12.99标准弹、MK14 20 发 OK")

	# 现实口径基准：5.56 单发 45（裸身两发）、12.99mm 单发 175。
	var caliber_ok: bool = is_equal_approx(Items.caliber_damage("556"), 45.0) \
		and is_equal_approx(Items.caliber_damage("127x99"), 175.0)
	if not caliber_ok:
		push_error("SMOKE: 口径基础伤害错误 (556=%.1f 127x99=%.1f)" % [
			Items.caliber_damage("556"), Items.caliber_damage("127x99")])
		_fail()
	else:
		print("SMOKE: 口径基础伤害 OK (5.56=45 / 12.99=175)")

	# 射速：M4A1 / MP5A3 对齐 800 rpm；M14 改成 400 rpm 连发。
	var ar15 := WeaponDefs.by_id("ar15")
	var smg := WeaponDefs.by_id("smg")
	var rate_ok: bool = ar15 != null and smg != null and m14 != null \
		and is_equal_approx(ar15.fire_interval, 0.075) \
		and is_equal_approx(smg.fire_interval, 0.075) \
		and m14.automatic and is_equal_approx(m14.fire_interval, 0.15)
	if not rate_ok:
		push_error("SMOKE: 射速表错误 (M4A1 %.3f / MP5 %.3f / M14 %.3f auto=%s)" % [
			ar15.fire_interval if ar15 != null else -1.0,
			smg.fire_interval if smg != null else -1.0,
			m14.fire_interval if m14 != null else -1.0,
			str(m14.automatic) if m14 != null else "null"])
		_fail()
	else:
		print("SMOKE: M14 可连发 / 射速表 OK")

	# M14（MK14）数值：价格 6200；后坐由 7.62×51 弹头动量按 5.1kg 枪重推出，
	# 7.62 全威力弹单发抬枪落在 3.0°~4.5° 之间（见 scripts/weapons/recoil_model.gd）。
	var m14_pitch: float = Recoil.pitch_deg(m14, 1.0) if m14 != null else -1.0
	if m14 == null or m14_pitch < 3.0 or m14_pitch > 4.5 or m14.price < 6200:
		push_error("SMOKE: M14 数值错误 (抬枪=%.2f° price=%d)" % [
			m14_pitch, m14.price if m14 != null else -1])
		_fail()
	else:
		print("SMOKE: M14 抬枪 %.2f° / 价格 ¥%d OK" % [m14_pitch, m14.price])

	# FN FAL：7.62×51 战斗步枪，单发 120 / ¥6600 / 20 发弹匣。
	# 4.45kg 比 MK14 轻，同弹同枪管下抬枪角必须更高。
	var fal := WeaponDefs.by_id("fal")
	var fal_pitch: float = Recoil.pitch_deg(fal, 1.0) if fal != null else -1.0
	var fal_ok: bool = fal != null and is_equal_approx(fal.damage, 120.0) \
		and fal_pitch > m14_pitch and fal_pitch < 4.5 and fal.price == 6600 \
		and fal.automatic and fal.mag_size == 20
	if not fal_ok:
		push_error("SMOKE: FN FAL 数值错误 (伤害 %.1f / 抬枪 %.2f° / ¥%d / 弹匣 %d)" % [
			fal.damage if fal != null else -1.0, fal_pitch,
			fal.price if fal != null else -1,
			fal.mag_size if fal != null else -1])
		_fail()
	else:
		print("SMOKE: FN FAL 数值 OK (伤害 %.0f / 抬枪 %.2f° / 20 发 / ¥%d)" % [
			fal.damage, fal_pitch, fal.price])

	# 新枪必须能真正建出模型（Lint 只查语法，不跑 _variant_details）。
	if fal != null:
		var fal_model := WeaponModel.build(fal)
		if fal_model == null or fal_model.get_node_or_null("Muzzle") == null:
			push_error("SMOKE: FN FAL 模型构建失败")
			_fail()
		else:
			fal_model.free()
			print("SMOKE: FN FAL 模型 OK")

	# 弹匣容量：M4A1 标准30 / 快拔20 / 扩容35 / 小弹鼓45 / 弹鼓60；
	# MK14（7.62×51）标准20 / 快拔10 / 扩容25 / 小弹鼓30 / 弹鼓40。
	if player and player.weapon:
		var w: WeaponController = player.weapon
		var m4_def := WeaponDefs.by_id("ar15")
		var saved_ar_mag: String = GameState.get_attachment("ar15", "mag")
		var saved_dmr_mag: String = GameState.get_attachment("dmr", "mag")
		var m4_caps: Array[int] = []
		for aid: String in ["standard", "quick", "extended", "drum_45", "drum_60"]:
			GameState.force_attachment("ar15", "mag", aid)
			m4_caps.append(w._mag_capacity_for(m4_def))
		var dmr_caps: Array[int] = []
		for aid: String in ["standard", "quick", "extended", "drum_45", "drum_60"]:
			GameState.force_attachment("dmr", "mag", aid)
			dmr_caps.append(w._mag_capacity_for(m14))
		GameState.force_attachment("ar15", "mag", saved_ar_mag)
		GameState.force_attachment("dmr", "mag", saved_dmr_mag)
		var mag_ok: bool = m4_caps == [30, 20, 35, 45, 60] \
			and dmr_caps == [20, 10, 25, 30, 40]
		if not mag_ok:
			push_error("SMOKE: 弹匣容量错误 (M4A1 %s MK14 %s)" % [
				str(m4_caps), str(dmr_caps)])
			_fail()
		else:
			print("SMOKE: 弹匣容量 OK (M4A1 30/20/35/45/60, MK14 20/10/25/30/40)")

	# 枪型兼容：霰弹枪不能装任何 mag，m24/svd 不能装扩容与弹鼓，dmr 可以。
	var mag_rule_ok: bool = not Items.attachment_allowed("standard", "m4s90") \
		and not Items.attachment_allowed("extended", "m4s90") \
		and not Items.attachment_allowed("extended", "m24") \
		and not Items.attachment_allowed("drum_45", "m24") \
		and not Items.attachment_allowed("drum_60", "svd") \
		and Items.attachment_allowed("quick", "m24") \
		and Items.attachment_allowed("extended", "dmr") \
		and not Items.attachment_allowed("stock_carbon", "pistol") \
		and not Items.attachment_allowed("grip_ergo", "m4s90") \
		and not Items.attachment_allowed("muzzle_brake", "pistol") \
		and Items.attachment_allowed("muzzle_brake", "m4s90")
	var shotgun_force_ok: bool = not GameState.force_attachment("m4s90", "mag", "extended")
	if not mag_rule_ok or not shotgun_force_ok:
		push_error("SMOKE: 配件枪型兼容错误 (rule=%s force=%s)" % [
			str(mag_rule_ok), str(shotgun_force_ok)])
		_fail()
	else:
		print("SMOKE: 配件枪型兼容 OK (霰弹枪无 mag / 栓动无扩容)")

	# 霰弹枪 8 挡备弹：每挡 = mag_size 7 发（Benelli M4），共 56 发。
	var saved_keys: Array[String] = GameState.deployed_slot_keys.duplicate()
	var saved_slot_ammo: Dictionary = GameState.ammo_per_slot.duplicate(true)
	GameState.deployed_slot_keys.clear()
	GameState.deployed_slot_keys.append("large1")
	GameState.ammo_per_slot["large1"] = {"type": "", "magazines": 8}
	var shotgun_def := WeaponDefs.by_id("m4s90")
	var shotgun_reserve: int = player.weapon._reserve_for_slot(0, shotgun_def)
	GameState.deployed_slot_keys.clear()
	for key: String in saved_keys:
		GameState.deployed_slot_keys.append(key)
	GameState.ammo_per_slot = saved_slot_ammo
	if shotgun_reserve != 56:
		push_error("SMOKE: 霰弹枪备弹错误 (8 挡 = %d 发)" % shotgun_reserve)
		_fail()
	else:
		print("SMOKE: 霰弹枪 8 挡备弹 OK (56 发)")

	# 部署费已取消：实扣 deployment_cost() 恒为 0；weapon_deploy_fee 只作生涯合同计价基准，
	# 与原始分项 _deployment_cost_breakdown_raw().weapons 的差额保持一致。
	var saved_wids: Array[String] = GameState.deployed_weapon_ids.duplicate()
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_weapon_ids.append("ar15")
	var cost_one := GameState.deployment_cost()
	var raw_one := int(GameState._deployment_cost_breakdown_raw().get("weapons", 0))
	GameState.deployed_weapon_ids.append("dmr")
	var cost_two := GameState.deployment_cost()
	var raw_two := int(GameState._deployment_cost_breakdown_raw().get("weapons", 0))
	var fee_diff: int = raw_two - raw_one
	# 期望值直接从当前枪价算，改价格时不需要再回来改测试。
	var ar_fee := GameState.weapon_deploy_fee("ar15")
	var dmr_fee := GameState.weapon_deploy_fee("dmr")
	var dmr_estimate := int(round(float(GameState.weapon_price_of("dmr")) * 0.1))
	var fee_ok: bool = cost_one == 0 and cost_two == 0 and ar_fee == 0 and dmr_fee == 0 \
		and dmr_estimate == fee_diff
	GameState.deployed_weapon_ids.clear()
	for wid: String in saved_wids:
		GameState.deployed_weapon_ids.append(wid)
	if not fee_ok:
		push_error("SMOKE: 部署费口径异常 (实扣 %d/%d, M4A1 估价 %d, M14 估价差额 %d / 显示 %d)" % [
			cost_one, cost_two, ar_fee, fee_diff, dmr_fee])
		_fail()
	else:
		print("SMOKE: 部署费取消 / 生涯估价口径 OK (M4A1 ¥%d / M14 ¥%d)" % [ar_fee, dmr_fee])

	# 枪管：付费枪管必须能买断并装到步枪上。旧版没有购买入口，所有枪都卡在标准枪管。
	# F1 全解锁 / 训练场 / 战役下 armory_active() 会直接判为已拥有，没有"购买扣款"这回事。
	# 冒烟要跑真实购买流程，所以临时关掉，测完在设备购买之后恢复。
	var saved_unlock_all: bool = GameState.unlock_all
	var saved_training_range: bool = GameState.training_range
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.credits = maxi(GameState.credits, 2000)
	var barrel_bought := GameState.buy_item("barrel_long")
	var barrel_ok: bool = barrel_bought \
		and GameState.equip_attachment("ar15", "barrel", "barrel_long")
	GameState.equip_attachment("ar15", "barrel", "barrel_std")
	if not barrel_ok:
		push_error("SMOKE: 枪管配件无法购买/装备")
		_fail()
	else:
		print("SMOKE: 枪管配件购买与装备 OK")

	# GOAP：有掩体时应该先 seek_cover 再 attack，而不是无掩体直射。
	var world := {
		"has_target": true, "target_in_range": true,
		"has_cover": true, "in_cover": false, "target_memory": true,
	}
	var plan := GoapPlanner.plan(world, {"target_dead": true}, [
		GoapAction.new("seek_cover", {"has_cover": true}, {"in_cover": true}, 1.0),
		GoapAction.new("attack", {"has_target": true, "target_in_range": true, "in_cover": true}, {"target_dead": true}, 1.0),
		GoapAction.new("attack_open", {"has_target": true, "target_in_range": true}, {"target_dead": true}, 3.0),
	])
	if plan.size() != 2 or plan[0].name != "seek_cover" or plan[1].name != "attack":
		push_error("SMOKE: GOAP 规划结果错误")
		_fail()
	else:
		print("SMOKE: GOAP 规划 OK (%s -> %s)" % [plan[0].name, plan[1].name])

	# 部位伤害：头部 2.5 倍，腿部累计会触发减速。
	if squad and squad.enemies.size() > 0:
		var probe = squad.enemies[0]
		var hp_before: float = probe.health
		probe.take_hit(10.0, "head")
		if absf((hp_before - probe.health) - 25.0) > 0.1:
			push_error("SMOKE: 头部伤害倍率错误")
			_fail()
		else:
			print("SMOKE: 部位伤害 OK (头部 %.0f)" % (hp_before - probe.health))

		# 腿部命中扣掣肢血（换掉旧的 leg_damage 累加字段）
		probe.limb_leg = probe.LIMB_MAX
		probe.take_hit(10.0, "legs")
		if probe.limb_leg >= probe.LIMB_MAX:
			push_error("SMOKE: 腿部伤害未扣掣肢血")
			_fail()
		else:
			print("SMOKE: 腿部伤害扣掣肢血 OK (%.1f)" % probe.limb_leg)
		probe.limb_leg = probe.LIMB_MAX

	# 医疗：先走进度条，条走完才止血；包扎本身不补血。
	if player:
		var blood_before_heal: float = player.blood
		player.healing = false
		player.blood = 4000.0
		player.bleeding = true
		player.bleed_tier = 1
		player.bleed_rate = 1.0
		GameState.add_item("bandage", 1)
		var blood_hurt: float = player.blood
		var started: bool = player.auto_heal()
		var delayed_ok: bool = started and player.healing and is_equal_approx(player.blood, blood_hurt)
		player._update_healing(10.0)
		if not delayed_ok or not is_equal_approx(player.blood, blood_hurt) or player.bleeding:
			push_error("SMOKE: 医疗条/结算异常 (started=%s blood %.0f -> %.0f 流血=%s)" % [
				str(started), blood_hurt, player.blood, str(player.bleeding)])
			_fail()
		else:
			print("SMOKE: 医疗走条后止血 OK (blood %.0f 不变)" % blood_hurt)

		# 受击打断：刚开条就挨枪，条必须断、药效不能结算。
		player.healing = false
		player.blood = 4000.0
		player.bleeding = true
		player.bleed_tier = 1
		player.bleed_rate = 1.0
		GameState.add_item("bandage", 1)
		var started_hit: bool = player.use_medical("bandage")
		var blood_before_hit: float = player.blood
		GameState.test_invincible = false
		player.take_damage(1.0)
		GameState.test_invincible = true
		var interrupted_ok: bool = started_hit and not player.healing \
			and player.blood < blood_before_hit
		player.interrupt_healing()
		if not interrupted_ok:
			push_error("SMOKE: 受击没有打断治疗")
			_fail()
		else:
			print("SMOKE: 受击打断治疗 OK")
		player.blood = blood_before_heal

	# 医疗现在只能走 TAB 背包：H 菜单必须移除，背包点击必须能用药。
	if main.get_node_or_null("MedicalMenu") != null:
		push_error("SMOKE: H 医疗菜单仍然存在")
		_fail()
	else:
		print("SMOKE: H 医疗菜单已移除 OK")
	if player:
		# 背包不再暂停游戏：打开后 SceneTree.paused 必须保持 false。
		InventoryUI.open()
		var inventory_paused := get_tree().paused
		InventoryUI.close()
		if inventory_paused:
			push_error("SMOKE: 打开背包仍然暂停游戏")
			_fail()
		else:
			print("SMOKE: 背包打开不暂停 OK")

		player.healing = false
		player.blood = 4000.0
		player.bleeding = true
		player.bleed_tier = 1
		player.bleed_rate = 1.0
		GameState.add_item("bandage", 1)
		InventoryUI._use_consumable("bandage")
		var delayed_heal_ok: bool = player.healing and is_equal_approx(player.blood, 4000.0)
		if not delayed_heal_ok:
			push_error("SMOKE: 背包点击医疗物品没有开条或提前结算")
			_fail()
		else:
			print("SMOKE: 背包点击医疗物品 OK")
		player.interrupt_healing()
		player.blood = player.MAX_BLOOD

		# 医疗库存只在读条完成时扣除：开始时和打断后都保留，走完才扣 1 个。
		player.healing = false
		player._pending_medical = {}
		player._pending_medical_id = ""
		player.bleeding = true
		player.bleed_tier = 1
		player.bleed_rate = 1.0
		GameState.set_item_count("bandage", 1)
		var med_started: bool = player.use_medical("bandage")
		var med_after_start: int = GameState.item_count("bandage")
		player.interrupt_healing("已取消治疗")
		var med_after_interrupt: int = GameState.item_count("bandage")
		var med_restarted: bool = player.use_medical("bandage")
		player._finish_medical()
		var med_after_finish: int = GameState.item_count("bandage")
		var med_stock_ok: bool = med_started and med_after_start == 1 \
			and med_after_interrupt == 1 and med_restarted and med_after_finish == 0
		if not med_stock_ok:
			push_error("SMOKE: 医疗库存扣除时机错误 (start=%s 开始后=%d 打断后=%d 完成=%d)" % [
				str(med_started), med_after_start, med_after_interrupt, med_after_finish])
			_fail()
		else:
			print("SMOKE: 医疗品打断保留 / 完成扣除 OK")
	GameState.deployed_medical["medkit"] = 0
	var cost_no_med := int(GameState._deployment_cost_breakdown_raw().get("medical", 0))
	GameState.deployed_medical["medkit"] = 2
	var cost_with_med := int(GameState._deployment_cost_breakdown_raw().get("medical", 0))
	var med_unit := GameState.medical_price_of("medkit")
	if med_unit <= 0 or cost_with_med - cost_no_med != med_unit * 2 \
			or GameState.deployment_cost() != 0:
		push_error("SMOKE: 医疗物资生涯估价异常 (unit=%d diff=%d 实扣=%d)" % [
			med_unit, cost_with_med - cost_no_med, GameState.deployment_cost()])
		_fail()
	else:
		print("SMOKE: 医疗物资生涯估价 OK (急救包 ¥%d/个，部署不实扣)" % med_unit)

	# 止血粉：能全止，但读条比绷带长；绷带只压住一部分失血。
	var hemo := Items.consumable("hemostatic")
	var bandage := Items.consumable("bandage")
	var hemo_ok: bool = not hemo.is_empty() and bool(hemo.get("stop_bleed", false)) \
		and float(hemo.get("bleed_stop_ratio", 0.0)) >= 1.0 \
		and float(hemo.get("use_time", 0.0)) > float(bandage.get("use_time", 0.0)) \
		and float(bandage.get("bleed_stop_ratio", 1.0)) < 1.0
	if not hemo_ok:
		push_error("SMOKE: 止血粉/绷带数据错误")
		_fail()
	else:
		print("SMOKE: 止血粉 OK (%.1f 秒全止 / 绷带部分止血)" % float(hemo.get("use_time", 0.0)))

	# 失血速率：每秒 1 点；直接调用结算函数，不受物理帧率影响。
	if player:
		player.blood = player.MAX_BLOOD
		player.bleeding = true
		player.bleed_tier = 1
		player.bleed_rate = 1.0
		player._update_bleeding(1.0)
		# 渗血一档：每秒 14cc。
		var bleed_ok := is_equal_approx(player.MAX_BLOOD - player.blood,
			float(player.BLEED_RATE_BY_TIER[1]))
		player.bleeding = false
		player.bleed_tier = 0
		player.blood = player.MAX_BLOOD
		if not bleed_ok:
			push_error("SMOKE: 失血没有按血容量结算 (blood=%.0f)" % player.blood)
			_fail()
		else:
			print("SMOKE: 分级失血 OK (渗血 %.0f cc/秒)" % player.BLEED_RATE_BY_TIER[1])

	# 肾上腺素：1.5 秒使用时间、15 秒加速、期间不掉体力、结束时体力清零。
	if player:
		player.healing = false
		player.adrenaline = 0.0
		player.stamina = 60.0
		GameState.add_item("adrenaline", 1)
		var adr_used: bool = player.use_medical("adrenaline")
		var adr_use_time: float = player._healing_total
		# 和别的医疗品一样：条走完才进入 15 秒药效。
		player._update_healing(10.0)
		var adr_remain: float = player.adrenaline
		var adr_ok: bool = adr_used and adr_remain >= 14.9 \
			and absf(adr_use_time - 1.5) < 0.01
		player.healing = false
		player.stamina = 60.0
		player.drain_stamina(20.0)
		var adr_free_ok: bool = is_equal_approx(player.stamina, 60.0)
		player.adrenaline = 0.05
		player._update_adrenaline(0.1)
		var adr_crash_ok: bool = player.adrenaline <= 0.0 and player.stamina <= 0.0
		player.adrenaline = 0.0
		player.stamina = 100.0
		player._stamina_delay = 0.0
		if not adr_ok or not adr_free_ok or not adr_crash_ok:
			push_error("SMOKE: 肾上腺素异常 (used=%s remain=%.1f free=%s crash=%s)" % [
				str(adr_used), adr_remain, str(adr_free_ok), str(adr_crash_ok)])
			_fail()
		else:
			print("SMOKE: 肾上腺素 OK (15 秒加速 / 免体力 / 结束清空)")

	# 压制：玩家被火力覆盖后累积、停火后衰减；敌人被压制会先脱离火线。
	if player:
		player.suppression = 0.0
		player.add_suppression(60.0, player.global_position + Vector3(8, 0, 0))
		var press_ok: bool = player.suppression >= 59.0 \
			and player.suppression_ratio() > 0.5 \
			and player.suppression_source() != Vector3.ZERO
		player._suppression_delay = 0.0
		player._update_suppression(1.0)
		var decay_ok: bool = player.suppression < 45.0
		player.suppression = 0.0
		if not press_ok or not decay_ok:
			push_error("SMOKE: 玩家压制累积/衰减异常")
			_fail()
		else:
			print("SMOKE: 玩家压制 OK")

	if squad and not squad.enemies.is_empty():
		var press_probe = null
		for e in squad.enemies:
			if not e.is_dead():
				press_probe = e
				break
		if press_probe != null:
			press_probe.suppression = 0.0
			press_probe._suppress_retreat = 0.0
			press_probe.add_suppression(70.0,
				player.global_position if player != null else Vector3.ZERO)
			var ai_press_ok: bool = press_probe.suppression >= 69.0 \
				and press_probe._suppress_retreat > 0.0
			var under_fire_ok: bool = squad.squad_under_fire(1.0)
			var captured_suppress: float = press_probe.suppression
			var captured_retreat: float = press_probe._suppress_retreat
			# 立刻复位：后续换弹/上楼测试不应该继承这次强制撤退。
			press_probe._suppress_retreat = 0.0
			press_probe.suppression = 0.0
			squad._suppress_report_time = -1000.0
			if not ai_press_ok or not under_fire_ok:
				push_error("SMOKE: AI 压制没有触发撤退 (suppress=%.0f retreat=%.2f)" % [
					captured_suppress, captured_retreat])
				_fail()
			else:
				print("SMOKE: AI 压制撤退 OK")

	# 体力：轻装走路缓慢回复；负重超过 6kg 走路持续掉；冲刺消耗；站定快速回复。
	if player:
		var walk_drain := GameState.player_loadout.walk_drain_per_sec()
		player.stamina = 60.0
		player.velocity = Vector3(0, 0, 4.0)
		player._stamina_delay = 0.0
		var stamina_before: float = player.stamina
		player._update_stamina(1.0, false)
		if walk_drain > 0.0:
			# 背着重装备走路：每秒按 Loadout.walk_drain_per_sec() 掉体力。
			var walk_expect: float = stamina_before - walk_drain
			if not is_equal_approx(player.stamina, walk_expect):
				push_error("SMOKE: 负重走路应当按 %.2f/秒 掉体力 (%.1f -> %.1f)" % [
					walk_drain, stamina_before, player.stamina])
				_fail()
			else:
				print("SMOKE: 负重走路消耗体力 OK (%.1f -> %.1f, %.2f/秒)" % [
					stamina_before, player.stamina, walk_drain])
		elif player.stamina <= stamina_before:
			push_error("SMOKE: 轻装走路应当缓慢回体力 (%.1f -> %.1f)" % [
				stamina_before, player.stamina])
			_fail()
		else:
			print("SMOKE: 轻装走路边转移边回体力 OK (%.1f -> %.1f)" % [
				stamina_before, player.stamina])
		player.stamina = 60.0
		player._update_stamina(1.0, true)
		if player.stamina >= 59.0:
			push_error("SMOKE: 冲刺没有消耗体力 (%.1f)" % player.stamina)
			_fail()
		else:
			print("SMOKE: 冲刺消耗体力 OK (60.0 -> %.1f)" % player.stamina)
		player.stamina = 5.0
		player._update_stamina(1.0, true)
		if player.stamina > 0.0:
			push_error("SMOKE: 冲刺没有一路消耗到 0 (%.1f)" % player.stamina)
			_fail()
		else:
			print("SMOKE: 冲刺可消耗到 0 OK")
		player.velocity = Vector3.ZERO
		player.stamina = 60.0
		player._stamina_delay = 0.0
		player._update_stamina(1.0, false)
		if player.stamina <= 60.0:
			push_error("SMOKE: 站定没有回复体力")
			_fail()
		else:
			print("SMOKE: 站定回复体力 OK (60.0 -> %.1f)" % player.stamina)

	# 烟幕：注册一团烟，视线必须被遮断，浓度必须拉满。
	SmokeField.register(Vector3(0, 0.1, 0), 5.0, 10.0)
	var smoke_blocked := SmokeField.blocks_segment(Vector3(-4, 1.5, 0), Vector3(4, 1.2, 0))
	var smoke_density := SmokeField.density_at(Vector3(0, 0.1, 0))
	if not smoke_blocked or smoke_density < 0.9:
		push_error("SMOKE: 烟幕判定异常 (blocked=%s density=%.2f)" % [
			str(smoke_blocked), smoke_density])
		_fail()
	else:
		print("SMOKE: 烟幕遮断 OK (density=%.2f)" % smoke_density)

	# 经济：部署必须真的扣钱。旧版只算护甲，不选护甲时花费为 0。
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_weapon_ids.append("ar15")
	GameState.deployed_slot_keys.clear()
	GameState.deployed_slot_keys.append("large1")
	# 部署费已取消：charge_deployment 只收保费（没选保险时实收 0）。
	var deploy_cost := GameState.deployment_cost()
	var total_due := GameState.deploy_total_cost()
	# 兜底补钱：前面的自动部署已经扣过一次，余额可能不够再扣一笔。
	GameState.credits = maxi(GameState.credits, total_due + 1000)
	var credits_before := GameState.credits
	var paid := GameState.charge_deployment()
	if deploy_cost != 0 or total_due != GameState.insurance_premium() \
			or not paid or GameState.credits != credits_before - total_due:
		push_error("SMOKE: 部署扣费异常 (整备=%d 应付=%d before=%d after=%d)" % [
			deploy_cost, total_due, credits_before, GameState.credits])
		_fail()
	else:
		print("SMOKE: 部署不扣整备费 OK (本次应付 %d)" % total_due)

	# 资金不足时必须拦截部署，不能先应用装备再扣费失败。
	# 部署费取消后普通部署应付为 0，这里临时挂一笔押金制造正费用，验证拦截链路仍然有效。
	var deploy_screen = main.get_node_or_null("DeployScreen")
	if deploy_screen != null and player != null:
		var credits_saved: int = GameState.credits
		var weapons_saved: Array[String] = GameState.deployed_weapon_ids.duplicate()
		var slots_saved: Array[String] = GameState.deployed_slot_keys.duplicate()
		var loadout_saved: Array[String] = player.loadout_ids.duplicate()
		var inventory_saved: Dictionary = GameState.inventory.duplicate(true)
		var deposit_saved: int = GameState.career_deposit
		GameState.career_deposit = 500
		GameState.credits = 100
		var blocked := not bool(deploy_screen._deploy())
		var unchanged: bool = GameState.credits == 100 \
			and player.loadout_ids == loadout_saved \
			and GameState.inventory == inventory_saved
		GameState.career_deposit = deposit_saved
		GameState.credits = credits_saved
		GameState.deployed_weapon_ids = weapons_saved
		GameState.deployed_slot_keys = slots_saved
		deploy_screen._update_credits()
		if not blocked or not unchanged:
			push_error("SMOKE: 资金不足仍能部署 (blocked=%s unchanged=%s)" % [
				str(blocked), str(unchanged)])
			_fail()
		else:
			print("SMOKE: 资金不足无法部署 OK")

	# 闪光：致盲期间 AI 必须看不见玩家。
	if squad and not squad.enemies.is_empty():
		var flash_probe = squad.enemies[0]
		flash_probe.blind(3.0)
		var blind_ok: bool = flash_probe.blinded > 0.0 and not flash_probe._check_sight()
		flash_probe.blinded = 0.0
		if not blind_ok:
			push_error("SMOKE: 闪光致盲没有生效")
			_fail()
		else:
			print("SMOKE: 闪光致盲 OK")

	# 手雷规避：破片雷落到脚边，AI 必须立刻进入躲避状态。
	if squad and not squad.enemies.is_empty():
		var dodger = null
		for e in squad.enemies:
			if not e.is_dead():
				dodger = e
				break
		if dodger != null:
			var test_grenade := Grenade.new()
			test_grenade.kind = "frag"
			test_grenade.fuse = 6.0
			main.add_child(test_grenade)
			test_grenade.global_position = dodger.global_position + Vector3(2, 0.6, 0)
			var hazard_ok: bool = test_grenade.is_hazard()
			await get_tree().create_timer(0.5).timeout
			var flee_ok: bool = dodger._grenade_flee_timer > 0.0
			test_grenade.queue_free()
			if not hazard_ok or not flee_ok:
				push_error("SMOKE: AI 没有对手雷反应 (hazard=%s flee=%s)" % [
					str(hazard_ok), str(flee_ok)])
				_fail()
			else:
				print("SMOKE: AI 手雷规避 OK")

	# AI 反应：中弹（哪怕被护甲挡下、0 伤害）必须立刻脱离巡逻。
	if squad and not squad.enemies.is_empty():
		var react = squad.enemies[0]
		react.state = 0
		react.take_hit(0.0, "chest")
		if react.state == 0:
			push_error("SMOKE: 中弹后仍停留在巡逻状态")
			_fail()
		else:
			print("SMOKE: 中弹即脱离巡逻 OK (state=%d)" % react.state)

	# 人机弹药：打空弹匣要进入换弹，换完必须补满；同时给换弹的人指派掩护。
	# 必须在指挥官还活着的时候测 —— 指挥链断了没有人组织掩护。
	if squad and squad.enemies.size() >= 2:
		var gunner = null
		var buddy = null
		for e in squad.enemies:
			if e.is_dead():
				continue
			if gunner == null:
				gunner = e
			elif buddy == null:
				buddy = e
		if gunner != null and buddy != null:
			buddy.global_position = gunner.global_position + Vector3(1.5, 0, 0)
			gunner.ammo = 0
			gunner.start_reload()
			var reload_ok: bool = gunner.reloading
			var support_ok: bool = squad.get_order_for(buddy) == Squad.Order.SUPPRESS
			await get_tree().create_timer(gunner._reload_duration + 0.4).timeout
			if not reload_ok:
				push_error("SMOKE: 人机打空弹匣没有换弹")
				_fail()
			elif gunner.ammo <= 0:
				push_error("SMOKE: 人机换弹后弹匣仍为空")
				_fail()
			elif not support_ok:
				push_error("SMOKE: 换弹时没有队友被指派掩护")
				_fail()
			else:
				print("SMOKE: 人机换弹与掩护 OK (弹匣 %d)" % gunner.ammo)

	# 设备购买：买热成像要扣钱并写进已拥有列表。
	# 测试文件可能上次已经买过，先复位，保证每次都走一遍购买流程。
	GameState.owned_devices["thermal"] = false
	# 设备现在也要过升级树：先点亮 dev_thermal 节点，否则买不了。
	if not GameState.profile.has("dev_thermal"):
		GameState.profile.unlocked.append("dev_thermal")
	GameState.credits = maxi(GameState.credits, 20000)
	var credits_before_device := GameState.credits
	var bought := GameState.buy_device("thermal")
	# has_thermal() 现在表示"本局佩戴的是热成像"，购买只算解锁，要单独校验 device_owned。
	if not bought or not GameState.device_owned("thermal") \
			or GameState.credits != credits_before_device - GameState.device_price("thermal"):
		push_error("SMOKE: 热成像购买失败 (owned=%s credits=%d)" % [
			str(GameState.device_owned("thermal")), GameState.credits])
		_fail()
	else:
		print("SMOKE: 设备购买 OK (热成像 ¥%d)" % GameState.device_price("thermal"))
	GameState.unlock_all = saved_unlock_all
	GameState.training_range = saved_training_range

	# 配装预设：改一个不同的枪，读取后必须回到保存时的选择。
	var preset_weapons := {"large1": "akm", "large2": "m24", "sidearm": "glock"}
	if not GameState.save_loadout_preset(preset_weapons):
		push_error("SMOKE: 配装保存失败")
		_fail()
	else:
		var loaded := GameState.load_loadout_preset()
		if String(loaded.get("large1", "")) != "akm" \
				or String(loaded.get("large2", "")) != "m24":
			push_error("SMOKE: 配装读取结果错误")
			_fail()
		else:
			print("SMOKE: 配装保存读取 OK")

	# 多套命名配装：两套同时存在、按名字读取、删除只影响指定那套。
	var named_a := GameState.save_loadout_preset(
		{"large1": "ar15", "large2": "smg", "sidearm": "pistol"}, "冒烟甲")
	var named_b := GameState.save_loadout_preset(
		{"large1": "ak74", "large2": "svd", "sidearm": "m1911"}, "冒烟乙")
	var names := GameState.list_loadout_presets()
	var named_loaded := GameState.load_loadout_preset("冒烟乙")
	var named_ok: bool = named_a and named_b \
		and "冒烟甲" in names and "冒烟乙" in names \
		and String(named_loaded.get("large1", "")) == "ak74" \
		and GameState.delete_loadout_preset("冒烟乙") \
		and not ("冒烟乙" in GameState.list_loadout_presets()) \
		and "冒烟甲" in GameState.list_loadout_presets()
	GameState.delete_loadout_preset("冒烟甲")
	if not named_ok:
		push_error("SMOKE: 多套命名配装保存/读取/删除失败")
		_fail()
	else:
		print("SMOKE: 多套命名配装 OK")

	# 调试图层：旧版是 TestMode 面板（能刷靶子），现在换成了 ~ 调试终端，
	# 没有靶子生成入口。这里只验"有调试图层"，不再把缺靶子当成失败。
	var test_mode = main.get_node_or_null("TestMode")
	var debug_console = main.get_node_or_null("DebugConsole")
	if test_mode == null and debug_console == null:
		push_error("SMOKE: 缺少调试图层")
		_fail()
	elif test_mode == null:
		print("SMOKE: 调试图层 OK (调试终端，无靶子生成)")
	else:
		test_mode._spawn_dummies()
		await get_tree().process_frame
		var dummies := get_tree().get_nodes_in_group("target_dummies").size()
		if dummies != 5:
			push_error("SMOKE: 靶子生成数量错误 (%d)" % dummies)
			_fail()
		else:
			print("SMOKE: 测试模式 OK (靶子 %d)" % dummies)

	var pause_menu = main.get_node_or_null("PauseMenu")
	if pause_menu == null:
		push_error("SMOKE: 缺少暂停菜单")
		_fail()
	else:
		print("SMOKE: 暂停菜单 OK")

	# 手雷投掷：数量要减少，场景里要出现 Grenade。
	if player:
		# 开局不再白送投掷物，这里按测试需要补给一枚。
		GameState.add_item("grenade", 3)
		player.grenades = GameState.item_count("grenade")
		var grenades_before: int = player.grenades
		player._throw_grenade()
		await get_tree().process_frame
		var found_grenade := false
		for node in main.get_children():
			if node is Grenade:
				found_grenade = true
				break
		if player.grenades != grenades_before - 1 or not found_grenade:
			push_error("SMOKE: 手雷投掷失败")
			_fail()
		else:
			print("SMOKE: 手雷投掷 OK")

	# 碰炸雷：必须能投出，HUD 必须显示当前投掷物。
	if player:
		player.throw_slot = Player.THROW_IDS.find("impact")
		GameState.add_item("impact", 1)
		# 上一颗雷的投掷冷却还在，测试里直接清零，避免等 1 秒。
		player._grenade_cooldown = 0.0
		player._throw_grenade()
		await get_tree().create_timer(0.1).timeout
		var impact_found := false
		for node in main.get_children():
			if node is Grenade and node.kind == "impact":
				impact_found = true
				node.queue_free()
		var hud = main.get_node_or_null("HUD")
		var hud_ok: bool = hud != null and "碰炸" in hud._throwable_label.text
		if not impact_found or not hud_ok:
			push_error("SMOKE: 碰炸雷投掷或 HUD 显示异常 (spawn=%s hud=%s)" % [
				str(impact_found), str(hud_ok)])
			_fail()
		else:
			print("SMOKE: 碰炸雷与投掷物显示 OK")
		player.throw_slot = 0

		# 碰炸引信：接触回调必须起爆，且碰撞监测已开启。
		var trigger := Grenade.new()
		trigger.kind = "impact"
		trigger.fuse = 30.0
		trigger.damage = 0.0
		main.add_child(trigger)
		trigger.global_position = Vector3(0, 100, 0)
		trigger._arm_timer = 0.0
		trigger._on_body_entered(null)
		var trigger_ok: bool = trigger.contact_monitor and trigger._exploded
		if not trigger_ok:
			push_error("SMOKE: 碰炸引信没有起爆")
			_fail()
		else:
			print("SMOKE: 碰炸引信 OK")

	# 视角输入必须响应：ADS 时鼠标不能失灵。
	if player:
		var before: float = player.rotation.y
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(100, 0)
		player._input(motion)
		var after: float = player.rotation.y
		if absf(after - before) < 0.001:
			push_error("SMOKE: 鼠标视角无响应")
			_fail()
		else:
			print("SMOKE: 鼠标视角 OK (%.4f)" % (after - before))

	# 再跑 2 秒，让 AI 跑过感知/寻路循环。
	await get_tree().create_timer(2.0).timeout
	if squad and squad.total_count() > 0:
		var moved := 0
		for e in squad.enemies:
			if e.global_position.distance_to(Vector3.ZERO) > 1.0:
				moved += 1
		print("SMOKE: 有位置的敌人=%d" % moved)

	# 指挥命令：指挥官应按距离分配压制/侧翼/推进职责。
	if squad and squad.commander:
		squad.assign_orders()
		var has_suppress := false
		var has_flank_or_advance := false
		var ordered := 0
		for e in squad.enemies:
			if e.is_dead():
				continue
			var order: int = squad.get_order_for(e)
			if order != Squad.Order.NONE:
				ordered += 1
			if order == Squad.Order.SUPPRESS:
				has_suppress = true
			if order == Squad.Order.FLANK or order == Squad.Order.ADVANCE:
				has_flank_or_advance = true
		if not has_suppress or not has_flank_or_advance or ordered == 0:
			push_error("SMOKE: 指挥官职责分配异常")
			_fail()
		else:
			print("SMOKE: 指挥命令 OK (%d 人)" % ordered)

	if player and player.weapon and player.weapon.hand == null:
		push_error("SMOKE: 换弹手部模型缺失")
		_fail()

	# 指挥链测试：击杀指挥官后必须停止共享并各自为战。
	if squad and squad.commander:
		squad.broadcast_order(Vector3(10, 0, 10))
		squad.commander.take_damage(9999.0)
		await get_tree().process_frame
		if squad.is_leader_alive():
			push_error("SMOKE: 指挥官死亡后指挥链未断开")
			_fail()
		elif not squad.get_order().is_empty() or not squad.get_shared_contact().is_empty():
			push_error("SMOKE: 指挥链断开后仍在共享情报")
			_fail()
		else:
			print("SMOKE: 指挥链断开 OK")

	# 诊断：指挥官死后，把玩家放到存活敌人面前，检查感知和 GOAP 动作。
	if squad and player:
		var probe = null
		for e in squad.enemies:
			if not e.is_dead() and not e.is_commander:
				probe = e
				break
		if probe:
			player.global_position = probe.global_position + Vector3(0, 0, -8)
			probe.rotation.y = 0.0
			await get_tree().create_timer(0.8).timeout
			print("SMOKE: 战后敌人 see=%s action=%s state=%d" % [
				str(probe.can_see_player), probe._goap_action, probe.state
			])
			if probe._goap_action == "patrol":
				push_error("SMOKE: 指挥官死后敌人不攻击")
				_fail()
			else:
				print("SMOKE: 战后敌人仍可交战 OK (action=%s)" % probe._goap_action)

	# AI 上楼：玩家站在二层，把一名敌人放到梯口，几秒内必须跟上来。
	# 指挥官这时已经被击杀，不会再有战术指令把人改成 HOLD。
	if level and player and squad:
		# 前面的战斗可能已经打掉玩家不少血：先把玩家恢复并开无敌，
		# 否则玩家阵亡时 _stair_climb_target 直接返回空，测试会误判成 AI 上不了楼。
		GameState.test_invincible = true
		player.blood = player.MAX_BLOOD
		player.call("_reset_parts")
		var climber = null
		for e in squad.enemies:
			if not e.is_dead():
				climber = e
				break
		if climber != null:
			# 随机地图上不是每栋楼的梯口都好走，最多试八栋，只要有一栋能上去就通过。
			# 只挑导航真的连通二层的楼梯：否则地图随机到断开坡道时会误报 AI 问题。
			var nav_map: RID = level.get_world_3d().navigation_map
			var climbed_ai := false
			var tries := 0
			for b in level.buildings:
				if tries >= 8 or climbed_ai:
					break
				var stair_pos: Vector3 = b.get("stair", Vector3.ZERO)
				var landing: Vector3 = b.get("stair_top", Vector3.ZERO)
				if stair_pos == Vector3.ZERO or landing == Vector3.ZERO:
					continue
				var goal := landing + Vector3(0, 3.2, 0)
				var nav_path := NavigationServer3D.map_get_path(
					nav_map, stair_pos + Vector3(0, 0.2, 0), goal, true)
				if nav_path.size() <= 1 or nav_path[nav_path.size() - 1].distance_to(goal) >= 2.5:
					continue
				tries += 1
				# 玩家放在楼体中心的正上方，而不是楼梯顶落点：少数楼栋的 stair_top
				# 正好压在楼体外沿，_nearest_building 会认不到"玩家在这栋楼里"，
				# AI 就不会触发上楼，测试会随机误报。
				var b_center: Vector3 = b["center"]
				player.global_position = Vector3(b_center.x, 3.7, b_center.z)
				# 放在梯口朝屋内 1.5 米处，避免直接生成在坡道碰撞体里被卡住。
				var inward := Vector3(b["center"].x, 0.2, b["center"].z) - stair_pos
				inward.y = 0.0
				if inward.length() < 0.1:
					inward = Vector3(1, 0, 0)
				climber.global_position = stair_pos + inward.normalized() * 1.5 + Vector3(0, 0.2, 0)
				climber.velocity = Vector3.ZERO
				# 清掉前面战斗测试留下的压制/致盲/躲雷状态，单独验证上楼。
				climber.suppression = 0.0
				climber._suppress_retreat = 0.0
				climber.blinded = 0.0
				climber._grenade_flee_timer = 0.0
				climber.last_seen_pos = player.global_position
				climber.last_seen_time = Time.get_ticks_msec() / 1000.0
				climber.state = 1
				# 采样高度轨迹：要分清是“在坡上匀速推进”还是“顶到楼板后原地打转”。
				var trace: Array[String] = []
				for _tick in 5:
					await get_tree().create_timer(1.0).timeout
					var climb_now: Dictionary = climber._stair_climb_target()
					trace.append("y=%.2f pos=(%.1f,%.1f) vy=%.1f floor=%s lift=%s" % [
						climber.global_position.y, climber.global_position.x, climber.global_position.z,
						climber.velocity.y, str(climber.is_on_floor()),
						("none" if climb_now.is_empty() else str(climb_now.get("pos", Vector3.ZERO)))])
				print("SMOKE: 上楼轨迹 %s | action=%s state=%d" % [
					" ; ".join(trace), str(climber._goap_action), int(climber.state)])
				# 判定“确实爬上去了”：要踩到二层楼面，而不是只踩到一两级台阶。
				# 原来只要求 y>=1.2（在楼梯中段就算通过），结果梯顶卡住也看不出来。
				if climber.global_position.y >= 2.6:
					climbed_ai = true
			if climbed_ai:
				print("SMOKE: AI 上楼 OK (y=%.1f)" % climber.global_position.y)
			else:
				push_error("SMOKE: AI 没有上二楼 (y=%.1f)" % climber.global_position.y)
				_fail()

	# 导航连通性：从梯口地面到二层平台必须有通路，否则 AI 永远上不了楼。
	if level:
		var nav_map: RID = level.get_world_3d().navigation_map
		var stairs_ok := false
		var connected := 0
		var total_stairs := 0
		for b in level.buildings:
			var nav_bottom: Vector3 = b.get("stair", Vector3.ZERO)
			var nav_top: Vector3 = b.get("stair_top", Vector3.ZERO)
			if nav_bottom == Vector3.ZERO or nav_top == Vector3.ZERO:
				continue
			total_stairs += 1
			var goal := nav_top + Vector3(0, 3.2, 0)
			var path := NavigationServer3D.map_get_path(
				nav_map, nav_bottom + Vector3(0, 0.2, 0), goal, true)
			if path.size() > 1 and path[path.size() - 1].distance_to(goal) < 2.5:
				stairs_ok = true
				connected += 1
		print("SMOKE: 上楼导航连通 %d/%d 栋" % [connected, total_stairs])
		if stairs_ok:
			print("SMOKE: 导航可通二楼 OK")
		else:
			push_error("SMOKE: 导航网格没有连通二楼，AI 上不了楼")
			_fail()

	# 楼梯：把玩家放到楼梯底部，按住前进 2.6 秒，必须真的走到二层。
	# 旧楼梯洞深度不够，玩家爬到一半会撞到楼板底，这条断言就是为它写的。
	# 前面 AI 上楼测试把玩家放在了敌人面前，先停掉敌人并开无敌，避免玩家被打死影响判定。
	if level and player:
		GameState.test_invincible = true
		player.blood = player.MAX_BLOOD
		player.call("_reset_parts")
		if squad:
			for e in squad.enemies:
				if is_instance_valid(e):
					e.set_physics_process(false)
		var climbed := false
		for b in level.buildings:
			var stair_bottom: Vector3 = b.get("stair", Vector3.ZERO)
			var stair_top: Vector3 = b.get("stair_top", Vector3.ZERO)
			if stair_bottom == Vector3.ZERO or stair_top == Vector3.ZERO:
				continue
			player.global_position = stair_bottom + Vector3(0, 0.2, 0)
			player.velocity = Vector3.ZERO
			var dir := stair_top - stair_bottom
			dir.y = 0.0
			if dir.length() > 0.1:
				player.rotation.y = atan2(-dir.x, -dir.z)
			await get_tree().process_frame
			Input.action_press("move_forward")
			await get_tree().create_timer(2.6).timeout
			Input.action_release("move_forward")
			if player.global_position.y > 2.5:
				climbed = true
				break
		GameState.test_invincible = false
		if climbed:
			print("SMOKE: 楼梯可上二楼 OK")
		else:
			push_error("SMOKE: 二楼楼梯上不去")
			_fail()

	# 空投：死亡竞赛唯一的补给来源，内容按「时间档」逐级解锁。
	# 这里只压最关键的几条，完整的分档审计在 dev/airdrop_check.tscn 里跑：
	#   T1 第一箱必须是「1 把便宜主武器 + 1 个基础瞄具 + 两口径 60 发」，
	#   并且绝不许出现夜视/热像/支援标记弹/进阶弹。
	var airdrop_script = load("res://scripts/game/airdrop_manager.gd")
	var old_value: int = GameState.supply_value
	var old_count: int = GameState.supply_count
	if airdrop_script != null:
		GameState.supply_value = 3
		GameState.supply_count = 4
		var manager = airdrop_script.new()
		var two_calibers: Array = ["ammo_762x39_m43", "ammo_556_m855"]
		var early := _airdrop_snapshot(manager, two_calibers, 0.0)
		var early_rounds: int = int(airdrop_script.ROUNDS_BY_TIER[0])
		# 武器至少 1 把、瞄具至少 1 个：随机填充允许再补一把同档枪，
		# 所以这里断言的是"有，而且都不超过 T1 上限"，不是"恰好 1 把"。
		var early_ok: bool = (early["weapons"] as Array).size() >= 1 \
			and int(early["max_weapon_price"]) <= airdrop_script.WEAPON_CHEAP_MAX \
			and (early["optic_prices"] as Array).size() >= 1 \
			and int(early["max_optic_price"]) <= 800 \
			and int(early["nvg"]) == 0 and int(early["thermal"]) == 0 \
			and int(early["markers"]) == 0 and int(early["advanced"]) == 0 \
			and int(early["rounds"].get("ammo_762x39_m43", 0)) >= early_rounds \
			and int(early["rounds"].get("ammo_556_m855", 0)) >= early_rounds
		if early_ok:
			print("SMOKE: 空投首箱低档 OK（至少 1 枪 1 镜 / 两口径各 %d 发 / 无夜视无进阶弹）" % early_rounds)
		else:
			push_error("SMOKE: 空投首箱内容越档 (%s)" % str(early))
			_fail()
		# 5 分钟后才允许出夜视仪：这是本次审计堵的洞（旧逻辑 60 秒就掉夜视）。
		var late := _airdrop_snapshot(manager, two_calibers, 310.0)
		if int(late["nvg"]) == 1 and int(late["max_weapon_price"]) > airdrop_script.WEAPON_MID_MAX:
			print("SMOKE: 空投后期解锁 OK（夜视仪 1 件 / 贵枪 %d）" % int(late["max_weapon_price"]))
		else:
			push_error("SMOKE: 空投后期没有解锁夜视/贵枪 (%s)" % str(late))
			_fail()
		# 完整落地流程：箱子下落后散成可拾取物品，箱体本身消失。
		manager.setup(player, level)
		add_child(manager)
		var before_ids := {}
		for node in get_tree().get_nodes_in_group("dropped_item"):
			before_ids[node.get_instance_id()] = true
		var crate_loot: Array = manager._roll_loot(two_calibers, 1)
		manager._spawn_crate(Vector3(0, 0.05, 0), crate_loot, true)
		# 新流程：箱子落地后不自动摊开，要靠近按住 F 三秒。
		# 先把玩家挪到投放点旁边，再用 action_press 模拟按住交互键。
		var saved_pos: Vector3 = player.global_position
		player.global_position = Vector3(0, 0.1, 1.2)
		var land_deadline := Time.get_ticks_msec() + 9000
		await get_tree().create_timer(7.0).timeout
		Input.action_press("interact")
		await get_tree().create_timer(3.6).timeout
		Input.action_release("interact")
		var scatter_deadline := Time.get_ticks_msec() + 4000
		while get_tree().get_nodes_in_group("dropped_item").size() \
				< before_ids.size() + crate_loot.size() \
				and Time.get_ticks_msec() < scatter_deadline:
			await get_tree().create_timer(0.15).timeout
		player.global_position = saved_pos
		var scattered := 0
		for node in get_tree().get_nodes_in_group("dropped_item"):
			if before_ids.has(node.get_instance_id()):
				continue
			scattered += 1
		if scattered >= crate_loot.size():
			print("SMOKE: 空投落地散落 OK (新增 %d 件 / 清单 %d 条)" % [scattered, crate_loot.size()])
		else:
			push_error("SMOKE: 空投落地散落异常 (新增 %d 件 / 期望 %d)" % [
				scattered, crate_loot.size()])
			_fail()
		manager.queue_free()
		await get_tree().process_frame
	GameState.supply_value = old_value
	GameState.supply_count = old_count
	# 掉落背心拾取：DroppedItem 仍支持任意 id（地图摆件/拾取链路），空投不再产出护甲，
	# 但「捡起背心→自动装满插板」这段代码还在用，保留这条回归而不是留半截。
	var drop_script = load("res://scripts/items/dropped_item.gd")
	if drop_script != null:
		GameState.player_loadout.set_carrier("carrier_none")
		var probe = drop_script.new()
		probe.setup("carrier_assault", "测试背心")
		add_child(probe)
		probe.pick_up()
		var wear := GameState.player_loadout
		# 分部位之后 assault 背心有 5 个部位，自动装板就是 5 块；按数据表算，不写死数字。
		var expect_plates := Items.carrier_parts("carrier_assault").size()
		if wear.carrier_id == "carrier_assault" and wear.plate_parts.size() == expect_plates:
			print("SMOKE: 掉落背心拾取 OK (插板 %d)" % wear.plate_parts.size())
		else:
			push_error("SMOKE: 掉落背心拾取失败 (%s / %d 板，期望 %d)" % [
				wear.carrier_id, wear.plate_parts.size(), expect_plates])
			_fail()

	# 敌人阵亡掉落：每个兵种必须掉一把枪和配套弹药，且弹药箱可以整叠拾取。
	var corpse = null
	if squad != null:
		for e in squad.enemies:
			if is_instance_valid(e) and not e.is_dead():
				corpse = e
				break
	if corpse != null:
		var loot_info: Dictionary = EnemyTypes.loot_for_kind(corpse.kind)
		var before_drop := get_tree().get_nodes_in_group("dropped_item").size()
		corpse._drop_loot()
		var after_drop := get_tree().get_nodes_in_group("dropped_item").size()
		var weapon_id := String(loot_info.get("weapon", ""))
		var ammo_id := String(loot_info.get("ammo", ""))
		var ammo_box = null
		for node in get_tree().get_nodes_in_group("dropped_item"):
			if node.get("item_id") == ammo_id:
				ammo_box = node
				break
		var picked := 0
		if ammo_box != null:
			picked = int(ammo_box.get("count"))
			ammo_box.pick_up()
		if after_drop >= before_drop + 2 and WeaponDefs.by_id(weapon_id) != null \
				and picked > 0 and GameState.item_count(ammo_id) >= picked:
			print("SMOKE: 敌人掉落枪弹 OK (%s + %d 发)" % [weapon_id, picked])
		else:
			push_error("SMOKE: 敌人掉落异常 (%s / %s / +%d / 拾取 %d)" % [
				weapon_id, ammo_id, after_drop - before_drop, picked])
			_fail()

	# 满配三把枪时捡枪应替换手持枪位，而不是永远拒绝。
	if player != null and player.weapon != null:
		var before_slots: int = player.loadout_ids.size()
		var replace_index: int = player.weapon.index
		var replaced: bool = player.pick_up_weapon("akm")
		if replaced and player.loadout_ids.size() == before_slots \
				and player.loadout_ids[replace_index] == "akm":
			print("SMOKE: 满配捡枪替换 OK (槽位 %d)" % (replace_index + 1))
		else:
			push_error("SMOKE: 满配捡枪失败 (%s / %d -> %d)" % [
				replaced, before_slots, player.loadout_ids.size()])
			_fail()

	# 头盔遮挡：钢盔只挡上下；全罩必须明显强于高切，且按型号各不相同。
	var steel_view := Items.helmet_view_profile("helmet_steel")
	var altyn_view := Items.helmet_view_profile("helmet_altyn")
	var fast_view := Items.helmet_view_profile("helmet_fast")
	var low_view := Items.helmet_view_profile("helmet_uhmwpe")
	if float(steel_view.get("side", 1.0)) <= 0.001 \
			and float(steel_view.get("top", 0.0)) > 0.0 \
			and float(steel_view.get("bottom", 0.0)) > 0.0 \
			and float(altyn_view.get("side", 0.0)) >= 0.25 \
			and float(altyn_view.get("side", 0.0)) > float(low_view.get("side", 0.0)) \
			and float(low_view.get("side", 0.0)) > float(fast_view.get("side", 0.0)) \
			and float(fast_view.get("side", 0.0)) > 0.0:
		print("SMOKE: 头盔遮挡分布 OK (钢盔仅上下 / 高切 %.2f / 低切 %.2f / 全罩 %.2f)" % [
			float(fast_view.get("side")), float(low_view.get("side")),
			float(altyn_view.get("side"))])
	else:
		push_error("SMOKE: 头盔遮挡分布异常 (%s / %s)" % [steel_view, altyn_view])
		_fail()

	# 空投时间档：0 / 200 / 310 秒三档的散装弹发数必须跟着涨（60 / 90 / 120），
	# 并且「物资价值」只封顶档位、不能提前解锁——这两条合起来就是"越往后越高级"。
	if airdrop_script != null:
		var time_manager = airdrop_script.new()
		var stamp_calibers: Array = ["ammo_762x39_m43"]
		GameState.supply_value = 3
		GameState.supply_count = 4
		var stamp_bad: Array = []
		var stamp_points: Array = [0.0, 200.0, 310.0]
		var stamp_tiers: Array = [1, 2, 3]
		var last_rounds := 0
		for index in 3:
			var stamp: float = float(stamp_points[index])
			var want_rounds: int = int(airdrop_script.ROUNDS_BY_TIER[index])
			var stamp_snap := _airdrop_snapshot(time_manager, stamp_calibers, stamp)
			var got: int = int(stamp_snap["rounds"].get("ammo_762x39_m43", 0))
			# 随机填充可能再补一堆同口径弹，所以只断言"至少给到该档的保底发数"，
			# 加上"档位数字自己要对"——精确相等会被随机补弹打成假失败（实测过）。
			if got < want_rounds:
				stamp_bad.append("%.0f 秒 %d 发（应至少 %d）" % [stamp, got, want_rounds])
			if want_rounds <= last_rounds:
				stamp_bad.append("备弹档位没有递增（%d ≤ %d）" % [want_rounds, last_rounds])
			last_rounds = want_rounds
			if int(time_manager._time_tier()) != int(stamp_tiers[index]):
				stamp_bad.append("%.0f 秒档位是 %d（应 %d）" % [
					stamp, int(time_manager._time_tier()), int(stamp_tiers[index])])
		if stamp_bad.is_empty():
			print("SMOKE: 空投时间档递进 OK (60 / 90 / 120 发)")
		else:
			push_error("SMOKE: 空投时间档没有递进 (%s)" % str(stamp_bad))
			_fail()
		# 价值只封顶：同样 600 秒，价值「高」能出贵枪，价值「低」只能停在 T1 池子。
		GameState.supply_value = 3
		var capped := _airdrop_snapshot(time_manager, stamp_calibers, 600.0)
		GameState.supply_value = 1
		var low_cap := _airdrop_snapshot(time_manager, stamp_calibers, 600.0)
		if int(capped["max_weapon_price"]) > int(low_cap["max_weapon_price"]):
			print("SMOKE: 空投物资价值封顶 OK（高 %d / 低 %d）" % [
				int(capped["max_weapon_price"]), int(low_cap["max_weapon_price"])])
		else:
			push_error("SMOKE: 物资价值没有封顶档位 (%s / %s)" % [str(capped), str(low_cap)])
			_fail()
		GameState.supply_value = 2
		time_manager.free()

	# 无限资金：PVP/死亡竞赛部署不能因为余额被拦。
	var old_infinite := GameState.infinite_funds
	GameState.infinite_funds = true
	if not GameState.can_afford(99999999):
		push_error("SMOKE: 无限资金未生效")
		_fail()
	else:
		print("SMOKE: 无限资金 OK")
	GameState.infinite_funds = old_infinite

	# HUD 重建绑定不能重复叠节点（联机改地图时会再次 bind）。
	if main.hud != null and player != null and squad != null:
		var hud_children: int = main.hud.get_child_count()
		main.hud.bind(player, squad)
		if main.hud.get_child_count() == hud_children:
			print("SMOKE: HUD 重复绑定 OK")
		else:
			push_error("SMOKE: HUD 重复绑定叠加节点 (%d -> %d)" % [
				hud_children, main.hud.get_child_count()])
			_fail()
		# 血容量条与七部位人形图：两个控件都必须挂在 HUD 上并可见。
		if main.hud._health_bar == null or not main.hud._health_bar.visible:
			push_error("SMOKE: 血容量条应当可见")
			_fail()
		elif main.hud._body_panel == null or not main.hud._body_panel.visible:
			push_error("SMOKE: 七部位人形图应当可见")
			_fail()
		else:
			print("SMOKE: 血容量条 / 部位人形图 OK (%.0f cc)" % player.blood)

	# 死亡竞赛阵亡掉落：背包物品和穿戴装备都要清空并变成地面箱子。
	if main != null and player != null:
		GameState.add_item("bandage", 2)
		GameState.player_loadout.set_helmet("helmet_fast")
		var before_death := get_tree().get_nodes_in_group("dropped_item").size()
		main._drop_death_inventory()
		var after_death := get_tree().get_nodes_in_group("dropped_item").size()
		if GameState.item_count("bandage") == 0 \
				and GameState.player_loadout.helmet_id == "helmet_none" \
				and after_death > before_death:
			print("SMOKE: 阵亡爆装备 OK (%d -> %d 件)" % [before_death, after_death])
		else:
			push_error("SMOKE: 阵亡爆装备异常 (绷带 %d / 头盔 %s / %d -> %d)" % [
				GameState.item_count("bandage"), GameState.player_loadout.helmet_id,
				before_death, after_death])
			_fail()

	# 激光并入“配件”槽：两个激光仍可选，腰射倍率不变，且不会被误判成手电。
	if player != null and player.weapon != null:
		var light_has_red := false
		var light_has_ir := false
		for a in Items.attachments_for_slot("light"):
			var lid := String(a.get("id", ""))
			if lid == "laser_red":
				light_has_red = true
			elif lid == "laser_ir":
				light_has_ir = true
		var w: WeaponController = player.weapon
		var wid: String = w.def.id
		var saved_light: String = GameState.get_attachment(wid, "light")
		GameState.force_attachment(wid, "light", "light_none")
		var base_spread := w._attachment_mult("spread_hip_mult")
		GameState.force_attachment(wid, "light", "laser_red")
		var spread_ok := w._attachment_mult("spread_hip_mult") < base_spread * 0.9
		var laser_ok := w.has_laser() and not w.has_light() and spread_ok
		GameState.force_attachment(wid, "light", saved_light)
		if light_has_red and light_has_ir and laser_ok:
			print("SMOKE: 激光并入配件 OK")
		else:
			push_error("SMOKE: 激光并入配件错误 (red=%s ir=%s laser=%s)" % [
				str(light_has_red), str(light_has_ir), str(laser_ok)])
			_fail()

	# 夜视/热成像闪光规则：热像免疫，夜视白屏翻倍且强闪很短。
	if player != null:
		var saved_device: String = GameState.optic_device
		GameState.optic_device = "thermal"
		player.blinded = 0.0
		player.blind(5.0)
		var thermal_immune: bool = player.blinded <= 0.01
		GameState.optic_device = "nvg_mono"
		player.blinded = 0.0
		player.blind(5.0)
		var mono_one_sec: bool = player.blinded >= 0.9 and player.blinded <= 1.1 \
			and player._blind_peak > 0.0
		GameState.optic_device = "nvg_standard"
		player.blinded = 0.0
		player.blind(5.0)
		var nvg_long: bool = player.blinded >= 10.0 and player._blind_peak > 0.0
		player.blinded = 0.0
		player._blind_peak = 0.0
		player._tinnitus_left = 0.0
		Sfx.set_duck(1.0)
		GameState.optic_device = saved_device
		if thermal_immune and mono_one_sec and nvg_long:
			print("SMOKE: 夜视闪光规则 OK (热像免疫 / PVS-14 1 秒 / 其他夜视加倍)")
		else:
			push_error("SMOKE: 夜视闪光规则错误 (thermal=%s mono=%s nvg=%s)" % [
				str(thermal_immune), str(mono_one_sec), str(nvg_long)])
			_fail()

	# 路灯：白天全灭、夜间按登记亮度点亮。
	if main != null:
		var street_lights := get_tree().get_nodes_in_group("street_lights")
		var saved_night := GameState.night_mode
		GameState.night_mode = true
		main.apply_time_of_day()
		var lit := 0
		for node in street_lights:
			if node is OmniLight3D and (node as OmniLight3D).light_energy > 0.0:
				lit += 1
		GameState.night_mode = false
		main.apply_time_of_day()
		var off := true
		for node in street_lights:
			if node is OmniLight3D and (node as OmniLight3D).light_energy > 0.01:
				off = false
		GameState.night_mode = saved_night
		main.apply_time_of_day()
		if street_lights.size() > 0 and lit == street_lights.size() and off:
			print("SMOKE: 夜间路灯 OK (%d 盏)" % street_lights.size())
		else:
			push_error("SMOKE: 夜间路灯错误 (共 %d / 亮 %d / 白天全灭=%s)" % [
				street_lights.size(), lit, str(off)])
			_fail()

	# 失血致死必须真正落地：health 归零、出血停止，下一帧不能再触发一次死亡。
	var death_probe := Player.new()
	# GDScript 的 lambda 按值捕获局部变量，计数要放进数组才能带出来。
	var death_hits := [0]
	death_probe.died.connect(func() -> void: death_hits[0] += 1)
	death_probe.blood = 1.0
	death_probe.bleeding = true
	death_probe.bleed_tier = 1
	death_probe._update_bleeding(1.0)
	death_probe._update_bleeding(1.0)
	var death_ok: bool = death_hits[0] == 1 \
		and death_probe.blood <= 0.0 and not death_probe.bleeding
	if death_ok:
		print("SMOKE: 失血死亡只结算一次 OK")
	else:
		push_error("SMOKE: 失血死亡重复触发 (count=%d blood=%.1f bleeding=%s)" % [
			death_hits[0], death_probe.blood, str(death_probe.bleeding)])
		_fail()
	death_probe.free()

	# 弹药表必须只有真实弹种：旧 id 别名不再出现在背包/空投/掉落里。
	var ammo_table_ok: bool = Items.all_ammo().size() == Items.AMMO_DEFS.size()
	for entry: Dictionary in Items.all_ammo():
		if Items.AMMO_LEGACY_TO_DEF.has(String(entry.get("id", ""))):
			ammo_table_ok = false
	if ammo_table_ok:
		print("SMOKE: 弹药表每种只有一种 OK (%d 种)" % Items.all_ammo().size())
	else:
		push_error("SMOKE: 弹药表仍混有旧 id (all=%d defs=%d)" % [
			Items.all_ammo().size(), Items.AMMO_DEFS.size()])
		_fail()

	# 死亡竞赛敌人掉枪率固定 8%，空投 3 档必须能抽到进阶散装弹。
	var dm_loot_ok: bool = is_equal_approx(EnemyAgent.DM_LOOT_CHANCE, 0.08)
	var ammo_probe := AirdropManager.new()
	var high_ammo_seen := false
	var ammo_rng := RandomNumberGenerator.new()
	ammo_rng.seed = 12345
	for i in 200:
		var loot_id: String = ammo_probe._ammo_loot(ammo_rng, 3)
		var loot_def: Dictionary = Items.ammo_def(loot_id)
		if not loot_def.is_empty() \
				and String(loot_def.get("id", "")) == loot_id \
				and (float(loot_def.get("armor_pen", 0.0)) >= 0.30 \
					or float(loot_def.get("damage_mult", 1.0)) >= 1.2):
			high_ammo_seen = true
			break
	ammo_probe.free()
	if dm_loot_ok and high_ammo_seen:
		print("SMOKE: 死亡竞赛掉率/空投进阶散装弹 OK")
	else:
		push_error("SMOKE: 死亡竞赛掉率或进阶散装弹异常 (dm=%s high=%s)" % [
			str(dm_loot_ok), str(high_ammo_seen)])
		_fail()

	# 旧弹药 id 与真实弹种 id 必须并成同一堆，库存/弹匣统一按真实 id 记账。
	GameState.set_item_count("ammo_m43", 0)
	GameState.set_item_count("ammo_762x39_m43", 0)
	GameState.add_item("ammo_m43", 5)
	var ammo_alias_ok: bool = GameState.item_count("ammo_762x39_m43") == 5 \
		and not GameState.inventory.has("ammo_m43")
	GameState.remove_item("ammo_762x39_m43", 5)
	if ammo_alias_ok:
		print("SMOKE: 弹药 id 归一化 OK")
	else:
		push_error("SMOKE: 弹药 id 未归一化 (count=%d legacy_key=%s)" % [
			GameState.item_count("ammo_762x39_m43"),
			str(GameState.inventory.has("ammo_m43"))])
		_fail()

	# 捡枪槽位：从手枪局捡两把大枪后，手枪必须留在 sidearm 位，大枪占 large1/2。
	var slot_keys_backup: Array[String] = []
	for key in GameState.deployed_slot_keys:
		slot_keys_backup.append(String(key))
	var pistol_only: Array[String] = ["pistol"]
	player.equip_weapons(pistol_only)
	GameState.deployed_slot_keys = ["sidearm"]
	player.pick_up_weapon("akm")
	player.pick_up_weapon("ar15")
	var weapon_slots_ok: bool = player.loadout_ids.size() == 3 \
		and player.loadout_ids[2] == "pistol" \
		and GameState.deployed_slot_keys == ["large1", "large2", "sidearm"]
	GameState.deployed_slot_keys = slot_keys_backup
	if weapon_slots_ok:
		print("SMOKE: 捡枪槽位 OK (大枪不占手枪位)")
	else:
		push_error("SMOKE: 捡枪槽位错乱 (ids=%s keys=%s)" % [
			str(player.loadout_ids), str(GameState.deployed_slot_keys)])
		_fail()

	# 背包物品超过胸挂网格时不得消失：进「放不下」名单、容量标签标红、部署被拦，
	# 库存数量仍在（可取回/换大胸挂）。网格行数恒等于胸挂模板（见 loadout_check）。
	var overflow_ids: Array[String] = []
	for ammo_entry: Dictionary in Items.all_ammo():
		var aid := String(ammo_entry.get("id", ""))
		if aid != "":
			GameState.add_item(aid, 1)
			overflow_ids.append(aid)
	InventoryUI.open()
	var counts_ok := true
	for aid in overflow_ids:
		if GameState.item_count(aid) < 1:
			counts_ok = false
	var unfit_ok: bool = not InventoryUI._model.unfit_ids().is_empty()
	var label_ok: bool = String(InventoryUI._capacity_label.text).contains("放不下")
	var gate_ok: bool = not InventoryUI.validate_deploy()
	InventoryUI.close()
	if counts_ok and unfit_ok and label_ok and gate_ok:
		print("SMOKE: 背包溢出进放不下名单 OK (%d 种弹药, 网格 %d×%d)" % [
			overflow_ids.size(), InventoryUI._cols, InventoryUI._rows])
	else:
		push_error("SMOKE: 背包溢出丢失或门禁失效 (counts=%s unfit=%s label=%s gate=%s)" % [
			str(counts_ok), str(unfit_ok), str(label_ok), str(gate_ok)])
		_fail()

	# AI 同层进楼：玩家站在楼内时，敌人应返回 walk 目标而不是只找地面掩体。
	var probe_enemy: EnemyAgent = null
	if squad != null:
		for enemy in squad.enemies:
			if is_instance_valid(enemy) and not enemy.is_dead():
				probe_enemy = enemy
				break
	if not level.buildings.is_empty() and probe_enemy != null:
		var indoor_building: Dictionary = level.buildings[0]
		var indoor_center: Vector3 = indoor_building["center"]
		var player_pos_backup: Vector3 = player.global_position
		var enemy_pos_backup: Vector3 = probe_enemy.global_position
		player.global_position = Vector3(indoor_center.x, 0.1, indoor_center.z)
		probe_enemy.global_position = player.global_position + Vector3(12.0, 0.0, 0.0)
		var ai_target: Dictionary = probe_enemy._stair_climb_target()
		var indoor_ai_ok: bool = bool(ai_target.get("walk", false))
		probe_enemy.global_position = enemy_pos_backup
		player.global_position = player_pos_backup
		if indoor_ai_ok:
			print("SMOKE: AI 同层进楼 OK")
		else:
			push_error("SMOKE: AI 不进楼 (target=%s)" % str(ai_target))
			_fail()

	# 后坐直接写进视角，不再靠临时偏移衰减回正。
	var recoil_probe := Player.new()
	recoil_probe._pitch = 0.0
	recoil_probe.add_recoil(0.1)
	var recoil_ok: bool = absf(recoil_probe._pitch - 0.105) < 0.001
	if recoil_ok:
		print("SMOKE: 后坐不回正 OK (pitch=%.3f)" % recoil_probe._pitch)
	else:
		push_error("SMOKE: 后坐回正异常 (pitch=%.3f)" % recoil_probe._pitch)
		_fail()
	recoil_probe.free()

	# 任务时段三态 + 昼夜过渡：cycle 从白天开始，过渡期间冻结，结束后解冻。
	var time_restore: String = GameState.time_mode
	GameState.set_time_mode("night")
	var night_state_ok: bool = GameState.night_mode
	GameState.set_time_mode("cycle")
	var cycle_state_ok: bool = GameState.time_mode == "cycle" and not GameState.night_mode
	main._freeze_actors(true)
	var freeze_ok: bool = not player.is_processing() and not player.is_physics_processing() \
		and not player.weapon.is_processing()
	main._freeze_actors(false)
	var thaw_ok: bool = player.is_processing() and player.weapon.is_processing()
	main.hud.set_time_cycle_countdown(600.0)
	var cycle_label: Label = main.hud.get("_cycle_label")
	var countdown_ok: bool = cycle_label != null and cycle_label.visible \
		and cycle_label.text.contains("10:00")
	main._apply_time_cycle_setting()
	var cycle_active_ok: bool = main._cycle_active \
		and is_equal_approx(main._cycle_left, main.TIME_CYCLE_SECONDS)
	await main._start_time_transition(true)
	var transition_ok: bool = GameState.night_mode and not GameState.world_frozen \
		and not main._time_transition_active
	GameState.set_time_mode(time_restore)
	main._apply_time_cycle_setting()
	main.apply_time_of_day()
	if night_state_ok and cycle_state_ok and freeze_ok and thaw_ok \
			and countdown_ok and cycle_active_ok and transition_ok:
		print("SMOKE: 任务时段三态/冻结/倒计时/过渡 OK (间隔 %d 秒)" % int(main.TIME_CYCLE_SECONDS))
	else:
		push_error("SMOKE: 任务时段异常 (night=%s cycle=%s freeze=%s thaw=%s countdown=%s active=%s transition=%s)" % [
			str(night_state_ok), str(cycle_state_ok), str(freeze_ok), str(thaw_ok),
			str(countdown_ok), str(cycle_active_ok), str(transition_ok)])
		_fail()

	# 肢体血量：两档 severity、伤害折算 0.35、绷带 +20、急救包回满、夹板 7 秒禁冲刺
	var limb_state := {
		"arm": player.limb_arm,
		"leg": player.limb_leg,
		"parts": player.part_hp.duplicate(),
		"blood": player.blood,
		"pain": player.pain,
		"bleeding": player.bleeding,
		"fracture": player.fracture,
		"debuff": player.splint_debuff,
	}
	var limb_fails: Array[String] = []
	if not is_equal_approx(player.limb_severity(Player.LIMB_MAX), 0.0):
		limb_fails.append("severity(满血)=0")
	if not is_equal_approx(player.limb_severity(Player.LIMB_MAX * 0.5), 0.5):
		limb_fails.append("severity(半血)=0.5")
	if not is_equal_approx(player.limb_severity(0.0), 1.0):
		limb_fails.append("severity(归零)=1")
	if player.limb_kind_for("arms") != "arm":
		limb_fails.append("arms→arm")
	if player.limb_kind_for("upper_arms") != "arm":
		limb_fails.append("upper_arms→arm")
	if player.limb_kind_for("thighs") != "leg":
		limb_fails.append("thighs→leg")
	if player.limb_kind_for("chest") != "":
		limb_fails.append("chest→空")
	# 45 点伤害打手臂：50 - 45 × 0.35 = 34.25
	player.limb_arm = Player.LIMB_MAX
	player.damage_limb(player.limb_kind_for("arms"), 45.0)
	if not is_equal_approx(player.limb_arm, Player.LIMB_MAX - 45.0 * Player.LIMB_HIT_SCALE):
		limb_fails.append("45 伤折算 0.35 (实际 %.3f)" % player.limb_arm)
	# 摔落同样扣腿：40 点摔落伤害砸在一条腿上（×0.75 = 30 部位耐久）
	player.limb_leg = Player.LIMB_MAX
	var leg_before: float = float(player.part_hp["leg_l"]) + float(player.part_hp["leg_r"])
	player._apply_fall_damage(Player.FALL_SAFE_SPEED + 8.0)
	var leg_after: float = float(player.part_hp["leg_l"]) + float(player.part_hp["leg_r"])
	if not is_equal_approx(leg_before - leg_after, 40.0 * Player.PART_DAMAGE_MULT["leg_l"]):
		limb_fails.append("摔落扣腿 (实际 %.3f)" % (leg_before - leg_after))
	# 绷带只止血：伤肢耐久一点不回，包扎不会凭空长回组织。
	player.limb_arm = 10.0
	player.limb_leg = 0.0
	player.bleeding = true
	player.bleed_tier = 1
	player.bleed_rate = 1.0
	GameState.add_item("bandage", 1)
	player.healing = false
	var bandage_used: bool = player.use_medical("bandage")
	player._finish_medical()
	if not bandage_used:
		limb_fails.append("绷带 use_medical 被拒 (healing=%s downed=%s)" % [str(player.healing), str(player.downed)])
	if not is_equal_approx(player.limb_arm, 10.0):
		limb_fails.append("绷带不该回手臂 (实际 %.3f)" % player.limb_arm)
	if not is_equal_approx(player.limb_leg, 0.0):
		limb_fails.append("绷带不该回腿 (实际 %.3f)" % player.limb_leg)
	if player.bleeding:
		limb_fails.append("绷带没有止住渗血")
	# 急救包同样只止血，不修伤肢。
	player.limb_arm = 3.0
	player.limb_leg = 4.0
	player.bleeding = true
	player.bleed_tier = 3
	player.bleed_rate = 1.0
	GameState.add_item("medkit", 1)
	player.healing = false
	var medkit_used: bool = player.use_medical("medkit")
	player._finish_medical()
	if not medkit_used:
		limb_fails.append("急救包 use_medical 被拒")
	if not is_equal_approx(player.limb_arm, 3.0) or not is_equal_approx(player.limb_leg, 4.0):
		limb_fails.append("急救包不该修伤肢 (实际 %.3f / %.3f)" % [player.limb_arm, player.limb_leg])
	if player.bleeding:
		limb_fails.append("急救包没有止住动脉出血")
	# 夹板：使用结束后才开始 7 秒恢复期，期间禁冲刺
	GameState.add_item("splint", 1)
	player.healing = false
	# 新规则：没有骨折时夹板会被拒，这里先造一处断腿。
	player.fracture = true
	player.fracture_zone = ""
	var splint_used: bool = player.use_medical("splint")
	player._finish_medical()
	if not splint_used:
		limb_fails.append("夹板 use_medical 被拒")
	if not player.sprint_blocked():
		limb_fails.append("夹板后应禁冲刺 (debuff=%.3f)" % player.splint_debuff)
	if player.splint_debuff < Player.SPLINT_DEBUFF_TIME - 0.01:
		limb_fails.append("夹板恢复期不足 (debuff=%.3f)" % player.splint_debuff)
	# 移速倍率：完好 1.0，半伤 0.875，归零 0.75，夹板恢复期再 ×0.85
	player.splint_debuff = 0.0
	player.limb_leg = Player.LIMB_MAX
	if not is_equal_approx(player.limb_speed_mult(), 1.0):
		limb_fails.append("移速 满腿应为 1.0 (实际 %.4f)" % player.limb_speed_mult())
	player.limb_leg = Player.LIMB_MAX * 0.5
	if not is_equal_approx(player.limb_speed_mult(), 0.875):
		limb_fails.append("移速 半腿应为 0.875 (实际 %.4f)" % player.limb_speed_mult())
	player.limb_leg = 0.0
	if not is_equal_approx(player.limb_speed_mult(), 0.75):
		limb_fails.append("移速 断腿应为 0.75 (实际 %.4f)" % player.limb_speed_mult())
	player.splint_debuff = Player.SPLINT_DEBUFF_TIME
	if not is_equal_approx(player.limb_speed_mult(), 0.75 * Player.SPLINT_DEBUFF_SPEED_MULT):
		limb_fails.append("移速 夹板再 ×0.85 (实际 %.4f)" % player.limb_speed_mult())
	# 倒计时走完自动解除
	player._update_splint_debuff(Player.SPLINT_DEBUFF_TIME)
	if player.sprint_blocked():
		limb_fails.append("恢复期走完应解除禁冲刺")
	# 还原现场：后面的结算只看 failures，不要把测试值留给别处
	player.limb_arm = limb_state["arm"]
	player.limb_leg = limb_state["leg"]
	player.part_hp = limb_state["parts"]
	player.blood = limb_state["blood"]
	player.pain = limb_state["pain"]
	player.bleeding = limb_state["bleeding"]
	player.fracture = limb_state["fracture"]
	player.splint_debuff = limb_state["debuff"]
	if limb_fails.is_empty():
		print("SMOKE: 肢体判定/绷带只止血/急救包只止血/夹板禁冲刺 OK")
	else:
		push_error("SMOKE: 肢体血量异常 " + ", ".join(limb_fails))
		_fail()

	# 敌人掣肢血：同一套 0.35 折算与两档倍率（归零移速 ×0.5，半档 0.75）
	if squad and not squad.enemies.is_empty():
		var limb_enemy = squad.enemies[0]
		var enemy_limbs_ok: bool = is_equal_approx(limb_enemy.limb_severity(limb_enemy.LIMB_MAX), 0.0) \
				and is_equal_approx(limb_enemy.limb_severity(0.0), 1.0) \
				and is_equal_approx(limb_enemy.limb_speed_mult(), 1.0)
		limb_enemy.limb_leg = limb_enemy.LIMB_MAX
		limb_enemy.damage_limb("leg", 45.0)
		if not is_equal_approx(limb_enemy.limb_leg,
				limb_enemy.LIMB_MAX - 45.0 * limb_enemy.LIMB_HIT_SCALE):
			enemy_limbs_ok = false
		limb_enemy.limb_leg = limb_enemy.LIMB_MAX * 0.5
		if not is_equal_approx(limb_enemy.limb_speed_mult(), 0.75):
			enemy_limbs_ok = false
		limb_enemy.limb_leg = 0.0
		if not is_equal_approx(limb_enemy.limb_speed_mult(), limb_enemy.LIMB_LEG_SPEED_MULT):
			enemy_limbs_ok = false
		# 还原成完好的四肢，不要把测试值留给后续战斗
		limb_enemy.limb_leg = limb_enemy.LIMB_MAX
		limb_enemy.limb_arm = limb_enemy.LIMB_MAX
		if enemy_limbs_ok:
			print("SMOKE: 敌人掣肢血/折算/踩行倍率 OK")
		else:
			push_error("SMOKE: 敌人掣肢血异常")
			_fail()

	# ---- 任务行动导演（Phase B：目标落地 / 撤离 / 结算）----
	var MissionDefsScript := preload("res://scripts/game/mission_defs.gd")
	var MissionDirectorScript := preload("res://scripts/game/mission_director.gd")
	var mission_b_types: Array = MissionDefsScript.types_for_phase("B")
	# 13 种里有 1 种（holdout 坚守据点）是 F 阶段预留，暂不进 B/C 抽取池。
	var mission_defs_ok: bool = MissionDefsScript.OBJECTIVE_TYPES.size() == 13
	# rescue 从 C 阶段移进 B；再 +2 种破坏目标（配电站 / 无线电台），所以 B 是全部 12 种。
	if mission_b_types.size() != 12:
		mission_defs_ok = false
	if not mission_b_types.has("clear_area") or not mission_b_types.has("intel"):
		mission_defs_ok = false
	if not mission_b_types.has("defend") or not mission_b_types.has("assassinate"):
		mission_defs_ok = false
	if not mission_b_types.has("rescue"):
		mission_defs_ok = false
	if not mission_b_types.has("sabotage_grid") or not mission_b_types.has("destroy_radio"):
		mission_defs_ok = false
	if MissionDefsScript.types_for_phase("C").size() != 12:
		mission_defs_ok = false
	if MissionDefsScript.label("intel") != "搜集情报":
		mission_defs_ok = false
	if MissionDefsScript.label("nope") != "nope":
		mission_defs_ok = false
	if mission_defs_ok:
		print("SMOKE: 任务目标类型表 OK (13 种 / Phase B 12 种，含营救与两种破坏)")
	else:
		push_error("SMOKE: 任务目标类型表异常 (all=%d B=%d C=%d)" % [
			MissionDefsScript.OBJECTIVE_TYPES.size(),
			mission_b_types.size(),
			MissionDefsScript.types_for_phase("C").size()])
		_fail()

	# 任务道具：只能局内拿、占负重、有明确用途。
	if Items.mission_item("c4_charge").is_empty() or not Items.is_mission_item("recon_cam"):
		push_error("SMOKE: 任务道具表异常")
		_fail()
	else:
		GameState.add_mission_item("intel_case", 1)
		var carry_mult: float = GameState.mission_carry_speed_mult()
		var carry_ok: bool = GameState.mission_item_count("intel_case") == 1 and carry_mult < 0.9
		GameState.remove_mission_item("intel_case", 1)
		if carry_ok and GameState.mission_item_count("intel_case") == 0:
			print("SMOKE: 任务道具负重 OK（情报箱 8kg → 移速 ×%.2f）" % carry_mult)
		else:
			push_error("SMOKE: 任务道具负重异常 (mult=%.2f)" % carry_mult)
			_fail()

	var director = main.get_node_or_null("MissionDirector")
	var encounter_director = main.get_node_or_null("EncounterDirector")
	if director == null or encounter_director == null:
		push_error("SMOKE: 缺少任务/遭遇导演节点")
		_fail()
	else:
		# 默认关闭：没开任务行动时 start() 必须拒绘，避免误调用改变默认清剿模式。
		GameState.mission_op = false
		var mission_rejected: bool = not bool(director.call("start")) \
			and int(director.get("state")) == MissionDirectorScript.State.IDLE
		# 开启后：2 必做 + 1 可选，每个目标都要落到地面并生成标记物。
		GameState.mission_op = true
		var mission_started: bool = bool(director.call("start"))
		var mission_plan: Dictionary = director.get("_plan")
		var mission_objs: Array = director.get("objectives")
		var placed_ok := true
		if int(mission_plan.get("required_count", 0)) != 2 or int(mission_plan.get("optional_count", 0)) != 1:
			placed_ok = false
		if mission_objs.size() != 3:
			placed_ok = false
		for obj: Dictionary in mission_objs:
			if String(obj.get("status", "")) != "pending":
				placed_ok = false
			if not (obj.get("pos", null) is Vector3):
				placed_ok = false
			if float(obj.get("hold_time", 0.0)) <= 0.0:
				placed_ok = false
		var mission_markers: Array = director.get("_markers")
		# assassinate 没有固定点位（点位跟着指挥官跑），不生成标记物；
		# 撤离区开局就先落地（+1），需要道具的目标旁边还会多一个装备箱。
		var expected_markers := 1
		for obj: Dictionary in mission_objs:
			if String(obj.get("prop", "")) != "":
				expected_markers += 1
			# 圈型目标（清区域 / 守点）在地面上额外画一个圈环，判定和圈共用 radius。
			var obj_kind := String(obj.get("kind", ""))
			if obj_kind == "clear_area" or obj_kind == "defend":
				expected_markers += 1
		expected_markers += (director.get("_caches") as Array).size()
		if mission_markers.size() != expected_markers:
			placed_ok = false
		var state_active: bool = int(director.get("state")) == MissionDirectorScript.State.ACTIVE
		if mission_rejected and mission_started and state_active and placed_ok:
			print("SMOKE: 任务行动启动与目标落地 OK (3 目标 / %d 标记)" % mission_markers.size())
		else:
			push_error("SMOKE: 任务行动启动异常 (rejected=%s started=%s active=%s placed=%s)" % [
				str(mission_rejected), str(mission_started), str(state_active), str(placed_ok)])
			_fail()
		# 遭遇导演只订信号：任务开始时置位，不改变敌人数量。
		var enemy_before: int = squad.enemies.size()
		if bool(encounter_director.get("_active")) and squad.enemies.size() == enemy_before:
			print("SMOKE: 遭遇导演订阅任务信号 OK")
		else:
			push_error("SMOKE: 遭遇导演未进入激活态")
			_fail()
		# 小地图：任务里要能看到楼块与目标点，关卡必须绑定成功。
		if main.hud != null:
			main.hud.call("_update_minimap")
			# 小地图挂在 HUD 的 Root 容器下，不是 HUD 的直接子节点，所以取成员而不是按名字找。
			var minimap = main.hud.get("_minimap")
			if minimap != null and minimap.get("level") != null:
				print("SMOKE: 小地图绑定关卡 OK")
			else:
				push_error("SMOKE: 小地图未绑定关卡 (minimap=%s level=%s main_level=%s)" % [
					str(minimap != null), str(minimap.get("level") if minimap != null else null),
					str(main.get("level"))])
				_fail()

		# 任务模式去"找东西按 F"化：hold 目标圈里有活敌时必须禁止交互。
		# 用一个确定的活敌做基准：身边 0 米 → 挡住；60 米外 → 不挡。
		var live_probe = null
		for guard_candidate in squad.enemies:
			if is_instance_valid(guard_candidate) and not bool(guard_candidate.call("is_dead")):
				live_probe = guard_candidate
				break
		if live_probe != null:
			var ep: Vector3 = (live_probe as Node3D).global_position
			var near_obj := {"pos": ep}
			# 远点必须远超任何敌人：拿 60 米试会被地图另一端的敌人误判成"圈内"。
			var far_obj := {"pos": ep + Vector3(5000.0, 0.0, 5000.0)}
			if bool(director.call("_hold_blocked_by_enemies", near_obj)) \
					and not bool(director.call("_hold_blocked_by_enemies", far_obj)):
				print("SMOKE: hold 目标清场判定 OK（18 米内有活敌即禁止交互）")
			else:
				push_error("SMOKE: hold 目标清场判定异常")
				_fail()

		# 撤离闭环：必做目标全完成 → EXTRACTION → 圈内驻留达标 → DONE + mission_ended(true)。
		var mission_ended_flag := [false]
		director.connect("mission_ended", func(ok: bool) -> void:
			if ok:
				mission_ended_flag[0] = true)
		# 先只完成第一个必做目标，验证遭遇导演补了一波增援
		# 前面测过昼夜过渡，若那一场过渡还挂在黑屏里，遭遇导演会把这一波挂起
		# （这是正确行为：过渡期不刷人、解冻后补刷），所以先等冻结结束再打。
		var thaw_deadline := Time.get_ticks_msec() + 8000
		while GameState.world_frozen and Time.get_ticks_msec() < thaw_deadline:
			await get_tree().create_timer(0.1).timeout
		var first_required := -1
		for i in mission_objs.size():
			var probe_obj: Dictionary = mission_objs[i]
			if bool(probe_obj.get("required", true)):
				first_required = i
				break
		if first_required >= 0:
			# 取回/护送目标第一次调用只算「拿到手」，真正送达才发完成信号；
			# 若第一个必做目标恰是这类，先完成送达，再验证遭遇导演增援。
			var first_kind := String((mission_objs[first_required] as Dictionary).get("kind", ""))
			if first_kind in ["recover", "rescue"]:
				var extraction_spot: Vector3 = director.get("_extraction_pos")
				player.global_position = extraction_spot
				director.call("_complete_objective", first_required)
				if first_kind == "rescue":
					# 人质是逐帧跟随的 CharacterBody：只瞬移玩家、同帧查送达必然失败
					# （旧写法先 _update_carry_returns 再 _complete_objective，顺序也反了）。
					# 把刚生成的人质一并放到撤离区，等一物理帧落稳再判送达。
					var hostage_node: Variant = director.get("_escort").get("node", null)
					if hostage_node != null and is_instance_valid(hostage_node):
						(hostage_node as Node3D).global_position = extraction_spot + Vector3(1.4, 0.2, 0)
					await get_tree().physics_frame
				director.call("_update_carry_returns")
			else:
				director.call("_complete_objective", first_required)
		# 世界冻结时完成的波次会挂到解冻后的下一帧；给信号驱动的增援留出处理帧。
		for _frame in 120:
			if squad.enemies.size() > enemy_before:
				break
			await get_tree().process_frame
		var enemies_after_wave: int = squad.enemies.size()
		if enemies_after_wave > enemy_before:
			print("SMOKE: 遭遇导演按目标补增援 OK (%d -> %d)" % [enemy_before, enemies_after_wave])
		else:
			push_error("SMOKE: 完成目标后没有增援 (%d -> %d) active=%s waves=%s frozen=%s spawn=%s" % [
				enemy_before, enemies_after_wave,
				str(encounter_director.get("_active")),
				str(encounter_director.get("_waves")),
				str(GameState.world_frozen),
				str(encounter_director.call("_pick_spawn")),
			])
			_fail()
		# 取回/护送类第一次只是"拿到手"，要把玩家挪到撤离区再调一次才算真完成。
		var extraction_pos: Vector3 = director.get("_extraction_pos")
		player.global_position = extraction_pos
		for i in mission_objs.size():
			if i == first_required:
				continue
			var mission_obj: Dictionary = mission_objs[i]
			if not bool(mission_obj.get("required", true)):
				continue
			director.call("_complete_objective", i)
			if String(mission_obj.get("kind", "")) in ["recover", "rescue"]:
				# 护送类同样要把人质放到撤离区并等一物理帧，否则同帧送达判定必失败。
				if String(mission_obj.get("kind", "")) == "rescue":
					var escort_node: Variant = director.get("_escort").get("node", null)
					if escort_node != null and is_instance_valid(escort_node):
						(escort_node as Node3D).global_position = extraction_pos + Vector3(1.4, 0.2, 0)
					await get_tree().physics_frame
				director.call("_update_carry_returns")
				director.call("_complete_objective", i)
		# 第一个必做目标若也是取回/护送类，同样补一次送达。
		if first_required >= 0 and String((mission_objs[first_required] as Dictionary).get(
				"kind", "")) in ["recover", "rescue"]:
			player.global_position = extraction_pos
			director.call("_update_carry_returns")
			director.call("_complete_objective", first_required)
			player.global_position = extraction_pos
		var extraction_ok: bool = int(director.get("state")) == MissionDirectorScript.State.EXTRACTION
		player.global_position = extraction_pos
		var dwell := 0.0
		while dwell < 16.0 and not mission_ended_flag[0]:
			director.call("_update_extraction", 1.0)
			dwell += 1.0
		var mission_done: bool = mission_ended_flag[0] \
			and int(director.get("state")) == MissionDirectorScript.State.DONE
		if extraction_ok and mission_done:
			print("SMOKE: 撤离闭环 OK (%.0f 秒驻留)" % dwell)
		else:
			push_error("SMOKE: 撤离闭环异常 (extraction=%s done=%s ended=%s)" % [
				str(extraction_ok), str(mission_done), str(mission_ended_flag[0])])
			_fail()
		# 收尾：复位任务与标志，不把任务状态留给后续与场景重建。
		director.call("reset")
		GameState.mission_op = false
		if not bool(encounter_director.get("_active")):
			print("SMOKE: 任务中止复位遭遇导演 OK")
		else:
			push_error("SMOKE: 任务中止后遭遇导演仍在激活")
			_fail()

	# ---- Boss 战：兵种/派系参数 + 二阶段召唤 + 死亡清支援 ----
	# 参数表：by_kind / by_id 必须能命中，否则部署时 _resolve_faction_id()
	# 会静默回退成非正规军（看起来像“Boss 战开关没生效”）。
	var boss_def: Dictionary = EnemyTypes.by_kind("boss")
	var boss_faction: Dictionary = Factions.by_id("boss_squad")
	if String(boss_def.get("kind", "")) == "boss" \
			and float(boss_def.get("health", 0.0)) >= 400.0 \
			# 专属重机枪：单发 14、射速 0.16s/发，参数表必须跟着落地。
			and is_equal_approx(float(boss_def.get("damage", 0.0)), 14.0) \
			and is_equal_approx(float(boss_def.get("fire_interval", 0.0)), 0.16) \
			and not boss_faction.is_empty() \
			and Array(boss_faction.get("composition", [])).has("boss"):
		print("SMOKE: Boss 兵种/派系参数 OK (血量 %.0f / 单发 %.0f / 编制 %s)" % [
			float(boss_def["health"]), float(boss_def["damage"]), str(boss_faction["composition"])])
	else:
		push_error("SMOKE: Boss 参数表不合法")
		_fail()

	if squad and player and level:
		# 二阶段：血量压到 50%，跑几帧，应在 Boss 旁边刷出 2 名 support_of 指向它的敌人。
		var boss = squad.add_enemy("boss", player.global_position + Vector3(8, 0, 0))
		var before: int = squad.enemies.size()
		var supports_ok := false
		if boss != null:
			boss.health = boss.max_health * 0.5
			# 二阶段先进 1.2 秒的召唤读条（打够 8% 最大血可打断），读完才刷支援兵。
			# 这里故意不打断：等读条走完，再看那两名 support_of 指向 Boss 的兵。
			var cast_deadline := Time.get_ticks_msec() + 4000
			while not boss.is_casting_summon() and Time.get_ticks_msec() < cast_deadline:
				await get_tree().physics_frame
			while boss.is_casting_summon() and Time.get_ticks_msec() < cast_deadline:
				await get_tree().physics_frame
			for _i in 4:
				await get_tree().physics_frame
			var supports := 0
			for e in squad.enemies:
				if is_instance_valid(e) and int(e.get_meta("support_of", 0)) == boss.get_instance_id():
					supports += 1
			supports_ok = supports == 2
			print("SMOKE: Boss 二阶段召唤 %s (敌人 %d -> %d, 支援 %d)" % [
				"OK" if supports_ok else "异常", before, squad.enemies.size(), supports])
			if not supports_ok:
				push_error("SMOKE: Boss 二阶段没有刷出 2 名支援")
				_fail()
			# 专属皮：面具滤罐（2 黑罐 + 2 灰圈，共 4 个圆柱）+ 专属机枪必须在场。
			# 上骨（attach_loose_meshes）后节点路径会变，直接用 EnemyAgent 暴露的 head / _muzzle_marker 引用。
			var canisters := 0
			for child in boss.head.get_children():
					if child is MeshInstance3D and (child as MeshInstance3D).mesh is CylinderMesh:
						canisters += 1
			if canisters < 4:
				push_error("SMOKE: Boss 面具滤罐不足（%d 个圆柱）" % canisters)
				_fail()
			# 护甲覆盖：打上臂/身侧必须挡弹。旧表只护胸背肩腿，
			# 正面对枪时胳膊和身侧占目标一大半，所以 300 血也会“一碰就碎”。
			var boss_loadout = boss.get_loadout()
			var uncovered: Array[String] = []
			for part in ["chest", "back", "upper_arms", "left_side", "right_side", "thighs"]:
				if not boss_loadout.covers(part):
					uncovered.append(String(part))
			if uncovered.is_empty():
				print("SMOKE: Boss 护甲覆盖 OK（胸/背/上臂/身侧/大腿）")
			else:
				push_error("SMOKE: Boss 护甲没覆盖 %s" % str(uncovered))
				_fail()
			# 拟真强化件：电台背包 + 2 根天线 + 弹链。这三件是剪影上的识别特征。
			var radios: Array = boss.find_children("BossRadio", "MeshInstance3D", true, false)
			var antennas: Array = boss.find_children("BossAntenna*", "MeshInstance3D", true, false)
			var belts: Array = boss.find_children("BossBandolier", "", true, false)
			if radios.size() == 1 and antennas.size() == 2 and belts.size() == 1:
				print("SMOKE: Boss 电台/鞭状天线/弹链 OK")
			else:
				push_error("SMOKE: Boss 强化件缺失（电台 %d / 天线 %d / 弹链 %d）" % [
					radios.size(), antennas.size(), belts.size()])
				_fail()
			var boss_muzzle: Marker3D = boss._muzzle_marker
			if boss_muzzle == null or not is_instance_valid(boss_muzzle):
				push_error("SMOKE: Boss 专属机枪缺失（找不到 Muzzle）")
				_fail()
			else:
				# 专属枪 L = weapon_len + 0.25，枪口在 L*0.62 ≈ 0.59m；步枪只 0.42m，取 0.5 作分界。
				var gun_root := boss_muzzle.get_parent()
				var reach := boss_muzzle.global_position.distance_to(gun_root.global_position)
				if reach < 0.5:
					push_error("SMOKE: Boss 枪口伸出异常（%.2f m）" % reach)
					_fail()
		else:
			push_error("SMOKE: 无法创建 Boss")
			_fail()

		# 死亡：支援必须跟着消失，不能留残兵在地图上。
		if boss != null and supports_ok:
			var boss_id: int = boss.get_instance_id()
			boss._die()
			await get_tree().physics_frame
			var leftover := 0
			for e in squad.enemies:
				if is_instance_valid(e) and int(e.get_meta("support_of", 0)) == boss_id:
					leftover += 1
			if leftover == 0:
				print("SMOKE: Boss 死亡清支援 OK")
			else:
				push_error("SMOKE: Boss 死后仍有 %d 名支援残留" % leftover)
				_fail()

	# Boss 二阶段的迫击炮是异步的（读条 1.2 秒 + 前摇 4.5 秒 + 落地 0.6 秒）：
	# 等它落完再去测支援计数器，否则那 3 团烟会落进后面「2×3」的采样窗口。
	await get_tree().create_timer(7.5).timeout

	# ---- 骨骼绑定：每个活着的人形要有 7 根旧骨或 13 根全身蒙皮骨（含左右小腿），且上骨没让部件位移 ----
	if squad and not squad.enemies.is_empty():
		var rig_checked := 0
		var rig_ok := true
		var rig_detail := ""
		for e in squad.enemies:
			if not is_instance_valid(e) or e.is_dead():
				continue
			if e.rig == null or e.rig.skeleton == null:
				rig_ok = false
				rig_detail = "没有骨架"
				break
			var bone_count: int = e.rig.skeleton.get_bone_count()
			if bone_count != 7 and bone_count != 13:
				rig_ok = false
				rig_detail = "骨头数 %d（应为 7 或 13）" % bone_count
				break
			# 小腿骨必须在（真屈膝的折点）：5 根骨时小腿挂在大腿枢轴上，蹲下只能整条腿压短。
			if e.rig.skeleton.find_bone("shin_l") < 0 or e.rig.skeleton.find_bone("shin_r") < 0:
				rig_ok = false
				rig_detail = "没有小腿骨"
				break
			# 绑定检查要测「静止 rest 姿态」，不是走路/蹲姿/探头中的瞬时姿态：
			# 步态骨盆 sway、蹲姿髋下沉、lean 横移都会让髋/头相对 body_root 偏移几十厘米，
			# 那是动画不是绑定错误。先停物理、归零姿态再量，量完恢复，避免把正常动画判成失败。
			var was_physics: bool = e.is_physics_processing()
			e.set_physics_process(false)
			var saved_body_xf: Transform3D = e.body_root.transform
			var saved_crouch: float = e._crouch
			var saved_head_y: float = e.head.position.y if e.head != null else 0.0
			var rest_basis := Basis().scaled(Vector3.ONE * e.body_root.scale.x)
			e.body_root.transform = Transform3D(rest_basis, Vector3.ZERO)
			e._crouch = 0.0
			if e.rig != null:
				e.rig._swing = 0.0
				e.rig.set_crouch(0.0)
				e.rig.set_pelvis_sway(Vector3.ZERO)
				e.rig.set_spine(0.0, 0.0, 0.0)
				e.rig._apply_leg_pose(0.0, 0.0, 0.0, 0.0)
			if e.head != null:
				e.head.position.y = e._head_rest_y
			# 腿的枢轴应该还在 body 空间的 (−0.135, 0.95, 0) 点上：上骨不许挪模型。
			# 0.95 是拟真人形的髋关节高度（旧方盒模型是 0.8），改比例时同步这一处。
			var expect: Vector3 = e.body_root.global_transform * Vector3(-0.135, 0.95, 0)
			var leg_err: float = e.left_leg.global_position.distance_to(expect)
			# 头骨静止高度 1.56 米（體 1.15 + 颈 0.41），乘 body_scale。
			var expect_head: float = e.body_root.global_position.y + 1.56 * e.body_root.scale.y
			var head_err: float = absf(e.head.global_position.y - expect_head) if e.head != null else 99.0
			# 恢复现场：下一帧物理会重新写姿态，这里先把 transform/蹲姿/头高还原。
			e.body_root.transform = saved_body_xf
			e._crouch = saved_crouch
			if e.head != null:
				e.head.position.y = saved_head_y
			e.set_physics_process(was_physics)
			if leg_err > 0.05:
				rig_ok = false
				rig_detail = "左腿位移 %.2f 米" % leg_err
				break
			if head_err > 0.08:
				rig_ok = false
				rig_detail = "头部高度 %.2f（应 %.2f）" % [e.head.global_position.y, expect_head]
				break
			rig_checked += 1
		if rig_ok:
			print("SMOKE: 人形骨骼绑定 OK (%d 个角色 / 7 或 13 根骨)" % rig_checked)
		else:
			push_error("SMOKE: 骨骼绑定异常（%s）" % rig_detail)
			_fail()

		# 真屈膝：强制一个角色全蹲，大腿前摆要过 40°、小腿相对后折、鞋底还得贴地。
		# 只测一个角色（全量跑会把一屋子人的姿态都改掉），测完立刻还原。
		var knee_test: EnemyAgent = null
		for e in squad.enemies:
			if is_instance_valid(e) and not e.is_dead() and e.left_foot != null:
				knee_test = e
				break
		if knee_test != null and knee_test._head_rest_ready:
			var old_crouch: float = knee_test._crouch
			# 选中的可能是正在走路的兵：步态摆动会和蹲姿叠在同一根大腿骨上
			# （thigh = 蹲姿 θ + 摆动），能把 75° 的蹲姿吃掉几十度。先把摆幅清零再测。
			if knee_test.rig != null and knee_test.rig.skeleton != null:
				knee_test.rig._swing = 0.0
				knee_test.rig._apply_leg_pose(0.0, 0.0, 0.0, 0.0)
			# 先回到站姿跑一次，让 role 记录"站立时脚踝高度"这个闭环基准；
			# 否则第一次直接全蹲时基准是 INF，闭环校正不会生效。
			knee_test._crouch = 0.0
			knee_test._apply_crouch_pose()
			knee_test._crouch = 1.0
			knee_test._apply_crouch_pose()
			var skel: Skeleton3D = knee_test.rig.skeleton
			var thigh_deg := rad_to_deg(
				skel.get_bone_pose_rotation(skel.find_bone("thigh_l")).get_euler().x)
			var shin_deg := rad_to_deg(
				skel.get_bone_pose_rotation(skel.find_bone("shin_l")).get_euler().x)
			# 真正要验的是"蹲下以后脚没有陷进/浮出地面"。
			# 用脚踝节点相对角色的高度差，而不是脚部网格 AABB 的最低点：
			# 蹲下时脚掌会反转，AABB 的角点外扩本身就有几厘米，会把正常的姿势判成陷地。
			var crouch_sole := knee_test.left_foot.global_position.y - knee_test.global_position.y
			knee_test._crouch = 0.0
			knee_test._apply_crouch_pose()
			var stand_sole := knee_test.left_foot.global_position.y - knee_test.global_position.y
			knee_test._crouch = 1.0
			knee_test._apply_crouch_pose()
			var sole_gap := crouch_sole - stand_sole
			if thigh_deg > 40.0 and shin_deg < -thigh_deg and absf(sole_gap) < 0.03:
				print("SMOKE: 蹲姿真屈膝 OK (大腿 %.0f° / 小腿 %.0f° / 鞋底离地 %.3f 米)" % [
					thigh_deg, shin_deg, sole_gap])
			else:
				push_error("SMOKE: 蹲姿关节异常（大腿 %.1f° / 小腿 %.1f° / 鞋底离地 %.3f 米）" % [
					thigh_deg, shin_deg, sole_gap])
				_fail()
			knee_test._crouch = old_crouch
			knee_test._apply_crouch_pose()

		# 替身走同一条建模路径，但它每帧会写 UpperBody 的局部坐标。
		# 上骨之后那些坐标是相对骨点的，不能再叠加 1.15——曾因此整个人向上飘一米多。
		var RemotePlayerScript := preload("res://scripts/net/remote_player.gd")
		var proxy = RemotePlayerScript.new()
		add_child(proxy)
		proxy._lean = 0.0
		proxy._crouch = 0.0
		proxy._apply_pose()
		var proxy_upper: Node3D = proxy.find_child("UpperBody", true, false) as Node3D
		var upper_y: float = proxy_upper.global_position.y if proxy_upper != null else -99.0
		if proxy_upper != null and absf(upper_y - 1.15) < 0.08:
			print("SMOKE: 替身上骨后躯干高度 OK (y=%.2f)" % upper_y)
		else:
			push_error("SMOKE: 替身躯干高度异常 (y=%.2f，应为 1.15)" % upper_y)
			_fail()
		proxy.queue_free()

	# ---- 呼叫式支援：六发呼叫一次发完，效果沿一条时间线并发验收 ----
	# 五种支援各自维护独立计数器（烟团 / 导弹 / 补给箱 / 直升机发数 / 频闪器），
	# 所以不必一种一种串行等落地：发出后按「频闪器窗口」这条最长的时间线取数，
	# 顺路把迫击炮、补给、直升机、无 AoE 的断言一起收掉。
	# 旧写法串行等五次前摇共约 60 秒，是整份冒烟最大的一笔帧预算。
	if player and player.get_parent():
		var support_parent: Node = player.get_parent()
		# 落点故意选在玩家 60 米外，避免炸到本局测试用的敌人和玩家。
		var far: Vector3 = player.global_position + Vector3(60, 0, 0)
		# 直升机的盘旋圆心就是呼叫落点：四周摆 4 个血厚的诱饵，保证每一拍都有活靶。
		var heli_pos := Vector3(Support.HELI_ORBIT, 0.0, 0.0)
		var heli_baits := spawn_support_baits(support_parent, heli_pos, 12.0, 4)
		# 无 AoE 旁观者：进 remote_players（炮手只索敌 enemies），紧贴 0 号诱饵 2 米。
		# 它掉血只可能来自溅射，所以这一趟直升机顺便就把「无 AoE」验了，不再单独叫一次。
		var no_aoe_bystander := SmokeDummy.new(500.0)
		no_aoe_bystander.name = "HeliBystander"
		support_parent.add_child(no_aoe_bystander)
		no_aoe_bystander.add_to_group("remote_players")
		no_aoe_bystander.global_position = heli_pos + Vector3(14.0, 0.0, 0.0)
		var heli_health_before: float = no_aoe_bystander.health
		# 频闪器饵：给 1e6 血，免得被同一趟直升机当成最近目标打死后不再进侦察名单。
		var recon_bait := SmokeDummy.new(1.0e6)
		recon_bait.name = "ReconBait"
		support_parent.add_child(recon_bait)
		recon_bait.add_to_group("enemies")
		var drone_pos: Vector3 = player.global_position + Vector3(8, 0, 0)
		recon_bait.global_position = drone_pos

		# 支援时间线最长 20 秒：先冻住此刻所有敌人、并掐掉补刷预算。
		# 否则活着的敌人会在落点旁边开枪扔雷，"直升机无 AoE""冲击波音量恢复"
		# 这两条断言会被无关的破片/枪声污染（AI 的破片雷也能炸到 remote_players）。
		if squad:
			squad._reinforce_budget = 0
			for e in squad.enemies:
				if is_instance_valid(e):
					e.set_physics_process(false)
					e.set_process(false)

		# 1) 五种标记弹落地各自触发对应支援。落地到受理只隔一帧，断言不等前摇。
		var marker := Grenade.new()
		marker.kind = "marker_smoke"
		support_parent.add_child(marker)
		marker.global_position = far
		marker._explode()
		await get_tree().physics_frame
		if Support.last_call_kind == "mortar":
			print("SMOKE: 黄烟标记呼叫迫击炮 OK")
		else:
			push_error("SMOKE: 黄烟标记没有触发迫击炮 (kind=%s)" % Support.last_call_kind)
			_fail()

		# 导弹落点抬到玩家头顶 30 米：地面 16 米内没有别的目标，友伤遍历不会先撞上
		# 签名不兼容的 take_hit（TargetDummy 只收 2 个参数），玩家也在 30 米外，
		# 这一发不压音量，冲击波留给后面单独验。
		var high_pos: Vector3 = player.global_position + Vector3(0, 30, 0)
		var ir := Grenade.new()
		ir.kind = "marker_ir"
		support_parent.add_child(ir)
		ir.global_position = high_pos
		ir._explode()
		# 导弹友伤替身：远程玩家替身放在红外标记导弹落点 6 米处。
		# 这一发导弹本来就为「红外标记 → 导弹」发出，落点在 9.4 秒引爆，
		# 而这条时间线本来就跑到 13.6 秒，所以友伤断言不额外等一帧。
		var ff_dummy := SmokeDummy.new(400.0)
		ff_dummy.name = "MissileFriendlyFireDummy"
		support_parent.add_child(ff_dummy)
		ff_dummy.add_to_group("remote_players")
		ff_dummy.global_position = high_pos + Vector3(6, 0, 0)
		var ff_before: float = ff_dummy.health
		await get_tree().physics_frame
		if Support.last_call_kind == "missile":
			print("SMOKE: 红外标记呼叫导弹 OK")
		else:
			push_error("SMOKE: 红外标记没有触发导弹 (kind=%s)" % Support.last_call_kind)
			_fail()

		# 冷却：玩家侧第一次受理，紧接着第二次必须被拒。
		# 标记弹的 from_player 是 false（AI/Boss 也走这条路），不吃玩家冷却，所以这里必然受理。
		var first_ok: bool = Support.request_support("mortar", far, true)
		var second_ok: bool = Support.request_support("mortar", far, true)
		if first_ok and not second_ok:
			print("SMOKE: 支援呼叫冷却 OK (%.0f 秒)" % Support.PLAYER_COOLDOWN)
		else:
			push_error("SMOKE: 支援冷却失效 (first=%s second=%s)" % [str(first_ok), str(second_ok)])
			_fail()

		# 物资：绿烟 → 空投箱。
		var supply := Grenade.new()
		supply.kind = "marker_supply"
		support_parent.add_child(supply)
		supply.global_position = far + Vector3(0, 0, -10)
		supply._explode()
		await get_tree().physics_frame
		if Support.last_call_kind == "supply":
			print("SMOKE: 绿烟标记呼叫物资增援 OK")
		else:
			push_error("SMOKE: 绿烟标记没有触发物资增援 (kind=%s)" % Support.last_call_kind)
			_fail()

		# 直升机：蓝烟 → 绕着落点盘旋扫射，满 100 发（0.06 秒一发，8 秒上限）。
		var heli_mark := Grenade.new()
		heli_mark.kind = "marker_heli"
		support_parent.add_child(heli_mark)
		heli_mark.global_position = heli_pos
		heli_mark._explode()
		await get_tree().physics_frame
		if Support.last_call_kind == "heli":
			print("SMOKE: 蓝烟标记呼叫直升机扫射 OK")
		else:
			push_error("SMOKE: 蓝烟标记没有触发直升机 (kind=%s)" % Support.last_call_kind)
			_fail()
		var heli_before: int = Support.heli_rounds

		# 侦察：红外频闪标记 → 频闪器落地 10 秒，每 0.6 秒给 18 米内敌人打标。
		var drone_mark := Grenade.new()
		drone_mark.kind = "marker_ir_recon"
		support_parent.add_child(drone_mark)
		drone_mark.global_position = drone_pos
		drone_mark._explode()
		await get_tree().physics_frame
		if Support.last_call_kind == "drone":
			print("SMOKE: 红外侦察标记呼叫频闪器 OK")
		else:
			push_error("SMOKE: 侦察标记没有触发频闪器 (kind=%s)" % Support.last_call_kind)
			_fail()
		# 落点光柱已删：六发呼叫都已经进了前摇，场景里不许出现 SupportBeam。
		# 这里就在同一帧查（旧的 _spawn_marker_beam 是同步建节点），比等 0.3 秒更严。
		var beam_after_call = get_tree().current_scene.find_child("SupportBeam", true, false)
		if beam_after_call == null:
			print("SMOKE: 支援落点不生成光柱 OK (六发呼叫都没有 SupportBeam)")
		else:
			push_error("SMOKE: 支援呼叫仍然生成了 SupportBeam")
			_fail()

		var recon_start := Time.get_ticks_msec()
		var smokes_before_mortar: int = Support.mortar_smokes
		var strikes_before_mortar: int = Support.strike_count

		# 2) 迫击炮先取数：前摇 4.5 秒 + 曳光落地 ≈ 0.64 秒才起烟，两发呼叫共 6 团。
		#    导弹前摇收到 3 秒（+飞行 2.4 秒）会先于第 3 团烟引爆，strike_count 必然被顶起来，
		#    所以这里只验烟团数；"迫击炮本身不结算伤害"由 support_check 单独覆盖。
		var smoke_deadline := Time.get_ticks_msec() + 12000
		while Support.mortar_smokes - smokes_before_mortar < 2 * Support.MORTAR_SHELLS \
				and Time.get_ticks_msec() < smoke_deadline:
			await get_tree().create_timer(0.1).timeout
		var smokes_made: int = Support.mortar_smokes - smokes_before_mortar
		var strikes_made: int = Support.strike_count - strikes_before_mortar
		if smokes_made == 2 * Support.MORTAR_SHELLS:
			print("SMOKE: 迫击炮落点起烟 OK (%d 团烟 / 散布 %.0f 米 / 伤害结算 %d)" % [
				smokes_made, Support.MORTAR_SPREAD, strikes_made])
		else:
			push_error("SMOKE: 迫击炮烟雾异常 (烟 %d 团 / 期望 2×%d，伤害结算 %d)" % [
				smokes_made, Support.MORTAR_SHELLS, strikes_made])
			_fail()

		# 3) 无人机侦察：延迟 DRONE_DELAY + 进场 DRONE_FLY_IN + 转向 DRONE_TURN_IN 之后
		#    才激活侦察圈开始打标。等待上限按常量推导再留余量——旧的魔数 14 秒只比
		#    名义就位时间 9.4 秒多 4.6 秒，本机负载高时 tween/计时漂移会把首标顶出窗口
		#    （实测失败批整场 91 秒 vs 通过批 79 秒），属于测试时序 flaky，不是产品缺陷。
		var mark_deadline := Time.get_ticks_msec() + int(
			(Support.DRONE_DELAY + Support.DRONE_FLY_IN + Support.DRONE_TURN_IN + 8.0) * 1000.0)
		while Support.recon_mark_count() < 1 and Time.get_ticks_msec() < mark_deadline:
			await get_tree().create_timer(0.2).timeout
		if Support.recon_mark_count() >= 1 and recon_bait.get("recon_revealed") == true:
			print("SMOKE: 无人机侦察标敌 OK (%d 个亮标 / 累计打标 %d)" % [
				Support.recon_mark_count(), Support.drone_marks])
		else:
			push_error("SMOKE: 无人机没有标出任何敌人 (亮标 %d)" % Support.recon_mark_count())
			_fail()
		# 宽限：饵走出去（40 米 > DRONE_RADIUS）后 RECON_GRACE 秒内标记必须还挂着，
		#    过了宽限期才摘。检查点按常量取 40%/125%，不再用贴边的 1.2/3.7 魔数。
		# 宽限流程需要「出圈→等宽限→摘标」约 RECON_GRACE*1.25 秒，再加收队段
		#    回圈重挂的等待。侦察是单次呼叫（_run_drone_recon 跑完即收队，不自动重飞），
		#    若本机负载把首标顶到窗口尾部、剩余时间不够走完宽限+收队，就等本轮收队后
		#    用非玩家身份重新呼叫一架（from_player=false 不吃冷却/次数，与 Boss 呼叫同路），
		#    从新窗口起测。正常时序下首标 ~9.6 秒、窗口到 ~17.4 秒，本分支不会触发。
		var grace_need := Support.RECON_GRACE * 1.25 + 2.5
		var window_end := Support.DRONE_DELAY + Support.DRONE_FLY_IN \
			+ Support.DRONE_TURN_IN + Support.DRONE_DURATION
		if float(Time.get_ticks_msec() - recon_start) / 1000.0 + grace_need > window_end:
			var clear_wait := Time.get_ticks_msec() + int((Support.DRONE_DURATION + 6.0) * 1000.0)
			while (Support.drone_recon_active or Support.recon_mark_count() > 0) \
					and Time.get_ticks_msec() < clear_wait:
				await get_tree().create_timer(0.2).timeout
			recon_start = Time.get_ticks_msec()
			Support.request_support("drone", drone_pos, false)
			var remark_wait := Time.get_ticks_msec() + int(
				(Support.DRONE_DELAY + Support.DRONE_FLY_IN + Support.DRONE_TURN_IN + 8.0) * 1000.0)
			while Support.recon_mark_count() < 1 and Time.get_ticks_msec() < remark_wait:
				await get_tree().create_timer(0.2).timeout
		recon_bait.global_position = drone_pos + Vector3(40, 0, 0)
		await get_tree().create_timer(Support.RECON_GRACE * 0.4).timeout
		var grace_kept: bool = recon_bait.get("recon_revealed") == true
		await get_tree().create_timer(Support.RECON_GRACE * 0.85).timeout
		var grace_dropped: bool = recon_bait.get("recon_revealed") != true
		if grace_kept and grace_dropped:
			print("SMOKE: 无人机 %.0f 秒宽限 OK (出圈 %.1f 秒仍挂 / %.2f 秒已摘)" % [
				Support.RECON_GRACE, Support.RECON_GRACE * 0.4, Support.RECON_GRACE * 1.25])
		else:
			push_error("SMOKE: 无人机宽限异常 (%.1f 秒后仍挂=%s，%.2f 秒后已摘=%s)" % [
				Support.RECON_GRACE * 0.4, str(grace_kept), Support.RECON_GRACE * 1.25, str(grace_dropped)])
			_fail()

		# 4) 收队：饵走回圈内重新挂标，窗口到期时亮标必须全清。
		recon_bait.global_position = drone_pos
		await get_tree().create_timer(1.3).timeout
		var re_marked: bool = recon_bait.get("recon_revealed") == true
		# 窗口 = DRONE_DELAY + DRONE_FLY_IN + DRONE_TURN_IN + DRONE_DURATION + 1.6 余量。
		var recon_left := Support.DRONE_DELAY + Support.DRONE_FLY_IN + Support.DRONE_TURN_IN \
			+ Support.DRONE_DURATION + 1.6 - float(Time.get_ticks_msec() - recon_start) / 1000.0
		if recon_left > 0.0:
			await get_tree().create_timer(recon_left).timeout
		if Support.recon_mark_count() == 0 and recon_bait.get("recon_revealed") != true:
			print("SMOKE: 无人机收队清标 OK (窗口 %.0f 秒 / 回圈重挂=%s)" % [
				Support.DRONE_DURATION, str(re_marked)])
		else:
			push_error("SMOKE: 侦察窗口到期后仍有 %d 个亮标" % Support.recon_mark_count())
			_fail()

		# 5) 同一趟直升机：100 发打光 + 无 AoE（近弹 2 米的旁观者一滴血都不掉）。
		#    炮手循环是 0.06 秒一发，帧率抖动时可能还没打完：等到打满（或机体离场）再断言。
		#    进场时长由飞行模型积分决定（不再是常量），窗口给到 进场上限 + 扫射上限 + 余量。
		var heli_deadline := Time.get_ticks_msec() + int(
			(Support.HELI_APPROACH_MAX + Support.HELI_MAX_TIME + 15.0) * 1000.0)
		var heli_done := false
		while not heli_done and Time.get_ticks_msec() < heli_deadline:
			if Support.heli_rounds - heli_before >= Support.HELI_ROUNDS:
				heli_done = true
			elif Support.heli_rounds - heli_before > 0 					and get_tree().current_scene.find_child("SupportHeli", true, false) == null:
				heli_done = true
			if heli_done:
				break
			await get_tree().create_timer(0.2).timeout
		var heli_fired: int = Support.heli_rounds - heli_before
		var heli_health_after: float = no_aoe_bystander.health
		if heli_fired == Support.HELI_ROUNDS:
			print("SMOKE: 直升机扫射开火 OK (%d 发 / 上限 %.0f 秒)" % [
				heli_fired, Support.HELI_MAX_TIME])
		else:
			push_error("SMOKE: 直升机只打出 %d/%d 发" % [heli_fired, Support.HELI_ROUNDS])
			_fail()
		if heli_fired > 0 and is_equal_approx(heli_health_after, heli_health_before):
			print("SMOKE: 直升机无 AoE OK (落弹 %d 发 / 近弹处旁观者 %.0f → %.0f)" % [
				heli_fired, heli_health_before, heli_health_after])
		else:
			push_error("SMOKE: 直升机 AoE 判定异常 (%d 发落弹 / 旁观者 %.0f → %.0f)" % [
				heli_fired, heli_health_before, heli_health_after])
			_fail()

		# 6) 物资增援：补给箱 5.5 秒前摇，走到这里早该落箱了。
		if Support.supply_count > 0:
			print("SMOKE: 物资增援掉箱 OK (%d 箱)" % Support.supply_count)
		else:
			push_error("SMOKE: 物资增援没有生成空投箱")
			_fail()

		# 7) 走到前摇结束也不许冒出 SupportBeam（有人把光柱加回来的话这里会红）。
		var residue_beam = get_tree().current_scene.find_child("SupportBeam", true, false)
		if residue_beam == null:
			print("SMOKE: 支援全程无光柱 OK (前摇结束后仍无 SupportBeam)")
		else:
			push_error("SMOKE: 支援落点出现了 SupportBeam 节点")
			_fail()

		# 8) 导弹友伤：红外标记那发导弹落在替身 6 米内，替身必须掉血（旧实现只打 enemies 组）。
		var ff_taken: float = ff_before - ff_dummy.health
		if ff_taken > 0.0:
			print("SMOKE: 导弹友伤 OK (6 米内替身掉 %.0f 血)" % ff_taken)
		else:
			push_error("SMOKE: 导弹没有伤到 6 米内的替身 (血量 %.0f)" % ff_dummy.health)
			_fail()

		recon_bait.queue_free()
		ff_dummy.queue_free()
		no_aoe_bystander.queue_free()
		free_support_baits(heli_baits)
		await get_tree().process_frame

	# ---- Boss 战胜利：击毙 Boss 即结算，不用清空护卫与召唤支援 ----
	# 这是本轮修的核心问题：旧逻辑只有「全队清空」才算赢，而 Boss 半血召的
	# 2 名支援散在 15 米内，玩家把 Boss 打死后还得满地图找人，体感就是“打不赢”。
	if main and squad and player:
		var was_boss_mode: bool = GameState.boss_wars
		var settled_before: bool = bool(main._settled)
		GameState.boss_wars = true
		var boss_signal := [false]
		squad.boss_killed.connect(func() -> void: boss_signal[0] = true)
		var last_boss = squad.add_enemy("boss", player.global_position + Vector3(10, 0, 0))
		var victory_ok := false
		if last_boss != null:
			last_boss.take_damage(last_boss.max_health + 10.0)
			await get_tree().create_timer(0.4).timeout
			victory_ok = boss_signal[0]
		if victory_ok:
			print("SMOKE: Boss 阵亡发信号 OK")
		else:
			push_error("SMOKE: 击毙 Boss 没有发出 boss_killed 信号")
			_fail()
		# 主场景已经结算过（比如前面的任务测试）就不再断言结算，只验信号。
		if not settled_before and victory_ok:
			if bool(main._settled):
				print("SMOKE: Boss 击毙即胜利 OK")
			else:
				push_error("SMOKE: 击毙 Boss 后没有结算")
				_fail()
		GameState.boss_wars = was_boss_mode

	# ---- 支援强化：携带上限看胸挂 / 携带扣速 / 投掷扣数 / 前摇各不相同 / HUD 有显示 ----
	if player:
		var old_rig := String(GameState.player_loadout.rig_id)
		var limits := {}
		for rig in ["rig_none", "rig_light", "rig_heavy"]:
			GameState.player_loadout.rig_id = String(rig)
			limits[String(rig)] = GameState.support_carry_limit()
		GameState.player_loadout.rig_id = old_rig
		var limit_none: int = int(limits.get("rig_none", 0))
		var limit_light: int = int(limits.get("rig_light", 0))
		var limit_heavy: int = int(limits.get("rig_heavy", 0))
		if limit_none == 1 and limit_light == 4 and limit_heavy == 8:
			print("SMOKE: 支援携带上限随胸挂 OK (无 1 / 轻 4 / 重 8)")
		else:
			push_error("SMOKE: 携带上限与胸挂不一致 %s" % str(limits))
			_fail()

		# 带得多三项一起降：每多一枚 -4%，8 枚为 0.72；1 枚不罚。
		var sp1 := 0.0
		var sp8 := 0.0
		GameState.player_loadout.rig_id = "rig_heavy"
		GameState.set_support_carry(1)
		sp1 = GameState.support_carry_load_mult()
		GameState.set_support_carry(8)
		sp8 = GameState.support_carry_load_mult()
		GameState.player_loadout.rig_id = old_rig
		if is_equal_approx(sp1, 1.0) and is_equal_approx(sp8, 0.72) and sp8 < sp1:
			print("SMOKE: 支援携带扣速 OK (1 枚 %.2f / 8 枚 %.2f)" % [sp1, sp8])
		else:
			push_error("SMOKE: 携带扣速异常 (1 枚 %.2f / 8 枚 %.2f)" % [sp1, sp8])
			_fail()

		# 按弹种分别扣减：投一枚只少那一种，别种不受影响。
		GameState.set_support_carry(2)
		player._support_left = {"marker_smoke": 1, "marker_heli": 1}
		player._support_init = true
		player._consume_support("marker_smoke")
		var after_one: int = player.support_left_for("marker_heli")
		var total_left: int = player.support_left()
		player._consume_support("marker_heli")
		var empty_ok: bool = player.support_left() == 0
		player._support_init = false
		if after_one == 1 and total_left == 1 and empty_ok:
			print("SMOKE: 支援投掷按弹种扣携带数 OK (heli 仍 1，投完归 0)")
		else:
			push_error("SMOKE: 携带数扣减异常 (heli %d / 合 %d)" % [after_one, total_left])
			_fail()

		# 前摇：每种支援必须各不相同，否则「每种前摇不一样」就没落地。
		# 数量跟着 LEAD_TIMES 走，以后加支援不用再回来改这个数字。
		var leads := {}
		for kind in Support.LEAD_TIMES.keys():
			leads[float(Support.LEAD_TIMES[kind])] = true
		if leads.size() == Support.LEAD_TIMES.size():
			print("SMOKE: %d 种支援前摇各不相同 OK (%s)" % [Support.LEAD_TIMES.size(), str(Support.LEAD_TIMES)])
		else:
			push_error("SMOKE: 支援前摇有重复 %s" % str(Support.LEAD_TIMES))
			_fail()

		# HUD 必须能显示当前选中的是哪一种。
		var hud_node = main.get_node_or_null("HUD")
		if hud_node != null:
			GameState.owned_supports["marker_heli"] = true
			player.support_marker = "marker_heli"
			# 上面把携带数投到 0 了，HUD 断言要看「有余量」的那种文案，先补回一枚。
			player._support_left = {"marker_heli": 1}
			player._support_init = true
			hud_node.call("_refresh_support_label")
			var hud_text := String(hud_node._support_label.text)
			if hud_text.contains("支援") and hud_text.contains("直升机"):
				print("SMOKE: HUD 显示当前支援弹 OK (%s)" % hud_text)
			else:
				push_error("SMOKE: HUD 没显示当前支援弹 (%s)" % hud_text)
				_fail()
			player.support_marker = ""

	# ---- 支援升级：3 发迫击炮 / 五种标记弹模型 / 导弹模型尾烟 / 配弹守恒 ----
	if player and player.get_parent():
		# 1) 迫击炮：一次呼叫正好 +3 团烟、0 次伤害结算。
		#    导弹前摇改成 3 秒后不能再与迫击炮"同时发、一起等"——
		#    导弹会先于第三团烟引爆，把 strike_count 顶起来，所以先单独等完这 3 团烟再叫导弹。
		#    先等上一段那发导弹落地，否则它会在取数窗口里引爆。
		var clear_deadline := Time.get_ticks_msec() + 5000
		var missile_gone := get_tree().current_scene.find_child("SupportMissile", true, false) == null
		while not missile_gone and Time.get_ticks_msec() < clear_deadline:
			await get_tree().create_timer(0.15).timeout
			missile_gone = get_tree().current_scene.find_child("SupportMissile", true, false) == null
		var before_mortar: int = Support.mortar_smokes
		var before_mortar_strikes: int = Support.strike_count
		var mortar_pos: Vector3 = player.global_position + Vector3(-70, 0, 0)
		var mortar_ok: bool = Support.request_support("mortar", mortar_pos, false)
		if not mortar_ok:
			push_error("SMOKE: 迫击炮呼叫被拒")
			_fail()
		# 等这一发迫击炮的 3 团烟全部落地：前摇 4.5 + 空中 0.64 + 弹间 2×0.85 ≈ 6.9 秒。
		# 此刻导弹还没呼叫，strike_count 的增量只可能来自别处，判"0 伤害结算"是干净的。
		var mortar_deadline := Time.get_ticks_msec() + 12000
		while Support.mortar_smokes - before_mortar < Support.MORTAR_SHELLS \
				and Time.get_ticks_msec() < mortar_deadline:
			await get_tree().create_timer(0.1).timeout
		var smokes := Support.mortar_smokes - before_mortar
		var mortar_strikes := Support.strike_count - before_mortar_strikes
		if smokes == Support.MORTAR_SHELLS and mortar_strikes == 0:
			print("SMOKE: 迫击炮 3 发烟雾弹急袭 OK (散布 %.0f 米 / 伤害结算 %d)" % [
				Support.MORTAR_SPREAD, mortar_strikes])
		else:
			push_error("SMOKE: 迫击炮烟团数不对 (烟 %d / 期望 %d，伤害结算 %d)" % [
				smokes, Support.MORTAR_SHELLS, mortar_strikes])
			_fail()

		# 2) 导弹：飞行中出现模型 + 尾烟，落点引爆；顺手验冲击波（友伤在上一段验过）。
		#    落点压到玩家 5 米内：只有 16 米半径内的本地玩家才吃「HUD 模糊 + 降音」。
		#    导弹友伤对玩家是实打实的，先把血量抬高，别让这一发把玩家炸死。
		var before_missile: int = Support.strike_count
		var saved_blood: float = player.blood
		player.blood = player.MAX_BLOOD
		var missile_pos: Vector3 = player.global_position + Vector3(0, 0, -5)
		if Support.request_support("missile", missile_pos, false):
			# 倒计时 3 秒 + 飞行 2.4 秒；3.5 秒时先验飞行中的模型与尾烟。
			await get_tree().create_timer(Support.MISSILE_DELAY + 0.5).timeout
			var missile := get_tree().current_scene.find_child("SupportMissile", true, false)
			var trail := get_tree().current_scene.find_child("MissileTrail", true, false)
			if missile is Node3D and trail is GPUParticles3D:
				print("SMOKE: 导弹模型与尾烟 OK")
			else:
				push_error("SMOKE: 导弹模型/尾烟缺失 (missile=%s trail=%s)" % [
					str(missile != null), str(trail != null)])
				_fail()
			# 引爆：轮询 strike_count 增加。以前用「duck 掉下 1.0」当起爆信号，
			# 但上一段那发导弹的残余压低会让循环一进去就退出，于是判定成没引爆。
			var boom_deadline := Time.get_ticks_msec() + 12000
			while Support.strike_count <= before_missile and Time.get_ticks_msec() < boom_deadline:
				await get_tree().create_timer(0.1).timeout
			if Support.strike_count > before_missile:
				print("SMOKE: 导弹落点引爆 OK")
			else:
				push_error("SMOKE: 导弹没有引爆")
				_fail()
			# 冲击波：落点 5 米内的本地玩家必须被压低音量（HUD 模糊走同一条距离衰减）。
			# 起爆与 _apply_shockwave 是同一次同步调用，这里再等一帧让音量刷新落地。
			await get_tree().process_frame
			var duck_on_hit: float = Sfx.duck_linear
			if duck_on_hit < 1.0:
				print("SMOKE: 导弹冲击波压低音量 OK (duck %.2f)" % duck_on_hit)
			else:
				push_error("SMOKE: 导弹起爆没有产生冲击波 (duck %.2f)" % duck_on_hit)
				_fail()
			# 恢复靠 Sfx._process 线性回 1.0（headless 也跑）：压多久由距离决定，
			# 5 米处约 1.1 秒。给 4 秒窗口轮询，证明它不是永久压低
			# （上一发导弹的残余压低可能正好叠在窗口开头，固定 2 秒会偶发误判）。
			var recover_deadline := Time.get_ticks_msec() + 4000
			var duck_back: float = Sfx.duck_linear
			while duck_back <= 0.9 and Time.get_ticks_msec() < recover_deadline:
				await get_tree().create_timer(0.1).timeout
				duck_back = Sfx.duck_linear
			if duck_back > 0.9:
				print("SMOKE: 冲击波音量恢复 OK (duck %.2f)" % duck_back)
			else:
				push_error("SMOKE: 冲击波压低没有恢复 (4 秒后 duck %.2f)" % duck_back)
				_fail()
		else:
			push_error("SMOKE: 导弹呼叫被拒")
			_fail()
		# 还原玩家状态：后面还要用这个玩家跑 V 模式等用例。
		player.blood = saved_blood
		player.bleeding = false
		player.pain = 0.0

		# 4) 补给箱配弹：弹种取玩家主武器口径，联机平分后总量守恒。
		var ammo_script = load("res://scripts/game/airdrop_manager.gd")
		if ammo_script != null:
			var old_ids := GameState.deployed_weapon_ids.duplicate()
			GameState.deployed_weapon_ids = ["akm"] as Array[String]
			var supply_mgr = ammo_script.new()
			var calibers: Array = supply_mgr.deployed_calibers()
			var single: Array = supply_mgr._roll_loot(calibers, 1)

			# 箱里至少要有一堆散装弹是玩家自己的口径（akm → 7.62×39）。
			var caliber_matched := false
			for entry: Dictionary in single:
				var lid := String(entry.get("id", ""))
				if Items.is_ammo(lid) and calibers.has(lid):
					caliber_matched = true
			# 总量守恒要验同一个数额的平分结果。_roll_loot 每次内容都不同，
			# 拿两次独立掷骰比总量必然不等，那样断言的是随机数不是守恒。
			var rng_split := RandomNumberGenerator.new()
			rng_split.seed = 12345
			var split_out: Array = []
			supply_mgr._add_ammo_split(split_out, "ammo_556_m855", 100, 2, rng_split)
			var split_total := 0
			for entry: Dictionary in split_out:
				split_total += int(entry.get("count", 0))
			var only_ammo := func(loot: Array) -> int:
				var total := 0
				for entry: Dictionary in loot:
					if Items.is_ammo(String(entry.get("id", ""))):
						total += int(entry.get("count", 0))
				return total
			var solo_rounds: int = only_ammo.call(single)
			var duo_rounds := split_total
			if caliber_matched and solo_rounds > 0 and split_out.size() == 2 and split_total == 100:
				print("SMOKE: 补给箱配弹与平分守恒 OK (弹种 %s / %d 发)" % [str(calibers), solo_rounds])
			else:
				push_error("SMOKE: 补给箱配弹异常 (caliber_ok=%s 单人=%d 双人=%d)" % [
					str(caliber_matched), solo_rounds, duo_rounds])
				_fail()
			supply_mgr.free()
			GameState.deployed_weapon_ids = old_ids

		# 5) V 键投掷：买断的标记弹能成为当前投掷物，没买断的不能。
		var smoke_owned: bool = GameState.support_owned("marker_smoke")
		# V 键能切到的是「买断 + 升级树点过」，直接把 owned 置真不够：sup_heli 节点也得点。
		GameState.owned_supports["marker_heli"] = true
		if not GameState.profile.has("sup_heli"):
			GameState.profile.unlocked.append("sup_heli")
		var owned_list: Array[String] = GameState.owned_support_ids()
		player.support_marker = "marker_heli"
		var current: String = player._current_throwable_id()
		player.support_marker = ""
		if smoke_owned and owned_list.has("marker_heli") and current == "marker_heli":
			print("SMOKE: V 键支援弹切换 OK (%d 种已拥有)" % owned_list.size())
		else:
			push_error("SMOKE: 支援弹切换异常 (owned=%s current=%s)" % [
				str(owned_list), current])
			_fail()

		# 6) 支援重做后的回归：旧 id 清干净 / 直升机无 AoE / 导弹有友伤 / V 两套池来回切。
		# a) 侦察弹改名 marker_ir_recon 后，三个引用它的文件里不许再出现旧 id。
		var stale_refs: Array[String] = []
		for path in ["res://scripts/combat/grenade.gd", "res://scripts/items/marker_models.gd",
				"res://scripts/game/game_state.gd"]:
			var f := FileAccess.open(String(path), FileAccess.READ)
			if f == null:
				stale_refs.append("%s 打不开" % String(path))
				continue
			var text := f.get_as_text()
			f.close()
			if text.contains("marker_drone"):
				stale_refs.append(String(path))
		if stale_refs.is_empty():
			print("SMOKE: 旧标记弹 id 无残留 OK (marker_drone 已从 3 个文件清除)")
		else:
			push_error("SMOKE: 还有文件在引用 marker_drone (%s)" % str(stale_refs))
			_fail()

		# e) V 模式：手雷模式返回的是 THROW_IDS 里的东西；支援模式返回的必须是
		#    已买断的标记弹，且 _toggle_throw_mode() 能来回切不串池。
		var orig_mode: int = player.throw_mode
		var orig_marker := String(player.support_marker)
		GameState.owned_supports["marker_heli"] = true
		player.throw_mode = Player.ThrowMode.THROWABLE
		player.support_marker = ""
		var throwable_id: String = player._current_throwable_id()
		var throwable_in_pool: bool = Player.THROW_IDS.has(throwable_id)
		# 从支援模式起手，连切两次：支援 → 手雷 → 支援，两套池各自记住自己的选择。
		player.throw_mode = Player.ThrowMode.SUPPORT_MARKER
		player._toggle_throw_mode()
		var back_id: String = player._current_throwable_id()
		var back_is_throwable: bool = player.throw_mode == Player.ThrowMode.THROWABLE
		player._toggle_throw_mode()
		var support_id: String = player._current_throwable_id()
		var owned_now: Array[String] = GameState.owned_support_ids()
		var in_support: bool = player.throw_mode == Player.ThrowMode.SUPPORT_MARKER
		if throwable_in_pool and back_is_throwable and Player.THROW_IDS.has(back_id) \
				and in_support and owned_now.has(support_id):
			print("SMOKE: V 模式两套投掷池来回切 OK (手雷 %s / 支援 %s / 已拥有 %d 种)" % [
				back_id, support_id, owned_now.size()])
		else:
			push_error("SMOKE: V 模式切换异常 (手雷池=%s 手雷=%s 支援=%s 支援模式=%s 已拥有=%s)" % [
				str(throwable_in_pool), back_id, support_id, str(in_support), str(owned_now)])
			_fail()
		player.support_marker = orig_marker
		player.throw_mode = orig_mode

	print("SMOKE: 用时 %.1f 秒 / 帧 %d" % [Time.get_ticks_msec() / 1000.0,
		Engine.get_process_frames()])
	print("SMOKE: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)


func commander_missing(squad) -> bool:
	if squad.commander == null:
		return true
	return not squad.is_leader_alive()


## 冒烟用假目标：只实现支援/侦察判定会用到的那几个接口（is_alive / take_hit）。
## 给上百万血时就能当永不死的话靶，专门用来验「附近的人会不会被 AoE 溅射」。
## recon_revealed 是侦察无人机打亮标时写的属性，真敌人身上也有同名字段。
class SmokeDummy extends Node3D:
	var health := 100.0
	var recon_revealed := false
	var damage_taken := 0.0
	var hit_count := 0

	func _init(start_health := 100.0) -> void:
		health = start_health

	func is_alive() -> bool:
		return health > 0.0

	func is_dead() -> bool:
		return health <= 0.0

	func take_hit(amount: float, _part: String = "chest", _dir: Vector3 = Vector3.UP) -> void:
		hit_count += 1
		damage_taken += amount
		health -= amount

	func take_damage(amount: float, _dir: Vector3 = Vector3.UP) -> void:
		take_hit(amount)


## 在 pos 周围摆 count 个属于 enemies 组的假目标，返回它们供清理。
## 直升机炮手只打 30 米内最近的一个活靶：机体在半径 15 米、高度 26 米的圆上飞，
## 所以单个假目标会有大段时间超出 30 米（圆心到盘旋点恰好 30.02 米），摆一圈才够用。
func spawn_support_baits(parent: Node, pos: Vector3, radius: float, count: int,
		hp := 1.0e6) -> Array:
	var out: Array = []
	for i in count:
		var angle := TAU * float(i) / float(maxi(1, count))
		var bait := SmokeDummy.new(hp)
		bait.name = "SupportBait%d" % i
		parent.add_child(bait)
		bait.add_to_group("enemies")
		bait.global_position = pos + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		out.append(bait)
	return out


func free_support_baits(baits: Array) -> void:
	for bait in baits:
		if is_instance_valid(bait):
			bait.queue_free()

## 空投清单快照：把一箱内容按类别数出来，供冒烟断言用。
## stamp 写进管理器的 _elapsed —— 时间档只有这一个输入，所以测试能确定性地跨档。
func _airdrop_snapshot(manager, calibers: Array, stamp: float) -> Dictionary:
	manager._elapsed = stamp
	var loot: Array = manager._roll_loot(calibers, 1)
	var snap := {
		"weapons": [],
		"max_weapon_price": 0,
		"optic_prices": [],
		"max_optic_price": 0,
		"nvg": 0,
		"thermal": 0,
		"markers": 0,
		"advanced": 0,
		"armor": 0,
		"medical": 0,
		"throwables": 0,
		"rounds": {},
		"total": loot.size(),
	}
	for entry: Dictionary in loot:
		var id := String(entry.get("id", ""))
		var count := int(entry.get("count", 0))
		if id == "optic_nvg":
			snap["nvg"] = int(snap["nvg"]) + 1
			continue
		if id == "optic_thermal":
			snap["thermal"] = int(snap["thermal"]) + 1
			continue
		if id.begins_with("marker_"):
			snap["markers"] = int(snap["markers"]) + 1
			continue
		var weapon = WeaponDefs.by_id(id)
		if weapon != null:
			(snap["weapons"] as Array).append(id)
			snap["max_weapon_price"] = maxi(int(snap["max_weapon_price"]), int(weapon.price))
			continue
		var att := Items.attachment(id)
		if not att.is_empty():
			if String(att.get("slot", "")) == "optic":
				(snap["optic_prices"] as Array).append(int(att.get("price", 0)))
				snap["max_optic_price"] = maxi(int(snap["max_optic_price"]),
					int(att.get("price", 0)))
			continue
		if not Items.armor_carrier(id).is_empty() or not Items.helmet_def(id).is_empty() \
				or not Items.mask_def(id).is_empty() or not Items.headset_def(id).is_empty():
			snap["armor"] = int(snap["armor"]) + 1
			continue
		if id in ["grenade", "smoke", "flash"]:
			snap["throwables"] = int(snap["throwables"]) + 1
			continue
		if not Items.consumable(id).is_empty():
			snap["medical"] = int(snap["medical"]) + 1
			continue
		if Items.is_ammo(id):
			var adef := Items.ammo(id)
			if float(adef.get("armor_pen", 0.0)) >= 0.30 \
					or float(adef.get("damage_mult", 1.0)) >= 1.2:
				snap["advanced"] = int(snap["advanced"]) + 1
			var rounds: Dictionary = snap["rounds"]
			rounds[id] = int(rounds.get(id, 0)) + count
	return snap


## 节点下所有 MeshInstance3D 的最低世界 y：用来验「蹲下去鞋底还在地面」。
func _mesh_bottom(node: Node3D) -> float:
	var low := INF
	for child in node.get_children():
		if child is MeshInstance3D:
			var mesh_inst := child as MeshInstance3D
			if mesh_inst.mesh == null:
				continue
			var aabb := mesh_inst.get_aabb()
			var xf := mesh_inst.global_transform
			for i in 8:
				low = minf(low, (xf * aabb.get_endpoint(i)).y)
		else:
			if child is Node3D:
				low = minf(low, _mesh_bottom(child as Node3D))
	return low

func _fail() -> void:
	failures += 1
	var st := get_stack()
	var line := -1
	if st.size() > 1:
		line = int(st[1].get("line", -1))
	var cond := ""
	if line > 0:
		var f := FileAccess.open("res://dev/smoke.gd", FileAccess.READ)
		if f != null:
			var all := f.get_as_text().split("\n")
			var parts: Array[String] = []
			var i := maxi(0, line - 4)
			while i < mini(all.size(), line - 1):
				var s := all[i].strip_edges()
				if s != "":
					parts.append(s)
				i += 1
			cond = " / ".join(parts)
	print("SMOKE: 失败点 第%d行: %s" % [line, cond])
