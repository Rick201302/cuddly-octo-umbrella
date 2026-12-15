extends Node
## AI 战术升级回归自检：A 枪声唤醒 / B pair 互斥 / C 弹道解算 / D 第二威胁。
## 用法：godot --headless --path . res://dev/ai_tactics_check.tscn

var _fail := 0

class FakeRemote extends Node3D:
	var dead := false
	func is_alive() -> bool:
		return not dead

func _ready() -> void:
	GameState.skip_save_load = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(1.0).timeout
	var squad: Squad = main.get_node_or_null("Squad")
	var player: Player = main.get_node_or_null("Player")
	if squad == null or player == null or squad.enemies.size() < 2:
		print("AI_TACTICS: FAIL (场景没准备好)")
		get_tree().quit(1)
		return
	var actors: Array = []
	for e in squad.enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if actors.size() < 2:
			actors.append(e)
		e.set_physics_process(false)
		e.set_process(false)
	if actors.size() < 2:
		print("AI_TACTICS: FAIL (活着的敌人不足 2 个)")
		get_tree().quit(1)
		return
	var a: EnemyAgent = actors[0]
	var b: EnemyAgent = actors[1]
	player.set_physics_process(false)
	_test_shot_event(squad, a, b)
	_test_pair(squad, a, b, player)
	await _test_ballistic(a, b, player, main)
	await _test_threat2(a, player, main)
	print("AI_TACTICS: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)

func _ok(label: String, cond: bool, detail := "") -> void:
	if cond:
		print("AI_TACTICS: %s OK%s" % [label, (" (%s)" % detail) if detail != "" else ""])
	else:
		print("AI_TACTICS: %s FAIL %s" % [label, detail])
		_fail += 1

## A：枪声事件限流 + 过期 + 队友听觉唤醒。
func _test_shot_event(squad: Squad, a: EnemyAgent, b: EnemyAgent) -> void:
	squad.shot_time = -1000.0
	squad.note_shot(a, a.global_position)
	var ev: Dictionary = squad.get_recent_shot(1.0)
	_ok("枪声事件记录", not ev.is_empty() and ev.has("pos"))
	var t1: float = squad.shot_time
	squad.note_shot(b, b.global_position)
	_ok("枪声限流 0.5s", squad.shot_time == t1)
	squad.shot_time -= 2.0
	_ok("枪声过期清空", squad.get_recent_shot(1.0).is_empty())
	squad.shot_time = -1000.0
	squad.note_shot(a, a.global_position)
	b.can_see_player = false
	b._hearing_timer = 0.0
	b._heard_pos = Vector3.ZERO
	b.global_position = a.global_position + Vector3(10, 0, 0)
	b._update_hearing(0.2)
	_ok("队友枪声写入听觉记忆", b._heard_pos != Vector3.ZERO and b.last_seen_time > 0.0,
		"heard=%s" % str(b._heard_pos))

## B：pair 到位互斥 + 超时回退 + 单人放行。
func _test_pair(squad: Squad, a: EnemyAgent, b: EnemyAgent, player: Player) -> void:
	squad._advance_pairs = [[a, b]]
	squad._pair_mover_state.clear()
	a.global_position = player.global_position + Vector3(5, 0, 0)
	b.global_position = player.global_position + Vector3(15, 0, 0)
	var m1: bool = squad.advance_pair_mover(a)
	var m2: bool = squad.advance_pair_mover(b)
	_ok("pair 初始只一人冲", m1 != m2, "a=%s b=%s" % [m1, m2])
	squad.note_pair_arrived(a)
	var m3: bool = squad.advance_pair_mover(a)
	var m4: bool = squad.advance_pair_mover(b)
	_ok("到位后换人", m3 != m4 and m4 == true, "a=%s b=%s" % [m3, m4])
	for k in squad._pair_mover_state:
		squad._pair_mover_state[k]["start"] -= 7.0
	var m5: bool = squad.advance_pair_mover(a)
	var m6: bool = squad.advance_pair_mover(b)
	_ok("超时强制换人", m5 != m6, "a=%s b=%s" % [m5, m6])
	squad._advance_pairs = [[a]]
	squad._pair_mover_state.clear()
	_ok("单人 pair 放行", squad.advance_pair_mover(a) == true)
	squad._advance_pairs = []
	squad._pair_mover_state.clear()

## C：真实 _launch_grenade 弹道 + frag 避队友。
func _test_ballistic(a: EnemyAgent, b: EnemyAgent, player: Player, main: Node) -> void:
	a.global_position = Vector3(0, 0.1, 0)
	a.rotation.y = 0.0
	var parent: Node = a.squad.get_parent() if a.squad != null else main
	# 验证项目默认重力。
	var g: float = ProjectSettings.get_setting("physics/3d/default_gravity", 9.8)
	_ok("项目重力=9.8", absf(g - 9.8) < 0.01, "g=%.2f" % g)
	# 对 6/15/30m 目标调真实 _launch_grenade，取生成的 Grenade 验证初速符合弹道。
	for dist: float in [6.0, 15.0, 30.0]:
		var eye := a.global_position + Vector3(0, 1.4, 0)
		var target := eye + Vector3(0, 0, -dist)
		target.y = 0.4
		var before_count: int = parent.get_child_count()
		a._launch_grenade("frag", target, 70.0)
		var after_count: int = parent.get_child_count()
		if after_count <= before_count:
			_ok("弹道 %dm 生成手雷" % int(dist), false, "无子节点增加")
			continue
		var grenade: Grenade = parent.get_child(after_count - 1) as Grenade
		_ok("弹道 %dm 生成真实手雷" % int(dist), grenade != null)
		if grenade == null:
			continue
		# 不只看初速：等待 Godot 真实物理帧，以相邻帧插值求降到目标高度的落点。
		# 关碰撞只隔离外弹道；撞墙/掩体会改变落点是另一回事，不应混进这组误差。
		grenade.collision_mask = 0
		var landing: Dictionary = await _measure_landing(grenade, target)
		var err_xz := float(landing.get("err_xz", 999.0))
		var actual: Vector3 = landing.get("pos", Vector3.ZERO)
		_ok("弹道 %dm 物理落点误差<=0.35m" % int(dist), bool(landing.get("ok", false)) and err_xz <= 0.35,
			"落点=%s 期望=%s 水平误差=%.3fm" % [str(actual), str(target), err_xz])
		if is_instance_valid(grenade):
			grenade.queue_free()
	# 避队友必须真的完成一次破片投掷，不能把「条件未满足而没扔」误判为通过。
	# 固定随机序列保证 sapper 这一次掷出 frag；结果仍由真实消耗与冷却验证。
	b.global_position = Vector3(0, 0.1, -10)
	a.global_position = Vector3(0, 0.1, 0)
	a.can_see_player = true
	a._sight_target = player
	player.global_position = Vector3(0, 0.1, -10)
	a._grenade_cooldown = 0.0
	a.grenades = 3
	a._hidden_time = 0.0
	var saved_kind: String = a.kind
	a.kind = "sapper"
	# 固定随机序列，让这次真实决策落入 frag 分支；断言具体冷却与配额，不能把闪光/烟雾误当成破片。
	seed(42)
	var before_cancel: int = parent.get_child_count()
	a._try_throw_grenade()
	# b 在落点 3m 内 → 应取消并只进 2 秒短冷却：不扣破片、不生成抛掷物。
	_ok("frag 落点避队友取消", is_equal_approx(a._grenade_cooldown, 2.0) and a.grenades == 3 and parent.get_child_count() == before_cancel,
		"cd=%.1f grenades=%d 新抛掷物=%d" % [a._grenade_cooldown, a.grenades, parent.get_child_count() - before_cancel])
	# 队友移开后可投，且确实消耗一颗破片（sapper 冷却 4.5 秒）。
	b.global_position = Vector3(20, 0.1, 20)
	a._grenade_cooldown = 0.0
	seed(42)
	a._try_throw_grenade()
	_ok("队友移开后可投真实破片", a.grenades == 2 and is_equal_approx(a._grenade_cooldown, 4.5) and parent.get_child_count() == before_cancel + 1,
		"grenades=%d cd=%.1f 新抛掷物=%d" % [a.grenades, a._grenade_cooldown, parent.get_child_count() - before_cancel])
	a.kind = saved_kind

## D：第二威胁来源 + remote_players 过滤。
## 等真实物理帧直到手雷下降到目标高度，用前后两帧插值得到落点（不自己模拟运动）。
func _measure_landing(grenade: Grenade, target: Vector3, max_frames := 180) -> Dictionary:
	var prev := grenade.global_position
	for i in range(max_frames):
		await get_tree().physics_frame
		if not is_instance_valid(grenade):
			return {"ok": false, "err_xz": 999.0, "pos": prev}
		var cur := grenade.global_position
		if cur.y <= target.y and prev.y > target.y:
			var k := clampf((prev.y - target.y) / maxf(prev.y - cur.y, 0.000001), 0.0, 1.0)
			var pt := prev.lerp(cur, k)
			return {"ok": true, "err_xz": Vector2(pt.x - target.x, pt.z - target.z).length(), "pos": pt}
		prev = cur
	return {"ok": false, "err_xz": 999.0, "pos": prev}


func _test_threat2(a: EnemyAgent, player: Player, main: Node) -> void:
	var remote_pos := player.global_position + Vector3(10, 0, 5)
	# 无 remote_players → ZERO（场景里的己方队友不算）。
	var t2: Vector3 = a._second_threat_pos(player.global_position, a.global_position)
	_ok("无联机队友 threat2=ZERO", t2 == Vector3.ZERO, "t2=%s" % str(t2))
	var fake := FakeRemote.new()
	fake.add_to_group("remote_players")
	add_child(fake)
	fake.global_position = remote_pos
	var t3: Vector3 = a._second_threat_pos(player.global_position, a.global_position)
	_ok("有联机队友取到位置", t3 != Vector3.ZERO and t3.distance_to(fake.global_position) < 0.05,
		"t3=%s" % str(t3))
	# 阵亡、贴着主玩家、贴着自己，都不能算独立侧翼火力点。
	fake.dead = true
	_ok("死亡的联机队友不计入", a._second_threat_pos(player.global_position, a.global_position) == Vector3.ZERO)
	fake.dead = false
	fake.global_position = player.global_position + Vector3(1, 0, 1)
	_ok("距主玩家<=3m 不算独立威胁", a._second_threat_pos(player.global_position, a.global_position) == Vector3.ZERO)
	fake.global_position = a.global_position + Vector3(1, 0, 0)
	_ok("距自己<=5m 不参与掩体评分", a._second_threat_pos(player.global_position, a.global_position) == Vector3.ZERO)
	fake.global_position = remote_pos
	# _cover_job 快照输出 threat2_pos。
	var snap := {"covers": PackedVector3Array(), "player_pos": Vector3.ZERO,
		"my_pos": Vector3.ZERO, "anchor": Vector3.ZERO, "anchor_dist": 0.0,
		"flank_pos": Vector3.ZERO, "flanking": false, "holding": false,
		"has_cover": false, "cover_target": Vector3.ZERO, "preferred_range": 18.0,
		"order": 0, "has_partner": false, "partner_bearing": 0.0,
		"mate_covers": PackedVector3Array(), "threat2_pos": Vector3(1, 2, 3)}
	var out := {}
	EnemyAgent._cover_job(snap, out)
	_ok("cover_job 输出 threat2", out.has("threat2_pos") and out["threat2_pos"] == Vector3(1, 2, 3))
	# 真实物理射线评分：孤立坐标原点附近的地图远离战局，方便隔离变量。
	var p := Vector3(300.0, 0.1, 0.0)
	var sec := Vector3(306.0, 0.1, 6.0)
	var cand_a := Vector3(302.0, 0.1, 0.0)
	var cand_b := Vector3(302.0, 0.1, 4.0)
	# W1 挡住主玩家到两个候选；W2 只挡住联机队友到 A 的线，不挡到 B 的线。
	var w1 := _add_test_wall(main, Vector3(301.0, 1.0, 1.0), Vector3(0.3, 4.0, 10.0))
	var w2 := _add_test_wall(main, Vector3(304.0, 1.0, 3.0), Vector3(0.3, 4.0, 0.8))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var ok_geo: bool = a._is_occluded(p, cand_a) and a._is_occluded(p, cand_b) \
		and a._is_occluded(sec, cand_a) and not a._is_occluded(sec, cand_b)
	_ok("测试墙射线隔离：主威胁挡双点，侧翼只挡A", ok_geo,
		"P>A=%s P>B=%s T>A=%s T>B=%s" % [str(a._is_occluded(p, cand_a)), str(a._is_occluded(p, cand_b)), str(a._is_occluded(sec, cand_a)), str(a._is_occluded(sec, cand_b))])
	var old_result: Dictionary = a._cover_result
	var old_has: bool = a.has_cover
	var old_target: Vector3 = a.cover_target
	# 两边都只被主玩家挡住时，基础分高的 B 胜；侧翼挡住 A 时 A 加 40 反超。
	a._cover_result = {"cands": [[0.0, 0, cand_a], [20.0, 1, cand_b]], "player_pos": p, "threat2_pos": Vector3.ZERO}
	a._apply_cover_result()
	var without_second: Vector3 = a.cover_target
	a._cover_result = {"cands": [[0.0, 0, cand_a], [20.0, 1, cand_b]], "player_pos": p, "threat2_pos": sec}
	a._apply_cover_result()
	var with_second: Vector3 = a.cover_target
	_ok("无侧翼按基础分选B，有侧翼遮挡+40选A", without_second.is_equal_approx(cand_b) and with_second.is_equal_approx(cand_a),
		"无侧翼=%s 有侧翼=%s" % [str(without_second), str(with_second)])
	a._cover_result = old_result
	a.has_cover = old_has
	a.cover_target = old_target
	for wall in [w1, w2]:
		wall.queue_free()
	fake.remove_from_group("remote_players")
	fake.queue_free()

func _add_test_wall(parent: Node, center: Vector3, size: Vector3) -> StaticBody3D:
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	wall.add_child(shape)
	parent.add_child(wall)
	wall.global_position = center
	return wall
