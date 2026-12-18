extends Node

## 联机 PVP 小局状态机（主机权威）。
## 一个 Main 实例只跑一场"比赛"，比赛里可以连续跑多局（round_index 从 1 开始）。
##
## 队伍映射：本项目的 PVP 是个人死斗，没有 blue/red 阵营，出生点只是 6 个位置点。
## 因此"一方"就是 Net.player_slot 分配的槽位（0..3），team_wins 的键用
## "slot_0".."slot_3"，绝不为显示方便编造阵营。
##
## 小局结束沿用现有规则：本小局击杀数与次高者分差 >= GameState.win_kill_gap。
## 累计胜场达到 GameState.match_target_wins 且唯一领先即整场结束；
## 若目标为偶数双方同时达标（如 2:2），进入加时，继续下一局直到某方领先。

signal round_result(payload: Dictionary)
signal round_begin(index: int, payload: Dictionary)

## 结算展示时长（毫秒），与 payload.deadline_unix_msec 一致。
const SETTLE_MS := 10000
## 主机比客户端晚这么久才开下一局，给客户端的"截止时提交配装"留出网络时间。
const SETTLE_GRACE_MS := 500
## 每小局开始前的准备时长（毫秒）：冻结操作 + 倒计时，各端按同一个绝对时间解锁。
const READY_MS := 3000

var _main: Node = null
var _player: Node = null
var _active := false
var _settling := false
var _match_over_sent := false
var _overtime := false
## 已展示过的结算局号：RPC 重发/乱序时防止重复弹出结算。
var _shown_result_round := -1
## 主机记的结算截止（本机 ticks），客户端用 payload 里的 unix 毫秒折算。
var _settle_deadline_msec := 0
## 本小局基线：累计值 - 基线 = 本小局增量。
var _kill_base: Dictionary = {}
var _death_base: Dictionary = {}
var _assist_base: Dictionary = {}
var _damage_base: Dictionary = {}
var _taken_base: Dictionary = {}
## 最近一次结算包：对手中途退出时要用它改写成"整场结束"再广播一次。
var _last_result_payload: Dictionary = {}


func setup(main_node: Node, player_node: Node) -> void:
	_main = main_node
	_player = player_node
	_active = Net.online() and Net.game_mode == "pvp"
	if not _active:
		set_process(false)
		return
	Net.round_result.connect(_on_net_round_result)
	Net.round_begin.connect(_on_net_round_begin)
	# 有人掉线：剩一个人时没有对手可打，直接判剩者整场胜，否则会永远卡在当前小局。
	Net.peer_left.connect(_on_peer_left)
	# 禁用玩家增援局：有人阵亡淘汰后只剩一人时，由主机判他赢下本小局。
	Net.peer_eliminated.connect(notify_eliminated)
	set_process(true)


func active() -> bool:
	return _active


func in_settlement() -> bool:
	return _settling


func current_round() -> int:
	return GameState.round_index


## 主机在部署完成时调用：清空整场胜场并开第 1 小局。
func begin_series() -> void:
	if not _active or not Net.online() or not multiplayer.is_server():
		return
	_overtime = false
	_match_over_sent = false
	_settling = false
	_shown_result_round = -1
	GameState.round_index = 0
	GameState.team_wins = {"slot_0": 0, "slot_1": 0, "slot_2": 0, "slot_3": 0}
	Net.broadcast_win_target(GameState.match_target_wins)
	_start_round_host()


## 客户端部署完成时调用：向主机要最近一局状态（早开打时不会漏掉第 1 局）。
func request_state() -> void:
	if _active and Net.online() and Net.is_client():
		Net.request_round_state()


## main 在 Net.scores_changed 时调用；主机判定本小局是否结束。
func try_finish_round() -> void:
	if not _active or _settling or _match_over_sent:
		return
	if not Net.online() or not multiplayer.is_server():
		return
	if Net.scores.size() < 2:
		return
	var round_kills := _round_field("kills")
	var best_id := 0
	var best := 0
	var second := 0
	for raw_id in round_kills.keys():
		var pid := int(raw_id)
		var k := int(round_kills[pid])
		if k > best:
			second = best
			best = k
			best_id = pid
		elif k > second:
			second = k
	if best_id == 0 or best <= 0:
		return
	var gap := best - second
	if gap < GameState.win_kill_gap:
		return
	_finish_round(best_id, best, gap)


