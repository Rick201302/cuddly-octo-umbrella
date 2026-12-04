extends Control

## 主菜单：单机、创建局域网房间、加入房间。
## 加入必须等主机下发地图种子后再换场景，否则两边地图不同。
##
## 布局：纯中性底色；左侧竖排（标题 / 开始行动 / 行动模式 / 联机设置 / 状态），
## 右侧是封面展示区（带左侧与底部中性黑渐变遮罩，压暗后叠文字）。
## 全部用容器 + size_flags 排版，不写绝对坐标：1600×900 设计尺寸下由 canvas_items 拉伸适配
## 1280×720 ~ 3440×1440。
##
## 视觉：扁平 + 中性灰阶（除主按钮与房间模式选中态那一个暖琥珀外，所有颜色 R=G=B）。
## 没有渐变填充、发光、投影；可点按钮只有悬停提亮与按下缩放的 Tween 反馈。

## 连接超时：ENet 对不可达 IP 的失败回调可能很慢，大厅先自己兜底。
## 两台机器走无线/跨网段时握手会被拉长，5 秒会把还在连的情况判成失败，放宽到 9 秒。
const JOIN_TIMEOUT := 9.0

## 封面图由另一个任务维护，可能随时被替换；缺失时退化成纯色底，不报错。
const COVER_PATH := "res://assets/ui/cover.png"

# ---------------------------------------------------------------- 色板（唯一暖色只有 COLOR_ACCENT）

## 中性黑灰底，R=G=B。
const COLOR_BG := Color("#0F0F0F")
## 强调色：只用于主按钮（单人游戏）与房间模式选中态。
const COLOR_ACCENT := Color("#D9822B")
## 主标题。
const COLOR_TEXT := Color("#F2F2F2")
## 副标题 / 字段标签。
const COLOR_TEXT_SUB := Color("#9A9A9A")
## 说明文字 / 状态行。
const COLOR_TEXT_DESC := Color("#7A7A7A")
## 禁用态文字。
const COLOR_TEXT_OFF := Color("#5A5A5A")
## 按钮/输入框底色（禁用态同色）。
const COLOR_SURFACE := Color("#161616")
## 输入框与选中态底色。
const COLOR_SURFACE_HI := Color("#141414")
## 选中态底色（中性）。
const COLOR_SELECTED := Color("#1A1A1A")
## 统一 1px 描边。
const COLOR_BORDER := Color("#2A2A2A")
## 禁用态描边 / 分隔线。
const COLOR_LINE := Color("#242424")
## 标题下的短横条。
const COLOR_RULE := Color("#3A3A3A")
## 封面遮罩用的中性黑。
const COLOR_MASK := Color("#0A0A0A")

## 动效参数。
const HOVER_LIFT := 0.08
const HOVER_TIME := 0.08
const PRESS_TIME := 0.06
const PRESS_SCALE := 0.97
const PULSE_SCALE := 1.03
const PULSE_TIME := 0.06

## 一级入口：点哪一项就整栏切到它自己的页面，返回键回主页。
const MENU_ENTRIES := [
	["solo", "单人游戏", "", "solo"],
	["multi", "多人游戏", "", "multi"],
	["settings", "设置", "", "settings"],
	# target 用伪页面 id "quit"：_make_entry 里特判成直接关进程，不进 _pages。
	["quit", "退出游戏", "", "quit"],
]

const PAGE_HOME := "home"
const PAGE_SOLO := "solo"
const PAGE_MULTI := "multi"
const PAGE_SETTINGS := "settings"
const PAGE_KEYS := "keys"
## 对局规则页：空投数量/价值、禁用增援开关。只在开局前能改。
const PAGE_MATCH := "match"
const PAGE_ROOM := "room"
const PAGE_DAILY := "daily"
const PAGE_TREE := "tree"
const PAGE_CAMPAIGN := "campaign"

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
}

## 房间模式（创建房间时生效）。
const ROOM_MODES := [
	["coop", "合作清剿"],
	["pvp", "玩家对抗"],
	["deathmatch", "死亡竞赛"],
]

## 单人页「行动模式」里尚未开放的一个槽位。
const FUTURE_MODES := [
	["hacker", "黑客终端", ""],
]

var _ip_edit: LineEdit
var _name_edit: LineEdit = null
var _status: Label
var _buttons: Array[Button] = []
var _quality_buttons: Array[Button] = []
var _vsync_buttons: Array[Button] = []
var _shadow_buttons: Array[Button] = []
var _gi_buttons: Array[Button] = []
var _rt_buttons: Array[Button] = []
var _fog_buttons: Array[Button] = []
var _aa_buttons: Array[Button] = []
var _gpu_buttons: Array[Button] = []
var _gpu_index_buttons: Array[Button] = []
var _gpu_info_label: Label
var _page_holder: VBoxContainer
var _pages: Dictionary = {}
var _current_page := PAGE_HOME
var _rebinding := ""
var _rebind_button: Button = null
var _seed_received := false
var _fail_reason := ""
var _joining := false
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
## 每日任务悬停面板的八行内容标签，键：task_title / what / how / progress / entries / reward / prereq / fail。
var _daily_detail_rows: Dictionary = {}
## 每行外层的行容器：值为空的项整行收起，面板只留这条任务真正有的信息。
var _daily_detail_lines: Dictionary = {}


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	# 从战役简报/关卡退回大厅算中途退出：清掉未结算的章节，别把锁带进下一局。
	if GameState.campaign != null and GameState.campaign.run_active:
		GameState.campaign.end_run()
	_build()
	Net.seed_ready.connect(_on_seed_ready)
	Net.connection_failed.connect(_on_connection_failed)
	Net.match_started.connect(_enter_mission)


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
	row.add_child(_build_cover_panel())
	_show_page(PAGE_HOME)


# ---------------------------------------------------------------- 背景

## 纯中性色底 + 四边暗角：中心留亮，视线自然落在左栏操作区，
## 也让右侧封面图不显得和左侧"两块贴在一起"。
func _build_background() -> void:
	var base := ColorRect.new()
	base.color = COLOR_BG
	base.mouse_filter = Control.MOUSE_FILTER_IGNORE
	base.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(base)
	var ink := Color(0.0, 0.0, 0.0, 0.5)
	add_child(_vignette(0.0, 0.0, 0.22, 1.0, ink, Vector2(0, 0), Vector2(1, 0)))
	add_child(_vignette(0.78, 0.0, 1.0, 1.0, ink, Vector2(1, 0), Vector2(0, 0)))
	var ink_top := Color(0.0, 0.0, 0.0, 0.3)
	add_child(_vignette(0.0, 0.0, 1.0, 0.16, ink_top, Vector2(0, 0), Vector2(0, 1)))
	add_child(_vignette(0.0, 0.84, 1.0, 1.0, ink_top, Vector2(0, 1), Vector2(0, 0)))


