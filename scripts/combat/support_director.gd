extends Node

## 烟雾软边贴图：和烟雾弹共用同一张（迫击炮以前是纯色方块）。
const SmokeTextureScript := preload("res://scripts/combat/smoke_texture.gd")
## 直升机的极简飞行模型（协调转弯 / 爬升 / 撤离弧线），见 heli_flight.gd。
const HeliFlightScript := preload("res://scripts/combat/heli_flight.gd")
## 直升机整条航线（进场 → 盘旋 → 离场）的连续积分模型，见 heli_pilot.gd。
const HeliPilotScript := preload("res://scripts/combat/heli_pilot.gd")
const JammerDeviceScript := preload("res://scripts/combat/jammer_device.gd")
const JammerFieldScript := preload("res://scripts/combat/jammer_field.gd")

## 呼叫式火力支援：标记弹落地 → 倒计时 → 落点打击。
##
## 七种支援，各有自己的标记弹（投掷物 Grenade.kind）：
##   marker_smoke    黄色烟标记 → 烟雾弹迫击炮（3 发，落点间距 12 米，9 米/35 秒封视野）
##   marker_ir       红外频闪标记 → 轻型导弹（单发大威力，落点更准）
##   marker_supply   绿色烟标记 → 物资增援（复用空投箱，掉一箱补给）
##   marker_heli     蓝色烟标记 → 直升机盘旋扫射（100 发无 AoE，炮手自动索敌）
##   marker_ir_recon 红外频闪标记 → 地面频闪器（10 秒窗口，18 米内人形亮标，出圈保留 3 秒）
##   marker_jammer   灰色方箱     → 信号干扰器（C-130 投箱展开，60 米内支援信标全部作废，可击毁）
##   marker_chaff    银白罐       → 铝箔烟雾（套导弹弹道，落地零伤害，18 米/55 秒，热像也看不透）
##
## 双方共用：玩家投标记弹；Boss 在阶段切换时直接调 request_support()。
## 打击弹体复用 Grenade(kind="impact")：伤害、遮挡减伤、碎块、AI 躲避全部沿用现成实现，
## 不再另写一套爆炸逻辑。

## 舱门炮手：舱门口这个人的命中盒，血量 100。
## 不画头顶血条：那条横条等于替玩家标出舱门位置，抬头就知道该打哪。
## 机体本身依然打不下来（docs/DESIGN_RULES.md：不要加击落直升机的玩法），
## 只有炮手会死；他被打死等于弹链打空，扫射循环立刻结束、直升机转离场。
class HeliGunner extends StaticBody3D:
	const MAX_HEALTH := 100.0

	var health := MAX_HEALTH

	func _ready() -> void:
		# 对空还击的识别标记：地面 AI 用组名找目标，不依赖节点层级。
		add_to_group("heli_gunners")
		# 敌人层（4）：玩家武器射线的 mask 是 1 | 4，训练靶也挂在这一层。
		collision_layer = 4
		collision_mask = 0
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		# 躯干 + 头 + 头盔合成一个盒子，不做部位判定：这个人只有「打中/没打中」。
		box.size = Vector3(0.52, 1.05, 0.52)
		shape.shape = box
		add_child(shape)

	func is_dead() -> bool:
		return health <= 0.0

	func health_ratio() -> float:
		return clampf(health / MAX_HEALTH, 0.0, 1.0)

	func take_damage(amount: float) -> void:
		if health <= 0.0:
			return
		health = maxf(0.0, health - amount)
		if health <= 0.0:
			# 死了就别再挡子弹，人一起收掉。
			set_deferred("collision_layer", 0)
			visible = false

	# 玩家武器的命中分支会先查 take_hit（走血雾 + flesh 特效），这里转成扣血。
	# 第三参是弹道方向，敌人用得上，炮手不需要，留着免得别的调用点传 3 个参数报错。
	func take_hit(amount: float, _part: String, _dir: Vector3 = Vector3.ZERO) -> void:
		take_damage(amount)


const MORTAR_DELAY := 4.5
const MORTAR_SHELLS := 3
const MORTAR_INTERVAL := 0.85
const MORTAR_SPREAD := 12.0
## 烟雾弹迫击炮：不再打杀伤弹，3 发烟雾弹只封视野。
## 平衡复核：14 米 / 60 秒等于白送一条永久掩体，收到 11 米 / 36 秒——
## 仍能封住一条街，但要算准时机，不能一路推进。
const MORTAR_SMOKE_RADIUS := 11.0
const MORTAR_SMOKE_LIFETIME := 36.0

## 导弹前摇 4.2 秒，落点是活的。
## 平衡复核：170 伤 / 24 米半径一发清场，收到 150 伤 / 18 米半径——
## 仍是全场最强的一发，但不能靠它隔着两栋楼把整波敌人抹掉。
const MISSILE_DELAY := 4.2
const MISSILE_DAMAGE := 150.0
const MISSILE_RADIUS := 18.0

const SUPPLY_DELAY := 5.5

const HELI_DELAY := 3.5
const HELI_ALTITUDE := 26.0
## 两名舱门炮手共用同一条 70 发弹链（谁先开火谁先吃弹），打光就离场。
## 平衡复核：100 发在 16 秒里把整片阵地犁一遍，收到 70 发，仍是压倒性的火力。
const HELI_ROUNDS := 70
## 每名炮手各自的射击节拍：0.16 秒一发 ≈ 375 rpm，比原来的 1000 rpm 慢一档。
## 两人同时有目标时合计约 750 rpm，仍然比单炮手密集，但单侧听感是"重机枪点射"。
const HELI_INTERVAL := 0.16
## 炮手散布：0.075 rad ≈ 4.3°。舱门机枪是架在安全带上的，本来就打不准；
## 80 米处落点散布半径 ≈ 6 米，对 0.8 米宽的人形要好几发才蹭到一发。
const HELI_SPREAD_RAD := 0.09
## 盘旋半径 15 米、持续上限 16 秒。
## 射速降下来之后 100 发共享弹链要十五六秒，8 秒会把弹链剩一半就赶人；
## 留到 20 秒是给"换弹链停顿 + 目标绕到另一侧"留余量，打完会提前走。
const HELI_ORBIT := 15.0
const HELI_MAX_TIME := 16.0
## 盘旋的切线速度（米/秒）。15 米半径配 9 m/s，协调转弯需要的坡度约 29°，
## 一圈 10.5 秒：既能看清侧飞姿态，又不至于机头掰得人晕。进场/离场都是从这个速度接续的。
const HELI_ORBIT_SPEED := 9.0
## 进场最长等待（秒）：从地图边外切进来、螺旋下降到盘旋圆上，实测 5~8 秒，
## 留到 20 秒只是兜底（比如落点贴着地图角，起点被推得很远）。
const HELI_APPROACH_MAX := 20.0
## 进场起点压在地图边界之外多远（沿「落点最近那条边」的外法线量）。
const HELI_ENTRY_MARGIN := 50.0
## 进场时起点比盘旋高度再高多少米：一路压下滑角切进来，不是贴地平移。
const HELI_APPROACH_CLIMB := 34.0
## 子弹破空声的判定半径（米）：从玩家身边多远擦过去才听得见那一声"啪"。
## 子弹破空声的判定半径（米）：从玩家身边多远擦过去才听得见那一声"啪"。
## 原来 4.5 米太窄，26 米高空的曳光弹几乎永远擦不到耳朵；7 米才听得见"头顶在打枪"。
const HELI_WHIZ_RADIUS := 7.0
## 机枪开火声：隔一发放一次（16 发/秒全放会糊成白噪音），音量交给 3D 衰减。
## 机枪开火声：每一发都放（枪声有自己的 3D 音源，见 _build_door_gun 里的 GunAudio）。
## 原来隔一发、音量 -2dB，26 米高空衰减完基本听不见，玩家只觉得"直升机在打人却没声音"。
const HELI_GUN_SOUND_EVERY := 1
## 离场飞离的水平距离。
const HELI_EXIT_DISTANCE := 150.0

## 炮手参数：单发伤害 = RPK 用基础弹（7.62×39 M43）打出的数值，
## 即 Items.CALIBERS 的 60 伤 × RPK 的 damage_scale 1.93 ≈ 115.8。
## 每发具体数值由 _heli_round_damage() 从 WeaponDefs 现取，这里的常量只是取不到表时的兜底。
## 每 0.3 秒重新索敌、按目标速度预测 0.15 秒。
const HELI_DAMAGE := 115.8
const HELI_AIM_INTERVAL := 0.3
const HELI_PREDICT := 0.15
## 视距 80 米：超出不索敌；还要在炮手射界内、且枪口到目标有视线才开火。
const HELI_RANGE := 70.0
## 弹头速度 850 m/s（5.56 出膛量级）。曳光飞行时间 = 枪口到弹着点距离 / 它。
const HELI_BULLET_SPEED := 850.0
## 换弹链：100 发分两条弹链打，打完一条停 0.8 秒，总时长仍压在 8 秒内。
const HELI_MAG := 35
const HELI_RELOAD_PAUSE := 0.9
## 弹着判定半径：无爆炸范围，只结算弹着点本身（0.9 米内最近的一个目标）。
const HELI_HIT_RADIUS := 0.9

## ---- 直升机可选部件：三样都能单独隐藏（以后要用，别删） ----------------------
## 需求原话：机枪炮手、外挂架、外挂架上的武器，都必须可以隐藏。
## 做法：这三类部件的根节点在建模时打 meta("heli_part", ...) 并加进 "heli_optional" 组，
## 运行时调 set_heli_part_visible(机体, HELI_PART_XXX, false) 即可，不用改建模代码。
##   HELI_PART_GUNNER → 舱门炮手：人 + 舱门机枪 + 命中盒。命中盒会一起关碰撞层，
##                      否则"看不见的人还能被打中"，还会被地面 AI 当成对空目标。
##   HELI_PART_PYLON  → 外挂架本体（短翼 + 挂梁 + 斜撑），不含挂在上面的武器。
##   HELI_PART_WEAPON → 挂架武器（左 7.62 三管 + 火箭巢 / 右 20mm 双管 + 火箭巢）。
## 三者互相独立：只关 pylon 时武器还挂在原位（看着悬空），这是有意保留的调试状态。
## 注意：隐藏炮手 ≠ 没有火力。_heli_attack_mount() 会自动把火力改到挂架武器上，
## 扫射机制（100 发弹链、索敌、视距、换弹链、离场）全部照旧。
const HELI_PART_GUNNER := "gunner"
const HELI_PART_PYLON := "pylon"
const HELI_PART_WEAPON := "weapon"
## 外挂架（ESSS 短翼）的纵向位置：放在舱门之后、旋翼轴之前，翼下挂梁不挡舱门射界。
const HELI_PYLON_Z := 0.35
## 出厂默认可见性：改这三行就能整套换装（轻装版 / 纯运输版 / 满挂版）。
const HELI_SHOW_GUNNERS := true
const HELI_SHOW_PYLONS := true
const HELI_SHOW_PYLON_WEAPONS := true

const DRONE_DELAY := 2.0
## 频闪器窗口 10 秒、半径 18 米（原来是 45 米，等于半个图白给情报）。
const DRONE_DURATION := 8.0
## 频闪器窗口 10 秒、半径 28 米（原来是 18 米；用户要求侦察范围再放大一些，
## 小地图上那个圈画的就是这个半径）。
const DRONE_RADIUS := 22.0
## 侦察视线的高度：跟天上盘旋的那架无人机对齐，楼顶才挡得住人。
const DRONE_EYE_HEIGHT := 70.0
## 盘旋半径。
const DRONE_ORBIT_RADIUS := 42.0
## 目标走出半径后标记再保留 3 秒：给跟进的人一点缓冲，情报不完全瞬间撤销。
const RECON_GRACE := 3.0
## 盘旋一圈 20 秒 ≈ 13 米/秒。这台是侦察机不是战斗机，22 米/秒掠过时看不清机背航灯；
## 一圈 26 秒又太慢（10 秒窗口只飞 138°，像卡在半空），20 秒是"慢慢转但看得出在飞"的折中。
const DRONE_ORBIT_PERIOD := 20.0
## 从地图边外飞进盘旋圆的时长，以及入圈后把机头掰到切线的时长。
const DRONE_FLY_IN := 6.0
const DRONE_TURN_IN := 1.4
## 进场起点比盘旋高度高出的米数：压着下滑角切进来，不是平飞着凭空出现。
const DRONE_APPROACH_CLIMB := 24.0
## 离场：沿切线飞出这么远、这么久之后销毁（180/6 ≈ 30 米/秒，比进场快但仍是平滑拉起）。
const DRONE_EXIT_DISTANCE := 180.0
const DRONE_EXIT_TIME := 6.0

## ---- 信号干扰器 ------------------------------------------------------------
## C-130 掠过落点投一个灰色箱子，箱子挂伞落地后展开成一台无线电台。
## 它不是打击支援：没有伤害、没有落弹倒计时，只有"半径内支援信标全部作废"。
## 前摇只等箱子落地（飞机航线 + 伞降），不再另等落弹。
## 取 3.2 而不是 3.0：导弹已经是 3.0，七种支援的前摇要两两不同（smoke 会查），
## HUD 上只显示秒数时玩家也得能分辨是哪一种。
const JAMMER_DELAY := 3.2
## 箱子从机腹释放到落地的高度与时长（跟物资空投一个量级）。
const JAMMER_FALL_HEIGHT := 62.0
const JAMMER_FALL_TIME := 3.4

## ---- 铝箔烟雾 --------------------------------------------------------------
## 套导弹的投放方式（同一套弹体与飞行代码），落地不炸、只放一团银白烟。
## 比导弹多 1 秒前摇：玩家有反应时间绕开落点。
const CHAFF_DELAY := 4.0
## 烟团半径 18 米、持续 55 秒；粒子故意不进 "smoke_clouds" 组，
## 所以热成像也压不淡它 —— 这就是"热像跟肉眼一样看不透"。
const CHAFF_RADIUS := 14.0
const CHAFF_LIFETIME := 36.0

## 玩家连呼冷却，避免对着门口连点两发把整张图平掉。Boss 侧由阶段一次性触发，不受限。
## 越贵的支援等得越久：导弹/物资 60 秒，直升机 90 秒。
const PLAYER_COOLDOWN := 45.0
const COOLDOWNS := {
	"mortar": 60.0,
	"missile": 90.0,
	"supply": 75.0,
	"heli": 120.0,
	"drone": 60.0,
	"jammer": 100.0,
	"chaff": 75.0,
}

## 每小局每种支援的可用次数（用户 m02849 指定）。
## 与 COOLDOWNS 是两套独立限制：冷却管"多快能再用"，次数管"一局里总共几发"。
## 用户原话里的名字对应：导弹=missile、直升机扫射=heli、烟雾弹迫击炮=mortar、
## 热烟导弹=chaff（铝箔烟雾，套导弹投放的那种）、侦察飞机=drone、物资空投=supply、
## 电磁干扰=jammer（信号干扰器）。
## 点数是临时状态（Support 是 autoload，不能带进下一局）：单机每进一次任务、
## PvP 每个小局开始时清零，见 reset_round_uses()。
const ROUND_USES := {
	"mortar": 3,
	"missile": 2,
	"supply": 3,
	"heli": 1,
	"drone": 2,
	"jammer": 2,
	"chaff": 2,
}

const LABELS := {
	"mortar": "烟雾弹迫击炮",
	"missile": "轻型导弹",
	"supply": "物资增援",
	"heli": "直升机扫射",
	"drone": "红外频闪侦察",
	"jammer": "信号干扰器",
	"chaff": "铝箔烟雾",
}

## 前摇：呼叫被受理到第一发真正落地（或侦察机就位）的秒数。
## 每种支援都不同，越贵前摇越长——HUD 会倒计时，玩家看得见自己还有多久挨打/有支援。
## 注意：这些值必须与 _run_strike() 里各自的 await 一致，否则倒计时会骗人。
const LEAD_TIMES := {
	"mortar": MORTAR_DELAY,
	"missile": MISSILE_DELAY,
	"supply": SUPPLY_DELAY,
	"heli": HELI_DELAY,
	"drone": DRONE_DELAY,
	"jammer": JAMMER_DELAY,
	"chaff": CHAFF_DELAY,
}

## 支援真正开始执行（前摇结束、第一发落地/机体到场）时发出。
## 标记弹的指示信标靠它从「呼叫中」切到「已抵达、慢慢消失」——见 marker_beacon.gd。
signal support_arrived(kind: String, pos: Vector3)

## 正在路上的支援落点（AI 提前躲开用）：每项 {kind, pos, radius, until}。
## 这是"支援投掷物"对手感的另一半——玩家把标记弹扔出去，AI 看见烟就开始跑，
## 而不是等炮弹落地才反应（那样等于没躲）。
var _incoming: Array = []
## 各支援"该跑多远"的半径：导弹 24 米爆炸、迫击炮三团烟各 14 米、直升机扫射圈更大。
const INCOMING_RADIUS := {
	"mortar": 14.0,
	"missile": 30.0,
	"supply": 6.0,
	"heli": 24.0,
	"drone": 8.0,
	"jammer": 12.0,
	"chaff": CHAFF_RADIUS,
}
## 前摇结束之后再多留几秒：落弹那一下还没跑出去，别急着往回冲。
const INCOMING_GRACE := 2.5

## 最近一次呼叫：自动化测试与调试面板读它，正常玩法不依赖。
var last_call_kind := ""
var last_call_pos := Vector3.ZERO
## 真正落下并引爆过多少发（迫击炮逐发、导弹单发、直升机逐发）。冒烟拿它做断言。
var strike_count := 0
## 三种新支援各自的产出计数，冒烟靠它们确认“真的发生了”，不靠数节点。
var supply_count := 0
var heli_rounds := 0
## 当前在主机上执行扫射的那架直升机（AI 对空还击要用它找目标）。离场/销毁时清空。
var active_heli: Node3D = null
## 侦察机正在生效的侦察圈：小地图据此画「淡蓝填充 + 金边」的范围圈。
var drone_recon_active := false
var drone_recon_center := Vector3.ZERO
var drone_marks := 0
## 迫击炮铺出的烟团数（冒烟据此断言「3 发都起烟」）。
var mortar_smokes := 0
## 落地展开的信号干扰器台数（冒烟据此断言「真的投下来了」）。
var jammer_count := 0
## 炸开的铝箔烟雾团数（冒烟据此断言「真的起烟了」）。
var chaff_count := 0

var _player_cooldown := {}
## 本局已用掉的次数（kind -> 已用发数）。只增不减，靠 reset_round_uses() 清零。
var _round_uses := {}
## 前摇计时：最近一次呼叫的种类与受理时刻，供 HUD 倒计时。
var _lead_kind := ""
var _lead_started := 0.0
## 物资增援复用现成的空投管理器；第一次呼叫时才找/建。
var _supply_manager: AirdropManager
## 无人机侦察打在人身上的亮标，收队时一起清。
var _recon_marks: Dictionary = {}
## 联机客户端收到的侦察名单（主机算好的敌人下标）。
var _remote_recon: Dictionary = {}
## 每个标记最后一次「在半径内」的时刻，用来算 3 秒宽限。
var _recon_seen: Dictionary = {}


func _ready() -> void:
	# 主机收到客户端的支援请求时真正执行（客户端的伤害与模型都不在这条路径上）。
	if not Net.support_requested.is_connected(_on_host_support_requested):
		Net.support_requested.connect(_on_host_support_requested)
	if not Net.support_called.is_connected(_on_support_broadcast):
		Net.support_called.connect(_on_support_broadcast)
	if not Net.recon_targets.is_connected(_on_recon_targets):
		Net.recon_targets.connect(_on_recon_targets)


