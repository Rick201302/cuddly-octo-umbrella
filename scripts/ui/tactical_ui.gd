class_name TacticalUI
extends RefCounted

## 统一界面主题：冷调石墨底 + 琥珀强调 + 语义色，直角、扁平、硬朗。
## 所有前端（大厅、部署台、终端、背包、结算、手册、暂停等）共用这一套：
## 改这里 = 全局风格一起升级，避免每个页面各写一套颜色和按钮状态。
##
## 设计口径：
## - 层级靠"底色明度差 + 1px 描边"表达，不用渐变、发光和高斯模糊；
## - 强调色琥珀只给"当前选中"与主操作（全屏不超过三五处），
##   悬停用琥珀暗描边提示"这里能点"，键盘焦点用 2px 亮琥珀环；
## - 禁用态仍有可读对比度：看得清有个控件，只是现在不能点；
## - 输入框/槽位用更深的 SURFACE_INSET，像凹进去的槽，和卡片区自然分开。

## 背景遮罩：盖在 3D 画面 / 背景场景上的那层。
const BG_DIM := Color(0.016, 0.021, 0.029, 0.90)
## 面板底：比背景亮一档，让面板从背景里浮出来。
## 带一点透明度：底下的背景场景能透出来，但文字对比度仍然足够。
const SURFACE := Color(0.045, 0.057, 0.071, 0.94)
## 卡片 / 按钮底：再亮一档，按钮因此和面板底有层级差。
const SURFACE_CARD := Color(0.068, 0.085, 0.104, 1.0)
## 悬停底：提亮一档，并配合琥珀暗描边表达"可点"。
const SURFACE_HOVER := Color(0.108, 0.133, 0.160, 1.0)
## 按下底：强调色的暗化版，按下有反馈但不闪。
const SURFACE_PRESSED := Color(0.40, 0.30, 0.125, 1.0)
const SURFACE_DISABLED := Color(0.050, 0.062, 0.077, 1.0)
## 输入框/槽位内嵌底：比面板更暗，像凹进去的槽。
const SURFACE_INSET := Color(0.030, 0.039, 0.050, 1.0)
## 常规描边：低对比，让内容而不是线框成为视觉主体。
const BORDER := Color(0.250, 0.300, 0.352, 1.0)
## 更强描边：悬停/激活容器用。
const BORDER_STRONG := Color(0.365, 0.425, 0.485, 1.0)
## 更弱的描边：面板外框、分隔线。
const BORDER_SUBTLE := Color(0.150, 0.185, 0.222, 1.0)
## 强调色：琥珀。只用在"当前选中"和主操作上，全屏不超过三五处。
const ACCENT := Color(0.96, 0.71, 0.24, 1.0)
const ACCENT_HOVER := Color(1.0, 0.81, 0.39, 1.0)
## 强调色压暗版：选中项描边、进度条底。
const ACCENT_DIM := Color(0.52, 0.385, 0.145, 1.0)
const ACCENT_BG := Color(0.96, 0.71, 0.24, 1.0)
const ACCENT_BG_HOVER := Color(1.0, 0.81, 0.39, 1.0)
## 键盘焦点环：2px 亮琥珀。
const FOCUS_RING := Color(1.0, 0.82, 0.40, 1.0)
## 文本选中高亮（输入框 / 富文本）。
const SELECTION := Color(0.96, 0.71, 0.24, 0.38)
## 文字：正文最亮，往下五档递减。
const TEXT_PRIMARY := Color(0.94, 0.955, 0.968, 1.0)
const TEXT_MUTED := Color(0.715, 0.758, 0.795, 1.0)
const TEXT_DIM := Color(0.535, 0.583, 0.630, 1.0)
## 禁用文字比正文暗、但必须仍然可读：部署页里"未购买/需解锁"还要被 modulate 再压一层。
const TEXT_DISABLED := Color(0.415, 0.460, 0.505, 1.0)
const TEXT_FAINT := Color(0.295, 0.335, 0.380, 1.0)
## 反白字：压在琥珀 / 亮底上的深色字。
const TEXT_DARK := Color(0.035, 0.042, 0.052, 1.0)

