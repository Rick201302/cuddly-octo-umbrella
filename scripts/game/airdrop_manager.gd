class_name AirdropManager
extends Node3D

## 死亡竞赛空投：按「空投间隔」定时由 C-130 空投补给箱。
## 箱子挂降落伞落到地面，落地后不再自动摊开——玩家靠近按住 F 三秒才打开，
## 松手进度清零。联机时只有主机掷骰决定内容，客户端收到同一份清单后各自生成一份
## （拾取只影响本地背包）。

const DroppedItemScript := preload("res://scripts/items/dropped_item.gd")
const C130Script := preload("res://scripts/vehicles/c130.gd")
## 箱子从机腹释放时的高度，配合伞降速度落地约 6 秒。
## 降落伞下落参数。原来 11 米/秒从 62 米掉下来只要 6 秒，
## 玩家根本来不及看清伞，也来不及跑到落点。
const FALL_START_HEIGHT := 62.0
const FALL_ACCEL := 2.6
const FALL_MAX_SPEED := 4.2
## 开箱距离与长按时长。松手或走出范围进度清零，不跨次继承。
const OPEN_RANGE := 2.8
const OPEN_TIME := 3.0
## 按住开箱时玩家的移动倍率。
const OPEN_SPEED_MULT := 0.15
const SMOKE_LIFE := 20.0
## 空投点与玩家的最小水平距离，避免直接砸在脸上。
const MIN_DROP_DISTANCE := 35.0
## 空投武器价格分档，随 2026-11-17 的枪价重排同步调整：
## 1 档只出 MP5/MP7/UMP45/M4A1/AK-74，2 档开始出 AKM/M110/HK416/SVD 等，
## 3 档才出 Benelli/RPK/MK14/FAL/M249/AW50。
const WEAPON_CHEAP_MAX := 3500
const WEAPON_MID_MAX := 5000
## 每口径散装弹的发数，按时间档（T1/T2/T3）。带 2 个口径就是各拿一份，不互相摊薄。
## 空投里还有武器自带弹种（2~4 个弹匣），所以这里只负责"玩家现有口径别断顿"。
const ROUNDS_BY_TIER := [60, 90, 120]
## 夜视仪 / 热成像仪的最早出现时间与独占规则：
## 两个都是"整局只掷一次"，而且只在时间档 T3（5 分钟后）才进池子——
## 开局两分钟就捡到夜视仪等于白送半个夜战优势，这也是本次审计要堵的洞。
const NVG_MIN_TIME := 300.0
const THERMAL_MIN_TIME := 480.0
## 支援标记包（marker_smoke / marker_ir / ...）：8 分钟后、整局一次、45% 概率。
## 跟部署台买断是两套来源，共用的只是 item id。
const SUPPORT_PACK_TIME := 480.0
const SUPPORT_PACK_CHANCE := 0.45
## calibers 为空（玩家没部署武器）时退回的默认口径，同样给满整箱 720 发。
const DEFAULT_AMMO_ID := "ammo_9mm_fmj"

var player: Player
var level: Node3D
var _timer := 0.0
var _wave := 0
var _active := false
## 本局已进行秒数。物资档次随时间解锁，数值固定且不显示给玩家。
var _elapsed := 0.0
var _nvg_dropped := false
## 开局 8 分钟后的支援标记包：整局只掷一次骰，掉不掉看运气。
var _support_pack_rolled := false
var _thermal_dropped := false
## 正在飞越的运输机；上一架没飞完就不叠第二架。
## 不写死类型：class_name 要等全局类缓存刷新，preload 出来的实例直接按 Variant 调。
var _flyby
## 普通模式的物资空投次数，用来给掷骰换种子。
var supply_drops := 0


## 先 setup 再 start。start 由 main 在死亡竞赛部署完成后调用。
func setup(player_ref: Player, level_ref: Node3D) -> void:
	player = player_ref
	level = level_ref
	# 客户端要一直监听主机空投清单，与是否自己计时无关。
	if Net.online() and not Net.airdrop_spawned.is_connected(_on_network_airdrop):
		Net.airdrop_spawned.connect(_on_network_airdrop)


func start() -> void:
	# 客户端不自己计时：空投位置与内容都由主机决定。
	if Net.online() and not multiplayer.is_server():
		_active = false
		return
	_active = true
	_elapsed = 0.0
	_timer = maxf(10.0, float(GameState.supply_interval))


## 客户端收到主机的空投清单：照单在本地生成箱子和物品。
func _on_network_airdrop(pos: Vector3, loot: Array) -> void:
	if _active:
		return
	_spawn_crate(pos, loot)


func _process(delta: float) -> void:
	if not _active:
		return
	if player == null or not is_instance_valid(player):
		return
	_elapsed += delta
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = maxf(10.0, float(GameState.supply_interval))
	_drop()


