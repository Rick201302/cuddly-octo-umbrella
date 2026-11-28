extends Node3D

## 三层公寓可走性硬检查：空地上摆一栋 house_3story，用真实玩家角色
## （CharacterBody3D + 胶囊 半径 0.4 / 高 1.8，走 player.gd 的移动与自动登步）
## 从 1F 梯口按物理帧一路走到屋面，逐段记录最高 Y：
##   ① 必须真的站上屋面（峰值 Y ≥ 屋面 9.0 + 0.5）；
##   ② 全程任何 1.2 秒窗口内位移 < 0.05 米即判定"卡住"，累计为失败；
##   ③ 每段路点都到点，超时也算失败。
## 用法: godot --headless --path . --log-file dev\threestory_walk_check.log res://dev/threestory_walk_check.tscn

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const PlayerScript := preload("res://scripts/player/player.gd")

const STUCK_WINDOW := 1.2
const STUCK_DIST := 0.05
## 三层公寓自成一个层高体系：楼面 0 / 3.0 / 6.0，屋面 9.0（见 tile_kit 的 TS_*）。
## player.gd 的节点原点在脚底（胶囊挂在 y=0.9），所以站在屋面上 y ≈ 9.0；
## 断言：峰值 ≥ 屋面 - 0.05，且必须 ≥ 三层楼面 + 0.5（6.5）。
const ROOF_Y := 9.0
const FLOOR3_Y := 6.0
const WANT_PEAK := ROOF_Y - 0.05
## 路点（只用 x/z）：1F 梯口凹间 → 梯 1 → 梯 2 → 3F 南平台 → 3F 走廊 → 3F 北平台 → 梯 3 → 屋面
const WAYPOINTS := [
	Vector3(3.00, 0.0, -1.50),
	Vector3(3.00, 0.0, 0.60),
	Vector3(3.00, 0.0, 2.40),
	Vector3(3.00, 0.0, 3.30),
	Vector3(1.30, 0.0, 3.20),
	Vector3(0.90, 0.0, -1.20),
	Vector3(1.30, 0.0, -2.95),
	Vector3(3.00, 0.0, -3.20),
	Vector3(3.00, 0.0, -2.60),
	Vector3(3.00, 0.0, 0.00),
	Vector3(3.00, 0.0, 0.80),
	Vector3(2.00, 0.0, 1.60),
]

var _player: CharacterBody3D
var _fails := 0
var _peak := 0.0
var _stuck_events := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var kit = TileKitScript.new()
	# 一整块地面，顶面 -0.02，和正式地图的玩法面一致。
	kit.add_box(self, Vector3(0, -0.14, 0), Vector3(60, 0.24, 60),
		kit.mat_simple(Color(0.2, 0.2, 0.21), "asphalt", 0.2))
	kit.build(self, "house_3story", Vector3.ZERO, 0.0)
	for _i in 3:
		await get_tree().physics_frame

	_player = PlayerScript.new()
	_player.name = "WalkPlayer"
	add_child(_player)
	# 站在 1F 北端梯口凹间里（z -3.20 在凹间内，胶囊南沿不碰第一级踏步）。
	_player.global_position = Vector3(3.00, 0.95, -3.20)
	_player.velocity = Vector3.ZERO
	for _i in 4:
		await get_tree().physics_frame
	print("T3WALK: 起点 %s" % str(_player.global_position))
	await _run()
	print("T3WALK: 峰值 Y=%.2f（屋面 %.2f，要求 ≥ %.2f；三层楼面+0.5 = %.2f）卡住事件=%d" % [
		_peak, ROOF_Y, WANT_PEAK, FLOOR3_Y + 0.5, _stuck_events])
	if _peak < WANT_PEAK:
		print("T3WALK: 失败 —— 没走到屋面")
		_fails += 1
	_fails += _stuck_events
	print("T3WALK: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _run() -> void:
	Input.action_press("move_forward")
	var wp := 0
	var frames := 0
	var samples: Array = []
	var last_report := 0.0
	while wp < WAYPOINTS.size() and frames < 3600:
		await get_tree().physics_frame
		frames += 1
		var pos := _player.global_position
		_peak = maxf(_peak, pos.y)
		# 1.2 秒滑动窗口：窗口起点到现在位移 < 0.05 米 → 卡住
		samples.append([frames, pos])
		while samples.size() > 0 and frames - int(samples[0][0]) > int(STUCK_WINDOW * 60.0):
			samples.pop_front()
		# 窗口必须真的攒满 1.2 秒才判：否则刚 clear 完下一帧就误报（旧版每 3 帧一条）。
		if samples.size() > 1 and frames - int(samples[0][0]) >= int(STUCK_WINDOW * 60.0):
			var old: Vector3 = samples[0][1]
			if pos.distance_to(old) < STUCK_DIST:
				_stuck_events += 1
				print("T3WALK: 卡住！t=%.2f 位置 %s 目标路点 %d %s" % [
					float(frames) / 60.0, str(pos), wp, str(WAYPOINTS[wp])])
				samples.clear()
		var wp_pos: Vector3 = WAYPOINTS[wp]
		var flat := Vector2(wp_pos.x - pos.x, wp_pos.z - pos.z)
		if flat.length() < 0.55:
			print("T3WALK: 到点 %d/%d %s y=%.2f t=%.2f" % [
				wp + 1, WAYPOINTS.size(), str(wp_pos), pos.y, float(frames) / 60.0])
			wp += 1
			samples.clear()
			continue
		_player.rotation.y = atan2(-flat.x, -flat.y)
		if pos.y < 0.0:
			# 掉出世界（理论不会发生）就停下，避免无限循环。
			print("T3WALK: 掉出地面 %s" % str(pos))
			_fails += 1
			break
		if float(frames) - last_report > 300.0:
			last_report = float(frames)
			print("T3WALK: t=%.2f y=%.2f 目标 %d %s" % [
				float(frames) / 60.0, pos.y, wp, str(wp_pos)])
	Input.action_release("move_forward")
	if wp < WAYPOINTS.size():
		print("T3WALK: 路点没走完（%d/%d）位置 %s" % [wp, WAYPOINTS.size(), str(_player.global_position)])
		_fails += 1
