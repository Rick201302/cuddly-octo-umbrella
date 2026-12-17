class_name Loadout
extends RefCounted

## 角色装备：护甲/头盔等级与覆盖部位、弹药类型。
## 数据挂在角色身上（玩家和每个敌人各一份），方便以后联机同步。

const ARMOR_PARTS := [
	"chest", "back", "left_side", "right_side",
	"shoulders", "groin", "thighs", "upper_arms", "knees",
]
const ARMOR_LABELS := {
	"chest": "胸部",
	"back": "背部",
	"left_side": "左肋",
	"right_side": "右肋",
	"shoulders": "肩部",
	"groin": "裆部",
	"thighs": "大腿",
	"upper_arms": "大臂/肘",
	"knees": "膝部",
}

const HELMET_PARTS := ["top", "high_cut", "low_cut", "face", "jaw", "ears"]
const HELMET_LABELS := {
	"top": "顶部",
	"high_cut": "高切",
	"low_cut": "低切",
	"face": "面罩",
	"jaw": "颚部",
	"ears": "耳部",
}

## 可选的真实弹种 id，顺序与 Items.AMMO_DEFS 一致。
## 旧的抽象类型（fmj/ap/hp/tracer/subsonic）不再出现在这里，
## 但下面几个查询方法仍会识别它们，避免旧存档/旧部署配置失效。
const AMMO_TYPES := [
	# 5.56×45mm
	"ammo_556_m193", "ammo_556_m855", "ammo_556_m855a1",
	"ammo_556_m995", "ammo_556_mk262", "ammo_556_mk318",
	# 7.62×39mm
	"ammo_762x39_m43", "ammo_762x39_7n23", "ammo_762x39_bp", "ammo_762x39_8m3",
	# 5.45×39mm
	"ammo_545_7n6", "ammo_545_7n10", "ammo_545_7n22", "ammo_545_7n39",
	# 7.62×51mm
	"ammo_762x51_m80", "ammo_762x51_m62", "ammo_762x51_m61",
	"ammo_762x51_m118lr", "ammo_762x51_m993",
	# 7.62×54R
	"ammo_762x54r_lps", "ammo_762x54r_7n1", "ammo_762x54r_7n13",
	# 12.99mm
	"ammo_127x99_std",
	# 9×19mm
	"ammo_9mm_fmj", "ammo_9mm_jhp", "ammo_9mm_pp", "ammo_9mm_9n31",
	# 4.6×30mm
	"ammo_46_fmj", "ammo_46_apsx",
	# .45 ACP
	"ammo_45_fmj", "ammo_45_jhp",
	# 12 Gauge
	"ammo_12ga_buck", "ammo_12ga_slug", "ammo_12ga_bird", "ammo_12ga_frag",
]

## 弹种 id → "口径名 弹种名"，例如 "ammo_556_m855" → "5.56×45mm M855"。
## 末尾 5 条是旧抽象类型的标签，只为旧存档/过场界面兜底。
const AMMO_LABELS := {
	# 5.56×45mm
	"ammo_556_m193": "5.56×45mm M193",
	"ammo_556_m855": "5.56×45mm M855",
	"ammo_556_m855a1": "5.56×45mm M855A1",
	"ammo_556_m995": "5.56×45mm M995",
	"ammo_556_mk262": "5.56×45mm Mk262",
	"ammo_556_mk318": "5.56×45mm Mk318 Mod 0",
	# 7.62×39mm
	"ammo_762x39_m43": "7.62×39mm M43",
	"ammo_762x39_7n23": "7.62×39mm 7N23",
	"ammo_762x39_bp": "7.62×39mm BP",
	"ammo_762x39_8m3": "7.62×39mm 8M3",
	# 5.45×39mm
	"ammo_545_7n6": "5.45×39mm 7N6",
	"ammo_545_7n10": "5.45×39mm 7N10",
	"ammo_545_7n22": "5.45×39mm 7N22",
	"ammo_545_7n39": "5.45×39mm 7N39",
	# 7.62×51mm
	"ammo_762x51_m80": "7.62×51mm M80",
	"ammo_762x51_m62": "7.62×51mm M62",
	"ammo_762x51_m61": "7.62×51mm M61",
	"ammo_762x51_m118lr": "7.62×51mm M118LR",
	"ammo_762x51_m993": "7.62×51mm M993",
	# 7.62×54R
	"ammo_762x54r_lps": "7.62×54R LPS",
	"ammo_762x54r_7n1": "7.62×54R 7N1",
	"ammo_762x54r_7n13": "7.62×54R 7N13",
	"ammo_127x99_std": "12.99标准弹",
	# 9×19mm
	"ammo_9mm_fmj": "9×19mm FMJ",
	"ammo_9mm_jhp": "9×19mm JHP",
	"ammo_9mm_pp": "9×19mm +P+",
	"ammo_9mm_9n31": "9×19mm 9N31",
	# 4.6×30mm
	"ammo_46_fmj": "4.6×30mm FMJ",
	"ammo_46_apsx": "4.6×30mm AP SX",
	# .45 ACP
	"ammo_45_fmj": ".45 ACP FMJ",
	"ammo_45_jhp": ".45 ACP JHP",
	# 12 Gauge
	"ammo_12ga_buck": "12 Gauge 00 鹿弹",
	"ammo_12ga_slug": "12 Gauge 独头弹",
	"ammo_12ga_bird": "12 Gauge 鸟弹",
	# 旧存档兼容
	"fmj": "普通弹",
	"ap": "穿甲弹",
	"hp": "达姆弹",
	"tracer": "曳光弹",
	"subsonic": "亚音速弹",
}

