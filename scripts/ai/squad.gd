class_name Squad
extends Node

## 小队层：生成混合兵种、指挥官指挥链、情报共享、清剿判定。
## 指挥官存活时全队共享接触点并服从广播指令；指挥官死亡后指挥链断开，
## report_contact/broadcast_order 全部失效，各 AI 只靠自己的感知行动。

signal cleared
## Boss 阵亡。与 cleared 分开的原因：Boss 战的胜利条件是“击毙 Boss”，
## 不是“清空小队”——Boss 半血召的 2 名支援散在 15 米内，
## 光杀 Boss 以前不触发任何结算，玩家很容易以为这局打不赢。
signal boss_killed
signal leader_killed

const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")

## 指挥官下达的职责。没有指挥官时所有 AI 都是 NONE，各自为战。
## 后半段是"指挥官存活"专属的协同战术，指挥链一断就全部退回 NONE。
enum Order { NONE, SUPPRESS, FLANK, ADVANCE, HOLD, ENTRY, ROOM_CLEAR, BAIT, OVERWATCH }

## 交叉火力最小夹角：两名压制手在玩家两侧的方位差低于这个角度就不算夹击。
const CROSSFIRE_MIN_DEG := 60.0
## 反压制：被压住的队员喊一个最近队友朝压制源打多久、两次呼叫的最小间隔。
const COUNTER_FIRE_DURATION := 3.0
const COUNTER_FIRE_COOLDOWN := 1.5
## 成对跃进的轮换周期：一对两人里同一时刻只放一个人移动，另一个架枪掩护。
const ADVANCE_PAIR_SWAP := 2.5
## 成对跃进的超时回退：mover 超过 6 秒还没到位就强制换人，避免卡死在寻路上。
const ADVANCE_PAIR_TIMEOUT := 6.0
## 包夹方向锁定时间：期间只跟玩家位置平移，不重新按玩家朝向取侧后。
const FLANK_DIR_LOCK := 10.0

## 增援机制：初始只放少量敌人（含指挥官），之后每击杀几个就在玩家看不见的地方
## 补刷几个，直到把这一局的总额度用完。同屏人数因此恒定在 6~8，AI 与物理开销
## 跟着降下来，战斗却变成"打不完的援军"。
const REINFORCE_INITIAL := 8      # 开局只放这么多（含指挥官；正好覆盖 5 种以上兵种）
const REINFORCE_TRIGGER := 2      # 击杀几个触发一批
const REINFORCE_BATCH := 2        # 每批补几个
const REINFORCE_ALIVE_CAP := 8    # 同屏存活上限（含指挥官）
const PLAYER_SAFE_RADIUS := 45.0  # 开局出生点离玩家至少这么远、且必须在视野外
const REINFORCE_MIN_DIST := 45.0  # 刷点离玩家至少这么远
const REINFORCE_MAX_DIST := 90.0  # 也不能刷到对面尽头看不见的地方
## 还能补刷多少人。为 0 时 all_dead() 才算真清剿完成。
var _reinforce_budget := 0
var _reinforce_kills := 0

## 室内判定与出入口扫描的节流间隔。射线只在小队层每 0.5 秒做一轮，
## 7 个敌人各自每帧打射线会明显吃物理查询预算。
const TACTICAL_SCAN_INTERVAL := 0.5
## 一套协同战术至少保持 4 秒。指挥官可能每 3~5 秒重评一次，
## 不加这个下限会在两套方案之间来回切换，玩家看到的是整队原地抽搐。
const TACTIC_MIN_SECONDS := 4.0
## 出入口扫描：从玩家向 24 个方向打水平射线，能直通室外的方向就是门洞。
## 门宽 3 米，16 个方向（22.5 度）在玩家靠近墙角时可能整根射线错过门洞，
## 24 个方向（15 度）更稳，且每 0.5 秒才扫一次，开销可以接受。
const ENTRY_SCAN_DIRS := 24
const ENTRY_SCAN_RADIUS := 9.0

## 旧版固定构成，保留给外部脚本引用；实际生成改由 Factions.composition(faction_id) 决定。
const COMPOSITION := [
	"commander", "rifleman", "rifleman", "rusher", "sniper", "grenadier", "heavy",
]

var level: LevelBuilder
var player: Player
var enemies: Array = []
var commander: EnemyAgent = null
# 当前派系。activate() 从 GameState.faction_id 读取，读不到就用亡命佣兵。
var faction_id := "irregular"

var shared_pos := Vector3.ZERO
var shared_time := -1000.0
var order_pos := Vector3.ZERO
var order_time := -1000.0

var _orders: Dictionary = {}
var _order_generation := 0

# 压制射击打点：SUPPRESS 队员每次开火刷新，ADVANCE 据此选择跃进时机。
var suppress_time := -1000.0

# 队友枪声事件：最近一次有人开枪的位置/时间/射手。限流 0.5 秒，
# 供听不见玩家枪声的队友循声调查——不直接 report_contact，避免全图瞬间报点。
var shot_pos := Vector3.ZERO
var shot_time := -1000.0
var shot_shooter_id := -1
const SHOT_EVENT_THROTTLE := 0.5

# 最近一次有队员被玩家火力压制的时刻；指挥官据此临时收缩包抄。
var _suppress_report_time := -1000.0

## 压制火力明细：谁、朝哪打、什么时候。全局 suppress_time 只回答"有人开火"，
## 回答不了"火力是否盖在玩家身上"——盲射旧位置、刮角扫射也会刷新全局窗口。
var _suppress_shots: Array = []
const SUPPRESS_SHOT_CAP := 12
const SUPPRESS_COVER_RADIUS := 6.0
## 上一次派人反压制的时间，用来节流（被压制是每发子弹都会触发的）。
var _counter_fire_time := -1000.0
## ADVANCE 成对跃进的配对表：[[甲,乙], [丙,丁], ...]。
var _advance_pairs: Array = []
## 每对当前 mover 与开始时间：{pair_index: {"mover_id": int, "start": float}}。
## 到位互斥 + 超时回退，不再按全局时钟盲轮。
var _pair_mover_state: Dictionary = {}
## 每名包夹手锁定的包夹方向（enemy → {forward, time}）。
var _flank_dir_cache := {}

# 投雷突击窗口：掷弹兵报出落点，ADVANCE 队员据此改冲落点附近掩体。
var grenade_flush_pos := Vector3.ZERO
var grenade_flush_time := -1000.0

# 最近一次队友阵亡的位置与时间，供附近敌人做应激反应。
var death_pos := Vector3.ZERO
var death_time := -1000.0

# 投雷掩护：掷弹兵投雷时，指挥官指定一名 SUPPRESS 队员保持持续开火，
# 让玩家不敢探头还击。持续 3 秒，指挥链断开后立即失效。
var grenade_support: EnemyAgent = null
var grenade_support_time := -1000.0

# 换弹掩护：一名队员换弹时，就近点一名队友临时 SUPPRESS 3.5 秒，
# 持续火力不断档，玩家就不敢趁换弹探头。指挥链断开后一起失效。
var reload_support: EnemyAgent = null
var reload_support_time := -1000.0

# 双人探头轮换：每次重新分配职责时交换同组两人的蹲/站姿态。
var _peek_swap := false

# 室内判定与最近出入口的缓存（小队层每 0.5 秒刷新）。
var _player_indoors := false
var _entry_point := Vector3.ZERO
var _has_entry := false
var _block_points: Array[Vector3] = []
var _tactical_scan_timer := 0.0
# 入口方向与玩家到门框的距离。建筑大小不一，只靠"门外 9 米"的固定点算门内占位
# 会在小建筑里把房间占位算到门外，所以沿射线采样头顶天花板，找出真正的门框位置。
var _entry_dir := Vector3(0, 0, 1)
var _entry_door_dist := 6.0

# 双人突入（ENTRY）：主攻手 + 掩护手。掩护手就位、主攻手进门的推进状态
# 都放在小队层，两个 AI 不直接互相引用，指挥链断开时一起作废。
var _entry_lead: EnemyAgent = null
var _entry_cover: EnemyAgent = null
var _entry_cover_ready := false
var _entry_lead_inside := false

# 围房清剿（ROOM_CLEAR）：突入组与封锁组。
var _clear_units: Array = []
var _block_units: Array = []
var _block_anchor_cache: Array[Vector3] = []
var _block_anchor_time := -1000.0

# 诱饵狙击（BAIT / OVERWATCH）。
var _bait_unit: EnemyAgent = null
var _overwatch_unit: EnemyAgent = null
var _bait_anchor := Vector3.ZERO
var _overwatch_anchor := Vector3.ZERO

# 上次真正重新分配职责的时间，用来保证一套战术至少跑满 4 秒。
var _last_assign_time := -1000.0

var _active := false
var _cleared := false
var _leader_reported := false


func setup(level_ref: LevelBuilder, player_ref: Player) -> void:
	level = level_ref
	player = player_ref


func activate() -> void:
	if _active:
		return
	_active = true
	faction_id = _resolve_faction_id()
	_spawn()


## 分帧版激活：进图时用这个，敌人逐个生成，不在一帧里堵两秒。
func activate_staged(on_step: Callable = Callable()) -> void:
	if _active:
		return
	_active = true
	faction_id = _resolve_faction_id()
	await spawn_staged(on_step)


## 重建小队：部署台换了派系后调用，清理旧单位再按当前派系重新生成。
func respawn() -> void:
	for e in enemies:
		if is_instance_valid(e):
			# queue_free 要到帧末才真正移除，先摘组避免这一帧被统计成存活敌人。
			e.remove_from_group("enemies")
			e.queue_free()
	enemies.clear()
	commander = null
	_cleared = false
	_leader_reported = false
	shared_time = -1000.0
	order_time = -1000.0
	suppress_time = -1000.0
	_suppress_shots.clear()
	shot_time = -1000.0
	shot_shooter_id = -1
	_suppress_report_time = -1000.0
	grenade_flush_time = -1000.0
	death_time = -1000.0
	_orders.clear()
	_pair_mover_state.clear()
	# 旧小队的 EnemyAgent 已 queue_free，战术名单/掩护目标必须一起清空，
	# 否则新小队会拿到指向已释放节点的引用。
	grenade_support = null
	reload_support = null
	reload_support_time = -1000.0
	_peek_swap = false
	_entry_lead = null
	_entry_cover = null
	_entry_cover_ready = false
	_entry_lead_inside = false
	_entry_dir = Vector3(0, 0, 1)
	_entry_door_dist = 6.0
	_clear_units.clear()
	_block_units.clear()
	_block_anchor_cache.clear()
	_block_anchor_time = -1000.0
	_bait_unit = null
	_overwatch_unit = null
	_last_assign_time = -1000.0
	faction_id = _resolve_faction_id()
	_spawn()


