class_name WeaponDefs

## DLC 覆盖层：const DATA 只读，补丁在 _make() 之前合进原始字典。
const DlcManagerScript := preload("res://scripts/game/dlc_manager.gd")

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
## 参考排序（2026-12-12 二次平衡后）：
##   MP5 1800 < MP7 2000 < G36C 2900 < UMP45 2900 < M4A1 3300 < QBZ192 3400 <
##   AK-74 3500 < QBZ95-1 3600 < AK-74M 3800 < SCAR-L 4200 < AK-47 4300 <
##   QBZ191 4800 < AKM 4900 < SVD 4800 < M110 5000 < MCX 5200 < QBU191 5400 < AK-12 5400 <
##   Vector 5400 < RPK 5500 < Benelli 5200 < HK416 5800 < MK14 6200 < QJB95-1 6300 <
##   FN FAL 6600 < M249 7000 < AW50 8200。
## 人机功效：切枪与举镜速度的枪械系数。手枪最快、冲锋枪次之，
## 轻机枪/反器材最钝；没列出的型号按 1.0 处理。
const ERGO := {
	"pistol": 1.35, "glock17": 1.35, "m1911": 1.3,
	"p320": 1.38, "deagle": 1.18,
	"smg": 1.22, "mp7": 1.24, "ump45": 1.1,
	"ar15": 1.05, "hk416": 0.95, "ak74": 1.02, "scar_l": 1.0,
	"g36c": 1.06, "akm": 0.95, "dmr": 0.9, "fal": 0.9,
	"svd": 0.82, "m110": 0.88,
	"m4s90": 0.98,
	"m249": 0.7, "rpk": 0.76, "m24": 0.55,
	# 特殊武器（缴获限定）与两把新枪
	"hk416x": 0.78, "dmrx": 0.86, "ump45x": 1.12,
	"spas12": 0.92, "m40a5": 0.72,
	# 2026-12-12 新增：AK 家族与 95/191 家族、Vector、量产 UMP45。
	"ak47": 0.90, "ak74m": 1.02, "ak12": 0.98,
	"qbz95": 1.04, "qjb95": 0.74, "qbz191": 1.0, "qbz192": 1.08, "qbu191": 0.86,
	"vector": 1.16,
	"mcx": 0.97,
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
		"optic": "iron_ar", "style": "rifle", "sfx": "ar15", "price": 3300,
		"weight": 3.3,
	},
	{
		# SteelTide akm：rpm 600 / mag 30 / spread_hip 1.30 / MOA 4.5 / range 300。
		"id": "akm", "name": "AKM", "caliber": "7.62x39mm", "slot": "large",
		"mode": "auto", "rpm": 600, "fire_interval": 0.1,
		"ammo": "ammo_762x39_m43", "caliber_id": "762x39", "scale": 1.93,
		"mag": 30, "reserve": 240, "reload": 2.15,
		"hip": 0.0336, "ads": 0.00265, "range": 300.0,
		"optic": "iron_ak", "style": "rifle", "sfx": "akm", "price": 4900,
		"weight": 3.9,
	},
	{
		# SteelTide 无 AK-74，按 5.45 口径与 AKM 同族推算：rpm 650 / MOA 4.0。
		"id": "ak74", "name": "AK-74", "caliber": "5.45x39mm", "slot": "large",
		"mode": "auto", "rpm": 650, "fire_interval": 0.0923,
		"ammo": "ammo_545_7n6", "caliber_id": "545", "scale": 1.7,
		"mag": 30, "reserve": 240, "reload": 2.0,
		"hip": 0.0318, "ads": 0.0028, "range": 350.0,
		"optic": "iron_ak", "style": "rifle", "sfx": "ak74", "price": 3500,
		"weight": 3.6,
	},
	{
		# SteelTide 只有 SCAR-H；SCAR-L 按同平台 5.56 版推算，MOA 2.8。
		"id": "scar_l", "name": "SCAR-L", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 625, "fire_interval": 0.096,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.55,
		"mag": 30, "reserve": 270, "reload": 2.05,
		"hip": 0.0312, "ads": 0.0022, "range": 450.0,
		"optic": "iron_ar", "style": "rifle", "len": 1.06, "sfx": "scar_l", "price": 4200,
		"weight": 3.6,
	},
	{
		# SteelTide 无 G36C，按 5.56 短枪管推算：rpm 750 / MOA 3.0 / 射程 350。
		"id": "g36c", "name": "G36C", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 750, "fire_interval": 0.08,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.52,
		"mag": 30, "reserve": 270, "reload": 2.1,
		"hip": 0.0318, "ads": 0.0038, "range": 250.0,
		"optic": "iron_ar", "style": "rifle", "len": 0.96, "sfx": "g36c", "price": 2900,
		"weight": 3.2,
	},
	{
		# 原 dmr：改名 MK14；改为可连发，400 rpm 兼顾可控性与 DMR 定位。
		"id": "dmr", "name": "MK14", "caliber": "7.62x51mm", "slot": "large",
		"mode": "auto", "rpm": 400, "fire_interval": 0.15,
		"ammo": "ammo_762x51_m80", "caliber_id": "762x51", "scale": 1.48,
		"mag": 20, "reserve": 80, "reload": 2.4,
		"hip": 0.05, "ads": 0.0016, "range": 280.0,
		"optic": "iron_ar", "style": "sniper", "len": 1.06, "sfx": "dmr", "price": 6200,
		"weight": 4.6,
	},
	{
		# SteelTide 无 SVD，按 7.62x54R 半自动狙击推算：MOA 1.2 / 射程 700。
		"id": "svd", "name": "SVD", "caliber": "7.62x54R", "slot": "large",
		"mode": "semi", "rpm": 180, "fire_interval": 0.3333,
		"ammo": "ammo_762x54r_7n1", "caliber_id": "762x54r", "scale": 1.32,
		"mag": 10, "reserve": 80, "reload": 2.6,
		"hip": 0.0492, "ads": 0.00364, "range": 700.0,
		"optic": "iron_ar", "style": "sniper", "len": 1.14, "sfx": "svd", "price": 4800,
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
		"optic": "iron_ar", "style": "sniper", "len": 1.08, "sfx": "m110", "price": 4600,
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
		"optic": "iron_ar", "style": "sniper", "len": 1.12, "sfx": "m24", "price": 8200,
		"weight": 12,
	},
	{
		# SteelTide m249：mag 100 / rpm 750 / 换弹 5.2s；8.5kg 枪重把 5.56 的后坐压得很低。
		"id": "m249", "name": "M249 SAW", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 750, "fire_interval": 0.08,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.55,
		"mag": 100, "reserve": 300, "reload": 5.2,
		"hip": 0.0432, "ads": 0.0025, "range": 500.0,
		"optic": "iron_ar", "style": "lmg", "sfx": "m249", "price": 7000,
		"weight": 8,
	},
	{
		# RPK：AKM 重枪管轻机枪，40 发弹匣，射速与 AKM 相同但后坐更低。
		"id": "rpk", "name": "RPK", "caliber": "7.62x39mm", "slot": "large",
		"mode": "auto", "rpm": 600, "fire_interval": 0.1,
		"ammo": "ammo_762x39_m43", "caliber_id": "762x39", "scale": 1.93,
		"mag": 40, "reserve": 240, "reload": 2.6,
		"hip": 0.04, "ads": 0.003, "range": 450.0,
		"optic": "iron_ak", "style": "lmg", "len": 1.16, "sfx": "rpk", "price": 5500,
		"weight": 6,
	},
	{
		# HK416：5.56 高端短行程活塞步枪，射速与精度都高于 M4A1；单价与整备费都按旗舰定，
	# 比 AKM/FAL 更贵，对应它“贵但打得准”的定位。
		"id": "hk416", "name": "HK416", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 850, "fire_interval": 0.0706,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.72,
		"mag": 30, "reserve": 240, "reload": 1.85,
		"hip": 0.021, "ads": 0.0025, "range": 350.0,
		"optic": "iron_ar", "style": "rifle", "len": 1.0, "sfx": "hk416", "price": 5800,
		"weight": 3.5,
	},
	{
		# MCX：5.56 短行程活塞 AR。射速比 HK416 低、射程与举镜散布更好，
		# 定位是"同平台里更稳的中距离选择"，价格卡在 HK416 与 QBZ191 之间。
		"id": "mcx", "name": "MCX", "caliber": "5.56x45mm", "slot": "large",
		"mode": "auto", "rpm": 800, "fire_interval": 0.075,
		"ammo": "ammo_556_m855", "caliber_id": "556", "scale": 1.56,
		"mag": 30, "reserve": 240, "reload": 1.85,
		"hip": 0.024, "ads": 0.0022, "range": 380.0,
		"optic": "iron_ar", "style": "rifle", "len": 0.94, "sfx": "mcx", "price": 5200,
		"weight": 3.4,
	},
	{
		# FN FAL：7.62×51 战斗步枪。单发 120 高于 AKM/MK14，后坐 0.20 与 AKM 同级，
		# 550 rpm + 20 发弹匣，定位是“高伤害、可连发、但持续火力弱”的高价步枪。
		"id": "fal", "name": "FN FAL", "caliber": "7.62x51mm", "slot": "large",
		"mode": "auto", "rpm": 550, "fire_interval": 0.1091,
		"ammo": "ammo_762x51_m80", "caliber_id": "762x51", "scale": 1.60,
		"mag": 20, "reserve": 100, "reload": 2.35,
		"hip": 0.036, "ads": 0.0014, "range": 500.0,
		"optic": "iron_ar", "style": "rifle", "len": 1.08, "sfx": "fal", "price": 6600,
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
		"optic": "iron_ar", "style": "smg", "sfx": "smg", "price": 1800,
		"weight": 2.8,
	},
	{
		# SteelTide 无 MP7A1，按 4.6x30 PDW 推算：rpm 950 / MOA 5.5 / 射程 200。
		"id": "mp7", "name": "MP7A1", "caliber": "4.6x30mm", "slot": "large",
		"mode": "auto", "rpm": 950, "fire_interval": 0.0632,
		"ammo": "ammo_46_fmj", "caliber_id": "46", "scale": 1.4,
		"mag": 40, "reserve": 240, "reload": 2.1,
		"hip": 0.03, "ads": 0.00235, "range": 200.0,
		"optic": "iron_ar", "style": "smg", "len": 0.9, "sfx": "mp7", "price": 2000,
		"weight": 2.4,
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
		"optic": "iron_ak", "style": "shotgun", "len": 0.98, "sfx": "m4s90", "price": 5200,
		"weight": 3.6,
	},

	# ============================================================ 特殊武器（获取方式待定）
	# AA-12：全自动霰弹枪，20 发弹鼓、330 发/分、全息瞄具。极为重（22kg），
	# 武器负重上限 22.5kg 使「带了它就不能带别的枪」成为重量预算的自然结果（见 Loadout.WEAPON_WEIGHT_CAP），
	# 不是针对某把枪的硬编码开关。备弹/散装弹携带与普通枪一致（reserve 56）。
	# 获取方式用户尚未定：暂不进商店/配装/掉落（UI_HIDDEN），模型与数值先就绪。
	{
		"id": "aa12", "name": "AA-12", "caliber": "12 Gauge", "slot": "large",
		"special": true,
		"mode": "auto", "rpm": 330, "fire_interval": 0.1818,
		"ammo": "ammo_12ga_buck", "caliber_id": "12ga", "scale": 1.2,
		"mag": 20, "reserve": 56, "reload": 3.4,
		"shell": false, "pellets": 8,
		"hip": 0.06, "ads": 0.035, "range": 40.0,
		"optic": "holo_sq", "style": "shotgun", "len": 1.0, "sfx": "aa12", "price": 0,
		"weight": 22.0,
	},

	# ============================================================ 特殊武器（缴获限定）
	# 只能从曜石保安（1%）与暗影小队（5%）身上缴获，不进商店、不进配装界面。
	# 属性比同型量产枪高一档，但配件锁死：special_attachments() 里写什么就是什么。
	{
		# HK416 · 破晓：暗影小队指挥官的定制枪，「天亮前第一枪」。
		# 短行程活塞 + 竞技扳机组 + 加长重枪管：射速与精度都压过量产 HK416 一头，
		# 备弹与量产枪一致（240 发），代价是枪口配重太沉：举镜、换匣都比量产枪慢半拍。
		"id": "hk416x", "name": "HK416 · 破晓", "caliber": "5.56x45mm", "slot": "large",
		"special": true,
		"mode": "auto", "rpm": 900, "fire_interval": 0.0667,
		"ammo": "ammo_556_m855a1", "caliber_id": "556", "scale": 1.86,
		"mag": 35, "reserve": 240, "reload": 2.35,
		"hip": 0.013, "ads": 0.0010, "range": 480.0,
		"optic": "stack_1_6", "style": "rifle", "len": 1.0, "sfx": "hk416x", "price": 0,
		"weight": 4.4,
	},
	{
		# MK14 · 猎手：暗影小队射手用的 MK14 EBR，「一枪换一个」。
		# 加重枪管 + 竞赛扳机 + M118LR，单发伤害全枪族最高，560 米内几乎不用修正；
		# 代价是只能半自动、5.6 公斤压在肩上、腰射散布大得离谱、随身只有 100 发。
		"id": "dmrx", "name": "MK14 · 猎手", "caliber": "7.62x51mm", "slot": "large",
		"special": true,
		"mode": "semi", "rpm": 400, "fire_interval": 0.15,
		"ammo": "ammo_762x51_m118lr", "caliber_id": "762x51", "scale": 1.60,
		"mag": 25, "reserve": 100, "reload": 2.2,
		"hip": 0.055, "ads": 0.0005, "range": 560.0,
		"optic": "scope6x", "style": "sniper", "len": 1.1, "sfx": "dmrx", "price": 0,
		"weight": 5.6,
	},
	{
		# UMP45 · 玄鸦：暗影小队的静音近战枪，「叫不出声的那种」。
		# 一体式消音管 + 加重枪机：射速与单发都压过量产冲锋枪，压枪几乎不抬；
		# 代价是 .45 初速低、过了两百米就是抛物线，备弹也只有 120 发。
		"id": "ump45x", "name": "UMP45 · 玄鸦", "caliber": ".45 ACP", "slot": "large",
		"special": true,
		"mode": "auto", "rpm": 850, "fire_interval": 0.0706,
		"ammo": "ammo_45acp", "caliber_id": "45", "scale": 1.62,
		"mag": 25, "reserve": 120, "reload": 2.0,
		"hip": 0.018, "ads": 0.0009, "range": 200.0,
		"optic": "reddot_micro", "style": "smg", "len": 1.05, "sfx": "ump45x", "price": 0,
		"weight": 3.5,
	},
	{
		# ASH-12 · 铁砧：暗影指挥官的无托巨口径步枪，12.7×55 亚音速重弹。
		# 一发能把人掀翻，代价是 5.2 公斤、每发都顶肩、十发一匣、全场只带三十发备弹，
		# 而且 12.7×55 全城没有补给点——打空就是烧火棍。只能从终局 Boss 身上缴获。
		# 缴获版重做：射速压到 450 发/分（0.1333 秒一发），换更大的方块制退器与 Boss 涂装，
		# 单发抬枪比原版高约三成——两枪之间枪口还没压回来。
		"id": "ash12", "name": "ASH-12 · 铁砧", "caliber": "12.7x55mm", "slot": "large",
		"special": true,
		"mode": "auto", "rpm": 450, "fire_interval": 0.1333,
		"ammo": "ammo_127x55_vps", "caliber_id": "127x55", "scale": 1.0,
		"mag": 10, "reserve": 30, "reload": 3.4,
		"hip": 0.10, "ads": 0.030, "range": 150.0,
		# 原厂配微型红点：12.7 后坐大，机械瞄具在连发时根本压不住准星。
		"optic": "reddot_micro", "style": "rifle", "len": 1.02, "sfx": "ash12", "price": 0,
		"weight": 5.2,
	},

	# ============================================================ 新枪（数据先落地，界面暂不放出）
	{
		# SPAS-12：导气/泵动双模战斗霰弹枪。半自动 6 发管仓，比 Benelli 更重、
		# 弹容更小，但单发弹丸更集中，巷战里一枪换一个。
		"id": "spas12", "name": "SPAS-12", "caliber": "12 Gauge", "slot": "large",
		"mode": "semi", "rpm": 200, "fire_interval": 0.3,
		"ammo": "ammo_12ga_buck", "caliber_id": "12ga", "scale": 1.28,
		"mag": 6, "reserve": 48, "reload": 0.75,
		"shell": true, "pellets": 9,
		"hip": 0.062, "ads": 0.030, "range": 55.0,
		"optic": "iron_ak", "style": "shotgun", "len": 0.94, "sfx": "spas12", "price": 5600,
		"weight": 4.0,
	},
	{
		# M40A5：栓动 7.62×51 精确射手步枪。单发伤害高于 MK14，但拉栓慢、
		# 只有 5 发，适合大图找射击位一枪一个。
		"id": "m40a5", "name": "M40A5", "caliber": "7.62x51mm", "slot": "large",
		"mode": "bolt", "rpm": 50, "fire_interval": 1.2,
		"ammo": "ammo_762x51_m118lr", "caliber_id": "762x51", "scale": 1.62,
		"mag": 5, "reserve": 40, "reload": 3.0,
		"hip": 0.058, "ads": 0.0009, "range": 800.0,
		"optic": "iron_ar", "style": "sniper", "len": 1.2, "sfx": "m40a5", "price": 6400,
		"weight": 4.4,
	},

	# ============================================================ 手枪
	{
		# 原 pistol：数值保持不动，只改名 M9。
		"id": "pistol", "name": "M9", "caliber": "9x19mm", "slot": "sidearm",
		"mode": "semi", "rpm": 270, "fire_interval": 0.22,
		"ammo": "ammo_9mm_fmj", "caliber_id": "9mm", "scale": 1.44,
		"mag": 12, "reserve": 72, "reload": 1.5,
		"hip": 0.025, "ads": 0.006, "range": 100.0,
		"optic": "iron_pistol", "style": "pistol", "sfx": "pistol", "price": 350,
		"weight": 0.95,
	},
	{
		# SteelTide glock17：rpm 400 / mag 17 / MOA 5.0 / range 50；原数据免费初始枪。
		"id": "glock17", "name": "Glock 17", "caliber": "9x19mm", "slot": "sidearm",
		"mode": "semi", "rpm": 400, "fire_interval": 0.15,
		"ammo": "ammo_9mm_fmj", "caliber_id": "9mm", "scale": 1.44,
		"mag": 17, "reserve": 136, "reload": 1.55,
		"hip": 0.0312, "ads": 0.0025, "range": 50.0,
		"optic": "iron_pistol", "style": "pistol", "len": 0.96, "sfx": "glock17", "price": 0,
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

	# ============================================================ 2026-12-12 新增枪族
	# 定价口径（2026-12-12 二次平衡）：每个价格带上都不允许出现"在所有维度都更好"的枪，
	# career_check 的 _check_weapon_balance() 会对全部量产枪跑支配检查。
	#   AK 家族：7.62×39 一枪一个（AK-47 最便宜也最糙），5.45 低后坐（74M → 12 越贵越顺）。
	#   5.8 家族：全场最平的弹道 + 最快的举镜，价格低于同档 5.56/5.45 旗舰，靠"顺"取胜。
	#   .45 冲锋枪：单发 54–60，两发带走 120 血的重装兵，代价是射程只有 150–180 米。
	{
		# AK-47 第三型：铣削机匣 + 木托，是全场最便宜的"一枪一个"，代价也最直接——
		# 4.3 公斤配 7.62×39，抬枪角全枪族最大，换弹 2.35 秒。
		"id": "ak47", "name": "AK-47", "caliber": "7.62x39mm", "slot": "large",
		"mode": "auto", "rpm": 600, "fire_interval": 0.1,
		"ammo": "ammo_762x39_m43", "caliber_id": "762x39", "scale": 1.93,
		"mag": 30, "reserve": 180, "reload": 2.35,
		"hip": 0.0375, "ads": 0.0032, "range": 300.0,
		"optic": "iron_ak", "style": "rifle", "len": 1.02, "sfx": "ak47", "price": 4300,
		"weight": 4.3,
	},
	{
		# AK-74M：74 的现代化折叠托型。5.45 冲量只有 7.62×39 的六成，抬枪角小得多，
		# 400 米内弹道平直，是"便宜大碗的准枪"。
		"id": "ak74m", "name": "AK-74M", "caliber": "5.45x39mm", "slot": "large",
		"mode": "auto", "rpm": 650, "fire_interval": 0.0923,
		"ammo": "ammo_545_7n6", "caliber_id": "545", "scale": 1.7,
		"mag": 30, "reserve": 240, "reload": 1.95,
		"hip": 0.029, "ads": 0.0026, "range": 400.0,
		"optic": "iron_ak", "style": "rifle", "len": 1.03, "sfx": "ak74m", "price": 3800,
		"weight": 3.4,
	},
	{
		# AK-12：现役改进型，全长导轨 + 更好的枪口与握把，700 发/分下仍是 AK 家族里最顺的；
		# 换弹 1.8 秒压过所有 5.45/5.56 步枪，价格贴着 HK416 下面一档。
		"id": "ak12", "name": "AK-12", "caliber": "5.45x39mm", "slot": "large",
		"mode": "auto", "rpm": 700, "fire_interval": 0.0857,
		"ammo": "ammo_545_7n10", "caliber_id": "545", "scale": 1.68,
		"mag": 30, "reserve": 270, "reload": 1.8,
		"hip": 0.0258, "ads": 0.0022, "range": 450.0,
		"optic": "iron_ak", "style": "rifle", "len": 1.04, "sfx": "ak12", "price": 5400,
		"weight": 3.6,
	},
	{
		# QBZ95-1：无托布局把重心压在握把上，ergo 1.04、举镜最快的一档；
		# 代价是换弹 2.05 秒、贴腮位置固定，是"便宜好举"的入门 5.8。
		"id": "qbz95", "name": "QBZ95-1", "caliber": "5.8x42mm", "slot": "large",
		"mode": "auto", "rpm": 650, "fire_interval": 0.0923,
		"ammo": "ammo_58_dbp87", "caliber_id": "58", "scale": 1.55,
		"mag": 30, "reserve": 240, "reload": 2.05,
		"hip": 0.0288, "ads": 0.0029, "range": 350.0,
		"optic": "iron_ar", "style": "rifle", "len": 0.98, "sfx": "qbz95", "price": 3600,
		"weight": 3.4,
	},
	{
		# QJB95-1：95 平台班用机枪，75 发弹鼓 + 两脚架。4 公斤是全场最轻的轻机枪，
		# 能跟着队伍跑；持续火力不如 M249，价格也低一档。
		"id": "qjb95", "name": "QJB95-1", "caliber": "5.8x42mm", "slot": "large",
		"mode": "auto", "rpm": 700, "fire_interval": 0.0857,
		"ammo": "ammo_58_dbp87", "caliber_id": "58", "scale": 1.55,
		"mag": 75, "reserve": 300, "reload": 5.0,
		"hip": 0.04, "ads": 0.0026, "range": 500.0,
		"optic": "iron_ar", "style": "lmg", "len": 1.06, "sfx": "qjb95", "price": 6300,
		"weight": 4.0,
	},
	{
		# QBZ191：有托新步枪，5.8 里举镜与腰射都最紧，420 米内"指哪打哪"；
		# 700 发/分、换弹 1.9 秒，价格压在 5000 以下。
		"id": "qbz191", "name": "QBZ191", "caliber": "5.8x42mm", "slot": "large",
		"mode": "auto", "rpm": 700, "fire_interval": 0.0857,
		"ammo": "ammo_58_dbp87", "caliber_id": "58", "scale": 1.55,
		"mag": 30, "reserve": 240, "reload": 1.9,
		"hip": 0.025, "ads": 0.0022, "range": 420.0,
		"optic": "iron_ar", "style": "rifle", "len": 1.0, "sfx": "qbz191", "price": 4800,
		"weight": 3.3,
	},
	{
		# QBZ192：191 短管卡宾。2.9 公斤、换弹 1.8 秒、800 发/分，是贴脸转点的选择；
		# 枪管短，260 米外既掉精度也掉伤害。
		"id": "qbz192", "name": "QBZ192", "caliber": "5.8x42mm", "slot": "large",
		"mode": "auto", "rpm": 800, "fire_interval": 0.075,
		"ammo": "ammo_58_dbp87", "caliber_id": "58", "scale": 1.46,
		"mag": 30, "reserve": 240, "reload": 1.8,
		"hip": 0.0282, "ads": 0.0029, "range": 260.0,
		"optic": "iron_ar", "style": "rifle", "len": 0.86, "sfx": "qbz192", "price": 3400,
		"weight": 2.9,
	},
	{
		# QBU191：191 平台精确射手步枪，半自动、重枪管 + 4 倍镜。600 米内两发带走，
		# 单发 76 比 M110 的 7.62 还高一点，代价是 240 发/分。
		"id": "qbu191", "name": "QBU191", "caliber": "5.8x42mm", "slot": "large",
		"mode": "semi", "rpm": 240, "fire_interval": 0.25,
		"ammo": "ammo_58_dbp10", "caliber_id": "58", "scale": 1.72,
		"mag": 20, "reserve": 100, "reload": 2.35,
		"hip": 0.048, "ads": 0.0011, "range": 600.0,
		"optic": "iron_ar", "style": "sniper", "len": 1.12, "sfx": "qbu191", "price": 5400,
		"weight": 4.2,
	},
	{
		# Vector：超低枪机把后坐压成直推，1000 发/分（0.06 秒一发）是全游戏最高射速，
		# 25 发弹匣 1.5 秒见底。它是"贴脸最强"的溢价选择。
		"id": "vector", "name": "Vector", "caliber": ".45 ACP", "slot": "large",
		"mode": "auto", "rpm": 1000, "fire_interval": 0.06,
		"ammo": "ammo_45acp", "caliber_id": "45", "scale": 1.35,
		"mag": 25, "reserve": 150, "reload": 1.9,
		"hip": 0.0275, "ads": 0.0034, "range": 150.0,
		"optic": "iron_ar", "style": "smg", "len": 0.78, "sfx": "vector", "price": 5400,
		"weight": 2.7,
	},
	{
		# UMP45 量产版：.45 重弹单发 60，两发能带走 120 血的重装兵（9mm 冲锋枪做不到），
		# 650 发/分 + 180 米，是"便宜、够疼、别指望远打"的入门冲锋枪。
		"id": "ump45", "name": "UMP45", "caliber": ".45 ACP", "slot": "large",
		"mode": "auto", "rpm": 650, "fire_interval": 0.0923,
		"ammo": "ammo_45acp", "caliber_id": "45", "scale": 1.5,
		"mag": 25, "reserve": 150, "reload": 2.0,
		"hip": 0.0292, "ads": 0.0033, "range": 180.0,
		"optic": "iron_ar", "style": "smg", "len": 0.86, "sfx": "ump45", "price": 2900,
		"weight": 2.5,
	},
]



