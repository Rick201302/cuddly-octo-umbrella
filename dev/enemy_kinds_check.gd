extends Node

## 扩展兵种自检：五个新 kind 的参数、掉落、派系编制与配色。
## 用法: gml_engine.exe --headless --path . res://dev/enemy_kinds_check.tscn
## 最后一行固定是 "KINDS: 失败=N"；N=0 时退出码 0。

const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")

## 这次扩展的五个兵种，顺序与 EnemyTypes.all() 里一致。
const NEW_KINDS: Array[String] = ["shotgunner", "scout", "sapper", "assassin", "juggernaut"]

## 每个兵种必须与 spec 一致的关键数值：字段 -> 期望值。
const EXPECTED := {
	"shotgunner": {"health": 110.0, "pellets": 8, "damage": 3.2, "fire_interval": 0.95,
		"fire_range": 16.0, "preferred_range": 5.0, "accuracy": 1.05,
		"caliber_id": "12ga", "weapon_length": 0.62, "role": "breacher"},
	"scout": {"health": 80.0, "patrol_speed": 3.4, "combat_speed": 6.4, "sight_range": 42.0,
		"fire_range": 30.0, "damage": 5.0, "fire_interval": 0.42, "caliber_id": "9mm",
		"preferred_range": 12.0, "accuracy": 1.1, "weapon_length": 0.34, "role": "scout"},
	"sapper": {"health": 95.0, "damage": 5.5, "caliber_id": "762x39", "fire_interval": 0.4,
		"fire_range": 30.0, "accuracy": 1.1, "weapon_length": 0.5, "grenades": 3,
		"role": "demolitions"},
	"assassin": {"health": 90.0, "patrol_speed": 3.6, "combat_speed": 7.0, "sight_range": 30.0,
		"fire_range": 20.0, "damage": 6.5, "fire_interval": 0.28, "caliber_id": "45",
		"preferred_range": 5.0, "accuracy": 0.9, "weapon_length": 0.30, "body_scale": 0.96,
		"role": "assassin"},
	"juggernaut": {"health": 260.0, "patrol_speed": 2.0, "combat_speed": 3.4, "sight_range": 30.0,
		"fire_range": 34.0, "damage": 7.0, "fire_interval": 0.30, "caliber_id": "762x54r",
		"preferred_range": 14.0, "accuracy": 1.15, "burst_min": 12, "burst_max": 20,
		"suppress_mult": 1.9, "weapon_length": 0.62, "body_scale": 1.08, "role": "juggernaut"},
}

## 每个派系这次新加的兵种。
const FACTION_ADDED := {
	"bandit": ["shotgunner", "scout"],
	"irregular": ["sapper", "shotgunner"],
	"taliban": ["sapper", "shotgunner"],
	"shadow_final": ["assassin", "juggernaut"],
}

var _failed := 0


func _ready() -> void:
	_check_all_list()
	_check_values()
	_check_loot()
	_check_factions()
	_check_palette()
	_check_armor()
	print("KINDS: 失败=%d" % _failed)
	get_tree().quit(0)


func _expect(label: String, ok: bool, actual: Variant = null) -> void:
	if ok:
		print("[OK] %s" % label)
	else:
		_failed += 1
		if actual == null:
			print("[FAIL] %s" % label)
		else:
			print("[FAIL] %s -> %s" % [label, str(actual)])


## 1. all() 里五个 kind 都在，by_kind 取到的就是它们自己（不是回退的步枪兵）。
func _check_all_list() -> void:
	var kinds: Array[String] = []
	for t in EnemyTypesScript.all():
		kinds.append(str(t.get("kind", "")))
	for kind in NEW_KINDS:
		_expect("all() 含 %s" % kind, kinds.has(kind), kinds)
		var t: Dictionary = EnemyTypesScript.by_kind(kind)
		_expect("by_kind(%s) 命中自己" % kind, str(t.get("kind", "")) == kind,
			str(t.get("kind", "")))
		_expect("%s 有 label/role 三件套" % kind,
			str(t.get("label", "")) != "" and str(t.get("role", "")) != ""
			and str(t.get("role_label", "")) != "" and str(t.get("role_note", "")) != "")
	# 旧兵种不能被顶掉：Boss、指挥官、卫生员仍在表里。
	for kind in ["rifleman", "medic", "boss", "commander"]:
		_expect("all() 仍含 %s" % kind, kinds.has(kind))
	_expect("兵种总数 = 13", kinds.size() == 13, kinds.size())


## 2. 关键数值与 spec 一致。
func _check_values() -> void:
	for kind in NEW_KINDS:
		var t: Dictionary = EnemyTypesScript.by_kind(kind)
		var want: Dictionary = EXPECTED[kind]
		var bad: Array[String] = []
		for field in want.keys():
			var have: Variant = t.get(field, null)
			var expect: Variant = want[field]
			var same := false
			if expect is float:
				same = have is float or have is int
				if same:
					same = absf(float(have) - float(expect)) < 0.0001
			else:
				same = str(have) == str(expect)
			if not same:
				bad.append("%s=%s(期望 %s)" % [field, str(have), str(expect)])
		_expect("%s 数值符合 spec" % kind, bad.is_empty(), ", ".join(bad))


