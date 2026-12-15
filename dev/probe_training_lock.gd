extends Node

## 复现「基地里禁止开火泄漏到训练场」：先进一次 base_room，再按大厅训练场的方式起一局，
## 然后报告玩家的开火相关状态。无头可跑。
##   godot --headless --path . res://dev/probe_training_lock.tscn

const BaseRoomScene := "res://scenes/base_room.tscn"
const MainScene := "res://scenes/main.tscn"

var _main: Node


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)

	print("PROBE: 先进基地")
	var room: Node = load(BaseRoomScene).instantiate()
	add_child(room)
	await get_tree().create_timer(1.6).timeout
	room.free()
	await get_tree().process_frame
	print("PROBE: 离开基地，training_range=", GameState.training_range)

	# 等同于大厅「训练场」按钮
	GameState.training_range = true
	GameState.session_mode = "coop"
	GameState.map_id = "ruined"
	_main = load(MainScene).instantiate()
	add_child(_main)

	var player: Node = null
	for i in 300:
		await get_tree().create_timer(0.2).timeout
		player = _main.get_node_or_null("Player")
		if player != null:
			break
	if player == null:
		print("PROBE: 训练场没有玩家，失败")
		get_tree().quit(1)
		return

	await get_tree().create_timer(2.5).timeout
	var weapon: Node = player.get("weapon")
	print("PROBE: training_range=", GameState.training_range)
	print("PROBE: weapons_locked=", player.get("weapons_locked"))
	print("PROBE: mouse_mode=", Input.mouse_mode)
	print("PROBE: weapon=", weapon)
	if weapon != null:
		print("PROBE: weapon.visible=", (weapon as Node3D).visible)
		print("PROBE: ammo=", weapon.get("ammo"), " mag=", weapon.get("magazine"))
		print("PROBE: retracted=", weapon.get("_retracted"))
	var equipment: Node = player.get("equipment")
	print("PROBE: equipment=", equipment, " holding=", equipment.call("is_holding") if equipment != null else "n/a")
	print("PROBE: healing=", player.get("healing"), " throwing=", player.get("throwing"))
	print("PROBE: DONE")
	get_tree().quit(0)