func _finish_round(winner_id: int, round_kills: int, gap: int, forfeit := false) -> void:
	_settling = true
	_settle_deadline_msec = Time.get_ticks_msec() + SETTLE_MS
	var slot := Net.slot_of(winner_id)
	var key := "slot_%d" % slot
	if winner_id > 0:
		GameState.team_wins[key] = int(GameState.team_wins.get(key, 0)) + 1

	var target := clampi(GameState.match_target_wins, 1, 99)
	var top := 0
	var leaders: Array = []
	for raw_key in GameState.team_wins.keys():
		var v := int(GameState.team_wins[raw_key])
		if v > top:
			top = v
			leaders = [raw_key]
		elif v == top:
			leaders.append(raw_key)
	var series_over := false
	var series_slot := -1
	var series_id := 0
	if forfeit:
		# 对手退光：这一小局判剩者胜，同时整场到此为止，不再打加时。
		series_over = true
		series_slot = slot
		series_id = winner_id
	elif top >= target:
		if leaders.size() == 1:
			series_over = true
			var leader_key := String(leaders[0])
			series_slot = int(leader_key.trim_prefix("slot_")) if leader_key.begins_with("slot_") else slot
			series_id = _peer_for_slot(series_slot)
		else:
			# 双方同时达标：不判胜，进入加时继续打。
			_overtime = true
	if _match_over_sent:
		series_over = true

	var round_scores := {}
	for raw_id in Net.scores.keys():
		var pid := int(raw_id)
		var s: Dictionary = Net.scores[raw_id]
		round_scores[pid] = {
			"kills": _delta(_kill_base, pid, int(s.get("kills", 0))),
			"deaths": _delta(_death_base, pid, int(s.get("deaths", 0))),
			"assists": _delta(_assist_base, pid, int(s.get("assists", 0))),
			"damage": _delta(_damage_base, pid, int(s.get("damage", 0))),
			"taken": _delta(_taken_base, pid, int(s.get("taken", 0))),
			"total_kills": int(s.get("kills", 0)),
			"total_deaths": int(s.get("deaths", 0)),
		}
	var payload := {
		"round_index": maxi(GameState.round_index, 1),
		"winner_id": winner_id,
		"winner_name": Net.display_name_for(winner_id),
		"winner_slot": slot,
		"team_key": key,
		"round_kills": round_kills,
		"gap": gap,
		"team_wins": GameState.team_wins.duplicate(true),
		"round_scores": round_scores,
		# 绝对 Unix 时间只做兼容/日志；各端倒计时优先用 settle_ms 相对时长，
		# 避免两端系统时钟差把 10 秒面板变成 0 秒或几十秒。
		"deadline_unix_msec": int(Time.get_unix_time_from_system() * 1000.0) + SETTLE_MS,
		"settle_ms": SETTLE_MS,
		"match_over": series_over,
		"series_winner_id": series_id if series_over else 0,
		"series_winner_slot": series_slot if series_over else -1,
		"overtime": _overtime,
		"target_wins": target,
	}
	if series_over:
		_match_over_sent = true
	_last_result_payload = payload.duplicate(true)
	Net.broadcast_round_result(payload)


## 局势已经打不下去了（对手全退）：用最近一次结算包改成"整场结束"再广播一次。
## 客户端面板按 match_over 自动切到"比赛结束"，7 秒后由 main 回大厅。
func _finish_series_by_forfeit(winner_id: int) -> void:
	if _match_over_sent:
		return
	_match_over_sent = true
	_settling = true
	var payload: Dictionary = _last_result_payload.duplicate(true)
	payload["match_over"] = true
	payload["winner_id"] = winner_id
	payload["winner_name"] = Net.display_name_for(winner_id) if winner_id > 0 else ""
	payload["winner_slot"] = Net.slot_of(winner_id) if winner_id > 0 else -1
	payload["series_winner_id"] = winner_id
	payload["series_winner_slot"] = Net.slot_of(winner_id) if winner_id > 0 else -1
	payload["deadline_unix_msec"] = int(Time.get_unix_time_from_system() * 1000.0) + 2000
	payload["settle_ms"] = 2000
	if not payload.has("round_index"):
		payload["round_index"] = maxi(GameState.round_index, 1)
	if not payload.has("team_wins"):
		payload["team_wins"] = GameState.team_wins.duplicate(true)
	if not payload.has("target_wins"):
		payload["target_wins"] = clampi(GameState.match_target_wins, 1, 99)
	payload["round_scores"] = payload.get("round_scores", {})
	Net.broadcast_round_result(payload)


