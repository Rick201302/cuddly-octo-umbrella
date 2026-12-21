class_name EnemyTypes

## DLC 覆盖层：兵种参数是逐字段打补丁，不是替换整份字典。
const DlcManagerScript := preload("res://scripts/game/dlc_manager.gd")

## 兵种参数表。数值直接决定战斗手感，改这里不用碰 AI 逻辑。


## 兵种 -> 兵体 GLB（头部方案）。用户决定按兵种混用，且所有角色一律遮脸：
##   普通兵 = A（默认 soldier_body.glb：分体双镜片护目镜 + 半面呼吸器）
##   重装   = B（soldier_body_heavy.glb：全切盔 + 全面罩 + 双大滤罐）
##   侦察   = C（soldier_body_scout.glb：宽护目镜 + 战术面巾）
## 三份兵体都由 tools/gen_soldier_glb.py 导出，13 骨契约与 5 个材质名不变。
## DLC 仍可用 content.models["character:<kind>"] 覆盖。
const BODY_GLB_BY_KIND := {
	"heavy": "res://assets/characters/soldier_body_heavy.glb",
	"juggernaut": "res://assets/characters/soldier_body_heavy.glb",
	"sniper": "res://assets/characters/soldier_body_scout.glb",
	"scout": "res://assets/characters/soldier_body_scout.glb",
	"assassin": "res://assets/characters/soldier_body_scout.glb",
}


## 按兵种补上兵体路径；已经带 body_glb 的（DLC 覆盖）原样返回。
static func _with_body_glb(raw: Dictionary) -> Dictionary:
	var kind := String(raw.get("kind", ""))
	if raw.has("body_glb") or not BODY_GLB_BY_KIND.has(kind):
		return raw
	var out := raw.duplicate(true)
	out["body_glb"] = BODY_GLB_BY_KIND[kind]
	return out


static func all() -> Array[Dictionary]:
	var out: Array[Dictionary] = [_rifleman(), _rusher(), _medic(), _sniper(), _heavy(), _grenadier(),
		_commander(), _shotgunner(), _scout(), _sapper(), _assassin(), _juggernaut(), _boss()]
	for raw: Dictionary in DlcManagerScript.new_enemies():
		if String(raw.get("kind", "")) == "":
			continue
		out.append(raw)
	for i in out.size():
		out[i] = _with_body_glb(out[i])
	return out


## 按兵种取参数。elite_boss 只对 kind == "boss" 生效：终局派系（shadow_final）
## 用强化版 Boss，普通 Boss 战与战役第 4 章仍是原值。
## 为什么不新增 kind：enemy.gd 的阶段机、Boss 枪模/护甲分支和召唤都按 kind == "boss" 认，
## 多一个 kind 只会得到一个"没有阶段、不会召唤"的普通敌人。
static func by_kind(kind: String, elite_boss: bool = false) -> Dictionary:
	if elite_boss and kind == "boss":
		return _dlc_apply(_with_body_glb(_boss(true)))
	for t: Dictionary in all():
		if String(t["kind"]) == kind:
			return _dlc_apply(t)
	return _dlc_apply(_with_body_glb(_rifleman()))


## DLC 对兵种的补丁：content.enemy_overrides[kind] 逐字段覆盖，
## content.models["character:<kind>"] 直接换成另一份兵体 GLB。
## 形状与 Factions.apply_modifiers() 一致：先深拷贝再写，不改源字典。
static func _dlc_apply(raw: Dictionary) -> Dictionary:
	var kind := String(raw.get("kind", ""))
	var body := DlcManagerScript.model_path("character:" + kind)
	var extra: Dictionary = DlcManagerScript.enemy_override(kind)
	if extra.is_empty() and body == "":
		return raw
	var out := raw.duplicate(true)
	out.merge(extra, true)
	if body != "":
		out["body_glb"] = body
	return out


