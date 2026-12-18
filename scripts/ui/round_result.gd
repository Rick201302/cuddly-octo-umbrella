class_name RoundResultPanel
extends Control

## 回合结算 + 下一局配装面板（纯代码构建，深色军事风）。
##
## 共享契约（I1 负责 GameState 字段与回合流程）：
##   signal closed
##   func show_result(payload: Dictionary, local_team: String) -> void
##   payload.winner / payload.rankings / payload.deadline_unix_msec
## 写入 GameState.next_round_weapon_ids / GameState.next_round_slot_keys。
## 这些字段在 I1 落地前可能还不存在，因此统一用 get()/set() 动态访问，
## 避免脚本加载时因缺字段解析失败。
##
## I1（match_flow.gd）实际 payload 字段：
##   round_index(1 基) / winner_id / winner_name / winner_slot / team_key("slot_N")
##   team_wins({slot_N: 胜场}) / round_scores({peer_id: kills/deaths/assists/damage/taken})
##   deadline_unix_msec / target_wins / match_over / series_winner_id
## 兼容旧写法：winner 字符串、rankings/leaderboard 数组、stats 子字典。
## 未提供 rankings 时按 round_scores 现算排行（击杀 → 伤害降序）。
## local_team 传空时回退 Net.player_slot 对应的 "slot_N"。

signal closed

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

## 配色跟部署台/大厅统一：冷调深灰蓝底 + 琥珀强调 + 语义红。
## 以前这里是纯黑底 + 纯白字，联机玩家一进结算就看到一张"黑白配装页"，
## 和部署台完全是两套观感；数值与排版没变，只换了颜色和按钮态。
## 全部引用 TacticalUI 常量：统一主题改一次，结算面板跟着变，不再自写一套近似色。
const COLOR_DIM := TacticalUIScript.BG_DIM
const COLOR_SURFACE := TacticalUIScript.SURFACE
const COLOR_PANEL := TacticalUIScript.SURFACE
const COLOR_ACCENT := TacticalUIScript.ACCENT
const COLOR_ACCENT_HOVER := TacticalUIScript.ACCENT_HOVER
const COLOR_TEXT := TacticalUIScript.TEXT_PRIMARY
const COLOR_TEXT_SUB := TacticalUIScript.TEXT_MUTED
const COLOR_TEXT_DESC := TacticalUIScript.TEXT_DIM
const COLOR_BORDER := TacticalUIScript.BORDER_SUBTLE
const COLOR_BORDER_STRONG := TacticalUIScript.BORDER
const COLOR_LOSS := TacticalUIScript.DANGER

const SLOT_KEYS := ["large1", "large2", "sidearm"]
const SLOT_TITLES := {"large1": "主武器 1", "large2": "主武器 2", "sidearm": "手枪位"}
const ATTACH_SLOTS := ["muzzle", "grip", "mag", "stock", "light", "barrel"]
const ATTACH_TITLES := {
	"muzzle": "枪口", "grip": "握把", "mag": "弹匣",
	"stock": "枪托", "light": "配件", "barrel": "枪管",
}

var _payload: Dictionary = {}
var _local_team: String = ""
var _deadline_msec: int = 0
var _last_secs: int = -1
var _closed := false
## 整场结束：面板不自动关闭，等 main 返回大厅（payload.match_over）。
var _series_over := false
var _built := false
var _confirmed := false

var _countdown_label: Label
var _status_label: Label
var _right_box: VBoxContainer
var _right_scroll: ScrollContainer
var _slot_weapon_ids: Dictionary = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	mouse_filter = Control.MOUSE_FILTER_STOP
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	focus_mode = Control.FOCUS_NONE
	theme = TacticalUIScript.get_theme()


