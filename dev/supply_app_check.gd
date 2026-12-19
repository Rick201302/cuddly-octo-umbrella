extends Node

## 军需处采购工作台新交互自检：单击选中、搜索/筛选、拖入待购、数量上限、确认结算与部分失败。
## 运行：godot --headless --path <repo> res://dev/supply_app_check.tscn

const SupplyAppScript := preload("res://scripts/ui/terminal/apps/supply_app.gd")
const TerminalDesktopScript := preload("res://scripts/ui/terminal/terminal_desktop.gd")
const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

var _total := 0
var _failed := 0
var _fail_lines: Array[String] = []
var _app: Node = null
var _host: Control = null
var _watchdog: SceneTreeTimer = null


func _ok(cond: bool, label: String, detail: Variant = "") -> void:
    _total += 1
    if cond:
        print("SUPPLYAPP: ok  %s" % label)
    else:
        _failed += 1
        var line := "%s | %s" % [label, str(detail)]
        _fail_lines.append(line)
        printerr("SUPPLYAPP: FAIL  %s" % line)


func _ready() -> void:
    GameState.skip_save_load = true
    _watchdog = get_tree().create_timer(90.0)
    _watchdog.timeout.connect(_on_watchdog_timeout)
    await get_tree().process_frame
    var snap := _snapshot()
    await _test_initial_and_click()
    await _test_drag_merge_limits_controls()
    await _test_search_and_filters_preserve_cart()
    await _test_confirm_all_categories()
    await _test_partial_failures()
    await _test_locked_and_stale_cart()
    await _test_layout_and_desktop_entry()
    _restore(snap)
    if not GameState.infinite_funds:
        GameState._save_devices()
    await get_tree().process_frame
    _finish()


