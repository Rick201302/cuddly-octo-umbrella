extends Node

## 任务行动导演：生成目标、推进目标状态机、解锁并推进撤离、结算。
## 只通过信号向外广播；不持有、不引用 EncounterDirector（单向依赖）。
## 目标点采样用自己的 RandomNumberGenerator（按目标序号派生固定种子），
## 不碰全局随机流，否则会扰动敌人生成与 AI 的随机序列。

signal state_changed(state: int)
signal mission_started(plan: Dictionary)
signal objective_activated(index: int, objective: Dictionary)
signal objective_completed(index: int)
signal extraction_started(center: Vector3, radius: float)
signal mission_ended(success: bool)

enum State { IDLE, ACTIVE, EXTRACTION, DONE, FAILED }

const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")
const MissionPropScript := preload("res://scripts/game/mission_prop.gd")
const MissionQTEScript := preload("res://scripts/game/mission_qte.gd")
const HostageScript := preload("res://scripts/game/hostage_follower.gd")

## 按住 F 交互的判定半径（米）：站在标记物旁边才累加进度。
const INTERACT_RADIUS := 3.5
## hold 型目标的"清场半径"（米）：这个圈里还有活着的敌人就不能交互。
## 以前 hold 目标没有任何战斗前置，"跑过去按 F 五秒"就完成，任务退化成找东西。
const HOLD_CLEAR_RADIUS := 18.0
## clear_area 的判定半径（米）：圈内没有活着的敌人就算清空。
## 这是上限；实际半径按落点周围能站人的开阔度收缩（见 _fit_zone_radius）。
const CLEAR_RADIUS := 22.0
## 驻守型任务的区域半径（米）：站在这圈里才算在守。
const DEFEND_RADIUS := 14.0
## 圈型区域的下限：再小就变成一个点了，守起来没意义。
const CLEAR_RADIUS_MIN := 11.0
const DEFEND_RADIUS_MIN := 8.0
## 圈边离墙留的余量（米）：圈贴着墙时，墙根那一段玩家根本站不进去。
const ZONE_EDGE_MARGIN := 1.2
## 圈型目标的采样评分里，"开阔度"相对"距离玩家远近"的权重。
## 街道格子图里圈必须落在路口/广场上，否则画出来的圈会横穿两栋楼。
const ZONE_OPEN_WEIGHT := 12.0
## 物件落点（电台/机柜/装备箱）需要的净空半径（米）：防止物件插进墙里。
const PROP_CLEAR_RADIUS := 0.9
const PROP_CLEAR_HEIGHT := 2.2
## 敌人出生点需要的净空半径（米）：胶囊体在墙里会卡住、然后隔着墙对射。
const SPAWN_CLEAR_RADIUS := 0.55
const SPAWN_CLEAR_HEIGHT := 1.9
## 撤离时踩出圈外，已累计的驻留时间按这个速度每秒回退。
const EXTRACTION_DECAY := 6.0
## 目标点离玩家当前位置、离已有目标点的最小间距（米）。
const POINT_MIN_FROM_PLAYER := 45.0
## 采样次数；全部不合格时退回敌人出生点。
const POINT_SAMPLES := 48
## 撤离完成的时间奖励窗口：600 秒以内每 2 秒折算 1 信用点（上限 300）。
const TIME_BONUS_WINDOW := 600.0
const TIME_BONUS_RATE := 0.5
## 可选目标完成的奖金（当场入账）。跑一趟可选点的收益要抵得上绕路和风险。
const OPTIONAL_REWARD := 500

## 每日任务「任务行动」类的事件源：目标类型 → 每日任务模板 id。
## 每日任务总表用的是另一套命名（escort / retrieve / hold），这里做一次映射，
## 不另建事件通道——所有目标完成都从 _complete_objective 这一个出口广播。
const DAILY_KIND_MAP := {
	"clear_area": "clear_area",
	"intel": "intel",
	"destroy": "destroy",
	"destroy_radio": "sabotage",
	"sabotage": "sabotage",
	"sabotage_grid": "sabotage",
	"defend": "hold",
	"assassinate": "assassinate",
	"rescue": "escort",
	"recover": "retrieve",
	"recon": "recon",
	"defuse": "defuse",
}

## 破坏/侦察类目标需要的道具（只能局内从装备箱拿，局外带不进来）。
const NEEDS_ITEM := {
	"destroy": "c4_charge",
	"sabotage": "c4_charge",
	"sabotage_grid": "c4_charge",
	"destroy_radio": "c4_charge",
	"recon": "recon_cam",
}
## 需要小游戏的目标：破坏=接线，拆弹=剪线。没有 QTE 的一律按普通按住 F 处理。
const QTE_KIND := {
	"destroy": "wire",
	"sabotage": "wire",
	"sabotage_grid": "wire",
	"destroy_radio": "wire",
	"defuse": "cut",
}
## 拾取后必须亲自带回撤离区才算完成的目标（不能再"拿到就算完成"）。
const RETURN_TO_EXTRACTION := ["recover", "rescue"]
## 侦察距离窗口：必须站远用镜头看，不能贴着目标"看空气"。
const RECON_MIN_DISTANCE := 15.0
const RECON_MAX_DISTANCE := 45.0
## C4 安放到起爆的秒数，以及爆炸半径（米）；玩家必须跑出这个圈。
const CHARGE_FUSE := 8.0
const CHARGE_BLAST_RADIUS := 14.0
## 装备箱自动拾取半径（米）。
const CACHE_PICKUP_RADIUS := 2.4
## 护送压力：敌人 AI 的射线只对玩家结算伤害（enemy.gd 里命中后 `if collider == player`），
## 不会主动打人质。为了让"护送"不只是换个地点走路，这里按射界独立结算：
## 每隔一段时间扫一遍"活着、看得到人质、距离够近"的敌人，各自掷一次命中。
const ESCORT_THREAT_RANGE := 32.0
const ESCORT_THREAT_TICK := 1.1
const ESCORT_HIT_CHANCE := 0.14
const ESCORT_DAMAGE := 7.0
## 同一次结算里最多算几个人打中，避免一次掉一半血。
const ESCORT_MAX_HITS := 3

var level: LevelBuilder
var player: Player
var squad: Squad
var hud: Hud

var state: int = State.IDLE
## 当前计划的目标列表；每项在 start() 里补上 pos / progress / visited / hold_time。
var objectives: Array = []
var _plan: Dictionary = {}
## 战役强制目标：非空时忽略随机洗牌，按这张表 + 标题生成计划。
var _forced_kinds: Array[String] = []
## 其中算「可选」的类型：不打也能撤离（生涯情报目标用它，避免顺路白送）。
var _forced_optional_kinds: Array[String] = []
var _forced_title := ""
var _forced_extraction := true
## 终局专用：必做目标全部完成后不自动收尾/开撤离，交给 main.gd 弹三选一面板决定。
var manual_extraction := false
## 训练合同：没有目标，开局直接进撤离阶段（枪都不用开，走过去就算过关）。
var _forced_empty := false
var _markers: Array[Node3D] = []
var _rng := RandomNumberGenerator.new()

# 按住 F 的当前目标与进度；换目标或松手就清零。
var _hold_index := -1
var _hold_elapsed := 0.0
var _hold_start_serial := 0.0

# 撤离区状态。
var _extraction_pos := Vector3.ZERO
var _extraction_need := 0.0
var _extraction_elapsed := 0.0
## 撤离区是否已经在地图上生成（开局就生成，必做完成前只是"集结点"）。
var _extraction_placed := false
## 训练封场：撤离点由外部钉死在围栏里，不走按目标距离挑点的逻辑。
var _extraction_override := Vector3.ZERO
var _extraction_override_set := false

## QTE 小游戏层（接线 / 剪线）。
var _qte: Node
## 启动 QTE 的目标下标。
var _pending_objective := -1
## 已安放的炸药：{index, pos, fuse, grid}。
var _charges: Array = []
## 装备箱：{node, pos, item}。
var _caches: Array = []
## 正在护送的人质：{node, index}。
var _escort: Dictionary = {}
## 护送压力的结算计时（秒）。
var _escort_threat_tick := 0.0
## 已经"拿到手、等带回撤离区"的目标下标。
var _carrying: Array[int] = []


