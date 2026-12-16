extends Node3D

## 玩家与联机替身共用的唯一视觉组件。
##
## 敌人早就换成了「HumanoidRig 骨架 + assets/characters/soldier_body.glb 蒙皮」，
## 玩家这一侧一直是程序化方盒。这里直接把同一套建模方案搬过来：骨架、蒙皮网格、
## 手臂与枪由 enemy.gd 的建模器生成（它不参与场景树，只当建模工具用），
## 玩家独有的部分 —— 头盔、胸挂、背包、插板、体色 —— 由本组件按装备数据叠加。
##
## 渲染层：网格默认留在 layer 1（和原来的方块身体一致），调用方可以改。
## 第一人称：上半身（手臂/枪/胸挂）整体隐藏，只剩蒙皮躯干与腿；
## 头骨缩到 2%，镜头不会钻进头/盔里看到内壁。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const CharacterMaterials := preload("res://scripts/ai/character_materials.gd")
const CharacterAppearance := preload("res://scripts/ai/character_appearance.gd")

## 玩家默认体色/装备色：比敌人迷彩更偏冷灰绿，远处能和人形敌人分开。
const PLAYER_BODY_COLOR := Color(0.22, 0.25, 0.20)
const PLAYER_GEAR_COLOR := Color(0.17, 0.18, 0.15)
const PLATE_COLOR := Color(0.20, 0.22, 0.20)
const HELMET_COLOR := Color(0.19, 0.21, 0.18)
const BAG_COLOR := Color(0.26, 0.24, 0.18)
## 全蹲时的大腿前摆角，和 remote_player / enemy 的 0.852 一致。
const MAX_CROUCH_THETA := 0.852
## 侧身到满时肩背的横滚角。
const LEAN_ROLL := 0.22
## 第一人称下头骨的缩放：0.02 等于把头/盔收成一个点，避免穿帮。
const FP_HEAD_SCALE := 0.02
## 第一人称下两条上臂骨的缩放：全身蒙皮的手臂也缩成点，避免与第一人称手臂重叠。
const FP_ARM_SCALE := 0.001
const DEFAULT_WEAPON_LENGTH := 0.55
## 整身尸体刚体存活时间（秒），到点自动回收。
const CORPSE_LIFETIME := 14.0

## 骨架（HumanoidRig）。不写类型：新脚本还没进编辑器类缓存时 headless 也能加载。
var rig
var skeleton: Skeleton3D
## 上半身挂点（BoneAttachment3D，跟 spine 骨）：手臂、枪、胸挂都在它下面。
var upper: Node3D
## 头挂点（BoneAttachment3D，跟 head 骨）：头盔、面罩都在它下面。
var head: Node3D
var gun: Node3D
var left_leg: Node3D
var right_leg: Node3D
## 蒙皮身体 GLB 路径：空 = 用建模器的默认兵体（soldier_body.glb）。
## 只影响外观来源，不参与联机同步；展示台这类场景用它换成别的模型。
var body_glb := ""
## 置 true 用建模器的老式方盒身体（不带蒙皮 GLB），展示台「原版」用。
var procedural_body := false

var _cfg: Dictionary = {}
var _gear: Dictionary = {}
## 由 CharacterAppearance.resolve(_cfg) 产出的纯数据外观描述（profile、槽位标签…）。
var _appearance: Dictionary = {}
var _first_person := false
var _layers := 1
var _cast_shadow := true
var _head_bone := -1
var _arm_bones: Array[int] = []


## 默认外观包。字段名就是联机同步用的字段名，两端必须一致。
static func default_cfg() -> Dictionary:
	return {
		"team": "blue",
		"faction": "player",
		"kind": "player",
		"body_color": PLAYER_BODY_COLOR,
		"gear_color": PLAYER_GEAR_COLOR,
		"armor_level": 0,
		"helmet_level": 0,
		"armor_parts": [],
		"helmet_parts": [],
		"rig_id": "",
		"backpack": "",
		# 可选扩展字段（旧客户端不发也能工作）：外观预设 / 结构化装备槽位标签。
		# 目前仅数据解析 + 选择一体式/覆盖式外观，按装备换模型尚未接入。
		"appearance_profile": "",
		"slot_tags": [],
	}