func _snapshot() -> Dictionary:
    return {
        "credits": GameState.credits,
        "owned_weapons": GameState.owned_weapons.duplicate(),
        "owned_medical": GameState.owned_medical.duplicate(),
        "owned_gear": GameState.owned_gear.duplicate(),
        "owned_throwables": GameState.owned_throwables.duplicate(),
        "owned_supports": GameState.owned_supports.duplicate(true),
        "inventory": GameState.inventory.duplicate(true),
        "equipped_attachments": GameState.equipped_attachments.duplicate(),
        "deployed_throwables": GameState.deployed_throwables.duplicate(true),
        "support_carry_by_type": GameState.support_carry_by_type.duplicate(true),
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
    _restore_array(GameState.owned_weapons, s.get("owned_weapons", []))
    _restore_array(GameState.owned_medical, s.get("owned_medical", []))
    _restore_array(GameState.owned_gear, s.get("owned_gear", []))
    _restore_array(GameState.owned_throwables, s.get("owned_throwables", []))
    GameState.owned_supports.clear()
    GameState.owned_supports.merge(Dictionary(s.get("owned_supports", {})).duplicate(true), true)
    GameState.inventory = Dictionary(s.get("inventory", {})).duplicate(true)
    _restore_array(GameState.equipped_attachments, s.get("equipped_attachments", []))
    GameState.deployed_throwables.clear()
    GameState.deployed_throwables.merge(Dictionary(s.get("deployed_throwables", {})).duplicate(true), true)
    GameState.support_carry_by_type.clear()
    GameState.support_carry_by_type.merge(Dictionary(s.get("support_carry_by_type", {})).duplicate(true), true)
    _restore_array(GameState.profile.unlocked, s.get("unlocked", []))
    GameState.unlock_all = bool(s.get("unlock_all", false))
    GameState.training_range = bool(s.get("training_range", false))
    GameState.infinite_funds = bool(s.get("infinite_funds", false))
    GameState.economy_enabled = bool(s.get("economy_enabled", true))
    GameState.skip_save_load = bool(s.get("skip_save_load", false))
    GameState.player_loadout.rig_id = String(s.get("rig_id", GameState.player_loadout.rig_id))
    GameState.campaign.run_active = bool(s.get("run_active", false))


func _restore_array(target: Array, raw: Variant) -> void:
    target.clear()
    for v in (raw as Array):
        target.append(String(v))


func _prepare_world(credits: int = 200000) -> void:
    GameState.unlock_all = false
    GameState.training_range = false
    GameState.infinite_funds = false
    GameState.economy_enabled = true
    GameState.skip_save_load = true
    GameState.campaign.run_active = false
    GameState.player_loadout.rig_id = "rig_light"
    GameState.credits = credits
    GameState.owned_weapons.clear()
    GameState.owned_medical.clear()
    GameState.owned_gear.clear()
    GameState.owned_throwables.clear()
    for sid in GameState.SUPPORT_PRICES.keys():
        GameState.owned_supports[String(sid)] = String(sid) == "marker_smoke"
    GameState.inventory = {}
    GameState.equipped_attachments.clear()
    GameState.deployed_throwables.clear()
    GameState.support_carry_by_type.clear()
    GameState.profile.unlocked.clear()
    for node_id in ["gun_ak74", "sup_ir"]:
        if not GameState.profile.unlocked.has(node_id):
            GameState.profile.unlocked.append(node_id)


func _open_app(w: float = 860.0, h: float = 480.0) -> void:
    _host = Control.new()
    _host.custom_minimum_size = Vector2(w, h)
    _host.size = Vector2(w, h)
    add_child(_host)
    _app = SupplyAppScript.new()
    _host.add_child(_app)
    _app.setup(self)
    _app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
    await get_tree().process_frame
    await get_tree().process_frame


func _close_app() -> void:
    if _host != null and is_instance_valid(_host):
        _host.queue_free()
        _host = null
        _app = null
        await get_tree().process_frame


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


func _slot(cat: String, id: String) -> Control:
    if _app == null:
        return null
    var grid: Variant = _app.get("_grid")
    if not (grid is Node):
        return null
    for c in (grid as Node).get_children():
        if c is Control and bool(c.get_meta("darkzone_grid_slot", false)):
            if String(c.get_meta("slot_category", "")) == cat and String(c.get_meta("slot_id", "")) == id:
                return c as Control
    return null


func _entry(cat: String, id: String) -> Dictionary:
    if _app == null:
        return {}
    return _app.call("_find_entry", cat, id)


func _cart_row(cat: String, id: String) -> Control:
    if _app == null:
        return null
    var list: Variant = _app.get("_cart_list")
    if not (list is Node):
        return null
    for c in (list as Node).get_children():
        if c is Control and String(c.get_meta("cart_cat", "")) == cat and String(c.get_meta("cart_id", "")) == id:
            return c as Control
    return null


func _mouse_click(slot: Control, double_click: bool) -> void:
    var ev := InputEventMouseButton.new()
    ev.button_index = MOUSE_BUTTON_LEFT
    ev.pressed = true
    ev.double_click = double_click
    slot.call("_gui_input", ev)


func _drag_to_tray(slot: Control, expect_accept: bool = true) -> Dictionary:
    var payload: Dictionary = slot.call("drag_payload")
    var tray: Variant = _app.get("_tray")
    var accepted := false
    if tray != null:
        accepted = bool(tray.call("_can_drop_data", Vector2.ZERO, payload))
    _ok(accepted == expect_accept, "货格拖拽负载可被右栏接受", {"accepted": accepted, "payload": payload})
    return {"tray": tray, "payload": payload}


func _switch_category(cat: String) -> void:
    _app.call("_set_category", cat)
    await get_tree().process_frame


func _unlock_sample(cat: String) -> Dictionary:
    for raw_e in _app.call("_entries", cat):
        var e0: Dictionary = raw_e
        if int(e0.get("price", 0)) <= 0:
            continue
        if bool(e0.get("can_buy", false)):
            return e0
        var id := String(e0.get("id", ""))
        var node_id := ""
        match cat:
            "weapon":
                var nw: Dictionary = GameState.profile.unlock_node_for("weapon", id)
                node_id = String(nw.get("id", ""))
            "gear":
                var ng: Dictionary = GameState.profile.unlock_node_for(GameState.gear_kind(id), GameState.gear_unlock_target(id))
                node_id = String(ng.get("id", ""))
            "support":
                var ns: Dictionary = GameState.profile.unlock_node_for("support", id)
                node_id = String(ns.get("id", ""))
            "attachment", "optic":
                var na: Dictionary = GameState.profile.unlock_node_for("attachment", id)
                node_id = String(na.get("id", ""))
        if node_id != "" and not GameState.profile.unlocked.has(node_id):
            GameState.profile.unlocked.append(node_id)
    _app.call("_refresh")
    for raw_e2 in _app.call("_entries", cat):
        var e2: Dictionary = raw_e2
        if int(e2.get("price", 0)) > 0 and bool(e2.get("can_buy", false)):
            return e2
    return {}


# ================================================================ 1. 初始与单击/双击

func _test_initial_and_click() -> void:
    _prepare_world(50000)
    await _open_app()
    _ok(int(_app.call("cart_total_units")) == 0 and _app.get("_cart").is_empty(), "初始待购清单为空")
    _ok(int(_app.call("cart_total_price")) == 0, "初始待购总价为 0")
    var confirm_btn: Button = _app.get("_confirm_btn")
    _ok(confirm_btn != null and confirm_btn.disabled and confirm_btn.text == "确认购买 ¥0", "初始确认购买按钮禁用且文案为 ¥0", confirm_btn.text if confirm_btn != null else "")
    var cash: Label = _app.get("_cash")
    _ok(cash != null and cash.text == "$50,000", "初始余额显示正确", cash.text if cash != null else "")
    _ok(GameState.credits == 50000 and not GameState.weapon_owned("ak74"), "初始未扣款且未拥有 ak74")

    var slot := _slot("weapon", "ak74")
    _ok(slot != null, "默认武器分区有 ak74 货格")
    if slot == null:
        await _close_app()
        return
    _mouse_click(slot, false)
    await get_tree().process_frame
    _ok(GameState.credits == 50000 and not GameState.weapon_owned("ak74") and _app.get("_cart").is_empty(), "单击货格只选中，不扣款不加购")
    _ok(bool(slot.get("_selected")), "单击后货格进入选中态")
    var kind_lbl: Label = _app.get("_detail_kind")
    var name_lbl: Label = _app.get("_detail_name")
    var price_lbl: Label = _app.get("_detail_price")
    var attr_lbl: Label = _app.get("_detail_attr")
    var limit_lbl: Label = _app.get("_detail_limit")
    _ok(kind_lbl.text == "武器" and name_lbl.text != "" and not name_lbl.text.begins_with("未选中"), "右侧详情读到选中武器", [kind_lbl.text, name_lbl.text])
    _ok(price_lbl.text.find("当前价 ¥") >= 0 and price_lbl.text.find("实物库存") >= 0, "武器详情显示当前价与实物库存", price_lbl.text)
    _ok(attr_lbl.text.find("口径") >= 0 and attr_lbl.text.find("伤害") >= 0 and attr_lbl.text.find("弹匣") >= 0 and attr_lbl.text.find("重量") >= 0, "武器详情展示口径/伤害/弹匣/重量真实属性", attr_lbl.text)
    _ok(limit_lbl.text.find("限制") >= 0 and limit_lbl.text.find("待购上限") >= 0, "详情显示限购/状态提示", limit_lbl.text)

    _mouse_click(slot, true)
    await get_tree().process_frame
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1, "双击货格加入待购 1 件", _app.call("cart_qty", "weapon", "ak74"))
    _ok(GameState.credits == 50000 and not GameState.weapon_owned("ak74"), "双击加入待购不扣款不发货")
    var add_btn := _find_named(slot, "BuyButton") as Button
    _ok(add_btn != null and add_btn.text == "加入待购" and not add_btn.disabled, "货格按钮为「加入待购」", add_btn.text if add_btn != null else "")
    if add_btn != null:
        add_btn.emit_signal("pressed")
        await get_tree().process_frame
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 2, "货格按钮再加 1 件，同 SKU 合并数量", _app.call("cart_qty", "weapon", "ak74"))
    _ok(GameState.credits == 50000 and not GameState.weapon_owned("ak74"), "按钮加购仍不扣款不发货")
    var row := _cart_row("weapon", "ak74")
    _ok(row != null and int(row.get_meta("cart_qty", 0)) == 2, "右栏生成待购行并合并为数量 2", row.get_meta("cart_qty", 0) if row != null else null)
    var qty_lbl := _find_named(row, "CartQtyLabel") as Label
    var sub_lbl := _find_named(row, "CartSubtotalLabel") as Label
    var price_ak := int(_entry("weapon", "ak74").get("price", 0))
    _ok(qty_lbl != null and qty_lbl.text == "2", "待购行显示数量 2", qty_lbl.text if qty_lbl != null else "")
    _ok(sub_lbl != null and sub_lbl.text == "¥%s" % _app.call("_money", price_ak * 2), "待购行显示小计 = 单价 × 2", sub_lbl.text if sub_lbl != null else "")
    var total_lbl: Label = _app.get("_cart_total")
    _ok(total_lbl != null and total_lbl.text == "¥%s" % _app.call("_money", price_ak * 2), "右栏合计等于待购小计", total_lbl.text if total_lbl != null else "")
    _ok(confirm_btn != null and not confirm_btn.disabled and confirm_btn.text == "确认购买 ¥%s" % _app.call("_money", price_ak * 2), "确认购买按钮显示正确总价且可用", confirm_btn.text if confirm_btn != null else "")
    _ok(_app.get("_last_error") == "" and _app.get("_feed").text.find("未扣款") >= 0, "加购反馈明确未扣款", _app.get("_feed").text)
    await _close_app()