## 一条从内到外淡出的压暗带，用 anchor 贴住屏幕某一侧。
func _vignette(left_a: float, top_a: float, right_a: float, bottom_a: float,
		inner: Color, from: Vector2, to: Vector2) -> TextureRect:
	var rect := TextureRect.new()
	rect.texture = _linear_texture(inner, Color(inner.r, inner.g, inner.b, 0.0), from, to)
	rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	rect.stretch_mode = TextureRect.STRETCH_SCALE
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.anchor_left = left_a
	rect.anchor_top = top_a
	rect.anchor_right = right_a
	rect.anchor_bottom = bottom_a
	rect.offset_left = 0.0
	rect.offset_top = 0.0
	rect.offset_right = 0.0
	rect.offset_bottom = 0.0
	return rect


func _linear_texture(inner: Color, outer: Color, from: Vector2, to: Vector2) -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.set_color(0, inner)
	gradient.set_color(1, outer)
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill_from = from
	texture.fill_to = to
	texture.width = 256
	texture.height = 256
	return texture


# ---------------------------------------------------------------- 左栏

## 左栏是一个页面容器：主页 + 四个子页一次建好，切页只改 visible。
## 控件常驻，所以来回翻页不会丢 IP、房间模式和滑块位置。
func _build_menu_column() -> VBoxContainer:
	var column := VBoxContainer.new()
	column.name = "MenuColumn"
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.size_flags_stretch_ratio = 1.35
	column.custom_minimum_size = Vector2(560, 0)
	column.add_theme_constant_override("separation", 12)

	_page_holder = VBoxContainer.new()
	_page_holder.name = "Pages"
	_page_holder.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(_page_holder)

	_add_page(PAGE_HOME, _build_home_page())
	_add_page(PAGE_CAMPAIGN, _build_campaign_page())
	_add_page(PAGE_SOLO, _build_solo_page())
	_add_page(PAGE_MULTI, _build_multi_page())
	_add_page(PAGE_SETTINGS, _build_settings_page())
	_add_page(PAGE_KEYS, _build_keys_page())
	_add_page(PAGE_MATCH, _build_match_page())
	_add_page(PAGE_ROOM, _build_room_page())
	_add_page(PAGE_DAILY, _build_daily_page())
	# 升级树不塞进左栏：它要整屏宽度，单独盖在大厅最上层。
	_add_overlay_page(PAGE_TREE, _build_tree_page())
	return column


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
	if not _pages.has(page_id):
		return
	_current_page = page_id
	for key in _pages:
		(_pages[key] as Control).visible = String(key) == page_id
	# 技能点在做任务时会变，进升级树时按实时值重刷一次状态。
	if page_id == PAGE_TREE:
		_refresh_tree_graph()
	# 部署页一显示就要有队伍内容，不能等到下一次计时器跳。
	if page_id == PAGE_ROOM:
		_refresh_room()
	if page_id == PAGE_SOLO:
		_refresh_continue()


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


## 子页外壳：顶部一行"返回 + 页面名 + 说明"，下面接内容容器。
## 返回 [shell, content]，调用方往 content 里塞控件。
func _build_page_shell(page_id: String, title_text: String, hint_text: String,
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
	_bind_hover(back, _make_style(Color(0, 0, 0, 0), COLOR_BORDER, 5, 1))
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

	if hint_text != "":
		var hint := Label.new()
		hint.text = hint_text
		hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		hint.add_theme_font_size_override("font_size", 12)
		hint.add_theme_color_override("font_color", COLOR_TEXT_OFF)
		head.add_child(hint)

	# 子页的琥珀短线：和主页标题下那条呼应，但更短，表示"这里是二级页面"。
	var rule := ColorRect.new()
	rule.color = COLOR_ACCENT
	rule.custom_minimum_size = Vector2(28, 2)
	rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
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

	var title := Label.new()
	title.text = "战术突袭"
	title.add_theme_font_size_override("font_size", 72)
	title.add_theme_color_override("font_color", COLOR_TEXT)
	# 没有额外字体文件：用同色描边把主标题压粗一档，靠字号+颜色+描边拉层级。
	title.add_theme_constant_override("outline_size", 2)
	title.add_theme_color_override("font_outline_color", COLOR_TEXT)
	head.add_child(title)

	# 强调色短横线：整页只有一个饱和色，用在这条线上比用在按钮上更克制。
	var rule := ColorRect.new()
	rule.color = COLOR_ACCENT
	rule.custom_minimum_size = Vector2(72, 3)
	rule.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(rule)
	return head


# ---------------------------------------------------------------- 主页

func _build_home_page() -> VBoxContainer:
	var page := VBoxContainer.new()
	page.add_theme_constant_override("separation", 10)
	page.set_meta("back_to", PAGE_HOME)

	# 上部留白比例小一点：标题偏上，入口列表落在视觉中心偏上的位置。
	var top_push := Control.new()
	top_push.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_push.size_flags_vertical = Control.SIZE_EXPAND_FILL
	top_push.size_flags_stretch_ratio = 0.4
	page.add_child(top_push)

	page.add_child(_build_header())

	var entries := VBoxContainer.new()
	entries.name = "Entries"
	entries.add_theme_constant_override("separation", 8)
	page.add_child(entries)
	for entry in MENU_ENTRIES:
		entries.add_child(_make_entry(String(entry[0]), String(entry[1]),
				String(entry[2]), String(entry[3])))

	# 把状态行压到底部，窗口变高时留白落在中间，不会把入口行拉开。
	var push := Control.new()
	push.mouse_filter = Control.MOUSE_FILTER_IGNORE
	push.size_flags_vertical = Control.SIZE_EXPAND_FILL
	page.add_child(push)

	page.add_child(_build_status())
	return page


## 一级入口一行 62 高：左标题、中灰说明、右箭头。整行就是一个 Button，
## 内容全是子节点且 mouse_filter=IGNORE，点哪儿都落到 Button 上。
func _make_entry(entry_id: String, title_text: String, desc_text: String,
		target: String) -> Button:
	var card := Button.new()
	card.name = "Entry_" + entry_id
	card.focus_mode = Control.FOCUS_NONE
	card.custom_minimum_size = Vector2(0, 62)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.clip_contents = true

	if target == "quit":
		# 退出游戏始终可点：不进 _buttons，联机等待时也允许直接关掉进程。
		_bind_hover(card, _make_style(COLOR_SURFACE, COLOR_BORDER, 6, 1))
		card.pressed.connect(_on_quit)
	elif target == "":
		card.disabled = true
		card.mouse_default_cursor_shape = Control.CURSOR_ARROW
		var dim := _make_style(COLOR_SURFACE, COLOR_LINE, 6, 1)
		for state in ["normal", "hover", "pressed", "focus", "disabled"]:
			card.add_theme_stylebox_override(state, dim)
	else:
		_bind_hover(card, _make_style(COLOR_SURFACE, COLOR_BORDER, 6, 1))
		card.pressed.connect(_show_page.bind(target))
		# 悬停时左沿亮起一条琥珀竖条：不用改按钮底色也能让人觉得"这行能按"。
		var accent_bar := ColorRect.new()
		accent_bar.color = Color(COLOR_ACCENT.r, COLOR_ACCENT.g, COLOR_ACCENT.b, 0.0)
		accent_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
		accent_bar.set_anchors_and_offsets_preset(Control.PRESET_LEFT_WIDE)
		accent_bar.offset_right = 3.0
		card.add_child(accent_bar)
		card.mouse_entered.connect(func() -> void:
			card.create_tween().tween_property(accent_bar, "color:a", 1.0, 0.09))
		card.mouse_exited.connect(func() -> void:
			card.create_tween().tween_property(accent_bar, "color:a", 0.0, 0.09))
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
	title.add_theme_font_size_override("font_size", 19)
	title.add_theme_color_override("font_color",
			COLOR_TEXT_OFF if target == "" else COLOR_TEXT)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(title)

	# 说明文字不再画：入口只有标题，界面不留解释性小字。
	if desc_text != "":
		var desc := Label.new()
		desc.text = desc_text
		desc.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		desc.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		desc.add_theme_font_size_override("font_size", 12)
		desc.add_theme_color_override("font_color", COLOR_TEXT_OFF)
		desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(desc)

	return card


## 单人页：清剿开局 + 训练场。
func _build_solo_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_SOLO, "单人游戏", "", PAGE_HOME)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	content.add_child(_section("清剿模式"))

	var single_btn := _make_button("开始行动")
	single_btn.name = "SingleButton"
	single_btn.custom_minimum_size = Vector2(0, 60)
	_style_primary(single_btn)
	single_btn.pressed.connect(_on_single)
	content.add_child(single_btn)

	# 继续游戏：读最近写过的那个存档槽。没有存档时按钮禁用。
	_continue_btn = _make_button("继续游戏")
	_continue_btn.name = "ContinueButton"
	_continue_btn.custom_minimum_size = Vector2(0, 48)
	_style_secondary(_continue_btn)
	_continue_btn.pressed.connect(_on_continue)
	content.add_child(_continue_btn)

	var training_btn := _make_button("训练场")
	training_btn.name = "TrainingButton"
	training_btn.custom_minimum_size = Vector2(0, 48)
	_style_secondary(training_btn)
	training_btn.pressed.connect(_on_training)
	content.add_child(training_btn)

	# 单人死亡竞赛：和联机死斗同一套规则，只是对手换成 AI 小队。
	var dm_btn := _make_button("单人死斗")
	dm_btn.name = "SoloDeathmatchButton"
	dm_btn.custom_minimum_size = Vector2(0, 48)
	_style_secondary(dm_btn)
	dm_btn.pressed.connect(_on_solo_deathmatch)
	content.add_child(dm_btn)

	content.add_child(_build_action_modes())
	return shell


