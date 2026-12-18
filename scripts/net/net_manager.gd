extends Node

## 局域网联机管理器（autoload: Net）。
## 只负责连接、房间信息与主机种子广播；实时战斗同步在 NetRuntime 里。
## 用 ENetMultiplayerPeer，不引入 Steam 或任何外部插件。

signal peer_joined(id: int)
signal peer_left(id: int)
signal seed_ready
signal connected
signal connection_failed(reason: String)
signal night_changed(night: bool)
## 主机改了任务时段（day/night/cycle）；客户端更新按钮状态与轮换。
signal time_mode_changed(mode: String, night: bool)
## 主机开始昼夜切换过渡；所有端一起冻住、黑屏、换时段。
signal time_transition_started(next_night: bool)
signal scores_changed
## 主机掷出的空投：所有端用同一份位置和清单各自生成箱子，拾取只进本地背包。
signal airdrop_spawned(pos: Vector3, loot: Array)
## 主机在部署台改地图/敌人数/派系后广播；客户端据此重建同种子地图。
signal world_params_changed(map_id: String, map_size: String, enemy_count: int,
	win_gap: int, respawn: float, faction: String)
## PVP/死亡竞赛分出胜负。所有端显示同一个获胜者。
signal match_over(winner_id: int, kills: int, gap: int)
## 联机 PVP 小局结算（主机权威）；所有端走同一个显示路径。
signal round_result(payload: Dictionary)
## 联机 PVP 下一小局开始；所有端按同一份配装/出生点复位。
signal round_begin(index: int, payload: Dictionary)
## 玩家阵亡掉落：所有端按同一份清单生成本地箱子。
signal death_loot_spawned(pos: Vector3, items: Array)
## 主机受理了一次支援呼叫：客户端据此做纯视觉复刻（不结算伤害）。
signal support_called(kind: String, pos: Vector3, from_player: bool, caller_id: int)
## 主机算好的无人机侦察名单（敌人下标），客户端按同一份名单挂标。
signal recon_targets(center: Vector3, indices: PackedInt32Array)
## 直升机机体位置（主机每 0.5 秒一包）。客户端只按它摆模型，不自己算航线。
signal heli_state(pos: Vector3, yaw: float)
## 对局真正开打。部署界面等它，收到才切场景进战场。
signal match_started
## 房间成员显示名变了（有人改名或新人报到）。大厅与队友头顶标签据此刷新。
signal names_changed
## PVP 预设规则变了：部署台据此重建武器列表并裁剪已选配装。
signal rules_changed
## 主机改了“禁用玩家/AI 增援”：客户端只读跟随。
signal reinforce_rules_changed(no_player: bool, no_ai: bool)
## “禁用玩家增援”局里一名玩家阵亡（本小局不能再复活）；主机判定后广播给所有端。
signal peer_eliminated(id: int)

const PORT := 7777
const MAX_PLAYERS := 4

## 对局是否已经开始。主机开局时置真；后加入的客户端连上就补发一次开局，
## 这样它们跳过部署界面直接进战场。
var match_running := false
## 部署页上点了"准备"的玩家。主机最后按这一份判断能不能开局。
var deploy_ready: Array[int] = []
## peer id -> 显示名。主机权威：客户端报到时把名字报给主机，主机存好后广播整份。
## 没收到名字的 peer 回退成"玩家 N"，所以这张表为空也不影响联机。
var peer_names: Dictionary = {}

## 主机生成、客户端通过 reliable RPC 收到。两边必须用同一个种子建图，
## 否则敌人出生顺序不同，按 squad.enemies 下标同步会全部错位。
var world_seed := 0
var world_faction := "irregular"
## 对局模式：coop 合作清剿 / pvp 玩家对抗。主机在大厅决定，客户端跟随主机同步。
var game_mode := "coop"
## 世界时段由主机决定；客户端在部署台不能改。
var world_night := false
## 任务时段模式：day / night / cycle。
var world_time_mode := "day"
## 地图种类：ruined 废墟街区 / district 临城街区。两张都是随包分发的（临城街区按尺寸读
## assets/maps/presets/临城街区_*.json），两端文件一致、建图又是纯数据驱动，
## 所以联机可以直接选临城街区，不需要额外同步布局——同步的只是"选哪一张"。
var world_map_id := "ruined"
## 地图大小：主机在开局前确定，客户端建图前读取。
var world_map_size := "medium"
## 联机开局参数：晚加入的客户端也拿到当前地图规模/敌人数/胜负规则。
var world_enemy_count := -1
var world_win_gap := 10
var world_respawn := 5.0
## PVP/死亡竞赛计分：peer id -> {"kills","deaths","assists","damage","taken"}，主机权威。
## assists/damage/taken 只做统计与结算展示，不参与胜负判定。
var scores: Dictionary = {}
## 目标胜场：主机在部署台确定，_sync_world 与 broadcast_win_target 下发给客户端。
var world_target_wins := 3
## PVP 预设模式的规则（见 scripts/game/match_presets.gd）。只在 game_mode == "pvp" 时
## 有内容；合作与死亡竞赛始终是空字典，校验方按"空 = 不限制"处理。
var world_rules: Dictionary = {}
## 禁用玩家/AI 增援：主机权威。开局随 _sync_world 下发，房间页改动也广播。
var world_no_player_reinforce := false
var world_no_ai_reinforce := false
## “禁用玩家增援”局里已阵亡的 peer（只在本小局内有效，新小局清空）。
var eliminated: Dictionary = {}
## 最后一次造成伤害的来源（助攻候选）；last_attacker_id 是击杀归属。
var last_attacker_prev_id := 0
## 最近一次小局包（begin/result），后加入或晚部署的客户端请求补发。
var round_state_kind := ""
var round_state_payload: Dictionary = {}
## 客户端提交的下一小局配装：peer id -> {"weapon_ids": Array, "slot_keys": Array}。
## 主机校验后才写入；非法提交直接丢弃（该端沿用上一局）。
var next_loadouts: Dictionary = {}
## 最近一次直升机机体状态；客户端复刻时读它做插值。
var heli_last_pos := Vector3.ZERO
var heli_last_yaw := 0.0
var last_attacker_id := 0
var last_attacker_msec := 0
## 主机分配 0..MAX_PLAYERS-1 的固定槽位，避免随机 peer id 取模后撞位。
var player_slot := 0
var _peer_slots: Dictionary = {}

## 部署物同步：net_id -> 场景节点。主机侧是权威实例，客户端是 visual_only 镜像。
## net_id 由主机自增分配；回合清理时随 DeployField.clear_all() 一起清。
var _deploy_mirrors: Dictionary = {}
## net_id → 生成参数。后加入的玩家要按这份记录补建镜像，不能从节点上倒推。
var _deploy_spawns: Dictionary = {}
var _deploy_next_id := 1

# 已经进入对局（NetRuntime 就绪）的 peer。主机的状态只发给这些 peer，
# 否则客户端还在建图时每 15Hz 都会打一条"节点不存在"的报错。
var _runtime_peers: Array[int] = []
var host_runtime_ready := false


func _ready() -> void:
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)


