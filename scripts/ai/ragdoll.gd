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
const SPAWN_LIFT := 0.03          # m，最小抬升
# 大碎块按旋转后的垂直半高自适应抬升，再加 1cm 安全余量，保证底面不嵌进地面。
const SPAWN_CLEARANCE := 0.01     # m

# 调用方传入的冲量先净化：非有限值归零，方向去掉向上分量，强度封顶 2 m/s（调用方正常范围 0.3~1.2）。
const MAX_IMPULSE_STRENGTH := 2.0 # m/s
# 相对生成原点的位移保险：向上最多 2m、水平最多 6m。
const MAX_UPWARD_DRIFT := 2.0     # m
const MAX_HORIZONTAL_DRIFT := 6.0 # m
# 单步位移保险：正常最快 4m/s 在 60Hz 物理步内只走 0.067m，
# 单步超过 0.5m 只可能是穿透修正/解算爆炸，立即回拉到上一安全位置并冻结。
const MAX_STEP_DISPLACEMENT := 0.5 # m

const META_SPAWN_ORIGIN := "ragdoll_spawn_origin"
const META_SPAWN_XFORM := "ragdoll_spawn_xform"
const META_LAST_SAFE_XFORM := "ragdoll_last_safe_xform"
const META_GUARD_FROZEN := "ragdoll_guard_frozen"
const META_GUARD_FREEZE_COUNT := "ragdoll_guard_freeze_count"


## 碎块刚体：用内部类实现 _integrate_forces，在物理步内第一时间钳速/位移兜底。
class ChunkBody extends RigidBody3D:
	func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
		var owner_ragdoll := get_parent() as Ragdoll
		if owner_ragdoll != null:
			owner_ragdoll._guard_integrate(self, state)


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

	var dir := _sanitize_dir(impulse_dir)
	var strength := _sanitize_strength(impulse_strength)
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


## 净化调用方传入的冲量方向：非有限值归零，去掉向上分量，再归一化。
static func _sanitize_dir(impulse_dir: Vector3) -> Vector3:
	if not impulse_dir.is_finite():
		return Vector3.ZERO
	var non_up := Vector3(impulse_dir.x, minf(impulse_dir.y, 0.0), impulse_dir.z)
	if non_up.length_squared() <= 0.0001:
		return Vector3.ZERO
	return non_up.normalized()


## 净化调用方传入的冲量强度：非有限值/非正数归零，超过上限封顶。
static func _sanitize_strength(impulse_strength: float) -> float:
	if not is_finite(impulse_strength) or impulse_strength <= 0.0:
		return 0.0
	return minf(impulse_strength, MAX_IMPULSE_STRENGTH)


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

	var body := ChunkBody.new()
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
	# 旋转后碰撞盒在世界 Y 轴上的半高：大块躯干按固定 3cm 抬升会仍嵌在地板里，
	# 自适应抬到「半高 + 余量」，让碎块底面至少高于原中心一个余量。
	var half_height: float = 0.5 * (
		absf(basis.x.y) * size.x
		+ absf(basis.y.y) * size.y
		+ absf(basis.z.y) * size.z
	)
	world_center.y += maxf(SPAWN_LIFT, half_height + SPAWN_CLEARANCE)
	var body_xform := Transform3D(basis, world_center)
	if not _xform_is_finite(body_xform):
		# 源变换本身损坏时也保证刚体出生在合法位置。
		world_center = Vector3.ZERO
		body_xform = Transform3D(Basis.IDENTITY, world_center)
	body.global_transform = body_xform
	body.set_meta(META_SPAWN_ORIGIN, world_center)
	body.set_meta(META_SPAWN_XFORM, body_xform)
	body.set_meta(META_LAST_SAFE_XFORM, body_xform)
	body.set_meta(META_GUARD_FROZEN, false)
	body.set_meta(META_GUARD_FREEZE_COUNT, 0)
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
	# 偏置施力点可能叠出很大的角速度，生成当帧就钳到上限，不等下一次物理回调。
	_sanitize_velocities(body)


static func _basis_is_finite(basis: Basis) -> bool:
	return basis.x.is_finite() and basis.y.is_finite() and basis.z.is_finite()


static func _xform_is_finite(xform: Transform3D) -> bool:
	return xform.origin.is_finite() and _basis_is_finite(xform.basis)


## 净化速度：非有限值归零，有限但超限的钳到上限。返回是否遇到非有限速度。
func _sanitize_velocities(body: RigidBody3D) -> bool:
	var had_non_finite := false
	var lin := body.linear_velocity
	if not lin.is_finite():
		body.linear_velocity = Vector3.ZERO
		had_non_finite = true
	elif lin.length_squared() > MAX_LINEAR_SPEED * MAX_LINEAR_SPEED:
		body.linear_velocity = lin.normalized() * MAX_LINEAR_SPEED
	var ang := body.angular_velocity
	if not ang.is_finite():
		body.angular_velocity = Vector3.ZERO
		had_non_finite = true
	elif ang.length_squared() > MAX_ANGULAR_SPEED * MAX_ANGULAR_SPEED:
		body.angular_velocity = ang.normalized() * MAX_ANGULAR_SPEED
	return had_non_finite


