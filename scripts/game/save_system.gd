extends Node

## 存档系统（autoload：SaveSystem）。
## 只保存玩家进度，不保存场景和敌人；任何 IO 失败都返回 false 并 push_warning，
## 不让存档问题中断游戏。
##
## 读取时不校验收到的字段是否齐全：缺字段用本地当前值，类型不对就跳过，
## 以后新增字段不会让旧存档失效。

## 存档槽数量。每个槽一个文件 user://save_<n>.json，互不覆盖。
const ProgressStoreScript := preload("res://scripts/game/progress_store.gd")
const GearDamageScript := preload("res://scripts/game/gear_damage.gd")

const SAVE_SLOTS := 3
const LEGACY_PATH := "user://save.json"
const SAVE_VERSION := 2

## 跨任务累计战绩。kills 按击杀奖励口径统计，与单局 kills 区分。
var stats: Dictionary = {"kills": 0, "missions": 0, "deaths": 0}

## 当前活动槽。玩家可能在暂停菜单里存到 2/3 号槽，而开局读档原来写死 1 号，
## 结果"存了也没用、买了的东西下一局全消失"。进对局时先 ensure_slot() 对齐到
## 最近写过的槽，之后所有自动存盘（部署台买断、任务结算）都写同一个槽。
var current_slot := 1

## 主菜单里玩家手工挑的槽。跨场景存活，进局时 main.gd 先取它，
## 决定读哪个槽；为 -1 时退回"最近写过的槽"。
var pending_slot := -1


## 记下玩家在主菜单选的槽，进局时由 take_pending_slot() 取走。
func request_slot(slot: int) -> void:
	pending_slot = clampi(slot, 1, SAVE_SLOTS)


## 取走主菜单选的槽并清空；没有选过返回 -1。
func take_pending_slot() -> int:
	var slot := pending_slot
	pending_slot = -1
	return slot


## 切到第 slot 号槽：成长数据（等级/许可、军械库、生涯、每日、战役）整套换掉。
## 主线存档（save_<n>.json）不在这里读，由 main.gd 决定何时恢复。
func select_slot(slot: int) -> void:
	var target := clampi(slot, 1, SAVE_SLOTS)
	current_slot = target
	ProgressStoreScript.set_slot(target)
	GameState.reload_progress_for_slot()


## 把 current_slot 对齐到最近写过的槽；一个存档都没有就留在 1 号槽。
func ensure_slot() -> int:
	var slot := latest_slot()
	if slot > 0:
		current_slot = slot
	return current_slot


## 第 slot 个槽的文件路径（1 起）。
static func slot_path(slot: int) -> String:
	return "user://save_%d.json" % clampi(slot, 1, SAVE_SLOTS)


func _ready() -> void:
	# 不自动读取：由 main.gd 决定何时恢复，避免覆盖测试或临时状态。
	_migrate_legacy()
	# 上一次玩的是哪个槽，这一档的成长数据就还是那一档，别让生涯/大厅退回 1 号槽。
	ensure_slot()
	# 老版本成长数据不带槽号：搬进当前这一档，再按槽重读一遍。
	ProgressStoreScript.migrate_legacy(current_slot)
	ProgressStoreScript.set_slot(current_slot)
	GameState.reload_progress_for_slot()


## 老版本只有一个 save.json。第一次跑新版时把它挪进 1 号槽，玩家不丢进度。
func _migrate_legacy() -> void:
	if not FileAccess.file_exists(LEGACY_PATH):
		return
	if FileAccess.file_exists(slot_path(1)):
		return
	var err := DirAccess.rename_absolute(
			ProjectSettings.globalize_path(LEGACY_PATH),
			ProjectSettings.globalize_path(slot_path(1)))
	if err != OK:
		push_warning("SaveSystem: 旧存档迁移失败（%s）" % error_string(err))


func has_save(slot := 1) -> bool:
	return FileAccess.file_exists(slot_path(slot))


## 所有槽的摘要，给存档界面用。空槽只带 exists=false。
func list_slots() -> Array:
	var out: Array = []
	for slot in range(1, SAVE_SLOTS + 1):
		var info := {
			"slot": slot, "exists": has_save(slot),
			"credits": 0, "kills": 0, "missions": 0, "mtime": 0,
		}
		if info["exists"]:
			var path := slot_path(slot)
			info["mtime"] = int(FileAccess.get_modified_time(path))
			var parsed: Variant = JSON.parse_string(_read_text(path))
			if typeof(parsed) == TYPE_DICTIONARY:
				var data: Dictionary = parsed
				info["credits"] = int(data.get("credits", 0))
				var st: Dictionary = data.get("stats", {})
				info["kills"] = int(st.get("kills", 0))
				info["missions"] = int(st.get("missions", 0))
		out.append(info)
	return out


