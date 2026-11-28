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
	"ammo_12ga_buck", "ammo_12ga_slug", "ammo_12ga_bird",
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
# 所有已装插板共用同一材质与等级，避免每块板单独配置太复杂。
var carrier_id := "carrier_none"
var plate_material := "ceramic"
var plate_level := 3
var plate_parts: Array[String] = []
## 插板耐久：键是精确部位（chest/back/...），值 0~100。
## 100~1 防护相同，归零后该部位不再参与 covers/level_for。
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
const TORSO_PLATE_PARTS := ["chest", "back", "left_side", "right_side", "shoulders", "groin"]
const ARM_PLATE_PARTS := ["upper_arms"]
const LEG_PLATE_PARTS := ["thighs", "knees"]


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
	# 精确部位（chest/back/thighs...）走原来的逐项判断。
	if not plate_parts.is_empty():
		return part in plate_parts and plate_hp(part) > 0.0
	# 敌人 / 旧存档：armor_level 表示护甲强度，armor_parts 表示覆盖部位。
	if armor_level <= 0:
		return false
	return part in armor_parts


## 任一指定插板部位是否被覆盖。新系统看 plate_parts，旧存档退回 armor_parts。
func _plate_covers_any(parts: Array) -> bool:
	if not plate_parts.is_empty():
		for p in parts:
			if p in plate_parts and plate_hp(String(p)) > 0.0:
				return true
		return false
	if armor_level <= 0:
		return false
	for p in parts:
		if p in armor_parts:
			return true
	return false


## 粗部位 head 是否被头盔覆盖：头盔任意一个部件都算护住头。
func _helmet_any_part() -> bool:
	if helmet_id != "helmet_none":
		var helmet := Items.helmet_def(helmet_id)
		if not helmet.is_empty():
			return not (helmet.get("parts", []) as Array).is_empty()
	return helmet_level > 0 and not helmet_parts.is_empty()


## 单块插板耐久。没有记录的按满耐久处理（旧存档/刚装上的板）。
func plate_hp(part: String) -> float:
	return clampf(float(plate_durability.get(part, 100.0)), 0.0, 100.0)


func plate_broken(part: String) -> bool:
	return part in plate_parts and plate_hp(part) <= 0.0


## 把粗部位或精确部位解析成一块还有耐久的插板部位。
func plate_part_for_hit(part: String) -> String:
	if part in plate_parts and plate_hp(part) > 0.0:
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
		if p in plate_parts and plate_hp(String(p)) > 0.0:
			return String(p)
	return ""


## 挡下一发后扣耐久；面罩记一次裂痕。插板归零只影响该部位。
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
	var loss := maxf(8.0, minf(35.0, amount * 0.35))
	plate_durability[plate_part] = maxf(0.0, plate_hp(plate_part) - loss)
	if plate_hp(plate_part) <= 0.0:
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
	for part in plate_parts:
		plate_durability[part] = 100.0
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
		if part in plate_parts and plate_hp(part) > 0.0:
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


## 负重基准：武器、衣物和随身工具约 4 kg，超出部分才开始拖慢移动。
## 头盔、胸挂、防弹衣和每一块插板都计入总重，所以多带一块板就实打实变慢。
const BASE_KIT_WEIGHT := 4.0
const SPEED_PENALTY_PER_KG := 0.014
const STAMINA_REGEN_PENALTY_PER_KG := 0.015
const MIN_EQUIP_SPEED := 0.62
const MIN_STAMINA_REGEN := 0.5


## 身上装备的总重量（kg）：防弹衣 + 插板 + 头盔 + 胸挂。
func total_weight() -> float:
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
	return weight


## 负重带来的移动速度倍率（1.0 = 无惩罚）。
## player.gd 已经把它乘到 WALK/SPRINT/CROUCH 速度上，插板数量直接改变它。
func armor_penalty() -> float:
	var extra := maxf(0.0, total_weight() - BASE_KIT_WEIGHT)
	return clampf(1.0 - extra * SPEED_PENALTY_PER_KG, MIN_EQUIP_SPEED, 1.0)


## 负重带来的体力回复倍率。player.gd 在 _update_stamina() 里乘上它。
func stamina_regen_mult() -> float:
	var extra := maxf(0.0, total_weight() - BASE_KIT_WEIGHT)
	return clampf(1.0 - extra * STAMINA_REGEN_PENALTY_PER_KG, MIN_STAMINA_REGEN, 1.0)