func host(port: int = PORT, mode: String = "coop") -> Error:
	leave()
	game_mode = _valid_mode(mode)
	var peer := ENetMultiplayerPeer.new()
	# ENet 的 max_clients 是“不含主机”的客户端数：槽位只有 0..MAX_PLAYERS-1，
	# 主机占 0，最多再进 MAX_PLAYERS-1 人；传 MAX_PLAYERS 会放进一个无槽位可用的第 5 人。
	var err := peer.create_server(port, MAX_PLAYERS - 1)
	if err != OK:
		peer.close()
		return err
	multiplayer.multiplayer_peer = peer
	world_seed = randi()
	world_faction = _current_faction()
	world_night = GameState.night_mode
	world_time_mode = GameState.time_mode
	world_map_id = GameState.map_id
	world_map_size = GameState.map_size
	# PVP 是纯玩家对抗：敌人数由模式钉死，不沿用上一局清剿留下的数字。
	world_enemy_count = 0 if mode == "pvp" else GameState.enemy_count_override
	world_win_gap = GameState.win_kill_gap
	world_respawn = GameState.respawn_time
	world_target_wins = clampi(GameState.match_target_wins, 1, 99)
	# 禁用增援是主机权威：以房主部署台的设置为准，随 _sync_world 下发给每个客户端。
	world_no_player_reinforce = GameState.rule_no_player_reinforce
	world_no_ai_reinforce = GameState.rule_no_ai_reinforce
	eliminated.clear()
	# PVP 预设由主机在部署台重新选；上一场留下的规则不能带进新房间。
	world_rules.clear()
	if game_mode == "pvp":
		GameState.set_match_rules({})
	scores = {1: _blank_score()}
	player_slot = 0
	round_state_kind = ""
	round_state_payload.clear()
	next_loadouts.clear()
	# 房主没有"准备"按钮：开始行动就是房主的态度，所以开局判定的名单里先放上自己。
	# 之前房主永远不在 deploy_ready 里，all_ready 恒为假，"开始行动"永久禁用。
	deploy_ready = [1]
	peer_names = {1: GameState.player_name}
	# 主机本地也发一次，让"世界已确定"只有一个出口，主机不等待。
	seed_ready.emit()
	return OK


func join(ip: String, port: int = PORT) -> Error:
	leave()
	var peer := ENetMultiplayerPeer.new()
	var err := peer.create_client(ip, port)
	if err != OK:
		peer.close()
		return err
	multiplayer.multiplayer_peer = peer
	return OK


## 断开并清空 multiplayer_peer。只 close 不置空的话 online() 会误判成仍在房间。
func leave() -> void:
	var peer := multiplayer.multiplayer_peer
	if peer != null and not (peer is OfflineMultiplayerPeer):
		peer.close()
	multiplayer.multiplayer_peer = null
	_runtime_peers.clear()
	_peer_slots.clear()
	clear_deploy_mirrors()
	host_runtime_ready = false
	match_running = false
	round_state_kind = ""
	round_state_payload.clear()
	next_loadouts.clear()
	eliminated.clear()
	world_no_player_reinforce = false
	world_no_ai_reinforce = false
	# 小局序号属于单场比赛：退出/重开时必须归零，否则下一场的第 1 局会因"旧包"被丢弃。
	GameState.round_index = 0
	GameState.team_wins.clear()
	deploy_ready.clear()
	peer_names.clear()
	player_slot = 0
	game_mode = "coop"
	world_rules.clear()
	GameState.set_match_rules({})


func online() -> bool:
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer is OfflineMultiplayerPeer:
		return false
	# 客户端只认"已连上"：ENet 刚挂上 peer 时状态还是 CONNECTING，
	# 这时候发 rpc 会报 "Trying to call an RPC via a multiplayer peer which is not connected"，
	# 名字/准备状态就会丢一次（房间页于是显示"玩家 N"、准备名单为空）。
	if multiplayer.is_server():
		return true
	return peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func is_client() -> bool:
	return online() and not multiplayer.is_server()


func local_id() -> int:
	return multiplayer.get_unique_id() if online() else 1


## 客户端必须在加载 main 之前拿到种子、派系和模式，否则地图/规则对不上。
@rpc("authority", "call_remote", "reliable")
func _sync_world(seed_value: int, faction: String, slot: int, mode: String,
		night := false, map_size := "medium", enemy_count := -1,
		win_gap := 10, respawn := 5.0, time_mode := "day", map_id := "ruined",
		win_target := 3, rules := {}, no_player_reinforce := false,
		no_ai_reinforce := false) -> void:
	world_seed = seed_value
	world_faction = faction
	player_slot = clampi(slot, 0, MAX_PLAYERS - 1)
	# 客户端不能自选模式/时段/地图尺寸，一律跟主机。
	game_mode = _valid_mode(mode)
	world_night = night
	world_time_mode = time_mode if time_mode in GameState.TIME_MODES else "day"
	world_map_id = map_id
	world_map_size = map_size
	world_enemy_count = enemy_count
	world_win_gap = win_gap
	world_respawn = respawn
	world_target_wins = clampi(win_target, 1, 99)
	# 客户端只读：目标胜场由主机下发，UI 不允许本地改。
	GameState.match_target_wins = world_target_wins
	# PVP 预设规则同理：客户端只跟随，部署台里的选择按钮对客户端只读。
	world_rules = rules.duplicate(true) if typeof(rules) == TYPE_DICTIONARY else {}
	GameState.set_match_rules(world_rules)
	# 禁用增援也只听主机的：客户端房间页的开关只读显示这份值。
	world_no_player_reinforce = no_player_reinforce
	world_no_ai_reinforce = no_ai_reinforce
	GameState.rule_no_player_reinforce = no_player_reinforce
	GameState.rule_no_ai_reinforce = no_ai_reinforce
	reinforce_rules_changed.emit(world_no_player_reinforce, world_no_ai_reinforce)
	seed_ready.emit()


## 主机在部署台改了白天/夜晚后广播；客户端更新环境与敌人夜视装备。
@rpc("authority", "call_remote", "reliable")
func _recv_world_night(night: bool) -> void:
	world_night = night
	GameState.night_mode = night
	night_changed.emit(night)


func broadcast_world_night(night: bool) -> void:
	world_night = night
	if online() and multiplayer.is_server():
		_recv_world_night.rpc(night)


## 主机在部署台改了任务时段：把模式（day/night/cycle）和当前昼夜一起下发。
@rpc("authority", "call_remote", "reliable")
func _recv_world_time(mode: String, night: bool) -> void:
	world_time_mode = mode if mode in GameState.TIME_MODES else "day"
	world_night = night
	GameState.time_mode = world_time_mode
	GameState.night_mode = night
	time_mode_changed.emit(world_time_mode, night)


func broadcast_world_time(mode: String, night: bool) -> void:
	world_time_mode = mode
	world_night = night
	if online() and multiplayer.is_server():
		_recv_world_time.rpc(mode, night)


## 主机在部署台改 PVP 预设：立刻下发，客户端照着裁剪自己的配装与武器列表。
@rpc("authority", "call_remote", "reliable")
func _recv_world_rules(rules: Dictionary) -> void:
	world_rules = rules.duplicate(true)
	GameState.set_match_rules(world_rules)
	rules_changed.emit()


func broadcast_world_rules(rules: Dictionary) -> void:
	world_rules = rules.duplicate(true)
	GameState.set_match_rules(world_rules)
	if online() and multiplayer.is_server():
		_recv_world_rules.rpc(rules)
	rules_changed.emit()


## 昼夜切换过渡：主机负责计时，到点通知所有端一起黑屏换时段。
@rpc("authority", "call_remote", "reliable")
func _recv_time_transition(next_night: bool) -> void:
	time_transition_started.emit(next_night)


func broadcast_time_transition(next_night: bool) -> void:
	if online() and multiplayer.is_server():
		_recv_time_transition.rpc(next_night)