# 部署台可选的弹匣数量：1..8 挡，实际上限仍由胸挂决定。
# 弹匣类型已移到配件系统的 mag 槽，不再走这里的 MAG_TYPES。
const MAGAZINES := [1, 2, 3, 4, 5, 6, 7, 8]
const MAG_TYPES := ["standard", "extended", "quick"]
const MAG_LABELS := {
	"standard": "标准",
	"extended": "扩容",
	"quick": "快拔",
}

# ---- 护甲系统 2.0（玩家用）----
# 防弹衣只是载体，本身不挡弹；真正挡弹的是 plate_parts 里装的插板。
# 插板按部位管理：同一部位可以叠多块（容量见 Items.PLATE_PART_CAPS），
# plate_parts 里一块板占一项，重复出现即代表该部位叠了几块。
# 所有已装插板共用同一材质与等级，避免每块板单独配置太复杂。
var carrier_id := "carrier_none"
var plate_material := "ceramic"
var plate_level := 3
var plate_parts: Array[String] = []
## 插板耐久：键是槽位 "部位#序号"（如 chest#0、chest#1），值 0~100。
## 100~1 防护相同，归零后该块板报废；同一部位全部报废才彻底失去防护。
var plate_durability: Dictionary = {}
var helmet_id := "helmet_none"
var mask_id := "mask_none"
var mask_hits := 0
var headset_id := "headset_none"
var rig_id := "rig_light"

# ---- 旧字段：只作兼容镜像，不要当权威数据用 ----
# 敌人（enemy.gd / factions.gd）直接注入 armor_level / helmet_level /
# armor_parts，仍走这套旧路径；旧存档、暂停菜单、背包界面也还在读。
# 玩家用新字段时由 refresh_legacy_mirrors() 把 plate_parts / helmet 同步过来。
var armor_level := 0
var plate_id := "plate_none"
var helmet_level := 0
var helmet_parts: Array[String] = ["top"]
var armor_parts: Array[String] = []
var ammo_type := "ammo_556_m855"


## 玩家武器链路只传 torso/head/legs/arms 这类粗部位，敌人链路才传 chest/back。
## 这两组别名必须映射到同一批插板，否则 PVP 里护甲会被整条绕过。
## 肩部拆成左右之后，"torso" 仍然覆盖全部七块躯干部位。
const TORSO_PLATE_PARTS := [
	"chest", "abdomen", "back", "left_side", "right_side",
	"left_shoulder", "right_shoulder",
]
const ARM_PLATE_PARTS := ["upper_arms"]
const LEG_PLATE_PARTS := ["thighs", "knees"]

## 旧存档 / 敌人护甲部位 → 新分部位体系。旧档里的 shoulders / groin
## 没有对应的独立容量，分别折算到胸口与腹部，不会凭空丢防护。
const LEGACY_PART_ALIASES := {
	"shoulders": "chest",
	"groin": "abdomen",
}


## 部位槽位键：一块板一个键，同部位按插入顺序编号。
static func plate_slot_key(part: String, index: int) -> String:
	return "%s#%d" % [part, index]


## 该部位按顺序的第几块板还剩多少耐久（0 表示已报废）。
## 耐久上限由材质与等级决定，见 Items.plate_max_hp()。
func plate_slot_hp(part: String, index: int) -> float:
	var cap := plate_max_hp()
	return clampf(float(plate_durability.get(plate_slot_key(part, index), cap)), 0.0, cap)


## 一块插板的耐久上限（当前型号，全身统一）。
func plate_max_hp() -> float:
	return Items.plate_max_hp(plate_material, plate_level)


## 该部位现存几块插板（含已报废的，报废板仍占重量，要卸下才轻）。
func part_count(part: String) -> int:
	var total := 0
	for p in plate_parts:
		if p == part:
			total += 1
	return total


## 该部位最多能挂几块，数据在 Items.PLATE_PART_CAPS。
func part_capacity(part: String) -> int:
	return Items.plate_part_capacity(part)


## 该部位是否还有至少一块完好插板：只有这时才参与挡弹。
func part_live(part: String) -> bool:
	for i in part_count(part):
		if plate_slot_hp(part, i) > 0.0:
			return true
	return false


## 该部位几块板还完好，界面显示 "2/4" 用。
func part_intact(part: String) -> int:
	var total := 0
	for i in part_count(part):
		if plate_slot_hp(part, i) > 0.0:
			total += 1
	return total


## 该部位剩余耐久最高的一块（未受击时就是满耐久）。
func part_hp(part: String) -> float:
	var best := 0.0
	for i in part_count(part):
		best = maxf(best, plate_slot_hp(part, i))
	return best


