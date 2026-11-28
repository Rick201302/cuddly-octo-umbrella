class_name BreachFS
extends RefCounted

## 虚拟文件系统：内存里的假目录树，只由关卡数据构造，绝不读写本机真实磁盘。
## 这是游戏的「真」——权限位、路径解析、报错文案与 Linux 一致——不是操作系统的「真」。
##
## 节点格式（两种）：
##   目录: {"type":"dir",  "mode":493, "owner":"root", "group":"root",
##          "mtime":"Nov 22 17:00", "children":{name: node}}
##   文件: {"type":"file", "mode":420, "owner":"root", "group":"root",
##          "mtime":"Nov 22 17:00", "content":"..."}
##
## mode 用十进制写，避免八进制字面量的移植问题：493=0755 448=0700 420=0644 384=0600 0=0000

const MODE_0755 := 493
const MODE_0700 := 448
const MODE_0644 := 420
const MODE_0600 := 384
const MODE_0000 := 0

const PERM_READ := 4
const PERM_WRITE := 2
const PERM_EXEC := 1

var root: Dictionary = {}


## 直接 new(data) 建树：data 形如 {"type":"dir","children":{"etc":{...}}}
## 不用 static 工厂——class_name 自引用在首次 headless 运行时还没进类缓存。
func _init(data: Dictionary = {}) -> void:
	if data.is_empty():
		root = _dir_node("root", MODE_0755)
	else:
		root = _normalize_node(data, "root")


func _normalize_node(raw: Dictionary, fallback_owner: String) -> Dictionary:
	var kind := String(raw.get("type", "dir"))
	var node := {
		"type": kind,
		"mode": int(raw.get("mode", MODE_0755 if kind == "dir" else MODE_0644)),
		"owner": String(raw.get("owner", fallback_owner)),
		"group": String(raw.get("group", raw.get("owner", fallback_owner))),
		"mtime": String(raw.get("mtime", "Nov 22 17:00")),
	}
	if kind == "dir":
		var children := {}
		var raw_children: Dictionary = raw.get("children", {})
		for key in raw_children.keys():
			children[String(key)] = _normalize_node(raw_children[key], node["owner"])
		node["children"] = children
	else:
		node["content"] = String(raw.get("content", ""))
	return node


func _dir_node(owner: String, mode: int) -> Dictionary:
	return {
		"type": "dir", "mode": mode, "owner": owner, "group": owner,
		"mtime": "Nov 22 17:00", "children": {},
	}


func _file_node(owner: String, mode: int, content: String) -> Dictionary:
	return {
		"type": "file", "mode": mode, "owner": owner, "group": owner,
		"mtime": "Nov 22 17:00", "content": content,
	}


# ------------------------------------------------------------------ 路径

## 把任意路径解析成规范绝对路径（处理 . / .. / 相对 / 重复斜杠）。
static func normalize(path: String, cwd: String) -> String:
	if path == "":
		return cwd
	var combined := path if path.begins_with("/") else cwd.path_join(path)
	var out := PackedStringArray()
	for seg in combined.split("/", false):
		if seg == ".":
			continue
		if seg == "..":
			if out.size() > 0:
				out.remove_at(out.size() - 1)
			continue
		out.append(seg)
	return "/" + "/".join(out) if out.size() > 0 else "/"


static func parent_path(path: String) -> String:
	var idx := path.rfind("/")
	if idx <= 0:
		return "/"
	return path.substr(0, idx)


static func base_name(path: String) -> String:
	var idx := path.rfind("/")
	return path if idx < 0 else path.substr(idx + 1)


## 返回 {"path": 规范路径, "node": 节点, "error": 错误文案}；node 为空字典表示不存在。
func resolve(path: String, cwd: String) -> Dictionary:
	var full := normalize(path, cwd)
	var node := node_at(full)
	var err := ""
	if node.is_empty():
		err = "No such file or directory"
	return {"path": full, "node": node, "error": err}


func node_at(path: String) -> Dictionary:
	if path == "/" or path == "":
		return root
	var cur: Dictionary = root
	for seg in path.split("/", false):
		if String(cur.get("type", "")) != "dir":
			return {}
		var children: Dictionary = cur.get("children", {})
		if not children.has(seg):
			return {}
		cur = children[seg]
	return cur


# ------------------------------------------------------------------ 权限

## owner 位命中就用 owner 位，否则用 other 位；root 一律放行。
## 这是简化模型（不模拟 setgid/ACL/group 成员），但足以产生真实的 Permission denied。
static func has_perm(node: Dictionary, who: String, perm: int) -> bool:
	if node.is_empty():
		return false
	if who == "root":
		return true
	var mode := int(node.get("mode", 0))
	var bits: int = mode & 7
	if String(node.get("owner", "root")) == who:
		bits = (mode >> 6) & 7
	return (bits & perm) != 0


