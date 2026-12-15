extends Node3D

## 训练场里的静态展示人偶：只摆一具模型给人看，不参与战斗。
##
## 身体走玩家那套 PlayerVisual（骨架 + 蒙皮 + 装备叠加），因此和玩家/敌人
## 是同一份外观代码。body_mode：
##   "real"    写实蒙皮兵（soldier_body.glb + 骨架），和现在游戏里的人物一致；
##   "classic" 老式程序化方盒兵（建模器自己搭的方块身体），给老玩家看原版。
##
## 三条硬约束：
##   1) 绝对不动：不写 _process，建完调一次 animate_locomotion(0,0,0) 定住双腿；
##   2) 不参与战斗：不进 enemies 组、没有碰撞体（不是 CollisionObject3D），射线打不中；
##   3) 朝向由外部 placer 设 rotation.y，_rebuild 不碰自身 transform。

const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const ItemsScript := preload("res://scripts/game/items.gd")
## "real" = 写实蒙皮兵（soldier_body.glb）；"classic" = 老式程序化方盒兵。
var body_mode := "real"
## 展示台要不要枪：兵体的手臂姿势是按持枪算的，藏了枪就成了空手端着，
## 所以默认显示；想拍空手照再置 false。
var show_gun := true

var _cfg: Dictionary = {}


## 展示台的默认配装：空 cfg 会让兵体裸露躯干（真人模型更是一颗光头），
## 所以开局就穿一套常规装备，玩家再在面板里换。
static func default_showcase_cfg() -> Dictionary:
	var cfg: Dictionary = PlayerVisualScript.default_cfg()
	cfg["armor_parts"] = ItemsScript.carrier_parts("carrier_assault")
	cfg["armor_level"] = int(ItemsScript.plate("plate_composite").get("legacy_level", 0))
	var helmet: Dictionary = ItemsScript.helmet_def("helmet_fast")
	var helmet_parts: Variant = helmet.get("parts", [])
	cfg["helmet_parts"] = helmet_parts if helmet_parts is Array else []
	cfg["helmet_level"] = 1 if (helmet_parts is Array and not (helmet_parts as Array).is_empty()) else 0
	cfg["rig_id"] = "rig_light"
	return cfg


func setup(cfg_in: Dictionary) -> void:
	_cfg = cfg_in
	_rebuild()


func apply_cfg(cfg_in: Dictionary) -> void:
	_cfg = cfg_in
	_rebuild()


## 切身体来源；未知模式返回 false，模式与当前模型都保持原样。
func set_body_mode(mode: String) -> bool:
	if mode != "real" and mode != "classic":
		return false
	body_mode = mode
	_rebuild()
	return true


func current_cfg() -> Dictionary:
	return _cfg


func _rebuild() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	var pvis = PlayerVisualScript.new()
	pvis.name = "StandBody"
	pvis.procedural_body = body_mode == "classic"
	add_child(pvis)
	pvis.build(_cfg)
	pvis.set_first_person(false)
	pvis.set_layers(1)
	if not show_gun and pvis.gun != null:
		pvis.gun.visible = false
	# 静态姿势：零速零相位摆一次腿，之后没有任何东西再改骨架。
	# rig 可能为 null（骨架建失败），此时跳过，模型保持绑定姿势。
	if pvis.rig != null:
		pvis.rig.animate_locomotion(0.0, 0.0, 0.0)
