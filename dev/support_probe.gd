extends Node

## 两个新支援的自检：干扰器的压制/恢复、铝箔烟雾的注册与"热像也压不淡"。
## headless 可跑：不等 C-130 整条航线，投放路径只验证数据与机制。

var _fail := 0


func _ready() -> void:
	await get_tree().process_frame
	_test_mapping()
	_test_tables()
	await _test_jammer_suppression()
	_test_chaff_cloud()
	_test_round_uses()
	print("SUPPORT_PROBE: 异常=%d" % _fail)
	get_tree().quit(1 if _fail > 0 else 0)


func _check(ok: bool, what: String) -> void:
	if ok:
		print("SUPPORT_PROBE: OK   %s" % what)
	else:
		_fail += 1
		print("SUPPORT_PROBE: FAIL %s" % what)


func _test_mapping() -> void:
	_check(Support.kind_of_marker("marker_jammer") == "jammer", "标记弹映射：干扰器")
	_check(Support.kind_of_marker("marker_chaff") == "chaff", "标记弹映射：铝箔烟")
	_check(Support.COOLDOWNS.has("jammer") and Support.COOLDOWNS.has("chaff"), "冷却表含两个新支援")
	_check(Support.LABELS.has("jammer") and Support.LABELS.has("chaff"), "标签表含两个新支援")


func _test_tables() -> void:
	_check(int(GameState.SUPPORT_PRICES.get("marker_jammer", 0)) == 2200, "干扰器价格 2200")
	_check(int(GameState.SUPPORT_PRICES.get("marker_chaff", 0)) == 2000, "铝箔烟价格 2000")
	_check(GameState.SUPPORT_MARKER_IDS.has("marker_jammer"), "支援 id 全集含干扰器")
	_check(GameState.SUPPORT_MARKER_IDS.has("marker_chaff"), "支援 id 全集含铝箔烟")
	_check(MarkerModels.is_marker("marker_jammer") and MarkerModels.is_marker("marker_chaff"),
		"标记弹模型表含两个新 id")


func _test_jammer_suppression() -> void:
	var root := get_tree().current_scene
	if root == null:
		_check(false, "取不到场景根")
		return
	var field := load("res://scripts/combat/jammer_field.gd")
	field.clear_all()
	var device_script := load("res://scripts/combat/jammer_device.gd")
	var device: Node3D = device_script.new()
	root.add_child(device)
	device.global_position = Vector3(10.0, 0.0, 10.0)
	field.register(device.global_position, field.JAM_RADIUS, device)

	_check(field.is_jammed(Vector3(10.0, 0.0, 50.0)), "干扰圈内（40 米）判定为压制")
	_check(not field.is_jammed(Vector3(10.0, 0.0, 90.0)), "干扰圈外（80 米）不受影响")

	var beacon_script := load("res://scripts/combat/marker_beacon.gd")
	var beacon: Node3D = beacon_script.spawn(root, Vector3(10.0, 0.0, 20.0),
		"missile", Color(1.0, 0.2, 0.2), "smoke")
	_check(beacon != null, "信标已生成")
	if beacon == null:
		field.clear_all()
		return
	await get_tree().process_frame
	_check(bool(beacon.is_suppressed()), "信标落在干扰圈内被压制")
	_check(not bool(beacon.is_emitting()), "被压制的信标不冒烟")

	_check(device.remaining_lifetime() > 55.0, "干扰器剩余寿命约 60 秒（落地计时）")

	device.take_damage(200.0)
	_check(not field.is_jammed(Vector3(10.0, 0.0, 50.0)), "干扰器被打掉后判定立刻解除")
	await get_tree().create_timer(0.8).timeout
	_check(not bool(beacon.is_suppressed()), "信标 0.4 秒内自动恢复")
	_check(bool(beacon.is_emitting()), "恢复后重新冒烟")

	# 60 秒自动报废：把存活时间推到临界，等一帧 _process 触发 _destroy。
	var device2: Node3D = device_script.new()
	root.add_child(device2)
	device2.global_position = Vector3(40.0, 0.0, 40.0)
	field.register(device2.global_position, field.JAM_RADIUS, device2)
	var lifetime: float = float(device_script.get_script_constant_map()["LIFETIME"])
	_check(is_equal_approx(lifetime, 60.0), "干扰器寿命常量 60 秒")
	device2.set("_age", lifetime - 0.05)
	await get_tree().create_timer(0.25).timeout
	_check(not field.is_jammed(Vector3(40.0, 0.0, 60.0)), "干扰器满 60 秒自动报废、压制解除")
	_check(not bool(device2.get("active")), "自毁后设备已停止工作")
	field.clear_all()


## 每小局次数上限（用户 m02849）：表值、用满拒绝、reset 恢复、成功调用后递减。
## 冷却会挡住连点（missile 60 秒），所以"用到 0"这条分支靠直接记满来覆盖。
func _test_round_uses() -> void:
	Support.reset_round_uses()
	Support.reset_cooldowns()
	_check(Support.uses_max("mortar") == 3, "每局上限：迫击炮 3")
	_check(Support.uses_max("missile") == 2, "每局上限：导弹 2")
	_check(Support.uses_max("heli") == 1, "每局上限：直升机 1")
	_check(Support.uses_max("supply") == 3, "每局上限：物资 3")
	_check(Support.uses_max("drone") == 2, "每局上限：侦察 2")
	_check(Support.uses_max("jammer") == 2, "每局上限：干扰 2")
	_check(Support.uses_max("chaff") == 2, "每局上限：铝箔烟 2")
	_check(Support.uses_max("unknown_kind") == 0, "未知支援上限 0（不可呼叫）")
	_check(Support.uses_left("missile") == 2, "新一局导弹剩 2")
	Support._round_uses["missile"] = Support.uses_max("missile")
	_check(Support.uses_left("missile") == 0, "用满后剩 0")
	_check(not Support.request_support("missile", Vector3(0.0, 0.0, -30.0), true),
			"次数用尽后 request_support 返回 false")
	Support.reset_round_uses()
	_check(Support.uses_left("missile") == 2, "reset_round_uses 后恢复满额")
	Support.reset_cooldowns()
	_check(Support.request_support("missile", Vector3(0.0, 0.0, -30.0), true),
			"有剩余次数时请求受理")
	_check(Support.uses_left("missile") == 1, "受理成功后剩 1")
	_check(not Support.request_support("missile", Vector3(0.0, 0.0, -30.0), true),
			"冷却中再次请求被拒（不影响次数）")
	_check(Support.uses_left("missile") == 1, "被冷却拒绝时次数不变")
	Support.reset_round_uses()
	Support.reset_cooldowns()


func _test_chaff_cloud() -> void:
	var root := get_tree().current_scene
	if root == null:
		return
	var sf := load("res://scripts/combat/smoke_field.gd")
	var before: int = Support.chaff_count
	Support._burst_chaff(Vector3(-20.0, 0.2, -20.0), false)
	_check(Support.chaff_count == before + 1, "铝箔烟计数 +1")
	_check(float(sf.density_at(Vector3(-20.0, 1.2, -20.0))) > 0.0, "SmokeField 已注册（挡 AI 视线）")
	var cloud := root.find_child("ChaffCloud", true, false) as GPUParticles3D
	_check(cloud != null, "烟雾节点已生成")
	if cloud != null:
		_check(not cloud.is_in_group("smoke_clouds"), "铝箔烟不进热像压淡组（热像也看不穿）")
