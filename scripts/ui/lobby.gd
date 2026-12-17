extends Control

## 主菜单：单机、创建局域网房间、加入房间。
## 加入必须等主机下发地图种子后再换场景，否则两边地图不同。
##
## 布局：纯黑底；左侧竖排（标题 / 生涯合同 / 行动模式 / 联机设置 / 状态）。
## 全部用容器 + size_flags 排版，不写绝对坐标：1600×900 设计尺寸下由 canvas_items 拉伸适配
## 1280×720 ~ 3440×1440。
##
## 视觉：扁平、直角、无渐变、无投影、无缓动；配色统一走 TacticalUI。
const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const LobbyBackdropScript := preload("res://scripts/ui/lobby_backdrop.gd")
## 实时实景背景：菜单后面真跑一局（地图 + AI 小队 + 玩家），三个镜头轮播。
const LobbyLiveBackdropScript := preload("res://scripts/ui/lobby_live_backdrop.gd")
## 装备图鉴：整屏子页，武器/物品/医疗物资按分类查，见 field_manual.gd。
const FieldManualScript := preload("res://scripts/ui/field_manual.gd")
const ModsPageScript := preload("res://scripts/ui/mods_page.gd")
const PermitTableScript := preload("res://scripts/ui/permit_table.gd")
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const StoryItemsScript := preload("res://scripts/game/story_items.gd")
const CareerStateScript := preload("res://scripts/game/career_state.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const CareerIntroScript := preload("res://scripts/ui/career_intro.gd")

## 连接超时：ENet 对不可达 IP 的失败回调可能很慢，大厅先自己兜底。
## 两台机器走无线/跨网段时握手会被拉长；如果主机正好在进图（建图要几秒），
## 握手包还会排在主线程后面。9 秒会把这类情况判成失败，放宽到 15 秒并重试一次。
const JOIN_TIMEOUT := 15.0

# ---------------------------------------------------------------- 色板（引用共享主题）

const COLOR_BG := Color(0.02, 0.03, 0.04, 1.0)
const COLOR_ACCENT := Color(0.96, 0.71, 0.24, 1.0)
const COLOR_ACCENT_HOVER := Color(1.0, 0.80, 0.36, 1.0)
const COLOR_ACCENT_DIM := Color(0.55, 0.40, 0.14, 1.0)
const COLOR_TEXT := Color(0.93, 0.95, 0.96, 1.0)
const COLOR_TEXT_SUB := Color(0.70, 0.75, 0.79, 1.0)
const COLOR_TEXT_DESC := Color(0.52, 0.57, 0.62, 1.0)
const COLOR_TEXT_OFF := Color(0.44, 0.49, 0.53, 1.0)
const COLOR_SURFACE := Color(0.055, 0.07, 0.085, 0.96)
const COLOR_SURFACE_HI := Color(0.06, 0.075, 0.09, 1.0)
const COLOR_SURFACE_CARD := Color(0.085, 0.105, 0.125, 1.0)
const COLOR_SELECTED := Color(0.45, 0.33, 0.12, 1.0)
const COLOR_BORDER := Color(0.27, 0.32, 0.37, 1.0)
const COLOR_LINE := Color(0.17, 0.21, 0.25, 1.0)
const COLOR_RULE := Color(0.96, 0.71, 0.24, 1.0)
const COLOR_MASK := Color(0.02, 0.03, 0.04, 1.0)
const COLOR_DANGER := Color(0.93, 0.38, 0.33, 1.0)
const COLOR_SUCCESS := Color(0.42, 0.78, 0.52, 1.0)
const COLOR_TEXT_DARK := Color(0.04, 0.05, 0.06, 1.0)

## 动效参数全部归零：2000 年代的菜单没有缓动，按下就是按下。
const HOVER_LIFT := 0.0
const HOVER_TIME := 0.0
const PRESS_TIME := 0.0
const PRESS_SCALE := 1.0
const PULSE_SCALE := 1.0
const PULSE_TIME := 0.0

const DlcManagerScript := preload("res://scripts/game/dlc_manager.gd")

## 一级入口：点哪一项就整栏切到它自己的页面，返回键回主页。
const MENU_ENTRIES := [
	["solo", "单人游戏", "solo"],
	["multi", "多人游戏", "multi"],
	["story", "剧情", "story"],
	["settings", "设置", "settings"],
	# 图鉴按钮已按需求隐藏；代码与整屏子页保留，日后要恢复只需取消注释。
	# ["manual", "装备图鉴", "manual"],
	# 模组紧贴退出上面：装模组、导配装是"改游戏内容"的事，归在最后一档。
	["mods", "模组", "mods"],
	# target 用伪页面 id "quit"：_make_entry 里特判成直接关进程，不进 _pages。
	["quit", "退出游戏", "quit"],
]

const PAGE_HOME := "home"
const PAGE_SOLO := "solo"
const PAGE_MULTI := "multi"
const PAGE_STORY := "story"
const PAGE_SETTINGS := "settings"
const PAGE_KEYS := "keys"
## 装备图鉴：整屏子页（和升级树一样挂在根节点上），不在左栏里。
const PAGE_MANUAL := "manual"
## 模组页：整屏，目录约定 + 配装导入（同图鉴一样挂根节点上）。
const PAGE_MODS := "mods"
## 对局规则页：空投数量/价值、禁用增援开关。只在开局前能改。
const PAGE_MATCH := "match"
const PAGE_ROOM := "room"
const PAGE_DAILY := "daily"
const PAGE_TREE := "tree"
const PAGE_CAMPAIGN := "campaign"
const PAGE_CAREER := "career"
const PAGE_SAVES := "saves"

## 按键映射显示给人看的中文名。表里没有的动作直接用 action id 兜底，
## 以后往 InputMap 加新动作，界面自动多一行，不用回来改这张表。
const ACTION_LABELS := {
	"move_forward": "前进",
	"move_back": "后退",
	"move_left": "左移",
	"move_right": "右移",
	"jump": "跳跃",
	"sprint": "冲刺",
	"crouch": "蹲下",
	"fire": "开火",
	"aim": "瞄准",
	"reload": "换弹",
	"interact": "交互",
	"throw_grenade": "投掷手雷",
	"support_throw": "投掷支援",
	"cycle_throwable": "切换投掷物",
	"cancel_throw": "取消投掷",
	"fire_mode": "射击模式",
	"toggle_light": "手电",
	"lean_left": "左倾身",
	"lean_right": "右倾身",
	"pause": "暂停菜单",
	"inventory": "背包",
	"medical_menu": "医疗菜单",
	"equip_gear": "切换手持道具",
	"deploy_place": "选择部署物",
	"build_mode": "建造模式",
}

## 房间模式（创建房间时生效）。
const ROOM_MODES := [
	["coop", "合作清剿"],
	["pvp", "玩家对抗"],
	["deathmatch", "死亡竞赛"],
]

var _ip_edit: LineEdit
var _name_edit: LineEdit = null
var _status: Label
var _buttons: Array[Button] = []
var _quality_buttons: Array[Button] = []
var _vsync_buttons: Array[Button] = []
var _fps_buttons: Array[Button] = []
var _resolution_buttons: Array[Button] = []
var _ui_scale_buttons: Array[Button] = []
var _shadow_buttons: Array[Button] = []
var _gi_buttons: Array[Button] = []
var _rt_buttons: Array[Button] = []
var _fog_buttons: Array[Button] = []
var _aa_buttons: Array[Button] = []
var _gpu_buttons: Array[Button] = []
var _gpu_accel_buttons: Array[Button] = []
var _preload_buttons: Array[Button] = []
var _gpu_index_buttons: Array[Button] = []
var _gpu_info_label: Label
var _display_buttons: Array[Button] = []
## 大厅背景：矢量 / 实景。
var _lobby_bg_buttons: Array[Button] = []
## 设置页二级菜单：当前页签、页签按钮、正文容器（切页时整段重建）。
var _settings_tab := 0
var _settings_tab_buttons: Array[Button] = []
var _settings_body: VBoxContainer
var _settings_scroll: ScrollContainer
var _settings_status: Label
var _page_holder: VBoxContainer
var _pages: Dictionary = {}
## 背景场景层：可动场景，铺在所有页面之下。
var _backdrop: Control
## 实时实景背景层：建图要花一点时间，建好之前先显示矢量背景。
var _live_backdrop: Control
var _current_page := PAGE_HOME
var _rebinding := ""
var _rebind_button: Button = null
var _seed_received := false
var _fail_reason := ""
var _joining := false
## 握手期间就收到了"主机已开局"：等种子到位后直接进战场，不停房间页。
var _mission_pending := false
# 主机创建房间时使用的模式；客户端在加入后按主机 _sync_world 下发的值覆盖。
var _game_mode := "coop"
var _mode_buttons: Array[Button] = []
## 预留：三张新模式占位卡。将来要放开某个模式时，把对应卡片 disabled 置 false，
## 在 _on_mode_pressed 里按 mode_id 分支接流程即可，其余布局不用动。
var _mode_cards: Array[Button] = []
## 多人的部署页：队伍列表、开始按钮、每 0.4 秒刷新的计时器。
var _room_list: VBoxContainer = null
var _room_start: Button = null
var _room_ready_btn: Button = null
var _room_timer: Timer = null
var _continue_btn: Button = null
var _saves_list: VBoxContainer = null
## 第一次点「删除」只记下槽号并改成「确认删除？」，再点一次才真删。
var _pending_delete_slot := 0


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# 从战役简报/关卡退回大厅算中途退出：清掉未结算的章节，别把锁带进下一局。
	if GameState.campaign != null and GameState.campaign.run_active:
		GameState.campaign.end_run()
	# 先把加载画面挂上去并画一帧，再建菜单：这样连建菜单的时间也盖在启动图后面，
	# 不会出现"画面还是黑的，其实正在编译"。
	_show_preload_overlay()
	await get_tree().process_frame
	_build()
	var overlay := get_node_or_null("PreloadOverlay")
	if overlay != null:
		move_child(overlay, get_child_count() - 1)
	_start_lobby_music()
	Net.seed_ready.connect(_on_seed_ready)
	Net.connection_failed.connect(_on_connection_failed)
	Net.match_started.connect(_enter_mission)
	Net.peer_left.connect(_on_peer_left)
	_maybe_show_intro()


## 菜单里有合成背景乐；没有素材文件时才启用，节点自己负责淡入和音量跟随。
func _start_lobby_music() -> void:
	if get_node_or_null("LobbyMusic") != null:
		return
	var music: Node = load("res://scripts/ui/lobby_music.gd").new()
	music.name = "LobbyMusic"
	add_child(music)


## 新档第一次进主菜单：盖一层前情提要，读完自己写存档，之后不再出现。
func _maybe_show_intro() -> void:
	if GameState.career.intro_seen:
		return
	var intro: CanvasLayer = CareerIntroScript.new()
	intro.name = "CareerIntro"
	add_child(intro)


## 进主菜单先把四张地图和任务/Boss/训练场要用的着色器编译掉，挡在启动图上。
## 设置里关掉「提前加载」就完全不出现，行为和以前一样。
func _show_preload_overlay() -> void:
	if not GameState.preload_enabled:
		return
	var overlay: Control = load("res://scripts/ui/preload_overlay.gd").new()
	overlay.name = "PreloadOverlay"
	add_child(overlay)


func _build() -> void:
	_build_background()

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 56)
	margin.add_theme_constant_override("margin_right", 56)
	margin.add_theme_constant_override("margin_top", 40)
	margin.add_theme_constant_override("margin_bottom", 36)
	add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 44)
	margin.add_child(row)

	row.add_child(_build_menu_column())
	_show_page(PAGE_HOME)


# ---------------------------------------------------------------- 背景

## 背景：底色 + 可动场景层。场景自己会轮播，这里只负责把它铺满并压在最底下。
func _build_background() -> void:
	var base := ColorRect.new()
	base.color = COLOR_BG
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(base)

	_backdrop = LobbyBackdropScript.new()
	_backdrop.name = "Backdrop"
	add_child(_backdrop)

	_apply_lobby_bg()


## 按设置挂实时实景或只留矢量背景。实景层插在矢量层之上、菜单之下。
func _apply_lobby_bg() -> void:
	if GameState.lobby_live_bg:
		if _live_backdrop == null or not is_instance_valid(_live_backdrop):
			_live_backdrop = LobbyLiveBackdropScript.new()
			_live_backdrop.name = "LiveBackdrop"
			# 建图期间不显示：先让矢量背景顶着，世界建好再淡入。
			_live_backdrop.visible = false
			_live_backdrop.world_ready.connect(_on_live_ready)
			add_child(_live_backdrop)
			move_child(_live_backdrop, _backdrop.get_index() + 1)
	else:
		if _live_backdrop != null and is_instance_valid(_live_backdrop):
			_live_backdrop.queue_free()
		_live_backdrop = null
		_backdrop.visible = true


func _on_live_ready() -> void:
	if _live_backdrop == null or not is_instance_valid(_live_backdrop):
		return
	_backdrop.visible = false
	_live_backdrop.visible = true


# ---------------------------------------------------------------- 左栏

## 左栏是一个页面容器：主页 + 四个子页一次建好，切页只改 visible。
## 控件常驻，所以来回翻页不会丢 IP、房间模式和滑块位置。
## 宽度固定在 760：2000 年代的菜单就是左边一列，不铺满整屏。
func _build_menu_column() -> VBoxContainer:
	var column := VBoxContainer.new()
	column.name = "MenuColumn"
	column.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.custom_minimum_size = Vector2(760, 0)
	column.add_theme_constant_override("separation", 12)

	_page_holder = VBoxContainer.new()
	_page_holder.name = "Pages"
	_page_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_page_holder)

	_add_page(PAGE_HOME, _build_home_page())
	_add_page(PAGE_CAMPAIGN, _build_campaign_page())
	_add_page(PAGE_STORY, _build_story_page())
	_add_page(PAGE_SOLO, _build_solo_page())
	_add_page(PAGE_MULTI, _build_multi_page())
	_add_page(PAGE_SETTINGS, _build_settings_page())
	_add_page(PAGE_KEYS, _build_keys_page())
	_add_page(PAGE_MATCH, _build_match_page())
	_add_page(PAGE_ROOM, _build_room_page())
	_add_page(PAGE_DAILY, _build_daily_page())
	_add_page(PAGE_CAREER, _build_career_page())
	_add_page(PAGE_SAVES, _build_saves_page())
	# 升级树不塞进左栏：它要整屏宽度，单独盖在大厅最上层。
	_add_overlay_page(PAGE_TREE, _build_tree_page())
	# 图鉴同样要整屏：左分类 + 中列表 + 右详情三栏，760 宽塞不下。
	var manual := FieldManualScript.new()
	manual.setup(_go_back)
	_add_overlay_page(PAGE_MANUAL, manual)
	manual.set_meta("back_to", PAGE_HOME)
	# 模组页也是整屏：左栏放目录操作，右栏放配装文件列表。
	var mods := ModsPageScript.new()
	mods.setup(_go_back)
	_add_overlay_page(PAGE_MODS, mods)
	mods.set_meta("back_to", PAGE_HOME)
	return column


## 房间页内容跟模式有关（空投只在死亡竞赛出现），每次进房间时按当前模式重建一份。
func _rebuild_room_page() -> void:
	if _page_holder == null:
		return
	var old: Control = _pages.get(PAGE_ROOM, null)
	if old != null:
		_page_holder.remove_child(old)
		old.queue_free()
	_add_page(PAGE_ROOM, _build_room_page())