## 单人页「行动模式」：战役、每日任务，最后一个仍是未开放占位卡。
func _build_action_modes() -> VBoxContainer:
	var group := VBoxContainer.new()
	group.add_theme_constant_override("separation", 10)
	group.add_child(_section("行动模式"))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	group.add_child(row)
	row.add_child(_make_mode_card("campaign", "战役", PAGE_CAMPAIGN))
	row.add_child(_make_mode_card("daily", "每日任务", PAGE_DAILY))
	for entry in FUTURE_MODES:
		row.add_child(_make_mode_card(String(entry[0]), String(entry[1])))
	return group


## 战役页：4 章顺序解锁，已通关可重玩（重玩无奖励）。
func _build_campaign_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_CAMPAIGN, "战役", "", PAGE_SOLO)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	var done := 0
	for raw in GameState.campaign.CHAPTERS:
		if GameState.campaign.is_completed(String(raw.get("id", ""))):
			done += 1
	content.add_child(_section("进度", "%d / %d" % [done, GameState.campaign.CHAPTERS.size()]))

	var index := 0
	while true:
		var ch: Dictionary = GameState.campaign.chapter_at(index)
		if ch.is_empty():
			break
		content.add_child(_make_campaign_card(ch))
		index += 1
	return shell


func _make_campaign_card(ch: Dictionary) -> Button:
	var id := String(ch.get("id", ""))
	var locked := not GameState.campaign.is_unlocked(id)
	var done := GameState.campaign.is_completed(id)
	var card := Button.new()
	card.name = "Campaign_" + id
	card.custom_minimum_size = Vector2(0, 68)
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
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	card.add_child(margin)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(row)

	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", 2)
	left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(left)

	var title := Label.new()
	title.text = "第 %s 章　%s" % [id, String(ch.get("name", ""))]
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", COLOR_TEXT if not locked else COLOR_TEXT_OFF)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left.add_child(title)

	var sub := Label.new()
	sub.text = String(ch.get("subtitle", ""))
	sub.add_theme_font_size_override("font_size", 13)
	sub.add_theme_color_override("font_color", COLOR_TEXT_SUB if not locked else COLOR_TEXT_OFF)
	sub.clip_text = true
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left.add_child(sub)

	var status := Label.new()
	status.custom_minimum_size = Vector2(150, 0)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	status.add_theme_font_size_override("font_size", 13)
	status.text = "未解锁" if locked else ("已通关" if done else "开始")
	status.add_theme_color_override("font_color", COLOR_TEXT_OFF if locked else (COLOR_ACCENT if not done else COLOR_TEXT_SUB))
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
	_name_edit.placeholder_text = "例如 夜枭"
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
	_ip_edit.placeholder_text = "例如 192.168.1.20"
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
func _build_settings_page() -> VBoxContainer:
	var parts := _build_page_shell(PAGE_SETTINGS, "设置", "", PAGE_HOME)
	var shell: VBoxContainer = parts[0]
	var content: VBoxContainer = parts[1]

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	content.add_child(scroll)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 10)
	scroll.add_child(list)
	content = list

	content.add_child(_section("画面"))

	# 画质档：0 性能 / 1 均衡 / 2 高 / 3 极高。选档会把下面四项光影重置成该档预设。
	var quality_row := _setting_row("画质")
	_quality_buttons = _setting_choice(quality_row, GameState.QUALITY_LABELS,
			"quality_level", _on_quality)
	_refresh_quality_buttons()
	content.add_child(quality_row)

	_shadow_buttons = _setting_choice(_setting_row("阴影"), GameState.SHADOW_LABELS,
			"shadow_value", _on_shadow)
	content.add_child(_shadow_buttons[0].get_parent())
	_gi_buttons = _setting_choice(_setting_row("全局光照"), GameState.GI_LABELS,
			"gi_value", _on_gi)
	content.add_child(_gi_buttons[0].get_parent())
	_rt_buttons = _setting_choice(_setting_row("光线追踪"), ["关", "开"],
			"rt_value", _on_rt)
	content.add_child(_rt_buttons[0].get_parent())
	_fog_buttons = _setting_choice(_setting_row("体积光"), GameState.FOG_LABELS,
			"fog_value", _on_fog)
	content.add_child(_fog_buttons[0].get_parent())
	_aa_buttons = _setting_choice(_setting_row("抗锯齿"), GameState.AA_LABELS,
			"aa_value", _on_aa)
	content.add_child(_aa_buttons[0].get_parent())

	var vsync_row := _setting_row("垂直同步")
	_vsync_buttons = _setting_choice(vsync_row, ["关", "开"],
			"vsync_value", _on_vsync_index)
	_refresh_vsync_buttons()
	content.add_child(vsync_row)

	content.add_child(_section("GPU"))
	_gpu_buttons = _setting_choice(_setting_row("GPU 加速"), ["关", "开"],
			"gpu_accel", _on_gpu_accel)
	content.add_child(_gpu_buttons[0].get_parent())

	_gpu_info_label = Label.new()
	_gpu_info_label.text = "显卡：" + _gpu_text()
	_gpu_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_gpu_info_label.add_theme_font_size_override("font_size", 12)
	_gpu_info_label.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	content.add_child(_gpu_info_label)

	_gpu_index_buttons = _setting_choice(_setting_row("指定显卡"),
			["自动", "GPU 0", "GPU 1", "GPU 2"], "gpu_index", _on_gpu_index)
	content.add_child(_gpu_index_buttons[0].get_parent())

	var force_gpu := _make_button("强制使用高性能显卡并重启")
	force_gpu.custom_minimum_size = Vector2(0, 38)
	force_gpu.pressed.connect(_on_force_high_perf)
	content.add_child(force_gpu)

	content.add_child(_section("音频"))
	content.add_child(_slider_setting("主音量", 0.0, 100.0, 1.0,
			db_to_linear(AudioServer.get_bus_volume_db(0)) * 100.0, "%.0f%%", _on_volume))

	content.add_child(_section("操作"))
	content.add_child(_slider_setting("鼠标灵敏度", 0.4, 2.5, 0.05,
			GameState.mouse_sens_mult, "%.2fx", _on_sensitivity))

	var keys_row := _setting_row("按键")
	var keys_btn := Button.new()
	keys_btn.name = "KeysButton"
	keys_btn.text = "按键映射"
	keys_btn.focus_mode = Control.FOCUS_NONE
	keys_btn.custom_minimum_size = Vector2(0, 38)
	keys_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bind_hover(keys_btn, _make_style(COLOR_SURFACE, COLOR_BORDER, 6, 1))
	_set_font_colors(keys_btn, COLOR_TEXT, Color.WHITE)
	keys_btn.add_theme_font_size_override("font_size", 15)
	keys_btn.pressed.connect(_show_page.bind(PAGE_KEYS))
	keys_row.add_child(keys_btn)
	content.add_child(keys_row)

	content.add_child(_section("对局"))
	var match_row := _setting_row("规则")
	var match_btn := Button.new()
	match_btn.name = "MatchButton"
	match_btn.text = "对局设置"
	match_btn.focus_mode = Control.FOCUS_NONE
	match_btn.custom_minimum_size = Vector2(0, 38)
	match_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bind_hover(match_btn, _make_style(COLOR_SURFACE, COLOR_BORDER, 6, 1))
	_set_font_colors(match_btn, COLOR_TEXT, Color.WHITE)
	match_btn.add_theme_font_size_override("font_size", 15)
	match_btn.pressed.connect(_show_page.bind(PAGE_MATCH))
	match_row.add_child(match_btn)
	content.add_child(match_row)
	# 建完一次性刷新：避免未选中的按钮看起来像被选中。
	_refresh_graphics_choices()
	return shell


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
func _build_match_body(parent: VBoxContainer) -> void:
	parent.add_child(_section("空投"))
	var count_sel := [3, 5, 8].find(clampi(int(GameState.supply_count), 1, 8))
	parent.add_child(_choice_row("每箱件数", ["三件", "五件", "八件"],
			1 if count_sel < 0 else count_sel, _on_supply_count))
	parent.add_child(_choice_row("物资价值", ["低", "中", "高"],
			clampi(int(GameState.supply_value) - 1, 0, 2), _on_supply_value))

	parent.add_child(_section("规则"))
	parent.add_child(_toggle_row("禁用 AI 增援", GameState.rule_no_ai_reinforce,
			_on_no_ai_reinforce))
	parent.add_child(_toggle_row("禁用玩家增援", GameState.rule_no_player_reinforce,
			_on_no_player_reinforce))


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

	_build_match_body(content)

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
	# 联机对局的模式由 Net.game_mode 决定，清掉单机残留即可。
	GameState.session_mode = "coop"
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
		_bind_hover(btn, _make_style(COLOR_SURFACE, COLOR_BORDER, 6, 1))
		_set_font_colors(btn, COLOR_TEXT, Color.WHITE)
		btn.add_theme_font_size_override("font_size", 15)
		_style_toggle(btn)
		btn.pressed.connect(on_pick.bind(i))
		row.add_child(btn)
	return row


