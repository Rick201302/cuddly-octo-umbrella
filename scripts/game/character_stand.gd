extends StaticBody3D

## 训练场里的展示人偶：摆一具模型给人看，也能直接开枪试甲。
##
## 身体走玩家那套 PlayerVisual（骨架 + 蒙皮 + 装备叠加），因此和玩家/敌人
## 是同一份外观代码。body_mode：
##   "real"    写实蒙皮兵（soldier_body.glb + 骨架），和现在游戏里的人物一致；
##   "classic" 老式程序化方盒兵（建模器自己搭的方块身体），给老玩家看原版。
##
## 射击管线与试炼靶同源：碰撞胶囊挂根节点（layer 4），Loadout 按当前 cfg 的
## 护甲字段同步，weapon_controller 先判部位再按 block_chance 概率挡下，
## 未挡下走 take_hit 的部位倍率（镜像 enemy.gd）。命中即倒、1.6 秒复位。
##
## 三条硬约束：
##   1) 绝对不动：不写 _process，建完调一次 animate_locomotion(0,0,0) 定住双腿；
##   2) 不进 enemies 组（AoE/压制索敌只认 enemies）；碰撞体常驻根节点，
##      _rebuild 只换 StandBody，绝不删碰撞；
##   3) 朝向由外部 placer 设 rotation.y，_rebuild 不碰自身 transform。

const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const ItemsScript := preload("res://scripts/game/items.gd")

## head 为 true 表示这一发打在头部区域（按命中点高度判定，见 take_damage_at）。
signal hit(head: bool)

## 头部判定高度（局部坐标）：沿用试炼靶的 1.47 米线，胶囊总高 1.8 米。
const HEAD_LINE := 1.47
## 铰链高度：与碰撞胶囊同高（enemy.gd CROUCH_CAPSULE_STAND=1.8），倒下绕头顶翻转。
const HINGE_Y := 1.8

## "real" = 写实蒙皮兵（soldier_body.glb）；"classic" = 老式程序化方盒兵。
var body_mode := "real"
## 展示台要不要枪：兵体的手臂姿势是按持枪算的，藏了枪就成了空手端着，
## 所以默认显示；想拍空手照再置 false。
var show_gun := true

var _cfg: Dictionary = {}
var _shape: CollisionShape3D
var _hinge: Node3D
var _down := false
## 护甲数据：与 enemy.gd 一样只注入旧字段（armor_level/helmet_level/armor_parts），
## 走 Loadout 的旧路径 covers/level_for，不另造数值。
var _loadout := Loadout.new()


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


## 武器护甲查询入口：与 enemy.gd get_loadout 同名同返回。
func get_loadout() -> Loadout:
	return _loadout


func _rebuild() -> void:
	# 碰撞胶囊与铰链常驻根节点：重建只换视觉，绝不删碰撞体。
	if _shape == null:
		_shape = CollisionShape3D.new()
		var capsule := CapsuleShape3D.new()
		capsule.radius = 0.42
		capsule.height = HINGE_Y
		_shape.shape = capsule
		_shape.position = Vector3(0.0, HINGE_Y * 0.5, 0.0)
		add_child(_shape)
		collision_layer = 4
		collision_mask = 0
	if _hinge == null:
		_hinge = Node3D.new()
		_hinge.name = "Hinge"
		_hinge.position = Vector3(0.0, HINGE_Y, 0.0)
		add_child(_hinge)
	for child in _hinge.get_children():
		_hinge.remove_child(child)
		child.queue_free()
	_sync_loadout()
	var pvis = PlayerVisualScript.new()
	pvis.name = "StandBody"
	pvis.procedural_body = body_mode == "classic"
	pvis.position = Vector3(0.0, -HINGE_Y, 0.0)
	_hinge.add_child(pvis)
	pvis.build(_cfg)
	pvis.set_first_person(false)
	pvis.set_layers(1)
	if not show_gun and pvis.gun != null:
		pvis.gun.visible = false
	# 静态姿势：零速零相位摆一次腿，之后没有任何东西再改骨架。
	# rig 可能为 null（骨架建失败），此时跳过，模型保持绑定姿势。
	if pvis.rig != null:
		pvis.rig.animate_locomotion(0.0, 0.0, 0.0)


func _sync_loadout() -> void:
	_loadout.armor_level = clampi(int(_cfg.get("armor_level", 0)), 0, 3)
	_loadout.helmet_level = clampi(int(_cfg.get("helmet_level", 0)), 0, 3)
	_loadout.armor_parts.clear()
	for part in _cfg.get("armor_parts", []):
		_loadout.armor_parts.append(str(part))
	_loadout.helmet_parts.clear()
	for part in _cfg.get("helmet_parts", []):
		_loadout.helmet_parts.append(str(part))


## 武器命中回调（粗部位）：倍率镜像 enemy.gd take_hit，护甲挡下时 amount=0 不倒。
func take_hit(amount: float, part: String, _hit_dir: Vector3 = Vector3.ZERO) -> void:
	if amount <= 0.0:
		return
	var mult := 1.0
	match part:
		"head":
			mult = 2.5
		"legs":
			mult = 0.65
		"arms":
			mult = 0.75
	_knock_down(amount * mult, part == "head")


## AoE/旧调用入口（手雷、支援火力都只传单参数）：按躯干命中算。
func take_damage(amount: float) -> void:
	take_damage_at(amount, global_position + Vector3(0.0, 1.0, 0.0))


## 带命中点的入口：判头只看命中点相对底座的绝对高度，不依赖玩家站位。
func take_damage_at(amount: float, hit_pos: Vector3) -> void:
	if amount <= 0.0:
		return
	var head := hit_pos.y - global_position.y >= HEAD_LINE
	_knock_down(amount, head)


func _knock_down(_amount: float, head: bool) -> void:
	if _down:
		return
	_down = true
	hit.emit(head)
	Sfx.play_at("hit", global_position + Vector3(0.0, 1.3, 0.0), 4.0, 0.62)
	if _shape != null:
		_shape.set_deferred("disabled", true)
	var down := create_tween()
	down.tween_property(_hinge, "rotation:x", -PI * 0.55, 0.16) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	await get_tree().create_timer(1.6).timeout
	if not is_inside_tree():
		return
	var up := create_tween()
	up.tween_property(_hinge, "rotation:x", 0.0, 0.3) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await up.finished
	if not is_inside_tree():
		return
	if _shape != null:
		_shape.set_deferred("disabled", false)
	_down = false
