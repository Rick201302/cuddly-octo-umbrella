class_name Hud
extends CanvasLayer

## HUD：动态准星（腰射/红点/倍镜）、血量、弹药、武器名、敌人计数、受击反馈。

## 任务目标类型图标（程序化生成，HUD 与场景徽标同一套）。
const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")
const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
## 手持道具 HUD 面板与放置预览：用 preload 而不是 class_name，
## 这样不依赖脚本类名缓存，headless 自检也能直接跑。
const GearPanelScript := preload("res://scripts/ui/gear_panel.gd")
const DeployPreview3DScript := preload("res://scripts/ui/deploy_preview_3d.gd")
const GearCameraMonitorScript := preload("res://scripts/ui/gear_camera_monitor.gd")

## 血条三档：健康绿、半血黄、濒死红。只有血条恢复功能色，其余 HUD 仍走黑白。
const HEALTH_COLOR_OK := Color(0.30, 0.78, 0.42, 1.0)
const HEALTH_COLOR_WARN := Color(0.93, 0.76, 0.20, 1.0)
const HEALTH_COLOR_BAD := Color(0.88, 0.24, 0.22, 1.0)

var player: Player
var squad: Squad

var _health_bar: ProgressBar
var _health_label: Label
var _body_panel: BodyPanel
## 血条上方的伤情标识：骨折 / 流血 / 疼痛 / 手脚伤 / 体力见底。
var _status_icons: StatusIconRow
## 血条当前档位（0 绿 / 1 黄 / 2 红），只在跨档时重建 StyleBox，避免每帧新建资源。
var _health_tier := -1
var _ammo_label: Label
var _weapon_label: Label
var _throwable_label: Label
## 投掷模式一行：当前是手雷池还是支援池、选中哪一种、还剩几枚、冷却/前摇倒计时。
## 按 V 切换后没有这个的话，玩家完全不知道自己切到哪个了。
var _support_label: Label
var _fire_mode_icon: FireModeIcon
var _enemy_label: Label
var _score_label: Label
var _cycle_label: Label
var _time_curtain: ColorRect
var _banner: Label
# 导弹冲击波的全屏模糊层。和闪光弹白幕并存：白幕盖住一切，模糊只糊 3D 世界
# （压夜视/热成像之上、体力暗角之下），HUD 读数仍清楚可读。
var _sw_rect: ColorRect
var _sw_material: ShaderMaterial
var _sw_tween: Tween
# 模糊层前面的强制屏幕拷贝。同一 CanvasLayer 里屏幕纹理只在第一个用它的节点处拷一次，
# 没有它就糊不到夜视/热成像已经画好的绿底/白底（会读到那些层之前的原始画面）。
var _sw_copy: BackBufferCopy
# 医疗提示：治疗完成/被打断时短暂显示一句，玩家能分清"没药"和"被打断"。
var _note_label: Label
var _note_timer := 0.0

# 任务行动：目标列表（左上）、按住 F 交互提示（准星下方）、撤离倒计时（中上方）。
var _mission_panel: VBoxContainer
var _mission_title: Label
## 每行是 图标 + 文字 的 HBox：图标让玩家不用读完中文就知道这一条是清剿还是拆弹。
var _mission_rows: Array[HBoxContainer] = []
var _mission_icons: Array[TextureRect] = []
var _mission_labels: Array[Label] = []
var _mission_hint: Label
var _mission_timer: Label

var _banner_timer := 0.0

var _hip_cross: Control
var _reticle: ReticleCanvas
## 侦察机打上的橙色菱形：直接画在屏幕空间（隔墙也看得见），由 Support 的 recon_revealed 驱动。
var _recon: ReconCanvas
var _scope_root: Control
var _scope_material: ShaderMaterial
var _scope_mask: ColorRect


# 低体力暗角、失血脉动、治疗进度条都画在这张覆盖层上。
var _effects: EffectsCanvas
var _minimap: MinimapCanvas

# ---- 手持道具 / 部署物 ----
## 左下角的手持道具面板：盾牌耐久与裂纹、剪切进度、测距读数与失败原因、
## 部署物库存与上限。位置避开血条卡（左下）与武器卡（右下）。
var _gear_panel: Control
## 右上角的监控摄像头小窗：投影视野画面。
var _gear_monitor: Control
## 世界空间里的放置预览幽灵（半透明，可放白 / 不可放红）。
var _deploy_preview: Node3D
## 上一次已经报给玩家的测距结果，用来判断"是不是又测了一次"。
var _last_measure_shown: Dictionary = {}

var _flash := 0.0
# 夜视/热成像开启时临时提高色调映射曝光；这是色调映射前的抬亮，能救回暗部细节。
var _world_env_cache: Environment

# ---- 夜视仪 / 热成像 ----
const NVG_SHADER_PATH := "res://scripts/ui/shaders/nvg.gdshader"
const THERMAL_SHADER_PATH := "res://scripts/ui/shaders/thermal.gdshader"

# 冲击波模糊 shader 内联成字符串，不新增 .gdshader 资源文件：只有一个效果用它，
# 也不需要美术反复调参（nvg/thermal 那种才是独立文件）。
# 采样点固定 13 个（中心 1 + 内环 4 + 外环 8）：导弹冲击波要肉眼可见地糊，
# 但整屏 blur 每帧已经够贵，不做多点泊松盘或多次降采样。
const SHOCKWAVE_SHADER := """
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
// 0 = 原样输出，1 = 最强模糊。HUD 的 shockwave() 用 Tween 把它线性淡回 0。
uniform float blur_strength : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	// 注意：Godot 的 fragment 里不能写 return（编译直接报
	// "Using 'return' in the 'fragment' processor function is incorrect"），
	// 只能走 if/else 分支。
	if (blur_strength <= 0.001) {
		COLOR = texture(screen_tex, SCREEN_UV);
	} else {
	// 半径按像素算而不是按 UV：不同分辨率下"糊的程度"一致，1080p 下最糊约 40px。
	// 冲击波要的是「失焦」：近处细节全部糊掉，但远处大块轮廓还认得出来，所以
	// 核心半径之外再套一圈 1.9 倍的稀薄采样（8 个方向），形成柔和的散景光晕。
	vec2 px = SCREEN_PIXEL_SIZE * blur_strength * 40.0;
	vec2 dg = vec2(0.7071, 0.7071);
	// 权重和为 1.0，模糊不改变整体亮度，只在强光边缘把它摊开。
	vec3 c = texture(screen_tex, SCREEN_UV).rgb * 0.16;
	// 内环（半半径）：补上相邻像素之间的过渡，避免半径大时出现重影分层。
	c += texture(screen_tex, SCREEN_UV + px * vec2(0.5, 0.0)).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV - px * vec2(0.5, 0.0)).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV + px * vec2(0.0, 0.5)).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV - px * vec2(0.0, 0.5)).rgb * 0.05;
	// 中环（满半径）：四个轴向撑范围，四个对角补圆形轮廓。
	c += texture(screen_tex, SCREEN_UV + px * vec2(1.0, 0.0)).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV - px * vec2(1.0, 0.0)).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV + px * vec2(0.0, 1.0)).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV - px * vec2(0.0, 1.0)).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV + px * dg).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV - px * dg).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV + px * vec2(dg.x, -dg.y)).rgb * 0.05;
	c += texture(screen_tex, SCREEN_UV + px * vec2(-dg.x, dg.y)).rgb * 0.05;
	// 外环（1.9 倍半径）：只给很低的权重，负责把高光摊成一片，视觉上像镜头脱焦。
	vec2 ox = px * 1.9;
	c += texture(screen_tex, SCREEN_UV + ox * vec2(1.0, 0.0)).rgb * 0.03;
	c += texture(screen_tex, SCREEN_UV - ox * vec2(1.0, 0.0)).rgb * 0.03;
	c += texture(screen_tex, SCREEN_UV + ox * vec2(0.0, 1.0)).rgb * 0.03;
	c += texture(screen_tex, SCREEN_UV - ox * vec2(0.0, 1.0)).rgb * 0.03;
	c += texture(screen_tex, SCREEN_UV + ox * dg).rgb * 0.03;
	c += texture(screen_tex, SCREEN_UV - ox * dg).rgb * 0.03;
	c += texture(screen_tex, SCREEN_UV + ox * vec2(dg.x, -dg.y)).rgb * 0.03;
	c += texture(screen_tex, SCREEN_UV + ox * vec2(-dg.x, dg.y)).rgb * 0.03;
	COLOR = vec4(c, 1.0);
	}
}
"""

# 热成像开枪闪光：热像仪在枪口焰面前会瞬间过曝，整幅画面白掉一下。
const THERMAL_FLASH_TIME := 0.32
## 热源专用渲染层。热像棱镜开镜时把它从主相机的 cull_mask 里摘掉，
## 品红键色只留在画中画的镜片相机里，玩家自己的视野看不到紫色敌人。
## 位序号避开 weapon_model 的 SCOPE_LAYER(1<<1) / VIEWMODEL_LAYER(1<<2)。
const HOT_LAYER := 1 << 3
## 热源原网格挪到这层：主相机照常看（正常材质、不变紫），镜片相机排除它，
## 只拍 HOT_LAYER 上的品红副本。
const ENEMY_LAYER := 1 << 4
## 热源补扫间隔（毫秒）。敌人换装/换模型/新刷出时会新建网格，
## 500ms 的空窗在热像里就是"敌人凭空消失"，压到 200ms。
const THERMAL_SCAN_MS := 200

# 三种像管的参数。gain 是亮度增益，noise 是噪点，vignette 是暗角，fov 是相机额外视野。
# circles/radius/offset 描述圆形视场：双管两个圆、单管一个圆居中，半径和偏移按屏幕高度归一化。
# 高拾光更亮更干净但强光会过曝；大范围用 12° 视场换低增益，边缘更暗。
const NVG_PRESETS := {
	# 双管的两个圆要有一部分重叠（合在一起的双眼视场），但保留中间一条暗缝，
	# 让人一眼看出这是两根像管而不是一整块绿色画面。offset 越小重叠越多。
	"nvg_standard": {
		"gain": 1.35, "noise": 0.08, "vignette": 0.55, "fov": 0.0,
		"circles": 2.0, "radius": 0.40, "offset": 0.16,
	},
	# PVS-14：单筒单圆，孔径比双管小，亮度介于标准和高拾光之间。
	"nvg_mono": {
		"gain": 1.5, "noise": 0.07, "vignette": 0.60, "fov": 0.0,
		"circles": 1.0, "radius": 0.30, "offset": 0.0,
	},
	"nvg_highgain": {
		"gain": 1.8, "noise": 0.04, "vignette": 0.42, "fov": 0.0,
		"circles": 1.0, "radius": 0.42, "offset": 0.0,
	},
	"nvg_wide": {
		"gain": 1.2, "noise": 0.10, "vignette": 0.25, "fov": 0.0,
		"circles": 2.0, "radius": 0.50, "offset": 0.19,
	},
}

const OPTIC_LABELS := {
	"nvg_standard": "夜视 · 标准 Gen2",
	"nvg_mono": "夜视 · PVS-14 单筒",
	"nvg_highgain": "夜视 · 高拾光 Gen3",
	"nvg_wide": "夜视 · Gen2K",
	"thermal": "热成像 · 白热",
}

# 站在烟里时的全屏灰雾。3D 粒子只负责"看得见烟团"，真正挡住视线靠这一层：
# 浓度由 SmokeField 算，粒子再多也不可能填满第一人称的整个视野。
var _smoke_rect: ColorRect
# 隐藏血量的去饱和层：低血量时整屏渐灰，不显示数字。
var _desat_rect: ColorRect
var _desat_material: ShaderMaterial
## 已应用的后处理档位（读 GameState.aa_mode）。-1 = 还没写过着色器参数。
var _post_applied := -1

# 两张全屏后处理层。放在 HUD 最底层：先染整个 3D 画面，
# 准星、血量、弹药、受伤反馈再画在上面，保证 HUD 始终清晰可读。
var _nvg_rect: ColorRect
var _nvg_material: ShaderMaterial
var _thermal_rect: ColorRect
var _thermal_material: ShaderMaterial
# 很淡的模式名，不占正常读数区，只让玩家确认当前设备。
var _device_label: Label
var _nvg_applied_mode := ""
var _nvg_applied_night := false

# 热源键材质：敌人、玩家、武器、护甲在热成像里临时换成这个纯品红材质，
# thermal shader 只认这个颜色并提成白色。所有热源共用一份，避免反复创建材质。
var _thermal_hot_mat: StandardMaterial3D
var _thermal_applied := false
var _thermal_next_scan_ms := 0
# 热源记录：原网格 instance id → {"mesh", "layers", "clone"}。
# 副本不是一次性快照：每帧把 transform/可见性同步过来，失效条目当场清掉。
var _thermal_restore: Dictionary = {}
# 主相机是否已经摘掉 HOT_LAYER，以及摘之前原始的 cull_mask。
var _hot_mask_applied := false
var _hot_mask_default := 0
# 镜片相机的原始 cull_mask：开热像棱镜时它排除 ENEMY_LAYER，退出时还原。
var _scope_cam_saved: Camera3D
var _scope_cam_default := 0
# 热成像期间临时关掉辉光。敌人模型是许多薄方块拼的，辉光会把它们糊成一团灰雾，
# 关掉后每个热源才是干净的白块。
var _thermal_env: Environment
var _thermal_glow_saved := false
# 开枪瞬间的热像过曝计时，倒数到 0 恢复正常画面。
var _thermal_flash := 0.0
## 音频/音乐状态推送节流：0.25 秒一次就够，逐帧写 AudioServer 会掉帧。
var _audio_tick := 0.0
## 联机改地图/敌人数时会再次 bind()，HUD 节点和信号只能建/接一次。
var _bound := false


func bind(player_ref: Player, squad_ref: Squad) -> void:
	# HUD 排在玩家/武器之后处理：夜视大范围要覆盖 weapon_controller 每帧写回的相机 FOV，
	# 热成像也要在 player 每帧 set_aiming 之后再强制松开 ADS，所以把优先级调到最高。
	process_priority = 100
	# 只有第一次绑定清设备状态；重建小队不能把玩家手里的空投夜视仪关掉。
	if not _bound:
		GameState.optic_device = ""
	player = player_ref
	squad = squad_ref
	if player:
		if not player.damaged.is_connected(_on_damaged):
			player.damaged.connect(_on_damaged)
		if not player.heal_used.is_connected(_on_heal_used):
			player.heal_used.connect(_on_heal_used)
		if not player.heal_failed.is_connected(_on_heal_failed):
			player.heal_failed.connect(_on_heal_failed)
		if not player.defib_failed.is_connected(_on_defib_failed):
			player.defib_failed.connect(_on_defib_failed)
		if player.weapon != null and not player.weapon.fired.is_connected(_on_weapon_fired):
			player.weapon.fired.connect(_on_weapon_fired)
	if squad and not squad.leader_killed.is_connected(_on_leader_killed):
		squad.leader_killed.connect(_on_leader_killed)
	if not _bound:
		_build()
		_bound = true
	if _effects:
		_effects.player = player
	# 放置预览挂在场景里：绑定时建一次，场景重建后 _update_gear_ui 会补建。
	_ensure_deploy_preview()


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# 覆盖层插到最底层：暗角和脉动压在 3D 画面上，但不会盖住准星和状态文字。
	_effects = EffectsCanvas.new()
	_effects.set_anchors_preset(Control.PRESET_FULL_RECT)
	_effects.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_effects)
	root.move_child(_effects, 0)

	# 设备层压到最底（effects 之下），让体力暗角、失血脉动仍按原色叠在画面之上。
	_build_optics(root)
	_build_shockwave(root)

	# 烟幕层压在 3D 画面之上、准星之下：挡视线但不会把 HUD 读数一起糊掉。
	_smoke_rect = ColorRect.new()
	_smoke_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_smoke_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_smoke_rect.color = Color(0.72, 0.73, 0.72, 0.0)
	root.add_child(_smoke_rect)

	_build_recon_marks(root)
	_build_crosshair(root)
	_build_scope(root)
	# 分划画布放在遮罩之后，才能压在黑色遮罩上面。
	_build_reticle(root)
	_build_status(root)
	_build_minimap(root)
	# 手持道具面板与监控小窗：读 player.equipment / player.deployer 的状态，
	# 后端只给数据，失败原因在这里翻成中文。
	_build_gear_panels(root)

	# 昼夜切换黑幕：压在准星和状态文字之上，但公告仍显示在它上面。
	_time_curtain = ColorRect.new()
	_time_curtain.set_anchors_preset(Control.PRESET_FULL_RECT)
	_time_curtain.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_time_curtain.color = Color(0, 0, 0, 0)
	_time_curtain.visible = false
	root.add_child(_time_curtain)

	# 受击全屏红闪已按用户要求去掉："去掉受击的红圈"。

	# 横幅：顶部一条"通知"，不是屏幕正中一行大字。
	# 34px 白字压在准星正上方会挡住交战视野，而且长句（部署花费/余额/下一步）
	# 会横穿整个画面；改成上方 18px + 黑色描边，不铺底也能在天空/墙面下读出来。
	_banner = Label.new()
	_banner.add_theme_font_size_override("font_size", 18)
	_banner.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_banner.add_theme_constant_override("outline_size", 6)
	_banner.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.9))
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_banner.set_anchors_preset(Control.PRESET_CENTER)
	_banner.offset_left = -560
	_banner.offset_right = 560
	_banner.offset_top = -290
	_banner.offset_bottom = -250
	_banner.visible = false
	root.add_child(_banner)

	_ignore_mouse(root)