## 主机侧：客户端请求了支援，这里执行一次并广播给所有客户端复刻。
## caller_id 是呼叫者的 peer id（来自 RPC 发送方），直升机索敌据此豁免呼叫者本人。
func _on_host_support_requested(kind: String, pos: Vector3, from_player: bool, caller_id := 0) -> void:
	if not multiplayer.is_server():
		return
	last_call_kind = kind
	last_call_pos = pos
	_lead_started = _now()
	_lead_kind = kind
	_register_incoming(kind, pos)
	_run_strike(kind, pos, from_player, false, caller_id)
	Net.broadcast_support_call(kind, pos, from_player, caller_id)


## 客户端侧：主机已经执行过，这里只复刻视觉，不结算任何伤害。
func _on_support_broadcast(kind: String, pos: Vector3, from_player: bool, caller_id := 0) -> void:
	if multiplayer.is_server():
		return
	last_call_kind = kind
	last_call_pos = pos
	_lead_started = _now()
	_lead_kind = kind
	_register_incoming(kind, pos)
	_run_strike(kind, pos, from_player, true, caller_id)


func _on_recon_targets(center: Vector3, indices: PackedInt32Array) -> void:
	if multiplayer.is_server():
		return
	_remote_recon = {"center": center, "indices": indices}


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func cooldown_left(kind: String) -> float:
	return maxf(0.0, float(_player_cooldown.get(kind, 0.0)) - _now())


## 本局该支援的次数上限；未知种类返回 0（当作用不了）。
func uses_max(kind: String) -> int:
	return int(ROUND_USES.get(kind, 0))


## 本局还剩几次。HUD 与 request_support 共用，扣减只发生在 request_support。
func uses_left(kind: String) -> int:
	return maxi(0, uses_max(kind) - int(_round_uses.get(kind, 0)))


## 新一局开始：本局次数全部复位。和 reset_cooldowns() 分开是因为 PvP 小局切换
## 只该清次数（冷却本来就该继续跑），而整局重开两边一起清。
func reset_round_uses() -> void:
	_round_uses.clear()


## 新一局开始时清掉本局临时状态。Support 是 autoload，不随场景重载销毁，
## 而 _player_cooldown 存的是 Time.get_ticks_msec() 的绝对时间戳：不清就会把上一局的
## 冷却带进新局（刚开局直升机就显示还要等 90 秒）。由 main.gd 在部署确认时调用。
## 两端各自清本地时间戳，不需要广播。
func reset_cooldowns() -> void:
	_player_cooldown.clear()
	_round_uses.clear()
	# 前摇倒计时同理：上一局最后一发的受理时刻留着，HUD 会显示幽灵倒计时。
	_lead_kind = ""
	_lead_started = 0.0
	# 联机侦察名单与本地亮标都是单局内的临时状态，一并复位（亮标节点顺手摘掉）。
	_remote_recon.clear()
	_clear_recon_marks()
	# 上一局"在路上"的支援不能带进新局，否则敌人一开局就朝空气跑。
	_incoming.clear()


## 登记一次"马上要落下来"的支援，供 AI 提前跑位。落点就是标记弹爆炸的位置。
func _register_incoming(kind: String, pos: Vector3) -> void:
	var lead := float(LEAD_TIMES.get(kind, 0.0))
	_incoming.append({
		"kind": kind,
		"pos": pos,
		"radius": float(INCOMING_RADIUS.get(kind, 10.0)),
		"until": _now() + lead + INCOMING_GRACE,
	})


## AI 侧查询：当前位置落在哪个"马上要落"的支援圈里？返回那个落点，否则返回零向量。
## 只做水平距离判定：AI 要的是"往哪个方向跑"，不是三维球。
func danger_spot(from: Vector3) -> Vector3:
	_prune_incoming()
	for entry: Dictionary in _incoming:
		var zone: Vector3 = entry["pos"]
		if Vector2(from.x - zone.x, from.z - zone.z).length() <= float(entry["radius"]):
			return zone
	return Vector3.ZERO


## 当前有几个支援还在路上（探针/调试用）。
func incoming_count() -> int:
	_prune_incoming()
	return _incoming.size()


func _prune_incoming() -> void:
	if _incoming.is_empty():
		return
	var now := _now()
	var keep: Array = []
	for entry: Dictionary in _incoming:
		if float(entry["until"]) > now:
			keep.append(entry)
	_incoming = keep


## 标记弹 id → 支援种类。player.gd 与 HUD 都调它，避免两处各写一份映射后不同步。
func kind_of_marker(marker_id: String) -> String:
	match marker_id:
		"marker_ir":
			return "missile"
		"marker_supply":
			return "supply"
		"marker_heli":
			return "heli"
		"marker_ir_recon":
			return "drone"
		"marker_jammer":
			return "jammer"
		"marker_chaff":
			return "chaff"
		# 旧 id 保留一版映射：存档/旧冒烟里可能还有，避免直接掉到 mortar。
		"marker_drone":
			return "drone"
	return "mortar"


## 刚呼叫的支援还有几秒才落地（前摇剩余）。HUD 用它倒计时；
## 没有正在前摇的支援时返回 0。
func lead_left(kind: String) -> float:
	if _lead_kind != kind or _lead_started <= 0.0:
		return 0.0
	var total := float(LEAD_TIMES.get(kind, 0.0))
	return maxf(0.0, total - (_now() - _lead_started))


## 某一种支援的呼叫冷却秒数。
func cooldown_for(kind: String) -> float:
	return float(COOLDOWNS.get(kind, PLAYER_COOLDOWN))


## 显示名，HUD/文档共用。
func label_of(kind: String) -> String:
	return String(LABELS.get(kind, kind))


## 返回 false 表示这次呼叫没被受理（未知种类 / 玩家冷却中 / 场景里没有 3D 世界）。
func request_support(kind: String, pos: Vector3, from_player: bool) -> bool:
	# 玩家侧：落点被信号干扰器压住时这一发直接不受理。
	# 放在冷却/次数判定之前，免得白扣一次呼叫；敌人（Boss）的支援不受干扰区影响。
	if from_player and JammerFieldScript.is_jammed(pos):
		_hint_suppressed()
		return false
	if not LABELS.has(kind):
		return false
	if _scene_root() == null:
		return false
	if from_player:
		if cooldown_left(kind) > 0.0:
			return false
		# 次数限制：本局用完了就直接拒绝（信标已经放出去了，由调用方播提示音）。
		if uses_left(kind) <= 0:
			return false
		_player_cooldown[kind] = _now() + cooldown_for(kind)
		_round_uses[kind] = int(_round_uses.get(kind, 0)) + 1
	last_call_kind = kind
	last_call_pos = pos
	_lead_started = _now()
	_lead_kind = kind
	_register_incoming(kind, pos)
	# 联机：只有主机执行打击与伤害。客户端只把请求转给主机，自己等广播回来做视觉复刻。
	# 冷却在两端各自按本地时间计，主机不替别人算——否则两端计时会互相打架。
	# 呼叫者身份：联机玩家用本机 peer id，主机侧的本地玩家也是自己的 unique id；
	# AI / 单机传 0（不豁免任何人）。主机在 RPC 里另取发送方 id，不信任客户端上报。
	var caller_id := 0
	if from_player and Net.online():
		caller_id = int(multiplayer.get_unique_id())
	if Net.online() and not multiplayer.is_server():
		if not Net.request_support_on_host(kind, pos, from_player):
			# 还没和主机连上：本地只放视觉，不结算伤害，也不广播，等下一发走正常链路。
			_run_strike(kind, pos, from_player, true, 0)
		return true
	# 呼叫与执行解耦：await 写在这种小方法里，调用方（标记弹爆炸）不需要等。
	_run_strike(kind, pos, from_player, false, caller_id)
	if Net.online() and multiplayer.is_server():
		Net.broadcast_support_call(kind, pos, from_player, caller_id)
	return true


## 「这一发没接通」的提示：HUD 在就弹一句横幅，不在（dev 场景）只留一条警告。
## 不新增依赖：HUD 走 get_node_or_null("HUD") + has_method 的鸭子判定，
## 和 _apply_shockwave 里取 HUD 的写法一致。
func _hint_suppressed() -> void:
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	var hud: Node = scene.get_node_or_null("HUD") if scene != null else null
	if hud != null and hud.has_method("show_banner"):
		hud.show_banner("信号被压制", 2.0)
		return
	push_warning("SupportDirector: 玩家支援被干扰区压制，未受理")


## visual_only = 联机客户端的纯视觉复刻：模型、曳光、无人机照放，
## 但一发伤害都不结算（敌人血量与死亡由主机模拟后下发）。
func _run_strike(kind: String, pos: Vector3, from_player: bool, visual_only := false,
		caller_id := 0) -> void:
	# 前摇结束就是"支援到了"：信标从这一刻开始淡出，不再冒充"还在路上"。
	# 注意顺序：先发信号再落弹，玩家看到的烟收得比爆炸早零点几秒，观感上正对。
	if kind == "mortar":
		await get_tree().create_timer(MORTAR_DELAY).timeout
		_arrive("mortar", pos)
		for _i in MORTAR_SHELLS:
			# 3 发之间的落点间距 12 米：不是单发散布，是三个烟团铺开一条封锁带。
			var offset := Vector3(
				randf_range(-MORTAR_SPREAD, MORTAR_SPREAD), 0.0,
				randf_range(-MORTAR_SPREAD, MORTAR_SPREAD))
			_drop_smoke_shell(pos + offset, from_player, visual_only)
			await get_tree().create_timer(MORTAR_INTERVAL).timeout
		return
	if kind == "missile":
		await get_tree().create_timer(MISSILE_DELAY).timeout
		_arrive("missile", pos)
		await _launch_missile(pos, from_player, visual_only)
		return
	if kind == "supply":
		await get_tree().create_timer(SUPPLY_DELAY).timeout
		_arrive("supply", pos)
		_drop_supply_crate(pos, visual_only)
		return
	if kind == "heli":
		await _run_heli_strike(pos, from_player, visual_only, caller_id)
		return
	if kind == "drone":
		await _run_drone_recon(pos, visual_only)
		return
	if kind == "jammer":
		await get_tree().create_timer(JAMMER_DELAY).timeout
		_arrive("jammer", pos)
		_run_jammer_drop(pos)
		return
	if kind == "chaff":
		await get_tree().create_timer(CHAFF_DELAY).timeout
		_arrive("chaff", pos)
		await _launch_chaff(pos, visual_only)


## 对外发「这一发已经到场」的唯一出口，顺便挡住重复发送。
func _arrive(kind: String, pos: Vector3) -> void:
	support_arrived.emit(kind, pos)


## ---- 轻型导弹 --------------------------------------------------------------
## 一枚导弹从地图外高空拉进落点，带尾烟，落点零散布。
## 和迫击炮一样走「纯视觉弹体 + 定时引爆」：不建刚体，刚体高速下坠会穿地变 NaN。
func _launch_missile(target: Vector3, from_player: bool, visual_only := false) -> void:
	var root := _scene_root()
	if root == null:
		return
	var angle := randf() * TAU
	var start := target + Vector3(cos(angle) * 55.0, 95.0, sin(angle) * 55.0)
	var missile := _build_missile()
	root.add_child(missile)
	missile.global_position = start
	# 先定朝向再飞：机头永远指向落点，尾烟才不会歪。
	missile.look_at(target, Vector3.UP)
	var flight_time := 2.4
	var tween := missile.create_tween()
	tween.tween_property(missile, "global_position", target, flight_time)
	tween.tween_callback(missile.queue_free)
	await get_tree().create_timer(flight_time).timeout
	_detonate(target, MISSILE_DAMAGE, MISSILE_RADIUS, from_player, visual_only, true)


## 导弹模型：细长弹体 + 锥形头 + 四片尾翼 + 红色战斗部色环。
## 直径 0.16 米、长 1.6 米，按便携防空导弹的体量写。
func _build_missile() -> Node3D:
	var missile := Node3D.new()
	missile.name = "SupportMissile"
	var body_mat := _flat_material(Color(0.62, 0.63, 0.60))
	body_mat.metallic = 0.35
	body_mat.roughness = 0.45
	var red_mat := _flat_material(Color(0.42, 0.10, 0.08))
	var fin_mat := _flat_material(Color(0.22, 0.23, 0.22))

	# 弹体：轴线沿 Z（look_at 让 -Z 指向前方，所以弹体中心放在原点即可）。
	var body_mesh := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.08
	cylinder.bottom_radius = 0.08
	cylinder.height = 1.5
	cylinder.radial_segments = 12
	cylinder.rings = 1
	cylinder.material = body_mat
	body_mesh.mesh = cylinder
	# CylinderMesh 的轴是 Y，绕 X 转 90° 把轴线摆到 Z 方向（弹头朝 -Z）。
	body_mesh.rotation_degrees = Vector3(90, 0, 0)
	missile.add_child(body_mesh)

	var nose := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.08
	cone.height = 0.28
	cone.radial_segments = 12
	cone.rings = 1
	cone.material = red_mat
	nose.mesh = cone
	nose.rotation_degrees = Vector3(-90, 0, 0)
	nose.position = Vector3(0, 0, -0.88)
	missile.add_child(nose)

	# 四片尾翼：十字布局，绕 Z 轴均分。
	for i in 4:
		var fin := _box(Vector3(0.02, 0.30, 0.34), Vector3.ZERO, fin_mat)
		fin.position = Vector3(0, 0, 0.62)
		fin.rotation_degrees = Vector3(0, 0, 90.0 * float(i))
		missile.add_child(fin)

	# 尾焰：一小团橙色发光体挂在尾部，飞行中最容易看清的就是它。
	var flame := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.12
	sphere.height = 0.4
	var flame_mat := _flat_material(Color(1.0, 0.72, 0.3))
	flame_mat.emission_enabled = true
	flame_mat.emission = Color(1.0, 0.6, 0.2)
	flame_mat.emission_energy_multiplier = 4.0
	sphere.material = flame_mat
	flame.mesh = sphere
	flame.position = Vector3(0, 0, 0.86)
	missile.add_child(flame)

	missile.add_child(_build_missile_trail())
	return missile


## 导弹尾烟：粒子跟着弹体走（local_coords = false，粒子留在原地形成烟迹）。
func _build_missile_trail() -> GPUParticles3D:
	var trail := GPUParticles3D.new()
	trail.name = "MissileTrail"
	trail.amount = 96
	trail.lifetime = 1.6
	trail.local_coords = false
	trail.emitting = true
	trail.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ParticleProcessMaterial.new()
	mat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	mat.emission_sphere_radius = 0.1
	mat.direction = Vector3(0, 0, 1)
	mat.spread = 8.0
	mat.initial_velocity_min = 0.4
	mat.initial_velocity_max = 1.2
	mat.gravity = Vector3(0, 0.25, 0)
	mat.damping_min = 0.6
	mat.damping_max = 1.2
	mat.scale_min = 0.6
	mat.scale_max = 1.4
	mat.color = Color(0.86, 0.86, 0.84)
	trail.process_material = mat

	var quad := QuadMesh.new()
	quad.size = Vector2(0.5, 0.5)
	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.albedo_color = Color(0.88, 0.88, 0.86, 0.55)
	smoke_mat.vertex_color_use_as_albedo = true
	smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	smoke_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = smoke_mat
	trail.draw_pass_1 = quad
	trail.visibility_aabb = AABB(Vector3(-20, -20, -20), Vector3(40, 40, 40))
	trail.position = Vector3(0, 0, 0.86)
	return trail


## ---- 物资增援 --------------------------------------------------------------
## 直接借空投箱：箱子自己下落、落下散落物品、留信号烟，一套现成的不用重写。
## 优先复用场景里已有的 AirdropManager（死亡竞赛那个），没有再自己建一个，
## 目的是玩家一局里不会出现两个互相不知道对方的空投管理器。
func _drop_supply_crate(pos: Vector3, visual_only := false) -> void:
	var manager := _supply_manager_node()
	if manager == null:
		return
	# 弹药按玩家当前口径配、联机按人数平分：跟死亡竞赛空投同一套规则。
	# 客户端的箱子只是视觉：给空清单，箱子落地后只剩信号烟，不会再刷一份物资。
	var loot: Array = []
	if not visual_only:
		# 普通模式走补给清单（弹药 + 两种初级消耗品），不是死亡竞赛那套装备空投。
		loot = manager._roll_supply_loot(manager.deployed_calibers(), manager.online_player_count())
	# y 压到地面附近：标记弹可能落在坡道/台阶上，用落点高度当地面基准即可。
	manager._spawn_crate(Vector3(pos.x, maxf(0.2, pos.y), pos.z), loot)
	if not visual_only:
		supply_count += 1


func _supply_manager_node() -> AirdropManager:
	if _supply_manager != null and is_instance_valid(_supply_manager):
		return _supply_manager
	var root := _scene_root()
	if root == null:
		return null
	var existing := root.find_child("AirdropManager", true, false)
	if existing is AirdropManager:
		_supply_manager = existing
		return _supply_manager
	_supply_manager = AirdropManager.new()
	_supply_manager.name = "SupportAirdrop"
	root.add_child(_supply_manager)
	return _supply_manager


## ---- 信号干扰器 ------------------------------------------------------------
## C-130 掠过落点，机腹投下一个灰色箱子；箱子挂伞落地后展开成一台无线电台。
## 干扰判定不在这个文件：JammerField 记范围，JammerDevice 是可击毁实体。
func _run_jammer_drop(pos: Vector3) -> void:
	var root := _scene_root()
	if root == null:
		return
	var drop_pos := Vector3(pos.x, maxf(0.2, pos.y), pos.z)
	var flyby := C130Flyby.new()
	root.add_child(flyby)
	flyby.flyover(drop_pos, func() -> void: _drop_jammer_crate(drop_pos))


func _drop_jammer_crate(pos: Vector3) -> void:
	var root := _scene_root()
	if root == null:
		return
	var crate := _build_jammer_crate()
	root.add_child(crate)
	crate.global_position = pos + Vector3(0, JAMMER_FALL_HEIGHT, 0)
	var tween := crate.create_tween()
	tween.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	tween.tween_property(crate, "global_position", pos + Vector3(0, 0.5, 0), JAMMER_FALL_TIME)
	tween.tween_callback(func() -> void:
		if is_instance_valid(crate):
			crate.queue_free()
		_spawn_jammer(pos))


## 灰色投放箱 + 伞盖。跟物资空投箱（绿）区分开：这个箱子上有两道深色束带，伞也是暗灰。
func _build_jammer_crate() -> Node3D:
	var crate := Node3D.new()
	crate.name = "JammerCrate"
	var box_mat := _flat_material(Color(0.47, 0.48, 0.45))
	box_mat.roughness = 0.88
	crate.add_child(_box(Vector3(1.1, 0.9, 0.9), Vector3.ZERO, box_mat))
	var strap_mat := _flat_material(Color(0.16, 0.16, 0.15))
	crate.add_child(_box(Vector3(1.14, 0.94, 0.12), Vector3(0, 0, -0.22), strap_mat))
	crate.add_child(_box(Vector3(0.12, 0.94, 0.94), Vector3.ZERO, strap_mat))
	var chute := MeshInstance3D.new()
	var dome := SphereMesh.new()
	dome.radius = 1.7
	dome.height = 1.4
	dome.radial_segments = 16
	dome.rings = 8
	dome.is_hemisphere = true
	var chute_mat := _flat_material(Color(0.30, 0.32, 0.30))
	chute_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	chute_mat.albedo_color = Color(0.30, 0.32, 0.30, 0.9)
	dome.material = chute_mat
	chute.mesh = dome
	chute.position = Vector3(0, 2.2, 0)
	crate.add_child(chute)
	return crate


