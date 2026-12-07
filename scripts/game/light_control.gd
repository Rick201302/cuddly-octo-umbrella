extends Node

## 夜战光照总控。
##
## 职责三件事：
##  1) 夜间裸眼把环境压到"几乎只能看见一点点"——只留下灯照到的地方。
##  2) 路灯 / 建筑灯的亮度加成，让灯在压暗后成为唯一的主要光源。
##  3) 全模式的灯开关（清剿 / 任务行动 / PVP / 死亡竞赛都生效）。
##
## 为什么不直接改 main.gd 的 apply_time_of_day()：
## 那个函数正由另一路改动（Darkport 终端接入）维护，这里只在它的结果之上叠加，
## 两边不改同一段代码。判定条件与 main.gd 保持一致：
## 只有"夜里且没戴光学设备"才压暗——戴夜视 / 热成像时环境照常走白天参数，
## 由 HUD 的设备滤镜负责风格化，否则等于把夜视仪的画面再压黑一次。

## 夜间裸眼的环境参数（main 的夜间档是 ambient 0.75 / sun 0.5 / 曝光 1.4，
## 那个档位下整条街都看得清，夜视仪没有存在意义）。
const NIGHT_AMBIENT_ENERGY := 0.045
const NIGHT_AMBIENT_COLOR := Color(0.18, 0.24, 0.42)
const NIGHT_SUN_ENERGY := 0.05
const NIGHT_EXPOSURE := 1.12
const NIGHT_FOG_LIGHT_ENERGY := 0.5
const NIGHT_VOLUMETRIC_DENSITY := 0.001

## 死亡竞赛的夜间档：这个模式开局没有夜视仪（空投只出弹药与瞄具），
## 压到全黑会直接没法玩。保留"能看清一条街的轮廓"的极暗，夜视仪仍是优势而非刚需。
const DM_NIGHT_AMBIENT := 0.14
const DM_NIGHT_SUN := 0.12
const DM_NIGHT_EXPOSURE := 1.3

## 灯具亮度加成：环境压暗后灯要顶上来，否则压完只剩一片黑，看不出是夜战。
const LIGHT_BOOST := 1.35

## 应用间隔：main 的昼夜切换是离散事件，这里定时兜底覆盖。
## 1 秒足够跟手（切换本身有 2 秒黑屏过渡）。以前 0.5 秒一次，
## 每次都要 get_nodes_in_group 扫全场景三遍——那是 O(场景节点数) 的开销。
const APPLY_INTERVAL := 1.0
## 灯列表缓存：地图重建才需要重扫，平时直接复用。
const LIGHT_CACHE_INTERVAL := 5.0

var _street_lamps: Array = []
var _lamp_heads: Array = []
var _room_lamps: Array = []
var _light_cache_timer := 0.0

## 灯光总开关在局外定（部署台写 GameState.lights_enabled），这里不再保存局内状态。

var _world_env: WorldEnvironment
var _sun: DirectionalLight3D
var _timer := 0.0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_timer = 0.0
	# autoload 的 _ready 早于主场景，窗口/交换链还没就绪，这时调
	# window_set_vsync_mode 会被驱动忽略（实测：打印 DISABLED，实际仍锁 50fps）。
	# 延后一帧再应用，等窗口真正存在。
	_vsync_pending = true


## 垂直同步：默认关。50Hz 屏幕上开 vsync 时渲染一旦压在 20ms 边缘，
## 一半的帧会错过 vblank 直接掉到 25fps；关掉后同一份渲染能跑 40~50fps。
##
## 注意必须自己缓存"上次应用过什么"：DisplayServer.window_get_vsync_mode()
## 在某些驱动上返回值不可靠，用它比较会导致每秒重设一次 vsync——
## 而 window_set_vsync_mode 每次都会重建 swapchain，帧时间会在 20/40ms 之间跳。
## 这里只在实际切换时调一次。
var _vsync_applied := -1
## 第一帧才真正应用 vsync（见 _ready 的注释）。
var _vsync_pending := false


func _apply_vsync() -> void:
	var want := 1 if GameState.vsync_enabled else 0
	if want == _vsync_applied:
		return
	_vsync_applied = want
	if want == 1:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
		Engine.max_fps = 0
	else:
		DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		# 关 vsync 后按玩家的「帧率上限」跑（默认无上限）。限帧是为了
		# 避免笔记本空转发热把 GPU 降频——降频反而更卡，交给玩家自己选。
		Engine.max_fps = GameState.fps_cap_value()


## 开关在局外定：部署台「任务」页的「场景灯光」选项写 GameState.lights_enabled。
## 局内不再有切换键——关灯是开局前就选好的潜入配置，不是随时能反悔的开关。
func _process(delta: float) -> void:
	# 主场景已经装好、窗口就绪：这时候设置 vsync 才不会被驱动忽略。
	if _vsync_pending:
		_vsync_pending = false
		_apply_vsync()
	_timer -= delta
	if _timer > 0.0:
		return
	_timer = APPLY_INTERVAL
	_apply_quality_environment()
	_apply_night_environment()
	_apply_lights()


