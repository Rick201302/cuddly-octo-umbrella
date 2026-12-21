class_name HitFxPool
extends Node

## 命中特效（autoload：HitFx）。
##
## 两块职责：
##   1. 弹孔：按表面材质程序化生成弹孔贴图（混凝土/木头/金属/玻璃）+ 固定上限的 Decal 池（bullet_hole），
##      并配对应材质的碎屑（木屑/火花/玻璃渣/灰）。
##   2. 命中粒子：按材质分层的血雾 / 火花 / 碎屑 / 粉尘（impact），以及爆头白闪 + 双倍血雾（headshot）。
##   3. 命中音按材质分层：肉体 flesh_hit、护甲/头盔 armor_hit、玻璃 glass_break、木头 wood_hit、
##      金属 metal_hit、混凝土 concrete_hit。全部是世界内音效，不产生任何屏幕反馈。
##
## 为什么全部池化：一局里命中每秒十几次，每次 new 一个 CPUParticles3D + Mesh + Material
## 会持续制造节点增删和资源分配，帧时间跟着抖。这里在 _ready 里预建 64 个 CPUParticles3D 环形复用，
## 网格材质（每种 kind 一套 QuadMesh + StandardMaterial3D）、Gradient、Curve 全部共享；
## 命中时只改属性和坐标，不 new 节点、不 new 资源。
##
## 粒子在世界空间播放（local_coords = false）：发射器被复用去别的位置时，上一发的粒子不会跟着瞬移。
## 发射器挂在 HitFx（autoload）下面，换关不会被释放；换场景时由 _process 统一停掉残留发射，
## 不会把上一关的血雾带进新关卡。
##
## 一个命中最多占 2 个发射器（爆头 = 血雾 + 白闪），正常命中只占 1 个 → 单帧新增 1~2 个 draw call。

# ---------------- 弹孔 ----------------
const MAX_HOLES := 180
const TEX_SIZE := 128
const CORE_SOLID := 12.0      # 实心深色圆半径
const CORE_RADIUS := 14.0     # 深色圆含渐变的总半径
const RING_RADIUS := 30.0     # 外圈浅灰环外沿
const DUST_DISTANCE := 30.0   # 超过这个距离不给弹孔配灰尘（看不见，省性能）
## 每种表面材质的弹孔贴花尺寸（x/y 为覆盖面，z 为投射深度）。木头裂口最散，金属最利落。
const HOLE_SIZES := {
	"concrete": Vector3(0.22, 0.22, 0.35),
	"wood": Vector3(0.28, 0.28, 0.35),
	"metal": Vector3(0.18, 0.18, 0.30),
	"glass": Vector3(0.42, 0.42, 0.30),
}

# ---------------- 命中粒子 ----------------
const POOL_SIZE := 64         # 预建的 CPUParticles3D 数量，环形复用
const FLASH_POOL := 4         # 爆头白闪面片（同一帧最多 4 个爆头）
const FLASH_MS := 60          # 白闪时长 0.06 秒
const FX_DISTANCE := 60.0     # 超过这个距离不生成命中粒子（60 米外只有几个像素）
const TAIL_MS := 120          # 粒子的 lifetime 结束后再多留 0.12 秒才停发射，收掉最后几粒

## 静态入口拿不到 self，靠 _ready 里记下的单例引用转发。
static var _inst: HitFxPool = null

var _textures: Dictionary = {}   # kind -> ImageTexture，按需生成、整个运行期缓存
var _holes: Array[Decal] = []
var _cursor := 0

# 粒子池：64 个 CPUParticles3D 环形复用，_stop_at 是每个槽的停发截止时间（毫秒）。
var _pool: Array[CPUParticles3D] = []
var _cursor_fx := 0
var _stop_at := PackedInt64Array()

# 爆头白闪：4 个 MeshInstance3D 面片，同上用截止时间控制显示时长。
var _flash: Array[MeshInstance3D] = []
var _flash_until := PackedInt64Array()
var _cursor_flash := 0

