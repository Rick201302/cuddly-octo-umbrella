extends Node3D

## 「玩家正看着的敌人必须满帧 + 正常渲染」自检。
## 用法: godot --headless --path . --log-file dev\observe_check.log res://dev/observe_check.tscn
##
## 断言：
##   1) 敌人放在玩家正前方 100 米 → 被观察、stride=1、模型可见
##   2) 敌人放在玩家背后 100 米   → 未被观察、stride>1、模型隐藏（原有降级不变）
##   3) 敌人放在玩家背后 20 米（26 米门槛内）→ 仍算被观察、满帧

const FRONT_DIST := 100.0
const BACK_DIST := 100.0
const NEAR_BACK_DIST := 20.0
## 视锥缓存最长 0.2 秒：换位后至少等 0.35 秒，读到的才是新位置的结果。
const SETTLE_SECONDS := 0.4

var failures := 0
var _main: Node = null
var _player = null
var _squad = null
var _enemy = null


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.training_range = false
	# 夜视/热成像会让 80 米外也不隐藏，这里必须关掉才能验证渲染降级。
	GameState.optic_device = ""
	GameState.map_id = "longstreet"
	GameState.map_size = "medium"
	LevelBuilder.forced_seed = 20261122

	var packed := load("res://scenes/main.tscn")
	if packed == null:
		push_error("OBSERVE: main.tscn 加载失败")
		_finish()
		return
	_main = packed.instantiate()
	add_child(_main)
	await get_tree().create_timer(2.5).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(2.5).timeout
	_player = _main.get_node_or_null("Player")
	_squad = _main.get_node_or_null("Squad")
	if _player == null or _squad == null:
		push_error("OBSERVE: 缺 Player 或 Squad 节点（部署没成功？）")
		_finish()
		return
	if _player.camera == null:
		push_error("OBSERVE: 玩家没有相机")
		_finish()
		return
	_enemy = _pick_enemy()
	if _enemy == null:
		push_error("OBSERVE: 没有存活敌人")
		_finish()
		return
	print("OBSERVE: 地图=%s 玩家=%s 敌人=%s 相机=%s" % [
		GameState.map_id, str(_player.global_position),
		str(_enemy.global_position), str(_player.camera.global_position)])

	var fwd := _flat_forward()
	await _place_and_report("正前方 %.0f 米" % FRONT_DIST, fwd * FRONT_DIST, true)
	await _place_and_report("背后 %.0f 米" % BACK_DIST, -fwd * BACK_DIST, false)
	await _place_and_report("背后 %.0f 米（26 米内）" % NEAR_BACK_DIST, -fwd * NEAR_BACK_DIST, true)
	_bench_observe()
	_finish()


## 微基准：新增判定每帧到底多贵。断言跑完之后才测，不影响上面的判定。
func _bench_observe() -> void:
	if not is_instance_valid(_enemy) or _enemy.is_dead():
		return
	var far_sq := 100.0 * 100.0
	var n := 2000
	var t0 := Time.get_ticks_usec()
	for i in n:
		_enemy.call("_camera_sees_me")
	var frustum_us := float(Time.get_ticks_usec() - t0) / float(n)
	# 稳态路径：没到刷新点，只有一次减法 + 比较。
	_enemy.set("_observe_timer", 9999.0)
	t0 = Time.get_ticks_usec()
	for i in n:
		_enemy.call("_update_observed", far_sq, 0.0)
	var frame_us := float(Time.get_ticks_usec() - t0) / float(n)
	_enemy.set("_observe_timer", 0.0)
	print("OBSERVE: 每帧稳态开销=%.3f us/敌人（含 call 开销） 视锥测试=%.2f us/敌人/0.2秒" % [frame_us, frustum_us])


func _pick_enemy():
	for e in _squad.enemies:
		if is_instance_valid(e) and not e.is_dead():
			return e
	return null


## 相机水平朝向：Godot 相机看 -Z。
func _flat_forward() -> Vector3:
	var fwd: Vector3 = -_player.camera.global_basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return Vector3(0.0, 0.0, -1.0)
	return fwd.normalized()


func _place_and_report(label: String, offset: Vector3, expect_observed: bool) -> void:
	if not is_instance_valid(_enemy) or _enemy.is_dead():
		_fail("%s 前敌人已失效/阵亡，无法继续" % label)
		return
	_enemy.global_position = _player.global_position + offset
	_enemy.velocity = Vector3.ZERO
	await get_tree().create_timer(SETTLE_SECONDS).timeout

	var observed: bool = bool(_enemy.get("_observed"))
	var stride: int = int(_enemy.get("_think_stride"))
	var body = _enemy.get("body_root")
	var visible_now: bool = body != null and (body as Node3D).visible
	var hidden: bool = bool(_enemy.get("_visual_hidden"))
	var dist: float = _enemy.global_position.distance_to(_player.global_position)
	var chest: Vector3 = _enemy.global_position + Vector3(0.0, 1.1, 0.0)
	print("OBSERVE: %s | 距离=%.1f米 视锥内=%s 被观察=%s stride=%d 模型可见=%s _visual_hidden=%s" % [
		label, dist, str(_player.camera.is_position_in_frustum(chest)),
		str(observed), stride, str(visible_now), str(hidden)])

	if observed != expect_observed:
		_fail("%s 被观察应为 %s，实际 %s" % [label, str(expect_observed), str(observed)])
	if expect_observed:
		if stride != 1:
			_fail("%s 被观察时 stride 应为 1（满帧），实际 %d" % [label, stride])
		if not visible_now:
			_fail("%s 被观察时 body_root.visible 必须为 true" % label)
		if hidden:
			_fail("%s 被观察时 _visual_hidden 必须为 false" % label)
	else:
		if stride <= 1:
			_fail("%s 未被观察时 stride 应 >1（降级仍生效），实际 %d" % [label, stride])
		if visible_now:
			_fail("%s 未被观察且 >80 米时 body_root.visible 应为 false" % label)


func _fail(message: String) -> void:
	push_error("OBSERVE: " + message)
	failures += 1


func _finish() -> void:
	print("OBSERVE: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