## 最晚写过的那个槽；一个存档都没有返回 0。"继续游戏"用它。
func latest_slot() -> int:
	var best := 0
	var best_time := -1
	for info in list_slots():
		if not info["exists"]:
			continue
		if int(info["mtime"]) > best_time:
			best_time = int(info["mtime"])
			best = int(info["slot"])
	return best


func _read_text(path: String) -> String:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return ""
	var text := file.get_as_text()
	file.close()
	return text


## 把 GameState 的玩家进度写入存档。slot <= 0 表示写当前活动槽。
func save(slot := -1) -> bool:
	var use := slot if slot > 0 else current_slot
	var path := slot_path(use)
	var data := {
		"version": SAVE_VERSION,
		"credits": GameState.credits,
		"difficulty": GameState.difficulty,
		"inventory": GameState.inventory.duplicate(true),
		# 损坏档位一并落盘：只存件数的话，读档后残破件会全部变回完好。
		"damaged_counts": GameState._damaged_counts.duplicate(true),
		"attachments_by_weapon": GameState.attachments_by_weapon.duplicate(true),
		"equipped_attachments": GameState.equipped_attachments.duplicate(),
		"carried_optics": GameState.carried_optics.duplicate(),
		# 本局携带的 1 件手持道具 + 1 件部署物（2026-12 起）。
		"equipped_equipment": GameState.equipped_equipment,
		"equipped_deployable": GameState.equipped_deployable,
		"carry_deployables": GameState.carry_deployables,
		"carried_deployables": GameState.carried_deployables.duplicate(),
		"rig_id": GameState.rig_id,
		"armor_level": GameState.player_loadout.armor_level,
		"helmet_level": GameState.player_loadout.helmet_level,
		"armor_parts": GameState.player_loadout.armor_parts.duplicate(),
		"helmet_parts": GameState.player_loadout.helmet_parts.duplicate(),
		# 护甲 2.0：载体 / 分部位插板 / 每块板耐久 / 头盔面罩耳机。
		# 不存这些的话，读档后分部位配置会退化成"按旧 armor_parts 猜"，白配了。
		"carrier_id": GameState.player_loadout.carrier_id,
		"plate_material": GameState.player_loadout.plate_material,
		"plate_level": GameState.player_loadout.plate_level,
		"plate_parts": GameState.player_loadout.plate_parts.duplicate(),
		"plate_durability": GameState.player_loadout.plate_durability.duplicate(),
		"helmet_id": GameState.player_loadout.helmet_id,
		"mask_id": GameState.player_loadout.mask_id,
		"headset_id": GameState.player_loadout.headset_id,
		"ammo_type": GameState.player_loadout.ammo_type,
		"plate_id": GameState.player_loadout.plate_id,
		"ammo_per_slot": GameState.ammo_per_slot.duplicate(true),
		"magazines": _collect_magazines(),
		"stats": stats.duplicate(true),
	}

	var text := JSON.stringify(data, "\t")
	if text.is_empty():
		push_warning("SaveSystem: 序列化失败，未写入存档")
		return false

	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		push_warning("SaveSystem: 无法写入 %s（%s）" % [
			path, error_string(FileAccess.get_open_error())])
		return false
	file.store_string(text)
	file.close()
	current_slot = use
	ProgressStoreScript.set_slot(use)
	return true


## 读取存档并写回 GameState。slot <= 0 表示读当前活动槽。
## 文件不存在或损坏时返回 false，不改动当前状态。
func load(slot := -1) -> bool:
	var use := slot if slot > 0 else current_slot
	if not has_save(use):
		return false

	var path := slot_path(use)
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		push_warning("SaveSystem: 无法读取 %s（%s）" % [
			path, error_string(FileAccess.get_open_error())])
		return false
	var text := file.get_as_text()
	file.close()

	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		push_warning("SaveSystem: 存档格式损坏，已忽略")
		return false
	var data: Dictionary = parsed
	_apply(data)
	current_slot = use
	ProgressStoreScript.set_slot(use)
	return true


