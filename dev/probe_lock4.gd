extends Node

## 训练场鼠标捕获对比：可选 --no-base 跳过基地。
##   godot --path . res://dev/probe_lock4.tscn [--no-base]

var _with_base := true


func _ready() -> void:
	_with_base = not "--no-base" in OS.get_cmdline_user_args()
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	GameState.set("display_mode", 2)
	GameState.call("apply_display_mode")
	print("PROBE: with_base=", _with_base)
	get_tree().current_scene = null
	if _with_base:
		var room: Node = load("res://scenes/base_room.tscn").instantiate()
		add_child(room)
		await get_tree().create_timer(1.5).timeout
		room.free()
		await get_tree().process_frame
	await _goto("res://scenes/lobby.tscn", "大厅")
	var lobby: Node = get_tree().current_scene
	await get_tree().create_timer(1.0).timeout
	lobby.call("_on_training")
	await get_tree().create_timer(2.5).timeout
	var main: Node = get_tree().current_scene
	var deploy: Node = main.get_node_or_null("DeployScreen")
	print("PROBE: 部署前 mouse=", Input.mouse_mode, " deploy_visible=", (deploy as CanvasLayer).visible if deploy != null else "n/a")
	if deploy != null:
		print("PROBE: _deploy -> ", deploy.call("_deploy"))
	for i in 12:
		await get_tree().create_timer(1.0).timeout
		main = get_tree().current_scene
		var cine: Node = null
		var overlay: Node = null
		if main != null:
			cine = main.get("cinematic")
			overlay = main.get("_enter_overlay")
		print("PROBE: t=", i + 1, "s mouse=", Input.mouse_mode,
			" paused=", get_tree().paused,
			" cine=", cine != null and is_instance_valid(cine) and (cine as Node).is_processing(),
			" overlay=", overlay != null)
	var player: Node = main.get_node_or_null("Player") if main != null else null
	if player != null:
		print("PROBE: locked=", player.get("weapons_locked"), " heal=", player.get("healing"),
			" throw=", player.get("throwing"), " dead=", not player.call("is_alive"))
	print("PROBE: DONE")
	get_tree().quit(0)


func _goto(path: String, label: String) -> void:
	print("PROBE: 进", label, " err=", get_tree().change_scene_to_file(path))
	await get_tree().process_frame
	await get_tree().process_frame
