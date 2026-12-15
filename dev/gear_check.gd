extends Node

## 手持道具 / 部署物的后端自检（headless）。
## 只验证纯逻辑：数据表、上限、注册表、剪切、触发判定。
## 放置要求物理世界，交给 dev 里的建图探针，不在这里重复。

var _failures := 0


func _ready() -> void:
	_check_defs()
	_check_limits()
	_check_registry()
	_check_unlock_nodes()
	await _check_wire_cut()
	await _check_mine_trigger()
	await _check_mine_cut()
	_check_camera_probe()
	print("GEAR: 失败=%d" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)


func _fail(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
		print("GEAR: 失败 %s" % label)


func _check(label: String, ok: bool) -> void:
	_fail(label, ok)


func _check_defs() -> void:
	_check("装备种类", GearDefs.equipment_ids().size() == 3)
	_check("部署物种类", GearDefs.deployable_ids().size() == 3)
	for item_id in GearDefs.deployable_ids():
		var entry := GearDefs.def(String(item_id))
		_check("%s 有价格" % item_id, int(entry.get("price", 0)) > 0)
		_check("%s 有重量" % item_id, float(entry.get("weight", 0.0)) > 0.0)
		_check("%s 单种上限" % item_id, int(entry.get("max_per_round", 0)) > 0)
		# 背包/丢弃物走 Items.item()，必须能查到同一个名字。
		_check("%s 可被 Items 查询" % item_id, not Items.item(String(item_id)).is_empty())
	for item_id in GearDefs.equipment_ids():
		_check("%s 可被 Items 查询" % item_id, not Items.item(String(item_id)).is_empty())


func _check_limits() -> void:
	# 部署物按种类各带各的：雷 1 / 网 3 / 摄像头 2，界面上的"总上限"只是加总。
	_check("地雷单种 1", GearDefs.max_per_round("ap_mine") == 1)
	_check("铁丝网单种 3", GearDefs.max_per_round("wire_obstacle") == 3)
	_check("摄像头单种 2", GearDefs.max_per_round("security_camera") == 2)
	_check("部署物总上限 = 3 种加总", GameState.max_deployables() == 6)
	GameState.set_item_count("ap_mine", 3)
	_check("地雷库存 3", GameState.item_count("ap_mine") == 3)
	# 库存再多也只能按单种上限出：多出来的部分不算数。
	_check("地雷可部署仍为 1", GameState.deployable_left("ap_mine") == 1)
	_check("地雷在可部署列表", GameState.deployable_ids().has("ap_mine"))
	GameState.set_item_count("ap_mine", 0)
	_check("清空后不可部署", GameState.deployable_left("ap_mine") == 0)
	# 三种同时带：不再是"只能带一种"。
	GameState.set_item_count("wire_obstacle", 3)
	GameState.set_item_count("security_camera", 2)
	_check("铁丝网可部署 3", GameState.deployable_left("wire_obstacle") == 3)
	_check("摄像头可部署 2", GameState.deployable_left("security_camera") == 2)
	GameState.set_item_count("wire_obstacle", 0)
	GameState.set_item_count("security_camera", 0)


func _check_registry() -> void:
	DeployField.clear_all()
	var mine := DeployedMine.new()
	mine.setup("ap_mine", "player")
	add_child(mine)
	mine.global_position = Vector3(1.0, 0.0, 0.0)
	_check("注册表收到地雷", DeployField.count_of("ap_mine", "player") == 1)
	_check("地雷初始未武装", not mine.armed)
	DeployField.clear_all()
	_check("清场后注册表为空", DeployField.objects().is_empty())


func _check_wire_cut() -> void:
	var wire := DeployedWire.new()
	wire.configure_distance(6.0)
	wire.setup("wire_obstacle", "player")
	add_child(wire)
	wire.global_position = Vector3(0.0, 0.0, 0.0)
	_check("铁丝网长度", is_equal_approx(wire.length, 6.0))
	_check("铁丝网可剪", wire.can_cut())
	var cuts := 0
	for _i in 200:
		if wire.apply_cut(0.1):
			cuts += 1
		if not wire.can_cut():
			break
	_check("剪完 4 节", cuts == wire.segments)
	_check("剪完后不可剪", not wire.can_cut())
	_check("缺口比例 1.0", is_equal_approx(wire.open_ratio(), 1.0))
	# 剪开的节碰撞体必须真的关掉，否则"看到了缺口却过不去"。
	# set_deferred 要到帧末才生效，所以先等一帧再断言。
	await get_tree().process_frame
	var disabled := 0
	for shape in wire._segment_shapes:
		if (shape as CollisionShape3D).disabled:
			disabled += 1
	_check("剪开的节已关碰撞", disabled == wire.segments)
	wire.queue_free()


func _check_mine_trigger() -> void:
	var mine := DeployedMine.new()
	mine.setup("ap_mine", "player")
	add_child(mine)
	mine.global_position = Vector3(0.0, 0.0, 0.0)
	mine.armed = true
	var dummy := _Dummy.new()
	add_child(dummy)
	dummy.global_position = Vector3(1.0, 0.0, 0.0)
	dummy.add_to_group("enemies")
	_check("找得到触发目标", mine.call("_find_trigger") == dummy)
	mine.call("_detonate")
	_check("触发后造成伤害", dummy.damage > 0.0)
	_check("触发即消耗", not mine.is_alive())
	dummy.queue_free()
	await get_tree().process_frame


func _check_camera_probe() -> void:
	var cam := DeployedCamera.new()
	cam.setup("security_camera", "player")
	add_child(cam)
	var snap: Dictionary = cam.snapshot()
	_check("摄像头快照字段", snap.has("view") and snap["view"].has("targets"))
	_check("摄像头不可剪", not cam.can_cut())
	# 60 秒寿命：满电 100，窗口左上角按这个比例显示。
	_check("摄像头满电 100", is_equal_approx(cam.power_ratio(), 1.0))
	_check("摄像头通电", cam.is_powered())
	cam.call("_physics_process", 30.0)
	_check("30 秒后剩 50", is_equal_approx(cam.power_ratio(), 0.5))
	cam.call("_physics_process", 31.0)
	_check("断电后不可用", not cam.is_powered())
	# 尸体不算目标：同一个视野里放一死一活，只应数到 1。
	var living := _make_camera_target(Vector3(0, 0, -6), false)
	var corpse := _make_camera_target(Vector3(0.4, 0, -6), true)
	var targets: Array = cam.visible_targets()
	_check("摄像头不把尸体算成目标", targets.size() == 1 and targets[0] == living)
	living.queue_free()
	corpse.queue_free()
	cam.queue_free()


## 摄像头视野测试用的假目标：进 enemies 组，尸体那份让 is_dead() 返回 true。
func _make_camera_target(pos: Vector3, dead: bool) -> Node3D:
	var body := _CameraTarget.new()
	body.is_corpse = dead
	body.position = pos
	add_child(body)
	return body


class _CameraTarget extends Node3D:
	var is_corpse := false

	func _init() -> void:
		add_to_group("enemies")

	func is_dead() -> bool:
		return is_corpse


## 断线钳要能拆地雷：它得出现在"可剪"列表里，剪死后就地雷失效。
func _check_mine_cut() -> void:
	DeployField.clear_all()
	var mine := DeployedMine.new()
	mine.setup("ap_mine", "player")
	add_child(mine)
	mine.global_position = Vector3(0.5, 0.0, 0.0)
	await get_tree().process_frame
	_check("地雷登记为可剪", mine.can_cut())
	var found := DeployField.nearest_cuttable(Vector3.ZERO, 2.6)
	_check("钳子找得到地雷", found == mine)
	var guard := 0
	while mine.is_alive() and guard < 200:
		mine.apply_cut(0.1)
		guard += 1
	_check("剪断后地雷失效", not mine.is_alive())
	mine.queue_free()
	DeployField.clear_all()
	await get_tree().process_frame


## 这 6 件必须在升级树里有对应节点，否则 tree_gate 一律放行、"需解锁"永远看不到。
## 这里用一份临时 Progression 验证门槛（钱不够点不动、点过之后 is_unlocked 为真）。
## 技能点体系已删除：解锁只看 GameState.credits，所以这里直接改钱造门槛。
func _check_unlock_nodes() -> void:
	GameState.skip_save_load = true
	var ids: Array[String] = []
	ids.append_array(GearDefs.equipment_ids())
	ids.append_array(GearDefs.deployable_ids())
	for item_id in ids:
		var kind := GameState.gear_kind(item_id)
		GameState.credits = 0
		_check("%s 归入装备体系" % item_id, kind != "")
		var tree := Progression.new()
		tree.level = Progression.MAX_LEVEL
		var node := tree.unlock_node_for(kind, GameState.gear_unlock_target(item_id))
		_check("%s 有升级树节点" % item_id, not node.is_empty())
		if node.is_empty():
			continue
		var node_id := String(node["id"])
		_check("%s 门槛说明非空" % item_id, tree.unlock_requirement_text(node_id) != "")
		_check("%s 没钱时点不动" % item_id, not tree.can_unlock(node_id))
		# 后面要按"正常玩家路径"点掉整条前置链，先把钱给足。
		GameState.credits = 1_000_000
		# 前置节点按"根 → 叶"顺序点掉（玩家在树里正常要走的路），再验证自己点得动。
		var chain: Array[String] = []
		var cursor := String(node.get("needs", ""))
		var guard := 0
		while cursor != "" and guard < 32:
			chain.push_front(cursor)
			cursor = String(tree.node_def(cursor).get("needs", ""))
			guard += 1
		for ancestor in chain:
			_check("%s 前置 %s 可解锁" % [item_id, ancestor], tree.unlock(ancestor))
		_check("%s 条件满足后可解锁" % item_id, tree.unlock(node_id))
		_check("%s 解锁后可查到" % item_id, tree.is_unlocked(kind, String(node.get("target", ""))))


class _Dummy extends Node3D:
	var damage := 0.0

	func take_damage(amount: float) -> void:
		damage += amount