func _add_page(page_id: String, page: Control) -> void:
	page.name = "Page_" + page_id
	page.visible = false
	page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_pages[page_id] = page
	_page_holder.add_child(page)


## 整屏子页：不在左栏里，直接铺在大厅根节点上（升级树用）。
func _add_overlay_page(page_id: String, page: Control) -> void:
	page.name = "Page_" + page_id
	page.visible = false
	_pages[page_id] = page
	add_child(page)


func _show_page(page_id: String) -> void:
	# 离开设置页时丢弃没点「应用」的改动，避免半改状态留在内存里。
	if _current_page == PAGE_SETTINGS and page_id != PAGE_SETTINGS:
		_discard_settings_draft()
	if page_id == PAGE_SETTINGS and _current_page != PAGE_SETTINGS:
		GameState.begin_settings_draft()
	# 房间页的分区跟模式有关（空投只在死亡竞赛出现），而页面是 _ready 里一次建好的；
	# 每次进房间都按当前模式重建，否则"玩家对抗"房里也会摆着空投设置。
	if page_id == PAGE_ROOM:
		_rebuild_room_page()
	# 玩家点开「单人游戏」（模式选择入口）时，再补编光影那一批着色器；
	# 这时他还在看菜单，编译的几百毫秒被界面盖住，不会在进图那一下卡。
	if page_id == PAGE_SOLO:
		Preloader.warm_lighting()
	if not _pages.has(page_id):
		return
	# 升级树记下来源页：从生涯页进就退回生涯页，从每日任务进就退回每日任务。
	if page_id == PAGE_TREE and _current_page != PAGE_TREE:
		var origin := PAGE_CAREER if _current_page == PAGE_CAREER else PAGE_DAILY
		(_pages[PAGE_TREE] as Control).set_meta("back_to", origin)
	_current_page = page_id
	for key in _pages:
		(_pages[key] as Control).visible = String(key) == page_id
	# 技能点在做任务时会变，进升级树时按实时值重刷一次状态。
	if page_id == PAGE_TREE:
		_refresh_tree_graph()
	if page_id == PAGE_DAILY:
		_refresh_daily_header()
	# 部署页一显示就要有队伍内容，不能等到下一次计时器跳。
	if page_id == PAGE_ROOM:
		_refresh_room()
	if page_id == PAGE_SOLO:
		_refresh_continue()
	if page_id == PAGE_SAVES:
		_refresh_saves()


## 返回目标写在页面的 back_to 元数据里，所以"设置 -> 按键映射"能退回设置，
## 而不是一律弹回主页。
func _go_back() -> void:
	if _rebinding != "":
		_cancel_rebind()
		return
	var page := _pages.get(_current_page) as Control
	var target := PAGE_HOME
	if page != null:
		target = String(page.get_meta("back_to", PAGE_HOME))
	_show_page(target)


## 主菜单「退出游戏」。大厅里没有对局进行中：直接关进程即可，
## 不需要像暂停菜单那样先停树/存档（大厅本身不持有未落盘的状态）。
func _on_quit() -> void:
	get_tree().quit()


## 子页外壳：顶部一行"返回 + 页面名"，下面接内容容器。
## 返回 [shell, content]，调用方往 content 里塞控件。
## hint_text 参数保留给旧调用方，但不再画出来：界面不留解释性小字。
func _build_page_shell(page_id: String, title_text: String, _hint_text: String,
		back_to: String) -> Array:
	var shell := VBoxContainer.new()
	shell.add_theme_constant_override("separation", 14)
	shell.set_meta("back_to", back_to)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	shell.add_child(head)

	var back := Button.new()
	back.name = "BackButton_" + page_id
	back.text = "返回"
	back.focus_mode = Control.FOCUS_NONE
	back.custom_minimum_size = Vector2(84, 34)
	back.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_bind_hover(back, _make_style(Color(0, 0, 0, 0), COLOR_BORDER, 0, 1))
	_set_font_colors(back, COLOR_TEXT_SUB, COLOR_TEXT)
	back.add_theme_font_size_override("font_size", 14)
	back.pressed.connect(_go_back)
	head.add_child(back)

	var title := Label.new()
	title.text = title_text
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", COLOR_TEXT)
	head.add_child(title)

	var gap := Control.new()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(gap)

	# 标题下的一条 1px 白线：和主页标题下那条呼应。
	var rule := ColorRect.new()
	rule.color = COLOR_RULE
	rule.custom_minimum_size = Vector2(0, 1)
	rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	shell.add_child(rule)

	var content := VBoxContainer.new()
	content.name = "Content_" + page_id
	content.add_theme_constant_override("separation", 10)
	# 必须撑满剩余高度：按键映射页的 ScrollContainer 要靠这层才有高度，
	# 否则 VBox 只按最小尺寸分配，滚动区域会被压成 0 高、整页看起来是空的。
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	shell.add_child(content)
	return [shell, content]


func _build_header() -> VBoxContainer:
	var head := VBoxContainer.new()
	head.add_theme_constant_override("separation", 8)

	# 标题上方一行拉丁小标：给大标题一个"版本号/刊头"的台阶，
	# 也让左上角这一块不是从零开始的纯空白。
	var kicker := Label.new()
	kicker.text = "T A C T I C A L   S T R I K E"
	kicker.add_theme_font_size_override("font_size", 11)
	kicker.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	head.add_child(kicker)

	var title := Label.new()
	title.text = "战术突袭"
	title.add_theme_font_size_override("font_size", 56)
	title.add_theme_color_override("font_color", COLOR_TEXT)
	head.add_child(title)

	# 标题下一条 1px 白线。
	var rule := ColorRect.new()
	rule.color = COLOR_RULE
	rule.custom_minimum_size = Vector2(0, 1)
	rule.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(rule)
	return head


# ---------------------------------------------------------------- 主页

func _build_home_page() -> VBoxContainer:
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 10)
	page.set_meta("back_to", PAGE_HOME)

	# 上部留白比例：标题偏上，入口列表落在视觉中心偏上的位置。
	var top_push := Control.new()
	top_push.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_push.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top_push.size_flags_stretch_ratio = 0.5
	page.add_child(top_push)

	page.add_child(_build_header())

	var entries := VBoxContainer.new()
	entries.name = "Entries"
	entries.add_theme_constant_override("separation", 10)
	page.add_child(entries)
	for i in MENU_ENTRIES.size():
		var entry: Array = MENU_ENTRIES[i]
		entries.add_child(_make_entry(String(entry[0]), String(entry[1]),
				String(entry[2]), i + 1))

	# 把状态行压到底部，窗口变高时留白落在中间，不会把入口行拉开。
	var push := Control.new()
	push.mouse_filter = Control.MOUSE_FILTER_IGNORE
	push.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(push)

	page.add_child(_build_status())
	return page


## 一级入口：一行 52 高，左边序号 + 标题。
## 整行就是一个 Button，内容全是子节点且 mouse_filter=IGNORE，点哪儿都落到 Button 上。
func _make_entry(entry_id: String, title_text: String, target: String, _index: int) -> Button:
	var card := Button.new()
	card.name = "Entry_" + entry_id
	card.focus_mode = Control.FOCUS_NONE
	card.custom_minimum_size = Vector2(0, 52)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.clip_contents = true

	if target == "quit":
		# 退出游戏始终可点：不进 _buttons，联机等待时也允许直接关掉进程。
		_bind_hover(card, _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
		card.pressed.connect(_on_quit)
	elif target == "":
		card.disabled = true
		card.mouse_default_cursor_shape = Control.CURSOR_ARROW
		var dim := _make_style(COLOR_SURFACE_HI, COLOR_LINE, 0, 1)
		for state in ["normal", "hover", "pressed", "focus", "disabled"]:
			card.add_theme_stylebox_override(state, dim)
	else:
		_bind_hover(card, _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
		card.pressed.connect(_show_page.bind(target))
		# 进 _buttons：联机等待时 _set_buttons(false) 会连入口一起禁用，
		# 免得等待期间又点进别的页面。
		_buttons.append(card)

	var pad := MarginContainer.new()
	pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pad.add_theme_constant_override("margin_left", 18)
	pad.add_theme_constant_override("margin_right", 16)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	card.add_child(pad)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 14)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_child(row)

	var title := Label.new()
	title.text = title_text
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.add_theme_font_size_override("font_size", 19)
	title.add_theme_color_override("font_color",
			COLOR_TEXT_OFF if target == "" else COLOR_TEXT)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(title)

	return card


## 单人页：主入口是生涯合同，自由清剿降级到行动模式卡。
func _build_solo_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_SOLO, "单人游戏", "", PAGE_HOME)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	content.add_child(_section("生涯"))

	var contract_btn := _make_button("生涯合同")
	contract_btn.name = "CareerContractButton"
	contract_btn.custom_minimum_size = Vector2(0, 60)
	_style_primary(contract_btn)
	contract_btn.pressed.connect(_open_career_contracts)
	content.add_child(contract_btn)


	# 继续游戏：读最近写过的那个存档槽。没有存档时按钮禁用。
	_continue_btn = _make_button("继续游戏")
	_continue_btn.name = "ContinueButton"
	_continue_btn.custom_minimum_size = Vector2(0, 48)
	_style_secondary(_continue_btn)
	_continue_btn.pressed.connect(_show_page.bind(PAGE_SAVES))
	content.add_child(_continue_btn)

	# 生涯档案入口已按需求撤掉；PAGE_CAREER 与整页实现保留，日后要恢复只需重挂按钮。

	content.add_child(_build_action_modes())
	return shell


## 单人页「行动模式」：自由清剿、战役、每日任务、训练场、单人死斗都是入口卡。
func _build_action_modes() -> VBoxContainer:
	var group := VBoxContainer.new()
	group.add_theme_constant_override("separation", 10)
	group.add_child(_section("行动模式"))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	group.add_child(row)
	row.add_child(_make_mode_card("clear", "自由清剿", "", _on_single))
	row.add_child(_make_mode_card("campaign", "战役", PAGE_CAMPAIGN))
	# 每日任务入口恢复：升级树挂在该页内，主菜单从这里进任务与升级。
	row.add_child(_make_mode_card("daily", "每日任务", PAGE_DAILY))
	row.add_child(_make_mode_card("training", "训练场", "", _on_training))
	row.add_child(_make_mode_card("deathmatch", "单人死斗", "", _on_solo_deathmatch))
	return group


## 生涯页：这局之外的累计数据，以及成就墙。
## 数据页一屏放不下就滚动；成就单独一页，按分类分组，带进度条。
const CAREER_TAB_DATA := "data"
const CAREER_TAB_ACH := "achievements"
const CAREER_TAB_CONTRACT := "contract"
const CAREER_TAB_PERMIT := "permit"

## 授权表分组名：kind 是 progression.gd 里的内部键，这里是给玩家看的。
var _career_tab := CAREER_TAB_DATA
var _career_body: VBoxContainer = null
var _career_tab_buttons: Dictionary = {}


func _build_career_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_CAREER, "生涯", "", PAGE_SOLO)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	var tabs := HBoxContainer.new()
	tabs.add_theme_constant_override("separation", 8)
	content.add_child(tabs)

	for pair in [[CAREER_TAB_CONTRACT, "合同"], [CAREER_TAB_DATA, "数据"], [CAREER_TAB_PERMIT, "授权表"], [CAREER_TAB_ACH, "成就"]]:
		var tab_id := String(pair[0])
		var button := _make_button(String(pair[1]))
		button.custom_minimum_size = Vector2(150, 34)
		button.pressed.connect(_on_career_tab.bind(tab_id))
		tabs.add_child(button)
		_career_tab_buttons[tab_id] = button

	var tree_btn := _make_button("升级树")
	tree_btn.name = "CareerUpgradeTreeButton"
	tree_btn.custom_minimum_size = Vector2(0, 48)
	_style_primary(tree_btn)
	tree_btn.pressed.connect(_show_page.bind(PAGE_TREE))
	content.add_child(tree_btn)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)

	_career_body = VBoxContainer.new()
	_career_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_career_body.add_theme_constant_override("separation", 8)
	scroll.add_child(_career_body)

	_set_career_tab(CAREER_TAB_CONTRACT)
	return shell


func _on_career_tab(tab_id: String) -> void:
	_set_career_tab(tab_id)


func _set_career_tab(tab_id: String) -> void:
	_career_tab = tab_id
	for raw_id in _career_tab_buttons.keys():
		var key := String(raw_id)
		var button: Button = _career_tab_buttons[key]
		var selected := key == tab_id
		_style_mode_button(button, selected)
		if key == CAREER_TAB_ACH:
			button.text = "成就 %d / %d" % [Achievements.unlocked_count(), Achievements.total()]
	if _career_body == null:
		return
	for child in _career_body.get_children():
		child.queue_free()
	if tab_id == CAREER_TAB_ACH:
		_fill_career_achievements()
	elif tab_id == CAREER_TAB_CONTRACT:
		_fill_career_contract()
	elif tab_id == CAREER_TAB_PERMIT:
		_fill_career_permit()
	else:
		_fill_career_data()


