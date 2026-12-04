extends Node

## 物资增援空投自检：support 的 supply 支援走的 _roll_supply_loot() 每箱必须带
## 恰好一枚支援标记弹；死亡竞赛那套 _roll_loot() 不受影响。
## 用法: godot --headless --path . res://dev/supply_marker_probe.tscn

const MARKERS := ["marker_smoke", "marker_ir", "marker_supply", "marker_heli",
	"marker_ir_recon", "marker_jammer", "marker_chaff"]

var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var manager := AirdropManager.new()
	manager.name = "ProbeAirdrop"

	var rounds := 40
	var with_marker := 0
	var multi_marker := 0
	var no_consumable := 0
	var seen := {}
	for i in rounds:
		var loot: Array = manager._roll_supply_loot(["9mm"], 1)
		var markers := 0
		var consumables := 0
		for entry in loot:
			var id := String((entry as Dictionary).get("id", ""))
			if id in MARKERS:
				markers += 1
				seen[id] = int(seen.get(id, 0)) + 1
			elif id in ["bandage", "hemostatic", "painkiller", "splint"]:
				consumables += 1
		if markers >= 1:
			with_marker += 1
		if markers > 1:
			multi_marker += 1
		if consumables < 2:
			no_consumable += 1

	_check(with_marker == rounds, "%d 箱全部带支援标记弹（%d/%d）" % [rounds, with_marker, rounds])
	_check(multi_marker == 0, "每箱只有一枚标记弹（超量 %d 箱）" % multi_marker)
	_check(no_consumable == 0, "原有两种初级消耗品没被挤掉（缺 %d 箱）" % no_consumable)
	print("SUPPLYMARK: 抽到的标记弹种类=%s" % str(seen.keys()))

	# 死亡竞赛那套空投不加保底：只在 T3 且 8 分钟后才可能掷到标记包，
	# 这里只断言它不会"每次都带"——空表/不带才算正常。
	var dm_marker := 0
	var dm_rounds := 12
	for i in dm_rounds:
		var loot: Array = manager._roll_loot(["9mm"], 1)
		for entry in loot:
			var id := String((entry as Dictionary).get("id", ""))
			if id in MARKERS:
				dm_marker += 1
				break
	_check(dm_marker < dm_rounds, "常规空投没被改成必出（%d/%d 箱带标记弹）" % [dm_marker, dm_rounds])

	manager.free()
	print("SUPPLYMARK: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, what: String) -> void:
	if cond:
		print("SUPPLYMARK: OK   %s" % what)
	else:
		_fails += 1
		push_error("SUPPLYMARK: 失败 %s" % what)