func covers(part: String) -> bool:
	if part == "head":
		return _helmet_any_part() or mask_id != "mask_none"
	if part in HELMET_PARTS:
		if (part == "face" or part == "jaw") and mask_id != "mask_none":
			return true
		if helmet_id != "helmet_none":
			var helmet := Items.helmet_def(helmet_id)
			if not helmet.is_empty():
				return part in helmet.get("parts", [])
		# 敌人 / 旧存档 / 旧 UI：只有等级与部位数组。
		return helmet_level > 0 and part in helmet_parts
	if part == "torso":
		return _plate_covers_any(TORSO_PLATE_PARTS)
	if part == "arms":
		return _plate_covers_any(ARM_PLATE_PARTS)
	if part == "legs":
		return _plate_covers_any(LEG_PLATE_PARTS)
	# 精确部位（chest/abdomen/back/left_shoulder...）走分部位判断。
	if not plate_parts.is_empty():
		return part_live(part)
	# 敌人 / 旧存档：armor_level 表示护甲强度，armor_parts 表示覆盖部位。
	if armor_level <= 0:
		return false
	if part in armor_parts:
		return true
	# 新部位名落到旧 armor_parts 的别名上（敌人仍写 shoulders / groin）。
	var alias := String(LEGACY_PART_ALIASES.get(part, ""))
	return alias != "" and alias in armor_parts


## 任一指定插板部位是否被覆盖。新系统看 plate_parts，旧存档退回 armor_parts。
func _plate_covers_any(parts: Array) -> bool:
	if not plate_parts.is_empty():
		for p in parts:
			if part_live(String(p)):
				return true
		return false
	if armor_level <= 0:
		return false
	for p in parts:
		var key := String(p)
		if key in armor_parts:
			return true
		var alias := String(LEGACY_PART_ALIASES.get(key, ""))
		if alias != "" and alias in armor_parts:
			return true
	return false


## 粗部位 head 是否被头盔覆盖：头盔任意一个部件都算护住头。
func _helmet_any_part() -> bool:
	if helmet_id != "helmet_none":
		var helmet := Items.helmet_def(helmet_id)
		if not helmet.is_empty():
			return not (helmet.get("parts", []) as Array).is_empty()
	return helmet_level > 0 and not helmet_parts.is_empty()


## 兼容旧调用：该部位最好的那块插板的耐久（没有板返回 0）。
func plate_hp(part: String) -> float:
	return part_hp(part)


## 把粗部位或精确部位解析成一块还有耐久的插板部位。
func plate_part_for_hit(part: String) -> String:
	if part_live(part):
		return part
	var candidates: Array = []
	match part:
		"torso":
			candidates = TORSO_PLATE_PARTS
		"arms":
			candidates = ARM_PLATE_PARTS
		"legs":
			candidates = LEG_PLATE_PARTS
	for p in candidates:
		if part_live(String(p)):
			return String(p)
	return ""


## 该部位最外层还没报废的板子编号；-1 表示该部位已经没板可挡。
## 叠板按"从外到内"逐块吃伤害：第一块打穿才轮到第二块。
func _outer_slot_index(part: String) -> int:
	for i in part_count(part):
		if plate_slot_hp(part, i) > 0.0:
			return i
	return -1


## 挡下一发后扣耐久；面罩记一次裂痕。插板归零只影响那块板，
## 同一部位还有别的板时该部位继续有防护。
const PLATE_HIT_LOSS := 20.0


func register_block(cover_part: String, amount: float) -> void:
	if amount <= 0.0:
		return
	if (cover_part == "face" or cover_part == "jaw") and mask_id != "mask_none":
		mask_hits += 1
		return
	var plate_part := plate_part_for_hit(cover_part)
	if plate_part == "":
		return
	var index := _outer_slot_index(plate_part)
	if index < 0:
		return
	var loss := maxf(8.0, minf(35.0, amount * 0.35)) * Items.plate_wear(plate_material)
	var key := plate_slot_key(plate_part, index)
	plate_durability[key] = maxf(0.0, plate_slot_hp(plate_part, index) - loss)
	if plate_slot_hp(plate_part, index) <= 0.0:
		refresh_legacy_mirrors()


## 面罩裂痕等级：0 完好，1 少量裂痕，2 几乎看不清。
func mask_crack_stage() -> int:
	if mask_id == "mask_none":
		return 0
	if mask_hits >= 4:
		return 2
	if mask_hits >= 2:
		return 1
	return 0


## 新一局/重新部署时把插板和面罩恢复到完好。
func reset_durability() -> void:
	plate_durability.clear()
	var counts: Dictionary = {}
	for part in plate_parts:
		var index := int(counts.get(part, 0))
		counts[part] = index + 1
		plate_durability[plate_slot_key(part, index)] = plate_max_hp()
	mask_hits = 0
	refresh_legacy_mirrors()


