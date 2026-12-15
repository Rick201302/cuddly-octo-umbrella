extends Node
## 医疗机制 / 医疗兵兵种的自检：兵种表、编组比例、失血、自行包扎、医疗兵救人。
## 全程关掉敌人的 _physics_process，只手动调用待测函数，结果才可复现。

const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")

var _fails := 0


func _expect(label: String, ok: bool, detail = "") -> void:
	if ok:
		return
	_fails += 1
	print("MEDIC: 失败 %s %s" % [label, str(detail)])


func _ready() -> void:
	await get_tree().process_frame
	_check_types()
	_check_squad_medics()
	_check_bleeding()
	_check_bandage()
	_check_medic_heal()
	print("MEDIC: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


## 兵种表：medic 在 all() 里，数值比步枪兵弱一档，掉落冲锋枪弹药。
func _check_types() -> void:
	var kinds: Array[String] = []
	for t in EnemyTypesScript.all():
		kinds.append(String(t.get("kind", "")))
	_expect("medic 在 all() 里", kinds.has("medic"), str(kinds))
	var medic := EnemyTypesScript.by_kind("medic")
	var rifle := EnemyTypesScript.by_kind("rifleman")
	_expect("medic 血 90", is_equal_approx(float(medic.get("health", 0.0)), 90.0),
		medic.get("health"))
	_expect("medic 比步枪兵弱", float(medic.get("health", 0.0)) < float(rifle.get("health", 0.0))
		and float(medic.get("fire_range", 0.0)) < float(rifle.get("fire_range", 0.0)))
	_expect("medic 带兵种标记", bool(medic.get("medic", false)))
	_expect("medic 用 SMG 类武器", float(medic.get("weapon_length", 1.0)) < 0.4)
	_expect("medic 掉落冲锋枪弹药",
		String(EnemyTypesScript.loot_for_kind("medic").get("weapon", "")) == "smg")


## 编组比例：每 6 人 1 个医疗兵、人数少时也给 1 个，精确编制不塞。
func _check_squad_medics() -> void:
	var squad := Squad.new()
	add_child(squad)
	var six: Array[String] = ["rifleman", "rifleman", "rusher", "rifleman", "rusher", "rifleman"]
	squad.call("_ensure_medics", six, false)
	var got := 0
	for k in six:
		if k == "medic":
			got += 1
	_expect("6 人编组 1 个医疗兵", got == 1, got)
	_expect("6 人编组人数不变", six.size() == 6, six.size())
	var two: Array[String] = ["rifleman", "rifleman"]
	squad.call("_ensure_medics", two, false)
	_expect("2 人也给 1 个医疗兵", two.has("medic"), str(two))
	var exact: Array[String] = ["boss", "rifleman", "rifleman", "rusher"]
	squad.call("_ensure_medics", exact, true)
	_expect("精确编制不塞医疗兵", not exact.has("medic"), str(exact))
	var thirteen: Array[String] = []
	for i in 13:
		thirteen.append("rifleman")
	squad.call("_ensure_medics", thirteen, false)
	var many := 0
	for k in thirteen:
		if k == "medic":
			many += 1
	_expect("13 人给 2 个医疗兵", many == 2, many)
	# 首领槽位不许变医疗兵：只有指挥官的小队不能凭空多出一个卫生员。
	var leaders: Array[String] = ["commander", "boss"]
	squad.call("_ensure_medics", leaders, false)
	_expect("首领不当医疗兵", not leaders.has("medic"), str(leaders))
	squad.queue_free()


## 出血：中弹后进入 bleeding，每秒按 1.5~3 HP 掉血。
func _check_bleeding() -> void:
	var enemy := EnemyAgent.new()
	add_child(enemy)
	enemy.set_physics_process(false)
	enemy.take_damage(30.0)
	_expect("中弹后进入 bleeding", bool(enemy.bleeding))
	var dps := float(enemy.get("_bleed_dps"))
	_expect("失血速率 1.5~3", dps >= 1.5 and dps <= 3.0, dps)
	var hp0 := float(enemy.health)
	enemy.call("_tick_bleeding", 1.0)
	_expect("失血每秒掉血", float(enemy.health) < hp0, float(enemy.health))
	_expect("失血速度等于速率", is_equal_approx(hp0 - float(enemy.health), dps),
		hp0 - float(enemy.health))
	var light := EnemyAgent.new()
	add_child(light)
	light.set_physics_process(false)
	light.take_damage(3.0)
	_expect("轻伤走 1.5 下限", is_equal_approx(float(light.get("_bleed_dps")), 1.5),
		light.get("_bleed_dps"))
	# 失血致死：血掉到 0 就走 _die()。
	light.health = 0.4
	light.call("_tick_bleeding", 1.0)
	_expect("失血致死", light.is_dead())
	enemy.queue_free()
	light.queue_free()


## 自行包扎：脱战 6 秒才开始，3 秒站桩，中途挨打重来。
func _check_bandage() -> void:
	var enemy := EnemyAgent.new()
	add_child(enemy)
	enemy.set_physics_process(false)
	enemy.take_damage(40.0)
	_expect("交火中不包扎", not bool(enemy.call("_tick_bandage", 0.1)))
	# 制造"脱离交火"：把最后一次交火时间戳推到很久以前。
	enemy.set("_last_combat_time", -1000.0)
	for i in 4:
		enemy.call("_tick_bandage", 0.5)
	_expect("包扎中仍在流血", bool(enemy.bleeding))
	_expect("包扎中蹲着读条", bool(enemy.get("_bandage_playing")))
	# 中途挨枪：读条清零，伤口继续出血。
	enemy.take_damage(2.0)
	_expect("挨打打断包扎", not bool(enemy.get("_bandage_playing"))
		and is_zero_approx(float(enemy.get("_bandage_timer"))))
	_expect("打断后仍在流血", bool(enemy.bleeding))
	# 重新脱战，读满 3 秒：止血。
	enemy.set("_last_combat_time", -1000.0)
	enemy.call("_tick_bandage", 3.1)
	_expect("包扎完成止血", not bool(enemy.bleeding))
	enemy.queue_free()


## 医疗兵：8 米内锁定伤员，贴脸读条 4 秒，回 35% 最大血并止血；其它兵种不救人。
func _check_medic_heal() -> void:
	var squad := Squad.new()
	add_child(squad)
	var medic := EnemyAgent.new()
	add_child(medic)
	medic.set_physics_process(false)
	medic.kind = "medic"
	medic.max_health = 90.0
	medic.health = 90.0
	var ally := EnemyAgent.new()
	add_child(ally)
	ally.set_physics_process(false)
	ally.max_health = 100.0
	ally.health = 30.0
	ally.bleeding = true
	ally.set("_bleed_dps", 1.5)
	# 挪到空地上，避免和上面几个用例留下的伤员混在一个 8 米圈里。
	medic.global_position = Vector3(400.0, 0.0, 400.0)
	ally.global_position = Vector3(401.2, 0.0, 400.0)
	squad.enemies.append(medic)
	squad.enemies.append(ally)
	medic.call("_tick_medic", 0.1)
	_expect("医疗兵锁定伤员", medic.get("_medic_target") == ally)
	# 塌下来会触发"伤员跑远"判定，所以每帧把两个人钉在同一个位置，等价于站着治人。
	for i in 30:
		medic.global_position = Vector3(400.0, 0.0, 400.0)
		ally.global_position = Vector3(401.2, 0.0, 400.0)
		medic.call("_tick_medic", 0.1)
	_expect("读条未满不回血", is_equal_approx(float(ally.health), 30.0), ally.health)
	_expect("读条期间站着不动", float(medic.get("_medic_cast")) > 0.0,
		medic.get("_medic_cast"))
	for i in 12:
		medic.global_position = Vector3(400.0, 0.0, 400.0)
		ally.global_position = Vector3(401.2, 0.0, 400.0)
		medic.call("_tick_medic", 0.1)
	_expect("治疗回 35% 最大血", is_equal_approx(float(ally.health), 65.0), ally.health)
	_expect("治疗后止血", not bool(ally.bleeding))
	# 非医疗兵就算站在伤员旁边也不救人。
	var grunt := EnemyAgent.new()
	add_child(grunt)
	grunt.set_physics_process(false)
	grunt.kind = "rifleman"
	grunt.global_position = Vector3(400.0, 0.0, 400.0)
	ally.health = 20.0
	ally.bleeding = true
	_expect("非医疗兵不救人", not bool(grunt.call("_tick_medic", 0.1)))
	# 医疗兵只治 8 米内：把伤员挪远就找不到人。
	ally.global_position = Vector3(430.0, 0.0, 400.0)
	medic.set("_medic_target", null)
	medic.set("_medic_scan", 0.0)
	medic.call("_tick_medic", 0.1)
	_expect("8 米外不锁定", medic.get("_medic_target") == null)
	medic.queue_free()
	ally.queue_free()
	grunt.queue_free()
	squad.queue_free()