func _spawn_jammer(pos: Vector3) -> void:
	var root := _scene_root()
	if root == null:
		return
	var jammer: Node3D = JammerDeviceScript.new()
	jammer.name = "JammerDevice"
	root.add_child(jammer)
	# add_child 会先跑 _ready，那时 global_position 还是原点；
	# 所以注册放在这里、坐标设好之后，否则干扰圈会画在地图原点。
	jammer.global_position = pos
	JammerFieldScript.register(jammer.global_position, JammerFieldScript.JAM_RADIUS, jammer)
	jammer_count += 1
	# 机械展开声：短促一声就够了，这东西不炸。
	Sfx.play_at("switch", pos + Vector3(0, 0.8, 0), 0.0, 0.8)


## ---- 铝箔烟雾 --------------------------------------------------------------
## 跟轻型导弹共用弹体与弹道，区别只有最后一下：不结算伤害，改成炸开一团银白烟。
func _launch_chaff(target: Vector3, visual_only := false) -> void:
	var root := _scene_root()
	if root == null:
		return
	var angle := randf() * TAU
	var start := target + Vector3(cos(angle) * 55.0, 95.0, sin(angle) * 55.0)
	var canister := _build_missile()
	root.add_child(canister)
	canister.global_position = start
	canister.look_at(target, Vector3.UP)
	var flight_time := 2.4
	var tween := canister.create_tween()
	tween.tween_property(canister, "global_position", target, flight_time)
	tween.tween_callback(canister.queue_free)
	await get_tree().create_timer(flight_time).timeout
	_burst_chaff(target, visual_only)


## 18 米半径、55 秒的银白烟团。
## 关键：粒子不加 "smoke_clouds" 组 —— HUD 切热成像时会把该组不透明度压到 5%，
## 而铝箔烟雾的要求正是"热像跟肉眼一样看不透"，所以它必须留在组外。
func _burst_chaff(pos: Vector3, visual_only := false) -> void:
	var root := _scene_root()
	if root == null:
		return
	var cloud := GPUParticles3D.new()
	cloud.name = "ChaffCloud"
	# 观感对齐迫击炮烟：不要"爆炸式球形烟花"，而是落地铺开、慢慢洇成一团浓烟。
	# 420 个粒子 + 大初速会变成一堆清晰可数的圆饼，所以数量回到 200、初速压低、
	# 靠 8 米级的发射半径直接铺满落点。
	cloud.amount = 200
	cloud.lifetime = 10.0
	cloud.one_shot = false
	cloud.emitting = true
	cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = CHAFF_RADIUS * 0.45
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 180.0
	pm.initial_velocity_min = 0.4
	pm.initial_velocity_max = 1.0
	pm.damping_min = 0.6
	pm.damping_max = 1.2
	pm.gravity = Vector3(0, 0.12, 0)
	pm.scale_min = 3.0
	pm.scale_max = 6.0
	pm.angle_min = -180.0
	pm.angle_max = 180.0
	pm.color = Color(0.93, 0.94, 0.96)
	cloud.process_material = pm

	var quad := QuadMesh.new()
	quad.size = Vector2(4.8, 4.8)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = SmokeTextureScript.make()
	mat.albedo_color = Color(0.94, 0.94, 0.95, 0.58)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	cloud.draw_pass_1 = quad
	cloud.visibility_aabb = AABB(Vector3(-CHAFF_RADIUS, -4.0, -CHAFF_RADIUS),
		Vector3(CHAFF_RADIUS * 2.0, CHAFF_RADIUS + 12.0, CHAFF_RADIUS * 2.0))
	root.add_child(cloud)
	cloud.global_position = pos + Vector3(0, 1.0, 0)
	# AI 的视线判定只查 SmokeField，跟粒子视觉解耦；两边都要注册。
	SmokeField.register(pos, CHAFF_RADIUS, CHAFF_LIFETIME)
	chaff_count += 1
	Sfx.play_at("explosion", pos, -8.0, 0.7)
	# 同 _spawn_jammer_crate：SceneTreeTimer 不跟云团一起销毁，绑方法避免
	# 云团先被释放时报 "Lambda capture at index 0 was freed"。
	var timer := get_tree().create_timer(CHAFF_LIFETIME)
	timer.timeout.connect(cloud.queue_free)


## ---- 直升机扫射 ------------------------------------------------------------
## 一架直升机从地图边缘之外飞进来，在落点上空 26 米盘旋，侧舱机枪洒 100 发小口径弹。
## 进场 → 盘旋 → 离场是**同一条航线**，由 HeliPilot 每帧积分（见 heli_pilot.gd）：
## 进场是"追着盘旋圆"的螺旋切入，贴住圆后自然变成侧飞盘旋（机头沿切线、机身压向圆心，
## 侧舱机枪才对得着目标），离场从当前姿态接着协调转弯飞出去，接缝处不跳速度也不跳航向。
## 老写法是三段拼的（tween 直线 + pivot 匀速转 + 积分离场），两个接缝各跳一次，读作"卡顿"。
## 发动机用真实旋翼录音（Sfx.heli_rotor_stream），音源挂在机体上跟着飞。
func _run_heli_strike(pos: Vector3, from_player: bool, visual_only := false,
		caller_id := 0) -> void:
	await get_tree().create_timer(HELI_DELAY).timeout
	_arrive("heli", pos)
	var root := _scene_root()
	if root == null:
		return
	# 绕行方向随机。盘旋走的是"侧飞"（pylon turn）：机头沿切线、机身压向圆心，
	# 舱门正好开在朝圆心的一侧，机枪手横着扫——真实舱门机枪就是这么打的。
	var orbit_dir := 1.0 if randf() < 0.5 else -1.0
	# 舱门开在朝圆心那一侧：机头沿切线时，机体的 -orbit_dir 侧正对圆心。
	var gun_side := -orbit_dir
	var heli := _build_helicopter(gun_side)
	# 机体直接挂在场景根下：整条航线由飞行模型写 global_position，不再需要盘旋转轴。
	root.add_child(heli)
	# 对空还击的锚点：只有主机这架参与结算，客户端的 visual_only 不登记。
	if not visual_only:
		active_heli = heli
	# 进场起点：不再用「落点 + 150 米」的固定偏移（那样玩家眼里飞机就是凭空出现在头顶）。
	# 取落点最近的那条地图边，从它外面 HELI_ENTRY_MARGIN 米处切进来。
	# 起点再抬高 HELI_APPROACH_CLIMB 米，一路压着下滑角切进盘旋高度，
	# 玩家在楼顶或街道上看到的是"压下来进入攻击航路"，而不是一架飞机贴着树梢平移。
	var bounds := _play_bounds_around(pos)
	var out_dir := _heli_edge_dir(bounds, pos)
	var entry := pos + Vector3(out_dir.x * HELI_ORBIT, HELI_ALTITUDE, out_dir.z * HELI_ORBIT)
	var start := _heli_approach_start(bounds, out_dir, entry) \
		+ Vector3(0.0, HELI_APPROACH_CLIMB, 0.0)
	# 客户端：航线不用自己算，按主机下发的机体位置摆模型即可，否则两端各飞一条随机航线。
	if visual_only:
		heli.global_position = start
		await _follow_remote_heli(heli)
		return
	# 主机：入场、盘旋、离场交给同一个连续模型（HeliPilot 每帧积分）。
	# 它不追「入圈点」而是追「盘旋圆」：水平距圆心还远就朝圆按比例偏转、
	# 一边减速一边兜，越近偏得越少，贴住圆时航向已经等于切线、速度已经是盘旋速度，
	# 于是进场与盘旋之间没有接缝。姿态坡度按协调转弯反算（atan(v·ω/g)），
	# 机头沿切线、机身压向圆心 —— 侧舱机枪才对着落点。
	var pilot := HeliPilotScript.new()
	pilot.begin(get_tree(), heli, pos, out_dir, orbit_dir,
		HELI_ORBIT, HELI_ALTITUDE, HELI_ORBIT_SPEED, start, HELI_EXIT_DISTANCE)
	# 联机：进场途中也要发坐标，否则客户端那架会停在起点等第一发子弹。
	if Net.online() and multiplayer.is_server():
		_broadcast_heli(heli, pilot)
	# 等它真的贴住盘旋圆再开火：切入那几秒枪口指向一直在转，扫出去全是乱弹。
	var wait_until := _now() + HELI_APPROACH_MAX
	while not pilot.in_orbit and is_instance_valid(heli) and _now() < wait_until:
		await get_tree().create_timer(0.05).timeout
	if not is_instance_valid(heli):
		active_heli = null
		return

	# 左右舱门各一名炮手：血条各自独立，弹链（100 发）与总发数是共用的。
	# 各自有射界（只打自己那一侧舷窗外的目标）、各自 0.3 秒索敌、各自 0.16 秒节拍；
	# 谁先看到谁先打，两边的弹都从同一条弹链里扣。
	var states: Array = []
	for suffix in ["L", "R"]:
		# 挂点可能是舱门炮塔，也可能是被隐藏炮手后自动改用的外挂架武器（见 _heli_attack_mount）。
		var mount := _heli_attack_mount(heli, suffix)
		var who := heli.get_node_or_null("HeliGunner" + suffix) as HeliGunner
		if mount == null:
			continue
		# 射界中心取机体局部 ±X：机体侧飞时这个方向跟着倾斜，正好是舷窗朝外那一边。
		var side_axis := heli.global_basis.x
		if suffix == "L":
			side_axis = -side_axis
		states.append({
			"mount": mount,
			"gunner": who,
			"target": null,
			"aim": Vector3.ZERO,
			"timer": 0.0,
			"left": suffix == "L",
			"arc": side_axis,
		})
	var shot_count := 0
	var mag_left := HELI_MAG
	var alive_time := 0.0
	var damage := _heli_round_damage()
	var broadcast_timer := 0.0
	while (is_instance_valid(heli) and shot_count < HELI_ROUNDS
			and alive_time < HELI_MAX_TIME and not _heli_any_gunner_dead(states)):
		alive_time += HELI_INTERVAL
		broadcast_timer -= HELI_INTERVAL
		# 每 0.3 秒把机体位置发给客户端：0.5 秒一档足够平滑。
		if not visual_only and Net.online() and multiplayer.is_server() 				and broadcast_timer <= 0.0:
			broadcast_timer = 0.3
			Net.broadcast_heli_state(heli.global_position, heli.rotation.y)
		var reload_pause := false
		for state in states:
			if shot_count >= HELI_ROUNDS:
				break
			var mount: Node3D = state["mount"]
			if not is_instance_valid(mount):
				continue
			var who: HeliGunner = state["gunner"]
			if _heli_gunner_dead(who):
				continue
			# 射界中心每帧重取：机体在盘旋、在压坡度，侧向跟着转。
			var side_axis := heli.global_basis.x
			if bool(state.get("left", false)):
				side_axis = -side_axis
			state["arc"] = side_axis
			state["timer"] = float(state["timer"]) - HELI_INTERVAL
			if float(state["timer"]) <= 0.0:
				state["timer"] = HELI_AIM_INTERVAL
				# 按落点水平距离索敌：机体在 26 米高空，用三维距离会平白吃掉 26 米射程。
				var pick := _pick_heli_target(pos, from_player, caller_id,
					_heli_muzzle_pos(mount), side_axis)
				state["target"] = pick
				if pick != null:
					# 预测：目标位置 + 速度 × 0.15 秒。系数取小，保证会打偏。
					var vel := Vector3.ZERO
					if pick is CharacterBody3D:
						vel = (pick as CharacterBody3D).velocity
					state["aim"] = pick.global_position + vel * HELI_PREDICT 						+ Vector3(0, 1.0, 0)
			var target: Node3D = state["target"]
			if target != null and not is_instance_valid(target):
				state["target"] = null
				target = null
			if target == null or not is_instance_valid(heli):
				continue
			# 炮塔转向后再取枪口：枪口位置随炮塔与机身一起变。
			var aim_point: Vector3 = state["aim"]
			_aim_heli_gun(mount, aim_point)
			var muzzle := _heli_muzzle_pos(mount)
			# 散布：按枪口到弹着点的角度算，落点偏移随距离变。
			var dist := muzzle.distance_to(aim_point)
			var spread_m := tan(HELI_SPREAD_RAD) * dist
			var shot := aim_point + Vector3(
				randf_range(-spread_m, spread_m), randf_range(-spread_m, spread_m) * 0.4,
				randf_range(-spread_m, spread_m))
			_drop_shell(muzzle, shot, damage, 0.0, from_player, HELI_BULLET_SPEED,
				visual_only, caller_id)
			_flash_heli_muzzle(mount)
			_play_heli_gun(mount, muzzle, shot_count)
			shot_count += 1
			if not visual_only:
				heli_rounds += 1
			mag_left -= 1
			if mag_left <= 0 and shot_count < HELI_ROUNDS:
				# 换弹链：两人一起停火 0.8 秒，机体继续盘旋。
				mag_left = HELI_MAG
				reload_pause = true
				break
		if reload_pause:
			await get_tree().create_timer(HELI_RELOAD_PAUSE).timeout
			alive_time += HELI_RELOAD_PAUSE
			continue
		await get_tree().create_timer(HELI_INTERVAL).timeout
	# 离场：还是同一个模型，从当前姿态/速度接着协调转弯飞出去，不需要 reparent
	# （机体本来就挂在场景根下，不是挂在什么盘旋转轴上）。
	if is_instance_valid(heli):
		pilot.request_depart()
		var depart_until := _now() + 30.0
		while not pilot.finished and is_instance_valid(heli) and _now() < depart_until:
			await get_tree().create_timer(0.1).timeout
	active_heli = null


## 当前地图的可行动区（世界 XZ 平面）。各建图节点（废墟城市 / 网格图 / 训练场）
## 各自持有一个 play_bounds，运行时按属性名去找，不硬编 130×180。
## 找不到（旧场景、纯 dev 探针）就退化成以落点为中心的 130×180（废墟城市中图同尺度）：
## 宁可飞得近一点，也不能因为拿不到边界就不进场。
func _play_bounds_around(pos: Vector3) -> Rect2:
	var tree := get_tree()
	if tree != null:
		var scene: Node = tree.current_scene if tree.current_scene != null else tree.root
		if scene != null:
			for child in scene.find_children("*", "", true, false):
				var node := child as Node
				if node == null or not ("play_bounds" in node):
					continue
				var raw: Variant = node.get("play_bounds")
				if raw is Rect2:
					var rect: Rect2 = raw
					if rect.size.x > 8.0 and rect.size.y > 8.0:
						return rect
	return Rect2(pos.x - 65.0, pos.z - 90.0, 130.0, 180.0)


## 落点最近那条地图边的外法线：进场从这条边切进来，离场也从这条边飞出去。
func _heli_edge_dir(bounds: Rect2, pos: Vector3) -> Vector3:
	# 四条边各算一次落点余量，取最小的那条。
	var to_x_neg := pos.x - bounds.position.x
	var to_x_pos := bounds.end.x - pos.x
	var to_z_neg := pos.z - bounds.position.y
	var to_z_pos := bounds.end.y - pos.z
	var out_dir := Vector3.RIGHT
	var nearest := to_x_pos
	if to_x_neg < nearest:
		nearest = to_x_neg
		out_dir = Vector3.LEFT
	if to_z_neg < nearest:
		nearest = to_z_neg
		out_dir = Vector3.FORWARD
	if to_z_pos < nearest:
		nearest = to_z_pos
		out_dir = Vector3.BACK
	return out_dir


## 进场起点：入圈点沿外法线推到地图边外 HELI_ENTRY_MARGIN 米，高度不变。
## 深度按入圈点量（不是落点），起点才真的落在边界外面固定的距离上。
func _heli_approach_start(bounds: Rect2, out_dir: Vector3, entry: Vector3) -> Vector3:
	var depth := 0.0
	if out_dir == Vector3.RIGHT:
		depth = bounds.end.x - entry.x
	elif out_dir == Vector3.LEFT:
		depth = entry.x - bounds.position.x
	elif out_dir == Vector3.BACK:
		depth = bounds.end.y - entry.z
	else:
		depth = entry.z - bounds.position.y
	return entry + out_dir * (maxf(depth, 0.0) + HELI_ENTRY_MARGIN)


## 主机：把机体坐标持续发给客户端。以前只在扫射循环里每 6 发发一次，
## 进场那几秒客户端没有数据，那架模型就干停在起点等第一枪。
func _broadcast_heli(heli: Node3D, pilot: RefCounted) -> void:
	while is_instance_valid(heli) and not pilot.finished:
		Net.broadcast_heli_state(heli.global_position, heli.rotation.y)
		await get_tree().create_timer(0.12).timeout


## 客户端复刻：只跟着主机下发的机体位置走，不索敌、不开火、不结算。
func _follow_remote_heli(heli: Node3D) -> void:
	# 窗口覆盖「进场 + 盘旋 + 一点余量」，和主机的 HELI_APPROACH_MAX + HELI_MAX_TIME 对齐。
	var until := _now() + HELI_APPROACH_MAX + HELI_MAX_TIME + 4.0
	var last_yaw := heli.rotation.y
	while _now() < until and is_instance_valid(heli):
		var target_pos: Vector3 = Net.heli_last_pos
		if target_pos != Vector3.ZERO:
			heli.global_position = heli.global_position.lerp(target_pos, 0.45)
			var new_yaw := lerp_angle(heli.rotation.y, Net.heli_last_yaw, 0.45)
			# 滚转不打包（Net 只发位置与航向），按本机航向变化率反算协调转弯坡度：
			# ω = Δyaw/Δt，φ = atan(v·ω/g)——和主机 heli_pilot.gd 同一条公式，
			# 于是客户端是同样的侧飞姿态，而不是"平着飘"转圈。
			var omega := wrapf(new_yaw - last_yaw, -PI, PI) / 0.1
			var roll := atan(HELI_ORBIT_SPEED * omega / HeliFlightScript.GRAVITY)
			heli.rotation = Vector3(heli.rotation.x, new_yaw,
				lerpf(heli.rotation.z, roll, 0.5))
			last_yaw = new_yaw
		await get_tree().create_timer(0.1).timeout