func _drop() -> void:
	var pos := _find_drop_point()
	# 弹药按玩家实际带的弹种配，联机按在场人数平分总量。
	var loot := _roll_loot(deployed_calibers(), online_player_count())
	_spawn_crate(pos, loot)
	if Net.online() and multiplayer.is_server():
		Net.broadcast_airdrop(pos, loot)


## 在地图范围内找一个远离玩家、且落在低处地面的点：屋顶/楼板（y > 2）不接收空投，
## 否则箱子会掉在够不着的房顶或穿进楼里。
func _find_drop_point() -> Vector3:
	var bounds := Rect2(-40.0, -60.0, 80.0, 120.0)
	if level != null:
		var raw: Variant = level.get("play_bounds")
		if raw is Rect2:
			bounds = raw
	var space := get_world_3d().direct_space_state
	var fallback := player.global_position + Vector3(0, 0, MIN_DROP_DISTANCE)
	var best := fallback
	var best_dist := -1.0
	for _attempt in 28:
		var x := randf_range(bounds.position.x + 4.0, bounds.end.x - 4.0)
		var z := randf_range(bounds.position.y + 4.0, bounds.end.y - 4.0)
		var flat := Vector2(x, z)
		var dist := flat.distance_to(Vector2(player.global_position.x, player.global_position.z))
		if dist < MIN_DROP_DISTANCE:
			continue
		var query := PhysicsRayQueryParameters3D.create(
			Vector3(x, 60.0, z), Vector3(x, -2.0, z), 1)
		var hit := space.intersect_ray(query)
		if hit.is_empty():
			continue
		var point: Vector3 = hit.get("position", Vector3.ZERO)
		if point.y > 2.0:
			continue
		if dist > best_dist:
			best_dist = dist
			best = point + Vector3(0, 0.02, 0)
			if dist > 55.0:
				break
	if best_dist < 0.0:
		best.y = 0.2
	return best


func _spawn_crate(pos: Vector3, loot: Array, immediate := false) -> void:
	# 先让运输机飞越投放点上空，过顶时才把箱子放下来。
	# 视觉过场不参与逻辑：箱子内容在调用这一刻就已经定好了。
	# immediate 只给自检用：等飞机进场要多花好几秒，冒烟测试等不起。
	if immediate:
		_release_crate(Vector3(pos.x, maxf(0.2, pos.y), pos.z), loot, false)
		return
	if _flyby != null and is_instance_valid(_flyby):
		return
	_flyby = C130Script.new()
	add_child(_flyby)
	_flyby.finished.connect(_on_flyby_finished)
	var drop_pos := Vector3(pos.x, maxf(0.2, pos.y), pos.z)
	# 回调必须是"绑定到本节点的方法"，不能用 lambda：lambda 会把 self 捕获进去，
	# 飞机要飞十几秒，中途世界重建（换图/换模式）把本节点释放后，回调一触发就会报
	# "Lambda capture at index 0 was freed"。绑定方法的 Callable 在对象释放后
	# is_valid() 直接变 false，C130 那边会跳过，安静收场。
	_flyby.flyover(drop_pos, Callable(self, "_release_crate").bind(drop_pos, loot))


func _on_flyby_finished() -> void:
	_flyby = null


## 机腹释放：箱子从 FALL_START_HEIGHT 处挂伞落下。
func _release_crate(pos: Vector3, loot: Array, from_air := true) -> void:
	var crate := AirdropCrate.new()
	crate.loot = loot
	crate.ground_y = pos.y
	crate.manager = self
	add_child(crate)
	# from_air=false 给自检用：箱子直接贴地出现，不用等十几秒的伞降。
	var start_y: float = pos.y + (FALL_START_HEIGHT if from_air else 0.2)
	crate.global_position = Vector3(pos.x, start_y, pos.z)


## 箱子打开：先散落物品（箱体随后自行删除）。
## 这里不再补烟——落地时已经冒过 15 秒信号烟，开箱再补一团只会让人以为又掉了一箱。
func _on_crate_landed(pos: Vector3, loot: Array) -> void:
	_spawn_loot(pos, loot)
	# 每日任务的箱子模板叫 crate_first（旧名 crates 在每日任务表里已不存在）。
	GameState.daily.report("crate_first", 1, GameState._daily_ctx())


func _spawn_loot(pos: Vector3, loot: Array) -> void:
	var total := maxi(loot.size(), 1)
	for i in loot.size():
		var entry: Dictionary = loot[i]
		var id := String(entry.get("id", ""))
		if id == "":
			continue
		var amount := maxi(1, int(entry.get("count", 1)))
		var angle := TAU * float(i) / float(total) + randf_range(-0.15, 0.15)
		var radius := 0.9 + 0.35 * float(i % 2)
		var p := pos + Vector3(cos(angle) * radius, 0.0, sin(angle) * radius)
		var item = DroppedItemScript.new()
		item.setup(id, _display_name_for(id), amount)
		add_child(item)
		item.global_position = Vector3(p.x, pos.y, p.z)


