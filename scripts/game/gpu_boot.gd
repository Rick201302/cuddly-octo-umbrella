extends Node

## 显卡自检 + GPU 加速总入口（autoload）。
##
## 这个项目从第一天就是 Forward+ / Vulkan，但"引擎用的是 GPU"和"玩家真的跑在独显上"
## 是两件事：笔记本双显卡默认可能把 exe 分给核显，甚至个别机器回落到软件光栅
## （llvmpipe / SwiftShader），此时 SDFGI、体积雾全部会变成个位数帧。
##
## 这里做三件事：
##  1) 启动时读取真实的渲染后端、显卡型号、驱动版本，写进 GameState 供设置页显示；
##  2) 识别软件渲染器，在控制台与设置页明确报警，而不是让玩家对着 8fps 猜；
##  3) 提供"指定显卡 / 强制独显"重启能力（--gpu-index，Windows 显卡首选项）。
##
## 只读探测，不改任何画面参数；真正的光影开关在 LightControl / GameState。

## 软件光栅的关键字：命中任意一个说明没吃到硬件 GPU。
const SOFTWARE_HINTS := [
	"llvmpipe", "swiftshader", "softpipe", "software", "basic render",
	"microsoft basic", "gdi generic", "mesa offscreen",
]


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_detect()


func _detect() -> void:
	var adapter := ""
	var vendor := ""
	var api := ""
	# headless（CI / 单元测试）下没有渲染设备，get_video_adapter_name 返回空串。
	if DisplayServer.get_name() != "headless":
		adapter = RenderingServer.get_video_adapter_name()
		vendor = RenderingServer.get_video_adapter_vendor()
		api = RenderingServer.get_video_adapter_api_version()
	GameState.gpu_adapter = adapter
	GameState.gpu_vendor = vendor
	GameState.gpu_api = api
	GameState.gpu_software = _is_software(adapter)
	GameState.gpu_index = _index_from_cmdline()
	print("GPU: adapter=%s | vendor=%s | api=%s | index=%d | software=%s" % [
		adapter if adapter != "" else "(none)",
		vendor if vendor != "" else "(none)",
		api if api != "" else "(none)",
		GameState.gpu_index,
		str(GameState.gpu_software),
	])
	if GameState.gpu_software:
		push_warning("GPU: 检测到软件渲染器（%s），高级光影会严重掉帧。" % adapter)
		print("GPU: 软件渲染！请安装显卡驱动，或在设置里指定独立显卡后重启。")
		# 默认画质是"视觉优先"，软件光栅扛不住：这里是唯一一处就地降级，
		# 且只改运行期内存值、不写 settings.cfg——换好显卡后不用再去设置里改回来。
		GameState.quality_level = 0
		GameState.shadow_quality = 0
		GameState.gi_mode = 0
		GameState.fog_quality = 0
		GameState.aa_mode = 0
		GameState.gpu_accel = false


func _is_software(adapter: String) -> bool:
	var lower := adapter.to_lower()
	if lower.strip_edges() == "":
		return false
	for hint in SOFTWARE_HINTS:
		if lower.contains(hint):
			return true
	return false


## 当前进程是否通过 --gpu-index 启动：设置页要把「自动」和具体序号区分开。
func _index_from_cmdline() -> int:
	var args := OS.get_cmdline_args()
	for i in args.size():
		var arg := String(args[i])
		if arg.begins_with("--gpu-index="):
			return int(arg.trim_prefix("--gpu-index="))
		if arg == "--gpu-index" and i + 1 < args.size():
			return int(args[i + 1])
	return -1


## 设置页的「显卡」描述：型号 + 后端 + 是否软件渲染。
func describe() -> String:
	if DisplayServer.get_name() == "headless":
		return "无渲染设备（headless）"
	var name := GameState.gpu_adapter
	if name.strip_edges() == "":
		name = "未知显卡"
	var text := name
	if GameState.gpu_api != "":
		text += "（Vulkan %s）" % GameState.gpu_api
	if GameState.gpu_software:
		text += "  ⚠ 软件渲染"
	return text


## 用指定显卡重启游戏。index < 0 表示交给系统选。
## prefer_high_performance=true 时先写 Windows 的显卡首选项（HKCU，只影响本 exe）。
## 返回空串表示已发起重启；否则返回给玩家看的失败原因。
func restart_with_gpu(index: int, prefer_high_performance := false) -> String:
	if OS.has_feature("editor"):
		return "编辑器里不支持重启换卡：请用命令行 --gpu-index N 启动"
	if OS.get_name() != "Windows":
		return "当前系统不支持自动切换显卡"
	if prefer_high_performance:
		var err := _write_high_performance_preference()
		if err != "":
			return err
	var exe := OS.get_executable_path()
	if exe.strip_edges() == "" or not FileAccess.file_exists(exe):
		return "找不到游戏可执行文件，无法重启"
	var args := PackedStringArray()
	if index >= 0:
		args = PackedStringArray(["--gpu-index", str(index)])
	var pid := OS.create_process(exe, args)
	if pid <= 0:
		return "启动新进程失败（可能被安全软件拦截）"
	GameState.set_graphics_option("gpu_index", index)
	get_tree().quit()
	return ""


## 写入 Windows「图形设置 → 高性能」的等价项：
## HKCU\Software\Microsoft\DirectX\UserGpuPreferences 的 <exe 全路径> = "GpuPreference=2;"
## 只影响当前用户、只针对本 exe；值 0 表示"让 Windows 决定"。
func _write_high_performance_preference() -> String:
	var exe := OS.get_executable_path().replace("/", "\\")
	var output: Array = []
	var code := OS.execute("reg", [
		"add", "HKCU\\Software\\Microsoft\\DirectX\\UserGpuPreferences",
		"/v", exe, "/t", "REG_SZ", "/d", "GpuPreference=2;", "/f",
	], output, true)
	if code != 0:
		return "写入显卡首选项失败（错误码 %d），可在 Windows 图形设置里手动指定" % code
	return ""
