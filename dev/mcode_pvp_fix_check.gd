extends Node

## mcode PvP 审计修复自检（headless，本机当主机跑）：
## 中途加入基线 / 相对结算与准备时长 / 禁用增援主机权威 / 淘汰判局 / 部署物清场 / 禁互救。
## 运行：godot --headless --path <repo> res://dev/mcode_pvp_fix_check.tscn

const MatchFlowScript := preload("res://scripts/game/match_flow.gd")
const NetRuntimeScript := preload("res://scripts/net/net_runtime.gd")
const RoundResultScript := preload("res://scripts/ui/round_result.gd")

var _total := 0
var _failed := 0
var _fail_lines: Array[String] = []
var _mf: Node = null
var _results: Array = []
var _begins: Array = []
var _reinforce_events: Array = []
var _saved := {}


func _ok(cond: bool, label: String, detail: Variant = "") -> void:
	_total += 1
	if cond:
		print("PVPFIX: ok  %s" % label)
	else:
		_failed += 1
		var line := "%s | %s" % [label, str(detail)]
		_fail_lines.append(line)
		printerr("PVPFIX: FAIL  %s" % line)


func _ready() -> void:
	GameState.skip_save_load = true
	_snapshot()
	await get_tree().process_frame
	await _run()
	if _mf != null and is_instance_valid(_mf):
		_mf.queue_free()
	Net.leave()
	_restore()
	await get_tree().process_frame
	print("PVPFIX: total=%d failed=%d" % [_total, _failed])
	get_tree().quit(1 if _failed > 0 else 0)


func _snapshot() -> void:
	_saved = {
		"match_target_wins": GameState.match_target_wins,
		"rule_no_player_reinforce": GameState.rule_no_player_reinforce,
		"rule_no_ai_reinforce": GameState.rule_no_ai_reinforce,
		"deployed_weapon_ids": GameState.deployed_weapon_ids.duplicate(),
		"deployed_slot_keys": GameState.deployed_slot_keys.duplicate(),
		"next_weapon_ids": GameState.next_round_weapon_ids.duplicate(),
		"next_slot_keys": GameState.next_round_slot_keys.duplicate(),
		"next_attachments": GameState.next_round_attachments.duplicate(true),
		"skip_save_load": GameState.skip_save_load,
	}


func _restore() -> void:
	GameState.match_target_wins = int(_saved.get("match_target_wins", 3))
	GameState.rule_no_player_reinforce = bool(_saved.get("rule_no_player_reinforce", false))
	GameState.rule_no_ai_reinforce = bool(_saved.get("rule_no_ai_reinforce", false))
	GameState.deployed_weapon_ids.assign(_saved.get("deployed_weapon_ids", []))
	GameState.deployed_slot_keys.assign(_saved.get("deployed_slot_keys", []))
	GameState.next_round_weapon_ids.assign(_saved.get("next_weapon_ids", []))
	GameState.next_round_slot_keys.assign(_saved.get("next_slot_keys", []))
	GameState.next_round_attachments = (_saved.get("next_attachments", {}) as Dictionary).duplicate(true)
	GameState.skip_save_load = bool(_saved.get("skip_save_load", true))


func _on_result(payload: Dictionary) -> void:
	_results.append(payload.duplicate(true))


func _on_begin(_index: int, payload: Dictionary) -> void:
	_begins.append(payload.duplicate(true))


func _on_reinforce(no_player: bool, no_ai: bool) -> void:
	_reinforce_events.append([no_player, no_ai])


func _last_result() -> Dictionary:
	if _results.is_empty():
		return {}
	return _results[_results.size() - 1]


