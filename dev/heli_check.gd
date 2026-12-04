extends Node3D

## 直升机侧舱炮手检查：模型节点、射界、80 米视距、遮挡、单发命中方向、参数表。
## 用法: godot --headless --path . res://dev/heli_check.tscn
## 只做断言，不截图；视觉看 dev/heli_shot.tscn。

var failures := 0


class Dummy extends CharacterBody3D:
	var dead := false
	var hits := 0
	var last_dir := Vector3.ZERO

	func is_dead() -> bool:
		return dead

	func is_alive() -> bool:
		return not dead

	func take_hit(_amount: float, _part: String, dir: Vector3) -> void:
		hits += 1
		last_dir = dir


func _ready() -> void:
	GameState.skip_save_load = true
	_check_params()
	_check_model()
	_check_gunner()
	await _check_targeting()
	await _check_shot()
	await _check_gunner_exit()
	await _check_full_mission()
	print("HELI_CHECK: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)


func _ok(label: String, cond: bool, detail: String = "") -> void:
	if cond:
		print("HELI_CHECK: %s OK %s" % [label, detail])
	else:
		failures += 1
		push_error("HELI_CHECK: %s 失败 %s" % [label, detail])


func _check_params() -> void:
	_ok("视距 80 米", is_equal_approx(Support.HELI_RANGE, 80.0),
		str(Support.HELI_RANGE))
	# 双炮手共用一条弹链：HELI_MAG 是共享弹夹容量，HELI_ROUNDS 是整轮总发数。
	_ok("共用弹夹 50 发", Support.HELI_MAG == 50, str(Support.HELI_MAG))
	_ok("整轮 100 发", Support.HELI_ROUNDS == 100, str(Support.HELI_ROUNDS))
	_ok("散布放大到 0.075", is_equal_approx(Support.HELI_SPREAD_RAD, 0.075),
		str(Support.HELI_SPREAD_RAD))
	_ok("扫射间隔降到 0.16 秒", is_equal_approx(Support.HELI_INTERVAL, 0.16),
		str(Support.HELI_INTERVAL))
	_ok("盘旋窗口 20 秒", is_equal_approx(Support.HELI_MAX_TIME, 20.0),
		str(Support.HELI_MAX_TIME))
	_ok("弹速 850", is_equal_approx(Support.HELI_BULLET_SPEED, 850.0),
		str(Support.HELI_BULLET_SPEED))
	# RPK 基础弹 = 口径 7.62×39 的 60 伤 × RPK damage_scale 1.93 ≈ 115.8。
	_ok("单发伤害取 RPK 基础弹 115.8",
		is_equal_approx(Support._heli_round_damage(), 115.8),
		"%.1f" % Support._heli_round_damage())
	_ok("导弹前摇 3 秒", is_equal_approx(Support.MISSILE_DELAY, 3.0),
		str(Support.MISSILE_DELAY))


func _check_model() -> void:
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		var heli: Node3D = Support._build_helicopter(side)
		add_child(heli)
		# 两侧炮塔同时存在，节点名带 L/R 后缀。
		for suffix in ["L", "R"]:
			var suffix_gun := heli.get_node_or_null("HeliDoorGun" + suffix) as Node3D
			var suffix_flash := heli.get_node_or_null(
				"HeliDoorGun" + suffix + "/MuzzleFlash") as OmniLight3D
			var suffix_gunner := heli.get_node_or_null("HeliGunner" + suffix)
			_ok("炮塔节点 %s" % suffix, suffix_gun != null, "")
			_ok("枪口火光 %s" % suffix, suffix_flash != null, "")
			_ok("舱门炮手 %s" % suffix, suffix_gunner != null, "")
		# 外挂架（ESSS）：架子 / 架上的武器 / 火箭巢是三组独立节点，
		# 各自打 meta 标记，能分别隐藏（见 Support.set_heli_part_visible）。
		for pylon_name in ["PylonL", "PylonR"]:
			_ok("外挂架 %s" % pylon_name, heli.get_node_or_null(pylon_name) != null, "")
		var mgun := heli.get_node_or_null("WeaponGunL") as Node3D
		_ok("左挂架 7.62 三管机枪", mgun != null, "")
		if mgun != null:
			var barrels := mgun.get_node_or_null("Barrels")
			_ok("左挂架三管数量", barrels != null and barrels.get_child_count() == 3,
				"children=%d" % (0 if barrels == null else barrels.get_child_count()))
		var cannon := heli.get_node_or_null("WeaponCannonR") as Node3D
		_ok("右挂架 20mm 双管机炮", cannon != null, "")
		if cannon != null:
			var cbarrels := cannon.get_node_or_null("Barrels")
			# Barrels 里还有炮口制退器，所以按"细炮管"的半径数，别直接数孩子。
			var n_barrels := 0
			if cbarrels != null:
				for c in cbarrels.get_children():
					var cm := (c as MeshInstance3D).mesh as CylinderMesh
					if cm != null and cm.top_radius < 0.05:
						n_barrels += 1
			_ok("右挂架双管数量", n_barrels == 2, "炮管=%d" % n_barrels)
		for pod_name in ["RocketPodL", "RocketPodR"]:
			_ok("火箭巢 %s" % pod_name, heli.get_node_or_null(pod_name) != null, "")
		var gun := heli.get_node_or_null("HeliDoorGunL") as Node3D
		if gun == null:
			continue
		var muzzle := Support._heli_muzzle_pos(gun)
		# 炮塔在侧面靠前，枪口朝机头（局部 -Z）：x 要偏出机身，z 要越过机鼻前段。
		var forward: bool = muzzle.z < -2.0 and absf(muzzle.x) > 0.9
		_ok("炮口在侧前方 side=%s" % str(side), forward,
			"(%.2f, %.2f)" % [muzzle.x, muzzle.z])
		var barrel_len := muzzle.distance_to(gun.global_position)
		_ok("炮口距炮塔 1.35 m side=%s" % str(side),
			absf(barrel_len - 1.35) < 0.05, "%.2f" % barrel_len)
		heli.queue_free()


## 舱门炮手：命中盒挂舱门口、血量 100、不画血条，打死后算弹链打空。
func _check_gunner() -> void:
	var heli: Node3D = Support._build_helicopter(-1.0)
	add_child(heli)
	await get_tree().physics_frame
	var gunner = heli.get_node_or_null("HeliGunnerL")
	var right_gunner = heli.get_node_or_null("HeliGunnerR")
	_ok("gunner hitbox exists", gunner != null, "")
	_ok("right gunner hitbox exists", right_gunner != null, "")
	if gunner == null:
		heli.queue_free()
		return
	_ok("gunner on enemy layer 4", gunner.collision_layer == 4,
		"layer=%d" % gunner.collision_layer)
	_ok("gunner hp 100", is_equal_approx(float(gunner.health), 100.0), "%.1f" % gunner.health)
	_ok("gunner has no health bar", gunner.get_child_count() == 1,
		"children=%d (期望只有 1 个碰撞盒)" % gunner.get_child_count())
	gunner.take_hit(20.0, "torso")
	_ok("gunner 20 dmg -> 80 hp", is_equal_approx(float(gunner.health), 80.0),
		"%.1f" % gunner.health)
	_ok("gunner alive at 80 hp", not Support._heli_gunner_dead(gunner), "")
	gunner.take_hit(80.0, "torso")
	_ok("gunner dead at 0 hp", gunner.is_dead(), "%.1f" % gunner.health)
	_ok("_heli_gunner_dead true after kill", Support._heli_gunner_dead(gunner), "")
	# 血量不共用：左边打完，右边还是满血。
	_ok("right gunner untouched", right_gunner != null
		and is_equal_approx(float(right_gunner.health), 100.0),
		"%.1f" % (0.0 if right_gunner == null else right_gunner.health))
	_ok("any-gunner-dead 判真", Support._heli_any_gunner_dead([
		{"gunner": gunner}, {"gunner": right_gunner}]), "")
	await get_tree().physics_frame
	_ok("gunner stops blocking bullets", gunner.collision_layer == 0,
		"layer=%d" % gunner.collision_layer)
	heli.queue_free()
	await get_tree().physics_frame


func _check_targeting() -> void:
	# 复刻真实几何：机体在圆上 (15,26,0)，枪口在朝圆心那一侧再伸出 1.35 米。
	var muzzle := Vector3(12.65, Support.HELI_ALTITUDE, 0.0)
	var near := _dummy(Vector3(4.0, 0.0, 0.0))
	var far := _dummy(Vector3(90.0, 0.0, 0.0))
	var behind := _dummy(Vector3(20.0, 0.0, 0.0))
	await get_tree().physics_frame
	await get_tree().physics_frame

	var picked := Support._pick_heli_target(Vector3.ZERO, true, 0, muzzle)
	_ok("射界内 4 米目标被选中", picked == near,
		"picked=%s" % ("null" if picked == null else picked.name))
	_ok("90 米外不选", picked != far, "")
	_ok("炮手背后不选", picked != behind, "")

	# 遮挡：在枪口与近靶之间立一堵墙，应该一个都选不到。
	var wall := StaticBody3D.new()
	wall.name = "ProbeWall"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.0, 26.0, 10.0)
	shape.shape = box
	wall.add_child(shape)
	add_child(wall)
	wall.global_position = Vector3(8.3, 13.0, 0.0)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var blocked := Support._pick_heli_target(Vector3.ZERO, true, 0, muzzle)
	_ok("墙后目标不选", blocked == null,
		"picked=%s" % ("null" if blocked == null else blocked.name))
	wall.queue_free()
	await get_tree().physics_frame