## 合同板：灰隼的下一张活。左侧是这一单，下面是进度与账目。
## 接单会把地图/时段写进 GameState 并跳主场景，真正扣钱在部署完成那一刻。
func _fill_career_contract() -> void:
	var state: Object = GameState.career
	var done_total := int(state.completed) + int(state.failed)
	var contract: Dictionary = state.peek_contract()
	var preview := GameState.career_preview(contract)

	_career_body.add_child(_section("灰隼 · 合同板", "%d / %d" % [done_total, CareerContractsScript.CONTRACT_TOTAL]))
	_career_body.add_child(_career_row("身份", "%s · %s" % [
		String(FactionsScript.CONTRACTOR_NAME), String(FactionsScript.CONTRACTOR_TAG)]))

	var finished := bool(state.is_finished())
	if finished:
		# 60 张走完（或已经出了结局）：合同板不再派单，只留结局与总账。
		var over := Label.new()
		over.text = "生涯已结束"
		over.add_theme_font_size_override("font_size", 22)
		_career_body.add_child(over)
		var eid := String(state.ending)
		var end_name := String(CareerContractsScript.ENDING_NAMES.get(eid, eid)) if eid != "" else "未定"
		_career_body.add_child(_career_row("结局", end_name))
		if eid != "":
			var paragraphs: Array = CareerContractsScript.epilogue_of(eid)
			if paragraphs.is_empty():
				paragraphs = [String(CareerContractsScript.ENDING_DESC.get(eid, ""))]
			for para_text in paragraphs:
				var end_desc := Label.new()
				end_desc.text = String(para_text)
				end_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				end_desc.add_theme_font_size_override("font_size", 15)
				end_desc.add_theme_color_override("font_color", COLOR_TEXT_DESC)
				_career_body.add_child(end_desc)
		# 走完之后没有别的出口，这里给一个重开新档；钱、等级、许可保留，只重置生涯进度。
		var restart := _make_button("重新开始生涯")
		restart.custom_minimum_size = Vector2(280, 40)
		_style_primary(restart)
		restart.pressed.connect(_on_restart_career)
		_career_body.add_child(restart)
	else:
		var title := Label.new()
		title.text = String(contract.get("label", "—"))
		title.add_theme_font_size_override("font_size", 22)
		_career_body.add_child(title)

		var meta := Label.new()
		meta.text = String(contract.get("meta", ""))
		meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		meta.add_theme_font_size_override("font_size", 14)
		meta.add_theme_color_override("font_color", COLOR_TEXT_DESC)
		_career_body.add_child(meta)

		_career_body.add_child(_career_row("整备费", "$%d" % int(preview.get("setup_fee", 0))))
		_career_body.add_child(_career_row("押金", "$%d" % int(preview.get("deposit", 0))))
		_career_body.add_child(_career_row("预计佣金", "$%d" % int(preview.get("pay", 0))))
		_career_body.add_child(_career_row("经验", "%d" % int(preview.get("xp", 0))))
		if bool(contract.get("intel", false)):
			_career_body.add_child(_career_row("另带", "一份文件"))

		var brief := Label.new()
		brief.text = String(contract.get("briefing", ""))
		brief.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		brief.add_theme_font_size_override("font_size", 15)
		_career_body.add_child(brief)

		var objectives: Array = contract.get("objectives", [])
		if not objectives.is_empty():
			_career_body.add_child(_career_row("目标", " ／ ".join(objectives)))

		var accept := _make_button("进入基地 →")
		accept.custom_minimum_size = Vector2(280, 40)
		accept.pressed.connect(_on_accept_contract)
		_career_body.add_child(accept)

	_career_body.add_child(_section("账目"))
	_career_body.add_child(_career_row("现金", "$%d" % int(GameState.credits)))
	_career_body.add_child(_career_row("押金比例", "%d%%" % int(round(
		float(CareerStateScript.deposit_rate(int(GameState.profile.level))) * 100.0))))
	if int(state.bill_owed) > 0:
		# 责任账单每 5 张合同划一次：bill_period_index 是本周期已经过账的张数。
		_career_body.add_child(_career_row("欠款", "$%d（再过 %d 张划走）" % [
			int(state.bill_owed), maxi(1, 5 - int(state.bill_period_index))]))
	if int(state.bill_settled) > 0:
		_career_body.add_child(_career_row("已结清", "$%d" % int(state.bill_settled)))

	_career_body.add_child(_section("主线", "%d / %d" % [int(state.intel_found), CareerContractsScript.INTEL_TOTAL]))
	_career_body.add_child(_career_row("情报", "%d / %d 份" % [
		int(state.intel_found), CareerContractsScript.INTEL_TOTAL]))
	_career_body.add_child(_career_row("剧情档案", "%d / %d 件" % [
		(state.story_found as Array).size(), StoryItemsScript.TOTAL]))
	if String(state.ending) == "":
		_career_body.add_child(_career_row("结局", "未定"))
	else:
		_career_body.add_child(_career_row("结局", CareerContractsScript.ENDING_NAMES.get(
			String(state.ending), String(state.ending))))

	var last: Dictionary = state.last_summary
	if not last.is_empty():
		var cleared := bool(last.get("cleared", false))
		var rating := String(last.get("rating", ""))
		_career_body.add_child(_section("上一单", String(last.get("title", "—"))))
		_career_body.add_child(_career_row("结果", "%s%s" % [
			"成功" if cleared else "失败",
			"" if rating == "" else " · 评价 " + rating]))
		_career_body.add_child(_career_row("整备费",
			"$%d" % int(last.get("setup_fee", 0))))
		if cleared:
			_career_body.add_child(_career_row("佣金（难度 ×%.2f）" % float(last.get("mult", 1.0)),
				"$%d" % int(last.get("pay", 0))))
			_career_body.add_child(_career_row("押金退回",
				"$%d" % int(last.get("deposit_back", 0))))
			if int(last.get("weapons_sold", 0)) > 0:
				_career_body.add_child(_career_row("缴获武器出售",
					"+$%d" % int(last.get("weapons_sold", 0))))
			if int(last.get("loot_sold", 0)) > 0:
				_career_body.add_child(_career_row("战利品出售",
					"+$%d" % int(last.get("loot_sold", 0))))
			if int(last.get("intel", 0)) > 0:
				_career_body.add_child(_career_row("情报", "+%d 份" % int(last.get("intel", 0))))
		else:
			_career_body.add_child(_career_row("押金没收",
				"$%d" % int(last.get("deposit", 0))))
			_career_body.add_child(_career_row("记入欠款",
				"$%d" % int(last.get("liability", 0))))
		if int(last.get("insurance_paid", 0)) > 0:
			_career_body.add_child(_career_row("保费", "$%d" % int(last.get("insurance_paid", 0))))
		if int(last.get("insurance_claim", 0)) > 0:
			_career_body.add_child(_career_row("保险理赔",
				"+$%d" % int(last.get("insurance_claim", 0))))
		if int(last.get("bill_settled", 0)) > 0:
			_career_body.add_child(_career_row("本周期结清",
				"$%d" % int(last.get("bill_settled", 0))))
		if String(last.get("ending", "")) != "":
			_career_body.add_child(_career_row("结局",
				CareerContractsScript.ENDING_NAMES.get(String(last.get("ending", "")),
					String(last.get("ending", "")))))


## 授权表：一次买断资格，之后该型号/功能永久可用；钱是解锁费，出发时还要另付整备费。
## 三种状态来自 Progression.node_state：已授权 / 可授权（条件齐且钱够）/ 还差条件。
func _fill_career_permit() -> void:
	var profile = GameState.profile
	_career_body.add_child(_section("授权表 PERMIT", "$%d · 等级 %d / %d" % [
		int(GameState.credits), int(profile.level), int(profile.MAX_LEVEL)]))
	var table := PermitTableScript.new()
	table.unlock_requested.connect(_on_permit_unlock)
	_career_body.add_child(table)
	table.build(profile)


func _on_permit_unlock(node_id: String) -> void:
	if not GameState.profile.unlock(node_id):
		return
	_set_career_tab(CAREER_TAB_PERMIT)


## 新档：只重置生涯进度（种子/合同/情报/结局/账单），钱与等级不动。
func _on_restart_career() -> void:
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.ensure_seed()
	GameState.career.save()
	_set_career_tab(CAREER_TAB_CONTRACT)


## 进基地：真正接单在基地那台 RAVEN 终端的 MAIL 里，这里只负责把人送过去。
func _on_accept_contract() -> void:
	if _joining:
		return
	Net.leave()
	GameState.training_range = false
	LevelBuilder.forced_seed = -1
	get_tree().change_scene_to_file("res://scenes/base_room.tscn")


func _fill_career_data() -> void:
	var shots := GameState.career_stat_int("shots")
	var hits := GameState.career_stat_int("hits")
	var deaths := GameState.career_stat_int("deaths")
	var kd := float(GameState.career_kills) / float(maxi(1, deaths))

	_career_body.add_child(_section("战绩"))
	_career_body.add_child(_career_row("击杀", "%d" % GameState.career_kills))
	_career_body.add_child(_career_row("曜石保安 / 暗影",
		"%d / %d" % [GameState.career_kills_taliban, GameState.career_kills_blackfox]))
	_career_body.add_child(_career_row("指挥官击杀", "%d" % GameState.career_stat_int("boss_kills")))
	_career_body.add_child(_career_row("最远击杀", "%d m" % int(round(GameState.career_best_distance))))
	_career_body.add_child(_career_row("击杀 / 阵亡", "%.2f : 1" % kd))
	_career_body.add_child(_career_row("阵亡", "%d" % deaths))

	_career_body.add_child(_section("射击"))
	_career_body.add_child(_career_row("开火 / 命中", "%d / %d" % [shots, hits]))
	_career_body.add_child(_career_row("命中率", "%.1f%%" % (100.0 * float(hits) / float(maxi(1, shots)))))
	_career_body.add_child(_career_row("爆头", "%d" % GameState.career_stat_int("headshots")))
	_career_body.add_child(_career_row("夜间击杀", "%d" % GameState.career_stat_int("night_kills")))

	_career_body.add_child(_section("任务"))
	_career_body.add_child(_career_row("完成任务", "%d" % GameState.career_missions))
	_career_body.add_child(_career_row("成功撤离", "%d" % GameState.career_stat_int("extractions")))
	_career_body.add_child(_career_row("局内时长", _fmt_duration(GameState.career_stat("playtime"))))

	_career_body.add_child(_section("战术"))
	_career_body.add_child(_career_row("部署物放置", "%d" % GameState.career_stat_int("deployables")))
	_career_body.add_child(_career_row("手持道具使用", "%d" % GameState.career_stat_int("tools")))
	_career_body.add_child(_career_row("医疗物资使用", "%d" % GameState.career_stat_int("medkit")))
	_career_body.add_child(_career_row("爆头率",
		"%.1f%%" % (100.0 * float(GameState.career_stat_int("headshots")) / float(maxi(1, hits)))))

	_career_body.add_child(_section("靶场"))
	_career_body.add_child(_career_row("挑战最高分", "%d" % int(GameState.career_stat("range_best"))))
	_career_body.add_child(_career_row("挑战次数", "%d" % GameState.career_stat_int("range_runs")))
	_career_body.add_child(_career_row("清空每日任务", "%d 天" % GameState.career_stat_int("daily_clears")))

	_career_body.add_child(_section("特殊武器"))
	var per_faction: Dictionary = GameState.special_kill_progress
	_career_body.add_child(_career_row("已缴获", "%d 次" % GameState.career_special_found))
	_career_body.add_child(_career_row("曜石保安计数",
		"%d / %d" % [int(per_faction.get("taliban", 0)), GameState.SPECIAL_DROP_EVERY]))
	_career_body.add_child(_career_row("暗影计数",
		"%d / %d" % [int(per_faction.get("blackfox", 0)), GameState.SPECIAL_DROP_EVERY]))
	if GameState.special_drop_pending:
		_career_body.add_child(_career_row("下一局", "必出特殊武器"))

	_career_body.add_child(_section("枪械使用"))
	var ranking: Array = GameState.career_weapon_ranking(5)
	for entry in ranking:
		var row_data: Dictionary = entry
		_career_body.add_child(_career_row(String(row_data.get("name", "—")),
			"%d" % int(row_data.get("count", 0))))
	var favorite: Dictionary = GameState.career_favorite_weapon()
	_career_body.add_child(_career_row("最常用", String(favorite.get("name", "无"))))
	_career_body.add_child(_career_row("用过的武器", "%d 把" % GameState.career_by_weapon.size()))

	_career_body.add_child(_section("地图"))
	var wins_total := 0
	var maps: Dictionary = GameState.career_maps
	for key in maps.keys():
		var rec: Dictionary = maps[key]
		wins_total += int(rec.get("wins", 0))
		_career_body.add_child(_career_row(String(key),
			"%d 局 / %d 胜" % [int(rec.get("plays", 0)), int(rec.get("wins", 0))]))
	_career_body.add_child(_career_row("合计", "%d 张 / %d 胜" % [maps.size(), wins_total]))


func _fill_career_achievements() -> void:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	var summary := Label.new()
	summary.text = "已解锁 %d / %d" % [Achievements.unlocked_count(), Achievements.total()]
	summary.add_theme_font_size_override("font_size", 15)
	summary.add_theme_color_override("font_color", COLOR_TEXT)
	head.add_child(summary)
	var fill := Control.new()
	fill.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(fill)
	var percent := Label.new()
	percent.text = "%d%%" % int(round(100.0 * float(Achievements.unlocked_count()) / float(maxi(1, Achievements.total()))))
	percent.add_theme_font_size_override("font_size", 15)
	percent.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	head.add_child(percent)
	_career_body.add_child(head)

	for raw_cat in Achievements.CATEGORIES:
		var cat: Dictionary = raw_cat
		var entries := Achievements.entries_of(String(cat.get("id", "")))
		var done := 0
		for raw_entry in entries:
			var entry: Dictionary = raw_entry
			if bool(Achievements.progress(entry).get("unlocked", false)):
				done += 1
		_career_body.add_child(_section(String(cat.get("title", "")), "%d / %d" % [done, entries.size()]))
		for raw_entry in entries:
			_career_body.add_child(_achievement_row(raw_entry))


## 一条成就：名字 + 进度数值 + 2px 进度条 + 一句说明。
## 解锁后名字转白、进度条拉满，未解锁整体压暗——不额外加图标，和别的页面统一。
func _achievement_row(entry: Dictionary) -> VBoxContainer:
	var info := Achievements.progress(entry)
	var unlocked := bool(info.get("unlocked", false))
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 3)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)

	var name_label := Label.new()
	name_label.text = String(entry.get("name", ""))
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_font_size_override("font_size", 15)
	name_label.add_theme_color_override("font_color", COLOR_TEXT if unlocked else COLOR_TEXT_SUB)
	head.add_child(name_label)

	var value_label := Label.new()
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.add_theme_font_size_override("font_size", 13)
	value_label.add_theme_color_override("font_color", COLOR_TEXT if unlocked else COLOR_TEXT_DESC)
	if unlocked:
		value_label.text = "已解锁"
	else:
		value_label.text = "%s / %s" % [_fmt_goal(float(info.get("value", 0.0))),
			_fmt_goal(float(info.get("goal", 1.0)))]
	head.add_child(value_label)
	row.add_child(head)

	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 0)
	bar.custom_minimum_size = Vector2(0, 2)
	var ratio := Achievements.ratio(entry)
	if ratio > 0.0:
		var on := ColorRect.new()
		on.color = COLOR_TEXT if unlocked else COLOR_BORDER
		on.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		on.size_flags_stretch_ratio = maxf(0.001, ratio)
		on.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.add_child(on)
	if ratio < 1.0:
		var off := ColorRect.new()
		off.color = COLOR_LINE
		off.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		off.size_flags_stretch_ratio = maxf(0.001, 1.0 - ratio)
		off.mouse_filter = Control.MOUSE_FILTER_IGNORE
		bar.add_child(off)
	row.add_child(bar)

	var desc := Label.new()
	desc.text = String(entry.get("desc", ""))
	desc.add_theme_font_size_override("font_size", 12)
	desc.add_theme_color_override("font_color", COLOR_TEXT_DESC if unlocked else COLOR_TEXT_OFF)
	row.add_child(desc)
	return row


## 时长按「小时+分钟」显示，超过 100 小时就不再显示分钟。
func _fmt_duration(seconds: float) -> String:
	var total := int(maxf(0.0, seconds))
	var hours := total / 3600
	var minutes := (total % 3600) / 60
	if hours <= 0:
		return "%d 分钟" % minutes
	if hours >= 100:
		return "%d 小时" % hours
	return "%d 小时 %d 分" % [hours, minutes]


## 成就进度数值：整数就不带小数点，命中率这类才保留一位。
func _fmt_goal(value: float) -> String:
	if absf(value - roundf(value)) < 0.05:
		return "%d" % int(roundf(value))
	return "%.1f" % value


func _career_row(title_text: String, value_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)

	var label := Label.new()
	label.text = title_text
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", COLOR_TEXT)
	row.add_child(label)

	var value := Label.new()
	value.text = value_text
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.add_theme_font_size_override("font_size", 15)
	value.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	row.add_child(value)
	return row


## 战役页：4 章顺序解锁，已通关可重玩（重玩无奖励）。
func _build_campaign_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_CAMPAIGN, "战役", "", PAGE_SOLO)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	var done := 0
	var total := 0
	var cursor := 0
	while true:
		var ch: Dictionary = GameState.campaign.chapter_at(cursor)
		if ch.is_empty():
			break
		total += 1
		if GameState.campaign.is_completed(String(ch.get("id", ""))):
			done += 1
		cursor += 1
	content.add_child(_section("进度", "%d / %d" % [done, total]))

	var index := 0
	while true:
		var ch: Dictionary = GameState.campaign.chapter_at(index)
		if ch.is_empty():
			break
		content.add_child(_make_campaign_card(ch))
		index += 1
	return shell


