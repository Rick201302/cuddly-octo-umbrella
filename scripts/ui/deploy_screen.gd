class_name DeployScreen
extends CanvasLayer

## 开局装备配置台。暂停游戏，选好武器/弹药/护甲/头盔/胸挂后点击部署进入战斗。
## 装备选项直接由 Items 生成；防弹衣、插板与头盔的费用由部署费统一收取。

signal deployed
## 军火库模式专用：关窗回到基地，不开始对局。
signal armory_closed

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const MatchPresetsScript := preload("res://scripts/game/match_presets.gd")
const ShopLedgerScript := preload("res://scripts/game/shop_ledger.gd")
const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")
const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const RecoilModelScript := preload("res://scripts/weapons/recoil_model.gd")
const LobbyBackdropScript := preload("res://scripts/ui/lobby_backdrop.gd")
const InsuranceScript := preload("res://scripts/game/insurance.gd")
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
## 暗区式携行网格（部署台 / 军火库共用；只做拖拽摆放，落格规则复用 InventoryModel）。
const InventoryGridViewScript := preload("res://scripts/ui/inventory_grid_view.gd")
const SLOT_KEYS := ["large1", "large2", "sidearm"]
const SLOT_TITLES := {"large1": "主武器 1", "large2": "主武器 2", "sidearm": "手枪位"}
## 护甲部位显示名。键与 Items.PLATE_PART_CAPS 一致；界面优先用
## Items.plate_part_label()，这里留一份给旧代码兜底。
const PART_LABELS := {
	"chest": "胸部", "abdomen": "腹部", "back": "背部",
	"left_shoulder": "左肩", "right_shoulder": "右肩",
	"left_side": "左侧躯干", "right_side": "右侧躯干",
}

## 弹匣数量选项。只显示不超过胸挂上限的部分（上限见 Items.RIGS）。
const MAG_COUNT_CHOICES := [1, 2, 3, 4, 5, 6, 7, 8]

## 军火库只负责装配：任何购买入口（页签 / 直接调用购买回调）都落到这句提示，不扣款。
const ARMORY_NO_PURCHASE_HINT := "军火库不提供购买，请到基地终端「军需处」购买"

## 配置台分页：一个页面只放一类东西，避免所有区块竖着堆成一条长列表。
## step 字段是主流程序号：玩家按 1→2→3→4 走一遍就配完了；
## 没有 step 的是辅助页（购买 / 配装），排在主流程右侧，视觉上退一档。
const TABS := [
	{"id": "mission", "name": "任务"},
	{"id": "weapons", "name": "武器"},
	{"id": "gear", "name": "装备"},
	{"id": "supplies", "name": "物资"},
	{"id": "purchase", "name": "购买"},
	{"id": "presets", "name": "配装"},
]
## 旧版「装备」「物资」页签入口：武器页的塔科夫网格已覆盖全部类别，入口隐藏，
## 但页面构建与 _set_tab 保留，兼容旧脚本/测试的程序化切页。
const HIDDEN_TABS := ["gear", "supplies"]
## 每个分页内部的二级菜单。一级分页只放"这一类东西"，
## 二级菜单再按用途细分，避免单页里十几个区块竖着堆成一条长列表。
const SUBTABS := {
	"mission": [
		{"id": "modes", "name": "模式"},
		{"id": "world", "name": "世界"},
	],
	# 武器页没有二级菜单：三个出战位是页面顶部的三张卡，直接点就切。
	"weapons": [],
	"gear": [
		{"id": "optics", "name": "光学"},
		{"id": "protection", "name": "防护"},
		{"id": "carry", "name": "携行"},
	],
	"supplies": [
		{"id": "throwables", "name": "投掷物"},
		{"id": "gear", "name": "道具与部署物"},
		{"id": "supports", "name": "支援标记弹"},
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
		{"id": "extras", "name": "道具与部署物"},
		{"id": "ledger", "name": "记录"},
	],
}

## 宽屏下每行能排几个按钮。武器按钮文字较长，4 列才不会把整备费挤掉。
## 右栏常驻 300px 的配装总览，左栏实际可用宽度约 1150px（1600 窗口）：
## 4 列的按钮最小宽度必须压在 280 以内，否则会出横向滚动条。
const WEAPON_COLUMNS := 4
const HELMET_COLUMNS := 4
const ATTACH_COLUMNS := 4
const DEVICE_COLUMNS := 2
## 左栏四列网格里按钮的统一宽度。
const GRID_BTN_WIDTH := 274
## 左栏三列网格里按钮的统一宽度。
const GRID_BTN_WIDTH_3 := 366

## 右侧"当前配装总览"的固定宽度。够放一把枪的名字 + 口径 + 瞄具 + 弹匣，
## 又不至于把左边内容区挤到需要横向滚动。
const SUMMARY_WIDTH := 300
## 武器按类型分组时的分组顺序与显示名。键是 WeaponDef.model_style。
const STYLE_GROUPS := [
	["rifle", "步枪"], ["smg", "冲锋枪"], ["shotgun", "霰弹枪"],
	["sniper", "精确射手 / 狙击"], ["lmg", "轻机枪"], ["pistol", "手枪"],
]
## 费用分项的显示名，键与 GameState.deployment_cost_breakdown() 一致。
const COST_LABELS := {
	"weapons": "武器整备", "ammo": "弹药", "armor": "防弹衣与插板", "gear": "头盔面罩耳机",
	"throwables": "投掷物", "medical": "医疗物资", "support": "支援标记弹", "optics": "备用瞄具",
	"deployables": "部署物", "equipment": "手持道具",
}
## 属性条的最大值。伤害/射速按当前所有武器里的最高值归一化，
## 这两个值只在首次用到时算一次。
static var _stat_max_cache: Dictionary = {}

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
## 军火库模式：复用同一套配置台界面，但没有任务页、底部按钮是「完成」。
var _armory_mode := false

# 三个出战位的选择，部署时才交给玩家。空串表示"无"，部署时过滤掉。
# 两个主武器位各记一份，允许两边选同一把枪。
var _loadout_ids := {
	"large1": "ar15",
	"large2": "smg",
	"sidearm": "pistol",
}
# 部署后实际携带的槽位顺序（过滤"无"之后），下标与 WeaponController.defs 对齐。
var _deployed_slots: Array[String] = []
# 购买设备 / 配件 / 保存读取配装后的提示文字，重建界面时会一起刷新。
## 购买页的提示行（成功 / 资金不足），重建界面时保留。
var _purchase_hint := ""
## 物资页手持道具 / 部署物选择区的提示行：只写"需要解锁：X"这类名词短句。
var _gear_hint := ""
## 提示属于哪一类（equipment / deployable），显示在对应区块末尾，避免两处重复。
var _gear_hint_kind := ""
## 购买确认弹窗的整层节点，同一时间只允许存在一个。
var _confirm_layer: Control = null
var _preset_hint := ""
# 模组配装文件夹是否展开：默认收起，玩家点一次才铺开。
var _mod_presets_open := false
# 备用瞄具携带区的独立提示，避免和武器配件区的兼容性提示互相串场。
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
## 部署被配装校验拦下时的提示（如背包放不下），下次部署通过后清空。
var _deploy_error := ""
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
# 右侧总览的滚动容器与内容盒。内容盒每次选择变化都整块重建。
var _summary_scroll: ScrollContainer = null
var _summary_box: VBoxContainer = null
# 配装台：仓库筛选与物品检视是纯视图状态，不写 GameState；重建页面后仍保留。
const STASH_FILTERS := [
	["all", "全部"], ["weapon", "武器"], ["gear", "护具"], ["supply", "物资"], ["device", "道具"],
]
const GEAR_SLOT_NAMES := {"carrier": "护甲", "plate": "插板", "helmet": "头盔", "mask": "面罩", "headset": "耳机", "rig": "胸挂"}
const GEAR_ROLE_BY_LABEL := {
	"护甲": "carrier", "插板": "plate", "头盔": "helmet",
	"面罩": "mask", "耳机": "headset", "胸挂": "rig",
}
var _stash_query := ""
var _stash_filter := "all"
var _stash_search_edit: LineEdit = null
var _stash_filter_chip_refs: Dictionary = {}
var _gear_slot_nodes: Dictionary = {}
var _inspect_name: Label = null
var _inspect_kind: Label = null
var _inspect_meta: Label = null
var _inspect_desc: Label = null
var _inspect_selected := ""
var _inspect_hovered := ""
var _inspect_hovered_gear_id := ""


func _ready() -> void:
	if not GameState.hardcore_changed.is_connected(_on_hardcore_changed):
		GameState.hardcore_changed.connect(_on_hardcore_changed)


func _is_deathmatch() -> bool:
	return GameState.is_deathmatch()


## 当前模式下这个一级分页是否显示。
## 非硬核（默认）走老配装台：装备/物资页签重新可见，武器页是手点列表；
## 硬核模式保留塔科夫双盘，并隐藏被双盘覆盖的装备/物资入口。
func _tab_visible(tab_id: String) -> bool:
	if _is_deathmatch() and tab_id != "mission":
		return false
	if _armory_mode and (tab_id == "mission" or tab_id == "purchase"):
		return false
	if GameState.hardcore_mode and HIDDEN_TABS.has(tab_id):
		return false
	return true


func _on_hardcore_changed(enabled: bool) -> void:
	if _content == null:
		return
	if enabled and HIDDEN_TABS.has(_tab):
		_tab = "weapons"
	if _armory_mode and _tab == "purchase":
		_tab = "weapons"
	_rebuild_subtabs()
	_rebuild_content()


func _is_pvp() -> bool:
	return Net.online() and Net.game_mode == "pvp"


## 部署台的初始化：按战役、死亡竞赛、生涯/PVP 三套规则定下配装与敌人数，
## 再同步出战武器、建界面，最后决定直接出战还是停在配置台等玩家操作。
## 会写 GameState 的部署状态与配装，并消费 career_auto_deploy 等一次性标志。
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
		# 生涯局：基地军火库配好的三格直接顶掉默认三件套。
		_seed_loadout_from_base()
		# PVP 是纯玩家对抗：敌人数钉死在 0，上一局残留的 8/16 不能带进来，
		# 否则连上对抗局会发现地图里还有 AI。
		if _is_pvp():
			GameState.enemy_count_override = 0
			# 主机可能已经选了预设、规则先到了本机，这里按规则把配装裁一遍。
			_sanitize_loadout_for_rules()
			if not Net.rules_changed.is_connected(_on_rules_changed):
				Net.rules_changed.connect(_on_rules_changed)
	# 默认三把枪也要算进部署费，否则首次打开时显示的"本次花费"会少算枪钱。
	_sync_deployed_weapons()
	_build()
	# 生涯合同从基地 MAIL 直接接单：不打断流程，按军火库配装立刻出击。
	# 钱不够时 _deploy() 会返回 false，退回配置台让玩家看见原因。
	if GameState.career_pending and GameState.career_auto_deploy:
		GameState.career_auto_deploy = false
		if _deploy():
			return
		open()
		return
	# 大厅「继续游戏」：按存档里的配装直接出击，不停配置台。
	if GameState.continue_auto_deploy:
		GameState.continue_auto_deploy = false
		if _deploy():
			return
		open()
		return
	# headless 测试环境直接部署，避免配置台暂停脚本流程。
	if DisplayServer.get_name() == "headless":
		_deploy()
	else:
		open()


## 基地军火库入口：同一套配置台，改成不部署的独立界面。
## 装备/购买/预设照常可用，改完点「完成」回基地。
func setup_armory(player_ref: Player) -> void:
	_armory_mode = true
	player = player_ref
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 60
	GameState.sanitize_gear()
	_apply_defaults()
	_seed_loadout_from_base()
	_sync_deployed_weapons()
	_tab = "weapons"
	_build()
	open()


## 军火库关窗：回到基地，不开始对局也不扣部署费。
func close_armory() -> void:
	if not _armory_mode:
		return
	GameState.persist_progress()
	_close_armory()


func _close_armory() -> void:
	if not visible:
		return
	visible = false
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	armory_closed.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not _armory_mode:
		return
	if event.is_action_pressed("ui_cancel"):
		_close_armory()
		get_viewport().set_input_as_handled()


## 基地军火库写好的三格配装，部署台照单全收。
## 空数组 = 玩家没进过军火库，保持默认三件套。
func _seed_loadout_from_base() -> void:
	if GameState.deployed_weapon_ids.is_empty():
		return
	var ids: Array[String] = []
	var keys: Array[String] = []
	for i in GameState.deployed_weapon_ids.size():
		var wid := String(GameState.deployed_weapon_ids[i])
		var key := ""
		if i < GameState.deployed_slot_keys.size():
			key = String(GameState.deployed_slot_keys[i])
		if key == "" or not SLOT_KEYS.has(key):
			continue
		if not GameState.weapon_available(wid):
			continue
		ids.append(wid)
		keys.append(key)
	if ids.is_empty():
		return
	for slot_key: String in SLOT_KEYS:
		_loadout_ids[slot_key] = ""
	for i in ids.size():
		_loadout_ids[keys[i]] = ids[i]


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
	return "helmet_steel" if GameState.gear_available("helmet_steel") else "helmet_none"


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
	root.theme = TacticalUIScript.get_theme()
	add_child(root)
	if GameState.campaign_active():
		_build_campaign_brief(root)
		return

	var dim := ColorRect.new()
	dim.color = TacticalUIScript.BG_DIM
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(dim)

	# 可动背景场景：和大厅共用同一套，轮播到哪个算哪个。
	# 军火库是叠在基地房间上的窗口，背景留空让基地继续可见。
	if not _armory_mode:
		var backdrop := LobbyBackdropScript.new()
		backdrop.name = "Backdrop"
		backdrop.set("menu_scrim", false)
		root.add_child(backdrop)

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

	# 左右两栏：左边是当前分页的选项，右边常驻"当前配装总览"。
	# 玩家在任何分页都能看见自己带了三把什么枪、瞄具、弹匣、护甲和花了多少钱，
	# 不用来回切页面对账。
	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 14)
	columns.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.add_child(columns)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# 关键：左栏内容再宽也不能把右侧总览挤出窗口。超宽时由内部滚动条消化，
	# 而不是让 HBox 按最小宽度把两栏一起撑到屏幕外。
	vbox.clip_contents = true
	columns.add_child(vbox)

	# 标题在左、分页在右，占一行高度，把纵向空间全部留给内容。
	var header := HBoxContainer.new()
	header.add_theme_constant_override("separation", 12)
	var title := Label.new()
	title.text = "军火库" if _armory_mode else "部署配置"
	title.add_theme_font_size_override("font_size", 28)
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header.add_child(title)
	# 一键推荐：不知道配什么的人点一下就能开打，不用逐页翻。
	var auto_button := Button.new()
	auto_button.name = "AutoLoadoutButton"
	auto_button.text = "一键配装"
	auto_button.custom_minimum_size = Vector2(96, 32)
	auto_button.add_theme_font_size_override("font_size", 14)
	auto_button.pressed.connect(_apply_recommended_loadout)
	header.add_child(auto_button)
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
		# 军火库只做装配：不部署、不售卖；购买统一走基地终端「军需处」。
		# 普通部署台（非军火库）仍保留「购买」页。装备/物资旧页签已并入武器页网格，入口一律隐藏。
		button.visible = _tab_visible(tab_id)
		tab_row.add_child(button)
		_tab_buttons[tab_id] = button
	header.add_child(tab_row)
	# PVE 部署台的出口：随时回大厅，不扣部署费也不开打。
	if _armory_mode or not Net.online():
		var exit_button := Button.new()
		exit_button.name = "ExitDeployButton"
		exit_button.text = "返回基地" if _armory_mode else "退出"
		exit_button.custom_minimum_size = Vector2(72, 32)
		exit_button.add_theme_font_size_override("font_size", 15)
		if _armory_mode:
			exit_button.pressed.connect(_close_armory)
		else:
			exit_button.pressed.connect(_exit_to_lobby)
		header.add_child(exit_button)
	vbox.add_child(header)

	# 二级菜单条：一级分页切换时整条重建，只显示当前页的子菜单。
	_subtab_row = HBoxContainer.new()
	_subtab_row.add_theme_constant_override("separation", 4)
	vbox.add_child(_subtab_row)
	_rebuild_subtabs()

	# 内容放进 ScrollContainer：单页仍可能超过一屏，但底部部署按钮始终可见。
	# 横向滚动设为自动：窄窗口下内容比左栏宽时出横向滚动条，而不是把右侧总览挤出去。
	_scroll = ScrollContainer.new()
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	vbox.add_child(_scroll)

	_content = VBoxContainer.new()
	_content.add_theme_constant_override("separation", 4)
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.add_child(_content)

	# 武器页不走这条竖向长列表：它自己是一屏三栏（三个出战位 + 武器库 + 详情），
	# 左右两栏各自滚动，切换分页时和 _scroll 互斥显示。
	_weapon_page = HBoxContainer.new()
	_weapon_page.add_theme_constant_override("separation", 0)
	_weapon_page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weapon_page.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_weapon_page.visible = false
	vbox.add_child(_weapon_page)
	# 两栏宽度是按页面宽度算死的（列表定宽 + 详情封顶），窗口变了要重排一次。
	get_viewport().size_changed.connect(_on_viewport_resized)

	# 所有会变化的区块都按当前选择重建，避免为每个按钮维护一套高亮表。
	_rebuild_content()

	_credits_label = Label.new()
	_credits_label.add_theme_font_size_override("font_size", 16)
	_credits_label.add_theme_color_override("font_color", Color(0.75, 0.75, 0.75))
	vbox.add_child(_credits_label)

	_deploy_hint = Label.new()
	_deploy_hint.add_theme_font_size_override("font_size", 14)
	_deploy_hint.add_theme_color_override("font_color", Color(0.85, 0.85, 0.85))
	_deploy_hint.visible = false
	vbox.add_child(_deploy_hint)

	_deploy_button = Button.new()
	_deploy_button.text = "完成" if _armory_mode else "部署"
	_deploy_button.custom_minimum_size = Vector2(0, 44)
	_deploy_button.add_theme_font_size_override("font_size", 17)
	TacticalUIScript.style_primary_button(_deploy_button, 6)
	if _armory_mode:
		_deploy_button.pressed.connect(_close_armory)
	else:
		_deploy_button.pressed.connect(_deploy)
	vbox.add_child(_deploy_button)

	# 右栏：当前配装总览。它自己带滚动条，内容再长也不会把部署按钮挤出去。
	var summary_panel := PanelContainer.new()
	summary_panel.custom_minimum_size = Vector2(SUMMARY_WIDTH, 0)
	summary_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	# 只画左侧一条竖线：面板被拉满整列高、内容到"合计"就结束，
	# 四周闭合的边框会把下面那段留白框成一个空方框，看着像没加载完。
	TacticalUIScript.style_sidebar(summary_panel, 14, 6)
	columns.add_child(summary_panel)
	_summary_scroll = ScrollContainer.new()
	_summary_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_summary_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	summary_panel.add_child(_summary_scroll)
	_summary_box = VBoxContainer.new()
	_summary_box.add_theme_constant_override("separation", 5)
	_summary_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_summary_scroll.add_child(_summary_box)

	_update_credits()
	_rebuild_summary()


## 切换分页。每个分页只重建自己的区块，滚动位置回到顶部。
func _set_tab(tab_id: String) -> void:
	# 军火库不提供购买：无论从按钮还是脚本切到 purchase，都落回武器页。
	if _armory_mode and tab_id == "purchase":
		tab_id = "weapons"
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
			button.visible = _tab_visible(id)
			TacticalUIScript.style_tab_button(button, id == _tab)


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
	# 军火库若被外部把 _tab 强设成 purchase，直接回武器页，不渲染任何购买子页。
	if _armory_mode and _tab == "purchase":
		_tab = "weapons"
		_rebuild_subtabs()
		_rebuild_content()
		return
	# 武器页把"出战位"从二级菜单搬到了顶部卡片上，这里保留同一入口：
	# 老代码（快捷配装、测试脚本）切武器页时仍然按槽位 id 调用。
	if _tab == "weapons":
		_switch_weapon_slot(subtab_id)
		return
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
			TacticalUIScript.style_choice_button(button, String(raw_id) == current)


## 重建当前分页的全部内容。选择变化时整块重建，保证永远和 GameState 同步。
func _rebuild_content() -> void:
	if _content == null:
		return
	# 兜底：军火库任何路径下都不渲染购买页（即使有人直接改 _tab = "purchase"）。
	if _armory_mode and _tab == "purchase":
		_tab = "weapons"
	var prev_scroll: int = _scroll.scroll_vertical if _scroll != null else 0
	var prev_ratio: float = _scroll_ratio(_scroll)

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
				_build_match_preset_section(_content)
				_build_mission_params_section(_content)
				_build_spawn_section(_content)
				_build_faction_section(_content)
			else:
				_build_controls_section(_content)
				_build_mission_op_section(_content)
				_build_boss_wars_section(_content)
		"weapons":
			# 武器页自己管三栏布局，不往 _content 里塞东西。
			_build_weapon_page()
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
		"supplies":
			# 投掷物 / 道具与部署物 / 支援标记弹 / 医疗 各占一个二级菜单。
			match subtab:
				"gear":
					_build_equipment_section(_content)
					_build_deployable_section(_content)
				"supports":
					_build_support_marker_section(_content)
				"medical":
					_build_medical_section(_content)
				_:
					_build_throwable_section(_content)
		"purchase":
			_build_purchase_tab(_content, subtab)
		"presets":
			_build_preset_tab(_content)
		_:
			_build_weapon_page()

	# 武器页和通用竖向滚动区互斥：同一时间只有一个占着内容位。
	var weapon_mode := _tab == "weapons"
	if _weapon_page != null:
		_weapon_page.visible = weapon_mode
	if _scroll != null:
		_scroll.visible = not weapon_mode

	_polish_choice_groups(_content)
	_update_credits()
	_rebuild_summary()
	# 重建后恢复滚动位置，点一个按钮不会把玩家甩回顶部。
	_restore_scroll(_scroll, prev_scroll, prev_ratio)


## 任务时段：白天/夜晚是固定时段；昼夜更替每 10 分钟自动切换一次。
func _build_time_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("任务时段"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var options := [
		["白天", "day", "正常"],
		["夜晚", "night", "极暗"],
		["昼夜更替", "cycle", "每 10 分钟切换"],
	]
	for option: Array in options:
		var mode := String(option[1])
		var button := Button.new()
		button.text = String(option[0])
		button.custom_minimum_size = Vector2(140, 30)
		button.modulate = Color(1, 1, 1) if GameState.time_mode == mode \
			else Color(0.62, 0.62, 0.62)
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
	for option: Array in [[true, "开灯"], [false, "关灯"]]:
		var on := bool(option[0])
		var light_button := Button.new()
		light_button.text = String(option[1])
		light_button.custom_minimum_size = Vector2(90, 30)
		light_button.modulate = Color(1, 1, 1) if GameState.lights_enabled == on \
			else Color(0.62, 0.62, 0.62)
		light_button.disabled = Net.online() and not multiplayer.is_server()
		light_button.pressed.connect(func() -> void:
			GameState.lights_enabled = on
			_rebuild_content())
		light_row.add_child(light_button)
	parent.add_child(light_row)


## PVP 预设模式：限定这一局双方能带什么（手枪对局、霰弹对局……）。
## 只有玩家对抗有这个分区：合作清剿与死亡竞赛不摆按钮，也不受任何限制。
func _build_match_preset_section(parent: VBoxContainer) -> void:
	if not _is_pvp():
		return
	parent.add_child(_section_label("预设模式"))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var current_id := String(GameState.match_rules.get("id", ""))
	for preset: Dictionary in MatchPresetsScript.list_all():
		var pid := String(preset.get("id", ""))
		var button := Button.new()
		button.text = String(preset.get("name", pid))
		button.custom_minimum_size = Vector2(130, 30)
		button.modulate = Color(1, 1, 1) if pid == current_id else Color(0.62, 0.62, 0.62)
		# 规则是主机权威：客户端只能看，不能改。
		button.disabled = Net.online() and not multiplayer.is_server()
		button.tooltip_text = String(preset.get("desc", ""))
		button.pressed.connect(_on_match_preset.bind(pid))
		row.add_child(button)
	# 导入的预设靠"刷新导入"重新扫描目录：放文件进去不用重启游戏。
	var refresh := Button.new()
	refresh.text = "刷新导入"
	refresh.custom_minimum_size = Vector2(100, 30)
	refresh.disabled = Net.online() and not multiplayer.is_server()
	refresh.pressed.connect(func() -> void:
		MatchPresetsScript.ensure_import_dir()
		_rebuild_content())
	row.add_child(refresh)
	parent.add_child(row)

	var preset: Dictionary = MatchPresetsScript.find(current_id) if current_id != "" else {}
	if preset.is_empty():
		return
	parent.add_child(_small_label(String(preset.get("desc", ""))))
	var limits: Array[String] = []
	var weapons: Array = preset.get("weapons", [])
	if not weapons.is_empty():
		limits.append("武器 %d 种" % weapons.size())
	var slots: Array = preset.get("slots", [])
	if not slots.is_empty():
		var names: Array[String] = []
		for raw_key in slots:
			var key := String(raw_key)
			names.append(String(SLOT_TITLES.get(key, key)))
		limits.append("只有 %s" % "、".join(names))
	if not bool(preset.get("allow_gear", true)):
		limits.append("不带护甲与装具")
	if not bool(preset.get("allow_throwables", true)):
		limits.append("不带投掷物")
	if not bool(preset.get("allow_medical", true)):
		limits.append("不带医疗")
	if not limits.is_empty():
		parent.add_child(_small_label(" ｜ ".join(limits)))


func _on_match_preset(preset_id: String) -> void:
	if Net.online() and not multiplayer.is_server():
		return
	var preset: Dictionary = MatchPresetsScript.find(preset_id)
	var rules: Dictionary = preset.duplicate(true)
	# builtin 只是列表用的标记，不进规则包（规则要原样过 RPC）。
	rules.erase("builtin")
	GameState.set_match_rules(rules)
	_sanitize_loadout_for_rules()
	_sync_deployed_weapons()
	if Net.online():
		Net.broadcast_world_rules(rules)
	_rebuild_content()


## 规则收紧后把已选的三格枪裁掉：槽位不许填、枪不在白名单，都退回"无"。
## 主机换预设：客户端不重建整个配置台，只把不合法的那几格清掉再刷新。
func _on_rules_changed() -> void:
	_sanitize_loadout_for_rules()
	_sync_deployed_weapons()
	_rebuild_content()


func _sanitize_loadout_for_rules() -> void:
	for slot_key: String in SLOT_KEYS:
		var wid := String(_loadout_ids.get(slot_key, ""))
		if wid == "":
			continue
		if GameState.match_slot_allowed(slot_key) and GameState.match_weapon_allowed(wid):
			continue
		_loadout_ids[slot_key] = ""
		_selected_attach_slot[slot_key] = ""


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
	for option: Array in [["ruined", "旧城废墟"], ["ind04", "废弃厂区"],
			["district", "临城街巷"], ["longstreet", "远郊公路"], ["custom", "自定义地图"]]:
		var id := String(option[0])
		var b := Button.new()
		b.text = String(option[1])
		b.custom_minimum_size = Vector2(100, 26)
		b.modulate = Color(1, 1, 1) if GameState.map_id == id else Color(0.6, 0.6, 0.6)
		# 临城街区是随包分发的预设（两端都有同一份 JSON、纯数据建图），
		# PVP 与死亡竞赛联机都放行；自定义瓦片图只存在本机，联机仍只能选废墟街区。
		var preset_ok := not Net.online() or _is_pvp() or _is_deathmatch()
		b.disabled = client_locked or (id != "ruined" and not preset_ok) 			or (id == "custom" and not has_custom)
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
		# 自定义图的尺寸由地图文件（cols/rows）决定，这三档只对随包预设生效。
		# 远郊长街现在三档都出（只改长度），所以不再置灰。
		b.disabled = client_locked or GameState.map_id == "custom"
		b.pressed.connect(func() -> void:
			GameState.map_size = id
			_rebuild_content())
		map_row.add_child(b)
	parent.add_child(map_row)

	# 敌人数量是死亡竞赛/单机清剿的参数：PVP 是纯玩家对抗，不摆这一行，
	# 也不允许把上一局留下的敌人数带进对抗局。
	if not _is_pvp():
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
		[false, "清剿模式"],
		[true, "任务行动"],
	]
	for option: Array in options:
		var enabled := bool(option[0])
		var button := Button.new()
		button.text = String(option[1])
		button.custom_minimum_size = Vector2(160, 30)
		button.modulate = Color(1, 1, 1) if GameState.mission_op == enabled else Color(0.62, 0.62, 0.62)
		button.disabled = locked
		button.pressed.connect(_on_mission_op.bind(enabled))
		row.add_child(button)
	parent.add_child(row)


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
		[false, "常规"],
		[true, "Boss 战"],
	]
	for option: Array in options:
		var enabled := bool(option[0])
		var button := Button.new()
		button.text = String(option[1])
		button.custom_minimum_size = Vector2(160, 30)
		button.modulate = Color(1, 1, 1) if GameState.boss_wars == enabled else Color(0.62, 0.62, 0.62)
		button.disabled = locked
		button.pressed.connect(_on_boss_wars.bind(enabled))
		row.add_child(button)
	parent.add_child(row)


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
		# 终局专属势力（暗影全阵容）永远不进部署台名单。
		if bool(f.get("hidden_in_deploy", false)):
			continue
		var button := Button.new()
		# 只显示势力名：战术点/编制是内部平衡数据，摆在部署台上既难读又像任务说明。
		button.text = String(f.get("label", fid))
		button.custom_minimum_size = Vector2(280, 30)
		button.modulate = Color(1, 1, 1) if fid == GameState.faction_id else Color(0.62, 0.62, 0.62)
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
		button.custom_minimum_size = Vector2(GRID_BTN_WIDTH_3, 28)
		button.text = String(labels[i])
		button.modulate = Color(1, 1, 1) if i == GameState.pvp_spawn_index \
			else Color(0.62, 0.62, 0.62)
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
		["医疗菜单", _key_text("medical_menu")],
		["投掷 / 切换 / 取消", "%s / %s / %s" % [
			_key_text("throw_grenade"), _key_text("cycle_throwable"),
			_key_text("cancel_throw")]],
		["探头", "%s / %s" % [_key_text("lean_left"), _key_text("lean_right")]],
		["手电 / 激光", _key_text("toggle_light")],
		["夜视 / 热成像", "N"],
		["切换手持道具", _key_text("equip_gear")],
		["选择 / 放置部署物", _key_text("deploy_place")],
		["举盾 / 收盾", "T"],
	]
	for row in rows:
		var key_label := _small_label(String(row[0]))
		key_label.custom_minimum_size = Vector2(150, 0)
		grid.add_child(key_label)
		grid.add_child(_small_label(String(row[1])))
	parent.add_child(grid)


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