## 3. 掉落：枪与弹药都必须是真实存在的 id（不是回退的步枪兵那套）。
func _check_loot() -> void:
	for kind in NEW_KINDS:
		var loot: Dictionary = EnemyTypesScript.loot_for_kind(kind)
		var wid := str(loot.get("weapon", ""))
		var aid := str(loot.get("ammo", ""))
		_expect("%s 掉落的枪 %s 存在" % [kind, wid], WeaponDefs.by_id(wid) != null, wid)
		_expect("%s 掉落的弹 %s 存在" % [kind, aid], Items.is_ammo(aid), aid)
		# 枪的口径必须和兵种自己的 caliber_id 一致，否则子弹表现和手上的枪对不上。
		var wdef = WeaponDefs.by_id(wid)
		var caliber := "" if wdef == null else str(wdef.get("caliber_id"))
		_expect("%s 掉落枪口径 = %s" % [kind, str(EnemyTypesScript.by_kind(kind).get("caliber_id", ""))],
			caliber == str(EnemyTypesScript.by_kind(kind).get("caliber_id", "")), caliber)
	# 枪模按 loot 出：五个 kind 解析出来的枪不能全都落到 ar15 兜底。
	for kind in NEW_KINDS:
		var wid := WorldWeapon.weapon_id_for_kind(kind)
		_expect("%s 枪模不是 ar15 兜底" % kind, wid != "ar15", wid)


## 4. 派系编制：三个常规派系各加两个兵种，暗影 · 终局加刺客与重装突击。
func _check_factions() -> void:
	for fid in FACTION_ADDED.keys():
		var roster: Array = FactionsScript.by_id(fid).get("composition", [])
		var kinds: Array[String] = []
		for k in roster:
			kinds.append(str(k))
		for kind in FACTION_ADDED[fid]:
			_expect("%s 编制含 %s" % [fid, kind], kinds.has(kind), kinds)
		if fid == "shadow_final":
			_expect("shadow_final 人数不超过 14", kinds.size() <= 14, kinds.size())
	# 重装突击兵只给暗影：其它派系一个都不能有。
	for fid in ["bandit", "irregular", "taliban", "blackfox", "boss_squad"]:
		var roster: Array = FactionsScript.by_id(fid).get("composition", [])
		_expect("%s 不含 juggernaut" % fid, not roster.has("juggernaut"), roster)
		_expect("%s 不含 assassin" % fid, not roster.has("assassin"), roster)
	# 常规派系总人数不能爆：bandit 11->13，irregular 8->10，taliban 6->8。
	_expect("bandit 编制 13 人", FactionsScript.by_id("bandit")["composition"].size() == 13,
		FactionsScript.by_id("bandit")["composition"].size())
	_expect("irregular 编制 10 人", FactionsScript.by_id("irregular")["composition"].size() == 10,
		FactionsScript.by_id("irregular")["composition"].size())
	_expect("taliban 编制 8 人", FactionsScript.by_id("taliban")["composition"].size() == 8,
		FactionsScript.by_id("taliban")["composition"].size())
	_expect("shadow_final 编制 12 人", FactionsScript.by_id("shadow_final")["composition"].size() == 12,
		FactionsScript.by_id("shadow_final")["composition"].size())
	# scaled_count 用 composition.size() 做基准，加人后不该出现 0 或负数。
	for fid in FACTION_ADDED.keys():
		var n := FactionsScript.scaled_count(fid, 115.0)
		_expect("%s scaled_count 合理" % fid, n >= 3, n)


## 5. 配色：每个派系给新兵种都补了 body/gear，且与同派系步枪兵不同色。
func _check_palette() -> void:
	for fid in FACTION_ADDED.keys():
		var palette: Dictionary = FactionsScript.by_id(fid).get("palette", {})
		var rifle: Dictionary = palette.get("rifleman", {})
		for kind in FACTION_ADDED[fid]:
			var entry: Dictionary = palette.get(kind, {})
			_expect("%s palette 有 %s" % [fid, kind], not entry.is_empty(), palette.keys())
			if entry.is_empty():
				continue
			_expect("%s/%s 有 body 与 gear" % [fid, kind],
				entry.has("body") and entry.has("gear"), entry.keys())
			if rifle.has("body") and entry.has("body"):
				_expect("%s/%s 配色不同于步枪兵" % [fid, kind],
					entry["body"] != rifle["body"], entry["body"])
			# 派系修饰器真的把配色注入到兵种字典里。
			var t: Dictionary = FactionsScript.apply_modifiers(fid, EnemyTypesScript.by_kind(kind))
			_expect("%s/%s apply_modifiers 注入配色" % [fid, kind],
				t.get("body_color", null) == entry["body"], t.get("body_color", null))


## 6. 护甲：刺客比默认甲高一档，重装突击兵是满级甲。
func _check_armor() -> void:
	var assassin: Dictionary = FactionsScript.apply_modifiers("shadow_final",
		EnemyTypesScript.by_kind("assassin"))
	_expect("刺客有护甲等级", int(assassin.get("armor_level", 0)) >= 2,
		assassin.get("armor_level", 0))
	_expect("刺客盔甲等级 1", int(assassin.get("helmet_level", 0)) >= 1,
		assassin.get("helmet_level", 0))
	var jug: Dictionary = FactionsScript.apply_modifiers("shadow_final",
		EnemyTypesScript.by_kind("juggernaut"))
	_expect("重装突击兵满级甲", int(jug.get("armor_level", 0)) == 3,
		jug.get("armor_level", 0))
	_expect("重装突击兵护甲覆盖 4 件", Array(jug.get("armor_parts", [])).size() == 4,
		jug.get("armor_parts", []))
