extends RefCounted

## 真实后坐力模型（静态工具类，不要 new 出来用）。
##
## 不再给每把枪手调一个"后坐数字"，而是按公开的弹药与枪械参数反算：
##   1) 弹头动量冲量 J = 弹头质量 × 初速 × 火药气体系数（每颗弹丸都算，霰弹按 9 颗）
##   2) 自由后坐能量 E = J² / (2 × 枪重)
##   3) 抬枪角 = K × E^0.4（见下）
##
## 为什么指数是 0.4 而不是线性：真实自由后坐能量从 5.56 步枪的 2.4 J 到
## 12.99mm 反器材的 68 J，差了 28 倍；但 shooter 的抵肩、枪托、身体质量会把
## 大部分能量吃掉，实测枪口抬升差不到 4 倍。0.4 次幂就是这条"体感压缩"曲线，
## 系数 1.5 按 M4A1 单发 2.2° 标定（M4A1 实测慢射抬枪约 2°）。
##
## 数据来源：厂商/军方公开参数（弹头质量取标称值，初速取标准枪管实测值）。
##   5.56×45 M855 62gr / 920 m/s；5.45×39 7N6 53gr / 880 m/s；
##   7.62×39 M43 123gr / 715 m/s；7.62×51 M80 147gr / 838 m/s；
##   7.62×54R 7N1 151gr / 830 m/s；12.99mm(.50) 648gr / 860 m/s；
##   9×19 124gr / 360 m/s；.45 ACP 230gr / 253 m/s；4.6×30 31gr / 720 m/s；
##   12ga 00 鹿弹 9 颗 × 54gr / 400 m/s。
## 枪重取空枪含光学瞄具的典型值，弹链枪按带半箱弹计。

## 每个口径的弹头质量（克）、初速（米/秒）、火药气体动量系数。
## 气体系数 > 1：枪口喷出的火药气体也带反作用力，步枪约 15~20%，手枪约 10%。
const CARTRIDGES := {
	"556": {"mass_g": 4.0, "velocity": 920.0, "gas": 1.18},
	"545": {"mass_g": 3.4, "velocity": 880.0, "gas": 1.18},
	# 5.8×42mm DBP87：4.2 g 弹头 / 930 m/s，冲量比 5.45 略高、比 5.56 略低。
	# 缺这一条时 cartridge() 返回空字典、抬枪角直接算成 0 度，5.8 全族会变成无后坐。
	"58": {"mass_g": 4.2, "velocity": 930.0, "gas": 1.18},
	"762x39": {"mass_g": 7.9, "velocity": 715.0, "gas": 1.17},
	"762x51": {"mass_g": 9.5, "velocity": 838.0, "gas": 1.20},
	"762x54r": {"mass_g": 9.8, "velocity": 830.0, "gas": 1.20},
	"127x99": {"mass_g": 42.0, "velocity": 860.0, "gas": 1.25},
	# 12.7×55 亚音速重弹：33 g 弹头 / 300 m/s。冲量 9.9 N·s 不算离谱，
	# 但它装在 5.2 kg 的无托枪上、枪托短，抬枪角与横向甩动都比 7.62 大一截。
	# 缴获版 ASH-12 换了更暴烈的装药与更大的方块制退器：出膛速度按 355 m/s、
	# 火药气体系数按 1.65 计（原厂 300 / 1.35），单发冲量约 19.3 N·s，抬枪角 +34%。
	"127x55": {"mass_g": 33.0, "velocity": 355.0, "gas": 1.65},
	"9mm": {"mass_g": 8.0, "velocity": 360.0, "gas": 1.10},
	"45": {"mass_g": 14.9, "velocity": 253.0, "gas": 1.10},
	# .50 AE：300 格令（19.4 g）弹头、470 m/s。冲量约 10.2 N·s，
	# 是 .45 ACP 的 2.7 倍，装在 1.9 kg 的枪上抬枪角自然就大。
	"50ae": {"mass_g": 19.4, "velocity": 470.0, "gas": 1.12},
	"46": {"mass_g": 2.0, "velocity": 720.0, "gas": 1.15},
	"12ga": {"mass_g": 3.5, "velocity": 400.0, "gas": 1.12},
}