# ================================================================ 2. 拖入清单、数量合并与上限、加减/清空

func _test_drag_merge_limits_controls() -> void:
    _prepare_world(50000)
    await _open_app()
    var tray_node: Variant = _app.get("_tray")
    _ok(tray_node != null and bool(tray_node.get_meta("supply_drop_target", false)), "右栏整栏是拖放目标")
    _ok(not bool(tray_node.get("_hot")), "初始拖放区不高亮")

    await _switch_category("item")
    var bandage_slot := _slot("item", "bandage")
    var bandage_entry := _entry("item", "bandage")
    var cap := GameState.medical_stack_max("bandage")
    _ok(bandage_slot != null and not bandage_entry.is_empty(), "物品分区找到 bandage")
    if bandage_slot != null:
        var drag_info := _drag_to_tray(bandage_slot)
        _ok(bool(tray_node.get("_hot")) and (tray_node.get_theme_stylebox("panel") as StyleBoxFlat).border_width_left == 2, "拖入右栏时 accepted 高亮生效")
        tray_node.call("_drop_data", Vector2.ZERO, drag_info["payload"])
        await get_tree().process_frame
        _ok(not bool(tray_node.get("_hot")), "拖放松手后高亮复位")
        _ok(int(_app.call("cart_qty", "item", "bandage")) == 1 and GameState.credits == 50000 and GameState.item_count("bandage") == 0, "拖入商品=加入待购 1 件，不扣款不发货")
        tray_node.call("_drop_data", Vector2.ZERO, drag_info["payload"])
        await get_tree().process_frame
        _ok(int(_app.call("cart_qty", "item", "bandage")) == 2 and GameState.credits == 50000, "重复拖入同 SKU 合并为 2 且不扣款")
        _ok(not bool(tray_node.call("_can_drop_data", Vector2.ZERO, {"type": "other"})), "右栏拒绝非 supply_item 负载")
        # 把 bandage 塞到上限：加入数量自动被堆叠剩余量夹住
        var ok_clamp: bool = _app.call("add_to_cart", "item", "bandage", 99)
        _ok(ok_clamp and int(_app.call("cart_qty", "item", "bandage")) == cap, "医疗待购数量夹到堆叠剩余上限 %d" % cap, _app.call("cart_qty", "item", "bandage"))
        _ok(not bool(_app.call("adjust_cart", "item", "bandage", 1)) and int(_app.call("cart_qty", "item", "bandage")) == cap, "到上限后 + 被拒且数量不变")
        var plus_at_cap := _find_named(_cart_row("item", "bandage"), "CartPlus") as Button
        _ok(plus_at_cap != null and plus_at_cap.disabled, "到上限后待购行 + 按钮禁用")
        _ok(GameState.credits == 50000 and GameState.item_count("bandage") == 0, "数量夹取过程仍不扣款不发货")

    # 手雷共享携带配额：不同 SKU 也一起受 max_throwables 限制
    _app.call("clear_cart")
    await _switch_category("throwable")
    var t_cap := GameState.max_throwables()
    var g_slot := _slot("throwable", "grenade")
    _ok(g_slot != null and t_cap == 4, "装备 rig_light 时手雷携带上限为 4")
    if g_slot != null:
        _app.call("add_to_cart", "throwable", "grenade", 3)
        _app.call("add_to_cart", "throwable", "smoke", 5)
        _ok(int(_app.call("cart_qty", "throwable", "grenade")) == 3, "手雷 grenade 待购 3 件")
        _ok(int(_app.call("cart_qty", "throwable", "smoke")) == 1, "跨 SKU 共享配额：smoke 只允许夹到 1 件", _app.call("cart_qty", "throwable", "smoke"))
        _ok(int(_app.call("cart_total_units")) == t_cap, "手雷待购总数量等于携带上限 4")
        _ok(not bool(_app.call("add_to_cart", "throwable", "grenade", 1)) and int(_app.call("cart_qty", "throwable", "grenade")) == 3, "手雷共享配额满后继续加购被拒")
        _ok(not bool(_app.call("adjust_cart", "throwable", "smoke", 1)) and int(_app.call("cart_qty", "throwable", "smoke")) == 1, "手雷共享配额满后 + 被拒")
        _ok(GameState.credits == 50000 and not GameState.throwable_owned("grenade") and int(GameState.deployed_throwables.get("grenade", 0)) == 0, "手雷待购夹取/拒绝均不扣款不占携带位")

    # 支援标记物共享携带配额
    _app.call("clear_cart")
    await _switch_category("support")
    var s_cap := GameState.support_carry_limit()
    var ir_slot := _slot("support", "marker_ir")
    _ok(ir_slot != null and s_cap == 4, "rig_light 支援携带上限为 4")
    _app.call("add_to_cart", "support", "marker_ir", 3)
    _app.call("add_to_cart", "support", "marker_smoke", 5)
    _ok(int(_app.call("cart_qty", "support", "marker_ir")) == 3, "支援 marker_ir 待购 3 件")
    _ok(int(_app.call("cart_qty", "support", "marker_smoke")) == 1, "支援跨 SKU 共享配额：marker_smoke 夹到 1 件", _app.call("cart_qty", "support", "marker_smoke"))
    _ok(int(_app.call("cart_total_units")) == s_cap, "支援待购总数量等于携带上限 4")
    _ok(not bool(_app.call("add_to_cart", "support", "marker_ir", 1)), "支援共享配额满后继续加购被拒")
    _ok(GameState.credits == 50000 and not GameState.support_owned("marker_ir"), "支援待购过程不扣款不买断")

    # +/-、最少 1、移除、清空
    _app.call("clear_cart")
    await _switch_category("item")
    _app.call("add_to_cart", "item", "bandage", 1)
    _app.call("_refresh_cart_ui")
    var bandage_row := _cart_row("item", "bandage")
    _ok(bandage_row != null, "清空后重新加购生成待购行")
    var minus_btn := _find_named(bandage_row, "CartMinus") as Button
    _ok(minus_btn != null and minus_btn.disabled and int(_app.call("cart_qty", "item", "bandage")) == 1, "数量为 1 时减号禁用且 qty 保持 1")
    _ok(not bool(_app.call("adjust_cart", "item", "bandage", -1)) and int(_app.call("cart_qty", "item", "bandage")) == 1, "程序调用减到 0 被拒，qty 下限为 1")
    var plus_btn := _find_named(bandage_row, "CartPlus") as Button
    if plus_btn != null:
        plus_btn.emit_signal("pressed")
        await get_tree().process_frame
    _ok(int(_app.call("cart_qty", "item", "bandage")) == 2, "待购行 + 按钮把数量加到 2")
    _ok(_find_named(_cart_row("item", "bandage"), "CartQtyLabel").text == "2", "待购行数量标签刷新为 2")
    var minus_now := _find_named(_cart_row("item", "bandage"), "CartMinus") as Button
    _ok(minus_now != null and not minus_now.disabled, "数量为 2 时新待购行的减号按钮可用")
    if minus_now != null:
        minus_now.emit_signal("pressed")
        await get_tree().process_frame
    _ok(int(_app.call("cart_qty", "item", "bandage")) == 1, "待购行 − 按钮把数量减回 1", _app.call("cart_qty", "item", "bandage"))
    var remove_btn := _find_named(_cart_row("item", "bandage"), "CartRemove") as Button
    if remove_btn != null:
        remove_btn.emit_signal("pressed")
        await get_tree().process_frame
    _ok(int(_app.call("cart_qty", "item", "bandage")) == 0 and _cart_row("item", "bandage") == null, "移除按钮删掉待购行")
    _ok(GameState.credits == 50000 and GameState.item_count("bandage") == 0, "数量调整与移除全程不扣款不发货")
    # 清空按钮
    _app.call("add_to_cart", "item", "bandage", 2)
    await _switch_category("weapon")
    _app.call("add_to_cart", "weapon", "ak74", 1)
    await get_tree().process_frame
    var clear_btn: Button = _app.get("_clear_cart_btn")
    _ok(clear_btn != null and not clear_btn.disabled and int(_app.call("cart_total_units")) == 3, "多 SKU 待购后清空按钮可用")
    if clear_btn != null:
        clear_btn.emit_signal("pressed")
        await get_tree().process_frame
    _ok(_app.get("_cart").is_empty() and int(_app.call("cart_total_units")) == 0, "清空按钮清空全部待购")
    _ok(GameState.credits == 50000 and GameState.item_count("bandage") == 0 and not GameState.weapon_owned("ak74"), "清空待购不扣款不发货")
    var confirm_btn: Button = _app.get("_confirm_btn")
    _ok(confirm_btn != null and confirm_btn.disabled and confirm_btn.text == "确认购买 ¥0", "清空后确认购买禁用并归零")
    _ok(_app.get("_cart_empty").visible and not _app.get("_cart_scroll").visible, "清空后显示空态并隐藏待购滚动区")
    await _close_app()


