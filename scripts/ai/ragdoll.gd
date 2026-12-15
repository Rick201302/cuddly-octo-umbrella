class_name Ragdoll
extends Node3D

## 死亡碎块布娃娃。
## 敌人模型是用 BoxMesh 程序化拼的、没有骨骼，做不了真正的骨骼布娃娃；
## 所以把每个可见部件拆成一个 RigidBody3D 碎块，让尸体按弹道方向散开。
## 碎块只和地面/墙碰撞，彼此不互撞，避免一具尸体把刚体数量叠成物理雪崩。

# 密度 300 而不是人体密度 1000：游戏里碎块飞太远很出戏，
# 低密度 + 质量钳制让碎块"更重"，同样的冲量只产生很小位移。
const DENSITY := 300.0            # kg/m^3，按 AABB 体积估算碎块质量
const MIN_CHUNK_MASS := 0.5       # kg，小碎块（手指/护甲片）别轻到一碰就飞
const MAX_CHUNK_MASS := 12.0      # kg，躯干最多 12kg，避免 AABB 体积高估后过重
# 0.005 m^3：头部约 0.0076、手臂约 0.0084、腿约 0.023，都能留下；
# 若按 0.05 会把头和四肢全滤掉，只剩躯干一块，失去碎块的意义。
const MIN_CHUNK_VOLUME := 0.005
const MAX_CHUNKS := 14            # 单具尸体上限，7 个敌人最多 98 个刚体
const LIFETIME := 8.0             # 秒，避免尸体无限堆积
const CHUNK_LAYER := 8            # 碎块独立层：彼此不碰撞
const CHUNK_MASK := 1             # 只和地面/墙体（第 1 层）碰撞；玩家在第 2 层、敌人在第 4 层，不会互相弹飞
const THIN_BAR := 0.09            # 武器条最薄两轴（0.05×0.07）都小于该值

# 保险：即使某次冲量算错，碎块速度也不会超过这两个上限。
const MAX_LINEAR_SPEED := 4.0     # m/s
const MAX_ANGULAR_SPEED := 8.0    # rad/s
# 生成时抬高 3cm：碎块碰撞盒常和地面/尸体原地板重叠，
# 不抬会被物理引擎的穿透修正瞬间弹飞（"人一死就飞天上"的来源之一）。
const SPAWN_LIFT := 0.03          # m


## 把 from_body 当前可见的 MeshInstance3D 拆成刚体碎块。
## 碎块的世界变换直接取自部件的 global_transform，所以身体趴下/侧倒时朝向也能保留。
static func spawn(from_body: Node3D, impulse_dir: Vector3, impulse_strength: float, parent: Node) -> Ragdoll:
	if from_body == null or not is_instance_valid(from_body) or not from_body.is_inside_tree():
		return null
	var host: Node = parent
	if host == null:
		host = from_body.get_tree().current_scene
	if host == null:
		return null

	# 先收集候选、按体积排序截断，再一次性建刚体，
	# 避免先加进场景再删小碎块造成的瞬时节点峰值。
	var candidates: Array[Dictionary] = []
	_collect_chunks(from_body, candidates)
	if candidates.is_empty():
		return null
	candidates.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["volume"]) > float(b["volume"])
	)
	if candidates.size() > MAX_CHUNKS:
		candidates.resize(MAX_CHUNKS)

	var ragdoll: Ragdoll = Ragdoll.new()
	ragdoll.name = "Ragdoll"
	# 先入树再设 global_transform，否则刚体拿不到正确的世界坐标。
	host.add_child(ragdoll)

	var dir := Vector3.ZERO
	if impulse_dir.length_squared() > 0.0001:
		dir = impulse_dir.normalized()
	var strength: float = maxf(impulse_strength, 0.0)
	# 所有碎块共用一份物理材质：高摩擦、零弹性，落地后尽快停住而不是滑很远。
	var phys_mat := PhysicsMaterial.new()
	phys_mat.friction = 0.9
	phys_mat.bounce = 0.0

	for i in candidates.size():
		ragdoll._make_chunk(candidates[i], dir, strength, phys_mat, i)

	# 8 秒后整具尸体释放，尸体不会再永久占用场景和物理服务器。
	var timer := Timer.new()
	timer.name = "Lifetime"
	timer.one_shot = true
	timer.wait_time = LIFETIME
	timer.timeout.connect(ragdoll.queue_free)
	ragdoll.add_child(timer)
	timer.start()
	return ragdoll


