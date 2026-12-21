extends StaticBody3D

## 训练场试炼靶：穿真实护甲的真人形靶（soldier_body.glb 蒙皮兵），替代旧钢靶。
## 命中管线与敌人同源：weapon_controller 先按 Loadout.resolve_part 判精确护甲部位、
## 按 covers/block_chance(材质/等级 - 弹种穿甲) 概率整发挡下，未挡下再按口径伤害 ×
## 部位倍率（head 2.5 / legs 0.65 / arms 0.75，镜像 enemy.gd）扣血，血尽才倒。
## 靶子默认穿「突击背心 + 复合 III 级插板 + FAST 高切盔」，和展示台默认一致。
## 每发都在头顶飘字（挡下 / 伤害 / 爆头 / 击倒）并记录到 hit_log，方便试枪。
##
## 朝向：build() 统一 rotation.y = PI，正面朝世界 +Z（射击线约 z=78，玩家朝 -Z 看）。
## 铰链在脚底，被击倒时绕 X 轴转到 +PI/2，身体沿根节点局部 +Z（即世界 -Z）向后倒。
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
## 铰链高度：与碰撞胶囊同高（enemy.gd CROUCH_CAPSULE_STAND=1.8）。
const HINGE_Y := 1.8
## 倒下后铰链转过的角度（绕 X 轴，绕脚底向后倒平）。
const FALL_ANGLE := PI * 0.5
## 倒下动画时长；测试会在 0.3~0.4 秒后断言已经倒平。
const FALL_TIME := 0.26
## 倒地后自动立回的等待时间（沿用旧钢靶 1.6 秒）。
const RESET_DELAY := 1.6

## 试验靶生命值：与敌人 max_health=100 对齐。
var max_health := 100.0
var health := 100.0
## 最近一次被真实弹道命中的结果："blocked" / "penetrated" / "killed" / ""。
var last_result := ""
## 最近命中记录（弹道测试/排查用）："blocked:chest:0" / "hit:torso:37" / "kill:head:82"。
var hit_log: Array[String] = []

var _hinge: Node3D
var _shape: CollisionShape3D
var _visual: Node3D
var _down := false
var _base_x := 0.0
## 左右移动：travel 是单侧行程（米），speed 是角速度。
var travel := 0.0
var move_speed := 0.0
var _phase := 0.0
## 头顶飘字：Label3D 挂根节点，不随铰链翻倒。
var _float_slot := 0
var _floats: Array[Label3D] = []
## 护甲数据：新系统字段（carrier_id / plate_material / plate_level / plate_parts /
## helmet_id / mask_id）+ 旧镜像（armor_level / armor_parts / helmet_level / helmet_parts）。
## 新字段缺失时按旧字段迁移，保证旧存档/旧 cfg/敌人式配装都能用。
var _loadout := Loadout.new()


## 试炼靶默认配装：突击背心 + 复合 III 级插板 + FAST 高切盔（与展示台一致）。
static func default_armor_cfg() -> Dictionary:
	var cfg: Dictionary = PlayerVisualScript.default_cfg()
	cfg["carrier_id"] = "carrier_assault"
	cfg["plate_material"] = "composite"
	cfg["plate_level"] = 3
	cfg["helmet_id"] = "helmet_fast"
	cfg["mask_id"] = "mask_none"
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
	# 所有训练靶统一正面朝世界 +Z：射击线在 z=78，玩家朝 -Z 看过来。
	rotation.y = PI

	# 碰撞胶囊镜像 enemy.gd _ready：radius 0.42 / height 1.8 / 中心 y 0.9。
	# 挂根节点不随铰链转：倒下期间靠 disabled 关碰撞，而不是跟着翻。
	_shape = CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.42
	capsule.height = HINGE_Y
	_shape.shape = capsule
	_shape.position = Vector3(0.0, HINGE_Y * 0.5, 0.0)
	add_child(_shape)

	# 铰链放在脚底：命中后整个人形绕脚底向后倒平在地面上（世界 -Z 方向）。
	# 视觉原点就在脚底，与铰链同点，站立位置不变。
	_hinge = Node3D.new()
	_hinge.name = "Hinge"
	_hinge.position = Vector3.ZERO
	add_child(_hinge)

	var cfg := default_armor_cfg()
	if color != Color.BLACK:
		cfg["gear_color"] = color
	apply_armor(cfg)


