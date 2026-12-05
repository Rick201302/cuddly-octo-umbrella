class_name GearPanel
extends Control

## 建造模式面板。只在玩家按 B 打开建造模式时显示（用户要求：只有建造模式才出这个 UI）。
##
## 后端只给数据：player.deployer.can_place() / is_placing() / place_progress()、
## player.equipment.state()、GameState 的库存与上限。这一层只读不写。
##
## 手持道具（盾牌/断线钳/测距仪）不再有 HUD 卡片：举盾看模型与观察窗裂纹，
## 剪切/测距进度由镜内或交互反馈给出，避免屏幕上再挂一块常驻面板。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

## 放置失败原因 → 中文。reason 是后端稳定的英文键，翻译只发生在这里。
const PLACE_REASONS := {
	"no_selected": "未选择部署物",
	"not_alive": "已阵亡",
	"out_of_stock": "已用完",
	"limit": "已达上限",
	"no_ground": "前方没有地面",
	"too_steep": "地面太陡",
	"too_close": "离得太近",
	"blocked": "无法放置",
	"spawn_failed": "放置失败",
}

## 测距失败原因 → 中文（保留给 HUD/自检调用）。
const MEASURE_REASONS := {
	"no_target": "没有测到目标",
	"cooldown": "冷却中",
	"not_holding": "未手持测距仪",
	"no_player": "状态异常",
}

## 剪切失败原因 → 中文。
const CUT_REASONS := {
	"no_cuttable": "附近没有可剪的障碍",
	"not_holding": "未手持断线钳",
}

## 举盾失败原因 → 中文。
const SHIELD_REASONS := {
	"not_holding": "未手持盾牌",
	"broken": "盾牌已碎裂",
}

var _card: PanelContainer
var _title_label: Label
var _head_hint: Label
var _item_label: Label
var _state_label: Label
var _stock_label: Label
var _place_bar: ProgressBar
var _hint_label: Label
## 键位提示的刷新计时：半秒一次足够跟得上改键。
var _hint_timer := 0.0


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()
	visible = false


func _build() -> void:
	_card = PanelContainer.new()
	_card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	TacticalUIScript.style_hud_card(_card, 12, 9)
	_card.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_card)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	_card.add_child(box)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	box.add_child(head)
	_title_label = _label("建造模式", 12, TacticalUIScript.TEXT_MUTED)
	head.add_child(_title_label)
	_head_hint = _label("", 11, TacticalUIScript.TEXT_FAINT)
	_head_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_head_hint.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(_head_hint)

	_item_label = _label("未选择", 16, TacticalUIScript.TEXT_PRIMARY)
	box.add_child(_item_label)

	_state_label = _label("", 12, TacticalUIScript.TEXT_MUTED)
	box.add_child(_state_label)

	_place_bar = _make_bar(TacticalUIScript.ACCENT)
	box.add_child(_place_bar)

	_stock_label = _label("", 11, TacticalUIScript.TEXT_FAINT)
	box.add_child(_stock_label)

	_hint_label = _label("", 11, TacticalUIScript.TEXT_FAINT)
	box.add_child(_hint_label)
	_refresh_key_hint()


## 键位从 InputMap 读实际绑定：玩家在按键映射页改键，这里跟着变。
func _refresh_key_hint() -> void:
	var build_key := _key_text("build_mode", "T")
	var gear_key := _key_text("equip_gear", "Y")
	if _head_hint != null:
		_head_hint.text = "%s 关闭" % build_key
	if _hint_label != null:
		_hint_label.text = ""


func _key_text(action: String, fallback: String) -> String:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var key := ev as InputEventKey
			var code: int = key.physical_keycode
			if code == 0:
				code = key.keycode
			if code != 0:
				var text := OS.get_keycode_string(code)
				return "Esc" if text == "Escape" else text
	return fallback


func _process(delta: float) -> void:
	_hint_timer -= delta
	if _hint_timer > 0.0:
		return
	_hint_timer = 0.5
	_refresh_key_hint()


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


func _make_bar(fill: Color) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 6)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.add_theme_stylebox_override("background",
			TacticalUIScript.make_box(Color(0, 0, 0, 0.72), TacticalUIScript.BORDER_SUBTLE, 0, 1, 0, 0))
	bar.add_theme_stylebox_override("fill",
			TacticalUIScript.make_box(fill, fill, 0, 0, 0, 0))
	return bar


# ================================================================ 刷新

func clear() -> void:
	visible = false
	_item_label.text = "未选择"
	_state_label.text = ""
	_stock_label.text = ""
	_place_bar.visible = false


## deploy_state 见 HUD 的 _collect_deploy_state()：含 build_mode / selected / check /
## stock / placed / limit / available / placing / progress。
func refresh(_equip_state: Dictionary, deploy_state: Dictionary) -> void:
	if _card == null:
		return
	var build_mode := bool(deploy_state.get("build_mode", false))
	visible = build_mode
	if not build_mode:
		return
	_refresh_deploy(deploy_state)


func _refresh_deploy(deploy_state: Dictionary) -> void:
	var selected := String(deploy_state.get("selected", ""))
	var check: Dictionary = deploy_state.get("check", {})
	var ok := bool(check.get("ok", false))
	var stock := int(deploy_state.get("stock", 0))
	var placed := int(deploy_state.get("placed", 0))
	var total_limit := int(deploy_state.get("limit", 0))
	var placing := bool(deploy_state.get("placing", false))
	var progress := float(deploy_state.get("progress", 0.0))

	_place_bar.visible = placing
	_place_bar.max_value = 1.0
	_place_bar.value = progress

	_stock_label.text = "剩余 %d　已放 %d / %d" % [stock, placed, total_limit]
	if selected == "":
		_item_label.text = "未选择"
		_item_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
		var available: Array = deploy_state.get("available", [])
		if available.is_empty():
			_state_label.text = "没有可部署的物品"
			_state_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
		else:
			_state_label.text = "按 %s 选择" % _key_text("deploy_place", "Z")
			_state_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
		return

	_item_label.text = String(deploy_state.get("name", selected))
	_item_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	if placing:
		_state_label.text = "放置中 %d%%" % int(progress * 100.0)
		_state_label.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	elif ok:
		_state_label.text = "可放置 · %.1f m" % float(check.get("distance", 0.0))
		_state_label.add_theme_color_override("font_color", TacticalUIScript.SUCCESS)
	else:
		_state_label.text = "不能放置：%s" % place_reason(String(check.get("reason", "")))
		_state_label.add_theme_color_override("font_color", TacticalUIScript.DANGER)


# ================================================================ 文案

## 面板上显示的关键行拼成一段，给自检脚本用。
func panel_text() -> String:
	return " | ".join([
		_item_label.text, _state_label.text, _stock_label.text, _hint_label.text])


static func place_reason(reason: String) -> String:
	if reason == "":
		return "未知原因"
	return String(PLACE_REASONS.get(reason, reason))


static func measure_reason(reason: String) -> String:
	if reason == "":
		return "未知原因"
	return String(MEASURE_REASONS.get(reason, reason))


static func cut_reason(reason: String) -> String:
	if reason == "":
		return "未知原因"
	return String(CUT_REASONS.get(reason, reason))


static func shield_reason(reason: String) -> String:
	if reason == "":
		return "未知原因"
	return String(SHIELD_REASONS.get(reason, reason))
