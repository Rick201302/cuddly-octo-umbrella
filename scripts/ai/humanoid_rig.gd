class_name HumanoidRig
extends RefCounted

## 程序化人形骨架：Skeleton3D + BoneAttachment3D。
##
## 现有角色是「一堆方盒子拼的人形」：躯干、头、两条腿、手臂和枪都是独立 Mesh。
## 这里不建蒙皮权重（那是另一件事：要把网格合并再算 vertex weight），
## 而是搭一套真骨架，把已有部件挂到骨头上 —— 部件仍是独立 Mesh，但由骨骼驱动。
##
## 骨头（7 根）：骨盆 pelvis / 胸椎 spine / 头 head /
## 左右大腿 thigh_l, thigh_r / 左右小腿 shin_l, shin_r。
## 小腿骨 + 膝是「真屈膝」的前提：蹲下时大腿前摆 θ、小腿绕膝后折 2θ、脚掌反向补偿，
## 髋（骨盆）按两段腿长的余弦自然下沉；旧版是整条腿 scale.y 压短，近看像被压矮。
## 手臂和枪**故意不上骨**：它们与枪口 Marker、护甲板位置必须保持刚性一致，
## 跟着胸椎摆会把弹道起点和玩家看到的外观拆开。要动手臂，先解决射线与外观同步。
##
## 坐标系与原人形一致：脚 y=0，髋 0.95，胸 1.15，头 1.56（再乘 body_scale）。
## 大腿骨放在髋关节高度（和 pelvis 同高、只左右分开）：摆腿绕的是髋，
## 与 enemy.gd 里腿枢轴 / HM_HIP_Y 对齐，胶囊大腿的上端才不会被甩出髋部。
## 小腿骨放在膝盖（大腿末端 0.45），脚掌挂在踝关节（小腿末端 0.43）。

## 两段腿长（米，body_scale = 1）：膝在髋下 0.45、踝在膝下 0.43。
## 和 enemy.gd 的 HM_THIGH / HM_SHIN 是同一组数 —— 蹲姿的髋下沉量由这两段反解，
## 两边不一致就会「蹲下去脚陷进地板」或「人悬在半空」。
const THIGH_LEN := 0.45
const SHIN_LEN := 0.43

## 骨骼定义：pos 是相对父骨静止位置的偏移（米）。
const BONES := [
	{"name": "pelvis", "parent": "", "pos": Vector3(0.0, 0.95, 0.0)},
	{"name": "spine", "parent": "pelvis", "pos": Vector3(0.0, 0.20, 0.0)},
	{"name": "head", "parent": "spine", "pos": Vector3(0.0, 0.41, 0.0)},
	{"name": "thigh_l", "parent": "pelvis", "pos": Vector3(-0.135, 0.0, 0.0)},
	{"name": "thigh_r", "parent": "pelvis", "pos": Vector3(0.135, 0.0, 0.0)},
	{"name": "shin_l", "parent": "thigh_l", "pos": Vector3(0.0, -THIGH_LEN, 0.0)},
	{"name": "shin_r", "parent": "thigh_r", "pos": Vector3(0.0, -THIGH_LEN, 0.0)},
]

const SWING_MAX := 0.5
const BOB_MAX := 0.022
## 步态里的膝屈峰值（弧度，约 26°）：腿往后摆的那半周期小腿折起来抬脚，落地时收直。
const KNEE_GAIT := 0.44
## 蹲姿大腿前摆角的上限（弧度，约 69°）。再深小腿就折进大腿里了；
## 小体型（body_scale < 1）按腿长反解出的角度也落在这条线以内。
const CROUCH_THETA_MAX := 1.2

var skeleton: Skeleton3D

var _idx: Dictionary = {}
## 每根骨的静止世界矩阵（相对 skeleton）。挂件时用它直接算局部变换，
## 不依赖 BoneAttachment3D 是否已经同步过——建模型那一帧它还没更新。
var _rest_global: Dictionary = {}
var _swing := 0.0
var _swing_sign := 1.0
## 当前蹲姿的大腿前摆角（弧度）。由 enemy.gd 按两段腿长反解后传进来，
## 这里不自己算下沉量：模型根降多少是敌人的事，骨架只管关节角。
var _crouch_theta := 0.0
## 上一次写进骨头里的腿部姿态 (swing_l, swing_r, knee_l, knee_r)。
## 蹲姿角度在两次走路更新之间变了也能立刻重算，不必等下一帧 animate_locomotion。
var _last_pose: Array[float] = [0.0, 0.0, 0.0, 0.0]
## shin_l / shin_r → 踝关节节点。脚掌在这里反向补偿，鞋底始终水平贴地。
var _feet: Dictionary = {}