# ================================================================ 3. 搜索/筛选不丢待购

func _test_search_and_filters_preserve_cart() -> void:
    _prepare_world(50000)
    await _open_app()
    await _switch_category("weapon")
    _app.call("add_to_cart", "weapon", "ak74", 1)
    await _switch_category("item")
    _app.call("add_to_cart", "item", "bandage", 2)
    await _switch_category("weapon")
    await get_tree().process_frame
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1 and int(_app.call("cart_qty", "item", "bandage")) == 2, "搜索前待购有武器 1 + 医疗 2")

    var total_weapon: int = (_app.call("_entries", "weapon") as Array).size()
    _app.call("set_search_query", "AK 5.45")
    await get_tree().process_frame
    var grid: GridContainer = _app.get("_grid")
    var visible_n := grid.get_child_count()
    var result_lbl: Label = _app.get("_result_label")
    var empty_lbl: Label = _app.get("_empty_label")
    _ok(visible_n >= 1 and visible_n < total_weapon, "多关键词 AND 搜索「AK 5.45」缩小结果集", [visible_n, total_weapon])
    _ok(result_lbl != null and result_lbl.text == "显示 %d / %d 件" % [visible_n, total_weapon], "结果计数显示可见/总数", result_lbl.text if result_lbl != null else "")
    _ok(empty_lbl != null and not empty_lbl.visible, "有结果时不显示空态")
    var ak_slot := _slot("weapon", "ak74")
    _ok(ak_slot != null, "搜索「AK 5.45」能命中 ak74（名称+口径真实字段）")
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1 and int(_app.call("cart_qty", "item", "bandage")) == 2, "搜索过滤期间待购保持不变")
    _ok(GameState.credits == 50000, "搜索不触发扣款")

    # 类别字段+多词搜索：切到装具搜「装具 头盔」
    await _switch_category("gear")
    _app.call("set_search_query", "装具 头盔")
    await get_tree().process_frame
    grid = _app.get("_grid")
    _ok(grid.get_child_count() >= 1 and grid.get_child_count() <= 4, "类别+部位多词搜索命中头盔货格", grid.get_child_count())
    var all_helmet := true
    for c in grid.get_children():
        var e := _entry("gear", String(c.get_meta("slot_id", "")))
        if String(e.get("code", "")) != "HLM":
            all_helmet = false
    _ok(all_helmet, "「装具 头盔」搜索结果均为头盔 (HLM)")
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1 and int(_app.call("cart_qty", "item", "bandage")) == 2, "跨类别搜索不丢待购")
    # 二级筛选与搜索同时存在，且待购仍保留
    _app.call("set_search_query", "")
    _app.call("_set_gear_filter", "helmet")
    await get_tree().process_frame
    _ok((_app.get("_grid") as GridContainer).get_child_count() == 4, "清空搜索后装具头盔二级筛选显示 4 件")
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1 and int(_app.call("cart_qty", "item", "bandage")) == 2, "装具二级筛选不丢待购")
    # 空结果态与清空按钮
    _app.call("_set_gear_filter", "all")
    _app.call("set_search_query", "zzzz-没有这个")
    await get_tree().process_frame
    _ok((_app.get("_grid") as GridContainer).get_child_count() == 0, "无匹配时货架为空")
    empty_lbl = _app.get("_empty_label")
    _ok(empty_lbl != null and empty_lbl.visible and empty_lbl.text.find("没有匹配") >= 0, "无匹配显示空态提示", empty_lbl.text if empty_lbl != null else "")
    result_lbl = _app.get("_result_label")
    _ok(result_lbl != null and result_lbl.text.begins_with("显示 0 / "), "无匹配结果计数为 0", result_lbl.text if result_lbl != null else "")
    var clear_search: Button = _app.get("_search_clear")
    _ok(clear_search != null and not clear_search.disabled, "有搜索词时清空搜索按钮可用")
    if clear_search != null:
        clear_search.emit_signal("pressed")
        await get_tree().process_frame
    _ok(String(_app.get("_search_query")) == "" and (String(_app.get("_search_edit").text) == ""), "点清空按钮清空搜索框与查询")
    _ok((_app.get("_grid") as GridContainer).get_child_count() > 0, "清空搜索恢复当前分类全部货格")
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1 and int(_app.call("cart_qty", "item", "bandage")) == 2, "清空搜索后待购仍保持")
    await _close_app()


