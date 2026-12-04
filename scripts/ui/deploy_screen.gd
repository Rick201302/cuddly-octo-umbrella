class_name DeployScreen
extends CanvasLayer

## 开局装备配置台。暂停游戏，选好武器/弹药/护甲/头盔/胸挂后点击部署进入战斗。
## 装备选项直接由 Items 生成；防弹衣、插板与头盔的费用由部署费统一收取。

signal deployed

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")
const SLOT_KEYS := ["large1", "large2", "sidearm"]
const SLOT_TITLES := {"large1": "主武器 1", "large2": "主武器 2", "sidearm": "手枪位"}
# 首次打开时三个武器位是否展开。想直接得到"三行大字 + 装备区"的极简首屏，
# 把它改成 false 即可（折叠状态在本次打开期间会被记住）。
const DEFAULT_SECTION_EXPANDED := true

## 护甲部位显示名。键与 Items.PLATE_PART_CAPS 一致；界面优先用
## Items.plate_part_label()，这里留一份给旧代码兜底。
const PART_LABELS := {
	"chest": "胸部", "abdomen": "腹部", "back": "背部",
	"left_shoulder": "左肩", "right_shoulder": "右肩",
	"left_side": "左侧躯干", "right_side": "右侧躯干",
}

## 弹匣数量选项。只显示不超过胸挂上限的部分（上限见 Items.RIGS）。
const MAG_COUNT_CHOICES := [1, 2, 3, 4, 5, 6, 7, 8]

## 配置台分页：一个页面只放一类东西，避免所有区块竖着堆成一条长列表。
const TABS := [
	{"id": "mission", "name": "任务"},
	{"id": "weapons", "name": "武器"},
	{"id": "gear", "name": "装备"},
	{"id": "supplies", "name": "物资"},
	{"id": "purchase", "name": "购买"},
	{"id": "presets", "name": "配装"},
]
## 每个分页内部的二级菜单。一级分页只放"这一类东西"，
## 二级菜单再按用途细分，避免单页里十几个区块竖着堆成一条长列表。
const SUBTABS := {
	"mission": [
		{"id": "modes", "name": "模式"},
		{"id": "world", "name": "世界"},
	],
	"weapons": [
		{"id": "large1", "name": "主武器 1"},
		{"id": "large2", "name": "主武器 2"},
		{"id": "sidearm", "name": "手枪"},
	],
	"gear": [
		{"id": "optics", "name": "光学"},
		{"id": "protection", "name": "防护"},
		{"id": "carry", "name": "携行"},
	],
	"supplies": [
		{"id": "throwables", "name": "投掷物"},
		{"id": "medical", "name": "医疗"},
	],
	"purchase": [
		{"id": "weapons", "name": "武器"},
		{"id": "attachments", "name": "武器配件"},
		{"id": "medical", "name": "医疗物资"},
		{"id": "throwables", "name": "投掷物"},
		{"id": "supports", "name": "支援标记弹"},
		{"id": "gear", "name": "护甲与装具"},
		{"id": "devices", "name": "光学设备"},
	],
}

## 宽屏下每行能排几个按钮。武器按钮文字较长，4 列才不会把整备费挤掉。
const WEAPON_COLUMNS := 4
const HELMET_COLUMNS := 4
const ATTACH_COLUMNS := 5
const DEVICE_COLUMNS := 2

## 配件槽按钮上的短名。完整名称太长，八格横排放不下。
const ATTACH_SHORT := {
	"none": "—",
	"flash_hider": "消焰器", "compensator": "制退器", "suppressor": "消音器",
	"comp_light": "轻补偿", "muzzle_brake": "三室制退",
	"muzzle_flash_hd": "四叉消焰", "muzzle_supp_heavy": "重消音",
	"iron_ar": "机瞄", "iron_ak": "机瞄", "iron_pistol": "机瞄",
	"reddot_micro": "微型红点", "reddot_tube": "筒式红点", "holo_sq": "全息",
	"prism2x": "1.5× 棱镜", "prism_thermal": "热像棱镜",
	"scope4x": "4× 镜", "scope6x": "6× 镜",
	"vertical": "垂直握把", "angled": "斜角握把",
	"grip_ergo": "人体工学", "grip_stubby": "短垂直", "grip_handstop": "手挡",
	# 弹匣各档只写名字，容量按枪械口径单独算（扩容在 5.56 上是 35、在 7.62×51 上是 25），
	# 写死在按钮上会和实际不符；具体发数放在悬停提示的“容量 N 发”里。
	"standard": "标准", "quick": "快拔", "extended": "扩容",
	"drum_45": "小弹鼓", "drum_60": "弹鼓",
	"light": "轻托", "heavy": "重托", "stock_carbon": "碳纤托",
	"stock_precision": "精射托", "stock_sniper": "狙击托",
	"laser_red": "红激光", "laser_ir": "红外",
	"light_none": "—", "light_tac": "战术手电", "light_ir": "红外手电",
	"light_combo": "激光手电", "light_ir_combo": "红外激光手电",
	"barrel_std": "标准", "barrel_long": "加长", "barrel_short": "短管",
}

var player: Player

# 三个出战位的选择，部署时才交给玩家。空串表示"无"，部署时过滤掉。
# 两个主武器位各记一份，允许两边选同一把枪。
var _loadout_ids := {
	"large1": "ar15",
	"large2": "smg",
	"sidearm": "pistol",
}
# 折叠状态：三个武器位第一次打开时默认全部展开。
var _expanded := {
	"large1": DEFAULT_SECTION_EXPANDED,
	"large2": DEFAULT_SECTION_EXPANDED,
	"sidearm": DEFAULT_SECTION_EXPANDED,
}
# 部署后实际携带的槽位顺序（过滤"无"之后），下标与 WeaponController.defs 对齐。
var _deployed_slots: Array[String] = []
# 购买设备 / 配件 / 保存读取配装后的提示文字，重建界面时会一起刷新。
var _device_hint := ""
## 购买页的提示行（成功 / 资金不足），重建界面时保留。
var _purchase_hint := ""
## 购买确认弹窗的整层节点，同一时间只允许存在一个。
var _confirm_layer: Control = null
var _preset_hint := ""
var _attach_hint := ""
# 备用瞄具携带区的独立提示，避免和武器配件区的兼容性提示互相串场。
var _carry_hint := ""
# 每个武器位当前展开的配件槽（"" = 不展开）。单层结构，不做嵌套面板。
var _selected_attach_slot := {
	"large1": "",
	"large2": "",
	"sidearm": "",
}
# 部署台自己的弹匣数量缓存：1..8 挡，上限再由胸挂裁剪。
# 部署时写回 GameState，并按最终数量重发满匣。
var _magazines := {
	"large1": 0,
	"large2": 0,
	"sidearm": 0,
}
# 玩家是否手动改过防弹衣 / 头盔。没改过时首次打开套用默认配装。
var _carrier_touched := false
var _helmet_touched := false
var _content: VBoxContainer
var _scroll: ScrollContainer
var _credits_label: Label
var _deploy_button: Button
var _deploy_hint: Label
# 当前分页与分页按钮，切换时只重建内容区，不重排整个配置台。
var _tab := "weapons"
var _tab_buttons: Dictionary = {}
## 每个一级分页当前选中的二级菜单。缺省值就是该页第一项。
var _subtab := {
	"mission": "modes",
	"weapons": "large1",
	"gear": "optics",
	"supplies": "throwables",
	"purchase": "devices",
}
var _subtab_row: HBoxContainer = null
var _subtab_buttons: Dictionary = {}
# 配装名称输入框：重建时用缓存的文字恢复，避免每次重建都把玩家输入清掉。
var _preset_name_text := ""
var _preset_name_edit: LineEdit


func _is_deathmatch() -> bool:
	return GameState.is_deathmatch()


func _is_pvp() -> bool:
	return Net.online() and Net.game_mode == "pvp"


func setup(player_ref: Player) -> void:
	player = player_ref
	GameState.deploying = true
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 60
	if GameState.campaign_active():
		# 战役：地图/时段/派系/人数/配装全部由章节钉死，没有配装分页。
		GameState.apply_campaign_loadout()
		var ch: Dictionary = GameState.campaign_chapter()
		var slots: Dictionary = ch.get("loadout", {}).get("slots", {})
		_loadout_ids = {
			"large1": String(slots.get("large1", "")),
			"large2": String(slots.get("large2", "")),
			"sidearm": String(slots.get("sidearm", "")),
		}
		var ammo: Dictionary = ch.get("loadout", {}).get("ammo", {})
		_magazines = {}
		for key in SLOT_KEYS:
			var cfg: Dictionary = ammo.get(key, {})
			_magazines[key] = int(cfg.get("magazines", 0))
		_carrier_touched = true
		_helmet_touched = true
		_tab = "mission"
	elif _is_deathmatch():
		# 死亡竞赛：只有手枪 + 两个弹匣，装备全靠空投。
		GameState.reset_deathmatch_loadout()
		_loadout_ids = {"large1": "", "large2": "", "sidearm": "pistol"}
		_magazines = {"large1": 0, "large2": 0, "sidearm": 1}
		_carrier_touched = true
		_helmet_touched = true
		_tab = "mission"
		if GameState.enemy_count_override < 0:
			GameState.enemy_count_override = 4
	else:
		# 老存档可能带着没买断的甲/盔，先按军械库现状降到最低可用配装。
		GameState.sanitize_gear()
		_apply_defaults()
		# PVP 默认纯玩家对抗；想要清剿就手动把敌人数调大。
		if _is_pvp() and GameState.enemy_count_override < 0:
			GameState.enemy_count_override = 0
	# 默认三把枪也要算进部署费，否则首次打开时显示的"本次花费"会少算枪钱。
	_sync_deployed_weapons()
	_build()
	# headless 测试环境直接部署，避免配置台暂停脚本流程。
	if DisplayServer.get_name() == "headless":
		_deploy()
	else:
		open()


## 首次打开时的默认配装：轻型携板背心（前后两块插板）+ 老钢盔。
## 玩家手动改过对应项（_carrier_touched / _helmet_touched）后不再覆盖。
func _apply_defaults() -> void:
	GameState.sync_armor_from_legacy()
	if not _carrier_touched and GameState.player_loadout.carrier_id == "carrier_none":
		GameState.set_carrier("carrier_light")
		GameState.player_loadout.fill_plates()
	if not _helmet_touched and GameState.player_loadout.helmet_id == "helmet_none":
		GameState.set_helmet(_starter_helmet())
	# 默认弹匣数 5，刚好超过轻型胸挂的 4 匣上限，这里按胸挂裁一次。
	_clamp_magazines_to_rig()


## 开局默认盔：老钢盔（自带）；连它都不可用时退回无盔。
func _starter_helmet() -> String:
	return "helmet_ssh68" if GameState.gear_available("helmet_ssh68") else "helmet_none"


## 部署界面的退出：不开始对局、不扣部署费，直接回大厅。
func _exit_to_lobby() -> void:
	GameState.deploying = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if Net.online():
		Net.leave()
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func open() -> void:
	visible = true
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_refresh()


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(root)
	if GameState.campaign_active():
		_build_campaign_brief(root)
		return

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.78)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)

	# 铺满整个窗口，只留一圈边距：宽屏下武器/头盔能排 4 列，不再挤在 900px 里。
	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 32
	panel.offset_top = 18
	panel.offset_right = -32
	panel.offset_bottom = -18
	root.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 18)
	margin.add_theme_constant_override("margin_right", 18)
	margin.add_theme_constant_override("margin_top", 14)
	margin.add_theme_constant_override("margin_bottom", 14)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	# 标题在左、分页在右，占一行高度，把纵向空间全部留给内容。
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	var title := Label.new()
	title.text = "部署配置"
	title.add_theme_font_size_override("font_size", 28)
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(title)
	var header_spacer := Control.new()
	header_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(header_spacer)
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 6)
	for tab: Dictionary in TABS:
		var tab_id := String(tab.get("id", ""))
		var button := Button.new()
		button.text = String(tab.get("name", tab_id))
		button.custom_minimum_size = Vector2(96, 32)
		button.add_theme_font_size_override("font_size", 15)
		button.pressed.connect(_set_tab.bind(tab_id))
		# 死亡竞赛不选枪/甲/物资，只保留任务页。
		button.visible = not (_is_deathmatch() and tab_id != "mission")
		tab_row.add_child(button)
		_tab_buttons[tab_id] = button
	header.add_child(tab_row)
	# PVE 部署台的出口：随时回大厅，不扣部署费也不开打。
	if not Net.online():
		var exit_button := Button.new()
		exit_button.name = "ExitDeployButton"
		exit_button.text = "退出"
		exit_button.custom_minimum_size = Vector2(72, 32)
		exit_button.add_theme_font_size_override("font_size", 15)
		exit_button.tooltip_text = "退出部署界面，返回大厅（不扣任何费用）"
		exit_button.pressed.connect(_exit_to_lobby)
		header.add_child(exit_button)
	vbox.add_child(header)

	# 二级菜单条：一级分页切换时整条重建，只显示当前页的子菜单。
	_subtab_row = HBoxContainer.new()
	_subtab_row.add_theme_constant_override("separation", 4)
	vbox.add_child(_subtab_row)
	_rebuild_subtabs()

	# 内容放进 ScrollContainer：单页仍可能超过一屏，但底部部署按钮始终可见。
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(_scroll)

	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 4)
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_content)

	# 所有会变化的区块都按当前选择重建，避免为每个按钮维护一套高亮表。
	_rebuild_content()

	_credits_label = Label.new()
	_credits_label.add_theme_font_size_override("font_size", 16)
	_credits_label.add_theme_color_override("font_color", Color(0.75, 0.78, 0.7))
	vbox.add_child(_credits_label)

	_deploy_hint = Label.new()
	_deploy_hint.add_theme_font_size_override("font_size", 14)
	_deploy_hint.add_theme_color_override("font_color", Color(0.95, 0.45, 0.35))
	_deploy_hint.visible = false
	vbox.add_child(_deploy_hint)

	_deploy_button = Button.new()
	_deploy_button.text = "部署"
	_deploy_button.custom_minimum_size = Vector2(0, 44)
	_deploy_button.pressed.connect(_deploy)
	vbox.add_child(_deploy_button)
	_update_credits()


## 切换分页。每个分页只重建自己的区块，滚动位置回到顶部。
func _set_tab(tab_id: String) -> void:
	if _tab == tab_id:
		return
	_close_confirm()
	_tab = tab_id
	if _scroll != null:
		_scroll.scroll_vertical = 0
	_rebuild_subtabs()
	_rebuild_content()


## 高亮当前分页按钮。按钮只建一次，重建内容时不需要重排。
func _update_tab_buttons() -> void:
	for raw_id in _tab_buttons:
		var id := String(raw_id)
		var button := _tab_buttons[id] as Button
		if button != null:
			button.modulate = Color(1, 1, 1) if id == _tab else Color(0.62, 0.62, 0.6)


## 当前分页选中的二级菜单 id；表里没有的页返回空串（隐藏二级菜单条）。
func _current_subtab() -> String:
	var list: Array = SUBTABS.get(_tab, [])
	if list.is_empty():
		return ""
	var want := String(_subtab.get(_tab, String(list[0]["id"])))
	for raw: Dictionary in list:
		if String(raw["id"]) == want:
			return want
	return String(list[0]["id"])


## 切换二级菜单。只重建内容区，一级分页条保持不动。
func _set_subtab(subtab_id: String) -> void:
	if _current_subtab() == subtab_id:
		return
	_close_confirm()
	_subtab[_tab] = subtab_id
	if _scroll != null:
		_scroll.scroll_vertical = 0
	_rebuild_content()