## 绿色信号烟。落地时冒 LAND_SMOKE_LIFE 秒标出落点，时长由调用方传。
func _spawn_signal_smoke(pos: Vector3, life := SMOKE_LIFE) -> void:
	var smoke := GPUParticles3D.new()
	smoke.amount = 32
	smoke.lifetime = 4.0
	smoke.preprocess = 0.5
	smoke.position = pos + Vector3(0, 0.15, 0)
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3(0, 1, 0)
	pm.spread = 14.0
	pm.initial_velocity_min = 0.9
	pm.initial_velocity_max = 2.0
	pm.gravity = Vector3(0.25, 0.5, 0.0)
	pm.scale_min = 0.6
	pm.scale_max = 1.7
	pm.color = Color(0.26, 0.82, 0.34, 0.9)
	smoke.process_material = pm
	var puff := SphereMesh.new()
	puff.radius = 0.12
	puff.height = 0.24
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.26, 0.82, 0.34, 0.75)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.vertex_color_use_as_albedo = true
	puff.material = mat
	smoke.draw_pass_1 = puff
	smoke.visibility_aabb = AABB(Vector3(-4, -1, -4), Vector3(8, 10, 8))
	add_child(smoke)
	# 必须绑节点方法，不能写 lambda：SceneTreeTimer 不随烟团/管理器一起消失，
	# 而 lambda 会强引用捕获的 smoke——管理器先被释放（换图、重开一局）时，
	# 定时器到点就会报 "Lambda capture at index 0 was freed"。
	# 绑 Callable 后对象一销毁连接自动摘掉，到点静默跳过。
	var timer := get_tree().create_timer(life)
	timer.timeout.connect(smoke.queue_free)


## 空投内容：死亡竞赛里唯一的补给来源，按「时间档」逐级解锁。
##
## 时间档只跟本局已进行时间走（改不了），这是"越往后投越高级"的唯一保证：
##   T1 0–2 分钟：便宜主武器（≤3500）+ 配弹 + 基础瞄具（≤800）+ 轻甲/低端头盔
##                + 基础医疗 + 破片/烟雾 + 基础散装弹
##   T2 2–5 分钟：中价武器 + 4x 瞄具 + 中甲/中端头盔 + IFAK + 闪光 + 小概率进阶弹
##   T3 5 分钟后 ：贵枪（AW50/M249 那一档）+ 6x 高倍镜 + 重甲/高切头盔 + 肾上腺素
##                + 支援标记弹 + 夜视/热像
##
## 「物资价值」只做**档位封顶**（低=最多 T2 / 中·高=最多 T3；高再多一件随机物），
## 所以把价值拉到"高"也不可能在开局两分钟抽到高级货——它只能让后期更强，不能提前。
## 默认值「中」必须能走完 T1→T3，否则前两档永远够不到夜视/贵枪，等于把内容锁死。
##
## calibers: 玩家当前部署的弹种 id 列表（见 deployed_calibers()），空则退回默认口径。
## players: 在场人数，联机时散装弹按人平分（总发数守恒）。
func _roll_loot(calibers: Array = [], players := 1) -> Array:
	var rng := RandomNumberGenerator.new()
	if Net.online():
		# 主机和客户端不需要各自掷骰，客户端直接用主机清单；这里只给主机用。
		rng.seed = Net.world_seed + _wave * 104729 + 17
	else:
		rng.randomize()
	# 权重模式：每投一箱算一小局，权重就是已投箱数 + 1。
	# 权重只做两件事：每 3 箱把时间档顶高一档（不超过开局设置的上限和 T3），
	# 以及让箱子多一件物资。它不能突破时间档的上界，所以不会开局就空投贵枪。
	var weight := _wave + 1
	_wave += 1
	# 价值 1(低) 封顶 T2，2(中)/3(高) 封顶 T3；高再多一件随机物。
	# 封顶只降后期上限，绝不提前解锁——时间档始终是 tier 的上界。
	var value := clampi(int(GameState.supply_value), 1, 3)
	var cap := 3 if value >= 3 else maxi(1, value + 1)
	var tier := mini(cap, mini(3, _time_tier() + int((weight - 1) / 3)))
	var out: Array = []
	# 1) 保底主武器 + 它自己的弹种：空投里最值钱的一件，必须让玩家能马上用。
	var weapon_id := _weapon_loot(rng, tier)
	if weapon_id != "":
		_add_loot(out, weapon_id, 1)
		_add_weapon_ammo(out, weapon_id, tier, players)
	# 2) 保底瞄具：捡到枪就能在背包里换镜，不用等下一箱。
	var optic := _optic_loot(rng, tier)
	if optic != "":
		_add_loot(out, optic, 1)
	# 3) 按玩家现有口径配弹，保证手枪/副武器不断顿。
	var rounds := int(ROUNDS_BY_TIER[clampi(tier - 1, 0, ROUNDS_BY_TIER.size() - 1)])
	for ammo_id in _canonical_calibers(calibers):
		_add_ammo_split(out, String(ammo_id), rounds, players, rng)
	# 4) 时间独占：夜视仪 / 热成像仪，整局各一次，且必须到 T3。
	# 到点必出，不再掷骰：这两件是"后期解锁"的合同，靠运气解锁等于没解锁。
	if tier >= 3:
		if not _nvg_dropped and _elapsed >= NVG_MIN_TIME:
			_nvg_dropped = true
			_add_loot(out, "optic_nvg", 1)
		if not _thermal_dropped and _elapsed >= THERMAL_MIN_TIME:
			_thermal_dropped = true
			_add_loot(out, "optic_thermal", 1)
	# 5) 支援标记包：8 分钟后整局一次，掉 1~2 种标记弹，进投掷栏。
	if tier >= 3 and not _support_pack_rolled and _elapsed >= SUPPORT_PACK_TIME:
		_support_pack_rolled = true
		if rng.randf() < SUPPORT_PACK_CHANCE:
			var pack := _support_marker_loot(rng)
			for id in pack:
				_add_loot(out, String(id), 1)
	# 6) 随机填充：件数由「空投数量」决定，档次越高越多一件，权重每 3 箱再加一件。
	var want := clampi(GameState.supply_count, 1, 8) + (tier - 1) \
			+ (1 if value >= 3 else 0) + int(weight / 3)
	var guard := 0
	while out.size() < want and guard < 240:
		guard += 1
		var roll := rng.randf()
		var id := ""
		var amount := 1
		if roll < 0.14:
			id = _weapon_loot(rng, tier)
			if id != "":
				_add_weapon_ammo(out, id, tier, players)
		elif roll < 0.30:
			id = _attachment_loot(rng, tier)
		elif roll < 0.46:
			id = _armor_loot(rng, tier)
		elif roll < 0.60:
			id = _helmet_loot(rng, tier)
		elif roll < 0.74:
			id = _consumable_loot(rng, tier)
			amount = tier
		elif roll < 0.88:
			id = _throwable_loot(rng, tier)
			amount = tier
		elif roll < 0.92 and tier >= 2 and weight >= 3:
			# 道具 / 部署物：权重到 3（第 3 箱）以后才占 4% 的格子，属于稀罕物。
			id = _gear_loot(rng, tier)
		else:
			id = _ammo_loot(rng, tier)
			amount = 30 * tier
		if id == "":
			continue
		if Items.is_ammo(id):
			_add_ammo_split(out, id, amount, players, rng)
		else:
			_add_loot(out, id, amount)
	# 极端情况下池子被去重耗尽：用弹药补足件数，别让箱子空着。
	while out.size() < want:
		_add_loot(out, DEFAULT_AMMO_ID, 30)
	return out


