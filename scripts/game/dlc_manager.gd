extends RefCounted

## DLC 加载器：扫描、校验、启用、把「数据补丁」汇总成覆盖层。
##
## 设计约束（照抄仓库既有约定）：
##   1) DLC 只是数据，不执行任何脚本；包里只有 dlc.json + 模型/贴图等资源文件。
##   2) 坏包绝不让游戏崩：字段缺失、类型不对、引用不存在的资源，全部降级或丢弃并记 error。
##   3) 启用状态单独存 user://dlc_state.cfg，不跟存档走，换存档槽 DLC 依然生效。
##   4) 覆盖层只读：内容表本身是 const，查询函数在返回前合并这里的字典。
##
## 目录（按顺序扫描，同 id 后者覆盖前者）：
##   res://dlc/<任意>/dlc.json    随包分发的内置 DLC（原版战役就在这）
##   user://dlc/<任意>/dlc.json   玩家安装的 DLC
##   user://mods/dlc/<任意>/dlc.json  模组页里放进去的 DLC
##
## dlc.json 结构见 docs/DLC规范.md；这里只认这些键：
##   id / name / version / author / description / chapters / content

const DIRS := ["res://dlc", "user://dlc", "user://mods/dlc"]
const MANIFEST := "dlc.json"
const STATE_PATH := "user://dlc_state.cfg"

## 全部已扫描到的包（含被停用的）。每项：
## {id,name,version,author,description,dir,source,enabled,error,chapters,content}
static var _packs: Array[Dictionary] = []
static var _loaded := false
## 启用状态覆盖：id -> bool。没写过的包默认启用。
static var _state: Dictionary = {}

# —— 应用后的覆盖层（reload 时整体重建）——
static var _item_overrides: Dictionary = {}
static var _new_items: Dictionary = {}
static var _weapon_overrides: Dictionary = {}
static var _new_weapons: Dictionary = {}
static var _enemy_overrides: Dictionary = {}
static var _new_enemies: Dictionary = {}
static var _models: Dictionary = {}
static var _chapters: Array[Dictionary] = []


# ================================================================ 对外查询

## 首次调用时扫描磁盘；之后走缓存。任何一次改动（启用/停用、重载）都调 reload()。
static func ensure_loaded() -> void:
	if _loaded:
		return
	reload()


## 重新扫盘并按当前启用状态重建覆盖层。可在运行期调用（模组页切开关时）。
static func reload() -> void:
	_packs.clear()
	_reset_overlays()
	_read_state()
	for dir in DIRS:
		_scan_dir(dir)
	# 同 id 的后扫描者覆盖先扫描者：先剔除重复，保留最后一个。
	var unique: Dictionary = {}
	for pack in _packs:
		unique[String(pack["id"])] = pack
	var ordered: Array[Dictionary] = []
	for dir in DIRS:
		for pack in _packs:
			if String(pack["source"]) != dir:
				continue
			if unique.get(String(pack["id"])) != pack:
				continue
			ordered.append(pack)
	_packs = ordered
	_apply()
	_loaded = true


static func all_packs() -> Array[Dictionary]:
	ensure_loaded()
	return _packs


static func pack_count() -> int:
	ensure_loaded()
	return _packs.size()


static func find_pack(id: String) -> Dictionary:
	ensure_loaded()
	for pack in _packs:
		if String(pack.get("id", "")) == id:
			return pack
	return {}


static func is_enabled(id: String) -> bool:
	ensure_loaded()
	var pack := find_pack(id)
	if pack.is_empty():
		return false
	return bool(pack.get("enabled", false))


## 切启用状态并立即重建覆盖层；返回是否成功（没有这个包就 false）。
static func set_enabled(id: String, on: bool) -> bool:
	ensure_loaded()
	if find_pack(id).is_empty():
		return false
	_state[id] = on
	_write_state()
	reload()
	# 返回"操作成功"，不是"现在是启用状态"：停用成功也应返回 true。
	return not find_pack(id).is_empty()


## 已启用包里声明过的剧情章节，按包顺序拼起来。
static func chapters() -> Array[Dictionary]:
	ensure_loaded()
	return _chapters


## 章节 id 在所有已启用 DLC 里查。
static func chapter(id: String) -> Dictionary:
	ensure_loaded()
	return _find_chapter(id)


