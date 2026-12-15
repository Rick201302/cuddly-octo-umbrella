extends Node

## 升级树思维导图探针：布局、连线、前置链、解锁后的状态翻转。
## 不测像素观感（那要看截图），只测"图搭对了没有"。

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("TREE: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("TREE: %s 失败 %s" % [label, detail])


func _ready() -> void:
	# 脚本报错时 Godot 不会自己退出，用看门狗兜底，避免探针挂住整条流水线。
	get_tree().create_timer(25.0).timeout.connect(func() -> void:
		print("TREE: 看门狗超时，失败=1")
		get_tree().quit(2))
	GameState.skip_save_load = true
	_reset_profile()
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().create_timer(0.4).timeout
	lobby.call("_show_page", "tree")
	await get_tree().create_timer(0.3).timeout

	var canvas: Control = lobby.get("_tree_canvas") as Control
	var nodes: Dictionary = lobby.get("_tree_nodes")
	var links: Array = lobby.get("_tree_links")
	var profile = GameState.profile

	_check("画布已建立", canvas != null and canvas.name == "TreeCanvas")

	var item_ids: Array[String] = []
	var cat_ids: Array[String] = []
	for key in nodes:
		var id := String(key)
		if id.begins_with("cat_"):
			cat_ids.append(id)
		else:
			item_ids.append(id)
	# 支线数按 NODES 里的 kind 去重算，不写死——以后加一条支线不用改这里。
	var branch_kinds := {}
	for n: Dictionary in profile.NODES:
		branch_kinds[String(n.get("kind", ""))] = true
	_check("节点数 = NODES 条数", item_ids.size() == profile.NODES.size(),
			"%d / %d" % [item_ids.size(), profile.NODES.size()])
	_check("每条支线各有分类节点", cat_ids.size() == branch_kinds.size(),
			"%d / %d" % [cat_ids.size(), branch_kinds.size()])
	# 每个子节点一条连线 + 每条支线一个接头 + 根→母线 + 母线竖段。
	_check("连线数 = 节点 + 支线 + 主干",
			links.size() == profile.NODES.size() + branch_kinds.size() + 2,
			"%d" % links.size())

	# 前置覆盖率：用户要求"大部分东西都有前提条件"。
	var with_need := 0
	var cross_branch := 0
	for n: Dictionary in profile.NODES:
		var need := String(n.get("needs", ""))
		if need == "":
			continue
		with_need += 1
		var nd := profile.node_def(need)
		if nd.is_empty():
			cross_branch += 1
			continue
		if String(nd.get("kind", "")) != String(n.get("kind", "")):
			cross_branch += 1
	_check("前置覆盖 >= 70%", float(with_need) / float(profile.NODES.size()) >= 0.70,
			"%d / %d" % [with_need, profile.NODES.size()])
	_check("前置都在同一支线（连线不跨带）", cross_branch == 0, "%d 条越界" % cross_branch)

	# 每个有前置的节点：父在左、层数正好差 1。
	var bad_link := 0
	for link: Dictionary in links:
		var child := String(link.get("child", ""))
		if child == "":
			continue
		var from: Vector2 = link["from"]
		var to: Vector2 = link["to"]
		if to.x <= from.x:
			bad_link += 1
			continue
		var n := profile.node_def(child)
		var need := String(n.get("needs", ""))
		if need == "":
			continue
		if profile.chain_depth(need) + 1 != profile.chain_depth(child):
			bad_link += 1
	_check("子节点都在父节点右侧且只差一列", bad_link == 0, "%d 条错位" % bad_link)

	# 不重叠：任意两个节点按钮的矩形不相交。
	var overlap := 0
	for i in item_ids.size():
		var a: Control = nodes[item_ids[i]]
		var ra := Rect2(a.position, a.size)
		for j in range(i + 1, item_ids.size()):
			var b: Control = nodes[item_ids[j]]
			if ra.intersects(Rect2(b.position, b.size)):
				overlap += 1
	_check("节点互不重叠", overlap == 0, "%d 处重叠" % overlap)

	# 画布装得下整张图。
	var min_size: Vector2 = canvas.custom_minimum_size
	var fits := true
	for id in item_ids:
		var c: Control = nodes[id]
		if c.position.x + c.size.x > min_size.x + 1.0 or c.position.y + c.size.y > min_size.y + 1.0:
			fits = false
	# 整屏页宽 1600 - 左右各 64 边距 = 1472，画布必须能装下最深的一条链且不超屏。
	_check("画布尺寸覆盖所有节点且不超屏", fits and min_size.x > 1300.0 and min_size.x <= 1472.0,
			"%.0f x %.0f" % [min_size.x, min_size.y])

	# 状态一：0 美金、1 级 —— 所有节点都点不了。
	var locked := 0
	for id in item_ids:
		if (nodes[id] as Button).disabled:
			locked += 1
	_check("美金不足时全部锁定", locked == item_ids.size(), "%d / %d" % [locked, item_ids.size()])

	# 状态二：给足美金与等级 —— 只有支线根节点可点，后置仍然锁定。
	profile.level = 30
	GameState.credits = 200 * Progression.NODE_PRICE_UNIT
	profile.quests["boss"] = 1
	lobby.call("_refresh_tree_graph")
	await get_tree().process_frame
	var root_id := "gun_ak74"
	var child_id := "gun_akm"
	_check("根节点变为可点", not (nodes[root_id] as Button).disabled, (nodes[root_id] as Button).text)
	_check("后置节点仍锁定", (nodes[child_id] as Button).disabled, (nodes[child_id] as Button).text)
	_check("锁定提示写明前置", (nodes[child_id] as Button).text != "", "")

	# 状态三：点掉根节点 —— 自己变 ✓，后继变成可点。
	lobby.call("_on_unlock_node", nodes[root_id], profile.node_def(root_id))
	await get_tree().process_frame
	_check("解锁后写进存档", profile.has(root_id))
	_check("已解锁节点显示 ✓", (nodes[root_id] as Button).text.begins_with("✓"),
			(nodes[root_id] as Button).text)
	_check("后继节点转为可点", not (nodes[child_id] as Button).disabled,
			(nodes[child_id] as Button).text)
	_check("连线数量不变", (lobby.get("_tree_links") as Array).size() == links.size())

	print("TREE: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _reset_profile() -> void:
	var profile = GameState.profile
	profile.level = 1
	profile.xp = 0
	GameState.credits = 0
	profile.unlocked.clear()
	profile.quests.clear()
