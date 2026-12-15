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
	return {
		"items": _counts.duplicate(),
		"tiers": _tiers.duplicate(true),
	}


## 读回。兼容两种形状：本模型写的 {"items":..,"tiers":..}，以及老存档/网络的裸 {id: 件数}。
func load_dict(raw: Variant) -> void:
	clear()
	if typeof(raw) != TYPE_DICTIONARY:
		return
	var data: Dictionary = raw
	if data.has("items"):
		_load_counts(data.get("items"))
		_load_tiers(data.get("tiers"))
	else:
		_load_counts(data)
	normalize()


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