## 内部查找：不触发 ensure_loaded，reload() 里也能安全调用（否则会递归）。
static func _find_chapter(id: String) -> Dictionary:
	for raw in _chapters:
		if String(raw.get("id", "")) == id:
			return raw
	return {}


## 章节属于哪个 DLC（大厅按包分组显示用）。
static func chapter_pack(id: String) -> Dictionary:
	ensure_loaded()
	for pack in _packs:
		if not bool(pack.get("enabled", false)):
			continue
		for raw: Variant in pack.get("chapters", []):
			if raw is Dictionary and String((raw as Dictionary).get("id", "")) == id:
				return pack
	return {}


# —— 物品/武器/敌人/模型：查询函数在返回前合并这些 ——

static func item_override(id: String) -> Dictionary:
	ensure_loaded()
	var raw: Variant = _item_overrides.get(id, {})
	return raw as Dictionary if raw is Dictionary else {}


## DLC 新增物品的定义（未做覆盖合并，调用方自己 merge）。
static func new_item(id: String) -> Dictionary:
	ensure_loaded()
	var raw: Variant = _new_items.get(id, {})
	return raw as Dictionary if raw is Dictionary else {}


static func new_items() -> Array[Dictionary]:
	ensure_loaded()
	var out: Array[Dictionary] = []
	for raw: Variant in _new_items.values():
		if raw is Dictionary:
			out.append(raw as Dictionary)
	return out


static func weapon_override(id: String) -> Dictionary:
	ensure_loaded()
	var raw: Variant = _weapon_overrides.get(id, {})
	return raw as Dictionary if raw is Dictionary else {}


static func new_weapon(id: String) -> Dictionary:
	ensure_loaded()
	var raw: Variant = _new_weapons.get(id, {})
	return raw as Dictionary if raw is Dictionary else {}


static func new_weapons() -> Array[Dictionary]:
	ensure_loaded()
	var out: Array[Dictionary] = []
	for raw: Variant in _new_weapons.values():
		if raw is Dictionary:
			out.append(raw as Dictionary)
	return out


static func enemy_override(kind: String) -> Dictionary:
	ensure_loaded()
	var raw: Variant = _enemy_overrides.get(kind, {})
	return raw as Dictionary if raw is Dictionary else {}


static func new_enemy(kind: String) -> Dictionary:
	ensure_loaded()
	var raw: Variant = _new_enemies.get(kind, {})
	return raw as Dictionary if raw is Dictionary else {}


static func new_enemies() -> Array[Dictionary]:
	ensure_loaded()
	var out: Array[Dictionary] = []
	for raw: Variant in _new_enemies.values():
		if raw is Dictionary:
			out.append(raw as Dictionary)
	return out


## 模型路径覆盖。key 形如 "weapon:ak47" / "character:rifleman"。
## 返回空串表示没覆盖；路径指向的资源不存在时同样返回空串（绝不让模型变成空）。
static func model_path(key: String) -> String:
	ensure_loaded()
	var raw: Variant = _models.get(key, "")
	if not (raw is String) or String(raw) == "":
		return ""
	var path := String(raw)
	if not ResourceLoader.exists(path):
		return ""
	return path


# ================================================================ 扫描与校验

static func _reset_overlays() -> void:
	_item_overrides = {}
	_new_items = {}
	_weapon_overrides = {}
	_new_weapons = {}
	_enemy_overrides = {}
	_new_enemies = {}
	_models = {}
	_chapters = []


static func _scan_dir(dir_path: String) -> void:
	var abs_dir := dir_path
	if not dir_path.begins_with("res://") and not dir_path.begins_with("user://"):
		return
	if not DirAccess.dir_exists_absolute(abs_dir):
		return
	var dir := DirAccess.open(abs_dir)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if dir.current_is_dir():
			if not name.begins_with("."):
				_scan_pack(dir_path.path_join(name), name, dir_path)
		name = dir.get_next()
	dir.list_dir_end()


