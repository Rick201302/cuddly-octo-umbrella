class_name BreachFileCommands
extends RefCounted

## 文件与身份类命令。全部是纯静态函数，只吃 BreachSession，不碰引擎。
## 返回值统一：{"lines": PackedStringArray, "action": "", "code": int}
## 报错文案对齐 GNU coreutils / bash，玩家看到的就是真终端里会看到的那几行。

const BreachSessionScript := preload("res://addons/darkport/core/breach_core/session.gd")
const BreachFSScript := preload("res://addons/darkport/core/breach_core/vfs.gd")


# ------------------------------------------------------------------ 工具

static func _out(lines: Array, code: int = 0) -> Dictionary:
	var packed := PackedStringArray()
	for line in lines:
		packed.append(str(line))
	return {"lines": packed, "action": "", "code": code}


static func _err(text: String) -> Dictionary:
	return _out([text], 1)


## 拆参数：返回 {"flags": "la", "operands": PackedStringArray}
static func _parse(args: PackedStringArray) -> Dictionary:
	var flags := ""
	var operands := PackedStringArray()
	for arg in args:
		if arg.begins_with("-") and arg.length() > 1:
			flags += arg.substr(1)
		else:
			operands.append(arg)
	return {"flags": flags, "operands": operands}


## 列优先排布（真 ls 的默认行为）：尽量多列，总宽不超过终端宽度。
static func _columnize(names: PackedStringArray, cols: int) -> Array:
	var count := names.size()
	if count == 0:
		return []
	var usable := maxi(20, cols)
	for ncols in range(count, 0, -1):
		var rows := int(ceil(float(count) / float(ncols)))
		var widths: Array[int] = []
		widths.resize(ncols)
		for i in ncols:
			widths[i] = 0
		for idx in count:
			var col := int(float(idx) / float(rows))
			widths[col] = maxi(widths[col], names[idx].length() + 2)
		var total := 0
		for w in widths:
			total += w
		if total > usable and ncols > 1:
			continue
		var lines: Array = []
		for row in rows:
			var text := ""
			for col in ncols:
				var idx := col * rows + row
				if idx >= count:
					break
				var is_last := col == ncols - 1 or idx + rows >= count
				text += names[idx] if is_last else names[idx].rpad(widths[col])
			lines.append(text.strip_edges(false, true))
		return lines
	return []


static func _nlink(node: Dictionary) -> int:
	if String(node.get("type", "")) != "dir":
		return 1
	var subdirs := 0
	var children: Dictionary = node.get("children", {})
	for key in children.keys():
		if String(children[key].get("type", "")) == "dir":
			subdirs += 1
	return 2 + subdirs


static func _long_line(name: String, node: Dictionary) -> String:
	return "%s %2d %-8s %-8s %6d %s %s" % [
		BreachFSScript.mode_string(node),
		_nlink(node),
		String(node.get("owner", "root")),
		String(node.get("group", "root")),
		BreachFSScript.size_of(node),
		String(node.get("mtime", "Nov 22 17:00")),
		name,
	]


# ------------------------------------------------------------------ ls