## 敌人阵亡后掉落的枪与配套弹药。按兵种给一把有代表性的枪，
## 不跟派系皮肤走：AI 枪模本身只分长短，没有真实武器 id。
const LOOT_BY_KIND := {
	"rifleman": {"weapon": "akm", "ammo": "ammo_762x39_m43"},
	"commander": {"weapon": "akm", "ammo": "ammo_762x39_m43"},
	"rusher": {"weapon": "smg", "ammo": "ammo_9mm_fmj"},
	"medic": {"weapon": "smg", "ammo": "ammo_9mm_fmj"},
	"sniper": {"weapon": "svd", "ammo": "ammo_762x54r_7n1"},
	"heavy": {"weapon": "m249", "ammo": "ammo_556_m855"},
	"grenadier": {"weapon": "ak74", "ammo": "ammo_545_7n6"},
	# 扩展兵种：霰弹兵掉 SPAS-12，侦察兵掉 MP5，爆破手掉 AKM（与它的 762x39 口径一致）。
	"shotgunner": {"weapon": "spas12", "ammo": "ammo_12ga_buck"},
	"scout": {"weapon": "smg", "ammo": "ammo_9mm_fmj"},
	"sapper": {"weapon": "akm", "ammo": "ammo_762x39_m43"},
	# 暗影专属：刺客掉 UMP45，重装突击掉 SVD（7.62x54R 与它的口径一致）。
	"assassin": {"weapon": "ump45", "ammo": "ammo_45_fmj"},
	"juggernaut": {"weapon": "svd", "ammo": "ammo_762x54r_7n1"},
	# Boss 配弹链：掉下来的是 M249 + 一箱 5.56，打赢能直接补给。
	"boss": {"weapon": "m249", "ammo": "ammo_556_m855"},
}


static func loot_for_kind(kind: String) -> Dictionary:
	return LOOT_BY_KIND.get(kind, LOOT_BY_KIND["rifleman"])


static func _rifleman() -> Dictionary:
	return {
		"kind": "rifleman",
		"label": "步枪兵",
		"health": 100.0,
		"patrol_speed": 2.4,
		"combat_speed": 4.4,
		"sight_range": 34.0,
		"fire_range": 38.0,
		# 距离伤害衰减用的口径（见 ballistics.gd）；伤害基准仍是下面的 damage。
		"caliber_id": "762x39",
		"damage": 6.0,
		"fire_interval": 0.32,
		"reaction_time": 0.28,
		"preferred_range": 18.0,
		"pellets": 1,
		"grenades": 0,
		# 弹药：弹匣容量、换弹秒数、备用弹匣、胸挂 id。
		"mag_size": 30,
		"reload_time": 2.4,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		"body_color": Color(0.28, 0.30, 0.26),
		"gear_color": Color(0.17, 0.18, 0.16),
		"body_scale": 1.0,
		"weapon_length": 0.55,
		"role": "assault", "role_label": "突击兵",
		"role_note": "标准火力，跟队推进",
		"accuracy": 1.0,
	}


static func _rusher() -> Dictionary:
	return {
		"kind": "rusher",
		"label": "冲锋兵",
		"health": 80.0,
		"patrol_speed": 3.2,
		"combat_speed": 6.2,
		"sight_range": 28.0,
		"fire_range": 22.0,
		# 距离伤害衰减用的口径（见 ballistics.gd）；伤害基准仍是下面的 damage。
		"caliber_id": "9mm",
		"damage": 5.0,
		"fire_interval": 0.55,
		"reaction_time": 0.18,
		"preferred_range": 6.0,
		"pellets": 1,
		"grenades": 0,
		"mag_size": 30,
		"reload_time": 2.4,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		"body_color": Color(0.46, 0.22, 0.16),
		"gear_color": Color(0.25, 0.14, 0.11),
		"body_scale": 0.94,
		"weapon_length": 0.34,
		"role": "breacher", "role_label": "突破兵",
		"role_note": "贴脸冲锋，先把门踹开",
		"accuracy": 1.15,
	}


## 医疗兵：小队里的卫生员。血量、射程、射速都比步枪兵弱一档，价值全在救人。
## "medic": true 是给 AI 与自检看的兵种标记，敌人逻辑也接受 kind == "medic"。
static func _medic() -> Dictionary:
	return {
		"kind": "medic",
		"label": "医疗兵",
		"health": 90.0,
		"patrol_speed": 2.6,
		"combat_speed": 4.6,
		"sight_range": 30.0,
		"fire_range": 32.0,
		# 距离伤害衰减用的口径（见 ballistics.gd）；伤害基准仍是下面的 damage。
		"caliber_id": "9mm",
		"damage": 5.0,
		"fire_interval": 0.5,
		"reaction_time": 0.32,
		"preferred_range": 14.0,
		"pellets": 1,
		"grenades": 0,
		"mag_size": 30,
		"reload_time": 2.4,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		# 偏冷白的制服 + 深灰装备：混在土黄/深绿的队伍里，加上背上的红十字很好认。
		"body_color": Color(0.60, 0.63, 0.61),
		"gear_color": Color(0.36, 0.38, 0.37),
		"body_scale": 1.0,
		# 冲锋枪：比步枪短一截，模型据此选短枪管。
		"weapon_length": 0.34,
		"medic": true,
		"role": "corpsman", "role_label": "卫生员",
		"role_note": "8 米内救治伤员，不跟着冲",
		"accuracy": 1.1,
	}


