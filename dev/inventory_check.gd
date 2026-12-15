extends Node

## 物品栏回归：弹匣进网格、装弹走条（关背包继续）、中弹打断、
## 备用瞄具携带与局内换镜、弹夹丢弃与拾回、隐藏血量去饱和。
## 用法: godot --headless --path . res://dev/inventory_check.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	# 测试期间敌人会开火，必须开无敌，否则装填/换镜会被无关枪击打断而随机失败。
	GameState.test_invincible = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(1.5).timeout
	var player = main.get_node_or_null("Player")
	if player == null or player.weapon == null:
		get_tree().quit(1)
		return

	InventoryUI.open()
	await get_tree().process_frame
	var mag_cards := 0
	for card: Dictionary in InventoryUI._cards:
		if String(card.get("kind", "")) == "mag":
			mag_cards += 1
	print("INV: mag_cards=%d" % mag_cards)

	var mags: Array[Dictionary] = player.weapon.all_magazines()
	if mags.is_empty():
		print("INV: FAIL 没有弹匣")
		get_tree().quit(1)
		return
	var test_mag: Dictionary = mags[0]
	var test_ammo := String(test_mag.get("ammo_id", ""))

	# 1) 正常装填：读条期间 is_filling_mag()=true，结束后弹匣有子弹。
	test_mag["rounds"] = 0
	player.weapon.ammo = 0
	GameState.add_item(test_ammo, 30)
	InventoryUI._selected_mag = test_mag
	InventoryUI._selected_mag_uid = int(test_mag.get("uid", -1))
	InventoryUI._load_selected_mag()
	await get_tree().create_timer(0.2).timeout
	var started: bool = player.weapon.is_filling_mag()
	await get_tree().create_timer(4.5).timeout
	var filled := int(test_mag.get("rounds", 0))
	var finished: bool = not player.weapon.is_filling_mag()
	print("INV: started=%s filled=%d finished=%s" % [
		str(started), filled, str(finished)])

	# 2) 关背包不中断：开始装填后立刻关界面，进度应继续并装完。
	test_mag["rounds"] = 0
	player.weapon.ammo = 0
	GameState.add_item(test_ammo, 30)
	InventoryUI._load_selected_mag()
	await get_tree().create_timer(0.2).timeout
	InventoryUI.close()
	var closed_while_filling: bool = player.weapon.is_filling_mag()
	await get_tree().create_timer(4.5).timeout
	var filled_closed := int(test_mag.get("rounds", 0))
	var continued: bool = closed_while_filling \
		and not player.weapon.is_filling_mag() and filled_closed > 0
	print("INV: closed_continue=%s rounds=%d" % [
		str(continued), filled_closed])

	# 3) 中弹打断：重新清空后开始装填，扣血应立即中断。
	test_mag["rounds"] = 0
	player.weapon.ammo = 0
	GameState.add_item(test_ammo, 30)
	InventoryUI._load_selected_mag()
	await get_tree().create_timer(0.2).timeout
	_hurt(player, 1.0)
	await get_tree().create_timer(0.3).timeout
	var interrupted: bool = not player.weapon.is_filling_mag()
	var rounds_after := int(test_mag.get("rounds", 0))
	print("INV: interrupted=%s rounds=%d" % [str(interrupted), rounds_after])

	# 4) 备用瞄具：携带后出现在网格，点选开始换镜，走完装到枪上。
	# 军械库：付费瞄具要先买断才能带进背包；本探针只测换镜流程，直接记账。
	for optic_id in ["scope4x", "reddot_micro"]:
		if not GameState.equipped_attachments.has(optic_id):
			GameState.equipped_attachments.append(optic_id)
	GameState.carry_optic("scope4x")
	GameState.carry_optic("reddot_micro")
	InventoryUI.open()
	await get_tree().process_frame
	var optic_cards := 0
	for card: Dictionary in InventoryUI._cards:
		if String(card.get("kind", "")) == "optic":
			optic_cards += 1
	InventoryUI.close()
	var swap_error: String = player.weapon.begin_optic_swap("scope4x")
	await get_tree().create_timer(0.2).timeout
	var swapping: bool = player.weapon.is_swapping_optic()
	await get_tree().create_timer(4.2).timeout
	var mounted_ok: bool = GameState.get_attachment(player.weapon.def.id, "optic") == "scope4x"
	print("INV: optic_cards=%d swap_error='%s' swapping=%s mounted=%s" % [
		optic_cards, swap_error, str(swapping), str(mounted_ok)])

	# 5) 换镜被打断：装填/更换途中中弹，枪上的镜保持不变。
	var old_optic: String = GameState.get_attachment(player.weapon.def.id, "optic")
	var interrupt_target := "reddot_micro"
	if not GameState.carried_optics.has(interrupt_target):
		interrupt_target = "scope4x" if old_optic != "scope4x" else "reddot_micro"
	var second_error: String = player.weapon.begin_optic_swap(interrupt_target)
	await get_tree().create_timer(0.2).timeout
	var second_swapping: bool = second_error == "" \
		and player.weapon.is_swapping_optic()
	_hurt(player, 1.0)
	await get_tree().create_timer(0.3).timeout
	var swap_interrupted: bool = second_swapping \
		and not player.weapon.is_swapping_optic() \
		and GameState.get_attachment(player.weapon.def.id, "optic") == old_optic
	print("INV: swap_interrupt=%s started=%s error='%s'" % [
		str(swap_interrupted), str(second_swapping), second_error])

	# 6) 弹夹可以丢出并原样拾回（余弹保留）。
	var spare: Dictionary = {}
	for mag: Dictionary in player.weapon.all_magazines():
		if not bool(mag.get("loaded", false)):
			spare = mag
			break
	var mag_drop_ok := false
	if not spare.is_empty():
		var keep_rounds := int(spare.get("rounds", 0))
		var dropped: Dictionary = player.weapon.drop_magazine(int(spare.get("uid", -1)))
		var added: bool = player.weapon.add_magazine(dropped)
		mag_drop_ok = not dropped.is_empty() and added \
			and int(dropped.get("rounds", -1)) == keep_rounds
	print("INV: mag_drop_roundtrip=%s" % str(mag_drop_ok))

	# 7) 已装填的那只弹夹不能丢：drop_magazine 必须返回空字典。
	var loaded_mag: Dictionary = player.weapon.mags[player.weapon.loaded_mag_index]
	var loaded_drop: Dictionary = player.weapon.drop_magazine(
		int(loaded_mag.get("uid", -1)))
	var loaded_guard: bool = loaded_drop.is_empty()
	print("INV: loaded_mag_guard=%s" % str(loaded_guard))

	# 8) 真实换匣后下标同步：_finish_reload 换到备用匣，丢夹保护必须跟着新下标走。
	player.weapon.ammo = 0
	player.weapon._finish_reload()
	var synced_index: bool = player.weapon.loaded_mag_index \
		== int(player.weapon._loaded_mag_per_weapon[player.weapon.index])
	var actual_loaded: Dictionary = player.weapon.mags[player.weapon.loaded_mag_index]
	var reloaded_drop_guard: bool = player.weapon.drop_magazine(
		int(actual_loaded.get("uid", -1))).is_empty()
	print("INV: reload_drop_guard=%s synced=%s" % [
		str(reloaded_drop_guard), str(synced_index)])

	# 9) 隐藏血量：低血量时去饱和强度明显大于满血。
	var hud = main.get_node_or_null("HUD")
	var high_amount := 0.0
	var low_amount := 0.0
	if hud != null and hud._desat_material != null:
		player.blood = player.MAX_BLOOD
		await get_tree().process_frame
		await get_tree().process_frame
		high_amount = float(hud._desat_material.get_shader_parameter("amount"))
		player.blood = player.MAX_BLOOD * 0.1
		await get_tree().process_frame
		await get_tree().process_frame
		low_amount = float(hud._desat_material.get_shader_parameter("amount"))
	print("INV: desat high=%.2f low=%.2f" % [high_amount, low_amount])

	# 10) 原厂瞄具回退：没写进配件槽的枪也要能识别“枪上现在是什么镜”。
	# f8e461c 起出厂一律机瞄，akm/ak74 默认 iron_ak。
	var base_optic_ok: bool = GameState.effective_optic("akm") == "iron_ak" \
		and GameState.effective_optic("ak74") == "iron_ak"
	print("INV: base_optic=%s" % str(base_optic_ok))

	# 11) 光学设备互斥：只能佩戴一种夜视或热成像。
	GameState.owned_devices["nvg_mono"] = true
	GameState.owned_devices["thermal"] = true
	var select_ok: bool = GameState.set_equipped_device("nvg_mono") \
		and GameState.owned_nvg_modes() == ["nvg_mono"] \
		and not GameState.has_thermal()
	GameState.set_equipped_device("thermal")
	select_ok = select_ok and GameState.owned_nvg_modes().is_empty() \
		and GameState.has_thermal()
	GameState.equipped_device = ""
	print("INV: device_exclusive=%s" % str(select_ok))

	var ok: bool = mag_cards > 0 and started and finished and filled > 0 \
		and continued and interrupted and rounds_after == 0 \
		and optic_cards > 0 and swap_error == "" and swapping and mounted_ok \
		and swap_interrupted and second_swapping \
		and mag_drop_ok and loaded_guard and reloaded_drop_guard and synced_index \
		and base_optic_ok and low_amount > 0.5 and select_ok
	player.blood = player.MAX_BLOOD
	print("INV: %s" % ("通过" if ok else "失败"))
	get_tree().quit(0 if ok else 1)


## 临时关掉测试无敌，让“中弹打断”能真正触发一次扣血。
func _hurt(player: Player, amount: float) -> void:
	var was: bool = GameState.test_invincible
	GameState.test_invincible = false
	player.take_damage(amount)
	GameState.test_invincible = was