## 换护甲/外观：重建人形视觉并同步 Loadout。面板或自检可反复调用。
func apply_armor(cfg: Dictionary) -> void:
	_apply_loadout(cfg)
	if _hinge == null:
		return
	if _visual != null:
		_hinge.remove_child(_visual)
		_visual.queue_free()
	_visual = PlayerVisualScript.new()
	_visual.name = "TrialBody"
	_visual.position = Vector3.ZERO
	_hinge.add_child(_visual)
	_visual.build(cfg)
	_visual.set_first_person(false)
	_visual.set_layers(1)
	# 静态姿势：零速零相位摆一次腿，之后没有任何东西再改骨架。
	if _visual.rig != null:
		_visual.rig.animate_locomotion(0.0, 0.0, 0.0)


## 把 cfg 解析成 Loadout 的新字段：
##   - cfg 带合法新字段（carrier_id + plate_material + plate_level 1..4 等）直接采用；
##   - 只有旧字段（armor_parts / armor_level / helmet_parts / helmet_level）时按旧表迁移
##     （plate_from_legacy_level → plate_legacy_mapping，头盔按 parts 匹配 HELMETS）；
##   - 空 cfg（PlayerVisual.default_cfg）→ 无护甲无插板。
## 每个载体开放的部位装一块插板（和靶子/展示台默认一套一致），耐久重置满。
func _apply_loadout(cfg: Dictionary) -> void:
	var legacy_level := clampi(int(cfg.get("armor_level", 0)), 0, 3)
	var legacy_armor_parts: Array[String] = []
	for raw in cfg.get("armor_parts", []):
		var np := Loadout._normalize_part(str(raw))
		if np != "" and not np in legacy_armor_parts:
			legacy_armor_parts.append(np)

	var carrier_id := str(cfg.get("carrier_id", ""))
	if ItemsScript.armor_carrier(carrier_id).is_empty():
		carrier_id = ItemsScript.carrier_for_parts(legacy_armor_parts)

	var mat := str(cfg.get("plate_material", ""))
	var lvl := int(cfg.get("plate_level", 0))
	var explicit_plate := not ItemsScript.plate_material(mat).is_empty() and lvl >= 1 and lvl <= 4
	var plate_parts: Array[String] = []
	if explicit_plate:
		if carrier_id != "carrier_none":
			for p in ItemsScript.carrier_parts(carrier_id):
				plate_parts.append(p)
	elif legacy_level > 0:
		var mapping: Dictionary = ItemsScript.plate_legacy_mapping(
			ItemsScript.plate_from_legacy_level(legacy_level))
		mat = str(mapping.get("material", "composite"))
		lvl = int(mapping.get("level", 3))
		if not legacy_armor_parts.is_empty():
			plate_parts = legacy_armor_parts
		elif carrier_id != "carrier_none":
			for p in ItemsScript.carrier_parts(carrier_id):
				plate_parts.append(p)
	else:
		# 无插板（旧字段 armor_level=0 / 新字段 plate_level=0）：材质等级给合法值，插板表清空。
		if ItemsScript.plate_material(mat).is_empty():
			mat = "composite"
		if lvl <= 0:
			lvl = 3

	var helmet_id := str(cfg.get("helmet_id", ""))
	if ItemsScript.helmet_def(helmet_id).is_empty():
		helmet_id = "helmet_none"
		var legacy_helmet_level := clampi(int(cfg.get("helmet_level", 0)), 0, 3)
		var legacy_helmet_parts: Array = cfg.get("helmet_parts", [])
		if legacy_helmet_level > 0 and not legacy_helmet_parts.is_empty():
			for h: Dictionary in ItemsScript.HELMETS:
				if (h.get("parts", []) as Array) == legacy_helmet_parts:
					helmet_id = str(h.get("id", "helmet_none"))
					break
	var mask_id := str(cfg.get("mask_id", "mask_none"))
	if ItemsScript.mask_def(mask_id).is_empty():
		mask_id = "mask_none"

	_loadout.carrier_id = carrier_id
	_loadout.plate_material = mat
	_loadout.plate_level = lvl
	_loadout.helmet_id = helmet_id
	_loadout.mask_id = mask_id
	_loadout.helmet_level = clampi(int(cfg.get("helmet_level", 0)), 0, 3)
	_loadout.armor_level = legacy_level
	_loadout.plate_parts.clear()
	for p in plate_parts:
		_loadout.plate_parts.append(p)
	_loadout.sanitize()
	_loadout.reset_durability()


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


