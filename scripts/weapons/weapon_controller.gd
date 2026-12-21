class_name WeaponController
extends Node3D

## 武器控制器：模型、弹药、开火、换弹、ADS、切枪。
## 挂在相机下，position 就是 viewmodel 相对相机的偏移。

## 真实后坐力模型：按弹头动量与枪重反算抬枪角，见 recoil_model.gd。
const RecoilModel := preload("res://scripts/weapons/recoil_model.gd")
## 子弹距离伤害衰减：口径决定射程曲线、弹种再微调，见 ballistics.gd。
const Ballistics := preload("res://scripts/weapons/ballistics.gd")

const DRAW_TIME := 0.35
# 与 HUD 共用同一个开镜阈值：遮罩圆和 3D 目镜必须同时出现，否则会看到遮罩先亮、镜片后到的错位。
const SCOPE_BLEND := 0.6
## 倍镜开镜时 ADS 视野的收缩系数：0.667 ≈ 主视角拉近 1.5 倍。
## 镜片在屏幕上只有一百多像素，单靠镜片内渲染撑不起倍镜感，主视角要跟着收。
## 倍镜 ADS 的主视角拉近量：1.0 = 不拉近，越小拉得越狠。
## 拉太狠会把枪身推出画面，玩家看不到自己的枪，所以只收一档。
const ADS_SCOPE_PULL := 0.85
## 1 倍瞄具（热像棱镜）开镜时固定用的举镜视野基准，等于步枪档，不吃武器自身的 ads_fov。
const ADS_FLAT_FOV := 50.0
## 倍镜开镜时枪模朝相机推近的距离（米）：让目镜镜片占屏一半左右，镜内画面才有放大感。
## 镜筒越长（高倍镜）同样推近量会让镜片占屏更大，所以按倍率分档收一点，别把镜片顶出屏幕。
const SCOPE_APERTURE := 0.96
const SCOPE_PULL_IN := 0.12
const SCOPE_PULL_IN_MID := 0.12
const SCOPE_PULL_IN_FAR := 0.10
## 举镜聚焦放大：抵肩贴腮时人眼会对焦，画面轻微收紧，不是光学放大。
## 机瞄/红点这类无放大瞄具取 1.12 倍；装了任何放大瞄具的一律 2 倍，压枪时看得更清。
const ADS_FOCUS_MAG := 1.12
const ADS_SCOPED_MAG := 2.0
## 热像棱镜每击发一发的镜内白屏时长（秒）。热像仪被枪口焰/后坐冲击冲白，
## 只是镜片里的画面过曝，玩家自己的视野不动。
const SCOPE_THERMAL_FLASH_TIME := 0.7
## 热像棱镜的镜内刷新率。真热像仪只有十几帧，降帧既像真机也省 GPU：
## 画中画的分辨率提高后，逐帧重渲染 1152² 的成本不低。
const SCOPE_THERMAL_FPS := 8.0
# 弹簧后推参数：刚度决定回弹速度，阻尼决定枪身晃几下停住。
const RECOIL_SPRING := 220.0
const RECOIL_DAMP := 18.0

# ---- 连发后坐累积 ----
# 前 5 发用基础后坐，之后每发额外 +15%，最多 +75%。
# 加上限是因为 M249 有 100 发弹链，无上限累积会把准星顶到天花板再也压不下来。
const BURST_FREE_SHOTS := 5
const BURST_STEP := 0.15
const BURST_MAX := 0.75
# 停火 0.4 秒后开始归零，和"松手后枪口慢慢回正"的节奏一致。
const BURST_RESET_TIME := 0.4

# 瞄具换装检测间隔。重建模型要新建几十个网格，逐帧检查纯属浪费；
# 0.4 秒对人手在背包里换镜的速度足够跟手。
const OPTIC_CHECK_INTERVAL := 0.4

# ================================================================ P0 第一人称动画
# 下面全部是视觉偏移：不参与伤害、射速、后坐、换弹时长、弹道原点的任何计算。
# 换弹三段的秒数按 2.0 秒标准换弹标定，实际时长 = 秒数 × (真实换弹时长 / 2.0)。
# 三段加起来只占换弹总时长的 0.925，换弹总时长始终由 _reload_duration() 决定，
# 绝不会被动画反过来缩短。
const RELOAD_REF_TIME := 2.0
const RELOAD_MAG_DROP_TIME := 0.25      # 旧弹匣下落并淡出
const RELOAD_MAG_INSERT_TIME := 0.30    # 新弹匣从下方插入
const RELOAD_MAG_BOLT_TIME := 0.15      # 拉栓 / 拍弹匣
const RELOAD_MAG_DROP_START := 0.15     # 进度空间里的起点，与手部时间线对齐
const RELOAD_MAG_INSERT_START := 0.55
const RELOAD_MAG_BOLT_START := 0.85
const RELOAD_MAG_DROP := 0.15           # 旧匣下落距离（米，刚好掉出画面下沿）
const RELOAD_MAG_INSERT := 0.03         # 新匣从井口下方 3cm 被顶上来
const RELOAD_MAG_SLAP := 0.003          # 拍匣底：顶起 3mm 再落位

# 开火枪机后坐：模型局部 +Z（枪身后方）后移 1.5cm，0.06 秒回弹。
const BOLT_KICK := 0.015
const BOLT_RECOVER := 0.06

## 爆头：命中点的部位判定落在"head"就乘 2.5。AK 两发、手枪三发带走，
## 但仍要求你打中，而不是随便扫。
const HEADSHOT_MULT := 2.5

## 弹道下坠：子弹是真实抛物线，不再是一条从准星直达命中点的直线。
## 初速取口径表里公开的枪口实测值（RecoilModel.CARTRIDGES），重力按 9.81。
## 300 米外 5.56 落到准星下方约 0.3 米，700 米外 7.62 要压 ~3 米——精确射手
## 和狙击手必须自己抬枪/压枪（或者打提前量），这就是"下坠"存在的意义。
const BULLET_GRAVITY := 9.81
## 每段积分的时长（秒）。0.02 秒足够让弧线贴合真实弹道，又不至于每发几十次射线。
const BULLET_STEP := 0.02
const BULLET_MAX_STEPS := 96
## 口径表里查不到时的兜底初速（米/秒），约等于 5.56 步枪。
const BULLET_DEFAULT_SPEED := 760.0

# 枪口烟池：预建 6 个 CPUParticles3D 循环复用，绝不每发 new。
const SMOKE_POOL_SIZE := 6
const SMOKE_LIFETIME := 0.3

# 切枪：旧枪下沉 + 前倾后消失，和新枪升起同时进行（"收-出"两段）。
const RETREAT_TIME := 0.18
const RETREAT_DROP := 0.30
const RETREAT_PITCH := 30.0

# 移动摆动：走 上下 0.6cm / 左右 0.4cm，频率随移速；蹲下 ×0.5；侧身倾 3°。
const BOB_WALK_Y := 0.006
const BOB_WALK_X := 0.004
const BOB_RUN_SCALE := 1.0
const BOB_CROUCH_SCALE := 0.5
const BOB_FREQ_MIN := 8.0
const BOB_FREQ_MAX := 14.0
const LEAN_TILT_DEG := 3.0

# 冲刺姿态：复用"贴墙举枪"那套动作——枪口向上翻、枪身贴着胸口抬高、只往回带一点，
# 不再把枪往下压。角度取贴墙（38°~52°）的一半左右，跑起来是"斜举着枪"而不是朝地。
const SPRINT_LIFT_DEG := 20.0
const SPRINT_ROLL_DEG := 4.0
const SPRINT_RAISE := 0.05
const SPRINT_PULL := 0.05
# 冲刺时禁止开火：判据是玩家的冲刺意图（Player.is_sprinting），不是速度。
# 曾经的写法是「水平速度 > 5 m/s」，但走路速度就是 6.0——正常走路也越过阈值，
# 于是走路就收枪、打不出子弹。负重/侧身/低体力/肾上腺素都会改速度，
# 拿速度反推意图永远会漏一档，所以阈值这类常量直接删掉，只留一个判据。

# ---- 抛壳 ----
# 场上同时存在的弹壳上限。每个壳都是完整刚体（刚体 + 碰撞形状 + 网格），
# M249 750rpm 每秒抛 12.5 个，24 个上限约 2 秒一轮换，
# 再往上加只是白烧物理开销，玩家也根本分不清哪颗壳是哪一发。
const MAX_SHELLS := 24
# 1.5 秒足够弹壳落地并停稳；留着只是占物理空间。
const SHELL_LIFETIME := 1.5

# ---- 射击特效池 ----
# 曳光和血雾原来每发都 new 一整套节点 + 网格 + 材质（+ 定时器），连发时帧时间跟着抖。
# 改成预建固定数量、环形复用：开局一次性建好，命中/击发只改坐标和属性，用完隐藏不 queue_free。
# 曳光单发最长存活 0.16 秒、血雾 lifetime 0.55 秒，容量按最密集的连发留足余量。
const TRACER_POOL_SIZE := 16
const BLOOD_POOL_SIZE := 24
# 静态数组：弹壳挂在场景根下，不属于任何一把枪，换枪/重建模型都不该清空它。
static var _shells: Array[RigidBody3D] = []

signal weapon_changed(def: WeaponDef)
signal fired
signal ammo_changed

var player: Player
var camera: Camera3D

# 运行时实际使用的定义：每把枪一份副本，optic 已被配件槽覆盖。
var defs: Array[WeaponDef] = []
# 出厂定义（带原始 optic）。换镜只改 defs 的副本，卸载配件时能退回原厂瞄具。
var _base_defs: Array[WeaponDef] = []
var models: Array[Node3D] = []
## 每把枪当前配件组合的签名；变了就重建模型（握把/枪口/弹匣/枪托现在都体现在模型上）。
var _attachment_sigs: Array[String] = []
var _attachment_poll := 0.0
var index := 0
var def: WeaponDef

var ammo := 0
var reserve := 0
var reloading := false

# 射击模式：自动武器可在连发/单发之间切换；半自动、栓动、泵动固定单发。
var fire_mode := "auto"
var _fire_modes_per_weapon: Array[String] = []

# ---- 弹匣 ----
# 每把枪一组真实弹匣，每个弹匣记录自己的容量与剩余发数；换弹是整匣替换，
# 旧匣带着剩余子弹退回背包，不会像旧版那样直接丢掉半匣弹。
var mags: Array = []
var loaded_mag_index := 0
var _mags_per_weapon: Array = []
var _loaded_mag_per_weapon: Array[int] = []
var _next_mag_uid := 1

var _ammo_per_weapon: Array[int] = []
var _reserve_per_weapon: Array[int] = []
var _fire_timer := 0.0
var _reload_timer := 0.0
var _ads := false
var _ads_blend := 0.0
var _recoil := 0.0
var _base_fov := 80.0
## 变倍镜当前的倍率。定倍镜不用它（每次走 Optics.zoom_of），换镜时按新镜重置。
var zoom_level := 0.0
## 组合瞄具（翻转 / 叠装）当前档位：0 = 1 倍那套，1 = 放大镜那套。
var mode_index := 0
var _drawing := false
var _draw_timer := 0.0

# ---- 连发后坐累积状态 ----
var _burst_shots := 0        # 当前这一串连续射击打了几发
var _burst_idle := 0.0       # 距上一发的秒数，到 BURST_RESET_TIME 就归零
var _recoil_streak := 0.0    # 额外后坐倍率（0.15 = +15%）
var _optic_check_timer := 0.0

# ---- 背包弹夹装填 ----
# 从背包散装弹往弹夹里压弹。状态放在武器控制器而不是背包界面：
# 关掉背包后进度条仍要继续走，只有中弹/弹夹被丢出/死亡才会中断
# （切枪只换手里的枪，弹夹仍在背包里继续压弹）。
var _mag_fill_active := false
var _mag_fill_uid := -1
var _mag_fill_total := 1.0
var _mag_fill_elapsed := 0.0
var _mag_fill_start_serial := 0.0
var _mag_fill_message := ""
var _mag_fill_message_timer := 0.0

# ---- 局内换镜 ----
# 从背包里取备用瞄具装到当前枪上：耗时、中弹中断、期间只能小步移动。
var _optic_swap_active := false
var _optic_swap_target := ""
var _optic_swap_weapon := ""
var _optic_swap_total := 2.2
var _optic_swap_elapsed := 0.0
var _optic_swap_start_serial := 0.0
var _optic_swap_message := ""
var _optic_swap_message_timer := 0.0
const OPTIC_SWAP_BASE_TIME := 1.8
const OPTIC_SWAP_ZOOM_TIME := 0.35

# ---- CS 式持枪动画状态 ----
var _sway := Vector2.ZERO            # 当前枪身滞后偏移（米）
var _sway_target := Vector2.ZERO
var _prev_cam_yaw := 0.0             # 上一帧相机 yaw/pitch，用来算转动速度
var _prev_cam_pitch := 0.0
var _sprint_blend := 0.0             # 冲刺姿态混合 0..1
var _recoil_kick := 0.0              # 弹簧后推位移（米）
var _recoil_vel := 0.0               # 弹簧后推速度（米/秒）

# ---- P0 动画状态 ----
var _bolt_timer := 0.0               # 枪机后坐剩余时间，0 = 已回位
var _bob_phase := 0.0                # 走/跑摆动相位（自己累加，变速时不断档）
## 弹匣透明兜底的检查间隔：换弹被切枪/死亡打断时，Tween 的恢复回调不会跑，
## 弹匣会整局留在透明通道（逆光下天空从匣壁透出来）。每 0.5 秒核对一次。
var _alpha_guard := 0.0
var _smoke_pool: Array[CPUParticles3D] = []
var _smoke_cursor := 0
# 曳光池：共享 CapsuleMesh，普通/专用曳光弹各一份共享材质，逐发只换 material_override。
var _tracer_pool: Array[MeshInstance3D] = []
var _tracer_tweens: Array = []
var _tracer_cursor := 0
var _tracer_mat_normal: StandardMaterial3D
var _tracer_mat_special: StandardMaterial3D
# 血雾池：共享 SphereMesh + 绘制材质；direction 逐发不同，所以每个槽各持有一份
# ParticleProcessMaterial（建池时一次性创建，之后只写 direction，不再 new）。
var _blood_pool: Array[GPUParticles3D] = []
var _blood_cursor := 0
var _reload_tween: Tween = null      # 换弹三段 Tween（弹匣）
var _reload_mag: MeshInstance3D = null
var _reload_mag_base_y := 0.0
var _retreat_tween: Tween = null     # 切枪"收"段 Tween（旧枪下沉）
var _retreat_index := -1
var _retreat_pos := Vector3.ZERO
var _retreat_rot := Vector3.ZERO

# ---- 倍镜画中画 ----
var _scope_viewport: SubViewport
var _scope_camera: Camera3D
var _scope_lens: MeshInstance3D
var _scope_material: ShaderMaterial
var _scope_hidden := false
# 热像镜片白屏余量：击发时置 1，SCOPE_THERMAL_FLASH_TIME 内线性褪回 0。
var _scope_flash := 0.0
# 热像镜片的降帧计时：累计到 1/SCOPE_THERMAL_FPS 才让 SubViewport 再渲一帧。
var _scope_thermal_tick := 0.0

var hand: Node3D
var hand_mag: Node3D

# ---- 手电/激光 ----
# 每把枪单独记住 L 循环档位：0 关、1 手电、2 激光、3 全开。
var _light_modes_per_weapon: Array[int] = []
var _light_mode := 0
var _light_rig: Node3D
var _light_spot: SpotLight3D
var _laser_beam: MeshInstance3D
var _laser_mat: StandardMaterial3D
## 可见激光只留落点：线会把玩家自己的位置卖给对手，圆点只暴露"瞄哪儿"。
## 挂在 top_level 下，位置直接写世界坐标，不跟枪模一起晃。
var _laser_dot: MeshInstance3D
var _laser_dot_mat: StandardMaterial3D
const LASER_RANGE := 220.0
var _light_built := false
# 贴墙收枪：按当前枪型+枪管长度探测，收起来任何一点都禁止开火。
var _wall_penetration := 0.0
var _wall_blocked := false


## 旧入口：不传武器清单时带默认三把（M4A1 / MP5A3 / M9）。
## 玩家实际装备由部署台选好后再走 setup_with()。
func setup(player_ref: Player, camera_ref: Camera3D) -> void:
	setup_with(player_ref, camera_ref, WeaponDefs.default_loadout())


## 按武器 id 清单加载。重复调用会先卸掉旧模型和弹药状态，
## 因为部署台允许在已经建好默认武器之后再覆盖一次。
func setup_with(player_ref: Player, camera_ref: Camera3D, weapon_ids: Array[String]) -> void:
	player = player_ref
	camera = camera_ref
	# 腰射基准视野跟随设置：_base_fov 每帧被写回相机，改这里就是改手感。
	_base_fov = GameState.fov_setting
	_reset_weapons()

	for weapon_id: String in weapon_ids:
		var d: WeaponDef = WeaponDefs.by_id(weapon_id)
		if d == null:
			continue
		_base_defs.append(d)

	# id 全无效时退回完整名单，宁可多带几把，也不能让玩家手里没枪。
	if _base_defs.is_empty():
		_base_defs = WeaponDefs.all()

	# 每把枪做一份副本再套配件瞄具：_base_defs 保留出厂 optic，
	# 卸下瞄具配件后就能退回原厂状态；defs 是游戏里真正生效的那一份。
	for i in _base_defs.size():
		var resolved := _base_defs[i].duplicate() as WeaponDef
		_apply_optic(resolved, _resolve_optic(_base_defs[i].id, _base_defs[i].optic))
		defs.append(resolved)

	_attachment_sigs.clear()
	for i in defs.size():
		var model := WeaponModel.build(defs[i], false, _attachments_for(defs[i].id))
		_attachment_sigs.append(_attachment_signature(defs[i].id))
		model.visible = false
		add_child(model)
		models.append(model)
		_ammo_per_weapon.append(defs[i].mag_size)
		_reserve_per_weapon.append(_reserve_for_slot(i, defs[i]))
		_mags_per_weapon.append(_build_mags_for_slot(i, defs[i]))
		_loaded_mag_per_weapon.append(0)
		_fire_modes_per_weapon.append("auto" if defs[i].automatic else "single")
		_light_modes_per_weapon.append(0)

	def = defs[0]
	fire_mode = _fire_modes_per_weapon[0]
	mags = _mags_per_weapon[0]
	loaded_mag_index = 0
	if def.shell_reload:
		ammo = _ammo_per_weapon[0]
		reserve = _reserve_per_weapon[0]
	else:
		ammo = int(mags[0]["rounds"])
		reserve = _spare_rounds()
	models[0].visible = true
	position = def.hip_pos
	rotation = Vector3.ZERO
	_build_hand()
	_build_light_rig()
	_apply_light_mode()
	# 开局把曳光/血雾池建好，之后击发命中只复用，不再分配节点。
	_build_tracer_pool()
	_build_blood_pool()

	# 模型已经进树，SubViewport 的 ViewportTexture 这时才能解析，统一在这里绑定。
	_bind_scope_nodes()
	_prev_cam_yaw = camera.global_rotation.y if camera != null else 0.0
	_prev_cam_pitch = camera.global_rotation.x if camera != null else 0.0


# ================================================================ 手电 / 激光

## 携带物对人机功效的倍率（1.0 = 没被拖累）。
## 重胸挂、盾牌、断线钳、地雷这些会通过 Loadout.ergo_penalty() 往下扣，
## 举镜速度和掏枪时长都乘这个值，而不是只看枪本身的 ergonomics。
func _carry_ergo_mult() -> float:
	if GameState == null or GameState.player_loadout == null:
		return 1.0
	return GameState.player_loadout.ergo_mult()


func _light_id() -> String:
	return GameState.get_attachment(def.id, "light")


## 激光已经并进“配件”槽：light 槽里装 laser_* 时才算激光。
func _laser_id() -> String:
	var lid := _light_id()
	if lid.begins_with("laser_"):
		return lid
	return ""


## 手电槽里是否真的带灯（只认 light_*，避免把 laser_red 误判成手电）。
## 枪口噪声倍率：消音器把 AI 听觉发现距离压下来（1.0 表示无消音）。
func noise_multiplier() -> float:
	return clampf(_attachment_mult("noise_mult"), 0.2, 1.0)


## 这两个枪口才算"真消音"：枪口焰 0、且改变了声音频谱。
## 消焰器/制退器只是不闪光，枪声仍是普通枪声，不能一起闷掉。
const SUPPRESSOR_MUZZLES := ["suppressor", "muzzle_supp_heavy"]


func is_suppressed() -> bool:
	return SUPPRESSOR_MUZZLES.has(GameState.get_attachment(def.id, "muzzle"))


## 枪口焰倍率：重消音器几乎看不到焰光，夜间被"点亮"的距离也随之缩短。
func flash_multiplier() -> float:
	return clampf(_attachment_mult("flash_mult"), 0.0, 1.0)


func has_light() -> bool:
	var lid := _light_id()
	return lid.begins_with("light_") and lid != "light_none"


