extends Node

## 军需处（RAVEN 终端 supply App）自检：
## 入口命名、暗区网格渲染、单击选中、按钮/拖拽加入待购、确认后扣款、实物库存与携带上限。
## 运行：godot --headless --path <repo> res://dev/shop_check.tscn

const SupplyAppScript := preload("res://scripts/ui/terminal/apps/supply_app.gd")
const ArmoryAppScript := preload("res://scripts/ui/terminal/apps/armory_app.gd")
const TerminalDesktopScript := preload("res://scripts/ui/terminal/terminal_desktop.gd")

var _total := 0
var _failed := 0
var _fail_lines: Array[String] = []
var _app: Node = null
var _host: Control = null
var _watchdog: SceneTreeTimer = null


func _ok(cond: bool, label: String, detail: Variant = "") -> void:
	_total += 1
	if cond:
		print("SHOP: ok  %s" % label)
	else:
		_failed += 1
		var line := "%s | %s" % [label, str(detail)]
		_fail_lines.append(line)
		printerr("SHOP: FAIL  %s" % line)


func _ready() -> void:
	GameState.skip_save_load = true
	# 自保：任何 await 卡住时 45 秒自动退出，避免挂死占住串行校验。
	_watchdog = get_tree().create_timer(45.0)
	_watchdog.timeout.connect(_on_watchdog_timeout)
	await get_tree().process_frame
	var snap := _snapshot()
	_test_desktop_entry()
	await _test_desktop_open()
	await _test_supermarket()
	await _test_armory_shell()
	_restore(snap)
	if not GameState.infinite_funds:
		GameState._save_devices()
	await get_tree().process_frame
	_finish()


func _snapshot() -> Dictionary:
	return {
		"credits": GameState.credits,
		"owned_weapons": GameState.owned_weapons.duplicate(),
		"owned_throwables": GameState.owned_throwables.duplicate(),
		"inventory": GameState.inventory.duplicate(true),
		"deployed_throwables": GameState.deployed_throwables.duplicate(true),
		"support_carry_by_type": GameState.support_carry_by_type.duplicate(true),
		"owned_supports": GameState.owned_supports.duplicate(true),
		"unlocked": GameState.profile.unlocked.duplicate(),
		"unlock_all": GameState.unlock_all,
		"training_range": GameState.training_range,
		"infinite_funds": GameState.infinite_funds,
		"economy_enabled": GameState.economy_enabled,
		"skip_save_load": GameState.skip_save_load,
		"rig_id": GameState.player_loadout.rig_id,
		"run_active": GameState.campaign.run_active,
	}


func _restore(s: Dictionary) -> void:
	GameState.credits = int(s.get("credits", GameState.credits))
	GameState.owned_weapons.clear()
	for v in s.get("owned_weapons", []):
		GameState.owned_weapons.append(String(v))
	GameState.owned_throwables.clear()
	for v in s.get("owned_throwables", []):
		GameState.owned_throwables.append(String(v))
	GameState.inventory = Dictionary(s.get("inventory", {})).duplicate(true)
	GameState.deployed_throwables.clear()
	GameState.deployed_throwables.merge(Dictionary(s.get("deployed_throwables", {})).duplicate(true), true)
	GameState.support_carry_by_type.clear()
	GameState.support_carry_by_type.merge(Dictionary(s.get("support_carry_by_type", {})).duplicate(true), true)
	GameState.owned_supports.clear()
	GameState.owned_supports.merge(Dictionary(s.get("owned_supports", {})).duplicate(true), true)
	GameState.profile.unlocked.clear()
	for v in s.get("unlocked", []):
		GameState.profile.unlocked.append(String(v))
	GameState.unlock_all = bool(s.get("unlock_all", false))
	GameState.training_range = bool(s.get("training_range", false))
	GameState.infinite_funds = bool(s.get("infinite_funds", false))
	GameState.economy_enabled = bool(s.get("economy_enabled", true))
	GameState.player_loadout.rig_id = String(s.get("rig_id", GameState.player_loadout.rig_id))
	GameState.campaign.run_active = bool(s.get("run_active", false))
	GameState.skip_save_load = bool(s.get("skip_save_load", false))