## 把外部（网络/存档）给的外观包补全成完整字典：
## 缺字段、类型不对、越界的一律回退默认值，旧客户端不发新字段也不会崩。
static func normalize_cfg(data: Dictionary) -> Dictionary:
	var out := default_cfg()
	for key in out.keys():
		if data.has(key):
			out[key] = data[key]
	out["team"] = String(out["team"])
	out["faction"] = String(out["faction"])
	out["kind"] = String(out["kind"])
	out["rig_id"] = String(out["rig_id"])
	out["backpack"] = String(out["backpack"])
	if not (out["body_color"] is Color):
		out["body_color"] = PLAYER_BODY_COLOR
	if not (out["gear_color"] is Color):
		out["gear_color"] = PLAYER_GEAR_COLOR
	out["body_color"] = _as_color(out["body_color"], PLAYER_BODY_COLOR)
	out["gear_color"] = _as_color(out["gear_color"], PLAYER_GEAR_COLOR)
	out["armor_level"] = clampi(int(out["armor_level"]), 0, 3)
	out["helmet_level"] = clampi(int(out["helmet_level"]), 0, 3)
	out["armor_parts"] = _part_list(out["armor_parts"])
	out["helmet_parts"] = _part_list(out["helmet_parts"])
	if not (out["appearance_profile"] is String):
		out["appearance_profile"] = ""
	out["appearance_profile"] = CharacterAppearance.normalize_profile(out["appearance_profile"])
	out["slot_tags"] = CharacterAppearance.normalize_tags(out["slot_tags"])
	return out


static func _as_color(value: Variant, fallback: Color) -> Color:
	if value is Color:
		return value
	return fallback


static func _part_list(raw: Variant) -> Array:
	var out: Array = []
	if raw is Array:
		for item in raw:
			out.append(String(item))
	return out


## 外观签名：只有它变了才重建视觉（15Hz 状态包不可能每包都重建）。
static func cfg_key(cfg: Dictionary) -> String:
	var c := normalize_cfg(cfg)
	return "%s|%s|%s|%s|%s|%d|%d|%s|%s|%s|%s|%s" % [
		c["team"], c["faction"], c["kind"], str(c["body_color"]), str(c["gear_color"]),
		c["armor_level"], c["helmet_level"],
		",".join(c["armor_parts"]), ",".join(c["helmet_parts"]),
		c["rig_id"], c["backpack"], CharacterAppearance.profile_key(c),
	]


## 建/重建整套外观。会清空自己原有的子节点，重复调用安全。
func build(cfg: Dictionary) -> void:
	_cfg = normalize_cfg(cfg)
	_appearance = CharacterAppearance.resolve(_cfg)
	for child in get_children():
		remove_child(child)
		child.queue_free()
	rig = null
	skeleton = null
	upper = null
	head = null
	gun = null
	left_leg = null
	right_leg = null
	_head_bone = -1
	_arm_bones.clear()
	_gear.clear()

	# 建模器只认这几个键；盔/甲/背包不靠它（GLB 身体它不会建护甲件），
	# 由本组件的 _build_gear 按装备数据自己叠。
	var type_def := {
		"kind": String(_cfg["kind"]),
		"body_color": _cfg["body_color"],
		"gear_color": _cfg["gear_color"],
		"body_scale": 1.0,
		"weapon_length": DEFAULT_WEAPON_LENGTH,
		"body_glb": body_glb,
		"procedural_body": procedural_body,
	}
	var builder = EnemyAgentScript.new()
	var parts: Dictionary = builder.build_proxy_visual(self, type_def)
	builder.free()
	rig = parts.get("rig", null)
	gun = parts.get("gun", null) as Node3D
	left_leg = parts.get("left_leg", null) as Node3D
	right_leg = parts.get("right_leg", null) as Node3D
	upper = find_child("UpperBody", true, false) as Node3D
	head = parts.get("head", null) as Node3D
	if rig != null:
		skeleton = rig.skeleton
		if skeleton != null:
			_head_bone = skeleton.find_bone("head")
			# 13 骨蒙皮的手臂不再挂在 UpperBody 下：第一人称靠缩骨隔离，
			# 只收上臂，前臂/手/整条手臂的蒙皮顶点随父骨一起缩成点。
			for bone_name in ["upper_arm_l", "upper_arm_r"]:
				var bone_idx := skeleton.find_bone(bone_name)
				if bone_idx >= 0:
					_arm_bones.append(bone_idx)

	_build_gear()
	_apply_first_person()
	_apply_shadow()
	_apply_layers()