static func cmd_ls(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var parsed := _parse(args)
	var flags := String(parsed["flags"])
	var operands: PackedStringArray = parsed["operands"]
	var show_all := flags.contains("a")
	var long_format := flags.contains("l")

	var target_path := session.cwd
	if operands.size() > 0:
		target_path = operands[operands.size() - 1]

	var res := session.resolve(target_path)
	var node: Dictionary = res["node"]
	if node.is_empty():
		return _err("ls: cannot access '%s': No such file or directory" % target_path)
	if String(node.get("type", "")) != "dir":
		# ls 给单个文件时直接打印文件名，不是报错。
		if long_format:
			return _out([_long_line(target_path, node)])
		return _out([target_path])

	var dir_path := String(res["path"])
	if not BreachFSScript.has_perm(node, session.user, BreachFSScript.PERM_READ):
		return _err("ls: cannot open directory '%s': Permission denied" % target_path)

	var names := PackedStringArray()
	if show_all:
		names.append(".")
		names.append("..")
	for name in session.fs.list_names(dir_path):
		if not show_all and name.begins_with("."):
			continue
		names.append(name)

	if long_format:
		var lines: Array = []
		var total := 0
		for name in names:
			if name == ".":
				total += _nlink(node)
			elif name == "..":
				total += _nlink(session.fs.node_at(BreachFSScript.parent_path(dir_path)))
			else:
				total += _nlink(session.fs.children_of(dir_path)[name])
		lines.append("total %d" % total)
		for name in names:
			if name == ".":
				lines.append(_long_line(".", node))
			elif name == "..":
				var parent := session.fs.node_at(BreachFSScript.parent_path(dir_path))
				lines.append(_long_line("..", parent if not parent.is_empty() else node))
			else:
				lines.append(_long_line(name, session.fs.children_of(dir_path)[name]))
		return _out(lines)

	return _out(_columnize(names, session.term_cols))


# ------------------------------------------------------------------ cd / pwd

static func cmd_cd(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var parsed := _parse(args)
	var operands: PackedStringArray = parsed["operands"]
	var target := session.home if operands.is_empty() else operands[0]
	if target == "-":
		target = session.home
	var res := session.resolve(target)
	var node: Dictionary = res["node"]
	if node.is_empty():
		return _err("bash: cd: %s: No such file or directory" % target)
	if String(node.get("type", "")) != "dir":
		return _err("bash: cd: %s: Not a directory" % target)
	if not BreachFSScript.has_perm(node, session.user, BreachFSScript.PERM_EXEC):
		return _err("bash: cd: %s: Permission denied" % target)
	session.cwd = String(res["path"])
	return _out([])


static func cmd_pwd(session: BreachSessionScript, _args: PackedStringArray) -> Dictionary:
	return _out([session.cwd])


# ------------------------------------------------------------------ cat

static func cmd_cat(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var parsed := _parse(args)
	var operands: PackedStringArray = parsed["operands"]
	if operands.is_empty():
		return _out([])
	var lines: Array = []
	var code := 0
	for operand in operands:
		var res := session.resolve(operand)
		var node: Dictionary = res["node"]
		if node.is_empty():
			lines.append("cat: %s: No such file or directory" % operand)
			code = 1
			continue
		if String(node.get("type", "")) == "dir":
			lines.append("cat: %s: Is a directory" % operand)
			code = 1
			continue
		if not BreachFSScript.has_perm(node, session.user, BreachFSScript.PERM_READ):
			lines.append("cat: %s: Permission denied" % operand)
			code = 1
			continue
		var content := String(node.get("content", ""))
		for line in content.split("\n"):
			lines.append(line)
	return _out(lines, code)


# ------------------------------------------------------------------ mkdir / touch

static func cmd_mkdir(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var parsed := _parse(args)
	var flags := String(parsed["flags"])
	var operands: PackedStringArray = parsed["operands"]
	if operands.is_empty():
		return _err("mkdir: missing operand")
	var lines: Array = []
	var code := 0
	for operand in operands:
		var err := _mkdir_one(session, operand, flags.contains("p"))
		if err != "":
			lines.append("mkdir: cannot create directory '%s': %s" % [operand, err])
			code = 1
	return _out(lines, code)


static func _mkdir_one(session: BreachSessionScript, operand: String, parents: bool) -> String:
	var full := String(session.resolve(operand)["path"])
	if not session.fs.node_at(full).is_empty():
		return "File exists"
	var parent := BreachFSScript.parent_path(full)
	if session.fs.node_at(parent).is_empty():
		if not parents:
			return "No such file or directory"
		var cur := "/"
		for seg in full.split("/", false):
			var next: String = "/" + seg if cur == "/" else cur + "/" + seg
			if session.fs.node_at(next).is_empty():
				var err := session.fs.mkdir(cur, seg, session.user)
				if err != "":
					return err
			cur = next
		return ""
	return session.fs.mkdir(parent, BreachFSScript.base_name(full), session.user)


static func cmd_touch(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var operands: PackedStringArray = _parse(args)["operands"]
	if operands.is_empty():
		return _err("touch: missing file operand")
	var lines: Array = []
	var code := 0
	for operand in operands:
		var res := session.resolve(operand)
		var full := String(res["path"])
		if not res["node"].is_empty():
			if String(res["node"].get("type", "")) == "dir":
				lines.append("touch: cannot touch '%s': Is a directory" % operand)
				code = 1
			continue
		var err := session.fs.touch(BreachFSScript.parent_path(full), BreachFSScript.base_name(full), session.user)
		if err != "":
			lines.append("touch: cannot touch '%s': %s" % [operand, err])
			code = 1
	return _out(lines, code)


# ------------------------------------------------------------------ rm / cp / mv

static func cmd_rm(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var parsed := _parse(args)
	var flags := String(parsed["flags"])
	var operands: PackedStringArray = parsed["operands"]
	var recursive := flags.contains("r") or flags.contains("R")
	var force := flags.contains("f")
	if operands.is_empty():
		if force:
			return _out([])
		return _err("rm: missing operand")
	var lines: Array = []
	var code := 0
	for operand in operands:
		var res := session.resolve(operand)
		var full := String(res["path"])
		var node: Dictionary = res["node"]
		if node.is_empty():
			if not force:
				lines.append("rm: cannot remove '%s': No such file or directory" % operand)
				code = 1
			continue
		if full == "/":
			lines.append("rm: it is dangerous to operate recursively on '/'")
			code = 1
			continue
		if String(node.get("type", "")) == "dir" and not recursive:
			lines.append("rm: cannot remove '%s': Is a directory" % operand)
			code = 1
			continue
		var err := session.fs.remove(full, session.user, recursive)
		if err != "":
			if not (force and err == "No such file or directory"):
				lines.append("rm: cannot remove '%s': %s" % [operand, err])
				code = 1
	return _out(lines, code)


static func cmd_cp(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var parsed := _parse(args)
	var recursive := String(parsed["flags"]).contains("r")
	var operands: PackedStringArray = parsed["operands"]
	if operands.size() < 2:
		return _err("cp: missing destination file operand")
	var src_operand := operands[0]
	var dst_operand := operands[1]
	var src_res := session.resolve(src_operand)
	if src_res["node"].is_empty():
		return _err("cp: cannot stat '%s': No such file or directory" % src_operand)
	if String(src_res["node"].get("type", "")) == "dir" and not recursive:
		return _err("cp: -r not specified; omitting directory '%s'" % src_operand)
	var dst_res := session.resolve(dst_operand)
	var dst_full := String(dst_res["path"])
	var dst_node: Dictionary = dst_res["node"]
	var name := BreachFSScript.base_name(String(src_res["path"]))
	if not dst_node.is_empty() and String(dst_node.get("type", "")) == "dir":
		var err := session.fs.attach(dst_full, name, session.fs.clone_child(String(src_res["path"])), session.user)
		if err != "":
			return _err("cp: cannot create '%s/%s': %s" % [dst_operand, name, err])
		return _out([])
	var err2 := session.fs.attach(
		BreachFSScript.parent_path(dst_full), BreachFSScript.base_name(dst_full),
		session.fs.clone_child(String(src_res["path"])), session.user)
	if err2 != "":
		return _err("cp: cannot create '%s': %s" % [dst_operand, err2])
	return _out([])


static func cmd_mv(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var operands: PackedStringArray = _parse(args)["operands"]
	if operands.size() < 2:
		return _err("mv: missing destination file operand")
	var src_operand := operands[0]
	var dst_operand := operands[1]
	var src_res := session.resolve(src_operand)
	if src_res["node"].is_empty():
		return _err("mv: cannot stat '%s': No such file or directory" % src_operand)
	var dst_res := session.resolve(dst_operand)
	var dst_full := String(dst_res["path"])
	var dst_node: Dictionary = dst_res["node"]
	if not dst_node.is_empty() and String(dst_node.get("type", "")) == "dir":
		dst_full = dst_full.path_join(BreachFSScript.base_name(String(src_res["path"])))
	var err := session.fs.rename(String(src_res["path"]), dst_full, session.user)
	if err != "":
		return _err("mv: cannot move '%s' to '%s': %s" % [src_operand, dst_operand, err])
	return _out([])


# ------------------------------------------------------------------ 身份

static func cmd_echo(_session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	return _out([" ".join(args)])


static func cmd_whoami(session: BreachSessionScript, _args: PackedStringArray) -> Dictionary:
	return _out([session.user])


static func cmd_id(session: BreachSessionScript, _args: PackedStringArray) -> Dictionary:
	if session.is_root():
		return _out(["uid=0(root) gid=0(root) groups=0(root)"])
	return _out(["uid=%d(%s) gid=%d(%s) groups=%d(%s)" % [
		session.uid, session.user, session.uid, session.user, session.uid, session.user]])


static func cmd_uname(session: BreachSessionScript, args: PackedStringArray) -> Dictionary:
	var flags := String(_parse(args)["flags"])
	if flags.contains("a"):
		return _out([BreachSessionScript.UNAME])
	if flags.contains("r"):
		return _out([String(BreachSessionScript.UNAME).split(" ")[2]])
	return _out(["Linux"])
