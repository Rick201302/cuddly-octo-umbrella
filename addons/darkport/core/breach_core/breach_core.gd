class_name BreachCore
extends RefCounted

## 引擎无关的规则层入口：吃一行命令，吐输出行。
## 这里只允许 RefCounted / 内置类型，不许出现 Node、get_node、@onready。
##
## execute() 返回 {"lines": PackedStringArray, "action": String, "code": int}
## action 为空表示普通输出；"clear" 表示让表现层清屏。

const BreachSessionScript := preload("res://addons/darkport/core/breach_core/session.gd")
const BreachFileCommandsScript := preload("res://addons/darkport/core/breach_core/commands/files.gd")

## 命令表：id -> {usage, brief}。help 与 Tab 补全都从这里生成，不手敲两份。
const COMMANDS := {
	"cat": {"usage": "cat <文件>...", "brief": "输出文件内容"},
	"cd": {"usage": "cd [目录]", "brief": "切换目录（不带参数回 home）"},
	"clear": {"usage": "clear", "brief": "清屏"},
	"cp": {"usage": "cp [-r] <源> <目标>", "brief": "复制文件或目录"},
	"echo": {"usage": "echo <文本>", "brief": "原样回显"},
	"help": {"usage": "help", "brief": "显示这份帮助"},
	"id": {"usage": "id", "brief": "当前用户与属组"},
	"ls": {"usage": "ls [-l] [-a] [路径]", "brief": "列出目录内容"},
	"mkdir": {"usage": "mkdir [-p] <目录>", "brief": "建目录"},
	"mv": {"usage": "mv <源> <目标>", "brief": "移动或改名"},
	"pwd": {"usage": "pwd", "brief": "打印当前目录"},
	"reset": {"usage": "reset", "brief": "把本关状态恢复到开局（无副作用）"},
	"rm": {"usage": "rm [-r] [-f] <路径>...", "brief": "删除文件或目录"},
	"touch": {"usage": "touch <文件>...", "brief": "建空文件或刷新时间"},
	"uname": {"usage": "uname [-a|-r]", "brief": "内核与系统信息"},
	"whoami": {"usage": "whoami", "brief": "当前用户名"},
}

var session
var _history: PackedStringArray = PackedStringArray()


func _init(level: Dictionary = {}) -> void:
	session = BreachSessionScript.new()
	session.setup(level if not level.is_empty() else default_level())


# ------------------------------------------------------------------ 对外

func prompt() -> String:
	return session.prompt()


func completion() -> PackedStringArray:
	var names := PackedStringArray()
	for key in COMMANDS.keys():
		names.append(String(key))
	names.sort()
	return names


func set_term_cols(cols: int) -> void:
	session.term_cols = maxi(20, cols)


## 主入口：一行命令 → 输出。
func execute(raw: String) -> Dictionary:
	var tokens := _tokenize(raw)
	if tokens.is_empty():
		return _out([], 0)
	var cmd := tokens[0]
	var args := tokens.slice(1)
	if cmd != "reset":
		_history.append(raw)

	var res: Dictionary
	match cmd:
		"help":
			res = _out(_help_lines(), 0)
		"clear":
			res = {"lines": PackedStringArray(), "action": "clear", "code": 0}
		"reset":
			session.reset()
			res = _out(["会话已恢复到本关开局状态。"], 0)
		"ls":
			res = BreachFileCommandsScript.cmd_ls(session, args)
		"cd":
			res = BreachFileCommandsScript.cmd_cd(session, args)
		"pwd":
			res = BreachFileCommandsScript.cmd_pwd(session, args)
		"cat":
			res = BreachFileCommandsScript.cmd_cat(session, args)
		"mkdir":
			res = BreachFileCommandsScript.cmd_mkdir(session, args)
		"touch":
			res = BreachFileCommandsScript.cmd_touch(session, args)
		"rm":
			res = BreachFileCommandsScript.cmd_rm(session, args)
		"cp":
			res = BreachFileCommandsScript.cmd_cp(session, args)
		"mv":
			res = BreachFileCommandsScript.cmd_mv(session, args)
		"echo":
			res = BreachFileCommandsScript.cmd_echo(session, args)
		"whoami":
			res = BreachFileCommandsScript.cmd_whoami(session, args)
		"id":
			res = BreachFileCommandsScript.cmd_id(session, args)
		"uname":
			res = BreachFileCommandsScript.cmd_uname(session, args)
		_:
			# 与真 bash 的报错文案一致
			res = _out(["bash: %s: command not found" % cmd], 127)

	session.last_code = int(res.get("code", 0))
	return res


# ------------------------------------------------------------------ 内部

func _out(lines: Array, code: int = 0) -> Dictionary:
	var packed := PackedStringArray()
	for line in lines:
		packed.append(str(line))
	return {"lines": packed, "action": "", "code": code}


func _help_lines() -> Array:
	var lines: Array = ["Darkport shell, 可用命令："]
	var names := completion()
	for name in names:
		var info: Dictionary = COMMANDS[name]
		lines.append("  %s %s" % [String(info["usage"]).rpad(26), String(info["brief"])])
	return lines


## 简易分词：支持双引号包住带空格的参数，其余按空白切分。
static func _tokenize(raw: String) -> PackedStringArray:
	var out := PackedStringArray()
	var cur := ""
	var in_quote := false
	for i in raw.length():
		var ch := raw[i]
		if ch == "\"":
			in_quote = not in_quote
			continue
		if not in_quote and (ch == " " or ch == "\t"):
			if cur != "":
				out.append(cur)
				cur = ""
			continue
		cur += ch
	if cur != "":
		out.append(cur)
	return out


# ------------------------------------------------------------------ 缺省关卡

## 没给关卡数据时的最小可用环境（自检与脱离关卡试命令用）。
## 真实关卡走 data/levels/*.json，由表现层读文件后传进来——core 不碰 FileAccess。
static func default_level() -> Dictionary:
	return {
		"id": "sandbox",
		"host": "darkport",
		"user": "hunter",
		"home": "/home/hunter",
		"fs": {
			"type": "dir", "mode": 493, "owner": "root",
			"children": {
				"etc": {"type": "dir", "mode": 493, "owner": "root", "children": {
					"passwd": {"type": "file", "mode": 420, "owner": "root",
						"content": "root:x:0:0:root:/root:/bin/bash\nhunter:x:1000:1000::/home/hunter:/bin/bash"},
					"shadow": {"type": "file", "mode": 0, "owner": "root",
						"content": "root:$6$Xk9p$...:19000:0:99999:7:::"},
				}},
				"home": {"type": "dir", "mode": 493, "owner": "root", "children": {
					"hunter": {"type": "dir", "mode": 493, "owner": "hunter", "children": {
						"notes.txt": {"type": "file", "mode": 420, "owner": "hunter",
							"content": "内部中继机。别留痕。"},
					}},
				}},
			},
		},
		"ports": [{"port": 22, "service": "ssh", "state": "open"}],
		"processes": [{"pid": 1, "user": "root", "cmd": "init"}],
		"creds": [],
	}
