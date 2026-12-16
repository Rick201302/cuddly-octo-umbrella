extends CanvasLayer

## 生涯合同的结算面板：一单打完后把 last_summary 摊开成一屏数字。
## 只在生涯模式结算时挂上，单机/联机的横幅照旧走 hud.show_banner。
## 文本只放数据和必须的操作提示，不写说明句。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const MedicalCareScript := preload("res://scripts/game/medical_care.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const StoryItemsScript := preload("res://scripts/game/story_items.gd")

var _root: Control
var _rows: VBoxContainer


## 弹出合同结算界面：按 summary 里的成败、评级、收支、战伤与结局逐项建行，
## 失败时只列押金没收与欠款，带回结局的还会追加后记与二周目入口。
## 每次调用都新建一整棵节点树挂到自身，同一份 summary 不要重复调用。
func show_summary(summary: Dictionary) -> void:
	layer = 120
	process_mode = Node.PROCESS_MODE_ALWAYS

	_root = Control.new()
	_root.name = "Root"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_root)

	var scrim := ColorRect.new()
	scrim.color = TacticalUIScript.BG_DIM
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(scrim)

	var center := CenterContainer.new()
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.add_child(center)

	var card := PanelContainer.new()
	card.custom_minimum_size = Vector2(460, 0)
	card.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE, TacticalUIScript.BORDER))
	center.add_child(card)

	var body := VBoxContainer.new()
	body.add_theme_constant_override("separation", 6)
	card.add_child(body)

	var cleared := bool(summary.get("cleared", false))
	var head := Label.new()
	head.text = "合同 #%d · %s" % [int(summary.get("slot", 0)), "完成" if cleared else "失败"]
	head.add_theme_font_size_override("font_size", TacticalUIScript.FONT_TITLE)
	head.add_theme_color_override("font_color",
		TacticalUIScript.TEXT_PRIMARY if cleared else TacticalUIScript.DANGER)
	body.add_child(head)

	var title := Label.new()
	title.text = String(summary.get("title", "—"))
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	body.add_child(title)

	var rating := String(summary.get("rating", ""))
	if rating != "":
		var mult := float(summary.get("mult", 1.0))
		var r := Label.new()
		r.text = "评级 %s · ×%.2f · 经验 +%d" % [rating, mult, int(summary.get("xp", 0))]
		r.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		r.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
		body.add_child(r)

	_rows = VBoxContainer.new()
	_rows.add_theme_constant_override("separation", 3)
	body.add_child(_rows)

	# 本局战斗统计：只在结算页展示，不另做击杀播报。
	_row("击杀", "%d" % int(summary.get("kills", 0)), "RowKills")
	_row("用时", format_elapsed(float(summary.get("elapsed", 0.0))), "RowElapsed")
	_row("命中率", format_hit_rate(int(summary.get("shots", 0)), int(summary.get("hits", 0))), "RowHitRate")
	# 当日二手行情系数（0.90–1.10，日期哈希固定），让寄卖报价有迹可循。
	_row("行情倍率", "×%.2f（0.90–1.10）" % float(GameState.pawn_market_mult()), "RowMarketMult")

	_row("整备费", "-$%d" % int(summary.get("setup_fee", 0)))
	if int(summary.get("insurance_paid", 0)) > 0:
		_row("保费", "-$%d" % int(summary.get("insurance_paid", 0)))
	if cleared:
		_row("佣金", "+$%d" % int(summary.get("pay", 0)))
		_row("押金退回", "+$%d" % int(summary.get("deposit_back", 0)))
		if int(summary.get("weapons_sold", 0)) > 0:
			_row("缴获武器出售", "+$%d" % int(summary.get("weapons_sold", 0)))
			_row("武器", _weapon_names(summary))
		if int(summary.get("loot_sold", 0)) > 0:
			_row("战利品出售", "+$%d" % int(summary.get("loot_sold", 0)))
		if int(summary.get("intel", 0)) > 0:
			_row("情报", "+%d 份" % int(summary.get("intel", 0)))
	else:
		_row("押金没收", "-$%d" % int(summary.get("deposit", 0)))
		_row("记入欠款", "$%d" % int(summary.get("liability", 0)))
	if int(summary.get("insurance_claim", 0)) > 0:
		_row("保险理赔", "+$%d" % int(summary.get("insurance_claim", 0)))
	if int(summary.get("bill_settled", 0)) > 0:
		_row("本周期结清", "$%d" % int(summary.get("bill_settled", 0)))
	# 带伤回基地：撤离时没处理的伤列出来，玩家知道回基地第一件事是去医疗室。
	var injuries: Array = summary.get("injuries", [])
	if not injuries.is_empty():
		var names: Array[String] = []
		for inj in injuries:
			if inj is Dictionary:
				names.append(MedicalCareScript.label(inj))
		_row("战伤", "、".join(names))
	var cover := int(summary.get("medical_cover", 0))
	if cover > 0:
		_row("医疗险额度", "$%d" % cover)
	var story_found := int(summary.get("story_found", 0))
	if story_found > 0:
		_row("剧情物品", "%d / %d" % [story_found, StoryItemsScript.TOTAL])
	if String(summary.get("ending", "")) != "":
		var eid := String(summary.get("ending", ""))
		_row("结局", String(CareerContractsScript.ENDING_NAMES.get(eid, eid)))
		var paragraphs: Array = CareerContractsScript.epilogue_of(eid)
		if paragraphs.is_empty():
			paragraphs = [String(CareerContractsScript.ENDING_DESC.get(eid, ""))]
		for para_text in paragraphs:
			var desc := Label.new()
			desc.text = String(para_text)
			desc.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
			desc.custom_minimum_size = Vector2(428, 0)
			desc.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
			desc.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
			body.add_child(desc)

	if String(summary.get("ending", "")) != "":
		_ng_entry(body)

	var hint := Label.new()
	hint.text = "按 R 返回基地" if String(summary.get("ending", "")) == "" else "按 R 返回基地 · 或从这里继续故事"
	hint.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	hint.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	body.add_child(hint)