## 主机：只剩一个人（或全走了）就收场。结算面板期间退出同样要收，否则 10 秒后
## 会开一个只有自己的下一局，_finish_round 又要求 >=2 人，永远停在那。
func _on_peer_left(_id: int) -> void:
	if not _active or _match_over_sent:
		return
	if not multiplayer.is_server():
		return
	if Net.scores.size() >= 2:
		return
	var survivor := 0
	for raw_id in Net.scores.keys():
		survivor = int(raw_id)
		break
	if _settling:
		_finish_series_by_forfeit(survivor)
	else:
		_finish_round(survivor, 0, 0, true)


func _process(_delta: float) -> void:
	if not _active or not _settling or _match_over_sent:
		return
	if not Net.online():
		return
	var now := Time.get_ticks_msec()
	if multiplayer.is_server():
		# 主机比客户端晚 SETTLE_GRACE_MS 开下一局，收得下客户端截止时的配装提交。
		if now < _settle_deadline_msec + SETTLE_GRACE_MS:
			return
		# 10 秒到：下一小局。结算标记先清掉，_start_round_host 会重新广播。
		# 人数不足不在开新局时兜底：单人 PvP 练习本来就只有自己，
		# "打不下去"只能由 peer_left（真的有人退出）来触发。
		_settling = false
		_settle_deadline_msec = 0
		_start_round_host()
		return
	if Net.is_client():
		# 客户端：结算一开始先占位提交，截到截止再提交一次——这一份才含 10 秒内改的配装。
		if now < _settle_deadline_msec:
			return
		Net.submit_next_loadout(GameState.next_round_weapon_ids,
			GameState.next_round_slot_keys, GameState.next_round_attachments.duplicate(true))
		_settling = false
		_settle_deadline_msec = 0


func _start_round_host() -> void:
	var index := maxi(GameState.round_index, 0) + 1
	# 局号必须落到 GameState，结算去重与 payload 都依赖它。
	GameState.round_index = index
	# 支援次数是"每小局"限制（用户 m02849）：新一局开始全部复位。
	# 冷却不清 —— 冷却跨小局继续跑，只有整局重开（main.gd 部署）才 clear。
	if Support.has_method("reset_round_uses"):
		Support.reset_round_uses()
	_kill_base = _snapshot_field("kills")
	_death_base = _snapshot_field("deaths")
	_assist_base = _snapshot_field("assists")
	_damage_base = _snapshot_field("damage")
	_taken_base = _snapshot_field("taken")

	var loadouts: Dictionary = {}
	# 主机本地：优先本局选择，空则沿用当前。
	var own := Net.validate_loadout(GameState.next_round_weapon_ids,
		GameState.next_round_slot_keys, GameState.next_round_attachments)
	if own.is_empty():
		# 没选武器但改了配件：沿用当前枪，把配件覆盖套上去。
		var kept := {}
		for raw_wid in GameState.next_round_attachments.keys():
			if GameState.deployed_weapon_ids.has(String(raw_wid)):
				kept[String(raw_wid)] = GameState.next_round_attachments[raw_wid]
		own = {
			"weapon_ids": GameState.deployed_weapon_ids.duplicate(),
			"slot_keys": GameState.deployed_slot_keys.duplicate(),
			"attachments": kept,
		}
	loadouts[1] = own
	# 客户端提交（已在校验通过时写入）；未提交的端不派发，保持当前配装。
	var submitted := Net.take_next_loadouts()
	for raw_peer in submitted.keys():
		loadouts[int(raw_peer)] = submitted[raw_peer]
	GameState.next_round_weapon_ids.clear()
	GameState.next_round_slot_keys.clear()
	GameState.next_round_attachments.clear()

	var payload := {
		"round_index": index,
		"team_wins": GameState.team_wins.duplicate(true),
		"target_wins": GameState.match_target_wins,
		"overtime": _overtime,
		"loadouts": loadouts,
		# 3 秒准备：ready_ms 是本端收到后还需等待的相对时长（不依赖两端时钟同步）；
		# ready_unix_msec 保留给旧客户端/自检的兼容断言。
		"ready_unix_msec": int(Time.get_unix_time_from_system() * 1000.0) + READY_MS,
		"ready_ms": READY_MS,
	}
	# 对齐累计统计，再开下一局（客户端据此刷新排行榜）。
	Net.broadcast_scores()
	Net.broadcast_round_begin(index, payload)