func _ignore_mouse(node: Node) -> void:
	if node is Control:
		(node as Control).mouse_filter = Control.MOUSE_FILTER_IGNORE
	for child in node.get_children():
		_ignore_mouse(child)


## 建两张全屏后处理层。默认都隐藏，只有 GameState.optic_device 指向对应设备时才显示，
## 隐藏状态下 ShaderMaterial 不参与渲染，也不触发 screen texture 的整屏拷贝。
func _build_optics(root: Control) -> void:
	# 热源键色用品红：场景里没有任何材质用这个颜色，色键不会误命中普通物体。
	# UNSHADED 让远近、光照都不影响键色纯度，关雾避免远处热源被雾染灰后检不出来。
	# 亮度压到 0.5：热像棱镜是画中画，镜片外面的世界照常显示，纯亮品红会在镜片外
	# 漏出一个刺眼的粉色人形；压暗后镜片外只是一点暗紫，镜片内侧仍能满键提白。
	_thermal_hot_mat = StandardMaterial3D.new()
	_thermal_hot_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_thermal_hot_mat.albedo_color = Color(0.5, 0.0, 0.5)
	_thermal_hot_mat.disable_fog = true

	_nvg_rect = ColorRect.new()
	_nvg_rect.name = "NightVision"
	_nvg_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_nvg_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_nvg_rect.color = Color.WHITE
	_nvg_rect.visible = false
	_nvg_material = ShaderMaterial.new()
	_nvg_material.shader = load(NVG_SHADER_PATH)
	_nvg_rect.material = _nvg_material
	root.add_child(_nvg_rect)
	root.move_child(_nvg_rect, 0)

	_thermal_rect = ColorRect.new()
	_thermal_rect.name = "Thermal"
	_thermal_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_thermal_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_thermal_rect.color = Color.WHITE
	_thermal_rect.visible = false
	_thermal_material = ShaderMaterial.new()
	_thermal_material.shader = load(THERMAL_SHADER_PATH)
	_thermal_rect.material = _thermal_material
	root.add_child(_thermal_rect)
	root.move_child(_thermal_rect, 1)

	_device_label = Label.new()
	_device_label.add_theme_font_size_override("font_size", 14)
	_device_label.add_theme_color_override("font_color", Color(0.65, 0.78, 0.62, 0.55))
	_device_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_device_label.offset_left = 24
	_device_label.offset_top = 16
	_device_label.offset_right = 340
	_device_label.offset_bottom = 40
	_device_label.visible = false
	root.add_child(_device_label)


## 冲击波模糊层。默认隐藏——隐藏的 ShaderMaterial 不请求 screen texture 拷贝，零开销。
## 层级插在体力暗角之前、夜视/热成像之后：糊的是玩家看到的"世界"，
## 而暗角、准星、血量弹药都画在更上层，被冲击波糊过之后仍然能照着打。
func _build_shockwave(root: Control) -> void:
	_sw_rect = ColorRect.new()
	_sw_rect.name = "ShockwaveBlur"
	_sw_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	# 全屏覆盖层绝不能吃输入：鼠标要照常落到 3D 世界和暂停菜单上。
	_sw_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# 底色必须是全透明，不能是白色：这层是 shader 全覆盖，颜色本身用不到，
	# 但 shader 一旦编译失败（之前 fragment 里写过非法 return 就是这样），
	# ColorRect 会退化成自己的纯色——纯白就是"整屏白闪一下"。透明底最坏也只是没效果。
	_sw_rect.color = Color(0, 0, 0, 0)
	_sw_rect.visible = false
	var sh := Shader.new()
	sh.code = SHOCKWAVE_SHADER
	_sw_material = ShaderMaterial.new()
	_sw_material.shader = sh
	_sw_material.set_shader_parameter("blur_strength", 0.0)
	_sw_rect.material = _sw_material
	root.add_child(_sw_rect)
	# 按 _effects 的实际下标插入，不写死数字，后面再加层也不会插错位置。
	root.move_child(_sw_rect, _effects.get_index())
	# BackBufferCopy 必须紧贴在模糊层之前（按树序），才会在模糊之前重新拷一帧。
	# 平时隐藏：隐藏的 CanvasItem 不进渲染列表，不产生每帧多一次拷贝的开销。
	_sw_copy = BackBufferCopy.new()
	_sw_copy.name = "ShockwaveBackBuffer"
	_sw_copy.copy_mode = BackBufferCopy.COPY_MODE_VIEWPORT
	_sw_copy.visible = false
	root.add_child(_sw_copy)
	root.move_child(_sw_copy, _sw_rect.get_index())


func _build_crosshair(root: Control) -> void:
	# 自绘的固定准心：四段短线 + 中心点，不随散布扩散，也没有投掷抛物线。
	_hip_cross = preload("res://scripts/ui/crosshair.gd").new()
	_hip_cross.set_anchors_preset(Control.PRESET_CENTER)
	_hip_cross.offset_left = -16
	_hip_cross.offset_top = -16
	_hip_cross.offset_right = 16
	_hip_cross.offset_bottom = 16
	_hip_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_hip_cross)


## 分划画布：红点 / 环形 / 十字 / 密位刻度都在这里画。
## 3D 模型里不放发光点，否则会与这张画布叠出双影。
func _build_reticle(root: Control) -> void:
	_reticle = ReticleCanvas.new()
	_reticle.set_anchors_preset(Control.PRESET_FULL_RECT)
	_reticle.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_reticle.visible = false
	root.add_child(_reticle)


func _build_scope(root: Control) -> void:
	_scope_root = Control.new()
	_scope_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scope_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scope_root.visible = false
	root.add_child(_scope_root)

	# 倍镜的放大画面不再由 HUD 画：每一块镜片都是枪上真实的 3D 目镜（模型里的 ScopeView），
	# 画面和红点镜片一样随枪摆动，外面能看到真实的镜体与枪身。
	# 这里只保留热成像设备用的全屏圆形遮罩（optic_device == "thermal" 那条独立链路）。
	# 圆形遮罩只剩热成像设备在用（全屏白热圆盘），普通倍镜走上面的方窗。
	# 圆外纯黑，圆内透出放大画面。
	var mask := ColorRect.new()
	mask.set_anchors_preset(Control.PRESET_FULL_RECT)
	mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	# 用带 center 参数的投影遮罩：开镜过渡时圆孔跟着 3D 目镜的投影位置走。
	mat.shader = load("res://scripts/weapons/shaders/scope_mask_projected.gdshader")
	mat.set_shader_parameter("aspect", 1.777)
	mat.set_shader_parameter("radius", 0.32)
	mat.set_shader_parameter("center", Vector2(0.5, 0.5))
	mask.material = mat
	_scope_root.add_child(mask)
	_scope_mask = mask
	_scope_material = mat
	# 十字线不在这里建：分划统一由 ReticleCanvas 画，且画在遮罩之上。


func _build_status(root: Control) -> void:
	_enemy_label = Label.new()
	_enemy_label.add_theme_font_size_override("font_size", 20)
	_enemy_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_enemy_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_enemy_label.offset_left = -180
	_enemy_label.offset_right = 180
	_enemy_label.offset_top = 18
	# 默认隐藏：只有作弊模式（F1 面板）才显示剩余敌人。
	_enemy_label.visible = false
	root.add_child(_enemy_label)

	# 资金放右上角，和左上/中上的战斗信息分开，扫一眼就能读。
	# 资金读数：右上角一行小字。原来 20px 金色，是整套黑白 HUD 里唯一的彩色元素。

	# 昼夜更替倒计时：放在资金下方，只有任务时段选 cycle 时才显示。
	_cycle_label = Label.new()
	_cycle_label.add_theme_font_size_override("font_size", 16)
	_cycle_label.add_theme_color_override("font_color", Color(0.76, 0.82, 0.9))
	_cycle_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_cycle_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_cycle_label.offset_left = -260
	_cycle_label.offset_top = 52
	_cycle_label.offset_right = -32
	_cycle_label.offset_bottom = 80
	_cycle_label.visible = false
	root.add_child(_cycle_label)

	# PVP/死亡竞赛计分板：固定在左上角，显示每个 peer 的 K/D。
	_score_label = Label.new()
	_score_label.add_theme_font_size_override("font_size", 16)
	_score_label.add_theme_color_override("font_color", Color(0.88, 0.9, 0.84))
	_score_label.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_score_label.offset_left = 24
	_score_label.offset_top = 64
	_score_label.offset_right = 360
	_score_label.offset_bottom = 220
	_score_label.visible = false
	root.add_child(_score_label)

	# 任务行动目标列表：占用左上角同一块区域（任务行动与 PVP 计分互斥出现）。
	_mission_panel = VBoxContainer.new()
	_mission_panel.set_anchors_preset(Control.PRESET_TOP_LEFT)
	_mission_panel.offset_left = 24
	_mission_panel.offset_top = 64
	_mission_panel.offset_right = 420
	_mission_panel.offset_bottom = 260
	_mission_panel.add_theme_constant_override("separation", 2)
	_mission_panel.visible = false
	root.add_child(_mission_panel)

	_mission_title = Label.new()
	_mission_title.add_theme_font_size_override("font_size", 17)
	_mission_title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_mission_title.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.85))
	_mission_title.add_theme_constant_override("outline_size", 4)
	_mission_panel.add_child(_mission_title)

	# 按住 F 交互提示：准星下方，不遮血条与弹药。
	_mission_hint = Label.new()
	_mission_hint.add_theme_font_size_override("font_size", 18)
	_mission_hint.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_mission_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mission_hint.set_anchors_preset(Control.PRESET_CENTER)
	_mission_hint.offset_left = -320
	_mission_hint.offset_right = 320
	_mission_hint.offset_top = 36
	_mission_hint.offset_bottom = 64
	_mission_hint.visible = false
	root.add_child(_mission_hint)

	# 撤离倒计时：中上方，和顶部敌人计数分开一行。
	_mission_timer = Label.new()
	_mission_timer.add_theme_font_size_override("font_size", 17)
	_mission_timer.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_mission_timer.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_mission_timer.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_mission_timer.offset_left = -200
	_mission_timer.offset_right = 200
	_mission_timer.offset_top = 46
	_mission_timer.offset_bottom = 74
	_mission_timer.visible = false
	root.add_child(_mission_timer)

	# 左下状态底卡（血量）
	var vitals_card := PanelContainer.new()
	vitals_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	TacticalUIScript.style_hud_card(vitals_card, 0, 0)
	vitals_card.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	vitals_card.offset_left = 18
	vitals_card.offset_top = -128
	vitals_card.offset_right = 280
	vitals_card.offset_bottom = -28
	root.add_child(vitals_card)

	# 血容量条：0..100 对应 0..MAX_BLOOD cc；旁边是七部位人形图。
	_health_bar = ProgressBar.new()
	_health_bar.max_value = 100.0
	_health_bar.value = 100.0
	_health_bar.show_percentage = false
	_health_bar.add_theme_stylebox_override("background",
		TacticalUIScript.make_box(Color(0, 0, 0, 0.9), TacticalUIScript.BORDER_SUBTLE, 0, 1, 0, 0))
	_health_bar.add_theme_stylebox_override("fill",
		TacticalUIScript.make_box(HEALTH_COLOR_OK, HEALTH_COLOR_OK, 0, 0, 0, 0))
	_health_bar.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_health_bar.offset_left = 28
	_health_bar.offset_top = -64
	_health_bar.offset_right = 268
	_health_bar.offset_bottom = -40
	root.add_child(_health_bar)

	# 伤情图标压着血条上方：没有图标就是健康，出图标说明该吃药了。
	_status_icons = StatusIconRow.new()
	_status_icons.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_status_icons.offset_left = 28
	_status_icons.offset_top = -120
	_status_icons.offset_right = 268
	_status_icons.offset_bottom = -96
	_status_icons.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_status_icons)

	_health_label = Label.new()
	_health_label.add_theme_font_size_override("font_size", 16)
	_health_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_health_label.offset_left = 32
	_health_label.offset_top = -90
	_health_label.offset_right = 268
	_health_label.offset_bottom = -66
	root.add_child(_health_label)

	# 七部位人形图：竖在血条左边，一眼看出哪条胳膊/腿被打废。
	_body_panel = BodyPanel.new()
	_body_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_body_panel.offset_left = 20
	_body_panel.offset_top = -286
	_body_panel.offset_right = 116
	_body_panel.offset_bottom = -136
	_body_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_body_panel)

	# 低血量去饱和层：压在 3D 与 HUD 之间，取样屏幕纹理做灰度。
	_desat_rect = ColorRect.new()
	_desat_rect.name = "Desaturate"
	_desat_rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	_desat_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_desat_rect.color = Color.WHITE
	_desat_material = ShaderMaterial.new()
	_desat_material.shader = load("res://scripts/ui/shaders/desat.gdshader")
	_desat_material.set_shader_parameter("amount", 0.0)
	_desat_rect.material = _desat_material
	_apply_post_fx()
	root.add_child(_desat_rect)
	# 去饱和层压到最底：先处理 3D 画面，夜视/热成像滤镜再叠在上面，
	# 否则低血量时会把夜视绿/热像灰一起洗成黑白。
	root.move_child(_desat_rect, 0)

	_note_label = Label.new()
	_note_label.add_theme_font_size_override("font_size", 16)
	_note_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_note_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_note_label.offset_left = 32
	_note_label.offset_top = -114
	_note_label.offset_right = 420
	_note_label.offset_bottom = -92
	_note_label.visible = false
	root.add_child(_note_label)

	# 右下武器/弹药/投掷底卡
	var weapon_card := PanelContainer.new()
	weapon_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	TacticalUIScript.style_hud_card(weapon_card, 0, 0)
	weapon_card.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	weapon_card.offset_left = -392
	weapon_card.offset_top = -182
	weapon_card.offset_right = -18
	weapon_card.offset_bottom = -26
	root.add_child(weapon_card)

	_ammo_label = Label.new()
	_ammo_label.add_theme_font_size_override("font_size", 26)
	_ammo_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_ammo_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_ammo_label.offset_left = -300
	_ammo_label.offset_top = -76
	_ammo_label.offset_right = -32
	_ammo_label.offset_bottom = -38
	root.add_child(_ammo_label)

	_weapon_label = Label.new()
	_weapon_label.add_theme_font_size_override("font_size", 15)
	_weapon_label.add_theme_color_override("font_color", Color(0.68, 0.7, 0.66))
	_weapon_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_weapon_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_weapon_label.offset_left = -340
	_weapon_label.offset_top = -108
	_weapon_label.offset_right = -32
	_weapon_label.offset_bottom = -80
	root.add_child(_weapon_label)

	# 当前投掷物：只显示种类和数量，不写按键提示，避免再把 HUD 撑满。
	_throwable_label = Label.new()
	_throwable_label.add_theme_font_size_override("font_size", 16)
	_throwable_label.add_theme_color_override("font_color", Color(0.78, 0.80, 0.72))
	_throwable_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_throwable_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_throwable_label.offset_left = -380
	_throwable_label.offset_top = -148
	_throwable_label.offset_right = -136
	_throwable_label.offset_bottom = -118
	root.add_child(_throwable_label)

	# 投掷模式：投掷物那一行上面再一行，两套池都显示（手雷模式显示当前投掷物）。
	# 用与投掷物同一套配色/字号，避免又多一种视觉层级。
	_support_label = Label.new()
	_support_label.add_theme_font_size_override("font_size", 15)
	_support_label.add_theme_color_override("font_color", Color(0.90, 0.78, 0.52))
	_support_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_support_label.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_support_label.offset_left = -460
	_support_label.offset_top = -172
	_support_label.offset_right = -136
	_support_label.offset_bottom = -150
	root.add_child(_support_label)

	# 射击模式只用图标：单发一个子弹，连发三个子弹。不再占一行文字。
	_fire_mode_icon = FireModeIcon.new()
	_fire_mode_icon.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	_fire_mode_icon.offset_left = -128
	_fire_mode_icon.offset_top = -148
	_fire_mode_icon.offset_right = -32
	_fire_mode_icon.offset_bottom = -112
	_fire_mode_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fire_mode_icon.visible = false
	root.add_child(_fire_mode_icon)