## 替身命中后由开枪端发到目标玩家：目标本地 Player 沿用原有护甲/受击/死亡流程。
## 合作与 PVP 都允许友伤，不做开关；amount=0 表示这一发被护甲挡下，也会打断治疗。
@rpc("any_peer", "call_remote", "reliable")
func apply_player_damage(amount: float, part: String,
		ammo_id := "", armor_part := "", ai_source := false,
		from_dir := Vector3.ZERO) -> void:
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	if ai_source:
		# 敌人开枪打中联机队友：伤害照常结算，但击杀/伤害统计不能记到主机玩家头上，
		# 否则合作模式里"AI 打死的人"全成了房主的战绩。留空 = 环境击杀。
		last_attacker_id = 0
		last_attacker_prev_id = 0
		last_attacker_msec = 0
	else:
		if sender != last_attacker_id:
			last_attacker_prev_id = last_attacker_id
		last_attacker_id = sender
		last_attacker_msec = Time.get_ticks_msec()
	# 数值做一次上限钳制：旧客户端/异常包不能一发打出天文数字。
	var safe_amount := clampf(amount, 0.0, 500.0)
	var player = get_tree().get_first_node_in_group("player")
	if player != null and player.has_method("take_hit"):
		# 只记录实际扣掉的血量（护甲挡下时 take_hit 不扣血，差值就是 0）。
		# 玩家没有 HP 了：用血容量差除以 BLOOD_PER_DAMAGE 折算成伤害。
		var blood_before := float(player.get("blood"))
		var downed_before := float(player.get("downed_hp"))
		player.take_hit(safe_amount, part, ammo_id, armor_part, from_dir)
		var lost := (blood_before - float(player.get("blood"))) / float(Player.BLOOD_PER_DAMAGE) \
				+ (downed_before - float(player.get("downed_hp")))
		var dealt := int(round(maxf(lost, 0.0)))
		if dealt > 0 and not ai_source:
			if multiplayer.is_server():
				_host_add_damage(sender, multiplayer.get_unique_id(), dealt)
			else:
				_host_add_damage.rpc_id(1, sender, multiplayer.get_unique_id(), dealt)


## 其他端开枪：我们这边没有这发子弹的射线，只能按"枪口+方向"重放
## 枪声、掠过头顶的破空声和弹着特效——否则队友/敌人的交火对你完全无声无痕。
func report_remote_shot(origin: Vector3, dir: Vector3, sfx_id: String,
		suppressed := false) -> void:
	if not online() or sfx_id == "":
		return
	_recv_remote_shot.rpc(origin, dir, sfx_id, suppressed)


@rpc("any_peer", "call_local", "unreliable")
func _recv_remote_shot(origin: Vector3, dir: Vector3, sfx_id: String,
		suppressed := false) -> void:
	if multiplayer.get_remote_sender_id() == multiplayer.get_unique_id():
		return
	# 对方装消音器时，我们听到的也必须是闷响，不能是他那边的爆音原样放大。
	Sfx.play_shot_at(sfx_id, origin, Sfx.gunshot_volume(sfx_id) - 3.0,
		randf_range(0.95, 1.05), suppressed)
	var player = get_tree().get_first_node_in_group("player")
	if player == null:
		return
	var ear: Vector3 = player.global_position + Vector3(0, 1.5, 0)
	var to_ear := ear - origin
	var along: float = clampf(to_ear.dot(dir), 0.0, 220.0)
	var closest := origin + dir * along
	var miss := closest.distance_to(ear)
	# 真破空声只在子弹确实从身边飞过时出现（0.5~3 米）。
	if along > 1.0 and miss < 3.0:
		Sfx.play_at("whiz", closest, -6.0, randf_range(0.92, 1.08))
	# 弹着：按同一方向重新打一条射线，打中场景就补灰尘/火花。
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * 220.0)
	if player is CollisionObject3D:
		query.exclude = [player.get_rid()]
	var hit: Dictionary = space.intersect_ray(query)
	if hit.is_empty():
		return
	var collider = hit.get("collider")
	if collider is CharacterBody3D or collider == null:
		return
	var kind := "concrete"
	if collider.is_in_group("training_targets"):
		kind = "metal"
	HitFx.bullet_hole(hit["position"], hit["normal"])
	if HitFx.has_method("impact"):
		HitFx.call("impact", kind, hit["position"], hit["normal"])


## 本地玩家死亡时调用：把击杀归属交给主机累计，再广播给所有端。
func report_death(killer_id: int) -> void:
	if not online():
		return
	# 超过 8 秒的旧攻击者视为环境死亡，避免失血/摔死算到上一个射击者头上。
	var assist_id := last_attacker_prev_id
	if Time.get_ticks_msec() - last_attacker_msec > 8000:
		killer_id = 0
		assist_id = 0
	var victim_id := multiplayer.get_unique_id()
	# 助攻只认"最后一个不同来源"；和击杀者/自己相同就不算。
	if assist_id == killer_id or assist_id == victim_id or assist_id == 0:
		assist_id = 0
	if multiplayer.is_server():
		_host_report_death(victim_id, killer_id, assist_id)
	else:
		_host_report_death.rpc_id(1, victim_id, killer_id, assist_id)


## 主机广播“禁用增援”规则改动（大厅房间页的开关调用）。
func broadcast_reinforce_rules(no_player: bool, no_ai: bool) -> void:
	world_no_player_reinforce = no_player
	world_no_ai_reinforce = no_ai
	if online() and multiplayer.is_server():
		_recv_reinforce_rules.rpc(no_player, no_ai)


@rpc("authority", "call_remote", "reliable")
func _recv_reinforce_rules(no_player: bool, no_ai: bool) -> void:
	world_no_player_reinforce = no_player
	world_no_ai_reinforce = no_ai
	GameState.rule_no_player_reinforce = no_player
	GameState.rule_no_ai_reinforce = no_ai
	reinforce_rules_changed.emit(no_player, no_ai)


## 主机广播某位玩家已阵亡；客户端据此把他从“存活者”里剔除并显示观战提示。
func broadcast_eliminated(id: int) -> void:
	if id <= 0:
		return
	eliminated[id] = true
	if online() and multiplayer.is_server():
		_recv_eliminated.rpc(id)
	peer_eliminated.emit(id)


@rpc("authority", "call_remote", "reliable")
func _recv_eliminated(id: int) -> void:
	if id <= 0:
		return
	eliminated[id] = true
	peer_eliminated.emit(id)


@rpc("any_peer", "call_remote", "reliable")
func _host_report_death(victim_id: int, killer_id: int, assist_id := 0) -> void:
	if not multiplayer.is_server():
		return
	_ensure_score(victim_id)
	scores[victim_id]["deaths"] = int(scores[victim_id].get("deaths", 0)) + 1
	if killer_id != 0 and killer_id != victim_id:
		_ensure_score(killer_id)
		scores[killer_id]["kills"] = int(scores[killer_id].get("kills", 0)) + 1
	if assist_id != 0 and assist_id != victim_id and assist_id != killer_id:
		_ensure_score(assist_id)
		scores[assist_id]["assists"] = int(scores[assist_id].get("assists", 0)) + 1
	_recv_scores.rpc(scores)
	_recv_scores(scores)
	# 禁用玩家增援：阵亡即本小局淘汰，由主机记录并广播；客户端不能自己决定复不复生。
	if world_no_player_reinforce and (game_mode == "pvp" or game_mode == "deathmatch"):
		broadcast_eliminated(victim_id)


