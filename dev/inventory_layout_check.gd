extends Node
## 背包 UI 回归：类别色条 / 一键整理无重叠 / 拖拽落点判定 / 布局持久化往返。

const LAYOUT_PATH := "user://inventory_layout.json"

var _fails := 0


func _check(label: String, ok: bool) -> void:
	if ok:
		print("INVCHECK ok: ", label)
	else:
		_fails += 1
		print("INVCHECK FAIL: ", label)


func _occupied(ui: Node) -> Dictionary:
	var used := {}
	for card in ui._cards:
		var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
		var w := int(card.get("w", 1))
		var h := int(card.get("h", 1))
		for dr in h:
			for dc in w:
				used[(cell.y + dr) * 1000 + (cell.x + dc)] = true
	return used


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


func _all_placed(ui: Node) -> bool:
	for card in ui._cards:
		var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
		if cell.x < 0 or cell.y < 0:
			return false
	return true


func _ready() -> void:
	# 备份真实玩家的布局文件，测完还原，避免自检污染存档。
	var had := FileAccess.file_exists(LAYOUT_PATH)
	var backup := PackedByteArray()
	if had:
		var bf := FileAccess.open(LAYOUT_PATH, FileAccess.READ)
		backup = bf.get_buffer(bf.get_length())
	var ui := get_node_or_null("/root/InventoryUI")
	_check("InventoryUI autoload 存在", ui != null)
	if ui == null:
		_restore(had, backup)
		return
	GameState.add_item("medkit", 2)
	GameState.add_item("bandage", 3)
	GameState.add_item("ammo_762x39_m43", 60)
	ui._refresh_grid()
	_check("卡片非空", ui._cards.size() >= 3)
	var kinds_ok := true
	for card in ui._cards:
		if not ui.KIND_COLOR.has(String(card.get("kind", ""))):
			kinds_ok = false
	_check("每类卡片都有色条颜色", kinds_ok)
	_check("初始布局无重叠", _no_overlap(ui))
	ui._auto_arrange()
	_check("整理反馈文案", ui._feedback == "已按类别整理")
	_check("整理后无重叠", _no_overlap(ui))
	_check("整理后全部放下", _all_placed(ui))
	var order_ok := true
	var last_rank := -1
	for card in ui._cards:
		var rank := int(ui.KIND_ORDER.get(String(card.get("kind", "")), 9))
		if rank < last_rank:
			order_ok = false
		last_rank = rank
	_check("整理按类别排序", order_ok)
	# 落点判定：拖第一张卡，空格可放、别的卡占的格子不可放、越界不可放。
	if ui._cards.size() >= 2:
		var a: Dictionary = ui._cards[0]
		var b: Dictionary = ui._cards[1]
		ui._drag_key = String(a.get("key", ""))
		ui._drag_base_w = int(a.get("base_w", 1))
		ui._drag_base_h = int(a.get("base_h", 1))
		ui._drag_rot = 0
		var dims := Vector2i(int(a.get("w", 1)), int(a.get("h", 1)))
		var used := _occupied(ui)
		var free := Vector2i(-1, -1)
		for r in ui._rows:
			for c in ui._cols:
				if not used.has(r * 1000 + c):
					free = Vector2i(c, r)
					break
			if free.x >= 0:
				break
		_check("找到空格", free.x >= 0)
		_check("空格可放", ui._can_drop_at(free, dims))
		var occ: Vector2i = b.get("cell", Vector2i(-1, -1))
		_check("他人占格不可放", not ui._can_drop_at(occ, dims))
		_check("越界不可放", not ui._can_drop_at(Vector2i(ui._cols, 0), dims))
		ui._drag_key = ""
	# 持久化往返：存盘 → 清空内存 → 读回，逐格一致。
	ui._save_layout()
	var before: Dictionary = ui._layout.duplicate(true)
	ui._layout.clear()
	ui._load_layout()
	var same: bool = before.size() == ui._layout.size()
	for key in before.keys():
		if not ui._layout.has(key):
			same = false
			continue
		var e0: Dictionary = before[key]
		var e1: Dictionary = ui._layout[key]
		if e0.get("cell") != e1.get("cell") or int(e0.get("rot", 0)) != int(e1.get("rot", 0)):
			same = false
	_check("布局存盘读回一致", same)
	_restore(had, backup)


func _restore(had: bool, backup: PackedByteArray) -> void:
	if had:
		var f := FileAccess.open(LAYOUT_PATH, FileAccess.WRITE)
		f.store_buffer(backup)
	else:
		DirAccess.remove_absolute(LAYOUT_PATH)
	print("INVCHECK: 失败=%d" % _fails)
	get_tree().quit(0 if _fails == 0 else 1)