## 剧情页：所有启用 DLC 自带的章节，按包分组显示。
## 原版四章已经不是代码里的常量，而是 dlc/core_campaign 这个数据包。
func _build_story_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_STORY, "剧情", "", PAGE_HOME)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	var done := 0
	var total := 0
	var cursor := 0
	while true:
		var ch: Dictionary = GameState.campaign.chapter_at(cursor)
		if ch.is_empty():
			break
		total += 1
		if GameState.campaign.is_completed(String(ch.get("id", ""))):
			done += 1
		cursor += 1
	content.add_child(_section("进度", "%d / %d" % [done, total]))

	var shown := 0
	for pack: Dictionary in DlcManagerScript.all_packs():
		if not bool(pack.get("enabled", false)):
			continue
		var chapters: Array = pack.get("chapters", [])
		if chapters.is_empty():
			continue
		shown += 1
		var version := String(pack.get("version", ""))
		content.add_child(_section(String(pack.get("name", pack.get("id", ""))), version))
		var desc := String(pack.get("description", ""))
		if desc != "":
			var note := Label.new()
			note.text = desc
			note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			note.add_theme_font_size_override("font_size", 13)
			note.add_theme_color_override("font_color", COLOR_TEXT_DESC)
			content.add_child(note)
		for raw: Variant in chapters:
			if raw is Dictionary:
				content.add_child(_make_campaign_card(raw as Dictionary))
	if shown == 0:
		# 一个带剧情的 DLC 都没启用：留一行提示，别给空白页。
		var empty := Label.new()
		empty.text = "没有已启用的剧情 DLC"
		empty.add_theme_font_size_override("font_size", 14)
		empty.add_theme_color_override("font_color", COLOR_TEXT_OFF)
		content.add_child(empty)
	return shell


func _make_campaign_card(ch: Dictionary) -> Button:
	var id := String(ch.get("id", ""))
	var locked := not GameState.campaign.is_unlocked(id)
	var done := GameState.campaign.is_completed(id)
	var card := Button.new()
	card.name = "Campaign_" + id
	card.custom_minimum_size = Vector2(0, 44)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.focus_mode = Control.FOCUS_NONE
	card.clip_contents = true
	_style_secondary(card)
	card.disabled = locked

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 6)
	margin.add_theme_constant_override("margin_bottom", 6)
	card.add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(row)

	var title := Label.new()
	title.text = "第 %s 章　%s" % [id, String(ch.get("name", ""))]
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 17)
	title.add_theme_color_override("font_color", COLOR_TEXT if not locked else COLOR_TEXT_OFF)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(title)

	var status := Label.new()
	status.custom_minimum_size = Vector2(96, 0)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status.add_theme_font_size_override("font_size", 13)
	status.text = "未解锁" if locked else ("已通关" if done else "开始")
	status.add_theme_color_override("font_color",
			COLOR_TEXT_OFF if locked else (COLOR_TEXT if not done else COLOR_TEXT_SUB))
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(status)

	if not locked:
		card.pressed.connect(_on_campaign_chapter.bind(id))
	return card


## 多人页：建房/加入 + 主机地址 + 房间模式。
func _build_multi_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_MULTI, "多人游戏", "", PAGE_HOME)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]
	# 显示名：写进 settings.cfg，联机时报给主机，房间里其他人看到的就是这个名字。
	content.add_child(_section("身份"))
	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 10)
	content.add_child(name_row)

	var name_label := Label.new()
	name_label.text = "显示名"
	name_label.custom_minimum_size = Vector2(76, 0)
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.add_theme_font_size_override("font_size", 15)
	name_label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	name_row.add_child(name_label)

	_name_edit = LineEdit.new()
	_name_edit.name = "NameEdit"
	_name_edit.text = GameState.player_name
	_name_edit.max_length = GameState.PLAYER_NAME_MAX
	_name_edit.placeholder_text = ""
	_name_edit.custom_minimum_size = Vector2(0, 44)
	_name_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_edit.add_theme_font_size_override("font_size", 15)
	_name_edit.add_theme_color_override("font_color", COLOR_TEXT)
	_name_edit.add_theme_color_override("font_placeholder_color", COLOR_TEXT_OFF)
	_name_edit.add_theme_stylebox_override("normal", _input_style(false))
	_name_edit.add_theme_stylebox_override("focus", _input_style(true))
	# 回车与失焦各提交一次：玩家改完名字直接点"创建房间"时也算改过。
	_name_edit.text_submitted.connect(_on_name_submitted)
	_name_edit.focus_exited.connect(_on_name_focus_exited)
	name_row.add_child(_name_edit)

	content.add_child(_section("联机"))

	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 10)
	content.add_child(action_row)

	var host_btn := _make_button("创建房间")
	host_btn.name = "HostButton"
	host_btn.custom_minimum_size = Vector2(0, 54)
	_style_primary(host_btn)
	host_btn.pressed.connect(_on_host)
	action_row.add_child(host_btn)

	var join_btn := _make_button("加入房间")
	join_btn.name = "JoinButton"
	join_btn.custom_minimum_size = Vector2(0, 54)
	_style_secondary(join_btn)
	join_btn.pressed.connect(_on_join)
	action_row.add_child(join_btn)

	var ip_row := HBoxContainer.new()
	ip_row.add_theme_constant_override("separation", 10)
	content.add_child(ip_row)

	var ip_label := Label.new()
	ip_label.text = "主机地址"
	ip_label.custom_minimum_size = Vector2(76, 0)
	ip_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ip_label.add_theme_font_size_override("font_size", 15)
	ip_label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	ip_row.add_child(ip_label)

	_ip_edit = LineEdit.new()
	_ip_edit.text = "127.0.0.1"
	_ip_edit.placeholder_text = ""
	_ip_edit.custom_minimum_size = Vector2(0, 44)
	_ip_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ip_edit.add_theme_font_size_override("font_size", 15)
	_ip_edit.add_theme_color_override("font_color", COLOR_TEXT)
	_ip_edit.add_theme_color_override("font_placeholder_color", COLOR_TEXT_OFF)
	_ip_edit.add_theme_stylebox_override("normal", _input_style(false))
	_ip_edit.add_theme_stylebox_override("focus", _input_style(true))
	ip_row.add_child(_ip_edit)

	# 模式只影响主机创建的房间；加入房间时以主机下发的模式为准。
	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 10)
	content.add_child(mode_row)

	var mode_label := Label.new()
	mode_label.text = "房间模式"
	mode_label.custom_minimum_size = Vector2(76, 0)
	mode_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	mode_label.add_theme_font_size_override("font_size", 15)
	mode_label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	mode_row.add_child(mode_label)

	for entry in ROOM_MODES:
		var mode_btn := _make_button(String(entry[1]))
		mode_btn.name = "ModeButton_" + String(entry[0])
		mode_btn.custom_minimum_size = Vector2(96, 44)
		mode_btn.set_meta("mode_id", String(entry[0]))
		mode_btn.pressed.connect(_on_mode.bind(String(entry[0])))
		mode_row.add_child(mode_btn)
		_mode_buttons.append(mode_btn)
	_refresh_mode_buttons()
	return shell


## 设置页：画面 / GPU / 音频 / 操作。全部立即生效并写入 settings.cfg。
## 光影选项变多后整页套滚动区，小窗口也放得下。
const SETTINGS_TABS := ["视频", "画面", "音频", "操作"]


## 设置页：先选分类，再看该分类的条目。原来一长条滚到底，
## 玩家想改个音量要先滚过半屏光影开关。
func _build_settings_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_SETTINGS, "设置", "", PAGE_HOME)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 6)
	content.add_child(tab_row)
	_settings_tab_buttons.clear()
	for i in SETTINGS_TABS.size():
		var btn := _make_button(String(SETTINGS_TABS[i]))
		btn.custom_minimum_size = Vector2(0, 36)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.pressed.connect(_on_settings_tab.bind(i))
		tab_row.add_child(btn)
		_settings_tab_buttons.append(btn)

	_settings_scroll = ScrollContainer.new()
	_settings_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_settings_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(_settings_scroll)
	_settings_body = VBoxContainer.new()
	_settings_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_body.add_theme_constant_override("separation", 10)
	_settings_scroll.add_child(_settings_body)

	# 底部「应用」：设置改了就存进 settings.cfg，但显示模式/分辨率这种
	# 会让窗口闪一下的项目，留给玩家点一下再整体生效。
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	content.add_child(footer)
	var apply_btn := _make_button("应用")
	apply_btn.custom_minimum_size = Vector2(160, 40)
	apply_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	_style_primary(apply_btn)
	apply_btn.add_theme_font_size_override("font_size", 15)
	apply_btn.pressed.connect(_on_settings_apply)
	footer.add_child(apply_btn)
	_settings_status = Label.new()
	_settings_status.add_theme_font_size_override("font_size", 12)
	_settings_status.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	_settings_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	footer.add_child(_settings_status)

	_settings_tab = clampi(_settings_tab, 0, SETTINGS_TABS.size() - 1)
	_rebuild_settings_body()
	return shell


## 应用并保存：显示模式/分辨率会闪窗口，所以不随点随生效，统一在这里落地。
func _on_settings_apply() -> void:
	GameState.commit_settings_draft()
	GameState.apply_display_mode()
	Engine.max_fps = 0 if GameState.vsync_enabled else GameState.fps_cap_value()
	GameState._save_video()
	# 应用后重新开始一份草稿，后续改动仍然要点「应用」才落地。
	GameState.begin_settings_draft()
	if _settings_status != null:
		_settings_status.text = "已保存"


## 离开设置页：没点「应用」就回滚到进页面的快照。
func _discard_settings_draft() -> void:
	if not GameState.settings_draft:
		return
	GameState.revert_settings_draft()
	if _settings_status != null:
		_settings_status.text = ""


func _on_settings_tab(index: int) -> void:
	if _settings_tab == index:
		return
	_settings_tab = index
	_rebuild_settings_body()


func _rebuild_settings_body() -> void:
	if _settings_body == null:
		return
	for child in _settings_body.get_children():
		_settings_body.remove_child(child)
		child.queue_free()
	# 旧控件已经摘掉但还没真正释放，数组里留着它们会让下一行刷新碰到 freed instance。
	_display_buttons.clear()
	_quality_buttons.clear()
	_shadow_buttons.clear()
	_gi_buttons.clear()
	_fog_buttons.clear()
	_aa_buttons.clear()
	_vsync_buttons.clear()
	_fps_buttons.clear()
	_ui_scale_buttons.clear()
	_resolution_buttons.clear()
	_lobby_bg_buttons.clear()
	_gpu_info_label = null
	for i in _settings_tab_buttons.size():
		_style_mode_button(_settings_tab_buttons[i], i == _settings_tab)
	match _settings_tab:
		0:
			_build_settings_display()
		1:
			_build_settings_video()
		2:
			_build_settings_audio()
		_:
			_build_settings_input()
	if _settings_scroll != null:
		_settings_scroll.scroll_vertical = 0
	_refresh_graphics_choices()


## 视频：窗口形态 + 分辨率。跟「画面」（画质/光影）分开——
## 一个是"游戏占多大一块屏幕"，一个是"这块屏幕画得多好"。
func _build_settings_display() -> void:
	_settings_body.add_child(_section("窗口"))
	var display_row := _setting_row("显示模式")
	_display_buttons = _setting_choice(display_row, GameState.DISPLAY_LABELS,
			"display_mode", _on_display_mode)
	_settings_body.add_child(display_row)
	_refresh_display_buttons()

	# 分辨率只对窗口化生效；无边框/全屏铺满显示器，靠 stretch=expand 适配不同长宽比。
	var res_row := _setting_row("分辨率")
	_resolution_buttons = _setting_choice(res_row, GameState.RESOLUTION_LABELS,
			"resolution_value", _on_resolution)
	_settings_body.add_child(res_row)
	_refresh_resolution_buttons()

	# 帧率上限——属于"游戏怎么输出"，不是"画得多好"，所以放视频页。
	# 只影响关掉垂直同步时的渲染帧率；开着 vsync 时由屏幕刷新率决定。
	var fps_row := _setting_row("帧率上限")
	_fps_buttons = _setting_choice(fps_row, GameState.FPS_CAP_LABELS, "fps_cap", _on_fps_cap)
	_refresh_fps_buttons()
	_settings_body.add_child(fps_row)

	# 界面大小：只缩放 HUD 与菜单，不动 3D 渲染。
	var ui_row := _setting_row("界面大小")
	_ui_scale_buttons = _setting_choice(ui_row, GameState.UI_SCALE_LABELS, "ui_scale", _on_ui_scale)
	_refresh_ui_scale_buttons()
	_settings_body.add_child(ui_row)


func _build_settings_video() -> void:
	_settings_body.add_child(_section("画面"))

	# 画质档：0 性能 / 1 均衡 / 2 高 / 3 极高。选档会把下面四项光影重置成该档预设。
	var quality_row := _setting_row("画质")
	_quality_buttons = _setting_choice(quality_row, GameState.QUALITY_LABELS,
			"quality_level", _on_quality)
	_refresh_quality_buttons()
	_settings_body.add_child(quality_row)

	var shadow_row := _setting_row("阴影")
	_shadow_buttons = _setting_choice(shadow_row, GameState.SHADOW_LABELS,
			"shadow_value", _on_shadow)
	_settings_body.add_child(shadow_row)
	var gi_row := _setting_row("全局光照")
	_gi_buttons = _setting_choice(gi_row, GameState.GI_LABELS,
			"gi_value", _on_gi)
	_settings_body.add_child(gi_row)
	var fog_row := _setting_row("体积光")
	_fog_buttons = _setting_choice(fog_row, GameState.FOG_LABELS,
			"fog_value", _on_fog)
	_settings_body.add_child(fog_row)
	var aa_row := _setting_row("抗锯齿")
	_aa_buttons = _setting_choice(aa_row, GameState.AA_LABELS,
			"aa_value", _on_aa)
	_settings_body.add_child(aa_row)

	var vsync_row := _setting_row("垂直同步")
	_vsync_buttons = _setting_choice(vsync_row, ["关", "开"],
			"vsync_value", _on_vsync_index)
	_refresh_vsync_buttons()
	_settings_body.add_child(vsync_row)

	# 显卡加速：管的是 Vulkan 后端是否走硬件路径，掉帧排查时常要手动关掉。
	var gpu_row := _setting_row("显卡加速")
	_gpu_accel_buttons = _setting_choice(gpu_row, ["关", "开"],
			"gpu_value", _on_gpu_accel)
	_refresh_gpu_accel_buttons()
	_settings_body.add_child(gpu_row)

	# 提前加载：进主菜单就把四张地图与任务/Boss/训练场要用的着色器编好；
	# 关掉后主菜单立刻可用，但第一次进图会多等一下编译。
	var preload_row := _setting_row("提前加载")
	_preload_buttons = _setting_choice(preload_row, ["关", "开"],
			"preload_value", _on_preload)
	_settings_body.add_child(preload_row)

	# 大厅背景：实景会在菜单后面真跑一局（地图 + AI 小队），显卡吃紧时切回矢量。
	var lobby_bg_row := _setting_row("大厅背景")
	_lobby_bg_buttons = _setting_choice(lobby_bg_row, ["矢量", "实景"],
			"lobby_bg_value", _on_lobby_bg)
	_refresh_lobby_bg_buttons()
	_settings_body.add_child(lobby_bg_row)

	# 显卡型号只留一行信息：排查画面问题时能直接报，不再给"指定显卡/强制重启"这类坑。
	_gpu_info_label = Label.new()
	_gpu_info_label.text = _gpu_line()
	_gpu_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_gpu_info_label.add_theme_font_size_override("font_size", 12)
	_gpu_info_label.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	_settings_body.add_child(_gpu_info_label)