# 共享资源：kind -> QuadMesh / Gradient / Curve，整套运行期只建一次。
var _quads: Dictionary = {}
var _ramps: Dictionary = {}
var _curves: Dictionary = {}

# 当前场景的 instance_id：变了说明换关/重开，停掉上一关还在播的粒子。
var _scene_id := 0


## 命中特效入口。kind ∈ "flesh" "armor" "helmet" "glass" "wood" "metal" "concrete"，
## 未知 kind 按 "concrete" 处理。pos 是命中点，normal 是表面法线（弹道反方向）。
## 弹孔仍由 bullet_hole() 负责；impact() 只出粒子与材质命中音，不贴花。
## 按碰撞体/节点名粗分表面材质，供弹孔、碎屑与命中音共用。
static func surface_kind_of(collider: Object) -> String:
	if collider == null:
		return "concrete"
	if collider is BreakableGlass:
		return "glass"
	var node := collider as Node
	if node == null:
		return "concrete"
	if node.is_in_group("target_dummies"):
		return "wood"      # 训练靶是木头靶板
	if node.is_in_group("training_targets"):
		return "metal"     # 钢靶是金属
	var n := String(node.name).to_lower()
	if n.find("wood") >= 0 or n.find("plank") >= 0 or n.find("crate") >= 0 or n.find("fence") >= 0:
		return "wood"
	if n.find("metal") >= 0 or n.find("steel") >= 0 or n.find("car") >= 0 \
			or n.find("barrel") >= 0 or n.find("container") >= 0 or n.find("pipe") >= 0:
		return "metal"
	return "concrete"
static func impact(kind: String, pos: Vector3, normal: Vector3) -> void:
	if _inst == null:
		return
	_inst._impact(kind, pos, normal)


## 爆头：一次性白闪 0.06 秒（面向相机的发光面片）+ 双倍血雾。
static func headshot(pos: Vector3) -> void:
	if _inst == null:
		return
	_inst._headshot(pos)


# ================================================================ 初始化

func _ready() -> void:
	_inst = self
	_build_quads()
	_build_fx_pool()
	_build_flash_pool()


## 每种 kind 一套共享资源：QuadMesh（自带材质）、生命周期渐变、收缩曲线。
## 共 5 套资源服务 7 种 kind（armor/helmet/metal 共用 "spark"，只是颜色和速度不同）。
func _build_quads() -> void:
	_quads["flesh"] = _make_quad(0.11, Color.WHITE, false)
	_quads["spark"] = _make_quad(0.06, Color(1.0, 0.85, 0.42), true)
	_quads["glass"] = _make_quad(0.10, Color.WHITE, false)
	_quads["wood"] = _make_quad(0.09, Color.WHITE, false)
	_quads["dust"] = _make_quad(0.14, Color.WHITE, false)

	_ramps["flesh"] = _make_ramp()
	_ramps["spark"] = _make_ramp()
	_ramps["glass"] = _make_ramp()
	_ramps["wood"] = _make_ramp()
	_ramps["dust"] = _make_ramp(0.2)   # 粉尘先淡入，避免刚出现时是一排硬边方片

	for key in _quads:
		_curves[key] = _make_shrink()


## 一张小方片 + 一套材质。材质的 albedo 固定白色，真正的颜色由 CPUParticles3D.color 乘进来
## （vertex_color_use_as_albedo）：5 套共享材质就能服务 7 种 kind，不同命中不换材质、不新建资源。
## glow_color 只在使用 glow=true 时作为自发光色（火花）。
##
## glow=true 用 shaded + emission：Godot 4 的 unshaded 只输出 albedo、不吃 emission，
## 夜里就是一叠不亮的黄纸片。其余（血、玻璃、木屑、粉尘）用 unshaded，天色再暗也能看清颜色。
func _make_quad(size: float, glow_color: Color, glow: bool) -> QuadMesh:
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 面片始终朝着相机：命中点常常在墙面/敌人身上，侧看会变成一条线。
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	if glow:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
		mat.emission_enabled = true
		mat.emission = glow_color
		mat.emission_energy_multiplier = 6.0
	else:
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	var quad := QuadMesh.new()
	quad.size = Vector2(size, size)
	quad.material = mat
	return quad