# ================================================================ 护甲配置接口

## 从胸挂读取可携带的弹匣数。
func max_magazines() -> int:
	return Items.rig_max_magazines(rig_id)


## 当前载体允许安装插板的部位。
func plate_slots() -> Array[String]:
	var out: Array[String] = []
	var carrier := Items.armor_carrier(carrier_id)
	var raw_parts: Variant = carrier.get("parts", [])
	if typeof(raw_parts) != TYPE_ARRAY:
		return out
	for raw_part in raw_parts:
		out.append(String(raw_part))
	return out


## 当前载体最多能装几块插板。
func max_plates() -> int:
	return int(Items.armor_carrier(carrier_id).get("max_plates", 0))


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


## 设置插板材质（所有已装插板共用）。
func set_plate_material(id: String) -> void:
	if Items.plate_material(id).is_empty():
		return
	plate_material = id
	refresh_legacy_mirrors()


## 设置插板等级（1-4，所有已装插板共用）。
func set_plate_level(level: int) -> void:
	if Items.plate_level(clampi(level, 1, 4)).is_empty():
		return
	plate_level = clampi(level, 1, 4)
	refresh_legacy_mirrors()


## 一次写入整组插板部位。超出载体槽位/数量的部分会被 sanitize 裁掉。
func set_plate_parts(parts: Array[String]) -> void:
	plate_parts.clear()
	for part in parts:
		plate_parts.append(part)
	refresh_legacy_mirrors()


## 装上/卸下一块部位插板。不在载体可选部位或已满时忽略。
func toggle_plate_part(part: String) -> void:
	if part in plate_parts:
		plate_parts.erase(part)
	elif part in plate_slots() and plate_parts.size() < max_plates():
		plate_parts.append(part)
	refresh_legacy_mirrors()


## 按载体部位顺序装满足量的插板（暂停菜单快速切换载体时用）。
func fill_plates() -> void:
	plate_parts.clear()
	for part in plate_slots():
		if plate_parts.size() >= max_plates():
			break
		plate_parts.append(part)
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


## 校验字段并裁剪 plate_parts：只能是载体部位、数量不超过 max_plates、无重复。
func sanitize() -> void:
	if Items.armor_carrier(carrier_id).is_empty():
		carrier_id = "carrier_none"
	# 直接写 plate_parts、没设载体时按部位反推载体，避免静默丢配置。
	if carrier_id == "carrier_none" and not plate_parts.is_empty():
		carrier_id = Items.carrier_for_parts(plate_parts)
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
	var kept: Array[String] = []
	for part in plate_parts:
		if not part in slots or part in kept:
			continue
		if kept.size() >= max_plates():
			break
		kept.append(part)
	plate_parts.clear()
	for part in kept:
		plate_parts.append(part)
	if max_plates() <= 0:
		plate_parts.clear()
	# 耐久只保留仍在身上的板；新板默认满耐久，旧记录 clamp 到 0~100。
	var clean_durability: Dictionary = {}
	for part in plate_parts:
		clean_durability[part] = clampf(float(plate_durability.get(part, 100.0)), 0.0, 100.0)
	plate_durability = clean_durability


## 把新字段同步到旧字段（plate_id / armor_level / armor_parts / helmet_*）。
## 敌人不用新字段，所以永远不会走到这里，旧路径保持原样。
## 注意：helmet_id 为 none 时不覆盖旧 helmet_level，方便旧部署台/旧存档过渡。
func refresh_legacy_mirrors() -> void:
	sanitize()
	armor_parts.clear()
	for part in plate_parts:
		# 碎板不再显示在护甲模型/旧镜像里；耐久 1 仍然算有效。
		if plate_hp(part) > 0.0:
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
		if forward > 0.1:
			return "chest"
		if forward < -0.1:
			return "back"
		# 躯干两侧：给突击/重型载体的侧板一个可命中的部位。
		if lateral > 0.10:
			if signed_x < 0.0:
				return "left_side"
			return "right_side"
		return "shoulders"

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


func toggle_armor_part(part: String) -> void:
	if part in armor_parts:
		armor_parts.erase(part)
	else:
		armor_parts.append(part)


func toggle_helmet_part(part: String) -> void:
	if part in helmet_parts:
		helmet_parts.erase(part)
	else:
		helmet_parts.append(part)