func _build_settings_audio() -> void:
	_settings_body.add_child(_section("音频"))
	_settings_body.add_child(_slider_setting("主音量", 0.0, 100.0, 1.0,
			Sfx.master_volume * 100.0, "%.0f%%", _on_volume))
	_settings_body.add_child(_slider_setting("音乐", 0.0, 100.0, 1.0,
			Sfx.music_volume * 100.0, "%.0f%%", _on_music_volume))
	# 世界音效只压 3D 声源（枪声/脚步/爆炸），界面提示音不受影响。
	_settings_body.add_child(_slider_setting("世界音效", 0.0, 100.0, 1.0,
			Sfx.world_volume * 100.0, "%.0f%%", _on_world_volume))
	_settings_body.add_child(_slider_setting("枪械音效", 0.0, 100.0, 1.0,
			Sfx.gun_volume * 100.0, "%.0f%%", _on_gun_volume))
	# 手柄震动只影响手柄马达，键鼠玩家调它没有任何副作用。
	_settings_body.add_child(_slider_setting("手柄震动", 0.0, 100.0, 1.0,
			GamepadSupport.rumble_scale * 100.0, "%.0f%%", _on_rumble))


func _build_settings_input() -> void:
	_settings_body.add_child(_section("操作"))
	_settings_body.add_child(_slider_setting("鼠标灵敏度", 0.4, 2.5, 0.05,
			GameState.mouse_sens_mult, "%.2fx", _on_sensitivity))
	_settings_body.add_child(_link_button("按键", "按键映射", PAGE_KEYS))



## 页内跳转按钮（按键映射 / 对局设置各用一次）。
func _link_button(row_label: String, button_text: String, page_id: String) -> HBoxContainer:
	var row := _setting_row(row_label)
	var btn := Button.new()
	btn.text = button_text
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 38)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bind_hover(btn, _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
	_set_font_colors(btn, COLOR_TEXT, COLOR_TEXT)
	btn.add_theme_font_size_override("font_size", 15)
	btn.pressed.connect(_show_page.bind(page_id))
	row.add_child(btn)
	return row


func _on_display_mode(index: int) -> void:
	GameState.set_display_mode(index)
	_refresh_display_buttons()


func _refresh_display_buttons() -> void:
	_style_choice(_display_buttons, "display_mode", GameState.display_mode)


## 对局规则：空投数量/价值、两条禁用增援。写进 GameState，开局时被 squad 和
## 重生流程读走，所以这里不需要通知任何人。
func _build_match_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_MATCH, "对局设置", "", PAGE_SETTINGS)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	_build_match_body(content)
	return shell


## 空投与规则的主体。大厅的"对局设置"页和多人部署页共用这一份，
## 免得两处各写一套、改了一边忘另一边。
## show_airdrop=false 时只留规则：合作/对抗局里没有空投，摆出来调了也没反应。
func _build_match_body(parent: VBoxContainer, show_airdrop := true,
		show_ai_rule := true) -> void:
	if show_airdrop:
		parent.add_child(_section("空投"))
		var count_sel := [3, 5, 8].find(clampi(int(GameState.supply_count), 1, 8))
		parent.add_child(_choice_row("每箱件数", ["三件", "五件", "八件"],
				1 if count_sel < 0 else count_sel, _on_supply_count))
		parent.add_child(_choice_row("物资价值", ["低", "中", "高"],
				clampi(int(GameState.supply_value) - 1, 0, 2), _on_supply_value))

	parent.add_child(_section("规则"))
	# 对抗局没有 AI，"禁用 AI 增援"摆出来是死开关；只留玩家增援（一条命制）。
	if show_ai_rule:
		parent.add_child(_toggle_row("禁用 AI 增援", GameState.rule_no_ai_reinforce,
				_on_no_ai_reinforce))
	parent.add_child(_toggle_row("禁用玩家增援", GameState.rule_no_player_reinforce,
			_on_no_player_reinforce))


## 当前房间模式：联机时以主机下发为准（客户端本地没有模式选择），否则看建房选择。
func _room_mode() -> String:
	if Net.online():
		return Net.game_mode
	return _game_mode


## 多人部署页：建房/连上后停在这里，等所有客户端就绪，主机点"开始行动"才开打。
## 后加入的客户端由 Net 补发开局，直接跳过这一页进战场。
func _build_room_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_ROOM, "部署", "", PAGE_MULTI)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	content.add_child(_section("队伍"))
	_room_list = VBoxContainer.new()
	_room_list.add_theme_constant_override("separation", 6)
	content.add_child(_room_list)

	# 空投只在死亡竞赛生效；AI 增援只在有 AI 的局里才有意义。
	var mode := _room_mode()
	_build_match_body(content, mode == "deathmatch", mode != "pvp")

	# 客户端看到的"准备"，主机看到的"开始行动"。两边都准备齐了主机才能开。
	_room_ready_btn = Button.new()
	_room_ready_btn.text = "准备"
	_room_ready_btn.focus_mode = Control.FOCUS_NONE
	_room_ready_btn.custom_minimum_size = Vector2(0, 58)
	_room_ready_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_secondary(_room_ready_btn)
	_room_ready_btn.pressed.connect(_on_room_ready)
	content.add_child(_room_ready_btn)

	_room_start = Button.new()
	_room_start.text = "开始行动"
	_room_start.focus_mode = Control.FOCUS_NONE
	_room_start.custom_minimum_size = Vector2(0, 58)
	_room_start.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_style_primary(_room_start)
	_room_start.pressed.connect(_on_room_start)
	content.add_child(_room_start)
	return shell


## 每 0.4 秒刷一次队伍。客户端没就绪时主机不能开局，这就是"两人都到位才开"。
func _refresh_room() -> void:
	if _room_list == null or _current_page != PAGE_ROOM:
		return
	for child in _room_list.get_children():
		_room_list.remove_child(child)
		child.queue_free()
	var members: Array = Net.room_members()
	var ready_list: Array = Net.deploy_ready
	var all_ready := true
	var me := multiplayer.get_unique_id()
	for raw_id in members:
		var id := int(raw_id)
		var text := Net.display_name_for(id)
		if id == 1:
			text += "（主机）"
		if id == me and id != 1:
			text += "（你）"
		if ready_list.has(id):
			text += "（已准备）"
		else:
			text += "（未准备）"
			all_ready = false
		var row := Label.new()
		row.text = text
		row.add_theme_font_size_override("font_size", 15)
		row.add_theme_color_override("font_color", COLOR_TEXT)
		_room_list.add_child(row)
	if _room_start != null:
		_room_start.visible = multiplayer.is_server()
		_room_start.disabled = not all_ready
	if _room_ready_btn != null:
		# 房主不显示"准备"：Net.host() 开局时已把房主算作已准备，
		# "开始行动"就是房主的态度，避免房主要先按准备再按开始。
		_room_ready_btn.visible = not multiplayer.is_server()
		_room_ready_btn.disabled = ready_list.has(me)


func _start_room_timer() -> void:
	if _room_timer != null:
		return
	_room_timer = Timer.new()
	_room_timer.wait_time = 0.4
	_room_timer.timeout.connect(_refresh_room)
	add_child(_room_timer)
	_room_timer.start()
	_refresh_room()


func _on_room_start() -> void:
	if not multiplayer.is_server():
		return
	_room_start.disabled = true
	Net.begin_match()


func _on_room_ready() -> void:
	_room_ready_btn.disabled = true
	Net.set_deploy_ready()


## 改显示名：立即写本地配置，联机时顺带同步给房间里其他人。
func _commit_player_name(raw: String) -> void:
	var clean := GameState.sanitize_player_name(raw)
	Net.set_player_name(clean)
	if _name_edit != null and _name_edit.text != clean:
		_name_edit.text = clean
	_refresh_room()


func _on_name_submitted(text: String) -> void:
	_commit_player_name(text)


func _on_name_focus_exited() -> void:
	_commit_player_name(_name_edit.text if _name_edit != null else "")


## 主机广播开局后两端都会走到这里。
func _enter_mission() -> void:
	if not is_inside_tree():
		return
	# 还在握手时收到开局（中途加入的人会先收到种子、紧接着收到开局）：
	# 这里直接切场景会把 _wait_for_seed 那个协程连同大厅一起释放，握手结果就丢了，
	# 表现就是"点了加入、连上了，但一直没有进游戏"。先记下来，等握手完成再进。
	if _joining:
		_mission_pending = true
		return
	_enter_mission_now()


func _enter_mission_now() -> void:
	if not is_inside_tree():
		return
	# 联机对局的模式由 Net.game_mode 决定，清掉单机残留即可。
	GameState.session_mode = "coop"
	# 先盖一层遮罩再换场景：释放大厅（连同菜单后面那局实景世界）与实例化
	# main.tscn 都在这一帧里，实测一秒多。没有遮罩的话玩家看到的是菜单卡住。
	# main 那边有自己的遮罩，两边接得上，玩家只看到一张连续的过渡图。
	var cover: CanvasLayer = load("res://scripts/ui/enter_overlay.gd").new()
	cover.name = "EnterCover"
	add_child(cover)
	if cover.has_method("set_progress"):
		cover.set_progress(0.02, "正在部署战场…")
	if DisplayServer.get_name() != "headless":
		await RenderingServer.frame_post_draw
	get_tree().change_scene_to_file("res://scenes/main.tscn")


## 一行单选：标签 + 若干互斥按钮。
func _choice_row(label_text: String, options: Array, selected: int,
		on_pick: Callable) -> HBoxContainer:
	var row := _setting_row(label_text)
	var group := ButtonGroup.new()
	for i in options.size():
		var btn := Button.new()
		btn.text = String(options[i])
		btn.toggle_mode = true
		btn.button_group = group
		btn.button_pressed = i == selected
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(0, 38)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_bind_hover(btn, _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
		_set_font_colors(btn, COLOR_TEXT, COLOR_TEXT)
		btn.add_theme_font_size_override("font_size", 15)
		_style_toggle(btn)
		btn.pressed.connect(on_pick.bind(i))
		row.add_child(btn)
	return row


## 单选/开关按钮的选中态：琥珀描边 + 琥珀字 + 略亮的底。
## 不用整块琥珀填充：一屏十几个选项时，满屏亮块会盖过真正的主操作按钮。
func _style_toggle(btn: Button) -> void:
	btn.add_theme_stylebox_override("pressed",
			_make_style(COLOR_ACCENT_DIM, COLOR_ACCENT, 0, 1))
	btn.add_theme_color_override("font_pressed_color", COLOR_ACCENT_HOVER)
	btn.add_theme_color_override("font_hover_pressed_color", COLOR_ACCENT_HOVER)


## 一行开关：关 / 开。
func _toggle_row(label_text: String, enabled: bool, on_toggle: Callable) -> HBoxContainer:
	var row := _setting_row(label_text)
	var group := ButtonGroup.new()
	for i in 2:
		var value := i == 1
		var btn := Button.new()
		btn.text = "开" if value else "关"
		btn.toggle_mode = true
		btn.button_group = group
		btn.button_pressed = value == enabled
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(0, 38)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_bind_hover(btn, _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
		_set_font_colors(btn, COLOR_TEXT, COLOR_TEXT)
		btn.add_theme_font_size_override("font_size", 15)
		_style_toggle(btn)
		btn.pressed.connect(on_toggle.bind(value))
		row.add_child(btn)
	return row


func _on_supply_count(index: int) -> void:
	GameState.supply_count = [3, 5, 8][clampi(index, 0, 2)]


func _on_supply_value(index: int) -> void:
	GameState.supply_value = clampi(index + 1, 1, 3)


func _on_no_ai_reinforce(on: bool) -> void:
	GameState.rule_no_ai_reinforce = on


func _on_no_player_reinforce(on: bool) -> void:
	GameState.rule_no_player_reinforce = on


## 一行设置：左边固定宽度的名字，右边留给控件。
func _setting_row(label_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)

	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(96, 0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	row.add_child(label)
	return row


## 滑块设置：名字 + 拉条 + 右侧实时数值。
func _slider_setting(label_text: String, min_value: float, max_value: float,
		step: float, current: float, fmt: String, on_change: Callable) -> HBoxContainer:
	var row := _setting_row(label_text)

	var slider := HSlider.new()
	slider.name = "Slider_" + label_text
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = current
	slider.custom_minimum_size = Vector2(0, 24)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)

	var value := Label.new()
	value.custom_minimum_size = Vector2(62, 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.add_theme_font_size_override("font_size", 13)
	value.add_theme_color_override("font_color", COLOR_TEXT)
	value.text = fmt % slider.value
	row.add_child(value)

	slider.value_changed.connect(func(v: float) -> void:
		value.text = fmt % v
		on_change.call(v))
	return row


func _build_daily_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_DAILY, "每日任务", "", PAGE_SOLO)
	var content: VBoxContainer = parts[1]

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 18)
	content.add_child(head)
	_daily_level_label = _stat_label("等级 %d" % int(GameState.profile.level))
	head.add_child(_daily_level_label)
	_daily_xp_label = _stat_label("经验 %d / %d" % [
		int(GameState.profile.xp), int(GameState.profile.xp_to_next())])
	head.add_child(_daily_xp_label)
	# 货币统一成美金：信用点旧名不再出现在界面上。
	_daily_credits_label = _stat_label("$%d" % int(GameState.credits))
	head.add_child(_daily_credits_label)

	var tree_btn := _make_button("升级树")
	tree_btn.name = "UpgradeTreeButton"
	tree_btn.custom_minimum_size = Vector2(0, 48)
	_style_primary(tree_btn)
	tree_btn.pressed.connect(_show_page.bind(PAGE_TREE))
	content.add_child(tree_btn)

	content.add_child(_section("今日"))
	for task: Dictionary in GameState.daily.tasks:
		content.add_child(_task_row(task))

	return parts[0]


## 每日任务页头部的等级 / 经验 / 美金按实时存档刷新（升级扣费后返回这一页不会停在旧数字）。
func _refresh_daily_header() -> void:
	if _daily_level_label != null:
		_daily_level_label.text = "等级 %d" % int(GameState.profile.level)
	if _daily_xp_label != null:
		_daily_xp_label.text = "经验 %d / %d" % [
			int(GameState.profile.xp), int(GameState.profile.xp_to_next())]
	if _daily_credits_label != null:
		_daily_credits_label.text = "$%d" % int(GameState.credits)


func _stat_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	return label


## 一条任务：名字 + 进度条 + 奖励。完成的整行转亮，扫一眼就知道哪条结了。
func _task_row(task: Dictionary) -> Control:
	var done := bool(task["done"])
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_STOP

	var title := Label.new()
	title.text = String(task["name"])
	title.custom_minimum_size = Vector2(150, 0)
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", COLOR_TEXT if done else COLOR_TEXT_SUB)
	row.add_child(title)

	var bar := ProgressBar.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.max_value = float(task["target"])
	bar.value = float(task["progress"])
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 6)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_theme_stylebox_override("background", _make_style(COLOR_SURFACE_HI, COLOR_BORDER, 0, 1))
	bar.add_theme_stylebox_override("fill", _make_style(COLOR_ACCENT, COLOR_ACCENT, 0, 0))
	row.add_child(bar)

	var count := Label.new()
	count.text = "%d/%d %s" % [int(task["progress"]), int(task["target"]), String(task["unit"])]
	count.custom_minimum_size = Vector2(112, 0)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count.add_theme_font_size_override("font_size", 13)
	count.add_theme_color_override("font_color", COLOR_TEXT if done else COLOR_TEXT_SUB)
	row.add_child(count)

	var reward := Label.new()
	var text := "$%d · %d 经验" % [
		int(GameState.daily.reward_credits(task)), int(GameState.daily.reward_xp(task))]
	var mod := String(task["modifier_name"])
	if mod != "":
		text = mod + "  " + text
	reward.text = text
	reward.custom_minimum_size = Vector2(180, 0)
	reward.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	reward.add_theme_font_size_override("font_size", 13)
	reward.add_theme_color_override("font_color", COLOR_TEXT if done else COLOR_TEXT_DESC)
	row.add_child(reward)
	return row


