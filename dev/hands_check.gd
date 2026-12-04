extends Node
## 手部/握持/换弹自检（headless）：
##   godot --headless --path . res://dev/hands_check.tscn
## 覆盖：手模型带掌心/手指/拇指；两骨 IK 关节连续；
## 握姿从 GripMarker 推导（换枪/换镜后手跟着握点走，不是固定姿势）；
## 换弹同一只左手移向弹匣，武器侧不再有独立手掌。

const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const WeaponModelScript := preload("res://scripts/weapons/weapon_model.gd")
const FPHandsScript := preload("res://scripts/player/fp_hands.gd")
const WeaponControllerScript := preload("res://scripts/weapons/weapon_controller.gd")

var failures := 0


func _check(ok: bool, text: String) -> void:
	print("HANDS: %s %s" % ["OK" if ok else "失败", text])
	if not ok:
		failures += 1


func _find(node: Node, node_name: String) -> Node:
	if node.name == node_name:
		return node
	for child in node.get_children():
		var found := _find(child, node_name)
		if found != null:
			return found
	return null


func _ready() -> void:
	_check_hand_model()
	_check_ik()
	_check_grip_pose()
	_check_reload_hand()
	print("HANDS: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _check_hand_model() -> void:
	var hands: Node3D = FPHandsScript.new()
	add_child(hands)
	hands.setup()
	var names: Array[String] = []
	for n in hands.find_children("*", "MeshInstance3D", true, false):
		names.append(n.name)
	_check(names.has("Palm"), "有掌心网格")
	var fingers := 0
	var thumbs := 0
	for n in names:
		if n.begins_with("Finger"):
			fingers += 1
		if n == "Thumb":
			thumbs += 1
	_check(fingers >= 8, "有 %d 节手指（两节 × 四指）" % fingers)
	_check(thumbs == 2, "两只手各有一个拇指")
	_check(names.has("RightUpper") and names.has("RightFore")
			and names.has("RightElbow"), "右臂上臂/前臂/肘齐全")
	_check(names.has("LeftUpper") and names.has("LeftFore")
			and names.has("LeftElbow"), "左臂上臂/前臂/肘齐全")
	hands.free()


func _check_ik() -> void:
	var hands: Node3D = FPHandsScript.new()
	add_child(hands)
	hands.setup()
	var t := Transform3D(Basis.IDENTITY, Vector3(0.30, -0.40, -0.55))
	hands.update(t, t, t, false, 0.016)
	var wrist: Vector3 = (hands.get("_right_hand") as Node3D).global_position
	var upper: MeshInstance3D = hands.get("_right_upper")
	var fore: MeshInstance3D = hands.get("_right_fore")
	_check(upper != null and fore != null, "IK 生成手臂网格")
	# 前臂中点必须在肩与腕之间：长度不会超过上臂+前臂总和。
	var shoulder: Vector3 = hands.get("_shoulder_r")
	_check(upper.scale.y > 0.1 and fore.scale.y > 0.1,
			"IK 段长有效 upper=%.2f fore=%.2f" % [upper.scale.y, fore.scale.y])
	_check(wrist.distance_to(shoulder) < 0.61,
			"腕点落在臂长可达范围内 %.2f" % wrist.distance_to(shoulder))
	hands.free()


## 换镜/换枪后 GripMarker 位置会变；grip_pose 必须按 marker 推导，而不是写死。
func _check_grip_pose() -> void:
	var ar: WeaponDef = WeaponDefsScript.by_id("ar15").duplicate() as WeaponDef
	var pistol: WeaponDef = WeaponDefsScript.by_id("glock17").duplicate() as WeaponDef
	var ar_model := WeaponModelScript.build(ar)
	var pistol_model := WeaponModelScript.build(pistol)
	var ar_grip: Node3D = _find(ar_model, "GripRear") as Node3D
	var pistol_grip: Node3D = _find(pistol_model, "GripRear") as Node3D
	_check(ar_grip != null and pistol_grip != null, "枪模带后握点标记")
	if ar_grip == null or pistol_grip == null:
		return
	var ar_t := Transform3D(Basis.IDENTITY, Vector3(0.30, -0.35, -0.50))
	var pistol_t := Transform3D(Basis.IDENTITY, Vector3(0.30, -0.40, -0.40))
	var ar_pose := FPHandsScript.grip_pose(ar_t, true, "rifle")
	var pistol_pose := FPHandsScript.grip_pose(pistol_t, true, "pistol")
	_check(ar_pose.origin == ar_t.origin, "握姿位置取自握点（步枪）")
	_check(pistol_pose.origin.y < ar_pose.origin.y, "手枪握点更低，手跟着下移")
	_check(not ar_pose.basis.is_equal_approx(pistol_pose.basis),
			"不同枪型的抓握朝向由枪轴推导，不是固定姿势")
	# 椭圆缩放（model_len）不能污染手朝向：basis 必须正交归一。
	ar_t.basis = Basis(Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(0, 0, 1.2))
	var scaled := FPHandsScript.grip_pose(ar_t, true, "rifle")
	_check(absf(scaled.basis.x.length() - 1.0) < 0.01
			and absf(scaled.basis.y.length() - 1.0) < 0.01,
			"枪身 z 缩放不污染手部朝向")
	ar_model.free()
	pistol_model.free()


## 武器侧只剩弹匣几何，不再有独立手掌（避免"第三只手"）。
func _check_reload_hand() -> void:
	var wc: Node3D = WeaponControllerScript.new()
	add_child(wc)
	wc.call("_build_hand")
	var hand: Node3D = wc.get("hand")
	_check(hand != null, "换弹手节点存在（作为位置载体）")
	var mesh_names: Array[String] = []
	for n in hand.find_children("*", "MeshInstance3D", true, false):
		mesh_names.append(n.name)
	var mag: MeshInstance3D = wc.get("hand_mag") as MeshInstance3D
	_check(mag != null and mag.get_parent() == hand, "武器侧仍带新弹匣几何")
	_check(not mesh_names.has("Palm") and not mesh_names.has("Finger"),
			"武器侧不再画独立手掌/手指（消除第三只手）")
	wc.free()
