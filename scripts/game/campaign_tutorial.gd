class_name CampaignTutorial
extends Node

## 章节教学：按章节数据里的 tips.at 秒数弹 HUD 横幅，每条只弹一次。
## 不做阻塞、不做检测——战役表里「是否强制」默认否，这里只负责提示。

var hud: Node = null
var tips: Array = []
var elapsed := 0.0
var running := false
var _shown: Dictionary = {}


func setup(hud_ref: Node, tip_list: Array) -> void:
	hud = hud_ref
	tips = tip_list.duplicate(true)
	elapsed = 0.0
	running = true
	_shown.clear()


func stop() -> void:
	running = false


func _process(delta: float) -> void:
	if not running:
		return
	elapsed += delta
	for i in tips.size():
		if _shown.has(i):
			continue
		var tip: Dictionary = tips[i]
		if elapsed < float(tip.get("at", 0.0)):
			continue
		_shown[i] = true
		var text := String(tip.get("text", ""))
		if text != "" and is_instance_valid(hud) and hud.has_method("show_banner"):
			hud.show_banner(text, 4.5)