## 受击端上报"实际扣血"；主机只累加统计，不参与任何伤害结算。
@rpc("any_peer", "call_remote", "reliable")
func _host_add_damage(attacker_id: int, victim_id: int, amount: int) -> void:
	if not multiplayer.is_server():
		return
	var safe := clampi(amount, 0, 500)
	if safe <= 0 or attacker_id == 0:
		return
	_ensure_score(attacker_id)
	_ensure_score(victim_id)
	scores[attacker_id]["damage"] = int(scores[attacker_id].get("damage", 0)) + safe
	scores[victim_id]["taken"] = int(scores[victim_id].get("taken", 0)) + safe


func _blank_score() -> Dictionary:
	return {"kills": 0, "deaths": 0, "assists": 0, "damage": 0, "taken": 0}


func _ensure_score(peer_id: int) -> void:
	if not scores.has(peer_id):
		scores[peer_id] = _blank_score()
	else:
		# 向后兼容旧存档/旧包：缺的统计字段补 0。
		for key in ["kills", "deaths", "assists", "damage", "taken"]:
			if not scores[peer_id].has(key):
				scores[peer_id][key] = 0


@rpc("authority", "call_remote", "reliable")
func _recv_scores(data: Dictionary) -> void:
	scores = data.duplicate(true)
	scores_changed.emit()


## 主机调用；客户端收到后由 AirdropManager 生成本地箱子。
@rpc("authority", "call_remote", "reliable")
func _recv_airdrop(pos: Vector3, loot: Array) -> void:
	airdrop_spawned.emit(pos, loot)


func broadcast_airdrop(pos: Vector3, loot: Array) -> void:
	if online() and multiplayer.is_server():
		_recv_airdrop.rpc(pos, loot)


## 部署台只有主机能改地图种类/大小/敌人数/派系；广播后客户端重建同一张图。
func broadcast_world_params(map_size: String, enemy_count: int,
		win_gap: int, respawn: float, faction := "", map_id := "") -> void:
	if map_id != "":
		world_map_id = map_id
	world_map_size = map_size
	world_enemy_count = enemy_count
	world_win_gap = win_gap
	world_respawn = respawn
	if faction != "":
		world_faction = faction
	if online() and multiplayer.is_server():
		_recv_world_params.rpc(world_map_id, map_size, enemy_count, win_gap, respawn,
			world_faction)


@rpc("authority", "call_remote", "reliable")
func _recv_world_params(map_id: String, map_size: String, enemy_count: int,
		win_gap: int, respawn: float, faction := "") -> void:
	if map_id != "":
		world_map_id = map_id
	world_map_size = map_size
	world_enemy_count = enemy_count
	world_win_gap = win_gap
	world_respawn = respawn
	if faction != "":
		world_faction = faction
	world_params_changed.emit(world_map_id, map_size, enemy_count, win_gap, respawn,
		world_faction)


func broadcast_match_over(winner_id: int, kills: int, gap: int) -> void:
	match_over.emit(winner_id, kills, gap)
	if online() and multiplayer.is_server():
		_recv_match_over.rpc(winner_id, kills, gap)


@rpc("authority", "call_remote", "reliable")
func _recv_match_over(winner_id: int, kills: int, gap: int) -> void:
	match_over.emit(winner_id, kills, gap)


## ---- 联机 PVP 小局 ----
## 目标胜场由主机下发；客户端只读写入 GameState。
@rpc("authority", "call_remote", "reliable")
func _recv_win_target(target: int) -> void:
	world_target_wins = clampi(target, 1, 99)
	GameState.match_target_wins = world_target_wins


func broadcast_win_target(target: int) -> void:
	world_target_wins = clampi(target, 1, 99)
	GameState.match_target_wins = world_target_wins
	if online() and multiplayer.is_server():
		_recv_win_target.rpc(world_target_wins)


func slot_of(peer_id: int) -> int:
	if peer_id == 1:
		return 0
	return int(_peer_slots.get(peer_id, 0))


## 主机把整份计分发一遍（小局开始/结算时对齐客户端统计）。
func broadcast_scores() -> void:
	if online() and multiplayer.is_server():
		_recv_scores.rpc(scores)
		_recv_scores(scores)


func broadcast_round_begin(index: int, payload: Dictionary) -> void:
	# 新小局开始：上一小局的淘汰名单作废，所有端都能重新上场。
	eliminated.clear()
	GameState.round_index = index
	if payload.has("team_wins"):
		GameState.team_wins = (payload["team_wins"] as Dictionary).duplicate(true)
	payload["kind"] = "begin"
	payload["round_index"] = index
	round_state_kind = "begin"
	round_state_payload = payload.duplicate(true)
	round_begin.emit(index, payload)
	if online() and multiplayer.is_server():
		_recv_round_begin.rpc(index, payload)


@rpc("authority", "call_remote", "reliable")
func _recv_round_begin(index: int, payload: Dictionary) -> void:
	# 旧包直接丢弃：小局序号只前进不后退。
	if index < GameState.round_index:
		return
	eliminated.clear()
	GameState.round_index = index
	if payload.has("team_wins"):
		GameState.team_wins = (payload["team_wins"] as Dictionary).duplicate(true)
	round_state_kind = "begin"
	round_state_payload = payload.duplicate(true)
	round_begin.emit(index, payload)


func broadcast_round_result(payload: Dictionary) -> void:
	var index := int(payload.get("round_index", GameState.round_index))
	GameState.round_index = maxi(index, GameState.round_index)
	if payload.has("team_wins"):
		GameState.team_wins = (payload["team_wins"] as Dictionary).duplicate(true)
	payload["kind"] = "result"
	round_state_kind = "result"
	round_state_payload = payload.duplicate(true)
	round_result.emit(payload)
	if online() and multiplayer.is_server():
		_recv_round_result.rpc(payload)


@rpc("authority", "call_remote", "reliable")
func _recv_round_result(payload: Dictionary) -> void:
	var index := int(payload.get("round_index", 0))
	if index < GameState.round_index:
		return
	GameState.round_index = index
	if payload.has("team_wins"):
		GameState.team_wins = (payload["team_wins"] as Dictionary).duplicate(true)
	round_state_kind = "result"
	round_state_payload = payload.duplicate(true)
	round_result.emit(payload)


## 晚部署/后加入的客户端向主机要最近一局状态（begin 或 result）。
func request_round_state() -> void:
	# 注意：MultiplayerAPI 没有 is_client()，只有 is_server()。
	# 以前这里调 multiplayer.is_client() 会直接抛脚本错误 → 客户端永远要不到小局状态。
	if online() and not multiplayer.is_server():
		_host_request_round_state.rpc_id(1)


@rpc("any_peer", "call_remote", "reliable")
func _host_request_round_state() -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	if round_state_kind == "result":
		_recv_round_result.rpc_id(sender, round_state_payload)
	elif round_state_kind == "begin":
		_recv_round_begin.rpc_id(sender, int(round_state_payload.get("round_index", 0)),
			round_state_payload)


## 客户端结算阶段提交下一局配装；主机校验失败就丢弃（沿用上一局）。
## attachments: wid -> {slot: aid}，由结算面板写入 GameState.next_round_attachments。
## 配件必须跟武器一起提交：主机手里没有别人的存档字典，只能就着提交内容校验。
func submit_next_loadout(weapon_ids: Array, slot_keys: Array,
		attachments: Dictionary = {}) -> void:
	if online() and not multiplayer.is_server():
		_host_submit_loadout.rpc_id(1, weapon_ids, slot_keys, attachments)