## ================================================================ 武器配装页
##
## 布局：顶部三个出战位横排（一眼看见这趟带的是哪三把），下面"武器库 | 武器详情"双栏。
## 左栏只回答"挑哪一把"，右栏只回答"这一把怎么配"。
## 换成双栏是不想让三件事挤在同一条竖向流里：找枪、看属性、配弹/装镜。
## 之前翻到弹药行时枪名已经滚出屏幕，改完配件还得滚回去换枪。
##
## 左右两栏各自带滚动条，页脚的资金与部署按钮永远在视线里。

## 武器库固定宽度：两列卡片（每列约 260）刚好放得下"枪名 + 口径 + 整备费"。
const WEAPON_LIST_WIDTH := 536
## 武器卡片高度：两行字（枪名 / 口径+类别）不至于挤，也不会把列表拉得过稀。
const WEAPON_CARD_H := 56

## 当前正在编辑哪个出战位（large1 / large2 / sidearm）。
## 与二级菜单栏脱钩：三个位改成顶部横排卡片直接点，少一层"先切页再选枪"。
var _weapon_slot := "large1"
## 武器库的类别过滤："all" 或 WeaponDef.model_style。
var _weapon_filter := "all"
## 是否列出"未解锁 / 未购买"的枪。默认不列：一堆灰按钮会把能用的几把淹掉。
var _show_locked_weapons := false
var _weapon_page: HBoxContainer = null
## 窗口尺寸变化时合并成一次重建：拖拽窗口会连发几十个 size_changed。
var _resize_pending := false
var _weapon_list_scroll: ScrollContainer = null
var _weapon_detail_scroll: ScrollContainer = null
## 部署台网格：所有页签 / 子页共用同一个组件实例，切页时把它搬进新面板（不丢摆放）。
var _grid_view = null
var _grid_info_label: Label = null
var _grid_hint_label: Label = null
var _grid_notice := ""
## 最近一次上棋盘的所有 canonical id（投掷物 + 医疗），拖出网格时按它清携带标记。
var _grid_ids: Array = []
## 上一次上棋盘的 key -> 显示名，部署拦截时拼提示用。
var _grid_card_names: Dictionary = {}
## 武器页固定走双网格配装（仓库 → 出战），保留变量兼容旧自检读取。
var _weapon_grid_open := true
## 仓库网格实例（与出战盘 _grid_view 成对，跨盘拖拽在两者之间结算）。
var _stash_view = null
## 拖拽浮框挂在本层顶部，不随仓库滚动区裁剪；预览由源/目标盘共享同一抓取偏移。
var _grid_drag_overlay: Control = null
var _stash_notice := ""
var _stash_info_label: Label = null
var _weapon_page_scroll: ScrollContainer = null
var _slot_row_host: VBoxContainer = null
## 右列独立滚动详情：检视目标 / 槽位 / 配件变化时只重画 _weapon_detail_host，不重建双盘。
var _weapon_detail_host: VBoxContainer = null
var _weapon_detail_col: PanelContainer = null
var _weapon_bench_hint: Label = null
## 配件操作提示（装上失败 / 还原结果），按 槽位|武器 记忆，切枪不会串提示。
var _attach_notice := ""
var _attach_notice_for := ""
## 最近一次渲染的检视目标签名，用来判断悬停/选中变化是否需要重画详情。
var _bench_sig := ""


## 老式手点配装：武器列表直接点选卡片，右侧详情，不走仓库/出战网格拖拽。
## 左右两栏各自的滚动位置要保住：挑完一把枪回来，列表不该跳回顶部。
func _build_weapon_page_manual() -> void:
	var keep_list: int = _weapon_list_scroll.scroll_vertical if _weapon_list_scroll != null else 0
	var keep_detail: int = _weapon_detail_scroll.scroll_vertical if _weapon_detail_scroll != null else 0
	var keep_list_ratio: float = _scroll_ratio(_weapon_list_scroll)
	var keep_detail_ratio: float = _scroll_ratio(_weapon_detail_scroll)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 10)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_weapon_page.add_child(column)

	column.add_child(_weapon_slot_row())

	var page_w := _page_width()
	var wide := page_w >= 1400.0
	var list_w: float = WEAPON_LIST_WIDTH if not wide else clampf(page_w * 0.52, 700.0, 980.0)
	var detail_w := clampf(page_w - list_w - 12.0, 420.0, 840.0)
	var split := HBoxContainer.new()
	split.add_theme_constant_override("separation", 12)
	split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(split)
	split.add_child(_weapon_list_panel(list_w))
	split.add_child(_weapon_detail_panel(detail_w))
	var filler := Control.new()
	filler.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	filler.mouse_filter = Control.MOUSE_FILTER_IGNORE
	split.add_child(filler)

	_restore_scroll(_weapon_list_scroll, keep_list, keep_list_ratio)
	_restore_scroll(_weapon_detail_scroll, keep_detail, keep_detail_ratio)


## 整页重建（武器页在非硬核下走上方的老式手点列表，硬核下走双盘网格）。
func _build_weapon_page() -> void:
	if _weapon_page == null:
		return
	var keep_scroll: int = _weapon_page_scroll.scroll_vertical if _weapon_page_scroll != null else 0
	var keep_detail_scroll: int = _weapon_detail_scroll.scroll_vertical if _weapon_detail_scroll != null else 0
	for child in _weapon_page.get_children():
		_weapon_page.remove_child(child)
		child.queue_free()
	_weapon_list_scroll = null
	_weapon_detail_scroll = null
	_weapon_page_scroll = null
	_grid_info_label = null
	_grid_hint_label = null
	_stash_info_label = null
	_slot_row_host = null
	_stash_search_edit = null
	_stash_filter_chip_refs.clear()
	_gear_slot_nodes.clear()
	_inspect_name = null
	_inspect_kind = null
	_inspect_meta = null
	_inspect_desc = null
	_inspect_hovered = ""
	_inspect_hovered_gear_id = ""
	_weapon_detail_host = null
	_weapon_detail_col = null
	_weapon_bench_hint = null
	_bench_sig = ""
	if not SLOT_KEYS.has(_weapon_slot):
		_weapon_slot = "large1"

	if not GameState.hardcore_mode:
		_build_weapon_page_manual()
		return

	# 一屏主区：左边「出战位 + 仓库盘/出战盘」独立滚动，右边「检视 + 属性/配件/3D 预览」独立滚动。
	# 双盘上下排而不是并排：1600 宽下右列还有约 490px 放详情，两盘各自最宽 408/504 都放得下。
	var bench := HBoxContainer.new()
	bench.name = "WeaponBench"
	bench.add_theme_constant_override("separation", 12)
	bench.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bench.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_weapon_page.add_child(bench)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	bench.add_child(scroll)
	_weapon_page_scroll = scroll

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(column)

	_slot_row_host = VBoxContainer.new()
	_slot_row_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(_slot_row_host)
	_slot_row_host.add_child(_weapon_slot_row())

	var bench_hint_text := "点枪卡检视（只预览，不改配装） · 双击装备 · 拖入/拖出出战盘 · 点配件槽改装"
	if _armory_mode:
		bench_hint_text += " · 购买请到基地终端「军需处」"
	_weapon_bench_hint = _card_label(bench_hint_text, 12, TacticalUIScript.TEXT_DIM)
	_weapon_bench_hint.name = "WeaponBenchHint"
	_weapon_bench_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(_weapon_bench_hint)

	# 塔科夫式双盘保留：仓库实物网格 + 出战物品栏网格（拖拽跨盘装备）。
	var board := VBoxContainer.new()
	board.name = "LoadoutBoard"
	board.add_theme_constant_override("separation", 8)
	board.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_child(board)
	board.add_child(_stash_panel())
	board.add_child(_loadout_panel())

	var detail_w := clampf(_page_width() * 0.42, 420.0, 560.0)
	bench.add_child(_weapon_detail_panel(detail_w))
	_refresh_all_grids()
	if keep_scroll > 0:
		_restore_scroll(scroll, keep_scroll, 0.0)
	if keep_detail_scroll > 0 and _weapon_detail_scroll != null:
		_restore_scroll(_weapon_detail_scroll, keep_detail_scroll, 0.0)


## ================================================================ 配装台双盘（仓库 → 出战）
## 左盘列仓库里的实物武器/装具，拖到右盘＝装进本次配装；拖出右盘＝回仓库。
## 右盘仍是同一张胸挂网格（枪位 + 携带物），装备槽横条显示所穿装具，点一下卸下。

func _stash_panel() -> Control:
	var panel := PanelContainer.new()
	TacticalUIScript.style_card(panel, 12, 10)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)
	var head := _row()
	column.add_child(head)
	var title := _card_label("仓库", 15, TacticalUIScript.TEXT_PRIMARY, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	_stash_info_label = Label.new()
	_stash_info_label.add_theme_font_size_override("font_size", 12)
	_stash_info_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	head.add_child(_stash_info_label)
	column.add_child(_stash_filter_bar())
	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 392)
	column.add_child(scroll)
	var view := _ensure_stash_view()
	view.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	view.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	if view.get_parent() != null:
		view.get_parent().remove_child(view)
	scroll.add_child(view)
	return panel


func _loadout_panel() -> Control:
	var panel := PanelContainer.new()
	TacticalUIScript.style_card(panel, 12, 10)
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	panel.add_child(column)
	var head := _row()
	column.add_child(head)
	var title := _card_label("出战物品栏", 15, TacticalUIScript.TEXT_PRIMARY, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)
	_grid_info_label = Label.new()
	_grid_info_label.add_theme_font_size_override("font_size", 12)
	_grid_info_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	head.add_child(_grid_info_label)
	column.add_child(_equipped_gear_row())
	_grid_hint_label = Label.new()
	_grid_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_grid_hint_label.add_theme_font_size_override("font_size", 12)
	_grid_hint_label.visible = false
	column.add_child(_grid_hint_label)
	var host := VBoxContainer.new()
	host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(host)
	var view := _ensure_grid_view()
	view.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	if view.get_parent() != null:
		view.get_parent().remove_child(view)
	host.add_child(view)
	return panel


func _ensure_stash_view() -> Control:
	if _stash_view != null and is_instance_valid(_stash_view):
		return _stash_view
	_stash_view = InventoryGridViewScript.new()
	_stash_view.name = "StashGrid"
	_stash_view.cell_size = 48.0
	_stash_view.external_drop_handler = Callable(self, "_on_stash_external_drop")
	_stash_view.cancel_on_external_reject = true
	_stash_view.external_preview_handler = Callable(self, "_drag_preview_for").bind(false)
	_stash_view.set_overlay_host(_drag_overlay_host())
	_stash_view.layout_changed.connect(_on_stash_layout_changed)
	_stash_view.feedback.connect(_on_stash_feedback)
	_stash_view.card_activated.connect(_on_stash_card_activated)
	_stash_view.card_focused.connect(_on_grid_card_focused)
	_stash_view.card_hovered.connect(_on_grid_card_hovered)
	return _stash_view


func _drag_overlay_host() -> Control:
	if _grid_drag_overlay != null and is_instance_valid(_grid_drag_overlay):
		return _grid_drag_overlay
	_grid_drag_overlay = Control.new()
	_grid_drag_overlay.name = "GridDragOverlay"
	_grid_drag_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid_drag_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_grid_drag_overlay)
	return _grid_drag_overlay


func _on_stash_layout_changed() -> void:
	_refresh_item_inspector()


func _on_stash_feedback(text: String) -> void:
	_stash_notice = text
	_refresh_stash_board()


func _refresh_drag_previews() -> void:
	for view in [_stash_view, _grid_view]:
		if view != null and is_instance_valid(view) and view.has_method("refresh_preview"):
			view.refresh_preview()


func _refresh_all_grids() -> void:
	_refresh_grid_board()
	_refresh_stash_board()
	_refresh_item_inspector()


## 仓库网格：开局自带 + 实购买入的武器/装具，扣掉已装上出战的份；全解锁模式按每种 1 件列。
func _stash_stock() -> Array:
	var out: Array = []
	var total_cards := 0
	var carried: Dictionary = {}
	for raw_slot in SLOT_KEYS:
		var wid := String(_loadout_ids.get(String(raw_slot), ""))
		if wid != "":
			carried[wid] = int(carried.get(wid, 0)) + 1
	for def: WeaponDef in WeaponDefs.all():
		if total_cards >= 40:
			break
		var wid := String(def.id)
		if WeaponDefs.ui_hidden(wid) or not GameState.match_weapon_allowed(wid):
			continue
		if not GameState.weapon_unlocked(wid):
			continue
		var copies := GameState.weapon_copies(wid)
		if copies <= 0:
			continue
		if copies >= 999:
			copies = 1
		var left := copies - int(carried.get(wid, 0))
		if left <= 0:
			continue
		var n := mini(left, 40 - total_cards)
		out.append({"kind": "weapon", "id": wid, "count": n})
		total_cards += n
	for raw_gid in GameState.gear_catalog_ids():
		if total_cards >= 140:
			break
		var gid := String(raw_gid)
		if not GameState.gear_available(gid):
			continue
		var gcop := GameState.gear_copies(gid)
		if gcop <= 0:
			continue
		if gcop >= 999:
			gcop = 1
		var gleft := gcop - (1 if _gear_equipped(gid) else 0)
		if gleft <= 0:
			continue
		var gn := mini(gleft, 140 - total_cards)
		out.append({"kind": "gear", "id": gid, "count": gn})
		total_cards += gn
	# 投掷物 / 医疗 / 支援标记弹：已解锁且买断的才列在仓库里；拖进出战栏＝携带。
	for raw in GameState.THROWABLE_IDS:
		var tid := String(raw)
		if not GameState.throwable_available(tid):
			continue
		out.append({"kind": "throwable", "id": tid, "count": 1})
		total_cards += 1
	for raw in GameState.MEDICAL_IDS:
		var mid := String(raw)
		if not GameState.medical_available(mid):
			continue
		out.append({"kind": "medical", "id": mid, "count": 1})
		total_cards += 1
	for raw in GameState.SUPPORT_PRICES.keys():
		var sid := String(raw)
		if not GameState.support_available(sid):
			continue
		out.append({"kind": "support", "id": sid, "count": 1})
		total_cards += 1
	# 手持道具 / 部署物：实物份数扣掉当前携带中的那一件后各列一张卡。
	for entry: Dictionary in GearDefs.equipment():
		var eid := String(entry.get("id", ""))
		if not GameState.gear_available(eid):
			continue
		var ecop := GameState.gear_copies(eid)
		if ecop <= 0:
			continue
		if ecop >= 999:
			ecop = 1
		if String(GameState.equipped_equipment) == eid:
			ecop -= 1
		var en := mini(ecop, maxi(0, 140 - total_cards))
		if en <= 0:
			continue
		out.append({"kind": "equipment", "id": eid, "count": en})
		total_cards += en
	for entry: Dictionary in GearDefs.deployables():
		var did := String(entry.get("id", ""))
		if not GameState.gear_available(did):
			continue
		var dcop := GameState.gear_copies(did)
		if dcop <= 0:
			continue
		if dcop >= 999:
			dcop = 1
		if GameState.carried_deployables.has(did):
			dcop -= 1
		var dn := mini(dcop, maxi(0, 140 - total_cards))
		if dn <= 0:
			continue
		out.append({"kind": "deployable", "id": did, "count": dn})
		total_cards += dn
	return out


func _gear_equipped(gid: String) -> bool:
	if gid == "":
		return false
	var lo := GameState.player_loadout
	if gid == String(lo.carrier_id) or gid == String(lo.helmet_id) or gid == String(lo.mask_id) \
			or gid == String(lo.headset_id) or gid == String(lo.rig_id):
		return true
	if not lo.plate_parts.is_empty() and gid == GameState.plate_gear_id(lo.plate_material, lo.plate_level):
		return true
	return false


func _gear_card_size(gid: String) -> Vector2i:
	match GameState.gear_kind(gid):
		"carrier":
			return Vector2i(3, 2)
		"helmet":
			return Vector2i(2, 2)
		"rig":
			return Vector2i(2, 2)
		"plate":
			return Vector2i(1, 1)
	return Vector2i(1, 1)


const STASH_GEAR_KIND_LABEL := {
	"carrier": "护甲", "helmet": "头盔", "mask": "面罩",
	"headset": "耳机", "rig": "胸挂", "plate": "插板",
}


func _stash_filter_bar() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var tools := HBoxContainer.new()
	tools.add_theme_constant_override("separation", 6)
	box.add_child(tools)
	var edit := LineEdit.new()
	edit.name = "StashSearch"
	edit.placeholder_text = "搜索名称、型号或口径"
	edit.text = _stash_query
	edit.clear_button_enabled = true
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.custom_minimum_size = Vector2(0, 28)
	edit.add_theme_font_size_override("font_size", 12)
	edit.text_changed.connect(_on_stash_query_changed)
	tools.add_child(edit)
	_stash_search_edit = edit
	var sort_btn := _chip("整理", false, _sort_stash_board, 52)
	sort_btn.name = "StashSortButton"
	sort_btn.tooltip_text = "按类别与尺寸整理全部库存"
	tools.add_child(sort_btn)
	var chips := HFlowContainer.new()
	chips.add_theme_constant_override("h_separation", 4)
	chips.add_theme_constant_override("v_separation", 4)
	chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(chips)
	for raw: Array in STASH_FILTERS:
		var fid := String(raw[0])
		var chip := _chip(String(raw[1]), fid == _stash_filter, _on_stash_filter_selected.bind(fid))
		chip.name = "StashFilter_%s" % fid
		chip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		chips.add_child(chip)
		_stash_filter_chip_refs[fid] = chip
	return box


func _on_stash_query_changed(text: String) -> void:
	var next := text.strip_edges()
	if next == _stash_query:
		return
	_stash_query = next
	_refresh_stash_board()
	_refresh_item_inspector()


func _on_stash_filter_selected(fid: String) -> void:
	if fid == _stash_filter:
		return
	for raw: Array in STASH_FILTERS:
		if String(raw[0]) == fid:
			_stash_filter = fid
			break
	for key in _stash_filter_chip_refs.keys():
		var chip: Button = _stash_filter_chip_refs[key] as Button
		if chip != null and is_instance_valid(chip):
			TacticalUIScript.style_choice_button(chip, String(key) == _stash_filter)
	_refresh_stash_board()
	_refresh_item_inspector()


func _stash_entry_category(entry: Dictionary) -> String:
	match String(entry.get("kind", "")):
		"weapon":
			return "weapon"
		"gear":
			return "gear"
		"throwable", "medical", "support":
			return "supply"
		"equipment", "deployable":
			return "device"
	return ""


func _stash_entry_haystack(entry: Dictionary) -> String:
	var kind := String(entry.get("kind", ""))
	var id := String(entry.get("id", ""))
	var parts: Array = [id, String(STASH_GEAR_KIND_LABEL.get(GameState.gear_kind(id), "")), "武器", "装备", "物资", "道具"]
	match kind:
		"weapon":
			var def := WeaponDefs.by_id(id)
			if def != null:
				parts.append_array([def.display_name, def.caliber, _style_name(def.model_style)])
		"gear":
			parts.append(GameState.gear_label(id))
		"throwable":
			parts.append_array([String(GameState.THROWABLE_NAMES.get(id, id)), "投掷物"])
		"medical":
			parts.append_array([String(Items.consumable(id).get("name", id)), "医疗"])
		"support":
			parts.append_array([GameState.support_name(id), "支援标记弹"])
		"equipment", "deployable":
			parts.append(GameState.gear_label(id))
	return " ".join(parts).to_lower()


func _stash_entry_matches(entry: Dictionary) -> bool:
	if _stash_filter != "all" and _stash_entry_category(entry) != _stash_filter:
		return false
	if _stash_query == "":
		return true
	var hay := _stash_entry_haystack(entry)
	for token in _stash_query.to_lower().split(" ", false):
		if hay.find(token) < 0:
			return false
	return true


func _stash_sort_rank(key: String) -> int:
	var prefix := key.get_slice(":", 1) if key.begins_with("stash:") else ""
	match prefix:
		"w":
			return 0
		"g":
			return 1
		"t":
			return 2
		"m":
			return 3
		"s":
			return 4
		"e":
			return 5
		"p":
			return 6
	return 9


func _stash_key_before(a: String, b: String) -> bool:
	var ca: Dictionary = _stash_view.card_for(a)
	var cb: Dictionary = _stash_view.card_for(b)
	var rank_a := _stash_sort_rank(a)
	var rank_b := _stash_sort_rank(b)
	if rank_a != rank_b:
		return rank_a < rank_b
	var area_a := int(ca.get("base_w", 1)) * int(ca.get("base_h", 1))
	var area_b := int(cb.get("base_w", 1)) * int(cb.get("base_h", 1))
	if area_a != area_b:
		return area_a > area_b
	var name_a := String(ca.get("name", a))
	var name_b := String(cb.get("name", b))
	if name_a != name_b:
		return name_a < name_b
	return a < b


## 整理回到全部库存，按类别与占格从大到小密排。
func _sort_stash_board() -> void:
	if _stash_view == null or not is_instance_valid(_stash_view) or not _stash_view.is_inside_tree():
		return
	_stash_query = ""
	_stash_filter = "all"
	if _stash_search_edit != null and is_instance_valid(_stash_search_edit):
		_stash_search_edit.set_block_signals(true)
		_stash_search_edit.text = ""
		_stash_search_edit.set_block_signals(false)
	for key in _stash_filter_chip_refs.keys():
		var chip: Button = _stash_filter_chip_refs[key] as Button
		if chip != null and is_instance_valid(chip):
			TacticalUIScript.style_choice_button(chip, String(key) == "all")
	_refresh_stash_board()
	var keys: Array = _stash_view.placed_keys().duplicate()
	for raw in _stash_view.unfit_keys():
		if not keys.has(raw):
			keys.append(raw)
	keys.sort_custom(func(a: String, b: String) -> bool: return _stash_key_before(a, b))
	_stash_view.model().repack(keys)
	_stash_view.rebuild()
	_refresh_item_inspector()

func _refresh_stash_board() -> void:
	if _stash_view == null or not is_instance_valid(_stash_view):
		return
	if not _stash_view.is_inside_tree():
		return
	var filtered := _stash_query != "" or _stash_filter != "all"
	var total_n := 0
	var shown_n := 0
	var extras: Array = []
	var names: Dictionary = {}
	var subs: Dictionary = {}
	var colors: Dictionary = {}
	var weapon_n := 0
	var gear_n := 0
	var supply_n := 0
	var prefix_map := {"weapon": "w", "gear": "g", "throwable": "t", "medical": "m",
		"support": "s", "equipment": "e", "deployable": "p"}
	for raw in _stash_stock():
		var e: Dictionary = raw
		var kind := String(e["kind"])
		var id := String(e["id"])
		var count := int(e["count"])
		var prefix := String(prefix_map.get(kind, "g"))
		total_n += count
		if not _stash_entry_matches(e):
			continue
		for i in count:
			var key := "stash:%s:%s:%d" % [prefix, id, i]
			match kind:
				"weapon":
					var def := WeaponDefs.by_id(id)
					if def == null:
						continue
					var sz := _grid_gun_size(def)
					extras.append({"key": key, "id": id, "kind": "weapon",
						"base_w": sz.x, "base_h": sz.y})
					names[key] = def.display_name
					subs[key] = String(def.caliber).replace("x", "×")
					colors[key] = Color(0.66, 0.46, 0.32, 1.0)
					weapon_n += 1
					shown_n += 1
				"gear":
					var gsz := _gear_card_size(id)
					extras.append({"key": key, "id": id, "kind": "gear",
						"base_w": gsz.x, "base_h": gsz.y})
					names[key] = GameState.gear_label(id)
					subs[key] = String(STASH_GEAR_KIND_LABEL.get(GameState.gear_kind(id), ""))
					colors[key] = Color(0.38, 0.55, 0.42, 1.0)
					gear_n += 1
					shown_n += 1
				"throwable":
					extras.append({"key": key, "id": id, "kind": "throwable", "base_w": 1, "base_h": 1})
					names[key] = String(GameState.THROWABLE_NAMES.get(id, id))
					subs[key] = "×%d/%d" % [int(GameState.deployed_throwables.get(id, 0)),
						GameState.max_throwables()]
					colors[key] = Color(0.78, 0.62, 0.30, 1.0)
					supply_n += 1
					shown_n += 1
				"medical":
					var msz := _supply_card_size(id)
					extras.append({"key": key, "id": id, "kind": "consumable",
						"base_w": msz.x, "base_h": msz.y})
					names[key] = String(Items.consumable(id).get("name", id))
					subs[key] = "×%d" % int(GameState.deployed_medical.get(id, 0))
					colors[key] = Color(0.75, 0.32, 0.32, 1.0)
					supply_n += 1
					shown_n += 1
				"support":
					extras.append({"key": key, "id": id, "kind": "general", "base_w": 1, "base_h": 1})
					names[key] = GameState.support_name(id)
					subs[key] = "×%d" % GameState.support_carry_count(id)
					colors[key] = Color(0.55, 0.45, 0.72, 1.0)
					supply_n += 1
					shown_n += 1
				"equipment":
					var esz := _gear_grid_size(id)
					extras.append({"key": key, "id": id, "kind": "equipment",
						"base_w": esz.x, "base_h": esz.y})
					names[key] = GameState.gear_label(id)
					subs[key] = "携带中" if String(GameState.equipped_equipment) == id else "道具"
					colors[key] = Color(0.38, 0.50, 0.62, 1.0)
					supply_n += 1
					shown_n += 1
				"deployable":
					var dsz := _gear_grid_size(id)
					extras.append({"key": key, "id": id, "kind": "deployable",
						"base_w": dsz.x, "base_h": dsz.y})
					names[key] = GameState.gear_label(id)
					subs[key] = "携带中" if GameState.carried_deployables.has(id) else "部署物"
					colors[key] = Color(0.45, 0.52, 0.35, 1.0)
					supply_n += 1
					shown_n += 1
	_stash_view.set_state("rig_stash", {}, extras, names, subs, colors)
	if _stash_info_label != null and is_instance_valid(_stash_info_label):
		if filtered:
			_stash_info_label.text = "显示 %d / %d 件" % [shown_n, total_n]
		else:
			_stash_info_label.text = "武器 %d　装具 %d　物资 %d" % [weapon_n, gear_n, supply_n]