## 按当前一级分页重建二级菜单条；没有子菜单的页（配装）整条隐藏。
func _rebuild_subtabs() -> void:
	if _subtab_row == null:
		return
	for child in _subtab_row.get_children():
		_subtab_row.remove_child(child)
		child.queue_free()
	_subtab_buttons.clear()
	var list: Array = SUBTABS.get(_tab, [])
	_subtab_row.visible = not list.is_empty()
	for raw: Dictionary in list:
		var subtab_id := String(raw["id"])
		var button := Button.new()
		button.text = String(raw["name"])
		button.custom_minimum_size = Vector2(104, 26)
		button.add_theme_font_size_override("font_size", 14)
		button.pressed.connect(_set_subtab.bind(subtab_id))
		_subtab_row.add_child(button)
		_subtab_buttons[subtab_id] = button
	_update_subtab_buttons()


## 高亮当前二级菜单。
func _update_subtab_buttons() -> void:
	var current := _current_subtab()
	for raw_id in _subtab_buttons:
		var button := _subtab_buttons[String(raw_id)] as Button
		if button != null:
			button.modulate = Color(1, 1, 1) if String(raw_id) == current \
				else Color(0.62, 0.62, 0.6)


## 重建当前分页的全部内容。选择变化时整块重建，保证永远和 GameState 同步。
func _rebuild_content() -> void:
	if _content == null:
		return
	var prev_scroll: int = _scroll.scroll_vertical if _scroll != null else 0

	for child in _content.get_children():
		_content.remove_child(child)
		child.queue_free()

	_update_tab_buttons()
	var subtab := _current_subtab()
	_update_subtab_buttons()
	match _tab:
		"mission":
			if subtab == "world":
				_build_time_section(_content)
				_build_mission_params_section(_content)
				_build_spawn_section(_content)
				_build_faction_section(_content)
			else:
				_build_controls_section(_content)
				_build_mission_op_section(_content)
				_build_boss_wars_section(_content)
		"weapons":
			# 二级菜单直接对应三个出战位：一次只显示一个位的枪与配件。
			var slot_key := subtab if subtab != "" else "large1"
			var slot := "sidearm" if slot_key == "sidearm" else "large"
			_build_weapon_section(_content, slot_key, String(SLOT_TITLES[slot_key]), slot)
		"gear":
			match subtab:
				"protection":
					_build_armor_section(_content)
					_build_helmet_section(_content)
					_build_mask_section(_content)
					_build_headset_section(_content)
				"carry":
					_build_rig_section(_content)
					_build_optics_carry_section(_content)
				_:
					# 夜视仪/热成像属于光学装备，放在光学子页，避免玩家到处找。
					_build_device_section(_content)
					_build_support_marker_section(_content)
		"supplies":
			if subtab == "medical":
				_build_medical_section(_content)
			else:
				_build_throwable_section(_content)
		"purchase":
			_build_purchase_tab(_content, subtab)
		"presets":
			_build_preset_tab(_content)
		_:
			_build_weapon_section(_content, "large1", String(SLOT_TITLES["large1"]), "large")

	_update_credits()
	# 重建后恢复滚动位置，点一个按钮不会把玩家甩回顶部。
	if _scroll != null:
		_scroll.set_deferred("scroll_vertical", prev_scroll)


## 任务时段：白天/夜晚是固定时段；昼夜更替每 10 分钟自动切换一次。
func _build_time_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("任务时段"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var options := [
		["白天", "day", "白天视线正常"],
		["夜晚", "night", "夜间几乎全黑：只能看见路灯与窗灯照到的一点地方，不戴夜视仪基本没法打"],
		["昼夜更替", "cycle", "每 10 分钟自动切换白天/夜晚；切换时全场定住并黑屏"],
	]
	for option: Array in options:
		var mode := String(option[1])
		var button := Button.new()
		button.text = String(option[0])
		button.custom_minimum_size = Vector2(140, 30)
		button.modulate = Color(1, 1, 1) if GameState.time_mode == mode \
			else Color(0.62, 0.62, 0.6)
		button.tooltip_text = String(option[2])
		# 联机时世界时段由主机决定，客户端只能看不能改。
		button.disabled = Net.online() and not multiplayer.is_server()
		button.pressed.connect(_on_time_mode.bind(mode))
		row.add_child(button)
	parent.add_child(row)

	# 场景灯光总开关：这是开局前就定好的潜入配置，局内没有切换键。
	# 关灯后夜里只剩手电与门缝光：戴夜视仪的敌人不受影响，裸眼敌人只能看见约 5 米。
	var light_row := HBoxContainer.new()
	light_row.add_theme_constant_override("separation", 8)
	light_row.add_child(_small_label("场景灯光："))
	for option: Array in [
			[true, "开灯", "路灯与室内灯正常亮（默认）"],
			[false, "关灯", "路灯/室内灯全灭：夜里只剩手电与门缝光，裸眼敌人看不见你，戴夜视仪的照常"]]:
		var on := bool(option[0])
		var light_button := Button.new()
		light_button.text = String(option[1])
		light_button.custom_minimum_size = Vector2(90, 30)
		light_button.modulate = Color(1, 1, 1) if GameState.lights_enabled == on \
			else Color(0.62, 0.62, 0.6)
		light_button.tooltip_text = String(option[2])
		light_button.disabled = Net.online() and not multiplayer.is_server()
		light_button.pressed.connect(func() -> void:
			GameState.lights_enabled = on
			_rebuild_content())
		light_row.add_child(light_button)
	parent.add_child(light_row)

	# 夜战提示：环境压暗后裸眼几乎什么都看不见，不提醒的话玩家会以为是程序出错。
	if GameState.time_mode == "night" or GameState.time_mode == "cycle":
		var hint := Label.new()
		hint.text = "夜战：环境几乎全黑，先去「装备」页买一台夜视仪再部署；" \
			+ "没设备时只能靠手电（L）和上面「场景灯光」开/关来决定路灯亮不亮。"
		hint.add_theme_color_override("font_color", Color(1.0, 0.8, 0.45))
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		parent.add_child(hint)


func _on_time_mode(mode: String) -> void:
	if Net.online() and not multiplayer.is_server():
		return
	GameState.set_time_mode(mode)
	if Net.online():
		Net.broadcast_world_time(GameState.time_mode, GameState.night_mode)
	_rebuild_content()


## 任务规模：地图大小、敌人数量、空投物资数量/价值/刷新间隔。
func _build_mission_params_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("任务规模"))
	# 联机时只有主机能改；主机改完会在部署确认时把参数广播给客户端重建同一张图。
	var client_locked := Net.online() and not multiplayer.is_server()

	var map_type_row := HBoxContainer.new()
	map_type_row.add_theme_constant_override("separation", 6)
	map_type_row.add_child(_small_label("地图："))
	var names := MapStoreScript.list_names()
	# 旧版可能有人把「废弃工厂IND-04」存进了 user://maps；现在它是常规地图按钮，
	# 从自定义下拉里过滤掉，避免重复入口或误读旧固定场景。
	names.erase("废弃工厂IND-04")
	if not names.has(GameState.custom_map_name) and not names.is_empty():
		GameState.custom_map_name = names[0]
	var has_custom := names.has(GameState.custom_map_name)
	for option: Array in [["ruined", "废墟街区"], ["ind04", "废弃工厂"],
			["district", "临城街区"], ["longstreet", "远郊长街"], ["custom", "自定义地图"]]:
		var id := String(option[0])
		var b := Button.new()
		b.text = String(option[1])
		b.custom_minimum_size = Vector2(100, 26)
		b.modulate = Color(1, 1, 1) if GameState.map_id == id else Color(0.6, 0.6, 0.6)
		# 临城街区是随包分发的预设（两端都有同一份 JSON、纯数据建图），
		# PVP 与死亡竞赛联机都放行；自定义瓦片图只存在本机，联机仍只能选废墟街区。
		var preset_ok := not Net.online() or _is_pvp() or _is_deathmatch()
		b.disabled = client_locked or (id != "ruined" and not preset_ok) 			or (id == "custom" and not has_custom)
		if id == "district":
			b.tooltip_text = "现实住宅城区：主街贯通 + 生活街块，尺寸跟随下面的「地图大小」"
		elif id == "ind04":
			b.tooltip_text = "程序化废弃工厂：主厂房、功能房、装卸场、两层办公楼，" 				+ "尺寸跟随下面的「地图大小」（80×70 / 100×85 / 120×100 米）"
		elif id == "longstreet":
			b.tooltip_text = "128×256 米荒漠公路：230 米对穿射界 + 沙丘与两座村落，" 			+ "专打狙击/精确步枪（固定尺寸，不跟「地图大小」）"
		b.pressed.connect(func() -> void:
			GameState.map_id = id
			_rebuild_content())
		map_type_row.add_child(b)
	if has_custom and names.size() > 0:
		var opt := OptionButton.new()
		for name in names:
			opt.add_item(name)
		opt.selected = maxi(0, names.find(GameState.custom_map_name))
		opt.custom_minimum_size = Vector2(110, 26)
		opt.disabled = Net.online() or GameState.map_id != "custom"
		opt.item_selected.connect(func(index: int) -> void:
			GameState.custom_map_name = names[index]
			GameState.map_id = "custom"
			_rebuild_content())
		map_type_row.add_child(opt)
	parent.add_child(map_type_row)

	var map_row := HBoxContainer.new()
	map_row.add_theme_constant_override("separation", 6)
	map_row.add_child(_small_label("地图大小："))
	for option: Array in [["small", "小"], ["medium", "中"], ["large", "大"]]:
		var id := String(option[0])
		var b := Button.new()
		b.text = String(option[1])
		b.custom_minimum_size = Vector2(70, 26)
		b.modulate = Color(1, 1, 1) if GameState.map_size == id else Color(0.6, 0.6, 0.6)
		# 自定义图的尺寸由地图文件（cols/rows）决定，这三档只对废墟街区生效，
		# 选中自定义图时置灰，否则玩家会以为点了能放大。
		# 自定义图与远郊长街的尺寸都写死在预设里，这两档置灰，否则玩家会以为点了能放大。
		b.disabled = client_locked or GameState.map_id == "custom" \
			or GameState.map_id == "longstreet"
		b.pressed.connect(func() -> void:
			GameState.map_size = id
			_rebuild_content())
		map_row.add_child(b)
	if GameState.map_id == "custom":
		map_row.add_child(_small_label("（固定尺寸，不跟地图大小）"))
	elif GameState.map_id == "ind04":
		map_row.add_child(_small_label("（当前 %s）" % _ind04_size_label()))
	parent.add_child(map_row)

	# 各图配枪建议：纯提示文案，不丢任何物件到地图里。
	var hint_row := HBoxContainer.new()
	hint_row.add_theme_constant_override("separation", 6)
	hint_row.add_child(_small_label("配枪建议："))
	hint_row.add_child(_small_label(_weapon_hint()))
	parent.add_child(hint_row)

	var enemy_row := HBoxContainer.new()
	enemy_row.add_theme_constant_override("separation", 5)
	enemy_row.add_child(_small_label("敌人数量："))
	for option: Array in [[-1, "默认"], [0, "无"], [4, "4"], [8, "8"],
			[12, "12"], [16, "16"], [24, "24"], [32, "32"]]:
		var value := int(option[0])
		var b := Button.new()
		b.text = String(option[1])
		b.custom_minimum_size = Vector2(58, 26)
		b.modulate = Color(1, 1, 1) if GameState.enemy_count_override == value \
			else Color(0.6, 0.6, 0.6)
		b.disabled = client_locked
		b.pressed.connect(func() -> void:
			GameState.enemy_count_override = value
			_rebuild_content())
		enemy_row.add_child(b)
	parent.add_child(enemy_row)

	# 胜负规则与复活时间：只有玩家对抗类模式需要。
	if _is_pvp() or _is_deathmatch():
		var gap_row := HBoxContainer.new()
		gap_row.add_theme_constant_override("separation", 6)
		gap_row.add_child(_small_label("胜利分差："))
		for value: int in [5, 10, 15, 20]:
			var gb := Button.new()
			gb.text = "%d 杀" % value
			gb.custom_minimum_size = Vector2(70, 26)
			gb.modulate = Color(1, 1, 1) if GameState.win_kill_gap == value \
				else Color(0.6, 0.6, 0.6)
			gb.disabled = client_locked
			gb.pressed.connect(func() -> void:
				GameState.win_kill_gap = value
				_rebuild_content())
			gap_row.add_child(gb)
		parent.add_child(gap_row)

		var respawn_row := HBoxContainer.new()
		respawn_row.add_theme_constant_override("separation", 6)
		respawn_row.add_child(_small_label("复活时间："))
		for value: int in [0, 3, 5, 8]:
			var rb := Button.new()
			rb.text = "立即" if value == 0 else "%d 秒" % value
			rb.custom_minimum_size = Vector2(70, 26)
			rb.modulate = Color(1, 1, 1) if int(GameState.respawn_time) == value \
				else Color(0.6, 0.6, 0.6)
			rb.disabled = client_locked
			rb.pressed.connect(func() -> void:
				GameState.respawn_time = float(value)
				_rebuild_content())
			respawn_row.add_child(rb)
		parent.add_child(respawn_row)

		# 目标胜场（整场）：PvP 的房主独占设置，客户端看不到这一行。
		# 部署台每张图只开一次，比赛开始后没有重开入口，因此不需要额外的锁定逻辑。
		if _is_pvp() and not client_locked:
			var target_row := HBoxContainer.new()
			target_row.add_theme_constant_override("separation", 6)
			target_row.add_child(_small_label("目标胜场："))
			var raw_target = GameState.get("match_target_wins")
			var target_wins := int(raw_target) if raw_target != null else 3
			if target_wins <= 0:
				target_wins = 3
			for value: int in [1, 2, 3, 4, 5]:
				var tb := Button.new()
				tb.text = "%d 胜" % value
				tb.custom_minimum_size = Vector2(70, 26)
				tb.modulate = Color(1, 1, 1) if target_wins == value \
					else Color(0.6, 0.6, 0.6)
				tb.tooltip_text = "先拿到 %d 个小局胜利的一方赢下整场" % value
				tb.pressed.connect(func() -> void:
					GameState.set("match_target_wins", value)
					_rebuild_content())
				target_row.add_child(tb)
			parent.add_child(target_row)

	# 空投只在死亡竞赛生效，其它模式不显示这些参数，免得调了没有反应。
	if not _is_deathmatch():
		return

	var count_row := HBoxContainer.new()
	count_row.add_theme_constant_override("separation", 6)
	count_row.add_child(_small_label("空投数量："))
	for value: int in [2, 4, 6]:
		var b := Button.new()
		b.text = "%d 件" % value
		b.custom_minimum_size = Vector2(76, 26)
		b.modulate = Color(1, 1, 1) if GameState.supply_count == value \
			else Color(0.6, 0.6, 0.6)
		b.disabled = client_locked
		b.pressed.connect(func() -> void:
			GameState.supply_count = value
			_rebuild_content())
		count_row.add_child(b)
	parent.add_child(count_row)

	var value_row := HBoxContainer.new()
	value_row.add_theme_constant_override("separation", 6)
	value_row.add_child(_small_label("物资价值："))
	for option: Array in [[1, "低"], [2, "中"], [3, "高"]]:
		var value := int(option[0])
		var b := Button.new()
		b.text = String(option[1])
		b.custom_minimum_size = Vector2(70, 26)
		b.modulate = Color(1, 1, 1) if GameState.supply_value == value \
			else Color(0.6, 0.6, 0.6)
		b.disabled = client_locked
		b.pressed.connect(func() -> void:
			GameState.supply_value = value
			_rebuild_content())
		value_row.add_child(b)
	parent.add_child(value_row)

	var refresh_row := HBoxContainer.new()
	refresh_row.add_theme_constant_override("separation", 6)
	refresh_row.add_child(_small_label("空投间隔："))
	for value: int in [30, 60, 120]:
		var b := Button.new()
		b.text = "%d 秒" % value
		b.custom_minimum_size = Vector2(80, 26)
		b.modulate = Color(1, 1, 1) if int(GameState.supply_interval) == value \
			else Color(0.6, 0.6, 0.6)
		b.disabled = client_locked
		b.pressed.connect(func() -> void:
			GameState.supply_interval = float(value)
			_rebuild_content())
		refresh_row.add_child(b)
	parent.add_child(refresh_row)


