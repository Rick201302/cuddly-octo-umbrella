extends RefCounted

## 物品栏的唯一数据模型。计数、损坏档位、容量口径、归一化与序列化都收在这一个文件里。
##
## 为什么抽出来：以前这件事散在 GameState 里——inventory 存件数、_damaged_counts 存档位，
## 而扣件的地方（remove_item）、合并弹药的地方（normalize_ammo_stacks）、覆盖数量的地方
## （set_item_count）各自只动自己那一半，于是档位会越攒越多，出现「件数 1、残破 2」这种
## 幻影残破件：之后买进来的完好品会被当成残破件扣掉。
## 这里把不变式钉死：
##   1. 所有 id 先过 Items.canonical_ammo_id() 归一化（旧弹药 id 并进真实弹种）。
##   2. 任何时刻每个 id 的 sum(tiers[*][id]) <= count(id)。
##   3. 要扣件时先扣最破的一档（broken → worn → intact），完好件最后才动。
##
## 没有 class_name：仓库约定新脚本用 const XxxScript := preload(...) 引用。

const ItemsScript := preload("res://scripts/game/items.gd")

## 档位名与 GearDamage.TIERS 一致；这里只用到「消耗顺序」，所以不反向依赖 gear_damage.gd。
const INTACT := "intact"
const WORN := "worn"
const BROKEN := "broken"

## 消耗顺序：先最破的一档。GearDamage.TIERS 是 [intact, worn, broken]，这里反过来用。
const CONSUME_ORDER := [BROKEN, WORN]

var _counts: Dictionary = {}   # id -> 件数
var _tiers: Dictionary = {}    # tier -> {id: 件数}


func canonical(id: String) -> String:
	return ItemsScript.canonical_ammo_id(id)


# --- 查询 ---

func count(id: String) -> int:
	return maxi(0, int(_counts.get(canonical(id), 0)))


func has(id: String) -> bool:
	return count(id) > 0


func total_units() -> int:
	var n := 0
	for v in _counts.values():
		n += maxi(0, int(v))
	return n


## 有货的堆数（含目录里查不到的孤儿 id）。
func stack_count() -> int:
	var n := 0
	for k in _counts.keys():
		if int(_counts[k]) > 0:
			n += 1
	return n


## 库存里有货、但物品目录（Items.item）查不到的 id。
## 这些堆在物品栏网格里永远不显示，却会进 inventory.size()，所以容量/副标题要单独区分。
func orphan_ids() -> Array:
	var out: Array = []
	for k in _counts.keys():
		var key := String(k)
		if int(_counts[k]) > 0 and ItemsScript.item(key).is_empty():
			out.append(key)
	return out


## 真正能显示在网格里的堆数。
func visible_stack_count() -> int:
	return stack_count() - orphan_ids().size()


func tier_counts_of(id: String) -> Dictionary:
	var key := canonical(id)
	var out: Dictionary = {}
	for tier in _tiers.keys():
		var bucket: Dictionary = _tiers[tier]
		var n := maxi(0, int(bucket.get(key, 0)))
		if n > 0:
			out[String(tier)] = n
	return out


func tier_count(id: String, tier: String) -> int:
	var key := canonical(id)
	var bucket: Dictionary = _tiers.get(tier, {})
	return maxi(0, int(bucket.get(key, 0)))


## 该 id 上带损坏档位的件数（worn + broken）。
func damaged_units(id: String) -> int:
	return tier_count(id, WORN) + tier_count(id, BROKEN)


# --- 增删改 ---

## 加件，返回归一化后的 id（空串表示这次调用无效）。
## 返回 id 是为了让调用方能把「我记下的旧弹药 id」换成真实弹种再记账。
func add(id: String, amount: int = 1) -> String:
	if amount <= 0:
		return ""
	var key := canonical(id)
	if key == "":
		return ""
	_counts[key] = maxi(0, int(_counts.get(key, 0))) + amount
	return key


## 掉落用：加件并记上档位（intact 不记账，完好件就是没有档位记录）。
func add_with_tier(id: String, amount: int, tier: String) -> String:
	var key := add(id, amount)
	if key == "":
		return ""
	if tier == "" or tier == INTACT:
		return key
	var bucket: Dictionary = _tiers.get(tier, {})
	bucket[key] = int(bucket.get(key, 0)) + amount
	_tiers[tier] = bucket
	_clamp_tiers(key)
	return key


## 覆盖件数：多退少补，档位同步收口，不留「件数 0 但残破 1」的残渣。
func set_count(id: String, amount: int) -> String:
	var key := canonical(id)
	if key == "":
		return ""
	var next := maxi(0, amount)
	if next == 0:
		_counts.erase(key)
	else:
		_counts[key] = next
	_clamp_tiers(key)
	return key


## 扣件：先扣最破的一档，再动完好件。返回实际扣掉的件数。
func remove(id: String, amount: int = 1) -> int:
	if amount <= 0:
		return 0
	var key := canonical(id)
	var have := count(key)
	var take := mini(amount, have)
	if take <= 0:
		return 0
	_consume_tiers(key, take)
	var left := have - take
	if left <= 0:
		_counts.erase(key)
	else:
		_counts[key] = left
	_prune_tiers()
	return take