## 从全局状态读取派系。game_state.gd 没加 faction_id 字段时 get() 返回 null，
## 或值不在派系表里，都回退亡命佣兵，保证开局一定有敌人。
func _resolve_faction_id() -> String:
	var value: Variant = GameState.get("faction_id")
	# 允许 String 或 StringName，避免其他界面用 StringName 存派系 id 时读不到。
	if value is String or value is StringName:
		var wanted := str(value)
		if not Factions.by_id(wanted).is_empty():
			return wanted
	return "irregular"


func _spawn() -> void:
	var plan := _spawn_plan()
	if plan.is_empty():
		return
	var kinds: Array = plan["kinds"]
	var pool: Array = plan["pool"]
	for i in kinds.size():
		_spawn_one(i, String(kinds[i]), pool)


## 分帧生成：进图时这一步实测两秒左右（十几个敌人的模型、AI、导航一起建），
## 放到一帧里就是一次明显的卡顿。每生成一个让一帧，遮罩的进度条能继续走。
func spawn_staged(on_step: Callable = Callable()) -> void:
	var plan := _spawn_plan()
	if plan.is_empty():
		return
	var kinds: Array = plan["kinds"]
	var pool: Array = plan["pool"]
	for i in kinds.size():
		_spawn_one(i, String(kinds[i]), pool)
		if on_step.is_valid():
			on_step.call(0.985 + 0.013 * float(i + 1) / float(kinds.size()), "正在部署敌人")
		await get_tree().process_frame


## 生涯前期压制系数：第 1 张 0.55 → 第 60 张 1.0 线性。
## 非生涯局（自由清剿/战役/多人）一律 1.0。
func _career_threat() -> float:
	if not (GameState.career_pending or GameState.career_active()):
		return 1.0
	var contract: Dictionary = GameState.career_contract
	if contract.is_empty():
		return 1.0
	return CareerContractsScript.threat_for(int(contract.get("slot", 0)))


## 按前期压制系数下调敌人的反应速度、射速与枪法，Boss 编成也吃这一份。
func _apply_career_threat(type_def: Dictionary) -> void:
	var threat := _career_threat()
	if threat >= 0.999:
		return
	var soft := 1.0 / threat
	type_def["reaction_time"] = float(type_def.get("reaction_time", 0.45)) * soft
	type_def["fire_interval"] = float(type_def.get("fire_interval", 0.32)) * soft
	type_def["spread_mult"] = float(type_def.get("spread_mult", 1.0)) * soft


## 决定这一局生成多少人、什么兵种、从哪些点出。
## 会写 _reinforce_budget 等状态，所以同步与分帧两条路都从这里进。
func _spawn_plan() -> Dictionary:
	# respawn() 不经过 activate()；未激活时绝不能再把敌人建出来。
	if not _active or level == null:
		return {}
	var spawns := level.enemy_spawns
	if spawns.is_empty():
		return {}
	# 人数 = 派系模板 × 场地大小系数 × 合作模式 1.6 倍。正式城区扩到 100×140 后
	# 敌人太稀，会变成逐个点名；提高密度但不超过出生点数量，避免敌人叠点。
	# 至少 10 人，保证大城区里始终有足够的目标可打。
	# 模板循环补人，但指挥官只保留一个，第二遍循环里再出现的指挥官降级成步枪兵。
	var roster := Factions.composition(faction_id)
	var faction: Dictionary = Factions.by_id(faction_id)
	var exact := bool(faction.get("exact_composition", false))
	var target := Factions.scaled_count(faction_id, level.arena_extent())
	# Boss 战是精确编制（1 Boss + 3 护卫）。普通派系会按场地大小放大 2.2 倍、
	# 至少 14 人，Boss 战直接套用会被复制成一排 Boss，验收里的「1 Boss + 3 兵」也不成立。
	target = roster.size() if exact else maxi(14, int(round(float(target) * 2.2)))
	if GameState.enemy_count_override >= 0:
		# 部署台覆盖值：支持 0（纯 PVP）到 32 人；超过出生点时 _spawn_position
		# 会绕点外圈错开，不再被出生点数量截断。
		target = clampi(GameState.enemy_count_override, 0, 32)
	elif not exact:
		target = mini(target, spawns.size())
	# 生涯前期：总人数按幕系数打折，开局投放量与增援额度一起缩。
	# 幕一约 8 人且没有增援，幕四才回到满编。
	var threat := _career_threat()
	if threat < 0.999 and not exact:
		target = maxi(6, int(round(float(target) * threat)))
	# 增援模式：开局只放 REINFORCE_INITIAL 个，剩下的留到击杀后补刷。
	# 死亡竞赛这类 4 人的小规模局（override 就是 4）不受影响，预算为 0。
	var total_budget := target
	target = mini(target, REINFORCE_INITIAL)
	_reinforce_budget = maxi(0, total_budget - target)
	_reinforce_kills = 0
	# 部署完成时玩家可能已经移动/换点：再按实际位置筛一次。
	# 45 米内、以及玩家当前看得见的出生点一律不用——潜行玩法要求进图时
	# 玩家眼前没有敌人，不能被"视野内的出生点"直接怼脸。
	var spawn_pool: Array[Vector3] = []
	for p in spawns:
		if player == null or p.distance_to(player.global_position) >= PLAYER_SAFE_RADIUS:
			spawn_pool.append(p)
	if player != null:
		var hidden: Array[Vector3] = []
		for p in spawn_pool:
			if not _player_can_see_pos(p):
				hidden.append(p)
		spawn_pool = hidden
	if spawn_pool.size() < target:
		# 不再退回「全部出生点」：那样会把玩家出生点旁边、甚至基地门口的
		# 出生点拉回来，进图第一眼就撞见人。按距离从远到近补齐，最近的
		# 也至少留 25 米；补齐后仍然不够就让这一局少几个人。
		var origin: Vector3 = player.global_position if player != null else Vector3.ZERO
		var ranked: Array[Vector3] = []
		for p in spawns:
			ranked.append(p)
		ranked.sort_custom(func(a: Vector3, b: Vector3) -> bool:
			return a.distance_to(origin) > b.distance_to(origin))
		for p in ranked:
			if spawn_pool.size() >= target:
				break
			if spawn_pool.has(p):
				continue
			if player != null and p.distance_to(player.global_position) < 25.0:
				continue
			spawn_pool.append(p)
	if spawn_pool.is_empty():
		# 只有地图极小、出生点全在 25 米内这种情况才用原列表兜底，
		# 否则宁可空着也不把敌人放到玩家脸上（空列表 = 这局不刷人）。
		if spawns.size() <= 2:
			for p in spawns:
				spawn_pool.append(p)
	var kinds: Array[String] = []
	var pick := 0
	while kinds.size() < target and pick < target * 3:
		var kind_pick: String = roster[pick % roster.size()]
		# 指挥官和 Boss 都是“首领”岗位：全队只保留一个，重复的降级成步枪兵。
		var has_leader := kinds.has("commander") or kinds.has("boss")
		if (kind_pick == "commander" or kind_pick == "boss") and has_leader:
			kind_pick = "rifleman"
		kinds.append(kind_pick)
		pick += 1
	_apply_career_mix(kinds, exact)
	_ensure_medics(kinds, exact)
	return {"kinds": kinds, "pool": spawn_pool}


## 编组里按比例塞医疗兵：每 6 人 1 个，人数不足 6 也给 1 个。
## 只换兵种不换人数，所以 career 的 threat 曲线、增援额度、出生点分配全都不受影响。
## exact（Boss 战 1 Boss + 3 护卫这类手写名单）原样放行，不往里塞卫生员。
func _ensure_medics(kinds: Array[String], exact: bool) -> void:
	if exact or kinds.is_empty() or kinds.has("medic"):
		return
	# 先把能改成医疗兵的槽位挑出来：杂兵优先，全是精锐时才退让到任何非首领槽位。
	var slots: Array[int] = []
	for i in kinds.size():
		var kind: String = kinds[i]
		if kind == "rifleman" or kind == "rusher":
			slots.append(i)
	if slots.is_empty():
		for i in kinds.size():
			var kind: String = kinds[i]
			if kind != "commander" and kind != "boss":
				slots.append(i)
	if slots.is_empty():
		return
	var want := mini(maxi(1, int(kinds.size() / 6.0)), slots.size())
	# 从队尾往前挑：第一个槽位留给普通杂兵，免得开局迎面就是一个卫生员。
	for n in want:
		kinds[slots[slots.size() - 1 - n]] = "medic"


## 生涯合同的敌人构成（杂兵 / 精锐 / 混合）。只换兵种，不改人数、出生点与派系。
## Boss 战是精确编制，原样放行，不能被这里洗掉 Boss。
func _apply_career_mix(kinds: Array[String], exact: bool) -> void:
	if exact or kinds.is_empty():
		return
	if not GameState.career_pending and not GameState.career_active():
		return
	var mix := String(GameState.career_contract.get("enemy_mix", "mixed"))
	if mix == "" or mix == "mixed":
		return
	for i in kinds.size():
		var kind: String = kinds[i]
		if mix == "grunts":
			# 杂兵：没有狙击手/重装，也没人指挥；冲锋兵与步枪兵混着上。
			# Boss 不参与洗牌：它是剧情节点，被降级成步枪兵等于这局没有 Boss。
			if kind in ["sniper", "heavy", "commander"]:
				kinds[i] = "rusher" if i % 3 == 0 else "rifleman"
		elif mix == "elite":
			# 精锐：没有冲锋兵，狙击手与重装占比更高，指挥官保留。
			if kind == "rusher":
				kinds[i] = "sniper" if i % 2 == 0 else "heavy"


