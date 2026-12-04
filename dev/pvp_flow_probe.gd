extends Node

## PvP 连续小局流程自检（headless，本机当主机跑，不需要真人客户端）。
## 覆盖：局号递增、胜场累加、加时判定、整场结束、payload 字段、配装校验、重复结算去重。
## 跑法：godot --headless --path <项目> res://dev/pvp_flow_probe.tscn

const MatchFlowScript := preload("res://scripts/game/match_flow.gd")

var fails: int = 0
var mf: Node = null
var results: Array = []
var begins: Array = []
var begin_payloads: Array = []
var _dup_count: int = 0


func _ready() -> void:
	print("PVPFLOW: 开始")
	var err: int = Net.host(7799, "pvp")
	_check("Net.host 成功", err == OK)
	_check("联机且为主机", Net.online() and multiplayer.is_server())

	GameState.match_target_wins = 2
	GameState.deployed_weapon_ids = ["ar15"]
	GameState.deployed_slot_keys = ["large1"]
	GameState.round_index = 0
	GameState.next_round_weapon_ids.clear()
	GameState.next_round_slot_keys.clear()

	mf = MatchFlowScript.new()
	add_child(mf)
	mf.setup(self, null)
	mf.round_result.connect(_on_result)
	mf.round_begin.connect(_on_begin)
	_check("MatchFlow 已激活", mf.active())

	# ---- 第 1 小局 ----
	mf.begin_series()
	_check("开局局号=1", int(GameState.round_index) == 1)
	_check("开局胜场清零", _wins("slot_0") == 0 and _wins("slot_1") == 0)
	_check("开局广播 round_begin", begins.size() == 1)
	# 3 秒准备：round_begin 必须带绝对准备截止时间，各端按它折算才能同时开打。
	var rp: Dictionary = begin_payloads[0] if begin_payloads.size() > 0 else {}
	var ready_unix := int(rp.get("ready_unix_msec", 0))
	var now_unix := int(Time.get_unix_time_from_system() * 1000.0)
	_check("round_begin 带准备截止时间", ready_unix > now_unix)
	_check("准备时长约 3 秒",
		ready_unix - now_unix <= MatchFlowScript.READY_MS and ready_unix - now_unix > 1000)

	mf._finish_round(1, 3, 3)
	_check("结算产生 payload", results.size() == 1)
	var p1: Dictionary = results[0] if results.size() > 0 else {}
	_check("payload 局号=1", int(p1.get("round_index", 0)) == 1)
	_check("胜方 slot_0", int(p1.get("winner_slot", -1)) == 0)
	_check("胜场 slot_0=1", _wins("slot_0") == 1)
	_check("胜场表有 4 个槽位", (p1.get("team_wins", {}) as Dictionary).size() == 4)
	_check("有结算截止时间", int(p1.get("deadline_unix_msec", 0)) > 0)
	_check("首局未结束整场", not bool(p1.get("match_over", false)))
	_check("payload 含本局战绩", (p1.get("round_scores", {}) as Dictionary).has(1))
	_check("结算后进入结算期", mf.in_settlement())

	# ---- 10 秒到，自动开第 2 小局 ----
	mf._settle_deadline_msec = 0
	mf._process(0.0)
	_check("自动开第 2 小局", int(GameState.round_index) == 2)
	_check("第 2 小局广播 round_begin", begins.size() == 2)
	_check("累计胜场保留", _wins("slot_0") == 1)
	_check("退出结算期", not mf.in_settlement())

	# ---- 第 2 小局：达到目标胜场，整场结束 ----
	mf._finish_round(1, 4, 4)
	var p2: Dictionary = results[1] if results.size() > 1 else {}
	_check("达到目标即整场结束", bool(p2.get("match_over", false)))
	_check("系列赛胜者=peer 1", int(p2.get("series_winner_id", 0)) == 1)
	_check("整场胜场 slot_0=2", _wins("slot_0") == 2)

	# ---- 加时：双方同时达到目标 ----
	mf.begin_series()
	_check("重开系列赛清零胜场", _wins("slot_0") == 0)
	GameState.team_wins["slot_0"] = 1
	GameState.team_wins["slot_1"] = 2
	mf._finish_round(1, 3, 3)
	var p3: Dictionary = results[2] if results.size() > 2 else {}
	_check("平分达标判加时", bool(p3.get("overtime", false)) and not bool(p3.get("match_over", false)))

	# ---- 配装校验 ----
	var bad: Dictionary = Net.validate_loadout(["no_such_gun"], ["large1"])
	_check("非法武器被拒", bad.is_empty())
	var good: Dictionary = Net.validate_loadout(["ar15"], ["large1"])
	_check("合法配装通过", not good.is_empty() and (good.get("weapon_ids", []) as Array).size() == 1)
	# 配件必须跟着配装一起提交并校验（旧实现读的是主机自己的字典，等于没校验客户端）。
	var with_att: Dictionary = Net.validate_loadout(["ar15"], ["large1"],
		{"ar15": {"muzzle": "flash_hider"}})
	_check("合法配件随配装通过",
		not with_att.is_empty() and (with_att.get("attachments", {}) as Dictionary).has("ar15"))
	var bad_att: Dictionary = Net.validate_loadout(["ar15"], ["large1"],
		{"ar15": {"muzzle": "no_such_attachment"}})
	_check("不存在的配件被拒", bad_att.is_empty())
	var off_gun: Dictionary = Net.validate_loadout(["ar15"], ["large1"],
		{"akm": {"muzzle": "flash_hider"}})
	_check("没带上的枪的配件被丢弃",
		not off_gun.is_empty() and (off_gun.get("attachments", {}) as Dictionary).is_empty())

	# ---- 对手中途退出：判剩者胜，别卡在同一局 ----
	mf.begin_series()
	_check("重开系列赛局号=1", int(GameState.round_index) == 1)
	Net.scores = {1: Net._blank_score()}
	var before_forfeit: int = results.size()
	mf._on_peer_left(2)
	var pf: Dictionary = results[before_forfeit] if results.size() > before_forfeit else {}
	_check("对手全退立即整场结束", bool(pf.get("match_over", false)))
	_check("对手全退判剩者胜", int(pf.get("series_winner_id", 0)) == 1)

	# 结算面板期间退出：也要收场，否则 10 秒后会开一个只有自己的下一局。
	mf.begin_series()
	Net.scores = {1: Net._blank_score()}
	mf._finish_round(1, 3, 3)
	var before_settle_leave: int = results.size()
	mf._on_peer_left(2)
	var pf2: Dictionary = results[before_settle_leave] if results.size() > before_settle_leave else {}
	_check("结算期退出也广播整场结束", bool(pf2.get("match_over", false)))

	# ---- 重复结算去重（客户端路径）----
	var before: int = results.size()
	mf._shown_result_round = 1
	var dup_payload: Dictionary = {"round_index": 1, "winner_id": 1, "team_wins": {"slot_0": 1}}
	mf._on_net_round_result(dup_payload)
	mf._on_net_round_result(dup_payload)
	_check("同一局结算只展示一次", results.size() == before)

	Net.leave()
	print("PVPFLOW: 失败=%d" % fails)
	if fails == 0:
		print("PVPFLOW: 通过")
	get_tree().quit(1 if fails > 0 else 0)


func _on_result(payload: Dictionary) -> void:
	results.append(payload)


func _on_begin(index: int, _payload: Dictionary) -> void:
	begins.append(index)
	begin_payloads.append(_payload.duplicate(true))


func _wins(key: String) -> int:
	return int((GameState.team_wins as Dictionary).get(key, 0))


func _check(name: String, ok: bool) -> void:
	if ok:
		print("PVPFLOW: OK  ", name)
	else:
		fails += 1
		print("PVPFLOW: FAIL ", name)