## 取一件自用：先消耗最破的一档。完好返回 ""（老接口 take_item_for_use 的约定）。
func take_damaged_first(id: String) -> String:
	var key := canonical(id)
	var have := count(key)
	if have <= 0:
		return ""
	var used := ""
	for tier in CONSUME_ORDER:
		var bucket: Dictionary = _tiers.get(tier, {})
		var n := int(bucket.get(key, 0))
		if n <= 0:
			continue
		if n <= 1:
			bucket.erase(key)
		else:
			bucket[key] = n - 1
		_tiers[tier] = bucket
		used = String(tier)
		break
	var left := have - 1
	if left <= 0:
		_counts.erase(key)
	else:
		_counts[key] = left
	_prune_tiers()
	return used


func clear() -> void:
	_counts.clear()
	_tiers.clear()


# --- 归一化 ---

## 把历史遗留的旧弹药 id 合并到规范 id，并把档位收口到件数以内。
func normalize() -> void:
	_fold_counts()
	_fold_tiers()
	_clamp_all_tiers()


func _fold_counts() -> void:
	var merged: Dictionary = {}
	for k in _counts.keys():
		var key := canonical(String(k))
		if key == "":
			continue
		var n := int(_counts[k])
		if n <= 0:
			continue
		merged[key] = int(merged.get(key, 0)) + n
	_counts.clear()
	for k in merged.keys():
		_counts[k] = merged[k]


func _fold_tiers() -> void:
	var merged: Dictionary = {}
	for tier in _tiers.keys():
		var bucket: Dictionary = _tiers[tier]
		var out: Dictionary = {}
		for k in bucket.keys():
			var key := canonical(String(k))
			if key == "":
				continue
			var n := int(bucket[k])
			if n <= 0:
				continue
			out[key] = int(out.get(key, 0)) + n
		if not out.is_empty():
			merged[String(tier)] = out
	_tiers.clear()
	for tier in merged.keys():
		_tiers[tier] = merged[tier]


func _clamp_all_tiers() -> void:
	for tier in _tiers.keys():
		var bucket: Dictionary = _tiers[tier]
		for k in bucket.keys():
			_clamp_tiers(String(k))


## 保证 damaged <= count：超出的部分从最破的一档开始砍掉。
func _clamp_tiers(key: String) -> void:
	var over := damaged_units(key) - count(key)
	if over <= 0:
		_drop_empty(key)
		return
	for tier in CONSUME_ORDER:
		if over <= 0:
			break
		var bucket: Dictionary = _tiers.get(tier, {})
		var n := int(bucket.get(key, 0))
		if n <= 0:
			continue
		var cut := mini(n, over)
		var rest := n - cut
		if rest > 0:
			bucket[key] = rest
		else:
			bucket.erase(key)
		over -= cut
		_tiers[tier] = bucket
	_prune_tiers()


func _drop_empty(key: String) -> void:
	for tier in _tiers.keys():
		var bucket: Dictionary = _tiers[tier]
		if int(bucket.get(key, 0)) <= 0:
			bucket.erase(key)
	_prune_tiers()


## 空桶要整个摘掉：留着 {"worn": {}} 会让「有没有档位」的判断永远是 true。
func _prune_tiers() -> void:
	for tier in _tiers.keys():
		var bucket: Dictionary = _tiers[tier]
		if bucket.is_empty():
			_tiers.erase(tier)


func _consume_tiers(key: String, take: int) -> void:
	var left := take
	for tier in CONSUME_ORDER:
		if left <= 0:
			break
		var bucket: Dictionary = _tiers.get(tier, {})
		var n := int(bucket.get(key, 0))
		if n <= 0:
			continue
		var cut := mini(n, left)
		var rest := n - cut
		if rest > 0:
			bucket[key] = rest
		else:
			bucket.erase(key)
		left -= cut
		_tiers[tier] = bucket


# --- 容量口径 ---

## 背包里所有东西的重量（kg）。只算 inventory 里的，不含已装备的枪/护具，
## 也不含 deployed_* 那套（那些分别由 carried_ammo_weight / medical / throwable 计），避免重复计重。
func weight_kg() -> float:
	var total := 0.0
	for k in _counts.keys():
		var n := int(_counts[k])
		if n <= 0:
			continue
		total += float(n) * item_weight(String(k))
	return total


func item_weight(id: String) -> float:
	if ItemsScript.is_ammo(id):
		return ItemsScript.ammo_weight(id)
	var def: Dictionary = ItemsScript.item(id)
	if def.has("weight"):
		return maxf(0.0, float(def.get("weight", 0.0)))
	# 装备/配件目录里没有单件重量时按 0 计，不凭空造数。
	return 0.0


func ammo_rounds() -> int:
	var n := 0
	for k in _counts.keys():
		if ItemsScript.is_ammo(String(k)):
			n += maxi(0, int(_counts[k]))
	return n


func attachment_units() -> int:
	var n := 0
	for k in _counts.keys():
		if ItemsScript.is_attachment(String(k)):
			n += maxi(0, int(_counts[k]))
	return n


## 一份可直接塞进存档 / 调试面板的口径快照。
func report() -> Dictionary:
	return {
		"stacks": stack_count(),
		"visible_stacks": visible_stack_count(),
		"orphans": orphan_ids(),
		"units": total_units(),
		"ammo_rounds": ammo_rounds(),
		"attachments": attachment_units(),
		"weight_kg": weight_kg(),
	}


# --- 序列化 ---

func to_dict() -> Dictionary:
	var out := {
		"items": _counts.duplicate(),
		"tiers": _tiers.duplicate(true),
	}
	# 只有真正配置过网格才写出 grid：老调用方拿到的 {items,tiers} 形状保持不变。
	if _rig_id != "" or not _pieces.is_empty():
		out["grid"] = grid_dict()
	return out


