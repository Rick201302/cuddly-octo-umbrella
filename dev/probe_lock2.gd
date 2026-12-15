extends Node

## 真实路径复现：大厅 → 生涯基地 → ESC 回主菜单 → 训练场 → 点「开始行动」，
## 然后检查玩家能不能开火（mouse_mode / weapons_locked / processing）。
## 窗口模式跑：godot --path . res://dev/probe_lock2.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	get_tree().current_scene = null
	await _goto("res://scenes/lobby.tscn", "大厅")
	var lobby: Node = get_tree().current_scene
	lobby.call("_enter_base_room")
	await _wait_scene("res://scenes/base_room.tscn", "基地")
	var room: Node = get_tree().current_scene
	await get_tree().create_timer(1.2).timeout
	var pm: Node = room.get("pause_menu")
	pm.call("_on_return_to_lobby")
	await _wait_scene("res://scenes/lobby.tscn", "回到大厅")
	var lobby2: Node = get_tree().current_scene
	await get_tree().create_timer(0.8).timeout
	print("PROBE: 进训练场前 flags career_pending=", GameState.career_pending,
		" auto=", GameState.career_auto_deploy,
		" cont=", GameState.continue_auto_deploy,
		" deploying=", GameState.deploying)
	lobby2.call("_on_training")
	await _wait_scene("res://scenes/main.tscn", "训练场")
	var main: Node = get_tree().current_scene
	await get_tree().create_timer(2.0).timeout
	var player: Node = main.get_node_or_null("Player")
	var deploy: Node = main.get_node_or_null("DeployScreen")
	print("PROBE: player=", player, " deploy=", deploy,
		" visible=", (deploy as CanvasLayer).visible if deploy != null else "n/a",
		" paused=", get_tree().paused, " mouse=", Input.mouse_mode)
	if deploy != null:
		var ok: bool = deploy.call("_deploy")
		print("PROBE: _deploy() -> ", ok)
	await get_tree().create_timer(2.0).timeout
	player = main.get_node_or_null("Player")
	print("PROBE: deploying=", GameState.deploying, " paused=", get_tree().paused,
		" mouse=", Input.mouse_mode)
	if player != null:
		print("PROBE: weapons_locked=", player.get("weapons_locked"),
			" process=", player.is_processing(),
			" phys=", player.is_physics_processing(),
			" input=", player.is_processing_input())
		var weapon: Node = player.get("weapon")
		print("PROBE: weapon=", weapon, " visible=", (weapon as Node3D).visible if weapon != null else "n/a")
		print("PROBE: healing=", player.get("healing"), " throwing=", player.get("throwing"))
	print("PROBE: DONE")
	get_tree().quit(0)


func _goto(path: String, label: String) -> void:
	var err := get_tree().change_scene_to_file(path)
	print("PROBE: 进", label, " err=", err)
	await get_tree().process_frame
	await get_tree().process_frame


func _wait_scene(path: String, label: String) -> void:
	for i in 400:
		await get_tree().create_timer(0.1).timeout
		var cs: Node = get_tree().current_scene
		if cs != null and cs.scene_file_path == path:
			print("PROBE: 已进入", label)
			return
	print("PROBE: 等待", label, "超时")
