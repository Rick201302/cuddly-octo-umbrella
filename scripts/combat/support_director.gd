extends Node

## 烟雾软边贴图：和烟雾弹共用同一张（迫击炮以前是纯色方块）。
const SmokeTextureScript := preload("res://scripts/combat/smoke_texture.gd")
## 直升机的极简飞行模型（协调转弯 / 爬升 / 撤离弧线），见 heli_flight.gd。
const HeliFlightScript := preload("res://scripts/combat/heli_flight.gd")
## 直升机整条航线（进场 → 盘旋 → 离场）的连续积分模型，见 heli_pilot.gd。
const HeliPilotScript := preload("res://scripts/combat/heli_pilot.gd")

## 呼叫式火力支援：标记弹落地 → 倒计时 → 落点打击。
##
## 五种支援，各有自己的标记弹（投掷物 Grenade.kind）：
##   marker_smoke    黄色烟标记 → 烟雾弹迫击炮（3 发，落点间距 12 米，9 米/35 秒封视野）
##   marker_ir       红外频闪标记 → 轻型导弹（单发大威力，落点更准）
##   marker_supply   绿色烟标记 → 物资增援（复用空投箱，掉一箱补给）
##   marker_heli     蓝色烟标记 → 直升机盘旋扫射（100 发无 AoE，炮手自动索敌）
##   marker_ir_recon 红外频闪标记 → 地面频闪器（10 秒窗口，18 米内人形亮标，出圈保留 3 秒）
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
const MORTAR_SMOKE_RADIUS := 14.0
const MORTAR_SMOKE_LIFETIME := 60.0

## 导弹前摇 3 秒（原来是 7 秒，玩家等得太久；落点是活的，前置短一点才跟得上战况）。
const MISSILE_DELAY := 3.0
const MISSILE_DAMAGE := 170.0
const MISSILE_RADIUS := 24.0

const SUPPLY_DELAY := 5.5

const HELI_DELAY := 3.5
const HELI_ALTITUDE := 26.0
## 两名舱门炮手共用同一条 100 发弹链（谁先开火谁先吃弹），打光就离场。
const HELI_ROUNDS := 100
## 每名炮手各自的射击节拍：0.16 秒一发 ≈ 375 rpm，比原来的 1000 rpm 慢一档。
## 两人同时有目标时合计约 750 rpm，仍然比单炮手密集，但单侧听感是"重机枪点射"。
const HELI_INTERVAL := 0.16
## 炮手散布：0.075 rad ≈ 4.3°。舱门机枪是架在安全带上的，本来就打不准；
## 80 米处落点散布半径 ≈ 6 米，对 0.8 米宽的人形要好几发才蹭到一发。
const HELI_SPREAD_RAD := 0.075
## 盘旋半径 15 米、持续上限 20 秒。
## 射速降下来之后 100 发共享弹链要十五六秒，8 秒会把弹链剩一半就赶人；
## 留到 20 秒是给"换弹链停顿 + 目标绕到另一侧"留余量，打完会提前走。
const HELI_ORBIT := 15.0
const HELI_MAX_TIME := 20.0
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
const HELI_RANGE := 80.0
## 弹头速度 850 m/s（5.56 出膛量级）。曳光飞行时间 = 枪口到弹着点距离 / 它。
const HELI_BULLET_SPEED := 850.0
## 换弹链：100 发分两条弹链打，打完一条停 0.8 秒，总时长仍压在 8 秒内。
const HELI_MAG := 50
const HELI_RELOAD_PAUSE := 0.8
## 弹着判定半径：无爆炸范围，只结算弹着点本身（0.9 米内最近的一个目标）。
const HELI_HIT_RADIUS := 0.9

const DRONE_DELAY := 2.0
## 频闪器窗口 10 秒、半径 18 米（原来是 45 米，等于半个图白给情报）。
const DRONE_DURATION := 10.0
## 频闪器窗口 10 秒、半径 28 米（原来是 18 米；用户要求侦察范围再放大一些，
## 小地图上那个圈画的就是这个半径）。
const DRONE_RADIUS := 28.0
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

