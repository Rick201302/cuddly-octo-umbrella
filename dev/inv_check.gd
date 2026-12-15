extends Node
## 库存后端自检：模型不变式、老接口兼容、容量口径、序列化往返。
## 跑法：godot --headless --path . res://dev/inv_check.tscn

const ItemsScript := preload("res://scripts/game/items.gd")
const InventoryModelScript := preload("res://scripts/game/inventory_model.gd")

var _failed := 0
var _passed := 0


func _ready() -> void:
	GameState.skip_save_load = true
	await get_tree().process_frame
	_check_dedup()
	_check_take_broken_first()
	_check_no_phantom_tier()
	_check_set_count()
	_check_ammo_canonical()
	_check_invariant()
	_check_weight()
	_check_orphan()
	_check_serialize()
	_check_clear_loose_ammo()
	_check_deathmatch_reset()
	_check_pawn_listing()
	_check_model_direct()
	_check_save_tiers()
	print("INV: 通过=%d" % _passed)
	print("INV: 失败=%d" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)


func _expect(label: String, ok: bool, actual: Variant = null) -> void:
	if ok:
		_passed += 1
		return
	_failed += 1
	print("INV: 失败 %s（%s）" % [label, str(actual)])


func _reset() -> void:
	GameState.inventory.clear()
	GameState._damaged_counts.clear()
	GameState._run_loot.clear()
	GameState.career_run_loot = 0


## 同一物品从多个来源进包（旧弹药 id + 真实弹种、多次拾取）只能记成一堆。
func _check_dedup() -> void:
	_reset()
	GameState.add_item("ammo_m855", 10)
	GameState.add_item("ammo_556_m855", 5)
	_expect("旧弹药 id 与真实弹种并成一堆", GameState.inventory.size() == 1, GameState.inventory.keys())
	_expect("并堆后件数=15", GameState.item_count("ammo_m855") == 15, GameState.item_count("ammo_m855"))
	GameState.add_item("bandage", 2)
	GameState.add_item("bandage", 3)
	_expect("多来源不产生重复堆", GameState.inventory.size() == 2, GameState.inventory.keys())
	_expect("多来源件数累加到 5", GameState.item_count("bandage") == 5, GameState.item_count("bandage"))


## 取用顺序：残破 → 磕碰 → 完好。
func _check_take_broken_first() -> void:
	_reset()
	GameState.add_item("bandage", 3)
	GameState._damaged_counts = {"broken": {"bandage": 1}, "worn": {"bandage": 1}}
	_expect("写入档位后仍保有 3 件", GameState.item_count("bandage") == 3, GameState.item_count("bandage"))
	_expect("先取最破的一件", GameState.take_item_for_use("bandage") == "broken", GameState.damaged_counts_of("bandage"))
	_expect("再取磕碰的那件", GameState.take_item_for_use("bandage") == "worn", GameState.damaged_counts_of("bandage"))
	_expect("最后才是完好件（返回空串）", GameState.take_item_for_use("bandage") == "", GameState.take_item_for_use("bandage"))
	_expect("取完三件后库存归零", GameState.item_count("bandage") == 0, GameState.item_count("bandage"))


## 缺陷 D1：直接扣件（装弹/丢弃/结算）不走 take_item_for_use，
## 以前只改件数不清档位，留下"件数 0、残破 1"的幻影残破件。
func _check_no_phantom_tier() -> void:
	_reset()
	GameState.add_item("bandage", 3)
	GameState._damaged_counts = {"broken": {"bandage": 1}}
	GameState.remove_item("bandage", 3)
	_expect("直接扣件后不留幻影残破", GameState.damaged_counts_of("bandage").is_empty(), GameState.damaged_counts_of("bandage"))
	GameState.add_item("bandage", 1)
	_expect("后买的完好品不会被当成残破件", GameState.take_item_for_use("bandage") == "", GameState.damaged_counts_of("bandage"))


## 缺陷 D2：部署按购买数量覆盖库存时，档位要跟着收口。
func _check_set_count() -> void:
	_reset()
	GameState.add_item("bandage", 2)
	GameState._damaged_counts = {"broken": {"bandage": 2}}
	GameState.set_item_count("bandage", 0)
	_expect("覆盖成 0 时档位一起清", GameState.item_count("bandage") == 0 and GameState.damaged_counts_of("bandage").is_empty(),
		[GameState.item_count("bandage"), GameState.damaged_counts_of("bandage")])
	GameState.set_item_count("bandage", 2)
	_expect("覆盖数量不做累加", GameState.item_count("bandage") == 2, GameState.item_count("bandage"))


