class_name Grenade
extends RigidBody3D

## 烟雾软边贴图：和烟雾迫击炮共用同一张，两套烟的观感保持一致。
const SmokeTextureScript := preload("res://scripts/combat/smoke_texture.gd")
## 干扰器注册表：落点被压制时这发标记弹直接作废（不立信标、不请支援）。
const JammerFieldScript := preload("res://scripts/combat/jammer_field.gd")

## 破片手雷：抛物线飞行、定时引信、范围伤害。
## 不直接引用 Player/EnemyAgent 类型，靠 group + 方法名解耦。
## 外观按 M67 程序化拼装（弹体 + 引信 + 保险握片 + 拉环），不使用外部素材。

# M67 实弹参考：弹体直径 64mm，含引信总高约 90mm。
const BODY_RADIUS := 0.032
const BODY_STRETCH := 1.18
const FUSE_RADIUS := 0.012
const FUSE_HEIGHT := 0.03
const FUSE_Y := 0.032

# 闪光弹的致盲半径；破片弹的伤害半径仍由 damage/radius 字段控制。
const FLASH_RADIUS := 12.0
# 烟雾云参数：玩家嫌 5 米太小，扩到 7.5 米、持续 14 秒。AI 的遮断判定
# 也用这个半径，所以扩大后是真的"一整条街都看不清"，不只是画面变大。
const SMOKE_RADIUS := 7.5
const SMOKE_LIFETIME := 14.0

var fuse := 2.6
var damage := 90.0
var radius := 6.0
## 爆炸球的视觉半径（米）。>0 时火球按这个半径放大，让"看到的爆炸范围"等于
## 真正结算伤害的半径；0 保持破片雷原来的 3.2 米观感。
var blast_visual_radius := 0.0
var from_player := false

## 投掷物类型："frag" 破片 / "smoke" 烟雾 / "flash" 闪光 / "impact" 碰炸 /
## "marker_*" 呼叫式支援的标记弹。
## 默认必须是 "frag"：enemy.gd 的 _try_throw_grenade 直接 new Grenade()，
## 不设置 kind，靠这个默认值保持 AI 投雷的伤害和外观完全不变。
var kind := "frag"

## 七种标记弹 → 支援种类 + 信标颜色 + 信标形态。
## 颜色就是玩家区分支援的唯一线索，和投掷物罐体颜色必须一致（见 _build_canister）。
## beacon：
##   "smoke"  彩色烟柱，一直冒到支援抵达，抵达后慢慢散（见 marker_beacon.gd）
##   "strobe" 红外频闪，不冒烟，只一闪一闪 —— 两种红外弹都是这个形态
const SUPPORT_MARKERS := {
	"marker_smoke": {"kind": "mortar", "color": Color(1.0, 0.72, 0.22), "beacon": "smoke"},
	"marker_ir": {"kind": "missile", "color": Color(1.0, 0.20, 0.16), "beacon": "strobe"},
	"marker_supply": {"kind": "supply", "color": Color(0.35, 0.95, 0.45), "beacon": "smoke"},
	"marker_heli": {"kind": "heli", "color": Color(0.32, 0.55, 1.0), "beacon": "smoke"},
	# 侦察弹走红外外观（红色频闪），与导弹弹同色系，靠模型区分：
	# 侦察弹头上有碟形天线，导弹弹带尾翼。
	"marker_ir_recon": {"kind": "drone", "color": Color(1.0, 0.20, 0.16), "beacon": "strobe"},
	# 信号干扰器：beacon = "none" —— 它本身就是"不频闪、不放烟"的那一发，
	# 立个信标反而会让人以为支援在路上了。
	"marker_jammer": {"kind": "jammer", "color": Color(0.72, 0.74, 0.70), "beacon": "none"},
	# 铝箔烟雾：银白烟柱，跟普通烟标一样竖着，但烟对热成像同样不透明（见 support_director）。
	"marker_chaff": {"kind": "chaff", "color": Color(0.80, 0.82, 0.84), "beacon": "smoke"},
}

var _exploded := false
var _fuse_timer: Timer
# 碰炸雷出手后的保险时间：太短会在投掷者面前炸，太长又失去"碰炸"意义。
var _arm_timer := 0.0
var _impact_pending := false

# 同屏可能有很多颗雷，材质按颜色缓存成静态变量：
# 所有雷共用同一批 StandardMaterial3D，既不重复占显存，也方便引擎合批。
static var _mat_body: StandardMaterial3D = null
static var _mat_groove: StandardMaterial3D = null
static var _mat_fuse: StandardMaterial3D = null
static var _mat_lever: StandardMaterial3D = null
static var _mat_ring: StandardMaterial3D = null
# 闪光弹用浅灰/银色弹体，跟破片弹的军绿色一眼区分开；材质同样静态缓存。
static var _mat_flash_body: StandardMaterial3D = null
static var _mat_flash_groove: StandardMaterial3D = null
# 碰炸雷：比破片雷略浅、偏黄的军绿色，外形是更大的光滑球体。
static var _mat_impact_body: StandardMaterial3D = null
static var _mat_impact_groove: StandardMaterial3D = null


