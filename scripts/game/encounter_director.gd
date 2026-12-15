extends Node

## 动态遭遇导演：按任务进度派兵加压（Phase D）。
## 每完成一个目标，就在离玩家最远的敌人出生点补一个增援；
## 只加压、不定胜负 —— 胜负仍由任务目标与撤离决定，不动 Squad._cleared 的锁存语义。
## 单向依赖：这里持有 MissionDirector 的引用并连接其信号，不反向调用。

## 一局最多补几波，避免任务拖太久把地图塞满。
const MAX_WAVES := 3
## 出生点被临时物体挡住时的重试帧数：约 1.5 秒。过了还找不到净空点才放弃这一波。
const WAVE_RETRY_FRAMES := 90
## 增援点离玩家的最小距离（米）；不够 30 米的点不刷，免得贴脸出现。
const WAVE_MIN_DISTANCE := 30.0
## 目标守军：开局时给每个"必做 + 按住 F"型目标在 6~16 米的掩体点上放一名守卫。
## 以前这类目标没有任何战斗前置，任务是"跑过去按 F 五秒"，现在至少要先打进去。
const GUARD_MIN_DIST := 6.0
const GUARD_MAX_DIST := 16.0
## 刷新净空：出生点/守卫位周围这一圈必须是空的，否则敌人会卡在墙里、插进集装箱。
## 半径按单兵碰撞胶囊（约 0.4 米）留一点余量，高度按站姿算。
const SPAWN_CLEAR_RADIUS := 0.55
const SPAWN_CLEAR_HEIGHT := 1.85
## 兜底守卫位的采样：6 个方向 × 2 个距离，都不通就干脆不放守卫。
const GUARD_SAMPLE_DIRS := 6
const GUARD_SAMPLE_STEPS := [GUARD_MIN_DIST, GUARD_MIN_DIST + 4.0]

var level: LevelBuilder
var player: Player
var squad: Squad
var mission: Node

var _active := false
var _waves := 0
## 昼夜过渡黑屏期间完成的目标：先记一笔，解冻后补刷这一波。
var _pending_wave := false
var _wave_retry := 0
## 生成序号：守卫和增援共用，避免节点重名。
var _spawn_seq := 0


func _ready() -> void:
	set_process(false)


## 换关卡/小队后重绑；任务导演引用变化时重连信号。
func setup(level_ref: LevelBuilder, player_ref: Player, squad_ref: Squad, mission_ref: Node) -> void:
	level = level_ref
	player = player_ref
	squad = squad_ref
	if mission != mission_ref:
		_disconnect_mission()
		mission = mission_ref
		_connect_mission()
	_active = mission != null and is_instance_valid(mission) and bool(mission.call("is_active"))
	set_process(_active)


func _connect_mission() -> void:
	if mission == null or not is_instance_valid(mission):
		return
	if not mission.is_connected("mission_started", _on_mission_started):
		mission.connect("mission_started", _on_mission_started)
	if not mission.is_connected("mission_ended", _on_mission_ended):
		mission.connect("mission_ended", _on_mission_ended)
	if not mission.is_connected("objective_completed", _on_objective_completed):
		mission.connect("objective_completed", _on_objective_completed)


func _disconnect_mission() -> void:
	if mission == null or not is_instance_valid(mission):
		return
	if mission.is_connected("mission_started", _on_mission_started):
		mission.disconnect("mission_started", _on_mission_started)
	if mission.is_connected("mission_ended", _on_mission_ended):
		mission.disconnect("mission_ended", _on_mission_ended)
	if mission.is_connected("objective_completed", _on_objective_completed):
		mission.disconnect("objective_completed", _on_objective_completed)


func _on_mission_started(plan: Dictionary) -> void:
	_active = true
	_waves = 0
	_pending_wave = false
	_wave_retry = 0
	set_process(true)
	_spawn_objective_guards(plan)
	if GameState.mission_debug:
		print("ENCOUNTER: 任务开始，进入待命（目标 %d / 最多 %d 波增援）" % [
			int((plan.get("objectives", []) as Array).size()), MAX_WAVES])


func _on_mission_ended(_success: bool) -> void:
	_active = false
	_pending_wave = false
	set_process(false)


func _process(_delta: float) -> void:
	if not _active:
		return
	# 昼夜过渡黑屏期间冻结；任务结束或中止时同步停机。
	if GameState.world_frozen:
		return
	# 过渡期间完成的那个目标，增援在这儿补上：直接丢掉的话，
	# 玩家会遇到"明明打完了目标，后面一直没人来"，而且只在换天那一瞬间才复现。
	if _pending_wave:
		_pending_wave = false
		_on_objective_completed(-1)
		return
	if mission == null or not is_instance_valid(mission) or not bool(mission.call("is_active")):
		_active = false
		set_process(false)