## 炮手索敌：挑人形、活着、在 HELI_RANGE 内、在炮手射界内、且枪口到目标有视线的最近一个。
## IFF：合作/清剿只打 enemies 组，绝不朝玩家方开火；
## PVP 里除了召唤者本人，其他玩家照打（caller_id 用 player id，不用本地下标）。
func _pick_heli_target(from: Vector3, from_player: bool, caller_id: int,
		muzzle: Vector3 = Vector3.ZERO, arc_center: Vector3 = Vector3.ZERO) -> Node3D:
	# 合作/清剿（from_player=true）：只打敌方 AI，绝不朝玩家阵营开火。
	# PVP：敌我混编，除了召唤者本人，其他玩家/替身都能被打。
	var pvp := Net.online() and Net.game_mode == "pvp"
	var groups: Array = ["enemies"]
	if pvp:
		groups = ["enemies", "player", "remote_players"]
	# 两种射界：
	#   arc_center != 0：左右舱门炮手各管自己那一侧（从机体中心量，允许 ±80°），
	#                    机体侧飞压坡度时这个方向跟着倾斜，枪口转到哪都还在自己舷窗一侧。
	#   arc_center == 0：老的单炮手逻辑，用"枪口 → 机体中心"当朝向，拦 ±75°。
	var gun_dir := Vector3.ZERO
	if muzzle != Vector3.ZERO:
		gun_dir = Vector3(from.x - muzzle.x, 0.0, from.z - muzzle.z)
		if gun_dir.length() > 0.01:
			gun_dir = gun_dir.normalized()
	var arc_dir := Vector3.ZERO
	if arc_center != Vector3.ZERO:
		arc_dir = Vector3(arc_center.x, 0.0, arc_center.z)
		if arc_dir.length() > 0.01:
			arc_dir = arc_dir.normalized()
	var best: Node3D = null
	var best_dist := HELI_RANGE
	for group_name in groups:
		for node in get_tree().get_nodes_in_group(String(group_name)):
			var body := node as Node3D
			if body == null:
				continue
			if body.has_method("is_dead") and body.is_dead():
				continue
			if body.has_method("is_alive") and not body.is_alive():
				continue
			if pvp and _is_caller(body, caller_id):
				continue
			var dist := Vector2(from.x - body.global_position.x,
				from.z - body.global_position.z).length()
			if dist >= best_dist:
				continue
			if arc_dir != Vector3.ZERO:
				# 从机体中心量这一侧舷窗的射界：±80°（cos ≈ 0.17）。
				var to_body := Vector3(body.global_position.x - from.x, 0.0,
					body.global_position.z - from.z)
				if to_body.length() > 0.01 and to_body.normalized().dot(arc_dir) < 0.17:
					continue
			elif gun_dir != Vector3.ZERO:
				# 方向从枪口算，不是从落点算：炮手在圈内侧，站的位置决定射界。
				var to_body := Vector3(body.global_position.x - muzzle.x, 0.0,
					body.global_position.z - muzzle.z)
				if to_body.length() > 0.01 and to_body.normalized().dot(gun_dir) < 0.26:
					continue
			# 80 米视距必须配遮挡检查，否则就是隔着楼打人的透射炮塔。
			if muzzle != Vector3.ZERO and not _heli_has_los(muzzle, body):
				continue
			best_dist = dist
			best = body
	return best


## 这个目标是不是「叫飞机的人」。联机替身有自己的 peer_id；主机本地玩家用 unique id。
func _is_caller(body: Node3D, caller_id: int) -> bool:
	if caller_id <= 0:
		return false
	if "peer_id" in body and int(body.get("peer_id")) == caller_id:
		return true
	if body is Player and multiplayer.get_unique_id() == caller_id:
		return true
	return false


## 给可选部件的根节点打标记。set_heli_part_visible() 靠 meta 找节点，
## 不依赖具体层级——以后往机体里加新的可选件，只要调一次这个函数。
func _mark_heli_part(node: Node3D, part: String) -> void:
	node.set_meta("heli_part", part)
	node.add_to_group("heli_optional")


## 显隐一类可选部件。part 取 HELI_PART_GUNNER / HELI_PART_PYLON / HELI_PART_WEAPON。
## 炮手连命中盒一起处理：隐藏时碰撞层清零，显示时恢复成敌人层 4（已经死了的不复活）。
## 碰撞层必须在物理帧外改，所以用 set_deferred。
func set_heli_part_visible(heli: Node3D, part: String, on: bool) -> void:
	if heli == null or not is_instance_valid(heli):
		return
	for child in heli.get_children():
		if not child.has_meta("heli_part"):
			continue
		if String(child.get_meta("heli_part")) != part:
			continue
		if child is Node3D:
			(child as Node3D).visible = on
		if child is HeliGunner:
			var gunner := child as HeliGunner
			gunner.set_deferred("collision_layer", 4 if on and not gunner.is_dead() else 0)


## 一键开关三样可选部件，方便做"满挂 / 轻装"预设。
## 参数顺序：炮手、外挂架、挂架武器。
func set_heli_loadout(heli: Node3D, gunners: bool, pylons: bool, weapons: bool) -> void:
	set_heli_part_visible(heli, HELI_PART_GUNNER, gunners)
	set_heli_part_visible(heli, HELI_PART_PYLON, pylons)
	set_heli_part_visible(heli, HELI_PART_WEAPON, weapons)


