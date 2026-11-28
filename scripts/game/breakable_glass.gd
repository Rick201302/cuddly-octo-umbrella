class_name BreakableGlass
extends StaticBody3D

## 可击碎玻璃（窗/橱窗/隔断通用件）。
##
## 为什么挂在 StaticBody3D 上：weapon_controller 的射线命中后只认
## `collider.has_method("take_damage")`，贴在 MeshInstance 上打不到。
##
## 行为：
##   - 默认半透明（ALPHA，双面），看得到室内；
##   - 任意一发子弹命中（take_damage）就碎：禁用碰撞、隐藏网格、掉一层碎屑；
##   - 碎了以后窗洞就是通的：能射击、能翻越（碰撞体消失，只剩窗台板）。
##
## 用法（两个地图生成器共用同一套，避免各写一份）：
##   BreakableGlass.spawn(parent, global_pos, rotation_y, Vector3(w, h, 0.02))

signal shattered

const GLASS_ALPHA := 0.22
const GLASS_COLOR := Color(0.72, 0.84, 0.90)

static var _shared_mat: StandardMaterial3D


static func glass_material() -> StandardMaterial3D:
	if _shared_mat != null:
		return _shared_mat
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(GLASS_COLOR.r, GLASS_COLOR.g, GLASS_COLOR.b, GLASS_ALPHA)
	mat.roughness = 0.05
	mat.metallic = 0.1
	mat.metallic_specular = 0.6
	# 双面：从室内看窗外也要有玻璃的反光，否则窗洞像被抠掉。
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	_shared_mat = mat
	return _shared_mat


## 生成一块玻璃。size.z 是厚度（通常 0.02），parent 通常是关卡节点。
static func spawn(parent: Node3D, global_pos: Vector3, rotation_y: float,
		size: Vector3, hp := 1.0) -> BreakableGlass:
	if parent == null:
		return null
	var glass := BreakableGlass.new()
	glass.name = "BreakableGlass"
	glass.collision_layer = 1
	glass.collision_mask = 0
	glass.hp = hp

	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(maxf(size.x, 0.05), maxf(size.y, 0.05), maxf(size.z, 0.01))
	shape.shape = box
	glass.add_child(shape)

	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = box.size
	mesh.mesh = box_mesh
	mesh.material_override = glass_material()
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	glass.add_child(mesh)

	parent.add_child(glass)
	glass.global_position = global_pos
	glass.rotation.y = rotation_y
	return glass


var hp := 1.0
var _broken := false


## 子弹/爆炸都走这里。伤害值不重要：玻璃是一击碎。
func take_damage(_amount: float = 0.0) -> void:
	shatter()


func shatter() -> void:
	if _broken:
		return
	_broken = true
	# 先断开碰撞：这一帧还站在窗台上也别被弹飞。
	collision_layer = 0
	collision_mask = 0
	for child in get_children():
		if child is CollisionShape3D:
			child.disabled = true
		elif child is MeshInstance3D:
			child.visible = false
	_spawn_debris()
	shattered.emit()
	# 留 3 秒给碎屑播完再删，避免直接 queue_free 把粒子一起带走。
	var timer := get_tree().create_timer(3.0)
	timer.timeout.connect(queue_free)


## 一小撮下落的碎屑：不需要贴图，靠速度和重力就够读。
func _spawn_debris() -> void:
	var particles := CPUParticles3D.new()
	particles.amount = 18
	particles.lifetime = 1.2
	particles.one_shot = true
	particles.explosiveness = 0.9
	particles.direction = Vector3(0, -1, 0)
	particles.spread = 70.0
	particles.initial_velocity_min = 1.5
	particles.initial_velocity_max = 4.5
	particles.gravity = Vector3(0, -12, 0)
	particles.scale_amount_min = 0.02
	particles.scale_amount_max = 0.06
	var quad := QuadMesh.new()
	quad.size = Vector2(0.05, 0.05)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.75, 0.85, 0.9, 0.8)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	quad.material = mat
	particles.mesh = quad
	add_child(particles)
	particles.emitting = true