## 敌对势力：难度决定敌人能组织多少战术、养多少人。
## PVP 没有敌人，整块隐藏，避免显示“敌人 10”这种误导信息。
## 任务行动：开启后本局不再是「杀光就结算」，而是2–3 个必做目标 + 1 个可选目标，
## 全部必做完成后解锁撤离区，进圈停留到倒计时结束才算胜利。
## 联机 / PVP / 死亡竞赛 / 训练场一律不能开：目标与刷兵还没做网络同步。
func _build_mission_op_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("任务行动"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var locked := Net.online() or _is_pvp() or _is_deathmatch() or GameState.training_range
	var options := [
		[false, "清剿模式", "杀光全部敌人即胜利（默认）"],
		[true, "任务行动", "完成必做目标后前往撤离区，越快撤离奖励越高"],
	]
	for option: Array in options:
		var enabled := bool(option[0])
		var button := Button.new()
		button.text = String(option[1])
		button.custom_minimum_size = Vector2(160, 30)
		button.modulate = Color(1, 1, 1) if GameState.mission_op == enabled else Color(0.62, 0.62, 0.6)
		button.tooltip_text = String(option[2])
		button.disabled = locked
		button.pressed.connect(_on_mission_op.bind(enabled))
		row.add_child(button)
	parent.add_child(row)
	if locked:
		parent.add_child(_small_label("联机 / 对抗 / 训练场不支持任务行动"))


func _on_mission_op(enabled: bool) -> void:
	if Net.online() or _is_pvp() or _is_deathmatch() or GameState.training_range:
		return
	GameState.mission_op = enabled
	_rebuild_content()


## Boss 战：强制派系 boss_squad（1 精英 Boss + 3 护卫），Boss 半血召唤支援、残血狂暴。
## 与任务行动同级：单机专属，联机 / 对抗 / 死亡竞赛 / 训练场一律锁死。
func _build_boss_wars_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("Boss 战"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var locked := Net.online() or _is_pvp() or _is_deathmatch() or GameState.training_range
	var options := [
		[false, "常规", "按下面选的敌对势力刷兵"],
		[true, "Boss 战", "1 精英 Boss + 3 护卫；Boss 半血召唤支援，残血进入狂暴"],
	]
	for option: Array in options:
		var enabled := bool(option[0])
		var button := Button.new()
		button.text = String(option[1])
		button.custom_minimum_size = Vector2(160, 30)
		button.modulate = Color(1, 1, 1) if GameState.boss_wars == enabled else Color(0.62, 0.62, 0.6)
		button.tooltip_text = String(option[2])
		button.disabled = locked
		button.pressed.connect(_on_boss_wars.bind(enabled))
		row.add_child(button)
	parent.add_child(row)
	if locked:
		parent.add_child(_small_label("联机 / 对抗 / 训练场不支持 Boss 战"))
	elif GameState.boss_wars:
		parent.add_child(_small_label("已固定敌对势力为「精英小队」"))


func _on_boss_wars(enabled: bool) -> void:
	if Net.online() or _is_pvp() or _is_deathmatch() or GameState.training_range:
		return
	GameState.boss_wars = enabled
	# 开了 Boss 战就直接把势力改成精英小队，否则下方的势力高亮和实际刷兵不一致。
	if enabled:
		GameState.faction_id = "boss_squad"
	_rebuild_content()


func _build_faction_section(parent: VBoxContainer) -> void:
	if Net.online() and Net.game_mode == "pvp":
		return
	parent.add_child(_section_label("敌对势力"))
	var faction_row := HBoxContainer.new()
	faction_row.add_theme_constant_override("separation", 8)
	for f: Dictionary in Factions.all():
		var fid := String(f.get("id", ""))
		# 精英小队只服务 Boss 战开关：平时不摆在势力列表里，避免和普通清剿混淆。
		if fid == "boss_squad" and not GameState.boss_wars:
			continue
		var button := Button.new()
		# 只显示势力名：战术点/编制是内部平衡数据，摆在部署台上既难读又像任务说明。
		button.text = String(f.get("label", fid))
		button.tooltip_text = String(f.get("description", ""))
		button.custom_minimum_size = Vector2(280, 30)
		button.modulate = Color(1, 1, 1) if fid == GameState.faction_id else Color(0.62, 0.62, 0.6)
		# 联机敌人按下标同步，双方必须用同一派系；主机可改，客户端锁定跟主机。
		button.disabled = Net.online() and not multiplayer.is_server()
		button.pressed.connect(_on_faction.bind(fid))
		faction_row.add_child(button)
	parent.add_child(faction_row)


## PVP 出生点：南/北两端各 3 个点，写 GameState.pvp_spawn_index。
## 合作模式整块不显示；选择只影响本地玩家，不做队伍限制。
func _build_spawn_section(parent: VBoxContainer) -> void:
	if not (Net.online() and Net.game_mode == "pvp"):
		return
	parent.add_child(_section_label("出生点"))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 4)
	var labels := ["南端 A", "南端 B", "南端 C", "北端 A", "北端 B", "北端 C"]
	for i in labels.size():
		var button := Button.new()
		button.custom_minimum_size = Vector2(272, 28)
		button.text = String(labels[i])
		button.tooltip_text = "部署后在所选出生点出生；PVP 可任选一端（自由混战）"
		button.modulate = Color(1, 1, 1) if i == GameState.pvp_spawn_index \
			else Color(0.62, 0.62, 0.6)
		button.pressed.connect(_on_spawn_point.bind(i))
		grid.add_child(button)
	parent.add_child(grid)


func _on_spawn_point(index: int) -> void:
	GameState.pvp_spawn_index = clampi(index, 0, 5)
	GameState.pvp_spawn_chosen = true
	_rebuild_content()


## 首次进入时的简短操作说明。键位从 InputMap 读，暂停菜单改键后会跟着变。
func _build_controls_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("操作说明"))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 16)
	grid.add_theme_constant_override("v_separation", 3)
	var rows := [
		["移动", "%s %s %s %s" % [
			_key_text("move_forward"), _key_text("move_left"),
			_key_text("move_back"), _key_text("move_right")]],
		["射击 / 瞄准", "%s / %s" % [_key_text("fire"), _key_text("aim")]],
		["换弹 / 射击模式", "%s / %s" % [_key_text("reload"), _key_text("fire_mode")]],
		["冲刺 / 蹲下 / 跳", "%s / %s / %s" % [
			_key_text("sprint"), _key_text("crouch"), _key_text("jump")]],
		["背包 / 暂停", "%s / %s" % [_key_text("inventory"), _key_text("pause")]],
		["投掷 / 切换 / 取消", "%s / %s / %s" % [
			_key_text("throw_grenade"), _key_text("cycle_throwable"),
			_key_text("cancel_throw")]],
		["探头", "%s / %s" % [_key_text("lean_left"), _key_text("lean_right")]],
		["手电 / 激光", _key_text("toggle_light")],
		["夜视 / 热成像", "N / T"],
	]
	for row in rows:
		var key_label := _small_label(String(row[0]))
		key_label.custom_minimum_size = Vector2(150, 0)
		grid.add_child(key_label)
		grid.add_child(_small_label(String(row[1])))
	parent.add_child(grid)
	var tip := _small_label(
		"治疗与弹药整理都在背包里：点医疗品使用（先走条，中弹会打断）；点弹夹查看余弹并装入/取出子弹。")
	tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	parent.add_child(tip)


## 读取动作当前键名。鼠标动作显示左键/右键，HUD 与操作说明共用同一套显示口径。
func _key_text(action: String) -> String:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			var key := ev as InputEventKey
			var code: int = key.physical_keycode
			if code == 0:
				code = key.keycode
			if code != 0:
				var text := OS.get_keycode_string(code)
				return "Esc" if text == "Escape" else text
		elif ev is InputEventMouseButton:
			var mouse := ev as InputEventMouseButton
			match mouse.button_index:
				MOUSE_BUTTON_LEFT:
					return "左键"
				MOUSE_BUTTON_RIGHT:
					return "右键"
				MOUSE_BUTTON_MIDDLE:
					return "中键"
	return "?"


## 一个出战位 = 一行大字标题（可点击折叠）+ 展开后的武器列表 + 弹药配置。
## loadout_key 是"哪一格"（large1/large2/sidearm），slot 是"取哪类清单"（large/sidearm）。
func _build_weapon_section(parent: VBoxContainer, loadout_key: String, title: String, slot: String) -> void:
	var selected_id := String(_loadout_ids.get(loadout_key, ""))
	var selected_def: WeaponDef = null
	if selected_id != "":
		selected_def = WeaponDefs.by_id(selected_id)
	var selected_name := "无"
	if selected_def != null:
		selected_name = selected_def.display_name

	var expanded := bool(_expanded.get(loadout_key, DEFAULT_SECTION_EXPANDED))
	var arrow := "▾" if expanded else "▸"
	var header := Button.new()
	header.custom_minimum_size = Vector2(0, 40)
	header.alignment = HORIZONTAL_ALIGNMENT_LEFT
	header.add_theme_font_size_override("font_size", 20)
	header.text = "%s　%s　·　%s" % [arrow, title, selected_name]
	header.tooltip_text = "点击展开 / 收起武器列表"
	header.pressed.connect(_toggle_section.bind(loadout_key))
	parent.add_child(header)

	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 4)
	list.visible = expanded
	parent.add_child(list)
	if not expanded:
		return

	# "无"永远排在最前面：该位不携带武器。
	var none_button := Button.new()
	none_button.custom_minimum_size = Vector2(0, 26)
	none_button.text = "无"
	none_button.modulate = Color(1, 1, 1) if selected_id == "" else Color(0.6, 0.6, 0.6)
	none_button.pressed.connect(_on_weapon.bind(loadout_key, ""))
	list.add_child(none_button)

	var grid := GridContainer.new()
	grid.columns = WEAPON_COLUMNS
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 6)
	for def: WeaponDef in WeaponDefs.by_slot(slot):
		var button := Button.new()
		button.custom_minimum_size = Vector2(272, 26)
		# 按钮上显示本次整备费（标价 × 10%），不是买断价；tooltip 两者都给。
		button.text = "%s　%s　整备 ¥%d" % [
			def.display_name, def.caliber, GameState.weapon_deploy_fee(def.id)]
		button.tooltip_text = "标价 ¥%d｜本次整备费 ¥%d\n%s｜%s｜弹夹 %d｜伤害 %d" % [
			def.price, GameState.weapon_deploy_fee(def.id),
			def.display_name, def.caliber, def.mag_size, int(def.damage)]
		button.modulate = Color(1, 1, 1) if def.id == selected_id else Color(0.6, 0.6, 0.6)
		# 三段门禁：升级树点过 → 花钱买断 → 才能带上场。
		# 没解锁和没买断的枪都看得见、点不动，tooltip 说明差哪一步。
		var gate := GameState.tree_gate("weapon", def.id)
		if not bool(gate["ok"]):
			button.disabled = true
			button.text += "　需解锁"
			button.tooltip_text += "\n%s" % String(gate["text"])
		elif not GameState.weapon_owned(def.id):
			button.disabled = true
			button.text += "　未购买"
			button.tooltip_text += "\n在「购买 · 武器」页买断 ¥%d 后可用" % def.price
		button.pressed.connect(_on_weapon.bind(loadout_key, def.id))
		grid.add_child(button)
	list.add_child(grid)

	# 只有携带具体武器时才显示弹药与配件配置；"无"没有口径可配。
	if selected_id != "":
		_build_ammo_row(list, loadout_key)
		_build_attachment_section(list, loadout_key)


## 某个武器位下方的两行小配置：口径 + 该口径的弹种 / 弹匣数量。
## 弹种列表由 Items.ammo_for_caliber() 按武器口径生成，选中值存真实弹种 id
## （如 ammo_556_m855），不再是旧的 fmj/ap/hp 抽象类型。
## 弹夹类型只由配件系统的 mag 槽决定，这里不再提供选择。
## 数据存在 GameState.ammo_per_slot，按钮只负责改值并重建界面。
func _build_ammo_row(parent: VBoxContainer, slot_key: String) -> void:
	var weapon_id := String(_loadout_ids.get(slot_key, ""))
	var def := WeaponDefs.by_id(weapon_id)
	if def == null:
		return
	var caliber_id: String = def.caliber_id

	var options: Array[Dictionary] = []
	options.assign(Items.ammo_for_caliber(caliber_id))

	# 第一行：口径名。武器表里的 "7.62x51mm" 换成乘号，和 Items 的展示名一致。
	var caliber_text: String = def.caliber.replace("x", "×")
	parent.add_child(_small_label("弹药：%s" % caliber_text))

	if options.is_empty():
		# 数据还没配到该口径时给个提示，不要把整行弹药配置吞掉。
		parent.add_child(_small_label("（该口径暂无弹种数据）"))
	else:
		# 选中项按口径解析：旧存档里的 fmj/ap/hp 会在这里换成真实弹种。
		var selected_id: String = GameState.resolve_slot_ammo(slot_key, caliber_id)
		# 超过 4 种横排会挤出行宽，改用 3 列网格（6 种正好排两行）。
		var grid: GridContainer = null
		var row: HBoxContainer = null
		if options.size() > 4:
			grid = GridContainer.new()
			grid.columns = 3
			grid.add_theme_constant_override("h_separation", 6)
			grid.add_theme_constant_override("v_separation", 4)
			parent.add_child(grid)
		else:
			row = HBoxContainer.new()
			row.add_theme_constant_override("separation", 6)
			parent.add_child(row)
		for option: Dictionary in options:
			var ammo_id: String = String(option.get("id", ""))
			var button := Button.new()
			button.custom_minimum_size = Vector2(84, 22)
			button.add_theme_font_size_override("font_size", 12)
			button.text = String(option.get("name", ammo_id))
			button.tooltip_text = _ammo_tooltip(option)
			button.modulate = Color(1, 1, 1) if ammo_id == selected_id else Color(0.6, 0.6, 0.6)
			button.pressed.connect(_on_slot_ammo_type.bind(slot_key, ammo_id))
			if grid != null:
				grid.add_child(button)
			else:
				row.add_child(button)

	# 第二行：弹匣数量 1..8，但只列出不超过胸挂容量的选项。
	# 霰弹枪没有可拆弹匣：文案改成"备弹"，按钮显示总发数（每挡 = 一个管仓容量）。
	var limit: int = _mag_limit(slot_key)
	var current_count: int = _slot_magazines(slot_key)
	var mags_row := HBoxContainer.new()
	mags_row.add_theme_constant_override("separation", 6)
	parent.add_child(mags_row)
	mags_row.add_child(_small_label("备弹：" if def.shell_reload else "弹夹："))
	for count: int in MAG_COUNT_CHOICES:
		if count > limit:
			continue
		var button := Button.new()
		button.custom_minimum_size = Vector2(34, 22)
		button.add_theme_font_size_override("font_size", 12)
		button.text = str(count * def.mag_size) if def.shell_reload else str(count)
		if current_count == count:
			button.modulate = Color(1, 1, 1)
		else:
			button.modulate = Color(0.6, 0.6, 0.6)
		if def.shell_reload:
			button.tooltip_text = "备弹 %d 发（%d 挡 × 每挡 %d 发）" % [
				count * def.mag_size, count, def.mag_size]
		else:
			button.tooltip_text = "携带 %d 个弹匣" % count
		button.pressed.connect(_on_slot_magazines.bind(slot_key, count))
		mags_row.add_child(button)
	if def.shell_reload:
		mags_row.add_child(_small_label("发（每挡 %d 发，上限 %d 挡，由胸挂决定）" % [
			def.mag_size, limit]))
	else:
		mags_row.add_child(_small_label("个（上限 %d，由胸挂决定）" % limit))

	# 散装弹药：弹种跟随上面的弹匣选择，只选"额外带多少发"。
	# 携带上限由胸挂决定；霰弹按 5 发一档，步枪按 10 发一档。
	var loose_cap := _loose_cap(slot_key)
	if loose_cap <= 0:
		return
	var loose_row := HBoxContainer.new()
	loose_row.add_theme_constant_override("separation", 6)
	parent.add_child(loose_row)
	loose_row.add_child(_small_label("散装弹药："))
	var step := 5 if def.shell_reload else 10
	var current_loose := _slot_loose(slot_key)
	for frac in [0.0, 0.25, 0.5, 0.75, 1.0]:
		var amount := int(round(loose_cap * float(frac) / float(step))) * step
		var button := Button.new()
		button.custom_minimum_size = Vector2(34, 22)
		button.add_theme_font_size_override("font_size", 12)
		button.text = str(amount)
		button.modulate = Color(1, 1, 1) if amount == current_loose \
			else Color(0.6, 0.6, 0.6)
		button.tooltip_text = "额外携带 %d 发散装弹药（同弹种）" % amount
		button.pressed.connect(_on_slot_loose.bind(slot_key, amount))
		loose_row.add_child(button)
	loose_row.add_child(_small_label("发（上限 %d，由胸挂决定）" % loose_cap))