func _on_net_round_begin(index: int, payload: Dictionary) -> void:
	if not _active:
		return
	if index < GameState.round_index:
		return
	GameState.round_index = index
	# 客户端同样按小局复位支援次数，和主机各算各的（与冷却同策略，不广播）。
	if Support.has_method("reset_round_uses"):
		Support.reset_round_uses()
	_settling = false
	_settle_deadline_msec = 0
	round_begin.emit(index, payload)


func _on_net_round_result(payload: Dictionary) -> void:
	if not _active:
		return
	var index := int(payload.get("round_index", 0))
	var match_over := bool(payload.get("match_over", false))
	# 同一局可以再收一次"整场结束"的改写包（对手退出），但不能重放上一局的普通结算。
	if index < _shown_result_round:
		return
	if index == _shown_result_round and not match_over:
		return
	_shown_result_round = index
	_settling = true
	# 结算展示时长：优先用主机给的相对时长 settle_ms，重新折算成本机 ticks。
	# 旧包没有 settle_ms 才退回 Unix 截止时间；两端时钟偏差再大也不会把面板拖成 0 秒/几十秒。
	_settle_deadline_msec = Time.get_ticks_msec() + SETTLE_MS
	if payload.has("settle_ms"):
		var settle_ms := clampi(int(payload.get("settle_ms", SETTLE_MS)), 0, 120000)
		_settle_deadline_msec = Time.get_ticks_msec() + settle_ms
	else:
		var deadline_unix := int(payload.get("deadline_unix_msec", 0))
		if deadline_unix > 0:
			var now_unix := int(Time.get_unix_time_from_system() * 1000.0)
			var left := clampi(deadline_unix - now_unix, 0, 120000)
			_settle_deadline_msec = Time.get_ticks_msec() + left
	if bool(payload.get("match_over", false)):
		_match_over_sent = true
	# 配装提交不在这里做：10 秒结算面板里还能改，截止时由 _process 再提交一次。
	round_result.emit(payload)


func _snapshot_field(field: String) -> Dictionary:
	var out := {}
	for raw_id in Net.scores.keys():
		var s: Dictionary = Net.scores[raw_id]
		out[int(raw_id)] = int(s.get(field, 0))
	return out


func _round_field(field: String) -> Dictionary:
	var base := _kill_base
	match field:
		"deaths":
			base = _death_base
		"assists":
			base = _assist_base
		"damage":
			base = _damage_base
		"taken":
			base = _taken_base
	var out := {}
	for raw_id in Net.scores.keys():
		var pid := int(raw_id)
		var s: Dictionary = Net.scores[raw_id]
		out[pid] = _delta(base, pid, int(s.get(field, 0)))
	return out


func _delta(base: Dictionary, peer_id: int, total: int) -> int:
	# 中途加入的玩家不在小局基线里：他加入前没有战绩，累计值就是本小局增量。
	# 以前这里返回 0，导致中途加入者击杀永远记成 0、战报空白、也不会触发结算。
	if not base.has(peer_id):
		return maxi(total, 0)
	return maxi(total - int(base[peer_id]), 0)


## 主机：禁用玩家增援局里有人阵亡。只剩一名未淘汰的玩家时直接判他赢下本小局
## （按普通小局结算，系列赛继续）；全灭或还有多人存活时先不开新局。
func notify_eliminated(peer_id: int) -> void:
	if not _active or _settling or _match_over_sent:
		return
	if not Net.online() or not multiplayer.is_server():
		return
	if peer_id <= 0:
		return
	# 只统计计分表里的玩家（主机自己与已连上的客户端）；scores 可能滞后一帧，
	# 淘汰者一定在 scores 里，没在的 peer 直接忽略。
	if not Net.scores.has(peer_id):
		return
	var survivors: Array = []
	for raw_id in Net.scores.keys():
		var pid := int(raw_id)
		if not Net.eliminated.has(pid):
			survivors.append(pid)
	if survivors.size() != 1:
		return
	var winner_id := int(survivors[0])
	if winner_id == 0:
		return
	var round_kills := _round_field("kills")
	var best := int(round_kills.get(winner_id, 0))
	var second := 0
	for raw_key in round_kills.keys():
		if int(raw_key) == winner_id:
			continue
		second = maxi(second, int(round_kills[raw_key]))
	_finish_round(winner_id, maxi(best, 1), maxi(best - second, 0))


func _peer_for_slot(slot: int) -> int:
	if slot == 0:
		return 1
	for raw_id in Net.scores.keys():
		var pid := int(raw_id)
		if Net.slot_of(pid) == slot:
			return pid
	return 0
