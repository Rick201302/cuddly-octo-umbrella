extends CharacterBody3D

## 被解救的人质：解开束缚后跟着玩家走，走进撤离区才算救出。
##
## 现在他是"真护送"：有碰撞体、有血量、中弹会掉血、死了任务失败。
##  - 碰撞层放 2（玩家层）：敌人的射击射线 mask = 1|2 会打到他，玩家自己的子弹
##    射线 mask = 1|4 不会误伤他；玩家移动 mask = 1|4 也不会被他挡住。
##  - 移动用 CharacterBody3D + move_and_slide：贴墙会滑、拐角能绕，不会像旧版那样
##    直接穿过栏杆或者卡死在门框里。
##  - 血条是 3D 广告牌（两片 QuadMesh）：不占 HUD 空间，隔着街也能看见他还剩多少。
##
## 为什么不走导航网格：任务目标点都落在街区地面上，人质只需要朝玩家走 + 贴地，
## 为一次护送在运行时烘焙导航不值得。

signal died
signal health_changed(ratio: float)

## 和玩家保持的距离：太近会挡住玩家枪口，太远容易被后面打冷枪。
const KEEP_DISTANCE := 2.6
## 落后超过这个距离就小跑（但不会超过玩家的冲刺速度）。
const RUN_DISTANCE := 9.0
const MAX_HEALTH := 100.0
const GRAVITY := 18.0
## 卡住多久之后开始尝试绕行（秒）。
const STUCK_TIME := 0.6

var follow_target: Node3D
var following := false
var speed := 3.4
var health := MAX_HEALTH
var dead := false

var _label: Label3D
var _bar_bg: MeshInstance3D
var _bar_fill: MeshInstance3D
var _meshes: Array[StandardMaterial3D] = []
var _stuck := 0.0
var _detour := 0.0
var _detour_side := 1.0
var _hit_flash := 0.0


func _ready() -> void:
	collision_layer = 2
	collision_mask = 1 | 4
	_build_collision()
	_build_body()
	_build_label()
	_build_health_bar()


## 谁在护送我（通常是玩家）。
func bind(target: Node3D) -> void:
	follow_target = target


func activate() -> void:
	following = true
	_refresh_status()


func health_ratio() -> float:
	return clampf(health / MAX_HEALTH, 0.0, 1.0)


func is_dead() -> bool:
	return dead


## 中弹。必需存在：不然他就是个打不死的移动靶，护送没有压力。
func take_damage(amount: float, _part: String = "", _dir: Vector3 = Vector3.ZERO) -> void:
	if dead or amount <= 0.0:
		return
	health = maxf(0.0, health - amount)
	_hit_flash = 0.25
	health_changed.emit(health_ratio())
	_refresh_status()
	if health <= 0.0:
		_die()


func _die() -> void:
	if dead:
		return
	dead = true
	health = 0.0
	following = false
	velocity = Vector3.ZERO
	# 倒下：侧翻九十度，材质压暗。
	rotation.z = PI * 0.5
	for mat in _meshes:
		mat.albedo_color = mat.albedo_color.darkened(0.45)
	if _bar_bg != null:
		_bar_bg.visible = false
	if _bar_fill != null:
		_bar_fill.visible = false
	died.emit()


func _physics_process(delta: float) -> void:
	if _hit_flash > 0.0:
		_hit_flash = maxf(0.0, _hit_flash - delta)
		if _label != null:
			_label.modulate = Color(1.0, 0.35, 0.3) if _hit_flash > 0.0 else _status_color()
	if not following or dead or follow_target == null or not is_instance_valid(follow_target):
		_apply_gravity(delta)
		move_and_slide()
		return

	var to := follow_target.global_position - global_position
	to.y = 0.0
	var d := to.length()
	var move_dir := Vector3.ZERO
	if d > KEEP_DISTANCE:
		move_dir = to.normalized()
		# 卡住检测：这帧应该动起来却没动，说明前面是墙角/门框。
		if _stuck > STUCK_TIME:
			# 斜着走一小段绕开障碍，然后回到直线追踪。
			var side := Vector3(-move_dir.z, 0.0, move_dir.x) * _detour_side
			move_dir = (move_dir * 0.4 + side).normalized()
		var run := 1.35 if d > RUN_DISTANCE else 1.0
		velocity.x = move_dir.x * speed * run
		velocity.z = move_dir.z * speed * run
		rotation.y = atan2(-move_dir.x, -move_dir.z)
	else:
		velocity.x = move_to_zero(velocity.x, delta * 12.0)
		velocity.z = move_to_zero(velocity.z, delta * 12.0)

	_apply_gravity(delta)
	var before := global_position
	move_and_slide()
	var moved := global_position.distance_to(before)
	if d > KEEP_DISTANCE and moved < 0.004:
		_stuck += delta
		if _stuck > STUCK_TIME * 2.0:
			# 绕行也不通：换个方向再试，避免一直顶在同一面墙上。
			_detour_side = -_detour_side
			_stuck = STUCK_TIME
	else:
		_stuck = maxf(0.0, _stuck - delta)
	# 掉出地图（被打下平台、被车撞飞）时回到玩家身边，不要让护送莫名其妙卡死。
	if global_position.y < -6.0 and follow_target != null and is_instance_valid(follow_target):
		global_position = follow_target.global_position + Vector3(1.4, 0.2, 0)


