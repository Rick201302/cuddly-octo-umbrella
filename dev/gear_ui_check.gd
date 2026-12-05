extends Node

## 手持道具 / 部署物的前端自检（headless）。
##
## 后端自检在 dev/gear_check.gd；这一份只管界面层：
## 失败原因有没有翻成中文、面板上有没有把状态摆出来、
## 键位映射页认不认得新手持道具与放置动作、监控小窗找不找得到摄像头。
## 用法: godot --headless --path . res://dev/gear_ui_check.tscn

const GearPanelScript := preload("res://scripts/ui/gear_panel.gd")
const DeployPreview3DScript := preload("res://scripts/ui/deploy_preview_3d.gd")
const GearCameraMonitorScript := preload("res://scripts/ui/gear_camera_monitor.gd")
const LobbyScript := preload("res://scripts/ui/lobby.gd")
const DeployScreenScript := preload("res://scripts/ui/deploy_screen.gd")
const DeployedCameraScript := preload("res://scripts/combat/deployed_camera.gd")

var _failures := 0


func _ready() -> void:
	_check_reason_maps()
	_check_panel_states()
	_check_deploy_preview()
	_check_key_bindings()
	_check_deploy_screen()
	await _check_camera_monitor()
	print("GEARUI: 失败=%d" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)


