extends StaticBody3D

## 训练场里的展示人偶：摆一具模型给人看，也能直接开枪试甲。
##
## 身体走玩家那套 PlayerVisual（骨架 + 蒙皮 + 装备叠加），因此和玩家/敌人
## 是同一份外观代码。body_mode：
##   "real"    写实蒙皮兵（soldier_body.glb + 骨架），和现在游戏里的人物一致；
##   "classic" 老式程序化方盒兵（建模器自己搭的方块身体），给老玩家看原版。
##
## 射击管线与试炼靶同源：碰撞胶囊挂根节点（layer 4），Loadout 按当前 cfg 的
## 护甲字段同步（新系统字段优先，旧字段自动迁移）。weapon_controller 先按
## resolve_part 的精确部位判 covers / block_chance，挡下不扣血只掉插板耐久；
## 未挡下走 take_range_hit 的伤害/部位倍率，血尽才倒、1.6 秒复位并回满耐久。
## 头顶同样飘字（挡下 / 伤害 / 爆头 / 击倒）并记 hit_log，方便试甲。
##
## 三条硬约束：
##   1) 绝对不动：不写 _process，建完调一次 animate_locomotion(0,0,0) 定住双腿；
##   2) 不进 enemies 组（AoE/压制索敌只认 enemies）；碰撞体常驻根节点，
##      _rebuild 只换 StandBody，绝不删碰撞；
##   3) 朝向由外部 placer 设 rotation.y，_rebuild 不碰自身 transform。
##      训练场 builder 统一 rotation.y = PI，正面朝世界 +Z（射击线）。

const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const ItemsScript := preload("res://scripts/game/items.gd")

## head 为 true 表示这一发打在头部区域（按命中点高度判定）。
signal hit(head: bool)

## 头部判定高度（局部坐标）：沿用试炼靶的 1.47 米线，胶囊总高 1.8 米。
const HEAD_LINE := 1.47
## 铰链高度：与碰撞胶囊同高（enemy.gd CROUCH_CAPSULE_STAND=1.8），放在脚底。
const HINGE_Y := 1.8
## 倒下后铰链绕 X 轴转过的角度：向世界 -Z（远离射击线）倒平。
const FALL_ANGLE := PI * 0.5
const FALL_TIME := 0.26
const RESET_DELAY := 1.6

## "real" = 写实蒙皮兵（soldier_body.glb）；"classic" = 老式程序化方盒兵。
var body_mode := "real"
## 展示台要不要枪：兵体的手臂姿势是按持枪算的，藏了枪就成了空手端着，
## 所以默认显示；想拍空手照再置 false。
var show_gun := true

## 生命值：与敌人/试炼靶一致 100。
var max_health := 100.0
var health := 100.0
## 最近一次真实弹道命中结果："blocked" / "penetrated" / "killed" / ""。
var last_result := ""
## 命中记录："blocked:chest:0" / "hit:torso:31" / "kill:head:78"（自检/排查用）。
var hit_log: Array[String] = []

var _cfg: Dictionary = {}
var _shape: CollisionShape3D
var _hinge: Node3D
var _down := false
## 护甲数据：新系统字段（carrier_id / plate_material / plate_level / plate_parts /
## helmet_id / mask_id）+ 旧镜像，与敌人/试炼靶共用同一套 Loadout 规则。
var _loadout := Loadout.new()
var _float_slot := 0
var _floats: Array[Label3D] = []


## 展示台的默认配装：空 cfg 会让兵体裸露躯干（真人模型更是一颗光头），
## 所以开局就穿一套常规装备，玩家再在面板里换。
## 默认与试炼靶一致：突击背心 + 复合 III 级插板 + FAST 高切盔。
static func default_showcase_cfg() -> Dictionary:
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
		# 铰链在脚底：视觉原点也在脚底，站立位置不变；倒下绕脚底向后倒平。
		_hinge = Node3D.new()
		_hinge.name = "Hinge"
		_hinge.position = Vector3.ZERO
		add_child(_hinge)
	for child in _hinge.get_children():
		_hinge.remove_child(child)
		child.queue_free()
	_sync_loadout()
	var pvis = PlayerVisualScript.new()
	pvis.name = "StandBody"
	pvis.procedural_body = body_mode == "classic"
	pvis.position = Vector3.ZERO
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