func _ready() -> void:
	mass = 0.4
	gravity_scale = 1.0
	collision_layer = 8
	collision_mask = 1
	# 碰炸雷要能撞到敌人身上起爆；普通雷仍然只和静态世界碰撞。
	if kind == "impact":
		collision_mask = 1 | 4
	continuous_cd = true

	# 碰撞体保持原样：投掷手感和爆炸遮挡（_is_blocked）都依赖这个 0.09 的球，
	# 不能跟着外观一起缩小，否则会和地面/墙面的接触行为都变掉。
	var col := CollisionShape3D.new()
	var shape := SphereShape3D.new()
	# 碰撞半径要贴合新模型（弹体半径 0.032 + 保险片），太大手雷会悬在地面上方。
	# 碰炸雷是更大的球，碰撞体也跟着放大。
	shape.radius = 0.05 if kind == "impact" else 0.04
	col.shape = shape
	add_child(col)

	_build_model()

	# 碰炸雷：出手先保险 0.15 秒，之后第一次碰到墙/地面就起爆。
	if kind == "impact":
		_arm_timer = 0.15
		contact_monitor = true
		max_contacts_reported = 4
		body_entered.connect(_on_body_entered)

	# 出手时给一个随机翻滚，否则飞出去的手雷像被平移的方块一样笔直。
	# 转速压在个位数弧度/秒：太快看不清外观，落地后又像陀螺。
	angular_velocity = Vector3(
		randf_range(-4.0, 4.0),
		randf_range(-6.0, 6.0),
		randf_range(-4.0, 4.0)
	)
	angular_damp = 1.2

	var timer := Timer.new()
	timer.wait_time = fuse
	timer.one_shot = true
	timer.timeout.connect(_explode)
	add_child(timer)
	timer.start()
	_fuse_timer = timer
	# AI 靠这个组找落在脚边的破片雷，看到就撒腿跑。
	add_to_group("grenades")


## 还有没有杀伤力：破片/碰炸雷没炸之前才算危险，烟雾/闪光不触发 AI 躲避。
func is_hazard() -> bool:
	return not _exploded and (kind == "frag" or kind == "impact")


func _physics_process(delta: float) -> void:
	if _arm_timer > 0.0:
		_arm_timer = maxf(0.0, _arm_timer - delta)
	# 近距离撞墙发生在保险时间内：先记下，保险一结束立刻起爆。
	if _impact_pending and _arm_timer <= 0.0 and not _exploded:
		_explode()


func _on_body_entered(_body: Node) -> void:
	if kind != "impact" or _exploded:
		return
	_impact_pending = true
	if _arm_timer <= 0.0:
		_explode()


## 还剩几秒起爆。AI 用它判断"现在就翻出去还是撤"。
func fuse_left() -> float:
	return _fuse_timer.time_left if _fuse_timer != null else 0.0