func _fail(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
		print("GEARUI: 失败 %s" % label)


func _check(label: String, ok: bool) -> void:
	_fail(label, ok)


# ================================================================ 原因映射

func _check_reason_maps() -> void:
	# 后端会返回的每一种 reason 都必须有中文，不能把英文键直接甩给玩家。
	for reason in ["no_selected", "not_alive", "out_of_stock", "limit",
			"no_ground", "too_steep", "too_close"]:
		var text := GearPanelScript.place_reason(String(reason))
		_check("放置原因 %s 有中文" % reason,
				text != "" and text != reason and text.length() > 1)
	for reason in ["no_target", "cooldown", "not_holding", "no_player"]:
		var text := GearPanelScript.measure_reason(String(reason))
		_check("测距原因 %s 有中文" % reason,
				text != "" and text != reason and text.length() > 1)
	var cut_text := GearPanelScript.cut_reason("no_cuttable")
	_check("剪切原因 no_cuttable 有中文",
			cut_text != "" and cut_text != "no_cuttable")
	# 未知原因也要有兜底文案，不能显示成空白。
	_check("未知放置原因有兜底", GearPanelScript.place_reason("xxx") != "")
	_check("未知测距原因有兜底", GearPanelScript.measure_reason("xxx") != "")


# ================================================================ 面板

func _check_panel_states() -> void:
	var panel = GearPanelScript.new()
	add_child(panel)

	# 空手：面板要说明怎么换手，而不是一片空白。
	panel.refresh({}, {"selected": "", "available": [], "check": {},
			"stock": 0, "per_round": 0, "placed": 0, "limit": 4})
	var text: String = panel.panel_text()
	_check("空手显示空手", text.contains("空手"))
	_check("空手提示换手键", text.contains("Y"))
	_check("键位提示含 Z 与 T", text.contains("Z") and text.contains("T"))

	# 盾牌：举盾、抬起进度、耐久。
	panel.refresh({
			"holding": "ballistic_shield", "name": "防弹盾牌",
			"shield_up": true, "shield_raise": 0.85,
			"shield_durability": 900.0, "shield_cracked": false,
			"cutting": false, "cut_progress": 0.0, "last_measure": {},
		}, {})
	text = panel.panel_text()
	_check("盾牌显示名字", text.contains("防弹盾牌"))
	_check("盾牌显示已举盾", text.contains("已举盾"))
	_check("盾牌显示耐久", text.contains("耐久 900 / 900"))

	# 盾牌开裂：必须给出裂纹警告。
	panel.refresh({
			"holding": "ballistic_shield", "name": "防弹盾牌",
			"shield_up": false, "shield_raise": 0.0,
			"shield_durability": 200.0, "shield_cracked": true,
			"cutting": false, "cut_progress": 0.0, "last_measure": {},
		}, {})
	text = panel.panel_text()
	_check("低耐久有裂纹警告", text.contains("开裂"))

	# 断线钳：剪切进度。
	panel.refresh({
			"holding": "bolt_cutter", "name": "断线钳",
			"shield_up": false, "shield_raise": 0.0,
			"shield_durability": 0.0, "shield_cracked": false,
			"cutting": true, "cut_progress": 0.5, "last_measure": {},
		}, {})
	text = panel.panel_text()
	_check("剪切显示进度", text.contains("50%"))

	# 测距成功：读数要带单位。
	panel.refresh({
			"holding": "laser_rangefinder", "name": "激光测距仪",
			"shield_up": false, "shield_raise": 0.0,
			"shield_durability": 0.0, "shield_cracked": false,
			"cutting": false, "cut_progress": 0.0,
			"last_measure": {"ok": true, "distance": 12.34, "unit": "m"},
		}, {})
	text = panel.panel_text()
	_check("测距成功显示读数", text.contains("12.34") and text.contains("m"))

	# 测距失败：必须有可见反馈，而且是人话。
	panel.refresh({
			"holding": "laser_rangefinder", "name": "激光测距仪",
			"shield_up": false, "shield_raise": 0.0,
			"shield_durability": 0.0, "shield_cracked": false,
			"cutting": false, "cut_progress": 0.0,
			"last_measure": {"ok": false, "reason": "no_target"},
		}, {})
	text = panel.panel_text()
	_check("测距失败有反馈", text.contains("测距失败"))
	_check("测距失败是中文原因", text.contains("没有测到目标"))

	# 部署侧：可放置 / 不可放置 / 库存与上限。
	panel.refresh({}, {"selected": "ap_mine", "name": "反步兵地雷",
			"available": ["ap_mine"],
			"check": {"ok": true, "distance": 2.4},
			"stock": 2, "per_round": 2, "placed": 1, "limit": 4})
	text = panel.panel_text()
	_check("部署可放置提示", text.contains("可放置"))
	_check("部署显示库存上限", text.contains("剩余 2/2"))
	_check("部署显示全局上限", text.contains("已放 1/4"))

	panel.refresh({}, {"selected": "wire_obstacle", "name": "便携铁丝网",
			"available": ["wire_obstacle"],
			"check": {"ok": false, "reason": "too_steep"},
			"stock": 1, "per_round": 3, "placed": 0, "limit": 4})
	text = panel.panel_text()
	_check("部署不可放置提示", text.contains("不能放置"))
	_check("部署失败是中文原因", text.contains("地面太陡"))

	panel.free()


# ================================================================ 放置预览

func _check_deploy_preview() -> void:
	var preview = DeployPreview3DScript.new()
	add_child(preview)

	# 没有玩家时不能崩，且不产生任何放置结论。
	var check: Dictionary = preview.poll()
	_check("无玩家时不报可放", not bool(check.get("ok", false)))
	_check("无玩家时没有落点", not preview.has_point)

	# 幽灵网格：三种部署物都要有形状，颜色由 ok 决定。
	preview._build_ghost("ap_mine")
	_check("地雷有幽灵网格", preview._ghost != null and preview._ghost.get_child_count() >= 1)
	preview._build_ghost("wire_obstacle")
	_check("铁丝网有幽灵网格", preview._ghost != null and preview._ghost.get_child_count() >= 1)
	preview._build_ghost("security_camera")
	_check("摄像头有幽灵网格", preview._ghost != null and preview._ghost.get_child_count() >= 2)

	preview.free()


# ================================================================ 键位

func _check_key_bindings() -> void:
	# 按键映射页要认得这两个动作。
	var labels: Dictionary = LobbyScript.ACTION_LABELS
	_check("映射页有 equip_gear", labels.has("equip_gear"))
	_check("映射页有 deploy_place", labels.has("deploy_place"))
	_check("equip_gear 有中文名", String(labels.get("equip_gear", "")) != "")
	_check("deploy_place 有中文名", String(labels.get("deploy_place", "")) != "")

	# InputMap 里这两个动作确实在，且是 Y / Z。
	_check("InputMap 有 equip_gear", InputMap.has_action("equip_gear"))
	_check("InputMap 有 deploy_place", InputMap.has_action("deploy_place"))
	_check("equip_gear 绑的是 Y", _action_key("equip_gear") == KEY_Y)
	_check("deploy_place 绑的是 Z", _action_key("deploy_place") == KEY_Z)

	# HUD 的键位提示要读实际绑定：改键之后提示跟着变，不能写死 Y / Z。
	var panel = GearPanelScript.new()
	add_child(panel)
	panel.refresh({}, {})
	_check("键位提示显示 Y", panel.panel_text().contains("Y"))
	for ev in InputMap.action_get_events("equip_gear"):
		InputMap.action_erase_event("equip_gear", ev)
	var moved := InputEventKey.new()
	moved.physical_keycode = KEY_Q
	InputMap.action_add_event("equip_gear", moved)
	panel._refresh_key_hint()
	_check("改键后提示跟着变", panel.panel_text().contains("Q"))
	# 还原成 Y，别影响后面的检查。
	InputMap.action_erase_events("equip_gear")
	var back := InputEventKey.new()
	back.physical_keycode = KEY_Y
	InputMap.action_add_event("equip_gear", back)
	panel.free()


func _action_key(action: String) -> int:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var key := ev as InputEventKey
			return key.physical_keycode if key.physical_keycode != 0 else key.keycode
	return 0


# ================================================================ 部署台

func _check_deploy_screen() -> void:
	# 购买页要有一级子菜单放这 6 件东西。
	var purchase_tabs: Array = DeployScreenScript.SUBTABS.get("purchase", [])
	var found_extras := false
	for tab in purchase_tabs:
		if String(tab.get("id", "")) == "extras":
			found_extras = true
	_check("购买页有道具与部署物子页", found_extras)

	var screen = DeployScreenScript.new()

	# 购买页能把 6 件都列出来。
	var page := VBoxContainer.new()
	screen._build_purchase_tab(page, "extras")
	var page_text := _collect_text(page)
	for item_id in GearDefs.equipment_ids():
		_check("购买页列出 %s" % item_id, page_text.contains(GearDefs.display_name(String(item_id))))
	for item_id in GearDefs.deployable_ids():
		_check("购买页列出 %s" % item_id, page_text.contains(GearDefs.display_name(String(item_id))))
	_check("购买页写了部署物总上限", page_text.contains("4"))

	# 操作说明要写上新键位。
	var controls := VBoxContainer.new()
	screen._build_controls_section(controls)
	var controls_text := _collect_text(controls)
	_check("操作说明有切换手持道具", controls_text.contains("切换手持道具"))
	_check("操作说明有放置部署物", controls_text.contains("选择 / 放置部署物"))
	_check("操作说明有举盾", controls_text.contains("举盾"))

	# 调整携带数量：立刻写回背包，部署费跟着涨，但不在这一页单独扣钱
	# （deployment_cost_breakdown 的 deployables / equipment 两项已经按件数计价，
	#  再扣一次就是双份）。
	var credits_before: int = GameState.credits
	var parts_before: Dictionary = GameState.deployment_cost_breakdown()
	screen._on_gear_carry_delta("ap_mine", 1)
	_check("带一件地雷后背包有 1", GameState.item_count("ap_mine") == 1)
	_check("调整携带不立刻扣钱", GameState.credits == credits_before)
	var parts_after: Dictionary = GameState.deployment_cost_breakdown()
	_check("部署费按件数涨", int(parts_after.get("deployables", 0))
			== int(parts_before.get("deployables", 0)) + GearDefs.price("ap_mine"))
	screen._on_gear_carry_delta("ap_mine", -1)
	_check("减一件后背包清零", GameState.item_count("ap_mine") == 0)
	var parts_back: Dictionary = GameState.deployment_cost_breakdown()
	_check("部署费跟着回落", int(parts_back.get("deployables", 0))
			== int(parts_before.get("deployables", 0)))

	# 单种上限：地雷最多 2 件，多带不带。
	screen._on_gear_carry_delta("ap_mine", 1)
	screen._on_gear_carry_delta("ap_mine", 1)
	screen._on_gear_carry_delta("ap_mine", 1)
	_check("地雷不超过单种上限", int(screen._gear_carry.get("ap_mine", 0)) == 2)

	# 部署那一刻把携带数量写进背包，账上的件数就是这一趟带的件数。
	screen._gear_carry["ballistic_shield"] = 1
	screen._apply_gear_carry()
	_check("部署写入盾牌数量", GameState.item_count("ballistic_shield") == 1)
	_check("部署写入地雷数量", GameState.item_count("ap_mine") == 2)
	var final_parts: Dictionary = GameState.deployment_cost_breakdown()
	_check("手持道具计入部署费", int(final_parts.get("equipment", 0))
			>= GearDefs.price("ballistic_shield"))

	GameState.set_item_count("ap_mine", 0)
	GameState.set_item_count("ballistic_shield", 0)
	screen.free()
	page.free()
	controls.free()


## 把一个容器里所有 Label 的文字拼起来，方便断言界面文案。
func _collect_text(node: Node) -> String:
	var parts: PackedStringArray = PackedStringArray()
	if node is Label:
		parts.append((node as Label).text)
	for child in node.get_children():
		parts.append(_collect_text(child))
	return " ".join(parts)


# ================================================================ 监控小窗

func _check_camera_monitor() -> void:
	var monitor = GearCameraMonitorScript.new()
	add_child(monitor)

	# 没有摄像头：整块隐藏，不留一个空框。
	DeployField.clear_all()
	monitor.refresh()
	_check("没有摄像头时隐藏小窗", not monitor.visible)

	# 装一台己方摄像头：小窗出现，并且能读到视野内目标数。
	var cam = DeployedCameraScript.new()
	cam.setup("security_camera", "player")
	add_child(cam)
	await get_tree().process_frame
	monitor.refresh()
	_check("有摄像头时显示小窗", monitor.visible)
	var snap: Dictionary = cam.snapshot()
	var view: Dictionary = snap.get("view", {})
	_check("快照带视图字段", view.has("position") and view.has("forward"))
	_check("快照带目标数", view.has("targets"))

	# 敌方摄像头不给看：授权阵营才看得到。
	DeployField.clear_all()
	var enemy_cam = DeployedCameraScript.new()
	enemy_cam.setup("security_camera", "enemy")
	add_child(enemy_cam)
	await get_tree().process_frame
	monitor.refresh()
	_check("敌方摄像头不显示", not monitor.visible)

	DeployField.clear_all()
	monitor.free()