## 在 parent 下建骨架，返回 Skeleton3D。parent 通常就是角色的 Body 节点。
func build(parent: Node3D) -> Skeleton3D:
	if parent == null:
		return null
	skeleton = Skeleton3D.new()
	skeleton.name = "Rig"
	parent.add_child(skeleton)
	for bone: Dictionary in BONES:
		var idx := skeleton.get_bone_count()
		var bone_name := String(bone["name"])
		var local := Transform3D(Basis(), bone["pos"])
		skeleton.add_bone(bone_name)
		var parent_name := String(bone["parent"])
		var parent_rest := Transform3D.IDENTITY
		if parent_name != "" and _idx.has(parent_name):
			skeleton.set_bone_parent(idx, int(_idx[parent_name]))
			parent_rest = _rest_global[parent_name]
		skeleton.set_bone_rest(idx, local)
		_idx[bone_name] = idx
		_rest_global[bone_name] = parent_rest * local
	skeleton.reset_bone_poses()
	return skeleton


## 把一个已有节点挂到骨头上，并保持它当前的世界位置不变（上骨不该让模型跳动）。
## 局部变换是手算的：att 的最终变换 = skeleton 世界矩阵 × 骨静止矩阵。
## 不能用 reparent(keep_global=true)——建模型那一帧 BoneAttachment3D 还没跟骨同步，
## 它会把当前（单位矩阵）世界变换当成父变换，挂上去的位置全是错的。
func attach(bone: String, node: Node3D) -> void:
	if skeleton == null or node == null or not _idx.has(bone):
		return
	var att := BoneAttachment3D.new()
	att.bone_name = bone
	skeleton.add_child(att)
	var att_world := skeleton.global_transform * Transform3D(_rest_global[bone])
	var keep := node.global_transform
	node.reparent(att, false)
	node.transform = att_world.affine_inverse() * keep


## 没上骨的散件（护甲板、识别条等）批量挂到同一根骨上：只收 MeshInstance3D，
## 别的子节点（Marker、灯光）留在原处，避免把射线锚点也一起搬走。
func attach_loose_meshes(bone: String, parent: Node3D) -> void:
	if parent == null or skeleton == null:
		return
	var targets: Array[MeshInstance3D] = []
	for child in parent.get_children():
		if child is MeshInstance3D:
			targets.append(child)
	for node in targets:
		attach(bone, node)


## 脚掌（踝关节 + 靴子）挂到 shin 骨并登记：屈膝和走路时由 _apply_leg_pose 反向补偿，
## 鞋底始终水平。不再加第三根脚骨——补偿角写在踝关节自己的局部 rotation.x 上就够了。
func attach_foot(bone: String, node: Node3D) -> void:
	if skeleton == null or node == null or not _idx.has(bone):
		return
	attach(bone, node)
	_feet[bone] = node


func has_bone(bone: String) -> bool:
	return _idx.has(bone)


## 当前腿姿态下，踝关节相对髋抬高了多少（骨骼局部单位，未乘角色缩放）。
##
## 为什么不在调用方用公式算：蹲姿角度会和走路摆动（swing/knee）叠加，
## 公式 (L1+L2)(1-cosθ) 只对"纯蹲、腿不动"成立，实测会差 5~8cm，脚就陷地。
## 直接量骨骼的世界位置，无论叠加了什么姿态，回报的都是真实抬升量。
func ankle_lift() -> float:
	if skeleton == null or not _idx.has("thigh_l") or not _idx.has("shin_l"):
		return 0.0
	var hip_xf := skeleton.get_bone_global_pose(int(_idx["thigh_l"]))
	var shin_xf := skeleton.get_bone_global_pose(int(_idx["shin_l"]))
	var hip := hip_xf.origin
	# shin 骨原点在膝盖，踝在它下方 SHIN_LEN（沿小腿骨的局部 -Y）。
	var ankle := shin_xf.origin + shin_xf.basis * Vector3(0.0, -SHIN_LEN, 0.0)
	var straight := THIGH_LEN + SHIN_LEN
	return clampf(straight - (hip.y - ankle.y), 0.0, straight * 0.75)


## 走路/站立：大腿前后摆 + 膝盖随步态微屈 + 骨盆轻微起伏。
## speed 取水平速度；phase 由调用方累加（各角色步伐不同步才像一群人）。
func animate_locomotion(delta: float, speed: float, phase: float) -> void:
	if skeleton == null:
		return
	# 站立时摆幅平滑收回，不要从跑直接切成定格。
	var target := 1.0 if speed > 0.4 else 0.0
	_swing = lerpf(_swing, target, clampf(delta * 8.0, 0.0, 1.0))
	var swing := sin(phase) * SWING_MAX * _swing
	# 膝随步态微屈：腿往后摆的那半周期（sin < 0）小腿折起抬脚，两条腿差半个周期。
	# 旧版只转大腿，靴子整块跟着大腿划圈，脚踝没有折点。
	var knee_l := -KNEE_GAIT * _swing * maxf(0.0, -sin(phase))
	var knee_r := -KNEE_GAIT * _swing * maxf(0.0, sin(phase))
	_apply_leg_pose(swing, -swing, knee_l, knee_r)
	# 每迈一步身体下沉一次：幅度跟摆幅走，站着时为 0。
	_swing_sign = -_swing_sign
	var bob := (absf(sin(phase)) - 0.5) * BOB_MAX * _swing
	_set_pelvis_offset(Vector3(0.0, bob, 0.0))