## 生命周期透明度：0 秒全亮 → 最后 0 秒全透明。fade_in > 0 时先淡入再淡出。
func _make_ramp(fade_in := 0.0) -> Gradient:
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 1.0, 0.35 if fade_in > 0.0 else 1.0))
	g.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	if fade_in > 0.0:
		g.add_point(fade_in, Color(1.0, 1.0, 1.0, 1.0))
	return g


## 收缩曲线：颜色渐变之外再叠一层"越老越小"。
## 只靠 alpha 淡出时，低画质档关掉透明排序效果会打折；尺寸收缩在任何档位都看得出来。
func _make_shrink() -> Curve:
	var c := Curve.new()
	c.add_point(Vector2(0.0, 1.0))
	c.add_point(Vector2(0.65, 0.72))
	c.add_point(Vector2(1.0, 0.12))
	return c


func _build_fx_pool() -> void:
	_pool.resize(POOL_SIZE)
	_stop_at.resize(POOL_SIZE)
	for i in POOL_SIZE:
		var e := CPUParticles3D.new()
		e.name = "HitFxBurst%d" % i
		# 预分配最大用量（爆头 24 粒），实际每次命中再改小；amount 只重排内部数组，不建节点。
		e.amount = 24
		e.emitting = false
		e.visible = false
		e.local_coords = false
		e.one_shot = true
		e.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		e.mesh = _quads["dust"]
		e.color_ramp = _ramps["dust"]
		e.scale_amount_curve = _curves["dust"]
		add_child(e)
		_pool[i] = e
		_stop_at[i] = 0


func _build_flash_pool() -> void:
	_flash.resize(FLASH_POOL)
	_flash_until.resize(FLASH_POOL)
	var quad := _make_flash_quad()
	for i in FLASH_POOL:
		var m := MeshInstance3D.new()
		m.name = "HitFxFlash%d" % i
		m.mesh = quad
		m.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		m.visible = false
		add_child(m)
		_flash[i] = m
		_flash_until[i] = 0


## 爆头白闪：一张 0.5m 的纯白发光面片，billboard 朝向相机。和粒子不同，它是 MeshInstance3D，
## 只亮 0.06 秒就隐藏，靠 _process 的截止时间关掉（不建 Timer、不建 Tween）。
func _make_flash_quad() -> QuadMesh:
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_PIXEL
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	mat.billboard_keep_scale = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(1.0, 1.0, 1.0, 0.9)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 1.0, 1.0)
	mat.emission_energy_multiplier = 6.0

	var quad := QuadMesh.new()
	quad.size = Vector2(0.38, 0.38)
	quad.material = mat
	return quad


# ================================================================ 每帧收尾

## 只做两件便宜的事：到点的发射器关掉（不再占 draw call）、换场景时清掉残留。
## 64 + 4 次整数比较，比每次命中挂一个 Timer 干净得多。
func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()

	var scene := get_tree().current_scene
	if scene != null and scene.get_instance_id() != _scene_id:
		_scene_id = scene.get_instance_id()
		_stop_all()

	for i in POOL_SIZE:
		if _stop_at[i] != 0 and now >= _stop_at[i]:
			_stop_at[i] = 0
			_pool[i].emitting = false
			_pool[i].visible = false

	for i in FLASH_POOL:
		if _flash_until[i] != 0 and now >= _flash_until[i]:
			_flash_until[i] = 0
			_flash[i].visible = false


func _stop_all() -> void:
	for i in POOL_SIZE:
		_stop_at[i] = 0
		_pool[i].emitting = false
		_pool[i].visible = false
	for i in FLASH_POOL:
		_flash_until[i] = 0
		_flash[i].visible = false


# ================================================================ 命中特效