## 结构化护具槽：每位显示穿戴物，点击槽卸下，也可从仓库直接拖到对应槽。
func _equipped_gear_row() -> Control:
	var row := GridContainer.new()
	row.name = "GearSlots"
	row.columns = 3
	row.add_theme_constant_override("h_separation", 4)
	row.add_theme_constant_override("v_separation", 4)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var lo := GameState.player_loadout
	var entries: Array = [
		["护甲", "carrier", String(lo.carrier_id)],
		["插板", "plate", GameState.plate_gear_id(lo.plate_material, lo.plate_level) if not lo.plate_parts.is_empty() else ""],
		["头盔", "helmet", String(lo.helmet_id)],
		["面罩", "mask", String(lo.mask_id)],
		["耳机", "headset", String(lo.headset_id)],
		["胸挂", "rig", String(lo.rig_id)],
	]
	_gear_slot_nodes.clear()
	for raw in entries:
		var label := String(raw[0])
		var role := String(raw[1])
		var gid := String(raw[2])
		var filled := gid != "" and GameState.gear_price(gid) > 0
		var btn := Button.new()
		btn.name = "GearSlot_%s" % role
		btn.set_meta("not_a_choice", true)
		btn.set_meta("gear_role", role)
		btn.set_meta("gear_id", gid if filled else "")
		btn.custom_minimum_size = Vector2(0, 42)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.add_theme_font_size_override("font_size", 11)
		btn.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY if filled else TacticalUIScript.TEXT_DIM)
		btn.add_theme_color_override("font_hover_color", TacticalUIScript.ACCENT_HOVER if filled else TacticalUIScript.TEXT_PRIMARY)
		btn.clip_text = true
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var show := GameState.gear_label(gid) if filled else "空 · 拖入装备"
		btn.text = "%s  /  %s" % [label, show]
		btn.tooltip_text = "%s\n点击槽位卸下，或从仓库拖入对应的护具。" % show if filled else "%s\n从仓库把护具拖到这个槽位。" % label
		btn.disabled = not filled
		btn.pressed.connect(_unequip_gear_kind.bind(label))
		btn.mouse_entered.connect(_on_gear_slot_hover.bind(role, gid if filled else "", true))
		btn.mouse_exited.connect(_on_gear_slot_hover.bind(role, gid if filled else "", false))
		row.add_child(btn)
		_gear_slot_nodes[role] = btn
	return row


func _on_gear_slot_hover(_role: String, gid: String, inside: bool) -> void:
	if inside:
		_inspect_hovered_gear_id = gid
	elif _inspect_hovered_gear_id == gid:
		_inspect_hovered_gear_id = ""
	_refresh_item_inspector()


func _gear_slot_at(global_pos: Vector2) -> String:
	for key in _gear_slot_nodes.keys():
		var btn: Button = _gear_slot_nodes[key] as Button
		if btn != null and is_instance_valid(btn) and btn.is_inside_tree() and btn.get_global_rect().has_point(global_pos):
			return String(key)
	return ""


func _on_gear_slot_dropped(role: String, gid: String) -> bool:
	var expected := GameState.gear_kind(gid)
	if expected == "" or expected != role:
		_grid_notice = "槽位不匹配：%s只能放对应护具" % String(GEAR_SLOT_NAMES.get(role, role))
		_update_grid_labels()
		return false
	return _equip_gear_from_stash(gid, role)


func _unequip_gear_kind(kind_label: String) -> void:
	match kind_label:
		"护甲":
			GameState.set_carrier("carrier_none")
		"插板":
			for part: String in GameState.plate_slots():
				GameState.clear_plate_part(part)
		"头盔":
			_helmet_touched = true
			GameState.set_helmet("helmet_none")
		"面罩":
			_helmet_touched = true
			GameState.set_mask("mask_none")
		"耳机":
			_helmet_touched = true
			GameState.set_headset("headset_none")
		"胸挂":
			GameState.set_rig("rig_none")
			_clamp_magazines_to_rig()
			_clamp_throwables()
		_:
			return
	_rebuild_content()


func _on_stash_card_activated(key: String) -> void:
	if key.begins_with("stash:w:"):
		_equip_weapon_from_stash(key.get_slice(":", 2), Vector2i(-1, -1))
	elif key.begins_with("stash:g:"):
		_equip_gear_from_stash(key.get_slice(":", 2))
	elif key.begins_with("stash:t:"):
		_carry_throwable_from_stash(key.get_slice(":", 2), Vector2i(-1, -1))
	elif key.begins_with("stash:m:"):
		_carry_medical_from_stash(key.get_slice(":", 2), Vector2i(-1, -1))
	elif key.begins_with("stash:s:"):
		_carry_support_from_stash(key.get_slice(":", 2), Vector2i(-1, -1))
	elif key.begins_with("stash:e:"):
		_equip_equipment_from_stash(key.get_slice(":", 2), Vector2i(-1, -1))
	elif key.begins_with("stash:p:"):
		_carry_deployable_from_stash(key.get_slice(":", 2), Vector2i(-1, -1))


## 给双盘选择目标枪位；实际装备与拖入预览共用，避免绿色预览落在 A 槽、松手却换去 B 槽。
func _stash_weapon_slot(wid: String) -> String:
	var def := WeaponDefs.by_id(wid)
	if def == null:
		return ""
	if def.slot == "sidearm":
		return "sidearm"
	if _weapon_slot == "large1" or _weapon_slot == "large2":
		return _weapon_slot
	if String(_loadout_ids.get("large1", "")) == "":
		return "large1"
	if String(_loadout_ids.get("large2", "")) == "":
		return "large2"
	return "large1"


func _drop_refuse(reason: String) -> void:
	_grid_notice = reason
	_update_grid_labels()


## 仓库 → 出战盘的只读落点预检，同时供绿/红预览与落盘前验证使用。
## ok 只代表形状 / 权限 / 容量都通过；真正写入仍由 _equip_* / _carry_* 在成功后刷新。
func _stash_drop_plan(key: String, rot: int, cell: Vector2i) -> Dictionary:
	var fail := {"ok": false, "reason": "这里放不下这件物品"}
	if _grid_view == null or not is_instance_valid(_grid_view) or cell.x < 0 or cell.y < 0:
		return fail
	var model = _grid_view.model()
	var kind := ""
	var wid := ""
	var bw := 1
	var bh := 1
	var ignore := ""
	var out: Dictionary = {}
	if key.begins_with("stash:w:"):
		wid = key.get_slice(":", 2)
		var def := WeaponDefs.by_id(wid)
		if def == null or not GameState.weapon_available(wid) or not GameState.match_weapon_allowed(wid):
			return fail
		var slot := _stash_weapon_slot(wid)
		if slot == "":
			return fail
		var copies := GameState.weapon_copies(wid)
		if copies < 999:
			var used := 0
			for raw_slot in SLOT_KEYS:
				var s := String(raw_slot)
				if s != slot and String(_loadout_ids.get(s, "")) == wid:
					used += 1
			if used >= copies:
				fail["reason"] = "没有多余实物"
				return fail
		var gsz := _grid_gun_size(def)
		kind = "weapon"
		bw = gsz.x
		bh = gsz.y
		var old_gun := "gun:%s:%s" % [slot, String(_loadout_ids.get(slot, ""))]
		ignore = old_gun if String(_loadout_ids.get(slot, "")) != "" else ""
		out = {"slot": slot, "final_key": "gun:%s:%s" % [slot, wid]}
	elif key.begins_with("stash:g:"):
		fail["reason"] = "护具请拖到右侧的对应装备槽"
		return fail
	elif key.begins_with("stash:t:"):
		wid = key.get_slice(":", 2)
		if not GameState.throwable_available(wid):
			return fail
		if _throwable_total() >= GameState.max_throwables():
			fail["reason"] = "投掷物携带已满"
			return fail
		kind = model.item_kind(wid)
		var tsz: Vector2i = model.item_base_size(wid)
		bw = tsz.x
		bh = tsz.y
		ignore = wid if not model.piece(wid).is_empty() else ""
		out = {"final_key": wid}
	elif key.begins_with("stash:m:"):
		wid = key.get_slice(":", 2)
		if not GameState.medical_available(wid):
			return fail
		var cur := int(GameState.deployed_medical.get(wid, 0))
		if cur >= GameState.medical_stack_max(wid) or not GameState.can_take_medical(wid):
			fail["reason"] = "医疗携带已满"
			return fail
		kind = model.item_kind(wid)
		var msz: Vector2i = model.item_base_size(wid)
		bw = msz.x
		bh = msz.y
		ignore = wid if not model.piece(wid).is_empty() else ""
		out = {"final_key": wid}
	elif key.begins_with("stash:s:"):
		wid = key.get_slice(":", 2)
		if not GameState.support_available(wid):
			return fail
		kind = "general"
		ignore = "supp:%s" % wid if not model.piece("supp:%s" % wid).is_empty() else ""
		out = {"final_key": "supp:%s" % wid}
	elif key.begins_with("stash:e:"):
		wid = key.get_slice(":", 2)
		if not GearDefs.is_equipment(wid) or not GameState.gear_available(wid):
			return fail
		kind = "equipment"
		var esz := _gear_grid_size(wid)
		bw = esz.x
		bh = esz.y
		ignore = "equip:%s" % wid if not model.piece("equip:%s" % wid).is_empty() else ""
		out = {"final_key": "equip:%s" % wid}
	elif key.begins_with("stash:p:"):
		wid = key.get_slice(":", 2)
		if not GearDefs.is_deployable(wid) or not GameState.gear_available(wid):
			return fail
		kind = "deployable"
		var dsz := _gear_grid_size(wid)
		bw = dsz.x
		bh = dsz.y
		ignore = "dep:%s" % wid if not model.piece("dep:%s" % wid).is_empty() else ""
		out = {"final_key": "dep:%s" % wid}
	else:
		return fail
	var ok_shape: bool = model.can_place_spec(kind, bw, bh, cell, rot, ignore)
	if not ok_shape:
		fail["reason"] = "这个格位放不下：需要完整落在可用的分区内，且不与其他物品重叠"
		return fail
	out["ok"] = true
	out["kind"] = kind
	out["id"] = wid
	out["bw"] = bw
	out["bh"] = bh
	out["reason"] = ""
	return out


## 目标盘（仓库或出战盘）实时预览：只读，不改变库存或布局。
func _drag_preview_for(target: Control, stash_target: bool, global_pos_override: Vector2 = Vector2(-1.0, -1.0)) -> Dictionary:
	var src = _grid_view if stash_target else _stash_view
	if src == null or not is_instance_valid(src) or target == null or not is_instance_valid(target) \
			or not src.is_dragging() or not target.is_inside_tree():
		return {"active": false}
	var info: Dictionary = src.active_drag_info()
	if info.is_empty():
		return {"active": false}
	var pointer: Vector2 = src.get_global_mouse_position() if not global_pos_override.is_finite() or global_pos_override.x < 0.0 or global_pos_override.y < 0.0 else global_pos_override
	var cell: Vector2i = target.target_cell_for_drag(pointer, Vector2(info.get("grab", Vector2.ZERO)))
	if cell.x < 0 or cell.y < 0:
		return {"active": false}
	var plan: Dictionary = _return_to_stash_plan(String(info["key"]), int(info["rot"]), cell) if stash_target \
		else _stash_drop_plan(String(info["key"]), int(info["rot"]), cell)
	return {"active": true, "cell": cell, "dims": info["dims"], "ok": bool(plan.get("ok", false)), "external": true}


## 仓库卡拖到出战盘：先命中护具槽（严格校验部位），再按抓取点落到胸挂格。
func _on_stash_external_drop(key: String, rot: int, global_pos: Vector2) -> bool:
	if key.begins_with("stash:g:"):
		var role := _gear_slot_at(global_pos)
		if role != "":
			return _on_gear_slot_dropped(role, key.get_slice(":", 2))
	if _grid_view == null or not is_instance_valid(_grid_view):
		return false
	var grab := Vector2.ZERO
	if _stash_view != null and is_instance_valid(_stash_view) and _stash_view.is_dragging():
		grab = Vector2(_stash_view.active_drag_info().get("grab", Vector2.ZERO))
	var cell: Vector2i = _grid_view.target_cell_for_global(global_pos, grab)
	if cell.x < 0 or cell.y < 0:
		return false
	var plan := _stash_drop_plan(key, rot, cell)
	if not bool(plan.get("ok", false)):
		_drop_refuse(String(plan.get("reason", "这里放不下这件物品")))
		_grid_view.feedback.emit(_grid_notice)
		return false
	if key.begins_with("stash:w:"):
		return _equip_weapon_from_stash(key.get_slice(":", 2), cell, rot)
	if key.begins_with("stash:g:"):
		return _equip_gear_from_stash(key.get_slice(":", 2))
	if key.begins_with("stash:t:"):
		return _carry_throwable_from_stash(key.get_slice(":", 2), cell, rot)
	if key.begins_with("stash:m:"):
		return _carry_medical_from_stash(key.get_slice(":", 2), cell, rot)
	if key.begins_with("stash:s:"):
		return _carry_support_from_stash(key.get_slice(":", 2), cell, rot)
	if key.begins_with("stash:e:"):
		return _equip_equipment_from_stash(key.get_slice(":", 2), cell, rot)
	if key.begins_with("stash:p:"):
		return _carry_deployable_from_stash(key.get_slice(":", 2), cell, rot)
	return false


func _equip_weapon_from_stash(wid: String, target_cell: Vector2i, rot: int = 0) -> bool:
	if not GameState.weapon_available(wid) or not GameState.match_weapon_allowed(wid):
		return false
	var def := WeaponDefs.by_id(wid)
	if def == null:
		return false
	var slot := _stash_weapon_slot(wid)
	if slot == "":
		return false
	if target_cell.x >= 0:
		var plan := _stash_drop_plan("stash:w:" + wid + ":0", rot, target_cell)
		if not bool(plan.get("ok", false)) or String(plan.get("slot", "")) != slot:
			_drop_refuse(String(plan.get("reason", "这里放不下这件物品")))
			return false
	var unchanged := String(_loadout_ids.get(slot, "")) == wid
	if not unchanged:
		_loadout_ids[slot] = wid
		_selected_attach_slot[slot] = ""
		_weapon_slot = slot
		_sync_deployed_weapons()
		_rebuild_content()
	else:
		_weapon_slot = slot
		_refresh_slot_row()
		_refresh_all_grids()
	if target_cell.x >= 0:
		_place_grid_key_at("gun:%s:%s" % [slot, wid], target_cell, rot)
	return true


func _equip_gear_from_stash(gid: String, expected_role: String = "") -> bool:
	if not GameState.gear_available(gid):
		return false
	var kind := GameState.gear_kind(gid)
	if kind == "" or (expected_role != "" and kind != expected_role):
		return false
	if _gear_equipped(gid):
		return true
	var lo := GameState.player_loadout
	match kind:
		"carrier":
			_carrier_touched = true
			GameState.set_carrier(gid)
		"helmet":
			_helmet_touched = true
			GameState.set_helmet(gid)
		"mask":
			_helmet_touched = true
			GameState.set_mask(gid)
		"headset":
			_helmet_touched = true
			GameState.set_headset(gid)
		"rig":
			GameState.set_rig(gid)
			_clamp_magazines_to_rig()
			_clamp_throwables()
		"plate":
			var plate := GameState.parse_plate_gear_id(gid)
			if plate.is_empty():
				return false
			GameState.set_plate_material(String(plate["material"]))
			GameState.set_plate_level(int(plate["level"]))
			if lo.plate_parts.is_empty():
				for part: String in GameState.plate_slots():
					GameState.add_plate(part)
		_:
			return false
	_rebuild_content()
	return true


## 拖入/点选仓库的投掷物卡：携带数 +1（受胸挂投掷上限约束）。
func _carry_throwable_from_stash(tid: String, cell: Vector2i, rot: int = 0) -> bool:
	if not GameState.throwable_available(tid):
		return false
	if cell.x >= 0:
		var plan := _stash_drop_plan("stash:t:" + tid + ":0", rot, cell)
		if not bool(plan.get("ok", false)):
			_drop_refuse(String(plan.get("reason", "这里放不下这件物品")))
			return false
	elif _throwable_total() >= GameState.max_throwables():
		_grid_notice = "投掷物携带已满"
		_update_grid_labels()
		return false
	GameState.deployed_throwables[tid] = int(GameState.deployed_throwables.get(tid, 0)) + 1
	_rebuild_content()
	_place_grid_key_at(tid, cell, rot)
	return true


## 拖入/点选仓库的医疗卡：携带数 +1（受单件上限与胸挂医疗容量约束）。
func _carry_medical_from_stash(mid: String, cell: Vector2i, rot: int = 0) -> bool:
	if not GameState.medical_available(mid):
		return false
	if cell.x >= 0:
		var plan := _stash_drop_plan("stash:m:" + mid + ":0", rot, cell)
		if not bool(plan.get("ok", false)):
			_drop_refuse(String(plan.get("reason", "这里放不下这件物品")))
			return false
	var cur := int(GameState.deployed_medical.get(mid, 0))
	if cur >= GameState.medical_stack_max(mid) or not GameState.can_take_medical(mid) \
			or not GameState.set_medical_count(mid, cur + 1):
		_grid_notice = "医疗携带已满"
		_update_grid_labels()
		return false
	_rebuild_content()
	_place_grid_key_at(mid, cell, rot)
	return true


## 拖入/点选仓库的支援标记弹卡：该弹种携带数 +1（共用胸挂配额）。
func _carry_support_from_stash(sid: String, cell: Vector2i, rot: int = 0) -> bool:
	if not GameState.support_available(sid):
		return false
	if cell.x >= 0:
		var plan := _stash_drop_plan("stash:s:" + sid + ":0", rot, cell)
		if not bool(plan.get("ok", false)):
			_drop_refuse(String(plan.get("reason", "这里放不下这件物品")))
			return false
	elif not GameState.bump_support_carry(sid, 1):
		_grid_notice = "支援弹携带已满"
		_update_grid_labels()
		return false
	_rebuild_content()
	_place_grid_key_at("supp:%s" % sid, cell, rot)
	return true


## 拖入/点选仓库的手持道具卡：装备为当前手持道具。
func _equip_equipment_from_stash(id: String, cell: Vector2i, rot: int = 0) -> bool:
	if not GearDefs.is_equipment(id) or not GameState.gear_available(id):
		return false
	if cell.x >= 0:
		var plan := _stash_drop_plan("stash:e:" + id + ":0", rot, cell)
		if not bool(plan.get("ok", false)):
			_drop_refuse(String(plan.get("reason", "这里放不下这件物品")))
			return false
	GameState.equipped_equipment = id
	GameState.sync_carried_gear()
	_rebuild_content()
	_place_grid_key_at("equip:%s" % id, cell, rot)
	return true


## 拖入/点选仓库的部署物卡：换成携带这一类部署物（按上限带满）。
func _carry_deployable_from_stash(id: String, cell: Vector2i, rot: int = 0) -> bool:
	if not GearDefs.is_deployable(id) or not GameState.gear_available(id):
		return false
	if cell.x >= 0:
		var plan := _stash_drop_plan("stash:p:" + id + ":0", rot, cell)
		if not bool(plan.get("ok", false)):
			_drop_refuse(String(plan.get("reason", "这里放不下这件物品")))
			return false
	if not GameState.carried_deployables.has(id) or not GameState.carry_deployables:
		GameState.toggle_carried_deployable(id)
	_rebuild_content()
	_place_grid_key_at("dep:%s" % id, cell, rot)
	return true


## 把新加入的卡落到鼠标指向的格位（能放才放；放不下就由模型自动排到空位）。
func _place_grid_key_at(key: String, target_cell: Vector2i, rot: int = 0) -> void:
	if target_cell.x < 0 or target_cell.y < 0:
		return
	if _grid_view == null or not is_instance_valid(_grid_view):
		return
	var model = _grid_view.model()
	if model.piece(key).is_empty():
		if not model.can_place(key, target_cell, rot):
			return
		model.place(key, target_cell, rot)
	else:
		var moved: Dictionary = model.move_or_swap(key, target_cell, rot)
		if not bool(moved.get("ok", false)):
			return
	_grid_view.rebuild()


## 消耗品在网格里的占地（与 InventoryModel.item_base_size 的医疗/投掷物口径一致）。
func _supply_card_size(id: String) -> Vector2i:
	var cs := int(Items.consumable(id).get("carry_size", 1))
	if cs >= 4:
		return Vector2i(2, 2)
	if cs >= 2:
		return Vector2i(clampi(cs, 2, 4), 1)
	return Vector2i(1, 1)


## 手持道具 / 部署物的网格尺寸（与 InventoryModel.item_base_size 一致）。
func _gear_grid_size(id: String) -> Vector2i:
	if id == "ballistic_shield":
		return Vector2i(2, 2)
	if id == "bolt_cutter" or id == "wire_obstacle":
		return Vector2i(2, 1)
	return Vector2i(1, 1)


func _refresh_slot_row() -> void:
	if _slot_row_host == null or not is_instance_valid(_slot_row_host):
		return
	for child in _slot_row_host.get_children():
		_slot_row_host.remove_child(child)
		child.queue_free()
	_slot_row_host.add_child(_weapon_slot_row())



## ================================================================ 部署台携行网格
## 三个枪位 + 已携带的投掷物 / 医疗都摆进当前胸挂的格子：拖动换位、右键或 R 旋转、
## 拖出网格＝收回（枪位清空 / 携带数归零）。落格规则直接复用 InventoryModel，
## 与背包同一套分区与尺寸；部署时仍由 InventoryUI.validate_deploy 兜底拦截没摆下的物资。

func _toggle_weapon_grid() -> void:
	_weapon_grid_open = not _weapon_grid_open
	_rebuild_content()


## 懒创建单个网格实例；之后由 _build_grid_board 在重建时把它重新挂到新面板下。
func _ensure_grid_view() -> Control:
	if _grid_view != null and is_instance_valid(_grid_view):
		return _grid_view
	_grid_view = InventoryGridViewScript.new()
	_grid_view.name = "DeployGrid"
	_grid_view.cell_size = 48.0
	_grid_view.external_drop_handler = Callable(self, "_on_deploy_external_drop")
	_grid_view.external_preview_handler = Callable(self, "_drag_preview_for").bind(true)
	_grid_view.set_overlay_host(_drag_overlay_host())
	_grid_view.layout_changed.connect(_on_grid_layout_changed)
	_grid_view.feedback.connect(_on_grid_feedback)
	_grid_view.card_activated.connect(_on_grid_card_activated)
	_grid_view.card_focused.connect(_on_grid_card_focused)
	_grid_view.card_hovered.connect(_on_grid_card_hovered)
	return _grid_view


## 网格面板：标题 + 胸挂/携带上限信息 + 操作提示 + 组件本体。
func _build_grid_board(parent: VBoxContainer) -> Control:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	TacticalUIScript.style_card(panel, 12, 10)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	panel.add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	var title := Label.new()
	title.text = "出战携行网格"
	title.add_theme_font_size_override("font_size", 15)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	head.add_child(title)
	_grid_info_label = Label.new()
	_grid_info_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid_info_label.add_theme_font_size_override("font_size", 12)
	_grid_info_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	head.add_child(_grid_info_label)
	box.add_child(head)
	_grid_hint_label = Label.new()
	_grid_hint_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_grid_hint_label.add_theme_font_size_override("font_size", 12)
	box.add_child(_grid_hint_label)
	var view := _ensure_grid_view()
	view.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	parent.add_child(panel)
	# 网格组件是跨页复用的同一个实例：挂到新面板前先从旧宿主（可能已被移出树、等待释放）摘下来，
	# 否则 add_child 会失败，组件会跟着上一块面板被一起释放。
	if view.get_parent() != null:
		view.get_parent().remove_child(view)
	box.add_child(view)
	_grid_notice = ""
	_refresh_grid_board()
	return panel


func _current_rig_id() -> String:
	var rig := String(GameState.rig_id)
	if not ["rig_none", "rig_light", "rig_assault", "rig_heavy"].has(rig):
		rig = "rig_none"
	return rig


## 已携带的投掷物 / 医疗件数（>0 才上棋盘，key 用库存 id，和模型 canonical 对齐）。
func _grid_counts() -> Dictionary:
	var counts: Dictionary = {}
	for raw in GameState.THROWABLE_IDS:
		var tid := String(raw)
		var c := int(GameState.deployed_throwables.get(tid, 0))
		if c > 0:
			counts[tid] = c
	for raw in GameState.MEDICAL_IDS:
		var mid := String(raw)
		var c := int(GameState.deployed_medical.get(mid, 0))
		if c > 0:
			counts[mid] = c
	return counts


## 一枚枪位 extra 卡：sidearm 2×1，狙击 4×2，其余 3×1（与背包里的枪卡同尺寸）。
func _grid_gun_size(def: WeaponDef) -> Vector2i:
	if def == null:
		return Vector2i(1, 1)
	if def.slot == "sidearm":
		return Vector2i(2, 1)
	if def.model_style == "sniper":
		return Vector2i(4, 2)
	return Vector2i(3, 1)


## 出战盘里的物品回到仓库时使用的仓库卡前缀。
func _stash_key_prefix_for_source(key: String) -> String:
	if key.begins_with("gun:"):
		return "stash:w:%s:" % key.get_slice(":", 2)
	if key.begins_with("supp:"):
		return "stash:s:%s:" % key.get_slice(":", 1)
	if key.begins_with("equip:"):
		return "stash:e:%s:" % key.get_slice(":", 1)
	if key.begins_with("dep:"):
		return "stash:p:%s:" % key.get_slice(":", 1)
	if GameState.THROWABLE_IDS.has(key):
		return "stash:t:%s:" % key
	if GameState.MEDICAL_IDS.has(key):
		return "stash:m:%s:" % key
	return ""


