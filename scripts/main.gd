extends Node3D

## Boss 入场触发时发出（headless 也会发，供无渲染自检取证；实际相机演出只在有渲染窗口时播放）。
signal boss_intro_triggered(title: String)

## 入口：搭环境、生成关卡、放置玩家与敌人小队、挂 HUD。

# 用 preload 而不是全局类名：新脚本还没进编辑器类缓存时，headless 也能直接加载。
const NetRuntimeScript := preload("res://scripts/net/net_runtime.gd")
const RuinedCityBuilderScript := preload("res://scripts/game/ruined_city_builder.gd")
const TrainingRangeBuilderScript := preload("res://scripts/game/training_range_builder.gd")
const BoundaryGuardScript := preload("res://scripts/game/boundary_guard.gd")
const AirdropManagerScript := preload("res://scripts/game/airdrop_manager.gd")
const DroppedItemScript := preload("res://scripts/items/dropped_item.gd")
const MissionDirectorScript := preload("res://scripts/game/mission_director.gd")
const EncounterDirectorScript := preload("res://scripts/game/encounter_director.gd")
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")
const JammerFieldScript := preload("res://scripts/combat/jammer_field.gd")
const ChoicePanelScript := preload("res://scripts/ui/choice_panel.gd")
## 终局干扰半径（米）：整个战场，玩家没有任何位置能叫到支援。
const FINAL_JAM_RADIUS := 100000.0
## 合同 kind → 局内目标类型（MissionDefs.OBJECTIVE_TYPES 的键）。
## 没有映射的（training/extract）走别的分支，不在这里列。
const CAREER_MISSION_KINDS := {
	"clear": "clear_area",
	"intel": "intel",
	"assassinate": "assassinate",
	"sabotage": "sabotage",
	"rescue": "rescue",
	"recover": "recover",
	"recon": "recon",
	"defend": "defend",
	"boss": "assassinate",
}
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const DoorSystemScript := preload("res://scripts/game/door_system.gd")

const EnterOverlayScript := preload("res://scripts/ui/enter_overlay.gd")
## 远郊长街的预设名（assets/maps/presets/远郊长街.json，tools/gen_presets.py 生成）。
const LONGSTREET_PRESET := "远郊长街"
const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")

const CampaignTutorialScript := preload("res://scripts/game/campaign_tutorial.gd")
const CareerTutorialScript := preload("res://scripts/game/career_tutorial.gd")
const CampaignAllyScript := preload("res://scripts/game/campaign_ally.gd")
const MatchFlowScript := preload("res://scripts/game/match_flow.gd")
const RoundResultScript := preload("res://scripts/ui/round_result.gd")
const CareerResultScript := preload("res://scripts/ui/career_result.gd")
const StoryItemsScript := preload("res://scripts/game/story_items.gd")
const MusicDirectorScript := preload("res://scripts/audio/music_director.gd")
const AudioDirectorScript := preload("res://scripts/audio/audio_director.gd")
const CinematicScript := preload("res://scripts/ui/cinematic.gd")
const StoryCaseScript := preload("res://scripts/items/story_case.gd")
const CharacterBoothScript := preload("res://scripts/ui/character_booth.gd")


var level: LevelBuilder
var player: Player
var squad: Squad
var hud: Hud
## 任务行动导演；默认空闲，只有 GameState.mission_op 为真且模式允许时才启动。
var mission_director: Node
## 遭遇战导演；只订阅任务导演信号，不反向调用。
var encounter_director: Node
## 音乐分层（探索/交火/濒死/结算）与空间混响；headless 也建，只是听不见。
var music_director: Node
var audio_director: Node
## 开场推轨/撤离拉远的过场相机；headless 下不播放。
var cinematic: CanvasLayer
# 昼夜切换要改这些节点的属性，_setup_environment 里保存引用。
## 进图过渡遮罩：建图、摆敌人、烘导航、首帧编译全在它后面完成。
var _enter_overlay: CanvasLayer
var _world_env: WorldEnvironment
var _sky_mat: ProceduralSkyMaterial
var _sun: DirectionalLight3D
## 联机运行时（只有 Net.online() 时才创建）。
var net_runtime: Node
## PVP：不生成敌人小队，部署后把玩家放到所选出生点。
var _pvp := false
## 训练场：平坦射击区 + 钢靶，无敌人、不收费。
var _training := false
# 训练场是无限资金，离开时把设备解锁与余额还原，避免在靶场里白嫖永久设备。
var _training_devices: Dictionary = {}
var _training_credits := 0
var _training_equipped := ""
var _training_optic := ""
# 训练场里换镜/装配件同样会改"已拥有"清单，离开时一并还原，否则靶场装过的镜会留进正式存档。
var _training_armory: Dictionary = {}
## 死亡竞赛：有少量敌人，同时玩家互相为敌。
var _deathmatch := false
## 玩家之间是否互相造成伤害（PVP/死亡竞赛）。
var _player_vs_player := false
## 当前模式是否生成敌人（合作/死亡竞赛）。
var _has_enemies := true
var _built_map_size := ""
var _built_enemy_count := -999
var _dm_respawn_timer := -1.0
## 已经发起过回大厅（防止断线信号与比赛结束协程重复切场景）。
var _returning_to_lobby := false
## 死亡竞赛空投调度器；部署完成后才启动计时。
## 不写 AirdropManager 类型：新脚本首次编译前编辑器类缓存里还没有该类名。
var airdrop: Node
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
## 联机 PVP 连续小局状态机（只有 online + pvp 时创建）。
var match_flow: Node = null
## 小局结算/开场期间锁住玩家操作，避免结算阶段还能开枪改写比分。
var _round_locked := false
## 部署确认是否已经完成：客户端可能比主机晚进图，小局开场包要等部署完再应用。
var _deploy_done := false
## 小局结算面板（10 秒后自毁），同一时刻只留一块。
var _round_panel: Control = null
## 小局开场 3 秒准备的令牌：新一局/结算到来时自增，旧协程自行退出。
var _ready_token := 0
## 战役章节教学提示；只在战役关卡里创建，结算时停掉。
var _campaign_tutorial: Node = null
## 生涯训练第 1 张的操控教学；只在训练合同里创建。
var _career_tutorial: Node = null
## 训练场人物展示台面板：只有非生涯训练场才建。
var _character_booth: Node = null

# 已计奖的敌人 instance id，保证同一名敌人只结算一次击杀奖励。
var _counted_kills: Dictionary = {}
# 每日任务「狂暴下存活」：本段连续存活秒数与上次上报值；倒地/阵亡会把这一段清零。
var _boss_survive_acc := 0.0
var _boss_survive_sent := -1
# 每日任务「打断二阶段召唤」：Boss 累计打断次数，用来在打断成功时弹一次横幅。
var _boss_interrupt_seen := -1
# 一局只能结算一次：阵亡后即使小队随后清空也不再重复结算。
var _settled := false
## 本局是生涯合同：结算后按 R 回基地房间，而不是原地重开。
var _career_run := false
## 终局（第 60 张 Boss 战）：死守 3 分钟后弹三选一，禁用支援，击毙 Boss 即结算。
var _final_battle := false
var _final_choice_open := false
var _final_jammer: Node3D = null
## 训练关打靶教学：slot 1 / 4 要先打完全部靶才开放撤离。
var _training_targets_total := 0
var _training_hit_ids: Dictionary = {}
var _training_targets_cleared := false
## 训练关放行条件：slot 2 拾取、slot 3 部署三件；提示只在文字变化时弹一次。
var _training_gate_hint := ""
var _training_deploy_base := 0
## 这一局要求放几件（3 件或身上带的全部）：一件没带就跳过这一步，别卡死。
var _training_deploy_needed := 0
## 剧情物品只往当前 level 里摆一次：重建地图会换新的 level 实例，按实例 id 判重。
var _story_placed_level := 0
## 撤离区已经开放（训练关只开一次，避免每帧重复 set_extraction_only）。
var _training_opened := false
## 关卡/小队是否已就绪：headless 首次部署发生在 _ready 的 await 之前。
var _world_ready := false
## 任务行动启动请求曾因世界未就绪被推迟，等 _world_ready 后补发。
var _mission_begin_pending := false
## 本局战斗统计：武器在每颗弹丸开火/命中时累计 GameState.career_stats["shots"/"hits"]。
## 部署时记下基线，结算取差值即本局数据（口径与游戏内命中率一致，含霰弹逐弹丸计数）。
var _career_stats_shots0 := 0
var _career_stats_hits0 := 0
## Boss 入场每局只触发一次；_boss_intro_count 用于自检取证。
var _boss_intro_done := false
var _boss_intro_count := 0


