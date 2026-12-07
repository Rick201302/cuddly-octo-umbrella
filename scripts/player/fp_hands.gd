class_name FPHands
extends Node3D

## 第一人称手部：战术手套 + 袖子 + 两骨手臂。
##
## 手套 / 护指垫 / 魔术贴 / 袖子网格由 tools/blender/gen_characters.py 生成，
## 导出到 assets/characters/fp_hand.glb；这里只负责「加载 + 摆位」。
## 加载不到 GLB 时回退到老的程序化方块手，保证游戏不会开天窗。
##
## 设计要点（"偷懒"但通用）：
##   1) 不为每把枪写一套姿势。枪模的 GripRear / GripFront 两个 Marker3D 已经
##      标出真实握点；本类只读取它们的 Transform，按枪自身的坐标轴推导手心/手指朝向。
##      短枪、长枪、换镜后握点挪了，手都会自动跟上。
##   2) 手臂用两骨 IK：肩固定，腕跟着握点（或换弹时的弹匣手）走，肘自动折。
##      换弹时左手从护木移到弹匣井，整条前臂会跟着伸过去，不会脱节。
##   3) 手模型局部轴约定与 weapon_controller 的旧换弹手一致：
##      手指朝 -Z，拇指朝 +X，手心朝 -Y，手背朝 +Y。旧程序化手的原点在掌心，
##      新 GLB 手的原点偏在掌根，所以换弹手要做一次固定换算（RELOAD_FIX）。
##   4) GLB 里只有一只**左手**网格（拇指在 +X）。右手用同一批网格做 X 镜像，
##      否则右手会变成"左手握枪"，拇指朝后。
##   5) 新 GLB 手的手指是 L 形：先朝 -Z 伸出约 4.6cm，再朝掌心卷约 6.4cm。
##      掌心与指段围出的空腔才是握东西的地方 —— 握把要放进空腔中心（GRIP_CENTER），
##      护木则让空腔内角（GRIP_CORNER）顶在它的右下角。旧写法把原点直接放在握点上，
##      等于把手掌边缘贴在握把上，看起来就是"手悬在枪旁边"。

const UPPER_LEN := 0.34
const FORE_LEN := 0.32
const FP_HAND_GLB := "res://assets/characters/fp_hand.glb"

## 掌心与卷曲指段围出的空腔（握把/弹匣放这里），手局部坐标。
const GRIP_CENTER := Vector3(0.0, -0.048, -0.054)
## 空腔内角：掌心面（y=-0.033）与指段（z=-0.076）的交点，托护木时顶在护木右下角。
const GRIP_CORNER := Vector3(0.0, -0.033, -0.076)
## 换弹手由 weapon_controller 按"原点在掌心、掌心面在 y=-0.014"的老手算出来，
## 新手模型的掌心在 (0, 0, 0.023)、掌心面在 y=-0.033：原点要沿局部轴反向挪这么多。
const RELOAD_FIX := Vector3(0.0, -0.019, 0.023)
## 右手绕握把轴往后包的角度（弧度）：掌心从右后方包住握把，而不是只贴右侧。
const WRAP_RIGHT := 0.44
## 左手手指朝右前方的偏角（弧度）。
const FINGER_YAW_LEFT := 0.45
## 护木半宽：左手空腔内角顶在护木右下角。
const FRONT_HALF_W := 0.022

## GLB 零件缓存：手套部件按材质名分派，袖子部件按节点名分派。
## 静态缓存：两个 FPHands 实例（本地玩家 + 替身）共用同一批 Mesh。
static var _fp_glove_parts: Dictionary = {}
static var _fp_sleeve_upper: Mesh = null
static var _fp_sleeve_fore: Mesh = null
static var _fp_sleeve_seam: Mesh = null
static var _fp_loaded := false

