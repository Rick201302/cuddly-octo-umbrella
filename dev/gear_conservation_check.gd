extends Node
## 装具守恒自检：配置/替换/卸下防具不改写 owned_gear；买断→保存→读回保留已购份数（含开局三件套额外件）；
## 存档往返保住佩戴配置；生涯失败只按设计丢掉应掉的实物，可逆配装不吞库存。
## 运行：godot --headless --path . res://dev/gear_conservation_check.tscn

const BACKUP_FILES := ["user://armory_3.cfg", "user://save_3.json"]
const TEST_SLOT := 3
const GEAR_NODES := [
	"gear_carrier_assault", "gear_carrier_heavy",
	"gear_plate_composite", "gear_plate_steel", "gear_plate_pe", "gear_plate_ceramic",
	"gear_helmet_t1", "gear_helmet_t2", "gear_helmet_t3", "gear_helmet_t4",
	"gear_mask_maska", "gear_mask_rys", "gear_mask_altyn",
	"gear_headset_gssh", "gear_headset_comtac", "gear_headset_sordin", "gear_headset_amp",
	"gear_rig_light", "gear_rig_assault", "gear_rig_heavy",
]

var _passed := 0
var _failed := 0
var _fail_msgs: Array[String] = []
var _backups: Dictionary = {}
var _state_snap: Dictionary = {}
var _slot_before := 1


func _expect(label: String, ok: bool, actual: Variant = "") -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		var msg := "%s（实际：%s）" % [label, str(actual)]
		_fail_msgs.append(msg)
		print("GEARCONS FAIL: " + msg)
	print("GEARCONS %s %s" % ["OK" if ok else "FAIL", label])


func _backup_file(path: String) -> Dictionary:
	var exists := FileAccess.file_exists(path)
	var bytes := PackedByteArray()
	if exists:
		var f := FileAccess.open(path, FileAccess.READ)
		if f != null:
			bytes = f.get_buffer(f.get_length())
			f.close()
	return {"exists": exists, "bytes": bytes}


func _restore_file(path: String, bak: Dictionary) -> void:
	var full := ProjectSettings.globalize_path(path)
	if bool(bak.get("exists", false)):
		var f := FileAccess.open(path, FileAccess.WRITE)
		if f != null:
			f.store_buffer(bak.get("bytes", PackedByteArray()) as PackedByteArray)
			f.close()
	elif FileAccess.file_exists(path):
		DirAccess.remove_absolute(full)


func _snap_state() -> Dictionary:
	var lo := GameState.player_loadout
	var p = GameState.profile
	return {
		"owned_gear": GameState.owned_gear.duplicate(),
		"owned_weapons": GameState.owned_weapons.duplicate(),
		"credits": int(GameState.credits),
		"infinite_funds": bool(GameState.infinite_funds),
		"skip_save_load": bool(GameState.skip_save_load),
		"unlock_all": bool(GameState.unlock_all),
		"training_range": bool(GameState.training_range),
		"campaign_run": bool(GameState.campaign.run_active),
		"unlocked": p.unlocked.duplicate(),
		"carrier_id": String(lo.carrier_id),
		"plate_material": String(lo.plate_material),
		"plate_level": int(lo.plate_level),
		"plate_parts": lo.plate_parts.duplicate(),
		"plate_durability": lo.plate_durability.duplicate(true),
		"helmet_id": String(lo.helmet_id),
		"helmet_level": int(lo.helmet_level),
		"helmet_parts": lo.helmet_parts.duplicate(),
		"mask_id": String(lo.mask_id),
		"mask_hits": int(lo.mask_hits),
		"headset_id": String(lo.headset_id),
		"rig_id": String(lo.rig_id),
		"armor_level": int(lo.armor_level),
		"plate_id": String(lo.plate_id),
		"armor_parts": lo.armor_parts.duplicate(),
	}