func _impact(kind: String, pos: Vector3, normal: Vector3) -> void:
	var n := normal
	if n.is_zero_approx():
		n = Vector3.UP
	else:
		n = n.normalized()

	match kind:
		"flesh":
			_blood(pos, n, 1.0)
			_play("flesh_hit", pos, -6.0, randf_range(0.92, 1.08))
		"armor":
			_sparks(pos, n, Color(1.0, 0.86, 0.45))
			_play("armor_hit", pos, -3.0, 1.05)
		"helmet":
			# 头盔比插板更"硬"：音高更高、更脆，火花更白。
			_sparks(pos, n, Color(1.0, 0.93, 0.64))
			_play("armor_hit", pos, -2.0, 1.32)
		"glass":
			_glass(pos, n)
			_play("glass_break", pos, -2.0, randf_range(0.96, 1.05))
		"wood":
			_wood(pos, n)
			_play("wood_hit", pos, -4.0, randf_range(0.92, 1.08))
		"metal":
			_sparks(pos, n, Color(1.0, 0.78, 0.35))
			_play("metal_hit", pos, -3.0, randf_range(0.94, 1.06))
		_:
			_concrete(pos, n)
			_play("concrete_hit", pos, -5.0, randf_range(0.93, 1.07))


## 血雾：8~12 粒暗红小面片，沿法线喷 0.2~0.35 米，0.4 秒淡出。
## mult 只给爆头用（双倍血雾）。
func _blood(pos: Vector3, dir: Vector3, mult: float) -> void:
	if _too_far(pos):
		return
	var count := int(round(float(randi_range(8, 12)) * mult))
	var tint := Color(0.55, 0.05, 0.04).lerp(Color(0.38, 0.02, 0.02), randf())
	_burst("flesh", pos, dir, count, 0.4,
			Vector2(1.3, 3.0), -3.5, 60.0,
			Vector2(0.35, 1.15), Vector2(1.4, 2.6), tint)


## 护甲/头盔/金属火花：4~6 颗黄白亮点，速度高、重力大，抛出去就往下掉。
func _sparks(pos: Vector3, dir: Vector3, color: Color) -> void:
	if _too_far(pos):
		return
	_burst("spark", pos, dir, randi_range(4, 6), 0.28,
			Vector2(3.2, 7.0), -9.0, 70.0,
			Vector2(0.5, 1.2), Vector2(0.0, 0.5), color)


## 玻璃碎屑：白色碎片往下掉得比火花快，还带点慢速飘散。
func _glass(pos: Vector3, dir: Vector3) -> void:
	if _too_far(pos):
		return
	_burst("glass", pos, dir, randi_range(8, 10), 0.55,
			Vector2(1.8, 4.5), -11.0, 75.0,
			Vector2(0.7, 1.5), Vector2(0.2, 0.8), Color(0.82, 0.92, 1.0))


## 木屑：棕色小片，比玻璃重、比粉尘快，落得干脆。
func _wood(pos: Vector3, dir: Vector3) -> void:
	if _too_far(pos):
		return
	_burst("wood", pos, dir, randi_range(4, 6), 0.45,
			Vector2(1.4, 3.6), -12.0, 60.0,
			Vector2(0.7, 1.4), Vector2(0.4, 1.2), Color(0.45, 0.30, 0.15))


## 混凝土粉尘：灰色，速度低、阻尼大，像被子弹从墙上"吹"下来的一小团灰。
## 弹孔本体仍由 bullet_hole() 贴 Decal，这里只负责灰。
func _concrete(pos: Vector3, dir: Vector3) -> void:
	if _too_far(pos):
		return
	_burst("dust", pos, dir, randi_range(6, 8), 0.45,
			Vector2(0.6, 1.8), -2.0, 70.0,
			Vector2(0.55, 1.25), Vector2(2.0, 3.0), Color(0.72, 0.70, 0.65))