## 读回。兼容两种形状：本模型写的 {"items":..,"tiers":..}，以及老存档/网络的裸 {id: 件数}。
func load_dict(raw: Variant) -> void:
	clear()
	_reset_grid()
	if typeof(raw) != TYPE_DICTIONARY:
		return
	var data: Dictionary = raw
	if data.has("items"):
		_load_counts(data.get("items"))
		_load_tiers(data.get("tiers"))
	else:
		_load_counts(data)
	normalize()
	# 新存档带 grid；旧计数存档没有 grid，读回后按默认胸挂迁移排格（reconcile）。
	if data.has("grid"):
		load_grid_dict(data.get("grid"))
	else:
		reconcile()


func _load_counts(raw: Variant) -> void:
	if typeof(raw) != TYPE_DICTIONARY:
		return
	var data: Dictionary = raw
	for k in data.keys():
		var key := canonical(String(k))
		if key == "":
			continue
		var n := int(data[k])
		if n > 0:
			_counts[key] = int(_counts.get(key, 0)) + n


func _load_tiers(raw: Variant) -> void:
	if typeof(raw) != TYPE_DICTIONARY:
		return
	var data: Dictionary = raw
	for tier in data.keys():
		var t := String(tier)
		if t == "":
			continue
		var src: Variant = data[tier]
		if typeof(src) != TYPE_DICTIONARY:
			continue
		var src_dict: Dictionary = src
		var bucket: Dictionary = _tiers.get(t, {})
		for k in src_dict.keys():
			var key := canonical(String(k))
			if key == "":
				continue
			var n := int(src_dict[k])
			if n > 0:
				bucket[key] = int(bucket.get(key, 0)) + n
		_tiers[t] = bucket


# --- 与 GameState 共享内部字典（属性代理用）---

## 直接交出内部字典引用：GameState.inventory 是属性，get 返回的就是这个引用，
## 所以 dev/career_check.gd 里 `GameState.inventory.clear()`、下标写入照样生效。
func raw_counts() -> Dictionary:
	return _counts


func raw_tiers() -> Dictionary:
	return _tiers


## 整体替换（`GameState.inventory = {...}` 这种写法）。内容复制进来，不接管调用方的字典。
func replace_counts(raw: Dictionary) -> void:
	_counts.clear()
	_load_counts(raw)
	_fold_counts()
	_clamp_all_tiers()


func replace_tiers(raw: Dictionary) -> void:
	_tiers.clear()
	_load_tiers(raw)
	_fold_tiers()
	_clamp_all_tiers()


# --- 网格容器 / 胸挂模板 ---
#
# 背包不再是「件数堆」：每件可携带物占一块 w×h 的格子，胸挂模板决定整张网格的尺寸和隔断分区。
# 快速槽（弹匣/医疗/投掷物）与前后的背包主仓是互不连通的格子区域：一件物品的整个矩形
# 必须完整落在同一个分区里，且起点分区的 accept 列表必须接受它的类别。
# 放不进当前网格的物资仍留在库存计数里，但不算「已携带」，部署校验会拦下它；
# 被玩家主动拖回物资库的进 _stash（故意不带，不拦部署）。

const RIG_ORDER := ["rig_none", "rig_light", "rig_assault", "rig_heavy"]

const RIG_TEMPLATES := {
	"rig_none": {
		# 无胸挂也保留一套基础携行袋：6×5 格（上方 3×1 弹匣槽 + 3×1 医疗槽，下方 6×4 主仓），
		# 刚好装得下开局配发的多发种基础弹药与急救包，避免新号/旧档一进部署就被校验拦下。
		"name": "无胸挂", "cols": 6, "rows": 5,
		"zones": [
			{"id": "quick_mag", "name": "弹匣槽", "x": 0, "y": 0, "w": 3, "h": 1, "quick": true, "accept": ["mag", "ammo"]},
			{"id": "quick_med", "name": "医疗槽", "x": 3, "y": 0, "w": 3, "h": 1, "quick": true, "accept": ["medical", "consumable"]},
			{"id": "backpack", "name": "背包", "x": 0, "y": 1, "w": 6, "h": 4, "quick": false, "accept": ["*"]},
		],
	},
	"rig_light": {
		"name": "轻型胸挂", "cols": 7, "rows": 6,
		"zones": [
			{"id": "quick_mag", "name": "弹匣槽", "x": 0, "y": 0, "w": 4, "h": 2, "quick": true, "accept": ["mag", "ammo"]},
			{"id": "quick_med", "name": "医疗槽", "x": 4, "y": 0, "w": 3, "h": 2, "quick": true, "accept": ["medical", "consumable"]},
			{"id": "backpack", "name": "背包", "x": 0, "y": 2, "w": 7, "h": 4, "quick": false, "accept": ["*"]},
		],
	},
	"rig_assault": {
		"name": "突击胸挂", "cols": 9, "rows": 6,
		"zones": [
			{"id": "quick_mag", "name": "弹匣槽", "x": 0, "y": 0, "w": 3, "h": 2, "quick": true, "accept": ["mag", "ammo"]},
			{"id": "quick_med", "name": "医疗槽", "x": 3, "y": 0, "w": 3, "h": 2, "quick": true, "accept": ["medical", "consumable"]},
			{"id": "quick_throw", "name": "投掷槽", "x": 6, "y": 0, "w": 3, "h": 2, "quick": true, "accept": ["shell", "deployable", "throwable"]},
			{"id": "backpack", "name": "背包", "x": 0, "y": 2, "w": 9, "h": 4, "quick": false, "accept": ["*"]},
		],
	},
	"rig_heavy": {
		"name": "重型胸挂", "cols": 10, "rows": 7,
		"zones": [
			{"id": "quick_mag", "name": "弹匣槽", "x": 0, "y": 0, "w": 4, "h": 2, "quick": true, "accept": ["mag", "ammo"]},
			{"id": "quick_med", "name": "医疗槽", "x": 4, "y": 0, "w": 3, "h": 2, "quick": true, "accept": ["medical", "consumable"]},
			{"id": "quick_throw", "name": "投掷槽", "x": 7, "y": 0, "w": 3, "h": 2, "quick": true, "accept": ["shell", "deployable", "throwable"]},
			{"id": "backpack", "name": "背包", "x": 0, "y": 2, "w": 10, "h": 5, "quick": false, "accept": ["*"]},
		],
	},
	# 配装台「仓库」盘：退取两用的实物库，只做摆放视图，不是可穿戴胸挂（不进 RIG_ORDER）。
	"rig_stash": {
		"name": "仓库", "cols": 8, "rows": 24,
		"zones": [
			{"id": "stash", "name": "", "x": 0, "y": 0, "w": 8, "h": 24, "quick": false, "accept": ["*"]},
		],
	},
}

