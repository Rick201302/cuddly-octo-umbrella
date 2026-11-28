extends Node

## 线程模型自检：打印 CPU 核数、物理是否独立线程、渲染线程模型。
## 用法: godot --headless --path . res://dev/thread_check.tscn

func _ready() -> void:
	print("THREAD: 逻辑核数=%d" % OS.get_processor_count())
	print("THREAD: 物理独立线程=%s" % str(ProjectSettings.get_setting(
		"physics/3d/run_on_separate_thread", false)))
	print("THREAD: 渲染线程模型=%s（0=单线程 1=多线程）" % str(ProjectSettings.get_setting(
		"rendering/driver/threads/thread_model", 1)))
	print("THREAD: 渲染工作线程=%s" % str(ProjectSettings.get_setting(
		"rendering/driver/threads/worker_threads", 0)))
	print("THREAD: 音频驱动=%s" % str(ProjectSettings.get_setting(
		"audio/driver/driver", "")))
	get_tree().quit(0)
