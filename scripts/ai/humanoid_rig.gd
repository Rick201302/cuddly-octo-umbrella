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
## 保留这个入口给老调用方（remote_player.gd 也在用）；实现已统一到 set_spine，
## 否则两处各写一次 spine，后写的会把先写的覆盖掉。
func set_lean(pitch: float, roll: float) -> void:
	set_spine(pitch, roll)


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

## —— 动画层接口（humanoid_motion.gd 用）—————————————————————————————
## 上面那些函数是「自己算角度自己写」，下面这些是「别人算好角度我照着写」。
## 统一由 _apply_spine / _apply_head / _set_pelvis_offset 三个单写点落地，
## 避免多个入口抢同一根骨——谁最后写谁赢的话，姿态会随调用顺序乱跳。

## 头骨静止高度（骨架局部，米）：眼睛/观察点都相对它算 pitch。
const HEAD_REST_Y := 1.56
## 头的偏航/俯仰限幅（弧度，约 ±66° / ±34°）。真人回头上限也就这个量级，
## 再大脖子会拧成橡皮人，而且头是上了骨的 Mesh，超限会明显穿模。
const HEAD_YAW_MAX := 1.15
const HEAD_PITCH_MAX := 0.6
## 头追踪目标的跟随速度（1/秒）。帧率无关：k = 1 - exp(-ω·dt)。
const HEAD_TRACK_OMEGA := 14.0

## 换弹时躯干下沉/侧转的满量（w=1 时叠加到 spine 上，弧度）。
const RELOAD_PITCH := -0.14
const RELOAD_ROLL := 0.09

## 倒地姿态（t=1 时）：骨盆下沉量（米）、前倾、侧翻、大腿前摆、膝后折，
## 以及躯干/头再往前垂多少。这组数配合起来是「膝盖先软、再侧倒」的跪倒，
## 不是原地瞬移 90°。
const DEATH_HIP_DROP := 0.42
const DEATH_HIP_FWD := 0.05
const DEATH_PELVIS_PITCH := -0.30
const DEATH_PELVIS_ROLL := 0.42
const DEATH_THIGH := 1.15
const DEATH_KNEE := 2.1
const DEATH_SPINE_PITCH := -0.35
const DEATH_HEAD_PITCH := -0.35

## 当前躯干三轴（弧度，符号见 set_spine）与换弹/死亡权重。
var _spine_pitch := 0.0
var _spine_roll := 0.0
var _spine_yaw := 0.0
var _reload_w := 0.0
var _death_t := 0.0
## 头相对躯干的偏航/俯仰（已限幅、已平滑）。
var _head_yaw := 0.0
var _head_pitch := 0.0


## 躯干三轴：pitch 正 = 后仰、负 = 前倾；roll 绕 +Z；yaw 绕 +Y。
## 换弹偏移和倒地垂头在内部合成，调用方只管给主姿态。
func set_spine(pitch: float, roll: float, yaw: float = 0.0) -> void:
	_spine_pitch = pitch
	_spine_roll = roll
	_spine_yaw = yaw
	_apply_spine()
	_apply_head()


## 换弹姿态权重 0..1：躯干前倾下沉一点、向持枪侧微转，头跟着压低。
## 只动 spine/head —— 手臂和弹匣挂在上半身节点上，不在骨架里，这里碰不到。
func set_reload_pose(w: float) -> void:
	_reload_w = clampf(w, 0.0, 1.0)
	_apply_spine()
	_apply_head()


## 头看向骨架局部坐标里的一个点。yaw/pitch 各自限幅后按 delta 平滑跟随。
## 目标可以很远（比如前方 5 米的敌人），只取它相对头的方向。
func set_head_look(target_local: Vector3, delta: float = 1.0 / 60.0) -> void:
	if skeleton == null or not _idx.has("head"):
		return
	var dx := target_local.x
	var dy := target_local.y - HEAD_REST_Y
	var dz := target_local.z
	var flat := sqrt(dx * dx + dz * dz)
	var yaw_t := 0.0
	var pitch_t := 0.0
	if flat > 0.0001:
		# 绕 +Y 正角把 -Z 转向 -X，所以 +X 方向要取负号（和 enemy.gd 老公式一致）。
		yaw_t = clampf(atan2(-dx, -dz), -HEAD_YAW_MAX, HEAD_YAW_MAX)
		pitch_t = clampf(atan2(dy, flat), -HEAD_PITCH_MAX, HEAD_PITCH_MAX)
	var k := 1.0 - exp(-HEAD_TRACK_OMEGA * clampf(delta, 0.0, 0.1))
	_head_yaw = lerpf(_head_yaw, yaw_t, k)
	_head_pitch = lerpf(_head_pitch, pitch_t, k)
	_apply_head()


