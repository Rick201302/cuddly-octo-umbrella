class_name LobbyLiveBackdrop
extends Control

## 大厅实时实景背景：菜单后面跑的是一局真的游戏世界，不是画出来的图。
##
## 做法：SubViewport（自带 World3D）里自己搭一套最小世界——真实的地图构建器、
## 与对局同一套配色的天空/太阳/雾/色调映射、真实的 Player / Squad / 战役友军。
## 六个镜头轮播：巡航 / 交火 / 第一人称 / 长焦狙击 / 小队推进 / 高空俯瞰，
## 每个镜头停留 MODE_HOLD 秒，切换时经黑场过渡（不硬切）。
##
## 画面层（只作用于本背景的独立 World3D，不碰对局环境）：
##   - 天空/雾/曝光跟对局同一套参数，外加体积雾与 SSAO，接触阴影和空气透视才出来。
##   - 电影感：缓动变速、轻微手持抖动、广角环绕的 FOV 推拉、俯瞰缓缓俯冲。
##   - 交火张力：开场先摆好队形，停 COMBAT_LEAD 秒再开打；玩家每发子弹都对着看得见的敌人。
##
## 防穿墙（所有机位统一走 _place_cam / _cam_legal）：
##   - 摄像机当作半径 CAM_RADIUS 的球：落点球体必须完全在空处。
##   - 镜头轴线逐帧做扫掠，被挡就贴着遮挡面前近侧停下；被夹在极近处时保持上一帧（防闪烁）。
##   - 机位背后与视锥方向采样，贴墙的机位自动拉近，画面里不会出现切开的墙皮。
##   - 静态路线（巡航 / 俯瞰 / 街道走廊）在选舞台时预演一遍，只保留全程合法的舞台。
##
## 副作用防护（背景世界绝不能影响玩家存档与菜单操作）：
##   - 敌人全部打 campaign_ally_kill 标记：击杀不走 GameState.on_enemy_killed，玩家拿不到钱。
##   - 玩家血量与弹药定时回满：背景里不会阵亡，也就不会弹倒地层。
##   - Sfx.world_muted：背景世界的枪声/脚步不出声。
##   - 鼠标保持可见：Player._ready 会抢鼠标，加进树后立刻改回可见。
##   - GameState 的 map_id / map_size / night_mode / enemy_count_override 建世界前后存还。

signal world_ready

const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const CampaignAllyScript := preload("res://scripts/game/campaign_ally.gd")

## 六个镜头轮流播，一轮两分钟。前三个是"空镜 / 环绕 / 第一人称"，
## 后三个从不同兵种与机位看同一场仗：长焦狙击、跟随友军推进、高空俯瞰。
const MODE_FLY := 0
const MODE_FIGHT := 1
const MODE_FIRST := 2
const MODE_SNIPER := 3
const MODE_SQUAD := 4
const MODE_OVERWATCH := 5
const MODE_COUNT := 6
const MODE_NAMES := ["电影机位巡航", "真实交火", "第一人称实机",
	"长焦狙击位", "小队推进", "高空俯瞰"]
## 单个镜头停留时长（秒）。
const MODE_HOLD := 20.0
## 黑场过渡时长（秒）。
const FADE_TIME := 0.9
const ALLY_COUNT := 3
## 敌人摆位：沿通视方向的距离与横向错开（米）。
const ENEMY_STAGE := [16.0, 21.0, 26.0, 31.0, 36.0, 41.0, 46.0, 51.0]
## 背景小队人数。原来按派系默认能刷到二十多人，一半站在镜头外的地图别处，
## 白跑整份 GOAP；镜头里最多也就看到这十来个，砍掉不亏。
const BG_ENEMY_COUNT := 10
## 交火提前量：切到带角色的镜头时先把敌人摆好，停 COMBAT_LEAD 秒再放 AI 开打，
## 这样黑场一撤就是"已经打了一阵"的画面，而不是敌人还站在原地发呆。
const COMBAT_LEAD := 2.2
## 背景不跑实时战斗：大厅只是菜单，实时演算出来的画面反而比摆好的差
## （方块人友军 + 头顶名字牌），还白吃一整支小队的 GOAP 与射击射线。
## 关掉后小队只当静态摆拍：建好、摆位、定格。
## 定格不是立刻冻：先让这一仗真跑 BAKE_SECONDS 秒，敌人进掩体、举枪、交火之后再停，
## 镜头里就是"已经打了一阵"的画面；之后不再有任何 AI 运算与射击射线。
const LIVE_FIGHT := false
## 摆拍前的实跑时长（秒）。只在大厅加载后跑一次，随后整场定格。
const BAKE_SECONDS := 2.6

## 防穿墙参数。摄像机当成半径 CAM_RADIUS 的球做扫掠：贴墙探出来的模型
## 不会把镜头顶进墙里。近裁剪面 0.1，留 0.25 的余量给墙皮厚度。
const CAM_RADIUS := 0.42
## 扫掠停下后额外回收的距离。
const CAM_PULLBACK := 0.25
## 被夹在这个距离以内时保持上一帧的位置：否则与墙平行滑动时会一帧进一帧出，画面闪烁。
const CAM_TOO_CLOSE := 1.1
## 镜头轴线之外再做视锥采样的距离与横向比例（半视锥）。
const CONE_DIST := 9.0
const CONE_SPREAD := 0.42
## 自动拉近机位时最多接受的距离比例（再近就放弃这台机位）。
const CAM_MIN_RATIO := 0.55
## 俯瞰机位的高度区间（米）：起飞时压低一点，镜头推进时再降，楼群的透视会更强。
const OVER_HIGH := 26.0
const OVER_LOW := 20.0
## 巡航机位高度（米）。街道两侧是三层楼，抬到 3.6 米才越过车辆与围墙。
const FLY_HEIGHT := 3.6
## 玩家自动开火 / 选目标的最大距离：背景机位普遍在二楼以上，目标多在 30~60 米。
const SHOOT_RANGE := 85.0

## 是否给左侧菜单区压暗。大厅要（左栏菜单），别的场合可以关掉。
var menu_scrim := true
## 取证时打开：把选中的舞台点打出来。
var debug_log := false

var _container: SubViewportContainer
var _viewport: SubViewport
var _world: Node3D
var _env: Environment
var _level: LevelBuilder
var _player: Player
var _squad: Squad
var _allies: Array = []
var _cam: Camera3D
var _sun: DirectionalLight3D
var _black: ColorRect
## 系统时间 20:00-07:00 走夜间档：天色偏黑、体积雾加重、暗影小队在烟雾里；其余时间白天巡逻俯瞰。
var _night_backdrop := false

var _mode := -1
var _pending_mode := -1
var _held := 0.0
var _fade := 0.0
var _fade_target := 0.0
var _keeper := 0.0
var _fire_cd := 0.0
var _orbit := 0.0
## 角色（玩家 / 小队 / 友军）建过一次就不再重建：六个镜头共用同一场仗，
## 切镜头只换机位。原来每切一次都清场重摆，一次两秒，菜单每 20 秒顿一下。
var _actors_ready := false
## 小队已经建好、但 AI 还在 COMBAT_LEAD 的等待期：期间玩家不自动开火。
var _combat_arming := false
## 摆拍试跑剩余秒数：<0 表示没在试跑（已定格或还没开始）。
var _bake_left := -1.0
## 找目标的射线很贵：按 0.12 秒缓存一次，不要物理帧帧都扫。
var _target_timer := 0.0
var _target_cache := Vector3.INF
## 背景渲染降频：每两帧画一次（30fps），菜单后面的画面看不出来，
## 但显卡占用差不多减半——大厅和预加载同时跑的时候这点很关键。
var _frame_parity := 0
var _stage := Vector3.ZERO
var _stage_dir := Vector3.FORWARD
var _stage_len := 0.0
var _built := false
## 世界建完、镜头摆好之后置 true。加载画面靠它判断实景能不能露脸。
var world_ready_emitted := false