func _build_model() -> void:
	# 烟雾弹、闪光弹和七种标记弹共用同一个“圆柱罐 + 头盖”的模型，只换颜色：
	# 烟雾灰罐、闪光白罐、标记弹罐体用各自标识烟的颜色。
	if kind == "smoke" or kind == "flash" or SUPPORT_MARKERS.has(kind):
		_build_canister()
		return
	if kind == "impact":
		_build_impact()
		return
	_ensure_materials()

	# 闪光弹复用 M67 的几何外形，只换弹体/刻痕材质：
	# 重做一套模型既费事，又会让两种雷的碰撞体积和投掷手感不一致。
	var body_mat := _mat_flash_body if kind == "flash" else _mat_body
	var groove_mat := _mat_flash_groove if kind == "flash" else _mat_groove

	# 所有可见部件都挂在 GrenadeBody 下：整体旋转、日后微调只碰这一个节点，
	# 不会波及碰撞体和 Timer。
	var body := Node3D.new()
	body.name = "GrenadeBody"
	add_child(body)

	# 主弹体：M67 不是正球，而是上下略长的椭球。
	# 用半径 0.032 的球沿 Y 拉 1.18 倍，保证直径仍是 64mm、只在纵向变长，
	# 比直接改 SphereMesh.height 更直观（后者会同时改掉"半径"的含义）。
	var shell := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = BODY_RADIUS
	sphere.height = BODY_RADIUS * 2.0
	# 默认 64x32 段对这种厘米级物体太奢侈，20x10 已经看不出棱角。
	sphere.radial_segments = 20
	sphere.rings = 10
	shell.mesh = sphere
	shell.scale = Vector3(1.0, BODY_STRETCH, 1.0)
	shell.material_override = body_mat
	body.add_child(shell)

	# 预置破片槽：M67 靠壳体内壁刻槽控制破片形状，外观上是几条纵向棱线。
	# 这里用薄长方体当凸棱来"读"成刻痕（竖条比横环更接近原版）。
	# 椭球表面是弯的，直条两端必然离开壳体，所以棱条只做 34mm 高：
	# 再高两端就会翘起成明显的板子，反而更假。
	for i in 4:
		var angle := TAU * float(i) / 4.0
		var groove := _make_box(
			Vector3(0.002, 0.034, 0.016),
			Vector3(cos(angle) * 0.0315, 0.0, sin(angle) * 0.0315),
			groove_mat
		)
		# 绕 Y 转 -angle，让薄片的厚度方向对准径向，长边贴着壳体。
		groove.rotation.y = -angle
		body.add_child(groove)

	# 引信头：灰白金属圆柱，中心放在 y=0.032 让下半截插进弹体，
	# 弹体顶部和引信之间就不会露出缝。
	var fuse_head := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = FUSE_RADIUS
	cyl.bottom_radius = FUSE_RADIUS
	cyl.height = FUSE_HEIGHT
	cyl.radial_segments = 16
	fuse_head.mesh = cyl
	fuse_head.material_override = _mat_fuse
	fuse_head.position = Vector3(0.0, FUSE_Y, 0.0)
	body.add_child(fuse_head)

	# 保险握片：实枪件是一根弹性钢条，从引信顶部压住弹体侧面再勾到底部。
	# 三段细长 Box 拼成折线：顶部压片卡在引信上，斜主条贴着椭球肩部，底部小勾外翘。
	var lever_top := _make_box(
		Vector3(0.016, 0.003, 0.010), Vector3(0.010, 0.047, 0.0), _mat_lever
	)
	body.add_child(lever_top)

	var lever_main := _make_box(
		Vector3(0.003, 0.047, 0.010), Vector3(0.0225, 0.026, 0.0), _mat_lever
	)
	# 斜着放：直条沿椭球侧面走必然有一头悬空，斜跨肩部才能两头都贴着壳体。
	lever_main.rotation.z = deg_to_rad(26.6)
	body.add_child(lever_main)

	var lever_hook := _make_box(
		Vector3(0.012, 0.0035, 0.010), Vector3(0.031, 0.0035, 0.0), _mat_lever
	)
	body.add_child(lever_hook)

	# 拉环：细金属环平躺在引信顶上，稍微歪一点，像是随手插在引信上的保险销环。
	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.008
	torus.outer_radius = 0.011
	torus.rings = 20
	torus.ring_segments = 8
	ring.mesh = torus
	ring.material_override = _mat_ring
	ring.position = Vector3(0.0, 0.049, 0.0)
	ring.rotation = Vector3(deg_to_rad(18.0), 0.0, deg_to_rad(8.0))
	body.add_child(ring)


## 烟雾/闪光弹的圆柱罐体：罐身 + 头盖 + 拉环，只靠颜色区分型号。
## 标记弹不再在这里拼：它们有自己的五套外形（见 MarkerModels），
## 飞行中的投掷体与地上掉落的物资用同一套模型。
func _build_canister() -> void:
	if MarkerModels.is_marker(kind):
		var marker_body := MarkerModels.build(kind)
		marker_body.name = "GrenadeBody"
		add_child(marker_body)
		return
	_ensure_materials()
	var body := Node3D.new()
	body.name = "GrenadeBody"
	add_child(body)

	var tint := Color(0.52, 0.53, 0.52) if kind == "smoke" else Color(0.88, 0.88, 0.85)
	if SUPPORT_MARKERS.has(kind):
		# 标记弹罐体用标识烟同色（再压暗一点）：一眼分清叫的是哪种支援。
		var marker_cfg: Dictionary = SUPPORT_MARKERS[kind]
		var marker_color: Color = marker_cfg["color"]
		tint = marker_color.darkened(0.15)
	var shell_mat := _make_material(tint, 0.55, 0.4)
	var cap_mat := _make_material(tint.darkened(0.35), 0.8, 0.3)

	var can := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.033
	cylinder.bottom_radius = 0.033
	cylinder.height = 0.11
	cylinder.radial_segments = 18
	can.mesh = cylinder
	can.material_override = shell_mat
	body.add_child(can)

	var cap := MeshInstance3D.new()
	var cap_mesh := CylinderMesh.new()
	cap_mesh.top_radius = 0.019
	cap_mesh.bottom_radius = 0.024
	cap_mesh.height = 0.024
	cap_mesh.radial_segments = 14
	cap.mesh = cap_mesh
	cap.material_override = cap_mat
	cap.position.y = 0.066
	body.add_child(cap)

	var ring := MeshInstance3D.new()
	var torus := TorusMesh.new()
	torus.inner_radius = 0.008
	torus.outer_radius = 0.011
	torus.rings = 18
	torus.ring_segments = 8
	ring.mesh = torus
	ring.material_override = _mat_ring if _mat_ring != null else cap_mat
	ring.position.y = 0.09
	ring.rotation = Vector3(deg_to_rad(90.0), 0.0, 0.0)
	body.add_child(ring)


