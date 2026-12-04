extends Node

## 军械库门禁回归探针（headless）：
## 1) 训练场必须自动拥有全部配件 / 光学设备 / 支援标记弹，不需要再点购买；
## 2) 关掉训练场后拥有状态必须退回原值（不能把靶场里的免费解锁带进正式存档）。

var _fail := 0


func _ready() -> void:
	var optic_before := GameState.owned_attachment("scope6x")
	var device_before := GameState.device_owned("thermal")
	var support_before := GameState.support_owned("marker_heli")
	var weapon_before := GameState.weapon_owned("weapon_m110")

	GameState.training_range = true
	_expect(GameState.armory_active(), "训练场 armory_active 应为真")
	_expect(GameState.owned_attachment("scope6x"), "训练场应自动拥有瞄具")
	_expect(GameState.owned_attachment("scope4x"), "训练场应自动拥有 4 倍镜")
	_expect(GameState.device_owned("thermal"), "训练场应自动拥有热成像设备")
	_expect(GameState.support_owned("marker_heli"), "训练场应自动拥有直升机标记弹")
	_expect(GameState.weapon_owned("weapon_m110"), "训练场应自动拥有全部武器")
	_expect(GameState.gear_owned("helmet_altyn"), "训练场应自动拥有全部装具")

	GameState.training_range = false
	_expect(GameState.owned_attachment("scope6x") == optic_before, "关掉训练场后瞄具拥有状态要还原")
	_expect(GameState.device_owned("thermal") == device_before, "关掉训练场后设备拥有状态要还原")
	_expect(GameState.support_owned("marker_heli") == support_before, "关掉训练场后支援拥有状态要还原")
	_expect(GameState.weapon_owned("weapon_m110") == weapon_before, "关掉训练场后武器拥有状态要还原")

	# 存档槽：save/load 默认写当前活动槽，不再写死 1 号。
	var slot_before := SaveSystem.current_slot
	SaveSystem.current_slot = 2
	_expect(SaveSystem.current_slot == 2, "current_slot 应能指向 2 号槽")
	SaveSystem.current_slot = slot_before

	print("ARMORY: 完成，异常=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _expect(condition: bool, message: String) -> void:
	if condition:
		return
	_fail += 1
	print("ARMORY: %s" % message)