@rpc("any_peer", "call_remote", "reliable")
func _host_submit_loadout(weapon_ids: Array, slot_keys: Array,
		attachments: Dictionary = {}) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	var checked := validate_loadout(weapon_ids, slot_keys, attachments)
	if checked.is_empty():
		next_loadouts.erase(sender)
	else:
		next_loadouts[sender] = checked


## 主机端校验：武器在白名单、槽位合法且不重复、配件存在且能装。
## attachments 是提交方自己带来的"下一局覆盖"（wid -> {slot: aid}）。以前这里读主机
## 自己的 attachments_by_weapon，等于用别人的配装去校验别人，客户端换过的配件既没被
## 校验过，还可能被主机的无关条目顶掉。现在只校验提交内容，缺省则不校验配件。
func validate_loadout(weapon_ids: Array, slot_keys: Array,
		attachments: Dictionary = {}) -> Dictionary:
	if weapon_ids.is_empty() or weapon_ids.size() > 3:
		return {}
	if slot_keys.size() != weapon_ids.size():
		return {}
	var valid_slots := ["large1", "large2", "sidearm"]
	var used := {}
	var out_ids: Array[String] = []
	var out_keys: Array[String] = []
	for i in weapon_ids.size():
		var wid := String(weapon_ids[i])
		var key := String(slot_keys[i])
		if not GameState.WEAPON_IDS.has(wid):
			return {}
		if not valid_slots.has(key) or used.has(key):
			return {}
		# PVP 预设：这把枪/这个槽位本局不许带就直接判非法，整份提交作废。
		if not GameState.match_weapon_allowed(wid):
			return {}
		if not GameState.match_slot_allowed(key):
			return {}
		used[key] = true
		out_ids.append(wid)
		out_keys.append(key)
		var map: Dictionary = attachments.get(wid, {})
		if typeof(map) != TYPE_DICTIONARY:
			return {}
		for slot in map.keys():
			var aid := String(map[slot])
			if aid == "":
				continue
			var slot_name := String(slot)
			if not Items.SLOTS.has(slot_name):
				return {}
			if Items.attachment(aid).is_empty():
				return {}
			if not Items.attachment_allowed(aid, wid, slot_name):
				return {}
	# 不在提交配装里的枪，其配件条目直接丢掉，避免给别人装上一把没带的枪的配件。
	var out_attach := {}
	for raw_wid in attachments.keys():
		var wid2 := String(raw_wid)
		if out_ids.has(wid2):
			out_attach[wid2] = attachments[raw_wid]
	return {"weapon_ids": out_ids, "slot_keys": out_keys, "attachments": out_attach}


## 主机结算时取走本局提交，并清空，避免下一局复用旧数据。
func take_next_loadouts() -> Dictionary:
	var out := next_loadouts.duplicate(true)
	next_loadouts.clear()
	return out


## 阵亡者的客户端把背包清单广播给所有人，各端在相同位置生成箱子。
func broadcast_death_loot(pos: Vector3, items: Array) -> void:
	death_loot_spawned.emit(pos, items)
	if online():
		_recv_death_loot.rpc(pos, items)


@rpc("any_peer", "call_remote", "reliable")
func _recv_death_loot(pos: Vector3, items: Array) -> void:
	death_loot_spawned.emit(pos, items)


## ---- 呼叫式支援（主机权威）----
## 客户端投出标记弹后只把「种类 + 落点」发给主机；打击与伤害全部在主机执行，
## 客户端收到广播后只复刻模型/曳光/光柱。这样支援伤害天然只结算一次，
## 也不用为它再开一条伤害广播。
## 两个信号必须分开：support_requested 只在主机、给真正执行用；
## support_called 只在客户端、给纯视觉复刻用。主机如果也接 support_called，
## 就会「自己执行一遍 + 复刻一遍」，模型重影、伤害翻倍。
## 冷却保持「投出方本地计时」：主机不替别人算冷却，避免两端各自计时互相打架。
signal support_requested(kind: String, pos: Vector3, from_player: bool, caller_id: int)

@rpc("any_peer", "call_remote", "reliable")
func _host_support_call(kind: String, pos: Vector3, from_player: bool) -> void:
	# 收到客户端请求：交给主机的 Support 真正执行（它会自己再广播一次给客户端）。
	# 呼叫者 id 取 RPC 发送方（get_remote_sender_id），不信客户端自报的 id。
	support_requested.emit(kind, pos, from_player, multiplayer.get_remote_sender_id())


## 返回 false 表示这一发没发出去（peer 还没握手完/已断开），
## 调用方据此退化成「本地只放视觉」，避免玩家点了没反应。
## multiplayer.online() 本身不保证连接已建立，漏了这道检查就会在
## 刚进房间时刷 "Trying to call an RPC via a multiplayer peer which is not connected"。
func request_support_on_host(kind: String, pos: Vector3, from_player: bool) -> bool:
	if not online() or multiplayer.is_server():
		return false
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return false
	_host_support_call.rpc_id(1, kind, pos, from_player)
	return true


## 主机执行后广播给客户端复刻。call_remote：主机本地不会再收到，不会重复执行。
func broadcast_support_call(kind: String, pos: Vector3, from_player: bool, caller_id: int = 0) -> void:
	if not online() or not multiplayer.is_server():
		return
	_recv_support_call.rpc(kind, pos, from_player, caller_id)


@rpc("authority", "call_remote", "reliable")
func _recv_support_call(kind: String, pos: Vector3, from_player: bool, caller_id: int = 0) -> void:
	support_called.emit(kind, pos, from_player, caller_id)


## ---- 手持盾牌状态（主机权威）----
## 玩家本机状态变化时调用：id 是手持道具 id（目前只有 ballistic_shield），
## shield_up 是是否举盾，crack_stage 是裂纹档 0/1/2。
## 主机：直接写收到上报的替身镜像再广播；客户端：先报主机，由主机统一转发。
## 单人/还没连上时安全空转，不产生任何 RPC 报错。
func report_gear_state(id: String, shield_up: bool, crack_stage: int) -> void:
	if not online():
		return
	var stage := clampi(crack_stage, 0, 2)
	if multiplayer.is_server():
		# 主机自己的第一人称模型由 player.gd 负责，这里只把状态发给各客户端。
		_broadcast_gear_state(multiplayer.get_unique_id(), id, shield_up, stage)
		return
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	_host_gear_state.rpc_id(1, id, shield_up, stage)


## 客户端上报：主机先写本地替身镜像，再转发给其它已进入对局的客户端。
@rpc("any_peer", "call_remote", "reliable")
func _host_gear_state(id: String, shield_up: bool, crack_stage: int) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	var stage := clampi(crack_stage, 0, 2)
	_apply_gear_mirror(sender, id, shield_up, stage)
	_broadcast_gear_state(sender, id, shield_up, stage)


## 主机广播：跳过发送者和主机自己——发送者本地已有第一人称模型。
func _broadcast_gear_state(who: int, id: String, shield_up: bool, crack_stage: int) -> void:
	if not online() or not multiplayer.is_server():
		return
	for raw_id in _runtime_peers:
		var peer_id := int(raw_id)
		if peer_id == who or peer_id == multiplayer.get_unique_id():
			continue
		_recv_gear_state.rpc_id(peer_id, who, id, shield_up, crack_stage)


@rpc("authority", "call_remote", "reliable")
func _recv_gear_state(who: int, id: String, shield_up: bool, crack_stage: int) -> void:
	_apply_gear_mirror(who, id, shield_up, clampi(crack_stage, 0, 2))