func _prepare_world() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.infinite_funds = false
	GameState.economy_enabled = true
	GameState.skip_save_load = true
	GameState.campaign.run_active = false
	GameState.player_loadout.rig_id = "rig_light"
	if not GameState.profile.unlocked.has("gun_ak74"):
		GameState.profile.unlocked.append("gun_ak74")
	if not GameState.profile.unlocked.has("sup_ir"):
		GameState.profile.unlocked.append("sup_ir")
	GameState.owned_weapons.erase("ak74")
	GameState.owned_throwables.clear()
	for k in GameState.deployed_throwables.keys():
		GameState.deployed_throwables[k] = 0
	GameState.support_carry_by_type.clear()
	GameState.owned_supports["marker_smoke"] = true
	GameState.owned_supports["marker_ir"] = false
	GameState.inventory = {}
	GameState.credits = 60000


func _collect_button_texts(node: Node, out: Array[String]) -> void:
	if node is Button:
		out.append((node as Button).text)
	for c in node.get_children():
		_collect_button_texts(c, out)


func _find_named(node: Node, target: String) -> Node:
	if node == null:
		return null
	if node.name == target:
		return node
	for c in node.get_children():
		var hit := _find_named(c, target)
		if hit != null:
			return hit
	return null


func _find_slot(app: Node, cat: String, id: String) -> Control:
	if app == null:
		return null
	var grid: Variant = app.get("_grid")
	if not (grid is Node):
		return null
	for c in (grid as Node).get_children():
		if c is Control and bool(c.get_meta("darkzone_grid_slot", false)) \
				and String(c.get_meta("slot_category", "")) == cat \
				and String(c.get_meta("slot_id", "")) == id:
			return c as Control
	return null


func _slot_entry(app: Node, cat: String, id: String) -> Dictionary:
	var rows: Array = app.call("_entries", cat)
	for e in rows:
		if String(e.get("id", "")) == id:
			return e
	return {}


func _buy_button(slot: Control) -> Button:
	if slot == null:
		return null
	return _find_named(slot, "BuyButton") as Button


func _throwable_total() -> int:
	var total := 0
	for raw_id in GameState.THROWABLE_IDS:
		total += int(GameState.deployed_throwables.get(String(raw_id), 0))
	return total


func _test_desktop_entry() -> void:
	var ids: Array[String] = []
	var label := ""
	for entry in TerminalDesktopScript.APPS:
		var id := String(entry.get("id", ""))
		ids.append(id)
		if id == "supply":
			label = String(entry.get("label_zh", ""))
	_ok(ids.has("supply"), "APPS 含 supply 入口", str(ids))
	_ok(label == "军需处", "军需处入口 label_zh 为「军需处」", label)
	_ok(not ids.has("armory"), "APPS 不再单独列 armory（并入军需处）", str(ids))
	_ok(TerminalDesktopScript.APPS.size() >= 5, "APPS 其余入口仍在", TerminalDesktopScript.APPS.size())


func _test_desktop_open() -> void:
	var desktop := TerminalDesktopScript.new()
	add_child(desktop)
	await get_tree().process_frame
	var d: Variant = desktop.get("_desktop")
	var texts: Array[String] = []
	if d is Node:
		_collect_button_texts(d as Node, texts)
	_ok(texts.has("军需处"), "桌面图标渲染出「军需处」按钮", str(texts))
	desktop.open_app("supply")
	await get_tree().process_frame
	var window: Variant = desktop.get("_window")
	var title: Variant = desktop.get("_window_title")
	var body: Variant = desktop.get("_window_body")
	_ok(window is Control and (window as Control).visible, "open_app(\"supply\") 打开军需处窗口")
	_ok(title is Label and (title as Label).text == "军需处", "窗口标题为「军需处」", (title as Label).text if title is Label else title)
	var app: Node = null
	if body is Node and (body as Node).get_child_count() > 0:
		app = (body as Node).get_child(0)
	_ok(app != null and app.get_script() == SupplyAppScript, "窗口挂载的是 SupplyApp", app)
	_ok(app != null and app.get("_grid") is GridContainer, "军需处主体是 GridContainer 网格")
	if app != null:
		var tabs: Variant = app.get("_tabs")
		_ok(tabs is Dictionary and (tabs as Dictionary).has("weapon") and (tabs as Dictionary).has("item") \
				and (tabs as Dictionary).has("throwable") and (tabs as Dictionary).has("support") \
				and (tabs as Dictionary).has("attachment") and (tabs as Dictionary).has("optic") \
				and (tabs as Dictionary).has("ammo"), "军需处有武器/物品/手雷/支援/配件/瞄具/弹药 7 个分区")
	desktop.close_app()
	await get_tree().process_frame
	desktop.queue_free()
	await get_tree().process_frame


