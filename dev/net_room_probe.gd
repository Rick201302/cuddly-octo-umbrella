extends Node

## 双进程联机探针：验房间成员列表、显示名同步、房主开局判定。
## 用法（先起 host 再起 client，两个进程都要等满）： 
##   godot --headless --path . res://dev/net_room_probe.tscn -- --host
##   godot --headless --path . res://dev/net_room_probe.tscn -- --client
##
## 验的是三件事：
##   1. room_members() 两端都是 [1, 2]：客户端视角的 get_peers() 里本来就有主机 1，
##      以前无条件再补一个 1 会得到 [1, 1]，房间列表两行都写"主机"。
##   2. 显示名同步：房主叫"房主"、客户端叫"队员"，两端 display_name_for 一致。
##   3. 房主开局：房主自己进 deploy_ready（host() 里就放好），客户端点准备后
##      名单里两人齐 → "开始行动"可点；以前房主永远不在名单里，开始按钮永久禁用。

const PORT := 47845

var _role := ""
var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var args := OS.get_cmdline_user_args()
	_role = "host" if args.has("--host") else "client"
	if _role == "host":
		await _run_host()
	else:
		await _run_client()
	print("NETROOM[%s]: 失败=%d" % [_role, _fails])
	get_tree().quit(1 if _fails > 0 else 0)


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("NETROOM[%s]: %s OK %s" % [_role, label, detail])
	else:
		_fails += 1
		print("NETROOM[%s]: %s 失败 %s" % [_role, label, detail])


func _wait_until(callable: Callable, limit := 15.0) -> bool:
	var waited := 0.0
	while waited < limit:
		if bool(callable.call()):
			return true
		await get_tree().create_timer(0.1).timeout
		waited += 0.1
	return false


func _all_ready_list() -> bool:
	var members: Array = Net.room_members()
	for raw_id in members:
		if not Net.deploy_ready.has(int(raw_id)):
			return false
	return true


func _run_host() -> void:
	var err := Net.host(PORT, "coop")
	_check("建房", err == OK, "err=%d" % err)
	_check("房主已准备", Net.deploy_ready.has(1), "deploy_ready=%s" % str(Net.deploy_ready))
	_check("房主单人成员表", Net.room_members() == [1], "%s" % str(Net.room_members()))
	Net.set_player_name("房主")
	_check("房主名字", Net.display_name_for(1) == "房主", Net.display_name_for(1))

	var joined := await _wait_until(func(): return not multiplayer.get_peers().is_empty())
	_check("客户端接入", joined)
	if not joined:
		return
	# ENet 的客户端 id 是随机大整数，不是 2：一律从 get_peers() 取，别写死。
	var client_id := int(multiplayer.get_peers()[0])
	var named := await _wait_until(func(): return Net.peer_names.has(client_id))
	_check("收到客户端名字", named, "names=%s" % str(Net.peer_names))
	_check("两端成员表", Net.room_members() == [1, client_id], "%s" % str(Net.room_members()))

	# 客户端可能在连接回调里先报一次本机存档名，set_player_name 的改名随后才到，
	# 所以这里等"名字同步成队员"而不是只等表里出现 client_id。
	var renamed := await _wait_until(func(): return Net.display_name_for(client_id) == "队员")
	_check("客户端显示名", renamed, Net.display_name_for(client_id))

	var ready_in := await _wait_until(func(): return Net.deploy_ready.has(client_id))
	_check("客户端准备送达", ready_in, "deploy_ready=%s" % str(Net.deploy_ready))
	_check("可以开始行动", _all_ready_list(), "deploy_ready=%s" % str(Net.deploy_ready))
	# 等客户端也读完广播再退，避免它拿着半份名单判失败。
	await get_tree().create_timer(1.5).timeout


func _run_client() -> void:
	var err := Net.join("127.0.0.1", PORT)
	_check("发起连接", err == OK, "err=%d" % err)
	var linked := await _wait_until(func(): return Net.online())
	_check("已连上主机", linked)
	if not linked:
		return
	Net.set_player_name("队员")
	var my_id := multiplayer.get_unique_id()
	var named := await _wait_until(func(): return Net.peer_names.size() >= 2)
	_check("收到整份名字表", named, "names=%s" % str(Net.peer_names))
	_check("客户端成员表", Net.room_members() == [1, my_id], "%s" % str(Net.room_members()))
	_check("房主名字", Net.display_name_for(1) == "房主", Net.display_name_for(1))
	Net.set_deploy_ready()
	var ready_in := await _wait_until(func(): return Net.deploy_ready.has(1) and Net.deploy_ready.has(my_id))
	_check("准备名单广播", ready_in, "deploy_ready=%s" % str(Net.deploy_ready))
	await get_tree().create_timer(1.5).timeout