var _rig_id := ""
var _pieces: Dictionary = {}   # key -> {id,kind,base_w,base_h,w,h,cell:Vector2i,rot}
var _stash: Dictionary = {}    # key -> true（故意留在物资库，不携带）
var _extras: Dictionary = {}   # key -> {id,kind,base_w,base_h}（UI 侧非库存卡：配件/瞄具/弹匣/霰弹）
var _pack_order: Array = []   # 一键整理时的优先装箱顺序（空则按 key 字典序）


func _reset_grid() -> void:
	_rig_id = ""
	_pieces.clear()
	_stash.clear()
	_extras.clear()


func rig_ids() -> Array:
	return RIG_ORDER.duplicate()


func rig_template(rig: String) -> Dictionary:
	if RIG_TEMPLATES.has(rig):
		return (RIG_TEMPLATES[rig] as Dictionary).duplicate(true)
	return (RIG_TEMPLATES["rig_none"] as Dictionary).duplicate(true)


func current_rig() -> String:
	return _rig_id if RIG_TEMPLATES.has(_rig_id) else "rig_none"


func grid_size() -> Vector2i:
	var tpl: Dictionary = rig_template(current_rig())
	return Vector2i(int(tpl.get("cols", 5)), int(tpl.get("rows", 4)))


func zones() -> Array:
	var tpl: Dictionary = rig_template(current_rig())
	return (tpl.get("zones", []) as Array).duplicate(true)


func set_extras(list: Array) -> void:
	var next: Dictionary = {}
	for raw in list:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		var key := String(d.get("key", ""))
		if key == "" or _is_inventory_visible(key):
			continue
		next[key] = {
			"id": String(d.get("id", key)),
			"kind": String(d.get("kind", "general")),
			"base_w": maxi(1, int(d.get("base_w", 1))),
			"base_h": maxi(1, int(d.get("base_h", 1))),
		}
	_extras = next
	for key in _pieces.keys():
		if _wanted(String(key)).is_empty():
			_pieces.erase(key)
	for key in _stash.keys():
		if _wanted(String(key)).is_empty():
			_stash.erase(key)


func item_kind(id: String) -> String:
	# 枪械不是库存堆叠物：UI 以 gun: 前缀的 extra 卡把枪位带进网格，类别单独记为 weapon。
	if id.begins_with("gun:"):
		return "weapon"
	var key := canonical(id)
	if ItemsScript.is_ammo(key):
		return "ammo"
	if ItemsScript.is_consumable(key):
		return "consumable"
	if ItemsScript.is_mission_item(key):
		return "mission"
	if GearDefs.equipment_ids().has(key):
		return "equipment"
	if GearDefs.deployable_ids().has(key):
		return "deployable"
	return "general"


func item_base_size(id: String) -> Vector2i:
	var key := canonical(id)
	var kind := item_kind(key)
	match kind:
		"consumable":
			var cs := int(ItemsScript.consumable(key).get("carry_size", 1))
			if cs >= 4:
				return Vector2i(2, 2)
			if cs >= 2:
				return Vector2i(clampi(cs, 2, 4), 1)
			return Vector2i(1, 1)
		"ammo":
			var ad: Dictionary = ItemsScript.ammo_def(key)
			if ad.is_empty():
				ad = ItemsScript.ammo(key)
			var cal := String(ad.get("caliber_id", ""))
			if ["9mm", "45", "46", "50ae"].has(cal):
				return Vector2i(1, 1)
			if ["127x99", "127x55"].has(cal):
				return Vector2i(2, 2)
			return Vector2i(2, 1)
		"mission":
			if key == "intel_case":
				return Vector2i(2, 2)
			if key == "c4_charge":
				return Vector2i(2, 1)
			return Vector2i(1, 1)
		"equipment":
			if key == "ballistic_shield":
				return Vector2i(2, 2)
			if key == "bolt_cutter":
				return Vector2i(2, 1)
			return Vector2i(1, 1)
		"deployable":
			if key == "wire_obstacle":
				return Vector2i(2, 1)
			return Vector2i(1, 1)
	return Vector2i(1, 1)


func _is_inventory_visible(id: String) -> bool:
	var key := canonical(id)
	if count(key) <= 0:
		return false
	if ItemsScript.is_ammo(key) or ItemsScript.is_consumable(key) or ItemsScript.is_mission_item(key):
		return true
	if GearDefs.equipment_ids().has(key) or GearDefs.deployable_ids().has(key):
		return true
	return false


