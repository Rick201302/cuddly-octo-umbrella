extends Node3D

## 入口：搭环境、生成关卡、放置玩家与敌人小队、挂 HUD。

# 用 preload 而不是全局类名：新脚本还没进编辑器类缓存时，headless 也能直接加载。
const NetRuntimeScript := preload("res://scripts/net/net_runtime.gd")
const RuinedCityBuilderScript := preload("res://scripts/game/ruined_city_builder.gd")
const TrainingRangeBuilderScript := preload("res://scripts/game/training_range_builder.gd")
const BoundaryGuardScript := preload("res://scripts/game/boundary_guard.gd")
const AirdropManagerScript := preload("res://scripts/game/airdrop_manager.gd")
const DroppedItemScript := preload("res://scripts/items/dropped_item.gd")
const TutorialLayerScript := preload("res://scripts/ui/tutorial.gd")
const MissionDirectorScript := preload("res://scripts/game/mission_director.gd")
const EncounterDirectorScript := preload("res://scripts/game/encounter_director.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const TerminalOverlayScript := preload("res://scripts/ui/terminal_overlay.gd")
## 远郊长街的预设名（assets/maps/presets/远郊长街.json，tools/gen_presets.py 生成）。
const LONGSTREET_PRESET := "远郊长街"
const TerminalPropScript := preload("res://scripts/game/terminal_prop.gd")

var level: LevelBuilder
var player: Player
var squad: Squad
var hud: Hud
## 任务行动导演；默认空闲，只有 GameState.mission_op 为真且模式允许时才启动。
var mission_director: Node
## 遭遇战导演；只订阅任务导演信号，不反向调用。
var encounter_director: Node
# 昼夜切换要改这些节点的属性，_setup_environment 里保存引用。
var _world_env: WorldEnvironment
var _sky_mat: ProceduralSkyMaterial
var _sun: DirectionalLight3D
## 联机运行时（只有 Net.online() 时才创建）。
var net_runtime: Node
## PVP：不生成敌人小队，部署后把玩家放到所选出生点。
var _pvp := false
## 训练场：平坦射击区 + 钢靶，无敌人、不收费、不弹教程。
var _training := false
# 训练场是无限资金，离开时把设备解锁与余额还原，避免在靶场里白嫖永久设备。
var _training_devices: Dictionary = {}
var _training_credits := 0
var _training_equipped := ""
var _training_optic := ""
## 死亡竞赛：有少量敌人，同时玩家互相为敌。
var _deathmatch := false
## 玩家之间是否互相造成伤害（PVP/死亡竞赛）。
var _player_vs_player := false
## 当前模式是否生成敌人（合作/死亡竞赛）。
var _has_enemies := true
var _built_map_size := ""
var _built_enemy_count := -999
var _dm_respawn_timer := -1.0
## 死亡竞赛空投调度器；部署完成后才启动计时。
## 不写 AirdropManager 类型：新脚本首次编译前编辑器类缓存里还没有该类名。
var airdrop: Node
## 新手教程层：单机首次部署时创建，完成或跳过后自毁。
var tutorial: Node
## 本局是否是教程局：不生成敌人、不扣部署费，教程结束直接回大厅。
var _tutorial_pending := false
## 夜视/热成像是否正把环境强制成白天，用于只在实际切换时重设环境。
var _optic_day_applied := false
## 昼夜更替：任务时段选 cycle 时每 10 分钟切一次，过渡期间黑屏并冻结全场。
const TIME_CYCLE_SECONDS := 600.0
const TIME_FADE_IN := 0.6
const TIME_BLACK_HOLD := 0.35
const TIME_FADE_OUT := 0.7
var _cycle_left := 0.0
var _cycle_active := false
var _time_transition_active := false
## 对局已分出胜负，停止重生与再次判定。
var _match_over := false

# 已计奖的敌人 instance id，保证同一名敌人只结算一次击杀奖励。
var _counted_kills: Dictionary = {}
# 每日任务「狂暴下存活」：本段连续存活秒数与上次上报值；倒地/阵亡会把这一段清零。
var _boss_survive_acc := 0.0
var _boss_survive_sent := -1
# 每日任务「打断二阶段召唤」：Boss 累计打断次数，用来在打断成功时弹一次横幅。
var _boss_interrupt_seen := -1
# 一局只能结算一次：阵亡后即使小队随后清空也不再重复结算。
var _settled := false
## 关卡/小队是否已就绪：headless 首次部署发生在 _ready 的 await 之前。
var _world_ready := false
## 任务行动启动请求曾因世界未就绪被推迟，等 _world_ready 后补发。
var _mission_begin_pending := false


func _ready() -> void:
	var online := Net.online()
	# PVP 只在联机时成立：没有敌人小队，双方玩家互相为敌。
	_pvp = online and Net.game_mode == "pvp"
	# 死亡竞赛既能在联机房间里成立，也能单人对 AI 开局（大厅「单人死斗」）。
	_deathmatch = GameState.is_deathmatch()
	# 训练场只在单机成立：联机时不认这个标志，避免两端地图不一致。
	_training = GameState.training_range and not online
	if _training:
		_training_devices = GameState.owned_devices.duplicate(true)
		_training_credits = GameState.credits
		_training_equipped = GameState.equipped_device
		_training_optic = GameState.optic_device
	_player_vs_player = _pvp or _deathmatch
	# PVP 默认纯玩家对抗（0 敌人），死亡竞赛默认少量敌人；在第一次建图前就定好，
	# 避免部署台确认时因为 -1 -> 0/4 的默认值多做一次全图重建。
	if _pvp and GameState.enemy_count_override < 0:
		GameState.enemy_count_override = 0
	if _deathmatch and GameState.enemy_count_override < 0:
		GameState.enemy_count_override = 4
	_has_enemies = GameState.enemy_count_override != 0 and not _training
	# 第一次单人进入且没看过教程：这一局不生成敌人，教程结束后直接回大厅。
	_tutorial_pending = not online and not _player_vs_player and not _deathmatch \
		and not _training and DisplayServer.get_name() != "headless" \
		and not TutorialLayerScript.has_seen()
	if _tutorial_pending:
		_has_enemies = false
	# PVP/死亡竞赛/训练场资金无限；联机设置由主机广播，单机恢复普通经济。
	GameState.infinite_funds = _player_vs_player or _training
	Net.scores_changed.connect(_check_win_condition)
	Net.death_loot_spawned.connect(_on_death_loot_spawned)
	if online:
		Net.world_params_changed.connect(_on_world_params_changed)
		Net.match_over.connect(_on_match_over)
	# 没手动选出生点时先把多人分到两端：主机南端，客户端北端。
	if _player_vs_player and not GameState.pvp_spawn_chosen:
		if _deathmatch:
			# 死亡竞赛：同端随机，但主机和客户端分处两端，天然相隔一百多米。
			var rng := RandomNumberGenerator.new()
			rng.seed = Net.world_seed + Net.player_slot * 7919
			var side := 0 if Net.player_slot == 0 else 3
			GameState.pvp_spawn_index = side + rng.randi_range(0, 2)
		else:
			GameState.pvp_spawn_index = 0 if Net.player_slot == 0 \
				else mini(3 + Net.player_slot - 1, 5)
	if online:
		# 联机时地图与敌人构成由主机决定：同种子、同派系才能按下标同步。
		GameState.faction_id = Net.world_faction
		GameState.night_mode = Net.world_night
		GameState.map_id = Net.world_map_id
		GameState.map_size = Net.world_map_size
		if Net.world_enemy_count >= 0:
			GameState.enemy_count_override = Net.world_enemy_count
		GameState.win_kill_gap = Net.world_win_gap
		GameState.respawn_time = Net.world_respawn
		LevelBuilder.forced_seed = Net.world_seed
		GameState.time_mode = Net.world_time_mode \
			if Net.world_time_mode in GameState.TIME_MODES else "day"
		Net.night_changed.connect(_on_network_night_changed)
		Net.time_mode_changed.connect(_on_network_time_mode_changed)
		Net.time_transition_started.connect(_on_network_time_transition_started)
	# 死亡竞赛保留"昼夜轮换"的传统：默认 cycle，玩家可在部署台改成固定白天/夜晚。
	if _deathmatch and (not online or multiplayer.is_server()):
		GameState.set_time_mode("cycle")
		if online:
			Net.world_time_mode = GameState.time_mode
			Net.world_night = GameState.night_mode
	# 主机下发的敌人数可能覆盖本地默认值，建图前重新算一次是否生成敌人。
	_has_enemies = GameState.enemy_count_override != 0 and not _training
	# 冒烟/自动测试跑在 headless 下，不读本地存档，避免测试状态被玩家进度覆盖。
	# 联机对局同样不读档：队友的存档不能覆盖本机的单机进度。
	if not online and DisplayServer.get_name() != "headless" and not GameState.skip_save_load:
		SaveSystem.load()
	GameState.begin_mission()

	_setup_environment()

	level = _make_level()
	level.name = "Level"
	add_child(level)
	level.build()
	_built_map_size = _district_fingerprint()
	_built_enemy_count = GameState.enemy_count_override

	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.global_position = level.player_spawn
	# 训练场需要玩家实例来接开火统计，建好后回调一次。
	if _training and level.has_method("attach_player"):
		level.attach_player(player)
	if online and not _player_vs_player:
		# 主机分配的固定 0..3 槽位，避免随机 peer id 取模后两人叠在同一点。
		player.global_position += Vector3((float(Net.player_slot) - 1.5) * 1.5, 0.0, 0.0)
	# PVP 的出生点由部署台选择，等 _on_deployed() 再传送。
	player.died.connect(_on_player_died)

	squad = Squad.new()
	squad.name = "Squad"
	add_child(squad)
	squad.setup(level, player)
	squad.cleared.connect(_on_squad_cleared)
	squad.boss_killed.connect(_on_boss_killed)

	if _deathmatch:
		airdrop = AirdropManagerScript.new()
		airdrop.name = "Airdrop"
		add_child(airdrop)
		airdrop.setup(player, level)

	hud = Hud.new()
	hud.name = "HUD"
	add_child(hud)
	hud.bind(player, squad)

	# 终端层（Darkport）：全屏假画中画，走近机柜按 F 打开、ESC 退出。
	var terminal := TerminalOverlayScript.new()
	terminal.name = "TerminalOverlay"
	add_child(terminal)
	terminal.setup(player, hud)
	_place_dev_terminal(terminal)

	# 越界守卫要在部署台之前挂好：部署完成那一刻边界规则就该生效。
	var boundary_guard := BoundaryGuardScript.new()
	boundary_guard.name = "BoundaryGuard"
	add_child(boundary_guard)
	boundary_guard.setup(player, level, hud)

	# 导演必须在 DeployScreen 之前挂好：headless 下 deploy.setup() 会同步部署，
	# 可能立刻触发 _rebuild_world() 并需要重绑导演。
	mission_director = MissionDirectorScript.new()
	mission_director.name = "MissionDirector"
	add_child(mission_director)
	mission_director.setup(level, player, squad, hud)
	# 任务行动成功（撤离）由导演回报，走同一条结算链路，并带上撤离时间奖励。
	# 失败不在这里处理：阵亡走 _on_player_died → _settle(false)，reset() 也发 false。
	mission_director.connect("mission_ended", _on_mission_ended)

	encounter_director = EncounterDirectorScript.new()
	encounter_director.name = "EncounterDirector"
	add_child(encounter_director)
	encounter_director.setup(level, player, squad, mission_director)

	var pause_menu := PauseMenu.new()
	pause_menu.name = "PauseMenu"
	add_child(pause_menu)

	var deploy := DeployScreen.new()
	deploy.name = "DeployScreen"
	add_child(deploy)
	# headless 下 setup() 会立刻部署并发出信号，必须先接再调用。
	deploy.deployed.connect(_on_deployed)
	deploy.setup(player)

	var test_mode := TestMode.new()
	test_mode.name = "TestMode"
	add_child(test_mode)
	test_mode.setup(player, squad)

	# 导航烘焙完成后 AI 才能寻路，这里等一帧再启动。
	await get_tree().process_frame
	# 纯 PVP 不生成敌人；合作与死亡竞赛都要激活小队。
	if _has_enemies and not _tutorial_pending:
		squad.activate()
	if Net.online():
		_setup_net()
	_world_ready = true
	_maybe_begin_mission()


## 开发用终端：贴着出生点摆一台机柜，先验证「走近 → F → 敲命令 → ESC」这条链路。
## P2 会改成随任务目标点生成，并且只在单人模式下出现。
func _place_dev_terminal(terminal: Node) -> void:
	if level == null or player == null:
		return
	var prop = TerminalPropScript.new()
	prop.name = "DevTerminal"
	prop.setup("中继终端 relay-01")
	level.add_child(prop)
	prop.global_position = level.player_spawn + Vector3(2.4, 0.0, 1.8)
	prop.bind(player, terminal)


## 联机装配：给敌人编下标、冻结客户端 AI、挂状态同步。
## 必须在 squad.activate() 之后，敌人列表才和主机一致。
func _setup_net() -> void:
	for i in squad.enemies.size():
		squad.enemies[i].net_index = i
	if Net.is_client():
		# 客户端敌人不跑 AI，只接受主机 RPC 的位置和死亡表现；
		# take_hit 的 RPC 与 _net_die 不依赖 _process/_physics_process，仍然可用。
		squad.set_process(false)
		squad.set_physics_process(false)
		for enemy in squad.enemies:
			if is_instance_valid(enemy):
				enemy.set_process(false)
				enemy.set_physics_process(false)
	# 重建关卡后小队节点会换新，NetRuntime 要重新绑定；只有第一次才创建节点。
	if net_runtime == null or not is_instance_valid(net_runtime):
		net_runtime = NetRuntimeScript.new()
		net_runtime.name = "NetRuntime"
		add_child(net_runtime)
	net_runtime.setup(self, player, squad)


## 光照预设：太阳/天光的物理量集中在这里，_setup_environment 与 apply_time_of_day 只做搬运，
## 避免白天改一处、夜里漏一处，两个时段变成两套逻辑。
## 太阳角径 0.6°（真实值 0.53°）：投影边缘有半影，而不是贴图一样的硬切边。
const SUN_ANGULAR_DISTANCE := 0.6
const SUN_ROTATION_DAY := Vector3(-26, -52, 0)
const SUN_ROTATION_NIGHT := Vector3(-32, 128, 0)
const SUN_ENERGY_DAY := 1.9
const SUN_ENERGY_NIGHT := 0.5
## 日光偏暖、月光偏冷：明暗两侧出现冷暖分离，是真实日光最关键的一条，比堆亮度更像照片。
const SUN_COLOR_DAY := Color(1.0, 0.94, 0.86)
const SUN_COLOR_NIGHT := Color(0.52, 0.62, 0.95)
## 天光能量：白天完全由天空亮度决定（1.15），夜里改用一个常量色当月光补光（0.75）。
## 这是「阴影里有多黑」的唯一旋钮——之前 0.9 把阴影洗得和受光面一样亮，物体像贴在地上。
const SKY_AMBIENT_DAY := 1.15
const SKY_AMBIENT_NIGHT := 0.75
const EXPOSURE_DAY := 1.12
const EXPOSURE_NIGHT := 1.4


func _setup_environment() -> void:
	_world_env = WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	_sky_mat = ProceduralSkyMaterial.new()
	# 天顶深、靠近地平线亮：真实天空的亮度不是等梯度，曲线压平会让整个半球灰成一片。
	_sky_mat.sky_curve = 0.11
	_sky_mat.ground_curve = 0.04
	# 天空配色按真实日光取：天顶是饱和度较高的蓝，地平线是带着阳光的暖白。
	# 以前用引擎默认的灰蓝，整幅画面像"阴天棚拍"，是最大的廉价感来源之一。
	_sky_mat.sky_top_color = Color(0.20, 0.40, 0.72)
	_sky_mat.sky_horizon_color = Color(0.74, 0.80, 0.88)
	_sky_mat.ground_horizon_color = Color(0.56, 0.54, 0.50)
	_sky_mat.ground_bottom_color = Color(0.22, 0.21, 0.20)
	# 太阳盘收紧：默认 30° 是一大团糊光，12° 光晕 + 0.6° 角径才像真太阳。
	_sky_mat.sun_angle_max = 12.0
	_sky_mat.sun_curve = 0.12
	sky.sky_material = _sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.fog_enabled = true
	# 雾色跟地平线同色：远处街区"退进天空"，而不是糊一层独立的灰。
	env.fog_light_color = Color(0.72, 0.78, 0.86)
	env.fog_density = 0.006
	# 空气透视：雾色跟地平线同色，远处街区"退进天空"，而不是糊一层独立的灰。
	env.fog_aerial_perspective = 0.35
	# 不做高度雾：贴地那层会把近处路面洗成一片奶白，实测噪点就在 10 米内。
	env.fog_height = 10.0
	env.fog_height_density = 0.0
	env.volumetric_fog_enabled = true
	env.volumetric_fog_length = 120.0
	env.volumetric_fog_anisotropy = 0.7
	env.volumetric_fog_albedo = Color(0.92, 0.93, 0.95)
	env.volumetric_fog_sky_affect = 0.6

	# 色调映射：AgX 高光卷到白而不是像 ACES 那样整片去饱和，天空和金属才不发灰。
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.ssao_enabled = true
	# 半径收到 1.2m：真实接触阴影只出现在墙角、箱底 1 米内，1.7m 会把整条街压暗。
	env.ssao_radius = 1.2
	env.ssao_intensity = 2.0
	env.ssao_power = 1.6
	env.ssao_detail = 0.6
	# 不做屏幕空间间接光（SSIL）：实测收益不到 1/255，却吃掉约三成帧率，划不来。
	env.ssr_enabled = true
	env.ssr_max_steps = 64
	env.ssr_fade_in = 0.1
	env.ssr_fade_out = 1.2
	# 辉光只作用于真正的 HDR 光源（枪口焰、灯头），阈值抬到 1.15 后路面高光不再整片发亮。
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_bloom = 0.05
	env.glow_hdr_threshold = 1.15
	env.glow_hdr_scale = 1.8
	env.glow_hdr_luminance_cap = 8.0
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.1
	# 不再把饱和度压到 0.7：废墟的灰靠光照分冷暖，压饱和度只会让昼夜一起变脏。
	env.adjustment_saturation = 1.0

	# ---- 高画质档基线 ----
	# SDFGI 与 SSIL 默认关，由 LightControl 按画质档打开：程序化关卡没法烘焙光照贴图，
	# SDFGI 是唯一能给"楼影里的间接光、墙根的颜色溢出"的东西，但它也是最贵的一档。
	env.sdfgi_enabled = false
	env.sdfgi_use_occlusion = false
	env.sdfgi_cascades = 4
	env.sdfgi_min_cell_size = 0.25
	env.sdfgi_max_distance = 120.0
	env.sdfgi_bounce_feedback = 0.55
	env.sdfgi_read_sky_light = true
	env.sdfgi_energy = 1.2
	env.sdfgi_normal_bias = 1.1
	env.sdfgi_probe_bias = 1.1
	env.ssil_enabled = false
	env.ssil_radius = 4.0
	env.ssil_intensity = 0.9
	# 体积雾基线：以前只有夜里调过密度，白天一直是引擎默认的浓雾。
	# 这里给一层"看得见空气"的薄雾，太阳斜射时能出光柱，但不糊近处路面。
	env.volumetric_fog_density = 0.02
	env.volumetric_fog_gi_inject = 1.0
	env.volumetric_fog_ambient_inject = 0.35
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = 0.85

	_world_env.environment = env
	add_child(_world_env)

	_sun = DirectionalLight3D.new()
	_sun.light_energy = SUN_ENERGY_DAY
	_sun.light_color = SUN_COLOR_DAY
	_sun.light_angular_distance = SUN_ANGULAR_DISTANCE
	_sun.shadow_enabled = true
	# 四级级联 + 180m：近处 8m 一级管接触阴影，最远 180m 兜住楼影。
	# 原来的单级正交把整张 288m 地图塞进一张 shadow map，近处必然锯齿、爬行、随相机抖动。
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_split_1 = 0.05
	_sun.directional_shadow_split_2 = 0.12
	_sun.directional_shadow_split_3 = 0.32
	_sun.directional_shadow_blend_splits = true
	_sun.directional_shadow_fade_start = 0.9
	_sun.directional_shadow_max_distance = 180.0
	# 半影模糊：真实阳光的阴影边缘是软的，硬切边是"廉价感"最大的来源。
	_sun.shadow_blur = 1.2
	_sun.shadow_opacity = 1.0
	_sun.shadow_bias = 0.03
	# 原 1.5 的法线偏移会让投影与物体脱开（箱子像浮在半空），1.0 是漏光与脱开的平衡点。
	_sun.shadow_normal_bias = 1.0
	_sun.shadow_blur = 1.1
	add_child(_sun)
	# 曝光基准写进环境：HUD 的夜视/热像档位跟着它走，避免两边各写死一个数。
	env.set_meta("day_exposure", EXPOSURE_DAY)
	env.set_meta("night_exposure", EXPOSURE_NIGHT)
	apply_time_of_day()


## 白天/夜晚环境。部署台选夜晚后由 _on_deployed 调用一次。
## 夜视仪/热成像开启时强制用白天光照渲染：设备层负责风格化，环境层不再把画面压黑，
## 这样不用继续把 shader 增益堆到过曝也能看清。敌人 AI 的夜战规则仍看 GameState.night_mode。
func apply_time_of_day() -> void:
	if _world_env == null or _sky_mat == null or _sun == null:
		return
	var env := _world_env.environment
	var night_visual := GameState.night_mode and GameState.optic_device == ""
	if night_visual:
		# 夜景：天光压到常量色的 0.75，画面靠月光 + 路灯撑；曝光抬到 1.4 保暗部，
		# 而不是把天空洗亮——夜里的天空本身几乎没有亮度，从天空取光等于没有光。
		_sky_mat.sky_top_color = Color(0.006, 0.010, 0.024)
		_sky_mat.sky_horizon_color = Color(0.028, 0.036, 0.058)
		_sky_mat.ground_bottom_color = Color(0.004, 0.004, 0.006)
		_sky_mat.ground_horizon_color = Color(0.012, 0.014, 0.022)
		_sky_mat.sky_energy_multiplier = 0.5
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = Color(0.26, 0.32, 0.46)
		env.ambient_light_energy = SKY_AMBIENT_NIGHT
		env.fog_density = 0.003
		env.fog_light_color = Color(0.03, 0.04, 0.07)
		env.fog_light_energy = 1.2
		env.fog_sky_affect = 0.15
		env.volumetric_fog_density = 0.0015
		env.tonemap_exposure = EXPOSURE_NIGHT
		_sun.rotation_degrees = SUN_ROTATION_NIGHT
		_sun.light_energy = SUN_ENERGY_NIGHT
		_sun.light_color = SUN_COLOR_NIGHT
	else:
		_sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
		_sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
		_sky_mat.ground_bottom_color = Color(0.09, 0.09, 0.09)
		_sky_mat.ground_horizon_color = Color(0.34, 0.34, 0.33)
		_sky_mat.sky_energy_multiplier = 1.0
		env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
		env.ambient_light_energy = SKY_AMBIENT_DAY
		env.fog_density = 0.0018
		env.fog_light_color = Color(0.58, 0.62, 0.66)
		env.fog_light_energy = 1.0
		env.fog_sky_affect = 0.3
		env.volumetric_fog_density = 0.0008
		env.tonemap_exposure = EXPOSURE_DAY
		_sun.rotation_degrees = SUN_ROTATION_DAY
		_sun.light_energy = SUN_ENERGY_DAY
		_sun.light_color = SUN_COLOR_DAY
	# 路灯只在夜间点亮：白天全灭，夜里按生成时登记的亮度开灯，灯头自发光同步显隐。
	for node in get_tree().get_nodes_in_group("street_lights"):
		if node is OmniLight3D:
			var street_light := node as OmniLight3D
			if GameState.night_mode:
				street_light.light_energy = float(street_light.get_meta("night_energy", 1.4))
			else:
				street_light.light_energy = 0.0
	for node in get_tree().get_nodes_in_group("street_light_heads"):
		if node is MeshInstance3D:
			(node as MeshInstance3D).visible = GameState.night_mode



func _process(delta: float) -> void:
	# 夜视/热成像开关会改变环境光照；只在状态切换的那一帧重设，避免每帧刷材质。
	var optic_day := GameState.night_mode and GameState.optic_device != ""
	if optic_day != _optic_day_applied:
		_optic_day_applied = optic_day
		apply_time_of_day()
	# 结算后不再计奖：残留的手雷击杀不应该在本局结束后继续加钱。
	# 纯 PVP 没有敌人，不结算清剿奖励；死亡竞赛仍统计敌人击杀。
	if not _settled and _has_enemies:
		_poll_kills()
	# Boss 每日任务：狂暴存活计时 + 召唤读条提示。
	_update_boss_daily(delta)
	# 昼夜更替：所有端都显示倒计时，只有单机/主机到点触发过渡。
	if _cycle_active and not _match_over and not _time_transition_active:
		_cycle_left -= delta
		if hud != null:
			hud.set_time_cycle_countdown(_cycle_left)
		if _cycle_left <= 0.0 and (not Net.online() or multiplayer.is_server()):
			_start_time_transition(not GameState.night_mode)
	elif hud != null and not _cycle_active:
		hud.set_time_cycle_countdown(-1.0)
	if not _match_over and _dm_respawn_timer >= 0.0:
		_dm_respawn_timer -= delta
		if _dm_respawn_timer <= 0.0:
			_dm_respawn_timer = -1.0
			_respawn_deathmatch_player()


## Boss 每日任务两项：狂暴下存活（取最长一段，倒地即中断）与召唤读条提示。
func _update_boss_daily(delta: float) -> void:
	var boss: EnemyAgent = squad.commander if squad != null else null
	if hud != null and is_instance_valid(boss) and boss.is_casting_summon():
		hud.show_banner("Boss 召唤中 — 打断读条", 0.4)
	if is_instance_valid(boss):
		var interrupts := boss.summon_interrupt_count()
		if _boss_interrupt_seen >= 0 and interrupts > _boss_interrupt_seen and hud != null:
			hud.show_banner("召唤被打断", 1.2)
		_boss_interrupt_seen = interrupts
	if _settled or not GameState.boss_wars or GameState.boss_enrage_msec <= 0:
		return
	if player == null or not is_instance_valid(player) or not player.is_alive() or player.downed:
		# 倒地/阵亡即中断：这一段作废，站起来从 0 重新计，已拿到的秒数不回退。
		_boss_survive_acc = 0.0
		_boss_survive_sent = -1
		return
	_boss_survive_acc += delta
	var secs := int(_boss_survive_acc)
	if secs > 0 and secs != _boss_survive_sent:
		_boss_survive_sent = secs
		GameState.daily.report_best("boss_survive", secs, GameState._daily_ctx())

## 按帧补扫小队名单：敌人 _die 里已当场结算，这里只是兜底（节点被提前移除、
## 或死亡不是走 take_damage 的路径）。同一具尸体靠实例 id 去重，不会双倍给钱。
## 结算前也会再扫一次，确保最后一杀不会因为帧序漏算。
func _poll_kills() -> void:
	if squad == null:
		return
	for enemy in squad.enemies:
		if not is_instance_valid(enemy):
			continue
		var id: int = int(enemy.get_instance_id())
		if _counted_kills.has(id):
			continue
		if enemy.is_dead():
			_counted_kills[id] = true
			GameState.on_enemy_killed(String(enemy.kind), Vector3.ZERO, id)
			# 单人死亡竞赛：本地记分，不经过 Net.scores。
			if _deathmatch and not Net.online():
				GameState.dm_player_kills += 1
				_on_solo_dm_score_changed()


## 部署台换派系后重建敌人。敌人在场景加载时已按默认派系生成，
## 玩家在配置台选完再重建，出生点固定所以不会看到位置跳变。
var _last_faction := "irregular"

func restart_squad() -> void:
	if squad == null:
		return
	# 联机时敌人列表必须与主机下标严格一致，部署台换派系也不能在本地重建。
	if Net.online():
		return
	# 教程局不生成敌人，respawn() 会绕过 activate 直接建敌人节点，这里一起挡住。
	# 训练场同理：改派系不该在靶场里刷出一队敌人。
	if _tutorial_pending or _training:
		return
	# 玩家没改派系就不重建，省掉一次全队销毁重生成。
	if _last_faction == GameState.faction_id:
		return
	_last_faction = GameState.faction_id
	squad.respawn()
	_counted_kills.clear()


## 配置台关闭后收费。钱不够时不扣款，只提示，避免部署流程被旧界面卡住。
func _on_deployed() -> void:
	# 新一局从这里算起：一个 Main 场景实例只跑一局（_settled 置位后不复位；
	# deployed 只在 DeployScreen.setup() 确认部署时发一次，open() 也只有 setup 调），
	# 而「重开」一律是新场景（阵亡/清剿后按 R → reload_current_scene，
	# 教程结束、比分结束 → 回大厅再进），所以必然再走一遍本函数。
	# 支援冷却存在 autoload Support 的 _player_cooldown 里，是 Time.get_ticks_msec()
	# 的绝对时间戳，autoload 不随场景重载销毁，不清就会把上一局的冷却带进新局。
	# 只清本地：冷却两端各自计时（support_director.request_support 里不替别人算），
	# 属于本地可用性状态，不需要广播；复位走 _respawn_deathmatch_player，不是新局，故意不清。
	# 防御式调用：reset_cooldowns() 可能还没落地，缺了也不能让部署流程炸掉。
	if Support.has_method("reset_cooldowns"):
		Support.reset_cooldowns()
	# 地图大小/敌人数是建图参数：单机和联机主机改了都要重建；联机客户端跟主机广播。
	var new_has_enemies := GameState.enemy_count_override != 0 \
		and not _tutorial_pending and not _training
	# 训练场的地图是固定的，部署台改地图大小/敌人数也不重建。
	# 联机时地图种类由主机定；客户端在部署确认这里跟上，别再用大厅里写死的 ruined。
	# 顺序不能反：指纹要用最终的地图种类算，否则客户端永远按 ruined 判重建。
	if Net.online() and not multiplayer.is_server():
		GameState.map_id = Net.world_map_id
	# 重建判定直接复用 _district_fingerprint()：地图种类 + 尺寸一起算进去。
	# 以前这里手写了一份等价表达式，漏掉「远郊长街」就会每次部署都白重建一次整张图。
	var want_map_size := _district_fingerprint()
	if GameState.map_id == "district":
		# 临城街区按尺寸加载不同预设，切尺寸必须整树重建；旧逻辑里它和废墟共用指纹，
		# 玩家选了「临城+中」再切「小」画面不会变，还会回退到废墟街区。
		var district := MapStoreScript.load_named("临城街区_%s" % GameState.map_size)
		if district.is_empty():
			push_warning("MAIN: 临城街区_%s 读不到，回退废墟街区" % GameState.map_size)
	var rebuild := false if _training else (
		want_map_size != _built_map_size
		or GameState.enemy_count_override != _built_enemy_count
		or new_has_enemies != _has_enemies)
	_has_enemies = new_has_enemies
	var faction_changed := _last_faction != GameState.faction_id
	if Net.online() and multiplayer.is_server():
		Net.broadcast_world_params(GameState.map_size, GameState.enemy_count_override,
			GameState.win_kill_gap, GameState.respawn_time, GameState.faction_id,
			GameState.map_id)
		Net.broadcast_world_time(GameState.time_mode, GameState.night_mode)
		if faction_changed:
			# 联机敌人按下标同步，换派系必须整图重建并重新编敌方下标。
			rebuild = true
	if rebuild:
		_rebuild_world()
	apply_time_of_day()
	restart_squad()
	_last_faction = GameState.faction_id
	if squad != null and _has_enemies:
		squad.apply_night_gear(GameState.night_mode)
	_apply_time_cycle_setting()
	_maybe_start_tutorial()
	if _player_vs_player:
		_apply_pvp_spawn()
	if _deathmatch:
		# 死亡竞赛不计部署费，初始只有手枪和两个弹匣。
		GameState.reset_deathmatch_loadout()
		if airdrop != null:
			airdrop.setup(player, level)
			airdrop.start()
		if hud:
			hud.show_banner("死亡竞赛 — 手枪 + 2 个弹匣，搜刮空投补给", 4.0)
		return
	if _pvp:
		# PVP 无限资金，不扣部署费；复活与胜负由 Net.scores 驱动。
		if hud:
			hud.show_banner("玩家对抗 — 击杀差达到 %d 即获胜" % GameState.win_kill_gap, 4.0)
		return
	# 训练场不收费：只练枪，不计经济也不计任务。
	if _training:
		if hud:
			hud.show_banner("训练场 — 自由练习，不扣费用", 3.0)
		return
	# 教程局不收费：玩家只是走一遍操作流程，结束后直接回大厅。
	if _tutorial_pending:
		if hud:
			hud.show_banner("新手教程 — 本次不扣部署费", 3.0)
		return
	var cost := GameState.deployment_cost()
	if GameState.charge_deployment():
		if hud:
			if cost > 0:
				hud.show_banner("部署花费 ¥%d ｜ 余额 ¥%d ｜ 离开房间开始任务" % [cost, GameState.credits], 3.5)
			else:
				hud.show_banner("装备就绪 — 离开房间开始任务", 3.5)
	else:
		if hud:
			hud.show_banner("资金不足 — 本次部署未扣款", 3.0)
	_request_mission_begin()


## 单机首次部署时挂新手教程；联机、PVP、死亡竞赛和 headless 测试都不弹。
func _maybe_start_tutorial() -> void:
	if not _tutorial_pending:
		return
	if tutorial == null or not is_instance_valid(tutorial):
		tutorial = TutorialLayerScript.new()
		tutorial.name = "Tutorial"
		add_child(tutorial)
		tutorial.finished.connect(_on_tutorial_finished)
	tutorial.start(player)


## 教程完成或跳过都回主菜单；教程局没有敌人，也没有扣部署费。
func _on_tutorial_finished(_skipped: bool) -> void:
	_return_to_lobby()


## 离开训练场时还原无限资金期间的余额与设备解锁（buy_device 本身不写盘，
## 这里再兜一层，避免同一进程里接着开正常任务时把靶场白嫖的设备带进去）。
func _exit_tree() -> void:
	if not _training:
		return
	if not _training_devices.is_empty():
		GameState.owned_devices = _training_devices
	GameState.credits = _training_credits
	GameState.equipped_device = _training_equipped
	GameState.optic_device = _training_optic
	GameState.training_range = false


## 切回大厅前统一清掉暂停、鼠标和联机状态。
func _return_to_lobby() -> void:
	get_tree().paused = false
	GameState.deploying = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if Net.online():
		Net.leave()
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


## 单机部署时改了地图大小/敌人数：重建关卡、小队和导航，玩家保持在当前状态。
## 按当前模式与 GameState.map_id 创建关卡。联机不认自定义图：布局还没有网络同步。
func _make_level() -> LevelBuilder:
	if _training:
		return TrainingRangeBuilderScript.new()
	if GameState.map_id == "custom" and not Net.online():
		var grid = GridMapBuilderScript.new()
		grid.configure(MapStoreScript.load_named(GameState.custom_map_name))
		return grid
	# 远郊长街：固定 32×64 格（128×256 米）的荒漠长图，和临城共用同一套瓦片建图。
	# 尺寸写死在预设里，所以部署台的「地图大小」对它无效（UI 会置灰）。
	if GameState.map_id == "longstreet":
		var longstreet := MapStoreScript.load_named(LONGSTREET_PRESET)
		if not longstreet.is_empty():
			var long_grid := GridMapBuilderScript.new()
			long_grid.configure(longstreet)
			return long_grid
		push_warning("MAIN: 远郊长街读不到，回退废墟街区")
	# 临城街区：按部署台的「地图大小」加载对应尺寸的预设（96 / 128 / 160 米）。
	# 布局是随包分发的 JSON + 纯数据建图，两端读同一份文件、没有随机量，
	# 所以联机（死亡竞赛）也能用：同步的只是 map_id 这个选择，不是布局本身。
	if GameState.map_id == "district":
		var district := MapStoreScript.load_named("临城街区_%s" % GameState.map_size)
		if not district.is_empty():
			var grid := GridMapBuilderScript.new()
			grid.configure(district)
			return grid
		# 预设读不到（改名/未提交/文件损坏）时给玩家一条可检索的警告，
		# 不然静默回退废墟街区，玩家只会看到「选的尺寸不生效」。
		push_warning("MAIN: 临城街区_%s 读不到，回退废墟街区" % GameState.map_size)
	return RuinedCityBuilderScript.new()


## 重建判定用的地图指纹：临城街区按尺寸出图记实际尺寸，自定义记 custom，其余（废墟）统一 ruined。
func _district_fingerprint() -> String:
	if GameState.map_id == "custom" and not Net.online():
		return "custom"
	if GameState.map_id == "district":
		return GameState.map_size
	if GameState.map_id == "longstreet":
		return "longstreet"
	return "ruined"


func _rebuild_world() -> void:
	if level == null or player == null:
		return
	_world_ready = false
	var old_level := level
	remove_child(old_level)
	old_level.queue_free()
	level = _make_level()
	level.name = "Level"
	add_child(level)
	level.build()
	_built_map_size = _district_fingerprint()
	_built_enemy_count = GameState.enemy_count_override

	player.global_position = level.player_spawn
	player.velocity = Vector3.ZERO
	if squad != null:
		remove_child(squad)
		squad.queue_free()
	squad = Squad.new()
	squad.name = "Squad"
	add_child(squad)
	squad.setup(level, player)
	squad.cleared.connect(_on_squad_cleared)
	squad.boss_killed.connect(_on_boss_killed)
	if _has_enemies and not _tutorial_pending:
		squad.activate()
	if hud != null:
		hud.bind(player, squad)
	var boundary := get_node_or_null("BoundaryGuard")
	if boundary != null:
		boundary.setup(player, level, hud)
	var test_mode := get_node_or_null("TestMode")
	if test_mode != null:
		test_mode.squad = squad
	# 联机重建后重新编敌人下标/冻结客户端 AI，并让空投继续使用新关卡。
	if Net.online():
		_setup_net()
	if airdrop != null:
		airdrop.setup(player, level)
	_counted_kills.clear()
	# 旧 Level/Squad 已销毁，导演必须换绑到新世界。
	if mission_director != null and is_instance_valid(mission_director):
		mission_director.setup(level, player, squad, hud)
	if encounter_director != null and is_instance_valid(encounter_director):
		encounter_director.setup(level, player, squad, mission_director)
	if GameState.mission_op:
		_mark_world_ready_deferred()
	else:
		_world_ready = true
		_maybe_begin_mission()


## 任务行动只在单机、非 PVP/死亡竞赛、非训练场、非教程局成立。
func _mission_op_allowed() -> bool:
	if not GameState.mission_op:
		return false
	# 联机合作/PVP/死亡竞赛一律排除：目标与刷兵尚未做网络同步。
	if Net.online() or _player_vs_player:
		return false
	if _training or GameState.training_range or _tutorial_pending:
		return false
	if not _has_enemies:
		return false
	if level == null or player == null or squad == null:
		return false
	return mission_director != null and is_instance_valid(mission_director)


## 部署完成后的统一入口：世界没就绪就记下请求，等 _ready 的 await 或重建后补发。
func _request_mission_begin() -> void:
	if not _mission_op_allowed():
		_mission_begin_pending = false
		return
	if not _world_ready:
		_mission_begin_pending = true
		return
	_mission_begin_pending = false
	mission_director.start()


func _maybe_begin_mission() -> void:
	if _mission_begin_pending:
		_request_mission_begin()


## 世界重建后等一帧：导航地图同步与 Squad.activate 都已完成，再开始任务。
func _mark_world_ready_deferred() -> void:
	await get_tree().process_frame
	_world_ready = true
	_maybe_begin_mission()


## PVP 出生点：优先用新地图的 level.pvp_spawns（6 个两端点位）；
## 地图还没提供该字段时回退到 player_spawn 两侧 8 米，保证旧地图也能玩。
func _apply_pvp_spawn() -> void:
	if player == null or level == null:
		return
	var raw: Variant = level.get("pvp_spawns")
	if raw is Array and not (raw as Array).is_empty():
		var spawns: Array = raw
		var index := clampi(GameState.pvp_spawn_index, 0, spawns.size() - 1)
		player.global_position = spawns[index]
		# 死亡竞赛同一端最多三名玩家，按槽位横向错开，避免随机到同一点叠在一起。
		if _deathmatch and Net.online():
			player.global_position += Vector3(float(Net.player_slot % 3) * 4.0 - 4.0, 0.0, 0.0)
		return
	var side := 8.0 if GameState.pvp_spawn_index < 3 else -8.0
	player.global_position = level.player_spawn + Vector3(side, 0.0, 0.0)


## 主机切换昼夜后客户端跟着变：环境、敌人夜视装备一起重应用。
func _on_network_night_changed(_night: bool) -> void:
	apply_time_of_day()
	if squad != null and _has_enemies:
		squad.apply_night_gear(GameState.night_mode)


## 客户端收到主机的新任务时段：只更新本地状态与倒计时显示。
func _on_network_time_mode_changed(_mode: String, night: bool) -> void:
	GameState.night_mode = night
	apply_time_of_day()
	if squad != null and _has_enemies:
		squad.apply_night_gear(night)
	_apply_time_cycle_setting()


## 客户端收到主机发起的昼夜过渡：播放同一套黑屏/冻结流程，不自行计时。
func _on_network_time_transition_started(next_night: bool) -> void:
	if _time_transition_active:
		return
	_start_time_transition(next_night)


## 按当前任务时段决定是否启动轮换。训练场/教程不轮换。
func _apply_time_cycle_setting() -> void:
	var allowed := not _training and not _tutorial_pending
	_cycle_active = allowed and GameState.time_mode == "cycle"
	if _cycle_active:
		_cycle_left = TIME_CYCLE_SECONDS
	else:
		_cycle_left = 0.0
	if hud != null:
		hud.set_time_cycle_countdown(_cycle_left if _cycle_active else -1.0)


## 昼夜切换过渡：提示 -> 冻结全场 -> 淡入黑屏 -> 切换 -> 淡出 -> 解冻。
## 客户端由主机的 time_transition_started 触发，自己不广播。
func _start_time_transition(next_night: bool) -> void:
	if _time_transition_active:
		return
	_time_transition_active = true
	GameState.world_frozen = true
	# 过渡期间连背包/设备操作也关掉，避免在黑屏里吃药、开始装填或换镜。
	GameState.deploying = true
	if InventoryUI != null and InventoryUI.has_method("close"):
		InventoryUI.close()
	if hud != null:
		hud.show_banner("夜幕降临" if next_night else "天亮了",
			TIME_FADE_IN + TIME_BLACK_HOLD + TIME_FADE_OUT)
		hud.set_time_cycle_countdown(-1.0)
		hud.fade_time_curtain(1.0, TIME_FADE_IN)
	_freeze_actors(true)
	if Net.online() and multiplayer.is_server():
		Net.broadcast_time_transition(next_night)
	await get_tree().create_timer(TIME_FADE_IN).timeout
	GameState.night_mode = next_night
	# 死亡竞赛的「换天后击杀」：不管换成白天还是黑夜，翻过面就开始计数。
	if _deathmatch:
		GameState.dm_cycle_flipped = true
	apply_time_of_day()
	if squad != null and _has_enemies:
		squad.apply_night_gear(next_night)
	if Net.online() and multiplayer.is_server():
		Net.broadcast_world_night(next_night)
	await get_tree().create_timer(TIME_BLACK_HOLD).timeout
	if hud != null:
		hud.fade_time_curtain(0.0, TIME_FADE_OUT)
	await get_tree().create_timer(TIME_FADE_OUT).timeout
	_freeze_actors(false)
	GameState.world_frozen = false
	GameState.deploying = false
	_time_transition_active = false
	if _cycle_active:
		_cycle_left = TIME_CYCLE_SECONDS


## 过渡期间冻结/恢复所有角色与投掷物。客户端敌人本来就由 _setup_net 关掉了 AI，
## 解冻时不能把客户端 AI 重新打开，否则会出现两端各跑一套敌人。
func _freeze_actors(frozen: bool) -> void:
	if player != null:
		if frozen:
			player.velocity = Vector3.ZERO
			if player.has_method("_cancel_throw"):
				player.call("_cancel_throw")
		player.set_process(not frozen)
		player.set_physics_process(not frozen)
		player.set_process_input(not frozen)
		player.set_process_unhandled_input(not frozen)
		if player.weapon != null:
			player.weapon.set_process(not frozen)
	var enemy_ai := not frozen and not Net.is_client()
	if squad != null:
		squad.set_process(enemy_ai)
		squad.set_physics_process(enemy_ai)
		for enemy in squad.enemies:
			if is_instance_valid(enemy):
				enemy.set_process(enemy_ai)
				enemy.set_physics_process(enemy_ai)
	if not Net.is_client() and airdrop != null:
		airdrop.set_process(not frozen)
	# 已经在空中的手雷：引信 Timer 和物理一起暂停，避免黑屏期间爆炸。
	for grenade in get_tree().get_nodes_in_group("grenades"):
		if grenade is RigidBody3D:
			(grenade as RigidBody3D).freeze = frozen
		grenade.set_physics_process(not frozen)
		var fuse_timer: Variant = grenade.get("_fuse_timer")
		if fuse_timer is Timer:
			(fuse_timer as Timer).paused = frozen


## 主机在部署台改了地图/敌人数/派系/胜负规则：客户端重建同种子地图后再开始。
func _on_world_params_changed(map_id: String, map_size: String, enemy_count: int,
		win_gap: int, respawn: float, faction := "") -> void:
	GameState.win_kill_gap = win_gap
	GameState.respawn_time = respawn
	var faction_changed := faction != "" and faction != GameState.faction_id
	if faction != "":
		GameState.faction_id = faction
	# 地图种类也由主机定：换图必须整树重建（指纹就是 map_id + 尺寸）。
	var want_fingerprint := "custom" if map_id == "custom" \
		else (map_size if map_id == "district" else "ruined")
	var map_changed := want_fingerprint != _built_map_size
	if map_id != "":
		GameState.map_id = map_id
	var new_has_enemies := enemy_count != 0
	var rebuild := map_changed \
		or enemy_count != _built_enemy_count \
		or new_has_enemies != _has_enemies \
		or faction_changed
	GameState.map_size = map_size
	GameState.enemy_count_override = enemy_count
	_has_enemies = new_has_enemies
	_last_faction = GameState.faction_id
	# 部署台还开着时把主机的新参数同步到按钮高亮。
	var deploy := get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_rebuild_content"):
		deploy._rebuild_content()
	if rebuild:
		_rebuild_world()
		apply_time_of_day()
		if squad != null and _has_enemies:
			squad.apply_night_gear(GameState.night_mode)
		if _player_vs_player:
			_apply_pvp_spawn()


func _on_player_died() -> void:
	if _match_over:
		return
	# 一层防抖：即使死亡信号在同一帧重复发出，也不能重复爆装或重置复活计时。
	if _dm_respawn_timer >= 0.0:
		return
	if _player_vs_player:
		# PVP/死亡竞赛不结算：上报击杀归属，按可调复活时间重生。
		if Net.online():
			Net.report_death(Net.last_attacker_id)
		# 单人死亡竞赛：本地记 AI 的击杀数，差值决定胜负。
		if _deathmatch and not Net.online():
			GameState.dm_ai_kills += 1
			_on_solo_dm_score_changed()
		# 死亡竞赛额外把背包全部爆在尸体位置；PVP 保留物品。
		if _deathmatch:
			_drop_death_inventory()
		var wait := maxf(0.1, GameState.respawn_time)
		_dm_respawn_timer = wait
		if hud:
			hud.show_banner("阵亡 — %.0f 秒后重生" % wait, 2.5)
		return
	_settle(false)


func _on_squad_cleared() -> void:
	if _player_vs_player:
		if hud:
			hud.show_banner("敌人已清空 — 继续玩家对抗", 3.0)
		return
	# 任务行动里杀光敌人不等于完成任务：胜负由目标与撤离决定。
	if _mission_running():
		return
	_settle(true)


## Boss 战胜利条件：击毙 Boss。
## 旧逻辑只有「全队清空」，而 Boss 半血会召 2 名支援散在 15 米内，
## 玩家把 Boss 和护卫都打光后还得满地图找人，很容易以为这局根本打不赢。
## 护卫不作数：Boss 一倒，剩下的护卫失去指挥，任务目的已经达成。
func _on_boss_killed() -> void:
	if not GameState.boss_wars or _player_vs_player or _training:
		return
	if _mission_running():
		return
	# 每日任务 Boss 两项：只在这一局真结算时计。无伤要看结算前的标记，
	# _settle 之后场景会重开，读不到本局的受伤记录。
	var boss_ctx := GameState._daily_ctx()
	GameState.daily.report("boss_kill", 1, boss_ctx)
	if player != null and is_instance_valid(player) and not bool(player.get("took_damage_session")):
		GameState.daily.report("boss_no_damage", 1, boss_ctx)
	# 升级树「特殊任务」门槛：击毙 Boss 一次即可解锁 fal 这类终局武器。
	GameState.profile.report_quest("boss", 1)
	_settle(true, 0.0, "Boss 已击毙")


## 任务行动结束。只有撤离成功才结算；失败与重建中止都由阵亡/重建链路自己处理。
func _on_mission_ended(success: bool) -> void:
	if not success:
		return
	var bonus := 0.0
	if mission_director != null and is_instance_valid(mission_director):
		bonus = float(mission_director.call("time_bonus"))
	_settle(true, bonus, "撤离成功")


func _mission_running() -> bool:
	if mission_director == null or not is_instance_valid(mission_director):
		return false
	return bool(mission_director.call("is_active"))


## 死亡竞赛阵亡时把物品栏、随身枪和穿戴装备全部爆成地上的小箱子。
## 本地也走同一入口生成；重生时重新发手枪+两个弹匣。
func _drop_death_inventory() -> void:
	if player == null:
		return
	var items: Array = []
	for id in player.loadout_ids:
		_add_drop_item(items, String(id), 1)
	for raw_id in GameState.inventory.keys():
		_add_drop_item(items, String(raw_id), int(GameState.inventory[raw_id]))
	for aid in GameState.equipped_attachments:
		_add_drop_item(items, String(aid), 1)
	var wear := GameState.player_loadout
	for gear_id: String in [wear.carrier_id, wear.helmet_id, wear.mask_id,
			wear.headset_id, wear.rig_id]:
		if gear_id != "" and not gear_id.ends_with("_none") and gear_id != "none":
			_add_drop_item(items, gear_id, 1)
	if GameState.dm_nvg_unlocked:
		_add_drop_item(items, "optic_nvg", 1)
	if GameState.dm_thermal_unlocked:
		_add_drop_item(items, "optic_thermal", 1)
	if items.is_empty():
		return
	var pos := player.global_position
	# 先清空身上与背包，箱子才是"爆出来"而不是复制一份。
	GameState.inventory.clear()
	GameState.equipped_attachments.clear()
	GameState.attachments_by_weapon.clear()
	wear.set_carrier("carrier_none")
	wear.set_helmet("helmet_none")
	wear.set_mask("mask_none")
	wear.set_headset("headset_none")
	wear.set_rig("rig_none")
	wear.set_plate_parts([])
	GameState.dm_nvg_unlocked = false
	GameState.dm_thermal_unlocked = false
	GameState.optic_device = ""
	GameState.equipped_device = ""
	Net.broadcast_death_loot(pos, items)


func _add_drop_item(items: Array, id: String, count: int) -> void:
	if id == "" or count <= 0:
		return
	for entry: Dictionary in items:
		if String(entry.get("id", "")) == id:
			entry["count"] = int(entry.get("count", 1)) + count
			return
	items.append({"id": id, "count": count})


func _on_death_loot_spawned(pos: Vector3, items: Array) -> void:
	var total := maxi(items.size(), 1)
	for i in items.size():
		var entry: Dictionary = items[i]
		var id := String(entry.get("id", ""))
		if id == "":
			continue
		var count := maxi(1, int(entry.get("count", 1)))
		var angle := TAU * float(i) / float(total)
		var radius := 1.0 + 0.35 * float(i % 2)
		var box: Node = DroppedItemScript.new()
		box.call("setup", id, _item_display_name(id), count)
		add_child(box)
		if box is Node3D:
			(box as Node3D).global_position = pos + Vector3(
				cos(angle) * radius, 0.05, sin(angle) * radius)


func _item_display_name(id: String) -> String:
	if id == "optic_nvg":
		return "夜视仪"
	if id == "optic_thermal":
		return "热成像仪"
	var weapon = WeaponDefs.by_id(id)
	if weapon != null:
		return weapon.display_name
	for table: Dictionary in [Items.helmet_def(id), Items.mask_def(id),
			Items.headset_def(id), Items.armor_carrier(id), Items.rig(id),
			Items.attachment(id), Items.consumable(id), Items.ammo(id)]:
		if not table.is_empty():
			return String(table.get("name", id))
	return id


## PVP/死亡竞赛重生：死亡竞赛挑离尸体最远的点；PVP 回自己选的出生点。
func _respawn_deathmatch_player() -> void:
	if player == null or level == null:
		return
	# 勾了"禁用玩家增援"就是一条命制：死了不进重生流程，按阵亡结算。
	if GameState.rule_no_player_reinforce:
		return
	if not _deathmatch:
		_apply_pvp_spawn()
		player.revive_at(player.global_position)
		if hud:
			hud.show_banner("已重生", 1.5)
		return
	var raw: Variant = level.get("pvp_spawns")
	var spawns: Array = raw if raw is Array else []
	var pos := level.player_spawn
	if not spawns.is_empty():
		var best := 0
		var best_d := -1.0
		for i in spawns.size():
			var d: float = Vector3(spawns[i]).distance_to(player.global_position)
			if d > best_d:
				best_d = d
				best = i
		pos = spawns[best]
		# 和初始出生一样按槽位横向错开，降低两个死亡玩家重到同一点的概率。
		if Net.online():
			pos += Vector3(float(Net.player_slot % 3) * 4.0 - 4.0, 0.0, 0.0)
	player.revive_at(pos)
	# 死亡竞赛阵亡时装备已经爆光，重生只发回手枪和两个弹匣。
	GameState.reset_deathmatch_loadout()
	player.equip_weapons(["pistol"])
	if player.weapon != null:
		player.weapon.rebuild_magazines()
	if hud:
		hud.show_banner("已重生", 1.5)


## 主机在比分变化后检查击杀差；只算 K，不算 D。
func _check_win_condition() -> void:
	if not _player_vs_player or _match_over:
		return
	if not Net.online():
		# 单人死亡竞赛：玩家击杀数与敌方小队击杀数的差值，谁先拉开 win_kill_gap 谁赢。
		if not _deathmatch:
			return
		var solo_diff := GameState.dm_player_kills - GameState.dm_ai_kills
		if solo_diff >= GameState.win_kill_gap:
			_solo_match_over(true, solo_diff)
		elif solo_diff <= -GameState.win_kill_gap:
			_solo_match_over(false, solo_diff)
		return
	if not multiplayer.is_server():
		return
	# 只有一名玩家时不可能拉开分差，避免单人开房直接判胜。
	if multiplayer.get_peers().is_empty():
		return
	var best_id := 0
	var best_kills := -1
	var second_kills := 0
	for raw_id in Net.scores.keys():
		var id := int(raw_id)
		if id == 0:
			continue
		var kills := int((Net.scores[raw_id] as Dictionary).get("kills", 0))
		if kills > best_kills:
			second_kills = maxi(best_kills, 0)
			best_kills = kills
			best_id = id
		elif kills > second_kills:
			second_kills = kills
	if best_id == 0 or best_kills <= 0:
		return
	var gap := best_kills - second_kills
	if gap >= GameState.win_kill_gap:
		Net.broadcast_match_over(best_id, best_kills, gap)


func _on_match_over(winner_id: int, kills: int, gap: int) -> void:
	if _match_over:
		return
	_match_over = true
	_dm_respawn_timer = -1.0
	var who := "你" if winner_id == Net.local_id() else Net.display_name_for(winner_id)
	if hud:
		hud.show_banner("%s 获胜 — %d 杀 ｜ 分差 %d ｜ 即将返回大厅" % [
			who, kills, gap], 7.0)
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().create_timer(7.0).timeout
	if Net.online():
		Net.leave()
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


## 单人死亡竞赛记分变化：把击杀差喂给每日任务「击杀差拉开」（取最好值），再判胜负。
func _on_solo_dm_score_changed() -> void:
	if not _deathmatch or _match_over:
		return
	var diff := GameState.dm_player_kills - GameState.dm_ai_kills
	if diff > 0:
		GameState.daily.report_best("kill_diff", diff, GameState._daily_ctx())
	_check_win_condition()


## 单人死斗收尾：横幅亮 7 秒后回大厅。headless 下直接返回，避免测试挂住。
func _solo_match_over(win: bool, gap: int) -> void:
	if _match_over:
		return
	_match_over = true
	_dm_respawn_timer = -1.0
	if hud != null:
		hud.show_banner("%s — 击杀差 %d ｜ 即将返回大厅" % [
			"你赢下这局" if win else "被 AI 拉开比分", gap], 7.0)
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().create_timer(7.0).timeout
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")

## 任务结算：入账、累计战绩、自动存档，最后用横幅展示摘要。
## time_bonus 是任务行动撤离时的时间奖励；success_text 用于区分「清剿」和「撤离」两种胜利。
func _settle(cleared: bool, time_bonus := 0.0, success_text := "") -> void:
	if _settled:
		return
	_settled = true

	if not _pvp:
		_poll_kills()
	var summary := GameState.settle_mission(cleared, time_bonus)
	SaveSystem.record_mission(cleared)
	# headless 冒烟测试里的阵亡/清剿不落盘，避免测试状态覆盖玩家真实进度。
	# 联机结算同样不落盘：只影响本地奖励，不应该写回单机存档。
	if not Net.online() and DisplayServer.get_name() != "headless" and not GameState.skip_save_load:
		SaveSystem.save()

	if hud:
		var killed := int(summary.get("kills", 0))
		var total := int(summary.get("total", 0))
		if cleared:
			var head := success_text if success_text != "" else "区域清剿完成"
			hud.show_banner("%s — 击杀 %d · 结算 ¥%d — 按 R 重新开始" % [
				head, killed, total])
		else:
			hud.show_banner("阵亡 — 击杀 %d · 结算 ¥%d — 按 R 重新开始" % [
				killed, total])
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _unhandled_input(event: InputEvent) -> void:
	if not event.is_action_pressed("reload"):
		return
	# PVP/死亡竞赛死亡后走复活计时，按 R 不能把整局重置；只有清剿模式允许重开。
	if not _player_vs_player and not player.is_alive():
		get_tree().reload_current_scene()
	elif not _player_vs_player and _has_enemies and squad.all_dead():
		get_tree().reload_current_scene()
