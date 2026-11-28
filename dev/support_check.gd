extends Node3D

## 烟雾 / 迫击炮 / 闪光弹回归检查。
##  1) 迫击炮落点必须落在低处地面（屋顶、楼板不收），照空投那套规则。
##  2) 烟雾不穿墙：墙一侧的烟，另一侧密度必须是 0。
##  3) 闪光弹按朝向结算：正对满致盲、背对几乎无效。
##  4) 支援信标：烟标一直冒到支援抵达才淡出；红外标不冒烟、只频闪。
##
## 用法: godot --headless --path . res://dev/support_check.tscn

const GrenadeScript := preload("res://scripts/combat/grenade.gd")

var failures := 0
## 主场景实例：AI 躲避那条用例要拿 squad.enemies。
var main_ref: Node = null


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	LevelBuilder.forced_seed = 20261122
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	main_ref = main
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.2).timeout
	var level = main.get_node_or_null("Level")
	if level == null:
		_fail("没有拿到 Level")
		_finish()
		return

	_check_landing_points(level)
	await _check_smoke_blocked_by_wall()
	_check_flash_orientation()
	await _check_beacons()
	await _check_incoming_zones()
	await _check_pylon_attitude()
	await _check_heli_sounds()
	await _check_ai_evades_support()
	_finish()


## 迫击炮落点：40 次采样都不许落在 y > 2 的屋顶/楼板上。
func _check_landing_points(level) -> void:
	var high := 0
	for i in 40:
		var probe := Vector3(randf_range(-60.0, 60.0), 0.0, randf_range(-60.0, 60.0))
		var land: Vector3 = Support.call("_safe_landing_point", probe)
		if land.y > 2.0:
			high += 1
	if high == 0:
		print("SUPPORT: 迫击炮落点全部在地面 OK")
	else:
		_fail("迫击炮落点有 %d 次落在高处（y > 2）" % high)
	# 落点也不能跑到场地外
	var bounds: Rect2 = level.play_bounds
	var outside := 0
	for i in 20:
		var probe := Vector3(randf_range(-60.0, 60.0), 0.0, randf_range(-60.0, 60.0))
		var land: Vector3 = Support.call("_safe_landing_point", probe)
		if not bounds.grow(6.0).has_point(Vector2(land.x, land.z)):
			outside += 1
	if outside == 0:
		print("SUPPORT: 迫击炮落点都在场地内 OK")
	else:
		_fail("迫击炮落点有 %d 次落在场地外" % outside)


## 烟雾挡不挡墙：手工立一堵 12×5×1 的墙，烟放 +z 侧，
## 验证 -z 侧（在半径内、但隔着墙）密度是 0，同侧是正常值。
## 整组测试放在 y=300 高空：本场景同时加载了 main.tscn，原点附近的街区几何会
## 插进射线里（实测被判定成"墙两边都隔断"），高空只有这里手工立的这堵墙。
func _check_smoke_blocked_by_wall() -> void:
	const SKY_Y := 300.0
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(12.0, 5.0, 1.0)
	shape.shape = box
	wall.add_child(shape)
	add_child(wall)
	wall.global_position = Vector3(0, SKY_Y + 2.0, 0)
	# 刚 add_child 的碰撞体要到下一次物理帧才进 space，先等两帧再打射线
	await get_tree().physics_frame
	await get_tree().physics_frame

	# 烟心在墙的 +z 侧 3 米，半径 8 米
	SmokeField.register(Vector3(0, SKY_Y + 0.1, 3.0), 8.0, 60.0)
	var same_side := SmokeField.density_at(Vector3(0, SKY_Y + 0.1, 6.0))
	var other_side := SmokeField.density_at(Vector3(0, SKY_Y + 0.1, -3.0))
	if same_side > 0.2 and other_side <= 0.01:
		print("SUPPORT: 烟雾不穿墙 OK（同侧 %.2f / 墙后 %.2f）" % [same_side, other_side])
	else:
		_fail("烟雾穿墙（同侧 %.2f / 墙后 %.2f）" % [same_side, other_side])
	# 视线判定同样要认墙
	if SmokeField.blocks_segment(Vector3(0, SKY_Y + 1.0, -6.0), Vector3(0, SKY_Y + 1.0, 6.0)):
		_fail("隔墙的视线被烟挡住了（应该看得见）")
	else:
		print("SUPPORT: 隔墙视线不被烟挡 OK")