# ================================================================ 4. 8 类全部可买 & 确认后扣款/实物/库存回归

func _test_confirm_all_categories() -> void:
    _prepare_world(500000)
    await _open_app()
    var cats := ["weapon", "gear", "item", "throwable", "support", "attachment", "optic", "ammo"]
    var expected_attr := {
        "weapon": ["口径", "伤害"],
        "gear": ["重量"],
        "item": ["重量", "堆叠上限"],
        "throwable": ["买断状态", "重量"],
        "support": ["买断状态", "支援携带位"],
        "attachment": ["槽位", "买断"],
        "optic": ["槽位", "买断"],
        "ammo": ["口径", "每盒 30 发", "穿甲"],
    }
    var expected_price_word := {
        "weapon": "实物库存", "gear": "实物库存", "item": "背包库存",
        "throwable": "配额", "support": "配额", "attachment": "库存",
        "optic": "库存", "ammo": "库存",
    }
    for cat in cats:
        await _switch_category(cat)
        var entry := _unlock_sample(cat)
        await get_tree().process_frame
        _ok(not entry.is_empty(), "%s 存在可购买商品用于结算回归" % cat)
        if entry.is_empty():
            continue
        var id := String(entry.get("id", ""))
        var price := int(entry.get("price", 0))
        var slot := _slot(cat, id)
        _ok(slot != null, "%s/%s 货格已渲染" % [cat, id])
        if slot == null:
            continue
        var credits_before := GameState.credits
        var cash_before := GameState.credits
        _mouse_click(slot, false)
        await get_tree().process_frame
        _ok(GameState.credits == credits_before, "%s 单击货格只选中不扣款" % cat)
        var kind_lbl: Label = _app.get("_detail_kind")
        var name_lbl: Label = _app.get("_detail_name")
        var price_lbl: Label = _app.get("_detail_price")
        var attr_lbl: Label = _app.get("_detail_attr")
        _ok(name_lbl.text == String(entry.get("name", "")), "%s 详情标题等于商品名" % cat, [name_lbl.text, entry.get("name", "")])
        _ok(kind_lbl.text != "" and kind_lbl.text != "物品检视", "%s 详情显示真实类别" % cat, kind_lbl.text)
        _ok(price_lbl.text.find("当前价 ¥") >= 0 and price_lbl.text.find(String(expected_price_word.get(cat, ""))) >= 0, "%s 详情显示当前价与库存/配额字段" % cat, price_lbl.text)
        var attrs_ok := true
        for token in expected_attr[cat]:
            if attr_lbl.text.find(String(token)) < 0:
                attrs_ok = false
        _ok(attrs_ok and attr_lbl.text != "", "%s 详情展示真实属性 %s" % [cat, str(expected_attr[cat])], attr_lbl.text)

        # 记录购买前状态
        var copies_w := GameState.weapon_copies(id)
        var copies_g := GameState.gear_copies(id)
        var count_item := GameState.item_count(id)
        var owned_w_list := GameState.owned_weapons.count(id)
        var owned_g_list := GameState.owned_gear.count(id)
        var carry_t := int(GameState.deployed_throwables.get(id, 0))
        var carry_s := GameState.support_carry_count(id)
        var owned_att := GameState.owned_attachment(id)
        var qty := 2
        var ok_add: bool = _app.call("add_to_cart", cat, id, qty)
        _ok(ok_add and int(_app.call("cart_qty", cat, id)) == qty, "%s/%s 加入待购 ×%d" % [cat, id, qty])
        _ok(GameState.credits == credits_before, "%s 加购后仍未扣款" % cat)
        var confirm_btn: Button = _app.get("_confirm_btn")
        _ok(confirm_btn != null and not confirm_btn.disabled and confirm_btn.text == "确认购买 ¥%s" % _app.call("_money", price * qty), "%s 确认购买按钮显示总价 ¥%s" % [cat, str(price * qty)], confirm_btn.text if confirm_btn != null else "")
        if confirm_btn != null:
            confirm_btn.emit_signal("pressed")
            await get_tree().process_frame
        _ok(GameState.credits == credits_before - price * qty, "%s 确认购买扣款等于单价×2" % cat, "before=%d after=%d price=%d" % [credits_before, GameState.credits, price])
        _ok(_app.get("_last_error") == "", "%s 全部成功时 _last_error 为空" % cat, _app.get("_last_error"))
        _ok(_app.get("_feed").text.find("已购入") >= 0, "%s 成功反馈包含「已购入」" % cat, _app.get("_feed").text)
        var lp: Dictionary = _app.get("_last_purchase")
        _ok(String(lp.get("mode", "")) == "cart" and int(lp.get("spent", -1)) == price * qty and int(lp.get("units", -1)) == qty, "%s _last_purchase 汇总正确" % cat, lp)
        _ok(int(_app.call("cart_qty", cat, id)) == 0 and _app.get("_cart").is_empty(), "%s 成功后条目移出待购" % cat)
        _ok(confirm_btn != null and confirm_btn.disabled and confirm_btn.text == "确认购买 ¥0", "%s 结算后确认按钮归零禁用" % cat, confirm_btn.text if confirm_btn != null else "")
        var cash: Label = _app.get("_cash")
        _ok(cash.text == "$%s" % _app.call("_money", GameState.credits), "%s 结算后余额标签刷新" % cat, cash.text)
        match cat:
            "weapon":
                _ok(GameState.owned_weapons.count(id) == owned_w_list + qty and GameState.weapon_copies(id) == copies_w + qty, "武器确认后实物份数 +2", [GameState.weapon_copies(id), copies_w])
            "gear":
                _ok(GameState.owned_gear.count(id) == owned_g_list + qty and GameState.gear_copies(id) == copies_g + qty, "装具确认后实物份数 +2", [GameState.gear_copies(id), copies_g])
            "item":
                _ok(GameState.item_count(id) == count_item + qty, "医疗确认后背包库存 +2", [GameState.item_count(id), count_item])
            "throwable":
                _ok(GameState.throwable_owned(id) and int(GameState.deployed_throwables.get(id, 0)) == carry_t + qty, "手雷确认后携带枚数 +2", GameState.deployed_throwables)
            "support":
                _ok(GameState.support_owned(id) and GameState.support_carry_count(id) == carry_s + qty, "支援标记物确认后携带枚数 +2", GameState.support_carry_by_type)
            "attachment", "optic":
                _ok(GameState.owned_attachment(id) and GameState.item_count(id) == count_item + qty, "%s确认后买断并入库 2 件" % cat, [owned_att, GameState.item_count(id)])
            "ammo":
                _ok(GameState.item_count(id) == count_item + qty * 30, "弹药确认后库存 +60 发（2 盒）", [GameState.item_count(id), count_item])
        # 刷新后货格状态与库存同步
        var slot_after := _slot(cat, id)
        _ok(slot_after != null, "%s 结算后货架刷新出错仍能找到货格" % cat)
    await _close_app()


