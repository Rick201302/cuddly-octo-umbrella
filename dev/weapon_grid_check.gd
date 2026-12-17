extends Node
## 枪械进背包网格回归：携带枪按枪型尺寸出 weapon 卡、可拖拽摆格、
## 拖出网格移除时同步 loadout/deployed ids，且绝不把空 ids 传给 weapon.setup_with；
## 同时确认打开物品栏不再常驻非必要操作提示。
## 用法: godot --headless --path . res://dev/weapon_grid_check.tscn

var _passed := 0
var _failed := 0
var _fail_msgs: Array[String] = []


func _expect(label: String, ok: bool, actual: Variant = "") -> void:
	if ok:
		_passed += 1
		print("WEAPONGRID ok: ", label)
	else:
		_failed += 1
		var msg := "%s（实际：%s）" % [label, str(actual)]
		_fail_msgs.append(msg)
		print("WEAPONGRID FAIL: ", msg)


func _weapon_cards(ui: Node) -> Array:
	var out: Array = []
	for card: Dictionary in ui._cards:
		if String(card.get("kind", "")) == "weapon":
			out.append(card)
	return out


func _card_by_id(ui: Node, id: String) -> Dictionary:
	for card: Dictionary in ui._cards:
		if String(card.get("kind", "")) == "weapon" and String(card.get("id", "")) == id:
			return card
	return {}


func _start_drag(ui: Node, card: Dictionary, rot: int = 0) -> void:
	ui._dragging = true
	ui._drag_key = String(card.get("key", ""))
	ui._drag_rot = rot
	ui._drag_base_w = int(card.get("base_w", 1))
	ui._drag_base_h = int(card.get("base_h", 1))
	ui._feedback = ""


