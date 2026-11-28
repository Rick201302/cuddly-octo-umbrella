class_name Factions

## 派系定义：兵种构成、参数修正、护甲与外观。
## 全静态，不持有状态。GameState.faction_id 选中哪个派系，Squad 就按哪个派系生成。
## 难度不再靠"敌人打你更疼"来区分，而是靠**能用的协同战术**：
## 战术越贵（点数越高），同一笔预算里能养的人越少，所以高难度是"更少、更会打"。
## 单发伤害/血量仍由 EnemyTypes 决定，派系不动这两个值。

## 协同战术的点数开销。只有指挥官能组织这些战术，所以土匪没有 commander、预算为 0。
const TACTIC_COST := {
	"entry": 2,       # 双人突入
	"bait": 2,        # 诱饵狙击
	"overwatch": 2,   # 狙击待命
	"room_clear": 4,  # 四人围房清剿
}


## 派系的战术预算。0 表示完全不打协同战术。
static func tactic_budget(id: String) -> int:
	var f := by_id(id)
	return int(f.get("tactic_budget", 0))


## 按场地大小缩放人数。基准是 115 米半边长（230×230 米的镇子），
## 现在这张 288×288 的图约 ×1.25，比小图多派两三个人；以后换更大的图会自动加人。
static func scaled_count(id: String, arena_extent: float) -> int:
	var f := by_id(id)
	if f.is_empty():
		return 0
	var base := Array(f.get("composition", [])).size()
	# 小图也保留完整基础编制：废墟街区 72×96 仍要 7 人/5 兵种，
	# 否则缩到 6 人会把掷弹兵挤掉，战术多样性和冒烟检查一起退化。
	var factor := clampf(arena_extent / 115.0, 1.0, 1.8)
	return maxi(3, int(round(float(base) * factor)))


## 这个派系能不能用某项协同战术（既要成本够，也要在允许列表里）。
static func can_use_tactic(id: String, tactic: String) -> bool:
	var f := by_id(id)
	if f.is_empty():
		return false
	var allowed: Array = f.get("tactics", [])
	if not allowed.has(tactic):
		return false
	return int(f.get("tactic_budget", 0)) >= int(TACTIC_COST.get(tactic, 0))

## 主角身份。部署界面需要显示阵营时直接读这两个常量，不必改 UI 脚本。
const PLAYER_FACTION := "NATO 联合特遣队"
const PLAYER_ROLE := "正规军"

## 兵种基础护甲。与 EnemyAgent 的默认配置保持一致，派系只在它之上做增减。
## 派系注入 armor_level/helmet_level/armor_parts 后，EnemyAgent 会优先使用注入值。
const BASE_ARMOR := {
	"heavy": {"level": 3, "helmet": 2, "parts": ["chest", "back", "shoulders", "thighs"]},
	"commander": {"level": 2, "helmet": 2, "parts": ["chest", "back", "shoulders"]},
	"rusher": {"level": 1, "helmet": 0, "parts": ["chest"]},
	# Boss 从三层甲起步，派系的 armor_delta 再往上叠也会被夹在 0..3。
	# 覆盖部位按真实重装步兵的插板布局写：胸、背、双肩、上臂、躯干两侧、大腿、
	# 下服。之前只列了胸/背/肩/大腿，打上臂和身侧完全不挡弹，所以 300 血也显得一碰就碎。
	"boss": {"level": 3, "helmet": 3,
		"parts": ["chest", "back", "shoulders", "upper_arms", "left_side", "right_side",
			"thighs", "groin"]},
	"_default": {"level": 1, "helmet": 1, "parts": ["chest", "back"]},
}


static func all() -> Array[Dictionary]:
	return [_bandit(), _irregular(), _taliban(), _blackfox(), _boss_squad()]


static func by_id(id: String) -> Dictionary:
	for f in all():
		if str(f["id"]) == id:
			return f
	return {}


static func composition(id: String) -> Array[String]:
	var out: Array[String] = []
	var f: Dictionary = by_id(id)
	# 未知 id 回退非正规军，避免 UI 传错值导致一个敌人都刷不出来。
	if f.is_empty():
		f = _irregular()
	var roster: Array = f["composition"]
	for kind in roster:
		out.append(str(kind))
	return out


static func label(id: String) -> String:
	var f: Dictionary = by_id(id)
	return str(f.get("label", id))


static func description(id: String) -> String:
	var f: Dictionary = by_id(id)
	return str(f.get("description", ""))