# ================================================================ 5. 余额不足/部分成功/保留失败项

func _test_partial_failures() -> void:
    _prepare_world(50000)
    await _open_app()
    await _switch_category("item")
    var price_b := int(_entry("item", "bandage").get("price", 120))
    var cap_b := GameState.medical_stack_max("bandage")
    var qty_req := mini(3, cap_b)
    _ok(qty_req >= 2, "bandage 堆叠上限足够测试部分购买", cap_b)
    GameState.credits = price_b * (qty_req - 1) + 10
    _app.call("_refresh")
    await get_tree().process_frame
    var credits_start := GameState.credits
    _app.call("add_to_cart", "item", "bandage", qty_req)
    await get_tree().process_frame
    _ok(int(_app.call("cart_qty", "item", "bandage")) == qty_req, "单 SKU 待购数量 %d" % qty_req)
    _ok(GameState.credits == credits_start and GameState.item_count("bandage") == 0, "余额不足前加购不扣款")
    var confirm_btn: Button = _app.get("_confirm_btn")
    if confirm_btn != null:
        confirm_btn.emit_signal("pressed")
        await get_tree().process_frame
    var want_success := qty_req - 1
    _ok(GameState.item_count("bandage") == want_success, "单 SKU 余额不足只成功 %d 件" % want_success, GameState.item_count("bandage"))
    _ok(GameState.credits == 10, "部分成功只扣成功件金额，余 10", GameState.credits)
    _ok(int(_app.call("cart_qty", "item", "bandage")) == 1, "失败剩余 1 件留在待购清单", _app.call("cart_qty", "item", "bandage"))
    _ok(_cart_row("item", "bandage") != null and _find_named(_cart_row("item", "bandage"), "CartQtyLabel").text == "1", "待购行刷新为剩余数量 1")
    var err: String = String(_app.get("_last_error"))
    _ok(err.find("部分成功") >= 0 and err.find("余额不足") >= 0 and err.find("保留") >= 0, "部分失败提示明确成功/余额不足/保留剩余", err)
    _ok(_app.get("_feed").text == err, "部分失败同时写入右栏反馈", _app.get("_feed").text)
    var lp: Dictionary = _app.get("_last_purchase")
    _ok(int(lp.get("units", -1)) == want_success and int(lp.get("spent", -1)) == price_b * want_success and not (lp.get("failed", []) as Array).is_empty(), "_last_purchase 如实记录部分成功与失败项", lp)
    var cash: Label = _app.get("_cash")
    _ok(cash.text == "$10", "部分失败后余额标签刷新为 $10", cash.text)
    # 补足余额后再次确认，失败剩余成功并清空
    GameState.credits = price_b
    _app.call("_refresh")
    await get_tree().process_frame
    var res2: Dictionary = _app.call("confirm_cart")
    await get_tree().process_frame
    _ok(bool(res2.get("ok", false)) and int(res2.get("units", 0)) == 1 and int(res2.get("spent", -1)) == price_b, "补足余额后再次确认剩余 1 件成功", res2)
    _ok(GameState.item_count("bandage") == qty_req and GameState.credits == 0 and _app.get("_cart").is_empty(), "再次确认后库存补足、余额 0、清单清空", [GameState.item_count("bandage"), GameState.credits])

    # 多 SKU：前一项成功、后一项余额不足；成功项移出、失败项保留
    await _close_app()
    _prepare_world(50000)
    await _open_app()
    var price_ak := int(_entry("weapon", "ak74").get("price", 0))
    var price_bandage := int(_entry("item", "bandage").get("price", 120))
    GameState.credits = price_bandage + 50
    _app.call("_refresh")
    await get_tree().process_frame
    await _switch_category("item")
    _app.call("add_to_cart", "item", "bandage", 1)
    await _switch_category("weapon")
    _app.call("add_to_cart", "weapon", "ak74", 1)
    await get_tree().process_frame
    _ok(String((_app.get("_cart").keys() as Array)[0]) == "item:bandage" and String((_app.get("_cart").keys() as Array)[1]) == "weapon:ak74", "待购按加入顺序结算（bandage 在前）")
    var res3: Dictionary = _app.call("confirm_cart")
    await get_tree().process_frame
    _ok(not bool(res3.get("ok", true)) and int(res3.get("units", 0)) == 1 and int(res3.get("spent", -1)) == price_bandage, "多 SKU 余额不足部分成功：仅 bandage 扣款", res3)
    _ok(GameState.item_count("bandage") == 1 and not GameState.weapon_owned("ak74"), "多 SKU 成功后项未扣款未发货", [GameState.item_count("bandage"), GameState.weapon_owned("ak74")])
    _ok(GameState.credits == 50, "多 SKU 部分失败余额只剩 50", GameState.credits)
    _ok(int(_app.call("cart_qty", "item", "bandage")) == 0 and int(_app.call("cart_qty", "weapon", "ak74")) == 1 and _cart_row("weapon", "ak74") != null, "成功 bandage 移出，失败 ak74 保留在清单")
    var fail_err: String = String(_app.get("_last_error"))
    _ok(fail_err.find("部分成功") >= 0 and fail_err.find("余额不足") >= 0 and fail_err.find("保留") >= 0, "多 SKU 部分失败提示明确", fail_err)
    _ok(not (res3.get("failed", []) as Array).is_empty() and String(res3["failed"][0].get("cat", "")) == "weapon", "返回失败项定位到武器 ak74", res3.get("failed", []))
    # 再点一次：全部失败不改库存/余额，清单保留
    var res4: Dictionary = _app.call("confirm_cart")
    await get_tree().process_frame
    _ok(not bool(res4.get("ok", true)) and int(res4.get("units", -1)) == 0 and int(res4.get("spent", -1)) == 0, "余额不足重试全部失败、实付 0", res4)
    _ok(GameState.credits == 50 and GameState.item_count("bandage") == 1 and not GameState.weapon_owned("ak74"), "全部失败时对余额/库存无副作用")
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1 and _app.get("_cart").size() == 1, "全部失败后失败项仍保留，未被静默清空")
    _ok(String(_app.get("_last_error")).find("购买失败") >= 0 and _app.get("_feed").text.find("未扣款") >= 0, "全部失败如实反馈未扣款", _app.get("_last_error"))
    _ok(price_ak > 50, "测试构造满足 ak74 票面价高于剩余 50", price_ak)
    await _close_app()