## 普通模式（清剿/合作）的物资空投：只给弹药和两种初级消耗品。
## 不出枪、不出甲、不出高级药——那些仍靠部署台购买和敌人掉落，
## 空投在这儿只是"打到一半快没弹了"的兜底，不能变成免费装备店。
func _roll_supply_loot(calibers: Array = [], players := 1) -> Array:
	var rng := RandomNumberGenerator.new()
	if Net.online():
		rng.seed = Net.world_seed + supply_drops * 104729 + 23
	else:
		rng.randomize()
	supply_drops += 1
	var out: Array = []
	for ammo_id in _canonical_calibers(calibers):
		_add_ammo_split(out, String(ammo_id), int(ROUNDS_BY_TIER[1]), players, rng)
	# 两种初级消耗品，只从 T1 池里挑：绷带 / 止血粉 / 止痛药 / 夹板 / 能量饮料。
	var pool: Array[String] = ["bandage", "hemostatic", "painkiller", "splint",
			"energy_drink"]
	var picked: Array[String] = []
	while picked.size() < 2 and not pool.is_empty():
		var index := rng.randi_range(0, pool.size() - 1)
		picked.append(pool[index])
		pool.remove_at(index)
	for id in picked:
		_add_loot(out, id, 2)
	# 支援标记弹必出 1 枚：物资增援就是一箱"下一次支援"，
	# 固定带一枚标记弹，玩家开箱就能接着叫炮击/侦察/空投，不用等 8 分钟碰运气。
	# 死亡竞赛/常规空投走 _roll_loot()，不经过这里，别再给它加保底。
	var marker := _support_marker_loot(rng)
	if not marker.is_empty():
		_add_loot(out, String(marker[0]), 1)
	return out


## 口径去重保序：同一口径不要拆成两堆，否则平分基数就算错了。
func _canonical_calibers(calibers: Array) -> Array:
	var picks: Array = []
	for raw in calibers:
		var ammo_id := Items.canonical_ammo_id(String(raw))
		if ammo_id == "" or not Items.is_ammo(ammo_id):
			continue
		if not picks.has(ammo_id):
			picks.append(ammo_id)
	if picks.is_empty():
		picks.append(DEFAULT_AMMO_ID)
	return picks


