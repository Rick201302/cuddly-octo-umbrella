extends Node

## 终端接入自检（headless）：
##   godot --headless --path D:\deepseek\AI_NAS\TacticalStrike res://dev/terminal_check.tscn
## 预期：TERMINAL: PASS n/n
##
## 覆盖三件事：
##   1) addons/darkport 副本没被手改、也没落后于 Darkport 源（跨项目时比对源哈希）
##   2) Overlay 能开关，打开时冻结玩家、关闭时恢复，GameState 标记正确
##   3) 规则层在游戏进程里真的能跑（ls 有输出、无权限被拒）

const OverlayScript := preload("res://scripts/ui/terminal_overlay.gd")
const PropScript := preload("res://scripts/game/terminal_prop.gd")
const BreachCoreScript := preload("res://addons/darkport/core/breach_core/breach_core.gd")

const ManifestPath := "res://addons/darkport/GENERATED.txt"
const LevelPath := "res://addons/darkport/core/breach_core/data/levels/relay_01.json"
## 只在开发机上可读；导出的游戏里读不到，校验会自动降级。
const SourceRoot := "D:/deepseek/AI_NAS/Darkport/"

var _fails: Array[String] = []
var _checks := 0


func _ready() -> void:
	_check_manifest()
	_check_overlay()
	_check_core_semantics()
	_check_prop()
	_finish()


# ------------------------------------------------------------------ 副本一致性

func _check_manifest() -> void:
	if not FileAccess.file_exists(ManifestPath):
		_ok(false, "GENERATED.txt 存在（先跑 tools/sync_darkport.ps1）")
		return
	_ok(true, "GENERATED.txt 存在")

	var text := FileAccess.get_file_as_string(ManifestPath)
	var rows := 0
	var bad_copy := 0
	var stale := 0
	var cross_checked := 0
	for line in text.split("\n"):
		var row := String(line).strip_edges()
		if row == "" or row.begins_with("#"):
			continue
		var parts := row.split("\t")
		if parts.size() < 3:
			continue
		rows += 1
		var rel := parts[0]
		var src_hash := parts[1]
		var dst_hash := parts[2]
		var copy_path := "res://addons/darkport/" + rel
		if _sha256(copy_path) != dst_hash:
			bad_copy += 1
			printerr("TERMINAL: 副本被手改 → %s" % rel)
		var source_path := SourceRoot + rel
		if FileAccess.file_exists(source_path):
			cross_checked += 1
			if _sha256(source_path) != src_hash:
				stale += 1
				printerr("TERMINAL: 副本落后于 Darkport 源 → %s（重跑 sync_darkport.ps1）" % rel)

	_ok(rows >= 8, "manifest 覆盖 %d 个文件" % rows)
	_ok(bad_copy == 0, "副本未被手改")
	if cross_checked > 0:
		_ok(stale == 0, "副本与 Darkport 源一致（比对 %d 个）" % cross_checked)


# ------------------------------------------------------------------ Overlay

func _check_overlay() -> void:
	var stub := Node.new()
	stub.name = "StubPlayer"
	add_child(stub)
	# 打开前显式开启处理，关闭后才能验证"恢复成打开前的样子"。
	stub.set_process(true)
	stub.set_physics_process(true)

	var overlay = OverlayScript.new()
	overlay.name = "TerminalOverlay"
	add_child(overlay)
	overlay.setup(stub, null)

	_ok(not overlay.is_open(), "初始关闭")
	overlay.open()
	_ok(overlay.is_open(), "open() 后打开")
	_ok(GameState.terminal_open, "GameState.terminal_open 为真")
	_ok(not stub.is_processing(), "打开时冻结玩家")
	_ok(not stub.is_physics_processing(), "打开时冻结玩家物理")

	var ls: PackedStringArray = overlay.submit_line("ls")
	_ok(_has(ls, "notes.txt"), "终端里 ls 能列出 notes.txt")
	_ok(_find(overlay.submit_line("cat /etc/shadow"), "Permission denied") != "", "cat 无权限被拒")
	_ok(_find(overlay.submit_line("nope"), "command not found") != "", "未知命令文案")

	overlay.close()
	_ok(not overlay.is_open(), "close() 后关闭")
	_ok(stub.is_processing(), "关闭后恢复玩家")
	_ok(not GameState.terminal_open, "GameState 复位")

	stub.queue_free()
	overlay.queue_free()


# ------------------------------------------------------------------ 规则层

func _check_core_semantics() -> void:
	var core = BreachCoreScript.new(_load_level())
	_ok(core.prompt() == "hunter@relay-01:~$ ", "提示符带关卡主机名")
	_ok(_find(_run(core, "ls -l"), "total ") != "", "ls -l 有 total 行")
	_ok(_find(_run(core, "ls -l"), "-rw-r--r--") != "", "ls -l 输出文件权限串")
	_ok(_run(core, "cd /etc").is_empty(), "cd 到 /etc")
	_ok(_find(_run(core, "cat passwd"), "admin:x:1001") != "", "读到 passwd")
	_ok(_find(_run(core, "cd /home/admin"), "Permission denied") != "", "cd 无执行权限被拒")
	_ok(_find(_run(core, "rm /srv"), "Is a directory") != "", "rm 目录不带 -r 报错")
	core.execute("reset")
	_ok(_has(_run(core, "ls"), "notes.txt"), "reset 恢复")


func _check_prop() -> void:
	var prop = PropScript.new()
	prop.name = "ProbeTerminal"
	add_child(prop)
	_ok(is_equal_approx(prop.interact_radius(), 2.6), "机柜交互半径 2.6")
	_ok(prop.is_in_group("terminal_prop"), "机柜在 terminal_prop 组")
	prop.queue_free()


# ------------------------------------------------------------------ 工具

func _load_level() -> Dictionary:
	if not FileAccess.file_exists(LevelPath):
		push_error("TERMINAL: 找不到 %s（先跑 sync_darkport.ps1）" % LevelPath)
		return {}
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(LevelPath))
	return parsed if parsed is Dictionary else {}


func _sha256(path: String) -> String:
	if not FileAccess.file_exists(path):
		return "missing"
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(FileAccess.get_file_as_bytes(path))
	return ctx.finish().hex_encode()


func _run(core, cmd: String) -> PackedStringArray:
	return core.execute(cmd).get("lines", PackedStringArray())


func _has(lines: PackedStringArray, needle: String) -> bool:
	for line in lines:
		for token in String(line).split(" ", false):
			if token == needle:
				return true
	return false


func _find(lines: PackedStringArray, needle: String) -> String:
	for line in lines:
		if String(line).contains(needle):
			return String(line)
	return ""


func _ok(cond: bool, name: String) -> void:
	_checks += 1
	if not cond:
		_fails.append(name)
		printerr("TERMINAL: FAIL: %s" % name)


func _finish() -> void:
	if _fails.is_empty():
		print("TERMINAL: PASS %d/%d" % [_checks, _checks])
		get_tree().quit(0)
	else:
		print("TERMINAL: FAIL %d/%d" % [_fails.size(), _checks])
		get_tree().quit(1)
