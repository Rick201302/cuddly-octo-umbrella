extends Node

## 一次性自检：满三把枪时捡枪只替换"手持"槽，且被换下的枪掉回地上。
## 用法: godot --headless --path . res://dev/weapon_swap_check.tscn

var _failures := 0

func _check(label: String, ok: bool) -> void:
	if ok:
		print("SWAP: %s OK" % label)
	else:
		_failures += 1
		push_error("SWAP: %s 失败" % label)


func _dropped_ids() -> Array[String]:
	var out: Array[String] = []
	for node in get_tree().get_nodes_in_group("dropped_item"):
		out.append(String(node.get("item_id")))
	return out


func _ready() -> void:
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().process_frame
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	get_tree().paused = false
	await get_tree().process_frame
	var player = main.get_node_or_null("Player")
	if player == null:
		print("SWAP: 没有玩家节点")
		get_tree().quit(1)
		return
	var start_ids: Array[String] = ["ar15", "akm", "pistol"]
	player.equip_weapons(start_ids)
	player.weapon.switch_to(0)
	await get_tree().create_timer(1.0).timeout
	print("SWAP: 手持槽=%d" % int(player.weapon.index))
	_check("初始三把", player.loadout_ids.size() == 3)

	# 1) 手持大枪时捡第 4 把大枪：只换槽 0，旧枪掉地上。
	var replaced: bool = player.pick_up_weapon("ak74")
	for _i in 3:
		await get_tree().process_frame
	_check("手持大枪可换", replaced)
	_check("槽位数不变", player.loadout_ids.size() == 3)
	_check("换的是手持槽", String(player.loadout_ids[0]) == "ak74")
	print("SWAP: 地上物品=%s 玩家父节点=%s" % [str(_dropped_ids()), str(player.get_parent())])
	_check("旧枪掉在地上", "ar15" in _dropped_ids())
	_check("没顶掉别的槽", String(player.loadout_ids[1]) == "akm" and String(player.loadout_ids[2]) == "pistol")

	# 2) 手持手枪时捡大枪：拒绝，槽位与原枪都不动。
	player.weapon.switch_to(2)
	await get_tree().create_timer(1.0).timeout
	print("SWAP: 手持槽=%d" % int(player.weapon.index))
	var before: Array[String] = []
	for raw in player.loadout_ids:
		before.append(String(raw))
	var refused: bool = player.pick_up_weapon("svd")
	for _i in 3:
		await get_tree().process_frame
	_check("手持手枪拒绝大枪", not refused)
	var same := true
	for i in before.size():
		if String(player.loadout_ids[i]) != before[i]:
			same = false
	_check("拒绝后槽位不变", same and player.loadout_ids.size() == 3)

	# 3) 捡手枪替换手枪槽，旧手枪掉地上。
	var swapped: bool = player.pick_up_weapon("glock17")
	for _i in 3:
		await get_tree().process_frame
	_check("手枪替换手枪槽", swapped and String(player.loadout_ids[2]) == "glock17")
	_check("旧手枪掉在地上", "pistol" in _dropped_ids())

	print("SWAP: 失败=%d" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)