func _ready() -> void:
	set_process(false)
	_qte = MissionQTEScript.new()
	_qte.name = "MissionQTE"
	add_child(_qte)
	_qte.finished.connect(_on_qte_finished)


## 换关卡/小队后重绑；旧任务还在跑时先中止。
func setup(level_ref: LevelBuilder, player_ref: Player, squad_ref: Squad, hud_ref: Hud) -> void:
	if level != level_ref or squad != squad_ref:
		reset()
	level = level_ref
	player = player_ref
	squad = squad_ref
	hud = hud_ref


## 战役用：固定目标顺序、HUD 标题、是否需要撤离。必须在 start() 之前调用。
## optional_kinds 里的目标类型算「可选」：不打也能撤离，但完成时照常发奖励、算进度。
## 生涯合同的情报目标就走这里——情报必须是自己绕过去拿的，不能顺路自动到手。
func set_forced_plan(kinds: Array[String], title: String, extraction: bool,
		optional_kinds: Array[String] = []) -> void:
	_forced_kinds = kinds.duplicate()
	_forced_optional_kinds = optional_kinds.duplicate()
	_forced_empty = false
	_forced_title = title
	_forced_extraction = extraction


## 训练封场用：把撤离点钉在指定位置，围栏里的专用撤离区。
func set_extraction_override(pos: Vector3) -> void:
	_extraction_override = pos
	_extraction_override_set = true


## 训练合同用：不摆任何目标、不要求击杀，开局直接去撤离区。
func set_extraction_only(title: String) -> void:
	_forced_kinds = []
	_forced_optional_kinds = []
	_forced_empty = true
	_forced_title = title
	_forced_extraction = true


## 启动任务。必须自己检查 GameState.mission_op，避免误调用改变默认清剿模式。
func start() -> bool:
	if not GameState.mission_op and not GameState.career_training_safe():
		return false
	if state != State.IDLE:
		return false
	if level == null or player == null or squad == null:
		return false
	if not is_instance_valid(level) or not is_instance_valid(player) or not is_instance_valid(squad):
		return false
	_plan = _build_plan()
	objectives = _plan.get("objectives", [])
	_extraction_need = float(_plan.get("extraction_hold", MissionDefsScript.EXTRACTION_HOLD_MIN))
	_extraction_elapsed = 0.0
	_hold_index = -1
	_hold_elapsed = 0.0
	_place_objectives()
	_set_state(State.ACTIVE)
	set_process(true)
	print("MISSION: 计划 %d 必做 + %d 可选" % [
		int(_plan.get("required_count", 0)), int(_plan.get("optional_count", 0))])
	if GameState.mission_debug:
		for i in objectives.size():
			var dbg: Dictionary = objectives[i]
			print("MISSION:   #%d %s @ %s" % [
				i + 1, MissionDefsScript.label(String(dbg.get("kind", ""))),
				str(dbg.get("pos", Vector3.ZERO))])
	mission_started.emit(_plan)
	_refresh_hud()
	# 空目标（训练）没有可供 _complete_objective 触发的时机，开局直接转撤离。
	if objectives.is_empty() and _forced_extraction:
		_begin_extraction()
	if hud != null and is_instance_valid(hud):
		if _forced_title != "":
			if _forced_empty:
				hud.show_banner("%s — 前往撤离区" % _forced_title, 3.5)
			elif _forced_extraction:
				hud.show_banner("%s — 完成目标后撤离" % _forced_title, 3.5)
			else:
				hud.show_banner("%s — 完成目标" % _forced_title, 3.5)
		else:
			hud.show_banner("任务行动开始 — 完成必做目标后撤离", 3.5)
	return true


## 中止并清空；世界重建（换图/换派系）时由 setup() 触发。
func reset() -> void:
	var was_active := is_active()
	_release_player()
	_clear_markers()
	# 任务道具跟着本局走：中止/换图时清干净，不留 C4 和情报箱。
	_charges.clear()
	_caches.clear()
	_escort.clear()
	_carrying.clear()
	_pending_objective = -1
	_extraction_placed = false
	_extraction_override_set = false
	if _qte != null and is_instance_valid(_qte):
		_qte.stop()
	objectives = []
	_plan = {}
	_hold_index = -1
	_hold_elapsed = 0.0
	_extraction_elapsed = 0.0
	set_process(false)
	_set_state(State.IDLE)
	if hud != null and is_instance_valid(hud):
		hud.set_mission_panel("", [])
		hud.set_mission_hint("")
		hud.set_mission_timer(-1.0)
	if was_active:
		mission_ended.emit(false)


func is_active() -> bool:
	return state == State.ACTIVE or state == State.EXTRACTION


## 撤离成功时的时间奖励：越快完成给得越多，上限 300 信用点。
func time_bonus() -> float:
	var elapsed := GameState.mission_elapsed()
	return clampf((TIME_BONUS_WINDOW - elapsed) * TIME_BONUS_RATE, 0.0, TIME_BONUS_WINDOW * TIME_BONUS_RATE)


func _process(delta: float) -> void:
	if not is_active():
		return
	# 昼夜过渡黑屏期间冻结，与 main._freeze_actors 的范围保持一致。
	if GameState.world_frozen:
		return
	# 终端打开时玩家被冻结，但 F 是每帧轮询的，不挡会让 hold 型目标白涨进度。
	if GameState.terminal_open:
		return
	if player == null or not is_instance_valid(player) or not player.is_alive():
		_release_player()
		return
	if state == State.ACTIVE:
		_update_auto_objectives()
		_update_timer_objectives(delta)
		_update_hold_objective(delta)
		_update_charges(delta)
		_update_caches()
		_update_carry_returns()
		_update_escort_threat(delta)
	elif state == State.EXTRACTION:
		_update_extraction(delta)
		_update_charges(delta)
		_update_carry_returns()
		_update_escort_threat(delta)


## 把计划里的每个目标落到具体地面点，并生成标记物。
## 目标点按序号派生固定种子采样，同一张图上目标落点可复现。
##
## 撤离区在这里就先生成（必做完成前只是"集结点"）：取回/护送类目标要求把东西带回去，
## 如果撤离区要等必做全完成才出现，这两类目标会互相锁死。
func _place_objectives() -> void:
	_clear_markers()
	_charges.clear()
	_caches.clear()
	_escort.clear()
	_escort_threat_tick = 0.0
	_carrying.clear()
	_pending_objective = -1
	var used: Array[Vector3] = []
	if _forced_extraction:
		_place_extraction(used)
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		var kind := String(obj.get("kind", ""))
		var pos := _pick_point(used, MissionDefsScript.OBJECTIVE_MIN_SEPARATION,
			POINT_MIN_FROM_PLAYER, i, kind)
		obj["pos"] = pos
		obj["progress"] = 0.0
		obj["visited"] = false
		obj["hold_time"] = _hold_time_for(obj)
		used.append(pos)
		# 圈型目标：先按地形算一个"玩家真能站进去"的半径，再照着这个半径画圈。
		# 判定和圈必须用同一个数，否则会出现"看着在圈外、判定算圈内"。
		if kind == "clear_area" or kind == "defend":
			var max_radius := CLEAR_RADIUS if kind == "clear_area" else DEFEND_RADIUS
			var min_radius := CLEAR_RADIUS_MIN if kind == "clear_area" else DEFEND_RADIUS_MIN
			var radius := _fit_zone_radius(pos, max_radius, min_radius)
			obj["radius"] = radius
			_markers.append(_make_zone_ring(pos, radius, kind))
		# 目标就是场景里的一个真实物件（电台/机柜/油罐/弹药箱…），不再放悬浮黄圈。
		var prop_kind := String(obj.get("prop", ""))
		if prop_kind != "":
			var prop = MissionPropScript.new()
			prop.setup(prop_kind, String(obj.get("label", "目标")), kind)
			level.add_child(prop)
			prop.global_position = pos
			obj["node"] = prop
			_markers.append(prop)
		# 需要道具的目标：旁边放一个装备箱，玩家得先走过去拿。
		var need := String(NEEDS_ITEM.get(kind, ""))
		if need != "":
			_spawn_cache(pos, need)
		objective_activated.emit(i, obj)