## 打开结算面板。可在 add_child 前后调用。
func show_result(payload: Dictionary, local_team: String) -> void:
	_payload = payload.duplicate(true)
	_local_team = local_team
	if _local_team == "":
		_local_team = _str_field(_payload, ["local_team"], "")
	if _local_team == "":
		_local_team = _local_slot_key()
	_closed = false
	_confirmed = false
	_last_secs = -1

	_series_over = bool(_payload.get("match_over", false))
	var now_msec := _now_msec()
	# 倒计时用本机单调时钟 + 主机给的相对时长 settle_ms（新包），
	# 不再直接用两端 Unix 时间相减：时钟偏差 >0.5s 其它端会提前关面板，>3s 倒计时只剩 0。
	if _payload.has("settle_ms"):
		_deadline_msec = now_msec + clampi(int(_payload.get("settle_ms", 10000)), 0, 120000)
	else:
		var raw_deadline = _payload.get("deadline_unix_msec", _payload.get("deadline", 0))
		var deadline_unix := int(raw_deadline) if raw_deadline != null else 0
		if deadline_unix > 0:
			var now_unix := int(Time.get_unix_time_from_system() * 1000.0)
			_deadline_msec = now_msec + clampi(deadline_unix - now_unix, 0, 120000)
		else:
			_deadline_msec = now_msec + 10000

	_clear_ui()
	_init_slot_weapons()
	_build_ui()
	# 开局即把当前配装镜像到契约字段，I1 不接也保持可用；用户改动会覆盖。
	_sync_contract_arrays()
	_update_status()
	visible = true
	set_process(true)
	if _countdown_label != null:
		_refresh_countdown(now_msec)


func _process(_delta: float) -> void:
	if not visible or not _built or _closed:
		return
	_refresh_countdown(_now_msec())


## 本机单调时钟（毫秒）；只用来和相对时长相加，不受系统时钟调整影响。
func _now_msec() -> int:
	return Time.get_ticks_msec()


## 整场结束时以 series_winner_id 为准（最后一小局的 winner_id 未必等于系列赛胜者）。
func _series_won() -> bool:
	var sid := _int_field(_payload, ["series_winner_id"], 0)
	if sid > 0:
		return sid == Net.local_id()
	return _local_won()


func _refresh_countdown(now_msec: int) -> void:
	if _series_over:
		# 整场已结束：不倒数、不自毁，等 main 返回大厅。
		if _countdown_label != null:
			_countdown_label.text = "比赛结束"
		return
	var left_ms := _deadline_msec - now_msec
	if left_ms <= 0:
		_close()
		return
	if _countdown_label == null:
		return
	var secs := int(ceil(float(left_ms) / 1000.0))
	if secs != _last_secs:
		_last_secs = secs
		_countdown_label.text = "下一局 %d 秒" % secs


func _close() -> void:
	if _closed:
		return
	_closed = true
	set_process(false)
	closed.emit()
	queue_free()


func _clear_ui() -> void:
	for child in get_children():
		remove_child(child)
		child.queue_free()
	_built = false
	_countdown_label = null
	_status_label = null
	_right_box = null
	_right_scroll = null


# ================================================================ 数据读取

func _init_slot_weapons() -> void:
	_slot_weapon_ids = {}
	for key: String in SLOT_KEYS:
		_slot_weapon_ids[key] = ""

	var used_next := false
	var nxt_ids = GameState.get("next_round_weapon_ids")
	var nxt_keys = GameState.get("next_round_slot_keys")
	if nxt_ids is Array and nxt_keys is Array:
		var arr_ids: Array = nxt_ids
		var arr_keys: Array = nxt_keys
		if arr_ids.size() == arr_keys.size() and not arr_ids.is_empty():
			for i in arr_ids.size():
				var key := String(arr_keys[i])
				if _slot_weapon_ids.has(key):
					_slot_weapon_ids[key] = String(arr_ids[i])
			used_next = true
	if used_next:
		return
	var keys: Array = GameState.deployed_slot_keys
	var ids: Array = GameState.deployed_weapon_ids
	for i in mini(keys.size(), ids.size()):
		var key := String(keys[i])
		if _slot_weapon_ids.has(key):
			_slot_weapon_ids[key] = String(ids[i])


func _sync_contract_arrays() -> void:
	var out_ids: Array[String] = []
	var out_keys: Array[String] = []
	for key: String in SLOT_KEYS:
		var wid := String(_slot_weapon_ids.get(key, ""))
		if wid == "":
			continue
		out_keys.append(key)
		out_ids.append(wid)
	GameState.set("next_round_weapon_ids", out_ids)
	GameState.set("next_round_slot_keys", out_keys)
	# 配件覆盖只留还在下一局配装里的枪：换掉/卸下一把枪，它上面改过的配件就不该再生效。
	var kept := {}
	var covered: Dictionary = GameState.next_round_attachments
	for wid: String in covered.keys():
		if out_ids.has(wid):
			kept[wid] = covered[wid]
	GameState.next_round_attachments = kept