## 按 peer id 找到联机替身并写入状态。替身还没建好时安静跳过，
## 下一次真实变化会再广播一次。
func _apply_gear_mirror(who: int, id: String, shield_up: bool, crack_stage: int) -> void:
	if who <= 0 or who == multiplayer.get_unique_id():
		return
	for node in get_tree().get_nodes_in_group("remote_players"):
		if is_instance_valid(node) and int(node.get("peer_id")) == who:
			node.call("apply_gear_state", id, shield_up, crack_stage)
			return


## ---- 部署物同步（主机权威）----
## 客户端只上报"我放了什么 / 剪到哪一节"，主机校验后生成权威实例并广播；
## 伤害、引信、剪切结算全在主机，客户端只维护 visual_only 镜像播表现。
## net_id 由主机自增分配，映射放在 _deploy_mirrors；DeployField.clear_all() 会一起清。
## 位置校验留到 6 米：放置距离本身约 3.4 米，余量用于容忍替身位置包络延迟。
const DEPLOY_PLACE_RANGE := 6.0


## 客户端放置后调用；主机自己放置时也走这里（登记本地已有节点）。
## 返回 >0：主机已分配的 net_id；-1：已发给主机、等广播；0：未联机或校验不通过。
func request_deploy_on_host(def_id: String, pos: Vector3, yaw: float, length: float) -> int:
	if not online():
		return 0
	if not GearDefs.is_deployable(def_id):
		return 0
	if multiplayer.is_server():
		# 主机自己放的：场景里已经有本地权威节点，认领它，不再生成第二份。
		var local := _find_local_deploy(def_id, "player", pos)
		if local == null:
			return 0
		var id := _alloc_deploy_id()
		local.set("net_id", id)
		local.set("visual_only", false)
		local.set_meta("owner_peer", multiplayer.get_unique_id())
		_deploy_mirrors[id] = local
		broadcast_deploy(id, def_id, "player", pos, yaw, length)
		return id
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return 0
	_host_deploy_request.rpc_id(1, def_id, pos, yaw, length)
	return -1


## 客户端上报：主机校验后生成权威实例，再广播给所有客户端。
@rpc("any_peer", "call_remote", "reliable")
func _host_deploy_request(def_id: String, pos: Vector3, yaw: float, length: float) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	if not GearDefs.is_deployable(def_id):
		return
	var origin := _peer_origin(sender)
	if origin == null or origin.global_position.distance_to(pos) > DEPLOY_PLACE_RANGE:
		# 离放置者太远：要么包被伪造，要么替身还没建好；拒绝并让客户端撤掉本地实例。
		_deny_deploy(sender, def_id, pos)
		return
	# 人类玩家统一用 player 阵营；敌方 AI 的部署物不走这条 RPC。
	var team := "player"
	if _count_owner_deploys(def_id, sender) >= GearDefs.max_per_round(def_id):
		_deny_deploy(sender, def_id, pos)
		return
	var node := _spawn_deploy_node(def_id, team, pos, yaw, length, false)
	if node == null:
		return
	var id := _alloc_deploy_id()
	node.set("net_id", id)
	node.set_meta("owner_peer", sender)
	_deploy_mirrors[id] = node
	broadcast_deploy(id, def_id, team, pos, yaw, length)


## 主机广播：本机先按 net_id 认领/建镜像（幂等），再让客户端走同一条路径。
func broadcast_deploy(net_id: int, def_id: String, team: String, pos: Vector3,
		yaw: float, length: float) -> void:
	if not online() or not multiplayer.is_server():
		return
	if net_id <= 0:
		return
	_apply_deploy_mirror(net_id, def_id, team, pos, yaw, length, false)
	_recv_deploy.rpc(net_id, def_id, team, pos, yaw, length)


## 客户端收到主机的部署广播：按 net_id 建纯表现镜像。
@rpc("authority", "call_remote", "reliable")
func _recv_deploy(net_id: int, def_id: String, team: String, pos: Vector3,
		yaw: float, length: float) -> void:
	_apply_deploy_mirror(net_id, def_id, team, pos, yaw, length, true)


## 统一的镜像落点：同一 net_id 只建一次；放置端本地已有的同位置节点直接认领，
## 避免"本地先放了一份 + 广播又建一份"造成双模型、双碰撞、注册表翻倍。
func _apply_deploy_mirror(net_id: int, def_id: String, team: String, pos: Vector3,
		yaw: float, length: float, visual_only := true) -> Node3D:
	if net_id <= 0 or not GearDefs.is_deployable(def_id):
		return null
	var existing: Node = _deploy_mirrors.get(net_id)
	if is_instance_valid(existing):
		return existing as Node3D
	_deploy_mirrors.erase(net_id)
	var local := _find_local_deploy(def_id, team, pos)
	if local != null:
		local.set("net_id", net_id)
		local.set("visual_only", visual_only)
		_deploy_mirrors[net_id] = local
		_deploy_spawns[net_id] = {"def_id": def_id, "team": team,
			"pos": pos, "yaw": yaw, "length": length}
		return local
	var node := _spawn_deploy_node(def_id, team, pos, yaw, length, visual_only)
	if node == null:
		return null
	node.set("net_id", net_id)
	_deploy_mirrors[net_id] = node
	_deploy_spawns[net_id] = {"def_id": def_id, "team": team,
		"pos": pos, "yaw": yaw, "length": length}
	return node


## 生成一个部署物实例并挂到当前场景。先 add_child 再摆位：
## _ready() 里会注册 DeployField、建视觉体，顺序反了会先拿到零点坐标。
func _spawn_deploy_node(def_id: String, team: String, pos: Vector3, yaw: float,
		length: float, visual_only: bool) -> Node3D:
	var tree := get_tree()
	if tree == null or tree.current_scene == null:
		return null
	var node: Node3D = null
	match def_id:
		"ap_mine":
			node = DeployedMine.new()
		"wire_obstacle":
			var wire := DeployedWire.new()
			wire.configure_distance(maxf(1.5, length))
			node = wire
		"security_camera":
			node = DeployedCamera.new()
		_:
			return null
	var obj := node as DeployedObject
	if obj == null:
		return null
	obj.setup(def_id, team)
	obj.visual_only = visual_only
	tree.current_scene.add_child(node)
	node.global_position = pos
	node.global_rotation = Vector3(0.0, yaw, 0.0)
	return node


## 找"本端已经生成、还没拿到 net_id"的同款部署物。放置端本地实例、
## 主机自己放的权威实例都靠它认领；其它端的镜像 net_id 已非 0，不会被误认。
func _find_local_deploy(def_id: String, team: String, pos: Vector3) -> Node3D:
	for raw in DeployField.objects():
		var obj := raw as Node3D
		if obj == null or not is_instance_valid(obj):
			continue
		if int(obj.get("net_id")) != 0:
			continue
		if String(obj.get("def_id")) != def_id or String(obj.get("team")) != team:
			continue
		if obj.global_position.distance_to(pos) <= 0.35:
			return obj
	return null


## 主机查发送者位置：用联机替身，代替不存在的 Player 引用。
func _peer_origin(peer_id: int) -> Node3D:
	for node in get_tree().get_nodes_in_group("remote_players"):
		if is_instance_valid(node) and int(node.get("peer_id")) == peer_id:
			return node as Node3D
	return null


## 按放置者统计同类数量：上限是"每人每件"，不是全队共享，
## 否则第二个队友连一颗雷都放不出来。
func _count_owner_deploys(def_id: String, owner_id: int) -> int:
	var total := 0
	for raw in DeployField.objects():
		if String(raw.get("def_id")) != def_id:
			continue
		if int(raw.get_meta("owner_peer", 1)) == owner_id:
			total += 1
	return total


