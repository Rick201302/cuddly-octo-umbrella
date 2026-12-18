extends "res://scripts/ui/terminal/terminal_app.gd"

## INS：出战前买本局的保单。现金合同险每局最多两张；装备返还险另限一张，
## 第 10 张主线合同之后才在桌面上出现。
## 选择存在 GameState.insurance_ids，部署台随整备费一起扣，结算时自动理赔。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const InsuranceScript := preload("res://scripts/game/insurance.gd")

var _head: Label
var _list: VBoxContainer


static func _pct(rate: float) -> String:
	return "%d%%" % int(round(rate * 100.0))


## 一张保单的确定算术：保费怎么从基准价与连续存活折扣算出来，赔付怎么按比例与上限算。
## 只列合同写死的比例/固定额/上限，不写任何概率。
static func policy_formula(id: String, basis: Dictionary, streak_mult: float, premium: int) -> String:
	var def := InsuranceScript.policy(id)
	if def.is_empty():
		return ""
	var deposit := int(basis.get("deposit", 0))
	var gear := int(basis.get("gear_value", 0))
	var pay := int(basis.get("pay", 0))
	var equipment := int(basis.get("equipment_value", 0))
	var lines: Array[String] = []
	if def.has("flat"):
		lines.append("保费：固定 $%d × 折扣 ×%.2f = $%d" % [int(def.get("flat", 0)), streak_mult, premium])
	else:
		var rate_pct := _pct(float(def.get("rate", 0.0)))
		match id:
			"deposit":
				lines.append("保费：押金 $%d × %s × 折扣 ×%.2f = $%d" % [deposit, rate_pct, streak_mult, premium])
			"gear":
				lines.append("保费：受保物资 $%d × %s × 折扣 ×%.2f = $%d" % [gear, rate_pct, streak_mult, premium])
			"contract":
				lines.append("保费：预计佣金 $%d × %s × 折扣 ×%.2f = $%d" % [pay, rate_pct, streak_mult, premium])
			"equipment":
				lines.append("保费：被保枪械+配件 $%d × %s × 折扣 ×%.2f = $%d" % [equipment, rate_pct, streak_mult, premium])
			_:
				lines.append("保费：$%d" % premium)
	match id:
		"deposit":
			lines.append("阵亡赔付：押金 $%d × %s = $%d" % [
				deposit, _pct(float(def.get("claim_rate", 0.0))),
				InsuranceScript.claim("deposit", deposit)])
		"gear":
			var claim_rate := float(def.get("claim_rate", 0.0))
			var raw := int(round(float(maxi(gear, 0)) * claim_rate))
			var cap := int(def.get("claim_cap", 0))
			var paid := InsuranceScript.claim("gear", gear)
			lines.append("阵亡赔付：受保物资 $%d × %s = $%d，单局上限 $%d，实赔 $%d" % [
				gear, _pct(claim_rate), raw, cap, paid])
		"liability":
			lines.append("阵亡赔付：本次公司追责 × %s 全额抵掉（记入欠款 $0，不发现金）" % _pct(float(def.get("claim_rate", 0.0))))
		"contract":
			lines.append("合同失败：不计失败次数，同一张可免费重打 1 次（不发现金）")
		"medical":
			lines.append("带伤返回赔付：治疗费 × %s，单局上限 $%d（超过上限按 $%d 封顶）" % [
				_pct(float(def.get("claim_rate", 0.0))),
				int(def.get("claim_cap", 0)), int(def.get("claim_cap", 0))])
		"equipment":
			lines.append("阵亡返还：被保枪械与配件原物延迟 %d 局送回物资库（不折现、每局限 %d 件）" % [
				InsuranceScript.EQUIPMENT_RETURN_DELAY, InsuranceScript.EQUIPMENT_ITEM_CAP])
	return "\n".join(lines)


func _build() -> void:
	_head = Label.new()
	_head.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	_head.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	add_child(_head)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 8)
	scroll.add_child(_list)

	_refresh()


func _refresh() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	var quote := GameState.insurance_quote()
	var basis: Dictionary = quote.get("basis", {})
	if not bool(quote.get("unlocked", false)):
		_head.text = "未开放"
		return

	var cash_count := 0
	var eq_count := 0
	for raw_id in GameState.insurance_ids:
		if String(raw_id) == "equipment":
			eq_count += 1
		else:
			cash_count += 1
	_head.text = "现金险 %d / %d　｜　装备返还险 %d / %d　｜　合计保费 $%d" % [
		cash_count, int(quote.get("max", 2)),
		eq_count, int(quote.get("equipment_max", 1)),
		int(quote.get("total", 0))]

	var basis_line := Label.new()
	basis_line.name = "InsuranceBasisLine"
	basis_line.text = "押金 $%d　｜　受保物资 $%d　｜　预计佣金 $%d　｜　被保枪械+配件 $%d\n连续存活 %d 局　｜　无理赔折扣 ×%.2f（每局 -%d%%，最低 ×%.2f）" % [
		int(basis.get("deposit", 0)), int(basis.get("gear_value", 0)),
		int(basis.get("pay", 0)), int(basis.get("equipment_value", 0)),
		int(quote.get("streak", 0)),
		float(quote.get("streak_mult", 1.0)),
		int(round(InsuranceScript.STREAK_STEP * 100.0)), float(InsuranceScript.STREAK_FLOOR)]
	basis_line.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	basis_line.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	basis_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_list.add_child(basis_line)

	var streak_mult := float(quote.get("streak_mult", 1.0))
	for raw in quote.get("items", []):
		_list.add_child(_policy_row(raw, basis, streak_mult))


## 一张保单：左边是名字与条款，右边是保费；选中时按钮换成「已选」。
func _policy_row(raw: Dictionary, basis: Dictionary, streak_mult: float) -> Control:
	var row := PanelContainer.new()
	row.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE_CARD, TacticalUIScript.BORDER, 0, 1, 14, 10))

	var line := HBoxContainer.new()
	line.add_theme_constant_override("separation", 12)
	row.add_child(line)

	var text := VBoxContainer.new()
	text.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	text.add_theme_constant_override("separation", 2)
	line.add_child(text)

	var id := String(raw.get("id", ""))
	var selected := bool(raw.get("selected", false))
	var title := Label.new()
	title.text = String(raw.get("name", id))
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	title.add_theme_color_override("font_color",
		TacticalUIScript.ACCENT if selected else TacticalUIScript.TEXT_PRIMARY)
	text.add_child(title)

	var detail := Label.new()
	detail.text = String(raw.get("detail", ""))
	detail.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	detail.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(detail)

	var formula := Label.new()
	formula.name = "PolicyFormula"
	formula.text = policy_formula(id, basis, streak_mult, int(raw.get("premium", 0)))
	formula.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	formula.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	formula.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	text.add_child(formula)

	var btn := Button.new()
	btn.custom_minimum_size = Vector2(130, 40)
	btn.text = "已选 · $%d" % int(raw.get("premium", 0)) if selected else "$%d" % int(raw.get("premium", 0))
	btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	if selected:
		TacticalUIScript.style_primary_button(btn)
	else:
		TacticalUIScript.style_choice_button(btn, false)
	btn.pressed.connect(_on_toggle.bind(id))
	line.add_child(btn)
	return row


func _on_toggle(id: String) -> void:
	GameState.insurance_toggle(id)
	_refresh()