func show_banner(text: String, duration := 0.0) -> void:
	if _banner:
		_banner.text = text
		_banner.visible = true
		_banner_timer = duration


## 任务行动目标列表。rows 为空时整块隐藏。
## rows 每项可以是字符串，也可以是 {kind, text, done}：
## kind 决定左侧类型图标（MissionDefs.icon_texture），done 决定是否显示成已完成；
## 兼容老写法：字符串行以 "✔" 开头即视为已完成。
func set_mission_panel(title: String, rows: Array) -> void:
	if _mission_panel == null:
		return
	if rows.is_empty():
		_mission_panel.visible = false
		return
	_mission_title.text = title
	# 行数只在第一次出现时增建，之后复用控件，避免每帧 new 一堆节点。
	while _mission_rows.size() < rows.size():
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		row.mouse_filter = Control.MOUSE_FILTER_IGNORE
		var icon := TextureRect.new()
		icon.custom_minimum_size = Vector2(20, 20)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		icon.visible = false
		row.add_child(icon)
		var label := Label.new()
		label.add_theme_font_size_override("font_size", 15)
		label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(label)
		_mission_panel.add_child(row)
		_mission_rows.append(row)
		_mission_icons.append(icon)
		_mission_labels.append(label)
	for i in _mission_rows.size():
		var row: HBoxContainer = _mission_rows[i]
		row.visible = i < rows.size()
		if not row.visible:
			continue
		var raw: Variant = rows[i]
		var text := ""
		var kind := ""
		var done := false
		if raw is Dictionary:
			var entry: Dictionary = raw
			text = String(entry.get("text", ""))
			kind = String(entry.get("kind", ""))
			done = bool(entry.get("done", false))
		else:
			text = String(raw)
			done = text.begins_with("✔")
		var icon: TextureRect = _mission_icons[i]
		icon.visible = kind != ""
		if icon.visible:
			icon.texture = MissionDefsScript.icon_texture(kind)
		var label: Label = _mission_labels[i]
		label.text = text
		label.add_theme_color_override("font_color",
			Color(0.62, 0.8, 0.62) if done else Color(0.87, 0.88, 0.84))
	_mission_panel.visible = true


## 准星下方的任务交互提示；传空串隐藏。
func set_mission_hint(text: String) -> void:
	if _mission_hint == null:
		return
	_mission_hint.text = text
	_mission_hint.visible = text != ""


## 撤离倒计时；seconds < 0 隐藏。
func set_mission_timer(seconds: float) -> void:
	if _mission_timer == null:
		return
	if seconds < 0.0:
		_mission_timer.visible = false
		return
	_mission_timer.visible = true
	var total := maxi(0, int(ceil(seconds)))
	_mission_timer.text = "撤离倒计时 %02d:%02d" % [total / 60, total % 60]


## 右上角昼夜更替倒计时。seconds < 0 表示当前不是 cycle 模式，隐藏读数。
func set_time_cycle_countdown(seconds: float) -> void:
	if _cycle_label == null:
		return
	if seconds < 0.0:
		_cycle_label.visible = false
		return
	_cycle_label.visible = true
	var total := maxi(0, int(ceil(seconds)))
	_cycle_label.text = "昼夜更替 %02d:%02d" % [total / 60, total % 60]


## 全屏黑幕淡入/淡出。alpha=0 时淡出结束后隐藏节点，避免一直挡着鼠标。
func fade_time_curtain(alpha: float, duration: float) -> void:
	if _time_curtain == null:
		return
	_time_curtain.visible = true
	var tween := create_tween()
	tween.tween_property(_time_curtain, "color:a", alpha, maxf(duration, 0.01))
	if alpha <= 0.0:
		tween.tween_callback(func() -> void: _time_curtain.visible = false)


## 冲击波：intensity 0..1 控制模糊强度，0.16 秒糊到位后 duration 秒内慢慢回焦。
## 用模糊而不是第二层白幕：白幕是闪光弹的语言（"看不见了"），
## 导弹冲击波要的是"脑子震懵、画面糊掉但还能还击"，读数必须留着。
## 与闪光弹的白幕互不干扰，两者可以同时存在。
func shockwave(intensity: float, duration: float) -> void:
	if _sw_rect == null or _sw_material == null:
		return
	var peak := clampf(intensity, 0.0, 1.0)
	if peak <= 0.001 or duration <= 0.0:
		return
	# 重复调用先杀掉上一段 Tween：多条 Tween 同写一个 uniform 会让 blur 叠加变重，
	# 而且不重建节点，保证整个 HUD 里始终只有一层模糊。
	if _sw_tween != null and _sw_tween.is_valid():
		_sw_tween.kill()
	_sw_rect.visible = true
	if _sw_copy != null:
		_sw_copy.visible = true
	_sw_material.set_shader_parameter("blur_strength", 0.0)
	_sw_tween = create_tween()
	# 先 0.16 秒「糊上去」：镜头像被震偏了焦，再按 duration 慢慢回焦。
	# 直接给峰值再线性淡出会像贴了一张静态模糊图，没有"失焦那一瞬"。
	_sw_tween.tween_method(_set_shockwave_blur, 0.0, peak, 0.16)
	_sw_tween.tween_method(_set_shockwave_blur, peak, 0.0, duration)
	_sw_tween.tween_callback(_hide_shockwave)


func _set_shockwave_blur(strength: float) -> void:
	if _sw_material != null:
		_sw_material.set_shader_parameter("blur_strength", strength)


func _hide_shockwave() -> void:
	# 淡完立即隐藏：隐藏状态的 ShaderMaterial 不再参与渲染，也就不会每帧拷整屏。
	if _sw_material == null or _sw_rect == null:
		return
	_sw_material.set_shader_parameter("blur_strength", 0.0)
	_sw_rect.visible = false
	if _sw_copy != null:
		_sw_copy.visible = false


func _on_leader_killed() -> void:
	show_banner("敌方指挥链断裂", 2.5)


func _on_damaged(_amount: float) -> void:
	_flash = 0.32


## 开枪时给热像仪记一次过曝。只有热成像开着的时候才看得见。
func _on_weapon_fired() -> void:
	_thermal_flash = THERMAL_FLASH_TIME


## PVP/死亡竞赛常驻计分板。主机广播的 Net.scores 是唯一数据源。
func _refresh_scoreboard() -> void:
	if _score_label == null:
		return
	var online_duel := Net.online() \
		and (Net.game_mode == "pvp" or Net.game_mode == "deathmatch")
	var solo_dm := not Net.online() and GameState.is_deathmatch()
	if not (online_duel or solo_dm):
		_score_label.visible = false
		return
	_score_label.visible = true
	if solo_dm:
		# 单人死亡竞赛没有 Net.scores：直接读本局本地记分，胜负看击杀差。
		var solo_diff := GameState.dm_player_kills - GameState.dm_ai_kills
		_score_label.text = "\n".join(PackedStringArray([
			"击杀 / 死亡",
			"你   K %d   D %d" % [GameState.dm_player_kills, GameState.dm_ai_kills],
			"AI   K %d" % GameState.dm_ai_kills,
			"差值 %+d ｜ 目标 %d" % [solo_diff, GameState.win_kill_gap],
		]))
		return
	var ids: Array[int] = [Net.local_id()]
	for id in multiplayer.get_peers():
		ids.append(int(id))
	ids.sort()
	var lines := PackedStringArray(["击杀 / 死亡"])
	for id in ids:
		var score: Dictionary = Net.scores.get(id, {})
		var tag := "你" if id == Net.local_id() else Net.display_name_for(id)
		lines.append("%s   K %d   D %d" % [
			tag, int(score.get("kills", 0)), int(score.get("deaths", 0))])
	_score_label.text = "\n".join(lines)


## 玩家站在烟里时用全屏灰雾挡住视线。3D 粒子负责"远处能看到一团烟"，
## 这里负责"走进去就真的看不见"——粒子永远填不满第一人称视野。
func _update_smoke_overlay() -> void:
	if _smoke_rect == null:
		return
	var density := 0.0
	if player != null and is_instance_valid(player) and player.is_alive():
		density = SmokeField.density_at(player.global_position + Vector3(0, 1.5, 0))
	# 边缘只轻微发灰，中心压到 0.97：站在烟团正中间几乎完全看不见路。
	var alpha := clampf(density * 1.35, 0.0, 0.97)
	# 热成像几乎完全穿透烟：浓度只留 5%，几乎不挡视线。
	if GameState.optic_device == "thermal":
		alpha *= 0.05
	_smoke_rect.color = Color(0.72, 0.73, 0.72, alpha)


func _on_heal_used(item_name: String) -> void:
	_note("使用 %s" % item_name)


func _on_heal_failed(reason: String) -> void:
	_note(reason)


func _on_defib_failed(reason: String) -> void:
	_note(reason, 2.6)


func _note(text: String, duration := 1.8) -> void:
	if _note_label == null:
		return
	_note_label.text = text
	_note_label.visible = true
	_note_timer = duration


# ================================================================ 视觉设备

func _is_deathmatch_mode() -> bool:
	return GameState.is_deathmatch()


## 夜视仪和热成像共用 N 键：只开关"本局佩戴的那一件"。
## 不再运行时自动换设备——否则按完 N 再按 T 就能同时吃到两种视野。
func _toggle_device() -> void:
	var device: String = GameState.equipped_device
	# 死亡竞赛只认空投解锁；本局没佩戴但捡到过，自动补一个。
	if device == "":
		if _is_deathmatch_mode():
			if GameState.dm_nvg_unlocked:
				device = "nvg_standard"
			elif GameState.dm_thermal_unlocked:
				device = "thermal"
		else:
			for candidate in ["nvg_standard", "nvg_mono", "nvg_highgain", "nvg_wide"]:
				if GameState.device_owned(String(candidate)):
					device = String(candidate)
					break
			if device == "" and GameState.device_owned("thermal"):
				device = "thermal"
		if device == "":
			_note("未佩戴光学设备")
			return
		# 只在"本局还没戴任何设备"时补戴一次；之后绝不自动换。
		GameState.equipped_device = device
	elif not _is_deathmatch_mode() and not GameState.device_owned(device):
		# 上一局（射击场/死斗）全解锁时留下的佩戴记录可能不归你：摘掉，换一件真正买过的。
		GameState.sanitize_equipped_device()
		device = ""
		for candidate in ["nvg_standard", "nvg_mono", "nvg_highgain", "nvg_wide"]:
			if GameState.device_owned(String(candidate)):
				device = String(candidate)
				break
		if device == "" and GameState.device_owned("thermal"):
			device = "thermal"
		if device == "":
			_note("未佩戴光学设备")
			return
		GameState.equipped_device = device
	# 只允许开关佩戴的这件：夜视或热成像，二选一。
	if not (device.begins_with("nvg_") or device == "thermal"):
		_note("光学设备无效")
		return
	if _is_deathmatch_mode():
		if device.begins_with("nvg_") and not GameState.dm_nvg_unlocked:
			_note("没有夜视仪 — 找空投补给")
			return
		if device == "thermal" and not GameState.dm_thermal_unlocked:
			_note("没有热成像仪 — 找空投补给")
			return
	var next := "" if GameState.optic_device == device else device
	_set_optic_device(next)


func _set_optic_device(device: String) -> void:
	if device == GameState.optic_device:
		return
	# 夜视与热成像共用一个字段，写入即自动互斥，不需要额外的关闭流程。
	GameState.optic_device = device
	Sfx.play("switch", -12.0)
	# 夜视/热像决定整个世界环境用白天基准还是夜间压暗，必须在同一帧重算：
	# 只等 main._process 的下一帧检测或 LightControl 的每秒轮询，黑天会先亮一下。
	var root := get_tree().current_scene
	if root != null and root.has_method("apply_time_of_day"):
		root.call("apply_time_of_day")
	LightControl.apply_now()
	# 热成像下 3D 烟团也变淡：范围不变，浓度降低。
	_apply_smoke_density(GameState.optic_device == "thermal")
	_update_optics()


## 热成像开关时调整所有烟团的 3D 不透明度。
## 烟团范围（SmokeField 的判定半径）不动，只是热像里"穿"过去能看见更多。
func _apply_smoke_density(thermal: bool) -> void:
	# 热成像下 3D 烟团只剩 5% 浓度：范围不变，但几乎看穿。
	var target_alpha := 0.05 if thermal else 1.0
	for node in get_tree().get_nodes_in_group("smoke_clouds"):
		var cloud := node as GPUParticles3D
		if cloud == null:
			continue
		var quad := cloud.draw_pass_1 as QuadMesh
		if quad == null or quad.material == null:
			continue
		var mat := quad.material as StandardMaterial3D
		if mat == null:
			continue
		var color := mat.albedo_color
		color.a = target_alpha
		mat.albedo_color = color


func _unhandled_input(event: InputEvent) -> void:
	# 暂停/背包（背包会把树暂停）和部署台打开时不响应设备切换。
	if get_tree().paused or GameState.deploying:
		return
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	# project.godot 不接受新增 InputMap 动作，直接按物理键位判断，和 TestMode 的 F1 做法一致。
	var code: int = key.physical_keycode
	if code == 0:
		code = key.keycode
	match code:
		KEY_N:
			_toggle_device()
			get_viewport().set_input_as_handled()


# ================================================================ 手持道具 / 部署物

## 建两块面板：左下角的道具状态面板、右上角的监控小窗。
func _build_gear_panels(root: Control) -> void:
	_gear_panel = GearPanelScript.new()
	_gear_panel.name = "GearPanel"
	_gear_panel.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	_gear_panel.offset_left = 18
	# 只在建造模式显示；压到血条卡上方，别和血量/伤情图标叠在一起。
	_gear_panel.offset_top = -300
	_gear_panel.offset_right = 296
	_gear_panel.offset_bottom = -118
	root.add_child(_gear_panel)

	_gear_monitor = GearCameraMonitorScript.new()
	_gear_monitor.name = "GearCameraMonitor"
	_gear_monitor.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	# 紧贴小地图下沿：右上角资金 → 小地图 → 监控画面，视线不用横跨半屏。
	_gear_monitor.offset_left = -272
	# 两个监控窗口竖着叠：单窗约 140 高，留到 600 不至于压到底部弹药卡。
	_gear_monitor.offset_top = 308
	_gear_monitor.offset_right = -32
	_gear_monitor.offset_bottom = 600
	root.add_child(_gear_monitor)


## 放置预览幽灵挂在场景里（不是 HUD 里）：它要跟着世界走。
## 上一局留下的同名节点先收掉，避免出现两个幽灵。
func _ensure_deploy_preview() -> void:
	if _deploy_preview != null and is_instance_valid(_deploy_preview):
		return
	_deploy_preview = null
	var scene := get_tree().current_scene
	if scene == null:
		return
	for child in scene.get_children():
		if child.name == "DeployPreview" and is_instance_valid(child):
			child.queue_free()
	var preview := DeployPreview3DScript.new()
	preview.name = "DeployPreview"
	preview.setup(player)
	scene.add_child(preview)
	_deploy_preview = preview


## 每帧刷新手持道具面板与监控小窗。
## 放在 _process 的早期 return 之前：玩家还没拿到武器时，
## 道具面板（盾牌、部署物）照样要显示。
func _update_gear_ui() -> void:
	if _gear_panel == null:
		return
	if player == null or not is_instance_valid(player):
		_gear_panel.clear()
		if _gear_monitor != null:
			_gear_monitor.visible = false
		return
	_ensure_deploy_preview()

	var equip_state: Dictionary = {}
	if player.equipment != null:
		equip_state = player.equipment.state()
	# 玩家那边先测到、后端把结果存下来了，这里补一条提示（面板上也有常驻读数）。
	_track_measure(equip_state)

	var check: Dictionary = {}
	if _deploy_preview != null and is_instance_valid(_deploy_preview):
		check = _deploy_preview.poll()
	_gear_panel.refresh(equip_state, _collect_deploy_state(check))
	if _gear_monitor != null:
		_gear_monitor.refresh()