var _sleeve: StandardMaterial3D
var _sleeve_plain: StandardMaterial3D
var _glove: StandardMaterial3D
var _glove_pad: StandardMaterial3D
var _glove_strap: StandardMaterial3D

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
	# 手留在默认渲染层（不吃枪的贴脸补光，那盏灯离手只有 10cm，会把手打成石膏白）。
	# 代价是逆光/阴影里会黑得看不见，所以给一点自发光当"最低可见亮度"：
	# 自发光不随朝向变化，任何角度都能看清握枪的手，也不会过曝。
	# 手套/袖子的网格带顶点 AO（缝里、指关节的暗部），所以用带顶点色的那一版材质；
	# 肘关节球是 Godot 生成的球体，没有顶点色，必须用不带顶点色的版本，否则会变黑。
	_sleeve = CharacterMaterials.sleeve(0.50, true)
	_sleeve_plain = CharacterMaterials.sleeve(0.50, false)
	_glove = CharacterMaterials.glove(0.50, true)
	_glove_pad = CharacterMaterials.glove_pad(0.50, true)
	_glove_strap = CharacterMaterials.glove_strap(0.50, true)


## 读一次 GLB，把零件按用途分好类。
static func _ensure_fp_hand_glb() -> void:
	if _fp_loaded:
		return
	_fp_loaded = true
	if not ResourceLoader.exists(FP_HAND_GLB):
		return
	var scene := load(FP_HAND_GLB) as PackedScene
	if scene == null:
		return
	var inst := scene.instantiate()
	for child in inst.get_children():
		if not (child is MeshInstance3D):
			continue
		var mi := child as MeshInstance3D
		if mi.mesh == null:
			continue
		var tag := _fp_tag_of(mi.mesh)
		if tag == "sleeve":
			# 必须按节点名分派：肩缝环 SleeveUpperSeam 以前落进了 else，
			# 前臂就变成那圈细环（真正的 SleeveFore 从没显示过），
			# 第一人称里就是一根粗管加一片翘出来的薄弧。
			if mi.name == "SleeveUpper":
				_fp_sleeve_upper = mi.mesh
			elif mi.name == "SleeveFore":
				_fp_sleeve_fore = mi.mesh
			else:
				_fp_sleeve_seam = mi.mesh
		else:
			_fp_glove_parts[mi.name] = {"mesh": mi.mesh, "tag": tag}
	inst.queue_free()


## 按 GLB 里的材质名前缀判断这块零件该用哪种材质。
static func _fp_tag_of(mesh: Mesh) -> String:
	if mesh.get_surface_count() == 0:
		return "glove"
	var src := mesh.surface_get_material(0)
	var mname := src.resource_name if src != null else ""
	if mname.begins_with("MatSleeve"):
		return "sleeve"
	if mname.begins_with("MatGlovePad"):
		return "pad"
	if mname.begins_with("MatGloveStrap"):
		return "strap"
	return "glove"


## 由 Player 在建身体时调用一次。
func setup() -> void:
	for child in get_children():
		remove_child(child)
		child.free()
	_ensure_fp_hand_glb()
	_right_hand = _make_hand("RightHand", true)
	_left_hand = _make_hand("LeftHand", false)
	add_child(_right_hand)
	add_child(_left_hand)

	_right_upper = _make_limb("RightUpper", 0.062, true)
	_right_fore = _make_limb("RightFore", 0.054, false)
	_right_elbow = _make_joint("RightElbow", 0.060)
	_left_upper = _make_limb("LeftUpper", 0.060, true)
	_left_fore = _make_limb("LeftFore", 0.052, false)
	_left_elbow = _make_joint("LeftElbow", 0.058)
	for n in [_right_upper, _right_fore, _right_elbow,
			_left_upper, _left_fore, _left_elbow]:
		add_child(n)