func _check_grid_style(cat: String, label: String) -> void:
	var grid: Variant = _app.get("_grid")
	_ok(grid is GridContainer, "%s：商品区是 GridContainer" % label, grid)
	if not (grid is GridContainer):
		return
	var g := grid as GridContainer
	_ok(g.columns == SupplyAppScript.GRID_COLUMNS and g.columns >= 2, "%s：网格为 %d 列" % [label, g.columns], g.columns)
	_ok(bool(g.get_meta("darkzone_grid", false)), "%s：网格带 darkzone_grid 标记" % label)
	var expected: int = (_app.call("_entries", cat) as Array).size()
	_ok(g.get_child_count() == expected and expected >= 3, "%s：货格数与条目数一致（%d）" % [label, expected], g.get_child_count())
	if g.get_child_count() == 0:
		return
	var slot := g.get_child(0) as Control
	var is_slot := slot != null and slot is PanelContainer and bool(slot.get_meta("darkzone_grid_slot", false))
	_ok(is_slot, "%s：货格是自绘 PanelContainer" % label, slot)
	if not is_slot:
		return
	_ok(slot.custom_minimum_size.x >= 160.0 and slot.custom_minimum_size.y >= 110.0, "%s：货格有固定最小尺寸" % label, slot.custom_minimum_size)
	_ok(slot.get_theme_stylebox("panel") is StyleBoxEmpty, "%s：货格默认面板样式清空，交给 _draw" % label)
	var app_script: Script = SupplyAppScript
	var app_src := app_script.get_source_code()
	var has_draw := app_src.find("class GridSlot extends PanelContainer") >= 0 and app_src.find("func _draw() -> void:") >= 0 and app_src.find("draw_rect(") >= 0 and app_src.find("draw_line(") >= 0
	_ok(slot.get_script() != null and slot.has_method("drag_payload") and has_draw, "%s：GridSlot 覆写 _draw 画格线与边框" % label, "script=%s" % str(slot.get_script()))
	_ok(_find_named(slot, "PriceLabel") is Label and _find_named(slot, "BuyButton") is Button, "%s：货格内有价格与购买按钮" % label)
	_ok(slot.size.x >= 150.0 and slot.size.y >= 110.0, "%s：货格已布局出实际尺寸" % label, slot.size)
	_ok(g.size.x > 400.0 and g.size.y > 150.0, "%s：网格已布局出多列区域" % label, g.size)