## 弹种按钮的悬停说明：描述 + 伤害倍率 + 穿甲值，曳光/霰弹再补上特性。
func _ammo_tooltip(option: Dictionary) -> String:
	var lines: PackedStringArray = PackedStringArray()
	var desc: String = String(option.get("desc", ""))
	if desc != "":
		lines.append(desc)
	# 穿甲是挡弹率修正，显示成带符号的百分比比小数直观。
	var pen: float = float(option.get("armor_pen", 0.0))
	var stats: String = "伤害 ×%.2f　穿甲 %+d%%" % [
		float(option.get("damage_mult", 1.0)), int(round(pen * 100.0))]
	if bool(option.get("tracer", false)):
		stats += "　曳光"
	var pellets: int = int(option.get("pellets", 1))
	if pellets > 1:
		stats += "　%d 弹丸" % pellets
	lines.append(stats)
	return "\n".join(lines)


## 配件配置：单层结构。上面一排八个槽位，点中哪个槽，下面列出该槽的选项。
## 每把枪的配件各自独立（GameState.get_attachment(weapon_id, slot)）。
func _build_attachment_section(parent: VBoxContainer, loadout_key: String) -> void:
	var weapon_id := String(_loadout_ids.get(loadout_key, ""))
	if weapon_id == "":
		return
	parent.add_child(_small_label("配件："))
	var slot_grid := GridContainer.new()
	slot_grid.columns = 4
	slot_grid.add_theme_constant_override("h_separation", 6)
	slot_grid.add_theme_constant_override("v_separation", 4)
	parent.add_child(slot_grid)
	var open_slot := String(_selected_attach_slot.get(loadout_key, ""))
	var weapon_def := WeaponDefs.by_id(weapon_id)
	for slot: String in Items.SLOTS:
		# 霰弹枪是管式装填，连“弹匣”槽都不显示，避免玩家以为能装扩容匣。
		if slot == "mag" and weapon_def != null and weapon_def.shell_reload:
			continue
		var button := Button.new()
		button.custom_minimum_size = Vector2(204, 24)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		button.text = "%s: %s" % [
			String(Items.SLOT_NAME.get(slot, slot)),
			_attachment_short_name(loadout_key, weapon_id, slot)]
		button.tooltip_text = "点击查看该槽位的可选配件"
		# 按钮上不再写死容量（同一档位换口径就变），折叠状态下改由悬停给出实际发数。
		if slot == "mag" and weapon_def != null:
			var cur_mag: String = GameState.get_attachment(weapon_id, slot)
			if cur_mag == "":
				cur_mag = Items.default_attachment(slot)
			button.tooltip_text += "\n当前容量 %d 发" % Items.mag_capacity(
				cur_mag, weapon_def.caliber_id, weapon_def.mag_size)
		button.modulate = Color(1, 1, 1) if slot == open_slot else Color(0.65, 0.65, 0.63)
		button.pressed.connect(_on_select_attach_slot.bind(loadout_key, slot))
		slot_grid.add_child(button)

	if open_slot == "":
		return

	var options := GridContainer.new()
	options.columns = ATTACH_COLUMNS
	options.add_theme_constant_override("h_separation", 6)
	options.add_theme_constant_override("v_separation", 4)
	parent.add_child(options)
	var current: String = GameState.get_attachment(weapon_id, open_slot)
	var default_id: String = Items.default_attachment(open_slot)
	var shown := 0
	for attach: Dictionary in Items.attachments_for_slot(open_slot):
		var aid := String(attach.get("id", ""))
		# 只列出这把枪装得上的配件：霰弹枪没有 mag，手枪没有枪托/握把等。
		if not Items.attachment_allowed(aid, weapon_id, open_slot):
			continue
		shown += 1
		var button := Button.new()
		button.custom_minimum_size = Vector2(272, 24)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		button.text = String(attach.get("name", aid))
		var tip := String(attach.get("desc", ""))
		if open_slot == "mag" and weapon_def != null:
			tip += "\n容量 %d 发" % Items.mag_capacity(
				aid, weapon_def.caliber_id, weapon_def.mag_size)
		button.tooltip_text = "%s\n价格 ¥%d" % [tip, int(attach.get("price", 0))]
		var active: bool = current == aid or (current == "" and aid == default_id)
		button.modulate = Color(1, 1, 1) if active else Color(0.62, 0.62, 0.6)
		var owned: bool = GameState.owned_attachment(aid)
		var gate := GameState.tree_gate("attachment", aid)
		if owned:
			button.pressed.connect(
				_on_equip_attachment.bind(weapon_id, loadout_key, open_slot, aid))
		elif not bool(gate["ok"]):
			button.text += "　需解锁"
			button.tooltip_text += "\n%s" % String(gate["text"])
			button.disabled = true
		else:
			# 付款统一走「购买」页：这里只显示未买断，不提供成交入口。
			var price := int(attach.get("price", 0))
			button.text += "　¥%s 未购买" % _money(price)
			button.tooltip_text += "\n在「购买 · 武器配件」页买断"
			button.disabled = true
		options.add_child(button)
	if shown == 0:
		parent.add_child(_small_label("该枪不能安装%s配件。" % String(Items.SLOT_NAME.get(
			open_slot, open_slot))))
	if _attach_hint != "":
		parent.add_child(_small_label(_attach_hint))


## 槽位按钮上的短名。弹匣槽直接读配件系统（未配置时 GameState 返回 standard）。
func _attachment_short_name(_loadout_key: String, weapon_id: String, slot: String) -> String:
	var aid: String = GameState.get_attachment(weapon_id, slot)
	if aid == "":
		aid = Items.default_attachment(slot)
	var short_name := String(ATTACH_SHORT.get(aid, ""))
	if short_name != "":
		return short_name
	return String(Items.attachment(aid).get("name", "—"))


## ================================================================ 护甲 2.0 区块

## 防弹衣载体：本身不挡弹，决定插板数量与可覆盖部位。
## 选中后原位展开插板配置；选"无防弹衣"时不显示插板行。
func _build_armor_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("防弹衣"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var current := GameState.player_loadout.carrier_id
	for carrier: Dictionary in Items.armor_carriers():
		var id := String(carrier.get("id", ""))
		var plate_count := Items.carrier_capacity(id)
		var button := Button.new()
		button.custom_minimum_size = Vector2(272, 26)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var price := int(carrier.get("price", 0))
		var gate := GameState.tree_gate("carrier", id)
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　¥%s 未购买" % _money(price)
		button.text = "%s (最多 %d 块) 整备 ¥%d%s" % [
			String(carrier.get("name", id)), plate_count, GameState.gear_deploy_fee(price), suffix]
		if not bool(gate["ok"]):
			button.tooltip_text = String(gate["text"])
		elif not owned:
			button.tooltip_text = "在「购买 · 护甲与装具」页买断（¥%s）" % _money(price)
		else:
			button.tooltip_text = "%s\n标价 ¥%d｜本次整备费 ¥%d\n本体负重 %.1fkg（插板另算）" % [
				String(carrier.get("desc", "")), price, GameState.gear_deploy_fee(price),
				float(carrier.get("weight", 0.0))]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.6)
		button.pressed.connect(_on_carrier.bind(id))
		row.add_child(button)
	parent.add_child(row)

	if current == "carrier_none":
		return
	_build_plate_config(parent)


## 插板配置：材质 → 等级 → 部位 → 总览。所有已装插板共用同一材质与等级。
func _build_plate_config(parent: VBoxContainer) -> void:
	var lo := GameState.player_loadout
	var material_id: String = lo.plate_material
	var level: int = lo.plate_level

	# ---- 插板型号：材质 × 等级共 16 种，逐块买断；一格同定材质与等级 ----
	parent.add_child(_section_label("插板型号"))
	var combo_grid := GridContainer.new()
	combo_grid.columns = 4
	combo_grid.add_theme_constant_override("h_separation", 6)
	combo_grid.add_theme_constant_override("v_separation", 4)
	for material: Dictionary in Items.plate_materials():
		var mid := String(material.get("id", ""))
		var gate := GameState.tree_gate("plate", mid)
		for level_def: Dictionary in Items.plate_levels():
			var lv := int(level_def.get("level", 1))
			var gid := GameState.plate_gear_id(mid, lv)
			var owned := GameState.gear_owned(gid)
			var available := bool(gate["ok"]) and owned
			var block_pct := int(round(Items.plate_block(mid, lv) * 100.0))
			var price := Items.plate_price(mid, lv)
			var fee := GameState.gear_deploy_fee(price)
			var button := Button.new()
			button.custom_minimum_size = Vector2(320, 30)
			button.add_theme_font_size_override("font_size", 12)
			button.clip_text = true
			var suffix := ""
			if not bool(gate["ok"]):
				suffix = "　需解锁"
			elif not owned:
				suffix = "　¥%s 未购买" % _money(price)
			var hp_cap := int(round(Items.plate_max_hp(mid, lv)))
			button.text = "%s %s　挡 %d%%　耐 %d　整备 ¥%d%s" % [
				String(material.get("name", mid)), String(level_def.get("name", lv)),
				block_pct, hp_cap, fee, suffix]
			if not bool(gate["ok"]):
				button.tooltip_text = String(gate["text"])
			elif not owned:
				button.tooltip_text = "在「购买 · 护甲与装具」页买断这一块（¥%s）" % _money(price)
			else:
				button.tooltip_text = "%s\n每块 %.1fkg｜标价 ¥%d｜整备费 ¥%d\n挡弹 %d%%｜耐久 %d" % [
					String(material.get("desc", "")), float(material.get("weight", 0.0)),
					price, fee, block_pct, hp_cap]
			button.disabled = not available
			var selected := mid == material_id and lv == level
			button.modulate = Color(1, 1, 1) if selected else Color(0.72, 0.72, 0.7)
			button.pressed.connect(_on_plate_combo.bind(mid, lv))
			combo_grid.add_child(button)
	parent.add_child(combo_grid)

	# ---- 分部位配置：每个部位一行，−/+ 增减 ----
	parent.add_child(_section_label("分部位插板"))
	var part_box := VBoxContainer.new()
	part_box.add_theme_constant_override("separation", 3)
	for part: String in GameState.plate_slots():
		part_box.add_child(_plate_part_row(part))
	part_box.add_child(_plate_quick_row())
	parent.add_child(part_box)

	# ---- 总览：挡弹率 / 全套负重 / 走·冲刺·耐力 / 插板整备费 ----
	var unit_price: int = Items.plate_price(material_id, level)
	var summary_pct := int(round(Items.plate_block(material_id, level) * 100.0))
	var used := lo.plate_parts.size()
	var total_fee: int = GameState.gear_deploy_fee(unit_price) * used
	parent.add_child(_small_label(
		"已装 %d / %d 块 ｜ 单块挡弹 %d%%" % [used, GameState.max_plates(), summary_pct]))
	parent.add_child(_small_label(
		"总负重 %.1fkg（防弹衣 %.1f + 插板 %.1f）" % [
			lo.total_weight(),
			float(Items.armor_carrier(lo.carrier_id).get("weight", 0.0)),
			float(used) * float(Items.plate_material(material_id).get("weight", 0.0))]))
	parent.add_child(_small_label(
		"走路 ×%.2f ｜ 冲刺 ×%.2f ｜ 冲刺耐力消耗 ×%.2f ｜ 站定体力回复 ×%.2f" % [
			lo.armor_penalty(), lo.sprint_penalty(), lo.stamina_drain_mult(),
			lo.stamina_regen_mult()]))
	parent.add_child(_small_label("插板整备费 ¥%d" % total_fee))


## 单个部位的配置行：名称、数量/容量、增减按钮、防护与耐久。
## 已报废的板在部署台不会出现（部署时会换新板），所以这里只显示满耐久。
func _plate_part_row(part: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var count := GameState.plate_part_count(part)
	var cap := GameState.plate_part_capacity(part)

	var name_label := Label.new()
	name_label.text = Items.plate_part_label(part)
	name_label.custom_minimum_size = Vector2(72, 22)
	name_label.add_theme_font_size_override("font_size", 13)
	name_label.add_theme_color_override("font_color", Color(0.84, 0.86, 0.82))
	row.add_child(name_label)

	var minus := Button.new()
	minus.text = "−"
	minus.custom_minimum_size = Vector2(26, 22)
	minus.add_theme_font_size_override("font_size", 13)
	minus.disabled = count <= 0
	minus.pressed.connect(_on_plate_part_delta.bind(part, -1))
	row.add_child(minus)

	var count_label := Label.new()
	count_label.text = "%d / %d" % [count, cap]
	count_label.custom_minimum_size = Vector2(52, 22)
	count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count_label.add_theme_font_size_override("font_size", 13)
	count_label.add_theme_color_override("font_color",
		Color(1.0, 0.88, 0.55) if count > 0 else Color(0.55, 0.57, 0.53))
	row.add_child(count_label)

	var plus := Button.new()
	plus.text = "+"
	plus.custom_minimum_size = Vector2(26, 22)
	plus.add_theme_font_size_override("font_size", 13)
	plus.disabled = count >= cap
	plus.pressed.connect(_on_plate_part_delta.bind(part, 1))
	row.add_child(plus)

	var detail := Label.new()
	detail.add_theme_font_size_override("font_size", 12)
	detail.add_theme_color_override("font_color", Color(0.68, 0.7, 0.66))
	if count <= 0:
		detail.text = "—"
	else:
		var pct := int(round(Items.plate_block(
			GameState.player_loadout.plate_material,
			GameState.player_loadout.plate_level) * 100.0))
		detail.text = "%s %s ｜ 挡弹 %d%% ｜ 耐久 %d" % [
			Items.plate_material(GameState.player_loadout.plate_material).get("name", ""),
			Items.plate_level(GameState.player_loadout.plate_level).get("name", ""),
			pct, int(round(GameState.player_loadout.plate_max_hp()))]
	row.add_child(detail)
	return row


## 快捷操作：每个部位各装一块 / 全部卸下。堆满某部位仍然要玩家自己点。
func _plate_quick_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var fill := Button.new()
	fill.text = "每部位一块"
	fill.custom_minimum_size = Vector2(96, 24)
	fill.add_theme_font_size_override("font_size", 12)
	fill.pressed.connect(_on_plate_fill_default)
	row.add_child(fill)
	var clear := Button.new()
	clear.text = "全部卸下"
	clear.custom_minimum_size = Vector2(96, 24)
	clear.add_theme_font_size_override("font_size", 12)
	clear.pressed.connect(_on_plate_clear_all)
	row.add_child(clear)
	var total := Label.new()
	total.add_theme_font_size_override("font_size", 12)
	total.add_theme_color_override("font_color", Color(0.68, 0.7, 0.66))
	total.text = "总容量 %d 块" % GameState.max_plates()
	row.add_child(total)
	return row


## 头盔：防护完全由型号决定，没有插板。
func _build_helmet_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("头盔"))
	# 头盔型号多，宽屏排 4 列；每个按钮都带防护与整备费，不需要再点开看。
	var grid := GridContainer.new()
	grid.columns = HELMET_COLUMNS
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 4)
	var current := GameState.player_loadout.helmet_id
	for helmet: Dictionary in Items.helmets():
		var id := String(helmet.get("id", ""))
		var block := float(helmet.get("block", 0.0))
		var button := Button.new()
		button.custom_minimum_size = Vector2(320, 26)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var price := int(helmet.get("price", 0))
		var gate := GameState.tree_gate("helmet", GameState.gear_unlock_target(id))
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　¥%s 未购买" % _money(price)
		button.text = "%s　防护 %d%% ｜ 整备 ¥%d%s" % [
			String(helmet.get("name", id)), int(round(block * 100.0)),
			GameState.gear_deploy_fee(price), suffix]
		if not bool(gate["ok"]):
			button.tooltip_text = String(gate["text"])
		elif not owned:
			button.tooltip_text = "在「购买 · 护甲与装具」页买断（¥%s）" % _money(price)
		else:
			button.tooltip_text = "%s\n标价 ¥%d｜本次整备费 ¥%d\n覆盖部位：%s\n负重 %.1fkg｜视野遮挡 %d%%" % [
				String(helmet.get("desc", "")), price, GameState.gear_deploy_fee(price),
				_helmet_parts_text(helmet.get("parts", [])),
				float(helmet.get("weight", 0.0)),
				int(round(Items.helmet_occlusion(id) * 100.0))]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.6)
		button.pressed.connect(_on_helmet.bind(id))
		grid.add_child(button)
	parent.add_child(grid)