func _find_free_placement(ui: Node, key: String, w: int, h: int, avoid: Vector2i = Vector2i(-1, -1)) -> Dictionary:
	# 优先横放在背包区（y>=1）里找位置，其次尝试旋转竖放；跳过原位，确保真的挪动了。
	for rot in [0, 1]:
		for y in range(1, ui._rows):
			for x in range(ui._cols):
				if Vector2i(x, y) == avoid:
					continue
				if ui._model.can_place(key, Vector2i(x, y), rot, key):
					return {"cell": Vector2i(x, y), "rot": rot}
	return {}


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(1.5).timeout
	var player = main.get_node_or_null("Player")
	if player == null or player.weapon == null:
		print("WEAPONGRID FAIL: 无法取得 Player / weapon")
		get_tree().quit(1)
		return
	# 记录初始枪位，确保只读测试不改动玩家真实数据。
	var initial_ids: Array[String] = []
	initial_ids.assign(player.loadout_ids)
	_expect("默认携带三把枪", initial_ids == ["ar15", "smg", "pistol"], initial_ids)

	var ui := InventoryUI
	ui.open()
	await get_tree().process_frame

	# 1) 打开物品栏：每把携带枪都有 weapon 卡，尺寸按枪型，位于背包区。
	var gun_cards := _weapon_cards(ui)
	_expect("三把携带枪都生成 weapon 卡", gun_cards.size() == 3, gun_cards.size())
	_expect("KIND_COLOR 含 weapon", ui.KIND_COLOR.has("weapon"))
	var all_weapon_cards := gun_cards.size() == 3
	for card: Dictionary in gun_cards:
		if String(card.get("kind", "")) != "weapon":
			all_weapon_cards = false
	_expect("新卡 kind 均为 weapon", all_weapon_cards)
	var m4 := _card_by_id(ui, "ar15")
	var mp5 := _card_by_id(ui, "smg")
	var pistol := _card_by_id(ui, "pistol")
	_expect("M4A1 步枪卡 3×1", int(m4.get("base_w", 0)) == 3 and int(m4.get("base_h", 0)) == 1, m4)
	_expect("MP5 冲锋枪卡 3×1", int(mp5.get("base_w", 0)) == 3 and int(mp5.get("base_h", 0)) == 1, mp5)
	_expect("M9 手枪卡 2×1", int(pistol.get("base_w", 0)) == 2 and int(pistol.get("base_h", 0)) == 1, pistol)
	var all_placed := true
	var in_backpack := true
	var gun_keys: Array = []
	for card: Dictionary in gun_cards:
		var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
		if cell.x < 0 or cell.y < 0:
			all_placed = false
		if not _in_backpack_zone(ui, card):
			in_backpack = false
		gun_keys.append(String(card.get("key", "")))
	_expect("枪械卡初始全部摆入网格", all_placed, gun_keys)
	_expect("枪械卡都落在背包区（不占弹挂/医疗槽）", in_backpack)
	_expect("枪械卡已登记到模型 extras/pieces", ui._model.piece("gun:0:ar15") != {} and ui._model.piece("gun:1:smg") != {} and ui._model.piece("gun:2:pistol") != {})
	_expect("枪卡不因 unfit 拦部署校验", not ui._model.unfit_keys().has("gun:0:ar15") and not ui._model.unfit_keys().has("gun:1:smg") and not ui._model.unfit_keys().has("gun:2:pistol"), ui._model.unfit_keys())
	_expect("当前手持卡带 ● 标记", String(m4.get("text", "")).begins_with("●") and String(mp5.get("text", "")).begins_with("●") == false, [m4.get("text", ""), mp5.get("text", "")])
	# 打开时底部没有常驻操作提示，必要分区/容量说明仍在。
	_expect("打开物品栏不常驻操作提示", String(ui._footer.text) == "", ui._footer.text)
	_expect("分区/容量说明仍在", String(ui._zone_label.text) != "" and String(ui._capacity_label.text) != "", [ui._zone_label.text, ui._capacity_label.text])

	# 2) 拖出网格 = 卸下 MP5：loadout_ids 与 deployed_weapon_ids / deployed_slot_keys 同步，同时腾出背包空间。
	ui._auto_arrange()
	await get_tree().process_frame
	GameState.deployed_weapon_ids.assign(player.loadout_ids)
	GameState.deployed_slot_keys.assign(["large1", "large2", "sidearm"])
	var mp5_card := _card_by_id(ui, "smg")
	var mp5_key := String(mp5_card.get("key", ""))
	_start_drag(ui, mp5_card, 0)
	ui._finish_drag_at(Vector2i(-1, -1))
	await get_tree().process_frame
	_expect("拖出后 loadout_ids 移除 MP5", player.loadout_ids == ["ar15", "pistol"], player.loadout_ids)
	_expect("deployed_weapon_ids 与 loadout 同步", GameState.deployed_weapon_ids == player.loadout_ids, GameState.deployed_weapon_ids)
	_expect("deployed_slot_keys 同步保留 large1/sidearm", GameState.deployed_slot_keys == ["large1", "sidearm"], GameState.deployed_slot_keys)
	_expect("武器列表重建后不是全枪回退", player.weapon._base_defs.size() == 2, player.weapon._base_defs.size())
	_expect("移除后网格不再有 MP5 枪卡", _weapon_cards(ui).size() == 2 and _card_by_id(ui, "smg").is_empty(), _weapon_cards(ui).size())
	_expect("移除后模型清理 MP5 extras", ui._model.piece(mp5_key).is_empty(), ui._model.piece(mp5_key))
	_expect("拖出反馈为收回枪库", String(ui._feedback).find("已收回枪库") >= 0, ui._feedback)

	# 3) 拖拽摆格：把 M4 拖到腾出的另一个合法空格（横放或旋转竖放），落点与模型同步且不产生新真相。
	m4 = _card_by_id(ui, "ar15")
	var old_cell: Vector2i = m4.get("cell", Vector2i(-1, -1))
	var spot := _find_free_placement(ui, "gun:0:ar15", 3, 1, old_cell)
	var target: Vector2i = spot.get("cell", Vector2i(-1, -1))
	var target_rot := int(spot.get("rot", 0))
	_expect("背包区能找到枪的合法落点", target.x >= 0 and target.y >= 1 and target != old_cell, [old_cell, spot])
	if target.x >= 0:
		_start_drag(ui, m4, target_rot)
		ui._finish_drag_at(target)
		await get_tree().process_frame
		var moved := _card_by_id(ui, "ar15")
		var mp := ui._model.piece("gun:0:ar15")
		_expect("拖拽后枪卡落在目标格", moved.get("cell", Vector2i(-1, -1)) == target, [moved.get("cell", null), target])
		_expect("模型 piece 同步到目标格", mp.get("cell", Vector2i(-1, -1)) == target, mp)
		_expect("拖拽不改 loadout_ids", player.loadout_ids == ["ar15", "pistol"], player.loadout_ids)
		_expect("拖拽后仍无重叠", _no_overlap(ui))
		# 非法落点（越界/跨区）：留在原位并提示。
		_start_drag(ui, moved, 0)
		ui._finish_drag_at(Vector2i(ui._cols - 1, 0))
		await get_tree().process_frame
		var stayed := _card_by_id(ui, "ar15")
		_expect("枪卡拖到非法格退回原位", stayed.get("cell", Vector2i(-1, -1)) == target, stayed.get("cell", null))

	# 4) 模型持久化：gun: 前缀 key 在 grid_dict/load_grid_dict 往返里不被 canonical 掉。
	var snapshot := ui._model.grid_dict()
	var model2 = ui._model.get_script().new()
	model2.set_extras([
		{"key": "gun:0:ar15", "id": "ar15", "kind": "weapon", "base_w": 3, "base_h": 1},
		{"key": "gun:2:pistol", "id": "pistol", "kind": "weapon", "base_w": 2, "base_h": 1},
	])
	model2.load_grid_dict(snapshot)
	_expect("枪卡布局存盘读回保留 gun: 落点", model2.piece("gun:0:ar15").get("cell", Vector2i(-1, -1)) == _card_by_id(ui, "ar15").get("cell", Vector2i(-1, -1)), model2.piece("gun:0:ar15"))

	# 5) 再移除 M9（手枪）：deployed 只剩 M4A1，槽位 large1。
	var m9_card := _card_by_id(ui, "pistol")
	_start_drag(ui, m9_card, 0)
	ui._finish_drag_at(Vector2i(-1, -1))
	await get_tree().process_frame
	_expect("移除 M9 后 loadout 只剩 M4A1", player.loadout_ids == ["ar15"], player.loadout_ids)
	_expect("deployed ids 同步只剩 M4A1", GameState.deployed_weapon_ids == ["ar15"], GameState.deployed_weapon_ids)
	_expect("deployed 槽位同步只剩 large1", GameState.deployed_slot_keys == ["large1"], GameState.deployed_slot_keys)
	_expect("只剩一把时仍有一张 weapon 卡", _weapon_cards(ui).size() == 1, _weapon_cards(ui).size())

	# 6) 至少保留一把：尝试移除最后一把被拒绝，绝不传空 ids 触发 setup_with 回退全枪。
	var last_card := _card_by_id(ui, "ar15")
	_start_drag(ui, last_card, 0)
	ui._finish_drag_at(Vector2i(-1, -1))
	await get_tree().process_frame
	_expect("最后一把枪不可移除", player.loadout_ids == ["ar15"], player.loadout_ids)
	_expect("拒绝时提示至少保留一把枪", String(ui._feedback).find("至少保留一把枪") >= 0, ui._feedback)
	_expect("拒绝后 deployed ids 仍非空且同步", GameState.deployed_weapon_ids == ["ar15"] and GameState.deployed_slot_keys == ["large1"], [GameState.deployed_weapon_ids, GameState.deployed_slot_keys])
	_expect("拒绝后武器列表仍只有一把", player.weapon._base_defs.size() == 1, player.weapon._base_defs.size())

	# 7) 狙击枪按携带名单出 4×2 卡：临时换成 SVD + 手枪，验证后恢复。
	var sniper_ids: Array[String] = ["svd", "pistol"]
	player.equip_weapons(sniper_ids)
	ui._refresh()
	await get_tree().process_frame
	var svd := _card_by_id(ui, "svd")
	_expect("SVD 狙击枪卡 4×2", String(svd.get("kind", "")) == "weapon" and int(svd.get("base_w", 0)) == 4 and int(svd.get("base_h", 0)) == 2, svd)
	var svd_cell: Vector2i = svd.get("cell", Vector2i(-1, -1))
	var svd_piece: Dictionary = ui._model.piece("gun:0:svd")
	_expect("SVD 卡落在背包区且已登记", svd_cell.x >= 0 and svd_cell.y >= 1 and _in_backpack_zone(ui, svd) and svd_piece.get("cell", Vector2i(-1, -1)) == svd_cell, [svd_cell, svd_piece])

	# 收尾：恢复玩家初始枪位与部署快照，关闭背包。
	player.equip_weapons(initial_ids)
	GameState.deployed_weapon_ids.assign(initial_ids)
	GameState.deployed_slot_keys.assign(["large1", "large2", "sidearm"])
	ui.close()
	print("WEAPONGRID: 断言 %d 个，通过 %d 个，失败 %d 个" % [_passed + _failed, _passed, _failed])
	if _failed == 0:
		print("WEAPONGRID: ALL PASS")
		get_tree().quit(0)
	else:
		for msg in _fail_msgs:
			print("WEAPONGRID: FAILED -> " + msg)
		get_tree().quit(1)


func _no_overlap(ui: Node) -> bool:
	var seen := {}
	for card: Dictionary in ui._cards:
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


func _in_backpack_zone(ui: Node, card: Dictionary) -> bool:
	var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
	if cell.x < 0 or cell.y < 0:
		return false
	var zone: Dictionary = ui._model._zone_at(cell)
	if zone.is_empty():
		return false
	var accept: Array = zone.get("accept", [])
	if not accept.has("*"):
		return false
	var w := int(card.get("w", card.get("base_w", 1)))
	var h := int(card.get("h", card.get("base_h", 1)))
	return cell.x + w <= int(zone.get("x", 0)) + int(zone.get("w", 0)) and cell.y + h <= int(zone.get("y", 0)) + int(zone.get("h", 0))