## 单选/开关按钮的选中态：琥珀边框 + 琥珀字。没有它会看不出当前选的是哪个。
func _style_toggle(btn: Button) -> void:
	btn.add_theme_stylebox_override("pressed",
			_make_style(COLOR_SURFACE_HI, COLOR_ACCENT, 6, 1))
	btn.add_theme_color_override("font_pressed_color", COLOR_ACCENT)
	btn.add_theme_color_override("font_hover_pressed_color", COLOR_ACCENT)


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
		_bind_hover(btn, _make_style(COLOR_SURFACE, COLOR_BORDER, 6, 1))
		_set_font_colors(btn, COLOR_TEXT, Color.WHITE)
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
	head.add_child(_stat_label("等级 %d" % int(GameState.profile.level)))
	head.add_child(_stat_label("经验 %d / %d" % [
		int(GameState.profile.xp), int(GameState.profile.xp_to_next())]))
	head.add_child(_stat_label("技能点 %d" % int(GameState.profile.points)))

	content.add_child(_section("今日"))
	for task: Dictionary in GameState.daily.tasks:
		content.add_child(_task_row(task))

	content.add_child(_section("任务详情", "将光标停在任务上查看"))
	content.add_child(_build_daily_detail())
	if not GameState.daily.tasks.is_empty():
		_show_daily_detail(GameState.daily.tasks[0])

	var tree_btn := _make_button("升级树")
	_style_secondary(tree_btn)
	tree_btn.pressed.connect(_show_page.bind(PAGE_TREE))
	content.add_child(tree_btn)
	return parts[0]