## 碰炸雷：更大的光滑球体 + 扁平提环 + 略浅的军绿色。
func _build_impact() -> void:
	_ensure_materials()
	var body := Node3D.new()
	body.name = "GrenadeBody"
	add_child(body)

	var shell := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.042
	sphere.height = 0.084
	sphere.radial_segments = 24
	sphere.rings = 12
	shell.mesh = sphere
	shell.material_override = _mat_impact_body
	body.add_child(shell)

	# 赤道压痕：让球体不是完全光滑，同时和破片雷的纵向刻槽区分开。
	var band := MeshInstance3D.new()
	var band_mesh := TorusMesh.new()
	band_mesh.inner_radius = 0.040
	band_mesh.outer_radius = 0.043
	band_mesh.rings = 24
	band_mesh.ring_segments = 6
	band.mesh = band_mesh
	band.material_override = _mat_impact_groove
	body.add_child(band)

	var fuse_head := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = FUSE_RADIUS
	cyl.bottom_radius = FUSE_RADIUS
	cyl.height = FUSE_HEIGHT
	cyl.radial_segments = 16
	fuse_head.mesh = cyl
	fuse_head.material_override = _mat_fuse
	fuse_head.position = Vector3(0.0, 0.042, 0.0)
	body.add_child(fuse_head)

	# 保险握片：从引信顶压到球体侧面。
	var lever_top := _make_box(
		Vector3(0.016, 0.003, 0.010), Vector3(0.012, 0.060, 0.0), _mat_lever)
	body.add_child(lever_top)
	var lever_main := _make_box(
		Vector3(0.003, 0.052, 0.010), Vector3(0.029, 0.046, 0.0), _mat_lever)
	lever_main.rotation.z = deg_to_rad(24.0)
	body.add_child(lever_main)

	# 提环：沿 Y 压扁，看起来是一枚贴在上面的扁平金属环。
	var ring := MeshInstance3D.new()
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.012
	ring_mesh.outer_radius = 0.017
	ring_mesh.rings = 20
	ring_mesh.ring_segments = 8
	ring.mesh = ring_mesh
	ring.material_override = _mat_ring
	ring.position = Vector3(0.0, 0.063, 0.0)
	ring.scale = Vector3(1.0, 0.25, 1.0)
	body.add_child(ring)


static func _ensure_materials() -> void:
	if _mat_body != null:
		return
	_mat_body = _make_material(Color(0.19, 0.21, 0.16), 0.1, 0.85)
	# 刻痕比弹体更深一点：纯几何做不出真凹槽，只能靠明暗差把槽"读"出来。
	_mat_groove = _make_material(Color(0.12, 0.14, 0.10), 0.15, 0.9)
	_mat_fuse = _make_material(Color(0.55, 0.55, 0.5), 0.2, 0.8)
	_mat_lever = _make_material(Color(0.45, 0.47, 0.42), 0.7, 0.45)
	# 拉环是全雷唯一的高光点：metallic 拉满、粗糙度压低，一眼能认出是金属。
	_mat_ring = _make_material(Color(0.6, 0.6, 0.58), 0.9, 0.25)
	# 闪光弹：浅银灰 + 高金属度，在暗处也能靠反光和军绿色破片弹区分。
	_mat_flash_body = _make_material(Color(0.66, 0.68, 0.70), 0.75, 0.35)
	_mat_flash_groove = _make_material(Color(0.50, 0.52, 0.55), 0.80, 0.30)
	# 碰炸雷：比破片雷略浅、偏暖的军绿色，暗处一眼能和 M67 分开。
	_mat_impact_body = _make_material(Color(0.26, 0.25, 0.17), 0.12, 0.82)
	_mat_impact_groove = _make_material(Color(0.18, 0.17, 0.12), 0.18, 0.88)