## 面板里显示的"当前配件"：下一局覆盖优先，没有才用当前枪上的。
## 这样 10 秒内改的值在重建 UI 后还是刚改的样子，而不会跳回旧值。
func _round_attachment(wid: String, slot: String) -> String:
	var covered: Dictionary = GameState.next_round_attachments.get(wid, {})
	if covered.has(slot):
		return String(covered[slot])
	return String(GameState.get_attachment(wid, slot))


func _target_wins() -> int:
	var value := _int_field(_payload, ["target_wins", "match_target_wins"], 0)
	if value <= 0:
		var gs_value = GameState.get("match_target_wins")
		value = int(gs_value) if gs_value != null else 0
	if value <= 0:
		value = 3
	return value


func _local_slot_key() -> String:
	return "slot_%d" % clampi(Net.player_slot, 0, 3)


func _winner_team() -> String:
	var team := _str_field(_payload,
		["winner_team", "team_key", "winning_team", "winner"], "")
	if team == "" and _payload.has("winner_slot"):
		team = "slot_%d" % int(_payload.get("winner_slot"))
	return team


func _local_won() -> bool:
	if _payload.has("local_win"):
		return bool(_payload.get("local_win"))
	if _payload.has("winner_id"):
		return int(_payload.get("winner_id")) == Net.local_id()
	var winner := _winner_team()
	if winner == "":
		return false
	if winner.begins_with("slot_"):
		return winner == _local_team or winner == _local_slot_key()
	return winner == _local_team 		or winner.to_lower() == _team_display(_local_team).to_lower()


func _enemy_team() -> String:
	var explicit := _str_field(_payload, ["enemy_team", "opponent_team"], "")
	if explicit != "":
		return explicit
	var local_key := _local_team if _local_team.begins_with("slot_") else _local_slot_key()
	var wins = _payload.get("team_wins", null)
	if wins is Dictionary:
		for key in (wins as Dictionary).keys():
			var team := String(key)
			if team != local_key and team.begins_with("slot_"):
				return team
	var index := int(local_key.replace("slot_", ""))
	return "slot_%d" % ((index + 1) % 4)


func _team_display(team: String) -> String:
	if team == "":
		return "未记录"
	var names = _payload.get("team_names", null)
	if names is Dictionary:
		var table: Dictionary = names
		if table.has(team):
			return String(table[team])
	var lower := team.to_lower()
	match lower:
		"alpha", "a", "red", "1":
			return "A 队"
		"bravo", "b", "blue", "2":
			return "B 队"
	if lower.begins_with("slot_"):
		var index := int(lower.replace("slot_", ""))
		var text := "%d 号位" % (index + 1)
		if team == _local_team:
			text += "（我方）"
		return text
	if team == _local_team:
		return team + "（我方）"
	return team


func _round_number() -> int:
	# 契约：round_index 从 1 开始（GameState.round_index 同口径）。
	if _payload.has("round_index"):
		return maxi(1, int(_payload.get("round_index")))
	for key in ["round", "round_number", "current_round"]:
		if _payload.has(key):
			return maxi(1, int(_payload.get(key)))
	return 1


func _stats() -> Dictionary:
	# I1 按 peer id 放个人数据：round_scores[local_id] -> kills/deaths/assists/damage/taken
	var scores = _payload.get("round_scores", null)
	if scores is Dictionary:
		var mine = (scores as Dictionary).get(Net.local_id(), null)
		if mine is Dictionary:
			return mine
	var raw = _payload.get("stats", _payload.get("local_stats", null))
	if raw is Dictionary:
		return raw
	if Net.scores is Dictionary:
		var net_mine = Net.scores.get(Net.local_id(), null)
		if net_mine is Dictionary:
			return net_mine
	return _payload


func _rankings() -> Array:
	var raw = _payload.get("rankings", _payload.get("leaderboard", null))
	if raw is Array and not (raw as Array).is_empty():
		return raw
	var source = _payload.get("round_scores", null)
	if not (source is Dictionary) or (source as Dictionary).is_empty():
		source = Net.scores
	if not (source is Dictionary):
		return []
	var rows: Array = []
	for key in (source as Dictionary).keys():
		var value = (source as Dictionary)[key]
		if not (value is Dictionary):
			continue
		var pid := int(key)
		var entry: Dictionary = (value as Dictionary).duplicate()
		entry["peer_id"] = pid
		if not entry.has("name"):
			entry["name"] = Net.display_name_for(pid)
		if not entry.has("team"):
			entry["team"] = "slot_%d" % Net.slot_of(pid)
		rows.append(entry)
	rows.sort_custom(_rank_before)
	return rows