## 终局派系（生涯第 60 张合同）才用强化版 Boss 数据（520 血 / 120 发弹链）。
## 其它派系——包括普通 Boss 战和战役第 4 章——仍是 420 血的精英指挥官。
func _boss_elite() -> bool:
	return faction_id == "shadow_final"


## 建一个敌人。顺序不能换：派系要在 add_child 之前写（模型在 _ready 里按派系加标记），
## configure() 要在 add_child 之后（它依赖节点已入树）。
func _spawn_one(index: int, kind: String, pool: Array) -> void:
	var type_def := Factions.apply_modifiers(faction_id, EnemyTypes.by_kind(kind, _boss_elite()))
	_apply_career_threat(type_def)
	var enemy := EnemyAgent.new()
	# 派系必须在 add_child 之前写入：模型在 _ready 里按派系加黑色标记。
	enemy.faction_id = faction_id
	enemy.name = "Enemy%d_%s" % [index, kind]
	add_child(enemy)
	enemy.global_position = _spawn_position(pool, index)
	enemy.role = _role_for(kind, index)
	enemy.configure(level, self, player, type_def)
	# 黑杰克小队全员热成像：可见的红点标记 + 透烟观察。
	if bool(Factions.by_id(faction_id).get("thermal_all", false)):
		enemy.add_thermal_device()
	enemies.append(enemy)
	# Boss 占指挥官位置：协同战术（围房/狙击待命）靠 is_leader_alive() 和
	# is_commander 的实例调 assign_orders()，不把 Boss 放进这个槽位就永远没人下命令。
	if kind == "commander" or kind == "boss":
		commander = enemy


## 运行时补刷一个敌人（Boss 二阶段召唤支援）。返回新建的实例，失败返回 null。
## 顺序不能换：派系必须在 add_child 之前写入，模型在 _ready 里按派系加识别标记；
## configure() 必须在 add_child 之后，它依赖节点已入树。
func add_enemy(kind: String, pos: Vector3, support_of = null) -> EnemyAgent:
	if level == null:
		return null
	var type_def := Factions.apply_modifiers(faction_id, EnemyTypes.by_kind(kind, _boss_elite()))
	_apply_career_threat(type_def)
	var enemy := EnemyAgent.new()
	enemy.faction_id = faction_id
	enemy.name = "EnemySupport%d_%s" % [enemies.size(), kind]
	add_child(enemy)
	enemy.global_position = Vector3(pos.x, 0.1, pos.z)
	enemy.role = _role_for(kind, enemies.size())
	enemy.configure(level, self, player, type_def)
	if bool(Factions.by_id(faction_id).get("thermal_all", false)):
		enemy.add_thermal_device()
	if support_of != null:
		# 存 instance_id 而不是节点引用：Boss 先死时引用会变成悬空对象，
		# 用 id 比较不会碰已释放的内存。
		enemy.set_meta("support_of", support_of.get_instance_id())
	enemies.append(enemy)
	return enemy


## Boss 二阶段：在 Boss 周围 15 米内撒 2 名支援，只刷这 2 个。
## 支援名单跟派系走：普通 Boss 战（boss_squad）仍是冲锋兵 + 掷弹兵；
## 终局派系（shadow_final）改成重装兵 + 步枪兵——终局战压过来的是暗影小队的建制内单位，
## 不带贴脸冲锋兵和掷弹兵，否则玩家在 Boss 二阶段会被一个手雷直接清空血量。
## 选点照抄空投：从 y=60 向下打射线，拒绕屋顶/楼板上的点（y > 2）。
func request_summon_support(boss) -> void:
	if level == null or boss == null or not is_instance_valid(boss):
		return
	var placed: Array[Vector3] = []
	for kind in _summon_kinds():
		var spot := _summon_point(boss.global_position, placed)
		if spot == Vector3.ZERO:
			continue
		placed.append(spot)
		add_enemy(String(kind), spot, boss)


## 二阶段支援名单：终局派系只叫暗影小队建制内的重装 + 步枪，
## 其它派系（含普通 Boss 战）保持冲锋兵 + 掷弹兵。单独成函数是为了能被探针直接调用。
func _summon_kinds() -> Array:
	if faction_id == "shadow_final":
		return ["heavy", "rifleman"]
	return ["rusher", "grenadier"]


## 找一个能站人的地面点：离 Boss 15 米内、离已刷的支援至少 4 米。
func _summon_point(center: Vector3, placed: Array[Vector3]) -> Vector3:
	var bounds := Rect2(-40.0, -60.0, 80.0, 120.0)
	var raw: Variant = level.get("play_bounds")
	if raw is Rect2:
		bounds = raw
	var space := level.get_world_3d().direct_space_state
	for _attempt in 24:
		var angle := randf() * TAU
		var dist := 15.0 * sqrt(randf())
		var x := clampf(center.x + cos(angle) * dist, bounds.position.x + 2.0, bounds.end.x - 2.0)
		var z := clampf(center.z + sin(angle) * dist, bounds.position.y + 2.0, bounds.end.y - 2.0)
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(x, 60.0, z), Vector3(x, -2.0, z), 1)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		var point: Vector3 = hit.get("position", Vector3.ZERO)
		if point.y > 2.0:
			continue
		var flat := Vector3(point.x, 0.1, point.z)
		var too_close := false
		for other in placed:
			if flat.distance_to(Vector3(other.x, 0.1, other.z)) < 4.0:
				too_close = true
				break
		if too_close:
			continue
		return flat
	return Vector3.ZERO


## Boss 阵亡：把它召来的支援一起清掉，不留残兵。
## 只清 support_of 指向它的单位，不碰 Squad._cleared 的锁存语义。
func clear_supports_of(boss) -> void:
	if boss == null:
		return
	var boss_id: int = boss.get_instance_id()
	var kept: Array = []
	for e in enemies:
		if not is_instance_valid(e):
			continue
		if int(e.get_meta("support_of", 0)) == boss_id:
			e.remove_from_group("enemies")
			e.queue_free()
		else:
			kept.append(e)
	enemies = kept


## 夜间装备：亡命佣兵与曜石保安在夜战里戴双筒夜视仪；铁锈帮没有。
## 敌人模型在部署台确认前就建好了，所以由 main 在部署完成时补挂。
func apply_night_gear(night: bool) -> void:
	# 黑杰克小队用热成像，不需要夜视仪。
	var faction_has_nvg := faction_id == "irregular" or faction_id == "taliban"
	for e in enemies:
		if not is_instance_valid(e):
			continue
		if night and faction_has_nvg and not e.is_dead():
			e.add_night_vision()
		else:
			e.clear_night_vision()


## 人数多于出生点时绕出生点外圈错开，避免两个敌人叠在同一点。
func _spawn_position(spawns: Array[Vector3], index: int) -> Vector3:
	var pos: Vector3 = spawns[index % spawns.size()]
	var lap := floori(float(index) / float(spawns.size()))
	if lap <= 0:
		return pos
	var angle := TAU * float(index) / float(maxi(spawns.size(), 1))
	pos += Vector3(cos(angle), 0.0, sin(angle)) * 2.0 * float(lap)
	pos.y = 0.1
	return pos


func _role_for(kind: String, index: int) -> String:
	if kind == "rifleman":
		return ["rifleman", "flanker", "suppressor"][index % 3]
	return kind


func is_leader_alive() -> bool:
	return commander != null and is_instance_valid(commander) and not commander.is_dead()


func report_contact(from_pos: Vector3, pos: Vector3) -> void:
	if not is_leader_alive():
		return
	var now := Time.get_ticks_msec() / 1000.0
	if now - shared_time > 0.1 or from_pos.distance_to(pos) < 30.0:
		shared_pos = pos
		shared_time = now


func get_shared_contact() -> Dictionary:
	if shared_time < 0.0:
		return {}
	return {"pos": shared_pos, "time": shared_time}


func broadcast_order(pos: Vector3) -> void:
	if not is_leader_alive():
		return
	order_pos = pos
	order_time = Time.get_ticks_msec() / 1000.0


func get_order() -> Dictionary:
	if not is_leader_alive():
		return {}
	var now := Time.get_ticks_msec() / 1000.0
	if now - order_time > 8.0:
		return {}
	return {"pos": order_pos, "time": order_time}


## 给全队重新下发这一轮战术：先按与玩家的距离排队活着的敌人，卫生员和重伤员固定待命，
## 再按接敌状态与派系点数选围房/突入/诱饵，剩下的人走常规火力分配。
## 距上次分配不足 TACTIC_MIN_SECONDS 时直接返回；_orders 由本函数整体重写。
func assign_orders() -> void:
	if not is_leader_alive() or player == null:
		_orders.clear()
		return

	# 一套战术至少跑满 4 秒再重评，避免指挥官每次重规划都换方案。
	# _orders 为空（刚开局/刚重生）时不拦截，保证第一轮能立刻分配。
	if not _orders.is_empty() and _now() - _last_assign_time < TACTIC_MIN_SECONDS:
		return

	# 顺手刷新室内/出入口缓存，确保下面的决策用的是最新地形判断。
	_tactical_scan(0.0)

	_last_assign_time = _now()
	_orders.clear()
	_order_generation += 1
	_reset_tactic_slots()

	var living: Array = []
	for e in enemies:
		if not e.is_dead():
			living.append(e)
	if living.is_empty():
		return

	living.sort_custom(func(a, b) -> bool:
		return a.global_position.distance_to(player.global_position) \
			< b.global_position.distance_to(player.global_position))

	# 卫生员固定 HOLD（不参加突入/围房/包抄），血量 < 40% 的人也强制 HOLD：
	# 两种人都不该被协同战术挑走，留在后方待命或包扎。
	var pool: Array = []
	for e in living:
		if e.kind == "medic" or e.health < e.max_health * 0.4:
			_orders[e] = Order.HOLD
		else:
			pool.append(e)

	# 没有实际接触就把全队拉去围房/设伏，会让开局直接奔着玩家出生点跑。
	var contact := has_recent_contact(12.0)
	var indoors := is_player_indoors()

	# 优先级：ROOM_CLEAR > ENTRY > BAIT，各自条件不成立就回落到常规火力分配。
	# 难度不再靠伤害，而是靠这个派系买得起哪些协同战术：
	# 铁锈帮 0 点（只会各自为战），亡命佣兵 2 点（突入/诱饵），曜石保安 5 点（全套）。
	var assigned := false
	if contact and indoors and living.size() >= 4 \
			and Factions.can_use_tactic(faction_id, "room_clear"):
		# 围房会重排入口/封锁角色，先作废旧的双人突入状态。
		_drop_entry()
		assigned = _assign_room_clear(pool)
	var entry_assigned := false
	if not assigned and contact and indoors \
			and Factions.can_use_tactic(faction_id, "entry"):
		entry_assigned = _assign_entry(pool)
		assigned = entry_assigned
	if not assigned and contact and not indoors \
			and Factions.can_use_tactic(faction_id, "bait"):
		assigned = _assign_bait(pool)
	# 本轮没有执行 ENTRY 就清掉突入状态，避免下次沿用几秒前的"掩护手已就位"。
	if not entry_assigned:
		_drop_entry()

	# 剩下的人仍按原来的交叉火力 / 包抄 / 跃进分配。
	# 这样新战术最多占 4 人，永远留人正面压制玩家。
	var remaining: Array = []
	for e in pool:
		if not _orders.has(e):
			remaining.append(e)
	# 玩家上楼时按现实打法：最多两人负责上楼（一个上、一个跟），其余留在梯口压制。
	if player != null and contact and player.global_position.y > 2.0:
		remaining = _stair_assault(remaining)
	_assign_normal(remaining)

	# 换弹掩护压过常规职责：压制窗口只有 3.5 秒，不能被这一轮分配冲掉。
	_reapply_reload_support()
	# 最后做双人掩体配对：一蹲一站，下一轮交换。
	_assign_peek_pairs()
	# 再把推进入员两两配对，供成对跃进使用（一压一冲）。
	_build_advance_pairs()