func _run() -> void:
	var err: int = Net.host(7797, "pvp")
	_ok(err == OK and Net.online() and multiplayer.is_server(), "Net.host(pvp) 成功")
	GameState.match_target_wins = 3
	Net.reinforce_rules_changed.connect(_on_reinforce)

	_mf = MatchFlowScript.new()
	add_child(_mf)
	_mf.setup(self, null)
	_mf.round_result.connect(_on_result)
	_mf.round_begin.connect(_on_begin)
	_ok(bool(_mf.active()), "MatchFlow 激活")

	# ---- 1) 相对时长字段 + 中途加入者小局基线 ----
	GameState.deployed_weapon_ids = ["ar15"]
	GameState.deployed_slot_keys = ["large1"]
	Net.scores = {1: Net._blank_score()}
	_mf.begin_series()
	var bp: Dictionary = _begins[_begins.size() - 1] if _begins.size() > 0 else {}
	_ok(int(bp.get("ready_ms", -1)) == MatchFlowScript.READY_MS, "round_begin 带相对准备时长 ready_ms", bp.get("ready_ms", null))
	_ok(int(bp.get("ready_unix_msec", 0)) > 0, "round_begin 仍保留兼容字段 ready_unix_msec")
	# 中途加入的 peer 2：不在 _kill_base 里，累计 7 杀应整份记成本小局击杀
	Net.scores[2] = Net._blank_score()
	Net.scores[2]["kills"] = 7
	Net.scores[2]["deaths"] = 2
	Net.scores[2]["damage"] = 420
	_mf._finish_round(2, 7, 7)
	var p1: Dictionary = _last_result()
	var rs: Dictionary = p1.get("round_scores", {})
	var peer2_row: Dictionary = rs.get(2, {})
	_ok(int(peer2_row.get("kills", -1)) == 7, "中途加入者小局击杀不再记 0", peer2_row)
	_ok(int(peer2_row.get("damage", -1)) == 420, "中途加入者伤害增量正确", peer2_row)
	_ok(int(p1.get("settle_ms", -1)) == MatchFlowScript.SETTLE_MS, "结算包带相对结算时长 settle_ms", p1.get("settle_ms", null))
	_ok(int(p1.get("deadline_unix_msec", 0)) > 0, "结算包仍保留 deadline_unix_msec 兼容字段")
	_ok(int(p1.get("winner_id", 0)) == 2, "中途加入者成为胜者", p1.get("winner_id", null))

	# ---- 2) 对手退光：改写整场结束包也带相对结算时长 ----
	Net.scores = {1: Net._blank_score(), 2: Net._blank_score()}
	_mf.begin_series()
	_mf._finish_round(1, 3, 3)
	Net.scores.erase(2)
	_mf._on_peer_left(2)
	var pf: Dictionary = _last_result()
	_ok(bool(pf.get("match_over", false)), "对手退光整场结束")
	_ok(int(pf.get("settle_ms", -1)) == 2000, "退赛改写包 settle_ms=2000", pf.get("settle_ms", null))

	# ---- 3) 禁用玩家增援：主机权威 + 淘汰判局 ----
	Net.scores = {1: Net._blank_score(), 2: Net._blank_score()}
	Net.eliminated.clear()
	_mf.begin_series()
	var before_elim: int = _results.size()
	Net.broadcast_eliminated(2)
	var after_elim: int = _results.size()
	_ok(Net.eliminated.has(2), "主机广播淘汰标记")
	_ok(after_elim == before_elim + 1, "只剩一人时自动判这一小局结束", "%d -> %d" % [before_elim, after_elim])
	var pe: Dictionary = _last_result()
	_ok(int(pe.get("winner_id", 0)) == 1, "幸存者赢下小局", pe.get("winner_id", null))
	_ok(not bool(pe.get("match_over", false)), "淘汰只结束小局，系列赛继续")

	# 全灭不判胜（避免把 slot_0 误判成赢家）
	Net.scores = {1: Net._blank_score(), 2: Net._blank_score()}
	Net.eliminated.clear()
	_mf.begin_series()
	Net.eliminated[1] = true
	Net.eliminated[2] = true
	var before_all: int = _results.size()
	_mf.notify_eliminated(2)
	_ok(_results.size() == before_all, "所有玩家都淘汰时不误判胜者")

	# 主机在死亡上报时按规则把阵亡者标成淘汰
	Net.scores = {1: Net._blank_score(), 2: Net._blank_score()}
	Net.eliminated.clear()
	Net.world_no_player_reinforce = true
	Net._host_report_death(2, 1, 0)
	_ok(Net.eliminated.has(2), "禁用增援时死亡上报触发淘汰")
	_ok(int(Net.scores[1].get("kills", 0)) == 1 and int(Net.scores[2].get("deaths", 0)) == 1, "死亡上报仍正常计分")
	Net.world_no_player_reinforce = false
	Net.eliminated.clear()

	# ---- 4) 禁用增援规则：主机广播 + 开局同步下发 ----
	Net.broadcast_reinforce_rules(true, false)
	_ok(Net.world_no_player_reinforce and not Net.world_no_ai_reinforce, "主机广播禁用玩家增援")
	Net._recv_reinforce_rules(true, true)
	_ok(GameState.rule_no_player_reinforce and GameState.rule_no_ai_reinforce, "客户端收到禁用增援规则并写入 GameState")
	_ok(_reinforce_events.size() == 1 and bool(_reinforce_events[0][0]) and bool(_reinforce_events[0][1]), "客户端收到规则时发出信号刷新 UI", _reinforce_events)
	Net._recv_reinforce_rules(false, false)
	Net._sync_world(4242, "irregular", 0, "pvp", false, "medium", 0, 10, 5.0, "day", "ruined", 3, {}, true, false)
	_ok(Net.world_no_player_reinforce and GameState.rule_no_player_reinforce and not GameState.rule_no_ai_reinforce, "开局 _sync_world 下发禁用增援")
	Net._recv_reinforce_rules(false, false)
	Net._sync_world(Net.world_seed, "irregular", 0, "pvp", false, "medium", 0, 10, 5.0, "day", "ruined", 3, {}, false, false)
	Net.player_slot = 0

	# ---- 5) 个人对抗模式禁止互救 ----
	var rt: Node = NetRuntimeScript.new()
	add_child(rt)
	Net.game_mode = "pvp"
	_ok(bool(rt.call("_revive_forbidden")), "PVP 禁止互相救治")
	Net.game_mode = "deathmatch"
	_ok(bool(rt.call("_revive_forbidden")), "死亡竞赛禁止互相救治")
	Net.game_mode = "coop"
	_ok(not bool(rt.call("_revive_forbidden")), "合作模式仍允许救治")
	Net.game_mode = "pvp"
	rt.queue_free()

	# ---- 6) 部署物清场（注册表 + Net 镜像表） ----
	var dummy := Node3D.new()
	dummy.name = "McodeDummyDeploy"
	add_child(dummy)
	DeployField.register(dummy)
	Net._deploy_spawns[99] = {"def_id": "mine", "team": "player", "pos": Vector3.ZERO}
	_ok(DeployField.objects().has(dummy), "部署物登记进 DeployField")
	DeployField.clear_all()
	_ok(DeployField.objects().is_empty(), "clear_all 清空部署物注册表")
	_ok(dummy.is_queued_for_deletion(), "clear_all 释放旧部署物节点")
	_ok(Net._deploy_spawns.is_empty(), "clear_all 同时清空 Net 部署物镜像记录")

	# ---- 7) 结算面板倒计时：时钟偏差下仍按 settle_ms 倒数 ----
	await _check_round_panel()

	# ---- 8) 支援呼叫透传 caller_id ----
	var got: Array = []
	var cb := func(kind: String, pos: Vector3, from_player: bool, caller_id: int) -> void:
		got.append([kind, pos, from_player, caller_id])
	Net.support_called.connect(cb)
	Net._recv_support_call("mortar", Vector3(1, 2, 3), true, 7)
	_ok(got.size() == 1 and int(got[0][3]) == 7 and bool(got[0][2]), "支援呼叫广播带真实呼叫者 caller_id", got)
	Net.support_called.disconnect(cb)


