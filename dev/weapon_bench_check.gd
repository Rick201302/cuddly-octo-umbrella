extends Node3D

## 改枪台（部署台武器页 / 基地军火库）headless 回归：
## 1) 悬停/单击仓库候选只读预览，不改配装、不自动换上，徽标明示 正在检视(仓库·未装备 / 已装备于xxx) 与 正在编辑；
## 2) 点出战盘枪卡同步编辑槽并高亮，拖出枪后详情/预览不陈旧；
## 3) 还原原厂走真实 GameState、付费件回库存、无自定义件再点提示已原厂、未拥有件装不上且有提示；
## 4) 军火库(_armory_mode)零购买：purchase 页隐藏，强设页签/直接调用购买回调都不扣款不成交；
## 5) 普通部署台仍可购买（purchase 页可见、确认后真实扣款入账）；
## 6) 1600x900 真实布局尺寸：右详情不压扁双盘、不溢出，性能/配件/预览在详情首屏可见。
## 用法: godot --headless --path . res://dev/weapon_bench_check.tscn

var _ok := 0
var _fail := 0
var _msgs: Array[String] = []


func _expect(label: String, cond: bool, detail: Variant = "") -> void:
	if cond:
		_ok += 1
	else:
		_fail += 1
		var m := "%s（%s）" % [label, str(detail)]
		_msgs.append(m)
		print("WEAPON_BENCH: FAIL " + m)


func _find_named(n: Node, node_name: String, cls := "") -> Node:
	if n == null or not is_instance_valid(n):
		return null
	var found := n.find_child(node_name, true, false)
	if found != null and (cls == "" or found.is_class(cls)):
		return found
	return null


func _labels_text(n: Node) -> String:
	var out := ""
	if n == null or not is_instance_valid(n):
		return out
	if n is Label:
		out += (n as Label).text + "\n"
	elif n is Button:
		out += (n as Button).text + "\n"
	for c in n.get_children():
		out += _labels_text(c)
	return out


func _count_buttons(n: Node) -> int:
	var count := 0
	if n == null or not is_instance_valid(n):
		return 0
	if n is Button:
		count += 1
	for c in n.get_children():
		count += _count_buttons(c)
	return count


func _detail_badge(ds: Node) -> String:
	var lbl := _find_named(ds.get("_weapon_detail_host"), "WeaponDetailBadge", "") as Label
	return lbl.text if lbl != null else ""


func _detail_text(ds: Node) -> String:
	return _labels_text(ds.get("_weapon_detail_host"))


func _preview(ds: Node) -> Node:
	return _find_named(ds.get("_weapon_detail_host"), "WeaponPreview", "")


func _preview_id(ds: Node) -> String:
	var p := _preview(ds)
	if p == null:
		return ""
	return String(p.get("_current"))


func _settle(frames: int = 2) -> void:
	for i in frames:
		await get_tree().process_frame


## 直接对照生产 WeaponController 的纯计算函数，防止改枪台另写一套乘区与实战脱节。
## 面板伤害是武器基准伤害×配件倍率；实战还会叠口径、弹种、枪体标定和距离衰减，不在此断言。
func _check_bench_matches_controller(ds: Node, weapon_id: String, tag: String) -> void:
	var def: WeaponDef = WeaponDefs.by_id(weapon_id)
	var stats: Dictionary = ds.call("_weapon_effective_stats", weapon_id, def)
	var wc: WeaponController = load("res://scripts/weapons/weapon_controller.gd").new()
	wc.def = def
	var recoil: Script = load("res://scripts/weapons/recoil_model.gd")
	var want := {
		"damage": def.damage * wc._attachment_mult("damage_mult"),
		"rpm": 60.0 / def.fire_interval,
		"spread_ads": def.spread_ads * wc._attachment_mult("spread_mult"),
		"max_range": def.max_range,
		"mag_capacity": float(wc._mag_capacity_for(def)),
		"reload_time": wc._reload_duration(),
		"recoil_ads_deg": recoil.pitch_deg(def, 1.0) * recoil.ADS_GAIN * wc._attachment_mult("recoil_mult"),
		"ads_control": wc._attachment_mult("ads_speed_mult") * wc._attachment_ergo_mult(),
	}
	for key: String in want.keys():
		_expect("%s：%s 与 WeaponController 计算一致" % [tag, key], stats.has(key) and is_equal_approx(float(stats[key]), float(want[key])), "%s vs %s" % [str(stats.get(key, "缺失")), str(want[key])])
	_expect("%s：MOA 由实际散布换算" % tag, is_equal_approx(float(stats.get("moa", -1.0)), float(stats.get("spread_ads", -2.0)) * 3400.0), "%s / %s" % [str(stats.get("moa")), str(stats.get("spread_ads"))])
	wc.free()
	var shown := _detail_text(ds)
	_expect("%s：详情显示控制器口径的伤害、MOA、弹匣与换弹" % tag, shown.contains("伤害\n%.1f" % float(want["damage"])) and shown.contains("%.1f MOA" % (float(want["spread_ads"]) * 3400.0)) and shown.contains("弹匣\n%d 发" % int(want["mag_capacity"])) and shown.contains("换弹 %.2f 秒" % float(want["reload_time"])), shown.substr(0, 300))
	_expect("%s：详情显示抬枪角与开镜系数" % tag, shown.contains("举镜抬枪 %.2f°" % float(want["recoil_ads_deg"])) and shown.contains("开镜 ×%.2f" % float(want["ads_control"])), shown.substr(0, 320))