## 撤离区提前落地：开局就有一个"集结点"标记，必做完成后才开始倒数。
func _place_extraction(used: Array[Vector3]) -> void:
	if _extraction_placed:
		return
	if _extraction_override_set:
		_extraction_pos = _extraction_override
	else:
		_extraction_pos = _pick_point(used, 0.0, POINT_MIN_FROM_PLAYER, objectives.size() + 1)
	used.append(_extraction_pos)
	_markers.append(_make_marker(_extraction_pos, "撤离区", true))
	_extraction_placed = true


## 装备箱：放在目标点旁边 4~7 米的地面上，走过去自动拾取（不用按 F）。
## 落点必须是空着的：以前只贴地不查净空，装备箱经常半截插在楼里、点在墙上拿不到。
func _spawn_cache(target_pos: Vector3, item: String) -> void:
	var pos := _find_clear_ground_near(target_pos, 4.0, 7.0, PROP_CLEAR_RADIUS)
	if pos == Vector3.ZERO:
		# 周围全被占了：退到目标点旁边 1.5 米，至少玩家不用跑第二趟。
		pos = _find_clear_ground_near(target_pos, 1.2, 2.0, PROP_CLEAR_RADIUS)
	if pos == Vector3.ZERO:
		return
	var cache = MissionPropScript.new()
	cache.setup("cache", "%s（走过去自动拿）" % String(Items.mission_item(item).get("name", item)))
	level.add_child(cache)
	cache.global_position = pos
	_markers.append(cache)
	_caches.append({"node": cache, "pos": pos, "item": item})


## 在 center 周围 [min_d, max_d] 的环上找一个净空地面点；找不到返回 Vector3.ZERO。
func _find_clear_ground_near(center: Vector3, min_d: float, max_d: float,
		clear_radius: float) -> Vector3:
	var rng := RandomNumberGenerator.new()
	rng.seed = int(center.x * 73.0 + center.z * 31.0) + int(min_d * 97.0)
	for _attempt in 24:
		var angle := rng.randf() * TAU
		var dist := rng.randf_range(min_d, max_d)
		var probe := center + Vector3(cos(angle), 0.0, sin(angle)) * dist
		var ground := _ground_at(probe.x, probe.z)
		if ground.is_empty():
			continue
		var point: Vector3 = ground.get("pos", Vector3.ZERO)
		if (point as Vector3).distance_to(center) > max_d + 1.0:
			continue
		if not _stand_clear(point, clear_radius, PROP_CLEAR_HEIGHT):
			continue
		return point + Vector3(0, 0.05, 0)
	return Vector3.ZERO


## 从上往下找地面；屋顶/楼板（y > 2）不算目标点。
func _ground_at(x: float, z: float) -> Dictionary:
	if level == null or not is_instance_valid(level):
		return {}
	var space := level.get_world_3d().direct_space_state
	if space == null:
		return {}
	var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(
		Vector3(x, 60.0, z), Vector3(x, -2.0, z), 1))
	if hit.is_empty():
		return {}
	var point: Vector3 = hit.get("position", Vector3.ZERO)
	if point.y > 2.0:
		return {}
	return {"pos": point, "normal": Vector3(hit.get("normal", Vector3.UP))}


## 净空检测：以 pos 为底、radius 为半径、height 为高的圆柱体里不能撞到东西。
## 只测八个方向 + 头顶：物件和人都不是球，八方向够用，而且一次落点几十次调用也不卡。
func _stand_clear(pos: Vector3, radius: float, height: float) -> bool:
	if level == null or not is_instance_valid(level):
		return false
	var space := level.get_world_3d().direct_space_state
	if space == null:
		return false
	var base := pos + Vector3(0, 0.12, 0)
	var head := PhysicsRayQueryParameters3D.create(
		base + Vector3(0, 0.1, 0), base + Vector3(0, height, 0), 1)
	if not space.intersect_ray(head).is_empty():
		return false
	for i in 8:
		var angle := TAU * float(i) / 8.0
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var query := PhysicsRayQueryParameters3D.create(base, base + dir * radius, 1)
		if not space.intersect_ray(query).is_empty():
			return false
	return true


## 圆心往十二个方向量到最近的墙，取最小值（米）。
func _open_distance(pos: Vector3, max_distance: float) -> float:
	if level == null or not is_instance_valid(level):
		return max_distance
	var space := level.get_world_3d().direct_space_state
	if space == null:
		return max_distance
	var from := pos + Vector3(0, 1.0, 0)
	var best := max_distance
	for i in 12:
		var angle := TAU * float(i) / 12.0
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		var hit := space.intersect_ray(
			PhysicsRayQueryParameters3D.create(from, from + dir * max_distance, 1))
		if not hit.is_empty():
			var at: Vector3 = hit.get("position", from)
			best = minf(best, Vector2(at.x - pos.x, at.z - pos.z).length())
	return best


## 圈的半径：按圆心周围的开阔度收缩，再留一圈余量。
## 开阔街区拿到上限，巷子里自动缩成小据点——同一个任务类型在两种图上都站得下。
func _fit_zone_radius(pos: Vector3, max_radius: float, min_radius: float) -> float:
	var open := _open_distance(pos, max_radius + ZONE_EDGE_MARGIN)
	return clampf(open - ZONE_EDGE_MARGIN, min_radius, max_radius)


## 目标实际的圈半径：没算过（老存档/手搓目标）就退回类型默认值。
func _zone_radius(obj: Dictionary, fallback: float) -> float:
	var raw: Variant = obj.get("radius", 0.0)
	if raw is float or raw is int:
		var value := float(raw)
		if value > 0.5:
			return value
	return fallback


## 驻留时长取表里范围的中值：固定值，不动随机数，便于冒烟断言。
## 任务类型 → 场景物件外观。assassinate 没有固定点位（跟着指挥官跑），返回空串；
## clear_area 的"目标"就是地上的圈，也不能放箱子——以前落到默认值，清剿点凭空长出个物资箱。
func _prop_kind_for(kind: String) -> String:
	match kind:
		"defend":
			return "outpost"
		"clear_area", "assassinate":
			return ""
		"destroy", "sabotage", "recover", "defuse", "recon", "intel":
			return kind
		"sabotage_grid":
			return "grid"
		"destroy_radio":
			return "radio"
		"rescue":
			return "hostage"
		_:
			return ""


func _hold_time_for(obj: Dictionary) -> float:
	var type_info: Dictionary = MissionDefsScript.OBJECTIVE_TYPES.get(String(obj.get("kind", "")), {})
	var lo := float(type_info.get("hold_min", 0.0))
	var hi := float(type_info.get("hold_max", lo))
	# timer 型（驻守）取下限：守 60 秒已经够长，别按中值 75 秒拖
	if String(type_info.get("mode", "")) == "timer":
		return maxf(5.0, lo)
	return maxf(0.5, (lo + hi) * 0.5)


# ---- 目标推进 ----

## auto 型（清剿区域）：玩家进过圈，且圈内没有活着的敌人。
func _update_auto_objectives() -> void:
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		if String(obj.get("status", "pending")) != "pending":
			continue
		if String(obj.get("mode", "auto")) != "auto":
			continue
		# 斩首：目标点位跟着指挥官跑，指挥官死了就完成（没有指挥官的派系直接算完成）
		if String(obj.get("kind", "")) == "assassinate":
			var commander: Variant = squad.get("commander") if squad != null else null
			if commander != null and is_instance_valid(commander):
				if bool(commander.call("is_dead")):
					_complete_objective(i)
					continue
				obj["pos"] = (commander as Node3D).global_position
			else:
				_complete_objective(i)
			continue
		var pos: Vector3 = obj.get("pos", Vector3.ZERO)
		var radius := _zone_radius(obj, CLEAR_RADIUS)
		if player.global_position.distance_to(pos) <= radius:
			obj["visited"] = true
		if not bool(obj.get("visited", false)):
			continue
		if _enemies_within(pos, radius) == 0:
			_complete_objective(i)


