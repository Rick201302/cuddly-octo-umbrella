extends RefCounted
## 商店账本：记录每件商品的价格变动和每次成交，供「购买 → 记录」页翻账。
## 存 user://shop_ledger.json，上限价格条目 400、成交记录 200，写盘只在数据变化时发生。

const PATH := "user://shop_ledger.json"
const MAX_PRICES := 400
const MAX_BUYS := 200

static var _data: Dictionary = {}
static var _loaded := false


static func _ensure() -> void:
	if _loaded:
		return
	_loaded = true
	_data = {"prices": {}, "buys": []}
	if not FileAccess.file_exists(PATH):
		return
	var f := FileAccess.open(PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var root: Dictionary = parsed
	var prices: Variant = root.get("prices", {})
	var buys: Variant = root.get("buys", [])
	_data["prices"] = prices if typeof(prices) == TYPE_DICTIONARY else {}
	_data["buys"] = buys if typeof(buys) == TYPE_ARRAY else []


static func _save() -> void:
	var f := FileAccess.open(PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify(_data, "  "))
	f.close()


## 记一次挂牌价。价格没变就什么都不做，避免每帧写盘。
static func note_price(kind: String, id: String, price: int) -> void:
	_ensure()
	var key := "%s:%s" % [kind, id]
	var table: Dictionary = _data["prices"]
	var entry: Dictionary = table.get(key, {})
	var now := int(Time.get_unix_time_from_system())
	if entry.is_empty():
		table[key] = {"now": price, "prev": -1, "changes": 0, "ts": now}
		_trim_prices()
		_save()
		return
	if int(entry.get("now", -1)) == price:
		return
	entry["prev"] = int(entry.get("now", price))
	entry["now"] = price
	entry["changes"] = int(entry.get("changes", 0)) + 1
	entry["ts"] = now
	table[key] = entry
	_save()


## 记一次成交。qty 件、单价 unit。
static func note_buy(kind: String, id: String, name: String, qty: int, unit: int) -> void:
	_ensure()
	if qty <= 0:
		return
	var now := int(Time.get_unix_time_from_system())
	var buys: Array = _data["buys"]
	buys.append({
		"ts": now, "kind": kind, "id": id, "name": name,
		"qty": qty, "unit": unit, "total": unit * qty,
	})
	while buys.size() > MAX_BUYS:
		buys.pop_front()
	_data["buys"] = buys
	note_price(kind, id, unit)
	_save()


static func _trim_prices() -> void:
	var table: Dictionary = _data["prices"]
	while table.size() > MAX_PRICES:
		var oldest_key := ""
		var oldest := 0
		for key: String in table.keys():
			var ts := int(Dictionary(table[key]).get("ts", 0))
			if oldest_key == "" or ts < oldest:
				oldest_key = key
				oldest = ts
		if oldest_key == "":
			return
		table.erase(oldest_key)


static func price_entry(kind: String, id: String) -> Dictionary:
	_ensure()
	var table: Dictionary = _data["prices"]
	return Dictionary(table.get("%s:%s" % [kind, id], {}))


## 变更过的价格（至少变过一次），按最近变动时间倒序。
static func changed_prices(limit := 20) -> Array:
	_ensure()
	var rows: Array = []
	var table: Dictionary = _data["prices"]
	for key: String in table.keys():
		var entry: Dictionary = table[key]
		if int(entry.get("changes", 0)) <= 0:
			continue
		var parts := key.split(":", false, 1)
		if parts.size() < 2:
			continue
		rows.append({"kind": parts[0], "id": parts[1], "entry": entry})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(Dictionary(a["entry"]).get("ts", 0)) > int(Dictionary(b["entry"]).get("ts", 0)))
	return rows.slice(0, limit)


static func recent_buys(limit := 40) -> Array:
	_ensure()
	var buys: Array = _data["buys"].duplicate()
	buys.reverse()
	return buys.slice(0, limit)


static func clear_history() -> void:
	_data = {"prices": {}, "buys": []}
	_loaded = true
	_save()


static func total_spent() -> int:
	_ensure()
	var sum := 0
	for row: Variant in _data["buys"]:
		sum += int(Dictionary(row).get("total", 0))
	return sum