func _return_to_stash_plan(key: String, rot: int, cell: Vector2i) -> Dictionary:
	var fail := {"ok": false, "reason": "仓库里这个格位放不下这件物品"}
	if _stash_view == null or not is_instance_valid(_stash_view) or cell.x < 0 or cell.y < 0:
		return fail
	var model = _stash_view.model()
	var kind := ""
	var bw := 1
	var bh := 1
	var ignore := ""
	if key.begins_with("gun:"):
		var def := WeaponDefs.by_id(key.get_slice(":", 2))
		if def == null or String(_loadout_ids.get(key.get_slice(":", 1), "")) != String(def.id):
			return fail
		var gsz := _grid_gun_size(def)
		kind = "weapon"
		bw = gsz.x
		bh = gsz.y
	elif key.begins_with("supp:"):
		if GameState.support_carry_count(key.get_slice(":", 1)) <= 0:
			return fail
		kind = "general"
	elif key.begins_with("equip:"):
		if String(GameState.equipped_equipment) != key.get_slice(":", 1):
			return fail
		var esz := _gear_grid_size(key.get_slice(":", 1))
		kind = "equipment"
		bw = esz.x
		bh = esz.y
	elif key.begins_with("dep:"):
		if not GameState.carried_deployables.has(key.get_slice(":", 1)):
			return fail
		var dsz := _gear_grid_size(key.get_slice(":", 1))
		kind = "deployable"
		bw = dsz.x
		bh = dsz.y
	elif GameState.THROWABLE_IDS.has(key):
		if int(GameState.deployed_throwables.get(key, 0)) <= 0:
			return fail
		kind = model.item_kind(key)
		var tsz: Vector2i = model.item_base_size(key)
		bw = tsz.x
		bh = tsz.y
	elif GameState.MEDICAL_IDS.has(key):
		if int(GameState.deployed_medical.get(key, 0)) <= 0:
			return fail
		kind = model.item_kind(key)
		var msz: Vector2i = model.item_base_size(key)
		bw = msz.x
		bh = msz.y
	else:
		return fail
	if key.begins_with("supp:") or key.begins_with("equip:") or key.begins_with("dep:") \
			or GameState.THROWABLE_IDS.has(key) or GameState.MEDICAL_IDS.has(key):
		# 这些卡在仓库里始终由同一 key 表示数量变化；先让开自己的旧格再判断目标。
		for raw in model.placed_keys() + model.unfit_keys():
			if String(raw).begins_with(_stash_key_prefix_for_source(key)):
				ignore = String(raw)
				break
	if not model.can_place_spec(kind, bw, bh, cell, rot, ignore):
		return fail
	return {"ok": true, "reason": ""}


## 出战盘 → 仓库：撤回的是“携带状态”，买断的实物仍在；先确认目标格可容纳再修改携带。
func _move_grid_piece_to_stash(key: String, rot: int, cell: Vector2i) -> bool:
	if _grid_view == null or not is_instance_valid(_grid_view) or _stash_view == null or not is_instance_valid(_stash_view):
		return false
	var plan := _return_to_stash_plan(key, rot, cell)
	if not bool(plan.get("ok", false)):
		_stash_notice = String(plan.get("reason", "仓库里这个格位放不下这件物品"))
		_stash_view.feedback.emit(_stash_notice)
		return false
	if _grid_view.model().piece(key).is_empty():
		return false
	var before: Array = []
	for raw in _stash_view.model().placed_keys():
		before.append(String(raw))
	var prefix := _stash_key_prefix_for_source(key)
	if prefix == "":
		return false
	if key.begins_with("gun:"):
		var slot := key.get_slice(":", 1)
		_loadout_ids[slot] = ""
		_selected_attach_slot[slot] = ""
		_sync_deployed_weapons()
	elif key.begins_with("supp:"):
		GameState.bump_support_carry(key.get_slice(":", 1), -1)
	elif key.begins_with("equip:"):
		GameState.equipped_equipment = ""
		GameState.sync_carried_gear()
	elif key.begins_with("dep:"):
		var did := key.get_slice(":", 1)
		if GameState.carried_deployables.has(did):
			GameState.toggle_carried_deployable(did)
	elif GameState.THROWABLE_IDS.has(key):
		var left_t := maxi(0, int(GameState.deployed_throwables.get(key, 0)) - 1)
		if left_t <= 0:
			GameState.deployed_throwables.erase(key)
		else:
			GameState.deployed_throwables[key] = left_t
	elif GameState.MEDICAL_IDS.has(key):
		GameState.set_medical_count(key, maxi(0, int(GameState.deployed_medical.get(key, 0)) - 1))
	else:
		return false
	_refresh_all_grids()
	var tkey := ""
	var candidates: Array = _stash_view.model().placed_keys() + _stash_view.model().unfit_keys()
	# 新增加的仓库卡（枪 / 手持 / 部署物）优先；数量型卡沿用原来的那张。
	for raw in candidates:
		if String(raw).begins_with(prefix) and not before.has(String(raw)):
			tkey = String(raw)
			break
	if tkey == "":
		for raw in candidates:
			if String(raw).begins_with(prefix):
				tkey = String(raw)
				break
	if tkey == "":
		_stash_notice = "已撤回携带"
		_stash_view.feedback.emit(_stash_notice)
		return true
	var moved: Dictionary = _stash_view.model().move_or_swap(tkey, cell, rot)
	if bool(moved.get("ok", false)):
		_stash_notice = ""
		_inspect_selected = tkey
		_stash_view.rebuild()
		_refresh_item_inspector()
	else:
		_stash_notice = "已撤回携带，原目标格被占用，先放在空位"
		_stash_view.feedback.emit(_stash_notice)
	return true


## 出战盘拖出：在仓库范围内给落点预览；拒收时退回原位，真正拖到盘外仍按旧语义收回。
func _on_deploy_external_drop(key: String, rot: int, global_pos: Vector2) -> Variant:
	if _stash_view == null or not is_instance_valid(_stash_view) or not _stash_view.is_inside_tree():
		return false
	if not _stash_view.contains_global(global_pos):
		return false
	var grab := Vector2.ZERO
	if _grid_view != null and is_instance_valid(_grid_view) and _grid_view.is_dragging():
		grab = Vector2(_grid_view.active_drag_info().get("grab", Vector2.ZERO))
	var cell: Vector2i = _stash_view.target_cell_for_global(global_pos, grab)
	if cell.x < 0 or cell.y < 0:
		return {"cancel": true, "reason": "拖到仓库的格子里"}
	if _move_grid_piece_to_stash(key, rot, cell):
		return true
	return {"cancel": true, "reason": _stash_notice if _stash_notice != "" else "仓库里这个格位放不下这件物品"}


## 三个枪位里可用且不为空的枪，作为 kind=weapon 的 extra 进网格。
func _grid_extras() -> Array:
	var out: Array = []
	for raw_slot in SLOT_KEYS:
		var slot := String(raw_slot)
		var wid := String(_loadout_ids.get(slot, ""))
		var def := WeaponDefs.by_id(wid)
		if wid == "" or def == null or not GameState.weapon_available(wid):
			continue
		var sz := _grid_gun_size(def)
		out.append({"key": "gun:%s:%s" % [slot, wid], "id": wid, "kind": "weapon",
			"base_w": sz.x, "base_h": sz.y})
	# 支援标记弹：每种带几枚就占一格（共用胸挂配额，由模型一起校验摆放）。
	for raw in GameState.SUPPORT_PRICES.keys():
		var sid := String(raw)
		if GameState.support_carry_count(sid) > 0:
			out.append({"key": "supp:%s" % sid, "id": sid, "kind": "general", "base_w": 1, "base_h": 1})
	# 手持道具：当前佩戴的那件。
	var eid := String(GameState.equipped_equipment)
	if eid != "" and GameState.item_count(eid) > 0:
		var esz := _gear_grid_size(eid)
		out.append({"key": "equip:%s" % eid, "id": eid, "kind": "equipment",
			"base_w": esz.x, "base_h": esz.y})
	# 部署物：按携带种类列卡（数量由单种上限决定）。
	if GameState.carry_deployables:
		for raw in GameState.carried_deployables:
			var did := String(raw)
			if GameState.item_count(did) <= 0:
				continue
			var dsz := _gear_grid_size(did)
			out.append({"key": "dep:%s" % did, "id": did, "kind": "deployable",
				"base_w": dsz.x, "base_h": dsz.y})
	return out


## 用当前 _loadout_ids / deployed_* 刷新棋盘（同一胸挂下模型会保留仍合法的旧摆放）。
func _refresh_grid_board() -> void:
	if _grid_view == null or not is_instance_valid(_grid_view):
		return
	var counts := _grid_counts()
	var extras := _grid_extras()
	var names: Dictionary = {}
	var subs: Dictionary = {}
	var colors: Dictionary = {}
	_grid_ids.clear()
	for raw in GameState.THROWABLE_IDS:
		var tid := String(raw)
		_grid_ids.append(tid)
		names[tid] = String(GameState.THROWABLE_NAMES.get(tid, tid))
		colors[tid] = Color(0.78, 0.62, 0.30, 1.0)
	for raw in GameState.MEDICAL_IDS:
		var mid := String(raw)
		_grid_ids.append(mid)
		names[mid] = String(Items.consumable(mid).get("name", mid))
		colors[mid] = Color(0.75, 0.32, 0.32, 1.0)
	for raw in extras:
		var e: Dictionary = raw
		var key := String(e["key"])
		if key.begins_with("supp:"):
			var sid := String(e["id"])
			names[key] = GameState.support_name(sid)
			subs[key] = "×%d" % GameState.support_carry_count(sid)
			colors[key] = Color(0.55, 0.45, 0.72, 1.0)
		elif key.begins_with("equip:"):
			var eid := String(e["id"])
			names[key] = GameState.gear_label(eid)
			subs[key] = "道具"
			colors[key] = Color(0.38, 0.50, 0.62, 1.0)
		elif key.begins_with("dep:"):
			var did := String(e["id"])
			names[key] = GameState.gear_label(did)
			subs[key] = "×%d" % maxi(1, GearDefs.max_per_round(did))
			colors[key] = Color(0.45, 0.52, 0.35, 1.0)
		else:
			var def := WeaponDefs.by_id(String(e["id"]))
			if def == null:
				continue
			names[key] = def.display_name
			subs[key] = String(def.caliber).replace("x", "×")
			colors[key] = Color(0.66, 0.46, 0.32, 1.0)
	_grid_card_names = names.duplicate()
	for raw in counts.keys():
		subs[String(raw)] = "×%d" % int(counts[raw])
	_grid_view.set_state(_current_rig_id(), counts, extras, names, subs, colors)
	_update_grid_labels()


func _update_grid_labels() -> void:
	if _grid_info_label != null and is_instance_valid(_grid_info_label):
		var rig := _current_rig_id()
		var rig_info: Dictionary = Items.rig(rig)
		var rig_name := String(rig_info.get("name", rig))
		_grid_info_label.text = "胸挂：%s　投掷 %d/%d　医疗 %d/%d" % [rig_name,
			_throwable_total(), GameState.max_throwables(),
			GameState.medical_carry_used(), GameState.max_medical_carry()]
	if _grid_hint_label == null or not is_instance_valid(_grid_hint_label):
		return
	var unfit: Array = []
	if _grid_view != null and is_instance_valid(_grid_view):
		unfit = _grid_view.unfit_keys()
	if not unfit.is_empty():
		var parts: Array = []
		for raw in unfit:
			var nm := String(_grid_card_names.get(String(raw), String(raw)))
			if not parts.has(nm):
				parts.append(nm)
		_grid_hint_label.text = "未摆下：%s" % "、".join(parts)
		_grid_hint_label.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
		_grid_hint_label.visible = true
	elif _grid_notice != "":
		_grid_hint_label.text = _grid_notice
		_grid_hint_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
		_grid_hint_label.visible = true
	else:
		# 不写常驻操作说明：卡片本身可拖，悬停与操作即知识。
		_grid_hint_label.text = ""
		_grid_hint_label.visible = false


func _on_grid_feedback(text: String) -> void:
	_grid_notice = text
	_update_grid_labels()


## 物品检视：悬停优先、离开后回到当前选中，再退到已选武器；不改变携带状态。
func _item_inspector() -> Control:
	var panel := PanelContainer.new()
	panel.name = "ItemInspector"
	TacticalUIScript.style_card(panel, 12, 6)
	panel.clip_contents = true
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	panel.add_child(box)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	box.add_child(head)
	_inspect_kind = Label.new()
	_inspect_kind.add_theme_font_size_override("font_size", 11)
	_inspect_kind.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	_inspect_kind.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	head.add_child(_inspect_kind)
	_inspect_name = Label.new()
	_inspect_name.add_theme_font_size_override("font_size", 14)
	_inspect_name.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_inspect_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_inspect_name.clip_text = true
	head.add_child(_inspect_name)
	_inspect_meta = Label.new()
	_inspect_meta.add_theme_font_size_override("font_size", 11)
	_inspect_meta.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_inspect_meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_inspect_meta)
	_inspect_desc = Label.new()
	_inspect_desc.add_theme_font_size_override("font_size", 11)
	_inspect_desc.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	_inspect_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_inspect_desc)
	return panel


func _inspect_card(key: String) -> Dictionary:
	if key == "":
		return {}
	for view in [_stash_view, _grid_view]:
		if view != null and is_instance_valid(view) and view.is_inside_tree():
			var card: Dictionary = view.card_for(key)
			if not card.is_empty():
				return card
	return {}


func _inspect_item(entry: Dictionary) -> Dictionary:
	var id := String(entry.get("id", ""))
	var card_kind := String(entry.get("kind", ""))
	var gkind := GameState.gear_kind(id)
	if card_kind == "weapon":
		var def := WeaponDefs.by_id(id)
		if def == null:
			return {}
		var rate := 60.0 / maxf(def.fire_interval, 0.001)
		return {"title": def.display_name, "kind": "武器 · %s" % _style_name(def.model_style),
			"meta": "口径 %s　伤害 %.0f　射速 %d 发/分\n弹匣 %d 发　换弹 %.2f 秒　重量 %.2f kg（未改装基础值）" % [String(def.caliber).replace("x", "×"), def.damage, int(round(rate)), def.mag_size, def.reload_time, def.weight], "desc": ""}
	if gkind != "":
		return _inspect_gear(id, gkind)
	if card_kind == "throwable" or card_kind == "consumable" or card_kind == "medical":
		var con := Items.consumable(id)
		if con.is_empty():
			return {}
		var is_throw := card_kind == "throwable" or GameState.THROWABLE_NAMES.has(id)
		var use_time := float(con.get("use_time", 0.0))
		var lines: Array = ["重量 %.2f kg　参考价 $%d　堆叠上限 %d" % [float(con.get("weight", 0.0)), int(con.get("price", 0)), int(con.get("stack_max", 1))]]
		if use_time > 0.0:
			lines.append("使用耗时 %.1f 秒" % use_time)
		if int(con.get("carry_size", 1)) > 1:
			lines.append("携带占格 %d 格" % int(con.get("carry_size", 1)))
		return {"title": String(con.get("name", id)), "kind": "投掷物" if is_throw else "医疗物资",
			"meta": "\n".join(lines), "desc": String(con.get("desc", ""))}
	if card_kind == "general":
		return {"title": GameState.support_name(id), "kind": "支援标记弹",
			"meta": "参考价 $%d　本局携带 ×%d　胸挂支援总上限 %d" % [GameState.support_price(id), GameState.support_carry_count(id), GameState.support_carry_limit()], "desc": ""}
	var gear_def := GearDefs.def(id)
	if not gear_def.is_empty():
		var ergo := float(gear_def.get("ergo_penalty", 0.0))
		var meta := "重量 %.2f kg　参考价 $%d　每局最多 %d 件" % [float(gear_def.get("weight", 0.0)), int(gear_def.get("price", 0)), int(gear_def.get("max_per_round", 1))]
		if ergo > 0.0:
			meta += "\n占用人机工效 %d%%" % int(round(ergo * 100.0))
		return {"title": String(gear_def.get("name", GameState.gear_label(id))),
			"kind": "手持道具" if gkind == "equipment" else "部署物", "meta": meta, "desc": String(gear_def.get("desc", ""))}
	var fallback_card := String(entry.get("name", ""))
	if fallback_card != "":
		return {"title": fallback_card, "kind": "物品", "meta": "占格 %d×%d" % [int(entry.get("base_w", 1)), int(entry.get("base_h", 1))], "desc": ""}
	return {}


func _inspect_gear(id: String, kind: String) -> Dictionary:
	var price := GameState.gear_price(id)
	var title := GameState.gear_label(id)
	var meta := ""
	var desc := ""
	match kind:
		"carrier":
			var def := Items.armor_carrier(id)
			var part_names: Array = []
			for raw_part in def.get("parts", []):
				part_names.append(Items.plate_part_label(String(raw_part)))
			meta = "重量 %.2f kg　价格 $%d\n可挂板部位：%s" % [float(def.get("weight", 0.0)), price, "、".join(part_names)]
			desc = String(def.get("desc", ""))
		"plate":
			var parsed := GameState.parse_plate_gear_id(id)
			var mat := Items.plate_material(String(parsed.get("material", "")))
			var lvl := int(parsed.get("level", 0))
			meta = "挡弹率 %d%%　单块耐久 %.0f　重量 %.2f kg　价格 $%d\n移动倍率 %.2f" % [int(round(Items.plate_block(String(parsed.get("material", "")), lvl) * 100.0)), Items.plate_max_hp(String(parsed.get("material", "")), lvl), float(mat.get("weight", 0.0)), price, Items.plate_speed_mult(String(parsed.get("material", "")))]
			desc = String(mat.get("desc", ""))
		"helmet":
			var def := Items.helmet_def(id)
			meta = "挡弹率 %d%%　视野遮挡 %d%%　重量 %.2f kg　价格 $%d" % [int(round(float(def.get("block", 0.0)) * 100.0)), int(round(float(def.get("vision_occlusion", 0.0)) * 100.0)), float(def.get("weight", 0.0)), price]
			desc = String(def.get("desc", ""))
		"mask":
			var def := Items.mask_def(id)
			meta = "挡弹率 %d%%　防护等级 %d　重量 %.2f kg　价格 $%d" % [int(round(float(def.get("block", 0.0)) * 100.0)), int(def.get("level", 0)), float(def.get("weight", 0.0)), price]
			desc = String(def.get("desc", ""))
		"headset":
			var def := Items.headset_def(id)
			meta = "耳鸣倍率 %.2f　重量 %.2f kg　价格 $%d" % [float(def.get("tinnitus_mult", 1.0)), float(def.get("weight", 0.0)), price]
			desc = String(def.get("desc", ""))
		"rig":
			var def := Items.rig(id)
			meta = "弹匣上限 %d　投掷上限 %d　医疗上限 %d\n重量 %.2f kg　人机工效 -%d%%　价格 $%d" % [int(def.get("max_magazines", 0)), int(def.get("max_throwables", 0)), int(def.get("max_medical", 0)), float(def.get("weight", 0.0)), int(round(float(def.get("ergo_penalty", 0.0)) * 100.0)), price]
			desc = String(def.get("desc", ""))
		_:
			return {}
	return {"title": title, "kind": "护具 · %s" % String(STASH_GEAR_KIND_LABEL.get(kind, kind)), "meta": meta, "desc": desc}


func _refresh_item_inspector() -> void:
	if _inspect_name == null or not is_instance_valid(_inspect_name) or _inspect_meta == null or not is_instance_valid(_inspect_meta):
		return
	var info: Dictionary = {}
	if _inspect_hovered_gear_id != "" and GameState.gear_price(_inspect_hovered_gear_id) > 0:
		info = _inspect_gear(_inspect_hovered_gear_id, GameState.gear_kind(_inspect_hovered_gear_id))
	var hover_card := _inspect_card(_inspect_hovered)
	# 网格重建会丢弃已经离开/消失的卡片；宿主不能继续把旧 key 当作悬停物。
	if _inspect_hovered != "" and hover_card.is_empty():
		_inspect_hovered = ""
	if info.is_empty() and not hover_card.is_empty():
		info = _inspect_item(hover_card)
	var selected_card := _inspect_card(_inspect_selected)
	# 被拖出/卸载的物品卡已经不在视图里：清掉陈旧选中，详情回落到当前装备或空态。
	if _inspect_selected != "" and selected_card.is_empty():
		_inspect_selected = ""
	if info.is_empty() and not selected_card.is_empty():
		info = _inspect_item(selected_card)
	if info.is_empty():
		var chosen_weapon := String(_loadout_ids.get(_weapon_slot, ""))
		if chosen_weapon != "":
			info = _inspect_item({"kind": "weapon", "id": chosen_weapon})
	if info.is_empty():
		info = {"title": "未选中物品", "kind": "物品检视", "meta": "悬停或点选仓库与出战栏里的物品，查看口径、防护、容量和说明。", "desc": "双击物品卡可装备、携带或放入胸挂；拖动可摆放位置。护具也可以从仓库直接拖到右侧槽位。"}
	_inspect_kind.text = String(info.get("kind", ""))
	_inspect_name.text = String(info.get("title", ""))
	_inspect_meta.text = String(info.get("meta", ""))
	_inspect_desc.text = String(info.get("desc", ""))
	if _inspect_desc != null and is_instance_valid(_inspect_desc):
		_inspect_desc.visible = _inspect_desc.text != ""
	_sync_weapon_detail_to_inspect()


## 出战盘枪卡（gun:<slot>:<wid>）：单击(card_focused)或双击(card_activated)都把
## 当前编辑位切到该槽位，右侧详情随之切到这把已装备枪（可改装）。
func _sync_edit_slot_from_card_key(key: String) -> void:
	if not key.begins_with("gun:"):
		return
	var slot_key := key.get_slice(":", 1)
	if not SLOT_KEYS.has(slot_key) or slot_key == _weapon_slot:
		return
	_weapon_slot = slot_key
	_weapon_filter = "all"
	if _slot_row_host != null and is_instance_valid(_slot_row_host):
		_refresh_slot_row()
	else:
		_rebuild_content()


## 出战盘内点击只选中看属性/同步编辑槽；卸下走装备槽或拖出到仓库。
func _on_grid_card_activated(key: String) -> void:
	_inspect_selected = key
	_sync_edit_slot_from_card_key(key)
	_refresh_item_inspector()


func _on_grid_card_focused(key: String) -> void:
	_inspect_selected = key
	_inspect_hovered_gear_id = ""
	_sync_edit_slot_from_card_key(key)
	_refresh_item_inspector()


func _on_grid_card_hovered(key: String) -> void:
	if key == "":
		_inspect_hovered = ""
	elif key != _inspect_hovered:
		_inspect_hovered = key
		_inspect_hovered_gear_id = ""
	_refresh_item_inspector()


## 网格拖拽落定后的回写：拖出网格的枪位清空 _loadout_ids；拖出网格的投掷物 / 医疗
## 由模型 unplace_to_stash 标记为收回，这里把携带件数归零（不携带 = 不进库存）。
func _on_grid_layout_changed() -> void:
	if _grid_view == null or not is_instance_valid(_grid_view):
		return
	var placed_set: Dictionary = {}
	for raw in _grid_view.placed_keys():
		placed_set[String(raw)] = true
	var unfit_set: Dictionary = {}
	for raw in _grid_view.unfit_keys():
		unfit_set[String(raw)] = true
	var changed := false
	for raw_slot in SLOT_KEYS:
		var slot := String(raw_slot)
		var wid := String(_loadout_ids.get(slot, ""))
		if wid == "":
			continue
		var key := "gun:%s:%s" % [slot, wid]
		if not placed_set.has(key) and not unfit_set.has(key):
			_loadout_ids[slot] = ""
			if _selected_attach_slot.has(slot):
				_selected_attach_slot[slot] = ""
			changed = true
	for raw in _grid_ids:
		var id := String(raw)
		if placed_set.has(id) or unfit_set.has(id):
			continue
		if GameState.deployed_throwables.has(id) and int(GameState.deployed_throwables.get(id, 0)) > 0:
			GameState.deployed_throwables[id] = 0
			changed = true
		elif GameState.deployed_medical.has(id) and int(GameState.deployed_medical.get(id, 0)) > 0:
			GameState.deployed_medical[id] = 0
			changed = true
	# 支援弹 / 手持道具 / 部署物卡拖出网格＝取消携带（和枪/药品同一口径）。
	for raw in _grid_extras():
		var e: Dictionary = raw
		var key := String(e["key"])
		if String(e.get("kind", "")) == "weapon":
			continue
		if placed_set.has(key) or unfit_set.has(key):
			continue
		var eid := String(e["id"])
		if key.begins_with("supp:"):
			if GameState.support_carry_count(eid) > 0:
				GameState.set_support_carry_count(eid, 0)
				changed = true
		elif key.begins_with("equip:"):
			if String(GameState.equipped_equipment) == eid:
				GameState.equipped_equipment = ""
				GameState.sync_carried_gear()
				changed = true
		elif key.begins_with("dep:"):
			if GameState.carried_deployables.has(eid):
				GameState.carried_deployables.erase(eid)
				if GameState.carried_deployables.is_empty():
					GameState.carry_deployables = false
					if String(GameState.equipped_deployable) == eid:
						GameState.equipped_deployable = ""
				GameState.sync_carried_gear()
				changed = true
	_sync_deployed_weapons()
	# 不在这里 _rebuild_content：正处在组件信号回调里，重建会把当前面板连同输入吞掉。
	# 只刷新受影响的账目 / 总览 / 棋盘标签，页面里旧的 ± 行下次重建时自然对齐。
	_update_credits()
	_rebuild_summary()
	_refresh_grid_board()
	_refresh_stash_board()
	# 枪被拖出 / 物资被收回后立刻清掉陈旧检视与详情预览（只重画详情，不重建双盘）。
	_refresh_item_inspector()
	if changed:
		_refresh_slot_row()
		_update_grid_labels()


## 当前滚动位置占内容高度的比例（0..1）。
func _scroll_ratio(scroll: ScrollContainer) -> float:
	if scroll == null:
		return 0.0
	var bar := scroll.get_v_scroll_bar()
	if bar == null or bar.max_value <= 1.0:
		return 0.0
	return clampf(scroll.scroll_vertical / bar.max_value, 0.0, 1.0)


## 恢复竖向滚动。只写一次 int 不够：重建那会儿新内容还没量出高度，
## 会被夹到 0（看起来就是"改个配件就往上拖一下"）。
## 等两帧拿真实滚动条上限，并优先按比例落位——内容变长变短都停在原来看的地方，
## 不会因为几像素的差被拉回顶部。
func _restore_scroll(scroll: ScrollContainer, value: int, ratio: float) -> void:
	if scroll == null:
		return
	await get_tree().process_frame
	await get_tree().process_frame
	if not is_instance_valid(scroll):
		return
	var bar := scroll.get_v_scroll_bar()
	if bar == null:
		return
	var limit: int = maxi(0, int(bar.max_value - scroll.size.y))
	# 内容高度变了：按比例找回同一个相对位置，而不是硬套旧像素值。
	var target: int = int(ratio * bar.max_value) if ratio > 0.0 else value
	scroll.scroll_vertical = clampi(target, 0, limit)


func _on_viewport_resized() -> void:
	if _tab != "weapons" or _resize_pending:
		return
	_resize_pending = true
	_refit_weapon_page.call_deferred()


func _refit_weapon_page() -> void:
	_resize_pending = false
	if _tab == "weapons" and _weapon_page != null and _weapon_page.visible:
		_rebuild_content()


func _switch_weapon_slot(slot_key: String) -> void:
	if not SLOT_KEYS.has(slot_key) or _weapon_slot == slot_key:
		return
	_weapon_slot = slot_key
	_weapon_filter = "all"
	# 切位后以新槽位为准：清掉旧的武器悬停/选中（否则详情还停在上一把候选枪）。
	_clear_weapon_inspect_selection()
	if _weapon_list_scroll != null:
		_weapon_list_scroll.scroll_vertical = 0
	_rebuild_content()