func _test_supermarket() -> void:
	_prepare_world()
	_host = Control.new()
	_host.custom_minimum_size = Vector2(860, 480)
	_host.size = Vector2(860, 480)
	add_child(_host)
	_app = SupplyAppScript.new()
	_host.add_child(_app)
	_app.setup(self)
	_app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await get_tree().process_frame
	_ok(String(_app.get_meta("app_id", "")) == "supply", "SupplyApp 标记 app_id=supply")
	var tray: Control = _app.get("_tray")
	_ok(tray != null and bool(tray.get_meta("supply_drop_target", false)), "采购栏是拖拽落点")
	var cart_list := _find_named(tray, "CartList") as VBoxContainer
	var confirm_btn := _find_named(tray, "ConfirmPurchaseButton") as Button
	var detail_name_lbl := _find_named(tray, "DetailNameLabel") as Label
	_ok(cart_list != null and confirm_btn != null and detail_name_lbl != null, "右栏是真实待购清单与选中详情")
	_ok(confirm_btn != null and confirm_btn.disabled, "初始待购为空，确认购买按钮禁用")
	_ok(int(_app.call("cart_total_price")) == 0, "初始待购总价为 0", _app.call("cart_total_price"))
	var tabs: Dictionary = _app.get("_tabs")
	_ok(tabs.has("weapon") and tabs.has("item") and tabs.has("throwable") and tabs.has("support") and tabs.has("attachment") and tabs.has("optic") and tabs.has("ammo"), "军需处 7 个分区标签齐全", str(tabs.keys()))

	# ---------- 武器：单击只选中；按钮加入待购不扣款；确认购买才扣款 ----------
	_check_grid_style("weapon", "武器")
	var price_ak := GameState.weapon_price_of("ak74")
	_ok(price_ak > 0 and GameState.weapon_unlocked("ak74") and not GameState.weapon_owned("ak74"), "ak74 已解锁、未拥有、有标价", price_ak)
	var slot_ak := _find_slot(_app, "weapon", "ak74")
	_ok(slot_ak != null, "武器分区有 ak74 货格")
	if slot_ak != null:
		var credits_start := GameState.credits
		_app.call("_on_slot_focus", slot_ak)
		await get_tree().process_frame
		var detail_name := _find_named(_app.get("_tray"), "DetailNameLabel") as Label
		_ok(GameState.credits == credits_start and not GameState.weapon_owned("ak74"), "单击武器货格只选中不扣款", GameState.credits)
		_ok(detail_name != null and detail_name.text != "" and not detail_name.text.begins_with("未选中"), "右侧详情显示选中的武器名称", detail_name.text if detail_name != null else "")
		var buy := _buy_button(slot_ak)
		_ok(buy != null and not buy.disabled and buy.text == "加入待购", "ak74 货格显示可点的「加入待购」", buy.text if buy != null else "")
		if buy != null:
			var before := GameState.credits
			buy.emit_signal("pressed")
			await get_tree().process_frame
			_ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1, "点货格按钮加入待购 1 件", _app.call("cart_qty", "weapon", "ak74"))
			_ok(GameState.credits == before and not GameState.weapon_owned("ak74"), "加入待购不扣款不发货", GameState.credits)
			var confirm_btn2 := _find_named(_app.get("_tray"), "ConfirmPurchaseButton") as Button
			_ok(confirm_btn2 != null and not confirm_btn2.disabled and confirm_btn2.text.find("确认购买") >= 0, "待购非空时确认购买按钮可用", confirm_btn2.text if confirm_btn2 != null else "")
			if confirm_btn2 != null:
				confirm_btn2.emit_signal("pressed")
				await get_tree().process_frame
			_ok(GameState.weapon_owned("ak74") and GameState.owned_weapons.has("ak74"), "确认购买后 ak74 进入已拥有武器", GameState.owned_weapons)
			_ok(GameState.credits == before - price_ak, "确认购买 ak74 扣 credits %d" % price_ak, before - GameState.credits)
			var lp: Dictionary = _app.get("_last_purchase")
			var lp_items: Array = lp.get("items", [])
			var lp_item: Dictionary = lp_items[0] if not lp_items.is_empty() else {}
			_ok(String(lp.get("mode", "")) == "cart" and int(lp.get("spent", -1)) == price_ak and String(lp_item.get("id", "")) == "ak74" and int(lp_item.get("qty", -1)) == 1, "_last_purchase 记录待购结算扣款", lp)
			_ok(int(_app.call("cart_qty", "weapon", "ak74")) == 0, "成功后待购清单移除该条目")
			var slot_after := _find_slot(_app, "weapon", "ak74")
			_ok(slot_after != null and slot_after != slot_ak and slot_after.is_queued_for_deletion() == false, "购买后货架刷新出新货格")
			if slot_after != null:
				var buy_after := _buy_button(slot_after)
				var st_after := _find_named(slot_after, "StatusLabel") as Label
				_ok(buy_after != null and not buy_after.disabled and buy_after.text == "加入待购", "已拥有 ak74 仍可加入待购补货", buy_after.text if buy_after != null else "")
				_ok(st_after != null and st_after.text == "已拥有", "已拥有 ak74 货格状态为「已拥有」", st_after.text if st_after != null else "")
				if buy_after != null:
					var c_repeat := GameState.credits
					var n_before := GameState.weapon_copies("ak74")
					buy_after.emit_signal("pressed")
					_app.call("confirm_cart")
					await get_tree().process_frame
					_ok(GameState.weapon_copies("ak74") == n_before + 1 and GameState.owned_weapons.count("ak74") == 2 and GameState.credits == c_repeat - price_ak, "再次购买新增一份实物、再扣一份标价", "copies=%d credits=%d→%d" % [GameState.weapon_copies("ak74"), c_repeat, GameState.credits])
					var slot_repeat := _find_slot(_app, "weapon", "ak74")
					_ok(slot_repeat != null and _buy_button(slot_repeat) != null and not _buy_button(slot_repeat).disabled and _buy_button(slot_repeat).text == "加入待购", "新增实物后仍可继续加入待购补购", _buy_button(slot_repeat).text if slot_repeat != null and _buy_button(slot_repeat) != null else "")
	# 未解锁武器：按钮禁用，强行调用 purchase 不扣款
	var locked_entry := {}
	for e in _app.call("_entries", "weapon"):
		if not bool(e.get("can_buy", false)) and not bool(e.get("owned", false)):
			locked_entry = e
			break
	_ok(not locked_entry.is_empty(), "武器区存在未解锁货格用于验证拒绝购买")
	if not locked_entry.is_empty():
		var locked_id := String(locked_entry.get("id", ""))
		_ok(String(locked_entry.get("action", "")) == "未解锁" and String(locked_entry.get("status", "")) == "未解锁", "未解锁武器货格显示「未解锁」", "%s/%s" % [locked_entry.get("action"), locked_entry.get("status")])
		var slot_l := _find_slot(_app, "weapon", locked_id)
		var buy_l := _buy_button(slot_l)
		_ok(buy_l != null and buy_l.disabled, "未解锁武器按钮禁用", locked_id)
		var before_l := GameState.credits
		var ok_l: bool = _app.purchase("weapon", locked_id)
		_ok(not ok_l and GameState.credits == before_l and not GameState.weapon_owned(locked_id), "强行买未解锁武器被拒且不扣款", "%s credits=%d" % [locked_id, GameState.credits])
		var ok_cart_l: bool = _app.call("add_to_cart", "weapon", locked_id, 1)
		_ok(not ok_cart_l and GameState.credits == before_l and int(_app.call("cart_qty", "weapon", locked_id)) == 0, "未解锁武器不能加入待购也不扣款", _app.get("_last_error"))

	# ---------- 物品：点击购买进背包 ----------
	_app.call("_set_category", "item")
	await get_tree().process_frame
	_check_grid_style("item", "物品")
	var price_bandage := GameState.medical_price_of("bandage")
	_ok(price_bandage == 120, "bandage 单价为 120", price_bandage)
	var slot_bandage := _find_slot(_app, "item", "bandage")
	_ok(slot_bandage != null and _buy_button(slot_bandage) != null and not _buy_button(slot_bandage).disabled, "物品分区有可点的 bandage 货格")
	if slot_bandage != null:
		var buy_b := _buy_button(slot_bandage)
		var before_b := GameState.credits
		_app.call("_on_slot_focus", slot_bandage)
		await get_tree().process_frame
		_ok(GameState.credits == before_b and GameState.item_count("bandage") == 0, "单击医疗货格只选中不扣款", GameState.item_count("bandage"))
		buy_b.emit_signal("pressed")
		await get_tree().process_frame
		_ok(GameState.credits == before_b and GameState.item_count("bandage") == 0 and int(_app.call("cart_qty", "item", "bandage")) == 1, "医疗加入待购不扣款不发货", _app.call("cart_qty", "item", "bandage"))
		_app.call("confirm_cart")
		await get_tree().process_frame
		_ok(GameState.item_count("bandage") == 1, "确认购买后 bandage 进入背包（数量 1）", GameState.item_count("bandage"))
		_ok(GameState.credits == before_b - price_bandage, "确认购买 bandage 扣 credits %d" % price_bandage, before_b - GameState.credits)
		var slot_b2 := _find_slot(_app, "item", "bandage")
		var sub_b2: Label = null
		if slot_b2 != null:
			sub_b2 = _find_named(slot_b2, "SubLabel") as Label
		_ok(sub_b2 != null and sub_b2.text.find("1 /") >= 0, "bandage 货格刷新为背包 1 / 上限", sub_b2.text if sub_b2 != null else "")
	# 物品堆叠上限：把 bandage 填满后应停售
	var stack_cap := GameState.medical_stack_max("bandage")
	while GameState.item_count("bandage") < stack_cap:
		_app.purchase("item", "bandage")
	_ok(GameState.item_count("bandage") == stack_cap, "bandage 可买到堆叠上限 %d" % stack_cap, GameState.item_count("bandage"))
	var before_item_full := GameState.credits
	var ok_item_full: bool = _app.purchase("item", "bandage")
	_ok(not ok_item_full and GameState.credits == before_item_full and GameState.item_count("bandage") == stack_cap, "物品堆叠满后拒绝购买且不扣款", _app.get("_last_error"))
	await get_tree().process_frame
	var slot_b3 := _find_slot(_app, "item", "bandage")
	var buy_b3 := _buy_button(slot_b3)
	_ok(buy_b3 != null and buy_b3.disabled and buy_b3.text == "已达上限", "物品满仓后按钮显示禁用的「已达上限」", buy_b3.text if buy_b3 != null else "")

	# ---------- 手雷：买断 + 携带位 + max_throwables 上限 ----------
	_app.call("_set_category", "throwable")
	await get_tree().process_frame
	_check_grid_style("throwable", "手雷")
	var t_cap := GameState.max_throwables()
	_ok(t_cap == 4, "rig_light 手雷携带上限取自 GameState.max_throwables()=4", t_cap)
	var slot_g := _find_slot(_app, "throwable", "grenade")
	var buy_g := _buy_button(slot_g)
	var entry_g := _slot_entry(_app, "throwable", "grenade")
	_ok(buy_g != null and not buy_g.disabled and buy_g.text == "加入待购", "grenade 货格初始可加入待购", buy_g.text if buy_g != null else "")
	_ok(String(entry_g.get("action", "")) == "买断", "grenade 首次购买语义仍为买断", entry_g.get("action", ""))
	var price_g := GameState.throwable_price_of("grenade")
	_ok(price_g == 250, "grenade 单价为 250", price_g)
	if buy_g != null:
		var before_t := GameState.credits
		buy_g.emit_signal("pressed")
		await get_tree().process_frame
		_ok(GameState.credits == before_t and not GameState.throwable_owned("grenade") and int(_app.call("cart_qty", "throwable", "grenade")) == 1, "手雷加入待购不扣款不占携带位", GameState.deployed_throwables)
		_app.call("confirm_cart")
		await get_tree().process_frame
		_ok(GameState.throwable_owned("grenade"), "确认购买后首购 grenade 走 buy_throwable 买断", GameState.owned_throwables)
		_ok(int(GameState.deployed_throwables.get("grenade", 0)) == 1, "首购 grenade 附 1 枚并占 1 个携带位", GameState.deployed_throwables)
		_ok(GameState.credits == before_t - price_g, "首购 grenade 扣 credits %d" % price_g, before_t - GameState.credits)
		var expected_t := before_t - price_g
		var bought := 1
		var more_ok := true
		while _throwable_total() < t_cap:
			var c_before := GameState.credits
			more_ok = _app.purchase("throwable", "grenade")
			if not more_ok:
				break
			bought += 1
			expected_t -= price_g
			_ok(GameState.credits == c_before - price_g, "补购第 %d 枚 grenade 扣 %d" % [bought, price_g], c_before - GameState.credits)
		_ok(more_ok and _throwable_total() == t_cap and int(GameState.deployed_throwables.get("grenade", 0)) == bought, "grenade 可买到上限 %d 枚" % t_cap, "bought=%d total=%d" % [bought, _throwable_total()])
		_ok(GameState.credits == expected_t, "grenade 累计扣款正确", "%d vs %d" % [GameState.credits, expected_t])
		var before_tf := GameState.credits
		var ok_tf: bool = _app.purchase("throwable", "grenade")
		_ok(not ok_tf and GameState.credits == before_tf and _throwable_total() == t_cap, "手雷达上限后拒绝购买且不扣款", _app.get("_last_error"))
		var ok_smoke_full: bool = _app.purchase("throwable", "smoke")
		_ok(not ok_smoke_full and GameState.credits == before_tf and not GameState.throwable_owned("smoke") and _throwable_total() == t_cap, "手雷总配额满时其他手雷同样停售", "smoke=%s" % str(GameState.throwable_owned("smoke")))
		await get_tree().process_frame
		var slot_g2 := _find_slot(_app, "throwable", "grenade")
		var buy_g2 := _buy_button(slot_g2)
		var e_g2 := _slot_entry(_app, "throwable", "smoke")
		_ok(buy_g2 != null and buy_g2.disabled and buy_g2.text == "已达上限" and String(e_g2.get("action", "")) == "已达上限", "手雷满额后货格按钮显示禁用的「已达上限」", "%s/%s" % [buy_g2.text if buy_g2 != null else "", e_g2.get("action", "")])
		var limits: Label = _app.get("_limits")
		_ok(limits != null and limits.text.find("%d / %d" % [_throwable_total(), t_cap]) >= 0, "右侧配额显示手雷 %d / %d" % [_throwable_total(), t_cap], limits.text if limits != null else "")

	# ---------- 支援标记物：拖拽买断 + 携带位 + support_carry_limit 上限 ----------
	GameState.player_loadout.rig_id = "rig_light"
	_app.call("_set_category", "support")
	await get_tree().process_frame
	_check_grid_style("support", "支援标记物")
	var s_cap := GameState.support_carry_limit()
	_ok(s_cap == 4 and s_cap == GameState.SUPPORT_CARRY_BY_RIG.get("rig_light", -1), "rig_light 支援携带上限读取为 4", s_cap)
	var price_ir := GameState.support_price("marker_ir")
	_ok(price_ir > 0 and GameState.support_unlocked("marker_ir") and not GameState.support_owned("marker_ir"), "marker_ir 已解锁、未拥有、有标价", price_ir)
	var slot_ir := _find_slot(_app, "support", "marker_ir")
	var buy_ir := _buy_button(slot_ir)
	_ok(buy_ir != null and not buy_ir.disabled and buy_ir.text == "加入待购", "marker_ir 货格显示可点的「加入待购」", buy_ir.text if buy_ir != null else "")
	if slot_ir != null:
		var payload: Dictionary = slot_ir.call("drag_payload")
		_ok(String(payload.get("type", "")) == "supply_item" and String(payload.get("cat", "")) == "support" and String(payload.get("id", "")) == "marker_ir", "货格拖拽负载为 supply_item/support/marker_ir", payload)
		_ok(tray != null and bool(tray.call("_can_drop_data", Vector2.ZERO, payload)), "采购栏接受货格拖拽")
		_ok(tray != null and bool(tray.get("_hot")), "拖到采购栏上方时拖放区高亮")
		_ok(tray != null and not bool(tray.call("_can_drop_data", Vector2.ZERO, {"type": "other"})), "采购栏拒绝非货格拖拽")
		var before_s := GameState.credits
		if tray != null:
			tray.call("_drop_data", Vector2.ZERO, payload)
		await get_tree().process_frame
		_ok(not bool(tray.get("_hot")), "拖放松手后高亮复位")
		_ok(GameState.credits == before_s and not GameState.support_owned("marker_ir") and int(_app.call("cart_qty", "support", "marker_ir")) == 1, "拖入右栏只加入待购，不扣款不买断", _app.call("cart_qty", "support", "marker_ir"))
		_app.call("confirm_cart")
		await get_tree().process_frame
		_ok(GameState.support_owned("marker_ir"), "确认购买后买断 marker_ir", GameState.owned_supports)
		_ok(GameState.credits == before_s - price_ir, "确认购买 marker_ir 扣 credits %d" % price_ir, before_s - GameState.credits)
		_ok(GameState.support_carry_count("marker_ir") == 1 and GameState.support_carry_total() == 1, "marker_ir 买断后占 1 个支援携带位", GameState.support_carry_by_type)
		var lp_s: Dictionary = _app.get("_last_purchase")
		var lp_s_items: Array = lp_s.get("items", [])
		var lp_s_item: Dictionary = lp_s_items[0] if not lp_s_items.is_empty() else {}
		_ok(String(lp_s.get("mode", "")) == "cart" and String(lp_s_item.get("cat", "")) == "support" and String(lp_s_item.get("id", "")) == "marker_ir" and int(lp_s.get("spent", -1)) == price_ir, "待购结算写入 _last_purchase", lp_s)
		var slot_ir2 := _find_slot(_app, "support", "marker_ir")
		var e_ir2 := _slot_entry(_app, "support", "marker_ir")
		var st_ir2: Label = null
		if slot_ir2 != null:
			st_ir2 = _find_named(slot_ir2, "StatusLabel") as Label
		_ok(bool(e_ir2.get("owned", false)) and String(e_ir2.get("action", "")) == "购买" and st_ir2 != null and st_ir2.text == "已装备", "已买断的 marker_ir 货格显示「已装备」并转为补购", "%s/%s" % [e_ir2.get("action", ""), st_ir2.text if st_ir2 != null else ""])
	# 已拥有（默认解锁）的 marker_smoke 可再买一枚占携带位
	var price_sm := GameState.support_price("marker_smoke")
	_ok(GameState.support_owned("marker_smoke") and price_sm > 0, "marker_smoke 默认已拥有且有标价", price_sm)
	var before_sm := GameState.credits
	var ok_sm: bool = _app.purchase("support", "marker_smoke")
	_ok(ok_sm and GameState.credits == before_sm - price_sm, "已拥有的支援标记物可补购一枚并扣 credits %d" % price_sm, "ok=%s delta=%d" % [str(ok_sm), before_sm - GameState.credits])
	_ok(GameState.support_carry_count("marker_smoke") == 1 and GameState.support_carry_total() == 2, "marker_smoke 占第 2 个支援携带位", GameState.support_carry_by_type)
	var expected_s := before_sm - price_sm
	var s_more_ok := true
	while GameState.support_carry_total() < s_cap:
		var c_sb := GameState.credits
		s_more_ok = _app.purchase("support", "marker_smoke")
		if not s_more_ok:
			break
		expected_s -= price_sm
		_ok(GameState.credits == c_sb - price_sm, "补购支援标记物扣 credits %d" % price_sm, c_sb - GameState.credits)
	_ok(s_more_ok and GameState.support_carry_total() == s_cap, "支援标记物可买到携带上限 %d" % s_cap, "total=%d ok=%s" % [GameState.support_carry_total(), str(s_more_ok)])
	_ok(GameState.credits == expected_s, "支援标记物累计扣款正确", "%d vs %d" % [GameState.credits, expected_s])
	var before_sf := GameState.credits
	var smoke_count_before := GameState.support_carry_count("marker_smoke")
	var ok_sf: bool = _app.purchase("support", "marker_smoke")
	var ok_sf_other: bool = _app.purchase("support", "marker_ir")
	_ok(not ok_sf and not ok_sf_other and GameState.credits == before_sf and GameState.support_carry_total() == s_cap and GameState.support_carry_count("marker_smoke") == smoke_count_before, "支援携带达上限后拒绝补购并保持不扣款不加位", "%s | %s" % [str(ok_sf), _app.get("_last_error")])
	await get_tree().process_frame
	var slot_sf := _find_slot(_app, "support", "marker_smoke")
	var buy_sf := _buy_button(slot_sf)
	_ok(buy_sf != null and buy_sf.disabled and buy_sf.text == "已达上限", "支援满额后货格按钮显示禁用的「已达上限」", buy_sf.text if buy_sf != null else "")
	var limits2: Label = _app.get("_limits")
	_ok(limits2 != null and limits2.text.find("%d / %d" % [GameState.support_carry_total(), s_cap]) >= 0, "右侧配额显示支援标记 %d / %d" % [GameState.support_carry_total(), s_cap], limits2.text if limits2 != null else "")
	# 上限随 GameState 当前胸挂实时变化：无胸挂时 limit=1，已持 4 枚全部超限停售
	GameState.player_loadout.rig_id = "rig_none"
	_app.call("_set_category", "support")
	await get_tree().process_frame
	_ok(GameState.support_carry_limit() == 1, "切到 rig_none 后 support_carry_limit()=1", GameState.support_carry_limit())
	var all_blocked := true
	for e2 in _app.call("_entries", "support"):
		if bool(e2.get("can_buy", false)) or String(e2.get("action", "")) != "已达上限":
			all_blocked = false
	_ok(all_blocked, "当前携带数超过新上限时所有支援标记物货格标「已达上限」且不可买")
	var before_none := GameState.credits
	var ok_none: bool = _app.purchase("support", "marker_smoke")
	_ok(not ok_none and GameState.credits == before_none and GameState.support_carry_total() == 4, "无胸挂上限 1 已满时拒绝购买不扣款", "credits=%d total=%d" % [GameState.credits, GameState.support_carry_total()])

	# 清理测试界面
	if _host != null:
		_host.queue_free()
		_host = null
		_app = null
		await get_tree().process_frame