func _restore_state(s: Dictionary) -> void:
	var lo := GameState.player_loadout
	var p = GameState.profile
	GameState.owned_gear.assign(s["owned_gear"] as Array)
	GameState.owned_weapons.assign(s["owned_weapons"] as Array)
	GameState.credits = int(s["credits"])
	GameState.infinite_funds = bool(s["infinite_funds"])
	GameState.unlock_all = bool(s["unlock_all"])
	GameState.training_range = bool(s["training_range"])
	GameState.campaign.run_active = bool(s["campaign_run"])
	p.unlocked.assign(s["unlocked"] as Array)
	lo.carrier_id = String(s["carrier_id"])
	lo.plate_material = String(s["plate_material"])
	lo.plate_level = int(s["plate_level"])
	lo.plate_parts.assign(s["plate_parts"] as Array)
	lo.plate_durability = (s["plate_durability"] as Dictionary).duplicate(true)
	lo.helmet_id = String(s["helmet_id"])
	lo.helmet_level = int(s["helmet_level"])
	lo.helmet_parts.assign(s["helmet_parts"] as Array)
	lo.mask_id = String(s["mask_id"])
	lo.mask_hits = int(s["mask_hits"])
	lo.headset_id = String(s["headset_id"])
	lo.rig_id = String(s["rig_id"])
	lo.armor_level = int(s["armor_level"])
	lo.plate_id = String(s["plate_id"])
	lo.armor_parts.assign(s["armor_parts"] as Array)
	GameState.skip_save_load = bool(s["skip_save_load"])


func _unlock_gear_nodes() -> void:
	for node_id: String in GEAR_NODES:
		if not GameState.profile.unlocked.has(node_id):
			GameState.profile.unlocked.append(node_id)


func _count_id(arr: Array[String], id: String) -> int:
	var n := 0
	for raw in arr:
		if String(raw) == id:
			n += 1
	return n


func _same_multiset(a: Array[String], b: Array[String]) -> bool:
	if a.size() != b.size():
		return false
	var ca := a.duplicate()
	var cb := b.duplicate()
	ca.sort()
	cb.sort()
	return ca == cb


func _stash_gear_count(ds: CanvasLayer, gid: String) -> int:
	var n := 0
	for raw in ds.call("_stash_stock"):
		var e: Dictionary = raw
		if String(e.get("kind", "")) == "gear" and String(e.get("id", "")) == gid:
			n += int(e.get("count", 0))
	return n


func _reset_owned(ids: Array[String]) -> void:
	GameState.owned_gear.clear()
	for id in ids:
		GameState.owned_gear.append(id)


func _ready() -> void:
	_slot_before = ProgressStore.slot
	GameState.skip_save_load = true
	for p in BACKUP_FILES:
		_backups[p] = _backup_file(String(p))
	_state_snap = _snap_state()
	await get_tree().process_frame
	_check_legacy_starter_migration()
	_check_starter_dup_armory_roundtrip()
	_check_save_roundtrip_worn_gear()
	_check_sanitize_keeps_valid_config()
	_check_plate_copies_probe()
	_check_starter_extra_death_loss()
	_check_menu_equip_swap_conservation()
	_check_career_loss_is_intentional()
	_restore_state(_state_snap)
	GameState.skip_save_load = true
	ProgressStore.set_slot(_slot_before)
	for p in BACKUP_FILES:
		_restore_file(String(p), _backups[p] as Dictionary)
	print("GEARCONS: 断言 %d 个，通过 %d 个，失败 %d 个" % [_passed + _failed, _passed, _failed])
	if _failed == 0:
		print("GEARCONS: ALL PASS")
	else:
		for msg in _fail_msgs:
			print("GEARCONS FAILED: " + msg)
	get_tree().quit(1 if _failed > 0 else 0)


