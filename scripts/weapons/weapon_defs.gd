class_name WeaponDefs

## 二十把武器的静态定义：主武器 17 / 手枪 3。
## 主武器位合并了原来的主武器与副武器：步枪、冲锋枪、霰弹枪、轻机枪都归 "large"。
##
## 数值来源：
##   - 能在 SteelTide scripts/autoload/game_data.gd 的 WEAPONS 找到的，按转换规则搬过来；
##   - 找不到的型号按口径基准值 + 射速/MOA 推算，每条都标了出处。
## ar15 / smg / dmr / pistol 四个旧 id 继续保留（GameState 的
## DEFAULT_OPTICS / WEAPON_IDS 还在用），对应 M4A1 / MP5A3 / MK14 / M9，
## 手感数值随本轮后坐/价格统一调整。


## 部署台按这个顺序建区块：主武器 1 / 主武器 2 / 手枪位。
## 前两个区块都取 "large" 的全部武器，允许两把相同。
## HUD 的 "1 · 主武器 · M4A1" 也读 slot_label()，改这里一处全局生效。
const SLOT_ORDER := ["large", "sidearm"]
const SLOT_LABELS := {
	"large": "主武器",
	"sidearm": "手枪",
}

## firing_mode 只用于文案与 automatic 推导；真正决定能否连发的是 automatic。
## fire_interval 直接写死，避免"改射速"时和老枪的手感值互相覆盖。
## hip / ads 是腰射与举镜散布（弧度），reload 单位秒，range 单位米。
##
## ammo / caliber_id 是伤害链路的两个键：
##   - ammo      → Items.AMMO 的专属弹药，背包按它计数；
##   - caliber_id → Items.CALIBERS 的口径基础伤害。
## damage 字段已从 DATA 移除：现在伤害 = 口径基础 × 弹药类型 × 枪管 × scale，
## scale 按"目标击杀发数"给每把枪单独标定，不再维护每把枪一个孤立数字。
##
## TTK 目标（敌人 100 HP、无甲躯干、普通弹）：5.56/5.45 两发，7.62 一发
## （7.62x39 / 7.62x51 / 7.62x54R 同一档），9mm/.45 两发，4.6 三发，
## 12ga 一发（9 弹丸合计）。头部 ×2.5 由敌人 take_hit 处理，所有枪爆头一枪死。
## 价格（2026-11-17 按“单发伤害 + 后坐力”重排）：
## 先看每发总伤害（霰弹按 9 弹丸合计），伤害越高越贵；再看后坐，后坐越大越便宜。
## 同档再按定位微调：带 4x/远射程、弹链或大弹匣的加价，手枪按副武器定位压价。
## 参考排序：MP5 1800 < MP7 2000 < UMP45 2300 < M4A1 3300 < AK-74 3500 <
## G36C 3700 < SCAR-L 3800 < M110 4600 < HK416/SVD 4800 < AKM 4900 <
## Benelli 5200 < RPK 5500 < MK14 6200 < FN FAL 6600 < M249 7000 < AW50 8200。
## 人机功效：切枪与举镜速度的枪械系数。手枪最快、冲锋枪次之，
## 轻机枪/反器材最钝；没列出的型号按 1.0 处理。
const ERGO := {
	"pistol": 1.35, "glock17": 1.35, "m1911": 1.3,
	"p320": 1.38, "deagle": 1.18,
	"smg": 1.22, "mp7": 1.24, "ump45": 1.1,
	"ar15": 1.05, "hk416": 1.1, "ak74": 1.02, "scar_l": 1.0,
	"g36c": 1.06, "akm": 0.95, "dmr": 0.9, "fal": 0.9,
	"svd": 0.82, "m110": 0.88,
	"m4s90": 0.98,
	"m249": 0.7, "rpk": 0.76, "m24": 0.55,
}