## 缺陷 D3：合并旧弹药 id 时档位也要跟着搬，pawn_listing 的完好件数才不会算成负数。
func _check_ammo_canonical() -> void:
	_reset()
	GameState.inventory["ammo_m43"] = 20
	GameState._damaged_counts["broken"] = {"ammo_m43": 5}
	GameState.normalize_ammo_stacks()
	_expect("旧弹药 id 合并成真实弹种", GameState.item_count("ammo_762x39_m43") == 20 and not GameState.inventory.has("ammo_m43"),
		GameState.inventory.keys())
	_expect("合并时档位一起搬过去", int(GameState.damaged_counts_of("ammo_762x39_m43").get("broken", 0)) == 5,
		GameState.damaged_counts_of("ammo_762x39_m43"))


## 不变式：任何 id 的档位之和不得超过件数。
func _check_invariant() -> void:
	var bad: Array = []
	for raw_id in GameState.inventory.keys():
		var id := String(raw_id)
		var total := 0
		for n in GameState.damaged_counts_of(id).values():
			total += int(n)
		if total > GameState.item_count(id):
			bad.append("%s: 档位 %d > 件数 %d" % [id, total, GameState.item_count(id)])
	_expect("档位总和不超过件数", bad.is_empty(), bad)


## 缺陷 D6：以前容量口径分裂，弹药/配件/医疗各算各的，配件一件都不计。
func _check_weight() -> void:
	_reset()
	GameState.add_item("bandage", 2)
	GameState.add_item("ammo_556_m855", 100)
	var per_bandage := float(ItemsScript.item("bandage").get("weight", 0.0))
	var per_round := ItemsScript.ammo_weight("ammo_556_m855")
	var weight: float = GameState.inventory_weight_kg()
	var expected := per_bandage * 2.0 + per_round * 100.0
	_expect("背包重量把弹药算进去", absf(weight - expected) < 0.001, [weight, expected])
	_expect("弹药单发重量不为零", per_round > 0.0, per_round)
	var report: Dictionary = GameState.inventory_report()
	_expect("快照里弹药发数=100", int(report.get("ammo_rounds", 0)) == 100, report.get("ammo_rounds"))
	_expect("快照里堆数=2", int(report.get("stacks", 0)) == 2, report.get("stacks"))


## 缺陷 D8：目录里查不到的孤儿 id 会进 inventory.size()，但网格里显示不出来。
func _check_orphan() -> void:
	_reset()
	GameState.add_item("bandage", 1)
	GameState.inventory["ghost_item_xyz"] = 2
	_expect("孤儿 id 不计入可显示堆数", GameState.inventory_stack_count() == 1, GameState.inventory_stack_count())
	var orphans: Array = GameState.inventory_report().get("orphans", [])
	_expect("快照能点名孤儿 id", orphans.has("ghost_item_xyz"), orphans)


## 缺陷 D4：网络状态以前只带件数，档位在同步/存读后全丢。
func _check_serialize() -> void:
	_reset()
	GameState.add_item("bandage", 2)
	GameState._damaged_counts = {"broken": {"bandage": 1}}
	GameState.add_item("ammo_556_m855", 30)
	var snap: Dictionary = GameState.serialize_player_state()
	_expect("网络快照带上损坏档位", snap.has("damaged_counts"), snap.keys())
	_reset()
	GameState.apply_player_state(snap)
	_expect("读回件数一致", GameState.item_count("bandage") == 2 and GameState.item_count("ammo_556_m855") == 30,
		[GameState.item_count("bandage"), GameState.item_count("ammo_556_m855")])
	_expect("读回档位一致", int(GameState.damaged_counts_of("bandage").get("broken", 0)) == 1,
		GameState.damaged_counts_of("bandage"))
	GameState.apply_player_state({"version": 1, "inventory": {"bandage": 1}})
	_expect("旧快照没有档位字段也能读", GameState.item_count("bandage") == 1 and GameState._damaged_counts.is_empty(),
		[GameState.item_count("bandage"), GameState._damaged_counts])