## 1) 买断开局三件套的额外实物（carrier_light / helmet_steel / plate_composite_1）及普通装具，
## 保存后再 _load_armory 必须按份数原样读回，不能把已付费的额外件过滤掉。
func _check_starter_dup_armory_roundtrip() -> void:
	ProgressStore.set_slot(TEST_SLOT)
	GameState.skip_save_load = false
	GameState.infinite_funds = false
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.profile.unlocked.clear()
	_unlock_gear_nodes()
	GameState.credits = 500000
	_reset_owned([] as Array[String])
	GameState.owned_weapons.clear()
	_expect("开局额外件：购买第 1 件 carrier_light", GameState.buy_gear("carrier_light"), str(GameState.owned_gear))
	_expect("开局额外件：购买第 2 件 carrier_light", GameState.buy_gear("carrier_light"), str(GameState.owned_gear))
	_expect("开局额外件：购买 helmet_steel", GameState.buy_gear("helmet_steel"), str(GameState.owned_gear))
	_expect("开局额外件：购买 plate_composite_1", GameState.buy_gear("plate_composite_1"), str(GameState.owned_gear))
	_expect("普通装具：购买 mask_maska", GameState.buy_gear("mask_maska"), str(GameState.owned_gear))
	_expect("普通装具：再买一件 mask_maska", GameState.buy_gear("mask_maska"), str(GameState.owned_gear))
	_expect("开局武器额外件：购买 2 把 ar15", GameState.buy_weapon("ar15") and GameState.buy_weapon("ar15"), str(GameState.owned_weapons))
	_expect("开局武器额外件：购买 1 把 pistol", GameState.buy_weapon("pistol"), str(GameState.owned_weapons))
	var before := GameState.owned_gear.duplicate()
	var before_weapons := GameState.owned_weapons.duplicate()
	var copies_carrier := GameState.gear_copies("carrier_light")
	var copies_helmet := GameState.gear_copies("helmet_steel")
	var copies_plate := GameState.gear_copies("plate_composite_1")
	var copies_mask := GameState.gear_copies("mask_maska")
	_expect("读档前份数：carrier_light=3 / helmet_steel=2 / plate_composite_1=2 / mask_maska=2",
		copies_carrier == 3 and copies_helmet == 2 and copies_plate == 2 and copies_mask == 2,
		"%d/%d/%d/%d" % [copies_carrier, copies_helmet, copies_plate, copies_mask])
	GameState._save_armory()
	GameState._load_armory()
	_expect("保存再读回：owned_gear 完整保留全部额外件与重复份",
		_same_multiset(GameState.owned_gear, before),
		"before=%s after=%s" % [str(before), str(GameState.owned_gear)])
	_expect("保存再读回：份数不缩水（3/2/2/2）",
		GameState.gear_copies("carrier_light") == 3
		and GameState.gear_copies("helmet_steel") == 2
		and GameState.gear_copies("plate_composite_1") == 2
		and GameState.gear_copies("mask_maska") == 2,
		"%d/%d/%d/%d" % [GameState.gear_copies("carrier_light"), GameState.gear_copies("helmet_steel"),
			GameState.gear_copies("plate_composite_1"), GameState.gear_copies("mask_maska")])
	_expect("保存再读回：开局武器额外份同样保留（ar15=3 / pistol=2）",
		_same_multiset(GameState.owned_weapons, before_weapons)
		and GameState.weapon_copies("ar15") == 3 and GameState.weapon_copies("pistol") == 2,
		"before=%s after=%s copies=%d/%d" % [str(before_weapons), str(GameState.owned_weapons),
			GameState.weapon_copies("ar15"), GameState.weapon_copies("pistol")])
	GameState.skip_save_load = true


## 1) 旧档迁移：无 v2 标记的 armory 里，旧版自动写入的 starter 条目不复活成第二份；
## 非 starter 重复实物照常保留；下一次写出即带 v2 标记。
func _check_legacy_starter_migration() -> void:
	ProgressStore.set_slot(TEST_SLOT)
	GameState.skip_save_load = false
	GameState.infinite_funds = false
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	var cfg := ConfigFile.new()
	cfg.set_value("armory", "weapons", PackedStringArray(["ar15", "smg", "pistol", "ak74", "ak74"]))
	cfg.set_value("armory", "gear", PackedStringArray(["carrier_light", "helmet_steel", "plate_composite_1", "mask_maska", "mask_maska"]))
	cfg.set_value("armory", "unlock_all", false)
	_expect("旧档迁移：写入无 v2 标记的 armory 文件", cfg.save("user://armory_3.cfg") == OK)
	GameState._load_armory()
	_expect("旧档迁移：自动写入的 starter 武器条目被过滤（只留真实 ak74×2）",
		GameState.owned_weapons == (["ak74", "ak74"] as Array[String])
		and GameState.weapon_copies("ar15") == 1 and GameState.weapon_copies("smg") == 1
		and GameState.weapon_copies("pistol") == 1 and GameState.weapon_copies("ak74") == 2,
		str(GameState.owned_weapons))
	_expect("旧档迁移：旧 starter 装具条目被过滤（只留 mask_maska×2）",
		GameState.owned_gear == (["mask_maska", "mask_maska"] as Array[String])
		and GameState.gear_copies("carrier_light") == 1
		and GameState.gear_copies("helmet_steel") == 1
		and GameState.gear_copies("plate_composite_1") == 1
		and GameState.gear_copies("mask_maska") == 2,
		str(GameState.owned_gear))
	# 迁移后新写出的档带 v2 标记；之后再买 starter 份数，读回应保留。
	_unlock_gear_nodes()
	GameState.credits = 500000
	var bought_gear := GameState.buy_gear("carrier_light") and GameState.buy_gear("plate_composite_1")
	var bought_weapon := GameState.buy_weapon("ar15")
	GameState._load_armory()
	_expect("v2 标记落盘后：新买的 starter 份数读回保留",
		bought_gear and bought_weapon and GameState.owned_gear.has("carrier_light")
		and GameState.owned_gear.has("plate_composite_1") and GameState.owned_weapons.has("ar15")
		and GameState.gear_copies("carrier_light") == 2 and GameState.weapon_copies("ar15") == 2,
		"gear=%s weapons=%s" % [str(GameState.owned_gear), str(GameState.owned_weapons)])
	GameState.skip_save_load = true