## 头顶飘字：billboard + 不遮挡 + 描边，飘起 0.55 米后淡出。
func _float_text(text: String, color: Color) -> void:
	if not is_inside_tree():
		return
	var lb := Label3D.new()
	lb.name = "HitText"
	lb.text = text
	# fixed_size 下像素高度 ≈ font_size × pixel_size × 视口高/2：48×0.0016×450≈35px（900p）。
	lb.font_size = 48
	lb.pixel_size = 0.0016
	lb.fixed_size = true
	lb.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	lb.no_depth_test = true
	lb.outline_size = 10
	lb.outline_modulate = Color(0.0, 0.0, 0.0, 0.95)
	lb.modulate = color
	lb.position = Vector3(
		randf_range(-0.32, 0.32),
		HINGE_Y + 0.28 + 0.34 * float(_float_slot % 3),
		0.0)
	_float_slot += 1
	add_child(lb)
	_floats.append(lb)
	var tw := create_tween()
	tw.tween_property(lb, "position:y", lb.position.y + 0.55, 1.05) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.parallel().tween_property(lb, "modulate:a", 0.0, 1.05) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tw.tween_callback(func() -> void:
		_floats.erase(lb)
		if is_instance_valid(lb):
			lb.queue_free())


## 当前还挂在头顶的飘字内容（自检用）。
func active_float_texts() -> Array[String]:
	var out: Array[String] = []
	for lb in _floats:
		if is_instance_valid(lb) and not lb.is_queued_for_deletion():
			out.append(lb.text)
	return out