static func _sniper() -> Dictionary:
	return {
		"kind": "sniper",
		"label": "狙击手",
		"health": 70.0,
		"patrol_speed": 1.8,
		"combat_speed": 3.0,
		"sight_range": 58.0,
		"fire_range": 62.0,
		# 距离伤害衰减用的口径（见 ballistics.gd）；伤害基准仍是下面的 damage。
		"caliber_id": "762x54r",
		"damage": 42.0,
		"fire_interval": 1.9,
		"reaction_time": 0.5,
		"preferred_range": 38.0,
		"pellets": 1,
		"grenades": 0,
		# 狙击枪 5 发弹匣，换弹 3 秒；4 个备用弹匣打完就得靠六成装填过日子。
		"mag_size": 5,
		"reload_time": 3.0,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		"body_color": Color(0.24, 0.27, 0.32),
		"gear_color": Color(0.15, 0.17, 0.2),
		"body_scale": 0.97,
		"weapon_length": 0.85,
		"role": "marksman", "role_label": "精确射手",
		"role_note": "站定瞄准越久越准，一枪换一个位置",
		"accuracy": 0.55,
		"aim_time": 1.0, "aim_bonus": 0.45,
	}


static func _heavy() -> Dictionary:
	return {
		"kind": "heavy",
		"label": "机枪手",
		"health": 220.0,
		"patrol_speed": 1.9,
		"combat_speed": 2.9,
		"sight_range": 30.0,
		"fire_range": 30.0,
		# 距离伤害衰减用的口径（见 ballistics.gd）；伤害基准仍是下面的 damage。
		"caliber_id": "556",
		"damage": 9.0,
		"fire_interval": 0.24,
		"reaction_time": 0.35,
		"preferred_range": 12.0,
		"pellets": 1,
		"grenades": 0,
		# 弹链箱 100 发，换弹 5 秒，重型胸挂带 6 个备用箱。
		"mag_size": 100,
		"reload_time": 5.0,
		"reserve_mags": 6,
		"rig_id": "rig_heavy",
		"body_color": Color(0.18, 0.19, 0.2),
		"gear_color": Color(0.1, 0.1, 0.11),
		"body_scale": 1.18,
		"weapon_length": 0.6,
		"role": "machine_gunner", "role_label": "机枪手",
		"role_note": "长点射压制，弹链箱管够",
		"accuracy": 1.25,
		"burst_min": 10, "burst_max": 16, "suppress_mult": 1.7,
	}


static func _grenadier() -> Dictionary:
	return {
		"kind": "grenadier",
		"label": "掷弹兵",
		"health": 90.0,
		"patrol_speed": 2.6,
		"combat_speed": 3.8,
		"sight_range": 32.0,
		"fire_range": 34.0,
		# 距离伤害衰减用的口径（见 ballistics.gd）；伤害基准仍是下面的 damage。
		"caliber_id": "545",
		"damage": 5.0,
		"fire_interval": 0.4,
		"reaction_time": 0.32,
		"preferred_range": 20.0,
		"pellets": 1,
		"grenades": 3,
		"mag_size": 30,
		"reload_time": 2.4,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		"body_color": Color(0.38, 0.33, 0.2),
		"gear_color": Color(0.24, 0.21, 0.13),
		"body_scale": 1.0,
		"weapon_length": 0.5,
		"role": "grenadier", "role_label": "掷弹兵",
		"role_note": "破片和烟雾逼位",
		"accuracy": 1.05,
	}


static func _commander() -> Dictionary:
	return {
		"kind": "commander",
		"label": "指挥官",
		"health": 160.0,
		"patrol_speed": 2.2,
		"combat_speed": 3.6,
		"sight_range": 40.0,
		"fire_range": 40.0,
		# 距离伤害衰减用的口径（见 ballistics.gd）；伤害基准仍是下面的 damage。
		"caliber_id": "762x39",
		"damage": 7.0,
		"fire_interval": 0.3,
		"reaction_time": 0.25,
		"preferred_range": 22.0,
		"pellets": 1,
		"grenades": 1,
		"mag_size": 30,
		"reload_time": 2.4,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		"body_color": Color(0.42, 0.12, 0.12),
		"gear_color": Color(0.24, 0.08, 0.08),
		"body_scale": 1.05,
		"weapon_length": 0.55,
		"role": "leader", "role_label": "指挥官",
		"role_note": "组织突入、压制与围房",
		"accuracy": 0.95,
	}


