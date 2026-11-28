extends RefCounted

## 自定义地图布局读写：user://maps/<名称>.json。
## 布局由 dev/map_editor.gd 生成，GridMapBuilder 读取后建图。
## 不写 class_name：新脚本首次 headless 运行时可能还没进类缓存。

const DIR := "user://maps"
## 内置预设地图：随项目分发，部署台下拉可见，但不能在编辑器里删除。
const PRESET_DIR := "res://assets/maps/presets"
const DEFAULT_NAME := "custom"


static func ensure_dir() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


## 只保留字母、数字、中文、下划线和连字符，避免路径注入与跨平台非法字符。
static func sanitize_name(raw: String) -> String:
	var out := ""
	for i in raw.length():
		var code := raw.unicode_at(i)
		var ok := (code >= 48 and code <= 57) \
			or (code >= 65 and code <= 90) \
			or (code >= 97 and code <= 122) \
			or code == 95 or code == 45 \
			or (code >= 0x4e00 and code <= 0x9fa5)
		if ok:
			out += raw.substr(i, 1)
	return out if out != "" else DEFAULT_NAME


static func path_for(name: String) -> String:
	return "%s/%s.json" % [DIR, sanitize_name(name)]


static func preset_path(name: String) -> String:
	return "%s/%s.json" % [PRESET_DIR, sanitize_name(name)]


static func is_preset(name: String) -> bool:
	return FileAccess.file_exists(preset_path(name))


static func has_named(name: String) -> bool:
	return FileAccess.file_exists(path_for(name)) or is_preset(name)


## 写命名布局；失败返回 false 并 push_warning，不抛异常。
static func save_named(layout: Dictionary, name: String) -> bool:
	ensure_dir()
	var f := FileAccess.open(path_for(name), FileAccess.WRITE)
	if f == null:
		push_warning("MAP_STORE: 无法写入 %s" % path_for(name))
		return false
	f.store_string(JSON.stringify(layout, "\t"))
	f.close()
	return true


## 读命名布局：先找用户目录，再找内置预设；格式不对返回空字典。
static func load_named(name: String) -> Dictionary:
	var path := path_for(name)
	if not FileAccess.file_exists(path):
		path = preset_path(name)
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var data = JSON.parse_string(f.get_as_text())
	f.close()
	return data if data is Dictionary else {}


## 只删用户目录里的地图；内置预设不可删除。
static func delete_named(name: String) -> bool:
	var path := path_for(name)
	if not FileAccess.file_exists(path):
		return false
	var dir := DirAccess.open(DIR)
	if dir == null:
		return false
	return dir.remove(path.get_file()) == OK


## 已保存的地图名，按字母序；同名文件只算一次。
static func list_names() -> Array[String]:
	var out: Array[String] = []
	for dir_path in [DIR, PRESET_DIR]:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		dir.list_dir_begin()
		var file := dir.get_next()
		while file != "":
			if not dir.current_is_dir() and file.ends_with(".json"):
				var n := file.get_basename()
				if not out.has(n):
					out.append(n)
			file = dir.get_next()
		dir.list_dir_end()
	out.sort()
	return out