## 语义色：只在真正表达状态的场合用（报错、已拥有、通过、提醒）。
const DANGER := Color(0.94, 0.375, 0.32, 1.0)
const SUCCESS := Color(0.40, 0.79, 0.54, 1.0)
const INFO := Color(0.42, 0.69, 0.93, 1.0)
const WARN := Color(0.95, 0.62, 0.22, 1.0)

## 字号阶梯：界面里只允许用这几档，避免每个文件各写一套。
## 正文 14px 起（中文小字在 13px 以下笔画会糊），小标注才用 11/12。
const FONT_XS := 11
const FONT_SM := 12
const FONT_BODY := 14
const FONT_MD := 15
const FONT_LG := 17
const FONT_TITLE := 28
const FONT_HERO := 60

## 间距阶梯（px）。
const GAP_XS := 4
const GAP_S := 8
const GAP_M := 12
const GAP_L := 20
const PAGE_PAD := 24
## 常规按钮的固定高度，保持同一列按钮上下沿对齐。
const BTN_H := 34

static var _cached_theme: Theme = null


static func get_theme() -> Theme:
	if _cached_theme != null:
		return _cached_theme
	var t := Theme.new()

	# PanelContainer：面板底 + 弱描边。
	t.set_stylebox("panel", "PanelContainer", make_box(SURFACE, BORDER_SUBTLE, 0, 1, 0, 0))

	# Button：卡片底 + 弱描边；悬停提亮并换琥珀暗描边；
	# 按下压成琥珀暗底；焦点留 2px 亮琥珀环（键盘/手柄操作时知道光标在哪）。
	var btn_norm := make_box(SURFACE_CARD, BORDER_SUBTLE, 0, 1, 14, 7)
	btn_norm.border_width_bottom = 2
	var btn_hover := make_box(SURFACE_HOVER, ACCENT_DIM, 0, 1, 14, 7)
	var btn_press := make_box(SURFACE_PRESSED, ACCENT, 0, 1, 14, 7)
	var btn_dis := make_box(SURFACE_DISABLED, BORDER_SUBTLE, 0, 1, 14, 7)
	var btn_focus := make_box(Color.TRANSPARENT, FOCUS_RING, 0, 2, 0, 0)
	t.set_stylebox("normal", "Button", btn_norm)
	t.set_stylebox("hover", "Button", btn_hover)
	t.set_stylebox("pressed", "Button", btn_press)
	t.set_stylebox("disabled", "Button", btn_dis)
	t.set_stylebox("focus", "Button", btn_focus)
	t.set_color("font_color", "Button", TEXT_PRIMARY)
	t.set_color("font_hover_color", "Button", TEXT_PRIMARY)
	t.set_color("font_focus_color", "Button", TEXT_PRIMARY)
	t.set_color("font_pressed_color", "Button", ACCENT_HOVER)
	t.set_color("font_hover_pressed_color", "Button", ACCENT_HOVER)
	t.set_color("font_disabled_color", "Button", TEXT_DISABLED)

	# OptionButton 复用 Button 外观
	t.set_stylebox("normal", "OptionButton", btn_norm)
	t.set_stylebox("hover", "OptionButton", btn_hover)
	t.set_stylebox("pressed", "OptionButton", btn_press)
	t.set_stylebox("disabled", "OptionButton", btn_dis)
	t.set_stylebox("focus", "OptionButton", btn_focus)
	t.set_color("font_color", "OptionButton", TEXT_PRIMARY)
	t.set_color("font_hover_color", "OptionButton", TEXT_PRIMARY)
	t.set_color("font_focus_color", "OptionButton", TEXT_PRIMARY)
	t.set_color("font_pressed_color", "OptionButton", ACCENT_HOVER)
	t.set_color("font_disabled_color", "OptionButton", TEXT_DISABLED)

	# PopupMenu（下拉展开）：卡片底 + 常规描边，悬停琥珀底深字，分隔线走弱描边。
	t.set_stylebox("panel", "PopupMenu", make_box(SURFACE_CARD, BORDER, 0, 1, 6, 6))
	t.set_stylebox("hover", "PopupMenu", make_box(ACCENT, ACCENT, 0, 0, 6, 3))
	var sep := StyleBoxLine.new()
	sep.color = BORDER_SUBTLE
	sep.thickness = 1
	t.set_stylebox("separator", "PopupMenu", sep)
	t.set_color("font_color", "PopupMenu", TEXT_PRIMARY)
	t.set_color("font_hover_color", "PopupMenu", TEXT_DARK)
	t.set_color("font_disabled_color", "PopupMenu", TEXT_DISABLED)
	t.set_color("font_separator_color", "PopupMenu", TEXT_DIM)

	# LineEdit：内嵌槽底；聚焦时换成 2px 亮琥珀描边。
	t.set_stylebox("normal", "LineEdit", make_box(SURFACE_INSET, BORDER, 0, 1, 9, 6))
	t.set_stylebox("focus", "LineEdit", make_box(SURFACE_INSET, FOCUS_RING, 0, 2, 9, 6))
	t.set_stylebox("read_only", "LineEdit", make_box(SURFACE_DISABLED, BORDER_SUBTLE, 0, 1, 9, 6))
	t.set_color("font_color", "LineEdit", TEXT_PRIMARY)
	t.set_color("font_placeholder_color", "LineEdit", TEXT_DIM)
	t.set_color("font_uneditable_color", "LineEdit", TEXT_DISABLED)
	t.set_color("caret_color", "LineEdit", ACCENT)
	t.set_color("selection_color", "LineEdit", SELECTION)

	# HSlider：内嵌轨道 + 琥珀暗填充段，滑块位置一眼可读。
	t.set_stylebox("slider", "HSlider", make_box(SURFACE_INSET, BORDER, 0, 1, 0, 3))
	var sl_fill := make_box(ACCENT_DIM, ACCENT_DIM, 0, 0, 0, 3)
	t.set_stylebox("grabber_area", "HSlider", sl_fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", sl_fill)

	# ProgressBar：内嵌槽 + 琥珀填充。
	t.set_stylebox("background", "ProgressBar", make_box(SURFACE_INSET, BORDER, 0, 1, 0, 0))
	t.set_stylebox("fill", "ProgressBar", make_box(ACCENT, ACCENT, 0, 0, 0, 0))
	t.set_color("font_color", "ProgressBar", TEXT_PRIMARY)

	# VScrollBar / HScrollBar：轨道隐进面板，滑块常态灰、悬停/按下转琥珀暗。
	var sb_track := make_box(SURFACE_INSET, Color.TRANSPARENT, 0, 0, 3, 0)
	var sb_grab := make_box(BORDER_STRONG, Color.TRANSPARENT, 0, 0, 3, 0)
	var sb_grab_hi := make_box(ACCENT_DIM, Color.TRANSPARENT, 0, 0, 3, 0)
	for bar in ["VScrollBar", "HScrollBar"]:
		t.set_stylebox("scroll", bar, sb_track)
		t.set_stylebox("grabber", bar, sb_grab)
		t.set_stylebox("grabber_highlight", bar, sb_grab_hi)
		t.set_stylebox("grabber_pressed", bar, sb_grab_hi)

	# HSeparator / VSeparator：统一 1px 弱描边分隔线。
	var hsep := StyleBoxLine.new()
	hsep.color = BORDER_SUBTLE
	hsep.thickness = 1
	t.set_stylebox("separator", "HSeparator", hsep)
	var vsep := StyleBoxLine.new()
	vsep.color = BORDER_SUBTLE
	vsep.thickness = 1
	vsep.vertical = true
	t.set_stylebox("separator", "VSeparator", vsep)

	# Label / RichTextLabel
	t.set_color("font_color", "Label", TEXT_PRIMARY)
	t.set_color("default_color", "RichTextLabel", TEXT_PRIMARY)
	t.set_color("selection_color", "RichTextLabel", SELECTION)

	# Tooltip：卡片底 + 描边，文字保持正文色。
	t.set_stylebox("panel", "TooltipPanel", make_box(SURFACE_CARD, BORDER, 0, 1, 10, 6))
	t.set_color("font_color", "TooltipLabel", TEXT_PRIMARY)

	# CheckBox / CheckButton：别用引擎默认蓝，跟整套配色走。
	for cls in ["CheckBox", "CheckButton"]:
		t.set_color("font_color", cls, TEXT_PRIMARY)
		t.set_color("font_hover_color", cls, TEXT_PRIMARY)
		t.set_color("font_pressed_color", cls, ACCENT_HOVER)
		t.set_color("font_hover_pressed_color", cls, ACCENT_HOVER)
		t.set_color("font_focus_color", cls, TEXT_PRIMARY)
		t.set_color("font_disabled_color", cls, TEXT_DISABLED)
		t.set_stylebox("focus", cls, btn_focus)

	_cached_theme = t
	return t


## 扁平方框。圆角参数保留给旧调用方，但一律按 0 处理：整套界面是直角。
static func make_box(bg: Color, border: Color, _radius: int = 0,
		border_w: int = 1, pad_x: int = 12, pad_y: int = 6) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(border_w)
	sb.set_corner_radius_all(0)
	sb.anti_aliasing = false
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	return sb


## 主按钮：琥珀底深字，是整套界面里唯一的大面积亮色；悬停加亮描边，聚焦有焦点环。
static func style_primary_button(btn: Button, _radius: int = 0) -> void:
	if btn == null:
		return
	btn.add_theme_stylebox_override("normal", make_box(ACCENT, ACCENT, 0, 1, 14, 7))
	btn.add_theme_stylebox_override("hover", make_box(ACCENT_HOVER, FOCUS_RING, 0, 1, 14, 7))
	btn.add_theme_stylebox_override("pressed", make_box(ACCENT_DIM, ACCENT_DIM, 0, 1, 14, 7))
	btn.add_theme_stylebox_override("disabled", make_box(SURFACE_DISABLED,
			BORDER_SUBTLE, 0, 1, 14, 7))
	btn.add_theme_stylebox_override("focus", make_box(Color.TRANSPARENT, FOCUS_RING, 0, 2, 0, 0))
	btn.add_theme_color_override("font_color", TEXT_DARK)
	btn.add_theme_color_override("font_hover_color", TEXT_DARK)
	btn.add_theme_color_override("font_focus_color", TEXT_DARK)
	btn.add_theme_color_override("font_pressed_color", TEXT_DARK)
	btn.add_theme_color_override("font_disabled_color", TEXT_DISABLED)


## 一级分页：选中 = 琥珀底深字；未选中走主题默认（悬停自动有琥珀暗描边）。
static func style_tab_button(btn: Button, active: bool) -> void:
	if btn == null:
		return
	if active:
		var norm := make_box(ACCENT, ACCENT, 0, 1, 12, 5)
		var hov := make_box(ACCENT_HOVER, ACCENT_HOVER, 0, 1, 12, 5)
		btn.add_theme_stylebox_override("normal", norm)
		btn.add_theme_stylebox_override("hover", hov)
		btn.add_theme_stylebox_override("pressed", norm)
		btn.add_theme_stylebox_override("focus", make_box(Color.TRANSPARENT, FOCUS_RING, 0, 2, 0, 0))
		btn.add_theme_color_override("font_color", TEXT_DARK)
		btn.add_theme_color_override("font_hover_color", TEXT_DARK)
		btn.add_theme_color_override("font_focus_color", TEXT_DARK)
		btn.add_theme_color_override("font_pressed_color", TEXT_DARK)
	else:
		btn.remove_theme_stylebox_override("normal")
		btn.remove_theme_stylebox_override("hover")
		btn.remove_theme_stylebox_override("pressed")
		btn.remove_theme_stylebox_override("focus")
		btn.remove_theme_color_override("font_color")
		btn.remove_theme_color_override("font_hover_color")
		btn.remove_theme_color_override("font_focus_color")
		btn.remove_theme_color_override("font_pressed_color")
	btn.modulate = Color.WHITE


## 选项按钮：选中 = 琥珀描边 + 琥珀字（不反白，避免满屏亮块）；未选中走主题默认。
static func style_choice_button(btn: Button, selected: bool) -> void:
	if btn == null:
		return
	if selected:
		var norm := make_box(SURFACE_PRESSED, ACCENT, 0, 1, 9, 4)
		var hov := make_box(SURFACE_PRESSED, ACCENT_HOVER, 0, 1, 9, 4)
		btn.add_theme_stylebox_override("normal", norm)
		btn.add_theme_stylebox_override("hover", hov)
		btn.add_theme_stylebox_override("pressed", norm)
		btn.add_theme_stylebox_override("focus", make_box(Color.TRANSPARENT, FOCUS_RING, 0, 2, 0, 0))
		btn.add_theme_color_override("font_color", ACCENT_HOVER)
		btn.add_theme_color_override("font_hover_color", ACCENT_HOVER)
		btn.add_theme_color_override("font_focus_color", ACCENT_HOVER)
		btn.add_theme_color_override("font_pressed_color", ACCENT_HOVER)
	else:
		btn.remove_theme_stylebox_override("normal")
		btn.remove_theme_stylebox_override("hover")
		btn.remove_theme_stylebox_override("pressed")
		btn.remove_theme_stylebox_override("focus")
		btn.remove_theme_color_override("font_color")
		btn.remove_theme_color_override("font_hover_color")
		btn.remove_theme_color_override("font_focus_color")
		btn.remove_theme_color_override("font_pressed_color")
	btn.modulate = Color.WHITE


static func style_card(panel: PanelContainer, pad_x: int = 12, pad_y: int = 10) -> void:
	if panel == null:
		return
	panel.add_theme_stylebox_override("panel",
		make_box(SURFACE_CARD, BORDER_SUBTLE, 0, 1, pad_x, pad_y))


## 侧栏：只留一条左侧竖线，不再给整栏套封闭边框。
## 栏高由父容器拉满、内容却只到一半时，四周闭合的 1px 边框会露出一大块空方框，
## 看起来像界面没加载完；一条竖线则明确表达"这里是右栏，下面是留白"。
static func style_sidebar(panel: PanelContainer, pad_x: int = 14, pad_y: int = 0) -> void:
	if panel == null:
		return
	var sb := StyleBoxFlat.new()
	sb.bg_color = SURFACE
	sb.border_color = BORDER_SUBTLE
	sb.set_border_width_all(0)
	sb.border_width_left = 1
	sb.set_corner_radius_all(0)
	sb.anti_aliasing = false
	sb.content_margin_left = pad_x
	sb.content_margin_right = 0
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	panel.add_theme_stylebox_override("panel", sb)


static func style_hud_card(panel: PanelContainer, pad_x: int = 12, pad_y: int = 8) -> void:
	if panel == null:
		return
	panel.add_theme_stylebox_override("panel",
		make_box(Color(0.016, 0.022, 0.030, 0.74), BORDER_SUBTLE, 0, 1, pad_x, pad_y))


## 1px 分隔线：界面里所有"区段之间"的分隔都走这一个入口。
static func hline(color: Color = BORDER_SUBTLE) -> ColorRect:
	var rect := ColorRect.new()
	rect.color = color
	rect.custom_minimum_size = Vector2(0, 1)
	rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return rect