## 闪光弹按朝向结算：正对满效果、侧对减半、背对无效。
func _check_flash_orientation() -> void:
	var grenade = GrenadeScript.new()
	grenade.position = Vector3(0, 1, 0)
	add_child(grenade)
	grenade.global_position = Vector3(0, 1, 0)

	var target := Node3D.new()
	add_child(target)
	target.global_position = Vector3(0, 1, 5)
	# 目标在 +z 侧、闪光在原点：前向是 -Z，rotation.y=0 时正好指向闪光 → 正对。
	target.rotation.y = 0.0
	var front: float = grenade.call("_flash_view_factor", target)
	# 转 90°：前向朝 +x，与闪光方向垂直 → 侧对。
	target.rotation.y = PI * 0.5
	var side: float = grenade.call("_flash_view_factor", target)
	# 再转 90°：前向朝 +z，完全背对闪光。
	target.rotation.y = PI
	var back: float = grenade.call("_flash_view_factor", target)
	if front > 0.95 and side > 0.1 and side < front and back <= 0.05:
		print("SUPPORT: 闪光按朝向结算 OK（正对 %.2f / 侧对 %.2f / 背对 %.2f）" % [
			front, side, back])
	else:
		_fail("闪光朝向判定异常（正对 %.2f / 侧对 %.2f / 背对 %.2f）" % [front, side, back])
	grenade.queue_free()
	target.queue_free()


## 支援信标回归：
##  1) 烟标落地即持续发烟，3 秒后（旧实现 2.6 秒就停）仍在冒；
##  2) 真正呼叫一次迫击炮，前摇结束时信标开始淡出（而不是瞬间消失）；
##  3) 红外标里没有任何粒子节点（"不会有烟雾"），灯却是脉动的。
func _check_beacons() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		scene = get_tree().root
	var pos := Vector3(7.0, 0.2, 7.0)
	var smoke := MarkerBeacon.spawn(scene, pos, "mortar", Color(1.0, 0.72, 0.22), "smoke")
	if smoke == null:
		_fail("烟标没有生成")
		return
	if smoke.is_emitting() and not smoke.is_fading():
		print("SUPPORT: 烟标落地即持续发烟 OK")
	else:
		_fail("烟标落地没有持续发烟")
	await get_tree().create_timer(3.0).timeout
	if is_instance_valid(smoke) and smoke.is_emitting():
		print("SUPPORT: 烟标 3 秒后仍在冒（不再 2.6 秒就散） OK")
	else:
		_fail("烟标不到 3 秒就断了")
	# 真叫一发迫击炮：前摇 4.5 秒后支援到场，信标开始淡出。
	Support.request_support("mortar", pos, false)
	await get_tree().create_timer(float(Support.MORTAR_DELAY) + 0.8).timeout
	if is_instance_valid(smoke) and smoke.is_fading() and not smoke.is_emitting():
		print("SUPPORT: 支援抵达后烟标停发并淡出 OK")
	else:
		_fail("支援抵达后烟标状态不对（exists=%s fading=%s emitting=%s）" % [
			str(is_instance_valid(smoke)),
			str(is_instance_valid(smoke) and smoke.is_fading()),
			str(is_instance_valid(smoke) and smoke.is_emitting())])

	# 红外标：一个粒子都不许有，但灯要一闪一闪。
	var strobe := MarkerBeacon.spawn(scene, pos + Vector3(3.0, 0.0, 0.0), "missile",
		Color(1.0, 0.20, 0.16), "strobe")
	if strobe == null:
		_fail("红外标没有生成")
		return
	var particles := strobe.find_children("*", "GPUParticles3D", true, false)
	if particles.is_empty():
		print("SUPPORT: 红外标没有烟（0 个粒子节点） OK")
	else:
		_fail("红外标里还有 %d 个粒子节点" % particles.size())
	var lamp := strobe.get_node_or_null("StrobeLight") as OmniLight3D
	if lamp == null:
		_fail("红外标没有频闪灯")
		return
	var peak := 0.0
	var low := 999.0
	for _i in 30:
		peak = maxf(peak, lamp.light_energy)
		low = minf(low, lamp.light_energy)
		await get_tree().create_timer(0.05).timeout
	if peak > 3.0 and low < 1.0:
		print("SUPPORT: 红外标只闪不冒烟 OK（亮 %.1f / 暗 %.1f）" % [peak, low])
	else:
		_fail("红外标没有闪烁（亮 %.1f / 暗 %.1f）" % [peak, low])
	strobe.begin_fade()
	if strobe.is_fading():
		print("SUPPORT: 红外标抵达后淡出 OK")
	else:
		_fail("红外标不会淡出")
	strobe.queue_free()