## 玩家装备层。默认的一体式外观包把盔/胸挂/背包/插板都做进了 soldier_body.glb 的
## 蒙皮网格：这里只建同名骨挂点锚点（gear_node 契约 + 后续换装接口），不再叠旧方块；
## 只有 appearance_profile="overlay" 时才画回旧的程序化几何（回归对比用）。
func _build_gear() -> void:
	if upper == null:
		return
	var overlay := String(_appearance.get("profile", "")) == "overlay"
	var cloth := CharacterMaterials.gear(_cfg["gear_color"])
	var plate := CharacterMaterials.gear(PLATE_COLOR)
	var helmet_mat := CharacterMaterials.gear(HELMET_COLOR)
	var helmet_parts: Array = _cfg["helmet_parts"]

	# 头盔 / 胸挂 / 背包锚点：挂在 head 或 upper 骨挂点上，跟随骨架。
	if int(_cfg["helmet_level"]) > 0 and head != null:
		var hroot := Node3D.new()
		hroot.name = "GearHelmet"
		hroot.set_meta("appearance_layer", "helmet")
		head.add_child(hroot)
		if overlay:
			_dome(hroot, Vector3(0, 0.055, 0.006), 0.118, 0.17, helmet_mat)
			if "face" in helmet_parts:
				_box(hroot, Vector3(0, 0.012, -0.104), Vector3(0.165, 0.10, 0.035), helmet_mat)
			if "jaw" in helmet_parts:
				_box(hroot, Vector3(0, -0.045, -0.082), Vector3(0.14, 0.075, 0.10), helmet_mat)
			if "low_cut" in helmet_parts:
				for side: float in [-1.0, 1.0]:
					_box(hroot, Vector3(side * 0.108, 0.02, 0.0),
						Vector3(0.028, 0.13, 0.16), helmet_mat)
			if "ears" in helmet_parts:
				for side: float in [-1.0, 1.0]:
					_dome(hroot, Vector3(side * 0.096, 0.03, 0.0), 0.03, 0.045,
						helmet_mat, Vector3(0, 0, side * PI * 0.5))
		_gear["helmet"] = hroot

	if String(_cfg["rig_id"]) != "":
		var vroot := Node3D.new()
		vroot.name = "GearRig"
		vroot.set_meta("appearance_layer", "rig")
		upper.add_child(vroot)
		if overlay:
			_box(vroot, Vector3(0, 0.03, -0.148), Vector3(0.30, 0.28, 0.05), cloth)
			_box(vroot, Vector3(0, 0.03, 0.148), Vector3(0.30, 0.28, 0.05), cloth)
			for i in 3:
				_box(vroot, Vector3(-0.09 + 0.09 * float(i), -0.05, -0.178),
					Vector3(0.07, 0.10, 0.045), cloth)
			_box(vroot, Vector3(0, 0.16, -0.150), Vector3(0.20, 0.04, 0.05), cloth)
		_gear["rig"] = vroot

	if String(_cfg["backpack"]) != "" and upper != null:
		var broot := Node3D.new()
		broot.name = "GearBackpack"
		broot.set_meta("appearance_layer", "backpack")
		upper.add_child(broot)
		if overlay:
			_box(broot, Vector3(0, 0.02, 0.195), Vector3(0.24, 0.28, 0.11),
				CharacterMaterials.gear(BAG_COLOR))
			_box(broot, Vector3(0, 0.175, 0.185), Vector3(0.19, 0.06, 0.10),
				CharacterMaterials.gear(BAG_COLOR))
		_gear["backpack"] = broot

	# 插板：胸/背/肩直接挂上半身；大腿/膝挂腿骨（挂点始终建，几何只在 overlay 模式画）。
	var armor_parts: Array = _cfg["armor_parts"]
	var plated := false
	if "chest" in armor_parts:
		if overlay:
			_box(upper, Vector3(0, 0.02, -0.170), Vector3(0.28, 0.26, 0.03), plate)
		plated = true
	if "back" in armor_parts:
		if overlay:
			_box(upper, Vector3(0, 0.02, 0.170), Vector3(0.28, 0.26, 0.03), plate)
		plated = true
	if "shoulders" in armor_parts:
		if overlay:
			for side: float in [-1.0, 1.0]:
				_dome(upper, Vector3(side * 0.19, 0.205, 0.0), 0.09, 0.08, plate)
		plated = true
	if plated:
		_gear["plates"] = upper
	if "thighs" in armor_parts or "knees" in armor_parts:
		_build_leg_gear(armor_parts, plate, overlay)