func _ready() -> void:
	# 进图要建整张地图、摆敌人、烘焙导航、提交首帧渲染，实测七八秒。
	# 遮罩先挂上并画出一帧，后面这些重活就都落在它背后：
	# 同样的耗时，观感从「大厅画面冻住」变成「在部署战场」。
	await _begin_enter_overlay("正在部署战场…")

	# 手柄绑定在运行时补，不写进 project.godot，键鼠布局保持原样。
	if get_node_or_null("GamepadSupport") == null:
		var pad := GamepadSupport.new()
		pad.name = "GamepadSupport"
		add_child(pad)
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
		_training_armory = {
			"attachments": GameState.equipped_attachments.duplicate(),
			"carried_optics": GameState.carried_optics.duplicate(),
			"by_weapon": GameState.attachments_by_weapon.duplicate(true),
		}
	_player_vs_player = _pvp or _deathmatch
	# PVP 默认纯玩家对抗（0 敌人），死亡竞赛默认少量敌人；在第一次建图前就定好，
	# 避免部署台确认时因为 -1 -> 0/4 的默认值多做一次全图重建。
	# PVP 一律钉死 0：敌人数是死亡竞赛/清剿的参数，不能被上一局的选择带进对抗局。
	if _pvp:
		GameState.enemy_count_override = 0
	elif _deathmatch and GameState.enemy_count_override < 0:
		GameState.enemy_count_override = 4
	_has_enemies = GameState.enemy_count_override != 0 and not _training \
		and not GameState.career_training_safe()
	# PVP/死亡竞赛/训练场资金无限；联机设置由主机广播，单机恢复普通经济。
	GameState.infinite_funds = _player_vs_player or _training
	Net.scores_changed.connect(_check_win_condition)
	Net.death_loot_spawned.connect(_on_death_loot_spawned)
	if online:
		Net.world_params_changed.connect(_on_world_params_changed)
		Net.match_over.connect(_on_match_over)
		# 对局中主机退出/连接断开也要有提示并回大厅，不能留在战场里无结算。
		Net.connection_failed.connect(_on_net_connection_failed)
	# 每次进入对抗/死斗部署都重新自动分配出生点：上一局手选的标记不能跨局带走，
	# 否则后续对局两端可能被分到同一出生点/同一端（本次部署台里的手选仍会覆盖它）。
	GameState.pvp_spawn_chosen = false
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
	_has_enemies = GameState.enemy_count_override != 0 and not _training \
		and not GameState.career_training_safe()
	# 冒烟/自动测试跑在 headless 下，不读本地存档，避免测试状态被玩家进度覆盖。
	# 联机对局同样不读档：队友的存档不能覆盖本机的单机进度。
	if not online and DisplayServer.get_name() != "headless" and not GameState.skip_save_load:
		# 主菜单可能让玩家手选槽位；选过就按它读，否则对齐到最近写过的槽。
		var chosen := SaveSystem.take_pending_slot()
		if chosen > 0:
			SaveSystem.select_slot(chosen)
			SaveSystem.load(chosen)
		else:
			var slot_now := SaveSystem.ensure_slot()
			SaveSystem.select_slot(slot_now)
			SaveSystem.load()
	GameState.begin_mission()
	# 新一局开始先把上一局的部署物清干净：地雷/铁丝网/摄像头都不跨局保留，
	# 否则重开任务会带着上一张图的雷和新图重叠。
	DeployField.clear_all()

	_setup_environment()

	level = _make_level()
	level.name = "Level"
	add_child(level)
	# 分帧建图：阶段之间让出帧，遮罩的进度条能往前走。
	# 没有分帧版的建图器（例如网格预设图）退回同步构建，遮罩仍然挡在前面。
	if level.has_method("build_staged"):
		await level.build_staged(_on_build_step)
	else:
		_on_build_step(0.45, "正在建造战场")
		level.build()
	_place_story_items()
	_attach_doors(level)
	_built_map_size = _district_fingerprint()
	_built_enemy_count = GameState.enemy_count_override

	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.global_position = level.player_spawn
	# 带伤回基地再带进下一局：撤离时没处理的黑肢/骨折从出生就带着。
	GameState.career_apply_injuries(player)
	# 生涯：本局地图计数；上一局攒够 100 杀并掷中的特殊武器，开局在地图上刷一把。
	call_deferred("_career_round_start")
	# 训练场（含生涯训练单）需要玩家实例来接开火统计，建好后回调一次。
	if (_training or GameState.career_training_safe()) and level.has_method("attach_player"):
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

	# 音频：音乐分层 + 空间混响。HUD 每 0.25 秒通过 music_director 组推一次战斗状态。
	music_director = MusicDirectorScript.new()
	music_director.name = "MusicDirector"
	add_child(music_director)
	music_director.add_to_group("music_director")
	audio_director = AudioDirectorScript.new()
	audio_director.name = "AudioDirector"
	add_child(audio_director)
	audio_director.add_to_group("audio_director")
	audio_director.call("bind_player", player)
	audio_director.call("bind_level", level)

	# 演出：过场相机。挂在这里是因为部署完成后的开场推轨要用它。
	cinematic = CinematicScript.new()
	cinematic.name = "Cinematic"
	add_child(cinematic)
	cinematic.call("bind_player", player)

	# 联机 PVP：必须在 DeployScreen.setup() 之前建好，headless 下部署是同步完成的。
	if _pvp:
		match_flow = MatchFlowScript.new()
		match_flow.name = "MatchFlow"
		add_child(match_flow)
		match_flow.setup(self, player)
		match_flow.round_result.connect(_on_pvp_round_result)
		match_flow.round_begin.connect(_on_pvp_round_begin)

	var pause_menu := PauseMenu.new()
	pause_menu.name = "PauseMenu"
	add_child(pause_menu)

	var deploy := DeployScreen.new()
	deploy.name = "DeployScreen"
	add_child(deploy)
	# headless 下 setup() 会立刻部署并发出信号，必须先接再调用。
	deploy.deployed.connect(_on_deployed)
	deploy.setup(player)
	# 训练场的人物展示台：生涯训练不摆人偶，这里也不建面板。
	_setup_character_booth()

	var console := DebugConsole.new()
	console.name = "DebugConsole"
	add_child(console)
	console.setup(player, squad)

	# 导航烘焙完成后 AI 才能寻路，这里等一帧再启动。
	await get_tree().process_frame
	# 生涯局随机出生：等导航面同步后再挪人，随后激活的小队按新位置筛出生点，
	# 敌人不会刷在玩家脸上。部署台已经建好，这一步不影响它出现的时机。
	if (GameState.career_active() or GameState.career_pending) and not Net.online() \
			and not _deathmatch and not _training and not GameState.career_training_safe():
		await _wait_nav_ready()
		if is_instance_valid(player):
			player.global_position = _career_spawn_point()
	# 纯 PVP 不生成敌人；合作与死亡竞赛都要激活小队。
	if _has_enemies:
		# 敌人逐个生成（实测十几个要两秒），分帧后遮罩能继续推进度。
		await squad.activate_staged(_on_build_step)
	if Net.online():
		_setup_net()
	_world_ready = true
	_maybe_begin_mission()
	_finish_enter_overlay()


## 挂上过渡遮罩并画出一帧，之后那些同步重活就都落在它背后。
func _begin_enter_overlay(hint: String) -> void:
	_enter_overlay = EnterOverlayScript.new()
	_enter_overlay.name = "EnterOverlay"
	add_child(_enter_overlay)
	if _enter_overlay.has_method("set_progress"):
		_enter_overlay.set_progress(0.02, hint)
	# 先把这一帧画出来，否则遮罩要等重活干完才第一次出现。
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw


## 建图进度 → 遮罩进度条。
func _on_build_step(ratio: float, text: String) -> void:
	if _enter_overlay != null:
		_enter_overlay.set_progress(ratio, text)


## 首帧渲染要把这张图的网格与管线全部提交（实测两秒左右），
## 等两帧再淡出，这团时间也落在遮罩后面，玩家不会看到"部署台突然卡一下"。
func _finish_enter_overlay() -> void:
	if _enter_overlay == null:
		return
	var overlay := _enter_overlay
	_enter_overlay = null
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
	overlay.finish()
	# 开场推轨排在进入遮罩淡出之后：遮罩还在时拉镜头等于白演。
	_play_intro_shot()


## 开场推轨：从玩家背后高处斜降到他肩后。3.5 秒足够看清地形，也不会让玩家在空地上站太久。
## 训练合约不演——教程第一步就要玩家动鼠标，镜头抢控制权会打断它。
func _play_intro_shot() -> void:
	if cinematic == null or not is_instance_valid(cinematic) or player == null:
		return
	if DisplayServer.get_name() == "headless" or _pvp:
		return
	if GameState.career_training_safe():
		return
	var eye := player.global_position + Vector3.UP * 1.55
	var dir := -player.global_transform.basis.z
	dir.y = 0.0
	if dir.length() < 0.1:
		dir = Vector3(0.0, 0.0, -1.0)
	dir = dir.normalized()
	var side := Vector3(-dir.z, 0.0, dir.x)
	var focus := eye + dir * 9.0
	var started: bool = bool(cinematic.call("play_intro", [
		{"pos": eye + dir * -18.0 + Vector3.UP * 13.0 + side * 7.0, "look": focus},
		{"pos": eye + dir * -7.0 + Vector3.UP * 5.0 + side * 2.5, "look": focus},
		{"pos": eye + dir * -1.6 + Vector3.UP * 0.9, "look": focus},
	], 3.5))
	if not started:
		return
	# 运镜收尾后显式把鼠标交回给玩家：运镜期间若有别的流程改过鼠标状态，
	# 只靠演出自己还原会留下「视角能转、开火和瞄准没反应」的半残状态。
	await cinematic.finished
	if get_tree().paused or _settled or player == null or not is_instance_valid(player):
		return
	if not player.call("is_alive"):
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


## 训练闸门要放几件部署物：只有第 3 张是 3 件，其余不打闸门。
func _career_training_deploy_needed() -> int:
	if not GameState.career_training_safe():
		return 0
	return 3 if int(GameState.career_contract.get("slot", 0)) == 3 else 0


## 训练第 1 张的操控教学：WASD/鼠标/冲刺/瞄准/射击/换弹/交互，做到一步才进下一步。
## 只教「怎么动、怎么打」，不讲剧情；没有这层，第一次玩的人过了教程还是不会走路。
func _start_career_tutorial() -> void:
	if hud == null or player == null or not GameState.career_training_safe():
		return
	if _career_tutorial != null and is_instance_valid(_career_tutorial):
		return
	_career_tutorial = CareerTutorialScript.new()
	_career_tutorial.name = "CareerTutorial"
	add_child(_career_tutorial)
	_career_tutorial.setup(hud, player, int(GameState.career_contract.get("slot", 0)))


## 生涯训练合同（1–4）：靶场建图时已经按合同号摆好靶位、立好提示牌，
## 这里只把命中信号接到教学闸门上，并按张数放拾取物。
func _setup_career_training() -> void:
	if level == null or not GameState.career_training_safe():
		return
	if level.has_method("career_target_count"):
		if not level.is_connected("career_target_hit", _on_training_target_hit):
			level.connect("career_target_hit", _on_training_target_hit)
		_training_targets_total = int(level.career_target_count())
	_place_career_training_loot()


## 训练第 2 张要求「先拾取一件物资」，靶场零敌人，固定放两个拾取点：
## 一个在 25 米靶排、一个在 50 米靶排，顺路捡、不用回头找。
func _place_career_training_loot() -> void:
	if level == null or player == null:
		return
	if level.get_node_or_null("CareerTrainingLoot0") != null:
		return
	if Net.online() or not GameState.career_training_safe():
		return
	if int(GameState.career_contract.get("slot", 0)) != 2:
		return
	var spots := [Vector3(-3.0, 0.02, 53.0), Vector3(3.0, 0.02, 28.0)]
	for i in spots.size():
		var drop: Node = DroppedItemScript.new()
		drop.name = "CareerTrainingLoot%d" % i
		drop.call("setup", "bandage", String(Items.item("bandage").get("name", "压缩绷带")), 2)
		level.add_child(drop)
		if drop is Node3D:
			(drop as Node3D).global_position = spots[i]