## 蹲姿：theta 是大腿前摆角（弧度），小腿相对大腿后折 2θ，踝关节反向补偿。
## 这个 2θ 的配比不是随手定的：大腿 0.45、小腿 0.43 两段几乎等长，
## 后折 2θ 之后小腿的绝对角正好是 −θ，踝关节落回髋的正下方
## （横向只差 (L2−L1)·sinθ ≈ 2 cm），髋的下降量就是 (L1+L2)(1−cosθ)。
## 调用方（enemy.gd）把模型根下沉同样多，脚就还踩在地面上。
func set_crouch(theta: float) -> void:
	if skeleton == null:
		return
	var want := clampf(theta, 0.0, CROUCH_THETA_MAX)
	if is_equal_approx(want, _crouch_theta):
		return
	_crouch_theta = want
	_apply_leg_pose(_last_pose[0], _last_pose[1], _last_pose[2], _last_pose[3])


## 身体前倾/侧倾（冲刺、受击、探头）。角度很小，肉眼只当姿态变化。
func set_lean(pitch: float, roll: float) -> void:
	if skeleton == null:
		return
	if _idx.has("spine"):
		skeleton.set_bone_pose_rotation(int(_idx["spine"]),
			Quaternion(Vector3.RIGHT, pitch) * Quaternion(Vector3.BACK, roll))
	# 头反向补偿一半，避免整个人像在点头。
	if _idx.has("head"):
		skeleton.set_bone_pose_rotation(int(_idx["head"]),
			Quaternion(Vector3.RIGHT, -pitch * 0.5) * Quaternion(Vector3.BACK, -roll * 0.5))


## 大腿额外抬起的角度（替身同步蹲姿时用，叠加在走路摆动之上）。
func add_thigh_lift(angle: float) -> void:
	if skeleton == null:
		return
	for bone: String in ["thigh_l", "thigh_r"]:
		if not _idx.has(bone):
			continue
		var idx := int(_idx[bone])
		var cur := skeleton.get_bone_pose_rotation(idx)
		skeleton.set_bone_pose_rotation(idx, cur * Quaternion(Vector3.RIGHT, angle))


## 腿部姿态的唯一写入点：走路摆动和蹲姿在这里合成，不会有两个函数抢同一根骨。
## 大腿绝对前摆 = 蹲姿 θ + 步态摆动；小腿相对大腿折 = −2θ + 步态膝屈；
## 脚掌把（大腿 + 小腿）的旋转整体反向抵消，鞋底保持水平贴地。
func _apply_leg_pose(swing_l: float, swing_r: float, knee_l: float, knee_r: float) -> void:
	_last_pose[0] = swing_l
	_last_pose[1] = swing_r
	_last_pose[2] = knee_l
	_last_pose[3] = knee_r
	_apply_one_leg("l", swing_l, knee_l)
	_apply_one_leg("r", swing_r, knee_r)


func _apply_one_leg(side: String, swing: float, knee: float) -> void:
	var thigh_rot := _crouch_theta + swing
	var shin_rot := -2.0 * _crouch_theta + knee
	_set_rotation("thigh_" + side, thigh_rot)
	_set_rotation("shin_" + side, shin_rot)
	var foot: Node3D = _feet.get("shin_" + side) as Node3D
	if foot != null:
		# 只写 rotation.x：位置由踝关节跟着骨走，不碰缩放。
		foot.rotation.x = -(thigh_rot + shin_rot)


func _set_rotation(bone: String, angle: float) -> void:
	if not _idx.has(bone):
		return
	skeleton.set_bone_pose_rotation(int(_idx[bone]), Quaternion(Vector3.RIGHT, angle))


## 骨盆 pose position 是绝对量（不是相对 rest 的增量），所以要把 rest 的 0.95 加回去。
func _set_pelvis_offset(offset: Vector3) -> void:
	if not _idx.has("pelvis"):
		return
	var rest := Transform3D(Basis(), Vector3(0.0, 0.95, 0.0))
	skeleton.set_bone_pose_position(int(_idx["pelvis"]), rest.origin + offset)
