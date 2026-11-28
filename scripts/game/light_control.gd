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
		# 关 vsync 后限个上限，避免笔记本空转发热把 GPU 降频（降频反而更卡）。
		Engine.max_fps = 62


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


## 画质档 → 3D 渲染分辨率缩放。这是高分屏上最有效的一档：
## 3440×1440 的像素量是 1080p 的 2.4 倍，1660 Ti 这一级显卡先被像素量打死，
## 而不是被 draw call。0.67 缩放的像素量只有原来的 45%，再用 FSR 拉回清晰度。
const RENDER_SCALE := [0.67, 0.8, 1.0, 1.0]
var _render_scale_applied := -1.0


## 画质档里能在运行时改的渲染项：屏幕空间特效、MSAA、内部分辨率。
##
## 3 档（极高）才是完整观感档：SDFGI + SSIL + SSR + 体积雾 + 4x MSAA。
##   程序化关卡没法烘焙光照贴图，SDFGI 是唯一能给"楼影里的间接光、墙根颜色溢出"的东西；
##   SSIL 补上接触面的间接光，配合 SSAO 才不会有"贴图贴在空气里"的塑料感。
## 2 档（高）：关 SDFGI（最贵的一档），保留 SSAO/SSIL/SSR/体积雾 + 2x MSAA。
## 1/0 档：依次关掉昂贵的屏幕空间效果，只留 SSAO/glow。
##
## 全部是纯画面项，不减少任何玩法机制；TAA 由 project.godot 常开（<0.8ms），
## MSAA 是 Viewport 属性，可以运行时切。
func _apply_quality_environment() -> void:
	var env := _environment()
	if env == null:
		return
	var q := clampi(GameState.quality_level, 0, 3)
	env.ssr_enabled = q >= 2
	env.ssil_enabled = q >= 2
	env.sdfgi_enabled = q >= 3
	env.glow_enabled = q >= 1
	env.volumetric_fog_enabled = q >= 2
	# 极高档把体积雾拉到 180 米（远郊长街对穿 230 米），低档直接关掉省一遍 raymarch。
	env.volumetric_fog_length = 180.0 if q >= 3 else 120.0
	var vp := get_viewport()
	if vp != null:
		var want := Viewport.MSAA_4X if q >= 3 \
			else (Viewport.MSAA_2X if q >= 2 else Viewport.MSAA_DISABLED)
		# 只在真的变了才写：每 1 秒重设一次 MSAA 会重建交换链、反而拖帧。
		if vp.msaa_3d != want:
			vp.msaa_3d = want
	_apply_render_scale()
	_apply_vsync()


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
