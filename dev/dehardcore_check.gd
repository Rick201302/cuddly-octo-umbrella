extends Node

## 去硬核默认玩法自检：单一血条、默认无伤势/体力惩罚、手点配装与硬核模式回切。
## 用法: godot --headless --path . res://dev/dehardcore_check.tscn

var _ok := 0
var _fail := 0


func _first_enabled_button(root: Node) -> Button:
	if root == null:
		return null
	for c in root.get_children():
		if c is Button and not (c as Button).disabled:
			return c as Button
		var found := _first_enabled_button(c)
		if found != null:
			return found
	return null


func _expect(label: String, cond: bool, detail: Variant = "") -> void:
	if cond:
		_ok += 1
		print("DEHARDCORE OK   %s" % label)
	else:
		_fail += 1
		print("DEHARDCORE FAIL %s (%s)" % [label, str(detail)])


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_hardcore_mode(false)
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().create_timer(1.2).timeout
	var console: DebugConsole = main.get_node_or_null("DebugConsole")
	var player: Player = main.get_node_or_null("Player")
	_expect("主场景有终端与玩家", console != null and player != null)
	_expect("默认关闭硬核", not GameState.hardcore_mode and not player.is_hardcore())

	# 默认非硬核：护甲后只扣单一血条，不产生出血/骨折/部位损伤/体力消耗。
	player.apply_hardcore_mode(false)
	GameState.test_invincible = false
	player.blood = player.MAX_BLOOD
	player.stamina = 0.0
	player._update_stamina(0.1, true)
	_expect("非硬核体力自动回满", is_equal_approx(player.stamina, player.max_stamina), player.stamina)
	player.take_hit(120.0, "leg_l")
	_expect("非硬核扣血按单一血条", player.blood < player.MAX_BLOOD and player.blood > 0.0, player.blood)
	_expect("非硬核不产生出血/骨折/疼痛", not player.bleeding and not player.fracture and is_zero_approx(player.pain))
	var parts_ok := true
	for zone in Player.PART_ZONES:
		if float(player.part_hp.get(zone, 0.0)) < Player.PART_MAX:
			parts_ok = false
	_expect("非硬核不伤七部位", parts_ok and is_equal_approx(player.limb_leg, Player.LIMB_MAX))

	# 非硬核头部倍率：临时换成空配装绕开概率格挡；零向量来向不触发盾牌。
	var saved_loadout: Loadout = GameState.player_loadout
	GameState.player_loadout = Loadout.new()
	var head_loss := 100.0 * 1.3 * Player.BLOOD_PER_DAMAGE
	var body_loss := 100.0 * Player.BLOOD_PER_DAMAGE
	player.blood = player.MAX_BLOOD
	player.take_damage(100.0, false, "head")
	_expect("非硬核直接头部命中扣 2600 血", is_equal_approx(player.MAX_BLOOD - player.blood, head_loss), player.blood)
	player.blood = player.MAX_BLOOD
	player.take_damage(100.0, false, "thorax")
	_expect("非硬核直接非头部命中扣 2000 血", is_equal_approx(player.MAX_BLOOD - player.blood, body_loss), player.blood)
	player.blood = player.MAX_BLOOD
	player.take_damage(100.0, false, "")
	_expect("非硬核无部位伤害扣 2000 血", is_equal_approx(player.MAX_BLOOD - player.blood, body_loss), player.blood)
	player.blood = player.MAX_BLOOD
	player.take_hit(100.0, "leg_l")
	_expect("非硬核受击非头部扣 2000 血", is_equal_approx(player.MAX_BLOOD - player.blood, body_loss), player.blood)
	player.blood = player.MAX_BLOOD
	player.take_hit(100.0, "head")
	_expect("非硬核受击头部扣 2600 血", is_equal_approx(player.MAX_BLOOD - player.blood, head_loss), player.blood)
	player.blood = player.MAX_BLOOD
	player.take_hit(100.0, "face")
	_expect("非硬核受击面罩别名算头部", is_equal_approx(player.MAX_BLOOD - player.blood, head_loss), player.blood)
	player.blood = player.MAX_BLOOD
	player.take_damage(100.0, false, "face")
	_expect("非硬核直接面罩别名算头部", is_equal_approx(player.MAX_BLOOD - player.blood, head_loss), player.blood)
	GameState.player_loadout = saved_loadout
	player.blood = player.MAX_BLOOD

	# 终端：未解锁一律静默；debug 后 hardcore on/off 可反复调回。
	console._on_submit("hardcore off")
	_expect("未解锁不能关闭/开启硬核", not console._unlocked and not GameState.hardcore_mode and console._lines.is_empty())
	console._on_submit("debug")
	_expect("debug 静默解锁", console._unlocked and console._lines.is_empty() and GameState.cheat_mode)
	console._on_submit("hardcore on")
	_expect("控制台开启硬核恢复七部位", GameState.hardcore_mode and player.is_hardcore())
	player.blood = player.MAX_BLOOD
	player._bleed_roll_done = true
	player.take_damage(10.0, false, "head")
	player._bleed_roll_done = false
	_expect("硬核头部仍按部位倍率 2.2", is_equal_approx(player.MAX_BLOOD - player.blood, 10.0 * 2.2 * Player.BLOOD_PER_DAMAGE) and is_equal_approx(float(player.part_hp.get("head", 0.0)), Player.PART_MAX - 10.0 * 2.2), "blood=%s part=%s" % [str(player.blood), str(player.part_hp)])
	player.blood = player.MAX_BLOOD
	player.take_damage(50.0, false, "leg_l")
	_expect("硬核下部位受伤", float(player.part_hp.get("leg_l", 0.0)) < Player.PART_MAX, player.part_hp)
	console._on_submit("hardcore off")
	_expect("控制台关闭硬核清空伤势", not GameState.hardcore_mode and not player.is_hardcore() and not player.bleeding and not player.fracture and is_zero_approx(player.pain))
	console._on_submit("hardcore")
	_expect("hardcore 无参切换开启", GameState.hardcore_mode and player.is_hardcore())
	console._on_submit("hardcore off")
	_expect("hardcore off 恢复默认", not GameState.hardcore_mode and not player.is_hardcore())
	console._on_submit("help")
	var help_has := false
	for line in console._lines:
		if String(line).contains("hardcore"):
			help_has = true
	_expect("help 列出 hardcore", help_has)

	# 配装界面：默认手点，硬核切回双盘网格。
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	await get_tree().process_frame
	ds._loadout_ids = {"large1": "", "large2": "", "sidearm": ""}
	ds.call("_sync_deployed_weapons")
	ds.call("_build")
	ds.call("_set_tab", "weapons")
	await get_tree().process_frame
	await get_tree().process_frame
	var tabs: Dictionary = ds.get("_tab_buttons")
	var gear_btn := tabs.get("gear") as Button
	var supply_btn := tabs.get("supplies") as Button
	_expect("默认显示装备/物资页签", gear_btn != null and gear_btn.visible and supply_btn != null and supply_btn.visible)
	_expect("默认武器页为手点列表（无仓库双盘）", ds._weapon_list_scroll != null and ds._weapon_page_scroll == null and ds._stash_view == null, "list=%s page=%s stash=%s" % [str(ds._weapon_list_scroll), str(ds._weapon_page_scroll), str(ds._stash_view)])
	# 手点武器卡：点击列表里第一张可用枪卡后应直接装备该槽位，仍保持手点列表。
	var first_card: Button = _first_enabled_button(ds._weapon_list_scroll)
	_expect("手点武器列表有可点枪卡", first_card != null)
	if first_card != null:
		first_card.pressed.emit()
		await get_tree().process_frame
	var picked_wide := String(ds._loadout_ids.get("large1", ""))
	_expect("点枪卡直接装备到主武器 1", picked_wide != "" and GameState.weapon_available(picked_wide), picked_wide)
	_expect("装备后仍为手点列表（无仓库双盘）", ds._weapon_list_scroll != null and ds._weapon_page_scroll == null and ds._stash_view == null)
	ds.call("_set_subtab", "sidearm")
	await get_tree().process_frame
	_expect("点顶部槽位切到副武器", ds._weapon_slot == "sidearm" and ds._weapon_list_scroll != null, ds._weapon_slot)
	ds.call("_set_subtab", "large1")
	await get_tree().process_frame
	ds.call("_set_tab", "gear")
	await get_tree().process_frame
	_expect("默认装备页可正常切换构建", ds._tab == "gear" and ds._content.get_child_count() > 0)
	ds.call("_set_subtab", "protection")
	await get_tree().process_frame
	_expect("装备-防护页可切换构建", ds._current_subtab() == "protection" and ds._content.get_child_count() > 0)
	ds.call("_set_subtab", "carry")
	await get_tree().process_frame
	_expect("装备-携行页可切换构建", ds._current_subtab() == "carry" and ds._content.get_child_count() > 0)
	ds.call("_set_tab", "supplies")
	await get_tree().process_frame
	_expect("物资页可打开构建", ds._tab == "supplies" and ds._content.get_child_count() > 0)
	ds.call("_set_subtab", "medical")
	await get_tree().process_frame
	_expect("物资-医疗页可切换构建", ds._current_subtab() == "medical" and ds._content.get_child_count() > 0)
	GameState.set_hardcore_mode(true)
	await get_tree().process_frame
	await get_tree().process_frame
	_expect("硬核开启：隐藏装备/物资页签并回到武器页", not gear_btn.visible and not supply_btn.visible and ds._tab == "weapons", ds._tab)
	_expect("硬核开启：武器页恢复塔科夫双盘", ds._stash_view != null and ds._weapon_page_scroll != null and ds._weapon_list_scroll == null, "list=%s page=%s" % [str(ds._weapon_list_scroll), str(ds._weapon_page_scroll)])
	GameState.set_hardcore_mode(false)
	await get_tree().process_frame
	await get_tree().process_frame
	_expect("硬核关闭：页签和手点列表恢复", gear_btn.visible and supply_btn.visible and ds._weapon_list_scroll != null and ds._weapon_page_scroll == null)

	GameState.set_hardcore_mode(false)
	player.apply_hardcore_mode(false)
	console.reset_round()
	ds.queue_free()
	main.queue_free()
	print("DEHARDCORE: 通过=%d 失败=%d" % [_ok, _fail])
	get_tree().quit(0 if _fail == 0 else 1)