# ---------------------------------------------------------------- 升级树（思维导图）

## 思维导图布局：根在左、前置链往右长，每条支线各占一条横向带。
## 位置全部按 needs 现算，不写死坐标——以后加节点、改前置，图自己会重新排。
const TREE_ROOT_W := 172.0
const TREE_ROOT_H := 104.0
const TREE_ROOT_X := 8.0
const TREE_CAT_X := 200.0
const TREE_CAT_W := 112.0
const TREE_CAT_H := 34.0
const TREE_ITEM_X := 328.0
const TREE_NODE_W := 158.0
const TREE_NODE_H := 42.0
const TREE_COL_STEP := 180.0
const TREE_ROW_STEP := 56.0
const TREE_BAND_GAP := 24.0

## 支线顺序与显示名。kind 对应 Progression.NODES 里的 kind。
const TREE_BRANCHES := [
	["weapon", "武器"],
	["attachment", "瞄具与配件"],
	["consumable", "医疗与消耗品"],
	["carrier", "护甲载体"],
	["plate", "插板"],
	["helmet", "头盔"],
	["mask", "面罩"],
	["headset", "战术耳机"],
	["rig", "胸挂"],
	["device", "夜视与光学设备"],
	["support", "支援标记弹"],
	["equipment", "手持道具"],
	["deployable", "部署物"],
]

var _tree_canvas: Control = null
var _daily_level_label: Label = null
var _daily_xp_label: Label = null
var _daily_credits_label: Label = null
var _tree_points: Label = null
var _tree_root_points: Label = null
var _tree_nodes: Dictionary = {}
var _tree_links: Array = []
var _tree_width := 0.0
## 每条支线的分类标签中心 y：用来画主干母线（根 → 母线 → 各条支线）。
var _tree_branch_centers: Array = []


## 升级树自己占满整屏：思维导图横向要长，挤在左栏里只能左右拖着看。
## 它是 _pages 里唯一不在左栏的页面，靠 _add_overlay_page 挂到大厅根节点上。
func _build_tree_page() -> Control:
	var page := Control.new()
	page.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	page.mouse_filter = Control.MOUSE_FILTER_STOP
	var bg := ColorRect.new()
	bg.color = COLOR_BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	page.add_child(bg)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 64)
	margin.add_theme_constant_override("margin_right", 64)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 32)
	page.add_child(margin)
	var parts := _build_page_shell(PAGE_TREE, "升级树", "", PAGE_DAILY)
	# 返回目标记在外层整屏页上（_go_back 读的是 _pages[PAGE_TREE] 的元数据）。
	page.set_meta("back_to", PAGE_DAILY)
	margin.add_child(parts[0])
	var content: VBoxContainer = parts[1]

	# 顶栏只放技能点与等级。
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 18)
	content.add_child(bar)
	_tree_points = Label.new()
	_tree_points.name = "TreePoints"
	_tree_points.add_theme_font_size_override("font_size", 14)
	_tree_points.add_theme_color_override("font_color", COLOR_TEXT)
	bar.add_child(_tree_points)

	var scroll := ScrollContainer.new()
	scroll.name = "TreeScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	content.add_child(scroll)

	var canvas := Control.new()
	canvas.name = "TreeCanvas"
	canvas.custom_minimum_size = Vector2(1200.0, 900.0)
	canvas.draw.connect(_draw_tree_links.bind(canvas))
	scroll.add_child(canvas)
	_tree_canvas = canvas

	_build_tree_graph()
	_refresh_tree_graph()
	return page


## 一次性把根、每条支线、所有节点摆好，并把连线端点记下来。
func _build_tree_graph() -> void:
	_tree_nodes.clear()
	_tree_links.clear()
	_tree_branch_centers.clear()
	_tree_width = 0.0
	for child in _tree_canvas.get_children():
		child.free()

	var y := 18.0
	for branch in TREE_BRANCHES:
		y = _build_tree_branch(String(branch[0]), String(branch[1]), y)
	var total_h := maxf(y + 18.0, 420.0)

	# 根节点竖向居中在整张图的左缘。
	var root_y := total_h * 0.5 - TREE_ROOT_H * 0.5
	_build_tree_root(Vector2(TREE_ROOT_X, root_y))
	_build_tree_spine(root_y + TREE_ROOT_H * 0.5)

	_tree_canvas.custom_minimum_size = Vector2(maxf(_tree_width + 40.0, 980.0), total_h)


## 主干母线：根 → 一条竖线 → 各条支线的分类标签。
## 每条支线各自画一条从根出发的曲线会叠成一团，母线只有一条竖线，读起来是一棵树。
func _build_tree_spine(root_cy: float) -> void:
	if _tree_branch_centers.is_empty():
		return
	var min_y := root_cy
	var max_y := root_cy
	for cy in _tree_branch_centers:
		min_y = minf(min_y, float(cy))
		max_y = maxf(max_y, float(cy))
	var bus_x := TREE_CAT_X - 28.0
	_tree_links.append({
		"from": Vector2(TREE_ROOT_X + TREE_ROOT_W, root_cy),
		"to": Vector2(bus_x, root_cy),
		"child": "",
	})
	_tree_links.append({
		"from": Vector2(bus_x, min_y),
		"to": Vector2(bus_x, max_y),
		"child": "",
	})
	for cy in _tree_branch_centers:
		_tree_links.append({
			"from": Vector2(bus_x, float(cy)),
			"to": Vector2(TREE_CAT_X, float(cy)),
			"child": "",
		})


## 摆一条支线：按 chain_depth 分列（层数 = 列），同列的节点往下排。
## 返回这条支线下方可用的 y，下一条支线接着往下走。
func _build_tree_branch(kind: String, title_text: String, top: float) -> float:
	var by_depth: Dictionary = {}
	var order: Dictionary = {}
	var index := 0
	for n: Dictionary in GameState.profile.NODES:
		if String(n.get("kind", "")) != kind:
			continue
		var d: int = int(GameState.profile.chain_depth(String(n["id"])))
		if not by_depth.has(d):
			by_depth[d] = []
		(by_depth[d] as Array).append(n)
		order[String(n["id"])] = index
		index += 1

	# 行号：同一列里按"父节点落在第几行"排，父在上子也在上。
	# 这样每个分支基本是一条横线，不会两条链的连线来回交叉。
	var row_of: Dictionary = {}
	var depth_keys: Array = by_depth.keys()
	depth_keys.sort()
	for d in depth_keys:
		var items: Array = by_depth[d]
		items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var ra := int(row_of.get(String(a.get("needs", "")), -1))
			var rb := int(row_of.get(String(b.get("needs", "")), -1))
			if ra != rb:
				return ra < rb
			return int(order[String(a["id"])]) < int(order[String(b["id"])]))
		for i in items.size():
			row_of[String((items[i] as Dictionary)["id"])] = i

	var max_rows := 1
	for d in depth_keys:
		max_rows = maxi(max_rows, (by_depth[d] as Array).size())
	var band_h := maxf(float(max_rows) * TREE_ROW_STEP, TREE_CAT_H + 12.0)
	var cat_y := top + band_h * 0.5 - TREE_CAT_H * 0.5

	var cat := _make_tree_category("cat_" + kind, title_text)
	cat.position = Vector2(TREE_CAT_X, cat_y)
	cat.size = Vector2(TREE_CAT_W, TREE_CAT_H)
	_tree_canvas.add_child(cat)
	_tree_nodes["cat_" + kind] = cat
	_tree_branch_centers.append(cat_y + TREE_CAT_H * 0.5)

	for d in depth_keys:
		var items: Array = by_depth[d]
		for n: Dictionary in items:
			var node_id := String(n["id"])
			var btn := _make_tree_node(n)
			var x: float = TREE_ITEM_X + float(d) * TREE_COL_STEP
			var py: float = top + float(row_of[node_id]) * TREE_ROW_STEP
			btn.position = Vector2(x, py)
			btn.size = Vector2(TREE_NODE_W, TREE_NODE_H)
			_tree_canvas.add_child(btn)
			_tree_nodes[node_id] = btn
			_tree_width = maxf(_tree_width, x + TREE_NODE_W)

			# 连线：有前置就连前置，没前置就连到本支线的分类节点。
			var need := String(n.get("needs", ""))
			var from_pos := Vector2(TREE_CAT_X + TREE_CAT_W, cat_y + TREE_CAT_H * 0.5)
			if need != "" and _tree_nodes.has(need):
				var parent: Control = _tree_nodes[need]
				from_pos = Vector2(parent.position.x + parent.size.x,
						parent.position.y + parent.size.y * 0.5)
			_tree_links.append({
				"from": from_pos,
				"to": Vector2(x, py + TREE_NODE_H * 0.5),
				"child": node_id,
			})
	return top + band_h + TREE_BAND_GAP


func _build_tree_root(pos: Vector2) -> void:
	var panel := PanelContainer.new()
	panel.name = "TreeRoot"
	panel.position = pos
	panel.size = Vector2(TREE_ROOT_W, TREE_ROOT_H)
	panel.custom_minimum_size = Vector2(TREE_ROOT_W, TREE_ROOT_H)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel", _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
	_tree_canvas.add_child(panel)

	var pad := MarginContainer.new()
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_theme_constant_override("margin_left", 16)
	pad.add_theme_constant_override("margin_right", 14)
	pad.add_theme_constant_override("margin_top", 12)
	pad.add_theme_constant_override("margin_bottom", 12)
	panel.add_child(pad)

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 6)
	pad.add_child(box)

	var title := Label.new()
	title.text = "升级树"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", COLOR_TEXT)
	box.add_child(title)

	_tree_root_points = Label.new()
	_tree_root_points.add_theme_font_size_override("font_size", 13)
	_tree_root_points.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	_tree_root_points.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_tree_root_points)


func _make_tree_category(cat_name: String, title_text: String) -> Control:
	var box := HBoxContainer.new()
	box.name = cat_name
	box.add_theme_constant_override("separation", 8)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar := ColorRect.new()
	bar.color = COLOR_RULE
	bar.custom_minimum_size = Vector2(2, 0)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(bar)
	var label := Label.new()
	label.text = title_text
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(label)
	return box


func _make_tree_node(n: Dictionary) -> Button:
	var btn := Button.new()
	btn.name = "Node_" + String(n["id"])
	btn.focus_mode = Control.FOCUS_NONE
	btn.clip_text = true
	btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.add_theme_font_size_override("font_size", 13)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.set_meta("node_id", String(n["id"]))
	btn.pressed.connect(_on_unlock_node.bind(btn, n))
	return btn


## 节点样式：思维导图里的节点比列表按钮窄，左右内边距收到 8px。
func _tree_node_style(bg: Color, border: Color, border_width: int = 1) -> StyleBoxFlat:
	var style := _make_style(bg, border, 0, border_width)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	return style


## 刷新所有节点的文案与三种状态（已解锁 / 可点 / 前置未满足），并重画连线。
func _refresh_tree_graph() -> void:
	var profile = GameState.profile
	var summary := "$%d · 等级 %d / %d" % [
		int(GameState.credits), int(profile.level), int(profile.MAX_LEVEL)]
	if _tree_points != null:
		_tree_points.text = summary
	if _tree_root_points != null:
		_tree_root_points.text = summary

	for id in _tree_nodes:
		var key := String(id)
		if key.begins_with("cat_"):
			continue
		var btn: Button = _tree_nodes[key]
		var n: Dictionary = profile.node_def(key)
		if n.is_empty():
			continue
		var node_name := String(n.get("name", key))
		# 代价按美金显示：树里已经没有技能点这一层货币了。
		var cost := profile.node_price(key)
		var gate := ""
		if int(n.get("level", 1)) > 1:
			gate = "Lv%d" % int(n.get("level", 1))
		elif String(n.get("quest", "")) != "":
			gate = "任务"
		if profile.has(key):
			btn.text = "✓ " + node_name
			btn.disabled = true
			var done := _tree_node_style(COLOR_SELECTED, COLOR_ACCENT)
			for state in ["normal", "hover", "pressed", "disabled"]:
				btn.add_theme_stylebox_override(state, done)
			_set_font_colors(btn, COLOR_TEXT_DARK, COLOR_TEXT_DARK)
			btn.add_theme_color_override("font_disabled_color", COLOR_TEXT_DARK)
			continue

		var text := "%s · $%d" % [node_name, cost]
		if gate != "":
			text += " " + gate
		btn.text = text
		if profile.can_unlock(key):
			btn.disabled = false
			_bind_hover(btn, _tree_node_style(COLOR_SURFACE_CARD, COLOR_BORDER))
			_set_font_colors(btn, COLOR_TEXT, COLOR_TEXT)
		else:
			btn.disabled = true
			var locked := _tree_node_style(COLOR_SURFACE_HI, COLOR_LINE)
			for state in ["normal", "hover", "pressed", "disabled"]:
				btn.add_theme_stylebox_override(state, locked)
			_set_font_colors(btn, COLOR_TEXT_OFF, COLOR_TEXT_OFF)
			btn.add_theme_color_override("font_disabled_color", COLOR_TEXT_OFF)

	_tree_canvas.queue_redraw()


## 连线画在 canvas 的 draw 信号里：三次贝塞尔，颜色跟着子节点状态走。
func _draw_tree_links(canvas: Control) -> void:
	var profile = GameState.profile
	for link: Dictionary in _tree_links:
		var from: Vector2 = link["from"]
		var to: Vector2 = link["to"]
		var child := String(link.get("child", ""))
		var color := COLOR_LINE
		if child == "":
			# 根 → 支线的主干：比节点连线更实，一眼能顺着读完所有支线。
			color = COLOR_TEXT_SUB
		elif profile.has(child):
			color = COLOR_ACCENT
		elif profile.can_unlock(child):
			color = COLOR_TEXT_SUB
		var width := 2.5 if child == "" else 2.0
		# 母线的竖段和横向短接头走直线，套贝塞尔会鼓成一个圈。
		if absf(to.x - from.x) < 0.5 or absf(to.y - from.y) < 0.5:
			canvas.draw_line(from, to, color, width, true)
		else:
			var dx := clampf((to.x - from.x) * 0.55, 10.0, 64.0)
			var points := PackedVector2Array()
			for i in 17:
				var t := float(i) / 16.0
				points.append(_curve_point(from, from + Vector2(dx, 0.0),
						to - Vector2(dx, 0.0), to, t))
			canvas.draw_polyline(points, color, width, true)
		canvas.draw_circle(to, 3.0 if child == "" else 2.5, color)