## 激光来源：配件槽里的单独激光，或带激光的手电组合件。
func has_laser() -> bool:
	if _laser_id() != "":
		return true
	var light := _light_id()
	return light == "light_combo" or light == "light_ir_combo"


func _light_is_ir() -> bool:
	var light := _light_id()
	return light == "light_ir" or light == "light_ir_combo"


func _laser_is_ir() -> bool:
	if _laser_id() == "laser_ir":
		return true
	return _light_id() == "light_ir_combo"


## 敌人用：可见手电是否开着。IR 灯不算，除非对方戴夜视仪。
func is_light_on() -> bool:
	if not (_light_mode == 1 or _light_mode == 3):
		return false
	return has_light() and not _light_is_ir()


func is_ir_light_on() -> bool:
	if not (_light_mode == 1 or _light_mode == 3):
		return false
	return has_light() and _light_is_ir()


## L 循环：手电 → 激光 → 全开 → 全关；只有一种时就是开/关。
func toggle_light() -> void:
	if def == null:
		return
	var can_light := has_light()
	var can_laser := has_laser()
	if not can_light and not can_laser:
		return
	var mode := _light_mode
	if can_light and can_laser:
		mode = (mode + 1) % 4
	elif can_light:
		mode = 0 if mode != 0 else 1
	else:
		mode = 0 if mode != 0 else 2
	_light_mode = mode
	if index >= 0 and index < _light_modes_per_weapon.size():
		_light_modes_per_weapon[index] = mode
	_apply_light_mode()
	Sfx.play("switch", -14.0)


func _build_light_rig() -> void:
	if _light_built:
		return
	_light_built = true
	_light_rig = Node3D.new()
	_light_rig.name = "LightRig"
	add_child(_light_rig)
	_light_spot = SpotLight3D.new()
	# 手电要能照到 78 米、光锥半角 46°（全角 92°），亮度 26：
	# 夜战环境压暗后手电是玩家的唯一主动光源，60 米 / 40° / 14 在街对面就打不出形状。
	# attenuation 从 0.85 降到 0.72，让光斑在中远距离也保得住，而不是十米外就糊掉。
	_light_spot.spot_range = 78.0
	_light_spot.spot_angle = 46.0
	_light_spot.spot_attenuation = 0.72
	_light_spot.light_energy = 0.0
	_light_spot.shadow_enabled = false
	_light_rig.add_child(_light_spot)
	_laser_mat = StandardMaterial3D.new()
	_laser_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_laser_mat.albedo_color = Color(1.0, 0.12, 0.12)
	_laser_mat.emission_enabled = true
	_laser_mat.emission = Color(1.0, 0.1, 0.1)
	_laser_mat.emission_energy_multiplier = 3.0
	_laser_beam = MeshInstance3D.new()
	var beam_mesh := BoxMesh.new()
	beam_mesh.size = Vector3(0.012, 0.012, 26.0)
	_laser_beam.mesh = beam_mesh
	_laser_beam.position = Vector3(0, 0, -13.0)
	_laser_beam.material_override = _laser_mat
	_laser_beam.visible = false
	_light_rig.add_child(_laser_beam)

	_laser_dot_mat = StandardMaterial3D.new()
	_laser_dot_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_laser_dot_mat.albedo_color = Color(1.0, 0.16, 0.14)
	_laser_dot_mat.emission_enabled = true
	_laser_dot_mat.emission = Color(1.0, 0.12, 0.10)
	_laser_dot_mat.emission_energy_multiplier = 4.0
	var dot_mesh := SphereMesh.new()
	# 半径 1 的球，按距离缩放：远处圆点大小基本不随距离变，近处也不会糊住半个屏幕。
	dot_mesh.radius = 1.0
	dot_mesh.height = 2.0
	dot_mesh.radial_segments = 12
	dot_mesh.rings = 6
	_laser_dot = MeshInstance3D.new()
	_laser_dot.mesh = dot_mesh
	_laser_dot.material_override = _laser_dot_mat
	_laser_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_laser_dot.top_level = true
	_laser_dot.visible = false
	add_child(_laser_dot)


## 按当前附加件与夜视状态同步灯光节点。每帧调用，N 键切换夜视后 IR 灯会立刻生效。
func _update_light_nodes() -> void:
	if not _light_built or _light_spot == null:
		return
	var nvg_on := GameState.optic_device.begins_with("nvg_")
	# 每日任务「关夜视仪」词条：本局只要戴过一次就算破戒，这里每帧顺手打标。
	if nvg_on:
		GameState.daily_nvg_used = true
	if def != null:
		var muzzle := models[index].get_node_or_null("Muzzle") as Node3D
		if muzzle != null:
			_light_rig.global_transform = muzzle.global_transform
	var light_visible := (_light_mode == 1 or _light_mode == 3) and has_light()
	var laser_visible := (_light_mode == 2 or _light_mode == 3) and has_laser()
	_light_spot.visible = light_visible
	if light_visible:
		if _light_is_ir():
			# IR 灯裸眼不可见，戴夜视仪时才点亮；红光照在 NVG 上会变成亮绿。
			# 亮度与白手电对齐：夜里没戴夜视仪的敌人看不见 IR，戴上就是一片亮场。
			_light_spot.light_energy = 26.0 if nvg_on else 0.0
			_light_spot.light_color = Color(1.0, 0.12, 0.08)
		else:
			_light_spot.light_energy = 26.0
			_light_spot.light_color = Color(1.0, 0.94, 0.82)
	else:
		_light_spot.light_energy = 0.0
	var laser_shown := laser_visible and (nvg_on if _laser_is_ir() else true)
	var ir_laser := _laser_is_ir()
	# 可见激光不画线，只在落点留一个圆点；红外保留线（否则夜视里只剩个红点，找不到指向）。
	_laser_beam.visible = laser_shown and ir_laser
	_laser_dot.visible = laser_shown and not ir_laser
	if laser_shown:
		if ir_laser:
			_laser_mat.albedo_color = Color(1.0, 0.05, 0.05)
			_laser_mat.emission = Color(1.0, 0.05, 0.05)
		else:
			_laser_mat.albedo_color = Color(1.0, 0.12, 0.12)
			_laser_mat.emission = Color(1.0, 0.1, 0.1)
			_place_laser_dot()