static func _make_material(color: Color, metallic: float, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.metallic = metallic
	mat.roughness = roughness
	return mat


static func _make_box(size: Vector3, pos: Vector3, mat: StandardMaterial3D) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	mesh.position = pos
	return mesh


func _explode() -> void:
	if _exploded:
		return
	_exploded = true
	GamepadSupport.pulse(_blast_rumble_kind())


## 爆炸震动按距离衰减：脚边一发是重振，隔条街只剩轻微抖动。
func _blast_rumble_kind() -> String:
	var body := get_tree().get_first_node_in_group("player") as Node3D
	if body != null and body.global_position.distance_to(global_position) > 18.0:
		return "explosion_far"
	return "explosion"

	match kind:
		"smoke":
			# 烟雾弹不爆炸：只放烟，伤害字段保持 0，避免误伤队友/敌人。
			_spawn_smoke()
			# 现有音效库里没有单独的烟雾弹音，借用爆炸声压低音量、降调，
			# 听感上像罐体"噗"地喷开而不是爆炸。
			Sfx.play_at("explosion", global_position, -12.0, 0.6)
		"flash":
			# 闪光弹只对玩家生效（AI 的致盲逻辑在 enemy.gd，本任务禁改）。
			_flash_targets()
			_spawn_flash_effect()
			Sfx.play_at("flash", global_position, 2.0)
		"marker_smoke", "marker_ir", "marker_supply", "marker_heli", "marker_ir_recon", \
				"marker_jammer", "marker_chaff":
			# 标记弹落地：先铺一柱对应颜色的标识烟，再请对应的支援。烟难本身不放伤害。
			_call_support()
		_:
			# 默认分支保持破片雷原有行为：伤害、遮挡减伤、橙色爆炸球全部不变。
			_damage_targets()
			_spawn_effect()
			Sfx.play_at("explosion", global_position, 2.0)
	queue_free()


func _damage_targets() -> void:
	var group_name := "enemies" if from_player else "player"
	for node in get_tree().get_nodes_in_group(group_name):
		_apply_blast(node)
	if not from_player:
		# 合作模式：AI 扔的破片雷必须也能炸到队友替身。
		# 以前只遍历本机 player 组，替身对 AI 手雷完全免疫——玩家会看到手雷在身边
		# 炸开却一点血都不掉。
		for node in get_tree().get_nodes_in_group("remote_players"):
			_apply_blast(node)


## 单个人形的爆炸结算：距离衰减 + 遮挡减伤 + 压制。
func _apply_blast(node) -> void:
	if not is_instance_valid(node):
		return
	if node.has_method("is_dead") and node.is_dead():
		return
	if node.has_method("is_alive") and not node.is_alive():
		return

	var target_pos: Vector3 = node.global_position + Vector3(0, 1.0, 0)
	var dist := global_position.distance_to(target_pos)
	if dist > radius:
		return

	var falloff := 1.0 - dist / radius
	var dmg := damage * falloff
	if _is_blocked(target_pos):
		dmg *= 0.4
	# 不管有没有打穿，近处的人都会被震住：玩家和 AI 一样吃压制。
	if node.has_method("add_suppression"):
		node.add_suppression(55.0 * falloff, global_position)
	# 掉落物、探针假人、支援标记这些也在组里但没有 take_damage，
	# 直接调用会抛 "Nonexistent function 'take_damage' in base 'Node3D'"。
	if not node.has_method("take_damage"):
		return
	node.take_damage(dmg)


func _is_blocked(target_pos: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		global_position + Vector3(0, 0.2, 0), target_pos, 1
	)
	var hit := space.intersect_ray(query)
	return not hit.is_empty()


## 破片雷爆炸表现：核心闪光 + 火球 + 火星 + 烟柱。
## 玩家和爆炸之间隔着墙时只留烟柱，火光不会透墙。
## blast_visual_radius > 0 时按该半径放大火球（导弹用），否则保持 3.2 米老观感。
func _spawn_effect() -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var pos := global_position
	var visual_scale := blast_visual_scale()
	if not _visible_from_player(pos):
		_spawn_smoke_plume(pos, scene)
		return

	# 1. 核心闪光：一两帧的纯白爆闪，先把眼睛打一下。
	var flash := MeshInstance3D.new()
	var flash_mesh := SphereMesh.new()
	flash_mesh.radius = 0.8
	flash_mesh.height = 1.6
	flash.mesh = flash_mesh
	var flash_mat := _effect_material(Color(1.0, 0.96, 0.85, 1.0), Color(1.0, 0.9, 0.7), 9.0)
	flash.material_override = flash_mat
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(flash)
	flash.global_position = pos
	var t1 := flash.create_tween()
	t1.tween_property(flash, "scale", Vector3(2.0, 2.0, 2.0) * visual_scale, 0.06)
	t1.parallel().tween_property(flash_mat, "albedo_color:a", 0.0, 0.14)
	t1.tween_callback(flash.queue_free)

	# 2. 火球：橙红色、膨胀得慢一点，负责"体积"。
	var fireball := MeshInstance3D.new()
	var ball_mesh := SphereMesh.new()
	ball_mesh.radius = 1.0
	ball_mesh.height = 2.0
	fireball.mesh = ball_mesh
	# 发光强度压到 3：6 的橙色经过 ACES 会被洗成奶白，看不出是火。
	var fire_mat := _effect_material(Color(1.0, 0.42, 0.10, 0.95), Color(1.0, 0.34, 0.05), 3.0)
	fireball.material_override = fire_mat
	fireball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(fireball)
	fireball.global_position = pos
	var t2 := fireball.create_tween()
	t2.tween_property(fireball, "scale", Vector3(3.2, 2.2, 3.2) * visual_scale, 0.28)
	t2.parallel().tween_property(fire_mat, "albedo_color:a", 0.0, 0.34)
	t2.tween_callback(fireball.queue_free)

	_spawn_sparks(pos, scene)
	_spawn_smoke_plume(pos, scene)


## 爆炸球缩放系数：视觉半径 / 原来破片雷的 3.2 米。1.0 = 原样。
## 独立成函数是为了让探针能断言"导弹视觉半径真的等于伤害半径"。
func blast_visual_scale() -> float:
	if blast_visual_radius <= 0.0:
		return 1.0
	return blast_visual_radius / 3.2


## 爆炸点到玩家眼睛之间有没有墙。挡住就不放火光，避免"隔着楼看到爆炸"。
func _visible_from_player(pos: Vector3) -> bool:
	for node in get_tree().get_nodes_in_group("player"):
		if not is_instance_valid(node) or not (node is Player):
			continue
		var cam: Camera3D = node.camera
		if cam == null:
			continue
		var space: PhysicsDirectSpaceState3D = node.get_world_3d().direct_space_state
		var query := PhysicsRayQueryParameters3D.create(
			pos + Vector3(0, 0.4, 0), cam.global_position, 1)
		query.exclude = [node.get_rid()]
		return space.intersect_ray(query).is_empty()
	return true


func _effect_material(color: Color, emission: Color, energy: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy_multiplier = energy
	return mat


## 火星：高速向外抛射、受重力下坠，短命。
func _spawn_sparks(pos: Vector3, scene: Node) -> void:
	var sparks := GPUParticles3D.new()
	sparks.amount = 44
	sparks.lifetime = 0.65
	sparks.one_shot = true
	sparks.explosiveness = 1.0
	sparks.emitting = true
	sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 0.35
	process.direction = Vector3(0, 1, 0)
	process.spread = 80.0
	process.initial_velocity_min = 8.0
	process.initial_velocity_max = 17.0
	process.gravity = Vector3(0, -20.0, 0)
	process.scale_min = 0.5
	process.scale_max = 1.1
	process.color = Color(1.0, 0.78, 0.38)
	sparks.process_material = process

	var quad := QuadMesh.new()
	quad.size = Vector2(0.11, 0.11)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(1.0, 0.8, 0.4)
	quad.material = mat
	sparks.draw_pass_1 = quad
	sparks.visibility_aabb = AABB(Vector3(-12, -6, -12), Vector3(24, 14, 24))
	scene.add_child(sparks)
	sparks.global_position = pos
	sparks.finished.connect(sparks.queue_free)


## 标记弹落地后的统一入口：先立一个"支援在路上"的信标，再请调度器受理。
## 七种支援的颜色、信标形态、对应 kind 全部写在 SUPPORT_MARKERS 表里，
## 以后加第六种只需要改那张表 + player.gd 的投掷表。
func _call_support() -> void:
	if not SUPPORT_MARKERS.has(kind):
		return
	# 每日任务「无支援」词条：本局只要叫过一次支援就算破戒。
	GameState.daily_support_used = true
	var cfg: Dictionary = SUPPORT_MARKERS[kind]
	# 落点在信号干扰器作用范围内：这一发直接作废 —— 不频闪、不放烟、不请支援。
	# 干扰器连自己的信标一起压制，所以这是"无差别"判定，不问是谁扔的。
	if JammerFieldScript.is_jammed(global_position):
		Sfx.play_at("switch", global_position, -12.0, 0.6)
		return
	var color: Color = cfg["color"]
	var beacon_mode := String(cfg.get("beacon", "smoke"))
	# 先申请支援，被拒就不立信标：冷却中或本局次数用完时地上留一根冒烟的信标，
	# 玩家会以为"已经在路上了"，其实是白扔。前摇是定时器，先申请后立信标不会丢信号。
	if not Support.request_support(String(cfg["kind"]), global_position, from_player):
		# 低沉的"没接通"短音：和正常落地的无线电咔哒区分开，不占用画面文字。
		Sfx.play_at("switch", global_position, -14.0, 0.55)
		return
	# 信标必须挂在场景根上：标记弹落地后立刻 queue_free，挂在弹体上会一起消失。
	# beacon == "none" 的支援（信号干扰器）不立信标，它本身就是一次投放。
	if beacon_mode != "none":
		var scene := get_tree().current_scene
		if scene == null:
			scene = get_tree().root
		MarkerBeacon.spawn(scene, global_position, String(cfg["kind"]), color, beacon_mode)
	# 这里原来借的是闪光弹的爆响(:flash)，听感就是一声短耳鸣——玩家会以为是致盲。
	# 标记弹落地的正确反馈是"机械咔哒 + 无线电发报"，用 switch 压低调门即可。
	Sfx.play_at("switch", global_position, -4.0, 0.85)



## 烟柱：爆炸后的黑灰色浓烟，慢慢上浮。
func _spawn_smoke_plume(pos: Vector3, scene: Node) -> void:
	var plume := GPUParticles3D.new()
	plume.amount = 48
	plume.lifetime = 2.0
	plume.one_shot = true
	plume.explosiveness = 0.92
	plume.emitting = true
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 1.0
	process.direction = Vector3(0, 1, 0)
	process.spread = 55.0
	process.initial_velocity_min = 1.2
	process.initial_velocity_max = 3.4
	process.gravity = Vector3(0, 0.7, 0)
	process.damping_min = 0.6
	process.damping_max = 1.6
	process.scale_min = 1.6
	process.scale_max = 3.2
	process.color = Color(0.24, 0.23, 0.22, 0.5)
	plume.process_material = process

	var quad := QuadMesh.new()
	quad.size = Vector2(3.0, 3.0)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _soft_texture()
	mat.albedo_color = Color(0.55, 0.53, 0.5)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	plume.draw_pass_1 = quad
	plume.visibility_aabb = AABB(Vector3(-14, -4, -14), Vector3(28, 16, 28))
	scene.add_child(plume)
	plume.global_position = pos
	var free_timer := Timer.new()
	free_timer.wait_time = 2.4
	free_timer.one_shot = true
	free_timer.timeout.connect(plume.queue_free)
	plume.add_child(free_timer)
	free_timer.start()


## 径向渐变的软边贴图。烟柱和烟雾弹共用，避免复制两份渐变代码。
func _soft_texture() -> GradientTexture2D:
	# 烟雾弹和烟雾迫击炮共用同一张软边贴图，统一到 SmokeTexture。
	return SmokeTextureScript.make()


# ================================================================ 闪光弹

## 闪光弹按"看不看得见"结算，而不是按半径一刀切：
##  - 距离越远越弱（12 米外完全没有）；
##  - 中途隔着墙（_is_blocked）直接免致盲；
##  - 目标必须朝着闪光（120° 视锥内），背对只剩一点点余辉，完全背对无效。
## 这样"背对闪光弹"和"躲在掩体后探头"才有真实收益，也和玩家的白屏体感一致。
func _flash_targets() -> void:
	for group_name in ["player", "enemies"]:
		for node in get_tree().get_nodes_in_group(group_name):
			if not is_instance_valid(node):
				continue
			if node.has_method("is_dead") and node.is_dead():
				continue
			if node.has_method("is_alive") and not node.is_alive():
				continue
			# AI 需要能打空一梭子再恢复，玩家不需要这么长的白屏，
			# 但两边共用同一段距离衰减，手感保持一致。
			if not node.has_method("blind"):
				continue
			if not (node is Node3D):
				continue

			var body := node as Node3D
			var target_pos: Vector3 = body.global_position + Vector3(0, 1.0, 0)
			var dist := global_position.distance_to(target_pos)
			if dist > FLASH_RADIUS:
				continue
			# 墙后的人只看到闪光余辉：与破片雷共用视线检测，挡住直接免致盲。
			if _is_blocked(target_pos):
				continue
			# 朝向：视野正前方 dot 1.0，侧后方递减；0.1 以下（差不多背对）不再致盲。
			var view_factor := _flash_view_factor(body)
			if view_factor <= 0.05:
				continue
			# 强化闪光：贴脸 14 秒白屏、12m 边缘仍有 6 秒；耳鸣由耳机单独缩短。
			var duration := lerpf(14.0, 6.0, clampf(dist / FLASH_RADIUS, 0.0, 1.0))
			node.blind(duration * view_factor)


## 目标朝向闪光的程度：1 = 正对，0 = 背对。用水平朝向，不看俯仰角
## （低头看地的人仍然被闪到，和真实一致）。
func _flash_view_factor(body: Node3D) -> float:
	var to_flash := global_position - body.global_position
	to_flash.y = 0.0
	if to_flash.length() < 0.01:
		return 1.0
	var facing := -body.global_basis.z
	facing.y = 0.0
	if facing.length() < 0.01:
		return 1.0
	var dot := facing.normalized().dot(to_flash.normalized())
	# dot=1 正对满效果；60° 内接近满；90° 侧对约四成（余光仍刺眼）；
	# 超过约 113° 完全无效——背对闪光不该被闪到。
	return clampf((dot + 0.4) / 1.0, 0.0, 1.0)


## 闪光弹的视觉表现：一团快速膨胀的冷白色光球，比破片雷的橙色球更短更亮。
## 闪光弹不再有白色爆炸球，只放一小团灰白烟：视觉效果换成"噗"地冒一股烟，
## 刺眼的白屏留给屏幕后处理（player.blind）。
func _spawn_flash_effect() -> void:
	var puff := GPUParticles3D.new()
	puff.amount = 28
	puff.lifetime = 1.3
	puff.one_shot = true
	puff.explosiveness = 0.9
	puff.emitting = true
	puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 0.5
	process.direction = Vector3(0, 1, 0)
	process.spread = 70.0
	process.initial_velocity_min = 0.8
	process.initial_velocity_max = 2.2
	process.gravity = Vector3(0, 0.35, 0)
	process.scale_min = 1.0
	process.scale_max = 2.0
	process.color = Color(0.78, 0.79, 0.78, 0.4)
	puff.process_material = process

	var quad := QuadMesh.new()
	quad.size = Vector2(1.6, 1.6)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = _soft_texture()
	mat.albedo_color = Color(0.82, 0.83, 0.81)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	puff.draw_pass_1 = quad
	puff.visibility_aabb = AABB(Vector3(-8, -4, -8), Vector3(16, 10, 16))

	var scene := get_tree().current_scene
	if scene:
		scene.add_child(puff)
		puff.global_position = global_position
		puff.finished.connect(puff.queue_free)


# ================================================================ 烟雾弹

## 在落点生成一团持续约 12 秒的灰白烟球。
## 粒子节点挂在场景根下而不是手雷下：手雷 _explode() 后会 queue_free，
## 烟雾必须独立存活。
## AI 的视线/射击判定查 SmokeField 静态注册表，与这里的粒子视觉解耦。
func _spawn_smoke() -> void:
	var cloud := GPUParticles3D.new()
	# 120 颗、1 米见方、直接铺满 5 米球，看起来只是几缕白气。改成小半径喷出、
	# 靠初速自己胀开，才能读成一道能遮住街道的烟墙。
	cloud.amount = 260
	cloud.lifetime = SMOKE_LIFETIME
	# HUD 在切热成像时会遍历这个组，把所有烟团的 3D 浓度压下去（热像能部分穿透）。
	cloud.add_to_group("smoke_clouds")
	cloud.one_shot = false
	cloud.emitting = true
	cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 1.8
	process.direction = Vector3(0, 1, 0)
	process.spread = 180.0
	process.initial_velocity_min = 1.2
	process.initial_velocity_max = 3.6
	# 阻尼把飞出去的粒子慢慢停住，烟才不会一路飘出 7.5 米判定范围。
	process.damping_min = 0.6
	process.damping_max = 1.6
	process.gravity = Vector3(0, 0.35, 0)
	process.scale_min = 1.8
	process.scale_max = 3.4
	process.angle_min = -180.0
	process.angle_max = 180.0
	# 单颗透明度必须压得很低：260 颗叠在一起时 0.7 会直接烧成一块白墙。
	# 0.30 让中心堆到完全不透明，边缘保留一点街道轮廓。
	process.color = Color(0.74, 0.75, 0.73, 0.30)
	cloud.process_material = process

	# 用径向渐变贴图把方形粒子修成软边烟团；纯色 QuadMesh 会看到一个个方块。
	var soft_tex := _soft_texture()

	var quad := QuadMesh.new()
	quad.size = Vector2(3.2, 3.2)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = soft_tex
	# unshaded 只保证烟不会被灯光打出硬高光；底色压到浅灰，才不会像一团白光。
	mat.albedo_color = Color(0.78, 0.79, 0.77)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	cloud.draw_pass_1 = quad


	# 粒子向外扩散后包围盒会超出默认值，手动放大，防止被视锥剔除后整团消失。
	cloud.visibility_aabb = AABB(Vector3(-26, -8, -26), Vector3(52, 20, 52))

	# 必须在 _explode() 的 queue_free 之前注册：此刻 global_position 仍是有效落点。
	# 放在加节点之前，场景根缺失时烟团的 AI 判定也不会跟着丢。
	SmokeField.register(global_position, SMOKE_RADIUS, SMOKE_LIFETIME)

	var scene := get_tree().current_scene
	if scene == null:
		return
	scene.add_child(cloud)
	# 入树后再设 global_position，场景根有非单位变换时坐标也正确。
	cloud.global_position = global_position

	# 最后 3 秒把整团烟的透明度淡到 0，配合 SmokeField 的浓度衰减：
	# 烟是慢慢散开的，不是时间一到整团消失。
	# 计时器必须在节点入树之后再 start，否则 Godot 会报"不在场景树里"。
	var fade_timer := Timer.new()
	fade_timer.wait_time = SMOKE_LIFETIME - 3.0
	fade_timer.one_shot = true
	fade_timer.timeout.connect(func() -> void:
		var fade := cloud.create_tween()
		fade.tween_property(mat, "albedo_color:a", 0.0, 3.0))
	cloud.add_child(fade_timer)
	fade_timer.start()

	# 发射 10 秒后停喷，已有粒子再飘 2 秒，12 秒整释放节点。
	var stop_timer := Timer.new()
	stop_timer.wait_time = 10.0
	stop_timer.one_shot = true
	stop_timer.timeout.connect(func() -> void: cloud.emitting = false)
	cloud.add_child(stop_timer)
	stop_timer.start()

	var free_timer := Timer.new()
	free_timer.wait_time = SMOKE_LIFETIME
	free_timer.one_shot = true
	free_timer.timeout.connect(cloud.queue_free)
	cloud.add_child(free_timer)
	free_timer.start()
