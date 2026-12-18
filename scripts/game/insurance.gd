extends RefCounted

## INS 保险：出战前买本局的保单，结算时自动理赔。
## 只保财产损失，不保输赢：活着回来一分不赔，死了也不赔你少赚的钱。
##
## 每局最多买两张；幕一收尾（第 10 张主线合同打完）之后才在桌面上出现。
## 不覆盖租来的枪本体：租的是公司的东西，丢了本来就不该赔。

const MAX_PER_RUN := 2
## 幕一收尾 = 第 10 张合同完成。
const UNLOCK_AFTER := 10
## 装备险单局赔付上限。
const GEAR_CLAIM_CAP := 3000
## 连续没死一局，下一局保费降 2%，最低六折。
const STREAK_STEP := 0.02
const STREAK_FLOOR := 0.6
## 塔科夫式装备返还险：阵亡后延迟 1 局把被保枪械/配件原物送回物资库。
## 与上面五张现金合同险并存；每局最多 1 张（不占 MAX_PER_RUN 的现金险名额）。
const EQUIPMENT_MAX_PER_RUN := 1
## 保费 = 被保物品总价值 × 10%（再乘无理赔折扣）。
const EQUIPMENT_RATE := 0.10
## 单局可保物品件数上限（枪 + 配件合计），防止一单保下整个军火库。
const EQUIPMENT_ITEM_CAP := 12
## 死亡后隔几局结算返还：1 = 下一次合同结算时到货。
const EQUIPMENT_RETURN_DELAY := 1

## 保单表。rate = 按标的价值抽的比例；flat = 固定保费。
## claim_rate/claim_cap 只在理赔时用，避免结算里散落魔法数。
const POLICIES := [
	{
		"id": "deposit", "name": "押金险", "rate": 0.08,
		"claim_rate": 0.70, "claim_cap": 0,
		"detail": "阵亡被没收的押金赔七成",
	},
	{
		"id": "gear", "name": "装备险", "rate": 0.12,
		"claim_rate": 0.60, "claim_cap": GEAR_CLAIM_CAP,
		"detail": "阵亡时自带的弹药与医疗赔六成，单局上限 $3,000",
	},
	{
		"id": "liability", "name": "责任险", "flat": 80,
		"claim_rate": 1.0, "claim_cap": 0,
		"detail": "阵亡后抵掉这次公司追责",
	},
	{
		"id": "contract", "name": "合同违约险", "rate": 0.15,
		"claim_rate": 1.0, "claim_cap": 0,
		"detail": "合同失败不计次数，同一张可免费重打一次",
	},
	{
		"id": "medical", "name": "医疗险", "flat": 120,
		"claim_rate": 0.60, "claim_cap": 600,
		"detail": "带伤回基地的治疗费报六成，单局上限 $600",
	},
	{
		"id": "equipment", "name": "装备返还险", "rate": EQUIPMENT_RATE,
		"claim_rate": 1.0, "claim_cap": 0,
		"detail": "阵亡后被保的枪械与配件延迟 1 局原物返还到物资库（每局限 %d 件）" % EQUIPMENT_ITEM_CAP,
	},
]


static func policy(id: String) -> Dictionary:
	for raw in POLICIES:
		if String(raw.get("id", "")) == id:
			return raw
	return {}


static func policy_name(id: String) -> String:
	return String(policy(id).get("name", id))


static func has(id: String) -> bool:
	return not policy(id).is_empty()


## 无理赔折扣：连续活下来的局数越多越便宜，最低六折。
static func streak_mult(streak: int) -> float:
	return maxf(STREAK_FLOOR, 1.0 - maxi(0, streak) * STREAK_STEP)


## 一张保单的保费。deposit/gear_value/pay 都传 0 时只有固定保费那一档有值。
## equipment_value 是装备返还险的标的（被保枪械+配件总价值），旧调用方不传按 0。
static func premium(id: String, deposit: int, gear_value: int, pay: int, streak := 0, equipment_value := 0) -> int:
	var def := policy(id)
	if def.is_empty():
		return 0
	var mult := streak_mult(streak)
	var raw := 0.0
	if def.has("flat"):
		raw = float(def.get("flat", 0))
	else:
		var basis := 0.0
		match id:
			"deposit":
				basis = float(maxi(deposit, 0))
			"gear":
				basis = float(maxi(gear_value, 0))
			"contract":
				basis = float(maxi(pay, 0))
			"equipment":
				basis = float(maxi(equipment_value, 0))
		raw = basis * float(def.get("rate", 0.0))
	return int(round(raw * mult))


## 一整组保单的保费合计。
static func total_premium(ids: Array, deposit: int, gear_value: int, pay: int, streak := 0, equipment_value := 0) -> int:
	var total := 0
	for raw_id in ids:
		total += premium(String(raw_id), deposit, gear_value, pay, streak, equipment_value)
	return total


## 理赔金额：只对押金险与装备险有现金赔付，其余两张按规则免掉损失。
static func claim(id: String, basis: int) -> int:
	var def := policy(id)
	if def.is_empty():
		return 0
	var amount := int(round(float(maxi(basis, 0)) * float(def.get("claim_rate", 0.0))))
	var cap := int(def.get("claim_cap", 0))
	if cap > 0:
		amount = mini(amount, cap)
	return maxi(amount, 0)
