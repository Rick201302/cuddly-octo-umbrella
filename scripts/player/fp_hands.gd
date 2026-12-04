class_name FPHands
extends Node3D

## 第一人称手部：掌心 + 四指 + 拇指 + 两骨手臂，全部程序化生成。
##
## 设计要点（"偷懒"但通用）：
##   1) 不为每把枪写一套姿势。枪模的 GripRear / GripFront 两个 Marker3D 已经
##      标出真实握点；本类只读取它们的 Transform，按枪自身的坐标轴推导手心/手指朝向。
##      短枪、长枪、换镜后握点挪了，手都会自动跟上。
##   2) 手臂用两骨 IK：肩固定，腕跟着握点（或换弹时的弹匣手）走，肘自动折。
##      换弹时左手从护木移到弹匣井，整条前臂会跟着伸过去，不会脱节。
##   3) 手模型局部轴约定与 weapon_controller 的旧换弹手一致：
##      原点在掌心，手指朝 -Z，拇指朝 +X，手心朝 -Y，手背朝 +Y。
##      这样换弹时可以直接套用 hand.global_transform.basis。

const UPPER_LEN := 0.34
const FORE_LEN := 0.32

var _sleeve: StandardMaterial3D
var _glove: StandardMaterial3D

var _right_hand: Node3D
var _left_hand: Node3D
var _right_upper: MeshInstance3D
var _right_fore: MeshInstance3D
var _right_elbow: MeshInstance3D
var _left_upper: MeshInstance3D
var _left_fore: MeshInstance3D
var _left_elbow: MeshInstance3D

# 肩膀在 arms 局部空间（arms 原点约等于眼睛处的相机原点）。
# 位置按真人比例：肩在眼睛下方约 0.3 米、左右各 0.2 米左右。
# 原来设在 y=-1.04（髋部高度）导致臂长够不到握点，IK 把手回缩到画面下方，
# 玩家就看不到右手；左手也因为回缩方向偏离护木而悬在枪下面。
# 左肩比右肩更靠内：真实持枪时身体侧对、枪托抵右肩，左手要横跨到右侧护木。
var _shoulder_r := Vector3(0.24, -0.30, 0.0)
var _shoulder_l := Vector3(-0.04, -0.32, -0.04)

var _right_cur := Transform3D.IDENTITY
var _left_cur := Transform3D.IDENTITY
var _right_init := false
var _left_init := false


func _init() -> void:
	_sleeve = StandardMaterial3D.new()
	_sleeve.albedo_color = Color(0.10, 0.105, 0.10)
	_sleeve.roughness = 0.95
	# 手留在默认渲染层（不吃枪的贴脸补光，那盏灯离手只有 10cm，会把手打成石膏白）。
	# 代价是逆光/阴影里会黑得看不见，所以给一点自发光当"最低可见亮度"：
	# 自发光不随朝向变化，任何角度都能看清握枪的手，也不会过曝。
	_sleeve.emission_enabled = true
	_sleeve.emission = Color(0.10, 0.105, 0.10)
	_sleeve.emission_energy_multiplier = 0.35
	_glove = StandardMaterial3D.new()
	_glove.albedo_color = Color(0.13, 0.12, 0.11)
	_glove.roughness = 0.9
	_glove.emission_enabled = true
	_glove.emission = Color(0.13, 0.12, 0.11)
	_glove.emission_energy_multiplier = 0.35


## 由 Player 在建身体时调用一次。
func setup() -> void:
	for child in get_children():
		remove_child(child)
		child.free()
	_right_hand = _make_hand("RightHand")
	_left_hand = _make_hand("LeftHand")
	add_child(_right_hand)
	add_child(_left_hand)

	_right_upper = _make_limb("RightUpper", 0.062)
	_right_fore = _make_limb("RightFore", 0.054)
	_right_elbow = _make_joint("RightElbow", 0.060)
	_left_upper = _make_limb("LeftUpper", 0.060)
	_left_fore = _make_limb("LeftFore", 0.052)
	_left_elbow = _make_joint("LeftElbow", 0.058)
	for n in [_right_upper, _right_fore, _right_elbow,
			_left_upper, _left_fore, _left_elbow]:
		add_child(n)


