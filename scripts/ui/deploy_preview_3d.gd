class_name DeployPreview3D
extends Node3D

## 放置预览：在世界里画一个半透明的"幽灵"部署物，告诉玩家放在哪、能不能放。
##
## 只读后端：player.deployer 的 selected_id / available_ids() / can_place()。
## 颜色由 can_place() 的 ok 决定 —— 可放是白，不可放是红；失败原因交给
## HUD 面板翻译成中文（这里只保留原始 reason，不做文案）。
##
## 只有打开建造模式（B 键，DeployController.build_mode）才画幽灵：
## 建造模式之外左键是开枪，地上挂着半透明幽灵会误导玩家以为能放。
## 也不再"借用"第一种可部署物 —— 建造模式打开时 toggle_build_mode()
## 已经选好当前类型，Z 键在类型之间轮换；借用会写后端的 selected_id
## 再 clear_selection()，打断正在读条的放置。这里只读后端状态。

## 可放置：幽灵是白的。
const COLOR_OK := Color(0.92, 0.96, 1.0, 0.42)
## 不可放置：幽灵是红的。
const COLOR_BLOCKED := Color(0.95, 0.32, 0.28, 0.48)
## 放置距离上限，和 DeployController.PLACE_RANGE 一致（只用于画落点）。
const PLACE_RANGE := 3.4

## 幽灵的当前部署物 id。
var preview_id := ""
## 最近一次 can_place() 的原始返回（空字典 = 这一帧没有可评估的部署物）。
var check: Dictionary = {}
## 幽灵落点（世界坐标）与地面法线。
var ghost_point := Vector3.ZERO
var ghost_normal := Vector3.UP
## 这一帧有没有落点可以画幽灵。
var has_point := false

var _player: Player = null
var _ghost: Node3D = null
var _ghost_mat: StandardMaterial3D = null
var _wire_mesh: MeshInstance3D = null


func setup(owner: Player) -> void:
	_player = owner


## 重新评估一次放置合法性并刷新幽灵。返回 can_place() 的原始结果。
## 由 HUD 每帧调用一次（而不是自己 _process），这样面板文字和幽灵永远是同一帧的结果。
func poll() -> Dictionary:
	check = {}
	preview_id = ""
	has_point = false
	if _player == null or not is_instance_valid(_player):
		_hide_ghost()
		return check
	var deployer = _player.deployer
	if deployer == null:
		_hide_ghost()
		return check

	# 建造模式闸门：没打开建造模式就不画幽灵。
	if not deployer.build_mode:
		_hide_ghost()
		return check

	var selected: String = deployer.selected_id
	if selected == "":
		_hide_ghost()
		return check

	preview_id = selected
	var result: Dictionary = deployer.can_place()
	check = result

	var ok := bool(result.get("ok", false))
	if ok:
		ghost_point = result.get("point", Vector3.ZERO)
		ghost_normal = result.get("normal", Vector3.UP)
		has_point = true
	else:
		# 失败时后端不给落点（坡太陡/离得太近都没有 point）。
		# 这里自己再射一次：红幽灵要落在"本来会放的位置"上，
		# 玩家才分得清是地面太陡还是离别的部署物太近。
		var hit := _probe_ground()
		if not hit.is_empty():
			ghost_point = hit.get("position", Vector3.ZERO)
			ghost_normal = hit.get("normal", Vector3.UP)
			has_point = true

	_update_ghost(ok)
	return check


## 当前这次放置能不能放（不看 id，只看结论）。
func is_placeable() -> bool:
	return bool(check.get("ok", false))


## 最近一次失败的 reason（成功时是空串）。
func last_reason() -> String:
	if bool(check.get("ok", false)):
		return ""
	return String(check.get("reason", ""))


# ================================================================ 幽灵网格

func _update_ghost(ok: bool) -> void:
	if not has_point or preview_id == "":
		_hide_ghost()
		return
	if _ghost == null or not is_instance_valid(_ghost) or _ghost.get_meta("id", "") != preview_id:
		_build_ghost(preview_id)
	if _ghost == null:
		return
	_ghost.visible = true
	_ghost.global_position = ghost_point + ghost_normal * 0.02
	# 朝向和后端生成时一致：铁丝网沿视线方向铺，摄像头正对玩家前方。
	var look := _flat_forward()
	match preview_id:
		"wire_obstacle":
			look = Vector3(-look.z, 0.0, look.x)
			_stretch_wire(_wire_length())
		_:
			pass
	if look.length_squared() > 0.0001:
		_ghost.global_rotation = Vector3(0.0, atan2(-look.x, -look.z), 0.0)
	var col := COLOR_OK if ok else COLOR_BLOCKED
	if _ghost_mat != null:
		_ghost_mat.albedo_color = col
		_ghost_mat.emission = col