## 把可见激光的圆点贴到准星射线打中的第一个面上。
## 用相机射线而不是枪口射线：圆点必须落在准星指的位置，腰射时枪口是偏的。
## 尺寸按命中距离等比放大，屏幕上看起来大小恒定——20 米处约 5 厘米直径，50 米约 12 厘米。
func _place_laser_dot() -> void:
	if _laser_dot == null or camera == null:
		if _laser_dot != null:
			_laser_dot.visible = false
		return
	var from: Vector3 = camera.global_position
	var dir: Vector3 = -camera.global_transform.basis.z
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * LASER_RANGE, 1 | 4)
	if player != null:
		query.exclude = [player.get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		_laser_dot.visible = false
		return
	var pos: Vector3 = hit["position"]
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	var dist: float = from.distance_to(pos)
	var size: float = clampf(dist * 0.0024, 0.008, 0.26)
	_laser_dot.scale = Vector3(size, size, size)
	# 往法线外挪半个直径，避免球心埋在墙里只剩半个点。
	_laser_dot.global_position = pos + normal * size * 0.55


## 联机：把激光当前状态交给网络层广播。
## 别人看不到本地相机，所以这里连同落点一起打包：origin 取枪口、end 取准星射线命中点。
## 返回 {on, ir, origin, end}；on 为假时其余字段无意义。
func laser_public_state() -> Dictionary:
	var shown := (_light_mode == 2 or _light_mode == 3) and has_laser()
	if not shown:
		return {"on": false, "ir": false, "origin": Vector3.ZERO, "end": Vector3.ZERO}
	var origin: Vector3 = global_position
	if index >= 0 and index < models.size():
		var muzzle := models[index].get_node_or_null("Muzzle") as Node3D
		if muzzle != null:
			origin = muzzle.global_position
	var end := origin
	if camera != null:
		var from: Vector3 = camera.global_position
		var dir: Vector3 = -camera.global_transform.basis.z
		var query := PhysicsRayQueryParameters3D.create(from, from + dir * LASER_RANGE, 1 | 4)
		if player != null:
			query.exclude = [player.get_rid()]
		var hit := get_world_3d().direct_space_state.intersect_ray(query)
		end = hit["position"] if not hit.is_empty() else from + dir * LASER_RANGE
	return {"on": true, "ir": _laser_is_ir(), "origin": origin, "end": end}


func _apply_light_mode() -> void:
	if index >= 0 and index < _light_modes_per_weapon.size():
		_light_mode = _light_modes_per_weapon[index]
	_update_light_nodes()


## 解析某把枪实际该用哪个瞄具：配件槽里有值且是有效瞄具就用它，否则回退到出厂 optic。
## 注意不能拿 Optics.by_id() 直接判断有效性——它对未知 id 会退回 AR 机瞄而不是返回空，
## 所以要把返回条目的 id 和输入再比一次。
func _resolve_optic(weapon_id: String, fallback: String) -> String:
	var optic_id: String = GameState.get_attachment(weapon_id, "optic")
	if optic_id == "":
		return fallback
	var info: Dictionary = Optics.by_id(optic_id)
	if String(info.get("id", "")) == optic_id:
		return optic_id
	return fallback


## 把瞄具写进定义，并同步光轴高度。
## ads_pos.y 必须等于 -sight_height（模型/相机/HUD 三处共用同一条光轴），
## 换镜只改 optic 不改这两项的话，举镜后枪口指向就会和屏幕中心错开。
func _apply_optic(target: WeaponDef, optic_id: String, mode := 0) -> void:
	target.optic = optic_id
	target.optic_mode = mode
	target.sight_height = Optics.sight_height_of(optic_id)
	target.ads_pos = Vector3(target.ads_pos.x, -target.sight_height, target.ads_pos.z)


## 瞄具换装：当前武器的配件瞄具与运行时定义不一致时重建模型。
## 由 _process 每 OPTIC_CHECK_INTERVAL 秒调用一次，不在换枪/开火路径里做。
## 当前这把枪的瞄具允许的变倍范围；不是变倍镜返回 Vector2.ZERO。
func optic_zoom_range() -> Vector2:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return Vector2.ZERO
	return Optics.zoom_range(String(defs[index].optic))


func is_zoomable() -> bool:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return false
	return Optics.is_zoomable(String(defs[index].optic))


## 组合瞄具（一个镜体里多档）判断。HUD 的分划定位要用，别在 HUD 里直接调 Optics。
func is_multi_mode() -> bool:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return false
	return Optics.is_multi_mode(String(defs[index].optic))


func mode_count() -> int:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return 0
	return Optics.mode_count(String(defs[index].optic))


## 当前档位是否走倍镜画中画（组合瞄具的 1 倍档不走）。
func scope_mode_active() -> bool:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return true
	if not Optics.is_multi_mode(String(defs[index].optic)):
		return true
	return Optics.mode_is_scoped(String(defs[index].optic), mode_index)


func effective_reticle_brightness() -> float:
	return Optics.reticle_brightness(def.optic)


func effective_reticle() -> String:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return "dot"
	var optic_id := String(defs[index].optic)
	if Optics.is_multi_mode(optic_id):
		return Optics.mode_reticle(optic_id, mode_index)
	return Optics.reticle_of(optic_id)


## 当前档位相对主光轴的高度偏移（叠装的红点比 6 倍镜高）。
func effective_sight_dy() -> float:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return 0.0
	var optic_id := String(defs[index].optic)
	if not Optics.is_multi_mode(optic_id):
		return 0.0
	return Optics.mode_sight_dy(optic_id, mode_index)


## 实际使用的倍率：定倍镜直接取数据，变倍镜取 zoom_level 并夹在范围内。
func effective_zoom() -> float:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return 1.0
	var optic_id := String(defs[index].optic)
	if Optics.is_multi_mode(optic_id):
		return Optics.mode_zoom(optic_id, mode_index)
	var span := optic_zoom_range()
	if span == Vector2.ZERO:
		return maxf(1.0, Optics.zoom_of(optic_id))
	return clampf(zoom_level, span.x, span.y)


## 滚轮变倍：dir = +1 / -1。到顶或不是变倍镜返回 false，调用方可以回退去切枪。
func adjust_zoom(dir: int) -> bool:
	if dir == 0 or defs.is_empty() or index < 0 or index >= defs.size():
		return false
	var optic_id := String(defs[index].optic)
	if Optics.is_multi_mode(optic_id):
		var count := Optics.mode_count(optic_id)
		mode_index = posmod(mode_index + dir, count)
		# 组合镜只建当前档：换档必须重建模型，否则上一档的镜体会留在原位挡住视野。
		_rebuild_weapon_model(index, optic_id, mode_index)
		return true
	var span := optic_zoom_range()
	if span.y <= span.x:
		return false
	var next := clampf(zoom_level + float(dir), span.x, span.y)
	if is_equal_approx(next, zoom_level):
		return false
	zoom_level = next
	return true


func _reset_zoom(optic_id: String) -> void:
	mode_index = 0
	var span: Vector2 = Optics.zoom_range(optic_id)
	zoom_level = span.x if span.y > span.x else maxf(1.0, Optics.zoom_of(optic_id))


## 会体现在模型上的四类配件。
const MODEL_ATTACHMENT_SLOTS := ["muzzle", "grip", "mag", "stock"]


func _attachments_for(weapon_id: String) -> Dictionary:
	var out := {}
	if GameState == null:
		return out
	for slot in MODEL_ATTACHMENT_SLOTS:
		out[slot] = GameState.get_attachment(weapon_id, slot)
	return out


func _attachment_signature(weapon_id: String) -> String:
	var a := _attachments_for(weapon_id)
	var parts: Array[String] = []
	for slot in MODEL_ATTACHMENT_SLOTS:
		parts.append("%s=%s" % [slot, String(a.get(slot, ""))])
	return "|".join(parts)


## 配件在背包/部署台里换了之后，模型要跟着变。
## 只重建签名变了的枪；换弹或换镜进行中不打断，等下一次轮询。
func _poll_attachments() -> void:
	if reloading or _optic_swap_active:
		return
	for i in defs.size():
		if i >= _attachment_sigs.size():
			break
		var sig := _attachment_signature(defs[i].id)
		if sig == _attachment_sigs[i]:
			continue
		_attachment_sigs[i] = sig
		# 没有 GLB 的枪仍是程序化模型，配件不体现，重建没有意义。
		if not WeaponGlb.available(defs[i].id):
			continue
		_rebuild_weapon_model(i, defs[i].optic, mode_index if i == index else -1)


func refresh_optic() -> void:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return
	if index >= _base_defs.size():
		return
	var optic_id: String = _resolve_optic(defs[index].id, _base_defs[index].optic)
	if optic_id == defs[index].optic:
		return
	_rebuild_weapon_model(index, optic_id)


## 重建一把枪的模型并换上新瞄具。弹药、备弹、换弹状态都在独立变量里，不需要迁移；
## 只有和节点绑定有关的东西（倍镜引用、手、弹匣）必须重新挂到新模型上。
func _rebuild_weapon_model(i: int, optic_id: String, mode := -1) -> void:
	if i < 0 or i >= models.size() or i >= _base_defs.size():
		return
	var current: bool = i == index
	# 旧模型如果正被当倍镜用，先停它 SubViewport 并恢复被隐藏的部件，
	# 否则旧镜片释放后 _scope_lens 会指向已销毁节点。
	if current:
		_clear_scope_state()

	var rebuilt := _base_defs[i].duplicate() as WeaponDef
	var use_mode: int = mode_index if mode < 0 else mode
	_apply_optic(rebuilt, optic_id, use_mode)
	_reset_zoom(optic_id)
	# _reset_zoom 会把档位清零；换档重建时要把目标档位写回去，否则永远停在第 0 档。
	mode_index = use_mode if mode >= 0 else 0
	# 不复制运行时副本里的 damage_scale：调试面板的"秒杀"靠每帧扫描新实例
	# 重新打上 ×100，若把旧值带过来，它会把 ×100 记成基准值，关闭时反而留下倍率。
	var new_model := WeaponModel.build(rebuilt, false, _attachments_for(rebuilt.id))
	new_model.visible = models[i].visible
	add_child(new_model)

	# 换弹 Tween 抓的是旧模型的 Mag 节点，先把 Tween 停掉再释放旧模型，
	# 否则它会继续往已经释放的节点写位置。
	_kill_reload_tween()
	var old_model := models[i]
	models[i] = new_model
	defs[i] = rebuilt
	if is_instance_valid(old_model):
		remove_child(old_model)
		old_model.queue_free()

	if current:
		def = rebuilt
		# 新模型已经进树，ViewportTexture 这时才能解析；4x/6x 镜必须在这里重绑
		# ScopeView/ScopeCamera，否则开镜会是一块没有画面的镜片。
		_bind_scope_nodes()
		_restore_mag()
		_update_reload_hand()
		# 弹药没有因换镜变化，但界面（背包/弹药显示）以信号为准，重建后补发一次。
		ammo_changed.emit()
		# 让暂停菜单等以信号刷新的界面同步到新定义（HUD 每帧读 def，不依赖信号）。
		weapon_changed.emit(def)
		# 新模型节点换了，握点 Marker 也是新的，手要重新锚上去。
		if player != null and player.has_method("refresh_first_person_arms"):
			player.refresh_first_person_arms()


func _reset_weapons() -> void:
	# 先停掉倍镜渲染，再释放模型，避免 SubViewport 在销毁帧还在渲染整张场景。
	if _scope_viewport != null and is_instance_valid(_scope_viewport):
		_scope_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	_scope_viewport = null
	_scope_camera = null
	_scope_lens = null
	_scope_material = null
	_scope_hidden = false

	# 动画 Tween 必须在模型释放之前停掉并收尾，否则它还会去写已经释放的节点。
	_kill_reload_tween()
	_kill_retreat()

	for model in models:
		if is_instance_valid(model):
			remove_child(model)
			model.queue_free()
	models.clear()
	if hand != null and is_instance_valid(hand):
		remove_child(hand)
		hand.queue_free()
		hand = null
		hand_mag = null

	defs.clear()
	_base_defs.clear()
	_ammo_per_weapon.clear()
	_reserve_per_weapon.clear()
	_mags_per_weapon.clear()
	_loaded_mag_per_weapon.clear()
	_fire_modes_per_weapon.clear()
	_light_modes_per_weapon.clear()
	_light_mode = 0
	fire_mode = "auto"
	mags.clear()
	loaded_mag_index = 0
	index = 0
	ammo = 0
	reserve = 0
	reloading = false
	_drawing = false
	_draw_timer = 0.0
	_fire_timer = 0.0
	_reload_timer = 0.0
	_ads = false
	_ads_blend = 0.0
	_recoil = 0.0
	_sway = Vector2.ZERO
	_sway_target = Vector2.ZERO
	_sprint_blend = 0.0
	_recoil_kick = 0.0
	_recoil_vel = 0.0
	_bolt_timer = 0.0
	_bob_phase = 0.0
	_smoke_cursor = 0
	_tracer_cursor = 0
	_blood_cursor = 0
	_reload_mag = null
	_reload_mag_base_y = 0.0
	_retreat_index = -1
	_burst_shots = 0
	_burst_idle = 0.0
	_recoil_streak = 0.0
	_optic_check_timer = 0.0
	_mag_fill_active = false
	_mag_fill_uid = -1
	_mag_fill_message = ""
	_mag_fill_message_timer = 0.0
	_optic_swap_active = false
	_optic_swap_target = ""
	_optic_swap_weapon = ""
	_optic_swap_message = ""
	_optic_swap_message_timer = 0.0


func _process(delta: float) -> void:
	# 兜底：当前弹匣如果还挂在透明通道里（换弹被打断的残留），强制拉回不透明。
	_alpha_guard -= delta
	if _alpha_guard <= 0.0:
		_alpha_guard = 0.5
		_guard_mag_alpha()
	if player == null or not player.is_alive():
		# 死亡时立刻停掉倍镜渲染，别让第二台相机继续拍整个场景。
		if _scope_viewport != null:
			_scope_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		# 玩家一死就不能再停在“正在装填/换镜”状态，否则复活或重开后状态卡住。
		if _mag_fill_active:
			cancel_mag_fill("")
		if _optic_swap_active:
			cancel_optic_swap("")
		return

	_fire_timer = maxf(0.0, _fire_timer - delta)
	# 灯光挂点每帧跟随当前枪口的 Muzzle；换镜重建模型后也不会丢位置。
	_update_light_nodes()
	# 背包弹夹装填与局内换镜都在这里推进：背包界面只是显示端，关掉不影响进度。
	_update_mag_fill(delta)
	_update_optic_swap(delta)

	# 瞄具换装检测。重建模型要新建几十个网格，0.4 秒一次足够跟手。
	_optic_check_timer -= delta
	if _optic_check_timer <= 0.0:
		_optic_check_timer = OPTIC_CHECK_INTERVAL
		refresh_optic()

	# 配件换装检测：握把/枪口/弹匣/枪托换了，对应枪的模型要跟着变。
	_attachment_poll -= delta
	if _attachment_poll <= 0.0:
		_attachment_poll = 0.5
		_poll_attachments()

	# 连发后坐累积的衰减。停火超过 0.4 秒后逐帧归零，
	# 不用瞬清是为了让准星自己回正，而不是在一帧内跳回原位。
	_burst_idle += delta
	if _burst_idle >= BURST_RESET_TIME:
		_burst_shots = 0
		# 连发结束：后坐水平摆动序列归零，下一串连发才是可练的同一串落点。
		if player != null and player.has_method("reset_recoil_pattern"):
			player.reset_recoil_pattern()
		_recoil_streak = move_toward(_recoil_streak, 0.0, delta * 4.0)

	# 换枪掏出：新枪从下方升起并回正俯仰，偏移量每帧叠加，不用 Tween。
	var draw_y := 0.0
	var draw_pitch := 0.0
	if _drawing:
		_draw_timer = maxf(0.0, _draw_timer - delta)
		var p_draw := clampf(1.0 - _draw_timer / DRAW_TIME, 0.0, 1.0)
		var eased := 1.0 - pow(1.0 - p_draw, 3.0)
		draw_y = lerpf(-0.45, 0.0, eased)
		draw_pitch = deg_to_rad(-35.0) * (1.0 - eased)
		if _draw_timer <= 0.0:
			_drawing = false

	if reloading:
		_reload_timer -= delta
		if _reload_timer <= 0.0:
			if def.shell_reload:
				_load_shell()
			else:
				_finish_reload()

	# 枪托的 ads_speed_mult 直接作用在举镜/收镜速度上：轻型托更快、重型托更慢。
	# 再乘枪械自身的人机功效：手枪/SMG 抬手快，机枪和反器材明显更钝。
	# 最后乘携带物的 ergo_mult：背着盾牌或塞满胸挂时，再好的枪也举不快。
	_ads_blend = move_toward(_ads_blend,
		1.0 if (_ads and not _drawing) else 0.0,
		delta * 9.0 * _attachment_mult("ads_speed_mult") * def.ergonomics
				* _attachment_ergo_mult() * _carry_ergo_mult())

	# 倍镜满镜时锁住枪身位移：目镜在屏幕上只有一两百像素，后坐每发顶开几厘米，
	# 镜片离眼睛的距离就跟着抖，镜片直径、镜内 fov、HUD 分划会逐发抽动，看起来像穿模。
	# 所有倍镜镜片都是独立的 3D 目镜（optics.gd 里 hidden_gun 全是 false，scope_hides_gun()
	# 恒为假），所以这里按「是否在倍镜满镜」判断，不再依赖是否隐藏枪身。
	# 棱镜（is_scope_optic 为假）保留正常摆动才看得出手感；相机后坐（player.add_recoil）两者都保留。
	var scope_lock: float = _ads_blend if is_scoped() else 0.0

	var target_pos: Vector3 = def.hip_pos.lerp(def.ads_pos, _ads_blend)
	# 叠装瞄具的红点比主光轴高：开镜到那一档时把枪整体下压，红点才落在屏幕中心。
	target_pos.y -= effective_sight_dy() * _ads_blend
	# 倍镜开镜时把枪往眼前推（真实瞄具就是眼睛贴到目镜上）：镜片在屏幕上的直径越大，
	# 同样的视场压进去才像"放大"，否则镜片只有一百多像素，画面只会被缩成一块广角小窗。
	if Optics.is_scope_optic(def.optic):
		var scope_zoom: float = effective_zoom()
		var pull: float = SCOPE_PULL_IN
		if scope_zoom > 5.0:
			pull = SCOPE_PULL_IN_FAR
		elif scope_zoom > 2.5:
			pull = SCOPE_PULL_IN_MID
		target_pos.z += pull * _ads_blend
	target_pos.z += _recoil * 0.09 * (1.0 - scope_lock)
	target_pos.y += _recoil * 0.02 * (1.0 - scope_lock)

	# 换弹动画：分阶段姿态由 _reload_pose 统一算，手和弹匣在 _update_reload_hand 里同步。
	var reload_dip := 0.0
	var reload_roll := 0.0
	var bolt_kick := 0.0
	if reloading:
		var pose := _reload_pose(reload_progress())
		reload_dip = pose.x
		reload_roll = pose.y
		bolt_kick = pose.z

	_update_reload_hand()

	# ---- 1. 鼠标滞后摆动 ----
	# 相机转动时枪身晚半拍跟上，这是 CS 式持枪手感的第一层。
	# 用每帧角度差而不是读鼠标输入：探头、后坐力引起的相机转动也会带动枪身。
	var sway_scale := (1.0 - _ads_blend * 0.85) * (1.0 - scope_lock)
	if camera != null:
		var cam_rot := camera.global_rotation
		var dyaw := wrapf(cam_rot.y - _prev_cam_yaw, -PI, PI)
		var dpitch := cam_rot.x - _prev_cam_pitch
		_prev_cam_yaw = cam_rot.y
		_prev_cam_pitch = cam_rot.x
		# 除以 delta 得到角速度，否则 60Hz 和 144Hz 下同样的甩枪幅度会差一倍多。
		var yaw_rate := dyaw / maxf(delta, 0.0001)
		var pitch_rate := dpitch / maxf(delta, 0.0001)
		# 甩视角时枪先往反方向被"落下"一点，停手后再追回来 ——
		# 这样视线先到、枪后到，枪有重量感；系数太大就变成弹簧玩具。
		_sway_target = Vector2(-yaw_rate * 0.035, -pitch_rate * 0.024)
	_sway = _sway.lerp(_sway_target, clampf(delta * 8.0, 0.0, 1.0))
	_sway = _sway.clamp(Vector2(-0.055, -0.048), Vector2(0.055, 0.048))

	# ---- 2. 移动摆动（走/跑两层 8 字） ----
	# 相位自己累加，不用绝对时间乘频率：移速变化时频率跟着变，
	# 但相位一直连续，提速/减速的瞬间枪不会跳一下。
	var flat_speed := Vector2(player.velocity.x, player.velocity.z).length()
	var speed_norm := clampf(flat_speed / 6.5, 0.0, 1.0)
	_bob_phase = fmod(_bob_phase + delta * lerpf(BOB_FREQ_MIN, BOB_FREQ_MAX, speed_norm), TAU * 100.0)
	var bob_amount := speed_norm * lerpf(1.0, 0.2, _ads_blend) * (1.0 - scope_lock)
	# 蹲下幅度 ×0.5：蹲着走路不该和站着走一个摆幅。
	if player.is_crouched():
		bob_amount *= BOB_CROUCH_SCALE
	# 走路层：上下 0.6cm、左右 0.4cm；垂直频率是水平的两倍，合成轨迹自然是 8 字。
	var bob_x := sin(_bob_phase) * BOB_WALK_X * bob_amount
	var bob_y := sin(_bob_phase * 2.0) * BOB_WALK_Y * bob_amount
	# 跑步层：速度越过走路档之后再叠一层反相的高频摆动。
	# 走和跑因此是两套节奏，而不是"同一套摆得更快"。
	var run_blend := clampf((flat_speed - 3.0) / 3.5, 0.0, 1.0)
	if run_blend > 0.0:
		var run_amount := run_blend * lerpf(1.0, 0.2, _ads_blend) * (1.0 - scope_lock)
		if player.is_crouched():
			run_amount *= BOB_CROUCH_SCALE
		bob_x += sin(_bob_phase * 1.7 + PI) * BOB_WALK_X * BOB_RUN_SCALE * run_amount
		bob_y += sin(_bob_phase * 3.4) * BOB_WALK_Y * BOB_RUN_SCALE * run_amount

	# ---- 3. 冲刺姿态 ----
	# 冲刺时枪口上翻 20°、枪身外摆 4°并抬高；和贴墙举枪同一套动作语言（往上翻 + 贴胸抬），
	# 只是幅度小一些。和 ADS/换弹互斥，避免动作互相打架。
	var sprinting: bool = player != null and player.is_sprinting() \
			and _ads_blend < 0.5 and not reloading and not _drawing
	_sprint_blend = move_toward(_sprint_blend, 1.0 if sprinting else 0.0, delta * 5.0)
	# 冲刺混合是渐变的，松开冲刺立刻开镜时还有残量；高倍镜 ADS 时一并压掉。
	var sprint_lift := deg_to_rad(SPRINT_LIFT_DEG) * _sprint_blend * (1.0 - scope_lock)
	var sprint_raise := SPRINT_RAISE * _sprint_blend * (1.0 - scope_lock)
	var sprint_pull := SPRINT_PULL * _sprint_blend * (1.0 - scope_lock)
	var sprint_roll := deg_to_rad(-SPRINT_ROLL_DEG) * _sprint_blend * (1.0 - scope_lock)

	# ---- 4. 转向滚转 ----
	# 横向移动时枪身朝移动方向滚一点。绕枪管轴滚转不改变枪口方向，
	# 所以即使在 ADS 中滚转，红点投影仍然停在屏幕中心，不会把准心拧歪。
	var strafe := 0.0
	if camera != null:
		strafe = clampf(player.velocity.dot(camera.global_basis.x) / 5.0, -1.0, 1.0)
	var turn_roll := deg_to_rad(-4.0) * strafe * (1.0 - _ads_blend * 0.7) * (1.0 - scope_lock)
	# 侧身时枪身跟着身体倾 3°。_lean 是有符号的（-1 左 / +1 右），
	# 和 player 里 body.rotation.z = -lean * LEAN_BODY_TILT 的倾斜方向一致。
	var lean_signed := 0.0
	var raw_lean: Variant = player.get("_lean")
	if raw_lean is float or raw_lean is int:
		lean_signed = clampf(float(raw_lean), -1.0, 1.0)
	var lean_roll := deg_to_rad(-LEAN_TILT_DEG) * lean_signed * (1.0 - scope_lock)

	# ---- 5. 开火弹簧后推 ----
	# 每发在 _fire() 里给 _recoil_vel 一个冲量，这里用阻尼弹簧回弹。
	# 比原来的纯 lerp 多一个“顶一下再弹回来”的层次，枪机撞击感更明显。
	_recoil_vel += (-RECOIL_SPRING * _recoil_kick - RECOIL_DAMP * _recoil_vel) * delta
	_recoil_kick = clampf(_recoil_kick + _recoil_vel * delta, -0.02, 0.08)

	# 枪口贴近墙壁时把武器往回推，避免枪模穿墙。
	# 探测长度按当前枪型与枪管长度算，狙击枪比手枪更早顶墙。
	_probe_wall()
	var wall_penetration := _wall_penetration

	# 贴墙抬枪：墙在正前方，真正挡住枪管的是高度那一点，
	# 所以动作是"枪口向上翻、枪身贴着胸口抬起来"，而不是把整把枪往怀里缩。
	# 后撤只留很小一段（把枪身从墙里抽出来的最小量），
	# 后撤给大了看起来就是收起武器，跟抬枪完全是两个观感。
	var wall_retreat := wall_penetration * 0.18
	var wall_lift := wall_penetration * deg_to_rad(38.0)
	var wall_raise := wall_penetration * 0.12
	if wall_penetration > 0.55:
		var deep := clampf((wall_penetration - 0.55) / 0.45, 0.0, 1.0)
		wall_retreat = lerpf(wall_retreat, 0.32, deep)
		wall_lift = lerpf(wall_lift, deg_to_rad(52.0), deep)
		wall_raise = lerpf(wall_raise, 0.22, deep)

	# 各层偏移各算各的，最后相加：换弹下压、走路 8 字、换枪掏出、贴墙上抬、鼠标滞后、冲刺下沉。
	target_pos.y += reload_dip + bob_y + draw_y + wall_raise * (1.0 - scope_lock)
	target_pos.x += bob_x + _sway.x * sway_scale
	target_pos.y += _sway.y * sway_scale
	target_pos.y += sprint_raise
	target_pos.z += bolt_kick + wall_retreat * (1.0 - scope_lock) + sprint_pull 			+ _recoil_kick * 0.6 * (1.0 - scope_lock)
	target_pos.y += _recoil_kick * 0.25 * (1.0 - scope_lock)

	# 贴得越深跟随越快，否则快速顶墙时第一帧就穿进去。
	# 平时 9 而不是 20：换弹、切枪、抬枪时枪身晚半拍到位，视线先到、枪后到。
	var follow := clampf(delta * lerpf(9.0, 60.0, wall_penetration), 0.0, 1.0)
	position = position.lerp(target_pos, follow)
	rotation.z = lerpf(rotation.z, reload_roll + turn_roll + sprint_roll + lean_roll,
			clampf(delta * 12.0, 0.0, 1.0))
	# draw_pitch 继续即时赋值，保持原换枪动画的干脆；冲刺俯仰直接叠加。
	# 后坐只做平移不做俯仰：红点/全息的准直分划需要眼睛留在镜片后方，
	# 额外俯仰会把镜片转出视线，连发时红点会时隐时现。
	rotation.x = draw_pitch + wall_lift * (1.0 - scope_lock) + sprint_lift

	if camera:
		# 举镜只做"聚焦"这一档小收紧，不再是原来那种 80°→50° 的整档缩放。
		# 无放大瞄具 1.12 倍，带放大瞄具 2 倍（ADS_FOCUS_MAG / ADS_SCOPED_MAG），
		# 倍镜镜内倍率由 _update_scope_mode() 按这个视野反推，所以镜片里的倍率不受影响。
		# hud.gd 的夜视加视角仍接在同一个值上。
		var focus: float = lerpf(1.0, _ads_focus_mag(), clampf(_ads_blend, 0.0, 1.0))
		camera.fov = _base_fov / maxf(focus, 0.01)

	_recoil = lerpf(_recoil, 0.0, delta * 7.0)

	# ---- 6. 枪机后坐（模型局部） ----
	# 只挪模型节点自己的局部 Z：控制器 position 仍是 hip/ads 基准，
	# Muzzle 在模型内部的局部坐标一个字没改，所以弹道原点与曳光起点定义都没变，
	# 变的只是这 0.06 秒里模型被顶回去 1.5cm 的观感。
	_bolt_timer = maxf(0.0, _bolt_timer - delta)
	if index >= 0 and index < models.size() and is_instance_valid(models[index]):
		var bolt_p := _bolt_timer / BOLT_RECOVER
		# 高倍镜开镜期间枪身整体隐藏，位移会带着镜片把 HUD 遮罩一起推走，一律压到 0。
		models[index].position.z = BOLT_KICK * bolt_p * bolt_p * (1.0 - scope_lock)

	# 倍镜模式每帧维护：开镜时同步第二台相机、打开 SubViewport，其余时候全部关掉。
	_update_scope_mode(delta)


## 是否处于倍镜开镜状态。HUD 取景窗和 3D 目镜必须共用这一个判断，
## 否则会出现窗口先亮/镜片后到、或者遮罩圆和镜片半径对不上的问题。
## 注意这里只看「是不是倍镜」，不看是否隐藏枪身：棱镜保留枪身但仍然是倍镜。
func is_scoped() -> bool:
	# 组合瞄具的 1 倍档不算"镜内"：那里走红点/全息，不遮挡视野。

	if def == null:
		return false
	return _ads_blend > SCOPE_BLEND and Optics.is_scope_optic(def.optic) and scope_mode_active()


## 举镜聚焦倍率：无放大瞄具轻微对焦，带放大瞄具收紧到 2 倍。
func _ads_focus_mag() -> float:
	if effective_zoom() > 1.05:
		return ADS_SCOPED_MAG
	return ADS_FOCUS_MAG


## 倍镜开镜时是否隐藏枪身。高倍镜隐藏，棱镜保留。
func scope_hides_gun() -> bool:
	return is_scoped() and Optics.hides_gun(def.optic)





## 镜内画面的竖直视场角（度）。HUD 用它在镜片里画真实密位刻度：
## 镜片屏幕直径对应这个视场角，1 mil = 0.001 rad，刻度间距就能换算成真实角度。
## 没开镜或没有画中画相机时返回 0，调用方按 0 处理。
func scope_view_fov() -> float:
	if _scope_camera == null:
		return 0.0
	return _scope_camera.fov


## 暴露给 HUD 的倍镜画面纹理；没有画中画倍镜时返回 null。
func scope_viewport_texture() -> Texture2D:
	if _scope_viewport == null:
		return null
	return _scope_viewport.get_texture()


## 把目镜镜片的物理半径投影成屏幕归一化半径（0.5 = 屏幕半高），供 HUD 圆形遮罩使用。
## 为什么不用固定比例：不同倍率的目镜距离/半径不同，写死屏幕比例就会和 3D 镜片错位。
func scope_screen_radius() -> float:
	# 乘上 Optics.ocular_radius 的观感放大后，16% 屏高的"针孔"变成约 48%，8 倍镜才敢用。
	return Optics.ocular_radius(scope_lens_screen_radius())


## 目镜镜片在屏幕上的真实投影半径（0.5 = 屏幕半高），不做观感放大。
## 分划缩放必须用这个值：用带放大的 scope_screen_radius 会让准星比镜片大出两三倍，画出镜口。
func scope_lens_screen_radius() -> float:
	if camera == null:
		return 0.0
	return _lens_radius_at(camera.fov)


## 按给定竖直 fov（度）把目镜镜片投影成屏幕归一化半径。
## 倍镜的镜内 fov 要用旧的举镜视野折算，所以投影也必须在同一 fov 下算，
## 否则镜片尺寸一变，镜内每像素角度和倍率就跟着漂。
func _lens_radius_at(fov_deg: float) -> float:
	if camera == null or _scope_lens == null:
		return 0.0
	var lens_r: float = float(Optics.window_of(def.optic)["radius"])
	if lens_r <= 0.0:
		return 0.0
	var dist: float = camera.global_position.distance_to(_scope_lens.global_position)
	if dist < 0.02:
		dist = 0.02
	var tan_half: float = tan(deg_to_rad(fov_deg) * 0.5)
	if tan_half < 0.0001:
		return 0.0
	# 小角度下 tan(视角) ≈ 镜片半径/距离；屏幕半高对应 0.5 UV，所以乘 0.5。
	# 镜片四边形里只有 aperture(=0.48) 以内是透光的（scope_lens.gdshader），
	# 半径按可见圆收 4%，分划与遮罩才不会越出玻璃。
	return 0.5 * (lens_r / dist) / tan_half * SCOPE_APERTURE


## 目镜镜片中心投影到屏幕的 UV 坐标。开镜过渡时镜片还没完全移到屏幕中心，
## HUD 遮罩的圆心必须跟着它走，否则圆孔和放大画面会分开。
func scope_screen_center() -> Vector2:
	if camera == null or _scope_lens == null:
		return Vector2(0.5, 0.5)
	var local: Vector3 = camera.global_transform.affine_inverse() * _scope_lens.global_position
	if local.z >= -0.01:
		return Vector2(0.5, 0.5)
	var tan_half: float = tan(deg_to_rad(camera.fov) * 0.5)
	if tan_half < 0.0001:
		return Vector2(0.5, 0.5)
	var aspect := 1.777
	var vp := get_viewport()
	if vp != null:
		var vs := vp.get_visible_rect().size
		if vs.y > 0.0:
			aspect = vs.x / vs.y
	var ndc_x: float = (local.x / -local.z) / (tan_half * aspect)
	var ndc_y: float = (local.y / -local.z) / tan_half
	# UV 原点在左上，相机坐标 y 向上，所以 y 取反。
	return Vector2(0.5 + ndc_x * 0.5, 0.5 - ndc_y * 0.5)


## 当前瞄具镜片在屏幕上的归一化坐标（0-1）。
## 红点/全息的 HUD 分划必须画在镜片真实投影位置上，否则开镜时枪身摆动会让红点离开镜片。
func optic_screen_center() -> Vector2:
	if camera == null or models.is_empty() or index >= models.size():
		return Vector2(0.5, 0.5)
	var model: Node3D = models[index]
	var info: Dictionary = Optics.window_of(def.optic)
	var wp: Vector3 = info.get("pos", Vector3.ZERO)
	# 模型里镜片中心的高度统一用 sight_height，Optics 表里的 y 只用于界面展示。
	wp.y = Optics.sight_height_of(def.optic)
	# 组合瞄具（翻转 / 叠装）每一档的光轴还要再按该档的 sight_dy / dz 偏移：
	# 叠装的红点比主光轴高、倍镜靠前，不加这两项的话投影会落到主光轴上，
	# 红点直接跑到屏幕外（这就是之前"1× 档没准星"的原因）。
	if Optics.is_multi_mode(def.optic):
		var mode: Dictionary = Optics.mode_of(def.optic, mode_index)
		wp.y += float(mode.get("sight_dy", 0.0))
		wp.z += float(mode.get("dz", 0.0))
	var world: Vector3 = model.global_transform * wp
	var local: Vector3 = camera.global_transform.affine_inverse() * world
	if local.z >= -0.01:
		return Vector2(0.5, 0.5)
	var tan_half: float = tan(deg_to_rad(camera.fov) * 0.5)
	if tan_half < 0.0001:
		return Vector2(0.5, 0.5)
	var aspect := 1.777
	var vp := get_viewport()
	if vp != null:
		var vs := vp.get_visible_rect().size
		if vs.y > 0.0:
			aspect = vs.x / vs.y
	var ndc_x: float = (local.x / -local.z) / (tan_half * aspect)
	var ndc_y: float = (local.y / -local.z) / tan_half
	return Vector2(0.5 + ndc_x * 0.5, 0.5 - ndc_y * 0.5)


## 绑定当前武器的倍镜节点。模型重建/切枪后必须重新调用，否则引用会指向已释放的节点。
func _bind_scope_nodes() -> void:
	_scope_viewport = null
	_scope_camera = null
	_scope_lens = null
	_scope_material = null
	if models.is_empty() or index < 0 or index >= models.size():
		return

	var model := models[index]
	_scope_lens = model.get_node_or_null("ScopeView") as MeshInstance3D
	var sub := model.get_node_or_null("ScopeViewport") as SubViewport
	if sub == null:
		return
	_scope_viewport = sub
	_scope_camera = sub.get_node_or_null("ScopeCamera") as Camera3D
	if _scope_camera != null:
		_scope_camera.current = true
	if _scope_lens != null and _scope_lens.material_override is ShaderMaterial:
		_scope_material = _scope_lens.material_override as ShaderMaterial
		# ViewportTexture 只有在 SubViewport 进树后才能解析，这里模型已经 add_child 过了。
		_scope_material.set_shader_parameter("scope_tex", sub.get_texture())
		# 热成像棱镜：白热直接在镜片 shader 里做，画面和白热一起随镜片走。
		_scope_material.set_shader_parameter(
			"thermal", 1.0 if Optics.is_thermal(def.optic) else 0.0)


## 倍镜模式维护：
##   - 放大画面只出现在枪上的 3D 目镜镜片里（模型里的 ScopeView），HUD 不画取景框；
##   - 镜片是真玻璃、圆外透明，外面是真实的目镜环和枪身，和红点镜一样随枪摆动；
##   - 隐藏枪身的旧分支保留，供以后需要整屏取景的瞄具使用；
##   - 每帧把主相机的全局变换复制给 SubViewport 相机，并更新 fov = 主 fov / 倍率；
##   - 只在开镜时 UPDATE_ALWAYS，其余时候 UPDATE_DISABLED，避免常驻一台额外相机。
func _update_scope_mode(delta: float = 0.0) -> void:
	var want: bool = is_scoped()
	# 热像镜片白屏：只剩镜片里的画面被冲白，主视野一步不动。
	if _scope_material != null:
		if _scope_flash > 0.0:
			_scope_flash = maxf(0.0, _scope_flash - delta / SCOPE_THERMAL_FLASH_TIME)
		_scope_material.set_shader_parameter("flash", _scope_flash)
	if want != _scope_hidden:
		_scope_hidden = want
		# 退出开镜时才恢复枪身可见性；进入时由下面的每帧强制逻辑处理。
		if not want and index >= 0 and index < models.size():
			for child in models[index].get_children():
				var node := child as Node3D
				if node == null:
					continue
				# 镜片只在开镜时显示，其余部件恢复可见。
				node.visible = not node.has_meta("scope_view")
			_restore_mag()
			_update_reload_hand()
			# 下次开镜要立刻出画面，别沿用上一次的降帧余量。
			_scope_thermal_tick = 0.0

	# 开镜期间每帧维护枪模可见性：
	#   - 隐藏枪身的高倍镜只留目镜镜片（_update_reload_hand 会在这之前改回弹匣/手的可见性，
	#     不压回去换弹时弹匣和手会突然出现在目镜前面）；
	#   - 保留枪身的棱镜只把目镜镜片点亮，其它部件和手照常按动画走 —— 镜片长在枪上，
	#     和红点镜一样，靠真实目镜环当取景口。
	if want:
		if index >= 0 and index < models.size():
			for child in models[index].get_children():
				var node := child as Node3D
				if node == null:
					continue
				if scope_hides_gun():
					node.visible = node.has_meta("scope_view")
				elif node.has_meta("scope_view"):
					# 热成像棱镜也走画中画：白热和点阵在镜片 shader 里做，镜片照常显示。
					node.visible = true
		if scope_hides_gun() and hand != null:
			hand.visible = false

	if want and _scope_viewport != null and _scope_camera != null and camera != null:
		# 相机位置/朝向和主相机完全同步，放大画面才和主视角严丝合缝。
		if _scope_viewport.world_3d != get_world_3d():
			_scope_viewport.world_3d = get_world_3d()
		# 热像棱镜按 SCOPE_THERMAL_FPS 降帧重渲染（UPDATE_ONCE 渲一帧后自动停），
		# 其它倍镜必须逐帧更新，否则瞄准时画面会卡顿。
		if Optics.is_thermal(def.optic):
			_scope_thermal_tick -= delta
			if _scope_thermal_tick <= 0.0:
				_scope_thermal_tick = 1.0 / SCOPE_THERMAL_FPS
				_scope_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
		else:
			_scope_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		# 2 倍棱镜和 4/8 倍是圆形目镜，按 1:1 贴图；
		# 热像棱镜的目镜是横向长方屏（SCOPE_ASPECT_THERMAL），视口必须同比例，
		# 否则画面贴到长方形玻璃上会被横向压扁。
		var want_size: Vector2i = WeaponModel.SCOPE_VIEWPORT_THERMAL if Optics.is_thermal(def.optic) \
				else Vector2i(WeaponModel.SCOPE_VIEWPORT_SIZE, WeaponModel.SCOPE_VIEWPORT_SIZE)
		if _scope_viewport.size != want_size:
			_scope_viewport.size = want_size
		_scope_camera.global_transform = camera.global_transform
		var zoom: float = maxf(1.0, effective_zoom())
		# 镜片若只占屏幕一小块，直接 fov/zoom 会让镜内每像素角度比屏幕大好几倍 ——
		# 看起来是被缩小成广角窗。开镜时枪已推到眼前（SCOPE_PULL_IN），
		# 这里按"镜片每像素角度"折算，让镜内物体正好比裸眼大 feel(=zoom) 倍。
		var vs: Vector2 = get_viewport().get_visible_rect().size
		# 主视野不再缩放（始终是腰射 fov），密度基准必须是真实 camera.fov：
		# 拿旧的举镜 fov 折算会让镜片随主视野一起缩小，有效倍率掉到 3.07 倍。
		var view_fov: float = maxf(1.0, camera.fov)
		var lens_px: float = _lens_radius_at(view_fov) * vs.y * 2.0
		var feel: float = zoom
		if lens_px > 4.0 and vs.y > 0.0:
			# Camera3D.fov 下限是 1°，再小会报 "p_fov < 1"。
			_scope_camera.fov = clampf(view_fov * lens_px / (vs.y * feel), 1.0, view_fov)
		else:
			_scope_camera.fov = view_fov / zoom
		_scope_camera.near = camera.near
		# 画中画相机只需要看清准星附近的目标，没必要跟着主相机渲到 1km 外：
		# 远处物体在镜内也就几个像素，收短 far 能少提交大量远景几何和阴影。
		_scope_camera.far = minf(camera.far, 400.0)
		# 主视口最后会对整张画面做一次 ACES 色调映射 + 辉光。如果 SubViewport 也走同一套，
		# 镜片里的画面会被二次 tonemap（发灰、对比度变低）和二次泛光。
		# 给倍镜相机复制一份环境并改成线性 tonemap、关掉辉光，主视口就只处理一次。
		if _scope_camera.environment == null:
			var world_env: Environment = get_world_3d().environment
			if world_env != null:
				var scope_env := world_env.duplicate() as Environment
				scope_env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
				scope_env.glow_enabled = false
				# 镜内只是屏幕中间那一小块画面，体积雾/SSAO/SSR 在这个尺寸下几乎看不出来；
				# 但环境是每台相机各自算的，主环境开着就等于第二台相机再付一遍全价。
				# 关掉这三项能砍掉开镜额外开销的大头（实测 2048 时约 2.4ms/帧）。
				scope_env.volumetric_fog_enabled = false
				scope_env.ssao_enabled = false
				scope_env.ssr_enabled = false
				_scope_camera.environment = scope_env
	elif _scope_viewport != null:
		_scope_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED


func _build_hand() -> void:
	hand = Node3D.new()
	hand.name = "Hand"

	# 这里只放「新弹匣」几何，不再造手掌/手指：那几块方块会和玩家自己的
	# FPHands 左手同时出现在画面里（"第三只手"）。hand 节点本身保留为
	# 换弹阶段的位置/姿态载体，Player 每帧读它的 transform 把同一只左手送过去。

	# 手上拿着的新弹匣。
	hand_mag = MeshInstance3D.new()
	var mag_mesh := BoxMesh.new()
	mag_mesh.size = Vector3(0.04, 0.14, 0.08)
	hand_mag.mesh = mag_mesh
	var metal := StandardMaterial3D.new()
	# 弹匣和枪身一样是深色金属：原来 metallic 0.7 + 浅底色，在阳光下会反成一块
	# 灰白积木，比枪身还抢眼。压暗并降金属度，让它融进枪身。
	metal.albedo_color = Color(0.07, 0.07, 0.075)
	metal.metallic = 0.35
	metal.roughness = 0.6
	hand_mag.material_override = metal
	hand_mag.position = Vector3(0, -0.03, 0.03)
	hand.add_child(hand_mag)

	# 放第 2 层（和枪身同层）：吃视角补光，亮度与枪一致；
	# 倍镜 SubViewport 相机本来就排除了这一层，不会把弹匣拍进镜片。
	for part in hand.get_children():
		if part is GeometryInstance3D:
			(part as GeometryInstance3D).layers = 2

	hand.visible = false
	add_child(hand)


## ease-out：起步快、到位稳。换弹的手如果用线性插值会像机械臂，加这个才有"人手"的减速感。
func _ease_out(t: float) -> float:
	return 1.0 - pow(1.0 - clampf(t, 0.0, 1.0), 3.0)


## 换弹枪身姿态（p = 归一化进度 0..1），返回 (下压位移, 滚转, 前后后坐)。
## 阶段划分：
##   0.00-0.15 枪身下沉并右转（准备）
##   0.15-0.30 旧弹匣掉落（弹匣节点由 _start_reload_mag_tween 的三段 Tween 负责）
##   0.30-0.55 新手从下方升到弹匣井
##   0.55-0.70 插入（手向上顶一下，弹匣出现）
##   0.70-0.85 枪身回正
##   0.85-1.00 拉栓 / 拍弹匣底（轻微后坐）
## 全程叠一个 sin 微动当"呼吸"，否则高压换弹动作会像被冻结。
func _reload_pose(p: float) -> Vector3:
	if def.shell_reload:
		# 霰弹枪逐发装填：不重置整段姿态，只保留呼吸和一点点装填顿挫。
		var breathe := sin(p * PI * 2.0)
		return Vector3(breathe * 0.006, breathe * 0.01, sin(p * PI) * 0.012)

	var dip_t := 0.0
	if p < 0.15:
		dip_t = _ease_out(p / 0.15)
	elif p < 0.70:
		dip_t = 1.0
	elif p < 0.85:
		dip_t = 1.0 - _ease_out((p - 0.70) / 0.15)

	var breathe_y := sin(p * PI * 6.0) * 0.004
	var breathe_roll := sin(p * PI * 3.0) * 0.012
	# 换弹时把枪抬起来，而不是沉下去：腰射锚点本来就低，弹匣井贴着屏幕下边缘，
	# 再往下沉的话换弹手整只手都在画面外 —— 玩家只会觉得"动作没做出来"。
	# 只用很轻的抬枪（4cm）：抬多了枪托（离相机才 0.26 米）会顶到画面中间，
	# 整把枪糊成一块黑面；不抬的话弹匣井贴着屏幕下沿，换弹手整只在画面外。
	var dip: float = 0.04 * dip_t + breathe_y
	var roll: float = -0.15 * dip_t + breathe_roll
	# 拉栓/拍弹匣：0.15 秒的标准换弹就是进度 0.85 → 0.925 这一段，
	# 和弹匣 Tween 的第三段同一个窗口，枪身顿一下就到位。
	var kick := 0.0
	var bolt_from: float = RELOAD_MAG_BOLT_START
	var bolt_span: float = RELOAD_MAG_BOLT_TIME / RELOAD_REF_TIME
	if p >= bolt_from and p <= bolt_from + bolt_span:
		kick = sin((p - bolt_from) / bolt_span * PI) * 0.05
	return Vector3(dip, roll, kick)


func _update_reload_hand() -> void:
	if hand == null or models.is_empty() or index < 0 or index >= models.size():
		return
	if not reloading:
		# 换弹被打断/结束时，三段 Tween 必须停掉，否则它会继续把弹匣往画面外拽。
		_kill_reload_tween()
		hand.visible = false
		_restore_mag()
		return

	var p: float = reload_progress()
	# 霰弹枪逐发装填：跳过下沉准备和末尾拉栓，只做 0.15-0.70 这一段，
	# 否则每装一发整把枪都会弹一下。
	var stage: float = p
	if def.shell_reload:
		stage = lerpf(0.15, 0.70, p)

	hand.visible = true

	# 换弹手不是"电梯"：从右下方斜插进弹匣井，托住新匣往上顶，
	# 入位后再下拍一下匣底。只有一条竖直轨迹、手腕不动的话，看起来像用方块推箱子。
	var hand_x := 0.16
	var hand_y := -0.62
	var hand_z := 0.02
	var hand_rx := 0.0
	var hand_rz := -0.45
	var show_new_mag := false
	if stage < 0.30:
		# 准备阶段：手在画面右下待命，掌心朝外，等旧弹匣掉下去。
		pass
	elif stage < 0.55:
		# 取匣上顶：从右下斜插到井口，同时翻腕把掌心转成朝上托住弹匣。
		var rise := _ease_out((stage - 0.30) / 0.25)
		hand_x = lerpf(0.16, 0.01, rise)
		hand_y = lerpf(-0.62, -0.13, rise)
		hand_z = lerpf(0.02, -0.01, rise)
		hand_rz = lerpf(-0.45, 0.0, rise)
		hand_rx = lerpf(0.0, 0.5, rise)
		show_new_mag = stage > 0.36
	elif stage < 0.70:
		# 顶匣入位：掌根往上顶一下，手腕再翻一点；弹匣由三段 Tween 同时送到底。
		var push := clampf((stage - 0.55) / 0.15, 0.0, 1.0)
		var lift := sin(push * PI)
		hand_x = 0.01
		hand_y = -0.13 + lift * 0.038
		hand_z = -0.01 - lift * 0.01
		hand_rx = 0.5 + lift * 0.12
		hand_rz = 0.0
	elif stage < 0.86:
		# 拍匣底：掌根下拍一下再弹回 —— 这是"装好了"的那一下，比一直托着可信得多。
		var tap := (stage - 0.70) / 0.16
		hand_x = 0.01
		hand_y = -0.13 - sin(tap * PI) * 0.045
		hand_z = -0.02
		hand_rx = lerpf(0.5, 0.12, tap)
		hand_rz = lerpf(0.0, -0.15, tap)
	else:
		# 收手：退回右下，翻腕还原。
		var lower := _ease_out((stage - 0.86) / 0.14)
		hand_x = lerpf(0.01, 0.16, lower)
		hand_y = lerpf(-0.13, -0.62, lower)
		hand_z = lerpf(-0.02, 0.02, lower)
		hand_rx = lerpf(0.12, 0.0, lower)
		hand_rz = lerpf(-0.15, -0.45, lower)

	# 霰弹枪逐发装填：最后 15% 单独快速收手，否则装填结束瞬间手会原地消失。
	if def.shell_reload and p > 0.85:
		var back := clampf((p - 0.85) / 0.15, 0.0, 1.0)
		hand_y = lerpf(hand_y, -0.62, back)

	hand.position = Vector3(hand_x, hand_y, hand_z)
	hand.rotation = Vector3(hand_rx, 0.0, hand_rz)
	hand_mag.visible = show_new_mag


# ================================================================ 换弹三段 Tween
# 弹匣不再逐帧算，改成一条 Tween 时间线，三段时长按 2.0 秒标准换弹标定后等比缩放：
#   阶段 1  旧弹匣下落 0.15m 并淡出            0.25s
#   阶段 2  新弹匣从井口下方 3cm 被顶上去       0.30s
#   阶段 3  拍匣底（顶起 3mm 再落位）           0.15s
# 三段合计只占换弹时长的 0.925，换弹总时长完全由 _reload_duration() 决定，
# 动画只是"填满"这段时间，绝不会反过来把换弹时间缩短。

func _current_mag_node() -> MeshInstance3D:
	if models.is_empty() or index < 0 or index >= models.size():
		return null
	return models[index].get_node_or_null("Mag") as MeshInstance3D


func _reload_mag_valid() -> bool:
	return _reload_mag != null and is_instance_valid(_reload_mag) \
		and _reload_mag.is_inside_tree()


## Tween 用：把弹匣挪到 base_y + offset。
func _set_reload_mag_offset(offset: float) -> void:
	if not _reload_mag_valid():
		return
	_reload_mag.position.y = _reload_mag_base_y + offset


## Tween 用：淡出淡入都走 _set_mag_alpha，透明度与 depth_draw_mode 的处理保持原样。
func _fade_reload_mag(alpha: float) -> void:
	if not _reload_mag_valid():
		return
	_set_mag_alpha(_reload_mag, clampf(alpha, 0.0, 1.0))


func _hide_reload_mag() -> void:
	if _reload_mag_valid():
		_reload_mag.visible = false


func _show_reload_mag() -> void:
	if not _reload_mag_valid():
		return
	_reload_mag.visible = true
	_set_mag_alpha(_reload_mag, 1.0)


func _kill_reload_tween() -> void:
	if _reload_tween != null:
		if _reload_tween.is_valid():
			_reload_tween.kill()
		_reload_tween = null


func _start_reload_mag_tween() -> void:
	_kill_reload_tween()
	if def == null or def.shell_reload:
		# 管式装填没有可拆的弹匣节点，弹匣动画整段跳过。
		return
	var mag := _current_mag_node()
	if mag == null:
		return
	_reload_mag = mag
	_reload_mag_base_y = float(mag.get_meta("base_y", mag.position.y))
	var d: float = _reload_duration()
	if d <= 0.01:
		return

	# 秒数按 2.0 秒标准换弹标定；换弹越长，每段等比拉长，比例保持不变。
	var k: float = d / RELOAD_REF_TIME
	var drop_t: float = RELOAD_MAG_DROP_TIME * k
	var insert_t: float = RELOAD_MAG_INSERT_TIME * k
	var bolt_t: float = RELOAD_MAG_BOLT_TIME * k
	var drop_at: float = RELOAD_MAG_DROP_START * d
	var insert_at: float = RELOAD_MAG_INSERT_START * d
	var bolt_at: float = RELOAD_MAG_BOLT_START * d

	# 上一次换弹被打断时可能留下残值，先把弹匣归位再开始。
	mag.visible = true
	_reload_mag.position.y = _reload_mag_base_y
	_set_mag_alpha(mag, 1.0)

	var tw := create_tween()
	# 准备段：手还在画面下方，弹匣留在井里。
	tw.tween_interval(drop_at)
	# 阶段 1：旧弹匣下落并淡出（位移与淡出并行）。
	tw.tween_method(_set_reload_mag_offset, 0.0, -RELOAD_MAG_DROP, drop_t) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.parallel().tween_method(_fade_reload_mag, 1.0, 0.0, drop_t)
	tw.tween_callback(_hide_reload_mag)
	# 空窗：手带着新匣从下方上来，弹匣节点保持隐藏。
	tw.tween_interval(maxf(0.0, insert_at - drop_at - drop_t))
	# 阶段 2：新弹匣从井口下方 3cm 被顶进弹匣井。
	tw.tween_callback(_show_reload_mag)
	tw.tween_method(_set_reload_mag_offset, -RELOAD_MAG_INSERT, 0.0, insert_t) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	# 阶段 3：拍匣底 —— 先被顶起 3mm，再落回井里。
	tw.tween_interval(maxf(0.0, bolt_at - insert_at - insert_t))
	tw.tween_method(_set_reload_mag_offset, 0.0, RELOAD_MAG_SLAP, bolt_t * 0.45) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tw.tween_method(_set_reload_mag_offset, RELOAD_MAG_SLAP, 0.0, bolt_t * 0.55) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	_reload_tween = tw


## 弹匣淡出。枪模材质是 WeaponModel 里所有枪共用的静态缓存，
## 直接改共享材质的 alpha 会让别的枪一起变透明，所以第一次改的时候复制一份。
##
## 恢复时必须连 transparency 一起关掉：只把 alpha 抬回 1.0、留着 TRANSPARENCY_ALPHA，
## 弹匣会一直留在透明通道里 —— Forward+ 的透明材质不写深度、按物体整体排序，
## 于是弹匣会"看见自己的背面"，逆光时天空从匣壁透出来，看起来就是一块薄板。
## （这是换弹一次之后就永久生效的，玩家报的"弹匣像被压扁成板"正是它。）
func _set_mag_alpha(mag_node: MeshInstance3D, alpha: float) -> void:
	if alpha >= 1.0:
		if mag_node.has_meta("reload_mat"):
			var orig = mag_node.get_meta("reload_mat_orig", null)
			mag_node.material_override = orig if orig is Material else null
			if mag_node.has_meta("reload_mat_surf_orig"):
				var surf_orig: Array = mag_node.get_meta("reload_mat_surf_orig")
				for i in surf_orig.size():
					mag_node.set_surface_override_material(i, surf_orig[i])
				mag_node.remove_meta("reload_mat_surf_orig")
			mag_node.remove_meta("reload_mat")
			mag_node.remove_meta("reload_mat_orig")
		return
	# GLB 枪的弹匣没有 material_override（材质是按面给的），以前这里直接 return，
	# 换弹时弹匣就没有淡出。现在按面处理；整节点覆盖材质存在时仍然优先。
	var whole := mag_node.material_override
	var use_whole := whole is StandardMaterial3D
	var targets: Array = []
	if use_whole:
		targets.append(whole)
	elif mag_node.mesh != null:
		for i in mag_node.mesh.get_surface_count():
			var sm := mag_node.get_surface_override_material(i)
			if sm == null:
				sm = mag_node.mesh.surface_get_material(i)
			if sm is StandardMaterial3D:
				targets.append(sm)
	if targets.is_empty():
		return
	if not mag_node.has_meta("reload_mat"):
		mag_node.set_meta("reload_mat_orig", whole)
		if not use_whole:
			var saved: Array = []
			for i in mag_node.mesh.get_surface_count():
				saved.append(mag_node.get_surface_override_material(i))
			mag_node.set_meta("reload_mat_surf_orig", saved)
		var faded: Array = []
		for src: StandardMaterial3D in targets:
			var mat := src.duplicate() as StandardMaterial3D
			mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			# 淡出期间也写深度：弹匣是实体，写深度才能压住自己的背面，
			# 否则半透明的匣体会和匣壁背面互相穿插，同样读成"薄片"。
			mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_ALWAYS
			faded.append(mat)
		if use_whole:
			mag_node.material_override = faded[0]
		else:
			var k := 0
			for i in mag_node.mesh.get_surface_count():
				var cur := mag_node.get_surface_override_material(i)
				if cur == null:
					cur = mag_node.mesh.surface_get_material(i)
				if cur is StandardMaterial3D:
					mag_node.set_surface_override_material(i, faded[k])
					k += 1
		mag_node.set_meta("reload_mat", true)
	_apply_mag_alpha(mag_node, alpha)


## 把当前生效的弹匣材质（整节点覆盖或按面覆盖）改成指定透明度。
func _apply_mag_alpha(mag_node: MeshInstance3D, alpha: float) -> void:
	var whole := mag_node.material_override
	if whole is StandardMaterial3D:
		_set_mat_alpha(whole, alpha)
		return
	if mag_node.mesh == null:
		return
	for i in mag_node.mesh.get_surface_count():
		var sm := mag_node.get_surface_override_material(i)
		if sm is StandardMaterial3D:
			_set_mat_alpha(sm, alpha)


func _set_mat_alpha(mat: StandardMaterial3D, alpha: float) -> void:
	var color := mat.albedo_color
	color.a = alpha
	mat.albedo_color = color


func _restore_mag() -> void:
	if models.is_empty() or index < 0 or index >= models.size():
		return
	var mag_node := models[index].get_node_or_null("Mag") as MeshInstance3D
	if mag_node != null:
		mag_node.visible = true
		mag_node.position.y = float(mag_node.get_meta("base_y", -0.1))
		_set_mag_alpha(mag_node, 1.0)


## 切枪/重置时把当前武器的倍镜状态恢复干净：
## 停掉 SubViewport，隐藏目镜镜片，并把开镜期间隐藏的枪身部件放回来。
func _clear_scope_state() -> void:
	if _scope_viewport != null and is_instance_valid(_scope_viewport):
		_scope_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	if _scope_hidden and index >= 0 and index < models.size():
		for child in models[index].get_children():
			var node := child as Node3D
			if node == null:
				continue
			# scope_view 只有在开镜时显示，其余部件恢复可见。
			node.visible = not node.has_meta("scope_view")
	_scope_hidden = false


func set_aiming(value: bool) -> void:
	# 头戴热成像仪罩住眼睛时只能用机瞄：佩戴热像设备时任何倍镜/红点都不许 ADS，
	# 否则会出现"热像全屏 + 镜片白盘"这种不存在的观感。热成像棱镜是枪上瞄具，不受限制。
	if value and GameState.optic_device == "thermal" and not Optics.is_thermal(def.optic):
		_ads = false
		return
	_ads = value


func is_aiming() -> bool:
	return _ads_blend > 0.6


func ads_blend() -> float:
	return _ads_blend


func current_optic() -> String:
	return def.optic


## 旧名保留：其它调用点可能还在用 current_sight()，语义已换成 optic id。
func current_sight() -> String:
	return def.optic


## 当前枪口到相机的名义前伸距离：枪型枪管越长，越早顶墙。
func _wall_reach() -> float:
	if def == null:
		return 1.2
	var muzzle_z := 0.55
	match def.model_style:
		"smg":
			muzzle_z = 0.32
		"shotgun":
			muzzle_z = 0.58
		"sniper":
			muzzle_z = 0.75
		"pistol":
			muzzle_z = 0.17
		"lmg":
			muzzle_z = 0.70
	var reach := absf(def.hip_pos.z) + muzzle_z * def.model_len + 0.12
	# 枪管配件也参与贴墙判定：加长管更早顶墙，短管更晚。
	var barrel := GameState.get_attachment(def.id, "barrel")
	if barrel == "barrel_long":
		reach += 0.18
	elif barrel == "barrel_short":
		reach -= 0.16
	return clampf(reach, 0.45, 2.2)


## 5 条射线覆盖枪管和枪身四周；任何一条少于可达距离就算收枪。
func _probe_wall() -> void:
	if camera == null or player == null:
		_wall_penetration = 0.0
		_wall_blocked = false
		return
	var reach := _wall_reach()
	var space := player.get_world_3d().direct_space_state
	var ray_from := camera.global_position
	var forward := -camera.global_basis.z
	var cam_side := camera.global_basis.x
	var cam_up := camera.global_basis.y
	var ray_dirs: Array[Vector3] = [
		forward,
		(forward + cam_up * 0.35).normalized(),
		(forward - cam_up * 0.35).normalized(),
		(forward - cam_side * 0.35).normalized(),
		(forward + cam_side * 0.35).normalized(),
	]
	var nearest := reach
	for dir: Vector3 in ray_dirs:
		var query := PhysicsRayQueryParameters3D.create(ray_from, ray_from + dir * reach, 1)
		query.exclude = [player.get_rid()]
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			nearest = minf(nearest, ray_from.distance_to(hit.position))
	_wall_penetration = clampf(1.0 - nearest / reach, 0.0, 1.0)
	_wall_blocked = _wall_penetration > 0.01


## 开火前的门禁：贴墙、冲刺、双手被占、掏出中、冷却、换弹、换镜、治疗与止血带锁定
## 都在这里挡下；弹匣空则放空枪音并自动换弹，否则交给 _fire。
## 只做判断，不扣弹药也不推进冷却；真正的扣弹、散布与命中判定都在 _fire 里。
func try_fire() -> void:
	# 每帧探测之外，真正开火前再探一次：玩家先按开火、后跑 _process 的那一帧也不能漏。
	_probe_wall()
	if _wall_blocked:
		return
	# 冲刺时枪是斜举着的、双手在摆，这一段完全不能开火。
	# 判据用玩家的冲刺意图（is_sprinting）再叠加"真的在跑"：贴墙按住 shift 原地蹭时
	# 意图为真但速度接近 0，这时不应该被锁枪（用户反馈"冲刺后有时候打不出子弹"）。
	if player != null and player.is_sprinting() \
			and Vector3(player.velocity.x, 0.0, player.velocity.z).length() > 1.5:
		return
	# 举盾、握钳、举测距仪时双手被占：第二层防护，玩家侧 _update_body_pose 已经拦过一次，
	# 这里再挡是为了让 AI/脚本直接调 try_fire 的路径也打不出子弹。
	if player != null:
		var gear: Variant = player.get("equipment")
		if gear != null and gear.blocks_fire():
			return
		# 建造模式：左键是放置读条，不能同时开枪。
		var dep: Variant = player.get("deployer")
		if dep != null and bool(dep.get("build_mode")):
			return
	if _drawing:
		return
	if not def.automatic and _fire_timer > 0.0:
		return
	if _fire_timer > 0.0:
		return
	if reloading:
		return
	# 换镜时双手都在镜座上，不能同时开枪。
	if _optic_swap_active:
		return
	# 治疗过程中不能开火；用 get() 是因为 healing 字段由另一个模块加，
	# 直接访问会在字段还没落地时导致整个脚本解析/运行报错。
	if player != null and player.get("healing") == true:
		return
	# 止血带锁着肢体时同样端不起枪：4 秒内不能开火（换弹仍可进行）。
	if player != null and player.get("limb_lock") != null and float(player.get("limb_lock")) > 0.0:
		return

	if ammo <= 0:
		Sfx.play("empty", -14)
		_fire_timer = 0.2
		start_reload()
		return

	_fire()


## 每发子弹的体力消耗：基础值 × 所有槽位的 stamina_mult。
## 制退器把反冲导向侧面和后方，枪身不再吸收那么多，扣的是射手的体力。
func shot_stamina_cost() -> float:
	# 巨口径后坐全靠人扛：ASH-12 每发 1.8 点，打空一匣十发就掉 18 点体力。
	var base := 0.5
	if def != null and def.id == "ash12":
		base = 1.8
	return base * _attachment_mult("stamina_mult")


## 配件数值倍率：遍历当前武器已装的配件，把所有同名字段乘起来。
## 每次开火/换弹实时算，改装后立即生效，不需要重建武器。
## 配件带来的额外人机工效惩罚（加法累计，弹匣最重）。
## 与 Loadout.ergo_mult()（负重/装备）是两套来源：这里扣的是“枪上挂了东西”。
func _attachment_ergo_penalty() -> float:
	var loss := 0.0
	for slot in ["muzzle", "optic", "grip", "mag", "stock", "light", "barrel"]:
		var aid: String = GameState.get_attachment(def.id, slot)
		if aid == "":
			continue
		for a in Items.attachments_for_slot(slot):
			if String(a.get("id", "")) == aid:
				loss += float(a.get("ergo_penalty", 0.0))
				break
	return loss


func _attachment_ergo_mult() -> float:
	return clampf(1.0 - _attachment_ergo_penalty(), 0.55, 1.0)


func _attachment_mult(field: String) -> float:
	var total := 1.0
	# optic 不在这里：换镜要重建模型，由 refresh_optic() 单独处理。
	for slot in ["muzzle", "grip", "mag", "stock", "light", "barrel"]:
		var aid: String = GameState.get_attachment(def.id, slot)
		if aid == "":
			continue
		for a in Items.attachments_for_slot(slot):
			if String(a.get("id", "")) == aid:
				if a.has(field):
					total *= float(a[field])
				break
	return total


## 指定枪的弹匣容量：按该枪 mag 槽里实际装备的弹匣配件计算。
## 霰弹枪是管式装填、不能装 mag 配件，容量恒为出厂 mag_size；
## 旧存档塞进来的不兼容配件（如栓动枪上的扩容匣）按标准匣处理。
func _mag_capacity_for(d: WeaponDef) -> int:
	if d == null:
		return 1
	if d.shell_reload:
		return maxi(1, d.mag_size)
	var aid: String = GameState.get_attachment(d.id, "mag")
	if aid != "" and Items.attachment_allowed(aid, d.id, "mag"):
		return Items.mag_capacity(aid, d.caliber_id, d.mag_size)
	return maxi(1, d.mag_size)


## 当前手持武器的弹匣容量。
func _mag_capacity() -> int:
	return _mag_capacity_for(def)


func _reload_duration() -> float:
	var base := def.reload_time * _attachment_mult("reload_mult")
	# 弹匣越大压弹越久：30 发约 ×1.05、60 发 ×1.25、100 发弹链 ×1.52。
	# 霰弹枪逐发装填，单发时间不随容量变化。
	if def.shell_reload:
		return base
	return base * (0.85 + clampf(float(_mag_capacity()), 5.0, 120.0) / 150.0)


## 手伤惩罚倍率：0 档无惩罚，半伤/归零按 severity 线性放大到 max_bonus。
func _arm_penalty(max_bonus: float) -> float:
	if player == null or not player.has_method("arm_severity"):
		return 1.0
	return 1.0 + max_bonus * float(player.arm_severity())


## 这一发用的是哪个弹种：优先当前装填弹匣里的真实弹种（弹匣是物品，能装不同弹），
## 其次枪械出厂弹种；霰弹枪没有弹匣对象，走枪内备弹的弹种。
## 以前这里读 GameState.player_loadout.ammo_type 这个全局值，部署时被最后一个槽位覆盖，
## 带两把不同口径的枪时只有一种弹药的倍率/穿甲生效。
func _active_ammo_type() -> String:
	if not def.shell_reload and loaded_mag_index >= 0 and loaded_mag_index < mags.size():
		var mag_ammo := Items.canonical_ammo_id(String(mags[loaded_mag_index].get("ammo_id", "")))
		if mag_ammo != "":
			return mag_ammo
	if def.ammo_id != "":
		return Items.canonical_ammo_id(def.ammo_id)
	return String(GameState.player_loadout.ammo_type)


func _fire() -> void:
	# 倒地后枪已经从手里滑出去了，不能再开火。
	if player != null and player.get("downed"):
		return
	# 每日任务词条：登记这一枪用的枪位和射击瞬间的移动状态。
	# 击杀发生在之后某一帧，结算时只能读"最近一次开火"的记录。
	if def != null:
		GameState.daily_shot_pistol = def.slot == "sidearm"
	# 没打中的这一发按"不够远"算，别把上一次的距离带到下一次结算。
	GameState.daily_shot_distance = -1.0
	if player != null:
		var move_speed := Vector2(player.velocity.x, player.velocity.z).length()
		GameState.daily_shot_moving = move_speed > 2.0
	if not GameState.test_infinite_ammo:
		ammo -= 1
		# 当前弹匣是真实对象：打掉一发就同步回匣里，背包里看到的余弹跟着变。
		if not def.shell_reload and loaded_mag_index >= 0 and loaded_mag_index < mags.size():
			mags[loaded_mag_index]["rounds"] = ammo
			_sync_reserve()
	# 每发都消耗一点体力：重型枪托能压掉一部分，制退器这类反冲大的枪口则加倍。
	if player != null and player.has_method("drain_stamina"):
		player.drain_stamina(shot_stamina_cost())
	_fire_timer = def.fire_interval
	# 开火手感：大口径/高后坐给重一点的振，其余按普通枪振。
	# 重武器（大口径、霰弹）给更强的震；不按型号再维护一张表，也避免引用已删除的后坐字段。
	var heavy_shot: bool = def.damage >= 80.0 or def.pellets > 1
	GamepadSupport.pulse("shot_heavy" if heavy_shot else "shot")

	# 连发累积：前 5 发按基础后坐，第 6 发起每发额外 +15%（上限 +75%）。
	# 停火 0.4 秒后在 _process 里归零，连点单发不会吃到累积惩罚。
	_burst_shots += 1
	_burst_idle = 0.0
	if _burst_shots > BURST_FREE_SHOTS:
		_recoil_streak = minf(_recoil_streak + BURST_STEP, BURST_MAX)

	# 弹种跟当前弹匣走，见 _active_ammo_type()。热弹/重弹（伤害倍率高）冲量更大，
	# 按 sqrt(伤害倍率) 折算成冲量倍率，再以 0.8 次幂作用到抬枪角上。
	var ammo_type: String = _active_ammo_type()
	var ammo_mult: float = sqrt(maxf(Loadout.ammo_damage_mult(ammo_type), 0.25))
	# 手臂失力时整把枪往上跳：归零档后坐 ×1.35。
	var recoil_mult: float = _attachment_mult("recoil_mult") * (1.0 + _recoil_streak) * _arm_penalty(0.35)
	# 真实后坐力：弹头动量 → 自由后坐能量 → 抬枪角（scripts/weapons/recoil_model.gd）。
	# 腰射没有枪托抵肩，枪口抬得更多；举镜抵肩贴腮，抬枪被压掉一小截。
	# 同一个姿态系数也乘到枪模视觉后推上，否则腰射只是镜头跳、枪模不顶，观感是断的。
	var stance: float = RecoilModel.stance_gain(is_aiming())
	var pitch_rad: float = deg_to_rad(RecoilModel.pitch_deg(def, ammo_mult) * stance * recoil_mult)
	var vis: float = RecoilModel.visual_kick(def, ammo_mult) * recoil_mult * stance
	_recoil += vis
	# 弹簧后推的冲量：和射速/后坐力挂钩，连发时枪身被连续顶住、松手后弹回。
	_recoil_vel += vis * 4.0
	# 枪机后坐：模型局部沿枪身后方顶出 1.5cm，0.06 秒回弹。
	# 这是纯视觉的往复运动，不参与弹道、射速、后坐数值。
	_bolt_timer = BOLT_RECOVER
	# 亚音速弹没有超音速爆音，枪口噪声压 6dB；其它弹种按原音量播放。
	# 音量按枪械类别取（狙击/霰弹比冲锋枪响），别再写死 -7。
	# noise_mult 是消音器/制退器的响度倍率，换成 dB 叠在基础音量上。
	var sfx_id: String = _sfx_for(def)
	var gun_db: float = Sfx.gunshot_volume(sfx_id) + Loadout.ammo_sound_db(ammo_type)
	var noise_mult: float = _attachment_mult("noise_mult")
	var suppressed := is_suppressed()
	if suppressed:
		# 装消音器时放的是消音器实录，本身已经比原枪轻一截，
		# 这里不再叠 20log(noise_mult)，否则会变成"枪没响"。
		pass
	elif noise_mult < 1.0:
		gun_db += linear_to_db(maxf(noise_mult, 0.05))
	Sfx.play_shot(sfx_id, gun_db, randf_range(0.94, 1.06), suppressed)
	# 联机：把这一发的枪口位置和方向播出去，别人那边才有枪声、破空声和弹着特效。
	if Net.online():
		var shot_origin: Vector3 = camera.global_position if camera != null else player.global_position
		var shot_dir: Vector3 = -camera.global_transform.basis.z if camera != null else Vector3.FORWARD
		Net.report_remote_shot(shot_origin, shot_dir.normalized(), sfx_id, suppressed)
	# 每发抛一个壳。霰弹枪 9 颗弹丸共用一次击发，也只抛一个。
	_eject_shell()
	fired.emit()

	if player.has_method("add_recoil"):
		player.add_recoil(pitch_rad + randf() * 0.004, RecoilModel.yaw_ratio(def))
	# 枪口跳动不规律：镜头水平方向由 add_recoil 内部随机甩，这里再给枪模
	# 一个 ±30% 的横向跳动，两层叠加才像真实枪口乱跳而不是只往上爬。
	# 枪模的横向跳动按抬枪角的 0.3 倍算：模型甩动比镜头小而快，直接套镜头幅度会像在甩棍。
	_sway.x += randf_range(-0.3, 0.3) * vis * 0.3

	var space := player.get_world_3d().direct_space_state
	var from := camera.global_position
	# 曳光弹从真实枪管末端出发，命中判定仍以准星为准。
	var muzzle_node := models[index].get_node_or_null("Muzzle")
	var muzzle: Vector3 = muzzle_node.global_position if muzzle_node != null else from - camera.global_basis.z * 0.6
	# 曳光弹种每发都带曳光；普通弹按 1/3 混装，模拟真实弹链里的曳光弹比例。
	var is_tracer_ammo: bool = Loadout.ammo_is_tracer(ammo_type)
	# 枪口焰每次击发都有，和弹丸数无关（霰弹枪也只闪一次）。
	_spawn_muzzle_flash(muzzle)
	# 热像棱镜开镜时，每发把镜片里的热像冲白 0.7 秒（玩家自己的视野不受影响）。
	if is_scoped() and Optics.is_thermal(def.optic):
		_scope_flash = 1.0
	var spread: float = def.spread_ads if is_aiming() else def.spread_hip
	spread *= _attachment_mult("spread_mult")
	if not is_aiming():
		spread *= _attachment_mult("spread_hip_mult")

	# 移动开火惩罚：站定最稳、走路次之、冲刺最散（最多 ×2.7）。
	# 以前跑着扫射和站桩一样准，"边跑边打"没有代价，掩体和站位的价值被抹平。
	# 分两段：3.2 m/s 以内按走路线性给到 ×1.55；超过 3.2 再按 3 米行程叠到 ×1.75，
	# 冲刺（6.2 m/s 以上）总惩罚约 ×2.7，跑着泼水基本只能压枪线不能点人。
	if player != null and player is CharacterBody3D:
		var v := (player as CharacterBody3D).velocity
		var move_speed := Vector2(v.x, v.z).length()
		if move_speed > 0.6:
			var walk_t := clampf(move_speed / 3.2, 0.0, 1.0)
			var run_t := clampf((move_speed - 3.2) / 3.0, 0.0, 1.0)
			spread *= lerpf(1.12, 1.55, walk_t) * lerpf(1.0, 1.75, run_t)

	# 首发更准、连发逐步扩散：前 5 发 ×0.85，之后每多一发 +4%，上限 ×1.4。
	# 这样"点射"和"按住泼水"是两种有代价的打法，而不是只有按住不放一种。
	var shot_index := maxi(0, _burst_shots - 1)
	if shot_index < BURST_FREE_SHOTS:
		spread *= 0.85
	else:
		spread *= minf(1.0 + float(shot_index - BURST_FREE_SHOTS + 1) * 0.04, 1.4)

	# 体力不足时枪口稳不住，散布最多放大 60%。
	# 体力 ≥ 40% 不惩罚，0% 时散布 ×1.6。
	if player != null and player.has_method("stamina_ratio"):
		var ratio: float = float(player.stamina_ratio())
		spread *= 1.0 + (1.0 - clampf(ratio / 0.4, 0.0, 1.0)) * 0.6

	# 疼痛超过 40 后准度逐渐恶化，满疼痛再放大 35%。
	# 用 Variant 中转并判类型：pain 字段可能还没由另一个模块加上，
	# 直接 float(null) 会抛错，所以先确认是数字再转。
	if player != null:
		var raw_pain: Variant = player.get("pain")
		if raw_pain is float or raw_pain is int:
			var pain := float(raw_pain)
			if pain > 40.0:
				spread *= 1.0 + clampf((pain - 40.0) / 60.0, 0.0, 1.0) * 0.35

	# 手部失力后更难压住枪：归零档散布 ×1.3。
	spread *= _arm_penalty(0.3)

	# 被火力压制时枪口发飘：压制满值散布 ×2.2，逼玩家先找掩护再还击。
	if player != null:
		var raw_suppress: Variant = player.get("suppression")
		if raw_suppress is float or raw_suppress is int:
			spread *= 1.0 + clampf(float(raw_suppress) / 100.0, 0.0, 1.0) * 1.2

	# 独头弹这类弹种会覆盖弹丸数（M870 默认 9 颗，装独头弹只打 1 颗）。
	var pellets: int = Loadout.ammo_pellets(ammo_type, def.pellets)
	for i in pellets:
		var dir := -camera.global_basis.z
		dir = dir.rotated(Vector3.UP, randf_range(-spread, spread))
		dir = dir.rotated(camera.global_basis.x, randf_range(-spread, spread))
		# 弹道按抛物线逐段推进：先积分速度再射线，命中点本身就是下坠后的位置。
		GameState.career_bump("shots", 1)
		var traced := _trace_bullet(space, from, dir, def.max_range)
		var hit: Dictionary = traced["hit"]
		var end_pos: Vector3 = traced["end"]
		if not hit.is_empty():
			end_pos = hit.position
			# 每日任务「冷枪」词条：记这一发到命中点的距离，爆头和击杀都要读。
			GameState.daily_shot_distance = from.distance_to(hit.position)
			GameState.career_bump("hits", 1)
			var collider = hit.collider
			# 命中特效的类型：这一发按"打到了什么"标好，命中后统一交给 HitFx.impact。
			var impact_kind := ""
			if collider != null and collider.has_method("take_damage"):
				var armor_part := Loadout.resolve_part(hit.position, collider)
				var blocked := false

				# 护甲按概率整发挡下，不是减伤。
				if collider.has_method("get_loadout"):
					var target_loadout = collider.get_loadout()
					if target_loadout.covers(armor_part):
						if randf() < Loadout.block_chance(target_loadout.level_for(armor_part), ammo_type):
							blocked = true

				# 四层叠加：口径基础伤害 × 弹药类型倍率 × 枪管长度倍率，
				# 再乘每把枪标定 TTK 用的 damage_scale（目标发数见 WeaponDefs 顶部），
				# 最后按这一发沿弹道飞过的距离做存能衰减（ballistics.gd）。
				# def.damage 不参与实战计算，它只是给部署台展示的基准值。
				# 挡下时也要算：训练场真人靶拿这份"理论伤害"扣插板耐久（和敌人同源）。
				var dmg: float = Items.caliber_damage(def.caliber_id) \
					* Loadout.ammo_damage_mult(ammo_type) \
					* _attachment_mult("damage_mult") \
					* def.damage_scale \
					* Ballistics.distance_mult(def.caliber_id, ammo_type, float(traced["distance"]))

				if blocked:
					var blocked_part := _hit_part(collider, hit.position)
					# 挡在头上算头盔（火花更白、音高更脆），挡在躯干/侧板算插板。
					impact_kind = "helmet" if _wears_helmet(collider, blocked_part) else "armor"
					if collider.has_method("take_range_hit"):
						# 训练场真人靶：不扣血，按精确部位记插板耐久/面罩裂痕并飘"挡下"。
						collider.take_range_hit(dmg, blocked_part, armor_part, dir, ammo_type, true)
					elif collider.has_method("take_hit"):
						# 打在插板上不扣血，但必须惊动目标：旧版这里什么都不做，
						# 敌人穿着甲被扫一梭子还在原地巡逻，看起来像"打不动"。
						collider.take_hit(0.0, blocked_part, dir)
				else:
					# 训练靶也吃上面这条命中点判定，但它没有部位系统：不给它算爆头倍率，
					# 否则在靶场就能把清剿的「爆头」任务刷满。
					if _hit_part(collider, hit.position) == "head" \
							and not collider.is_in_group("training_targets"):
						dmg *= HEADSHOT_MULT
						GameState.daily.report("headshots", 1, GameState._daily_ctx())
						GameState.career_bump("headshots", 1)
					if collider.has_method("take_hit"):
						var part := _hit_part(collider, hit.position)
						# 头部被护甲覆盖时算头盔，其余算肉体 —— 只影响特效类型，不影响伤害。
						impact_kind = "helmet" if _wears_helmet(collider, part) else "flesh"
						if collider.has_method("take_range_hit"):
							# 训练场真人靶：和敌人同一套护甲/伤害/部位倍率，血尽才倒；
							# 靶子内部按 head 2.5 / arms 0.75 / legs 0.65 结算并飘伤害数字。
							collider.take_range_hit(dmg, part, armor_part, dir, ammo_type, false)
							_spawn_blood(hit.position, dir)
						else:
							# 替身需要精确的插板部位（chest/back/...）才能正确挡弹；
							# 旧目标没有这个方法时仍走原来的粗部位。
							if collider.has_method("take_hit_with_armor_part"):
								# 第五个参数是这一发真实弹种（受击端按它算穿甲概率）；
								# 第四个参数传弹道来向：盾牌用它判断正面锥角。
								collider.take_hit_with_armor_part(dmg, part, armor_part, dir, ammo_type)
							elif collider is Player:
								collider.take_hit(dmg, part, ammo_type, "", dir)
							else:
								collider.take_hit(dmg, part)
							_spawn_blood(hit.position, dir)
					else:
						# 训练靶这类静态目标没有部位系统，但要靠命中点判爆头/判距离；
						# 有 take_damage_at 就把命中点交过去，老目标还是只收伤害。
						if collider.has_method("take_damage_at"):
							collider.take_damage_at(dmg, hit.position)
						else:
							collider.take_damage(dmg)
						# 玻璃可打碎、可伤害，但表面材质是玻璃而不是混凝土；钢靶给金属火花。
						if collider is BreakableGlass:
							impact_kind = "glass"
						elif collider.is_in_group("training_targets"):
							impact_kind = "metal"
						else:
							impact_kind = "concrete"
			else:
				# 非伤害目标（墙/地面/家具）：留弹孔和灰尘；命中敌人走上面的血雾。
				impact_kind = _surface_kind(collider)
				HitFx.bullet_hole(hit.position, hit.normal, impact_kind)
				# 弹着点附近的敌人会被近距离落弹压住，即使这一发没打中。
				_suppress_near(hit.position)
			# P1 命中特效的唯一入口。用 call() 而不是直接调用，
			# 这样 HitFx 还没实现 impact 时也不会抛错（has_method 已经挡了一层）。
			if impact_kind != "" and HitFx.has_method("impact"):
				HitFx.call("impact", impact_kind, hit.position, hit.normal)

		# 霰弹枪 9 颗弹丸共用一次击发，只给第一颗画曳光：
		# 九条光段同时飞出去会像一把发光的扫帚，反而看不出是霰弹。
		if pellets <= 1 or i == 0:
			# 真实弹链每 3-5 发才混一颗曳光弹，全发曳光就是激光枪。
			# 玩家专门装的曳光弹种则每发都有，否则这个弹种就失去意义。
			if is_tracer_ammo or randf() < 0.34:
				_spawn_tracer(muzzle, end_pos, is_tracer_ammo)

	ammo_changed.emit()


## 这一发子弹的枪口初速（米/秒）：直接取口径表里的实测初速。
## 弹种（轻弹/重弹/亚音速）只影响伤害与音量，不单独改初速，避免两套数据打架。
func muzzle_speed() -> float:
	if def == null:
		return BULLET_DEFAULT_SPEED
	var c: Dictionary = RecoilModel.cartridge(def)
	return float(c.get("velocity", BULLET_DEFAULT_SPEED))


## 逐段抛物线弹道，返回 {"hit": 射线结果, "end": 轨迹末端, "distance": 飞行水平距离}。
## 每 0.02 秒推一步：先按当前速度算下一段，再对这一段做射线；
## 这样既不会穿墙（每段都扫），又能让子弹在飞行时间里"掉下去"。
func _trace_bullet(space: PhysicsDirectSpaceState3D, from: Vector3, dir: Vector3,
		max_range: float) -> Dictionary:
	var speed := muzzle_speed()
	var velocity := dir.normalized() * speed
	var gravity := Vector3.DOWN * BULLET_GRAVITY
	var pos := from
	var travelled := 0.0
	var query := PhysicsRayQueryParameters3D.create(from, from, 1 | 4)
	if player != null:
		query.exclude = [player.get_rid()]
	var steps := 0
	while travelled < max_range and steps < BULLET_MAX_STEPS:
		steps += 1
		# 最后一步按剩余射程截断，否则曳光终点会越过最大射程十几米。
		var step := minf(BULLET_STEP, (max_range - travelled) / maxf(speed, 1.0))
		if step <= 0.0:
			break
		var next := pos + velocity * step + gravity * (0.5 * step * step)
		query.from = pos
		query.to = next
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			return {
				"hit": hit,
				"end": hit.position,
				"distance": travelled + pos.distance_to(hit.position),
			}
		travelled += pos.distance_to(next)
		pos = next
		velocity += gravity * step
	return {"hit": {}, "end": pos, "distance": travelled}


## 命中头部时是否算"戴头盔"：只看护甲覆盖，不参与伤害结算，
## 只决定给 HitFx.impact 传 helmet 还是 flesh。
func _wears_helmet(collider: Object, part: String) -> bool:
	if collider == null or part != "head":
		return false
	if not collider.has_method("get_loadout"):
		return false
	var target_loadout = collider.get_loadout()
	return target_loadout != null and target_loadout.covers("head")


## 命中表面的材质分类，供 P1 命中特效选尘/木屑/火花。
## 关卡几何没有材质标签，只能按类名和节点名粗分：
##   玻璃是独立类；名字里带 wood/plank/crate 的算木头；
##   带 metal/steel/car/barrel/container 的算金属；
##   其余（墙、地、屋顶、路障）一律按混凝土 —— 打墙起灰、打木头掉屑就够区分了。
func _surface_kind(collider: Object) -> String:
	# 统一由 HitFx 判定，保证弹孔、碎屑与命中音用的是同一种材质。
	return HitFx.surface_kind_of(collider) if HitFx.has_method("surface_kind_of") else "concrete"

## 弹着点 3 米内的敌人吃一次压制：玩家用火力封锁掩体边缘时，对面会缩头。
## 直接命中的压制由 EnemyAgent.take_hit() 自己结算，这里只管落空的弹着点。
func _suppress_near(pos: Vector3) -> void:
	var source := camera.global_position
	for node in get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(node) or not node.has_method("add_suppression"):
			continue
		if node.global_position.distance_to(pos) <= 3.0:
			node.add_suppression(14.0, source)


## 枪声 id 解析。每把枪都有自己的专属音效（WeaponDef.sfx），
## 但音库里的合成音是由另一个模块生成的，可能还没补上这一首。
## Sfx.play() 找不到 id 会拿到 null 直接 return，表现就是"开枪没声音"；
## 所以先问音库有没有这首，没有就按口径退回通用枪声——音色差一点，好过静音。
func _sfx_for(def: WeaponDef) -> String:
	var id: String = def.sfx
	# Sfx 没有公开的"存在性"接口，只能同时查实录音效表和合成音表。
	if Sfx.has_real(id) or Sfx._streams.has(id):
		return id
	match def.caliber_id:
		"9mm", "46":
			return "smg"
		"12ga":
			return "shotgun"
		"762x51", "762x54r":
			return "sniper"
		"45":
			return "pistol"
	# 5.56 / 5.45 / 7.62x39 都吃通用步枪声。
	return "rifle"


## 抛壳：真正的刚体，抛物线、落地、翻滚全部交给物理引擎，
## 比 MeshInstance3D + tween 更像"从抛壳口崩出来"。
## 弹壳挂在场景根节点下而不是枪模下面：挂枪下会跟着 sway/后坐/换弹一起摇，
## 看不出它是被甩出去的独立物体。
func _eject_shell() -> void:
	# 隐藏枪身的高倍镜开镜时不能抛壳：弹壳在主渲染层，倍镜 SubViewport 相机拍得到，
	# 不挡住的话放大画面里会凭空飞出一根黄铜柱，正好糊在分划上。
	# 棱镜保留枪身，弹壳照常抛。
	if scope_hides_gun():
		return
	if models.is_empty() or index < 0 or index >= models.size():
		return
	var model := models[index]
	var scene := get_tree().current_scene
	if scene == null:
		return

	var shell := RigidBody3D.new()
	# 黄铜弹壳约 12 克，给真实质量：轻了会被自己弹出的初速带得太飘，落地也不干脆。
	shell.mass = 0.012
	# 5 号层放弹壳，只和 1 号层（地面/墙/家具）碰，不撞玩家和敌人。
	shell.collision_layer = 16
	shell.collision_mask = 1
	shell.linear_damp = 0.2
	shell.angular_damp = 0.5

	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.004
	cylinder.bottom_radius = 0.004
	cylinder.height = 0.019
	# 8 段就够圆了；弹壳只有 2cm 长，段数越多越浪费。
	cylinder.radial_segments = 8
	var brass := StandardMaterial3D.new()
	brass.albedo_color = Color(0.72, 0.55, 0.22)
	brass.metallic = 0.9
	brass.roughness = 0.3
	cylinder.material = brass

	var mesh := MeshInstance3D.new()
	mesh.mesh = cylinder
	# 米粒大的东西投影基本看不见，关掉省一次阴影渲染。
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell.add_child(mesh)

	var shape := CollisionShape3D.new()
	var body := CylinderShape3D.new()
	body.radius = 0.004
	body.height = 0.019
	shape.shape = body
	shell.add_child(shape)

	scene.add_child(shell)
	# 抛壳口在机匣右侧：模型局部 +x 是右、-z 是枪口方向，所以口在 x 正、z 略靠后。
	shell.global_position = model.to_global(Vector3(0.035, 0.02, -0.05))
	# 初速按枪模当前姿态算（含 sway/后坐/冲刺倾斜），弹壳才会跟着枪身甩。
	# orthonormalized() 去掉 model_len 造成的缩放，否则长枪管型号的壳会飞得更狠。
	var basis: Basis = model.global_transform.basis.orthonormalized()
	shell.linear_velocity = basis.x * randf_range(1.8, 2.6) \
		+ basis.y * randf_range(1.2, 1.8) \
		+ basis.z * randf_range(-0.4, 0.2) \
		+ Vector3(randf_range(-0.25, 0.25), randf_range(-0.1, 0.3), randf_range(-0.25, 0.25))
	shell.angular_velocity = Vector3(randf_range(-8.0, 8.0), randf_range(-8.0, 8.0), randf_range(-8.0, 8.0))

	# 场景可能换过，_shells 里会留下已释放的实例；先清一遍，上限判断才准。
	_prune_shells()
	if _shells.size() >= MAX_SHELLS:
		# 超上限先清最老的：场上永远只保留最近两秒左右抛出的壳。
		var oldest: RigidBody3D = _shells[0]
		_shells.remove_at(0)
		if is_instance_valid(oldest):
			oldest.queue_free()
	_shells.append(shell)

	get_tree().create_timer(SHELL_LIFETIME).timeout.connect(shell.queue_free)


## 清掉已被计时器释放的弹壳引用，避免静态数组越攒越多。
func _prune_shells() -> void:
	for i in range(_shells.size() - 1, -1, -1):
		if not is_instance_valid(_shells[i]):
			_shells.remove_at(i)


## 预建血雾池：节点、网格、绘制材质全部只建一次；每个槽的粒子材质保留一份，
## 只因为 direction 要逐发改（共享一份的话会把正在播放的上一发也一起转向）。
func _build_blood_pool() -> void:
	if not _blood_pool.is_empty():
		return
	# 网格和绘制材质整套共享：粒子的颜色走 ParticleProcessMaterial.color，
	# 材质只负责无光照显示，所有槽共用同一套不会互相干扰。
	var sphere := SphereMesh.new()
	sphere.radius = 0.04
	sphere.height = 0.08
	var draw_mat := StandardMaterial3D.new()
	draw_mat.albedo_color = Color(0.55, 0.04, 0.04)
	draw_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sphere.material = draw_mat

	for i in BLOOD_POOL_SIZE:
		var particles := GPUParticles3D.new()
		particles.name = "BloodBurst%d" % i
		particles.amount = 14
		particles.lifetime = 0.55
		particles.one_shot = true
		particles.explosiveness = 0.95
		# 世界坐标播放：控制器挂在相机下每帧都在动，粒子必须留在命中点，不能跟着镜头走。
		particles.local_coords = false
		particles.visible = false
		particles.emitting = false

		var process_mat := ParticleProcessMaterial.new()
		process_mat.spread = 55.0
		process_mat.initial_velocity_min = 1.5
		process_mat.initial_velocity_max = 5.5
		process_mat.gravity = Vector3(0, -9.0, 0)
		process_mat.scale_min = 0.6
		process_mat.scale_max = 1.6
		process_mat.color = Color(0.55, 0.04, 0.04)
		particles.process_material = process_mat

		particles.draw_pass_1 = sphere
		# one_shot 播完自动发 finished，用它把槽隐藏；不用每次 create_timer 再 queue_free。
		particles.finished.connect(_on_blood_finished.bind(particles))
		add_child(particles)
		_blood_pool.append(particles)


func _on_blood_finished(particles: GPUParticles3D) -> void:
	if is_instance_valid(particles) and not particles.emitting:
		particles.visible = false


func _spawn_blood(pos: Vector3, dir: Vector3) -> void:
	# 命中血雾：一圈红色粒子沿弹道方向喷出。
	_build_blood_pool()
	if _blood_pool.is_empty():
		return
	var slot: int = _blood_cursor % _blood_pool.size()
	_blood_cursor = (_blood_cursor + 1) % _blood_pool.size()
	var particles: GPUParticles3D = _blood_pool[slot]
	if not is_instance_valid(particles):
		return
	var process_mat := particles.process_material as ParticleProcessMaterial
	if process_mat != null:
		process_mat.direction = dir
	particles.global_position = pos
	particles.visible = true
	# 环形复用：restart 会清掉上一发残留，one_shot 重新从第 0 帧发射。
	particles.restart()
	particles.emitting = true


func _hit_part(target: Node3D, hit_pos: Vector3) -> String:
	var local := hit_pos - target.global_position
	var flat := Vector3(local.x, 0.0, local.z).rotated(Vector3.UP, -target.rotation.y)
	var y := local.y
	# 蹲下的替身整体变矮：把命中高度换算回站立比例，否则头会永久判成躯干。
	if target.has_method("get_crouch"):
		y /= lerpf(1.0, 0.72, clampf(float(target.get_crouch()), 0.0, 1.0))
	var lateral := absf(flat.x)

	if y > 1.45:
		return "head"
	if y > 0.1 and y < 0.9:
		return "legs"
	if y >= 0.9 and lateral > 0.22:
		return "arms"
	return "torso"


## 真实曳光只是弹道上一小段亮光，不是从枪口连到目标的整条激光。
## 所以这里用固定 0.28 米的短胶囊沿弹道匀速飞过去：人眼看到的是一颗
## 划过去的光点，而不是一根瞬间出现又缩小的光管。
## tracer 为 true 表示玩家专门装了曳光弹种，亮度再高一档便于识别弹道。
## 预建曳光池：CapsuleMesh 和两份材质（普通/专用曳光弹）全部共享，
## 逐发只复用 MeshInstance3D + 一个 Tween，飞完隐藏回池。
func _build_tracer_pool() -> void:
	if not _tracer_pool.is_empty():
		return
	var capsule := CapsuleMesh.new()
	# 长度固定，不随命中距离拉伸：曳光弹本身就是这么长的一截光。
	capsule.radius = 0.018
	capsule.height = 0.28
	capsule.radial_segments = 6
	capsule.rings = 2

	# 暖橙色而不是纯白：真实曳光剂燃烧是橙红色，纯白看起来像霓虹灯。
	var base := StandardMaterial3D.new()
	base.albedo_color = Color(1.0, 0.72, 0.28)
	base.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	base.emission_enabled = true
	base.emission = Color(1.0, 0.55, 0.18)
	# 1.6 只是"比环境亮一点"，不是自发光灯管；专用曳光弹种再亮一档。
	base.emission_energy_multiplier = 1.6
	_tracer_mat_normal = base
	_tracer_mat_special = base.duplicate() as StandardMaterial3D
	_tracer_mat_special.emission_energy_multiplier = 2.2

	for i in TRACER_POOL_SIZE:
		var mesh := MeshInstance3D.new()
		mesh.name = "Tracer%d" % i
		mesh.mesh = capsule
		mesh.material_override = _tracer_mat_normal
		# 飞行中的小光段不参与阴影，省一次阴影渲染。
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		mesh.visible = false
		add_child(mesh)
		_tracer_pool.append(mesh)
		_tracer_tweens.append(null)


## 曳光飞完的回调：隐藏回池，不再 queue_free。
func _retire_tracer(mesh: MeshInstance3D) -> void:
	if is_instance_valid(mesh):
		mesh.visible = false


func _spawn_tracer(start_pos: Vector3, end_pos: Vector3, tracer := false) -> void:
	var distance := start_pos.distance_to(end_pos)
	# 贴脸射击时曳光完全来不及被看到，生成只是浪费一个网格。
	if distance < 0.6:
		return
	_build_tracer_pool()
	if _tracer_pool.is_empty():
		return

	var slot: int = _tracer_cursor % _tracer_pool.size()
	_tracer_cursor = (_tracer_cursor + 1) % _tracer_pool.size()
	var mesh: MeshInstance3D = _tracer_pool[slot]
	if not is_instance_valid(mesh):
		return
	# 槽可能还在飞上一发（极密集连发才会撞上）：先停掉旧 Tween，再从这个槽重新起飞。
	var old_tween: Tween = _tracer_tweens[slot]
	if old_tween != null and old_tween.is_valid():
		old_tween.kill()

	mesh.material_override = _tracer_mat_special if tracer else _tracer_mat_normal
	mesh.visible = true
	mesh.global_position = start_pos

	var dir := (end_pos - start_pos).normalized()
	# 朝天/朝地射击时 UP 与弹道共线，look_at 会因参考轴退化而报错。
	var up := Vector3.UP
	if absf(dir.dot(Vector3.UP)) > 0.99:
		up = Vector3.RIGHT
	mesh.look_at(end_pos, up)
	# CapsuleMesh 的长轴是 Y，look_at 后 -Z 指向目标：
	# 绕本地 X 转 -90° 把长轴对齐到飞行方向。
	mesh.rotate_object_local(Vector3.RIGHT, -PI * 0.5)

	# 高速弹 400 m/s 的视觉速度：够快显得真实，又不至于快到看不见。
	# 匀速是必须的——子弹出膛后不会继续加速，缓动曲线会让它像被弹弓射出去。
	var duration := clampf(distance / 400.0, 0.03, 0.16)
	var tween := mesh.create_tween()
	_tracer_tweens[slot] = tween
	tween.set_trans(Tween.TRANS_LINEAR)
	tween.tween_property(mesh, "global_position", end_pos, duration)
	tween.tween_callback(_retire_tracer.bind(mesh))


## 枪口闪光：每次击发在枪管末端冒一个橙色小球，0.04 秒缩没。
## 真实枪口焰是一闪而过，停留超过一两帧就会像在枪口挂了颗灯泡。
func _spawn_muzzle_flash(pos: Vector3) -> void:
	# 隐藏枪身的高倍镜开镜时，枪口焰不该凭空飘在镜片画面里；棱镜保留枪身，照常闪光。
	if scope_hides_gun():
		return
	var flash_mult: float = _attachment_mult("flash_mult")
	# 枪口烟和焰光分开判：消音器能把焰压没，但枪口仍然会吐一小团烟。
	_spawn_muzzle_smoke(pos, clampf(flash_mult, 0.35, 1.0))
	# 消焰器/消音器把枪口焰倍率压到接近 0，直接不生成这团光。
	if flash_mult <= 0.02:
		return
	var flash_scale: float = clampf(flash_mult, 0.2, 2.0) * _flash_style_scale()

	var mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.045 * flash_scale
	sphere.height = 0.09 * flash_scale
	sphere.radial_segments = 8
	sphere.rings = 4
	mesh.mesh = sphere

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.68, 0.25)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.6, 0.2)
	mat.emission_energy_multiplier = 2.5 * flash_scale
	mesh.material_override = mat
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var scene := get_tree().current_scene
	if scene == null:
		return
	scene.add_child(mesh)
	mesh.global_position = pos

	var tween := mesh.create_tween()
	# 不缩到 0：零缩放矩阵在部分渲染后端会触发警告。
	tween.tween_property(mesh, "scale", Vector3(0.05, 0.05, 0.05), 0.04)
	tween.tween_callback(mesh.queue_free)