## 部署侧读数：选中什么、还能放几个、本局已经放了几个、总共能放几个。
func _collect_deploy_state(check: Dictionary) -> Dictionary:
	var data := {
		"build_mode": false,
		"selected": "",
		"name": "",
		"available": [],
		"check": check,
		"stock": 0,
		"per_round": 0,
		"placed": 0,
		"limit": GameState.max_deployables(),
		"placing": false,
		"progress": 0.0,
	}
	if player == null or not is_instance_valid(player):
		return data
	var deployer = player.deployer
	if deployer == null:
		return data
	data["build_mode"] = deployer.build_mode
	data["placing"] = deployer.is_placing()
	data["progress"] = deployer.place_progress()
	var selected: String = deployer.selected_id
	# 建造模式没选中时，预览用的是"借用"的第一种可部署物，
	# 面板要显示的也是它，玩家才不会以为界面没反应。
	if selected == "" and _deploy_preview != null and is_instance_valid(_deploy_preview):
		selected = _deploy_preview.preview_id
	data["selected"] = selected
	data["available"] = deployer.available_ids()
	if selected != "":
		data["name"] = GearDefs.display_name(selected)
		data["stock"] = GameState.deployable_left(selected)
		data["per_round"] = GearDefs.max_per_round(selected)
		# 交接文档里写的是 GameState.deployable_in_use(id, 队伍)，
		# 但仓库里没有这个函数；已放数量走 DeployField.count_of(id, 队伍)。
		data["placed"] = DeployField.count_of(selected, "player")
		# 每局只带一种部署物：上限就是这一种的上限，不是三种之和。
		data["limit"] = GearDefs.max_per_round(selected)
	return data


## 报一次测距结果：只记状态。成功读数在测距镜里，失败（挡住/超距/松手打断）
## 一律静默——玩家要的是"按住就有数"，不该被一行失败原因打断视线。
func _show_measure(measure: Dictionary) -> void:
	_last_measure_shown = measure.duplicate(true)


## 轮询后端存下来的测距结果：玩家那边先测到时，这里补一条提示。
func _track_measure(equip_state: Dictionary) -> void:
	var measure: Dictionary = equip_state.get("last_measure", {})
	if measure.is_empty():
		return
	if measure == _last_measure_shown:
		return
	_show_measure(measure)


## 每帧同步设备层的显隐、夜视参数和热成像的 ADS 抑制。
func _update_optics() -> void:
	var device: String = GameState.optic_device
	var nvg_on := device.begins_with("nvg_")
	var thermal_on := device == "thermal"
	# 热成像棱镜（枪上瞄具）开镜后是画中画：全屏热像盘不出现，白热在枪上镜片的
	# shader 里做（同样带点阵/扫描线），但穿烟、扫描替换、曝光仍按热像处理。
	var scope_thermal := false
	if player != null and player.weapon != null:
		scope_thermal = player.weapon.is_scoped() 				and Optics.is_thermal(player.weapon.current_optic())
	var thermal_view := thermal_on or scope_thermal

	if _nvg_rect != null:
		_nvg_rect.visible = nvg_on
		# 参数只在换档时写一次，避免每帧重复 set_shader_parameter。
		if nvg_on and (device != _nvg_applied_mode
				or GameState.night_mode != _nvg_applied_night):
			_apply_nvg_preset(device)
			_nvg_applied_night = GameState.night_mode
		elif not nvg_on:
			_nvg_applied_mode = ""
	if _thermal_rect != null:
		# 全屏热像盘只给头戴热像仪；热像棱镜的放大画面在镜片里，盖全屏会把枪和镜体糊掉。
		_thermal_rect.visible = thermal_on
		# 枪口焰把整幅热像冲白：热源和墙体轮廓一起被过曝盖住，持续 0.32 秒。
		if thermal_on and _thermal_material != null:
			_thermal_material.set_shader_parameter("circle_radius", 0.32)
			_thermal_material.set_shader_parameter("pixel_grid", 0.0)
			_thermal_material.set_shader_parameter(
				"flash", clampf(_thermal_flash / THERMAL_FLASH_TIME, 0.0, 1.0))
			# 场景已切到白天底图，把背景灰阶抬到能读出街道和建筑轮廓，敌人仍是纯白。
			_thermal_material.set_shader_parameter("ambient_floor", 0.15)
			_thermal_material.set_shader_parameter("ambient_gain", 0.78)

	# 热成像不是全屏滤镜，而是先把热源换成品红键色再提白，所以开关时要扫描/还原场景。
	# 开启期间按 THERMAL_SCAN_MS 补扫一次，换枪或换瞄具重建出来的武器网格才会被补上。
	if thermal_view != _thermal_applied:
		_thermal_applied = thermal_view
		# 直接捡起空投热成像不会走 _set_optic_device，这里补一次烟团透明度调整。
		_apply_smoke_density(thermal_view)
		if thermal_view:
			_thermal_next_scan_ms = 0
			_thermal_toggle_glow(true)
		else:
			_thermal_restore_all()
			_thermal_toggle_glow(false)
	if thermal_view and Time.get_ticks_msec() >= _thermal_next_scan_ms:
		_thermal_next_scan_ms = Time.get_ticks_msec() + THERMAL_SCAN_MS
		_thermal_scan_hot()
	# 副本必须跟着本体走：敌人走路/换装/换姿势时如果只靠补扫，镜片里的白热人形
	# 会停在扫描那一刻的位置上，看起来就是"热成像里没有敌人"。
	if thermal_view:
		_thermal_sync_hot()

	# 热源用"本体 + 品红副本"两套渲染：热像棱镜开镜时主视野拍本体（正常外观、
	# 敌人照常可见），镜片相机拍副本（键色提白）；头戴整屏热像则相反，只拍副本。
	_apply_hot_mask(scope_thermal, thermal_on)

	if _device_label != null:
		_device_label.visible = device != ""
		if device != "":
			_device_label.text = String(OPTIC_LABELS.get(device, device))

	_apply_nvg_fov(device)
	_apply_vision_exposure(nvg_on, thermal_view)


## 夜视/热成像专用曝光。夜间环境亮度只有 0.01 量级，屏幕纹理里的暗部已经量化成 0，
## 只靠后处理增益救不回来；这里在色调映射前把画面提亮，关闭设备时恢复原值。
func _apply_vision_exposure(nvg_on: bool, thermal_on: bool) -> void:
	if _world_env_cache == null or not is_instance_valid(_world_env_cache):
		var scene := get_tree().current_scene if get_tree() != null else null
		if scene == null:
			return
		var we := scene.find_child("WorldEnvironment", true, false) as WorldEnvironment
		if we == null or we.environment == null:
			return
		_world_env_cache = we.environment
	# 开夜视/热像时 main 会把世界环境临时切到白天，这里不再叠加夸张的曝光倍数，
	# 否则白天底图 × 高增益会把画面冲成一片白。
	# 曝光基准由 main 写进 Environment 的 meta（AgX 色调映射和 ACES 的基准不同，
	# 两边各写死一个数必然对不上），夜视/热像在白天的基准上多给一点补偿。
	var day_exposure := float(_world_env_cache.get_meta("day_exposure", 1.05))
	var night_exposure := float(_world_env_cache.get_meta("night_exposure", 1.15))
	var exposure := day_exposure
	if nvg_on:
		exposure = day_exposure * 1.04
	elif thermal_on:
		exposure = day_exposure * 1.02
	elif GameState.night_mode:
		exposure = night_exposure
	_world_env_cache.tonemap_exposure = exposure


func _apply_nvg_preset(mode: String) -> void:
	if _nvg_material == null:
		return
	var preset: Dictionary = NVG_PRESETS.get(mode, {})
	if preset.is_empty():
		return
	_nvg_applied_mode = mode
	# 开夜视时 main 已经把场景切到白天，增益保持预设值即可；再乘夜间倍数会过曝。
	var gain := float(preset["gain"])
	_nvg_material.set_shader_parameter("gain", gain)
	_nvg_material.set_shader_parameter("black_lift", 0.018)
	_nvg_material.set_shader_parameter("gamma_curve", 0.95)
	_nvg_material.set_shader_parameter("noise_amount", float(preset["noise"]))
	_nvg_material.set_shader_parameter("vignette", float(preset["vignette"]))
	_nvg_material.set_shader_parameter("scanline", 0.0)
	# 圆形视场参数：单管/双管、半径和圆心偏移都在换档时写一次就够。
	_nvg_material.set_shader_parameter("circle_count", float(preset["circles"]))
	_nvg_material.set_shader_parameter("circle_radius", float(preset["radius"]))
	_nvg_material.set_shader_parameter("circle_offset", float(preset["offset"]))


## 大范围像管靠更宽的视场换低增益。weapon_controller 每帧先把基础 FOV 写回相机，
## HUD 的 process_priority 更高，会在同一帧的结果上追加 12°；切走时不再追加，
## 武器控制器下一帧自然写回原值，不需要额外记录原 FOV。
func _apply_nvg_fov(device: String) -> void:
	var preset: Dictionary = NVG_PRESETS.get(device, {})
	var bonus: float = float(preset.get("fov", 0.0))
	if bonus <= 0.0:
		return
	if player == null or player.camera == null:
		return
	# 死亡后武器控制器停止写 FOV，这里也停止追加，避免偏移累积。
	if player.weapon == null or not player.is_alive():
		return
	player.camera.fov += bonus


## 热成像开关时同步世界环境的辉光。关掉后热源是硬边白块，不会被辉光糊成灰雾。
func _thermal_toggle_glow(on: bool) -> void:
	if on:
		if _thermal_env != null:
			return
		var scene := get_tree().current_scene if get_tree() != null else null
		if scene == null:
			return
		var we := scene.find_child("WorldEnvironment", true, false) as WorldEnvironment
		if we == null or we.environment == null:
			return
		_thermal_env = we.environment
		_thermal_glow_saved = _thermal_env.glow_enabled
		_thermal_env.glow_enabled = false
	elif _thermal_env != null:
		_thermal_env.glow_enabled = _thermal_glow_saved
		_thermal_env = null


## 扫描热源：只处理敌人和联机对手，绝不能扫本地玩家——
## 否则第一人称武器/手臂会被涂成品红色，屏幕上只剩一把发亮的枪。
## 开启瞬间扫一次，之后每 0.5 秒补扫，接住换枪/换瞄具重建出来的新武器网格。
## 热像棱镜开镜时把热源层从主相机摘掉/挂回。只动玩家主相机，
## 镜片相机与头戴热像（整屏滤镜需要热源可见）都不受影响。
func _apply_hot_mask(scope_thermal: bool, head_thermal: bool) -> void:
	if player == null or player.camera == null:
		return
	var cam: Camera3D = player.camera
	if scope_thermal or head_thermal:
		if not _hot_mask_applied:
			_hot_mask_default = cam.cull_mask
			_hot_mask_applied = true
		var mask := _hot_mask_default
		if scope_thermal:
			# 画中画：主视野只看敌人本体（正常材质），品红副本留给镜片相机。
			mask &= ~HOT_LAYER
		elif head_thermal:
			# 头戴整屏热像：主视野看品红副本供全屏提白，敌人本体要排除掉，
			# 否则正常材质会盖在副本上，热源变成一团杂色。
			mask &= ~ENEMY_LAYER
		cam.cull_mask = mask
	else:
		if _hot_mask_applied:
			cam.cull_mask = _hot_mask_default
			_hot_mask_applied = false
	_apply_scope_cam_mask(scope_thermal)


## 镜片相机反过来：排除敌人本体、只拍 HOT_LAYER 上的品红副本，镜片里才是白热。
## 相机在换枪时会重建，所以记录跟着实例走，而不是只记一次。
func _apply_scope_cam_mask(on: bool) -> void:
	if player == null or player.weapon == null:
		return
	var sc: Camera3D = player.weapon._scope_camera
	if sc == null or not is_instance_valid(sc):
		return
	if on:
		if _scope_cam_saved != sc:
			_scope_cam_default = sc.cull_mask
			_scope_cam_saved = sc
		sc.cull_mask = _scope_cam_default & ~ENEMY_LAYER
	elif _scope_cam_saved != null and is_instance_valid(_scope_cam_saved):
		_scope_cam_saved.cull_mask = _scope_cam_default
		_scope_cam_saved = null


func _thermal_scan_hot() -> void:
	var tree := get_tree()
	if tree == null or _thermal_hot_mat == null:
		return
	# seen 记录本轮真正扫到的原网格。没被扫到的条目（敌人死亡、被移出场景、
	# 换了模型）必须清掉，否则它们会一直占着 instance id，新的网格拿不到副本。
	var seen: Dictionary = {}
	for node in tree.get_nodes_in_group("enemies"):
		_thermal_scan_branch(node, seen)
	for node in tree.get_nodes_in_group("remote_players"):
		_thermal_scan_branch(node, seen)
	_thermal_prune(seen)


func _thermal_scan_branch(node: Node, seen: Dictionary) -> void:
	if node is MeshInstance3D:
		_thermal_scan_mesh(node, seen)
	for child in node.get_children():
		_thermal_scan_branch(child, seen)


## 热源不直接改原网格的材质：主视野会跟着变紫。给每个热源网格造一个品红副本，
## 副本只放 HOT_LAYER，本体挪到 ENEMY_LAYER —— 主相机拍本体（正常外观），
## 镜片相机排除本体、只拍副本（键色提白），两套画面互不干扰。
func _thermal_scan_mesh(mesh: MeshInstance3D, seen: Dictionary) -> void:
	# 倍镜镜片用自定义 ShaderMaterial 承载 SubViewport 画面，绝不能动它的层。
	if mesh.name == "ScopeView":
		return
	# 已经是品红副本的节点不能再被当成热源扫描一遍：否则会生出副本的副本，
	# 并把父副本挪回可见层，主视野里就冒出紫色小人。
	if mesh.material_override == _thermal_hot_mat or mesh.layers == HOT_LAYER:
		return
	var id := mesh.get_instance_id()
	seen[id] = true
	# 权威关联挂在网格自己身上（meta），不是只靠全局字典：
	# 网格被重建/换装时 meta 跟着网格一起消失，不会留下"有记录、没副本"的脏条目；
	# 副本被误释放时 meta 指向的节点会失效，这里当场重建。
	# 旧写法只判断 _thermal_restore.has(id)，副本一丢就永久短路，热成像里敌人凭空消失。
	# Godot 4 的 get_meta(name, null) 把 null 当成"没给默认值"，缺 key 时直接报错并返回 null，
	# 于是每个网格每轮都走重建分支 —— 必须先 has_meta 再取。
	var linked: Variant = null
	if mesh.has_meta("thermal_clone"):
		linked = mesh.get_meta("thermal_clone")
	if is_instance_valid(linked):
		return
	if mesh.has_meta("thermal_clone"):
		mesh.remove_meta("thermal_clone")
	_thermal_restore.erase(id)
	var parent := mesh.get_parent()
	if parent == null:
		return
	var dup := MeshInstance3D.new()
	dup.name = "ThermalHot"
	dup.mesh = mesh.mesh
	# 复制皮肤/骨骼引用，骨骼驱动的敌人部件才会跟着动画一起动。
	dup.skin = mesh.skin
	dup.skeleton = mesh.skeleton
	dup.transform = mesh.transform
	dup.material_override = _thermal_hot_mat
	dup.layers = HOT_LAYER
	dup.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(dup)
	mesh.set_meta("thermal_clone", dup)
	_thermal_restore[id] = {"mesh": mesh, "layers": mesh.layers, "clone": dup}
	mesh.layers = ENEMY_LAYER


## 每帧把副本对齐到本体：位置、朝向、可见性，并强制层值。
## 敌人走动、换姿势、部件显隐都会立刻反映到镜片画面里，不再停留在补扫那一刻。
func _thermal_sync_hot() -> void:
	if _thermal_restore.is_empty():
		return
	var dead: Array = []
	for id in _thermal_restore:
		var rec: Dictionary = _thermal_restore[id]
		var src: Variant = rec.get("mesh")
		var dup: Variant = rec.get("clone")
		if not is_instance_valid(src) or not is_instance_valid(dup):
			dead.append(id)
			continue
		var mesh := src as MeshInstance3D
		var clone := dup as MeshInstance3D
		clone.global_transform = mesh.global_transform
		clone.visible = mesh.is_visible_in_tree()
		if clone.layers != HOT_LAYER:
			clone.layers = HOT_LAYER
		# _thermal_clear_strays 会把品红材质摘掉（清布娃娃碎块），副本要重新挂回去，
		# 否则镜片里会出现一个"没白热"的敌人本体。
		if clone.material_override != _thermal_hot_mat:
			clone.material_override = _thermal_hot_mat
		if mesh.layers != ENEMY_LAYER:
			mesh.layers = ENEMY_LAYER
	for id in dead:
		_thermal_drop(id)


## 清掉一条热源记录：释放副本、还原本体原层。对已释放对象是安全的。
func _thermal_drop(id: int) -> void:
	var rec: Dictionary = _thermal_restore.get(id, {})
	if rec.is_empty():
		return
	_thermal_restore.erase(id)
	var dup: Variant = rec.get("clone")
	if is_instance_valid(dup):
		(dup as Node).queue_free()
	var src: Variant = rec.get("mesh")
	if is_instance_valid(src):
		var mesh := src as MeshInstance3D
		if mesh.has_meta("thermal_clone"):
			mesh.remove_meta("thermal_clone")
		mesh.layers = int(rec.get("layers", 1))