## 主机本地结算后调用：先写本端权威实例，再广播给客户端。
## 客户端调用只把"剪切/武装进度"报给主机；hp 与引爆永远由主机下发，
## 所以客户端无法靠改状态包给自己刷伤害。
func report_deploy_state(net_id: int, hp: float, armed: bool,
		cut_progress: float, detonated: bool, power := -1.0) -> void:
	if not online() or net_id <= 0:
		return
	if multiplayer.is_server():
		_apply_deploy_mirror_state(net_id, hp, armed, cut_progress, detonated, power)
		_recv_deploy_object_state.rpc(net_id, hp, armed, cut_progress, detonated, power)
		return
	var peer := multiplayer.multiplayer_peer
	if peer == null or peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	_host_deploy_state.rpc_id(1, net_id, armed, cut_progress, power)


## 主机收客户端上报：只接受"进度往前推"，hp/引爆不从客户端取。
## 电量只允许客户端把已知比例报上来（比如它那端先断的信号），主机仍可覆盖。
@rpc("any_peer", "call_remote", "reliable")
func _host_deploy_state(net_id: int, armed: bool, cut_progress: float, power := -1.0) -> void:
	if not multiplayer.is_server():
		return
	if multiplayer.get_remote_sender_id() == 0:
		return
	var node := deploy_mirror(net_id)
	if node == null:
		return
	var obj := node as DeployedObject
	if obj == null:
		return
	var progress := maxf(obj.net_cut_progress(), clampf(cut_progress, 0.0, 1.0))
	var host_power := obj.net_power()
	obj.apply_net_state(obj.hp, obj.armed or armed, progress, false, host_power)
	# 写回后统一广播一次，让发起端之外的其它客户端也看到同一进度。
	_recv_deploy_object_state.rpc(net_id, obj.hp, obj.armed, progress, false, host_power)
	if obj.hp <= 0.0:
		_deploy_mirrors.erase(net_id)
		_deploy_spawns.erase(net_id)


## 名字不能叫 _recv_deploy_state：部署页的"就绪名单"已经占了那个 RPC 名。
@rpc("authority", "call_remote", "reliable")
func _recv_deploy_object_state(net_id: int, hp: float, armed: bool,
		cut_progress: float, detonated: bool, power := -1.0) -> void:
	_apply_deploy_mirror_state(net_id, hp, armed, cut_progress, detonated, power)


## 把主机状态写回本端镜像；具体字段由 DeployedObject.apply_net_state 及各子类处理。
func _apply_deploy_mirror_state(net_id: int, hp: float, armed: bool,
		cut_progress: float, detonated: bool, power := -1.0) -> void:
	var node := deploy_mirror(net_id)
	if node == null:
		return
	var obj := node as DeployedObject
	if obj == null:
		return
	obj.apply_net_state(hp, armed, cut_progress, detonated, power)
	if detonated or obj.hp <= 0.0:
		_deploy_mirrors.erase(net_id)
		_deploy_spawns.erase(net_id)


## 取一个镜像节点；已释放/正在释放的条目顺手清掉，避免映射越攒越多。
func deploy_mirror(net_id: int) -> Node3D:
	var node: Node = _deploy_mirrors.get(net_id)
	if not is_instance_valid(node) or node.is_queued_for_deletion():
		_deploy_mirrors.erase(net_id)
		return null
	return node as Node3D


func deploy_mirror_count() -> int:
	for raw_id in _deploy_mirrors.keys().duplicate():
		deploy_mirror(int(raw_id))
	return _deploy_mirrors.size()


## 回合/重新部署时清空：映射与节点一起清。team 非空时只清该阵营（换边/重连用）。
func clear_deploy_mirrors(team := "") -> void:
	for raw_id in _deploy_mirrors.keys().duplicate():
		var node: Node = _deploy_mirrors.get(raw_id)
		if not is_instance_valid(node):
			_deploy_mirrors.erase(raw_id)
			continue
		if team != "" and String(node.get("team")) != team:
			continue
		if not node.is_queued_for_deletion():
			node.queue_free()
		_deploy_mirrors.erase(raw_id)
		_deploy_spawns.erase(raw_id)
	if team == "":
		_deploy_next_id = 1
		_deploy_spawns.clear()


## 主机拒绝某个客户端的放置：让客户端把"只有自己看得见"的本地实例清掉，
## 否则会留一个占着位置、主机又不认的孤儿节点。
func _deny_deploy(peer_id: int, def_id: String, pos: Vector3) -> void:
	if not multiplayer.is_server() or peer_id <= 0:
		return
	_recv_deploy_denied.rpc_id(peer_id, def_id, pos)


@rpc("authority", "call_remote", "reliable")
func _recv_deploy_denied(def_id: String, pos: Vector3) -> void:
	var local := _find_local_deploy(def_id, "player", pos)
	if local == null or int(local.get("net_id")) != 0:
		return
	local.queue_free()


## 后加入的玩家：把当前所有部署物的生成参数补发一遍，再补一次状态包。
## 只发给新 peer，已经在场的客户端不会重复建镜像。
func _sync_deploy_mirrors_to(peer_id: int) -> void:
	if not multiplayer.is_server() or peer_id <= 0:
		return
	for raw_id in _deploy_spawns.keys().duplicate():
		var id := int(raw_id)
		var node := deploy_mirror(id)
		if node == null:
			continue
		var spawn: Dictionary = _deploy_spawns.get(id, {})
		if spawn.is_empty():
			continue
		var pos: Vector3 = spawn.get("pos", Vector3.ZERO)
		_recv_deploy.rpc_id(peer_id, id, String(spawn.get("def_id", "")),
			String(spawn.get("team", "player")), pos,
			float(spawn.get("yaw", 0.0)), float(spawn.get("length", 0.0)))
		var obj := node as DeployedObject
		if obj == null:
			continue
		_recv_deploy_object_state.rpc_id(peer_id, id, obj.hp, obj.armed,
			obj.net_cut_progress(), false, obj.net_power())


func _alloc_deploy_id() -> int:
	var id := _deploy_next_id
	_deploy_next_id += 1
	return id


## 无人机侦察名单：主机按 squad.enemies 的下标算好半径内的敌人，两端按同一份下标挂标。
func broadcast_recon_targets(center: Vector3, indices: PackedInt32Array) -> void:
	recon_targets.emit(center, indices)
	if online() and multiplayer.is_server():
		_recv_recon_targets.rpc(center, indices)


@rpc("authority", "call_remote", "reliable")
func _recv_recon_targets(center: Vector3, indices: PackedInt32Array) -> void:
	recon_targets.emit(center, indices)


## 直升机机体位置：航线由主机算，客户端只按这包数据摆模型，
## 避免两端各飞一条随机航线（看起来像两架飞机）。
@rpc("authority", "call_remote", "unreliable")
func _recv_heli_state(pos: Vector3, yaw: float) -> void:
	heli_last_pos = pos
	heli_last_yaw = yaw
	heli_state.emit(pos, yaw)


func broadcast_heli_state(pos: Vector3, yaw: float) -> void:
	if not online() or not multiplayer.is_server():
		return
	_recv_heli_state.rpc(pos, yaw)


func _valid_mode(mode: String) -> String:
	if mode == "pvp" or mode == "deathmatch":
		return mode
	return "coop"


