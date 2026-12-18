class_name Progression
extends RefCounted

## 局外成长：经验、等级、技能点、升级树。
## 存档单独放 user://profile.cfg，和 settings.cfg 分开——配置是"设置"，
## 这里是"进度"，某些玩家会想只删进度不删按键。

const ProgressStoreScript := preload("res://scripts/game/progress_store.gd")

## 按存档槽分开存：换槽就是另一套进度。
func _path() -> String:
	return ProgressStoreScript.path_for("profile")

## 升一级要的经验；等级越高越贵（level × 这个基数）。
const XP_PER_LEVEL := 1000
const MAX_LEVEL := 30

## 升级树：只解锁枪械与物品的**购买权**，不给角色身体加数值。
## kind + target 指向真实存在的 weapon / attachment / consumable / device / support id；
## 解锁之后还要在「购买」页花钱买断，才能带进部署台，且部署费照收。
## needs 是前置节点 id（空 = 这条支线的根），支线内部一路串到底：
## 低级瞄具 → 高级瞄具、基础步枪 → 精确射手 → 狙击、止血剂 → 血袋 → 起搏器。
## tier 现在只作为数据标注（界面按 needs 算层数画思维导图）。
## level / quest 是少数顶级节点的额外门槛：等级不够或任务没做完，有技能点也点不了。
const NODES := [
	# ---------------------------------------------------------------- 武器：步枪线
	{"id": "gun_ak74", "name": "AK-74", "desc": "解锁 AK-74", "cost": 1, "needs": "", "tier": 1,
			"kind": "weapon", "target": "ak74"},
	{"id": "gun_akm", "name": "AKM", "desc": "解锁 AKM", "cost": 2, "needs": "gun_ak74", "tier": 2,
			"kind": "weapon", "target": "akm"},
	{"id": "gun_dmr", "name": "MK14", "desc": "解锁 MK14 精确射手步枪", "cost": 2, "needs": "gun_akm", "tier": 3,
			"kind": "weapon", "target": "dmr"},
	{"id": "gun_svd", "name": "SVD", "desc": "解锁 SVD 狙击步枪", "cost": 2, "needs": "gun_dmr", "tier": 4,
			"kind": "weapon", "target": "svd"},
	{"id": "gun_m110", "name": "M110 SASS", "desc": "解锁 M110 精确射手步枪", "cost": 3, "needs": "gun_svd", "tier": 5,
			"kind": "weapon", "target": "m110"},
	{"id": "gun_m40a5", "name": "M40A5", "desc": "解锁 M40A5 栓动狙击步枪", "cost": 3, "needs": "gun_m110", "tier": 5,
			"level": 14, "contract": 29, "kind": "weapon", "target": "m40a5"},
	{"id": "gun_fal", "name": "FN FAL", "desc": "解锁 FN FAL", "cost": 3, "needs": "gun_dmr", "tier": 4,
			"quest": "boss", "quest_text": "击毙一次 Boss", "kind": "weapon", "target": "fal"},
	# ---------------------------------------------------------------- 武器：AK 家族 / 95·191 家族 / 新冲锋枪（2026-12-12）
	{"id": "gun_ak47", "name": "AK-47", "desc": "解锁 AK-47", "cost": 1, "needs": "", "tier": 1,
			"kind": "weapon", "target": "ak47"},
	{"id": "gun_ak74m", "name": "AK-74M", "desc": "解锁 AK-74M", "cost": 2, "needs": "gun_ak47", "tier": 2,
			"kind": "weapon", "target": "ak74m"},
	{"id": "gun_ak12", "name": "AK-12", "desc": "解锁 AK-12", "cost": 3, "needs": "gun_ak74m", "tier": 4,
			"level": 8, "kind": "weapon", "target": "ak12"},
	{"id": "gun_qbz95", "name": "QBZ95-1", "desc": "解锁 QBZ95-1", "cost": 2, "needs": "", "tier": 2,
			"kind": "weapon", "target": "qbz95"},
	{"id": "gun_qjb95", "name": "QJB95-1", "desc": "解锁 QJB95-1 班用机枪", "cost": 3, "needs": "gun_qbz95", "tier": 3,
			"kind": "weapon", "target": "qjb95"},
	{"id": "gun_qbz191", "name": "QBZ191", "desc": "解锁 QBZ191", "cost": 2, "needs": "", "tier": 2,
			"kind": "weapon", "target": "qbz191"},
	{"id": "gun_qbz192", "name": "QBZ192", "desc": "解锁 QBZ192 短管卡宾", "cost": 2, "needs": "gun_qbz191", "tier": 3,
			"kind": "weapon", "target": "qbz192"},
	{"id": "gun_qbu191", "name": "QBU191", "desc": "解锁 QBU191 精确射手步枪", "cost": 3, "needs": "gun_qbz191", "tier": 4,
			"level": 9, "kind": "weapon", "target": "qbu191"},
	{"id": "gun_ump45", "name": "UMP45", "desc": "解锁 UMP45 量产型", "cost": 1, "needs": "", "tier": 1,
			"kind": "weapon", "target": "ump45"},
	{"id": "gun_vector", "name": "Vector", "desc": "解锁 Vector 冲锋枪", "cost": 3, "needs": "gun_ump45", "tier": 4,
			"level": 7, "kind": "weapon", "target": "vector"},
	# ---------------------------------------------------------------- 武器：先进步枪线
	{"id": "gun_g36c", "name": "G36C", "desc": "解锁 G36C", "cost": 1, "needs": "", "tier": 1,
			"kind": "weapon", "target": "g36c"},
	{"id": "gun_scar_l", "name": "SCAR-L", "desc": "解锁 SCAR-L", "cost": 2, "needs": "gun_g36c", "tier": 2,
			"kind": "weapon", "target": "scar_l"},
	{"id": "gun_hk416", "name": "HK416", "desc": "解锁 HK416", "cost": 2, "needs": "gun_scar_l", "tier": 3,
			"kind": "weapon", "target": "hk416"},
	{"id": "gun_mcx", "name": "MCX", "desc": "解锁 MCX", "cost": 2, "needs": "gun_scar_l", "tier": 3,
			"level": 6, "kind": "weapon", "target": "mcx"},
	# ---------------------------------------------------------------- 武器：冲锋枪 → 霰弹
	{"id": "gun_mp7", "name": "MP7A1", "desc": "解锁 MP7A1", "cost": 1, "needs": "", "tier": 1,
			"kind": "weapon", "target": "mp7"},
	{"id": "gun_m4s90", "name": "Benelli M4", "desc": "解锁 Benelli M4 霰弹枪", "cost": 2, "needs": "gun_mp7", "tier": 3,
			"kind": "weapon", "target": "m4s90"},
	{"id": "gun_spas12", "name": "SPAS-12", "desc": "解锁 SPAS-12 半自动霰弹枪", "cost": 3, "needs": "gun_m4s90", "tier": 4,
			"level": 12, "kind": "weapon", "target": "spas12"},
	# ---------------------------------------------------------------- 武器：手枪线
	{"id": "gun_m1911", "name": "M1911A1", "desc": "解锁 M1911A1", "cost": 1, "needs": "", "tier": 1,
			"kind": "weapon", "target": "m1911"},
	{"id": "gun_glock17", "name": "Glock 17", "desc": "解锁 Glock 17", "cost": 2, "needs": "gun_m1911", "tier": 2,
			"kind": "weapon", "target": "glock17"},
	{"id": "gun_p320", "name": "P320", "desc": "解锁 P320", "cost": 2, "needs": "gun_glock17", "tier": 3,
			"kind": "weapon", "target": "p320"},
	{"id": "gun_deagle", "name": "沙漠之鹰", "desc": "解锁沙漠之鹰", "cost": 3, "needs": "gun_p320", "tier": 4,
			"level": 10, "kind": "weapon", "target": "deagle"},
	# ---------------------------------------------------------------- 武器：机枪线 / 反器材
	{"id": "gun_rpk", "name": "RPK", "desc": "解锁 RPK 班用机枪", "cost": 2, "needs": "gun_ak74", "tier": 2,
			"kind": "weapon", "target": "rpk"},
	{"id": "gun_m249", "name": "M249 SAW", "desc": "解锁 M249 班用机枪", "cost": 2, "needs": "gun_rpk", "tier": 3,
			"kind": "weapon", "target": "m249"},
	{"id": "gun_m24", "name": "AW50", "desc": "解锁 AW50 反器材步枪", "cost": 3, "needs": "gun_m110", "tier": 5,
			"level": 8, "contract": 40, "kind": "weapon", "target": "m24"},
	# ---------------------------------------------------------------- 瞄具：红点 → 筒式 → 全息/棱镜 → 4 倍 → 8 倍
	{"id": "opt_reddot", "name": "红点", "desc": "解锁红点瞄准镜", "cost": 1, "needs": "", "tier": 1,
			"kind": "attachment", "target": "reddot_micro"},
	{"id": "opt_tube", "name": "筒式红点", "desc": "解锁 Aimpoint CompM4 筒式红点", "cost": 2, "needs": "opt_reddot", "tier": 2,
			"kind": "attachment", "target": "reddot_tube"},
	{"id": "opt_holo", "name": "全息瞄具", "desc": "解锁 EOTech EXPS3 全息瞄具", "cost": 2, "needs": "opt_tube", "tier": 3,
			"kind": "attachment", "target": "holo_sq"},
	{"id": "opt_prism", "name": "2 倍棱镜", "desc": "解锁 ACOG 2x 棱镜", "cost": 2, "needs": "opt_tube", "tier": 3,
			"kind": "attachment", "target": "prism2x"},
	{"id": "opt_scope4x", "name": "4 倍镜", "desc": "解锁 ACOG TA31 4 倍镜", "cost": 2, "needs": "opt_tube", "tier": 3,
			"kind": "attachment", "target": "scope4x"},
	{"id": "opt_thermal", "name": "热成像棱镜", "desc": "解锁 FLIR 热成像棱镜（白热画中画）", "cost": 3, "needs": "opt_prism", "tier": 4,
			"contract": 40, "kind": "attachment", "target": "prism_thermal"},
	{"id": "opt_scope6x", "name": "8 倍镜", "desc": "解锁 Vortex Razor 8 倍镜", "cost": 3, "needs": "opt_scope4x", "tier": 4,
			"kind": "attachment", "target": "scope6x"},
	{"id": "opt_flip", "name": "翻转瞄具", "desc": "解锁全息 + 3 倍翻转瞄具（开镜滚轮翻起放大镜）", "cost": 3, "needs": "opt_holo", "tier": 4,
			"kind": "attachment", "target": "flip_1_3"},
	{"id": "opt_stack", "name": "叠装瞄具", "desc": "解锁红点 + 4 倍上下叠装瞄具（开镜滚轮切光路）", "cost": 4, "needs": "opt_scope4x", "tier": 5,
			"contract": 49, "kind": "attachment", "target": "stack_1_6"},
	# ---------------------------------------------------------------- 配件：枪口 / 弹匣
	{"id": "att_suppressor", "name": "消音器", "desc": "解锁 SureFire SOCOM 消音器", "cost": 1, "needs": "", "tier": 1,
			"kind": "attachment", "target": "suppressor"},
	{"id": "mag_extended", "name": "扩容弹匣", "desc": "解锁扩容弹匣", "cost": 1, "needs": "", "tier": 1,
			"kind": "attachment", "target": "extended"},
	{"id": "att_drum", "name": "弹鼓", "desc": "解锁弹鼓", "cost": 2, "needs": "mag_extended", "tier": 2,
			"kind": "attachment", "target": "drum_60"},
	# ---------------------------------------------------------------- 医疗：止血 → 血袋 → 起搏器 / 夹板 → 镇痛
	{"id": "med_hemostatic", "name": "止血剂", "desc": "解锁止血剂", "cost": 1, "needs": "", "tier": 1,
			"kind": "consumable", "target": "hemostatic"},
	{"id": "med_tourniquet", "name": "止血带", "desc": "解锁止血带（彻底止血，代价是肢体锁定 4 秒）", "cost": 1, "needs": "med_hemostatic", "tier": 2,
			"kind": "consumable", "target": "tourniquet"},
	{"id": "med_bloodbag", "name": "血袋", "desc": "解锁血袋", "cost": 1, "needs": "med_hemostatic", "tier": 2,
			"kind": "consumable", "target": "bloodbag"},
	{"id": "med_defib", "name": "心脏起搏器", "desc": "解锁心脏起搏器", "cost": 2, "needs": "med_bloodbag", "tier": 3,
			"kind": "consumable", "target": "defibrillator"},
	{"id": "med_splint", "name": "夹板", "desc": "解锁骨折夹板", "cost": 1, "needs": "med_hemostatic", "tier": 2,
			"kind": "consumable", "target": "splint"},
	{"id": "med_adrenaline", "name": "肾上腺素", "desc": "解锁肾上腺素自动注射笔", "cost": 1, "needs": "med_splint", "tier": 2,
			"kind": "consumable", "target": "adrenaline"},
	{"id": "med_ketamine", "name": "镇痛剂", "desc": "解锁强效镇痛剂", "cost": 2, "needs": "med_adrenaline", "tier": 3,
			"kind": "consumable", "target": "painkiller"},
	{"id": "med_morphine", "name": "吗啡", "desc": "解锁吗啡自动注射笔（7 秒无痛，过量会倒地）", "cost": 2, "needs": "med_ketamine", "tier": 3,
			"kind": "consumable", "target": "morphine"},
	{"id": "med_energy_drink", "name": "能量饮料", "desc": "解锁能量饮料（3 秒喝下回复 20 体力，无副作用）", "cost": 1, "needs": "", "tier": 1,
			"kind": "consumable", "target": "energy_drink"},
	# ---------------- 护甲与装具：载体 → 插板 → 头盔 → 面罩 → 耳机 ----------------
	# 轻型携板背心是开局配发件，不走树；升级从这里起步。
	{"id": "gear_carrier_assault", "name": "突击背心", "desc": "解锁突击背心（前后 + 两侧）", "cost": 2, "needs": "", "tier": 2,
			"kind": "carrier", "target": "carrier_assault"},
	{"id": "gear_carrier_heavy", "name": "重型板载背心", "desc": "解锁重型板载背心（六块插板全覆盖）", "cost": 3, "needs": "gear_carrier_assault", "tier": 3,
			"contract": 34, "kind": "carrier", "target": "carrier_heavy"},
	{"id": "gear_plate_composite", "name": "复合插板", "desc": "解锁复合材质插板（全部等级）", "cost": 1, "needs": "", "tier": 1,
			"kind": "plate", "target": "composite"},
	{"id": "gear_plate_steel", "name": "钢制插板", "desc": "解锁钢制插板（全部等级）", "cost": 1, "needs": "gear_plate_composite", "tier": 2,
			"kind": "plate", "target": "steel"},
	{"id": "gear_plate_pe", "name": "聚乙烯插板", "desc": "解锁聚乙烯插板（最轻，全部等级）", "cost": 2, "needs": "gear_plate_steel", "tier": 3,
			"kind": "plate", "target": "pe"},
	{"id": "gear_plate_ceramic", "name": "陶瓷插板", "desc": "解锁陶瓷插板（防护最高，全部等级）", "cost": 2, "needs": "gear_plate_pe", "tier": 4,
			"kind": "plate", "target": "ceramic"},
	{"id": "gear_helmet_t1", "name": "头盔 I 级", "desc": "解锁 M1 钢盔", "cost": 1, "needs": "", "tier": 1,
			"kind": "helmet", "target": "tier1"},
	{"id": "gear_helmet_t2", "name": "头盔 II 级", "desc": "解锁 FAST MT 高切", "cost": 2, "needs": "gear_helmet_t1", "tier": 2,
			"kind": "helmet", "target": "tier2"},
	{"id": "gear_helmet_t3", "name": "头盔 III 级", "desc": "解锁 UHMWPE 低切", "cost": 3, "needs": "gear_helmet_t2", "tier": 3,
			"kind": "helmet", "target": "tier3"},
	{"id": "gear_helmet_t4", "name": "头盔 IV 级", "desc": "解锁 Altyn 全罩盔", "cost": 4, "needs": "gear_helmet_t3", "tier": 4,
			"level": 6, "kind": "helmet", "target": "tier4"},
	{"id": "gear_mask_maska", "name": "Maska 面罩", "desc": "解锁 Maska-1 防弹面罩", "cost": 1, "needs": "", "tier": 1,
			"kind": "mask", "target": "mask_maska"},
	{"id": "gear_mask_rys", "name": "Rys-T 面罩", "desc": "解锁 Rys-T 防弹面罩", "cost": 2, "needs": "gear_mask_maska", "tier": 2,
			"kind": "mask", "target": "mask_rys"},
	{"id": "gear_mask_altyn", "name": "Altyn 面罩", "desc": "解锁 Altyn 全罩面罩", "cost": 3, "needs": "gear_mask_rys", "tier": 3,
			"kind": "mask", "target": "mask_altyn"},
	{"id": "gear_headset_gssh", "name": "GSSh-01 耳机", "desc": "解锁 GSSh-01 战术耳机", "cost": 1, "needs": "", "tier": 1,
			"kind": "headset", "target": "headset_gssh"},
	{"id": "gear_headset_comtac", "name": "ComTac II 耳机", "desc": "解锁 Peltor ComTac II", "cost": 2, "needs": "gear_headset_gssh", "tier": 2,
			"kind": "headset", "target": "headset_comtac"},
	{"id": "gear_headset_sordin", "name": "Sordin 耳机", "desc": "解锁 MSA Sordin Supreme Pro-X", "cost": 3, "needs": "gear_headset_comtac", "tier": 3,
			"kind": "headset", "target": "headset_sordin"},
	{"id": "gear_headset_amp", "name": "AMP 耳机", "desc": "解锁 Ops-Core AMP 通信耳机", "cost": 4, "needs": "gear_headset_sordin", "tier": 4,
			"kind": "headset", "target": "headset_amp"},
	{"id": "gear_rig_light", "name": "轻型胸挂", "desc": "解锁轻型胸挂（4 个弹匣位、32 格医疗位）", "cost": 1, "needs": "", "tier": 1,
			"kind": "rig", "target": "rig_light"},
	{"id": "gear_rig_recon", "name": "侦察腰封", "desc": "解锁侦察腰封（整件 6×7 网格、6×5 主仓，贴腰低轮廓）", "cost": 1, "needs": "", "tier": 1,
			"kind": "rig", "target": "rig_recon"},
	{"id": "gear_rig_breacher", "name": "破门胸挂", "desc": "解锁破门胸挂（8×6 网格、4×2 投掷快取，投掷上限 10）", "cost": 2, "needs": "gear_rig_light", "tier": 2,
			"kind": "rig", "target": "rig_breacher"},
	{"id": "gear_rig_medic", "name": "战地救护胸挂", "desc": "解锁战地救护胸挂（8×7 网格、4×2 医疗快取，医疗上限 64 格）", "cost": 2, "needs": "gear_rig_light", "tier": 2,
			"kind": "rig", "target": "rig_medic"},
	{"id": "gear_rig_assault", "name": "突击胸挂", "desc": "解锁突击胸挂（9×6 网格、快速槽带独立投掷物位）", "cost": 2, "needs": "gear_rig_light", "tier": 2,
			"kind": "rig", "target": "rig_assault"},
	{"id": "gear_rig_heavy", "name": "重型胸挂", "desc": "解锁重型胸挂（8 个弹匣位、56 格医疗位）", "cost": 2, "needs": "gear_rig_light", "tier": 2,
			"kind": "rig", "target": "rig_heavy"},
	# ---------------------------------------------------------------- 夜视 / 支援
	{"id": "dev_nvg_mono", "name": "单筒夜视仪", "desc": "解锁 AN/PVS-14 单筒夜视仪", "cost": 1, "needs": "", "tier": 1,
			"kind": "device", "target": "nvg_mono"},
	{"id": "dev_nvg_wide", "name": "Gen2K 夜视仪", "desc": "解锁 Gen2K 夜视仪", "cost": 2, "needs": "dev_nvg_mono", "tier": 2,
			"kind": "device", "target": "nvg_wide"},
	{"id": "dev_nvg_highgain", "name": "高拾光夜视仪", "desc": "解锁 Gen3 高拾光夜视仪", "cost": 2, "needs": "dev_nvg_mono", "tier": 2,
			"kind": "device", "target": "nvg_highgain"},
	{"id": "dev_thermal", "name": "热成像仪", "desc": "解锁热成像仪", "cost": 3, "needs": "dev_nvg_highgain", "tier": 3,
			"level": 10, "kind": "device", "target": "thermal"},
	{"id": "sup_ir", "name": "导弹标记弹", "desc": "解锁红外导弹标记弹", "cost": 1, "needs": "", "tier": 1,
			"kind": "support", "target": "marker_ir"},
	{"id": "sup_ir_recon", "name": "侦察标记弹", "desc": "解锁红外侦察标记弹", "cost": 2, "needs": "sup_ir", "tier": 2,
			"kind": "support", "target": "marker_ir_recon"},
	{"id": "sup_supply", "name": "补给标记弹", "desc": "解锁绿色补给标记弹", "cost": 1, "needs": "", "tier": 1,
			"kind": "support", "target": "marker_supply"},
	{"id": "sup_heli", "name": "直升机标记弹", "desc": "解锁蓝色直升机标记弹", "cost": 3, "needs": "sup_supply", "tier": 2,
			"kind": "support", "target": "marker_heli"},
	{"id": "sup_chaff", "name": "铝箔烟雾标记弹", "desc": "解锁银白铝箔烟雾：热成像与肉眼同样看不透", "cost": 2, "needs": "sup_ir", "tier": 2,
			"kind": "support", "target": "marker_chaff"},
	{"id": "sup_jammer", "name": "信号干扰器", "desc": "解锁灰箱干扰器：60 米内支援信标全部失效", "cost": 3, "needs": "sup_ir_recon", "tier": 3,
			"level": 8, "kind": "support", "target": "marker_jammer"},
	# ---------------------------------------------------------------- 手持道具
	# 和护甲装具一样走"树里点一次 + 钱买断"，kind/target 由 GameState.gear_unlock_target() 直接给出道具 id。
	{"id": "eq_cutter", "name": "断线钳", "desc": "解锁断线钳：剪开铁丝网，也能拆掉敌方地雷", "cost": 1, "needs": "", "tier": 1,
			"kind": "equipment", "target": "bolt_cutter"},
	{"id": "eq_rangefinder", "name": "激光测距仪", "desc": "解锁激光测距仪：右键举镜，左键测距", "cost": 2, "needs": "eq_cutter", "tier": 2,
			"kind": "equipment", "target": "laser_rangefinder"},
	{"id": "eq_shield", "name": "防弹盾牌", "desc": "解锁防弹盾牌：举盾挡正面子弹，代价是速度与体力", "cost": 3, "needs": "eq_cutter", "tier": 3,
			"level": 3, "kind": "equipment", "target": "ballistic_shield"},
	# ---------------------------------------------------------------- 部署物
	{"id": "dep_mine", "name": "反步兵地雷", "desc": "解锁反步兵地雷：只对敌方触发，每局一颗", "cost": 2, "needs": "", "tier": 2,
			"kind": "deployable", "target": "ap_mine"},
	{"id": "dep_wire", "name": "铁丝网", "desc": "解锁铁丝网：挡路不伤人，可被断线钳剪开", "cost": 1, "needs": "dep_mine", "tier": 3,
			"kind": "deployable", "target": "wire_obstacle"},
	{"id": "dep_camera", "name": "监控摄像头", "desc": "解锁监控摄像头：固定视角，画面只有部署方看得到", "cost": 2, "needs": "dep_wire", "tier": 4,
			"level": 4, "kind": "deployable", "target": "security_camera"},
]
## 节点定价单位：树里 cost 是「档」，一档 = 1500 美金。
## 技能点这个字段已经从存档里删除，老档里的点数直接作废、不做任何折算（老板定的）。
const NODE_PRICE_UNIT := 1500
var level := 1
var xp := 0
var unlocked: Array[String] = []
## 特殊任务计数：key 是任务标识（如 "boss"），值是完成次数。
## 升级树里带 quest 字段的节点靠它判断——不另开一套存档。
var quests: Dictionary = {}