const DATA := [
	# ============================================================ 主武器
	{
		# 原 ar15：改名 M4A1；射速按 800 rpm 对齐（原 0.105 实际只有 571 rpm）。
		"id": "ar15", "name": "M4A1", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 800, "fire_interval": 0.075,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.55,
		"mag": 30, "reserve": 180, "reload": 1.9,
		"hip": 0.022, "ads": 0.003, "range": 300.0,
		"optic": "reddot_tube", "style": "rifle", "sfx": "m4a1", "price": 3300,
		"weight": 3.3,
	},
	{
		# SteelTide akm：rpm 600 / mag 30 / spread_hip 1.30 / MOA 4.5 / range 300。
		"id": "akm", "name": "AKM", "caliber": "7.62x39mm", "slot": "large",
		"mode": "auto", "rpm": 600, "fire_interval": 0.1,
		"ammo": "ammo_762x39_m43", "caliber_id": "762x39", "scale": 1.93,
		"mag": 30, "reserve": 240, "reload": 2.15,
		"hip": 0.0336, "ads": 0.00265, "range": 300.0,
		"optic": "reddot_tube", "style": "rifle", "sfx": "akm", "price": 4900,
		"weight": 3.9,
	},
	{
		# SteelTide 无 AK-74，按 5.45 口径与 AKM 同族推算：rpm 650 / MOA 4.0。
		"id": "ak74", "name": "AK-74", "caliber": "5.45x39mm", "slot": "large",
		"mode": "auto", "rpm": 650, "fire_interval": 0.0923,
		"ammo": "ammo_545_7n6", "caliber_id": "545", "scale": 1.7,
		"mag": 30, "reserve": 240, "reload": 2.0,
		"hip": 0.0318, "ads": 0.0028, "range": 350.0,
		"optic": "reddot_tube", "style": "rifle", "sfx": "ak74", "price": 3500,
		"weight": 3.6,
	},
	{
		# SteelTide 只有 SCAR-H；SCAR-L 按同平台 5.56 版推算，MOA 2.8。
		"id": "scar_l", "name": "SCAR-L", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 625, "fire_interval": 0.096,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.55,
		"mag": 30, "reserve": 270, "reload": 2.05,
		"hip": 0.0312, "ads": 0.0022, "range": 450.0,
		"optic": "reddot_tube", "style": "rifle", "len": 1.06, "sfx": "scar", "price": 4200,
		"weight": 3.6,
	},
	{
		# SteelTide 无 G36C，按 5.56 短枪管推算：rpm 750 / MOA 3.0 / 射程 350。
		"id": "g36c", "name": "G36C", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 750, "fire_interval": 0.08,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.52,
		"mag": 30, "reserve": 270, "reload": 2.1,
		"hip": 0.0318, "ads": 0.0038, "range": 250.0,
		"optic": "reddot_tube", "style": "rifle", "len": 0.96, "sfx": "g36", "price": 2900,
		"weight": 3.2,
	},
	{
		# 原 dmr：改名 MK14；改为可连发，400 rpm 兼顾可控性与 DMR 定位。
		"id": "dmr", "name": "MK14", "caliber": "7.62x51mm", "slot": "large",
		"mode": "auto", "rpm": 400, "fire_interval": 0.15,
		"ammo": "ammo_762x51_m80", "caliber_id": "762x51", "scale": 1.48,
		"mag": 20, "reserve": 80, "reload": 2.4,
		"hip": 0.05, "ads": 0.0016, "range": 280.0,
		"optic": "scope4x", "style": "sniper", "len": 1.06, "sfx": "m14", "price": 6200,
		"weight": 4.6,
	},
	{
		# SteelTide 无 SVD，按 7.62x54R 半自动狙击推算：MOA 1.2 / 射程 700。
		"id": "svd", "name": "SVD", "caliber": "7.62x54R", "slot": "large",
		"mode": "semi", "rpm": 180, "fire_interval": 0.3333,
		"ammo": "ammo_762x54r_7n1", "caliber_id": "762x54r", "scale": 1.32,
		"mag": 10, "reserve": 80, "reload": 2.6,
		"hip": 0.0492, "ads": 0.00364, "range": 700.0,
		"optic": "scope4x", "style": "sniper", "len": 1.14, "sfx": "svd", "price": 4800,
		"weight": 4.3,
	},
	{
		# M110 SASS：7.62x51 半自动精确射手步枪。射速比 SVD 快，单发伤害更低，
		# 定位是"打得快但需要两枪"的轻狙。
		"id": "m110", "name": "M110 SASS", "caliber": "7.62x51mm", "slot": "large",
		"mode": "semi", "rpm": 260, "fire_interval": 0.2308,
		"ammo": "ammo_762x51_m80", "caliber_id": "762x51", "scale": 1.05,
		"mag": 20, "reserve": 100, "reload": 2.3,
		"hip": 0.046, "ads": 0.00065, "range": 480.0,
		"optic": "scope4x", "style": "sniper", "len": 1.08, "sfx": "m14", "price": 4600,
		"weight": 4.5,
	},
	{
		# 内部 id 仍是 m24（旧存档/配装兼容）；显示名改为 AW50。
		# 12.99mm 反器材口径，5 发弹匣 / 单发伤害 175（口径基础已按现实口径给 175）。
		"id": "m24", "name": "AW50", "caliber": "12.99mm", "slot": "large",
		# 拉栓再快也要时间：AW50 每发之间留 1.45 秒，比 M110/SVD 的半自动慢得多。
		"mode": "bolt", "rpm": 41, "fire_interval": 1.45,
		"ammo": "ammo_127x99_std", "caliber_id": "127x99", "scale": 1.0,
		"mag": 5, "reserve": 40, "reload": 3.1,
		"hip": 0.05, "ads": 0.00376, "range": 800.0,
		"optic": "scope4x", "style": "sniper", "len": 1.12, "sfx": "m24", "price": 8200,
		"weight": 12,
	},
	{
		# SteelTide m249：mag 100 / rpm 750 / 换弹 5.2s；8.5kg 枪重把 5.56 的后坐压得很低。
		"id": "m249", "name": "M249 SAW", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 750, "fire_interval": 0.08,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.55,
		"mag": 100, "reserve": 300, "reload": 5.2,
		"hip": 0.0432, "ads": 0.0025, "range": 500.0,
		"optic": "reddot_tube", "style": "lmg", "sfx": "m249", "price": 7000,
		"weight": 8,
	},
	{
		# RPK：AKM 重枪管轻机枪，40 发弹匣，射速与 AKM 相同但后坐更低。
		"id": "rpk", "name": "RPK", "caliber": "7.62x39mm", "slot": "large",
		"mode": "auto", "rpm": 600, "fire_interval": 0.1,
		"ammo": "ammo_762x39_m43", "caliber_id": "762x39", "scale": 1.93,
		"mag": 40, "reserve": 240, "reload": 2.6,
		"hip": 0.04, "ads": 0.003, "range": 450.0,
		"optic": "reddot_tube", "style": "lmg", "len": 1.16, "sfx": "akm", "price": 5500,
		"weight": 6,
	},
	{
		# HK416：5.56 高端短行程活塞步枪，射速与精度都高于 M4A1，是 5.56 步枪里最贵的一把。
		"id": "hk416", "name": "HK416", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 850, "fire_interval": 0.0706,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.72,
		"mag": 30, "reserve": 240, "reload": 1.85,
		"hip": 0.021, "ads": 0.0025, "range": 350.0,
		"optic": "reddot_tube", "style": "rifle", "len": 1.0, "sfx": "m4a1", "price": 4800,
		"weight": 3.5,
	},
	{
		# FN FAL：7.62×51 战斗步枪。单发 120 高于 AKM/MK14，后坐 0.20 与 AKM 同级，
		# 550 rpm + 20 发弹匣，定位是“高伤害、可连发、但持续火力弱”的高价步枪。
		"id": "fal", "name": "FN FAL", "caliber": "7.62x51mm", "slot": "large",
		"mode": "auto", "rpm": 550, "fire_interval": 0.1091,
		"ammo": "ammo_762x51_m80", "caliber_id": "762x51", "scale": 1.60,
		"mag": 20, "reserve": 100, "reload": 2.35,
		"hip": 0.036, "ads": 0.0014, "range": 500.0,
		"optic": "reddot_tube", "style": "rifle", "len": 1.08, "sfx": "m14", "price": 6600,
		"weight": 4.3,
	},

	# ============================================================ 主武器（原副武器）
	{
		# 原 smg：改名 MP5A3；原 0.07 实际 857 rpm，按 800 rpm 对齐。
		"id": "smg", "name": "MP5A3", "caliber": "9x19mm", "slot": "large",
		"mode": "auto", "rpm": 800, "fire_interval": 0.075,
		"ammo": "ammo_9mm_fmj", "caliber_id": "9mm", "scale": 1.44,
		"mag": 35, "reserve": 210, "reload": 1.6,
		"hip": 0.03, "ads": 0.008, "range": 90.0,
		"optic": "holo_sq", "style": "smg", "sfx": "mp5", "price": 1800,
		"weight": 2.8,
	},
	{
		# SteelTide 无 MP7A1，按 4.6x30 PDW 推算：rpm 950 / MOA 5.5 / 射程 200。
		"id": "mp7", "name": "MP7A1", "caliber": "4.6x30mm", "slot": "large",
		"mode": "auto", "rpm": 950, "fire_interval": 0.0632,
		"ammo": "ammo_46_fmj", "caliber_id": "46", "scale": 1.4,
		"mag": 40, "reserve": 240, "reload": 2.1,
		"hip": 0.03, "ads": 0.00235, "range": 200.0,
		"optic": "holo_sq", "style": "smg", "len": 0.9, "sfx": "mp7", "price": 2000,
		"weight": 2.4,
	},
	{
		# SteelTide 无 UMP45，.45 口径参考 Vector：rpm 600 / mag 25 / MOA 5.0。
		"id": "ump45", "name": "UMP45", "caliber": ".45 ACP", "slot": "large",
		"mode": "auto", "rpm": 720, "fire_interval": 0.0833,
		"ammo": "ammo_45_fmj", "caliber_id": "45", "scale": 1.42,
		"mag": 25, "reserve": 200, "reload": 2.2,
		"hip": 0.0324, "ads": 0.0025, "range": 120.0,
		"optic": "holo_sq", "style": "smg", "len": 0.98, "sfx": "ump45", "price": 2300,
		"weight": 2.9,
	},
	{
		# Benelli M4：唯一的霰弹枪。半自动、7 发管仓，射速快但单发后坐与散布都比
		# 步枪大得多；保留 shell_reload 逐发压弹，换弹是逐发计时的。
		"id": "m4s90", "name": "Benelli M4", "caliber": "12 Gauge", "slot": "large",
		"mode": "semi", "rpm": 240, "fire_interval": 0.25,
		"ammo": "ammo_12ga_buck", "caliber_id": "12ga", "scale": 1.2,
		"mag": 7, "reserve": 56, "reload": 0.7,
		"shell": true, "pellets": 9,
		"hip": 0.07, "ads": 0.042, "range": 45.0,
		"optic": "iron_ak", "style": "shotgun", "len": 0.98, "sfx": "m870", "price": 5200,
		"weight": 3.6,
	},

	# ============================================================ 手枪
	{
		# 原 pistol：数值保持不动，只改名 M9。
		"id": "pistol", "name": "M9", "caliber": "9x19mm", "slot": "sidearm",
		"mode": "semi", "rpm": 270, "fire_interval": 0.22,
		"ammo": "ammo_9mm_fmj", "caliber_id": "9mm", "scale": 1.44,
		"mag": 12, "reserve": 72, "reload": 1.5,
		"hip": 0.025, "ads": 0.006, "range": 100.0,
		"optic": "iron_pistol", "style": "pistol", "sfx": "m9", "price": 350,
		"weight": 0.95,
	},
	{
		# SteelTide glock17：rpm 400 / mag 17 / MOA 5.0 / range 50；原数据免费初始枪。
		"id": "glock17", "name": "Glock 17", "caliber": "9x19mm", "slot": "sidearm",
		"mode": "semi", "rpm": 400, "fire_interval": 0.15,
		"ammo": "ammo_9mm_fmj", "caliber_id": "9mm", "scale": 1.44,
		"mag": 17, "reserve": 136, "reload": 1.55,
		"hip": 0.0312, "ads": 0.0025, "range": 50.0,
		"optic": "iron_pistol", "style": "pistol", "len": 0.96, "sfx": "g17", "price": 0,
		"weight": 0.9,
	},
	{
		# SteelTide 无 M1911A1，按 .45 手枪推算：rpm 300 / mag 7 / MOA 5.5。
		"id": "m1911", "name": "M1911A1", "caliber": ".45 ACP", "slot": "sidearm",
		"mode": "semi", "rpm": 300, "fire_interval": 0.2,
		"ammo": "ammo_45_fmj", "caliber_id": "45", "scale": 1.42,
		"mag": 7, "reserve": 56, "reload": 2.1,
		"hip": 0.0342, "ads": 0.00235, "range": 50.0,
		"optic": "iron_pistol", "style": "pistol", "len": 1.02, "sfx": "m1911", "price": 650,
		"weight": 1.1,
	},
	{
		# SIG P320：击针平移击发的聚合物手枪，17 发弹匣、带皮卡汀尼导轨，
		# 人机功效比 M9 略高，扳机行程短所以射速能压到 420 rpm。
		"id": "p320", "name": "P320", "caliber": "9x19mm", "slot": "sidearm",
		"mode": "semi", "rpm": 420, "fire_interval": 0.143,
		"ammo": "ammo_9mm_fmj", "caliber_id": "9mm", "scale": 1.44,
		"mag": 17, "reserve": 102, "reload": 1.45,
		"hip": 0.0305, "ads": 0.0028, "range": 60.0,
		"optic": "iron_pistol", "style": "pistol", "len": 0.98, "sfx": "p320", "price": 1200,
		"weight": 0.95,
	},
	{
		# Desert Eagle：.50 AE 导气式手枪，7 发弹匣。弹头重、膛压高，
		# 后坐与枪口抬升都按真实 .50 AE 参数走（见 recoil_model.gd），
		# 军绿是专属涂装，模型在 weapon_model._build_deagle() 里单独做。
		"id": "deagle", "name": "沙漠之鹰", "caliber": ".50 AE", "slot": "sidearm",
		"mode": "semi", "rpm": 240, "fire_interval": 0.25,
		"ammo": "ammo_50ae_fmj", "caliber_id": "50ae", "scale": 1.0,
		"mag": 7, "reserve": 42, "reload": 2.3,
		"hip": 0.047, "ads": 0.0032, "range": 90.0,
		"optic": "iron_pistol", "style": "pistol", "len": 1.06, "sfx": "deagle", "price": 2600,
		"weight": 1.7,
	},
]