## timer 型（驻守据点）：待在圈里累计时间，全程不需要按 F。
## 进度不清零，但离开就停；圈半径用目标自己的（按地形算过）。
func _update_timer_objectives(delta: float) -> void:
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		if String(obj.get("status", "pending")) != "pending":
			continue
		if String(obj.get("mode", "")) != "timer":
			continue
		var pos: Vector3 = obj.get("pos", Vector3.ZERO)
		var radius := _zone_radius(obj, DEFEND_RADIUS)
		var need := maxf(5.0, float(obj.get("hold_time", 60.0)))
		var elapsed := float(obj.get("elapsed", 0.0))
		var inside := player.global_position.distance_to(pos) <= radius
		if inside:
			elapsed += delta
			obj["elapsed"] = elapsed
		if elapsed > 0.0:
			var pct := clampi(int(round(100.0 * elapsed / need)), 0, 100)
			if hud != null and is_instance_valid(hud):
				hud.set_mission_hint("守住据点 — %d%%（剩 %.0f 秒%s）" % [
					pct, maxf(0.0, need - elapsed), "" if inside else "，回去继续"])
		if elapsed >= need:
			_complete_objective(i)
			return


## hold 型：站在点位按住 F。现在的差别是——
##  - 破坏类必须先拿到 C4，按 F 之后进"接线"小游戏，接完还要跑出爆炸半径；
##  - 拆弹类进"剪线"小游戏，剪错当场炸；
##  - 侦察类必须站到 15~45 米外、镜头对着目标、不能隔墙；
##  - 取回/护送类只是"拿到手"，得亲自送回撤离区才算完成。
func _update_hold_objective(delta: float) -> void:
	var index := _nearest_hold_index()
	if index < 0:
		if _hold_index >= 0:
			_hold_index = -1
			_hold_elapsed = 0.0
			_release_player()
		# 被守军挡住的提示优先于清空：否则玩家贴近目标按 F 没反应，会以为是 bug。
		if not _show_hold_blocked_hint():
			_hint("")
		return
	var obj: Dictionary = objectives[index]
	var kind := String(obj.get("kind", ""))
	if index != _hold_index:
		_hold_index = index
		_hold_elapsed = 0.0
		_hold_start_serial = float(player.damage_serial)

	# 1) 道具前置：破坏要 C4、侦察要相机，都得先去装备箱拿。
	var need := String(NEEDS_ITEM.get(kind, ""))
	if need != "" and GameState.mission_item_count(need) <= 0:
		player.mission_interacting = false
		_hint("需要 %s" % String(Items.mission_item(need).get("name", need)))
		return

	# 2) 侦察：必须在 15~45 米外、面向目标、且中间没有遮挡。
	if kind == "recon":
		var target_pos: Vector3 = obj.get("pos", Vector3.ZERO)
		var d := player.global_position.distance_to(target_pos)
		if d < RECON_MIN_DISTANCE or d > RECON_MAX_DISTANCE:
			player.mission_interacting = false
			_hint("距离不对 — 15~45 米")
			return
		if not _has_sight(target_pos + Vector3(0, 1.0, 0)):
			player.mission_interacting = false
			_hint("目标被遮挡")
			return

	# 3) QTE 型：按一下 F 进小游戏，不再靠"按住等进度条"。
	var qte_kind := String(QTE_KIND.get(kind, ""))
	if qte_kind != "":
		player.mission_interacting = false
		if not _qte.is_running() and Input.is_action_just_pressed("interact"):
			_pending_objective = index
			_hold_elapsed = 0.0
			_hold_index = -1
			_hint("%s — %s" % [String(obj.get("label", "目标")),
				"接线中" if qte_kind == "wire" else "剪线中"])
			if qte_kind == "wire":
				_qte.start_wire()
			else:
				_qte.start_cut()
		elif not _qte.is_running():
			_hint("%s — 按 F %s" % [String(obj.get("label", "目标")),
				"接线安放 C4" if qte_kind == "wire" else "开始拆弹"])
		return

	# 4) 普通 hold（情报/取回/营救）：按住 F 累加，中弹打断。
	var need_time := maxf(0.5, float(obj.get("hold_time", 1.0)))
	var holding := Input.is_action_pressed("interact") and not player.healing
	if holding:
		# 中弹即打断：护甲挡下的命中不扣血，所以按血量有没有掉判断。
		if float(player.damage_serial) > _hold_start_serial + 0.5:
			_hold_elapsed = 0.0
			_hold_start_serial = float(player.damage_serial)
			player.mission_interacting = false
			_hint("%s被打断 — 重新按住 F" % String(obj.get("label", "交互")))
			return
		_hold_elapsed += delta
	player.mission_interacting = holding
	var pct := clampi(int(round(100.0 * _hold_elapsed / need_time)), 0, 100)
	_hint("%s — %d%%" % [String(obj.get("brief", "按住 F 交互")), pct])
	if _hold_elapsed >= need_time:
		player.mission_interacting = false
		_hold_elapsed = 0.0
		_hold_index = -1
		_hint("")
		_complete_objective(index)


## QTE 结束：接线成功 → 安放炸药等起爆；剪线成功 → 拆掉；失败 → 各自惩罚。
func _on_qte_finished(success: bool) -> void:
	var index := _pending_objective
	_pending_objective = -1
	if index < 0 or index >= objectives.size():
		return
	var obj: Dictionary = objectives[index]
	var kind := String(obj.get("kind", ""))
	if String(QTE_KIND.get(kind, "")) == "cut":
		if success:
			_hint("引线已剪断")
			_complete_objective(index)
		else:
			# 剪错线：当场炸，玩家吃伤害；目标还在，可以再来一次（引信重置）。
			_hint("剪错线 — 引爆！")
			_explode_at(obj.get("pos", Vector3.ZERO), 0.6)
		return
	# 接线失败：不炸，只是要重新接（C4 没通电）。
	if not success:
		_hint("接线失败 — 重新按 F")
		return
	var need := String(NEEDS_ITEM.get(kind, "c4_charge"))
	GameState.remove_mission_item(need, 1)
	_charges.append({
		"index": index,
		"pos": obj.get("pos", Vector3.ZERO),
		"fuse": CHARGE_FUSE,
		"grid": kind == "sabotage_grid",
	})
	_hint("C4 已安放 — %.0f 秒后起爆，快跑！" % CHARGE_FUSE)


## 炸药倒计时：到点就炸，没跑出半径的玩家（和敌人）一起吃伤害。
func _update_charges(delta: float) -> void:
	if _charges.is_empty():
		return
	var still: Array = []
	for raw in _charges:
		var c: Dictionary = raw
		c["fuse"] = float(c.get("fuse", 0.0)) - delta
		if float(c["fuse"]) > 0.0:
			still.append(c)
			continue
		var pos: Vector3 = c.get("pos", Vector3.ZERO)
		_explode_at(pos, 1.0)
		if bool(c.get("grid", false)):
			# 配电站被打掉：附近路灯全灭，夜里整片街区变黑——这是能看见的战果。
			_blackout(pos, 80.0)
		_complete_objective(int(c.get("index", -1)))
	_charges = still


## 装备箱自动拾取：走到 2.4 米内就进背包（占格、吃负重）。
func _update_caches() -> void:
	if _caches.is_empty():
		return
	var still: Array = []
	for raw in _caches:
		var c: Dictionary = raw
		var pos: Vector3 = c.get("pos", Vector3.ZERO)
		if player.global_position.distance_to(pos) <= CACHE_PICKUP_RADIUS:
			var item := String(c.get("item", ""))
			GameState.add_mission_item(item, 1)
			var node: Variant = c.get("node", null)
			if node != null and is_instance_valid(node):
				(node as Node3D).queue_free()
			_hint("拿到 %s" % String(Items.mission_item(item).get("name", item)))
			continue
		still.append(c)
	_caches = still


