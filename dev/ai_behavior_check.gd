extends Node

## AI 行为自检：验证"更聪明"的那几条改动真的生效，并防止以后被改回去。
##  1. 队友挡枪线：识别 + 不开火 + 侧移让位
##  2. 开火射线必须能被队友/替身挡住（mask 含第 4 层）
##  3. 提前量：移动目标有补正、上限生效、静止目标为 0
##  4. 目标存活判定：本机玩家倒下后不再被当成唯一目标
##  5. 卡墙脱困：想走却走不动才触发，站定对射不触发
##  6. 投雷路径：面朝实墙时取消投掷
##  7. 搜索队列：沿玩家消失方向补点
##  8. GOAP 多目标：残血先撤 / 无掩体不掉回巡逻 / 对手残血改补刀
##  9. 撤退：落点离玩家更远、且会喊队友掩护
## 用法: godot --headless --path . res://dev/ai_behavior_check.tscn

var _fail := 0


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
	var level = main.get_node_or_null("Level")
	if squad == null or player == null or squad.enemies.size() < 2 or level == null:
		print("AI_BEHAVIOR: FAIL (场景没准备好)")
		get_tree().quit(1)
		return

	# 只留两个敌人当演员，其余停掉，避免它们乱跑影响射线与位置断言。
	var actors: Array = []
	for e in squad.enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if actors.size() < 2:
			actors.append(e)
			e.set_physics_process(false)
			e.set_process(false)
		else:
			e.set_physics_process(false)
			e.set_process(false)
	if actors.size() < 2:
		print("AI_BEHAVIOR: FAIL (活着的敌人不足 2 个)")
		get_tree().quit(1)
		return
	var shooter: EnemyAgent = actors[0]
	var mate: EnemyAgent = actors[1]

	# 玩家也停掉物理：位置由测试摆，不要被重力/输入带走。
	player.set_physics_process(false)

	await _test_block(shooter, mate, player, main)
	await _test_lead(shooter, player)
	_test_live_target(shooter, player)
	_test_unstick(shooter)
	await _test_throw(shooter, player, main)
	_test_search(shooter)
	_test_goap(shooter)
	_test_retreat(shooter, mate, player, squad)
	await _test_live_combat(squad, player)

	print("AI_BEHAVIOR: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


## 真打一局：放开全部敌人跑 12 秒，确认新的开火链路（队友挡枪 / 提前量 /
## 联机目标分支）在真实物理帧里不报错，而且人确实在动、确实在开枪。
func _test_live_combat(squad: Squad, player: Player) -> void:
	# 玩家放到第一个活敌人前方 8m（而非固定场地中心），确保 12 秒内进入视线/射程。
	# 敌人出生点离中心≥45m，放中心会导致巡逻速度走不到→fired=0 的 flaky。
	GameState.test_invincible = true
	player.set_physics_process(true)
	var anchor_enemy: EnemyAgent = null
	for e in squad.enemies:
		if is_instance_valid(e) and not e.is_dead():
			anchor_enemy = e
			break
	if anchor_enemy != null:
		player.global_position = anchor_enemy.global_position + Vector3(0, 0, -8)
		anchor_enemy.rotation.y = 0.0
		anchor_enemy.reloading = false
		anchor_enemy._reload_timer = 0.0
	else:
		player.global_position = Vector3(0, 0.2, 0)
	player.velocity = Vector3.ZERO
	var start_pos: Dictionary = {}
	var start_ammo: Dictionary = {}
	for e in squad.enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		e.set_physics_process(true)
		e.set_process(true)
		start_pos[e] = e.global_position
		start_ammo[e] = e.ammo
	await get_tree().create_timer(12.0).timeout

	var moved := 0
	var fired := 0
	var broken := 0
	for e in squad.enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if e.global_position.is_finite() == false:
			broken += 1
			continue
		if e.global_position.distance_to(start_pos[e]) > 1.0:
			moved += 1
		if e.ammo != start_ammo[e] or e.reloading or e._last_shot_time > 0.0:
			fired += 1
	_ok("实战 12 秒无人形崩坏", broken == 0, "坏=%d" % broken)
	_ok("实战中敌人会移动", moved > 0, "移动=%d" % moved)
	_ok("实战中敌人会开枪", fired > 0, "开过火=%d" % fired)
	GameState.test_invincible = false


func _ok(label: String, cond: bool, detail := "") -> void:
	if cond:
		print("AI_BEHAVIOR: %s OK%s" % [label, (" (%s)" % detail) if detail != "" else ""])
	else:
		print("AI_BEHAVIOR: %s FAIL %s" % [label, detail])
		_fail += 1


## 队友站在枪线上：能识别、这一发不打、并给出侧移方向。
func _test_block(shooter: EnemyAgent, mate: EnemyAgent, player: Player, main: Node) -> void:
	shooter.global_position = Vector3(0, 0.1, 0)
	shooter.rotation.y = 0.0
	shooter.velocity = Vector3.ZERO
	shooter._sight_target = null
	# 部署后敌人可能已打空在换弹；清掉换弹状态，否则 _fire_round 直接 return。
	shooter.reloading = false
	shooter._reload_timer = 0.0
	shooter._burst_left = 0
	var eye := shooter.global_position + Vector3(0, 1.4, 0)
	var forward := Vector3(0, 0, -1)
	var target := eye + forward * 12.0
	mate.global_position = eye + forward * 4.0 - Vector3(0, 0.9, 0)
	mate.velocity = Vector3.ZERO
	mate.collision_layer = 4
	mate.force_update_transform()
	await get_tree().physics_frame
	await get_tree().physics_frame

	var blocker := shooter._blocking_ally(eye, target)
	_ok("队友挡枪识别", blocker == mate, "命中=%s" % (blocker.name if blocker != null else "无"))

	var ammo_before := shooter.ammo
	shooter._fire_round(target, 1.0)
	_ok("队友挡枪时不开火", shooter.ammo == ammo_before,
		"弹 %d -> %d" % [ammo_before, shooter.ammo])

	# 连挡三枪之后应该给出侧移意图，而不是一直站着不打。
	shooter._note_blocked_shot(eye, target, mate.global_position)
	shooter._note_blocked_shot(eye, target, mate.global_position)
	shooter._note_blocked_shot(eye, target, mate.global_position)
	_ok("被挡枪后侧移让位", shooter._block_shift_timer > 0.0,
		"t=%.2f dir=%s" % [shooter._block_shift_timer, str(shooter._block_shift_dir)])

	# 队友让开：射线放行，弹匣正常消耗，且开火射线包含第 4 层（人和替身能挡弹）。
	mate.global_position = eye + forward * 4.0 + Vector3(0, 0, 0) + Vector3(6, 0, 0)
	mate.global_position.y = 0.1
	mate.force_update_transform()
	await get_tree().physics_frame
	var blocker2 := shooter._blocking_ally(eye, target)
	_ok("队友让开后放行", blocker2 == null)
	shooter.ammo = 30
	shooter._fire_round(target, 1.0)
	_ok("开火射线包含队友层", shooter._shot_query != null \
		and (shooter._shot_query.collision_mask & 4) != 0,
		"mask=%d" % (shooter._shot_query.collision_mask if shooter._shot_query != null else -1))
	_ok("放行后正常消耗弹药", shooter.ammo == 29, "ammo=%d" % shooter.ammo)


## 提前量：有速度才有补正，且不超过上限。
func _test_lead(shooter: EnemyAgent, player: Player) -> void:
	shooter._sight_target = null
	var eye := shooter.global_position + Vector3(0, 1.4, 0)
	var target := eye + Vector3(0, 0, -20)

	player.velocity = Vector3.ZERO
	_ok("静止目标不补提前量", shooter._lead_shift(target, eye, 20.0) == Vector3.ZERO)

	player.velocity = Vector3(4.0, 0.0, 0.0)
	var shift := shooter._lead_shift(target, eye, 20.0)
	_ok("移动目标有提前量", shift.length() > 0.01 and shift.x > 0.0,
		"shift=%s" % str(shift))

	# 极快横移必须被上限截断，不能把枪口甩到天上去。
	player.velocity = Vector3(400.0, 0.0, 0.0)
	var capped := shooter._lead_shift(target, eye, 20.0)
	_ok("提前量有上限", capped.length() <= EnemyAgent.LEAD_MAX + 0.001,
		"%.2f <= %.2f" % [capped.length(), EnemyAgent.LEAD_MAX])
	player.velocity = Vector3.ZERO


## 本机玩家倒下后：没有替身就返回 null，不会拿尸体当目标继续打。
func _test_live_target(shooter: EnemyAgent, player: Player) -> void:
	shooter._sight_target = null
	_ok("活着的玩家被当成目标", shooter._live_target_body() == player)
	var blood := player.blood
	player.blood = 0.0
	_ok("玩家倒下后没有活目标", shooter._live_target_body() == null)
	player.blood = blood


## 卡墙脱困：只有"想走却走不动"才触发；站定不触发。
func _test_unstick(shooter: EnemyAgent) -> void:
	shooter._unstick_timer = 0.0
	shooter._stuck_timer = 0.0
	shooter._nav_target = Vector3.ZERO
	shooter._nav_want_speed = 0.0
	shooter.velocity = Vector3.ZERO
	for i in 80:
		shooter._check_stuck(0.02)
	_ok("站定不算卡住", shooter._unstick_timer == 0.0 and shooter._stuck_timer == 0.0)

	shooter._nav_want_speed = 3.0
	shooter.velocity = Vector3.ZERO
	for i in 80:
		shooter._check_stuck(0.02)
		if shooter._unstick_timer > 0.0:
			break
	_ok("想走不动触发脱困", shooter._unstick_timer > 0.0 and shooter._nav_target == Vector3.INF,
		"unstick=%.2f nav=%s" % [shooter._unstick_timer, str(shooter._nav_target)])
	shooter._unstick_timer = 0.0
	shooter._stuck_timer = 0.0
	shooter._nav_want_speed = 0.0


## 投雷路径：面朝一堵实墙时必须取消投掷，不能一颗颗往墙上甩。
func _test_throw(shooter: EnemyAgent, player: Player, main: Node) -> void:
	shooter.global_position = Vector3(0, 0.1, 0)
	shooter.rotation.y = 0.0
	player.global_position = shooter.global_position + Vector3(0, 0, -3.0)
	await get_tree().process_frame

	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(6.0, 4.0, 0.6)
	shape.shape = box
	wall.add_child(shape)
	main.add_child(wall)
	wall.global_position = shooter.global_position + Vector3(0, 2.0, -1.6)
	await get_tree().process_frame

	_ok("面朝实墙时取消投雷", shooter._throw_path_blocked())

	wall.queue_free()
	await get_tree().process_frame
	# 地图本身可能在这两个点之间还有墙：那种情况只记录跳过，不算失败。
	if shooter._throw_path_blocked():
		print("AI_BEHAVIOR: 开阔投掷 SKIP（地形本身遮挡）")
	else:
		print("AI_BEHAVIOR: 开阔投掷 OK")


## 搜索队列：玩家跑着消失时，队列里要出现沿逃跑方向的补点。
func _test_search(shooter: EnemyAgent) -> void:
	shooter.last_seen_pos = shooter.global_position + Vector3(0, 1.0, -6.0)
	shooter._observed_player_vel = Vector3(4.0, 0.0, 0.0)
	shooter._build_search_queue()
	var want := shooter.last_seen_pos + Vector3(7.0, 0.0, 0.0)
	want.y = 0.1
	var found := false
	for p in shooter._search_points:
		if p.distance_to(want) < 0.05:
			found = true
			break
	_ok("搜索沿逃跑方向补点", found, "点数=%d" % shooter._search_points.size())


## GOAP 多目标：同一套动作，在不同局势下必须算不同的账。
## 这几条同时钉住一个真实 bug：残血 + 场上没有掩体时，retreat 的前置不满足，
## 单目标规划器返回空计划 → _goap_action 掉成 patrol → 敌人转过身走开。
func _test_goap(shooter: EnemyAgent) -> void:
	var actions: Array = shooter._goap_actions()

	var base := {
		"has_target": true, "target_memory": true, "has_cover": true,
		"in_cover": false, "target_in_range": true, "low_health": true,
		"target_hurt": false, "grenade_ready": false,
	}
	var p_cover := _plan(shooter, base, actions)
	_ok("残血有掩体先撤", _first(p_cover) == "retreat", "第一步=%s" % _first(p_cover))

	var open_world: Dictionary = base.duplicate()
	open_world["has_cover"] = false
	var p_open := _plan(shooter, open_world, actions)
	_ok("残血无掩体不掉回巡逻", not p_open.is_empty() and _first(p_open) != "patrol",
			"第一步=%s" % _first(p_open))

	# 已经在掩体里、对手也快死了：补刀比后撤划算。
	var finish_world: Dictionary = base.duplicate()
	finish_world["in_cover"] = true
	finish_world["target_hurt"] = true
	var p_finish := _plan(shooter, finish_world, actions)
	_ok("对手也残时改补刀", _first(p_finish) == "attack", "第一步=%s" % _first(p_finish))

	# 满血：还是老规矩，先挪到掩体再打。
	var full_world: Dictionary = base.duplicate()
	full_world["low_health"] = false
	var p_full := _plan(shooter, full_world, actions)
	_ok("满血先掩体再打", _first(p_full) == "seek_cover", "第一步=%s" % _first(p_full))

	var idle_world := {
		"has_target": false, "target_memory": false, "has_cover": false,
		"in_cover": false, "target_in_range": false, "low_health": false,
		"target_hurt": false, "grenade_ready": false,
	}
	var p_idle := _plan(shooter, idle_world, actions)
	_ok("没目标才巡逻", _first(p_idle) == "patrol", "第一步=%s" % _first(p_idle))

	# 空计划守卫：所有目标都无解时必须保住上一个决策。
	var saved_action: String = shooter._goap_action
	var saved_result: Dictionary = shooter._goap_result
	shooter._goap_action = "attack"
	shooter._goap_result = {"plan": [], "goal": -1}
	shooter._apply_goap_result()
	_ok("空计划保住上一个决策", shooter._goap_action == "attack",
			"action=%s" % shooter._goap_action)
	shooter._goap_action = saved_action
	shooter._goap_result = saved_result


## 撤退：落点要真的更远离玩家，并且开局就喊一个队友压制玩家。
func _test_retreat(shooter: EnemyAgent, mate: EnemyAgent, player: Player, squad: Squad) -> void:
	var here := shooter.global_position.distance_to(player.global_position)
	var dest: Vector3 = shooter._retreat_destination()
	_ok("撤退落点更远离玩家", dest.distance_to(player.global_position) > here + 1.0,
			"%.1f → %.1f 米" % [here, dest.distance_to(player.global_position)])

	# 反压制有全局冷却，先清零；队友也别正处在"脱离火线"状态，否则不会被派活。
	squad._counter_fire_time = -1000.0
	mate._counter_fire_timer = 0.0
	mate._suppress_retreat = 0.0
	# request_counter_fire 挑最近队友；把其他人移远，保证 mate 被选中。
	var saved_pos: Dictionary = {}
	for e in squad.enemies:
		if e == shooter or e == mate:
			continue
		saved_pos[e] = (e as Node3D).global_position
		(e as Node3D).global_position = shooter.global_position + Vector3(80, 0, 80)
	var saved_action: String = shooter._goap_action
	shooter._retreat_called = false
	shooter._goap_action = "retreat"
	shooter._do_retreat(0.016)
	_ok("撤退会喊队友掩护", mate._counter_fire_timer > 0.0,
			"队友反压制 %.1f 秒" % mate._counter_fire_timer)

	shooter._retreat_called = false
	shooter._goap_action = saved_action
	shooter._retreat_point = Vector3.ZERO
	shooter._retreat_timer = 0.0
	mate._counter_fire_timer = 0.0
	for e in saved_pos:
		(e as Node3D).global_position = saved_pos[e]


func _plan(shooter: EnemyAgent, world: Dictionary, actions: Array) -> Array:
	var best: Dictionary = GoapPlanner.plan_best(
			world, shooter._goap_goals(world), actions, shooter._action_cost_scale(world))
	return best["plan"]


func _first(plan: Array) -> String:
	if plan.is_empty():
		return "(空)"
	return str(plan[0].name)