## 把 DLC 对某把枪的补丁合到原始字典上（深拷贝，不动 const DATA）。
static func _dlc_patched(raw: Dictionary) -> Dictionary:
	var extra: Dictionary = DlcManagerScript.weapon_override(String(raw.get("id", "")))
	if extra.is_empty():
		return raw
	var out := raw.duplicate(true)
	out.merge(extra, true)
	return out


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
	# DLC 新增的枪接在原有枪后面；前三把固定 id 不允许被 DLC 顶掉。
	for raw: Dictionary in DlcManagerScript.new_weapons():
		var wid := String(raw.get("id", ""))
		if wid == "" or wid == "ar15" or wid == "smg" or wid == "pistol":
			continue
		out.append(_make(raw))
	return out


## 找不到时返回 null。调用方自己判断，避免拿一把空枪去开火。
static func by_id(id: String) -> WeaponDef:
	for raw: Dictionary in DATA:
		if String(raw["id"]) == id:
			return _make(raw)
	var fresh: Dictionary = DlcManagerScript.new_weapon(id)
	if not fresh.is_empty() and String(fresh.get("id", "")) == id:
		return _make(fresh)
	return null


## 特殊武器的固定改装：id -> {槽位: 配件 id}。
## GameState.get_attachment() 会优先返回这里，equip_attachment() 直接拒绝改装。
const SPECIAL_ATTACHMENTS := {
	"hk416x": {
		"muzzle": "muzzle_supp_heavy", "grip": "grip_ergo", "mag": "extended",
		"stock": "stock_precision", "light": "light_ir_combo", "barrel": "barrel_long",
	},
	"dmrx": {
		"muzzle": "muzzle_brake", "grip": "grip_ergo", "mag": "extended",
		"stock": "stock_sniper", "light": "laser_ir", "barrel": "barrel_long",
	},
	"ump45x": {
		"muzzle": "suppressor", "grip": "grip_stubby", "mag": "extended",
		"stock": "light", "light": "light_tac", "barrel": "barrel_std",
	},
	# ASH-12 的弹匣锁死原厂十发：没有扩容、没有弹鼓，备弹也只有三十发。
	# 配件 id 必须和 assets/weapons/ash12.glb 里的节点名对上：
	# Muzzle_default / Grip_default / Mag_standard / Stock_fixed。
	# 写错名字的后果是枪托、制退器、前握把在游戏里被整只丢掉（只剩机匣和弹匣）。
	"ash12": {
		"muzzle": "default", "grip": "default", "mag": "standard",
		"stock": "fixed", "light": "light_tac", "barrel": "barrel_std",
	},
	# AA-12 弹鼓锁死原厂 20 发（Mag_standard 即鼓匣），全息瞄具由 def.optic 指定。
	"aa12": {
		"muzzle": "default", "grip": "default", "mag": "standard",
		"stock": "fixed", "light": "light_tac", "barrel": "barrel_std",
	},
}