func _stat_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	return label


## 一条任务：名字 + 进度条 + 奖励。完成的整行转琥珀，扫一眼就知道哪条结了。
## 整行接悬停：Godot 的 mouse_entered 只在最上层非 IGNORE 的控件上触发，
## 所以行本身设 STOP，行内的进度条改 IGNORE，鼠标在行内任何位置都算悬停在本行。
func _task_row(task: Dictionary) -> Control:
	var done := bool(task["done"])
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_STOP
	row.mouse_entered.connect(_show_daily_detail.bind(task))

	var title := Label.new()
	title.text = String(task["name"])
	title.custom_minimum_size = Vector2(150, 0)
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", COLOR_ACCENT if done else COLOR_TEXT)
	row.add_child(title)

	var bar := ProgressBar.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.max_value = float(task["target"])
	bar.value = float(task["progress"])
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 6)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.add_theme_stylebox_override("background", _make_style(COLOR_SURFACE_HI, COLOR_BORDER, 3, 1))
	bar.add_theme_stylebox_override("fill", _make_style(COLOR_ACCENT, COLOR_ACCENT, 3, 0))
	row.add_child(bar)

	var count := Label.new()
	count.text = "%d/%d %s" % [int(task["progress"]), int(task["target"]), String(task["unit"])]
	count.custom_minimum_size = Vector2(112, 0)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	count.add_theme_font_size_override("font_size", 13)
	count.add_theme_color_override("font_color", COLOR_ACCENT if done else COLOR_TEXT_SUB)
	row.add_child(count)

	var reward := Label.new()
	var text := "¥%d · %d 经验" % [
		int(GameState.daily.reward_credits(task)), int(GameState.daily.reward_xp(task))]
	var mod := String(task["modifier_name"])
	if mod != "":
		text = mod + "  " + text
	reward.text = text
	reward.custom_minimum_size = Vector2(180, 0)
	reward.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	reward.add_theme_font_size_override("font_size", 13)
	reward.add_theme_color_override("font_color", COLOR_ACCENT if done else COLOR_TEXT_DESC)
	row.add_child(reward)
	return row


# ---------------------------------------------------------------- 每日任务悬停面板

## 设计稿第三节的固定八行，改成任务简报口径：任务 / 目标 / 判定 / 进度 /
## 修正条件 / 报酬 / 解锁条件 / 失败条件。值为空的行整行收起，不摆占位文字。
## 面板常驻在任务列表下面，默认显示第一条；悬停任意一行就切到那一条，数值全部从存档现算。
func _build_daily_detail() -> Control:
	var box := VBoxContainer.new()
	box.name = "DailyDetail"
	box.add_theme_constant_override("separation", 4)
	_daily_detail_rows.clear()
	_daily_detail_lines.clear()
	for spec: Array in [
		["任务", "task_title"], ["目标", "what"], ["判定", "how"], ["进度", "progress"],
		["修正条件", "entries"], ["报酬", "reward"], ["解锁条件", "prereq"], ["失败条件", "fail"],
	]:
		var line := HBoxContainer.new()
		line.add_theme_constant_override("separation", 10)

		var key := Label.new()
		key.text = String(spec[0])
		key.custom_minimum_size = Vector2(72, 0)
		key.add_theme_font_size_override("font_size", 12)
		key.add_theme_color_override("font_color", COLOR_TEXT_DESC)
		line.add_child(key)

		var value := Label.new()
		value.text = "—"
		value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		value.add_theme_font_size_override("font_size", 13)
		value.add_theme_color_override("font_color", COLOR_TEXT)
		line.add_child(value)

		box.add_child(line)
		_daily_detail_rows[String(spec[1])] = value
		_daily_detail_lines[String(spec[1])] = line
	return box


func _show_daily_detail(task: Dictionary) -> void:
	if _daily_detail_rows.is_empty():
		return
	var daily = GameState.daily
	var mode: String = daily.mode_text(task)
	var head := String(task["name"])
	if mode != "":
		head += "  ［%s］" % mode
	_set_daily_detail("task_title", head)
	_set_daily_detail("what", daily.what_text(task))
	_set_daily_detail("how", daily.how_text(task))
	_set_daily_detail("progress", daily.progress_text(task))
	_set_daily_detail("entries", daily.entries_text(task))
	_set_daily_detail("reward", daily.reward_text(task))
	_set_daily_detail("prereq", daily.prereq_text(task))
	_set_daily_detail("fail", daily.fail_text(task))


## 「无」/ 空串一律按没有这一项处理：整行隐藏，不留占位。
func _set_daily_detail(key: String, text: String) -> void:
	var label := _daily_detail_rows.get(key) as Label
	if label == null:
		return
	var empty := text.strip_edges() == "" or text.strip_edges() == "无"
	label.text = "" if empty else text
	var line := _daily_detail_lines.get(key) as Control
	if line != null:
		line.visible = not empty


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
	["device", "夜视与光学设备"],
	["support", "支援标记弹"],
]

var _tree_canvas: Control = null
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
	var parts := _build_page_shell(PAGE_TREE, "升级树", "点节点解锁 · 连线是前置", PAGE_DAILY)
	margin.add_child(parts[0])
	var content: VBoxContainer = parts[1]

	# 顶栏只放两个数：技能点决定"现在能点什么"，等级决定哪些节点有等级门槛。
	var bar := HBoxContainer.new()
	bar.add_theme_constant_override("separation", 18)
	content.add_child(bar)
	_tree_points = Label.new()
	_tree_points.name = "TreePoints"
	_tree_points.add_theme_font_size_override("font_size", 14)
	_tree_points.add_theme_color_override("font_color", COLOR_TEXT)
	bar.add_child(_tree_points)
	var legend := Label.new()
	legend.text = "琥珀 = 已解锁 · 亮字 = 现在可点 · 暗字 = 前置或门槛未满足"
	legend.add_theme_font_size_override("font_size", 12)
	legend.add_theme_color_override("font_color", COLOR_TEXT_OFF)
	legend.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	bar.add_child(legend)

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
	panel.add_theme_stylebox_override("panel", _make_style(COLOR_SURFACE, COLOR_ACCENT, 8, 1))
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
	_tree_root_points.add_theme_color_override("font_color", COLOR_ACCENT)
	_tree_root_points.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_tree_root_points)

	var hint := Label.new()
	hint.text = "解锁只是购买权"
	hint.add_theme_font_size_override("font_size", 11)
	hint.add_theme_color_override("font_color", COLOR_TEXT_OFF)
	box.add_child(hint)


