extends Node

## Boss 每日任务探针：验证二阶段召唤读条可被打断、读条完成会真的撒兵、
## 三阶段狂暴起点有打时间戳，以及 main 侧的「狂暴下存活」按秒上报。
## 用法: godot --headless --path . res://dev/boss_daily_probe.tscn

var _main: Node = null
var _squad: Node = null
var _boss: Node = null
var _fail := 0


func _ready() -> void:
	GameState.test_invincible = true
	GameState.boss_wars = true
	GameState.faction_id = "boss_squad"
	GameState.enemy_count_override = -1
	var probe_tasks: Array[Dictionary] = [
		{"kind": "boss_interrupt", "tier": 0, "entries": [], "target": 5, "progress": 0, "done": false},
		{"kind": "boss_survive", "tier": 0, "entries": [], "target": 120, "progress": 0, "done": false},
	]
	GameState.daily.tasks = probe_tasks
	var packed := load("res://scenes/main.tscn")
	if packed == null:
		push_error("BOSSD: main.tscn 加载失败")
		get_tree().quit(1)
		return
	_main = packed.instantiate()
	add_child(_main)
	await get_tree().create_timer(2.5).timeout
	_squad = _main.get_node_or_null("Squad")
	if _squad == null:
		_check(false, "没有 Squad")
		_finish()
		return
	for e in _squad.enemies:
		if is_instance_valid(e) and String(e.kind) == "boss":
			_boss = e
	if _boss == null:
		_check(false, "boss_squad 里找不到 Boss")
		_finish()
		return
	await _run()
	_finish()


func _run() -> void:
	var max_hp: float = float(_boss.max_health)
	var before_adds: int = _squad.enemies.size()
	# 1) 掉到 60% 进入二阶段：应该先抬手读条，而不是立刻撒兵。
	_boss.health = max_hp * 0.60
	await get_tree().create_timer(0.2).timeout
	_check(_boss.is_casting_summon(), "二阶段应进入召唤读条（casting=%s）" % str(_boss.is_casting_summon()))
	_check(_squad.enemies.size() == before_adds, "读条期间不应已经撒兵（%d -> %d）" % [before_adds, _squad.enemies.size()])
	var interrupts_before: int = int(_boss.summon_interrupt_count())
	var task_before: int = int(_interrupt_task_progress())
	# 2) 读条期间打够伤害 → 打断。
	_boss.take_damage(max_hp * 0.09)
	await get_tree().create_timer(0.1).timeout
	_check(not _boss.is_casting_summon(), "挨够伤害后读条应被打断")
	_check(int(_boss.summon_interrupt_count()) == interrupts_before + 1, "打断次数应 +1")
	_check(int(_interrupt_task_progress()) == task_before + 1, "每日任务打断进度应 +1（%d -> %d）" % [task_before, int(_interrupt_task_progress())])
	_check(_squad.enemies.size() == before_adds, "被打断后不应撒兵")
	# 3) 重试到期（这里手动清零等待）→ 读完读条应该真的撒两名支援。
	_boss._summon_retry = 0.0
	await get_tree().create_timer(0.2).timeout
	_check(_boss.is_casting_summon(), "重试到期后应重新抬手读条")
	await get_tree().create_timer(1.4).timeout
	_check(not _boss.is_casting_summon(), "读条 1.2 秒后应结束")
	_check(_squad.enemies.size() >= before_adds + 2, "读条完成后应撒出支援兵（%d -> %d）" % [before_adds, _squad.enemies.size()])
	_check(bool(_boss._summon_done), "读条完成后不应再重试")
	# 4) 掉到 30% 进入三阶段：狂暴起点打时间戳，main 侧按秒上报存活。
	_boss.health = max_hp * 0.30
	await get_tree().create_timer(0.2).timeout
	_check(GameState.boss_enrage_msec > 0, "三阶段应记录狂暴起点时间戳")
	var survive_before: int = int(_survive_task_progress())
	await get_tree().create_timer(1.6).timeout
	_check(int(_survive_task_progress()) > survive_before, "狂暴下存活应随时间上报（%d -> %d）" % [survive_before, int(_survive_task_progress())])


func _interrupt_task_progress() -> int:
	for t in GameState.daily.tasks:
		if String(t.get("kind", "")) == "boss_interrupt":
			return int(t.get("progress", 0))
	return -1


func _survive_task_progress() -> int:
	for t in GameState.daily.tasks:
		if String(t.get("kind", "")) == "boss_survive":
			return int(t.get("progress", 0))
	return -1


func _check(ok: bool, what: String) -> void:
	if ok:
		print("BOSSD: OK  " + what)
	else:
		_fail += 1
		push_error("BOSSD: FAIL " + what)


func _finish() -> void:
	print("BOSSD: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)