## 枪口焰的枪型倍率：短管的枪口焰小而亮，长管的更大更散。
## 以前所有枪共用一团 4.5cm 的球，手枪和反器材看起来一样大。
func _flash_style_scale() -> float:
	if def == null:
		return 1.0
	match def.model_style:
		"pistol":
			return 0.8
		"smg":
			return 0.7
		"shotgun":
			return 1.45
		"sniper":
			return 1.6
		"lmg":
			return 1.3
	return 1.0


## 枪口烟的池化粒子：预建 SMOKE_POOL_SIZE 个 CPUParticles3D 循环复用，
## 每发不 new 节点、不新建材质，单帧最多多 1 个 draw call。
## 0.3 秒淡出由 color_ramp 的 alpha 曲线完成（粒子颜色 → 顶点色 → albedo）。
func _build_smoke_pool() -> void:
	if not _smoke_pool.is_empty():
		return
	var puff := SphereMesh.new()
	puff.radius = 0.045
	puff.height = 0.09
	puff.radial_segments = 6
	puff.rings = 3
	var puff_mat := StandardMaterial3D.new()
	puff_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	puff_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# 粒子颜色走顶点色，材质只负责把它当 albedo 用。
	puff_mat.vertex_color_use_as_albedo = true
	puff_mat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
	puff.material = puff_mat

	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.66, 0.66, 0.64, 0.0))
	ramp.set_color(1, Color(0.72, 0.72, 0.70, 0.0))
	ramp.add_point(0.18, Color(0.66, 0.66, 0.64, 0.55))
	ramp.add_point(0.55, Color(0.68, 0.68, 0.66, 0.32))

	for i in SMOKE_POOL_SIZE:
		var p := CPUParticles3D.new()
		p.name = "MuzzleSmoke%d" % i
		p.amount = 10
		p.lifetime = SMOKE_LIFETIME
		p.one_shot = true
		p.explosiveness = 1.0
		# 世界坐标发射：烟出手以后留在原地，不会跟着镜头跑。
		p.local_coords = false
		p.emitting = false
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		p.mesh = puff
		p.color_ramp = ramp
		# 枪口烟先往前上方蹿，再被一点点浮力托住。
		p.direction = Vector3(0.0, 0.35, -1.0).normalized()
		p.spread = 22.0
		p.initial_velocity_min = 0.35
		p.initial_velocity_max = 1.1
		p.gravity = Vector3(0.0, 0.5, 0.0)
		p.damping_min = 0.8
		p.damping_max = 1.6
		p.scale_amount_min = 0.4
		p.scale_amount_max = 0.95
		add_child(p)
		_smoke_pool.append(p)