func _thermal_prune(seen: Dictionary) -> void:
	var dead: Array = []
	for id in _thermal_restore:
		if not seen.has(id):
			dead.append(id)
	for id in dead:
		_thermal_drop(id)


## 关闭热成像：删掉品红副本、还原每个网格原来的渲染层，已释放的节点直接跳过。
func _thermal_restore_all() -> void:
	# 先把记录整体摘走再逐条处理：旧写法在循环里用 "as MeshInstance3D" 强转
	# 已释放的网格会抛 "Trying to cast a freed object" 并中断整个函数，
	# 结果副本都 queue_free 了、记录却留在字典里，下次开镜就永久短路。
	# 现在字典先清空，中途无论如何都不会留下"有记录、没副本"的脏条目。
	var records: Dictionary = _thermal_restore.duplicate()
	_thermal_restore.clear()
	for id in records:
		var rec: Dictionary = records[id]
		var dup: Variant = rec.get("clone")
		if is_instance_valid(dup):
			(dup as Node).queue_free()
		var src: Variant = rec.get("mesh")
		if is_instance_valid(src):
			var mesh := src as MeshInstance3D
			if mesh.has_meta("thermal_clone"):
				mesh.remove_meta("thermal_clone")
			mesh.layers = int(rec.get("layers", 1))
	# 热源材质可能被布娃娃碎块复制走（碎块不在 enemies 组里，没进记录），
	# 不清理的话关闭热成像后地上会留下品红尸体。
	var tree := get_tree()
	var scene: Node = tree.current_scene if tree != null else null
	if scene != null:
		_thermal_clear_strays(scene)


func _thermal_clear_strays(node: Node) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).material_override == _thermal_hot_mat:
		(node as MeshInstance3D).material_override = null
	for child in node.get_children():
		_thermal_clear_strays(child)


## 小地图放在右上角资金/时段下面：不挤任务面板（左上）也不挡弹药区（右下）。
func _build_minimap(root: Control) -> void:
	_minimap = MinimapCanvas.new()
	_minimap.name = "Minimap"
	_minimap.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_minimap.offset_left = -232
	_minimap.offset_top = 96
	_minimap.offset_right = -32
	_minimap.offset_bottom = 296
	_minimap.visible = false
	root.add_child(_minimap)


## 小地图只拿一个 player 引用；关卡/小队/任务导演从 HUD 往上找带 level 的场景根，
## 这样 HUD 的 setup 签名不用改，main.gd 也不用改（中间隔着 UI 容器也能找到）。
func _update_minimap() -> void:
	if _minimap == null:
		return
	_minimap.player = player
	# 世界重建（main.gd::_rebuild_world）后旧的 level/squad 已被 queue_free，
	# 只在 null 时解析一次会让小地图整块失效（楼块也不画了），这里补 isValid 判断。
	if _minimap.level == null or not is_instance_valid(_minimap.level):
		var host: Node = get_parent()
		while host != null:
			var lv: Variant = host.get("level")
			if lv is LevelBuilder:
				_minimap.level = lv
				_minimap.squad = host.get_node_or_null("Squad")
				_minimap.mission = host.get_node_or_null("MissionDirector")
				_minimap.support = get_node_or_null("/root/Support")
				break
			host = host.get_parent()
	_minimap.visible = _minimap.level != null


## 把伤情/交火状态推给音频层：濒死心跳音量、音乐分层权重。
## 交火判定用压制值：被子弹擦过或被压制就切战斗层，清场后自动回探索层。
func _push_audio_state(delta: float, blood_ratio: float) -> void:
	_audio_tick += delta
	if _audio_tick < 0.25:
		return
	_audio_tick = 0.0
	var downed := player != null and bool(player.downed)
	Sfx.set_vitals(blood_ratio, downed)
	var music := get_tree().get_first_node_in_group("music_director")
	if music == null:
		return
	var in_combat := player != null and (float(player.suppression) > 0.0 or not player.is_alive())
	# 紧张度只算真正跟玩家交上火的敌人。整场存活敌人数在大多数地图上恒定 ≥5，
	# 拿它当输入会让战斗层从第一秒就锁死、探索层永远出不来（实测开局 8 个敌人）。
	var engaged := 0
	for enemy in get_tree().get_nodes_in_group("enemies"):
		if not is_instance_valid(enemy):
			continue
		if enemy.has_method("is_alive") and not bool(enemy.call("is_alive")):
			continue
		var state_raw: Variant = enemy.get("state")
		var alert_raw: Variant = enemy.get("alertness")
		# State.COMBAT == 2（scripts/ai/enemy.gd:7）；警戒度 0~100，60 以上算咬着玩家。
		var engaged_now: bool = (state_raw != null and int(state_raw) == 2) \
				or (alert_raw != null and float(alert_raw) > 60.0)
		if engaged_now:
			engaged += 1
	music.call("set_state", engaged, blood_ratio, in_combat)


## HUD 的血压只显示量过的读数：没量过就是「—」，袖带估算标「约」，过期标「旧」。
func _vitals_text() -> String:
	if player == null or not player.vitals_available():
		return "—"
	var reading: Dictionary = player.vitals_reading()
	var text := "%d/%d" % [int(reading.get("sys", 0)), int(reading.get("dia", 0))]
	if not bool(reading.get("exact", true)):
		text = "约 %s" % text
	if bool(reading.get("stale", false)):
		text = "%s（旧）" % text
	return text


func _process(delta: float) -> void:
	# 小地图在早期 return 之前刷新：玩家还没武器时就该能看地图。
	_update_minimap()
	# 设备层要在早期 return 之前更新：即使武器还没就绪，夜视/热成像也该立刻生效。
	_update_optics()
	_update_smoke_overlay()
	# 手持道具面板同理：没有武器时道具状态照样要显示。
	_update_gear_ui()
	# 计分板同样要早于武器检查：死亡竞赛/PVP 里手上没枪也得看 K/D。
	_refresh_scoreboard()
	_thermal_flash = maxf(0.0, _thermal_flash - delta)

	if _note_timer > 0.0:
		_note_timer -= delta
		if _note_timer <= 0.0 and _note_label:
			_note_label.visible = false

	_apply_post_fx()

	if player == null or player.weapon == null:
		return

	var w := player.weapon
	var blood_ratio := player.blood_ratio()
	var hardcore := GameState.hardcore_mode
	_health_bar.value = blood_ratio * 100.0
	if hardcore:
		_health_label.text = "血压 %s · 血 %d%%" % [
			_vitals_text(), int(round(blood_ratio * 100.0))]
	else:
		_health_label.text = "生命 %d%%" % int(round(blood_ratio * 100.0))
	_update_health_visual(blood_ratio)
	_push_audio_state(delta, blood_ratio)
	if _status_icons != null:
		_status_icons.visible = hardcore
	if _body_panel != null:
		_body_panel.visible = hardcore
	if hardcore:
		_update_status_icons(player)
		if _body_panel != null:
			_body_panel.update_parts(player)
	if _desat_material != null:
		_desat_material.set_shader_parameter("amount", pow(1.0 - blood_ratio, 1.35))
	# 弹药显示改成"当前弹夹余弹 / 备用弹夹数"；霰弹枪是管式装填，仍显示散装弹数。
	if w.def.shell_reload:
		_ammo_label.text = "%d / %d 发" % [w.ammo, w.reserve]
	else:
		_ammo_label.text = "%d / %d" % [w.ammo, w.spare_magazines()]
	# 数字键几就是第几把，后面跟上槽位名，玩家一眼知道现在是主武器还是手枪。
	_weapon_label.text = "%d · %s · %s" % [
		w.index + 1, WeaponDefs.slot_label(w.def.slot), w.def.display_name]
	var throw_slot: int = clampi(player.throw_slot, 0, Player.THROW_IDS.size() - 1)
	# 手持道具时这一行换成道具名（按 4 切进/切出），否则按模式显示手雷或支援标记弹。
	var gear: Variant = player.get("equipment")
	if gear != null and bool(gear.call("is_holding")):
		var gear_id := String(gear.get("current_id"))
		var gear_text := GearDefs.display_name(gear_id) if gear_id != "" else "道具"
		_throwable_label.text = gear_text
	elif player.throw_mode == Player.ThrowMode.SUPPORT_MARKER:
		var marker := String(player.support_marker)
		if marker == "":
			_throwable_label.text = "—"
		else:
			_throwable_label.text = "%s ×%d" % [
				GameState.support_name(marker), player.support_left_for(marker)]
	else:
		_throwable_label.text = "%s ×%d" % [
			String(Player.THROW_LABELS[throw_slot]),
			GameState.item_count(String(Player.THROW_IDS[throw_slot])),
		]
	_refresh_support_label()
	if _fire_mode_icon != null:
		_fire_mode_icon.visible = true
		_fire_mode_icon.set_mode(w.is_auto_mode())

	# 剩余敌人属于作弊信息：只有 F1 面板打开时才显示，正式游玩靠听枪声判断局势。
	# PVP 不看清剿进度，连作弊面板里也不显示敌人数。
	if _enemy_label:
		_enemy_label.visible = squad != null and GameState.cheat_mode \
			and Net.game_mode != "pvp"
		if _enemy_label.visible:
			_enemy_label.text = "敌人 %d / %d" % [
				squad.alive_count(), squad.total_count()]

	_update_reticle(w)

	if _scope_material:
		var vs := get_viewport().get_visible_rect().size
		if vs.y > 0.0:
			_scope_material.set_shader_parameter("aspect", vs.x / vs.y)

	if _banner_timer > 0.0:
		_banner_timer -= delta
		if _banner_timer <= 0.0 and _banner:
			_banner.visible = false

	_flash = maxf(0.0, _flash - delta * 2.2)


func _update_reticle(w: WeaponController) -> void:
	# 热成像也能开镜：除机瞄以外，任何镜片开镜后都换成不透明白盘（看不到镜片外面），
	# 机瞄照常靠模型自身对准。热成像里不再画任何准星/分划。
	# 装备热成像棱镜时白热由枪上镜片的 shader 直接输出，不再叠加全屏热像设备。
	if GameState.optic_device == "thermal" \
			and not Optics.is_thermal(w.current_optic()):
		var t_disk: bool = w.is_aiming() and not Optics.is_iron(w.current_optic())
		_hip_cross.visible = false
		_scope_root.visible = t_disk
		_scope_mask.visible = true
		_reticle.visible = false
		_set_scope_fill(t_disk)
		if t_disk and _scope_material != null:
			var t_radius: float = w.scope_screen_radius()
			if t_radius > 0.0:
				_scope_material.set_shader_parameter("radius", t_radius)
				_scope_material.set_shader_parameter("center", w.scope_screen_center())
			else:
				# 红点/全息/棱镜没有独立目镜，投影半径取不到，用屏幕中心的固定盘径。
				_scope_material.set_shader_parameter("radius", 0.30)
				_scope_material.set_shader_parameter("center", Vector2(0.5, 0.5))
		return

	var aiming := w.is_aiming()
	var optic := w.current_optic()
	# 用控制器和 3D 目镜共用的判断，避免遮罩和镜片各自按不同阈值出现。
	var is_scope: bool = w.is_scoped()

	# 玩家要求去掉屏幕中央准星：腰射不再画十字，只保留瞄具本身的分划。
	# 机械瞄具开镜后靠模型自身对准，同样不叠 HUD 准星 —— 否则会和实物照门打架。
	_hip_cross.visible = false
	# 放大画面在枪上的 3D 目镜镜片里，HUD 既不画取景框也不盖遮罩；
	# 圆形遮罩只留给热成像设备的全屏白热盘。
	_scope_root.visible = false
	_scope_mask.visible = false
	_set_scope_fill(false)

	var style := ""
	var center := Vector2.INF
	var lens_scale := 1.0
	# 镜片在屏幕上的直径（像素）：分划与刻度都要按它收放，所以提到分支外声明。
	var lens_px := 120.0
	if aiming and not Optics.is_iron(optic):
		# 组合瞄具的每一档准星不同（3 倍档无分划、叠装切红点/密位），取当前档。
		style = w.effective_reticle()
		# 分划亮度按瞄具分档：微型红点最弱、筒式中、全息最强。
		_reticle.modulate.a = w.effective_reticle_brightness()
		# 所有光学分划（含热成像棱镜）都画在镜片的真实投影位置上：枪身因后坐/摆动
		# 偏移时，分划跟着镜片一起动，不会出现"准星留在屏幕中心、镜片跑到一边"。
		if is_scope:
			center = w.scope_screen_center()
			# 分划按镜片在屏幕上的半径缩放：镜片只有几十像素时，28px 的十字会捅出镜口。
			var lens_uv: float = w.scope_lens_screen_radius()
			var screen_h: float = get_viewport().get_visible_rect().size.y
			# scope_lens_screen_radius() 返回的是半径（0.5 = 屏幕半高），
			# 这里要的是镜片直径：漏乘 2 会让所有分划与密位刻度小一半，密位间距也失真。
			lens_px = lens_uv * screen_h * 2.0
			lens_scale = clampf(lens_px / 120.0, 0.22, 1.30)
		else:
			# 1× 档没有画中画：准星画在当前档镜片的光轴投影上，枪身后坐/摆动时跟着镜片一起动。
			# 组合瞄具的投影已经在 optic_screen_center() 里加上了该档的 sight_dy / dz，
			# 所以翻盖全息、叠装红点都能直接用，不再需要写死屏幕中心。
			center = w.optic_screen_center()
	# 镜口半径要单独参与重绘判定：lens_scale 有 1.3 的上限，1.5 倍和 8 倍的
	# lens_scale 都是 1.3，只看 lens_scale 的话换倍镜后密位长度不会更新，会溢出镜片。
	var lens_limit: float = lens_px * 0.5 if aiming and is_scope else 0.0
	# 真实密位换算：1 mil = 0.001 rad。镜片的屏幕直径对应镜内竖直视场角，
	# 所以每 mil 的屏幕像素 = 镜片直径 / (视场角(度) * 1000 * PI/180)。
	# 再除以分划画布自己的缩放（zoom_scale），得到画布坐标下的 1 mil 长度。
	var mil_scale := 0.0
	if aiming and is_scope and lens_px > 4.0:
		var fov_deg: float = w.scope_view_fov()
		if fov_deg > 0.5:
			var fov_mil: float = fov_deg * 1000.0 * PI / 180.0
			mil_scale = (lens_px / fov_mil) / maxf(lens_scale, 0.001)
	if style != _reticle.style or center != _reticle.center \
			or not is_equal_approx(lens_scale, _reticle.zoom_scale) \
			or not is_equal_approx(lens_limit, _reticle.lens_limit) \
			or not is_equal_approx(mil_scale, _reticle.mil_scale):
		_reticle.style = style
		_reticle.center = center
		_reticle.zoom_scale = lens_scale
		_reticle.lens_limit = lens_limit
		_reticle.mil_scale = mil_scale
		_reticle.queue_redraw()
	_reticle.visible = style != ""


## 热成像开镜时把镜片填成不透明白盘（按真热像目镜：看不到镜片外面），
## 其余情况恢复成透明圆孔，露出放大画面。
func _set_scope_fill(on: bool) -> void:
	if _scope_material == null:
		return
	_scope_material.set_shader_parameter("fill", 1.0 if on else 0.0)


## 射击模式图标：单发画 1 个子弹，连发画 3 个。
## 每个子弹是一个长方形弹壳加一个三角形弹头，不依赖贴图。
## 血条三档变色：绿 → 黄 → 红。只在跨档时重建 StyleBox，避免每帧新建资源。
func _update_health_visual(ratio: float) -> void:
	ratio = clampf(ratio, 0.0, 1.0)
	var tier := 0
	if ratio < 0.3:
		tier = 2
	elif ratio < 0.6:
		tier = 1
	if tier == _health_tier:
		return
	_health_tier = tier
	var color := HEALTH_COLOR_OK
	if tier == 1:
		color = HEALTH_COLOR_WARN
	elif tier == 2:
		color = HEALTH_COLOR_BAD
	_health_bar.add_theme_stylebox_override("fill",
		TacticalUIScript.make_box(color, color, 0, 0, 0, 0))
	_health_label.add_theme_color_override("font_color",
		color if tier > 0 else Color(1, 1, 1, 1))


## 伤情图标：骨折 / 流血 / 疼痛 / 手脚伤 / 体力见底，各自一个自绘小图形。
func _update_status_icons(p: Player) -> void:
	if _status_icons == null:
		return
	var limb := maxf(p.limb_severity(p.limb_arm), p.limb_severity(p.limb_leg))
	_status_icons.set_status(
		p.fracture, p.bleeding, p.pain > 50.0, limb > 0.35, p.stamina < 30.0)