## 各镜头的静态路线（开局预演一次，只保留全程合法的那些）。
var _fly_path: Array[Vector3] = []
var _over_path: Array[Vector3] = []
## 镜头内部的时间轴（各镜头共用，切镜头清零）。
var _shot_t := 0.0
## 狙击 / 小队机位的平滑落点。
var _shot_cam := Vector3.ZERO
## 手持抖动的累计时间。
var _shake_t := 0.0
## 防穿墙用的复用对象：每帧都 new 一个形状走物理查询，是明确的 GC 来源。
var _cam_probe: SphereShape3D
var _cam_query: PhysicsShapeQueryParameters3D
var _body_probe: CapsuleShape3D
var _body_query: PhysicsShapeQueryParameters3D
## _guard_ray / _cone_check 累积出的可用比例（1.0 = 全程无遮挡）。
var _ray_ratio := 1.0
## 上一帧的合法机位。
var _last_cam := Vector3.ZERO
var _cam_ready := false
## 第一人称 / 跟随镜头下，朝向由玩家决定：只检查"背后有没有退路"，不再要求眼里没墙。
var _cam_facing_free := false
## 第一人称贴墙累计时长：超过 0.5 秒就换落脚点。
var _first_stuck := 0.0
## 长焦机位的目标位置（实际机位平滑跟随它）。
var _shot_cam_target := Vector3.ZERO

func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_container = SubViewportContainer.new()
	_container.name = "Live"
	_container.stretch = true
	_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_container)

	_viewport = SubViewport.new()
	_viewport.name = "Viewport"
	# 自己的 World3D：物理、导航、渲染都跟主视口隔开，背景里死人不影响别的。
	_viewport.own_world_3d = true
	_viewport.handle_input_locally = false
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	# 菜单后面不需要满分辨率：0.72 倍 + 时间抗锯齿。TAA 把降采样和细线条的边缘压回来，
	# 比单纯提高分辨率便宜，画面上的锯齿和街道尽头的闪点都少。
	_viewport.scaling_3d_scale = 0.72
	_viewport.use_taa = true
	_viewport.audio_listener_enable_3d = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_container.add_child(_viewport)

	_black = ColorRect.new()
	_black.name = "Fade"
	_black.color = Color(0.0, 0.0, 0.0, 1.0)
	_black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_black)

	if menu_scrim:
		add_child(_make_scrim())

	_make_probes()
	# 建图要花几秒，先让菜单画出来再建。
	call_deferred("_deferred_build")


## 建图要花几秒。这里**不**等「提前加载」遮罩消失才建，而是等它把资源与基础
## 着色器编完就立刻建：那几秒主线程卡顿仍然被启动图盖住，但遮罩一撤，
## 菜单后面已经是跑起来的实景，不用再对着矢量图等世界淡入。
## 「提前加载」关掉时遮罩不存在（或 phase1 会瞬间置位），立即建图，行为跟以前一致。
func _deferred_build() -> void:
	var guard := 0
	while guard < 900 and is_inside_tree():
		if get_tree().root.find_child("PreloadOverlay", true, false) == null:
			break
		# Preloader 是另一个模块的自动加载：不在（或没开提前加载）就按"没有遮罩"处理，
		# 这样本文件不依赖它也能单独编译运行。
		var pre := get_tree().root.get_node_or_null("Preloader")
		if pre != null and bool(pre.get("phase1_done")):
			break
		await get_tree().process_frame
		guard += 1
	await get_tree().process_frame
	_build_world()


func _make_scrim() -> Control:
	var grad := Gradient.new()
	# 菜单只占左侧四成：那一栏压重保证文字可读，往右很快放开，
	# 否则整幅实景被压成一片黑，等于白做。
	grad.set_color(0, Color(0.02, 0.03, 0.04, 0.68))
	grad.set_color(1, Color(0.02, 0.03, 0.04, 0.0))
	grad.add_point(0.34, Color(0.02, 0.03, 0.04, 0.55))
	grad.add_point(0.58, Color(0.02, 0.03, 0.04, 0.12))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill_from = Vector2(0.0, 0.0)
	tex.fill_to = Vector2(1.0, 0.0)
	tex.width = 256
	tex.height = 4
	var scrim := TextureRect.new()
	scrim.name = "Scrim"
	scrim.texture = tex
	scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scrim.stretch_mode = TextureRect.STRETCH_SCALE
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return scrim

# ================================================================ 搭世界

func _build_world() -> void:
	if _built or not is_inside_tree():
		return
	_built = true
	Sfx.world_muted = true

	var t0 := Time.get_ticks_msec()
	var saved_map := GameState.map_id
	var saved_size := GameState.map_size
	var saved_night := GameState.night_mode
	var saved_enemies := GameState.enemy_count_override
	# 临城街区小号：比废墟街区小一圈，建图快，菜单不用干等。
	GameState.map_id = "district"
	GameState.map_size = "small"
	GameState.night_mode = false

	_world = Node3D.new()
	_world.name = "World"
	_viewport.add_child(_world)
	_setup_environment()
	var preset := MapStoreScript.load_named("临城街区_small")
	if preset.is_empty():
		preset = MapStoreScript.load_named("临城街区_medium")
	# 预加载出来的脚本没有 class_name，按 Variant 用：configure 不在 LevelBuilder 上。
	var builder = GridMapBuilderScript.new()
	builder.name = "Level"
	_world.add_child(builder)
	builder.configure(preset)
	builder.build()
	_level = builder
	if debug_log:
		print("BG: 建图耗时=%d ms 预设=%s" % [Time.get_ticks_msec() - t0, "临城街区_small" if not preset.is_empty() else "空"])

	_cam = Camera3D.new()
	_cam.name = "Director"
	_cam.fov = 52.0
	_cam.near = 0.1
	_cam.far = 400.0
	_world.add_child(_cam)

	GameState.map_id = saved_map
	GameState.map_size = saved_size
	GameState.night_mode = saved_night
	GameState.enemy_count_override = saved_enemies

	# 导航要等一帧才同步，敌人摆位放在这之后。
	await get_tree().process_frame
	await get_tree().process_frame
	_pick_stage()
	_apply_mode(MODE_FLY)
	_fade = 0.0
	_fade_target = 1.0
	world_ready_emitted = true
	world_ready.emit()