## 兼容旧接口：返回派系对应的难度档位槽（easy / normal / hard）。
static func slot_of(id: String) -> String:
	var f: Dictionary = by_id(id)
	return str(f.get("slot", ""))


## 把派系修正作用在兵种基础参数上，返回新字典，原字典保持不动。
## 修正分四类：行为乘数、准度、护甲、外观。
static func apply_modifiers(id: String, type_def: Dictionary) -> Dictionary:
	var out: Dictionary = type_def.duplicate(true)
	var f: Dictionary = by_id(id)
	if f.is_empty():
		return out

	var kind := str(out.get("kind", ""))
	# 乘数只改 AI 的感知/开火节奏，血量和伤害保持 EnemyTypes 原值。
	out["reaction_time"] = float(out.get("reaction_time", 0.3)) * float(f.get("reaction_mult", 1.0))
	out["fire_interval"] = float(out.get("fire_interval", 0.35)) * float(f.get("fire_interval_mult", 1.0))
	out["sight_range"] = float(out.get("sight_range", 34.0)) * float(f.get("sight_mult", 1.0))
	out["preferred_range"] = float(out.get("preferred_range", 18.0)) * float(f.get("preferred_range_mult", 1.0))
	# 散布倍率：土匪枪法差，塔利班更稳，直接作用在开火散布上。
	out["spread_mult"] = float(f.get("spread_mult", 1.0))
	# 指挥重规划间隔：塔利班更短，被打断后能更快重新分配职责。
	out["order_interval"] = float(f.get("order_interval", 5.0))

	_apply_armor(out, f, kind)
	_apply_palette(out, f, kind)
	return out


## 护甲注入：全局增减 + 按兵种例外，等级夹在 0..3。
## 降级时同步收缩覆盖部位，避免出现"显示护甲板但等级为 0"的错位。
static func _apply_armor(out: Dictionary, f: Dictionary, kind: String) -> void:
	var delta := int(f.get("armor_delta", 0))
	var bonuses: Dictionary = f.get("armor_bonus_by_kind", {})
	var bonus := int(bonuses.get(kind, 0))
	if delta == 0 and bonus == 0:
		return

	var base: Dictionary = BASE_ARMOR.get(kind, BASE_ARMOR["_default"])
	var level := clampi(int(base["level"]) + delta + bonus, 0, 3)
	var parts: Array = []
	if level > 0:
		parts = base["parts"]
		if level < int(base["level"]):
			# 降甲按等级收缩板件数量：3 级 4 件 -> 2 级 3 件。
			parts = parts.slice(0, mini(parts.size(), level + 1))

	out["armor_level"] = level
	out["helmet_level"] = int(base["helmet"])
	out["armor_parts"] = parts


## 外观注入：按兵种换制服色；可选的头巾色块交给 EnemyAgent 渲染。
static func _apply_palette(out: Dictionary, f: Dictionary, kind: String) -> void:
	var palette: Dictionary = f.get("palette", {})
	var entry: Dictionary = palette.get(kind, {})
	if entry.is_empty():
		return
	if entry.has("body"):
		out["body_color"] = entry["body"]
	if entry.has("gear"):
		out["gear_color"] = entry["gear"]
	if entry.has("headband"):
		out["headband_color"] = entry["headband"]


## 1. 土匪：简单。无指挥链、没有战术点数，靠 10 个人头盲目冲锋。
static func _bandit() -> Dictionary:
	return {
		"id": "bandit",
		"label": "土匪",
		"description": "无组织的武装匪帮，装备杂牌。没有指挥链，不会组织任何协同战术，只能靠人数和冲锋。",
		"difficulty": 0,
		"difficulty_label": "简单",
		"slot": "easy",
		# 战术预算 0 → 只能各打各的，所以人数给到 10。
		"tactic_budget": 0,
		"tactics": [],
		"composition": [
			"rifleman", "rifleman", "rifleman", "rifleman", "rifleman",
			"rusher", "rusher", "grenadier", "heavy", "sniper",
		],
		"reaction_mult": 1.4,
		"fire_interval_mult": 1.25,
		"sight_mult": 0.85,
		"preferred_range_mult": 1.0,
		"spread_mult": 1.35,
		"order_interval": 5.0,
		"armor_delta": -1,
		"palette": {
			"rifleman": {"body": Color(0.46, 0.38, 0.25), "gear": Color(0.28, 0.22, 0.14)},
			"rusher": {"body": Color(0.52, 0.33, 0.20), "gear": Color(0.31, 0.20, 0.12)},
			"grenadier": {"body": Color(0.54, 0.44, 0.25), "gear": Color(0.33, 0.26, 0.15)},
			"heavy": {"body": Color(0.37, 0.31, 0.21), "gear": Color(0.23, 0.19, 0.12)},
			"sniper": {"body": Color(0.44, 0.36, 0.23), "gear": Color(0.27, 0.22, 0.14)},
			"commander": {"body": Color(0.48, 0.36, 0.22), "gear": Color(0.30, 0.22, 0.13)},
		},
	}