func _make_tree_category(cat_name: String, title_text: String) -> Control:
	var box := HBoxContainer.new()
	box.name = cat_name
	box.add_theme_constant_override("separation", 8)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar := ColorRect.new()
	bar.color = COLOR_ACCENT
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
	var style := _make_style(bg, border, 6, border_width)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	return style


## 刷新所有节点的文案与三种状态（已解锁 / 可点 / 前置未满足），并重画连线。
func _refresh_tree_graph() -> void:
	var profile = GameState.profile
	var summary := "技能点 %d · 等级 %d / %d" % [
		int(profile.points), int(profile.level), int(profile.MAX_LEVEL)]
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
		var cost := int(n.get("cost", 1))
		var gate := ""
		if int(n.get("level", 1)) > 1:
			gate = "Lv%d" % int(n.get("level", 1))
		elif String(n.get("quest", "")) != "":
			gate = "任务"
		if profile.has(key):
			btn.text = "✓ " + node_name
			btn.disabled = true
			btn.tooltip_text = String(n.get("desc", ""))
			var done := _tree_node_style(
				Color(COLOR_ACCENT.r, COLOR_ACCENT.g, COLOR_ACCENT.b, 0.10), COLOR_ACCENT)
			for state in ["normal", "hover", "pressed", "disabled"]:
				btn.add_theme_stylebox_override(state, done)
			_set_font_colors(btn, COLOR_ACCENT, COLOR_ACCENT)
			btn.add_theme_color_override("font_disabled_color", COLOR_ACCENT)
			continue

		var text := "%s · %d点" % [node_name, cost]
		if gate != "":
			text += " " + gate
		btn.text = text
		var desc := String(n.get("desc", ""))
		var req := String(profile.unlock_requirement_text(key))
		btn.tooltip_text = desc if req == "" else "%s\n还差：%s" % [desc, req]
		if profile.can_unlock(key):
			btn.disabled = false
			_bind_hover(btn, _tree_node_style(COLOR_SURFACE, COLOR_BORDER))
			_set_font_colors(btn, COLOR_TEXT, Color.WHITE)
		else:
			btn.disabled = true
			var locked := _tree_node_style(COLOR_SURFACE, COLOR_LINE)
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
			color = Color(COLOR_ACCENT.r, COLOR_ACCENT.g, COLOR_ACCENT.b, 0.42)
		elif profile.has(child):
			color = Color(COLOR_ACCENT.r, COLOR_ACCENT.g, COLOR_ACCENT.b, 0.72)
		elif profile.can_unlock(child):
			color = Color(COLOR_TEXT_SUB.r, COLOR_TEXT_SUB.g, COLOR_TEXT_SUB.b, 0.8)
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
	# 解锁会改技能点、也会让后继节点变成可点，整张图重刷一遍最省事。
	# 头部的等级/技能点数字在每日任务页头部，回那一页时会按实时值重新构建。
	_refresh_tree_graph()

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
	_bind_hover(key_btn, _make_style(COLOR_SURFACE, COLOR_BORDER, 5, 1))
	_set_font_colors(key_btn, COLOR_TEXT, Color.WHITE)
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
	button.add_theme_color_override("font_color", COLOR_ACCENT)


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
	var buttons: Array[Button] = []
	for i in labels.size():
		var btn := _make_button(String(labels[i]))
		btn.custom_minimum_size = Vector2(0, 36)
		btn.set_meta(meta_key, i)
		btn.pressed.connect(func() -> void: on_pick.call(i))
		row.add_child(btn)
		buttons.append(btn)
	return buttons


func _gpu_text() -> String:
	var gpu := get_node_or_null("/root/GpuBoot")
	if gpu != null and gpu.has_method("describe"):
		return String(gpu.describe())
	return "%s（Vulkan %s）" % [GameState.gpu_adapter, GameState.gpu_api]


func _on_vsync_index(choice: int) -> void:
	GameState.set_vsync(choice == 1)
	_refresh_vsync_buttons()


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
	_style_choice(_shadow_buttons, "shadow_value", GameState.shadow_quality)
	_style_choice(_gi_buttons, "gi_value", GameState.gi_mode)
	_style_choice(_rt_buttons, "rt_value", int(GameState.rt_mode))
	_style_choice(_fog_buttons, "fog_value", GameState.fog_quality)
	_style_choice(_aa_buttons, "aa_value", GameState.aa_mode)
	_style_choice(_gpu_buttons, "gpu_accel", int(GameState.gpu_accel))
	_style_choice(_gpu_index_buttons, "gpu_index", GameState.gpu_index + 1)
	if _gpu_info_label != null:
		_gpu_info_label.text = "显卡：" + _gpu_text()
		_gpu_info_label.add_theme_color_override("font_color",
				Color(1.0, 0.45, 0.4) if GameState.gpu_software else COLOR_TEXT_DESC)


func _style_choice(buttons: Array[Button], meta_key: String, current: int) -> void:
	for btn in buttons:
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
		_gpu_info_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.45))


func _on_force_high_perf() -> void:
	var gpu := get_node_or_null("/root/GpuBoot")
	if gpu == null:
		return
	var err := String(gpu.restart_with_gpu(-1, true))
	if err != "" and _gpu_info_label != null:
		_gpu_info_label.text = "强制独显失败：" + err
		_gpu_info_label.add_theme_color_override("font_color", Color(1.0, 0.5, 0.45))


func _on_volume(value: float) -> void:
	# 0% 时直接用 -80dB 静音，避免 linear_to_db(0) 返回 -inf。
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(value, 0.01) / 100.0))


func _build_status() -> Label:
	_status = Label.new()
	# 初始不写任何说明：这条只用来报连接状态和失败原因。
	_status.text = ""
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(0, 48)
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	return _status