func _headshot(pos: Vector3) -> void:
	# 白闪不跟着粒子的距离限制：爆头本来就是画面里最亮的一下，60 米外也该看得见。
	_flash_burst(pos)
	# 血雾加倍：方向取"从命中点指向相机"，血朝开枪的人喷过来，最容易被看到。
	var dir := Vector3.UP
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		var to_cam := cam.global_position - pos
		if to_cam.length_squared() > 0.0001:
			dir = to_cam.normalized()
	_blood(pos, dir, 2.0)
	_play("flesh_hit", pos, -2.0, randf_range(0.86, 1.0))


## 取一个发射器并按参数播一次。所有参数都是"改属性"，不建节点。
func _burst(kind: String, pos: Vector3, dir: Vector3, amount: int, life: float,
		speed: Vector2, gravity: float, spread: float, scale: Vector2,
		damping: Vector2, color: Color) -> void:
	var i := _cursor_fx
	_cursor_fx = (_cursor_fx + 1) % POOL_SIZE
	var e := _pool[i]

	e.amount = maxi(amount, 1)
	e.lifetime = life
	e.one_shot = true
	e.explosiveness = 1.0
	e.direction = dir
	e.spread = spread
	e.initial_velocity_min = speed.x
	e.initial_velocity_max = speed.y
	e.gravity = Vector3(0.0, gravity, 0.0)
	e.damping_min = damping.x
	e.damping_max = damping.y
	e.angle_min = 0.0
	e.angle_max = 360.0
	e.scale_amount_min = scale.x
	e.scale_amount_max = scale.y
	e.color = color
	e.mesh = _quads[kind]
	e.color_ramp = _ramps[kind]
	e.scale_amount_curve = _curves[kind]
	# 沿法线外移 3cm：命中点就在表面上，方片有一半会陷进墙里，少一半亮度。
	e.global_position = pos + dir * 0.03

	e.visible = true
	e.emitting = true
	e.restart()
	_stop_at[i] = Time.get_ticks_msec() + int(life * 1000.0) + TAIL_MS


func _flash_burst(pos: Vector3) -> void:
	var i := _cursor_flash
	_cursor_flash = (_cursor_flash + 1) % FLASH_POOL
	var quad := _flash[i]
	# 稍微往相机方向挪 6cm：贴在敌人头骨上会和头皮 z-fighting，被切掉一块。
	var at := pos
	var cam := get_viewport().get_camera_3d()
	if cam != null:
		var to_cam := cam.global_position - pos
		if to_cam.length_squared() > 0.0001:
			at = pos + to_cam.normalized() * 0.06
	quad.global_position = at
	quad.scale = Vector3.ONE * randf_range(0.85, 1.2)
	quad.visible = true
	_flash_until[i] = Time.get_ticks_msec() + FLASH_MS


func _too_far(pos: Vector3) -> bool:
	var cam := get_viewport().get_camera_3d()
	return cam != null and cam.global_position.distance_to(pos) > FX_DISTANCE


func _play(name: String, pos: Vector3, volume_db: float, pitch: float) -> void:
	Sfx.play_at(name, pos, volume_db, pitch)


# ================================================================ 弹孔

## 在命中点贴一个弹孔。world_pos / normal 直接来自 intersect_ray 的结果。
## kind 是表面材质（concrete/wood/metal/glass），缺省按混凝土，兼容旧调用方。
func bullet_hole(world_pos: Vector3, normal: Vector3, kind := "concrete") -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return

	var n := normal.normalized()
	if n.is_zero_approx():
		n = Vector3.UP

	var hole_kind := kind if HOLE_SIZES.has(kind) else "concrete"
	var decal: Decal = _take_decal(scene)
	if decal == null:
		return

	# Decal 沿本地 -Z 轴投射，所以本地 -Z 要指向 normal 的反方向（扎进被击中的表面）。
	# 法线接近竖直（地面/天花板）时，UP 不能用作构造参考轴，换一个水平轴。
	var up: Vector3 = Vector3.UP if absf(n.dot(Vector3.UP)) < 0.95 else Vector3.RIGHT
	var basis := Basis.looking_at(-n, up)
	# 绕本地 Z（也就是 ±normal）随机自转，只改变贴图花纹方向，不改变投射方向。
	basis = basis.rotated(basis.z, randf() * TAU)

	# 尺寸随机 ±15%，避免一眼看出同一张贴图重复。
	var s := randf_range(0.85, 1.15)
	decal.texture_albedo = _get_texture(hole_kind)
	decal.size = HOLE_SIZES[hole_kind] * s
	# 沿法线外移 0.01，避免和墙面 z-fighting。
	decal.global_transform = Transform3D(basis, world_pos + n * 0.01)

	_spawn_surface_debris(hole_kind, world_pos, n)


