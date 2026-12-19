extends Node

## 军需处「装具」分区自检（mcode）：分区标签 / 装具货格数量与字段 / 二级筛选 / 门禁 / 待购确认与买断扣款。
## 运行：godot --headless --path <repo> res://dev/mcode_supply_gear_check.tscn

const SupplyAppScript := preload("res://scripts/ui/terminal/apps/supply_app.gd")

var _total := 0
var _failed := 0
var _fail_lines: Array[String] = []
var _app: Node = null
var _host: Control = null
var _watchdog: SceneTreeTimer = null


func _ok(cond: bool, label: String, detail: Variant = "") -> void:
	_total += 1
	if cond:
		print("GEARSHOP: ok  %s" % label)
	else:
		_failed += 1
		var line := "%s | %s" % [label, str(detail)]
		_fail_lines.append(line)
		printerr("GEARSHOP: FAIL  %s" % line)


func _ready() -> void:
	GameState.skip_save_load = true
	_watchdog = get_tree().create_timer(45.0)
	_watchdog.timeout.connect(_on_watchdog_timeout)
	await get_tree().process_frame
	var snap := _snapshot()
	await _run()
	_restore(snap)
	await get_tree().process_frame
	_finish()


func _snapshot() -> Dictionary:
	return {
		"credits": GameState.credits,
		"owned_gear": GameState.owned_gear.duplicate(),
		"unlocked": GameState.profile.unlocked.duplicate(),
		"unlock_all": GameState.unlock_all,
		"training_range": GameState.training_range,
		"infinite_funds": GameState.infinite_funds,
		"economy_enabled": GameState.economy_enabled,
		"run_active": GameState.campaign.run_active,
		"skip_save_load": GameState.skip_save_load,
	}


func _restore(s: Dictionary) -> void:
	GameState.credits = int(s.get("credits", GameState.credits))
	GameState.owned_gear.clear()
	for v in s.get("owned_gear", []):
		GameState.owned_gear.append(String(v))
	GameState.profile.unlocked.clear()
	for v in s.get("unlocked", []):
		GameState.profile.unlocked.append(String(v))
	GameState.unlock_all = bool(s.get("unlock_all", false))
	GameState.training_range = bool(s.get("training_range", false))
	GameState.infinite_funds = bool(s.get("infinite_funds", false))
	GameState.economy_enabled = bool(s.get("economy_enabled", true))
	GameState.campaign.run_active = bool(s.get("run_active", false))
	GameState.skip_save_load = bool(s.get("skip_save_load", true))


func _prepare() -> void:
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.infinite_funds = false
	GameState.economy_enabled = true
	GameState.campaign.run_active = false
	GameState.skip_save_load = true
	GameState.credits = 60000
	GameState.owned_gear.clear()
	GameState.profile.unlocked.clear()


func _entry_by_id(id: String) -> Dictionary:
	for e in _app.call("_entries", "gear"):
		if String((e as Dictionary).get("id", "")) == id:
			return e
	return {}


func _gear_row_visible() -> bool:
	var row: Variant = _app.get("_gear_row")
	return row is Control and (row as Control).visible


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


func _find_gear_slot(id: String) -> Control:
	var grid: Variant = _app.get("_grid")
	if grid is Node:
		for c in (grid as Node).get_children():
			if c is Control and String(c.get_meta("slot_category", "")) == "gear" \
					and String(c.get_meta("slot_id", "")) == id:
				return c as Control
	return null