## 取回/护送类：东西带在身上，必须玩家本人（或人质本人）进撤离区才算完成。
func _update_carry_returns() -> void:
	if _carrying.is_empty():
		return
	var radius := MissionDefsScript.EXTRACTION_RADIUS
	var left: Array[int] = []
	for raw in _carrying:
		var index := int(raw)
		if index < 0 or index >= objectives.size():
			continue
		var obj: Dictionary = objectives[index]
		if String(obj.get("status", "pending")) != "pending":
			continue
		var kind := String(obj.get("kind", ""))
		if kind == "rescue":
			var hostage: Variant = _escort.get("node", null)
			if hostage == null or not is_instance_valid(hostage):
				left.append(index)
				continue
			if (hostage as Node3D).global_position.distance_to(_extraction_pos) <= radius:
				_complete_objective(index)
				_escort.clear()
			else:
				left.append(index)
			continue
		if player.global_position.distance_to(_extraction_pos) <= radius:
			GameState.remove_mission_item("intel_case", 1)
			_complete_objective(index)
		else:
			left.append(index)
	_carrying = left


## 统一的任务提示出口。
func _hint(text: String) -> void:
	if hud != null and is_instance_valid(hud):
		hud.set_mission_hint(text)


## 玩家眼睛到目标点有没有被挡住：侦察是"看得见"，隔着墙不算。
func _has_sight(target: Vector3) -> bool:
	if player == null or level == null or not is_instance_valid(level):
		return false
	var from: Vector3 = player.global_position + Vector3(0, 1.55, 0)
	var space := level.get_world_3d().direct_space_state
	if space == null:
		return false
	var query := PhysicsRayQueryParameters3D.create(from, target, 1)
	query.exclude = [player.get_rid()]
	return space.intersect_ray(query).is_empty()


## 爆炸：半径内按距离衰减，玩家和敌人一起吃伤害；再放一团火花。
## scale 区分真 C4（1.0）和剪错线的小爆（0.6）。
func _explode_at(pos: Vector3, scale: float) -> void:
	var radius := CHARGE_BLAST_RADIUS * scale
	if player != null and is_instance_valid(player) and player.is_alive():
		var d := player.global_position.distance_to(pos)
		if d < radius:
			player.take_damage(140.0 * scale * (1.0 - d / radius), true)
	# 人质也在爆炸范围里：在油罐/配电站边上爆 C4 会把他一起带走。
	var escort := _escort_node()
	if escort != null and escort.has_method("take_damage"):
		var hd := escort.global_position.distance_to(pos)
		if hd < radius:
			escort.call("take_damage", 180.0 * scale * (1.0 - hd / radius))
	if squad != null and is_instance_valid(squad):
		for enemy in squad.enemies:
			if enemy == null or not is_instance_valid(enemy) or bool(enemy.call("is_dead")):
				continue
			var ed: float = (enemy as Node3D).global_position.distance_to(pos)
			if ed < radius:
				enemy.call("take_damage", 220.0 * scale * (1.0 - ed / radius))
	Sfx.play_at("explosion", pos, 0.0, randf_range(0.9, 1.05))
	if level == null or not is_instance_valid(level):
		return
	var fx := CPUParticles3D.new()
	fx.amount = 36
	fx.lifetime = 1.4
	fx.one_shot = true
	fx.explosiveness = 1.0
	fx.direction = Vector3(0, 1, 0)
	fx.spread = 180.0
	fx.initial_velocity_min = 6.0
	fx.initial_velocity_max = 16.0
	fx.gravity = Vector3(0, -6, 0)
	fx.scale_amount_min = 0.3
	fx.scale_amount_max = 0.8
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.35, 0.35, 0.35)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(1.0, 0.55, 0.18)
	mesh.material = mat
	fx.mesh = mesh
	level.add_child(fx)
	fx.global_position = pos + Vector3(0, 0.6, 0)
	fx.emitting = true


## 打掉配电站：附近路灯一起灭，夜里整片街区变黑——这是能看见的战果。
## 直接从 building_lights 组里摘掉：LightControl 的灯列表每 5 秒重建一次，
## 只改 energy 会被它按 GameState.lights_enabled 覆盖回来。
func _blackout(center: Vector3, radius: float) -> void:
	for node in get_tree().get_nodes_in_group("building_lights"):
		var light := node as Light3D
		if light == null or not is_instance_valid(light):
			continue
		if light.global_position.distance_to(center) > radius:
			continue
		light.light_energy = 0.0
		light.visible = false
		light.remove_from_group("building_lights")


## hold 目标的清场判定：交互半径是贴着物件，但守军可能还在 15 米外压枪，
## 所以用 HOLD_CLEAR_RADIUS 统一判断"这片区域还没打下来"。
func _hold_blocked_by_enemies(obj: Dictionary) -> bool:
	return _enemies_within(obj.get("pos", Vector3.ZERO), HOLD_CLEAR_RADIUS) > 0


## 玩家站在被守军挡住的目标旁边时给出原因；返回是否显示了提示。
func _show_hold_blocked_hint() -> bool:
	if hud == null or not is_instance_valid(hud) or player == null:
		return false
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		if String(obj.get("status", "pending")) != "pending":
			continue
		# 只有 hold 型才需要走到物件旁边按 F；auto（清剿/斩首）和 timer（防守阵地）
		# 都不该弹"按 F"提示——防守以前两条流程同时在跑，玩家按 F 反而什么都不发生。
		if String(obj.get("mode", "")) != "hold":
			continue
		var node: Variant = obj.get("node", null)
		if node == null or not is_instance_valid(node):
			continue
		if player.global_position.distance_to((node as Node3D).global_position) > INTERACT_RADIUS:
			continue
		if not _hold_blocked_by_enemies(obj):
			continue
		var left := _enemies_within(obj.get("pos", Vector3.ZERO), HOLD_CLEAR_RADIUS)
		hud.set_mission_hint("%s — 先清除守军（剩 %d）" % [
			String(obj.get("label", "目标")), left])
		return true
	return false


## 就近可交互目标：必须在物件交互半径内，且大致面向它（背对着按 F 不算）。
func _nearest_hold_index() -> int:
	var best := -1
	var best_dist := INF
	var facing := -player.global_basis.z
	facing.y = 0.0
	if facing.length_squared() < 0.001:
		return -1
	facing = facing.normalized()
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		if String(obj.get("status", "pending")) != "pending":
			continue
		# 能按 F 交互的只有 hold 型：清剿/斩首是自动判定，防守是驻留计时。
		if String(obj.get("mode", "")) != "hold":
			continue
		# 圈里还有守军时不能交互：先去把人打掉。
		if _hold_blocked_by_enemies(obj):
			continue
		var node: Variant = obj.get("node", null)
		if node == null or not is_instance_valid(node):
			continue
		var to_target: Vector3 = (node as Node3D).global_position - player.global_position
		var flat := Vector3(to_target.x, 0.0, to_target.z)
		var dist := flat.length()
		var radius := INTERACT_RADIUS
		var min_dist := 0.0
		if String(obj.get("kind", "")) == "recon":
			# 侦察要在远处用镜头看：15 米外、45 米内，并且大致对着目标。
			radius = RECON_MAX_DISTANCE
			min_dist = RECON_MIN_DISTANCE
		elif node.has_method("interact_radius"):
			radius = float(node.call("interact_radius"))
		if dist < min_dist or dist > radius:
			continue
		if flat.length_squared() < 0.001 or facing.dot(flat.normalized()) < 0.35:
			continue
		if dist < best_dist:
			best_dist = dist
			best = i
	return best


