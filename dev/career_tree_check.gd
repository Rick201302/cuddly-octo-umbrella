extends Node

## 生涯页入口 + 提示横幅回归检查：升级树/授权表入口、升级树返回来源页、提示不再自动弹出。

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

	lobby.call("_show_page", "daily")
	await get_tree().create_timer(0.15).timeout
	var daily_page: Control = pages.get("daily") as Control
	var daily_tree_btn := _find_button(daily_page, "升级树")
	_check("每日任务页有升级树按钮", daily_tree_btn != null)
	if daily_tree_btn != null:
		daily_tree_btn.pressed.emit()
		await get_tree().create_timer(0.2).timeout
		_check("每日任务→升级树可跳转", String(lobby.get("_current_page")) == "tree",
				String(lobby.get("_current_page")))
		var tree_page2: Control = pages.get("tree") as Control
		var back2 := _find_button(tree_page2, "返回")
		if back2 != null:
			back2.pressed.emit()
			await get_tree().create_timer(0.2).timeout
			_check("从每日任务进升级树，返回回每日任务", String(lobby.get("_current_page")) == "daily",
					String(lobby.get("_current_page")))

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
