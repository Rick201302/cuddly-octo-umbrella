extends RefCounted
## PVP 预设模式：一套规则限定双方这一局能带什么（手枪对局、霰弹对局……）。
##
## 只对「玩家对抗」生效：合作清剿与死亡竞赛是自带敌人的玩法，不接受这套限制。
## 内置几套随包分发；第三方可以把 json 丢进 user://mods/match_presets/，
## 每个文件既可以是一套 {"id":..}，也可以是 {"presets":[..]}。
##
## 字段（缺省值都是"不限制"）：
##   id            唯一标识，必填
##   name          显示名，必填
##   desc          一句话说明
##   weapons       允许的武器 id 白名单；空数组 = 全部允许
##   slots         允许填的槽位（large1/large2/sidearm）；空数组 = 三格都行
##   allow_gear    护甲/头盔/面罩/耳机/胸挂/光学/道具是否允许
##   allow_throwables  投掷物是否允许
##   allow_medical     医疗物资是否允许
##
## 不写 class_name：新脚本第一次 headless 运行时可能还没进全局类缓存。

const IMPORT_DIR := "user://mods/match_presets"
const SLOT_KEYS := ["large1", "large2", "sidearm"]


## 内置预设。武器白名单按 model_style 现算，加了新枪不用改这张表。
static func builtin_presets() -> Array[Dictionary]:
	var pistols := _ids_of_style("pistol")
	var out: Array[Dictionary] = []
	out.append(_make("standard", "标准对局", "三格随意，武器与携带物都不限制",
		[] , [], true, true, true))
	out.append(_make("pistol", "手枪对局", "只能用手枪，三格只剩手枪位",
		pistols, ["sidearm"], true, true, true))
	out.append(_make("pistol_light", "手枪对局·轻装", "只能用手枪，且不带护甲与头盔",
		pistols, ["sidearm"], false, true, true))
	out.append(_make("smg", "冲锋枪对局", "冲锋枪 + 手枪",
		_ids_of_style("smg") + pistols, ["large1", "sidearm"], true, true, true))
	out.append(_make("shotgun", "霰弹对局", "霰弹枪 + 手枪",
		_ids_of_style("shotgun") + pistols, ["large1", "sidearm"], true, true, true))
	out.append(_make("sniper", "狙击对局", "精确射手步枪 / 狙击枪 + 手枪",
		_ids_of_style("sniper") + pistols, ["large1", "sidearm"], true, true, true))
	return out


static func _make(id: String, name: String, desc: String, weapons: Array,
		slots: Array, allow_gear: bool, allow_throwables: bool,
		allow_medical: bool) -> Dictionary:
	return {
		"id": id,
		"name": name,
		"desc": desc,
		"weapons": weapons,
		"slots": slots,
		"allow_gear": allow_gear,
		"allow_throwables": allow_throwables,
		"allow_medical": allow_medical,
		"builtin": true,
	}


## 某个 model_style 下所有枪的 id。
static func _ids_of_style(style: String) -> Array[String]:
	var out: Array[String] = []
	for slot in ["large", "sidearm"]:
		for def: WeaponDef in WeaponDefs.by_slot(slot, true):
			if def.model_style == style and not out.has(def.id):
				out.append(def.id)
	return out


## 内置 + 导入的整套列表。导入项 id 与内置撞了就跳过，避免"标准对局"被顶掉。
static func list_all() -> Array[Dictionary]:
	var out: Array[Dictionary] = builtin_presets()
	var used := {}
	for preset in out:
		used[String(preset.get("id", ""))] = true
	for raw: Dictionary in _read_import_dir():
		var clean := sanitize(raw)
		if clean.is_empty():
			continue
		var id := String(clean["id"])
		if used.has(id):
			continue
		used[id] = true
		out.append(clean)
	return out


## 按 id 找一套；找不到返回空字典。
static func find(preset_id: String) -> Dictionary:
	for preset in list_all():
		if String(preset.get("id", "")) == preset_id:
			return preset
	return {}


## 把任意来源的字典收成一套合法预设；不合法（没 id/没 name）返回空字典。
static func sanitize(raw: Dictionary) -> Dictionary:
	var id := String(raw.get("id", "")).strip_edges()
	var preset_name := String(raw.get("name", "")).strip_edges()
	if id == "" or preset_name == "":
		return {}
	var weapons: Array[String] = []
	for raw_wid in raw.get("weapons", []):
		var wid := String(raw_wid)
		if WeaponDefs.by_id(wid) == null:
			continue
		if not weapons.has(wid):
			weapons.append(wid)
	var slots: Array[String] = []
	for raw_slot in raw.get("slots", []):
		var key := String(raw_slot)
		if SLOT_KEYS.has(key) and not slots.has(key):
			slots.append(key)
	return {
		"id": id,
		"name": preset_name,
		"desc": String(raw.get("desc", "")),
		"weapons": weapons,
		"slots": slots,
		"allow_gear": bool(raw.get("allow_gear", true)),
		"allow_throwables": bool(raw.get("allow_throwables", true)),
		"allow_medical": bool(raw.get("allow_medical", true)),
		"builtin": false,
	}


static func allows_weapon(preset: Dictionary, weapon_id: String) -> bool:
	var list: Array = preset.get("weapons", [])
	if list.is_empty():
		return true
	return list.has(weapon_id)


static func allows_slot(preset: Dictionary, slot_key: String) -> bool:
	var list: Array = preset.get("slots", [])
	if list.is_empty():
		return true
	return list.has(slot_key)


static func allows_gear(preset: Dictionary) -> bool:
	return bool(preset.get("allow_gear", true))


## 这个槽位在预设下第一个能用的枪；一个都没有返回空串。
static func first_allowed(preset: Dictionary, slot: String) -> String:
	for def: WeaponDef in WeaponDefs.by_slot(slot):
		if allows_weapon(preset, def.id):
			return def.id
	return ""


# ---------------------------------------------------------------- 导入目录

static func ensure_import_dir() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(IMPORT_DIR))


## 逐个读目录里的 .json；坏文件直接跳过（宁可少一套，也不要把错数据带进对局）。
static func _read_import_dir() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var dir := DirAccess.open(IMPORT_DIR)
	if dir == null:
		return out
	for file_name in dir.get_files():
		if not String(file_name).to_lower().ends_with(".json"):
			continue
		var path := IMPORT_DIR.path_join(String(file_name))
		var text := FileAccess.get_file_as_string(path)
		if text.strip_edges() == "":
			continue
		var parsed: Variant = JSON.parse_string(text)
		if typeof(parsed) == TYPE_DICTIONARY:
			var dict: Dictionary = parsed
			if dict.has("presets") and typeof(dict["presets"]) == TYPE_ARRAY:
				for raw in dict["presets"]:
					if typeof(raw) == TYPE_DICTIONARY:
						out.append(raw)
			else:
				out.append(dict)
	return out