## 骨盆 sway（左右/上下/前后，米）。相对静止位置的偏移量，不是绝对坐标。
func set_pelvis_sway(offset: Vector3) -> void:
	if _death_t > 0.0:
		return
	_set_pelvis_offset(offset)


## 腿部姿态转调（步态摆动与膝屈由动画层算好）。
func set_leg_pose(swing_l: float, swing_r: float, knee_l: float, knee_r: float) -> void:
	if skeleton == null:
		return
	_apply_leg_pose(swing_l, swing_r, knee_l, knee_r)


## 死亡倒地：t 从 0 走到 1（约 0.45 秒）呈现「膝盖发软 → 跪倒 → 躯干前垂」。
## 内部用 smoothstep 缓动，开头慢、中间快、落地前再收一下，比匀速像人。
func set_death_collapse(t: float) -> void:
	if skeleton == null:
		return
	_death_t = clampf(t, 0.0, 1.0)
	var e := _death_ease(_death_t)
	if _idx.has("pelvis"):
		var idx := int(_idx["pelvis"])
		skeleton.set_bone_pose_position(idx,
			Vector3(0.0, 0.95 - DEATH_HIP_DROP * e, DEATH_HIP_FWD * e))
		skeleton.set_bone_pose_rotation(idx,
			Quaternion(Vector3.RIGHT, DEATH_PELVIS_PITCH * e)
			* Quaternion(Vector3.BACK, DEATH_PELVIS_ROLL * e))
	# 两条腿不同步折：差一点点角度，倒地看起来才不是对称的机械动作。
	_apply_leg_pose(DEATH_THIGH * e, DEATH_THIGH * e * 0.92,
		-DEATH_KNEE * e, -DEATH_KNEE * e * 0.88)
	_apply_spine()
	_apply_head()


## smoothstep：0→1 的 S 形缓动，端点导数为 0。
func _death_ease(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)


## spine 的唯一写入点：主姿态 + 换弹偏移 + 倒地前垂，一次合成一个四元数。
func _apply_spine() -> void:
	if skeleton == null or not _idx.has("spine"):
		return
	var pitch := _spine_pitch + RELOAD_PITCH * _reload_w
	var roll := _spine_roll + RELOAD_ROLL * _reload_w
	var yaw := _spine_yaw
	if _death_t > 0.0:
		pitch += DEATH_SPINE_PITCH * _death_ease(_death_t)
	skeleton.set_bone_pose_rotation(int(_idx["spine"]),
		Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.RIGHT, pitch)
		* Quaternion(Vector3.BACK, roll))


## head 的唯一写入点：反向补偿一半躯干角（否则整个人像在点头），
## 再叠上「看目标」的偏航/俯仰；倒地时额外垂头。
func _apply_head() -> void:
	if skeleton == null or not _idx.has("head"):
		return
	# 符号：头骨的 pitch 正 = 抬下巴（和 spine 同向），所以躯干前倾要减、
	# 「看目标」的俯仰直接加。
	var pitch := -_spine_pitch * 0.5 + _head_pitch
	var roll := -_spine_roll * 0.5
	var yaw := _head_yaw - _spine_yaw * 0.5
	if _death_t > 0.0:
		pitch += DEATH_HEAD_PITCH * _death_ease(_death_t)
	skeleton.set_bone_pose_rotation(int(_idx["head"]),
		Quaternion(Vector3.UP, yaw) * Quaternion(Vector3.RIGHT, pitch)
		* Quaternion(Vector3.BACK, roll))