## 删除整档：主线存档 + 这一档的全部成长数据（等级/军械库/生涯/每日/战役）。
## 删的是当前正在用的槽时，内存也一起回到默认，界面立刻看到新进度。
func delete_slot(slot := 1) -> bool:
	var target := clampi(slot, 1, SAVE_SLOTS)
	if not delete_save(target):
		return false
	ProgressStoreScript.erase_slot(target)
	if target == current_slot:
		GameState.reset_slot_defaults()
	return true


## 主线存档的备份路径：删档前先复制一份，误删能从「恢复」找回。
func save_backup_path(slot := 1) -> String:
	return "user://save_%d.json.bak" % clampi(slot, 1, SAVE_SLOTS)


func has_backup(slot := 1) -> bool:
	var target := clampi(slot, 1, SAVE_SLOTS)
	return FileAccess.file_exists(save_backup_path(target)) or ProgressStoreScript.has_backup(target)


## 把这一档的备份盖回正式文件。返回是否恢复了任何东西。
func restore_slot(slot := 1) -> bool:
	var target := clampi(slot, 1, SAVE_SLOTS)
	var restored := false
	var bak := save_backup_path(target)
	if FileAccess.file_exists(bak):
		var err := DirAccess.copy_absolute(
				ProjectSettings.globalize_path(bak),
				ProjectSettings.globalize_path(slot_path(target)))
		if err == OK:
			restored = true
		else:
			push_warning("SaveSystem: 恢复存档失败（%s）" % error_string(err))
	if ProgressStoreScript.restore_backup(target) > 0:
		restored = true
	if restored and target == current_slot:
		ProgressStoreScript.set_slot(target)
		GameState.reload_progress_for_slot()
	return restored


func delete_save(slot := 1) -> bool:
	if not has_save(slot):
		return true
	var target := clampi(slot, 1, SAVE_SLOTS)
	DirAccess.copy_absolute(
			ProjectSettings.globalize_path(slot_path(target)),
			ProjectSettings.globalize_path(save_backup_path(target)))
	var dir := DirAccess.open("user://")
	if dir == null:
		push_warning("SaveSystem: 无法打开用户目录")
		return false
	var err := dir.remove("save_%d.json" % target)
	if err != OK:
		push_warning("SaveSystem: 删除存档失败（%s）" % error_string(err))
		return false
	return true


## 每次任务结算调用一次，累计跨局战绩。必须在 save() 之前调用。
func record_mission(cleared: bool) -> void:
	stats["kills"] = int(stats.get("kills", 0)) + GameState.kills
	stats["missions"] = int(stats.get("missions", 0)) + 1
	if not cleared:
		stats["deaths"] = int(stats.get("deaths", 0)) + 1


# ================================================================ 读写容错