func _check_round_panel() -> void:
	var unix_now := int(Time.get_unix_time_from_system() * 1000.0)
	var payload := {
		"round_index": 1, "winner_id": 1, "winner_name": "主机",
		"winner_slot": 0, "team_key": "slot_0", "round_kills": 3, "gap": 3,
		"team_wins": {"slot_0": 1, "slot_1": 0, "slot_2": 0, "slot_3": 0},
		"round_scores": {
			1: {"kills": 3, "deaths": 0, "assists": 0, "damage": 100, "taken": 0},
			2: {"kills": 0, "deaths": 3, "assists": 0, "damage": 0, "taken": 100},
		},
		"deadline_unix_msec": unix_now - 60000,
		"settle_ms": 10000,
		"match_over": false, "target_wins": 3,
	}
	var panel = RoundResultScript.new()
	add_child(panel)
	panel.show_result(payload, "slot_0")
	var left_skew: int = int(panel.get("_deadline_msec")) - Time.get_ticks_msec()
	_ok(left_skew >= 8500 and left_skew <= 10050, "主机时钟快 60 秒时仍按 settle_ms 倒数 10 秒", left_skew)
	panel.queue_free()
	await get_tree().process_frame

	var payload2: Dictionary = payload.duplicate(true)
	payload2.erase("settle_ms")
	payload2["deadline_unix_msec"] = unix_now + 4000
	var panel2 = RoundResultScript.new()
	add_child(panel2)
	panel2.show_result(payload2, "slot_0")
	var left_legacy: int = int(panel2.get("_deadline_msec")) - Time.get_ticks_msec()
	_ok(left_legacy >= 2500 and left_legacy <= 4050, "旧包按 Unix 截止时间折算本地倒计时", left_legacy)
	panel2.queue_free()
	await get_tree().process_frame