## ---- 直升机模型（UH-60 外形，整机哑光黑） ------------------------------------
## 需求（用户原话）：颜色改黑、外形改 UH-60、炮手和扫射机制一个不能少、
## 桨叶旋转沿用旧写法、必须带外挂架（左：7.62mm 三管急射机枪 + 火箭巢；
## 右：20mm 双管机炮 + 火箭巢），而且「炮手 / 外挂架 / 挂架武器」三样都要能单独隐藏。
##
## 节点契约（玩法代码和 dev 检查都按名字找，改名等于拆机制）：
##   HeliDoorGunL/R   舱门机枪炮塔：局部 -Z 为枪口方向，枪口距节点 1.35 米
##   HeliGunnerL/R    舱门炮手命中盒（层 4 / 100 血；隐藏时连同碰撞层一起关掉）
##   PylonL/R         外挂架结构（可隐藏）
##   WeaponGunL       左侧外挂 7.62mm 三管机枪（可隐藏，muzzle_z = -1.05）
##   WeaponCannonR    右侧外挂 20mm 双管机炮（可隐藏，muzzle_z = -1.12）
##   RocketPodL/R     两侧火箭巢（可隐藏）
##   MainRotor / TailRotor  主/尾旋翼（转速仍是旧写法：0.18 / 0.10 秒一圈）
## ---- 直升机模型（UH-60 外形，整机哑光黑） ------------------------------------
## 需求（用户原话）：颜色改黑、外形改 UH-60、机身加长、要有驾驶舱（玻璃不透光，
## 看起来像就行）、要有后舱（真实内部空间，以后要用）、炮手和扫射机制一个不能少、
## 桨叶旋转沿用旧写法、必须带外挂架（左：7.62mm 三管急射机枪 + 火箭巢；
## 右：20mm 双管机炮 + 火箭巢），而且「炮手 / 外挂架 / 挂架武器」三样都要能单独隐藏。
##
## 机身尺寸（米，机身局部坐标，机头朝 -Z）：
##   机鼻尖 −3.70 / 座舱 −3.20~−2.25 / 货舱 −2.25~+1.45 / 尾段收窄 1.45~2.15 /
##   尾梁 2.15~5.35 / 垂尾 5.15 / 全长约 9.0，货舱内部 1.62 宽 × 3.7 长 × 1.28 高。
##   旋翼直径仍是 7.0（旧桨叶尺寸不变），机身比旧版长一截，剪影才像黑鹰。
##
## 节点契约（玩法代码和 dev 检查都按名字找，改名等于拆机制）：
##   HeliDoorGunL/R   舱门机枪炮塔：局部 -Z 为枪口方向，枪口距节点 1.35 米
##   HeliGunnerL/R    舱门炮手命中盒（层 4 / 100 血；隐藏时连同碰撞层一起关掉）
##   PylonL/R         外挂架结构（可隐藏）
##   WeaponGunL       左侧外挂 7.62mm 三管机枪（可隐藏，muzzle_z = -1.05）
##   WeaponCannonR    右侧外挂 20mm 双管机炮（可隐藏，muzzle_z = -1.12）
##   RocketPodL/R     两侧火箭巢（可隐藏）
##   Cabin            货舱内部（CabinFloor / CabinBenchL/R / CabinCeiling）
##   Cockpit          驾驶舱内部（CockpitSeatL/R / Panel / CyclicL/R）
##   MainRotor / TailRotor  主/尾旋翼（转速仍是旧写法：0.18 / 0.10 秒一圈）
func _build_helicopter(gun_side := -1.0) -> Node3D:
	var heli := Node3D.new()
	heli.name = "SupportHeli"

	# ---- 涂装 --------------------------------------------------------------
	# 整机改黑：UH-60 的低可视度涂装本来就是哑光黑，机鼻、货舱、尾梁同色。
	# 注意 Godot 的 albedo 是**线性**颜色：0.055 线性 ≈ 0.26 sRGB，看着是中灰而不是黑。
	# 要真黑得压到 0.01 量级（≈ 0.1 sRGB），所以下面这些数值都很小。
	# 三层深浅不同的黑拉开结构（机身 0.012 / 蒙皮分块 0.022 / 细节 0.005），
	# 否则 26 米高空看下来是一整块死黑，连机头朝哪都分不出来。
	var hull := _flat_material(Color(0.012, 0.013, 0.015))
	var panel := _flat_material(Color(0.022, 0.023, 0.026))
	var dark := _flat_material(Color(0.005, 0.005, 0.006))
	var metal := _flat_material(Color(0.045, 0.047, 0.05))
	var mark := _flat_material(Color(0.16, 0.16, 0.15))
	# 桨尖比桨叶亮一档：转起来才看得见盘面在动。但不能用 mark 那种 0.3 的灰，近看像白胶布。
	var tip_mat := _flat_material(Color(0.075, 0.075, 0.07))
	# 座舱玻璃：不透明。用户要的是"像玻璃就行"，所以只用底色 + 高金属度 + 低粗糙度
	# 做反光，不接 TRANSPARENCY——真透明会露出后面的空壳，反而更假。
	# 玻璃比机身稍亮一点、偏蓝，金属度高：靠天光反射读出"这是玻璃"，
	# 太黑的话和机身糊成一片，从侧面完全看不出驾驶舱在哪。
	var canopy_mat := _flat_material(Color(0.020, 0.030, 0.045))
	canopy_mat.metallic = 0.90
	canopy_mat.roughness = 0.06
	var inner_mat := _flat_material(Color(0.055, 0.057, 0.06))
	var seat_mat := _flat_material(Color(0.035, 0.036, 0.038))
	var cabin_mat := _flat_material(Color(0.045, 0.047, 0.05))

	# 机身分四段：座舱段 / 货舱段（两侧开舱门）/ 尾段收窄 / 尾梁。
	# 不封成一整个盒子，舱门里的人和货舱内部才是"真的在里面"。
	const CZ_FRONT := -2.25  # 货舱前隔框
	const CZ_REAR := 1.45    # 货舱后隔框
	const CZ_DOOR_F := -1.75 # 舱门开口前缘
	const CZ_DOOR_R := -0.45 # 舱门开口后缘
	const CW := 0.90         # 货舱半宽（内部 0.86）

	# ---- 机身壳体：横截面放样 ----------------------------------------------
	# 黑鹰的机身是一条连续曲面：机鼻从风挡根部往前收成一个钝圆，货舱是等宽圆角方箱，
	# 尾部上翘收细成尾梁。之前用方块去堆，正面一定是台阶加一块"突出来的圆筒机鼻"，
	# 所以这里改成给一串横截面、让曲面自己连起来：正面是收窄的圆弧，侧面肩线连续。
	#
	# 每个截面 6 个数：[z, 截面中心高度, 半宽, 上半高, 下半高, 超椭圆指数]
	#   指数 1.0 = 正椭圆；越小越"方"。0.70 约等于圆角方箱，正是货舱那一段该有的形状。
	# 截面 z 的取值不是随便排的：−1.75 / −0.45 正好是舱门前后缘，
	# 这样门洞的边能落在截面线上，开口边缘是直的，不会啃成锯齿。
	var sections := [
		[-4.06, -0.02, 0.19, 0.14, 0.12, 0.85],  # 鼻尖（钝圆，不是锥子）
		[-3.94, -0.01, 0.34, 0.22, 0.20, 0.80],
		[-3.76, 0.00, 0.48, 0.26, 0.29, 0.76],
		[-3.52, 0.02, 0.58, 0.25, 0.37, 0.72],   # 风挡下沿
		[-3.24, 0.03, 0.66, 0.38, 0.45, 0.70],   # 风挡中段（约 42° 斜面）
		[-2.92, 0.04, 0.72, 0.66, 0.53, 0.70],   # 风挡上沿
		[-2.55, 0.05, 0.78, 0.78, 0.62, 0.70],   # 座舱顶
		[-2.25, 0.06, 0.82, 0.79, 0.68, 0.70],   # 货舱前隔框
		[-1.75, 0.06, 0.90, 0.79, 0.72, 0.70],   # 舱门开口前缘
		[-0.45, 0.06, 0.90, 0.79, 0.72, 0.70],   # 舱门开口后缘
		[0.35, 0.06, 0.90, 0.79, 0.72, 0.70],
		[1.45, 0.06, 0.86, 0.76, 0.66, 0.72],    # 货舱后隔框
		[1.95, 0.18, 0.64, 0.56, 0.44, 0.75],    # 尾段上翘收窄
		[2.45, 0.34, 0.40, 0.34, 0.26, 0.80],
		[2.95, 0.44, 0.26, 0.24, 0.18, 0.85],    # 尾梁起点
		[4.35, 0.48, 0.19, 0.19, 0.15, 0.90],
		[5.10, 0.50, 0.17, 0.17, 0.13, 0.90],    # 尾梁末端（接垂尾）
	]
	# 玻璃区域：[z 前, z 后, y 下, y 上, |x| 内, |x| 外]。
	# 落在框里的四边形直接刷成玻璃材质——玻璃和机身是同一张曲面，
	# 不像贴片那样翘边、穿模，也就不需要"把窗框硬塞进蒙皮"这种土办法。
	# 用户要求玻璃"不用透光、像即可"，所以只换材质，不开 TRANSPARENCY。
	var glass_zones := [
		[-3.46, -2.90, 0.02, 1.20, 0.00, 0.95],  # 前风挡（一整片，中柱后面单独加）
		[-2.88, -2.36, 0.14, 0.60, 0.56, 0.95],  # 座舱侧窗
	]
	# 舱门开口：门洞里的四边形整块跳过，形成真正的洞（不是贴一张黑片）。
	var door_box := {"z0": CZ_DOOR_F, "z1": CZ_DOOR_R, "y0": -0.50, "y1": 0.58, "x": 0.58}
	heli.add_child(_loft_hull(sections, hull, canopy_mat, glass_zones, door_box))
	# 风挡中柱：玻璃是一整片，中间插一根立柱，才有"左右两个飞行员"的位置感。
	var wpost := _box(Vector3(0.07, 0.46, 0.07), Vector3(0.0, 0.56, -3.10), dark)
	wpost.rotation.x = deg_to_rad(48.0)
	heli.add_child(wpost)
	# 下颌整流 + 传感器罩（原来下颌炮塔的位置，武器现在全在外挂架上）。
	heli.add_child(_box(Vector3(0.44, 0.14, 0.52), Vector3(0.0, -0.30, -3.62), panel))
	heli.add_child(_box(Vector3(0.16, 0.14, 0.16), Vector3(0.0, -0.36, -3.86), dark))
	# 空速管：机鼻两侧各一根细杆。
	for side_raw in [-1.0, 1.0]:
		heli.add_child(_box(Vector3(0.03, 0.03, 0.34), Vector3(0.44 * float(side_raw), -0.22, -3.66), metal))

	# ---- 驾驶舱内部（玻璃不透明，但舱内还是要能看出"这是驾驶舱"） ----------
	# 从敞开的舱门往前看，能看见两张座椅和仪表板；停机特写也站得住。
	var cockpit := Node3D.new()
	cockpit.name = "Cockpit"
	heli.add_child(cockpit)
	cockpit.add_child(_box(Vector3(1.08, 0.06, 1.00), Vector3(0.0, -0.34, -2.74), cabin_mat))
	# 仪表板 + 中央控制台 + 顶部断路器板。
	var dash := _box(Vector3(1.34, 0.30, 0.16), Vector3(0.0, 0.26, -3.14), inner_mat)
	dash.rotation.x = deg_to_rad(-14.0)
	cockpit.add_child(dash)
	cockpit.add_child(_box(Vector3(0.22, 0.18, 0.70), Vector3(0.0, -0.12, -2.92), inner_mat))
	cockpit.add_child(_box(Vector3(0.74, 0.10, 0.46), Vector3(0.0, 0.62, -2.72), inner_mat))
	# 两张座椅：坐垫 + 靠背 + 头枕 + 周期变距杆 + 脚蹬。
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		var seat := Node3D.new()
		seat.name = "CockpitSeatL" if side < 0.0 else "CockpitSeatR"
		cockpit.add_child(seat)
		seat.add_child(_box(Vector3(0.42, 0.10, 0.46), Vector3(0.38 * side, -0.16, -2.76), seat_mat))
		seat.add_child(_box(Vector3(0.42, 0.52, 0.10), Vector3(0.38 * side, 0.14, -2.50), seat_mat))
		seat.add_child(_box(Vector3(0.26, 0.16, 0.10), Vector3(0.38 * side, 0.46, -2.50), seat_mat))
		# 座椅底下的滑轨/装甲板。
		seat.add_child(_box(Vector3(0.36, 0.16, 0.36), Vector3(0.38 * side, -0.28, -2.72), cabin_mat))
		var stick := Node3D.new()
		stick.name = "CyclicL" if side < 0.0 else "CyclicR"
		stick.position = Vector3(0.38 * side, -0.10, -2.98)
		cockpit.add_child(stick)
		stick.add_child(_box(Vector3(0.04, 0.34, 0.04), Vector3(0.0, 0.10, 0.0), dark))
		stick.add_child(_box(Vector3(0.08, 0.08, 0.08), Vector3(0.0, 0.28, 0.0), metal))
		cockpit.add_child(_box(Vector3(0.10, 0.05, 0.20), Vector3(0.38 * side, -0.30, -3.06), dark))

	# ---- 后舱（真实内部空间：地板 / 舱壁 / 长凳 / 顶棚 / 系留环） ----------
	# 用户要求"后座要有真实空间，以后有用"，所以这里不是贴图，是真正的容积：
	# 内部 1.62 × 1.28 × 3.66 米，两侧各一条折叠长凳（可坐 4 人），中间留 1 米过道，
	# 地板离地 0.60，头顶到顶棚还有 1.28 米。以后加机降兵、担架、货箱都往 Cabin 里塞。
	var cabin := Node3D.new()
	cabin.name = "Cabin"
	heli.add_child(cabin)
	# 地板 / 顶棚要窄于蒙皮：机身是曲面，越往上/往下越收，板子按旧的 1.62 宽做会从蒙皮里顶出来。
	cabin.add_child(_box(Vector3(1.26, 0.06, 3.60), Vector3(0.0, -0.56, -0.40), cabin_mat))
	cabin.add_child(_box(Vector3(1.22, 0.05, 3.60), Vector3(0.0, 0.62, -0.40), inner_mat))
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		# 内侧舱壁（门洞处断开：前段 / 后段各一块）。
		cabin.add_child(_box(Vector3(0.05, 1.26, 0.48), Vector3(0.84 * side, 0.04, -2.00), inner_mat))
		cabin.add_child(_box(Vector3(0.05, 1.26, 1.86), Vector3(0.84 * side, 0.04, 0.48), inner_mat))
		# 折叠长凳：坐垫 + 靠背，离地板 0.34 米（真实高度），长 2.4 米。
		cabin.add_child(_box(Vector3(0.36, 0.07, 2.40), Vector3(0.62 * side, -0.36, 0.05), seat_mat))
		var back := _box(Vector3(0.07, 0.44, 2.40), Vector3(0.78 * side, -0.12, 0.05), cabin_mat)
		back.rotation.z = deg_to_rad(-8.0 * side)
		cabin.add_child(back)
		# 长凳下的支撑腿 + 地板系留环（以后绑货/绑担架用的锚点）。
		for z_leg in [-0.85, 0.20, 0.95]:
			cabin.add_child(_box(Vector3(0.06, 0.22, 0.06),
				Vector3(0.62 * side, -0.50, float(z_leg)), metal))
		for z_ring in [-1.30, -0.30, 0.70]:
			cabin.add_child(_box(Vector3(0.10, 0.02, 0.10),
				Vector3(0.30 * side, -0.55, float(z_ring)), metal))
	# 顶棚加强肋 + 后隔板上的舱门（尾舱通道，纯装饰）。
	for z_rib in [-1.90, -0.90, 0.10, 1.10]:
		cabin.add_child(_box(Vector3(1.18, 0.05, 0.10), Vector3(0.0, 0.58, float(z_rib)), inner_mat))
	cabin.add_child(_box(Vector3(0.60, 0.90, 0.06), Vector3(0.0, 0.08, 1.36), inner_mat))
	# 两只弹箱（给舱门机枪供弹，也顺便标出地板高度）。
	cabin.add_child(_box(Vector3(0.34, 0.24, 0.48), Vector3(-0.44, -0.43, 0.72), mark))
	cabin.add_child(_box(Vector3(0.34, 0.24, 0.48), Vector3(0.44, -0.43, 0.72), dark))
	# 舱内顶灯：一盏很弱的暖光，从地面抬头能看见舱里不是黑的（不影响外部观感）。
	var cabin_light := OmniLight3D.new()
	cabin_light.name = "CabinLight"
	cabin_light.position = Vector3(0.0, 0.52, -0.40)
	cabin_light.light_color = Color(0.55, 0.48, 0.36)
	cabin_light.light_energy = 0.35
	cabin_light.omni_range = 2.6
	cabin_light.shadow_enabled = false
	cabin.add_child(cabin_light)

	# ---- 垂尾 / 平尾 -------------------------------------------------------
	# 垂尾带 9° 侧倾（UH-60 的尾桨轴是斜的），尾桨装在机身左侧。
	# 垂尾不是一块方板：黑鹰的垂尾前缘往后掠、后缘近乎垂直，所以按 (z, y) 多边形
	# 挤出一块薄板，再整体侧倾 9°（尾桨轴是斜的，这是黑鹰的招牌特征）。
	var fin := _plate([Vector2(-0.34, -0.50), Vector2(0.30, -0.62),
		Vector2(0.34, 0.60), Vector2(0.06, 0.90)], 0.15, hull)
	fin.name = "VerticalFin"
	fin.position = Vector3(0.0, 1.02, 5.30)
	fin.rotation.z = deg_to_rad(9.0)
	heli.add_child(fin)
	heli.add_child(_box(Vector3(0.10, 0.16, 0.30), Vector3(0.02, 1.82, 5.38), panel))
	# 平尾（stabilator）：装在尾梁根部两侧，不在垂尾上。
	heli.add_child(_box(Vector3(1.58, 0.07, 0.40), Vector3(0.0, 0.40, 4.60), hull))
	for side_raw in [-1.0, 1.0]:
		heli.add_child(_box(Vector3(0.10, 0.22, 0.34), Vector3(0.76 * float(side_raw), 0.40, 4.60), panel))

	# ---- 起落架：UH-60 是轮式前三点，不是滑橇 -------------------------------
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		var leg := _box(Vector3(0.10, 0.50, 0.10), Vector3(0.88 * side, -0.90, -0.55), metal)
		leg.rotation.z = deg_to_rad(-11.0 * side)
		heli.add_child(leg)
		heli.add_child(_box(Vector3(0.22, 0.10, 0.16), Vector3(0.94 * side, -0.72, -0.55), metal))
		var wheel := _cylinder(0.26, 0.17, 12, dark)
		wheel.rotation.z = deg_to_rad(90.0)
		wheel.position = Vector3(1.02 * side, -1.06, -0.55)
		heli.add_child(wheel)
		# 轮毂：一个小圆柱，轮子才不会看成一颗黑球。
		var hub_cap := _cylinder(0.10, 0.19, 10, metal)
		hub_cap.rotation.z = deg_to_rad(90.0)
		hub_cap.position = Vector3(1.02 * side, -1.06, -0.55)
		heli.add_child(hub_cap)
	# 尾轮：尾梁根部下方的小轮。
	heli.add_child(_box(Vector3(0.07, 0.44, 0.07), Vector3(0.0, 0.10, 4.66), metal))
	var tail_wheel := _cylinder(0.15, 0.11, 10, dark)
	tail_wheel.rotation.z = deg_to_rad(90.0)
	tail_wheel.position = Vector3(0.0, -0.12, 4.66)
	heli.add_child(tail_wheel)

	# ---- 引擎舱 / 传动舱 ---------------------------------------------------
	# 两台发动机就挂在主旋翼轴两侧：前面是进气口，后面朝外下方排气。
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		# 引擎舱：主箱体 + 顶部倒角 + 前段斜削。三块拼出一个"从机顶鼓起来再收回去"的鼓包，
		# 比一整块方砖压在机顶上顺眼得多（这块是黑鹰头顶最显眼的轮廓）。
		heli.add_child(_box(Vector3(0.54, 0.28, 1.52), Vector3(0.42 * side, 0.90, 0.28), panel))
		heli.add_child(_box(Vector3(0.40, 0.10, 1.36), Vector3(0.42 * side, 1.06, 0.28), panel))
		var nacelle_nose := _box(Vector3(0.50, 0.26, 0.34), Vector3(0.42 * side, 0.92, -0.56), panel)
		nacelle_nose.rotation.x = deg_to_rad(-22.0)
		heli.add_child(nacelle_nose)
		heli.add_child(_box(Vector3(0.34, 0.22, 0.10), Vector3(0.38 * side, 0.94, -0.70), dark))
		var exhaust := _box(Vector3(0.30, 0.22, 0.28), Vector3(0.48 * side, 0.84, 1.04), dark)
		exhaust.rotation.y = deg_to_rad(-14.0 * side)
		heli.add_child(exhaust)
	# 传动舱整流罩（旋翼轴根部）+ 天线。
	var doghouse := _box(Vector3(1.00, 0.20, 1.44), Vector3(0.0, 0.84, 0.10), hull)
	doghouse.rotation.x = deg_to_rad(-3.0)
	heli.add_child(doghouse)
	heli.add_child(_box(Vector3(0.03, 0.52, 0.03), Vector3(0.44, 1.12, 2.00), dark))

	# ---- 两侧舱门 + 炮手 ---------------------------------------------------
	# 左右各一个舱门、各一名挂安全带的机枪手：两人血条独立，弹链共用（见 _run_heli_strike）。
	# 每人只打自己那一侧舷窗外的目标，所以有意把两人的射界分开。
	# 人的所有网格都收在 DoorGunnerL/R 下面，隐藏时整组一起关（见 set_heli_part_visible）。
	var uniform := _flat_material(Color(0.09, 0.095, 0.09))
	var vest := _flat_material(Color(0.045, 0.048, 0.045))
	var skin := _flat_material(Color(0.30, 0.21, 0.15))
	var gun_steel := _flat_material(Color(0.03, 0.032, 0.034))
	var door_mid := (CZ_DOOR_F + CZ_DOOR_R) * 0.5
	var door_len := CZ_DOOR_R - CZ_DOOR_F
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		var suffix := "L" if side < 0.0 else "R"
		var door_x := CW * side
		var torso_x := 1.01 * side
		# 门框：上下横梁 + 前后门柱 + 门边扶手（黑色涂装不再用亮黄警示色，改用暗灰）。
		heli.add_child(_box(Vector3(0.14, 0.10, door_len), Vector3(door_x, 0.54, door_mid), panel))
		heli.add_child(_box(Vector3(0.14, 0.10, door_len), Vector3(door_x, -0.44, door_mid), panel))
		heli.add_child(_box(Vector3(0.14, 1.00, 0.13), Vector3(door_x, 0.05, CZ_DOOR_F), panel))
		heli.add_child(_box(Vector3(0.14, 1.00, 0.13), Vector3(door_x, 0.05, CZ_DOOR_R), panel))
		heli.add_child(_box(Vector3(0.05, 0.05, 1.20), Vector3(door_x + 0.06 * side, 0.56, door_mid), mark))

		# 人：躯干探出门外、头盔、护目镜、双臂抱枪、双腿在舱内。
		var figure := Node3D.new()
		figure.name = "DoorGunner" + suffix
		_mark_heli_part(figure, HELI_PART_GUNNER)
		heli.add_child(figure)
		figure.add_child(_box(Vector3(0.34, 0.48, 0.36), Vector3(torso_x, 0.08, -1.05), uniform))
		figure.add_child(_box(Vector3(0.09, 0.34, 0.40), Vector3(torso_x + 0.16 * side, 0.12, -1.05), vest))
		figure.add_child(_box(Vector3(0.05, 0.05, 0.30), Vector3(torso_x + 0.20 * side, 0.30, -1.05), mark))
		figure.add_child(_box(Vector3(0.11, 0.09, 0.11), Vector3(torso_x + 0.02 * side, 0.37, -1.05), skin))
		figure.add_child(_box(Vector3(0.23, 0.25, 0.23), Vector3(torso_x + 0.03 * side, 0.52, -1.05), skin))
		figure.add_child(_box(Vector3(0.27, 0.17, 0.27), Vector3(torso_x + 0.03 * side, 0.65, -1.05), dark))
		figure.add_child(_box(Vector3(0.29, 0.05, 0.29), Vector3(torso_x + 0.03 * side, 0.75, -1.05), uniform))
		figure.add_child(_box(Vector3(0.21, 0.06, 0.06), Vector3(torso_x + 0.03 * side, 0.55, -1.18), dark))
		var strap := _box(Vector3(0.05, 0.70, 0.05), Vector3(torso_x - 0.26 * side, 0.08, -0.88), mark)
		strap.rotation.z = deg_to_rad(26.0) * side
		figure.add_child(strap)
		var grip := Vector3(1.10 * side, -0.02, -1.16)
		for arm_side in [-1.0, 1.0]:
			var arm := _box(Vector3(0.11, 0.11, 0.46), Vector3(torso_x + 0.10 * side, 0.14, -1.14), uniform)
			arm.rotation.x = deg_to_rad(-22.0 + 12.0 * arm_side)
			arm.rotation.y = deg_to_rad(14.0 * arm_side)
			figure.add_child(arm)
		figure.add_child(_box(Vector3(0.11, 0.11, 0.11), grip, skin))
		figure.add_child(_box(Vector3(0.11, 0.11, 0.11), grip + Vector3(0.0, 0.02, 0.38), skin))
		for leg_side in [-1.0, 1.0]:
			var thigh := _box(Vector3(0.15, 0.15, 0.44),
				Vector3(torso_x - 0.20 * side, -0.14, -1.05 + 0.17 * leg_side), uniform)
			thigh.rotation.y = deg_to_rad(10.0 * leg_side)
			figure.add_child(thigh)
			figure.add_child(_box(Vector3(0.13, 0.34, 0.13),
				Vector3(torso_x - 0.38 * side, -0.38, -1.05 + 0.17 * leg_side), uniform))

		# 命中盒：只覆盖舱门口这个人，机体本身没有碰撞体。不画头顶血条。
		var gunner := HeliGunner.new()
		gunner.name = "HeliGunner" + suffix
		gunner.position = Vector3(torso_x, 0.16, -1.05)
		_mark_heli_part(gunner, HELI_PART_GUNNER)
		heli.add_child(gunner)

		# 炮塔 + 舱门机枪：枪口朝机体局部 -Z，_aim_heli_gun() 每 0.3 秒把它转向目标。
		var gun_mount := Node3D.new()
		gun_mount.name = "HeliDoorGun" + suffix
		gun_mount.position = Vector3(1.08 * side, 0.04, -1.05)
		_mark_heli_part(gun_mount, HELI_PART_GUNNER)
		heli.add_child(gun_mount)
		_build_door_gun(gun_mount, side, gun_steel, vest, mark)

	# ---- 外挂架（ESSS）+ 挂架武器 -----------------------------------------
	# 左：7.62mm 三管急射机枪（内挂点）+ 火箭巢（外挂点）
	# 右：20mm 双管机炮（内挂点）+ 火箭巢（外挂点）
	# 和舱门炮手一样，架子和武器分别打 meta 标记，能各自隐藏。
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		_build_heli_pylon(heli, side, hull, panel, metal)
		if side < 0.0:
			_build_pylon_minigun(heli, side, metal, dark, vest)
		else:
			_build_pylon_cannon(heli, side, metal, dark, vest)
		_build_rocket_pod(heli, side, panel, dark, mark)

	# ---- 主旋翼：桨毂 + 4 片桨叶 + 半透明旋转盘 -----------------------------
	# 转速/写法沿用旧版（tween + as_relative，0.18 秒一圈 ≈ 333 rpm），不改成 _process 手写累加：
	# 旧写法的 tween 会随节点一起释放，不用另外 kill，也不受扫射 0.16 秒节拍影响。
	var rotor := Node3D.new()
	rotor.name = "MainRotor"
	rotor.position = Vector3(0.0, 1.06, 0.10)
	heli.add_child(rotor)
	# 旋翼轴整流。
	heli.add_child(_box(Vector3(0.36, 0.22, 0.36), Vector3(0.0, 0.96, 0.10), panel))
	var rotor_hub := _cylinder(0.27, 0.24, 8, panel)
	rotor_hub.mesh.set("top_radius", 0.24)
	rotor_hub.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rotor_hub.position = Vector3(0.0, 0.10, 0.0)
	rotor.add_child(rotor_hub)
	# 主旋翼半径：黑鹰的桨盘直径和机身长度几乎相等（16.4 m 对 15.3 m），
	# 而这里的机身是 9.16 米，所以半径取 4.82（直径 9.64）。
	# 旧值 3.55 只有机身长度的 78%，从侧面看像一架"小直升机"，这是改这个数的唯一原因。
	# 要再调，只动这一行：桨叶长度、桨尖位置、半透明桨盘三者都从这里算出来。
	const ROTOR_R := 4.82
	# 桨叶根部离桨毂中心留 0.25 米（真实桨叶不会顶到轴心）。
	var blade_len := ROTOR_R - 0.25
	for i in 4:
		var arm := Node3D.new()
		arm.rotation.y = deg_to_rad(90.0) * float(i)
		rotor.add_child(arm)
		var blade := _box(Vector3(0.34, 0.05, blade_len),
			Vector3(0.0, 0.0, -(0.25 + blade_len * 0.5)), dark)
		blade.rotation.x = deg_to_rad(-2.0)  # 一点点下垂，4 片桨叶不会像一块平板
		blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arm.add_child(blade)
		# 桨尖：0.45 米长的浅色块，是远处唯一还能看出"盘面在转"的线索。
		var tip := _box(Vector3(0.36, 0.06, 0.45),
			Vector3(0.0, 0.0, -(ROTOR_R - 0.225)), tip_mat)
		tip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arm.add_child(tip)
	# 旋翼盘：低不透明度的淡影，保留"在转"的观感又不遮机身。
	var disc := MeshInstance3D.new()
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = ROTOR_R + 0.03
	disc_mesh.bottom_radius = ROTOR_R + 0.03
	disc_mesh.height = 0.02
	disc_mesh.radial_segments = 20
	disc_mesh.rings = 1
	var disc_mat := _flat_material(Color(0.012, 0.013, 0.014))
	disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	disc_mat.albedo_color = Color(0.012, 0.013, 0.014, 0.18)
	disc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	disc_mesh.material = disc_mat
	disc.mesh = disc_mesh
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rotor.add_child(disc)
	# 旋翼自转：仍是旧写法。as_relative() 不能省——绝对值写法第二圈起等于停住。
	var spin := rotor.create_tween().set_loops()
	spin.tween_property(rotor, "rotation:y", TAU, 0.18).as_relative()

	# ---- 尾桨：4 片桨叶 + 淡透明盘，装在垂尾左侧 ----------------------------
	# 父节点绕 Z 转 -90°，让桨盘法线朝 -X（机身左侧）；桨盘再绕自己的 Y 轴自转。
	var tail_hub := Node3D.new()
	tail_hub.position = Vector3(-0.14, 1.04, 5.24)
	tail_hub.rotation.z = deg_to_rad(-90.0)
	heli.add_child(tail_hub)
	var tail_rotor := Node3D.new()
	tail_rotor.name = "TailRotor"
	tail_hub.add_child(tail_rotor)
	var tail_hub_mesh := _cylinder(0.12, 0.14, 8, panel)
	tail_hub_mesh.mesh.set("top_radius", 0.10)
	tail_hub_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tail_rotor.add_child(tail_hub_mesh)
	for i in 4:
		var tail_arm := Node3D.new()
		tail_arm.rotation.y = PI * 0.5 * float(i)
		tail_rotor.add_child(tail_arm)
		var tail_blade := _box(Vector3(0.09, 0.03, 0.96), Vector3(0.0, 0.0, -0.52), dark)
		tail_blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		tail_arm.add_child(tail_blade)
	var tail_disc := MeshInstance3D.new()
	var tail_disc_cyl := CylinderMesh.new()
	tail_disc_cyl.top_radius = 0.94
	tail_disc_cyl.bottom_radius = 0.94
	tail_disc_cyl.height = 0.02
	tail_disc_cyl.radial_segments = 14
	tail_disc_cyl.rings = 1
	# 尾桨盘正对镜头看，沿用主桨盘的不透明度会糊成一块灰板，这里单独调淡。
	var tail_disc_mat := _flat_material(Color(0.012, 0.013, 0.014))
	tail_disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tail_disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	tail_disc_mat.albedo_color = Color(0.012, 0.013, 0.014, 0.045)
	tail_disc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	tail_disc_cyl.material = tail_disc_mat
	tail_disc.mesh = tail_disc_cyl
	tail_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tail_rotor.add_child(tail_disc)
	# 尾桨比主旋翼快一倍多（0.10 秒一圈 ≈ 600 rpm），也是旧写法。
	var tail_spin := tail_rotor.create_tween().set_loops()
	tail_spin.tween_property(tail_rotor, "rotation:y", TAU, 0.10).as_relative()

	# 真实旋翼录音（Freesound "Helicopter Rotor Loop"，qubodup，CC0）：
	# 音源挂在机体上跟着飞，距离衰减与多普勒由引擎算，掠过时自然由远及近再远去。
	var engine := AudioStreamPlayer3D.new()
	engine.name = "HeliRotor"
	engine.stream = Sfx.heli_rotor_stream()
	if engine.stream != null:
		engine.autoplay = true
		engine.volume_db = 2.0
		engine.unit_size = 30.0
		engine.max_distance = 300.0
		engine.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
		heli.add_child(engine)

	# ---- 默认可见性（三个常量见文件顶部「可选部件」） -----------------------
	if not HELI_SHOW_GUNNERS:
		set_heli_part_visible(heli, HELI_PART_GUNNER, false)
	if not HELI_SHOW_PYLONS:
		set_heli_part_visible(heli, HELI_PART_PYLON, false)
	if not HELI_SHOW_PYLON_WEAPONS:
		set_heli_part_visible(heli, HELI_PART_WEAPON, false)

	return heli


## 外挂架本体（ESSS 短翼）：翼根接货舱侧壁上半部，短翼 + 两根挂梁 + 一根斜撑。
## 只搭结构，武器在 WeaponGunL / WeaponCannonR / RocketPodL/R 上单独挂（见下面三个函数），
## 这样"隐藏架子但保留武器"这种调试状态才成立。
## 带符号的幂：超椭圆截面用。保留符号，负半轴不会被 pow() 吃掉。
func _spow(v: float, e: float) -> float:
	if v >= 0.0:
		return pow(v, e)
	return -pow(-v, e)


## 这个四边形是不是落在舱门洞里（门洞里的整块跳过，机身就是开口的）。
func _heli_in_door(p: Vector3, door: Dictionary) -> bool:
	if door.is_empty():
		return false
	if p.z < float(door["z0"]) or p.z > float(door["z1"]):
		return false
	if p.y < float(door["y0"]) or p.y > float(door["y1"]):
		return false
	return absf(p.x) > float(door["x"])


## 这个四边形是不是玻璃（风挡 / 侧窗）。
func _heli_is_glass(p: Vector3, zones: Array) -> bool:
	for z in zones:
		if p.z < float(z[0]) or p.z > float(z[1]):
			continue
		if p.y < float(z[2]) or p.y > float(z[3]):
			continue
		var ax := absf(p.x)
		if ax < float(z[4]) or ax > float(z[5]):
			continue
		return true
	return false