## 主机的 NetRuntime 就绪后调用：只通知已经 load 完 main 的客户端。
func mark_host_runtime_ready() -> void:
	host_runtime_ready = true
	for id in _runtime_peers:
		rpc_id(id, "_host_runtime_ready")


func runtime_peer_ids() -> Array[int]:
	return _runtime_peers.duplicate()


## 客户端在自己的 NetRuntime 就绪后调用。打在 /root/Net 上，
## 这个节点两边永远存在，所以不会出现"找不到节点"的报错。
@rpc("any_peer", "call_remote", "reliable")
func announce_runtime() -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	if not _runtime_peers.has(sender):
		_runtime_peers.append(sender)
	print("NET: 客户端 %d 报运行时就绪（主机 id=%d 模式=%s 已就绪=%s）" % [
		sender, multiplayer.get_unique_id(), game_mode, str(_runtime_peers)])
	if host_runtime_ready:
		rpc_id(sender, "_host_runtime_ready")


@rpc("authority", "call_remote", "reliable")
func _host_runtime_ready() -> void:
	host_runtime_ready = true


## 部署页里"已就绪的客户端"。主机用它判断能不能开局。
func runtime_ready_peers() -> Array:
	return _runtime_peers.duplicate()


## 部署页的"准备"：主机自己直接记，客户端报给主机，主机再把整份名单广播回去。
func set_deploy_ready() -> void:
	if multiplayer.is_server():
		var me := multiplayer.get_unique_id()
		if not deploy_ready.has(me):
			deploy_ready.append(me)
		rpc("_recv_deploy_state", deploy_ready)
	else:
		rpc_id(1, "_recv_deploy_ready")


@rpc("any_peer", "call_remote", "reliable")
func _recv_deploy_ready() -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0 or deploy_ready.has(sender):
		return
	deploy_ready.append(sender)
	rpc("_recv_deploy_state", deploy_ready)


@rpc("authority", "call_remote", "reliable")
func _recv_deploy_state(list: Array) -> void:
	deploy_ready = []
	for raw in list:
		deploy_ready.append(int(raw))


## 房间成员：主机（peer 1）+ 其他所有连接 + 自己。部署界面照这个列表画玩家行。
## 注意客户端视角下 get_peers() 里本来就有主机 1，所以不能无条件再补一个 1——
## 旧写法在客户端得到 [1, 1]，两行都写成"主机"，就是"所有人都显示主机"的来源。
func room_members() -> Array:
	var me := multiplayer.get_unique_id() if online() else 0
	var out: Array = [1]
	for raw_id in multiplayer.get_peers():
		var id := int(raw_id)
		if id != 1 and not out.has(id):
			out.append(id)
	if me != 0 and not out.has(me):
		out.append(me)
	# 自己排最后：主机 1 永远在最上，其他人按 id 升序。
	var others: Array = []
	for id in out:
		if int(id) != 1:
			others.append(int(id))
	others.sort()
	var sorted: Array = [1]
	sorted.append_array(others)
	return sorted


## 房间成员显示名：优先用同步过来的名字，没收到时退回"玩家 N"。
func display_name_for(id: int) -> String:
	var text := String(peer_names.get(id, "")).strip_edges()
	if text == "":
		return "玩家 %d" % id
	return text


## 本机显示名。改名字只有这一个入口：先写本地配置，再同步给房间里其他人。
func set_player_name(value: String) -> void:
	GameState.set_player_name(value)
	if online():
		var me := multiplayer.get_unique_id()
		peer_names[me] = GameState.player_name
		if multiplayer.is_server():
			_broadcast_names()
		else:
			_client_send_name.rpc_id(1, GameState.player_name)
	names_changed.emit()


## 客户端报到时把名字发给主机；主机收到后写表并广播整份。
@rpc("any_peer", "call_remote", "reliable")
func _client_send_name(display_name: String) -> void:
	if not multiplayer.is_server():
		return
	var sender := multiplayer.get_remote_sender_id()
	if sender == 0:
		return
	peer_names[sender] = GameState.sanitize_player_name(display_name)
	_broadcast_names()


@rpc("authority", "call_remote", "reliable")
func _recv_names(table: Dictionary) -> void:
	peer_names.clear()
	for raw_id in table.keys():
		peer_names[int(raw_id)] = String(table[raw_id])
	names_changed.emit()


func _broadcast_names() -> void:
	if multiplayer.get_peers().is_empty():
		return
	rpc("_recv_names", peer_names)


## 主机按"开始行动"。广播给所有客户端后自己也开始。
func begin_match() -> void:
	if not multiplayer.is_server():
		return
	match_running = true
	rpc("_recv_start_match")
	match_started.emit()


## 对局结束后回到大厅时清掉，否则下一局会被当成"已经在跑"。
func clear_match_running() -> void:
	match_running = false


@rpc("authority", "call_remote", "reliable")
func _recv_start_match() -> void:
	match_running = true
	match_started.emit()


func _on_peer_connected(id: int) -> void:
	if multiplayer.is_server():
		var slot := _free_slot()
		_peer_slots[id] = slot
		rpc_id(id, "_sync_world", world_seed, world_faction, slot, game_mode,
			world_night, world_map_size, world_enemy_count,
			world_win_gap, world_respawn, world_time_mode, world_map_id,
			world_target_wins, world_rules, world_no_player_reinforce,
			world_no_ai_reinforce)
		# 对局已经在跑：后加入的人跳过部署界面，直接进战场。
		if match_running:
			rpc_id(id, "_recv_start_match")
			# 中途加入的人看不到已经摆好的地雷/铁丝网/摄像头，这里补一遍。
			_sync_deploy_mirrors_to(id)
		if not scores.has(id):
			scores[id] = _blank_score()
		_recv_scores.rpc(scores)
	peer_joined.emit(id)


func _free_slot() -> int:
	for slot in range(1, MAX_PLAYERS):
		if not _peer_slots.values().has(slot):
			return slot
	return 1


func _on_peer_disconnected(id: int) -> void:
	_peer_slots.erase(id)
	_runtime_peers.erase(id)
	peer_names.erase(id)
	eliminated.erase(id)
	if multiplayer.is_server() and deploy_ready.has(id):
		deploy_ready.erase(id)
		rpc("_recv_deploy_state", deploy_ready)
	# 断线玩家的击杀不能继续参与胜负判定，否则可能把已离开的人判成赢家。
	if multiplayer.is_server() and scores.has(id):
		scores.erase(id)
		_recv_scores.rpc(scores)
		_recv_scores(scores)
	peer_left.emit(id)


func _on_connected_to_server() -> void:
	# 连上就报名字：房间列表在主机那边是照 peer_names 画的，晚报会先显示"玩家 N"。
	var me := multiplayer.get_unique_id()
	peer_names[me] = GameState.player_name
	_client_send_name.rpc_id(1, GameState.player_name)
	connected.emit()


func _on_connection_failed() -> void:
	connection_failed.emit("无法连接主机（检查 IP、端口和防火墙）")


func _on_server_disconnected() -> void:
	connection_failed.emit("与主机的连接已断开")
	# 引擎已把 ENet 置为失效，但 multiplayer_peer 还挂着；
	# 不延迟清理的话 online() 仍为真，NetRuntime 会每帧刷 RPC 报错。
	call_deferred("leave")


## 主机的派系要和 GameState 当前选择一致；非法值回退非正规军，保证一定有敌人。
func _current_faction() -> String:
	var value: Variant = GameState.get("faction_id")
	if value is String or value is StringName:
		var wanted := str(value)
		if not Factions.by_id(wanted).is_empty():
			return wanted
	return "irregular"
