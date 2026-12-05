class_name GearDefs
extends RefCounted

## 手持道具与部署物的静态数据。全部后端规则都在这里，界面层只读这些字段。
##
## 两类物品共用一套 id 空间（和 Items 的附件/护具/消耗品 id 不冲突），
## 因此 Items.item() 末尾可以直接把这里的表接进通用查询。
## 表格来源：《道具and部署物.xlsx》，2026-12 只落数值与规则，不做界面。

const CATEGORY_EQUIPMENT := "equipment"
const CATEGORY_DEPLOYABLE := "deployable"

## 手持道具。举盾/剪切/测距的具体行为在 EquipmentController 里。
const EQUIPMENT := [
	{
		"id": "ballistic_shield",
		"name": "防弹盾牌",
		"category": CATEGORY_EQUIPMENT,
		"price": 1200,
		"weight": 5.5,
		"max_per_round": 1,
		# 挂在身上就是一个大件：拿枪、举镜都被挡着，人机功效直接扣 18%。
		"ergo_penalty": 0.12,
		# 举盾过渡时间：抬手/收手各一次，期间不能开枪，避免"瞬盾"。
		"raise_time": 0.28,
		# 正面保护锥角（度）：超过这个夹角打进来按侧后处理，完全由护甲决定。
		"cone_deg": 68.0,
		# 耐久：按被挡下的原始伤害扣，耗尽后盾牌"碎裂"（本局不可再用）。
		"durability": 900.0,
		# 举盾时的移动惩罚：走/冲速度乘数，体力消耗乘数。
		"move_mult": 0.62,
		"sprint_blocked": true,
		"stamina_mult": 1.45,
	},
	{
		"id": "bolt_cutter",
		"name": "断线钳",
		"category": CATEGORY_EQUIPMENT,
		"price": 320,
		"weight": 2.4,
		"max_per_round": 1,
		# 长柄工具别在腰上，抬枪会磕到：扣 6% 人机功效。
		"ergo_penalty": 0.04,
		# 一次完整剪切需要的按住时间与可及距离。
		"cut_time": 2.6,
		"reach": 2.6,
		# 剪切的声音半径，AI 侧按这个距离听到动静。
		"noise_radius": 18.0,
	},
	{
		"id": "laser_rangefinder",
		"name": "激光测距仪",
		"category": CATEGORY_EQUIPMENT,
		"price": 260,
		"weight": 0.55,
		"max_per_round": 1,
		# 小件仪器，只轻微占手：2%。
		"ergo_penalty": 0.02,
		"range": 600.0,
		# 两次测量的最小间隔，防止按住连发刷读数。
		"cooldown": 0.35,
	},
]