## 取一个可用的 Decal：未满 180 个就新建，满了就环形复用最老的。
func _take_decal(scene: Node) -> Decal:
	var decal: Decal = null
	if _holes.size() < MAX_HOLES:
		decal = _create_decal()
		_holes.append(decal)
	else:
		var slot := _cursor
		_cursor = (_cursor + 1) % MAX_HOLES
		decal = _holes[slot]
		# 关卡重载时旧 Decal 会随场景一起释放，槽位里可能是失效引用，重建一个补上。
		if not is_instance_valid(decal):
			decal = _create_decal()
			_holes[slot] = decal

	# 首次创建时挂到当前场景下，这样换关/重开时弹孔会被一起清掉。
	if decal.get_parent() == null:
		scene.add_child(decal)
	elif decal.get_parent() != scene:
		decal.reparent(scene)

	return decal


func _create_decal() -> Decal:
	var decal := Decal.new()
	decal.size = Vector3(0.22, 0.22, 0.35)  # z 是投射深度；具体材质尺寸由 bullet_hole 覆盖
	decal.albedo_mix = 1.0
	decal.distance_fade_enabled = true
	decal.distance_fade_begin = 25.0
	decal.distance_fade_length = 15.0
	decal.normal_fade = 0.3
	decal.upper_fade = 1.0
	decal.lower_fade = 0.0
	return decal


## 弹孔贴图缓存（按材质各一张），整个运行期每种只生成一次。
func _get_texture(kind: String) -> ImageTexture:
	if not _textures.has(kind):
		_textures[kind] = _build_texture(kind)
	return _textures[kind]


## 按材质生成 128x128 弹孔贴图。
## alpha 直接写进 Image，Decal 用 albedo 的 alpha 决定叠加透明度。
func _build_texture(kind: String) -> ImageTexture:
	match kind:
		"wood":
			return _build_wood_texture()
		"metal":
			return _build_metal_texture()
		"glass":
			return _build_glass_texture()
	return _build_concrete_texture()


## 混凝土：深色圆孔 + 浅灰外圈 + 放射状裂纹。
func _build_concrete_texture() -> ImageTexture:
	var img := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))

	var center := Vector2(TEX_SIZE * 0.5, TEX_SIZE * 0.5)
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var d := center.distance_to(Vector2(x + 0.5, y + 0.5))
			if d < CORE_RADIUS:
				# 中心弹孔：半径 12 内 alpha 0.95，12-14 之间 2px 羽化到 0。
				var core_a := 0.95
				if d > CORE_SOLID:
					core_a = lerpf(0.95, 0.0, (d - CORE_SOLID) / (CORE_RADIUS - CORE_SOLID))
				img.set_pixel(x, y, Color(0.04, 0.04, 0.04, core_a))
			elif d < RING_RADIUS:
				# 外圈浅灰环：14-30px，alpha 从 0.5 线性衰减到 0。
				var ring_a := lerpf(0.5, 0.0, (d - CORE_RADIUS) / (RING_RADIUS - CORE_RADIUS))
				img.set_pixel(x, y, Color(0.25, 0.25, 0.25, ring_a))

	# 6-9 条随机折线裂纹。固定种子，保证每次启动的弹孔长得一致。
	var rng := RandomNumberGenerator.new()
	rng.seed = 20251115
	var crack_color := Color(0.09, 0.09, 0.09, 0.35)
	var crack_count := rng.randi_range(6, 9)
	for i in crack_count:
		var angle := TAU * float(i) / float(crack_count) + rng.randf_range(-0.35, 0.35)
		var dir := Vector2(cos(angle), sin(angle))
		var p := center + dir * rng.randf_range(3.0, 7.0)
		var length := rng.randf_range(20.0, 50.0)
		var travelled := 0.0
		while travelled < length:
			var step := rng.randf_range(5.0, 9.0)
			travelled += step
			# 每段都轻微拐弯，形成折线而不是直线。
			dir = dir.rotated(rng.randf_range(-0.3, 0.3))
			var next := p + dir * step
			_plot_line(img, p, next, crack_color)
			p = next

	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## 木头：深色孔 + 棕色毛边 + 沿木纹放射的劈裂木刺（长短不一、粗细分层）。