## 上楼突击：只放行离楼梯最近的两个人，其余改为 HOLD（原地架枪掩护梯口）。
func _stair_assault(pool: Array) -> Array:
	if level == null or pool.is_empty():
		return pool
	var best: Dictionary = {}
	var best_d := 30.0
	for b in level.buildings:
		# 仓库没有梯子，选中它会让“上楼突击”直接失效。
		if b.get("stair", Vector3.ZERO) == Vector3.ZERO \
				and b.get("roof_stair", Vector3.ZERO) == Vector3.ZERO:
			continue
		var c: Vector3 = b["center"]
		var d := Vector2(player.global_position.x - c.x, player.global_position.z - c.z).length()
		if d < best_d:
			best_d = d
			best = b
	if best.is_empty():
		return pool
	# 玩家在屋顶时集合点改成室外坡道底部，否则会把人全塞到室内梯口。
	var on_roof := player.global_position.y > float(best.get("height", 7.3)) - 1.0
	var stair: Vector3 = best.get("stair", Vector3.ZERO)
	if on_roof:
		stair = best.get("roof_stair", Vector3.ZERO)
	if stair == Vector3.ZERO:
		return pool

	pool.sort_custom(func(a, b) -> bool:
		return a.global_position.distance_to(stair) < b.global_position.distance_to(stair))
	var out: Array = []
	for i in pool.size():
		var e = pool[i]
		if i < 2:
			out.append(e)
		else:
			_orders[e] = Order.HOLD
	return out


## 常规火力分配：交叉火力压制手 + 两名包夹手 + 其余跃进。
func _assign_normal(pool: Array) -> void:
	if pool.is_empty():
		return

	# 卫生员不参与推进：固定留在后方待命掩体，8 米内有伤员时由 _tick_medic 接管。
	# 这样他不会跟着突击手一起冲进火线，也不会被挑成压制手挡在枪线上。
	var combat: Array = []
	for e in pool:
		if e.kind == "medic":
			_orders[e] = Order.HOLD
		else:
			combat.append(e)
	if combat.is_empty():
		return

	# 有重装兵时优先让他担任第一压制手：指挥官在时会用机枪刮角封路，
	# 这也是 SHRED 战术（玩家失联后扫射角落）唯一天然出场的入口。
	# 暗影 · 终局的重装突击兵（juggernaut）比机枪手更耐打，排在机枪手之前当第一压制；
	# 没有 juggernaut 时行为与旧版完全一样。第二名压制手仍按 60 度夹角规则挑选。
	var suppressors: Array = []
	if is_leader_alive():
		for e in combat:
			if e.kind == "juggernaut":
				suppressors.append(e)
				break
	if suppressors.is_empty() and is_leader_alive():
		for e in combat:
			if e.kind == "heavy":
				suppressors.append(e)
				break

	# 交叉火力：第一名压制手取最近；第二名必须与他在玩家两侧夹角超过 60 度，
	# 这样玩家无论转身朝哪边都会暴露给另一侧。没有合格角度时退回次近。
	for e in combat:
		if suppressors.is_empty():
			suppressors.append(e)
			continue
		if suppressors.size() == 1:
			var first: Vector3 = suppressors[0].global_position
			var first_bearing := _bearing_from_player(first)
			var other_bearing := _bearing_from_player(e.global_position)
			if rad_to_deg(_angle_between(first_bearing, other_bearing)) >= CROSSFIRE_MIN_DEG:
				suppressors.append(e)
				break
	if suppressors.size() == 1:
		for e in combat:
			if e == suppressors[0]:
				continue
			suppressors.append(e)
			break

	# 玩家 14 米内有烟团时本轮不派包抄手：烟里绕后容易和队友撞在一起、
	# 也看不清目标。名额不给 FLANK，剩下的队员按下面的原逻辑落成 ADVANCE。
	var smoke_near := player != null \
		and not SmokeField.nearest_cloud(player.global_position, 14.0).is_empty()
	# 刚有人被玩家火力压住时也先不派包抄手：先全员稳住正面火力，
	# 等人从掩体后缓过来再恢复绕后，避免被逐个点名。
	var flank_slots := 0 if smoke_near or squad_under_fire(3.0) else 2
	# 侦察兵天生是包夹手：包抄名额先给他（再退到刺客），名额被占掉的槽不再重复分配。
	# 这样「跑得最快、看得最远」的兵种总出现在侧翼，而不是跟着步枪兵走正面。
	var flankers: Array = []
	if flank_slots > 0:
		for e in combat:
			if flank_slots <= 0:
				break
			if e in suppressors or e.kind != "scout":
				continue
			flankers.append(e)
			flank_slots -= 1
	if flank_slots > 0:
		# 刺客（暗影 · 终局）走突入/绕后，和侦察兵同一套包抄逻辑，优先级排在后面。
		for e in combat:
			if flank_slots <= 0:
				break
			if e in suppressors or e in flankers or e.kind != "assassin":
				continue
			flankers.append(e)
			flank_slots -= 1
	for e in combat:
		var order := Order.ADVANCE
		if e in suppressors:
			order = Order.SUPPRESS
		elif e in flankers:
			order = Order.FLANK
		elif flank_slots > 0:
			# 剩下的人里仍按距离取两名包夹手，左右两翼由 flank_anchor 交替分配。
			order = Order.FLANK
			flank_slots -= 1
		_orders[e] = order


## 换弹掩护的职责在本轮分配后重新压回去，保证 3.5 秒窗口内不被常规职责覆盖。
func _reapply_reload_support() -> void:
	if not is_instance_valid(reload_support) or reload_support.is_dead():
		return
	if _now() - reload_support_time > 3.5:
		return
	_orders[reload_support] = Order.SUPPRESS


## 双人掩体配对：掩体相距 4 米内、都在掩体里交战的两人一组，
## 一人蹲下探头、一人站立探头；每次重新分配职责时交换一次。
## 远距离或不同掩体的队员不配对，避免整队同时站起来露头。
func _assign_peek_pairs() -> void:
	_peek_swap = not _peek_swap
	var living: Array = []
	for e in enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		living.append(e)
	var used: Dictionary = {}
	for i in living.size():
		var a: EnemyAgent = living[i] as EnemyAgent
		if used.has(a) or not a.has_cover or a.state != EnemyAgent.State.COMBAT:
			continue
		for j in range(i + 1, living.size()):
			var b: EnemyAgent = living[j] as EnemyAgent
			if used.has(b) or not b.has_cover or b.state != EnemyAgent.State.COMBAT:
				continue
			if a.cover_target.distance_to(b.cover_target) >= 4.0:
				continue
			used[a] = true
			used[b] = true
			a.peek_low = _peek_swap
			b.peek_low = not _peek_swap
			break


## 4 人围房清剿：2 人封锁其他出口，最多 2 人同时从最近入口突入。
## 永远留至少 1 人做 SUPPRESS/ADVANCE，否则玩家会觉得"进房后没人打我"。
func _assign_room_clear(pool: Array) -> bool:
	if not _has_entry or _block_points.is_empty():
		return false

	var members: Array = []
	for e in pool:
		if e != commander:
			members.append(e)
	if members.size() < 3:
		return false

	var entry := entry_point()
	members.sort_custom(func(a, b) -> bool:
		return a.global_position.distance_to(entry) \
			< b.global_position.distance_to(entry))

	# capacity = 最多能占用的队员数，必须给常规火力留 1 人。
	var capacity := mini(pool.size() - 1, members.size())
	if capacity < 3:
		return false
	var block_n := mini(2, capacity - 1)
	var clear_n := mini(2, capacity - block_n)
	if clear_n < 1 or block_n < 1:
		return false

	var used: Dictionary = {}
	_clear_units.clear()
	_block_units.clear()
	# 突入组取离入口最近的队员，进门就分占房间两侧。
	for i in clear_n:
		var e = members[i]
		_clear_units.append(e)
		used[e] = true
		_orders[e] = Order.ROOM_CLEAR

	# 封锁组按"离各自出口最近"配对，而不是按队内序号硬分。
	for exit_pt in _block_points:
		if _block_units.size() >= block_n:
			break
		var best = null
		var best_dist := INF
		for e in members:
			if used.has(e):
				continue
			var d: float = e.global_position.distance_to(exit_pt)
			if d < best_dist:
				best_dist = d
				best = e
		if best != null:
			used[best] = true
			_block_units.append(best)
			_orders[best] = Order.ROOM_CLEAR
	# 出口扫描数量不足（例如内部隔墙挡住直射线）时，剩余名额继续用未分配队员补上。
	var idx := 0
	while _block_units.size() < block_n and idx < members.size():
		var e = members[idx]
		idx += 1
		if used.has(e):
			continue
		used[e] = true
		_block_units.append(e)
		_orders[e] = Order.ROOM_CLEAR
	return true