func _spawn_muzzle_smoke(pos: Vector3, puff_scale: float) -> void:
	_build_smoke_pool()
	if _smoke_pool.is_empty():
		return
	var p: CPUParticles3D = _smoke_pool[_smoke_cursor % _smoke_pool.size()]
	_smoke_cursor = (_smoke_cursor + 1) % _smoke_pool.size()
	if not is_instance_valid(p):
		return
	p.global_position = pos
	p.initial_velocity_max = 1.1 * puff_scale
	# one_shot 的粒子系统重启一次就是新的一团，池里的节点不重建。
	p.restart()
	p.emitting = true


func start_reload() -> void:
	if reloading or _optic_swap_active or ammo >= _mag_capacity():
		return
	if def.shell_reload:
		if reserve <= 0:
			return
	elif _best_spare_mag() < 0:
		return
	reloading = true
	_reload_timer = _reload_duration()
	# 换弹是"手里的动作"，给一次短振；开火/爆炸另算。
	GamepadSupport.pulse("reload")
	# 三段弹匣动画的时长从这里取（_reload_duration），换弹时间本身一点没动。
	_start_reload_mag_tween()
	if Sfx.has_real("reload"):
		Sfx.play("reload", -9)
	else:
		Sfx.play("reload_out", -10)


func _load_shell() -> void:
	# 霰弹枪逐发装填：每发都要一段装填时间。按住 R 会连续装到满，
	# 松手即停；开火/切枪同样会打断，不能边打边塞。
	ammo += 1
	reserve -= 1
	ammo_changed.emit()
	Sfx.play("shotgun_cock", -10.0, randf_range(0.95, 1.08))
	reloading = false
	_reload_timer = 0.0
	if Input.is_action_pressed("reload") and ammo < def.mag_size and reserve > 0:
		start_reload()