## 返回护甲信息给 block_chance()：
##   - 玩家插板 → {"kind": "plate", "material": ..., "level": ...}
##   - 玩家头盔 → {"kind": "helmet", "block": ...}
##   - 敌人/旧存档 → int armor_level（保持 [0, .3, .5, .7] 旧表）
## 调用方（player.gd / weapon_controller.gd）原样透传，不需要改签名。
func level_for(part: String) -> Variant:
	if part == "head" or part in HELMET_PARTS:
		var block := 0.0
		var covered := false
		if helmet_id != "helmet_none":
			var helmet := Items.helmet_def(helmet_id)
			if not helmet.is_empty() and (part == "head" or part in helmet.get("parts", [])):
				block = maxf(block, float(helmet.get("block", 0.0)))
				covered = true
		# 面罩只补脸/下颚/整个头部的防护，不改变头盔本身覆盖的顶部/耳部。
		if (part == "face" or part == "jaw" or part == "head") and mask_id != "mask_none":
			block = maxf(block, float(Items.mask_def(mask_id).get("block", 0.0)))
			covered = true
		if covered:
			return {"kind": "helmet", "block": block}
		if helmet_id == "helmet_none":
			return helmet_level
		return {"kind": "helmet", "block": 0.0}
	var plate_parts_for_hit: Array = []
	match part:
		"torso":
			plate_parts_for_hit = TORSO_PLATE_PARTS
		"arms":
			plate_parts_for_hit = ARM_PLATE_PARTS
		"legs":
			plate_parts_for_hit = LEG_PLATE_PARTS
	if not plate_parts_for_hit.is_empty():
		if _plate_covers_any(plate_parts_for_hit):
			return {"kind": "plate", "material": plate_material, "level": plate_level}
		return {"kind": "plate", "material": plate_material, "level": 0}
	if not plate_parts.is_empty():
		if part_live(part):
			return {"kind": "plate", "material": plate_material, "level": plate_level}
		return {"kind": "plate", "material": plate_material, "level": 0}
	return armor_level


## 护甲挡住这一发的概率。
## 参数允许三种形式：
##   - 新系统 Dictionary → 插板按材质+等级查表，头盔直接取 block；
##   - 旧插板 id（String，旧存档）→ Items.PLATES 的 block_base；
##   - 旧等级 int（敌人/旧存档）→ 原来的 [0, .3, .5, .7] 表。
## 弹种的 armor_pen 是"更容易穿透"的修正，所以从挡弹率里减掉。
static func block_chance(plate_or_level: Variant, ammo_id: String) -> float:
	var base: float = 0.0
	if typeof(plate_or_level) == TYPE_DICTIONARY:
		var info: Dictionary = plate_or_level
		var kind := String(info.get("kind", ""))
		if kind == "plate":
			base = Items.plate_block(
				String(info.get("material", "")), int(info.get("level", 0)))
		elif kind == "helmet":
			base = float(info.get("block", 0.0))
	elif typeof(plate_or_level) == TYPE_STRING:
		base = float(Items.plate(String(plate_or_level)).get("block_base", 0.0))
	else:
		var level: int = clampi(int(plate_or_level), 0, 3)
		base = float([0.0, 0.3, 0.5, 0.7][level])
	return clampf(base - _ammo_armor_pen(ammo_id), 0.0, 1.0)


## 弹种的穿甲修正。旧抽象类型（旧存档/旧部署配置）保留原来的数值。
static func _ammo_armor_pen(ammo_id: String) -> float:
	var def: Dictionary = Items.ammo_def(ammo_id)
	if not def.is_empty():
		return float(def.get("armor_pen", 0.0))
	match ammo_id:
		"ap":
			return 0.25
		"hp":
			return 0.15
	return 0.0


## 负重基准：衣物、耳机和随身小件约 2 kg，武器与所有装备物资都实打实压在背上。
## 总负重 = 枪 + 身上装备 + 背包物资（见 weapon_weight() / carried_weight()）。
## 惩罚按三档分配：大部分变成体力消耗（冲刺更掉、站定回得慢、负重走路持续掉），
## 中等部分压低体力上限，移动速度只吃一小部分。
const BASE_KIT_WEIGHT := 2.0
## 移速（小头）：每超出基准 1kg 只慢 0.5%，冲刺 0.8%。
const SPEED_PENALTY_PER_KG := 0.005
const SPRINT_PENALTY_PER_KG := 0.008
## 体力（大头）：冲刺每秒多掉 3.5%，回复慢 1%，超过 6kg 走路还会持续流失。
## 回复系数比冲刺缓和：装备再重也得回得动气，否则只能站着喘。
const STAMINA_DRAIN_PER_KG := 0.035
const STAMINA_REGEN_PENALTY_PER_KG := 0.010
## 体力上限（中头）：每超出基准 1kg 压 0.4%，最多压到 82%。
const STAMINA_CAP_PENALTY_PER_KG := 0.004
## 枪械额外压体力回复：超过 1kg 的部分每公斤再慢 1.5%，
## 背着 8kg 机枪站定回体力比轻装慢一成多，换枪能感觉到但不至于回不上气。
const WEAPON_REGEN_FREE_KG := 1.0
const WEAPON_REGEN_PENALTY_PER_KG := 0.015
## 负重走路持续流失：超过 6kg 的部分每公斤每秒掉 1 点体力，轻装走路依旧不消耗。
const WALK_DRAIN_FREE_KG := 6.0
const WALK_DRAIN_PER_KG := 0.010
const MIN_EQUIP_SPEED := 0.70
const MIN_EQUIP_SPRINT := 0.62
const MAX_STAMINA_DRAIN := 1.5
const MIN_STAMINA_REGEN := 0.72
const MIN_STAMINA_CAP := 0.82
## 人机功效惩罚：武器自身的 ergonomics 决定抬手快慢，携带物再从这个基础值上往下扣。
## 每超出基准 1kg 扣 0.7%（最多 16%），盾牌/断线钳/重胸挂这类"挂身上占手"的东西另算定额。
## 这一档刻意留得轻：换弹、掏枪、开镜速度掉太多就没法玩了。
const ERGO_PER_KG := 0.007
const MAX_ERGONOMICS_WEIGHT_LOSS := 0.16
## 携带物累计最多扣掉 45% 的人机功效，避免堆满之后举镜慢到没法玩。
const MAX_ERGONOMICS_PENALTY := 0.45
## 武器负重上限（kg）：只算枪，不含装备物资。AA-12 空枪+弹鼓 22kg 已贴近上限，
## 再塞任何一把枪（最轻手枪 0.9kg）都会超 22.5kg 被部署校验拦下——
## 「带了 AA-12 就不能带别的枪」是重量预算的自然结果，不是针对某把枪的硬编码开关。
## 现有最重组合（m249+rpk+手枪≈21.7kg）仍在上限内，不受影响。
const WEAPON_WEIGHT_CAP := 22.5