## 双人突入：从存活队员里挑离入口最近的两名（主攻 + 掩护）。
## 条件不满足时返回 false，调用方回落到常规火力分配。
func _assign_entry(pool: Array) -> bool:
	if not _has_entry:
		_drop_entry()
		return false
	var entry := entry_point()
	var candidates: Array = []
	for e in pool:
		if e == commander:
			continue
		if e.global_position.distance_to(entry) <= 15.0:
			candidates.append(e)
	if candidates.size() < 2:
		_drop_entry()
		return false
	candidates.sort_custom(func(a, b) -> bool:
		return a.global_position.distance_to(entry) \
			< b.global_position.distance_to(entry))

	var new_lead: EnemyAgent = candidates[0] as EnemyAgent
	var new_cover: EnemyAgent = candidates[1] as EnemyAgent
	# 同一对队员继续执行时不重置推进状态，否则每 5 秒重评都会让掩护手重新等一场。
	var same_pair := is_instance_valid(_entry_lead) and _entry_lead == new_lead \
		and is_instance_valid(_entry_cover) and _entry_cover == new_cover
	if not same_pair:
		_entry_cover_ready = false
		_entry_lead_inside = false
	_entry_lead = new_lead
	_entry_cover = new_cover
	_orders[new_lead] = Order.ENTRY
	_orders[new_cover] = Order.ENTRY
	return true


## 诱饵狙击：户外且有狙击手时，一名步枪兵主动暴露吸引火力，
## 狙击手在 25~50 米外待命，只有玩家开枪后才还击。
func _assign_bait(pool: Array) -> bool:
	var sniper: EnemyAgent = null
	for e in pool:
		# 狙击手必须不在玩家视野里，否则"待命"还没开始就被玩家先手点掉。
		if e.kind == "sniper" and not _player_can_see_pos(e.global_position):
			sniper = e as EnemyAgent
			break
	if sniper == null:
		return false
	# 诱饵优先步枪兵；塔利班只带指挥官/双狙/重装/掷弹，没有步枪兵也得能打这套战术，
	# 所以退一步让任何非狙击队员去当诱饵。
	var bait: EnemyAgent = null
	for e in pool:
		if e == sniper or e == commander:
			continue
		if e.kind == "rifleman":
			bait = e as EnemyAgent
			break
	if bait == null:
		for e in pool:
			if e != sniper and e != commander and e.kind != "sniper":
				bait = e as EnemyAgent
				break
	if bait == null:
		return false

	_overwatch_unit = sniper
	_bait_unit = bait
	_orders[sniper] = Order.OVERWATCH
	_orders[bait] = Order.BAIT
	_overwatch_anchor = _pick_overwatch_cover(sniper)
	_bait_anchor = _pick_bait_spot(bait)
	return true


func _reset_tactic_slots() -> void:
	_clear_units.clear()
	_block_units.clear()
	_block_anchor_cache.clear()
	_bait_unit = null
	_overwatch_unit = null
	# 每轮重新分配前先站直，配对成功的人再由 _assign_peek_pairs 决定蹲/站。
	for e in enemies:
		if is_instance_valid(e):
			e.peek_low = false


func _drop_entry() -> void:
	_entry_lead = null
	_entry_cover = null
	_entry_cover_ready = false
	_entry_lead_inside = false


# ---------- 新战术的查询接口（enemy.gd 只读这些，不直接碰内部状态） ----------

## 玩家是否在建筑内（头顶 2.5~4 米内有天花板）。
func is_player_indoors() -> bool:
	return _player_indoors


## 最近 seconds 秒内队里有人报告过玩家位置。没有接触就围房会让开局直奔出生点。
func has_recent_contact(seconds := 12.0) -> bool:
	if not is_leader_alive():
		return false
	var now := _now()
	if shared_time > 0.0 and now - shared_time <= seconds:
		return true
	if suppress_time > 0.0 and now - suppress_time <= seconds:
		return true
	if grenade_flush_time > 0.0 and now - grenade_flush_time <= seconds:
		return true
	for e in enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if e.can_see_player:
			return true
		if e.last_seen_time > 0.0 and now - e.last_seen_time <= seconds:
			return true
	return false


## 估算的门外点（距玩家约 9 米）。用作两人突入/围房的入口参照。
func entry_point() -> Vector3:
	return _entry_point


## 1 = 主攻手，2 = 掩护手，0 = 不是突入组。
func entry_role(enemy) -> int:
	if is_instance_valid(_entry_lead) and enemy == _entry_lead:
		return 1
	if is_instance_valid(_entry_cover) and enemy == _entry_cover:
		return 2
	return 0


## 掩护手是否已经在门外 8~12 米就位（enemy 自己判定后回写）。
func entry_cover_ready() -> bool:
	return _entry_cover_ready and is_leader_alive()


func note_entry_cover_ready(value: bool) -> void:
	if not is_leader_alive():
		return
	_entry_cover_ready = value


## 主攻手是否已经越过门洞。掩护手据此延迟 1.5 秒跟进。
func entry_lead_inside() -> bool:
	return _entry_lead_inside and is_leader_alive()


func note_entry_lead_inside(value: bool) -> void:
	if not is_leader_alive():
		return
	_entry_lead_inside = value


## 门框位置：玩家到门框的射线距离，是"门外 8~12 米"这类判定的参照。
func entry_door_point() -> Vector3:
	if player == null:
		return _entry_point
	var p := player.global_position + _entry_dir * _entry_door_dist
	p.y = 0.1
	return p


## 主攻手在门外的侧翼占位：贴门但不进门，等掩护手架好枪。
## 附近有掩体就站到掩体后，没有就守在门外侧翼的空位。
func entry_lead_stage() -> Vector3:
	var stage := _entry_at(_entry_door_dist + 1.8, 1.0, 2.5)
	var cover := _nearest_cover_within(stage, 3.0)
	cover.y = 0.1
	return cover


## 掩护手锚点：门框外 9 米、横向错开 2.5 米，恰好落在"门外 8~12 米"。
func entry_cover_anchor() -> Vector3:
	return _entry_at(_entry_door_dist + 9.0, -1.0, 2.5)


## 突入后的房间占位：主攻/掩护各占门内一侧，不挤同一点。
func entry_room_slot(enemy) -> Vector3:
	var side := 1.0 if entry_role(enemy) == 1 else -1.0
	return _entry_room_point(side, 2.0)


## 门内 1 米的参照点，掩护手用它检查"能不能顺着门洞看进房间"。
func entry_inside_point() -> Vector3:
	if not _has_entry or player == null:
		return _entry_point
	var p := _entry_at(maxf(_entry_door_dist - 1.0, 0.5), 0.0, 0.0)
	p.y += 1.2
	return p


## 1 = 突入组，2 = 封锁组，0 = 不是围房成员。
func room_clear_role(enemy) -> int:
	if enemy in _clear_units:
		return 1
	if enemy in _block_units:
		return 2
	return 0


## 围房突入占位：两名突入者分占门内左右两侧。
func clear_slot(enemy) -> Vector3:
	var idx: int = maxi(_clear_units.find(enemy), 0)
	var side := -1.0 if idx % 2 == 0 else 1.0
	return _entry_room_point(side, 2.2)


## 封锁组守位：出口外 3 米附近的掩体，没有掩体就守在出口外侧。
func block_anchor(enemy) -> Vector3:
	if not is_instance_valid(enemy):
		return _entry_point
	var idx: int = maxi(_block_units.find(enemy), 0)
	if _block_points.is_empty():
		return entry_point()
	# 玩家会移动，锚点复用 0.5 秒，避免每帧给每个封锁手遍历一遍掩体表。
	if _now() - _block_anchor_time > 0.5 or _block_anchor_cache.size() != _block_units.size():
		_rebuild_block_anchors()
	if _block_anchor_cache.is_empty():
		return _block_points[idx % _block_points.size()]
	return _block_anchor_cache[idx % _block_anchor_cache.size()]


## 封锁组要面向的出口点，不是玩家位置——玩家从哪个口子跑出来都会撞上枪口。
func block_exit_point(enemy) -> Vector3:
	var idx: int = maxi(_block_units.find(enemy), 0)
	if _block_points.is_empty():
		return _entry_point
	return _block_points[idx % _block_points.size()]


## 诱饵站位：玩家侧前方 15 米，最近掩体外侧 1.2 米（故意露头）。
func bait_anchor() -> Vector3:
	return _bait_anchor


## 狙击手待命点：玩家 25~50 米外有视线的掩体。
func overwatch_anchor() -> Vector3:
	return _overwatch_anchor


## 掷弹兵投雷时指定的持续火力支援，窗口 3 秒。
func is_grenade_support(enemy) -> bool:
	if not is_leader_alive():
		return false
	if grenade_support == null or not is_instance_valid(grenade_support):
		return false
	if grenade_support.is_dead() or enemy != grenade_support:
		return false
	return _now() - grenade_support_time <= 3.0


# ---------- 室内/出入口缓存 ----------

func _tactical_scan(delta: float) -> void:
	_tactical_scan_timer -= delta
	if _tactical_scan_timer > 0.0:
		return
	_tactical_scan_timer = TACTICAL_SCAN_INTERVAL
	if player == null or not player.is_alive() or level == null:
		_player_indoors = false
		_has_entry = false
		_block_points.clear()
		return
	_player_indoors = _ray_finds_ceiling()
	if _player_indoors:
		_scan_entrances()
	else:
		_has_entry = false
		_block_points.clear()