## 设置页改完立即调用：不等 1 秒轮询，也不等下一局。
func apply_now() -> void:
	_apply_quality_environment()
	_apply_night_environment()
	_apply_lights()


## 画质档 → 3D 渲染分辨率缩放。这是高分屏上最有效的一档：
## 3440×1440 的像素量是 1080p 的 2.4 倍，1660 Ti 这一级显卡先被像素量打死，
## 而不是被 draw call。0.67 缩放的像素量只有原来的 45%，再用 FSR 拉回清晰度。
const RENDER_SCALE := [0.67, 0.8, 1.0, 1.0]
var _render_scale_applied := -1.0


## 画质档里能在运行时改的渲染项：光影选项、屏幕空间特效、MSAA、内部分辨率。
##
## 现在的档位是「预设 + 单项微调」两层：
##   GameState.quality_level 只负责建图类细节（楼梯、树、敌人可见距离）；
##   真正吃 GPU 的阴影 / 全局光照 / 体积光 / 抗锯齿全部由 GameState 的四项独立设置决定，
##   设置页可以单独调，不必为了开光柱去开满画质。
##
## GPU 加速开关（GameState.gpu_accel）关掉时：SDFGI / SSIL / 体积雾 / SSR 全部停用，
## 只留 SSAO + 泛光——这些是唯一能把中低端显卡从 30fps 拉回来的几个开关。
func _apply_quality_environment() -> void:
	var env := _environment()
	if env == null:
		return
	var q := clampi(GameState.quality_level, 0, 3)
	var gpu := GameState.gpu_accel
	var rt := GameState.rt_mode and gpu
	var gi := 2 if rt else (GameState.gi_mode if gpu else 0)
	var fog := GameState.fog_quality if gpu else 0
	# SSAO 是接触阴影的底子，任何档都保留。Godot 4.7 没有半分辨率开关，
	# 低档靠缩小半径降开销（半径越小，采样覆盖的像素越少）。
	env.ssao_enabled = true
	env.ssao_radius = 0.9 if q <= 1 else 1.2
	env.ssr_enabled = gpu and (q >= 2 or rt)
	# 光追模式把屏幕空间反射的步进拉到 128：掠射角下的路面/车窗反射不会在中途截断。
	env.ssr_max_steps = 128 if rt else 64
	env.ssil_enabled = gi >= 2
	env.sdfgi_enabled = gi >= 1
	# 光追模式把 SDFGI 的探针与反弹调细：楼影里的间接光更接近真实路径。
	env.sdfgi_min_cell_size = 0.15 if rt else 0.2
	env.sdfgi_bounce_feedback = 0.7 if rt else 0.6
	env.glow_enabled = q >= 1
	env.volumetric_fog_enabled = fog >= 1
	# 极高档把体积雾拉到 180 米（远郊长街对穿 230 米），低档直接关掉省一遍 raymarch。
	env.volumetric_fog_length = 180.0 if fog >= 2 else 120.0
	if fog >= 1:
		# 光柱档把密度抬起来，薄雾档只留一层几乎看不见的空气感。
		env.volumetric_fog_density = 0.0012 if fog >= 2 else 0.0005
	_apply_shadow_quality()
	_apply_antialiasing()
	_apply_render_scale()
	_apply_vsync()


## 太阳阴影质量：级联数、最大距离、半影模糊三件一起调。
## 阴影是"画面廉价感"最大的来源——单级联 288 米会把整张地图塞进一张 shadow map，
## 近处锯齿、爬行、随镜头抖动；4 级联 220 米才能让箱底接触阴影和远处楼影同时成立。
func _apply_shadow_quality() -> void:
	var sun := _sun_light()
	if sun == null:
		return
	var s := clampi(GameState.shadow_quality, 0, 2)
	sun.shadow_enabled = s >= 1
	if s <= 0:
		return
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS \
		if s == 1 else DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.06 if s == 1 else 0.05
	sun.directional_shadow_split_2 = 0.18 if s == 1 else 0.12
	sun.directional_shadow_split_3 = 0.32
	sun.directional_shadow_blend_splits = s >= 2
	sun.directional_shadow_max_distance = 140.0 if s == 1 else 220.0
	# 半影：中档 1.6 更柔（也更糊），高档 0.9 保住近处细节。
	sun.shadow_blur = 1.6 if s == 1 else 0.9
	# 高档把偏置收紧一点，接触阴影不会和物体脱开。
	sun.shadow_normal_bias = 1.0