## 按 (z, y) 平面上的多边形挤出成一块薄板（沿 X 给厚度）。
## 垂尾、平尾这种"斜着削出来的翼面"用它；方块无论怎么转都还是一块砖。
## 点的顺序随意：每个三角面都按"远离截面中心"重新定一次朝向，
## 所以不用操心顺/逆时针，也不会出现一面亮一面死黑。
func _plate(points: Array, thickness: float, mat: Material) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var h := thickness * 0.5
	var n := points.size()
	var ctr := Vector2.ZERO
	for p in points:
		ctr += p
	ctr /= float(n)

	# 两个端面（±X）：多边形是凸的，扇形三角化就够。
	for sx in [-1.0, 1.0]:
		var nx := Vector3(float(sx), 0.0, 0.0)
		for k in range(1, n - 1):
			var p0: Vector2 = points[0]
			var p1: Vector2 = points[k]
			var p2: Vector2 = points[k + 1]
			var v0 := Vector3(h * float(sx), p0.y, p0.x)
			var v1 := Vector3(h * float(sx), p1.y, p1.x)
			var v2 := Vector3(h * float(sx), p2.y, p2.x)
			if (v1 - v0).cross(v2 - v0).dot(nx) < 0.0:
				var tmp := v1
				v1 = v2
				v2 = tmp
			st.set_normal(nx)
			st.add_vertex(v0)
			st.set_normal(nx)
			st.add_vertex(v1)
			st.set_normal(nx)
			st.add_vertex(v2)

	# 侧壁：相邻两点之间拉一块矩形。
	for i in n:
		var a: Vector2 = points[i]
		var b: Vector2 = points[(i + 1) % n]
		var edge := b - a
		var out2 := Vector2(edge.y, -edge.x).normalized()
		if out2.dot((a + b) * 0.5 - ctr) < 0.0:
			out2 = -out2
		var nrm := Vector3(0.0, out2.y, out2.x)
		var q := [Vector3(-h, a.y, a.x), Vector3(-h, b.y, b.x),
			Vector3(h, b.y, b.x), Vector3(h, a.y, a.x)]
		for k in [[0, 1, 2], [0, 2, 3]]:
			for idx in k:
				st.set_normal(nrm)
				st.add_vertex(q[idx])

	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat
	return mi


## 机身壳体：把一串横截面放样成一张曲面。
## 分成两个 SurfaceTool（蒙皮 / 玻璃）分别提交——SurfaceTool 一次 commit 只能出一个材质，
## 所以要玻璃就得单独一份网格，好处是两者严丝合缝贴在同一个曲面上。
## 返回一个 Node3D，里面最多两个 MeshInstance3D。法线全部自动生成（曲面是光滑的）。
func _loft_hull(sections: Array, hull: Material, glass: Material,
		glass_zones: Array, door: Dictionary) -> Node3D:
	var root := Node3D.new()
	root.name = "Hull"
	# 24 边：再密看不出区别，少一圈侧壁就不够平（舱门框要贴在侧壁上）。
	const SEG := 24
	var rings: Array = []
	for sec in sections:
		var ring: Array = []
		var z := float(sec[0])
		var cy := float(sec[1])
		var w := float(sec[2])
		var ht := float(sec[3])
		var hb := float(sec[4])
		var ex := float(sec[5])
		for i in SEG:
			var t := TAU * float(i) / float(SEG)
			var c := cos(t)
			var sn := sin(t)
			var hh := ht if sn >= 0.0 else hb
			ring.append(Vector3(w * _spow(c, ex), cy + hh * _spow(sn, ex), z))
		rings.append(ring)

	var st_hull := SurfaceTool.new()
	st_hull.begin(Mesh.PRIMITIVE_TRIANGLES)
	var st_glass := SurfaceTool.new()
	st_glass.begin(Mesh.PRIMITIVE_TRIANGLES)

	for r in rings.size() - 1:
		var ra: Array = rings[r]
		var rb: Array = rings[r + 1]
		for i in SEG:
			var j := (i + 1) % SEG
			var a: Vector3 = ra[i]
			var b: Vector3 = ra[j]
			var c2: Vector3 = rb[j]
			var d: Vector3 = rb[i]
			var mid := (a + b + c2 + d) * 0.25
			if _heli_in_door(mid, door):
				continue
			var st := st_glass if _heli_is_glass(mid, glass_zones) else st_hull
			# 绕向：Godot 的正面是**顺时针**，所以顺序是 a→c→b（不是直觉上的 a→b→c）。
			# 写反了不会报错，只会让整个机身从外面看是"透明"的——只能看见对面内壁，
			# 腹部还会直接看进舱里。这个坑踩过一次，别再改顺序。
			st.add_vertex(a)
			st.add_vertex(c2)
			st.add_vertex(b)
			st.add_vertex(a)
			st.add_vertex(d)
			st.add_vertex(c2)

	# 首尾封口：两端各用一个扇形封住（鼻尖 / 尾梁末端），否则能直接看进空壳里。
	for cap in [[0, -1.0], [rings.size() - 1, 1.0]]:
		var ri := int(cap[0])
		var facing := float(cap[1])
		var ring: Array = rings[ri]
		var center := Vector3.ZERO
		for v in ring:
			center += v
		center /= float(ring.size())
		for i in SEG:
			var j := (i + 1) % SEG
			var a: Vector3 = ring[i]
			var b: Vector3 = ring[j]
			if facing < 0.0:
				st_hull.add_vertex(center)
				st_hull.add_vertex(a)
				st_hull.add_vertex(b)
			else:
				st_hull.add_vertex(center)
				st_hull.add_vertex(b)
				st_hull.add_vertex(a)

	for pair in [[st_hull, hull], [st_glass, glass]]:
		var st: SurfaceTool = pair[0]
		st.generate_normals()
		var mi := MeshInstance3D.new()
		mi.mesh = st.commit()
		if mi.mesh != null and (mi.mesh as ArrayMesh).get_surface_count() > 0:
			mi.material_override = pair[1]
			root.add_child(mi)
	return root


func _build_heli_pylon(heli: Node3D, side: float, hull: Material, panel: Material,
		metal: Material) -> Node3D:
	var pylon := Node3D.new()
	pylon.name = "PylonL" if side < 0.0 else "PylonR"
	_mark_heli_part(pylon, HELI_PART_PYLON)
	heli.add_child(pylon)
	# 短翼：外端略上翘 5°（真实 ESSS 装在货舱侧壁上半部，翼下再挂梁）。
	var wing := _box(Vector3(1.34, 0.12, 0.88), Vector3(1.02 * side, 0.06, HELI_PYLON_Z), panel)
	wing.rotation.z = deg_to_rad(5.0 * side)
	pylon.add_child(wing)
	# 翼根整流罩 + 斜撑杆（从机腹斜拉到翼下，剪影里是 ESSS 的标志性三角）。
	pylon.add_child(_box(Vector3(0.32, 0.28, 0.72), Vector3(0.74 * side, 0.02, HELI_PYLON_Z), hull))
	var strut := _box(Vector3(0.48, 0.08, 0.10), Vector3(0.94 * side, -0.26, HELI_PYLON_Z + 0.04), metal)
	strut.rotation.z = deg_to_rad(-26.0 * side)
	pylon.add_child(strut)
	# 两根挂梁：内侧挂机枪/机炮，外侧挂火箭巢。
	for station in [1.16, 1.62]:
		pylon.add_child(_box(Vector3(0.22, 0.14, 0.46),
			Vector3(float(station) * side, -0.12, HELI_PYLON_Z), hull))
	return pylon


## 左侧外挂 7.62mm 三管急射机枪（M134 轮廓）：机匣圆筒 + 三根枪管 + 弹鼓 + 弹链。
## 节点名 WeaponGunL，muzzle_z = -1.05：以后要给它接火控，直接拿这个节点当炮塔即可
## （_aim_heli_gun / _heli_muzzle_pos 都按"局部 -Z 是枪口"处理）。
func _build_pylon_minigun(heli: Node3D, side: float, metal: Material, dark: Material,
		vest: Material) -> Node3D:
	var gun := Node3D.new()
	gun.name = "WeaponGunL"
	_mark_heli_part(gun, HELI_PART_WEAPON)
	gun.set_meta("muzzle_z", -1.05)
	gun.position = Vector3(1.16 * side, -0.36, HELI_PYLON_Z)
	heli.add_child(gun)
	# 机匣：横卧圆筒 + 顶部供弹盖（三管机枪的机匣是圆的，不是方盒子）。
	var receiver := _cylinder(0.13, 0.62, 10, dark)
	receiver.rotation.x = deg_to_rad(90.0)
	receiver.position = Vector3(0.0, 0.0, 0.06)
	gun.add_child(receiver)
	gun.add_child(_box(Vector3(0.20, 0.10, 0.30), Vector3(0.0, 0.12, 0.06), metal))
	# 弹鼓 + 从弹鼓爬到机匣的弹链。
	var drum := _cylinder(0.16, 0.20, 10, vest)
	drum.rotation.z = deg_to_rad(90.0)
	drum.position = Vector3(0.14 * side, -0.02, 0.24)
	gun.add_child(drum)
	var feed := _box(Vector3(0.07, 0.07, 0.30), Vector3(0.06 * side, -0.02, 0.30), metal)
	feed.rotation.x = deg_to_rad(24.0)
	gun.add_child(feed)
	# 三根枪管：绕枪轴 120° 均匀分布，整组自转（旧写法同样的 tween）。
	var cluster := Node3D.new()
	cluster.name = "Barrels"
	cluster.position = Vector3(0.0, 0.0, -0.28)
	gun.add_child(cluster)
	for i in 3:
		var barrel := _cylinder(0.024, 0.80, 6, dark)
		barrel.rotation.x = deg_to_rad(90.0)
		var ang := TAU * float(i) / 3.0
		barrel.position = Vector3(cos(ang) * 0.052, sin(ang) * 0.052, -0.40)
		cluster.add_child(barrel)
	var cluster_spin := cluster.create_tween().set_loops()
	cluster_spin.tween_property(cluster, "rotation:z", TAU, 0.5).as_relative()
	# 枪口火光 + 3D 音源：和舱门机枪同一套接口（_flash_heli_muzzle / _play_heli_gun）。
	_add_gun_fx(gun, Vector3(0.0, 0.0, -1.02), 0.6)
	return gun


## 右侧外挂 20mm 双管机炮（炮塔吊舱轮廓）：方机匣 + 两根粗炮管 + 炮口制退器 + 弹箱。
## 节点名 WeaponCannonR，muzzle_z = -1.12。
func _build_pylon_cannon(heli: Node3D, side: float, metal: Material, dark: Material,
		vest: Material) -> Node3D:
	var gun := Node3D.new()
	gun.name = "WeaponCannonR"
	_mark_heli_part(gun, HELI_PART_WEAPON)
	gun.set_meta("muzzle_z", -1.12)
	gun.position = Vector3(1.16 * side, -0.36, HELI_PYLON_Z)
	heli.add_child(gun)
	# 机匣：方箱（机炮不是圆筒），上面一块散热盖板。
	gun.add_child(_box(Vector3(0.28, 0.26, 0.74), Vector3(0.0, 0.0, 0.04), dark))
	gun.add_child(_box(Vector3(0.30, 0.06, 0.40), Vector3(0.0, 0.15, 0.02), metal))
	# 弹箱：挂在机匣后下方，带一条短供弹槽。
	gun.add_child(_box(Vector3(0.22, 0.22, 0.34), Vector3(0.0, -0.20, 0.24), vest))
	# 两根炮管：口径明显比机枪粗（0.045 vs 0.024），远看也能分出哪边是机炮。
	var cluster := Node3D.new()
	cluster.name = "Barrels"
	cluster.position = Vector3(0.0, 0.0, -0.34)
	gun.add_child(cluster)
	for barrel_side in [-1.0, 1.0]:
		var barrel := _cylinder(0.045, 0.92, 8, metal)
		barrel.rotation.x = deg_to_rad(90.0)
		barrel.position = Vector3(0.075 * float(barrel_side), 0.0, -0.46)
		cluster.add_child(barrel)
		# 炮口制退器。
		var brake := _cylinder(0.062, 0.14, 8, dark)
		brake.rotation.x = deg_to_rad(90.0)
		brake.position = Vector3(0.075 * float(barrel_side), 0.0, -0.96)
		cluster.add_child(brake)
	_add_gun_fx(gun, Vector3(0.0, 0.0, -1.12), 0.7)
	return gun


## 火箭巢（7 管）：两侧外挂点各一具，巢口朝机头（-Z）。
## 节点名 RocketPodL/R。以后要打火箭弹，就从这里取发射方向与巢口位置。
func _build_rocket_pod(heli: Node3D, side: float, panel: Material, dark: Material,
		mark: Material) -> Node3D:
	var pod := Node3D.new()
	pod.name = "RocketPodL" if side < 0.0 else "RocketPodR"
	_mark_heli_part(pod, HELI_PART_WEAPON)
	pod.position = Vector3(1.62 * side, -0.40, HELI_PYLON_Z)
	heli.add_child(pod)
	# 巢体 + 前端加强环 + 挂耳。
	var body := _cylinder(0.24, 1.02, 12, panel)
	body.rotation.x = deg_to_rad(90.0)
	pod.add_child(body)
	var rim := _cylinder(0.252, 0.07, 12, mark)
	rim.rotation.x = deg_to_rad(90.0)
	rim.position = Vector3(0.0, 0.0, -0.49)
	pod.add_child(rim)
	pod.add_child(_box(Vector3(0.12, 0.14, 0.30), Vector3(0.0, 0.26, 0.10), dark))
	# 巢口：中间 1 管 + 外围 6 管（7 管巢），每个口都是一小段深色圆筒。
	var tubes := Node3D.new()
	tubes.name = "Tubes"
	tubes.position = Vector3(0.0, 0.0, -0.50)
	pod.add_child(tubes)
	var holes: Array = [Vector3.ZERO]
	for i in 6:
		var ang := TAU * float(i) / 6.0
		holes.append(Vector3(cos(ang) * 0.13, sin(ang) * 0.13, 0.0))
	for hole in holes:
		var tube := _cylinder(0.058, 0.10, 8, dark)
		tube.rotation.x = deg_to_rad(90.0)
		tube.position = (hole as Vector3) + Vector3(0.0, 0.0, -0.02)
		tubes.add_child(tube)
	return pod


## 枪口火光 + 3D 音源：舱门机枪和外挂机枪/机炮共用，
## 保证"炮手被隐藏、火力改从挂架出"时，火光和枪声不跟着一起消失。
func _add_gun_fx(gun_mount: Node3D, muzzle_pos: Vector3, flash_energy: float) -> void:
	var flash := OmniLight3D.new()
	flash.name = "MuzzleFlash"
	flash.position = muzzle_pos
	flash.light_color = Color(1.0, 0.72, 0.3)
	flash.light_energy = 0.0
	flash.omni_range = 8.0
	flash.shadow_enabled = false
	flash.set_meta("flash_energy", flash_energy)
	gun_mount.add_child(flash)
	var audio := AudioStreamPlayer3D.new()
	audio.name = "GunAudio"
	audio.stream = Sfx.stream_for("m249")
	audio.volume_db = -3.0
	audio.unit_size = 34.0
	audio.max_distance = 420.0
	audio.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	audio.max_polyphony = 4
	gun_mount.add_child(audio)


## 舱门机枪（M249 轮廓）：机匣 + 提把 + 前托 + 长枪管 + 消焰器 + 折叠两脚架 +
## 弹箱与三段弹链 + 枪口火光。左右各一份，弹箱挂在各自朝舱内那一侧。
func _build_door_gun(gun_mount: Node3D, side: float,
		gun_steel: Material, vest: Material, warn: Material) -> void:
	gun_mount.add_child(_box(Vector3(0.15, 0.17, 0.62), Vector3(0.0, 0.0, -0.10), gun_steel))
	gun_mount.add_child(_box(Vector3(0.06, 0.06, 0.26), Vector3(0.0, 0.12, -0.06), gun_steel))
	gun_mount.add_child(_box(Vector3(0.10, 0.10, 0.34), Vector3(0.0, 0.01, -0.62), gun_steel))
	var barrel := MeshInstance3D.new()
	var barrel_mesh := CylinderMesh.new()
	barrel_mesh.top_radius = 0.035
	barrel_mesh.bottom_radius = 0.035
	barrel_mesh.height = 0.86
	barrel_mesh.radial_segments = 8
	barrel_mesh.rings = 1
	barrel_mesh.material = gun_steel
	barrel.mesh = barrel_mesh
	# CylinderMesh 沿 Y，绕 X 转 90° 摆到 -Z 方向（枪口朝前）。
	barrel.rotation.x = deg_to_rad(90.0)
	barrel.position = Vector3(0.0, 0.01, -0.92)
	gun_mount.add_child(barrel)
	# 消焰器
	gun_mount.add_child(_box(Vector3(0.09, 0.09, 0.10), Vector3(0.0, 0.01, -1.34), gun_steel))
	# 折叠的两脚架：贴在枪管下方，两根细杆。
	for bipod_side in [-1.0, 1.0]:
		var leg := _box(Vector3(0.03, 0.03, 0.34), Vector3(0.05 * bipod_side, -0.07, -0.66), gun_steel)
		leg.rotation.y = deg_to_rad(8.0 * bipod_side)
		gun_mount.add_child(leg)
	# 弹箱挂在机匣下方 + 一条弹链从弹箱爬进供弹口（三小段，斜着叠）。
	gun_mount.add_child(_box(Vector3(0.20, 0.24, 0.26), Vector3(0.16 * side, -0.22, 0.02), vest))
	var belt_prev := Vector3(0.10 * side, -0.10, -0.04)
	for belt_i in 3:
		var belt := _box(Vector3(0.05, 0.05, 0.16), belt_prev, warn)
		belt.rotation.x = deg_to_rad(-24.0 - 10.0 * float(belt_i))
		gun_mount.add_child(belt)
		belt_prev += Vector3(0.0, 0.07, -0.13)
	# 枪口火焰：平时熄灭，_flash_heli_muzzle() 每发点亮 0.06 秒。
	var flash := OmniLight3D.new()
	flash.name = "MuzzleFlash"
	flash.position = Vector3(0.0, 0.0, -1.35)
	flash.light_color = Color(1.0, 0.72, 0.3)
	flash.light_energy = 0.0
	flash.omni_range = 8.0
	flash.shadow_enabled = false
	gun_mount.add_child(flash)
	# 枪声专用 3D 音源：挂在炮塔上，跟机体一起移动。
	# 不用 Sfx.play_at 的公共 3D 池（unit_size 8 / max_distance 80）：
	# 直升机在 26 米高空，公共池衰减完只剩闷响，玩家根本听不出"直升机在打枪"。
	var audio := AudioStreamPlayer3D.new()
	audio.name = "GunAudio"
	audio.stream = Sfx.stream_for("m249")
	audio.volume_db = -3.0
	audio.unit_size = 34.0
	audio.max_distance = 420.0
	audio.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	audio.max_polyphony = 4
	gun_mount.add_child(audio)

## 炮手还在不在：死了以后扫射循环当弹链打空处理，直升机按正常航路离场。
func _heli_gunner_dead(gunner: HeliGunner) -> bool:
	return gunner != null and is_instance_valid(gunner) and gunner.is_dead()


## 任意一名炮手倒下就整趟撤退：两个位置共用一条弹链和一条返航线，
## 一边空出来继续盘旋既不合理，也让玩家觉得"打了一个没用"。
func _heli_any_gunner_dead(states: Array) -> bool:
	for state in states:
		var who: HeliGunner = state.get("gunner")
		if _heli_gunner_dead(who):
			return true
	return false