## 把枪的专属弹种塞进同一份空投清单，数量按物资价值给 2~4 个弹匣。
func _add_weapon_ammo(out: Array, weapon_id: String, tier: int, players := 1) -> void:
	var def = WeaponDefs.by_id(weapon_id)
	if def == null:
		return
	var ammo_id := Items.canonical_ammo_id(String(def.ammo_id))
	if ammo_id == "":
		return
	_add_ammo_split(out, ammo_id, maxi(def.mag_size, 8) * (tier + 1), players,
		RandomNumberGenerator.new())


## 固定解锁节奏：0~2 分钟低档，2~5 分钟中档，5 分钟后高档。
func _time_tier() -> int:
	if _elapsed < 120.0:
		return 1
	if _elapsed < 300.0:
		return 2
	return 3


func _add_loot(out: Array, id: String, amount: int) -> void:
	if id == "" or amount <= 0:
		return
	for entry: Dictionary in out:
		if String(entry.get("id", "")) == id:
			entry["count"] = int(entry.get("count", 1)) + amount
			return
	out.append({"id": id, "count": amount})


## 玩家当前部署的武器弹种（去重）。Support 的呼叫补给也用它，保证箱里配得上口径。
func deployed_calibers() -> Array:
	var out: Array = []
	for wid in GameState.deployed_weapon_ids:
		var def = WeaponDefs.by_id(String(wid))
		if def == null:
			continue
		var ammo_id := Items.canonical_ammo_id(String(def.ammo_id))
		if ammo_id != "" and not out.has(ammo_id):
			out.append(ammo_id)
	return out


## 联机在场人数（含自己）。单机恒为 1。
func online_player_count() -> int:
	if not Net.online():
		return 1
	return 1 + multiplayer.get_peers().size()


## 散装弹按人数平分，总发数守恒：除不尽的余数整发分给随机一个人，
## 不会出现「4 人局每人 7 发还剩 2 发凭空消失」。
func _add_ammo_split(out: Array, ammo_id: String, rounds: int, players: int,
		rng: RandomNumberGenerator) -> void:
	var n := maxi(1, players)
	if n == 1 or rounds < n:
		_add_loot(out, ammo_id, rounds)
		return
	var base := rounds / n
	var remainder := rounds - base * n
	var lucky := rng.randi_range(0, n - 1) if rng != null else 0
	for i in n:
		var share := base + (remainder if i == lucky else 0)
		if share > 0:
			# 直接 append，不走 _add_loot 的同类合并：合并会把 n 堆又拼成 1 堆，
			# 平分就白做了（箱子落地后是散落的独立小堆）。
			out.append({"id": ammo_id, "count": share})


## 空投武器的三个池子。只出主武器（slot == "large"）：手枪当空投大奖太寒酸；
## 并且有 1500 的价格下限——免费/廉价手枪本来就在玩家身上，不需要空投再给。
##   1 档 ≤ WEAPON_CHEAP_MAX(3500)：MP5 / MP7 / UMP45 / M4A1 / AK-74
##   2 档 ≤ WEAPON_MID_MAX(5000)  ：G36C / SCAR-L / M110 / HK416 / SVD / AKM
##   3 档 以上                    ：Benelli M4 / RPK / MK14 / FAL / M249 / AW50
func _weapon_loot(rng: RandomNumberGenerator, tier: int) -> String:
	var cheap: Array[String] = []
	var mid: Array[String] = []
	var high: Array[String] = []
	for def in WeaponDefs.all():
		var id := String(def.id)
		if String(def.slot) != "large":
			continue
		var price := int(def.price)
		if price < 1500:
			continue
		if price <= WEAPON_CHEAP_MAX:
			cheap.append(id)
		elif price <= WEAPON_MID_MAX:
			mid.append(id)
		else:
			high.append(id)
	var pool: Array[String] = []
	match tier:
		1:
			pool = cheap if not cheap.is_empty() else mid
		2:
			pool = mid if not mid.is_empty() else high
		_:
			pool = high if not high.is_empty() else mid
	if pool.is_empty():
		return ""
	return pool[rng.randi_range(0, pool.size() - 1)]


func _attachment_loot(rng: RandomNumberGenerator, tier: int) -> String:
	var low: Array[String] = []
	var high: Array[String] = []
	for a: Dictionary in Items.all_attachments():
		var id := String(a.get("id", ""))
		var price := int(a.get("price", 0))
		if id == "none" or price <= 0:
			continue
		# 瞄具由每箱的固定保底提供，随机配件位不再重复出镜。
		if String(a.get("slot", "")) == "optic":
			continue
		if price <= 700:
			low.append(id)
		else:
			high.append(id)
	var pool: Array[String] = high if tier >= 3 and not high.is_empty() else low
	if pool.is_empty():
		pool = high
	if pool.is_empty():
		return ""
	return pool[rng.randi_range(0, pool.size() - 1)]


