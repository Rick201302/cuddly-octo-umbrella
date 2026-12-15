extends Node

## 窗口模式复现：基地 → 回大厅 → 训练场 → 点部署，检查鼠标与开火状态。
## godot --path . res://dev/probe_lock3.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	# 本机有插件会杀掉全屏游戏：强制窗口化，否则任务跑到大厅就被杀。
	GameState.set("display_mode", 2)
	GameState.call("apply_display_mode")
	print("PROBE: 加载基地")
	var room: Node = load("res://scenes/base_room.tscn").instantiate()
	add_child(room)
	await get_tree().create_timer(1.5).timeout
	print("PROBE: 基地里 mouse=", Input.mouse_mode, " locked=", (room.get("player") as Node).get("weapons_locked"))
	room.free()
	await get_tree().process_frame
	print("PROBE: 基地已释放 mouse=", Input.mouse_mode)
	get_tree().current_scene = null
	var err := get_tree().change_scene_to_file("res://scenes/lobby.tscn")
	print("PROBE: 进大厅 err=", err)
	await get_tree().create_timer(1.5).timeout
	var lobby: Node = get_tree().current_scene
	print("PROBE: lobby=", lobby, " mouse=", Input.mouse_mode)
	lobby.call("_on_training")
	await get_tree().create_timer(2.5).timeout
	var main: Node = get_tree().current_scene
	print("PROBE: main=", main, " mouse=", Input.mouse_mode)
	var deploy: Node = main.get_node_or_null("DeployScreen") if main != null else null
	print("PROBE: deploy=", deploy, " visible=", (deploy as CanvasLayer).visible if deploy != null else "n/a")
	if deploy != null:
		print("PROBE: _deploy -> ", deploy.call("_deploy"))
	await get_tree().create_timer(2.5).timeout
	main = get_tree().current_scene
	var player: Node = main.get_node_or_null("Player")
	print("PROBE: 部署后 mouse=", Input.mouse_mode, " paused=", get_tree().paused, " deploying=", GameState.deploying)
	if player != null:
		print("PROBE: locked=", player.get("weapons_locked"), " process=", player.is_processing(),
			" heal=", player.get("healing"), " throw=", player.get("throwing"))
	print("PROBE: DONE")
	get_tree().quit(0)