## 2) 佩戴多件（含多份同款）保存/读档后保持；读回不改 owned_gear。
func _check_save_roundtrip_worn_gear() -> void:
	ProgressStore.set_slot(TEST_SLOT)
	GameState.skip_save_load = false
	GameState.infinite_funds = false
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	_unlock_gear_nodes()
	var owned: Array[String] = ["carrier_assault", "carrier_assault", "helmet_altyn", "helmet_altyn",
		"mask_maska", "mask_maska", "mask_rys", "headset_amp", "rig_assault", "rig_assault",
		"plate_steel_2", "plate_steel_2", "plate_steel_2"]
	_reset_owned(owned)
	var owned_before := GameState.owned_gear.duplicate()
	var lo := GameState.player_loadout
	GameState.set_carrier("carrier_assault")
	GameState.set_plate_material("steel")
	GameState.set_plate_level(2)
	GameState.set_plate_parts(["chest", "back"] as Array[String])
	lo.plate_durability[Loadout.plate_slot_key("chest", 0)] = 42.0
	GameState.set_helmet("helmet_altyn")
	lo.mask_hits = 2
	GameState.set_mask("mask_maska")
	GameState.set_headset("headset_amp")
	GameState.set_rig("rig_assault")
	lo.mask_hits = 2
	var saved := SaveSystem.save(TEST_SLOT)
	_expect("佩戴配置：SaveSystem.save 成功", saved)
	GameState.set_carrier("carrier_none")
	GameState.set_plate_parts([] as Array[String])
	GameState.set_helmet("helmet_none")
	GameState.set_mask("mask_none")
	GameState.set_headset("headset_none")
	GameState.set_rig("rig_none")
	var loaded := SaveSystem.load(TEST_SLOT)
	_expect("佩戴配置：SaveSystem.load 成功", loaded)
	_expect("读档保住护甲/插板材质等级与部位",
		lo.carrier_id == "carrier_assault" and lo.plate_material == "steel"
		and lo.plate_level == 2 and lo.plate_parts.size() == 2
		and lo.part_count("chest") == 1 and lo.part_count("back") == 1,
		"%s %s %d %s" % [lo.carrier_id, lo.plate_material, lo.plate_level, str(lo.plate_parts)])
	_expect("读档保住板耐久", is_equal_approx(lo.plate_slot_hp("chest", 0), 42.0), str(lo.plate_slot_hp("chest", 0)))
	_expect("读档保住头盔/面罩/耳机/胸挂",
		lo.helmet_id == "helmet_altyn" and lo.mask_id == "mask_maska"
		and lo.headset_id == "headset_amp" and lo.rig_id == "rig_assault",
		"%s/%s/%s/%s" % [lo.helmet_id, lo.mask_id, lo.headset_id, lo.rig_id])
	_expect("读档不改 owned_gear", _same_multiset(GameState.owned_gear, owned_before), str(GameState.owned_gear))
	GameState.skip_save_load = true