func _test_armory_shell() -> void:
	var shell := ArmoryAppScript.new()
	add_child(shell)
	shell.setup(self)
	await get_tree().process_frame
	_ok(shell.get_script() == ArmoryAppScript, "ArmoryAppScript 保留为兼容壳")
	_ok(String(shell.get("_category")) == "weapon", "旧军械库入口默认落在军需处武器分区", shell.get("_category"))
	var g: Variant = shell.get("_grid")
	_ok(g is GridContainer and (g as GridContainer).get_child_count() > 0 and bool((g as GridContainer).get_meta("darkzone_grid", false)), "军械库兼容入口渲染同一暗区武器网格")
	_ok(shell.has_method("purchase") and shell.has_method("_entries"), "兼容壳复用军需处购买逻辑")
	shell.queue_free()
	await get_tree().process_frame


func _on_watchdog_timeout() -> void:
	printerr("SHOP: TIMEOUT 45s, failed=%d/%d" % [_failed, _total])
	get_tree().quit(2)


func _finish() -> void:
	if _failed == 0:
		print("SHOP: PASS %d/%d" % [_total, _total])
	else:
		print("SHOP: FAIL %d/%d" % [_failed, _total])
		for l in _fail_lines:
			printerr("SHOP:   - " + l)
	get_tree().quit(0 if _failed == 0 else 1)