static func all() -> Array[WeaponDef]:
	# 前三个位置固定留给 主武器 1 / 主武器 2 / 手枪 三把旧 id：
	# 背包界面仍按 all() 的下标切枪，这样 0/1/2 永远落在三个槽位上，不会串枪。
	var out: Array[WeaponDef] = []
	for fixed_id: String in default_loadout():
		var fixed: WeaponDef = by_id(fixed_id)
		if fixed != null:
			out.append(fixed)
	for raw: Dictionary in DATA:
		var wid := String(raw["id"])
		if wid == "ar15" or wid == "smg" or wid == "pistol":
			continue
		out.append(_make(raw))
	return out


## 找不到时返回 null。调用方自己判断，避免拿一把空枪去开火。
static func by_id(id: String) -> WeaponDef:
	for raw: Dictionary in DATA:
		if String(raw["id"]) == id:
			return _make(raw)
	return null


static func by_slot(slot: String) -> Array[WeaponDef]:
	var out: Array[WeaponDef] = []
	for raw: Dictionary in DATA:
		if String(raw["slot"]) == slot:
			out.append(_make(raw))
	return out


## 部署台与 WeaponController.setup() 的默认三把：M4A1 / MP5A3 / M9。
static func default_loadout() -> Array[String]:
	return ["ar15", "smg", "pistol"]