## 三把枪的总重量（kg）：主武器 1/2 与手枪一起压在背上。
## 只在部署后由 GameState.deployed_weapon_ids 结算，大厅里还没拿枪所以是 0。
func weapon_weight() -> float:
	var weight := 0.0
	if GameState == null:
		return weight
	for raw_id in GameState.deployed_weapon_ids:
		var def := WeaponDefs.by_id(String(raw_id))
		if def != null:
			weight += def.weight
	return weight


## 给定武器 id 列表的总重（kg），供部署校验在拿不到实例时复用同一口径。
static func weapon_weight_of(ids: Array) -> float:
	var w := 0.0
	for raw_id in ids:
		var def := WeaponDefs.by_id(String(raw_id))
		if def != null:
			w += def.weight
	return w


## 是否超武器负重上限（留 1g 容差避免浮点边界误拦）。
static func weapon_overweight(ids: Array) -> bool:
	return weapon_weight_of(ids) > WEAPON_WEIGHT_CAP + 0.001


## 身上装备与背包物资的重量（kg）：防弹衣 + 插板 + 头盔 + 胸挂 + 弹药 + 物资，不含枪。
## 每块插板单独计重：同一部位叠 4 块就是 4 份重量。
func carried_weight() -> float:
	var weight := float(Items.armor_carrier(carrier_id).get("weight", 0.0))
	weight += float(plate_parts.size()) \
			* float(Items.plate_material(plate_material).get("weight", 0.0))
	weight += float(Items.helmet_def(helmet_id).get("weight", 0.0))
	weight += float(Items.mask_def(mask_id).get("weight", 0.0))
	weight += float(Items.headset_def(headset_id).get("weight", 0.0))
	weight += float(Items.rig(rig_id).get("weight", 0.0))
	# 携带的弹药同样压在身上：霰弹更重、反器材弹最重，带满一局明显拖慢。
	if GameState != null:
		weight += float(GameState.carried_ammo_weight)
		# 背包里的备用瞄具也占重量；带三件会明显比只带枪上那一件慢。
		weight += float(GameState.carried_optics.size()) * GameState.CARRIED_OPTIC_WEIGHT
		# 手持道具与部署物同样压在身上：盾牌 5.5kg 不是摆设，地雷/铁丝网也算。
		for item_id in GearDefs.equipment_ids():
			weight += float(GameState.item_count(String(item_id))) * GearDefs.weight(String(item_id))
		for item_id in GearDefs.deployable_ids():
			weight += float(GameState.item_count(String(item_id))) * GearDefs.weight(String(item_id))
		# 医疗物资也压在身上：血袋 1.2kg、急救包 0.35kg，带满胸挂明显变沉。
		weight += GameState.medical_carry_weight()
		# 投掷物同理：手雷 0.4kg、烟雾弹 0.5kg，八颗挂满就是额外四公斤。
		weight += GameState.throwable_carry_weight()
	return weight


## 全身总负重（kg）：枪 + 装备 + 物资，界面与所有惩罚共用这一个口径。
func total_weight() -> float:
	return weapon_weight() + carried_weight()


## 超出基准的那部分重量，界面和计算共用同一口径。
func overweight() -> float:
	return maxf(0.0, total_weight() - BASE_KIT_WEIGHT)


## 旧名字保留：早期只有插板算重，现在全身都算，语义等同 overweight()。
func plate_overweight() -> float:
	return overweight()


## 负重带来的普通移动速度倍率（1.0 = 无惩罚）。三档里这一档最轻。
func armor_penalty() -> float:
	return clampf(1.0 - overweight() * SPEED_PENALTY_PER_KG, MIN_EQUIP_SPEED, 1.0)


## 负重带来的冲刺速度倍率。比走路略陡，但依旧是小头。
func sprint_penalty() -> float:
	return clampf(1.0 - overweight() * SPRINT_PENALTY_PER_KG, MIN_EQUIP_SPRINT, 1.0)


## 冲刺时每秒体力消耗倍率（>1 = 更快掉体力）。负重惩罚的主要出口。
func stamina_drain_mult() -> float:
	return clampf(1.0 + overweight() * STAMINA_DRAIN_PER_KG, 1.0, MAX_STAMINA_DRAIN)


## 站定回体力的倍率：先按总重扣，再按枪的重量补一刀。player.gd 在 _update_stamina() 里乘上它。
func stamina_regen_mult() -> float:
	var mult := 1.0 - overweight() * STAMINA_REGEN_PENALTY_PER_KG
	mult -= maxf(0.0, weapon_weight() - WEAPON_REGEN_FREE_KG) * WEAPON_REGEN_PENALTY_PER_KG
	return clampf(mult, MIN_STAMINA_REGEN, 1.0)