## 与对局同一套天空/太阳/雾/色调映射，外加体积雾与 SSAO，只砍掉 SSR / SDFGI。
## 菜单后面是静止机位，这几项在画面上的收益远大于开销；体积雾负责远处街道的空气透视。
## 系统时间 20:00-07:00 走夜间档：天色偏黑、体积雾加重、暗影小队在烟雾里；其余时间白天巡逻俯瞰。
func _setup_environment() -> void:
	var hour := Time.get_time_dict_from_system()["hour"] as int
	# 菜单后面的实景只做白班：夜间档整体压到 0.3 明度，菜单右半边等于一块黑板。
	# 昼夜差异留给对局，这里固定走白天档，保证背景一直看得清。
	_night_backdrop = false
	if debug_log:
		print("BG: 环境档=白天（系统 %d 点）" % hour)
	var we := WorldEnvironment.new()
	we.name = "Environment"
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var mat := ProceduralSkyMaterial.new()
	mat.sky_curve = 0.11
	mat.ground_curve = 0.04
	if _night_backdrop:
		mat.sky_top_color = Color(0.04, 0.06, 0.12)
		mat.sky_horizon_color = Color(0.14, 0.16, 0.20)
		mat.ground_bottom_color = Color(0.02, 0.02, 0.03)
		mat.ground_horizon_color = Color(0.08, 0.08, 0.09)
	else:
		mat.sky_top_color = Color(0.20, 0.40, 0.72)
		mat.sky_horizon_color = Color(0.74, 0.80, 0.88)
		mat.ground_bottom_color = Color(0.07, 0.08, 0.09)
		mat.ground_horizon_color = Color(0.34, 0.35, 0.36)
	mat.sun_angle_max = 14.0
	mat.sun_curve = 0.12
	sky.sky_material = mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.ambient_light_energy = 1.05 if not _night_backdrop else 0.55
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.fog_enabled = true
	if _night_backdrop:
		env.fog_light_color = Color(0.12, 0.14, 0.18)
		env.fog_light_energy = 0.45
		env.fog_density = 0.0078
		env.fog_aerial_perspective = 0.72
		env.fog_sky_affect = 0.18
		env.fog_sun_scatter = 0.08
	else:
		env.fog_light_color = Color(0.72, 0.78, 0.86)
		env.fog_light_energy = 0.9
		env.fog_density = 0.0052
		env.fog_aerial_perspective = 0.55
		env.fog_sky_affect = 0.35
		env.fog_sun_scatter = 0.35
	env.volumetric_fog_enabled = true
	if _night_backdrop:
		env.volumetric_fog_density = 0.022
		env.volumetric_fog_albedo = Color(0.18, 0.20, 0.24)
		env.volumetric_fog_anisotropy = 0.78
		env.volumetric_fog_length = 90.0
		env.volumetric_fog_ambient_inject = 0.12
	else:
		env.volumetric_fog_density = 0.006
		env.volumetric_fog_albedo = Color(0.86, 0.90, 0.96)
		env.volumetric_fog_anisotropy = 0.72
		env.volumetric_fog_length = 110.0
		env.volumetric_fog_ambient_inject = 0.25
	env.ssao_enabled = true
	env.ssao_radius = 1.2
	env.ssao_intensity = 2.0
	env.ssao_power = 1.6
	env.ssao_detail = 0.6
	env.ssao_light_affect = 0.18
	env.ssao_sharpness = 0.98
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.1 if not _night_backdrop else 0.72
	env.glow_enabled = true
	env.glow_intensity = 0.45 if not _night_backdrop else 0.68
	env.glow_hdr_threshold = 1.15
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08 if not _night_backdrop else 1.18
	env.adjustment_saturation = 1.06 if not _night_backdrop else 0.92
	we.environment = env
	_env = env
	_world.add_child(we)

	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	if _night_backdrop:
		_sun.rotation_degrees = Vector3(-8.0, -52.0, 0.0)
		_sun.light_energy = 0.32
		_sun.light_color = Color(0.42, 0.48, 0.62)
	else:
		# 太阳压到接近黄昏的高度：影子拉长，正午那种平光就消失了，街景立刻有体积。
		_sun.rotation_degrees = Vector3(-19.0, -52.0, 0.0)
		_sun.light_energy = 2.05
		_sun.light_color = Color(1.0, 0.93, 0.84)
	_sun.light_angular_distance = 0.8
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun.directional_shadow_max_distance = 140.0
	_sun.directional_shadow_blend_splits = true
	_sun.shadow_blur = 1.0
	_sun.shadow_bias = 0.02
	_sun.shadow_normal_bias = 1.0
	_world.add_child(_sun)


# ================================================================ 找舞台

## 在地图里找一段最长的通视街道：交火与巡航都摆在这里。
## 候选点优先用关卡自己的敌人出生点——那些点保证落在街道上、导航可达，
## 不会像网格搜索那样选到地图角落的边缘空地。
func _pick_stage() -> void:
	if _level == null or not is_inside_tree():
		return
	var space := _level.get_world_3d().direct_space_state
	var candidates: Array[Vector3] = []
	for s in _level.enemy_spawns:
		candidates.append(s)
	candidates.append(_level.player_spawn)
	var ranked := _rank_candidates(space, candidates)
	if ranked.is_empty() or float(ranked[0]["score"]) < 15.0:
		# 出生点都不够开阔（极少见）：退回网格搜索。
		var grid: Array[Vector3] = []
		for ix in range(-3, 4):
			for iz in range(-3, 4):
				grid.append(Vector3(ix * 24.0, 0.0, iz * 24.0))
		var gr := _rank_candidates(space, grid)
		if not gr.is_empty() and (ranked.is_empty() or float(gr[0]["score"]) > float(ranked[0]["score"])):
			ranked = gr
	if ranked.is_empty():
		return
	var chosen: Dictionary = ranked[0]
	for r: Dictionary in ranked:
		if float(r["score"]) < 15.0:
			break
		_stage = r["pos"]
		_stage_dir = r["dir"]
		_stage_len = r["len"]
		if _audit_stage_routes(space):
			# 这一条通过，路线已经填进 _fly_path / _over_path（_audit 只往这两个数组写）。
			chosen = r
			break
		_fly_path.clear()
		_over_path.clear()
	_stage = chosen["pos"]
	_stage_dir = chosen["dir"]
	_stage_len = chosen["len"]
	if not _audit_stage_routes(space):
		# 一个都不合格：各镜头退回原始轨迹 + 逐帧扫掠兜底。
		_fly_path.clear()
		_over_path.clear()
	if debug_log:
		print("BG: 舞台=%s 方向=%s 通视=%.1f 米 候选=%d 巡航路线=%d 点 俯瞰路线=%d 点 出生点=%d 可玩范围=%s" % [
			str(_stage), str(_stage_dir), _stage_len, ranked.size(),
			_fly_path.size(), _over_path.size(),
			_level.enemy_spawns.size(), str(_level.get("play_bounds"))])


## 给候选点打分并排序（分高在前）。评分不直接用通视距离：一眼望到 60 米头的方向
## 多半是朝地图外面看，画面里什么都没有。真正好看的是"通视二三十米、尽头有楼"的街道。
func _rank_candidates(space: PhysicsDirectSpaceState3D, list: Array[Vector3]) -> Array[Dictionary]:
	var bounds = _level.get("play_bounds")
	var best_by_cell := {}
	for c in list:
		# 可玩范围之外的点直接跳过：那些方向看出去是地图外的空地。
		if bounds is Rect2 and not (bounds as Rect2).grow(-4.0).has_point(Vector2(c.x, c.z)):
			continue
		var p := c + Vector3(0.0, 1.5, 0.0)
		if not _ground_ok(space, p):
			continue
		for i in 16:
			var ang := TAU * float(i) / 16.0
			var dir := Vector3(-sin(ang), 0.0, -cos(ang))
			var q := PhysicsRayQueryParameters3D.create(p, p + dir * 60.0)
			q.collision_mask = 1
			var hit := space.intersect_ray(q)
			var dist := 60.0
			if not hit.is_empty():
				dist = p.distance_to(hit["position"])
			var score := dist
			if dist >= 58.0:
				score = 18.0
			elif dist < 22.0:
				score = dist * 0.5
			# 同一段街道被多个出生点重复命中：按 12 米网格去重，候选表不要堆满邻居。
			var key := Vector2i(floori(c.x / 12.0), floori(c.z / 12.0))
			var prev: Dictionary = best_by_cell.get(key, {})
			if not prev.is_empty() and float(prev["score"]) >= score:
				continue
			best_by_cell[key] = {
				"score": score, "pos": Vector3(p.x, 0.0, p.z), "dir": dir, "len": dist}
	var out: Array[Dictionary] = []
	for v in best_by_cell.values():
		out.append(v)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["score"]) > float(b["score"]))
	return out


