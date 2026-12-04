extends Node

## 小局开场 3 秒准备自检（headless）：开打前冻结玩家操作并倒计时，
## 到点自动解锁；结算/整场结束打断倒计时时不会把锁留成解开状态。
## 跑法：godot --headless --path <项目> res://dev/round_ready_probe.tscn

var _main: Node
var fails: int = 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	GameState.match_target_wins = 3
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.0).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(2.0).timeout

	var player = _main.get_node_or_null("Player")
	if player == null:
		print("READY: 失败 没有 Player")
		get_tree().quit(1)
		return

	# 1 秒准备，便于观察冻结与到点解锁。
	var now_unix := int(Time.get_unix_time_from_system() * 1000.0)
	var payload := {
		"round_index": 1,
		"team_wins": {"slot_0": 0, "slot_1": 0, "slot_2": 0, "slot_3": 0},
		"target_wins": 3,
		"loadouts": {},
		"ready_unix_msec": now_unix + 1000,
	}
	_main._begin_round_ready(1, payload, false)
	_check("准备期已锁定", bool(_main._round_locked))
	_check("准备期玩家物理停摆", not player.is_physics_processing())
	_check("准备期玩家输入停摆", not player.is_processing_input())
	# headless 没有真实窗口，鼠标模式无从设置，只在校验窗口模式下断言。
	if DisplayServer.get_name() == "headless":
		print("READY: SKIP 准备期鼠标仍被捕获（headless 无窗口）")
	else:
		_check("准备期鼠标仍被捕获", Input.mouse_mode == Input.MOUSE_MODE_CAPTURED)

	await get_tree().create_timer(1.6).timeout
	_check("倒计时到点自动解锁", not bool(_main._round_locked))
	_check("解锁后玩家物理恢复", player.is_physics_processing())
	_check("解锁后玩家输入恢复", player.is_processing_input())

	# 结算打断：准备期间来了结算/整场结束，倒计时协程必须作废，不能之后把锁解开。
	payload["ready_unix_msec"] = int(Time.get_unix_time_from_system() * 1000.0) + 1000
	_main._begin_round_ready(2, payload, false)
	_check("第二次准备已锁定", bool(_main._round_locked))
	_main._ready_token += 1
	_main._set_round_locked(true)
	await get_tree().create_timer(1.6).timeout
	_check("被打断的倒计时不再解锁", bool(_main._round_locked))

	print("READY: 失败=%d" % fails)
	if fails == 0:
		print("READY: 通过")
	get_tree().quit(1 if fails > 0 else 0)


func _check(name: String, ok: bool) -> void:
	if ok:
		print("READY: OK  ", name)
	else:
		fails += 1
		print("READY: FAIL ", name)