func _complete_objective(index: int) -> void:
	if index < 0 or index >= objectives.size():
		return
	var obj: Dictionary = objectives[index]
	if String(obj.get("status", "")) == "completed":
		return
	var kind := String(obj.get("kind", ""))
	# 取回 / 护送：拿到手不算完成，必须本人带回撤离区。
	# "delivered" 标记第二次进这个函数时才是真完成，避免死循环。
	if kind in RETURN_TO_EXTRACTION and not bool(obj.get("delivered", false)):
		obj["delivered"] = true
		_carrying.append(index)
		if kind == "rescue":
			_spawn_hostage(index, obj)
			_hint("人质已解救 — 把他带到撤离区")
		else:
			GameState.add_mission_item("intel_case", 1)
			_hint("情报箱已拿到 — 带回撤离区（8 公斤）")
		_refresh_hud()
		return
	obj["status"] = "completed"
	# 生涯情报：情报目标（按住 F 拷贝资料）转 completed 才算收到；它不搬箱子。
	if kind == "intel":
		GameState.career_run_intel = true
	var node: Variant = obj.get("node", null)
	if node != null and is_instance_valid(node) and node.has_method("complete"):
		node.call("complete")
	objective_completed.emit(index)
	# 每日任务「任务行动」类：目标真完成（带回撤离区的算第二趟）时计一次。
	var daily_kind := String(DAILY_KIND_MAP.get(kind, ""))
	if daily_kind != "":
		GameState.daily.report(daily_kind, 1, GameState._daily_ctx())
	# 可选目标发奖金：以前只弹一句"完成"，跑可选点一点收益都没有。
	var reward := 0
	if not bool(obj.get("required", true)):
		reward = GameState.award_objective_bonus(OPTIONAL_REWARD)
	_refresh_hud()
	if hud != null and is_instance_valid(hud):
		if reward > 0:
			hud.show_banner("%s 完成 +$%d" % [String(obj.get("label", "目标")), reward], 2.4)
		else:
			hud.show_banner("%s 完成" % String(obj.get("label", "目标")), 2.0)
	if _required_remaining() == 0:
		if manual_extraction:
			return
		if not _forced_extraction:
			_finish(true)
		else:
			_begin_extraction()


## 人质：解开束缚后生成一个跟玩家走的实体，走到撤离区才结算。
func _spawn_hostage(index: int, obj: Dictionary) -> void:
	var node: Variant = obj.get("node", null)
	var pos: Vector3 = obj.get("pos", Vector3.ZERO)
	if node != null and is_instance_valid(node):
		pos = (node as Node3D).global_position
		(node as Node3D).queue_free()
	var hostage = HostageScript.new()
	hostage.name = "Hostage"
	level.add_child(hostage)
	hostage.global_position = pos
	hostage.bind(player)
	hostage.activate()
	if hostage.has_signal("died"):
		hostage.died.connect(_on_hostage_died)
	if hostage.has_signal("health_changed"):
		hostage.health_changed.connect(_on_hostage_health_changed)
	_escort = {"node": hostage, "index": index}
	_refresh_hud()


## 人质掉血：HUD 上的血量数字跟着动，玩家才知道该不该停下来清场。
func _on_hostage_health_changed(_ratio: float) -> void:
	_refresh_hud()


## 人质被打死：护送失败。必做目标直接判负，可选目标只是丢掉这 500 块。
func _on_hostage_died() -> void:
	var index := int(_escort.get("index", -1))
	_escort.clear()
	if index >= 0 and index < objectives.size():
		var obj: Dictionary = objectives[index]
		obj["status"] = "failed"
		var keep: Array[int] = []
		for raw in _carrying:
			if int(raw) != index:
				keep.append(int(raw))
		_carrying = keep
		if hud != null and is_instance_valid(hud):
			hud.show_banner("人质阵亡 — 护送失败", 3.0)
		var required := bool(obj.get("required", true))
		_refresh_hud()
		if required:
			_finish(false)
			return
	_refresh_hud()


## 当前护送的实体；没有或已被释放时返回 null。
func _escort_node() -> Node3D:
	var node: Variant = _escort.get("node", null)
	if node == null or not is_instance_valid(node):
		return null
	return node as Node3D


## 护送压力：按射界结算人质中弹。
##
## 为什么不让敌人直接打人质：敌人 AI 的射击射线虽然包含玩家层（mask = 1|2），
## 但命中结算写死了 `if collider == player`，打在人质身上只留一个弹孔。敌人脚本属于
## 别人的认领范围，这里改为由任务系统自己在"看得见、够近"的敌人身上掷命中——
## 效果一样是"身后有人放冷枪，人质会掉血"，但不用改敌人 AI。
func _update_escort_threat(delta: float) -> void:
	var hostage := _escort_node()
	if hostage == null or not hostage.has_method("take_damage"):
		return
	if hostage.has_method("is_dead") and bool(hostage.call("is_dead")):
		return
	_escort_threat_tick -= delta
	if _escort_threat_tick > 0.0:
		return
	_escort_threat_tick = ESCORT_THREAT_TICK
	if squad == null or not is_instance_valid(squad):
		return
	if level == null or not is_instance_valid(level):
		return
	var space := level.get_world_3d().direct_space_state
	if space == null:
		return
	var target: Vector3 = hostage.global_position + Vector3(0, 1.1, 0)
	var hits := 0
	for enemy in squad.enemies:
		if hits >= ESCORT_MAX_HITS:
			break
		if enemy == null or not is_instance_valid(enemy):
			continue
		var body := enemy as Node3D
		if body == null:
			continue
		if bool(enemy.call("is_dead")):
			continue
		var d := body.global_position.distance_to(target)
		if d > ESCORT_THREAT_RANGE:
			continue
		# 视线：只挡地面/建筑（层 1）。层 2 是玩家与人质，不算遮挡。
		var from := body.global_position + Vector3(0, 1.45, 0)
		var query := PhysicsRayQueryParameters3D.create(from, target, 1)
		if not space.intersect_ray(query).is_empty():
			continue
		var chance := ESCORT_HIT_CHANCE * (1.0 - clampf(d / ESCORT_THREAT_RANGE, 0.0, 1.0) * 0.5)
		if randf() < chance:
			hits += 1
	if hits <= 0:
		return
	hostage.call("take_damage", ESCORT_DAMAGE * float(hits))
	_hint("人质中弹 — 先把贴身敌人清掉")


func _required_remaining() -> int:
	var left := 0
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		if bool(obj.get("required", true)) and String(obj.get("status", "pending")) != "completed":
			left += 1
	return left


# ---- 撤离 ----

## 公开接口：终局里玩家选了撤离/展示情报后由 main.gd 直接叫船。
## 只从 ACTIVE 切进撤离流程，重复调用无副作用。
func force_extraction() -> void:
	if state != State.ACTIVE:
		return
	_begin_extraction()


func _begin_extraction() -> void:
	if state != State.ACTIVE:
		return
	# 撤离区已经提前落地（取回/护送类目标要先把东西送到这里），这里只切状态开始倒数。
	if not _extraction_placed:
		var used: Array[Vector3] = []
		for i in objectives.size():
			used.append(objectives[i].get("pos", Vector3.ZERO))
		_place_extraction(used)
	_extraction_elapsed = 0.0
	_set_state(State.EXTRACTION)
	extraction_started.emit(_extraction_pos, MissionDefsScript.EXTRACTION_RADIUS)
	_refresh_hud()
	if hud != null and is_instance_valid(hud):
		hud.show_banner("必做目标完成 — 前往撤离区并停留", 3.5)


func _update_extraction(delta: float) -> void:
	var inside := player.global_position.distance_to(_extraction_pos) <= MissionDefsScript.EXTRACTION_RADIUS
	if inside:
		_extraction_elapsed += delta
	else:
		_extraction_elapsed = maxf(0.0, _extraction_elapsed - delta * EXTRACTION_DECAY)
	var left := maxf(0.0, _extraction_need - _extraction_elapsed)
	if hud != null and is_instance_valid(hud):
		hud.set_mission_timer(left)
		hud.set_mission_hint("留在撤离区内" if inside else "撤离区 %d 米外 — 回到圈内" % int(
			player.global_position.distance_to(_extraction_pos)))
	if _extraction_elapsed >= _extraction_need:
		_finish(true)


