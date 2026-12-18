class_name Items

## DLC 覆盖层：const 表只读，改不了，只能在查询函数返回前把包里的补丁合进来。
const DlcManagerScript := preload("res://scripts/game/dlc_manager.gd")

## 静态物品表：配件 / 装备 / 消耗品 / 弹药。
##
## 全部用数组而不是以 id 为键的字典：枪口与握把都有名为 none 的原厂条目，
## 弹匣与枪托都叫 standard，用数组才能让同名 id 各归各的槽位。


# ---------------------------------------------------------------- 配件

## 平铺八个槽位。laser / light / barrel 是后加的，不做嵌套挂载。
const SLOTS := ["muzzle", "optic", "grip", "mag", "stock", "light", "barrel"]

const SLOT_NAME := {
	"muzzle": "枪口",
	"optic": "瞄具",
	"grip": "握把",
	"mag": "弹匣",
	"stock": "枪托",
	"light": "配件",
	"barrel": "枪管",
}

## 数值字段全部是倍率，供武器系统逐槽相乘。
## 瞄具的具体倍率由瞄具代理实现，这里只保留 id 与显示名。
const ATTACHMENTS := [
	# ---- 枪口 ----
	{"id": "none", "name": "无", "slot": "muzzle", "price": 0,
		"spread_mult": 1.0, "recoil_mult": 1.0, "flash_mult": 1.0, "noise_mult": 1.0,
		"desc": "原厂枪口，无附加装置。"},
	{"id": "flash_hider", "name": "A2 鸟笼消焰器", "slot": "muzzle", "price": 260,
		"spread_mult": 1.0, "recoil_mult": 0.98, "flash_mult": 0.28, "noise_mult": 1.0,
		"desc": "美军制式鸟笼消焰器，把枪口焰压到原来的三成，夜里不容易暴露位置。"},
	{"id": "compensator", "name": "SureFire SFMB 制退器", "slot": "muzzle", "price": 480,
		"spread_mult": 0.88, "recoil_mult": 0.62, "flash_mult": 1.05, "noise_mult": 1.0,
		"stamina_mult": 1.15, "ergo_penalty": 0.03,
		"desc": "侧向导气制退器，后坐力压掉近四成，连发时枪口几乎不跳；代价是气体会往后喷，每发更费体力。"},
	{"id": "suppressor", "name": "SureFire SOCOM 消音器", "slot": "muzzle", "price": 820,
		"spread_mult": 0.94, "recoil_mult": 0.82, "flash_mult": 0.0, "noise_mult": 0.22,
		"desc": "快拆式消音器，枪声降到底噪，枪口焰完全消失，后坐也顺带压了一截。"},
	{"id": "comp_light", "name": "轻型补偿器", "slot": "muzzle", "price": 380,
		"spread_mult": 0.95, "recoil_mult": 0.78, "flash_mult": 1.0, "noise_mult": 1.0,
		"stamina_mult": 1.08, "ergo_penalty": 0.02,
		"desc": "铝合金轻型补偿器，压枪口上跳，体力代价也最小。"},
	{"id": "muzzle_brake", "name": "三室制退器", "slot": "muzzle", "price": 560,
		"spread_mult": 1.02, "recoil_mult": 0.55, "flash_mult": 1.15, "noise_mult": 1.0,
		"stamina_mult": 1.30, "ergo_penalty": 0.05,
		"desc": "三腔制退，后坐压得最狠；代价是每发都要用身体扛住这股反冲，连射很快掉体力。"},
	{"id": "muzzle_flash_hd", "name": "四叉消焰器", "slot": "muzzle", "price": 340,
		"spread_mult": 1.0, "recoil_mult": 0.96, "flash_mult": 0.18, "noise_mult": 1.0,
		"desc": "四叉消焰结构，夜间几乎看不到枪口焰，控枪提升有限。"},
	{"id": "muzzle_supp_heavy", "name": "重型消音器", "slot": "muzzle", "price": 1080,
		"spread_mult": 0.90, "recoil_mult": 0.78, "flash_mult": 0.0, "noise_mult": 0.18,
		"desc": "加长重型消音器，枪声与枪口焰都压到最低，但明显增加枪口重量。"},

	# ---- 瞄具（id 由瞄具系统约定，不要改） ----
	{"id": "iron_ar", "name": "AR 觇孔机瞄", "slot": "optic", "price": 0,
		"desc": "AR 系原厂觇孔照门与 A2 准星座，举镜最快、视野最开阔。"},
	{"id": "iron_ak", "name": "AK 缺口机瞄", "slot": "optic", "price": 0,
		"desc": "AK 系原厂缺口式照门，视野开阔但没有放大倍率。"},
	{"id": "iron_pistol", "name": "手枪三点机瞄", "slot": "optic", "price": 0,
		"desc": "手枪原厂三点准星，轻便、举镜极快。"},
	{"id": "reddot_micro", "name": "Trijicon RMR 微型红点", "slot": "optic", "price": 360,
		"desc": "无镜筒的微型红点，索敌快、视野干净。"},
	{"id": "reddot_tube", "name": "Aimpoint CompM4 筒式红点", "slot": "optic", "price": 420,
		"desc": "制式镜筒红点，光点清晰，适合作战距离内的快速瞄准。"},
	{"id": "holo_sq", "name": "EOTech EXPS3 全息", "slot": "optic", "price": 620,
		"desc": "方形全息分划，镜体较重但据枪更稳。"},
	{"id": "prism2x", "name": "Trijicon ACOG 2x 棱镜", "slot": "optic", "price": 760,
		"desc": "2 倍定倍棱镜，中近距离索敌与精度兼顾。"},
	{"id": "scope4x", "name": "Trijicon ACOG TA31 4x", "slot": "optic", "price": 980,
		"desc": "四倍战术镜，中远距离射击专用，近战视野很窄。"},
	{"id": "prism_thermal", "name": "FLIR 热成像棱镜", "slot": "optic", "price": 1480,
		"desc": "白热画中画棱镜，隔着烟雾和暗处也能把热源挑出来。"},
	{"id": "scope6x", "name": "Vortex Razor HD Gen III 8x", "slot": "optic", "price": 1480,
		"desc": "八倍密位分划镜，大图远段（150 米外）专用，举镜最慢。"},
	{"id": "flip_1_3", "name": "Sig Sauer ROMEO8T + Juliet3 3×", "slot": "optic", "price": 1580,
		"desc": "全息 + 3 倍翻转：开镜滚轮翻起/放倒放大镜，3 倍档不叠准星。"},
	{"id": "stack_1_6", "name": "Aimpoint COMPM4 + 4× 叠装", "slot": "optic", "price": 1980,
		"desc": "上面筒状红点、下面 4 倍镜；开镜滚轮切换两套光路。"},

	# ---- 握把（削弱幅度调小：握把只做锦上添花，不再一装就质变） ----
	{"id": "none", "name": "无", "slot": "grip", "price": 0,
		"recoil_mult": 1.0, "spread_hip_mult": 1.0,
		"desc": "原厂护木，不带前握把。"},
	{"id": "vertical", "name": "Magpul RVG 垂直握把", "slot": "grip", "price": 320,
		"recoil_mult": 0.93, "spread_hip_mult": 0.98,
		"desc": "垂直前握把，压后坐效果最好，但提升幅度有限。"},
	{"id": "angled", "name": "Magpul AFG-2 斜角握把", "slot": "grip", "price": 400,
		"recoil_mult": 0.96, "spread_hip_mult": 0.93,
		"desc": "兼顾控枪与腰射，压后坐不如垂直握把。"},
	{"id": "grip_ergo", "name": "人体工学握把", "slot": "grip", "price": 360,
		"recoil_mult": 0.95, "spread_hip_mult": 0.94,
		"desc": "贴合手掌的人体工学角度，连续据枪更省力。"},
	{"id": "grip_stubby", "name": "短垂直握把", "slot": "grip", "price": 340,
		"recoil_mult": 0.94, "spread_hip_mult": 1.0,
		"desc": "缩短的垂直握把，压后坐接近标准垂直握把，不易钩挂。"},
	{"id": "grip_handstop", "name": "手挡握把", "slot": "grip", "price": 300,
		"recoil_mult": 0.98, "spread_hip_mult": 0.90,
		"desc": "低矮的手挡结构，腰射指向性最好，压后坐提升有限。"},

	# ---- 弹匣 ----
	# 四档口径基准：20 发快拔 / 35 发扩容 / 45 发小型弹鼓 / 60 发弹鼓。
	# 各口径的实际容量见 MAG_CAPS，未列出的口径回退到出厂容量 × mag_mult。
	# 霰弹枪与部分栓动/精确步枪的兼容性由 attachment_allowed() 统一裁决。
	{"id": "standard", "name": "标准弹匣", "slot": "mag", "price": 0,
		"mag_mult": 1.0,
		"desc": "原厂弹匣，容量按枪械出厂规格。"},
	{"id": "quick", "name": "Magpul 快拔弹匣", "slot": "mag", "price": 460,
		"mag_mult": 0.67, "reload_mult": 0.75, "ergo_penalty": 0.02,
		"desc": "短弹匣，换弹时间缩短 25%。"},
	{"id": "extended", "name": "SureFire 扩容弹匣", "slot": "mag", "price": 520,
		"mag_mult": 1.17, "reload_mult": 1.08, "ergo_penalty": 0.06,
		"desc": "扩容弹匣，比标准匣更长，换弹略慢。"},
	{"id": "drum_45", "name": "X-Products 小型弹鼓", "slot": "mag", "price": 760,
		"mag_mult": 1.5, "reload_mult": 1.15, "ergo_penalty": 0.09,
		"desc": "小型弹鼓，容量更大，换弹明显变慢。"},
	{"id": "drum_60", "name": "Magpul 弹鼓", "slot": "mag", "price": 980,
		"mag_mult": 2.0, "reload_mult": 1.25, "ergo_penalty": 0.12,
		"desc": "弹鼓，容量翻倍，重量与换弹速度代价最大。"},

	# ---- 枪托（stamina_mult 影响每发子弹的体力消耗） ----
	{"id": "standard", "name": "标准枪托", "slot": "stock", "price": 0,
		"recoil_mult": 1.0, "ads_speed_mult": 1.0, "stamina_mult": 1.0,
		"desc": "原厂枪托。"},
	{"id": "light", "name": "Magpul CTR 轻型枪托", "slot": "stock", "price": 300,
		"recoil_mult": 1.08, "ads_speed_mult": 1.15, "stamina_mult": 1.06, "ergo_penalty": 0.02,
		"desc": "骨架化枪托，举镜更快，代价是后坐和体力消耗都略增。"},
	{"id": "heavy", "name": "Magpul UBR 重型枪托", "slot": "stock", "price": 380,
		"recoil_mult": 0.82, "ads_speed_mult": 0.88, "stamina_mult": 0.72,
		"desc": "配重枪托，后坐更小、每发消耗的体力也更少，但举镜变慢。"},
	{"id": "stock_carbon", "name": "碳纤维轻型枪托", "slot": "stock", "price": 420,
		"recoil_mult": 1.05, "ads_speed_mult": 1.22, "stamina_mult": 1.04, "ergo_penalty": 0.03,
		"desc": "碳纤维骨架枪托，举镜最快，后坐与体力消耗略增。"},
	{"id": "stock_precision", "name": "精确射手枪托", "slot": "stock", "price": 480,
		"recoil_mult": 0.86, "ads_speed_mult": 0.92, "stamina_mult": 0.85,
		"desc": "可调贴腮的精确射手枪托，兼顾后坐控制与据枪稳定。"},
	{"id": "stock_sniper", "name": "战术狙击枪托", "slot": "stock", "price": 620,
		"recoil_mult": 0.78, "ads_speed_mult": 0.82, "stamina_mult": 0.70,
		"desc": "重型狙击枪托，后坐与体力消耗最低，举镜最慢。"},

	# ---- 战术手电 / 激光（同一个“配件”槽） ----
	{"id": "light_none", "name": "无手电", "slot": "light", "price": 0,
		"desc": "不装战术手电。"},
	{"id": "light_tac", "name": "SureFire X300 战术手电", "slot": "light", "price": 380,
		"desc": "强光手电，照亮前方，但会暴露你的位置。"},
	{"id": "light_ir", "name": "AN/PEQ-2 红外手电", "slot": "light", "price": 520,
		"desc": "红外照明，裸眼几乎不可见，戴夜视仪时能把前方照亮。"},
	{"id": "light_combo", "name": "PEQ-15 组合激光手电", "slot": "light", "price": 720,
		"spread_hip_mult": 0.85,
		"desc": "可见光手电与可见激光一体，按 L 循环四种状态。"},
	{"id": "light_ir_combo", "name": "PEQ-15 红外激光手电", "slot": "light", "price": 980,
		"spread_hip_mult": 0.85,
		"desc": "红外照明与红外激光一体，裸眼不可见，只有夜视仪能看到。"},
	{"id": "laser_red", "name": "PEQ-15 红色激光", "slot": "light", "price": 420,
		"spread_hip_mult": 0.82,
		"desc": "可见红色激光，腰射指示落点。"},
	{"id": "laser_ir", "name": "AN/PEQ-2 红外激光", "slot": "light", "price": 680,
		"spread_hip_mult": 0.75,
		"desc": "红外激光，肉眼不可见但对 AI 无效果（本作只做腰射加成）。"},

	# ---- 枪管（小幅改伤害与散布，举镜速度交给武器系统处理） ----
	{"id": "barrel_std", "name": "标准枪管", "slot": "barrel", "price": 0,
		"damage_mult": 1.0, "spread_mult": 1.0,
		"desc": "原厂枪管。"},
	{"id": "barrel_long", "name": "加长枪管", "slot": "barrel", "price": 560,
		"damage_mult": 1.05, "spread_mult": 0.9,
		"desc": "更长枪管，伤害与精度小幅提升，但举镜变慢。"},
	{"id": "barrel_short", "name": "短枪管", "slot": "barrel", "price": 420,
		"damage_mult": 0.97, "spread_mult": 1.12,
		"desc": "短枪管，机动性更好但精度下降。"},

	# ---- 塔科夫扩编（2026-12）：新增配件与瞄具，价格梯度接在原有档位之后 ----
	{"id": "muzzle_supp_compact", "name": "紧凑型消音器", "slot": "muzzle", "price": 640,
		"spread_mult": 0.97, "recoil_mult": 0.88, "flash_mult": 0.0, "noise_mult": 0.30,
		"ergo_penalty": 0.02,
		"desc": "短款快拆消音器，消音效果略逊于全尺寸，但几乎不拖累举镜。"},
	{"id": "grip_bipod", "name": "两脚架握把", "slot": "grip", "price": 540,
		"recoil_mult": 0.88, "spread_hip_mult": 1.05, "ergo_penalty": 0.05,
		"desc": "带折叠两脚架的前握把，据枪压后坐最稳，腰射指向性略差。"},
	{"id": "stock_skeleton", "name": "骨架化伸缩枪托", "slot": "stock", "price": 360,
		"recoil_mult": 1.04, "ads_speed_mult": 1.18, "stamina_mult": 1.02, "ergo_penalty": 0.02,
		"desc": "镂空伸缩托，举镜快、重量轻，后坐控制略逊于实心托。"},
	{"id": "mag_pmag40", "name": "PMAG 40 发弹匣", "slot": "mag", "price": 680,
		"mag_mult": 1.33, "reload_mult": 1.10, "ergo_penalty": 0.07,
		"desc": "40 发聚合物弹匣，容量与换弹速度介于扩容匣与弹鼓之间。"},
	{"id": "light_uv", "name": "双光谱战术灯", "slot": "light", "price": 560,
		"spread_hip_mult": 0.90,
		"desc": "可见光/红外双光谱照明，腰射加成略低于纯激光。"},
	{"id": "barrel_heavy", "name": "重型比赛枪管", "slot": "barrel", "price": 720,
		"damage_mult": 1.08, "spread_mult": 0.85,
		"desc": "加厚比赛级枪管，精度与伤害提升最大，重量也最大。"},
	{"id": "reddot_open", "name": "开放式微型红点", "slot": "optic", "price": 300,
		"desc": "无镜筒开放红点，比 RMR 更轻更便宜，视野同样干净。"},
	{"id": "lpvo_1_8", "name": "1-8× 低倍率可变镜", "slot": "optic", "price": 2280,
		"desc": "1 到 8 倍连续变倍，近战远射一镜通吃，开镜滚轮调倍率。"},
]