func _rank_before(a: Dictionary, b: Dictionary) -> bool:
	var ak := int(a.get("kills", 0))
	var bk := int(b.get("kills", 0))
	if ak != bk:
		return ak > bk
	var ad := int(a.get("damage", 0))
	var bd := int(b.get("damage", 0))
	if ad != bd:
		return ad > bd
	return int(a.get("deaths", 0)) < int(b.get("deaths", 0))


# ================================================================ 构建 UI

func _build_ui() -> void:
	_built = true
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	focus_mode = Control.FOCUS_NONE

	var dim := ColorRect.new()
	dim.color = COLOR_DIM
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(dim)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 44)
	margin.add_theme_constant_override("margin_right", 44)
	margin.add_theme_constant_override("margin_top", 26)
	margin.add_theme_constant_override("margin_bottom", 26)
	add_child(margin)

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _make_style(COLOR_SURFACE, COLOR_BORDER_STRONG, 6, 1))
	margin.add_child(panel)

	var inner := MarginContainer.new()
	inner.add_theme_constant_override("margin_left", 20)
	inner.add_theme_constant_override("margin_right", 20)
	inner.add_theme_constant_override("margin_top", 16)
	inner.add_theme_constant_override("margin_bottom", 16)
	panel.add_child(inner)

	var root_v := VBoxContainer.new()
	root_v.add_theme_constant_override("separation", 12)
	inner.add_child(root_v)

	root_v.add_child(_build_header())

	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 12)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_v.add_child(body)

	var left_box := _make_column(body, "本局战绩", 0.92)
	_build_left(left_box)

	var right_holder := _make_column(body, "下一局配装", 1.08)
	_right_box = right_holder
	_build_right(right_holder)


func _build_header() -> Control:
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 14)

	var title := _label("比赛结束" if _series_over else "回合结算", 26, COLOR_TEXT)
	header.add_child(title)

	var won := _series_won() if _series_over else _local_won()
	var outcome_text := ("系列赛胜利" if _series_over else "本局胜利") 		if won 		else ("系列赛落败" if _series_over else "本局失败")
	var outcome := _label(outcome_text, 15, COLOR_ACCENT if won else COLOR_LOSS)
	outcome.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(outcome)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(spacer)

	_countdown_label = _label("下一局 --", 24, COLOR_ACCENT)
	_countdown_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	header.add_child(_countdown_label)
	return header


func _make_column(parent: HBoxContainer, title: String, ratio: float) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", _make_style(COLOR_PANEL, COLOR_BORDER, 4, 1))
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.size_flags_stretch_ratio = ratio
	parent.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	panel.add_child(margin)

	var outer := VBoxContainer.new()
	outer.add_theme_constant_override("separation", 8)
	margin.add_child(outer)

	var head := _label(title, 15, COLOR_TEXT)
	outer.add_child(head)
	# 右栏（下一局配装）标题下压一条琥珀线，一眼分得清"战绩"和"配装"
	var rule := ColorRect.new()
	rule.color = COLOR_ACCENT if title == "下一局配装" else COLOR_BORDER
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	outer.add_child(rule)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 8)
	scroll.add_child(box)
	if title == "下一局配装":
		_right_scroll = scroll
	return box