## 面罩：装在头盔前面，按等级挡脸；受击会出现裂痕。
func _build_mask_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("头盔面罩"))
	var grid := GridContainer.new()
	grid.columns = 4
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 4)
	var current := GameState.player_loadout.mask_id
	for mask: Dictionary in Items.masks():
		var id := String(mask.get("id", ""))
		var block := float(mask.get("block", 0.0))
		var price := int(mask.get("price", 0))
		var button := Button.new()
		button.custom_minimum_size = Vector2(348, 26)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var gate := GameState.tree_gate("mask", id)
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　¥%s 未购买" % _money(price)
		button.text = "%s　挡脸 %d%% ｜ 整备 ¥%d%s" % [
			String(mask.get("name", id)), int(round(block * 100.0)),
			GameState.gear_deploy_fee(price), suffix]
		if not bool(gate["ok"]):
			button.tooltip_text = String(gate["text"])
		elif not owned:
			button.tooltip_text = "在「购买 · 护甲与装具」页买断（¥%s）" % _money(price)
		else:
			button.tooltip_text = "%s\n标价 ¥%d｜本次整备费 ¥%d\n负重 %.1fkg｜挡下 2/4 发出现裂痕" % [
				String(mask.get("desc", "")), price, GameState.gear_deploy_fee(price),
				float(mask.get("weight", 0.0))]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.6)
		button.pressed.connect(_on_mask.bind(id))
		grid.add_child(button)
	parent.add_child(grid)


## 耳机：只降低闪光弹耳鸣时长，不影响防弹。
func _build_headset_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("战术耳机"))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 4)
	var current := GameState.player_loadout.headset_id
	for headset: Dictionary in Items.headsets():
		var id := String(headset.get("id", ""))
		var mult := float(headset.get("tinnitus_mult", 1.0))
		var price := int(headset.get("price", 0))
		var button := Button.new()
		button.custom_minimum_size = Vector2(368, 26)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var gate := GameState.tree_gate("headset", id)
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　¥%s 未购买" % _money(price)
		button.text = "%s　耳鸣 %d%% ｜ 整备 ¥%d%s" % [
			String(headset.get("name", id)), int(round(mult * 100.0)),
			GameState.gear_deploy_fee(price), suffix]
		if not bool(gate["ok"]):
			button.tooltip_text = String(gate["text"])
		elif not owned:
			button.tooltip_text = "在「购买 · 护甲与装具」页买断（¥%s）" % _money(price)
		else:
			button.tooltip_text = "%s\n标价 ¥%d｜本次整备费 ¥%d\n负重 %.1fkg" % [
				String(headset.get("desc", "")), price, GameState.gear_deploy_fee(price),
				float(headset.get("weight", 0.0))]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.6)
		button.pressed.connect(_on_headset.bind(id))
		grid.add_child(button)
	parent.add_child(grid)


## 胸挂：只决定能带几个弹匣。
func _build_rig_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("胸挂"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var current := GameState.player_loadout.rig_id
	for rig: Dictionary in Items.rigs():
		var id := String(rig.get("id", ""))
		var mag_slots := int(rig.get("max_magazines", 2))
		var button := Button.new()
		button.custom_minimum_size = Vector2(210, 26)
		button.add_theme_font_size_override("font_size", 12)
		button.text = "%s (%d 弹夹)" % [String(rig.get("name", id)), mag_slots]
		button.tooltip_text = "%s\n可携带弹夹上限 %d\n负重 %.1fkg" % [
			String(rig.get("desc", "")), mag_slots, float(rig.get("weight", 0.0))]
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.6)
		button.pressed.connect(_on_rig.bind(id))
		row.add_child(button)
	parent.add_child(row)


## 投掷物：三种各带几枚，总量上限由胸挂决定，部署时按选择覆盖库存。
func _build_throwable_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("投掷物"))
	var cap := GameState.max_throwables()
	var total := _throwable_total()
	parent.add_child(_small_label("已带 %d / %d" % [total, cap]))
	for id: String in GameState.THROWABLE_IDS:
		var count := int(GameState.deployed_throwables.get(id, 0))
		var available := GameState.throwable_available(id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var state_text := "" if available else "　未购买"
		var label := _small_label("%s ×%d　¥%d/枚%s" % [
			String(GameState.THROWABLE_NAMES.get(id, id)), count,
			GameState.throwable_price_of(id), state_text])
		label.custom_minimum_size = Vector2(300, 0)
		row.add_child(label)

		var minus := Button.new()
		minus.text = "−"
		minus.custom_minimum_size = Vector2(30, 24)
		minus.disabled = count <= 0
		minus.pressed.connect(_on_throwable_delta.bind(id, -1))
		row.add_child(minus)

		var plus := Button.new()
		plus.text = "+"
		plus.custom_minimum_size = Vector2(30, 24)
		plus.disabled = total >= cap or not available
		if not available:
			plus.tooltip_text = "未购买：先在「购买 · 投掷物」页买断"
		plus.pressed.connect(_on_throwable_delta.bind(id, 1))
		row.add_child(plus)
		parent.add_child(row)


func _throwable_total() -> int:
	var total := 0
	for id: String in GameState.THROWABLE_IDS:
		total += int(GameState.deployed_throwables.get(id, 0))
	return total


func _on_throwable_delta(id: String, delta: int) -> void:
	if delta > 0 and not GameState.throwable_available(id):
		return
	var current := int(GameState.deployed_throwables.get(id, 0))
	var next := current + delta
	if next < 0:
		next = 0
	# 加号在总数到上限时禁用；这里再兜一次，避免连点越界。
	if delta > 0 and _throwable_total() >= GameState.max_throwables():
		next = current
	GameState.deployed_throwables[id] = next
	_rebuild_content()


## 背包备用瞄具：从已购买的瞄具里选最多 3 件带进图，局内可在背包里耗时更换。
## 已装在枪上的那件不再占背包位；携带的瞄具计入负重。
func _build_optics_carry_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("备用瞄具"))
	var grid := GridContainer.new()
	# 与光学设备区一致用两列：1280 宽窗口下不会把第三列挤出面板。
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 4)
	var shown := 0
	for a: Dictionary in Items.optics():
		var aid := String(a.get("id", ""))
		var price := int(a.get("price", 0))
		if price <= 0 or not GameState.owned_attachment(aid):
			continue
		shown += 1
		var carried: bool = GameState.carried_optics.has(aid)
		var mounted := false
		for raw_wid in GameState.deployed_weapon_ids:
			if GameState.effective_optic(String(raw_wid)) == aid:
				mounted = true
				break
		var button := Button.new()
		button.custom_minimum_size = Vector2(300, 26)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var state_text := "已装入背包" if carried else ("已装在枪上" if mounted else "放入背包")
		button.text = "%s　%s" % [String(a.get("name", aid)), state_text]
		button.disabled = mounted and not carried
		button.modulate = Color(1, 1, 1) if carried else Color(0.68, 0.68, 0.65)
		button.tooltip_text = String(a.get("desc", ""))
		button.pressed.connect(_on_toggle_carried_optic.bind(aid))
		grid.add_child(button)
	if shown > 0:
		parent.add_child(grid)
		# 备用瞄具不再白带：每件按标价一成收整备费。
		parent.add_child(_small_label("备用瞄具整备费 ¥%d" % GameState.carried_optic_deploy_fee()))
	if _carry_hint != "":
		parent.add_child(_small_label(_carry_hint))


func _on_toggle_carried_optic(aid: String) -> void:
	_carry_hint = ""
	if GameState.carried_optics.has(aid):
		GameState.uncarry_optic(aid)
	elif not GameState.carry_optic(aid):
		_carry_hint = "背包最多携带 %d 件备用瞄具" % GameState.CARRIED_OPTIC_LIMIT
	_rebuild_content()


## 医疗物资：四种消耗品各带几件，上限取 Items.CONSUMABLES 的 stack_max。
## 和投掷物一样只改 GameState.deployed_medical，部署时才覆盖库存。
func _build_medical_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("医疗物资"))
	for id: String in GameState.MEDICAL_IDS:
		var count := int(GameState.deployed_medical.get(id, 0))
		var available := GameState.medical_available(id)
		var gate := GameState.tree_gate("consumable", id)
		var state_text := ""
		if not bool(gate["ok"]):
			state_text = "　需解锁"
		elif not GameState.medical_owned(id):
			state_text = "　未购买"
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var label := _small_label("%s ×%d　¥%d/个%s" % [
			String(Items.consumable(id).get("name", id)), count,
			GameState.medical_price_of(id), state_text])
		label.custom_minimum_size = Vector2(300, 0)
		row.add_child(label)

		var minus := Button.new()
		minus.text = "−"
		minus.custom_minimum_size = Vector2(30, 24)
		minus.disabled = count <= 0
		minus.pressed.connect(_on_medical_delta.bind(id, -1))
		row.add_child(minus)

		var plus := Button.new()
		plus.text = "+"
		plus.custom_minimum_size = Vector2(30, 24)
		plus.disabled = count >= GameState.medical_stack_max(id) or not available
		if not available:
			plus.tooltip_text = String(gate["text"]) if not bool(gate["ok"]) 				else "未购买：先在「购买 · 医疗物资」页买断"
		plus.pressed.connect(_on_medical_delta.bind(id, 1))
		row.add_child(plus)
		parent.add_child(row)


func _on_medical_delta(id: String, delta: int) -> void:
	if delta > 0 and not GameState.medical_available(id):
		return
	var next: int = clampi(int(GameState.deployed_medical.get(id, 0)) + delta,
		0, GameState.medical_stack_max(id))
	GameState.deployed_medical[id] = next
	_rebuild_content()


## 换胸挂后总上限可能变小，按顺序裁掉超出部分（先裁最后的闪光弹）。
func _clamp_throwables() -> void:
	var cap := GameState.max_throwables()
	var order: Array = GameState.THROWABLE_IDS.duplicate()
	order.reverse()
	while _throwable_total() > cap:
		var trimmed := false
		for raw_id in order:
			var id := String(raw_id)
			var count := int(GameState.deployed_throwables.get(id, 0))
			if count > 0:
				GameState.deployed_throwables[id] = count - 1
				trimmed = true
				break
		if not trimmed:
			break


## 支援标记弹：买断解锁（跟光学设备同一套），买了就是本局无限携带。
## 不写整备费：它是设备不是消耗品，死一次不该再花一遍钱。
func _build_support_marker_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("支援标记弹"))
	var grid := GridContainer.new()
	grid.columns = DEVICE_COLUMNS
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 4)
	for raw_id in GameState.SUPPORT_PRICES.keys():
		var id := String(raw_id)
		var owned := GameState.support_owned(id)
		var ready := GameState.support_available(id)
		var gate := GameState.tree_gate("support", id)
		var button := Button.new()
		button.custom_minimum_size = Vector2(300, 26)
		button.add_theme_font_size_override("font_size", 12)
		var price := GameState.support_price(id)
		# 这里只显示状态：买断在「购买」页完成，避免两处都能扣钱。
		# 已买断但升级树没点（老存档）同样算未解锁——不然又能白拿。
		var state_text := "可携带" if ready else "需解锁"
		if not ready and bool(gate["ok"]) and not owned:
			state_text = "¥%s 未购买" % _money(price)
		button.text = "%s　%s" % [GameState.support_name(id), state_text]
		if not bool(gate["ok"]):
			button.tooltip_text = String(gate["text"])
		elif not owned:
			button.tooltip_text = "在「购买 · 支援标记弹」页买断"
		button.disabled = true
		grid.add_child(button)
	parent.add_child(grid)
	# 携带数量：共用槽位，上限看胸挂（无 1 / 轻 2 / 重 3）。带得多走得慢。
	var carry_row := HBoxContainer.new()
	carry_row.add_theme_constant_override("separation", 8)
	var limit := GameState.support_carry_limit()
	GameState.clamp_support_carry()
	var carry_minus := Button.new()
	carry_minus.text = "−"
	carry_minus.custom_minimum_size = Vector2(34, 26)
	carry_minus.disabled = GameState.support_carry <= 0
	carry_minus.pressed.connect(_on_support_carry.bind(-1))
	carry_row.add_child(carry_minus)
	var carry_label := _small_label("携带 %d / %d 枚　每枚 ¥%d" % [
		GameState.support_carry, limit, GameState.SUPPORT_CARRY_DEPLOY_FEE])
	carry_label.custom_minimum_size = Vector2(120, 22)
	carry_row.add_child(carry_label)
	var carry_plus := Button.new()
	carry_plus.text = "+"
	carry_plus.custom_minimum_size = Vector2(34, 26)
	carry_plus.disabled = GameState.support_carry >= limit
	carry_plus.pressed.connect(_on_support_carry.bind(1))
	carry_row.add_child(carry_plus)
	var speed_pct := int(round(GameState.support_carry_speed_mult() * 100.0))
	carry_row.add_child(_small_label("移动速度 %d%%" % speed_pct))
	parent.add_child(carry_row)


func _on_support_carry(delta: int) -> void:
	GameState.set_support_carry(GameState.support_carry + delta)
	Sfx.play("switch", -12.0, 0.9)
	_rebuild_content()


## 光学设备：买断解锁，但一局只能佩戴一件（一种夜视或热成像）。
## 点未拥有的条目先购买再佩戴；点已拥有但未佩戴的条目直接换上。
func _build_device_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("光学设备"))
	var grid := GridContainer.new()
	grid.columns = DEVICE_COLUMNS
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 4)
	for raw_id in ["nvg_standard", "nvg_mono", "nvg_highgain", "nvg_wide", "thermal"]:
		var id := String(raw_id)
		var owned := GameState.device_owned(id)
		var equipped := GameState.equipped_device == id
		var gate := GameState.tree_gate("device", id)
		var button := Button.new()
		button.custom_minimum_size = Vector2(300, 26)
		button.add_theme_font_size_override("font_size", 12)
		var state_text := "已佩戴" if equipped else ("佩戴" if owned \
			else ("需解锁" if not bool(gate["ok"]) \
				else "¥%s 未购买" % _money(GameState.device_price(id))))
		button.text = "%s　%s" % [GameState.device_name(id), state_text]
		if not owned:
			button.tooltip_text = String(gate["text"]) if not bool(gate["ok"]) \
				else "在「购买 · 光学设备」页买断"
		button.disabled = equipped or not owned
		button.pressed.connect(_on_select_device.bind(id))
		grid.add_child(button)
	parent.add_child(grid)
	var none_button := Button.new()
	none_button.custom_minimum_size = Vector2(300, 24)
	none_button.add_theme_font_size_override("font_size", 12)
	none_button.text = "不佩戴光学设备"
	none_button.disabled = GameState.equipped_device == ""
	none_button.pressed.connect(_on_select_device.bind(""))
	parent.add_child(none_button)
	if _device_hint != "":
		var hint := _small_label(_device_hint)
		hint.add_theme_color_override("font_color", Color(0.92, 0.5, 0.42))
		parent.add_child(hint)