func _curve_point(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	return p0 * (u * u * u) + p1 * (3.0 * u * u * t) + p2 * (3.0 * u * t * t) + p3 * (t * t * t)


func _on_unlock_node(_btn: Button, node: Dictionary) -> void:
	if not GameState.profile.unlock(String(node["id"])):
		return
	# 解锁会扣美金、也会让后继节点变成可点，整张图重刷一遍最省事；
	# 每日任务页头部的等级/经验/美金同步刷新，返回时看到的是实时余额。
	_refresh_tree_graph()
	_refresh_daily_header()

func _build_keys_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_KEYS, "按键映射", "", PAGE_SETTINGS)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	var scroll := ScrollContainer.new()
	scroll.name = "KeysScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)

	var list := VBoxContainer.new()
	list.name = "KeysList"
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 4)
	scroll.add_child(list)

	for action in _bindable_actions():
		list.add_child(_make_key_row(action))
	return shell


## 列 InputMap 里除 ui_* 之外的全部动作：以后加新动作界面自动多一行。
func _bindable_actions() -> Array[String]:
	var actions: Array[String] = []
	for action in InputMap.get_actions():
		var action_name := String(action)
		if action_name.begins_with("ui_"):
			continue
		actions.append(action_name)
	actions.sort()
	return actions


