extends RefCounted

## 模组页两个二级页共用的"导出成 .json"部分：制作配装与制作模式都走这里。
##
## 三样东西各写一遍会漂移，所以抽出来：
##   - 文件名清洗（Windows 不允许 \ / : * ? " < > |）
##   - 外层结构 {"version": 1, "presets": [ ... ]}（与模组导入一致）
##   - 系统另存为对话框的配置
##
## 不写 class_name：新脚本第一次 headless 运行时可能还没进全局类缓存。

const VERSION := 1
const ILLEGAL_CHARS := ["\\", "/", ":", "*", "?", "\"", "<", ">", "|"]


## 把显示名收成能当文件名用的字符串。全被清掉了就退回 fallback。
static func safe_file_name(raw: String, fallback := "预设") -> String:
	var out := ""
	for i in raw.length():
		var ch := raw[i]
		out += "_" if ILLEGAL_CHARS.has(ch) else ch
	var trimmed := out.strip_edges()
	if trimmed == "":
		trimmed = fallback
	return trimmed


## 没写扩展名就补 .json，首尾空白去掉。
static func normalize_path(path: String, default_ext := ".json") -> String:
	var target := path.strip_edges()
	if target == "":
		return ""
	if not target.to_lower().ends_with(default_ext):
		target += default_ext
	return target


## 导出的文件内容：和模组导入端认的结构完全一致。
static func build_payload(entries: Array) -> String:
	return JSON.stringify({"version": VERSION, "presets": entries}, "  ")


## 写文件。成功返回空串，失败返回给玩家看的错误说明。
## 目录不存在时会先建（玩家可能自己输入了一个新路径）。
static func write_entries(path: String, entries: Array) -> String:
	var target := normalize_path(path)
	if target == "":
		return "路径为空"
	var dir := target.get_base_dir()
	if dir != "" and not DirAccess.dir_exists_absolute(dir):
		DirAccess.make_dir_recursive_absolute(dir)
	var file := FileAccess.open(target, FileAccess.WRITE)
	if file == null:
		return "写入失败：%s" % target
	file.store_string(build_payload(entries))
	file.close()
	return ""


## 配置系统的"另存为"对话框：两个页面的导出按钮都调这个。
static func setup_save_dialog(dialog: FileDialog, dir: String, default_file: String,
		title: String, filter_text: String) -> void:
	dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = true
	dialog.title = title
	dialog.clear_filters()
	dialog.add_filter("*.json", filter_text)
	DirAccess.make_dir_recursive_absolute(dir)
	dialog.current_dir = ProjectSettings.globalize_path(dir)
	dialog.current_file = default_file