func _build_left(parent: VBoxContainer) -> void:
	var win := _local_won()

	var result := _label("胜 利" if win else "失 败", 36, COLOR_ACCENT if win else COLOR_LOSS)
	parent.add_child(result)

	parent.add_child(_label("获胜队伍：%s" % _winner_text(), 14, COLOR_TEXT))
	parent.add_child(_label("当前小局：第 %d 局" % _round_number(), 13, COLOR_TEXT_SUB))
	parent.add_child(_label("整场目标胜场：%d 胜" % _target_wins(), 13, COLOR_TEXT_SUB))
	parent.add_child(_label(_score_text(), 13, COLOR_TEXT_SUB))

	parent.add_child(_section_label("个人战绩"))
	var stats := _stats()
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 4)
	var cells := [
		["击杀", _int_field(stats, ["kills", "kill"], 0)],
		["死亡", _int_field(stats, ["deaths", "death"], 0)],
		["助攻", _int_field(stats, ["assists", "assist"], 0)],
		["造成伤害", _int_field(stats, ["damage_dealt", "damage_done", "damage"], 0)],
		["受到伤害", _int_field(stats, ["damage_taken", "damage_received", "taken"], 0)],
	]
	for cell: Array in cells:
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 0)
		box.add_child(_label(str(int(cell[1])), 22, COLOR_TEXT))
		box.add_child(_label(String(cell[0]), 11, COLOR_TEXT_SUB))
		grid.add_child(box)
	parent.add_child(grid)

	parent.add_child(_section_label("表现排行"))
	var rankings := _rankings()
	if rankings.is_empty():
		parent.add_child(_label("暂无排行", 12, COLOR_TEXT_DESC))
		return

	var table := GridContainer.new()
	table.columns = 7
	table.add_theme_constant_override("h_separation", 8)
	table.add_theme_constant_override("v_separation", 3)
	for head_text in ["#", "玩家", "队伍", "K", "D", "A", "伤害"]:
		var head_label := _label(String(head_text), 11, COLOR_TEXT_DESC)
		head_label.custom_minimum_size = Vector2(34, 0) if head_text == "#" else Vector2.ZERO
		table.add_child(head_label)
	var local_name := String(GameState.player_name)
	for i in rankings.size():
		var raw = rankings[i]
		if not (raw is Dictionary):
			continue
		var row: Dictionary = raw
		var name := _str_field(row, ["name", "player_name", "display_name"], "玩家 %d" % (i + 1))
		var team := _str_field(row, ["team", "team_id"], "")
		var is_local := bool(row.get("is_local", false)) 			or int(row.get("peer_id", -1)) == Net.local_id() 			or (name == local_name and (team == "" or team == _local_team))
		var color := COLOR_ACCENT if is_local else COLOR_TEXT
		var rank := _int_field(row, ["rank", "place"], i + 1)
		var values := [
			"#%d" % rank,
			name,
			_team_display(team) if team != "" else "—",
			str(_int_field(row, ["kills", "kill"], 0)),
			str(_int_field(row, ["deaths", "death"], 0)),
			str(_int_field(row, ["assists", "assist"], 0)),
			str(_int_field(row, ["damage_dealt", "damage_done", "damage"], 0)),
		]
		for col in values.size():
			var value_label := _label(String(values[col]), 12 if col != 1 else 13, color)
			if col == 1:
				value_label.custom_minimum_size = Vector2(110, 0)
			table.add_child(value_label)
	parent.add_child(table)


func _winner_text() -> String:
	var text := _team_display(_winner_team())
	var winner_name := _str_field(_payload, ["winner_name"], "")
	if winner_name != "":
		text += " · " + winner_name
	return text


func _score_text() -> String:
	var wins = _payload.get("team_wins", null)
	if not (wins is Dictionary):
		wins = _payload.get("wins", null)
	if wins is Dictionary:
		var table: Dictionary = wins
		var local_key := _local_team if table.has(_local_team) else _local_slot_key()
		var enemy := _enemy_team()
		if table.has(local_key) or table.has(enemy):
			return "小局胜场：%s %d : %d %s" % [
				_team_display(local_key), int(table.get(local_key, 0)),
				int(table.get(enemy, 0)), _team_display(enemy)]
		if not table.is_empty():
			var parts: Array[String] = []
			for key in table.keys():
				parts.append("%s %d" % [_team_display(String(key)), int(table[key])])
			return "小局胜场：" + " · ".join(parts)
	var local_wins := _int_field(_payload, ["local_round_wins", "local_wins"], 0)
	var enemy_wins := _int_field(_payload, ["enemy_round_wins", "enemy_wins"], 0)
	return "小局胜场：%s %d : %d %s" % [
		_team_display(_local_team), local_wins,
		enemy_wins, _team_display(_enemy_team())]


func _build_right(parent: VBoxContainer) -> void:
	_status_label = _label("已沿用上一局 · 未做修改", 12, COLOR_TEXT_SUB)
	parent.add_child(_status_label)

	for key: String in SLOT_KEYS:
		_add_weapon_block(parent, key)
	_add_throwables(parent)
	_add_medical(parent)
	_add_support(parent)


