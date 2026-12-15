extends Node

## 端到端开火探针：部署后真正按"瞄准/开火"，读武器状态与弹匣余弹。
##   res://dev/probe_fire.tscn            打靶训练场路径
##   res://dev/probe_fire.tscn -- --career 生涯训练合约路径
##   res://dev/probe_fire.tscn -- --base   先进基地再回大厅再打靶

var _mode := "range"


func _ready() -> void:
	var args := OS.get_cmdline_user_args()
	if "--career" in args:
		_mode = "career"
	elif "--base" in args:
		_mode = "base"
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	GameState.set("display_mode", 2)
	GameState.call("apply_display_mode")
	print("PROBE: mode=", _mode, " userdir=", ProjectSettings.globalize_path("user://"))
	var wf := FileAccess.open("user://probe_write.txt", FileAccess.WRITE)
	if wf != null:
		wf.store_line("hello")
		wf.close()
	print("PROBE: 写测试文件 ok=", FileAccess.file_exists("user://probe_write.txt"))
	get_tree().current_scene = null
	await get_tree().process_frame
	if _mode == "base":
		var room: Node = load("res://scenes/base_room.tscn").instantiate()
		add_child(room)
		await get_tree().create_timer(1.2).timeout
		print("PROBE: 基地内 player.locked=", (room.get("player") as Node).get("weapons_locked"))
		room.free()
		await get_tree().process_frame
	if _mode == "career":
		var contract: Dictionary = GameState.career.peek_contract()
		print("PROBE: 合同 slot=", contract.get("slot"), " kind=", contract.get("kind"))
		print("PROBE: career_plan=", GameState.career_plan(contract))
		await _goto("res://scenes/main.tscn", "生涯局")
		await get_tree().create_timer(2.0).timeout
		var m0: Node = get_tree().current_scene
		var d0: Node = m0.get_node_or_null("DeployScreen")
		if d0 != null:
			print("PROBE: _deploy=", d0.call("_deploy"))
	else:
		await _goto("res://scenes/lobby.tscn", "大厅")
		var lobby: Node = get_tree().current_scene
		await get_tree().create_timer(1.0).timeout
		lobby.call("_on_training")
		await get_tree().create_timer(2.5).timeout
		var m1: Node = get_tree().current_scene
		var d1: Node = m1.get_node_or_null("DeployScreen")
		print("PROBE: _deploy=", d1.call("_deploy"))
	Input.action_press("fire")
	for k in 6:
		await get_tree().process_frame
		print("PROBE: pressframe=", k, " pressed=", Input.is_action_pressed("fire"))
	Input.action_release("fire")
	for i in 8:
		await get_tree().create_timer(1.0).timeout
		var main: Node = get_tree().current_scene
		var player: Node = main.get_node_or_null("Player")
		if player == null:
			continue
		var wpn: Node = player.get("weapon")
		var ammo := -1
		if wpn != null:
			ammo = int(wpn.get("ammo"))
		print("PROBE: t=", i + 1, "s mouse=", Input.mouse_mode,
			" locked=", player.get("weapons_locked"),
			" heal=", player.get("healing"),
			" proc=", player.is_processing(),
			" iproc=", player.is_processing_input(),
			" pproc=", player.is_physics_processing(),
			" wproc=", wpn.is_processing() if wpn != null else "n/a",
			" downed=", player.get("downed"),
			" legs=", (player.get("_body_legs") as Array).size() if player.get("_body_legs") != null else "null",
			" wid=", wpn.get("weapon_id") if wpn != null else "n/a",
			" firepressed=", Input.is_action_pressed("fire"),
			" reload=", wpn.call("is_reloading") if wpn != null else "n/a",
			" ammo=", ammo)
		print("PROBE: focus=", DisplayServer.window_is_focused(), " weapon_has_try_fire=", wpn.has_method("try_fire") if wpn != null else "n/a")
		if i == 5 and wpn != null:
			print("PROBE: 直接调用 try_fire 前 ammo=", int(wpn.get("ammo")))
			wpn.call("try_fire")
			await get_tree().create_timer(0.3).timeout
			print("PROBE: 直接调用 try_fire 后 ammo=", int(wpn.get("ammo")))
		if i == 2:
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_RIGHT
			ev.pressed = true
			Input.parse_input_event(ev)
			Input.action_press("aim")
			await get_tree().create_timer(0.4).timeout
			var aiming: Variant = wpn.call("is_aiming") if wpn != null else "n/a"
			print("PROBE: 按住瞄具中 aiming=", aiming)
			var fev := InputEventMouseButton.new()
			fev.button_index = MOUSE_BUTTON_LEFT
			fev.pressed = true
			Input.parse_input_event(fev)
			var had: bool = InputMap.has_action("fire")
			Input.action_press("fire")
			print("PROBE: 按下瞬间 has_action=", had, " pressed=", Input.is_action_pressed("fire"))
			await get_tree().create_timer(0.6).timeout
			var rev := InputEventMouseButton.new()
			rev.button_index = MOUSE_BUTTON_LEFT
			rev.pressed = false
			Input.parse_input_event(rev)
			Input.action_release("fire")
			print("PROBE: 开火后 ammo=", int(wpn.get("ammo")) if wpn != null else -1)
			Input.action_release("aim")
	print("PROBE: DONE")
	get_tree().quit(0)


func _goto(path: String, label: String) -> void:
	print("PROBE: 进", label, " err=", get_tree().change_scene_to_file(path))
	await get_tree().process_frame
	await get_tree().process_frame