## 3) sanitize_gear 只把未解锁/未买断的件降级，不重写合法已购配置。
func _check_sanitize_keeps_valid_config() -> void:
	GameState.skip_save_load = true
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	_unlock_gear_nodes()
	_reset_owned(["carrier_assault", "helmet_altyn", "mask_rys", "headset_amp", "rig_assault",
		"plate_steel_2", "plate_steel_2"] as Array[String])
	var owned_before := GameState.owned_gear.duplicate()
	GameState.player_loadout.carrier_id = "carrier_assault"
	GameState.player_loadout.plate_material = "steel"
	GameState.player_loadout.plate_level = 2
	GameState.player_loadout.set_plate_parts(["chest", "back"] as Array[String])
	GameState.player_loadout.set_helmet("helmet_altyn")
	GameState.player_loadout.set_mask("mask_rys")
	GameState.player_loadout.set_headset("headset_amp")
	GameState.player_loadout.set_rig("rig_assault")
	GameState.sanitize_gear()
	var lo := GameState.player_loadout
	_expect("sanitize 保住已购合法配置",
		lo.carrier_id == "carrier_assault" and lo.plate_material == "steel" and lo.plate_level == 2
		and lo.part_count("chest") == 1 and lo.part_count("back") == 1
		and lo.helmet_id == "helmet_altyn" and lo.mask_id == "mask_rys"
		and lo.headset_id == "headset_amp" and lo.rig_id == "rig_assault",
		"%s %s %d %d/%d %s %s %s %s" % [lo.carrier_id, lo.plate_material, lo.plate_level,
			lo.part_count("chest"), lo.part_count("back"), lo.helmet_id, lo.mask_id, lo.headset_id, lo.rig_id])
	_expect("sanitize 不改 owned_gear", _same_multiset(GameState.owned_gear, owned_before), str(GameState.owned_gear))


## 4) 插板实物份数探针：记录当前 add_plate 是否允许超出持有份数（先观测再定修法）。
func _check_plate_copies_probe() -> void:
	GameState.skip_save_load = true
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	_unlock_gear_nodes()
	_reset_owned(["carrier_assault"] as Array[String])
	var lo := GameState.player_loadout
	GameState.set_carrier("carrier_assault")
	GameState.set_plate_material("composite")
	GameState.set_plate_level(1)
	GameState.set_plate_parts([] as Array[String])
	var copies := GameState.gear_copies("plate_composite_1")
	var added: Array[bool] = []
	for part in ["chest", "back", "left_side"]:
		added.append(GameState.add_plate(String(part)))
	print("GEARCONS PROBE plates: copies=%d worn=%d added=%s owned=%s" % [
		copies, lo.plate_parts.size(), str(added), str(GameState.owned_gear)])


## 4.5) 开局配发件本身不掉，但额外买断的同款 starter 实物属于真实库存，穿了/带了照常掉一份。
func _check_starter_extra_death_loss() -> void:
	GameState.skip_save_load = true
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	GameState.infinite_funds = false
	var owned: Array[String] = ["carrier_light", "helmet_steel", "plate_composite_1", "mask_maska", "mask_maska"]
	_reset_owned(owned)
	GameState.owned_weapons.clear()
	GameState.owned_weapons.append("ar15")
	GameState.deployed_weapon_ids.assign(["ar15"] as Array[String])
	var lo := GameState.player_loadout
	GameState.set_carrier("carrier_light")
	GameState.set_plate_material("composite")
	GameState.set_plate_level(1)
	GameState.set_plate_parts(["chest"] as Array[String])
	GameState.set_helmet("helmet_steel")
	GameState.set_mask("mask_maska")
	GameState.set_headset("headset_none")
	GameState.set_rig("rig_light")
	var lost: Array[String] = GameState._lose_run_equipment()
	_expect("阵亡：额外买断的 starter 武器/甲/盔/板/面罩各掉一份，隐式自带仍保留",
		GameState.weapon_copies("ar15") == 1 and GameState.owned_weapons.is_empty()
		and GameState.gear_copies("carrier_light") == 1 and not GameState.owned_gear.has("carrier_light")
		and GameState.gear_copies("helmet_steel") == 1 and not GameState.owned_gear.has("helmet_steel")
		and GameState.gear_copies("plate_composite_1") == 1 and not GameState.owned_gear.has("plate_composite_1")
		and GameState.gear_copies("mask_maska") == 1
		and lost.has("ar15") and lost.has("carrier_light") and lost.has("helmet_steel")
		and lost.has("plate_composite_1") and lost.has("mask_maska"),
		"lost=%s gear_owned=%s weapons=%s mask_copies=%d" % [str(lost), str(GameState.owned_gear),
			str(GameState.owned_weapons), GameState.gear_copies("mask_maska")])
	# 只剩隐式自带份数时再次失败结算：开局件一份都不能少（先把还剩的 1 份非开局面罩摘掉）。
	GameState.set_mask("mask_none")
	var lost2: Array[String] = GameState._lose_run_equipment()
	_expect("再次阵亡：仅剩隐式自带时不掉开局件、不产生 lost",
		lost2.is_empty() and GameState.weapon_copies("ar15") == 1
		and GameState.gear_copies("carrier_light") == 1 and GameState.gear_copies("helmet_steel") == 1
		and GameState.gear_copies("plate_composite_1") == 1,
		"lost2=%s copies=%d/%d/%d" % [str(lost2), GameState.gear_copies("carrier_light"),
			GameState.gear_copies("helmet_steel"), GameState.gear_copies("plate_composite_1")])
	GameState.set_carrier("carrier_none")
	GameState.set_helmet("helmet_none")
	GameState.set_mask("mask_none")
	GameState.set_rig("rig_light")