func xp_to_next() -> int:
	return XP_PER_LEVEL * level


## 加经验，返回这期间升了几级（0 表示没升）。
func add_xp(amount: int) -> int:
	if amount <= 0:
		return 0
	# 满级后经验继续涨：只在生涯页展示，不再发点（点已改为美金口径）。
	if level >= MAX_LEVEL:
		xp += amount
		return 0
	xp += amount
	var gained := 0
	while level < MAX_LEVEL and xp >= xp_to_next():
		xp -= xp_to_next()
		level += 1
		gained += 1
	if level >= MAX_LEVEL:
		xp = 0
	return gained


func node_def(node_id: String) -> Dictionary:
	for n: Dictionary in NODES:
		if String(n["id"]) == node_id:
			return n
	return {}


func has(node_id: String) -> bool:
	return unlocked.has(node_id)


## 授权项的三态：unlocked（已买）/ ready（条件齐、买得起）/ blocked（还差点什么）。
func node_state(node_id: String) -> String:
	if has(node_id):
		return "unlocked"
	var n := node_def(node_id)
	if n.is_empty():
		return "blocked"
	if level < int(n.get("level", 1)):
		return "blocked"
	var need := String(n.get("needs", ""))
	if need != "" and not has(need):
		return "blocked"
	if not contract_gate_done(n) or not quest_done(n):
		return "blocked"
	return "ready" if GameState.credits >= node_price(node_id) else "blocked"