# ================================================================ 6. 未解锁/资格变化拒绝

func _test_locked_and_stale_cart() -> void:
    _prepare_world(50000)
    await _open_app()
    await _switch_category("weapon")
    var price_ak := int(_entry("weapon", "ak74").get("price", 0))
    var before := GameState.credits
    _app.call("add_to_cart", "weapon", "ak74", 1)
    await get_tree().process_frame
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1 and GameState.credits == before, "解锁状态下 ak74 可加入待购")
    # 取消解锁：已入清单的 SKU 结算时必须被实时资格校验拒绝
    while GameState.profile.unlocked.has("gun_ak74"):
        GameState.profile.unlocked.erase("gun_ak74")
    _app.call("_refresh")
    await get_tree().process_frame
    _ok(not bool(_entry("weapon", "ak74").get("can_buy", true)), "取消解锁后实时条目 can_buy=false")
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1, "货架刷新/资格变化不丢待购行（由确认时校验）")
    var confirm_btn: Button = _app.get("_confirm_btn")
    _ok(confirm_btn != null and not confirm_btn.disabled, "含失败风险条目时仍允许点确认以如实报告失败")
    if confirm_btn != null:
        confirm_btn.emit_signal("pressed")
        await get_tree().process_frame
    _ok(GameState.credits == before and not GameState.weapon_owned("ak74"), "未解锁拒绝购买且不扣款不发货")
    _ok(int(_app.call("cart_qty", "weapon", "ak74")) == 1 and _cart_row("weapon", "ak74") != null, "未解锁失败项保留在待购清单")
    var err: String = String(_app.get("_last_error"))
    _ok(err.find("购买失败") >= 0 and err.find("保留") >= 0 and err.find("不可购买") >= 0, "未解锁失败反馈明确且保留剩余", err)
    _ok(not bool(_app.call("purchase", "weapon", "ak74")), "直接 purchase 未解锁武器仍被拒")
    _ok(not bool(_app.call("add_to_cart", "weapon", "ak74", 1)) and int(_app.call("cart_qty", "weapon", "ak74")) == 1, "未解锁后继续加购被拒且数量不变")
    _ok(GameState.credits == before, "上述拒绝均未扣款")
    # 恢复解锁后可继续买成功
    if not GameState.profile.unlocked.has("gun_ak74"):
        GameState.profile.unlocked.append("gun_ak74")
    _app.call("_refresh")
    await get_tree().process_frame
    var res: Dictionary = _app.call("confirm_cart")
    await get_tree().process_frame
    _ok(bool(res.get("ok", false)) and GameState.weapon_owned("ak74") and GameState.credits == before - price_ak, "恢复解锁后确认原失败项成功扣款", res)
    _ok(_app.get("_cart").is_empty() and _app.get("_last_error") == "", "恢复后成功清空清单并清除错误")

    # 未解锁商品直接加购/直接买都被拒
    await _close_app()
    _prepare_world(50000)
    await _open_app()
    await _switch_category("weapon")
    var locked := {}
    for raw_l in _app.call("_entries", "weapon"):
        var el: Dictionary = raw_l
        if not bool(el.get("can_buy", false)) and not bool(el.get("owned", false)):
            locked = el
            break
    _ok(not locked.is_empty(), "存在未解锁武器用于拒绝测试")
    if not locked.is_empty():
        var lid := String(locked.get("id", ""))
        var c_before := GameState.credits
        var ok_cart: bool = _app.call("add_to_cart", "weapon", lid, 1)
        var ok_buy: bool = _app.call("purchase", "weapon", lid)
        _ok(not ok_cart and not ok_buy and int(_app.call("cart_qty", "weapon", lid)) == 0 and GameState.credits == c_before and not GameState.weapon_owned(lid), "未解锁武器不能加购/直接买且不扣款", lid)
        var slot_l := _slot("weapon", lid)
        var btn_l := _find_named(slot_l, "BuyButton") as Button
        _ok(btn_l != null and btn_l.disabled and btn_l.text == "未解锁", "未解锁武器货格按钮禁用并显示未解锁", btn_l.text if btn_l != null else "")
    await _close_app()


