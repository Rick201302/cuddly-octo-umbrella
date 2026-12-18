extends StaticBody3D

## 训练场试炼靶：穿真实护甲的真人形靶（soldier_body.glb 蒙皮兵），替代旧钢靶。
## 命中管线与敌人完全同源：weapon_controller 先按 Loadout.resolve_part 判部位、
## 按 covers/block_chance 概率整发挡下（挡下时 take_hit(0,...) 只惊动不倒下），
## 未挡下才走 take_hit 的部位倍率（head 2.5 / legs 0.65 / arms 0.75，镜像 enemy.gd）。
## 倒下/复位时序沿用旧钢靶：命中即向后倒、1.6 秒后自动立回，期间碰撞关闭不重复计数。
##
## 脚本必须挂在 StaticBody3D 上——玩家射击射线打到的碰撞体就是它。
## 不进 enemies 组（AoE/压制索敌只认 enemies），进 training_targets 组由 builder 负责，
## 该组同时让 weapon_controller 跳过爆头倍率与每日爆头计数，防止靶场刷任务。

## head 为 true 表示这一发打在头部区域（按命中点高度判定，见 take_damage_at）。
signal hit(head: bool)

const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const ItemsScript := preload("res://scripts/game/items.gd")

## 头部判定高度（靶局部坐标）：沿用旧钢靶的 1.47 米线，胶囊总高 1.8 米，
## 与 weapon_controller._hit_part 的 y>1.45 判头基本对齐。
const HEAD_LINE := 1.47
## 铰链高度：与碰撞胶囊同高（enemy.gd CROUCH_CAPSULE_STAND=1.8），倒下绕头顶翻转。
const HINGE_Y := 1.8

var _hinge: Node3D
var _shape: CollisionShape3D
var _visual: Node3D
var _down := false
var _base_x := 0.0
## 左右移动：travel 是单侧行程（米），speed 是角速度。
var travel := 0.0
var move_speed := 0.0
var _phase := 0.0
## 护甲数据：与 enemy.gd 一样只注入旧字段（armor_level/helmet_level/armor_parts），
## 走 Loadout 的旧路径 covers/level_for（int 表 [0,.3,.5,.7]），不另造数值。
var _loadout := Loadout.new()


## 试炼靶默认配装：与展示台同一套常规装备（突击背心 + 复合板 + FAST 高切盔），
## 玩家试枪时靶子与展示台的防护一致，便于对照。
static func default_armor_cfg() -> Dictionary:
	var cfg: Dictionary = PlayerVisualScript.default_cfg()
	cfg["armor_parts"] = ItemsScript.carrier_parts("carrier_assault")
	cfg["armor_level"] = int(ItemsScript.plate("plate_composite").get("legacy_level", 0))
	var helmet: Dictionary = ItemsScript.helmet_def("helmet_fast")
	var helmet_parts: Variant = helmet.get("parts", [])
	cfg["helmet_parts"] = helmet_parts if helmet_parts is Array else []
	cfg["helmet_level"] = 1 if (helmet_parts is Array and not (helmet_parts as Array).is_empty()) else 0
	cfg["rig_id"] = "rig_light"
	return cfg


## 建靶：width/height 保留旧钢靶签名（builder 仍按靶位表传尺寸），
## 人形视觉统一真人尺寸，color 用作装备色，让各排靶在远处仍可分辨。
func build(width: float, height: float, color: Color) -> void:
	collision_layer = 4
	collision_mask = 0
	_base_x = position.x

	# 碰撞胶囊镜像 enemy.gd _ready：radius 0.42 / height 1.8 / 中心 y 0.9。
	# 挂根节点不随铰链转：倒下期间靠 disabled 关碰撞，而不是跟着翻。
	_shape = CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.42
	capsule.height = HINGE_Y
	_shape.shape = capsule
	_shape.position = Vector3(0.0, HINGE_Y * 0.5, 0.0)
	add_child(_shape)

	# 铰链放在头顶高度，命中后整个人形向后倒；视觉整体下移抵消铰链高度。
	_hinge = Node3D.new()
	_hinge.name = "Hinge"
	_hinge.position = Vector3(0.0, HINGE_Y, 0.0)
	add_child(_hinge)

	var cfg := default_armor_cfg()
	if color != Color.BLACK:
		cfg["gear_color"] = color
	apply_armor(cfg)


## 换护甲/外观：重建人形视觉并同步 Loadout。面板或自检可反复调用。
func apply_armor(cfg: Dictionary) -> void:
	_loadout.armor_level = clampi(int(cfg.get("armor_level", 0)), 0, 3)
	_loadout.helmet_level = clampi(int(cfg.get("helmet_level", 0)), 0, 3)
	_loadout.armor_parts.clear()
	for part in cfg.get("armor_parts", []):
		_loadout.armor_parts.append(str(part))
	_loadout.helmet_parts.clear()
	for part in cfg.get("helmet_parts", []):
		_loadout.helmet_parts.append(str(part))
	if _hinge == null:
		return
	if _visual != null:
		_hinge.remove_child(_visual)
		_visual.queue_free()
	_visual = PlayerVisualScript.new()
	_visual.name = "TrialBody"
	_visual.position = Vector3(0.0, -HINGE_Y, 0.0)
	_hinge.add_child(_visual)
	_visual.build(cfg)
	_visual.set_first_person(false)
	_visual.set_layers(1)
	# 静态姿势：零速零相位摆一次腿，之后没有任何东西再改骨架。
	if _visual.rig != null:
		_visual.rig.animate_locomotion(0.0, 0.0, 0.0)


## 武器护甲查询入口：与 enemy.gd get_loadout 同名同返回。
func get_loadout() -> Loadout:
	return _loadout


func set_motion(range_x: float, speed: float, phase := 0.0) -> void:
	travel = range_x
	move_speed = speed
	_phase = phase


func _physics_process(delta: float) -> void:
	if travel <= 0.001 or move_speed <= 0.001:
		return
	_phase += delta * move_speed
	position.x = _base_x + sin(_phase) * travel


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


## 带命中点的入口：判头只看命中点相对靶底座的绝对高度，不依赖玩家站位。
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


## 弹出靶：挑战开始前压在挡墙下面（看不见也打不到），挑战开始时升起来。
## 用 position.y 做位移，不碰左右摆动的 position.x。
func set_stowed(stowed: bool) -> void:
	if _shape != null:
		_shape.set_deferred("disabled", stowed)
	if stowed:
		position.y = -2.4
		visible = false
		return
	visible = true
	position.y = -2.4
	var rise := create_tween()
	rise.tween_property(self, "position:y", 0.0, 0.3) \
		.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)