## 5) 通过真实部署台菜单入口做佩戴/替换/卸下/切甲/清板，owned_gear 必须逐项守恒；
## 多份同款的仓库补给只隐藏 1 张，卸下后归还；头盔与面罩互不覆盖。
func _check_menu_equip_swap_conservation() -> void:
	GameState.skip_save_load = true
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	_unlock_gear_nodes()
	var owned: Array[String] = ["carrier_assault", "carrier_assault", "helmet_altyn", "helmet_altyn",
		"mask_maska", "mask_maska", "mask_rys", "headset_gssh", "headset_amp", "rig_light", "rig_light",
		"rig_assault", "plate_steel_2", "plate_steel_2"]
	_reset_owned(owned)
	var owned_before := GameState.owned_gear.duplicate()
	var lo := GameState.player_loadout
	GameState.set_carrier("carrier_light")
	GameState.set_plate_material("steel")
	GameState.set_plate_level(2)
	GameState.set_plate_parts(["chest", "back"] as Array[String])
	GameState.set_helmet("helmet_altyn")
	GameState.set_mask("mask_maska")
	GameState.set_headset("headset_gssh")
	GameState.set_rig("rig_light")
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds._loadout_ids = {"large1": "", "large2": "", "sidearm": ""}
	ds.call("_sync_deployed_weapons")
	GameState.set_hardcore_mode(true)
	ds.call("_build")
	# 多份同款：2 份 Altyn 戴 1 份 -> 仓库只剩 1 张；Maska 同理。
	_expect("多份同款：戴 1 份 Altyn 仓库仍 1 张", _stash_gear_count(ds, "helmet_altyn") == 1, _stash_gear_count(ds, "helmet_altyn"))
	_expect("多份同款：戴 1 份 Maska 仓库仍 1 张", _stash_gear_count(ds, "mask_maska") == 1, _stash_gear_count(ds, "mask_maska"))
	# 仓库拖到护具槽：替换头盔（Altyn -> 钢盔），不吞任何库存；再拖回 Altyn。
	_expect("拖拽槽位：钢盔拖到头盔槽成功", bool(ds.call("_on_gear_slot_dropped", "helmet", "helmet_steel")), lo.helmet_id)
	_expect("拖拽槽位：头盔换成钢盔", lo.helmet_id == "helmet_steel", lo.helmet_id)
	_expect("换头盔不丢面罩", lo.mask_id == "mask_maska", lo.mask_id)
	_expect("拖拽槽位：串槽被拒（面罩拖到头盔槽）", not bool(ds.call("_on_gear_slot_dropped", "helmet", "mask_rys")))
	# 面罩替换与卸下
	_expect("面罩替换为 Rys-T", bool(ds.call("_equip_gear_from_stash", "mask_rys")) and lo.mask_id == "mask_rys", lo.mask_id)
	ds.call("_unequip_gear_kind", "面罩")
	_expect("卸下面罩：mask_none 且头盔/耳机仍保留", lo.mask_id == "mask_none" and lo.helmet_id == "helmet_steel" and lo.headset_id == "headset_gssh", "%s/%s/%s" % [lo.mask_id, lo.helmet_id, lo.headset_id])
	ds.call("_unequip_gear_kind", "头盔")
	_expect("卸下头盔不影响面罩位（仍为 none）与耳机", lo.helmet_id == "helmet_none" and lo.mask_id == "mask_none" and lo.headset_id == "headset_gssh")
	# 切甲：带板切小甲/无甲/再切回，owned_gear 不变；配置板被合法裁剪/清空
	GameState.set_carrier("carrier_assault")
	GameState.set_plate_parts(["chest", "back", "left_side"] as Array[String])
	ds.call("_on_carrier", "carrier_light")
	_expect("切轻型甲：只裁掉不支持部位，保胸背", lo.carrier_id == "carrier_light" and lo.part_count("chest") == 1 and lo.part_count("back") == 1 and lo.part_count("left_side") == 0, str(lo.plate_parts))
	ds.call("_on_carrier", "carrier_none")
	_expect("切无甲：清空板位", lo.carrier_id == "carrier_none" and lo.plate_parts.is_empty(), "%s/%s" % [lo.carrier_id, str(lo.plate_parts)])
	ds.call("_on_carrier", "carrier_assault")
	GameState.set_plate_material("steel")
	GameState.set_plate_level(2)
	GameState.set_plate_parts(["chest", "back", "left_side"] as Array[String])
	ds.call("_on_plate_clear_all")
	_expect("全部卸下板：清空 plate_parts", lo.plate_parts.is_empty(), str(lo.plate_parts))
	_expect("菜单全流程后 owned_gear 逐项守恒", _same_multiset(GameState.owned_gear, owned_before), "before=%s after=%s" % [str(owned_before), str(GameState.owned_gear)])
	# 卸下后的仓库计数回归
	_expect("卸下后仓库归还：2 份 Altyn 全在库", _stash_gear_count(ds, "helmet_altyn") == 2, _stash_gear_count(ds, "helmet_altyn"))
	_expect("卸下后仓库归还：2 份 Maska 全在库", _stash_gear_count(ds, "mask_maska") == 2, _stash_gear_count(ds, "mask_maska"))
	ds.queue_free()
	GameState.set_hardcore_mode(false)


