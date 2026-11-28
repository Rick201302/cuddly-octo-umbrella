extends Node3D
## 地面 AI 对空还击的回归：
##   1) 直升机左右舱门炮手都在 heli_gunners 组里（AI 靠组名找目标）；
##   2) 两侧 HeliDoorGun 都挂了 GunAudio（m249、unit_size 34、max_distance 420）；
##   3) _fire_round_air 命中炮手扣 2 点血；
##   4) 炮手血量到 16 点神风线就停手（设计红线：不给击落玩法，最后一截留给玩家）；
##   5) _try_fire_air 端到端跑一批，炮手确实掉血且不低于 16。
## 对应需求：「让 ai 会射击我们召唤的直升机」。

const EnemyScript := preload("res://scripts/ai/enemy.gd")

var _fails := 0


func _check(ok: bool, label: String, detail := "") -> void:
	if ok:
		print("AIRHELI: %s OK %s" % [label, detail])
	else:
		_fails += 1
		printerr("AIRHELI: %s FAIL %s" % [label, detail])


func _ready() -> void:
	var watchdog := Timer.new()
	watchdog.wait_time = 40.0
	watchdog.one_shot = true
	watchdog.autostart = true
	watchdog.timeout.connect(func() -> void:
		printerr("AIRHELI: 看门狗超时")
		get_tree().quit(2))
	add_child(watchdog)

	var heli := Support._build_helicopter(-1.0)
	add_child(heli)
	heli.global_position = Vector3(0.0, 26.0, 0.0)
	await get_tree().physics_frame
	await get_tree().physics_frame

	var gunners := get_tree().get_nodes_in_group("heli_gunners")
	var left: Node3D = heli.get_node_or_null("HeliGunnerL")
	var right: Node3D = heli.get_node_or_null("HeliGunnerR")
	_check(gunners.size() == 2, "两名炮手都进了 heli_gunners 组", "%d" % gunners.size())
	_check(left != null and right != null, "左右炮手节点都在")
	if left == null or right == null:
		print("AIRHELI: 失败=%d" % _fails)
		get_tree().quit(0)
		return

	for suffix in ["L", "R"]:
		var audio := heli.get_node_or_null("HeliDoorGun%s/GunAudio" % suffix) as AudioStreamPlayer3D
		_check(audio != null, "HeliDoorGun%s 有 GunAudio" % suffix)
		if audio != null:
			_check(audio.stream != null, "GunAudio%s 有 m249 音源" % suffix)
			_check(absf(audio.unit_size - 34.0) < 0.01 and absf(audio.max_distance - 420.0) < 0.01,
					"GunAudio%s 声场够远" % suffix, "unit=%.0f max=%.0f" % [audio.unit_size, audio.max_distance])

	var enemy: Node3D = EnemyScript.new()
	add_child(enemy)
	enemy.global_position = Vector3(0.0, 0.0, 0.0)
	await get_tree().physics_frame
	enemy.set_physics_process(false)
	Support.active_heli = heli

	# 直射：从炮手身侧 0.9 米打过去，必须命中。
	var eye := left.global_position + Vector3(0.9, 0.0, 0.0)
	enemy._fire_round_air(eye, left)
	_check(absf(float(left.get("health")) - 98.0) < 0.01,
			"命中扣 2 点血", "%.1f" % float(left.get("health")))

	# 神风线：12 点血时不再吃 AI 的子弹。
	left.set("health", 12.0)
	enemy._fire_round_air(eye, left)
	_check(absf(float(left.get("health")) - 12.0) < 0.01,
			"低于 16 点不再扣血", "%.1f" % float(left.get("health")))

	# 端到端：_try_fire_air 自带索敌/可见性/冷却，跑一批应当能削掉一些血。
	left.set("health", 100.0)
	right.set("health", 100.0)
	for i in 70:
		if not is_instance_valid(enemy):
			break
		enemy.set("_air_fire_timer", 0.0)
		await enemy._try_fire_air(2.0)
		await get_tree().create_timer(0.06).timeout
	var lh := float(left.get("health"))
	var rh := float(right.get("health"))
	_check(lh < 100.0 or rh < 100.0, "对空还击能削炮手血",
			"L=%.1f R=%.1f" % [lh, rh])
	_check(lh >= 16.0 and rh >= 16.0, "两边都不会被打到 16 以下", "L=%.1f R=%.1f" % [lh, rh])

	Support.active_heli = null
	print("AIRHELI: 失败=%d" % _fails)
	get_tree().quit(0)
