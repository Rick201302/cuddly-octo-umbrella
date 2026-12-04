extends RefCounted

## 子弹距离伤害衰减（静态工具类，不要 new 出来用）。
##
## 为什么需要：口径基础伤害（Items.CALIBERS）是一发"贴脸打裸身"的数值。
## 真实弹头飞出去会掉存能，掉多少取决于弹头质量、初速和弹道系数 ——
## 5.56 在 300 米外还有效，9×19 打 100 米几乎没杀伤，12ga 鹿弹出了院子就散了。
##
## 模型（三句话）：
##   1) 每个口径一条曲线：`near` 以内满伤，`near`→`far` 线性掉到 `floor` 倍，
##      `far` 之外维持 `floor`（子弹再远也不会"反向加血"，但也不会归零）。
##   2) 掉伤速度按 0.85 次幂放缓前段，让"中距离还能打"的手感保留。
##      （纯线性会让 100 米的 5.56 掉掉得比实战更狠）
##   3) 弹种再修 floor：钢芯/钨芯穿甲弹初速高、存能好，远距多留 2~8%；
##      空尖/软尖弹靠速度扩张，远距少留 6~9%；12ga 独头弹单独用步枪型曲线。
##
## 参数依据（弹头质量 / 初速取自 RecoilModel.CARTRIDGES，有效射程取公开标称值）：
##   127x99 15500J 级反器材，有效射程 >1km  → near 100 / far 700 / floor 0.86
##   7.62×54R、7.62×51 全威力，有效 600m 上下 → 75/520/0.75、70/480/0.72
##   7.62×39 重弹低速，有效 300m 上下        → 50/320/0.70
##   5.56/5.45 小口径高速，有效 300~400m     → 60/340/0.60、45/300/0.58
##   9mm/45ACP 手枪弹，有效 50m 上下         → 10/90 与 10/85
##   4.6×30 PDW 小弹头，远距存能最差         → 15/110/0.42
##   .50 AE 大口径手枪弹，存能好于 9mm       → 20/140/0.55
##   12ga 00 鹿弹，有效 25m 上下             → 4/30/0.20
##
## 用法：伤害 = 口径基础伤害 × 弹药倍率 × 枪管倍率 × damage_scale
##              × Ballistics.distance_mult(caliber_id, ammo_id, 命中距离)

## 每个口径的衰减曲线。键与 Items.CALIBERS 的键一一对应。
const CALIBER_CURVES := {
	"9mm": {"near": 10.0, "far": 90.0, "floor": 0.45},
	"45": {"near": 10.0, "far": 85.0, "floor": 0.50},
	"46": {"near": 15.0, "far": 110.0, "floor": 0.42},
	"50ae": {"near": 20.0, "far": 140.0, "floor": 0.55},
	"12ga": {"near": 4.0, "far": 30.0, "floor": 0.20},
	"556": {"near": 60.0, "far": 340.0, "floor": 0.60},
	"545": {"near": 45.0, "far": 300.0, "floor": 0.58},
	"762x39": {"near": 50.0, "far": 320.0, "floor": 0.70},
	"762x51": {"near": 70.0, "far": 480.0, "floor": 0.72},
	"762x54r": {"near": 75.0, "far": 520.0, "floor": 0.75},
	"127x99": {"near": 100.0, "far": 700.0, "floor": 0.86},
}

## 找不到口径时的兜底：一把"差不多 7.62"的枪，避免新口径没登记就变成无衰减。
const DEFAULT_CURVE := {"near": 40.0, "far": 260.0, "floor": 0.60}

## 12ga 独头弹：单颗重弹丸，射程约鹿弹的 6 倍，近似按 5.56 的曲线走。
const SLUG_CURVE := {"near": 30.0, "far": 200.0, "floor": 0.60}

## 前段掉伤放缓的指数：1.0 是纯线性，0.85 让 1/3 射程处只掉约两成。
const CURVE_EXPONENT := 0.85

## 弹种最低保留修正的上限：穿甲/空尖最多各挪 8%。
const PEN_KEEP_SCALE := 0.16
const SOFT_LOSS_SCALE := 0.35


## 取某口径/弹种的衰减曲线。独头弹单独一条。
static func curve_for(caliber_id: String, ammo_id: String) -> Dictionary:
	if caliber_id == "12ga" and is_slug(ammo_id):
		return SLUG_CURVE
	var curve: Dictionary = CALIBER_CURVES.get(caliber_id, {})
	if curve.is_empty():
		return DEFAULT_CURVE
	return curve


## 12ga 独头弹在 AMMO_DEFS 里用 pellets = 1 标记（鹿弹是 9 颗）。
static func is_slug(ammo_id: String) -> bool:
	var def: Dictionary = Items.ammo_def(ammo_id)
	if def.is_empty():
		return false
	return int(def.get("pellets", -1)) == 1


## 弹种对"最低保留比例"的修正：
##   穿甲弹（armor_pen > 0，钢芯/钨芯）初速高、存能好 → floor 更大；
##   空尖/软尖（damage_mult > 1.15 且不穿甲）靠速度扩张 → floor 更小。
static func ammo_keep_fix(ammo_id: String) -> float:
	var def: Dictionary = Items.ammo_def(ammo_id)
	if def.is_empty():
		return 0.0
	var pen := float(def.get("armor_pen", 0.0))
	var mult := float(def.get("damage_mult", 1.0))
	var fix := 0.0
	if pen > 0.0:
		fix += minf(pen, 0.5) * PEN_KEEP_SCALE
	if mult > 1.15 and pen < 0.05:
		fix -= minf(mult - 1.15, 0.25) * SOFT_LOSS_SCALE
	return fix


## 这一发在距离 dist（米，沿弹道飞行距离）上的伤害倍率，1.0 = 满伤。
## 近距离直接返回 1.0（不走曲线），远距离封顶到 floor'。
static func distance_mult(caliber_id: String, ammo_id: String, dist: float) -> float:
	var curve := curve_for(caliber_id, ammo_id)
	var near := float(curve["near"])
	var far := maxf(float(curve["far"]), near + 1.0)
	var keep := clampf(float(curve["floor"]) + ammo_keep_fix(ammo_id), 0.08, 0.95)
	if dist <= near:
		return 1.0
	var t := clampf((dist - near) / (far - near), 0.0, 1.0)
	return clampf(1.0 - (1.0 - keep) * pow(t, CURVE_EXPONENT), 0.05, 1.0)


## 某个口径"掉到一半伤害"的距离（米），给界面/探针展示用。
## 若该口径的最低保留比例本身就不低于 50%（全威力步枪弹），
## 曲线永远到不了半伤，返回 -1 —— 不要拿 far 冒充。
static func half_damage_distance(caliber_id: String, ammo_id := "") -> float:
	var curve := curve_for(caliber_id, ammo_id)
	var near := float(curve["near"])
	var far := maxf(float(curve["far"]), near + 1.0)
	var keep := clampf(float(curve["floor"]) + ammo_keep_fix(ammo_id), 0.08, 0.95)
	if keep >= 0.5 - 0.0001:
		return -1.0
	# 1 - (1-keep)*t^e = 0.5  →  t = (0.5/(1-keep))^(1/e)
	var ratio := clampf(0.5 / (1.0 - keep), 0.0, 1.0)
	var t := pow(ratio, 1.0 / CURVE_EXPONENT)
	return near + (far - near) * t
