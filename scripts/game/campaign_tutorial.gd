class_name CampaignTutorial
extends Node

## 章节提示：tips 多为操作说明/非必要解释，setup 后不再自动按时弹横幅。
## 需要时可由调用方显式调用 show_tip(index) 单条展示。

var hud: Node = null
var tips: Array = []
var elapsed := 0.0
var running := false
var _shown: Dictionary = {}


func setup(hud_ref: Node, tip_list: Array) -> void:
	hud = hud_ref
	tips = tip_list.duplicate(true)
	elapsed = 0.0
	running = false
	_shown.clear()


func stop() -> void:
	running = false


## 显式展示第 index 条提示；自动计时展示已关闭，只能由调用方主动触发。
func show_tip(index: int) -> void:
	if index < 0 or index >= tips.size():
		return
	var text := String((tips[index] as Dictionary).get("text", ""))
	if text != "" and is_instance_valid(hud) and hud.has_method("show_banner"):
		_shown[index] = true
		hud.show_banner(text, 4.5)


func _process(_delta: float) -> void:
	if not running:
		return