func _make_key_row(action: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)

	var label := Label.new()
	label.text = String(ACTION_LABELS.get(action, action))
	label.custom_minimum_size = Vector2(150, 0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	row.add_child(label)

	# 名字和按键紧挨着排（中间不放弹性空白），整列读起来是一张两列的表：
	# 左边动作名、右边就是它的键，视线不用横跨半屏去对。
	var key_btn := Button.new()
	key_btn.name = "Key_" + action
	key_btn.text = _key_text(action)
	key_btn.focus_mode = Control.FOCUS_NONE
	key_btn.custom_minimum_size = Vector2(128, 34)
	key_btn.set_meta("action", action)
	_bind_hover(key_btn, _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
	_set_font_colors(key_btn, COLOR_TEXT, COLOR_TEXT)
	key_btn.add_theme_font_size_override("font_size", 14)
	key_btn.pressed.connect(_start_rebind.bind(action, key_btn))
	row.add_child(key_btn)
	return row


## 一个动作可能绑了多个键，这里只显示第一个——够用，也不会误导。
func _key_text(action: String) -> String:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey:
			var key := event as InputEventKey
			var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
			return OS.get_keycode_string(code)
		if event is InputEventMouseButton:
			return "鼠标 %d" % (event as InputEventMouseButton).button_index
	return "未绑定"


func _start_rebind(action: String, button: Button) -> void:
	if _rebinding != "":
		_cancel_rebind()
	_rebinding = action
	_rebind_button = button
	button.text = "按新键"
	button.add_theme_color_override("font_color", COLOR_TEXT)


func _cancel_rebind() -> void:
	if _rebind_button != null and is_instance_valid(_rebind_button):
		_rebind_button.text = _key_text(_rebinding)
		_rebind_button.add_theme_color_override("font_color", COLOR_TEXT)
	_rebinding = ""
	_rebind_button = null


## 改键必须拦在 _input：Godot 里 W 就是前进，如果让它先流到玩家逻辑，
## 按 W 会边改键边往前走。
func _input(event: InputEvent) -> void:
	if _rebinding == "":
		return
	if event is InputEventKey:
		var key := event as InputEventKey
		if not key.pressed or key.echo:
			return
		if key.keycode == KEY_ESCAPE:
			_cancel_rebind()
		else:
			_bind_event(_rebinding, _make_key_event(key))
			_cancel_rebind()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton:
		var mouse_button := event as InputEventMouseButton
		if not mouse_button.pressed:
			return
		_bind_event(_rebinding, _make_mouse_event(mouse_button))
		_cancel_rebind()
		get_viewport().set_input_as_handled()


func _make_key_event(source: InputEventKey) -> InputEventKey:
	var event := InputEventKey.new()
	# 用物理键位：换键盘布局不会把 WASD 变成另一组键。
	event.physical_keycode = source.physical_keycode
	if event.physical_keycode == 0:
		event.keycode = source.keycode
	return event


func _make_mouse_event(source: InputEventMouseButton) -> InputEventMouseButton:
	var event := InputEventMouseButton.new()
	event.button_index = source.button_index
	return event


## 绑定时先把同一个键从别的动作上摘掉，否则一个键会同时触发两个动作。
func _bind_event(action: String, event: InputEvent) -> void:
	for other in InputMap.get_actions():
		var other_name := String(other)
		if other_name == action or other_name.begins_with("ui_"):
			continue
		for existing in InputMap.action_get_events(other_name):
			if existing.is_match(event):
				InputMap.action_erase_event(other_name, existing)
	InputMap.action_erase_events(action)
	InputMap.action_add_event(action, event)
	# 存盘：重启后 load_bindings() 会把它盖回 InputMap。
	var encoded := ""
	if event is InputEventKey:
		var key := event as InputEventKey
		var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
		encoded = "key:%d" % code
	elif event is InputEventMouseButton:
		encoded = "mouse:%d" % (event as InputEventMouseButton).button_index
	if encoded != "":
		GameState.save_binding(action, encoded)
	# 冲突处理会把同一个键从别的动作上摘掉，那一行的文字也得跟着变，
	# 否则界面上会同时显示两个动作用同一个键。
	_refresh_key_buttons()


func _refresh_key_buttons() -> void:
	for node in _page_holder.find_children("Key_*", "Button", true, false):
		var button := node as Button
		var action := String(button.get_meta("action", ""))
		if action != "":
			button.text = _key_text(action)


## 拖动时只改内存值：每帧写一次 settings.cfg 是纯浪费 IO，
## 真正的落盘放在离开大厅时（_exit_tree）。
func _on_sensitivity(value: float) -> void:
	GameState.mouse_sens_mult = value


func _exit_tree() -> void:
	GameState.set_mouse_sens(GameState.mouse_sens_mult)
	GameState.set_fov(GameState.fov_setting)


## 一组互斥按钮：meta 记选项值，样式复用大厅的 mode button。
## 行由调用方创建（_setting_row），这里只往行里塞按钮，返回值供刷新用。
func _setting_choice(row: HBoxContainer, labels: Array, meta_key: String,
		on_pick: Callable) -> Array[Button]:
	# 流式容器：分辨率 7 档这种在窄窗口里自动换行，按钮居中不被压扁。
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.alignment = FlowContainer.ALIGNMENT_CENTER
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 4)
	row.add_child(flow)
	var buttons: Array[Button] = []
	for i in labels.size():
		var btn := _make_button(String(labels[i]))
		btn.custom_minimum_size = Vector2(96, 34)
		btn.set_meta(meta_key, i)
		btn.pressed.connect(func() -> void: on_pick.call(i))
		flow.add_child(btn)
		buttons.append(btn)
	return buttons


## 显卡一行：型号 + 加速开关状态。点了按钮没有这行反馈的话，
## 玩家会以为"按了没反应"——实际上 SDFGI 那些只在进图后才看得出来。
func _gpu_line() -> String:
	return "显卡：%s　加速：%s" % [_gpu_text(), "开" if GameState.gpu_accel else "关"]


func _gpu_text() -> String:
	var gpu := get_node_or_null("/root/GpuBoot")
	if gpu != null and gpu.has_method("describe"):
		return String(gpu.describe())
	return "%s（Vulkan %s）" % [GameState.gpu_adapter, GameState.gpu_api]


func _on_vsync_index(choice: int) -> void:
	GameState.set_vsync(choice == 1)
	_refresh_vsync_buttons()


func _on_lobby_bg(index: int) -> void:
	GameState.set_lobby_live_bg(index == 1)
	_apply_lobby_bg()
	_refresh_lobby_bg_buttons()


func _refresh_lobby_bg_buttons() -> void:
	for btn in _lobby_bg_buttons:
		_style_mode_button(btn, int(btn.get_meta("lobby_bg_value")) == int(GameState.lobby_live_bg))


func _on_preload(index: int) -> void:
	GameState.set_graphics_option("preload", index == 1)
	_refresh_graphics_choices()


func _on_resolution(index: int) -> void:
	GameState.set_resolution(index)
	_refresh_resolution_buttons()


func _refresh_resolution_buttons() -> void:
	for btn in _resolution_buttons:
		_style_mode_button(btn, int(btn.get_meta("resolution_value")) == GameState.resolution_index)


func _on_fps_cap(index: int) -> void:
	GameState.set_fps_cap(index)
	_refresh_fps_buttons()


func _on_ui_scale(index: int) -> void:
	GameState.set_ui_scale(index)
	_refresh_ui_scale_buttons()


func _refresh_ui_scale_buttons() -> void:
	for btn in _ui_scale_buttons:
		_style_mode_button(btn, int(btn.get_meta("ui_scale")) == GameState.ui_scale_index)


func _refresh_fps_buttons() -> void:
	for btn in _fps_buttons:
		_style_mode_button(btn, int(btn.get_meta("fps_cap")) == GameState.fps_cap_index)


func _refresh_gpu_accel_buttons() -> void:
	for btn in _gpu_accel_buttons:
		_style_mode_button(btn, int(btn.get_meta("gpu_value")) == int(GameState.gpu_accel))


func _refresh_vsync_buttons() -> void:
	for btn in _vsync_buttons:
		_style_mode_button(btn, int(btn.get_meta("vsync_value")) == int(GameState.vsync_enabled))


func _on_quality(level: int) -> void:
	GameState.set_quality(level)
	_refresh_graphics_choices()


func _refresh_quality_buttons() -> void:
	for btn in _quality_buttons:
		_style_mode_button(btn, int(btn.get_meta("quality_level")) == GameState.quality_level)


## 四项光影 + GPU 开关的选中态一起刷新：改画质档会把它们全部重置，必须同步。
func _refresh_graphics_choices() -> void:
	_refresh_quality_buttons()
	_refresh_display_buttons()
	_style_choice(_shadow_buttons, "shadow_value", GameState.shadow_quality)
	_style_choice(_gi_buttons, "gi_value", GameState.gi_mode)
	_style_choice(_fog_buttons, "fog_value", GameState.fog_quality)
	_style_choice(_aa_buttons, "aa_value", GameState.aa_mode)
	_style_choice(_preload_buttons, "preload_value", int(GameState.preload_enabled))
	# 显卡加速这一行以前没进刷新表：点了按钮，值确实写进了 settings.cfg，
	# 但高亮一直停在旧档，看起来就是"按了没反应"。
	_style_choice(_gpu_accel_buttons, "gpu_value", int(GameState.gpu_accel))
	if _gpu_info_label != null:
		_gpu_info_label.text = _gpu_line()
		_gpu_info_label.add_theme_color_override("font_color",
				COLOR_TEXT if GameState.gpu_software else COLOR_TEXT_DESC)


func _style_choice(buttons: Array[Button], meta_key: String, current: int) -> void:
	for btn in buttons:
		if not is_instance_valid(btn):
			continue
		_style_mode_button(btn, int(btn.get_meta(meta_key)) == current)


func _on_shadow(level: int) -> void:
	GameState.set_graphics_option("shadow", level)
	_refresh_graphics_choices()


func _on_gi(mode: int) -> void:
	GameState.set_graphics_option("gi", mode)
	_refresh_graphics_choices()


func _on_fog(mode: int) -> void:
	GameState.set_graphics_option("fog", mode)
	_refresh_graphics_choices()


func _on_rt(choice: int) -> void:
	GameState.set_graphics_option("rt", choice == 1)
	_refresh_graphics_choices()


func _on_aa(mode: int) -> void:
	GameState.set_graphics_option("aa", mode)
	_refresh_graphics_choices()


func _on_gpu_accel(choice: int) -> void:
	GameState.set_graphics_option("gpu_accel", choice == 1)
	_refresh_graphics_choices()


func _on_gpu_index(choice: int) -> void:
	var index := choice - 1
	GameState.set_graphics_option("gpu_index", index)
	_refresh_graphics_choices()
	var gpu := get_node_or_null("/root/GpuBoot")
	if gpu == null:
		return
	var err := String(gpu.restart_with_gpu(index, false))
	if err != "" and _gpu_info_label != null:
		_gpu_info_label.text = "切换显卡失败：" + err
		_gpu_info_label.add_theme_color_override("font_color", COLOR_TEXT)


func _on_force_high_perf() -> void:
	var gpu := get_node_or_null("/root/GpuBoot")
	if gpu == null:
		return
	var err := String(gpu.restart_with_gpu(-1, true))
	if err != "" and _gpu_info_label != null:
		_gpu_info_label.text = "强制独显失败：" + err
		_gpu_info_label.add_theme_color_override("font_color", COLOR_TEXT)


func _on_volume(value: float) -> void:
	# 走 Sfx 统一入口：既改正在播的 2D/3D 播放器，也写进 settings.cfg 的 audio 分区。
	Sfx.set_master_volume(value / 100.0)


func _on_music_volume(value: float) -> void:
	Sfx.set_music_volume(value / 100.0)


func _on_world_volume(value: float) -> void:
	Sfx.set_world_volume(value / 100.0)


func _on_gun_volume(value: float) -> void:
	Sfx.set_gun_volume(value / 100.0)


func _on_rumble(value: float) -> void:
	GamepadSupport.set_rumble_scale(value / 100.0)


func _build_status() -> Label:
	_status = Label.new()
	# 初始不写任何说明：这条只用来报连接状态和失败原因。
	_status.text = ""
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(0, 48)
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	return _status


## 小标题 + 一条淡分隔线。hint_text 保留给旧调用方，但不再画出来。
func _section(title_text: String, _hint_text: String = "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)

	var label := Label.new()
	label.text = title_text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	row.add_child(label)

	var line := ColorRect.new()
	line.color = COLOR_LINE
	line.custom_minimum_size = Vector2(0, 1)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(line)
	return row


# ---------------------------------------------------------------- 按钮与卡片

func _make_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(140, 44)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.focus_mode = Control.FOCUS_NONE
	_buttons.append(button)
	return button


## 主按钮：琥珀底深字，是整套界面里唯一的大面积亮色。
func _style_primary(button: Button) -> void:
	_bind_hover(button, _make_style(COLOR_ACCENT, COLOR_ACCENT, 0, 1))
	_set_font_colors(button, COLOR_TEXT_DARK, COLOR_TEXT_DARK)
	button.add_theme_font_size_override("font_size", 20)
	button.add_theme_stylebox_override("disabled", _make_style(COLOR_SURFACE_HI, COLOR_LINE, 0, 1))
	button.add_theme_color_override("font_disabled_color", COLOR_TEXT_OFF)


## 次级按钮：卡片底 + 1px 描边，悬停只把描边提亮。
func _style_secondary(button: Button) -> void:
	_bind_hover(button, _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
	_set_font_colors(button, COLOR_TEXT, COLOR_TEXT)
	button.add_theme_font_size_override("font_size", 16)
	button.add_theme_stylebox_override("disabled", _make_style(COLOR_SURFACE_HI, COLOR_LINE, 0, 1))


## 房间模式按钮：选中 = 琥珀底深字，未选 = 卡片底灰字。
func _style_mode_button(button: Button, selected: bool) -> void:
	var bg := COLOR_SELECTED if selected else COLOR_SURFACE_CARD
	var border := COLOR_ACCENT if selected else COLOR_BORDER
	_bind_hover(button, _make_style(bg, border, 0, 1))
	if selected:
		_set_font_colors(button, COLOR_TEXT_DARK, COLOR_TEXT_DARK)
	else:
		_set_font_colors(button, COLOR_TEXT_SUB, COLOR_TEXT)
	button.add_theme_font_size_override("font_size", 14)
	button.add_theme_stylebox_override("disabled", _make_style(COLOR_SURFACE_HI, COLOR_LINE, 0, 1))


## 行动模式卡：target_page 非空是页面入口；action 有效是直接触发动作（训练场、单人死斗）。
## 卡片只有标题，没有副标题和角标。
func _make_mode_card(mode_id: String, title_text: String, target_page := "",
		action := Callable()) -> Button:
	var available := target_page != "" or action.is_valid()
	var card := Button.new()
	card.name = "ModeCard_" + mode_id
	card.focus_mode = Control.FOCUS_NONE
	card.disabled = not available
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if available else Control.CURSOR_ARROW
	card.custom_minimum_size = Vector2(160, 46)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.set_meta("mode_id", mode_id)
	if available:
		_bind_hover(card, _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
	else:
		var dim := _make_style(COLOR_SURFACE_HI, COLOR_LINE, 0, 1)
		for state in ["normal", "hover", "pressed", "focus", "disabled"]:
			card.add_theme_stylebox_override(state, dim)

	var pad := MarginContainer.new()
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_theme_constant_override("margin_left", 14)
	pad.add_theme_constant_override("margin_right", 12)
	pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	card.add_child(pad)

	var title := Label.new()
	title.text = title_text
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 17)
	title.add_theme_color_override("font_color", COLOR_TEXT if available else COLOR_TEXT_OFF)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_child(title)

	if action.is_valid():
		card.pressed.connect(action)
	elif target_page != "":
		card.pressed.connect(_show_page.bind(target_page))
	else:
		card.pressed.connect(_on_mode_pressed.bind(mode_id))
	_mode_cards.append(card)
	return card


## 预留接口：三张新模式卡将来解除禁用后走这里。
## 现在全部 disabled，不会触发；接线时把 card.disabled 置 false，在下面按 mode_id 分支即可。
@warning_ignore("unused_parameter")
func _on_mode_pressed(mode_id: String) -> void:
	pass


func _set_buttons(enabled: bool) -> void:
	for button in _buttons:
		button.disabled = not enabled


func _on_mode(mode: String) -> void:
	_game_mode = mode
	_refresh_mode_buttons()


## 选中的模式换成琥珀描边态，其余压成灰；不维护高亮表，直接整体重刷。
func _refresh_mode_buttons() -> void:
	for button in _mode_buttons:
		var id := String(button.get_meta("mode_id", "coop"))
		_style_mode_button(button, id == _game_mode)


# ---------------------------------------------------------------- 样式工具

## 扁平的 StyleBox：只有底色 + 1px 描边，直角，没有渐变/发光/投影。
## radius 参数保留给旧调用方，一律按 0 处理。
func _make_style(bg: Color, border: Color, _radius: int = 0, border_width: int = 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 9
	style.content_margin_bottom = 9
	return style


func _input_style(focused: bool) -> StyleBoxFlat:
	var border := COLOR_ACCENT if focused else COLOR_BORDER
	var style := _make_style(COLOR_SURFACE_HI, border, 0, 1)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style


## 悬停与按下都不做动画：normal/hover/pressed 挂同一份样式，
## 只把悬停态的描边提亮，靠描边区分"鼠标在这行上"。
func _bind_hover(button: Button, normal: StyleBoxFlat) -> void:
	var hover := normal.duplicate() as StyleBoxFlat
	hover.border_color = COLOR_ACCENT_HOVER
	button.set_meta("normal_style", normal)
	button.set_meta("hover_style", hover)
	button.set_meta("base_bg", normal.bg_color)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", normal)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func _set_font_colors(button: Button, base: Color, hover: Color) -> void:
	button.add_theme_color_override("font_color", base)
	button.add_theme_color_override("font_hover_color", hover)
	button.add_theme_color_override("font_pressed_color", hover)
	button.add_theme_color_override("font_disabled_color", COLOR_TEXT_OFF)


# ---------------------------------------------------------------- 流程回调（保持不变）

## 战役：钉死本章地图/时段/派系/人数与固定配装，再进主场景。
func _on_campaign_chapter(id: String) -> void:
	if _joining:
		return
	if not GameState.campaign.is_unlocked(id):
		return
	Net.leave()
	if not GameState.start_campaign_chapter(id):
		return
	get_tree().change_scene_to_file("res://scenes/main.tscn")


## 生涯合同：直接落到生涯页的合同板。
func _open_career_contracts() -> void:
	_set_career_tab(CAREER_TAB_CONTRACT)
	_show_page(PAGE_CAREER)


func _on_single() -> void:
	if _joining:
		return
	# 单人必须清掉上一次联机留下的强制种子，否则地图会被固定成旧房间那张。
	Net.leave()
	GameState.training_range = false
	GameState.session_mode = "coop"
	# 从编辑器试玩回来后会残留 custom，普通开局要回到废墟街区。
	GameState.map_id = "ruined"
	LevelBuilder.forced_seed = -1
	get_tree().change_scene_to_file("res://scenes/main.tscn")


## 继续游戏：先选槽，再按选中的槽重新载入一局（换场景即重新加载游戏）。
## 空槽也能选：等于在这个槽里开一份新进度。
func _on_pick_save(slot: int) -> void:
	if _joining:
		return
	_pending_delete_slot = 0
	SaveSystem.request_slot(slot)
	# 成长数据也按槽换：等级、许可、军械库、生涯进度都是这一档自己的。
	SaveSystem.select_slot(slot)
	if SaveSystem.has_save(slot):
		SaveSystem.load(slot)
	# 上次退游戏时那一单还没结算：恢复现场，直接回那张图上继续打。
	var resume_mission := GameState.career_has_live_run() and GameState.career_resume()
	# 继续游戏是"接着玩"，不要在配置台停一次。
	GameState.continue_auto_deploy = resume_mission
	# 这一档还没看过前情提要：先读完再继续。
	if not GameState.career.intro_seen:
		_show_intro_before_mission(resume_mission)
		return
	_continue_save(resume_mission)


## 选完槽补前情提要；读完再进关/进房间。
func _show_intro_before_mission(resume_mission := false) -> void:
	var intro: CanvasLayer = CareerIntroScript.new()
	intro.name = "CareerIntro"
	add_child(intro)
	await intro.dismissed
	_continue_save(resume_mission)


## 继续游戏：有没打完的生涯单就回那张图，否则回基地房间。
## 以前这里直接进清剿，玩家明明没进过房间却被丢进废墟街区。
func _continue_save(resume_mission: bool) -> void:
	if resume_mission:
		_on_resume_mission()
		return
	_enter_base_room()


## 恢复的那一单：地图/时段已经由 GameState.career_resume() 按合同写好，
## 这里不能走 _on_single()，否则会被强制改回废墟街区。
func _on_resume_mission() -> void:
	Net.leave()
	GameState.training_range = false
	GameState.session_mode = "coop"
	LevelBuilder.forced_seed = -1
	get_tree().change_scene_to_file("res://scenes/main.tscn")


## 没有在打的单：回基地房间，接单与配装都在那里。
func _enter_base_room() -> void:
	Net.leave()
	GameState.training_range = false
	GameState.session_mode = "coop"
	get_tree().change_scene_to_file("res://scenes/base_room.tscn")


func _build_saves_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_SAVES, "选择存档", "", PAGE_SOLO)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]
	_saves_list = VBoxContainer.new()
	_saves_list.name = "SaveSlots"
	_saves_list.add_theme_constant_override("separation", 10)
	content.add_child(_saves_list)
	return shell


## 每次进这一页都按磁盘上的实际存档重刷，存过之后回来数字也是新的。
func _refresh_saves() -> void:
	if _saves_list == null:
		return
	for child in _saves_list.get_children():
		_saves_list.remove_child(child)
		child.queue_free()
	for info in SaveSystem.list_slots():
		var slot := int(info["slot"])
		var exists := bool(info["exists"])
		var text := "%d 号槽" % slot
		if exists:
			text += "   $%d · 击杀 %d · 任务 %d" % [
				int(info["credits"]), int(info["kills"]), int(info["missions"])]
		else:
			text += "   空 · 新进度"
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var btn := _make_button(text)
		btn.name = "SaveSlot%d" % slot
		btn.custom_minimum_size = Vector2(0, 58)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_style_secondary(btn)
		btn.pressed.connect(_on_pick_save.bind(slot))
		row.add_child(btn)
		if exists:
			var del := _make_button("确认删除？" if _pending_delete_slot == slot else "删除")
			del.name = "SaveDelete%d" % slot
			del.custom_minimum_size = Vector2(110, 58)
			_style_secondary(del)
			del.pressed.connect(_on_delete_save.bind(slot))
			row.add_child(del)
		elif SaveSystem.has_backup(slot):
			var undo := _make_button("恢复")
			undo.name = "SaveRestore%d" % slot
			undo.custom_minimum_size = Vector2(96, 58)
			_style_secondary(undo)
			undo.pressed.connect(_on_restore_save.bind(slot))
			row.add_child(undo)
		_saves_list.add_child(row)


## 删除整档（主线存档 + 这一档的等级/军械库/生涯/每日/战役）。
## 必须点两次：第一下只把按钮改成「确认删除？」，第二下才真删，防手滑。
## 删的是当前档时内存立刻回到默认，列表重刷就能看到「空 · 新进度」。
func _on_delete_save(slot: int) -> void:
	if _joining:
		return
	if _pending_delete_slot != slot:
		_pending_delete_slot = slot
		_refresh_saves()
		return
	_pending_delete_slot = 0
	if not SaveSystem.delete_slot(slot):
		return
	_refresh_saves()


## 误删之后用 .bak 把整档盖回来（主线存档 + 这一档的成长数据）。
func _on_restore_save(slot: int) -> void:
	if _joining:
		return
	if not SaveSystem.restore_slot(slot):
		return
	_refresh_saves()


## 「继续游戏」不再固定挑最近写过的槽：玩家自己选。
func _refresh_continue() -> void:
	if _continue_btn == null:
		return
	_continue_btn.disabled = false


## 单人死斗：单机跑死亡竞赛规则（手枪开局、阵亡爆装、昼夜轮换、空投保底），
## 对手是 AI 小队，比分与胜负都记在本地，不经过 Net.scores。
func _on_solo_deathmatch() -> void:
	if _joining:
		return
	Net.leave()
	GameState.training_range = false
	GameState.session_mode = "deathmatch"
	GameState.map_id = "ruined"
	LevelBuilder.forced_seed = -1
	get_tree().change_scene_to_file("res://scenes/main.tscn")


## 训练场：单机固定靶场，不生成敌人也不收费。
func _on_training() -> void:
	if _joining:
		return
	Net.leave()
	GameState.training_range = true
	GameState.session_mode = "coop"
	GameState.map_id = "ruined"
	LevelBuilder.forced_seed = -1
	get_tree().change_scene_to_file("res://scenes/main.tscn")


func _on_host() -> void:
	if _joining:
		return
	Net.leave()
	GameState.training_range = false
	GameState.map_id = "ruined"
	LevelBuilder.forced_seed = -1
	var err := Net.host(Net.PORT, _game_mode)
	if err != OK:
		_status.text = "创建房间失败：%s" % error_string(err)
		return
	_status.text = "房间已创建（%s），本机地址 %s:7777" % [
		"对抗" if _game_mode == "pvp" else "合作", _lan_ip()]
	# 不直接进图：先停在部署页等队友就绪，主机点"开始行动"才开打。
	_set_buttons(true)
	_show_page(PAGE_ROOM)
	_start_room_timer()


func _on_join() -> void:
	if _joining:
		return
	var ip := _ip_edit.text.strip_edges()
	if ip.is_empty():
		ip = "127.0.0.1"
	Net.leave()
	GameState.training_range = false
	GameState.map_id = "ruined"
	LevelBuilder.forced_seed = -1
	_seed_received = false
	_fail_reason = ""
	_mission_pending = false
	var err := Net.join(ip)
	if err != OK:
		Net.leave()
		_status.text = "加入失败：%s" % error_string(err)
		return

	_joining = true
	_set_buttons(false)
	_status.text = "正在连接 %s:7777 ..." % ip
	var ok := await _wait_for_seed(JOIN_TIMEOUT)
	if not ok and is_inside_tree() and _fail_reason == "":
		# 超时但没有明确的失败回调，多半是握手包丢了（无线/跨网段常见）。
		# 直接重连一次：比让玩家再点一遍"加入"可靠，也不会把已经连上的房间踢掉。
		_status.text = "连接超时，正在重试一次 ..."
		Net.leave()
		_seed_received = false
		await get_tree().create_timer(0.4).timeout
		if not is_inside_tree():
			return
		if Net.join(ip) == OK:
			ok = await _wait_for_seed(JOIN_TIMEOUT)
	if not is_inside_tree():
		return
	if ok:
		# 主机已经开局时会先补发"开局"，这里不能再停在房间里，直接进战场。
		if _mission_pending:
			_mission_pending = false
			_joining = false
			_enter_mission()
			return
		_status.text = "已连接，等待主机开始"
		# 客户端也停在部署页，等主机 begin_match 广播后一起进图。
		_joining = false
		_set_buttons(true)
		_show_page(PAGE_ROOM)
		_start_room_timer()
		return

	Net.leave()
	_joining = false
	_set_buttons(true)
	var reason := _fail_reason
	if reason == "":
		# 超时最常见的原因不是网络慢，是两台机器时这里还留着 127.0.0.1（那是自己）。
		reason = "连接超时，本机 %s" % _lan_ip()
	_status.text = "加入失败：%s" % reason


## 轮询而不是只 await 信号：连接失败和超时都要能打断等待。
func _wait_for_seed(timeout: float) -> bool:
	var left := timeout
	while left > 0.0:
		if _seed_received:
			return true
		if _fail_reason != "":
			return false
		await get_tree().process_frame
		left -= get_process_delta_time()
	return false


func _on_seed_ready() -> void:
	_seed_received = true


## 本机在局域网里的 IPv4：建房的人照着念给队友，比让他自己去 ipconfig 里翻快。
func _lan_ip() -> String:
	for addr in IP.get_local_addresses():
		var text := String(addr)
		if text.count(".") != 3:
			continue
		if text.begins_with("127.") or text.begins_with("169.254."):
			continue
		return text
	return "127.0.0.1"


func _on_connection_failed(reason: String) -> void:
	_fail_reason = reason
	# 已经在房间里（不是握手失败）说明主机掉了/被踢了：退回多人页，
	# 否则客户端会一直停在"等待主机开始"，看着像卡死。
	if _current_page == PAGE_ROOM and not multiplayer.is_server():
		Net.leave()
		_joining = false
		_set_buttons(true)
		_show_page(PAGE_MULTI)
		_status.text = "与主机断开：%s" % reason


## 房间里主机退出：客户端不能一直等下去，退回多人页并说明原因。
func _on_peer_left(id: int) -> void:
	if not Net.online() or multiplayer.is_server():
		return
	if id != 1 or _current_page != PAGE_ROOM:
		return
	Net.leave()
	_joining = false
	_set_buttons(true)
	_show_page(PAGE_MULTI)
	_status.text = "主机已离开房间"