## 目标完成 → 补一波。直接由信号驱动，不需要每帧轮询。
func _on_objective_completed(_index: int) -> void:
	if not _active or _waves >= MAX_WAVES:
		return
	# 新目标完成时重新给足重试次数；-1 是上一波的补刷，不重置。
	if _index >= 0:
		_wave_retry = 0
	if GameState.world_frozen:
		# 黑屏过渡里刷人没有意义（玩家看不见、AI 也冻着），但这一波不能凭空消失：
		# 记下来，解冻那一帧补刷。
		_pending_wave = true
		return
	if squad == null or not is_instance_valid(squad) or level == null:
		return
	var pos := _pick_spawn()
	if pos == Vector3.INF:
		# 出生点那一圈可能正好被刚掉下来的箱子/尸体卡住。这一波不能直接丢掉，
		# 否则玩家打完目标就再也等不到增援；先挂起，下一帧再试，试够次数才放弃。
		if _wave_retry < WAVE_RETRY_FRAMES:
			_wave_retry += 1
			_pending_wave = true
		return
	if _spawn_enemy(pos):
		_waves += 1
		_wave_retry = 0
		if GameState.mission_debug:
			print("ENCOUNTER: 第 %d 波增援 @ %.0f, %.0f" % [_waves, pos.x, pos.z])


## 在离玩家最远的出生点刷人：不能贴脸，也不能刷在玩家眼皮底下。
## 先按距离从远到近排序，取第一个"周围真的站得下人"的点；全都不通就不刷，
## 宁可少一波增援，也不要刷出一个半截插在墙里的敌人（那是玩家报警最多的卡墙来源）。
func _pick_spawn() -> Vector3:
	if level == null or player == null:
		return Vector3.INF
	var spawns: Array = level.enemy_spawns
	if spawns.is_empty():
		return Vector3.INF
	var candidates: Array = []
	for raw in spawns:
		if not (raw is Vector3):
			continue
		var point: Vector3 = raw
		var dist := point.distance_to(player.global_position)
		if dist <= WAVE_MIN_DISTANCE:
			continue
		candidates.append({"pos": point, "dist": dist})
	if candidates.is_empty():
		return Vector3.INF
	candidates.sort_custom(func(a, b): return float(a["dist"]) > float(b["dist"]))
	# 先按标准净空找一遍。
	var point := _first_clear(candidates, SPAWN_CLEAR_RADIUS, SPAWN_CLEAR_HEIGHT)
	if point != Vector3.INF:
		return point
	# 一个都不通时放宽半径再来一遍：地图上临时摆的箱子/残骸/掉落物经常只卡住
	# 那 0.55 米的圈，却会让整波增援刷不出来（玩家看到的现象是"打完目标没人来"）。
	# 半身卡墙的根因是"脚下没有地板"或"人点在墙里"，0.33 米足够筛掉这两种。
	point = _first_clear(candidates, SPAWN_CLEAR_RADIUS * 0.6, SPAWN_CLEAR_HEIGHT)
	if point != Vector3.INF:
		return point
	return Vector3.INF


## 从（已按距离排序的）候选里取第一个通过净空检查的点。
func _first_clear(candidates: Array, radius: float, height: float) -> Vector3:
	for raw in candidates:
		var c: Dictionary = raw
		var point: Vector3 = c["pos"] + Vector3(0, 0.1, 0)
		if _stand_clear(point, radius, height):
			return point
		if GameState.mission_debug:
			print("ENCOUNTER: 出生点 %.0f, %.0f 被挡住，换下一个" % [point.x, point.z])
	return Vector3.INF


## 这一点能不能站人：头顶要有净空，四周这一圈不能有墙/箱子。
## 只看坐标不看体积，就会出现"点在地面上、人卡在墙里"。
func _stand_clear(pos: Vector3, radius: float, height: float) -> bool:
	if level == null or not is_instance_valid(level):
		return false
	var space := level.get_world_3d().direct_space_state
	if space == null:
		return false
	var up_from := pos + Vector3(0, 0.25, 0)
	var up := PhysicsRayQueryParameters3D.create(up_from, pos + Vector3(0, height, 0), 1)
	if not space.intersect_ray(up).is_empty():
		return false
	for i in 8:
		var ang := TAU * float(i) / 8.0
		var from := pos + Vector3(0, 0.5, 0)
		var out := Vector3(cos(ang), 0.0, sin(ang)) * radius
		var query := PhysicsRayQueryParameters3D.create(from, from + out, 1)
		if not space.intersect_ray(query).is_empty():
			return false
	return true