## 弹匣容量按口径显式配置：同一款弹匣装在不同口径的枪上，弹匣井能容纳的弹数不同。
## 键是弹匣 id，值按 WeaponDef.caliber_id 查；没列出的口径回退到出厂容量 × mag_mult。
const MAG_CAPS := {
	"quick": {"556": 20, "545": 20, "762x39": 20, "762x51": 10,
		"762x54r": 5, "9mm": 20, "45": 12, "46": 20, "127x99": 3},
	"extended": {"556": 35, "545": 35, "762x39": 35, "762x51": 25,
		"9mm": 35, "45": 25, "46": 40},
	"drum_45": {"556": 45, "545": 45, "762x39": 45, "762x51": 30,
		"9mm": 45, "45": 30, "46": 45},
	"drum_60": {"556": 60, "545": 60, "762x39": 60, "762x51": 40,
		"9mm": 60, "45": 50, "46": 60},
	"mag_pmag40": {"556": 40, "545": 40, "762x39": 40, "762x51": 25,
		"9mm": 40, "45": 30, "46": 40},
}


static func all_attachments() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for a: Dictionary in ATTACHMENTS:
		out.append(a)
	return out


static func attachment(id: String) -> Dictionary:
	for a: Dictionary in ATTACHMENTS:
		if String(a.get("id", "")) == id:
			return a
	return {}