## 从支线根节点到这里的层数（根 = 0，它的直接后继 = 1）。
## 界面按这个算列号，换了 needs 也不用改界面代码。
func chain_depth(node_id: String) -> int:
	var seen: Dictionary = {}
	var current := node_id
	var depth := 0
	while current != "" and depth < 32:
		if seen.has(current):
			break
		seen[current] = true
		var n := node_def(current)
		if n.is_empty():
			break
		var need := String(n.get("needs", ""))
		if need == "":
			break
		current = need
		depth += 1
	return depth


## 记录一次特殊任务完成（目前只有 Boss 击杀在用）。
func report_quest(key: String, amount: int = 1) -> void:
	if key == "" or amount <= 0:
		return
	quests[key] = int(quests.get(key, 0)) + amount
	save()


func quest_count(key: String) -> int:
	return int(quests.get(key, 0))


## 节点的任务门槛是否已满足；没有 quest 字段的节点恒为真。
func quest_done(node: Dictionary) -> bool:
	var key := String(node.get("quest", ""))
	if key == "":
		return true
	return quest_count(key) >= int(node.get("quest_n", 1))


## 合同门槛：不是「某一张做完」，而是「主线推到第几张」——合同本身按种子生成，
## 跨档判断只需要一个完成数，写死编号反而会被随机序列打乱。
func contract_gate_done(node: Dictionary) -> bool:
	var need := int(node.get("contract", 0))
	if need <= 0:
		return true
	return career_done() >= need


