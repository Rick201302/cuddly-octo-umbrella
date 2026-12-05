class_name DeployedCamera
extends DeployedObject

## 监控摄像头：固定视角，不自动索敌，也不主动标点。只在视锥内做一次
## "能不能看见"的可见性判定，画面本身由界面层决定怎么呈现。

var _lens: Node3D
## 剩余供电时间（秒）。60 秒到点自动断电，画面变成离线状态。
var _power_left := 0.0
var _power_total := 0.0
## 上一次上报给客户端的整百分比，只在读数变化时发可靠包。
var _reported_percent := -1


func setup(id: String, owner_team: String) -> void:
	super.setup(id, owner_team)
	_power_total = GearDefs.lifetime(id)
	_power_left = _power_total


func _physics_process(delta: float) -> void:
	if _power_total <= 0.0:
		return
	# 客户端镜像不自己走表：电量由主机下发，否则两端读数会慢慢漂开。
	if visual_only:
		return
	var before := _power_left
	_power_left = maxf(0.0, _power_left - delta)
	if before > 0.0 and _power_left <= 0.0:
		# 断电但不下线：本体还在、还能被打掉，只是画面没了。
		extra["powered"] = false
		_reported_percent = -1
	var percent := int(round(power_ratio() * 100.0))
	if percent != _reported_percent:
		_reported_percent = percent
		_report_net_state()


## 0.0~1.0，窗口左上角那个 100→0 的读数就是这个乘 100。
func power_ratio() -> float:
	if _power_total <= 0.0:
		return 1.0
	return clampf(_power_left / _power_total, 0.0, 1.0)


func is_powered() -> bool:
	return _power_total <= 0.0 or _power_left > 0.0


## 状态包里的电量比例；主机每变 1% 报一次。
func net_power() -> float:
	return power_ratio()


## 客户端写回主机下发的电量：窗口读数立刻对齐，断电状态也跟着变。
func apply_net_power(ratio: float) -> void:
	if _power_total <= 0.0:
		return
	_power_left = _power_total * clampf(ratio, 0.0, 1.0)
	extra["powered"] = _power_left > 0.0


func _build_collision() -> void:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.2, 0.14, 0.26)
	shape.shape = box
	shape.position.y = 0.07
	add_child(shape)


func _build_visual() -> Node3D:
	var root := Node3D.new()
	var body := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.18, 0.12, 0.24)
	body.mesh = mesh
	body.material_override = _mat(Color(0.22, 0.23, 0.22), 0.55)
	body.position.y = 0.07
	root.add_child(body)
	_lens = MeshInstance3D.new()
	var lens_mesh := CylinderMesh.new()
	lens_mesh.top_radius = 0.035
	lens_mesh.bottom_radius = 0.045
	lens_mesh.height = 0.06
	_lens.mesh = lens_mesh
	_lens.material_override = _mat(Color(0.06, 0.06, 0.07), 0.15)
	_lens.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	_lens.position = Vector3(0.0, 0.07, -0.14)
	root.add_child(_lens)
	# 一小截支架：让本体在远处也能被认出来，符合"本体可辨认"。
	var arm := MeshInstance3D.new()
	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3(0.04, 0.04, 0.16)
	arm.mesh = arm_mesh
	arm.material_override = _mat(Color(0.32, 0.32, 0.3), 0.5)
	arm.position = Vector3(0.0, 0.05, 0.18)
	root.add_child(arm)
	return root


func _mat(color: Color, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	return mat


## 摄像头自己的相机变换：镜头稍向前上方看，给界面层当子视口用。
func view_transform() -> Transform3D:
	return global_transform * Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-8.0)), Vector3(0.0, 0.07, -0.14))


## 只在视锥内、且没有墙体遮挡的敌方目标。返回的是 Node3D 数组，不做任何 UI。
func visible_targets() -> Array:
	var entry := GearDefs.def(def_id)
	var distance := float(entry.get("view_distance", 45.0))
	var half_cone := cos(deg_to_rad(float(entry.get("view_cone_deg", 70.0)) * 0.5))
	var forward := -global_transform.basis.z
	var groups: Array = []
	# 谁装的摄像头，看的就是对面：和地雷同一套阵营约定。
	if team == "player":
		groups = ["enemies"]
	else:
		groups = ["player", "remote_players"]
	var found: Array = []
	for group in groups:
		for node in get_tree().get_nodes_in_group(group):
			if not (node is Node3D) or not is_instance_valid(node):
				continue
			# 尸体不进画面：目标数只算还站着的。
			if _is_corpse(node):
				continue
			var offset: Vector3 = node.global_position + Vector3(0.0, 1.2, 0.0) - global_position
			if offset.length() > distance:
				continue
			if forward.dot(offset.normalized()) < half_cone:
				continue
			if _blocked(global_position, node.global_position + Vector3(0.0, 1.2, 0.0)):
				continue
			found.append(node)
	return found


## 倒地/阵亡的单位对摄像头来说是背景，不是目标。
func _is_corpse(node: Node) -> bool:
	if node.has_method("is_dead") and bool(node.call("is_dead")):
		return true
	var dead_flag: Variant = node.get("dead")
	if dead_flag is bool and bool(dead_flag):
		return true
	var downed_flag: Variant = node.get("downed")
	if downed_flag is bool and bool(downed_flag):
		return true
	var health_flag: Variant = node.get("health")
	if health_flag is float and float(health_flag) <= 0.0:
		return true
	return false


## 给界面层的一次性快照：位置/朝向/目标数都在里面，不暴露坐标细节。
func snapshot() -> Dictionary:
	var targets := visible_targets()
	var data := info()
	data["view"] = {
		"position": global_position,
		"forward": -global_transform.basis.z,
		"targets": targets.size(),
		"powered": is_powered(),
		"power": power_ratio(),
	}
	return data


func _blocked(from: Vector3, to: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(from, to, GearDefs.COLLISION_LAYER)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)
	return not hit.is_empty()
