extends Node

## 走路 / 冲刺 与「收枪姿态 + 禁止开火」的回归检查。
##
## 背景：走路速度 WALK_SPEED = 6.0 m/s，冲刺 9.0。冲刺判据曾经写成
## 「水平速度 > 5」，于是**正常走路也越过阈值**：一走路就收枪、打不出子弹。
## 判据现在改成玩家的冲刺意图（Player.is_sprinting），这个检查逐档盯死它：
##   站立 → 能开火；走路（速度已过 5，但没按 shift）→ 能开火、不收枪；
##   冲刺 → 收枪、禁射；松开 shift → 立刻恢复能开火、姿态落回。
##
## 用法: godot --headless --path . res://dev/sprint_fire_check.tscn

var _fail := 0


func _ready() -> void:
	GameState.test_invincible = true
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(2.0).timeout

	# 敌人不许插手：这个检查只看玩家自己的移动与开火门禁。
	var squad = main.get_node_or_null("Squad")
	if squad != null:
		squad._reinforce_budget = 0
		for e in squad.enemies:
			if is_instance_valid(e):
				e.set_physics_process(false)
				e.set_process(false)

	var player = main.get_node_or_null("Player")
	if player == null:
		push_error("SPRINT: 缺少 Player")
		_finish()
		return
	var weapon = player.get("weapon")
	if weapon == null:
		push_error("SPRINT: 玩家没有武器")
		_finish()
		return

	_face_open(player)
	# 等拔枪动画走完：_drawing 期间本来就不能开火，会污染判据。
	await get_tree().create_timer(1.5).timeout

	# ---- 站立：不收枪、能开火 ----
	_shot(player, "站立")

	# ---- 走路：速度已经超过旧的 5 m/s 阈值，但不该被当成冲刺 ----
	Input.action_press("move_forward")
	await get_tree().create_timer(0.9).timeout
	var walk_speed := _flat_speed(player)
	_check("走路速度越过旧阈值", walk_speed > 5.0, "%.2f m/s" % walk_speed)
	_check("走路不算冲刺", not player.is_sprinting(), "is_sprinting=false")
	_check("走路不收枪", float(weapon.get("_sprint_blend")) < 0.1,
			"混合=%.2f" % float(weapon.get("_sprint_blend")))
	_shot(player, "走路")

	# ---- 冲刺：收枪 + 禁射 ----
	Input.action_press("sprint")
	await get_tree().create_timer(0.9).timeout
	_check("按住 shift 才算冲刺", player.is_sprinting(), "is_sprinting=true")
	_check("冲刺收枪", float(weapon.get("_sprint_blend")) > 0.6,
			"混合=%.2f" % float(weapon.get("_sprint_blend")))
	_no_shot(player, "冲刺")

	# ---- 松开 shift：立刻能打，姿态落回 ----
	Input.action_release("sprint")
	await get_tree().create_timer(0.5).timeout
	_check("松开 shift 不再是冲刺", not player.is_sprinting(), "is_sprinting=false")
	_check("冲刺姿态回落", float(weapon.get("_sprint_blend")) < 0.2,
			"混合=%.2f" % float(weapon.get("_sprint_blend")))
	_shot(player, "松手后")

	Input.action_release("move_forward")
	_finish()


## 扣一次扳机，弹药必须掉：这一步用来说明"这一档允许开火"。
func _shot(player, tag: String) -> void:
	var w = player.get("weapon")
	# 每档都补满弹匝，前一档打完不至于把这一档的空仓读成"被拦住"。
	w.set("ammo", 30)
	w.set("_fire_timer", 0.0)
	var before := int(w.get("ammo"))
	w.try_fire()
	await get_tree().create_timer(0.35).timeout
	var after := int(w.get("ammo"))
	_check("%s 能开火" % tag, after < before, "弹药 %d→%d" % [before, after])


## 反过来：扣扳机弹药不能掉。
func _no_shot(player, tag: String) -> void:
	var w = player.get("weapon")
	w.set("ammo", 30)
	w.set("_fire_timer", 0.0)
	var before := int(w.get("ammo"))
	w.try_fire()
	await get_tree().create_timer(0.35).timeout
	var after := int(w.get("ammo"))
	_check("%s 被禁射" % tag, after == before, "弹药 %d→%d" % [before, after])


func _flat_speed(player) -> float:
	return Vector2(player.velocity.x, player.velocity.z).length()


func _check(label: String, ok: bool, detail: String) -> void:
	if ok:
		print("SPRINT: %s OK (%s)" % [label, detail])
	else:
		push_error("SPRINT: %s 失败 (%s)" % [label, detail])
		_fail += 1


## 把玩家转向通视距离最长的一侧：冲锋枪要跑 0.9 秒（约 8 米），
## 前方是墙的话速度会掉下来，走路档就测不准了。
func _face_open(player) -> void:
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var cam: Camera3D = player.get("camera")
	var eye: Vector3 = cam.global_position
	var best_dir := Vector3(0, 0, -1)
	var best := -1.0
	for i in 24:
		var yaw := TAU * float(i) / 24.0
		var dir := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var q := PhysicsRayQueryParameters3D.create(eye, eye + dir * 220.0)
		q.collision_mask = 1
		q.exclude = [player.get_rid()]
		var hit: Dictionary = space.intersect_ray(q)
		var dist := 220.0
		if not hit.is_empty():
			dist = eye.distance_to(hit["position"])
		if dist > best:
			best = dist
			best_dir = dir
	player.rotation.y = atan2(-best_dir.x, -best_dir.z)
	# 抬头看平：低头时枪口会朝地，_probe_wall 可能把地面当成贴墙。
	player.set("_pitch", 0.0)
	print("SPRINT: 观测朝向 yaw=%.0f° 通视=%.0f 米" % [rad_to_deg(player.rotation.y), best])


func _finish() -> void:
	print("SPRINT: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)