func _build_wood_texture() -> ImageTexture:
	var img := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var center := Vector2(TEX_SIZE * 0.5, TEX_SIZE * 0.5)
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var d := center.distance_to(Vector2(x + 0.5, y + 0.5))
			if d < 11.0:
				var core_a := 0.95
				if d > 8.0:
					core_a = lerpf(0.95, 0.0, (d - 8.0) / 3.0)
				img.set_pixel(x, y, Color(0.07, 0.045, 0.02, core_a))
			elif d < 34.0:
				# 一圈被崩开的浅棕木纤维底色。
				var ring_a := lerpf(0.55, 0.0, (d - 11.0) / 23.0)
				img.set_pixel(x, y, Color(0.50, 0.34, 0.17, ring_a))
	var rng := RandomNumberGenerator.new()
	rng.seed = 20251116
	# 12~16 根劈裂木刺：深色底刺 + 浅色高光，长短错开。
	for i in rng.randi_range(12, 16):
		var angle := TAU * float(i) / 14.0 + rng.randf_range(-0.25, 0.25)
		var dir := Vector2(cos(angle), sin(angle))
		var start := center + dir * rng.randf_range(3.0, 7.0)
		var length := rng.randf_range(16.0, 44.0)
		var end := start + dir.rotated(rng.randf_range(-0.18, 0.18)) * length
		_plot_line(img, start, end, Color(0.20, 0.12, 0.06, rng.randf_range(0.55, 0.85)))
		var highlight := start.lerp(end, rng.randf_range(0.35, 0.55)) + Vector2(-dir.y, dir.x) * rng.randf_range(1.0, 2.5)
		_plot_line(img, highlight, end.lerp(highlight, 0.15), Color(0.74, 0.58, 0.34, rng.randf_range(0.45, 0.7)))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## 金属：利落的小穿孔 + 亮银色翻边（受挤压外翻的弹片环）+ 几道短划痕。
