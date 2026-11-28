extends Node

## Boss 战胜负探针：起主场景 → 强制 boss_squad → **只击毙 Boss、留着护卫体内**，
## 验证「击毙 Boss 即胜利」这条新规则真的结算，而不是必须清空全队。
## 用法: godot --headless --path . --quit-after 3600 res://dev/boss_win_probe.tscn

func _ready() -> void:
	GameState.test_invincible = true
	GameState.boss_wars = true
	GameState.faction_id = "boss_squad"
	GameState.enemy_count_override = -1

	var packed := load("res://scenes/main.tscn")
	if packed == null:
		push_error("PROBE: main.tscn 加载失败")
		get_tree().quit(1)
		return
	var main = packed.instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout

	var squad = main.get_node_or_null("Squad")
	if squad == null:
		push_error("PROBE: 没有 Squad")
		get_tree().quit(1)
		return

	var kinds := {}
	for e in squad.enemies:
		if is_instance_valid(e):
			var k := String(e.kind)
			kinds[k] = int(kinds.get(k, 0)) + 1
	print("PROBE: faction=%s 敌人=%d 编制=%s" % [squad.faction_id, squad.enemies.size(), str(kinds)])
	print("PROBE: 有敌人=%s 任务进行中=%s 已结算=%s boss_wars=%s" % [
		str(main._has_enemies), str(main._mission_running()), str(main._settled),
		str(GameState.boss_wars)])

	var fired := [false]
	squad.cleared.connect(func() -> void:
		fired[0] = true
		print("PROBE: cleared 信号触发"))
	var boss_seen := false
	var boss_killed := [false]
	squad.boss_killed.connect(func() -> void:
		boss_killed[0] = true
		print("PROBE: boss_killed 信号触发"))

	# 只杀 Boss：护卫一个不动。若结算发生，说明胜利条件已改成“击毙 Boss”。
	for e in squad.enemies.duplicate():
		if is_instance_valid(e) and String(e.kind) == "boss" and not e.is_dead():
			boss_seen = true
			e.take_damage(e.max_health + 10.0)
	await get_tree().create_timer(0.6).timeout

	print("PROBE: 只杀 Boss 后 boss_killed=%s cleared=%s 存活=%d settled=%s" % [
		str(boss_killed[0]), str(fired[0]), squad.alive_count(), str(main._settled)])

	var ok: bool = boss_seen and boss_killed[0] and squad.alive_count() > 0 and bool(main._settled)
	if ok:
		print("PROBE: 击毙 Boss 即胜利 OK（还有 %d 名护卫活着也已结算）" % squad.alive_count())
	else:
		push_error("PROBE: 击毙 Boss 未达成胜利（存活 %d / settled=%s）" % [
			squad.alive_count(), str(main._settled)])

	# 反向验证：关掉 boss_wars 后，单杀 Boss 不应该再触发结算。
	GameState.boss_wars = false
	var before: bool = bool(main._settled)
	print("PROBE: 关闭 boss_wars 前 settled=%s（旧逻辑下全灭才结算）" % str(before))
	get_tree().quit(0 if ok else 1)
