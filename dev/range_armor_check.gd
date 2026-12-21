extends Node

## 训练场真实护甲/伤害/朝向回归检查：
## 1) 全部靶子正面朝 +Z（玩家射击线），正面命中点判前胸、背面判背；
## 2) 击倒方向是向后倒（朝 -Z），复位后满血满甲；
## 3) 用真实武器 try_fire() 射击真人甲靶：命中日志确有挡下/穿透/击倒，插板耐久随挡下消耗、血量随穿透下降、飘字出现；
## 4) 连续挡下会把插板打碎并飘碎裂字。
## 用法: godot --headless --path . res://dev/range_armor_check.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.training_range = true
	GameState.enemy_count_override = 0
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().create_timer(0.8).timeout

	var level = main.get_node_or_null("Level")
	var targets := get_tree().get_nodes_in_group("training_targets")
	if level == null or targets.is_empty():
		print("RANGEARMOR: FAIL no level/targets")
		get_tree().quit(1)
		return

	# ---- 1) 朝向：所有靶子（含移动/弹出/远距）正面朝 +Z ----
	var facing_ok := 0
	var probe_ok := 0
	for t in targets:
		if absf(angle_difference(t.rotation.y, PI)) < 0.01:
			facing_ok += 1
		var front: Vector3 = t.to_global(Vector3(0.0, 1.25, -0.2))
		var back: Vector3 = t.to_global(Vector3(0.0, 1.25, 0.2))
		var fp := Loadout.resolve_part(front, t)
		var bp := Loadout.resolve_part(back, t)
		if fp in ["chest", "abdomen"] and bp == "back":
			probe_ok += 1
	var stand = level.call("character_stand") if level.has_method("character_stand") else null
	var stand_facing := stand != null and absf(angle_difference(stand.rotation.y, PI)) < 0.01
	print("RANGEARMOR: targets=%d facing_pi=%d front_is_chest=%d stand_facing=%s" % [
		targets.size(), facing_ok, probe_ok, str(stand_facing)])
	if facing_ok != targets.size() or probe_ok != targets.size() or not stand_facing:
		print("RANGEARMOR: FAIL facing")
		get_tree().quit(1)
		return

	# ---- 2) 击倒方向与复位 ----
	var probe: Node3D = null
	for t in targets:
		if not bool(t.get_meta("popup", false)) and not bool(t.get_meta("moving", false)):
			probe = t
			break
	if probe == null:
		probe = targets[0]
	var hinge: Node3D = probe.get_child(1)
	var base_z: float = probe.global_position.z
	probe.call("take_range_hit", 1000.0, "torso", "chest", Vector3(0, 0, -1), "ammo_556_m855", false)
	await get_tree().create_timer(0.32).timeout
	var fall_x: float = hinge.rotation.x
	var head_z: float = hinge.to_global(Vector3(0.0, 1.4, 0.0)).z
	var fell_back := fall_x > 1.0 and head_z < base_z - 0.8
	await get_tree().create_timer(2.0).timeout
	var reset_ok: bool = absf(hinge.rotation.x) < 0.05 \
		and float(probe.get("health")) >= float(probe.get("max_health")) - 0.01
	var plo = probe.get_loadout()
	var chest_full: bool = plo.part_live("chest") and absf(slo_hp(plo, "chest") - plo.plate_max_hp()) < 0.01
	print("RANGEARMOR: fall_x=%.2f head_z=%.2f base_z=%.2f fell_back=%s reset=%s chest_full=%s" % [
		fall_x, head_z, base_z, str(fell_back), str(reset_ok), str(chest_full)])
	if not (fell_back and reset_ok and chest_full):
		print("RANGEARMOR: FAIL fall/reset")
		get_tree().quit(1)
		return

	# ---- 3) 真实武器开火：命中日志 / 耐久 / 血量 / 飘字 ----
	var player = main.get_node_or_null("Player")
	var weapon = player.get("weapon") if player != null else null
	var cam: Camera3D = player.get("camera") if player != null else null
	if weapon == null or cam == null:
		print("RANGEARMOR: FAIL no weapon/camera")
		get_tree().quit(1)
		return
	var slo = probe.get_loadout()
	print("RANGEARMOR: weapon=%s ammo_type=%s caliber=%s armor=%s/%s%s" % [
		str(weapon.get("def").id), str(weapon.get("ammo_type")),
		str(weapon.get("def").caliber_id), str(slo.get("carrier_id")),
		str(slo.get("plate_material")), str(slo.get("plate_level"))])
	# 站到靶前 6 米，正对靶心；每发前重置镜头，避免后坐力让后续子弹飘走。
	player.global_position = Vector3(probe.global_position.x, probe.global_position.y + 0.05, probe.global_position.z + 6.0)
	player.rotation.y = 0.0
	if weapon.has_method("set"):
		pass
	var aim_point: Vector3 = probe.global_position + Vector3(0.0, 1.28, 0.0)
	var seen_blocked := 0
	var seen_pen := 0
	var blocked_loss_ok := false
	var pen_damage_ok := false
	var float_seen := false
	var first_health := float(probe.get("health"))
	var chest_hp_before := slo_hp(slo, "chest")
	for shot in 40:
		# 补弹保证能继续打
		if int(weapon.get("ammo")) <= 0 and weapon.has_method("start_reload"):
			weapon.call("start_reload")
			await get_tree().create_timer(2.2).timeout
		player.global_position = Vector3(probe.global_position.x, probe.global_position.y + 0.05, probe.global_position.z + 6.0)
		player.rotation.y = 0.0
		cam.look_at(aim_point, Vector3.UP)
		await get_tree().physics_frame
		cam.look_at(aim_point, Vector3.UP)
		var prev_log: int = (probe.get("hit_log") as Array).size()
		var prev_health := float(probe.get("health"))
		var prev_chest := slo_hp(probe.get_loadout(), "chest")
		weapon.call("try_fire")
		await get_tree().create_timer(0.11).timeout
		var log: Array = probe.get("hit_log")
		if log.size() > prev_log:
			var entry := String(log[log.size() - 1])
			if not probe.call("active_float_texts").is_empty():
				float_seen = true
			if entry.begins_with("blocked:"):
				seen_blocked += 1
				var now_hp := slo_hp(probe.get_loadout(), "chest")
				if prev_chest > 0.01 and now_hp < prev_chest - 0.01:
					blocked_loss_ok = true
				if float(probe.get("health")) < prev_health - 0.01:
					print("RANGEARMOR: WARN blocked shot lowered health")
			else:
				seen_pen += 1
				if float(probe.get("health")) < prev_health - 0.01:
					pen_damage_ok = true
			print("RANGEARMOR: shot %d -> %s hp=%.1f chest_slot=%.1f" % [
				shot, entry, float(probe.get("health")), slo_hp(probe.get_loadout(), "chest")])
		if seen_blocked >= 1 and seen_pen >= 2 and blocked_loss_ok and pen_damage_ok:
			break
	print("RANGEARMOR: blocked=%d penetrated=%d blocked_loss=%s pen_damage=%s float=%s" % [
		seen_blocked, seen_pen, str(blocked_loss_ok), str(pen_damage_ok), str(float_seen)])
	if not (seen_blocked >= 1 and seen_pen >= 1 and blocked_loss_ok and pen_damage_ok and float_seen):
		print("RANGEARMOR: FAIL weapon damage/armor")
		get_tree().quit(1)
		return

	# ---- 4) 连续挡下打碎插板 ----
	await get_tree().create_timer(2.2).timeout
	var broken_announced := false
	for i in 8:
		probe.call("take_range_hit", 200.0, "chest", "chest", Vector3(0, 0, -1), "ammo_556_m855", true)
		for txt in probe.call("active_float_texts"):
			if String(txt).contains("碎裂"):
				broken_announced = true
		if broken_announced:
			break
	var plo2 = probe.get_loadout()
	var chest_dead: bool = not plo2.part_live("chest")
	print("RANGEARMOR: plate_broken=%s chest_live=%s float=%s" % [
		str(broken_announced), str(not chest_dead), str(probe.call("active_float_texts"))])
	if not (broken_announced and chest_dead):
		print("RANGEARMOR: FAIL plate break")
		get_tree().quit(1)
		return

	print("RANGEARMOR: 通过")
	get_tree().quit(0)


func slo_hp(lo, part: String) -> float:
	var index: int = int(lo.plate_parts.find(part))
	if index < 0:
		return -1.0
	return float(lo.plate_slot_hp(part, index))