func inventory_grid_ids() -> Array:
	var out: Array = []
	for k in _counts.keys():
		var key := canonical(String(k))
		if _is_inventory_visible(key) and not out.has(key):
			out.append(key)
	out.sort()
	return out


## 模型内部 key 规范：UI 专属附件卡保留带前缀的原 key（大小写/别名不动），
## 库存物资一律走 Items.canonical_ammo_id，旧弹药别名与真实弹种共用同一件摆放。
func _norm_key(key: String) -> String:
	if _extras.has(key):
		return key
	return canonical(key)


func _wanted(key: String) -> Dictionary:
	if _extras.has(key):
		var e: Dictionary = _extras[key]
		return {
			"id": String(e.get("id", key)),
			"kind": String(e.get("kind", "general")),
			"base_w": maxi(1, int(e.get("base_w", 1))),
			"base_h": maxi(1, int(e.get("base_h", 1))),
		}
	var k := canonical(key)
	if _is_inventory_visible(k):
		var sz := item_base_size(k)
		return {"id": k, "kind": item_kind(k), "base_w": sz.x, "base_h": sz.y}
	return {}


func _dims_for(base_w: int, base_h: int, rot: int) -> Vector2i:
	return Vector2i(base_h, base_w) if posmod(rot, 2) == 1 else Vector2i(base_w, base_h)


func _zone_at(cell: Vector2i) -> Dictionary:
	var tpl: Dictionary = rig_template(current_rig())
	for raw in (tpl.get("zones", []) as Array):
		var z: Dictionary = raw
		var zx := int(z.get("x", 0))
		var zy := int(z.get("y", 0))
		var zw := int(z.get("w", 0))
		var zh := int(z.get("h", 0))
		if cell.x >= zx and cell.x < zx + zw and cell.y >= zy and cell.y < zy + zh:
			return z
	return {}


func _kind_allowed(zone: Dictionary, kind: String) -> bool:
	for raw in (zone.get("accept", []) as Array):
		var s := String(raw)
		if s == "*" or s == kind:
			return true
	return false


func _occupancy(ignore_key: String) -> Dictionary:
	var used: Dictionary = {}
	for k in _pieces.keys():
		var key := String(k)
		if key == ignore_key:
			continue
		var p: Dictionary = _pieces[k]
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		var w := int(p.get("w", 1))
		var h := int(p.get("h", 1))
		for dy in range(h):
			for dx in range(w):
				used[Vector2i(cell.x + dx, cell.y + dy)] = key
	return used


func can_place(key: String, cell: Vector2i, rot: int = 0, ignore_key: String = "") -> bool:
	var k := _norm_key(key)
	var want := _wanted(k)
	if want.is_empty():
		return false
	var ignore := _norm_key(ignore_key) if ignore_key != "" else k
	return _can_place_shape(String(want.get("kind", "general")), int(want.get("base_w", 1)),
		int(want.get("base_h", 1)), cell, rot, [ignore])


## 只按类别 / 旋转尺寸预检一个候选落格，不写入模型。跨盘拖拽先在这里确认能否精确放下，
## 避免先扣携带数、再由 reconcile 悄悄塞到另一个格。
func can_place_spec(kind: String, base_w: int, base_h: int, cell: Vector2i, rot: int = 0,
		ignore_key: String = "") -> bool:
	if base_w <= 0 or base_h <= 0:
		return false
	var ignored: Array = []
	if ignore_key != "":
		ignored.append(_norm_key(ignore_key))
	return _can_place_shape(kind, base_w, base_h, cell, rot, ignored)


func _can_place_shape(kind: String, base_w: int, base_h: int, cell: Vector2i, rot: int,
		ignored: Array) -> bool:
	var zone := _zone_at(cell)
	if zone.is_empty():
		return false
	if not _kind_allowed(zone, kind):
		return false
	var dims := _dims_for(base_w, base_h, rot)
	var size := grid_size()
	if cell.x < 0 or cell.y < 0 or cell.x + dims.x > size.x or cell.y + dims.y > size.y:
		return false
	# 整件物品必须落在起始格所属分区的矩形内，不能跨过隔断。
	var zx := int(zone.get("x", 0))
	var zy := int(zone.get("y", 0))
	var zw := int(zone.get("w", 0))
	var zh := int(zone.get("h", 0))
	if cell.x < zx or cell.y < zy or cell.x + dims.x > zx + zw or cell.y + dims.y > zy + zh:
		return false
	var used: Dictionary = {}
	for pk in _pieces.keys():
		var key := String(pk)
		if ignored.has(key):
			continue
		var p: Dictionary = _pieces[pk]
		var pc: Vector2i = p.get("cell", Vector2i.ZERO)
		for dy in range(int(p.get("h", 1))):
			for dx in range(int(p.get("w", 1))):
				used[Vector2i(pc.x + dx, pc.y + dy)] = key
	for dy in range(dims.y):
		for dx in range(dims.x):
			if used.has(Vector2i(cell.x + dx, cell.y + dy)):
				return false
	return true


