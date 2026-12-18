class_name NetRuntime
extends Node

## 联机运行时：广播本地玩家位姿，主机下发敌人状态。
## 手写 RPC 而不是 MultiplayerSynchronizer，避免场景复制路径和节点属性配置。

# 用 preload 而不是全局类名：新脚本还没进编辑器类缓存时，headless 也能直接加载。
const RemotePlayerScript := preload("res://scripts/net/remote_player.gd")

const PLAYER_SYNC_INTERVAL := 1.0 / 15.0
const ENEMY_SYNC_INTERVAL := 0.1

var main: Node3D
var player: Player
var squad: Squad

var _player_timer := 0.0
var _enemy_timer := 0.0
var _remotes: Dictionary = {}


func setup(main_ref: Node3D, player_ref: Player, squad_ref: Squad) -> void:
	# 玩家侧靠这个组找到本局的联机运行时（救治请求要从玩家发出去）。
	add_to_group("net_runtime")
	main = main_ref
	player = player_ref
	squad = squad_ref
	if not Net.peer_left.is_connected(_on_peer_left):
		Net.peer_left.connect(_on_peer_left)
	if not Net.names_changed.is_connected(_on_names_changed):
		Net.names_changed.connect(_on_names_changed)
	# 握手：客户端告知"我的 NetRuntime 已就绪"，主机只给已就绪的 peer 发状态。
	if multiplayer.is_server():
		Net.mark_host_runtime_ready()
	elif Net.online():
		Net.rpc_id(1, "announce_runtime")
	# 联机排查用：一局只打一行，能看出握手是断了还是替身没建。
	print("NET: 装配 server=%s 本机id=%d 模式=%s 已就绪peer=%s" % [
		multiplayer.is_server(), multiplayer.get_unique_id(),
		Net.game_mode, str(Net.runtime_peer_ids())])


func _exit_tree() -> void:
	if Net.peer_left.is_connected(_on_peer_left):
		Net.peer_left.disconnect(_on_peer_left)
	if Net.names_changed.is_connected(_on_names_changed):
		Net.names_changed.disconnect(_on_names_changed)


func _process(delta: float) -> void:
	if not Net.online() or player == null or not is_instance_valid(player):
		return

	# 本地玩家位姿广播；主机自己的状态也会发，客户端才能看到他。
	# 主机只发给已就绪的客户端，客户端等主机也进入对局后再发，避免打到不存在的节点。
	_player_timer -= delta
	if _player_timer <= 0.0:
		_player_timer = PLAYER_SYNC_INTERVAL
		_send_player_state()

	# 敌人由主机权威模拟，客户端只收不发。PVP 也可能开了清剿敌，按实际小队是否为空判断。
	if multiplayer.is_server() and squad != null and is_instance_valid(squad) \
			and not squad.enemies.is_empty():
		_enemy_timer -= delta
		if _enemy_timer <= 0.0:
			_enemy_timer = ENEMY_SYNC_INTERVAL
			_send_enemy_state()