func _add_weapon_block(parent: VBoxContainer, slot_key: String) -> void:
	var wid := String(_slot_weapon_ids.get(slot_key, ""))
	var title := String(SLOT_TITLES.get(slot_key, slot_key))
	if wid == "":
		title += " · 未选择"
	else:
		var def: WeaponDef = WeaponDefs.by_id(wid)
		title += " · " + (def.display_name if def != null else wid)
	parent.add_child(_section_label(title))

	var weapon_row := HBoxContainer.new()
	weapon_row.add_theme_constant_override("separation", 8)
	weapon_row.add_child(_row_label("武器"))
	var weapon_opt := _make_option(Vector2(240, 28))
	weapon_opt.add_item("无")
	weapon_opt.set_item_metadata(0, "")
	var selected := 0
	var group := "large" if slot_key != "sidearm" else "sidearm"
	# PVP 预设没放行的枪不给选：主机那边也会丢掉整份非法配装，不如这里就不列出。
	var slot_allowed := GameState.match_slot_allowed(slot_key)
	for def: WeaponDef in WeaponDefs.by_slot(group):
		if not slot_allowed or not GameState.match_weapon_allowed(def.id):
			continue
		if not GameState.weapon_available(def.id):
			continue
		weapon_opt.add_item(def.display_name)
		var idx := weapon_opt.item_count - 1
		weapon_opt.set_item_metadata(idx, def.id)
		if def.id == wid:
			selected = idx
	if wid != "" and selected == 0:
		var def: WeaponDef = WeaponDefs.by_id(wid)
		weapon_opt.add_item((def.display_name if def != null else wid) + "（未解锁）")
		selected = weapon_opt.item_count - 1
		weapon_opt.set_item_metadata(selected, wid)
	weapon_opt.selected = selected
	weapon_opt.item_selected.connect(_on_weapon_pick.bind(slot_key, weapon_opt))
	weapon_row.add_child(weapon_opt)
	parent.add_child(weapon_row)

	if wid == "":
		return

	_add_optic_row(parent, wid)
	var def: WeaponDef = WeaponDefs.by_id(wid)
	for slot: String in ATTACH_SLOTS:
		if slot == "mag" and def != null and def.shell_reload:
			continue
		_add_attachment_row(parent, wid, slot)