# ================================================================ 7. 860x480 / 880x540 布局与桌面入口

func _test_layout_and_desktop_entry() -> void:
    _prepare_world(50000)
    await _open_app(860.0, 480.0)
    var app_rect: Rect2 = _app.get_global_rect()
    _ok(app_rect.size.x <= 860.5 and app_rect.size.y <= 480.5, "SupplyApp 在 860x480 宿主内不撑破", app_rect)
    _ok(app_rect.size.x > 700.0 and app_rect.size.y > 350.0, "SupplyApp 实际占用足够工作区", app_rect)
    var tabs: Dictionary = _app.get("_tabs")
    var overflow_tabs: Array[String] = []
    for tid in tabs.keys():
        var b: Button = tabs[tid]
        var br: Rect2 = b.get_global_rect()
        if br.position.x < app_rect.position.x - 0.5 or br.end.x > app_rect.end.x + 0.5:
            overflow_tabs.append(String(tid))
    _ok(overflow_tabs.is_empty(), "860x480 下 8 个分类标签不横向溢出", overflow_tabs)
    var over_btns: Array[String] = []
    for tid2 in tabs.keys():
        var b2: Button = tabs[tid2]
        if b2.size.x < 40.0 or b2.size.y < 20.0:
            over_btns.append(String(tid2))
    _ok(over_btns.is_empty(), "8 个分类标签未被挤到不可点尺寸", over_btns)
    var tray: Control = _app.get("_tray")
    var tray_rect: Rect2 = tray.get_global_rect()
    _ok(tray_rect.size.x <= 210.0 and tray_rect.size.x >= 180.0, "右栏约 196px 宽", tray_rect.size)
    var confirm_btn: Button = _app.get("_confirm_btn")
    var cb_rect: Rect2 = confirm_btn.get_global_rect()
    _ok(cb_rect.size.x >= 80.0 and cb_rect.size.y >= 24.0, "确认购买按钮有可点尺寸", cb_rect.size)
    _ok(cb_rect.position.x >= tray_rect.position.x - 0.5 and cb_rect.end.x <= tray_rect.end.x + 0.5 and cb_rect.end.y <= tray_rect.end.y + 0.5, "确认购买按钮完整落在右栏内不被挤掉", {"tray": tray_rect, "button": cb_rect})
    var detail_scroll := _find_named(tray, "DetailScroll") as Control
    var cart_scroll := _app.get("_cart_scroll") as Control
    _ok(detail_scroll != null and detail_scroll.size.y >= 80.0, "选中详情滚动区有可读高度", detail_scroll.size if detail_scroll != null else null)
    _ok(cart_scroll != null and cart_scroll.size.y >= 30.0, "待购清单区保留可用高度", cart_scroll.size if cart_scroll != null else null)
    var grid: GridContainer = _app.get("_grid")
    if grid.get_child_count() > 0:
        var slot := grid.get_child(0) as Control
        _ok(slot.size.x >= 150.0 and slot.size.y >= 110.0, "货格在 860x480 下保持可读小格尺寸", slot.size)
        # 货格拖拽与右栏高亮/接受已由前文覆盖；检查货格不超出左列
        var shop_scroll := _find_named(_app, "ShopScroll") as Control
        _ok(slot.get_global_rect().position.x >= shop_scroll.get_global_rect().position.x - 0.5, "货格位于左侧货架区内")
    # 右栏实际高度和内容可见性
    _ok(tray_rect.size.y > 250.0, "右栏在 860x480 下有足够纵向高度", tray_rect.size.y)
    await _close_app()

    # 桌面入口挂载同一 SupplyApp（生涯基地共用的 RAVEN 终端入口）
    _prepare_world(50000)
    var desktop := TerminalDesktopScript.new()
    add_child(desktop)
    await get_tree().process_frame
    desktop.open_app("supply")
    await get_tree().process_frame
    await get_tree().process_frame
    var body: Variant = desktop.get("_window_body")
    var mounted: Node = null
    if body is Node and (body as Node).get_child_count() > 0:
        mounted = (body as Node).get_child(0)
    _ok(mounted != null and mounted.get_script() == SupplyAppScript, "桌面 open_app(supply) 挂载同一个 SupplyApp", mounted)
    var title_lbl: Variant = desktop.get("_window_title")
    _ok(title_lbl is Label and (title_lbl as Label).text == "军需处", "终端窗口标题仍为军需处")
    desktop.close_app()
    await get_tree().process_frame
    desktop.queue_free()
    await get_tree().process_frame


func _on_watchdog_timeout() -> void:
    printerr("SUPPLYAPP: TIMEOUT 90s, failed=%d/%d" % [_failed, _total])
    get_tree().quit(2)


func _finish() -> void:
    if _failed == 0:
        print("SUPPLYAPP: PASS %d/%d" % [_total, _total])
    else:
        print("SUPPLYAPP: FAIL %d/%d" % [_failed, _total])
        for l in _fail_lines:
            printerr("SUPPLYAPP:   - " + l)
    get_tree().quit(0 if _failed == 0 else 1)