static func attachments_for_slot(slot: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for a: Dictionary in ATTACHMENTS:
		if String(a.get("slot", "")) == slot:
			out.append(a)
	return out


## 按“槽位 + id”查配件。none/standard 在多个槽位重名，不能只按 id 取首条。
static func attachment_in_slot(slot: String, id: String) -> Dictionary:
	for a: Dictionary in ATTACHMENTS:
		if String(a.get("slot", "")) == slot and String(a.get("id", "")) == id:
			return a
	return {}


static func optics() -> Array[Dictionary]:
	return attachments_for_slot("optic")


## 某件配件能否装到指定枪上。部署台、背包与 GameState 共用这一条规则，
## 避免 UI 里能点、实际装不上，或旧存档把不合规配件塞进枪里。
## 未收录的 weapon_id 返回 true，保持旧调用方（配装预设/联机）不因缺数据被卡死。
## 手枪可用的瞄具白名单：4x/6x/棱镜/热像/组合镜一律拒绝。
const PISTOL_OPTICS := ["iron_pistol", "iron_ar", "iron_ak", "reddot_micro"]


static func attachment_allowed(aid: String, weapon_id: String, slot := "") -> bool:
	var a := attachment_in_slot(slot, aid) if slot != "" else attachment(aid)
	if a.is_empty():
		return false
	var resolved_slot := String(a.get("slot", ""))
	# 手枪只认机瞄与微型红点：4x/6x/棱镜/热成像/组合镜都装不上。
	if resolved_slot == "optic":
		var optic_def: WeaponDef = WeaponDefs.by_id(weapon_id)
		if optic_def != null and optic_def.slot == "sidearm":
			return aid in PISTOL_OPTICS
		return true
	# 激光/手电/枪管不做枪型限制：有对应槽位的枪都能装。
	if resolved_slot in ["light", "barrel"]:
		return true
	# 原厂默认件只是“卸下/保持原状”，除 mag 外都允许，避免手枪连“无握把”都选不了。
	if resolved_slot != "mag" and aid == default_attachment(resolved_slot):
		return true
	var def: WeaponDef = WeaponDefs.by_id(weapon_id)
	if def == null:
		return true
	var style: String = def.model_style
	match resolved_slot:
		"mag":
			# 霰弹枪是管式装填，不装任何可拆弹匣配件。
			if style == "shotgun":
				return false
			# 栓动/精确步枪的弹匣井放不下加长扩容匣与弹鼓；dmr（MK14）可以。
			var long_mag := aid.begins_with("extended") or aid.begins_with("drum")
			# ASH-12 的弹匣井只吃原厂十发匣：扩容与弹鼓一律装不上。
			if long_mag and (def.id == "m24" or def.id == "svd" or def.id == "ash12"):
				return false
			return true
		"muzzle":
			return style != "pistol"
		"stock":
			return style != "pistol"
		"grip":
			return style != "pistol" and style != "shotgun"
	return true


## 指定弹匣装在某把枪上的容量。caliber_id 决定口径档，base_size 是该枪出厂容量。
## 查不到弹匣（旧存档的已删除 id）时按出厂容量处理，避免读档后弹匣容量为 0。
static func mag_capacity(aid: String, caliber_id: String, base_size: int) -> int:
	var a := attachment_in_slot("mag", aid)
	if a.is_empty():
		return maxi(1, base_size)
	var caps: Dictionary = MAG_CAPS.get(aid, {})
	if caps.has(caliber_id):
		return maxi(1, int(caps[caliber_id]))
	return maxi(1, int(round(float(base_size) * float(a.get("mag_mult", 1.0)))))


static func is_attachment(id: String) -> bool:
	return not attachment(id).is_empty()


## 某槽位未装任何配件时应显示的默认 id。
static func default_attachment(slot: String) -> String:
	match slot:
		"muzzle", "grip":
			return "none"
		"mag", "stock":
			return "standard"
		"light":
			return "light_none"
		"barrel":
			return "barrel_std"
	return ""


# ---------------------------------------------------------------- 装备
#
# 旧 GEAR 表（helmet_1 / armor_1 / rig_light ...）保留给旧部署台、背包和
# 暂停菜单过渡使用，已标记废弃。护甲/头盔/胸挂请用下面的
# ARMOR_CARRIERS / HELMETS / RIGS（护甲系统 2.0）。

const GEAR := [
	# ---- 头盔 ----
	{"id": "none", "name": "无", "slot": "helmet", "price": 0, "level": 0,
		"desc": "不戴头盔。"},
	{"id": "helmet_1", "name": "一级头盔", "slot": "helmet", "price": 800, "level": 1,
		"desc": "轻型头盔，减轻破片伤害。"},
	{"id": "helmet_2", "name": "二级头盔", "slot": "helmet", "price": 1600, "level": 2,
		"desc": "标准防弹头盔，能挡住部分手枪弹。"},
	{"id": "helmet_3", "name": "三级头盔", "slot": "helmet", "price": 2800, "level": 3,
		"desc": "重型头盔，正面防护最好。"},

	# ---- 防弹衣 ----
	{"id": "armor_1", "name": "一级防弹衣", "slot": "armor", "price": 1000, "level": 1,
		"desc": "轻型软质插板，主要挡手枪弹。"},
	{"id": "armor_2", "name": "二级防弹衣", "slot": "armor", "price": 2000, "level": 2,
		"desc": "标准前后插板，防护与行动速度的平衡点。"},
	{"id": "armor_3", "name": "三级防弹衣", "slot": "armor", "price": 3200, "level": 3,
		"desc": "带侧板的重型防弹衣，挡弹概率最高。"},

	# ---- 胸挂（纯展示，不做负重与容量惩罚） ----
	{"id": "rig_light", "name": "轻型胸挂", "slot": "rig", "price": 500, "level": 0,
		"desc": "轻便弹挂，背着不碍事。"},
	{"id": "rig_heavy", "name": "重型胸挂", "slot": "rig", "price": 1100, "level": 1,
		"desc": "满载弹匣袋的突击胸挂，外观更重。"},
]


static func all_gear() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g: Dictionary in GEAR:
		out.append(g)
	return out


static func gear(id: String) -> Dictionary:
	for g: Dictionary in GEAR:
		if String(g.get("id", "")) == id:
			return g
	return {}


static func gear_for_slot(slot: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g: Dictionary in GEAR:
		if String(g.get("slot", "")) == slot:
			out.append(g)
	return out


static func gear_by_level(slot: String, level: int) -> Dictionary:
	for g: Dictionary in GEAR:
		if String(g.get("slot", "")) == slot and int(g.get("level", -1)) == level:
			return g
	return {}


static func is_gear(id: String) -> bool:
	return not gear(id).is_empty()


# ---------------------------------------------------------------- 防弹插板
#
# 部署台的护甲选项从"等级"改成"插板"。armor_level 仍保留，只用于旧存档兼容
# 和"有没有护甲"的判断；真正挡住子弹的概率由 block_base 决定
# （见 Loadout.block_chance），移动速度惩罚由 speed_mult 决定。
# legacy_level 是旧存档 armor_level 与插板之间的映射：
#   0 → none / 1 → composite / 2 → pe / 3 → ceramic。
# 钢制板没有对应的旧等级，保存后退回 composite，属于已知的兼容损失。

const PLATES := [
	{"id": "plate_none", "name": "无插板", "feature": "不防护",
		"block_base": 0.0, "block_bonus": 0.0, "speed_mult": 1.0,
		"price": 0, "legacy_level": 0,
		"desc": "不携带防弹插板，行动最轻便。"},
	{"id": "plate_ceramic", "name": "陶瓷复合板 Level IV", "feature": "防护最高，但重、耐久低",
		"block_base": 0.70, "block_bonus": 0.15, "speed_mult": 0.94,
		"price": 3200, "legacy_level": 3,
		"desc": "四级陶瓷复合插板，能挡住多数步枪弹，重量与耐久是代价。"},
	{"id": "plate_pe", "name": "超高分子量聚乙烯板 Level III", "feature": "最轻，几乎不影响机动",
		"block_base": 0.60, "block_bonus": 0.10, "speed_mult": 0.99,
		"price": 2200, "legacy_level": 2,
		"desc": "PE 纤维插板，重量最轻，机动损失几乎察觉不到。"},
	{"id": "plate_steel", "name": "钢制防弹板 Level III+", "feature": "便宜耐用，但最重",
		"block_base": 0.65, "block_bonus": 0.12, "speed_mult": 0.93,
		"price": 1600, "legacy_level": 1,
		"desc": "钢制插板，价格低、耐用，但重量最大。"},
	{"id": "plate_composite", "name": "复合陶瓷板 Level III", "feature": "均衡入门",
		"block_base": 0.50, "block_bonus": 0.08, "speed_mult": 0.97,
		"price": 1200, "legacy_level": 1,
		"desc": "入门级复合陶瓷板，挡弹与重量都比较均衡。"},
]


static func all_plates() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for p: Dictionary in PLATES:
		out.append(p)
	return out


static func plate(id: String) -> Dictionary:
	for p: Dictionary in PLATES:
		if String(p.get("id", "")) == id:
			return p
	return {}


static func is_plate(id: String) -> bool:
	return not plate(id).is_empty()


static func plate_ids() -> Array[String]:
	var out: Array[String] = []
	for p: Dictionary in PLATES:
		out.append(String(p.get("id", "")))
	return out


## 旧存档的 armor_level（0-3）映射到插板。只用于读档兼容。
static func plate_from_legacy_level(level: int) -> String:
	match clampi(level, 0, 3):
		1:
			return "plate_composite"
		2:
			return "plate_pe"
		3:
			return "plate_ceramic"
	return "plate_none"


## 插板对应的旧 armor_level，供存档写出与"是否有护甲"判断使用。
static func legacy_level_for_plate(id: String) -> int:
	return int(plate(id).get("legacy_level", 0))


# ---------------------------------------------------------------- 护甲系统 2.0
#
# 旧 PLATES 表（plate_none / plate_ceramic / ...）保留给旧存档、旧部署台和
# 暂停菜单过渡使用，已标记废弃。新系统拆成四张表：
#   PLATE_MATERIALS  插板材质（影响重量、价格、少量挡弹加成）
#   PLATE_LEVELS     插板等级（决定基础挡弹率与价格）
#   ARMOR_CARRIERS   防弹衣载体（本身不挡弹，决定插板位与覆盖部位）
#   HELMETS          头盔（无插板，防护完全由型号决定）
#   RIGS             胸挂（决定携带弹匣数）
# 最终挡弹率 = PLATE_LEVELS.block + PLATE_MATERIALS.block_bonus，上限 95%。

## 插板材质。决定单块重量、价格、挡弹加成，以及耐久上限与磨损速度。
## durability 是 I 级板的耐久上限，等级越高板越厚（见 PLATE_LEVELS.hp_mult）。
## wear 是每挡下一发掉多少耐久的倍率：陶瓷一次掉得多，钢制几乎不掉。
const PLATE_MATERIALS := [
	{"id": "ceramic", "name": "陶瓷", "block_bonus": 0.18, "weight": 1.2, "price_mult": 1.8,
		"durability": 100.0, "wear": 1.4,
		"desc": "挡弹率最高，但每挡一发掉耐久最快，连吃几发就碎。"},
	{"id": "pe", "name": "聚乙烯", "block_bonus": 0.08, "weight": 0.7, "price_mult": 1.4,
		"durability": 70.0, "wear": 0.85,
		"desc": "最轻、几乎不影响机动，耐久池薄，靠轻量化取胜。"},
	{"id": "steel", "name": "钢制", "block_bonus": 0.04, "weight": 1.7, "price_mult": 0.6,
		"durability": 190.0, "wear": 0.5,
		"desc": "最重、挡弹率偏低，但耐久极高且几乎不磨损，能一直扛。"},
	{"id": "composite", "name": "复合", "block_bonus": 0.10, "weight": 1.0, "price_mult": 1.0,
		"durability": 130.0, "wear": 1.0,
		"desc": "陶瓷与聚合物复合，挡弹与耐久都在中间，均衡选择。"},
]

## 插板防护等级。最终挡弹率 = 等级基础 + 材质加成；hp_mult 放大耐久上限。
const PLATE_LEVELS := [
	{"level": 1, "block": 0.30, "name": "I 级", "price": 400, "hp_mult": 1.0},
	{"level": 2, "block": 0.45, "name": "II 级", "price": 800, "hp_mult": 1.15},
	{"level": 3, "block": 0.60, "name": "III 级", "price": 1500, "hp_mult": 1.3},
	{"level": 4, "block": 0.72, "name": "IV 级", "price": 2600, "hp_mult": 1.45},
]

## 分部位插板容量：每个部位独立上限，同一部位可以叠多块插板。
## 一块插板只保护自己所在的部位；叠得多等于耐久池更厚，但重量线性上升。
## 部位 id 与 Loadout.resolve_part() 的返回值一致。
const PLATE_PART_CAPS := {
	"chest": 4,
	"abdomen": 2,
	"back": 4,
	"left_shoulder": 1,
	"right_shoulder": 1,
	"left_side": 1,
	"right_side": 1,
}

## 部位展示顺序：从正面胸口往下，再肩、侧，最后背面。
const PLATE_PART_ORDER := [
	"chest", "abdomen", "left_shoulder", "right_shoulder",
	"left_side", "right_side", "back",
]

const PLATE_PART_LABELS := {
	"chest": "胸部",
	"abdomen": "腹部",
	"back": "背部",
	"left_shoulder": "左肩",
	"right_shoulder": "右肩",
	"left_side": "左侧躯干",
	"right_side": "右侧躯干",
}

## 窄处（背包装备栏、结算行）用的短名，避免一行塞不下七个部位。
const PLATE_PART_SHORT := {
	"chest": "胸",
	"abdomen": "腹",
	"back": "背",
	"left_shoulder": "左肩",
	"right_shoulder": "右肩",
	"left_side": "左肋",
	"right_side": "右肋",
}

## 防弹衣载体：本身不挡弹，决定哪些部位可以挂插板。
## 每个部位能挂几块由 PLATE_PART_CAPS 决定，载体不再设"总板数"上限：
## 想堆满就得吃满重量，机动性代价由 total_weight() 统一结算。
## weight 是背心本体的公斤数，插板另算（见 PLATE_MATERIALS.weight）。
const ARMOR_CARRIERS := [
	{"id": "carrier_none", "name": "无防弹衣", "weight": 0.0, "price": 0,
		"parts": [], "desc": "不穿防弹衣，无法安装插板。"},
	{"id": "carrier_light", "name": "轻型携板背心", "weight": 1.0, "price": 800,
		"parts": ["chest", "back"], "desc": "只能挂前后板，最轻便，适合只要正面防护的打法。"},
	{"id": "carrier_assault", "name": "突击背心", "weight": 2.0, "price": 1800,
		"parts": ["chest", "abdomen", "back", "left_side", "right_side"],
		"desc": "前后加腹部与两侧，覆盖躯干主要投影，机动与防护均衡。"},
	{"id": "carrier_heavy", "name": "重型板载背心", "weight": 3.0, "price": 2800,
		"parts": ["chest", "abdomen", "back", "left_shoulder", "right_shoulder",
			"left_side", "right_side"],
		"desc": "全部七个部位都能挂板，堆满后防护最全面，但机动性最差。"},
]


## 单个部位最多能挂几块插板。未知部位返回 0。
static func plate_part_capacity(part: String) -> int:
	return int(PLATE_PART_CAPS.get(part, 0))


static func plate_part_label(part: String) -> String:
	return String(PLATE_PART_LABELS.get(part, part))


## 短名：背包这种窄栏用，一行能放下全部部位。
static func plate_part_short(part: String) -> String:
	return String(PLATE_PART_SHORT.get(part, part))


## 载体可挂板的部位，顺序按 PLATE_PART_ORDER 重排，界面不用再排一次。
static func carrier_parts(id: String) -> Array[String]:
	var out: Array[String] = []
	var carrier := armor_carrier(id)
	var raw: Variant = carrier.get("parts", [])
	if typeof(raw) != TYPE_ARRAY:
		return out
	for part in PLATE_PART_ORDER:
		if String(part) in raw:
			out.append(String(part))
	return out


## 载体所有部位加起来的插板总容量（不是"必须装几块"，只是上限）。
static func carrier_capacity(id: String) -> int:
	var total := 0
	for part in carrier_parts(id):
		total += plate_part_capacity(part)
	return total

## 头盔：无插板，防护完全由材质和切型决定。parts 对应 Loadout.HELMET_PARTS。
## weight 是头盔公斤数，直接计入移速与体力回复惩罚；面罩/护颚越大越重。
const HELMETS := [
	{"id": "helmet_none", "name": "无头盔", "block": 0.00, "weight": 0.0, "price": 0,
		"vision_occlusion": 0.0, "parts": [], "desc": "不戴头盔。"},
	{"id": "helmet_steel", "name": "M1 钢盔", "block": 0.25, "weight": 1.0, "price": 400,
		"vision_occlusion": 0.04, "parts": ["top"], "desc": "二战遗留钢盔，只护头顶。"},
	{"id": "helmet_fast", "name": "FAST MT 高切", "block": 0.45, "weight": 0.9, "price": 1500,
		"vision_occlusion": 0.09, "parts": ["top", "high_cut"], "desc": "轻量化高切盔，只压帽檐一圈，便于佩戴耳机；代表性的现代战斗盔，防护与机动平衡。"},
	{"id": "helmet_uhmwpe", "name": "UHMWPE 低切", "block": 0.55, "weight": 1.0, "price": 2400,
		"vision_occlusion": 0.10, "parts": ["top", "low_cut", "ears"], "desc": "低切盔带护耳，左右和下方视野收窄，防护面积明显大于高切盔。"},
	{"id": "helmet_altyn", "name": "Altyn 钛合金全罩", "block": 0.72, "weight": 2.6, "price": 4600,
		"vision_occlusion": 0.45, "parts": ["top", "low_cut", "face", "jaw", "ears"], "desc": "全罩式重型盔，脸和下巴一起护住，防护最高、负重也最大；戴着它看出去只剩一条缝。"},
]

## 头盔耳机：降低闪光弹耳鸣时长与音量，不提供防弹。
const HEADSETS := [
	{"id": "headset_none", "name": "无耳机", "tinnitus_mult": 1.0, "weight": 0.0, "price": 0,
		"desc": "不戴耳机，闪光弹耳鸣按完整时长计算。"},
	{"id": "headset_gssh", "name": "GSSh-01 战术耳机", "tinnitus_mult": 0.8, "weight": 0.25, "price": 600,
		"desc": "苏制老式护耳耳机，能压掉一部分耳鸣。"},
	{"id": "headset_comtac", "name": "Peltor ComTac II", "tinnitus_mult": 0.65, "weight": 0.3, "price": 1600,
		"desc": "双拾音降噪耳机，枪声与爆炸后的耳鸣明显缩短。"},
	{"id": "headset_sordin", "name": "MSA Sordin Supreme Pro-X", "tinnitus_mult": 0.55, "weight": 0.35, "price": 2800,
		"desc": "高降噪射击耳机，强光弹的耳鸣只剩一半左右。"},
	{"id": "headset_amp", "name": "Ops-Core AMP", "tinnitus_mult": 0.45, "weight": 0.4, "price": 4200,
		"desc": "现役通信降噪耳机，耳鸣与闷响压得最低。"},
]

## 头盔面罩：装在头盔前方，按等级挡弹；挡下命中会累积裂痕。
const MASKS := [
	{"id": "mask_none", "name": "无面罩", "level": 0, "block": 0.0, "weight": 0.0, "price": 0,
		"desc": "不装面罩，脸部只靠头盔本身。"},
	{"id": "mask_maska", "name": "Maska-1 防弹面罩", "level": 1, "block": 0.22, "weight": 0.45, "price": 700,
		"desc": "一级面罩，能挡低速碎片和部分手枪弹。"},
	{"id": "mask_rys", "name": "Rys-T 防弹面罩", "level": 2, "block": 0.40, "weight": 0.8, "price": 1600,
		"desc": "二级重型面罩，正面防护明显，但重量不轻。"},
	{"id": "mask_altyn", "name": "Altyn 防弹面罩", "level": 3, "block": 0.58, "weight": 0.85, "price": 2800,
		"desc": "三级全罩面罩，挡弹最好，裂痕也最影响视野。"},
]


## 头盔遮挡只看切型，不看材质/型号：
## 高切几乎不挡、中切略挡、低切护耳挡一圈、全罩带面罩挡最多。
const HELMET_CUTS := {
	"helmet_none": "none",
	"helmet_steel": "mid",
	"helmet_fast": "high",
	"helmet_uhmwpe": "low",
	"helmet_altyn": "full",
}
const HELMET_CUT_OCCLUSION := {"none": 0.0, "high": 0.04, "mid": 0.06, "low": 0.08, "full": 0.13}
const HELMET_CUT_NAMES := {"none": "无", "high": "高切", "mid": "中切", "low": "低切", "full": "全罩"}

## 每种头盔的视野遮挡分布：side=左右，top=上方帽檐，bottom=下方护颚/面罩。
## 数值直接决定黑边像素宽度（HUD 里再乘系数），刻意压小，避免挡住半个屏幕。
## 钢盔这类只有帽檐/后颈的型号左右为 0，只遮上下，不再一律围一圈。
## 每种头盔单独配置：高切只压帽檐，低切护耳明显收边，全罩盔接近"从盔内看出去"。
const HELMET_VIEW_PROFILES := {
	"helmet_none": {"side": 0.0, "top": 0.0, "bottom": 0.0},
	"helmet_steel": {"side": 0.0, "top": 0.11, "bottom": 0.075},
	"helmet_fast": {"side": 0.042, "top": 0.055, "bottom": 0.0},
	"helmet_uhmwpe": {"side": 0.14, "top": 0.08, "bottom": 0.09},
	"helmet_altyn": {"side": 0.28, "top": 0.18, "bottom": 0.19},
}


static func helmet_cut(id: String) -> String:
	return String(HELMET_CUTS.get(id, "none"))


## 头盔的黑边分布。没单独配置的型号按切型给一份保守默认值。
static func helmet_view_profile(id: String) -> Dictionary:
	if HELMET_VIEW_PROFILES.has(id):
		return HELMET_VIEW_PROFILES[id]
	match helmet_cut(id):
		"high":
			return {"side": 0.02, "top": 0.035, "bottom": 0.0}
		"mid":
			return {"side": 0.0, "top": 0.07, "bottom": 0.05}
		"low":
			return {"side": 0.06, "top": 0.04, "bottom": 0.05}
		"full":
			return {"side": 0.12, "top": 0.075, "bottom": 0.09}
	return {"side": 0.0, "top": 0.0, "bottom": 0.0}


## 给界面用的遮挡强度：取三边里最大的一边，避免只看左右时全罩盔显示为 0。
static func helmet_occlusion(id: String) -> float:
	var profile := helmet_view_profile(id)
	return maxf(float(profile.get("side", 0.0)),
		maxf(float(profile.get("top", 0.0)), float(profile.get("bottom", 0.0))))


static func headsets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for h: Dictionary in HEADSETS:
		out.append(h)
	return out


static func headset_def(id: String) -> Dictionary:
	for h: Dictionary in HEADSETS:
		if String(h.get("id", "")) == id:
			return h
	return {}


static func headset_ids() -> Array[String]:
	var out: Array[String] = []
	for h: Dictionary in HEADSETS:
		out.append(String(h.get("id", "")))
	return out


static func is_headset(id: String) -> bool:
	return not headset_def(id).is_empty()


static func masks() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m: Dictionary in MASKS:
		out.append(m)
	return out


static func mask_def(id: String) -> Dictionary:
	for m: Dictionary in MASKS:
		if String(m.get("id", "")) == id:
			return m
	return {}


static func mask_ids() -> Array[String]:
	var out: Array[String] = []
	for m: Dictionary in MASKS:
		out.append(String(m.get("id", "")))
	return out


static func is_mask(id: String) -> bool:
	return not mask_def(id).is_empty()


## 胸挂：决定能带几个弹匣。旧 rig_light / rig_heavy 的 id 继续沿用。
## weight 计入总负重：满载弹匣袋的重型胸挂会拖慢移动和体力回复。
## ergo_penalty：胸挂越厚越挡抬手，直接扣人机功效（见 Loadout.ergo_penalty）。
## max_medical 按「占位格」算：无胸挂 14 / 轻型 32 / 重型 56，够塞下一整套医疗物资还有余量。
const RIGS := [
	{"id": "rig_none", "name": "无胸挂", "max_magazines": 2, "max_throwables": 2, "max_medical": 14, "weight": 0.3, "price": 0,
		"ergo_penalty": 0.0,
		"desc": "两个弹匣位、两枚投掷物，医疗格位只有 14 格。"},
	{"id": "rig_recon", "name": "侦察腰封", "max_magazines": 4, "max_throwables": 3, "max_medical": 30, "weight": 0.38, "price": 420,
		"ergo_penalty": 0.01,
		"desc": "6×7 窄高网格、贴腰低轮廓；弹匣快取 4×2、医疗快取 2×2，6×5 主仓，投掷与医疗配额少。"},
	{"id": "rig_light", "name": "轻型胸挂", "max_magazines": 4, "max_throwables": 4, "max_medical": 32, "weight": 0.55, "price": 500,
		"ergo_penalty": 0.02,
		"desc": "四个弹匣位、四枚投掷物、32 格医疗位，机动性好。"},
	{"id": "rig_assault", "name": "突击胸挂", "max_magazines": 6, "max_throwables": 6, "max_medical": 44, "weight": 0.85, "price": 800,
		"ergo_penalty": 0.04,
		"desc": "六个弹匣位、六枚投掷物、44 格医疗位，带独立投掷物隔断，介于轻型与重型之间。"},
	{"id": "rig_breacher", "name": "破门胸挂", "max_magazines": 4, "max_throwables": 10, "max_medical": 34, "weight": 0.92, "price": 950,
		"ergo_penalty": 0.05,
		"desc": "4×2 大投掷快取区与 8×4 主仓；弹匣与医疗快取各只留 2×2，投掷上限 10、吃重 0.92 kg。"},
	{"id": "rig_medic", "name": "战地救护胸挂", "max_magazines": 4, "max_throwables": 4, "max_medical": 64, "weight": 0.95, "price": 1000,
		"ergo_penalty": 0.04,
		"desc": "4×2 医疗快取区、8×5 主仓；医疗上限 64 格，弹匣与投掷上限压到各 4。"},
	{"id": "rig_heavy", "name": "重型胸挂", "max_magazines": 8, "max_throwables": 8, "max_medical": 56, "weight": 1.2, "price": 1100,
		"ergo_penalty": 0.06,
		"desc": "八个弹匣位、八枚投掷物、56 格医疗位，能长时间作战，代价是抬手更钝。"},
]


static func plate_material(id: String) -> Dictionary:
	for m: Dictionary in PLATE_MATERIALS:
		if String(m.get("id", "")) == id:
			return m
	return {}


static func plate_materials() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m: Dictionary in PLATE_MATERIALS:
		out.append(m)
	return out


static func plate_material_ids() -> Array[String]:
	var out: Array[String] = []
	for m: Dictionary in PLATE_MATERIALS:
		out.append(String(m.get("id", "")))
	return out


static func plate_level(level: int) -> Dictionary:
	for l: Dictionary in PLATE_LEVELS:
		if int(l.get("level", 0)) == level:
			return l
	return {}


static func plate_levels() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for l: Dictionary in PLATE_LEVELS:
		out.append(l)
	return out


## 一块插板的最终挡弹率。
static func plate_block(material_id: String, level: int) -> float:
	var material := plate_material(material_id)
	var level_def := plate_level(level)
	if material.is_empty() or level_def.is_empty():
		return 0.0
	return clampf(
		float(level_def.get("block", 0.0)) + float(material.get("block_bonus", 0.0)),
		0.0, 0.95)


static func plate_speed_mult(material_id: String) -> float:
	return float(plate_material(material_id).get("speed_mult", 1.0))


## 一块插板的耐久上限：材质基础 × 等级厚度倍率。
## 陶瓷 III 级 130，钢制 III 级 227，聚乙烯 III 级 91。
static func plate_max_hp(material_id: String, level: int) -> float:
	var material := plate_material(material_id)
	var level_def := plate_level(level)
	if material.is_empty() or level_def.is_empty():
		return 100.0
	return maxf(1.0, float(material.get("durability", 100.0)) * float(level_def.get("hp_mult", 1.0)))


## 挡下一发掉多少耐久的倍率：陶瓷掉得最快，钢制最耐用。
static func plate_wear(material_id: String) -> float:
	return maxf(0.05, float(plate_material(material_id).get("wear", 1.0)))


## 单块插板价格 = 等级价格 × 材质倍率。
static func plate_price(material_id: String, level: int) -> int:
	var material := plate_material(material_id)
	var level_def := plate_level(level)
	if material.is_empty() or level_def.is_empty():
		return 0
	return int(round(float(level_def.get("price", 0)) * float(material.get("price_mult", 1.0))))


static func armor_carrier(id: String) -> Dictionary:
	for c: Dictionary in ARMOR_CARRIERS:
		if String(c.get("id", "")) == id:
			return c
	return {}


static func armor_carriers() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in ARMOR_CARRIERS:
		out.append(c)
	return out


static func armor_carrier_ids() -> Array[String]:
	var out: Array[String] = []
	for c: Dictionary in ARMOR_CARRIERS:
		out.append(String(c.get("id", "")))
	return out


static func is_armor_carrier(id: String) -> bool:
	return not armor_carrier(id).is_empty()


static func helmet_def(id: String) -> Dictionary:
	for h: Dictionary in HELMETS:
		if String(h.get("id", "")) == id:
			return h
	return {}


static func helmets() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for h: Dictionary in HELMETS:
		out.append(h)
	return out


static func helmet_ids() -> Array[String]:
	var out: Array[String] = []
	for h: Dictionary in HELMETS:
		out.append(String(h.get("id", "")))
	return out


static func is_helmet(id: String) -> bool:
	return not helmet_def(id).is_empty()


static func rig(id: String) -> Dictionary:
	for r: Dictionary in RIGS:
		if String(r.get("id", "")) == id:
			return r
	return {}


static func rigs() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for r: Dictionary in RIGS:
		out.append(r)
	return out


static func rig_ids() -> Array[String]:
	var out: Array[String] = []
	for r: Dictionary in RIGS:
		out.append(String(r.get("id", "")))
	return out


static func is_rig(id: String) -> bool:
	return not rig(id).is_empty()


static func rig_max_magazines(id: String) -> int:
	return int(rig(id).get("max_magazines", 2))


## 从一组覆盖部位推断最合适的载体（旧存档迁移用）。同部位可能有多块板，
## 按"部位逐个计数 + 分部位容量"判断，装不下就退重型。
static func carrier_for_parts(parts: Array[String]) -> String:
	if parts.is_empty():
		return "carrier_none"
	for c: Dictionary in ARMOR_CARRIERS:
		var slots: Array = c.get("parts", [])
		var counts: Dictionary = {}
		var fits := true
		for part in parts:
			if not part in slots:
				fits = false
				break
			counts[part] = int(counts.get(part, 0)) + 1
			if int(counts[part]) > plate_part_capacity(part):
				fits = false
				break
		if fits:
			return String(c.get("id", "carrier_none"))
	return "carrier_heavy"


## 旧插板 id → 新系统的材质与等级。旧 PLATES 表废弃后仍靠它迁移存档。
static func plate_legacy_mapping(id: String) -> Dictionary:
	match id:
		"plate_ceramic":
			return {"material": "ceramic", "level": 4}
		"plate_pe":
			return {"material": "pe", "level": 3}
		"plate_steel":
			return {"material": "steel", "level": 3}
		"plate_composite":
			return {"material": "composite", "level": 3}
	return {}


## 新材质 → 旧 PLATES 的 id。只用于写兼容镜像（旧存档字段 plate_id）。
static func legacy_plate_for_material(material_id: String) -> String:
	match material_id:
		"ceramic":
			return "plate_ceramic"
		"pe":
			return "plate_pe"
		"steel":
			return "plate_steel"
		"composite":
			return "plate_composite"
	return "plate_none"


## 新等级 → 旧 armor_level（0-3）。旧存档字段只能存 3 档，IV 级按 3 写。
static func plate_level_legacy(level: int) -> int:
	return clampi(level, 1, 3)


## 旧 helmet_level（0-3）→ 新头盔 id。旧 UI 直接写 helmet_level 时靠它迁移。
static func helmet_from_legacy_level(level: int) -> String:
	match clampi(level, 0, 3):
		1:
			return "helmet_steel"
		2:
			return "helmet_uhmwpe"
		3:
			return "helmet_altyn"
	return "helmet_none"


## 新头盔 → 旧 helmet_level（0-3）。只用于写兼容镜像。
static func helmet_legacy_level(id: String) -> int:
	match id:
		"helmet_steel":
			return 1
		"helmet_fast", "helmet_uhmwpe":
			return 2
		"helmet_altyn":
			return 3
	return 0


# ---------------------------------------------------------------- 消耗品

const CONSUMABLES := [
	{"id": "medkit", "name": "IFAK 单兵急救包", "price": 350, "stack_max": 10, "carry_size": 3, "weight": 0.28,
		"stop_bleed": true, "stop_tier": 3, "bleed_stop_ratio": 1.0,
		"side_bpm": 6.0, "side_time": 40.0,
		"side_text": "剧痛应激让心率短时偏快。",
		"use_time": 4.0,
		"desc": "止血敷料、压力绷带加胸封：一次止住包括动脉在内的出血。包里没有血浆，也接不了骨，补不回失掉的血。"},
	{"id": "bandage", "name": "压缩绷带", "price": 120, "stack_max": 16, "carry_size": 1, "weight": 0.12,
		"stop_bleed": true, "stop_tier": 1, "bleed_stop_ratio": 0.35,
		"side_text": "",
		"use_time": 2.0,
		"desc": "压住渗血，把喷血压弱，动脉出血压不住。包扎不补血，也不修复伤肢。"},
	{"id": "hemostatic", "name": "止血粉", "price": 180, "stack_max": 10, "carry_size": 1, "weight": 0.10,
		"stop_bleed": true, "stop_tier": 2, "bleed_stop_ratio": 1.0,
		"side_text": "",
		"use_time": 6.0,
		"desc": "止住喷血及以下，不回血容量；动脉出血只能压弱，要一层层撒满整片伤口，读条 6 秒。"},
	{"id": "tourniquet", "name": "止血带", "price": 140, "stack_max": 8, "carry_size": 1, "weight": 0.10,
		"stop_bleed": true, "stop_tier": 3, "bleed_stop_ratio": 1.0,
		"limb_lock": 4.0,
		"side_text": "扎紧期间肢体被锁住，不能开火、不能冲刺。",
		"use_time": 2.0,
		"desc": "一拉就锁紧：2 秒连动脉一起止住，比撒粉快得多；但扎上后肢体被勒住 4 秒，这段时间不能开火、不能冲刺，移速略降。"},
	{"id": "morphine", "name": "吗啡", "price": 260, "stack_max": 6, "carry_size": 1, "weight": 0.12,
		"pain_block": 7.0, "morphine": true,
		"side_bp": -10.0, "side_bpm": -8.0, "side_rebound_pain": 18.0, "side_time": 40.0,
		"side_text": "血压与心率一起往下掉，药劲过了疼痛会回弹。",
		"use_time": 2.0,
		"desc": "7 秒内完全不觉疼痛、不再吃疼痛抖动。40 分钟内打到第 3 支会心动过速，随后直接倒地。"},
	{"id": "bloodbag", "name": "血袋", "price": 420, "stack_max": 4, "carry_size": 4, "weight": 0.80,
		"blood": 900,
		"side_bp": 8.0, "side_time": 40.0,
		"side_text": "血容量一下补上来，血压短时偏高。",
		"use_time": 8.0,
		"desc": "静脉回输 2 单位血（约 900cc）；挂满 8 秒，中途移动或中弹会中断。"},
	{"id": "painkiller", "name": "止痛药", "price": 90, "stack_max": 12, "carry_size": 1, "weight": 0.08,
		"stop_pain": true,
		"side_bp": -4.0, "side_rebound_pain": 6.0, "side_time": 40.0,
		"side_text": "血压略降，药效过后疼痛会小幅回弹。",
		"use_time": 1.0,
		"desc": "压住疼痛带来的抖动和喘息，不治伤，也不补血。"},
	{"id": "splint", "name": "夹板", "price": 150, "stack_max": 8, "carry_size": 2, "weight": 0.22,
		"fix_fracture": true, "splint_recovery": 7.0,
		"side_rebound_pain": 4.0,
		"side_text": "刚固定好仍有一阵钝痛。",
		"use_time": 5.0,
		"desc": "固定骨折的腿部，恢复正常的移动和脚步；刚绑好还有 7 秒腿发麻，移速略降且不能冲刺。"},
	{"id": "adrenaline", "name": "肾上腺素", "price": 220, "stack_max": 6, "carry_size": 1, "weight": 0.10,
		"adrenaline": true,
		"side_bpm": 25.0, "side_bp": 18.0, "side_bleed": 0.3,
		"side_time": 40.0, "side_bleed_time": 30.0,
		"side_text": "心跳和血压一起飙升，伤口出血更快。",
		"use_time": 1.5,
		"desc": "15 秒内小幅提升移动速度且不消耗体力；药效结束后体力立刻清零。"},
	{"id": "energy_drink", "name": "能量饮料", "price": 130, "stack_max": 10, "carry_size": 2, "weight": 0.30,
		"stamina": 20, "use_move_mult": 0.55,
		"side_bpm": 12.0, "side_bleed": 0.12,
		"side_time": 40.0, "side_bleed_time": 25.0,
		"side_text": "咖啡因让心跳偏快，伤口出血也略快。",
		"use_time": 3.0,
		"desc": "喝下回复 20 点体力，灌饮料这 3 秒里只能慢走（移速 55%）；咖啡因会让心跳加快、伤口出血更快。"},
	{"id": "grenade", "name": "M67 破片手雷", "price": 250, "stack_max": 4, "weight": 0.40,
		"desc": "延时破片手雷。金属弹体压手，带满四颗明显变沉。"},
	{"id": "smoke", "name": "M18 烟雾弹", "price": 180, "stack_max": 4, "weight": 0.50,
		"desc": "投掷后生成遮蔽烟幕。弹体比手雷更长更重。"},
	{"id": "flash", "name": "M84 闪光弹", "price": 200, "stack_max": 4, "weight": 0.23,
		"desc": "爆炸瞬间致盲近距离目标，不致命，适合破门后先扔一颗。"},
	{"id": "impact", "name": "M68 碰炸手雷", "price": 300, "stack_max": 4, "weight": 0.44,
		"desc": "撞地即炸，几乎没有反应时间；扔进掩体比延时雷更稳妥。"},
	{"id": "defibrillator", "name": "心脏起搏器", "price": 900, "stack_max": 1, "carry_size": 3, "weight": 0.70,
		"revive": true,
		"side_bpm": 10.0, "side_time": 30.0,
		"side_text": "电击后心肌短时受刺激，心率偏快。",
		"desc": "只能在倒地时用：给心脏送一次电把自己拉回来。六十秒冷却，每局三次。"},
	{"id": "vital_monitor", "name": "便携监护仪", "price": 900, "stack_max": 1, "carry_size": 3, "weight": 0.90,
		"desc": "腕带式生命体征监护仪：戴着就能持续读出血氧、血压和心率，不用再停下来套袖带。"},
]


## 单发弹药重量（kg）。霰弹和反器材弹明显更压手，携带量直接拖慢移动。
## 2026-11-22 整体上调约 1.6 倍：以前 6 个 30 发匣的 5.56 才 2.2 kg，
## 玩家可以无脑带满弹而不吃移速惩罚；现在同样配置接近 3.6 kg，要开始取舍。
const ROUND_WEIGHT := {
	"556": 0.019, "545": 0.018, "58": 0.019, "762x39": 0.026, "762x51": 0.038,
	"762x54r": 0.042, "9mm": 0.013, "45": 0.022, "46": 0.011,
	"12ga": 0.088, "127x99": 0.184,
}

## 空弹匣壳重（kg）：每个弹匣本身也要背，和里面装几发无关。
## 金属 30 发步枪匣空重约 0.12 kg，算进总负重，逼玩家在"多带匣"和"跑得动"之间选。
const MAG_SHELL_WEIGHT := 0.12


static func ammo_weight(id: String) -> float:
	var def := ammo_def(id)
	var caliber_id := String(def.get("caliber_id", ""))
	return float(ROUND_WEIGHT.get(caliber_id, 0.012))


static func all_consumables() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c: Dictionary in CONSUMABLES:
		out.append(_dlc_patch(String(c.get("id", "")), c))
	for def: Dictionary in DlcManagerScript.new_items():
		if String(def.get("kind", "")) == "consumable":
			out.append(def)
	return out


static func consumable(id: String) -> Dictionary:
	for c: Dictionary in CONSUMABLES:
		if String(c.get("id", "")) == id:
			return _dlc_patch(id, c)
	return _dlc_new_item(id, "consumable")


static func is_consumable(id: String) -> bool:
	return not consumable(id).is_empty()


# ---------------------------------------------------------------- 弹药

## 口径基础伤害表。键是 WeaponDef.caliber_id，值是"一发普通弹（FMJ）打在裸身"的伤害。
## 最终伤害还要再乘：弹药类型倍率（Loadout.ammo_damage_mult）× 枪管倍率 × damage_scale。
## 放在 Items 而不是 WeaponDef：同一口径的好几把枪（M4A1/SCAR-L/G36C/M249 都是 5.56）
## 必须共享同一个基数，改平衡时只改这里一处。
const CALIBERS := {
	"556": 45.0,
	"545": 42.0,
	# 5.8×42mm DBP87：中国现役小口径，弹头更重、存能比 5.45 略高，按 44 给。
	"58": 44.0,
	"762x39": 60.0,
	"762x51": 75.0,
	"762x54r": 80.0,
	# 12.99mm 反器材口径：基础 175 × AW50 的 1.0 倍率 = 单发 175。
	# 220 血重装躯干两发、其余兵种（≤160 血）躯干一发。
	"127x99": 175.0,
	# 12.7×55mm：33 克重弹头、300 m/s，动能不高但截面与停止作用极大。
	# 只有 ASH-12 用，基础 100：躯干一发带走普通兵种，重装要两发。
	"127x55": 100.0,
	"9mm": 35.0,
	"45": 40.0,
	# .50 AE：300 格令弹头、初速约 470 m/s，能量是 .45 ACP 的四倍。
	# 单发 68 × 任何部位倍率都够疼，但 7 发弹匣 + 高后坐让它只能当"大号副武器"。
	"50ae": 68.0,
	"46": 28.0,
	# 单颗 00 号铅弹丸 12，M870 一发 9 颗合计约 134。
	"12ga": 12.0,
}

## 旧版按枪发放的弹药 id 别名表：只用于兼容旧存档/旧武器表字段，
## 不再出现在背包、空投或敌人掉落里。真实弹种以 AMMO_DEFS 为唯一来源。
## caliber 用于界面显示，caliber_id 用来查 Items.CALIBERS 的伤害基数。
const AMMO := [
	{"id": "ammo_m855", "name": "5.56×45mm M855", "caliber": "5.56x45mm", "caliber_id": "556",
		"price": 60, "stack_max": 240,
		"desc": "M4A1 / SCAR-L / G36C / M249 专用钢芯弹。"},
	{"id": "ammo_m43", "name": "7.62×39mm M43", "caliber": "7.62x39mm", "caliber_id": "762x39",
		"price": 75, "stack_max": 180,
		"desc": "AKM 专用。弹道下坠大，但近距离停止作用强。"},
	{"id": "ammo_7n6", "name": "5.45×39mm 7N6", "caliber": "5.45x39mm", "caliber_id": "545",
		"price": 55, "stack_max": 240,
		"desc": "AK-74 专用。细长弹头初速高、后坐低。"},
	{"id": "ammo_m80", "name": "7.62×51mm M80", "caliber": "7.62x51mm", "caliber_id": "762x51",
		"price": 90, "stack_max": 120,
		"desc": "MK14 / M110 / FN FAL 通用全威力弹。"},
	{"id": "ammo_m118lr", "name": "7.62×51mm M118LR", "caliber": "7.62x51mm", "caliber_id": "762x51",
		"price": 130, "stack_max": 120,
		"desc": "7.62×51mm 远程精确射击弹，弹道更稳。"},
	{"id": "ammo_7n1", "name": "7.62×54R 7N1", "caliber": "7.62x54R", "caliber_id": "762x54r",
		"price": 95, "stack_max": 100,
		"desc": "SVD 专用凸缘弹。"},
	{"id": "ammo_9fmj", "name": "9×19mm FMJ", "caliber": "9x19mm", "caliber_id": "9mm",
		"price": 40, "stack_max": 240,
		"desc": "MP5A3 / M9 / Glock 17 通用全被甲弹。"},
	{"id": "ammo_46", "name": "4.6×30mm FMJ", "caliber": "4.6x30mm", "caliber_id": "46",
		"price": 70, "stack_max": 240,
		"desc": "MP7A1 专用 PDW 高速弹。"},
	{"id": "ammo_58_dbp87", "name": "5.8×42mm DBP87", "caliber": "5.8x42mm", "caliber_id": "58",
		"price": 65, "stack_max": 240,
		"desc": "QBZ95-1 / QJB95-1 / QBZ191 系列通用。"},
	{"id": "ammo_45acp", "name": ".45 ACP FMJ", "caliber": ".45 ACP", "caliber_id": "45",
		"price": 55, "stack_max": 180,
		"desc": "UMP45 / M1911A1 通用重弹头。"},
	{"id": "ammo_12buck", "name": "12ga 00 鹿弹", "caliber": "12 Gauge", "caliber_id": "12ga",
		"price": 70, "stack_max": 120,
		"desc": "Benelli M4 专用，一发 9 颗 00 号铅弹。"},
]

## 口径的界面显示名。Loadout 用它拼弹种标签（如 "5.56×45mm M855"）。
const CALIBER_LABELS := {
	"556": "5.56×45mm",
	"545": "5.45×39mm",
	"58": "5.8×42mm",
	"762x39": "7.62×39mm",
	"762x51": "7.62×51mm",
	"762x54r": "7.62×54R",
	"127x99": "12.99mm",
	"9mm": "9×19mm",
	"45": ".45 ACP",
	"50ae": ".50 AE",
	"46": "4.6×30mm",
	"12ga": "12 Gauge",
}

## 按口径分组的真实弹种。id 全局唯一，caliber_id 对应 CALIBERS 的键。
## damage_mult 是相对该口径基础伤害的倍率；armor_pen 是挡弹率修正：
## 正数 = 更容易穿透（降低挡弹率），负数 = 更容易被挡。
## tracer: true 表示每发都是曳光弹；pellets 可选，覆盖武器的弹丸数。
const AMMO_DEFS := [
	# ---- 5.56×45mm ----
	{"id": "ammo_556_m193", "name": "M193", "caliber_id": "556", "damage_mult": 1.00, "armor_pen": 0.00,
		"desc": "标准铅芯全金属被甲弹，无穿甲能力。"},
	{"id": "ammo_556_m855", "name": "M855", "caliber_id": "556", "damage_mult": 0.95, "armor_pen": 0.15,
		"desc": "SS109 钢芯弹，对付软质防弹衣有一定效果。"},
	{"id": "ammo_556_m855a1", "name": "M855A1", "caliber_id": "556", "damage_mult": 0.92, "armor_pen": 0.30,
		"desc": "美军现役增强性能弹，穿甲与致伤都更均衡。"},
	{"id": "ammo_556_m995", "name": "M995", "caliber_id": "556", "damage_mult": 0.85, "armor_pen": 0.50,
		"desc": "钨芯穿甲弹，专打硬质插板，对人体的停止作用偏弱。"},
	{"id": "ammo_556_mk262", "name": "Mk262", "caliber_id": "556", "damage_mult": 1.15, "armor_pen": 0.00,
		"desc": "77 格令重弹，精度与远距离存能更好。"},
	{"id": "ammo_556_mk318", "name": "Mk318 Mod 0", "caliber_id": "556", "damage_mult": 1.25, "armor_pen": -0.10,
		"desc": "开尖弹，软目标致伤最强，几乎无穿甲。"},

	# ---- 7.62×39mm ----
	{"id": "ammo_762x39_m43", "name": "M43", "caliber_id": "762x39", "damage_mult": 1.00, "armor_pen": 0.00,
		"desc": "标准钢芯弹，AK 系的通用弹药。"},
	{"id": "ammo_762x39_7n23", "name": "7N23", "caliber_id": "762x39", "damage_mult": 0.92, "armor_pen": 0.25,
		"desc": "增强穿甲弹，可击穿常见软质护甲。"},
	{"id": "ammo_762x39_bp", "name": "BP", "caliber_id": "762x39", "damage_mult": 0.88, "armor_pen": 0.35,
		"desc": "穿甲燃烧弹，穿透力最强，但停止作用下降。"},
	{"id": "ammo_762x39_8m3", "name": "8M3", "caliber_id": "762x39", "damage_mult": 1.30, "armor_pen": -0.15,
		"desc": "空尖弹，近距离致伤极强。"},

	# ---- 5.45×39mm ----
	{"id": "ammo_545_7n6", "name": "7N6", "caliber_id": "545", "damage_mult": 1.00, "armor_pen": 0.00,
		"desc": "AK-74 标准弹，弹头重心靠后容易翻滚。"},
	{"id": "ammo_545_7n10", "name": "7N10", "caliber_id": "545", "damage_mult": 0.95, "armor_pen": 0.15,
		"desc": "增强穿透型，对付轻护甲更有效。"},
	{"id": "ammo_545_7n22", "name": "7N22", "caliber_id": "545", "damage_mult": 0.90, "armor_pen": 0.30,
		"desc": "钢芯穿甲弹。"},
	{"id": "ammo_545_7n39", "name": "7N39", "caliber_id": "545", "damage_mult": 0.85, "armor_pen": 0.50,
		"desc": "Igolnik 硬质穿甲弹，可击穿陶瓷插板。"},

	# ---- 5.8×42mm ----
	{"id": "ammo_58_dbp87", "name": "DBP87", "caliber_id": "58", "damage_mult": 1.00, "armor_pen": 0.05,
		"desc": "95 式班用标准弹，弹头重、存能好。"},
	{"id": "ammo_58_dbp10", "name": "DBP10", "caliber_id": "58", "damage_mult": 0.94, "armor_pen": 0.20,
		"desc": "改进型钢芯弹，穿甲更强、致伤略降。"},
	{"id": "ammo_58_dvc12", "name": "DVC12", "caliber_id": "58", "damage_mult": 1.15, "armor_pen": -0.05,
		"desc": "铜被甲软芯弹，软目标致伤最好。"},

	# ---- 7.62×51mm ----
	{"id": "ammo_762x51_m80", "name": "M80", "caliber_id": "762x51", "damage_mult": 1.00, "armor_pen": 0.05,
		"desc": "北约标准弹，威力与通用性均衡。"},
	{"id": "ammo_762x51_m62", "name": "M62", "caliber_id": "762x51", "damage_mult": 0.95, "armor_pen": 0.10,
		"tracer": true, "desc": "曳光弹，弹道可见，便于修正弹着点。"},
	{"id": "ammo_762x51_m61", "name": "M61", "caliber_id": "762x51", "damage_mult": 0.90, "armor_pen": 0.30,
		"desc": "穿甲弹，对轻装甲目标有效。"},
	{"id": "ammo_762x51_m118lr", "name": "M118LR", "caliber_id": "762x51", "damage_mult": 1.20, "armor_pen": 0.05,
		"desc": "远程狙击专用重弹，精度最好。"},
	{"id": "ammo_762x51_m993", "name": "M993", "caliber_id": "762x51", "damage_mult": 0.85, "armor_pen": 0.55,
		"desc": "钨芯穿甲弹，专克硬质插板。"},

	# ---- 7.62×54R ----
	{"id": "ammo_762x54r_lps", "name": "LPS", "caliber_id": "762x54r", "damage_mult": 1.00, "armor_pen": 0.00,
		"desc": "俄制轻尖弹，SVD 的通用弹药。"},
	{"id": "ammo_762x54r_7n1", "name": "7N1", "caliber_id": "762x54r", "damage_mult": 1.15, "armor_pen": 0.00,
		"desc": "狙击专用精密弹。"},
	{"id": "ammo_762x54r_7n13", "name": "7N13", "caliber_id": "762x54r", "damage_mult": 0.90, "armor_pen": 0.35,
		"desc": "穿甲弹，兼顾精度与穿透。"},

	# ---- 12.99mm ----
	{"id": "ammo_127x99_std", "name": "12.99标准弹", "caliber_id": "127x99",
		"damage_mult": 1.00, "armor_pen": 0.70,
		"desc": "反器材级重弹，AW50 改装口径专用，无视三级以下护甲的挡弹。"},

	# ---- 9×19mm ----
	{"id": "ammo_9mm_fmj", "name": "FMJ", "caliber_id": "9mm", "damage_mult": 1.00, "armor_pen": 0.00,
		"desc": "标准全金属被甲弹。"},
	{"id": "ammo_9mm_jhp", "name": "JHP", "caliber_id": "9mm", "damage_mult": 1.30, "armor_pen": -0.20,
		"desc": "空尖弹，停止作用强，但不穿甲。"},
	{"id": "ammo_9mm_pp", "name": "+P+", "caliber_id": "9mm", "damage_mult": 1.10, "armor_pen": 0.05,
		"desc": "高压弹，初速更高，后坐也更大。"},
	{"id": "ammo_9mm_9n31", "name": "9N31", "caliber_id": "9mm", "damage_mult": 0.90, "armor_pen": 0.30,
		"desc": "俄制穿甲手枪弹，可打穿软质护甲。"},

	# ---- 4.6×30mm ----
	{"id": "ammo_46_fmj", "name": "FMJ", "caliber_id": "46", "damage_mult": 1.00, "armor_pen": 0.10,
		"desc": "标准弹，小口径高速。"},
	{"id": "ammo_46_apsx", "name": "AP SX", "caliber_id": "46", "damage_mult": 0.90, "armor_pen": 0.40,
		"desc": "穿甲弹，MP7 的核心弹药。"},

	# ---- .45 ACP ----
	{"id": "ammo_45_fmj", "name": "FMJ", "caliber_id": "45", "damage_mult": 1.00, "armor_pen": 0.00,
		"desc": "标准全金属被甲弹，低初速重弹头。"},
	{"id": "ammo_45_jhp", "name": "JHP", "caliber_id": "45", "damage_mult": 1.35, "armor_pen": -0.20,
		"desc": "空尖弹，软目标致伤最强。"},

	# ---- .50 AE ----
	{"id": "ammo_50ae_fmj", "name": "FMJ", "caliber_id": "50ae", "damage_mult": 1.00, "armor_pen": 0.20,
		"desc": "标准全金属被甲弹，重弹头也能咬穿软质护甲。"},
	{"id": "ammo_50ae_jhp", "name": "JHP", "caliber_id": "50ae", "damage_mult": 1.25, "armor_pen": -0.15,
		"desc": "空尖弹，软目标致伤极强，对插板几乎无效。"},
	{"id": "ammo_50ae_ap", "name": "AP", "caliber_id": "50ae", "damage_mult": 0.88, "armor_pen": 0.45,
		"desc": "钨芯穿甲弹，牺牲停止作用换穿透。"},

	# ---- 12 Gauge ----
	{"id": "ammo_12ga_buck", "name": "00 鹿弹", "caliber_id": "12ga", "damage_mult": 1.00, "armor_pen": -0.05,
		"desc": "九颗 00 号铅弹，近距离威力极大。"},
	{"id": "ammo_12ga_slug", "name": "独头弹", "caliber_id": "12ga", "damage_mult": 2.60, "armor_pen": 0.20,
		"pellets": 1, "desc": "单颗重型弹丸，穿透与射程都比鹿弹强。"},
	{"id": "ammo_12ga_bird", "name": "鸟弹", "caliber_id": "12ga", "damage_mult": 0.45, "armor_pen": -0.30,
		"desc": "细碎弹丸，对人几乎无害，适合打小动物。"},
	{"id": "ammo_12ga_frag", "name": "FRAG-12 破片弹", "caliber_id": "12ga", "damage_mult": 1.60, "armor_pen": 0.10,
		"pellets": 1, "desc": "高爆独头弹，单发高伤害、略能拆甲；AA-12 的可选弹种之一。"},

	# ---- 12.7×55mm ----
	# 现实里 ASH-12 有轻弹、重弹、双头弹三种；游戏里只保留一种，避免同一把枪靠换弹变出三种手感。
	# 选穿甲重弹（VPS）：Boss 枪要有「能拆甲、但备弹少、后坐大」的定位。
	{"id": "ammo_127x55_vps", "name": "12.7×55 VPS", "caliber_id": "127x55", "damage_mult": 0.92, "armor_pen": 0.45,
		"desc": "钨芯穿甲重弹，专打插板；全城没有补给点，打空就没有了。"},

	# ---- 塔科夫扩编（2026-12）：新增弹种，数值接在各自口径现有梯度内 ----
	{"id": "ammo_556_m856a1", "name": "M856A1", "caliber_id": "556", "damage_mult": 0.90, "armor_pen": 0.38,
		"tracer": true, "desc": "增强穿甲曳光弹，穿透介于 M855A1 与 M995 之间，弹道可见。"},
	{"id": "ammo_762x39_7n23m", "name": "7N23M", "caliber_id": "762x39", "damage_mult": 0.90, "armor_pen": 0.30,
		"desc": "改进型穿甲弹，穿透略低于 BP，停止作用保留更多。"},
	{"id": "ammo_9mm_7n31m", "name": "7N31M", "caliber_id": "9mm", "damage_mult": 0.92, "armor_pen": 0.35,
		"desc": "改进型硬质穿甲手枪弹，对软质护甲穿透更强。"},
	{"id": "ammo_12ga_flechette", "name": "箭形弹", "caliber_id": "12ga", "damage_mult": 0.70, "armor_pen": 0.40,
		"pellets": 8, "desc": "每发 8 枚钢箭，单枚伤害低但穿透护甲缝隙能力强。"},
]

## 旧的按枪发放的弹药 → 新弹种 id。旧存档里的 ammo_m855 等物品、
## WeaponDef.ammo_id 仍能查到伤害/穿甲数值。
const AMMO_LEGACY_TO_DEF := {
	"ammo_m855": "ammo_556_m855",
	"ammo_m43": "ammo_762x39_m43",
	"ammo_7n6": "ammo_545_7n6",
	"ammo_m80": "ammo_762x51_m80",
	"ammo_m118lr": "ammo_762x51_m118lr",
	"ammo_127x99": "ammo_127x99_std",
	"ammo_7n1": "ammo_762x54r_7n1",
	"ammo_9fmj": "ammo_9mm_fmj",
	"ammo_46": "ammo_46_fmj",
	"ammo_45acp": "ammo_45_fmj",
	"ammo_12buck": "ammo_12ga_buck",
}


## 口径基础伤害。未知口径返回 10.0 而不是 0：旧存档或拼错的 id
## 最多是伤害偏低，不能让一颗子弹变成零伤害导致打不死人。
static func caliber_damage(caliber_id: String) -> float:
	return float(CALIBERS.get(caliber_id, 10.0))


## 背包展示用的弹药条目：只返回真实弹种。旧 id 在入库时已归一化到真实 id，
## 不能再把 AMMO 表混进来，否则同一种子弹会出现两行。
static func all_ammo() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for a: Dictionary in AMMO_DEFS:
		out.append(a)
	return out


## 只要真实弹种表，不含旧的按枪弹药条目。部署台的弹种选择器应该用这个。
static func all_ammo_defs() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for a: Dictionary in AMMO_DEFS:
		out.append(a)
	return out


## 旧查询接口：先查旧的按枪弹药，再查新弹种。背包与部署台按武器 ammo_id 显示时仍走这里。
static func ammo(id: String) -> Dictionary:
	for a: Dictionary in AMMO:
		if String(a.get("id", "")) == id:
			return _dlc_patch(id, a)
	for a: Dictionary in AMMO_DEFS:
		if String(a.get("id", "")) == id:
			return _dlc_patch(id, a)
	return _dlc_new_item(id, "ammo")


## 按 id 取弹种数值。旧弹药 id 会映射到同口径的对应弹种，兼容旧存档。
## 找不到返回空字典，调用方（Loadout）自行给默认值。
static func ammo_def(id: String) -> Dictionary:
	for a: Dictionary in AMMO_DEFS:
		if String(a.get("id", "")) == id:
			return _dlc_patch(id, a)
	var mapped: String = String(AMMO_LEGACY_TO_DEF.get(id, ""))
	if mapped != "":
		for a: Dictionary in AMMO_DEFS:
			if String(a.get("id", "")) == mapped:
				return a
	return {}


## 旧按枪弹药 id → 真实弹种 id；不是弹药或无法识别时原样返回。
## 库存与弹匣统一存真实 id，避免 ammo_m43 和 ammo_762x39_m43 变成两个堆叠。
static func canonical_ammo_id(id: String) -> String:
	var def := ammo_def(id)
	if def.is_empty():
		return id
	return String(def.get("id", id))


## 某个口径的全部可选弹种，顺序与 AMMO_DEFS 一致。
static func ammo_for_caliber(caliber_id: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for a: Dictionary in AMMO_DEFS:
		if String(a.get("caliber_id", "")) == caliber_id:
			out.append(a)
	return out


## 某个口径的默认弹种 id（AMMO_DEFS 里该口径的第一条）。未知口径返回空串。
static func default_ammo_for_caliber(caliber_id: String) -> String:
	for a: Dictionary in AMMO_DEFS:
		if String(a.get("caliber_id", "")) == caliber_id:
			return String(a.get("id", ""))
	return ""


static func is_ammo(id: String) -> bool:
	return not ammo(id).is_empty()


# ---------------------------------------------------------------- 任务道具

## 任务道具：**只能局内拾取**，不进商店、不进配装、不写存档。
## 占背包格并计入负重——情报箱 8kg 会明显拖慢移动，这就是"必须带回去"的代价。
## 以前取回/破坏/侦察全是"走到点位按 F"，道具凭空生效；现在每类目标都要先拿到对应工具。
const MISSION_ITEMS := [
	{"id": "c4_charge", "name": "C4 炸药包", "weight": 1.6,
		"desc": "破坏配电站 / 无线电台 / 通信机柜必需。按住 F 接线安放，8 秒后起爆——跑不开会吃爆炸。"},
	{"id": "recon_cam", "name": "侦察相机", "weight": 0.8,
		"desc": "侦察类目标必需。要在 15 米外用镜头持续对准目标区域 3 秒，隔着墙不算。"},
	{"id": "intel_case", "name": "情报箱", "weight": 8.0,
		"desc": "取回后必须带回撤离区才算完成；8 公斤会明显拖慢移动。"},
]


static func mission_items() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for m: Dictionary in MISSION_ITEMS:
		out.append(m)
	return out


static func mission_item(id: String) -> Dictionary:
	for m: Dictionary in MISSION_ITEMS:
		if String(m.get("id", "")) == id:
			return _dlc_patch(id, m)
	return _dlc_new_item(id, "mission_item")


static func is_mission_item(id: String) -> bool:
	return not mission_item(id).is_empty()


static func mission_item_weight(id: String) -> float:
	return float(mission_item(id).get("weight", 0.0))


# ---------------------------------------------------------------- DLC 覆盖层

## 把 DLC 对该 id 的补丁合到原始条目上（浅拷贝，不动 const 表）。
static func _dlc_patch(id: String, raw: Dictionary) -> Dictionary:
	if raw.is_empty():
		return raw
	var extra: Dictionary = DlcManagerScript.item_override(id)
	if extra.is_empty():
		return raw
	var out := raw.duplicate()
	out.merge(extra, true)
	return out


## DLC 新增条目；kind 不符就返回空（DLC 里把药品写成武器不会被静默塞进药品表）。
static func _dlc_new_item(id: String, kind: String) -> Dictionary:
	var def: Dictionary = DlcManagerScript.new_item(id)
	if def.is_empty() or String(def.get("kind", "")) != kind:
		return {}
	return def


# ---------------------------------------------------------------- 统一查询

## 按 id 找任意物品。同名 id（none / standard）会先返回配件条目，
## 购买装备时请直接用 gear(id) 区分。
static func item(id: String) -> Dictionary:
	var a := attachment(id)
	if not a.is_empty():
		return a
	var g := gear(id)
	if not g.is_empty():
		return g
	var c := consumable(id)
	if not c.is_empty():
		return c
	var m := ammo(id)
	if not m.is_empty():
		return m
	var mi := mission_item(id)
	if not mi.is_empty():
		return mi
	# 手持道具与部署物（盾牌/断线钳/测距仪、地雷/铁丝网/摄像头）走 GearDefs，
	# 让背包、丢弃物、商店共用同一套查询，不用到处加 if。
	var computed := GearDefs.def(id)
	if not computed.is_empty():
		return computed
	return {}