func _build_leg_gear(armor_parts: Array, plate: Material, overlay := false) -> void:
	if rig == null or skeleton == null:
		return
	for entry: Array in [["thigh_l", "shin_l", -0.135], ["thigh_r", "shin_r", 0.135]]:
		var thigh_bone := String(entry[0])
		var shin_bone := String(entry[1])
		var x := float(entry[2])
		var thigh := Node3D.new()
		thigh.position = Vector3(x, 0.95, 0.0)
		add_child(thigh)
		rig.attach(thigh_bone, thigh)
		if overlay and "thighs" in armor_parts:
			_box(thigh, Vector3(0, -0.22, 0.0), Vector3(0.17, 0.26, 0.17), plate)
		var knee := Node3D.new()
		knee.position = Vector3(x, 0.50, 0.0)
		add_child(knee)
		rig.attach(shin_bone, knee)
		if overlay and "knees" in armor_parts:
			_dome(knee, Vector3(0, 0.0, -0.055), 0.075, 0.06, plate,
				Vector3(-PI * 0.5, 0.0, 0.0))


func _box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	mesh.position = pos
	parent.add_child(mesh)
	return mesh


func _dome(parent: Node3D, pos: Vector3, radius: float, height: float,
		mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = height
	sphere.radial_segments = 12
	sphere.rings = 4
	sphere.is_hemisphere = true
	mesh.mesh = sphere
	mesh.material_override = mat
	mesh.position = pos
	mesh.rotation = rot
	parent.add_child(mesh)
	return mesh


## 第一人称：隐藏上半身（手/枪/胸挂交给武器控制器与 FPHands），
## 缩掉头骨避免镜头穿进头/盔内壁；第三人称恢复。
func set_first_person(on: bool) -> void:
	_first_person = on
	_apply_first_person()


func _apply_first_person() -> void:
	if skeleton != null and _head_bone >= 0:
		var scale_factor := FP_HEAD_SCALE if _first_person else 1.0
		skeleton.set_bone_pose_scale(_head_bone, Vector3.ONE * scale_factor)
	if skeleton != null and not _arm_bones.is_empty():
		var arm_factor := FP_ARM_SCALE if _first_person else 1.0
		for bone_idx in _arm_bones:
			skeleton.set_bone_pose_scale(bone_idx, Vector3.ONE * arm_factor)
	if upper != null:
		upper.visible = not _first_person
	# 头挂点上的头盔/面罩也必须一起藏：BoneAttachment3D 不继承骨骼缩放，
	# 只缩头骨的话头盔会留在原地，镜头正好钻在盔壳里。
	if head != null:
		head.visible = not _first_person
	if _first_person:
		_cast_shadow = false
		_apply_shadow()
	elif rig != null and rig.has_method("solve_weapon_arms"):
		# 手臂恢复真实长度后重新贴回枪的 GripRear/GripFront。
		rig.solve_weapon_arms()


func set_layers(mask: int) -> void:
	_layers = mask
	_apply_layers()


func _apply_layers() -> void:
	for node in find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).layers = _layers


