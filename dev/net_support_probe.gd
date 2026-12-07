extends Node

## 双进程联机探针：验证「支援主机权威」这一套广播。
## 用法（两个进程，先起 host 再起 client）：
##   godot --headless --path . res://dev/net_support_probe.tscn -- --host
##   godot --headless --path . res://dev/net_support_probe.tscn -- --client
##
## 验的是三件事：
##   1. 直升机不重影：主机自己执行 1 架，客户端复刻 1 架（各自都是 1）。
##   2. 伤害只在主机结算：客户端 strike_count 不涨（visual_only 生效）。
##   3. 侦察名单两端一致：主机按敌人下标广播，客户端挂到同样 3 个目标上。

const PORT := 47831

var _role := ""
var _enemy_names: Array[String] = []


func _ready() -> void:
	GameState.skip_save_load = true
	var args := OS.get_cmdline_user_args()
	_role = "host" if args.has("--host") else "client"
	# 假敌人：两端同名同序，侦察名单按名字排序取下标才能对上。
	for i in 3:
		var enemy := Node3D.new()
		enemy.name = "Enemy%d_rifleman" % i
		add_child(enemy)
		enemy.add_to_group("enemies")
		enemy.global_position = Vector3(float(i) * 3.0, 0.0, 0.0)
		_enemy_names.append(String(enemy.name))
	print("PROBE[%s]: 假敌人 %s" % [_role, str(_enemy_names)])
	if _role == "host":
		await _run_host()
	else:
		await _run_client()
	get_tree().quit(0)


func _wait_connected(limit := 15.0) -> bool:
	var waited := 0.0
	while waited < limit:
		if _role == "host":
			if not multiplayer.get_peers().is_empty():
				return true
		elif Net.online():
			return true
		await get_tree().create_timer(0.2).timeout
		waited += 0.2
	return false


func _count(node_name: String) -> int:
	var found := get_tree().current_scene.find_children(node_name, "", true, false)
	return found.size()


func _run_host() -> void:
	var err := Net.host(PORT, "coop")
	print("PROBE[host]: host err=%d" % err)
	var ok := await _wait_connected()
	print("PROBE[host]: 已连接=%s peers=%d" % [str(ok), multiplayer.get_peers().size()])
	if not ok:
		print("PROBE[host]: 结论=失败（没有客户端接入）")
		return

	# 1) 主机自己呼叫直升机：本地执行一次，并广播给客户端复刻。
	# 直升机走弹着点直伤，不经过 _detonate，所以不看 strike_count，看 heli_rounds。
	var rounds_before: int = Support.heli_rounds
	Support.request_support("heli", Vector3(20.0, 0.0, 0.0), true)
	# 直升机进场后要在圆上待满一整个扫射窗口（最多 HELI_MAX_TIME）才离场，
	# 所以直接等满这个上限再加余量；弹链是共享的，别再用 发数×间隔 估算。
	await get_tree().create_timer(Support.HELI_DELAY + 1.0).timeout
	var heli_seen := _count("SupportHeli")
	await get_tree().create_timer(Support.HELI_MAX_TIME + 2.0).timeout
	print("PROBE[host]: 直升机模型=%d 开火=%d/%d（期望 1 / 100/100）" % [
		heli_seen, Support.heli_rounds - rounds_before, Support.HELI_ROUNDS])

	# 2) 侦察：主机算名单并广播，客户端应挂到同样 3 个人身上。
	Support.request_support("drone", Vector3(0.0, 0.0, 0.0), true)
	# 侦察圈要等进场(DRONE_FLY_IN=6s) + 转正(1.4s) 才开始生效，
	# 原来只等 DELAY+2 秒，采样时窗口还没开，必然读到 0。
	var waited := 0.0
	while waited < 25.0 and Support.drone_marks == 0:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
	await get_tree().create_timer(1.5).timeout
	print("PROBE[host]: 侦察亮标=%d（等了 %.1fs）" % [Support.drone_marks, waited])
	# 留时间让客户端把结论打完。
	await get_tree().create_timer(6.0).timeout


func _run_client() -> void:
	await get_tree().create_timer(0.8).timeout
	var err := Net.join("127.0.0.1", PORT)
	print("PROBE[client]: join err=%d" % err)
	var ok := await _wait_connected()
	print("PROBE[client]: 已连接=%s" % str(ok))
	if not ok:
		print("PROBE[client]: 结论=失败（连不上主机）")
		return

	# 主机在握手完成后立刻呼叫直升机：这边按同一时间轴在飞行窗口里采样，
	# 验的是「客户端也看得到那架直升机」，且只有 1 架（不重影）。
	await get_tree().create_timer(Support.HELI_DELAY + 1.0).timeout
	var heli_seen := _count("SupportHeli")
	await get_tree().create_timer(3.0).timeout
	print("PROBE[client]: 主机呼叫的直升机模型=%d（期望 1）" % heli_seen)

	# 3) 客户端呼叫导弹：应转发主机执行，自己只复刻视觉、不结算伤害。
	var own_before: int = Support.strike_count
	Support.request_support("missile", Vector3(-20.0, 0.0, 0.0), true)
	# 导弹飞 2.4 秒；在前摇结束后 1 秒采样，正好在飞行中。
	await get_tree().create_timer(Support.MISSILE_DELAY + 1.0).timeout
	var missile_seen := _count("SupportMissile")
	await get_tree().create_timer(4.0).timeout
	print("PROBE[client]: 导弹模型=%d 本机引爆计数=%d（期望 1 / 0）" % [
		missile_seen, Support.strike_count - own_before])

	# 主机的侦察圈要等进场 6 秒 + 转正 1.4 秒才生效，客户端只等固定 6 秒会采到 0。
	var waited := 0.0
	while waited < 25.0 and Support.drone_marks == 0:
		await get_tree().create_timer(0.5).timeout
		waited += 0.5
	await get_tree().create_timer(1.5).timeout
	print("PROBE[client]: 侦察亮标=%d 本机引爆计数=%d（期望 3 / 0，等了 %.1fs）" % [
		Support.drone_marks, Support.strike_count - own_before, waited])