## 体力上限倍率：负重主要压这里的中档惩罚，最多压到六成。
func stamina_cap_mult() -> float:
	return clampf(1.0 - overweight() * STAMINA_CAP_PENALTY_PER_KG, MIN_STAMINA_CAP, 1.0)


## 负重走路每秒流失的体力（0 = 轻装，走路不消耗）。player.gd 在 _update_stamina() 里按帧扣。
func walk_drain_per_sec() -> float:
	return maxf(0.0, overweight() - WALK_DRAIN_FREE_KG) * WALK_DRAIN_PER_KG


## 携带物让人机功效下降的比例（0 = 没扣，0.45 = 扣到底）。
## 两个来源叠加：一是超出基准的负重，二是装备自带的 ergo_penalty 定额
## （胸挂在 Items.RIGS，盾牌/断线钳/地雷这些在 GearDefs）。
func ergo_penalty() -> float:
	var loss := minf(plate_overweight() * ERGO_PER_KG, MAX_ERGONOMICS_WEIGHT_LOSS)
	loss += float(Items.rig(rig_id).get("ergo_penalty", 0.0))
	if GameState != null:
		for raw_id in GearDefs.equipment_ids():
			var id := String(raw_id)
			var n := int(GameState.item_count(id))
			if n > 0:
				loss += float(n) * float(GearDefs.def(id).get("ergo_penalty", 0.0))
		for raw_id in GearDefs.deployable_ids():
			var did := String(raw_id)
			var dn := int(GameState.item_count(did))
			if dn > 0:
				loss += float(dn) * float(GearDefs.def(did).get("ergo_penalty", 0.0))
	return clampf(loss, 0.0, MAX_ERGONOMICS_PENALTY)


## 实际人机功效倍率（1.0 = 完全没被携带物拖累，0.55 = 最钝）。
## weapon_controller 用它缩放举镜速度和掏枪时长。
func ergo_mult() -> float:
	return clampf(1.0 - ergo_penalty(), 0.55, 1.0)


# ================================================================ 护甲配置接口

## 从胸挂读取可携带的弹匣数。
func max_magazines() -> int:
	return Items.rig_max_magazines(rig_id)


## 当前载体允许安装插板的部位，顺序固定（见 Items.PLATE_PART_ORDER）。
func plate_slots() -> Array[String]:
	return Items.carrier_parts(carrier_id)


## 当前载体所有部位的插板总容量（各部位上限之和，不是必须装满）。
func max_plates() -> int:
	return Items.carrier_capacity(carrier_id)


## 该部位还能不能再塞一块：必须在载体部位里，且没到分部位上限。
func can_add_plate(part: String) -> bool:
	if not part in plate_slots():
		return false
	return part_count(part) < part_capacity(part)


## 装一块板到指定部位。部位不对或已满返回 false。
func add_plate(part: String) -> bool:
	if not can_add_plate(part):
		return false
	var index := part_count(part)
	plate_parts.append(part)
	plate_durability[plate_slot_key(part, index)] = plate_max_hp()
	refresh_legacy_mirrors()
	return true


## 从指定部位卸一块板。优先卸已经打废的板，其次是最后装上的那块。
func remove_plate(part: String) -> bool:
	var index := part_count(part) - 1
	if index < 0:
		return false
	for i in part_count(part):
		if plate_slot_hp(part, i) <= 0.0:
			index = i
			break
	_erase_plate_at(part, index)
	refresh_legacy_mirrors()
	return true


## 清空指定部位的插板。
func clear_part(part: String) -> void:
	while part_count(part) > 0:
		_erase_plate_at(part, part_count(part) - 1)
	refresh_legacy_mirrors()


## 删除第 index 块板，并把后面几块的耐久记录跟着往前挪，保证键和实物对得上。
func _erase_plate_at(part: String, index: int) -> void:
	var target := part_count(part) - 1
	var seen := -1
	for i in plate_parts.size():
		if plate_parts[i] != part:
			continue
		seen += 1
		if seen == index:
			target = i
			break
	if target < 0:
		return
	plate_parts.remove_at(target)
	var total := part_count(part)
	var clean: Dictionary = {}
	for i in total:
		var old_key := plate_slot_key(part, i if i < index else i + 1)
		clean[plate_slot_key(part, i)] = clampf(
			float(plate_durability.get(old_key, plate_max_hp())), 0.0, plate_max_hp())
	for key in plate_durability.keys():
		if String(key).begins_with(part + "#"):
			plate_durability.erase(key)
	for key in clean:
		plate_durability[key] = clean[key]


## 换防弹衣载体。装不下的插板会被裁掉，换回无防弹衣时清空插板。
func set_carrier(id: String) -> void:
	if Items.armor_carrier(id).is_empty():
		return
	carrier_id = id
	# 换回无防弹衣时插板无处可装，直接清空（否则 sanitize 会按部位反推载体）。
	if max_plates() <= 0:
		plate_parts.clear()
	sanitize()
	refresh_legacy_mirrors()