func _on_select_device(id: String) -> void:
	if id != "" and not GameState.device_owned(id):
		_device_hint = "未解锁：在「购买」页购买 %s" % GameState.device_name(id)
		_rebuild_content()
		return
	_device_hint = "未佩戴设备" if id == "" \
		else "已佩戴 %s" % GameState.device_name(id)
	GameState.set_equipped_device(id)
	_rebuild_content()


## 购买页：所有买断商品集中在这里，成交前必须过确认弹窗。
## 装备页与武器页只负责「装配」，不承担付款，避免误触直接扣钱。
## 购买页按二级菜单分组：一次只列出「光学设备 / 支援标记弹 / 武器配件」其中一类，
## 三类商品的价格与已拥有状态各自独立，混在一页会让玩家重复滚动。
func _build_purchase_tab(parent: VBoxContainer, group := "devices") -> void:
	if _purchase_hint != "":
		var hint := _small_label(_purchase_hint)
		hint.add_theme_color_override("font_color", Color(0.92, 0.78, 0.42))
		parent.add_child(hint)

	match group:
		"weapons":
			parent.add_child(_section_label("主武器"))
			_add_weapon_purchase_grid(parent, "large")
			parent.add_child(_section_label("手枪"))
			_add_weapon_purchase_grid(parent, "sidearm")
		"medical":
			parent.add_child(_section_label("医疗物资"))
			var med_grid := GridContainer.new()
			med_grid.columns = 1
			med_grid.add_theme_constant_override("v_separation", 2)
			for id: String in GameState.MEDICAL_IDS:
				var mgate := GameState.tree_gate("consumable", id)
				med_grid.add_child(_purchase_row(
					"%s（单件 ¥%d）" % [String(Items.consumable(id).get("name", id)),
						GameState.medical_price_of(id)],
					GameState.medical_price_of(id), GameState.medical_owned(id),
					_purchase_medical.bind(id), bool(mgate["ok"]), String(mgate["text"])))
			parent.add_child(med_grid)
		"throwables":
			parent.add_child(_section_label("投掷物"))
			var th_grid := GridContainer.new()
			th_grid.columns = 1
			th_grid.add_theme_constant_override("v_separation", 2)
			for id: String in GameState.THROWABLE_IDS:
				th_grid.add_child(_purchase_row(
					String(GameState.THROWABLE_NAMES.get(id, id)),
					GameState.throwable_price_of(id), GameState.throwable_owned(id),
					_purchase_throwable.bind(id)))
			parent.add_child(th_grid)
		"supports":
			parent.add_child(_section_label("支援标记弹"))
			var support_grid := GridContainer.new()
			support_grid.columns = 1
			support_grid.add_theme_constant_override("v_separation", 2)
			for raw_id in GameState.SUPPORT_PRICES.keys():
				var id := String(raw_id)
				support_grid.add_child(_purchase_row(GameState.support_name(id),
					GameState.support_price(id), GameState.support_owned(id),
					_purchase_support.bind(id)))
			parent.add_child(support_grid)
		"gear":
			parent.add_child(_section_label("防弹衣载体"))
			_gear_purchase_grid(parent, _gear_ids_of("carrier"))
			parent.add_child(_section_label("插板（每块独立买断）"))
			_gear_purchase_grid(parent, _gear_ids_of("plate"))
			parent.add_child(_section_label("头盔"))
			_gear_purchase_grid(parent, _gear_ids_of("helmet"))
			parent.add_child(_section_label("头盔面罩"))
			_gear_purchase_grid(parent, _gear_ids_of("mask"))
			parent.add_child(_section_label("战术耳机"))
			_gear_purchase_grid(parent, _gear_ids_of("headset"))
		"attachments":
			parent.add_child(_section_label("武器配件"))
			for slot: String in Items.SLOTS:
				var entries: Array[Dictionary] = []
				for raw_attach: Dictionary in Items.attachments_for_slot(slot):
					var price := int(raw_attach.get("price", 0))
					if price <= 0:
						continue
					var aid := String(raw_attach.get("id", ""))
					entries.append({"id": aid, "name": String(raw_attach.get("name", aid)),
						"price": price})
				if entries.is_empty():
					continue
				parent.add_child(_small_label(String(Items.SLOT_NAME.get(slot, slot))))
				var grid := GridContainer.new()
				grid.columns = 1
				grid.add_theme_constant_override("v_separation", 2)
				for entry: Dictionary in entries:
					var aid := String(entry["id"])
					grid.add_child(_purchase_row(String(entry["name"]), int(entry["price"]),
						GameState.owned_attachment(aid), _purchase_attachment.bind(aid)))
				parent.add_child(grid)
		_:
			parent.add_child(_section_label("光学设备"))
			var device_grid := GridContainer.new()
			device_grid.columns = 1
			device_grid.add_theme_constant_override("v_separation", 2)
			for raw_id in ["nvg_standard", "nvg_mono", "nvg_highgain", "nvg_wide", "thermal"]:
				var id := String(raw_id)
				device_grid.add_child(_purchase_row(GameState.device_name(id),
					GameState.device_price(id), GameState.device_owned(id),
					_purchase_device.bind(id)))
			parent.add_child(device_grid)


## 武器购买清单：按槽位分节，每行一把枪（解锁状态 + 买断价 + 已拥有）。
func _add_weapon_purchase_grid(parent: VBoxContainer, slot: String) -> void:
	var grid := GridContainer.new()
	grid.columns = 1
	grid.add_theme_constant_override("v_separation", 2)
	for def: WeaponDef in WeaponDefs.by_slot(slot):
		var gate := GameState.tree_gate("weapon", def.id)
		grid.add_child(_purchase_row(
			"%s　%s" % [def.display_name, def.caliber], def.price,
			GameState.weapon_owned(def.id), _purchase_weapon.bind(def.id),
			bool(gate["ok"]), String(gate["text"])))
	parent.add_child(grid)


## 一行商品：名称 + 价格 + 购买/已拥有/未解锁。
## unlocked=false 时按钮禁用，tooltip 说明缺哪一步（升级树 / 前置任务）。
func _purchase_row(item_name: String, price: int, owned: bool, action: Callable,
		unlocked := true, lock_text := "") -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var name_label := Label.new()
	name_label.text = item_name
	name_label.custom_minimum_size = Vector2(380, 26)
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.add_theme_font_size_override("font_size", 14)
	row.add_child(name_label)
	var price_label := _small_label("¥%s" % _money(price))
	price_label.custom_minimum_size = Vector2(96, 26)
	row.add_child(price_label)
	var buy := Button.new()
	if owned:
		buy.text = "已拥有"
	elif not unlocked:
		buy.text = "需解锁"
	else:
		buy.text = "购买"
	buy.custom_minimum_size = Vector2(120, 26)
	buy.add_theme_font_size_override("font_size", 12)
	buy.disabled = owned or not unlocked
	if not owned and not unlocked:
		buy.tooltip_text = lock_text
	elif not owned:
		buy.pressed.connect(action)
	row.add_child(buy)
	return row


func _purchase_weapon(weapon_id: String) -> void:
	var def := WeaponDefs.by_id(weapon_id)
	if def == null:
		return
	_ask_purchase("weapon", weapon_id, def.display_name, def.price)


func _purchase_medical(id: String) -> void:
	_ask_purchase("medical", id, String(Items.consumable(id).get("name", id)),
		GameState.medical_price_of(id))


func _purchase_throwable(id: String) -> void:
	_ask_purchase("throwable", id, String(GameState.THROWABLE_NAMES.get(id, id)),
		GameState.throwable_price_of(id))


func _purchase_support(id: String) -> void:
	_ask_purchase("support", id, GameState.support_name(id), GameState.support_price(id))


func _purchase_device(id: String) -> void:
	_ask_purchase("device", id, GameState.device_name(id), GameState.device_price(id))


func _purchase_attachment(aid: String) -> void:
	var item := Items.attachment(aid)
	_ask_purchase("attachment", aid, String(item.get("name", aid)),
		int(item.get("price", 0)))


## 购买页某一类装具的 id 列表（跳过标价 0 的"无"档）。
func _gear_ids_of(kind: String) -> Array[String]:
	var out: Array[String] = []
	for gid in GameState.gear_catalog_ids():
		if GameState.gear_kind(gid) == kind:
			out.append(gid)
	return out


func _gear_purchase_grid(parent: VBoxContainer, ids: Array[String]) -> void:
	var grid := GridContainer.new()
	grid.columns = 1
	grid.add_theme_constant_override("v_separation", 2)
	for gid in ids:
		var gate := GameState.tree_gate(GameState.gear_kind(gid), GameState.gear_unlock_target(gid))
		grid.add_child(_purchase_row(GameState.gear_label(gid), GameState.gear_price(gid),
			GameState.gear_owned(gid), _purchase_gear.bind(gid),
			bool(gate["ok"]), String(gate["text"])))
	parent.add_child(grid)


func _purchase_gear(id: String) -> void:
	_ask_purchase("gear", id, GameState.gear_label(id), GameState.gear_price(id))


## 确认弹窗：整层拦截点击，取消/确认都可以退出；资金不足时直接给提示，不弹窗。
func _ask_purchase(category: String, id: String, item_name: String, price: int) -> void:
	_purchase_hint = ""
	if GameState.economy_enabled and not GameState.can_afford(price):
		_purchase_hint = "资金不足：%s 需要 ¥%s，当前 ¥%s" % [
			item_name, _money(price), _money(GameState.credits)]
		_rebuild_content()
		return
	_close_confirm()
	var layer := Control.new()
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(layer)

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(460, 0)
	center.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)

	box.add_child(_section_label("确认购买"))
	var words := Label.new()
	words.text = "花费 ¥%s 购买「%s」？" % [_money(price), item_name]
	words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_theme_font_size_override("font_size", 15)
	box.add_child(words)
	box.add_child(_small_label("当前资金 ¥%s　→　购买后 ¥%s" % [
		_money(GameState.credits), _money(GameState.credits - price)]))

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 10)
	var cancel := Button.new()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(110, 32)
	cancel.pressed.connect(_close_confirm)
	buttons.add_child(cancel)
	var confirm := Button.new()
	confirm.text = "确认购买"
	confirm.custom_minimum_size = Vector2(130, 32)
	confirm.pressed.connect(_confirm_purchase.bind(category, id, item_name, price))
	buttons.add_child(confirm)
	box.add_child(buttons)
	_confirm_layer = layer


func _confirm_purchase(category: String, id: String, item_name: String, price: int) -> void:
	_close_confirm()
	var ok := false
	match category:
		"weapon":
			ok = GameState.buy_weapon(id)
		"medical":
			ok = GameState.buy_medical(id)
		"throwable":
			ok = GameState.buy_throwable(id)
		"support":
			ok = GameState.buy_support(id)
		"device":
			ok = GameState.buy_device(id)
		"attachment":
			ok = GameState.buy_item(id)
		"gear":
			ok = GameState.buy_gear(id)
	if ok:
		_purchase_hint = "已购买 %s（¥%s）" % [item_name, _money(price)]
		Sfx.play("switch", -8.0, 1.1)
	else:
		_purchase_hint = "购买失败：资金不足或未满足解锁条件（%s）" % item_name
	_rebuild_content()


func _close_confirm() -> void:
	if _confirm_layer != null and is_instance_valid(_confirm_layer):
		_confirm_layer.queue_free()
	_confirm_layer = null


## 弹窗骨架：整层拦截点击 + 居中面板 + 标题，返回往里面塞内容的 VBox。
## 购买弹窗有自己一套稳定流程，这里只给配装的覆盖/重命名用。
func _build_modal(title: String) -> VBoxContainer:
	_close_confirm()
	var layer := Control.new()
	layer.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	layer.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(layer)

	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.62)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	layer.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(460, 0)
	center.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 22)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	margin.add_child(box)
	box.add_child(_section_label(title))
	_confirm_layer = layer
	return box


## 弹窗底部的取消/确认按钮。确认按钮按下先关弹窗，再执行回调。
func _modal_buttons(box: VBoxContainer, confirm_text: String, on_confirm: Callable) -> void:
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 10)
	var cancel := Button.new()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(110, 32)
	cancel.pressed.connect(_close_confirm)
	buttons.add_child(cancel)
	var confirm := Button.new()
	confirm.text = confirm_text
	confirm.custom_minimum_size = Vector2(130, 32)
	confirm.pressed.connect(func() -> void:
		_close_confirm()
		on_confirm.call()
	)
	buttons.add_child(confirm)
	box.add_child(buttons)


## 通用确认弹窗：只显示文字，动作交给调用方。
func _open_confirm_dialog(title: String, words_text: String, detail: String,
		confirm_text: String, on_confirm: Callable) -> void:
	var box := _build_modal(title)
	var words := Label.new()
	words.text = words_text
	words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_theme_font_size_override("font_size", 15)
	box.add_child(words)
	if detail != "":
		box.add_child(_small_label(detail))
	_modal_buttons(box, confirm_text, on_confirm)


## 重命名弹窗：输入新名字，校验非空/不重名后写回文件。
func _open_rename_dialog(old_name: String) -> void:
	var box := _build_modal("重命名配装")
	box.add_child(_small_label("把「%s」改成：" % old_name))
	var edit := LineEdit.new()
	edit.text = old_name
	edit.max_length = 24
	edit.custom_minimum_size = Vector2(400, 30)
	box.add_child(edit)
	var hint := _small_label("")
	box.add_child(hint)
	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 10)
	var cancel := Button.new()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(110, 32)
	cancel.pressed.connect(_close_confirm)
	buttons.add_child(cancel)
	var confirm := Button.new()
	confirm.text = "改名"
	confirm.custom_minimum_size = Vector2(130, 32)
	buttons.add_child(confirm)
	box.add_child(buttons)
	confirm.pressed.connect(func() -> void:
		var new_name := edit.text.strip_edges()
		if new_name == "":
			hint.text = "名字不能为空"
			return
		if new_name == old_name:
			_close_confirm()
			return
		if GameState.has_loadout_preset_named(new_name):
			hint.text = "已经有同名配装「%s」" % new_name
			return
		_close_confirm()
		if GameState.rename_loadout_preset(old_name, new_name):
			_preset_hint = "已把「%s」重命名为「%s」" % [old_name, new_name]
			_preset_name_text = new_name
		else:
			_preset_hint = "重命名失败"
		_rebuild_content()
	)


## 配装预设：命名保存多套，列出所有存档，每套可读取或删除。
func _build_preset_tab(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("配装预设"))

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	_preset_name_edit = LineEdit.new()
	_preset_name_edit.placeholder_text = "配装名称，例如：夜战突击"
	_preset_name_edit.text = _preset_name_text
	_preset_name_edit.max_length = 24
	_preset_name_edit.custom_minimum_size = Vector2(360, 30)
	_preset_name_edit.text_changed.connect(_on_preset_name_changed)
	row.add_child(_preset_name_edit)

	var save_button := Button.new()
	save_button.text = "保存当前配装"
	save_button.custom_minimum_size = Vector2(180, 30)
	save_button.pressed.connect(_on_save_preset)
	row.add_child(save_button)
	parent.add_child(row)

	var names := GameState.list_loadout_presets()
	if names.is_empty():
		parent.add_child(_small_label("还没有保存过配装。"))
	else:
		# 2 列排列：名字 + 读取 / 保存 / 重命名 / 删除，四个按钮一行放得下。
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 10)
		grid.add_theme_constant_override("v_separation", 6)
		for preset_name: String in names:
			var card := HBoxContainer.new()
			card.add_theme_constant_override("separation", 4)
			var name_label := Label.new()
			name_label.text = preset_name
			name_label.custom_minimum_size = Vector2(220, 28)
			name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
			card.add_child(name_label)

			var load_button := Button.new()
			load_button.text = "读取"
			load_button.custom_minimum_size = Vector2(64, 28)
			load_button.pressed.connect(_on_load_preset.bind(preset_name))
			card.add_child(load_button)

			# 卡片上直接"保存"= 用当前配装覆盖这一套，方便随时把改动写回去。
			var overwrite_button := Button.new()
			overwrite_button.text = "保存"
			overwrite_button.tooltip_text = "用当前部署台里的配装覆盖「%s」" % preset_name
			overwrite_button.custom_minimum_size = Vector2(64, 28)
			overwrite_button.pressed.connect(_request_save_preset.bind(preset_name))
			card.add_child(overwrite_button)

			var rename_button := Button.new()
			rename_button.text = "重命名"
			rename_button.custom_minimum_size = Vector2(76, 28)
			rename_button.pressed.connect(_open_rename_dialog.bind(preset_name))
			card.add_child(rename_button)

			var delete_button := Button.new()
			delete_button.text = "删除"
			delete_button.custom_minimum_size = Vector2(64, 28)
			delete_button.pressed.connect(_on_delete_preset.bind(preset_name))
			card.add_child(delete_button)
			grid.add_child(card)
		parent.add_child(grid)

	if _preset_hint != "":
		parent.add_child(_small_label(_preset_hint))