## 单事务换位 / 旋转，可与恰好一件占位物品互换；多件阻挡或两件新占位互相重叠时不推挤、不拆散。
## 返回 {ok, swapped, swapped_key, reason}；失败时所有卡片的坐标、旋转与占位完全不变。
func move_or_swap(key: String, cell: Vector2i, rot: int = 0, commit: bool = true) -> Dictionary:
	var k := _norm_key(key)
	var want := _wanted(k)
	if want.is_empty() or not _pieces.has(k):
		return {"ok": false, "swapped": false, "swapped_key": "", "reason": "missing"}
	var old: Dictionary = _pieces[k]
	var old_cell: Vector2i = old.get("cell", Vector2i.ZERO)
	var r := posmod(rot, 2)
	var kind := String(want.get("kind", "general"))
	var bw := int(want.get("base_w", 1))
	var bh := int(want.get("base_h", 1))
	var dims := _dims_for(bw, bh, r)
	var blockers: Array = []
	for dy in range(dims.y):
		for dx in range(dims.x):
			var at := Vector2i(cell.x + dx, cell.y + dy)
			for pk in _pieces.keys():
				if String(pk) == k:
					continue
				var p: Dictionary = _pieces[pk]
				var pc: Vector2i = p.get("cell", Vector2i.ZERO)
				if at.x >= pc.x and at.y >= pc.y and at.x < pc.x + int(p.get("w", 1)) and at.y < pc.y + int(p.get("h", 1)):
					if not blockers.has(pk):
						blockers.append(pk)
	if blockers.size() > 1:
		return {"ok": false, "swapped": false, "swapped_key": "", "reason": "occupied_multiple"}
	var other := String(blockers[0]) if blockers.size() == 1 else ""
	var ignored: Array = [k]
	if other != "":
		ignored.append(other)
	# 先放行恰好一件目标占位，再分别校验两件物品的几何、分区与旋转是否都适配。
	if not _can_place_shape(kind, bw, bh, cell, r, ignored):
		return {"ok": false, "swapped": false, "swapped_key": "", "reason": "blocked"}
	var swapped := other != ""
	if swapped:
		var op: Dictionary = _pieces[other]
		var owant := _wanted(other)
		if owant.is_empty():
			return {"ok": false, "swapped": false, "swapped_key": "", "reason": "swap_no_fit"}
		var other_rot := posmod(int(op.get("rot", 0)), 2)
		var other_dims := _dims_for(int(owant.get("base_w", 1)), int(owant.get("base_h", 1)), other_rot)
		# 换位必须同时检查两件物品的新矩形：例如原地旋转扩大后占到的邻格，不能把邻物换进自身新占地。
		var overlap := old_cell.x < cell.x + dims.x and old_cell.x + other_dims.x > cell.x and old_cell.y < cell.y + dims.y and old_cell.y + other_dims.y > cell.y
		if overlap or not _can_place_shape(String(owant.get("kind", "general")),
				int(owant.get("base_w", 1)), int(owant.get("base_h", 1)), old_cell, other_rot, ignored):
			return {"ok": false, "swapped": false, "swapped_key": "", "reason": "swap_no_fit"}
	if not commit:
		return {"ok": true, "swapped": swapped, "swapped_key": other, "reason": ""}
	var new_self: Dictionary = old.duplicate(true)
	for f in ["w", "h"]:
		new_self[f] = dims.x if f == "w" else dims.y
	new_self["base_w"] = bw
	new_self["base_h"] = bh
	new_self["cell"] = cell
	new_self["rot"] = r
	if swapped:
		var moved_other: Dictionary = (_pieces[other] as Dictionary).duplicate(true)
		moved_other["cell"] = old_cell
		_pieces[other] = moved_other
	_pieces[k] = new_self
	_stash.erase(k)
	return {"ok": true, "swapped": swapped, "swapped_key": other, "reason": ""}


func place(key: String, cell: Vector2i, rot: int = 0) -> bool:
	var k := _norm_key(key)
	var want := _wanted(k)
	if want.is_empty():
		return false
	if not can_place(k, cell, rot, k):
		return false
	var r := posmod(rot, 2)
	var dims := _dims_for(int(want.get("base_w", 1)), int(want.get("base_h", 1)), r)
	_pieces[k] = {
		"id": String(want.get("id", k)),
		"kind": String(want.get("kind", "general")),
		"base_w": int(want.get("base_w", 1)),
		"base_h": int(want.get("base_h", 1)),
		"w": dims.x,
		"h": dims.y,
		"cell": cell,
		"rot": r,
	}
	_stash.erase(k)
	return true


func _pack_for(key: String, kind: String, dims: Vector2i) -> Vector2i:
	var size := grid_size()
	for y in range(size.y):
		for x in range(size.x):
			var cell := Vector2i(x, y)
			var zone := _zone_at(cell)
			if zone.is_empty() or not _kind_allowed(zone, kind):
				continue
			var zx := int(zone.get("x", 0))
			var zy := int(zone.get("y", 0))
			var zw := int(zone.get("w", 0))
			var zh := int(zone.get("h", 0))
			if x < zx or y < zy or x + dims.x > zx + zw or y + dims.y > zy + zh:
				continue
			# dims 已按目标旋转算好：分区边界在上方校验，这里只查与其他物品的重叠。
			var used := _occupancy(key)
			var free := true
			for dy in range(dims.y):
				for dx in range(dims.x):
					if used.has(Vector2i(x + dx, y + dy)):
						free = false
						break
				if not free:
					break
			if free:
				return cell
	return Vector2i(-1, -1)


func piece(key: String) -> Dictionary:
	var k := _norm_key(key)
	if not _pieces.has(k):
		return {}
	return (_pieces[k] as Dictionary).duplicate(true)


func placed_keys() -> Array:
	var out: Array = []
	for k in _pieces.keys():
		var p: Dictionary = _pieces[k]
		if _wanted(String(k)).is_empty():
			continue
		out.append(String(k))
	out.sort()
	return out