## 清掉武器类悬停/选中键（护具槽悬停/选中保持不动）。切槽位或移除枪时调用。
func _clear_weapon_inspect_selection() -> void:
	if _inspect_hovered.begins_with("stash:w:") or _inspect_hovered.begins_with("gun:"):
		_inspect_hovered = ""
	if _inspect_selected.begins_with("stash:w:") or _inspect_selected.begins_with("gun:"):
		_inspect_selected = ""
	if _stash_view != null and is_instance_valid(_stash_view):
		_stash_view.set("_selected_key", "")
		_stash_view.set("_hover_key", "")
	if _grid_view != null and is_instance_valid(_grid_view):
		_grid_view.set("_selected_key", "")
		_grid_view.set("_hover_key", "")


## 武器页可用宽度。第一次建页时 _weapon_page 还没布局（size 为 0），
## 用窗口宽度减去两侧边距与右栏总览估一个，避免首帧按最小宽度排出两栏。
func _page_width() -> float:
	if _weapon_page != null and _weapon_page.size.x > 1.0:
		return _weapon_page.size.x
	var win := get_viewport().get_visible_rect().size.x
	return maxf(win - 136.0 - SUMMARY_WIDTH, 900.0)


## ---------------- 顶部：三个出战位 ----------------

func _weapon_slot_row() -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	for slot_key: String in SLOT_KEYS:
		row.add_child(_slot_card(slot_key))
	return row


## 一个出战位卡片：上排"主武器 1 / 整备费"，下排"枪名 / 口径"。
## 点一下就切到这一位来配，和三格配装总览是同一份数据。
func _slot_card(slot_key: String) -> Control:
	var weapon_id := String(_loadout_ids.get(slot_key, ""))
	var def := WeaponDefs.by_id(weapon_id)
	var selected := slot_key == _weapon_slot
	var button := _card_button(WEAPON_CARD_H)
	button.name = "SlotCard_%s" % slot_key
	button.set_meta("editing", selected)
	_style_card_state(button, selected)
	if selected:
		# 正在编辑的槽位加粗高亮描边，扫一眼就知道现在改的是哪把枪。
		button.add_theme_stylebox_override("normal",
			TacticalUIScript.make_box(Color(0.19, 0.16, 0.10, 1.0), TacticalUIScript.ACCENT, 0, 2, 10, 6))
	button.pressed.connect(_switch_weapon_slot.bind(slot_key))
	var box := _card_box(button, 12, 7)

	var top := _row()
	box.add_child(top)
	var title_color := TacticalUIScript.ACCENT_HOVER if selected \
		else TacticalUIScript.TEXT_MUTED
	var title := _card_label(String(SLOT_TITLES.get(slot_key, slot_key)), 12, title_color, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(title)
	if selected:
		var tag := _card_label("● 正在编辑", 11, TacticalUIScript.ACCENT_HOVER)
		tag.name = "EditingTag"
		top.add_child(tag)
	var bottom := _row()
	box.add_child(bottom)
	var name_text := "未携带" if def == null else def.display_name
	var name_color := TacticalUIScript.TEXT_DIM if def == null \
		else TacticalUIScript.TEXT_PRIMARY
	var name_label := _card_label(name_text, 16, name_color, true)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(name_label)
	if def != null:
		bottom.add_child(_card_label(def.caliber.replace("x", "×"), 11, TacticalUIScript.TEXT_DIM))
	return button


## ---------------- 左栏：武器库 ----------------

func _weapon_list_panel(list_w: float) -> Control:
	var panel := PanelContainer.new()
	TacticalUIScript.style_card(panel, 12, 10)
	panel.custom_minimum_size = Vector2(list_w, 0)
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.clip_contents = true
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	panel.add_child(column)

	var pool := _weapon_pool(_weapon_slot)

	var head := _row()
	column.add_child(head)
	var title := _card_label("武器库", 15, TacticalUIScript.TEXT_PRIMARY, true)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)

	# 类别过滤条：21 把枪混在一列里要靠眼扫，按类型收窄一次就只剩三四张卡。
	var filters := _flow()
	column.add_child(filters)
	filters.add_child(_chip("全部", _weapon_filter == "all",
		_set_weapon_filter.bind("all"), 52))
	for group: Array in STYLE_GROUPS:
		var style := String(group[0])
		var has_any := false
		for def: WeaponDef in pool:
			if def.model_style == style and GameState.weapon_available(def.id):
				has_any = true
				break
		if not has_any:
			continue
		filters.add_child(_chip(String(group[1]),
			_weapon_filter == style, _set_weapon_filter.bind(style), 0))

	# 特殊武器单独一档：不在任何 model_style 里，混在「全部」里会被量产枪淹没。
	var has_special := false
	for def: WeaponDef in pool:
		if WeaponDefs.is_special(def.id) and GameState.weapon_available(def.id):
			has_special = true
			break
	if has_special:
		filters.add_child(_chip("特殊武器", _weapon_filter == "special",
			_set_weapon_filter.bind("special"), 0))

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_child(scroll)
	_weapon_list_scroll = scroll

	var grid := GridContainer.new()
	grid.columns = clampi(int((list_w - 24.0) / 246.0), 1, 3)
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 6)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(grid)

	var shown := 0
	for def: WeaponDef in _sorted_by_style(pool):
		var available := GameState.weapon_available(def.id)
		if not available and not _show_locked_weapons:
			continue
		if _weapon_filter == "special":
			if not WeaponDefs.is_special(def.id):
				continue
		elif _weapon_filter != "all" and def.model_style != _weapon_filter:
			continue
		shown += 1
		grid.add_child(_weapon_card(def, _weapon_slot,
			def.id == String(_loadout_ids.get(_weapon_slot, ""))))
	if shown == 0:
		var empty := _card_label("这个类别下没有可用的枪", 12, TacticalUIScript.TEXT_DIM)
		empty.custom_minimum_size = Vector2(0, 24)
		grid.add_child(empty)

	var locked_count := 0
	for def: WeaponDef in pool:
		if not GameState.weapon_available(def.id):
			locked_count += 1
	if locked_count > 0:
		var toggle := _chip("未解锁 / 未购买 %d 把" % locked_count if not _show_locked_weapons
			else "收起未解锁", _show_locked_weapons, _toggle_locked_weapons, 0)
		toggle.add_theme_font_size_override("font_size", 11)
		column.add_child(toggle)
	return panel


func _set_weapon_filter(style: String) -> void:
	if _weapon_filter == style:
		return
	_weapon_filter = style
	if _weapon_list_scroll != null:
		_weapon_list_scroll.scroll_vertical = 0
	_rebuild_content()


func _toggle_locked_weapons() -> void:
	_show_locked_weapons = not _show_locked_weapons
	_rebuild_content()


## 这一位能考虑的枪：先按本局规则裁掉不许带的（PVP 手枪局之类），
## 未解锁的仍然留在池子里，只在列表里按开关决定显不显示。
func _weapon_pool(slot_key: String) -> Array[WeaponDef]:
	var out: Array[WeaponDef] = []
	for def: WeaponDef in WeaponDefs.by_slot("sidearm" if slot_key == "sidearm" else "large", true):
		if not GameState.match_weapon_allowed(def.id):
			continue
		out.append(def)
	return out


func _sorted_by_style(defs: Array[WeaponDef]) -> Array[WeaponDef]:
	var out: Array[WeaponDef] = defs.duplicate()
	out.sort_custom(func(a: WeaponDef, b: WeaponDef) -> bool:
		var ra := _style_rank(a.model_style)
		var rb := _style_rank(b.model_style)
		if ra != rb:
			return ra < rb
		return a.display_name < b.display_name)
	return out


func _style_rank(style: String) -> int:
	for i in STYLE_GROUPS.size():
		if String(STYLE_GROUPS[i][0]) == style:
			return i
	return STYLE_GROUPS.size()


## 一张武器卡。上排"枪名 / 整备费"，下排"口径 / 类型"。
## 选中只描琥珀边 + 换字色，不整块反白：一屏十几张卡里有一块亮底，眼睛会被拽走。
func _weapon_card(def: WeaponDef, slot_key: String, selected: bool) -> Control:
	var available := GameState.weapon_available(def.id)
	var gate := GameState.tree_gate("weapon", def.id)
	var button := _card_button(WEAPON_CARD_H)
	_style_card_state(button, selected)
	var box := _card_box(button, 10, 6)

	var top := _row()
	box.add_child(top)
	var name_color := TacticalUIScript.TEXT_PRIMARY if available else TacticalUIScript.TEXT_FAINT
	if selected:
		name_color = TacticalUIScript.ACCENT_HOVER
	var name_label := _card_label(def.display_name, 14, name_color, true)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_child(name_label)
	# 右侧的状态：能带 → 整备费；不能带 → 差哪一步。不写价格，免得看成"现在能买"。
	var tag_text := "×%d" % GameState.weapon_copies(def.id)
	var tag_color := TacticalUIScript.ACCENT
	if GameState.weapon_copies(def.id) >= 999:
		tag_text = "∞"
	if not bool(gate["ok"]):
		tag_text = "需解锁"
		tag_color = TacticalUIScript.TEXT_FAINT
	elif not GameState.weapon_owned(def.id):
		tag_text = "未购买"
		tag_color = TacticalUIScript.TEXT_FAINT
	top.add_child(_card_label(tag_text, 12, tag_color))

	var bottom := _row()
	box.add_child(bottom)
	var caliber := _card_label(def.caliber.replace("x", "×"), 11,
		TacticalUIScript.TEXT_MUTED if available else TacticalUIScript.TEXT_FAINT, true)
	caliber.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(caliber)
	bottom.add_child(_card_label(_style_name(def.model_style), 11,
		TacticalUIScript.TEXT_DIM if available else TacticalUIScript.TEXT_FAINT))

	if available:
		button.pressed.connect(_on_weapon.bind(slot_key, def.id))
	else:
		button.disabled = true
		button.tooltip_text = "未解锁 / 未买断"
	return button


func _style_name(style: String) -> String:
	for group: Array in STYLE_GROUPS:
		if String(group[0]) == style:
			return String(group[1])
	return style


## ---------------- 右栏：武器详情 ----------------

func _weapon_detail_panel(detail_w: float) -> Control:
	var panel := PanelContainer.new()
	panel.name = "WeaponDetail"
	TacticalUIScript.style_card(panel, 12, 8)
	panel.custom_minimum_size = Vector2(detail_w, 0)
	panel.size_flags_horizontal = Control.SIZE_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.clip_contents = true
	_weapon_detail_col = panel
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 6)
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_child(column)
	# 物品检视卡留在详情列顶部：悬停任意物品都能看到名称/口径等真实参数。
	column.add_child(_item_inspector())
	var scroll := ScrollContainer.new()
	scroll.name = "WeaponDetailScroll"
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 280)
	column.add_child(scroll)
	_weapon_detail_scroll = scroll
	_weapon_detail_host = VBoxContainer.new()
	_weapon_detail_host.name = "WeaponDetailHost"
	_weapon_detail_host.add_theme_constant_override("separation", 6)
	_weapon_detail_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(_weapon_detail_host)
	_refresh_weapon_detail()
	return panel


## 当前检视目标：悬停武器卡 > 单击选中的武器卡 > 当前编辑位已装备枪。
## 只读解析，不改任何配装/库存状态；候选枪（仓库未装备 / 别的出战位）只做预览。
func _bench_target() -> Dictionary:
	var hovered := _weapon_target_from_key(_inspect_hovered, "hover")
	if not hovered.is_empty():
		return hovered
	var selected := _weapon_target_from_key(_inspect_selected, "selected")
	if not selected.is_empty():
		return selected
	var wid := String(_loadout_ids.get(_weapon_slot, ""))
	var def := WeaponDefs.by_id(wid)
	if def != null:
		return _decorate_bench_target({
			"weapon_id": wid, "def": def, "origin": "equipped", "slot_key": _weapon_slot,
			"key": "", "pick": "equipped",
		})
	return {}


func _weapon_target_from_key(key: String, pick: String) -> Dictionary:
	if key == "":
		return {}
	var card := _inspect_card(key)
	if card.is_empty() or String(card.get("kind", "")) != "weapon":
		return {}
	var wid := String(card.get("id", ""))
	var def := WeaponDefs.by_id(wid)
	if def == null:
		return {}
	var origin := "stash"
	var slot_key := _weapon_slot
	if key.begins_with("gun:"):
		origin = "loadout"
		slot_key = key.get_slice(":", 1)
	return _decorate_bench_target({
		"weapon_id": wid, "def": def, "origin": origin, "slot_key": slot_key,
		"key": key, "pick": pick,
	})


func _decorate_bench_target(base: Dictionary) -> Dictionary:
	var out: Dictionary = base.duplicate()
	var wid := String(out.get("weapon_id", ""))
	var origin := String(out.get("origin", ""))
	var slot_key := String(out.get("slot_key", _weapon_slot))
	if not SLOT_KEYS.has(slot_key):
		slot_key = _weapon_slot
	out["slot_key"] = slot_key
	var equipped_here := String(_loadout_ids.get(slot_key, "")) == wid
	# 可编辑 = 真正装在当前激活出战位里、且这把枪当前可用（未解锁/未拥有的枪绝不下发改装权限）。
	var editable := origin == "equipped" \
		or (origin == "loadout" and slot_key == _weapon_slot and equipped_here)
	editable = editable and GameState.weapon_available(wid)
	out["editable"] = editable
	if origin == "stash":
		out["badge"] = "正在检视：仓库 · 未装备"
		out["badge_kind"] = "candidate"
	elif editable:
		out["badge"] = "正在编辑：%s · 已装备" % String(SLOT_TITLES.get(_weapon_slot, _weapon_slot))
		out["badge_kind"] = "editing"
	elif origin == "loadout":
		out["badge"] = "正在检视：已装备于%s" % String(SLOT_TITLES.get(slot_key, slot_key))
		out["badge_kind"] = "candidate"
	else:
		out["badge"] = "正在检视：%s" % String(SLOT_TITLES.get(slot_key, slot_key))
		out["badge_kind"] = "candidate"
	return out


func _notice_key(slot_key: String, weapon_id: String) -> String:
	return "%s|%s" % [slot_key, weapon_id]


func _attach_notice_for_target(target: Dictionary) -> String:
	if target.is_empty():
		return ""
	var key := _notice_key(String(target.get("slot_key", "")), String(target.get("weapon_id", "")))
	return _attach_notice if _attach_notice_for == key else ""


func _bench_signature(target: Dictionary) -> String:
	if target.is_empty():
		return "none|%s|%s" % [_weapon_slot, String(_loadout_ids.get(_weapon_slot, ""))]
	var slot_key := String(target.get("slot_key", ""))
	var editable := bool(target.get("editable", false))
	var open_slot := String(_selected_attach_slot.get(slot_key, "")) if editable else ""
	return "%s|%s|%s|%s|%s|%s" % [
		String(target.get("weapon_id", "")), slot_key, String(target.get("badge", "")),
		str(editable), open_slot, _attach_notice_for_target(target),
	]


## 只重画右列详情；悬停/点选变化、拖出枪、配件提示都走这里（不重建双盘，不吞拖拽输入）。
func _refresh_weapon_detail() -> void:
	if _weapon_detail_host == null or not is_instance_valid(_weapon_detail_host):
		return
	var keep_scroll: int = _weapon_detail_scroll.scroll_vertical if _weapon_detail_scroll != null else 0
	for child in _weapon_detail_host.get_children():
		_weapon_detail_host.remove_child(child)
		child.queue_free()
	var target := _bench_target()
	_bench_sig = _bench_signature(target)
	if target.is_empty():
		_weapon_detail_host.add_child(_detail_empty())
	else:
		var def: WeaponDef = target.get("def") as WeaponDef
		if def == null:
			_weapon_detail_host.add_child(_detail_empty())
		else:
			var weapon_id := String(target["weapon_id"])
			var slot_key := String(target["slot_key"])
			var editable := bool(target.get("editable", false))
			var detail_w := _weapon_detail_col.size.x if _weapon_detail_col != null and _weapon_detail_col.size.x > 1.0 else 480.0
			_weapon_detail_host.add_child(_detail_header(def, slot_key, target))
			_weapon_detail_host.add_child(_stat_block(def, detail_w, weapon_id))
			# 预览紧邻性能区：先看枪和真实数值，再向下看弹药与改装槽。
			_weapon_detail_host.add_child(_weapon_preview_box(weapon_id))
			if editable:
				_weapon_detail_host.add_child(_factory_restore_row(slot_key, weapon_id))
			if not editable:
				var compare_row := _candidate_compare_row(def, weapon_id)
				if compare_row != null:
					_weapon_detail_host.add_child(compare_row)
				_weapon_detail_host.add_child(_candidate_note(target))
			else:
				_ammo_block(_weapon_detail_host, slot_key, def)
			_attach_block(_weapon_detail_host, slot_key, def, weapon_id, editable)
	if _weapon_detail_scroll != null:
		_weapon_detail_scroll.set_deferred("scroll_vertical", keep_scroll)


func _sync_weapon_detail_to_inspect() -> void:
	if _weapon_detail_host == null or not is_instance_valid(_weapon_detail_host):
		return
	if _bench_signature(_bench_target()) != _bench_sig:
		_refresh_weapon_detail()


## 候选枪对比行：只和当前编辑位已装备枪比真实数值，绝不改配装。
func _candidate_compare_row(def: WeaponDef, weapon_id: String) -> Control:
	var cur_id := String(_loadout_ids.get(_weapon_slot, ""))
	if cur_id == "" or cur_id == weapon_id:
		return null
	var cur_def := WeaponDefs.by_id(cur_id)
	if cur_def == null:
		return null
	var this_stats := _weapon_effective_stats(weapon_id, def)
	var cur_stats := _weapon_effective_stats(cur_id, cur_def)
	var dmg := int(round(float(this_stats["damage"]) - float(cur_stats["damage"])))
	var rpm := int(round(60.0 / maxf(def.fire_interval, 0.001) - 60.0 / maxf(cur_def.fire_interval, 0.001)))
	var mag := int(this_stats["mag_capacity"]) - int(cur_stats["mag_capacity"])
	var text := "对比%s（%s）：伤害 %+d · 射速 %+d 发/分 · 弹匣 %+d 发" % [
		String(SLOT_TITLES.get(_weapon_slot, _weapon_slot)), cur_def.display_name, dmg, rpm, mag]
	return _card_label(text, 11, TacticalUIScript.TEXT_MUTED)


func _candidate_note(target: Dictionary) -> Control:
	var origin := String(target.get("origin", ""))
	var slot_key := String(target.get("slot_key", _weapon_slot))
	var line := "未拥有 / 未解锁：仅展示参数，不能装备或改装。"
	if origin == "stash":
		line = "正在检视仓库候选：双击或拖入出战盘装备到当前 %s 后可改装与调整弹药。" % String(SLOT_TITLES.get(_weapon_slot, _weapon_slot))
	elif origin == "loadout":
		line = "已装备于%s：点这张枪卡切到该槽位后可调整弹药与配件。" % String(SLOT_TITLES.get(slot_key, slot_key))
	var label := _card_label(line, 12, TacticalUIScript.TEXT_DIM)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label


## 枪械预览：紧随性能区的 3D 区域，打开详情即可看到当前模型。
func _weapon_preview_box(weapon_id: String) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	box.add_child(_detail_heading("外观预览"))
	var preview := WeaponPreview.new()
	preview.name = "WeaponPreview"
	preview.custom_minimum_size = Vector2(0, 140)
	preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	preview.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	box.add_child(preview)
	preview.show_weapon(weapon_id)
	var note := ""
	if WeaponGlb.available(weapon_id):
		note = "可拖动旋转 · 滚轮缩放 · 预览含瞄具与已装枪口/握把/弹匣/枪托"
	else:
		note = "可拖动旋转 · 滚轮缩放 · 此枪为程序化枪身：预览只随瞄具变化，其余配件不改外观"
	var note_label := _card_label(note, 11, TacticalUIScript.TEXT_DIM)
	note_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(note_label)
	return box


func _detail_empty() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	var title := _card_label("%s 未携带" % String(SLOT_TITLES.get(_weapon_slot, "")),
		18, TacticalUIScript.TEXT_MUTED)
	box.add_child(title)
	var hint := _card_label("在左侧仓库双击枪卡，或把枪卡拖进「出战物品栏」，即可在这里检视属性并改装。", 12, TacticalUIScript.TEXT_DIM)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(hint)
	return box


## 详情页头：检视状态徽标 + 枪名 + 整备信息 + 「移除」（仅当前槽位已装备时出现）。
func _detail_header(def: WeaponDef, slot_key: String, target: Dictionary = {}) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var badge := String(target.get("badge", ""))
	if badge != "":
		var badge_kind := String(target.get("badge_kind", "candidate"))
		var badge_color := TacticalUIScript.ACCENT_HOVER if badge_kind == "editing" else TacticalUIScript.ACCENT
		var badge_label := _card_label(badge, 12, badge_color)
		badge_label.name = "WeaponDetailBadge"
		badge_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		box.add_child(badge_label)
	var row := _row()
	box.add_child(row)
	var name_label := _card_label(def.display_name, 22, TacticalUIScript.TEXT_PRIMARY, true)
	name_label.name = "WeaponDetailName"
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(name_label)
	var copies := GameState.weapon_copies(def.id)
	if copies > 0 and copies < 999:
		row.add_child(_card_label("实物 ×%d" % copies, 13, TacticalUIScript.TEXT_MUTED))
	# 「移除」只对真正装在这个槽位里的枪显示：看仓库候选时不能把别的枪卸掉。
	if SLOT_KEYS.has(slot_key) and String(_loadout_ids.get(slot_key, "")) == def.id:
		var remove := _chip("移除", false, _on_weapon.bind(slot_key, ""), 52)
		remove.name = "WeaponDetailRemove"
		remove.add_theme_font_size_override("font_size", 11)
		row.add_child(remove)

	var stats := _weapon_effective_stats(def.id, def)
	var facts := "　".join(PackedStringArray([
		def.caliber.replace("x", "×"),
		_style_name(def.model_style),
		"%d 发/匣" % int(stats["mag_capacity"]),
		"换弹 %.2f 秒" % float(stats["reload_time"]),
	]))
	box.add_child(_card_label(facts, 12, TacticalUIScript.TEXT_MUTED))
	return box


## 配件乘区对齐 WeaponController，供面板预览：
## 伤害=武器基准值×枪管倍率，并非实战单发伤害；弹种、距离衰减、枪体标定另算。
func _bench_attachment_mult(weapon_id: String, field: String) -> float:
	var total := 1.0
	for slot: String in ["muzzle", "grip", "mag", "stock", "light", "barrel"]:
		var aid := GameState.get_attachment(weapon_id, slot)
		if aid == "":
			continue
		for attach: Dictionary in Items.attachments_for_slot(slot):
			if String(attach.get("id", "")) == aid:
				if attach.has(field):
					total *= float(attach[field])
				break
	return total


func _bench_attachment_ergo_mult(weapon_id: String) -> float:
	var loss := 0.0
	for slot: String in ["muzzle", "optic", "grip", "mag", "stock", "light", "barrel"]:
		var aid := GameState.get_attachment(weapon_id, slot)
		if aid == "":
			continue
		for attach: Dictionary in Items.attachments_for_slot(slot):
			if String(attach.get("id", "")) == aid:
				loss += float(attach.get("ergo_penalty", 0.0))
				break
	return clampf(1.0 - loss, 0.55, 1.0)


func _weapon_effective_stats(weapon_id: String, def: WeaponDef) -> Dictionary:
	if def == null:
		return {}
	var damage: float = def.damage * _bench_attachment_mult(weapon_id, "damage_mult")
	var spread: float = def.spread_ads * _bench_attachment_mult(weapon_id, "spread_mult")
	var capacity: int = maxi(1, def.mag_size)
	if not def.shell_reload:
		var mag_id := GameState.get_attachment(weapon_id, "mag")
		if mag_id != "" and Items.attachment_allowed(mag_id, weapon_id, "mag"):
			capacity = Items.mag_capacity(mag_id, def.caliber_id, def.mag_size)
	var reload: float = def.reload_time * _bench_attachment_mult(weapon_id, "reload_mult")
	if not def.shell_reload:
		reload *= 0.85 + clampf(float(capacity), 5.0, 120.0) / 150.0
	return {
		"damage": damage,
		"rpm": 60.0 / maxf(def.fire_interval, 0.001),
		"spread_ads": spread,
		"accuracy": 1.0 / maxf(spread, 0.0001),
		"moa": spread * 3400.0,
		"max_range": def.max_range,
		"mag_capacity": capacity,
		"reload_time": reload,
		"recoil_ads_deg": RecoilModelScript.pitch_deg(def, 1.0) * RecoilModelScript.ADS_GAIN * _bench_attachment_mult(weapon_id, "recoil_mult"),
		"ads_control": _bench_attachment_mult(weapon_id, "ads_speed_mult") * _bench_attachment_ergo_mult(weapon_id),
	}


## 五项主属性排成双列紧凑条，另附换弹、抬枪、开镜三项易读数值。
## 条长按全武器基础最大值归一化；文字随枪上配件重算，口径与边界见 _weapon_effective_stats。
func _stat_block(def: WeaponDef, detail_w: float, weapon_id: String = "") -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	box.add_child(_detail_heading("性能"))
	var stats := _weapon_effective_stats(weapon_id if weapon_id != "" else def.id, def)
	if stats.is_empty():
		return box
	var grid := HBoxContainer.new()
	grid.add_theme_constant_override("separation", 14)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(grid)
	var avail := maxf(detail_w - 28.0, 220.0)
	var cell_w := maxf((avail - 14.0) * 0.5, 150.0)
	var left_col := VBoxContainer.new()
	left_col.add_theme_constant_override("separation", 3)
	left_col.custom_minimum_size = Vector2(cell_w, 0)
	left_col.size_flags_horizontal = Control.SIZE_FILL
	grid.add_child(left_col)
	var right_col := VBoxContainer.new()
	right_col.add_theme_constant_override("separation", 3)
	right_col.custom_minimum_size = Vector2(cell_w, 0)
	right_col.size_flags_horizontal = Control.SIZE_FILL
	grid.add_child(right_col)
	var rows := [
		["伤害", float(stats["damage"]), "%.1f" % float(stats["damage"])],
		["射速", float(stats["rpm"]), "%d 发/分" % int(round(float(stats["rpm"])))],
		["精度", float(stats["accuracy"]), "%.1f MOA" % float(stats["moa"])],
		["射程", float(stats["max_range"]), "%d 米" % int(float(stats["max_range"]))],
		["弹匣", float(stats["mag_capacity"]), "%d 发" % int(stats["mag_capacity"])],
	]
	for i in rows.size():
		var row: Array = rows[i]
		var cell := _stat_bar_row(String(row[0]), float(row[1]), String(row[2]), true)
		(left_col if i < 3 else right_col).add_child(cell)
	var secondary := _card_label("换弹 %.2f 秒 · 举镜抬枪 %.2f° · 开镜 ×%.2f" % [
		float(stats["reload_time"]), float(stats["recoil_ads_deg"]), float(stats["ads_control"])], 11, TacticalUIScript.TEXT_DIM)
	secondary.name = "WeaponSecondaryStats"
	secondary.tooltip_text = "按当前实装配件计算：换弹用时、举镜单发抬枪角、开镜速度系数（相对原厂枪身）。不含弹种、连发累积、伤势、负重与任务修正。"
	secondary.mouse_filter = Control.MOUSE_FILTER_PASS
	box.add_child(secondary)
	return box


