class_name EnemyTypes

## 兵种参数表。数值直接决定战斗手感，改这里不用碰 AI 逻辑。


static func all() -> Array[Dictionary]:
	return [_rifleman(), _rusher(), _sniper(), _heavy(), _grenadier(), _commander(), _boss()]


static func by_kind(kind: String) -> Dictionary:
	for t in all():
		if t["kind"] == kind:
			return t
	return _rifleman()


## 敌人阵亡后掉落的枪与配套弹药。按兵种给一把有代表性的枪，
## 不跟派系皮肤走：AI 枪模本身只分长短，没有真实武器 id。
const LOOT_BY_KIND := {
	"rifleman": {"weapon": "akm", "ammo": "ammo_762x39_m43"},
	"commander": {"weapon": "akm", "ammo": "ammo_762x39_m43"},
	"rusher": {"weapon": "smg", "ammo": "ammo_9mm_fmj"},
	"sniper": {"weapon": "svd", "ammo": "ammo_762x54r_7n1"},
	"heavy": {"weapon": "m249", "ammo": "ammo_556_m855"},
	"grenadier": {"weapon": "ak74", "ammo": "ammo_545_7n6"},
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
	}


static func _heavy() -> Dictionary:
	return {
		"kind": "heavy",
		"label": "重装兵",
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
	}


## Boss：单机「Boss 战」专属兵种。血量、体型、火力都压过重装兵，
## 阶段制由 EnemyAgent 按血量阈值切（见 enemy.gd 的 _on_phase_change）。
## 注意它不是普通敌人：_spawn() 会像指挥官一样只保留一个。
##
## 血量 420：旧值 300 被玩家反馈“太脆”。实测发现真正的原因不在数值而在覆盖——
## 旧护甲只护胸/背/肩/大腿，打胳膊和躯干两侧（upper_arms / left_side / right_side）
## 完全不挡弹，而这两个部位在正面对枪时占了人形目标的一大半。
## 覆盖已在 Factions.BASE_ARMOR 补全，血量同时抬到 420，保证“对枪要换弹”这条体验。
static func _boss() -> Dictionary:
	return {
		"kind": "boss",
		"label": "精英指挥官",
		"health": 420.0,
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
		# 弹链箱 100 发，但换弹慢到 4.5 秒——这就是玩家唯一的安全窗口。
		"mag_size": 100,
		"reload_time": 4.5,
		"reserve_mags": 6,
		"rig_id": "rig_heavy",
		"body_color": Color(0.10, 0.10, 0.12),
		"gear_color": Color(0.25, 0.08, 0.06),
		"body_scale": 1.4,
		"weapon_length": 0.7,
		# 专属机枪标记：EnemyAgent._build_humanoid 看到这个才走 Boss 枪模/护甲分支，
		# 玩家武器表里没有它，掉落仍走 LOOT_BY_KIND 的 m249。
		"boss_gun": true,
	}