static func mode_string(node: Dictionary) -> String:
	var is_dir := String(node.get("type", "file")) == "dir"
	var text := "d" if is_dir else "-"
	var mode := int(node.get("mode", 0))
	for shift in [6, 3, 0]:
		var bits: int = (mode >> int(shift)) & 7
		text += "r" if (bits & PERM_READ) != 0 else "-"
		text += "w" if (bits & PERM_WRITE) != 0 else "-"
		text += "x" if (bits & PERM_EXEC) != 0 else "-"
	return text


# ------------------------------------------------------------------ 读

## 目录项名字，已排序（模拟 ls 的字典序）。
func list_names(path: String) -> PackedStringArray:
	var node := node_at(path)
	if String(node.get("type", "")) != "dir":
		return PackedStringArray()
	var names := PackedStringArray()
	var children: Dictionary = node.get("children", {})
	for key in children.keys():
		names.append(String(key))
	names.sort()
	return names


func children_of(path: String) -> Dictionary:
	return node_at(path).get("children", {})


static func size_of(node: Dictionary) -> int:
	if String(node.get("type", "")) == "dir":
		# 目录显示 4096 与真 ext4 一致；空子目录也一样。
		return 4096
	return String(node.get("content", "")).length()


# ------------------------------------------------------------------ 写

## 在 dir_path 下建目录。返回 "" 表示成功，否则是错误文案。
func mkdir(dir_path: String, name: String, who: String) -> String:
	var parent := node_at(dir_path)
	if parent.is_empty():
		return "No such file or directory"
	if String(parent.get("type", "")) != "dir":
		return "Not a directory"
	if not has_perm(parent, who, PERM_WRITE):
		return "Permission denied"
	var children: Dictionary = parent["children"]
	if children.has(name):
		return "File exists"
	children[name] = _dir_node(who, MODE_0755)
	return ""


## 创建空文件；已存在则只刷新 mtime（与 touch 行为一致）。
func touch(dir_path: String, name: String, who: String) -> String:
	var parent := node_at(dir_path)
	if parent.is_empty():
		return "No such file or directory"
	if not has_perm(parent, who, PERM_WRITE):
		return "Permission denied"
	var children: Dictionary = parent["children"]
	if children.has(name):
		children[name]["mtime"] = "Nov 22 17:00"
		return ""
	children[name] = _file_node(who, MODE_0644, "")
	return ""


func write_file(dir_path: String, name: String, who: String, content: String) -> String:
	var parent := node_at(dir_path)
	if parent.is_empty():
		return "No such file or directory"
	if not has_perm(parent, who, PERM_WRITE):
		return "Permission denied"
	var children: Dictionary = parent["children"]
	if children.has(name):
		var node: Dictionary = children[name]
		if String(node.get("type", "")) != "file":
			return "Is a directory"
		if not has_perm(node, who, PERM_WRITE):
			return "Permission denied"
		node["content"] = content
		return ""
	children[name] = _file_node(who, MODE_0644, content)
	return ""


## 删一个条目。recursive 对应 rm -r；目录非空且不递归时返回 "Is a directory"。
func remove(full_path: String, who: String, recursive: bool) -> String:
	if full_path == "/":
		return "Operation not permitted"
	var node := node_at(full_path)
	if node.is_empty():
		return "No such file or directory"
	var parent_path_value := parent_path(full_path)
	var parent := node_at(parent_path_value)
	if parent.is_empty() or String(parent.get("type", "")) != "dir":
		return "Not a directory"
	if not has_perm(parent, who, PERM_WRITE):
		return "Permission denied"
	var is_dir := String(node.get("type", "")) == "dir"
	# 与真 rm 一致：目录要 -r，不带 -r 直接报 Is a directory（不是 Directory not empty）。
	if is_dir and not recursive:
		return "Is a directory"
	var children: Dictionary = parent["children"]
	children.erase(base_name(full_path))
	return ""


func rename(from_path: String, to_path: String, who: String) -> String:
	var node := node_at(from_path)
	if node.is_empty():
		return "No such file or directory"
	var from_parent_path := parent_path(from_path)
	var to_parent_path := parent_path(to_path)
	var from_parent := node_at(from_parent_path)
	var to_parent := node_at(to_parent_path)
	if from_parent.is_empty() or to_parent.is_empty():
		return "No such file or directory"
	if String(to_parent.get("type", "")) != "dir":
		return "Not a directory"
	if not has_perm(from_parent, who, PERM_WRITE) or not has_perm(to_parent, who, PERM_WRITE):
		return "Permission denied"
	to_parent["children"][base_name(to_path)] = node
	from_parent["children"].erase(base_name(from_path))
	return ""


## 深拷贝一个节点子树（cp -r 用）。
func clone_child(full_path: String) -> Dictionary:
	var node := node_at(full_path)
	if node.is_empty():
		return {}
	var copy := node.duplicate(true)
	return copy


func attach(dir_path: String, name: String, node: Dictionary, who: String) -> String:
	var parent := node_at(dir_path)
	if parent.is_empty():
		return "No such file or directory"
	if String(parent.get("type", "")) != "dir":
		return "Not a directory"
	if not has_perm(parent, who, PERM_WRITE):
		return "Permission denied"
	parent["children"][name] = node
	return ""
