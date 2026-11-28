extends Node3D

## 倒地状态机探针：不联网、不建关卡，直接拿一个 Player 实例，
## 验证「倒地不因血少而死」「补枪掉的是倒地血量」「三十秒/流干才死」「救起后回到正常」。

var player: Player


func _ready() -> void:
	GameState.skip_save_load = true
	player = Player.new()
	player.name = "DownedTestPlayer"
	add_child(player)
	await get_tree().process_frame
	await get_tree().process_frame

	# 重伤状态：血量低于 90，血容量掉到 30% 以下。
	player.health = 60.0
	player.blood = 1400.0
	player._enter_downed()
	print("DOWNED: 倒地=%s 血量=%d 倒地血量=%.1f 剩余=%.1f" % [
		player.downed, int(player.health), player.downed_hp, player.downed_life])

	# 倒计时和倒地血量都要走。
	await get_tree().create_timer(2.5).timeout
	print("DOWNED: 2.5 秒后 倒地血量=%.1f 剩余=%.1f 还活着=%s" % [
		player.downed_hp, player.downed_life, player.is_alive()])

	# 补枪：只掉倒地血量，不动 HP / 血容量。
	var hp_before := player.health
	var blood_before := player.blood
	var down_before := player.downed_hp
	player.take_damage(25.0, true)
	print("DOWNED: 补 25 伤害 倒地血量 %.1f -> %.1f 血量 %d -> %d 血容量 %.0f -> %.0f" % [
		down_before, player.downed_hp, int(hp_before), int(player.health),
		blood_before, player.blood])

	# 救起。
	player.revive_from_downed(40.0)
	print("DOWNED: 救起后 倒地=%s 血量=%d 血容量=%.0f" % [
		player.downed, int(player.health), player.blood])

	# 再倒一次，直接打空倒地血量，必须死。
	player.health = 50.0
	player._enter_downed()
	player.take_damage(200.0, true)
	print("DOWNED: 打空倒地血量后 还活着=%s 倒地=%s" % [player.is_alive(), player.downed])

	# 起搏器自救：只有 PVP / 死亡竞赛能开，成功后扣次数并进六十秒冷却。
	player.revive_at(Vector3.ZERO)
	# 单人死斗看 GameState.session_mode；Net.game_mode 只在联机时生效。
	Net.game_mode = "deathmatch"
	GameState.session_mode = "deathmatch"
	player.health = 50.0
	player._enter_downed()
	player._try_self_revive()
	print("DEFIB: 小游戏已开=%s 次数=%d 冷却=%.0f" % [
		player._defib_game != null, player.defib_charges, player.defib_cooldown])
	player._on_defib_success()
	print("DEFIB: 救起后 倒地=%s 次数=%d 冷却=%.0f 血量=%d" % [
		player.downed, player.defib_charges, player.defib_cooldown, int(player.health)])
	# PVE 里同一次倒地不该能开。
	Net.game_mode = "coop"
	GameState.session_mode = "coop"
	player.health = 50.0
	player._enter_downed()
	player._try_self_revive()
	print("DEFIB: PVE 下能开=%s（应为 false）" % (player._defib_game != null))

	# 倒地姿态：眼睛贴地（0.18 米）、几乎不侧翻、身体扑平、枪收起。
	Net.game_mode = "coop"
	player.revive_at(Vector3.ZERO)
	player.health = 60.0
	player.blood = 1400.0
	player._enter_downed()
	await get_tree().create_timer(0.8).timeout
	print("POSE: 倒地中 眼高=%.2f（应≈0.18） 侧倾=%.2f（应≈0.12） 身体俯角=%.2f（应≈-1.57） 身体前移=%.2f（应≈1.55） 枪可见=%s（应 false）" % [
		player.head.position.y, player.head.rotation.z, player.body.rotation.x,
		player.body.position.z, player.weapon.visible])

	# 起身：眼睛回到站立高度、身体立正、枪重新出现。
	player.revive_from_downed(40.0)
	await get_tree().create_timer(0.2).timeout
	print("POSE: 起身后 眼高=%.2f（应≈1.60） 身体俯角=%.2f（应 0） 身体前移=%.2f（应 0） 枪可见=%s（应 true）" % [
		player.head.position.y, player.body.rotation.x,
		player.body.position.z, player.weapon.visible])

	get_tree().quit(0)