## 霰弹兵：近距离主力。八颗弹丸一次泼出去，单颗伤害低但贴脸必中两发以上，
## 一枪能把走廊清空——代价是 16 米外几乎打不中，必须靠队友的火力把他送进门。
static func _shotgunner() -> Dictionary:
	return {
		"kind": "shotgunner",
		"label": "霰弹兵",
		"health": 110.0,
		"patrol_speed": 2.6,
		"combat_speed": 4.2,
		"sight_range": 26.0,
		"fire_range": 16.0,
		"caliber_id": "12ga",
		"damage": 3.2,
		"fire_interval": 0.95,
		"reaction_time": 0.26,
		"preferred_range": 5.0,
		"pellets": 8,
		"grenades": 0,
		"mag_size": 8,
		"reload_time": 2.6,
		"reserve_mags": 5,
		"rig_id": "rig_light",
		"body_color": Color(0.40, 0.28, 0.18),
		"gear_color": Color(0.22, 0.16, 0.10),
		"body_scale": 1.0,
		"weapon_length": 0.62,
		"role": "breacher", "role_label": "霰弹兵",
		"role_note": "贴门一枪，走廊清空",
		"accuracy": 1.05,
	}


## 侦察兵：跑得最快、血最薄、看得最远。优先被派去包抄，
## 用 6.4 的冲刺速度绕过正面枪线，从侧面 12 米内开火。
static func _scout() -> Dictionary:
	return {
		"kind": "scout",
		"label": "侦察兵",
		"health": 80.0,
		"patrol_speed": 3.4,
		"combat_speed": 6.4,
		"sight_range": 42.0,
		"fire_range": 30.0,
		"caliber_id": "9mm",
		"damage": 5.0,
		"fire_interval": 0.42,
		"reaction_time": 0.2,
		"preferred_range": 12.0,
		"pellets": 1,
		"grenades": 0,
		"mag_size": 30,
		"reload_time": 2.4,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		"body_color": Color(0.32, 0.33, 0.26),
		"gear_color": Color(0.20, 0.21, 0.16),
		"body_scale": 0.98,
		"weapon_length": 0.34,
		"role": "scout", "role_label": "侦察兵",
		"role_note": "先摸到侧翼，报点后绕后",
		"accuracy": 1.1,
	}


## 爆破手：掷弹兵的火力加强版。破片配额 3 颗、投掷更频繁，
## 专门处理躲在掩体后面不出来的目标。
static func _sapper() -> Dictionary:
	return {
		"kind": "sapper",
		"label": "爆破手",
		"health": 95.0,
		"patrol_speed": 2.6,
		"combat_speed": 3.8,
		"sight_range": 32.0,
		"fire_range": 30.0,
		"caliber_id": "762x39",
		"damage": 5.5,
		"fire_interval": 0.4,
		"reaction_time": 0.3,
		"preferred_range": 16.0,
		"pellets": 1,
		"grenades": 3,
		"mag_size": 30,
		"reload_time": 2.4,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		"body_color": Color(0.33, 0.30, 0.22),
		"gear_color": Color(0.20, 0.18, 0.13),
		"body_scale": 1.0,
		"weapon_length": 0.5,
		"role": "demolitions", "role_label": "爆破手",
		"role_note": "破片开路，专炸掩体后面",
		"accuracy": 1.1,
	}


## 刺客（仅暗影 · 终局）：高速近身、消音、血量薄但护甲略高。
## 20 米射程 + 7.0 冲刺速度，职责是贴到背后补枪。
static func _assassin() -> Dictionary:
	return {
		"kind": "assassin",
		"label": "刺客",
		"health": 90.0,
		"patrol_speed": 3.6,
		"combat_speed": 7.0,
		"sight_range": 30.0,
		"fire_range": 20.0,
		"caliber_id": "45",
		"damage": 6.5,
		"fire_interval": 0.28,
		"reaction_time": 0.16,
		"preferred_range": 5.0,
		"pellets": 1,
		"grenades": 0,
		"mag_size": 25,
		"reload_time": 2.2,
		"reserve_mags": 4,
		"rig_id": "rig_light",
		"body_color": Color(0.08, 0.08, 0.09),
		"gear_color": Color(0.04, 0.04, 0.045),
		"body_scale": 0.96,
		"weapon_length": 0.30,
		"role": "assassin", "role_label": "刺客",
		"role_note": "贴到背后，一枪一个",
		"accuracy": 0.9,
	}