func _apply(data: Dictionary) -> void:
	GameState.credits = maxi(0, _read_int(data, "credits", GameState.credits))
	GameState.difficulty = clampi(
		_read_int(data, "difficulty", GameState.difficulty),
		0, GameState.DIFFICULTY_LABELS.size() - 1)

	GameState.inventory = _read_count_dict(data, "inventory", GameState.inventory)
	# 旧存档把同一弹种拆成 ammo_m43 / ammo_762x39_m43 两堆，读档时合并。
	GameState.normalize_ammo_stacks()
	GameState.restore_damaged_counts(_read_tier_dict(data, "damaged_counts"))
	GameState.attachments_by_weapon = _read_attachment_map(
		data, "attachments_by_weapon", GameState.attachments_by_weapon)
	GameState.equipped_attachments = _read_string_array(
		data, "equipped_attachments", GameState.equipped_attachments)
	GameState.carried_optics = _read_string_array(
		data, "carried_optics", GameState.carried_optics)
	GameState.sanitize_carried_optics()

	GameState.equipped_equipment = _read_string(
		data, "equipped_equipment", GameState.equipped_equipment)
	GameState.equipped_deployable = _read_string(
		data, "equipped_deployable", GameState.equipped_deployable)
	# 老存档里这两项可能是别的平台/已改名 id，读进来先校验一次。
	if GameState.equipped_equipment != "" and not GearDefs.is_equipment(GameState.equipped_equipment):
		GameState.equipped_equipment = ""
	if GameState.equipped_deployable != "" and not GearDefs.is_deployable(GameState.equipped_deployable):
		GameState.equipped_deployable = ""
	GameState.carry_deployables = bool(data.get("carry_deployables", GameState.carry_deployables))
	GameState.carried_deployables.clear()
	var carried_raw: Variant = data.get("carried_deployables", [])
	if carried_raw is Array:
		for raw_id in carried_raw:
			var item_id := String(raw_id)
			if GearDefs.is_deployable(item_id) and not GameState.carried_deployables.has(item_id):
				GameState.carried_deployables.append(item_id)

	var rig := _read_string(data, "rig_id", GameState.rig_id)
	# 只认存在的胸挂 id；未解锁 / 未买断的降级交给部署台的 sanitize_gear()。
	if rig != "" and Items.is_rig(rig):
		GameState.rig_id = rig

	GameState.player_loadout.armor_level = clampi(
		_read_int(data, "armor_level", GameState.player_loadout.armor_level), 0, 3)
	GameState.player_loadout.helmet_level = clampi(
		_read_int(data, "helmet_level", GameState.player_loadout.helmet_level), 0, 3)
	GameState.player_loadout.armor_parts = _read_string_array(
		data, "armor_parts", GameState.player_loadout.armor_parts)
	GameState.player_loadout.helmet_parts = _read_string_array(
		data, "helmet_parts", GameState.player_loadout.helmet_parts)

	var ammo := _read_string(data, "ammo_type", GameState.player_loadout.ammo_type)
	if ammo in Loadout.AMMO_TYPES:
		GameState.player_loadout.ammo_type = ammo

	# 插板优先用新字段；旧存档没有就靠 armor_level 映射（由 GameState 自己处理）。
	var plate := _read_string(data, "plate_id", GameState.player_loadout.plate_id)
	if plate != "":
		GameState.player_loadout.plate_id = plate
	# 护甲 2.0：分部位配置直接覆盖，再由 sanitize() 按当前载体容量裁剪。
	# 旧存档没有这些字段：先把新字段清干净，让下面的旧字段（armor_level /
	# plate_id）完整接管迁移，避免把上一局的分部位配置留到这一次读档。
	var lo := GameState.player_loadout
	if not data.has("carrier_id") and not data.has("plate_parts"):
		lo.carrier_id = "carrier_none"
		lo.plate_parts.clear()
		lo.plate_durability.clear()
		lo.helmet_id = "helmet_none"
	var carrier := _read_string(data, "carrier_id", "")
	if carrier != "" and Items.is_armor_carrier(carrier):
		lo.carrier_id = carrier
	var material := _read_string(data, "plate_material", "")
	if material != "" and not Items.plate_material(material).is_empty():
		lo.plate_material = material
	if data.has("plate_level"):
		lo.plate_level = clampi(
			_read_int(data, "plate_level", lo.plate_level), 1, 4)
	if data.has("plate_parts") and typeof(data["plate_parts"]) == TYPE_ARRAY:
		lo.plate_parts = _read_string_array(data, "plate_parts", lo.plate_parts)
	if data.has("plate_durability") and typeof(data["plate_durability"]) == TYPE_DICTIONARY:
		lo.plate_durability = (data["plate_durability"] as Dictionary).duplicate()
	var helmet := _read_string(data, "helmet_id", "")
	if helmet != "" and Items.is_helmet(helmet):
		lo.helmet_id = helmet
	var mask := _read_string(data, "mask_id", "")
	if mask != "":
		lo.mask_id = mask
	var headset := _read_string(data, "headset_id", "")
	if headset != "":
		lo.headset_id = headset
	GameState.ammo_per_slot = _read_dictionary(data, "ammo_per_slot", GameState.ammo_per_slot)

	# 统一收口：新存档按分部位容量裁剪，旧存档从 armor_level / plate_id 迁移。
	GameState.sync_armor_from_legacy()

	var raw_stats := _read_dictionary(data, "stats", stats)
	stats["kills"] = maxi(0, _read_int(raw_stats, "kills", 0))
	stats["missions"] = maxi(0, _read_int(raw_stats, "missions", 0))
	stats["deaths"] = maxi(0, _read_int(raw_stats, "deaths", 0))

	_apply_magazines(data)


## 存档时把玩家当前弹匣状态交给 SaveSystem。启动读档时玩家还不存在，
## 此时返回空字典；部署台会按配装重建满匣，不会丢进度。
func _collect_magazines() -> Dictionary:
	var player := get_tree().get_first_node_in_group("player") as Player
	if player == null or player.weapon == null:
		return {}
	return player.weapon.magazine_state()


## 读档恢复弹匣。旧版存档没有 magazines 字段：直接按当前配装重发满匣并清掉
## 散装弹，避免一次读档把"满匣 + 回滚后的背包"叠成双份弹药。
func _apply_magazines(data: Dictionary) -> void:
	var player := get_tree().get_first_node_in_group("player") as Player
	if player == null or player.weapon == null:
		return
	var state: Dictionary = {}
	var raw: Variant = data.get("magazines", null)
	if typeof(raw) == TYPE_DICTIONARY:
		state = raw
	if not state.is_empty():
		player.weapon.apply_magazine_state(state)
	else:
		GameState.clear_loose_ammo()
		player.weapon.rebuild_magazines()