func _finish(success: bool) -> void:
	set_process(false)
	_release_player()
	_clear_markers()
	if hud != null and is_instance_valid(hud):
		hud.set_mission_timer(-1.0)
		hud.set_mission_hint("")
		hud.set_mission_panel("", [])
	_set_state(State.DONE if success else State.FAILED)
	# 每日任务「成功撤离」：只有真从撤离区走出去才算（失败/中止不算）。
	if success:
		GameState.daily.report("extraction", 1, GameState._daily_ctx())
		GameState.career_bump("extractions", 1)
		# 升级树的「特殊任务」门槛：完成一次任务行动即计数。
		GameState.profile.report_quest("mission", 1)
	mission_ended.emit(success)


# ---- 选点与标记 ----

## 在 play_bounds 内采样地面点；要求站立层（y ≤ 2）、坡度可站、物件位净空、
## 离玩家与已有点够远。用按序号派生的固定种子，保证同一张图同样数量的目标每次落点一致。
##
## kind 影响评分而不是硬性过滤：圈型任务（清剿/防守）优先落在开阔的路口/广场，
## 否则 22 米的圈会横穿两栋楼，玩家站在"圈内"却被墙隔在外面。
func _pick_point(used: Array[Vector3], min_sep: float, min_from_player: float,
		seed_index: int, kind := "") -> Vector3:
	var bounds := Rect2(-64.0, -90.0, 128.0, 180.0)
	var raw: Variant = level.get("play_bounds")
	if raw is Rect2 and (raw as Rect2).size.x > 8.0 and (raw as Rect2).size.y > 8.0:
		bounds = raw
	var space := level.get_world_3d().direct_space_state
	var zone := kind == "clear_area" or kind == "defend"
	_rng.seed = 424242 + seed_index * 7919
	var best := Vector3.ZERO
	var best_score := -INF
	for _attempt in POINT_SAMPLES:
		var x := _rng.randf_range(bounds.position.x + 8.0, bounds.end.x - 8.0)
		var z := _rng.randf_range(bounds.position.y + 8.0, bounds.end.y - 8.0)
		var ground := _ground_at(x, z)
		if ground.is_empty():
			continue
		var point: Vector3 = ground.get("pos", Vector3.ZERO)
		# 斜坡不要：玩家站不住，交互进度条会一直掉。
		var normal: Vector3 = ground.get("normal", Vector3.UP)
		if normal.dot(Vector3.UP) < 0.86:
			continue
		# 头顶 4 米净空：排除室内、屋檐与楼板下，避免标记被建筑包住。
		var head_query := PhysicsRayQueryParameters3D.create(
			Vector3(point.x, point.y + 0.4, point.z), Vector3(point.x, point.y + 4.0, point.z), 1)
		if not space.intersect_ray(head_query).is_empty():
			continue
		# 物件位净空：目标是 1.2 米宽的实体，不能贴着墙根插进去。
		if not _stand_clear(point, PROP_CLEAR_RADIUS, PROP_CLEAR_HEIGHT):
			continue
		var flat_dist := Vector2(point.x, point.z).distance_to(
			Vector2(player.global_position.x, player.global_position.z))
		if flat_dist < min_from_player:
			continue
		var ok := true
		for other in used:
			if point.distance_to(other) < min_sep:
				ok = false
				break
		if not ok:
			continue
		var score := flat_dist
		if zone:
			# 圈型：开阔度权重远大于距离，宁可去远一点的路口，也不要在窄巷里画圈。
			score = _open_distance(point, CLEAR_RADIUS) * ZONE_OPEN_WEIGHT + flat_dist * 0.3
		if score > best_score:
			best_score = score
			best = point + Vector3(0, 0.05, 0)
	if best_score > -INF:
		return best
	return _fallback_point(seed_index)


## 采样全失败时退回敌人出生点（已在街道上、离玩家出生点够远），仍要过净空检测。
func _fallback_point(index: int) -> Vector3:
	var raw: Variant = level.get("enemy_spawns")
	if raw is Array and not (raw as Array).is_empty():
		var spawns: Array = raw
		for i in spawns.size():
			var point: Variant = spawns[(index + i) % spawns.size()]
			if point is Vector3:
				var p: Vector3 = point
				if _stand_clear(p, PROP_CLEAR_RADIUS, PROP_CLEAR_HEIGHT):
					return p + Vector3(0, 0.05, 0)
	return player.global_position + Vector3(0, 0.05, 0)


## 目标/撤离标记：目标点是地面小圆盘 + 细光柱，撤离区是淡地盘 + 亮边界环，都配悬浮文字。
## 只做提示，不参与碰撞、不投阴影。光柱刻意做细、填充刻意做淡，站到跟前也不会糊屏。
func _make_marker(pos: Vector3, text: String, is_extraction: bool) -> Node3D:
	var root := Node3D.new()
	root.name = "MissionMarker"
	var radius := MissionDefsScript.EXTRACTION_RADIUS if is_extraction else 2.4
	if is_extraction:
		# 撤离区只用边界环认位：实心盘在斜视下会盖住大片地面，观感像水面。
		root.add_child(_marker_ring(radius, Color(0.4, 0.95, 1.0, 0.6)))
	else:
		root.add_child(_marker_mesh(radius, 0.06, Color(1.0, 0.78, 0.28, 0.2), 32))
		root.add_child(_marker_mesh(0.22, 10.0, Color(1.0, 0.82, 0.35, 0.32), 8))
	var label := Label3D.new()
	label.text = text
	label.font_size = 36
	label.pixel_size = 0.007
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.outline_size = 10
	label.position = Vector3(0, 5.2 if is_extraction else 4.2, 0)
	root.add_child(label)
	if level != null and is_instance_valid(level):
		level.add_child(root)
	else:
		add_child(root)
	root.global_position = pos + Vector3(0, 0.05, 0)
	return root


## 圈型目标的地面圈：平铺的一圈亮带 + 圈心悬浮的类型图标和名字。
## 圈画多大，判定就是多大（半径来自 _fit_zone_radius 并写进 obj["radius"]）。
func _make_zone_ring(pos: Vector3, radius: float, kind: String) -> Node3D:
	var root := Node3D.new()
	root.name = "MissionZone"
	var color := MissionDefsScript.icon_color(kind)
	var ring := _flat_ring(radius, 0.55, Color(color.r, color.g, color.b, 0.7))
	root.add_child(ring)
	# 圈心立一个人高的图标：站在街对面也能看出这是哪种任务。
	var badge := Sprite3D.new()
	badge.texture = MissionDefsScript.icon_texture(kind)
	badge.pixel_size = 0.05
	badge.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	badge.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	badge.no_depth_test = false
	badge.position = Vector3(0, 2.6, 0)
	root.add_child(badge)
	var label := Label3D.new()
	label.text = "%s · %d 米" % [MissionDefsScript.label(kind), int(round(radius))]
	label.font_size = 34
	label.pixel_size = 0.007
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.outline_size = 10
	label.position = Vector3(0, 2.1, 0)
	root.add_child(label)
	if level != null and is_instance_valid(level):
		level.add_child(root)
	else:
		add_child(root)
	root.global_position = pos + Vector3(0, 0.09, 0)
	return root


## 平铺在地面的一圈亮带（三角带）。不用 TorusMesh：圆环切面正对镜头时只有一条细线，
## 斜视看圈会断；平铺的带子从任何角度都是一条连续的线。
func _flat_ring(radius: float, width: float, color: Color) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var segments := 72
	var inner := maxf(0.05, radius - width * 0.5)
	var outer := radius + width * 0.5
	for i in segments + 1:
		var angle := TAU * float(i) / float(segments)
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		st.set_normal(Vector3.UP)
		st.add_vertex(dir * inner)
		st.set_normal(Vector3.UP)
		st.add_vertex(dir * outer)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = _marker_material(color)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return mi