## 缴获限定的特殊武器（商店/空投不出售）。by_slot() 默认跳过它们，
## 需要放进配装列表的地方显式传 include_hidden = true。
const UI_HIDDEN := ["hk416x", "dmrx", "ump45x", "ash12", "aa12"]


static func is_special(id: String) -> bool:
	for raw: Dictionary in DATA:
		if String(raw["id"]) == id:
			return bool(raw.get("special", false))
	var fresh: Dictionary = DlcManagerScript.new_weapon(id)
	return bool(fresh.get("special", false))


static func special_ids() -> Array[String]:
	var out: Array[String] = []
	for raw: Dictionary in DATA:
		if bool(raw.get("special", false)):
			out.append(String(raw["id"]))
	for raw: Dictionary in DlcManagerScript.new_weapons():
		if bool(raw.get("special", false)):
			out.append(String(raw.get("id", "")))
	return out


static func special_attachments(id: String) -> Dictionary:
	return SPECIAL_ATTACHMENTS.get(id, {})


static func ui_hidden(id: String) -> bool:
	return UI_HIDDEN.has(id)


static func by_slot(slot: String, include_hidden := false) -> Array[WeaponDef]:
	var out: Array[WeaponDef] = []
	for raw: Dictionary in DATA:
		if String(raw["slot"]) != slot:
			continue
		# 商店/空投这类"卖枪"的列表默认不出现特殊武器；配装列表可以显式放开。
		if not include_hidden and ui_hidden(String(raw["id"])):
			continue
		out.append(_make(raw))
	for raw: Dictionary in DlcManagerScript.new_weapons():
		if String(raw.get("slot", "")) != slot:
			continue
		if not include_hidden and ui_hidden(String(raw.get("id", ""))):
			continue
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


## 换弹时间整体 -0.4 秒（2026-12-06 平衡调整），全枪换弹更快，下限 0.35 秒。
## 人机工效只调 HK416（见 ERGO 表 hk416 一档），不做全局惩罚。
const RELOAD_BASE_PENALTY := -0.4


static func _make(raw: Dictionary) -> WeaponDef:
	raw = _dlc_patched(raw)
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
	w.reload_time = maxf(0.35, float(raw["reload"]) + RELOAD_BASE_PENALTY)
	w.shell_reload = bool(raw.get("shell", false))
	w.max_range = float(raw["range"])
	w.pellets = int(raw.get("pellets", 1))
	w.automatic = w.firing_mode == "auto"
	w.optic = String(raw["optic"])
	w.model_len = float(raw.get("len", 1.0))
	w.price = int(raw["price"])
	w.special = bool(raw.get("special", false))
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