## 递归收集 MeshInstance3D：腿的 mesh 挂在枢轴 Node3D 下面，只遍历直接子节点会漏掉腿。
static func _collect_chunks(node: Node, out: Array[Dictionary]) -> void:
	for child in node.get_children():
		if child is MeshInstance3D:
			var mesh_inst := child as MeshInstance3D
			if mesh_inst.mesh == null:
				continue
			var xform: Transform3D = mesh_inst.global_transform
			var world_scale: Vector3 = xform.basis.get_scale().abs()
			var local_aabb: AABB = mesh_inst.get_aabb()
			var size: Vector3 = local_aabb.size * world_scale
			var volume: float = size.x * size.y * size.z
			# 排序后取最小的两轴：武器条是 0.05×0.07×length 的细长块，
			# 身体部件不会同时有两个这么薄的轴，据此把枪械排除。
			var dims: Array[float] = [size.x, size.y, size.z]
			dims.sort()
			var thin_bar: bool = dims[0] < THIN_BAR and dims[1] < THIN_BAR
			if volume < MIN_CHUNK_VOLUME or thin_bar:
				continue
			out.append({"mesh": mesh_inst, "xform": xform, "size": size, "volume": volume})
		# 继续往下找腿的枢轴；武器条等非 Mesh 节点递归后自然没有命中。
		_collect_chunks(child, out)


## 单个碎块：RigidBody3D + 复制原网格 + 盒形碰撞。
func _make_chunk(info: Dictionary, dir: Vector3, strength: float, phys_mat: PhysicsMaterial, index: int) -> void:
	var source: MeshInstance3D = info["mesh"]
	var xform: Transform3D = info["xform"]
	var size: Vector3 = info["size"]
	var volume: float = info["volume"]

	var body := RigidBody3D.new()
	body.name = "Chunk%d" % index
	# 上下限钳制质量：AABB 体积会高估（部件内部是空的），
	# 不钳制的话躯干能算出几十公斤、小护甲片却只有几两，翻滚表现不一致。
	body.mass = clampf(volume * DENSITY, MIN_CHUNK_MASS, MAX_CHUNK_MASS)
	body.collision_layer = CHUNK_LAYER
	body.collision_mask = CHUNK_MASK
	# 阻尼代替"无限滚动"：碎块撞墙后几秒内就躺平。
	# 2.5/4.0 比原来的 0.4/0.8 高得多，10kg 躯干不会再以几米每秒滑出老远。
	body.linear_damp = 2.5
	body.angular_damp = 4.0
	body.physics_material_override = phys_mat

	# 碰撞盒用世界尺寸；刚体本体不带缩放，缩放只留给视觉网格，
	# 避免 Godot 对带缩放的物理体给出告警和错误的质量分布。
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)

	# 视觉复用原 mesh 和 material，不复制几何数据。
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.mesh = source.mesh
	mesh_inst.material_override = source.material_override
	if source.material_overlay != null:
		mesh_inst.material_overlay = source.material_overlay
	# 士兵 GLB 的阵营配色是挂在 surface override 上的（enemy.gd 的
	# _attach_glb_soldier_mesh 逐面 set_surface_override_material），
	# 只搬 material_override 会让碎块全部退回网格默认材质 —— 那就是尸体整具发白的原因。
	if source.mesh != null:
		for s_idx in source.mesh.get_surface_count():
			var surf_mat := source.get_surface_override_material(s_idx)
			if surf_mat != null:
				mesh_inst.set_surface_override_material(s_idx, surf_mat)
	body.add_child(mesh_inst)

	add_child(body)

	# 刚体原点放到 AABB 中心，让质心与视觉中心重合，翻滚才自然；
	# 旋转只取正交化后的 basis，缩放由视觉网格的局部变换承担。
	var basis: Basis = xform.basis.orthonormalized()
	var world_center: Vector3 = xform * source.get_aabb().get_center()
	world_center.y += SPAWN_LIFT
	var body_xform := Transform3D(basis, world_center)
	body.global_transform = body_xform
	mesh_inst.transform = body_xform.affine_inverse() * xform

	# 轻微随机角速度先写入，冲量再叠加扭矩；即使冲量为零也会翻两下。
	body.angular_velocity = Vector3(
		randf_range(-1.5, 1.5),
		randf_range(-1.5, 1.5),
		randf_range(-1.5, 1.5)
	)
	# 冲量方向来自弹道/敌人朝向，力度按最后一击伤害缩放（由 Enemy 侧算好）。
	# 随机偏移施力点让碎块旋转飞出，而不是整齐平移。
	if dir != Vector3.ZERO and strength > 0.0:
		var offset := Vector3(
			randf_range(-0.5, 0.5) * size.x,
			randf_range(-0.5, 0.5) * size.y,
			randf_range(-0.5, 0.5) * size.z
		) * 0.5
		body.apply_impulse(dir * strength * body.mass, offset)


## 速度保险：每帧把碎块线速度/角速度钳到上限。
## 碎块生成时可能嵌进地面或墙里，物理引擎的穿透修正会给出极大速度；
## 冲量参数调对了也挡不住这种偶发解算爆炸，这一层兜底保证尸体不会飞出地图。
func _physics_process(_delta: float) -> void:
	for child in get_children():
		if child is RigidBody3D:
			var body: RigidBody3D = child as RigidBody3D
			if body.linear_velocity.length() > MAX_LINEAR_SPEED:
				body.linear_velocity = body.linear_velocity.normalized() * MAX_LINEAR_SPEED
			if body.angular_velocity.length() > MAX_ANGULAR_SPEED:
				body.angular_velocity = body.angular_velocity.normalized() * MAX_ANGULAR_SPEED