func set_cast_shadow(enabled: bool) -> void:
	_cast_shadow = enabled
	_apply_shadow()


func _apply_shadow() -> void:
	var mode := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if _cast_shadow \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for node in find_children("*", "MeshInstance3D", true, false):
		(node as MeshInstance3D).cast_shadow = mode


func animate_locomotion(delta: float, speed: float, phase: float) -> void:
	if rig != null:
		rig.animate_locomotion(delta, speed, phase)


## 蹲姿 + 侧身：骨架自己算髋下沉与腿折叠，调用方只给 0..1 的比例。
func apply_pose(crouch: float, lean: float) -> void:
	if rig == null:
		return
	rig.set_crouch(clampf(crouch, 0.0, 1.0) * MAX_CROUCH_THETA)
	rig.set_lean(0.0, -lean * LEAN_ROLL)


func ankle_lift() -> float:
	if rig == null:
		return 0.0
	return rig.ankle_lift()


## 尸体降级方案：整身一个刚体。
##
## 为什么不能交给 Ragdoll（scripts/ai/ragdoll.gd）：它的 _collect_chunks 会把每个
## MeshInstance3D 复制成一个 RigidBody3D，**不复制 Skeleton3D**。蒙皮整身网格被它抓到，
## 就变成一块「整身大小的刚体」在天上乱飞，而且只剩绑定姿势。
## 所以蒙皮角色明确降级为「整身刚体」：一个胶囊刚体带着整具蒙皮尸体翻滚，
## 到时间自动回收。要更真实的碎块 ragdoll 得先给 Ragdoll 加蒙皮支持，不在本任务范围。
func spawn_whole_body_ragdoll(parent: Node3D, dir: Vector3, power: float) -> RigidBody3D:
	if parent == null:
		return null
	var body := RigidBody3D.new()
	body.name = "PlayerCorpse"
	body.collision_layer = 8
	body.collision_mask = 1
	body.mass = 70.0
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.34
	capsule.height = 1.6
	shape.shape = capsule
	shape.position = Vector3(0, 0.86, 0)
	body.add_child(shape)
	parent.add_child(body)
	body.global_transform = global_transform
	var keep := global_transform
	var old_parent := get_parent()
	if old_parent != null:
		old_parent.remove_child(self)
	body.add_child(self)
	global_transform = keep
	var push := dir.normalized() if dir.length() > 0.01 else Vector3.BACK
	body.apply_central_impulse(push * maxf(power, 0.0) * 70.0)
	body.angular_velocity = Vector3(randf_range(-1.0, 1.0), 0.0, randf_range(-1.5, 1.5))
	var timer := Timer.new()
	timer.wait_time = CORPSE_LIFETIME
	timer.one_shot = true
	body.add_child(timer)
	timer.timeout.connect(func() -> void:
		if is_instance_valid(body):
			body.queue_free())
	timer.start()
	return body


func cfg() -> Dictionary:
	return _cfg


func gear_node(tag: String) -> Node3D:
	return _gear.get(tag, null) as Node3D


## 当前解析出的外观描述（CharacterAppearance.resolve 的返回值）。
func appearance() -> Dictionary:
	return _appearance