## 每帧：rear/front/reload 都是 arms 局部空间的 Transform3D。
## reloading 时左手改用 reload（弹匣手），松开后平滑回到护木。
func update(rear: Transform3D, front: Transform3D, reload: Transform3D,
		reloading: bool, delta: float) -> void:
	var right_target := rear
	var left_target: Transform3D = front
	if reloading:
		left_target = Transform3D(reload.basis, reload.origin - reload.basis * RELOAD_FIX)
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
	var x_axis: Vector3
	var y_axis: Vector3
	var local: Vector3
	var target := marker_t.origin
	if is_right:
		# 握把轴：从握把顶指向握把底（后倾）。右手是镜像手，拇指在 -X，
		# 所以局部 +X 沿握把向下（小指侧朝下）。
		var tilt := 0.21 if style == "pistol" else 0.26
		var down := (-up * cos(tilt) - forward * sin(tilt)).normalized()
		# 手背先朝枪右侧，再绕握把轴往后方转，让掌心从右后方包住握把。
		var around := down.cross(right).normalized()
		y_axis = (right * cos(WRAP_RIGHT) + around * sin(WRAP_RIGHT)).normalized()
		x_axis = down
		local = GRIP_CENTER
	elif style == "pistol":
		# 手枪双手叠握：左手从左侧包住右手，手背朝左，手指朝前偏右，拇指朝上。
		y_axis = -right
		var f := (forward * 0.77 + right * 0.64).normalized()
		x_axis = y_axis.cross(-f).normalized()
		local = GRIP_CENTER
		# 目标点往左、往下让出右手手指的位置。
		target += -right * 0.022 - up * 0.012
	else:
		# 左手托护木：手背朝下，手指朝枪右侧略偏前，拇指朝前。
		# 掌心贴护木底面、指段贴护木右侧面：空腔内角顶在护木右下角。
		y_axis = -up
		var f := (right * cos(FINGER_YAW_LEFT) + forward * sin(FINGER_YAW_LEFT)).normalized()
		x_axis = y_axis.cross(-f).normalized()
		local = GRIP_CORNER
		target += right * FRONT_HALF_W
	var z_axis := x_axis.cross(y_axis).normalized()
	y_axis = z_axis.cross(x_axis).normalized()
	var basis := Basis(x_axis, y_axis, z_axis)
	return Transform3D(basis, target - basis * local)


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
	# 手臂网格是单位长度（Y ∈ [-0.5, 0.5]），运行时只改 y 缩放来适配两关节间距。
	mesh.scale = Vector3(1.0, length, 1.0)


## 上臂 / 前臂：用 Blender 雕出来的袖子网格（单位长度，沿 Y）。
## 没有 GLB 时退回程序化锥形柱。
func _make_limb(name: String, radius: float, is_upper: bool) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = name
	var src: Mesh = _fp_sleeve_upper if is_upper else _fp_sleeve_fore
	if src != null:
		mesh.mesh = src
	else:
		var cyl := CylinderMesh.new()
		cyl.top_radius = radius * 0.75
		cyl.bottom_radius = radius
		cyl.height = 1.0
		cyl.radial_segments = 10
		cyl.rings = 1
		mesh.mesh = cyl
	mesh.material_override = _sleeve
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if is_upper and _fp_sleeve_seam != null:
		# 肩缝环跟着上臂一起缩放（同样是单位长度、沿 Y）。
		var seam := MeshInstance3D.new()
		seam.name = "Seam"
		seam.mesh = _fp_sleeve_seam
		seam.material_override = _sleeve
		seam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mesh.add_child(seam)
	return mesh


## 肘关节球：Godot 生成的球体没有顶点色，用不带顶点色的袖子材质。
func _make_joint(name: String, radius: float) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	mesh.name = name
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = 16
	sphere.rings = 8
	mesh.mesh = sphere
	mesh.material_override = _sleeve_plain
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mesh


## 手：Blender 雕的手套（掌心 + 四指 + 拇指 + 护指垫 + 魔术贴腕带）。
## 局部轴：手指 -Z，拇指 +X，手心 -Y（和旧的程序化手完全一致）。
func _make_hand(name: String, mirror: bool) -> Node3D:
	var root := Node3D.new()
	root.name = name
	# 镜像层：GLB 里只有一只左手网格，右手靠 X 镜像得到，拇指才会朝上。
	var holder := Node3D.new()
	holder.name = "Mirror"
	holder.scale = Vector3(-1.0 if mirror else 1.0, 1.0, 1.0)
	root.add_child(holder)
	if _fp_glove_parts.is_empty():
		_make_procedural_hand(holder)
		return root
	for key: String in _fp_glove_parts:
		var info: Dictionary = _fp_glove_parts[key]
		var mi := MeshInstance3D.new()
		mi.name = key
		mi.mesh = info["mesh"]
		mi.material_override = _glove_material(String(info["tag"]))
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		holder.add_child(mi)
	return root


func _glove_material(tag: String) -> StandardMaterial3D:
	match tag:
		"pad":
			return _glove_pad
		"strap":
			return _glove_strap
		_:
			return _glove


## 兜底：GLB 缺失时的老程序化方块手（方手掌 + 胶囊手指 + 圆柱拇指）。
func _make_procedural_hand(root: Node3D) -> Node3D:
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