func _finish_reload() -> void:
	if not def.shell_reload:
		# 整匣替换：旧匣带着剩余子弹放回背包，取弹量最多的备用匣装上。
		var best := _best_spare_mag()
		if best < 0:
			reloading = false
			_reload_timer = 0.0
			return
		if loaded_mag_index >= 0 and loaded_mag_index < mags.size():
			mags[loaded_mag_index]["rounds"] = ammo
			mags[loaded_mag_index]["loaded"] = false
		loaded_mag_index = best
		# 背包丢弹夹用这份下标判断“哪只是已装填的”，换匣后必须同步，
		# 否则会把真正装填的那只当成备用匣丢出去。
		if index >= 0 and index < _loaded_mag_per_weapon.size():
			_loaded_mag_per_weapon[index] = loaded_mag_index
		mags[loaded_mag_index]["loaded"] = true
		ammo = int(mags[loaded_mag_index]["rounds"])
		_sync_reserve()
	else:
		# 霰弹枪是管式装填，保持原来的逐发从备弹里取。
		var take: int = mini(_mag_capacity(), reserve)
		ammo = take
		reserve -= take
	reloading = false
	_reload_timer = 0.0
	# 只有真的换上子弹才算一次换弹，中途被打断的不记。
	GameState.daily_reload_used = true
	GameState.daily.report("reloads", 1, GameState._daily_ctx())
	if not Sfx.has_real("reload"):
		Sfx.play("reload_in", -9)
	ammo_changed.emit()
	# 兜底：换弹结束时弹匣必须回到不透明，否则逆光下枪会"透光"。
	if _reload_mag != null and is_instance_valid(_reload_mag):
		_set_mag_alpha(_reload_mag, 1.0)
		_reload_mag = null
	_guard_mag_alpha()


