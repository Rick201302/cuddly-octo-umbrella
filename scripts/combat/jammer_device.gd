class_name JammerDevice
extends StaticBody3D

## 信号干扰器：C-130 投下来的灰色箱子落地展开成一台无线电台（任务模式里的 radio 模型），
## 100 点血、可被任何一发子弹打掉，落地 60 秒后自动报废。它在的时候，
## 半径 60 米内的支援标记弹全部无效。
##
## 为什么要有实体而不是纯逻辑：玩家得能"拆掉它"——这东西一旦落在自家这边，
## 不拆迁就等于整片区域都叫不来支援；但血条不画出来（用户要求），
## 玩家只能靠"打上去有没有火星/它什么时候消失"判断，60 秒后自己报废也是解封途径。

## 用 preload 而不是 class_name 引用：首次 headless 加载时全局类缓存还没有新文件。
const JammerFieldScript := preload("res://scripts/combat/jammer_field.gd")

const MAX_HEALTH := 100.0
## 落地后多少秒自动报废：给攻方一个"等它自己没电"的解法，不用非得冒险去拆。
const LIFETIME := 60.0
## 天线高度（米）：3 米鞭状天线是这型号的识别特征，也是夜里最好认的剪影。
const ANTENNA_HEIGHT := 2.9

var health := MAX_HEALTH
## 打爆后置 false，注册表据此不再把它算作干扰源。
var active := true

var _body_mat: StandardMaterial3D
## 已存活秒数：到 LIFETIME 自动 _destroy()。
var _age := 0.0


func _ready() -> void:
	add_to_group("jammer_devices")
	# 干扰器是"设备"不是"人"：留在世界层（1）让子弹能打中，
	# 不挂敌层（4）——热成像会把敌层网格当成目标高亮，一台机器不该亮成白影。
	collision_layer = 1
	collision_mask = 0
	_build()


func _process(delta: float) -> void:
	if not active:
		return
	_age += delta
	if _age >= LIFETIME:
		_destroy()


## 剩余寿命（秒）；给 HUD/自检用，负值不会出现。
func remaining_lifetime() -> float:
	return maxf(0.0, LIFETIME - _age)


func _build() -> void:
	# ---- 电台本体（任务模式 radio 同款外形：机柜 + 顶板 + 鞭状天线 + 面板红灯）----
	_body_mat = _mat(Color(0.26, 0.28, 0.25), 0.7, 0.25)
	_box(Vector3(0, 0.55, 0), Vector3(0.8, 1.1, 0.6), _body_mat)
	_box(Vector3(0, 1.15, 0), Vector3(0.84, 0.1, 0.64), _mat(Color(0.18, 0.19, 0.18), 0.8, 0.2))
	_box(Vector3(0.26, 2.6, 0), Vector3(0.05, ANTENNA_HEIGHT, 0.05), _mat(Color(0.14, 0.14, 0.15), 0.6, 0.4))
	_box(Vector3(0, 1.4, 0.31), Vector3(0.4, 0.28, 0.04), _mat(Color(0.12, 0.12, 0.13), 0.6, 0.2))
	var lamp := _box(Vector3(-0.2, 1.42, 0.32), Vector3(0.06, 0.06, 0.04),
		_mat(Color(1.0, 0.3, 0.2), 0.4, 0.0))
	var lamp_mat := lamp.mesh.material as StandardMaterial3D
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.25, 0.15)
	lamp_mat.emission_energy_multiplier = 2.4

	# ---- 碰撞：只有机柜，天线是视觉件。射线打中机柜就能扣血。----
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.86, 1.24, 0.66)
	shape.shape = box
	shape.position = Vector3(0, 0.62, 0)
	add_child(shape)

	# 血条按用户要求不画：血量照算（打上去照样闪红、照样能被打爆），
	# 只是头上不再挂一根条，玩家得自己判断这台设备还值不值得费子弹。


## 射击命中入口：weapon_controller 对任何带 take_damage 的碰撞体都会走这里。
func take_damage(amount: float) -> void:
	if not active:
		return
	health = maxf(0.0, health - maxf(0.0, amount))
	if _body_mat != null:
		# 受击闪一下红，玩家能看出子弹确实打上去了。
		var original := Color(0.26, 0.28, 0.25)
		_body_mat.albedo_color = Color(1.0, 0.35, 0.3)
		var tween := create_tween()
		tween.tween_property(_body_mat, "albedo_color", original, 0.12)
	if health <= 0.0:
		_destroy()


## JammerField 用它判断"这台机器还算不算干扰源"（鸭子判定，避免跨文件 class_name 引用）。
func is_jammer_active() -> bool:
	return active and health > 0.0


## 给自检用：不真死，直接扣到指定血量。
func set_health(value: float) -> void:
	health = clampf(value, 0.0, MAX_HEALTH)


func _destroy() -> void:
	active = false
	JammerFieldScript.unregister(self)
	# 爆烟 + 火星：告诉周围玩家"这东西没了，支援又能叫了"。
	_spawn_death_fx()
	# 干扰判定同时失效，网格再留 0.15 秒做爆烟。
	for child in get_children():
		if child is MeshInstance3D:
			(child as MeshInstance3D).visible = false
	# 不从场景树摘掉：只等 0.2 秒让爆烟冒出来再销毁，注册表已经先一步失效。
	# 绑方法而不是 lambda：SceneTreeTimer 比节点活得久，lambda 强引用 self，
	# 节点先被释放时到点会报 "Lambda capture at index 0 was freed"。
	var timer := get_tree().create_timer(0.2)
	timer.timeout.connect(queue_free)


func _spawn_death_fx() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var puff := GPUParticles3D.new()
	puff.amount = 26
	puff.lifetime = 1.4
	puff.one_shot = true
	puff.explosiveness = 0.9
	puff.emitting = true
	puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 0.5
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 60.0
	pm.initial_velocity_min = 1.6
	pm.initial_velocity_max = 3.4
	pm.gravity = Vector3(0, 1.2, 0)
	pm.scale_min = 0.5
	pm.scale_max = 1.2
	pm.color = Color(0.7, 0.7, 0.68, 0.8)
	puff.process_material = pm
	var puff_mesh := SphereMesh.new()
	puff_mesh.radius = 0.1
	puff_mesh.height = 0.2
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.72, 0.72, 0.7, 0.75)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	puff_mesh.material = mat
	puff.draw_pass_1 = puff_mesh
	puff.visibility_aabb = AABB(Vector3(-6, -2, -6), Vector3(12, 12, 12))
	# 必须先入树再设 global_position：未入树的 Node3D 取 transform 会报
	# "Condition !is_inside_tree() is true"，位置直接丢成原点。
	scene.add_child(puff)
	puff.global_position = global_position + Vector3(0, 0.7, 0)
	var timer := get_tree().create_timer(2.0)
	timer.timeout.connect(puff.queue_free)


func _box(pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	add_child(mi)
	return mi


func _mat(color: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	return mat
