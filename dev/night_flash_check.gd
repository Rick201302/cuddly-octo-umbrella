extends Node

## 夜视仪开关的环境亮度回归：夜里摘下夜视的那一帧，环境光必须立刻回到夜间压暗值。
## 曾经的表现：摘掉夜视后黑天会亮一下——main 先把夜间基准（环境光 0.75）写回，
## 而 LightControl 每秒才轮询一次，中间最多 1 秒是白天亮度。
## 修法见 scripts/main.gd 的 _process：状态切换后直接 LightControl.apply_now()。
## 用法：godot --headless --path . res://dev/night_flash_check.tscn

var _main: Node
var _player: Node
var _fail := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("  ok  ", label, "  ", detail)
	else:
		_fail += 1
		print("  FAIL ", label, "  ", detail)


## 真机上 current_scene 就是 main；这里 main 是场景根的子节点，转一层保持同一条代码路径。
func apply_time_of_day() -> void:
	if _main != null and _main.has_method("apply_time_of_day"):
		_main.call("apply_time_of_day")


func _env() -> Environment:
	var we := _main.get("_world_env") as WorldEnvironment
	return we.environment if we != null else null


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.4).timeout

	var deploy: Node = null
	for i in 100:
		deploy = _main.get_node_or_null("DeployScreen")
		if deploy != null:
			break
		await get_tree().create_timer(0.2).timeout
	if deploy == null:
		print("NIGHTFLASH: 没有部署台")
		get_tree().quit(1)
		return
	if deploy.has_method("_deploy"):
		deploy.call("_deploy")

	for i in 400:
		_player = _main.get_node_or_null("Player")
		if _player != null and _main.get("_enter_overlay") == null:
			break
		await get_tree().create_timer(0.2).timeout
	if _player == null:
		print("NIGHTFLASH: 没有玩家")
		get_tree().quit(1)
		return
	await get_tree().create_timer(0.5).timeout

	var hud: Node = _main.get("hud")
	var env := _env()
	_check("HUD 与环境存在", hud != null and env != null)
	if hud == null or env == null:
		print("NIGHTFLASH: 失败=", _fail)
		get_tree().quit(1)
		return

	# 进入夜晚：先走一遍 main 的夜间档，再让 LightControl 压暗（正常开局就是这两个叠加）。
	GameState.night_mode = true
	_main.call("apply_time_of_day")
	LightControl.apply_now()
	await get_tree().create_timer(0.3).timeout
	var dark := env.ambient_light_energy
	_check("夜间裸眼已压暗", dark <= 0.10, "%.3f" % dark)

	# 戴夜视：环境回到白天基准，由夜视滤镜负责风格化。
	hud.call("_set_optic_device", "nvg_standard")
	await get_tree().create_timer(0.3).timeout
	var bright := env.ambient_light_energy
	_check("戴夜视后环境回到白天基准", bright > dark * 3.0 + 0.02, "%.3f" % bright)

	# 摘夜视：从下一帧起就不该再出现白天亮度。
	hud.call("_set_optic_device", "")
	var peak := 0.0
	var peak_frame := -1
	for i in 90:
		await get_tree().process_frame
		var cur := env.ambient_light_energy
		if cur > peak:
			peak = cur
			peak_frame = i
	var settled := env.ambient_light_energy
	_check("摘夜视后不再回到白天亮度", peak < dark * 1.6 + 0.02,
			"峰值 %.3f 出现在第 %d 帧" % [peak, peak_frame])
	_check("摘夜视后稳定在夜间压暗值", settled <= dark * 1.2 + 0.005, "%.3f" % settled)

	print("NIGHTFLASH: 暗=", "%.3f" % dark, " 亮=", "%.3f" % bright,
			" 摘后峰值=", "%.3f" % peak, " 终值=", "%.3f" % settled)
	print("NIGHTFLASH: 失败=", _fail)
	get_tree().quit(0 if _fail == 0 else 1)