func _on_preset_name_changed(text: String) -> void:
	_preset_name_text = text


func _on_save_preset() -> void:
	var preset_name := _preset_name_text
	if _preset_name_edit != null:
		preset_name = _preset_name_edit.text
	preset_name = preset_name.strip_edges()
	if preset_name == "":
		preset_name = "默认"
	_preset_name_text = preset_name
	_request_save_preset(preset_name)


## 顶部保存按钮和每套配装卡片上的"保存"都走这里：
## 名字已存在就先问一句，避免手滑把旧配装覆盖掉。
func _request_save_preset(preset_name: String) -> void:
	if GameState.has_loadout_preset_named(preset_name):
		_open_confirm_dialog(
			"覆盖配装",
			"此配装跟「%s」同名 是否覆盖" % preset_name,
			"覆盖后原来的配装内容无法恢复。",
			"覆盖保存",
			_do_save_preset.bind(preset_name))
		return
	_do_save_preset(preset_name)


func _do_save_preset(preset_name: String) -> void:
	var ok := GameState.save_loadout_preset(_loadout_ids, preset_name)
	_preset_hint = "已保存「%s」" % preset_name if ok else "保存失败"
	_preset_name_text = preset_name
	_rebuild_content()


func _on_load_preset(preset_name: String) -> void:
	var kit := GameState.load_loadout_preset(preset_name)
	if kit.is_empty():
		_preset_hint = "没有可用的配装预设"
		_rebuild_content()
		return
	for slot_key: String in SLOT_KEYS:
		if not kit.has(slot_key):
			continue
		var weapon_id := String(kit.get(slot_key, ""))
		# 预设里的枪可能已经被删掉/改名，认不出来就留空位，别让部署直接报错。
		if weapon_id != "" and WeaponDefs.by_id(weapon_id) == null:
			weapon_id = ""
		_loadout_ids[slot_key] = weapon_id
	# 护甲/胸挂/头盔已经由 GameState 写回，标记玩家改过，避免默认配装把它们盖掉。
	_carrier_touched = true
	_helmet_touched = true
	# 清掉弹匣数量缓存，让界面按预设里的 ammo_per_slot 重新取值。
	for slot_key: String in SLOT_KEYS:
		_magazines[slot_key] = 0
	_clamp_magazines_to_rig()
	_clamp_throwables()
	_sync_deployed_weapons()
	_preset_hint = "已读取「%s」" % preset_name
	_rebuild_content()


func _on_delete_preset(preset_name: String) -> void:
	var ok := GameState.delete_loadout_preset(preset_name)
	_preset_hint = "已删除「%s」" % preset_name if ok else "删除失败"
	_rebuild_content()


## 头盔覆盖部位的展示文本（用 Loadout.HELMET_LABELS，如 top → 顶部）。
func _helmet_parts_text(raw_parts: Variant) -> String:
	if typeof(raw_parts) != TYPE_ARRAY:
		return "无"
	var parts: Array = raw_parts
	if parts.is_empty():
		return "无"
	var labels: PackedStringArray = PackedStringArray()
	for raw_part in parts:
		var part := String(raw_part)
		labels.append(String(Loadout.HELMET_LABELS.get(part, part)))
	return "、".join(labels)


func _section_label(text: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var bar := ColorRect.new()
	bar.color = Color(0.85, 0.72, 0.42)
	bar.custom_minimum_size = Vector2(3, 18)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(bar)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", Color(0.84, 0.86, 0.82))
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	return row


## 金额统一千分位，避免 ¥18000 和 ¥900 在列表里对不齐。
func _money(value: int) -> String:
	var digits := str(absi(value))
	var out := ""
	var count := 0
	for i in range(digits.length() - 1, -1, -1):
		out = digits[i] + out
		count += 1
		if count % 3 == 0 and i > 0:
			out = "," + out
	return ("-" if value < 0 else "") + out


func _small_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", Color(0.68, 0.7, 0.66))
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


## 按当前选中的地图给一句配枪建议（纯文案，不丢任何物件）。
## 近距紧凑街区→霰弹/冲锋，三层公寓楼→步枪压内门，大废墟→精确步枪/狙击。
## 废弃工厂三档尺寸的人读文案；只用于提示，实际建图由 ind04_gen.gd 按 map_size 现算。
func _ind04_size_label() -> String:
	match GameState.map_size:
		"small":
			return "80×70 m"
		"large":
			return "120×100 m"
		_:
			return "100×85 m"


func _weapon_hint() -> String:
	match GameState.map_id:
		"longstreet":
			return "远郊长街：230 米对穿——AW50/SVD/M110/MK14 + 4x/6x 镜；" 				+ "中段过街换位时带冲锋枪或手枪，沙丘脊上趴着打最稳"
		"district":
			return "临城街区：巷道与院内近——霰弹枪(Benelli M4)、冲锋枪(MP7)；三层公寓楼内——步枪(M4A1/G36C)贴门清角"
		"ind04":
			return "废弃工厂：厂房中近距——M4A1/AKM；装卸场中距——SCAR-L；办公楼 CQB——MP5A3 + 霰弹"
		"custom":
			return "自定义图：距离不定，步枪 + 手枪最稳"
		_:
			return "废墟街区：主街长视线 + 三层公寓——精确步枪(M110/SVD)守楼，步枪(M4A1)扫街"


## 只记录选择：部署前不重建武器，避免在配置台里听到换枪音效、看到枪模闪一下。
func _on_weapon(loadout_key: String, weapon_id: String) -> void:
	_loadout_ids[loadout_key] = weapon_id
	# 换枪后清掉展开的配件槽，避免把上一把枪的槽位状态带过去。
	_selected_attach_slot[loadout_key] = ""
	_sync_deployed_weapons()
	_rebuild_content()


## 把当前三格选择写给 GameState，部署费按它算枪价；界面上的花费数字才跟着变。
func _sync_deployed_weapons() -> void:
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_slot_keys.clear()
	for slot_key: String in SLOT_KEYS:
		var weapon_id := String(_loadout_ids.get(slot_key, ""))
		if weapon_id == "":
			continue
		# 锁着 / 没买断的枪不算进本次配装，否则部署费会为一把带不上场的枪收钱。
		if not GameState.weapon_available(weapon_id):
			continue
		GameState.deployed_weapon_ids.append(weapon_id)
		# 弹药费按槽位算，槽位顺序必须和最终部署一致（跳过"无"）。
		GameState.deployed_slot_keys.append(slot_key)


func _toggle_section(loadout_key: String) -> void:
	_expanded[loadout_key] = not bool(_expanded.get(loadout_key, DEFAULT_SECTION_EXPANDED))
	_rebuild_content()


func _on_slot_ammo_type(slot_key: String, ammo_type: String) -> void:
	# 先记住弹匣数：set_slot_ammo_type() 会走 slot_ammo_config()，
	# 虽然 1..8 现在都是合法值，但保持部署台自己的缓存优先。
	var count: int = _slot_magazines(slot_key)
	GameState.set_slot_ammo_type(slot_key, ammo_type)
	_raw_slot_cfg(slot_key)["magazines"] = count
	_rebuild_content()


## 部署台的弹匣数量以 _magazines 为准，写回 GameState 时走同一份配置。
## 上限同时受 1..8 挡位与胸挂容量约束。
func _on_slot_magazines(slot_key: String, count: int) -> void:
	if count > _mag_limit(slot_key):
		return
	var clamped: int = clampi(count, 1, _mag_limit(slot_key))
	var cfg: Dictionary = _raw_slot_cfg(slot_key)
	cfg["magazines"] = clamped
	_magazines[slot_key] = clamped
	_rebuild_content()


func _on_select_attach_slot(loadout_key: String, slot: String) -> void:
	var current := String(_selected_attach_slot.get(loadout_key, ""))
	_selected_attach_slot[loadout_key] = "" if current == slot else slot
	_attach_hint = ""
	_rebuild_content()


func _on_equip_attachment(
		weapon_id: String, _loadout_key: String, slot: String, aid: String) -> void:
	_attach_hint = ""
	if GameState.equip_attachment(weapon_id, slot, aid):
		if slot == "optic":
			GameState.uncarry_optic(aid)
		_rebuild_content()
	else:
		_attach_hint = "%s 不能装到这把枪上" % String(
			Items.attachment(aid).get("name", aid))
		_rebuild_content()


## 防弹衣 / 插板 / 头盔 / 胸挂都是部署配置的一部分，费用由部署时
## charge_deployment() 统一收取；这里只记录选择，不调用 buy_item()。
func _on_carrier(id: String) -> void:
	if not GameState.gear_available(id):
		return
	_carrier_touched = true
	GameState.set_carrier(id)
	_rebuild_content()


func _on_plate_material(id: String) -> void:
	var lo := GameState.player_loadout
	if not GameState.gear_available(GameState.plate_gear_id(id, lo.plate_level)):
		return
	GameState.set_plate_material(id)
	_rebuild_content()


func _on_plate_level(level: int) -> void:
	var lo := GameState.player_loadout
	if not GameState.gear_available(GameState.plate_gear_id(lo.plate_material, level)):
		return
	GameState.set_plate_level(level)
	_rebuild_content()


## 选一块插板型号：材质与等级一起定，买断按这一块算。
func _on_plate_combo(material_id: String, level: int) -> void:
	if not GameState.gear_available(GameState.plate_gear_id(material_id, level)):
		return
	GameState.set_plate_material(material_id)
	GameState.set_plate_level(level)
	Sfx.play("switch", -12.0, 0.95)
	_rebuild_content()


func _on_plate_part(part: String) -> void:
	GameState.toggle_plate_part(part)
	_rebuild_content()


## 分部位增减：delta > 0 加一块，< 0 减一块。上限与载体部位都由 Loadout 校验。
func _on_plate_part_delta(part: String, delta: int) -> void:
	var changed := false
	if delta > 0:
		changed = GameState.add_plate(part)
	elif delta < 0:
		changed = GameState.remove_plate(part)
	if changed:
		Sfx.play("switch", -16.0, 1.05)
	_rebuild_content()


## 每个可挂板部位各装一块：保留已经堆高的部位，只补空缺。
func _on_plate_fill_default() -> void:
	for part: String in GameState.plate_slots():
		if GameState.plate_part_count(part) <= 0:
			GameState.add_plate(part)
	_rebuild_content()


## 全部卸下：只保留防弹衣本体，负重回到最轻。
func _on_plate_clear_all() -> void:
	for part: String in GameState.plate_slots():
		GameState.clear_plate_part(part)
	_rebuild_content()


func _on_helmet(id: String) -> void:
	if not GameState.gear_available(id):
		return
	_helmet_touched = true
	GameState.set_helmet(id)
	_rebuild_content()


func _on_mask(id: String) -> void:
	if not GameState.gear_available(id):
		return
	_helmet_touched = true
	GameState.set_mask(id)
	_rebuild_content()


func _on_headset(id: String) -> void:
	if not GameState.gear_available(id):
		return
	_helmet_touched = true
	GameState.set_headset(id)
	_rebuild_content()


func _on_rig(id: String) -> void:
	GameState.set_rig(id)
	# 换小胸挂后，原来的弹匣数和投掷物可能装不下，自动裁剪到新上限。
	_clamp_magazines_to_rig()
	_clamp_throwables()
	_rebuild_content()


## 可选挡位上限：普通枪受胸挂约束；霰弹枪是管式装填，不占可拆弹匣位，
## 但散弹同样挂在弹挂上，所以挡位上限 = 胸挂弹匣位 + 2（至少 3 挡）。
func _mag_limit(slot_key: String) -> int:
	var def := WeaponDefs.by_id(String(_loadout_ids.get(slot_key, "")))
	if def != null and def.shell_reload:
		return clampi(GameState.max_magazines() + 2, 3, MAG_COUNT_CHOICES.size())
	return clampi(GameState.max_magazines(), 1, MAG_COUNT_CHOICES.size())


func _slot_magazines(slot_key: String) -> int:
	# 最大值固定 8 挡；普通枪受胸挂约束，霰弹枪固定 8 挡。
	var limit: int = _mag_limit(slot_key)
	var cfg: Dictionary = _raw_slot_cfg(slot_key)
	var count: int = int(_magazines.get(slot_key, 0))
	if count < 1:
		count = int(cfg.get("magazines", 5))
	count = clampi(count, 1, limit)
	_magazines[slot_key] = count
	cfg["magazines"] = count
	return count


func _clamp_magazines_to_rig() -> void:
	for slot_key: String in SLOT_KEYS:
		_slot_magazines(slot_key)
		_slot_loose(slot_key)


## 散装弹药上限：取决于胸挂弹匣位，步枪每匣位 40 发。
## 霰弹枪的备弹已经由上面的"备弹"挡位决定，不能再额外带散装弹，
## 否则同一把枪会凭空多出 60 多发（返回 0 会直接隐藏散装弹药行）。
func _loose_cap(slot_key: String) -> int:
	var def := WeaponDefs.by_id(String(_loadout_ids.get(slot_key, "")))
	if def == null or def.shell_reload:
		return 0
	return clampi(GameState.max_magazines(), 1, MAG_COUNT_CHOICES.size()) * 40


func _slot_loose(slot_key: String) -> int:
	var cfg := _raw_slot_cfg(slot_key)
	var value := clampi(int(cfg.get("loose", 0)), 0, _loose_cap(slot_key))
	cfg["loose"] = value
	return value


func _on_slot_loose(slot_key: String, amount: int) -> void:
	_raw_slot_cfg(slot_key)["loose"] = clampi(amount, 0, _loose_cap(slot_key))
	_update_credits()
	_rebuild_content()


## 部署台专用：直接读某一格的弹药配置。返回值就是 ammo_per_slot 里的那份。
## 弹匣数量只做类型兜底，合法范围由 GameState.slot_ammo_config() 与胸挂共同约束。
func _raw_slot_cfg(slot_key: String) -> Dictionary:
	var cfg: Dictionary = {}
	var raw: Variant = GameState.ammo_per_slot.get(slot_key, null)
	if typeof(raw) == TYPE_DICTIONARY:
		cfg = raw
	else:
		GameState.ammo_per_slot[slot_key] = cfg
	if typeof(cfg.get("type", "")) != TYPE_STRING:
		cfg["type"] = ""
	var magazines: Variant = cfg.get("magazines", 5)
	if typeof(magazines) != TYPE_INT and typeof(magazines) != TYPE_FLOAT:
		cfg["magazines"] = 5
	return cfg


func _refresh() -> void:
	GameState.sync_armor_from_legacy()
	_clamp_magazines_to_rig()
	_clamp_throwables()
	_update_credits()


## 携带弹药重量：按每个槽位的武器口径、弹匣挡位与单发重量累加。
## 装弹挡位和弹种一改就重算，负重显示与移速惩罚跟着变。
func _recompute_ammo_weight() -> void:
	var total := 0.0
	for slot_key: String in SLOT_KEYS:
		var wid := String(_loadout_ids.get(slot_key, ""))
		var def := WeaponDefs.by_id(wid)
		if def == null:
			continue
		var magazines := _slot_magazines(slot_key)
		var ammo_id := GameState.resolve_slot_ammo(slot_key, def.caliber_id)
		var rounds := magazines * def.mag_size + _slot_loose(slot_key)
		total += float(rounds) * Items.ammo_weight(ammo_id)
		# 空弹匣壳本身也占负重：带 6 个 30 发匣 = 0.72 kg，不再"多带零成本"。
		total += float(magazines) * Items.MAG_SHELL_WEIGHT
	GameState.carried_ammo_weight = total


func _update_credits() -> void:
	if _credits_label == null:
		return
	_recompute_ammo_weight()
	# PVP/死亡竞赛无限资金：不再因为余额卡住部署。
	if GameState.infinite_funds:
		_credits_label.text = "资金无限"
		if _deploy_button != null:
			_deploy_button.disabled = false
			_deploy_button.text = "部署"
		if _deploy_hint != null:
			_deploy_hint.visible = false
		return
	var cost := GameState.deployment_cost()
	if GameState.economy_enabled:
		_credits_label.text = "资金 ¥%s　｜　本次整备费 ¥%s" % [
			_money(GameState.credits), _money(cost)]
	else:
		_credits_label.text = "资金 ¥%s（经济未启用）" % _money(GameState.credits)

	var affordable := GameState.can_afford(cost)
	if _deploy_button != null:
		_deploy_button.disabled = not affordable
		_deploy_button.text = "部署　¥%s" % _money(cost) if GameState.economy_enabled else "部署"
	if _deploy_hint != null:
		_deploy_hint.visible = not affordable
		if not affordable:
			_deploy_hint.text = "资金不足：需要 ¥%s，当前 ¥%s" % [
				_money(cost), _money(GameState.credits)]


func _on_faction(id: String) -> void:
	if Net.online() and not multiplayer.is_server():
		return
	GameState.faction_id = id
	# 改选了别的势力就把 Boss 战关掉，不然部署时又会被强制改回精英小队，
	# 看起来像“点了没反应”。
	if id != "boss_squad":
		GameState.boss_wars = false
	if Net.online():
		# 主机选完就写回世界参数，部署确认时会连同 faction 一起广播给客户端。
		Net.world_faction = id
	_rebuild_content()


## 当前武器的弹种必须跟着武器位切换。weapon_controller.gd 是禁改文件，
## 它只读 player_loadout.ammo_type，所以由部署台每帧把当前槽位的弹种 id 同步过去。
## 旧存档里的 fmj/ap/hp 会在这里按口径解析成真实弹种，不会带进战斗。
func _process(_delta: float) -> void:
	_sync_current_ammo()


func _sync_current_ammo() -> void:
	if player == null or player.weapon == null:
		return
	var index: int = player.weapon.index
	if index < 0 or index >= _deployed_slots.size():
		return
	var slot_key: String = _deployed_slots[index]
	var caliber_id: String = ""
	var def: WeaponDef = WeaponDefs.by_id(String(_loadout_ids.get(slot_key, "")))
	if def != null:
		caliber_id = def.caliber_id
	var ammo_id: String = GameState.resolve_slot_ammo(slot_key, caliber_id)
	# resolve_slot_ammo() 会走 slot_ammo_config()；1..8 都是合法值，
	# 这里再写一次部署台缓存，保证存档写出的备弹配置和界面一致。
	var cfg: Dictionary = _raw_slot_cfg(slot_key)
	cfg["magazines"] = _slot_magazines(slot_key)
	if ammo_id != "" and GameState.player_loadout.ammo_type != ammo_id:
		GameState.player_loadout.ammo_type = ammo_id


func _build_campaign_brief(root: Control) -> void:
	var ch: Dictionary = GameState.campaign_chapter()
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.82)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(dim)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	panel.offset_left = 160
	panel.offset_top = 48
	panel.offset_right = -160
	panel.offset_bottom = -48
	root.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 28)
	margin.add_theme_constant_override("margin_right", 28)
	margin.add_theme_constant_override("margin_top", 22)
	margin.add_theme_constant_override("margin_bottom", 22)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	margin.add_child(box)

	var title := Label.new()
	title.text = "战役 · 第 %s 章　%s" % [String(ch.get("id", "")), String(ch.get("name", ""))]
	title.add_theme_font_size_override("font_size", 30)
	box.add_child(title)

	var subtitle := Label.new()
	subtitle.text = String(ch.get("subtitle", ""))
	subtitle.add_theme_font_size_override("font_size", 16)
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(subtitle)

	var line := HSeparator.new()
	box.add_child(line)

	_campaign_row(box, "地图", _campaign_map_text(ch))
	_campaign_row(box, "时段", "夜" if bool(ch.get("night", false)) else "黄昏")
	var enemy_count := int(ch.get("enemy_count", 0))
	var enemy_text := "%s · %d 人" % [Factions.label(String(ch.get("faction", ""))), enemy_count]
	if enemy_count < 0:
		var base := Factions.composition(String(ch.get("faction", ""))).size()
		var extra := int(ch.get("extra_count", 0))
		enemy_text = "%s · %d 人 + %s · %d 人（共 %d 人）" % [
			Factions.label(String(ch.get("faction", ""))), base,
			Factions.label(String(ch.get("extra_faction", ""))), extra, base + extra]
	_campaign_row(box, "敌军", enemy_text)
	var labels: Array[String] = []
	for raw in ch.get("objectives", []):
		labels.append(MissionDefsScript.label(String(raw)))
	_campaign_row(box, "目标", " → ".join(labels) + (" → 撤离" if bool(ch.get("extraction", true)) else ""))
	_campaign_row(box, "配装", GameState.campaign.loadout_text())
	_campaign_row(box, "医疗", _campaign_medical_text(ch))
	_campaign_row(box, "投掷物", _campaign_throwable_text(ch))

	var tip_title := Label.new()
	tip_title.text = "本章教学"
	tip_title.add_theme_font_size_override("font_size", 17)
	box.add_child(tip_title)
	for raw in ch.get("tips", []):
		var tip: Dictionary = raw
		var lbl := Label.new()
		lbl.text = "· " + String(tip.get("text", ""))
		lbl.add_theme_font_size_override("font_size", 14)
		lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(lbl)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(spacer)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 12)
	var back := Button.new()
	back.name = "ExitDeployButton"
	back.text = "返回大厅"
	back.custom_minimum_size = Vector2(140, 42)
	back.add_theme_font_size_override("font_size", 16)
	back.pressed.connect(_exit_to_lobby)
	buttons.add_child(back)
	var grow := Control.new()
	grow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(grow)
	var start := Button.new()
	start.name = "CampaignStartButton"
	start.text = "开始行动"
	start.custom_minimum_size = Vector2(220, 42)
	start.add_theme_font_size_override("font_size", 17)
	start.pressed.connect(_deploy)
	buttons.add_child(start)
	box.add_child(buttons)