## 剧情物品：按合同号取这一张该刷的几件，随机挑几栋有室内的房（住宅 / 商铺 / 公寓），
## 在室内 1.1 米边距内随机落点。同一档同一张图落点固定，重打不会换位置。
func _place_story_items() -> void:
	if level == null or not GameState.career_active():
		return
	if _story_placed_level == level.get_instance_id():
		return
	_story_placed_level = level.get_instance_id()
	var slot := int(GameState.career_contract.get("slot", 0))
	if slot < StoryItemsScript.FIRST_REAL_SLOT:
		return
	var wanted := StoryItemsScript.items_for_slot(int(GameState.career.seed_value), slot)
	if wanted.is_empty():
		return
	var houses: Array = []
	for raw_building in level.buildings:
		var building: Dictionary = raw_building
		var kind := String(building.get("kind", ""))
		if kind.begins_with("house") or kind.begins_with("shop") 				or kind.begins_with("apartment") or kind == "apartment":
			var size: Vector2 = building.get("size", Vector2.ZERO)
			if size.x >= 3.0 and size.y >= 3.0:
				houses.append(building)
	if houses.is_empty():
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = hash("%d:%d:story" % [int(GameState.career.seed_value), slot])
	# 洗一遍再取，几件物品尽量落在不同楼里。
	for i in range(houses.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var swap: Variant = houses[i]
		houses[i] = houses[j]
		houses[j] = swap
	var placed := 0
	for entry in wanted:
		var item_id := String(entry.get("id", ""))
		if GameState.career.story_found.has(item_id):
			continue
		var building: Dictionary = houses[placed % houses.size()]
		var size: Vector2 = building.get("size", Vector2.ZERO)
		var margin := maxf(0.6, minf(size.x, size.y) * 0.5 - 1.1)
		var local := Vector2(rng.randf_range(-margin, margin), rng.randf_range(-margin, margin))
		var rot := float(building.get("rot", 0.0))
		var center: Vector3 = building.get("center", Vector3.ZERO)
		var case_node: Node = StoryCaseScript.new()
		case_node.name = "StoryCase_%s" % item_id
		case_node.call("setup", item_id, String(entry.get("name", "剧情物品")), 1)
		level.add_child(case_node)
		if case_node is Node3D:
			(case_node as Node3D).global_position = Vector3(
				center.x + local.x * cos(rot) + local.y * sin(rot),
				0.06,
				center.z - local.x * sin(rot) + local.y * cos(rot))
		placed += 1


## 训练关的分步教学：每张合同先做完一件事，撤离区才开放。
## 1 / 4 张打完全部靶，2 张先捡一件物资，3 张先放三件部署物。
func _training_gate_ready() -> bool:
	if not GameState.career_training_safe():
		return true
	var slot := int(GameState.career_contract.get("slot", 0))
	match slot:
		1, 4:
			return _training_targets_total > 0 and _training_targets_cleared
		2:
			return GameState.career_run_loot > 0
		3:
			return _training_deploy_needed <= 0 \
				or GameState.career_stat_int("deployables") - _training_deploy_base >= _training_deploy_needed
	return true


## 还没做完时的提示；返回空串表示该放行了。
func _training_gate_text() -> String:
	var slot := int(GameState.career_contract.get("slot", 0))
	match slot:
		1, 4:
			if _training_targets_total <= 0 or _training_targets_cleared:
				return ""
			return "击倒全部训练靶（%d/%d）" % [_training_hit_ids.size(), _training_targets_total]
		2:
			if GameState.career_run_loot > 0:
				return ""
			return "先拾取一件物资"
		3:
			if _training_deploy_needed <= 0:
				return ""
			var placed := GameState.career_stat_int("deployables") - _training_deploy_base
			if placed >= _training_deploy_needed:
				return ""
			return "布置部署物（%d/%d）" % [placed, _training_deploy_needed]
	return ""


func _training_show_gate_hint() -> void:
	var text := _training_gate_text()
	if text == "" or text == _training_gate_hint:
		return
	_training_gate_hint = text
	if hud != null:
		hud.show_banner(text, 3.0)


func _on_training_target_hit(_head: bool, target: Node) -> void:
	if target == null or not is_instance_valid(target):
		return
	var id := target.get_instance_id()
	if _training_hit_ids.has(id):
		return
	_training_hit_ids[id] = true
	var n := _training_hit_ids.size()
	if hud != null and n < _training_targets_total:
		hud.show_banner("训练靶 %d/%d" % [n, _training_targets_total], 2.0)
	if n >= _training_targets_total and _training_targets_total > 0:
		_training_targets_cleared = true
		_request_mission_begin()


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
	# 反射也走天空：金属枪身、车窗、水面才有天光颜色，而不是引擎默认的灰底。
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.fog_enabled = true
	# 雾色跟地平线同色：远处街区"退进天空"，而不是糊一层独立的灰。
	env.fog_light_color = Color(0.72, 0.78, 0.86)
	env.fog_density = 0.006
	# 空气透视：雾色跟地平线同色，远处街区"退进天空"，而不是糊一层独立的灰。
	env.fog_aerial_perspective = 0.35
	# 太阳方向的散射：逆光时雾会亮成暖色，是"有太阳"最直观的证据。
	env.fog_sun_scatter = 0.25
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
	# 环境光遮蔽只压间接光，不要连受光面一起压：否则白天也像阴天。
	env.ssao_light_affect = 0.18
	# 边缘锐一点，接触阴影不会糊成一圈灰。
	env.ssao_sharpness = 0.98
	# 不做屏幕空间间接光（SSIL）默认为关，由画质/光影选项打开。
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
	# 屏幕混合的高光扩散更接近镜头光晕；加法混合会让整盏路灯糊成一个白球。
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.1
	# 不再把饱和度压到 0.7：废墟的灰靠光照分冷暖，压饱和度只会让昼夜一起变脏。
	env.adjustment_saturation = 1.0

	# ---- 高画质档基线 ----
	# SDFGI 与 SSIL 默认关，由 LightControl 按画质档打开：程序化关卡没法烘焙光照贴图，
	# SDFGI 是唯一能给"楼影里的间接光、墙根的颜色溢出"的东西，但它也是最贵的一档。
	env.sdfgi_enabled = false
	# 遮挡体让楼体真的挡住反弹光，否则室内会被室外天光"漏"进来，暗部发灰。
	env.sdfgi_use_occlusion = true
	env.sdfgi_cascades = 4
	# 0.2m 的探针间距：程序化楼体最小构件（窗框、女儿墙）约 0.4m，再粗就漏光。
	env.sdfgi_min_cell_size = 0.2
	env.sdfgi_max_distance = 140.0
	env.sdfgi_bounce_feedback = 0.6
	env.sdfgi_read_sky_light = true
	env.sdfgi_energy = 1.25
	env.sdfgi_normal_bias = 1.0
	env.sdfgi_probe_bias = 1.0
	env.ssil_enabled = false
	env.ssil_radius = 5.0
	env.ssil_intensity = 1.0
	env.ssil_normal_rejection = 1.0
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
	# 四级级联 + 220m：近处 8m 一级管接触阴影，最远 220m 兜住楼影。
	# 原来的单级正交把整张 288m 地图塞进一张 shadow map，近处必然锯齿、爬行、随相机抖动。
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_split_1 = 0.05
	_sun.directional_shadow_split_2 = 0.12
	_sun.directional_shadow_split_3 = 0.32
	_sun.directional_shadow_blend_splits = true
	_sun.directional_shadow_fade_start = 0.9
	_sun.directional_shadow_max_distance = 220.0
	# 半影模糊：真实阳光的阴影边缘是软的，硬切边是"廉价感"最大的来源。
	# 0.9 是高档基线（设置页「阴影」可以往柔里调）；再大近处接触阴影会烂成一片。
	_sun.shadow_blur = 0.9
	_sun.shadow_opacity = 1.0
	_sun.shadow_bias = 0.02
	# 原 1.5 的法线偏移会让投影与物体脱开（箱子像浮在半空），1.0 是漏光与脱开的平衡点。
	_sun.shadow_normal_bias = 1.0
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
		# 夜里没有太阳散射，雾只靠月光和环境色，散射设 0 才不会凭空发亮。
		env.fog_sun_scatter = 0.0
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
		# 白天逆光时雾被太阳染暖：光柱与远景的层次全靠这一项。
		env.fog_sun_scatter = 0.25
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
	# 生涯计时：只在真正跑关时累加，菜单和暂停不计。
	if _mission_running() and not get_tree().paused:
		GameState.career_best("playtime", GameState.career_stat("playtime") + delta)
	# 夜视/热成像开关会改变环境光照；只在状态切换的那一帧重设，避免每帧刷材质。
	var optic_day := GameState.night_mode and GameState.optic_device != ""
	if optic_day != _optic_day_applied:
		_optic_day_applied = optic_day
		apply_time_of_day()
		# 摘掉夜视/热像的同一帧补上夜间压暗：LightControl 只每秒轮询一次，
		# 不补这一下会先停在 apply_time_of_day 的夜间基准（环境光 0.75）上，
		# 黑天闪亮一拍才被压回 0.045。
		LightControl.apply_now()
	# 训练关的教学闸门：拾取/部署这类条件没有信号，靠每帧比对一次；放行后就只开一次撤离区。
	if not _settled and not _training_opened and _world_ready and GameState.career_training_safe():
		if _training_gate_ready():
			_request_mission_begin()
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
			# 战役友军击杀：_die 已经跳过结算，这里是兜底轮询，不能把同一具尸体再算一次。
			if enemy.has_meta("campaign_ally_kill"):
				continue
			GameState.on_enemy_killed(String(enemy.kind), Vector3.ZERO, id)
			# 生涯记账：用玩家当前武器与实际击杀距离。
			var wid := ""
			var dist := 0.0
			if player != null:
				if player.weapon != null and player.weapon.def != null:
					wid = String(player.weapon.def.id)
				dist = player.global_position.distance_to(enemy.global_position)
			GameState.record_kill(String(enemy.faction_id), wid, dist)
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
	# 训练场不生成敌人：改派系不该在靶场里刷出一队敌人。
	if _training:
		return
	# 玩家没改派系就不重建，省掉一次全队销毁重生成。
	if _last_faction == GameState.faction_id:
		return
	_last_faction = GameState.faction_id
	squad.respawn()
	_counted_kills.clear()


## 战役第 4 章：Boss 小队是精确编制（1 Boss + 3 护卫），额外 14 名塔利班
## 用运行时补刷挂进同一个 Squad。补刷会按 Squad.faction_id 取模板，所以临时切换派系。
## 用 meta 防重复：_on_deployed 只跑一次，但世界重建后 Squad 是新节点，需要重新补。
func _spawn_campaign_extras() -> void:
	if not GameState.campaign_active() or squad == null or level == null:
		return
	var ch: Dictionary = GameState.campaign_chapter()
	var count := int(ch.get("extra_count", 0))
	if count <= 0 or squad.has_meta("campaign_extras"):
		return
	var spawns := level.enemy_spawns
	if spawns.is_empty():
		return
	squad.set_meta("campaign_extras", true)
	var old_faction := squad.faction_id
	squad.faction_id = String(ch.get("extra_faction", "taliban"))
	for i in count:
		var idx := (i * 5 + 3) % spawns.size()
		var tries := 0
		while player != null and spawns[idx].distance_to(player.global_position) < 30.0 \
				and tries < spawns.size():
			idx = (idx + 1) % spawns.size()
			tries += 1
		squad.add_enemy("rifleman", spawns[idx])
	squad.faction_id = old_faction


## 战役友军：第 1 章配两名无敌 AI 跟随玩家、自己开枪，负责大部分击杀。
func _spawn_campaign_allies() -> void:
	if not GameState.campaign_active() or player == null or squad == null:
		return
	var count := int(GameState.campaign_chapter().get("allies", 0))
	if count <= 0 or not get_tree().get_nodes_in_group("campaign_allies").is_empty():
		return
	var basis := Basis(Vector3.UP, player.global_rotation.y)
	for i in count:
		var ally := CampaignAllyScript.new()
		ally.slot = i
		add_child(ally)
		var side := -1.0 if i % 2 == 0 else 1.0
		ally.global_position = player.global_position + basis * Vector3(side * 1.8, 0.1, 2.4)
		ally.bind(player, squad, i)


## 战役提示横幅：章节 tips 多为操作说明/非必要解释，默认不再自动弹出。
func _start_campaign_tutorial() -> void:
	return


## 训练场人物展示台：builder 只抛信号，建面板和开关都归这里管。
func _setup_character_booth() -> void:
	if not _training or GameState.career_training_safe():
		return
	if level == null or not level.has_method("character_stand"):
		return
	var stand: Node3D = level.call("character_stand")
	if stand == null:
		return
	_character_booth = CharacterBoothScript.new()
	_character_booth.name = "CharacterBooth"
	add_child(_character_booth)
	_character_booth.setup(player, stand)
	_character_booth.closed.connect(_on_character_booth_closed)
	if level.has_signal("stand_requested"):
		level.connect("stand_requested", _on_stand_requested)


## 玩家在人偶前按 F：开面板，并让 builder 停止抛请求、也不再处理挑战台的 F。
func _on_stand_requested() -> void:
	if _character_booth == null or not is_instance_valid(_character_booth):
		return
	if _character_booth.is_open():
		return
	_character_booth.open()
	if level != null:
		level.call("set_stand_open", true)


func _on_character_booth_closed() -> void:
	if level != null:
		level.call("set_stand_open", false)


## 换图/换尺寸会在原地重建关卡：面板还开着就先关，再绑到新的人偶上。
func _rebind_character_booth() -> void:
	if _character_booth == null or not is_instance_valid(_character_booth):
		return
	if _character_booth.is_open():
		_character_booth.close()
	if level != null and level.has_method("character_stand"):
		_character_booth.bind_stand(level.call("character_stand"))
	else:
		_character_booth.bind_stand(null)
	if level != null and level.has_signal("stand_requested") \
			and not level.is_connected("stand_requested", _on_stand_requested):
		level.connect("stand_requested", _on_stand_requested)


## 配置台关闭后收费。钱不够时不扣款，只提示，避免部署流程被旧界面卡住。
func _on_deployed() -> void:
	_deploy_done = true
	_reset_career_combat_stats()
	# 生涯合同在这一刻生效：配装已经定下来，整备费按真实携带估价，押金和佣金才算得准。
	# 不是生涯局（普通单人 / 联机 / 训练场）就把大厅可能残留的合同清掉，免得别的模式结算时误算。
	if GameState.career_pending:
		# 传真实整备费：押金与佣金都按这一趟实际扣的钱算，不再用估价。
		GameState.career_begin(GameState.deployment_setup_fee())
		_career_run = true
		# 训练合同 1–4 零敌人：靶场按合同号摆好靶，这里接命中信号并放拾取物。
		_setup_career_training()
		# 第 3 张要放三件部署物：由公司配发，不带就永远放不满，闸门绝不能放行。
		GameState.career_training_grant_kit()
		# 部署计数是全生涯累计的，记下本局起点才能算「这一局放了几件」。
		_training_deploy_base = GameState.career_stat_int("deployables")
		_training_deploy_needed = _career_training_deploy_needed()
	elif GameState.career_active():
		# 「继续游戏」恢复的那一单：钱和押金上次已经扣过，这里只把任务参数重新钉一遍。
		GameState.career_resume()
		_career_run = true
		_setup_career_training()
		GameState.career_training_grant_kit()
		_training_deploy_base = GameState.career_stat_int("deployables")
		_training_deploy_needed = _career_training_deploy_needed()
	else:
		GameState.career_abort()
	_start_career_tutorial()
	var console := get_node_or_null("DebugConsole")
	if console != null:
		console.reset_round()
	# 部署刚把医疗库存覆盖成这一趟的携带量：起搏器充能跟着刷新。
	# 顺序必须在 DeployScreen._deploy() 的 set_item_count 之后，这里正是那一刻。
	if player != null and player.has_method("refresh_defib"):
		player.refresh_defib()
	# 新一局从这里算起：一个 Main 场景实例只跑一局（_settled 置位后不复位；
	# deployed 只在 DeployScreen.setup() 确认部署时发一次，open() 也只有 setup 调），
	# 而「重开」一律是新场景（阵亡/清剿后按 R → reload_current_scene，
	# 比分结束 → 回大厅再进），所以必然再走一遍本函数。
	# 支援冷却存在 autoload Support 的 _player_cooldown 里，是 Time.get_ticks_msec()
	# 的绝对时间戳，autoload 不随场景重载销毁，不清就会把上一局的冷却带进新局。
	# 只清本地：冷却两端各自计时（support_director.request_support 里不替别人算），
	# 属于本地可用性状态，不需要广播；复位走 _respawn_deathmatch_player，不是新局，故意不清。
	# 防御式调用：reset_cooldowns() 可能还没落地，缺了也不能让部署流程炸掉。
	if Support.has_method("reset_cooldowns"):
		Support.reset_cooldowns()
	# 本局呼叫次数（每小局限次）同样存在 autoload 里，不随场景重载销毁。
	# PvP 由 match_flow 在每个小局开始时复位，单机没有小局概念，这里就是它的"新一局"。
	if Support.has_method("reset_round_uses"):
		Support.reset_round_uses()
	# 地图大小/敌人数是建图参数：单机和联机主机改了都要重建；联机客户端跟主机广播。
	var new_has_enemies := GameState.enemy_count_override != 0 and not _training \
		and not GameState.career_training_safe()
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
		_begin_enter_overlay_now("正在重建战场…")
		_rebuild_world()
		_finish_enter_overlay()
	apply_time_of_day()
	restart_squad()
	_last_faction = GameState.faction_id
	if squad != null and _has_enemies:
		squad.apply_night_gear(GameState.night_mode)
	_apply_time_cycle_setting()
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
		# 目标胜场由房主在部署台设置：主机广播，客户端只读。
		if Net.online() and multiplayer.is_server():
			Net.broadcast_win_target(GameState.match_target_wins)
		if match_flow != null:
			if Net.online() and multiplayer.is_server():
				match_flow.begin_series()
			else:
				# 客户端本地的小局序号也归零，新一场的第 1 局才不会被当成旧包丢掉。
				GameState.round_index = 0
				match_flow.request_state()
		if hud:
			hud.show_banner("玩家对抗 — 目标 %d 胜 ｜ 单局分差 %d" % [
				GameState.match_target_wins, GameState.win_kill_gap], 4.0)
		return
	# 训练场不收费：只练枪，不计经济也不计任务。
	if _training:
		if hud:
			hud.show_banner("训练场 — 自由练习，不扣费用", 3.0)
		return
	# 战役：固定配装、免部署费、免军械库门禁。额外敌人与教学提示必须在任务开始前就位。
	if GameState.campaign_active():
		_spawn_campaign_extras()
		_spawn_campaign_allies()
		_request_mission_begin()
		return
	# 整备费 + 已选保单的保费：显示与 charge_deployment() 的实扣必须是同一个数。
	var cost := GameState.deploy_total_cost()
	# 生涯局另收押金：成功全退，失败没收。余额检查要把押金算进去。
	var deposit := GameState.career_deposit if GameState.career_active() else 0
	var resumed := GameState.career_resuming
	GameState.career_resuming = false
	var paid := false
	if resumed:
		# 这一单的整备费与押金在上一局出击时已经扣了，继续打不能二次收费。
		paid = true
	elif GameState.infinite_funds or GameState.can_afford(cost + deposit):
		if GameState.charge_deployment() and GameState.career_charge_deposit():
			paid = true
	if paid:
		if hud and resumed:
			hud.show_banner("任务继续 — 离开房间开始任务", 3.5)
		elif hud:
			if deposit > 0:
				hud.show_banner("部署花费 $%d ｜ 押金 $%d ｜ 余额 $%d ｜ 离开房间开始任务" % [cost, deposit, GameState.credits], 3.5)
			elif cost > 0:
				hud.show_banner("部署花费 $%d ｜ 余额 $%d ｜ 离开房间开始任务" % [cost, GameState.credits], 3.5)
			else:
				hud.show_banner("装备就绪 — 离开房间开始任务", 3.5)
	else:
		if hud:
			if GameState.career_active():
				hud.show_banner("资金不足 — 部署与押金共需 $%d" % (cost + deposit), 3.0)
			else:
				hud.show_banner("资金不足 — 本次部署未扣款", 3.0)
		# 生涯局没钱不能出击：否则任务照开、佣金照发，等于白嫖一单。
		if GameState.career_active():
			return
	_request_mission_begin()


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
	if not _training_armory.is_empty():
		GameState.equipped_attachments.assign(_training_armory.get("attachments", []))
		GameState.carried_optics.assign(_training_armory.get("carried_optics", []))
		GameState.attachments_by_weapon = _training_armory.get("by_weapon", {})
	GameState.training_range = false


## 切回大厅前统一清掉暂停、鼠标和联机状态。
func _return_to_lobby() -> void:
	# 断线回调与比赛结束协程可能同时要求回大厅：只切一次场景。
	if _returning_to_lobby:
		return
	_returning_to_lobby = true
	# 生涯局中途回大厅不中止那一单：快照留着，「继续游戏」会回到这张图接着打。
	# 真换模式（清剿/训练）时由 _on_deployed() 的 career_abort() 收尾。
	GameState.career_pending = false
	GameState.career_auto_deploy = false
	get_tree().paused = false
	GameState.deploying = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if Net.online():
		Net.leave()
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


## 联机断开（主机退出/连接失败）：之前只有大厅监听这个信号，对局中客户端断线后
## 会留在 PvP 战场里无提示、不结算、死亡还能无限复活。现在提示后统一回大厅。
func _on_net_connection_failed(reason: String) -> void:
	if _returning_to_lobby:
		return
	if hud:
		hud.show_banner(reason + " — 正在返回大厅", 3.0)
	# 延迟一拍：信号来自 Net 的断线回调，等本帧收尾再切场景。
	call_deferred("_return_to_lobby")


## 单机部署时改了地图大小/敌人数：重建关卡、小队和导航，玩家保持在当前状态。
## 按当前模式与 GameState.map_id 创建关卡。联机不认自定义图：布局还没有网络同步。
## 临城街区：建完图给房屋门洞挂上能开合的门扇（scripts/game/door_system.gd）。
func _attach_doors(root: Node3D) -> void:
	if root == null or GameState.map_id != "district":
		return
	var doors := DoorSystemScript.new()
	doors.name = "DoorSystem"
	root.add_child(doors)


func _make_level() -> LevelBuilder:
	if _training:
		return TrainingRangeBuilderScript.new()
	# 生涯训练合同（1–4）走同一块靶场：靶位按合同号排，不再往城区图里插混凝土围栏。
	if GameState.career_training_safe() and not Net.online():
		var range_level: LevelBuilder = TrainingRangeBuilderScript.new()
		range_level.call("configure_career", int(GameState.career_contract.get("slot", 1)))
		return range_level
	if GameState.map_id == "custom" and not Net.online():
		var grid = GridMapBuilderScript.new()
		grid.configure(MapStoreScript.load_named(GameState.custom_map_name))
		return grid
	# 远郊长街：固定 32×64 格（128×256 米）的荒漠长图，和临城共用同一套瓦片建图。
	# 尺寸写死在预设里，所以部署台的「地图大小」对它无效（UI 会置灰）。
	# 废弃工厂：随工程分发的固定尺寸预设，直接走常规地图列表，不占自定义图下拉。
	if GameState.map_id == "ind04":
		# 废弃工厂不再读固定 JSON：按部署台选的「地图大小」现场生成
		# 瓦片底图 + 模块化房间，三张尺寸共用同一套区域/门/楼梯规则。
		var factory_grid := GridMapBuilderScript.new()
		factory_grid.configure(Ind04GenScript.new().build(GameState.map_size))
		return factory_grid
	if GameState.map_id == "longstreet":
		# 远郊长街：三档只改长度（32×48 / 32×64 / 32×96 格 = 128×192 / 128×256 /
		# 128×384 米），布局由同一份 tools/gen_presets.py 的 build_longstreet(rows)
		# 生成，所以除了长短之外完全一样。
		var longstreet := MapStoreScript.load_named("远郊长街_%s" % GameState.map_size)
		if longstreet.is_empty():
			longstreet = MapStoreScript.load_named(LONGSTREET_PRESET)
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
	# 生涯训练单固定用靶场：按合同号记指纹，避免和上一张的城区图比出一次整树重建。
	if GameState.career_training_safe():
		return "career_training:%d" % int(GameState.career_contract.get("slot", 1))
	if GameState.map_id == "custom" and not Net.online():
		return "custom"
	if GameState.map_id == "district":
		return GameState.map_size
	if GameState.map_id == "longstreet":
		return "longstreet:" + GameState.map_size
	if GameState.map_id == "ind04":
		return "ind04:" + GameState.map_size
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
	_place_story_items()
	_attach_doors(level)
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
	if _has_enemies:
		squad.activate()
	if hud != null:
		hud.bind(player, squad)
	var boundary := get_node_or_null("BoundaryGuard")
	if boundary != null:
		boundary.setup(player, level, hud)
	_rebind_character_booth()
	var console := get_node_or_null("DebugConsole")
	if console != null:
		console.squad = squad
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
	# 混响按新关卡的建筑重新判定空间。
	if audio_director != null and is_instance_valid(audio_director):
		audio_director.call("bind_player", player)
		audio_director.call("bind_level", level)
	if GameState.mission_op:
		_mark_world_ready_deferred()
	else:
		_world_ready = true
		_maybe_begin_mission()


## 只挂遮罩、不等帧：重建是同步的，等帧反而会让调用点在重建之前就继续往下跑。
func _begin_enter_overlay_now(hint: String) -> void:
	_enter_overlay = EnterOverlayScript.new()
	_enter_overlay.name = "EnterOverlay"
	add_child(_enter_overlay)
	if _enter_overlay.has_method("set_progress"):
		_enter_overlay.set_progress(0.02, hint)


## 任务行动只在单机、非 PVP/死亡竞赛、非训练场成立。
func _mission_op_allowed() -> bool:
	# 训练合同没有敌人，但要走一条「开局即撤离」的任务链，不能被 mission_op 挡住。
	var training := GameState.career_training_safe()
	if not GameState.mission_op and not training:
		return false
	# 联机合作/PVP/死亡竞赛一律排除：目标与刷兵尚未做网络同步。
	if Net.online() or _player_vs_player:
		return false
	if _training or GameState.training_range:
		return false
	if not _has_enemies and not training:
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
	# 训练合同：不摆目标、不刷敌人，做完这一张的教学动作就去撤离区结束本单。
	if GameState.career_training_safe():
		if not _training_gate_ready():
			_training_show_gate_hint()
			return
		if _training_opened:
			return
		_training_opened = true
		_training_gate_hint = ""
		# 撤离点钉在靶场尽头：打完靶往前走，走到才算离场。
		if level != null and level.has_method("career_extraction_point"):
			mission_director.set_extraction_override(level.career_extraction_point())
		mission_director.set_extraction_only(String(GameState.career_contract.get("title", "训练")))
		mission_director.start()
		return
	# 生涯合同：目标也按合同 kind 钉死，不能再用随机洗牌——否则「破坏设施」的活
	# 可能派成清剿，简报和目标对不上。extract 类没有对应目标类型，走到撤离区即算完成。
	if GameState.career_active():
		var ckind := String(GameState.career_contract.get("kind", ""))
		var ctitle := String(GameState.career_contract.get("title", "合同"))
		var forced := String(CAREER_MISSION_KINDS.get(ckind, ""))
		# 终局：第 60 张 Boss 战。它不走普通 boss 的「斩首」映射，单独一套流程。
		_final_battle = ckind == "boss" 				and int(GameState.career_contract.get("slot", 0)) >= CareerContractsScript.CONTRACT_TOTAL
		# set_forced_plan 形参是 Array[String]，普通 [x] 字面量是无类型数组会炸。
		var plan_kinds: Array[String] = []
		if _final_battle:
			# 只钉「死守据点」：击毙 Boss 由 _on_boss_killed 单独收场，
			# 摆两条必做目标会让撤离分支永远差一条，变成打不赢的局。
			plan_kinds.append(MissionDefsScript.OBJECTIVE_HOLDOUT)
			mission_director.manual_extraction = true
		elif forced != "":
			plan_kinds.append(forced)
		# 带情报的合同（斩首、固定 48/59、情报保底位上的任意类型）都要多一个情报目标：
		# 情报不是每种 kind 的默认目标，不补这一条，标记就永远拿不到。
		# 补进来的情报目标算「可选」：不打也能撤离，免得清场时顺路白送，
		# 结局 C 要的 15 份情报得自己绕过去拿。合同本身就是情报活（kind=intel）时除外，
		# 那种情况情报就是这一单的主目标，设成可选会让开局就能直接撤离。
		var optional_kinds: Array[String] = []
		if not _final_battle and bool(GameState.career_contract.get("intel", false)) and forced != "intel":
			plan_kinds.append("intel")
			optional_kinds.append("intel")
		if plan_kinds.is_empty():
			# 纯撤离合同：没目标，开局直接去撤离区。
			mission_director.set_extraction_only(ctitle)
		else:
			mission_director.set_forced_plan(plan_kinds, ctitle, true, optional_kinds)
		if _final_battle:
			_setup_final_battle()
	# 战役目标与撤离规则由章节表钉死，不走随机刷新。
	if GameState.campaign_active():
		var ch: Dictionary = GameState.campaign_chapter()
		var plan_title := "第 %s 章 %s" % [String(ch.get("id", "")), String(ch.get("name", ""))]
		mission_director.set_forced_plan(GameState.campaign.objective_kinds(), plan_title,
			bool(ch.get("extraction", true)))
	mission_director.start()
	# Boss 遭遇（固定 #10/#60 与按 cadence 插入的额外场）：开局稳定后播一次入场演出。
	_maybe_play_boss_intro()


## 新一局部署完成时快照开火/命中基线并清 Boss 入场标记（同一 Main 实例只跑一局，仍显式复位）。
func _reset_career_combat_stats() -> void:
	_career_stats_shots0 = GameState.career_stat_int("shots")
	_career_stats_hits0 = GameState.career_stat_int("hits")
	_boss_intro_done = false
	_boss_intro_count = 0


## 汇总本局 summary 的四项战斗数据：kills / elapsed（秒）/ shots / hits，
## 同时喂给普通结算摘要与 career_settle，字段名固定供 career_result 读取。
func _collect_career_run_stats(summary: Dictionary) -> Dictionary:
	return {
		"kills": int(summary.get("kills", 0)),
		"elapsed": float(GameState.mission_elapsed()),
		"shots": maxi(0, GameState.career_stat_int("shots") - _career_stats_shots0),
		"hits": maxi(0, GameState.career_stat_int("hits") - _career_stats_hits0),
	}


## Boss 入场：每个 Boss 局只触发一次。信号先发（headless 也记录触发次数）；
## 非 headless 时用 cinematic.play_boss_intro 做短促推进镜头 + 名卡 + 震屏，
## 播完恢复鼠捕；ESC 可跳过，cinematic 收尾会恢复相机与玩家控制。
func _maybe_play_boss_intro() -> void:
	if _boss_intro_done or _settled or not GameState.boss_wars:
		return
	if squad == null or not is_instance_valid(squad) or not is_instance_valid(squad.commander):
		return
	_boss_intro_done = true
	_boss_intro_count += 1
	var boss_title := "暗影指挥官" if _final_battle else "暗影 · 处决者"
	var subtitle := "终局 ｜ 死守三分钟，结清所有账" if _final_battle else "Boss 遭遇 ｜ 击毙目标后撤离"
	if GameState.career_active():
		var ctitle := String(GameState.career_contract.get("title", ""))
		if ctitle != "":
			subtitle = "%s ｜ %s" % [ctitle, subtitle]
	boss_intro_triggered.emit(boss_title)
	if DisplayServer.get_name() == "headless" or _pvp:
		return
	if cinematic == null or not is_instance_valid(cinematic) or player == null or not is_instance_valid(player):
		return
	var boss_node: Node3D = squad.commander as Node3D
	if boss_node == null:
		return
	var boss_pos: Vector3 = boss_node.global_position
	var right: Vector3 = boss_node.global_transform.basis.x
	right.y = 0.0
	if right.length() < 0.1:
		right = Vector3.RIGHT
	right = right.normalized()
	var back: Vector3 = boss_node.global_transform.basis.z
	var focus: Vector3 = boss_pos + Vector3.UP * 1.35
	# 三段推进：从侧后方 4 米多的中景压到身侧 1 米多的近景，始终把 Boss 放在画面中心。
	var points: Array = [
		{"pos": boss_pos + right * 4.2 + Vector3.UP * 2.6 - back * 2.0, "look": focus},
		{"pos": boss_pos + right * 2.4 + Vector3.UP * 1.9 - back * 1.2, "look": focus},
		{"pos": boss_pos + right * 0.4 + Vector3.UP * 1.55 + back * 0.8, "look": focus},
	]
	var started := bool(cinematic.call("play_boss_intro", points, boss_title, subtitle, 2.4))
	if not started:
		return
	await cinematic.finished
	if Input.mouse_mode == Input.MOUSE_MODE_VISIBLE and player != null and is_instance_valid(player):
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _maybe_begin_mission() -> void:
	if _mission_begin_pending:
		_request_mission_begin()


## 世界重建后等一帧：导航地图同步与 Squad.activate 都已完成，再开始任务。
func _mark_world_ready_deferred() -> void:
	await get_tree().process_frame
	_world_ready = true
	_maybe_begin_mission()


## 导航服务器把烘焙好的面同步上来之前，map_get_closest_point 会把任何点都算到原点。
## 先确认固定出生点能贴上导航面，再开始采样，否则每次都只能回退。
## 按墙钟等最多 60 秒：无头环境和慢机器上同步可能晚好几百帧，数帧数会提前放弃，
## 结果就是随机出生悄悄退回固定点（玩家看到的现象是「每局都在同一个地方」）。
## 连续起两个无头进程（lint 后紧接着自检）时烘焙会明显变慢，8 秒实测不够。
func _wait_nav_ready() -> void:
	if level == null:
		return
	var nav := get_world_3d().navigation_map
	var started := Time.get_ticks_msec()
	var deadline := started + 60000
	var rebaked := 0
	while Time.get_ticks_msec() < deadline:
		# 把排队的导航改动强制同步一次，不用等服务器自己的节奏。
		NavigationServer3D.map_force_update(nav)
		if NavigationServer3D.map_get_iteration_id(nav) > 0:
			var snapped := NavigationServer3D.map_get_closest_point(nav, level.player_spawn)
			if snapped.distance_to(level.player_spawn) < 3.0:
				return
		# 烤出来的面不含出生点：隔一秒补烤一次，最多三次。空壳导航面同步得再好也没用，
		# 只在等待里干等，玩家看到的永远是固定出生点。
		if rebaked < 3 and Time.get_ticks_msec() - started > (rebaked + 1) * 1000:
			if level.has_method("force_rebake"):
				level.call("force_rebake")
				rebaked += 1
		await get_tree().physics_frame
	print("NAV: 等待导航面超时 iter=%d anchor=%s" % [
		NavigationServer3D.map_get_iteration_id(nav), str(level.player_spawn)])


## 生涯局开局随机出生：在地图可走区域里抽一个点，要求
## ①与固定出生点在导航图上连通（不会落进四面封死的院子）；
## ②离所有敌人出生点足够远（配合 Squad 的 45 m 过滤，进图眼前没有人）；
## ③距固定出生点至少 12 m 的路径长度，保证这局确实换了进图方向。
func _career_spawn_point() -> Vector3:
	if level == null:
		return Vector3.ZERO
	var anchor: Vector3 = level.player_spawn
	if not (GameState.career_active() or GameState.career_pending) or Net.online() \
			or _deathmatch or _training or GameState.career_training_safe():
		return anchor
	var nav := get_world_3d().navigation_map
	if NavigationServer3D.map_get_iteration_id(nav) <= 0:
		return anchor
	var raw_bounds: Variant = level.get("play_bounds")
	var bounds: Rect2 = raw_bounds if raw_bounds is Rect2 \
		else Rect2(anchor.x - 48.0, anchor.z - 48.0, 96.0, 96.0)
	var enemy_points: Array = []
	var raw_spawns: Variant = level.get("enemy_spawns")
	if raw_spawns is Array:
		enemy_points = raw_spawns
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var safe := 30.0
	for attempt in 120:
		# 抽不到就每 40 次放宽一档对敌人的距离要求，最后仍回退固定出生点。
		if attempt > 0 and attempt % 40 == 0:
			safe = maxf(14.0, safe - 8.0)
		var probe := Vector2(
			rng.randf_range(bounds.position.x + 6.0, bounds.end.x - 6.0),
			rng.randf_range(bounds.position.y + 6.0, bounds.end.y - 6.0))
		var snapped := NavigationServer3D.map_get_closest_point(nav, Vector3(probe.x, anchor.y, probe.y))
		if Vector2(snapped.x, snapped.z).distance_to(probe) > 2.0:
			continue
		var separated := true
		for e in enemy_points:
			var ep: Vector3 = e
			if Vector2(ep.x - snapped.x, ep.z - snapped.z).length() < safe:
				separated = false
				break
		if not separated:
			continue
		var path := NavigationServer3D.map_get_path(nav, anchor, snapped, true)
		if path.is_empty():
			continue
		if path[path.size() - 1].distance_to(snapped) > 2.5:
			continue
		var walked := 0.0
		for i in range(1, path.size()):
			walked += path[i - 1].distance_to(path[i])
		if walked < 12.0:
			continue
		return Vector3(snapped.x, snapped.y + 0.15, snapped.z)
	return anchor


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


## 按当前任务时段决定是否启动轮换。训练场不轮换。
func _apply_time_cycle_setting() -> void:
	var allowed := not _training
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
		else ("ind04:" + map_size if map_id == "ind04" \
		else (map_size if map_id == "district" else "ruined"))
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
		_begin_enter_overlay_now("正在重建战场…")
		_rebuild_world()
		_finish_enter_overlay()
		apply_time_of_day()
		if squad != null and _has_enemies:
			squad.apply_night_gear(GameState.night_mode)
		if _player_vs_player:
			_apply_pvp_spawn()


func _on_player_died() -> void:
	if _match_over:
		return
	# 小局结算阶段已经锁定，不再重复上报/结算，否则会多算一局。
	if match_flow != null and match_flow.in_settlement():
		return
	# 一层防抖：即使死亡信号在同一帧重复发出，也不能重复爆装或重置复活计时。
	if _dm_respawn_timer >= 0.0:
		return
	if _player_vs_player:
		# 死亡竞赛阵亡即爆装（只能靠捡空投/地面武器升级）；PVP 保留物品。
		if _deathmatch:
			_drop_death_inventory()
		# PVP/死亡竞赛不结算：上报击杀归属，按可调复活时间重生。
		if Net.online():
			Net.report_death(Net.last_attacker_id)
			# 这一杀可能刚好触发小局结算/淘汰判局：结算横幅优先，别再弹重生提示。
			if match_flow != null and match_flow.in_settlement():
				return
			# “禁用玩家增援”一条命制：阵亡即本小局淘汰，不再进入重生计时。
			# 主机已把淘汰广播给所有端；只剩一人时 match_flow 会判这一小局结束，
			# 下一局 round_begin 再统一复活。
			if GameState.rule_no_player_reinforce:
				if hud:
					hud.show_banner("阵亡 — 本小局无增援，等待下一局", 3.0)
				return
		# 单人死亡竞赛：本地记 AI 的击杀数，差值决定胜负。
		if _deathmatch and not Net.online():
			GameState.dm_ai_kills += 1
			_on_solo_dm_score_changed()
		# 单机模式勾了“禁用玩家增援”：一条命，阵亡即判负收场。
		if GameState.rule_no_player_reinforce and not Net.online():
			if _deathmatch and not _match_over:
				_solo_match_over(false, GameState.dm_player_kills - GameState.dm_ai_kills)
			elif hud:
				hud.show_banner("阵亡 — 本局无增援", 3.0)
			return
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
	# 生涯合同一律按「目标 + 撤离」判胜负：清空敌人不得直接结算，
	# 否则任务机制（布点、情报、撤离）整局都被跳过。
	if GameState.career_active():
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
	# 生涯斩首合同：击毙只算完成目标，仍要走撤离结算，不能一枪结束整局。
	if GameState.career_active():
		# 终局例外：Boss 一倒这局就直接收场，不必再往回跑（第 60 张没有撤离前置）。
		if _final_battle:
			GameState.career_final_resolution = "kill"
			GameState.grant_special_weapon("ash12")
			GameState.career_bump("boss_kills", 1)
			GameState.profile.report_quest("boss", 1)
			_settle(true, 0.0, "暗影指挥官已击毙")
		return
	# 每日任务 Boss 两项：只在这一局真结算时计。无伤要看结算前的标记，
	# _settle 之后场景会重开，读不到本局的受伤记录。
	var boss_ctx := GameState._daily_ctx()
	GameState.daily.report("boss_kill", 1, boss_ctx)
	GameState.career_bump("boss_kills", 1)
	if player != null and is_instance_valid(player) and not bool(player.get("took_damage_session")):
		GameState.daily.report("boss_no_damage", 1, boss_ctx)
	# 升级树「特殊任务」门槛：击毙 Boss 一次即可解锁 fal 这类终局武器。
	GameState.profile.report_quest("boss", 1)
	_settle(true, 0.0, "Boss 已击毙")


## 终局布置：全场支援压制 + 监听死守目标完成。
## 干扰器是个隐藏 Node3D，只借用 JammerField 的半径判定，不给它血量：
## 这一关的设计就是「叫不到支援」，玩家打不掉它。
func _setup_final_battle() -> void:
	if mission_director == null:
		return
	if not mission_director.objective_completed.is_connected(_on_final_objective_completed):
		mission_director.objective_completed.connect(_on_final_objective_completed)
	# 重建地图会换 level 实例，旧干扰器跟着旧场景一起没了，这里重摆一台。
	if _final_jammer != null and is_instance_valid(_final_jammer):
		return
	var anchor: Node = level if level != null else self
	var jammer := Node3D.new()
	jammer.name = "FinalSupportJammer"
	jammer.visible = false
	anchor.add_child(jammer)
	_final_jammer = jammer
	JammerFieldScript.register(Vector3.ZERO, FINAL_JAM_RADIUS, jammer)


## 死守 3 分钟到点：弹三选一。选完之前树是暂停的，敌人不会趁机推。
func _on_final_objective_completed(index: int) -> void:
	if not _final_battle or _settled or _final_choice_open:
		return
	if mission_director == null or index < 0 or index >= mission_director.objectives.size():
		return
	var obj: Dictionary = mission_director.objectives[index]
	if String(obj.get("kind", "")) != MissionDefsScript.OBJECTIVE_HOLDOUT:
		return
	_open_final_choice()


## 终局三选一的展示文案（纯函数，便于自检）：结局名唯一取自 RESOLUTION_ENDINGS，
## 情报/档案不达标时写明差额。credits 传 GameState.credits，intel_found/story_found 取自生涯档案。
static func final_choice_items(credits: int, intel_found: int, story_found: int) -> Array[Dictionary]:
	var cost: int = CareerContractsScript.ESCAPE_COST
	var can_escape: bool = credits >= cost
	var can_intel: bool = intel_found >= CareerContractsScript.INTEL_TOTAL and story_found >= CareerContractsScript.STORY_REQUIRED
	var name_escape := String(CareerContractsScript.ENDING_NAMES.get(String(CareerContractsScript.RESOLUTION_ENDINGS["escape"]), ""))
	var name_intel := String(CareerContractsScript.ENDING_NAMES.get(String(CareerContractsScript.RESOLUTION_ENDINGS["intel"]), ""))
	var name_kill := String(CareerContractsScript.ENDING_NAMES.get(String(CareerContractsScript.RESOLUTION_ENDINGS["kill"]), ""))
	var intel_lack := ""
	var intel_gap: int = maxi(0, CareerContractsScript.INTEL_TOTAL - intel_found)
	var story_gap: int = maxi(0, CareerContractsScript.STORY_REQUIRED - story_found)
	if intel_gap > 0:
		intel_lack += "情报还差 %d 份（%d/%d）" % [intel_gap, intel_found, CareerContractsScript.INTEL_TOTAL]
	if story_gap > 0:
		if intel_lack != "":
			intel_lack += "；"
		intel_lack += "档案还差 %d 件（%d/%d）" % [story_gap, story_found, CareerContractsScript.STORY_REQUIRED]
	var intel_detail := "结局「%s」：档案齐了才有谈判的资格。" % name_intel if can_intel else "结局「%s」：%s，还谈不成。" % [name_intel, intel_lack]
	var escape_detail := "结局「%s」：付钱走人，这单到此为止。" % name_escape if can_escape else "结局「%s」：钱不够（还差 $%d），船不会来。" % [name_escape, maxi(0, cost - credits)]
	return [
		{"id": "escape", "label": "叫船撤离 · $%d" % cost, "detail": escape_detail, "enabled": can_escape},
		{"id": "intel", "label": "摊开情报，让他收手", "detail": intel_detail, "enabled": can_intel},
		{"id": "fight", "label": "继续打，击毙暗影指挥官", "detail": "结局「%s」：他死了，这一单才算真正结清。" % name_kill, "enabled": true},
	]


func _open_final_choice() -> void:
	if _final_choice_open or _settled:
		return
	_final_choice_open = true
	var items: Array[Dictionary] = final_choice_items(int(GameState.credits), int(GameState.career.intel_found), (GameState.career.story_found as Array).size())
	var panel := ChoicePanelScript.new()
	add_child(panel)
	panel.show_choices("接应已到", "船长只等最后三分钟。", items, _on_final_choice)


func _on_final_choice(id: String) -> void:
	_final_choice_open = false
	match id:
		"escape":
			if not GameState.spend(CareerContractsScript.ESCAPE_COST):
				# 按钮在钱不够时是禁用的，走到这里只可能是钱在面板开着时被扣掉了。
				_open_final_choice()
				return
			GameState.career_final_resolution = "escape"
			mission_director.force_extraction()
		"intel":
			GameState.career_final_resolution = "intel"
			_play_final_intel_scene()
		_:
			# 继续打：关掉面板就回到战斗，死守目标不再触发第二次。
			pass


## 情报谈判过场：指挥官接到上级电话，丢下一句狠话撤走，玩家趁空档上船。
## 走 cinematic 的对白演出；无头/演出被占用时直接切撤离，不能把玩家卡在原地。
func _play_final_intel_scene() -> void:
	var played := false
	if cinematic != null and is_instance_valid(cinematic) and player != null 			and DisplayServer.get_name() != "headless":
		var eye := player.global_position + Vector3.UP * 1.65
		var dir := -player.global_transform.basis.z
		dir.y = 0.0
		if dir.length() < 0.1:
			dir = Vector3(0.0, 0.0, -1.0)
		dir = dir.normalized()
		var focus := eye + dir * 6.0
		var lines: Array[String] = [
			"频道里换了一个人：灰隼，你手上那叠纸，我烧了三年。",
			"他停了两秒：董事会已经知道我在哪儿了。这单，我不接了。",
			"远处传来引擎声，暗影小队开始登机。",
			"「下次见面，我不会再带命令来。」",
		]
		played = bool(cinematic.call("play_dialogue", [
			{"pos": eye + dir * -4.0 + Vector3.UP * 2.2, "look": focus},
			{"pos": eye + dir * -1.5 + Vector3.UP * 2.4, "look": focus},
			{"pos": eye + Vector3.UP * 1.8, "look": focus},
		], lines, 9.0))
	if played:
		await cinematic.finished
	if mission_director != null and is_instance_valid(mission_director):
		mission_director.force_extraction()


## 任务行动结束。只有撤离成功才结算；失败与重建中止都由阵亡/重建链路自己处理。
func _on_mission_ended(success: bool) -> void:
	if not success:
		return
	var bonus := 0.0
	if mission_director != null and is_instance_valid(mission_director):
		bonus = float(mission_director.call("time_bonus"))
	# 撤离拉远：镜头从玩家当前位置后撤升高，再弹结算面板。
	if cinematic != null and is_instance_valid(cinematic):
		cinematic.call("play_outro", player)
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
	# 道具/部署物随背包一起爆掉，装备槽也要清，否则复活后 HUD 仍显示"已带"。
	GameState.equipped_equipment = ""
	GameState.equipped_deployable = ""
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
	if GearDefs.is_equipment(id) or GearDefs.is_deployable(id):
		return GearDefs.display_name(id)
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
	# 小局结算/开场锁定期不许复活计时插进来，等 round_begin 统一复位。
	if _round_locked:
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
	# 纯 PVP 的胜负改由 MatchFlow 按"本小局击杀"结算；这里不再整场直接结束。
	if _pvp and match_flow != null:
		match_flow.try_finish_round()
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
	# 死亡竞赛没有 _settle（不做清剿结算），但打完一局也该把这一局的收益/配装落盘。
	# 只写当前活动槽，联机局不写（奖励是本地的，不该覆盖单机存档）。
	if not Net.online() and not GameState.skip_save_load and SaveSystem.save():
		if hud:
			hud.show_banner("已自动保存（存档 %d）" % SaveSystem.current_slot, 3.0)
	await get_tree().create_timer(7.0).timeout
	if Net.online():
		Net.leave()
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


## ---- 联机 PVP 小局：结算与开场（所有端走同一条路径）----

func _on_pvp_round_result(payload: Dictionary) -> void:
	if not _pvp or _match_over:
		return
	# 结算 10 秒锁操作；MatchFlow 主机在 deadline 后开下一局。
	# 令牌自增：正在跑的"准备倒计时"协程必须立刻作废，否则会一秒后把锁解开。
	_ready_token += 1
	_set_round_locked(true)
	_dm_respawn_timer = -1.0
	_show_round_panel(payload)
	var winner_id := int(payload.get("winner_id", 0))
	if winner_id == Net.local_id() or (not Net.online() and winner_id == 1):
		GameState.record_map_win(_career_map_key())
	var winner := "你" if winner_id == Net.local_id() 		else String(payload.get("winner_name", "玩家"))
	var wins_line := _team_wins_text(payload.get("team_wins", {}))
	var overtime := " ｜ 加时" if bool(payload.get("overtime", false)) else ""
	if bool(payload.get("match_over", false)):
		_on_pvp_series_over(payload, winner, wins_line)
		return
	if hud:
		hud.show_banner("第 %d 小局 — %s 获胜（%d 杀，分差 %d）%s\n本场胜场：%s\n10 秒后下一局" % [
			int(payload.get("round_index", 0)), winner,
			int(payload.get("round_kills", 0)), int(payload.get("gap", 0)),
			overtime, wins_line], 10.0)


## 弹小局结算面板（左战报 / 右下一局配装），10 秒到自动关闭，不阻塞倒计时。
## 生涯：本局地图键 + 保底特殊武器落地。训练场不计。
func _career_round_start() -> void:
	if _training or player == null:
		return
	GameState.record_map_play(_career_map_key())
	var pending := GameState.take_pending_special_drop()
	if pending == "":
		return
	var def: WeaponDef = WeaponDefs.by_id(pending)
	var drop: Node = DroppedItemScript.new()
	drop.call("setup", pending, def.display_name if def != null else pending, 1)
	add_child(drop)
	if drop is Node3D:
		(drop as Node3D).global_position = player.global_position + player.global_basis.z * -3.0


func _career_map_key() -> String:
	return "%s_%s" % [GameState.map_id, GameState.map_size]


func _show_round_panel(payload: Dictionary) -> void:
	if _round_panel != null and is_instance_valid(_round_panel):
		_round_panel.queue_free()
	_round_panel = RoundResultScript.new()
	var local_team := ""
	if Net.online():
		local_team = "slot_%d" % Net.slot_of(Net.local_id())
	add_child(_round_panel)
	_round_panel.show_result(payload, local_team)


func _on_pvp_series_over(payload: Dictionary, winner: String, wins_line: String) -> void:
	_match_over = true
	_ready_token += 1
	_set_round_locked(true)
	if hud:
		hud.show_banner("比赛结束 — %s 赢下系列赛 ｜ %s ｜ 即将返回大厅" % [
			winner, wins_line], 7.0)
	if DisplayServer.get_name() == "headless":
		return
	await get_tree().create_timer(7.0).timeout
	_return_to_lobby()


func _on_pvp_round_begin(index: int, payload: Dictionary) -> void:
	if not _pvp or _match_over:
		return
	# 还在部署台：先不解除锁定/传送，等本端 deploy 完用 request_state 再补应用。
	if not _deploy_done:
		return
	_dm_respawn_timer = -1.0
	if _round_panel != null and is_instance_valid(_round_panel):
		_round_panel.queue_free()
	_round_panel = null
	_clear_round_temp_objects()
	_set_round_locked(false)
	if player != null:
		_apply_pvp_spawn()
		player.revive_at(player.global_position)
	var equipped := _apply_round_loadout(payload)
	# 结算面板里改好的投掷物/医疗/支援携带量在这里落到库存与玩家身上，
	# 否则面板改动只写 GameState 字段，新一局不生效。
	_apply_round_supplies()
	# 开局 3 秒准备：先冻结操作并倒计时，倒计时结束才真正开打。
	_begin_round_ready(index, payload, equipped)


## 结算阶段锁定玩家输入与移动；复用死亡锁定的同一组开关。
## keep_mouse：锁定期间保持鼠标捕获（开场准备用，避免光标飘到屏幕中间）。
func _set_round_locked(locked: bool, keep_mouse := false) -> void:
	_round_locked = locked
	if player == null or not is_instance_valid(player):
		return
	player.velocity = Vector3.ZERO
	player.set_process_input(not locked)
	player.set_process_unhandled_input(not locked)
	player.set_physics_process(not locked)
	player.set_process(not locked)
	if player.weapon != null and is_instance_valid(player.weapon):
		player.weapon.set_process(not locked)
	if keep_mouse:
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if locked 		else Input.MOUSE_MODE_CAPTURED


## 小局开场准备：冻结操作 + 每秒倒计时，时间到自动解锁。
## 时长取主机给的 ready_unix_msec 折算（各端起跑线一致），没有该字段时按 3 秒。
func _begin_round_ready(index: int, payload: Dictionary, equipped: bool) -> void:
	if player == null or not is_instance_valid(player):
		return
	_ready_token += 1
	var token := _ready_token
	# 优先用主机给的相对时长 ready_ms（不依赖两端时钟同步）；
	# 旧包没有该字段才退回 Unix 绝对时间折算。
	var wait_msec := MatchFlowScript.READY_MS
	if payload.has("ready_ms"):
		wait_msec = clampi(int(payload.get("ready_ms", MatchFlowScript.READY_MS)),
			0, MatchFlowScript.READY_MS)
	else:
		var ready_unix := int(payload.get("ready_unix_msec", 0))
		if ready_unix > 0:
			var now_unix := int(Time.get_unix_time_from_system() * 1000.0)
			wait_msec = clampi(ready_unix - now_unix, 0, MatchFlowScript.READY_MS)
	_set_round_locked(true, true)
	var left := int(ceil(float(wait_msec) / 1000.0))
	var extra := " ｜ 配装已更新" if equipped else ""
	while left > 0:
		if hud:
			hud.show_banner("第 %d 小局 — %d 秒后开始%s\n目标 %d 胜" % [
				index, left, extra, GameState.match_target_wins], 1.05)
		await get_tree().create_timer(1.0).timeout
		if token != _ready_token or _match_over:
			return
		left -= 1
	if token != _ready_token or _match_over:
		return
	_set_round_locked(false)
	if hud:
		hud.show_banner("第 %d 小局 — 开始！" % index, 1.0)


## 主机派发的下一局配装；没有派发就沿用当前，返回是否真的换了枪。
func _apply_round_loadout(payload: Dictionary) -> bool:
	if player == null:
		return false
	var loadouts: Dictionary = payload.get("loadouts", {})
	var entry: Dictionary = loadouts.get(Net.local_id(), {})
	if entry.is_empty():
		return false
	var raw_ids: Array = entry.get("weapon_ids", [])
	var raw_keys: Array = entry.get("slot_keys", [])
	if raw_ids.is_empty() or raw_ids.size() != raw_keys.size():
		return false
	var ids: Array[String] = []
	var keys: Array[String] = []
	for i in raw_ids.size():
		ids.append(String(raw_ids[i]))
		keys.append(String(raw_keys[i]))
	GameState.deployed_weapon_ids = ids
	GameState.deployed_slot_keys = keys
	_apply_round_attachments(entry.get("attachments", {}))
	player.equip_weapons(ids)
	if player.weapon != null:
		player.weapon.rebuild_magazines()
	return true


## 把主机派发的"下一局配件覆盖"套到当前配装上。
## 空串表示卸下该槽（面板里点"卸下"就是它），没提到的槽保持原样 —— 未改就沿用。
func _apply_round_attachments(raw: Dictionary) -> void:
	if raw == null or typeof(raw) != TYPE_DICTIONARY:
		return
	for raw_wid in raw.keys():
		var wid := String(raw_wid)
		var slots = raw[raw_wid]
		if typeof(slots) != TYPE_DICTIONARY:
			continue
		var merged: Dictionary = {}
		if GameState.attachments_by_weapon.has(wid):
			merged = (GameState.attachments_by_weapon[wid] as Dictionary).duplicate()
		for raw_slot in slots.keys():
			var slot := String(raw_slot)
			var aid := String(slots[raw_slot])
			if aid == "":
				merged.erase(slot)
			else:
				merged[slot] = aid
		if merged.is_empty():
			GameState.attachments_by_weapon.erase(wid)
		else:
			GameState.attachments_by_weapon[wid] = merged


## 结算面板只改本端 GameState 的携带字典（投掷物/医疗/支援标记弹），没有走主机派发。
## 新小局开始时把它落到库存与玩家身上：投掷物/医疗按携带量重设库存，
## 支援标记弹重读 support_carry_by_type，否则上一局花掉后数量一直是旧值。
func _apply_round_supplies() -> void:
	for raw_id in GameState.THROWABLE_IDS:
		var tid := String(raw_id)
		var want := int(GameState.deployed_throwables.get(tid, 0))
		GameState.set_item_count(tid, want if GameState.throwable_available(tid) else 0)
	for raw_id in GameState.MEDICAL_IDS:
		var mid := String(raw_id)
		var want_med := int(GameState.deployed_medical.get(mid, 0))
		GameState.set_item_count(mid, want_med if GameState.medical_available(mid) else 0)
	GameState.clamp_support_carry()
	if player != null and is_instance_valid(player) and player.has_method("reset_round_supplies"):
		player.reset_round_supplies()
	if player != null and is_instance_valid(player) and player.has_method("refresh_defib"):
		player.refresh_defib()


## 清上一小局遗留的临时物：掉落箱、投掷物、烟雾、支援设备、弹孔、部署物。
func _clear_round_temp_objects() -> void:
	if not is_inside_tree():
		return
	# 部署物（地雷/铁丝网/摄像头）同样不跨小局保留：以前这里漏了它，
	# PvP 第二小局起上一局的地雷还在场，还占着每人每回合数量上限。
	DeployField.clear_all()
	for group in ["dropped_item", "grenades", "smoke_clouds", "support_beacons",
			"jammer_devices"]:
		for node in get_tree().get_nodes_in_group(group):
			if is_instance_valid(node) and not node.is_queued_for_deletion():
				node.queue_free()
	# 弹孔池在下次开火时会重建失效引用，清掉后不会留旧弹孔。
	var hit_fx := get_node_or_null("/root/HitFx")
	if hit_fx != null:
		var holes: Variant = hit_fx.get("_holes")
		if holes is Array:
			for hole in holes:
				if is_instance_valid(hole):
					hole.queue_free()


func _team_wins_text(wins: Variant) -> String:
	if not (wins is Dictionary):
		return ""
	var parts: Array[String] = []
	for i in 4:
		var key := "slot_%d" % i
		if (wins as Dictionary).has(key):
			parts.append("%d号位 %d胜" % [i + 1, int(wins[key])])
	return " ｜ ".join(parts)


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
	# 结算音先切：音乐层走胜利/失败主题，别让战斗层压着结算面板。
	if music_director != null and is_instance_valid(music_director):
		music_director.call("play_result", cleared)

	# 章节名要在 complete_campaign_chapter() 清掉 active_chapter 之前抓下来。
	var camp_ch: Dictionary = GameState.campaign_chapter() if GameState.campaign_active() else {}
	if not _pvp:
		_poll_kills()
	var save_note := ""
	var summary := GameState.settle_mission(cleared, time_bonus)
	SaveSystem.record_mission(cleared)
	# 本局战斗统计：kills 来自 settle_mission，elapsed 取真实任务计时，shots/hits 取武器累计的本局差值。
	var career_run_stats := _collect_career_run_stats(summary)
	summary.merge(career_run_stats, true)

	# 生涯合同：赢拿佣金、输没收押金并记一笔责任扣款，摘要写进 last_summary 给大厅看。
	var career_note := ""
	if GameState.career_active():
		# 先记战伤再结算：结算面板要显示这次带回来的伤，医疗险也按这一局新添的伤赔。
		if cleared:
			GameState.career_capture_injuries(player)
		var csum := GameState.career_settle(cleared, -1, "", career_run_stats)
		if not csum.is_empty():
			var panel := CareerResultScript.new()
			add_child(panel)
			panel.show_summary(csum)

	# 战役进度：通关记录 + 四章全通的一次性奖励；阵亡/中途退出不结算。
	var camp_note := ""
	if GameState.campaign_active():
		var camp_label := "第 %s 章 %s" % [String(camp_ch.get("id", "")), String(camp_ch.get("name", ""))]
		if cleared:
			var result := GameState.complete_campaign_chapter()
			if int(result.get("credits", 0)) > 0:
				camp_note = " ｜ 战役全通 +$%d" % int(result.get("credits", 0))
			elif bool(result.get("first_clear", false)):
				camp_note = " ｜ %s 完成 · 战役进度 %d/4" % [
					camp_label, (result.get("completed", []) as Array).size()]
			else:
				camp_note = " ｜ %s 重玩 · 无战役奖励" % camp_label
		else:
			GameState.abort_campaign_chapter()
			camp_note = " ｜ %s 失败 · 本章未结算" % camp_label

	# 存档放在生涯/战役结算之后：佣金、经验、战利品折现与战役通关奖励都是上面两段才入账的。
	# 早存只会把这一局的收益写成内存里的中间值，退出游戏就回滚。
	# headless 冒烟测试里的阵亡/清剿不落盘，避免测试状态覆盖玩家真实进度；
	# 联机结算同样不落盘：只影响本地奖励，不应该写回单机存档。
	if not Net.online() and DisplayServer.get_name() != "headless" and not GameState.skip_save_load:
		# 写回"当前活动槽"：ensure_slot 只会对齐到最近一次读/写的槽，
		# 不会把 2 号存档的进度写进 1 号，别改成固定槽位。
		var saved_slot := SaveSystem.ensure_slot()
		if SaveSystem.save():
			save_note = " ｜ 已自动保存（存档 %d）" % saved_slot

	if _campaign_tutorial != null and is_instance_valid(_campaign_tutorial):
		_campaign_tutorial.stop()

	if hud:
		var killed := int(summary.get("kills", 0))
		var total := int(summary.get("total", 0))
		# 生涯局按 R 是回基地（见 _restart_or_base），横幅不能写「重新开始」。
		var retry_hint := "按 R 返回基地" if _career_run else "按 R 重新开始"
		if cleared:
			var head := success_text if success_text != "" else "区域清剿完成"
			hud.show_banner("%s — 击杀 %d · 结算 $%d%s%s%s — %s" % [
				head, killed, total, career_note, camp_note, save_note, retry_hint])
		else:
			hud.show_banner("阵亡 — 击杀 %d · 结算 $%d%s%s%s — %s" % [
				killed, total, career_note, camp_note, save_note, retry_hint])
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


## 生涯局收尾后按 R 回基地（基地里换装、看账单、接下一单）；其它模式照旧原地重开。
func _restart_or_base() -> void:
	if _career_run:
		get_tree().change_scene_to_file("res://scenes/base_room.tscn")
		return
	get_tree().reload_current_scene()


func _input(event: InputEvent) -> void:
	# 放在 _input 而不是 _unhandled_input：GUI 阶段只要有控件拿着焦点就会把 R 吃掉，
	# 阵亡后按 R 什么都没发生就是这么来的。
	if not event.is_action_pressed("reload"):
		return
	# 生涯局结算后敌人可能还活着（撤离成功时），也要能按 R 回基地。
	if _settled and _career_run:
		_restart_or_base()
		return
	# PVP/死亡竞赛死亡后走复活计时，按 R 不能把整局重置；只有清剿模式允许重开。
	if not _player_vs_player and not player.is_alive():
		_restart_or_base()
	elif not _player_vs_player and _has_enemies and squad.all_dead():
		_restart_or_base()