## 设置插板材质（所有已装插板共用）。换材质等于换整套板：
## 已装板按耐久百分比折算到新上限，避免陶瓷 120/130 换成钢制后依然按 120 算。
func set_plate_material(id: String) -> void:
	if Items.plate_material(id).is_empty():
		return
	var old_max := plate_max_hp()
	plate_material = id
	_rescale_durability(old_max)
	refresh_legacy_mirrors()


## 设置插板等级（1-4，所有已装插板共用）。等级越高板越厚，耐久上限也越高。
func set_plate_level(level: int) -> void:
	if Items.plate_level(clampi(level, 1, 4)).is_empty():
		return
	var old_max := plate_max_hp()
	plate_level = clampi(level, 1, 4)
	_rescale_durability(old_max)
	refresh_legacy_mirrors()


## 换型号后按比例改写每块板的耐久，保留"打残了多少"的相对状态。
func _rescale_durability(old_max: float) -> void:
	var new_max := plate_max_hp()
	if is_equal_approx(old_max, new_max) or old_max <= 0.0:
		return
	for part in plate_parts:
		for i in part_count(part):
			var key := plate_slot_key(part, i)
			if not plate_durability.has(key):
				continue
			var ratio := clampf(float(plate_durability[key]) / old_max, 0.0, 1.0)
			plate_durability[key] = ratio * new_max


## 一次写入整组插板部位。允许重复（同部位多块），超出分部位容量的部分
## 由 sanitize 裁掉；旧存档的 shoulders / groin 会自动折算到胸口 / 腹部。
func set_plate_parts(parts: Array[String]) -> void:
	plate_parts.clear()
	for part in parts:
		plate_parts.append(String(part))
	refresh_legacy_mirrors()


## 装上/卸下一块部位插板。已装过就卸一块，否则尝试装一块。
func toggle_plate_part(part: String) -> void:
	if part_count(part) > 0:
		remove_plate(part)
		return
	add_plate(part)


## 每个可挂板的部位各装一块（暂停菜单快速切换载体时用）。
## 不按容量堆满：堆满是玩家自己权衡重量后的决定，不能替他做。
func fill_plates() -> void:
	plate_parts.clear()
	plate_durability.clear()
	for part in plate_slots():
		plate_parts.append(part)
		plate_durability[plate_slot_key(part, 0)] = plate_max_hp()
	refresh_legacy_mirrors()


## 设置头盔。传 helmet_none 会同时清掉旧 helmet_level/helmet_parts。
func set_helmet(id: String) -> void:
	if Items.helmet_def(id).is_empty():
		return
	helmet_id = id
	if helmet_id == "helmet_none":
		helmet_level = 0
		helmet_parts.clear()
	refresh_legacy_mirrors()


## 设置头盔面罩。换面罩等于换一块新的，裂痕清零。
func set_mask(id: String) -> void:
	if Items.mask_def(id).is_empty():
		return
	mask_id = id
	mask_hits = 0


## 设置耳机（只影响闪光弹耳鸣，不影响防弹）。
func set_headset(id: String) -> void:
	if Items.headset_def(id).is_empty():
		return
	headset_id = id


## 设置胸挂（决定 max_magazines）。
func set_rig(id: String) -> void:
	if Items.rig(id).is_empty():
		return
	rig_id = id


## 校验字段并裁剪 plate_parts：
## - 只能是载体开放的部位，每个部位不超过 Items.PLATE_PART_CAPS 的上限；
## - 旧存档的 shoulders / groin 折算成 chest / abdomen；
## - 耐久按 "部位#序号" 重建，旧格式（只写部位名）的耐久挪到该部位第一块。
func sanitize() -> void:
	if Items.armor_carrier(carrier_id).is_empty():
		carrier_id = "carrier_none"
	# 直接写 plate_parts、没设载体时按部位反推载体，避免静默丢配置。
	if carrier_id == "carrier_none" and not plate_parts.is_empty():
		var normalized_pre: Array[String] = []
		for raw in plate_parts:
			normalized_pre.append(_normalize_part(String(raw)))
		carrier_id = Items.carrier_for_parts(normalized_pre)
	if Items.plate_material(plate_material).is_empty():
		plate_material = "ceramic"
	plate_level = clampi(plate_level, 1, 4)
	if Items.helmet_def(helmet_id).is_empty():
		helmet_id = "helmet_none"
	if Items.mask_def(mask_id).is_empty():
		mask_id = "mask_none"
	if Items.headset_def(headset_id).is_empty():
		headset_id = "headset_none"
	if Items.rig(rig_id).is_empty():
		rig_id = "rig_light"
	var slots := plate_slots()
	var counts: Dictionary = {}
	var kept: Array[String] = []
	for raw in plate_parts:
		var part := _normalize_part(String(raw))
		if part == "" or not part in slots:
			continue
		var used := int(counts.get(part, 0))
		if used >= part_capacity(part):
			continue
		counts[part] = used + 1
		kept.append(part)
	plate_parts.clear()
	for part in kept:
		plate_parts.append(part)
	# 耐久按块重建：旧键（只写部位名）优先给第一块，其余默认满耐久。
	var old := plate_durability
	var clean: Dictionary = {}
	var index_of: Dictionary = {}
	for part in plate_parts:
		var index := int(index_of.get(part, 0))
		index_of[part] = index + 1
		var key := plate_slot_key(part, index)
		var fallback := plate_max_hp()
		if index == 0 and old.has(part):
			fallback = float(old[part])
		clean[key] = clampf(float(old.get(key, fallback)), 0.0, plate_max_hp())
	plate_durability = clean