func _read_int(data: Dictionary, key: String, fallback: int) -> int:
	if not data.has(key):
		return fallback
	var raw: Variant = data[key]
	if typeof(raw) == TYPE_INT or typeof(raw) == TYPE_FLOAT:
		return int(raw)
	return fallback


func _read_string(data: Dictionary, key: String, fallback: String) -> String:
	if not data.has(key):
		return fallback
	var raw: Variant = data[key]
	if typeof(raw) == TYPE_STRING:
		return String(raw)
	return fallback


func _read_dictionary(data: Dictionary, key: String, fallback: Dictionary) -> Dictionary:
	if not data.has(key):
		return fallback.duplicate(true)
	var raw: Variant = data[key]
	if typeof(raw) != TYPE_DICTIONARY:
		return fallback.duplicate(true)
	var out: Dictionary = raw
	return out


func _read_string_array(data: Dictionary, key: String, fallback: Array[String]) -> Array[String]:
	var out: Array[String] = []
	var valid := data.has(key)
	if valid:
		valid = typeof(data[key]) == TYPE_ARRAY
	if not valid:
		# 逐项复制而不是 duplicate()：保证返回的仍是 Array[String]。
		for item: String in fallback:
			out.append(item)
		return out
	var raw: Variant = data[key]
	for item in raw:
		if typeof(item) == TYPE_STRING:
			out.append(String(item))
	return out


## 物品数量表：JSON 的数字都会读成 float，这里统一转回 int。
func _read_count_dict(data: Dictionary, key: String, fallback: Dictionary) -> Dictionary:
	if not data.has(key):
		return fallback.duplicate(true)
	var raw: Variant = data[key]
	if typeof(raw) != TYPE_DICTIONARY:
		return fallback.duplicate(true)
	var src: Dictionary = raw
	var out: Dictionary = {}
	for item_key in src:
		if typeof(item_key) != TYPE_STRING:
			continue
		var value: Variant = src[item_key]
		if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
			out[String(item_key)] = int(value)
	return out


## 损坏档位表：{档位: {id: 件数}}。只收认得的三档，数字统一转 int。
func _read_tier_dict(data: Dictionary, key: String) -> Dictionary:
	if not data.has(key):
		return {}
	var raw: Variant = data[key]
	if typeof(raw) != TYPE_DICTIONARY:
		return {}
	var out: Dictionary = {}
	var src: Dictionary = raw
	for tier_value in src:
		if typeof(tier_value) != TYPE_STRING:
			continue
		var tier_key := String(tier_value)
		if not GearDamageScript.TIERS.has(tier_key):
			continue
		var inner: Variant = src[tier_value]
		if typeof(inner) != TYPE_DICTIONARY:
			continue
		var counts: Dictionary = {}
		var inner_dict: Dictionary = inner
		for item_key in inner_dict:
			if typeof(item_key) != TYPE_STRING:
				continue
			var count: Variant = inner_dict[item_key]
			if typeof(count) == TYPE_INT or typeof(count) == TYPE_FLOAT:
				counts[String(item_key)] = int(count)
		if not counts.is_empty():
			out[tier_key] = counts
	return out


## 武器 → {槽位: 配件 id}，逐层校验，坏条目直接跳过。
func _read_attachment_map(data: Dictionary, key: String, fallback: Dictionary) -> Dictionary:
	if not data.has(key):
		return fallback.duplicate(true)
	var raw: Variant = data[key]
	if typeof(raw) != TYPE_DICTIONARY:
		return fallback.duplicate(true)
	var src: Dictionary = raw
	var out: Dictionary = {}
	for raw_wid in src:
		if typeof(raw_wid) != TYPE_STRING:
			continue
		var slots_value: Variant = src[raw_wid]
		if typeof(slots_value) != TYPE_DICTIONARY:
			continue
		var slots: Dictionary = slots_value
		var clean: Dictionary = {}
		for raw_slot in slots:
			if typeof(raw_slot) != TYPE_STRING:
				continue
			var aid: Variant = slots[raw_slot]
			if typeof(aid) == TYPE_STRING:
				clean[String(raw_slot)] = String(aid)
		out[String(raw_wid)] = clean
	return out