## 物理步内第一道防线：_integrate_forces 在物理解算前调用，
## 直接改 state 的线/角速度和位移，异常冲量不会先被步进成巨大的位置修正。
func _guard_integrate(body: RigidBody3D, state: PhysicsDirectBodyState3D) -> void:
	if bool(body.get_meta(META_GUARD_FROZEN, false)):
		state.linear_velocity = Vector3.ZERO
		state.angular_velocity = Vector3.ZERO
		return
	var lin: Vector3 = state.linear_velocity
	if not lin.is_finite():
		state.linear_velocity = Vector3.ZERO
	elif lin.length_squared() > MAX_LINEAR_SPEED * MAX_LINEAR_SPEED:
		state.linear_velocity = lin.normalized() * MAX_LINEAR_SPEED
	var ang: Vector3 = state.angular_velocity
	if not ang.is_finite():
		state.angular_velocity = Vector3.ZERO
	elif ang.length_squared() > MAX_ANGULAR_SPEED * MAX_ANGULAR_SPEED:
		state.angular_velocity = ang.normalized() * MAX_ANGULAR_SPEED
	var xform: Transform3D = state.transform
	var spawn_origin: Vector3 = body.get_meta(META_SPAWN_ORIGIN, Vector3.ZERO)
	var last_safe: Transform3D = body.get_meta(
		META_LAST_SAFE_XFORM, Transform3D(Basis.IDENTITY, spawn_origin)
	)
	if not _xform_is_finite(xform) or not spawn_origin.is_finite():
		_freeze_state(body, state, last_safe, spawn_origin)
		return
	if not _xform_is_finite(last_safe):
		last_safe = Transform3D(Basis.IDENTITY, spawn_origin)
	var drift: Vector3 = xform.origin - spawn_origin
	var horizontal: float = Vector2(drift.x, drift.z).length()
	var step_move: float = xform.origin.distance_to(last_safe.origin)
	if (
		drift.y > MAX_UPWARD_DRIFT
		or horizontal > MAX_HORIZONTAL_DRIFT
		or step_move > MAX_STEP_DISPLACEMENT
	):
		_freeze_state(body, state, last_safe, spawn_origin)
		return
	body.set_meta(META_LAST_SAFE_XFORM, xform)


func _freeze_state(body: RigidBody3D, state: PhysicsDirectBodyState3D, last_safe: Transform3D, spawn_origin: Vector3) -> void:
	var restore: Transform3D = last_safe
	if not _xform_is_finite(restore):
		var safe_origin: Vector3 = spawn_origin if spawn_origin.is_finite() else Vector3.ZERO
		restore = Transform3D(Basis.IDENTITY, safe_origin)
	state.linear_velocity = Vector3.ZERO
	state.angular_velocity = Vector3.ZERO
	body.freeze = true
	state.transform = restore
	body.global_transform = restore
	body.set_meta(META_LAST_SAFE_XFORM, restore)
	body.set_meta(META_GUARD_FROZEN, true)
	body.set_meta(META_GUARD_FREEZE_COUNT, int(body.get_meta(META_GUARD_FREEZE_COUNT, 0)) + 1)


## 速度与位移双重保险（_physics_process 备份）：每帧兜底，保证穿透修正/解算爆炸也不会让碎块飞出地图。
## 1) 非有限线速度/角速度归零，超限速度钳制；
## 2) 非有限变换、单步位移超过 0.5m、或相对生成原点向上超 2m/水平超 6m 时，
##    把碎块回拉到上一安全变换并冻结（冻结后不再参与解算，不会反复爆炸）。
func _physics_process(_delta: float) -> void:
	for child in get_children():
		if child is RigidBody3D:
			_guard_chunk(child as RigidBody3D)


func _guard_chunk(body: RigidBody3D) -> void:
	if bool(body.get_meta(META_GUARD_FROZEN, false)):
		body.linear_velocity = Vector3.ZERO
		body.angular_velocity = Vector3.ZERO
		return
	_sanitize_velocities(body)
	var xform: Transform3D = body.global_transform
	var spawn_origin: Vector3 = body.get_meta(META_SPAWN_ORIGIN, Vector3.ZERO)
	var last_safe: Transform3D = body.get_meta(
		META_LAST_SAFE_XFORM, Transform3D(Basis.IDENTITY, spawn_origin)
	)
	if not _xform_is_finite(xform) or not spawn_origin.is_finite():
		_freeze_and_restore(body, last_safe, spawn_origin)
		return
	if not _xform_is_finite(last_safe):
		last_safe = Transform3D(Basis.IDENTITY, spawn_origin)
	var drift: Vector3 = xform.origin - spawn_origin
	var horizontal: float = Vector2(drift.x, drift.z).length()
	var step_move: float = xform.origin.distance_to(last_safe.origin)
	if (
		drift.y > MAX_UPWARD_DRIFT
		or horizontal > MAX_HORIZONTAL_DRIFT
		or step_move > MAX_STEP_DISPLACEMENT
	):
		_freeze_and_restore(body, last_safe, spawn_origin)
		return
	body.set_meta(META_LAST_SAFE_XFORM, xform)


func _freeze_and_restore(body: RigidBody3D, last_safe: Transform3D, spawn_origin: Vector3) -> void:
	body.linear_velocity = Vector3.ZERO
	body.angular_velocity = Vector3.ZERO
	var restore: Transform3D = last_safe
	if not _xform_is_finite(restore):
		var safe_origin: Vector3 = spawn_origin if spawn_origin.is_finite() else Vector3.ZERO
		restore = Transform3D(Basis.IDENTITY, safe_origin)
	body.freeze = true
	body.global_transform = restore
	body.set_meta(META_LAST_SAFE_XFORM, restore)
	body.set_meta(META_GUARD_FROZEN, true)
	body.set_meta(META_GUARD_FREEZE_COUNT, int(body.get_meta(META_GUARD_FREEZE_COUNT, 0)) + 1)
