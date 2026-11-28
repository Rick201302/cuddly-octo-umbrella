extends Node

## 越界惩罚回归：把玩家送到 play_bounds 外，等满 15 秒，必须判死。
## 特意开着 test_invincible —— 越界是规则惩罚，不能被无敌免疫。
##
## 用法: godot --headless --path . res://dev/boundary_check.tscn

const WAIT_SECONDS := 17.0

var failures := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.set_time_mode("day")
	LevelBuilder.forced_seed = 20261122
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.5).timeout

	var player = main.get_node_or_null("Player")
	var level = main.get_node_or_null("Level")
	var guard = main.get_node_or_null("BoundaryGuard")
	if player == null or level == null or guard == null:
		_fail("缺少 Player / Level / BoundaryGuard")
		_finish()
		return

	var bounds: Rect2 = level.play_bounds
	# 送到 +X 边界外 25 米，落地高度，确保离开 play_bounds。
	player.global_position = Vector3(bounds.end.x + 25.0, 0.5, 0.0)
	player.velocity = Vector3.ZERO
	await get_tree().create_timer(WAIT_SECONDS).timeout

	if not player.is_alive():
		print("BOUNDARY: 越界满 15 秒判死 OK（无敌状态也生效）")
	else:
		_fail("越界满 15 秒仍未死亡（health=%.1f 界外计时=%.1f）" % [
			player.health, float(guard.get("_outside_time"))])
	_finish()


func _fail(message: String) -> void:
	push_error("BOUNDARY: " + message)
	failures += 1


func _finish() -> void:
	print("BOUNDARY: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)