## 空投保底瞄具：低档只出红点/全息，中档开始出 4x，5 分钟后才可能出 6x。
func _optic_loot(rng: RandomNumberGenerator, tier: int) -> String:
	var pool: Array[String] = []
	for a: Dictionary in Items.optics():
		var id := String(a.get("id", ""))
		var price := int(a.get("price", 0))
		if price <= 0:
			continue
		if tier <= 1 and price > 800:
			continue
		if tier == 2 and price > 1100:
			continue
		pool.append(id)
	if pool.is_empty():
		for a: Dictionary in Items.optics():
			if int(a.get("price", 0)) > 0:
				pool.append(String(a.get("id", "")))
	if pool.is_empty():
		return ""
	return pool[rng.randi_range(0, pool.size() - 1)]


func _armor_loot(_rng: RandomNumberGenerator, tier: int) -> String:
	match tier:
		1:
			return "carrier_light"
		2:
			return "carrier_assault"
		_:
			return "carrier_heavy"


func _helmet_loot(rng: RandomNumberGenerator, tier: int) -> String:
	var roll := rng.randf()
	if roll < 0.16:
		var headset_bounds := [0, 700]
		if tier == 2:
			headset_bounds = [600, 2000]
		elif tier >= 3:
			headset_bounds = [1500, 99999]
		return _pick_price_tier(rng, Items.headset_ids(), headset_bounds)
	if roll < 0.34:
		var mask_bounds := [0, 800]
		if tier == 2:
			mask_bounds = [600, 1800]
		elif tier >= 3:
			mask_bounds = [1500, 99999]
		return _pick_price_tier(rng, Items.mask_ids(), mask_bounds)
	var helmet_bounds := [200, 1500]
	if tier == 2:
		helmet_bounds = [900, 2800]
	elif tier >= 3:
		helmet_bounds = [2200, 99999]
	return _pick_price_tier(rng, Items.helmet_ids(), helmet_bounds)


## 在 id 列表里按价格区间挑一个。价格 0 的"无"默认排除。
func _pick_price_tier(rng: RandomNumberGenerator, ids: Array[String], bounds: Array) -> String:
	var lo := int(bounds[0])
	var hi := int(bounds[1])
	var pool: Array[String] = []
	for id in ids:
		if id.ends_with("_none"):
			continue
		var price := int(Items.helmet_def(id).get("price",
			Items.mask_def(id).get("price",
			Items.headset_def(id).get("price", 0))))
		if price >= lo and price <= hi:
			pool.append(id)
	if pool.is_empty():
		for id in ids:
			if not id.ends_with("_none"):
				pool.append(id)
	if pool.is_empty():
		return ""
	return pool[rng.randi_range(0, pool.size() - 1)]


func _consumable_loot(rng: RandomNumberGenerator, tier: int) -> String:
	var pool: Array[String] = ["bandage", "hemostatic", "painkiller", "splint",
			"energy_drink"]
	if tier >= 2:
		pool.append("medkit")
	if tier >= 3:
		pool.append("adrenaline")
	return pool[rng.randi_range(0, pool.size() - 1)]


func _throwable_loot(rng: RandomNumberGenerator, tier: int) -> String:
	var pool: Array[String] = ["grenade", "smoke"]
	if tier >= 2:
		pool.append("flash")
	return pool[rng.randi_range(0, pool.size() - 1)]


## 道具 / 部署物：只有"物资权重"起来之后才会小概率出现在空投里。
## 低权重先给便宜的三件（钳子/测距仪/地雷），T3 才可能出盾牌/铁丝网/摄像头。
func _gear_loot(rng: RandomNumberGenerator, tier: int) -> String:
	var pool: Array[String] = ["bolt_cutter", "laser_rangefinder", "ap_mine"]
	if tier >= 3:
		pool.append_array(["ballistic_shield", "wire_obstacle", "security_camera"])
	return pool[rng.randi_range(0, pool.size() - 1)]


## 支援标记包：从七种标记弹里挑 1~2 种（去重）。只有 T3 + 8 分钟后才可能掷到。
func _support_marker_loot(rng: RandomNumberGenerator) -> Array:
	var pool: Array = ["marker_smoke", "marker_ir", "marker_supply", "marker_heli",
		"marker_ir_recon", "marker_jammer", "marker_chaff"]
	var picks: Array = []
	var want := rng.randi_range(1, 2)
	while picks.size() < want and not pool.is_empty():
		var index := rng.randi_range(0, pool.size() - 1)
		picks.append(String(pool[index]))
		pool.remove_at(index)
	return picks


