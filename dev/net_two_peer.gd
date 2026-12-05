extends Node

## 双进程端到端联机自检：一个进程当主机、一个当客户端，走真实 ENet 包。
## 主机：起服 → 等客户端连上 → 放一颗雷 + 一台摄像头（电量 50%）→ 广播。
## 客户端：连上 → 等镜像 → 断言雷/摄像头都出现、摄像头电量读数是主机给的 50%。
## 用法：
##   godot --headless --path . res://dev/net_two_peer.tscn -- --host
##   godot --headless --path . res://dev/net_two_peer.tscn -- --join

const PORT := 23456
const MINE_POS := Vector3(4.0, 0.0, 4.0)
const CAM_POS := Vector3(-4.0, 0.0, 5.0)


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if "--host" in args:
		await _run_host()
	elif "--join" in args:
		await _run_client()
	else:
		print("TWO_PEER: 需要 -- --host 或 -- --join")
		get_tree().quit(1)


func _run_host() -> void:
	var err := Net.host(PORT, "coop")
	if err != OK:
		print("TWO_PEER host: 起服失败 %d" % err)
		get_tree().quit(1)
		return
	var waited := 0.0
	while Net.multiplayer.get_peers().size() == 0 and waited < 10.0:
		await get_tree().create_timer(0.1).timeout
		waited += 0.1
	if Net.multiplayer.get_peers().size() == 0:
		print("TWO_PEER host: 没有客户端连上")
		get_tree().quit(1)
		return
	await get_tree().create_timer(0.4).timeout
	var mine := _spawn("ap_mine", MINE_POS)
	var cam := _spawn("security_camera", CAM_POS)
	if mine == null or cam == null:
		print("TWO_PEER host: 本地节点创建失败")
		get_tree().quit(1)
		return
	var mine_id := Net.request_deploy_on_host("ap_mine", MINE_POS, 0.0, 0.0)
	var cam_id := Net.request_deploy_on_host("security_camera", CAM_POS, 0.0, 0.0)
	print("TWO_PEER host: mine_id=%d cam_id=%d peers=%d" % [
		mine_id, cam_id, Net.multiplayer.get_peers().size()])
	# 摄像头电量只报一次 50%：客户端镜像不该自己走表，读数应停在 50。
	Net.report_deploy_state(cam_id, cam.get("hp"), true, 0.0, false, 0.5)
	await get_tree().create_timer(1.6).timeout
	get_tree().quit(0)


func _run_client() -> void:
	var err := Net.join("127.0.0.1", PORT)
	if err != OK:
		print("TWO_PEER client: 连接失败 %d" % err)
		get_tree().quit(1)
		return
	var waited := 0.0
	while Net.deploy_mirror_count() < 2 and waited < 10.0:
		await get_tree().create_timer(0.1).timeout
		waited += 0.1
	var mine_found := false
	var cam: DeployedObject = null
	for raw in DeployField.objects():
		var obj := raw as DeployedObject
		if obj == null:
			continue
		if obj.def_id == "ap_mine":
			mine_found = true
		elif obj.def_id == "security_camera":
			cam = obj
	var fails := 0
	if not mine_found:
		fails += 1
		print("TWO_PEER client: 失败 没收到地雷镜像")
	if cam == null:
		fails += 1
		print("TWO_PEER client: 失败 没收到摄像头镜像")
	else:
		if not cam.visual_only:
			fails += 1
			print("TWO_PEER client: 失败 摄像头镜像不是 visual_only")
		var ratio := float(cam.call("power_ratio"))
		if absf(ratio - 0.5) > 0.05:
			fails += 1
			print("TWO_PEER client: 失败 电量读数是 %.2f 不是 0.50" % ratio)
	print("TWO_PEER client: mirrors=%d 失败=%d" % [Net.deploy_mirror_count(), fails])
	get_tree().quit(1 if fails > 0 else 0)


func _spawn(def_id: String, pos: Vector3) -> DeployedObject:
	var node: DeployedObject = null
	match def_id:
		"ap_mine":
			node = DeployedMine.new()
		"security_camera":
			node = DeployedCamera.new()
		_:
			return null
	node.setup(def_id, "player")
	add_child(node)
	node.global_position = pos
	return node
