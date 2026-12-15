extends Node

## 生涯训练操控教学：每一步做到才换下一步，不按秒数硬弹。
## 只读 Input 与玩家状态，不改游戏规则；玩家提前做了后面的事也算数。

## 当前这步的横幅每隔几秒重弹一次，避免玩家低头看键盘时错过。
const STEP_REFRESH := 6.0

var hud: Node = null
var player: Player = null
var _steps: Array[Dictionary] = []
var _index := 0
var _refresh := 0.0
var _done := false
var _start_pos := Vector3.ZERO
var _start_loot := 0
var _start_deploy := 0


func setup(hud_ref: Node, player_ref: Player, slot: int) -> void:
	hud = hud_ref
	player = player_ref
	_index = 0
	_refresh = 0.0
	_done = false
	if player != null:
		_start_pos = player.global_position
	_start_loot = GameState.item_count("bandage")
	_start_deploy = GameState.career_stat_int("deployables")
	_steps = _steps_for(slot)
	if _steps.is_empty():
		_done = true
		queue_free()
		return
	_announce()


## 按合同号给步骤：第 1 张教操控，第 2 张教拾取，第 3 张教建造。
## 第 4 张不再重复，直接打靶。
func _steps_for(slot: int) -> Array[Dictionary]:
	match slot:
		1:
			return [
				{"id": "move", "text": "移动：W / A / S / D　　视角：鼠标"},
				{"id": "sprint", "text": "冲刺：按住 Shift　　蹲下：C"},
				{"id": "aim", "text": "瞄准：按住鼠标右键"},
				{"id": "fire", "text": "开火：鼠标左键打靶"},
				{"id": "reload", "text": "换弹：R"},
				{"id": "ui", "text": "背包：Tab　　医疗：H　　手电：L　　互动：F"},
			]
		2:
			return [
				{"id": "loot", "text": "拾取：走到物资箱旁按 F"},
				{"id": "extract", "text": "撤离：走进撤离区，停留 10 秒"},
			]
		3:
			return [
				{"id": "build", "text": "建造：按 Z 打开部署面板"},
				{"id": "place", "text": "放置：瞄准地面，按住左键放下三卷铁丝网"},
				{"id": "extract", "text": "撤离：走进撤离区，停留 10 秒"},
			]
	return []


func _process(delta: float) -> void:
	if _done:
		return
	if player == null or not is_instance_valid(player):
		queue_free()
		return
	# 玩家可能先做了后面的事：每帧从当前步往后找第一条已完成的，直接跳过。
	while _index < _steps.size():
		if _step_done(String(_steps[_index].get("id", ""))):
			_index += 1
			_refresh = 0.0
			continue
		break
	if _index >= _steps.size():
		_finish()
		return
	_refresh += delta
	if _refresh >= STEP_REFRESH:
		_refresh = 0.0
		_announce()


func _step_done(step_id: String) -> bool:
	match step_id:
		"move":
			return player.global_position.distance_to(_start_pos) > 2.5 or _move_input()
		"sprint":
			return Input.is_action_pressed("sprint")
		"aim":
			return player.weapon != null and player.weapon.is_aiming()
		"fire":
			return Input.is_action_just_pressed("fire")
		"reload":
			return Input.is_action_just_pressed("reload")
		"ui":
			return Input.is_action_just_pressed("inventory") 				or Input.is_action_just_pressed("medical_menu") 				or Input.is_action_just_pressed("toggle_light") 				or Input.is_action_just_pressed("interact")
		"loot":
			return GameState.item_count("bandage") > _start_loot
		"build":
			return Input.is_action_just_pressed("build_mode")
		"place":
			return GameState.career_stat_int("deployables") - _start_deploy >= 1
		"extract":
			# 撤离由任务导演判定，教学这边只留提示，不抢流程。
			return false
	return true


func _move_input() -> bool:
	return Input.is_action_pressed("move_forward") or Input.is_action_pressed("move_back") 		or Input.is_action_pressed("move_left") or Input.is_action_pressed("move_right")


func _announce() -> void:
	if _done or hud == null or not is_instance_valid(hud):
		return
	var text := String(_steps[_index].get("text", ""))
	if text != "" and hud.has_method("show_banner"):
		hud.show_banner(text, 5.0)


func _finish() -> void:
	_done = true
	queue_free()