## 玩家连呼冷却，避免对着门口连点两发把整张图平掉。Boss 侧由阶段一次性触发，不受限。
## 越贵的支援等得越久：导弹/物资 60 秒，直升机 90 秒。
const PLAYER_COOLDOWN := 45.0
const COOLDOWNS := {
	"mortar": 45.0,
	"missile": 60.0,
	"supply": 60.0,
	"heli": 90.0,
	"drone": 45.0,
}

const LABELS := {
	"mortar": "烟雾弹迫击炮",
	"missile": "轻型导弹",
	"supply": "物资增援",
	"heli": "直升机扫射",
	"drone": "红外频闪侦察",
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

var _player_cooldown := {}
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
func _on_host_support_requested(kind: String, pos: Vector3, from_player: bool) -> void:
	if not multiplayer.is_server():
		return
	last_call_kind = kind
	last_call_pos = pos
	_lead_started = _now()
	_lead_kind = kind
	_register_incoming(kind, pos)
	_run_strike(kind, pos, from_player)
	Net.broadcast_support_call(kind, pos, from_player)


## 客户端侧：主机已经执行过，这里只复刻视觉，不结算任何伤害。
func _on_support_broadcast(kind: String, pos: Vector3, from_player: bool) -> void:
	if multiplayer.is_server():
		return
	last_call_kind = kind
	last_call_pos = pos
	_lead_started = _now()
	_lead_kind = kind
	_register_incoming(kind, pos)
	_run_strike(kind, pos, from_player, true)


func _on_recon_targets(center: Vector3, indices: PackedInt32Array) -> void:
	if multiplayer.is_server():
		return
	_remote_recon = {"center": center, "indices": indices}


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func cooldown_left(kind: String) -> float:
	return maxf(0.0, float(_player_cooldown.get(kind, 0.0)) - _now())


## 新一局开始时清掉本局临时状态。Support 是 autoload，不随场景重载销毁，
## 而 _player_cooldown 存的是 Time.get_ticks_msec() 的绝对时间戳：不清就会把上一局的
## 冷却带进新局（刚开局直升机就显示还要等 90 秒）。由 main.gd 在部署确认时调用。
## 两端各自清本地时间戳，不需要广播。
func reset_cooldowns() -> void:
	_player_cooldown.clear()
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
	if not LABELS.has(kind):
		return false
	if _scene_root() == null:
		return false
	if from_player:
		if cooldown_left(kind) > 0.0:
			return false
		_player_cooldown[kind] = _now() + cooldown_for(kind)
	last_call_kind = kind
	last_call_pos = pos
	_lead_started = _now()
	_lead_kind = kind
	_register_incoming(kind, pos)
	# 联机：只有主机执行打击与伤害。客户端只把请求转给主机，自己等广播回来做视觉复刻。
	# 冷却在两端各自按本地时间计，主机不替别人算——否则两端计时会互相打架。
	if Net.online() and not multiplayer.is_server():
		if not Net.request_support_on_host(kind, pos, from_player):
			# 还没和主机连上：本地只放视觉，不结算伤害，也不广播，等下一发走正常链路。
			_run_strike(kind, pos, from_player, true)
		return true
	# 呼叫与执行解耦：await 写在这种小方法里，调用方（标记弹爆炸）不需要等。
	_run_strike(kind, pos, from_player)
	if Net.online() and multiplayer.is_server():
		Net.broadcast_support_call(kind, pos, from_player)
	return true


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
		var mount := heli.get_node_or_null("HeliDoorGun" + suffix) as Node3D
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


func _build_helicopter(gun_side := -1.0) -> Node3D:
	var heli := Node3D.new()
	heli.name = "SupportHeli"
	# 配色分三层：机身橄榄绿、尾梁/引擎深灰绿、武器近黑，另加警示黄做识别。
	# 以前整机一个近黑色，从地面看就是一团影子——改涂装比加零件更能提高辨识度。
	var hull := _flat_material(Color(0.30, 0.33, 0.24))
	var hull_dark := _flat_material(Color(0.16, 0.18, 0.16))
	var dark := _flat_material(Color(0.09, 0.10, 0.09))
	var warn := _flat_material(Color(0.62, 0.48, 0.10))
	var canopy_mat := _flat_material(Color(0.05, 0.09, 0.13))
	canopy_mat.metallic = 0.55
	canopy_mat.roughness = 0.15
	# 机身：机头朝 -Z（look_at 的约定），所以尾梁加在 +Z。
	# 不封成一整个盒子：舱门段（z −1.66 ~ −0.52）左右两侧留空，顶板/底板/前后段各自成块，
	# 这样从地面能看进机舱，舱门里的人和内部设施才是"真的在里面"。
	heli.add_child(_box(Vector3(1.7, 0.16, 4.4), Vector3(0.0, 0.67, 0.0), hull))
	heli.add_child(_box(Vector3(1.7, 0.18, 4.4), Vector3(0.0, -0.66, 0.0), hull))
	heli.add_child(_box(Vector3(1.7, 1.16, 0.54), Vector3(0.0, 0.0, -1.93), hull))
	heli.add_child(_box(Vector3(1.7, 1.16, 2.7), Vector3(0.0, 0.0, 0.83), hull))
	heli.add_child(_box(Vector3(0.55, 0.55, 3.6), Vector3(0.0, 0.25, 3.6), hull_dark))
	heli.add_child(_box(Vector3(0.14, 1.3, 0.5), Vector3(0.0, 0.9, 5.2), hull_dark))
	# 平尾：尾梁后段两侧的水平安定面。
	heli.add_child(_box(Vector3(1.35, 0.1, 0.42), Vector3(0.0, 0.2, 4.5), hull_dark))
	# 尾梁识别环：两道警示黄，远处一眼能认出这是直升机的尾梁。
	for z_ring in [3.35, 3.95]:
		heli.add_child(_box(Vector3(0.6, 0.6, 0.12), Vector3(0.0, 0.25, float(z_ring)), warn))
	# 引擎舱 + 两侧排气口。
	heli.add_child(_box(Vector3(0.95, 0.36, 1.9), Vector3(0.0, 0.88, 0.45), hull_dark))
	for side_raw in [-1.0, 1.0]:
		var vent_side := float(side_raw)
		heli.add_child(_box(Vector3(0.24, 0.22, 0.55), Vector3(0.6 * vent_side, 0.62, 1.45), dark))
	# 天线：机背一侧的细杆。
	heli.add_child(_box(Vector3(0.03, 0.5, 0.03), Vector3(0.42, 1.1, 2.55), dark))
	# 座舱风挡：侧飞时从地面最容易被认出来的部位，前倾 10° 模拟风挡斜面。
	var canopy := _box(Vector3(1.5, 0.78, 1.5), Vector3(0.0, 0.45, -1.3), canopy_mat)
	canopy.rotation.x = deg_to_rad(-10.0)
	heli.add_child(canopy)
	# 机鼻整流罩 + 下颌炮塔：机头收窄，机腹下一根短炮管。
	heli.add_child(_box(Vector3(1.15, 0.85, 0.85), Vector3(0.0, -0.05, -2.45), hull))
	heli.add_child(_box(Vector3(0.28, 0.28, 0.95), Vector3(0.0, -0.68, -2.35), dark))
	# 短翼 + 火箭巢：左右各一具，挂在机身中段；巢口用警示黄盖板。
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		heli.add_child(_box(Vector3(1.5, 0.14, 0.6), Vector3(0.92 * side, -0.32, 0.2), hull))
		var pod := MeshInstance3D.new()
		var pod_mesh := CylinderMesh.new()
		pod_mesh.top_radius = 0.26
		pod_mesh.bottom_radius = 0.26
		pod_mesh.height = 0.9
		pod_mesh.radial_segments = 10
		pod_mesh.rings = 1
		pod_mesh.material = dark
		pod.mesh = pod_mesh
		pod.rotation.x = deg_to_rad(90.0)
		pod.position = Vector3(1.5 * side, -0.52, 0.2)
		heli.add_child(pod)
		heli.add_child(_box(Vector3(0.44, 0.44, 0.06), Vector3(1.5 * side, -0.52, -0.27), warn))
	# 滑橇：两根纵管 + 四根支柱，不再是底部一根横条。
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		heli.add_child(_box(Vector3(0.12, 0.12, 2.9), Vector3(0.72 * side, -0.92, -0.2), dark))
		heli.add_child(_box(Vector3(0.1, 0.42, 0.1), Vector3(0.72 * side, -0.72, -1.0), dark))
		heli.add_child(_box(Vector3(0.1, 0.42, 0.1), Vector3(0.72 * side, -0.72, 0.6), dark))
	heli.add_child(_box(Vector3(1.55, 0.1, 0.1), Vector3(0.0, -0.92, -1.0), dark))
	heli.add_child(_box(Vector3(1.55, 0.1, 0.1), Vector3(0.0, -0.92, 0.6), dark))
	# 主旋翼：桨毂 + 4 片桨叶 + 半透明旋转盘。
	# 以前是一整块实心圆盘，从地面往上看就是一块黑饼，把机身和侧飞姿态全遮了；
	# 现在桨叶清晰可辨，盘面只留一层淡影表示旋翼扫掠面。
	var rotor := Node3D.new()
	rotor.name = "MainRotor"
	rotor.position = Vector3(0.0, 1.0, 0.0)
	heli.add_child(rotor)
	var hub := MeshInstance3D.new()
	var hub_mesh := CylinderMesh.new()
	hub_mesh.top_radius = 0.26
	hub_mesh.bottom_radius = 0.32
	hub_mesh.height = 0.24
	hub_mesh.radial_segments = 8
	hub_mesh.rings = 1
	hub_mesh.material = hull_dark
	hub.mesh = hub_mesh
	hub.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rotor.add_child(hub)
	for i in 4:
		var arm := Node3D.new()
		arm.rotation.y = deg_to_rad(90.0) * float(i)
		rotor.add_child(arm)
		var blade := _box(Vector3(0.30, 0.05, 3.3), Vector3(0.0, 0.0, -1.85), dark)
		blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arm.add_child(blade)
		var tip := _box(Vector3(0.32, 0.06, 0.4), Vector3(0.0, 0.0, -3.4), warn)
		tip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		arm.add_child(tip)
	# 旋翼盘：25% 不透明度的淡影，保留「在转」的观感又不遮机身。
	var disc := MeshInstance3D.new()
	var disc_mesh := CylinderMesh.new()
	disc_mesh.top_radius = 3.55
	disc_mesh.bottom_radius = 3.55
	disc_mesh.height = 0.02
	disc_mesh.radial_segments = 16
	disc_mesh.rings = 1
	var disc_mat := _flat_material(Color(0.10, 0.11, 0.10))
	disc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	disc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	disc_mat.albedo_color = Color(0.10, 0.11, 0.10, 0.25)
	disc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	disc_mesh.material = disc_mat
	disc.mesh = disc_mesh
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	rotor.add_child(disc)
	# 旋翼自转：用 tween 而不是 _process 里手写累加——不受 _run_heli_strike 那个 0.06 秒
	# 开火节拍影响，机体销毁时 tween 随节点一起释放，不用另外 kill。
	# as_relative() 不能省：绝对值写法只在第一圈有效，第二圈起「从 TAU 转到 TAU」等于停住。
	# 0.18 秒一圈 ≈ 333 rpm，真机量级。
	var spin := rotor.create_tween().set_loops()
	spin.tween_property(rotor, "rotation:y", TAU, 0.18).as_relative()
	# 尾桨：垂尾右侧。父节点先绕 Z 转 90°，让桨盘法线朝 +X，
	# 桨盘再绕自己的 Y 轴自转——和主旋翼同一套 tween 写法，不另起机制。
	# 原来只有一个实心圆柱，看着就是块死铁片；改成桨毂 + 2 片薄桨叶 + 淡透明模糊盘，
	# 硬桨叶与虚盘叠加才有「在转」的观感（与主旋翼同一张 disc_mat，不另建材质）。
	var tail_hub := Node3D.new()
	tail_hub.position = Vector3(0.34, 0.78, 5.15)
	tail_hub.rotation.z = deg_to_rad(90.0)
	heli.add_child(tail_hub)
	var tail_rotor := Node3D.new()
	tail_rotor.name = "TailRotor"
	tail_hub.add_child(tail_rotor)
	var tail_hub_mesh := MeshInstance3D.new()
	var tail_hub_cyl := CylinderMesh.new()
	tail_hub_cyl.top_radius = 0.11
	tail_hub_cyl.bottom_radius = 0.13
	tail_hub_cyl.height = 0.14
	tail_hub_cyl.radial_segments = 8
	tail_hub_cyl.rings = 1
	tail_hub_cyl.material = hull_dark
	tail_hub_mesh.mesh = tail_hub_cyl
	tail_hub_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tail_rotor.add_child(tail_hub_mesh)
	for i in 2:
		var tail_arm := Node3D.new()
		tail_arm.rotation.y = PI * float(i)
		tail_rotor.add_child(tail_arm)
		var tail_blade := _box(Vector3(0.10, 0.03, 1.5), Vector3(0.0, 0.0, -0.76), dark)
		tail_blade.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		tail_arm.add_child(tail_blade)
	var tail_disc := MeshInstance3D.new()
	var tail_disc_cyl := CylinderMesh.new()
	tail_disc_cyl.top_radius = 0.76
	tail_disc_cyl.bottom_radius = 0.76
	tail_disc_cyl.height = 0.02
	tail_disc_cyl.radial_segments = 12
	tail_disc_cyl.rings = 1
	tail_disc_cyl.material = disc_mat
	tail_disc.mesh = tail_disc_cyl
	tail_disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tail_rotor.add_child(tail_disc)
	# 尾桨比主旋翼快一倍多（0.10 秒一圈 ≈ 600 rpm），否则两者看着像同一根轴上的齿轮。
	var tail_spin := tail_rotor.create_tween().set_loops()
	tail_spin.tween_property(tail_rotor, "rotation:y", TAU, 0.10).as_relative()

	# 真实旋翼录音（Freesound "Helicopter Rotor Loop"，qubodup，CC0）：
	# 音源挂在机体上跟着飞，距离衰减与多普勒由引擎算，掠过时自然由远及近再远去。
	# autoplay 在入树那一刻起播，避免 play() 早于进场景树而无效。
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

	# ---- 机舱内部 ----------------------------------------------------------
	# 门开着就要能看见舱里：地板、后排长凳、后隔板、顶棚加强肋、两只弹箱。
	# 原来只贴了一块深色板冒充"舱内黑"，从地面看是块死板，人也像贴在机身外面。
	var cabin_mat := _flat_material(Color(0.20, 0.22, 0.18))
	var seat_mat := _flat_material(Color(0.25, 0.26, 0.21))
	var inner_mat := _flat_material(Color(0.35, 0.37, 0.30))
	heli.add_child(_box(Vector3(1.44, 0.05, 2.3), Vector3(0.0, -0.55, 0.35), cabin_mat))
	for side_raw in [-1.0, 1.0]:
		var bench := float(side_raw)
		heli.add_child(_box(Vector3(0.34, 0.07, 1.45), Vector3(0.47 * bench, -0.30, 0.55), seat_mat))
		heli.add_child(_box(Vector3(0.08, 0.32, 1.45), Vector3(0.63 * bench, -0.15, 0.55), seat_mat))
		# 舱门滑轨：门是拉开挂在滑轨上的，不是挖个洞。
		heli.add_child(_box(Vector3(0.10, 0.06, 1.55), Vector3(0.86 * bench, 0.60, -1.05), hull_dark))
	heli.add_child(_box(Vector3(1.46, 1.10, 0.06), Vector3(0.0, 0.0, 1.55), inner_mat))
	for z_rib in [-1.2, -0.2, 0.8]:
		heli.add_child(_box(Vector3(1.52, 0.05, 0.10), Vector3(0.0, 0.58, float(z_rib)), inner_mat))
	heli.add_child(_box(Vector3(0.30, 0.22, 0.46), Vector3(-0.46, -0.44, 1.15), warn))
	heli.add_child(_box(Vector3(0.30, 0.22, 0.46), Vector3(0.46, -0.44, 1.15), hull_dark))

	# ---- 两侧舱门 + 炮手 ---------------------------------------------------
	# 左右各一个舱门、各一名挂安全带的机枪手：两人血条独立，弹链共用（见 _run_heli_strike）。
	# 每人只打自己那一侧舷窗外的目标，所以有意把两人的射界分开。
	# 门洞只做 1.15 米宽：洞越小，门口那个人在剪影里越显眼。
	var uniform := _flat_material(Color(0.42, 0.44, 0.33))
	var vest := _flat_material(Color(0.20, 0.22, 0.17))
	var skin := _flat_material(Color(0.66, 0.51, 0.39))
	var gun_steel := _flat_material(Color(0.13, 0.14, 0.13))
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		var suffix := "L" if side < 0.0 else "R"
		var door_x := 0.86 * side
		var torso_x := 0.97 * side
		# 门框：上下横梁 + 前后门柱 + 门边黄扶手。
		heli.add_child(_box(Vector3(0.14, 0.10, 1.42), Vector3(door_x, 0.54, -1.1), hull_dark))
		heli.add_child(_box(Vector3(0.14, 0.10, 1.42), Vector3(door_x, -0.42, -1.1), hull_dark))
		heli.add_child(_box(Vector3(0.14, 1.00, 0.13), Vector3(door_x, 0.06, -1.68), hull_dark))
		heli.add_child(_box(Vector3(0.14, 1.00, 0.13), Vector3(door_x, 0.06, -0.52), hull_dark))
		heli.add_child(_box(Vector3(0.05, 0.05, 1.2), Vector3(door_x + 0.06 * side, 0.56, -1.1), warn))

		# 人：躯干探出门外、头盔、护目镜、双臂抱枪、双腿在舱内。
		heli.add_child(_box(Vector3(0.34, 0.48, 0.36), Vector3(torso_x, 0.08, -1.05), uniform))
		heli.add_child(_box(Vector3(0.09, 0.34, 0.40), Vector3(torso_x + 0.16 * side, 0.12, -1.05), vest))
		heli.add_child(_box(Vector3(0.05, 0.05, 0.30), Vector3(torso_x + 0.20 * side, 0.30, -1.05), warn))
		heli.add_child(_box(Vector3(0.11, 0.09, 0.11), Vector3(torso_x + 0.02 * side, 0.37, -1.05), skin))
		heli.add_child(_box(Vector3(0.23, 0.25, 0.23), Vector3(torso_x + 0.03 * side, 0.52, -1.05), skin))
		heli.add_child(_box(Vector3(0.27, 0.17, 0.27), Vector3(torso_x + 0.03 * side, 0.65, -1.05), hull_dark))
		heli.add_child(_box(Vector3(0.29, 0.05, 0.29), Vector3(torso_x + 0.03 * side, 0.75, -1.05), uniform))
		heli.add_child(_box(Vector3(0.21, 0.06, 0.06), Vector3(torso_x + 0.03 * side, 0.55, -1.18), dark))
		var strap := _box(Vector3(0.05, 0.70, 0.05), Vector3(torso_x - 0.26 * side, 0.08, -0.88), warn)
		strap.rotation.z = deg_to_rad(26.0) * side
		heli.add_child(strap)
		var grip := Vector3(1.06 * side, -0.02, -1.16)
		for arm_side in [-1.0, 1.0]:
			var arm := _box(Vector3(0.11, 0.11, 0.46), Vector3(torso_x + 0.10 * side, 0.14, -1.14), uniform)
			arm.rotation.x = deg_to_rad(-22.0 + 12.0 * arm_side)
			arm.rotation.y = deg_to_rad(14.0 * arm_side)
			heli.add_child(arm)
		heli.add_child(_box(Vector3(0.11, 0.11, 0.11), grip, skin))
		heli.add_child(_box(Vector3(0.11, 0.11, 0.11), grip + Vector3(0.0, 0.02, 0.38), skin))
		for leg_side in [-1.0, 1.0]:
			var thigh := _box(Vector3(0.14, 0.14, 0.42), Vector3(torso_x - 0.16 * side, -0.14, -1.05 + 0.17 * leg_side), uniform)
			thigh.rotation.y = deg_to_rad(10.0 * leg_side)
			heli.add_child(thigh)
			heli.add_child(_box(Vector3(0.13, 0.34, 0.13), Vector3(torso_x - 0.34 * side, -0.38, -1.05 + 0.17 * leg_side), uniform))

		# 命中盒：只覆盖舱门口这个人，机体本身没有碰撞体。不画头顶血条。
		var gunner := HeliGunner.new()
		gunner.name = "HeliGunner" + suffix
		gunner.position = Vector3(torso_x, 0.16, -1.05)
		heli.add_child(gunner)

		# 炮塔 + 舱门机枪：枪口朝机体局部 -Z，_aim_heli_gun() 每 0.3 秒把它转向目标。
		var gun_mount := Node3D.new()
		gun_mount.name = "HeliDoorGun" + suffix
		gun_mount.position = Vector3(1.04 * side, 0.04, -1.05)
		heli.add_child(gun_mount)
		_build_door_gun(gun_mount, side, gun_steel, vest, warn)

	# ---- 侧挂架急射小机枪（模型预留，暂不接火控） ---------------------------
	# 短翼下挂一具三管旋转机枪：机匣 + 三根枪管 + 供弹鼓 + 一根从机身引出的弹链。
	# 只搭模型不参与结算——以后要给它开火时，直接读 SideMinigunL/R 的枪口即可。
	for side_raw in [-1.0, 1.0]:
		var side := float(side_raw)
		var suffix := "L" if side < 0.0 else "R"
		# 挂在后舱侧面、舱门之后：翼下已经有火箭巢，再叠一具会互相穿模；
		# 这个位置从地面/侧面都看得见，三根枪管也伸得出去（枪口在 z≈0.53，不碰火箭巢）。
		heli.add_child(_box(Vector3(0.12, 0.34, 0.30), Vector3(0.84 * side, -0.28, 1.45), hull_dark))
		var pod := Node3D.new()
		pod.name = "SideMinigun" + suffix
		pod.position = Vector3(1.02 * side, -0.44, 1.45)
		heli.add_child(pod)
		pod.add_child(_box(Vector3(0.34, 0.30, 0.62), Vector3(0.0, 0.0, 0.0), gun_steel))
		pod.add_child(_box(Vector3(0.36, 0.05, 1.10), Vector3(0.0, 0.17, -0.20), dark))
		var drum := MeshInstance3D.new()
		var drum_mesh := CylinderMesh.new()
		drum_mesh.top_radius = 0.17
		drum_mesh.bottom_radius = 0.17
		drum_mesh.height = 0.26
		drum_mesh.radial_segments = 10
		drum_mesh.rings = 1
		drum_mesh.material = vest
		drum.mesh = drum_mesh
		drum.rotation.z = deg_to_rad(90.0)
		drum.position = Vector3(0.0, -0.20, 0.18)
		pod.add_child(drum)
		var cluster := Node3D.new()
		cluster.name = "Barrels"
		cluster.position = Vector3(0.0, 0.0, -0.34)
		pod.add_child(cluster)
		for i in 3:
			var barrel := MeshInstance3D.new()
			var barrel_mesh := CylinderMesh.new()
			barrel_mesh.top_radius = 0.022
			barrel_mesh.bottom_radius = 0.022
			barrel_mesh.height = 0.92
			barrel_mesh.radial_segments = 6
			barrel_mesh.rings = 1
			barrel_mesh.material = gun_steel
			barrel.mesh = barrel_mesh
			barrel.rotation.x = deg_to_rad(90.0)
			var ang := TAU * float(i) / 3.0
			barrel.position = Vector3(cos(ang) * 0.055, sin(ang) * 0.055, -0.46)
			cluster.add_child(barrel)
		var minigun_spin := cluster.create_tween().set_loops()
		minigun_spin.tween_property(cluster, "rotation:z", TAU, 0.5).as_relative()
		# 弹链：从机腹弹箱斜拉到枪匣后部。
		var feed := _box(Vector3(0.06, 0.06, 0.34), Vector3(-0.10 * side, -0.16, 0.34), warn)
		feed.rotation.x = deg_to_rad(28.0)
		pod.add_child(feed)

	return heli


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


## 炮手枪口的世界坐标：炮塔节点局部 -Z 1.35 米处（枪管末端）。
func _heli_muzzle_pos(gun_mount: Node3D) -> Vector3:
	if gun_mount == null or not is_instance_valid(gun_mount):
		return Vector3.ZERO
	return gun_mount.to_global(Vector3(0.0, 0.0, -1.35))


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
	flash.light_energy = 5.0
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


func _recon_indices(center: Vector3) -> PackedInt32Array:
	var out := PackedInt32Array()
	var nodes := _ordered_enemies()
	for i in nodes.size():
		var body := nodes[i] as Node3D
		if body == null:
			continue
		if body.global_position.distance_to(center) <= DRONE_RADIUS:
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
	if head is Node3D:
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
	if best.has_method("take_hit"):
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