## 6) 生涯失败掉落是设计内扣减，必须保留，且只扣所穿非开局装具各 1 份。
func _check_career_loss_is_intentional() -> void:
	GameState.skip_save_load = true
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.campaign.run_active = false
	_unlock_gear_nodes()
	_reset_owned(["carrier_assault", "helmet_altyn", "mask_maska", "mask_maska", "headset_amp",
		"rig_assault", "rig_light", "plate_steel_2", "plate_steel_2"] as Array[String])
	GameState.player_loadout.carrier_id = "carrier_assault"
	GameState.player_loadout.plate_material = "steel"
	GameState.player_loadout.plate_level = 2
	GameState.player_loadout.set_plate_parts(["chest", "back"] as Array[String])
	GameState.player_loadout.set_helmet("helmet_altyn")
	GameState.player_loadout.set_mask("mask_maska")
	GameState.player_loadout.set_headset("headset_amp")
	GameState.player_loadout.set_rig("rig_assault")
	var lost: Array[String] = GameState._lose_run_equipment()
	_expect("生涯失败：所穿非开局装具各掉 1 份",
		_count_id(GameState.owned_gear, "carrier_assault") == 0
		and _count_id(GameState.owned_gear, "helmet_altyn") == 0
		and _count_id(GameState.owned_gear, "mask_maska") == 1
		and _count_id(GameState.owned_gear, "headset_amp") == 0
		and _count_id(GameState.owned_gear, "rig_assault") == 0
		and _count_id(GameState.owned_gear, "plate_steel_2") == 1,
		str(GameState.owned_gear))
	_expect("生涯失败：未穿的 rig_light 与额外份不被误扣",
		_count_id(GameState.owned_gear, "rig_light") == 1
		and _count_id(GameState.owned_gear, "mask_maska") == 1,
		str(GameState.owned_gear))
	_expect("生涯失败：lost 列表含面罩且不重复",
		lost.has("mask_maska") and lost.has("plate_steel_2") and lost.has("carrier_assault"), str(lost))
	# 自检结束后恢复配置，避免后续场景读到被清空的护具。
	GameState.set_carrier("carrier_none")
	GameState.set_helmet("helmet_none")
	GameState.set_mask("mask_none")
	GameState.set_headset("headset_none")
	GameState.set_rig("rig_light")