func _ammo_loot(rng: RandomNumberGenerator, tier: int) -> String:
	# 只从真实弹种表抽取；按穿甲/伤害把弹种分成基础和进阶两档，
	# 进阶弹（M855A1/BP/M995 等）会在 2/3 档以额外概率直接出现。
	var pool: Array[String] = []
	var advanced_pool: Array[String] = []
	for a: Dictionary in Items.AMMO_DEFS:
		var id := String(a.get("id", ""))
		if id == "":
			continue
		var pen := float(a.get("armor_pen", 0.0))
		var dmg := float(a.get("damage_mult", 1.0))
		var advanced := pen >= 0.30 or dmg >= 1.2
		var basic := pen <= 0.10 and dmg <= 1.05
		if advanced:
			advanced_pool.append(id)
		if tier == 1 and basic:
			pool.append(id)
		elif tier == 2 and not advanced:
			pool.append(id)
		elif tier >= 3:
			pool.append(id)
	if tier >= 2 and not advanced_pool.is_empty() \
			and rng.randf() < (0.35 if tier >= 3 else 0.2):
		return advanced_pool[rng.randi_range(0, advanced_pool.size() - 1)]
	if pool.is_empty():
		pool.append("ammo_9mm_fmj")
	return pool[rng.randi_range(0, pool.size() - 1)]


## 物品显示名：箱子浮标和背包中的中文名来自同一批定义。
func _display_name_for(id: String) -> String:
	if id == "optic_nvg":
		return "夜视仪"
	if id == "optic_thermal":
		return "热成像仪"
	if GearDefs.is_equipment(id) or GearDefs.is_deployable(id):
		return GearDefs.display_name(id)
	var weapon = WeaponDefs.by_id(id)
	if weapon != null:
		return weapon.display_name
	for table: Dictionary in [Items.helmet_def(id), Items.mask_def(id),
			Items.headset_def(id), Items.armor_carrier(id), Items.rig(id),
			Items.attachment(id), Items.consumable(id), Items.ammo(id)]:
		if not table.is_empty():
			return String(table.get("name", id))
	return id