## 2. 非正规军：普通。有基层指挥，能压制和包夹，但执行不够坚决。
static func _irregular() -> Dictionary:
	return {
		"id": "irregular",
		"label": "非正规军",
		"description": "有基本训练的民兵，基层指挥能组织双人突入和诱饵狙击，但打不起围房清剿。",
		"difficulty": 1,
		"difficulty_label": "普通",
		"slot": "normal",
		# 2 点预算：只够买双人突入 / 诱饵狙击，围房（4 点）打不起。
		"tactic_budget": 2,
		"tactics": ["entry", "bait"],
		"composition": [
			"commander", "rifleman", "rifleman", "rifleman", "rusher", "sniper", "grenadier",
		],
		"reaction_mult": 1.0,
		"fire_interval_mult": 1.0,
		"sight_mult": 1.0,
		"preferred_range_mult": 1.0,
		"spread_mult": 1.0,
		"order_interval": 5.0,
		"armor_delta": 0,
		"palette": {
			"rifleman": {"body": Color(0.25, 0.30, 0.25), "gear": Color(0.16, 0.19, 0.16)},
			"rusher": {"body": Color(0.29, 0.32, 0.26), "gear": Color(0.18, 0.20, 0.17)},
			"grenadier": {"body": Color(0.30, 0.31, 0.23), "gear": Color(0.19, 0.20, 0.15)},
			"heavy": {"body": Color(0.20, 0.23, 0.21), "gear": Color(0.13, 0.15, 0.14)},
			"sniper": {"body": Color(0.25, 0.28, 0.28), "gear": Color(0.16, 0.18, 0.18)},
			"commander": {"body": Color(0.26, 0.29, 0.26), "gear": Color(0.17, 0.19, 0.17)},
		},
	}


## 3. 塔利班：困难。指挥链完整、狙击手多、反应快、视力好、交战距离更远。
static func _taliban() -> Dictionary:
	return {
		"id": "taliban",
		"label": "塔利班",
		"description": "有实战经验的有组织武装。指挥链完整，能用围房、突入、诱饵狙击全套战术，但只养得起 5 个人。",
		"difficulty": 2,
		"difficulty_label": "困难",
		"slot": "hard",
		# 5 点预算：四项协同战术全开，代价是人少（5 人）。
		"tactic_budget": 5,
		"tactics": ["entry", "bait", "overwatch", "room_clear"],
		"composition": [
			"commander", "sniper", "sniper", "heavy", "grenadier",
		],
		"reaction_mult": 0.75,
		"fire_interval_mult": 1.0,
		"sight_mult": 1.15,
		"preferred_range_mult": 1.25,
		"spread_mult": 0.9,
		"order_interval": 3.5,
		# 部分兵种升一级甲：指挥、步枪、狙击、掷弹；重装已经满级，冲锋兵保持轻装。
		"armor_bonus_by_kind": {
			"commander": 1, "rifleman": 1, "sniper": 1, "grenadier": 1,
		},
		"armor_delta": 0,
		"palette": {
			"rifleman": {
				"body": Color(0.35, 0.31, 0.22), "gear": Color(0.23, 0.20, 0.14),
				"headband": Color(0.58, 0.53, 0.40),
			},
			"rusher": {"body": Color(0.39, 0.32, 0.20), "gear": Color(0.25, 0.20, 0.13)},
			"grenadier": {
				"body": Color(0.37, 0.31, 0.19), "gear": Color(0.24, 0.20, 0.13),
				"headband": Color(0.15, 0.14, 0.12),
			},
			"heavy": {"body": Color(0.29, 0.26, 0.19), "gear": Color(0.18, 0.17, 0.13)},
			"sniper": {
				"body": Color(0.31, 0.29, 0.23), "gear": Color(0.20, 0.18, 0.14),
				"headband": Color(0.55, 0.50, 0.38),
			},
			"commander": {
				"body": Color(0.34, 0.28, 0.18), "gear": Color(0.22, 0.18, 0.12),
				"headband": Color(0.10, 0.10, 0.09),
			},
		},
	}