func _campaign_row(parent: VBoxContainer, label_text: String, value_text: String) -> void:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	var key := Label.new()
	key.text = label_text
	key.custom_minimum_size = Vector2(72, 0)
	key.add_theme_font_size_override("font_size", 15)
	row.add_child(key)
	var value := Label.new()
	value.text = value_text
	value.add_theme_font_size_override("font_size", 15)
	value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(value)
	parent.add_child(row)


func _campaign_medical_text(ch: Dictionary) -> String:
	var lo: Dictionary = ch.get("loadout", {})
	var med: Dictionary = lo.get("medical", {})
	var parts: Array[String] = []
	for raw in med:
		var count := int(med[raw])
		if count <= 0:
			continue
		var def := Items.consumable(String(raw))
		parts.append("%s ×%d" % [String(def.get("name", raw)), count])
	return " · ".join(parts) if not parts.is_empty() else "无"


func _campaign_throwable_text(ch: Dictionary) -> String:
	var lo: Dictionary = ch.get("loadout", {})
	var items: Dictionary = lo.get("throwables", {})
	var names := {"grenade": "M67 破片手雷", "smoke": "M18 烟雾弹", "flash": "M84 闪光弹", "impact": "M68 碰炸手雷"}
	var parts: Array[String] = []
	for raw in items:
		var count := int(items[raw])
		if count <= 0:
			continue
		parts.append("%s ×%d" % [String(names.get(raw, raw)), count])
	return " · ".join(parts) if not parts.is_empty() else "无"


func _campaign_map_text(ch: Dictionary) -> String:
	var map_id := String(ch.get("map_id", "ruined"))
	if map_id == "longstreet":
		return "远郊长街（128×256 米）"
	var size_text: String = String({"small": "小", "medium": "中", "large": "大"}.get(String(ch.get("map_size", "medium")), "中"))
	if map_id == "district":
		return "临城街区 · %s" % size_text
	return "废墟街区 · %s" % size_text


## 战役部署：固定配装直接上场，不检查资金、解锁、买断与整备费。
func _deploy_campaign() -> bool:
	GameState.apply_campaign_loadout()
	var ids: Array[String] = []
	var slots: Array[String] = []
	# 固定配装按槽位顺序收集，ids 与 slots 必须一一对应，_apply_reserve_magazines
	# 用它们配对写备弹；不能按武器 id 反查，否则同一把枪占两个槽会错位。
	for slot_key: String in SLOT_KEYS:
		var wid := String(_loadout_ids.get(slot_key, ""))
		if wid == "" or WeaponDefs.by_id(wid) == null:
			continue
		ids.append(wid)
		slots.append(slot_key)
	for raw_id in GameState.THROWABLE_IDS:
		GameState.set_item_count(String(raw_id), int(GameState.deployed_throwables.get(raw_id, 0)))
	for raw_id in GameState.MEDICAL_IDS:
		GameState.set_item_count(String(raw_id), int(GameState.deployed_medical.get(raw_id, 0)))
	if player != null and not ids.is_empty():
		player.equip_weapons(ids)
		_apply_reserve_magazines(ids, slots)
	if player != null and player.weapon != null:
		if not player.weapon.weapon_changed.is_connected(_on_weapon_changed):
			player.weapon.weapon_changed.connect(_on_weapon_changed)
	_sync_current_ammo()
	_deployed_slots = slots
	GameState.deploying = false
	visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	deployed.emit()
	return true


func _deploy() -> bool:
	if GameState.campaign_active():
		return _deploy_campaign()
	if _is_deathmatch():
		# 死亡竞赛强制：手枪 + 两个弹匣，无甲无盔无投掷物。
		GameState.reset_deathmatch_loadout()
		_loadout_ids = {"large1": "", "large2": "", "sidearm": "pistol"}
		_magazines = {"large1": 0, "large2": 0, "sidearm": 1}
	# 先把界面选择同步给 GameState，部署费才和最终配装一致。
	_sync_deployed_weapons()
	GameState.sync_armor_from_legacy()
	# 旧存档 / 绕开门禁的配装在这里降到已解锁且已买断的件，再算账。
	GameState.sanitize_gear()
	var cost := GameState.deployment_cost()
	# 买不起就不应用任何装备；否则部署完再扣费失败，玩家会白拿一套。
	# 死亡竞赛免部署费，跳过余额检查。
	if not GameState.infinite_funds and not GameState.can_afford(cost):
		_update_credits()
		return false
	_update_credits()
	# 部署费由 main._on_deployed() 统一收取，这里不重复扣。
	# 过滤"无"之后，顺序仍然是 主武器 1 / 主武器 2 / 手枪（跳过空位）。
	var ids: Array[String] = []
	var slots: Array[String] = []
	for slot_key: String in SLOT_KEYS:
		var weapon_id := String(_loadout_ids.get(slot_key, ""))
		if weapon_id == "":
			continue
		# 没解锁 / 没买断的枪不带上场：界面已经禁用，这里再兜一层，
		# 免得旧存档或调试代码绕过门禁白拿一把枪。
		if not GameState.weapon_available(weapon_id):
			continue
		# 出厂付费瞄具没买断就降级成机瞄，否则"买枪不买镜"能白拿一只 4 倍镜。
		GameState.ensure_weapon_optic(weapon_id)
		ids.append(weapon_id)
		slots.append(slot_key)

	# 备用瞄具：剔除重复/超限的条目，并把已经装到枪上的那件从背包位里拿出来。
	GameState.sanitize_carried_optics()
	for wid: String in ids:
		GameState.uncarry_optic(GameState.effective_optic(wid))

	# 弹匣类型只由配件系统的 mag 槽决定；这里只落定弹种与弹匣数量。
	for i in slots.size():
		var def: WeaponDef = WeaponDefs.by_id(ids[i])
		if def != null:
			# 部署前把旧存档的抽象弹药类型落成真实弹种，配置里只留可用 id。
			GameState.resolve_slot_ammo(slots[i], def.caliber_id)
		_raw_slot_cfg(slots[i])["magazines"] = _slot_magazines(slots[i])
		_raw_slot_cfg(slots[i])["loose"] = _slot_loose(slots[i])

	# 投掷物按本次购买数量覆盖库存：是"这一趟带几枚"，不是往仓库里累加，
	# 否则反复部署就能无限刷雷。
	for raw_id in GameState.THROWABLE_IDS:
		var tid := String(raw_id)
		var want := int(GameState.deployed_throwables.get(tid, 0))
		# 没买断的投掷物一律不发，避免旧存档带着锁定的雷进图。
		GameState.set_item_count(tid, want if GameState.throwable_available(tid) else 0)

	# 医疗物资同理：这一趟带几件，不累加，避免反复部署刷药。
	for raw_id in GameState.MEDICAL_IDS:
		var mid := String(raw_id)
		var want_med := int(GameState.deployed_medical.get(mid, 0))
		GameState.set_item_count(mid, want_med if GameState.medical_available(mid) else 0)

	_deployed_slots = slots
	# 逐项复制到 autoload 的类型化数组，避免 duplicate() 返回无类型 Array。
	GameState.deployed_slot_keys.clear()
	for slot_key: String in slots:
		GameState.deployed_slot_keys.append(slot_key)

	# 三格全选"无"时保留玩家当前默认武器：
	# equip_weapons([]) 会让 WeaponController 回退成全部 16 把，绝不能传空数组。
	if player != null and not ids.is_empty():
		player.equip_weapons(ids)
		# 装备完成后按最终槽位配置重发满匣，备弹数与界面一致。
		_apply_reserve_magazines(ids, slots)
	# 切枪时立即同步，别等下一帧 _process：第一发子弹的伤害/音效必须用新槽位的弹药。
	if player != null and player.weapon != null:
		if not player.weapon.weapon_changed.is_connected(_on_weapon_changed):
			player.weapon.weapon_changed.connect(_on_weapon_changed)
	_sync_current_ammo()

	# Boss 战：进图前把派系钉死。main 靠 faction_changed 重建小队与敌人下标。
	if GameState.boss_wars and not Net.online() and not GameState.training_range:
		GameState.faction_id = "boss_squad"

	GameState.deploying = false
	visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	deployed.emit()
	return true


## 装备完成后按最终槽位配置重建弹匣。WeaponController 在 equip 时可能还拿到
## 旧的 slot_ammo_config，所以部署确认后再重发一套满匣，保证界面上选几个就带几个。
func _apply_reserve_magazines(ids: Array[String], slots: Array[String]) -> void:
	if player == null or player.weapon == null:
		return
	# 新部署按配装重发满匣，上一趟退弹留下的散装弹随之作废；
	# 否则"退弹 → 重新部署"能在满匣之外白拿一套子弹。
	GameState.clear_loose_ammo()
	player.weapon.rebuild_magazines()
	# 再按本次选择发额外散装弹药：弹种跟随该槽位弹匣，数量受胸挂限制。
	for i in slots.size():
		var def := WeaponDefs.by_id(ids[i])
		if def == null:
			continue
		var loose := _slot_loose(slots[i])
		if loose <= 0:
			continue
		var ammo_id := GameState.resolve_slot_ammo(slots[i], def.caliber_id)
		GameState.add_item(ammo_id, loose)


func _on_weapon_changed(_def: WeaponDef) -> void:
	_sync_current_ammo()