## 已完成的主线合同数（含失败？不含：失败不算推进）。
func career_done() -> int:
	var state: Object = GameState.career
	if state == null:
		return 0
	return int(state.completed)


## 节点的美金价：cost 档 × 一档价。
func node_price(node_id: String) -> int:
	var n := node_def(node_id)
	if n.is_empty():
		return 0
	return int(n.get("cost", 1)) * NODE_PRICE_UNIT


func can_unlock(node_id: String) -> bool:
	if has(node_id):
		return false
	var n := node_def(node_id)
	if n.is_empty():
		return false
	if GameState.credits < node_price(node_id):
		return false
	if level < int(n.get("level", 1)):
		return false
	var need := String(n["needs"])
	if need != "" and not has(need):
		return false
	if not contract_gate_done(n):
		return false
	return quest_done(n)


func unlock(node_id: String) -> bool:
	if not can_unlock(node_id):
		return false
	unlocked.append(node_id)
	# 只扣美金：树里已经没有点数额度这一层了。
	GameState.spend(node_price(node_id))
	save()
	return true

## 没解锁时给界面的原因说明（技能点 / 等级 / 前置 / 任务），已解锁返回空串。
func unlock_requirement_text(node_id: String) -> String:
	var n := node_def(node_id)
	if n.is_empty() or has(node_id):
		return ""
	var parts: Array[String] = []
	if GameState.credits < node_price(node_id):
		parts.append("$%d" % node_price(node_id))
	var need_level := int(n.get("level", 1))
	if level < need_level:
		parts.append("等级 %d" % need_level)
	var need := String(n.get("needs", ""))
	if need != "" and not has(need):
		var need_def := node_def(need)
		parts.append("前置 %s" % String(need_def.get("name", need)))
	if not contract_gate_done(n):
		parts.append("合同 %d 之后" % int(n.get("contract", 0)))
	if not quest_done(n):
		parts.append(String(n.get("quest_text", "完成前置任务")))
	var text := ""
	for part in parts:
		text = part if text == "" else "%s · %s" % [text, part]
	return text