## 重装突击兵（仅暗影 · 终局）：260 血 + 高护甲，用 12~20 发长点射
## 顶着弹雨走直线。它的作用不是打死人，是把玩家的注意力钉在正面。
static func _juggernaut() -> Dictionary:
	return {
		"kind": "juggernaut",
		"label": "重装突击兵",
		"health": 260.0,
		"patrol_speed": 2.0,
		"combat_speed": 3.4,
		"sight_range": 30.0,
		"fire_range": 34.0,
		"caliber_id": "762x54r",
		"damage": 7.0,
		"fire_interval": 0.30,
		"reaction_time": 0.3,
		"preferred_range": 14.0,
		"pellets": 1,
		"grenades": 0,
		"mag_size": 20,
		"reload_time": 4.2,
		"reserve_mags": 5,
		"rig_id": "rig_heavy",
		"body_color": Color(0.22, 0.23, 0.25),
		"gear_color": Color(0.13, 0.135, 0.145),
		"body_scale": 1.08,
		"weapon_length": 0.62,
		"role": "juggernaut", "role_label": "重装突击",
		"role_note": "顶着弹雨走进来",
		"accuracy": 1.15,
		"burst_min": 12, "burst_max": 20, "suppress_mult": 1.9,
	}


## Boss：单机「Boss 战」专属兵种。血量、体型、火力都压过重装兵，
## 阶段制由 EnemyAgent 按血量阈值切（见 enemy.gd 的 _on_phase_change）。
## 注意它不是普通敌人：_spawn() 会像指挥官一样只保留一个。
##
## 血量 420：旧值 300 被玩家反馈“太脆”。实测发现真正的原因不在数值而在覆盖——
## 旧护甲只护胸/背/肩/大腿，打胳膊和躯干两侧（upper_arms / left_side / right_side）
## 完全不挡弹，而这两个部位在正面对枪时占了人形目标的一大半。
## 覆盖已在 Factions.BASE_ARMOR 补全，血量同时抬到 420，保证“对枪要换弹”这条体验。
##
## elite 只由 shadow_final（生涯第 60 张合同 / 终局 Boss 战）传入：血量 420 → 520、
## 弹链 100 → 120、备用弹链 6 → 7，也就是"一条弹链更长、换弹后的空档更少"。
## 单发伤害 14、射速 0.16、换弹 4.5 秒都不动——终局战的压迫感来自护甲、人数和耐久，
## 不是"一枪秒人"；玩家靠找掩体、卡换弹窗口就能打赢。
static func _boss(elite: bool = false) -> Dictionary:
	var hp := 520.0 if elite else 420.0
	var mag := 120 if elite else 100
	var reserve := 7 if elite else 6
	return {
		"kind": "boss",
		"label": "终局指挥官" if elite else "精英指挥官",
		"health": hp,
		"patrol_speed": 2.8,
		"combat_speed": 4.8,
		"sight_range": 60.0,
		"fire_range": 80.0,
		# 距离伤害衰减用的口径（见 ballistics.gd）；伤害基准仍是下面的 damage。
		"caliber_id": "127x99",
		# 专属 12.7mm 级重机枪：单发 14、射速 0.16s/发（约 87.5 发/分钟，88 伤害/秒），
		# 慢射速大单发——打头一枪掉血肉眼可见，但比旧参数更容易被闪避。
		"damage": 14.0,
		"fire_interval": 0.16,
		"reaction_time": 0.18,
		"preferred_range": 30.0,
		"pellets": 1,
		"grenades": 2,
		# 弹链箱 100 发（终局 120 发），但换弹慢到 4.5 秒——这就是玩家唯一的安全窗口。
		"mag_size": mag,
		"reload_time": 4.5,
		"reserve_mags": reserve,
		"rig_id": "rig_heavy",
		"body_color": Color(0.10, 0.10, 0.12),
		"gear_color": Color(0.25, 0.08, 0.06),
		"body_scale": 1.4,
		"weapon_length": 0.7,
		"role": "boss", "role_label": "指挥官",
		"role_note": "半血召唤、残血狂暴",
		"accuracy": 0.9,
		# 专属机枪标记：EnemyAgent._build_humanoid 看到这个才走 Boss 枪模/护甲分支，
		# 玩家武器表里没有它，掉落仍走 LOOT_BY_KIND 的 m249。
		"boss_gun": true,
		# 终局 Boss（生涯第 60 章 / shadow_final）走专属 boss_body_elite.glb 与独立手臂网格。
		"elite_boss": elite,
	}