func _check_shot() -> void:
	var d := _dummy(Vector3(0.0, 0.0, 0.0))
	await get_tree().physics_frame
	var muzzle := Vector3(12.65, Support.HELI_ALTITUDE, 0.0)
	# 一发放到靶子身上：飞行时间 ≈ 27.9 / 850 ≈ 0.033 秒，等 0.2 秒足够。
	Support._drop_shell(muzzle, Vector3(0.0, 1.0, 0.0), Support._heli_round_damage(),
		0.0, true, Support.HELI_BULLET_SPEED, false, 0)
	await get_tree().create_timer(0.2).timeout
	_ok("单发命中一次", d.hits == 1, "hits=%d" % d.hits)
	# 26 米高空打圆心附近目标，俯角约 63°，所以是「朝 -X 且明显朝下」而不是纯水平。
	_ok("受击方向沿弹道（朝 -X 且朝下）", d.last_dir.x < -0.3 and d.last_dir.y < -0.5,
		"(%.2f, %.2f, %.2f)" % [d.last_dir.x, d.last_dir.y, d.last_dir.z])


## 整轮：真跑一次 _run_heli_strike，确认 100 发（含 0.8 秒换弹链停顿）打得完、靶子真掉血。
func _check_full_mission() -> void:
	# 先把前面几段留下的靶子清干净，否则本轮打的是最靠近圆心的旧靶。
	for n in get_tree().get_nodes_in_group("enemies"):
		n.queue_free()
	await get_tree().physics_frame
	await get_tree().physics_frame
	var d := _dummy(Vector3(3.0, 0.0, 0.0))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var before: int = Support.heli_rounds
	Support._run_heli_strike(Vector3.ZERO, true, false, 0)
	# 进场时长现在由飞行模型自己积分（螺旋切入，实测 6 秒左右），不再是一个常量，
	# 所以轮询等它打满 100 发，最多给 HELI_APPROACH_MAX + HELI_MAX_TIME + 余量。
	var deadline := Time.get_ticks_msec() + int(
		(Support.HELI_APPROACH_MAX + Support.HELI_MAX_TIME + 10.0) * 1000.0)
	while Time.get_ticks_msec() < deadline and Support.heli_rounds - before < Support.HELI_ROUNDS:
		await get_tree().create_timer(0.1).timeout
	var fired: int = Support.heli_rounds - before
	_ok("整轮打满 100 发", fired == Support.HELI_ROUNDS, "fired=%d" % fired)
	_ok("整轮里靶子真的被打到", d.hits > 0, "hits=%d" % d.hits)