## 4. 黑杰克小队：噩梦。全员热成像、全套战术、顶级护甲与反应速度；
## 显示名用美式呼号风格（Blackjack）。内部 id 仍沿用 "blackfox"：它是存档与
## 配装里已有的值，改 id 会让旧存档的派系失效，只改对玩家可见的名字。
## 人少但每一个都是精英，正面硬拼基本打不过，只能靠地形和消耗。
static func _blackfox() -> Dictionary:
	return {
		"id": "blackfox",
		"label": "黑杰克小队",
		"description": "全黑装备的雇佣兵精锐。全员热成像（可透烟）、全套协同战术、顶级护甲与近乎零延迟的反应。几乎无法正面战胜。",
		"difficulty": 3,
		"difficulty_label": "噩梦",
		"slot": "nightmare",
		"tactic_budget": 7,
		"tactics": ["entry", "bait", "overwatch", "room_clear"],
		"composition": [
			"commander", "heavy", "sniper", "sniper", "grenadier", "rifleman",
		],
		"reaction_mult": 0.55,
		"fire_interval_mult": 0.85,
		"sight_mult": 1.3,
		"preferred_range_mult": 1.35,
		"spread_mult": 0.72,
		"order_interval": 2.5,
		"armor_delta": 1,
		"armor_bonus_by_kind": {"commander": 1, "sniper": 1, "grenadier": 1},
		# 全员热成像：敌人可透烟观察，代价是中远距离散布偏大（见 EnemyAgent._fire_round）。
		"thermal_all": true,
		"palette": {
			"rifleman": {"body": Color(0.06, 0.065, 0.075), "gear": Color(0.03, 0.03, 0.035)},
			"rusher": {"body": Color(0.07, 0.07, 0.08), "gear": Color(0.035, 0.035, 0.04)},
			"grenadier": {"body": Color(0.065, 0.07, 0.08), "gear": Color(0.03, 0.035, 0.04)},
			"heavy": {"body": Color(0.05, 0.05, 0.06), "gear": Color(0.02, 0.02, 0.025)},
			"sniper": {"body": Color(0.06, 0.06, 0.07), "gear": Color(0.03, 0.03, 0.035)},
			"commander": {"body": Color(0.05, 0.055, 0.065), "gear": Color(0.02, 0.025, 0.03)},
		},
	}


## 5. 精英小队（Boss 战专用）：由部署台「Boss 战」开关强制选择，不出现在普通流派系列表里。
## 编制固定 1 Boss + 3 基础兵：exact_composition 让 _spawn() 不走
## 「按场地大小放大 2.2 倍、至少 14 人」的普通路径，否则 Boss 会被复制成一排。
## Boss 占 squad 的 commander 槽位（EnemyAgent.is_commander 对 boss 也为真），
## 所以 room_clear / overwatch 这套协同战术在 Boss 战里是能跑起来的。
static func _boss_squad() -> Dictionary:
	return {
		"id": "boss_squad",
		"label": "精英小队",
		"description": "单机 Boss 战专属编制：1 名精英指挥官 + 3 名护卫。Boss 半血召唤支援，残血进入狂暴。",
		"difficulty": 3,
		"difficulty_label": "噩梦",
		"slot": "nightmare",
		"tactic_budget": 7,
		"tactics": ["entry", "overwatch", "room_clear"],
		"composition": ["boss", "rifleman", "rifleman", "rusher"],
		# 精确编制：人数就是 composition 的长度，不按地图大小放大。
		"exact_composition": true,
		"reaction_mult": 1.0,
		"fire_interval_mult": 1.0,
		"sight_mult": 1.1,
		"preferred_range_mult": 1.2,
		"spread_mult": 0.85,
		"order_interval": 3.0,
		"armor_delta": 1,
		"palette": {
			"boss": {"body": Color(0.10, 0.10, 0.12), "gear": Color(0.25, 0.08, 0.06)},
			"rifleman": {"body": Color(0.13, 0.13, 0.15), "gear": Color(0.06, 0.06, 0.07)},
			"rusher": {"body": Color(0.16, 0.12, 0.13), "gear": Color(0.08, 0.06, 0.07)},
		},
	}