func _add_optic_row(parent: VBoxContainer, wid: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.add_child(_row_label("瞄具"))
	var opt := _make_option(Vector2(240, 28))
	var factory := ""
	var def: WeaponDef = WeaponDefs.by_id(wid)
	if def != null:
		factory = def.optic
	opt.add_item("原厂（%s）" % _attachment_name("optic", factory))
	opt.set_item_metadata(0, "")
	var mounted := _round_attachment(wid, "optic")
	var selected := 0
	for a: Dictionary in Items.optics():
		var aid := String(a.get("id", ""))
		if aid == "" or not GameState.owned_attachment(aid):
			continue
		if not Items.attachment_allowed(aid, wid, "optic"):
			continue
		opt.add_item(String(a.get("name", aid)))
		var idx := opt.item_count - 1
		opt.set_item_metadata(idx, aid)
		if aid == mounted:
			selected = idx
	if mounted != "" and selected == 0:
		opt.add_item("当前：%s" % _attachment_name("optic", mounted))
		selected = opt.item_count - 1
		opt.set_item_metadata(selected, mounted)
	opt.selected = selected
	opt.item_selected.connect(_on_attachment_pick.bind(wid, "optic", opt))
	row.add_child(opt)
	parent.add_child(row)


func _add_attachment_row(parent: VBoxContainer, wid: String, slot: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.add_child(_row_label(String(ATTACH_TITLES.get(slot, slot))))
	var opt := _make_option(Vector2(240, 28))
	opt.add_item("卸下")
	opt.set_item_metadata(0, "")
	var current := _round_attachment(wid, slot)
	var selected := 0
	for a: Dictionary in Items.attachments_for_slot(slot):
		var aid := String(a.get("id", ""))
		if aid == "" or not GameState.owned_attachment(aid):
			continue
		if not Items.attachment_allowed(aid, wid, slot):
			continue
		# 原厂默认件用「卸下」表达，重复列出来只会让人以为有两套默认。
		if aid == Items.default_attachment(slot):
			continue
		opt.add_item(String(a.get("name", aid)))
		var idx := opt.item_count - 1
		opt.set_item_metadata(idx, aid)
		if aid == current:
			selected = idx
	if current != "" and selected == 0 and current != Items.default_attachment(slot):
		opt.add_item("当前：%s" % _attachment_name(slot, current))
		selected = opt.item_count - 1
		opt.set_item_metadata(selected, current)
	opt.selected = selected
	opt.item_selected.connect(_on_attachment_pick.bind(wid, slot, opt))
	row.add_child(opt)
	parent.add_child(row)


func _add_throwables(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("投掷物"))
	var total := 0
	for id: String in GameState.THROWABLE_IDS:
		total += int(GameState.deployed_throwables.get(id, 0))
	var cap := GameState.max_throwables()
	parent.add_child(_label("已带 %d / %d" % [total, cap], 11, COLOR_TEXT_DESC))
	for id: String in GameState.THROWABLE_IDS:
		if not GameState.throwable_available(id):
			continue
		var count := int(GameState.deployed_throwables.get(id, 0))
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.add_child(_row_label(String(GameState.THROWABLE_NAMES.get(id, id)), 150))
		row.add_child(_label("×%d" % count, 13, COLOR_TEXT))
		var minus := _make_small_button("−")
		minus.disabled = count <= 0
		minus.pressed.connect(_on_throwable_delta.bind(id, -1))
		row.add_child(minus)
		var plus := _make_small_button("+")
		plus.disabled = total >= cap
		plus.pressed.connect(_on_throwable_delta.bind(id, 1))
		row.add_child(plus)
		parent.add_child(row)


func _add_medical(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("医疗物资"))
	var shown := 0
	for id: String in GameState.MEDICAL_IDS:
		if not GameState.medical_available(id):
			continue
		shown += 1
		var count := int(GameState.deployed_medical.get(id, 0))
		var cap := GameState.medical_stack_max(id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.add_child(_row_label(String(Items.consumable(id).get("name", id)), 150))
		row.add_child(_label("×%d / %d" % [count, cap], 13, COLOR_TEXT))
		var minus := _make_small_button("−")
		minus.disabled = count <= 0
		minus.pressed.connect(_on_medical_delta.bind(id, -1))
		row.add_child(minus)
		var plus := _make_small_button("+")
		plus.disabled = count >= cap
		plus.pressed.connect(_on_medical_delta.bind(id, 1))
		row.add_child(plus)
		parent.add_child(row)
	if shown == 0:
		parent.add_child(_label("暂无医疗物资", 11, COLOR_TEXT_DESC))


func _add_support(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("支援标记弹"))
	GameState.clamp_support_carry()
	var limit := GameState.support_carry_limit()
	var any := false
	for id: String in GameState.SUPPORT_MARKER_IDS:
		if not GameState.support_available(id):
			continue
		any = true
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		row.add_child(_row_label(GameState.support_name(id), 190))
		var count := GameState.support_carry_count(id)
		var minus := _make_small_button("−")
		minus.disabled = count <= 0
		minus.pressed.connect(_on_support_delta.bind(id, -1))
		row.add_child(minus)
		row.add_child(_label("%d / %d" % [count, limit], 13, COLOR_TEXT))
		var plus := _make_small_button("+")
		plus.disabled = GameState.support_carry_total() >= limit
		plus.pressed.connect(_on_support_delta.bind(id, 1))
		row.add_child(plus)
		parent.add_child(row)
	if not any:
		parent.add_child(_label("暂无支援标记", 11, COLOR_TEXT_DESC))


# ================================================================ 交互

func _on_weapon_pick(index: int, slot_key: String, opt: OptionButton) -> void:
	_slot_weapon_ids[slot_key] = String(opt.get_item_metadata(index))
	_confirmed = true
	_sync_contract_arrays()
	call_deferred("_rebuild_loadout")
	_update_status()


func _on_attachment_pick(index: int, wid: String, slot: String, opt: OptionButton) -> void:
	var aid := String(opt.get_item_metadata(index))
	if not _apply_round_attachment(wid, slot, aid):
		return
	_confirmed = true
	call_deferred("_rebuild_loadout")
	_update_status()


## 面板只写"下一局覆盖"，不改 attachments_by_weapon（那是当前局的枪，也是存档默认）。
## 开新局时由 match_flow/main 把覆盖套上去，主机的 validate_loadout 会再校验一遍。
func _apply_round_attachment(wid: String, slot: String, aid: String) -> bool:
	if wid == "" or not Items.SLOTS.has(slot):
		return false
	if aid != "" and aid != "none":
		if not GameState.owned_attachment(aid):
			return false
		if not Items.attachment_allowed(aid, wid, slot):
			return false
	var covered: Dictionary = GameState.next_round_attachments.get(wid, {}).duplicate()
	if aid == "" or aid == "none":
		# 卸下：原厂默认件按"卸下"处理，写空串让覆盖显式压掉旧配件。
		covered[slot] = ""
	else:
		covered[slot] = aid
	GameState.next_round_attachments[wid] = covered
	return true


func _on_throwable_delta(id: String, delta: int) -> void:
	var count := int(GameState.deployed_throwables.get(id, 0))
	var next := count + delta
	if next < 0:
		next = 0
	var total := 0
	for other: String in GameState.THROWABLE_IDS:
		total += int(GameState.deployed_throwables.get(other, 0))
	if delta > 0 and total >= GameState.max_throwables():
		next = count
	GameState.deployed_throwables[id] = next
	_confirmed = true
	call_deferred("_rebuild_loadout")
	_update_status()


func _on_medical_delta(id: String, delta: int) -> void:
	var next := clampi(int(GameState.deployed_medical.get(id, 0)) + delta,
		0, GameState.medical_stack_max(id))
	GameState.deployed_medical[id] = next
	_confirmed = true
	call_deferred("_rebuild_loadout")
	_update_status()


func _on_support_delta(id: String, delta: int) -> void:
	GameState.bump_support_carry(id, delta)
	_confirmed = true
	call_deferred("_rebuild_loadout")
	_update_status()


func _rebuild_loadout() -> void:
	if _right_box == null:
		return
	var keep_scroll := 0
	if _right_scroll != null:
		keep_scroll = _right_scroll.scroll_vertical
	for child in _right_box.get_children():
		_right_box.remove_child(child)
		child.queue_free()
	_build_right(_right_box)
	if _right_scroll != null:
		_right_scroll.set_deferred("scroll_vertical", keep_scroll)


func _update_status() -> void:
	if _status_label == null:
		return
	if _confirmed:
		_status_label.text = "已确认 · 下一局按此配装"
		_status_label.add_theme_color_override("font_color", COLOR_ACCENT)
	else:
		_status_label.text = "已沿用上一局 · 未做修改"
		_status_label.add_theme_color_override("font_color", COLOR_TEXT_SUB)


# ================================================================ 通用小部件

func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	return label


func _row_label(text: String, width := 64.0) -> Label:
	var label := _label(text, 12, COLOR_TEXT_SUB)
	label.custom_minimum_size = Vector2(width, 0)
	return label


func _section_label(text: String) -> VBoxContainer:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 2)
	var label := _label(text, 13, COLOR_TEXT)
	row.add_child(label)
	var bar := ColorRect.new()
	bar.color = COLOR_BORDER
	bar.custom_minimum_size = Vector2(0, 1)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(bar)
	return row


func _make_option(min_size: Vector2) -> OptionButton:
	var opt := OptionButton.new()
	opt.custom_minimum_size = min_size
	opt.focus_mode = Control.FOCUS_NONE
	opt.add_theme_font_size_override("font_size", 12)
	opt.add_theme_color_override("font_color", COLOR_TEXT)
	opt.add_theme_color_override("font_hover_color", COLOR_TEXT)
	return opt


func _make_small_button(text: String) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(30, 24)
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 13)
	button.add_theme_stylebox_override("normal", _make_style(COLOR_PANEL, COLOR_BORDER_STRONG, 0, 1))
	button.add_theme_stylebox_override("hover", _make_style(COLOR_ACCENT, COLOR_ACCENT, 0, 1))
	button.add_theme_stylebox_override("pressed", _make_style(COLOR_ACCENT_HOVER, COLOR_ACCENT_HOVER, 0, 1))
	button.add_theme_stylebox_override("disabled", _make_style(COLOR_PANEL, COLOR_BORDER, 0, 1))
	button.add_theme_color_override("font_color", COLOR_TEXT)
	button.add_theme_color_override("font_hover_color", Color(0.04, 0.05, 0.06))
	button.add_theme_color_override("font_pressed_color", Color(0.04, 0.05, 0.06))
	button.add_theme_color_override("font_disabled_color", COLOR_TEXT_DESC)
	return button


func _make_style(bg: Color, border: Color, _radius: int, width: int) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(width)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.set_content_margin_all(6)
	return style


func _attachment_name(slot: String, aid: String) -> String:
	if aid == "":
		return "无"
	var data := Items.attachment_in_slot(slot, aid)
	if data.is_empty():
		return aid
	return String(data.get("name", aid))


# ================================================================ 字段工具

func _str_field(data: Dictionary, keys: Array, fallback := "") -> String:
	for key in keys:
		if data.has(key):
			var value = data[key]
			if value != null:
				return String(value)
	return fallback


func _int_field(data: Dictionary, keys: Array, fallback := 0) -> int:
	for key in keys:
		if data.has(key):
			var value = data[key]
			if value != null:
				return int(value)
	return fallback