## 小标题 + 说明 + 一条淡分隔线。
func _section(title_text: String, hint_text: String = "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)

	var label := Label.new()
	label.text = title_text
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", COLOR_TEXT_DESC)
	row.add_child(label)

	if hint_text != "":
		var hint := Label.new()
		hint.text = hint_text
		hint.add_theme_font_size_override("font_size", 12)
		hint.add_theme_color_override("font_color", COLOR_TEXT_OFF)
		row.add_child(hint)

	var line := ColorRect.new()
	line.color = COLOR_LINE
	line.custom_minimum_size = Vector2(0, 1)
	line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	line.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	line.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(line)
	return row


# ---------------------------------------------------------------- 右栏：封面展示区

func _build_cover_panel() -> Control:
	var panel := Control.new()
	panel.name = "CoverPanel"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.custom_minimum_size = Vector2(380, 0)
	panel.clip_contents = false

	var cover := TextureRect.new()
	cover.name = "Cover"
	cover.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	cover.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	cover.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cover.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	if ResourceLoader.exists(COVER_PATH):
		cover.texture = load(COVER_PATH)
	panel.add_child(cover)

	# 左侧渐变：把封面左缘融进底色，避免和左栏之间出现硬边。
	var left_mask := TextureRect.new()
	left_mask.texture = _linear_texture(
		Color(COLOR_BG.r, COLOR_BG.g, COLOR_BG.b, 0.96),
		Color(COLOR_BG.r, COLOR_BG.g, COLOR_BG.b, 0.0),
		Vector2(0, 0), Vector2(1, 0))
	left_mask.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	left_mask.stretch_mode = TextureRect.STRETCH_SCALE
	left_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left_mask.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_child(left_mask)

	# 底部渐变：文字压在这层中性黑暗角上才读得清。
	var bottom_mask := TextureRect.new()
	bottom_mask.texture = _linear_texture(
		Color(COLOR_MASK.r, COLOR_MASK.g, COLOR_MASK.b, 0.0),
		Color(COLOR_MASK.r, COLOR_MASK.g, COLOR_MASK.b, 0.92),
		Vector2(0, 0.30), Vector2(0, 1))
	bottom_mask.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	bottom_mask.stretch_mode = TextureRect.STRETCH_SCALE
	bottom_mask.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_mask.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_child(bottom_mask)

	panel.add_child(_build_cover_overlay())

	# 只画边框的框线层，盖在封面之上，边缘收得干净。
	var frame := Panel.new()
	frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	frame.add_theme_stylebox_override("panel", _make_style(Color(0, 0, 0, 0), COLOR_BORDER, 6, 1))
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_child(frame)
	return panel


func _build_cover_overlay() -> MarginContainer:
	var overlay := MarginContainer.new()
	overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_theme_constant_override("margin_left", 28)
	overlay.add_theme_constant_override("margin_right", 24)
	overlay.add_theme_constant_override("margin_top", 22)
	overlay.add_theme_constant_override("margin_bottom", 26)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	var column := VBoxContainer.new()
	column.mouse_filter = Control.MOUSE_FILTER_IGNORE
	overlay.add_child(column)

	var top := HBoxContainer.new()
	top.mouse_filter = Control.MOUSE_FILTER_IGNORE
	column.add_child(top)

	var grow := Control.new()
	grow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(grow)

	var spacer := Control.new()
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(spacer)
	return overlay


# ---------------------------------------------------------------- 按钮与卡片

func _make_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(140, 44)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.focus_mode = Control.FOCUS_NONE
	_buttons.append(button)
	return button


## 主按钮：纯琥珀色块 + 1px 同色描边（扁平，没有渐变和投影），深色字。
func _style_primary(button: Button) -> void:
	_bind_hover(button, _make_style(COLOR_ACCENT, COLOR_ACCENT, 6, 1))
	button.set_meta("pulse_ok", true)
	_set_font_colors(button, Color("#141414"), Color("#000000"))
	button.add_theme_font_size_override("font_size", 20)
	button.add_theme_stylebox_override("disabled", _make_style(COLOR_SURFACE, COLOR_LINE, 6, 1))


## 次级按钮：中性深灰块 + 1px 描边，悬停整体提亮 8%。
func _style_secondary(button: Button) -> void:
	_bind_hover(button, _make_style(COLOR_SURFACE, COLOR_BORDER, 6, 1))
	_set_font_colors(button, COLOR_TEXT, Color.WHITE)
	button.add_theme_font_size_override("font_size", 16)
	button.add_theme_stylebox_override("disabled", _make_style(COLOR_SURFACE, COLOR_LINE, 6, 1))


## 房间模式按钮：选中 = 琥珀 1px 描边 + 琥珀字 + 中性深底，未选 = 灰阶。
func _style_mode_button(button: Button, selected: bool) -> void:
	var bg := COLOR_SELECTED if selected else COLOR_SURFACE
	var border := COLOR_ACCENT if selected else COLOR_BORDER
	_bind_hover(button, _make_style(bg, border, 6, 1))
	_set_font_colors(button, COLOR_ACCENT if selected else COLOR_TEXT_SUB, Color.WHITE)
	button.add_theme_font_size_override("font_size", 14)
	button.add_theme_stylebox_override("disabled", _make_style(COLOR_SURFACE, COLOR_LINE, 6, 1))


## 行动模式卡：target_page 为空是未开放占位，非空是已接通、可点击的入口。
func _make_mode_card(mode_id: String, title_text: String, target_page := "") -> Button:
	var available := target_page != ""
	var card := Button.new()
	card.name = "ModeCard_" + mode_id
	card.focus_mode = Control.FOCUS_NONE
	card.disabled = not available
	card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if available else Control.CURSOR_ARROW
	card.custom_minimum_size = Vector2(184, 92)
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.set_meta("mode_id", mode_id)
	if available:
		_bind_hover(card, _make_style(COLOR_SURFACE, COLOR_BORDER, 6, 1))
	else:
		var dim := _make_style(COLOR_SURFACE, COLOR_LINE, 6, 1)
		for state in ["normal", "hover", "pressed", "focus", "disabled"]:
			card.add_theme_stylebox_override(state, dim)

	var pad := MarginContainer.new()
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_theme_constant_override("margin_left", 14)
	pad.add_theme_constant_override("margin_right", 12)
	pad.add_theme_constant_override("margin_top", 12)
	pad.add_theme_constant_override("margin_bottom", 10)
	pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	card.add_child(pad)

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 6)
	pad.add_child(box)

	var head := HBoxContainer.new()
	head.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_theme_constant_override("separation", 6)
	box.add_child(head)

	var title := Label.new()
	title.text = title_text
	title.add_theme_font_size_override("font_size", 17)
	title.add_theme_color_override("font_color", COLOR_TEXT if available else COLOR_TEXT_OFF)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	head.add_child(title)

	var grow := Control.new()
	grow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(grow)

	if not available:
		var badge := Label.new()
		badge.text = "敬请期待"
		badge.add_theme_font_size_override("font_size", 11)
		badge.add_theme_color_override("font_color", COLOR_TEXT_OFF)
		badge.add_theme_stylebox_override("normal", _chip_style())
		badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
		head.add_child(badge)

	if available:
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
		if button.has_meta("normal_style"):
			# 恢复常态色（悬停提亮过的底色要收回来）并解除 hover 换的样式。
			var style := button.get_meta("normal_style") as StyleBoxFlat
			if style != null and button.has_meta("base_bg"):
				style.bg_color = button.get_meta("base_bg")
			if enabled:
				button.add_theme_stylebox_override("normal", style)