## 部署物。上限按件计，不按种类叠加。
const DEPLOYABLES := [
	{
		"id": "ap_mine",
		"name": "反步兵地雷",
		"category": CATEGORY_DEPLOYABLE,
		"price": 450,
		"weight": 1.2,
		"max_per_round": 1,
		# 铁盒子塞在包侧，动起来会磕：扣 5% 人机功效。
		"ergo_penalty": 0.03,
		# 放置读条时间：按住左键走完才落地，中途松手不生成。
		"place_time": 1.1,
		# 放下后到可触发的延迟：给布置者自己留出离开的时间。
		"arm_time": 1.6,
		# 触发半径（贴地检测）与爆炸半径/伤害。
		"trigger_radius": 2.2,
		"blast_radius": 7.0,
		"damage": 120.0,
		# 被子弹打爆需要的伤害；触发爆炸不需要这个值归零。
		"max_hp": 30.0,
		# 只对敌方阵营触发；同队踩上去不炸（表格要求"队友协同"）。
		"enemy_only": true,
		# 断线钳拆雷时间：表格原写"不能拆雷"，这里按玩法要求放开，代价是慢。
		"cut_time": 3.4,
	},
	{
		"id": "wire_obstacle",
		"name": "便携铁丝网",
		"category": CATEGORY_DEPLOYABLE,
		"price": 260,
		"weight": 3.4,
		"max_per_round": 3,
		# 卷起来背着很占身体轮廓：扣 4% 人机功效。
		"ergo_penalty": 0.03,
		# 放置读条时间：铁丝网要展开，比地雷慢。
		"place_time": 1.8,
		# 可放置的最长跨度（米），超过就放不下，避免"一堵墙封路"。
		"max_length": 6.0,
		"max_hp": 160.0,
		# 剪开需要的时间：整段分成若干节，每剪一节留一个可通行的缺口。
		"segments": 4,
		"cut_time_per_segment": 2.2,
	},
	{
		"id": "security_camera",
		"name": "监控摄像头",
		"category": CATEGORY_DEPLOYABLE,
		"price": 380,
		"weight": 0.9,
		"max_per_round": 2,
		# 支架加机身，包外挂载：2%。
		"ergo_penalty": 0.02,
		# 放置读条时间。
		"place_time": 1.3,
		# 固定视锥：不自动索敌，只在该范围内做"可见性判定"。
		"view_distance": 45.0,
		"view_cone_deg": 70.0,
		# 供电时长（秒）：窗口左上角的读数从 100 等比降到 0，到点自动断电。
		"lifetime": 60.0,
		"max_hp": 35.0,
	},
]

## 部署物允许放置的地面坡度上限（度）。太陡的斜面放不稳。
const MAX_SLOPE_DEG := 30.0
## 两个部署物之间的最小间距，防止叠成一坨不可通行的区域。
const MIN_SPACING := 2.4
## 所有部署物的默认碰撞层：与干扰器一致，只挡人/吃子弹，不参与导航烘焙。
const COLLISION_LAYER := 1


static func all() -> Array:
	return EQUIPMENT + DEPLOYABLES


static func equipment() -> Array:
	return EQUIPMENT


static func deployables() -> Array:
	return DEPLOYABLES


static func equipment_ids() -> Array:
	var ids: Array = []
	for entry in EQUIPMENT:
		ids.append(String(entry["id"]))
	return ids


static func deployable_ids() -> Array:
	var ids: Array = []
	for entry in DEPLOYABLES:
		ids.append(String(entry["id"]))
	return ids


## 通用查询：未命中返回空字典，调用方用 is_empty() 判断。
static func def(item_id: String) -> Dictionary:
	for entry in EQUIPMENT:
		if String(entry["id"]) == item_id:
			return entry
	for entry in DEPLOYABLES:
		if String(entry["id"]) == item_id:
			return entry
	return {}


static func is_equipment(item_id: String) -> bool:
	for entry in EQUIPMENT:
		if String(entry["id"]) == item_id:
			return true
	return false


static func is_deployable(item_id: String) -> bool:
	for entry in DEPLOYABLES:
		if String(entry["id"]) == item_id:
			return true
	return false


static func price(item_id: String) -> int:
	return int(def(item_id).get("price", 0))


static func weight(item_id: String) -> float:
	return float(def(item_id).get("weight", 0.0))


static func max_per_round(item_id: String) -> int:
	return int(def(item_id).get("max_per_round", 0))


## 放置读条时间（秒）：按住左键走完才落地。
static func place_time(item_id: String) -> float:
	return maxf(0.1, float(def(item_id).get("place_time", 1.2)))


## 被断线钳拆掉需要的时间（秒）；0 表示不可拆。
static func cut_time(item_id: String) -> float:
	return maxf(0.0, float(def(item_id).get("cut_time", 0.0)))


## 部署物自带的寿命（秒）；0 表示一直有效。
static func lifetime(item_id: String) -> float:
	return maxf(0.0, float(def(item_id).get("lifetime", 0.0)))


## 显示名：给 HUD/背包用，数据缺失时回落到 id，不让界面出现空白。
static func display_name(item_id: String) -> String:
	var entry := def(item_id)
	if entry.is_empty():
		return item_id
	return String(entry.get("name", item_id))