func _fail(message: String) -> void:
	push_error("SUPPORT: " + message)
	failures += 1


func _finish() -> void:
	print("SUPPORT: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)

## ---- 本轮新增：支援信标、侧飞姿态、舱门机枪手、AI 躲支援 -------------------

## 支援投掷物 → AI 跑位：danger_spot 必须覆盖落点圈，圈外返回零，
## 前摇 + 宽限过后自动过期（否则敌人会对着已经散掉的烟一直跑）。
func _check_incoming_zones() -> void:
	Support.reset_cooldowns()
	var origin := Vector3(12.0, 0.1, -8.0)
	Support.request_support("missile", origin, false)
	if Support.incoming_count() <= 0:
		_fail("呼叫导弹后没有登记 incoming 落点")
		return
	var inside: Vector3 = Support.danger_spot(origin + Vector3(3.0, 0.0, 0.0))
	var outside: Vector3 = Support.danger_spot(origin + Vector3(60.0, 0.0, 0.0))
	if inside.distance_to(origin) < 0.5:
		print("SUPPORT: AI 能看到落点圈内的支援 OK")
	else:
		_fail("圈内查询没有返回落点：%s" % str(inside))
	if outside == Vector3.ZERO:
		print("SUPPORT: 圈外不触发躲避 OK")
	else:
		_fail("圈外也报危险：%s" % str(outside))
	# 前摇 7 秒 + 宽限 2.5 秒，之后必须过期。
	await get_tree().create_timer(Support.LEAD_TIMES["missile"] + Support.INCOMING_GRACE + 0.6).timeout
	if Support.incoming_count() == 0:
		print("SUPPORT: 落点过期后自动清除 OK")
	else:
		_fail("支援落地后落点还留在表里：%d" % Support.incoming_count())


## 盘旋姿态必须真的是"侧飞"：桨盘倒向圆心、机头沿切线（不指着圆心）。
func _check_pylon_attitude() -> void:
	var center := Vector3(0.0, 0.1, 0.0)
	Support._run_heli_strike(center, true, false, 0)
	# 机体直接挂在场景根下（不再有 SupportHeliOrbit 转轴），且进场时长由飞行模型决定，
	# 所以这里轮询：找到机体后等它真的贴住盘旋圆（水平距圆心进 15±3 米）再取姿态。
	var heli: Node3D = null
	var deadline := Time.get_ticks_msec() + 45000
	while Time.get_ticks_msec() < deadline:
		await get_tree().create_timer(0.1).timeout
		heli = get_tree().current_scene.find_child("SupportHeli", true, false) as Node3D
		if heli == null:
			continue
		var flat := Vector2(heli.global_position.x - center.x,
			heli.global_position.z - center.z).length()
		if absf(flat - Support.HELI_ORBIT) <= 3.0 and heli.global_position.y < Support.HELI_ALTITUDE + 4.0:
			break
		heli = null
	if heli == null:
		_fail("没找到进入盘旋的 SupportHeli")
		return
	# 刚贴圆时坡度还在从 0 爬到 29°（BANK_BLEND 8/秒），等它稳下来再量姿态。
	await get_tree().create_timer(1.2).timeout
	heli = get_tree().current_scene.find_child("SupportHeli", true, false) as Node3D
	if heli == null:
		_fail("盘旋中机体提前消失")
		return
	var up := heli.global_basis.y
	var nose := -heli.global_basis.z
	var inward := center - heli.global_position
	inward.y = 0.0
	inward = inward.normalized()
	var bank_deg := rad_to_deg(acos(clampf(up.dot(Vector3.UP), -1.0, 1.0)))
	if up.dot(inward) > 0.25:
		print("SUPPORT: 盘旋桨盘倒向圆心 OK（坡度 %.0f°）" % bank_deg)
	else:
		_fail("盘旋没有向内压坡度（up·inward=%.2f，坡度 %.0f°）" % [up.dot(inward), bank_deg])
	if absf(nose.dot(inward)) < 0.35:
		print("SUPPORT: 机头沿切线（侧飞）OK（机头·圆心=%.2f）" % nose.dot(inward))
	else:
		_fail("机头仍指向圆心，是机炮姿态不是侧飞（机头·圆心=%.2f）" % nose.dot(inward))
	# 两侧舱门各一套机枪手：炮塔节点带 L/R 后缀，枪口在炮塔局部 -Z 1.35 米。
	for suffix in ["L", "R"]:
		var gun := heli.get_node_or_null("HeliDoorGun" + suffix) as Node3D
		if gun == null:
			_fail("机体上没有 HeliDoorGun" + suffix)
		elif gun.get_node_or_null("MuzzleFlash") == null:
			_fail("HeliDoorGun" + suffix + " 上缺少 MuzzleFlash")
		elif heli.get_node_or_null("HeliGunner" + suffix) == null:
			_fail("机体上没有 HeliGunner" + suffix)
		else:
			var muzzle: Vector3 = Support._heli_muzzle_pos(gun)
			print("SUPPORT: 舱门机枪手节点 %s OK（枪口距炮塔 %.2f 米）"
				% [suffix, muzzle.distance_to(gun.global_position)])
	if is_instance_valid(heli):
		heli.queue_free()


## 机枪声与破空声的素材必须真的在，且擦身而过的子弹会给玩家加压制。
func _check_heli_sounds() -> void:
	if Sfx.stream_for("m249") != null:
		print("SUPPORT: 舱门机枪开火声素材 OK")
	else:
		_fail("缺少 m249 开火声")
	if Sfx.stream_for("whiz") != null:
		print("SUPPORT: 破空声素材 OK")
	else:
		_fail("缺少 whiz 破空声")
	var player_node = get_tree().get_first_node_in_group("player")
	if player_node == null:
		_fail("场上没有 player，无法测破空声")
		return
	var before: float = float(player_node.get("suppression"))
	# 一条贴着玩家 1 米擦过去的弹道：从玩家前方 8 米打到身后 8 米。
	var eye: Vector3 = player_node.global_position + Vector3(0, 1.1, 0)
	var from := eye + Vector3(0.0, 0.0, 8.0)
	var to := eye + Vector3(1.0, 0.0, -8.0)
	await Support._whiz_past_player(from, to, 850.0)
	var after: float = float(player_node.get("suppression"))
	if after > before:
		print("SUPPORT: 擦身而过的子弹触发压制+破空声 OK（%.0f → %.0f）" % [before, after])
	else:
		_fail("近距离掠过没有加压制（%.0f → %.0f）" % [before, after])

## AI 真的会躲支援：把一名活着的敌人放进支援落点圈，呼叫导弹后它必须往外跑。
func _check_ai_evades_support() -> void:
	if main_ref == null:
		_fail("没有 main 引用，测不了 AI 躲避")
		return
	var squad = main_ref.get("squad")
	if squad == null:
		_fail("没有 squad")
		return
	var victim = null
	for e in squad.enemies:
		if not is_instance_valid(e):
			continue
		if e.has_method("is_dead") and e.is_dead():
			continue
		victim = e
		break
	if victim == null:
		_fail("场上没有活着的敌人")
		return
	# 落点就设在它脚下：圈心 = 它现在站的位置。
	var zone: Vector3 = victim.global_position
	var start_dist := 0.0
	Support.request_support("missile", zone, false)
	# 导弹前摇 7 秒：量 2.4 秒与 5.5 秒两个点，看它是"动了一下"还是"真的在跑"。
	await get_tree().create_timer(2.4).timeout
	if not is_instance_valid(victim):
		_fail("敌人在测躲避时消失了")
		return
	var early: float = victim.global_position.distance_to(zone)
	await get_tree().create_timer(3.1).timeout
	if not is_instance_valid(victim):
		_fail("敌人在测躲避时消失了")
		return
	var away: float = victim.global_position.distance_to(zone)
	if away > 2.5 and away > early:
		print("SUPPORT: 敌人发现支援落点后往外跑 OK（2.4 秒 %.1f 米 → 5.5 秒 %.1f 米）" % [early, away])
	else:
		_fail("敌人没有躲开支援落点（2.4 秒 %.1f 米 / 5.5 秒 %.1f 米）" % [early, away])
	start_dist = away