## 真实弹道命中入口（weapon_controller 调用）：和敌人同一套护甲/伤害规则。
## blocked=true：整发被护甲挡下，不扣血，按理论伤害扣插板耐久（可能打碎）；
## blocked=false：按部位倍率扣血，血尽击倒并复位。
func take_range_hit(amount: float, part: String, armor_part: String = "",
		_hit_dir: Vector3 = Vector3.ZERO, _ammo_type: String = "", blocked: bool = false) -> void:
	if _down or amount <= 0.0:
		return
	if blocked:
		var reg_part := armor_part if armor_part != "" else part
		var head_blocked := part == "head" or reg_part in Loadout.HELMET_PARTS
		var plate_part := ""
		var hp_before := 0.0
		if not head_blocked:
			plate_part = _loadout.plate_part_for_hit(reg_part)
			if plate_part != "":
				hp_before = _loadout.part_hp(plate_part)
		_loadout.register_block(reg_part, amount)
		var hp_after := _loadout.part_hp(plate_part) if plate_part != "" else 0.0
		if head_blocked:
			_float_text("头盔挡下 0", Color(0.55, 0.88, 1.0))
		else:
			var short := str(ItemsScript.PLATE_PART_SHORT.get(reg_part, reg_part))
			_float_text("%s板挡下 0" % short, Color(0.55, 0.88, 1.0))
			if plate_part != "" and hp_before > 0.001 and hp_after <= 0.001:
				_float_text("%s板碎裂" % str(ItemsScript.PLATE_PART_SHORT.get(plate_part, plate_part)),
					Color(0.75, 0.84, 0.96))
		last_result = "blocked"
		_append_log("blocked:%s:0" % reg_part)
		return

	var mult := 1.0
	match part:
		"head":
			mult = 2.5
		"legs":
			mult = 0.65
		"arms":
			mult = 0.75
	var dealt := amount * mult
	health = maxf(0.0, health - dealt)
	var killed := health <= 0.0
	var shown := maxi(1, roundi(dealt))
	# 每一发穿透的命中都算一次命中（计分/每日任务/生涯合同按发计数）：
	# 胸甲挡不住但没死的那一发也要让计分盘知道打中了。
	hit.emit(part == "head")
	if killed:
		last_result = "killed"
		_append_log("kill:%s:%d" % [armor_part if armor_part != "" else part, shown])
		_float_text(("击倒 · 爆头 %d" if part == "head" else "击倒 · 伤害 %d") % shown,
			Color(1.0, 0.72, 0.25))
		_knock_down(part == "head", false)
	elif part == "head":
		last_result = "penetrated"
		_append_log("hit:%s:%d" % [armor_part if armor_part != "" else part, shown])
		_float_text("爆头 %d" % shown, Color(1.0, 0.60, 0.30))
	else:
		last_result = "penetrated"
		_append_log("hit:%s:%d" % [armor_part if armor_part != "" else part, shown])
		_float_text("伤害 %d" % shown, Color(1.0, 0.93, 0.72))


func _append_log(entry: String) -> void:
	hit_log.append(entry)
	if hit_log.size() > 96:
		hit_log.pop_front()


## 武器命中回调（粗部位，旧入口/AoE/自检兼容）：amount>0 即击倒，保持旧行为。
## 真实弹道不走这里，而是走 take_range_hit（按护甲/血量/部位倍率结算）。
func take_hit(amount: float, part: String, _hit_dir: Vector3 = Vector3.ZERO) -> void:
	if amount <= 0.0:
		return
	_knock_down(part == "head", true)


## AoE/旧调用入口（手雷、支援火力都只传单参数）：按躯干命中算。
func take_damage(amount: float) -> void:
	take_damage_at(amount, global_position + Vector3(0.0, 1.0, 0.0))


## 带命中点的入口：判头只看命中点相对靶底座的绝对高度，不依赖玩家站位。
func take_damage_at(amount: float, hit_pos: Vector3) -> void:
	if amount <= 0.0:
		return
	var head := hit_pos.y - global_position.y >= HEAD_LINE
	_knock_down(head, true)


func is_down() -> bool:
	return _down


func _knock_down(head: bool, emit_hit: bool = true) -> void:
	if _down:
		return
	_down = true
	if emit_hit:
		hit.emit(head)
	Sfx.play_at("hit", global_position + Vector3(0.0, 1.3, 0.0), 4.0, 0.62)
	if _shape != null:
		_shape.set_deferred("disabled", true)
	# 绕脚底铰链向世界 -Z（远离射击线）倒平：局部 +X 转 +PI/2 后身体沿局部 +Z 伸展。
	var down := create_tween()
	down.tween_property(_hinge, "rotation:x", FALL_ANGLE, FALL_TIME) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await get_tree().create_timer(RESET_DELAY).timeout
	if not is_inside_tree():
		return
	var up := create_tween()
	up.tween_property(_hinge, "rotation:x", 0.0, 0.3) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	await up.finished
	if not is_inside_tree():
		return
	# 复位：满血 + 插板/面罩耐久回满，重新可打。
	health = max_health
	_loadout.reset_durability()
	last_result = ""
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
