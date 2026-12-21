class_name EnemyAgent
extends CharacterBody3D

## 战术敌人：视锥+遮蔽感知、记忆、掩体选择、小队共享情报。
## 兵种参数来自 EnemyTypes；指挥官存活时全队服从广播指令，死亡后各自为战。

enum State { PATROL, INVESTIGATE, COMBAT, SEARCH, DEAD }

const GRAVITY := 18.0
const DroppedItemScript := preload("res://scripts/items/dropped_item.gd")
## 子弹距离伤害衰减：敌人也按自己兵种的口径算，见 ballistics.gd。
const Ballistics := preload("res://scripts/weapons/ballistics.gd")
## 世界枪模：敌人和联机替身共用第一人称那套几何，换镜才会改变外观。
const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")
const FpHandsScript := preload("res://scripts/player/fp_hands.gd")
# cos(60°)：约 120° 视野，比原来的近全向更窄更真实；
# 配合"胸/头两条射线任一条通畅即看见"，只露半个头也能被发现。
const SIGHT_MIN_DOT := 0.5
const MEMORY_SECONDS := 8.0
const COVER_RECHECK := 1.8
## 撤退落点的重算间隔：撤退本身只有几秒，不能每帧遍历掩体点。
const RETREAT_RECHECK := 0.8
## 撤退的距离上限：拉开到这么远就算脱离接触，该站住对枪而不是继续跑。
## 没有这一条，低血敌人会挑"最远的掩体"一路退到地图边缘，读作逃跑。
const RETREAT_MAX_DIST := 26.0

## 自动登步：楼梯最后一级与楼面之间常有 0.2~0.4 米落差。玩家有登步、
## AI 原来没有，于是爬到梯顶就顶着楼板边原地踏步（用户截图里那两个就是）。
## 探针规则照 player._try_step_up：低处有障碍、抬高后前方畅通才抬腿。
const STEP_HEIGHT := 0.45
const STEP_PROBE := 0.65

var max_health := 100.0
var health := 100.0
var state: int = State.PATROL
var role := "rifleman"
var kind := "rifleman"
var is_commander := false
## 联机下标：与 squad.enemies 一一对应，客户端开枪和主机下发状态都靠它定位。
var net_index := -1
# 客户端收到过一次死亡同步后置位，避免 reliable RPC 与状态快照重复触发碎块。
var _net_dying := false
# 掉落只生成一次：_die() 在主机/客户端都会跑，重复触发不能刷出第二份枪。
var _loot_dropped := false

var patrol_speed := 2.4
var combat_speed := 4.4
var sight_range := 34.0
var fire_range := 38.0
var damage := 6.0
# 距离衰减用：兵种表标的口径 + 该兵种掉落配弹的弹种（只影响远距保留比例）。
var _caliber_id := ""
var _ammo_id := ""
var fire_interval := 0.32
var reaction_time := 0.45
var preferred_range := 18.0
var pellets := 1
var grenades := 0
# 派系注入的散布倍率：土匪枪法差、塔利班更稳。
var spread_mult := 1.0
# 指挥官重新分配职责的间隔；派系注入，塔利班重组更快。
var order_interval := 5.0
# 兵种分工：duty/duty_label/duty_note 只用于界面与调试，下面几个参数直接改 AI 行为。
# 注意 role 这个变量名已被联机/小队编制占用（squad._role_for），这里不能复用。
var _body_color := Color(0.30, 0.30, 0.29)
var _gear_color := Color(0.19, 0.19, 0.18)
var duty := "assault"
var duty_label := ""
var duty_note := ""
## 开火散布倍率，越小越准（精确射手 0.55 / 机枪手 1.25）。
var accuracy := 1.0
## 站定瞄准累计到这个秒数后吃满 aim_bonus；0 表示该兵种没有蓄力精度。
var aim_time := 0.0
## 满蓄力时散布再乘 (1 - aim_bonus)。
var aim_bonus := 0.0
## 点射发数下限/上限：机枪手 10~16，其余 3~6。
var burst_min := 3
var burst_max := 6
## 近失弹压制倍率：机枪手压得更狠。
var suppress_mult := 1.0
var _steady_aim := 0.0
# Boss 阶段（1 正常 / 2 召唤支援 / 3 狂暴）。只有 kind == "boss" 会推进它，
# 且只能单调递增，保证二阶段的召唤只触发一次。
var _phase := 1

# Boss 二阶段召唤读条：抬手 1.2 秒，读完才真的撒兵；期间挨够伤害就断。
# 断了不立刻重试（隔 9 秒），否则玩家一轮扫射能把二阶段直接跳过。
const SUMMON_CAST_TIME := 1.2
const SUMMON_CAST_RETRY := 9.0
const SUMMON_CAST_INTERRUPT_RATIO := 0.08
var _summon_cast := 0.0
var _summon_cast_damage := 0.0
var _summon_retry := 0.0
var _summon_done := false
var _summon_interrupts := 0

# 弹药：每开一枪扣 1 发，打空自动换弹。备用弹匣数由胸挂决定，
# 数值刻在 EnemyTypes 里，派系只改行为不改弹药。
var ammo := 30
var mag_size := 30
var reserve_mags := 4
var reloading := false
var _reload_timer := 0.0
var _reload_duration := 2.4
# 连发节奏：一梭打几发、梭内间隔。梭与梭之间仍走 fire_interval，
# 所以玩家听到的是"哒哒哒……停顿……哒哒哒"而不是一条不断的火线。
const BURST_GAP := 0.09
var _burst_left := 0
var _burst_timer := 0.0

var level: LevelBuilder
var squad: Squad
var player: Player
## 最近被看见的那个可攻击目标。联机时可能是别人的替身，不是本机玩家。
var _sight_target: Node3D
var loadout := Loadout.new()

var agent: NavigationAgent3D
const HumanoidRigScript := preload("res://scripts/ai/humanoid_rig.gd")
## 动画层：状态机 + 弹簧。算出每帧躯干/头/腿该摆多少，再交给 rig 写骨骼。
## 不走 class_name（这个项目里会 Parse Error），用 preload 拿脚本。
const HumanoidMotionScript := preload("res://scripts/ai/humanoid_motion.gd")
## 死亡倒地过渡时长（秒）：这段时间里播跪倒姿态，走完才把模型拆成碎块。
const DEATH_COLLAPSE_TIME := 0.45
## 蒙皮尸体的整身刚体寿命（秒）：8 秒和碎块 ragdoll 一致，尸体不会永久占物理服务器。
const CORPSE_LIFETIME := 8.0
## 观察目标的高度补偿：_aim_pos() 返回的是目标脚底，人眼大概在胸/头之间。
const HEAD_LOOK_HEIGHT := 1.35

var body_root: Node3D
## 人形骨架：把躯干/头/双腿/护甲板挂到骨头上（手臂和枪故意不上骨，见 humanoid_rig.gd）。
var rig: RefCounted
## 这具人形是否使用完整 13 骨蒙皮 GLB（SoldierMesh 的 skin 命中六根新手臂骨）。
## 只有这一路径会建 13 骨、走 HumanoidRig 双腕 IK 并跳过旧的静态手臂/手套网格；
## 旧 7 骨资产、程序化方块人、Boss 都保持原样。
var _skinned_arms := false
## 动画层实例（HumanoidMotion）：rig 建好之后才有，为空时退回旧摆腿逻辑。
var motion: RefCounted
# 上半身独立节点：lean/peek 只动 body_root，枪和头必须挂在这里面才跟得上。
var head: Node3D
var _nvg_root: Node3D
var _night_vision := false
## 派系 id 与热成像设备：带热成像的敌人可以透烟观察，但中远距离精度下降。
var faction_id := "irregular"
var _thermal_ai := false
var _thermal_root: Node3D
var _player_light_on := false
var _muzzle_marker: Marker3D
## 枪械摆姿算出的肩/肘/手（UpperBody 局部坐标）：护甲要用真实肘位贴片，
## 不能写死坐标——每个兵种枪长不同，肘是解算出来的。
var _arm_joints := {}

# 夜战感知：裸眼只能看很近，戴夜视仪的敌人稍远；手电和枪口焰会暴露玩家。
const NIGHT_SIGHT_RANGE := 8.0
const NIGHT_NVG_SIGHT_RANGE := 16.0
const FLASHLIGHT_SIGHT_RANGE := 30.0
const MUZZLE_FLASH_SIGHT_RANGE := 24.0
const MUZZLE_FLASH_EXPOSE := 0.35
var _eye_marker: Marker3D
var left_leg: Node3D
var right_leg: Node3D
## 小腿/踝关节节点：小腿挂 shin_l / shin_r 骨，脚掌挂踝关节并做反向补偿（见 humanoid_rig.gd）。
var left_shin: Node3D
var right_shin: Node3D
var left_foot: Node3D
## 站立时脚踝相对角色原点的高度（闭环基准，第一次落地时记录一次）。
var _foot_rest_rel_y := INF
var right_foot: Node3D
## 死亡倒地过渡：0 = 刚死，1 = 姿势到位（之后才拆碎块）。_death_anim_on 是「还在过渡中」。
var _death_anim_t := 0.0
var _death_anim_on := false

var can_see_player := false
## 潜行发现进度 0..1：持续暴露才累加，断开视线会衰减。到 1 才算"看见"。
## 这是潜行玩法的核心：敌人不是瞟一眼就全队开火，玩家有窗口缩回掩体。
var spotting := 0.0
const SPOT_TIME_NEAR := 0.30      # 贴脸持续暴露多久被发现
const SPOT_TIME_FAR := 1.35       # 视距边缘持续暴露多久被发现
const SPOT_DECAY := 1.6           # 目标脱离视线后每秒衰减多少
const SPOT_SUSPICIOUS := 0.18     # 超过这个进度开始起疑、转身盯住
## 被无人机的真实视线看到。只喂小地图，不给头顶亮标、不进 HUD。
var recon_revealed := false
var last_seen_pos := Vector3.ZERO
var last_seen_time := -1000.0
## 警戒度 0~100：看见玩家、被压制、中弹瞬间置满，然后按 12/秒 衰减。
## 它不是只写不读的装饰值：高警戒会放大视距（_check_sight）并缩短预瞄开火的反应延迟
## （_update_combat），所以"刚交过火的人"比"刚巡逻过来的哨兵"更警觉。
var alertness := 0.0

# 手雷规避：附近一旦出现未爆的破片雷，先朝反方向跑，别站在落点上。
var _grenade_scan_timer := 0.0
var _grenade_flee_timer := 0.0
var _grenade_flee_from := Vector3.ZERO
## 本次躲避要跑多远：脚边手雷 5 米就够（爆炸半径 6 米），
## 支援落点圈 21 米，得跑 14 米并且连跑几趟才出圈。
var _grenade_flee_distance := 5.0

# 闪光弹致盲：剩几秒、在原位置周围多远乱走、下一梭子什么时候打。
var blinded := 0.0
var _blind_anchor := Vector3.ZERO
var _blind_target := Vector3.ZERO
var _blind_move_timer := 0.0
var _blind_fire_timer := 0.0
var _blind_shot_timer := 0.0
var _blind_burst := 0

# 被压制：玩家子弹落在附近、打中护甲或身体时累积，先脱离火线再重新安排战术。
var suppression := 0.0          # 0..100，被玩家火力覆盖的程度
var _suppress_delay := 0.0      # 停火后多久开始衰减
var _suppress_retreat := 0.0    # 正在脱离火线的剩余秒数
var _suppress_source := Vector3.ZERO
## 队友呼叫的反压制：剩余秒数与压制源位置。>0 时朝这个位置盲射，
## 不管自己有没有见过玩家——这是"被压住的人喊队友压回去"的落地行为。
var _counter_fire_timer := 0.0
var _counter_fire_pos := Vector3.ZERO
const SUPPRESS_THRESHOLD := 45.0
const SUPPRESS_RETREAT_TIME := 1.6

# 肢体血量：和玩家同一套两档模型。左右手共用一条、左右腿共用一条，各 50 点；
# 命中四肢按伤害 0.35 折算。归零后腿疾移速 ×0.5、手残散布 ×2.0（半档各取中值）。
const LIMB_MAX := 50.0
const LIMB_HIT_SCALE := 0.35
const LIMB_LEG_SPEED_MULT := 0.5
const LIMB_ARM_SPREAD_MULT := 2.0
var limb_arm := LIMB_MAX
var limb_leg := LIMB_MAX

# 导航目标缓存：目标位移小于 0.9 米时不再请求新路径。
var _nav_target := Vector3.INF

# 射线查询参数复用：PhysicsRayQueryParameters3D.create() 每次都会新分配一个对象
# 和一个 exclude 数组，而每个敌人每帧要打好几条射线（登步 1~2 条、视线 ≤2 条、
# 开火 1 条、掩体遮挡若干条）。32 个敌人时这是每秒几千次纯垃圾分配，改成
# 每个敌人常驻一份，只改 from/to。判定逻辑与命中结果完全不变。
var _sight_query: PhysicsRayQueryParameters3D
var _step_query: PhysicsRayQueryParameters3D
var _shot_query: PhysicsRayQueryParameters3D
var _occlude_query: PhysicsRayQueryParameters3D
## 队友挡枪检查：只查第 4 层（敌人/替身），复用同一份参数省分配。
var _ally_query: PhysicsRayQueryParameters3D

# 死亡碎块布娃娃用的"最后一击"信息：weapon_controller 的调用点不改，
# hit_dir 通常是零向量，_die() 会退回敌人朝向；伤害用来缩放飞散力度。
var _last_hit_damage: float = 0.0
var _last_hit_dir: Vector3 = Vector3.ZERO

var patrol_points: Array[Vector3] = []
var patrol_index := 0
var cover_target := Vector3.ZERO
var has_cover := false

var _perception_timer := 0.0
var _cover_timer := 0.0
var _fire_timer := 0.0
var _react_timer := 0.0
var _stuck_timer := 0.0
## 本次 _move_to 想走多快：只有"想走却原地不动"才算卡住，
## 站定对射时速度自然归零，不能算。
var _nav_want_speed := 0.0
## 脱困侧移：卡住后 0.5 秒内朝侧向偏移，绕开卡脚的墙角/家具。
var _unstick_timer := 0.0
var _unstick_dir := Vector3.ZERO
## 连续多久被队友挡枪线；超过阈值就侧移换位，而不是对着队友后背开枪。
var _block_time := 0.0
## 侧移换位剩余时间与方向（_try_fire 置位，_do_combat 消费）。
var _block_shift_timer := 0.0
var _block_shift_dir := Vector3.ZERO
# 3D 脚步声节流：按实际移速触发，跑得越快踩得越密。
var _step_timer := 0.0
var _grenade_cooldown := 2.0
## 上一次突入前甩闪光的时间：同一次突入只甩一颗，两次之间至少隔 15 秒。
var _entry_flash_time := -1000.0
var _commander_timer := 0.0

# GOAP 决策层
var _goap_plan: Array = []
var _goap_timer := 0.0
var _goap_action := "patrol"
# 本轮胜出的目标下标（_goap_goals 里的位置），-1 = 所有目标都无解。
var _goap_goal := -1
# 撤退：落点缓存 + 是否已经喊过队友掩护。
var _retreat_point := Vector3.ZERO
var _retreat_timer := 0.0
var _retreat_called := false

# 指挥官下达的职责（Squad.Order）
var _order := 0

# 掩体后左右探头
var _enemy_lean := 0.0
var _lean_target := 0.0

# 双人探头：同一掩体后一人蹲下（true）、一人站立（false），每轮分配交换。
var peek_low := false

# ---- 蹲姿 ----
# 0 = 站直、1 = 完全蹲下。和玩家同一套思路：被压住、躲掩体、换弹时压低身位。
# 只改数值和节点缩放（胶囊高度、body_root 下沉、腿压短、头再低一点），
# 不新增节点、不新增材质，32 人同屏也不会多出 draw call。
var _crouch := 0.0
var _crouch_want := 0.0
## 复用同一份碰撞胶囊（_ready 里 new 一次）：蹲下只改 height 和 shape.position.y。
var _hit_capsule: CapsuleShape3D
var _hit_shape: CollisionShape3D
## 起立前头顶净空复查的冷却：撞到楼板就保持蹲，最多每 0.6 秒查一次。
var _stand_check_timer := 0.0
## 本帧是否正在上楼：楼梯/爬梯途中不蹲，否则半速会让"5 秒内上楼"变成偶发失败。
var _climb_active := false
## 头节点在骨挂点里的静止 y。上骨后它的局部坐标是 0，不能写死 0.41。
var _head_rest_y := 0.0
var _head_rest_ready := false

const CROUCH_CAPSULE_STAND := 1.8
const CROUCH_CAPSULE_LOW := 1.3
## 躯干整体下沉（米，body 空间）。腿按髋高同比压短，所以脚仍踩在地面，不会陷进地板。
const CROUCH_DROP := 0.30
## 头在躯干之上再低 5 厘米：视觉总下沉 0.35 米，正好是成年人蹲下的落差。
const CROUCH_HEAD_EXTRA := 0.05
const CROUCH_SPEED_MULT := 0.5
const CROUCH_TURN_MULT := 0.7
## 蹲下时躯干前倾（弧度）。骨架没有膝盖，只把腿压短会像"被按扁的人"；
## 加一点上身前倾才读得出"蹲在掩体后"。头在 set_lean 里反向补一半，所以脸仍朝前。
const CROUCH_TORSO_PITCH := 0.20
## 侧身：躯干绕 Z 的倾角（弧度/单位 lean）。0.17×0.9 ≈ 8.8°，加上模型根的 2.6° 约 11°。
const LEAN_TORSO_ROLL := 0.17
const LEAN_BODY_ROLL := 0.05
## 蹲下阈值取压制临界值的一半：被半压住就该矮下去，不必等到脱战。
const CROUCH_SUPPRESS := SUPPRESS_THRESHOLD * 0.55

# 失血：中弹除了当帧掉血，还会持续流血，直到自己包扎或失血而死。
## 每秒失血量的上下限：一颗步枪弹 1.5 HP/s，重伤到 3 HP/s 封顶。
const BLEED_DPS_MIN := 1.5
const BLEED_DPS_MAX := 3.0
## 伤害换算失血速率：6 点伤害 ≈ 1.5/s，20 点伤害就到上限。
const BLEED_DPS_PER_DAMAGE := 0.15
## 最近一次交火（挨打或开火）过去多久，才允许自行包扎。
const BANDAGE_QUIET_TIME := 6.0
## 包扎耗时：站桩不动，中途再挨一枪就从头计时。
const BANDAGE_TIME := 3.0
## 医疗兵：找伤员的半径、贴脸读条的距离、读条时长、回血占最大血的比例。
const MEDIC_SCAN_RADIUS := 8.0
const MEDIC_HEAL_RANGE := 2.2
const MEDIC_HEAL_TIME := 4.0
const MEDIC_HEAL_RATIO := 0.35
## 医疗兵眼里"需要救治"的血线：低于最大血的 60%。
const MEDIC_INJURY_RATIO := 0.6


# 战术层新增状态
var _hidden_time := 0.0          # 连续看不见玩家的时长，掷弹兵据此盲投
# 最后一次真正开枪的时间：战术换弹（别等空仓）与狙击手打完换位都要用它。
var _last_shot_time := -1000.0
## 出血状态：中弹后置位，包扎完成或死亡才清掉。
var bleeding := false
## 当前失血速率（HP/秒）。同一处伤口被连打几枪就按最重的那枪算。
var _bleed_dps := 0.0
## 最近一次交火（受击或开火）的时间戳，自行包扎要等它过去 BANDAGE_QUIET_TIME。
var _last_combat_time := -1000.0
## 剩余包扎时间，>0 表示正在包扎；包扎中再挨打会被清零重来。
var _bandage_timer := 0.0
## 正在包扎（蹲下、播音效），供姿态与对空还击判断。
var _bandage_playing := false
## 医疗兵：当前救治对象、剩余读条时间、下一次找伤员的冷却。
var _medic_target: EnemyAgent = null
var _medic_cast := 0.0
var _medic_scan := 0.0
var _recon_timer := 0.0          # 火力侦察点射的冷却
var _patrol_pause := 0.0         # 巡逻到点后的原地观察时长
var _look_phase := 0.0           # 观察时的缓慢扫视相位
var _reload_heard_time := -1000.0  # 最近一次听到玩家换弹的时间（冲锋窗口）
## 模型可见性缓存，避免每帧重复赋值。
var _visual_hidden := false
# 后台决策任务：worker 只算纯数据，主线程每帧 poll 完成结果后应用。
# pending 期间沿用上一帧的决策，既不会重复提交，也不会让主线程等任务。
var _cover_task := -1
var _cover_pending := false
var _cover_result: Dictionary = {}
var _goap_task := -1
var _goap_pending := false
var _goap_result: Dictionary = {}
var _death_react_timer := 0.0    # 队友阵亡后的短暂应激加速
var _death_react_pos := Vector3.ZERO
var _last_death_time := -1000.0
var _search_points: Array[Vector3] = []
var _search_index := 0
var _search_seen_stamp := -1000.0
var _covered_pos := Vector3.ZERO
var _at_cover_physical := false

# 包夹阶段：0 接近侧后锚点，1 到点观察 2 秒，2 转入突击。
var _flank_stage := 0
var _flank_observe := 0.0
var _flank_approach := 0.0
var _last_order := -1
# 爬到屋顶后短暂冷却，避免马上又被同一个梯子吸回去。
var _ladder_climb_cooldown := 0.0

# 双人突入：掩护手在主攻手进门后再等 1.5 秒跟进，避免两个人挤同一个门框。
var _entry_follow_timer := 0.0
# 掩护手在锚点等门洞视线的计时：家具/隔墙挡住门轴 3 秒后就只按距离判定。
var _entry_ready_wait := 0.0
# 机枪刮角：轮流使用的边缘弹着点索引，每一发换一个点。
var _shred_index := 0
# 刮角按 5~8 发一梭，打完停半秒，玩家听到的是点射而不是连绵扫射。
var _shred_burst := 0
var _shred_burst_len := 6

# 预瞄：用两次目击的位置差估算玩家速度，失焦后朝预测点压制。
var _observed_player_vel := Vector3.ZERO
var _last_obs_pos := Vector3.ZERO
var _last_obs_time := -1000.0

# 听声辨位：脚步/枪声给出的粗略位置。只在看不见玩家时生效。
var _heard_pos := Vector3.ZERO
var _heard_time := -1000.0
var _player_fired_time := -1000.0
var _hearing_timer := 0.0
# 烟幕吸引的判定节流：烟团位置不会每帧变，2 秒查一次就够。
var _smoke_lure_timer := 0.0


func _ready() -> void:
	collision_layer = 4
	collision_mask = 1 | 2 | 4
	add_to_group("enemies")

	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.42
	capsule.height = CROUCH_CAPSULE_STAND
	shape.shape = capsule
	shape.position = Vector3(0, 0.9, 0)
	add_child(shape)
	# 存引用：蹲姿复用同一份胶囊和形状节点，不每帧 new。
	_hit_shape = shape
	_hit_capsule = capsule

	body_root = Node3D.new()
	body_root.name = "Body"
	add_child(body_root)

	agent = NavigationAgent3D.new()
	agent.path_desired_distance = 0.6
	agent.target_desired_distance = 0.9
	agent.avoidance_enabled = false
	agent.height = 1.8
	agent.radius = 0.45
	add_child(agent)


## 用兵种表 type_def 初始化这只敌人：写入血量、速度、视距、射击与反应参数，
## 套上派系护甲与弹药，再建人形模型、就近设巡逻起点并接玩家信号。
## 每个实例只在生成时调一次；之后再改 type_def 不会回写已生效的字段。
func configure(level_ref: LevelBuilder, squad_ref, player_ref: Player, type_def: Dictionary) -> void:
	level = level_ref
	squad = squad_ref
	player = player_ref

	kind = str(type_def["kind"])
	# Boss 也占指挥官位置：协同战术靠 is_commander 的实例去调 squad.assign_orders()，
	# 否则精英小队的 room_clear / overwatch 永远没人下发。
	is_commander = kind == "commander" or kind == "boss"
	max_health = float(type_def["health"])
	health = max_health
	# 每只新生成的敌人都是完好的四肢，肢体血不继承上一只的状态。
	limb_arm = LIMB_MAX
	limb_leg = LIMB_MAX
	patrol_speed = float(type_def["patrol_speed"])
	combat_speed = float(type_def["combat_speed"])
	sight_range = float(type_def["sight_range"])
	# 远郊长街是 256 米长图：不放大视距的话，狙击兵 58 米到头，玩家能站在 150 米外
	# 一个个点掉他们——那就成了打靶。只放大"看得远的那几类"，普通兵照旧靠逼近。
	if GameState.map_id == "longstreet" and kind in ["sniper", "commander", "boss"]:
		sight_range *= 1.8
	fire_range = float(type_def["fire_range"])
	damage = float(type_def["damage"])
	# 敌人没有真实的武器实例，口径由兵种表声明；弹种取掉落配弹，
	# 只用于弹种层面的远距保留修正，不改 damage 这个手调基准值。
	_caliber_id = str(type_def.get("caliber_id", ""))
	_ammo_id = str(EnemyTypes.loot_for_kind(kind).get("ammo", ""))
	fire_interval = float(type_def["fire_interval"])
	reaction_time = float(type_def["reaction_time"])
	preferred_range = float(type_def["preferred_range"])
	pellets = int(type_def["pellets"])
	grenades = int(type_def["grenades"])
	spread_mult = float(type_def.get("spread_mult", 1.0))
	order_interval = float(type_def.get("order_interval", 5.0))
	_body_color = type_def.get("body_color", _body_color)
	_gear_color = type_def.get("gear_color", _gear_color)
	duty = str(type_def.get("role", "assault"))
	duty_label = str(type_def.get("role_label", ""))
	duty_note = str(type_def.get("role_note", ""))
	accuracy = float(type_def.get("accuracy", 1.0))
	aim_time = float(type_def.get("aim_time", 0.0))
	aim_bonus = float(type_def.get("aim_bonus", 0.0))
	burst_min = int(type_def.get("burst_min", 3))
	burst_max = int(type_def.get("burst_max", 6))
	suppress_mult = float(type_def.get("suppress_mult", 1.0))

	# 兵种决定默认护甲配置；派系通过 type_def 注入 armor_level/helmet_level/armor_parts 覆盖。
	var armor := _default_armor(kind)
	loadout.armor_level = clampi(int(type_def.get("armor_level", armor["level"])), 0, 3)
	loadout.helmet_level = clampi(int(type_def.get("helmet_level", armor["helmet"])), 0, 3)
	var armor_parts: Array = type_def.get("armor_parts", armor["parts"])
	loadout.armor_parts.clear()
	for part in armor_parts:
		loadout.armor_parts.append(str(part))

	_configure_ammo(type_def)

	_build_humanoid(body_root, type_def)
	_set_patrol_near_spawn()
	_bind_player_signals()


## 按兵种装弹药和胸挂。数值来自 EnemyTypes（只增字段），派系不改弹药。
## 重装用重型胸挂带 6 个弹链箱，狙击/其余用轻型胸挂带 4 个弹匣。
func _configure_ammo(type_def: Dictionary) -> void:
	var rig := str(type_def.get("rig_id", "rig_light"))
	if rig != "rig_heavy" and rig != "rig_light":
		rig = "rig_light"
	# 写进 Loadout，让"敌人也有弹挂"落进数据，而不只是本脚本里的一个数。
	loadout.rig_id = rig
	mag_size = maxi(1, int(type_def.get("mag_size", 30)))
	reserve_mags = maxi(0, int(type_def.get("reserve_mags", 6 if rig == "rig_heavy" else 4)))
	_reload_duration = float(type_def.get("reload_time", 2.4))
	# 霰弹枪按"一次装填约 3 秒"处理，不逐发模拟泵动。
	if pellets > 1:
		_reload_duration = 3.0
	ammo = mag_size
	reloading = false
	_reload_timer = 0.0


## 兵种默认护甲。派系没有注入护甲字段时沿用这套，数值与 Factions.BASE_ARMOR 一致。
func _default_armor(kind_: String) -> Dictionary:
	match kind_:
		"heavy":
			return {"level": 3, "helmet": 2, "parts": ["chest", "back", "shoulders", "thighs"]}
		"commander":
			return {"level": 2, "helmet": 2, "parts": ["chest", "back", "shoulders"]}
		"rusher":
			return {"level": 1, "helmet": 0, "parts": ["chest"]}
		"boss":
			# 旧版没有 boss 分支：Boss 在非精英小队派系下会掉到 _default 的 1 级甲、
			# 只护胸/背两片，正面对枪时胳膊和身侧完全不挡弹——这就是"300 血也一碰就碎"
			# 的主因。这里与 Factions.BASE_ARMOR 的 boss 行保持一致。
			return {"level": 3, "helmet": 3, "parts": ["chest", "back", "shoulders",
				"upper_arms", "left_side", "right_side", "thighs", "groin"]}
	return {"level": 1, "helmet": 1, "parts": ["chest", "back"]}


## 巡逻路点：以前只是出生点周围 5 个 ±8 米的固定偏移，敌人一辈子在一个小三角里
## 转圈，既不像哨兵也没有观察街区的作用。现在改成用地图自己的掩体点铺一条环形
## 路线：以出生点为中心按方位切 4 个扇区，每扇区挑一个 9~30 米内、贴着掩体的
## 点。掩体点本来就是"空地 + 有依托"的位置，天然可行走，不需要额外射线探测。
## 自定义瓦片地图（玩家自编）保持原来的固定采样：瓦片掩体点是"墙边 4 个偏移"，
## 语义与程序化地图不同，不在这次优化范围内。
const PATROL_ROUTE_MIN := 9.0
const PATROL_ROUTE_MAX := 30.0
const PATROL_ROUTE_SECTORS := 4


func _set_patrol_near_spawn() -> void:
	patrol_index = 0
	var base := global_position
	var route := _patrol_route(base)
	if route.size() < 2:
		patrol_points = _patrol_fallback(base)
		return
	patrol_points = route


## 旧的固定偏移路线：地图没有掩体点、或自定义瓦片地图时兜底。
func _patrol_fallback(base: Vector3) -> Array[Vector3]:
	var out: Array[Vector3] = []
	var offsets := [
		Vector3(0, 0, 0), Vector3(8, 0, 4), Vector3(-8, 0, 4),
		Vector3(6, 0, -6), Vector3(-6, 0, -6),
	]
	# 巡逻点必须留在场地内。旧版写死 ±36（80 米地图），大地图上会把远处的哨兵
	# 全部拽向地图中央，出生点的防御意义就没了。
	var limit := 36.0
	if level != null:
		limit = maxf(level.arena_extent() - 3.0, 36.0)
	for off in offsets:
		var p: Vector3 = base + off
		p.y = 0.1
		p.x = clampf(p.x, -limit, limit)
		p.z = clampf(p.z, -limit, limit)
		out.append(p)
	return out


func _patrol_route(base: Vector3) -> Array[Vector3]:
	if level == null or GameState.map_id == "custom":
		return []
	if level.cover_points.is_empty():
		return []
	var buckets: Array = [[], [], [], []]
	for point in level.cover_points:
		var pos: Vector3 = point["pos"]
		var dx := pos.x - base.x
		var dz := pos.z - base.z
		var d := sqrt(dx * dx + dz * dz)
		if d < PATROL_ROUTE_MIN or d > PATROL_ROUTE_MAX:
			continue
		# 只收和出生点差不多高的点：楼板、屋顶、阳台上的掩体点不参与地面巡逻。
		if absf(pos.y - base.y) > 2.0:
			continue
		var ang := atan2(dz, dx)
		var sector := clampi(
			int(fposmod(ang + PI, TAU) / (TAU / float(PATROL_ROUTE_SECTORS))),
			0, PATROL_ROUTE_SECTORS - 1)
		buckets[sector].append(pos)
	var route: Array[Vector3] = []
	for bucket: Array in buckets:
		if bucket.is_empty():
			continue
		bucket.sort_custom(func(a: Vector3, b: Vector3) -> bool:
			return a.distance_squared_to(base) < b.distance_squared_to(base)
		)
		# 每扇区在最近的 3 个里随机取一个：同一个出生点出来的几个哨兵不会挤同一条线。
		route.append(bucket[randi() % mini(bucket.size(), 3)])
	return route


## 订阅玩家开火信号：枪声不依赖视线，隔墙也能暴露大致方位。
func _bind_player_signals() -> void:
	if player == null or player.weapon == null:
		return
	if not player.weapon.fired.is_connected(_on_player_fired):
		player.weapon.fired.connect(_on_player_fired)


func _on_player_fired() -> void:
	_player_fired_time = _now()


## 非有限物理量纵深防御：上游偶发 NaN 速度/位置不得积进 CharacterBody 变换，
## 否则 move_and_slide 会把 NaN 写进 global_position，触发引擎「Object went too far away」
## 与 _check_sight 的非有限归一化告警（round7 career_live 间歇复现）。
var _sanity_pos := Vector3.ZERO
var _sanity_ready := false


func _sanitize_body_motion() -> void:
	if not velocity.is_finite():
		velocity = Vector3.ZERO
	if velocity.length() > 40.0:
		velocity = velocity.normalized() * 40.0
	if global_position.is_finite():
		_sanity_pos = global_position
		_sanity_ready = true
	elif _sanity_ready:
		global_position = _sanity_pos
		velocity = Vector3.ZERO


func _physics_process(delta: float) -> void:
	if state == State.DEAD:
		# 死后唯一还要跑的：推进倒地过渡。走完 0.45 秒才拆碎块，
		# 拆早了视觉上就是「站着瞬间炸成一堆方块」。
		_tick_death_pose(delta)
		return
	_sanitize_body_motion()
	# 所有距离都按物理帧跑完整 AI：不再按距离跳帧，也不因玩家看向自己而提频。
	# 后台决策任务只在这里取结果；没算完就沿用上一帧决策，绝不阻塞主线程。
	_poll_ai_jobs()
	var dist_sq := INF
	if player != null:
		dist_sq = global_position.distance_squared_to(player.global_position)
	_update_visual_lod(dist_sq)
	_ladder_climb_cooldown = maxf(0.0, _ladder_climb_cooldown - delta)
	# 脱困侧移/换位侧移的计时：即使本帧被某个分支提前 return 也要正常过期，
	# 否则一次卡墙会留下永久生效的偏移。
	_unstick_timer = maxf(0.0, _unstick_timer - delta)
	_block_shift_timer = maxf(0.0, _block_shift_timer - delta)
	_block_time = maxf(0.0, _block_time - delta * 0.5)
	# 失血不分状态推进：被压制、致盲、跑位时血一样在流。掉到 0 就地阵亡。
	_tick_bleeding(delta)
	if state == State.DEAD:
		return
	# 换弹计时放在最前面：躲手雷、致盲乱走期间也应该继续装弹，
	# 否则被手雷逼退一次，敌人就能靠"不换弹"拖住整个节奏。
	_update_reload(delta)
	# 压制计时必须在所有 return 分支之前推进，撤退/致盲期间也要持续衰减。
	_update_suppression(delta)
	# 姿态更新必须全部早于 return 分支：躲手雷、致盲、压制撤退时
	# 以前会跳过 _update_lean，身体歪着平移 0.3 米就一直留在那里。
	# 顺序：lean → 步态 → 蹲姿；蹲姿最后才能量到本帧真实的踝抬升量，
	# 否则走路时脚会浮空/陷地。
	_update_lean(delta)
	_update_walk_animation(delta)
	_update_crouch(delta)
	# 对空还击：放在状态机之前，跟巡逻/交火/撤退哪一路都无关——
	# 支援直升机在头顶扫射时，地面守军抬头打它，不会因为"没看见玩家"就装作没这回事。
	_try_fire_air(delta)
	# Boss 阶段推进同样放在早退之前：被闪光、被压制的时候血被扣下去也要切阶段。
	_update_phase()
	if kind == "boss" and not _summon_done:
		_tick_summon_cast(delta)
		# 读条期间站桩：不移动、不开火，给玩家一个看得懂的打断窗口。
		if _summon_cast > 0.0:
			return

	# 脚边的破片雷优先于一切战术（包括致盲后的乱走）：先跑出爆炸半径。
	if _grenade_flee_timer > 0.0:
		_grenade_flee_timer = maxf(0.0, _grenade_flee_timer - delta)
		_flee_grenade(delta)
		return
	_grenade_scan_timer -= delta
	if _grenade_scan_timer <= 0.0:
		_grenade_scan_timer = 0.15
		var danger := _nearest_grenade_danger()
		# 支援投掷物同理：看到（或听到）呼叫标记就离开落点圈，别等炮弹落下来。
		# 距离判定与半径都在 Support.INCOMING_RADIUS 里，这里只负责"跑"。
		var support_zone := Vector3.ZERO
		if danger == Vector3.ZERO and Support.has_method("danger_spot"):
			support_zone = Support.danger_spot(global_position)
			if support_zone != Vector3.ZERO:
				danger = support_zone
		if danger != Vector3.ZERO:
			_grenade_flee_from = danger
			# 支援的落点圈比一颗手雷大得多：跑得更远、持续更久，才可能真的跑出去。
			if support_zone != Vector3.ZERO:
				_grenade_flee_timer = 2.2
				_grenade_flee_distance = 14.0
				# 支援落点圈不是"躲一颗手雷"而是"离开这片区域"：叠一层压制，
				# 让既有的"脱离火线"逻辑接手（它会绕路重新选位，比直线后撤跑得远）。
				add_suppression(34.0, support_zone)
			else:
				_grenade_flee_timer = 1.0
				_grenade_flee_distance = 5.0
			_react_timer = 0.0
			_burst_left = 0

	# 被闪光弹致盲：完全脱离战术层，只在原地附近乱走、朝随机方向打点射。
	# 放在所有感知/GOAP 之前，才能保证他们确实"看不见"而不是照常压枪。
	if blinded > 0.0:
		_do_blinded(delta)
		return

	# 被压制：先脱离火线。期间不感知、不规划、不开火，只跑位。
	if _suppress_retreat > 0.0:
		_do_suppression_retreat(delta)
		_update_enemy_footsteps(delta)
		return

	# 脱离交火后自行包扎：站桩 3 秒、可被打断，读完就止血。
	# 放在压制撤退之后：还在跑位、头顶有子弹的时候不处理伤口。
	if _tick_bandage(delta):
		_update_enemy_footsteps(delta)
		return
	# 医疗兵：附近有伤号就跑去救人，读条期间不开火也不移动。
	if kind == "medic" and _tick_medic(delta):
		_update_enemy_footsteps(delta)
		return

	_commander_tick(delta)
	_perceive(delta)
	_update_hearing(delta)
	_update_goap(delta)
	_update_head_aim(delta)
	_update_death_reaction(delta)
	_update_grenade(delta)

	if _goap_action == "retreat":
		_do_retreat(delta)
	else:
		match state:
			State.PATROL:
				_do_patrol(delta)
			State.INVESTIGATE:
				_do_investigate(delta)
			State.COMBAT:
				_do_combat(delta)
			State.SEARCH:
				_do_search(delta)

	# 看不到玩家时，短暂转头看向倒下的队友。
	if _death_react_timer > 0.0 and not can_see_player:
		_face_toward(_death_react_pos, delta)

	_update_enemy_footsteps(delta)


## Boss 阶段：按血量阈值单调推进（>66% 正常 / 33%~66% 召唤支援 / <33% 狂暴）。
## 只对 kind == "boss" 生效，其它兵种不碰这段。
func _update_phase() -> void:
	if kind != "boss" or max_health <= 0.0:
		return
	var ratio := health / max_health
	var new_phase := 1 if ratio > 0.66 else (2 if ratio > 0.33 else 3)
	if new_phase <= _phase:
		return
	_phase = new_phase
	_on_phase_change()


func _on_phase_change() -> void:
	if _phase == 2:
		# 二阶段撒两名支援兵 + 一轮迫击炮急袭，但先抬手 1.2 秒读条：
		# 玩家在这 1.2 秒里打够伤害就能打断，读条读完才算 Boss 成功召唤。
		_start_summon_cast()
		return
	if _phase == 3:
		# 狂暴起点：每日任务「狂暴下存活」从这里开始计秒。
		GameState.boss_enrage_msec = Time.get_ticks_msec()
		# 狂暴：直接把现有字段乘一次，不另起倍率变量。
		# combat_speed 也被 investigate/search 使用，所以残血 Boss 追人也会变快，
		# 这正是想要的效果：要么拉开距离跟它磨，要么就被它缠上。
		combat_speed *= 1.3
		reaction_time *= 0.5
		spread_mult *= 0.6
		# 残血再叫一发导弹，逼玩家离开掩体换位置。
		Support.request_support("missile", _support_target(), false)


## 二阶段召唤读条：开始 / 完成 / 被打断。
func _start_summon_cast() -> void:
	if _phase < 2 or _summon_done or _summon_cast > 0.0:
		return
	_summon_cast = SUMMON_CAST_TIME
	_summon_cast_damage = 0.0


func _finish_summon_cast() -> void:
	_summon_cast = 0.0
	_summon_cast_damage = 0.0
	_summon_done = true
	if squad != null:
		squad.request_summon_support(self)
	Support.request_support("mortar", _support_target(), false)


func _interrupt_summon() -> void:
	_summon_cast = 0.0
	_summon_cast_damage = 0.0
	_summon_retry = SUMMON_CAST_RETRY
	_summon_interrupts += 1
	GameState.daily.report("boss_interrupt", 1, GameState._daily_ctx())


## 读条 tick：递减读条/重试计时，读完则真的召兵，重试到期则重新抬手。
func _tick_summon_cast(delta: float) -> void:
	if _summon_cast > 0.0:
		_summon_cast = maxf(0.0, _summon_cast - delta)
		if _summon_cast <= 0.0:
			_finish_summon_cast()
		return
	if _summon_retry > 0.0:
		_summon_retry = maxf(0.0, _summon_retry - delta)
		if _summon_retry > 0.0:
			return
	if _phase >= 2:
		_start_summon_cast()


## HUD 用：Boss 是否正在抬手召唤（读条期间站桩）。
func is_casting_summon() -> bool:
	return _summon_cast > 0.0


func summon_interrupt_count() -> int:
	return _summon_interrupts

## 支援落点：看得到玩家就压当前位置，否则压最后目击点（不凭空指引）。
func _support_target() -> Vector3:
	if can_see_player and player != null and player.is_alive():
		return player.global_position
	return last_seen_pos


func _commander_tick(delta: float) -> void:
	if not is_commander or squad == null:
		return
	_commander_timer -= delta
	if _commander_timer > 0.0:
		return
	_commander_timer = order_interval
	# 指挥官按战术态势给每个队员分配职责，而不是广播坐标。
	squad.assign_orders()


func _update_death_reaction(delta: float) -> void:
	_death_react_timer = maxf(0.0, _death_react_timer - delta)
	if squad == null:
		return
	var ev: Dictionary = squad.get_recent_death(3.0)
	if ev.is_empty():
		return
	# 同一个阵亡事件只触发一次。
	if absf(float(ev["time"]) - _last_death_time) < 0.001:
		return
	_last_death_time = float(ev["time"])
	var pos: Vector3 = ev["pos"]
	if global_position.distance_to(pos) > 15.0:
		return
	_death_react_timer = 2.0
	_death_react_pos = pos


func _update_grenade(delta: float) -> void:
	_grenade_cooldown = maxf(0.0, _grenade_cooldown - delta)
	if can_see_player:
		_hidden_time = 0.0
	else:
		_hidden_time += delta
	# 投雷不依赖当前状态机（玩家躲起来时可能正在 INVESTIGATE/SEARCH）。
	_try_throw_grenade()


## 听觉：玩家在噪音半径内移动，就把大概位置记进 last_seen_pos。
## can_see_player 保持 false —— 他知道那边有动静，但不知道是谁、具体在哪一米。
func _hear_noise() -> void:
	if player == null or not is_instance_valid(player):
		return
	var radius := float(player.get("noise_radius"))
	if radius <= 0.5:
		return
	if global_position.distance_to(player.global_position) > radius:
		return
	var jitter := Vector3(randf_range(-1.6, 1.6), 0.0, randf_range(-1.6, 1.6))
	last_seen_pos = player.global_position + jitter
	alertness = maxf(alertness, 35.0)


func _perceive(delta: float) -> void:
	# 调试面板隐身：视觉完全失效，并让记忆快速过期，AI 会很快退回巡逻。
	if GameState.test_invisible:
		can_see_player = false
		alertness = maxf(0.0, alertness - delta * 60.0)
		last_seen_time = minf(last_seen_time, _now() - 60.0)
		return
	# 在提前返回之前递减，否则 0.12 秒一轮的感知节流会把 2 秒拖成十几秒。
	_smoke_lure_timer = maxf(0.0, _smoke_lure_timer - delta)
	_perception_timer -= delta
	if _perception_timer > 0.0:
		return
	# 所有距离统一感知频率：不再按距离降频。
	_perception_timer = 0.12
	_hear_noise()

	if player != null and player.weapon != null:
		_player_light_on = player.weapon.is_light_on() \
			or (player.weapon.is_ir_light_on() and _night_vision)
	else:
		_player_light_on = false
	var sighted := _check_sight()
	_update_spotting(sighted, delta)
	if can_see_player:
		var now := _now()
		var seen_body := _aim_body()
		var seen_pos: Vector3 = seen_body.global_position
		# 两次目击的位置差估算玩家速度，失焦后用来预瞄玩家探头的落点。
		if _last_obs_time > 0.0 and now - _last_obs_time > 0.05:
			_observed_player_vel = (seen_pos - _last_obs_pos) / (now - _last_obs_time)
		_last_obs_pos = seen_pos
		_last_obs_time = now
		last_seen_pos = seen_pos
		last_seen_time = now
		alertness = 100.0
		if squad:
			squad.report_contact(global_position, last_seen_pos)
	else:
		alertness = maxf(0.0, alertness - delta * 12.0)
		# 看不见时速度估计慢慢衰减，避免一直朝早已过期的方向预瞄。
		_observed_player_vel = _observed_player_vel.lerp(Vector3.ZERO, 0.12)
		# 烟幕既是遮蔽，也是"这里发生过交火"的信号：吸引敌人摸到烟团查看是真实行为。
		# 只用可疑位置喂给记忆/状态机，不置 can_see_player——隔烟知道方位但打不准。
		if _smoke_lure_timer <= 0.0:
			_smoke_lure_timer = 2.0
			if player != null and player.is_alive() and _now() - last_seen_time > 5.0:
				var cloud := SmokeField.nearest_cloud(global_position, 30.0)
				if not cloud.is_empty():
					_heard_pos = cloud["pos"]
					_heard_time = _now()
					last_seen_pos = _heard_pos
					last_seen_time = _heard_time


## 潜行发现：视线命中只是"暴露"，持续暴露够久才升级成"确认看见"。
## 近处起手快、远处慢；已经交过火的人（alertness 高）反应更快。
## 进度没满时只记可疑位置并转身盯住，不进入开火状态。
func _update_spotting(sighted: bool, delta: float) -> void:
	if not sighted:
		spotting = maxf(0.0, spotting - delta * SPOT_DECAY)
		can_see_player = false
		return
	var body := _aim_body()
	if body == null:
		can_see_player = false
		return
	var dist := global_position.distance_to(body.global_position)
	var span := maxf(4.0, sight_range - 4.0)
	var needed := lerpf(SPOT_TIME_NEAR, SPOT_TIME_FAR, clampf((dist - 4.0) / span, 0.0, 1.0))
	needed *= lerpf(1.0, 0.45, clampf(alertness / 100.0, 0.0, 1.0))
	spotting = minf(1.0, spotting + delta / maxf(0.12, needed))
	if spotting < 1.0:
		can_see_player = false
		if spotting >= SPOT_SUSPICIOUS:
			# 起疑：记下大致方位、转头盯住，并让同队知道"那边有动静"。
			last_seen_pos = body.global_position
			last_seen_time = _now()
			alertness = maxf(alertness, 25.0 + spotting * 45.0)
			if squad and spotting >= 0.6:
				squad.report_contact(global_position, last_seen_pos)
		return
	can_see_player = true


## 玩家的显眼倍率：蹲下缩目标轮廓、静止再降一点，冲刺更容易被余光抓到。
## 联机替身没有 crouch_amount，按站立算。
func _stealth_visibility_mult() -> float:
	if player == null:
		return 1.0
	var mult := 1.0
	var crouch: Variant = player.get("crouch_amount")
	if crouch != null:
		mult *= lerpf(1.0, 0.55, clampf(float(crouch), 0.0, 1.0))
	var v: Variant = player.get("velocity")
	if v is Vector3:
		var speed := Vector2(v.x, v.z).length()
		if speed > 5.4:
			mult *= 1.2
		elif speed < 0.3:
			mult *= 0.8
	return mult


func _update_hearing(delta: float) -> void:
	# 调试面板隐身：脚步声、枪声、无线电定位全部不生效。
	if GameState.test_invisible:
		return
	# 0.2 秒一轮：7 个敌人也没必要每帧做听觉判定。
	_hearing_timer -= delta
	if _hearing_timer > 0.0:
		return
	_hearing_timer = 0.2
	if player == null or not player.is_alive() or can_see_player:
		return

	var dist := global_position.distance_to(_aim_pos())
	var now := _now()
	var flat_speed := Vector2(player.velocity.x, player.velocity.z).length()
	var heard := false
	# 跑步声 25 米内可闻；蹲走 3.2 m/s 低于阈值，玩家可以静音接近。
	if dist <= 25.0 and flat_speed > 4.0:
		heard = true
	# 枪声比脚步传得远：靶场实测 35 米在 288 米的地图上等于"隔壁街区听不见"，
	# 放宽到 60 米，隔着两栋楼也能循声摸过来。消音器按噪声倍率缩短这个半径。
	if not heard and dist <= _gunshot_hearing_range() and now - _player_fired_time <= 0.35:
		heard = true
	# 换弹声：枪机声、弹匣脱落在十几米内很清楚，而且这是真人打仗最常抓的破绽。
	# 听到只记位置（不精确瞄准），真正的价值在 _advance_allowed 里——听到换弹
	# 就敢压上，不用再等队友的压制火力在线。
	if not heard and dist <= 18.0 and player.weapon != null \
			and player.weapon.has_method("is_reloading") and player.weapon.is_reloading():
		heard = true
		_reload_heard_time = now
	# 队友枪声：听不见玩家时，附近队友开火也能循声摸过去。
	# 只喂本地听觉记忆，不 report_contact——避免一个人开枪全图瞬间报点。
	var shot_src := Vector3.ZERO
	if not heard and squad != null:
		var ev: Dictionary = squad.get_recent_shot(0.5)
		if not ev.is_empty() and int(ev["shooter_id"]) != get_instance_id():
			var sp: Vector3 = ev["pos"]
			if global_position.distance_to(sp) <= 60.0:
				heard = true
				shot_src = sp
	if not heard:
		return

	# 只给粗略位置：真实位置外 2~4 米随机偏移，玩家听声后仍要判断从哪边来。
	# 队友枪声的声源是开枪队友的位置，不是玩家。
	var src := player.global_position if shot_src == Vector3.ZERO else shot_src
	var jitter := randf_range(2.0, 4.0)
	var noise_angle := randf() * TAU
	var noisy := src + Vector3(cos(noise_angle), 0.0, sin(noise_angle)) * jitter
	noisy.y = 0.1
	_heard_pos = noisy
	_heard_time = now
	last_seen_pos = noisy
	last_seen_time = now
	# 注意：不设置 can_see_player，AI 知道"那边有声音"，但不会精确瞄准。


## 听觉枪声半径：默认 60 米，装了消音器按噪声倍率缩短（重型消音器约 20 米）。
func _gunshot_hearing_range() -> float:
	var base := 60.0
	if player != null and player.weapon != null \
			and player.weapon.has_method("noise_multiplier"):
		base *= clampf(float(player.weapon.noise_multiplier()), 0.25, 1.0)
	return maxf(base, 12.0)


## 联机时候选不止一个：本机玩家在组 player，别人的替身在组 remote_players。
## 只持有单个 player 引用时，加入者在敌人眼里根本不存在，所以这里按组统一收集。
func _sight_bodies() -> Array:
	var out: Array = []
	if player != null and player.is_alive():
		out.append(player)
	for node in get_tree().get_nodes_in_group("remote_players"):
		if node is Node3D and node.get("dead") != true:
			out.append(node)
	return out


## 当前瞄准/射击的身体：优先被看见的那个，没看见就退回本机玩家。
func _aim_body() -> Node3D:
	if _sight_target != null and is_instance_valid(_sight_target):
		return _sight_target
	return player


## 目标位置：有锁定目标就用他，没有就退回最后一次目击点。
func _aim_pos() -> Vector3:
	var body := _aim_body()
	if body != null:
		return body.global_position
	return last_seen_pos


## 一个身体是否还活着（本机 Player 与联机替身的接口不同，统一在这里收口）。
func _body_alive(body) -> bool:
	if body == null or not is_instance_valid(body):
		return false
	if body.has_method("is_alive"):
		return bool(body.is_alive())
	return body.get("dead") != true


## 当前还有没有活着的目标可打。
## 以前所有开火分支都只看本机 player：合作模式里主机倒地、队友还站着的时候，
## 敌人会集体停火、站着等队友扶人——这不是"智能"，是没看见人。
func _live_target_body() -> Node3D:
	var body := _aim_body()
	if body is Node3D and _body_alive(body):
		return body as Node3D
	# 常见路径（本机玩家还活着）在上面就返回了，只有他倒下时才扫替身组。
	if player != null and _body_alive(player):
		return player
	for other in get_tree().get_nodes_in_group("remote_players"):
		if other is Node3D and _body_alive(other):
			return other as Node3D
	return null


## 目标的身体速度（用于提前量/追击预判）。没有 velocity 的替身返回零。
func _target_velocity() -> Vector3:
	var body := _live_target_body()
	if body == null:
		return Vector3.ZERO
	var v = body.get("velocity")
	if v is Vector3:
		return v
	return Vector3.ZERO


func _check_sight() -> bool:
	# 被闪光弹致盲期间完全没有视觉，哪怕玩家站在面前。
	if blinded > 0.0:
		return false
	if player == null:
		return false
	# 眼位在 Head 下：探头压低、侧身都会自动跟随，不再用固定的 1.55 米。
	var eye := _eye_marker.global_position if _eye_marker != null else global_position + Vector3(0, 1.55, 0)

	var effective_range := sight_range
	if GameState.night_mode:
		# 夜间裸眼几乎看不见，只有戴夜视仪的敌人能在稍远距离发现；
		# 手电和枪口焰会短暂把玩家"点亮"，枪口焰窗口要长于 0.12 秒感知节流。
		effective_range = NIGHT_NVG_SIGHT_RANGE if _night_vision else NIGHT_SIGHT_RANGE
		# 玩家把路灯与建筑灯全关了：夜里的裸眼敌人彻底抓瞎，这是"关灯潜入"的
		# 战术价值所在。戴夜视仪的敌人不受影响——他们本来就只靠微光。
		if not _night_vision and not GameState.lights_enabled:
			effective_range *= 0.6
		if _player_light_on:
			effective_range = maxf(effective_range, FLASHLIGHT_SIGHT_RANGE)
		if _now() - _player_fired_time <= MUZZLE_FLASH_EXPOSE:
			# 消音器把枪口焰压小后，夜里被"点亮"的距离也跟着缩短。
			var flash_dist := MUZZLE_FLASH_SIGHT_RANGE
			if player.weapon != null and player.weapon.has_method("flash_multiplier"):
				flash_dist *= clampf(float(player.weapon.flash_multiplier()), 0.2, 1.0)
			effective_range = maxf(effective_range, flash_dist)

	# 潜行可见度：蹲下缩目标轮廓、慢走更不显眼；冲刺更容易被余光抓到。
	# 必须放在夜间/手电/枪口焰之后——那三段会整体重写 effective_range。
	effective_range *= _stealth_visibility_mult()

	# 警戒度接入视距：刚交过火/被压制的敌人看得更远，最多 +15%。
	# 放在夜间/手电/枪口焰之后，否则夜间分支会把这里覆盖掉。
	# 巡逻状态的 alertness 恒为 0，所以"没交过火"时基础视距完全不变。
	effective_range *= 1.0 + clampf(alertness / 100.0, 0.0, 1.0) * 0.15

	var forward := -global_basis.z
	var space := get_world_3d().direct_space_state
	# 胸和头各打一条：只露半个脑袋也算看见，但墙/烟挡住的那条不生效。
	# 联机时候选不止本机玩家，逐个体检，哪个先被看见就锁定哪个。
	# 锁定规则：所有可见目标里取最近的一个（以前是"表里排前面的优先"，
	# 两个人站在一起时会死盯远处那个，对贴脸的人视而不见）。
	var best_body: Node3D = null
	var best_dist := INF
	var best_priority := -INF
	for body in _sight_bodies():
		var body3d := body as Node3D
		if body3d == null:
			continue
		var point: Vector3 = body3d.global_position
		var targets: Array[Vector3] = [point + Vector3(0, 1.15, 0)]
		var head_node = body.get("head")
		if head_node is Node3D:
			targets.append((head_node as Node3D).global_position)
		else:
			targets.append(point + Vector3(0, 1.6, 0))
		for target in targets:
			if not target.is_finite() or not eye.is_finite():
				continue
			var to_target := target - eye
			var dist := to_target.length()
			if dist > effective_range:
				continue
			if forward.dot(to_target.normalized()) < SIGHT_MIN_DOT:
				continue
			# 先查烟幕再打射线：既让烟真实挡视线，也省掉一次必然被挡的物理查询。
			# 带热成像的敌人能看穿烟雾，不受这一条限制。
			if not _thermal_ai and SmokeField.blocks_segment(eye, target):
				continue
			if _sight_query == null:
				_sight_query = PhysicsRayQueryParameters3D.create(eye, target, 1)
				_sight_query.exclude = [get_rid()]
			_sight_query.from = eye
			_sight_query.to = target
			if space.intersect_ray(_sight_query).is_empty():
				# 优先级：刚开过枪的目标 > 更近的目标。刚打完一枪的人枪口焰还在，
				# 视线自然先被拉过去；这比"谁在列表前面"合理，也不会让人被贴脸。
				var priority := 0.0
				if body == player and _now() - _player_fired_time <= 1.0:
					priority = 1.0
				if priority > best_priority or (priority == best_priority and dist < best_dist):
					best_priority = priority
					best_dist = dist
					best_body = body3d
				break
	_sight_target = best_body
	return best_body != null

# ================================================================ 手雷规避

## 9 米内最近的未爆破片雷位置；没有就返回零向量。烟雾/闪光不算危险。
func _nearest_grenade_danger() -> Vector3:
	var best := Vector3.ZERO
	var best_d := 9.0
	for node in get_tree().get_nodes_in_group("grenades"):
		if not is_instance_valid(node) or not node.has_method("is_hazard"):
			continue
		if not node.is_hazard():
			continue
		var d: float = global_position.distance_to(node.global_position)
		if d < best_d:
			best_d = d
			best = node.global_position
	return best


## 朝远离落点的方向跑。用近距直行而不是寻路：逃跑时不能因为路径绕回而往回撞。
func _flee_grenade(delta: float) -> void:
	var away := global_position - _grenade_flee_from
	away.y = 0.0
	if away.length() < 0.1:
		away = -global_basis.z
	var target := global_position + away.normalized() * _grenade_flee_distance
	target.y = 0.1
	_climb_to(target, delta)
	_update_walk_animation(delta)
	_update_enemy_footsteps(delta)


# ================================================================ 闪光致盲

## 闪光弹调用：duration 秒内失去视觉，在触发点附近乱走、朝随机方向打短点射。
func blind(duration: float) -> void:
	if duration <= 0.0 or state == State.DEAD:
		return
	# 连续吃闪只延长不叠加：一屋子闪光弹不应该把人永久钉死。
	blinded = maxf(blinded, duration)
	_blind_anchor = global_position
	_blind_target = Vector3.ZERO
	_blind_move_timer = 0.0
	_blind_fire_timer = randf_range(0.3, 0.8)
	_blind_burst = 0
	can_see_player = false


func _do_blinded(delta: float) -> void:
	blinded = maxf(0.0, blinded - delta)
	if blinded <= 0.0:
		# 恢复视觉：清掉随机目标，下一帧交回感知/GOAP 重新决策。
		_blind_target = Vector3.ZERO
		_blind_burst = 0
		_react_timer = 0.0
		_goap_timer = 0.0
		return

	# 小范围乱走：每 1.5~2.5 秒在致盲点周围 4 米内换一个落脚点。
	_blind_move_timer -= delta
	if _blind_move_timer <= 0.0 or _blind_target == Vector3.ZERO:
		_blind_move_timer = randf_range(1.5, 2.5)
		var angle := randf() * TAU
		var radius := randf_range(1.0, 4.0)
		_blind_target = _blind_anchor + Vector3(cos(angle), 0.0, sin(angle)) * radius
		_blind_target.y = 0.1
	# face_override 传落脚点：致盲时不该继续"面朝玩家"，那看起来像在瞄准。
	_move_to(_blind_target, patrol_speed * 0.55, delta, _blind_target)
	_update_walk_animation(delta)
	_update_enemy_footsteps(delta)

	# 2~3 发一梭，间隔 0.8~1.6 秒，枪口方向随机且背离玩家。
	_blind_fire_timer -= delta
	if _blind_fire_timer <= 0.0 and _blind_burst <= 0:
		_blind_fire_timer = randf_range(0.8, 1.6)
		_blind_burst = randi_range(2, 3)
		_blind_shot_timer = 0.0
	if _blind_burst > 0:
		_blind_shot_timer -= delta
		if _blind_shot_timer <= 0.0:
			_blind_shot_timer = 0.12
			_blind_burst -= 1
			_fire_wild_shot()


## 盲射：朝背对玩家的随机方向开枪，只出火光、枪声和弹孔，不结算任何伤害。
func _fire_wild_shot() -> void:
	var eye := global_position + Vector3(0, 1.5, 0)
	var dir := -global_basis.z
	if player != null:
		# 从"背离玩家"的方向出发再随机甩 70 度，保证枪口不会扫到玩家。
		var away := eye - player.global_position
		away.y = 0.0
		if away.length() > 0.1:
			dir = away.normalized()
	dir = dir.rotated(Vector3.UP, randf_range(-1.2, 1.2))
	dir.y = randf_range(-0.2, 0.4)
	dir = dir.normalized()

	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(eye, eye + dir * 45.0, 1)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)
	_muzzle_flash()
	Sfx.play_at("enemy_shot", eye, -9.0, randf_range(0.9, 1.1))
	if squad != null:
		squad.note_shot(self, global_position)
	if not hit.is_empty():
		HitFx.bullet_hole(hit.position, hit.normal, HitFx.surface_kind_of(hit.collider))


# ================================================================ 被压制

## 玩家火力覆盖：弹着点靠近、打中护甲或身体都会累积压制值。
## 压制越满越容易触发撤退；连续被扫射会反复触发，这就是压制该有的效果。
func add_suppression(amount: float, from_pos := Vector3.ZERO) -> void:
	if state == State.DEAD or amount <= 0.0:
		return
	suppression = minf(100.0, suppression + amount)
	_suppress_delay = 0.6
	alertness = 100.0
	if from_pos != Vector3.ZERO:
		_suppress_source = from_pos
	# 压到临界值的一半就向队友喊一轮反压制：以前这里只会全队收手（squad 只是不派包抄手），
	# 玩家的机枪能把整队锁在掩体后面没人还击。
	if squad != null and suppression >= SUPPRESS_THRESHOLD * 0.5 and _counter_fire_timer <= 0.0:
		squad.request_counter_fire(
			self, _suppress_source if _suppress_source != Vector3.ZERO else last_seen_pos)
	if squad != null:
		squad.note_suppression(self)
	if suppression >= SUPPRESS_THRESHOLD and _suppress_retreat <= 0.0 and blinded <= 0.0:
		_start_suppressed_retreat()


## 压制值衰减与撤退计时。撤退结束那一帧把控制权交回指挥官重新安排。
func _update_suppression(delta: float) -> void:
	if _counter_fire_timer > 0.0:
		_counter_fire_timer = maxf(0.0, _counter_fire_timer - delta)
	if _suppress_delay > 0.0:
		_suppress_delay = maxf(0.0, _suppress_delay - delta)
	else:
		suppression = maxf(0.0, suppression - 22.0 * delta)
	if _suppress_retreat > 0.0:
		_suppress_retreat = maxf(0.0, _suppress_retreat - delta)
		if _suppress_retreat <= 0.0:
			suppression = minf(suppression, SUPPRESS_THRESHOLD * 0.6)
			_goap_timer = 0.0
			_react_timer = 0.0
			if squad != null:
				squad.request_replan(self)


## 触发一次脱离火线：挑一个更远离威胁源的掩体，1.6 秒内只跑位不交战。
## 队友接到"压回去"的指令时调用：朝压制源压制射击 duration 秒。
## 只有在看不见玩家时才用预瞄分支打这个点——看得见玩家时正常开火更好。
func set_counter_fire(pos: Vector3, duration: float) -> void:
	if pos == Vector3.ZERO or duration <= 0.0:
		return
	_counter_fire_pos = pos
	_counter_fire_timer = maxf(_counter_fire_timer, duration)
	_react_timer = 0.0


## 是否正在因为被压制而脱离火线。squad 挑反压手时要跳过这类人（腾不出手）。
func is_retreating_from_suppression() -> bool:
	return _suppress_retreat > 0.0


func _start_suppressed_retreat() -> void:
	_suppress_retreat = SUPPRESS_RETREAT_TIME
	_burst_left = 0
	_react_timer = 0.0
	_choose_retreat_cover()
	if not has_cover:
		cover_target = global_position + _away_from_source() * 6.0
		has_cover = false
	if squad != null and player != null and is_instance_valid(player):
		squad.report_contact(global_position, player.global_position)


## 撤退掩体：只考虑 16 米内、且确实比当前位置更远离威胁源的候选。
## 评分优先"离威胁源远"和"离自己近"，能挡住威胁源视线的点额外加分。
func _choose_retreat_cover() -> void:
	has_cover = false
	if level == null or level.cover_points.is_empty():
		return
	# 玩家无效时退回最近一次压制来源，保证没有 Player 引用也能选点。
	var threat := _suppress_source
	if player != null and is_instance_valid(player):
		threat = player.global_position
	var my_dist := global_position.distance_to(threat)
	var best_score := -INF
	var best_pos := Vector3.ZERO
	for point in level.cover_points:
		var pos: Vector3 = point["pos"]
		var d_me := pos.distance_to(global_position)
		if d_me > 16.0:
			continue
		var d_src := pos.distance_to(threat)
		# 必须真的更远或至少不更近，别把"撤到更靠近枪口的地方"当成掩体。
		if d_src < my_dist - 1.0:
			continue
		var score := d_src * 0.5 - d_me * 0.4
		# _is_occluded 内部自己加高度偏移，这里传原始位置即可。
		if _is_occluded(threat, pos):
			score += 60.0
		if score > best_score:
			best_score = score
			best_pos = pos
			has_cover = true
	if has_cover:
		cover_target = best_pos


## 远离火力来源的水平方向；没有来源时用自身朝向兜底。
func _away_from_source() -> Vector3:
	var source := _suppress_source
	if source == Vector3.ZERO and player != null and is_instance_valid(player):
		source = player.global_position
	var away := global_position - source
	away.y = 0.0
	if away.length() < 0.1:
		away = global_basis.z
		away.y = 0.0
	return away.normalized()


## 脱离火线期间：跑到掩体或后撤点就站住，枪口仍朝玩家/最后目击点。
func _do_suppression_retreat(delta: float) -> void:
	var target := cover_target if has_cover else global_position + _away_from_source() * 6.0
	target.y = 0.1
	if global_position.distance_to(target) > 1.2:
		_move_to(target, combat_speed * 1.15, delta)
	else:
		_stand_still(delta)
	if player != null and is_instance_valid(player):
		_face_toward(_aim_pos(), delta)


func _update_goap(delta: float) -> void:
	# 读取指挥官给自己的职责；指挥链断了就退回各自为战。
	if squad != null and not is_commander:
		_order = squad.get_order_for(self) if squad.is_leader_alive() else 0

	# 职责变化时清空包夹/突入进度，新命令重新从接近锚点开始。
	if _order != _last_order:
		_last_order = _order
		if _order != Squad.Order.FLANK:
			_flank_stage = 0
			_flank_observe = 0.0
			_flank_approach = 0.0
		if _order != Squad.Order.ENTRY:
			_entry_follow_timer = 0.0
			_entry_ready_wait = 0.0

	# 每 0.35 秒重新规划一次，动作执行沿用下面的状态机；不按距离放宽间隔。
	_goap_timer -= delta
	if _goap_timer <= 0.0:
		_goap_timer = 0.35
		_replan()
	_apply_goap_action()


## 规划提交到 WorkerThreadPool：world/goal 都是纯数据快照，action 表是只读静态缓存。
## 任务只跑 GoapPlanner.plan，不碰节点/物理/信号；结果在主线程 _poll_ai_jobs 取回。
func _replan() -> void:
	# 上一轮还没算完：沿用当时的 _goap_action，等结果回来再换，避免乱序覆盖。
	if _goap_pending:
		return
	var world := _build_world_state()
	var snapshot := {
		"world": world,
		"goals": _goap_goals(world),
		"actions": _goap_actions(),
		"scale": _action_cost_scale(world),
	}
	_goap_result = {}
	_goap_task = WorkerThreadPool.add_task(
		Callable(get_script(), "_goap_job").bind(snapshot, _goap_result), false, "enemy_goap")
	_goap_pending = true


## worker 侧纯函数：输入快照，输出动作名序列。禁止访问任何 Node。
static func _goap_job(snapshot: Dictionary, out: Dictionary) -> void:
	var best: Dictionary = GoapPlanner.plan_best(
			snapshot["world"], snapshot["goals"], snapshot["actions"], snapshot["scale"])
	var names: Array = []
	for action in best["plan"]:
		names.append(str(action.name))
	out["plan"] = names
	out["goal"] = int(best["index"])


func _apply_goap_result() -> void:
	var names: Array = _goap_result.get("plan", [])
	if names.is_empty():
		# 所有候选目标这一帧都无解：保住上一个决策，绝不掉回巡逻。
		# 过去是单目标（残血 → safe），一旦场上没有可用掩体，retreat 的前置不满足，
		# 规划器返回空计划 → _goap_action 掉成 "patrol"，正在挨打的敌人会转身走开。
		return
	var prev_action := _goap_action
	_goap_plan = names
	_goap_action = str(names[0])
	_goap_goal = int(_goap_result.get("goal", -1))
	# 退出撤退：下一次再撤要重新喊掩护、重新挑落点。
	if prev_action == "retreat" and _goap_action != "retreat":
		_retreat_called = false
		_retreat_timer = 0.0
		_retreat_point = Vector3.ZERO


## 每物理帧开头取后台决策结果：已完成才 wait（此时不阻塞），未完成直接跳过。
func _poll_ai_jobs() -> void:
	if _cover_pending and WorkerThreadPool.is_task_completed(_cover_task):
		WorkerThreadPool.wait_for_task_completion(_cover_task)
		_cover_pending = false
		_apply_cover_result()
	if _goap_pending and WorkerThreadPool.is_task_completed(_goap_task):
		WorkerThreadPool.wait_for_task_completion(_goap_task)
		_goap_pending = false
		_apply_goap_result()


## 节点退场/阵亡时把挂起的任务收掉，避免 WorkerThreadPool 里留下没人 join 的任务。
func _wait_ai_jobs() -> void:
	if _cover_pending:
		WorkerThreadPool.wait_for_task_completion(_cover_task)
		_cover_pending = false
	if _goap_pending:
		WorkerThreadPool.wait_for_task_completion(_goap_task)
		_goap_pending = false


func _build_world_state() -> Dictionary:
	# 指挥官存活时，把共享情报当作"有记忆"。
	if squad and squad.is_leader_alive():
		var shared: Dictionary = squad.get_shared_contact()
		var order: Dictionary = squad.get_order()
		if not order.is_empty():
			shared = order
		if not shared.is_empty() and _now() - shared["time"] < MEMORY_SECONDS:
			last_seen_pos = shared["pos"]
			last_seen_time = shared["time"]

	# 指挥官共享情报可能比本地听到的脚步/枪声旧，本地新声音优先。
	if _heard_time > last_seen_time and _now() - _heard_time < MEMORY_SECONDS:
		last_seen_pos = _heard_pos
		last_seen_time = _heard_time

	var near_cover := has_cover and global_position.distance_to(cover_target) < 2.0
	var in_range := can_see_player and player != null \
		and global_position.distance_to(_aim_pos()) <= fire_range

	return {
		"has_target": can_see_player,
		"target_memory": _now() - last_seen_time < MEMORY_SECONDS,
		"has_cover": has_cover,
		"in_cover": near_cover,
		"target_in_range": in_range,
		"low_health": health < max_health * 0.35 and _pressed_by_target(),
		# 对面快不快死：残血对枪时决定"撤"还是"补刀"，见 _action_cost_scale。
		"target_hurt": _target_health_ratio() < 0.35,
		"grenade_ready": grenades > 0 and _grenade_cooldown <= 0.0,
		# 指挥层事实：压制职责/被压程度/交叉火力是否成型，供成本账本 shaping。
		"order_suppress": _order == Squad.Order.SUPPRESS \
			and squad != null and squad.is_leader_alive(),
		"suppressed": suppression >= CROUCH_SUPPRESS,
		"crossfire_ready": squad != null and squad.crossfire_ready(),
	}


## 是否被目标逼到近处。GOAP 里的 "low_health" 用它当附加条件：
## 血少 **且** 距离近才算危机，才值得放弃交火去撤；血少但已经拉开一条街，
## 继续退就是逃跑，该站住对枪。拿不到目标位置时按"被逼近"处理，
## 保住原来"血少先撤"的行为，不因为缺数据让人站着发呆。
func _pressed_by_target() -> bool:
	var body := _live_target_body()
	if body == null:
		return true
	return global_position.distance_to(body.global_position) <= RETREAT_MAX_DIST


## 目标当前血量比例 0..1。拿不到就当满血：宁可少给一次"补刀"激励，也不乱补。
func _target_health_ratio() -> float:
	var body := _live_target_body()
	if body == null:
		return 1.0
	var hp: Variant = body.get("health")
	var max_hp: Variant = body.get("max_health")
	if hp == null:
		# 本地玩家没有 HP：用血容量比例代替，补刀判断照样成立。
		if body.has_method("blood_ratio"):
			return clampf(float(body.call("blood_ratio")), 0.0, 1.0)
		return 1.0
	# 联机替身只同步 0..100 的血量比例、没有上限字段，比例本身就是 0..100。
	var cap := float(max_hp) if max_hp != null else 100.0
	if cap <= 0.0:
		return 1.0
	return clampf(float(hp) / cap, 0.0, 1.0)


## 候选目标集：只列这一帧有意义的目标，选哪个交给规划器比成本。
## 这里靠前的目标在成本打平时胜出（plan_best 用严格小于）。
##
## 关键点：**有目标时不给"巡逻"兜底**。把巡逻也塞进候选的话，它 2.0 的成本会压过
## "无掩体硬打"的 attack_open(3.0)，敌人就会在枪口底下转身走开。
func _goap_goals(world: Dictionary) -> Array:
	var goals: Array = []
	# 残血先想撤；场上没有掩体会让这个目标无解，规划器自然落到"打"上。
	if world["low_health"]:
		goals.append({"safe": true})
	if world["has_target"]:
		goals.append({"target_dead": true})
	elif world["target_memory"]:
		goals.append({"has_target": true})
	else:
		goals.append({"patrolling": true})
	return goals


## 成本账本：同一套动作在不同局势下算不同的账。
## 血量低于 35% 时"站着对枪"变贵（×1.5）、"撤"变便宜（×0.7）；
## 但对面也快死了（<35%）就反过来——值得拿剩下的血换这个击杀，不再一味后撤。
## 已经在掩体里时 attack 计划只有一步（1.0），乘 0.55 后压过撤退的 1.8，补刀才会成立。
func _action_cost_scale(world: Dictionary) -> Dictionary:
	var scale := {}
	# 指挥层 shaping：压制手不离火线；被压住的人不站着硬打、先找掩体；
	# 交叉火力成型时鼓励推进手借窗口压上（压制手自己不吃这条）。
	if world.get("order_suppress", false):
		scale["advance"] = 2.2
		scale["investigate"] = 1.6
	if world.get("suppressed", false):
		scale["attack_open"] = 1.6
		scale["seek_cover"] = 0.6
	if world.get("crossfire_ready", false) and not world.get("order_suppress", false):
		scale["advance"] = minf(float(scale.get("advance", 1.0)), 0.8)
	if not world["low_health"]:
		return scale
	if world["target_hurt"]:
		scale["attack"] = 0.55
		scale["attack_open"] = 0.8
		scale["retreat"] = 1.8
	else:
		scale["attack"] = 1.5
		scale["attack_open"] = 1.5
		scale["retreat"] = 0.7
	return scale


# 动作表是纯数据（GoapAction 的 is_valid/apply 都只读，apply 自己复制状态），
# 静态缓存一份即可。以前每次重规划都新建 7 个 GoapAction + 14 个条件/效果字典，
# 32 个敌人约每秒 640 个对象，全部是垃圾。
static var _goap_action_cache: Array = []


func _goap_actions() -> Array:
	if _goap_action_cache.is_empty():
		_goap_action_cache = [
			GoapAction.new("seek_cover", {"has_cover": true}, {"in_cover": true}, 1.0),
			GoapAction.new("attack", {"has_target": true, "target_in_range": true, "in_cover": true}, {"target_dead": true}, 1.0),
			GoapAction.new("attack_open", {"has_target": true, "target_in_range": true}, {"target_dead": true}, 3.0),
			GoapAction.new("advance", {"has_target": true}, {"target_in_range": true}, 1.5),
			GoapAction.new("investigate", {"target_memory": true}, {"has_target": true}, 2.0),
			GoapAction.new("retreat", {"low_health": true, "has_cover": true}, {"safe": true}, 1.0),
			GoapAction.new("patrol", {}, {"patrolling": true}, 2.0),
		]
	return _goap_action_cache


func _apply_goap_action() -> void:
	# 协同战术由指挥官直接驱动，不能被 GOAP 的"没有目标记忆 → PATROL"拉走：
	# 一旦玩家躲进房间，围房/突入的人也不该原地发呆。
	if _is_tactical_order() and squad != null and squad.is_leader_alive():
		state = State.COMBAT
		return
	match _goap_action:
		"attack", "attack_open", "seek_cover":
			state = State.COMBAT
		"advance", "investigate":
			state = State.INVESTIGATE
		"retreat":
			state = State.INVESTIGATE
		_:
			if state != State.SEARCH:
				state = State.PATROL


## 指挥官存活时的协同指令；指挥链一断这些分支全部关闭。
func _is_tactical_order() -> bool:
	return _order == Squad.Order.ENTRY or _order == Squad.Order.ROOM_CLEAR \
		or _order == Squad.Order.BAIT or _order == Squad.Order.OVERWATCH


func _do_retreat(delta: float) -> void:
	if player == null:
		state = State.PATROL
		return
	# 后撤的头几秒是最脆弱的时候：喊一个还站着、还看得见玩家的队友压制过去。
	# 每段撤退只喊一次，request_counter_fire 内部另有冷却与"只派最近的那个人"。
	if not _retreat_called:
		_retreat_called = true
		if squad != null and squad.has_method("request_counter_fire"):
			squad.request_counter_fire(self, player.global_position)
	# 已经拉开到撤退上限之外：这一帧站住，等下一次重规划把目标改判成"打"。
	# 半秒的空窗里如果还按落点走，人会往回挪，等于自己送回枪口。
	if global_position.distance_to(player.global_position) > RETREAT_MAX_DIST:
		_stand_still(delta)
		return
	# 落点每 0.8 秒重算一次：玩家会追，一口气算死的落点会把人送到枪口上。
	_retreat_timer -= delta
	if _retreat_timer <= 0.0 or _retreat_point == Vector3.ZERO:
		_retreat_timer = RETREAT_RECHECK
		_retreat_point = _retreat_destination()
	var target := _retreat_point
	target.y = 0.1
	# 后撤也保持正面对敌，绝不背身跑。
	_move_to(target, combat_speed, delta, player.global_position)


## 撤退落点：优先"离玩家更远、且玩家的视线被挡住"的掩体点；
## 一个能用的都没有，才朝远离玩家的方向直线拉 12 米。
## 老写法直接退向 cover_target——那是"进攻用的掩体"，方向往往朝着玩家，
## 残血的人反而会自己迎上去。
func _retreat_destination() -> Vector3:
	var base := global_position
	var player_pos := base
	var away := -global_basis.z
	if player != null:
		player_pos = player.global_position
		away = base - player_pos
		away.y = 0.0
		if away.length() < 0.5:
			away = -global_basis.z
	away = away.normalized()

	if level != null and not level.cover_points.is_empty():
		var now_dist := base.distance_to(player_pos)
		var best := Vector3.ZERO
		var best_score := -INF
		for point in level.cover_points:
			var pos: Vector3 = point["pos"]
			# 只收和脚下差不多高的点：楼板、屋顶上的掩体点没法当撤退目标。
			if absf(pos.y - base.y) > 2.0:
				continue
			var d_me := base.distance_to(pos)
			if d_me < 4.0 or d_me > 22.0:
				continue
			# 必须真的比现在离玩家更远，否则等于迎上去；但也不许挑到"跑出战场"的点。
			var d_player := player_pos.distance_to(pos)
			if d_player < now_dist + 2.0 or d_player > RETREAT_MAX_DIST:
				continue
			# 越远越好，但别为了远而绕大圈。
			var score := d_player - d_me * 0.5
			if score > best_score:
				best_score = score
				best = pos
		if best != Vector3.ZERO and _retreat_spot_blocked(best, player_pos):
			return best

	# 没有可用的掩体：朝远离玩家的方向直退 12 米，但截断在"够远"这条线上。
	# 超线就停住而不是往回走——往回走等于自己送回枪口。
	var target := base + away * 12.0
	var off := target - player_pos
	off.y = 0.0
	if off.length() > RETREAT_MAX_DIST:
		var capped := player_pos + off.normalized() * RETREAT_MAX_DIST
		if capped.distance_to(player_pos) > base.distance_to(player_pos):
			target = capped
		else:
			target = base
	target.y = 0.1
	return target


## 这个落点能不能挡住玩家视线：从玩家眼位打一条射线过去，被世界挡住才算数。
func _retreat_spot_blocked(pos: Vector3, player_pos: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var from := player_pos + Vector3(0, 1.5, 0)
	var to := pos + Vector3(0, 1.0, 0)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1)
	return not space.intersect_ray(query).is_empty()


## 侧身探出掩体。
## 躯干绕 Z 倾由骨架（spine 骨）承担，双腿因此保持竖直踩地；碰撞胶囊完全不变，
## 所以这是纯视觉探身——玩家要打中探出来的半个身子，仍然按站立胶囊的横向位置算。
## 掩体在侧面、且看得见玩家时朝玩家那一侧倾；失去视线则退回原来的缓慢左右扫。
## 注意：spine 骨的姿态由 _apply_crouch_pose 统一写（蹲姿要叠前倾），这里只算角度。
func _update_lean(delta: float) -> void:
	var in_cover_now := has_cover and global_position.distance_to(cover_target) < 2.0
	if state == State.COMBAT and (in_cover_now or _at_cover_physical):
		var side := 0.0
		if can_see_player and player != null:
			var to_p := _aim_pos() - global_position
			to_p.y = 0.0
			if to_p.length() > 0.5:
				side = global_transform.basis.x.dot(to_p.normalized())
		if absf(side) > 0.25:
			_lean_target = clampf(side, -1.0, 1.0) * 0.9
		else:
			_lean_target = sin(_now() * 1.6 + float(get_instance_id() % 10)) * 0.9
	else:
		_lean_target = 0.0
	_enemy_lean = lerpf(_enemy_lean, _lean_target, delta * 10.0)
	# 两段合成 8~12°：躯干 8.8°（骨架，见 _apply_crouch_pose）+ 整体 2.6°（模型根），
	# 外加 0.3 米的横向错开。骨头的姿态统一在 _apply_crouch_pose 里写，避免两处互相覆盖。
	body_root.position.x = _enemy_lean * 0.3
	body_root.rotation.z = -_enemy_lean * LEAN_BODY_ROLL


## 蹲姿 / 双人探头共用一套压低逻辑。
##
## 旧版本（_update_peek）是把整个 body_root 下沉 0.45 米 —— 视觉上确实矮了，
## 但腿和靴子跟着往下走，人有一半陷进地板，而碰撞胶囊还停在 1.8 米高，
## 于是"蹲着也能被打头"。现在拆成三件事，各管一段：
##   1. 碰撞胶囊 1.8 → 1.3，中心跟到高度一半，底面始终踩地；
##   2. 真屈膝：大腿前摆 θ、小腿后折 2θ、脚掌反向补偿，髋按 (L1+L2)(1−cosθ) 下沉 0.30 米，
##      脚仍踩在地面（旧版是腿 scale.y 压短，近看像被压矮，不是蹲马步）；
##   3. 头再低 5 厘米，视觉总落差 0.35 米。
## 触发条件见 _wants_crouch，落地见 _apply_crouch_pose。
func _update_crouch(delta: float) -> void:
	_stand_check_timer = maxf(0.0, _stand_check_timer - delta)
	var want := 1.0 if _wants_crouch() else 0.0
	# 起立前查一次头顶：现在胶囊是 1.3，向上扫 0.5 米正好等于站姿的 1.8 米顶。
	# 只在"蹲着、但条件已允许站起来"时跑，撞到楼板就继续蹲，0.6 秒后复查。
	# 蹲下/起立各一次物理查询，不是每帧。
	if want < 0.5 and _crouch_want > 0.5 and _crouch > 0.02:
		if _stand_check_timer <= 0.0:
			_stand_check_timer = 0.6
			if not _has_headroom():
				want = 1.0
		else:
			want = 1.0
	_crouch_want = want
	# 蹲下去快、站起来慢：挨枪时立刻矮下去才躲得掉，起身则带一点重量感。
	_crouch = move_toward(_crouch, want, delta * (7.0 if want > _crouch else 4.5))
	if head != null and not _head_rest_ready:
		_head_rest_ready = true
		_head_rest_y = head.position.y
	_apply_crouch_pose()


## 该不该蹲着。
## 看得见目标时一律站直：蹲着枪口压在掩体下面，既打不出去，也会让 AI 变成不还击的哑巴。
## 所以除"换弹 / 双人探头"这两个主动压低的情形外，其余条件都要求暂时看不见玩家。
func _wants_crouch() -> bool:
	# 包扎一律蹲着：整个人缩下去处理伤口，玩家从远处也看得出他在干什么。
	if _bandage_playing and is_on_floor():
		return true
	if state != State.COMBAT or _climb_active or not is_on_floor():
		return false
	if player == null or not player.is_alive() or _suppress_retreat > 0.0:
		return false
	# 躲手雷、被闪光晃瞎的时候只管跑和找方向，不摆姿势。
	if blinded > 0.0 or _grenade_flee_timer > 0.0:
		return false
	var at_cover := _at_cover_physical \
		or (has_cover and global_position.distance_to(cover_target) < 1.8)
	# 1) 双人探头里被分配的低位角色：贴在掩体后不露头（squad 每轮交换两人高低位）。
	if peek_low and at_cover:
		return true
	# 2) 掩体后装弹：整个人缩下去，别把上半身留在射界里。
	if reloading and at_cover:
		return true
	# 3) 有目标就站起来打。
	if can_see_player:
		return false
	# 4) 被压制到临界值的一半：先矮下去熬过这一梭，压制一衰减就起身。
	if suppression >= CROUCH_SUPPRESS:
		return true
	if not at_cover:
		return false
	# 5) 30 米外交火、暂时没视线：蹲在掩体后缩小被弹面积。
	if global_position.distance_to(_aim_pos()) > 30.0:
		return true
	# 6) GOAP 的 seek_cover 已经到位、玩家还没露头：在掩体后压低等着。
	return _goap_action == "seek_cover"


## 站姿在当前位置是否还站得下。用当前（蹲姿）胶囊向上扫 0.5 米：
## 1.3 + 0.5 = 1.8，正好是站姿所需的高度，撞到楼板/天花板就返回 false。
func _has_headroom() -> bool:
	return not test_move(global_transform, Vector3(0.0, 0.5, 0.0))


## 把 _crouch 落到碰撞胶囊、骨架关节和模型高度上。只写数值和骨姿态，不 new 节点、不换材质。
func _apply_crouch_pose() -> void:
	if body_root == null:
		return
	# 胶囊：同一份 CapsuleShape3D。高度变化小于 2 毫米就不写，避免收敛后还在刷物理服务器。
	if _hit_capsule != null:
		var h := lerpf(CROUCH_CAPSULE_STAND, CROUCH_CAPSULE_LOW, _crouch)
		if absf(h - _hit_capsule.height) > 0.002:
			_hit_capsule.height = h
			_hit_shape.position.y = h * 0.5
	# 真屈膝：两段腿（大腿 0.45 + 小腿 0.43）绕髋/膝折起来之后，
	# 髋到踝的竖直距离从 L1+L2 缩到 (L1+L2)cosθ，缩短量就是髋该下沉的高度。
	# 由目标下沉量反解 θ，再把模型根下移同样多 —— 脚因此仍踩在地面，
	# 不是把腿 scale.y 压短（那会让人整体变矮、膝盖不会前顶）。
	var leg_len := (HM_THIGH + HM_SHIN) * body_root.scale.y
	# cos 下限 0.25：体型特别小（body_scale 小）时腿长不够下沉 0.30 米，
	# 宁可少降一点也不要把脚压进地板。
	var cos_t := clampf(1.0 - CROUCH_DROP * _crouch / maxf(leg_len, 0.2), 0.25, 1.0)
	if rig != null:
		rig.set_crouch(acos(cos_t))
	# 下沉量不用公式算：腿的姿态里还叠着步态摆动，公式会差 5~8cm 导致脚陷地。
	# 量骨骼实际的踝抬升量，脚就永远踩在原来的高度上。
	var drop := 0.0
	if rig != null:
		drop = rig.ankle_lift() * body_root.scale.y
	body_root.position.y = -drop
	# 闭环校正：上面那一项仍是估算（骨骼姿态里叠着步态、模型缩放也可能非 1）。
	# 直接量脚踝相对角色的高度，把残差补回模型根 —— 脚就永远停在站立时的那个高度，
	# 不会因为公式差几厘米而陷进地板。body_root 的下移是 1:1 传到脚上的，补一次就够。
	if left_foot != null:
		var rel := left_foot.global_position.y - global_position.y
		if _crouch < 0.02:
			_foot_rest_rel_y = rel
		elif _foot_rest_rel_y != INF:
			body_root.position.y += _foot_rest_rel_y - rel
	# 头再低 5 厘米（局部量，随 body_scale 缩放），总落差 0.35 米。
	if head != null:
		head.position.y = _head_rest_y - CROUCH_HEAD_EXTRA * _crouch
	# 躯干姿态不在这里写了：spine 现在由动画层统一驱动（速度前倾 + 蹲姿 + 受击晃动
	# 全部在 HumanoidMotion 里合成），这里再写一次会把动画层的结果覆盖掉。


## 头部朝向：身体由 _face_toward 转，头只补身体还没转完的差角。
## 探头/侧身时先在掩体外露出头和枪，而不是整个人转出去。
func _update_head_aim(_delta: float) -> void:
	if head == null:
		return
	var target := Vector3.ZERO
	var has_target := false
	if can_see_player and _aim_body() != null:
		target = _aim_pos()
		has_target = true
	elif _now() - last_seen_time < MEMORY_SECONDS:
		target = last_seen_pos
		has_target = true
	# 头现在由头骨驱动（动画层负责限幅 ±1.15 / ±0.6 rad + 弹簧平滑），
	# 不再直接转 Head 节点：节点和骨头各转一次会叠成双倍，脖子明显拧过头。
	# 目标抬到胸高——_aim_pos() 给的是脚下位置，照脚下看会一直低头看地。
	var look := Vector3(0.0, HEAD_LOOK_HEIGHT, -5.0)
	if has_target:
		look = target + Vector3(0.0, HEAD_LOOK_HEIGHT, 0.0)
		if body_root != null:
			# 换成骨架局部坐标：skeleton 挂在 body_root 下且是单位变换，
			# 所以 body_root 的局部坐标就是骨骼局部坐标。
			look = body_root.to_local(look)
	if motion != null:
		motion.set_look_target(look)


## 换弹计时。备用弹匣打完仍会继续换弹，但每次只装六成，火力明显变稀，
## 不至于因为"没子弹"就抱着枪站着当活靶子。
func _update_reload(delta: float) -> void:
	if not reloading:
		return
	_reload_timer -= delta
	if _reload_timer > 0.0:
		return
	reloading = false
	_reload_timer = 0.0
	if reserve_mags > 0:
		reserve_mags -= 1
		ammo = mag_size
	else:
		ammo = maxi(1, int(mag_size * 0.6))


## 开始换弹：停火、清空连发进度，并让 squad 点一名队友掩护这 3.5 秒。
func start_reload() -> void:
	if reloading or state == State.DEAD:
		return
	reloading = true
	_reload_timer = _reload_duration
	_burst_left = 0
	_burst_timer = 0.0
	if squad != null:
		squad.note_reload(self)


## 换弹期间的处理：优先退到掩体后，已经在掩体就站住对敌，不继续推进。
## 返回 true 表示本帧已被换弹行为接管，调用方不要再走正常战斗/追击逻辑。
func _handle_reloading(delta: float) -> bool:
	if not reloading:
		return false
	var at_cover := (has_cover and global_position.distance_to(cover_target) < 1.6) \
		or _at_cover_physical
	if has_cover and not at_cover:
		_move_to(cover_target, combat_speed, delta)
	elif at_cover:
		_stand_still(delta)
		if player != null:
			_face_toward(_aim_pos(), delta)
	else:
		# 没有掩体可躲：边换弹边拉开距离，别站在空地上当靶子。
		# 以前这种情况直接站住不动，玩家一梭子能白打满 3 秒换弹时间。
		var away := global_position - _aim_pos()
		away.y = 0.0
		if away.length() > 0.2:
			var back := global_position + away.normalized() * 4.5
			back.y = 0.1
			_move_to(back, combat_speed * 0.85, delta, _aim_pos())
		else:
			_stand_still(delta)
	return true


## 战术换弹：不等空仓，在自己安全、队友还在压制的时候先把弹匣补满。
## 四个条件缺一不可（残弹 <35%、真的在掩体里、1.2 秒内没开枪、队友压制在线），
## 所以常规对枪中不会突然停火。
func _try_tactical_reload() -> void:
	if reloading or reserve_mags <= 0:
		return
	if ammo > int(mag_size * 0.35):
		return
	if not has_cover or global_position.distance_to(cover_target) > 1.6:
		return
	if _now() - _last_shot_time < 1.2:
		return
	if squad == null or not squad.suppression_covering(_suppress_cover_target(), 3.0):
		return
	start_reload()


func _do_patrol(delta: float) -> void:
	if patrol_points.is_empty():
		_stand_still(delta)
		return
	# 到点后原地观察几秒再走：现实里的哨兵会在街角、掩体后停下来扫一眼，
	# 而不是像扫地机器人一样匀速绕圈。观察期间只缓慢转头，不移动。
	if _patrol_pause > 0.0:
		_patrol_pause = maxf(0.0, _patrol_pause - delta)
		_look_phase += delta * 0.9
		_stand_still(delta)
		_face_toward(
			global_position + Vector3(sin(_look_phase), 0.0, cos(_look_phase)) * 8.0,
			delta * 0.6)
		return
	var target := patrol_points[patrol_index]
	if global_position.distance_to(target) < 1.2:
		patrol_index = (patrol_index + 1) % patrol_points.size()
		target = patrol_points[patrol_index]
		_patrol_pause = randf_range(1.5, 3.5)
		_look_phase = rotation.y
	_move_to(target, patrol_speed, delta)


func _do_investigate(delta: float) -> void:
	# 玩家在楼上：先上楼，别在楼下绕着楼梯口打转，也别为了换弹退回掩体。
	# 上楼途中不开火，避免打空弹匣又触发换弹。压制/驻守同样要上来。
	var climb := _stair_climb_target()
	if not climb.is_empty():
		if bool(climb.get("walk", false)):
			_move_to(climb["pos"], combat_speed, delta)
		elif bool(climb.get("ladder", false)):
			_climb_ladder(climb, delta)
		else:
			_climb_to(climb["pos"], delta)
		return

	# 换弹优先：先缩回掩体把弹匣换好，再继续追击。
	if _handle_reloading(delta):
		return
	# 失去视线后 GOAP 会把状态切到 INVESTIGATE，压制手必须在这里继续预瞄射击，
	# 否则玩家一缩回掩体，AI 就完全停火、白白浪费压制窗口。
	_try_fire(delta)

	# 投雷突击：别追最后目击点，先冲向手雷落点附近的掩体抓玩家出掩体的空档。
	var flush: Dictionary = _flush_target()
	if not flush.is_empty():
		var flush_pos: Vector3 = flush["pos"]
		_move_to(flush_pos, combat_speed, delta)
		_face_toward(flush_pos, delta)
		return

	# 包夹职责下即使暂时看不见玩家，也要绕向侧后锚点而不是直线追正面。
	if _order == Squad.Order.FLANK and squad != null and squad.is_leader_alive():
		_update_flank(delta)
		if _flank_stage == 1:
			# 到点先停 2 秒观察，给玩家"背后有人"的压迫感。
			_stand_still(delta)
			if player != null:
				_face_toward(_aim_pos(), delta)
			return
		if _flank_stage == 0:
			var anchor: Vector3 = squad.flank_anchor(self)
			_move_to(anchor, combat_speed * 0.75, delta)
			_face_toward(anchor, delta)
			return
		# _flank_stage == 2：观察结束，落到普通追击逻辑转入突击。

	if global_position.distance_to(last_seen_pos) < 1.5:
		state = State.SEARCH
		_build_search_queue()
		return
	# 追击预判：朝玩家 0.4 秒后的位置切过去，而不是精确踩当前位置。
	var target := last_seen_pos
	if can_see_player:
		target = _predicted_player_pos()
	_move_to(target, combat_speed * 0.75, delta)
	_face_toward(target, delta)
	# 压制手边推进边把枪口压回预测点，玩家探头时会直接撞上弹道。
	var preaim: Dictionary = _preaim_point()
	if not preaim.is_empty():
		var preaim_pos: Vector3 = preaim["pos"]
		_face_toward(preaim_pos, delta)


func _build_search_queue() -> void:
	# 搜索时依次检查最后目击点周围 8 米内的掩体，而不是原地绕圈。
	_search_points.clear()
	_search_index = 0
	_search_seen_stamp = last_seen_time
	if level != null:
		for point in level.cover_points:
			var pos: Vector3 = point["pos"]
			if pos.distance_to(last_seen_pos) <= 8.0:
				_search_points.append(pos)
	# 玩家是跑着消失的：沿他消失时的移动方向再补两个检查点。
	# 旧版只在最后目击点周围 8 米内的掩体间转圈，玩家一拐弯就永远找不到。
	var escape := Vector3(_observed_player_vel.x, 0.0, _observed_player_vel.z)
	if escape.length() > 1.2:
		escape = escape.normalized()
		for step in [7.0, 13.0]:
			var probe := last_seen_pos + escape * float(step)
			probe.y = 0.1
			_search_points.append(probe)
	if _search_points.is_empty():
		# 附近没有掩体就绕最后位置搜一圈。
		for i in 3:
			var angle := TAU * float(i) / 3.0
			var p := last_seen_pos + Vector3(cos(angle), 0.0, sin(angle)) * 4.0
			p.y = 0.1
			_search_points.append(p)
	_search_points.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_to(global_position) < b.distance_to(global_position)
	)


func _do_search(delta: float) -> void:
	if _now() - last_seen_time > MEMORY_SECONDS * 2.0:
		state = State.PATROL
		return
	# 最后目击点落在楼里/楼上时，直接进楼或爬梯搜索，而不是只在地面掩体间绕。
	var climb := _stair_climb_target(last_seen_pos)
	if not climb.is_empty():
		if bool(climb.get("walk", false)):
			_move_to(climb["pos"], patrol_speed * 1.25, delta)
		elif bool(climb.get("ladder", false)):
			_climb_ladder(climb, delta)
		else:
			_climb_to(climb["pos"], delta)
		_face_toward(last_seen_pos, delta)
		return
	# 情报更新后重新排检查顺序。
	if _search_seen_stamp != last_seen_time:
		_build_search_queue()
	if _search_points.is_empty():
		state = State.PATROL
		return

	var target := _search_points[_search_index]
	if global_position.distance_to(target) < 1.6:
		_search_index += 1
		if _search_index >= _search_points.size():
			_search_points.clear()
			state = State.PATROL
			return
		target = _search_points[_search_index]
	_recon_by_fire(delta)
	_move_to(target, patrol_speed * 1.25, delta)
	_face_toward(last_seen_pos, delta)


## 火力侦察：搜了一阵还是没人，就朝最后目击点附近打一发试探弹。
## 这是真实步兵对付伏击 / 躲藏目标的标准手段——枪声会逼对方还击或换位置，
## 从而暴露位置。散布故意放大，打的是掩体边缘，不会变成"隔墙点名"。
func _recon_by_fire(delta: float) -> void:
	if _recon_timer > 0.0:
		_recon_timer = maxf(0.0, _recon_timer - delta)
		return
	if not _recon_ready():
		return
	_recon_timer = 6.0
	var probe := last_seen_pos + Vector3(randf_range(-1.4, 1.4), 1.0, randf_range(-1.4, 1.4))
	_fire_round(probe, 3.2)


func _recon_ready() -> bool:
	if reloading or can_see_player:
		return false
	if _live_target_body() == null:
		return false
	# 留三成弹匣，别把最后几发浪费在试探上。
	if ammo <= maxi(1, int(mag_size * 0.3)):
		return false
	# 狙击手不扫射：他的价值是隐蔽，开一枪就得换位（在 _do_overwatch 里做）。
	if kind == "sniper":
		return false
	var d := global_position.distance_to(last_seen_pos)
	return d >= 6.0 and d <= 26.0


func _do_combat(delta: float) -> void:
	# 上楼优先于换弹：爬到一半退回楼下等于永远上不去。上楼途中也不开火，
	# 免得把弹匣打空触发换弹，形成"上两步就退回去"的死循环。
	# 玩家在楼上时所有人都要能上楼：过去只有 ADVANCE 会爬，
	# 被分到 SUPPRESS/HOLD 的人会在楼下原地站满一整局。
	var climb := _stair_climb_target()
	# 记下"这一帧在上楼"：楼梯/爬梯途中不蹲，别让半速拖成上不去。
	_climb_active = not climb.is_empty()
	if not climb.is_empty():
		if bool(climb.get("walk", false)):
			_move_to(climb["pos"], combat_speed, delta)
		elif bool(climb.get("ladder", false)):
			_climb_ladder(climb, delta)
		else:
			_climb_to(climb["pos"], delta)
		return

	# 精确射手蓄力：站定并持续看见目标才会变准，一动或失去视野就退回去。
	_update_steady_aim(delta)
	# 战术换弹：躲在掩体里、有队友在压制、弹匣下去一半多就先换满，
	# 而不是打空仓、让玩家听见空仓声就冲上来。条件很严，不会打断交火中的火力。
	_try_tactical_reload()
	# 换弹优先：所有协同战术都先让位给"退到掩体后装弹"，装完再继续执行。
	if _handle_reloading(delta):
		return
	# 指挥官存活时，协同战术有各自的执行分支；指挥链一断就落回原有战斗逻辑。
	if squad != null and squad.is_leader_alive():
		if _order == Squad.Order.ENTRY:
			_do_entry(delta)
			return
		if _order == Squad.Order.ROOM_CLEAR:
			_do_room_clear(delta)
			return
		if _order == Squad.Order.BAIT:
			_do_bait(delta)
			return
		if _order == Squad.Order.OVERWATCH:
			_do_overwatch(delta)
			return

	# 记录"确实站进过掩体"，用于判断 ADVANCE 是否应该在掩体后等压制。
	if has_cover and global_position.distance_to(cover_target) < 1.8:
		_covered_pos = cover_target
		if not _at_cover_physical and _is_advancing() and squad != null:
			# 推进手刚站进掩体：通知小队换另一人冲（到位互斥）。
			squad.note_pair_arrived(self)
		_at_cover_physical = true
	elif _at_cover_physical and global_position.distance_to(_covered_pos) > 2.2:
		_at_cover_physical = false

	# 包夹阶段：接近侧后锚点 -> 停下观察 2 秒 -> 转入突击。
	_update_flank(delta)

	_cover_timer -= delta
	if _cover_timer <= 0.0:
		_cover_timer = COVER_RECHECK
		# 只在没掩体或已经抵达掩体时才挑下一个点，避免来回折返。
		# 投雷掩护窗口内不切掩体：保持持续火力压住玩家，换位会断档。
		# 投雷掩护窗口内不切掩体；其余情况所有距离都正常重挑，不再按距离跳过。
		if not _is_grenade_support() \
				and (not has_cover or _at_cover_physical):
			_choose_cover()

	var advancing := _is_advancing()
	# 压制和驻守不主动推进，只待在掩体里持续开火。
	var hold_position := _order == Squad.Order.SUPPRESS or _order == Squad.Order.HOLD
	# 推进手要等压制火力在线才越过掩体；到下一个掩体途中不半路僵住。
	var waiting := advancing and _at_cover_physical and not _advance_allowed()

	var desired := last_seen_pos
	if has_cover:
		# 掩体优先：先在掩体间跃进，没有掩体才直冲最后位置。
		desired = cover_target
	elif can_see_player:
		desired = _predicted_player_pos()

	# 投雷突击：改用落点附近掩体，玩家刚被炸离的位置就是下一个推进点。
	var flush: Dictionary = _flush_target()
	if not flush.is_empty():
		var flush_pos: Vector3 = flush["pos"]
		desired = flush_pos
		waiting = false
	elif _order == Squad.Order.FLANK and _flank_stage == 0 and squad != null:
		# 包夹途中以侧后锚点为目标，避免掩体评分把人压回正面。
		var flank_pos: Vector3 = squad.flank_anchor(self)
		if not has_cover or (_at_cover_physical and cover_target.distance_to(flank_pos) > 8.0):
			desired = flank_pos

	# 队友挡着枪线：横移半步让出射界。放在最后，压过掩体/包夹目标，
	# 否则"下一掩体"会把让位意图直接盖掉，人还是堵在原地。
	if _block_shift_timer > 0.0:
		desired = global_position + _block_shift_dir * 2.2
		desired.y = 0.1
		waiting = false

	var dist_to_cover := global_position.distance_to(desired)
	if _order == Squad.Order.FLANK and _flank_stage == 1:
		# 到点后先停 2 秒观察：玩家会感觉侧后方有人正在盯自己。
		_stand_still(delta)
		if player != null:
			_face_toward(_aim_pos(), delta)
	elif waiting:
		_stand_still(delta)
		if player != null:
			_face_toward(_aim_pos(), delta)
	elif dist_to_cover > 1.6:
		var speed := combat_speed
		if advancing and squad != null and squad.suppression_covering(_suppress_cover_target(), 2.5):
			speed *= 1.2  # 借压制窗口加速跃进
		if hold_position:
			speed *= 0.8
		_move_to(desired, speed, delta)
	elif can_see_player and player != null:
		_stand_still(delta)
		_face_toward(_aim_pos(), delta)
	else:
		_stand_still(delta)
		# 没视线时枪口压在"下一次探头"的方向上，而不是死盯掩体里面。
		var peek := _peek_hint()
		_face_toward(peek if peek != Vector3.ZERO else last_seen_pos, delta)

	# 压制手失去视线后把枪口压到预测位置，玩家一探头就会吃枪子。
	var preaim: Dictionary = _preaim_point()
	if not preaim.is_empty():
		var preaim_pos: Vector3 = preaim["pos"]
		_face_toward(preaim_pos, delta)
	_try_fire(delta)


# ---------- 指挥官专属协同战术 ----------

## 双人突入：主攻手贴门外侧翼 -> 掩护手就位 -> 主攻进门 -> 掩护 1.5 秒后跟进。
## 玩家在楼上时，返回该去的楼梯落脚点（先梯口、再梯口顶部）。
## focus_pos 可传最后目击点，让搜索状态也能进楼/上楼。
## 返回空字典表示"不用上楼"，调用方继续走正常战斗逻辑。
func _stair_climb_target(focus_pos := Vector3.INF) -> Dictionary:
	# 用"还有活人的目标"而不是本机 player：合作时主机倒下了，
	# 敌人也得继续追活着的队友上楼。
	var focus_body := _live_target_body()
	if focus_body == null or level == null:
		return {}
	var focus: Vector3 = focus_body.global_position if focus_pos == Vector3.INF else focus_pos
	# 同层但玩家在楼里：直接走导航进门，别在掩体点之间绕圈。
	# 目标高度不能被压到地面：AI 已经从楼梯爬到 2.5 米时，与二层的玩家
	# 只差 1.2 米，这里若给 y=0.1 的目标，导航会把它往楼下带——
	# 这就是“能走上去、但彻底上不去”的直接成因。取两者较高值。
	var dy := focus.y - global_position.y
	if dy < 1.2:
		# 距离判断必须排在 _building_containing 前面：后者每帧都要遍历一遍
		# buildings（22~30 栋 × 每栋 2 次三角函数）。30 米外的敌人先被距离挡掉，
		# 判定结果与原来完全一致（and 的短路顺序可交换）。
		if global_position.distance_to(focus) > 30.0:
			return {}
		if not _building_containing(focus).is_empty():
			return {"pos": Vector3(focus.x, maxf(focus.y, global_position.y), focus.z),
				"walk": true}
		return {}
	# 楼栋选择必须稳定：优先取玩家真正所在的楼。
	# 以前直接用 _nearest_building() 按距离挑，相邻两栋会每帧交替当选，
	# AI 一会儿冲 A 栋梯口、一会儿冲 B 栋梯顶，结果悬在中间反复上下。
	var building: Dictionary = _building_containing(focus)
	if building.is_empty() or (building.get("stair", Vector3.ZERO) == Vector3.ZERO \
			and building.get("roof_stair", Vector3.ZERO) == Vector3.ZERO \
			and not bool(building.get("roof_ladder", false))):
		building = _nearest_building(focus, 30.0)
	if building.is_empty():
		return {}
	var player_y := focus.y
	var building_height := float(building.get("height", 7.3))
	var stair: Vector3
	var top: Vector3
	var target_y := 0.1
	# 玩家在屋顶时走室外坡道；屋顶坡道和室内楼梯是两套坐标。
	if player_y > building_height - 1.0:
		stair = building.get("roof_stair", Vector3.ZERO)
		top = building.get("roof_stair_top", Vector3.ZERO)
		if stair == Vector3.ZERO or top == Vector3.ZERO:
			return {}
		# 外挂钢梯：导航到不了屋面，交给 _climb_ladder 直接爬；
		# 离梯底太远的敌人不追屋顶，避免整张图的 AI 都往一栋楼跑。
		if bool(building.get("roof_ladder", false)):
			if _ladder_climb_cooldown > 0.0:
				return {}
			if global_position.distance_to(stair) > 30.0:
				return {}
			return {"pos": stair, "ladder": true, "top": top, "top_y": top.y,
				"roof_dir": building.get("ladder_roof_dir", Vector3.ZERO)}
		target_y = top.y
	else:
		stair = building.get("stair", Vector3.ZERO)
		top = building.get("stair_top", Vector3.ZERO)
		if stair == Vector3.ZERO or top == Vector3.ZERO:
			return {}
		# 公寓有第三层：目标层越高就换更上面那段梯，不能再用第一段梯顶的 x/z
		# 配 6.6 的高度——那是指向楼梯井半空的一个点，AI 会对着空气爬。
		target_y = 3.6
		if int(building.get("floors", 2)) >= 3:
			if player_y > 8.8:
				var s3: Vector3 = building.get("stair3", Vector3.ZERO)
				var t3: Vector3 = building.get("stair3_top", Vector3.ZERO)
				if s3 != Vector3.ZERO and t3 != Vector3.ZERO:
					stair = s3
					top = t3
					target_y = 10.0
			elif player_y > 5.4:
				var s2: Vector3 = building.get("stair2", Vector3.ZERO)
				var t2: Vector3 = building.get("stair2_top", Vector3.ZERO)
				if s2 != Vector3.ZERO and t2 != Vector3.ZERO:
					stair = s2
					top = t2
					target_y = 6.7
	# 站在梯口附近或者已经踩上坡道，就直接走向顶部；否则先走到梯口。
	var near_bottom := global_position.distance_to(stair) < 2.0
	var go_up := global_position.y > 0.6 or near_bottom
	var target := top if go_up else stair
	# 上楼时导航目标必须带高度：把 y 压到 0.1 会让寻路把目标吸到楼下同一位置。
	target.y = target_y if go_up else 0.1
	return {"pos": target}


## 某个点是否落在某栋楼的 footprint 内。只用于进楼判断。
##
## 注意：buildings[i].size 是"世界占地"，不是楼体局部尺寸——_add_building 在 rot=90 时
## 先把局部边换成 footprint（local_size = swap(foot)）再整体旋转 90°，转回来的世界边
## 正好还是 footprint。所以这里直接按世界 AABB 判定，再像旧代码那样先转到局部坐标再比
## 一个世界尺寸，等于对 90° 的楼做了二次转置，判定区域会错开一个边长。
func _building_containing(pos: Vector3) -> Dictionary:
	if level == null:
		return {}
	for b in level.buildings:
		var c: Vector3 = b["center"]
		var size: Vector2 = b["size"]
		var dx := pos.x - c.x
		var dz := pos.z - c.z
		# +1.0 是门口/檐口外沿的容差，和旧判定一致。
		if absf(dx) <= size.x * 0.5 + 1.0 and absf(dz) <= size.y * 0.5 + 1.0:
			return b
	return {}


## 离某点最近且在该距离内的楼（按水平距离）。建筑列表里带着楼梯起止点。
func _nearest_building(pos: Vector3, max_dist: float) -> Dictionary:
	var best: Dictionary = {}
	var best_d := max_dist
	for b in level.buildings:
		# 没有室内楼梯、也没有室外屋顶坡道的楼不能当上楼目标；
		# 旁边刚好有仓库时选到它，AI 会停在坡道中间不动。
		if b.get("stair", Vector3.ZERO) == Vector3.ZERO \
				and b.get("roof_stair", Vector3.ZERO) == Vector3.ZERO \
				and not bool(b.get("roof_ladder", false)):
			continue
		var c: Vector3 = b["center"]
		var size: Vector2 = b["size"]
		# 同 _building_containing：size 已经是世界占地，直接按世界 AABB 判定。
		# 旧的"先转局部再比世界尺寸"会对 90° 的楼转置，选到隔壁楼。
		var dx := pos.x - c.x
		var dz := pos.z - c.z
		if absf(dx) > size.x * 0.5 + 1.0 or absf(dz) > size.y * 0.5 + 1.0:
			continue
		var d := Vector2(dx, dz).length()
		if d < best_d:
			best_d = d
			best = b
	return best


## 上楼移动：离梯口远时用导航绕过家具，上了坡道改用直接平移。
## 少数楼栋的坡道在导航网格里是断开的（Recast 量化边缘），只靠寻路会永远上不去；
## 直接平移能让 AI 像玩家一样靠物理动量爬完最后几米。
func _climb_to(target: Vector3, delta: float) -> void:
	var flat_dist := Vector2(target.x - global_position.x, target.z - global_position.z).length()
	# 离得远时先走导航：直线过去经常隔着一道内墙，会顶着墙原地发力。
	# 只有到梯口跟前（2.5 米内）或已经踩上坡道，才切成直接平移爬坡。
	if flat_dist > 2.5 and global_position.y < 0.6:
		_move_to(target, combat_speed, delta)
		return
	var dir := target - global_position
	dir.y = 0.0
	if dir.length() > 0.2:
		var wish := dir.normalized()
		velocity.x = move_toward(velocity.x, wish.x * combat_speed, combat_speed * 10.0 * delta)
		velocity.z = move_toward(velocity.z, wish.z * combat_speed, combat_speed * 10.0 * delta)
		_face_toward(target, delta)
	else:
		velocity.x = move_toward(velocity.x, 0.0, combat_speed * 12.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, combat_speed * 12.0 * delta)
	_apply_gravity(delta)
	# 上坡辅助只在真踩在坡道上时生效。悬空时也猛推垂直速度，会让 AI 顶着墙/
	# 楼板底停在半空里反复上下（轨迹里 floor=false、vy 在 ±2.4 之间跳就是这种），
	# 离楼梯 4 米也能被“抬”起来，永远上不了二层。
	var stop_y := target.y - 0.2
	if is_on_floor() and global_position.y > 0.5 and global_position.y < stop_y:
		velocity.y = maxf(velocity.y, 2.4)
	# 悬空且离目标还远：说明被墙/楼板挡住了，回退到导航重新绕，不要在半空里用力。
	if not is_on_floor() and global_position.y > 0.6 and flat_dist > 0.8:
		_move_to(target, combat_speed, delta)
		return
	# 梯顶那一阶与楼面之间是竖直落差，光靠向上速度推不上去，要登步。
	if is_on_floor():
		_try_step_up(dir)
	_sanitize_body_motion()
	move_and_slide()


## 自动登步：低处有障碍、抬高 STEP_HEIGHT 后前方畅通，就把身体抬上去。
## 与玩家同一套规则：0.7 米沙袋/车体在高处探针仍有几何，不会被当成台阶爬过去。
func _try_step_up(direction: Vector3) -> void:
	if direction.length_squared() < 0.01:
		return
	var flat := Vector3(direction.x, 0.0, direction.z).normalized()
	var space := get_world_3d().direct_space_state
	if _step_query == null:
		_step_query = PhysicsRayQueryParameters3D.new()
		_step_query.collision_mask = 1
		_step_query.exclude = [get_rid()]
	var low_from := global_position + Vector3(0.0, 0.12, 0.0)
	_step_query.from = low_from
	_step_query.to = low_from + flat * STEP_PROBE
	if space.intersect_ray(_step_query).is_empty():
		return
	var high_from := low_from + Vector3(0.0, STEP_HEIGHT, 0.0)
	_step_query.from = high_from
	_step_query.to = high_from + flat * STEP_PROBE
	if not space.intersect_ray(_step_query).is_empty():
		return
	global_position.y += STEP_HEIGHT
	# 抬上去之后往前送一小步并清掉下落速度：否则下一物理帧又被重力拽回原位，
	# 在楼梯踏面上反复"抬腿—掉回"，看起来就是卡住不上楼。
	global_position += flat * 0.06
	if velocity.y < 0.0:
		velocity.y = 0.0
	# 楼梯是靠斜坡碰撞体接的，站在斜面上时补一点向上速度，让胶囊顺着坡面滑上去。
	var n := get_floor_normal()
	if is_on_floor() and n.y < 0.985:
		velocity.y = maxf(velocity.y, 1.4)


## 外挂钢梯：接近梯底后吸附到梯子中线，竖直爬升，到顶向屋面内侧平移。
func _climb_ladder(info: Dictionary, delta: float) -> void:
	var bottom: Vector3 = info.get("pos", Vector3.ZERO)
	var top: Vector3 = info.get("top", bottom)
	var top_y: float = float(info.get("top_y", top.y))
	var flat := Vector2(bottom.x - global_position.x, bottom.z - global_position.z)
	if flat.length() > 1.1 and global_position.y < top_y - 1.0:
		_move_to(Vector3(bottom.x, 0.1, bottom.z), combat_speed, delta)
		return
	# 到梯底后贴到梯子中线，竖直爬升；爬梯期间不施加重力。
	velocity.x = clampf((bottom.x - global_position.x) * 8.0, -4.0, 4.0)
	velocity.z = clampf((bottom.z - global_position.z) * 8.0, -4.0, 4.0)
	velocity.y = 2.8
	_face_toward(Vector3(bottom.x, global_position.y, bottom.z), delta)
	if global_position.y >= top_y - 0.05:
		var roof_dir: Vector3 = info.get("roof_dir", Vector3.ZERO)
		var inward := Vector3(roof_dir.x, 0.0, roof_dir.z).normalized()
		global_position += inward * 1.1
		velocity = inward * 2.0 + Vector3.UP * 0.5
		_ladder_climb_cooldown = 3.0
	move_and_slide()


func _do_entry(delta: float) -> void:
	if squad == null or player == null:
		return
	var role := squad.entry_role(self)
	if role == 1:
		_entry_as_lead(delta)
	elif role == 2:
		_entry_as_cover(delta)
	_try_fire(delta)


func _entry_as_lead(delta: float) -> void:
	var slot: Vector3 = squad.entry_room_slot(self)
	# 真正贴近门内的房间占位才算突入；门外侧翼不算，否则掩护手会提前跟进。
	if global_position.distance_to(slot) <= 2.5:
		squad.note_entry_lead_inside(true)

	if not squad.entry_cover_ready() and global_position.distance_to(slot) > 1.8:
		# 掩护手还没架好枪之前先贴门外侧翼，不贸然进门挨交叉火力。
		var stage: Vector3 = squad.entry_lead_stage()
		if global_position.distance_to(stage) > 1.6:
			_move_to(stage, combat_speed * 0.9, delta)
		else:
			_stand_still(delta)
			_face_toward(_aim_pos(), delta)
		return

	# 掩护手架好枪、主攻手还在门外时先甩一颗闪光，把房间里的玩家致盲再进，
	# 而不是直接冲进去吃交叉火力。以前突入只有"贴门—架枪—跟进"，没有任何投掷物准备。
	_try_entry_flash(slot)

	if global_position.distance_to(slot) > 1.8:
		_move_to(slot, combat_speed, delta)
	else:
		_stand_still(delta)
		_face_toward(_aim_pos(), delta)
		squad.note_entry_lead_inside(true)


func _entry_as_cover(delta: float) -> void:
	# 主攻手进门后等 1.5 秒再跟进，让两个人分占房间两侧而不是挤在门口。
	if squad.entry_lead_inside():
		_entry_follow_timer += delta
	else:
		_entry_follow_timer = 0.0

	if _entry_follow_timer >= 1.5:
		var slot: Vector3 = squad.entry_room_slot(self)
		if global_position.distance_to(slot) > 1.8:
			_move_to(slot, combat_speed, delta)
		else:
			_stand_still(delta)
			_face_toward(_aim_pos(), delta)
		return

	var anchor: Vector3 = squad.entry_cover_anchor()
	if global_position.distance_to(anchor) > 1.8:
		_move_to(anchor, combat_speed * 0.9, delta)
		squad.note_entry_cover_ready(false)
		return
	_stand_still(delta)
	_face_toward(squad.entry_door_point(), delta)
	# 站到门外 8~12 米、且能顺着门洞看进房间，才算真正架好枪。
	var d_door := global_position.distance_to(squad.entry_door_point())
	var in_band := d_door >= 7.5 and d_door <= 13.0
	var ready := in_band and _door_visible()
	if not ready:
		_entry_ready_wait += delta
		# 家具/隔墙偶尔会挡住门轴上的视线，3 秒后退回只按距离判定，
		# 否则主攻手会永远卡在门外等一个不可能的视线。
		if _entry_ready_wait >= 3.0:
			ready = in_band
	else:
		_entry_ready_wait = 0.0
	squad.note_entry_cover_ready(ready)


## 掩护手检查门洞视线：射线打到门内 2 米的参照点，中途不被墙挡住即可。
func _door_visible() -> bool:
	if squad == null:
		return false
	var a := global_position + Vector3(0, 1.5, 0)
	var b: Vector3 = squad.entry_inside_point()
	var query := PhysicsRayQueryParameters3D.create(a, b, 1)
	query.exclude = [get_rid()]
	return get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## 4 人围房：突入组同时进门，封锁组守其他出口。
func _do_room_clear(delta: float) -> void:
	if squad == null or player == null:
		return
	var role := squad.room_clear_role(self)
	if role == 1:
		var slot: Vector3 = squad.clear_slot(self)
		if global_position.distance_to(slot) > 1.8:
			_move_to(slot, combat_speed, delta)
		else:
			_stand_still(delta)
			_face_toward(_aim_pos(), delta)
	elif role == 2:
		# 封锁组不追玩家：站在出口外掩体后，玩家从任何一个口子出来都会撞上枪口。
		var anchor: Vector3 = squad.block_anchor(self)
		if global_position.distance_to(anchor) > 1.8:
			_move_to(anchor, combat_speed, delta)
		else:
			_stand_still(delta)
			_face_toward(squad.block_exit_point(self), delta)
	_try_fire(delta)


## 诱饵：主动站到掩体外侧开火，把玩家的注意力钉在自己身上。
func _do_bait(delta: float) -> void:
	if squad == null or player == null:
		return
	# 血量低于 40% 立刻脱离，不再站在开阔地挨打。
	if health < max_health * 0.4:
		_do_retreat(delta)
		return
	var anchor: Vector3 = squad.bait_anchor()
	if global_position.distance_to(anchor) > 1.5:
		_move_to(anchor, combat_speed, delta)
	else:
		_stand_still(delta)
		_face_toward(_aim_pos(), delta)
	_try_fire(delta)


## 狙击待命：维持 25~50 米距离、持续预瞄，但不开火（开火时机在 _try_fire 里判定）。
func _do_overwatch(delta: float) -> void:
	if squad == null or player == null:
		return
	var dist := global_position.distance_to(_aim_pos())
	var target: Vector3 = squad.overwatch_anchor()
	# 打完一枪就换位：现实狙击手不会在同一个射击位连开两枪，
	# 枪口焰和枪声会立刻把位置卖给对面。开火后 1.5 秒内沿侧向挪出去，
	# 先保证"打完能活"，再回去继续蹲守。
	if _now() - _last_shot_time < 1.5:
		var away := global_position - player.global_position
		away.y = 0.0
		if away.length() < 0.1:
			away = Vector3(0, 0, 1)
		away = away.normalized()
		var side := Vector3(-away.z, 0.0, away.x)
		target = global_position + away * 4.0 + side * 8.0
	elif dist < 24.0:
		# 太近容易被步枪扫到，先沿玩家反方向借掩体后撤。
		var away := global_position - player.global_position
		away.y = 0.0
		if away.length() < 0.1:
			away = Vector3(0, 0, 1)
		target = global_position + away.normalized() * 8.0
	elif dist > 52.0:
		var to_anchor := squad.overwatch_anchor() - player.global_position
		to_anchor.y = 0.0
		if to_anchor.length() > 0.1:
			target = player.global_position + to_anchor.normalized() * 32.0
	if global_position.distance_to(target) > 1.6:
		_move_to(target, combat_speed * 0.8, delta)
	else:
		_stand_still(delta)
	# 枪口一直压在玩家身上，等待玩家向诱饵开火后暴露自己。
	_face_toward(_aim_pos(), delta)
	_try_fire(delta)


## 是否被指定为投雷火力支援（持续压制 3 秒）。
func _is_grenade_support() -> bool:
	return squad != null and squad.is_grenade_support(self)


## 包夹手观察完就按 ADVANCE 的规则突击；其余职责不受推进节流限制。
func _is_advancing() -> bool:
	return _order == Squad.Order.ADVANCE \
		or (_order == Squad.Order.FLANK and _flank_stage == 2)


## 压制火力该盖住的位置：看得见就是玩家当前位置，否则是最后目击点。
## 跃进/换弹/加速只认盖在这个点附近的弹着，不认全局"有人开火"。
func _suppress_cover_target() -> Vector3:
	if can_see_player and player != null and is_instance_valid(player):
		return player.global_position
	if last_seen_time >= 0.0 and last_seen_pos != Vector3.ZERO:
		return last_seen_pos
	if player != null and is_instance_valid(player):
		return player.global_position
	return Vector3.ZERO


## SUPPRESS 职责开火时上报"谁朝哪打"，供小队判断压制是否盖在玩家身上。
func _note_suppression_shot(aim_pos: Vector3) -> void:
	if _order == Squad.Order.SUPPRESS and squad != null:
		squad.note_suppression_fire(self, aim_pos)


func _advance_allowed() -> bool:
	# 没有指挥链时各自为战，不做跃进节流。
	if squad == null or not squad.is_leader_alive():
		return true
	if _order != Squad.Order.ADVANCE:
		return true
	# 刚听到玩家换弹：这是最好的冲锋窗口，不必再等压制火力在线。
	# 换弹要 2~4 秒，足够从掩体冲到下一个位置。
	if _now() - _reload_heard_time < 1.2:
		return true
	# 没有压制手在看目标，推进手可以自行借掩体前压。
	if not squad.suppressors_engaging(self):
		return true
	if not squad.suppression_covering(_suppress_cover_target(), 2.5):
		return false
	# 成对跃进：一对两人交替移动，同一时刻只放一个人离开掩体，另一个留在原地架枪。
	# 以前按全局时间片放 1~2 人，谁动和"谁在掩护"没有关系，看不出配合。
	# 交叉火力成型时两对可以各出一人，仍然能形成"两人同时压上"。
	return squad.advance_pair_mover(self)


## 预瞄"下一次探头"的位置：最后目击点 + 玩家消失时的横移方向偏移。
## 只用来转身体/转头，不拿来开火——否则就成了隔掩体点名。
func _peek_hint() -> Vector3:
	if can_see_player or player == null:
		return Vector3.ZERO
	if last_seen_time < 0.0 or _now() - last_seen_time > 3.0:
		return Vector3.ZERO
	var lateral := Vector3(_observed_player_vel.x, 0.0, _observed_player_vel.z)
	if lateral.length() < 0.8:
		return Vector3.ZERO
	var to_me := global_position - last_seen_pos
	to_me.y = 0.0
	if to_me.length() < 0.5:
		return Vector3.ZERO
	to_me = to_me.normalized()
	# 垂直于视线的方向 = 玩家沿着掩体边缘探头/缩回的方向。
	var tangent := Vector3(-to_me.z, 0.0, to_me.x)
	var side := 1.0 if tangent.dot(lateral) >= 0.0 else -1.0
	var point := last_seen_pos + tangent * 0.9 * side
	point.y = last_seen_pos.y + 1.2
	return point


func _choose_cover() -> void:
	if level == null or level.cover_points.is_empty() or player == null:
		return
	# 上一轮候选还在算：沿用旧掩体，不重复提交，也不让主线程等待。
	if _cover_pending:
		return

	var player_pos := player.global_position
	var my_pos := global_position
	# FLANK 以侧后锚点作为推进参照，否则"只准靠近玩家"的过滤会把人压回正面。
	# 观察结束进入突击（stage 2）后改回普通参照，掩体选择开始向玩家压进。
	var flank_pos := Vector3.ZERO
	var flanking := _order == Squad.Order.FLANK and _flank_stage < 2 \
		and squad != null and squad.is_leader_alive()
	if flanking:
		flank_pos = squad.flank_anchor(self)
	var anchor := flank_pos if flanking else (player_pos if can_see_player else last_seen_pos)
	# 压制/驻守不主动前压，其余职责逐掩体推进。
	var holding := _order == Squad.Order.SUPPRESS or _order == Squad.Order.HOLD
	# 交叉火力伙伴只查一次，避免每个候选掩体都遍历一遍队友。
	var has_partner := false
	var partner_bearing := 0.0
	if _order == Squad.Order.SUPPRESS and squad != null:
		var partner: EnemyAgent = squad.crossfire_partner(self)
		if partner != null:
			has_partner = true
			partner_bearing = _bearing_to_player(partner.global_position)

	# 纯数据快照：worker 只读这些数组/向量，不碰场景树。
	var covers := PackedVector3Array()
	covers.resize(level.cover_points.size())
	for i in range(level.cover_points.size()):
		covers[i] = level.cover_points[i]["pos"]
	var mate_covers := PackedVector3Array()
	if squad != null:
		for mate in squad.enemies:
			if mate == self or mate.is_dead():
				continue
			if mate.has_cover:
				mate_covers.append(mate.cover_target)

	# 第二威胁：玩家阵营的另一个真实火力点（联机队友 remote_players），
	# 不是共享情报里的玩家位置（同源），也不是己方 AI 队友。
	var threat2_pos := _second_threat_pos(player_pos, my_pos)

	var snapshot := {
		"covers": covers,
		"player_pos": player_pos,
		"my_pos": my_pos,
		"anchor": anchor,
		"anchor_dist": my_pos.distance_to(anchor),
		"flank_pos": flank_pos,
		"flanking": flanking,
		"holding": holding,
		"has_cover": has_cover,
		"cover_target": cover_target,
		"preferred_range": preferred_range,
		"order": _order,
		"has_partner": has_partner,
		"partner_bearing": partner_bearing,
		"mate_covers": mate_covers,
		"threat2_pos": threat2_pos,
	}
	_cover_result = {}
	_cover_task = WorkerThreadPool.add_task(
		Callable(get_script(), "_cover_job").bind(snapshot, _cover_result), false, "enemy_cover")
	_cover_pending = true


## worker 侧纯函数：过滤 + 评分（不含遮挡射线），按 base 分从高到低返回候选。
## 遮挡固定加 100 分，所以主线程只需对可能改写最优的少量候选补射线，结果与逐点打射线等价。
static func _cover_job(snapshot: Dictionary, out: Dictionary) -> void:
	var covers: PackedVector3Array = snapshot["covers"]
	var player_pos: Vector3 = snapshot["player_pos"]
	var my_pos: Vector3 = snapshot["my_pos"]
	var anchor: Vector3 = snapshot["anchor"]
	var anchor_dist: float = snapshot["anchor_dist"]
	var flank_pos: Vector3 = snapshot["flank_pos"]
	var flanking: bool = snapshot["flanking"]
	var holding: bool = snapshot["holding"]
	var has_cover: bool = snapshot["has_cover"]
	var cover_target: Vector3 = snapshot["cover_target"]
	var preferred_range: float = snapshot["preferred_range"]
	var order: int = snapshot["order"]
	var has_partner: bool = snapshot["has_partner"]
	var partner_bearing: float = snapshot["partner_bearing"]
	var mate_covers: PackedVector3Array = snapshot["mate_covers"]
	var threat2_pos: Vector3 = snapshot.get("threat2_pos", Vector3.ZERO)

	var cands: Array = []
	for i in range(covers.size()):
		var pos: Vector3 = covers[i]
		var d_player := pos.distance_to(player_pos)
		if d_player < 5.0 or d_player > 34.0:
			continue
		var d_me := pos.distance_to(my_pos)
		if d_me > 20.0:
			continue
		# 推进时只挑比当前位置更靠近目标的掩体，别为了换掩体往回跑。
		if not holding and pos.distance_to(anchor) > anchor_dist + 2.0:
			continue

		var score := 30.0 - d_me * 0.8
		# 兵种偏好距离：冲锋兵贴近、狙击手拉开。
		score += clampf(25.0 - absf(d_player - preferred_range), -25.0, 25.0)

		if not holding:
			# 掩体间转移：优先更靠近目标的"下一个"掩体，而不是一直蹲同一个。
			score += clampf((anchor_dist - pos.distance_to(anchor)) * 1.6, -28.0, 28.0)
			if has_cover and pos.distance_to(cover_target) < 2.5:
				score -= 26.0

		# 指挥官的职责直接改变掩体偏好。
		if order == Squad.Order.FLANK:
			var to_cover := (pos - player_pos).normalized()
			var to_me := (my_pos - player_pos).normalized()
			score += (1.0 - to_cover.dot(to_me)) * 45.0
			# 接近包夹点时才奖励锚点距离；转入突击后不再往侧后拉。
			if flanking:
				score += clampf(30.0 - pos.distance_to(flank_pos) * 2.0, -25.0, 30.0)
		elif order == Squad.Order.SUPPRESS:
			score += clampf(20.0 - d_player, -20.0, 20.0)
			# 和另一名压制手分居玩家两侧，让玩家转身就会暴露给另一边。
			if has_partner:
				var candidate_bearing := _cover_bearing(pos, player_pos)
				var separation := _cover_angle_between(partner_bearing, candidate_bearing)
				score += clampf(rad_to_deg(separation), 0.0, 180.0) * 0.45
				# 60 度是交叉火力成立线：过线额外加分，让掩体选择真的把两翼拉开。
				if separation >= deg_to_rad(Squad.CROSSFIRE_MIN_DEG):
					score += 18.0
		elif order == Squad.Order.HOLD:
			score -= d_me * 1.5

		# 不和队友挤同一个掩体，逼出分散站位。
		for mate_pos in mate_covers:
			if mate_pos.distance_to(pos) < 3.5:
				score -= 50.0
				break

		# 第二威胁的遮挡判定不在这里做几何启发式（夹角方向易反），
		# 交给主线程 _apply_cover_result 的真实遮挡射线 +40 分。

		# 有序插入：base 分降序；同分按原 cover_points 索引升序，保持"先到先得"。
		var at := cands.size()
		while at > 0:
			var prev: Array = cands[at - 1]
			var prev_score: float = prev[0]
			if score > prev_score or (score == prev_score and i < int(prev[1])):
				at -= 1
			else:
				break
		cands.insert(at, [score, i, pos])

	out["cands"] = cands
	out["player_pos"] = player_pos
	out["threat2_pos"] = threat2_pos


static func _cover_bearing(pos: Vector3, player_pos: Vector3) -> float:
	var d := pos - player_pos
	return atan2(d.x, d.z)


static func _cover_angle_between(a: float, b: float) -> float:
	var diff := absf(a - b)
	if diff > PI:
		diff = TAU - diff
	return diff


## 第二威胁位置：玩家阵营的另一个真实火力点（联机队友 remote_players 组）。
## 不拿共享情报里的玩家位置（与 primary 同源），也不拿己方 AI 队友冒充侧翼。
## 单人局无 remote_players 时返回 ZERO，掩体评分退化为只考虑玩家一面。
func _second_threat_pos(player_pos: Vector3, my_pos: Vector3) -> Vector3:
	for node in get_tree().get_nodes_in_group("remote_players"):
		if not is_instance_valid(node) or not (node is Node3D):
			continue
		var body := node as Node3D
		# 存活判定：有 is_alive 用之，否则 dead 标记不为 true。
		if body.has_method("is_alive") and not body.is_alive():
			continue
		if body.get("dead") == true:
			continue
		var p := body.global_position
		# 与主玩家足够分离（>3m）才算独立火力点，且离自己不能太近（>5m）。
		if p.distance_to(player_pos) > 3.0 and p.distance_to(my_pos) > 5.0:
			return p
	return Vector3.ZERO


## 主线程应用候选：遮挡射线仍在这里打；base + 140 都超不过当前最优的后续候选直接跳过。
func _apply_cover_result() -> void:
	var cands: Array = _cover_result.get("cands", [])
	var player_pos: Vector3 = _cover_result.get("player_pos", Vector3.ZERO)
	var threat2_pos: Vector3 = _cover_result.get("threat2_pos", Vector3.ZERO)
	var best_score := -INF
	var best_idx := -1
	var best_pos := Vector3.ZERO
	var found := false
	for c in cands:
		var base: float = c[0]
		var idx: int = c[1]
		var pos: Vector3 = c[2]
		# 候选按 base 降序，玩家遮挡+100、第二威胁遮挡+40；上限 140。
		if found and base + 140.0 < best_score:
			break
		var score := base
		if _is_occluded(player_pos, pos):
			score += 100.0
		if threat2_pos != Vector3.ZERO and _is_occluded(threat2_pos, pos):
			score += 40.0
		if not found or score > best_score or (score == best_score and idx < best_idx):
			best_score = score
			best_idx = idx
			best_pos = pos
			found = true

	has_cover = found
	cover_target = best_pos
	_cover_result = {}


## 包夹阶段推进：抵达侧后锚点后停下观察 2 秒，再转入突击。
func _update_flank(delta: float) -> void:
	if _order != Squad.Order.FLANK or squad == null or not squad.is_leader_alive():
		_flank_stage = 0
		_flank_observe = 0.0
		_flank_approach = 0.0
		return
	if _flank_stage == 1:
		_flank_observe = maxf(0.0, _flank_observe - delta)
		if _flank_observe <= 0.0:
			_flank_stage = 2
			# 立刻重新挑一次掩体，突击阶段从"绕后参照"切回"向玩家压进"。
			_cover_timer = 0.0
		return
	if _flank_stage == 2:
		return

	# 玩家附近有烟时包抄要慢：烟里绕后容易和队友撞在一起、也看不清目标，
	# 现实里会先等烟散。推进计时按 1/4 累计，8 秒才等于原来的 2 秒；
	# 到达距离同时放宽到 6 米，避免几个人挤在烟边同一个锚点上。
	var smoke_near := player != null \
		and not SmokeField.nearest_cloud(player.global_position, 14.0).is_empty()
	_flank_approach += delta * (0.25 if smoke_near else 1.0)
	var arrive_dist := 6.0 if smoke_near else 3.0
	var anchor: Vector3 = squad.flank_anchor(self)
	# 走到锚点 3 米内（烟中 6 米），或在附近掩体后就位，都算到达包夹点。
	# 锚点可能落在建筑/箱体里导致寻路走不到，超过 8 秒就按"已到"处理，
	# 否则包夹手会永远卡在绕后路上。
	var arrived := global_position.distance_to(anchor) <= arrive_dist \
		or (state == State.COMBAT and _at_cover_physical and cover_target.distance_to(anchor) <= 5.0) \
		or _flank_approach >= 8.0
	if arrived:
		_flank_stage = 1
		_flank_observe = 2.0
		_flank_approach = 0.0


## 投雷窗口内改冲落点附近掩体；只在 ADVANCE、18 米内且轮到本人才成立。
func _flush_target() -> Dictionary:
	if squad == null or _order != Squad.Order.ADVANCE:
		return {}
	var ev: Dictionary = squad.get_grenade_flush(3.0)
	if ev.is_empty():
		return {}
	var flush_pos: Vector3 = ev["pos"]
	if global_position.distance_to(flush_pos) > 18.0:
		return {}
	if not squad.is_flush_mover(self):
		return {}
	var cover: Vector3 = _nearest_cover_near(flush_pos, 5.0)
	cover.y = 0.1
	return {"pos": cover}


## 落点 radius 米内最近的掩体；没有就退回落点本身。
func _nearest_cover_near(origin: Vector3, radius: float) -> Vector3:
	var best := origin
	var best_dist := radius
	if level != null:
		for point in level.cover_points:
			var pos: Vector3 = point["pos"]
			var d := pos.distance_to(origin)
			if d < best_dist:
				best_dist = d
				best = pos
	return best


## 从玩家指向某点的方位角（弧度），用于和队友拉出夹击角。
func _bearing_to_player(pos: Vector3) -> float:
	var d := pos - player.global_position
	return atan2(d.x, d.z)


## 两个方位角之间的最小夹角（弧度，0..PI）。
func _angle_between(a: float, b: float) -> float:
	var diff := absf(a - b)
	if diff > PI:
		diff = TAU - diff
	return diff


func _is_occluded(from_pos: Vector3, to_pos: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if _occlude_query == null:
		_occlude_query = PhysicsRayQueryParameters3D.new()
		_occlude_query.collision_mask = 1
	# 这里刻意不加 exclude：历史上这条射线没有排除自身，掩体评分一直按这个口径
	# 算（站得贴近候选点时可能把自己也算成遮挡）。复用对象不改判定，只是省分配。
	_occlude_query.from = from_pos + Vector3(0, 1.2, 0)
	_occlude_query.to = to_pos + Vector3(0, 0.9, 0)
	var hit := space.intersect_ray(_occlude_query)
	return not hit.is_empty()


## 预瞄点：只在负责压制、且刚失去视线 4 秒内有效，其余情况返回空字典。
func _preaim_point() -> Dictionary:
	# 队友呼叫的反压制优先：朝压制源位置打一轮，哪怕自己从没见过玩家。
	# 这是唯一允许"没有记忆也开枪"的入口，所以必须在 order/记忆条件之前返回。
	if _counter_fire_timer > 0.0 and _counter_fire_pos != Vector3.ZERO:
		if global_position.distance_to(_counter_fire_pos) > 1.5:
			return {"pos": _counter_fire_pos + Vector3(0, 1.1, 0)}
	if _order != Squad.Order.SUPPRESS or squad == null or not squad.is_leader_alive():
		return {}
	if can_see_player or _live_target_body() == null:
		return {}
	if last_seen_time < 0.0 or _now() - last_seen_time > 4.0:
		return {}
	# 玩家被看见时的速度外推 0.3 秒，落在掩体出口而不是他缩回去的位置。
	var predicted := last_seen_pos + _observed_player_vel * 0.3
	predicted.y = 0.1
	return {"pos": predicted}


## 机枪刮角是否成立：重装兵、指挥官活着、正在 SUPPRESS、玩家失联但位置在 4 秒内。
func _shred_active() -> bool:
	if kind != "heavy" or squad == null or not squad.is_leader_alive():
		return false
	if _order != Squad.Order.SUPPRESS:
		return false
	if can_see_player or _live_target_body() == null:
		return false
	return last_seen_time > 0.0 and _now() - last_seen_time <= 4.0


## 刮角弹着点：最后目击位置周围 2~3 米的边缘，偏向玩家上次横移的一侧。
## 弹着点每发轮换，玩家看到的是"墙角被一梭子一梭子地刮"，但猜不到下一发在哪。
func _shred_targets() -> Array[Vector3]:
	var pts: Array[Vector3] = []
	if player == null:
		return pts
	var base := last_seen_pos
	var to_me := global_position - base
	to_me.y = 0.0
	if to_me.length() < 0.1:
		to_me = Vector3(0, 0, 1)
	to_me = to_me.normalized()
	var tangent := Vector3(-to_me.z, 0.0, to_me.x)
	# 玩家上次横向移动的一侧，就是他更可能探头还击的方向，弹着点往那边偏。
	var side := 1.0
	var horiz := Vector3(_observed_player_vel.x, 0.0, _observed_player_vel.z)
	if horiz.length() > 0.3:
		side = 1.0 if tangent.dot(horiz) >= 0.0 else -1.0
	var lateral := [1.5, 2.4, 2.9, -2.1]
	for k in lateral.size():
		var p := base + tangent * (float(lateral[k]) * side) \
			+ to_me * randf_range(-0.5, 0.5)
		p.y = 0.1 + randf_range(0.9, 1.5)
		pts.append(p)
	return pts


## 对空还击：支援直升机的舱门炮手是天上唯一能打的目标（机体没有碰撞体）。
## 单开一条路径，不并进 _try_fire 的主状态机——那套从头到尾绑在 player / can_see_player 上，
## 直接改会把「有没有发现玩家」和「能不能打飞机」耦合成同一个开关。
## 节奏 1.6~3 秒看一眼，能看见就打 1~2 发点射，命中只扣 5 血：
## 十几个兵一起抬头也不会把炮手秒掉，但玩家会看到曳光从街上往天上窜、炮手血一格一格掉。
const AIR_FIRE_RANGE := 150.0
const AIR_FIRE_INTERVAL := 1.6
const AIR_FIRE_SPREAD := 0.035
## 每发只扣 2 点：这是"压制炮手"的表现，不是第二个击杀途径。
## 再配套一条下限（AIR_FIRE_MIN_HEALTH）：地面火力削到 16 点就停手，
## 炮手要死只能玩家自己打——docs/DESIGN_RULES.md 明确不加"击落直升机"的玩法。
const AIR_FIRE_DAMAGE := 2.0
const AIR_FIRE_MIN_HEALTH := 16.0
## 只有一部分守军会抬头：全员同时对空会让 20 秒的扫射窗口变成曳光弹烟花。
const AIR_FIRE_ENGAGE_CHANCE := 0.45
var _air_fire_timer := 0.0


func _try_fire_air(delta: float) -> void:
	_air_fire_timer = maxf(0.0, _air_fire_timer - delta)
	# 包扎/救治读条期间双手占着，抬头打直升机也免了。
	if _air_fire_timer > 0.0 or reloading or blinded > 0.0 \
			or _bandage_playing or _medic_cast > 0.0:
		return
	var heli: Node3D = Support.active_heli
	if heli == null or not is_instance_valid(heli):
		return
	# 冷却先起算：没有目标时不必每物理帧重扫一遍组表。
	_air_fire_timer = AIR_FIRE_INTERVAL * randf_range(0.8, 1.4)
	if randf() > AIR_FIRE_ENGAGE_CHANCE:
		return
	var eye := _eye_marker.global_position if _eye_marker != null 		else global_position + Vector3(0, 1.55, 0)
	var best: Node3D = null
	var best_dist := AIR_FIRE_RANGE
	for node in get_tree().get_nodes_in_group("heli_gunners"):
		var gunner := node as Node3D
		if gunner == null or not is_instance_valid(gunner) or not gunner.visible:
			continue
		# 只打当前这架（联机时客户端也可能各有一架，别打错）。
		if gunner.get_parent() != heli:
			continue
		var d := eye.distance_to(gunner.global_position)
		if d < best_dist:
			best_dist = d
			best = gunner
	if best == null:
		return
	# 视线：烟幕与墙体都挡（层 1 射线只查静态几何，人和丢出来的东西不算）。
	if SmokeField.blocks_segment(eye, best.global_position):
		return
	var sight := PhysicsRayQueryParameters3D.create(eye, best.global_position, 1)
	sight.exclude = [get_rid()]
	if not get_world_3d().direct_space_state.intersect_ray(sight).is_empty():
		return
	var rounds := randi_range(1, 2)
	for i in rounds:
		if not is_instance_valid(self) or state == State.DEAD:
			return
		_fire_round_air(eye, best)
		if i + 1 < rounds:
			await get_tree().create_timer(0.09).timeout


## 对空的一发：散布比打人更大（抬头打移动目标本来就难），命中只认炮手。
func _fire_round_air(eye: Vector3, gunner: Node3D) -> void:
	var aim := gunner.global_position + Vector3(
		randf_range(-0.25, 0.25), randf_range(-0.15, 0.25), randf_range(-0.25, 0.25))
	var dist := eye.distance_to(aim)
	var dir := (aim - eye).normalized()
	dir = dir.rotated(Vector3.UP, randf_range(-AIR_FIRE_SPREAD, AIR_FIRE_SPREAD))
	dir = dir.rotated(Vector3.RIGHT, randf_range(-AIR_FIRE_SPREAD * 0.6, AIR_FIRE_SPREAD * 0.6))
	var query := PhysicsRayQueryParameters3D.create(eye, eye + dir * (dist + 8.0), 1 | 4)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	_muzzle_flash()
	Sfx.play_at("enemy_shot", global_position + Vector3(0, 1.2, 0), -9.0, randf_range(0.9, 1.1))
	if squad != null:
		squad.note_shot(self, global_position)
	if hit.is_empty():
		Support.spawn_air_tracer(eye, eye + dir * (dist + 8.0))
		return
	Support.spawn_air_tracer(eye, hit.position)
	var collider = hit.collider
	# 只有舱门炮手吃伤害：同层还有别的敌人与联机替身，不能顺手打成友伤。
	if collider != null and collider.is_in_group("heli_gunners"):
		# 削到下限就停：炮手最后这十几点血留给玩家自己打。
		var hp := float(collider.get("health"))
		if hp > AIR_FIRE_MIN_HEALTH and collider.has_method("take_hit"):
			collider.take_hit(AIR_FIRE_DAMAGE, "torso", dir)
	HitFx.bullet_hole(hit.position, hit.normal, HitFx.surface_kind_of(collider))


func _try_fire(delta: float) -> void:
	if _live_target_body() == null:
		_react_timer = 0.0
		_burst_left = 0
		return
	# 换弹期间不开火；退掩体的位移由 _handle_reloading 负责。
	if reloading:
		_burst_left = 0
		return

	# 梭内补枪：每 0.09 秒一发，与 fire_interval 解耦。
	# 这里提前返回，_fire_timer 不在梭内递减，梭打完后才重新起算下一梭的间隔。
	if _burst_left > 0:
		_burst_timer -= delta
		if _burst_timer <= 0.0:
			_burst_timer += BURST_GAP
			_burst_left -= 1
			_fire_round(_default_fire_target(), 1.0)
		return

	_fire_timer -= delta

	# 狙击待命：玩家不开枪就不暴露位置，只有诱饵把玩家火力引出来后才还击。
	if _order == Squad.Order.OVERWATCH:
		if squad == null or not squad.is_leader_alive():
			return
		if not can_see_player or _now() - _player_fired_time > 0.6:
			_react_timer = 0.0
			return

	# 看不见玩家时：重装兵优先刮角扫射，其余情况只有压制手做预瞄压制。
	# 刮角必须排在预瞄前面——两者的触发条件几乎一样，否则重装兵永远走预瞄分支。
	var shredding := false
	var preaim: Dictionary = {}
	if not can_see_player:
		if _shred_active():
			shredding = true
		else:
			preaim = _preaim_point()
			if preaim.is_empty():
				_react_timer = 0.0
				return
	if not shredding:
		_shred_burst = 0

	_react_timer += delta
	# 狙击还击 / 投雷掩护需要比平时更快的反应。
	var needed := reaction_time
	# 看不见但已经在预瞄（听声/记忆点）时，警戒度越高举枪越快，最多 -35%：
	# 被惊动过的敌人不会像刚巡逻的哨兵那样愣一下。看得见的那一路不加成，
	# 否则正面对枪的第一发会整体变快、破坏已经调好的难度。
	if not can_see_player:
		needed *= 1.0 - clampf(alertness / 100.0, 0.0, 1.0) * 0.35
	if _order == Squad.Order.OVERWATCH:
		needed *= 0.4
	elif _is_grenade_support():
		needed *= 0.5
	if _react_timer < needed:
		return
	if _fire_timer > 0.0:
		return
	# 压制手打得更密，逼玩家缩在掩体后；投雷掩护期间再提一档射速。
	var interval := fire_interval
	if _order == Squad.Order.SUPPRESS:
		interval *= 0.75
	if _is_grenade_support():
		interval *= 0.85
	if shredding:
		# 5~8 发一梭，然后空出半秒：玩家能明显听出这是刮角点射。
		_shred_burst += 1
		if _shred_burst >= _shred_burst_len:
			_shred_burst = 0
			_shred_burst_len = randi_range(5, 8)
			interval = 0.6
	_fire_timer = interval
	if shredding:
		# 刮角：每一发轮换一个玩家最后位置周围的边缘点，封住探头方向。
		# 保持原来的单发节奏，不并进新的连发系统。
		var pts: Array[Vector3] = _shred_targets()
		if pts.is_empty():
			return
		_shred_index += 1
		var shred_pos: Vector3 = pts[_shred_index % pts.size()]
		_note_suppression_shot(shred_pos)
		_fire_round(shred_pos, 2.5)
		return
	if not preaim.is_empty():
		# 预瞄压制：瞄预测位置，散布放大一倍，不求命中只求把玩家钉住。
		var predicted: Vector3 = preaim["pos"]
		_note_suppression_shot(predicted)
		_fire_round(predicted + Vector3(0, 1.0, 0), 2.0, true)
		return

	# 精确/快速单发：狙击手、OVERWATCH、28 米外。其余情况打点射，
	# 机枪手一梭 10~16 发，其余 3~6 发（burst_min/burst_max 由兵种声明）。
	var dist := global_position.distance_to(_aim_pos())
	var aim_point := _default_fire_target()
	if kind == "sniper" or _order == Squad.Order.OVERWATCH or dist > 28.0:
		_note_suppression_shot(aim_point)
		_fire_round(aim_point, 1.0)
		return
	_burst_left = randi_range(burst_min, burst_max)
	_burst_timer = BURST_GAP
	# 扣掉本梭已经打出的第一发，剩下的留给后续帧按 0.09 秒间隔补。
	_burst_left -= 1
	_note_suppression_shot(aim_point)
	_fire_round(aim_point, 1.0)


## 精确射手蓄力：站定并持续看见目标才慢慢变准；移动或失去视野时以两倍速度回落。
func _update_steady_aim(delta: float) -> void:
	if aim_time <= 0.0:
		return
	var moving := Vector2(velocity.x, velocity.z).length() > 0.35
	if can_see_player and not moving and not reloading:
		_steady_aim = minf(_steady_aim + delta, aim_time)
	else:
		_steady_aim = maxf(_steady_aim - delta * 2.0, 0.0)


## 少量概率瞄头，大部分打躯干。
func _default_fire_target() -> Vector3:
	var body := _aim_body()
	if body == null:
		return global_position
	var head_chance := 0.12
	if aim_time > 0.0:
		head_chance = lerpf(0.12, 0.45, clampf(_steady_aim / maxf(aim_time, 0.01), 0.0, 1.0))
	var aim_height := 1.5 if randf() < head_chance else 1.1
	return body.global_position + Vector3(0, aim_height, 0)


## 打一发：算散布、打射线、结算伤害，并扣 1 发弹药。
## 伤害数值与散布公式原样保留；preaim_shot 只用来决定是否加弹着火花。
func _fire_round(target: Vector3, spread_mult: float, preaim_shot := false) -> void:
	if reloading:
		return
	# 射线从枪口 Marker 出发，和枪口焰、模型位置保持一致；
	# 模型缺失时退回旧眼位（蹲姿 1.05 / 站姿 1.5），逻辑仍能跑。
	var eye: Vector3
	if _muzzle_marker != null:
		eye = _muzzle_marker.global_position
	else:
		var eye_height := 1.05 if peek_low else 1.5
		eye = global_position + Vector3(0, eye_height, 0)
	var dist := eye.distance_to(target)
	if dist > fire_range:
		return
	# 队友挡在枪线上：这一发不打。
	# 以前射线只查世界和玩家，子弹会从队友身上穿过去——画面上就是对着队友
	# 后背放空枪，既不真实也浪费整梭。现在先侧移让出射界（见 _note_blocked_shot）。
	var blocker := _blocking_ally(eye, target)
	if blocker != null:
		_note_blocked_shot(eye, target, blocker.global_position)
		return
	# 提前量：打横移的目标时朝他移动方向补一段，而不是永远打他刚才站的地方。
	# 只补看得见的目标；盲射/预瞄本身用的就是预测点，再补就重复了。
	if not preaim_shot and can_see_player:
		target += _lead_shift(target, eye, dist)
	# 每开一枪扣 1 发；霰弹枪一次击发也只算 1 发。
	ammo -= 1
	_last_shot_time = _now()
	# 开枪同样是交火：边打边包扎不合理，6 秒静默窗口从这一枪重新算。
	_last_combat_time = _last_shot_time
	if ammo <= 0:
		ammo = 0
		_burst_left = 0
		start_reload()

	var spread := (0.007 + dist / 90.0 * 0.02) * spread_mult
	# 手臂受伤后握不稳枪：半档 ×1.5，归零 ×2.0。
	spread *= lerpf(1.0, LIMB_ARM_SPREAD_MULT, limb_severity(limb_arm))
	spread *= self.spread_mult
	# 兵种准度：精确射手 0.55、机枪手 1.25（越小越准）。
	spread *= accuracy
	if aim_time > 0.0 and aim_bonus > 0.0:
		var charge := clampf(_steady_aim / maxf(aim_time, 0.01), 0.0, 1.0)
		spread *= 1.0 - aim_bonus * charge
	# 被压制时手抖：压制越满散布越大，最多放大到 2.2 倍。
	spread *= 1.0 + clampf(suppression / 100.0, 0.0, 1.0) * 1.2
	# 自己或目标在烟里：肉眼只剩一团轮廓，散布放大，打不准。
	# 热成像敌人不受烟雾影响，但中远距离本身精度就不高（平衡其透烟优势）。
	if _thermal_ai:
		spread *= 1.0 + clampf((dist - 18.0) / 70.0, 0.0, 1.0) * 0.65
	else:
		var smoke := SmokeField.density_at(eye) + SmokeField.density_at(target)
		if smoke > 0.05:
			spread *= 1.0 + clampf(smoke, 0.0, 2.0) * 1.6
	var dir := (target - eye).normalized()
	dir = dir.rotated(Vector3.UP, randf_range(-spread, spread))
	dir = dir.rotated(Vector3.RIGHT, randf_range(-spread * 0.5, spread * 0.5))

	var space := get_world_3d().direct_space_state
	if _shot_query == null:
		_shot_query = PhysicsRayQueryParameters3D.new()
		# 4 = 敌人 / 联机替身层。子弹要能被队友和对手挡住：
		# 以前只查 1|2（世界 + 本机玩家），子弹穿过队友和替身，视觉上完全穿模，
		# 也让"挡枪线"这件事对 AI 不存在。
		_shot_query.collision_mask = 1 | 2 | 4
		_shot_query.exclude = [get_rid()]
	_shot_query.from = eye
	_shot_query.to = eye + dir * (dist + 4.0)
	var hit := space.intersect_ray(_shot_query)

	# 近失弹压制：只按子弹真正飞过的这一段算，墙后的人不会被隔墙压住。
	# 打中身体时额外加一档，让"被打"比"被打偏"更早触发撤退。
	var suppressed_body := _live_target_body()
	if suppressed_body is Player and suppressed_body.is_alive():
		var player_center := suppressed_body.global_position + Vector3(0, 1.1, 0)
		var path_len := dist + 4.0
		if not hit.is_empty():
			path_len = eye.distance_to(hit.position)
		var seg := dir * path_len
		var close_t := clampf(
			(player_center - eye).dot(seg) / maxf(seg.length_squared(), 0.001), 0.0, 1.0)
		var closest := eye + seg * close_t
		var miss_dist := closest.distance_to(player_center)
		if miss_dist < 2.5:
			(suppressed_body as Player).add_suppression(
				lerpf(18.0, 6.0, miss_dist / 2.5) * suppress_mult, eye)
			# 实录音的破空声更短更脆，音量比合成版高 3dB，保证方向感清楚。
			if randf() < 0.55:
				var whiz_db := -7.0 if Sfx.has_real("whiz") else -10.0
				Sfx.play_at("whiz", closest, whiz_db, randf_range(0.9, 1.1))

	_muzzle_flash()
	Sfx.play_at("enemy_shot", global_position + Vector3(0, 1.2, 0), -9.0, randf_range(0.9, 1.1))
	if squad != null:
		squad.note_shot(self, global_position)

	if hit.is_empty():
		return
	var collider = hit.collider
	if collider == player:
		var part := Loadout.resolve_part(hit.position, player)
		# 距离衰减：同一口径飞得越远打人越轻，和玩家的伤害链路共用一张表。
		# 第五个参数是弹道来向（击中点指向射手），盾牌靠它判断是不是正面命中。
		var incoming: Vector3 = (hit.position - eye).normalized()
		player.take_hit(damage * GameState.enemy_damage_mult() * _falloff_at(eye, hit.position),
			part, "", "", incoming)
		player.add_suppression(30.0, eye)
	elif collider is Node3D and (collider as Node3D).is_in_group("remote_players"):
		# 合作模式里的队友：伤害必须转给他自己的 Player 结算，
		# 否则敌人对他"看得见、打不中"，全程零威胁。弹种带着自己的口径走，
		# 目标端按真实插板和弹种挡弹。
		var victim := collider as Node3D
		var part := Loadout.resolve_part(hit.position, victim)
		var dmg := damage * GameState.enemy_damage_mult() * _falloff_at(eye, hit.position)
		if victim.has_method("take_hit_from_ai"):
			victim.take_hit_from_ai(dmg, part, _ammo_id, (hit.position - eye).normalized())
		elif victim.has_method("take_hit"):
			victim.take_hit(dmg, part)
		HitFx.bullet_hole(hit.position, hit.normal, HitFx.surface_kind_of(collider))
	elif collider is EnemyAgent:
		# 挡在枪线上的队友：子弹停在他身上，但不结算伤害（AI 之间没有友伤）。
		# 留弹孔和火花，让"打到自己人"这件事在画面里成立，玩家也能看出他们被堵住了。
		HitFx.bullet_hole(hit.position, hit.normal, HitFx.surface_kind_of(collider))
	else:
		# 敌人子弹打在墙体/掩体上同样留弹孔，玩家能靠弹着点判断压制来自哪个方向。
		HitFx.bullet_hole(hit.position, hit.normal, HitFx.surface_kind_of(collider))
		if preaim_shot:
			# 预瞄弹打在玩家掩体边缘：再加一层火花，强化"被盯上"的压迫感。
			_spawn_impact(hit.position)


## 距离伤害衰减：同一口径飞得越远打人越轻，和玩家的伤害链路共用一张表。
func _falloff_at(from_pos: Vector3, hit_pos: Vector3) -> float:
	if _caliber_id == "":
		return 1.0
	return Ballistics.distance_mult(_caliber_id, _ammo_id, from_pos.distance_to(hit_pos))


## 提前量：按目标速度和弹速算出"该打哪儿"。
## 只朝水平方向补（竖直方向的人体高度差由 _default_fire_target 负责），
## 不同兵种的补正系数不同——冲锋兵端着冲锋枪贴脸，本来就不该会算提前量。
const LEAD_BULLET_SPEED := 420.0
const LEAD_MAX := 2.4


func _lead_shift(target: Vector3, eye: Vector3, dist: float) -> Vector3:
	var body := _aim_body()
	if body == null:
		return Vector3.ZERO
	var v = body.get("velocity")
	if not (v is Vector3):
		return Vector3.ZERO
	var flat := Vector3((v as Vector3).x, 0.0, (v as Vector3).z)
	if flat.length() < 1.5:
		return Vector3.ZERO
	var factor := 0.6
	match kind:
		"sniper":
			factor = 0.95
		"commander":
			factor = 0.8
		"boss":
			factor = 0.85
		"rifleman":
			factor = 0.7
		"heavy":
			factor = 0.6
		"grenadier":
			factor = 0.55
		"rusher":
			factor = 0.45
		# 扩展兵种：侦察兵与刺客枪口甩得快（近战贴脸），霰弹兵/爆破手/重装突击兵偏慢。
		"scout":
			factor = 0.9
		"assassin":
			factor = 0.75
		"shotgunner":
			factor = 0.5
		"sapper":
			factor = 0.55
		"juggernaut":
			factor = 0.55
	var shift := flat * (dist / LEAD_BULLET_SPEED) * factor
	# 目标横移速度再快，也不该把枪口甩到掩体外面去。
	if shift.length() > LEAD_MAX:
		shift = shift.normalized() * LEAD_MAX
	return shift


## 枪线上有没有自己人（活着的敌人）。返回挡枪的那个，没有返回 null。
func _blocking_ally(eye: Vector3, target: Vector3) -> Node3D:
	if squad == null:
		return null
	var to := target - eye
	var length := to.length()
	if length < 2.0:
		return null
	if _ally_query == null:
		_ally_query = PhysicsRayQueryParameters3D.new()
		_ally_query.collision_mask = 4
		_ally_query.exclude = [get_rid()]
	_ally_query.from = eye
	# 末端留 0.8 米：贴着目标的那个队友不影响这一发。
	_ally_query.to = eye + to.normalized() * maxf(length - 0.8, 0.2)
	var hit := get_world_3d().direct_space_state.intersect_ray(_ally_query)
	if hit.is_empty():
		return null
	var other = hit.collider
	if other == null or other == self or not is_instance_valid(other):
		return null
	if other is EnemyAgent and not (other as EnemyAgent).is_dead():
		return other as Node3D
	return null


## 被自己人挡枪线：先忍两枪，持续被挡就朝没人的一侧横移半步。
## 这是"不朝队友后背开枪"的另一半——光不开枪只会站着发呆。
func _note_blocked_shot(eye: Vector3, target: Vector3, ally_pos: Vector3) -> void:
	_block_time += 0.1
	if _block_shift_timer > 0.0 or _block_time < 0.3:
		return
	var to := target - eye
	to.y = 0.0
	if to.length() < 0.1:
		return
	var lateral := Vector3(-to.z, 0.0, to.x).normalized()
	# 队友在枪线的哪一侧，就往另一侧让。
	if lateral.dot(ally_pos - global_position) > 0.0:
		lateral = -lateral
	_block_shift_dir = lateral
	_block_shift_timer = 0.55
	_block_time = 0.0
	# 让位时顺手重挑一次掩体：让完之后要有个新站位，而不是原地挪半步又对齐。
	_cover_timer = minf(_cover_timer, 0.25)



## 预瞄压制的弹着点火花：短促膨胀后消失，不抢真实命中的血雾表现。
## 网格与材质每发都一样，静态共享；只有节点本身要新建（靠 Tween 缩放自毁）。
static var _spark_mesh: SphereMesh
static var _spark_mat: StandardMaterial3D


func _spawn_impact(pos: Vector3) -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	if _spark_mesh == null:
		_spark_mesh = SphereMesh.new()
		_spark_mesh.radius = 0.05
		_spark_mesh.height = 0.1
	if _spark_mat == null:
		_spark_mat = StandardMaterial3D.new()
		_spark_mat.albedo_color = Color(1.0, 0.75, 0.35)
		_spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_spark_mat.emission_enabled = true
		_spark_mat.emission = Color(1.0, 0.6, 0.2)
		_spark_mat.emission_energy_multiplier = 3.0
	var spark := MeshInstance3D.new()
	spark.mesh = _spark_mesh
	spark.material_override = _spark_mat
	spark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(spark)
	spark.global_position = pos
	var tween := spark.create_tween()
	tween.tween_property(spark, "scale", Vector3.ZERO, 0.25)
	tween.tween_callback(spark.queue_free)


## 投掷物决策：掷弹兵负责破片，任何人都会用烟雾/闪光/碰炸逼位。
## 看不见玩家时优先甩烟遮断；近距离有视线时优先闪光或碰炸。
func _try_throw_grenade() -> void:
	if _grenade_cooldown > 0.0:
		return
	if _live_target_body() == null:
		return

	var dist := global_position.distance_to(_aim_pos())
	var blind_throw := not can_see_player and _hidden_time >= 2.5
	var throw_kind := ""
	var target := Vector3.ZERO
	if blind_throw:
		if dist < 6.0 or dist > 28.0 or _now() - last_seen_time > MEMORY_SECONDS:
			return
		# 玩家缩在掩体后面看不见时，光甩烟只会让他更安全（他本来就躲着）。
		# 有破片配额就往最后目击点甩一颗——蹲在掩体后也躲不掉；没有就甩闪光，
		# 封住他探头还击的那一下。
		target = last_seen_pos + Vector3(0, 0.4, 0)
		var roll_blind := randf()
		# 爆破手比掷弹兵更爱用破片：概率 0.6 vs 0.3。
		var frag_blind := 0.65 if kind == "sapper" else 0.3
		if (kind == "grenadier" or kind == "sapper") and grenades > 0 and roll_blind < frag_blind:
			throw_kind = "frag"
		elif roll_blind < 0.55:
			throw_kind = "flash"
		else:
			throw_kind = "smoke"
	elif can_see_player and dist >= 6.0 and dist <= 30.0:
		target = _aim_pos() + Vector3(0, 0.4, 0)
		var roll := randf()
		# 看得见目标时也一样：爆破手 0.6、掷弹兵 0.45。
		var frag_seen := 0.6 if kind == "sapper" else 0.45
		if (kind == "grenadier" or kind == "sapper") and grenades > 0 and roll < frag_seen:
			throw_kind = "frag"
		elif dist < 16.0 and roll < 0.75:
			throw_kind = "flash" if roll < 0.6 else "impact"
		elif roll < 0.55:
			throw_kind = "smoke"
		else:
			return
	if throw_kind == "":
		return
	# 破片/碰炸落点避队友：爆炸半径内有人就取消这一颗，不炸自己人。
	# 闪光/烟雾不避（致盲与烟幕对队友影响小，且封烟本来就是掩护队友）。
	if (throw_kind == "frag" or throw_kind == "impact") and squad != null:
		for mate in squad.enemies:
			if mate == self or not is_instance_valid(mate) or mate.is_dead():
				continue
			if (mate as Node3D).global_position.distance_to(target) < 3.0:
				_grenade_cooldown = 2.0
				return
	# 面前就是一堵墙：扔出去只会弹回自己脚边。取消这一颗并进短冷却，
	# 等它挪开再扔——旧版不看投掷路径，贴着墙也会一颗颗往外甩。
	if _throw_path_blocked():
		_grenade_cooldown = 1.5
		return

	if throw_kind == "frag":
		grenades -= 1
		# 爆破手冷却更短：同一场交火里能多甩一颗。
		_grenade_cooldown = 4.5 if kind == "sapper" else 6.0
	else:
		# 烟雾/闪光/碰炸不占破片配额，但冷却更长，避免整队连环糊烟。
		_grenade_cooldown = 9.0
	# 把落点告诉队友：ADVANCE 队员会趁玩家被炸离掩体时冲上去占位。
	if squad != null:
		squad.note_grenade_throw(target, self)

	_launch_grenade(throw_kind, target,
		70.0 if throw_kind == "frag" else (55.0 if throw_kind == "impact" else 0.0))


## 投掷路径检查：出手点正前方 2.4 米内有实墙/整面掩体就算堵住。
## 只看眼睛高度的一条水平射线——半高沙袋/矮墙不会挡（那种情况正好该抛过去），
## 挡住的只有"面朝墙壁往里扔"这一种。
func _throw_path_blocked() -> bool:
	var eye := global_position + Vector3(0, 1.4, 0)
	var flat := _aim_pos() - eye
	flat.y = 0.0
	if flat.length() < 0.5:
		return false
	var query := PhysicsRayQueryParameters3D.create(eye, eye + flat.normalized() * 2.4, 1)
	query.exclude = [get_rid()]
	return not get_world_3d().direct_space_state.intersect_ray(query).is_empty()


## 突入前先甩一颗闪光：掩护手架好枪、主攻手还在门外时，把房间里的玩家先致盲。
## 每 15 秒最多一次，避免同一扇门被反复闪。
func _try_entry_flash(slot: Vector3) -> void:
	if squad == null or _now() - _entry_flash_time < 15.0:
		return
	if _grenade_cooldown > 0.0 or global_position.distance_to(slot) <= 2.0:
		return
	var inside: Vector3 = squad.entry_inside_point()
	if inside == Vector3.ZERO:
		return
	_entry_flash_time = _now()
	_grenade_cooldown = 6.0
	_launch_grenade("flash", inside + Vector3(0, 0.3, 0), 0.0)
	squad.note_grenade_throw(inside, self)


## 统一的投掷出手：按重力弹道解算初速，让手雷真的落在目标点而不是飞过头。
## Grenade gravity_scale=1.0、项目默认重力 9.8；给定水平距离与高度差反解 vx/vy。
## 投掷物不进 enemy 的子节点——敌人会被回收，挂在小队父节点上才不会跟着消失。
const GRENADE_GRAVITY := 9.8
const GRENADE_MAX_VX := 22.0
const GRENADE_MAX_VY := 14.0
func _launch_grenade(grenade_kind: String, target: Vector3, damage: float) -> void:
	var grenade := Grenade.new()
	grenade.from_player = false
	grenade.kind = grenade_kind
	grenade.damage = damage
	# 工程默认线性阻尼 0.1 会让按真空弹道求出的初速严重偏短（30m 实测短 3m）。
	# 仅对 AI 投掷改 REPLACE+0，命中解析解；不改变玩家手雷原有手感。
	grenade.linear_damp_mode = RigidBody3D.DAMP_MODE_REPLACE
	grenade.linear_damp = 0.0
	var parent := squad.get_parent() if squad != null else get_parent()
	parent.add_child(grenade)
	var eye := global_position + Vector3(0, 1.4, 0)
	grenade.global_position = eye
	var delta_vec := target - eye
	var flat := Vector3(delta_vec.x, 0.0, delta_vec.z)
	var d := flat.length()
	# 贴脸（<2m）不甩抛物线，退回旧版直抛，避免解算出诡异的高抛。
	if d < 2.0:
		var dir := delta_vec.normalized()
		dir = (dir + Vector3.UP * 0.35).normalized()
		grenade.linear_velocity = dir * 13.0
		return
	# 飞行时间按距离取 0.7~1.6 秒：近距快砸、远距高抛。
	var t := clampf(d / 18.0, 0.7, 1.6)
	var h := delta_vec.y
	var vx := minf(d / t, GRENADE_MAX_VX)
	var vy := clampf((h + 0.5 * GRENADE_GRAVITY * t * t) / t, -GRENADE_MAX_VY, GRENADE_MAX_VY)
	var horiz_dir := flat.normalized()
	grenade.linear_velocity = horiz_dir * vx + Vector3.UP * vy


## ---- 拟真人形比例（米，body_scale = 1 时）----
## 参考成年男性 1.75 m：头高 0.23（含盔）、肩宽 0.45、胸厚 0.24、
## 上臂 0.30、前臂 0.26、大腿 0.45、小腿 0.43、脚长 0.27。
## 由这组数推出关节高度：踝 0.07、膝 0.50、髋 0.95、肩 1.44、下巴 1.52、盔顶 1.75。
## 骨架 rest 仍是 pelvis 0.95 / spine 1.15 / head 1.56（见 humanoid_rig.gd），
## 部件按关节高度摆，所以动骨架参数不会改外观。
const HM_HIP_Y := 0.95
const HM_THIGH := 0.45
const HM_SHIN := 0.43
const HM_FOOT_LEN := 0.27
const HM_UPPER_ARM := 0.34
const HM_FOREARM := 0.32
## 肩关节（相对 UpperBody；UpperBody 在 1.15，所以肩 ≈ 1.425）。
## x = 0.168：加上三角肌胶囊半径 0.058 后外缘 0.226，肩宽正好 0.45。
const HM_SHOULDER := Vector3(0.168, 0.275, -0.02)
const HM_LEG_X := 0.135
## 端枪姿态：枪托底板压在右肩前下方（三角肌外沿），枪口朝前偏内 5.7°、抬 1.7°。
## pocket 是枪托底板的目标点（UpperBody 局部）：x 落在三角肌上、y 在肩下 7 cm、
## z 取三角肌/胸肌前表面（-0.07）前面 2 cm，靠肩但不埋进胸里。
const AIM_STOCK_POCKET := Vector3(0.180, 0.205, -0.090)
const AIM_GUN_PITCH := 0.030
const AIM_GUN_YAW := 0.100
const SOLDIER_BODY_GLB := "res://assets/characters/soldier_body.glb"
const SOLDIER_ARMS_GLB := "res://assets/characters/soldier_arms.glb"
const BOSS_BODY_GLB := "res://assets/characters/boss_body.glb"
## 生涯第 60 章（shadow_final）终局 Boss 专属：折面颅盔 + 六眼红核 + 獠牙滤罐 + 尖冠肩刺。
const BOSS_BODY_ELITE_GLB := "res://assets/characters/boss_body_elite.glb"
const FP_HAND_GLB := "res://assets/characters/fp_hand.glb"
## 暗影小队（blackfox / shadow_final）专属折面黑甲：红眼缝 + 红胸核 + 三层尖刺肩甲。
## 重装 / 侦察沿用各自的 B / C 头部（重装保留原圆滑护目镜），其余兵种用 A 头折面黑甲。
const SHADOW_BODY_BY_KIND := {
	"heavy": "res://assets/characters/soldier_body_shadow_heavy.glb",
	"juggernaut": "res://assets/characters/soldier_body_shadow_heavy.glb",
	"sniper": "res://assets/characters/soldier_body_shadow_scout.glb",
	"scout": "res://assets/characters/soldier_body_shadow_scout.glb",
	"assassin": "res://assets/characters/soldier_body_shadow_scout.glb",
}
const SHADOW_BODY_DEFAULT := "res://assets/characters/soldier_body_shadow_std.glb"
static var _soldier_body_scene: PackedScene = null
static var _soldier_arms_meshes: Dictionary = {}
static var _soldier_glb_checked := false
## 按路径缓存的蒙皮身体场景：type_def["body_glb"] 指向不同模型时每个路径只 load 一次。
## 加载失败的那次也缓存（值是默认兵体），同一路径不会反复重试。
static var _body_scene_cache: Dictionary = {}
## 身体场景 instance id → 是否具备完整手臂蒙皮（13 骨名称 + SoldierMesh skin）。
## PackedScene 是全局缓存对象，同一路径不必每次实例化检查；旧 GLB 也缓存为 false。
static var _skinned_arm_scene_cache: Dictionary = {}
## Boss 身体（蒙皮）+ 手臂/手甲（IK 驱动，不蒙皮，单独导出）。
static var _boss_body_scene: PackedScene = null
static var _boss_arm_meshes: Dictionary = {}
static var _boss_glove_meshes: Dictionary = {}
## 终局 Boss 的专属资产与手臂 / 手甲（节点名与普通 Boss 相同，分字典缓存，互不覆盖）。
static var _boss_elite_body_scene: PackedScene = null
static var _boss_elite_arm_meshes: Dictionary = {}
static var _boss_elite_glove_meshes: Dictionary = {}
## 敌人戴的是和玩家同款战术手套：直接复用第一人称手套 GLB 的手套零件。
static var _soldier_glove_parts: Dictionary = {}


static func _ensure_soldier_glbs() -> void:
	if _soldier_glb_checked:
		return
	_soldier_glb_checked = true
	if ResourceLoader.exists(SOLDIER_BODY_GLB):
		_soldier_body_scene = load(SOLDIER_BODY_GLB) as PackedScene
	if ResourceLoader.exists(SOLDIER_ARMS_GLB):
		var arms_scene := load(SOLDIER_ARMS_GLB) as PackedScene
		if arms_scene != null:
			var inst := arms_scene.instantiate()
			for child in inst.get_children():
				if child is MeshInstance3D and child.mesh != null:
					_soldier_arms_meshes[child.name] = child.mesh
			inst.queue_free()
	# Boss：身体蒙皮到手/腿骨，手臂和手甲是 IK 驱动的，单独导出。
	if ResourceLoader.exists(BOSS_BODY_GLB):
		_boss_body_scene = load(BOSS_BODY_GLB) as PackedScene
		if _boss_body_scene != null:
			var binst := _boss_body_scene.instantiate()
			for child in binst.get_children():
				if not (child is MeshInstance3D) or child.mesh == null:
					continue
				var node_name := String(child.name)
				if node_name.begins_with("BossGlove"):
					_boss_glove_meshes[node_name] = child.mesh
				elif node_name.begins_with("Boss") and node_name.contains("Arm"):
					_boss_arm_meshes[node_name] = child.mesh
			binst.queue_free()
	# 终局 Boss（生涯第 60 章）：独立 GLB，同样把手臂 / 手甲网格拆成字典。
	if ResourceLoader.exists(BOSS_BODY_ELITE_GLB):
		_boss_elite_body_scene = load(BOSS_BODY_ELITE_GLB) as PackedScene
		if _boss_elite_body_scene != null:
			var einst := _boss_elite_body_scene.instantiate()
			for child in einst.get_children():
				if not (child is MeshInstance3D) or child.mesh == null:
					continue
				var ename := String(child.name)
				if ename.begins_with("BossGlove"):
					_boss_elite_glove_meshes[ename] = child.mesh
				elif ename.begins_with("Boss") and ename.contains("Arm"):
					_boss_elite_arm_meshes[ename] = child.mesh
			einst.queue_free()
	# 敌人手套：复用第一人称手套 GLB 里的手套零件（局部轴约定一致：
	# 手指 -Z、拇指 +X、手心 -Y），否则退回 soldier_arms.glb 里的方块手套。
	if ResourceLoader.exists(FP_HAND_GLB):
		var hand_scene := load(FP_HAND_GLB) as PackedScene
		if hand_scene != null:
			var hinst := hand_scene.instantiate()
			for child in hinst.get_children():
				if child is MeshInstance3D and child.mesh != null:
					var hname := String(child.name)
					if hname == "Glove" or hname.begins_with("Knuckle") \
							or hname.begins_with("Cuff"):
						_soldier_glove_parts[hname] = child.mesh
			hinst.queue_free()


## 蒙皮身体的唯一解析点：type_def["body_glb"] 空串 = 默认兵体（soldier_body.glb），
## 给了路径就按路径缓存加载；路径不存在或加载失败一律回退默认，绝不让整具人消失。
static func _resolve_body_scene(type_def: Dictionary) -> PackedScene:
	var raw: Variant = type_def.get("body_glb", "")
	var path := "" if raw == null else String(raw)
	if path == "":
		return _soldier_body_scene
	if _body_scene_cache.has(path):
		return _body_scene_cache[path] as PackedScene
	var scene: PackedScene = null
	if ResourceLoader.exists(path):
		scene = load(path) as PackedScene
	if scene == null:
		scene = _soldier_body_scene
	_body_scene_cache[path] = scene
	return scene


## 暗影小队（type_def["shadow_visual"]）把普通兵体换成对应的暗影折面黑甲。
## 只替换本工程的三份标准兵体；DLC 用 content.models["character:<kind>"] 指定的自定义模型原样保留。
## 找不到暗影 GLB 时返回空串，调用方继续用原兵体，绝不让人消失。
static func _shadow_body_path(type_def: Dictionary) -> String:
	var raw: Variant = type_def.get("body_glb", "")
	var path := "" if raw == null else String(raw)
	if path != "" and path != SOLDIER_BODY_GLB \
			and path != "res://assets/characters/soldier_body_heavy.glb" \
			and path != "res://assets/characters/soldier_body_scout.glb":
		return ""
	var kind := String(type_def.get("kind", ""))
	var shadow := String(SHADOW_BODY_BY_KIND.get(kind, SHADOW_BODY_DEFAULT))
	return shadow if ResourceLoader.exists(shadow) else ""


## 只有「新 13 骨蒙皮」才启用手臂 IK：必须有 SoldierMesh 的非空 Skin、至少 13 个
## bind，并实际含六根手臂骨。旧 7 骨 GLB 会落到 false，继续静态臂路径，不崩不重臂。
static func _scene_supports_skinned_arms(scene: PackedScene) -> bool:
	if scene == null:
		return false
	var key := scene.get_instance_id()
	if _skinned_arm_scene_cache.has(key):
		return bool(_skinned_arm_scene_cache[key])
	var ok := false
	var inst := scene.instantiate()
	if inst != null:
		var skel: Skeleton3D = inst as Skeleton3D
		if skel == null:
			var skels := inst.find_children("*", "Skeleton3D", true, false)
			if not skels.is_empty():
				skel = skels[0] as Skeleton3D
		var soldier: MeshInstance3D = inst as MeshInstance3D
		if soldier == null:
			soldier = inst.find_child("SoldierMesh", true, false) as MeshInstance3D
		if skel != null and soldier != null and soldier.skin != null \
				and soldier.skin.get_bind_count() >= 13:
			ok = true
			for bone_name in ["upper_arm_l", "forearm_l", "hand_l",
					"upper_arm_r", "forearm_r", "hand_r"]:
				if skel.find_bone(bone_name) < 0:
					ok = false
					break
		inst.free()
	_skinned_arm_scene_cache[key] = ok
	return ok


func _build_humanoid(root: Node3D, type_def: Dictionary) -> void:
	var body_color: Color = type_def["body_color"]
	var gear_color: Color = type_def["gear_color"]
	# 人物材质统一走 CharacterMaterials：三平面织纹、粗糙度噪声、顶点 AO。
	# 这里拿的是「不带顶点色」的一版，给程序化方盒护甲用；
	# GLB 蒙皮件走 _attach_glb_soldier_mesh 里的「带顶点色」那一版。
	var uniform_mat := CharacterMaterials.uniform(body_color)
	var gear_mat := CharacterMaterials.gear(gear_color)
	var skin_mat := CharacterMaterials.skin()
	var boot_mat := CharacterMaterials.boot()
	var boss := bool(type_def.get("boss_gun", false))
	var elite_boss := boss and bool(type_def.get("elite_boss", false))

	var scale_factor: float = float(type_def["body_scale"])
	root.scale = Vector3.ONE * scale_factor

	_ensure_soldier_glbs()
	# 身体来源只在这里解析一次：use_glb_body 判定与挂网格都用同一个结果。
	var body_scene := _resolve_body_scene(type_def)
	if not boss and bool(type_def.get("shadow_visual", false)):
		# 暗影小队 / 暗影·终局：按兵种换成折面黑甲版（B 重装仍保留原圆滑护目镜）。
		var shadow_path := _shadow_body_path(type_def)
		if shadow_path != "":
			body_scene = _resolve_body_scene({"body_glb": shadow_path})
	var use_glb_body := (not boss) and (body_scene != null) \
		and not bool(type_def.get("procedural_body", false))
	# 必须在 _build_rifle 之前判定：拿掉旧静态臂/手套就靠这个标记。
	_skinned_arms = use_glb_body and _scene_supports_skinned_arms(body_scene)
	# Boss 有专门的护甲 GLB：终局 Boss 优先用专属精英 GLB，缺失时逐级回退普通 Boss / 方盒子。
	var use_glb_boss_elite := elite_boss and (_boss_elite_body_scene != null)
	var use_glb_boss := boss and (not use_glb_boss_elite) and (_boss_body_scene != null)
	var use_glb_skin := use_glb_body or use_glb_boss or use_glb_boss_elite

	# 上半身单独成组：lean/peek 只动 body_root，头和枪必须挂在这里面才跟得上。
	var upper := Node3D.new()
	upper.name = "UpperBody"
	upper.position = Vector3(0, 1.15, 0)
	root.add_child(upper)

	head = Node3D.new()
	head.name = "Head"
	# 相对 UpperBody 的 0.41 米，世界坐标约 1.56；头偏转不影响身体朝向。
	head.position = Vector3(0, 0.41, 0)
	upper.add_child(head)

	if use_glb_skin:
		left_leg = _make_leg_rig_nodes(root, -HM_LEG_X, false)
		right_leg = _make_leg_rig_nodes(root, HM_LEG_X, true)
	else:
		_build_procedural_body(root, upper, uniform_mat, gear_mat, skin_mat, boot_mat, boss)

	# 眼位挂在 Head 下：蹲姿压低、侧身、头偏转都会自动跟着走。
	_eye_marker = Marker3D.new()
	_eye_marker.name = "Eye"
	_eye_marker.position = Vector3(0, 0.03, -0.09)
	head.add_child(_eye_marker)

	# 武器长度按兵种变化：冲锋兵短枪，狙击手长枪。Boss 拿专属大口径机枪。
	var weapon_len: float = float(type_def["weapon_length"])
	if bool(type_def.get("boss_gun", false)):
		_build_boss_gun(upper, weapon_len, gear_mat, skin_mat, use_glb_boss_elite)
	else:
		_build_rifle(upper, weapon_len, uniform_mat, gear_mat, skin_mat, body_color)

	# 指挥官加一条红色肩带，远处也能一眼认出来。
	if is_commander:
		_bevel(upper, Vector3(0, 0.215, -0.15), Vector3(0.40, 0.055, 0.035),
			uniform_mat, 0.012, true)

	# 医疗兵：背后一块白底红十字的反光牌，暗处也认得出谁是卫生员。
	if kind == "medic" or bool(type_def.get("medic", false)):
		_build_medic_mark(upper)

	# 派系可选的头巾色块：塔利班等武装在额头缠一条布带。
	if type_def.has("headband_color"):
		var band_color: Color = type_def["headband_color"]
		var band_mat := _cached_material("headband_%s" % str(band_color),
			band_color, 0.0, 0.9)
		_dome(head, Vector3(0, 0.006, 0.006), 0.104, 0.062, band_mat, 12, 1)

	if not use_glb_skin:
		_build_armor_model(root, upper, head, boss)
	# Boss 专属皮：方格黑甲 + 护膝护肘 + 双层胸背 + Altyn 全罩盔 + 双滤罐面具。
	# 用了 GLB 之后这些板件已经在网格里了，只留下电台/天线/弹链这些
	# 「装备强化件」和面具滤罐（自检要数滤罐圆柱）。
	if boss:
		_build_boss_armor(root, upper, head, use_glb_boss or use_glb_boss_elite, use_glb_boss_elite)
	# 终局 Boss 的装备全部烘进专属 GLB，不再叠普通兵种小件（背带/滤罐/护目镜柱）。
	# 暗影小队的头脸装甲已在 GLB 里（露肤半脸 + 呼吸器），不再叠程序化面罩/滤罐。
	if not use_glb_boss_elite and not bool(type_def.get("shadow_visual", false)):
		_build_kind_gear(upper)
	_build_rig(root, upper, _skinned_arms)
	if use_glb_body:
		_attach_glb_soldier_mesh(body_color, gear_color, body_scene)
	elif use_glb_boss_elite:
		_attach_glb_boss_mesh(true)
	elif use_glb_boss:
		_attach_glb_boss_mesh(false)


## 医疗兵标记：背上一块白牌 + 两根红色发光条拼成的十字。
## 直接挂在 UpperBody 下，蹲姿/侧身会自动跟随；两个方盒 + 一块倒角板，开销可忽略。
func _build_medic_mark(upper: Node3D) -> void:
	var plate_mat := _cached_material("medic_plate", Color(0.90, 0.91, 0.88), 0.0, 0.7)
	var cross_mat := StandardMaterial3D.new()
	cross_mat.albedo_color = Color(0.72, 0.09, 0.10)
	cross_mat.roughness = 0.5
	# 自发光：室内/夜战也能看见那块红，医疗兵不会藏进阴影里。
	cross_mat.emission_enabled = true
	cross_mat.emission = Color(0.62, 0.06, 0.07)
	cross_mat.emission_energy_multiplier = 1.4
	# 背牌贴在背心外面：脸朝 -Z，所以背面是 +Z，1.5 厘米厚刚好压出层次。
	_bevel(upper, Vector3(0, 0.10, 0.155), Vector3(0.20, 0.20, 0.012), plate_mat, 0.006, true)
	# 红十字：竖条 + 横条，压在背牌上。
	_part(upper, Vector3(0, 0.10, 0.163), Vector3(0.045, 0.145, 0.008), cross_mat)
	_part(upper, Vector3(0, 0.10, 0.163), Vector3(0.135, 0.048, 0.008), cross_mat)


## 扩展兵种的外观小件。都挂在 UpperBody 下（头件挂 head），蹲姿/侧身自动跟随。
## 霰弹兵：胸口一排红色霰弹壳；侦察兵：轻装窄织带 + 左臂识别布；爆破手：背包上两块炸药；
## 刺客：半张脸的面罩；重装突击兵：外挂加厚胸板 + 两块肩甲。
func _build_kind_gear(upper: Node3D) -> void:
	match kind:
		"shotgunner":
			var strap := _cached_material("kg_shot_strap", Color(0.16, 0.14, 0.11), 0.0, 0.9)
			var shell := _cached_material("kg_shot_shell", Color(0.62, 0.16, 0.13), 0.1, 0.55)
			_part(upper, Vector3(0, 0.062, -0.198), Vector3(0.32, 0.052, 0.016), strap, true)
			for i in 6:
				var t := float(i) - 2.5
				_part(upper, Vector3(t * 0.05, 0.062, -0.209),
					Vector3(0.022, 0.044, 0.012), shell, true)
		"scout":
			# 轻装：没有背包，只有一条窄织带和左臂识别布。
			var webbing := _cached_material("kg_scout_web", Color(0.20, 0.21, 0.16), 0.0, 0.92)
			var patch := _cached_material("kg_scout_patch", Color(0.46, 0.40, 0.22), 0.0, 0.85)
			_part_rot(upper, Vector3(0, 0.10, -0.192), Vector3(0.028, 0.30, 0.012),
				webbing, Vector3(0.0, 0.0, 0.55), true)
			_part_rot(upper, Vector3(-0.196, 0.185, -0.020), Vector3(0.014, 0.046, 0.048),
				patch, Vector3(0.0, 0.0, 0.12), true)
		"sapper":
			var charge := _cached_material("kg_sap_charge", Color(0.30, 0.26, 0.13), 0.0, 0.8)
			var wire := _cached_material("kg_sap_wire", Color(0.55, 0.12, 0.10), 0.1, 0.6)
			for side: float in [-1.0, 1.0]:
				_part(upper, Vector3(side * 0.065, 0.095, 0.172),
					Vector3(0.078, 0.105, 0.045), charge, true)
			_part_rot(upper, Vector3(0.0, 0.175, 0.166), Vector3(0.008, 0.075, 0.008),
				wire, Vector3(0.25, 0.0, 0.18), true)
		"assassin":
			if head != null:
				var mask := _cached_material("kg_asm_mask", Color(0.045, 0.045, 0.05), 0.15, 0.75)
				_bevel(head, Vector3(0, -0.074, -0.098), Vector3(0.150, 0.072, 0.046),
					mask, 0.012, true)
		"juggernaut":
			var plate := _cached_material("kg_jug_plate", Color(0.21, 0.22, 0.24), 0.55, 0.42)
			_bevel(upper, Vector3(0, 0.078, -0.172), Vector3(0.40, 0.255, 0.048),
				plate, 0.03, true)
			for side: float in [-1.0, 1.0]:
				_dome(upper, Vector3(side * 0.205, 0.215, -0.020), 0.086, 0.078,
					plate, 10, 2, Vector3.ZERO, true)


## 仅建腿部空骨节点（使用 GLB 蒙皮网格时不需要程序化几何，但骨架/布娃娃/联机死亡仍需节点）。
func _make_leg_rig_nodes(root: Node3D, x: float, is_right: bool) -> Node3D:
	var pivot := Node3D.new()
	pivot.position = Vector3(x, HM_HIP_Y, 0)
	root.add_child(pivot)
	var shin := Node3D.new()
	shin.position = Vector3(0, -HM_THIGH, 0)
	pivot.add_child(shin)
	var ankle := Node3D.new()
	ankle.position = Vector3(0, -HM_SHIN, 0)
	shin.add_child(ankle)
	if is_right:
		shin.name = "ShinR"
		right_shin = shin
		right_foot = ankle
	else:
		shin.name = "ShinL"
		left_shin = shin
		left_foot = ankle
	return pivot


## 将 Blender 导出的蒙皮人形 GLB 挂到 HumanoidRig.skeleton，并按材质槽位覆写阵营配色。
## 材质走 CharacterMaterials 的「带顶点色」版本：Blender 里烘的顶点 AO
## 乘在 albedo 上，装备夹缝、腋下、护具与身体的接触处会自然变暗。
func _attach_glb_soldier_mesh(body_color: Color, gear_color: Color,
		body_scene: PackedScene = null) -> void:
	# 调用方已按 type_def["body_glb"] 解析好场景；没传就用默认兵体。
	var scene := body_scene if body_scene != null else _soldier_body_scene
	if rig == null or rig.skeleton == null or scene == null:
		return
	var uniform_mat := CharacterMaterials.uniform(body_color, true)
	var gear_mat := CharacterMaterials.gear(gear_color, true)
	var skin_mat := CharacterMaterials.skin(true)
	var boot_mat := CharacterMaterials.boot(true)
	var inst := scene.instantiate()
	var soldier_mesh := inst.find_child("SoldierMesh", true, false) as MeshInstance3D
	if soldier_mesh == null:
		soldier_mesh = inst.find_child("BossMesh", true, false) as MeshInstance3D
	if soldier_mesh == null:
		# 换用的 GLB（真人模型）不一定叫 SoldierMesh：取第一个网格兜底。
		# soldier_body.glb 里 SoldierMesh 一定存在，走不到这一支，老外观不受影响。
		for child in inst.find_children("*", "MeshInstance3D", true, false):
			soldier_mesh = child as MeshInstance3D
			break
	if soldier_mesh == null or soldier_mesh.mesh == null:
		inst.queue_free()
		return
	soldier_mesh.owner = null
	soldier_mesh.reparent(rig.skeleton, false)
	soldier_mesh.transform = Transform3D.IDENTITY
	soldier_mesh.skeleton = NodePath("..")
	soldier_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	var goggle_mat := CharacterMaterials.goggle()
	var metal_mat := CharacterMaterials.metal()
	var mesh := soldier_mesh.mesh
	for s_idx in mesh.get_surface_count():
		var src_mat := mesh.surface_get_material(s_idx)
		var mname := src_mat.resource_name if src_mat != null else ""
		if mname.begins_with("MatUniform"):
			soldier_mesh.set_surface_override_material(s_idx, uniform_mat)
		elif mname.begins_with("MatGear"):
			soldier_mesh.set_surface_override_material(s_idx, gear_mat)
		elif mname.begins_with("MatSkin"):
			soldier_mesh.set_surface_override_material(s_idx, skin_mat)
		elif mname.begins_with("MatBoot"):
			soldier_mesh.set_surface_override_material(s_idx, boot_mat)
		elif mname.begins_with("MatGoggle"):
			soldier_mesh.set_surface_override_material(s_idx, goggle_mat)
		elif mname.begins_with("MatMetal"):
			soldier_mesh.set_surface_override_material(s_idx, metal_mat)
		elif mname.begins_with("MatShadowSkin"):
			soldier_mesh.set_surface_override_material(s_idx, CharacterMaterials.shadow_skin(true))
		elif mname.begins_with("MatShadowEye"):
			soldier_mesh.set_surface_override_material(s_idx, CharacterMaterials.shadow_eye())
		elif mname.begins_with("MatShadowIris"):
			soldier_mesh.set_surface_override_material(s_idx, CharacterMaterials.shadow_iris())
		elif mname.begins_with("MatShadowPupil"):
			soldier_mesh.set_surface_override_material(s_idx, CharacterMaterials.shadow_pupil())
		elif mname.begins_with("MatShadowBrow"):
			soldier_mesh.set_surface_override_material(s_idx, CharacterMaterials.shadow_brow())
		elif mname.begins_with("MatShadowScar"):
			soldier_mesh.set_surface_override_material(s_idx, CharacterMaterials.shadow_scar())
		elif mname.begins_with("MatAccent"):
			soldier_mesh.set_surface_override_material(s_idx, CharacterMaterials.shadow_accent())
	inst.queue_free()


## Boss 网格（身体、手臂、手甲）统一的材质槽覆写：
## MatBossCloth 走带顶点 AO 的布料，MatBossAccent / MatAccent 走暗场可见的熔红发光体。
## 每张网格有各自的一套表面，所以每次拿到新的 MeshInstance3D 都要调一次。
func _override_boss_surfaces(mi: MeshInstance3D) -> void:
	if mi == null or mi.mesh == null:
		return
	var cloth_mat := CharacterMaterials.boss_cloth(true)
	var plate_mat := CharacterMaterials.boss_plate()
	var panel_mat := CharacterMaterials.boss_panel()
	var metal_mat := CharacterMaterials.metal()
	var mask_mat := CharacterMaterials.boss_mask()
	var accent_mat := CharacterMaterials.boss_accent()
	var glove_mat := CharacterMaterials.glove(0.0, true)
	var skin_mat := CharacterMaterials.boss_skin(true)
	var socket_mat := CharacterMaterials.boss_socket()
	var eye_mat := CharacterMaterials.boss_eye()
	var iris_mat := CharacterMaterials.boss_iris()
	var scar_mat := CharacterMaterials.boss_scar()
	var gum_mat := CharacterMaterials.boss_gum()
	var teeth_mat := CharacterMaterials.boss_teeth()
	var mesh := mi.mesh
	for s_idx in mesh.get_surface_count():
		var src_mat := mesh.surface_get_material(s_idx)
		var mname := src_mat.resource_name if src_mat != null else ""
		if mname.begins_with("MatBossCloth"):
			mi.set_surface_override_material(s_idx, cloth_mat)
		elif mname.begins_with("MatBossPanel"):
			mi.set_surface_override_material(s_idx, panel_mat)
		elif mname.begins_with("MatBossPlate"):
			mi.set_surface_override_material(s_idx, plate_mat)
		elif mname.begins_with("MatBossMetal"):
			mi.set_surface_override_material(s_idx, metal_mat)
		elif mname.begins_with("MatBossMask"):
			mi.set_surface_override_material(s_idx, mask_mat)
		elif mname.begins_with("MatBossGlove"):
			mi.set_surface_override_material(s_idx, glove_mat)
		elif mname.begins_with("MatBossAccent") or mname.begins_with("MatAccent"):
			mi.set_surface_override_material(s_idx, accent_mat)
		elif mname.begins_with("MatBossSkin"):
			mi.set_surface_override_material(s_idx, skin_mat)
		elif mname.begins_with("MatBossSocket"):
			mi.set_surface_override_material(s_idx, socket_mat)
		elif mname.begins_with("MatBossEye"):
			mi.set_surface_override_material(s_idx, eye_mat)
		elif mname.begins_with("MatBossIris"):
			mi.set_surface_override_material(s_idx, iris_mat)
		elif mname.begins_with("MatBossScar"):
			mi.set_surface_override_material(s_idx, scar_mat)
		elif mname.begins_with("MatBossGum"):
			mi.set_surface_override_material(s_idx, gum_mat)
		elif mname.begins_with("MatBossTeeth"):
			mi.set_surface_override_material(s_idx, teeth_mat)


## 把 Boss 的蒙皮 GLB 挂到骨架上，并按材质槽位覆写。
## Boss 的方格黑甲 / 全罩盔 / 护膝护胫都已经烘进网格，这里只管材质。
## elite=true 用生涯第 60 章的终局专属 GLB（缺失时调用方已回退普通 Boss 分支）。
func _attach_glb_boss_mesh(elite: bool = false) -> void:
	var scene: PackedScene = _boss_elite_body_scene if elite else _boss_body_scene
	if rig == null or rig.skeleton == null or scene == null:
		return
	var inst := scene.instantiate()
	var boss_mesh := inst.find_child("BossMesh", true, false) as MeshInstance3D
	if boss_mesh == null or boss_mesh.mesh == null:
		inst.queue_free()
		return
	boss_mesh.owner = null
	boss_mesh.reparent(rig.skeleton, false)
	boss_mesh.transform = Transform3D.IDENTITY
	boss_mesh.skeleton = NodePath("..")
	boss_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	_override_boss_surfaces(boss_mesh)
	inst.queue_free()


## Boss 或无 GLB 资源时的程序化保底人体建模。
func _build_procedural_body(root: Node3D, upper: Node3D, uniform_mat: Material,
		gear_mat: Material, skin_mat: Material, boot_mat: Material, boss: bool) -> void:
	_bevel(root, Vector3(0, 0.93, 0), Vector3(0.305, 0.20, 0.215), uniform_mat, 0.05)
	_bevel(root, Vector3(0, 1.02, 0), Vector3(0.325, 0.062, 0.238), gear_mat, 0.015)
	_part(root, Vector3(0, 1.02, -0.122), Vector3(0.062, 0.05, 0.016), gear_mat, true)
	_bevel(root, Vector3(0, 0.985, 0.148), Vector3(0.21, 0.105, 0.072), gear_mat, 0.02, true)
	for side: float in [-1.0, 1.0]:
		_bevel(root, Vector3(side * 0.170, 0.965, 0.0), Vector3(0.05, 0.115, 0.125),
			gear_mat, 0.015, true)
	_bevel(upper, Vector3(0, 0.135, 0.0), Vector3(0.335, 0.26, 0.232), uniform_mat, 0.07)
	_bevel(upper, Vector3(0, -0.075, 0.0), Vector3(0.285, 0.20, 0.205), uniform_mat, 0.06)
	# 颈部一圈战术围脖：旧版这里是皮肤色的脖子，用户要求所有角色一律遮脸。
	_taper(upper, Vector3(0, 0.30, 0.004), 0.050, 0.060, 0.115, gear_mat, 10)
	if not boss:
		_bevel(upper, Vector3(0, 0.085, -0.118), Vector3(0.30, 0.30, 0.055), gear_mat, 0.02)
		_bevel(upper, Vector3(0, 0.085, 0.118), Vector3(0.30, 0.33, 0.055), gear_mat, 0.02)
		for side: float in [-1.0, 1.0]:
			_part(upper, Vector3(side * 0.158, -0.03, 0.0), Vector3(0.022, 0.075, 0.21),
				gear_mat, true)
			_bevel(upper, Vector3(side * 0.105, 0.262, 0.0), Vector3(0.058, 0.036, 0.255),
				gear_mat, 0.012, true)
		for i in 3:
			_bevel(upper, Vector3((float(i) - 1.0) * 0.088, -0.088, -0.150),
				Vector3(0.078, 0.125, 0.042), gear_mat, 0.012, true)
		_bevel(upper, Vector3(0, 0.075, 0.168), Vector3(0.22, 0.24, 0.062), gear_mat, 0.025, true)
		_bevel(upper, Vector3(0.115, 0.185, -0.155), Vector3(0.05, 0.10, 0.035),
			gear_mat, 0.01, true)
		_part(upper, Vector3(0.128, 0.30, -0.155), Vector3(0.008, 0.14, 0.008),
			gear_mat, true)
	if boss:
		_part(head, Vector3(0, 0.0, 0.01), Vector3(0.20, 0.16, 0.19), gear_mat, true)
	else:
		# 头是头套（作战服布料）而不是皮肤：露出皮肤的旧版已按用户要求全部遮脸。
		_sphere(head, Vector3(0, 0.055, 0.005), 0.098, 0.196, uniform_mat, 14, 7)
		_dome(head, Vector3(0, 0.015, 0.008), 0.128, 0.175, gear_mat, 16, 4)
		_bevel(head, Vector3(0, 0.0, 0.058), Vector3(0.175, 0.085, 0.068), gear_mat, 0.025, true)
		_bevel(head, Vector3(0, 0.064, -0.104), Vector3(0.145, 0.022, 0.032), gear_mat, 0.008, true)
		_bevel(head, Vector3(0, 0.032, -0.090), Vector3(0.148, 0.044, 0.024), gear_mat, 0.008, true)
		_part(head, Vector3(0, 0.032, -0.100), Vector3(0.126, 0.030, 0.008),
			_cached_material("goggle_lens", Color(0.03, 0.035, 0.04), 0.6, 0.15), true)
		_bevel(head, Vector3(0, -0.022, -0.064), Vector3(0.108, 0.068, 0.078), gear_mat, 0.02, true)
		_part(head, Vector3(0, 0.002, -0.094), Vector3(0.024, 0.036, 0.022), gear_mat, true)
		for side: float in [-1.0, 1.0]:
			# 两侧是耳罩，不再是皮肤色的耳朵。
			_part(head, Vector3(side * 0.097, 0.018, 0.0), Vector3(0.016, 0.05, 0.03),
				gear_mat, true)
	left_leg = _make_leg(root, -HM_LEG_X, uniform_mat, boot_mat)
	right_leg = _make_leg(root, HM_LEG_X, uniform_mat, boot_mat)


## 上骨：躯干挂胸椎、头挂头骨、双腿挂大腿骨、小腿挂膝、靴子挂踝，护甲板这些没上骨的散件跟胸椎走。
## 挂完后部件仍在原世界位置，否则模型会在第一次生成时就“跳一下”。
func _build_rig(root: Node3D, upper: Node3D, with_arms: bool = false) -> void:
	rig = HumanoidRigScript.new()
	if rig.build(root, with_arms) == null:
		rig = null
		return
	rig.attach("spine", upper)
	if head != null:
		rig.attach("head", head)
	if left_leg != null:
		rig.attach("thigh_l", left_leg)
	if right_leg != null:
		rig.attach("thigh_r", right_leg)
	if left_shin != null:
		rig.attach("shin_l", left_shin)
	if right_shin != null:
		rig.attach("shin_r", right_shin)
	# 脚掌单独登记：屈膝时它要反向补偿，鞋底才不会翘起来或扎进地面。
	if left_foot != null:
		rig.attach_foot("shin_l", left_foot)
	if right_foot != null:
		rig.attach_foot("shin_r", right_foot)
	rig.attach_loose_meshes("spine", root)
	# 动画层跟骨架一起建：每帧由它算躯干/头/腿的姿态，再写进 rig。
	motion = HumanoidMotionScript.new()
	if with_arms:
		# 枪已经是 UpperBody 的儿子：从现在起双腕只读枪上 Marker，不维护第二套臂目标。
		rig.bind_weapon_holder(upper)

	# 暗影小队特殊标记：全黑颈带 + 胸口黑色识别片，远处也能认出这支精锐。
	# 颈带挂在 UpperBody（脖子）而不是 Head：转头时围巾不会跟着脸甩。
	if faction_id == "blackfox":
		var mark_mat := StandardMaterial3D.new()
		mark_mat.albedo_color = Color(0.015, 0.015, 0.018)
		mark_mat.metallic = 0.35
		mark_mat.roughness = 0.35
		# 旧版的护目带横在眼部，新三套头部的护目镜/全面罩已经占满面部，贴上去只会插进镜片。
		_taper(upper, Vector3(0, 0.283, 0.004), 0.086, 0.096, 0.046, mark_mat, 16, true)
		_part(upper, Vector3(0, 0.02, -0.156), Vector3(0.18, 0.10, 0.014), mark_mat, true)
		_part(upper, Vector3(0, 0.235, -0.142), Vector3(0.40, 0.045, 0.02), mark_mat, true)
	else:
		# 另外三个派系各加两三件小件：剪影上有区别，但不变装备体系。
		_build_faction_look(upper)


## 派系外观差异：铁锈帮破布围巾 + 斜挎弹带；亡命佣兵领巾 + 挂脖护目镜 + 臂章；
## 曜石保安双圈围巾 + 臂章弹袋。都挂在 UpperBody/Head 下，蹲姿侧身自动跟随。
##
## 2026-12-21 重做：三套兵体（普通 A / 重装 B / 侦察 C）的护目镜与面罩已经占满面部，
## 旧版按旧头部尺寸做的头饰（缠盔头巾、软帽前檐、整顶盔罩）会直接插进新面罩里，
## 所以统一挪到脖子与胸前。颈部坐标用 UpperBody 局部系（UpperBody 在世界 1.15，
## 头骨在 1.56）：脖子中心 y≈0.283，半径 0.09 上下；新面罩最低只到头骨 −0.098，
## 也就是 UpperBody 的 0.312，围巾顶面（0.283+0.027=0.310）刚好在它下面。
func _build_faction_look(upper: Node3D) -> void:
	if head == null:
		return
	var cloth := Color(0.28, 0.21, 0.13)
	if faction_id == "irregular":
		cloth = Color(0.25, 0.27, 0.22)
	elif faction_id == "taliban":
		cloth = Color(0.42, 0.38, 0.30)
	var cloth_mat := _cached_material("fl_%s" % cloth.to_html(), cloth, 0.0, 0.92)
	var dark_mat := _cached_material("fl_dark", Color(0.09, 0.09, 0.085), 0.0, 0.85)
	var brass_mat := _cached_material("fl_brass", Color(0.52, 0.42, 0.22), 0.7, 0.4)
	match faction_id:
		"bandit":
			# 破布围巾：缠在脖子上，胸前垂一块，背后打结留两截布尾。
			_taper(upper, Vector3(0, 0.283, 0.004), 0.088, 0.100, 0.054, cloth_mat, 16, true)
			_bevel(upper, Vector3(0, 0.258, -0.088), Vector3(0.132, 0.072, 0.036),
				cloth_mat, 0.012, true)
			_part(upper, Vector3(0, 0.288, 0.098), Vector3(0.052, 0.042, 0.034), cloth_mat, true)
			_part_rot(upper, Vector3(0.026, 0.236, 0.106), Vector3(0.026, 0.086, 0.011),
				cloth_mat, Vector3(0.26, 0.0, 0.12), true)
			_part_rot(upper, Vector3(-0.024, 0.224, 0.102), Vector3(0.022, 0.070, 0.010),
				cloth_mat, Vector3(0.40, 0.0, -0.14), true)
			# 斜挎弹带：从左肩到右腰，带面压几颗黄铜弹壳。
			_part_rot(upper, Vector3(0, 0.075, -0.196), Vector3(0.052, 0.32, 0.020),
				cloth_mat, Vector3(0.0, 0.0, 0.60), true)
			for i in 5:
				var t := float(i) / 4.0 - 0.5
				_part_rot(upper, Vector3(t * 0.21, 0.075 - t * 0.19, -0.208),
					Vector3(0.015, 0.030, 0.010), brass_mat, Vector3(0.0, 0.0, 0.60), true)
		"irregular":
			# 领巾一圈，护目镜从盔顶挪到脖子上挂着（推上去的备用镜）。
			_taper(upper, Vector3(0, 0.283, 0.004), 0.084, 0.092, 0.040, cloth_mat, 16, true)
			_part(upper, Vector3(0, 0.262, -0.100), Vector3(0.176, 0.046, 0.030),
				dark_mat, true)
			var lens_mat := _cached_material("fl_lens", Color(0.20, 0.30, 0.34), 0.35, 0.18)
			_part(upper, Vector3(0, 0.262, -0.117), Vector3(0.150, 0.030, 0.006),
				lens_mat, true)
			# 右臂臂章：一小块橙棕色识别布。
			var patch := _cached_material("fl_patch_merc", Color(0.52, 0.34, 0.15), 0.0, 0.85)
			_part_rot(upper, Vector3(0.200, 0.200, -0.020), Vector3(0.016, 0.044, 0.050),
				patch, Vector3(0.0, 0.0, -0.12), true)
		"taliban":
			# 头巾从「整顶盔罩 + 蒙面」改成脖子里外两圈围巾 + 胸前垂布：
			# 旧版那个罩子会把新的护目镜/全面罩整个吞掉。
			var wrap_mat := _cached_material("fl_wrap", Color(0.24, 0.23, 0.20), 0.0, 0.94)
			_taper(upper, Vector3(0, 0.283, 0.004), 0.092, 0.106, 0.058, wrap_mat, 16, true)
			_taper(upper, Vector3(0, 0.296, 0.004), 0.080, 0.088, 0.030, cloth_mat, 16, true)
			_bevel(upper, Vector3(0, 0.250, -0.092), Vector3(0.150, 0.086, 0.034),
				wrap_mat, 0.014, true)
			var band := _cached_material("fl_band_guard", Color(0.58, 0.13, 0.12), 0.0, 0.8)
			_part_rot(upper, Vector3(-0.200, 0.200, -0.018), Vector3(0.016, 0.042, 0.046),
				band, Vector3(0.0, 0.0, 0.12), true)
			for i in 3:
				_part(upper, Vector3((float(i) - 1.0) * 0.072, 0.015, -0.196),
					Vector3(0.050, 0.074, 0.030), dark_mat, true)


## 夜间给头部加一副双筒夜视仪：两个圆筒 + 一个横向支架/电池盒。
## 只影响外观，不改变视野或 AI 感知。
func add_night_vision() -> void:
	_night_vision = true
	if head == null or _nvg_root != null:
		return
	_nvg_root = Node3D.new()
	_nvg_root.name = "NVG"
	head.add_child(_nvg_root)
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.05, 0.055, 0.06)
	body_mat.roughness = 0.5
	# 长方形支架：装在头盔前上方（翻起状态），不压在新护目镜/全面罩上。
	# 新三套头部面罩最高到头骨 +0.144，所以镜筒整体抬到 +0.172 以上。
	_part(_nvg_root, Vector3(0, 0.176, -0.072), Vector3(0.22, 0.045, 0.060), body_mat)
	_part(_nvg_root, Vector3(0, 0.170, -0.120), Vector3(0.17, 0.036, 0.070), body_mat)
	var tube := CylinderMesh.new()
	tube.top_radius = 0.028
	tube.bottom_radius = 0.036
	tube.height = 0.13
	tube.radial_segments = 10
	tube.rings = 1
	var lens := CylinderMesh.new()
	lens.top_radius = 0.026
	lens.bottom_radius = 0.026
	lens.height = 0.012
	lens.radial_segments = 10
	lens.rings = 1
	var lens_mat := StandardMaterial3D.new()
	lens_mat.albedo_color = Color(0.15, 0.85, 0.30)
	lens_mat.emission_enabled = true
	lens_mat.emission = Color(0.18, 0.95, 0.32)
	lens_mat.emission_energy_multiplier = 2.0
	for side: float in [-1.0, 1.0]:
		var mesh := MeshInstance3D.new()
		mesh.mesh = tube
		mesh.material_override = body_mat
		mesh.position = Vector3(side * 0.068, 0.172, -0.165)
		mesh.rotation.x = PI * 0.5
		_nvg_root.add_child(mesh)
		var glass := MeshInstance3D.new()
		glass.mesh = lens
		glass.material_override = lens_mat
		glass.position = Vector3(side * 0.068, 0.172, -0.233)
		glass.rotation.x = PI * 0.5
		_nvg_root.add_child(glass)


## 给敌人挂热成像：一个圆柱镜筒 + 侧面电池盒，镜筒前端有很暗的红光。
## 红光只是让玩家能辨认"这个人带了 T"，不当作照明。
func add_thermal_device() -> void:
	if _thermal_ai and _thermal_root != null:
		return
	_thermal_ai = true
	if head == null or _thermal_root != null:
		return
	_thermal_root = Node3D.new()
	_thermal_root.name = "Thermal"
	head.add_child(_thermal_root)
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.04, 0.04, 0.045)
	body_mat.roughness = 0.45
	# 侧面电池盒（长方体）：挂在头盔侧导轨上方，避开耳罩与全面罩。
	_part(_thermal_root, Vector3(0.118, 0.150, -0.01), Vector3(0.05, 0.045, 0.09), body_mat)
	# 前方镜筒（圆柱体）
	var tube := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.032
	cyl.bottom_radius = 0.036
	cyl.height = 0.13
	cyl.radial_segments = 10
	cyl.rings = 1
	tube.mesh = cyl
	tube.material_override = body_mat
	tube.position = Vector3(0.0, 0.178, -0.150)
	tube.rotation.x = PI * 0.5
	_thermal_root.add_child(tube)
	# 镜片：暗红光，不刺眼；再补一盏很弱的红色小灯，夜里能看出轮廓。
	var lens := MeshInstance3D.new()
	var lens_mesh := CylinderMesh.new()
	lens_mesh.top_radius = 0.03
	lens_mesh.bottom_radius = 0.03
	lens_mesh.height = 0.012
	lens_mesh.radial_segments = 10
	lens.mesh = lens_mesh
	var lens_mat := StandardMaterial3D.new()
	lens_mat.albedo_color = Color(0.4, 0.02, 0.02)
	lens_mat.emission_enabled = true
	lens_mat.emission = Color(0.55, 0.04, 0.03)
	lens_mat.emission_energy_multiplier = 0.6
	lens.material_override = lens_mat
	lens.position = Vector3(0.0, 0.178, -0.220)
	lens.rotation.x = PI * 0.5
	_thermal_root.add_child(lens)
	var glow := OmniLight3D.new()
	glow.light_color = Color(0.9, 0.08, 0.06)
	glow.light_energy = 0.22
	glow.omni_range = 1.6
	# 跟着镜筒一起抬到头盔前上方（镜筒中心 y=0.178、镜片在 z=-0.220）。
	glow.position = Vector3(0.0, 0.178, -0.245)
	_thermal_root.add_child(glow)


func clear_night_vision() -> void:
	_night_vision = false
	if _nvg_root != null and is_instance_valid(_nvg_root):
		_nvg_root.queue_free()
	_nvg_root = null


## 供联机替身复用敌人外形：在外部节点上构建一套人形视觉，不把 EnemyAgent 放进场景树。
## 返回各部件引用（头/腿/枪/枪口/基准枪长），替身据此做死亡隐藏与枪械缩放。
func build_proxy_visual(root: Node3D, type_def: Dictionary) -> Dictionary:
	# 替身不走 configure()，这里补上建模要用到的兵种与派系配色，
	# 否则联机替身/预览图会一律使用默认颜色。
	if type_def.has("kind"):
		kind = str(type_def["kind"])
	_body_color = type_def.get("body_color", _body_color)
	_gear_color = type_def.get("gear_color", _gear_color)
	_build_humanoid(root, type_def)
	return {
		"head": head,
		"left_leg": left_leg,
		"right_leg": right_leg,
		"rig": rig,
		"gun": root.find_child("Gun", true, false),
		"muzzle": _muzzle_marker,
		"weapon_length": float(type_def.get("weapon_length", 0.55)),
	}


## 世界模型步枪：直接用第一人称那套程序化几何，瞄具也跟着 def 变化。
## 枪和双手都挂在 UpperBody 下，lean/peek 时整体跟随；枪口/握点都用模型里的 Marker。
func _build_rifle(upper: Node3D, length: float, uniform_mat: Material,
		_gear_mat: Material, skin_mat: Material, body_color: Color) -> void:
	var weapon_id := WorldWeaponScript.weapon_id_for_kind(kind)
	var gun := WorldWeaponScript.build(weapon_id, "", length)
	# 枪位：把「枪托底板」压到右肩前下方，枪口朝前。
	# 底板位置从模型几何自己量（_gun_stock_plate），不再按 length 猜系数——
	# 换枪 / 换镜 / 改长度后枪托还压在肩上，弹匣和枪托也不会插进胸腹。
	var stock_local: Vector3 = _gun_stock_plate(gun)
	var gun_basis := Basis(Vector3.UP, AIM_GUN_YAW) * Basis(Vector3.RIGHT, AIM_GUN_PITCH)
	gun.transform = Transform3D(gun_basis, AIM_STOCK_POCKET - gun_basis * stock_local)
	upper.add_child(gun)

	_muzzle_marker = gun.find_child("Muzzle", true, false) as Marker3D
	if _muzzle_marker == null:
		_muzzle_marker = Marker3D.new()
		_muzzle_marker.name = "MuzzleFallback"
		_muzzle_marker.position = Vector3(0, 0.012, -length * 0.60)
		gun.add_child(_muzzle_marker)

	# 完整 13 骨蒙皮：枪留在 UpperBody 下做唯一权威，六根手臂骨由 HumanoidRig IK
	# 每帧按 GripRear/GripFront 求解。这里必须停下，不能再建一套静态上臂/前臂/
	# 关节球/手套——那会和新蒙皮手臂重复、互相穿插（旧资产仍走下面原路径）。
	if _skinned_arms:
		return

	# 手的位置取模型上的真实握点，换枪/换镜后不会脱把。
	# 直接复用第一人称的 grip_pose：它自带掌根偏移与左右手的包裹角，
	# 敌人手上不再是"握点=手腕"的悬空方块。
	var rear := gun.find_child("GripRear", true, false) as Marker3D
	var front := gun.find_child("GripFront", true, false) as Marker3D
	var rear_t: Transform3D = gun.transform * (
		rear.transform if rear != null
		else Transform3D(Basis(), Vector3(0, -0.10, length * 0.10)))
	var front_t: Transform3D = gun.transform * (
		front.transform if front != null
		else Transform3D(Basis(), Vector3(0, -0.055, -length * 0.18)))
	var right_shoulder := HM_SHOULDER
	var left_shoulder := Vector3(-HM_SHOULDER.x, HM_SHOULDER.y, HM_SHOULDER.z)
	# 两骨 IK 的硬极限：手离肩一旦接近臂长，肘部塌成直线，整条胳膊退化成
	# 一根粗管子。右手握后握把本来就够得到；左肩到护木握点比臂长还远（长枪更明显），
	# 所以左手沿枪轴往机匣方向滑到左肩刚好够得到——手始终贴在枪上，
	# 不再用 _reach_point 把腕子从枪上拽下来（拽下来手就不在握把上了）。
	var reach := (HM_UPPER_ARM + HM_FOREARM) * 0.88
	var right_hand_t: Transform3D = FpHandsScript.grip_pose(rear_t, true, "rifle")
	var left_hand_t: Transform3D = _support_hand_pose(gun, front_t, left_shoulder, reach)
	if right_hand_t.origin.distance_to(right_shoulder) > reach:
		right_hand_t = Transform3D(right_hand_t.basis,
			_reach_point(right_shoulder, right_hand_t.origin, reach))
	var grip_hand: Vector3 = right_hand_t.origin
	var guard_hand: Vector3 = left_hand_t.origin
	# 肘用正式两骨解算，极向量只决定肘朝哪弯：
	# 右肘顺着大臂垂在右肋外下（抵肩时手臂本来就是折起来的，垂肘才自然），
	# 左肘外下前方。原来的 55:45 偏置混合会把右肘顶成 x=0.37 的"鸡翅膀"、
	# 把左肘拉到胸前中线，两臂就在胸前交叉了。
	# 手腕在握把上是折的（实测右腕轴和前臂轴差 62.7°、左 10.1°），这是握把姿势本身，
	# 掰直手掌手指就离开握把了，所以不改姿势，改由 _mount_glove 的腕垫把交叉处封住。
	var right_elbow := _solve_elbow(right_shoulder, grip_hand, HM_UPPER_ARM, HM_FOREARM,
		Vector3(0.30, -0.90, 0.12))
	var left_elbow := _solve_elbow(left_shoulder, guard_hand, HM_UPPER_ARM, HM_FOREARM,
		Vector3(-0.85, -0.45, 0.10))

	# 上臂靠肩粗、靠肘细；前臂靠肘粗、靠腕细。优先使用 Blender 雕刻手臂网格，
	# 没有时退回程序化锥形柱。
	# 袖子用纯色布料，不用迷彩：迷彩贴到圆柱手臂上会变成一圈圈条纹。
	var sleeve_mat := CharacterMaterials.sleeve_tinted(body_color)
	# 前臂优先用第一人称袖子网格：它的腕端环半径 0.035 本来就是照手套 Cuff
	# 内腔（半高 0.0363）做的，直接对接就不会再出现"袖口悬空、能看穿手腕"的断口。
	# 它的 +Y 朝腕，和 soldier_arms 的 +Y 朝肩相反，靠 flip 参数翻 180°。
	FpHandsScript._ensure_fp_hand_glb()
	var fore_mesh: Mesh = FpHandsScript._fp_sleeve_fore
	# 手套腕口实测半宽 0.0408 / 半高 0.0363，袖子最大端 r=0.05：girth 必须 <= 0.69，
	# 否则袖管从手背穿出来（0.80 时能看到一块楔形）。
	var fore_girth := 0.69
	var fore_flip := true
	if fore_mesh == null:
		fore_flip = false
		fore_girth = 0.74
		if _soldier_arms_meshes.has("ForeArm"):
			fore_mesh = _soldier_arms_meshes["ForeArm"] as Mesh
	if _soldier_arms_meshes.has("UpperArm"):
		_arm_mesh_seg(upper, right_shoulder, right_elbow, _soldier_arms_meshes["UpperArm"], sleeve_mat, 0.72)
		_arm_mesh_seg(upper, left_shoulder, left_elbow, _soldier_arms_meshes["UpperArm"], sleeve_mat, 0.72)
	else:
		_limb_taper(upper, right_shoulder, right_elbow, 0.054, 0.043, sleeve_mat)
		_limb_taper(upper, left_shoulder, left_elbow, 0.054, 0.043, sleeve_mat)
	# 前臂不画到腕心：腕心已经埋在手套壳体里，袖管到那儿会被壳子切出一道楔形。
	# 到腕前 9cm 收住（离手套壳足够远，断口环不会从手背透出来），剩下这一段
	# 交给 _mount_glove 的锥形袖筒从腕后斜插进腕口内腔。
	var right_fore: Vector3 = (grip_hand - right_elbow).normalized()
	var left_fore: Vector3 = (guard_hand - left_elbow).normalized()
	var right_fore_end: Vector3 = grip_hand - right_fore * 0.090
	var left_fore_end: Vector3 = guard_hand - left_fore * 0.090
	if fore_mesh != null:
		_arm_mesh_seg(upper, right_elbow, right_fore_end, fore_mesh, sleeve_mat, fore_girth, fore_flip)
		_arm_mesh_seg(upper, left_elbow, left_fore_end, fore_mesh, sleeve_mat, fore_girth, fore_flip)
	else:
		_limb_taper(upper, right_elbow, right_fore_end, 0.042, 0.0335, sleeve_mat)
		_limb_taper(upper, left_elbow, left_fore_end, 0.042, 0.0335, sleeve_mat)
	# 肩/肘关节球：平滑过渡，避免接缝。肘球必须比前臂肘端的开口（0.85×0.05=0.0425）
	# 大一圈，否则袖子网格的环口会从球里透出来，折角处看到一圈锯齿状断口。
	# 原来 0.036 比两侧都细，也是同一个问题。
	# 关节球要细分够：球面只有 14 个径向面时，剪影是"齿轮"，贴在管口外侧特别扎眼。
	# 肘球 0.042（管口实测 r=0.0288，球露 1.3cm），肩球 0.040（管口 0.0314）。
	_sphere(upper, right_shoulder + Vector3(-0.012, -0.016, 0.0), 0.040, 0.080, sleeve_mat,
		16, 6)
	_sphere(upper, left_shoulder + Vector3(0.012, -0.016, 0.0), 0.040, 0.080, sleeve_mat,
		16, 6)
	_sphere(upper, right_elbow, 0.042, 0.086, sleeve_mat, 20, 8)
	_sphere(upper, left_elbow, 0.042, 0.086, sleeve_mat, 20, 8)
	_arm_joints = {"rs": right_shoulder, "re": right_elbow, "rh": grip_hand,
		"ls": left_shoulder, "le": left_elbow, "lh": guard_hand}
	# 手：优先用第一人称那套雕刻手套零件（含护片/绑带），朝向由 grip_pose 给出：
	# 手指 -Z、拇指 +X、手心 -Y，手指是绕着握把卷起来的。
	var glove_mat := CharacterMaterials.glove(0.0, true)
	var pad_mat := CharacterMaterials.glove_pad(0.0, true)
	var strap_mat := CharacterMaterials.glove_strap(0.0, true)
	FpHandsScript._ensure_fp_hand_glb()
	if not FpHandsScript._fp_glove_parts.is_empty():
		# 只有一只左手手套，右手必须沿 X 轴镜像（拇指才朝外）。
		_mount_glove(upper, right_hand_t, true, glove_mat, pad_mat, strap_mat, sleeve_mat, right_fore)
		_mount_glove(upper, left_hand_t, false, glove_mat, pad_mat, strap_mat, sleeve_mat, left_fore)
	elif not _soldier_glove_parts.is_empty():
		var right_basis := _enemy_grip_basis(gun, true)
		var left_basis := _enemy_grip_basis(gun, false)
		for gspec: Array in [[grip_hand, right_basis], [guard_hand, left_basis]]:
			for part_name: String in _soldier_glove_parts.keys():
				var ginst := MeshInstance3D.new()
				ginst.mesh = _soldier_glove_parts[part_name]
				ginst.material_override = glove_mat
				ginst.transform = Transform3D(gspec[1], gspec[0])
				ginst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				upper.add_child(ginst)
	elif _soldier_arms_meshes.has("GloveR") and _soldier_arms_meshes.has("GloveL"):
		for gspec: Array in [[grip_hand, "GloveR"], [guard_hand, "GloveL"]]:
			var ginst := MeshInstance3D.new()
			ginst.mesh = _soldier_arms_meshes[gspec[1]]
			ginst.material_override = glove_mat
			ginst.position = gspec[0]
			ginst.rotation = gun.rotation
			ginst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			upper.add_child(ginst)
	else:
		var hand_specs: Array = [[grip_hand, -1.0], [guard_hand, 1.0]]
		for spec: Array in hand_specs:
			var hand_pos: Vector3 = spec[0]
			var thumb_side: float = spec[1]
			_bevel(upper, hand_pos, Vector3(0.064, 0.074, 0.086), glove_mat, 0.014, true)
			_part_rot(upper, hand_pos + Vector3(thumb_side * 0.006, 0.024, -0.024),
				Vector3(0.056, 0.030, 0.054), glove_mat, gun.rotation, true)
			_part_rot(upper, hand_pos + Vector3(thumb_side * 0.030, 0.038, 0.010),
				Vector3(0.024, 0.026, 0.050), glove_mat, gun.rotation, true)
			_part_rot(upper, hand_pos + Vector3(0.0, -0.044, 0.028),
				Vector3(0.086, 0.032, 0.086), uniform_mat, gun.rotation, true)


## 把一只手套的零件挂到手腕位置；右手用 X 轴镜像复用同一份网格。
## 手腕处补一段锥形袖筒：手套腕口内腔实测半宽 0.0408 / 半高 0.0363，前臂末端
## 只有 0.025 左右，不补这一段从侧面就能看穿手腕（圆柱断口）。
## 锥筒从前臂断口处（腕后 7.8cm，半径 0.0315 盖住 0.027 的袖管口）斜插进腕口
## 内腔（局部 z=0.025，半径 0.028），两端都埋在实体里看不见；锥面本身补上断口。
## 手套自带的 Cuff/CuffStrap（局部 z 0.042~0.076）整圈露在外面。
func _mount_glove(parent: Node3D, hand_t: Transform3D, mirrored: bool,
		glove_mat: Material, pad_mat: Material, strap_mat: Material,
		sleeve_mat: Material = null, fore_dir: Vector3 = Vector3.BACK) -> void:
	var holder := Node3D.new()
	holder.transform = hand_t
	if mirrored:
		holder.scale = Vector3(-1, 1, 1)
	parent.add_child(holder)
	if sleeve_mat != null:
		# 锥形袖筒：从袖管断口（腕后 9cm，半径 0.0272 与袖管口齐平，端面同色封住）
		# 斜插进手套腕口内腔（手套局部 z=0.052，内腔实测半宽 0.0408 / 半高 0.0378，
		# 前端 0.031 埋在里面看不见）；20 段径向防止近景露出多边形棱面。
		var back: Vector3 = (hand_t.affine_inverse().basis * fore_dir).normalized()
		_limb_taper(holder, back * 0.090, Vector3(0, 0, 0.052), 0.0272, 0.031, sleeve_mat,
			false, 20)
	for part_name: String in FpHandsScript._fp_glove_parts.keys():
		var spec: Dictionary = FpHandsScript._fp_glove_parts[part_name]
		var tag := str(spec.get("tag", "glove"))
		var ginst := MeshInstance3D.new()
		ginst.mesh = spec["mesh"] as Mesh
		ginst.material_override = pad_mat if tag == "pad" else (
			strap_mat if tag == "strap" else glove_mat)
		ginst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		ginst.visibility_range_end = 140.0
		holder.add_child(ginst)


## 敌人手部朝向：手指 -Z、拇指 +X、手心 -Y（和第一人称手套同一套约定）。
## 右手握后握把：手背朝枪的右、掌心朝枪的左，拇指沿握把往下往前。
## 左手托前握把：手背朝枪的左、掌心朝枪的右。
static func _enemy_grip_basis(gun: Node3D, is_right: bool) -> Basis:
	var gb := gun.transform.basis.orthonormalized()
	var up := gb.y
	var side := gb.x
	# 手腕方向：上 + 后（手掌比握点低一点，肘在后面）
	var z_axis := (up * 0.86 + gb.z * 0.50).normalized()
	var y_axis: Vector3 = side if is_right else -side
	y_axis = y_axis - z_axis * y_axis.dot(z_axis)
	if y_axis.length_squared() < 0.0001:
		y_axis = side
	y_axis = y_axis.normalized()
	var x_axis := y_axis.cross(z_axis).normalized()
	return Basis(x_axis, y_axis, z_axis)


## 手肘位置：肩→手方向与"朝外下方偏后"偏置按 55:45 混合后取上臂长度。
func _elbow_point(shoulder: Vector3, hand: Vector3, bias: Vector3, l1: float) -> Vector3:
	var reach := (hand - shoulder).normalized() * 0.62 + bias.normalized() * 0.38
	if reach.length_squared() < 1e-6:
		return shoulder + Vector3(0, -l1, 0)
	return shoulder + reach.normalized() * l1


## 把点沿"肩→点"方向拉到半径 r 内：手臂够不到的距离直接压回可达范围。
func _reach_point(shoulder: Vector3, target: Vector3, r: float) -> Vector3:
	var d := target - shoulder
	var dist := d.length()
	if dist <= r or dist < 0.0001:
		return target
	return shoulder + d * (r / dist)


## 两骨解算：给定肩和手，按上臂/前臂的固定长度求肘；pole 只决定肘往哪边弯。
## 够不到时（前握把比整条手臂还远）沿 pole 撑开上臂，前臂再接上。
func _solve_elbow(shoulder: Vector3, hand: Vector3, l1: float, l2: float,
		pole: Vector3) -> Vector3:
	var delta := hand - shoulder
	var d := delta.length()
	if d < 0.001:
		return shoulder + Vector3(0, -l1, 0)
	var dir := delta / d
	# 极向量去掉沿肩→手方向的分量，剩下的就是"肘该偏向哪边"。
	var perp := pole - dir * pole.dot(dir)
	if perp.length_squared() < 1e-6:
		perp = Vector3(dir.y, -dir.x, 0.0)
	var bend := perp.normalized()
	if d >= l1 + l2 - 0.005:
		return shoulder + (dir + bend * 0.38).normalized() * l1
	var a := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var h := sqrt(maxf(l1 * l1 - a * a, 0.0))
	return shoulder + dir * a + bend * h


## 托枪手：护木握点超过臂长时，沿枪轴朝机匣方向滑到左肩刚好够得到的位置。
## 滑的是握点本身（手一直握在枪上），二分 12 次找边界。
func _support_hand_pose(gun: Node3D, mark: Transform3D, shoulder: Vector3,
		reach: float) -> Transform3D:
	var pose: Transform3D = FpHandsScript.grip_pose(mark, false, "rifle")
	if pose.origin.distance_to(shoulder) <= reach:
		return pose
	# 枪的 +Z 指向枪托，所以沿它滑就是往机匣/弹匣井方向收。
	var toward_body: Vector3 = (gun.transform.basis * Vector3.BACK).normalized()
	var lo := 0.0
	var hi := 0.19
	for _i in 12:
		var mid: float = (lo + hi) * 0.5
		var probe := Transform3D(mark.basis, mark.origin + toward_body * mid)
		if FpHandsScript.grip_pose(probe, false, "rifle").origin.distance_to(shoulder) <= reach:
			hi = mid
		else:
			lo = mid
	var slid := Transform3D(mark.basis, mark.origin + toward_body * hi)
	return FpHandsScript.grip_pose(slid, false, "rifle")


## 枪托底板中心（枪根局部坐标）：取整把枪 +Z 最靠后的那一层几何的重心。
## 光学瞄具不会伸到枪托后面，所以 z 最大处就是枪托面——按它定位，
## 换武器/换长度后枪托仍然压在肩上。
func _gun_stock_plate(gun: Node3D) -> Vector3:
	var pts := PackedVector3Array()
	var zmax := -1.0e9
	for child in gun.find_children("*", "MeshInstance3D", true, false):
		var inst := child as MeshInstance3D
		if inst == null or inst.mesh == null:
			continue
		var rel := _xform_in(gun, inst)
		for s in inst.mesh.get_surface_count():
			var arrays: Array = inst.mesh.surface_get_arrays(s)
			if arrays.size() <= Mesh.ARRAY_VERTEX:
				continue
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for v in verts:
				var w: Vector3 = rel * v
				pts.append(w)
				zmax = maxf(zmax, w.z)
	if pts.is_empty():
		return Vector3(0.0, 0.0, 0.38)
	var sum := Vector3.ZERO
	var count := 0
	for w in pts:
		if w.z >= zmax - 0.05:
			sum += w
			count += 1
	if count == 0:
		return Vector3(0.0, 0.0, zmax)
	return sum / float(count)


## node 相对 root 的变换（中间可能隔着几层容器）。
func _xform_in(root: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node3D = node
	while cur != null and cur != root:
		xf = cur.transform * xf
		cur = cur.get_parent() as Node3D
	return xf


func _build_armor_model(root: Node3D, upper: Node3D, head_node: Node3D,
		boss := false) -> void:
	var armor_mat := _cached_material("armor_plate", Color(0.22, 0.24, 0.22), 0.2, 0.6)
	var helmet_mat := _cached_material("helmet_shell", Color(0.18, 0.2, 0.18), 0.0, 0.5)

	# 护甲按覆盖部位显示对应板件。胸/背/肩/上臂随 UpperBody 动，腿件挂在腿枢轴上
	# （挂在 root 上不会跟着走路摆腿，是旧模型的穿帮点之一）。
	# Boss 的专属甲会盖住这些通用件，所以它不建（否则同一位置叠两层，白花 300 面）。
	if not boss and "chest" in loadout.armor_parts:
		_bevel(upper, Vector3(0, 0.075, -0.163), Vector3(0.30, 0.30, 0.035),
			armor_mat, 0.018)
	if not boss and "back" in loadout.armor_parts:
		_bevel(upper, Vector3(0, 0.075, 0.163), Vector3(0.30, 0.30, 0.035),
			armor_mat, 0.018)
	if not boss and "shoulders" in loadout.armor_parts:
		for side: float in [-1.0, 1.0]:
			# 肩甲：半球壳扣在三角肌上，下缘刚好盖住上臂根部。
			_dome(upper, Vector3(side * HM_SHOULDER.x, HM_SHOULDER.y + 0.005, HM_SHOULDER.z),
				0.092, 0.082, armor_mat, 10, 2)
	if not boss and "thighs" in loadout.armor_parts:
		for leg in [left_leg, right_leg]:
			if leg == null:
				continue
			_plate_shell(leg, Vector3(0, -0.20, 0), 0.098, 1.15, 0.28, 0.016,
				armor_mat, false, true)
	if not boss and "knees" in loadout.armor_parts:
		for leg in [left_leg, right_leg]:
			if leg == null:
				continue
			# 膝甲：半球壳开口朝后、壳面压在小腿前侧（绕 X 转 -90° 让 +Y 轴朝 -Z）。
			_dome(leg, Vector3(0, -0.455, -0.055), 0.076, 0.062, armor_mat, 8, 2,
				Vector3(-PI * 0.5, 0, 0), true)
	if not boss and "upper_arms" in loadout.armor_parts:
		# 上臂甲：沿上臂轴向的薄板，包住外侧 2/3；位置取枪械摆姿算出的真实肩肘。
		for key: String in ["r", "l"]:
			if not _arm_joints.has(key + "e"):
				continue
			var sh: Vector3 = _arm_joints[key + "s"]
			var el: Vector3 = _arm_joints[key + "e"]
			_limb_box(upper, sh.lerp(el, 0.35), el, 0.078, armor_mat, true)
	if not boss and "groin" in loadout.armor_parts:
		_bevel(root, Vector3(0, 0.86, -0.11), Vector3(0.21, 0.15, 0.06), armor_mat, 0.022, true)

	# 头盔挂在 Head 下：头偏转时头盔、护耳、面罩一起转。Boss 用专属全罩盔。
	if not boss and loadout.helmet_level > 0:
		if "top" in loadout.helmet_parts:
			_dome(head_node, Vector3(0, 0.10, 0.006), 0.117, 0.07, helmet_mat, 12, 2)
		if "high_cut" in loadout.helmet_parts:
			_dome(head_node, Vector3(0, 0.038, 0.006), 0.121, 0.115, helmet_mat, 12, 3)
		if "low_cut" in loadout.helmet_parts:
			for side: float in [-1.0, 1.0]:
				_bevel(head_node, Vector3(side * 0.108, 0.02, 0.0),
					Vector3(0.028, 0.13, 0.16), helmet_mat, 0.012, true)
		if "face" in loadout.helmet_parts:
			_bevel(head_node, Vector3(0, 0.028, -0.104), Vector3(0.165, 0.11, 0.035),
				helmet_mat, 0.015, true)
		if "jaw" in loadout.helmet_parts:
			_bevel(head_node, Vector3(0, -0.032, -0.082), Vector3(0.14, 0.075, 0.10),
				helmet_mat, 0.02, true)
		if "ears" in loadout.helmet_parts:
			for side: float in [-1.0, 1.0]:
				_dome(head_node, Vector3(side * 0.098, 0.03, 0.0), 0.038, 0.055,
					helmet_mat, 8, 1, Vector3(0, 0, side * PI * 0.5), true)


## 专用程序化重机枪（12.7mm 级）：加粗机匣 + 散热环枪管 + 双制退器 + 侧挂弹箱。
## 只挂外观，枪口 Marker 与双手位置逻辑跟 _build_rifle 对齐，弹道不变。
func _build_boss_gun(upper: Node3D, length: float, gear_mat: Material,
		skin_mat: Material, elite_mesh: bool = false) -> void:
	var metal_mat := StandardMaterial3D.new()
	metal_mat.albedo_color = Color(0.13, 0.13, 0.15)
	metal_mat.metallic = 0.6
	metal_mat.roughness = 0.35
	var dark_mat := StandardMaterial3D.new()
	dark_mat.albedo_color = Color(0.05, 0.05, 0.055)
	dark_mat.roughness = 0.7

	var gun := Node3D.new()
	gun.name = "Gun"
	# 枪比步枪更粗更长：枪托后端顶到胸口，枪身从胸前偏右伸出，枪口朝 -Z。
	gun.position = Vector3(0.15, 0.02, -0.12 - length * 0.42)
	gun.rotation.x = 0.05
	upper.add_child(gun)

	var L := length + 0.25
	# 机匣：比步枪高一倍，哑黑。
	_part(gun, Vector3(0, 0.0, -L * 0.05), Vector3(0.09, 0.13, L * 0.28), dark_mat)
	# 枪管：加粗，带 3 道散热环（细灰环压在大管上）。
	_part(gun, Vector3(0, 0.02, -L * 0.42), Vector3(0.05, 0.05, L * 0.34), metal_mat)
	for i in 3:
		_part(gun, Vector3(0, 0.02, -L * (0.30 + i * 0.09)), Vector3(0.065, 0.065, 0.03), dark_mat)
	# 枪口制退器：两个前后叠的小方块，比枪管宽，一眼看出「口径大」。
	_part(gun, Vector3(0, 0.02, -L * 0.60), Vector3(0.07, 0.07, 0.05), metal_mat)
	_part(gun, Vector3(0, 0.02, -L * 0.565), Vector3(0.055, 0.055, 0.04), dark_mat)
	# 护木包住枪管后半，哑黑。
	_part(gun, Vector3(0, 0.0, -L * 0.27), Vector3(0.075, 0.09, L * 0.14), gear_mat)
	# 枪托：厚重块状，不是细条。
	_part(gun, Vector3(0, -0.005, L * 0.26), Vector3(0.07, 0.12, L * 0.24), gear_mat)
	# 侧挂弹箱（右侧机匣后下方）：大口径的识别特征，玩家没有。
	_part(gun, Vector3(0.095, -0.07, -L * 0.02), Vector3(0.05, 0.13, 0.22), dark_mat)
	_part(gun, Vector3(0.118, -0.07, -L * 0.02), Vector3(0.02, 0.1, 0.2), metal_mat)
	# 前握把 + 后握把（枪更重，双手位比步枪张得更开）。
	_part_rot(gun, Vector3(0, -0.12, -L * 0.28),
		Vector3(0.045, 0.1, 0.055), gear_mat, Vector3(-0.15, 0, 0))
	_part_rot(gun, Vector3(0, -0.115, L * 0.08),
		Vector3(0.045, 0.12, 0.05), gear_mat, Vector3(-0.22, 0, 0))

	# 瞄具也跟着配件走：倍镜是长镜筒，红点/全息是短镜座，
	# 远处一眼能看出 Boss 装了什么，而不是所有枪顶上都光秃秃。
	var optic_id := GameState.get_attachment("m249", "optic")
	if optic_id == "":
		optic_id = "reddot_tube"
	var optic_kind := String(Optics.by_id(optic_id).get("kind", "reflex"))
	if optic_kind == "scope":
		_part(gun, Vector3(0, 0.095, -L * 0.02), Vector3(0.045, 0.045, L * 0.30), dark_mat)
		_part(gun, Vector3(0, 0.095, -L * 0.17), Vector3(0.065, 0.065, 0.022), metal_mat)
	else:
		_part(gun, Vector3(0, 0.068, 0.01), Vector3(0.05, 0.022, 0.075), dark_mat)
		_part(gun, Vector3(0, 0.092, 0.01), Vector3(0.046, 0.046, 0.058), dark_mat)

	var muzzle := Marker3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = Vector3(0, 0.02, -L * 0.62)
	gun.add_child(muzzle)
	_muzzle_marker = muzzle

	# 手的位置在枪的局部坐标里算：枪怎么摆，手臂就自动连到握把/护木。
	var grip_hand: Vector3 = gun.transform * Vector3(0, -0.08, L * 0.08)
	# 前握把取护木后段：Boss 的枪更长，握点跟着后移，手臂才不会拉成一根棍。
	var guard_hand: Vector3 = gun.transform * Vector3(0, -0.07, -L * 0.14)
	var right_shoulder := HM_SHOULDER
	var left_shoulder := Vector3(-HM_SHOULDER.x, HM_SHOULDER.y, HM_SHOULDER.z)
	var right_elbow := _elbow_point(right_shoulder, grip_hand,
		Vector3(0.38, -0.84, 0.30), HM_UPPER_ARM)
	var left_elbow := _elbow_point(left_shoulder, guard_hand,
		Vector3(-0.38, -0.84, 0.26), HM_UPPER_ARM)

	# 手臂比普通敌人粗：撑起这把重枪的份量。
	# 有 Boss 专用雕刻网格就用它，没有才退回圆柱。
	var boss_cloth_mat := CharacterMaterials.boss_cloth_limb()
	# 终局 Boss 用专属尖刺臂甲（保留表面材质：护板/金属/发光腕缝）；普通 Boss 沿用整段布料。
	var arm_meshes: Dictionary = _boss_elite_arm_meshes if elite_mesh else _boss_arm_meshes
	var glove_meshes: Dictionary = _boss_elite_glove_meshes if elite_mesh else _boss_glove_meshes
	if arm_meshes.has("BossUpperArm") and arm_meshes.has("BossForeArm"):
		_arm_mesh_seg(upper, right_shoulder, right_elbow,
			arm_meshes["BossUpperArm"], boss_cloth_mat, 1.0, false, elite_mesh)
		_arm_mesh_seg(upper, right_elbow, grip_hand,
			arm_meshes["BossForeArm"], boss_cloth_mat, 1.0, false, elite_mesh)
		_arm_mesh_seg(upper, left_shoulder, left_elbow,
			arm_meshes["BossUpperArm"], boss_cloth_mat, 1.0, false, elite_mesh)
		_arm_mesh_seg(upper, left_elbow, guard_hand,
			arm_meshes["BossForeArm"], boss_cloth_mat, 1.0, false, elite_mesh)
	else:
		_limb(upper, right_shoulder, right_elbow, 0.135, dark_mat)
		_limb(upper, right_elbow, grip_hand, 0.12, dark_mat)
		_limb(upper, left_shoulder, left_elbow, 0.135, dark_mat)
		_limb(upper, left_elbow, guard_hand, 0.12, dark_mat)
	_arm_joints = {"rs": right_shoulder, "re": right_elbow, "rh": grip_hand,
		"ls": left_shoulder, "le": left_elbow, "lh": guard_hand}
	# 手：戴重机枪手甲（黑色，不是皮色）。朝向按握点算：
	# 手指 -Z、拇指 +X、手心 -Y，和第一人称手套同一套约定。
	var glove_mat := CharacterMaterials.glove()
	var right_basis := _enemy_grip_basis(gun, true)
	var left_basis := _enemy_grip_basis(gun, false)
	for gspec: Array in [[grip_hand, "BossGloveR", right_basis],
			[guard_hand, "BossGloveL", left_basis]]:
		if glove_meshes.has(String(gspec[1])):
			var ginst := MeshInstance3D.new()
			ginst.mesh = glove_meshes[String(gspec[1])]
			if elite_mesh:
				_override_boss_surfaces(ginst)
			else:
				ginst.material_override = glove_mat
			ginst.transform = Transform3D(gspec[2], gspec[0])
			ginst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			upper.add_child(ginst)
		else:
			_part_rot(upper, gspec[0], Vector3(0.08, 0.09, 0.11), glove_mat,
				gun.rotation, true)


## Boss 专属护甲：哑黑底板 + 灰色分缝的方格面板（厚重感），护膝护肘，
## 双层胸板，Altyn 式全罩盔 + 双滤罐防毒面具。全部挂在 rig 会收的节点上，
## 散件由 attach_loose_meshes 归到胸椎骨，跟走路动画不脱节。
## 所有板件都按新躯干（胸厚 0.24、背心外缘 0.1475）重新定位：
## 胸背甲是 ±72° 弧壳，面板沿弧面一圈圈铺，不再是一块平板浮在胸口前面。
func _build_boss_armor(root: Node3D, upper: Node3D, head_node: Node3D,
		use_glb: bool = false, elite_glb: bool = false) -> void:
	# 终局 Boss：双獠牙滤罐、背脊刃、披风、六眼红核、胸前肋甲全部已经烘进专属网格，
	# 普通 Boss 的程序化滤罐/电台/天线/弹链/红镜筒一律不加，避免叠件和遮挡脸部。
	if elite_glb:
		return
	var plate_mat := CharacterMaterials.boss_plate()
	var panel_mat := CharacterMaterials.boss_panel()
	var joint_mat := CharacterMaterials.boss_mask()
	var helm_mat := CharacterMaterials.boss_plate()
	var mask_mat := CharacterMaterials.boss_mask()
	var can_mat := CharacterMaterials.metal()
	var metal_mat := CharacterMaterials.metal()
	var brass_mat := _cached_material("boss_brass", Color(0.62, 0.48, 0.18), 0.7, 0.35)
	var lens_mat := CharacterMaterials.boss_lens()

	if not use_glb:
		_build_boss_plate_armor(upper, head_node, plate_mat, panel_mat, joint_mat, helm_mat, mask_mat)

	# 两侧圆形滤罐：圆柱朝外（绕 Y 轴转 90° 后轴线朝 X 轴方向）。
	for side: float in [-1.0, 1.0]:
		var can := MeshInstance3D.new()
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.05
		cyl.bottom_radius = 0.05
		cyl.height = 0.085
		cyl.radial_segments = 6
		cyl.rings = 1
		can.mesh = cyl
		can.material_override = mask_mat
		can.position = Vector3(side * 0.100, -0.052, -0.104)
		# Node3D.rotation 是度数：绕 Z 轴 90° 把圆柱的 Y 轴线转到 X 方向（滤罐朝外）。
		can.rotation.z = 90.0
		head_node.add_child(can)
		# 灰色滤网圈：贴在罐外侧（罐轴线朝 X，外表面在 |X| 最大处）。
		var grille := MeshInstance3D.new()
		var g_cyl := CylinderMesh.new()
		g_cyl.top_radius = 0.04
		g_cyl.bottom_radius = 0.04
		g_cyl.height = 0.018
		g_cyl.radial_segments = 6
		g_cyl.rings = 1
		grille.mesh = g_cyl
		grille.material_override = can_mat
		grille.position = Vector3(side * 0.146, -0.052, -0.104)
		grille.rotation.z = 90.0
		head_node.add_child(grille)

	# ---- 压迫感靠“能看出它是什么人”，不靠夸张造型 ----
	# 下列零件全部是真实装备里有的东西：车载电台级别的背包电台 + 鞭状天线、
	# 斜跨弹链、钢质护颈、护腕胫甲、面具上的单眼红点。
	# 剪影上能多出天线和弹链两道线，远距离也能一眼认出“那是 Boss”。
	# 背包电台：它的三阶段能力（召唤支援、呼叫火力）在视觉上必须有出处。
	var radio := _part(upper, Vector3(0, 0.12, 0.24), Vector3(0.28, 0.34, 0.14), metal_mat)
	radio.name = "BossRadio"
	# 两根鞭状天线：从背包顶部向上斜出，是最远的识别特征。
	# 名字必须不同：Godot 同级同名节点会自动改名，两根都叫 BossAntenna 时
	# find_children 只能数到 1 根，断言就失效了。
	var antenna_index := 0
	for side: float in [-1.0, 1.0]:
		var antenna := _part(upper, Vector3(side * 0.09, 0.55, 0.255),
			Vector3(0.022, 0.60, 0.022), metal_mat)
		antenna.name = "BossAntennaL" if antenna_index == 0 else "BossAntennaR"
		antenna_index += 1
		antenna.rotation_degrees = Vector3(0, 0, side * 7.0)

	# 弹链：斜跨胸前的一排弹壳。机枪手压弹链是真实装束，也最直观。
	var bandolier := Node3D.new()
	bandolier.name = "BossBandolier"
	bandolier.position = Vector3(0.0, 0.10, -0.19)
	bandolier.rotation_degrees = Vector3(0, 0, 26.0)
	upper.add_child(bandolier)
	for i in 8:
		_part(bandolier, Vector3(0, (i - 3.5) * 0.056, 0), Vector3(0.075, 0.045, 0.05), brass_mat)

	if not use_glb:
		# 钢质护颈：全罩盔下沿的一圈围板，把头和躯干连成一块铁。
		# 开口圆柱（不封顶底）：脖子从中间穿过，看不见内壁。
		var collar := MeshInstance3D.new()
		var collar_mesh := CylinderMesh.new()
		collar_mesh.top_radius = 0.155
		collar_mesh.bottom_radius = 0.175
		collar_mesh.height = 0.10
		collar_mesh.radial_segments = 12
		collar_mesh.rings = 1
		collar_mesh.cap_top = false
		collar_mesh.cap_bottom = false
		collar.mesh = collar_mesh
		collar.material_override = metal_mat
		collar.position = Vector3(0, 0.30, 0)
		upper.add_child(collar)

	# 面具右前的红色镜筒：红外激光/头灯座，拟真装备上就有，夜里是唯一亮着的东西。
	_part(head_node, Vector3(0.06, -0.015, -0.152), Vector3(0.05, 0.04, 0.03), lens_mat, true)


## Boss 的护甲板件（方格黑甲 / 护肩 / 护膝护肘 / 全罩盔 / 防毒面具）。
## 有 Boss GLB 时这些已经在网格里了，就不画程序化盒子。
func _build_boss_plate_armor(upper: Node3D, head_node: Node3D,
		plate_mat: Material, panel_mat: Material, joint_mat: Material,
		helm_mat: Material, mask_mat: Material) -> void:
	# 胸甲/背甲：弧壳贴着胸廓，再沿弧面铺两排方格面板（缝里露出黑底板）。
	_plate_shell(upper, Vector3(0, 0.10, 0), 0.158, 1.25, 0.40, 0.028, plate_mat)
	_plate_shell(upper, Vector3(0, 0.10, 0), 0.158, 1.25, 0.40, 0.028, plate_mat, true)
	for face: float in [-1.0, 1.0]:
		# face = -1 是胸前（法线朝 -Z），+1 是背后。
		var base_angle := 0.0 if face < 0.0 else PI
		for ix in 3:
			var a := (float(ix) - 1.0) * 0.52
			var px := 0.176 * sin(a) * -face
			var pz := -0.176 * cos(a) * face
			_part_rot(upper, Vector3(px, 0.10, pz), Vector3(0.085, 0.22, 0.018),
				panel_mat, Vector3(0, base_angle - a * face, 0), true)
	# 肩甲：半球壳扣在三角肌外侧，比 loadout 的肩甲厚一圈。
	for side: float in [-1.0, 1.0]:
		_dome(upper, Vector3(side * HM_SHOULDER.x, HM_SHOULDER.y + 0.01, HM_SHOULDER.z),
			0.108, 0.095, plate_mat, 10, 2)
	# 护肘/护腕：位置取枪械摆姿算出的真实肘和手，不写死坐标。
	for key: String in ["r", "l"]:
		if _arm_joints.has(key + "e"):
			var el: Vector3 = _arm_joints[key + "e"]
			_part_rot(upper, el, Vector3(0.105, 0.105, 0.105), joint_mat, Vector3.ZERO, true)
		if _arm_joints.has(key + "h"):
			var hd: Vector3 = _arm_joints[key + "h"]
			_part_rot(upper, hd, Vector3(0.10, 0.12, 0.125), joint_mat, Vector3.ZERO, true)	# 护腿/护膝/胫甲：护腿和护膝挂大腿枢轴（膝甲就在关节上，绕它转也没有位移），
	# 胫甲挂小腿（膝下），屈膝时跟着小腿一起往后折，不会留在原地戳穿小腿。
	for i in 2:
		var leg: Node3D = left_leg if i == 0 else right_leg
		var shin: Node3D = left_shin if i == 0 else right_shin
		if leg == null:
			continue
		_plate_shell(leg, Vector3(0, -0.19, 0), 0.110, 1.2, 0.30, 0.026, plate_mat, false, true)
		_dome(leg, Vector3(0, -0.47, -0.055), 0.085, 0.07, joint_mat, 8, 2,
			Vector3(-PI * 0.5, 0, 0), true)
		if shin != null:
			_bevel(shin, Vector3(0, -0.27, -0.055), Vector3(0.165, 0.26, 0.10),
				plate_mat, 0.025, true)
	# Altyn 全罩盔：半球壳 + 面颊 + 下颌全封，只露面具那块。
	_dome(head_node, Vector3(0, 0.062, 0.006), 0.132, 0.128, helm_mat, 12, 3)
	_bevel(head_node, Vector3(0, -0.02, -0.085), Vector3(0.19, 0.17, 0.10),
		helm_mat, 0.03, true)
	_bevel(head_node, Vector3(0, -0.095, -0.055), Vector3(0.17, 0.075, 0.14),
		helm_mat, 0.025, true)
	# 侧颈护板（全罩盔的特征：一直封到下巴两侧）。
	for side: float in [-1.0, 1.0]:
		_part(head_node, Vector3(side * 0.112, -0.045, -0.02),
			Vector3(0.03, 0.15, 0.17), helm_mat, true)

	# 防毒面具：黑色橡胶面罩盖住脸，两侧各一个圆形滤罐（灰色滤网圈）。
	_part(head_node, Vector3(0, -0.03, -0.118), Vector3(0.15, 0.13, 0.06), mask_mat, true)
	# 中间喉部小滤筒（两个侧罐的进气连接）。
	_part(head_node, Vector3(0, -0.10, -0.14), Vector3(0.07, 0.05, 0.045), mask_mat, true)

func _make_leg(root: Node3D, x: float, mat: Material, boot_mat: Material) -> Node3D:
	# 腿的枢轴放在髋关节（0.95 m）：骨架的大腿骨也在同一高度，摆腿绕的是髋不是腰。
	var pivot := Node3D.new()
	pivot.position = Vector3(x, HM_HIP_Y, 0)
	root.add_child(pivot)

	# 大腿 0.45 m：上粗（0.092）下细（0.070），不再是等粗圆柱。
	# 髋关节球把骨盆和大腿的接缝盖住，膝关节球把大腿和小腿的接缝盖住——
	# 旧版两段胶囊直接对顶，膝盖处会留下一圈凹缝，侧光下像被锯成两截。
	_joint(pivot, Vector3(0, -0.01, 0), 0.094, mat)
	_taper(pivot, Vector3(0, -HM_THIGH * 0.5, 0), 0.092, 0.070, HM_THIGH, mat, 12)
	_joint(pivot, Vector3(0, -HM_THIGH, 0), 0.072, mat)
	# 大腿外侧的裤袋：圆角薄袋贴合大腿，不再像一块方砖。
	_bevel(pivot, Vector3(signf(x) * 0.076, -0.20, 0.0), Vector3(0.024, 0.135, 0.095),
		mat, 0.008, true)

	# 膝（shin_l / shin_r 骨的挂点）：小腿和靴子从这里往下挂，屈膝时绕这里后折。
	# 旧版小腿是挂在大腿枢轴上的，蹲下只能整体 scale.y 压短，所以像被压矮。
	var shin := Node3D.new()
	shin.position = Vector3(0, -HM_THIGH, 0)
	pivot.add_child(shin)
	# 小腿：上粗（腓肠肌 0.076）下细（脚踝 0.052），比大腿细一圈。
	# 裤脚在小腿肚下方收口，再往下是靴帮——旧版是一根柱子直插进方块鞋。
	_taper(shin, Vector3(0, -0.215, 0), 0.076, 0.056, 0.43, mat, 12)
	# 护膝：挂在小腿骨上，膝盖正前方一块弧面壳。屈膝时跟着小腿走，不会脱离膝盖。
	_dome(shin, Vector3(0, -0.01, -0.052), 0.062, 0.10, boot_mat, 10, 3,
		Vector3(-PI * 0.5, 0, 0), true)
	_part(shin, Vector3(0, -0.075, -0.066), Vector3(0.085, 0.03, 0.022), boot_mat, true)

	# 踝：脚掌补偿绕这里转。蹲下时小腿后折，踝关节反向转回去让鞋底保持水平，
	# 靴子的偏移量因此不再被小腿带着甩到地板里。
	var ankle := Node3D.new()
	ankle.position = Vector3(0, -HM_SHIN, 0)
	shin.add_child(ankle)
	# 靴帮：包住脚踝的一小段锥形柱，比裤脚粗一圈，避免与裤脚重合闪烁。
	_taper(ankle, Vector3(0, 0.032, 0.0), 0.065, 0.061, 0.095, boot_mat, 12)
	# 靴身：楔形盒，脚长 0.27、脚尖朝 -Z，鞋面朝前压低成斜面。
	_wedge(ankle, Vector3(0, -0.020, -0.045), Vector3(0.102, 0.082, HM_FOOT_LEN), boot_mat)
	# 鞋底：一层更宽的倒角板，靴子和地面之间有一条清晰的分界。
	_bevel(ankle, Vector3(0, -0.062, -0.045), Vector3(0.110, 0.022, HM_FOOT_LEN + 0.010),
		boot_mat, 0.006)
	# 鞋跟：倒角后跟，侧面看得出脚掌是有起伏的而不是方砖块。
	_bevel(ankle, Vector3(0, -0.052, 0.052), Vector3(0.104, 0.034, 0.078), boot_mat, 0.008)

	if x > 0.0:
		shin.name = "ShinR"
		ankle.name = "AnkleR"
		right_shin = shin
		right_foot = ankle
	else:
		shin.name = "ShinL"
		ankle.name = "AnkleL"
		left_shin = shin
		left_foot = ankle
	return pivot


## 姿态动画总入口：把本帧输入喂给动画层，再由它一次性写骨骼。
## 步频、相位、摆幅、前倾、受击晃动都在 HumanoidMotion 内部积分，
## 外部不能再自己累加相位（旧版 _walk_phase 就是干这个的，现在归动画层管）。
func _update_walk_animation(delta: float) -> void:
	if rig == null:
		return
	if motion == null:
		# 兜底：动画层没建起来（异常路径）时退回原来的直接摆腿，至少腿还在动。
		var fallback_speed := Vector2(velocity.x, velocity.z).length()
		rig.animate_locomotion(delta, fallback_speed, 0.0)
		return
	var speed := Vector2(velocity.x, velocity.z).length()
	# 敌人没有「冲刺键」：跑得比追击速度还快才算冲刺（脱困侧移、被逼退会有短时超速）。
	var sprinting: bool = speed > combat_speed * 1.05
	# 换弹进度做成 0 → 1 → 0 的钟形：装到一半躯干压得最低，装完回正。
	var reload_w := 0.0
	if reloading and _reload_duration > 0.01:
		reload_w = 1.0 - absf(_reload_timer / _reload_duration * 2.0 - 1.0)
	motion.update(delta, velocity, -global_basis.z, _crouch,
		-_enemy_lean * LEAN_TORSO_ROLL, sprinting, reload_w, false)
	motion.apply_to(rig)
	# 躯干/骨盆/腿写完后重解双腕：spine 写入点也会解，但这里保证死亡回退等
	# 其它调用顺序下最后一帧握姿仍跟当前枪 Marker 对齐。旧 7 骨为空操作。
	if _skinned_arms and rig.has_method("solve_weapon_arms"):
		rig.solve_weapon_arms()


## ---- 部件工厂 ----
## 共享网格/材质缓存：同兵种同一部件的尺寸完全相同，32 人共用同一份网格
## （引擎能合批，显存与建场时间都下降）。材质只在创建时设置一次、运行时不改，共享不会串色。
static var _box_mesh_cache: Dictionary = {}
static var _bevel_mesh_cache: Dictionary = {}
static var _capsule_mesh_cache: Dictionary = {}
static var _taper_mesh_cache: Dictionary = {}
static var _sphere_mesh_cache: Dictionary = {}
static var _dome_mesh_cache: Dictionary = {}
static var _wedge_mesh_cache: Dictionary = {}
static var _plate_mesh_cache: Dictionary = {}
static var _mat_cache: Dictionary = {}


## 统一挂件入口：网格 + 材质 + 变换 + LOD 都在这里落地，各零件工厂只管挑几何。
func _add_mesh(parent: Node3D, packed: Mesh, pos: Vector3, rot: Vector3,
		size: Vector3, mat: Material, detail: bool) -> MeshInstance3D:
	var inst := MeshInstance3D.new()
	inst.mesh = packed
	inst.material_override = mat
	inst.position = pos
	if rot != Vector3.ZERO:
		inst.rotation = rot
	_apply_enemy_lod(inst, size, detail)
	parent.add_child(inst)
	return inst


## 摆一个方盒部件（枪械、弹匣袋、小配件）。返回 MeshInstance3D：
## Boss 需要给电台/天线命名做断言，普通调用方忽略返回值即可。
func _part(parent: Node3D, pos: Vector3, size: Vector3, mat: Material,
		detail: bool = false) -> MeshInstance3D:
	return _add_mesh(parent, _cached_box(size), pos, Vector3.ZERO, size, mat, detail)


## 带旋转的部件：弹匣、握把、手掌需要倾斜，普通 _part 只能平移。
func _part_rot(parent: Node3D, pos: Vector3, size: Vector3, mat: Material,
		rot: Vector3, detail: bool = false) -> MeshInstance3D:
	return _add_mesh(parent, _cached_box(size), pos, rot, size, mat, detail)


## 倒角盒：躯干、背心、护甲片用它。方盒的直角死板，倒角后有一条高光折线，
## 低模人形才像布料和肌肉，而不是积木。
func _bevel(parent: Node3D, pos: Vector3, size: Vector3, mat: Material,
		bevel: float = 0.03, detail: bool = false) -> MeshInstance3D:
	return _add_mesh(parent, _cached_bevel(size, bevel), pos, Vector3.ZERO, size, mat, detail)


## 球体：头骨用它。radial/rings 直接决定面数，默认 12×6（168 面）够看出是圆的。
func _sphere(parent: Node3D, pos: Vector3, radius: float, height: float, mat: Material,
		radial: int = 12, rings: int = 6, rot: Vector3 = Vector3.ZERO,
		detail: bool = false) -> MeshInstance3D:
	var size := Vector3(radius * 2.0, height, radius * 2.0)
	return _add_mesh(parent, _cached_sphere(radius, height, radial, rings), pos, rot,
		size, mat, detail)


## 胶囊：竖着的肢体段（大腿/小腿/脖子）。
func _capsule(parent: Node3D, pos: Vector3, radius: float, height: float, mat: Material,
		radial: int = 8, detail: bool = false) -> MeshInstance3D:
	var size := Vector3(radius * 2.0, height, radius * 2.0)
	return _add_mesh(parent, _cached_capsule(radius, height, radial, 1), pos, Vector3.ZERO,
		size, mat, detail)


## 锥形柱：肢体段用它替代等粗胶囊。
## 真人四肢没有一段是等粗的——大腿上粗下细、小腿上粗下细（腓肠肌）、
## 上臂粗前臂细。等粗圆柱是"积木人"观感的主要来源。
## 两端由调用方各补一个关节球，把接缝盖住。
func _taper(parent: Node3D, pos: Vector3, top_r: float, bottom_r: float, height: float,
		mat: Material, radial: int = 10, detail: bool = false) -> MeshInstance3D:
	var size := Vector3(maxf(top_r, bottom_r) * 2.0, height, maxf(top_r, bottom_r) * 2.0)
	return _add_mesh(parent, _cached_taper(top_r, bottom_r, height, radial), pos,
		Vector3.ZERO, size, mat, detail)


## 关节球：盖在两段肢体的交界处（髋/膝/踝/肘/肩）。
## 两段锥形柱直接对拼会留下一圈凹缝，转身时还能看到两个端面互相穿。
func _joint(parent: Node3D, pos: Vector3, radius: float, mat: Material,
		detail: bool = false) -> MeshInstance3D:
	return _add_mesh(parent, _cached_sphere(radius, radius * 2.0, 10, 5), pos,
		Vector3.ZERO, Vector3(radius * 2.0, radius * 2.0, radius * 2.0), mat, detail)


## 半球壳：头盔、肩甲、膝甲。是"贴曲面的薄壳"，不是浮在外面的方块。
func _dome(parent: Node3D, pos: Vector3, radius: float, height: float, mat: Material,
		radial: int = 12, rings: int = 3, rot: Vector3 = Vector3.ZERO,
		detail: bool = false) -> MeshInstance3D:
	var size := Vector3(radius * 2.0, height, radius * 2.0)
	return _add_mesh(parent, _cached_dome(radius, height, radial, rings), pos, rot,
		size, mat, detail)


## 楔形盒：靴子。前缘压低成鞋头斜面，比方块像脚。
func _wedge(parent: Node3D, pos: Vector3, size: Vector3, mat: Material,
		rot: Vector3 = Vector3.ZERO, detail: bool = false) -> MeshInstance3D:
	return _add_mesh(parent, _cached_wedge(size, size.y * 0.55), pos, rot, size, mat, detail)


## 弧面薄壳：胸甲/背甲/大腿甲。±half_angle 弧度的一圈壳，贴着躯干/大腿的圆柱走。
func _plate_shell(parent: Node3D, pos: Vector3, radius: float, half_angle: float,
		height: float, thickness: float, mat: Material, back: bool = false,
		detail: bool = false) -> MeshInstance3D:
	var rot := Vector3(0, PI, 0) if back else Vector3.ZERO
	var size := Vector3(radius * 2.0, height, radius * 2.0)
	return _add_mesh(parent, _cached_plate(radius, half_angle, height, thickness),
		pos, rot, size, mat, detail)


## 两端点之间的一根胶囊（手臂）。thickness 是直径，长度取两点距离。
func _limb(parent: Node3D, from: Vector3, to: Vector3, diameter: float, mat: Material,
		detail: bool = false) -> MeshInstance3D:
	return _limb_taper(parent, from, to, diameter * 0.5, diameter * 0.5, mat, detail)


## 两端点之间的锥形肢体：from 端半径 r_from、to 端半径 r_to。
## 手臂用它替代等粗胶囊——上臂靠肩粗、靠肘细，前臂靠肘粗、靠腕细，
## 加上肘关节球，折线才读得出"这是一条胳膊"而不是"两根棍子"。
func _limb_taper(parent: Node3D, from: Vector3, to: Vector3, r_from: float,
		r_to: float, mat: Material, detail: bool = false, segments: int = 10) -> MeshInstance3D:
	var dir := to - from
	var seg_len := dir.length()
	if seg_len < 0.001:
		return null
	var up := Vector3.UP
	if absf(dir.normalized().dot(up)) > 0.98:
		up = Vector3.RIGHT
	# CylinderMesh 的长轴是 Y、+Y 端是 top：先把它转到 -Z（top 朝 -Z），再让 -Z 指向 dir，
	# 这样 top_radius 就落在 to 端。
	var basis := Basis.looking_at(dir, up) * Basis(Vector3.RIGHT, -PI * 0.5)
	var inst := MeshInstance3D.new()
	inst.mesh = _cached_taper(r_to, r_from, seg_len, segments)
	inst.material_override = mat
	inst.transform = Transform3D(basis, (from + to) * 0.5)
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.visibility_range_end = 26.0 if detail else 140.0
	inst.visibility_range_end_margin = 12.0
	parent.add_child(inst)
	return inst


## 使用 Blender 导出的单位长度（Y ∈ [-0.5, +0.5]，+Y 为近端 from、-Y 为远端 to）雕刻手臂网格。
## flip：网格的 +Y 其实朝远端时（第一人称袖子就是这种约定）传 true，绕自身 X 轴转 180°。
func _arm_mesh_seg(parent: Node3D, from: Vector3, to: Vector3, mesh: Mesh,
		mat: Material, girth := 1.0, flip := false, use_surfaces := false) -> MeshInstance3D:
	var dir := to - from
	var seg_len := dir.length()
	if seg_len < 0.001 or mesh == null:
		return null
	var up := Vector3.UP
	if absf(dir.normalized().dot(up)) > 0.98:
		up = Vector3.RIGHT
	var basis := (Basis.looking_at(dir, up) * Basis(Vector3.RIGHT, PI * 0.5)).scaled_local(
		Vector3(girth, seg_len, girth))
	if flip:
		basis = basis * Basis(Vector3.RIGHT, PI)
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	if use_surfaces:
		_override_boss_surfaces(inst)
	else:
		inst.material_override = mat
	inst.transform = Transform3D(basis, (from + to) * 0.5)
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	inst.visibility_range_end = 140.0
	inst.visibility_range_end_margin = 12.0
	parent.add_child(inst)
	return inst


## 沿肢体轴向的一块薄板（上臂甲）：盒子长轴 Z 对齐 from→to。
func _limb_box(parent: Node3D, from: Vector3, to: Vector3, cross_size: float,
		mat: Material, detail: bool = false) -> MeshInstance3D:
	var dir := to - from
	var seg_len := dir.length()
	if seg_len < 0.001:
		return null
	var up := Vector3.UP
	if absf(dir.normalized().dot(up)) > 0.98:
		up = Vector3.RIGHT
	var size := Vector3(cross_size, cross_size, seg_len)
	var inst := MeshInstance3D.new()
	inst.mesh = _cached_box(size)
	inst.material_override = mat
	inst.transform = Transform3D(Basis.looking_at(dir, up), (from + to) * 0.5)
	_apply_enemy_lod(inst, size, detail)
	parent.add_child(inst)
	return inst


## 敌人部件统一的渲染降级：
## · 远处整体淡出（低档 90 米 / 均衡 120 米 / 高档 140 米）；
## · 细节件（弹匣袋、护目带、手指、护膝小块…）只在 26 米内画——这就是远距离 LOD。
##   26 米外它们各自不到两个像素，却各要过一次视锥剔除 + 一次绘制；
##   砍掉后远处敌人只剩十几个"剪影件"（头/盔/躯干/背心/四肢/枪），
##   面数从约 1600 掉到约 900。戴夜视/热成像时不隐藏——
##   那是玩家花钱买的远距离侦察能力，藏了模型等于把设备废掉。
func _update_visual_lod(dist_sq: float) -> void:
	if body_root == null:
		return
	# 80 米外不渲染模型；这是纯渲染距离 LOD，不再跟"玩家有没有看向自己"挂钩。
	var hide := dist_sq > 6400.0 and GameState.optic_device == ""
	if hide == _visual_hidden:
		# 缓存命中也要保证状态一致（_die 等路径直接改过 visible）。
		if body_root.visible == hide:
			body_root.visible = not hide
		return
	_visual_hidden = hide
	body_root.visible = not hide


func _apply_enemy_lod(mesh: MeshInstance3D, size: Vector3, detail: bool = false) -> void:
	# 可见距离跟着画质档走：低档 90 米、均衡 120 米、高档 140 米。
	# 90 米外敌人本就只剩几个像素，先淡出省下的是一整批小物件的绘制。
	var fade_end := 140.0
	if GameState.quality_is_low():
		fade_end = 90.0
	elif GameState.quality_level == 1:
		fade_end = 120.0
	mesh.visibility_range_end = fade_end
	mesh.visibility_range_end_margin = 12.0
	mesh.visibility_range_fade_mode = GeometryInstance3D.VISIBILITY_RANGE_FADE_SELF
	if detail:
		# 远距离 LOD：细节件 26 米外不画，也不进阴影 pass（12 米内淡出，不硬切）。
		mesh.visibility_range_end = minf(fade_end, 26.0)
		mesh.visibility_range_end_margin = 10.0
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		return
	var longest := maxf(size.x, maxf(size.y, size.z))
	# 枪械件、手、护甲小片贴身贴着躯干，投影本来就被躯干盖住；
	# 只有躯干/背心/骨盆/大腿/小腿这几件（最长边 ≥0.30）进阴影 pass，
	# 每个敌人 8 个投影件，剪影落到地上不缺腿也不多出一堆零碎。
	if longest < 0.30:
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


static func _cached_box(size: Vector3) -> BoxMesh:
	if _box_mesh_cache.has(size):
		return _box_mesh_cache[size]
	var box := BoxMesh.new()
	box.size = size
	_box_mesh_cache[size] = box
	return box


## 参数完全相同的材质只建一次；key 由调用方按兵种/颜色给出。
static func _cached_material(key: String, albedo: Color, metallic: float = 0.0,
		roughness: float = 0.85) -> StandardMaterial3D:
	if _mat_cache.has(key):
		return _mat_cache[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.metallic = metallic
	mat.roughness = roughness
	_mat_cache[key] = mat
	return mat


## ---- 程序化网格：倒角盒 / 胶囊 / 球 / 半球 / 楔形 / 弧壳 ----
## 全部按参数缓存。一个兵种只有一套尺寸，32 人共用同一份 ArrayMesh。

static func _cached_bevel(size: Vector3, bevel: float) -> ArrayMesh:
	var key := "%s|%.3f" % [str(size), bevel]
	if _bevel_mesh_cache.has(key):
		return _bevel_mesh_cache[key]
	var mesh := _build_bevel_mesh(size, bevel)
	_bevel_mesh_cache[key] = mesh
	return mesh


static func _cached_capsule(radius: float, height: float, radial: int,
		rings: int) -> CapsuleMesh:
	var key := "%.3f|%.3f|%d|%d" % [radius, height, radial, rings]
	if _capsule_mesh_cache.has(key):
		return _capsule_mesh_cache[key]
	var cap := CapsuleMesh.new()
	cap.radius = radius
	cap.height = maxf(height, radius * 2.0)
	cap.radial_segments = radial
	cap.rings = rings
	_capsule_mesh_cache[key] = cap
	return cap


static func _cached_taper(top_r: float, bottom_r: float, height: float,
		radial: int) -> CylinderMesh:
	var key := "%.3f|%.3f|%.3f|%d" % [top_r, bottom_r, height, radial]
	if _taper_mesh_cache.has(key):
		return _taper_mesh_cache[key]
	var cyl := CylinderMesh.new()
	cyl.top_radius = top_r
	cyl.bottom_radius = bottom_r
	cyl.height = height
	cyl.radial_segments = radial
	cyl.rings = 1
	_taper_mesh_cache[key] = cyl
	return cyl


static func _cached_sphere(radius: float, height: float, radial: int,
		rings: int) -> SphereMesh:
	var key := "%.3f|%.3f|%d|%d" % [radius, height, radial, rings]
	if _sphere_mesh_cache.has(key):
		return _sphere_mesh_cache[key]
	var sph := SphereMesh.new()
	sph.radius = radius
	sph.height = height
	sph.radial_segments = radial
	sph.rings = rings
	_sphere_mesh_cache[key] = sph
	return sph


static func _cached_dome(radius: float, height: float, radial: int,
		rings: int) -> ArrayMesh:
	var key := "%.3f|%.3f|%d|%d" % [radius, height, radial, rings]
	if _dome_mesh_cache.has(key):
		return _dome_mesh_cache[key]
	var mesh := _build_dome_mesh(radius, height, radial, rings)
	_dome_mesh_cache[key] = mesh
	return mesh


static func _cached_wedge(size: Vector3, taper: float) -> ArrayMesh:
	var key := "%s|%.3f" % [str(size), taper]
	if _wedge_mesh_cache.has(key):
		return _wedge_mesh_cache[key]
	var mesh := _build_wedge_mesh(size, taper)
	_wedge_mesh_cache[key] = mesh
	return mesh


## 三角面直接写进 SurfaceTool：法线按面算法（低模的硬折线），
## 绕序用"重心 - 内部点"判定后自动翻正。
## 注意 Godot 的正面是**顺时针**绕序，所以顶点按 (a, c, b) 写入：
## 反了的话近表面会被背面剔除，闭壳（头盔/胸甲）就会"看穿"到里面的头骨。
static func _add_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3,
		center: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-10:
		return
	if n.dot((a + b + c) / 3.0 - center) < 0.0:
		var tmp := b
		b = c
		c = tmp
		n = -n
	n = n.normalized()
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(c)
	st.set_normal(n)
	st.add_vertex(b)


## 已知绕序的三角形（弧壳用）：只算法线，不翻绕序，同样按顺时针写入。
static func _add_tri_raw(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-10:
		return
	n = n.normalized()
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(c)
	st.set_normal(n)
	st.add_vertex(b)


static func _add_quad(st: SurfaceTool, pts: Array, center: Vector3) -> void:
	_add_tri(st, pts[0], pts[1], pts[2], center)
	_add_tri(st, pts[0], pts[2], pts[3], center)


## 倒角盒：8 个角各切一刀，得到 6 个面 + 12 条棱斜面 + 8 个角片（44 个三角面）。
## 顶点规则：某个轴的面上的点在该轴保留满尺寸，另两轴各内缩 bevel。
static func _build_bevel_mesh(size: Vector3, bevel: float) -> ArrayMesh:
	var h := size * 0.5
	var b: float = maxf(0.001, minf(bevel, minf(h.x, minf(h.y, h.z)) * 0.85))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corner := func(c: Vector3, axis: int) -> Vector3:
		var p := Vector3(c.x * h.x, c.y * h.y, c.z * h.z)
		for i in 3:
			if i != axis:
				p[i] = c[i] * (h[i] - b)
		return p
	var signs := [-1.0, 1.0]
	# 6 个面
	for axis in 3:
		var u := (axis + 1) % 3
		var v := (axis + 2) % 3
		for s: float in signs:
			var quad: Array = []
			for k in 4:
				var c := Vector3.ZERO
				c[axis] = s
				c[u] = -1.0 if (k == 0 or k == 3) else 1.0
				c[v] = -1.0 if k < 2 else 1.0
				quad.append(corner.call(c, axis))
			_add_quad(st, quad, Vector3.ZERO)
	# 12 条棱斜面
	for pair: Array in [[0, 1], [0, 2], [1, 2]]:
		var a: int = pair[0]
		var bb: int = pair[1]
		var t := 3 - a - bb
		for sa: float in signs:
			for sb: float in signs:
				var c1 := Vector3.ZERO
				var c2 := Vector3.ZERO
				c1[a] = sa
				c1[bb] = sb
				c1[t] = -1.0
				c2[a] = sa
				c2[bb] = sb
				c2[t] = 1.0
				_add_quad(st, [corner.call(c1, a), corner.call(c2, a),
					corner.call(c2, bb), corner.call(c1, bb)], Vector3.ZERO)
	# 8 个角片
	for sx: float in signs:
		for sy: float in signs:
			for sz: float in signs:
				var c := Vector3(sx, sy, sz)
				_add_tri(st, corner.call(c, 0), corner.call(c, 1), corner.call(c, 2),
					Vector3.ZERO)
	return st.commit()


## 半球壳：赤道一圈到顶点的椭圆面 + 底面封片。头盔/肩甲/膝甲都是它。
static func _build_dome_mesh(radius: float, height: float, radial: int,
		rings: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var center := Vector3(0, height * 0.35, 0)
	var rows: Array = []
	for r in maxi(rings, 1):
		var theta := float(r) / float(maxi(rings, 1)) * PI * 0.5
		var y := height * sin(theta)
		var rr := radius * cos(theta)
		var row: Array = []
		for i in radial:
			var a := float(i) / float(radial) * TAU
			row.append(Vector3(rr * sin(a), y, rr * cos(a)))
		rows.append(row)
	for r in rows.size() - 1:
		for i in radial:
			var j := (i + 1) % radial
			_add_quad(st, [rows[r][i], rows[r][j], rows[r + 1][j], rows[r + 1][i]], center)
	var tip := Vector3(0, height, 0)
	var last: Array = rows[rows.size() - 1]
	for i in radial:
		_add_tri(st, last[i], last[(i + 1) % radial], tip, center)
	# 底面：从赤道圆心铺一圈，背面看不会透。
	var hub := Vector3.ZERO
	var first: Array = rows[0]
	for i in radial:
		_add_tri(st, first[i], first[(i + 1) % radial], hub, center)
	return st.commit()


## 楔形盒：后缘满高、前缘压低（taper），做靴子。
static func _build_wedge_mesh(size: Vector3, taper: float) -> ArrayMesh:
	var h := size * 0.5
	var top_front := h.y - taper
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v := [
		Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z),
		Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z),
		Vector3(-h.x, h.y, h.z), Vector3(h.x, h.y, h.z),
		Vector3(h.x, top_front, -h.z), Vector3(-h.x, top_front, -h.z),
	]
	for q: Array in [[0, 1, 2, 3], [4, 5, 6, 7], [0, 1, 5, 4],
			[1, 2, 6, 5], [2, 3, 7, 6], [3, 0, 4, 7]]:
		_add_quad(st, [v[q[0]], v[q[1]], v[q[2]], v[q[3]]], Vector3.ZERO)
	return st.commit()


static func _cached_plate(radius: float, half_angle: float, height: float,
		thickness: float) -> ArrayMesh:
	var key := "%.3f|%.3f|%.3f|%.3f" % [radius, half_angle, height, thickness]
	if _plate_mesh_cache.has(key):
		return _plate_mesh_cache[key]
	var mesh := _build_plate_mesh(radius, half_angle, height, thickness)
	_plate_mesh_cache[key] = mesh
	return mesh


## 弧面薄壳：±half_angle 弧度的一圈壳（开口朝 -Z），内外两层 + 上下缘 + 两端面。
## 胸甲贴着背心、大腿甲贴着大腿，都是"贴合曲面的薄板"，不再是浮空的方块。
static func _build_plate_mesh(radius: float, half_angle: float, height: float,
		thickness: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var ri := maxf(radius - thickness, radius * 0.5)
	var y0 := -height * 0.5
	var y1 := height * 0.5
	var segs := 5
	for i in segs:
		var a0 := -half_angle + 2.0 * half_angle * float(i) / float(segs)
		var a1 := -half_angle + 2.0 * half_angle * float(i + 1) / float(segs)
		var o00 := Vector3(radius * sin(a0), y0, -radius * cos(a0))
		var o01 := Vector3(radius * sin(a0), y1, -radius * cos(a0))
		var o10 := Vector3(radius * sin(a1), y0, -radius * cos(a1))
		var o11 := Vector3(radius * sin(a1), y1, -radius * cos(a1))
		var i00 := Vector3(ri * sin(a0), y0, -ri * cos(a0))
		var i01 := Vector3(ri * sin(a0), y1, -ri * cos(a0))
		var i10 := Vector3(ri * sin(a1), y0, -ri * cos(a1))
		var i11 := Vector3(ri * sin(a1), y1, -ri * cos(a1))
		# 外弧（法线朝外）
		_add_tri_raw(st, o00, o01, o11)
		_add_tri_raw(st, o00, o11, o10)
		# 内弧（法线朝内）
		_add_tri_raw(st, i00, i10, i11)
		_add_tri_raw(st, i00, i11, i01)
		# 上缘 +Y / 下缘 -Y
		_add_tri_raw(st, o01, i01, i11)
		_add_tri_raw(st, o01, i11, o11)
		_add_tri_raw(st, o00, i10, i00)
		_add_tri_raw(st, o00, o10, i10)
	# 两端面的绕序靠"内部参考点"判定：参考点取壳顶正中线内侧。
	var ref := Vector3(0, 0, -(radius - thickness * 0.5))
	var a_end := half_angle
	var a_beg := -half_angle
	_add_quad(st, [
		Vector3(radius * sin(a_beg), y0, -radius * cos(a_beg)),
		Vector3(radius * sin(a_beg), y1, -radius * cos(a_beg)),
		Vector3(ri * sin(a_beg), y1, -ri * cos(a_beg)),
		Vector3(ri * sin(a_beg), y0, -ri * cos(a_beg))], ref)
	_add_quad(st, [
		Vector3(radius * sin(a_end), y0, -radius * cos(a_end)),
		Vector3(ri * sin(a_end), y0, -ri * cos(a_end)),
		Vector3(ri * sin(a_end), y1, -ri * cos(a_end)),
		Vector3(radius * sin(a_end), y1, -radius * cos(a_end))], ref)
	return st.commit()


## 枪口焰：网格与材质每发都一模一样，做成静态共享。以前每发都新建一个
## SphereMesh + StandardMaterial3D，32 个敌人对射时是每秒上百次无谓分配。
## 只有 MeshInstance3D 本身必须新建——它要靠 Tween 缩放后自毁。
static var _flash_mesh: SphereMesh
static var _flash_mat: StandardMaterial3D


func _muzzle_flash() -> void:
	if _flash_mesh == null:
		_flash_mesh = SphereMesh.new()
		_flash_mesh.radius = 0.055
		_flash_mesh.height = 0.11
	if _flash_mat == null:
		_flash_mat = StandardMaterial3D.new()
		_flash_mat.albedo_color = Color(1.0, 0.78, 0.3)
		_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_flash_mat.emission_enabled = true
		_flash_mat.emission = Color(1.0, 0.65, 0.2)
		_flash_mat.emission_energy_multiplier = 5.0
	var flash := MeshInstance3D.new()
	flash.mesh = _flash_mesh
	flash.material_override = _flash_mat
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 挂在枪口 Marker 下，探头/侧身/枪身俯仰都会自动跟随；模型缺失时退回旧位置。
	if _muzzle_marker != null:
		flash.position = Vector3.ZERO
		_muzzle_marker.add_child(flash)
	else:
		flash.position = Vector3(0.3, 1.12, -0.62)
		add_child(flash)
	var tween := create_tween()
	tween.tween_property(flash, "scale", Vector3.ZERO, 0.055)
	tween.tween_callback(flash.queue_free)


func _predicted_player_pos() -> Vector3:
	# 追击预判：按目标当前速度提前 0.4 秒取点。
	var body := _live_target_body()
	if body == null:
		return last_seen_pos
	var v := _target_velocity()
	var p := body.global_position + Vector3(v.x, 0.0, v.z) * 0.4
	p.y = 0.1
	return p


func _move_to(target: Vector3, speed: float, delta: float, face_override = null) -> void:
	# 腿被打残后只能拖着重伤的身子走：半档 ×0.75，归零 ×0.5。
	speed *= limb_speed_mult()
	# 蹲着挪：压低身位换来的是慢，玩家能一眼看出"他在蹲着走"。
	speed *= lerpf(1.0, CROUCH_SPEED_MULT, _crouch)
	# 队友刚倒下时短暂加速，尽快重新占位。
	if _death_react_timer > 0.0:
		speed *= 1.3
	_nav_want_speed = speed
	# 目标几乎没变就不重新寻路：Godot 的 set_target_position 每次都会重算路径，
	# 15 个敌人每个物理帧都请求一次是最大的 CPU 黑洞之一。
	if _nav_target == Vector3.INF or _nav_target.distance_to(target) > 0.9:
		agent.target_position = target
		_nav_target = target

	var next := agent.get_next_path_position()
	var climb_dy := next.y - global_position.y
	var dir := next - global_position
	dir.y = 0.0

	if dir.length() > 0.15:
		var wish := dir.normalized()
		# 卡墙脱困：朝侧向偏一大截，绕开顶着的墙角/家具，而不是继续往里推。
		if _unstick_timer > 0.0:
			wish = (wish * 0.35 + _unstick_dir * 0.65).normalized()
		velocity.x = move_toward(velocity.x, wish.x * speed, speed * 10.0 * delta)
		velocity.z = move_toward(velocity.z, wish.z * speed, speed * 10.0 * delta)
		# 交战时保持朝敌，移动中也能随时开火；后撤时用 face_override 锁定玩家。
		if face_override != null:
			_face_toward(face_override, delta)
		elif state == State.COMBAT and player != null:
			_face_toward(_aim_pos(), delta)
		else:
			_face_toward(next, delta)
		# 交战时保持朝敌，移动中也能随时开火；后撤时用 face_override 锁定玩家。
		if face_override != null:
			_face_toward(face_override, delta)
		elif state == State.COMBAT and player != null:
			_face_toward(_aim_pos(), delta)
		else:
			_face_toward(next, delta)
	else:
		velocity.x = move_toward(velocity.x, 0.0, speed * 12.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, speed * 12.0 * delta)

	_apply_gravity(delta)
	# 导航路径的下一段在上一楼时给一点向上速度，让身体真的沿坡道/楼梯走上去；
	# 单纯把 dir.y 归零会让 AI 在梯口原地踏步。
	if climb_dy > 0.35:
		velocity.y = maxf(velocity.y, minf(climb_dy * 4.0, 3.0))
	if is_on_floor():
		_try_step_up(dir)
	_sanitize_body_motion()
	move_and_slide()
	_check_stuck(delta)


func _stand_still(delta: float) -> void:
	velocity.x = move_toward(velocity.x, 0.0, 18.0 * delta)
	velocity.z = move_toward(velocity.z, 0.0, 18.0 * delta)
	_apply_gravity(delta)
	_sanitize_body_motion()
	move_and_slide()


## 3D 脚步声：按移动速度触发，比玩家轻一档；多人同时走由 Sfx 的播放器池并行播放。
func _update_enemy_footsteps(delta: float) -> void:
	var flat := Vector2(velocity.x, velocity.z).length()
	if flat < 1.0 or not is_on_floor():
		_step_timer = 0.0
		return
	_step_timer -= delta * (flat / maxf(patrol_speed, 1.0))
	if _step_timer <= 0.0:
		_step_timer = 0.34 if flat >= combat_speed else 0.46
		Sfx.play_at("step", global_position, -5.0, randf_range(0.82, 1.02))


func _apply_gravity(delta: float) -> void:
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = 0.0


func _check_stuck(delta: float) -> void:
	# 只有"想走却走不动"才算卡住：站定对射时速度本来就该归零，
	# 旧版把它也计成卡住，于是对射中会莫名切巡逻点，真正的卡墙反而没人管。
	var speed := Vector2(velocity.x, velocity.z).length()
	if _nav_want_speed > 0.6 and speed < 0.6:
		_stuck_timer += delta
		if _stuck_timer >= 0.6:
			_stuck_timer = 0.0
			_break_free()
	else:
		_stuck_timer = 0.0


## 脱困：强制重新寻路 + 朝侧向让一步。
## _move_to 对 1 米内的目标做去重，卡在墙角时目标没变就永远不会重算路径，
## 结果是对着墙一直推。这里把缓存作废，并在接下来 0.45 秒里斜着走。
func _break_free() -> void:
	_nav_target = Vector3.INF
	var side := 1.0 if (get_instance_id() % 2) == 0 else -1.0
	var lateral := global_basis.x * side
	lateral.y = 0.0
	if lateral.length() < 0.1:
		lateral = Vector3(1.0, 0.0, 0.0)
	_unstick_dir = lateral.normalized()
	_unstick_timer = 0.45
	# 多半是掩体点落在不可达的地方，顺手重挑一次，别一直往那个点撞。
	if state == State.COMBAT:
		_cover_timer = 0.0
	elif not patrol_points.is_empty():
		# 巡逻点走不到（被家具堵死/在楼里）：换下一个，别在原地推墙。
		patrol_index = (patrol_index + 1) % patrol_points.size()


func _face_toward(target: Vector3, delta: float) -> void:
	var flat := Vector3(target.x - global_position.x, 0, target.z - global_position.z)
	if flat.length() < 0.05:
		return
	var desired_yaw := atan2(-flat.x, -flat.z)
	# 蹲着转身慢三成：低姿态下脚步挪得慢，也不会瞬间把半个身子甩出去。
	rotation.y = lerp_angle(rotation.y, desired_yaw,
		delta * 8.0 * lerpf(1.0, CROUCH_TURN_MULT, _crouch))


func get_loadout() -> Loadout:
	return loadout


## 当前蹲姿 0..1。命中部位判定（weapon_controller._hit_part / Loadout.resolve_part）
## 在目标有这个方法时，会把命中高度按这个比例换算回站立位置——
## 所以蹲着被打中脑袋仍然判 head，"蹲着还能打头"是因为人真的矮了 0.35 米，
## 而不是因为部位表还按站姿算。部位名和分层（head/torso/legs/arms）一个字都没改。
func get_crouch() -> float:
	return _crouch


## 0 = 完好，0.5 = 掉到一半以下，1.0 = 归零。和玩家同一套档位。
func limb_severity(value: float) -> float:
	if value <= 0.0:
		return 1.0
	if value <= LIMB_MAX * 0.5:
		return 0.5
	return 0.0


## 扣肢体血：按伤害折算。护甲挡下的命中 amount 为 0，不会扣。
func damage_limb(kind: String, amount: float) -> void:
	if amount <= 0.0:
		return
	var loss := amount * LIMB_HIT_SCALE
	if kind == "arm":
		limb_arm = maxf(0.0, limb_arm - loss)
	elif kind == "leg":
		limb_leg = maxf(0.0, limb_leg - loss)


## 腿伤带来的移速倍率：单独成函数方便 smoke 断言。
func limb_speed_mult() -> float:
	return lerpf(1.0, LIMB_LEG_SPEED_MULT, limb_severity(limb_leg))


# ---- 伤情：失血 / 自行包扎 / 医疗兵救治 ----


## 中弹后开始流血。伤害越高流得越快，但夹在 1.5~3 HP/秒之间：
## 不会像玩家那样一枪把血甩空，也不会轻到可以无视。同一处伤口被连打几枪按最重的算。
func _start_bleeding(amount: float) -> void:
	var dps := clampf(amount * BLEED_DPS_PER_DAMAGE, BLEED_DPS_MIN, BLEED_DPS_MAX)
	bleeding = true
	_bleed_dps = maxf(_bleed_dps, dps)
	# 正在包扎的伤口又挨了一枪：这次读条作废，等下一次静默窗口。
	_bandage_timer = 0.0
	_bandage_playing = false


## 失血推进：每帧按 _bleed_dps 掉血，掉到 0 就地阵亡（调用方随后判 DEAD 早退）。
func _tick_bleeding(delta: float) -> void:
	if not bleeding or state == State.DEAD or delta <= 0.0:
		return
	health -= _bleed_dps * delta
	if health <= 0.0:
		health = 0.0
		bleeding = false
		_die()


## 止血：自行包扎完成或医疗兵救治后调用。
func stop_bleeding() -> void:
	bleeding = false
	_bleed_dps = 0.0


## 自行包扎：脱离交火 BANDAGE_QUIET_TIME 秒后开始，站桩 BANDAGE_TIME 秒，
## 中途再挨一枪就归零重来。返回 true 表示本帧被包扎占用（不移动、不开火、不跑战术）。
func _tick_bandage(delta: float) -> bool:
	if not bleeding or state == State.DEAD:
		return false
	if _now() - _last_combat_time < BANDAGE_QUIET_TIME:
		return false
	if _bandage_timer <= 0.0:
		# 撕开急救包：复用换弹音效，近距离能听出"有人在处理伤口"。
		_bandage_timer = BANDAGE_TIME
		Sfx.play_at("reload_in", global_position, -4.0, randf_range(0.92, 1.06))
	_bandage_timer = maxf(0.0, _bandage_timer - delta)
	_bandage_playing = _bandage_timer > 0.0
	_stand_still(delta)
	if _bandage_timer <= 0.0:
		stop_bleeding()
	return true


## 医疗兵：8 米内找"血掉到 60% 以下或正在流血"的友军，跑过去贴脸读条 4 秒，
## 读完给对方回 35% 最大血并止血；读条期间不开火、不移动。只有医疗兵会救人。
## 返回 true 表示这一帧被医疗行为接管。
func _tick_medic(delta: float) -> bool:
	if kind != "medic" or state == State.DEAD:
		return false
	# 目标死了/治好了/跑太远就放弃，重新找人。
	if _medic_target != null:
		var lost := not is_instance_valid(_medic_target) or _medic_target.is_dead() \
			or not _needs_heal(_medic_target) \
			or global_position.distance_to(_medic_target.global_position) > MEDIC_SCAN_RADIUS * 1.75
		if lost:
			_medic_target = null
			_medic_cast = 0.0
	if _medic_target == null:
		_medic_scan = maxf(0.0, _medic_scan - delta)
		if _medic_scan > 0.0:
			return false
		# 找人不必每帧：0.5 秒一次，8 人小队的开销可以忽略。
		_medic_scan = 0.5
		_medic_target = _find_patient()
		_medic_cast = 0.0
		if _medic_target == null:
			return false
	var patient: EnemyAgent = _medic_target
	var target_pos := patient.global_position
	var dist := global_position.distance_to(target_pos)
	# 读条中：站桩、面向伤员，读完结算。
	if _medic_cast > 0.0:
		if dist > MEDIC_HEAL_RANGE * 1.5:
			# 伤员被打退/跑开了：读条作废，追上去重来。
			_medic_cast = 0.0
		else:
			_stand_still(delta)
			_face_toward(target_pos, delta)
			_medic_cast = maxf(0.0, _medic_cast - delta)
			if _medic_cast <= 0.0:
				_finish_medic_heal(patient)
			return true
	# 还没贴上去：跑过去。医疗兵背着急救包，不会边跑边打。
	if dist > MEDIC_HEAL_RANGE:
		_move_to(target_pos, combat_speed, delta)
		return true
	# 到点了：两个人都得在掩体后（或至少不在玩家视野里）才开工。
	if _medic_safe_spot() and patient._medic_safe_spot():
		_medic_cast = MEDIC_HEAL_TIME
		_stand_still(delta)
		_face_toward(target_pos, delta)
		Sfx.play_at("reload_in", global_position, -4.0, randf_range(0.95, 1.08))
		return true
	# 暴露在枪口下：先贴着伤员蹲住，等掩体/视野条件满足再读条。
	_stand_still(delta)
	_face_toward(target_pos, delta)
	return true


## 找最近的伤员：8 米内、血低于 60% 或正在流血的友军。没有就返回 null。
func _find_patient() -> EnemyAgent:
	var best: EnemyAgent = null
	var best_dist := MEDIC_SCAN_RADIUS
	var mates: Array = []
	if squad != null:
		mates = squad.enemies
	else:
		for node in get_tree().get_nodes_in_group("enemies"):
			mates.append(node)
	for node in mates:
		if node == null or not is_instance_valid(node):
			continue
		var other := node as EnemyAgent
		if other == null or other == self or other.is_dead():
			continue
		if not _needs_heal(other):
			continue
		if other.state != State.COMBAT and other.state != State.SEARCH \
				and other.state != State.INVESTIGATE and other.state != State.PATROL:
			continue
		var d := global_position.distance_to(other.global_position)
		if d > best_dist:
			continue
		best = other
		best_dist = d
	return best


## 医疗兵眼里"需要救治"的人：血掉到 60% 以下，或者正在流血。
func _needs_heal(other: EnemyAgent) -> bool:
	if other.state == State.DEAD:
		return false
	if other.bleeding:
		return true
	return other.health < other.max_health * MEDIC_INJURY_RATIO


## 医疗兵眼里"能开工的位置"：贴着掩体，或者至少还没进玩家视野。
## 两个人都满足才开始读条——蹲在开阔地救人是给对面送双杀。
func _medic_safe_spot() -> bool:
	if _at_cover_physical or (has_cover and global_position.distance_to(cover_target) < 1.8):
		return true
	return not can_see_player


## 读条完成：给伤员回 35% 最大血并止血。伤员这一瞬间已经死了就作废。
func _finish_medic_heal(patient: EnemyAgent) -> void:
	_medic_cast = 0.0
	_medic_target = null
	if patient == null or not is_instance_valid(patient) or patient.is_dead():
		return
	patient.apply_medic_heal(patient.max_health * MEDIC_HEAL_RATIO)
	Sfx.play_at("reload_in", global_position, -6.0, randf_range(1.05, 1.15))


## 被医疗兵救治：回血并止血。只有医疗兵会调到这里，别的兵种只能自救。
func apply_medic_heal(amount: float) -> void:
	if state == State.DEAD:
		return
	health = minf(max_health, health + maxf(amount, 0.0))
	stop_bleeding()
	_bandage_timer = 0.0
	_bandage_playing = false


func take_hit(amount: float, part: String, hit_dir: Vector3 = Vector3.ZERO) -> void:
	# 客户端只负责开枪判定：伤害交给主机，避免两边各算一次血量。
	if Net.online() and Net.is_client():
		if net_index >= 0:
			rpc_id(1, "_net_request_hit", net_index, amount, part)
		return
	var mult := 1.0
	match part:
		"head":
			mult = 2.5
		"legs":
			mult = 0.65
			damage_limb("leg", amount)
		"arms":
			mult = 0.75
			damage_limb("arm", amount)
	# 护甲挡下时 amount=0 也会走到这里，同样算被火力覆盖，刻意的。
	add_suppression(45.0 + amount * 0.4,
		player.global_position if player != null else Vector3.ZERO)
	take_damage(amount * mult, hit_dir)


## hit_dir 是可选参数：现有 weapon_controller 只传两个参数，
## 不传时退回敌人朝向，保证弹道方向缺失也不会让碎块原地炸开。
func take_damage(amount: float, hit_dir: Vector3 = Vector3.ZERO) -> void:
	if state == State.DEAD:
		return
	# 记录最后一击，_die() 据此决定碎块飞散方向和力度。
	_last_hit_damage = amount
	_last_hit_dir = hit_dir
	# 受击冲量：动画层给躯干一个初速度，再靠阻尼弹簧晃回原位。
	# 只影响姿态，不动弹道/伤害/寻路——手臂和枪不在骨架里，这里碰不到它们。
	if motion != null and amount > 0.0:
		var dir_local := Vector3(0.0, 0.0, 1.0)
		if hit_dir.length_squared() > 0.0001:
			# 子弹飞的方向换成角色局部方向：+Z 是被从背后打，+X 是被从右侧打。
			dir_local = global_transform.basis.inverse() * hit_dir.normalized()
		motion.add_hit(dir_local, clampf(amount * 0.004, 0.15, 1.0))
	health -= amount
	# 交火戳：挨打就算交火，自行包扎的 6 秒静默窗口从这里重新计时。
	_last_combat_time = _now()
	if amount > 0.0 and health > 0.0:
		# 中弹立刻流血，同时把正在进行的包扎打断——伤口重新裂开，计时归零。
		_start_bleeding(amount)
	# 召唤读条期间的伤害累计：挨够就打断这次召唤（迫击炮/导弹 AoE 也走这里）。
	if _summon_cast > 0.0 and health > 0.0:
		_summon_cast_damage += amount
		if _summon_cast_damage >= max_health * SUMMON_CAST_INTERRUPT_RATIO:
			_interrupt_summon()
	alertness = 100.0
	if health <= 0.0:
		_die()
	else:
		if player:
			last_seen_pos = player.global_position
			# 时间戳必须是"现在"：写成 now-1.0 时，刚被打的人可能只有 1 秒记忆，
			# 一梭子打完他已经回巡逻了。中弹应该立刻跳进调查/交战。
			last_seen_time = _now()
			_goap_timer = 0.0
			_react_timer = 0.0
			if state == State.PATROL or state == State.SEARCH:
				state = State.INVESTIGATE
		if squad:
			squad.report_contact(global_position, last_seen_pos)


## 客户端命中请求。主机本地 is_client() 为假，所以 take_hit 不会再转成 RPC。
@rpc("any_peer", "call_remote", "reliable")
func _net_request_hit(index: int, amount: float, part: String) -> void:
	if not multiplayer.is_server():
		return
	if squad == null or index < 0 or index >= squad.enemies.size():
		return
	var target = squad.enemies[index]
	if not is_instance_valid(target) or target.is_dead():
		return
	target.take_hit(amount, part)


## 主机宣布敌人死亡。客户端只播死亡表现，不跑 AI。
@rpc("authority", "call_remote", "reliable")
func _net_die() -> void:
	if multiplayer.is_server() or _net_dying or state == State.DEAD:
		return
	_net_dying = true
	health = 0.0
	_die()


## 死亡竞赛敌人装备掉落率：固定 8%，不提供任何调参入口。
const DM_LOOT_CHANCE := 0.08


## 阵亡掉落：一把对应兵种的枪 + 两个弹匣的配套弹药，玩家按 F 拾取。
## 死亡竞赛改为"少量散装弹保底 + 极低概率掉枪"，避免玩家无限补给。
## 主机和客户端各自在本地生成同样的箱子；拾取只进各自背包，不需要再发 RPC。
func _drop_loot() -> void:
	if _loot_dropped:
		return
	_loot_dropped = true
	var loot: Dictionary = EnemyTypes.loot_for_kind(kind)
	# 掉落的弹药箱统一显示/入库为真实弹种 id，不再出现旧 id 的第二堆。
	var ammo_id := Items.canonical_ammo_id(String(loot.get("ammo", "")))
	if GameState.is_deathmatch():
		# 散装弹总是掉一点，但只够半梭到一梭，远少于普通模式的两个弹匣。
		_spawn_loot_box(ammo_id, maxi(3, int(mag_size * 0.5)), 0.0)
		var roll := randf()
		if net_index >= 0:
			# 联机两端必须得到同一个判定，用世界种子和敌人下标做确定性随机。
			roll = fposmod(float(Net.world_seed % 997) * 0.0137 + float(net_index) * 0.37, 1.0)
		if roll < DM_LOOT_CHANCE:
			_spawn_loot_box(String(loot.get("weapon", "")), 1, -0.45)
		return
	_spawn_loot_box(String(loot.get("weapon", "")), 1, -0.45)
	_spawn_loot_box(ammo_id, maxi(mag_size, 1) * 2, 0.45)


func _spawn_loot_box(id: String, amount: int, side: float) -> void:
	if id == "" or amount <= 0:
		return
	var name_text := id
	var weapon := WeaponDefs.by_id(id)
	if weapon != null:
		name_text = weapon.display_name
	else:
		var ammo := Items.ammo(id)
		if not ammo.is_empty():
			name_text = String(ammo.get("name", id))
	var drop: Node = DroppedItemScript.new()
	drop.call("setup", id, name_text, amount)
	var world := get_tree().current_scene
	if world == null:
		world = get_parent()
	if world == null:
		drop.free()
		return
	world.add_child(drop)
	if drop is Node3D:
		(drop as Node3D).global_position = global_position + Vector3(side, 0.02, 0.0)


func _die() -> void:
	# 先收掉后台决策任务，避免节点退场时 WorkerThreadPool 里留下没人 join 的任务。
	_wait_ai_jobs()
	# 主机负责广播；客户端本地 _die() 不是 server，不会回环。
	if Net.online() and multiplayer.is_server():
		rpc("_net_die")
	state = State.DEAD
	health = 0.0
	# 死了就不再流血，也别留着救治目标/读条状态挂在别人身上。
	bleeding = false
	_bleed_dps = 0.0
	_bandage_timer = 0.0
	_bandage_playing = false
	_medic_target = null
	_medic_cast = 0.0
	collision_layer = 0
	collision_mask = 0
	_drop_loot()
	# 死亡演出分两段：先用 0.45 秒把骨架塌下去（跪倒 + 躯干前垂），再拆碎块。
	# Ragdoll 读的是各部件「当下」的世界变换，所以碎块是从倒地姿态散开的，
	# 不会像旧版那样站着瞬间炸成一堆方块。
	_death_anim_t = 0.0
	_death_anim_on = rig != null and motion != null
	if _death_anim_on:
		rig.set_death_collapse(0.0)
	else:
		# 没有骨架（极端情况）：保持旧行为，立刻拆碎块。
		_spawn_death_ragdoll()
	if squad:
		squad.on_enemy_died(self)
	# 只有主机结算：客户端的 _die() 是收到广播后本地播放死亡，重复计数会双倍给钱。
	if multiplayer.is_server() and not has_meta("campaign_ally_kill"):
		# 每日任务「清空召唤支援」：Boss 二阶段召来的兵带 support_of 血统标记，
		# 普通兵没有这个 meta，所以不会混进来。
		if has_meta("support_of"):
			GameState.daily.report("boss_adds", 1, GameState._daily_ctx())
		GameState.on_enemy_killed(kind, global_position, int(get_instance_id()))


## 死亡倒地过渡：0→1 用 DEATH_COLLAPSE_TIME 秒走完，走完才把模型拆成碎块。
## 每帧只写骨姿态，不分配节点、不碰物理。
func _tick_death_pose(delta: float) -> void:
	if not _death_anim_on:
		return
	_death_anim_t = minf(1.0, _death_anim_t + delta / DEATH_COLLAPSE_TIME)
	if rig != null:
		rig.set_death_collapse(_death_anim_t)
	if _death_anim_t >= 1.0:
		_death_anim_on = false
		_spawn_death_ragdoll()


## 把模型按「当前（已倒地）姿态」拆成刚体碎块。
## 模型没有骨骼，做不了骨骼布娃娃；碎块读的是各部件的 global_transform，
## 所以倒地的朝向、下垂的头会原样带进碎块里。
func _spawn_death_ragdoll() -> void:
	if body_root == null:
		return
	var fly_dir: Vector3 = -global_basis.z
	if _last_hit_dir.length_squared() > 0.0001:
		fly_dir = _last_hit_dir.normalized()
	# 冲量按"被子弹推一下"的量级给：AW50(100 伤害) → 1.2 m/s，普通步枪(34) → 0.4 m/s。
	# 大到 2~8 m/s 相当于被炮弹炸飞，8 秒存活的碎块能滑出二十多米。
	var strength: float = clampf(_last_hit_damage * 0.012, 0.3, 1.2)
	# 蒙皮人形不能拆碎块：Ragdoll 复制 MeshInstance3D 时既不带 Skeleton3D，
	# 也不带 surface override 材质（蒙皮 soldier_body.glb 的阵营色全靠它），
	# 抓到的就是"一整块绑定姿势的白模"在天上飞 —— 玩家看到的人一死就变白是这个。
	# 和 PlayerVisual.spawn_whole_body_ragdoll 同策略：蒙皮角色降级成整身刚体。
	if _has_skinned_body():
		_spawn_whole_body_corpse(fly_dir, strength)
		return
	var ragdoll: Ragdoll = Ragdoll.spawn(body_root, fly_dir, strength, get_parent())
	if ragdoll != null:
		# 碎块接管视觉，隐藏原模型；EnemyAgent 节点保留，squad 的阵亡统计不受影响。
		body_root.visible = false
	# 没有可用碎块（模型不在树里、全是空网格）时不做任何事：
	# 骨架已经停在倒地姿态上，不再像旧版那样转 90° 再往下怼 0.25 米（那一下会穿进地板）。


## 这具身体是不是蒙皮网格（有 Skeleton3D）。蒙皮只能走整身刚体，不能拆碎块。
func _has_skinned_body() -> bool:
	if rig == null:
		return false
	var skel: Skeleton3D = rig.skeleton
	return skel != null and is_instance_valid(skel) and skel.is_inside_tree()


## 蒙皮尸体的整身刚体：胶囊碰撞带着整具（已塌陷的）骨架翻滚，材质和蒙皮全部保留。
## 碎块版只复制网格，蒙皮角色用它就会丢骨架和 surface 材质，所以这里直接搬整棵树。
func _spawn_whole_body_corpse(fly_dir: Vector3, strength: float) -> void:
	var host: Node = get_parent()
	if host == null:
		return
	var body := RigidBody3D.new()
	body.name = "Corpse"
	# 碎块/尸体同层：彼此不碰撞，只和地面墙体（第 1 层）撞。
	body.collision_layer = 8
	body.collision_mask = 1
	body.mass = 78.0
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.34
	capsule.height = 1.6
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.86, 0.0)
	body.add_child(shape)
	host.add_child(body)
	body.global_transform = Transform3D(Basis(), global_position)
	var keep: Transform3D = body_root.global_transform
	body_root.reparent(body, false)
	body_root.global_transform = keep
	var push: Vector3 = fly_dir.normalized() if fly_dir.length_squared() > 0.0001 else -global_basis.z
	body.apply_central_impulse(push * strength * body.mass)
	body.angular_velocity = Vector3(randf_range(-0.4, 0.4), randf_range(-0.3, 0.3), randf_range(-0.9, 0.9))
	var timer := Timer.new()
	timer.wait_time = CORPSE_LIFETIME
	timer.one_shot = true
	body.add_child(timer)
	timer.timeout.connect(func() -> void:
		if is_instance_valid(body):
			body.queue_free())
	timer.start()


func _exit_tree() -> void:
	_wait_ai_jobs()


func is_dead() -> bool:
	return state == State.DEAD


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0