func _send_player_state() -> void:
	# 每包都是同一条记录：位置 + 朝向 + 血量 + 死亡 + 当前武器。
	# 15Hz 下字符串 weapon_id 很短，额外带宽可以忽略。
	# 远端只关心"还剩几成血"：发 0..100 的比例，视觉与死亡判定都按这个刻度。
	var health: float = player.blood_ratio() * 100.0
	var dead := not player.is_alive()
	var weapon_id := _current_weapon_id()
	# 瞄具 id 必须跟武器一起同步：远端以前只按 model_len 拉长同一把枪，
	# 换镜之后别人看到的还是光秃秃的枪，和本地外观对不上。
	var optic_id := _current_optic_id()
	# 探头和蹲下只多发两个 float；在别人眼里是姿态和碰撞箱，不是纯视觉。
	var lean := clampf(float(player._lean), -1.0, 1.0)
	# 蹲姿直接读控制器的 crouch_amount（0..1）。以前用眼高反推只能到 0.8，
	# 因为蹲下眼高是 1.12 而不是 1.0 —— 远端永远只能摆出八成蹲姿。
	var crouch := clampf(float(player.get_crouch_amount()), 0.0, 1.0)
	# 倒地要同步，否则队友看不出谁能救、对手也不知道该不该补枪。
	var downed: bool = player.get("downed") == true
	# 激光也要同步：可见激光别人裸眼就能看到落点，红外激光只有戴夜视仪的人看得见。
	# on/ir/origin/end 一起发，接收端不需要知道对方的相机朝向就能画出来。
	var laser := {}
	if player.weapon != null and is_instance_valid(player.weapon) \
			and player.weapon.has_method("laser_public_state"):
		laser = player.weapon.laser_public_state()
	# 外观包：派系/队伍、体色、头盔、胸挂（rig）、背包、插板部位。
	# 只发装备相关的键，不含位置；远端只在外观签名变化时重建一次模型。
	var look := {}
	if player.has_method("net_look"):
		look = player.net_look()
	if multiplayer.is_server():
		for id in Net.runtime_peer_ids():
			if id == multiplayer.get_unique_id():
				continue
			rpc_id(id, "_recv_player_state", player.global_position, player.rotation.y,
				health, dead, weapon_id, lean, crouch, downed, laser, 0, optic_id, look)
	elif Net.host_runtime_ready:
		# 客户端之间没有直连：只发给主机，主机收到后在 _recv_player_state 里转发。
		# 以前这里用 rpc()，Godot 的 rpc() 不会经主机转发，所以两个客户端互相看不见。
		rpc_id(1, "_recv_player_state", player.global_position, player.rotation.y,
			health, dead, weapon_id, lean, crouch, downed, laser, 0, optic_id, look)


func _current_weapon_id() -> String:
	if player == null or not is_instance_valid(player):
		return ""
	if player.weapon == null or player.weapon.def == null:
		return ""
	return String(player.weapon.def.id)


func _current_optic_id() -> String:
	if player == null or not is_instance_valid(player):
		return ""
	if player.weapon == null or player.weapon.def == null:
		return ""
	return String(player.weapon.def.optic)


## 任何 peer 都能发；收到后按发送者 id 创建/更新队友（PVP 中是对手）替身。
## from_id：主机转发时填原始发送者。客户端之间没有直连，只能由主机中转，
## 而转发过来的包 sender 是主机，必须靠 from_id 才认得是谁。
@rpc("any_peer", "call_remote", "unreliable_ordered")
func _recv_player_state(pos: Vector3, yaw: float, health: float,
		dead: bool, weapon_id: String, lean := 0.0, crouch := 0.0,
		downed := false, laser := {}, from_id := 0, optic_id := "",
		look := {}) -> void:
	var sender := multiplayer.get_remote_sender_id()
	var who := from_id if from_id > 0 else sender
	if who == 0 or who == multiplayer.get_unique_id():
		return
	var remote = _remotes.get(who)
	if not is_instance_valid(remote):
		remote = RemotePlayerScript.new()
		remote.name = "Remote%d" % who
		add_child(remote)
		remote.setup(who, _display_name_for(who))
		_remotes[who] = remote
		print("NET: 新建替身 id=%d 发送者=%d 模式=%s 视觉子节点=%d" % [
			who, sender, Net.game_mode,
			remote.get_node_or_null("Visual").get_child_count()
					if remote.get_node_or_null("Visual") != null else -1])
	# look 是外观包（team/faction/kind/体色/头盔/胸挂/背包/插板）。
	# 旧客户端不发这个参数时是空字典，RemotePlayer 保持默认玩家外观。
	remote.apply_state(pos, yaw, health, dead, weapon_id, lean, crouch, downed, laser,
		optic_id, look)
	# 主机把客户端的状态转发给其他客户端，否则 A 只看得到主机、看不到 C。
	if multiplayer.is_server() and from_id == 0:
		for id in Net.runtime_peer_ids():
			if id == multiplayer.get_unique_id() or id == who:
				continue
			rpc_id(id, "_recv_player_state", pos, yaw, health, dead, weapon_id,
					lean, crouch, downed, laser, who, optic_id, look)