func stash_ids() -> Array:
	var out: Array = []
	for k in _stash.keys():
		if not _wanted(String(k)).is_empty():
			out.append(String(k))
	out.sort()
	return out


func unfit_keys() -> Array:
	var out: Array = []
	for id in inventory_grid_ids():
		if not _pieces.has(id) and not _stash.has(id):
			out.append(id)
	for k in _extras.keys():
		var key := String(k)
		if String(_extras[k].get("kind", "")) == "weapon":
			# 枪由枪位（player.loadout_ids）携带，网格只是摆放视图：摆不下只由 UI 如实显示，不拦部署。
			continue
		if not _pieces.has(key) and not _stash.has(key):
			out.append(key)
	out.sort()
	return out


func unfit_ids() -> Array:
	var out: Array = []
	for key in unfit_keys():
		var want := _wanted(String(key))
		var id := String(want.get("id", key))
		if not out.has(id):
			out.append(id)
	return out


func unplace_to_stash(key: String) -> bool:
	var k := _norm_key(key)
	if _wanted(k).is_empty():
		return false
	_pieces.erase(k)
	_stash[k] = true
	return true


func stash_contains(key: String) -> bool:
	return _stash.has(_norm_key(key))


## 把物资库里所有暂存物取回：重新参与携带装箱。
func clear_stash() -> void:
	_stash.clear()


## 清空现有摆放并按给定 key 顺序从头装箱（一键整理用）。
func repack(order_keys: Array = []) -> Dictionary:
	_pieces.clear()
	_pack_order = order_keys.duplicate()
	var res := reconcile()
	_pack_order.clear()
	return res


## 重新对齐模型与当前胸挂：清掉失效摆放、保留仍合法的摆放、把没摆的逐件排进去。
## 换弹挂时先整盘清空再按新分区重排（旧隔断下的坐标不再可信）。
func reconcile(rig: String = "") -> Dictionary:
	var changed := false
	if rig != "":
		if not RIG_TEMPLATES.has(rig):
			return {"ok": false, "error": "unknown_rig", "changed": false, "rig": current_rig(),
				"cols": grid_size().x, "rows": grid_size().y, "placed": placed_keys(),
				"unfit": unfit_ids(), "unfit_keys": unfit_keys(), "stashed": stash_ids()}
		if rig != _rig_id:
			changed = true
			_rig_id = rig
			_pieces.clear()
		else:
			_rig_id = rig
	elif not RIG_TEMPLATES.has(_rig_id):
		_rig_id = "rig_none"

	for key in _stash.keys():
		if _wanted(String(key)).is_empty():
			_stash.erase(key)

	var keys: Array = []
	for id in inventory_grid_ids():
		keys.append(id)
	for k in _extras.keys():
		if not keys.has(k):
			keys.append(k)
	keys.sort()
	if not _pack_order.is_empty():
		var ordered: Array = []
		for k in _pack_order:
			if keys.has(k) and not ordered.has(k):
				ordered.append(k)
		for k in keys:
			if not ordered.has(k):
				ordered.append(k)
		keys = ordered

	# 先保留仍合法的旧摆放（同胸挂改尺寸/改位置后拖出来的合法格子）。
	for key in keys:
		if _stash.has(key):
			_pieces.erase(key)
			continue
		if not _pieces.has(key):
			continue
		var p: Dictionary = _pieces[key]
		var want := _wanted(String(key))
		if want.is_empty():
			_pieces.erase(key)
			continue
		var rot := posmod(int(p.get("rot", 0)), 2)
		var old_cell: Variant = p.get("cell", Vector2i(-1, -1))
		if typeof(old_cell) != TYPE_VECTOR2I:
			_pieces.erase(key)
			continue
		var old_vec: Vector2i = old_cell
		if can_place(String(key), old_vec, rot, String(key)):
			var dims := _dims_for(int(want.base_w), int(want.base_h), rot)
			_pieces[key] = {
				"id": String(want.id), "kind": String(want.kind),
				"base_w": int(want.base_w), "base_h": int(want.base_h),
				"w": dims.x, "h": dims.y, "cell": old_vec, "rot": rot,
			}
		else:
			_pieces.erase(key)

	# 其余逐件按正交旋转尝试塞入各自分区里的空位。
	for key in keys:
		if _pieces.has(key) or _stash.has(key):
			continue
		var k := String(key)
		var want := _wanted(k)
		if want.is_empty():
			continue
		var base_w := int(want.get("base_w", 1))
		var base_h := int(want.get("base_h", 1))
		var rot_choices: Array = [0] if base_w == base_h else [0, 1]
		for rot in rot_choices:
			var dims := _dims_for(base_w, base_h, int(rot))
			var cell := _pack_for(k, String(want.kind), dims)
			if cell.x >= 0:
				_pieces[k] = {
					"id": String(want.id), "kind": String(want.kind),
					"base_w": base_w, "base_h": base_h,
					"w": dims.x, "h": dims.y, "cell": cell, "rot": int(rot),
				}
				break
	var size := grid_size()
	return {
		"ok": unfit_ids().is_empty(),
		"rig": current_rig(),
		"cols": size.x,
		"rows": size.y,
		"placed": placed_keys(),
		"unfit": unfit_ids(),
		"unfit_keys": unfit_keys(),
		"stashed": stash_ids(),
		"changed": changed,
	}