## 从玩家胸口向上打射线。建筑天花板 3.3 米、出生房 3.2 米，
## 命中高度落在 2.5~4 米内说明头顶有顶，即室内。
func _ray_finds_ceiling() -> bool:
	var space := level.get_world_3d().direct_space_state
	var origin := player.global_position + Vector3(0, 0.3, 0)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + Vector3(0, 5.0, 0), 1)
	# 玩家自己的胶囊会挡住起点，必须排除。
	query.exclude = [player.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return false
	var hit_pos: Vector3 = hit["position"]
	return hit_pos.y - origin.y >= 2.5 and hit_pos.y - origin.y <= 4.0


## 任意点头顶是否有天花板（用来确认出入口扫描点确实在室外）。
func _point_has_ceiling(pos: Vector3) -> bool:
	if level == null:
		return false
	var space := level.get_world_3d().direct_space_state
	var origin := pos + Vector3(0, 0.3, 0)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + Vector3(0, 5.0, 0), 1)
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		return false
	var hit_pos: Vector3 = hit["position"]
	return hit_pos.y - origin.y >= 2.5 and hit_pos.y - origin.y <= 4.0


## 从玩家向四周打水平射线，能直通室外（9 米内无遮挡）的方向就是门洞。
func _scan_entrances() -> void:
	var space := level.get_world_3d().direct_space_state
	var origin := player.global_position + Vector3(0, 1.2, 0)
	var found: Array[Vector3] = []
	for i in ENTRY_SCAN_DIRS:
		var angle := TAU * float(i) / float(ENTRY_SCAN_DIRS)
		var cand := player.global_position \
			+ Vector3(cos(angle), 0.0, sin(angle)) * ENTRY_SCAN_RADIUS
		cand.y = player.global_position.y
		# 贴边建筑的外侧可能超出场地，稍微收进来，避免射线撞到外围墙。
		cand = _clamp_pos(cand)
		var query := PhysicsRayQueryParameters3D.create(origin, cand + Vector3(0, 1.2, 0), 1)
		query.exclude = [player.get_rid()]
		if not space.intersect_ray(query).is_empty():
			continue
		# 大建筑里 9 米可能还落在室内，必须确认终点头顶没有天花板才是真的门外。
		if _point_has_ceiling(cand):
			continue
		if not _is_new_direction(cand, found):
			continue
		found.append(cand)

	if found.is_empty():
		_entry_point = Vector3.ZERO
		_has_entry = false
		_block_points.clear()
		return

	# 入口取靠近小队重心的一侧：突入组从这边赶过来最近，容易在 15 米内就位。
	var center := _squad_center()
	found.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_to(center) < b.distance_to(center))
	_entry_point = found[0]
	_entry_point.y = 0.1
	_has_entry = true

	# 记录入口方向，并沿它由内向外采样：最后一个"头顶有天花板"的点就是门框。
	# 之后所有"门外/门内 X 米"的占位都从这个门框算，避免大/小建筑用同一个固定距离。
	_entry_dir = _entry_point - player.global_position
	_entry_dir.y = 0.0
	if _entry_dir.length() < 0.1:
		_entry_dir = Vector3(0, 0, 1)
	else:
		_entry_dir = _entry_dir.normalized()
	_entry_door_dist = 6.0
	var probe := 1.0
	while probe <= ENTRY_SCAN_RADIUS:
		var probe_pos := player.global_position + _entry_dir * probe
		if _point_has_ceiling(probe_pos):
			_entry_door_dist = probe
		probe += 1.0
	_entry_door_dist = clampf(_entry_door_dist, 3.0, 8.5)

	# 其余能直通室外的方向当作"别的出口"，交给封锁组。
	_block_points.clear()
	for i in range(1, found.size()):
		if _block_points.size() >= 2:
			break
		var p: Vector3 = found[i]
		if p.distance_to(_entry_point) < 3.0:
			continue
		p.y = 0.1
		_block_points.append(p)


## 相邻两根射线可能穿过同一个宽门洞，夹角小于 40 度只保留一根。
func _is_new_direction(cand: Vector3, found: Array[Vector3]) -> bool:
	var a := atan2(cand.z - player.global_position.z, cand.x - player.global_position.x)
	for f in found:
		var b := atan2(f.z - player.global_position.z, f.x - player.global_position.x)
		if absf(wrapf(a - b, -PI, PI)) < deg_to_rad(40.0):
			return false
	return true


func _squad_center() -> Vector3:
	var sum := Vector3.ZERO
	var n := 0
	for e in enemies:
		if not is_instance_valid(e) or e.is_dead() or e == commander:
			continue
		sum += e.global_position
		n += 1
	if n == 0:
		return player.global_position if player != null else Vector3.ZERO
	return sum / float(n)


## 以玩家为原点、沿入口方向 dist 米、再横向错开 lateral 米的点。
## 用玩家+方向做参照，建筑大小不同时也能落在正确的门内/门外位置。
func _entry_at(dist_from_player: float, side: float, lateral: float) -> Vector3:
	if player == null:
		return _entry_point
	var tangent := Vector3(-_entry_dir.z, 0.0, _entry_dir.x)
	var p := player.global_position + _entry_dir * dist_from_player \
		+ tangent * side * lateral
	p.y = 0.1
	return _clamp_pos(p)


## 门内占位：门框内侧 1.8 米，再横向错开到房间两侧。
func _entry_room_point(side: float, lateral: float) -> Vector3:
	if not _has_entry:
		return player.global_position if player != null else Vector3.ZERO
	return _entry_at(maxf(_entry_door_dist - 1.8, 0.8), side, lateral)


# ---------- 诱饵狙击的选点 ----------

## 挑一个玩家 25~50 米外、尽量有视线的掩体当狙击位。
func _pick_overwatch_cover(sniper) -> Vector3:
	if player == null:
		return Vector3.ZERO
	var best := Vector3.ZERO
	var best_score := -INF
	var found := false
	if level != null:
		for point in level.cover_points:
			var pos: Vector3 = point["pos"]
			var d := pos.distance_to(player.global_position)
			if d < 24.0 or d > 52.0:
				continue
			var score := 40.0 - absf(d - 34.0)
			# 狙击手必须看得见玩家，否则"玩家开枪才还击"永远触发不了。
			if _has_line_to_player(pos):
				score += 40.0
			if is_instance_valid(sniper):
				score += clampf(pos.distance_to(sniper.global_position) * 0.2, 0.0, 8.0)
			if score > best_score:
				best_score = score
				best = pos
				found = true
	if found:
		return best
	# 没有合适掩体时退到玩家反方向 32 米外的空地，至少保证距离。
	var away := Vector3(0, 0, 1)
	if is_instance_valid(sniper):
		away = sniper.global_position - player.global_position
		away.y = 0.0
	if away.length() < 0.1:
		away = Vector3(0, 0, 1)
	var fallback := player.global_position + away.normalized() * 32.0
	fallback.y = 0.1
	return _clamp_pos(fallback)


func _has_line_to_player(from: Vector3) -> bool:
	if player == null or level == null:
		return false
	var space := level.get_world_3d().direct_space_state
	var a := from + Vector3(0, 1.3, 0)
	var b := player.global_position + Vector3(0, 1.1, 0)
	var query := PhysicsRayQueryParameters3D.create(a, b, 1)
	query.exclude = [player.get_rid()]
	return space.intersect_ray(query).is_empty()


## 玩家是否"看得见"这个位置：不只要没遮挡，还要落在玩家面朝的视锥里。
## 用来确保诱饵战术开始时狙击手已经在玩家视野之外。
func _player_can_see_pos(pos: Vector3) -> bool:
	if player == null or level == null:
		return false
	var space := level.get_world_3d().direct_space_state
	var a := player.global_position + Vector3(0, 1.5, 0)
	var b := pos + Vector3(0, 1.2, 0)
	var query := PhysicsRayQueryParameters3D.create(a, b, 1)
	query.exclude = [player.get_rid()]
	if not space.intersect_ray(query).is_empty():
		return false
	var to := pos - player.global_position
	to.y = 0.0
	if to.length() < 0.1:
		return true
	var forward := -player.global_basis.z
	forward.y = 0.0
	if forward.length() < 0.01:
		return false
	return forward.normalized().dot(to.normalized()) > 0.2


## 诱饵站在玩家侧前方 15 米，再挪到最近掩体朝玩家的一侧，
## 让玩家"一转头就能看见有人端着枪站在箱子外面"。
func _pick_bait_spot(_bait) -> Vector3:
	if player == null:
		return Vector3.ZERO
	var forward := -player.global_basis.z
	forward.y = 0.0
	if forward.length() < 0.01:
		forward = Vector3(0, 0, -1)
	else:
		forward = forward.normalized()
	var right := Vector3(-forward.z, 0.0, forward.x)
	var side := 1.0 if (player.get_instance_id() + int(_now())) % 2 == 0 else -1.0
	var dir := (forward * 0.55 + right * side * 0.85).normalized()
	var spot := player.global_position + dir * 15.0
	spot.y = 0.1

	var near := Vector3.ZERO
	var best_dist := 5.0
	var found := false
	if level != null:
		for point in level.cover_points:
			var pos: Vector3 = point["pos"]
			var d := pos.distance_to(spot)
			if d < best_dist:
				best_dist = d
				near = pos
				found = true
	if found:
		var toward := player.global_position - near
		toward.y = 0.0
		if toward.length() > 0.1:
			spot = near + toward.normalized() * 1.2
			spot.y = 0.1
	return _clamp_pos(spot)


func _nearest_cover_within(origin: Vector3, radius: float) -> Vector3:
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


func _rebuild_block_anchors() -> void:
	_block_anchor_time = _now()
	_block_anchor_cache.clear()
	if player == null:
		return
	for i in _block_units.size():
		var exit_pt: Vector3 = _block_points[i % _block_points.size()]
		var outward := exit_pt - player.global_position
		outward.y = 0.0
		if outward.length() < 0.1:
			outward = Vector3(0, 0, 1)
		outward = outward.normalized()
		var anchor := exit_pt + outward * 3.0
		anchor = _nearest_cover_within(anchor, 4.0)
		anchor.y = 0.1
		_block_anchor_cache.append(_clamp_pos(anchor))


## 把点钳在场地内。旧版写死 ±36（80 米地图），换成大地图后必须跟着关卡半边长走，
## 否则远离中心的包抄锚点、封锁点和狙击位都会被拖回地图中央。
func _clamp_pos(p: Vector3) -> Vector3:
	var limit := 36.0
	if level != null:
		limit = maxf(level.arena_extent() - 3.0, 36.0)
	p.x = clampf(p.x, -limit, limit)
	p.z = clampf(p.z, -limit, limit)
	return p


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func get_order_for(enemy) -> int:
	return int(_orders.get(enemy, Order.NONE))


