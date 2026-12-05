extends Node

## 装备图鉴自检：菜单入口位置、分类条目数、搜索过滤、详情渲染、返回。
## 用法: godot --path . res://dev/manual_check.tscn
## 不测像素观感（那看 dev/manual_*.png），只测"表是不是齐的、能不能查"。

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("MANUAL: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("MANUAL: %s 失败 %s" % [label, detail])


func _ready() -> void:
	# 脚本报错时 Godot 不会自己退出，看门狗兜底，避免探针挂住整条流水线。
	get_tree().create_timer(30.0).timeout.connect(func() -> void:
		print("MANUAL: 看门狗超时，失败=1")
		get_tree().quit(2))
	GameState.skip_save_load = true
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().create_timer(0.6).timeout

	# ---- 入口：必须夹在「设置」和「退出游戏」之间
	var entries: Array = lobby.get("MENU_ENTRIES")
	var ids: Array[String] = []
	for e: Array in entries:
		ids.append(String(e[0]))
	var settings_at := ids.find("settings")
	_check("菜单里有 manual 入口", ids.has("manual"), str(ids))
	_check("manual 紧跟在 settings 后面",
			settings_at >= 0 and settings_at + 1 < ids.size() and ids[settings_at + 1] == "manual",
			str(ids))
	_check("manual 在 quit 前面",
			ids.has("quit") and ids.find("manual") < ids.find("quit"), str(ids))

	await _capture("res://dev/manual_menu.png")

	# ---- 打开页面
	lobby.call("_show_page", "manual")
	await get_tree().create_timer(0.35).timeout
	var page = lobby.find_child("Page_manual", true, false)
	_check("图鉴页已挂上", page != null)
	if page == null:
		get_tree().quit(1)
		return
	_check("图鉴页可见", page.visible)

	# ---- 条目数：图鉴必须等于数据表的总和，一条不能少
	var catalog: Array = page.get("_catalog")
	var expect := WeaponDefs.all().size() \
			+ Items.all_consumables().size() \
			+ Items.armor_carriers().size() + Items.helmets().size() \
			+ Items.headsets().size() + Items.masks().size() \
			+ Items.rigs().size() + Items.all_attachments().size() \
			+ Items.all_ammo_defs().size() + Items.mission_items().size()
	_check("条目总数 = 各数据表之和", catalog.size() == expect,
			"%d / %d" % [catalog.size(), expect])
	_check("分类按钮数 = 8", (page.get("_cat_box") as Node).get_child_count() == 8,
			str((page.get("_cat_box") as Node).get_child_count()))

	# 每个分类都得有东西：某一类空了说明归类写错了。
	var cat_counts := {}
	for item: Dictionary in catalog:
		var cat := String(item.get("cat", ""))
		cat_counts[cat] = int(cat_counts.get(cat, 0)) + 1
	for cat in ["weapon", "medical", "gear", "attach", "ammo", "throw", "mission"]:
		_check("分类 %s 非空" % cat, int(cat_counts.get(cat, 0)) > 0,
				"%d 条" % int(cat_counts.get(cat, 0)))

	# 每条都要有名字；除了任务道具，还都应该有至少一行数值。
	var no_name := 0
	var no_spec := 0
	for item: Dictionary in catalog:
		if String(item.get("name", "")).strip_edges() == "":
			no_name += 1
		if (item.get("specs", []) as Array).is_empty():
			no_spec += 1
	_check("所有条目都有名字", no_name == 0, "%d 条缺名" % no_name)
	_check("所有条目都有数值行", no_spec == 0, "%d 条没数值" % no_spec)

	await _capture("res://dev/manual_all.png")

	# ---- 分类过滤
	page.call("_on_category_pressed", "weapon")
	await get_tree().create_timer(0.2).timeout
	var filtered: Array = page.get("_filtered")
	_check("武器分类条数 = WeaponDefs.all()",
			filtered.size() == WeaponDefs.all().size(),
			"%d / %d" % [filtered.size(), WeaponDefs.all().size()])
	var wrong_cat := 0
	for item: Dictionary in filtered:
		if String(item.get("cat", "")) != "weapon":
			wrong_cat += 1
	_check("武器分类里没有别的东西", wrong_cat == 0, "%d 条串类" % wrong_cat)
	# 列表按钮要跟过滤结果一一对应，否则点一行看到的是另一条。
	_check("列表行数 = 过滤结果",
			(page.get("_row_buttons") as Array).size() == filtered.size(),
			"%d / %d" % [(page.get("_row_buttons") as Array).size(), filtered.size()])
	await _capture("res://dev/manual_weapon.png")

	# ---- 搜索：按数据 id 与按显示名都要能命中同一条
	# 这把枪 id 是 ar15，显示名却是 M4A1：只按名字搜的人会搜不到，所以 id 也参与匹配。
	var search: LineEdit = page.get("_search")
	search.text = "ar15"
	page.call("_on_search_changed", "ar15")
	await get_tree().create_timer(0.2).timeout
	filtered = page.get("_filtered")
	_check("搜索 id「ar15」命中 1 条", filtered.size() == 1, "%d 条" % filtered.size())
	var by_id_name := ""
	if filtered.size() == 1:
		by_id_name = String(filtered[0].get("name", ""))
	search.text = "M4A1"
	page.call("_on_search_changed", "M4A1")
	await get_tree().create_timer(0.2).timeout
	filtered = page.get("_filtered")
	_check("按显示名搜到同一条", filtered.size() == 1
			and String(filtered[0].get("name", "")) == by_id_name,
			"%s / %s" % [by_id_name, str(filtered.size())])

	# 按说明文字也能搜到：图鉴要能靠"止血""穿甲"这种词找东西。
	page.call("_on_category_pressed", "all")
	search.text = "止血"
	page.call("_on_search_changed", "止血")
	await get_tree().create_timer(0.2).timeout
	filtered = page.get("_filtered")
	_check("搜索「止血」能搜到医疗物资", filtered.size() >= 1, "%d 条" % filtered.size())

	# ---- 空结果:列表要有提示，不能是一片空白
	search.text = "zzz_no_such_thing"
	page.call("_on_search_changed", "zzz_no_such_thing")
	await get_tree().create_timer(0.2).timeout
	_check("无结果时列表为空", (page.get("_filtered") as Array).is_empty())
	_check("无结果时有提示文字",
			(page.get("_list_box") as Node).get_child_count() == 1,
			str((page.get("_list_box") as Node).get_child_count()))

	# ---- 详情：选中一行后右栏要有内容
	search.text = ""
	page.call("_on_search_changed", "")
	page.call("_on_category_pressed", "medical")
	await get_tree().create_timer(0.2).timeout
	page.call("_on_row_pressed", 0)
	await get_tree().create_timer(0.2).timeout
	_check("详情栏已渲染", (page.get("_detail_box") as Node).get_child_count() >= 3,
			str((page.get("_detail_box") as Node).get_child_count()))
	await _capture("res://dev/manual_medical.png")

	# ---- 返回：回主页，且图鉴页收起
	page.call("_request_back")
	await get_tree().create_timer(0.3).timeout
	var pages: Dictionary = lobby.get("_pages")
	_check("返回后回到主页", pages.has("home") and (pages["home"] as Control).visible)
	_check("返回后图鉴页隐藏", not page.visible)

	print("MANUAL: 结束 失败=%d" % _fails)
	get_tree().quit(0 if _fails == 0 else 1)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("MANUAL: shot %s (%s)" % [path, "ok" if err == OK else "失败"])