## 撤离区边界：沿圆周立一圈短立柱。
## 不用半透明填充盘：unshaded 大面积斜面会盖住地面、看起来像水面；
## 也不靠纯环线：细环在斜视角下只有几个像素，容易看不见。
func _marker_ring(radius: float, color: Color) -> Node3D:
	var holder := Node3D.new()
	holder.name = "ZoneBoundary"
	var segments := 16
	var material := _marker_material(Color(color.r, color.g, color.b, 0.85))
	for i in segments:
		var angle := TAU * float(i) / float(segments)
		var post := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.22, 1.4, 0.22)
		post.mesh = box
		post.material_override = material
		post.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		post.position = Vector3(cos(angle) * radius, 0.7, sin(angle) * radius)
		holder.add_child(post)
	return holder


## 标记用的半透明圆柱：无光照、双面、不投阴影。
func _marker_mesh(radius: float, height: float, color: Color, segments: int) -> MeshInstance3D:
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = segments
	mesh.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = _marker_material(color)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 光柱要沿地面长上去，圆盘贴地：各自把中心抬高半个高度。
	mi.position = Vector3(0, height * 0.5, 0)
	return mi


func _marker_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = color
	return mat


func _clear_markers() -> void:
	for marker in _markers:
		if marker != null and is_instance_valid(marker):
			marker.queue_free()
	_markers.clear()


func _release_player() -> void:
	if player != null and is_instance_valid(player):
		player.mission_interacting = false


func _enemies_within(center: Vector3, radius: float) -> int:
	if squad == null or not is_instance_valid(squad):
		return 0
	var count := 0
	for enemy in squad.enemies:
		if enemy == null or not is_instance_valid(enemy):
			continue
		if bool(enemy.call("is_dead")):
			continue
		if (enemy as Node3D).global_position.distance_to(center) <= radius:
			count += 1
	return count


# ---- 计划与 HUD ----

## Phase A 只做确定性计划：不调用全局随机数，避免扰动敌人生成与 AI 的随机流。
## 类型按 MissionDefs 的插入顺序取；类型少于必做数量时循环复用。
func _build_plan() -> Dictionary:
	if _forced_empty:
		return {
			"objectives": [], "required_count": 0, "optional_count": 0,
			"extraction_radius": MissionDefsScript.EXTRACTION_RADIUS,
			"extraction_hold_min": MissionDefsScript.EXTRACTION_HOLD_MIN,
			"extraction_hold_max": MissionDefsScript.EXTRACTION_HOLD_MAX,
			"extraction_hold": (MissionDefsScript.EXTRACTION_HOLD_MIN + MissionDefsScript.EXTRACTION_HOLD_MAX) * 0.5,
		}
	var kinds := MissionDefsScript.types_for_phase("B")
	var objectives_out: Array = []
	if not _forced_kinds.is_empty():
		var required_count := 0
		for kind in _forced_kinds:
			var need := not _forced_optional_kinds.has(String(kind))
			if need:
				required_count += 1
			objectives_out.append(_objective_entry(String(kind), need))
		return {
			"objectives": objectives_out,
			"required_count": required_count,
			"optional_count": objectives_out.size() - required_count,
			"extraction_radius": MissionDefsScript.EXTRACTION_RADIUS,
			"extraction_hold_min": MissionDefsScript.EXTRACTION_HOLD_MIN,
			"extraction_hold_max": MissionDefsScript.EXTRACTION_HOLD_MAX,
			"extraction_hold": (MissionDefsScript.EXTRACTION_HOLD_MIN + MissionDefsScript.EXTRACTION_HOLD_MAX) * 0.5,
		}
	if not kinds.is_empty():
		# 洗牌：以前固定从表头取，每局都是「清剿区域 + 搜集情报」。
		# 用自己的 RNG（种子取 ticks + 目标数），不动全局随机流。
		var rng := RandomNumberGenerator.new()
		rng.seed = Time.get_ticks_msec() + _required_count() * 7919
		var pool: Array = kinds.duplicate()
		for i in range(pool.size() - 1, 0, -1):
			var j := rng.randi_range(0, i)
			var tmp = pool[i]
			pool[i] = pool[j]
			pool[j] = tmp
		for i in _required_count():
			objectives_out.append(_objective_entry(String(pool[i % pool.size()]), true))
		for i in _optional_count():
			objectives_out.append(_objective_entry(
				String(pool[(i + _required_count()) % pool.size()]), false))
	# 撤离驻留时长取表里范围的中值：固定值，不动随机数，冒烟测试可断言。
	var hold_lo := MissionDefsScript.EXTRACTION_HOLD_MIN
	var hold_hi := MissionDefsScript.EXTRACTION_HOLD_MAX
	return {
		"objectives": objectives_out,
		"required_count": _required_count(),
		"optional_count": _optional_count(),
		"extraction_radius": MissionDefsScript.EXTRACTION_RADIUS,
		"extraction_hold_min": hold_lo,
		"extraction_hold_max": hold_hi,
		"extraction_hold": (hold_lo + hold_hi) * 0.5,
	}


func _objective_entry(kind: String, required: bool) -> Dictionary:
	var type_info: Dictionary = MissionDefsScript.OBJECTIVE_TYPES.get(kind, {})
	return {
		"kind": kind,
		"label": MissionDefsScript.label(kind),
		"brief": MissionDefsScript.brief(kind),
		"mode": String(type_info.get("mode", "auto")),
		"prop": _prop_kind_for(kind),
		"required": required,
		"status": "pending",
	}


func _required_count() -> int:
	var size := String(level.get("map_size_used"))
	if size == "large":
		return MissionDefsScript.REQUIRED_MAX
	if size == "custom":
		# 自定义图的 map_size_used 恒为 custom，按实际边长判定：
		# 大图（≥90 米）给 3 个必做目标，免得 144 米的地图只有两个点可跑。
		var raw: Variant = level.get("play_bounds")
		if raw is Rect2:
			var span := maxf((raw as Rect2).size.x, (raw as Rect2).size.y)
			return MissionDefsScript.REQUIRED_MAX if span >= 90.0 else MissionDefsScript.REQUIRED_MIN
	return MissionDefsScript.REQUIRED_MIN


func _optional_count() -> int:
	return MissionDefsScript.OPTIONAL_COUNT


## HUD 目标列表：每行带类型图标（见 MissionDefs.icon_texture），完成打勾变绿。
## 护送阶段额外插一行人质血量：没有这行，玩家完全不知道人质还剩多少。
func _refresh_hud() -> void:
	if hud == null or not is_instance_valid(hud):
		return
	var rows: Array = []
	for i in objectives.size():
		var obj: Dictionary = objectives[i]
		var done := String(obj.get("status", "pending")) == "completed"
		var mark := "✔" if done else "○"
		var tag := "" if bool(obj.get("required", true)) else "（可选）"
		if _carrying.has(i):
			tag += "（待带回）"
		rows.append({
			"kind": String(obj.get("kind", "")),
			"text": "%s %s%s" % [mark, String(obj.get("label", "")), tag],
			"done": done,
		})
	var hostage: Variant = _escort.get("node", null)
	if hostage != null and is_instance_valid(hostage) and hostage.has_method("health_ratio"):
		var ratio := clampf(float(hostage.call("health_ratio")), 0.0, 1.0)
		rows.append({
			"kind": "rescue",
			"text": "人质 %d%% — 别让他死在街上" % int(round(ratio * 100.0)),
			"done": false,
		})
	if state == State.EXTRACTION:
		rows.append({"kind": "extraction", "text": "▶ 撤离区已开放 — 进圈停留", "done": false})
	else:
		var nearest := INF
		for i in objectives.size():
			var obj: Dictionary = objectives[i]
			if String(obj.get("status", "pending")) == "completed":
				continue
			nearest = minf(nearest, player.global_position.distance_to(obj.get("pos", Vector3.ZERO)))
		if nearest < INF:
			rows.append({"kind": "", "text": "◈ 最近目标 %.0f 米" % nearest, "done": false})
	var title := _forced_title if _forced_title != "" else "任务行动"
	hud.set_mission_panel(title, rows)


func _set_state(next: int) -> void:
	if state == next:
		return
	state = next
	state_changed.emit(state)