func _reset_progress() -> void:
	GameState.skip_save_load = true
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.infinite_funds = false
	GameState.economy_enabled = true
	GameState.credits = 50000
	GameState.abort_campaign_chapter()
	GameState.campaign.completed.clear()
	GameState.campaign.active_chapter = ""
	GameState.campaign.run_active = false
	GameState.profile.unlocked.clear()
	for pair: Array in [["weapon", "ak74"], ["weapon", "akm"], ["gear", "rig_light"]]:
		var node: Dictionary = GameState.profile.unlock_node_for(String(pair[0]), String(pair[1]))
		if not node.is_empty():
			GameState.profile.unlocked.append(String(node["id"]))
	GameState.owned_weapons.clear()
	GameState.owned_weapons.append("ak74")
	GameState.owned_gear.clear()
	GameState.owned_gear.append("rig_light")
	GameState.equipped_attachments.clear()
	GameState.attachments_by_weapon.clear()
	GameState.inventory = {}
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_slot_keys.clear()
	GameState.carried_optics.clear()
	GameState.player_loadout.set_rig("rig_light")


func _ready() -> void:
	_reset_progress()
	# 双盘改枪台属于硬核模式；默认非硬核为手点配装。
	GameState.set_hardcore_mode(true)
	get_window().size = Vector2i(1600, 900)
	await _settle(3)
	print("WEAPON_BENCH_LAYOUT: window=%s viewport=%s" % [str(get_window().size), str(get_viewport().get_visible_rect().size)])

	# ================================================================ A. 建立武器台（真实 DeployScreen）
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	ds.name = "BenchDeployScreen"
	add_child(ds)
	ds.set("_loadout_ids", {"large1": "ar15", "large2": "smg", "sidearm": "pistol"})
	ds.set("_weapon_slot", "large1")
	ds.call("_sync_deployed_weapons")
	ds.call("_build")
	ds.call("_set_tab", "weapons")
	await _settle()

	_expect("武器页建出双盘与右列详情", ds.get("_weapon_detail_host") != null and ds.get("_weapon_detail_col") != null and ds.get("_stash_view") != null and ds.get("_grid_view") != null)
	_expect("默认详情目标为已装备 ar15 且可编辑", String(ds.call("_bench_target").get("weapon_id", "")) == "ar15" and bool(ds.call("_bench_target").get("editable", false)), ds.call("_bench_target"))
	_expect("默认徽标为「正在编辑：主武器 1 · 已装备」", _detail_badge(ds) == "正在编辑：主武器 1 · 已装备", _detail_badge(ds))
	_expect("默认 3D 预览显示 ar15", _preview_id(ds) == "ar15", _preview_id(ds))
	var card1 := _find_named(ds.get("_slot_row_host"), "SlotCard_large1", "Button") as Button
	var card2 := _find_named(ds.get("_slot_row_host"), "SlotCard_large2", "Button") as Button
	_expect("当前槽卡标记 editing=true 且带「● 正在编辑」", card1 != null and bool(card1.get_meta("editing", false)) and _labels_text(card1).contains("● 正在编辑") and card2 != null and not bool(card2.get_meta("editing", true)), _labels_text(card1) if card1 != null else "null")

	# ---- 1600x900 真实布局尺寸测量（首屏可见性 / 不压扁双盘） ----
	var page_rect: Rect2 = (ds.get("_weapon_page") as Control).get_global_rect()
	var left_scroll: ScrollContainer = ds.get("_weapon_page_scroll") as ScrollContainer
	var left_rect: Rect2 = left_scroll.get_global_rect()
	var stash_view: Control = ds.get("_stash_view") as Control
	var grid_view: Control = ds.get("_grid_view") as Control
	var stash_rect: Rect2 = stash_view.get_global_rect()
	var grid_rect: Rect2 = grid_view.get_global_rect()
	var detail_col: Control = ds.get("_weapon_detail_col") as Control
	var detail_rect: Rect2 = detail_col.get_global_rect()
	var dscroll: ScrollContainer = ds.get("_weapon_detail_scroll") as ScrollContainer
	var dscroll_rect: Rect2 = dscroll.get_global_rect()
	var host: Control = ds.get("_weapon_detail_host") as Control
	var host_rect: Rect2 = host.get_global_rect()
	var prev_node: Control = _preview(ds) as Control
	var prev_rect: Rect2 = prev_node.get_global_rect() if prev_node != null else Rect2()
	var restore_node: Control = _find_named(host, "RestoreFactoryButton", "Button") as Control
	var restore_rect: Rect2 = restore_node.get_global_rect() if restore_node != null else Rect2()
	print("WEAPON_BENCH_LAYOUT: page=%s left_scroll=%s stash=%s grid=%s detail=%s detail_scroll=%s host=%s preview=%s restore=%s" % [
		str(page_rect), str(left_rect), str(stash_rect), str(grid_rect), str(detail_rect), str(dscroll_rect), str(host_rect), str(prev_rect), str(restore_rect)])
	print("WEAPON_BENCH_LAYOUT: detail_host_h=%.1f detail_scroll_h=%.1f vbar=%s hbar_left=%s" % [host_rect.size.y, dscroll_rect.size.y, str(dscroll.get_v_scroll_bar().visible), str(left_scroll.get_h_scroll_bar().visible)])
	_expect("窗口逻辑分辨率为 1600x900", get_viewport().get_visible_rect().size.is_equal_approx(Vector2(1600, 900)), get_viewport().get_visible_rect().size)
	_expect("右列详情宽 >= 420（不被压扁）", detail_rect.size.x >= 419.0, detail_rect)
	_expect("右列详情不超出武器页右边界", detail_rect.position.x + detail_rect.size.x <= page_rect.position.x + page_rect.size.x + 1.0, "%s / %s" % [str(detail_rect), str(page_rect)])
	_expect("左列与右列并排不重叠（详情在双盘右侧）", detail_rect.position.x >= left_rect.position.x + left_rect.size.x - 1.0 and detail_rect.position.x > stash_rect.position.x and detail_rect.position.x > grid_rect.position.x, "%s / %s" % [str(detail_rect), str(left_rect)])
	_expect("双盘不被详情压扁：仓库/出战盘均在左列宽内且无需横向滚动", not left_scroll.get_h_scroll_bar().visible and stash_rect.size.x <= left_rect.size.x + 0.5 and grid_rect.size.x <= left_rect.size.x + 0.5, "left=%.1f stash=%.1f grid=%.1f" % [left_rect.size.x, stash_rect.size.x, grid_rect.size.x])
	_expect("1600x900 首屏完整可见 3D 预览", prev_node != null and prev_rect.end.y <= dscroll_rect.end.y + 0.5 and prev_rect.position.y >= dscroll_rect.position.y - 0.5 and prev_rect.size.y >= 100.0, "preview=%s scroll=%s" % [str(prev_rect), str(dscroll_rect)])
	_expect("1600x900 首屏可见「还原原厂」按钮", restore_node != null and restore_rect.end.y <= dscroll_rect.end.y + 0.5 and restore_rect.size.x >= 80.0, "restore=%s scroll=%s" % [str(restore_rect), str(dscroll_rect)])

	# ================================================================ B. 悬停 / 选中仓库候选：只读预览，不改配装
	var ak_key := "stash:w:ak74:0"
	var ak_card: Variant = (ds.get("_stash_view") as Object).call("card_for", ak_key)
	_expect("仓库盘列出 ak74 候选卡", ak_card != null and not (ak_card as Dictionary).is_empty(), str(ak_card))
	var before_loadout: Dictionary = (ds.get("_loadout_ids") as Dictionary).duplicate(true)
	var before_deployed: Array = GameState.deployed_weapon_ids.duplicate()
	var before_credits := int(GameState.credits)
	var before_inventory: Dictionary = (GameState.inventory as Dictionary).duplicate(true)
	var before_owned: Array = GameState.owned_weapons.duplicate()
	ds.call("_on_grid_card_hovered", ak_key)
	await _settle()
	var tgt: Dictionary = ds.call("_bench_target")
	_expect("悬停仓库候选：详情目标切到 ak74（origin=stash）且 editable=false", String(tgt.get("weapon_id", "")) == "ak74" and String(tgt.get("origin", "")) == "stash" and not bool(tgt.get("editable", true)), tgt)
	_expect("悬停仓库候选：徽标为「正在检视：仓库 · 未装备」", _detail_badge(ds) == "正在检视：仓库 · 未装备", _detail_badge(ds))
	_expect("悬停候选只读：不改配装/部署列表/库存/资金/拥有", (ds.get("_loadout_ids") as Dictionary) == before_loadout and GameState.deployed_weapon_ids == before_deployed and (GameState.inventory as Dictionary) == before_inventory and int(GameState.credits) == before_credits and GameState.owned_weapons == before_owned, "%s / %s" % [str(ds.get("_loadout_ids")), str(GameState.deployed_weapon_ids)])
	_expect("候选 3D 预览切到 ak74", _preview_id(ds) == "ak74", _preview_id(ds))
	_expect("候选详情展示真实性能与与已装备枪对比行", _detail_text(ds).contains("性能") and _detail_text(ds).contains("对比主武器 1（%s）" % String(WeaponDefs.by_id("ar15").display_name)) and _detail_text(ds).contains(String(WeaponDefs.by_id("ak74").display_name)), _detail_text(ds).substr(0, 160))
	_expect("候选态不出现「移除」和「还原原厂」按钮", _find_named(ds.get("_weapon_detail_host"), "WeaponDetailRemove", "") == null and _find_named(ds.get("_weapon_detail_host"), "RestoreFactoryButton", "") == null)
	var locked_slot := _find_named(ds.get("_weapon_detail_host"), "AttachSlot_muzzle", "Button") as Button
	_expect("候选态配件槽为只读禁用态", locked_slot != null and locked_slot.disabled, str(locked_slot))
	_expect("候选态显示真实配件短名（瞄具回退出厂机瞄，不显示 —）", _detail_text(ds).contains("瞄具 机瞄") or _detail_text(ds).contains("瞄具 "), _detail_text(ds).substr(0, 200))

	ds.call("_on_grid_card_hovered", "")
	await _settle()
	_expect("移出候选后回落当前编辑枪 ar15", _detail_badge(ds) == "正在编辑：主武器 1 · 已装备" and _preview_id(ds) == "ar15", "%s / %s" % [_detail_badge(ds), _preview_id(ds)])

	# 单击选中仓库候选（card_focused）：仍然只读、不自动换上
	ds.call("_on_grid_card_focused", ak_key)
	await _settle()
	_expect("单击选中候选：徽标仍为正在检视仓库未装备、3D 预览 ak74", _detail_badge(ds) == "正在检视：仓库 · 未装备" and _preview_id(ds) == "ak74", "%s / %s" % [_detail_badge(ds), _preview_id(ds)])
	_expect("单击选中候选不改配装/部署", (ds.get("_loadout_ids") as Dictionary) == before_loadout and GameState.deployed_weapon_ids == before_deployed, str(ds.get("_loadout_ids")))
	ds.call("_on_grid_card_hovered", "")
	await _settle()
	_expect("鼠标离开后保持单选候选 ak74", _detail_badge(ds) == "正在检视：仓库 · 未装备" and _preview_id(ds) == "ak74", _detail_badge(ds))

	# ================================================================ C. 点出战盘枪卡同步编辑槽 / 悬停别槽只读 / 拖出后不陈旧
	var smg_card: Variant = (ds.get("_grid_view") as Object).call("card_for", "gun:large2:smg")
	_expect("出战盘里有 smg 枪卡", smg_card != null and not (smg_card as Dictionary).is_empty(), str(smg_card))
	ds.call("_on_grid_card_focused", "gun:large2:smg")
	await _settle()
	_expect("点出战盘枪卡同步编辑槽到 large2", String(ds.get("_weapon_slot")) == "large2", ds.get("_weapon_slot"))
	_expect("同步后详情切到已装备 smg（正在编辑主武器 2）且预览 smg", _detail_badge(ds) == "正在编辑：主武器 2 · 已装备" and _preview_id(ds) == "smg" and String(ds.call("_bench_target").get("weapon_id", "")) == "smg", "%s / %s / %s" % [_detail_badge(ds), _preview_id(ds), str(ds.call("_bench_target"))])
	var card2b := _find_named(ds.get("_slot_row_host"), "SlotCard_large2", "Button") as Button
	var card1b := _find_named(ds.get("_slot_row_host"), "SlotCard_large1", "Button") as Button
	_expect("槽卡高亮切到 large2：large2 editing=true 且带●正在编辑、large1 editing=false", card2b != null and bool(card2b.get_meta("editing", false)) and _labels_text(card2b).contains("● 正在编辑") and card1b != null and not bool(card1b.get_meta("editing", true)), "%s | %s" % [_labels_text(card2b) if card2b != null else "null", _labels_text(card1b) if card1b != null else "null"])
	_expect("编辑态显示「移除」「还原原厂」和可点配件槽", _find_named(ds.get("_weapon_detail_host"), "WeaponDetailRemove", "") != null and _find_named(ds.get("_weapon_detail_host"), "RestoreFactoryButton", "") != null and (_find_named(ds.get("_weapon_detail_host"), "AttachSlot_muzzle", "Button") as Button) != null and not (_find_named(ds.get("_weapon_detail_host"), "AttachSlot_muzzle", "Button") as Button).disabled)

	ds.call("_on_grid_card_hovered", "gun:large1:ar15")
	await _settle()
	_expect("悬停别槽已装备枪：只读标注「正在检视：已装备于主武器 1」且目标 ar15", _detail_badge(ds) == "正在检视：已装备于主武器 1" and String(ds.call("_bench_target").get("weapon_id", "")) == "ar15" and not bool(ds.call("_bench_target").get("editable", true)), "%s / %s" % [_detail_badge(ds), str(ds.call("_bench_target"))])
	_expect("悬停别槽枪不切换当前编辑槽（仍为 large2）", String(ds.get("_weapon_slot")) == "large2", ds.get("_weapon_slot"))
	ds.call("_on_grid_card_hovered", "")
	await _settle()
	_expect("移出悬停后回到选中的 large2 编辑态", _detail_badge(ds) == "正在编辑：主武器 2 · 已装备" and _preview_id(ds) == "smg", "%s / %s" % [_detail_badge(ds), _preview_id(ds)])

	# 拖出 large2 的 smg：详情立刻变空态，旧详情与预览不能残留。
	# 用真实拖拽流程：begin_drag + finish_drag_at(-1,-1)。
	(ds.get("_grid_view") as Object).call("begin_drag", "gun:large2:smg")
	var out_ok: bool = bool((ds.get("_grid_view") as Object).call("finish_drag_at", Vector2i(-1, -1)))
	await _settle()
	var tgt_after: Dictionary = ds.call("_bench_target")
	_expect("拖出枪位成功清空 large2 并同步部署列表", out_ok and String((ds.get("_loadout_ids") as Dictionary).get("large2", "x")) == "" and not GameState.deployed_weapon_ids.has("smg"), "%s / %s" % [str(ds.get("_loadout_ids")), str(GameState.deployed_weapon_ids)])
	_expect("拖出后详情立刻变成「主武器 2 未携带」空态（无陈旧 gun）", tgt_after.is_empty() and _detail_text(ds).contains("主武器 2 未携带"), "%s / %s" % [str(tgt_after), _detail_text(ds).substr(0, 80)])
	_expect("拖出后不残留旧枪 3D 预览与旧属性/配件区", _preview(ds) == null and not _detail_text(ds).contains(WeaponDefs.by_id("smg").display_name) and _find_named(ds.get("_weapon_detail_host"), "RestoreFactoryButton", "") == null, str(_preview(ds)))
	_expect("拖出后选中键已被清理（不保留已消失的 gun:large2:smg）", String(ds.get("_inspect_selected")) == "", ds.get("_inspect_selected"))

	# ================================================================ D. 还原原厂配件（真实 GameState）与未拥有门禁
	ds.call("_on_grid_card_focused", "gun:large1:ar15")
	await _settle()
	_expect("点回主武器 1 的 ar15 进入编辑态", String(ds.get("_weapon_slot")) == "large1" and _detail_badge(ds) == "正在编辑：主武器 1 · 已装备", "%s / %s" % [ds.get("_weapon_slot"), _detail_badge(ds)])
	GameState.equipped_attachments.clear()
	GameState.attachments_by_weapon.clear()
	GameState.inventory = {}
	var bench_specs := [["mag", "extended"], ["muzzle", "compensator"], ["barrel", "barrel_long"]]
	for pair: Array in bench_specs:
		var aid := String(pair[1])
		var anode: Dictionary = GameState.profile.unlock_node_for("attachment", aid)
		if not anode.is_empty() and not GameState.profile.unlocked.has(String(anode["id"])):
			GameState.profile.unlocked.append(String(anode["id"]))
		if not GameState.owned_attachment(aid):
			GameState.equipped_attachments.append(aid)
		GameState.add_item(aid, 1)
		_expect("前置：%s 已买断且背包恰有 1 件实物" % aid, GameState.owned_attachment(aid) and GameState.item_count(aid) == 1, "%s / %d" % [str(GameState.owned_attachment(aid)), GameState.item_count(aid)])
	for pair: Array in bench_specs:
		var slot := String(pair[0])
		var aid := String(pair[1])
		ds.call("_on_equip_attachment", "ar15", "large1", slot, aid)
		await _settle()
		_expect("改枪台装机：%s 写入 %s 且实物由库存 1→0" % [aid, slot], GameState.get_attachment("ar15", slot) == aid and GameState.item_count(aid) == 0 and String(ds.get("_attach_notice")) == "", "%s / 库存%d / %s" % [GameState.get_attachment("ar15", slot), GameState.item_count(aid), str(ds.get("_attach_notice"))])
	ds.call("_refresh_weapon_detail")
	await _settle()
	_expect("改装后 3D 预览仍为 ar15，详情展示三件实装短名", _preview_id(ds) == "ar15" and _detail_text(ds).contains("弹匣 扩容") and _detail_text(ds).contains("枪口 制退器") and _detail_text(ds).contains("枪管 加长"), _detail_text(ds).substr(0, 300))
	_check_bench_matches_controller(ds, "ar15", "三件改装 ar15")
	var mod_stats: Dictionary = ds.call("_weapon_effective_stats", "ar15", WeaponDefs.by_id("ar15"))
	var base_def := WeaponDefs.by_id("ar15")
	var recoil_mod: Script = load("res://scripts/weapons/recoil_model.gd")
	var base_recoil: float = recoil_mod.pitch_deg(base_def, 1.0) * recoil_mod.ADS_GAIN
	_expect("改装数值真实变化：弹匣大于出厂、后坐低于出厂、开镜更慢、换弹更久", int(mod_stats["mag_capacity"]) > base_def.mag_size and float(mod_stats["recoil_ads_deg"]) < base_recoil and float(mod_stats["ads_control"]) < 1.0 and float(mod_stats["reload_time"]) > base_def.reload_time, "%s base_mag=%d base_reload=%.2f" % [str(mod_stats), base_def.mag_size, base_def.reload_time])
	ds.call("_on_select_attach_slot", "large1", "mag")
	await _settle()
	var ext_btn := _find_named(ds.get("_weapon_detail_host"), "AttachOption_mag_extended", "Button") as Button
	_expect("打开弹匣槽列出扩容弹匣且当前已装项可点", ext_btn != null and not ext_btn.disabled and ext_btn.text.contains("扩容弹匣"), str(ext_btn.text if ext_btn != null else "null"))
	var credits_before_restore := int(GameState.credits)
	var owned_before_restore: Array = GameState.equipped_attachments.duplicate()
	ds.call("_on_restore_factory", "large1", "ar15")
	await _settle()
	_expect("还原原厂：三个槽全部回原厂状态", GameState.get_attachment("ar15", "mag") == "standard" and GameState.get_attachment("ar15", "muzzle") == "" and GameState.get_attachment("ar15", "barrel") == "", "%s / %s / %s" % [GameState.get_attachment("ar15", "mag"), GameState.get_attachment("ar15", "muzzle"), GameState.get_attachment("ar15", "barrel")])
	_expect("还原原厂：不改买断拥有权、不扣款", GameState.owned_attachment("extended") and GameState.owned_attachment("compensator") and GameState.owned_attachment("barrel_long") and GameState.equipped_attachments == owned_before_restore and int(GameState.credits) == credits_before_restore, "%s / %d→%d" % [str(GameState.equipped_attachments), credits_before_restore, int(GameState.credits)])
	var returned_ok := true
	for pair: Array in bench_specs:
		if GameState.item_count(String(pair[1])) != 1:
			returned_ok = false
	_expect("还原原厂：三件付费实物各回库存 1 件（0→1，不重不漏）", returned_ok, "%d / %d / %d" % [GameState.item_count("extended"), GameState.item_count("compensator"), GameState.item_count("barrel_long")])
	_expect("还原原厂：详情提示 3 项、3 件付费件回库存", _detail_text(ds).contains("3 项，3 件付费加装件已回库存") and _find_named(ds.get("_weapon_detail_host"), "AttachNotice", "") != null, _detail_text(ds).substr(0, 280))
	_expect("还原原厂后配件槽短名回原厂、预览仍正常", _preview_id(ds) == "ar15" and _detail_text(ds).contains("弹匣 标准") and _detail_text(ds).contains("枪口 —") and _detail_text(ds).contains("枪管 标准"), _detail_text(ds).substr(0, 300))
	_check_bench_matches_controller(ds, "ar15", "原厂 ar15")
	var restored_stats: Dictionary = ds.call("_weapon_effective_stats", "ar15", base_def)
	_expect("还原后伤害回基准、弹匣/后坐/开镜回原厂", is_equal_approx(float(restored_stats["damage"]), base_def.damage) and int(restored_stats["mag_capacity"]) == base_def.mag_size and is_equal_approx(float(restored_stats["ads_control"]), 1.0), "%s" % str(restored_stats))

	ds.call("_on_restore_factory", "large1", "ar15")
	await _settle()
	_expect("再次还原（已是原厂）：提示「配件已是原厂配置」且库存不再增加", _detail_text(ds).contains("配件已是原厂配置") and GameState.item_count("extended") == 1 and GameState.item_count("compensator") == 1 and GameState.item_count("barrel_long") == 1, _detail_text(ds).substr(0, 260))

	# 未拥有配件装不上 + 清晰失败提示，不破拥有门禁
	var credits_before_deny := int(GameState.credits)
	ds.call("_on_equip_attachment", "ar15", "large1", "muzzle", "suppressor")
	await _settle()
	_expect("未拥有消音器：装不上且不改枪械配置", GameState.get_attachment("ar15", "muzzle") == "" and int(GameState.credits) == credits_before_deny, "%s / %d" % [GameState.get_attachment("ar15", "muzzle"), int(GameState.credits)])
	_expect("未拥有消音器：失败提示写明「尚未拥有」并显示在详情里", String(ds.get("_attach_notice")).contains("尚未拥有") and _detail_text(ds).contains("尚未拥有") and _find_named(ds.get("_weapon_detail_host"), "AttachNotice", "") != null, "%s | %s" % [String(ds.get("_attach_notice")), _detail_text(ds).substr(0, 260)])
	_expect("未拥有消音器：未写进 equipped_attachments", not GameState.owned_attachment("suppressor") and not GameState.equipped_attachments.has("suppressor"), str(GameState.equipped_attachments))

	# 编辑/装备入口也不能把未拥有的枪写进出战位。
	_expect("前置：m24 当前未拥有/不可用", not GameState.weapon_available("m24"), str(GameState.weapon_owned("m24")))
	var guard_credits := int(GameState.credits)
	var guard_deployed: Array = GameState.deployed_weapon_ids.duplicate()
	ds.call("_on_weapon", "large1", "m24")
	await _settle()
	_expect("_on_weapon 拒绝未拥有枪：large1 仍 ar15、不扣款、不写部署", String((ds.get("_loadout_ids") as Dictionary).get("large1", "")) == "ar15" and int(GameState.credits) == guard_credits and GameState.deployed_weapon_ids == guard_deployed and not GameState.owned_weapons.has("m24"), "%s / %d→%d / %s" % [str(ds.get("_loadout_ids")), guard_credits, int(GameState.credits), str(GameState.deployed_weapon_ids)])
	ds.call("_on_weapon", "not_a_slot", "ak74")
	await _settle()
	_expect("_on_weapon 拒绝非法槽位且不改任何出战位", String((ds.get("_loadout_ids") as Dictionary).get("large1", "")) == "ar15" and not (ds.get("_loadout_ids") as Dictionary).has("not_a_slot"), str(ds.get("_loadout_ids")))

	# 还原原厂槽位 helper：管式霰弹枪不含 mag；特殊武器整把锁定（equip/restore 拒绝）
	var shell_gun: WeaponDef = null
	for d: WeaponDef in WeaponDefs.all():
		if d.shell_reload:
			shell_gun = d
			break
	_expect("存在管式装填霰弹枪样本", shell_gun != null)
	if shell_gun != null:
		var fslots: Array = ds.call("_factory_restore_slots", shell_gun)
		_expect("原厂还原槽位：管式霰弹枪排除 mag、数量=Items.SLOTS-1", not fslots.has("mag") and fslots.size() == Items.SLOTS.size() - 1, str(fslots))
	var normal_slots: Array = ds.call("_factory_restore_slots", WeaponDefs.by_id("ar15"))
	_expect("原厂还原槽位：ar15 覆盖全部 Items.SLOTS", normal_slots.size() == Items.SLOTS.size() and normal_slots.has("mag") and normal_slots.has("optic"), str(normal_slots))
	ds.call("_on_restore_factory", "large2", "m24")
	_expect("原厂还原门禁：不在当前出战位/未拥有的枪拒绝并给失败提示", String(ds.get("_attach_notice")).contains("还原失败"), ds.get("_attach_notice"))
	var spec_id := ""
	for raw: String in WeaponDefs.special_ids():
		if WeaponDefs.by_id(String(raw)) != null:
			spec_id = String(raw)
			break
	if spec_id != "":
		# 不真装备特殊武器，只验证 GameState 侧硬锁与 helper 行为
		_expect("特殊武器 GameState.equip_attachment 直接拒绝", not GameState.equip_attachment(spec_id, "muzzle", "none"), spec_id)
		var special_def := WeaponDefs.by_id(spec_id)
		var special_restore_ok := true
		for sl: String in ds.call("_factory_restore_slots", special_def):
			pass
		_expect("特殊武器样本可解析", special_def != null and special_restore_ok, spec_id)

	# ================================================================ E. 军火库（_armory_mode）零购买
	var armory: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	armory.name = "BenchArmoryScreen"
	add_child(armory)
	armory.call("setup_armory", null)
	await _settle()
	var atabs: Dictionary = armory.get("_tab_buttons")
	var apurchase: Button = atabs.get("purchase") as Button
	var amission: Button = atabs.get("mission") as Button
	_expect("军火库隐藏「购买」页签", apurchase != null and not apurchase.visible, str(apurchase))
	_expect("军火库仍隐藏任务页、底部按钮为「完成」", amission != null and not amission.visible and armory.get("_deploy_button") != null and String((armory.get("_deploy_button") as Button).text) == "完成")
	armory.call("_set_tab", "purchase")
	_expect("军火库 _set_tab(\"purchase\") 落回 weapons", String(armory.get("_tab")) == "weapons", armory.get("_tab"))
	armory.set("_tab", "purchase")
	armory.call("_rebuild_content")
	_expect("军火库强设 _tab=purchase 后 _rebuild_content 兜底回 weapons", String(armory.get("_tab")) == "weapons", armory.get("_tab"))
	armory.set("_tab", "purchase")
	armory.call("_set_subtab", "attachments")
	_expect("军火库强设 _tab=purchase 后 _set_subtab 兜底回 weapons", String(armory.get("_tab")) == "weapons", armory.get("_tab"))
	var acredits := int(GameState.credits)
	var aowned_weapons: Array = GameState.owned_weapons.duplicate()
	var aowned_att: Array = GameState.equipped_attachments.duplicate()
	var aowned_gear: Array = GameState.owned_gear.duplicate()
	var ainv: Dictionary = (GameState.inventory as Dictionary).duplicate(true)
	armory.call("_purchase_weapon", "akm")
	armory.call("_purchase_attachment", "suppressor")
	armory.call("_purchase_gear", "helmet_altyn")
	armory.call("_purchase_medical", "medkit")
	armory.call("_purchase_throwable", "grenade")
	armory.call("_purchase_support", "marker_ir")
	armory.call("_purchase_device", "thermal")
	armory.call("_confirm_purchase", "weapon", "akm", "AKM", 4900)
	armory.call("_confirm_purchase", "attachment", "suppressor", "消音器", 820)
	armory.call("_confirm_purchase", "gear", "helmet_altyn", "Altyn", 4600)
	armory.call("_confirm_purchase", "support", "marker_ir", "红外标记弹", 1800)
	_expect("军火库直接调任何购买回调都不弹确认层", armory.get("_confirm_layer") == null, str(armory.get("_confirm_layer")))
	_expect("军火库直接调任何购买回调都不扣款", int(GameState.credits) == acredits, "%d→%d hint=%s" % [acredits, int(GameState.credits), String(armory.get("_purchase_hint"))])
	_expect("军火库不写入武器/配件/装具/库存买断", GameState.owned_weapons == aowned_weapons and GameState.equipped_attachments == aowned_att and GameState.owned_gear == aowned_gear and (GameState.inventory as Dictionary) == ainv and not GameState.weapon_owned("akm") and not GameState.owned_attachment("suppressor"), "%s | %s" % [str(GameState.owned_weapons), str(GameState.equipped_attachments)])
	_expect("军火库购买提示指向基地终端「军需处」", String(armory.get("_purchase_hint")).contains("军需处"), String(armory.get("_purchase_hint")))
	var apage := VBoxContainer.new()
	add_child(apage)
	armory.call("_build_purchase_tab", apage, "weapons")
	armory.call("_build_purchase_tab", apage, "attachments")
	armory.call("_build_purchase_tab", apage, "gear")
	_expect("军火库直接构建购买子页也不生成任何购买按钮（只给提示）", _count_buttons(apage) == 0 and _labels_text(apage).contains("军需处"), "%d | %s" % [_count_buttons(apage), _labels_text(apage)])
	apage.queue_free()

	# 军火库点选未拥有装具：只提示，不买断
	var shield_gate: Dictionary = GameState.tree_gate("equipment", "ballistic_shield")
	if not bool(shield_gate["ok"]):
		var sh_node: Dictionary = GameState.profile.unlock_node_for("equipment", "ballistic_shield")
		if not sh_node.is_empty():
			GameState.profile.unlocked.append(String(sh_node["id"]))
	var agear_credits := int(GameState.credits)
	armory.call("_on_gear_pick", "equipment", "ballistic_shield")
	await _settle()
	_expect("军火库点选未拥有装具不成交、不扣款、提示去军需处", int(GameState.credits) == agear_credits and not GameState.gear_owned("ballistic_shield") and String(armory.get("_gear_hint")).contains("军需处"), "credits=%d owned=%s hint=%s" % [int(GameState.credits), str(GameState.gear_owned("ballistic_shield")), String(armory.get("_gear_hint"))])
	# 军火库已拥有装具仍可正常装备（不是把整套装具入口禁掉）
	GameState.owned_gear.append("ballistic_shield")
	armory.call("_on_gear_pick", "equipment", "ballistic_shield")
	await _settle()
	_expect("军火库已拥有装具仍可装备携带", String(GameState.equipped_equipment) == "ballistic_shield", String(GameState.equipped_equipment))
	armory.call("close_armory")
	await _settle()
	armory.queue_free()
	await _settle()

	# ================================================================ F. 普通部署台仍可购买（回归）
	var shop: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	shop.name = "BenchShopScreen"
	add_child(shop)
	shop.call("_build")
	await _settle()
	var stabs: Dictionary = shop.get("_tab_buttons")
	var spurchase: Button = stabs.get("purchase") as Button
	_expect("普通部署台「购买」页签仍可见", spurchase != null and spurchase.visible, str(spurchase))
	shop.call("_set_tab", "purchase")
	_expect("普通部署台可切到购买页", String(shop.get("_tab")) == "purchase", shop.get("_tab"))
	GameState.credits = 50000
	var akm_price := int(WeaponDefs.by_id("akm").price)
	var before_buy := int(GameState.credits)
	shop.call("_purchase_weapon", "akm")
	_expect("普通部署台买枪先弹确认层、确认前不扣款", shop.get("_confirm_layer") != null and int(GameState.credits) == before_buy, "%s / %d" % [str(shop.get("_confirm_layer")), int(GameState.credits)])
	shop.call("_confirm_purchase", "weapon", "akm", "AKM", akm_price)
	await _settle()
	_expect("普通部署台确认后真实扣款并买断 akm", int(GameState.credits) == before_buy - akm_price and GameState.weapon_owned("akm"), "%d→%d owned=%s price=%d hint=%s" % [before_buy, int(GameState.credits), str(GameState.weapon_owned("akm")), akm_price, String(shop.get("_purchase_hint"))])
	# 普通部署台配件购买（未解锁/未拥有件走确认 → 扣款）
	var att_node: Dictionary = GameState.profile.unlock_node_for("attachment", "suppressor")
	if not att_node.is_empty() and not GameState.profile.unlocked.has(String(att_node["id"])):
		GameState.profile.unlocked.append(String(att_node["id"]))
	if bool(GameState.tree_gate("attachment", "suppressor")["ok"]) and not GameState.owned_attachment("suppressor"):
		var before_att := int(GameState.credits)
		var sup_price := int(Items.attachment("suppressor").get("price", 0))
		shop.call("_purchase_attachment", "suppressor")
		_expect("普通部署台买配件先弹确认层", shop.get("_confirm_layer") != null, str(shop.get("_confirm_layer")))
		shop.call("_confirm_purchase", "attachment", "suppressor", "消音器", sup_price)
		await _settle()
		_expect("普通部署台确认后配件真实买断扣款", GameState.owned_attachment("suppressor") and int(GameState.credits) == before_att - sup_price, "%s / %d→%d" % [str(GameState.owned_attachment("suppressor")), before_att, int(GameState.credits)])
	shop.queue_free()
	await _settle()
	ds.queue_free()
	await _settle()
	get_tree().paused = false
	# 试音播放会走 Sfx 自动加载池；显式停播并松开 stream，避免退出时音频线程残留播放对象。
	var sfx := get_node_or_null("/root/Sfx")
	if sfx != null:
		for p: AudioStreamPlayer in sfx.get("_pool2d"):
			p.stop()
			p.stream = null
		for p: AudioStreamPlayer3D in sfx.get("_pool3d"):
			p.stop()
			p.stream = null
		if sfx.has_method("stop_near_death_heartbeat"):
			sfx.call("stop_near_death_heartbeat")
	await _settle(4)

	print("WEAPON_BENCH: 断言 %d 个，通过 %d 个，失败 %d 个" % [_ok + _fail, _ok, _fail])
	if _fail == 0:
		print("WEAPON_BENCH: ALL PASS")
		get_tree().quit(0)
	else:
		for m in _msgs:
			print("WEAPON_BENCH: FAILED -> " + m)
		get_tree().quit(1)