## 当前武器的弹匣只要还在透明通道里，就强制复位成不透明。
## 正常路径（Tween 完成）已经会复位，这里只处理被切枪/死亡打断的残留。
func _guard_mag_alpha() -> void:
	# 换弹动画正在跑时弹匣本来就该是半透明的，兜底不能在这时把它拉回不透明：
	# 兜底每 0.5 秒一次，淡出窗口只有 0.24 秒左右，正好撞上就会闪一下不透明。
	# 换弹被打断时 reloading 会先变 false（切枪/死亡/拿走备弹都会复位），兜底照常生效。
	if reloading:
		return
	if index < 0 or index >= models.size():
		return
	var mag_node := models[index].get_node_or_null("Mag") as MeshInstance3D
	if mag_node == null:
		return
	if _set_mag_alpha_current_is_transparent(mag_node):
		_set_mag_alpha(mag_node, 1.0)


func _set_mag_alpha_current_is_transparent(mag_node: MeshInstance3D) -> bool:
	var whole := mag_node.material_override
	if whole is StandardMaterial3D:
		return whole.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	if mag_node.mesh == null:
		return false
	for i in mag_node.mesh.get_surface_count():
		var sm := mag_node.get_surface_override_material(i)
		if sm is StandardMaterial3D \
				and sm.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED:
			return true
	return false


func reload_progress() -> float:
	if not reloading:
		return 1.0
	return clampf(1.0 - _reload_timer / _reload_duration(), 0.0, 1.0)


## 测试/调试入口：直接设定当前弹匣余弹，并同步回弹匣对象，避免 HUD 与背包读数打架。
func set_loaded_ammo(count: int) -> void:
	ammo = clampi(count, 0, maxi(1, _mag_capacity()))
	if not def.shell_reload and loaded_mag_index >= 0 and loaded_mag_index < mags.size():
		mags[loaded_mag_index]["rounds"] = ammo
		_sync_reserve()
	ammo_changed.emit()


## 按部署配置生成一把枪的弹匣。配置里的 magazines 是备用匣数，另外再给一个已装填匣。
func _build_mags_for_slot(index_in_loadout: int, d: WeaponDef) -> Array:
	var out: Array = []
	# 霰弹枪是管式装填，不拆成可更换弹匣，继续沿用 reserve 计散装弹。
	if d.shell_reload:
		return out
	# 容量统一按该枪 mag 槽里装备的配件计算，不再读部署配置的 mag_type。
	var per_mag := _mag_capacity_for(d)
	var spare := 0
	var ammo_id := d.ammo_id
	if index_in_loadout < GameState.deployed_slot_keys.size():
		var slot_key := String(GameState.deployed_slot_keys[index_in_loadout])
		var cfg := GameState.slot_ammo_config(slot_key)
		spare = maxi(0, int(cfg.get("magazines", 0)))
		var resolved := GameState.resolve_slot_ammo(slot_key, d.caliber_id)
		if resolved != "":
			ammo_id = resolved
	# 弹匣里统一存真实弹种 id，和背包库存保持一致（旧 id 只在武器表里保留）。
	ammo_id = Items.canonical_ammo_id(ammo_id)
	# 没配过时按出厂 reserve 折算备用匣数，保证不会一把枪只带一个空匣。
	if spare <= 0:
		spare = maxi(1, int(round(float(d.reserve) / float(maxi(per_mag, 1)))))
	for n in spare + 1:
		out.append({
			"uid": _next_mag_uid,
			"weapon_id": d.id,
			"ammo_id": ammo_id,
			"capacity": per_mag,
			"rounds": per_mag,
			"loaded": n == 0,
		})
		_next_mag_uid += 1
	return out


## 部署台确认配装后重建全部弹匣。弹匣状态是单局的，重新部署会回到满匣。
func rebuild_magazines() -> void:
	_mags_per_weapon.clear()
	_loaded_mag_per_weapon.clear()
	_reserve_per_weapon.clear()
	for i in defs.size():
		_mags_per_weapon.append(_build_mags_for_slot(i, defs[i]))
		_loaded_mag_per_weapon.append(0)
		_reserve_per_weapon.append(_reserve_for_slot(i, defs[i]))
	if defs.is_empty():
		return
	index = clampi(index, 0, defs.size() - 1)
	def = defs[index]
	mags = _mags_per_weapon[index]
	loaded_mag_index = 0
	if def.shell_reload:
		ammo = def.mag_size
		reserve = _reserve_per_weapon[index]
	else:
		ammo = int(mags[0]["rounds"])
		reserve = _spare_rounds()
	_ammo_per_weapon[index] = ammo
	ammo_changed.emit()


## 备用匣里还能用的数量（有子弹的才算，空匣不占显示）。
func spare_magazines() -> int:
	var count := 0
	for i in mags.size():
		if i == loaded_mag_index:
			continue
		if int(mags[i].get("rounds", 0)) > 0:
			count += 1
	return count


## 所有武器的弹匣（含已装填那个），背包界面用它列清单。
func all_magazines() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for list in _mags_per_weapon:
		for mag in list:
			out.append(mag)
	return out


## 存档用：把当前弹匣/管式装填状态整理成可 JSON 序列化的字典。
## 读档后靠它恢复弹药，避免"读档回滚背包和资金、弹匣却还是满的"重复刷弹。
func magazine_state() -> Dictionary:
	_sync_current_cache()
	var out: Dictionary = {}
	for i in defs.size():
		var entry: Dictionary = {
			"weapon_id": defs[i].id,
			"loaded": _loaded_mag_per_weapon[i],
		}
		if defs[i].shell_reload:
			entry["ammo"] = _ammo_per_weapon[i]
			entry["reserve"] = _reserve_per_weapon[i]
			entry["mags"] = []
		else:
			var saved_mags: Array = []
			for mag in _mags_per_weapon[i]:
				saved_mags.append({
					"ammo_id": Items.canonical_ammo_id(String(mag.get("ammo_id", ""))),
					"capacity": int(mag.get("capacity", 0)),
					"rounds": int(mag.get("rounds", 0)),
				})
			entry["mags"] = saved_mags
		out[str(i)] = entry
	return out


## 读档用：校验后恢复弹匣状态。武器 id 对不上的槽位直接跳过，
## 避免读旧档把当前配装的枪改成别的口径。返回是否至少恢复了一把枪。
func apply_magazine_state(state: Dictionary) -> bool:
	if state.is_empty():
		return false
	var applied := false
	for i in defs.size():
		var raw_entry: Variant = state.get(str(i), null)
		if typeof(raw_entry) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = raw_entry
		if String(entry.get("weapon_id", "")) != defs[i].id:
			continue
		if defs[i].shell_reload:
			_ammo_per_weapon[i] = clampi(
				int(entry.get("ammo", defs[i].mag_size)), 0, defs[i].mag_size)
			_reserve_per_weapon[i] = maxi(0, int(entry.get("reserve", 0)))
			applied = true
			continue

		var raw_mags: Variant = entry.get("mags", [])
		if typeof(raw_mags) != TYPE_ARRAY:
			continue
		var restored: Array = []
		for raw_mag in raw_mags:
			if typeof(raw_mag) != TYPE_DICTIONARY:
				continue
			var mag: Dictionary = raw_mag
			var capacity := int(mag.get("capacity", 0))
			var ammo_id := String(mag.get("ammo_id", ""))
			var ammo_info := Items.ammo_def(ammo_id)
			if capacity <= 0 or ammo_info.is_empty():
				continue
			# 旧存档可能还是按枪的弹药 id，统一落成真实弹种 id。
			var canonical := String(ammo_info.get("id", ammo_id))
			restored.append({
				"uid": _next_mag_uid,
				"weapon_id": defs[i].id,
				"ammo_id": canonical,
				"capacity": capacity,
				"rounds": clampi(int(mag.get("rounds", 0)), 0, capacity),
				"loaded": false,
			})
			_next_mag_uid += 1
		if restored.is_empty():
			continue
		var loaded: int = clampi(int(entry.get("loaded", 0)), 0, restored.size() - 1)
		restored[loaded]["loaded"] = true
		_mags_per_weapon[i] = restored
		_loaded_mag_per_weapon[i] = loaded
		_ammo_per_weapon[i] = int(restored[loaded]["rounds"])
		_reserve_per_weapon[i] = _spare_rounds_in(restored, loaded)
		applied = true

	if applied:
		reloading = false
		_reload_timer = 0.0
		_restore_current_cache()
		ammo_changed.emit()
	return applied


## 把当前武器的运行时状态同步回每把枪的缓存。
## 弹匣字典是引用，一般已经同步；管式装填的 ammo/reserve 是标量，必须显式写回。
func _sync_current_cache() -> void:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return
	_ammo_per_weapon[index] = ammo
	_reserve_per_weapon[index] = reserve
	_mags_per_weapon[index] = mags
	_loaded_mag_per_weapon[index] = loaded_mag_index
	_fire_modes_per_weapon[index] = fire_mode


## 读档后把当前槽位重新接到恢复好的缓存上。
func _restore_current_cache() -> void:
	if defs.is_empty():
		return
	index = clampi(index, 0, defs.size() - 1)
	def = defs[index]
	fire_mode = _fire_modes_per_weapon[index]
	mags = _mags_per_weapon[index]
	loaded_mag_index = _loaded_mag_per_weapon[index]
	if def.shell_reload or mags.is_empty():
		ammo = _ammo_per_weapon[index]
		reserve = _reserve_per_weapon[index]
	else:
		loaded_mag_index = clampi(loaded_mag_index, 0, mags.size() - 1)
		_loaded_mag_per_weapon[index] = loaded_mag_index
		ammo = int(mags[loaded_mag_index]["rounds"])
		reserve = _spare_rounds_in(mags, loaded_mag_index)


# ================================================================ 背包装填 / 局内换镜

