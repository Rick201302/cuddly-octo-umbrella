extends Node

## 医疗起搏器 + 主菜单退出自检：
## 1) 起搏器进了可携带医疗表，部署台/购买页/局间换装都按 MEDICAL_IDS 遍历，自然能选；
## 2) 充能次数按"这一趟带没带"算：带 1 件 → 3 次，不带 → 0 次，倒地按 F 不再无脑可用；
## 3) 主菜单多了一行「退出游戏」。
## 用法: godot --headless --path . res://dev/medical_defib_probe.tscn

const DEFIB := "defibrillator"

var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.debug_unlock_everything()

	# ---- 表与库存 ----
	_check(GameState.MEDICAL_IDS.has(DEFIB), "MEDICAL_IDS 包含起搏器（共 %d 种）" % GameState.MEDICAL_IDS.size())
	_check(GameState.deployed_medical.has(DEFIB), "deployed_medical 有起搏器键")
	_check(GameState.medical_stack_max(DEFIB) == 1, "起搏器单次只能带 1 件（上限 %d）" % GameState.medical_stack_max(DEFIB))
	_check(GameState.medical_available(DEFIB), "解锁全部后起搏器可购买可携带")
	_check(GameState.medical_price_of(DEFIB) == 900, "单价读的是 Items 数据（¥%d）" % GameState.medical_price_of(DEFIB))

	# ---- 不带起搏器：0 次充能，倒地按 F 不弹小游戏 ----
	GameState.set_item_count(DEFIB, 0)
	var player: Node = load("res://scripts/player/player.gd").new()
	player.refresh_defib()
	_check(player.defib_charges == 0, "没带起搏器时充能 0（实际 %d）" % player.defib_charges)
	player.downed = true
	player.downed_life = 20.0
	player._try_self_revive()
	_check(player._defib_game == null, "没带起搏器时倒地按 F 不弹电击小游戏")

	# ---- 带 1 件：3 次充能，倒地按 F 能开 ----
	GameState.set_item_count(DEFIB, 1)
	player.refresh_defib()
	_check(player.defib_charges == 3, "带 1 件起搏器给 3 次电击（实际 %d）" % player.defib_charges)
	player._try_self_revive()
	_check(player._defib_game != null, "带起搏器时倒地按 F 弹出电击小游戏")
	player._close_defib_minigame()
	_check(player._defib_game == null, "关掉小游戏后可以再次尝试")

	# ---- 三次用完就不能再电 ----
	player.defib_charges = 0
	player._try_self_revive()
	_check(player._defib_game == null, "充能用完（0 次）时按 F 无效")
	player.defib_charges = 3
	player.defib_cooldown = 60.0
	player._try_self_revive()
	_check(player._defib_game == null, "冷却期间按 F 无效")
	player.defib_cooldown = 0.0
	player.free()

	# ---- 主菜单退出入口 ----
	var lobby: Node = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().process_frame
	await get_tree().process_frame
	var quit_btn := lobby.find_child("Entry_quit", true, false) as Button
	_check(quit_btn != null, "主菜单有一行「退出游戏」")
	if quit_btn != null:
		_check(quit_btn.is_visible_in_tree(), "退出游戏这一行在主页上可见")
		_check(quit_btn.pressed.get_connections().size() > 0, "退出游戏已接上点击处理")
		_check(quit_btn not in lobby._buttons, "退出游戏不随联机等待被禁用")
	lobby.queue_free()

	print("MEDDEFIB: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, what: String) -> void:
	if cond:
		print("MEDDEFIB: OK   %s" % what)
	else:
		_fails += 1
		push_error("MEDDEFIB: 失败 %s" % what)
