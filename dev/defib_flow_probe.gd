extends Node

## 倒地自救自检：真实部署 → 倒地 → 真实按键分发（Input.parse_input_event）。
## 覆盖：带了能电起来、没带的提示、电量用尽提示、冷却提示。
## 用法: godot --headless --path . res://dev/defib_flow_probe.tscn

const DEFIB := "defibrillator"

var _main: Node
var _fails := 0


func _check(ok: bool, what: String) -> void:
	if ok:
		print("DEBIFFLOW: OK   %s" % what)
	else:
		print("DEBIFFLOW: FAIL %s" % what)
		_fails += 1


func _press_f() -> void:
	var ev := InputEventAction.new()
	ev.action = "interact"
	ev.pressed = true
	Input.parse_input_event(ev)
	await get_tree().process_frame
	await get_tree().process_frame


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.debug_unlock_everything()
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.0).timeout

	var deploy: Node = _main.get_node_or_null("DeployScreen")
	GameState.deployed_medical[DEFIB] = 1
	_check(deploy._deploy(), "部署成功")

	var player = _main.get_node_or_null("Player")
	var hud = _main.get("hud")
	await get_tree().create_timer(0.5).timeout
	_check(GameState.item_count(DEFIB) == 1, "部署后库存=1")
	_check(player.defib_charges == 3, "部署后充能=3")

	# ① 带了起搏器：按 F 弹出小游戏
	player._enter_downed()
	await get_tree().process_frame
	await _press_f()
	_check(player._defib_game != null, "带起搏器 按 F 打开电击小游戏")
	if player._defib_game != null:
		var g: Control = player._defib_game
		var vs: Vector2 = g.get_viewport_rect().size
		_check(g.size.distance_to(vs) < 2.0 and g.position.length() < 2.0,
				"小游戏铺满视口并居中 size=%s 视口=%s" % [str(g.size), str(vs)])
	player._on_defib_success()
	await get_tree().process_frame
	_check(not player.downed, "一次成功后爬起来")
	_check(player.defib_charges == 2 and player.defib_cooldown > 0.0, "扣 1 次充能并进入冷却")

	# ② 冷却中再倒地：不给开小游戏，且 HUD 有提示
	player._enter_downed()
	await get_tree().process_frame
	await _press_f()
	_check(player._defib_game == null, "冷却中不打开小游戏")
	_check(hud._note_label != null and hud._note_label.visible
			and String(hud._note_label.text).contains("冷却"), "HUD 提示冷却中：%s" % String(hud._note_label.text))
	player.revive_from_downed(50.0)
	await get_tree().process_frame

	# ③ 电量用尽
	player.defib_charges = 0
	player.defib_cooldown = 0.0
	player._enter_downed()
	await get_tree().process_frame
	await _press_f()
	_check(player._defib_game == null, "电量用尽不打开小游戏")
	_check(String(hud._note_label.text).contains("电量"), "HUD 提示电量用尽：%s" % String(hud._note_label.text))
	player.revive_from_downed(50.0)
	await get_tree().process_frame

	# ④ 没带起搏器：倒地瞬间与按 F 都要有提示
	GameState.set_item_count(DEFIB, 0)
	player.refresh_defib()
	player._enter_downed()
	await get_tree().process_frame
	_check(String(hud._note_label.text).contains("没有心脏起搏器"), "倒地瞬间提示没带：%s" % String(hud._note_label.text))
	await _press_f()
	_check(player._defib_game == null, "没带时不打开小游戏")
	_check(String(hud._note_label.text) == "没有心脏起搏器", "按 F 提示没带：%s" % String(hud._note_label.text))

	# ⑤ 联机（合作 / PVP）一律不能自救，即使带着起搏器
	player.revive_from_downed(50.0)
	await get_tree().process_frame
	var err: int = Net.host(7799, "coop")
	await get_tree().create_timer(0.3).timeout
	GameState.set_item_count(DEFIB, 1)
	player.refresh_defib()
	_check(err == OK and Net.online(), "起主机成功（多人）err=%d" % err)
	player._enter_downed()
	await get_tree().process_frame
	_check(String(hud._note_label.text).contains("多人模式不能自救"), "倒地瞬间提示多人不能自救：%s" % String(hud._note_label.text))
	await _press_f()
	_check(player._defib_game == null, "多人模式按 F 不打开小游戏")
	_check(String(hud._note_label.text).contains("等队友"), "多人模式按 F 提示等队友：%s" % String(hud._note_label.text))
	_check(player.defib_charges == 3, "多人模式没扣充能")
	Net.leave()
	await get_tree().process_frame

	print("DEBIFFLOW: 失败=%d" % _fails)
	if _fails == 0:
		print("DEBIFFLOW: 通过")
	await get_tree().create_timer(0.2).timeout
	get_tree().quit(1 if _fails > 0 else 0)