func _run() -> void:
	_prepare()
	_host = Control.new()
	_host.custom_minimum_size = Vector2(1280, 720)
	_host.size = Vector2(1280, 720)
	add_child(_host)
	_app = SupplyAppScript.new()
	_host.add_child(_app)
	_app.setup(self)
	_app.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	await get_tree().process_frame
	await get_tree().process_frame

	var tabs: Dictionary = _app.get("_tabs")
	for id in ["weapon", "gear", "item", "throwable", "support", "attachment", "optic", "ammo"]:
		_ok(tabs.has(id), "分区标签含 " + id, str(tabs.keys()))

	# ---------- 装具货格 ----------
	var all_entries: Array = _app.call("_entries", "gear")
	var codes := {}
	var ids := {}
	var bad_fields := 0
	for raw_e in all_entries:
		var e: Dictionary = raw_e
		var code := String(e.get("code", ""))
		codes[code] = int(codes.get(code, 0)) + 1
		var eid := String(e.get("id", ""))
		if ids.has(eid):
			bad_fields += 1
		ids[eid] = true
		if String(e.get("cat", "")) != "gear" or int(e.get("price", 0)) <= 0 \
				or String(e.get("name", "")) == "" or String(e.get("sub", "")) == "":
			bad_fields += 1
	_ok(all_entries.size() == 33, "装具全部货格 33 件（头4/面3/耳4/甲3/板16/挂3）", all_entries.size())
	_ok(int(codes.get("HLM", 0)) == 4 and int(codes.get("MSK", 0)) == 3 and int(codes.get("HDS", 0)) == 4 \
		and int(codes.get("ARM", 0)) == 3 and int(codes.get("PLT", 0)) == 16 and int(codes.get("RIG", 0)) == 3,
		"装具六类件数正确", str(codes))
	_ok(bad_fields == 0, "装具货格 id 不重复且字段完整", bad_fields)

	for sid in ["carrier_light", "plate_composite_1", "helmet_steel"]:
		var se := _entry_by_id(sid)
		_ok(not se.is_empty() and bool(se.get("owned", false)) and String(se.get("status", "")) == "已拥有" \
			and String(se.get("action", "")) == "再购一件", "开局配发装具 %s 显示已拥有且可再购一件" % sid, se)

	# ---------- 二级筛选 ----------
	_app.call("_set_category", "gear")
	await get_tree().process_frame
	_ok(_gear_row_visible(), "切到装具分区显示二级筛选条")
	_app.call("_set_gear_filter", "plate")
	await get_tree().process_frame
	var plate_rows: Array = _app.call("_entries", "gear")
	var all_plate := not plate_rows.is_empty()
	for raw_p in plate_rows:
		if String((raw_p as Dictionary).get("code", "")) != "PLT":
			all_plate = false
	_ok(plate_rows.size() == 16 and all_plate, "插板筛选只剩 16 块插板", plate_rows.size())
	_ok(int(_app.call("_tab_count", "gear")) == 33, "装具标签件数不受二级筛选影响", _app.call("_tab_count", "gear"))
	var grid: Variant = _app.get("_grid")
	var grid_n: int = (grid as GridContainer).get_child_count() if grid is GridContainer else -1
	_ok(grid_n == 16, "插板筛选后网格 16 格", grid_n)
	if grid is GridContainer and (grid as GridContainer).get_child_count() > 0:
		var first_slot := (grid as GridContainer).get_child(0) as Control
		_ok(first_slot != null and String(first_slot.get_meta("slot_category", "")) == "gear", "装具货格槽类别为 gear", first_slot.get_meta("slot_category", "") if first_slot != null else null)
	_app.call("_set_gear_filter", "helmet")
	await get_tree().process_frame
	_ok((_app.call("_entries", "gear") as Array).size() == 4, "头盔筛选 4 件", (_app.call("_entries", "gear") as Array).size())
	_app.call("_set_gear_filter", "all")
	await get_tree().process_frame
	_ok((_app.call("_entries", "gear") as Array).size() == 33, "回到全部 33 件", (_app.call("_entries", "gear") as Array).size())
	_app.call("_set_category", "weapon")
	await get_tree().process_frame
	_ok(not _gear_row_visible(), "切到武器分区隐藏装具筛选条")

	# ---------- 新采购交互：单击只选中，按钮加入待购不扣款，确认后才扣款 ----------
	_app.call("_set_category", "gear")
	await get_tree().process_frame
	var cart_pick := {}
	for raw_c in _app.call("_entries", "gear"):
		var c: Dictionary = raw_c
		if bool(c.get("can_buy", false)):
			cart_pick = c
			break
	_ok(not cart_pick.is_empty(), "存在可加入待购的装具用于交互断言")
	if not cart_pick.is_empty():
		var cid := String(cart_pick.get("id", ""))
		var cprice := int(cart_pick.get("price", 0))
		var copies_c := GameState.gear_copies(cid)
		var credits_c := GameState.credits
		var cslot := _find_gear_slot(cid)
		_ok(cslot != null, "找到可购买的装具货格 %s" % cid)
		if cslot != null:
			_app.call("_on_slot_focus", cslot)
			await get_tree().process_frame
			var detail_name: Variant = _app.get("_detail_name")
			_ok(GameState.credits == credits_c and GameState.gear_copies(cid) == copies_c, "单击装具货格只选中不扣款不增实物", GameState.credits)
			_ok(detail_name is Label and (detail_name as Label).text == String(cart_pick.get("name", "")), "右侧详情显示选中的装具名称", (detail_name as Label).text if detail_name is Label else detail_name)
			var add_btn := _find_named(cslot, "BuyButton") as Button
			_ok(add_btn != null and not add_btn.disabled and add_btn.text == "加入待购", "装具货格按钮为可点的「加入待购」", add_btn.text if add_btn != null else "")
			if add_btn != null:
				add_btn.emit_signal("pressed")
				await get_tree().process_frame
				_ok(GameState.credits == credits_c and GameState.gear_copies(cid) == copies_c and int(_app.call("cart_qty", "gear", cid)) == 1, "装具加入待购不扣款不增实物", _app.call("cart_qty", "gear", cid))
				var confirm_btn := _find_named(_app.get("_tray"), "ConfirmPurchaseButton") as Button
				_ok(confirm_btn != null and not confirm_btn.disabled and confirm_btn.text.find("确认购买") >= 0, "待购非空时确认购买按钮可用", confirm_btn.text if confirm_btn != null else "")
				if confirm_btn != null:
					confirm_btn.emit_signal("pressed")
					await get_tree().process_frame
				_ok(GameState.gear_copies(cid) == copies_c + 1 and GameState.credits == credits_c - cprice, "确认购买后装具实物 +1 并扣标价", "copies=%d credits=%d→%d" % [GameState.gear_copies(cid), credits_c, GameState.credits])
				_ok(int(_app.call("cart_qty", "gear", cid)) == 0, "确认后成功装具条目移出待购")

	# ---------- 门禁：未解锁不能买 ----------
	_app.call("_set_category", "gear")
	await get_tree().process_frame
	var locked_entry := {}
	for raw_l in _app.call("_entries", "gear"):
		var d: Dictionary = raw_l
		if not bool(d.get("can_buy", false)) and not bool(d.get("owned", false)):
			locked_entry = d
			break
	_ok(not locked_entry.is_empty(), "存在未解锁装具（门禁用例）", str(locked_entry))
	if not locked_entry.is_empty():
		var before_c := GameState.credits
		var ok_locked := bool(_app.call("purchase", "gear", String(locked_entry.get("id", ""))))
		_ok(not ok_locked and GameState.credits == before_c, "未解锁装具不能购买且不扣款", locked_entry.get("id", ""))

	# ---------- 买断 ----------
	var pick := {}
	for raw_b in _app.call("_entries", "gear"):
		if bool((raw_b as Dictionary).get("can_buy", false)):
			pick = raw_b
			break
	if pick.is_empty():
		for raw_u in _app.call("_entries", "gear"):
			var u: Dictionary = raw_u
			if bool(u.get("owned", false)):
				continue
			var gid := String(u.get("id", ""))
			var node: Dictionary = GameState.profile.unlock_node_for(GameState.gear_kind(gid), GameState.gear_unlock_target(gid))
			if not node.is_empty():
				GameState.profile.unlocked.append(String(node.get("id", "")))
				break
		for raw_b2 in _app.call("_entries", "gear"):
			if bool((raw_b2 as Dictionary).get("can_buy", false)):
				pick = raw_b2
				break
	_ok(not pick.is_empty(), "存在在售可买断的装具", "")
	if not pick.is_empty():
		var pid := String((pick as Dictionary).get("id", ""))
		var pprice := int((pick as Dictionary).get("price", 0))
		var before := GameState.credits
		var copies_before := GameState.gear_copies(pid)
		var bought := bool(_app.call("purchase", "gear", pid))
		_ok(bought, "购买装具 %s 成功" % pid)
		_ok(GameState.credits == before - pprice, "购买扣款等于标价", "before=%d after=%d price=%d" % [before, GameState.credits, pprice])
		_ok(GameState.gear_owned(pid), "购买后 gear_owned 为真", pid)
		_ok(GameState.gear_copies(pid) == copies_before + 1, "购买后持有实物份数恰好加一", "%d→%d" % [copies_before, GameState.gear_copies(pid)])
		await get_tree().process_frame
		var after_e := _entry_by_id(pid)
		_ok(String(after_e.get("status", "")) == "已拥有" and String(after_e.get("action", "")) == "再购一件", "购买后货格变为已拥有且可再购一件", after_e)
		var lp: Dictionary = _app.get("_last_purchase")
		_ok(String(lp.get("id", "")) == pid and String(lp.get("cat", "")) == "gear", "_last_purchase 记录装具购买", lp)
		var feed: Variant = _app.get("_feed")
		_ok(feed is Label and (feed as Label).text.find("已购入") >= 0, "购买反馈显示已购入", (feed as Label).text if feed is Label else feed)
		var credits_again := GameState.credits
		var copies_again := GameState.gear_copies(pid)
		var bought_again := bool(_app.call("purchase", "gear", pid))
		_ok(bought_again and GameState.gear_copies(pid) == copies_again + 1 and GameState.credits == credits_again - pprice, "再购一件新增第二份实物并再扣一份标价", "copies=%d credits=%d→%d" % [GameState.gear_copies(pid), credits_again, GameState.credits])


func _on_watchdog_timeout() -> void:
	printerr("GEARSHOP: TIMEOUT 45s, failed=%d/%d" % [_failed, _total])
	get_tree().quit(2)


func _finish() -> void:
	if _failed == 0:
		print("GEARSHOP: PASS %d/%d" % [_total, _total])
	else:
		print("GEARSHOP: FAIL %d/%d" % [_failed, _total])
		for l in _fail_lines:
			printerr("GEARSHOP:   - " + l)
	get_tree().quit(0 if _failed == 0 else 1)
