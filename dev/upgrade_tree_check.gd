extends Node
## 生涯升级树端到端自检：共享视图购买节点 → 解锁标记/扣费 → 门禁放行 → 终端 App → 军火库买断。
## 用法: godot --headless --path . res://dev/upgrade_tree_check.tscn
## 说明：GameState.skip_save_load = true，只验内存态（headless 下 persist_progress/progression.save 本就短路，不写玩家存档）。

const UpgradeTreeViewScript := preload("res://scripts/ui/upgrade_tree_view.gd")
const UpgradeAppScript := preload("res://scripts/ui/terminal/apps/upgrade_app.gd")
const TerminalDesktopScript := preload("res://scripts/ui/terminal/terminal_desktop.gd")
const DeployScreenScript := preload("res://scripts/ui/deploy_screen.gd")

var _failed := 0
var _checks := 0


func _expect(label: String, ok: bool, actual: Variant = null) -> void:
	_checks += 1
	if ok:
		return
	_failed += 1
	print("TREE: 失败 %s（%s）" % [label, str(actual)])


func _collect_button_texts(node: Node, out: Array[String]) -> void:
	if node == null:
		return
	if node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		_collect_button_texts(child, out)


func _find_label(root: Node, text: String) -> Label:
	if root == null:
		return null
	if root is Label and (root as Label).text == text:
		return root as Label
	for child in root.get_children():
		var found := _find_label(child, text)
		if found != null:
			return found
	return null


func _find_button(root: Node, text: String) -> Button:
	if root == null:
		return null
	if root is Button and (root as Button).text == text:
		return root as Button
	for child in root.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


func _row_button_for_label(root: Node, label_text: String) -> Button:
	var name_label := _find_label(root, label_text)
	if name_label == null:
		return null
	var row := name_label.get_parent()
	if row == null:
		return null
	for child in row.get_children():
		if child is Button:
			return child as Button
	return null