func _check_clear_loose_ammo() -> void:
	_reset()
	GameState.add_item("ammo_556_m855", 20)
	GameState._damaged_counts = {"worn": {"ammo_556_m855": 4}}
	GameState.add_item("bandage", 1)
	GameState.clear_loose_ammo()
	_expect("退弹只清弹药", GameState.item_count("ammo_556_m855") == 0 and GameState.item_count("bandage") == 1,
		[GameState.item_count("ammo_556_m855"), GameState.item_count("bandage")])
	_expect("清弹药不留孤儿档位", GameState._damaged_counts.is_empty(), GameState._damaged_counts)


## 缺陷 D5：死斗复位原来只清 inventory，档位跨局残留会污染下一次生涯。
func _check_deathmatch_reset() -> void:
	_reset()
	GameState.add_item("bandage", 2)
	GameState._damaged_counts = {"broken": {"bandage": 1}}
	GameState.reset_deathmatch_loadout()
	_expect("死斗复位清空库存", GameState.inventory.is_empty(), GameState.inventory.keys())
	_expect("死斗复位清空档位", GameState._damaged_counts.is_empty(), GameState._damaged_counts)


## 缺陷 D9：完好件数由"总数 - 各档之和"推算，档位残留会算成负数。
func _check_pawn_listing() -> void:
	_reset()
	GameState.add_item("bandage", 3)
	GameState._damaged_counts = {"broken": {"bandage": 1}}
	var listing: Array = GameState.pawn_listing()
	_expect("寄卖清单列出 bandage", listing.size() == 1, listing.size())
	if listing.size() == 1:
		var row: Dictionary = listing[0]
		var tiers: Dictionary = row.get("tiers", {})
		_expect("完好件数 = 总数 - 各档", int(tiers.get("intact", 0)) == 2, tiers)
		_expect("完好件数不为负", int(tiers.get("intact", 0)) >= 0, tiers)


## 存档侧：损坏档位要读写往返，且坏档位名被丢弃。
func _check_save_tiers() -> void:
	_reset()
	GameState.add_item("bandage", 3)
	var parsed: Dictionary = SaveSystem.call("_read_tier_dict", {
		"damaged_counts": {"broken": {"bandage": 2.0}, "bogus": {"bandage": 9}},
	}, "damaged_counts")
	_expect("读档只收三个合法档位", parsed.size() == 1 and int(parsed["broken"]["bandage"]) == 2, parsed)
	GameState.restore_damaged_counts(parsed)
	_expect("恢复档位后取件先取残破", String(GameState.take_item_for_use("bandage")) == "broken",
		GameState._damaged_counts)
	GameState.restore_damaged_counts({"broken": {"bandage": 99}})
	_expect("超额档位被截到库存件数",
		int(GameState._damaged_counts.get("broken", {}).get("bandage", 0)) == GameState.item_count("bandage"),
		GameState._damaged_counts)


## 模型自身（不经 GameState）也要守住同一套不变式。
func _check_model_direct() -> void:
	var model = InventoryModelScript.new()
	var key := String(model.add("ammo_m855", 4))
	_expect("模型自身归一化旧弹药 id", key == "ammo_556_m855", key)
	model.add_with_tier("bandage", 3, "worn")
	_expect("模型取件先取残破", String(model.take_damaged_first("bandage")) == "worn" and int(model.count("bandage")) == 2,
		[model.count("bandage"), model.tier_counts_of("bandage")])
	var saved: Dictionary = model.to_dict()
	var restored = InventoryModelScript.new()
	restored.load_dict(saved)
	_expect("模型存读往返保留档位", int(restored.tier_count("bandage", "worn")) == 2 and int(restored.count("bandage")) == 2,
		restored.to_dict())
	model.set_count("bandage", 0)
	_expect("模型覆盖为 0 清档位", model.tier_counts_of("bandage").is_empty(), model.tier_counts_of("bandage"))
	var legacy = InventoryModelScript.new()
	legacy.load_dict({"ammo_m43": 7})
	_expect("模型能读老存档的裸计数", int(legacy.count("ammo_762x39_m43")) == 7, legacy.to_dict())
