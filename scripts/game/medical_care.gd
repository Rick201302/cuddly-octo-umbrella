extends RefCounted

## 战伤：撤离时没处理的黑肢、骨折带回基地，下一局开局就带着。
## 基地医疗室（基地右墙的药柜）花钱当场治好——按快节奏设计，不拖读条。
## 免费治疗占掉一个责任账单周期，等于用时间换钱。

## 部位名字：只列会变成战伤的部位（头/胸打空是当场死亡，不会走到这里）。
const ZONE_NAMES := {
	"arm_l": "左臂",
	"arm_r": "右臂",
	"leg_l": "左腿",
	"leg_r": "右腿",
	"abdomen": "腹部",
}

const KIND_NAMES := {
	"black": "黑肢",
	"fracture": "骨折",
}

## 治疗价：黑肢贵、骨折便宜，腹部最贵。数字跟整备费/佣金同量级，一局打回来能治。
const PRICE := {
	"black": {"arm_l": 420, "arm_r": 420, "leg_l": 520, "leg_r": 520, "abdomen": 900},
	"fracture": {"leg_l": 260, "leg_r": 260},
}

## 一次最多带几条伤：再多也没意义，反正都要回医疗室。
const MAX_INJURIES := 4

## 免费治疗占掉几个账单周期。
const FREE_PERIODS := 1


static func zone_name(zone: String) -> String:
	return String(ZONE_NAMES.get(zone, zone))


static func kind_name(kind: String) -> String:
	return String(KIND_NAMES.get(kind, kind))


static func label(inj: Dictionary) -> String:
	return "%s%s" % [zone_name(String(inj.get("zone", ""))), kind_name(String(inj.get("kind", "")))]


static func price_of(inj: Dictionary) -> int:
	var table: Dictionary = PRICE.get(String(inj.get("kind", "")), {})
	return int(table.get(String(inj.get("zone", "")), 0))


## 一组伤的打包价：医疗险按这个金额算报销基数。
static func quote(list: Array) -> int:
	var total := 0
	for inj in list:
		if inj is Dictionary:
			total += price_of(inj)
	return total


## 这些伤下一局怎么落到玩家身上：黑肢把部位耐久清零，骨折直接标记骨折。
static func apply_to(player: Node, list: Array) -> void:
	if player == null:
		return
	var parts: Variant = player.get("part_hp")
	if not (parts is Dictionary):
		parts = {}
	var has_part := not (parts as Dictionary).is_empty()
	for inj in list:
		if not (inj is Dictionary):
			continue
		var zone := String((inj as Dictionary).get("zone", ""))
		var kind := String((inj as Dictionary).get("kind", ""))
		if kind == "black" and has_part:
			(parts as Dictionary)[zone] = 0.0
		elif kind == "fracture":
			player.set("fracture", true)
			player.set("_leg_damage_total", 80.0)
