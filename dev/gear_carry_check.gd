extends Node

## 道具/部署物"带不带 → 负重 → 入包 → 丢出 → 拾取"的无头自检。
## 用法: godot --headless --path . res://dev/gear_carry_check.tscn
##
## 只检查可以由数据直接判定的事实（不依赖画面）：
## 携带开关、负重汇总、六件模型、掉落物的拾取上限与替换、空手不能举盾。

const DroppedItemScript := preload("res://scripts/items/dropped_item.gd")

const EQUIPMENT_IDS := ["ballistic_shield", "bolt_cutter", "laser_rangefinder"]
const DEPLOYABLE_IDS := ["ap_mine", "wire_obstacle", "security_camera"]

var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	_unlock_everything()
	var player := Node.new()
	player.name = "CarryCheckPlayer"
	player.add_to_group("player")
	add_child(player)
	_check_carry_switch()
	_check_weight()
	_check_world_model()
	_check_drop_pickup()
	_check_equip_requires_count()
	print("GEAR_CARRY: 失败=%d" % _fails)
	get_tree().quit(0 if _fails == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if ok:
		print("GEAR_CARRY: 通过 %s" % label)
		return
	_fails += 1
	printerr("GEAR_CARRY: 失败 %s" % label)


# ================================================================ 准备

func _unlock_everything() -> void:
	for node_id: String in ["eq_cutter", "eq_rangefinder", "eq_shield",
			"dep_mine", "dep_wire", "dep_camera"]:
		if not GameState.profile.unlocked.has(node_id):
			GameState.profile.unlocked.append(node_id)
	for gear_id: String in EQUIPMENT_IDS + DEPLOYABLE_IDS:
		if not GameState.owned_gear.has(gear_id):
			GameState.owned_gear.append(gear_id)


# ================================================================ 携带开关

func _check_carry_switch() -> void:
	# 默认一件部署物都不带：列表空 → 全是 0 件。
	GameState.carried_deployables.clear()
	GameState.carry_deployables = false
	GameState.equipped_equipment = "ballistic_shield"
	GameState.equipped_deployable = ""
	GameState.sync_carried_gear()
	_check("默认不带：地雷 0 件", GameState.item_count("ap_mine") == 0)
	_check("默认不带：铁丝网 0 件", GameState.item_count("wire_obstacle") == 0)
	_check("默认不带：摄像头 0 件", GameState.item_count("security_camera") == 0)
	_check("默认携带：盾牌 1 件", GameState.item_count("ballistic_shield") == 1)
	_check("默认携带：断线钳 0 件", GameState.item_count("bolt_cutter") == 0)

	# 逐类点选：点地雷只带地雷，铁丝网/摄像头仍是 0。
	GameState.toggle_carried_deployable("ap_mine")
	_check("点选地雷：地雷 1 件", GameState.item_count("ap_mine") == 1)
	_check("点选地雷：铁丝网仍 0 件", GameState.item_count("wire_obstacle") == 0)
	_check("点选地雷：默认部署物是地雷", GameState.equipped_deployable == "ap_mine")

	# 部署物每局只带一种：点铁丝网 = 替换掉地雷。
	GameState.toggle_carried_deployable("wire_obstacle")
	_check("替换成铁丝网：铁丝网 3 件", GameState.item_count("wire_obstacle") == 3)
	_check("替换成铁丝网：地雷清零", GameState.item_count("ap_mine") == 0)
	_check("替换成铁丝网：只带一类", GameState.carried_deployables.size() == 1)
	_check("替换成铁丝网：默认部署物跟着换", GameState.equipped_deployable == "wire_obstacle")

	# 再点同一件 = 取消携带。
	GameState.toggle_carried_deployable("wire_obstacle")
	_check("再点铁丝网：铁丝网 0 件", GameState.item_count("wire_obstacle") == 0)
	_check("再点铁丝网：完全没有部署物", GameState.carried_deployables.is_empty())

	# "不带部署物"= 清空列表。
	GameState.carried_deployables.clear()
	GameState.carry_deployables = false
	GameState.equipped_deployable = ""
	GameState.sync_carried_gear()
	_check("不带部署物：地雷清零", GameState.item_count("ap_mine") == 0)
	_check("不带部署物：铁丝网清零", GameState.item_count("wire_obstacle") == 0)
	_check("不带部署物：摄像头清零", GameState.item_count("security_camera") == 0)
	# 手持道具是另一个开关，不该被"不带部署物"牵连。
	_check("不带部署物时道具仍带着", GameState.item_count("ballistic_shield") == 1)


# ================================================================ 负重

func _check_weight() -> void:
	var light := GearDefs.weight("security_camera")
	GameState.set_item_count("security_camera", 0)
	GameState.set_item_count("wire_obstacle", 0)
	GameState.set_item_count("ap_mine", 0)
	var before := GameState.gear_carry_weight()
	GameState.set_item_count("wire_obstacle", 3)
	var after := GameState.gear_carry_weight()
	var expect := GearDefs.weight("wire_obstacle") * 3.0
	_check("负重按件数累加 (%.2f → %.2f)" % [before, after], is_equal_approx(after - before, expect))
	GameState.set_item_count("wire_obstacle", 0)
	_check("丢掉后负重回落", is_equal_approx(GameState.gear_carry_weight(), before))


# ================================================================ 世界模型（备用，丢出已改纸箱）

func _check_world_model() -> void:
	var registered := DeployField.objects().size()
	var ids: Array = EQUIPMENT_IDS + DEPLOYABLE_IDS
	for item_id: String in ids:
		var model := GearWorldModel.build(item_id)
		var ok := model != null and model.get_child_count() > 0
		_check("备用世界模型 %s" % item_id, ok)
		if model != null:
			model.free()
	_check("造模型不会往部署场注册",
		DeployField.objects().size() == registered)


# ================================================================ 丢出/拾取

func _check_drop_pickup() -> void:
	# 部署物到上限时捡不起来，箱子留在原地。
	GameState.set_item_count("wire_obstacle", 3)
	var full: Node = DroppedItemScript.new()
	add_child(full)
	full.call("setup", "wire_obstacle", "便携铁丝网", 1)
	var full_ok: bool = full.call("pick_up")
	_check("铁丝网满 3 件时捡不起来", not full_ok)
	_check("捡不起来时不凭空加件数", GameState.item_count("wire_obstacle") == 3)
	if is_instance_valid(full):
		full.queue_free()

	# 没带满时可以捡，且不会超过每种上限。
	GameState.set_item_count("wire_obstacle", 0)
	var one: Node = DroppedItemScript.new()
	add_child(one)
	one.call("setup", "wire_obstacle", "便携铁丝网", 1)
	var one_ok: bool = one.call("pick_up")
	_check("铁丝网没带满时能捡", one_ok)
	_check("捡起后数量 = 1", GameState.item_count("wire_obstacle") == 1)

	# 手持道具互斥：捡断线钳会把盾牌顶掉。
	GameState.equipped_equipment = "ballistic_shield"
	GameState.set_item_count("ballistic_shield", 1)
	GameState.set_item_count("bolt_cutter", 0)
	var cutter: Node = DroppedItemScript.new()
	add_child(cutter)
	cutter.call("setup", "bolt_cutter", "断线钳", 1)
	_check("捡断线钳成功", cutter.call("pick_up"))
	_check("装备槽换成断线钳", GameState.equipped_equipment == "bolt_cutter")
	_check("盾牌被顶掉清零", GameState.item_count("ballistic_shield") == 0)
	_check("断线钳 1 件", GameState.item_count("bolt_cutter") == 1)

	# 丢出来的是纸箱：道具/部署物都不该再摆自己的世界模型，只有箱子 + 名字标签。
	for dropped_id: String in ["ballistic_shield", "ap_mine"]:
		var crate: Node = DroppedItemScript.new()
		add_child(crate)
		crate.call("setup", dropped_id, dropped_id, 1)
		var has_gear_model := crate.get_node_or_null("GearModel") != null
		var meshes := 0
		for child in crate.get_children():
			if child is MeshInstance3D:
				meshes += 1
		_check("%s 丢出用纸箱" % dropped_id, not has_gear_model and meshes >= 1)
		crate.queue_free()


# ================================================================ 空手不能举盾

func _check_equip_requires_count() -> void:
	var controller: EquipmentController = EquipmentController.new()
	add_child(controller)
	GameState.set_item_count("bolt_cutter", 0)
	_check("背包里没有时拿不了", not controller.equip("bolt_cutter"))
	GameState.set_item_count("bolt_cutter", 1)
	_check("背包里有就能拿", controller.equip("bolt_cutter"))
	_check("拿起来后 current_id 正确", controller.current_id == "bolt_cutter")
	GameState.set_item_count("bolt_cutter", 0)
	_check("清空后 owned_ids 为空", controller.owned_ids().is_empty())
	controller.free()