func on_enemy_died(enemy) -> void:
	# 增援计数放最前面：非指挥官阵亡会在下面提前 return，漏掉这里就永远不补人。
	_reinforce_kills += 1
	# 对局规则里勾了"禁用 AI 增援"就不再补人，打一个少一个。
	if _reinforce_kills >= REINFORCE_TRIGGER and not GameState.rule_no_ai_reinforce:
		_try_reinforce()
	# 任何队友倒下都记录位置，附近敌人会短暂应激（加速/转向）。
	death_pos = enemy.global_position
	death_time = Time.get_ticks_msec() / 1000.0

	# Boss 倒下：把它召来的支援一起清掉。不靠 commander 槽位判断，
	# 因为测试里可能往已经有指挥官的队伍里单独塞一个 Boss。
	if enemy.kind == "boss":
		clear_supports_of(enemy)
		boss_killed.emit()

	if enemy != commander or _leader_reported:
		return
	_leader_reported = true
	# 指挥官倒下：清空命令和共享情报，全队退回各自感知。
	# 协同战术的角色名单也必须一起作废，保证不会有人还在执行"围房"或"诱饵"。
	shared_time = -1000.0
	order_time = -1000.0
	_orders.clear()
	grenade_support = null
	reload_support = null
	_drop_entry()
	_reset_tactic_slots()
	leader_killed.emit()


## 补刷一批增援：位置必须在玩家视野之外（距离 45~90 米 + 视锥外 + 有遮挡）。
## 找不到合法点就先不刷，把击杀计数留着下一次再试——绝不把敌人刷在玩家眼前。
func _try_reinforce() -> void:
	# 单人死亡竞赛没有终点：增援不扣预算，否则打完初始那几个人地图就空了。
	var endless := not Net.online() and GameState.is_deathmatch()
	if (not endless and _reinforce_budget <= 0) or level == null or player == null:
		return
	var alive := alive_count()
	if alive >= REINFORCE_ALIVE_CAP:
		return
	var batch := REINFORCE_BATCH if endless else mini(REINFORCE_BATCH, _reinforce_budget)
	batch = mini(batch, REINFORCE_ALIVE_CAP - alive)
	if batch <= 0:
		return
	var spawned := 0
	for _i in batch:
		var pos := _hidden_spawn_point()
		if pos == Vector3.INF:
			break
		var kind := _reinforce_kind()
		if add_enemy(kind, pos) != null:
			if not endless:
				_reinforce_budget -= 1
			spawned += 1
	if spawned > 0:
		_reinforce_kills = 0


## 玩家看不见、能站人的落点；找不到返回 Vector3.INF。
func _hidden_spawn_point() -> Vector3:
	var bounds: Rect2 = level.play_bounds
	var space := level.get_world_3d().direct_space_state
	for _attempt in 30:
		var x := randf_range(bounds.position.x + 6.0, bounds.end.x - 6.0)
		var z := randf_range(bounds.position.y + 6.0, bounds.end.y - 6.0)
		var probe := Vector3(x, 0.1, z)
		var d := probe.distance_to(player.global_position)
		if d < REINFORCE_MIN_DIST or d > REINFORCE_MAX_DIST:
			continue
		# 视野判定：射线遮挡 + 玩家面朝视锥（和诱饵战术共用同一套）。
		if _player_can_see_pos(probe):
			continue
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(x, 60.0, z), Vector3(x, -2.0, z), 1)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		var point: Vector3 = hit.get("position", Vector3.ZERO)
		# 屋顶/楼板不刷：AI 上去要爬梯，容易卡在半坡。
		if point.y > 2.0:
			continue
		return point + Vector3(0.0, 0.05, 0.0)
	return Vector3.INF


func _reinforce_kind() -> String:
	var roster := Factions.composition(faction_id)
	if roster.is_empty():
		return "rifleman"
	var pick := String(roster[randi() % roster.size()])
	# 指挥官/Boss 全队只能有一个，补刷时降级成步枪兵。
	if pick == "commander" or pick == "boss":
		return "rifleman"
	return pick


## 换弹的人呼叫掩护：挑一名活着、不在换弹、15 米内的队友临时 SUPPRESS。
## 指挥官本人不读 _orders，所以排除；窗口 3.5 秒，由 _reapply_reload_support 保底。
func note_reload(unit) -> void:
	if not is_leader_alive() or not is_instance_valid(unit):
		return
	var best: EnemyAgent = null
	var best_d := 15.0
	for e in enemies:
		if not is_instance_valid(e) or e.is_dead() or e == unit:
			continue
		if e.reloading or e == commander:
			continue
		var d: float = unit.global_position.distance_to(e.global_position)
		if d <= best_d:
			best_d = d
			best = e
	if best == null:
		return
	reload_support = best
	reload_support_time = _now()
	_orders[best] = Order.SUPPRESS


## SUPPRESS 队员开火时调用，刷新小队压制窗口；带上射手与瞄准点时同时
## 记一条明细，供 suppression_covering 判断火力是否真的盖在目标身上。
## 旧无参调用保持兼容：只刷全局窗口，不记明细。
func note_suppression_fire(shooter = null, aim_pos := Vector3.ZERO) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	suppress_time = now
	if shooter == null or aim_pos == Vector3.ZERO:
		return
	_suppress_shots.append({
		"shooter_id": shooter.get_instance_id(),
		"pos": aim_pos,
		"time": now,
	})
	if _suppress_shots.size() > SUPPRESS_SHOT_CAP:
		_suppress_shots.pop_front()


## 队友开枪时广播枪声事件（限流 0.5 秒）。只记位置不记精确瞄准，
## 接收方按听觉半径与 jitter 自行判断，指挥链断开后事件自然过期。
func note_shot(shooter, pos: Vector3) -> void:
	var now := Time.get_ticks_msec() / 1000.0
	if now - shot_time < SHOT_EVENT_THROTTLE:
		return
	shot_pos = pos
	shot_time = now
	shot_shooter_id = shooter.get_instance_id() if shooter != null else -1


## 最近枪声事件；超过 seconds 秒返回空字典。
func get_recent_shot(seconds := 1.0) -> Dictionary:
	var now := Time.get_ticks_msec() / 1000.0
	if shot_time < 0.0 or now - shot_time > seconds:
		return {}
	return {"pos": shot_pos, "time": shot_time, "shooter_id": shot_shooter_id}


## 压制窗口是否仍然新鲜（默认 2.5 秒内有人开过火）。
func suppression_recent(seconds := 2.5) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	return now - suppress_time <= seconds


## 最近 seconds 秒内是否有存活队员的压制弹着点落在 target_pos 半径 radius 内。
## 跃进节流/战术换弹/跃进加速改用它：盲射旧位置的"压制"不再给推进手放行。
func suppression_covering(target_pos: Vector3, seconds := 2.5, radius := SUPPRESS_COVER_RADIUS) -> bool:
	if target_pos == Vector3.ZERO:
		return false
	var now := _now()
	for rec in _suppress_shots:
		if now - float(rec["time"]) > seconds:
			continue
		var shooter: Object = instance_from_id(int(rec["shooter_id"]))
		if shooter == null or not is_instance_valid(shooter):
			continue
		if not shooter.has_method("is_dead") or shooter.is_dead():
			continue
		if (rec["pos"] as Vector3).distance_to(target_pos) <= radius:
			return true
	return false


## 交叉火力是否成型：至少两名看得见玩家的压制手，且对玩家方位夹角 >= 60 度。
func crossfire_ready() -> bool:
	if not is_leader_alive():
		return false
	var bearings: Array = []
	for e in enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if get_order_for(e) == Order.SUPPRESS and e.can_see_player:
			bearings.append(_bearing_from_player(e.global_position))
	for i in range(bearings.size()):
		for j in range(i + 1, bearings.size()):
			if rad_to_deg(_angle_between(bearings[i], bearings[j])) >= CROSSFIRE_MIN_DEG:
				return true
	return false


## 有队员被压制时刷新时间戳；指挥官据此收缩包抄、先把火力架起来。
func note_suppression(_unit) -> void:
	_suppress_report_time = Time.get_ticks_msec() / 1000.0


## 队员被压住时呼叫反压制：挑离他最近的、没在脱离火线的队员，临时改派 SUPPRESS
## 并让他朝压制源位置盲射 3 秒。
## 以前被压制只有"全队收手"（squad_under_fire 只是不派包抄手），没人还击，
## 玩家的机枪可以把整队锁死在掩体后面。
func request_counter_fire(unit, threat_pos: Vector3) -> void:
	if unit == null or not is_instance_valid(unit) or threat_pos == Vector3.ZERO:
		return
	if _now() - _counter_fire_time < COUNTER_FIRE_COOLDOWN:
		return
	var best = null
	var best_dist := INF
	for e in enemies:
		if e == unit or not is_instance_valid(e) or e.is_dead():
			continue
		# 正在脱离火线的人腾不出枪口，跳过。
		if e.has_method("is_retreating_from_suppression") and e.is_retreating_from_suppression():
			continue
		var d: float = (e as Node3D).global_position.distance_to((unit as Node3D).global_position)
		if d < best_dist:
			best_dist = d
			best = e
	if best == null:
		return
	_counter_fire_time = _now()
	_orders[best] = Order.SUPPRESS
	if best.has_method("set_counter_fire"):
		best.set_counter_fire(threat_pos, COUNTER_FIRE_DURATION)


func squad_under_fire(seconds := 3.0) -> bool:
	var now := Time.get_ticks_msec() / 1000.0
	return now - _suppress_report_time <= seconds


## 被压制的队员退回掩体后要求重排战术：解除 4 秒下限并让指挥官尽快重评一次。
func request_replan(_unit) -> void:
	if not is_leader_alive():
		return
	_last_assign_time = -1000.0
	if commander != null:
		commander._commander_timer = minf(commander._commander_timer, 0.2)


## 是否还有别的 SUPPRESS 队员正看着玩家——有才需要等压制，没有就自行跃进。
func suppressors_engaging(exclude) -> bool:
	if not is_leader_alive():
		return false
	for e in enemies:
		if e == exclude or e.is_dead():
			continue
		if get_order_for(e) == Order.SUPPRESS and e.can_see_player:
			return true
	return false