func _on_mode(mode: String) -> void:
	_game_mode = mode
	_refresh_mode_buttons()


## 选中的模式换成琥珀描边态，其余压成灰；不维护高亮表，直接整体重刷。
func _refresh_mode_buttons() -> void:
	for button in _mode_buttons:
		var id := String(button.get_meta("mode_id", "coop"))
		_style_mode_button(button, id == _game_mode)


# ---------------------------------------------------------------- 样式工具

## 扁平的 StyleBox：只有底色 + 1px 描边 + 圆角，没有渐变/发光/投影。
func _make_style(bg: Color, border: Color, radius: int = 6, border_width: int = 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 9
	style.content_margin_bottom = 9
	return style


func _input_style(focused: bool) -> StyleBoxFlat:
	var border := Color("#555555") if focused else COLOR_BORDER
	var style := _make_style(COLOR_SURFACE_HI, border, 6, 1)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 8
	style.content_margin_bottom = 8
	return style


func _chip_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = COLOR_SELECTED
	style.border_color = COLOR_BORDER
	style.set_border_width_all(1)
	style.set_corner_radius_all(4)
	style.content_margin_left = 7
	style.content_margin_right = 7
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	return style


## 悬停：同一块 StyleBox 的底色用 Tween 提亮 8%（0.08s），离开时缓回原色。
## 同一份样式同时挂给 normal/hover/pressed，靠缩放表达按下，不再换色。
## 顺带把按下/回弹的 Tween 接到 button_down / button_up / pressed 上 —— 这些连接
## 都在业务回调（_on_single 等）之前建立，所以动画先响应、回调照常执行。
func _bind_hover(button: Button, normal: StyleBoxFlat) -> void:
	var hover := normal.duplicate() as StyleBoxFlat
	hover.bg_color = normal.bg_color.lightened(HOVER_LIFT)
	button.set_meta("normal_style", normal)
	button.set_meta("hover_style", hover)
	button.set_meta("base_bg", normal.bg_color)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", normal)
	button.add_theme_stylebox_override("pressed", normal)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	_bind_click_anim(button)
	if button.has_meta("hover_bound"):
		return
	button.set_meta("hover_bound", true)
	button.mouse_entered.connect(_on_button_hover.bind(button, true))
	button.mouse_exited.connect(_on_button_hover.bind(button, false))


func _on_button_hover(button: Button, entered: bool) -> void:
	if button.disabled or not button.has_meta("base_bg"):
		return
	var style := button.get_meta("normal_style") as StyleBoxFlat
	if style == null:
		return
	var base: Color = button.get_meta("base_bg")
	var target := base.lightened(HOVER_LIFT) if entered else base
	if button.has_meta("style_tween"):
		var running: Tween = button.get_meta("style_tween")
		if running != null and running.is_valid():
			running.kill()
	var tween := button.create_tween()
	button.set_meta("style_tween", tween)
	tween.tween_property(style, "bg_color", target, HOVER_TIME).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)


## 按下动画接线：pivot_offset 居中以中心缩放，窗口/容器改尺寸时重算。
func _bind_click_anim(button: Button) -> void:
	if button.has_meta("anim_bound"):
		return
	button.set_meta("anim_bound", true)
	button.pivot_offset = button.size * 0.5
	button.resized.connect(_on_button_resized.bind(button))
	button.button_down.connect(_on_button_down.bind(button))
	button.button_up.connect(_on_button_up.bind(button))
	button.pressed.connect(_on_button_accepted.bind(button))


func _on_button_resized(button: Button) -> void:
	button.pivot_offset = button.size * 0.5


## 取一条新 Tween 前先杀掉上一条，避免连点叠加；镜头式动画全程只创建这两类 Tween。
func _new_tween(button: Button) -> Tween:
	if button.has_meta("anim_tween"):
		var running: Tween = button.get_meta("anim_tween")
		if running != null and running.is_valid():
			running.kill()
	button.pivot_offset = button.size * 0.5
	var tween := button.create_tween()
	button.set_meta("anim_tween", tween)
	return tween


func _on_button_down(button: Button) -> void:
	if button.disabled:
		return
	_new_tween(button).tween_property(button, "scale", Vector2.ONE * PRESS_SCALE, PRESS_TIME) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _on_button_up(button: Button) -> void:
	if button.disabled:
		return
	_new_tween(button).tween_property(button, "scale", Vector2.ONE, PRESS_TIME) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)


## 主按钮点击瞬间多一次 1.0 → 1.03 → 1.0 的脉冲（0.12s），只走一次不循环。
## 先于业务回调被调用：信号连接顺序决定了它在 _on_single 之前。
func _on_button_accepted(button: Button) -> void:
	if button.disabled or not button.has_meta("pulse_ok"):
		return
	button.scale = Vector2.ONE
	var tween := _new_tween(button)
	tween.tween_property(button, "scale", Vector2.ONE * PULSE_SCALE, PULSE_TIME) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	tween.tween_property(button, "scale", Vector2.ONE, PULSE_TIME) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)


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


## 继续游戏：把最近写过的那个槽读回来，然后照常进单人局。
func _on_continue() -> void:
	if _joining:
		return
	var slot := SaveSystem.latest_slot()
	if slot <= 0:
		return
	if not SaveSystem.load(slot):
		return
	_on_single()


## 没有存档就把"继续游戏"灰掉，避免点了没反应。
func _refresh_continue() -> void:
	if _continue_btn == null:
		return
	_continue_btn.disabled = SaveSystem.latest_slot() <= 0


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
	var err := Net.join(ip)
	if err != OK:
		Net.leave()
		_status.text = "加入失败：%s" % error_string(err)
		return

	_joining = true
	_set_buttons(false)
	_status.text = "正在连接 %s:7777 ..." % ip
	var ok := await _wait_for_seed(JOIN_TIMEOUT)
	if not is_inside_tree():
		return
	if ok:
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
		reason = "连接超时。两台机器时这里要填主机的局域网地址，本机是 %s" % _lan_ip()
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
