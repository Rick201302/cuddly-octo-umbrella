class_name GearDamage
extends RefCounted

## 敌人物品的损坏词条：同一种东西从尸体上扒下来，按损坏程度打折扣。
##
## 三档固定（文档 17.14 原值）：完好 1.0 / 磕碰 0.55 / 残破 0.2，抽取概率 40% / 40% / 20%。
## 玩家的出发点是「效果随损坏程度大幅衰减」，所以 0.2 这一档基本只能拆零件。
## 词条只影响「效果」，不影响「价格」——价格另有 TORN_PRICE 折价，免得一把残枪卖成新枪价。

const INTACT := "intact"
const WORN := "worn"
const BROKEN := "broken"
const TIERS := [INTACT, WORN, BROKEN]
const TIER_NAMES := {"intact": "完好", "worn": "磕碰", "broken": "残破"}
## 效果倍率：医疗的治疗量、枪械的精度与可靠性、护甲的防护值都乘这个。
const EFFECT := {"intact": 1.0, "worn": 0.55, "broken": 0.2}
## 卖出 / 折价系数：残破的东西还能当零件折点钱，但远低于完好。
const PRICE := {"intact": 1.0, "worn": 0.5, "broken": 0.2}
const CHANCE := [0.40, 0.40, 0.20]
const CHANCE_PERCENT := [40, 40, 20]


static func tier_name(id: String) -> String:
	return String(TIER_NAMES.get(id, id))


static func effect_mult(id: String) -> float:
	return float(EFFECT.get(id, 1.0))


static func price_mult(id: String) -> float:
	return float(PRICE.get(id, 1.0))


## 按概率抽一档：rng 传 null 就用全局随机。
static func roll(rng: RandomNumberGenerator = null) -> String:
	var r := rng.randf() if rng != null else randf()
	var acc := 0.0
	for i in TIERS.size():
		acc += float(CHANCE[i])
		if r < acc:
			return String(TIERS[i])
	return BROKEN


## 一件物品最终的效果值：原值 × 损坏倍率，四舍五入到整数。
static func scaled(value: float, tier: String) -> float:
	return value * effect_mult(tier)


## 界面文案：「绷带 · 磕碰（效果 55%）」。
static func label(item_name: String, tier: String) -> String:
	if tier == "" or tier == INTACT:
		return item_name
	return "%s · %s（效果 %d%%）" % [item_name, tier_name(tier),
		int(round(effect_mult(tier) * 100.0))]


## 一行汇总文案，给物品详情用：效果与折价一起说清楚。
static func detail_text(tier: String) -> String:
	if tier == "":
		return ""
	return "损坏：%s ｜ 效果 %d%% ｜ 折价 %d%%" % [tier_name(tier),
		int(round(effect_mult(tier) * 100.0)), int(round(price_mult(tier) * 100.0))]