## 把 cfg 解析成 Loadout 新字段：带合法新字段直接采用；只有旧字段时按旧表迁移；
## 空 cfg（PlayerVisual.default_cfg）→ 无护甲。逻辑与 trial_dummy._apply_loadout 一致。
func _sync_loadout() -> void:
	var legacy_level := clampi(int(_cfg.get("armor_level", 0)), 0, 3)
	var legacy_armor_parts: Array[String] = []
	for raw in _cfg.get("armor_parts", []):
		var np := Loadout._normalize_part(str(raw))
		if np != "" and not np in legacy_armor_parts:
			legacy_armor_parts.append(np)

	var carrier_id := str(_cfg.get("carrier_id", ""))
	if ItemsScript.armor_carrier(carrier_id).is_empty():
		carrier_id = ItemsScript.carrier_for_parts(legacy_armor_parts)

	var mat := str(_cfg.get("plate_material", ""))
	var lvl := int(_cfg.get("plate_level", 0))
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
		if ItemsScript.plate_material(mat).is_empty():
			mat = "composite"
		if lvl <= 0:
			lvl = 3

	var helmet_id := str(_cfg.get("helmet_id", ""))
	if ItemsScript.helmet_def(helmet_id).is_empty():
		helmet_id = "helmet_none"
		var legacy_helmet_level := clampi(int(_cfg.get("helmet_level", 0)), 0, 3)
		var legacy_helmet_parts: Array = _cfg.get("helmet_parts", [])
		if legacy_helmet_level > 0 and not legacy_helmet_parts.is_empty():
			for h: Dictionary in ItemsScript.HELMETS:
				if (h.get("parts", []) as Array) == legacy_helmet_parts:
					helmet_id = str(h.get("id", "helmet_none"))
					break
	var mask_id := str(_cfg.get("mask_id", "mask_none"))
	if ItemsScript.mask_def(mask_id).is_empty():
		mask_id = "mask_none"

	_loadout.carrier_id = carrier_id
	_loadout.plate_material = mat
	_loadout.plate_level = lvl
	_loadout.helmet_id = helmet_id
	_loadout.mask_id = mask_id
	_loadout.helmet_level = clampi(int(_cfg.get("helmet_level", 0)), 0, 3)
	_loadout.armor_level = legacy_level
	_loadout.rig_id = str(_cfg.get("rig_id", "rig_light"))
	_loadout.plate_parts.clear()
	for p in plate_parts:
		_loadout.plate_parts.append(p)
	_loadout.sanitize()
	_loadout.reset_durability()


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


## 真实弹道命中入口（weapon_controller 调用）：与敌人/试炼靶同一套护甲/伤害规则。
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
	# 每一发穿透的命中都算一次（计分盘/每日任务/生涯合同按发计数）。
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


## 武器命中回调（粗部位，旧入口）：amount=0 表示被护甲挡下，不倒。
## 真实弹道不走这里，而是走 take_range_hit（按护甲/血量/部位倍率结算）。
func take_hit(amount: float, part: String, _hit_dir: Vector3 = Vector3.ZERO) -> void:
	if amount <= 0.0:
		return
	_knock_down(part == "head", true)


## AoE/旧调用入口（手雷、支援火力都只传单参数）：按躯干命中算。
func take_damage(amount: float) -> void:
	take_damage_at(amount, global_position + Vector3(0.0, 1.0, 0.0))


## 带命中点的入口：判头只看命中点相对底座的绝对高度，不依赖玩家站位。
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
