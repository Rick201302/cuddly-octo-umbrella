class_name BreachSession
extends RefCounted

## 一次渗透会话的状态：当前用户/目录/权限级 + 关卡数据（文件树、端口、进程）。
## 引擎无关：这里只有 RefCounted 和内置类型，不出现 Node。

const BreachFSScript := preload("res://addons/darkport/core/breach_core/vfs.gd")

## 关卡原始数据，reset 时重新建树用（rm 删掉的东西能靠 reset 复原）。
var level_data: Dictionary = {}

var user := "hunter"
var host := "darkport"
var home := "/home/hunter"
var cwd := "/home/hunter"
var uid := 1000

## 权限级：user / sudo / root。escalate 成功才变 root。
var priv := "user"

## 终端宽度（列），由表现层写入，只影响 ls 的排版。
var term_cols := 80
var last_code := 0

var fs: BreachFSScript

## 尚未发现的端口（scan 才加入 known_ports）——「先侦察再动手」的门槛就靠它。
var ports: Array = []
var known_ports: Array = []
var processes: Array = []
var creds: Array = []

const UNAME := "Linux darkport 5.15.0-darkport #1 SMP PREEMPT_DYNAMIC x86_64 GNU/Linux"


## 装载关卡数据。不用 static 工厂：class_name 自引用在首次 headless 运行时还没进类缓存。
func setup(data: Dictionary) -> void:
	level_data = data
	user = String(data.get("user", "hunter"))
	host = String(data.get("host", "darkport"))
	home = String(data.get("home", "/home/%s" % user))
	cwd = home
	apply_level()


## 按关卡数据重建：文件树、端口、进程、权限级、cwd 全部回到开局。
func reset() -> void:
	apply_level()
	cwd = home
	priv = "user"
	user = String(level_data.get("user", "hunter"))
	uid = 1000


## 从关卡数据装载内存状态。reset 也走这里，保证「删干净了能复原」。
func apply_level() -> void:
	fs = BreachFSScript.new(level_data.get("fs", {}))
	ports = level_data.get("ports", []).duplicate(true)
	known_ports = []
	processes = level_data.get("processes", []).duplicate(true)
	creds = level_data.get("creds", []).duplicate(true)


func prompt() -> String:
	var mark := "$" if priv != "root" else "#"
	return "%s@%s:%s%s " % [user, host, short_cwd(), mark]


func short_cwd() -> String:
	if cwd == home:
		return "~"
	if cwd.begins_with(home + "/"):
		return "~" + cwd.substr(home.length())
	return cwd


func is_root() -> bool:
	return priv == "root"


## 路径解析：相对路径按 cwd 展开。命令实现里统一走这里，不要自己拼字符串。
func resolve(path: String) -> Dictionary:
	return fs.resolve(path, cwd)


func find_process(pid: int) -> Dictionary:
	for p in processes:
		if int(p.get("pid", -1)) == pid:
			return p
	return {}