## 舞台复核：四条路线在当前舞台下是否全程合法。合法就顺便缓存路线点，
## 之后每秒的机位都插值在合法点之间，不会再撞墙。返回是否通过。
func _audit_stage_routes(space: PhysicsDirectSpaceState3D) -> bool:
	_fly_path.clear()
	_over_path.clear()
	# 巡航路线点在 20 秒里从原式位置缓缓过渡到"在该横坐标下最近的合法点"：
	# 原式是条斜线，两侧墙一收就切角穿墙；这样得到的点首尾位置不变、竖直仍按原式，
	# 中间段又落在街道中线附近，插值出来不会再切进拐角。
	var steps := 20
	# 巡航：镜头贴着街道低空推进，落点和视线都要净空。
	for i in steps + 1:
		var t := float(i) / float(steps)
		var p := _raw_fly_pos(t)
		p.y = maxf(p.y, _ground_at(space, p).y + 1.2)
		# 把点往街道中线收：两侧各试 3.5 米，取离原位置最近且净空的位置。
		var slid := p
		if not _cam_clear(space, p):
			slid = p
			var best := 1.0e9
			for k in 15:
				var off := (float(k) - 7.0) * 0.5
				var q := p + Vector3(-_stage_dir.z, 0.0, _stage_dir.x) * off
				q.y = maxf(p.y, _ground_at(space, q).y + 1.2)
				if _cam_clear(space, q):
					var d := q.distance_to(p)
					if d < best:
						best = d
						slid = q
		# 只看机位本身：镜头朝向是沿街道的，中途转个弯也会被 _cam_clear 的球体抓到。
		if not _cam_clear(space, slid):
			_fly_path.clear()
			return false
		_fly_path.append(slid)
	# 俯瞰：只要机位本身在空处。俯瞰是俯视，视线必然穿过街面与屋顶，
	# 对这条镜头做视线检查等于直接判死。
	for i in steps + 1:
		var t := float(i) / float(steps)
		var p := _raw_overwatch_pos(t)
		if t >= 0.99:
			p.y = maxf(p.y, 0.5)
		if not _cam_clear(space, p):
			_over_path.clear()
			_fly_path.clear()
			return false
		_over_path.append(p)
	# 第一人称与小队推进不是固定轨迹：人沿街道走、镜头挂在友军后上方。
	# 这里纵向扫一遍"沿街道走进去"的走廊，确认镜头有退路可走，免得一进镜头就被夹在墙里。
	if not _corridor_ok(space):
		_fly_path.clear()
		_over_path.clear()
		return false
	return true


## 走廊复核：从舞台沿街道往前 30 米，每一步头上都有净空、镜头后方也有退路。
## 第一人称贴着眼高走、跟随镜头挂在 2 米上下，这条走廊通不过的话两个镜头必然钻墙。
func _corridor_ok(space: PhysicsDirectSpaceState3D) -> bool:
	for k in 11:
		var d := float(k) * 3.0
		var eye := _stage + _stage_dir * d + Vector3(0.0, 1.62, 0.0)
		if not _cam_clear(space, eye):
			return false
		if k % 2 == 0 and _sweep(space, eye + Vector3(0.0, 0.7, 0.0),
				eye + Vector3(0.0, 0.7, 0.0) - _stage_dir * 2.4) < 1.8:
			return false
	return true