## 切换胸挂：清空旧摆放，按新隔断重排全部携带物；放不下的留在 unfit 里。
func set_rig(rig: String) -> Dictionary:
	if not RIG_TEMPLATES.has(rig):
		return {"ok": false, "error": "unknown_rig", "changed": false, "rig": current_rig(),
			"cols": grid_size().x, "rows": grid_size().y, "placed": placed_keys(),
			"unfit": unfit_ids(), "unfit_keys": unfit_keys(), "stashed": stash_ids()}
	return reconcile(rig)


## 只模拟，不改本实例：换到目标胸挂后现有携带物是否都放得下。
func simulate_rig(rig: String) -> Dictionary:
	if not RIG_TEMPLATES.has(rig):
		return {"ok": false, "error": "unknown_rig"}
	var temp = get_script().new()
	temp.replace_counts(raw_counts())
	temp.replace_tiers(raw_tiers())
	var extras_list: Array = []
	for key in _extras.keys():
		var e: Dictionary = _extras[key]
		extras_list.append({"key": String(key), "id": String(e.get("id", key)),
			"kind": String(e.get("kind", "general")),
			"base_w": int(e.get("base_w", 1)), "base_h": int(e.get("base_h", 1))})
	temp.set_extras(extras_list)
	temp._rig_id = current_rig()
	temp._pieces = _pieces.duplicate(true)
	temp._stash = _stash.duplicate(true)
	var res: Dictionary = temp.set_rig(rig)
	res["ok"] = bool(res.get("ok", false)) and int(res.get("unfit", []).size()) == 0
	return res


func can_switch_rig(rig: String) -> bool:
	var res := simulate_rig(rig)
	return bool(res.get("ok", false))


## 部署前校验：清掉库存里已不存在的摆放/暂存，自动把新入库的物资排进格子；
## 只有「既没摆在网格里、也没被明确放进物资库」的库存物资才拦部署。
func deploy_check() -> Dictionary:
	var done := reconcile()
	var carried: Array = []
	for key in placed_keys():
		var want := _wanted(String(key))
		carried.append(String(want.get("id", key)))
	var stashed: Array = []
	for key in stash_ids():
		var want := _wanted(String(key))
		stashed.append(String(want.get("id", key)))
	var unfit: Array = []
	for key in unfit_keys():
		var want := _wanted(String(key))
		var id := String(want.get("id", key))
		if not unfit.has(id):
			unfit.append(id)
	var size := grid_size()
	return {
		"ok": unfit.is_empty(),
		"rig": current_rig(),
		"cols": size.x,
		"rows": size.y,
		"carried": carried,
		"stashed": stashed,
		"unfit": unfit,
		"unfit_keys": unfit_keys(),
		"stashed_keys": stash_ids(),
		"changed": bool(done.get("changed", false)),
	}


func grid_dict() -> Dictionary:
	var pieces: Dictionary = {}
	for k in _pieces.keys():
		var p: Dictionary = _pieces[k]
		if _wanted(String(k)).is_empty():
			continue
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		pieces[String(k)] = {
			"cell": [cell.x, cell.y],
			"rot": posmod(int(p.get("rot", 0)), 2),
			"id": String(p.get("id", k)),
			"kind": String(p.get("kind", "general")),
			"w": int(p.get("base_w", 1)),
			"h": int(p.get("base_h", 1)),
		}
	return {
		"rig": current_rig(),
		"cols": grid_size().x,
		"rows": grid_size().y,
		"pieces": pieces,
		"stash": stash_ids(),
	}


func load_grid_dict(raw: Variant) -> void:
	_pieces.clear()
	_stash.clear()
	if typeof(raw) != TYPE_DICTIONARY:
		_rig_id = "rig_none"
		reconcile()
		return
	var data: Dictionary = raw
	var rig := String(data.get("rig", "rig_none"))
	_rig_id = rig if RIG_TEMPLATES.has(rig) else "rig_none"
	var pieces: Variant = data.get("pieces", {})
	if typeof(pieces) == TYPE_DICTIONARY:
		var pd: Dictionary = pieces
		for k in pd.keys():
			if typeof(pd[k]) != TYPE_DICTIONARY:
				continue
			var e: Dictionary = pd[k]
			var carr: Variant = e.get("cell", [])
			if typeof(carr) != TYPE_ARRAY or (carr as Array).size() != 2:
				continue
			var arr: Array = carr
			var key := String(k)
			if not key.begins_with("att:") and not key.begins_with("optic:") \
					and not key.begins_with("mag:") and not key.begins_with("shell:") \
					and not key.begins_with("gun:"):
				key = canonical(key)
			_pieces[key] = {
				"cell": Vector2i(int(arr[0]), int(arr[1])),
				"rot": posmod(int(e.get("rot", 0)), 2),
			}
	var stash: Variant = data.get("stash", [])
	if typeof(stash) == TYPE_ARRAY:
		for k in (stash as Array):
			var sk := String(k)
			if not sk.begins_with("att:") and not sk.begins_with("optic:") \
					and not sk.begins_with("mag:") and not sk.begins_with("shell:") \
					and not sk.begins_with("gun:"):
				sk = canonical(sk)
			_stash[sk] = true
	# 保存的格子若因模板/尺码变化失效，reconcile 会重排或归入 unfit。
	reconcile()


func save_grid(path: String) -> bool:
	if path == "":
		return false
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify({"version": 2, "grid": grid_dict()}))
	f.close()
	return true


func load_grid(path: String) -> bool:
	if path == "" or not FileAccess.file_exists(path):
		return false
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return false
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return false
	var data: Dictionary = parsed
	if data.has("grid"):
		load_grid_dict(data.get("grid"))
		return true
	if data.has("rig") or data.has("pieces"):
		load_grid_dict(data)
		return true
	return false