## 结局之后：后记 + 二周目入口。钱/等级/装备都不继承，
## 只带特殊武器、剧情档案与战绩（见 GameState.career_new_game_plus）。
func _ng_entry(body: VBoxContainer) -> void:
	var sep := HSeparator.new()
	body.add_child(sep)
	var head := Label.new()
	head.text = "后记"
	head.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	head.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	body.add_child(head)
	for para_text in CareerContractsScript.ng_epilogue():
		var para := Label.new()
		para.text = String(para_text)
		para.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
		para.custom_minimum_size = Vector2(428, 0)
		para.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		para.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
		body.add_child(para)
	var btn := Button.new()
	btn.name = "ContinueStory"
	btn.text = "继续故事 · 第二周目"
	TacticalUIScript.style_primary_button(btn)
	btn.pressed.connect(_on_continue_story)
	body.add_child(btn)


func _on_continue_story() -> void:
	if GameState.career_new_game_plus():
		get_tree().change_scene_to_file("res://scenes/base_room.tscn")


## 缴获清单：id 换成枪名，多把用「、」连起来。
func _weapon_names(summary: Dictionary) -> String:
	var names: Array[String] = []
	for raw_id in summary.get("weapons", []):
		var def: WeaponDef = WeaponDefsScript.by_id(String(raw_id))
		names.append(def.display_name if def != null else String(raw_id))
	return "、".join(names)


## 用时展示：秒数取整，按 时/分/秒 的易读格式写出来。
static func format_elapsed(seconds: float) -> String:
	var total := int(round(maxf(seconds, 0.0)))
	var h := total / 3600
	var m := (total % 3600) / 60
	var s := total % 60
	if h > 0:
		return "%d 小时 %02d 分 %02d 秒" % [h, m, s]
	if m > 0:
		return "%d 分 %02d 秒" % [m, s]
	return "%d 秒" % s


## 命中率：命中次数 / 开火次数；没开火不编比例。
static func format_hit_rate(shots: int, hits: int) -> String:
	if shots <= 0:
		return "—（未开火）"
	return "%d / %d（%.1f%%）" % [hits, shots, float(hits) * 100.0 / float(shots)]


func _row(label_text: String, value_text: String, row_name: String = "") -> void:
	var row := HBoxContainer.new()
	if row_name != "":
		row.name = row_name
	row.add_theme_constant_override("separation", 10)
	var left := Label.new()
	left.text = label_text
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	left.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	row.add_child(left)
	var right := Label.new()
	right.text = value_text
	right.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	right.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	right.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	row.add_child(right)
	_rows.add_child(row)
