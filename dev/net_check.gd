extends Node
## 联机握手探针：一个进程当主机、一个当客户端，验证 seed 能不能到手、
## 以及部署页的"开始行动"广播能不能让客户端一起进图。
## 用法：TS_NET=host / TS_NET=client 各起一个 headless 实例。
## 加 TS_NET_START=1 时，主机等客户端就绪后调 begin_match，双方都要收到 match_started。

var _seed_ok := false
var _fail := ""
var _started := false


func _ready() -> void:
	var role := OS.get_environment("TS_NET")
	var also_start := OS.get_environment("TS_NET_START") == "1"
	print("NETCHECK: role=%s pid=%d 开局=%s" % [role, OS.get_process_id(), str(also_start)])
	Net.seed_ready.connect(func() -> void: _seed_ok = true)
	Net.connection_failed.connect(func(reason: String) -> void: _fail = reason)
	Net.match_started.connect(func() -> void: _started = true)

	if role == "host":
		var err := Net.host(Net.PORT, "coop")
		print("NETCHECK: host err=%d seed=%d 监听=%d" % [err, Net.world_seed, Net.PORT])
		if also_start:
			# 等客户端报运行时就绪（部署页判断"能不能开局"用的就是这个列表）。
			var wait := 8.0
			while wait > 0.0 and Net.runtime_ready_peers().is_empty():
				await get_tree().process_frame
				wait -= get_process_delta_time()
			print("NETCHECK: 就绪客户端=%s" % str(Net.runtime_ready_peers()))
			Net.begin_match()
			print("NETCHECK: 已广播开局 match_running=%s" % str(Net.match_running))
		await get_tree().create_timer(14.0).timeout
		print("NETCHECK: 主机结束 已连peer=%s 开局=%s" % [
			str(Net.runtime_peer_ids()), str(_started)])
		get_tree().quit(0)
		return

	if role == "client":
		await get_tree().create_timer(2.5).timeout
		var err2 := Net.join("127.0.0.1")
		print("NETCHECK: join err=%d" % err2)
		var left := 10.0
		while left > 0.0 and not _seed_ok and _fail == "":
			await get_tree().process_frame
			left -= get_process_delta_time()
		print("NETCHECK: 结果 seed_ok=%s seed=%d 模式=%s 失败=%s" % [
			str(_seed_ok), Net.world_seed, Net.game_mode, _fail])
		if also_start:
			var wait_start := 12.0
			while wait_start > 0.0 and not _started:
				await get_tree().process_frame
				wait_start -= get_process_delta_time()
			print("NETCHECK: 收到开局=%s" % str(_started))
		get_tree().quit(0)
		return

	print("NETCHECK: 未指定 TS_NET，退出")
	get_tree().quit(0)
