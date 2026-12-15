extends VBoxContainer

## RAVEN 终端里每个软件（App）的基类：标题由窗口画，内容区由子类在 build() 里填。
## 子类只碰自己的内容，不管窗口、任务栏、开关机。

var host: Node


## host 是 TerminalDesktop，子类需要读存档/跳场景时从它拿。
func setup(host_ref: Node) -> void:
	host = host_ref
	add_theme_constant_override("separation", 8)
	_build()


func _build() -> void:
	pass
