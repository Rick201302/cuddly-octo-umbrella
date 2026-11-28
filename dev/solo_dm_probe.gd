extends Node

## 单人死斗探针：验证大厅「单人死斗」这条路真的走死亡竞赛规则——
## 开局只有手枪、击杀差进每日任务、拉开分差判胜负、AI 增援不耗尽预算。
## 用法: godot --headless --path . res://dev/solo_dm_probe.tscn

var _main: Node = null
var _squad: Node = null
var _fail := 0


func _ready() -> void:
	GameState.session_mode = "deathmatch"
	GameState.training_range = false
	GameState.map_id = "ruined"
	GameState.enemy_count_override = -1
	GameState.win_kill_gap = 10
	var probe_tasks: Array[Dictionary] = [
		{"kind": "kill_diff", "tier": 0, "entries": [], "target": 3, "progress": 0, "done": false},
	]
	GameState.daily.tasks = probe_tasks
	_check(GameState.is_deathmatch(), "session_mode=deathmatch 时 is_deathmatch 应为真")
	var packed := load("res://scenes/main.tscn")
	if packed == null:
		push_error("SOLODM: main.tscn 加载失败")
		get_tree().quit(1)
		return
	_main = packed.instantiate()
	add_child(_main)
	await get_tree().create_timer(3.0).timeout
	await _run()
	_finish()


func _run() -> void:
	_check(bool(_main._deathmatch), "main 应把本局认成死亡竞赛")
	_check(bool(_main._player_vs_player), "死亡竞赛应算玩家对抗局（否则不判胜负）")
	# 1) 开局配装：只有手枪 + 一个 9mm 弹匣，背包清空。
	_check(GameState.inventory.is_empty(), "死亡竞赛开局背包应为空（%d 件）" % GameState.inventory.size())
	_check(GameState.deployed_weapon_ids == ["pistol"], "死亡竞赛开局只应发手枪（%s）" % str(GameState.deployed_weapon_ids))
	# 2) 击杀差进每日任务：取最好值，不累加。
	GameState.dm_player_kills = 1
	_main._on_solo_dm_score_changed()
	_check(_kill_diff_progress() == 1, "1 杀时 kill_diff 进度应为 1（实际 %d）" % _kill_diff_progress())
	GameState.dm_ai_kills = 1
	_main._on_solo_dm_score_changed()
	_check(_kill_diff_progress() == 1, "追平后进度不应回退（实际 %d）" % _kill_diff_progress())
	GameState.dm_ai_kills = 0
	GameState.dm_player_kills = 3
	_main._on_solo_dm_score_changed()
	_check(_kill_diff_progress() == 3, "拉开 3 杀时进度应为 3（实际 %d）" % _kill_diff_progress())
	_check(bool(GameState.daily.tasks[0].get("done", false)), "拉到档位目标应标记完成")
	# 3) 胜负判定：先到 10 杀差获胜，被反超 10 则判负。
	GameState.dm_player_kills = 12
	GameState.dm_ai_kills = 1
	_main._on_solo_dm_score_changed()
	_check(bool(_main._match_over), "击杀差达到 win_kill_gap 应判本局结束")
	_main._match_over = false
	GameState.dm_player_kills = 1
	GameState.dm_ai_kills = 20
	_main._on_solo_dm_score_changed()
	_check(bool(_main._match_over), "被 AI 反超 gap 也应判本局结束")
	_main._match_over = true
	# 4) 单人死亡竞赛的 AI 增援不扣预算：预算为 0 也要继续补兵。
	_squad = _main.get_node_or_null("Squad")
	if _squad == null:
		_check(false, "没有 Squad")
		return
	_squad._reinforce_budget = 0
	var alive_before: int = _squad.enemies.size()
	_squad._try_reinforce()
	await get_tree().create_timer(0.3).timeout
	_check(int(_squad._reinforce_budget) == 0, "单人死亡竞赛增援不应扣预算（%d）" % int(_squad._reinforce_budget))
	_check(_squad.enemies.size() > alive_before, "预算为 0 时增援仍应刷出敌人（%d -> %d）" % [alive_before, _squad.enemies.size()])
	# 5) 记分牌走本地单人分支。
	var hud: Node = _main.hud
	if hud != null and hud._score_label != null:
		_check(hud._score_label.visible, "单人死斗应显示记分牌")
		_check(String(hud._score_label.text).contains("差值"), "记分牌应显示击杀差")
	else:
		_check(false, "拿不到记分牌 label")


func _kill_diff_progress() -> int:
	for t in GameState.daily.tasks:
		if String(t.get("kind", "")) == "kill_diff":
			return int(t.get("progress", 0))
	return -1


func _check(ok: bool, what: String) -> void:
	if ok:
		print("SOLODM: OK  " + what)
	else:
		_fail += 1
		push_error("SOLODM: FAIL " + what)


func _finish() -> void:
	print("SOLODM: 失败=%d" % _fail)
	GameState.session_mode = "coop"
	get_tree().quit(0 if _fail == 0 else 1)