## 旧部位名 → 新分部位 id。未知部位返回空串。
static func _normalize_part(part: String) -> String:
	if Items.PLATE_PART_CAPS.has(part):
		return part
	return String(LEGACY_PART_ALIASES.get(part, ""))


## 把新字段同步到旧字段（plate_id / armor_level / armor_parts / helmet_*）。
## 敌人不用新字段，所以永远不会走到这里，旧路径保持原样。
## 注意：helmet_id 为 none 时不覆盖旧 helmet_level，方便旧部署台/旧存档过渡。
func refresh_legacy_mirrors() -> void:
	sanitize()
	armor_parts.clear()
	for part in plate_slots():
		# 碎板不再显示在护甲模型/旧镜像里；耐久 1 仍然算有效。
		# 同一部位多块板只写一次：旧模型是"部位有没有板"，不是"几块板"。
		if part_live(part):
			armor_parts.append(part)
	if armor_parts.is_empty() or max_plates() <= 0:
		armor_level = 0
		plate_id = "plate_none"
	else:
		armor_level = Items.plate_level_legacy(plate_level)
		plate_id = Items.legacy_plate_for_material(plate_material)
	if helmet_id == "helmet_none":
		return
	var helmet := Items.helmet_def(helmet_id)
	helmet_parts.clear()
	if helmet.is_empty():
		helmet_level = 0
		return
	var raw_parts: Variant = helmet.get("parts", [])
	if typeof(raw_parts) == TYPE_ARRAY:
		for raw_part in raw_parts:
			helmet_parts.append(String(raw_part))
	helmet_level = Items.helmet_legacy_level(helmet_id)


## 未被挡住时的伤害倍率。数据来自 Items.AMMO_DEFS；
## 旧抽象类型（旧存档）保留原倍率，找不到的 id 返回 1.0。
static func ammo_damage_mult(ammo_id: String) -> float:
	var def: Dictionary = Items.ammo_def(ammo_id)
	if not def.is_empty():
		return float(def.get("damage_mult", 1.0))
	match ammo_id:
		"ap":
			return 0.9
		"hp":
			return 1.4
		"subsonic":
			return 0.95
	return 1.0


## 枪声的音量偏移（dB）。弹种表里已经没有亚音速类型，统一返回 0.0。
static func ammo_sound_db(_ammo_id: String) -> float:
	return 0.0


## 曳光弹的弹道会画得更亮更持久，判断逻辑集中在弹药数据里。
static func ammo_is_tracer(ammo_id: String) -> bool:
	var def: Dictionary = Items.ammo_def(ammo_id)
	if not def.is_empty():
		return bool(def.get("tracer", false))
	return ammo_id == "tracer"


## 弹丸数覆盖：独头弹这种 pellets=1 的弹种会覆盖武器默认弹丸数。
## weapon_controller.gd 目前没有调用它，需要主对话接入（见交接说明）。
static func ammo_pellets(ammo_id: String, default_pellets: int) -> int:
	var def: Dictionary = Items.ammo_def(ammo_id)
	if def.has("pellets"):
		return maxi(1, int(def.get("pellets", default_pellets)))
	return default_pellets


## 把命中点解析成具体护甲部位。
static func resolve_part(hit_pos: Vector3, target: Node3D) -> String:
	var local := hit_pos - target.global_position
	var flat := Vector3(local.x, 0.0, local.z).rotated(Vector3.UP, -target.rotation.y)
	var y := local.y
	# 联机替身蹲下时碰撞箱变矮，部位阈值也要按同一比例回收。
	if target.has_method("get_crouch"):
		y /= lerpf(1.0, 0.72, clampf(float(target.get_crouch()), 0.0, 1.0))
	var signed_x := flat.x
	var lateral := absf(flat.x)
	var forward := -flat.z

	if y > 1.45:
		if y > 1.62:
			return "top"
		if forward > 0.06:
			return "face"
		if lateral > 0.16:
			return "ears"
		return "jaw"

	if y > 0.9:
		if lateral > 0.22:
			return "upper_arms"
		# 肩线（锁骨到肩峰这一段）单独给左右肩板判定。
		if y > 1.30 and lateral > 0.10:
			return "left_shoulder" if signed_x < 0.0 else "right_shoulder"
		# 正面按高度分上下：胸口（有 4 个板位）在上，腹部（2 个板位）在下。
		if forward > 0.08:
			return "chest" if y > 1.16 else "abdomen"
		if forward < -0.08:
			return "back"
		# 躯干两侧：给侧板一个可命中的部位。
		if lateral > 0.10:
			return "left_side" if signed_x < 0.0 else "right_side"
		# 正中侧缘（腋下夹缝）：按高度归到胸口或腹部，不让子弹打空。
		return "chest" if y > 1.16 else "abdomen"

	if y > 0.55:
		return "thighs"
	if y > 0.28:
		if lateral < 0.09:
			return "groin"
		return "knees"
	return "knees"


func cycle_ammo() -> void:
	var index := AMMO_TYPES.find(ammo_type)
	ammo_type = AMMO_TYPES[(index + 1) % AMMO_TYPES.size()]


func ammo_label() -> String:
	return AMMO_LABELS.get(ammo_type, ammo_type)