func _build_metal_texture() -> ImageTexture:
	var img := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var center := Vector2(TEX_SIZE * 0.5, TEX_SIZE * 0.5)
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var d := center.distance_to(Vector2(x + 0.5, y + 0.5))
			if d < 8.0:
				var core_a := 0.97
				if d > 6.0:
					core_a = lerpf(0.97, 0.0, (d - 6.0) / 2.0)
				img.set_pixel(x, y, Color(0.03, 0.03, 0.035, core_a))
			elif d < 13.0:
				# 翻边：内圈亮银、外缘渐隐回金属底色。
				var lip_a := lerpf(0.9, 0.15, (d - 8.0) / 5.0)
				img.set_pixel(x, y, Color(0.86, 0.88, 0.91, lip_a))
			elif d < 22.0:
				var scorch := lerpf(0.35, 0.0, (d - 13.0) / 9.0)
				img.set_pixel(x, y, Color(0.10, 0.10, 0.11, scorch))
	var rng := RandomNumberGenerator.new()
	rng.seed = 20251117
	for i in rng.randi_range(3, 5):
		var angle := rng.randf_range(0.0, TAU)
		var dir := Vector2(cos(angle), sin(angle))
		var start := center + dir * rng.randf_range(12.0, 20.0)
		var end := start + dir.rotated(rng.randf_range(-0.4, 0.4)) * rng.randf_range(10.0, 24.0)
		_plot_line(img, start, end, Color(0.80, 0.84, 0.88, rng.randf_range(0.35, 0.6)))
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## 玻璃：小穿孔 + 从中心放射的长裂纹与少量同心碎纹，冷白色。
func _build_glass_texture() -> ImageTexture:
	var img := Image.create_empty(TEX_SIZE, TEX_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var center := Vector2(TEX_SIZE * 0.5, TEX_SIZE * 0.5)
	for y in TEX_SIZE:
		for x in TEX_SIZE:
			var d := center.distance_to(Vector2(x + 0.5, y + 0.5))
			if d < 5.0:
				var core_a := lerpf(0.85, 0.0, d / 5.0)
				img.set_pixel(x, y, Color(0.06, 0.08, 0.10, core_a))
			elif d < 10.0:
				img.set_pixel(x, y, Color(0.88, 0.95, 1.0, lerpf(0.65, 0.0, (d - 5.0) / 5.0)))
	var rng := RandomNumberGenerator.new()
	rng.seed = 20251118
	var cracks := rng.randi_range(9, 12)
	for i in cracks:
		var angle := TAU * float(i) / float(cracks) + rng.randf_range(-0.22, 0.22)
		var dir := Vector2(cos(angle), sin(angle))
		var p := center + dir * 4.0
		var length := rng.randf_range(24.0, 58.0)
		var travelled := 0.0
		while travelled < length:
			var step := rng.randf_range(6.0, 11.0)
			travelled += step
			dir = dir.rotated(rng.randf_range(-0.4, 0.4))
			var next := p + dir * step
			_plot_line(img, p, next, Color(0.90, 0.96, 1.0, rng.randf_range(0.5, 0.82)))
			p = next
	# 两圈很淡的同心碎纹，像玻璃被顶起的一圈环裂。
	for ring_r: float in [16.0, 27.0]:
		var prev: Vector2 = center + Vector2(ring_r, 0.0)
		for k in range(1, 25):
			var a := TAU * float(k) / 24.0
			var cur: Vector2 = center + Vector2(cos(a), sin(a)) * ring_r * rng.randf_range(0.94, 1.06)
			_plot_line(img, prev, cur, Color(0.85, 0.93, 1.0, rng.randf_range(0.18, 0.32)))
			prev = cur
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## 1px 宽的直线（逐像素取整插值）。裂纹只压暗 RGB，alpha 取两者较大值，
## 这样裂纹画在浅灰环上时不会被环的 alpha 盖掉，也不会在环上留下透明的缝。
func _plot_line(img: Image, from: Vector2, to: Vector2, col: Color) -> void:
	var steps := maxi(int(ceil(from.distance_to(to))), 1)
	for i in range(steps + 1):
		var p := from.lerp(to, float(i) / float(steps))
		var ix := int(roundf(p.x))
		var iy := int(roundf(p.y))
		if ix < 0 or iy < 0 or ix >= img.get_width() or iy >= img.get_height():
			continue
		var old := img.get_pixel(ix, iy)
		img.set_pixel(ix, iy, Color(col.r, col.g, col.b, maxf(old.a, col.a)))


## 弹孔附带碎屑：按材质选灰/木屑/火花/玻璃渣。复用池化发射器，不新建节点。
func _spawn_surface_debris(kind: String, pos: Vector3, normal: Vector3) -> void:
	match kind:
		"wood":
			_wood(pos, normal)
		"metal":
			_sparks(pos, normal, Color(1.0, 0.78, 0.35))
		"glass":
			_glass(pos, normal)
		_:
			_spawn_dust(pos, normal)


## 弹孔灰尘：6~8 粒灰粉沿法线喷出，0.45 秒消散。改成复用同一套池化发射器，
## 不再每次命中 new 一个 GPUParticles3D 再把定时器挂到它身上。
func _spawn_dust(pos: Vector3, normal: Vector3) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_to(pos) > DUST_DISTANCE:
		return
	_concrete(pos, normal)