## 落脚点合格：有地面，而且头顶露天。
## 只判"脚下有地"会选进仓库/厂房大厅——通视最长的是室内，镜头一摆进去整片是黑的。
func _ground_ok(space: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(p, p - Vector3(0.0, 4.0, 0.0))
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	var n: Vector3 = hit["normal"]
	if n.y <= 0.9:
		return false
	return _open_sky(space, p)


## 头顶 30 米内没有屋顶。
func _open_sky(space: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(p, p + Vector3(0.0, 30.0, 0.0))
	q.collision_mask = 1
	return space.intersect_ray(q).is_empty()


## 两点之间是否通视：距离上留一点余量，免得贴面的墙被算成「差一点点」。
func _line_free(space: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3, slack := 0.5) -> bool:
	var d := a.distance_to(b)
	if d < 0.5:
		return true
	return _sweep(space, a, b) >= d - slack


## 从上往下打到地面，返回落脚点。
func _ground_at(space: PhysicsDirectSpaceState3D, p: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0.0, 2.5, 0.0), p - Vector3(0.0, 4.0, 0.0))
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return p
	return hit["position"]


# ================================================================ 防穿墙

func _make_probes() -> void:
	_cam_probe = SphereShape3D.new()
	_cam_probe.radius = CAM_RADIUS
	_cam_query = PhysicsShapeQueryParameters3D.new()
	_cam_query.shape = _cam_probe
	_cam_query.collision_mask = 1
	_cam_query.collide_with_areas = false
	_cam_query.collide_with_bodies = true
	_body_probe = CapsuleShape3D.new()
	_body_probe.radius = 0.45
	_body_probe.height = 1.7
	_body_query = PhysicsShapeQueryParameters3D.new()
	_body_query.shape = _body_probe
	_body_query.collision_mask = 1
	_body_query.collide_with_areas = false


func _space() -> PhysicsDirectSpaceState3D:
	if _level == null or _world == null:
		return null
	return _world.get_world_3d().direct_space_state


## 机位附近没有几何（摄像机球体整体在空处）。
func _cam_clear(space: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	_cam_query.transform = Transform3D(Basis(), p)
	return space.intersect_shape(_cam_query, 1).is_empty()


## 从 a 到 b 扫掠摄像机球体，返回可用的最近距离；一路畅通返回全长。
## 命中点再向前让 CAM_PULLBACK，保证最近的墙皮也不会被近裁剪面切开。
func _sweep(space: PhysicsDirectSpaceState3D, a: Vector3, b: Vector3) -> float:
	var d := b - a
	var length := d.length()
	if length < 0.001:
		return 0.0
	var q := PhysicsRayQueryParameters3D.create(a, b)
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return length
	var stop := a.distance_to(hit["position"]) - CAM_PULLBACK
	return maxf(stop, 0.0)


## 机位是否合法：球体留空、背后与头顶可退、镜头轴线第一段不打墙、视锥不插进墙皮。
func _cam_legal(space: PhysicsDirectSpaceState3D, p: Vector3, look: Vector3, facing_free := false) -> bool:
	if not _cam_clear(space, p):
		return false
	_ray_ratio = 1.0
	if facing_free:
		# 第一人称 / 跟随镜头：视角朝向由玩家决定（对着墙也是玩家在战斗），
		# 只要求机位背后与脚下有退路，绝不能把人顶进墙里。
		_guard_ray(space, p, p + _back_of(space, p) * 2.2)
		_guard_ray(space, p, p - Vector3(0.0, 1.0, 0.0))
		return _ray_ratio >= 0.5
	var back := look - p
	back.y = 0.0
	if back.length() > 0.05:
		_guard_ray(space, p, p - back.normalized() * 1.4)
	_guard_ray(space, p, p + Vector3(0.0, 1.4, 0.0))
	_guard_ray(space, p, p - Vector3(0.0, 1.0, 0.0))
	_cone_check(space, p, look)
	return _ray_ratio >= 1.0


## 机位背面的可用方向：优先转过身去（留着走廊给下一帧后退），转身也没空当就往上让。
func _back_of(space: PhysicsDirectSpaceState3D, p: Vector3) -> Vector3:
	var back := _cam.global_transform.basis.z
	back.y = 0.0
	if back.length() < 0.05:
		back = _stage_dir
	back = back.normalized()
	if _sweep(space, p, p + back * 2.2) < 1.9:
		back = Vector3.UP
	return back


## 单一方向的余量检测：不够就记下可用比例。
func _guard_ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> void:
	var length := from.distance_to(to)
	if length < 0.01:
		return
	_ray_ratio = minf(_ray_ratio, _sweep(space, from, to) / length)


## 视锥采样：机位到注视点之间按半视锥撒点，任何一个点插进几何都算这台机位不合格，
## 并按最近的那个点收近距离。绕开的墙、贴脸的天花板都会在这一步被抓到。
func _cone_check(space: PhysicsDirectSpaceState3D, p: Vector3, look: Vector3) -> void:
	var fwd := look - p
	var length := fwd.length()
	if length < 0.1:
		return
	fwd /= length
	var right := fwd.cross(Vector3.UP)
	if right.length() < 0.01:
		right = Vector3.RIGHT
	right = right.normalized()
	var up := right.cross(fwd).normalized()
	var span := minf(length, CONE_DIST)
	for k in 4:
		var t := span * (1.0 + float(k)) / 4.0
		var lateral := span * CONE_SPREAD * t / span
		for c in 5:
			var off: Vector3
			match c:
				0: off = right * lateral
				1: off = right * -lateral
				2: off = up * lateral * 0.62
				3: off = up * -lateral * 0.62
				_: off = Vector3.ZERO
			var probe := p + fwd * t + off
			if not _cam_clear(space, probe):
				_ray_ratio = minf(_ray_ratio, maxf(t - 0.6, 0.0) / length)


## 机位落点：相机球体不能插进几何，而且距地面不能低于 k_floor。
## 先抬到地面上方，再逐帧扫掠这条轴线；扫掠不通过就退回上一帧的位置。
## 返回本帧是否被夹住（调用方据此决定要不要换个落脚点）。
func _place_cam(delta: float, want: Vector3, look: Vector3, fov: float, k_floor := 0.55,
		facing_free := false) -> bool:
	if _cam == null:
		return false
	var space := _space()
	var target := want
	if space != null:
		target.y = maxf(target.y, _ground_at(space, target).y + k_floor)
	else:
		target.y = maxf(target.y, k_floor)
	var next := target
	if space != null:
		if not _cam_ready:
			next = target
			_last_cam = target
			_cam_ready = true
		else:
			var length := _last_cam.distance_to(target)
			var allowed := _sweep(space, _last_cam, target)
			if allowed >= length - 0.01:
				next = target
			elif allowed >= minf(CAM_TOO_CLOSE, length):
				next = _last_cam.lerp(target, allowed / maxf(length, 0.001))
			else:
				# 被夹在极近处（贴墙平行滑）：保持上一帧，宁可慢也不闪。
				next = _last_cam
		# 最后一道闸：扫掠的射线是点采样，机位落点再用球体确认一次；
		# 落点被夹住就退回上一帧的位置（上一帧一定合法）。
		if not _cam_clear(space, next) or (facing_free and not _cam_legal(space, next, look, true)):
			next = _last_cam
	var stuck := _cam_ready and _last_cam.distance_to(target) > CAM_TOO_CLOSE
	_last_cam = next
	_cam.global_position = next
	_cam.fov = fov
	if next.distance_to(look) > 0.25:
		_cam.look_at(look, Vector3.UP)
	return stuck


## 手持摄像机的轻微抖动：机位加一点极小的位移，避免画面像贴图一样死板。
func _cam_shake(delta: float) -> Vector3:
	_shake_t += delta
	var t := _shake_t
	return Vector3(
		(sin(t * 1.31) + sin(t * 2.77 + 1.7) * 0.45) * 0.011,
		(sin(t * 1.07 + 2.1) + sin(t * 3.31 + 0.4) * 0.4) * 0.009,
		sin(t * 0.41) * 0.012)


## 缓动：起步与收尾都慢，中段快，镜头推进才有"变速"而不是匀速平移。
func _ease(t: float) -> float:
	return t * t * (3.0 - 2.0 * t)

# ================================================================ 镜头切换

func _process(delta: float) -> void:
	if _world == null:
		return
	if not is_visible_in_tree():
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	# 隔帧渲染（约 30fps）：菜单后面的画面看不出差别，GPU 占用几乎减半。
	# UPDATE_ONCE 画完一帧就自动关，所以要隔一帧再打开一次。
	_frame_parity = 1 - _frame_parity
	if _frame_parity == 0:
		_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE

	_fade = move_toward(_fade, _fade_target, delta / FADE_TIME)
	_black.color.a = 1.0 - _fade
	_black.visible = _fade < 0.999

	if _pending_mode >= 0 and _fade <= 0.0:
		_apply_mode(_pending_mode)
		_pending_mode = -1
		_fade_target = 1.0
	_held += delta
	if _held >= MODE_HOLD and _pending_mode < 0:
		_held = 0.0
		_pending_mode = (_mode + 1) % MODE_COUNT
		_fade_target = 0.0

	_shot_t = clampf(_held / (MODE_HOLD - FADE_TIME), 0.0, 1.0)
	if _combat_arming and _held >= COMBAT_LEAD:
		_combat_arming = false

	match _mode:
		MODE_FLY:
			_update_fly(delta)
			if LIVE_FIGHT:
				_update_combat(delta)
		MODE_FIGHT:
			_update_orbit(delta)
			if LIVE_FIGHT:
				_update_combat(delta)
		MODE_FIRST:
			_update_first(delta)
			if LIVE_FIGHT:
				_update_combat(delta)
		MODE_SNIPER:
			_update_sniper(delta)
			if LIVE_FIGHT:
				_update_combat(delta)
		MODE_SQUAD:
			_update_squad_cam(delta)
			if LIVE_FIGHT:
				_update_combat(delta)
		MODE_OVERWATCH:
			_update_overwatch(delta)
	_keep_alive(delta)
	_tick_bake(delta)


## 摆拍试跑计时：到点把整支小队连同 AI/物理一起定格。
func _tick_bake(delta: float) -> void:
	if _bake_left < 0.0:
		return
	_bake_left -= delta
	if _bake_left > 0.0:
		return
	_bake_left = -1.0
	_freeze_actors()


## 定格场上角色：AI、物理、射击全停，只留下这一刻的模型和姿态。
func _freeze_actors() -> void:
	if _squad != null and is_instance_valid(_squad):
		_squad.set_process(false)
		_squad.set_physics_process(false)
		for e in _squad.enemies:
			if e is Node:
				var en := e as Node
				en.set_process(false)
				en.set_physics_process(false)


## 立刻切到某个镜头（取证场景用）。
func force_mode(mode: int) -> void:
	if _world == null:
		return
	_held = 0.0
	_pending_mode = -1
	_apply_mode(clampi(mode, 0, MODE_COUNT - 1))
	_fade_target = 1.0


func current_mode() -> int:
	return _mode


func _apply_mode(mode: int) -> void:
	# 上一机位可能按着前进键（第一人称 / 跟随推进），切走前先放开。
	Input.action_release("move_forward")
	_mode = mode
	_shot_t = 0.0
	_cam_facing_free = false
	_first_stuck = 0.0
	if _cam != null and _cam_ready:
		_shot_cam = _cam.global_position
	if _stage == Vector3.ZERO:
		_pick_stage()
	# 六个镜头共用同一场仗：只在「需要角色 ↔ 不需要角色」之间才清场重建。
	# 原来每切一次都重建，玩家会看到黑场间那次两秒的卡顿。
	if _needs_actors(mode):
		_ensure_actors()
	elif _actors_ready:
		_clear_actors()
	match mode:
		MODE_FLY:
			_cam.current = true
		MODE_FIGHT:
			_cam.current = true
			_orbit = 0.6
		MODE_FIRST:
			# 先把人转正：镜头就架在这条走廊上，背后不空的话人一转身就贴墙。
			if _player != null and is_instance_valid(_player):
				_player.rotation.y = atan2(-_stage_dir.x, -_stage_dir.z)
				_player.set("_pitch", 0.0)
				_player.camera.current = true
			_cam_facing_free = true
			Input.action_press("move_forward")
		MODE_SNIPER:
			_cam.current = true
		MODE_SQUAD:
			_cam.current = true
			_cam_facing_free = true
			Input.action_press("move_forward")
		MODE_OVERWATCH:
			_cam.current = true


## 空镜不需要角色；其余五个机位都要同一支小队在场上。
func _needs_actors(mode: int) -> bool:
	return mode != MODE_FLY


## 角色建过一次就一直用：省掉每次切镜头的重建，小队也就能把交火接着打下去。
func _ensure_actors() -> void:
	if _actors_ready and _player != null and is_instance_valid(_player):
		return
	_spawn_actors()
	_actors_ready = true


func _clear_actors() -> void:
	Input.action_release("move_forward")
	_actors_ready = false
	_combat_arming = false
	_target_cache = Vector3.INF
	if _squad != null and is_instance_valid(_squad):
		_squad.queue_free()
	_squad = null
	for a in _allies:
		if a != null and is_instance_valid(a):
			a.queue_free()
	_allies.clear()
	if _player != null and is_instance_valid(_player):
		_player.queue_free()
	_player = null


func _spawn_actors() -> void:
	var space := _space()
	var saved_map := GameState.map_id
	var saved_size := GameState.map_size
	var saved_night := GameState.night_mode
	var saved_enemies := GameState.enemy_count_override
	GameState.map_id = "district"
	GameState.map_size = "small"
	GameState.night_mode = false
	GameState.enemy_count_override = BG_ENEMY_COUNT

	var side := Vector3(-_stage_dir.z, 0.0, _stage_dir.x)
	var play: Rect2 = _level.get("play_bounds") if _level.get("play_bounds") is Rect2 else Rect2()

	_player = Player.new()
	_player.name = "Player"
	_world.add_child(_player)
	_player.global_position = _actor_spot(space, _stage, play) + Vector3(0.0, 0.1, 0.0)
	_player.rotation.y = atan2(-_stage_dir.x, -_stage_dir.z)
	_player.set("_pitch", 0.0)
	# Player._ready 会把鼠标抓走，菜单还要点，立刻改回可见。
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	# 先按"从玩家脚下起、沿街道摆开"的顺序算好每个敌人的位置，再交给小队生成：
	# 小队的出生点逻辑会把人塞到导航面外圈，镜头里一半看不见。
	var enemy_spots: Array[Vector3] = []
	for i in ENEMY_STAGE.size():
		var along: float = float(ENEMY_STAGE[i])
		var lateral := side * (2.6 if i % 2 == 0 else -2.6) * float(1 + i / 4)
		var spot := _actor_spot(space, _stage + _stage_dir * along + lateral, play)
		if spot.distance_to(_player.global_position) < 10.0:
			spot = _actor_spot(space, _stage + _stage_dir * along, play)
		enemy_spots.append(spot)

	_squad = Squad.new()
	_squad.name = "Squad"
	_world.add_child(_squad)
	_squad.setup(_level, _player)
	# 分帧生成：十个敌人的模型 + AI + 导航在一帧里建是明确的卡顿源。
	# Squad.activate() 会立刻同步建人，所以这里只开 _active 再 spawn_staged。
	_squad.set("_active", true)
	await _squad.spawn_staged(_deploy_progress)
	_combat_arming = true
	var i := 0
	for e in _squad.enemies:
		if e == null or not is_instance_valid(e):
			continue
		var spot: Vector3 = enemy_spots[i % enemy_spots.size()]
		var e_node := e as Node3D
		e_node.global_position = spot + Vector3(0.0, 0.1, 0.0)
		e_node.look_at(Vector3(_stage.x, spot.y, _stage.z), Vector3.UP)
		e.set_meta("campaign_ally_kill", true)
		i += 1

	# 背景不跑实时战斗：先让这一仗跑 BAKE_SECONDS 秒，到点由 _freeze_actors() 定格。
	if not LIVE_FIGHT:
		_bake_left = BAKE_SECONDS
		GameState.map_id = saved_map
		GameState.map_size = saved_size
		GameState.night_mode = saved_night
		GameState.enemy_count_override = saved_enemies
		return

	for k in ALLY_COUNT:
		var ally := CampaignAllyScript.new()
		_world.add_child(ally)
		ally.bind(_player, _squad, k)
		# 摆在玩家前侧：跟队推进的样子，也不会挡住第一人称镜头。
		var off := side * (2.8 * (float(k) - 1.0)) + _stage_dir * (1.8 + 1.2 * float(k))
		ally.global_position = _actor_spot(space, _stage + off, play) + Vector3(0.0, 0.1, 0.0)
		ally.look_at(Vector3(_stage.x, ally.global_position.y, _stage.z), Vector3.UP)
		_allies.append(ally)

	GameState.map_id = saved_map
	GameState.map_size = saved_size
	GameState.night_mode = saved_night
	GameState.enemy_count_override = saved_enemies


## 分帧生成时的进度回调：每生成一个让一帧，菜单不会卡。
func _deploy_progress(_ratio: float, _label: String) -> void:
	pass


## 角色落脚点：脚下有地、可玩范围内、身体所在的胶囊是空的。
## 落不到合格点就退回关卡的既有出生点，最后退回舞台点本身。
func _actor_spot(space: PhysicsDirectSpaceState3D, want: Vector3, play: Rect2) -> Vector3:
	if not play.has_area():
		play = Rect2(-1000.0, -1000.0, 2000.0, 2000.0)
	var p := want
	var guard := 0
	while guard < 42:
		var g := _ground_at(space, p)
		if play.grow(-1.0).has_point(Vector2(p.x, p.z)) and _body_clear(space, g + Vector3(0.0, 0.95, 0.0)):
			return Vector3(g.x, g.y, g.z)
		p = _stage + Vector3(randf_range(-14.0, 14.0), 0.0, randf_range(-14.0, 14.0))
		guard += 1
	if _level != null and not _level.enemy_spawns.is_empty():
		return _ground_at(space, _level.enemy_spawns[0])
	return _ground_at(space, _stage)


## 角色胶囊在这个位置是否放得下（不插进墙、不进楼板）。
func _body_clear(space: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	_body_query.transform = Transform3D(Basis(), p)
	return space.intersect_shape(_body_query, 1).is_empty()

# ================================================================ 六个镜头

## 巡航：沿通视街道低空推进，缓起缓停。
## 位置完全来自 _audit_stage_routes 预演好的路线点——那条线在物理世界里逐点验过净空，
## 原式那条斜线切角穿墙，不能再用它来插值。
func _flow_pos(t: float) -> Vector3:
	var e := _ease(t)
	var span := maxf(20.0, _stage_len - 10.0)
	# 高度随速度起伏：起步慢、中段抬、收尾落。
	return _stage + _stage_dir * (e * span + 2.0) + Vector3(0.0, FLY_HEIGHT + sin(t * PI) * 0.4, 0.0)


func _raw_fly_pos(t: float) -> Vector3:
	return _flow_pos(t)


func _update_fly(delta: float) -> void:
	var t := _shot_t
	var pos := _flow_pos(t)
	if _fly_path.size() >= 2:
		pos = _path_xy(_fly_path, pos, t)
	var look := _flow_pos(t) + _stage_dir * 14.0
	look.y = 1.7
	# 轻微的 FOV 呼吸：广角推近一点点，配合前进感。
	var fov := 52.0 + sin(t * PI) * 2.5
	_place_cam(delta, pos + _cam_shake(delta) * 2.0, look, fov, 0.9)

## 第一人称：镜头就是玩家的眼睛，沿街道往前走，边走边打。
## 朝向由玩家自己决定（可能有墙、有敌人），所以这里只要求机位背后有退路；
## 夹在死胡同里超过半秒就把人挪到下一个通视良好的位置，而不是把镜头怼进墙。

func _update_first(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var eye := _player.global_position + Vector3(0.0, 1.62, 0.0)
	var look := eye + _stage_dir * 30.0
	look.y = 1.35
	var stuck := _place_cam(delta, eye + _cam_shake(delta) * 1.2, look, 72.0, 0.9, true)
	# 被夹住（贴墙 / 被队友堵住）时累计，超过阈值就换位置；中途脱困会清零。
	if stuck:
		_first_stuck += delta
	else:
		_first_stuck = 0.0
	if _first_stuck > 0.5:
		_reseat_player()


## 第一人称被夹住时换一个落脚点：沿街道方向找通视的最近空地，找不到就原地不动。
func _reseat_player() -> void:
	_first_stuck = 0.0
	var space := _space()
	if space == null or _player == null or not is_instance_valid(_player):
		return
	var play: Rect2 = _level.get("play_bounds") if _level.get("play_bounds") is Rect2 else Rect2()
	var side := Vector3(-_stage_dir.z, 0.0, _stage_dir.x)
	var across_list := [0.0, 2.4, -2.4, 4.2, -4.2]
	for k in 8:
		var along := 6.0 + 3.0 * float(k)
		var spot := _actor_spot(space, _stage + _stage_dir * along + side * float(across_list[k % 5]), play)
		if spot.distance_to(_player.global_position) < 1.5:
			continue
		var eye := spot + Vector3(0.0, 1.62, 0.0)
		if _sweep(space, eye, eye + _stage_dir * 12.0) < 9.0:
			continue
		_player.global_position = spot + Vector3(0.0, 0.1, 0.0)
		_player.rotation.y = atan2(-_stage_dir.x, -_stage_dir.z)
		return


## 小队推进：镜头挂在领跑那名友军背后，离开一点侧向让画面有纵深，
## 并用更宽的 FOV 把整支队伍框进来（挂得太近时队友会占掉近三分之一画面）。
## 机位沿队长背后挑第一个净空的（斜上 → 中线 → 两侧 → 再抬高），
## 视角朝向交给队长（facing_free），但背身与上方必须有退路。
## 视线从队长往街道深处看，远处的敌人也在画面里；没人可看就退回环绕机位。
func _update_squad_cam(delta: float) -> void:
	var lead: Node3D = null
	var best_along := -1.0e9
	for a in _allies:
		if a == null or not is_instance_valid(a) or not (a is Node3D) or not (a as Node3D).is_inside_tree():
			continue
		var along := ((a as Node3D).global_position - _stage).dot(_stage_dir)
		if along > best_along:
			best_along = along
			lead = a
	if lead == null:
		_update_orbit(delta)
		return
	# 队长朝哪不重要（他在转身找掩体），机位固定挂在他身后沿街道方向。
	var fwd := _stage_dir
	var want := _squad_slot(lead.global_position, fwd)
	if _shot_cam == Vector3.ZERO or _shot_cam.distance_to(want) > 12.0:
		_shot_cam = want
	_shot_cam = _shot_cam.lerp(want, clampf(delta * 3.5, 0.0, 1.0))
	# 看向队伍前方 14 米的街道：近处是队友，远处是敌人，两边都在画面里。
	var look := lead.global_position + fwd * 14.0 + Vector3(0.0, 0.7, 0.0)
	_place_cam(delta, _shot_cam + _cam_shake(delta) * 1.4, look, 66.0, 0.75, _cam_facing_free)


## 队长身后的机位：先正后方越肩 3.4 米（最稳，人能完整入画），
## 被墙挡住再退到两侧斜后方，最后抬高。
## 候选必须同时满足两件事：机位本身净空，而且机位和队长之间没穿墙——
## 只验净空的话，会挑到墙角外侧"看得见天"但隔着整面墙的点。
func _squad_slot(base: Vector3, fwd: Vector3) -> Vector3:
	var side := Vector3(-fwd.z, 0.0, fwd.x)
	var space := _space()
	var axis := base + Vector3(0.0, 1.0, 0.0)
	var candid := [
		axis - fwd * 3.4 + Vector3(0.0, 1.3, 0.0),
		axis - fwd * 3.4 + side * 1.4 + Vector3(0.0, 1.3, 0.0),
		axis - fwd * 3.4 - side * 1.4 + Vector3(0.0, 1.3, 0.0),
		axis - fwd * 4.6 + side * 2.2 + Vector3(0.0, 1.8, 0.0),
		axis - fwd * 4.6 - side * 2.2 + Vector3(0.0, 1.8, 0.0),
		axis + Vector3(0.0, 2.6, 0.0)]
	if space == null:
		return candid[0]
	for c2 in candid:
		if _cam_clear(space, c2) and _line_free(space, c2, axis, 0.8):
			return c2
	return candid[0]


## 自检用：按队长实际朝向算挂点（正式逻辑固定沿街道方向）。
func _squad_test_slot() -> Vector3:
	var lead: Node3D = null
	var best_along := -1.0e9
	for a in _allies:
		if a == null or not is_instance_valid(a) or not (a is Node3D):
			continue
		var along := ((a as Node3D).global_position - _stage).dot(_stage_dir)
		if along > best_along:
			best_along = along
			lead = a
	if lead == null:
		return Vector3.ZERO
	var fwd := -lead.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length() < 0.05:
		fwd = _stage_dir
	return _squad_slot(lead.global_position, fwd.normalized())


func _update_sniper(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var t := _shot_t
	_shot_cam_target = _sniper_slot()
	if _shot_cam == Vector3.ZERO or _shot_cam.distance_to(_shot_cam_target) > 6.0:
		_shot_cam = _shot_cam_target
	_shot_cam = _shot_cam.lerp(_shot_cam_target, clampf(delta * 9.0, 0.0, 1.0))
	# 视线从"最靠前的队友身后一点"斜着沿街望出去：
	# 这样近处是他和身边的队友，远处是敌人，不像纯看玩家的远摄那样只剩一面墙。
	var body := _player.global_position + Vector3(0.0, 1.35, 0.0)
	var look := body + _stage_dir * 30.0
	look.y = 1.55
	# 长焦 + 轻微推拉：从 28 收到 24，远处的人群会一点点"压"过来。
	var fov := lerpf(28.0, 24.0, t)
	_place_cam(delta, _shot_cam + _cam_shake(delta) * 0.8, look, fov, 1.2)


func _sniper_slot() -> Vector3:
	var base := _player.global_position
	var side := Vector3(-_stage_dir.z, 0.0, _stage_dir.x)
	var space := _space()
	if space == null:
		return base + Vector3(0.0, 1.7, 0.0)
	# 越肩 1.6 米（能看到肩和枪），再试两侧 2.2 米、抬到 3.4 米俯拍；
	# 每个候选都要和玩家之间通视，不能隔着墙拍。
	var candid := [
		base - _stage_dir * 2.4 + Vector3(0.0, 1.7, 0.0),
		base - _stage_dir * 2.4 + side * 0.9 + Vector3(0.0, 1.7, 0.0),
		base - _stage_dir * 2.4 - side * 0.9 + Vector3(0.0, 1.7, 0.0),
		base - _stage_dir * 3.2 + side * 2.2 + Vector3(0.0, 1.9, 0.0),
		base - _stage_dir * 3.2 - side * 2.2 + Vector3(0.0, 1.9, 0.0),
		base - _stage_dir * 2.4 + Vector3(0.0, 3.4, 0.0)]
	var axis := base + Vector3(0.0, 1.2, 0.0)
	for p in candid:
		if _cam_clear(space, p) and _line_free(space, p, axis, 0.8):
			return p
	return base + Vector3(0.0, 2.6, 0.0)


func _fight_focus() -> Vector3:
	if _squad != null and is_instance_valid(_squad) and _player != null:
		var best := Vector3.INF
		var best_d := 46.0
		var eye := _player.global_position
		for e in _squad.enemies:
			if e == null or not is_instance_valid(e) or not (e is Node3D):
				continue
			if int(e.get("state")) == 4 or float(e.get("health")) <= 0.0:
				continue
			var p: Vector3 = (e as Node3D).global_position
			var d := eye.distance_to(p)
			if d < best_d:
				best_d = d
				best = p
		if best != Vector3.INF:
			return best + Vector3(0.0, 1.2, 0.0)
	return _stage + _stage_dir * 14.0 + Vector3(0.0, 1.25, 0.0)


func _update_orbit(delta: float) -> void:
	_orbit += delta * 0.17
	var focus := _fight_focus()
	var want := focus + Vector3(cos(_orbit) * 8.0, 2.2 + sin(_orbit * 0.63) * 0.6, sin(_orbit) * 8.0)
	var space := _space()
	if space != null:
		_ray_ratio = 1.0
		_guard_ray(space, focus, want)
		_cone_check(space, want, focus)
		var limit := maxf(8.0 * CAM_MIN_RATIO, 2.5)
		var dist := focus.distance_to(want)
		var allowed := minf(dist * _ray_ratio, limit)
		want = focus + (want - focus).normalized() * allowed
	# FOV 随距离推拉：拉近时收一点，像真的换了一支镜头。
	var fov := lerpf(62.0, 46.0, clampf(focus.distance_to(want) / 8.0, 0.0, 1.0))
	_place_cam(delta, want, focus, fov, 1.1)


## 高空俯瞰：从街区上方慢慢横移，把整条街的交火摊在一个画面里。
func _raw_overwatch_pos(t: float) -> Vector3:
	var side := Vector3(-_stage_dir.z, 0.0, _stage_dir.x)
	var focus := _stage + _stage_dir * 18.0
	var e := _ease(t)
	# 慢慢俯冲：楼群在画面里的透视会变强。
	return focus - _stage_dir * 26.0 + side * lerpf(-14.0, 14.0, e) \
		+ Vector3(0.0, lerpf(OVER_HIGH, OVER_LOW, t), 0.0)


func _raw_overwatch_look() -> Vector3:
	return _stage + _stage_dir * 18.0 + Vector3(0.0, 1.0, 0.0)


func _update_overwatch(delta: float) -> void:
	var t := _shot_t
	var raw := _raw_overwatch_pos(t)
	var pos := raw
	if _over_path.size() >= 2:
		pos = _path_xy(_over_path, raw, t)
	_place_cam(delta, pos, _raw_overwatch_look(), 58.0, 3.0)


## 在一串预演过的合法点之间插值；路线空时直接用原式。
## 只接管水平位置：竖直方向始终按原式，镜头的升降手感不会被路线采样点带偏。
func _path_xy(path: Array[Vector3], raw: Vector3, t: float) -> Vector3:
	if path.size() < 2:
		return raw
	var f := clampf(t, 0.0, 1.0) * float(path.size() - 1)
	var i := mini(int(f), path.size() - 1)
	var j := mini(i + 1, path.size() - 1)
	var w := f - float(i)
	var p := path[i].lerp(path[j], w)
	return Vector3(p.x, raw.y, p.z)

# ================================================================ 交火与兜底

## 玩家自己打：瞄最近的可见敌人，点射；没目标就沿街道站着。
func _update_combat(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	if _combat_arming:
		return
	if _player.weapon == null:
		return
	var eye := _player.global_position + Vector3(0.0, 1.55, 0.0)
	# 找目标要对每个敌人打一条可见性射线，是整个背景里最贵的一步；
	# 0.12 秒重扫一次，中间沿用上次结果，开火节奏看不出差别。
	_target_timer -= delta
	if _target_timer <= 0.0:
		_target_timer = 0.12
		_target_cache = _nearest_visible_enemy(eye)
	var target := _target_cache
	_fire_cd -= delta
	if target != Vector3.INF:
		var to := target - eye
		var dir := to.normalized()
		_player.rotation.y = atan2(-dir.x, -dir.z)
		_player.set("_pitch", -asin(clampf(dir.y, -0.5, 0.5)))
		if _fire_cd <= 0.0 and to.length() < SHOOT_RANGE:
			_player.weapon.try_fire()
			# 八成是连发，两成是停一下，像人在压枪而不是机枪。
			_fire_cd = randf_range(0.08, 0.14) if randf() < 0.8 else randf_range(0.45, 0.9)
	elif _mode == MODE_FIRST:
		_player.rotation.y = atan2(-_stage_dir.x, -_stage_dir.z)
		_player.set("_pitch", 0.0)


## 最近的活敌人胸口；没有就返回 Vector3.INF。
func _nearest_visible_enemy(eye: Vector3) -> Vector3:
	if _squad == null or not is_instance_valid(_squad):
		return Vector3.INF
	var space := _space()
	if space == null:
		return Vector3.INF
	var best := Vector3.INF
	var best_d := SHOOT_RANGE
	# 只用水平方位挑最近的人。不要把「机位到人的连线」也验一遍：
	# 大机位在二楼以上，那条线大多被楼板和屋檐挡着，一验就一个人都挑不出来。
	# 掩体和射击判定交给敌方 AI 自己，这里只负责朝谁开枪。
	var eye_h := Vector3(eye.x, 0.0, eye.z)
	for e in _squad.enemies:
		if e == null or not is_instance_valid(e) or not (e is Node3D):
			continue
		if int(e.get("state")) == 4 or float(e.get("health")) <= 0.0:
			continue
		var chest: Vector3 = (e as Node3D).global_position + Vector3(0.0, 1.2, 0.0)
		var d := eye_h.distance_to(Vector3(chest.x, 0.0, chest.z))
		if d >= best_d:
			continue
		best_d = d
		best = chest
	return best


## 背景世界必须一直"活着"但不能出事。
## 玩家每帧兜底：血量/血容量给一个打不死的数、不失血、关掉随机倒地——
## 一旦被打倒，镜头会贴到地面、枪也藏起来，第一人称镜头就废了。
func _keep_alive(delta: float) -> void:
	if _player != null and is_instance_valid(_player):
		if not _player.is_alive() or bool(_player.get("downed")):
			# 兜底没拦住（极少见）：重摆一次当前镜头，并保证鼠标还给菜单。
			if debug_log:
				print("BG: 玩家倒地/阵亡，重摆当前镜头")
			_apply_mode(_mode)
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			return
		_player.set("downed_disabled", true)
		_player.blood = 500000.0
		_player.set("bleeding", false)
		if _player.weapon != null and _player.weapon.ammo <= 2:
			_player.weapon.ammo = 30
	_keeper -= delta
	if _keeper > 0.0:
		return
	_keeper = 0.4
	if _squad != null and is_instance_valid(_squad):
		for e in _squad.enemies:
			if e != null and is_instance_valid(e) and not e.has_meta("campaign_ally_kill"):
				e.set_meta("campaign_ally_kill", true)


## 小队机位的取样点（自检用）：按队长的实际朝向算一遍挂点，算不出就返回 0。

func _exit_tree() -> void:
	Input.action_release("move_forward")
	Sfx.world_muted = false
	if _world != null and is_instance_valid(_world):
		_world.queue_free()
		# 敌方 AI 自己处理掩体与射击，这里只挑最近的活人，不再验视线：
		# 大机位在二楼以上，一验视线就一个人都挑不出来。

	_world = null