## 把本轮所有 ADVANCE 队员按"离玩家由近到远"两两配对。
## 近的和近的一组，避免一对里一个贴着掩体、一个还在五十米外。
func _build_advance_pairs() -> void:
	_advance_pairs.clear()
	_pair_mover_state.clear()
	if player == null:
		return
	var adv: Array = []
	for e in enemies:
		if not is_instance_valid(e) or e.is_dead() or e.is_commander:
			continue
		if get_order_for(e) == Order.ADVANCE:
			adv.append(e)
	adv.sort_custom(func(a, b) -> bool:
		return (a as Node3D).global_position.distance_to(player.global_position) \
			< (b as Node3D).global_position.distance_to(player.global_position))
	var i := 0
	while i < adv.size():
		if i + 1 < adv.size():
			_advance_pairs.append([adv[i], adv[i + 1]])
		else:
			_advance_pairs.append([adv[i]])
		i += 2


## 成对跃进：一对两人交替移动，同一时刻只有一个人离开掩体，另一个留在原地架枪。
## 到位互斥：mover 真的站进下一个掩体后才换另一人冲；超时 6 秒强制换人，
## 避免 mover 卡在寻路上把整对锁死。不再按全局时钟盲轮。
func advance_pair_mover(enemy) -> bool:
	var pair_idx := -1
	var pair: Array = []
	for i in range(_advance_pairs.size()):
		if enemy in _advance_pairs[i]:
			pair_idx = i
			pair = _advance_pairs[i]
			break
	# 没被配对（例如本轮中途才加入战斗）：不节流，免得站着不动。
	if pair.is_empty():
		return true
	if pair.size() == 1:
		return pair[0] == enemy
	var now := Time.get_ticks_msec() / 1000.0
	var state: Dictionary = _pair_mover_state.get(pair_idx, {})
	var mover_id: int = int(state.get("mover_id", -1))
	var start: float = float(state.get("start", -1000.0))
	var my_id: int = enemy.get_instance_id()
	# 找当前 mover 实例；死了/失效就清记录让下面重新选人。
	var mover = null
	for e in pair:
		if is_instance_valid(e) and not e.is_dead() and e.get_instance_id() == mover_id:
			mover = e
			break
	if mover == null:
		# 无记录或 mover 已死：选离玩家更近的那个先冲（近的先到掩体架枪）。
		var a = pair[0]
		var b = pair[1]
		var pick = a
		if is_instance_valid(a) and is_instance_valid(b) and not a.is_dead() and not b.is_dead():
			if (b as Node3D).global_position.distance_to(player.global_position) \
					< (a as Node3D).global_position.distance_to(player.global_position):
				pick = b
		elif not is_instance_valid(a) or a.is_dead():
			pick = b
		_pair_mover_state[pair_idx] = {"mover_id": pick.get_instance_id(), "start": now}
		return pick == enemy
	# mover 还活着：超时强制换人。
	if now - start > ADVANCE_PAIR_TIMEOUT:
		var other = pair[0] if pair[1] == mover else pair[1]
		if is_instance_valid(other) and not other.is_dead():
			_pair_mover_state[pair_idx] = {"mover_id": other.get_instance_id(), "start": now}
			return other == enemy
		# 另一个也死了：mover 继续冲。
		return mover == enemy
	return mover == enemy


## mover 到位（站进掩体）时调用：立即换另一人冲，不用等超时。
func note_pair_arrived(enemy) -> void:
	if enemy == null or not is_instance_valid(enemy):
		return
	var my_id: int = enemy.get_instance_id()
	for i in range(_advance_pairs.size()):
		var pair: Array = _advance_pairs[i]
		if pair.size() < 2 or not (enemy in pair):
			continue
		var state: Dictionary = _pair_mover_state.get(i, {})
		if int(state.get("mover_id", -1)) != my_id:
			return
		var other = pair[0] if pair[1] == enemy else pair[1]
		if is_instance_valid(other) and not other.is_dead():
			_pair_mover_state[i] = {"mover_id": other.get_instance_id(), "start": _now()}
		return


## 从玩家指向某点的方位角（弧度），用于判断两名压制手是否分居两侧。
func _bearing_from_player(pos: Vector3) -> float:
	var d := pos - player.global_position
	return atan2(d.x, d.z)


## 两个方位角之间的最小夹角（弧度，0..PI）。
func _angle_between(a: float, b: float) -> float:
	var diff := absf(a - b)
	if diff > PI:
		diff = TAU - diff
	return diff


## 另一名 SUPPRESS 队员；没有则返回 null。掩体评分用它拉开夹击角度。
## 只认看得见玩家的压制手：盲射的队友不构成夹击；优先夹角 >= 60 度的那位，
## 没有合格角度时退回任意在射击的压制手，全盲则返回 null（不再给假夹击加分）。
func crossfire_partner(enemy) -> EnemyAgent:
	var fallback: EnemyAgent = null
	var my_bearing := _bearing_from_player((enemy as Node3D).global_position)
	for e in enemies:
		if e == enemy or not is_instance_valid(e) or e.is_dead():
			continue
		if get_order_for(e) != Order.SUPPRESS or not e.can_see_player:
			continue
		var sep := rad_to_deg(_angle_between(my_bearing, _bearing_from_player(e.global_position)))
		if sep >= CROSSFIRE_MIN_DEG:
			return e
		if fallback == null:
			fallback = e
	return fallback


## 包夹手分到哪一翼：按 FLANK 职责内部的序号交替，保证两名包夹手分居两侧。
func flank_side(enemy) -> float:
	var rank := 0
	for e in enemies:
		if e == enemy:
			return 1.0 if rank % 2 == 0 else -1.0
		if get_order_for(e) == Order.FLANK:
			rank += 1
	return 1.0


## 包夹锚点：玩家侧后方 8 米、横移 6 米，左右按队内序号交替形成两翼。
## 包夹方向（forward）第一次算出来就锁定 10 秒，期间只跟着玩家位置平移。
## 旧版每帧按玩家朝向重算：玩家一转身锚点就跳到另一侧，包夹手永远绕不到侧后。
func flank_anchor(enemy) -> Vector3:
	if player == null:
		return Vector3.ZERO
	var now := _now()
	var entry: Dictionary = _flank_dir_cache.get(enemy, {})
	if entry.is_empty() or now - float(entry.get("time", -1000.0)) > FLANK_DIR_LOCK:
		var dir := -player.global_basis.z
		dir.y = 0.0
		if dir.length() < 0.01:
			dir = Vector3(0, 0, -1)
		else:
			dir = dir.normalized()
		entry = {"forward": dir, "time": now}
		_flank_dir_cache[enemy] = entry
	var forward: Vector3 = entry.get("forward", Vector3(0, 0, -1))
	var side := flank_side(enemy)
	# forward 的右侧法线：(-z, 0, x)，即 player 的右手边。
	var side_vec := Vector3(-forward.z, 0.0, forward.x) * side
	var anchor := player.global_position - forward * 8.0 + side_vec * 6.0
	anchor.y = 0.1
	return _clamp_pos(anchor)


## 掷弹兵报出落点：ADVANCE 队员可在 3 秒内改冲落点附近掩体。
## thrower 可选；指挥官存活时顺手指定一名 SUPPRESS 队员做投雷掩护，
## 在投雷窗口里保持持续火力，玩家探头还击就会被压回去。
func note_grenade_throw(pos: Vector3, thrower = null) -> void:
	grenade_flush_pos = pos
	grenade_flush_time = _now()

	grenade_support = null
	grenade_support_time = -1000.0
	if not is_leader_alive():
		return
	var best: EnemyAgent = null
	for e in enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if e == thrower or e == commander:
			continue
		if get_order_for(e) != Order.SUPPRESS:
			continue
		# 正看着玩家的压制手优先，看不见的只能盲打，效果差一档。
		if e.can_see_player:
			best = e
			break
		if best == null:
			best = e
	if best != null:
		grenade_support = best
		grenade_support_time = _now()


## 最近 seconds 秒内的掷雷落点；没有则返回空字典。
func get_grenade_flush(seconds := 3.0) -> Dictionary:
	var now := Time.get_ticks_msec() / 1000.0
	if grenade_flush_time < 0.0 or now - grenade_flush_time > seconds:
		return {}
	return {"pos": grenade_flush_pos, "time": grenade_flush_time}


## 投雷窗口最多放两人同时压上，避免全队挤进同一个爆炸点。
func is_flush_mover(enemy) -> bool:
	var ev := get_grenade_flush(3.0)
	if ev.is_empty():
		return false
	var flush_pos: Vector3 = ev["pos"]
	var candidates: Array = []
	for e in enemies:
		if not is_instance_valid(e) or e.is_dead():
			continue
		if get_order_for(e) != Order.ADVANCE:
			continue
		# 只让真正够得着落点的两人参与，避免名额被远处队员占掉。
		if e.global_position.distance_to(flush_pos) > 18.0:
			continue
		candidates.append(e)
	candidates.sort_custom(func(a, b) -> bool:
		return a.global_position.distance_to(flush_pos) \
			< b.global_position.distance_to(flush_pos))
	for i in mini(2, candidates.size()):
		if candidates[i] == enemy:
			return true
	return false


## 最近 seconds 秒内的队友阵亡事件；没有则返回空字典。
func get_recent_death(seconds := 3.0) -> Dictionary:
	var now := Time.get_ticks_msec() / 1000.0
	if death_time < 0.0 or now - death_time > seconds:
		return {}
	return {"pos": death_pos, "time": death_time}


func alive_count() -> int:
	var n := 0
	for e in enemies:
		if not e.is_dead():
			n += 1
	return n


func total_count() -> int:
	return enemies.size()


func all_dead() -> bool:
	if enemies.is_empty():
		return false
	return alive_count() == 0


func _process(delta: float) -> void:
	if not _active or _cleared:
		return
	# 室内判定与出入口扫描在这里每 0.5 秒刷新一次，AI 只读缓存结果。
	_tactical_scan(delta)
	# 增援没刷完不算清剿完成，否则杀光开局第一批就提前结算。
	if all_dead() and _reinforce_budget <= 0:
		_cleared = true
		cleared.emit()
