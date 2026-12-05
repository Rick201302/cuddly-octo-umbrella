extends Node

## 双进程联机端到端取证：主机与客户端各跑一份，走真实 ENet + 真实 main.tscn。
## 目的：
##   1) 看清客户端部署台到底长什么样（截图 dev/mp_host_deploy.png / mp_client_deploy.png）；
##   2) 记录从连上到部署完成的每一步，定位"有时进不去"的卡点。
## 用法:
##   godot --path . res://dev/mp_e2e_shot.tscn -- --host
##   godot --path . res://dev/mp_e2e_shot.tscn -- --client
##
## 注意：探针自己用 root.add_child 挂 main.tscn，不走 change_scene，
## 否则切场景会把探针当旧场景一起 free 掉，后面的 await 全部断。

const PORT := 47850

var _role := "host"
var _late := false
var _main: Node = null


func _ready() -> void:
	GameState.skip_save_load = true
	# 探针自己从场景树上摘下来：切进 main.tscn 时不能被连带释放。
	# 必须延后到本次 add_child 结束再做 remove_child，否则会撞"父节点正忙"。
	call_deferred("_start")


func _start() -> void:
	var root := get_tree().root
	if get_parent() == root:
		get_tree().current_scene = null
		root.remove_child(self)
		root.add_child(self)
	var args := OS.get_cmdline_user_args()
	_role = "client" if args.has("--client") else "host"
	# --late：主机先进图，客户端过几秒再连（验中途加入）。
	_late = args.has("--late")
	print("MPE2E[%s]: 启动 late=%s" % [_role, str(_late)])
	if _role == "host":
		await _run_host()
	else:
		await _run_client()


func _run_host() -> void:
	var err := Net.host(PORT, "pvp")
	print("MPE2E[host]: host err=%d" % err)
	if err != OK:
		get_tree().quit(1)
		return
	GameState.map_id = "district"
	GameState.map_size = "medium"
	var waited := 0.0
	if _late:
		waited = -10.0          # 让客户端晚 10 秒再连：占位，下面立刻进图
	else:
		while Net.multiplayer.get_peers().size() == 0 and waited < 20.0:
			await get_tree().create_timer(0.1).timeout
			waited += 0.1
	print("MPE2E[host]: 客户端到达 peers=%s (+%.1fs)" % [
		str(Net.multiplayer.get_peers()), waited])
	Net.begin_match()
	await _load_main()
	await _after_world()
	await _shot("mp_host_deploy")
	await _deploy_and_report("host")
	await get_tree().create_timer(6.0).timeout
	print("MPE2E[host]: 结束 peers=%s" % str(Net.multiplayer.get_peers()))
	get_tree().quit(0)


func _run_client() -> void:
	if _late:
		await get_tree().create_timer(6.0).timeout
	var err := Net.join("127.0.0.1", PORT)
	print("MPE2E[client]: join err=%d" % err)
	var got := false
	var waited := 0.0
	while waited < 10.0:
		if Net.world_seed != 0:
			got = true
			break
		await get_tree().create_timer(0.05).timeout
		waited += 0.05
	print("MPE2E[client]: seed=%s (%.2fs) mode=%s map=%s" % [
		str(got), waited, Net.game_mode, Net.world_map_id])
	if not got:
		get_tree().quit(1)
		return
	await _load_main()
	await _after_world()
	await _shot("mp_client_deploy")
	await _deploy_and_report("client")
	await get_tree().create_timer(6.0).timeout
	print("MPE2E[client]: 结束 peers=%s" % str(Net.multiplayer.get_peers()))
	get_tree().quit(0)


func _load_main() -> void:
	var packed: PackedScene = load("res://scenes/main.tscn")
	_main = packed.instantiate()
	get_tree().root.add_child(_main)
	get_tree().current_scene = _main
	await get_tree().process_frame


## 等世界建完 + 部署台出现。
func _after_world() -> void:
	var waited := 0.0
	while waited < 90.0:
		if _main != null and is_instance_valid(_main) and _main.get_node_or_null("DeployScreen") != null:
			await get_tree().create_timer(1.2).timeout
			return
		await get_tree().create_timer(0.2).timeout
		waited += 0.2
	print("MPE2E[%s]: 等不到 DeployScreen" % _role)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var ok := img.save_png("res://dev/%s.png" % name) == OK
	print("MPE2E[%s]: 截图 %s %s" % [_role, name, "ok" if ok else "失败"])


func _deploy_and_report(role: String) -> void:
	var ds := _main.get_node_or_null("DeployScreen") if _main != null else null
	if ds == null:
		print("MPE2E[%s]: 没有部署台，无法部署" % role)
		return
	print("MPE2E[%s]: 部署台可见=%s 无限资金=%s 地图=%s 敌人=%d" % [
		role, str(ds.get("visible")), str(GameState.infinite_funds), GameState.map_id,
		GameState.enemy_count_override])
	var ok: bool = ds.call("_deploy")
	print("MPE2E[%s]: 部署返回=%s" % [role, str(ok)])
	await get_tree().create_timer(1.0).timeout
	await _shot("mp_%s_after_deploy" % role)