## 空投箱：箱体 + 蓝色顶盖，下落时挂伞。落地后停在原地等着被打开，
## 玩家进入 OPEN_RANGE 并按住 F 累计 OPEN_TIME 秒才摊开物资；松手或走开进度清零。
class AirdropCrate:
	extends Node3D

	var loot: Array = []
	var ground_y := 0.0
	var manager: Node
	var _phase := 0
	var _fall_speed := 0.0
	var _hold := 0.0
	var _parachute: Node3D
	var _bar_bg: MeshInstance3D
	var _bar_fill: MeshInstance3D
	## 进度条按 1.1 米宽做，填充条靠缩放和位移表示百分比。
	var _bar_width := 1.1
	## 落地信号烟持续 15 秒：整箱物资躺在地上的这段时间足够玩家找过来。
	const LAND_SMOKE_LIFE := 15.0

	func _ready() -> void:
		_build()

	func _build() -> void:
		var body := MeshInstance3D.new()
		var body_mesh := BoxMesh.new()
		body_mesh.size = Vector3(1.3, 1.0, 1.3)
		body.mesh = body_mesh
		var wood := StandardMaterial3D.new()
		wood.albedo_color = Color(0.16, 0.34, 0.18)
		wood.roughness = 0.9
		wood.disable_ambient_light = true
		body.material_override = wood
		body.position = Vector3(0, 0.5, 0)
		add_child(body)

		var top := MeshInstance3D.new()
		var top_mesh := BoxMesh.new()
		top_mesh.size = Vector3(1.36, 0.12, 1.36)
		top.mesh = top_mesh
		var blue := StandardMaterial3D.new()
		blue.albedo_color = Color(0.34, 0.66, 0.36)
		blue.roughness = 0.55
		blue.disable_ambient_light = true
		top.material_override = blue
		top.position = Vector3(0, 1.06, 0)
		add_child(top)

		_build_parachute()
		_build_open_bar()
		_build_collision()

	## 箱子要有实体：能挡人、能踩，不然玩家会直接走进箱子里。
	func _build_collision() -> void:
		var body := StaticBody3D.new()
		body.name = "CrateBody"
		body.collision_layer = 1
		body.collision_mask = 0
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(1.5, 1.35, 1.5)
		shape.shape = box
		shape.position = Vector3(0, 0.67, 0)
		body.add_child(shape)
		add_child(body)

	## 落地烟：直接复用开箱后那股绿色信号烟，冒 LAND_SMOKE_LIFE 秒标出落点。
	## 原来是一小团灰色扬尘，两秒就散，玩家从两百米外根本看不出箱子落在哪。
	func _land_smoke() -> void:
		if manager != null and is_instance_valid(manager) and manager.has_method("_spawn_signal_smoke"):
			manager._spawn_signal_smoke(global_position, LAND_SMOKE_LIFE)

	## 伞：一个倒扣的锥形伞盖 + 四角伞绳，落地就收起来。
	func _build_parachute() -> void:
		_parachute = Node3D.new()
		_parachute.position = Vector3(0, 2.85, 0)
		add_child(_parachute)
		var cloth := StandardMaterial3D.new()
		cloth.albedo_color = Color(0.82, 0.80, 0.70)
		cloth.metallic = 0.0
		cloth.roughness = 0.95
		cloth.cull_mode = BaseMaterial3D.CULL_DISABLED

		var canopy := MeshInstance3D.new()
		var canopy_mesh := CylinderMesh.new()
		canopy_mesh.top_radius = 0.32
		canopy_mesh.bottom_radius = 2.3
		canopy_mesh.height = 1.4
		canopy_mesh.radial_segments = 10
		canopy_mesh.rings = 1
		canopy.mesh = canopy_mesh
		canopy.material_override = cloth
		_parachute.add_child(canopy)

		# 四角伞绳：从箱顶拉到伞沿，位置固定就够看清。
		var rope_mat := StandardMaterial3D.new()
		rope_mat.albedo_color = Color(0.42, 0.42, 0.38)
		rope_mat.roughness = 0.9
		rope_mat.disable_ambient_light = true
		for corner in [Vector3(-0.62, 0, -0.62), Vector3(0.62, 0, -0.62),
				Vector3(-0.62, 0, 0.62), Vector3(0.62, 0, 0.62)]:
			var rope := MeshInstance3D.new()
			var rope_mesh := BoxMesh.new()
			rope_mesh.size = Vector3(0.03, 1.85, 0.03)
			rope.mesh = rope_mesh
			rope.material_override = rope_mat
			rope.position = Vector3(corner.x, -1.35, corner.z)
			_parachute.add_child(rope)

	## 开箱进度条：箱子顶上一条细横条，没有任何文字。
	func _build_open_bar() -> void:
		var bg := MeshInstance3D.new()
		var bg_mesh := BoxMesh.new()
		bg_mesh.size = Vector3(_bar_width + 0.06, 0.09, 0.02)
		bg.mesh = bg_mesh
		var bg_mat := StandardMaterial3D.new()
		bg_mat.albedo_color = Color(0.05, 0.05, 0.05)
		bg_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		bg.material_override = bg_mat
		bg.position = Vector3(0, 1.42, 0)
		bg.visible = false
		add_child(bg)
		_bar_bg = bg

		var fill := MeshInstance3D.new()
		var fill_mesh := BoxMesh.new()
		fill_mesh.size = Vector3(_bar_width, 0.06, 0.025)
		fill.mesh = fill_mesh
		var fill_mat := StandardMaterial3D.new()
		fill_mat.albedo_color = Color(0.95, 0.72, 0.25)
		fill_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fill.material_override = fill_mat
		# 填充条压在背景条前面（z 更正，朝相机一侧），否则会被背景整个盖住。
		fill.position = Vector3(-_bar_width * 0.5, 1.42, 0.02)
		fill.visible = false
		add_child(fill)
		_bar_fill = fill

	func _process(delta: float) -> void:
		if _phase == 0:
			_fall_speed = minf(_fall_speed + FALL_ACCEL * delta, FALL_MAX_SPEED)
			global_position.y -= _fall_speed * delta
			if global_position.y <= ground_y:
				global_position.y = ground_y
				_phase = 1
				if _parachute != null:
					_parachute.visible = false
				_land_smoke()
			return
		if _phase == 2:
			return
		_tick_open(delta)

	func _tick_open(delta: float) -> void:
		var p: Node3D = null
		if manager != null and is_instance_valid(manager):
			p = manager.get("player")
		# manager 没拿到玩家时兜底：不然进度条永远不出现，F 也永远按不动。
		if p == null or not is_instance_valid(p):
			p = get_tree().get_first_node_in_group("player") as Node3D
		var near := false
		if p != null and is_instance_valid(p):
			var flat := Vector2(p.global_position.x - global_position.x,
					p.global_position.z - global_position.z).length()
			near = flat <= OPEN_RANGE and absf(p.global_position.y - global_position.y) <= 2.2
		_bar_bg.visible = near
		_bar_fill.visible = near
		if not near:
			# 走出范围进度清零，不跨次继承。
			_hold = 0.0
			_update_bar()
			return
		# 只有真的按住 F 拆箱才减速。原来这行写在 F 判定外面，
		# 玩家从箱子旁跑过去也会被拽慢，像被吸住。
		if Input.is_action_pressed("interact"):
			_hold += delta
			p.set("crate_speed_mult", OPEN_SPEED_MULT)
		else:
			_hold = 0.0
		_update_bar()
		if _hold >= OPEN_TIME:
			_phase = 2
			_hold = 0.0
			_bar_bg.visible = false
			_bar_fill.visible = false
			if manager != null and is_instance_valid(manager):
				manager._on_crate_landed(global_position, loot)
			queue_free()

	func _update_bar() -> void:
		var t := clampf(_hold / OPEN_TIME, 0.0, 1.0)
		_bar_fill.scale.x = maxf(t, 0.001)
		_bar_fill.position.x = -_bar_width * 0.5 + _bar_width * t * 0.5
