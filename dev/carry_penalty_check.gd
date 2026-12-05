extends Node

## 一次性自检：投掷物负重 / 携带物人机功效惩罚 / 胸挂医疗位扩容。
## 用法: godot --headless --path . res://dev/carry_penalty_check.tscn

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	_check_throwable_weights()
	_check_throwable_load()
	_check_ergo_penalty()
	_check_medical_capacity()
	print("CARRY: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fail += 1
	print("%s %s" % ["OK " if ok else "失败", label])


## 清空这一趟的携带物，只留一副轻型胸挂做基准。
func _reset_carry() -> void:
	for raw_id in GameState.THROWABLE_IDS:
		GameState.deployed_throwables[String(raw_id)] = 0
	for raw_id in GameState.MEDICAL_IDS:
		GameState.deployed_medical[String(raw_id)] = 0
	for raw_id in GearDefs.equipment_ids():
		GameState.set_item_count(String(raw_id), 0)
	for raw_id in GearDefs.deployable_ids():
		GameState.set_item_count(String(raw_id), 0)
	GameState.set_rig("rig_light")


## 四种投掷物都必须有重量，否则带满也不吃负重。
func _check_throwable_weights() -> void:
	for raw_id in GameState.THROWABLE_IDS:
		var id := String(raw_id)
		var weight := float(Items.consumable(id).get("weight", 0.0))
		_check("投掷物 %s 有重量" % id, weight > 0.0)
	_check("手雷比闪光弹重",
			float(Items.consumable("grenade").get("weight", 0.0))
			> float(Items.consumable("flash").get("weight", 0.0)))
	_check("烟雾弹比手雷重",
			float(Items.consumable("smoke").get("weight", 0.0))
			> float(Items.consumable("grenade").get("weight", 0.0)))


## 投掷物件数直接进总负重，进而压低走/冲刺倍率。
func _check_throwable_load() -> void:
	_reset_carry()
	# 先卸掉插板和身上的弹药，让基准重量落在"没到惩罚下限"的区间，
	# 否则默认配装已经压到 0.62/0.5 封底，再加重也看不出差别。
	GameState.carried_ammo_weight = 0.0
	GameState.set_plate_parts([])
	var lo := GameState.player_loadout
	_check("空投掷物重量 0", is_zero_approx(GameState.throwable_carry_weight()))
	var base_weight := lo.total_weight()
	var base_walk := lo.armor_penalty()
	var base_sprint := lo.sprint_penalty()
	GameState.deployed_throwables["grenade"] = 4
	var carry := GameState.throwable_carry_weight()
	_check("4 颗手雷 1.6kg", is_equal_approx(carry, 1.6))
	_check("总负重增加了 1.6kg", is_equal_approx(lo.total_weight() - base_weight, 1.6))
	# 手雷带满 20 颗（8kg）才一定能把基准 4kg 顶穿，4 颗时可能还不到惩罚线。
	GameState.deployed_throwables["grenade"] = 20
	_check("20 颗手雷 8kg", is_equal_approx(GameState.throwable_carry_weight(), 8.0))
	_check("走路倍率下降（%.2f -> %.2f，总重 %.1fkg）" % [
			base_walk, lo.armor_penalty(), lo.total_weight()],
			lo.armor_penalty() < base_walk)
	_check("冲刺倍率下降（%.2f -> %.2f）" % [base_sprint, lo.sprint_penalty()],
			lo.sprint_penalty() < base_sprint)
	GameState.deployed_throwables["grenade"] = 4
	GameState.deployed_throwables["smoke"] = 4
	GameState.deployed_throwables["flash"] = 1
	_check("换个组合重量继续累加", GameState.throwable_carry_weight() > 3.0)
	GameState.deployed_throwables["grenade"] = 0
	GameState.deployed_throwables["smoke"] = 0
	GameState.deployed_throwables["flash"] = 0
	_check("清空后重量归零", is_zero_approx(GameState.throwable_carry_weight()))


## 人机功效惩罚：胸挂定额、特殊物品定额、负重线性项都要生效，且压到 45% 封顶。
func _check_ergo_penalty() -> void:
	_reset_carry()
	var lo := GameState.player_loadout
	GameState.set_rig("rig_none")
	var pen_none := lo.ergo_penalty()
	_check("无胸挂人机功效倍率 1.0 左右", lo.ergo_mult() <= 1.0 and lo.ergo_mult() > 0.8)
	GameState.set_rig("rig_light")
	var pen_light := lo.ergo_penalty()
	_check("轻型胸挂有 3% 人机功效惩罚", pen_light > pen_none)
	GameState.set_rig("rig_heavy")
	var pen_heavy := lo.ergo_penalty()
	_check("重型胸挂比轻型更钝", pen_heavy > pen_light)
	_check("重型胸挂扣得比 10% 多（定额+重量）", pen_heavy >= 0.10)

	GameState.set_rig("rig_light")
	var pen_rig := lo.ergo_penalty()
	GameState.set_item_count("ballistic_shield", 1)
	var pen_shield := lo.ergo_penalty()
	_check("盾牌再扣 18% 人机功效", pen_shield >= pen_rig + 0.17)
	GameState.set_item_count("ballistic_shield", 0)
	_check("卸下盾牌惩罚回落", is_equal_approx(lo.ergo_penalty(), pen_rig))

	GameState.set_item_count("bolt_cutter", 1)
	_check("断线钳也扣人机功效", lo.ergo_penalty() > pen_rig)
	GameState.set_item_count("bolt_cutter", 0)

	GameState.deployed_throwables["grenade"] = 8
	_check("八颗手雷连带拖慢抬手", lo.ergo_penalty() > pen_rig)
	GameState.deployed_throwables["grenade"] = 0

	# 三面盾牌 0.54 + 胸挂/负重，必须被 45% 上限截住，倍率停在 0.55。
	GameState.set_item_count("ballistic_shield", 3)
	_check("惩罚不超过 45%", lo.ergo_penalty() <= 0.4501)
	_check("倍率不低于 0.55", lo.ergo_mult() >= 0.5499)
	GameState.set_item_count("ballistic_shield", 0)
	_check("倍率始终在 [0.55, 1]", lo.ergo_mult() >= 0.55 and lo.ergo_mult() <= 1.0)


## 三种胸挂的医疗格位：14 / 32 / 56，且都能实打实塞进去。
func _check_medical_capacity() -> void:
	_check_rig_fields()
	GameState.set_rig("rig_none")
	_check("无胸挂 14 格", GameState.max_medical_carry() == 14)
	GameState.set_rig("rig_light")
	_check("轻型胸挂 32 格", GameState.max_medical_carry() == 32)
	GameState.set_rig("rig_heavy")
	_check("重型胸挂 56 格", GameState.max_medical_carry() == 56)

	GameState.set_rig("rig_light")
	for raw_id in GameState.MEDICAL_IDS:
		GameState.deployed_medical[String(raw_id)] = 0
	_check("轻型能塞 2 个血袋", GameState.set_medical_count("bloodbag", 2))
	_check("还剩 24 格", GameState.medical_carry_left() == 24)
	_check("还能塞 2 个急救包", GameState.set_medical_count("medkit", 2))
	_check("占用 14 格", GameState.medical_carry_used() == 14)
	_check("不超容量", GameState.medical_carry_used() <= GameState.max_medical_carry())

	GameState.set_rig("rig_heavy")
	for raw_id in GameState.MEDICAL_IDS:
		GameState.deployed_medical[String(raw_id)] = 0
	_check("重型能塞 10 个急救包", GameState.set_medical_count("medkit", 10))
	_check("重型还能塞 4 个血袋", GameState.set_medical_count("bloodbag", 4))
	_check("重型还能塞 10 条绷带", GameState.set_medical_count("bandage", 10))
	_check("重型占用 56 格", GameState.medical_carry_used() == 56)
	_check("重型格位正好用满", GameState.medical_carry_left() == 0)
	for raw_id in GameState.MEDICAL_IDS:
		GameState.deployed_medical[String(raw_id)] = 0


func _check_rig_fields() -> void:
	for raw_id in ["rig_none", "rig_light", "rig_heavy"]:
		var rig := Items.rig(String(raw_id))
		_check("胸挂 %s 带 ergo_penalty 字段" % raw_id, rig.has("ergo_penalty"))