## 铁丝网的长度跟着落点距离走，和 DeployController._spawn 的 configure_distance 一致。
func _wire_length() -> float:
	var spread := Vector3(_player.global_position.x, 0.0, _player.global_position.z) \
			.distance_to(Vector3(ghost_point.x, 0.0, ghost_point.z))
	return clampf(maxf(1.5, spread), 1.5, 6.0)


func _build_ghost(id: String) -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.queue_free()
	_ghost = Node3D.new()
	_ghost.name = "Ghost_" + id
	_ghost.set_meta("id", id)
	_ghost_mat = StandardMaterial3D.new()
	_ghost_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_ghost_mat.albedo_color = COLOR_OK
	_ghost_mat.emission_enabled = true
	_ghost_mat.emission = COLOR_OK
	_ghost_mat.emission_energy_multiplier = 0.5
	_wire_mesh = null

	match id:
		"ap_mine":
			var mine := MeshInstance3D.new()
			var disc := CylinderMesh.new()
			disc.top_radius = 0.3
			disc.bottom_radius = 0.3
			disc.height = 0.08
			mine.mesh = disc
			mine.material_override = _ghost_mat
			mine.position.y = 0.04
			mine.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_ghost.add_child(mine)
		"wire_obstacle":
			_wire_mesh = MeshInstance3D.new()
			var box := BoxMesh.new()
			# 长度用缩放调：网格本体固定 1 米长，缩放后正好铺出要的跨度。
			box.size = Vector3(1.0, 1.15, 0.16)
			_wire_mesh.mesh = box
			_wire_mesh.material_override = _ghost_mat
			_wire_mesh.position.y = 0.575
			_wire_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_ghost.add_child(_wire_mesh)
		"security_camera":
			var body := MeshInstance3D.new()
			var body_mesh := BoxMesh.new()
			body_mesh.size = Vector3(0.18, 0.12, 0.24)
			body.mesh = body_mesh
			body.material_override = _ghost_mat
			body.position.y = 0.07
			body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_ghost.add_child(body)
			# 视锥：摄像头是固定视角，画一小段锥体告诉玩家它朝哪边看。
			var cone := MeshInstance3D.new()
			var cone_mesh := CylinderMesh.new()
			cone_mesh.top_radius = 0.03
			cone_mesh.bottom_radius = 3.2
			cone_mesh.height = 6.0
			cone.mesh = cone_mesh
			cone.material_override = _ghost_mat
			cone.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
			cone.position = Vector3(0.0, 0.07, -3.1)
			cone.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_ghost.add_child(cone)
		_:
			pass
	add_child(_ghost)


func _stretch_wire(length: float) -> void:
	if _wire_mesh == null or not is_instance_valid(_wire_mesh):
		return
	_wire_mesh.scale = Vector3(length, 1.0, 1.0)


func _hide_ghost() -> void:
	if _ghost != null and is_instance_valid(_ghost):
		_ghost.visible = false


# ================================================================ 取数

## 自己再射一次地面：后端失败时不返回 point，但幽灵还得有个落点。
func _probe_ground() -> Dictionary:
	if _player == null or not is_instance_valid(_player):
		return {}
	var origin := _player.global_position + Vector3(0.0, 1.55, 0.0)
	var dir := _flat_forward()
	var camera := _player.get_viewport().get_camera_3d()
	if camera != null:
		dir = -camera.global_transform.basis.z
	var space := _player.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
			origin, origin + dir * PLACE_RANGE, GearDefs.COLLISION_LAYER)
	query.exclude = [_player.get_rid()]
	return space.intersect_ray(query)


## 玩家在地面上的朝向（和 DeployController._flat_forward 一致）。
func _flat_forward() -> Vector3:
	if _player == null or not is_instance_valid(_player):
		return Vector3.FORWARD
	var dir := -_player.global_transform.basis.z
	dir.y = 0.0
	if dir.length_squared() < 0.0001:
		return Vector3.FORWARD
	return dir.normalized()