## 七部位人形图：纯 _draw 用椭圆拼一个正面人体（头圆、胸腹椭圆、四肢细椭圆），按部位耐久上色。
## 绿(>=66%) → 黄(33%~66%) → 红(>0) → 近黑(0，黑肢)。
class BodyPanel extends Control:
	const OK := Color(0.30, 0.78, 0.42, 1.0)
	const WARN := Color(0.93, 0.76, 0.20, 1.0)
	const BAD := Color(0.88, 0.24, 0.22, 1.0)
	const DEAD := Color(0.16, 0.16, 0.17, 0.95)
	const BLOOD_DROP := Color(0.88, 0.24, 0.22, 0.95)
	const ZONES := ["head", "thorax", "abdomen", "arm_l", "arm_r", "leg_l", "leg_r"]
	var ratios: Dictionary = {}
	var bleeding := false
	var _dirty := true
	## 生理微动分量（0~1）：来自 player.physio_state()，没有这个方法就一直为 0，人形静止。
	var _pulse: float = 0.0
	var _breath: float = 0.0

	func update_parts(p: Player) -> void:
		var changed := false
		for zone: String in ZONES:
			var r := p.part_ratio(zone)
			if absf(float(ratios.get(zone, -1.0)) - r) > 0.005:
				ratios[zone] = r
				changed = true
		if p.bleeding != bleeding:
			bleeding = p.bleeding
			changed = true
		# 生理微动：跟着本函数的调用频率（HUD 每帧调）走，不另开 _process 计时器。
		var physio: Vector2 = _read_physio(p)
		if not is_equal_approx(physio.x, _pulse):
			_pulse = physio.x
			changed = true
		if not is_equal_approx(physio.y, _breath):
			_breath = physio.y
			changed = true
		# 有脉搏或呼吸时每帧都要重绘，微动才看得出来；静止时仍只按耐久变化重绘。
		if _pulse > 0.0 or _breath > 0.0:
			changed = true
		if changed or _dirty:
			_dirty = false
			queue_redraw()

	## 读脉搏 / 呼吸强度（0~1）：player 有 physio_state() 才调，返回 Dictionary 里取 pulse、breath。
	## 没有这个方法、或者返回格式不对，就当 0，人形保持静止。
	func _read_physio(p: Player) -> Vector2:
		if not p.has_method("physio_state"):
			return Vector2.ZERO
		var st: Variant = p.call("physio_state")
		if not (st is Dictionary):
			return Vector2.ZERO
		var d: Dictionary = st as Dictionary
		return Vector2(
			clampf(float(d.get("pulse", 0.0)), 0.0, 1.0),
			clampf(float(d.get("breath", 0.0)), 0.0, 1.0))

	func _color_for(r: float) -> Color:
		if r <= 0.0:
			return DEAD
		if r < 0.33:
			return BAD
		if r < 0.66:
			return WARN
		return OK

	func _draw() -> void:
		# 底盘：半透明黑，和血条卡片同风格。
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.45), true)
		# 微动：心跳给躯干 <=1.5% 缩放，呼吸给躯干 <=0.5px 上下位移。
		# 相位直接取系统时间，不攒计时器；pulse/breath 为 0 时下面几项都是不动值。
		var t: float = Time.get_ticks_msec() / 1000.0
		var beat: float = 0.5 + 0.5 * sin(t * TAU * (0.9 + 0.9 * _pulse))
		var breathe: float = sin(t * TAU * 0.25)
		var torso_scale: float = 1.0 + 0.015 * _pulse * beat
		var torso_shift: float = 0.5 * _breath * breathe
		var cx: float = size.x * 0.5
		var torso := Vector2(cx, 44.5 + torso_shift)
		# 腿：大腿、小腿各一根细椭圆，膝弯断开；只改外观，耐久仍按整条腿算。
		# 大腿根部压进腹下、小腿顶端压进大腿末端，接缝才不会被两个尖头掐出一道缝。
		var leg_l_color: Color = _color_for(float(ratios.get("leg_l", 1.0)))
		var leg_r_color: Color = _color_for(float(ratios.get("leg_r", 1.0)))
		_draw_ellipse(Vector2(cx - 9.0, 95.0), Vector2(6.2, 17.0), leg_l_color)
		_draw_ellipse(Vector2(cx - 10.0, 124.0), Vector2(5.2, 16.0), leg_l_color)
		_draw_ellipse(Vector2(cx + 9.0, 95.0), Vector2(6.2, 17.0), leg_r_color)
		_draw_ellipse(Vector2(cx + 10.0, 124.0), Vector2(5.2, 16.0), leg_r_color)
		# 腹：比胸小一圈的椭圆。
		_draw_ellipse(torso + Vector2(0.0, 24.0), Vector2(12.0, 11.5) * torso_scale, _color_for(float(ratios.get("abdomen", 1.0))))
		# 胸：躯干主体，微动只作用在胸和腹上。
		_draw_ellipse(torso, Vector2(17.0, 19.5) * torso_scale, _color_for(float(ratios.get("thorax", 1.0))))
		# 双臂：上臂、前臂各一根细椭圆；同一侧两条手臂共用该侧耐久色。
		var arm_l_color: Color = _color_for(float(ratios.get("arm_l", 1.0)))
		var arm_r_color: Color = _color_for(float(ratios.get("arm_r", 1.0)))
		_draw_ellipse(Vector2(cx - 23.0, 46.0), Vector2(4.6, 14.0), arm_l_color)
		_draw_ellipse(Vector2(cx - 23.5, 70.0), Vector2(3.8, 13.5), arm_l_color)
		_draw_ellipse(Vector2(cx + 23.0, 46.0), Vector2(4.6, 14.0), arm_r_color)
		_draw_ellipse(Vector2(cx + 23.5, 70.0), Vector2(3.8, 13.5), arm_r_color)
		# 头：正圆，压在胸上沿。
		_draw_ellipse(Vector2(cx, 16.5), Vector2(8.6, 8.6), _color_for(float(ratios.get("head", 1.0))))
		# 在流血：胸口叠三道 45° 斜纹（出血部位），右上角再留一滴红点做提示。
		if bleeding:
			_draw_blood_stripes(torso, Vector2(17.0, 19.5) * torso_scale)
			draw_circle(Vector2(size.x - 9.0, 9.0), 4.0, BLOOD_DROP)

	## 椭圆：Godot 没有 draw_ellipse，用 28 边形近似；radii 两个分量相等时就是正圆。
	## 纯色填充 + 1px 描边，描边按填充亮度自动压暗 / 提亮，黑肢也看得见轮廓。
	func _draw_ellipse(c: Vector2, radii: Vector2, fill: Color) -> void:
		var seg: int = 28
		var pts := PackedVector2Array()
		for i: int in seg:
			var a: float = TAU * float(i) / float(seg)
			pts.append(c + Vector2(cos(a) * radii.x, sin(a) * radii.y))
		draw_colored_polygon(pts, fill)
		var edge: Color = fill.darkened(0.45) if fill.v > 0.30 else fill.lightened(0.20)
		var line := PackedVector2Array(pts)
		line.append(pts[0])
		draw_polyline(line, edge, 1.0, true)

	## 出血斜纹：沿 45° 方向采样，只保留落在椭圆内的点，等于用椭圆把线裁掉。
	func _draw_blood_stripes(c: Vector2, radii: Vector2) -> void:
		var dir := Vector2(0.7071, 0.7071)
		# 比 BLOOD_DROP 压暗一档：胸腹已经变红时，红条纹仍能看出是叠上去的。
		var stripe: Color = BLOOD_DROP.darkened(0.28)
		# 采样长度取 rx+ry，保证斜线两端都能顶到椭圆边界，不会在边界前被截断。
		var span: float = radii.x + radii.y
		for k: int in 3:
			var x_off: float = (float(k) - 1.0) * radii.x * 0.5
			var pts := PackedVector2Array()
			for i: int in 33:
				var t: float = (float(i) / 32.0 * 2.0 - 1.0) * span
				var p: Vector2 = c + Vector2(x_off, 0.0) + dir * t
				var dx: float = (p.x - c.x) / radii.x
				var dy: float = (p.y - c.y) / radii.y
				if dx * dx + dy * dy <= 1.0:
					pts.append(p)
			if pts.size() >= 2:
				draw_polyline(pts, stripe, 1.6, true)


## 血条上方的伤情图标行：纯 _draw 画，不依赖字体与贴图，没有状态就不占位。
class StatusIconRow extends Control:
	const ICON := 20.0
	const GAP := 6.0
	const BONE := Color(0.92, 0.92, 0.92, 0.95)
	const BLOOD := Color(0.88, 0.24, 0.22, 0.95)
	const PAIN := Color(0.93, 0.76, 0.20, 0.95)
	const BAND := Color(0.90, 0.90, 0.90, 0.95)
	const STAMINA := Color(0.62, 0.62, 0.62, 0.95)
	const SHADOW := Color(0, 0, 0, 0.6)

	var fracture := false
	var bleeding := false
	var pain := false
	var limb_hurt := false
	var tired := false

	func set_status(f: bool, b: bool, p: bool, l: bool, t: bool) -> void:
		if f == fracture and b == bleeding and p == pain \
				and l == limb_hurt and t == tired:
			return
		fracture = f
		bleeding = b
		pain = p
		limb_hurt = l
		tired = t
		queue_redraw()

	func _draw() -> void:
		var x := 0.0
		var y := (size.y - ICON) * 0.5
		if fracture:
			_draw_fracture(Vector2(x, y))
			x += ICON + GAP
		if bleeding:
			_draw_bleeding(Vector2(x, y))
			x += ICON + GAP
		if pain:
			_draw_pain(Vector2(x, y))
			x += ICON + GAP
		if limb_hurt:
			_draw_band(Vector2(x, y))
			x += ICON + GAP
		if tired:
			_draw_tired(Vector2(x, y))

	## 断骨：两截骨头水平错开，断口一眼能看出是断的。
	func _draw_fracture(o: Vector2) -> void:
		for pass_index in 2:
			var off := Vector2(1.0, 1.0) if pass_index == 0 else Vector2.ZERO
			var ink := SHADOW if pass_index == 0 else BONE
			draw_line(o + Vector2(2.0, 7.0) + off, o + Vector2(9.0, 7.0) + off, ink, 3.6)
			draw_circle(o + Vector2(2.0, 7.0) + off, 2.4, ink)
			draw_circle(o + Vector2(9.0, 7.0) + off, 2.4, ink)
			draw_line(o + Vector2(11.0, 14.0) + off, o + Vector2(18.0, 14.0) + off, ink, 3.6)
			draw_circle(o + Vector2(11.0, 14.0) + off, 2.4, ink)
			draw_circle(o + Vector2(18.0, 14.0) + off, 2.4, ink)

	## 流血：血滴，圆头加尖顶。
	func _draw_bleeding(o: Vector2) -> void:
		for pass_index in 2:
			var off := Vector2(1.0, 1.0) if pass_index == 0 else Vector2.ZERO
			var ink := SHADOW if pass_index == 0 else BLOOD
			var c := o + Vector2(10.0, 12.0) + off
			draw_circle(c, 5.0, ink)
			draw_colored_polygon(PackedVector2Array([
				c + Vector2(-4.4, -2.6), c + Vector2(0.0, -11.0),
				c + Vector2(4.4, -2.6)]), ink)

	## 疼痛：闪电。
	func _draw_pain(o: Vector2) -> void:
		for pass_index in 2:
			var off := Vector2(1.0, 1.0) if pass_index == 0 else Vector2.ZERO
			var ink := SHADOW if pass_index == 0 else PAIN
			draw_colored_polygon(PackedVector2Array([
				o + Vector2(12.0, 0.0) + off, o + Vector2(4.0, 10.5) + off,
				o + Vector2(9.0, 10.5) + off, o + Vector2(6.0, 20.0) + off,
				o + Vector2(16.0, 8.5) + off, o + Vector2(10.5, 8.5) + off]), ink)

	## 手脚伤：绷带十字。
	func _draw_band(o: Vector2) -> void:
		for pass_index in 2:
			var off := Vector2(1.0, 1.0) if pass_index == 0 else Vector2.ZERO
			var ink := SHADOW if pass_index == 0 else BAND
			draw_line(o + Vector2(10.0, 3.0) + off, o + Vector2(10.0, 17.0) + off, ink, 5.0)
			draw_line(o + Vector2(3.0, 10.0) + off, o + Vector2(17.0, 10.0) + off, ink, 5.0)

	## 体力见底：三条递减的横杠，最短的一条带斜杠。
	func _draw_tired(o: Vector2) -> void:
		for pass_index in 2:
			var off := Vector2(1.0, 1.0) if pass_index == 0 else Vector2.ZERO
			var ink := SHADOW if pass_index == 0 else STAMINA
			for i in 3:
				var w := 18.0 - float(i) * 4.0
				draw_line(o + Vector2(1.0, 4.0 + float(i) * 6.0) + off,
					o + Vector2(1.0 + w, 4.0 + float(i) * 6.0) + off, ink, 3.0)
			draw_line(o + Vector2(2.0, 17.0) + off, o + Vector2(18.0, 3.0) + off, ink, 2.0)


class FireModeIcon extends Control:
	var auto_mode := false

	func set_mode(value: bool) -> void:
		if value == auto_mode:
			return
		auto_mode = value
		queue_redraw()

	func _draw() -> void:
		var count := 3 if auto_mode else 1
		var bullet_w := 18.0
		var gap := 7.0
		var total := float(count) * bullet_w + float(count - 1) * gap
		var start_x := size.x - total
		var y := (size.y - 8.0) * 0.5
		var color := Color(0.95, 0.87, 0.62, 0.95)
		for i in count:
			var x := start_x + float(i) * (bullet_w + gap)
			# 弹头朝左，长方形弹壳在右；先画一层深色描边，亮背景下也能看清。
			for pass_index in 2:
				var offset := 1.0 if pass_index == 0 else 0.0
				var ink := Color(0, 0, 0, 0.55) if pass_index == 0 else color
				draw_colored_polygon(PackedVector2Array([
					Vector2(x + offset, y + 4.0 + offset),
					Vector2(x + 7.0 + offset, y + offset),
					Vector2(x + 7.0 + offset, y + 8.0 + offset),
				]), ink)
				draw_rect(Rect2(x + 7.0 + offset, y + 0.5 + offset,
					bullet_w - 7.0, 7.0), ink)


## 小地图：俯视示意，画楼块、任务目标、撤离区、玩家朝向，以及侦察机的侦察范围圈。
## 敌人在图上完全不标（按用户要求）：不给自己位置之外的任何敌方情报。
## 侦察亮标：橙色实心菱形 + 深色描边，贴在被标目标头顶稍上方。
class ReconCanvas extends Control:
	const FILL := Color(1.0, 0.55, 0.12, 0.95)
	const EDGE := Color(0.16, 0.07, 0.02, 0.9)
	## 菱形半个宽 / 半个高（像素）。始终这个尺寸，不随距离缩放，远处也能一眼找到。
	const HALF_W := 6.5
	const HALF_H := 9.0

	var hud: Node

	func _ready() -> void:
		# 亮标要每帧跟着目标脑袋走，不能按小地图那种 0.12 秒刷一次。
		process_priority = 90

	func _process(_delta: float) -> void:
		queue_redraw()

	func _draw() -> void:
		if hud == null or not is_instance_valid(hud):
			return
		var p = hud.get("player")
		if p == null or not is_instance_valid(p):
			return
		var cam: Camera3D = p.get("camera")
		if cam == null or not cam.is_inside_tree():
			return
		for group_name in ["enemies", "remote_players"]:
			for raw in get_tree().get_nodes_in_group(String(group_name)):
				var e := raw as Node3D
				if e == null or not is_instance_valid(e):
					continue
				if e.get("recon_revealed") != true:
					continue
				var sp := cam.unproject_position(_mark_pos(e))
				if cam.is_position_behind(_mark_pos(e)):
					continue
				_draw_diamond(sp)

	## 头部节点存在就贴着头顶，否则按身高估一个 1.85 米。
	func _mark_pos(e: Node3D) -> Vector3:
		var head = e.get("head")
		# 先判存活：死者头部节点释放后，直接做 `is` 会每帧抛脚本错误。
		if is_instance_valid(head) and head is Node3D:
			return (head as Node3D).global_position + Vector3(0.0, 0.28, 0.0)
		return e.global_position + Vector3(0.0, 1.95, 0.0)

	func _draw_diamond(sp: Vector2) -> void:
		var pts := PackedVector2Array([
			sp + Vector2(0.0, -HALF_H), sp + Vector2(HALF_W, 0.0),
			sp + Vector2(0.0, HALF_H), sp + Vector2(-HALF_W, 0.0),
		])
		draw_colored_polygon(pts, FILL)
		var outline := pts
		outline.append(pts[0])
		draw_polyline(outline, EDGE, 1.6, true)