## 这条升级树不再给角色身体加任何数值。保留函数是为了让调用点不用改，
## 一律返回中性值（倍率 1.0、平加 0）。
func bonus(_key: String) -> float:
	return 1.0


## 某种东西的解锁节点是否已点过。kind 用 weapon / attachment / consumable / device / support。
func is_unlocked(kind: String, target: String) -> bool:
	for node_id in unlocked:
		var n := node_def(String(node_id))
		if n.is_empty():
			continue
		if String(n.get("kind", "")) == kind and String(n.get("target", "")) == target:
			return true
	return false


## 某把枪/某个配件被哪个节点解锁（给界面显示"需要解锁：AKM"用）。
func unlock_node_for(kind: String, target: String) -> Dictionary:
	for n in NODES:
		if String(n.get("kind", "")) == kind and String(n.get("target", "")) == target:
			return n
	return {}


func save() -> void:
	if GameState.skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value("profile", "level", level)
	cfg.set_value("profile", "xp", xp)
	cfg.set_value("profile", "unlocked", PackedStringArray(unlocked))
	cfg.set_value("profile", "quests", quests)
	cfg.save(_path())


func load_from_disk() -> void:
	if GameState.skip_save_load:
		return
	var cfg := ConfigFile.new()
	if cfg.load(_path()) != OK:
		# 空槽按 1 级新档算，否则换到空槽会继承上一档的等级与解锁。
		level = 1
		xp = 0
		unlocked.clear()
		quests.clear()
		return
	level = clampi(int(cfg.get_value("profile", "level", 1)), 1, MAX_LEVEL)
	xp = maxi(int(cfg.get_value("profile", "xp", 0)), 0)
	# 旧存档里的 points 直接忽略：技能点字段已删除，且按老板要求不做折算。
	unlocked.clear()
	for id in cfg.get_value("profile", "unlocked", PackedStringArray()):
		unlocked.append(String(id))
	quests.clear()
	var raw_quests: Variant = cfg.get_value("profile", "quests", {})
	if raw_quests is Dictionary:
		for raw_key in (raw_quests as Dictionary):
			quests[String(raw_key)] = int((raw_quests as Dictionary)[raw_key])