## 开始给背包里的某只弹夹压弹。返回是否成功开始。
## 真正的进度由 _process 推进，因此关掉背包界面也不会中断。
func begin_mag_fill(mag: Dictionary) -> bool:
	if _mag_fill_active or mag.is_empty():
		return false
	var ammo_id := _canonical_mag_ammo(mag)
	var need := int(mag.get("capacity", 0)) - int(mag.get("rounds", 0))
	var stock := GameState.item_count(ammo_id)
	if need <= 0 or stock <= 0:
		return false
	_mag_fill_active = true
	_mag_fill_uid = int(mag.get("uid", -1))
	_mag_fill_total = clampf(0.7 + float(mini(need, stock)) * 0.09, 1.0, 4.0)
	_mag_fill_elapsed = 0.0
	_mag_fill_start_serial = float(player.damage_serial) if player != null else 0.0
	_mag_fill_message = ""
	_mag_fill_message_timer = 0.0
	Sfx.play("reload_out", -8.0)
	return true


func is_filling_mag() -> bool:
	return _mag_fill_active


func mag_fill_progress() -> float:
	if not _mag_fill_active:
		return 1.0
	return clampf(_mag_fill_elapsed / maxf(_mag_fill_total, 0.01), 0.0, 1.0)


func mag_fill_message_text() -> String:
	return _mag_fill_message if _mag_fill_message_timer > 0.0 else ""


func cancel_mag_fill(reason := "") -> void:
	if not _mag_fill_active:
		return
	_mag_fill_active = false
	_mag_fill_uid = -1
	if reason != "":
		_set_mag_fill_message(reason)


func _set_mag_fill_message(text: String) -> void:
	_mag_fill_message = text
	_mag_fill_message_timer = 2.5


func _update_mag_fill(delta: float) -> void:
	if _mag_fill_message_timer > 0.0:
		_mag_fill_message_timer = maxf(0.0, _mag_fill_message_timer - delta)
	if not _mag_fill_active:
		return
	# 弹夹可能在装填途中被拖去丢弃：找不到就当作中断。
	var mag := _find_mag(_mag_fill_uid)
	if mag.is_empty():
		cancel_mag_fill("弹夹已不在背包里")
		return
	if player == null or not player.is_alive():
		cancel_mag_fill("装填中断")
		return
	# 掉血=被打断；护甲挡下的命中不扣血，不会误判。
	if float(player.damage_serial) > _mag_fill_start_serial + 0.5:
		cancel_mag_fill("中弹，装填中断")
		return
	_mag_fill_elapsed += delta
	if _mag_fill_elapsed < _mag_fill_total:
		return
	_mag_fill_active = false
	_mag_fill_uid = -1
	var taken := load_mag_rounds(mag)
	Sfx.play("reload_in", -8.0)
	if taken > 0:
		_set_mag_fill_message("装入 %d 发" % taken)
	else:
		_set_mag_fill_message("没有可装入的散装弹药")


## 开始局内换镜。返回空串表示已开始，否则是失败原因。
func begin_optic_swap(optic_id: String) -> String:
	if def == null:
		return "没有可用的枪"
	if _optic_swap_active:
		return "正在更换瞄具"
	if reloading:
		return "换弹时不能换镜"
	if not GameState.carried_optics.has(optic_id):
		return "背包里没有这件瞄具"
	if GameState.effective_optic(def.id) == optic_id:
		return "这件瞄具已经装在枪上"
	if not Items.attachment_allowed(optic_id, def.id, "optic"):
		return "这把枪装不上这件瞄具"
	_optic_swap_active = true
	_optic_swap_target = optic_id
	_optic_swap_weapon = def.id
	var zoom := maxf(1.0, Optics.zoom_of(optic_id))
	_optic_swap_total = clampf(OPTIC_SWAP_BASE_TIME + zoom * OPTIC_SWAP_ZOOM_TIME,
		2.0, 4.0)
	_optic_swap_elapsed = 0.0
	_optic_swap_start_serial = float(player.damage_serial) if player != null else 0.0
	_optic_swap_message = ""
	_optic_swap_message_timer = 0.0
	set_aiming(false)
	Sfx.play("reload_out", -9.0)
	return ""


func is_swapping_optic() -> bool:
	return _optic_swap_active


func optic_swap_progress() -> float:
	if not _optic_swap_active:
		return 1.0
	return clampf(_optic_swap_elapsed / maxf(_optic_swap_total, 0.01), 0.0, 1.0)


func optic_swap_message_text() -> String:
	return _optic_swap_message if _optic_swap_message_timer > 0.0 else ""


func has_action_message() -> bool:
	return _optic_swap_message_timer > 0.0 or _mag_fill_message_timer > 0.0


func cancel_optic_swap(reason := "") -> void:
	if not _optic_swap_active:
		return
	_optic_swap_active = false
	_optic_swap_target = ""
	_optic_swap_weapon = ""
	if reason != "":
		_set_optic_swap_message(reason)


## 目标瞄具被丢出/移出背包时中断，避免“箱子已经丢了、枪上却还装上了”。
func cancel_optic_swap_if_target(optic_id: String) -> void:
	if _optic_swap_active and _optic_swap_target == optic_id:
		cancel_optic_swap("瞄具已被丢出")


func _set_optic_swap_message(text: String) -> void:
	_optic_swap_message = text
	_optic_swap_message_timer = 2.5


func _update_optic_swap(delta: float) -> void:
	if _optic_swap_message_timer > 0.0:
		_optic_swap_message_timer = maxf(0.0, _optic_swap_message_timer - delta)
	if not _optic_swap_active:
		return
	if player == null or not player.is_alive():
		cancel_optic_swap("更换中断")
		return
	# 切枪后镜座已经换了一把枪，原目标不再成立。
	if def == null or def.id != _optic_swap_weapon:
		cancel_optic_swap("更换中断")
		return
	if float(player.damage_serial) > _optic_swap_start_serial + 0.5:
		cancel_optic_swap("中弹，更换中断")
		return
	_optic_swap_elapsed += delta
	if _optic_swap_elapsed < _optic_swap_total:
		return

	var target := _optic_swap_target
	_optic_swap_active = false
	_optic_swap_target = ""
	_optic_swap_weapon = ""
	var old_id := GameState.effective_optic(def.id)
	if not GameState.equip_attachment(def.id, "optic", target):
		_set_optic_swap_message("瞄具安装失败")
		return
	GameState.uncarry_optic(target)
	GameState.stash_optic(old_id)
	refresh_optic()
	Sfx.play("reload_in", -9.0)
	_set_optic_swap_message("%s 已装上" % String(
		Items.attachment(target).get("name", target)))


## 旧存档/旧掉落弹匣可能带旧弹药 id；读库存前统一成真实弹种 id 并写回。
func _canonical_mag_ammo(mag: Dictionary) -> String:
	var raw := String(mag.get("ammo_id", ""))
	var canonical := Items.canonical_ammo_id(raw)
	if canonical != raw:
		mag["ammo_id"] = canonical
	return canonical


## 按 uid 在所有武器弹匣里找一只弹匣。
func _find_mag(uid: int) -> Dictionary:
	for list: Array in _mags_per_weapon:
		for mag: Dictionary in list:
			if int(mag.get("uid", -1)) == uid:
				return mag
	return {}


## 丢弃一只备用弹匣；已装填在枪上的那只不能丢。返回被丢出的弹匣副本。
func drop_magazine(uid: int) -> Dictionary:
	var found := false
	var dropped: Dictionary = {}
	for wi in _mags_per_weapon.size():
		var list: Array = _mags_per_weapon[wi]
		for mi in list.size():
			if int(list[mi].get("uid", -1)) != uid:
				continue
			# 每把枪都记住自己已装填的那只匣；非当前武器也不能把它丢掉。
			if mi == int(_loaded_mag_per_weapon[wi]):
				return {}
			if _mag_fill_active and _mag_fill_uid == uid:
				cancel_mag_fill("弹夹已被丢出")
			dropped = (list[mi] as Dictionary).duplicate(true)
			dropped["loaded"] = false
			list.remove_at(mi)
			if wi == index:
				mags = list
				if loaded_mag_index > mi:
					loaded_mag_index -= 1
				_loaded_mag_per_weapon[index] = loaded_mag_index
				_sync_reserve()
				ammo_changed.emit()
			elif mi < int(_loaded_mag_per_weapon[wi]):
				# 非当前武器的弹匣表删了一格，它记住的已装填下标也要跟着前移。
				_loaded_mag_per_weapon[wi] = int(_loaded_mag_per_weapon[wi]) - 1
			found = true
			break
		if found:
			break
	return dropped


## 拾取地上的弹匣并放回对应武器；没带这把枪时返回 false，箱子留在原地。
func add_magazine(data: Dictionary) -> bool:
	if data.is_empty():
		return false
	var wid := String(data.get("weapon_id", ""))
	for wi in defs.size():
		if defs[wi].id != wid:
			continue
		var cap := maxi(1, int(data.get("capacity", _mag_capacity_for(defs[wi]))))
		var mag := {
			"uid": _next_mag_uid,
			"weapon_id": wid,
			"ammo_id": Items.canonical_ammo_id(
				String(data.get("ammo_id", defs[wi].ammo_id))),
			"capacity": cap,
			"rounds": clampi(int(data.get("rounds", 0)), 0, cap),
			"loaded": false,
		}
		_next_mag_uid += 1
		(_mags_per_weapon[wi] as Array).append(mag)
		if wi == index:
			mags = _mags_per_weapon[wi]
			_loaded_mag_per_weapon[index] = loaded_mag_index
			_sync_reserve()
			ammo_changed.emit()
		return true
	return false


## 管式霰弹枪的枪内备弹数。它不是背包物品，背包只能用这里给它做一张散弹卡。
func shell_reserve_for(weapon_index: int) -> int:
	if weapon_index < 0 or weapon_index >= defs.size() \
			or weapon_index >= _reserve_per_weapon.size():
		return 0
	if not defs[weapon_index].shell_reload:
		return 0
	return int(_reserve_per_weapon[weapon_index])


## 把某把霰弹枪的备弹整叠丢出；返回箱子数据，空字典表示没有可丢的。
func drop_shells(weapon_index: int) -> Dictionary:
	if weapon_index < 0 or weapon_index >= defs.size() \
			or weapon_index >= _reserve_per_weapon.size():
		return {}
	if not defs[weapon_index].shell_reload:
		return {}
	var count: int = int(_reserve_per_weapon[weapon_index])
	if count <= 0:
		return {}
	_reserve_per_weapon[weapon_index] = 0
	if weapon_index == index:
		reserve = 0
		# 正在逐发装填时把备弹拿走了，必须中断，否则下一发会把 reserve 扣成负数。
		reloading = false
		_reload_timer = 0.0
	ammo_changed.emit()
	return {
		"weapon_id": defs[weapon_index].id,
		"ammo_id": defs[weapon_index].ammo_id,
		"count": count,
	}


## 拾取散弹箱后补回同型号霰弹枪；没带这把枪时返回 false，箱子留在原地。
func add_shells(data: Dictionary) -> bool:
	if data.is_empty():
		return false
	var wid := String(data.get("weapon_id", ""))
	var count := int(data.get("count", 0))
	if count <= 0:
		return false
	for wi in defs.size():
		if defs[wi].id != wid or not defs[wi].shell_reload:
			continue
		_reserve_per_weapon[wi] = int(_reserve_per_weapon[wi]) + count
		if wi == index:
			reserve = _reserve_per_weapon[wi]
		ammo_changed.emit()
		return true
	return false


## 把散装子弹装进某个弹匣。返回实际装入发数；散装弹来自背包库存。
func load_mag_rounds(mag: Dictionary) -> int:
	if mag.is_empty():
		return 0
	var ammo_id := _canonical_mag_ammo(mag)
	var capacity := int(mag.get("capacity", 0))
	var rounds := int(mag.get("rounds", 0))
	var take := mini(capacity - rounds, GameState.item_count(ammo_id))
	if take <= 0:
		return 0
	GameState.remove_item(ammo_id, take)
	mag["rounds"] = rounds + take
	if String(mag.get("weapon_id", "")) == def.id and bool(mag.get("loaded", false)):
		ammo = int(mag["rounds"])
	_sync_reserve()
	ammo_changed.emit()
	return take


## 把某个弹匣里的子弹全部退到背包。返回实际取出发数。
func unload_mag_rounds(mag: Dictionary) -> int:
	if mag.is_empty():
		return 0
	var rounds := int(mag.get("rounds", 0))
	var ammo_id := _canonical_mag_ammo(mag)
	if rounds <= 0 or ammo_id == "":
		return 0
	GameState.add_item(ammo_id, rounds)
	mag["rounds"] = 0
	if String(mag.get("weapon_id", "")) == def.id and bool(mag.get("loaded", false)):
		ammo = 0
	_sync_reserve()
	ammo_changed.emit()
	return rounds


## 当前匣之外、且子弹比当前多的最佳备用匣。没有就不值得换，避免自动换成半匣。
func _best_spare_mag() -> int:
	var best := -1
	var best_rounds := ammo
	for i in mags.size():
		if i == loaded_mag_index:
			continue
		var rounds := int(mags[i].get("rounds", 0))
		if rounds > best_rounds:
			best_rounds = rounds
			best = i
	return best


func _spare_rounds() -> int:
	return _spare_rounds_in(mags, loaded_mag_index)


## 指定弹匣数组与已装填下标，算备用匣总弹数。读档恢复时不能依赖当前 mags。
func _spare_rounds_in(list: Array, loaded_index: int) -> int:
	var total := 0
	for i in list.size():
		if i == loaded_index:
			continue
		total += int(list[i].get("rounds", 0))
	return total


func _sync_reserve() -> void:
	if def != null and not def.shell_reload:
		reserve = _spare_rounds()


## 部署台按槽位配的弹匣数 × 单匣容量 = 备弹总数。没配过就退回出厂 reserve。
## 霰弹枪的"弹匣数"实际是 8 挡备弹档位：每挡 = 一个管仓 mag_size 发，
## 但容量不乘弹匣配件（霰弹枪不能装 mag 配件）。
func _reserve_for_slot(index_in_loadout: int, d: WeaponDef) -> int:
	if index_in_loadout >= GameState.deployed_slot_keys.size():
		return d.reserve
	var slot_key: String = String(GameState.deployed_slot_keys[index_in_loadout])
	var cfg: Dictionary = GameState.slot_ammo_config(slot_key)
	var mags: int = int(cfg.get("magazines", 0))
	if mags <= 0:
		return d.reserve
	return mags * _mag_capacity_for(d)


## 切到第 new_index 把武器：先把当前枪的弹药、弹匣与射击模式存回各自的槽位，
## 再读出目标枪的存档状态、重建镜座绑定并播放收枪与掏出动画。
## 越界、索引相同或正在换镜都会提前返回；索引与 def 在本函数内一起换，结尾发 weapon_changed。
func switch_to(new_index: int) -> void:
	if new_index < 0:
		return
	# 越界直接忽略：部署台允许某个槽位选"无"，那一位就不该被数字键切到。
	if new_index >= defs.size():
		return
	if new_index == index:
		return
	if reloading:
		reloading = false
	# 换枪会换掉整个镜座，正在进行的换镜直接作废。
	if _optic_swap_active:
		cancel_optic_swap("更换中断")

	# 旧枪如果正处在开镜状态，先把被隐藏的部件放回来并停掉它的 SubViewport，
	# 否则下次切回这把枪时镜片以外的部件仍然是隐藏的。
	_clear_scope_state()

	_ammo_per_weapon[index] = ammo
	_reserve_per_weapon[index] = reserve
	_mags_per_weapon[index] = mags
	_loaded_mag_per_weapon[index] = loaded_mag_index
	_fire_modes_per_weapon[index] = fire_mode
	_light_modes_per_weapon[index] = _light_mode
	# 切枪"收"段：旧枪不再瞬间消失，而是下沉 + 枪口下压 0.18 秒后才隐藏，
	# 和新枪的升起同时进行，于是切枪有"收-出"两段。
	_play_retreat(index)

	index = new_index
	def = defs[index]
	fire_mode = _fire_modes_per_weapon[index]
	_light_mode = _light_modes_per_weapon[index]
	mags = _mags_per_weapon[index]
	loaded_mag_index = _loaded_mag_per_weapon[index]
	if def.shell_reload or mags.is_empty():
		ammo = _ammo_per_weapon[index]
		reserve = _reserve_per_weapon[index]
	else:
		loaded_mag_index = clampi(loaded_mag_index, 0, mags.size() - 1)
		ammo = int(mags[loaded_mag_index]["rounds"])
		reserve = _spare_rounds()
	models[index].visible = true
	# 又切回那把正在下沉的枪：先把它的姿势收回来，别让它带着下沉偏移出场。
	_cancel_retreat_for(index)
	_update_light_nodes()
	_fire_timer = 0.25
	_recoil = 0.0
	_recoil_kick = 0.0
	_recoil_vel = 0.0
	# 换枪打断连发：新枪从零开始计累积，不能继承上一把的后坐惩罚。
	_burst_shots = 0
	_burst_idle = 0.0
	_recoil_streak = 0.0
	_bind_scope_nodes()
	# 新枪可能背着在背包里换过的瞄具，切过来立刻同步一次，别等 0.4 秒检测。
	refresh_optic()
	# 握点随枪型变，手也要跟着重锚；否则手还停在上一把枪的握把上。
	if player != null and player.has_method("refresh_first_person_arms"):
		player.refresh_first_person_arms()
	# 掏出动画：先把新枪摆到下方起点，_process 里再逐帧抬起。
	# 人机功效越高掏得越快；0.55 的重器材仍有约 1.5 倍基础时长。
	# 携带物扣掉的人机功效同样算进来：满身装备换枪会更慢。
	_drawing = true
	var draw_ergo: float = clampf(def.ergonomics * _attachment_ergo_mult() * _carry_ergo_mult(), 0.10, 1.0)
	_draw_timer = DRAW_TIME * clampf(1.55 - 0.55 * draw_ergo, 0.55, 1.6)
	position = def.hip_pos + Vector3(0.0, -0.45, 0.0)
	rotation.x = deg_to_rad(-35.0)
	Sfx.play("switch", -11)
	weapon_changed.emit(def)


## 切枪"收"段：旧枪下沉 + 枪口下压后消失。
## 只动模型节点自身的 position / rotation，控制器 position（hip/ads 基准）不受影响，
## 所以这个过程不会改变新枪的出场位置，也不碰任何弹道基准。
func _play_retreat(old_index: int) -> void:
	_kill_retreat()
	if old_index < 0 or old_index >= models.size():
		return
	var m := models[old_index]
	if not is_instance_valid(m):
		return
	_retreat_index = old_index
	_retreat_pos = m.position
	_retreat_rot = m.rotation
	var tw := create_tween()
	tw.set_parallel(true)
	tw.tween_property(m, "position", _retreat_pos + Vector3(0.0, -RETREAT_DROP, 0.0), RETREAT_TIME) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.tween_property(m, "rotation", _retreat_rot + Vector3(deg_to_rad(-RETREAT_PITCH), 0.0, 0.0),
			RETREAT_TIME).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	tw.chain().tween_callback(_finish_retreat)
	_retreat_tween = tw


## Tween 结束：把旧枪的姿势复位并隐藏，下次它再出场时是干净的。
func _finish_retreat() -> void:
	var i := _retreat_index
	_retreat_index = -1
	_retreat_tween = null
	if i < 0 or i >= models.size() or not is_instance_valid(models[i]):
		return
	models[i].position = _retreat_pos
	models[i].rotation = _retreat_rot
	if i != index:
		models[i].visible = false


## 中断/重开时把旧枪的姿势收回来。已经不是手里的枪就顺手隐藏。
func _kill_retreat() -> void:
	if _retreat_tween != null:
		if _retreat_tween.is_valid():
			_retreat_tween.kill()
		_retreat_tween = null
	var i := _retreat_index
	_retreat_index = -1
	if i < 0 or i >= models.size() or not is_instance_valid(models[i]):
		return
	models[i].position = _retreat_pos
	models[i].rotation = _retreat_rot
	if i != index:
		models[i].visible = false


## 正在下沉的那把枪又被切回来了：收掉 Tween 并让它以正常姿势出场。
func _cancel_retreat_for(i: int) -> void:
	if _retreat_index != i:
		return
	_kill_retreat()
	if i >= 0 and i < models.size() and is_instance_valid(models[i]):
		models[i].visible = true


func cycle(direction: int) -> void:
	var next := (index + direction + defs.size()) % defs.size()
	switch_to(next)


## B 键切换射击模式：只有本来支持连发的枪能在连发/单发之间切。
func toggle_fire_mode() -> void:
	if def == null or not def.automatic:
		return
	fire_mode = "single" if fire_mode == "auto" else "auto"
	_fire_modes_per_weapon[index] = fire_mode
	Sfx.play("switch", -10.0)


## 当前是否按住即连发。半自动/栓动/泵动永远返回 false，走单击触发。
func is_auto_mode() -> bool:
	return def != null and def.automatic and fire_mode == "auto"


func is_reloading() -> bool:
	return reloading
