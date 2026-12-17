extends Node
## AI 指挥层回归自检：压制火力位置同步 / 交叉火力伙伴质量 / GOAP 指挥事实 / 掩体夹角过线。
## 用法：godot --headless --path . res://dev/ai_command_check.tscn

var _fail := 0
const EA := preload("res://scripts/ai/enemy.gd")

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
	if squad == null or player == null or squad.enemies.size() < 4:
		print("AI_COMMAND: FAIL (场景没准备好)")
		get_tree().quit(1)
		return
	var actors: Array = []
	for e in squad.enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if actors.size() < 4:
			actors.append(e)
		e.set_physics_process(false)
		e.set_process(false)
	if actors.size() < 4:
		print("AI_COMMAND: FAIL (活着的敌人不足 4 个)")
		get_tree().quit(1)
		return
	var a: EnemyAgent = actors[0]
	var b: EnemyAgent = actors[1]
	var c: EnemyAgent = actors[2]
	var d: EnemyAgent = actors[3]
	player.set_physics_process(false)
	var P := Vector3(300, 0.1, 300)
	player.global_position = P
	a.global_position = P + Vector3(0, 0, -10)
	b.global_position = P + Vector3(0, 0, -12)
	c.global_position = P + Vector3(10, 0, 0)
	d.global_position = P + Vector3(0, 0, 14)
	squad.commander = a
	_test_covering(squad, a, b, player)
	_test_partner(squad, a, b, c)
	_test_gate(squad, a, c, d, player)
	_test_goap(squad, a, c, d)
	_test_cover_cliff(P)
	print("AI_COMMAND: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)

func _ok(label: String, cond: bool, detail := "") -> void:
	if cond:
		print("AI_COMMAND: %s OK%s" % [label, (" (%s)" % detail) if detail != "" else ""])
	else:
		print("AI_COMMAND: %s FAIL %s" % [label, detail])
		_fail += 1

## 压制明细：盖在玩家身上才算覆盖；盲射旧位置只刷全局窗口；过期/射手死亡/零目标都不算。
func _test_covering(squad: Squad, a: EnemyAgent, b: EnemyAgent, player: Player) -> void:
	var P: Vector3 = player.global_position
	squad._suppress_shots.clear()
	squad.suppress_time = -1000.0
	squad.note_suppression_fire(a, P)
	_ok("近弹着算覆盖", squad.suppression_covering(P, 2.5))
	_ok("近弹着也刷全局窗口", squad.suppression_recent(2.5))
	squad._suppress_shots.clear()
	squad.note_suppression_fire(a, P + Vector3(40, 0, 0))
	_ok("盲射旧位置不算覆盖", not squad.suppression_covering(P, 2.5))
	_ok("盲射旧位置仍刷全局窗口", squad.suppression_recent(2.5))
	squad._suppress_shots[0]["time"] = squad._suppress_shots[0]["time"] - 5.0
	_ok("过期明细不算覆盖", not squad.suppression_covering(P + Vector3(40, 0, 0), 2.5))
	squad._suppress_shots.clear()
	squad.note_suppression_fire(b, P)
	var saved_state: int = b.state
	b.state = EA.State.DEAD
	_ok("射手死亡不算覆盖", not squad.suppression_covering(P, 2.5))
	b.state = saved_state
	_ok("射手复活恢复覆盖", squad.suppression_covering(P, 2.5))
	_ok("零目标不算覆盖", not squad.suppression_covering(Vector3.ZERO, 2.5))
	squad._suppress_shots.clear()
	squad.note_suppression_fire()
	_ok("旧无参调用只刷窗口", squad.suppression_recent(2.5) and not squad.suppression_covering(P, 2.5))
	squad._suppress_shots.clear()
	squad.suppress_time = -1000.0

## 交叉火力伙伴：只认在射击的压制手，优先夹角 >= 60 度；全盲返回 null。
func _test_partner(squad: Squad, a: EnemyAgent, b: EnemyAgent, c: EnemyAgent) -> void:
	squad._orders[a] = Squad.Order.SUPPRESS
	squad._orders[b] = Squad.Order.SUPPRESS
	squad._orders[c] = Squad.Order.SUPPRESS
	a.can_see_player = true
	b.can_see_player = false
	c.can_see_player = true
	_ok("优先夹角合格的在射压制手", squad.crossfire_partner(a) == c)
	_ok("两翼在射即交叉火力成型", squad.crossfire_ready())
	c.can_see_player = false
	_ok("全盲不构成夹击", squad.crossfire_partner(a) == null)
	_ok("全盲不算交叉火力成型", not squad.crossfire_ready())
	b.can_see_player = true
	_ok("无合格角度退回在射队友", squad.crossfire_partner(a) == b)
	_ok("同侧在射不算交叉火力成型", not squad.crossfire_ready())
	b.can_see_player = false

## 跃进门与战术换弹只认盖在玩家身上的压制火力。
func _test_gate(squad: Squad, a: EnemyAgent, c: EnemyAgent, d: EnemyAgent, player: Player) -> void:
	var P: Vector3 = player.global_position
	squad._orders[a] = Squad.Order.SUPPRESS
	squad._orders[c] = Squad.Order.SUPPRESS
	squad._orders[d] = Squad.Order.ADVANCE
	# enemy._order 是物理帧里从 squad 缓存下来的职责；自检停帧后必须手动同步。
	a._order = Squad.Order.SUPPRESS
	c._order = Squad.Order.SUPPRESS
	d._order = Squad.Order.ADVANCE
	a.can_see_player = true
	c.can_see_player = false
	d.can_see_player = false
	d.last_seen_time = -1000.0
	squad._advance_pairs.clear()
	squad._pair_mover_state.clear()
	squad._suppress_shots.clear()
	squad.note_suppression_fire(a, P + Vector3(40, 0, 0))
	_ok("盲射压制不放行跃进", not d._advance_allowed())
	squad.note_suppression_fire(a, P)
	_ok("覆盖压制放行跃进", d._advance_allowed())
	a.reloading = false
	a.reserve_mags = 3
	a.ammo = 1
	a.has_cover = true
	a.cover_target = a.global_position
	a._last_shot_time = -1000.0
	squad._suppress_shots.clear()
	squad.note_suppression_fire(a, P + Vector3(40, 0, 0))
	a._try_tactical_reload()
	_ok("盲射压制不触发战术换弹", not a.reloading)
	squad.note_suppression_fire(a, P)
	a._try_tactical_reload()
	_ok("覆盖压制触发战术换弹", a.reloading)
	a.reloading = false
	squad._suppress_shots.clear()
	squad.suppress_time = -1000.0

## GOAP 世界状态带指挥层事实，成本账本据此 shaping。
func _test_goap(squad: Squad, a: EnemyAgent, c: EnemyAgent, d: EnemyAgent) -> void:
	squad._orders[a] = Squad.Order.SUPPRESS
	squad._orders[c] = Squad.Order.SUPPRESS
	squad._orders[d] = Squad.Order.ADVANCE
	a._order = Squad.Order.SUPPRESS
	c._order = Squad.Order.SUPPRESS
	d._order = Squad.Order.ADVANCE
	a.can_see_player = true
	c.can_see_player = true
	d.suppression = 0.0
	var world: Dictionary = d._build_world_state()
	_ok("推进手不带压制职责事实", not world["order_suppress"])
	_ok("满状态不算被压", not world["suppressed"])
	_ok("两翼在射事实进世界状态", world["crossfire_ready"])
	var scale: Dictionary = d._action_cost_scale(world)
	_ok("交叉火力成型鼓励跃进", is_equal_approx(float(scale.get("advance", 1.0)), 0.8))
	d.suppression = EA.CROUCH_SUPPRESS + 1.0
	world = d._build_world_state()
	_ok("高被压值进世界状态", world["suppressed"])
	scale = d._action_cost_scale(world)
	_ok("被压时站着硬打变贵", is_equal_approx(float(scale.get("attack_open", 1.0)), 1.6))
	_ok("被压时找掩体变便宜", is_equal_approx(float(scale.get("seek_cover", 1.0)), 0.6))
	d.suppression = 0.0
	var aw: Dictionary = a._build_world_state()
	_ok("压制手带职责事实", aw["order_suppress"])
	var ascale: Dictionary = a._action_cost_scale(aw)
	_ok("压制手跃进变贵不离火线", is_equal_approx(float(ascale.get("advance", 1.0)), 2.2))
	_ok("压制手调查变贵", is_equal_approx(float(ascale.get("investigate", 1.0)), 1.6))
	c.can_see_player = false
	world = d._build_world_state()
	_ok("单翼在射不算交叉火力", not world["crossfire_ready"])
	scale = d._action_cost_scale(world)
	_ok("无交叉火力不额外鼓励跃进", not scale.has("advance"))

## 掩体评分：夹角过 60 度成立线额外 +18，用 59/61 度对照隔离线性项。
func _test_cover_cliff(P: Vector3) -> void:
	var cover_pos: Vector3 = P + Vector3(0, 0, -8)
	var theta: float = atan2(0.0, -8.0)
	var my_pos: Vector3 = P + Vector3(14.14, 0, -14.14)
	var base := {
		"covers": PackedVector3Array([cover_pos]),
		"player_pos": P,
		"my_pos": my_pos,
		"anchor": P,
		"anchor_dist": my_pos.distance_to(P),
		"flank_pos": Vector3.ZERO,
		"flanking": false,
		"holding": true,
		"has_cover": false,
		"cover_target": Vector3.ZERO,
		"preferred_range": 12.0,
		"order": Squad.Order.SUPPRESS,
		"has_partner": true,
		"partner_bearing": theta - deg_to_rad(59.0),
		"mate_covers": PackedVector3Array(),
		"threat2_pos": Vector3.ZERO,
	}
	var out59 := {}
	EA._cover_job(base, out59)
	var s59: float = out59["cands"][0][0]
	base["partner_bearing"] = theta - deg_to_rad(61.0)
	var out61 := {}
	EA._cover_job(base, out61)
	var s61: float = out61["cands"][0][0]
	_ok("夹角过线额外加分", absf((s61 - s59) - (18.0 + 2.0 * 0.45)) < 0.01,
		"delta=%.3f" % (s61 - s59))