## 抗锯齿：TAA 是 Viewport 属性，可以运行时切；MSAA 只在 TAA 之上再叠一档。
func _apply_antialiasing() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	var aa := clampi(GameState.aa_mode, 0, 2)
	if vp.use_taa != (aa >= 1):
		vp.use_taa = aa >= 1
	var want := Viewport.MSAA_2X if aa >= 2 else Viewport.MSAA_DISABLED
	if vp.msaa_3d != want:
		vp.msaa_3d = want


func _apply_render_scale() -> void:
	var vp := get_viewport()
	if vp == null:
		return
	var target := float(RENDER_SCALE[clampi(GameState.quality_level, 0, 3)])
	if is_equal_approx(target, _render_scale_applied):
		return
	_render_scale_applied = target
	vp.scaling_3d_scale = target
	# 低档用 FSR 把低分辨率拉回来，比双线性清晰得多；1.0 时用双线性省一点。
	if target < 0.999:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_FSR
	else:
		vp.scaling_3d_mode = Viewport.SCALING_3D_MODE_BILINEAR


## 夜间且没戴设备时，把环境压到只剩灯照到的地方。
func _apply_night_environment() -> void:
	var env := _environment()
	if env == null:
		return
	if not (GameState.night_mode and GameState.optic_device == ""):
		# 白天 / 戴设备：main 的参数是对的，这里不碰。
		return
	var dm := _is_deathmatch()
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = NIGHT_AMBIENT_COLOR
	env.ambient_light_energy = DM_NIGHT_AMBIENT if dm else NIGHT_AMBIENT_ENERGY
	env.tonemap_exposure = DM_NIGHT_EXPOSURE if dm else NIGHT_EXPOSURE
	env.fog_light_energy = NIGHT_FOG_LIGHT_ENERGY
	env.volumetric_fog_density = NIGHT_VOLUMETRIC_DENSITY
	var sun := _sun_light()
	if sun != null:
		sun.light_energy = DM_NIGHT_SUN if dm else NIGHT_SUN_ENERGY


## 死亡竞赛判定：main 的 _deathmatch 是私有变量，只能按属性名读；
## 联机时再兜一层 Net.game_mode。读不到就按普通模式处理。
func _is_deathmatch() -> bool:
	var root := get_tree().current_scene
	if root != null:
		var flag = root.get("_deathmatch")
		if flag is bool and bool(flag):
			return true
	return Net.game_mode == "deathmatch"


## 路灯只在夜里亮；建筑灯（室内）本来就常亮。两者都受局外总开关控制。
## 灯列表走缓存：get_nodes_in_group 是 O(场景节点数)，7000 个节点扫三遍
## 每帧要吃掉好几毫秒，而灯集合只有地图重建时才变。
func _apply_lights() -> void:
	_light_cache_timer -= APPLY_INTERVAL
	if _light_cache_timer <= 0.0 or _street_lamps.is_empty():
		_rebuild_light_cache()
		_light_cache_timer = LIGHT_CACHE_INTERVAL
	var night := GameState.night_mode
	var on := GameState.lights_enabled
	for node in _street_lamps:
		if not is_instance_valid(node):
			continue
		var lamp := node as OmniLight3D
		if lamp != null:
			var energy := float(lamp.get_meta("night_energy", 1.4)) * LIGHT_BOOST
			lamp.light_energy = energy if (night and on) else 0.0
	for node in _lamp_heads:
		if not is_instance_valid(node):
			continue
		var head := node as MeshInstance3D
		if head != null:
			head.visible = night and on
	for node in _room_lamps:
		if not is_instance_valid(node):
			continue
		var room := node as OmniLight3D
		if room == null:
			continue
		var base := float(room.get_meta("night_energy", 2.4))
		if not on:
			room.light_energy = 0.0
		elif night:
			# 只有夜里才加亮：白天室内靠窗光，提亮只会让画面过曝、还多花光照开销。
			room.light_energy = base * LIGHT_BOOST
		else:
			room.light_energy = base


func _rebuild_light_cache() -> void:
	_street_lamps = get_tree().get_nodes_in_group("street_lights")
	_lamp_heads = get_tree().get_nodes_in_group("street_light_heads")
	_room_lamps = get_tree().get_nodes_in_group("building_lights")


func _environment() -> Environment:
	var world := _world_environment()
	return world.environment if world != null else null


func _world_environment() -> WorldEnvironment:
	if is_instance_valid(_world_env):
		return _world_env
	var root := get_tree().current_scene
	if root == null:
		return null
	for node in root.find_children("*", "WorldEnvironment", true, false):
		_world_env = node as WorldEnvironment
		return _world_env
	return null


func _sun_light() -> DirectionalLight3D:
	if is_instance_valid(_sun):
		return _sun
	var root := get_tree().current_scene
	if root == null:
		return null
	for node in root.find_children("*", "DirectionalLight3D", true, false):
		_sun = node as DirectionalLight3D
		return _sun
	return null