## 单根属性条：名称 + 进度条 + 数值。compact 用于右列紧凑宽度（缩短标签/数值/最小条宽）。
func _stat_bar_row(label_text: String, value: float, value_text: String, compact: bool = false) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6 if compact else 8)
	var label := _card_label(label_text, 12, TacticalUIScript.TEXT_MUTED)
	label.custom_minimum_size = Vector2(34 if compact else 40, 0)
	row.add_child(label)

	var bar := ProgressBar.new()
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.step = 0.0
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(36 if compact else 120, 6)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	bar.value = clampf(value / _stat_max(label_text), 0.02, 1.0)
	row.add_child(bar)

	var value_label := _card_label(value_text, 12, TacticalUIScript.TEXT_PRIMARY)
	value_label.custom_minimum_size = Vector2(76 if compact else 84, 0)
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(value_label)
	return row


## 属性条的归一化上限：取全部武器（含手枪）里的最大值，只算一次。
func _stat_max(label_text: String) -> float:
	if _stat_max_cache.has(label_text):
		return float(_stat_max_cache[label_text])
	var best := 0.0001
	for def: WeaponDef in WeaponDefs.all():
		var value := 0.0
		match label_text:
			"伤害":
				value = def.damage
			"射速":
				value = 60.0 / maxf(def.fire_interval, 0.001)
			"精度":
				value = 1.0 / maxf(def.spread_ads, 0.0001)
			"射程":
				value = def.max_range
			"弹匣":
				value = float(def.mag_size)
		best = maxf(best, value)
	_stat_max_cache[label_text] = best
	return best


## ---------------- 弹药 ----------------

## 弹种 / 弹匣数 / 散装三行，左标签右选项对齐成一张表。仅编辑位已装备枪可点。
func _ammo_block(parent: VBoxContainer, slot_key: String, def: WeaponDef) -> void:
	parent.add_child(_detail_heading("弹药"))
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 6)
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(grid)

	var options: Array[Dictionary] = []
	options.assign(Items.ammo_for_caliber(def.caliber_id))
	var selected_ammo := GameState.resolve_slot_ammo(slot_key, def.caliber_id)
	grid.add_child(_row_label("弹种"))
	var ammo_flow := _flow()
	grid.add_child(ammo_flow)
	if options.is_empty():
		ammo_flow.add_child(_card_label("无弹种数据", 12, TacticalUIScript.TEXT_DIM))
	for option: Dictionary in options:
		var ammo_id := String(option.get("id", ""))
		ammo_flow.add_child(_chip(String(option.get("name", ammo_id)),
			ammo_id == selected_ammo, _on_slot_ammo_type.bind(slot_key, ammo_id), 76))

	var limit := _mag_limit(slot_key)
	var current := _slot_magazines(slot_key)
	grid.add_child(_row_label("备弹" if def.shell_reload else "弹匣"))
	var mag_flow := _flow()
	grid.add_child(mag_flow)
	for count: int in MAG_COUNT_CHOICES:
		if count > limit:
			continue
		var text := str(count * def.mag_size) if def.shell_reload else str(count)
		mag_flow.add_child(_chip(text, count == current,
			_on_slot_magazines.bind(slot_key, count), 34))
	mag_flow.add_child(_card_label("共 %d 发" % (current * def.mag_size),
		11, TacticalUIScript.TEXT_DIM))

	var loose_cap := _loose_cap(slot_key)
	if loose_cap <= 0:
		return
	var loose_row := _row_label("散装")
	grid.add_child(loose_row)
	var loose_flow := _flow()
	grid.add_child(loose_flow)
	var step := 5 if def.shell_reload else 10
	var current_loose := _slot_loose(slot_key)
	for frac in [0.0, 0.25, 0.5, 0.75, 1.0]:
		var amount := int(round(loose_cap * float(frac) / float(step))) * step
		loose_flow.add_child(_chip(str(amount), amount == current_loose,
			_on_slot_loose.bind(slot_key, amount), 40))
	loose_flow.add_child(_card_label("上限 %d" % loose_cap, 11, TacticalUIScript.TEXT_DIM))


## ---------------- 配件 ----------------

## 配件区：editable=true（当前编辑位已装备枪）可点槽换件、还原原厂；
## editable=false（仓库候选 / 别的出战位）只读展示该枪当前配件，不写任何状态。
func _attach_block(parent: VBoxContainer, slot_key: String, def: WeaponDef,
		weapon_id: String, editable: bool = true) -> void:
	parent.add_child(_detail_heading("配件"))
	if WeaponDefs.is_special(weapon_id):
		parent.add_child(_card_label("特殊武器：固定原厂配置，不可改装。", 12, TacticalUIScript.TEXT_DIM))
		return
	var open_slot := String(_selected_attach_slot.get(slot_key, "")) if editable else ""
	if open_slot == "mag" and def.shell_reload:
		open_slot = ""
	var slot_flow := _flow()
	parent.add_child(slot_flow)
	for slot: String in Items.SLOTS:
		# 管式装填的霰弹枪没有可拆弹匣，这一槽整格不出。
		if slot == "mag" and def.shell_reload:
			continue
		var short := _attachment_short_name(slot_key, weapon_id, slot, def)
		var text := "%s %s" % [String(Items.SLOT_NAME.get(slot, slot)), short]
		if editable:
			var chip := _chip(text, slot == open_slot, _on_select_attach_slot.bind(slot_key, slot), 132)
			chip.name = "AttachSlot_%s" % slot
			slot_flow.add_child(chip)
		else:
			var chip := _chip(text, false, _on_locked_attach_press, 132)
			chip.name = "AttachSlot_%s" % slot
			chip.disabled = true
			chip.tooltip_text = "正在检视候选枪：装备到当前出战位后可改装配件"
			slot_flow.add_child(chip)

	var current: String = GameState.get_attachment(weapon_id, open_slot) if open_slot != "" else ""
	if editable and open_slot != "":
		parent.add_child(_card_label(String(Items.SLOT_NAME.get(open_slot, open_slot)), 12, TacticalUIScript.TEXT_MUTED))
		var option_flow := _flow()
		parent.add_child(option_flow)
		var default_id: String = Items.default_attachment(open_slot)
		var active_id := _effective_attachment_id(weapon_id, open_slot, def)
		var shown := 0
		for attach: Dictionary in Items.attachments_for_slot(open_slot):
			var aid := String(attach.get("id", ""))
			# 装不上的配件直接不出：列出来只会让人点一下没反应。
			if not Items.attachment_allowed(aid, weapon_id, open_slot):
				continue
			shown += 1
			var active: bool = aid == active_id or (current == "" and aid == default_id)
			var button := _chip(String(attach.get("name", aid)), active,
				_on_equip_attachment.bind(weapon_id, slot_key, open_slot, aid), 0)
			button.name = "AttachOption_%s_%s" % [open_slot, aid]
			var tip := String(attach.get("desc", ""))
			if open_slot == "mag":
				tip += "\n容量 %d 发" % Items.mag_capacity(aid, def.caliber_id, def.mag_size)
			button.tooltip_text = tip
			if not GameState.owned_attachment(aid):
				var gate := GameState.tree_gate("attachment", aid)
				if not bool(gate["ok"]):
					button.text += "　需解锁"
				else:
					# 付款统一走「购买」页（军火库则去终端军需处）：这里只标出没买断，不提供成交入口。
					button.text += "　$%s" % _money(int(attach.get("price", 0)))
				button.disabled = true
			option_flow.add_child(button)
		if shown == 0:
			option_flow.add_child(_card_label("这个槽没有适配的件", 12, TacticalUIScript.TEXT_DIM))
		# 当前件说明：真实 desc + 弹匣真实容量（打开槽位直接可读，不只靠悬停 tooltip）。
		var active_attach := Items.attachment_in_slot(open_slot, active_id)
		if active_attach.is_empty():
			active_attach = Items.attachment_in_slot(open_slot, default_id)
		if not active_attach.is_empty():
			var desc_text := String(active_attach.get("desc", ""))
			if open_slot == "mag":
				desc_text += "　容量 %d 发" % Items.mag_capacity(active_id, def.caliber_id, def.mag_size)
			var desc_label := _card_label(desc_text, 12, TacticalUIScript.TEXT_DIM)
			desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			parent.add_child(desc_label)

	# 候选枪没有还原按钮，避免误改别的槽位。
	if not editable:
		var note := _card_label("正在检视候选枪：双击装备或拖入当前出战位后可改装。", 12, TacticalUIScript.TEXT_DIM)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		parent.add_child(note)


## 还原与操作回执固定在性能/预览之后，免去滚到配件区底部找按钮。
func _factory_restore_row(slot_key: String, weapon_id: String) -> Control:
	var foot := HBoxContainer.new()
	foot.name = "RestoreFactoryRow"
	foot.add_theme_constant_override("separation", 8)
	var restore_btn := _chip("还原原厂", false, _on_restore_factory.bind(slot_key, weapon_id), 88)
	restore_btn.name = "RestoreFactoryButton"
	restore_btn.tooltip_text = "卸下这把枪的全部加装件，恢复原厂配置；拆下的付费加装件会回到库存"
	foot.add_child(restore_btn)
	var notice := _attach_notice_for_target({"slot_key": slot_key, "weapon_id": weapon_id})
	if notice != "":
		var notice_label := _card_label(notice, 12, TacticalUIScript.ACCENT)
		notice_label.name = "AttachNotice"
		notice_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		notice_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		foot.add_child(notice_label)
	return foot



## 槽位当前生效的配件 id：没配过时按该槽原厂默认；瞄具回退该枪出厂镜。
func _effective_attachment_id(weapon_id: String, slot: String, def: WeaponDef = null) -> String:
	var cur := GameState.get_attachment(weapon_id, slot)
	if cur != "":
		return cur
	if slot == "optic":
		if def == null:
			def = WeaponDefs.by_id(weapon_id)
		if def != null:
			return _factory_optic_id(weapon_id, def)
		return GameState.effective_optic(weapon_id)
	return Items.default_attachment(slot)


## 槽位按钮上的短名。没配过时按原厂默认件显示（瞄具回退到该枪出厂镜，不再显示「—」）。
func _attachment_short_name(_loadout_key: String, weapon_id: String, slot: String, def: WeaponDef = null) -> String:
	var aid := _effective_attachment_id(weapon_id, slot, def)
	var short_name := String(ATTACH_SHORT.get(aid, ""))
	if short_name != "":
		return short_name
	return String(Items.attachment_in_slot(slot, aid).get("name", "—"))


## 该枪实际支持的原厂槽位：管式霰弹枪没有可拆弹匣；特殊武器整把锁定（调用方另判）。
func _factory_restore_slots(def: WeaponDef) -> Array[String]:
	var out: Array[String] = []
	for slot: String in Items.SLOTS:
		if slot == "mag" and def.shell_reload:
			continue
		out.append(slot)
	return out


func _factory_optic_id(weapon_id: String, def: WeaponDef) -> String:
	var optic := String(def.optic)
	if optic == "" or GameState.owned_attachment(optic) or optic.begins_with("iron"):
		return optic
	# 与 GameState.ensure_weapon_optic() 的兜底一致：出厂写着付费镜但未买断，实际回到对应机瞄。
	if weapon_id in ["pistol", "glock17", "m9", "m1911", "p320", "deagle"]:
		return "iron_pistol"
	if weapon_id in ["akm", "ak74", "rpk", "ak47", "ak74m", "ak12", "m4s90", "spas12"]:
		return "iron_ak"
	return "iron_ar"


func _factory_slot_id(weapon_id: String, def: WeaponDef, slot: String) -> String:
	if slot == "optic":
		return _factory_optic_id(weapon_id, def)
	return Items.default_attachment(slot)


## 槽位上是否装着非原厂件。mag 没配过时 get_attachment 返回 standard，必须按原厂默认值比对。
func _slot_is_custom(weapon_id: String, def: WeaponDef, slot: String) -> bool:
	var cur := GameState.get_attachment(weapon_id, slot)
	if cur == "":
		return false
	return cur != _factory_slot_id(weapon_id, def, slot)


## 还原原厂配件：只处理这把枪实际支持的原厂槽位，逐槽走 GameState.equip_attachment(..., "")，
## 付费旧件由其内部 _return_attachment_to_stock() 回库存；不改拥有权、不扣款、不白送未购买件。
func _on_restore_factory(slot_key: String, weapon_id: String) -> void:
	_attach_notice = ""
	_attach_notice_for = _notice_key(slot_key, weapon_id)
	if not SLOT_KEYS.has(slot_key) or String(_loadout_ids.get(slot_key, "")) != weapon_id:
		_attach_notice = "还原失败：这把枪不在当前出战位"
		_refresh_weapon_detail()
		return
	if not GameState.weapon_available(weapon_id):
		_attach_notice = "还原失败：未拥有或未解锁的枪不能改装"
		_refresh_weapon_detail()
		return
	var def := WeaponDefs.by_id(weapon_id)
	if def == null:
		_attach_notice = "还原失败：找不到枪械数据"
		_refresh_weapon_detail()
		return
	if WeaponDefs.is_special(weapon_id):
		_attach_notice = "还原失败：特殊武器配件已锁定"
		_refresh_weapon_detail()
		return
	var restored := 0
	var returned_to_stock := 0
	var failed: Array[String] = []
	for slot: String in _factory_restore_slots(def):
		if not _slot_is_custom(weapon_id, def, slot):
			continue
		var old_id := GameState.get_attachment(weapon_id, slot)
		var old_attach := Items.attachment(old_id)
		var refundable := not old_attach.is_empty() and int(old_attach.get("price", 0)) > 0 \
			and old_id != Items.default_attachment(String(old_attach.get("slot", slot)))
		if GameState.equip_attachment(weapon_id, slot, ""):
			restored += 1
			if refundable:
				returned_to_stock += 1
		else:
			failed.append(String(Items.SLOT_NAME.get(slot, slot)))
	if not failed.is_empty():
		_attach_notice = "还原失败：%s 无法卸下（已还原 %d 项）" % ["、".join(failed), restored]
	elif restored == 0:
		_attach_notice = "配件已是原厂配置"
	elif returned_to_stock > 0:
		_attach_notice = "已还原原厂配置（%d 项，%d 件付费加装件已回库存）" % [restored, returned_to_stock]
	else:
		_attach_notice = "已还原原厂配置（%d 项）" % restored
	_rebuild_content()


## 候选枪的配件槽为只读禁用态：占位回调，永不被触发。
func _on_locked_attach_press() -> void:
	pass


func _equip_failure_text(weapon_id: String, slot: String, aid: String) -> String:
	var attach := Items.attachment_in_slot(slot, aid)
	if attach.is_empty():
		return "装不上：没有这种配件"
	if WeaponDefs.is_special(weapon_id):
		return "装不上：特殊武器为固定配置，不可改装"
	if not GameState.owned_attachment(aid):
		return "装不上：「%s」尚未拥有，请到终端「军需处」购买" % String(attach.get("name", aid))
	if not Items.attachment_allowed(aid, weapon_id, slot):
		return "装不上：「%s」与这把枪不兼容" % String(attach.get("name", aid))
	return "装不上：「%s」" % String(attach.get("name", aid))


## ---------------- 小部件 ----------------

## 两行式的卡片按钮：文字排在内部 VBox 里，Button.text 只能单色单行，做不出层次。
## 打上 not_a_choice 标记：_polish_choice_groups 会按 modulate 猜选中项，
## 卡片自带配色，被它猜错就会整张刷成琥珀底。
func _card_button(min_height: float) -> Button:
	var button := Button.new()
	button.custom_minimum_size = Vector2(0, min_height)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.focus_mode = Control.FOCUS_NONE
	button.set_meta("not_a_choice", true)
	return button


func _card_box(button: Button, pad_x: int, pad_y: int) -> VBoxContainer:
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_theme_constant_override("margin_left", pad_x)
	margin.add_theme_constant_override("margin_right", pad_x)
	margin.add_theme_constant_override("margin_top", pad_y)
	margin.add_theme_constant_override("margin_bottom", pad_y)
	button.add_child(margin)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(box)
	return box


## clip 只给"会被父容器压缩"的标签用（枪名那类会横向撑满的）。
## 其余标签必须保留完整最小宽度：一旦 clip_text 打开，Label 的最小宽度会变成 0，
## HBox 的 EXPAND 兄弟就会把它们压成 0 宽，字直接消失（整备费、口径都栽在这上面）。
func _card_label(text: String, size: int, color: Color, clip: bool = false) -> Label:
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	if clip:
		label.clip_text = true
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	return label


func _style_card_state(button: Button, selected: bool) -> void:
	var border := TacticalUIScript.ACCENT if selected else TacticalUIScript.BORDER_SUBTLE
	var bg := Color(0.13, 0.12, 0.09, 1.0) if selected else TacticalUIScript.SURFACE_CARD
	button.add_theme_stylebox_override("normal",
		TacticalUIScript.make_box(bg, border, 0, 1, 10, 6))
	button.add_theme_stylebox_override("hover", TacticalUIScript.make_box(
		TacticalUIScript.SURFACE_HOVER,
		TacticalUIScript.ACCENT_HOVER if selected else TacticalUIScript.BORDER,
		0, 1, 10, 6))
	button.add_theme_stylebox_override("pressed", TacticalUIScript.make_box(
		Color(0.17, 0.15, 0.10, 1.0), TacticalUIScript.ACCENT_HOVER, 0, 1, 10, 6))
	button.add_theme_stylebox_override("disabled", TacticalUIScript.make_box(
		TacticalUIScript.SURFACE_DISABLED, TacticalUIScript.BORDER_SUBTLE, 0, 1, 10, 6))


## 点选型小按钮（弹种 / 弹匣 / 槽位 / 过滤器）。选中走琥珀描边，不反白。
func _chip(text: String, selected: bool, on_press: Callable, min_w: float = 0.0) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(min_w, 26)
	button.add_theme_font_size_override("font_size", 12)
	button.pressed.connect(on_press)
	TacticalUIScript.style_choice_button(button, selected)
	return button


func _row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return row


func _flow() -> HFlowContainer:
	var flow := HFlowContainer.new()
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 4)
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return flow


func _row_label(text: String) -> Label:
	var label := _card_label(text, 12, TacticalUIScript.TEXT_MUTED)
	label.custom_minimum_size = Vector2(44, 26)
	return label


func _detail_heading(text: String) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 3)
	box.add_child(_card_label(text, 13, TacticalUIScript.ACCENT))
	box.add_child(TacticalUIScript.hline())
	return box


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
		button.custom_minimum_size = Vector2(GRID_BTN_WIDTH, 26)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var gate := GameState.tree_gate("carrier", id)
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　未购买"
		button.text = "%s%s\n最多 %d 块" % [
			String(carrier.get("name", id)), suffix, plate_count]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.62)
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
			var button := Button.new()
			button.custom_minimum_size = Vector2(GRID_BTN_WIDTH, 40)
			button.add_theme_font_size_override("font_size", 12)
			button.clip_text = true
			var suffix := ""
			if not bool(gate["ok"]):
				suffix = "　需解锁"
			elif not owned:
				suffix = "　未购买"
			var hp_cap := int(round(Items.plate_max_hp(mid, lv)))
			# 四个数字 + 名字挤在一行必然被截断。拆成两行：第一行是型号，
			# 第二行是挡弹/耐久，锁定状态接在第二行末尾。
			button.text = "%s %s%s\n挡 %d%%　耐 %d" % [
				String(material.get("name", mid)), String(level_def.get("name", lv)),
				suffix, block_pct, hp_cap]
			button.disabled = not available
			var selected := mid == material_id and lv == level
			button.modulate = Color(1, 1, 1) if selected else Color(0.72, 0.72, 0.72)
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

	# ---- 总览：挡弹率 / 全套负重 / 走·冲刺·耐力 ----
	var summary_pct := int(round(Items.plate_block(material_id, level) * 100.0))
	var used := lo.plate_parts.size()
	parent.add_child(_small_label(
		"已装 %d / %d 块 ｜ 单块挡弹 %d%%" % [used, GameState.max_plates(), summary_pct]))
	parent.add_child(_small_label(
		"总负重 %.1fkg（枪 %.1f + 防弹衣 %.1f + 插板 %.1f）" % [
			lo.total_weight(), lo.weapon_weight(),
			float(Items.armor_carrier(lo.carrier_id).get("weight", 0.0)),
			float(used) * float(Items.plate_material(material_id).get("weight", 0.0))]))
	parent.add_child(_small_label(
		"走路 ×%.2f ｜ 冲刺 ×%.2f ｜ 体力上限 ×%.2f" % [
			lo.armor_penalty(), lo.sprint_penalty(), lo.stamina_cap_mult()]))
	parent.add_child(_small_label(
		"冲刺体力消耗 ×%.2f ｜ 体力回复 ×%.2f ｜ 负重走路 -%.1f/秒" % [
			lo.stamina_drain_mult(), lo.stamina_regen_mult(), lo.walk_drain_per_sec()]))
	parent.add_child(_small_label("人机功效 ×%.2f" % lo.ergo_mult()))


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
	name_label.add_theme_color_override("font_color", Color(0.84, 0.84, 0.84))
	row.add_child(name_label)

	var minus := Button.new()
	minus.text = "−"
	minus.set_meta("not_a_choice", true)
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
		Color(1, 1, 1) if count > 0 else Color(0.55, 0.55, 0.55))
	row.add_child(count_label)

	var plus := Button.new()
	plus.text = "+"
	plus.set_meta("not_a_choice", true)
	plus.custom_minimum_size = Vector2(26, 22)
	plus.add_theme_font_size_override("font_size", 13)
	plus.disabled = count >= cap
	plus.pressed.connect(_on_plate_part_delta.bind(part, 1))
	row.add_child(plus)

	var detail := Label.new()
	detail.add_theme_font_size_override("font_size", 12)
	detail.add_theme_color_override("font_color", Color(0.68, 0.68, 0.68))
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
	total.add_theme_color_override("font_color", Color(0.68, 0.68, 0.68))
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
		button.custom_minimum_size = Vector2(GRID_BTN_WIDTH, 40)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var gate := GameState.tree_gate("helmet", GameState.gear_unlock_target(id))
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　未购买"
		button.text = "%s%s\n防护 %d%%" % [
			String(helmet.get("name", id)), suffix, int(round(block * 100.0))]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.62)
		button.pressed.connect(_on_helmet.bind(id))
		grid.add_child(button)
	parent.add_child(grid)


## 面罩：装在头盔前面，按等级挡脸；受击会出现裂痕。
func _build_mask_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("头盔面罩"))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 4)
	var current := GameState.player_loadout.mask_id
	for mask: Dictionary in Items.masks():
		var id := String(mask.get("id", ""))
		var block := float(mask.get("block", 0.0))
		var button := Button.new()
		button.custom_minimum_size = Vector2(GRID_BTN_WIDTH_3, 40)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var gate := GameState.tree_gate("mask", id)
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　未购买"
		button.text = "%s%s\n挡脸 %d%%" % [
			String(mask.get("name", id)), suffix, int(round(block * 100.0))]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.62)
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
		var button := Button.new()
		button.custom_minimum_size = Vector2(GRID_BTN_WIDTH_3, 40)
		button.add_theme_font_size_override("font_size", 12)
		button.clip_text = true
		var gate := GameState.tree_gate("headset", id)
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　未购买"
		button.text = "%s%s\n耳鸣 %d%%" % [
			String(headset.get("name", id)), suffix, int(round(mult * 100.0))]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.62)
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
		var gate := GameState.tree_gate("rig", id)
		var owned := GameState.gear_owned(id)
		var available := bool(gate["ok"]) and owned
		var suffix := ""
		if not bool(gate["ok"]):
			suffix = "　需解锁"
		elif not owned:
			suffix = "　未购买"
		var button := Button.new()
		button.custom_minimum_size = Vector2(210, 40)
		button.add_theme_font_size_override("font_size", 12)
		button.text = "%s%s\n%d 弹夹" % [String(rig.get("name", id)), suffix, mag_slots]
		button.disabled = not available
		button.modulate = Color(1, 1, 1) if id == current else Color(0.62, 0.62, 0.62)
		button.pressed.connect(_on_rig.bind(id))
		row.add_child(button)
	parent.add_child(row)


## 投掷物：三种各带几枚，总量上限由胸挂决定，部署时按选择覆盖库存。
func _build_throwable_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("投掷物"))
	# 暗区式网格：拖进合法格子＝携带；下面的 ± 行仍保留作逐件微调。
	_build_grid_board(parent)
	var cap := GameState.max_throwables()
	var total := _throwable_total()
	parent.add_child(_small_label("已带 %d / %d" % [total, cap]))
	for id: String in GameState.THROWABLE_IDS:
		var count := int(GameState.deployed_throwables.get(id, 0))
		var available := GameState.throwable_available(id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		var state_text := "" if available else "　未购买"
		var label := _small_label("%s ×%d　$%d/枚%s" % [
			String(GameState.THROWABLE_NAMES.get(id, id)), count,
			GameState.throwable_price_of(id), state_text])
		label.custom_minimum_size = Vector2(300, 0)
		row.add_child(label)

		var minus := Button.new()
		minus.text = "−"
		minus.set_meta("not_a_choice", true)
		minus.custom_minimum_size = Vector2(30, 24)
		minus.disabled = count <= 0
		minus.pressed.connect(_on_throwable_delta.bind(id, -1))
		row.add_child(minus)

		var plus := Button.new()
		plus.text = "+"
		plus.set_meta("not_a_choice", true)
		plus.custom_minimum_size = Vector2(30, 24)
		plus.disabled = total >= cap or not available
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


## 手持道具：每局只能带 1 件。锁住的按钮灰掉但仍可点，点了只提示需要解锁。
func _build_equipment_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("手持道具"))
	var grid := GridContainer.new()
	grid.columns = DEVICE_COLUMNS
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 4)
	grid.add_child(_gear_none_button("equipment"))
	for entry: Dictionary in GearDefs.equipment():
		grid.add_child(_gear_pick_button(entry, "equipment"))
	parent.add_child(grid)
	if _gear_hint != "" and _gear_hint_kind == "equipment":
		parent.add_child(_small_label(_gear_hint))


## 部署物：按种类各自带固定数量（地雷 1 / 铁丝网 3 / 摄像头 2），不互斥。
func _build_deployable_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("部署物"))
	var grid := GridContainer.new()
	grid.columns = DEVICE_COLUMNS
	grid.add_theme_constant_override("h_separation", 8)
	grid.add_theme_constant_override("v_separation", 4)
	grid.add_child(_gear_none_button("deployable"))
	for entry: Dictionary in GearDefs.deployables():
		grid.add_child(_gear_pick_button(entry, "deployable"))
	parent.add_child(grid)
	if _gear_hint != "" and _gear_hint_kind == "deployable":
		parent.add_child(_small_label(_gear_hint))


## "不带"：手持道具清空装备槽，部署物整类不带（省负重）。
func _gear_none_button(kind: String) -> Button:
	var carried := false
	var label := "不带道具"
	if kind == "equipment":
		carried = GameState.equipped_equipment == ""
	else:
		label = "不带部署物"
		carried = GameState.carried_deployables.is_empty()
	var button := Button.new()
	button.custom_minimum_size = Vector2(GRID_BTN_WIDTH, 40)
	button.add_theme_font_size_override("font_size", 12)
	button.text = "%s\n%s" % [label, "已选" if carried else ""]
	button.modulate = Color(1, 1, 1) if carried else Color(0.68, 0.68, 0.68)
	if carried:
		TacticalUIScript.style_choice_button(button, true)
	button.pressed.connect(_on_gear_carry_none.bind(kind))
	return button


func _on_gear_carry_none(kind: String) -> void:
	_gear_hint = ""
	_gear_hint_kind = kind
	if kind == "equipment":
		GameState.equipped_equipment = ""
	else:
		GameState.carried_deployables.clear()
		GameState.carry_deployables = false
		GameState.equipped_deployable = ""
	GameState.sync_carried_gear()
	_rebuild_content()