static func _scan_pack(pack_dir: String, folder: String, source: String) -> void:
	var manifest_path := pack_dir.path_join(MANIFEST)
	if not FileAccess.file_exists(manifest_path):
		return
	var text := FileAccess.get_file_as_string(manifest_path)
	# 用 JSON 实例而不是 JSON.parse_string：坏包不该在 stderr 打引擎报错，
	# 它只是玩家装错的一个文件夹。
	var json := JSON.new()
	var parsed: Variant = null
	if json.parse(text) == OK:
		parsed = json.data
	if not (parsed is Dictionary):
		_packs.append({
			"id": folder, "name": folder, "version": "", "author": "",
			"description": "", "dir": pack_dir, "source": source,
			"enabled": false, "error": "dlc.json 不是合法 JSON 对象",
			"chapters": [], "content": {},
		})
		return
	var raw := parsed as Dictionary
	var id := String(raw.get("id", folder))
	var pack := {
		"id": id if id != "" else folder,
		"name": String(raw.get("name", folder)),
		"version": String(raw.get("version", "")),
		"author": String(raw.get("author", "")),
		"description": String(raw.get("description", "")),
		"dir": pack_dir,
		"source": source,
		"enabled": bool(_state.get(id, raw.get("enabled", true))),
		"error": "",
		"chapters": _sanitize_chapters(raw.get("chapters", [])),
		"content": raw.get("content", {}) if raw.get("content", {}) is Dictionary else {},
	}
	_packs.append(pack)


static func _sanitize_chapters(raw: Variant) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if not (raw is Array):
		return out
	for entry: Variant in raw as Array:
		if not (entry is Dictionary):
			continue
		var ch := (entry as Dictionary).duplicate(true)
		if String(ch.get("id", "")) == "":
			continue
		if String(ch.get("name", "")) == "":
			ch["name"] = String(ch["id"])
		out.append(ch)
	return out


## 把启用包里的 patches 合并进覆盖层。冲突时后启用的包覆盖前一个（扫描顺序即优先级）。
static func _apply() -> void:
	for pack in _packs:
		if not bool(pack.get("enabled", false)):
			continue
		# 章节：按包顺序追加，章节 id 冲突时以先出现者为准（避免同名章节把存档指到别处）。
		for raw: Variant in pack.get("chapters", []):
			if raw is Dictionary:
				var ch := raw as Dictionary
				if _find_chapter(String(ch.get("id", ""))).is_empty():
					_chapters.append(ch)
		var content: Variant = pack.get("content", {})
		if not (content is Dictionary):
			continue
		var c := content as Dictionary
		_merge_list(c.get("items", []), _new_items, true)
		_merge_list(c.get("weapons", []), _new_weapons, false)
		_merge_list(c.get("enemies", []), _new_enemies, false)
		_merge_dict(c.get("item_overrides", {}), _item_overrides)
		_merge_dict(c.get("weapon_overrides", {}), _weapon_overrides)
		_merge_dict(c.get("enemy_overrides", {}), _enemy_overrides)
		_merge_dict(c.get("models", {}), _models)


static func _merge_list(raw: Variant, into: Dictionary, item_ids: bool) -> void:
	if not (raw is Array):
		return
	for entry: Variant in raw as Array:
		if not (entry is Dictionary):
			continue
		var def := (entry as Dictionary).duplicate(true)
		var id := String(def.get("id", ""))
		if id == "":
			continue
		if item_ids:
			# 新物品必须声明 kind，否则 Items 不知道该塞进哪张表。
			if String(def.get("kind", "")) == "":
				continue
		into[id] = def


static func _merge_dict(raw: Variant, into: Dictionary) -> void:
	if not (raw is Dictionary):
		return
	for key: Variant in (raw as Dictionary).keys():
		var value: Variant = (raw as Dictionary)[key]
		if value is Dictionary:
			into[String(key)] = (value as Dictionary).duplicate(true)


# ================================================================ 启用状态

static func _read_state() -> void:
	_state = {}
	var cfg := ConfigFile.new()
	if cfg.load(STATE_PATH) != OK:
		return
	if not cfg.has_section("dlc"):
		return
	for key: String in cfg.get_section_keys("dlc"):
		_state[key] = bool(cfg.get_value("dlc", key, true))


static func _write_state() -> void:
	var cfg := ConfigFile.new()
	for key: String in _state.keys():
		cfg.set_value("dlc", key, bool(_state[key]))
	cfg.save(STATE_PATH)
