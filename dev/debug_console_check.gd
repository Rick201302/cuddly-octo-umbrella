extends Node

## 调试终端自检：权限门槛、旧作弊、新作弊、help、TAB 补全、每局重置。
## 用法: godot --headless --path . res://dev/debug_console_check.tscn

var _pass := 0
var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().create_timer(1.2).timeout

	var console: DebugConsole = main.get_node_or_null("DebugConsole")
	if console == null:
		print("CONSOLE: 失败=1（没有 DebugConsole）")
		get_tree().quit(1)
		return
	print("CONSOLE: 找到终端 layer=%d" % console.layer)

	# 1) 未解锁时只认 debug/help。
	console._execute("god")
	_check("未解锁时 god 被拒", _last_has(console, "无权限"))
	_check("未解锁时无敌没打开", not GameState.test_invincible)
	console._execute("help")
	_check("未解锁时 help 可用", _all_has(console, "可用指令"))
	_check("help 里有 debug", _all_has(console, "debug"))

	# 2) debug 解锁。
	console._execute("debug")
	_check("debug 解锁", console._unlocked)
	_check("解锁后 cheat_mode 打开", GameState.cheat_mode)

	# 3) 旧作弊：无敌/弹药/体力/隐身/速度/时间/资金。
	console._execute("god")
	_check("god 打开无敌", GameState.test_invincible)
	console._execute("god")
	_check("god 再按关闭", not GameState.test_invincible)
	console._execute("speed 2")
	_check("speed 2 生效", is_equal_approx(GameState.test_speed_mult, 2.0))
	console._execute("time 0.5")
	_check("time 0.5 生效", is_equal_approx(Engine.time_scale, 0.5))
	console._execute("money 7777")
	_check("money 生效", GameState.credits == 7777)

	# 4) 新作弊：给物品/技能点/传送。
	var before := GameState.item_count("medkit")
	console._execute("give medkit 2")
	_check("give 加物品", GameState.item_count("medkit") == before + 2)
	console._execute("give not_an_item")
	_check("give 拒绝未知 id", _last_has(console, "没有这个物品"))
	var points_before: int = GameState.profile.points
	console._execute("points 3")
	_check("points 加技能点", GameState.profile.points == points_before + 3)
	console._execute("tp 10 -20")
	var player := main.get_node_or_null("Player")
	_check("tp 传送到坐标", player != null and absf(player.global_position.x - 10.0) < 0.6)

	# 5) help 指定指令。
	console._execute("help give")
	_check("help give 显示用法", _last_has(console, "give <物品id>"))

	# 6) TAB 补全：指令名与物品 id。
	console._input_line.text = "gi"
	console._complete()
	_check("TAB 补全指令名", console._input_line.text == "give ")
	console._input_line.text = "give medk"
	console._complete()
	_check("TAB 补全物品 id", console._input_line.text == "give medkit")
	console._input_line.text = "zz"
	console._complete()
	_check("TAB 无匹配时提示", _last_has(console, "没有匹配项"))

	# 7) 每局重置。
	console.reset_round()
	_check("reset_round 关权限", not console._unlocked)
	_check("reset_round 关无敌", not GameState.test_invincible)
	_check("reset_round 复位速度", is_equal_approx(GameState.test_speed_mult, 1.0))
	_check("reset_round 复位时间", is_equal_approx(Engine.time_scale, 1.0))
	_check("reset_round 清 cheat_mode", not GameState.cheat_mode)

	print("CONSOLE: 通过=%d 失败=%d" % [_pass, _fail])
	if _fail > 0:
		print("CONSOLE: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _last_has(console: DebugConsole, needle: String) -> bool:
	if console._lines.is_empty():
		return false
	return String(console._lines[console._lines.size() - 1]).contains(needle)


func _all_has(console: DebugConsole, needle: String) -> bool:
	for line in console._lines:
		if String(line).contains(needle):
			return true
	return false


func _check(label: String, ok: bool) -> void:
	if ok:
		_pass += 1
		print("CONSOLE OK   %s" % label)
	else:
		_fail += 1
		print("CONSOLE FAIL %s" % label)