## 空枪含瞄具重量（千克）。键是 WeaponDef.id。
const GUN_MASS := {
	"pistol": 1.15, "glock17": 0.91, "m1911": 1.10,
	"p320": 0.84, "deagle": 1.90,
	"smg": 2.90, "mp7": 1.90, "ump45": 2.50,
	"ar15": 3.40, "hk416": 3.60, "ak74": 3.30, "scar_l": 3.60,
	"g36c": 3.00, "akm": 3.47, "dmr": 5.10, "fal": 4.45,
	"svd": 4.30, "m110": 6.60, "m24": 15.0,
	"m249": 8.50, "rpk": 4.80, "m4s90": 3.60,
	# 2026-12-12 新增十把（空枪含瞄具）。没有条目时回退 DEFAULT_MASS 3.5，
	# 4.3 公斤的 AK-47 会被当成 3.5 公斤算，抬枪角偏大。
	"ak47": 4.30, "ak74m": 3.40, "ak12": 3.60,
	"qbz95": 3.40, "qjb95": 4.00, "qbz191": 3.30, "qbz192": 2.90, "qbu191": 4.20,
	"mcx": 3.40,
	"vector": 2.70,
	# ASH-12：空枪 5.2 kg，Boss 级巨口径无托枪。
	"ash12": 5.20,
	# AA-12：空枪+20发弹鼓 22 kg。极重枪身把自由后坐能量摊薄，抬枪角落到「中偏小」。
	"aa12": 22.0,
}
const DEFAULT_MASS := 3.5

## 抬枪角标定：度数 = PITCH_GAIN × (自由后坐能量)^0.4
const PITCH_GAIN := 1.5
const ENERGY_EXPONENT := 0.4
## 腰射没有枪托抵肩，枪口抬得更高；举镜抵肩、贴腮，抬枪被压掉一小截。
## 姿态系数同时作用于镜头抬枪角与枪模视觉后推，两条链路共用一个来源。
## 腰射 1.40 相对原始 1.15 多抬约 22%；举镜 0.84 相对 0.92 压低约 9%。
const HIP_GAIN := 1.40
const ADS_GAIN := 0.84
## 枪模视觉后推：与抬枪角同源，只是换成模型弹簧的位移量。
const VISUAL_GAIN := 0.085
## 水平甩动与垂直抬枪的比例。轻/短枪口乱跳得多，重枪与支架越稳。
const YAW_RATIO := {
	"pistol": 0.32, "smg": 0.30, "shotgun": 0.35,
	"lmg": 0.18, "sniper": 0.26, "rifle": 0.22,
}


static func gun_mass(def: WeaponDef) -> float:
	if def == null:
		return DEFAULT_MASS
	return float(GUN_MASS.get(def.id, DEFAULT_MASS))


static func cartridge(def: WeaponDef) -> Dictionary:
	if def == null:
		return {}
	return CARTRIDGES.get(def.caliber_id, {})


## 一发（霰弹算一整发，9 颗弹丸叠加）的弹头动量冲量，单位 N·s。
static func impulse(def: WeaponDef) -> float:
	var c := cartridge(def)
	if c.is_empty():
		return 0.0
	var pellets := 1
	if def != null and def.pellets > 1:
		pellets = def.pellets
	var bullet_kg := float(c["mass_g"]) / 1000.0 * float(pellets)
	return bullet_kg * float(c["velocity"]) * float(c["gas"])


## 自由后坐能量（焦耳）。这是物理量，不受玩家姿态影响。
static func free_energy(def: WeaponDef) -> float:
	var j := impulse(def)
	var m := gun_mass(def)
	if j <= 0.0 or m <= 0.0:
		return 0.0
	return j * j / (2.0 * m)


## 单发抬枪角（度）。ammo_mult 是这一发相对标准弹的冲量倍率，
## 热弹/重弹比标准弹更顶肩，按 0.8 次幂作用到抬枪角上。
static func pitch_deg(def: WeaponDef, ammo_mult := 1.0) -> float:
	var e := free_energy(def)
	if e <= 0.0:
		return 0.0
	return PITCH_GAIN * pow(e, ENERGY_EXPONENT) * pow(maxf(ammo_mult, 0.1), 0.8)


## 当前姿态的后坐系数：举镜 0.84、腰射 1.40。
static func stance_gain(aiming: bool) -> float:
	return ADS_GAIN if aiming else HIP_GAIN


## 水平甩动相对垂直抬枪的比例，直接交给 Player.add_recoil 当 horizontal_scale。
static func yaw_ratio(def: WeaponDef) -> float:
	if def == null:
		return 0.22
	return float(YAW_RATIO.get(def.model_style, 0.22))


## 枪模弹簧的每发冲量（旧实现里就是 def.recoil 的等价量），只影响视觉。
static func visual_kick(def: WeaponDef, ammo_mult := 1.0) -> float:
	var e := free_energy(def)
	if e <= 0.0:
		return 0.0
	return VISUAL_GAIN * pow(e, ENERGY_EXPONENT) * pow(maxf(ammo_mult, 0.1), 0.8)