## 照抄 squad._spawn() 的单兵生成顺序：派系必须在 add_child 之前写入。
## kind_override / role_override / prefix 供目标守军复用：守卫不递增增援波数，
## 也不占用增援的兵种轮换序列。
func _spawn_enemy(pos: Vector3, kind_override := "", role_override := "",
		prefix := "Reinforce") -> bool:
	var faction := String(squad.faction_id)
	var roster := Factions.composition(faction)
	if roster.is_empty():
		return false
	var kind := kind_override
	if kind == "":
		kind = String(roster[(_waves + 1) % roster.size()])
	# 指挥官只能有一个：增援里出现就降级成步枪兵。
	if kind == "commander":
		kind = "rifleman"
	var type_def := Factions.apply_modifiers(faction, EnemyTypes.by_kind(kind))
	var enemy := EnemyAgent.new()
	enemy.faction_id = faction
	_spawn_seq += 1
	enemy.name = "%s%d_%s" % [prefix, _spawn_seq, kind]
	squad.add_child(enemy)
	enemy.global_position = pos
	enemy.role = role_override if role_override != "" \
		else ["rifleman", "flanker", "suppressor"][_waves % 3]
	enemy.configure(level, squad, player, type_def)
	if bool(Factions.by_id(faction).get("thermal_all", false)):
		enemy.add_thermal_device()
	squad.enemies.append(enemy)
	return true


## 给每个"必做 + 按住 F"型目标配一名守军。可选目标不配，避免人数膨胀。
func _spawn_objective_guards(plan: Dictionary) -> void:
	if level == null or squad == null or player == null:
		return
	# 战役人数由章节表钉死（第 4 章还要额外补 14 人），不能再按目标加守军，
	# 否则「总览 6 人」进关会变成 7~8 人。
	if GameState.campaign_active():
		return
	var placed: Array[Vector3] = []
	var count := 0
	for raw in plan.get("objectives", []):
		if not (raw is Dictionary):
			continue
		var obj: Dictionary = raw
		if not bool(obj.get("required", true)):
			continue
		if String(obj.get("mode", "")) != "hold":
			continue
		var pos: Vector3 = obj.get("pos", Vector3.ZERO)
		if pos == Vector3.ZERO:
			continue
		var spot := _guard_spot(pos, placed)
		if spot == Vector3.INF:
			continue
		if _spawn_enemy(spot, "rifleman", "rifleman", "Guard"):
			placed.append(spot)
			count += 1
	if GameState.mission_debug and count > 0:
		print("ENCOUNTER: 目标守军 %d 人" % count)


## 守卫位：优先用 level.cover_points（天然可站、有掩体），没有就按"离玩家反方向"兜底。
func _guard_spot(pos: Vector3, placed: Array[Vector3]) -> Vector3:
	if level == null:
		return Vector3.INF
	var best := Vector3.INF
	var best_dist := INF
	for raw in level.cover_points:
		if not (raw is Dictionary):
			continue
		var p: Vector3 = raw.get("pos", Vector3.ZERO)
		if p == Vector3.ZERO:
			continue
		var d := p.distance_to(pos)
		if d < GUARD_MIN_DIST or d > GUARD_MAX_DIST:
			continue
		var taken := false
		for other in placed:
			if p.distance_to(other) < 3.0:
				taken = true
				break
		if taken:
			continue
		if not _stand_clear(p + Vector3(0, 0.1, 0), SPAWN_CLEAR_RADIUS, SPAWN_CLEAR_HEIGHT):
			continue
		if d < best_dist:
			best_dist = d
			best = p
	if best != Vector3.INF:
		return best + Vector3(0, 0.1, 0)
	var away := pos - player.global_position
	away.y = 0.0
	if away.length() < 1.0:
		away = Vector3(1, 0, 0)
	away = away.normalized()
	# 兜底：朝着"背离玩家的方向"试几个角度和距离，取第一个站得下的点。
	# 以前这里直接 pos + away * GUARD_MIN_DIST，碰到墙角就把守卫塞进墙里了。
	for step in GUARD_SAMPLE_STEPS:
		for i in GUARD_SAMPLE_DIRS:
			var ang := TAU * float(i) / float(GUARD_SAMPLE_DIRS)
			var dir := Vector3(cos(ang), 0.0, sin(ang)) * 0.55 + away * 0.45
			if dir.length() < 0.01:
				continue
			var candidate: Vector3 = pos + dir.normalized() * float(step)
			candidate.y = 0.1
			if _stand_clear(candidate, SPAWN_CLEAR_RADIUS, SPAWN_CLEAR_HEIGHT):
				return candidate
	return Vector3.INF