## 进场途中打死炮手：扫射循环条件直接不成立，一发都不打就转离场。
func _check_gunner_exit() -> void:
	for n in get_tree().get_nodes_in_group("enemies"):
		n.queue_free()
	await get_tree().physics_frame
	await get_tree().physics_frame
	# 上一段可能还有一架正在离场的直升机，别把它的炮手当成这一架的。
	var stale: Array = get_tree().root.find_children("HeliGunner*", "", true, false)
	var before: int = Support.heli_rounds
	Support._run_heli_strike(Vector3.ZERO, true, false, 0)
	var gunner = null
	for i in 80:
		await get_tree().create_timer(0.1).timeout
		for found in get_tree().root.find_children("HeliGunner*", "", true, false):
			if not stale.has(found):
				gunner = found
				break
		if gunner != null:
			break
	_ok("gunner reachable during fly-in", gunner != null, "")
	if gunner == null:
		return
	gunner.take_hit(999.0, "torso")
	_ok("gunner killable during fly-in", Support._heli_gunner_dead(gunner), "")
	# 炮手已死：等这架飞完一整圈并离场，全程一发都不许打。
	# 进场时长由飞行模型决定，所以等到机体（连同炮手节点）真的消失为止。
	var exit_deadline := Time.get_ticks_msec() + int(
		(Support.HELI_APPROACH_MAX + Support.HELI_MAX_TIME + 40.0) * 1000.0)
	while Time.get_ticks_msec() < exit_deadline and is_instance_valid(gunner):
		await get_tree().create_timer(0.1).timeout
	_ok("dead gunner -> no rounds fired", Support.heli_rounds == before,
		"fired=%d" % (Support.heli_rounds - before))


func _dummy(pos: Vector3) -> Dummy:
	var d := Dummy.new()
	d.name = "HeliDummy"
	d.add_to_group("enemies")
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.8, 1.8, 0.8)
	shape.shape = box
	shape.position = Vector3(0.0, 0.9, 0.0)
	d.add_child(shape)
	add_child(d)
	d.global_position = pos
	return d
