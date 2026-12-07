extends StaticBody3D

## 训练场人形靶：命中后向后倒下、1.6 秒自动复位；可配置左右移动。
## 脚本必须挂在 StaticBody3D 上——玩家射击射线打到的碰撞体就是它，
## 挂在外层空节点上的话射线命中后找不到 take_damage，靶子永远不倒。

## head 为 true 表示这一发打在头部区域（按命中点高度判定，见 take_damage_at）。
signal hit(head: bool)

## 头部判定高度（靶局部坐标）：碰撞盒总高 1.75 米，头部圆盘在 1.6 米，
## 留 0.23 米容差，打在最上面那一段都算爆头。
const HEAD_LINE := 1.47

var _hinge: Node3D
var _shape: CollisionShape3D
var _down := false
var _base_x := 0.0
## 左右移动：travel 是单侧行程（米），speed 是角速度。
var travel := 0.0
var move_speed := 0.0
var _phase := 0.0


## 人形靶：躯干板 + 头部圆盘 + 支架，总高约 1.7 米。
func build(width: float, height: float, color: Color) -> void:
	collision_layer = 4
	collision_mask = 0
	_base_x = position.x

	# 真人尺寸：总高约 1.75 米，碰撞覆盖躯干和头，
	# 瞄准胸口（1.2 米）必须能打中，不能像旧版那样只有 1.1 米高。
	const TOTAL_H := 1.75
	const HEAD_Y := 1.60
	const TORSO_CY := 1.02
	var torso_h := height * 1.35

	_shape = CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(maxf(width, 0.5) * 1.15, TOTAL_H, 0.12)
	_shape.shape = box
	_shape.position = Vector3(0.0, TOTAL_H * 0.5, 0.0)
	add_child(_shape)

	# 铰链放在头顶高度，命中后整块靶面向后倒。
	_hinge = Node3D.new()
	_hinge.position = Vector3(0.0, TOTAL_H, 0.0)
	add_child(_hinge)

	var plate := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(width, torso_h, 0.06)
	plate.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = 0.35
	mat.roughness = 0.55
	plate.material_override = mat
	plate.position = Vector3(0.0, TORSO_CY - TOTAL_H, 0.0)
	_hinge.add_child(plate)

	# 头部圆盘：人形轮廓靠它一眼可辨。
	var head := MeshInstance3D.new()
	var head_mesh := CylinderMesh.new()
	head_mesh.top_radius = 0.13
	head_mesh.bottom_radius = 0.13
	head_mesh.height = 0.05
	head_mesh.radial_segments = 16
	head.mesh = head_mesh
	head.material_override = mat
	head.rotation.x = PI * 0.5
	head.position = Vector3(0.0, HEAD_Y - TOTAL_H, 0.0)
	_hinge.add_child(head)

	# 中心白色瞄准环（胸口）。
	var mark := MeshInstance3D.new()
	var mark_mesh := BoxMesh.new()
	mark_mesh.size = Vector3(width * 0.26, width * 0.26, 0.02)
	mark.mesh = mark_mesh
	var mark_mat := StandardMaterial3D.new()
	mark_mat.albedo_color = Color(0.92, 0.92, 0.90)
	mark_mat.emission_enabled = true
	mark_mat.emission = Color(0.5, 0.5, 0.47)
	mark.material_override = mark_mat
	mark.position = Vector3(0.0, TORSO_CY - TOTAL_H, 0.045)
	_hinge.add_child(mark)

	# 支架腿（纯视觉，不挡子弹）。
	for side in [-1.0, 1.0]:
		var leg := MeshInstance3D.new()
		var leg_mesh := BoxMesh.new()
		leg_mesh.size = Vector3(0.07, TOTAL_H, 0.07)
		leg.mesh = leg_mesh
		var leg_mat := StandardMaterial3D.new()
		leg_mat.albedo_color = Color(0.16, 0.16, 0.17)
		leg.material_override = leg_mat
		leg.position = Vector3(side * (width * 0.38), TOTAL_H * 0.5, -0.10)
		add_child(leg)


func set_motion(range_x: float, speed: float, phase := 0.0) -> void:
	travel = range_x
	move_speed = speed
	_phase = phase


func _physics_process(delta: float) -> void:
	if travel <= 0.001 or move_speed <= 0.001:
		return
	_phase += delta * move_speed
	position.x = _base_x + sin(_phase) * travel


## 武器没给命中点时（旧调用、脚本直接扣血）按躯干算，行为与以前一致。
func take_damage(amount: float) -> void:
	take_damage_at(amount, global_position + Vector3(0.0, 1.0, 0.0))


## 武器命中回调（带命中点）：命中即向后倒并暂时取消碰撞，复位前不重复计数。
## 判头只看命中点相对靶底座的绝对高度，不依赖玩家站位。
func take_damage_at(amount: float, hit_pos: Vector3) -> void:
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