## 单发伤害取 RPK 的基础弹数值：口径表 7.62×39 的 60 伤 × RPK 自己的 damage_scale。
## 直接读武器表而不是写死 60，步枪平衡一改这边自动跟上；表取不到时才用常量兜底。
func _heli_round_damage() -> float:
	var rpk: WeaponDef = WeaponDefs.by_id("rpk")
	if rpk == null:
		return HELI_DAMAGE
	return maxf(1.0, Items.caliber_damage(rpk.caliber_id) * rpk.damage_scale)


## 炮手枪口的世界坐标：炮塔节点局部 -Z 方向、距节点 muzzle_z 米处（枪管末端）。
## 舱门机枪的枪口在 -1.35 米；外挂机枪/机炮长度不同，各自在建模型时用 meta 写死，
## 这样"炮手换成挂架武器开火"时枪口位置仍然贴着枪管口，曳光不会从半空中冒出来。
func _heli_muzzle_pos(gun_mount: Node3D) -> Vector3:
	if gun_mount == null or not is_instance_valid(gun_mount):
		return Vector3.ZERO
	var muzzle_z := -1.35
	if gun_mount.has_meta("muzzle_z"):
		muzzle_z = float(gun_mount.get_meta("muzzle_z"))
	return gun_mount.to_global(Vector3(0.0, 0.0, muzzle_z))


## 攻击挂点：优先舱门机枪；炮手被隐藏时自动退到外挂架武器。
## 为什么要有这一层：炮手、外挂架、挂架武器都能单独隐藏（见 HELI_PART_*），
## 隐藏炮手只是外观选择，不能顺手把"直升机扫射"这个机制也删掉。
## 顺序：舱门机枪（看得见）→ 左侧三管机枪 → 右侧 20mm 机炮 → 舱门机枪（兜底）。
func _heli_attack_mount(heli: Node3D, suffix: String) -> Node3D:
	var door := heli.get_node_or_null("HeliDoorGun" + suffix) as Node3D
	if door != null and door.is_visible_in_tree():
		return door
	var fallback_name := "WeaponGunL" if suffix == "L" else "WeaponCannonR"
	var alt := heli.get_node_or_null(fallback_name) as Node3D
	if alt != null and alt.is_visible_in_tree():
		return alt
	# 都不可见：仍然返回舱门炮塔。机制优先于外观，否则整趟支援会变成空飞。
	return door



## 炮塔转向：每帧向目标朝向插值（索敌 0.3 秒一档，炮塔不该瞬移）。
## 用 global_basis 而不是 rotation，因为炮塔跟着机体一起转。
func _aim_heli_gun(gun_mount: Node3D, aim_point: Vector3) -> void:
	var dir := aim_point - gun_mount.global_position
	if dir.length() < 0.5:
		return
	var want := Basis.looking_at(dir.normalized(), Vector3.UP)
	# Basis.slerp 内部要转四元数，输入必须已经正交归一；机体带着 29° 坡度和俯仰在转，
	# 上一帧 slerp 出来的基在浮点误差下会差一点点，直接 slerp 会刷
	# "Basis must be normalized in order to be casted to a Quaternion"。
	gun_mount.global_basis = gun_mount.global_basis.orthonormalized().slerp(want, 0.3)


## 枪口火光：点亮后 0.06 秒衰减。同一盏灯只留一个 tween，避免 100 发堆 100 个。
func _flash_heli_muzzle(gun_mount: Node3D) -> void:
	if gun_mount == null or not is_instance_valid(gun_mount):
		return
	var flash := gun_mount.get_node_or_null("MuzzleFlash") as OmniLight3D
	if flash == null:
		return
	var old: Tween = null
	# 不能用 get_meta("tw", null)：Godot 4 里默认值传 null 等于没传，缺 key 时会报 ERROR。
	if flash.has_meta("tw"):
		old = flash.get_meta("tw") as Tween
	if old != null and old.is_valid():
		old.kill()
	flash.light_energy = float(flash.get_meta("flash_energy", 5.0))
	var tw := flash.create_tween()
	flash.set_meta("tw", tw)
	tw.tween_property(flash, "light_energy", 0.0, 0.06)


## 舱门机枪开火声：真实的 M249 采样（audio/CREDITS.md）。
## 每发都放，但用的是炮塔自带的 GunAudio 音源（unit_size 34 / 420 米），
## 不占公共 3D 池；音量由引擎按距离衰减，机身掠过时自然由响到轻。
## 音高带一点随机，避免两门机枪同拍时听成电子音。
func _play_heli_gun(gun_mount: Node3D, muzzle: Vector3, shot_index: int) -> void:
	if shot_index % HELI_GUN_SOUND_EVERY != 0:
		return
	var audio := gun_mount.get_node_or_null("GunAudio") as AudioStreamPlayer3D
	if audio == null:
		Sfx.play_at("m249", muzzle, 2.0, randf_range(0.94, 1.04))
		return
	# 0.88 是 Sfx 里 M249 的基准音高（枪械映射），自建播放器要自己乘上去。
	audio.pitch_scale = randf_range(0.83, 0.92)
	audio.play()


## 炮手视线：枪口到目标头部的射线，中途撞墙/车就不打。
## 80 米视距必须配这一条，否则炮塔会隔着楼打人。
func _heli_has_los(from: Vector3, body: Node3D) -> bool:
	var vp := get_viewport()
	if vp == null or vp.world_3d == null:
		return true
	var to := body.global_position + Vector3(0.0, 1.0, 0.0)
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	if body is CollisionObject3D:
		q.exclude = [(body as CollisionObject3D).get_rid()]
	return vp.world_3d.direct_space_state.intersect_ray(q).is_empty()


func _box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	return mi


func _flat_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	return mat


## 圆筒件（枪管、火箭巢、轮子、旋翼轴）。CylinderMesh 沿本地 Y 轴，
## 要横过来（枪管朝 -Z）由调用方 rotation.x = 90°；要当轮子（轴向 X）用 rotation.z = 90°。
func _cylinder(radius: float, height: float, segments: int, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	mesh.material = mat
	mi.mesh = mesh
	return mi


## ---- 无人机侦察 ------------------------------------------------------------
## 头顶盘旋的固定翼无人机：从落点最近的地图边外切进来，绕投放点转圈。
## 窗口内每 0.6 秒扫一次 18 米内的人形（敌人 + 联机替身），逐个打亮标；
## 目标出圈后亮标再保留 3 秒，窗口到期沿切线飞出去，标记全清。
func _run_drone_recon(pos: Vector3, visual_only := false) -> void:
	await get_tree().create_timer(DRONE_DELAY).timeout
	_arrive("drone", pos)
	var root := _scene_root()
	if root == null:
		return
	var pivot := Node3D.new()
	pivot.name = "ReconUAV"
	root.add_child(pivot)
	pivot.global_position = pos + Vector3(0.0, DRONE_EYE_HEIGHT, 0.0)
	var uav := _build_recon_uav()
	pivot.add_child(uav)
	# 转轴初相位取「入圈点朝最近那条地图边」：圆周参数化后局部 +X 恒为入圈点，
	# 机体局部 -Z 就是绕行切线方向，机头不用再额外掰 90°（旧代码掰了，一直斜着飞）。
	var bounds := _play_bounds_around(pos)
	var out_dir := _heli_edge_dir(bounds, pos)
	pivot.rotation.y = atan2(-out_dir.z, out_dir.x)
	var entry_world := pivot.to_global(Vector3(DRONE_ORBIT_RADIUS, 0.0, 0.0))
	# 进场：从边界外沿外法线切进来，起点再抬高 DRONE_APPROACH_CLIMB 米压下滑角。
	var start_world := _heli_approach_start(bounds, out_dir, entry_world) \
		+ Vector3(0.0, DRONE_APPROACH_CLIMB, 0.0)
	uav.position = pivot.to_local(start_world)
	# 进场机头朝飞行方向（-out_dir）。机体局部 -Z 是机头，世界朝向应为 atan2(out_dir.x, out_dir.z)；
	# uav 挂在已转过 pivot.rotation.y 的 pivot 下面，这里要写局部角，所以先减掉父节点的朝向，
	# 否则进场的机头会偏掉一个 pivot 角——偏到 90° 时整架飞机是侧着平移进来的（盘旋本身没问题）。
	uav.rotation = Vector3(0.0, atan2(out_dir.x, out_dir.z) - pivot.rotation.y, 0.0)
	_attach_uav_audio(uav)
	var fly_in := uav.create_tween()
	fly_in.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	fly_in.tween_property(uav, "position", Vector3(DRONE_ORBIT_RADIUS, 0.0, 0.0), DRONE_FLY_IN)
	await fly_in.finished
	if not is_instance_valid(uav) or not is_instance_valid(pivot):
		return
	# 入圈：机头掰到切线、机身压 18° 坡度（固定翼盘旋），然后才开始绕圈。
	var turn_in := uav.create_tween()
	turn_in.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	turn_in.tween_property(uav, "rotation", Vector3(0.0, 0.0, deg_to_rad(18.0)), DRONE_TURN_IN)
	await turn_in.finished
	if not is_instance_valid(uav) or not is_instance_valid(pivot):
		return
	var spin := pivot.create_tween().set_loops()
	spin.tween_property(pivot, "rotation:y", TAU, DRONE_ORBIT_PERIOD)

	# 侦察圈从「无人机就位」开始生效，窗口结束立刻撤掉（小地图每 0.12 秒重绘，跟着消失）。
	drone_recon_center = pos
	drone_recon_active = true
	var until := _now() + DRONE_DURATION
	while _now() < until:
		_refresh_recon_marks(pos)
		# 名单由主机每 tick 重算并广播：3 秒宽限已在主机侧算好，
		# 客户端只要照名单挂标/摘标，两端必然一致。
		if not visual_only and Net.online() and multiplayer.is_server():
			Net.broadcast_recon_targets(pos, _marked_indices())
		await get_tree().create_timer(0.6).timeout
	# 窗口到期：脱盘旋转轴沿机头方向直线飞出，再清标记。飞机不原地消失。
	if is_instance_valid(uav) and is_instance_valid(root):
		var exit_from := uav.global_position
		var exit_dir := -uav.global_transform.basis.z.normalized()
		uav.reparent(root, true)
		var fly_out := uav.create_tween()
		fly_out.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		fly_out.tween_property(uav, "global_position",
			exit_from + exit_dir * DRONE_EXIT_DISTANCE, DRONE_EXIT_TIME)
		fly_out.tween_callback(uav.queue_free)
	drone_recon_active = false
	_clear_recon_marks()
	if is_instance_valid(pivot):
		pivot.queue_free()


## 无人机的涡桨声：挂在机体上跟着飞，3D 衰减负责由远及近再远去。
## 项目里没有活塞/涡桨小飞机的实录素材，复用 C130 的合成涡桨循环，提高音高做小型机感。
func _attach_uav_audio(uav: Node3D) -> void:
	var engine := AudioStreamPlayer3D.new()
	engine.name = "UavEngine"
	engine.stream = Sfx.c130_loop()
	engine.unit_size = 20.0
	engine.max_distance = 420.0
	engine.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	engine.volume_db = -4.0
	engine.pitch_scale = 1.35
	uav.add_child(engine)
	engine.play()


## 无人机机体：八棱柱机身 + 主翼 + 平尾 + 垂尾 + 机头航灯。机头朝局部 -Z。
func _build_recon_uav() -> Node3D:
	var plane := Node3D.new()
	plane.name = "ReconUAVMesh"
	var skin := _flat_material(Color(0.56, 0.59, 0.62))
	# 机身：细长八棱柱。
	var body := MeshInstance3D.new()
	var body_mesh := CylinderMesh.new()
	body_mesh.top_radius = 0.22
	body_mesh.bottom_radius = 0.22
	body_mesh.height = 6.4
	body_mesh.radial_segments = 8
	body_mesh.rings = 1
	body_mesh.material = skin
	body.rotation_degrees = Vector3(90, 0, 0)
	body.mesh = body_mesh
	plane.add_child(body)
	# 高展弦比主翼 + 平尾 + 垂尾。
	plane.add_child(_box(Vector3(11.0, 0.10, 1.5), Vector3(0, 0, -0.3), skin))
	plane.add_child(_box(Vector3(3.6, 0.09, 0.9), Vector3(0, 0, 2.7), skin))
	plane.add_child(_box(Vector3(0.10, 1.0, 1.1), Vector3(0, 0.5, 2.8), skin))
	# 机头航灯：夜里能看见它在头顶转圈。
	var lamp_mat := _flat_material(Color(0.55, 0.06, 0.04))
	lamp_mat.emission_enabled = true
	lamp_mat.emission = Color(1.0, 0.15, 0.1)
	lamp_mat.emission_energy_multiplier = 3.0
	var lamp := MeshInstance3D.new()
	var lamp_mesh := SphereMesh.new()
	lamp_mesh.radius = 0.16
	lamp_mesh.height = 0.32
	lamp_mesh.material = lamp_mat
	lamp.mesh = lamp_mesh
	lamp.position = Vector3(0, 0, -3.0)
	plane.add_child(lamp)
	return plane


## 侦察半径（米）：小地图画圈与 AI/HUD 取数都用它，避免两处各写一个常量。
func drone_recon_radius() -> float:
	return DRONE_RADIUS


## 当前挂着的亮标数量。冒烟用它验「走出半径后 3 秒宽限 / 到期全清」。
func recon_mark_count() -> int:
	var n := 0
	for e in _recon_marks.keys():
		if is_instance_valid(e) and e.get("recon_revealed") == true:
			n += 1
	return n


## 当前该打标的目标下标（已含 3 秒宽限）。主机广播它，客户端照单挂标。
func _marked_indices() -> PackedInt32Array:
	var out := PackedInt32Array()
	var nodes := _ordered_enemies()
	for i in nodes.size():
		var body := nodes[i] as Node3D
		if body != null and _recon_marks.has(body):
			out.append(i)
	return out


## 敌人节点按名字排序，保证两端顺序一致。
func _ordered_enemies() -> Array:
	# 人形池 = 敌人 + 联机替身（PVP 对手 / 队友）。本地玩家不打自己的标。
	var nodes: Array = []
	for group_name in ["enemies", "remote_players"]:
		for e in get_tree().get_nodes_in_group(String(group_name)):
			if is_instance_valid(e):
				nodes.append(e)
	nodes.sort_custom(func(a, b) -> bool: return String(a.name) < String(b.name))
	return nodes


## 把范围内的敌人逐个打标。已经在表里的跳过，所以每 0.6 秒刷一次不会重复加。
func _refresh_recon_marks(center: Vector3) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var nodes := _ordered_enemies()
	# 联机客户端用主机下发的名单（宽限已在主机侧算好）；单机/主机自己按半径扫。
	var remote := Net.online() and not multiplayer.is_server() and not _remote_recon.is_empty()
	if remote:
		var picked: Array = []
		for raw_index in _remote_recon.get("indices", PackedInt32Array()):
			var index := int(raw_index)
			if index >= 0 and index < nodes.size():
				picked.append(nodes[index])
		nodes = picked
	var now := _now()
	# 视点在无人机那一层。不能只从「落点正上方」往下打一条射线：
	# 侦察机是在 42 米半径上绕圈飞的，只要落点旁有一栋楼的屋顶盖在正上方，
	# 全圈敌人都会被这一条射线判成「看不见」——实测随地图生成会整趟侦察一个都不打。
	# 所以按「正上方 + 四个绕圈象限」各打一条，任意一条通就算看见。
	var eyes: Array[Vector3] = [center + Vector3(0.0, DRONE_EYE_HEIGHT, 0.0)]
	for i in 4:
		var a := TAU * float(i) / 4.0
		eyes.append(center + Vector3(cos(a) * DRONE_ORBIT_RADIUS, DRONE_EYE_HEIGHT,
			sin(a) * DRONE_ORBIT_RADIUS))
	for e in nodes:
		if not is_instance_valid(e):
			continue
		var body := e as Node3D
		if body == null:
			continue
		# 远端名单模式下，名单里的人直接算「刚看见」，不再二次比距离和视线。
		if not remote and body.global_position.distance_to(center) > DRONE_RADIUS:
			continue
		if not remote and not _recon_sight_any(eyes, body):
			continue
		_recon_seen[e] = now
		e.set("recon_revealed", true)
		if not _recon_marks.has(e):
			_recon_marks[e] = true
			drone_marks += 1
	# 宽限：走出半径后 3 秒内标记还在，超过才摘；节点没了立刻清。
	var expired: Array = []
	for e in _recon_marks.keys():
		if not is_instance_valid(e):
			expired.append(e)
			continue
		if now - float(_recon_seen.get(e, 0.0)) > RECON_GRACE:
			expired.append(e)
	for e in expired:
		if is_instance_valid(e):
			e.set("recon_revealed", false)
		_recon_marks.erase(e)
		_recon_seen.erase(e)


## 多个机位任意一个能看见就算看见（绕圈飞行的近似）。
func _recon_sight_any(eyes: Array[Vector3], body: Node3D) -> bool:
	for eye in eyes:
		if _recon_has_sight(eye, body):
			return true
	return false


## 真实视线：从无人机高度打一条到头部，只查静态层（建筑/地形）。
## 敌人自己在别的层，所以不会自己挡自己。
func _recon_has_sight(eye: Vector3, body: Node3D) -> bool:
	if not is_inside_tree():
		return false
	var space := body.get_world_3d().direct_space_state
	if space == null:
		return false
	var head = body.get("head")
	var to := body.global_position + Vector3(0.0, 1.5, 0.0)
	# 目标可能在侦察途中被移除：先验存活，避免对已释放对象做 `is` 判定。
	if is_instance_valid(head) and head is Node3D:
		to = (head as Node3D).global_position
	var query := PhysicsRayQueryParameters3D.create(eye, to, 1)
	return space.intersect_ray(query).is_empty()


## 收队：把所有人身上的侦察标记清掉。
func _clear_recon_marks() -> void:
	for e in _recon_marks.keys():
		if is_instance_valid(e):
			e.set("recon_revealed", false)
	_recon_marks.clear()
	_recon_seen.clear()


## 一发打击：先放一个纯视觉的曳光（无物理体），到时间在落点结算。
## 早先是「从目标正上方垂直落下」的抽象弹道，跟机体位置无关；
## 现在起点就是炮手枪口的世界坐标，飞行时间 = 枪口到弹着点距离 / 弹速。
## 弹体会穿透地面变成 NaN 的历史问题（满屏 !v.is_finite()）靠"时间算出来"规避，
## 这里继续保持没有物理刚体。
func _drop_shell(from_pos: Vector3, target: Vector3, damage: float, radius: float,
		from_player: bool, speed: float, visual_only := false, caller_id := 0) -> void:
	var flight_time := from_pos.distance_to(target) / maxf(1.0, absf(speed))
	_spawn_falling_tracer(from_pos, target, flight_time, true)
	# 破空声：子弹从身边擦过去才有那一声"啪"。按子弹真正飞过的那一段算最近点，
	# 时间也按弹速推——晚到的那一下才对得上超音速弹掠过的时间差。
	_whiz_past_player(from_pos, target, speed)
	await get_tree().create_timer(flight_time).timeout
	# radius <= 0 = 无爆炸范围的子弹：只结算弹着点最近的那一个目标。
	if radius <= 0.0:
		if not visual_only:
			_bullet_impact(target, damage, from_player, caller_id,
				(target - from_pos).normalized())
		_spawn_impact_fx(target)
		return
	_detonate(target, damage, radius, from_player, visual_only)


## 迫击炮落一发烟雾弹：炮弹从高空砸下来 → 注册 14 米/60 秒的 SmokeField → 铺一团视觉烟。
## 纯封视野，不结算任何伤害（MORTAR_DAMAGE 已砍掉），所以阵营与"纯视觉"都不参与判定。
func _drop_smoke_shell(target: Vector3, _from_player: bool, _visual_only: bool) -> void:
	# 落点照空投的逻辑找：屋顶/楼板不接收，落到空地；找不到就换一个。
	var land := _safe_landing_point(target)
	var fall_time := 45.0 / 70.0
	_spawn_mortar_shell(land, fall_time)
	await get_tree().create_timer(fall_time).timeout
	# SmokeField 是全局浓度表，客户端也要注册：烟幕遮挡在两端各自生效，
	# 否则客户端会看着烟里的人被 AI 打。烟不带伤害，重复注册没有伤害风险。
	SmokeField.register(land, MORTAR_SMOKE_RADIUS, MORTAR_SMOKE_LIFETIME)
	mortar_smokes += 1
	_spawn_smoke_cloud(land)


## 落点合法性：和空投（airdrop_manager._find_drop_point）同一套规则——
## 从 60 米高向下打射线找地面，落点高度 >2 米（屋顶、楼板、箱子顶）不接收，
## 直接换一个采样点；全部不合法时兜底目标点本身并压到地面。
func _safe_landing_point(target: Vector3) -> Vector3:
	var vp := get_viewport()
	if vp == null or vp.world_3d == null:
		return Vector3(target.x, 0.1, target.z)
	var space := vp.world_3d.direct_space_state
	for _attempt in 16:
		var probe := target + Vector3(
			randf_range(-4.5, 4.5), 0.0, randf_range(-4.5, 4.5))
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(probe.x, 60.0, probe.z), Vector3(probe.x, -2.0, probe.z), 1)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		var point: Vector3 = hit.get("position", Vector3.ZERO)
		if point.y > 2.0:
			continue
		return point + Vector3(0.0, 0.02, 0.0)
	return Vector3(target.x, 0.1, target.z)