## 每帧：rear/front/reload 都是 arms 局部空间的 Transform3D。
## reloading 时左手改用 reload（弹匣手），松开后平滑回到护木。
func update(rear: Transform3D, front: Transform3D, reload: Transform3D,
		reloading: bool, delta: float) -> void:
	var right_target := rear
	var left_target: Transform3D = reload if reloading else front
	if not _right_init:
		_right_cur = right_target
		_right_init = true
	if not _left_init:
		_left_cur = left_target
		_left_init = true
	var t := clampf(delta * 12.0, 0.0, 1.0)
	_right_cur = _blend(_right_cur, right_target, t)
	_left_cur = _blend(_left_cur, left_target, t)
	_place(_right_hand, _right_upper, _right_fore, _right_elbow,
			_shoulder_r, _right_cur, 1.0)
	_place(_left_hand, _left_upper, _left_fore, _left_elbow,
			_shoulder_l, _left_cur, -1.0)


static func _blend(a: Transform3D, b: Transform3D, t: float) -> Transform3D:
	var qa := Quaternion(a.basis)
	var qb := Quaternion(b.basis)
	return Transform3D(Basis(qa.slerp(qb, t)), a.origin.lerp(b.origin, t))


## 从枪模握点 Marker 推导手的 Transform —— 全枪通用，不写逐枪姿势。
## marker_t 必须已经换到 arms 局部空间；其 basis 含 model_len 的 z 缩放，先正交化。
## is_right=true：右手握后握把（手心朝枪左侧，手指绕到左侧）；
## is_right=false：左手托前护木（手心朝上，手指朝前）。
static func grip_pose(marker_t: Transform3D, is_right: bool,
		style := "rifle") -> Transform3D:
	var b := marker_t.basis.orthonormalized()
	var forward := -b.z.normalized()
	var up := b.y.normalized()
	var right := b.x.normalized()
	var z_axis: Vector3
	var y_hint: Vector3
	if is_right and style == "pistol":
		# 手枪右手叠握：握把更竖直，手腕压得更低、手掌更贴枪身。
		z_axis = (up * 0.95 + right * 0.30).normalized()
		y_hint = right
	elif is_right:
		# 手指（局部 -Z）向下并绕向枪的左侧；手背（局部 +Y）朝枪右侧。
		z_axis = (up * 0.86 + right * 0.50).normalized()
		y_hint = right
	elif style == "pistol":
		# 手枪双手叠握：左手在右手下方，手背朝左。
		z_axis = (up * 0.80 + right * 0.42).normalized()
		y_hint = -right
	else:
		# 左手从下方托护木：手指朝枪口略上，手心朝上。
		z_axis = (forward * 0.88 - up * 0.36).normalized()
		y_hint = -up
	var y_axis := y_hint - z_axis * y_hint.dot(z_axis)
	if y_axis.length_squared() < 0.0001:
		y_axis = right
	var x_axis := y_axis.normalized().cross(z_axis).normalized()
	y_axis = z_axis.cross(x_axis).normalized()
	var origin := marker_t.origin
	if not is_right and style == "pistol":
		origin += up * -0.045 + forward * 0.012
	return Transform3D(Basis(x_axis, y_axis, z_axis), origin)


## 按目标手位解两骨 IK，并把手/上臂/前臂/肘球摆到位。
func _place(hand: Node3D, upper: MeshInstance3D, fore: MeshInstance3D,
		elbow_node: MeshInstance3D, shoulder: Vector3, target: Transform3D,
		side: float) -> void:
	if hand == null or upper == null:
		return
	var to_wrist := target.origin - shoulder
	var dist := to_wrist.length()
	if dist < 0.02:
		to_wrist = Vector3(0, -1, -0.5)
		dist = to_wrist.length()
	var dir := to_wrist / dist
	# 目标超出臂长时，把上臂/前臂按同一比例拉长，而不是把手腕收回到可达边缘。
	# 第一人称里玩家看不到自己的上臂，手臂略长完全看不出来；但手一旦离开握点，
	# 画面上就是"手悬在枪旁边"，比手臂长一点糟糕得多。
	# 上限 1.7 倍：再长肘部折线会变成一根直棍，看不出关节。
	var full := UPPER_LEN + FORE_LEN
	var stretch := clampf(dist / (full - 0.005), 1.0, 1.7)
	var upper_len := UPPER_LEN * stretch
	var fore_len := FORE_LEN * stretch
	var reach := clampf(dist, absf(upper_len - fore_len) + 0.02,
			upper_len + fore_len - 0.005)
	var wrist := shoulder + dir * reach
	var placed := target
	placed.origin = wrist
	hand.transform = placed
	var a := (upper_len * upper_len - fore_len * fore_len + reach * reach) \
			/ (2.0 * reach)
	var h := sqrt(maxf(upper_len * upper_len - a * a, 0.0))
	# 肘向身体外侧下方偏，形成自然的折线而不是笔直一根。
	var pole := Vector3(side * 0.55, -0.65, 0.25)
	var perp := pole - dir * dir.dot(pole)
	if perp.length_squared() < 0.0001:
		perp = Vector3(side, 0, 0)
	var elbow := shoulder + dir * a + perp.normalized() * h
	_orient(upper, shoulder, elbow)
	_orient(fore, elbow, wrist)
	elbow_node.position = elbow