class MinimapCanvas extends Control:
	## 两次重绘的最小间隔（秒）。小地图不需要跟帧刷。
	const REDRAW_INTERVAL := 0.12

	var player: Player
	var level: LevelBuilder
	var squad: Squad
	var mission: Node
	## 支援导演（/root/Support）：侦察机开窗时读它的侦察中心与半径，画那个范围圈。
	var support: Node

	var _redraw_timer := 0.0


	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE


	func _process(delta: float) -> void:
		_redraw_timer += delta
		if _redraw_timer >= REDRAW_INTERVAL:
			_redraw_timer = 0.0
			queue_redraw()


	func _bounds() -> Rect2:
		if level != null and is_instance_valid(level):
			var raw: Variant = level.get("play_bounds")
			if raw is Rect2 and (raw as Rect2).size.x > 8.0 and (raw as Rect2).size.y > 8.0:
				return raw
		return Rect2(-64.0, -90.0, 128.0, 180.0)


	func _draw() -> void:
		var size_px := size
		if size_px.x < 8.0 or size_px.y < 8.0:
			return
		var bounds := _bounds()
		var span := maxf(bounds.size.x, bounds.size.y)
		var s := size_px.x / span
		var center := size_px * 0.5
		var origin := bounds.get_center()

		draw_rect(Rect2(Vector2.ZERO, size_px), Color(0.03, 0.04, 0.04, 0.55))
		draw_rect(Rect2(Vector2.ZERO, size_px), Color(0.6, 0.66, 0.6, 0.5), false, 1.0)

		# 楼块：buildings 的 center 是 XZ 平面坐标，size 是旋转前的足迹。
		if level != null and is_instance_valid(level):
			for raw in level.buildings:
				if not (raw is Dictionary):
					continue
				var b: Dictionary = raw
				var bc: Vector3 = b.get("center", Vector3.ZERO)
				var bs: Vector2 = b.get("size", Vector2.ZERO)
				if bs.x <= 0.0 or bs.y <= 0.0:
					continue
				var mp := center + Vector2(bc.x - origin.x, bc.z - origin.y) * s
				# 世界绕 Y 旋转 θ，俯视图里屏幕 y 轴向下，所以取 -θ 才和实际朝向一致。
				draw_set_transform(mp, -float(b.get("rot", 0.0)), Vector2.ONE)
				draw_rect(Rect2(-bs * s * 0.5, bs * s), Color(0.33, 0.37, 0.35, 0.85))
				draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)

		if mission != null and is_instance_valid(mission):
			var objs: Variant = mission.get("objectives")
			if objs is Array:
				for raw in (objs as Array):
					if not (raw is Dictionary):
						continue
					var obj: Dictionary = raw
					var op: Vector3 = obj.get("pos", Vector3.ZERO)
					var done := String(obj.get("status", "pending")) == "completed"
					var col := Color(0.42, 0.92, 0.52) if done else Color(1.0, 0.8, 0.3)
					draw_circle(center + Vector2(op.x - origin.x, op.z - origin.y) * s, 3.0, col)
			# MissionDirector.State.EXTRACTION == 2
			if int(mission.get("state")) == 2:
				var ep: Vector3 = mission.get("_extraction_pos")
				draw_circle(center + Vector2(ep.x - origin.x, ep.z - origin.y) * s, 5.0,
					Color(0.35, 0.9, 1.0, 0.85))

		# 按用户要求不再在图上标任何敌人（连"看见你/正在交火"的也不标）：
		# 小地图只负责地形、任务目标与自己的位置与朝向。
		# 唯一例外是侦察机扫到的目标：不标出来，侦察就白飞了。
		_draw_recon_marks_on_map(center, origin, s)
		if support != null and is_instance_valid(support):
			_draw_recon_zone(center, origin, s)

		if player != null and is_instance_valid(player):
			var pp := center + Vector2(player.global_position.x - origin.x,
				player.global_position.z - origin.y) * s
			# 朝向：玩家 forward 是 -Z，俯视图里 -Z 对应屏幕上方，所以 yaw 取负。
			draw_set_transform(pp, -player.rotation.y, Vector2.ONE)
			draw_colored_polygon(PackedVector2Array([
				Vector2(0.0, -6.0), Vector2(4.2, 5.0), Vector2(0.0, 2.6), Vector2(-4.2, 5.0),
			]), Color(0.95, 0.97, 0.92))
			draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


	## 侦察机扫到的敌人：小地图上打橙色小菱形（普通敌人仍然一枚都不画）。
	func _draw_recon_marks_on_map(center: Vector2, origin: Vector2, s: float) -> void:
		for raw in get_tree().get_nodes_in_group("enemies"):
			var e := raw as Node3D
			if e == null or e.get("recon_revealed") != true:
				continue
			var mp := center + Vector2(e.global_position.x - origin.x,
				e.global_position.z - origin.y) * s
			var pts := PackedVector2Array([
				mp + Vector2(0.0, -4.0), mp + Vector2(3.0, 0.0),
				mp + Vector2(0.0, 4.0), mp + Vector2(-3.0, 0.0),
			])
			draw_colored_polygon(pts, Color(1.0, 0.58, 0.14, 0.95))
			var outline := pts
			outline.append(pts[0])
			draw_polyline(outline, Color(0.14, 0.06, 0.02, 0.9), 1.2, true)


	## 侦察机的实时侦察范围：淡蓝填充 + 金边。
	## 只有窗口真的开着才画（drone_recon_active），无人机撤走后圈跟着消失。
	func _draw_recon_zone(center: Vector2, origin: Vector2, s: float) -> void:
		if not bool(support.get("drone_recon_active")):
			return
		var world_r := float(support.call("drone_recon_radius"))
		if world_r <= 0.5:
			return
		var raw: Variant = support.get("drone_recon_center")
		if not (raw is Vector3):
			return
		var c: Vector3 = raw
		var mp := center + Vector2(c.x - origin.x, c.z - origin.y) * s
		var rp := maxf(3.0, world_r * s)
		# 填充要能一眼看出是「淡蓝」：底色本来就深，alpha 太低会糊成一层灰蓝。
		draw_circle(mp, rp, Color(0.40, 0.72, 1.00, 0.30))
		draw_arc(mp, rp, 0.0, TAU, 56, Color(0.98, 0.78, 0.30, 0.90), 2.0, true)


## 侦察亮标层：被无人侦察机扫到的敌人头顶挂一个橙色菱形。
## 用屏幕空间而不是 3D 节点，是因为要求「隔墙可见」——3D 节点会被墙体挡住，
## 屏幕空间只要投影到相机里就能画出来；敌人自己身上只有 recon_revealed 布尔。
func _build_recon_marks(root: Control) -> void:
	_recon = ReconCanvas.new()
	_recon.hud = self
	_recon.set_anchors_preset(Control.PRESET_FULL_RECT)
	_recon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_recon)


## 分划画布。用 _draw 画，形状随窗口尺寸自适应，不需要摆一堆 ColorRect。
class ReticleCanvas extends Control:
	const RED := Color(1.0, 0.12, 0.08, 0.95)
	const INK := Color(0.04, 0.04, 0.04, 0.92)

	var style := ""
	## 镜片投影位置（0-1 归一化）。Vector2.INF 表示退回屏幕中心。
	var center := Vector2.INF
	## 镜片在屏幕上的大小比例：分划必须缩放到镜口里，否则会画出镜片边框外。
	var zoom_scale := 1.0
	## 镜片在屏幕上的半径（像素）。用来把 mil_cross 这类长刻度裁进镜口，
	## 否则高倍镜的十字会横穿整个屏幕，看起来分划是画在屏幕上而不是镜片里。
	var lens_limit := 0.0
	## 绘制坐标下 1 mil（0.001 rad）的长度。由镜内视场角和镜片投影直径换算，
	## 刻度才是真实角度单位，而不是画在屏幕上的装饰像素。
	var mil_scale := 0.0

	func _draw() -> void:
		var screen_pos: Vector2 = size * 0.5
		if center.is_finite():
			screen_pos = Vector2(center.x * size.x, center.y * size.y)
		# 以镜片投影点为原点、按镜片大小缩放：下面所有图形的坐标都相对镜心。
		draw_set_transform(screen_pos, 0.0, Vector2(zoom_scale, zoom_scale))
		var c := Vector2.ZERO
		match style:
			"dot":
				# 红点半径 3.2px（用户 m03198：稍微变大点），原来 2.6px 在亮天空下偏细。
				draw_circle(c, 3.2, RED)
			"holo_box":
				# 方形全息分划（用户 m03035 定稿）：不要外框、不要中心点，
				# 只有"大十字 + 套在交点上的小圈"。
				# 外框（括号弧 + 封口线）原本画在镜片投影里，会和镜体自己的方形窗框
				# 叠成两层框，看着脏；去掉后分划只剩十字与圈，远处目标不被遮挡。
				draw_line(c - Vector2(14.0, 0.0), c + Vector2(14.0, 0.0), RED, 2.0, true)
				draw_line(c - Vector2(0.0, 14.0), c + Vector2(0.0, 14.0), RED, 2.0, true)
				# 圈半径 6px：3.5px 时被 2px 宽的十字完全盖住、等于没画（实测截图看不出来），
				# 6px 才能露出四段弧又不挡住远处目标；线宽比十字细，视觉重心仍在线条交点。
				draw_arc(c, 6.0, 0.0, TAU, 24, RED, 1.4, true)
			"cross":
				# 4 倍镜分划（用户 m03943）：整条十字拉到接近镜口，中心一段细、越往外越粗。
				# reach 按镜片投影半径裁（0.90 倍留一圈余量），任何分辨率/倍率下都不会
				# 顶出镜片边框；中心细才不糊住远处目标，外段粗才能在亮天空下看得见。
				# 0.78 是实测值：lens_limit 取的是镜片投影的外接半尺寸，比可见圆半径
				# 大 15% 左右（4 倍镜 161px vs 实际 135px），用 0.90 会捅出圆边。
				var reach := 34.0
				if lens_limit > 0.0 and zoom_scale > 0.001:
					reach = clampf(lens_limit * 0.78 / zoom_scale, 34.0, 400.0)
				var thin := reach * 0.42
				# 中心不画红点（用户 m04116）：4 倍镜只要十字，交点就是瞄点。
				for d: Vector2 in [Vector2(1.0, 0.0), Vector2(-1.0, 0.0),
						Vector2(0.0, 1.0), Vector2(0.0, -1.0)]:
					draw_line(c + d * thin, c + d * reach, INK, 3.0, true)
					draw_line(c, c + d * thin, INK, 1.0, true)
			"red_cross":
				# 1.5 倍棱镜用的小红十字：臂长 16px、3px 线宽，不画中心点（十字交点即准心）。
				# 比高倍镜的 28px 黑十字短，但足够在逆光和暗处一眼抓到手，也不遮远处目标。
				draw_line(c - Vector2(16.0, 0.0), c + Vector2(16.0, 0.0), RED, 3.0, true)
				draw_line(c - Vector2(0.0, 16.0), c + Vector2(0.0, 16.0), RED, 3.0, true)
			"chevron_dots":
				# 2 倍棱镜：红 V 瞄点 + 下面三条横杠，按真实密位排（每 10 mil 一道），
				# 纯红无黑描边（用户要求去掉黑线），靠亮度分档保证亮天空下仍然可见。
				draw_line(c, c + Vector2(-11.0, 13.0), RED, 3.0, true)
				draw_line(c, c + Vector2(11.0, 13.0), RED, 3.0, true)
				var step_px: float = 10.0 * mil_scale if mil_scale > 0.0 else 14.0
				var f: Font = ThemeDB.fallback_font
				for k in 3:
					var y: float = c.y + 22.0 + step_px * float(k)
					draw_line(Vector2(c.x - 5.5, y), Vector2(c.x + 5.5, y), RED, 2.0, true)
					# 右侧小小的红色序号（1/2/3），不描边，跟着分划亮度一起走。
					draw_string(f, Vector2(c.x + 8.5, y + 3.0), str(k + 1),
						HORIZONTAL_ALIGNMENT_LEFT, -1, 9, RED)
			"hot_cross":
				# 热成像棱镜：白热画面从纯黑到过曝都有，单色分划总有一段看不见，
				# 所以用「黑底 + 白线」双层描边；四段线在中心留出 8px 缺口形成空十，
				# 缺口本身当瞄点 —— 不画中心点，远处只剩一点的热目标也不会被盖住。
				var arm := 22.0
				var gap := 8.0
				var segs: Array = [
					[Vector2(-arm, 0.0), Vector2(-gap, 0.0)],
					[Vector2(gap, 0.0), Vector2(arm, 0.0)],
					[Vector2(0.0, -arm), Vector2(0.0, -gap)],
					[Vector2(0.0, gap), Vector2(0.0, arm)],
				]
				for s: Array in segs:
					draw_line(c + (s[0] as Vector2), c + (s[1] as Vector2), INK, 4.0, true)
				for s: Array in segs:
					draw_line(c + (s[0] as Vector2), c + (s[1] as Vector2),
						Color(0.92, 0.94, 0.90, 0.95), 1.6, true)
			"thermal_cross":
				# 热成像只有机瞄：四段短白线留出中心缺口，不画红点。
				var col := Color(0.88, 0.9, 0.86, 0.88)
				draw_line(c - Vector2(20.0, 0.0), c - Vector2(6.0, 0.0), col, 1.5, true)
				draw_line(c + Vector2(6.0, 0.0), c + Vector2(20.0, 0.0), col, 1.5, true)
				draw_line(c - Vector2(0.0, 20.0), c - Vector2(0.0, 6.0), col, 1.5, true)
				draw_line(c + Vector2(0.0, 6.0), c + Vector2(0.0, 20.0), col, 1.5, true)
			"mil_cross":
				# 真实密位分划（8 倍镜）。mil_scale = 1 mil 在本画布坐标下的长度，
				# 由 HUD 按「镜片屏幕直径 ↔ 镜内竖直视场角」换算后传进来：
				#   1 mil = 0.001 rad，半视场角(mil) = fov/2(度) * 1000 * PI/180。
				# 刻度按 mil 递增，不再用固定 40px 的装饰格子 —— 同一格里量到的角度
				# 在任何分辨率、任何倍率下都一样，可以照着刻度做提前量。
				var span := 300.0
				if lens_limit > 0.0 and zoom_scale > 0.001:
					span = minf(span, lens_limit * 0.88 / zoom_scale)
				var mil := mil_scale
				if mil <= 0.01:
					# 还没算出来（比如刚开镜第一帧）时按 8 倍镜的典型值退一个，
					# 保证分划不会消失或碎成一堆线。
					mil = 7.5
				# 1 mil 间距小于 7px 时太密（4 倍镜约 3.7px），改成每 2 mil 一格。
				var step: float = 1.0 if mil >= 7.0 else 2.0
				var span_mil: float = span / mil
				# 分划线先收集再统一画两遍：浅色底衬 + 黑色刻线。
				# 真实高倍镜刻线是黑的，但镜内画面可能是暗巷/逆光，纯黑线会整片消失，
				# 所以黑线下面垫一层半透明白，亮背景看得清黑线、暗背景靠白边兜底。
				var segs: Array = []
				# 中心细十字：臂长 2.5 mil，中心留 0.4 mil 缺口当瞄点。
				var arm: float = minf(span_mil, 2.5) * mil
				var gap: float = minf(0.4 * mil, span * 0.5)
				segs.append([c + Vector2(-arm, 0.0), c + Vector2(-gap, 0.0)])
				segs.append([c + Vector2(gap, 0.0), c + Vector2(arm, 0.0)])
				segs.append([c + Vector2(0.0, -arm), c + Vector2(0.0, -gap)])
				segs.append([c + Vector2(0.0, gap), c + Vector2(0.0, arm)])
				# 刻度从中心十字之外开始（3 mil），否则 1/2 mil 的横杠会和十字臂叠成一段粗线。
				var first: float = maxf(step, ceilf(3.0 / step) * step)
				# 竖直轴：每 mil 一根横杠，5 mil 整数倍加长并在右侧标数字 ——
				# 竖直方向读数用来算落点/弹道下坠与对移动目标的提前量。
				var marks: Array = []
				var hmarks: Array = []
				var k: float = first
				while k <= span_mil:
					var off: float = k * mil
					var major: bool = int(round(k)) % 5 == 0
					var half: float = 7.0 if major else 3.0
					# 竖直轴：横杠，用来读高低（弹道下坠 / 目标高度）。
					segs.append([c + Vector2(-half, off), c + Vector2(half, off)])
					segs.append([c + Vector2(-half, -off), c + Vector2(half, -off)])
					# 水平轴：逐 mil 竖杠，和竖直轴同一间距，风偏才能照着刻度读。
					# 旧版只画 5 mil 的长杠、其余是点，左右各只有两根杠，量不了提前量。
					segs.append([c + Vector2(off, -half), c + Vector2(off, half)])
					segs.append([c + Vector2(-off, -half), c + Vector2(-off, half)])
					if major:
						marks.append([off, int(round(k))])
						hmarks.append([off, int(round(k))])
					k += step
				var halo := Color(0.86, 0.88, 0.83, 0.42)
				for s: Array in segs:
					draw_line(s[0] as Vector2, s[1] as Vector2, halo, 3.0, true)
				for s: Array in segs:
					draw_line(s[0] as Vector2, s[1] as Vector2, INK, 1.4, true)
				# 5 mil 整数倍标数字：白字 + 右下 1px 黑影，亮天空与暗墙前都能读。
				var font: Font = ThemeDB.fallback_font
				for m: Array in marks:
					var off: float = float(m[0])
					var label := str(m[1])
					for sign_y: float in [-1.0, 1.0]:
						var at: Vector2 = c + Vector2(9.5, off * sign_y + 4.0)
						draw_string(font, at + Vector2(1.0, 1.0), label,
							HORIZONTAL_ALIGNMENT_LEFT, -1, 10, INK)
						draw_string(font, at, label,
							HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.94, 0.95, 0.90, 0.95))
				# 水平轴数字放在横线下方，左右各标一次：风偏往哪边偏、偏几格都能直接读。
				for m: Array in hmarks:
					var off: float = float(m[0])
					var label := str(m[1])
					for sign_x: float in [-1.0, 1.0]:
						var at: Vector2 = c + Vector2(off * sign_x - 3.2, 14.0)
						draw_string(font, at + Vector2(1.0, 1.0), label,
							HORIZONTAL_ALIGNMENT_LEFT, -1, 10, INK)
						draw_string(font, at, label,
							HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.94, 0.95, 0.90, 0.95))
				draw_circle(c, 1.8, RED)


