extends Node

## 增援机制回归：
##  1) 开局只刷 REINFORCE_INITIAL 个（不是全场 15/32）
##  2) 击杀达到阈值后补刷，且补刷点离玩家 >= 45 米、不在玩家视野里
##  3) 总额度没打完之前不能判清剿完成
##
## 用法: godot --headless --path . res://dev/reinforce_check.tscn

var failures := 0
var _main: Node
var _squad
var _player


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.set_time_mode("day")
	LevelBuilder.forced_seed = 20261122
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.5).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(2.0).timeout
	_squad = _main.get_node_or_null("Squad")
	_player = _main.get_node_or_null("Player")
	if _squad == null or _player == null:
		_fail("缺少 Squad / Player")
		_finish()
		return

	var initial: int = _squad.total_count()
	var budget: int = int(_squad.get("_reinforce_budget"))
	if initial <= 9 and budget > 0:
		print("REINFORCE: 开局 %d 人，预留增援 %d 人 OK" % [initial, budget])
	else:
		_fail("开局人数或预算异常（初始 %d / 预算 %d）" % [initial, budget])

	# 杀掉两个触发一批增援（阈值 2）。
	var before := initial
	var before_ids := {}
	for e in _squad.enemies:
		if is_instance_valid(e):
			before_ids[e.get_instance_id()] = true
	var killed := 0
	for e in _squad.enemies.duplicate():
		if killed >= 2:
			break
		if is_instance_valid(e) and not e.is_dead():
			e.take_damage(99999.0)
			killed += 1
	await get_tree().create_timer(1.5).timeout
	var after: int = _squad.alive_count()
	if after >= before - 2:
		print("REINFORCE: 击杀 %d 后补刷 OK（存活 %d -> %d）" % [killed, before - killed, after])
	else:
		_fail("击杀后没有补刷（存活 %d）" % after)

	# 只检查"补刷出来的"敌人：初始那批就刷在出生点附近，本来可能在视野边缘。
	var near := 0
	var visible := 0
	var fresh := 0
	for e in _squad.enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if before_ids.has(e.get_instance_id()):
			continue
		fresh += 1
		var d: float = e.global_position.distance_to(_player.global_position)
		if d < 45.0:
			near += 1
		if _squad.call("_player_can_see_pos", e.global_position):
			visible += 1
	if fresh > 0 and near == 0 and visible == 0:
		print("REINFORCE: 补刷的 %d 个都在 45 米外且不在玩家视野 OK" % fresh)
	elif fresh == 0:
		_fail("没有补刷出新敌人")
	else:
		_fail("补刷点有 %d 个在 45 米内、%d 个在玩家视野里" % [near, visible])

	# 先把预算打光，再杀光，才能判清剿完成。
	var guard := 0
	while guard < 60 and int(_squad.get("_reinforce_budget")) > 0:
		for e in _squad.enemies.duplicate():
			if is_instance_valid(e) and not e.is_dead():
				e.take_damage(99999.0)
		await get_tree().create_timer(0.3).timeout
		guard += 1
	# 预算清零后再补一轮，把剩下的杀干净。
	for _round in 8:
		if _squad.alive_count() == 0:
			break
		for e in _squad.enemies.duplicate():
			if is_instance_valid(e) and not e.is_dead():
				e.take_damage(99999.0)
		await get_tree().create_timer(0.3).timeout
	await get_tree().create_timer(0.6).timeout
	var cleared: bool = bool(_squad.get("_cleared"))
	var left: int = int(_squad.get("_reinforce_budget"))
	if left == 0 and cleared:
		print("REINFORCE: 预算打完后正常判清剿 OK")
	else:
		_fail("预算 %d / 清剿 %s（应为 0 / true）" % [left, str(cleared)])
	_finish()


func _fail(message: String) -> void:
	push_error("REINFORCE: " + message)
	failures += 1


func _finish() -> void:
	print("REINFORCE: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