## 迫击炮弹本体：弹头 + 弹体 + 四片尾翼，从高空朝落点砸下来，
## 同时挂一个下落呼啸——用 CC0 实录的破空声降调拉长，音量随接近地面变大。
## 以前只有一根发光的细圆柱（曳光），看起来像激光不像炮弹。
func _spawn_mortar_shell(target: Vector3, fall_time: float) -> void:
	var root := _scene_root()
	if root == null:
		return
	var shell := Node3D.new()
	shell.name = "MortarShell"
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.24, 0.25, 0.23)
	body_mat.metallic = 0.55
	body_mat.roughness = 0.45

	var body := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.075
	cylinder.bottom_radius = 0.075
	cylinder.height = 0.34
	cylinder.radial_segments = 8
	cylinder.rings = 1
	body.mesh = cylinder
	body.material_override = body_mat
	body.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell.add_child(body)

	var nose := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.0
	cone.bottom_radius = 0.075
	cone.height = 0.16
	cone.radial_segments = 8
	cone.rings = 1
	nose.mesh = cone
	nose.material_override = body_mat
	nose.position = Vector3(0, 0.24, 0)
	nose.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell.add_child(nose)

	# 尾翼：四片薄板绕弹体一圈，远看就是炮弹的轮廓。
	for i in 4:
		var fin := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.018, 0.13, 0.13)
		fin.mesh = box
		fin.material_override = body_mat
		var a := TAU * float(i) / 4.0
		fin.position = Vector3(cos(a) * 0.08, -0.14, sin(a) * 0.08)
		fin.rotation.y = -a
		fin.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		shell.add_child(fin)

	root.add_child(shell)
	# 弹头朝下：圆柱默认沿 +Y，翻转 180° 让锥尖指向地面。
	shell.rotation.x = PI
	shell.global_position = target + Vector3(0, 45.0, 0)

	# 呼啸声：CC0 实录破空声（audio/CREDITS.md），降调 0.55 拉成炮弹哨音，
	# 音源跟着炮弹一起下落，音量从 -26dB 升到 -2dB。
	var stream := Sfx.stream_for("whiz")
	if stream != null:
		var audio := AudioStreamPlayer3D.new()
		audio.stream = stream
		audio.pitch_scale = 0.55
		audio.volume_db = -26.0
		audio.unit_size = 16.0
		audio.max_distance = 180.0
		root.add_child(audio)
		audio.global_position = target + Vector3(0, 42.0, 0)
		audio.play()
		var at := audio.create_tween()
		at.tween_property(audio, "global_position", target + Vector3(0, 1.5, 0), fall_time)
		at.parallel().tween_property(audio, "volume_db", -2.0, fall_time)
		at.tween_callback(audio.queue_free)

	var tween := shell.create_tween()
	tween.tween_property(shell, "global_position", target + Vector3(0, 0.2, 0), fall_time)
	tween.tween_callback(shell.queue_free)


## 视觉烟团：灰白、缓慢上升，尺寸匹配 14 米半径。只做画面，遮挡判定在 SmokeField。
func _spawn_smoke_cloud(pos: Vector3) -> void:
	var root := _scene_root()
	if root == null:
		return
	# 观感对齐空投信号烟：同样是"一团浓密白烟往上冒"，只是不冒绿（绿色留给补给箱，
	# 否则战场上一眼分不清是烟幕还是空投点）。
	var cloud := GPUParticles3D.new()
	cloud.amount = 120
	cloud.lifetime = MORTAR_SMOKE_LIFETIME * 0.45
	# 烟要「从地面慢慢堆起来」，不能一落地就整团嘭出来：preprocess 只预热半秒，
	# 发射半径收小到贴着地面，粒子靠低初速一点点往上爬。
	cloud.preprocess = 0.5
	cloud.emitting = true
	cloud.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = MORTAR_SMOKE_RADIUS * 0.18
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 25.0
	# 初速 0.15~0.5 米/秒 + 重力 0.10：整团烟升起来要两三秒，而不是一瞬间铺满。
	pm.initial_velocity_min = 0.15
	pm.initial_velocity_max = 0.5
	pm.gravity = Vector3(0, 0.10, 0)
	pm.damping_min = 0.2
	pm.damping_max = 0.5
	# 半径从 9 米扩到 14 米后，单张烟片也要跟着放大，否则烟团中心浓、边缘一圈空。
	pm.scale_min = 6.5
	pm.scale_max = 10.5
	pm.color = Color(0.92, 0.92, 0.90)
	cloud.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(4.8, 4.8)
	var mat := StandardMaterial3D.new()
	# 贴图与烟雾弹共用同一张径向渐变：以前迫击炮是纯色方块，近看能看出多边形。
	mat.albedo_texture = SmokeTextureScript.make()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.94, 0.94, 0.92, 0.62)
	mat.vertex_color_use_as_albedo = true
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	cloud.draw_pass_1 = quad
	cloud.visibility_aabb = AABB(Vector3(-38, -6, -38), Vector3(76, 38, 76))
	root.add_child(cloud)
	# 发射点压到离地 0.4 米：烟从掩体根部往上漫，不是凭空在半空生成。
	cloud.global_position = pos + Vector3(0, 0.4, 0)
	get_tree().create_timer(MORTAR_SMOKE_LIFETIME).timeout.connect(cloud.queue_free)


## 爆心到目标点之间是否被静态几何挡住（墙/楼板/家具/掉落物）。
## 只用碰撞层 1：人（2/4）和丢出来的手雷/标记弹（8）都不算障碍，
## 正好对上「冲击波会被墙挡，但人不挡、丢出来的东西不挡」这条要求。
## Support 是普通 Node，没有 get_world_3d()，世界从当前场景取。
func _blast_blocked(from_pos: Vector3, to_pos: Vector3) -> bool:
	var tree := get_tree()
	if tree == null:
		return false
	var scene: Node = tree.current_scene if tree.current_scene != null else tree.root
	if not (scene is Node3D):
		return false
	var world: World3D = (scene as Node3D).get_world_3d()
	if world == null:
		return false
	var query := PhysicsRayQueryParameters3D.create(
		from_pos + Vector3(0.0, 0.2, 0.0), to_pos, 1)
	return not world.direct_space_state.intersect_ray(query).is_empty()


## 冲击波：只作用于本地玩家的画面与听觉，按到落点的距离线性衰减。
## 半径外不受影响；半径内最多整屏失焦（强度 1.0）、声音压到 0.3、持续 3.2 秒，
## 圈边也有 1.4 秒。HUD 那边是 0.16 秒糊到位再慢慢回焦。
## 隔墙不生效：爆心到玩家被静态几何挡住就整段跳过（墙后听不到也晃不到）。
func _apply_shockwave(pos: Vector3, radius: float) -> void:
	var local_player = get_tree().get_first_node_in_group("player")
	if local_player == null or not (local_player is Node3D):
		return
	var dist := (local_player as Node3D).global_position.distance_to(pos)
	if dist > radius:
		return
	if _blast_blocked(pos, (local_player as Node3D).global_position + Vector3(0.0, 1.0, 0.0)):
		return
	var factor := clampf(1.0 - dist / radius, 0.0, 1.0)
	# 导弹的震撼要拖得住：贴脸约 3.2 秒、圈边也有 1.4 秒（旧版 0.4~1.4 秒，
	# 玩家刚觉得糊就已经回焦了）。音量压低用同一段时长，画面与听觉同步。
	var duration := lerpf(1.4, 3.2, factor)
	var intensity := lerpf(0.55, 1.0, factor)
	var linear := lerpf(0.7, 0.3, factor)
	var hud = get_tree().current_scene.get_node_or_null("HUD") if get_tree().current_scene else null
	if hud != null and hud.has_method("shockwave"):
		# 只传模糊，不叠加任何白色层：导弹要的是"被震懵"，不是闪光弹那种白屏。
		hud.shockwave(intensity, duration)
	# 耳鸣：越近越响、压得越低。导线只播一次（重复播会叠成噪音）。
	Sfx.play("tinnitus", lerpf(-20.0, -6.0, factor))
	Sfx.duck_for(linear, duration)


## 导弹友伤：不分阵营，落点半径内所有人都吃伤害，包括召唤者自己。
## 主动呼叫本来就是战术风险——自己站在落点上会被自己叫的导弹炸死。
func _friendly_fire_damage(pos: Vector3, damage: float, radius: float) -> void:
	for group_name in ["enemies", "player", "remote_players"]:
		for node in get_tree().get_nodes_in_group(String(group_name)):
			var body := node as Node3D
			if body == null:
				continue
			if body.has_method("is_dead") and body.is_dead():
				continue
			if body.has_method("is_alive") and not body.is_alive():
				continue
			var target_pos := body.global_position + Vector3(0, 1.0, 0)
			var dist := pos.distance_to(target_pos)
			if dist > radius:
				continue
			var falloff := 1.0 - dist / radius
			if _blast_blocked(pos, target_pos):
				# 墙后不是完全免疫：冲击波绕射、碎屑仍然伤人，但只剩三成半
				# （与破片雷 _is_blocked 的 0.4 同一口径，导弹再压低一点）。
				falloff *= 0.35
			var dmg := damage * falloff
			# 只调 take_damage(amount)：Player / EnemyAgent / 训练靶三家都收单参数。
			# 之前这里用 take_hit(dmg, "chest", Vector3.UP)，而 Player.take_hit 的第三参
			# 是 String(ammo_id)，传 Vector3 会直接抛错并中断整组遍历，
			# 结果是「玩家之后的那一组（替身/对手）永远收不到友伤」。
			if body.has_method("take_damage"):
				body.take_damage(dmg)


## 弹着点直伤：0.9 米内最近的一个目标吃满伤害，没有 AoE，也没有压制范围。
func _bullet_impact(point: Vector3, damage: float, from_player: bool, caller_id: int,
		hit_dir := Vector3.DOWN) -> void:
	var groups: Array = ["enemies"]
	if Net.online() and Net.game_mode == "pvp":
		groups = ["enemies", "player", "remote_players"]
	var best: Node3D = null
	var best_dist := HELI_HIT_RADIUS
	for group_name in groups:
		for node in get_tree().get_nodes_in_group(String(group_name)):
			var body := node as Node3D
			if body == null or _is_caller(body, caller_id):
				continue
			if body.has_method("is_dead") and body.is_dead():
				continue
			if body.has_method("is_alive") and not body.is_alive():
				continue
			var dist := point.distance_to(body.global_position + Vector3(0, 0.9, 0))
			if dist < best_dist:
				best_dist = dist
				best = body
	if best == null:
		return
	# 侧射时受击方向要沿弹道，否则 AI 的受击反应与血雾方向永远写死成"从头顶来"。
	# 签名不一致：Player.take_hit(amount, part, ammo_id, armor_part, from_dir) 第 3 参是 String，
	# 直接传 Vector3 会抛类型错误中断结算；替身与 AI 的 take_hit 才是三参 (amount, part, from_dir)。
	if best is Player:
		(best as Player).take_hit(damage, "chest", "", "", hit_dir)
	elif best.has_method("take_hit"):
		best.take_hit(damage, "chest", hit_dir)
	elif best.has_method("take_damage"):
		best.take_damage(damage, hit_dir)


## 弹着点特效：一小团尘土，不调用 Grenade（那会连带 AoE 与压制）。
## 子弹掠过玩家的破空声（CC0 实录 whiz，见 audio/CREDITS.md）。
## 只有真的擦身而过才响：按弹道段到玩家最近点的距离判定，音量随"差多远"衰减，
## 并且按弹速延迟到子弹实际飞过那一刻——所以听到的顺序是"先啪一声，再看弹着"。
func _whiz_past_player(from_pos: Vector3, target: Vector3, speed: float) -> void:
	var seg := target - from_pos
	var seg_len := seg.length()
	if seg_len < 1.0:
		return
	var dir := seg / seg_len
	for node in get_tree().get_nodes_in_group("player"):
		var player_node := node as Node3D
		if player_node == null:
			continue
		if player_node.has_method("is_dead") and player_node.is_dead():
			continue
		var center := player_node.global_position + Vector3(0.0, 1.1, 0.0)
		var along := clampf((center - from_pos).dot(dir), 0.0, seg_len)
		var closest := from_pos + dir * along
		var miss := closest.distance_to(center)
		if miss > HELI_WHIZ_RADIUS:
			continue
		var near := 1.0 - clampf(miss / HELI_WHIZ_RADIUS, 0.0, 1.0)
		# 压一下压制值：子弹贴着耳朵飞过去，本来就是最直接的"被压制"信号。
		if player_node.has_method("add_suppression"):
			player_node.add_suppression(lerpf(4.0, 16.0, near), from_pos)
		var delay := along / maxf(1.0, absf(speed))
		if delay > 0.005:
			await get_tree().create_timer(delay).timeout
		if not is_instance_valid(player_node):
			continue
		var db := lerpf(-10.0, -1.0, near)
		Sfx.play_at("whiz", closest, db, randf_range(0.95, 1.15))


func _spawn_impact_fx(point: Vector3) -> void:
	var root := _scene_root()
	if root == null:
		return
	var sparks := GPUParticles3D.new()
	sparks.amount = 8
	sparks.lifetime = 0.35
	sparks.one_shot = true
	sparks.emitting = true
	sparks.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 55.0
	pm.initial_velocity_min = 1.5
	pm.initial_velocity_max = 3.5
	pm.gravity = Vector3(0, -9.0, 0)
	pm.scale_min = 0.5
	pm.scale_max = 1.0
	pm.color = Color(0.72, 0.68, 0.55)
	sparks.process_material = pm
	var quad := QuadMesh.new()
	quad.size = Vector2(0.18, 0.18)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.85, 0.80, 0.62)
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	quad.material = mat
	sparks.draw_pass_1 = quad
	sparks.visibility_aabb = AABB(Vector3(-4, -2, -4), Vector3(8, 8, 8))
	root.add_child(sparks)
	sparks.global_position = point
	sparks.finished.connect(sparks.queue_free)


## visual_only：只炸出特效，不扣血也不计入 strike_count。
## 计数分开的意义：冒烟/联机探针可以据此断言「客户端确实没结算伤害」。
func _detonate(pos: Vector3, damage: float, radius: float, from_player: bool,
		visual_only := false, friendly_fire := false) -> void:
	var root := _scene_root()
	if root == null:
		return
	var shell := Grenade.new()
	shell.kind = "impact"
	shell.from_player = from_player
	# 友伤弹（导弹）：Grenade 只按 from_player 打单组，打不到替身与队友，
	# 所以它只负责爆炸视觉，真正的全向伤害由 _friendly_fire_damage 另算一遍。
	shell.damage = 0.0 if (visual_only or friendly_fire) else damage
	shell.radius = radius
	# 导弹的爆炸球要画到和伤害半径一样大，否则 16→24 米的杀伤圈只有一小团火。
	if friendly_fire:
		shell.blast_visual_radius = radius
	shell.fuse = 1.0
	root.add_child(shell)
	# 它只负责算伤害和特效，不需要参与物理。
	shell.collision_layer = 0
	shell.collision_mask = 0
	shell.gravity_scale = 0.0
	shell.global_position = pos
	shell.linear_velocity = Vector3.ZERO
	shell.angular_velocity = Vector3.ZERO
	shell._explode()
	if friendly_fire and not visual_only:
		_friendly_fire_damage(pos, damage, radius)
	if friendly_fire:
		# 冲击波对画面/听觉的影响：离落点越近越糊、越闷、越久。
		# 客户端的 visual_only 也吃这一下——屏幕模糊是本地观感，不该等主机。
		_apply_shockwave(pos, radius)
	if not visual_only:
		strike_count += 1


## 地面守军对空还击的曳光：同一条 _spawn_falling_tracer，只是从地面拉向空中。
## 弹头速度按机枪出膛量级算飞行时间，视觉上就是一串光点往上窜。
func spawn_air_tracer(from_pos: Vector3, to_pos: Vector3) -> void:
	var dist := from_pos.distance_to(to_pos)
	_spawn_falling_tracer(from_pos, to_pos,
		clampf(dist / HELI_BULLET_SPEED, 0.05, 1.2), true)


## 下落曳光：一枚细长发光体，从高空拉向落点。纯 Mesh + Tween，没有碰撞体。
## 舱门机枪每一发都走这条（用户要求"每发都是曳光弹"）：
## 所以做成 2.4 米长、偏红的亮柱，夜间/白天都能看出弹道是一串光点往目标拉过去。
func _spawn_falling_tracer(from_pos: Vector3, to_pos: Vector3, fall_time: float,
		align_to_path := false) -> void:
	var root := _scene_root()
	if root == null:
		return
	var tracer := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = 0.11
	mesh.bottom_radius = 0.22
	mesh.height = 2.4
	mesh.radial_segments = 6
	mesh.rings = 1
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.72, 0.42)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.52, 0.18)
	mat.emission_energy_multiplier = 7.0
	mesh.material = mat
	tracer.mesh = mesh
	tracer.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(tracer)
	tracer.global_position = from_pos
	if align_to_path:
		var dir := to_pos - from_pos
		if dir.length() > 0.01:
			# 圆柱默认沿 Y 轴：先让 -Z 对准飞行方向，再绕自身 X 掰 90°，枪口火光才会拖着走。
			tracer.look_at(to_pos, Vector3.UP)
			tracer.rotate_object_local(Vector3.RIGHT, PI * 0.5)
	var tween := tracer.create_tween()
	tween.tween_property(tracer, "global_position", to_pos, fall_time)
	tween.tween_callback(tracer.queue_free)


## 支援弹体挂到当前场景下；dev 场景里 current_scene 可能是空，退回根节点。
func _scene_root() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	if tree.current_scene != null:
		return tree.current_scene
	return tree.root
