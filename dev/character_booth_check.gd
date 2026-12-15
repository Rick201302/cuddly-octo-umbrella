extends Node

## 人物展示台自检：无头下建人偶 + 面板，反复开关、缺素材降级、无玩家套用都不许崩。

const CharacterBoothScript := preload("res://scripts/ui/character_booth.gd")
const CharacterStandScript := preload("res://scripts/game/character_stand.gd")
const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")

var _fail := 0


func _expect(cond: bool, msg: String) -> void:
	if cond:
		return
	_fail += 1
	print("BOOTH: 失败 ", msg)


func _ready() -> void:
	var stand: Node3D = CharacterStandScript.new()
	stand.name = "CharacterStand"
	add_child(stand)
	stand.setup(PlayerVisualScript.default_cfg())
	_expect(stand.current_cfg() is Dictionary, "人偶初始 cfg")

	var booth: CanvasLayer = CharacterBoothScript.new()
	booth.name = "Booth"
	add_child(booth)
	booth.setup(null, stand)
	_expect(not booth.is_open(), "建好后默认关闭")

	var closed_count := [0]
	booth.closed.connect(func() -> void: closed_count[0] += 1)

	booth.open()
	_expect(booth.is_open(), "第一次 open")
	_expect(booth.get_child_count() > 0, "open 后 UI 有子节点")
	booth.close()
	_expect(not booth.is_open(), "close 后关闭")
	_expect(closed_count[0] == 1, "close 发 closed 信号")

	booth.open()
	_expect(booth.is_open(), "第二次 open 仍能打开")
	booth.close()
	_expect(not booth.is_open(), "第二次 close")
	_expect(closed_count[0] == 2, "closed 每次关闭都发")

	_expect(stand.set_body_mode("real"), "切真人（写实蒙皮兵）")
	_expect(String(stand.get("body_mode")) == "real", "模式记录为 real")
	_expect(stand.set_body_mode("classic"), "切原版（程序化方盒兵）")
	_expect(String(stand.get("body_mode")) == "classic", "模式记录为 classic")
	_expect(not stand.set_body_mode("nonsense"), "未知模式被拒绝")
	_expect(stand.set_body_mode("real"), "切回真人")

	booth.open()
	booth.apply_current_character()
	_expect(booth.is_open(), "无玩家时套用当前角色不崩")
	booth.bind_stand(stand)
	booth.close()

	# 面板不绑人偶也不能崩：main 里重建地图时才可能拿到空引用。
	var bare: CanvasLayer = CharacterBoothScript.new()
	add_child(bare)
	bare.setup(null, null)
	bare.open()
	bare.close()
	_expect(not bare.is_open(), "空人偶也能开关")

	print("BOOTH: 完成，异常=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)