## 一格 = 两行：名称 + 价格/状态。选中/已带的那件反白，其余压暗。
func _gear_pick_button(entry: Dictionary, kind: String) -> Button:
	var id := String(entry.get("id", ""))
	var unlocked: bool = GameState.gear_unlocked(id)
	var owned: bool = GameState.gear_owned(id)
	var carried := false
	var state_text := "已购"
	if kind == "equipment":
		carried = GameState.equipped_equipment == id
		if not unlocked:
			state_text = "需解锁"
		elif not owned:
			state_text = "需到军需处购买" if _armory_mode else "$%s 可购买" % _money(GameState.gear_price(id))
		elif carried:
			state_text = "已佩戴"
		else:
			state_text = ""
	elif not unlocked or not owned:
		if not unlocked:
			state_text = "需解锁"
		else:
			state_text = "需到军需处购买" if _armory_mode else "$%s 可购买" % _money(GameState.gear_price(id))
	elif not GameState.carried_deployables.has(id):
		state_text = "不带"
	else:
		# 带上就按上限带满；第二行只给件数与已放数。
		var cap := GearDefs.max_per_round(id)
		var placed := DeployField.count_of(id, "player")
		carried = true
		state_text = "×%d　已放 %d" % [cap, placed]
	var button := Button.new()
	button.custom_minimum_size = Vector2(GRID_BTN_WIDTH, 40)
	button.add_theme_font_size_override("font_size", 12)
	button.clip_text = true
	button.text = "%s\n%s" % [String(entry.get("name", id)), state_text]
	# 锁住的不 disable 到点不动：灰掉但保留点击，点了只在区块末尾写一行提示。
	button.modulate = Color(1, 1, 1) if carried else Color(0.68, 0.68, 0.68)
	if carried:
		TacticalUIScript.style_choice_button(button, true)
	button.pressed.connect(_on_gear_pick.bind(kind, id))
	return button


## 点击一格：未解锁只提示；已解锁未买断先买断；已买断则设为本局携带 / 默认类型。
func _on_gear_pick(kind: String, id: String) -> void:
	_gear_hint = ""
	_gear_hint_kind = kind
	var item_name := GameState.gear_label(id)
	if not GameState.gear_unlocked(id):
		_gear_hint = "需要解锁：%s" % item_name
		_rebuild_content()
		return
	if not GameState.gear_owned(id):
		if _armory_mode:
			# 军火库只做装配：未买断件不在基地里成交，避免绕过终端军需处。
			_gear_hint = "%s 尚未拥有：%s" % [item_name, ARMORY_NO_PURCHASE_HINT]
			_rebuild_content()
			return
		if not GameState.buy_gear(id):
			_gear_hint = "资金不足：%s $%s" % [item_name, _money(GameState.gear_price(id))]
			_rebuild_content()
			return
		GameState.sync_carried_gear()
		_gear_hint = "已购买：%s" % item_name
		_rebuild_content()
		return
	if kind == "equipment":
		GameState.equipped_equipment = id
		GameState.sync_carried_gear()
		_gear_hint = "已携带：%s" % item_name
	else:
		# 部署物按种类逐类点选：点一下带上（按上限带满），再点一下取消。
		var now_carried := GameState.toggle_carried_deployable(id)
		_gear_hint = "已带：%s" % item_name if now_carried else ""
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
		button.modulate = Color(1, 1, 1) if carried else Color(0.68, 0.68, 0.68)
		button.pressed.connect(_on_toggle_carried_optic.bind(aid))
		grid.add_child(button)
	if shown > 0:
		parent.add_child(grid)


func _on_toggle_carried_optic(aid: String) -> void:
	if GameState.carried_optics.has(aid):
		GameState.uncarry_optic(aid)
	else:
		GameState.carry_optic(aid)
	_rebuild_content()


## 医疗物资：四种消耗品各带几件，上限取 Items.CONSUMABLES 的 stack_max。
## 和投掷物一样只改 GameState.deployed_medical，部署时才覆盖库存。
func _build_medical_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("医疗物资"))
	# 暗区式网格：和投掷物共用同一盘（枪位卡也在），这里拖出去＝这一件不携带。
	_build_grid_board(parent)
	parent.add_child(_small_label("携带 %d / %d" % [
		GameState.medical_carry_used(), GameState.max_medical_carry()]))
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
		var label := _small_label("%s ×%d　$%d/个%s" % [
			String(Items.consumable(id).get("name", id)), count,
			GameState.medical_price_of(id), state_text])
		label.custom_minimum_size = Vector2(300, 0)
		row.add_child(label)

		var minus := Button.new()
		minus.text = "−"
		minus.set_meta("not_a_choice", true)
		minus.custom_minimum_size = Vector2(30, 24)
		minus.disabled = count <= 0
		minus.pressed.connect(_on_medical_delta.bind(id, -1))
		row.add_child(minus)

		var plus := Button.new()
		plus.text = "+"
		plus.set_meta("not_a_choice", true)
		plus.custom_minimum_size = Vector2(30, 24)
		plus.disabled = count >= GameState.medical_stack_max(id) or not available \
				or not GameState.can_take_medical(id)
		plus.pressed.connect(_on_medical_delta.bind(id, 1))
		row.add_child(plus)
		parent.add_child(row)


func _on_medical_delta(id: String, delta: int) -> void:
	if delta > 0 and not GameState.medical_available(id):
		return
	GameState.set_medical_count(id, int(GameState.deployed_medical.get(id, 0)) + delta)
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


## 支援标记弹：买断解锁（跟光学设备同一套）。所有弹种共用一份携带数，上限读胸挂。
## 不写整备费：它是设备不是消耗品，死一次不该再花一遍钱。
func _build_support_marker_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("支援标记弹"))
	GameState.clamp_support_carry()
	for raw_id in GameState.SUPPORT_PRICES.keys():
		var id := String(raw_id)
		var owned := GameState.support_owned(id)
		var ready := GameState.support_available(id)
		var gate := GameState.tree_gate("support", id)
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var button := Button.new()
		button.custom_minimum_size = Vector2(300, 26)
		button.add_theme_font_size_override("font_size", 12)
		var price := GameState.support_price(id)
		# 这里只显示状态：买断在「购买」页完成，避免两处都能扣钱。
		# 已买断但升级树没点（老存档）同样算未解锁——不然又能白拿。
		var state_text := "可携带" if ready else "需解锁"
		if not ready and bool(gate["ok"]) and not owned:
			state_text = "$%s 未购买" % _money(price)
		button.text = "%s　%s" % [GameState.support_name(id), state_text]
		button.disabled = true
		row.add_child(button)
		# 每个弹种单独一类、单独调数量；总量仍是一个共用的数，由胸挂决定上限。
		row.add_child(_support_step_button(id, -1, ready))
		var count_label := Label.new()
		var count := GameState.support_carry_count(id)
		count_label.text = "×%d" % count
		count_label.custom_minimum_size = Vector2(34, 24)
		count_label.add_theme_font_size_override("font_size", 12)
		count_label.add_theme_color_override("font_color",
				TacticalUIScript.TEXT_PRIMARY if count > 0 else TacticalUIScript.TEXT_FAINT)
		count_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		count_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(count_label)
		row.add_child(_support_step_button(id, 1, ready))
		parent.add_child(row)
	# 总量只做展示：所有弹种共用这一个数，上限读胸挂（左右 ± 在各弹种行上）。
	var carry_row := HBoxContainer.new()
	carry_row.add_theme_constant_override("separation", 6)
	var carry_label := Label.new()
	carry_label.text = "携带 %d / %d 枚" % [GameState.support_carry_total(), GameState.support_carry_limit()]
	carry_label.custom_minimum_size = Vector2(220, 26)
	carry_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	carry_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	carry_label.add_theme_font_size_override("font_size", 13)
	carry_row.add_child(carry_label)
	parent.add_child(carry_row)
	var pct := int(round(GameState.support_carry_load_mult() * 100.0))
	parent.add_child(_small_label("移速 %d%%　体力回复 %d%%　体力上限 %d%%" % [pct, pct, pct]))


## 单个弹种的 +/−：配额的"共用"由 GameState 统一管，这里只转成一次 bump。
func _support_step_button(id: String, delta: int, ready: bool) -> Button:
	var btn := Button.new()
	btn.text = "−" if delta < 0 else "+"
	btn.set_meta("not_a_choice", true)
	btn.custom_minimum_size = Vector2(30, 26)
	var blocked := not ready
	if delta < 0:
		blocked = blocked or GameState.support_carry_count(id) <= 0
	else:
		blocked = blocked or GameState.support_carry_total() >= GameState.support_carry_limit()
	btn.disabled = blocked
	btn.pressed.connect(_on_support_step.bind(id, delta))
	return btn


func _on_support_step(id: String, delta: int) -> void:
	if GameState.bump_support_carry(id, delta):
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
				else "$%s 未购买" % _money(GameState.device_price(id))))
		button.text = "%s　%s" % [GameState.device_name(id), state_text]
		button.disabled = equipped or not owned
		# 光学设备不做"选中反色"：它们不是二选一的选项按钮组，
		# 交给 `_polish_choice_groups` 会把第一个描成琥珀，所以标成非选项跳过。
		button.set_meta("not_a_choice", true)
		button.pressed.connect(_on_select_device.bind(id))
		grid.add_child(button)
	parent.add_child(grid)
	var none_button := Button.new()
	none_button.custom_minimum_size = Vector2(300, 24)
	none_button.add_theme_font_size_override("font_size", 12)
	none_button.text = "不佩戴光学设备"
	none_button.disabled = GameState.equipped_device == ""
	none_button.set_meta("not_a_choice", true)
	none_button.pressed.connect(_on_select_device.bind(""))
	parent.add_child(none_button)


func _on_select_device(id: String) -> void:
	if id != "" and not GameState.device_owned(id):
		return
	GameState.set_equipped_device(id)
	_rebuild_content()


## 记录子页：哪件东西什么时候买过、单价多少。价格变动一节只列真变过的商品。
func _build_ledger_section(parent: VBoxContainer) -> void:
	var buys: Array = ShopLedgerScript.recent_buys(60)
	parent.add_child(_section_label("支出总计"))
	parent.add_child(_small_label("累计 $%d　·　最近 %d 笔成交" % [
		ShopLedgerScript.total_spent(), buys.size()]))

	var changed: Array = _ledger_changed_prices()
	parent.add_child(_section_label("单价变动"))
	if changed.is_empty():
		parent.add_child(_small_label("没有变过价的东西。"))
	else:
		for row: Dictionary in changed:
			parent.add_child(_small_label("%s　%s → %s　共 %d 笔" % [
				String(row["name"]), _ledger_money(int(row["prev"])), _ledger_money(int(row["now"])),
				int(row["count"])]))

	parent.add_child(_section_label("最近补货"))
	if buys.is_empty():
		parent.add_child(_small_label("还没有成交记录。"))
		return
	var grid := GridContainer.new()
	grid.columns = 5
	grid.add_theme_constant_override("h_separation", 14)
	grid.add_theme_constant_override("v_separation", 3)
	for head: String in ["时间", "名称", "件数", "单价", "合计"]:
		grid.add_child(_ledger_cell(head, 13, true))
	for raw: Variant in buys:
		var row: Dictionary = raw
		grid.add_child(_ledger_cell(_ledger_time(int(row.get("ts", 0))), 12, false))
		grid.add_child(_ledger_cell(String(row.get("name", row.get("id", ""))), 12, false))
		grid.add_child(_ledger_cell("×%d" % int(row.get("qty", 1)), 12, false))
		grid.add_child(_ledger_cell(_ledger_money(int(row.get("unit", 0))), 12, false))
		grid.add_child(_ledger_cell(_ledger_money(int(row.get("total", 0))), 12, false))
	parent.add_child(grid)


func _ledger_cell(text: String, size: int, head: bool) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_font_size_override("font_size", size)
	lbl.add_theme_color_override("font_color",
			Color(0.62, 0.66, 0.7) if head else Color(0.86, 0.88, 0.9))
	return lbl


func _ledger_money(value: int) -> String:
	return "$%s" % String.num(value, 0)


## 时间戳只显示月/日 时:分，账本不关心秒。
func _ledger_time(ts: int) -> String:
	if ts <= 0:
		return "—"
	var d := Time.get_datetime_dict_from_unix_time(ts)
	return "%02d/%02d %02d:%02d" % [int(d["month"]), int(d["day"]), int(d["hour"]), int(d["minute"])]


## 同一件东西买过两种及以上单价才算变过价，取最近一笔为现价。
func _ledger_changed_prices() -> Array:
	var names: Dictionary = {}
	var order: Array = []
	for raw: Variant in ShopLedgerScript.recent_buys(200):
		var row: Dictionary = raw
		var key := "%s:%s" % [String(row.get("kind", "")), String(row.get("id", ""))]
		if not names.has(key):
			names[key] = {"name": String(row.get("name", "")), "prices": []}
			order.append(key)
		var slot: Dictionary = names[key]
		var unit := int(row.get("unit", 0))
		var seen: Array = slot["prices"]
		if not unit in seen:
			seen.append(unit)
	var out: Array = []
	for key: String in order:
		var slot: Dictionary = names[key]
		var prices: Array = slot["prices"]
		if prices.size() < 2:
			continue
		out.append({"name": slot["name"], "prev": int(prices[prices.size() - 2]),
			"now": int(prices[prices.size() - 1]), "count": prices.size()})
	return out


