extends Node

## 生涯页入口 + 提示横幅回归检查：升级树/授权表入口、进度头部、DLC 行动模式卡、提示不再自动弹出。

var _fails := 0
var _total := 0


func _check(label: String, ok: bool, detail := "") -> void:
	_total += 1
	if ok:
		print("CAREER_TREE: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("CAREER_TREE: %s 失败 %s" % [label, detail])


func _find_button(root: Node, text: String) -> Button:
	if root is Button and (root as Button).text == text:
		return root as Button
	for child in root.get_children():
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


class FakeHud extends Node:
	var banners: Array[String] = []
	func show_banner(text: String, _duration := 0.0) -> void:
		banners.append(text)


func _ready() -> void:
	get_tree().create_timer(25.0).timeout.connect(func() -> void:
		print("CAREER_TREE: 看门狗超时，失败=1")
		get_tree().quit(2))
	GameState.skip_save_load = true
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().create_timer(0.4).timeout

	var pages: Dictionary = lobby.get("_pages")
	var career_page: Control = pages.get("career") as Control
	_check("生涯页已建立", career_page != null)
	var tree_btn := _find_button(career_page, "升级树")
	_check("生涯页有升级树按钮", tree_btn != null)
	var permit_btn := _find_button(career_page, "授权表")
	_check("生涯页有授权表按钮", permit_btn != null)
	var level_label: Label = lobby.get("_career_level_label")
	var xp_label: Label = lobby.get("_career_xp_label")
	var credits_label: Label = lobby.get("_career_credits_label")
	_check("生涯页头部有等级标签", level_label != null and String(level_label.text).begins_with("等级"), str(level_label.text if level_label != null else "null"))
	_check("生涯页头部有经验标签", xp_label != null and String(xp_label.text).begins_with("经验"), str(xp_label.text if xp_label != null else "null"))
	_check("生涯页头部有美金标签", credits_label != null and String(credits_label.text).begins_with("$"), str(credits_label.text if credits_label != null else "null"))

	lobby.call("_show_page", "career")
	await get_tree().create_timer(0.15).timeout
	if permit_btn != null:
		permit_btn.pressed.emit()
		await get_tree().create_timer(0.15).timeout
		_check("授权表签可切换", String(lobby.get("_career_tab")) == "permit",
				String(lobby.get("_career_tab")))

	if tree_btn != null:
		tree_btn.pressed.emit()
		await get_tree().create_timer(0.2).timeout
		_check("生涯页→升级树可跳转", String(lobby.get("_current_page")) == "tree",
				String(lobby.get("_current_page")))
		var tree_page: Control = pages.get("tree") as Control
		_check("升级树页可见", tree_page != null and tree_page.visible)
		var back := _find_button(tree_page, "返回")
		_check("升级树有返回按钮", back != null)
		if back != null:
			back.pressed.emit()
			await get_tree().create_timer(0.2).timeout
			_check("从生涯进升级树，返回回生涯页", String(lobby.get("_current_page")) == "career",
					String(lobby.get("_current_page")))

	# 大厅入口重构：每日/战役卡已撤，每日玩法只留终端 GIG；新增 DLC 行动模式卡。
	_check("每日任务页已撤下", not pages.has("daily"), str(pages.keys()))
	_check("旧战役页已撤下", not pages.has("campaign"), str(pages.keys()))
	_check("行动模式无每日任务卡", lobby.find_child("ModeCard_daily", true, false) == null)
	_check("行动模式无旧战役卡", lobby.find_child("ModeCard_campaign", true, false) == null)
	var dlc_card := lobby.find_child("ModeCard_dlc_action", true, false) as Button
	_check("行动模式有 DLC 行动模式卡", dlc_card != null and not dlc_card.disabled)
	if dlc_card != null:
		dlc_card.pressed.emit()
		await get_tree().create_timer(0.2).timeout
		_check("点 DLC 行动模式进入 dlc_action 页", String(lobby.get("_current_page")) == "dlc_action",
				String(lobby.get("_current_page")))
		var dlc_page: Control = pages.get("dlc_action") as Control
		_check("dlc_action 页可见且有章节卡", dlc_page != null and dlc_page.visible and dlc_page.find_child("Campaign_01", true, false) != null)
		var dlc_back := _find_button(dlc_page, "返回")
		if dlc_back != null:
			dlc_back.pressed.emit()
			await get_tree().create_timer(0.2).timeout
			_check("DLC 行动模式返回单人页", String(lobby.get("_current_page")) == "solo",
					String(lobby.get("_current_page")))
	# 升级树默认返回目标必须是可达的生涯页，不能指向已撤的每日页。
	var tree_meta: Control = pages.get("tree") as Control
	_check("升级树默认 back_to 为生涯页", tree_meta != null and String(tree_meta.get_meta("back_to", "")) == "career",
			str(tree_meta.get_meta("back_to", "")) if tree_meta != null else "null")

	# 战役提示横幅：setup 后经过提示时间点也不应自动弹。
	var fake_hud := FakeHud.new()
	add_child(fake_hud)
	var tut := CampaignTutorial.new()
	add_child(tut)
	tut.setup(fake_hud, [{"at": 0.0, "text": "按W前进 按S后退"}, {"at": 0.1, "text": "按Tab打开物品栏"}])
	await get_tree().create_timer(0.4).timeout
	_check("战役提示横幅不再自动弹出", fake_hud.banners.is_empty(), str(fake_hud.banners))

	# 前情提要只留剧情，不含训练场/合同板玩法说明。
	var intro_src := FileAccess.get_file_as_string("res://scripts/ui/career_intro.gd")
	_check("前情提要不再讲训练场与合同板规则", not intro_src.contains("训练场四个科目") and not intro_src.contains("合同板上就开始派真单子"))
	_check("前情提要仍保留剧情段落", intro_src.contains("暗影小队") and intro_src.contains("从今天起，你出外勤。"))

	print("CAREER_TREE: 断言 %d 条，失败 %d" % [_total, _fails])
	get_tree().quit(1 if _fails > 0 else 0)