func _ready() -> void:
	GameState.skip_save_load = true
	await get_tree().process_frame
	# ---- 归零到「生涯模式、非训练靶场、非解锁全开、非战役」的干净内存态
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.infinite_funds = false
	GameState.economy_enabled = true
	GameState.campaign.run_active = false
	GameState.credits = 20000
	GameState.owned_weapons.clear()
	GameState.owned_gear.clear()
	GameState.equipped_attachments.clear()
	GameState.attachments_by_weapon.clear()
	var profile = GameState.profile
	profile.level = 1
	profile.xp = 0
	profile.unlocked.clear()
	profile.quests.clear()
	_expect("前置：生涯态 armory_active=false", not GameState.armory_active(), str(GameState.armory_active()))

	# ================================================================ A. 共享视图：点武器节点
	var view = UpgradeTreeViewScript.new()
	add_child(view)
	await get_tree().process_frame
	view.ensure_built()
	var total_nodes: int = int(view.node_count())
	_expect("共享视图节点数>0", total_nodes > 0, total_nodes)
	_expect("共享视图节点数=NODES 全量", total_nodes == profile.NODES.size(), "%d/%d" % [total_nodes, profile.NODES.size()])

	var ak_node := "gun_ak47"
	var ak_node_price: int = int(profile.node_price(ak_node))
	_expect("AK-47 节点价=1500", ak_node_price == 1500, ak_node_price)
	var g0: Dictionary = GameState.tree_gate("weapon", "ak47")
	_expect("解锁前 武器门禁 required=true ok=false", bool(g0["required"]) and not bool(g0["ok"]), str(g0))
	_expect("解锁前 武器未解锁且不可用", not GameState.weapon_unlocked("ak47") and not GameState.weapon_available("ak47"), "%s/%s" % [GameState.weapon_unlocked("ak47"), GameState.weapon_available("ak47")])
	var credits_start: int = int(GameState.credits)
	_expect("解锁前 买 AK-47 被拒且不扣款", not GameState.buy_weapon("ak47") and int(GameState.credits) == credits_start, GameState.credits)

	var ak_btn: Button = view.node_button(ak_node)
	_expect("共享视图有 AK-47 节点按钮", ak_btn != null, str(ak_btn))
	if ak_btn != null:
		_expect("有钱时节点按钮可点", not ak_btn.disabled, ak_btn.text)
		_expect("节点文案含价格", ak_btn.text.contains("$1500"), ak_btn.text)
		ak_btn.pressed.emit()
	_expect("点节点扣费=1500", int(GameState.credits) == credits_start - ak_node_price, "%d→%d" % [credits_start, GameState.credits])
	_expect("解锁标记写入 profile.unlocked", profile.unlocked.has(ak_node) and profile.has(ak_node), str(profile.unlocked))
	_expect("is_unlocked(weapon,ak47)", profile.is_unlocked("weapon", "ak47"), "")
	_expect("解锁后节点按钮变✓且禁用", ak_btn != null and ak_btn.disabled and ak_btn.text.begins_with("✓"), ak_btn.text if ak_btn != null else "null")
	var credits_after_ak_node: int = int(GameState.credits)
	_expect("重复解锁不再扣费", not bool(view.unlock_node(ak_node)) and int(GameState.credits) == credits_after_ak_node, GameState.credits)
	var g1: Dictionary = GameState.tree_gate("weapon", "ak47")
	_expect("解锁后 武器门禁放行", bool(g1["ok"]), str(g1))
	_expect("解锁后 未买断仍不可用", GameState.weapon_unlocked("ak47") and not GameState.weapon_owned("ak47") and not GameState.weapon_available("ak47"), "%s/%s/%s" % [GameState.weapon_unlocked("ak47"), GameState.weapon_owned("ak47"), GameState.weapon_available("ak47")])
	var ak_gun_price: int = int(GameState.weapon_price_of("ak47"))
	var before_ak_buy: int = int(GameState.credits)
	var ak_bought: bool = GameState.buy_weapon("ak47")
	_expect("解锁后 军需处可买断 AK-47", ak_bought and GameState.weapon_owned("ak47"), "buy=%s" % str(ak_bought))
	_expect("买断 AK-47 扣枪价", int(GameState.credits) == before_ak_buy - ak_gun_price, "%d→%d price=%d" % [before_ak_buy, GameState.credits, ak_gun_price])
	_expect("买断后 AK-47 真实可用", GameState.weapon_available("ak47"), "")

	# ---- 钱不够：按钮禁用、接口拒绝、不写标记、不扣成负数
	GameState.credits = 100
	view.refresh()
	var ump_btn: Button = view.node_button("gun_ump45")
	_expect("钱不够 节点按钮禁用", ump_btn != null and ump_btn.disabled, ump_btn.text if ump_btn != null else "null")
	_expect("钱不够 unlock_node 返回 false 且不写标记不扣款", not bool(view.unlock_node("gun_ump45")) and not profile.has("gun_ump45") and int(GameState.credits) == 100, "credits=%d unlocked=%s" % [GameState.credits, str(profile.unlocked)])
	GameState.credits = 20000
	view.refresh()

	# ================================================================ B. 终端「升级树」App 与「军需处」标签
	var desktop = TerminalDesktopScript.new()
	add_child(desktop)
	await get_tree().process_frame
	var labels := {}
	for entry in TerminalDesktopScript.APPS:
		labels[String(entry.get("id", ""))] = String(entry.get("label_zh", ""))
	_expect("APPS 含 upgrade「升级树」", String(labels.get("upgrade", "")) == "升级树", str(labels.get("upgrade", "")))
	_expect("APPS supply 标签=军需处", String(labels.get("supply", "")) == "军需处", str(labels.get("supply", "")))
	var icon_texts: Array[String] = []
	_collect_button_texts(desktop.get("_desktop"), icon_texts)
	_expect("桌面图标含「升级树」", icon_texts.has("升级树"), str(icon_texts))
	_expect("桌面图标含「军需处」", icon_texts.has("军需处"), str(icon_texts))
	_expect("桌面图标不再出现「超市」", not icon_texts.has("超市"), str(icon_texts))

	desktop.open_app("upgrade")
	await get_tree().process_frame
	var window: Node = desktop.get("_window")
	_expect("终端「升级树」窗口打开", window != null and bool(window.get("visible")), str(window))
	var body: Node = desktop.get("_window_body")
	_expect("终端 upgrade_app 有内容", body != null and body.get_child_count() > 0, body.get_child_count() if body != null else -1)
	var app: Node = body.get_child(0) if body != null and body.get_child_count() > 0 else null
	_expect("upgrade_app 类型正确", app != null and app.get_script() == UpgradeAppScript, str(app))
	_expect("终端窗口标题=升级树", String(desktop.get("_window_title").text) == "升级树", str(desktop.get("_window_title")))
	var app_tree = app.get("tree_view") if app != null else null
	_expect("upgrade_app 内嵌共享树视图", app_tree != null and app_tree.get_parent() == app, str(app_tree))
	var app_nodes: int = int(app_tree.node_count()) if app_tree != null else -1
	_expect("终端视图节点数>0 且=NODES 全量", app_nodes > 0 and app_nodes == total_nodes, "%d/%d" % [app_nodes, total_nodes])

	# ---- 终端里点配件节点：扩容弹匣
	var ext_node := "mag_extended"
	var ext_node_price: int = int(profile.node_price(ext_node))
	_expect("扩容弹匣节点价=1500", ext_node_price == 1500, ext_node_price)
	var ag0: Dictionary = GameState.tree_gate("attachment", "extended")
	_expect("解锁前 配件门禁 required=true ok=false", bool(ag0["required"]) and not bool(ag0["ok"]), str(ag0))
	_expect("解锁前 配件未拥有", not GameState.owned_attachment("extended"), "")
	var credits_before_ext_node: int = int(GameState.credits)
	if app_tree != null:
		var ext_btn: Button = app_tree.node_button(ext_node)
		_expect("终端视图有 扩容弹匣 节点", ext_btn != null, str(ext_btn))
		if ext_btn != null:
			_expect("终端节点按钮可点", not ext_btn.disabled, ext_btn.text)
			ext_btn.pressed.emit()
	_expect("终端内点节点扣费=1500", int(GameState.credits) == credits_before_ext_node - ext_node_price, "%d→%d" % [credits_before_ext_node, GameState.credits])
	_expect("终端内解锁标记写入", profile.unlocked.has(ext_node) and profile.is_unlocked("attachment", "extended"), str(profile.unlocked))
	var ag1: Dictionary = GameState.tree_gate("attachment", "extended")
	_expect("解锁后 配件门禁放行", bool(ag1["ok"]), str(ag1))
	_expect("解锁后 未买断配件仍不可用", not GameState.owned_attachment("extended"), str(GameState.equipped_attachments))

	# ================================================================ C. 生涯基地军火库只能查看配装，不能购买
	var screen = DeployScreenScript.new()
	add_child(screen)
	await get_tree().process_frame
	screen.call("setup_armory", null)
	await get_tree().process_frame
	var tabs: Dictionary = screen.get("_tab_buttons")
	var purchase_btn: Button = tabs.get("purchase")
	_expect("军火库隐藏「购买」页", purchase_btn != null and not purchase_btn.visible, str(purchase_btn))
	var mission_btn: Button = tabs.get("mission")
	_expect("军火库仍隐藏「任务」页", mission_btn != null and not mission_btn.visible, str(mission_btn))
	var weapons_btn: Button = tabs.get("weapons")
	_expect("军火库仍保留「武器」页", weapons_btn != null and weapons_btn.visible, str(weapons_btn))
	var deploy_btn: Button = screen.get("_deploy_button")
	_expect("军火库底部按钮仍为「完成」", deploy_btn != null and deploy_btn.text == "完成", str(deploy_btn))
	screen.call("_set_tab", "purchase")
	screen.call("_set_subtab", "attachments")
	await get_tree().process_frame
	var content: Node = screen.get("_content")
	_expect("强切购买页会回落到可用页签", String(screen.get("_tab")) != "purchase", String(screen.get("_tab")))
	_expect("军火库不生成商品购买行", _find_button(content, "确认购买") == null and _row_button_for_label(content, "SureFire 扩容弹匣") == null, "不应出现纯附件商品列表")
	_expect("军火库不生成任务确认购买按钮", _find_button(content, "确认购买") == null)
	# 已解锁配件：军火库内直接调用购买回调也不能弹确认或扣款
	var ext_price: int = int(Items.attachment("extended").get("price", 0))
	_expect("扩容弹匣单价=520", ext_price == 520, ext_price)
	var credits_before_blocked: int = int(GameState.credits)
	screen.call("_purchase_attachment", "extended")
	await get_tree().process_frame
	_expect("军火库强买已解锁配件不弹确认层", screen.get("_confirm_layer") == null, str(screen.get("_confirm_layer")))
	_expect("军火库强买已解锁配件不扣款不入库", not GameState.owned_attachment("extended") and GameState.item_count("extended") == 0 and int(GameState.credits) == credits_before_blocked, "hint=%s credits=%d→%d" % [String(screen.get("_purchase_hint")), credits_before_blocked, GameState.credits])
	# 装具：解锁后在军火库点选也只能用于已拥有的件，不能现场购买
	var rig_id := "rig_light"
	var rig_node := "gear_rig_light"
	var rig_unlocked: bool = bool(view.unlock_node(rig_node))
	_expect("共享视图解锁 轻型胸挂 节点", rig_unlocked and profile.has(rig_node) and GameState.gear_unlocked(rig_id), "%s unlocked=%s" % [str(rig_unlocked), str(GameState.gear_unlocked(rig_id))])
	var credits_before_rig: int = int(GameState.credits)
	screen.call("_on_gear_pick", "rig", rig_id)
	await get_tree().process_frame
	_expect("军火库点选未拥有胸挂不购买不扣款", not GameState.gear_owned(rig_id) and int(GameState.credits) == credits_before_rig, "owned=%s credits=%d hint=%s" % [str(GameState.gear_owned(rig_id)), GameState.credits, String(screen.get("_gear_hint"))])
	_expect("军火库给出去军需处购买的提示", String(screen.get("_gear_hint")).contains("军需处"), String(screen.get("_gear_hint")))
	screen.call("close_armory")
	await get_tree().process_frame
	_expect("关闭军火库恢复暂停状态", not bool(get_tree().paused), str(get_tree().paused))
	screen.queue_free()
	await get_tree().process_frame

	# ================================================================ D. 真实购买回到终端军需处，升级树门禁仍放行
	desktop.open_app("supply")
	await get_tree().process_frame
	_expect("终端军需处打开", bool(window.get("visible")), str(window))
	var shop_window: Node = desktop.get("_window")
	var shop_body: Node = desktop.get("_window_body")
	var shop_app: Node = shop_body.get_child(0) if shop_body != null and shop_body.get_child_count() > 0 else null
	_expect("军需处窗口独立于基地军火库", shop_window != null and shop_app != null and shop_app.has_method("purchase"), str(shop_app))
	var credits_before_ext: int = int(GameState.credits)
	var bought_ext: bool = bool(shop_app.call("purchase", "attachment", "extended")) if shop_app != null else false
	_expect("终端军需处可购买升级树已解锁的扩容弹匣", bought_ext and GameState.owned_attachment("extended") and GameState.item_count("extended") >= 1, "bought=%s owned=%s items=%d" % [str(bought_ext), str(GameState.owned_attachment("extended")), GameState.item_count("extended")])
	_expect("终端配件购买扣标价", int(GameState.credits) == credits_before_ext - ext_price, "%d→%d price=%d" % [credits_before_ext, GameState.credits, ext_price])
	var credits_before_rig_buy: int = int(GameState.credits)
	var rig_price: int = int(GameState.gear_price(rig_id))
	var bought_rig: bool = bool(shop_app.call("purchase", "gear", rig_id)) if shop_app != null else false
	_expect("终端军需处可购买已解锁胸挂", bought_rig and GameState.gear_owned(rig_id) and GameState.gear_available(rig_id), "bought=%s owned=%s avail=%s" % [str(bought_rig), str(GameState.gear_owned(rig_id)), str(GameState.gear_available(rig_id))])
	_expect("终端军需处装具购买扣标价", int(GameState.credits) == credits_before_rig_buy - rig_price, "%d→%d price=%d" % [credits_before_rig_buy, GameState.credits, rig_price])
	desktop.close_app()
	desktop.queue_free()
	view.queue_free()
	await get_tree().process_frame
	print("TREE: 断言=%d 通过=%d" % [_checks, _checks - _failed])
	print("TREE: 失败=%d" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)