## 购买页：所有买断商品集中在这里，成交前必须过确认弹窗。
## 装备页与武器页只负责「装配」，不承担付款，避免误触直接扣钱。
## 购买页按二级菜单分组：一次只列出「光学设备 / 支援标记弹 / 武器配件」其中一类，
## 三类商品的价格与已拥有状态各自独立，混在一页会让玩家重复滚动。
func _build_purchase_tab(parent: VBoxContainer, group := "devices") -> void:
	# 军火库零购买：即使被脚本直接调用，也不生成任何购买行 / 确认入口。
	if _armory_mode:
		parent.add_child(_small_label(ARMORY_NO_PURCHASE_HINT))
		return
	if _purchase_hint != "":
		parent.add_child(_small_label(_purchase_hint))

	match group:
		"ledger":
			_build_ledger_section(parent)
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
					"%s（单件 $%d）" % [String(Items.consumable(id).get("name", id)),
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
			parent.add_child(_section_label("插板"))
			_gear_purchase_grid(parent, _gear_ids_of("plate"))
			parent.add_child(_section_label("头盔"))
			_gear_purchase_grid(parent, _gear_ids_of("helmet"))
			parent.add_child(_section_label("头盔面罩"))
			_gear_purchase_grid(parent, _gear_ids_of("mask"))
			parent.add_child(_section_label("战术耳机"))
			_gear_purchase_grid(parent, _gear_ids_of("headset"))
			parent.add_child(_section_label("胸挂"))
			_gear_purchase_grid(parent, _gear_ids_of("rig"))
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
					var agate := GameState.tree_gate("attachment", aid)
					grid.add_child(_purchase_row(String(entry["name"]), int(entry["price"]),
						GameState.owned_attachment(aid), _purchase_attachment.bind(aid),
						bool(agate["ok"]), String(agate["text"])))
				parent.add_child(grid)
		"extras":
			parent.add_child(_section_label("手持道具"))
			for item_id: String in GearDefs.equipment_ids():
				parent.add_child(_purchase_gear_row(item_id))
			parent.add_child(_section_label("部署物"))
			for item_id: String in GearDefs.deployable_ids():
				parent.add_child(_purchase_gear_row(item_id))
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
	var price_label := _small_label("$%s" % _money(price))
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
	if not owned and unlocked:
		buy.pressed.connect(action)
	if not owned and not unlocked and lock_text != "":
		buy.tooltip_text = lock_text
		name_label.tooltip_text = lock_text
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


## 购买页里道具/部署物的一行：名称 + 价格 + 购买/已拥有/需解锁。
## 购买只买断一次，携带件数由 GameState.sync_carried_gear() 按上限自动给，
## 所以这里没有 ± 控件——数量是解锁结果，不是可调项。
func _purchase_gear_row(item_id: String) -> HBoxContainer:
	var gate := GameState.tree_gate(GameState.gear_kind(item_id),
		GameState.gear_unlock_target(item_id))
	return _purchase_row(GameState.gear_label(item_id), GearDefs.price(item_id),
		GameState.gear_owned(item_id), _purchase_gear.bind(item_id),
		bool(gate["ok"]), String(gate["text"]))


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
	# 军火库零购买硬闸：不弹确认层、不扣款、不写任何购买状态。
	if _armory_mode:
		_purchase_hint = ARMORY_NO_PURCHASE_HINT
		return
	_purchase_hint = ""
	# 配件同样受升级树门禁约束：没点亮对应节点，连确认弹窗都不弹。
	if category == "attachment":
		var agate := GameState.tree_gate("attachment", id)
		if not bool(agate["ok"]):
			_purchase_hint = String(agate["text"])
			_rebuild_content()
			return
	if GameState.economy_enabled and not GameState.can_afford(price):
		_purchase_hint = "资金不足：%s 需要 $%s，当前 $%s" % [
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
	words.text = "花费 $%s 购买「%s」？" % [_money(price), item_name]
	words.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	words.add_theme_font_size_override("font_size", 15)
	box.add_child(words)
	box.add_child(_small_label("当前资金 $%s　→　购买后 $%s" % [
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
	# 军火库零购买硬闸：即使直接调用确认回调也不成交（普通部署台不受影响）。
	if _armory_mode:
		_close_confirm()
		_purchase_hint = ARMORY_NO_PURCHASE_HINT
		return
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
			if bool(GameState.tree_gate("attachment", id)["ok"]):
				ok = GameState.buy_item(id)
			else:
				_purchase_hint = "需要先在升级树解锁：%s" % item_name
				_rebuild_content()
				return
		"gear":
			ok = GameState.buy_gear(id)
	if ok:
		_purchase_hint = "已购买 %s（$%s）" % [item_name, _money(price)]
		Sfx.play("switch", -8.0, 1.1)
	else:
		_purchase_hint = "购买失败：资金不足（%s）" % item_name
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
	_preset_name_edit.placeholder_text = ""
	_preset_name_edit.text = _preset_name_text
	_preset_name_edit.max_length = 24
	_preset_name_edit.custom_minimum_size = Vector2(360, 30)
	_preset_name_edit.text_changed.connect(_on_preset_name_changed)
	row.add_child(_preset_name_edit)

	var save_button := Button.new()
	save_button.text = "保存当前配装"
	save_button.custom_minimum_size = Vector2(180, 30)
	# 动作按钮不是选项：不参与选项组高亮，否则会被当成"当前选中项"。
	save_button.set_meta("not_a_choice", true)
	save_button.pressed.connect(_on_save_preset)
	row.add_child(save_button)
	parent.add_child(row)

	var names := GameState.list_loadout_presets()
	# 分成"自己存的"和"模组导入的"两组：模组配装收进可折叠的文件夹，默认收起，
	# 一次导入十几套也不会把配装页挤爆，自己存的那几套永远在上面。
	var own_names: Array[String] = []
	var mod_names: Array[String] = []
	for preset_name: String in names:
		if GameState.preset_origin(preset_name) == "mod":
			mod_names.append(preset_name)
		else:
			own_names.append(preset_name)

	if own_names.is_empty() and mod_names.is_empty():
		parent.add_child(_small_label("还没有保存过配装。"))
	else:
		# 2 列排列：名字 + 读取 / 保存 / 重命名 / 删除，四个按钮一行放得下。
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 10)
		grid.add_theme_constant_override("v_separation", 6)
		for preset_name: String in own_names:
			grid.add_child(_preset_card(preset_name))
		parent.add_child(grid)

	if not mod_names.is_empty():
		var folder := Button.new()
		folder.text = "%s 模组配装（%d）" % ["▾" if _mod_presets_open else "▸", mod_names.size()]
		folder.alignment = HORIZONTAL_ALIGNMENT_LEFT
		folder.custom_minimum_size = Vector2(0, 30)
		folder.set_meta("not_a_choice", true)
		folder.pressed.connect(_toggle_mod_presets)
		parent.add_child(folder)
		if _mod_presets_open:
			var mod_grid := GridContainer.new()
			mod_grid.columns = 2
			mod_grid.add_theme_constant_override("h_separation", 10)
			mod_grid.add_theme_constant_override("v_separation", 6)
			for preset_name: String in mod_names:
				mod_grid.add_child(_preset_card(preset_name))
			parent.add_child(mod_grid)

	if _preset_hint != "":
		parent.add_child(_small_label(_preset_hint))


func _toggle_mod_presets() -> void:
	_mod_presets_open = not _mod_presets_open
	_rebuild_content()


## 单套配装一行：名字 + 来源标记 + 读取 / 保存 / 重命名 / 删除。
## 内置配装写死在代码里，只给"读取"（删了也会回来，所以不给覆盖和删除）。
func _preset_card(preset_name: String) -> Control:
	var card := HBoxContainer.new()
	card.add_theme_constant_override("separation", 4)
	var name_label := Label.new()
	name_label.text = preset_name
	name_label.custom_minimum_size = Vector2(220, 28)
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	card.add_child(name_label)

	var builtin := GameState.is_builtin_preset(preset_name)
	var tag_text := "内置" if builtin else ("模组" if GameState.preset_origin(preset_name) == "mod" else "")
	if tag_text != "":
		var tag := Label.new()
		tag.text = tag_text
		tag.add_theme_font_size_override("font_size", 11)
		tag.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
		tag.custom_minimum_size = Vector2(40, 28)
		tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		card.add_child(tag)

	var load_button := Button.new()
	load_button.text = "读取"
	load_button.custom_minimum_size = Vector2(64, 28)
	load_button.set_meta("not_a_choice", true)
	load_button.pressed.connect(_on_load_preset.bind(preset_name))
	card.add_child(load_button)
	if builtin:
		return card

	# 卡片上直接"保存"= 用当前配装覆盖这一套，方便随时把改动写回去。
	var overwrite_button := Button.new()
	overwrite_button.text = "保存"
	overwrite_button.custom_minimum_size = Vector2(64, 28)
	overwrite_button.set_meta("not_a_choice", true)
	overwrite_button.pressed.connect(_request_save_preset.bind(preset_name))
	card.add_child(overwrite_button)

	var rename_button := Button.new()
	rename_button.text = "重命名"
	rename_button.custom_minimum_size = Vector2(76, 28)
	rename_button.set_meta("not_a_choice", true)
	rename_button.pressed.connect(_open_rename_dialog.bind(preset_name))
	card.add_child(rename_button)

	var delete_button := Button.new()
	delete_button.text = "删除"
	delete_button.custom_minimum_size = Vector2(64, 28)
	delete_button.set_meta("not_a_choice", true)
	delete_button.pressed.connect(_on_delete_preset.bind(preset_name))
	card.add_child(delete_button)
	return card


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
	# 预设是自己存的，可能带这个对局模式不允许的东西，读进来立刻裁掉。
	GameState.prune_loadout_to_match_rules()
	_sanitize_loadout_for_rules()
	_sync_deployed_weapons()
	_preset_hint = "已读取「%s」" % preset_name
	_rebuild_content()


func _on_delete_preset(preset_name: String) -> void:
	var ok := GameState.delete_loadout_preset(preset_name)
	_preset_hint = "已删除「%s」" % preset_name if ok else "删除失败"
	_rebuild_content()


## ================================================================ 右侧当前配装总览
## 常驻在所有分页右侧：任何时候都能看见"这一趟带什么、花多少钱"。
## 之前只有底部一行"本次整备费 $1,210"，玩家完全看不出钱花在哪、
## 也记不住三把枪各装了什么镜、带了几个弹匣。

## 重建右侧总览。任何会改动配装的操作都会调 _rebuild_content()，
## 这里挂在它末尾，保证总览和选项永远是同一份数据。
## 当前难度：最高档写「最高难度」，否则把上限也写出来，免得玩家不知道还有更高档。
func _difficulty_summary_text() -> String:
	var labels: Array = GameState.DIFFICULTY_LABELS
	var top := String(labels[labels.size() - 1]) if not labels.is_empty() else ""
	if int(GameState.difficulty) >= labels.size() - 1:
		return "%s（最高难度）" % GameState.difficulty_label()
	return "%s（最高：%s）" % [GameState.difficulty_label(), top]


## 合同派系 id：优先 career_plan 写入的 faction_id；旧行没写时按 slot/kind 同规则推出。
func _contract_faction_id(row: Dictionary) -> String:
	var fid := String(row.get("faction_id", ""))
	if fid != "":
		return fid
	var slot := int(row.get("slot", 0))
	if String(row.get("kind", "")) == "boss":
		return "shadow_final" if slot >= int(CareerContractsScript.CONTRACT_TOTAL) else "boss_squad"
	var act := clampi(int(CareerContractsScript.act_of(slot)), 0, GameState.CAREER_ACT_FACTIONS.size() - 1)
	return String(GameState.CAREER_ACT_FACTIONS[act])


## 当前生涯合同的派系显示：接单后读 career_contract，已排单待部署时读下一张。
func _career_faction_summary() -> String:
	var row: Dictionary = {}
	if not GameState.career_contract.is_empty():
		row = GameState.career_contract
	elif bool(GameState.career_pending):
		row = GameState.career.peek_contract()
	if row.is_empty():
		return ""
	var fid := _contract_faction_id(row)
	if fid == "":
		return ""
	var label := String(Factions.label(fid))
	return fid if label == fid else "%s（%s）" % [label, fid]


## 总览最上面的两行：当前难度、当前合同派系（有合同时才显示）。
func _summary_top_rows() -> Array:
	var rows: Array = [["当前难度", _difficulty_summary_text()]]
	var faction_text_value := _career_faction_summary()
	if faction_text_value != "":
		rows.append(["合同派系", faction_text_value])
	return rows


func _rebuild_summary() -> void:
	if _summary_box == null:
		return
	var prev_scroll: int = _summary_scroll.scroll_vertical if _summary_scroll != null else 0
	for child in _summary_box.get_children():
		_summary_box.remove_child(child)
		child.queue_free()

	var title := Label.new()
	title.text = "当前配装"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_summary_box.add_child(title)

	for entry in _summary_top_rows():
		_summary_box.add_child(_summary_kv(String(entry[0]), String(entry[1])))

	_summary_box.add_child(_summary_heading("武器"))
	for slot_key: String in SLOT_KEYS:
		_summary_box.add_child(_summary_weapon_card(slot_key))

	_summary_box.add_child(_summary_heading("防护"))
	_summary_box.add_child(_summary_kv("防弹衣", _summary_carrier_text()))
	_summary_box.add_child(_summary_kv("头盔", String(Items.helmet_def(
		GameState.player_loadout.helmet_id).get("name", "无"))))
	_summary_box.add_child(_summary_kv("面罩 / 耳机", "%s / %s" % [
		String(Items.mask_def(GameState.player_loadout.mask_id).get("name", "无")),
		String(Items.headset_def(GameState.player_loadout.headset_id).get("name", "无"))]))
	_summary_box.add_child(_summary_kv("胸挂", "%s（%d 匣）" % [
		String(Items.rig(GameState.player_loadout.rig_id).get("name", "无")),
		GameState.max_magazines()]))

	_summary_box.add_child(_summary_heading("物资"))
	_summary_box.add_child(_summary_kv("投掷物", _summary_throwable_text()))
	_summary_box.add_child(_summary_kv("医疗", _summary_medical_text()))
	if GameState.equipped_device != "":
		_summary_box.add_child(_summary_kv("光学设备",
			GameState.device_name(GameState.equipped_device)))
	if GameState.support_carry_total() > 0:
		_summary_box.add_child(_summary_kv("支援标记弹",
			"×%d" % GameState.support_carry_total()))
	if not GameState.carried_optics.is_empty():
		_summary_box.add_child(_summary_kv("备用瞄具", "×%d" % GameState.carried_optics.size()))

	_summary_box.add_child(_summary_heading("机动"))
	var lo := GameState.player_loadout
	_summary_box.add_child(_summary_kv("总负重", "%.1f kg（枪 %.1f）" % [
		lo.total_weight(), lo.weapon_weight()]))
	_summary_box.add_child(_summary_kv("走路 / 冲刺", "×%.2f / ×%.2f" % [
		lo.armor_penalty(), lo.sprint_penalty()]))
	_summary_box.add_child(_summary_kv("体力上限", "×%.2f" % lo.stamina_cap_mult()))
	_summary_box.add_child(_summary_kv("体力消耗 / 回复", "×%.2f / ×%.2f" % [
		lo.stamina_drain_mult(), lo.stamina_regen_mult()]))
	_summary_box.add_child(_summary_kv("负重走路", "-%.1f /秒" % lo.walk_drain_per_sec()))
	_summary_box.add_child(_summary_kv("人机功效", "×%.2f" % lo.ergo_mult()))

	# 部署费已取消：只有押金与保费会产生花费，两者都为 0 时整块不占行。
	if GameState.economy_enabled and not GameState.infinite_funds:
		var deposit := GameState.career_deposit_due()
		var premium := GameState.insurance_premium()
		if deposit > 0 or premium > 0:
			_summary_box.add_child(_summary_heading("本次花费"))
			if deposit > 0:
				_summary_box.add_child(_summary_kv("押金（退还）", "$%s" % _money(deposit)))
			if premium > 0:
				_summary_box.add_child(_summary_kv("保费", "$%s" % _money(premium)))
			_summary_box.add_child(_summary_total("合计", "$%s" % _money(deposit + premium)))

	# 保险：与整备费一起在部署时扣，所以放在花费同一栏里，看得见总数。
	if GameState.economy_enabled and not GameState.infinite_funds:
		_summary_box.add_child(_summary_heading("保险"))
		_summary_box.add_child(_insurance_table())

	if _summary_scroll != null:
		_summary_scroll.set_deferred("scroll_vertical", prev_scroll)


## 保险选择：一张保单一行，点一下买这一局的，再点一次取消。
## 每局最多两张，上限由 GameState.insurance_toggle 兜底。
func _insurance_table() -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	var quote := GameState.insurance_quote()
	if not bool(quote.get("unlocked", false)):
		box.add_child(_summary_kv("未开放", "打完第 10 张合同后出现"))
		return box
	for raw in quote.get("items", []):
		var item: Dictionary = raw
		var id := String(item.get("id", ""))
		var btn := Button.new()
		btn.text = "%s $%s" % [String(item.get("name", id)),
			_money(int(item.get("premium", 0)))]
		btn.toggle_mode = true
		btn.button_pressed = bool(item.get("selected", false))
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.tooltip_text = String(item.get("detail", ""))
		TacticalUIScript.style_choice_button(btn, btn.button_pressed)
		btn.pressed.connect(_on_insurance_toggle.bind(id))
		box.add_child(btn)
	box.add_child(_summary_kv("已选", "%d / %d" % [
		GameState.insurance_ids.size(), int(quote.get("max", 2))]))
	box.add_child(_summary_kv("保费", "$%s" % _money(int(quote.get("total", 0)))))
	box.add_child(_summary_kv("无理赔", "×%.2f（连续 %d 局，每局 -2%%，最低 ×%.2f）" % [
		float(quote.get("streak_mult", 1.0)), int(quote.get("streak", 0)), float(InsuranceScript.STREAK_FLOOR)]))
	return box


func _on_insurance_toggle(id: String) -> void:
	GameState.insurance_toggle(id)
	_rebuild_summary()
	_update_credits()


## 总览里的小标题：比正文亮一号，带一条细分隔线。
func _summary_heading(text: String) -> Control:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 2)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	box.add_child(label)
	var line := ColorRect.new()
	line.color = TacticalUIScript.BORDER_SUBTLE
	line.custom_minimum_size = Vector2(0, 1)
	box.add_child(line)
	return box


## 总览里的"名称 —— 值"一行。名称固定宽，值右对齐并允许换行，
## 长名字（防弹衣全称）不会把整栏撑宽。
func _summary_kv(key: String, value: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	var name_label := Label.new()
	name_label.text = key
	name_label.add_theme_font_size_override("font_size", 12)
	name_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	name_label.custom_minimum_size = Vector2(84, 0)
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_TOP
	row.add_child(name_label)
	var value_label := Label.new()
	value_label.text = value
	value_label.add_theme_font_size_override("font_size", 12)
	value_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	row.add_child(value_label)
	return row


## 合计行：字号加大、琥珀色，和上面的小计区分开。
func _summary_total(key: String, value: String) -> Control:
	var row := _summary_kv(key, value)
	for child in row.get_children():
		var label := child as Label
		if label != null:
			label.add_theme_font_size_override("font_size", 15)
			label.add_theme_color_override("font_color", TacticalUIScript.ACCENT_HOVER)
	return row


## 一个武器位的卡片：枪名 + 口径 + 瞄具 + 弹匣/备弹。空位显示"未携带"。
func _summary_weapon_card(slot_key: String) -> Control:
	var weapon_id := String(_loadout_ids.get(slot_key, ""))
	var def := WeaponDefs.by_id(weapon_id)
	var slot_title := String(SLOT_TITLES.get(slot_key, slot_key))
	if def == null:
		var empty := _summary_kv(slot_title, "未携带")
		for child in empty.get_children():
			var label := child as Label
			if label != null and label.text == "未携带":
				label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
		return empty

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	var name_label := Label.new()
	name_label.text = def.display_name
	name_label.add_theme_font_size_override("font_size", 14)
	name_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_label)
	var slot_label := Label.new()
	slot_label.text = slot_title
	slot_label.add_theme_font_size_override("font_size", 11)
	slot_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	slot_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(slot_label)
	box.add_child(head)

	var optic_id := GameState.effective_optic(weapon_id)
	var optic_name := String(Items.attachment(optic_id).get("name", optic_id))
	var mags := _slot_magazines(slot_key)
	var ammo_id := GameState.resolve_slot_ammo(slot_key, def.caliber_id)
	# ammo_def 认不出来的 id（数据缺失）退回"默认弹种"，总览不能显示一串内部 id。
	var ammo_def := Items.ammo_def(ammo_id)
	var ammo_name := String(ammo_def.get("name", "默认弹种"))
	var detail := "%s　%s" % [def.caliber.replace("x", "×"), optic_name]
	if def.shell_reload:
		detail += "\n备弹 %d 发　%s" % [mags * def.mag_size, ammo_name]
	else:
		var loose := _slot_loose(slot_key)
		var rounds := mags * def.mag_size + loose
		detail += "\n%d 匣共 %d 发%s　%s" % [mags, rounds,
			"（含散装 %d）" % loose if loose > 0 else "", ammo_name]
	var detail_label := Label.new()
	detail_label.text = detail
	detail_label.add_theme_font_size_override("font_size", 12)
	detail_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	detail_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(detail_label)
	return box


func _summary_carrier_text() -> String:
	var lo := GameState.player_loadout
	if lo.carrier_id == "carrier_none":
		return "无"
	var name := String(Items.armor_carrier(lo.carrier_id).get("name", lo.carrier_id))
	var used := lo.plate_parts.size()
	if used <= 0:
		return name
	var pct := int(round(Items.plate_block(lo.plate_material, lo.plate_level) * 100.0))
	return "%s\n插板 %d/%d 块　挡弹 %d%%" % [name, used, GameState.max_plates(), pct]


func _summary_throwable_text() -> String:
	var parts: PackedStringArray = PackedStringArray()
	for id: String in GameState.THROWABLE_IDS:
		var count := int(GameState.deployed_throwables.get(id, 0))
		if count > 0:
			parts.append("%s ×%d" % [String(GameState.THROWABLE_NAMES.get(id, id)), count])
	if parts.is_empty():
		return "未携带"
	return "%s（%d/%d）" % ["、".join(parts), _throwable_total(), GameState.max_throwables()]


func _summary_medical_text() -> String:
	var parts: PackedStringArray = PackedStringArray()
	for id: String in GameState.MEDICAL_IDS:
		var count := int(GameState.deployed_medical.get(id, 0))
		if count > 0:
			parts.append("%s ×%d" % [
				String(Items.consumable(id).get("name", id)), count])
	if parts.is_empty():
		return "未携带"
	return "、".join(parts)


func _section_label(text: String) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var bar := ColorRect.new()
	bar.color = TacticalUIScript.ACCENT
	bar.custom_minimum_size = Vector2(3, 18)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(bar)
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	return row


## 把内容区中以 modulate 区分选中态的选项组统一换成琥珀描边 + 亮底高亮。
## 组内只要有按钮就处理：靠"有没有 dim 按钮"来判断会把单选组漏掉
## （比如某类枪只解锁了一把，组里就一个按钮，它选中时必须照样高亮）。
func _polish_choice_groups(node: Node) -> void:
	if node == null:
		return
	var btns: Array[Button] = []
	for child in node.get_children():
		if child is Button:
			var b := child as Button
			# 折叠头、标题按钮不是选项：它们没有"选中/未选中"两种状态，
			# 混进选项组会被当成"当前选中项"描成琥珀色。
			if b.has_meta("not_a_choice"):
				continue
			btns.append(b)
		else:
			_polish_choice_groups(child)
	if btns.is_empty():
		return
	# 一组里全是 dim 按钮说明它们都不是选项（例如纯说明按钮），不套选中态。
	for b in btns:
		if b.modulate.r >= 0.85:
			TacticalUIScript.style_choice_button(b, true)
			return
	for b in btns:
		TacticalUIScript.style_choice_button(b, false)


## 金额统一千分位，避免 $18000 和 $900 在列表里对不齐。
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
	label.add_theme_color_override("font_color", Color(0.68, 0.68, 0.68))
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


## 只记录选择：部署前不重建武器，避免在配置台里听到换枪音效、看到枪模闪一下。
func _on_weapon(loadout_key: String, weapon_id: String) -> void:
	if not SLOT_KEYS.has(loadout_key):
		return
	if weapon_id != "" and not GameState.weapon_available(weapon_id):
		return
	_loadout_ids[loadout_key] = weapon_id
	# 换枪后清掉展开的配件槽，避免把上一把枪的槽位状态带过去。
	_selected_attach_slot[loadout_key] = ""
	# 移除/更换后清掉武器检视键，否则详情可能停在已卸下的那把候选枪上。
	_clear_weapon_inspect_selection()
	_sync_deployed_weapons()
	_rebuild_content()


## 一键配装：给"不想逐页翻"的人一个能直接开打的配置。
## 原则是只用当前已解锁/已拥有的东西，绝不偷偷买；并且花的钱要留得下余量，
## 不然一键下去钱花光、后面几局没法玩。改完直接回第一页。
func _apply_recommended_loadout() -> void:
	# 预算：最多花现有资金的一半，剩下的留给后续几局。
	var budget := int(float(GameState.credits) * 0.5) if GameState.economy_enabled else -1

	# ---- 武器：每格挑"能用的里面最贵的那把"，两格主武器不重复 ----
	var used_large: Array[String] = []
	for slot_key: String in SLOT_KEYS:
		# 预设不许的槽位就别硬塞了，否则一键配装会配出一套非法配装。
		if not GameState.match_slot_allowed(slot_key):
			continue
		var group := "sidearm" if slot_key == "sidearm" else "large"
		var best_id := ""
		var best_price := -1
		for def: WeaponDef in WeaponDefs.by_slot(group):
			if WeaponDefs.is_special(def.id):
				continue
			if not GameState.match_weapon_allowed(def.id):
				continue
			if not GameState.weapon_available(def.id):
				continue
			# 两格主武器各带一把不同的枪：同款狙/机枪带两把没有意义。
			if group == "large" and used_large.has(def.id):
				continue
			if def.price > best_price:
				best_price = def.price
				best_id = def.id
		if best_id != "":
			_loadout_ids[slot_key] = best_id
			_selected_attach_slot[slot_key] = ""
			if group == "large":
				used_large.append(best_id)
	_sync_deployed_weapons()

	# ---- 弹匣：按胸挂上限带满，散装带一半（够用又不压移速） ----
	for slot_key: String in SLOT_KEYS:
		if String(_loadout_ids.get(slot_key, "")) == "":
			continue
		var cfg := _raw_slot_cfg(slot_key)
		cfg["magazines"] = _mag_limit(slot_key)
		_magazines[slot_key] = _mag_limit(slot_key)
		cfg["loose"] = int(_loose_cap(slot_key) * 0.5)

	# ---- 防护：能用的最好的防弹衣 + 每部位一块当前最好的板 + 最好的头盔 ----
	var best_carrier := "carrier_none"
	var carrier_price := -1
	for c: Dictionary in Items.ARMOR_CARRIERS:
		var cid := String(c.get("id", ""))
		if not GameState.gear_available(cid):
			continue
		var price := int(c.get("price", 0))
		if price > carrier_price:
			carrier_price = price
			best_carrier = cid
	if best_carrier != "carrier_none":
		_carrier_touched = true
		GameState.set_carrier(best_carrier)

	var best_material := ""
	var best_level := 0
	var plate_price := -1
	for material_id: String in Items.plate_material_ids():
		for raw_level: Dictionary in Items.plate_levels():
			var level := int(raw_level.get("level", 0))
			if not GameState.gear_available(GameState.plate_gear_id(material_id, level)):
				continue
			var price := Items.plate_price(material_id, level)
			if price > plate_price:
				plate_price = price
				best_material = material_id
				best_level = level
	if best_material != "":
		GameState.set_plate_material(best_material)
		GameState.set_plate_level(best_level)
		_on_plate_fill_default()

	var best_helmet := ""
	var helmet_price := -1
	for h: Dictionary in Items.helmets():
		var hid := String(h.get("id", ""))
		if not GameState.gear_available(hid):
			continue
		var price := int(h.get("price", 0))
		if price > helmet_price:
			helmet_price = price
			best_helmet = hid
	if best_helmet != "":
		_helmet_touched = true
		GameState.set_helmet(best_helmet)

	# ---- 物资：投掷物带满，医疗每样带一半 ----
	for id: String in GameState.THROWABLE_IDS:
		GameState.deployed_throwables[id] = 0
	var room := GameState.max_throwables()
	for id: String in GameState.THROWABLE_IDS:
		if room <= 0:
			break
		if not GameState.throwable_available(id):
			continue
		GameState.deployed_throwables[id] = 1
		room -= 1
	for id: String in GameState.MEDICAL_IDS:
		if not GameState.medical_available(id):
			continue
		GameState.deployed_medical[id] = maxi(1, GameState.medical_stack_max(id) / 2)

	_clamp_magazines_to_rig()
	_clamp_throwables()

	# ---- 预设收紧的携带物（护甲/投掷物/医疗）在这之后统一裁掉 ----
	GameState.prune_loadout_to_match_rules()
	_sanitize_loadout_for_rules()
	_sync_deployed_weapons()

	# ---- 超预算就逐项降档：先卸插板，再退头盔/防弹衣，最后退到最便宜的枪 ----
	if budget >= 0:
		_trim_to_budget(budget)

	Sfx.play("switch", -8.0, 1.1)
	_set_tab("mission")
	_rebuild_content()


## 整备费超预算时逐级降档。每降一档都重算一次，直到花得起或已经退到最低档。
## 顺序按"玩家最不容易察觉的先动"排：先减数量（物资/散装），再减防护，最后才换枪——
## 枪换掉等于整套手感都变了，是最该最后动的一项。
func _trim_to_budget(budget: int) -> void:
	# 一档：散装弹药清零，物资减半。
	if GameState.deployment_cost() > budget:
		for id: String in GameState.THROWABLE_IDS:
			GameState.deployed_throwables[id] = 0
		for id: String in GameState.MEDICAL_IDS:
			GameState.deployed_medical[id] = maxi(0, GameState.deployed_medical[id] / 2)
		for slot_key: String in SLOT_KEYS:
			_raw_slot_cfg(slot_key)["loose"] = 0
		_clamp_magazines_to_rig()
		_clamp_throwables()
	# 二档：弹匣降到 4 挡。
	if GameState.deployment_cost() > budget:
		for slot_key: String in SLOT_KEYS:
			var cfg := _raw_slot_cfg(slot_key)
			cfg["magazines"] = mini(4, _mag_limit(slot_key))
			_magazines[slot_key] = int(cfg["magazines"])
	# 三档：插板从"每部位一块"收到只留躯干正面与背面。
	if GameState.deployment_cost() > budget:
		GameState.player_loadout.set_plate_parts(["chest", "back"])
	# 四档：防弹衣退一档、头盔退一档（保留有防护，而不是直接清空）。
	if GameState.deployment_cost() > budget:
		_step_down_carrier()
		_step_down_helmet()
		GameState.player_loadout.set_plate_parts(["chest", "back"])
	# 五档：枪退到默认三件套，防护全卸，物资只留基础。
	if GameState.deployment_cost() > budget:
		var defaults := WeaponDefs.default_loadout()
		for i in SLOT_KEYS.size():
			var slot_key: String = SLOT_KEYS[i]
			if i < defaults.size() and GameState.weapon_available(defaults[i]):
				_loadout_ids[slot_key] = defaults[i]
		_sync_deployed_weapons()
		for slot_key: String in SLOT_KEYS:
			var cfg := _raw_slot_cfg(slot_key)
			cfg["magazines"] = 2
			_magazines[slot_key] = 2
			cfg["loose"] = 0
		GameState.player_loadout.set_plate_parts([])
		GameState.set_helmet("helmet_none")
		GameState.set_carrier("carrier_none")
		for id: String in GameState.THROWABLE_IDS:
			GameState.deployed_throwables[id] = 0
		for id: String in GameState.MEDICAL_IDS:
			GameState.deployed_medical[id] = 0
		_clamp_magazines_to_rig()
		_clamp_throwables()
	# 兜底：还是超预算就把弹匣压到 1 挡。钱实在不够时至少能带枪进场。
	if GameState.deployment_cost() > budget:
		for slot_key: String in SLOT_KEYS:
			var cfg := _raw_slot_cfg(slot_key)
			cfg["magazines"] = 1
			_magazines[slot_key] = 1
			cfg["loose"] = 0


## 防弹衣退一档：按价格从高到低排，往下取第一件仍然可用的。
func _step_down_carrier() -> void:
	var lo := GameState.player_loadout
	var current := String(lo.carrier_id)
	var ordered: Array[Dictionary] = []
	for c: Dictionary in Items.ARMOR_CARRIERS:
		if GameState.gear_available(String(c.get("id", ""))):
			ordered.append(c)
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("price", 0)) > int(b.get("price", 0)))
	for i in ordered.size():
		if String(ordered[i].get("id", "")) == current:
			if i + 1 < ordered.size():
				GameState.set_carrier(String(ordered[i + 1].get("id", "")))
			return


## 头盔退一档：同样按价格降序往下取。
func _step_down_helmet() -> void:
	var lo := GameState.player_loadout
	var current := String(lo.helmet_id)
	var ordered: Array[Dictionary] = []
	for h: Dictionary in Items.helmets():
		if GameState.gear_available(String(h.get("id", ""))):
			ordered.append(h)
	ordered.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return int(a.get("price", 0)) > int(b.get("price", 0)))
	for i in ordered.size():
		if String(ordered[i].get("id", "")) == current:
			if i + 1 < ordered.size():
				GameState.set_helmet(String(ordered[i + 1].get("id", "")))
			return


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
	_rebuild_content()


func _on_equip_attachment(
		weapon_id: String, _loadout_key: String, slot: String, aid: String) -> void:
	_attach_notice = ""
	_attach_notice_for = _notice_key(_loadout_key, weapon_id)
	if not SLOT_KEYS.has(_loadout_key) or String(_loadout_ids.get(_loadout_key, "")) != weapon_id:
		_attach_notice = "装不上：这把枪不在当前出战位"
		_refresh_weapon_detail()
		return
	if not GameState.weapon_available(weapon_id):
		_attach_notice = "装不上：未拥有或未解锁的枪不能改装"
		_refresh_weapon_detail()
		return
	if GameState.equip_attachment(weapon_id, slot, aid):
		_attach_notice = ""
		_attach_notice_for = ""
		if slot == "optic":
			GameState.uncarry_optic(aid)
		_rebuild_content()
	else:
		_attach_notice = _equip_failure_text(weapon_id, slot, aid)
		_refresh_weapon_detail()


## 防弹衣 / 插板 / 头盔 / 胸挂都是部署配置的一部分，费用由部署时
## charge_deployment() 统一收取；这里只记录选择，不调用 buy_item()。
func _on_carrier(id: String) -> void:
	if not GameState.gear_available(id):
		return
	_carrier_touched = true
	GameState.set_carrier(id)
	_rebuild_content()


## 选一块插板型号：材质与等级一起定，买断按这一块算。
func _on_plate_combo(material_id: String, level: int) -> void:
	if not GameState.gear_available(GameState.plate_gear_id(material_id, level)):
		return
	GameState.set_plate_material(material_id)
	GameState.set_plate_level(level)
	Sfx.play("switch", -12.0, 0.95)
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
	if not GameState.gear_available(id):
		return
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
	_refresh_grid_board()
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
	# 军火库只改配装、不部署：不显示整备费，底部按钮永远可点。
	if _armory_mode:
		_credits_label.text = "资金 $%s" % _money(GameState.credits)
		if _deploy_button != null:
			_deploy_button.disabled = false
			_deploy_button.text = "完成"
		if _deploy_hint != null:
			_deploy_hint.visible = false
		return
	# PVP/死亡竞赛无限资金：不再因为余额卡住部署。
	if GameState.infinite_funds:
		_credits_label.text = "资金无限"
		if _deploy_button != null:
			_deploy_button.disabled = false
			_deploy_button.text = "部署"
		if _deploy_hint != null:
			_deploy_hint.visible = _deploy_error != ""
			_deploy_hint.text = _deploy_error
		return
	var cost := GameState.deployment_cost()
	var premium := GameState.insurance_premium()
	# 押金出击时一起扣，按钮的可负担判断必须含它，否则按钮亮着、点下去再被拒。
	var deposit := GameState.career_deposit_due()
	var total := cost + premium + deposit
	if GameState.economy_enabled:
		if deposit > 0 and premium > 0:
			_credits_label.text = "资金 $%s　｜　保费 $%s　｜　押金 $%s" % [
				_money(GameState.credits), _money(premium), _money(deposit)]
		elif deposit > 0:
			_credits_label.text = "资金 $%s　｜　押金 $%s" % [
				_money(GameState.credits), _money(deposit)]
		elif premium > 0:
			_credits_label.text = "资金 $%s　｜　保费 $%s" % [
				_money(GameState.credits), _money(premium)]
		else:
			_credits_label.text = "资金 $%s" % _money(GameState.credits)
	else:
		_credits_label.text = "资金 $%s" % _money(GameState.credits)

	var affordable := GameState.can_afford(total)
	if _deploy_button != null:
		_deploy_button.disabled = not affordable
		_deploy_button.text = ("部署　$%s" % _money(total)) if (GameState.economy_enabled and total > 0) else "部署"
	if _deploy_hint != null:
		_deploy_hint.visible = (not affordable) or _deploy_error != ""
		if not affordable:
			_deploy_hint.text = "资金不足：需要 $%s，当前 $%s" % [
				_money(total), _money(GameState.credits)]
		elif _deploy_error != "":
			_deploy_hint.text = _deploy_error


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
	if (_stash_view != null and is_instance_valid(_stash_view) and _stash_view.is_dragging()) or (_grid_view != null and is_instance_valid(_grid_view) and _grid_view.is_dragging()):
		_refresh_drag_previews()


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
	dim.color = Color(0, 0, 0, 0.82)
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
	var size_text: String = String({"small": "小", "medium": "中", "large": "大"}.get(String(ch.get("map_size", "medium")), "中"))
	if map_id == "longstreet":
		# 远郊公路只变长度：列固定 128 米，行按档位 192 / 256 / 384 米。
		var length_m: int = int({"small": 192, "medium": 256, "large": 384}.get(String(ch.get("map_size", "medium")), 256))
		return "远郊公路 · %s（128×%d 米）" % [size_text, length_m]
	if map_id == "district":
		return "临城街巷 · %s" % size_text
	return "旧城废墟 · %s" % size_text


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
	# 战役是固定配装，没有军械库也不带道具：把这几项清干净，别白送。
	for raw_id in GearDefs.equipment_ids():
		GameState.set_item_count(String(raw_id), 0)
	for raw_id in GearDefs.deployable_ids():
		GameState.set_item_count(String(raw_id), 0)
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
	# 手持道具与部署物的件数先落到背包，部署费才算得准：
	# deployment_cost_breakdown 的 deployables / equipment 两项按背包件数计价。
	# 同步会改写库存（把携带件数裁到上限）；部署若被资金拒绝就要原样回滚，
	# 否则"没出动却动了背包"。
	var inventory_before := GameState.inventory.duplicate(true)
	GameState.sync_carried_gear()
	# 先把本趟要带的投掷物 / 医疗按部署字典写进库存副本：validate_deploy 校验的是
	# 整份库存能不能全装进当前胸挂，没写的旧库存会让它误判（或漏判）放不下的物资。
	for raw_id in GameState.THROWABLE_IDS:
		var tid := String(raw_id)
		var want_t := int(GameState.deployed_throwables.get(tid, 0))
		GameState.set_item_count(tid, want_t if GameState.throwable_available(tid) else 0)
	for raw_id in GameState.MEDICAL_IDS:
		var mid := String(raw_id)
		var want_m := int(GameState.deployed_medical.get(mid, 0))
		GameState.set_item_count(mid, want_m if GameState.medical_available(mid) else 0)
	# 暗区式配装校验：库存里仍然放不进当前胸挂格子的物资（越界 / 抢不到位）不能带上场，
	# 直接拦下并回滚库存，提示玩家整理或收回物资库。
	_deploy_error = ""
	if InventoryUI != null and InventoryUI.has_method("validate_deploy"):
		if not InventoryUI.validate_deploy():
			var reason := ""
			if InventoryUI.has_method("deploy_error_text"):
				reason = String(InventoryUI.deploy_error_text())
			if reason == "":
				reason = "背包放不下：有物资装不进当前胸挂"
			GameState.inventory = inventory_before
			_deploy_error = reason + "，请打开背包整理或收回物资库"
			_update_credits()
			return false
	# 部署台自己的网格视图里还有「未摆下」的卡（胸挂摆不下的投掷物 / 医疗 / 枪位）：
	# 和背包同一口径，拦截并回滚库存，不带着没摆下的东西出战。
	if _grid_view != null and is_instance_valid(_grid_view):
		var grid_unfit: Array = _grid_view.unfit_keys()
		if not grid_unfit.is_empty():
			var unfit_names: Array = []
			for raw_key in grid_unfit:
				var key := String(raw_key)
				var nm := String(_grid_card_names.get(key, ""))
				if nm == "" and _grid_view.card_for(key) != null:
					nm = String(_grid_view.card_for(key).get("name", ""))
				if nm == "" and Items.consumable(key) != null:
					nm = String(Items.consumable(key).get("name", key))
				if nm == "":
					nm = key
				if not unfit_names.has(nm):
					unfit_names.append(nm)
			GameState.inventory = inventory_before
			_deploy_error = ("背包放不下：%s" % "、".join(unfit_names)) + "，请打开背包整理或收回物资库"
			_update_credits()
			return false
	# 生涯局要连押金一起付得起才算过：押金出击时实扣，成功退回。
	var cost := GameState.deploy_total_cost() + GameState.career_deposit_due()
	# 买不起就不应用任何装备；否则部署完再扣费失败，玩家会白拿一套。
	# 死亡竞赛免部署费，跳过余额检查。
	if not GameState.career_resuming and not GameState.infinite_funds and not GameState.can_afford(cost):
		_update_credits()
		GameState.inventory = inventory_before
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