func _apply_gravity(delta: float) -> void:
	if is_on_floor():
		velocity.y = -0.5
	else:
		velocity.y = maxf(-40.0, velocity.y - GRAVITY * delta)


func move_to_zero(value: float, step: float) -> float:
	if absf(value) <= step:
		return 0.0
	return value - signf(value) * step


# ---------------------------------------------------------------- 建模

func _build_collision() -> void:
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.32
	capsule.height = 1.6
	shape.shape = capsule
	shape.position = Vector3(0, 0.8, 0)
	add_child(shape)


func _build_body() -> void:
	# 站姿：和跪着被绑时同一套配色（浅灰衣服 + 头套），只是手臂放了下来。
	_box(Vector3(-0.13, 0.42, 0), Vector3(0.17, 0.84, 0.2), Color(0.4, 0.38, 0.36))
	_box(Vector3(0.13, 0.42, 0), Vector3(0.17, 0.84, 0.2), Color(0.4, 0.38, 0.36))
	_box(Vector3(0, 1.06, 0), Vector3(0.36, 0.5, 0.23), Color(0.5, 0.47, 0.42))
	_box(Vector3(-0.22, 1.02, 0), Vector3(0.1, 0.46, 0.12), Color(0.46, 0.43, 0.39))
	_box(Vector3(0.22, 1.02, 0), Vector3(0.1, 0.46, 0.12), Color(0.46, 0.43, 0.39))
	_box(Vector3(0, 1.4, 0), Vector3(0.2, 0.22, 0.2), Color(0.64, 0.49, 0.37))
	_box(Vector3(0, 1.46, 0.01), Vector3(0.21, 0.1, 0.21), Color(0.16, 0.16, 0.17))


func _box(pos: Vector3, size: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	mi.material_override = mat
	mi.position = pos
	_meshes.append(mat)
	add_child(mi)


func _build_label() -> void:
	_label = Label3D.new()
	_label.text = "人质"
	_label.font_size = 30
	_label.pixel_size = 0.006
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.outline_size = 8
	_label.modulate = Color(0.5, 1.0, 0.6)
	_label.position = Vector3(0, 2.35, 0)
	add_child(_label)


## 血条：底条固定宽度，填充条按比例缩放并左对齐。
func _build_health_bar() -> void:
	_bar_bg = _bar_quad(Vector2(0.8, 0.09), Color(0.05, 0.06, 0.05, 0.85))
	_bar_bg.position = Vector3(0, 2.02, 0)
	_bar_fill = _bar_quad(Vector2(0.8, 0.09), Color(0.5, 1.0, 0.6, 0.95))
	_bar_fill.position = Vector3(0, 2.02, 0.001)
	_refresh_status()


func _bar_quad(size: Vector2, color: Color) -> MeshInstance3D:
	var mesh := QuadMesh.new()
	mesh.size = size
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.albedo_color = color
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	return mi


## 血量变化时统一刷新：标签文字 + 血条比例 + 颜色。
func _refresh_status() -> void:
	var ratio := health_ratio()
	if _bar_fill != null:
		_bar_fill.scale.x = maxf(0.001, ratio)
		_bar_fill.position.x = -0.4 * (1.0 - ratio)
	var color := _status_color()
	if _bar_fill != null:
		var fill_mat := _bar_fill.material_override as StandardMaterial3D
		if fill_mat != null:
			fill_mat.albedo_color = Color(color.r, color.g, color.b, 0.95)
	if _label != null:
		_label.modulate = color
		if dead:
			_label.text = "人质 已阵亡"
		else:
			_label.text = "人质 %d%%" % int(round(ratio * 100.0))


func _status_color() -> Color:
	var ratio := health_ratio()
	if ratio > 0.6:
		return Color(0.5, 1.0, 0.6)
	if ratio > 0.3:
		return Color(1.0, 0.85, 0.35)
	return Color(1.0, 0.42, 0.35)
