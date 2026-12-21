extends Node

## 训练场回归：确认训练场地图能建起来、真人形试炼靶可被打倒并自动复位，
## 且护甲减伤/部位判定与敌人同源（Loadout 旧字段路径）。
## 用法: godot --headless --path . res://dev/training_check.tscn
## 退出码 0 表示通过；任何断言失败以 1 退出。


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
	print("RANGE: level=%s targets=%d enemies=%d" % [
		level.get_script().resource_path if level != null else "null",
		targets.size(), 0 if main.squad == null else main.squad.enemies.size()])
	var ok: bool = level != null \
		and String(level.get_script().resource_path).ends_with("training_range_builder.gd") \
		and targets.size() == 24 \
		and (main.squad == null or main.squad.enemies.is_empty())
	if not ok:
		print("RANGE: FAIL build")
		get_tree().quit(1)
		return

	# 命中：靶面倒下，1.6 秒后自动复位。
	# 真实射击射线必须打到靶本体（脚本在 StaticBody3D 上，才能收到 take_damage）。
	var target: Node3D = targets[0]
	var ray_ok := false
	var player = main.get_node_or_null("Player")
	if player != null and player.camera != null:
		var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
		var query := PhysicsRayQueryParameters3D.create(
			player.camera.global_position,
			target.global_position + Vector3(0.0, 1.2, 0.0), 1 | 4)
		query.exclude = [player.get_rid()]
		var hit: Dictionary = space.intersect_ray(query)
		ray_ok = not hit.is_empty() and hit.get("collider") == target
	print("RANGE: ray_hit=%s" % str(ray_ok))

	# 脚本挂在 StaticBody3D 上，铰链是第二个子节点（第一个是碰撞形状）。
	var hinge: Node3D = target.get_child(1)
	target.take_damage(10.0)
	await get_tree().create_timer(0.4).timeout
	var down := absf(hinge.rotation.x) > 1.0
	await get_tree().create_timer(1.8).timeout
	var up := absf(hinge.rotation.x) < 0.05
	print("RANGE: down=%s up=%s" % [str(down), str(up)])
	if not (ray_ok and down and up):
		print("RANGE: FAIL target reset")
		get_tree().quit(1)
		return

	# ---- 试炼靶护甲/部位/复位断言（与敌人同源的 Loadout 旧字段路径）----
	var armor_ok := true
	var lo = target.get_loadout()
	# 默认配装：突击背心 + 复合 III 级插板（5 块）+ FAST 高切盔。
	armor_ok = armor_ok and lo.covers("chest") and lo.covers("abdomen") \
		and lo.covers("back") and lo.covers("head")
	armor_ok = armor_ok and not lo.covers("legs") and not lo.covers("arms")
	# 粗部位 torso 走新插板路径：默认 plate_material="composite"/plate_level=3，
	# 挡率 = Items.plate_block("composite",3) - m855穿甲0.15（0.70-0.15=0.55）。
	var chest_info: Dictionary = lo.level_for("torso")
	var chance := Loadout.block_chance(chest_info, "ammo_556_m855")
	var expect_chance := clampf(Items.plate_block("composite", 3) - 0.15, 0.0, 1.0)
	armor_ok = armor_ok and String(chest_info.get("kind", "")) == "plate" \
		and absf(chance - expect_chance) < 0.001 and chance > 0.0
	# 未覆盖部位（腿）挡率为 0。
	armor_ok = armor_ok and Loadout.block_chance(lo.level_for("legs"), "ammo_556_m855") <= 0.0
	# 头部走头盔路径：FAST block=0.45，减穿甲后仍 >0。
	var head_chance := Loadout.block_chance(lo.level_for("head"), "ammo_556_m855")
	armor_ok = armor_ok and head_chance > 0.0
	print("RANGE: armor covers/chance=%.3f ok=%s" % [chance, str(armor_ok)])
	if not armor_ok:
		print("RANGE: FAIL armor pipeline")
		get_tree().quit(1)
		return

	# 部位倍率镜像 enemy.gd：head 2.5 / legs 0.65 / arms 0.75 / torso 1.0。
	# 用 hit 信号是否发出来验证「amount<=0 不倒、>0 即倒」，再等复位。
	var head_hits := [0]
	var body_hits := [0]
	target.hit.connect(func(head: bool) -> void:
		if head:
			head_hits[0] += 1
		else:
			body_hits[0] += 1)
	# 护甲挡下（amount=0）不许倒、不发 hit。
	target.take_hit(0.0, "torso")
	await get_tree().create_timer(0.2).timeout
	var block_no_down: bool = absf(hinge.rotation.x) < 0.05 and body_hits[0] == 0
	# 头部命中：take_damage_at 按高度判头（>=1.47）。
	target.take_damage_at(10.0, target.global_position + Vector3(0.0, 1.6, 0.0))
	await get_tree().create_timer(0.3).timeout
	var head_down: bool = absf(hinge.rotation.x) > 1.0 and head_hits[0] == 1
	await get_tree().create_timer(1.9).timeout
	var head_up := absf(hinge.rotation.x) < 0.05
	# 躯干命中：take_hit 粗部位。
	target.take_hit(10.0, "torso")
	await get_tree().create_timer(0.3).timeout
	var torso_down: bool = absf(hinge.rotation.x) > 1.0 and body_hits[0] == 1
	await get_tree().create_timer(1.9).timeout
	var torso_up := absf(hinge.rotation.x) < 0.05
	print("RANGE: block_no_down=%s head=%s/%s torso=%s/%s" % [
		str(block_no_down), str(head_down), str(head_up), str(torso_down), str(torso_up)])
	if not (block_no_down and head_down and head_up and torso_down and torso_up):
		print("RANGE: FAIL part/reset")
		get_tree().quit(1)
		return

	# 头盔遮挡：全罩盔必须明显大于高切盔，且都不能为 0。
	var altyn := Items.helmet_occlusion("helmet_altyn")
	var fast := Items.helmet_occlusion("helmet_fast")
	print("RANGE: occlusion altyn=%.2f fast=%.2f" % [altyn, fast])
	if altyn < 0.15 or fast < 0.04 or altyn <= fast * 3.0:
		print("RANGE: FAIL helmet occlusion")
		get_tree().quit(1)
		return

	# 靶场挑战：直接调开始，确认弹出靶升起、爆头 2 分、结束时收起。
	var popups: Array = []
	for t in targets:
		if bool(t.get_meta("popup", false)):
			popups.append(t)
	level.call("_start_challenge")
	await get_tree().create_timer(0.5).timeout
	var first_popup: Node3D = popups[0] if not popups.is_empty() else null
	var popup_up: bool = first_popup != null and first_popup.visible \
		and absf(first_popup.position.y) < 0.05
	level.call("_on_target_hit", true, first_popup)
	level.call("_on_target_hit", false, first_popup)
	var score: int = int(level.get("_challenge_score"))
	level.call("_finish_challenge")
	await get_tree().create_timer(0.1).timeout
	var popup_home: bool = first_popup == null or not first_popup.visible
	print("RANGE: popups=%d up=%s score=%d stowed=%s" % [
		popups.size(), str(popup_up), score, str(popup_home)])
	if not (popups.size() == 6 and popup_up and score == 3 and popup_home):
		print("RANGE: FAIL challenge")
		get_tree().quit(1)
		return

	GameState.training_range = false
	print("RANGE: 通过")
	get_tree().quit(0)