static func _orient(mesh: MeshInstance3D, from: Vector3, to: Vector3) -> void:
	var delta := to - from
	var length := maxf(delta.length(), 0.02)
	var y := delta / length
	var ref := Vector3.UP if absf(y.dot(Vector3.UP)) < 0.95 else Vector3.BACK
	var x := y.cross(ref).normalized()
	var z := x.cross(y).normalized()
	mesh.transform = Transform3D(Basis(x, y, z), (from + to) * 0.5)
	# CylinderMesh 高 1 米，运行时只改 y 缩放来适配两关节间距。
	mesh.scale = Vector3(1.0, length, 1.0)


func _make_limb(name: String, radius: float) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = name
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius * 0.75
	cyl.bottom_radius = radius
	cyl.height = 1.0
	cyl.radial_segments = 8
	cyl.rings = 1
	mesh.mesh = cyl
	mesh.material_override = _sleeve
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mesh


func _make_joint(name: String, radius: float) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = name
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = 8
	sphere.rings = 4
	mesh.mesh = sphere
	mesh.material_override = _sleeve
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mesh


## 手掌 + 四指（两节，末节略弯）+ 拇指。局部轴：手指 -Z，拇指 +X，手心 -Y。
func _make_hand(name: String) -> Node3D:
	var root := Node3D.new()
	root.name = name
	var palm := MeshInstance3D.new()
	palm.name = "Palm"
	var palm_box := BoxMesh.new()
	palm_box.size = Vector3(0.076, 0.028, 0.092)
	palm.mesh = palm_box
	palm.position = Vector3(0.0, 0.0, 0.008)
	palm.material_override = _glove
	root.add_child(palm)

	# 指根到指尖：两节胶囊，都朝手心（-Y）弯，形成"握住"而不是"张开"的手。
	# 手模型局部 -Z 是手指方向，绕 X 负角会让 -Z 倒向 -Y（手心侧）。
	for i in range(4):
		var fx := -0.0265 + float(i) * 0.0175
		var len1 := 0.040 - absf(float(i) - 1.5) * 0.004
		var len2 := 0.032 - absf(float(i) - 1.5) * 0.003
		var f1 := _finger("Finger%dA" % i, fx, -0.004, -0.048,
				len1, deg_to_rad(-34.0))
		var f2 := _finger("Finger%dB" % i, fx, -0.010,
				-0.048 - len1 * 0.40 - len2 * 0.36, len2, deg_to_rad(-34.0))
		root.add_child(f1)
		root.add_child(f2)

	var thumb := MeshInstance3D.new()
	thumb.name = "Thumb"
	var thumb_mesh := CapsuleMesh.new()
	thumb_mesh.radius = 0.010
	thumb_mesh.height = 0.058
	thumb_mesh.radial_segments = 8
	thumb.mesh = thumb_mesh
	thumb.material_override = _glove
	thumb.position = Vector3(0.042, -0.008, -0.010)
	thumb.rotation = Vector3(deg_to_rad(-62.0), 0.0, deg_to_rad(-24.0))
	root.add_child(thumb)
	return root


func _finger(n: String, x: float, y: float, z: float,
		length: float, bend: float) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = n
	var cyl := CapsuleMesh.new()
	cyl.radius = 0.0075
	cyl.height = length
	cyl.radial_segments = 6
	mesh.mesh = cyl
	mesh.material_override = _glove
	mesh.position = Vector3(x, y, z)
	mesh.rotation.x = bend
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mesh