## 伤情/体力覆盖层。全部用 _draw 画，不摆节点，也不显示任何数值。
## 只有存在需要表现的状态时才重绘，其余帧保持空白。
class EffectsCanvas extends Control:
	var player: Player
	var _active := false

	func _ready() -> void:
		resized.connect(queue_redraw)

	func _process(_delta: float) -> void:
		if player == null:
			return
		var active := player.is_alive() and (
			player.stamina < 30.0 or player.bleeding or player.healing
			or player.throwing
			or (player.weapon != null and (player.weapon.reloading
				or player.weapon.is_filling_mag() or player.weapon.is_swapping_optic()
				or player.weapon.has_action_message()))
			or player.suppression > 5.0 or player.adrenaline > 0.0
			or _helmet_occlusion() > 0.0
			or GameState.player_loadout.mask_crack_stage() > 0)
		# 状态消失的那一帧也要重绘一次，否则最后一帧的暗角/红色会留在屏幕上。
		if active or _active:
			queue_redraw()
		_active = active

	## 头盔视野遮挡：全罩盔/重型盔把屏幕四周压黑，越封闭边框越宽。
	func _helmet_occlusion() -> float:
		if player == null:
			return 0.0
		return Items.helmet_occlusion(GameState.player_loadout.helmet_id)

	func _draw() -> void:
		if player == null or not player.is_alive():
			return

		# 头盔边框先画，失血/压制再叠在上面；护目镜类的黑边不会被红边盖没。
		# 按型号分别画左右/上/下三条边：钢盔只遮帽檐和后颈，全罩盔才围满一圈。
		var profile := Items.helmet_view_profile(GameState.player_loadout.helmet_id)
		var side := clampf(float(profile.get("side", 0.0)), 0.0, 0.35)
		var top := clampf(float(profile.get("top", 0.0)), 0.0, 0.35)
		var bottom := clampf(float(profile.get("bottom", 0.0)), 0.0, 0.35)
		var black := Color(0.0, 0.0, 0.0, 1.0)
		if side > 0.001:
			_draw_side_bands(black, 14.0 + side * 520.0)
		if top > 0.001:
			_draw_horizontal_bands(black, 10.0 + top * 430.0, true)
		if bottom > 0.001:
			_draw_horizontal_bands(black, 10.0 + bottom * 380.0, false)

		var crack_stage := GameState.player_loadout.mask_crack_stage()
		if crack_stage > 0:
			_draw_mask_cracks(crack_stage)

		if player.stamina < 30.0:
			# 体力从 30 掉到 0，暗角从透明压到 0.45。
			var low := clampf(1.0 - player.stamina / 30.0, 0.0, 1.0)
			_draw_edge(Color(0.0, 0.0, 0.0, 0.45 * low), 26.0)

		if player.bleeding:
			# 红色边缘跟心跳同拍：外层宽暗红 + 内层窄鲜红，失血时一眼能看出来。
			var pulse := player.heartbeat_pulse()
			if pulse > 0.01:
				_draw_edge(Color(0.38, 0.0, 0.0, 0.55 * pulse), 46.0)
				_draw_edge(Color(0.78, 0.05, 0.03, 0.26 * pulse), 18.0)

		if player.suppression > 5.0:
			# 压制：只压暗屏幕边缘。按用户要求去掉「受击红圈」（朝火力来源方向的红弧），
			# 被打了不再有方位提示，得自己听声/看弹着点判断。
			var pressed := player.suppression_ratio()
			_draw_edge(Color(0.02, 0.02, 0.03, 0.10 + 0.50 * pressed), 32.0)

		if player.adrenaline > 0.0:
			# 肾上腺素：药效期间屏幕周边持续泛红，缓慢脉动，和失血的心跳红区分开。
			var pulse := 0.5 + 0.5 * sin(Time.get_ticks_msec() / 1000.0 * TAU * 0.7)
			_draw_edge(Color(0.78, 0.04, 0.03, 0.12 + 0.16 * pulse), 26.0)

		if player.healing:
			# 屏幕下方正中的细进度条，只表达"正在包扎"，不显示物品名。
			var bar_w := 200.0
			var bar_h := 4.0
			var bar_x := (size.x - bar_w) * 0.5
			var bar_y := size.y - 120.0
			draw_rect(Rect2(bar_x, bar_y, bar_w, bar_h), Color(0.0, 0.0, 0.0, 0.55))
			var fill := bar_w * player.heal_progress()
			if fill > 0.0:
				draw_rect(Rect2(bar_x, bar_y, fill, bar_h), Color(0.75, 0.82, 0.72, 0.9))

		# 换弹进度：弹匣越大压得越久，进度条让玩家知道还要缩多久。
		if player.weapon != null and player.weapon.reloading \
				and not player.weapon.def.shell_reload:
			var reload_w := 200.0
			var reload_x := (size.x - reload_w) * 0.5
			var reload_y := size.y - 172.0
			draw_rect(Rect2(reload_x, reload_y, reload_w, 4.0),
				Color(0.0, 0.0, 0.0, 0.55))
			draw_rect(Rect2(reload_x, reload_y,
				reload_w * player.weapon.reload_progress(), 4.0),
				Color(0.82, 0.80, 0.62, 0.95))

		# 背包装填 / 局内换镜：进度在武器控制器里推进，关掉背包也照常走。
		if player.weapon != null:
			var action_ratio := -1.0
			var action_color := Color(0.82, 0.80, 0.62, 0.95)
			var action_text := ""
			if player.weapon.is_swapping_optic():
				action_ratio = player.weapon.optic_swap_progress()
				action_color = Color(0.62, 0.78, 0.92, 0.95)
				action_text = "更换瞄具…"
			elif player.weapon.is_filling_mag():
				action_ratio = player.weapon.mag_fill_progress()
				action_text = "装填弹夹…"
			else:
				action_text = player.weapon.optic_swap_message_text()
				if action_text == "":
					action_text = player.weapon.mag_fill_message_text()
			if action_ratio >= 0.0:
				var act_w := 200.0
				var act_x := (size.x - act_w) * 0.5
				var act_y := size.y - 196.0
				draw_rect(Rect2(act_x, act_y, act_w, 4.0), Color(0.0, 0.0, 0.0, 0.55))
				draw_rect(Rect2(act_x, act_y, act_w * action_ratio, 4.0),
					action_color)
			if action_text != "":
				var font := get_theme_default_font()
				if font != null:
					var font_size := 13
					var text_w := font.get_string_size(action_text,
						HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
					draw_string(font, Vector2((size.x - text_w) * 0.5, size.y - 204.0),
						action_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size,
						Color(0.92, 0.93, 0.88, 0.92))

		if player.throwing:
			# 手雷蓄力条：在治疗条上方，蓄满表示最远投掷距离。
			var throw_w := 180.0
			var throw_h := 5.0
			var throw_x := (size.x - throw_w) * 0.5
			var throw_y := size.y - 150.0
			draw_rect(Rect2(throw_x, throw_y, throw_w, throw_h), Color(0.0, 0.0, 0.0, 0.55))
			var throw_fill := throw_w * player.throw_charge_ratio()
			if throw_fill > 0.0:
				draw_rect(Rect2(throw_x, throw_y, throw_fill, throw_h),
					Color(0.95, 0.78, 0.32, 0.95))

	## 从屏幕边缘向内画若干圈递减透明度的边框，叠出渐变暗角。
	## 面罩裂痕：1 级明显遮挡周边视野，2 级密裂 + 中心压暗，只剩一条缝能看。
	## 每条裂痕都是折线而不是直线，才像被打裂的聚碳酸酯而不是画上去的划线。
	func _draw_mask_cracks(stage: int) -> void:
		var cx := size.x * 0.5
		var cy := size.y * 0.44
		var span := minf(size.x, size.y) * (0.42 if stage == 1 else 0.58)
		var mains := 9 if stage == 1 else 20
		var branches := 3 if stage == 1 else 9
		var line_w := 1.8 if stage == 1 else 2.6
		var alpha := 0.80 if stage == 1 else 0.95
		for i in mains:
			var ang := TAU * float(i) / float(mains) + float(i % 4) * 0.23
			_draw_crack(Vector2(cx, cy), ang, span, line_w, alpha, i)
		for i in branches:
			var ang := TAU * float(i) / float(branches) + 0.9 + float(i % 3) * 0.42
			_draw_crack(Vector2(cx + cos(ang) * span * 0.20,
				cy + sin(ang) * span * 0.18), ang + PI + 0.35,
				span * 0.55, line_w * 0.8, alpha * 0.75, i + 5)
		if stage >= 2:
			# 2 级：一层冷白雾 + 由外向内的渐变暗芯 + 边缘污迹。
			# 暗芯用一串同心圆叠加：多层矩形会叠出生硬的方框边，圆形才像起雾的镜片。
			draw_rect(Rect2(0.0, 0.0, size.x, size.y),
				Color(0.62, 0.66, 0.68, 0.10))
			var rings := 36
			for i in rings:
				var r := span * (1.12 - 0.80 * float(i) / float(rings - 1))
				draw_circle(Vector2(cx, cy), r, Color(0.02, 0.02, 0.03, 0.015))

	## 单条裂痕：黑底 + 浅灰高光双线，保证白天亮墙和夜战纯黑背景都看得出。
	func _draw_crack(from: Vector2, ang: float, length: float,
			width: float, alpha: float, seed_i: int) -> void:
		var pts := PackedVector2Array()
		pts.append(from)
		var p := from
		var dir := ang
		var segs := 4
		for s in segs:
			dir += sin(float(seed_i * 7 + s * 3)) * 0.22
			p += Vector2(cos(dir), sin(dir)) * (length / float(segs))
			pts.append(p)
		draw_polyline(pts, Color(0.02, 0.02, 0.03, alpha * 0.55), width + 2.0, true)
		draw_polyline(pts, Color(0.84, 0.88, 0.90, alpha), width, true)


	## 左右两侧的黑边：外段实心纯黑模拟面罩/盔壳实体，内段再渐隐。
	## 只画渐变时整片半透明，重盔看起来像没戴，所以保留一段不透明的核心带。
	func _draw_side_bands(color: Color, band: float) -> void:
		var solid := band * 0.55
		var fade := band - solid
		var steps := 10
		var stripe := fade / float(steps)
		draw_rect(Rect2(0.0, 0.0, solid + 0.5, size.y), color, true)
		draw_rect(Rect2(size.x - solid - 0.5, 0.0, solid + 0.5, size.y), color, true)
		for i in steps:
			var t := float(i + 1) / float(steps)
			var alpha := color.a * (1.0 - t)
			if alpha <= 0.001:
				continue
			var c := Color(color.r, color.g, color.b, alpha)
			var x := solid + float(i) * stripe
			draw_rect(Rect2(x, 0.0, stripe + 0.5, size.y), c, true)
			draw_rect(Rect2(size.x - x - stripe, 0.0, stripe + 0.5, size.y), c, true)


	## 上方或下方的黑边：同样外段实心、内段渐隐。
	func _draw_horizontal_bands(color: Color, band: float, from_top: bool) -> void:
		var solid := band * 0.55
		var fade := band - solid
		var steps := 10
		var stripe := fade / float(steps)
		if from_top:
			draw_rect(Rect2(0.0, 0.0, size.x, solid + 0.5), color, true)
		else:
			draw_rect(Rect2(0.0, size.y - solid - 0.5, size.x, solid + 0.5), color, true)
		for i in steps:
			var t := float(i + 1) / float(steps)
			var alpha := color.a * (1.0 - t)
			if alpha <= 0.001:
				continue
			var c := Color(color.r, color.g, color.b, alpha)
			if from_top:
				draw_rect(Rect2(0.0, solid + float(i) * stripe,
					size.x, stripe + 0.5), c, true)
			else:
				draw_rect(Rect2(0.0, size.y - solid - float(i + 1) * stripe,
					size.x, stripe + 0.5), c, true)


	func _draw_edge(color: Color, band: float, solid := false) -> void:
		var bands := 10
		for i in bands:
			var inset := float(i) * band
			var t := float(i) / float(bands)
			var alpha := color.a if solid else color.a * (1.0 - t) * (1.0 - t)
			if alpha <= 0.001:
				continue
			var w := size.x - inset * 2.0
			var h := size.y - inset * 2.0
			if w <= 0.0 or h <= 0.0:
				break
			draw_rect(Rect2(inset, inset, w, h),
				Color(color.r, color.g, color.b, alpha), false, band)


## 投掷一行：只写模式与状态，不写解释句。
func _refresh_support_label() -> void:
	if _support_label == null or player == null:
		return
	var support_mode: bool = player.throw_mode == Player.ThrowMode.SUPPORT_MARKER
	var kind := String(player.support_marker)
	if not support_mode:
		_support_label.text = "手雷"
		_support_label.add_theme_color_override("font_color", Color(0.72, 0.70, 0.58))
		return
	if kind == "":
		_support_label.text = "支援"
		_support_label.add_theme_color_override("font_color", Color(0.55, 0.56, 0.52))
		return
	var lead := Support.lead_left(Support.kind_of_marker(kind))
	var cd := player.support_cooldown_left()
	# 带上弹种名与剩余枚数：只写"支援"的话，投掷行看不出手里是哪一型标记弹。
	var name := String(GameState.support_name(kind))
	var left := player.support_left_for(kind)
	if lead > 0.05:
		_support_label.text = "支援 %s · 引导 %.1fs" % [name, lead]
		_support_label.add_theme_color_override("font_color", Color(1.0, 0.62, 0.35))
	elif cd > 0.05:
		_support_label.text = "支援 %s ×%d · 冷却 %.0fs" % [name, left, cd]
		_support_label.add_theme_color_override("font_color", Color(0.72, 0.70, 0.58))
	else:
		_support_label.text = "支援 %s ×%d" % [name, left]
		_support_label.add_theme_color_override("font_color", Color(0.90, 0.78, 0.52))


## 后处理档位：与抗锯齿共用 GameState.aa_mode 这一档（关 / TAA / TAA+MSAA）。
## 低档一个像素都不多算，中档只给很轻的一层，高档才把暗角与颗粒推明显。
## 参数写在去饱和那张全屏层上：同一次整屏取样里把暗角、颗粒、分离色调一起做完。
func _apply_post_fx() -> void:
	if _desat_material == null:
		return
	var mode := clampi(GameState.aa_mode, 0, 2)
	if mode == _post_applied:
		return
	_post_applied = mode
	_desat_material.set_shader_parameter("post_amount", 1.0 if mode >= 1 else 0.0)
	_desat_material.set_shader_parameter("vignette", 0.56 if mode >= 2 else 0.34)
	_desat_material.set_shader_parameter("grain", 0.030 if mode >= 2 else 0.016)