static func slot_label(slot: String) -> String:
	return String(SLOT_LABELS.get(slot, slot))


# ---- 手感总调 ----
# 散布仍在 _make() 里统一收紧。
# 后坐力不再手调：DATA 里只写口径与弹匣等硬参数，抬枪角由
# scripts/weapons/recoil_model.gd 按「弹头动量 → 自由后坐能量」实时推算。
# 弹头质量/初速/枪重都在那张表里，改某个口径的真实参数即可改手感。
const SPREAD_HIP_SCALE := 0.7       # 腰射散布 ×0.7
const SPREAD_ADS_SCALE := 0.6       # 举镜散布 ×0.6


static func _make(raw: Dictionary) -> WeaponDef:
	var w := WeaponDef.new()
	w.id = String(raw["id"])
	w.display_name = String(raw["name"])
	w.caliber = String(raw["caliber"])
	w.slot = String(raw["slot"])
	w.firing_mode = String(raw["mode"])
	w.model_style = String(raw["style"])
	w.ammo_id = String(raw.get("ammo", ""))
	w.caliber_id = String(raw.get("caliber_id", ""))
	w.damage_scale = float(raw.get("scale", 1.0))
	# damage 只给部署台/背包展示用，不含弹药类型与枪管倍率；
	# 实战伤害在 WeaponController._fire() 里按同一套口径表重新算。
	# 展示值按“单发合计”算：霰弹要把 9 颗弹丸加在一起，否则界面会显示 14 点。
	w.damage = Items.caliber_damage(w.caliber_id) * w.damage_scale \
		* maxi(1, int(raw.get("pellets", 1)))
	w.fire_interval = float(raw["fire_interval"])
	w.mag_size = int(raw["mag"])
	w.reserve = int(raw["reserve"])
	w.reload_time = float(raw["reload"])
	w.shell_reload = bool(raw.get("shell", false))
	w.max_range = float(raw["range"])
	w.pellets = int(raw.get("pellets", 1))
	w.automatic = w.firing_mode == "auto"
	w.optic = String(raw["optic"])
	w.model_len = float(raw.get("len", 1.0))
	w.price = int(raw["price"])
	w.ergonomics = float(ERGO.get(w.id, 1.0))
	# 枪重直接影响负重与体力：换把重枪，走路更费体力、站定回复也更慢。
	w.weight = float(raw.get("weight", 3.0))

	# 散布统一在这里收紧；后坐直接取 DATA 最终值（见上方按口径的排序说明）。
	w.spread_hip = float(raw["hip"])
	w.spread_ads = float(raw["ads"])
	if w.model_style != "shotgun":
		w.spread_hip *= SPREAD_HIP_SCALE
		w.spread_ads *= SPREAD_ADS_SCALE
	# 后坐直接取 DATA 最终值，按口径与枪重排好；不再按 style 乘倍率。

	# 光轴高度跟着瞄具数据库走，ads_pos.y 取负值对上它，
	# 模型 / 相机 / HUD 分划三处才不会各摆各的。
	w.sight_height = Optics.sight_height_of(w.optic)

	# 同一 style 的握持与举镜偏移统一在这里给，型号差异只靠 model_len 表现。
	var hip := Vector3(0.30, -0.26, -0.60)
	var ads_z := -0.40
	var fov := 50.0
	match w.model_style:
		"smg":
			hip = Vector3(0.29, -0.25, -0.56)
			ads_z = -0.38
			fov = 58.0
			w.sfx = "smg"
		"shotgun":
			hip = Vector3(0.32, -0.29, -0.66)
			ads_z = -0.42
			fov = 64.0
			w.sfx = "shotgun"
		"sniper":
			hip = Vector3(0.34, -0.30, -0.70)
			ads_z = -0.40
			fov = 26.0
			w.sfx = "sniper"
		"pistol":
			hip = Vector3(0.24, -0.21, -0.44)
			ads_z = -0.34
			fov = 62.0
			w.sfx = "pistol"
		"lmg":
			hip = Vector3(0.34, -0.31, -0.70)
			ads_z = -0.42
			fov = 45.0
			w.sfx = "rifle"
		_:
			w.sfx = "rifle"

	# 每把枪一个专属枪声 id，Sfx 音库按 id 找对应的合成音。
	# 上面 match 里的 sfx 只是按 style 的兜底，DATA 写了就覆盖掉。
	# 音库若还没补上这首，WeaponController._sfx_for() 会按口径回退，不会静音。
	w.sfx = String(raw.get("sfx", w.sfx))

	w.hip_pos = hip
	w.ads_pos = Vector3(0.0, -w.sight_height, ads_z)
	w.ads_fov = fov
	return w
