extends Node

## 每日任务与局外成长的自检。用法: godot --headless --path . res://dev/progress_check.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	var d = GameState.daily
	# GameState 是 autoload，它的 _ready 在探针开跑之前就执行过了，
	# 那时 skip_save_load 还是 false，读进来的可能是磁盘上的旧任务。
	# 这里先按当天日期重抽一次，后面验的才是纯函数行为。
	d.roll(d.today_key())
	print("PROG: 日期=%s 任务数=%d" % [d.date_key, d.tasks.size()])
	for task: Dictionary in d.tasks:
		print("PROG: %s" % d.describe(task))

	# 同一个日期重抽必须完全一致，否则"每天一批"就不成立了。
	var same_day := JSON.stringify(d.tasks)
	d.roll(d.today_key())
	print("PROG: 同日期结果一致=%s" % [same_day == JSON.stringify(d.tasks)])

	d.roll("2001-01-01")
	var other_day := JSON.stringify(d.tasks)
	print("PROG: 换日期结果不同=%s" % [same_day != other_day])
	d.roll(d.today_key())

	# 把第一条推满，验证进度累加、完成结算、只结算一次。
	var first: Dictionary = d.tasks[0]
	var kind := String(first["kind"])
	var need := int(first["target"])
	var credits_before: int = GameState.credits
	var xp_before: int = GameState.profile.xp + GameState.profile.level * 1000
	for i in need + 3:
		d.report(kind, 1, {"night": true, "low_hp": true})
	var credits_after: int = GameState.credits
	print("PROG: 首条 完成=%s 进度=%d/%d 钱=%+d" % [
		first["done"], first["progress"], first["target"], credits_after - credits_before])
	print("PROG: 完成数=%d/%d" % [d.done_count(), d.tasks.size()])

	# 升级与升级树。
	var p = GameState.profile
	p.level = 1
	p.xp = 0
	p.points = 0
	p.unlocked.clear()
	var gained: int = p.add_xp(p.xp_to_next() * 2 + 100)
	print("PROG: 加经验后 等级=%d 技能点=%d 一次升=%d" % [p.level, p.points, gained])
	print("PROG: 解锁 body_1=%s" % p.unlock("body_1"))
	print("PROG: 点不够时 body_2 可解锁=%s" % p.can_unlock("body_2"))
	p.points = 3
	print("PROG: 补点后 body_2 可解锁=%s" % p.can_unlock("body_2"))
	print("PROG: 解锁 body_2=%s 最大生命加成=%.0f 流血倍率=%.2f" % [
		p.unlock("body_2"), p.bonus("max_health"), p.bonus("bleed_rate")])
	print("PROG: 未解锁节点加成 后坐=%.2f 换弹=%.2f" % [
		p.bonus("recoil_mult"), p.bonus("reload_speed")])
	# 前置条件验证：低等级抽不到高门槛类型，等级够了才出现。
	var low := {}
	for i in 30:
		d.roll("low_%d" % i)
		for t in d.tasks:
			low[String(t["kind"])] = true
	print("PROG: 1 级 30 次抽到类型数=%d 含远距离=%s 含未受伤=%s" % [
		low.size(), low.has("long_range_kills"), low.has("no_damage_kills")])
	p.level = 6
	var high := {}
	for i in 30:
		d.roll("high_%d" % i)
		for t in d.tasks:
			high[String(t["kind"])] = true
	print("PROG: 6 级 30 次抽到类型数=%d 含远距离=%s 含未受伤=%s" % [
		high.size(), high.has("long_range_kills"), high.has("no_damage_kills")])
	# report_best 取历史最好成绩：55 再到 70 应停在 70，不是累加成 125。
	var probe: Array[Dictionary] = [{"kind": "accuracy", "tier": 0, "target": 60,
		"progress": 0, "done": false, "entries": []}]
	d.tasks = probe
	d.report_best("accuracy", 55)
	var after_first: int = d.tasks[0]["progress"]
	d.report_best("accuracy", 55)
	var after_repeat: int = d.tasks[0]["progress"]
	d.report_best("accuracy", 70)
	print("PROG: 精度取最好 先=%d 重复同值=%d 后=%d 完成=%s" % [
		after_first, after_repeat, int(d.tasks[0]["progress"]), d.tasks[0]["done"]])

	# 击杀去重：敌人 _die 与 main._poll_kills 会上报同一次死亡，同一实例 id 只算一次帐。
	GameState.begin_mission()
	GameState.on_enemy_killed("rifleman", Vector3.ZERO, 111)
	var first_kill: int = GameState.kills
	var dup_reward: int = GameState.on_enemy_killed("rifleman", Vector3.ZERO, 111)
	var after_dup: int = GameState.kills
	GameState.on_enemy_killed("rifleman", Vector3.ZERO, 222)
	var after_other: int = GameState.kills
	GameState.begin_mission()
	GameState.on_enemy_killed("rifleman", Vector3.ZERO, 111)
	print("PROG: 击杀去重 首次=%d 重复返回=%d 重复后=%d 换实例=%d 新一局=%d" % [
		first_kill, dup_reward, after_dup, after_other, GameState.kills])
	get_tree().quit(0)