## 个人对抗模式（PVP/死亡竞赛）没有队友：倒地对手不能被互救。
func _revive_forbidden() -> bool:
	return Net.online() and (Net.game_mode == "pvp" or Net.game_mode == "deathmatch")


## 救治者调用：请主机把"我救你"带到目标 peer 那里。
## 客户端之间没有直连，所以一律经主机中转；主机自己救人就直发。
func request_revive(target_peer: int) -> void:
	if not multiplayer.has_multiplayer_peer():
		return
	if _revive_forbidden():
		return
	if target_peer <= 0 or target_peer == multiplayer.get_unique_id():
		return
	if multiplayer.is_server():
		rpc_id(target_peer, "_recv_revive", multiplayer.get_unique_id())
	else:
		rpc_id(1, "_recv_revive_request", target_peer)


@rpc("any_peer", "call_remote", "reliable")
func _recv_revive_request(target_peer: int) -> void:
	if not multiplayer.is_server():
		return
	if _revive_forbidden():
		return
	var healer := multiplayer.get_remote_sender_id()
	if healer == 0 or healer == target_peer:
		return
	rpc_id(target_peer, "_recv_revive", healer)


@rpc("authority", "call_remote", "reliable")
func _recv_revive(healer: int) -> void:
	if player == null or not is_instance_valid(player):
		return
	if _revive_forbidden():
		return
	if player.get("downed") != true:
		return
	player.revive_from_downed(40.0)
	print("NET: 被 %d 救起" % healer)


## 替身标签：优先用主机同步过来的显示名；还没收到时退回"队友 N / 对手 N"。
func _display_name_for(id: int) -> String:
	var text := String(Net.peer_names.get(id, "")).strip_edges()
	if text != "":
		return text
	if Net.game_mode == "pvp" or Net.game_mode == "deathmatch":
		return "对手 %d" % id
	return "队友 %d" % id


## 有人改名/新报到：把已建好的替身标签跟着换掉，不必等下一次新建。
func _on_names_changed() -> void:
	for raw_id in _remotes.keys():
		var remote = _remotes[raw_id]
		if is_instance_valid(remote):
			remote.set_display_name(_display_name_for(int(raw_id)))


## 主机按 squad.enemies 下标打包状态。两边种子/派系/生成顺序一致，下标才对得上。
func _send_enemy_state() -> void:
	var peers := Net.runtime_peer_ids()
	if peers.is_empty():
		return
	var count: int = squad.enemies.size()
	var positions := PackedVector3Array()
	var yaws := PackedFloat32Array()
	var dead := PackedByteArray()
	positions.resize(count)
	yaws.resize(count)
	dead.resize(count)
	for i in count:
		var enemy = squad.enemies[i]
		if not is_instance_valid(enemy):
			dead[i] = 1
			continue
		positions[i] = enemy.global_position
		yaws[i] = enemy.rotation.y
		dead[i] = 1 if enemy.is_dead() else 0
	for id in peers:
		rpc_id(id, "_recv_enemy_state", positions, yaws, dead)


## 客户端敌人 AI 已冻结，这里只搬位置和朝向；死亡走与可靠 RPC 相同的入口。
@rpc("authority", "call_remote", "unreliable_ordered")
func _recv_enemy_state(positions: PackedVector3Array, yaws: PackedFloat32Array, dead: PackedByteArray) -> void:
	if multiplayer.is_server() or squad == null or not is_instance_valid(squad):
		return
	var count := mini(positions.size(), squad.enemies.size())
	for i in count:
		var enemy = squad.enemies[i]
		if not is_instance_valid(enemy):
			continue
		if i < dead.size() and dead[i] == 1:
			if not enemy.is_dead():
				enemy._net_die()
			continue
		enemy.global_position = positions[i]
		if i < yaws.size():
			enemy.rotation.y = yaws[i]


func _on_peer_left(id: int) -> void:
	var remote = _remotes.get(id)
	_remotes.erase(id)
	if is_instance_valid(remote):
		remote.queue_free()
