extends Node
## 背包格位尺寸回归：医疗随 carry_size、弹药随口径、弹匣随容量、配件随槽位。

const LAYOUT_PATH := "user://inventory_layout.json"

var _fails := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		print("INVSIZE ok: ", label)
	else:
		_fails += 1
		print("INVSIZE FAIL: ", label)


func _dims(ui: Node, kind: String, id: String, info: Dictionary = {}) -> Vector2i:
	return ui._item_size(kind, id, info)


func _card(ui: Node, key: String) -> Dictionary:
	for card in ui._cards:
		if String(card.get("key", "")) == key:
			return card
	return {}


func _no_overlap(ui: Node) -> bool:
	var seen := {}
	for card in ui._cards:
		var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
		if cell.x < 0 or cell.y < 0:
			continue
		var w := int(card.get("w", 1))
		var h := int(card.get("h", 1))
		if cell.x + w > ui._cols or cell.y + h > ui._rows:
			return false
		for dr in h:
			for dc in w:
				var k := (cell.y + dr) * 1000 + (cell.x + dc)
				if seen.has(k):
					return false
				seen[k] = true
	return true


func _ready() -> void:
	var had := FileAccess.file_exists(LAYOUT_PATH)
	var backup := PackedByteArray()
	if had:
		var bf := FileAccess.open(LAYOUT_PATH, FileAccess.READ)
		backup = bf.get_buffer(bf.get_length())
	var ui := get_node_or_null("/root/InventoryUI")
	_check("InventoryUI autoload 存在", ui != null)
	if ui == null:
		_finish(had, backup)
		return
	# 医疗：格位面积必须等于 carry_size（与医疗携带预算一致）。
	for mid in ["bandage", "hemostatic", "tourniquet", "morphine", "painkiller", "adrenaline"]:
		var d := _dims(ui, "consumable", mid, Items.consumable(mid))
		_check("医疗 %s 1×1" % mid, d == Vector2i(1, 1))
	_check("夹板 2×1", _dims(ui, "consumable", "splint", Items.consumable("splint")) == Vector2i(2, 1))
	_check("急救包 3×1", _dims(ui, "consumable", "medkit", Items.consumable("medkit")) == Vector2i(3, 1))
	_check("血袋 2×2", _dims(ui, "consumable", "bloodbag", Items.consumable("bloodbag")) == Vector2i(2, 2))
	_check("起搏器 3×1", _dims(ui, "consumable", "defibrillator", Items.consumable("defibrillator")) == Vector2i(3, 1))
	# 弹药：手枪弹 1×1、步枪弹 2×1、大口径 2×2。
	_check("9mm 1×1", _dims(ui, "ammo", "ammo_9mm_fmj", Items.ammo_def("ammo_9mm_fmj")) == Vector2i(1, 1))
	_check("5.56 2×1", _dims(ui, "ammo", "ammo_556_m855", Items.ammo_def("ammo_556_m855")) == Vector2i(2, 1))
	_check("12.7 2×2", _dims(ui, "ammo", "ammo_127x99_std", Items.ammo_def("ammo_127x99_std")) == Vector2i(2, 2))
	# 弹匣按容量。
	_check("弹匣 15 发 1×1", _dims(ui, "mag", "", {"capacity": 15}) == Vector2i(1, 1))
	_check("弹匣 30 发 2×1", _dims(ui, "mag", "", {"capacity": 30}) == Vector2i(2, 1))
	_check("弹鼓 60 发 2×2", _dims(ui, "mag", "", {"capacity": 60}) == Vector2i(2, 2))
	# 配件按槽位。
	_check("消音器 2×1", _dims(ui, "attachment", "suppressor", Items.attachment("suppressor")) == Vector2i(2, 1))
	_check("消焰器 1×1", _dims(ui, "attachment", "flash_hider", Items.attachment("flash_hider")) == Vector2i(1, 1))
	# 护甲/胸挂不在 ATTACHMENTS 表里（走护具界面），这里直接给槽位验证尺寸分支。
	_check("防弹衣槽 2×2", _dims(ui, "attachment", "armor_2", {"slot": "armor"}) == Vector2i(2, 2))
	_check("弹鼓配件 2×2", _dims(ui, "attachment", "drum_60", Items.attachment("drum_60")) == Vector2i(2, 2))
	_check("枪托 2×1", _dims(ui, "attachment", "heavy", Items.attachment("heavy")) == Vector2i(2, 1))
	# 瞄具 / 任务道具 / 装备 / 部署物。
	_check("微型红点 1×1", _dims(ui, "optic", "reddot_micro") == Vector2i(1, 1))
	_check("8x 镜 3×1", _dims(ui, "optic", "scope6x") == Vector2i(3, 1))
	_check("情报箱 2×2", _dims(ui, "mission", "intel_case") == Vector2i(2, 2))
	_check("侦察相机 1×1", _dims(ui, "mission", "recon_cam") == Vector2i(1, 1))
	_check("盾牌 2×2", _dims(ui, "equipment", "ballistic_shield") == Vector2i(2, 2))
	_check("测距仪 1×1", _dims(ui, "equipment", "laser_rangefinder") == Vector2i(1, 1))
	_check("铁丝网 2×1", _dims(ui, "deployable", "wire_obstacle") == Vector2i(2, 1))
	_check("地雷 1×1", _dims(ui, "deployable", "ap_mine") == Vector2i(1, 1))
	# 集成：真实加物品后卡片尺寸生效，且整理后无重叠。
	GameState.add_item("bandage", 2)
	GameState.add_item("medkit", 1)
	GameState.add_item("bloodbag", 1)
	GameState.add_item("ammo_9mm_fmj", 30)
	GameState.add_item("ammo_556_m855", 60)
	ui._refresh_grid()
	var cb := _card(ui, "use:bandage")
	var cm := _card(ui, "use:medkit")
	var cb2 := _card(ui, "use:bloodbag")
	var ca := _card(ui, "ammo:ammo_9mm_fmj")
	_check("绷带卡 1×1", int(cb.get("w", 0)) == 1 and int(cb.get("h", 0)) == 1)
	_check("急救包卡占 3 格", int(cm.get("w", 0)) * int(cm.get("h", 0)) == 3)
	_check("血袋卡 2×2", int(cb2.get("w", 0)) == 2 and int(cb2.get("h", 0)) == 2)
	_check("手枪弹卡 1×1", int(ca.get("w", 0)) == 1 and int(ca.get("h", 0)) == 1)
	ui._auto_arrange()
	_check("新尺寸下整理无重叠", _no_overlap(ui))
	_finish(had, backup)


func _finish(had: bool, backup: PackedByteArray) -> void:
	if had:
		var wf := FileAccess.open(LAYOUT_PATH, FileAccess.WRITE)
		wf.store_buffer(backup)
	elif FileAccess.file_exists(LAYOUT_PATH):
		DirAccess.remove_absolute(LAYOUT_PATH)
	print("INVSIZE: 失败=", _fails)
	get_tree().quit(0 if _fails == 0 else 1)