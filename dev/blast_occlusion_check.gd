extends Node3D
## 导弹爆炸的遮挡回归：
##   1) 墙后的目标只吃 35% 衰减伤害（走真实 _friendly_fire_damage 路径）；
##   2) 遮挡射线只认碰撞层 1 —— 人（层 4）和丢出来的手雷/标记弹（层 8）都不挡；
##   3) 隔墙不吃冲击波（不压音量）。
## 对应需求：「导弹的冲击波会被阻挡（人不算，物品丢出来的那个不算）」。

var _fails := 0


class Dummy extends Node3D:
	var taken := 0.0

	func take_damage(amount: float) -> void:
		taken += amount


func _check(ok: bool, label: String, detail := "") -> void:
	if ok:
		print("BLAST: %s OK %s" % [label, detail])
	else:
		_fails += 1
		printerr("BLAST: %s FAIL %s" % [label, detail])


func _box_body(layer: int, pos: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	body.position = pos
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	add_child(body)
	return body


func _settle() -> void:
	# 刚 add_child 的碰撞体要到下一个物理帧才进 space，射线必须等两帧。
	await get_tree().physics_frame
	await get_tree().physics_frame


func _ready() -> void:
	var watchdog := Timer.new()
	watchdog.wait_time = 20.0
	watchdog.one_shot = true
	watchdog.autostart = true
	watchdog.timeout.connect(func() -> void:
		printerr("BLAST: 看门狗超时")
		get_tree().quit(2))
	add_child(watchdog)
	await _settle()

	var blast := Vector3.ZERO
	var open_dummy := Dummy.new()
	open_dummy.position = Vector3(4.0, 1.0, 0.0)
	open_dummy.add_to_group("enemies")
	add_child(open_dummy)
	var walled_dummy := Dummy.new()
	walled_dummy.position = Vector3(12.0, 1.0, 0.0)
	walled_dummy.add_to_group("enemies")
	add_child(walled_dummy)
	_box_body(1, Vector3(8.0, 0.0, 0.0), Vector3(0.6, 6.0, 12.0))
	await _settle()

	Support._friendly_fire_damage(blast, 170.0, 24.0)
	var open_dist := blast.distance_to(open_dummy.global_position + Vector3(0.0, 1.0, 0.0))
	var wall_dist := blast.distance_to(walled_dummy.global_position + Vector3(0.0, 1.0, 0.0))
	var open_expected := 170.0 * (1.0 - open_dist / 24.0)
	var wall_expected := 170.0 * (1.0 - wall_dist / 24.0) * 0.35
	_check(absf(open_dummy.taken - open_expected) < 0.5,
			"空地按距离衰减", "%.1f / %.1f" % [open_dummy.taken, open_expected])
	_check(absf(walled_dummy.taken - wall_expected) < 0.5,
			"墙后只剩 35%", "%.1f / %.1f" % [walled_dummy.taken, wall_expected])

	# 遮挡判定本身：人 / 丢出来的东西不挡，墙挡。
	var probe_from := Vector3(0.0, 1.0, 40.0)
	var probe_to := Vector3(0.0, 1.0, 52.0)
	_check(not Support._blast_blocked(probe_from, probe_to), "空路不挡")
	_box_body(4, Vector3(0.0, 1.0, 45.0), Vector3(2.0, 2.0, 1.0))
	_box_body(8, Vector3(0.0, 1.0, 47.5), Vector3(1.0, 1.0, 1.0))
	await _settle()
	_check(not Support._blast_blocked(probe_from, probe_to),
			"人不挡、丢出来的手雷标记弹不挡")
	_box_body(1, Vector3(0.0, 1.0, 49.5), Vector3(4.0, 4.0, 0.6))
	await _settle()
	_check(Support._blast_blocked(probe_from, probe_to), "墙挡冲击波")

	# 隔墙不吃冲击波：Sfx 的压音量值保持 1.0（没被 duck）。
	var listener := Node3D.new()
	listener.position = Vector3(0.0, 0.0, 52.0)
	listener.add_to_group("player")
	add_child(listener)
	await _settle()
	var duck_before := float(Sfx.get("_shock_duck"))
	Support._apply_shockwave(Vector3(0.0, 0.0, 40.0), 24.0)
	var duck_blocked := float(Sfx.get("_shock_duck"))
	_check(duck_before >= 0.999 and duck_blocked >= 0.999,
			"隔墙不压音量", "before=%.2f after=%.2f" % [duck_before, duck_blocked])
	listener.position = Vector3(0.0, 0.0, 43.0)
	Support._apply_shockwave(Vector3(0.0, 0.0, 40.0), 24.0)
	var duck_open := float(Sfx.get("_shock_duck"))
	_check(duck_open < 0.95, "空路会压音量", "duck=%.2f" % duck_open)

	print("BLAST: 失败=%d" % _fails)
	get_tree().quit(0)
