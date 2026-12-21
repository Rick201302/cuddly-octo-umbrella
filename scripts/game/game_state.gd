extends Node

## 硬核模式开关变化（默认关闭；调试控制台可随时切回）。
signal hardcore_changed(enabled: bool)

## 全局状态（autoload）。
## 难度不再缩放敌人伤害，而是决定这个派系能组织哪些协同战术、养得起多少兵。
## 玩家的装备挂在 player_loadout 上；敌人各自持有自己的 Loadout。

const DIFFICULTY_LABELS := ["简单", "普通", "困难"]
const EQUIP_LABELS := ["无", "1 级", "2 级", "3 级"]
## 生涯普通合同按幕切换的敌方派系：幕内固定，幕间变化；Boss 仍用 boss_squad / 终局 shadow_final。
const CAREER_ACT_FACTIONS := ["bandit", "irregular", "taliban", "blackfox"]

# 截图/测试场景设为 true，跳过存档读写，避免测试反复部署扣款污染真实余额。
var skip_save_load := false
var difficulty := 1
# 敌人派系：bandit 铁锈帮 / irregular 亡命佣兵 / taliban 曜石保安。Squad 生成时读取。
var faction_id := "irregular"
var player_loadout := Loadout.new()

# PVP 出生点选择（0..5，南端 A/B/C = 0/1/2，北端 A/B/C = 3/4/5）。
# 只影响本地玩家，由部署台写入、main 部署完成时读取，不做联机同步。
var pvp_spawn_index := 0
# 玩家是否手动选过出生点；没选过时主机默认南端、客户端默认北端，先分开两边。
var pvp_spawn_chosen := false
## 训练场：主菜单进入，不生成敌人、不扣费用，只搭射击区和钢靶。
var training_range := false
## 地图类型：ruined 随机废墟街区 / custom 地图编辑器保存的瓦片地图。
## 联机时 main 会回退到 ruined：布局尚未做网络同步。
var map_id := "ruined"
## 自定义地图布局名（user://maps/<名称>.json）；部署台与编辑器共用。
var custom_map_name := "custom"
## 旧路径字段保留兼容；新代码优先用 custom_map_name。
var custom_map_path := "user://maps/custom.json"
## 任务行动：2–3 个必做目标 + 1 个可选目标，全部必做完成后撤离。
## 默认关闭；只有单机、非训练场才会生效（main 负责门控）。
var mission_op := false
## 任务行动详细日志；只增加打印，不改变玩法。
var mission_debug := false
## Boss 战：单机专属。开时强制派系 boss_squad（1 精英 Boss + 3 护卫），
## Boss 半血召唤支援、残血狂暴。与 mission_op 一致：不写存档，不污染上次的选择。
var boss_wars := false

## 任务时段：day 白天 / night 夜晚 / cycle 昼夜更替（每 10 分钟切换）。
## 由部署台任务页写入，main 负责应用环境与轮换计时。
const TIME_MODES := ["day", "night", "cycle"]
var time_mode := "day"
## 场景灯光总开关：由部署台设定（局外），局内不再提供切换键。
## 关掉后夜里只剩手电和门缝光，配合夜视仪是潜入打法；不写存档，跟 mission_op 一致。
var lights_enabled := true
## 垂直同步：默认关。50Hz 屏幕上开 vsync 时，渲染一旦压在 20ms 边缘就会
## 一半的帧错过 vblank、直接掉到 25fps——关掉后同一份渲染能跑 40~50fps。
## 用暂停菜单的「垂直同步」切回开，配置写进 settings.cfg。
var vsync_enabled := false
## 当前实际是白天还是夜晚；cycle 模式下由 main 定期翻转。
var night_mode := false
## 昼夜切换过渡期间为 true：角色与投掷物暂停，物品不能激活。
var world_frozen := false
## 地图大小：small / medium / large，部署后重建关卡时生效。
var map_size := "medium"
## 敌人数量覆盖：-1 用派系默认；死亡竞赛默认少量。
var enemy_count_override := -1
## 死亡竞赛空投参数：每次件数、价值档（1~3）、刷新间隔秒。
var supply_count := 4
var supply_value := 2
var supply_interval := 60.0
## PVP/死亡竞赛：第一名与第二名击杀差达到这个值就结束对局。
var win_kill_gap := 10
## PVP/死亡竞赛复活等待秒数。
var respawn_time := 5.0
# ---- 联机 PVP 小局/整场（共享契约字段）----
## 目标胜场：房主在部署台设置，主机广播；客户端只读。
var match_target_wins := 3
## 各"队伍"的小局胜场。PVP 实际是个人死斗，没有 blue/red 阵营，
## 键用真实归属 "slot_0".."slot_3"（Net.player_slot），值是该槽位的胜场。
var team_wins: Dictionary = {}
## 当前小局序号：从 1 开始，主机权威；客户端收到 RPC 后写回。
var round_index := 0
## 下一小局的配装（部署台/结算界面写入，空数组表示沿用当前）。
var next_round_weapon_ids: Array[String] = []
var next_round_slot_keys: Array[String] = []
## 下一小局的配件/瞄具覆盖：wid -> {slot: aid}。结算面板只写这里，不直接改
## attachments_by_weapon —— 那是"当前配装"，开新局时才把这里的覆盖套上去，
## 这样面板里点了又改回去不会污染当前局的枪，也不会提前写进下次的默认配装。
var next_round_attachments: Dictionary = {}
## PVP/死亡竞赛不收费；由 main 在开局时按模式打开，不写入存档。
var infinite_funds := false
## 本局携带弹药的总重（kg）。部署台按弹种/弹匣数重算，Loadout 计入总负重。
var carried_ammo_weight := 0.0
## 死亡竞赛的夜视仪/热成像解锁状态，只能靠空投获得，不继承仓库。
## 对局规则开关：只在 PVP / 死亡竞赛显示并生效，PVE 永远走默认（都补员、都能复活）。
## 放在 GameState 而不是 Net：单机也要能设置，而且读档时不需要跨机同步。
var rule_no_ai_reinforce := false
var rule_no_player_reinforce := false
var dm_nvg_unlocked := false
var dm_thermal_unlocked := false
## PVP 预设模式的限制（主机在部署台选定，_sync_world 同步给客户端）。
## 空字典 = 不限制；合作与死亡竞赛永远是空字典。
var match_rules: Dictionary = {}

# ---- 按武器位的弹药配置 ----
# 键是槽位名（large1 / large2 / sidearm），值形如：
#   {"type": "ammo_556_m855", "magazines": 5}
# type 是真实弹种 id（Items.ammo_def 的键），不再是 fmj/ap/hp 抽象类型。
# 弹匣类型不再写在这里：统一由配件系统的 mag 槽决定。
# 部署时由 DeployScreen 写入；当前武器的 type 由 DeployScreen._process
# 同步到 player_loadout.ammo_type，供 WeaponController 计算伤害/音效。
var ammo_per_slot: Dictionary = {}
# 部署后实际携带的槽位顺序（已过滤"无"）。下标与 WeaponController.defs 对齐，
# 背包界面用它在 weapons 槽被压缩后仍显示正确的主武器/手枪标签。
var deployed_slot_keys: Array[String] = []

# type 留空表示还没选过，读取时由 resolve_slot_ammo() 按武器口径补成默认弹种。
const DEFAULT_SLOT_AMMO := {"type": "", "magazines": 5}
# 旧存档/旧暂停菜单可能还在用的 5 种抽象弹药类型，读取时映射到真实弹种。
const LEGACY_AMMO_TYPES := ["fmj", "ap", "hp", "tracer", "subsonic"]
# 开局按口径发默认弹种：数量按通用程度递减（5.56/9mm 最多，凸缘弹最少）。
const STARTER_AMMO := {
	"556": 120,
	"762x39": 60,
	"545": 60,
	"762x51": 40,
	"762x54r": 20,
	"127x99": 20,
	"9mm": 120,
	"45": 40,
	"46": 40,
	"12ga": 40,
}

# ---- 物品与配件 ----
## 物品 id → 数量。消耗品、弹药与购买过的装备都记在这里。
## 真正的数据在 _inv（scripts/game/inventory_model.gd）里，这个属性只是给老调用方留的视图：
## 读出来是模型内部那个 Dictionary 的引用（所以 clear() / 下标写入照样生效），
## 整体赋值（inventory = {...}）会翻译成模型的 replace_counts()。
var inventory: Dictionary:
	get:
		return _inv.raw_counts()
	set(value):
		_inv.replace_counts(value)
## 本局从战场上捡到的东西：career_begin() 清空，success 结算时自动卖掉，失败时丢掉。
## 只记可流通的消耗品/弹药/投掷物，配件与买断装备不在此列。
var _run_loot: Dictionary = {}
## 本局拾取件数（不分品类，含不可折现的东西）：训练合同「拾取物资」用这个判进度。
var career_run_loot: int = 0
## 本局是否真的取到并带走了情报（mission_director 在情报目标完成时置位）。
var career_run_intel := false
## 结算过程中别再往账本里记账（结算本身也会动库存）。
var _run_settling := false
## 本局从敌人手里捡起、出击配装之外的枪（id 按拾取顺序）。成功撤离按二手价折现，
## 失败则连同这一局一起丢掉：捡来的枪不能变成永久资产。
var _run_weapons: Array[String] = []
## 出击那一刻的配装快照：结算/中止后还原，捡枪只影响这一局。
var _run_loadout_backup: Dictionary = {}
## 本局任务道具（C4 / 侦察相机 / 情报箱）：只能局内拾取，和常驻库存完全分开。
var mission_items: Dictionary = {}
# 武器 id → {槽位: 配件 id}。缺失的槽位就是原厂状态。
var attachments_by_weapon: Dictionary = {}
# 已购买的配件 id。配件可以拆下来装到另一把枪上，不需要重复购买。
var equipped_attachments: Array[String] = []
# 本局背包里携带的备用瞄具（不含已经装在枪上的那一件）。
# 部署台勾选，局内换镜时从这里取出/放回；单局有效，死亡竞赛重置时清空。
var carried_optics: Array[String] = []
const CARRIED_OPTIC_LIMIT := 3
const CARRIED_OPTIC_WEIGHT := 0.35
# 本局携带的手持道具与部署物：手持道具只能带 1 件；部署物按种类各带
# GearDefs.max_per_round 件（地雷 1 / 铁丝网 3 / 摄像头 2）。
# 空串 / carry_deployables=false 表示这一类不带。
var equipped_equipment := ""
var equipped_deployable := ""
# 部署物是否随局携带。部署台可以选"不带"，选不带时进局不写任何部署物库存。
var carry_deployables := true
# 本局实际要带的部署物种类（空 = 一件都不带）。部署台里逐类点选，
# 带上哪种就按 GearDefs.max_per_round 给多少件，没点的种类进局是 0 件。
var carried_deployables: Array = []
# 当前胸挂。真正的数据存在 player_loadout.rig_id（Loadout 新字段），
# 这里做成别名，旧存档 / 旧部署台 / 背包界面继续读写 GameState.rig_id 也不会脱节。
var rig_id: String:
	get:
		return player_loadout.rig_id
	set(value):
		if player_loadout != null:
			player_loadout.rig_id = value

# 开局每把枪装一个瞄具，避免配置界面里全是空槽。
# 基础三把枪一律机瞄：瞄具要解锁 + 买断，开局不能白送（新档从机瞄起步）。
## 开局配装里的瞄具：全部是机瞄。任何红点/倍镜都要玩家自己买断后到配装里装，
## 枪不再自带光学镜（只有缴获特殊武器的固定配置例外，见 WeaponDefs.SPECIAL_ATTACHMENTS）。
const DEFAULT_OPTICS := {
	"ar15": "iron_ar",
	"hk416": "iron_ar",
	"smg": "iron_ar",
	"m4s90": "iron_ak",
	"dmr": "iron_ar",
	"m110": "iron_ar",
	"mcx": "iron_ar",
	"rpk": "iron_ak",
	"fal": "iron_ar",
	"ak47": "iron_ak", "ak74m": "iron_ak", "ak12": "iron_ak",
	"qbz95": "iron_ar", "qjb95": "iron_ar", "qbz191": "iron_ar", "qbz192": "iron_ar",
	"qbu191": "iron_ar", "vector": "iron_ar", "ump45": "iron_ar",
	"pistol": "iron_pistol", "p320": "iron_pistol", "deagle": "iron_pistol",
}
## 开局送的通用配件。扩容弹匣是升级树节点（mag_extended）的目标，不能白送。
const STARTER_ATTACHMENTS := ["flash_hider", "vertical", "heavy"]
# 全部可选武器 id。equip_attachment 用它校验，缺一把新枪就装不了配件。
const WEAPON_IDS := [
	"ar15", "hk416", "akm", "ak74", "scar_l", "g36c", "dmr", "svd", "m110",
	"m24", "m249", "rpk", "fal", "spas12", "m40a5",
	# 2026-12-12 新增：AK 家族、95/191 家族、Vector、量产 UMP45。
	"ak47", "ak74m", "ak12",
	"qbz95", "qjb95", "qbz191", "qbz192", "qbu191", "mcx",
	"vector", "ump45",
	# 缴获限定的特殊武器：只能从塔利班/暗影小队身上捡，不进商店与配装界面。
	# ash12 只从终局 Boss 身上掉，二周目继承。
	"hk416x", "dmrx", "ump45x", "ash12",
	# AA12：特殊武器，获取方式待定（暂不掉落/不进商店），登记后才可用。
	"aa12",
	"smg", "mp7", "m4s90",
	"pistol", "glock17", "m1911", "p320", "deagle",
]

# 部署界面是否正在显示。PauseMenu 据此忽略 ESC。
var deploying := false

# 终端界面是否正在显示。终端会吃掉 F/ESC 并且玩家不再移动，
# MissionDirector 要据此停掉 hold 型目标的进度（F 是每帧轮询的，不挡会白涨）。
var terminal_open := false

# ---- 视觉设备 ----
# "" = 裸眼；"nvg_standard" / "nvg_mono" / "nvg_highgain" / "nvg_wide" 是四种夜视仪，
# "thermal" 是热成像。夜视仪与热成像互斥，切换和表现由 HUD 负责；
# 其它系统只读这个字段判断表现（例如热成像时 HUD 会强制关掉 ADS 和倍镜遮罩）。
var optic_device := ""

# ---- 测试模式开关（F1 面板控制） ----
var test_invincible := false
var test_infinite_ammo := false
## 调试面板：无限体力（冲刺/跳跃/开枪不扣体力，并持续回满）。
var test_infinite_stamina := false
## 调试面板：移动速度倍率，作用于走路/冲刺/蹲行。
var test_speed_mult := 1.0
## 调试面板：隐身，敌人视觉与听觉都感知不到玩家。
var test_invisible := false
## F1 面板是否打开。HUD 只在作弊模式下显示"剩余敌人"这类元信息。
var cheat_mode := false
## 硬核模式：七部位/流血/骨折/疼痛/倒地、负重与体力限制、塔科夫配装。
## 默认关闭，走单一血条 + 手点配装；只在本局内存中生效，不写存档。
var hardcore_mode := false


func set_hardcore_mode(on: bool) -> void:
	if hardcore_mode == on:
		return
	hardcore_mode = on
	hardcore_changed.emit(on)

# ---- 经济系统 ----
# 收入：击杀奖励实时入账 + 任务结算（清剿奖励）。
# 支出：每次部署收一次部署费 = 武器 + 弹药 + 护甲/插板 + 头盔；
# 消耗品与配件购买时单独扣款。
# 战斗结算直接改 credits，不走 earn()：earn() 受 economy_enabled 限制，
# 而玩家打出来的收益不应该因为测试开关而消失。
var credits := 18000

## 局外成长与每日任务。用 preload 而不是 class_name：
## 新脚本的全局类缓存要等一次扫描才生效，期间直接写类型名会 Parse Error。
const ProgressionScript := preload("res://scripts/game/progression.gd")
const DailyTasksScript := preload("res://scripts/game/daily_tasks.gd")
const CampaignScript := preload("res://scripts/game/campaign.gd")
const CareerStateScript := preload("res://scripts/game/career_state.gd")
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const StoryItemsScript := preload("res://scripts/game/story_items.gd")
const GearDamageScript := preload("res://scripts/game/gear_damage.gd")
const InsuranceScript := preload("res://scripts/game/insurance.gd")
const MedicalCareScript := preload("res://scripts/game/medical_care.gd")
const InventoryModelScript := preload("res://scripts/game/inventory_model.gd")
const ShopLedgerScript := preload("res://scripts/game/shop_ledger.gd")
var profile = ProgressionScript.new()
var daily = DailyTasksScript.new()
## 战役进度：4 章顺序解锁、固定配装、全通一次性奖励。
var campaign = CampaignScript.new()
## 库存模型实例：计数、损坏档位、容量口径与序列化都在里面，这里只留薄封装。
var _inv = InventoryModelScript.new()
## 从敌人身上捡到的医疗品按损坏档分开记账：{tier: {item_id: 件数}}。
## 出发前买的都是完好品，只有掉落带词条；用的时候先消耗最破的一档。
## 同样是模型的视图：模型保证每个 id 的 sum(tiers[*][id]) <= count(id)，
## 所以不会再出现「件数 1、残破 2」这种幻影残破件。
var _damaged_counts: Dictionary:
	get:
		return _inv.raw_tiers()
	set(value):
		_inv.replace_tiers(value)
## 生涯：合同序号、种子、情报、结局、押金与责任账单周期。
var career = CareerStateScript.new()
## 本局接的合同（开局时由 GameState.career_begin 写入，结算后读它）。
var career_contract: Dictionary = {}
## 终局收场方式（"escape"/"intel"/"kill"）：终局战的选择面板写入，
## 结算时交给 CareerContracts.ending_for 定结局；普通合同恒为空串。
var career_final_resolution := ""
## 二周目开局现金：钱不继承，但公司先垫一笔，够第一单的整备费与押金。
const NG_START_CASH := 3000
## 本局押金与整备费：出击时按配装写入，结算时据此退押金 / 算佣金。
var career_deposit := 0
## 押金是否真的从现金扣过：自检 / 中途退出这类没经过部署台的情况不该凭空退款。
var career_deposit_paid := false
var career_setup_fee := 0
## 本局买的保单（最多两张）。部署前在 INS 里选，随整备费一起扣。
var insurance_ids: Array[String] = []
## 本局已收保费与受保物品估值：结算理赔时只认出击那一刻的数，不按残局重算。
var career_insurance_premium := 0
var career_gear_value := 0
## 带伤回基地：本局新添的战伤（capture 时记下来，结算时据此算医疗险报销）。
var career_new_injuries: Array = []
var economy_enabled := true
# 部署台当前选的武器 id（按 主武器1/主武器2/手枪 顺序，跳过"无"）。
# 部署费要按武器收费，但真正的枪在点部署时才装到玩家身上，所以选择先记在这里。
var deployed_weapon_ids: Array[String] = []
## 每个弹匣收多少部署费。弹种价格差异不细分，统一按"整备一箱弹药"结算。
## 2026-11-17 起从 15 提到 40：弹药不再是免费补给，长局要算着打。
const AMMO_DEPLOY_PRICE := 40

# ---- 投掷物 ----
## 可购买携带的投掷物。数量和总上限由胸挂决定（Items.RIGS.max_throwables）。
const THROWABLE_IDS := ["grenade", "smoke", "flash", "impact"]
const THROWABLE_NAMES := {
	"grenade": "M67 破片手雷",
	"smoke": "M18 烟雾弹",
	"flash": "M84 闪光弹",
	"impact": "M68 碰炸手雷",
}
const THROWABLE_PRICES := {"grenade": 250, "smoke": 180, "flash": 200, "impact": 300}
## 部署台选择的携带数量，部署时直接写进库存（不是累加，避免刷物品）。
## 开局一颗都不带：投掷物要先在「购买」页买断，才谈得上携带。
var deployed_throwables := {"grenade": 0, "smoke": 0, "flash": 0, "impact": 0}
## 装备整备费率：枪、防弹衣、插板、头盔按标价的这个比例收每次部署的费用。
## 不是买断价：一局打完的收益大约 2000，按标价全额收会直接把玩家卡死，
## 而按一成收，一套满配大约 1000，打完一局还能剩钱换装备。
const DEPLOY_UPKEEP_RATE := 0.10

# ---- 医疗物资 ----
## 可购买携带的医疗物资。单价与叠加上限都从 Items.CONSUMABLES 读取。
## 起搏器排在最后：它不进 auto_heal 的自动用药链，只在倒地时按 F 自救，
## 携带 1 件就给这一趟三次电击（见 Player.refresh_defib / _try_self_revive）。
const MEDICAL_IDS := [
	"medkit", "bandage", "hemostatic", "tourniquet", "bloodbag",
	"splint", "painkiller", "morphine", "adrenaline", "energy_drink",
	"defibrillator",
]
## 医疗采购清单 = 能吃的药 + 医疗装备。MEDICAL_IDS 只放"能当药吃"的条目，
## 便携监护仪这类装备不参与用药/自动用药，只出现在商城与采购列表里。
const MEDICAL_SHOP_IDS := [
	"medkit", "bandage", "hemostatic", "tourniquet", "bloodbag",
	"splint", "painkiller", "morphine", "adrenaline", "energy_drink",
	"defibrillator", "vital_monitor",
]
## 部署台选择的携带数量，和投掷物一样是"这一趟带几件"，部署时覆盖库存而不是累加。
## 开局只有绷带：急救包、止血粉、夹板这些要先解锁再买断（见下面的军械库）。
var deployed_medical := {
	"medkit": 1, "bandage": 2, "hemostatic": 0, "tourniquet": 0, "bloodbag": 0,
	"splint": 0, "painkiller": 0, "morphine": 0, "adrenaline": 0,
	"energy_drink": 0, "defibrillator": 0,
}

# ---- 军械库：解锁 → 买断 ----
## 升级树只给"有资格买"的资格；能不能带进部署台，还看这里有没有买断。
## 买断给的是购买权，不是免费使用：枪、护甲仍然按标价一成收每次部署费。
const STARTER_WEAPONS: Array[String] = ["ar15", "smg", "pistol"]
const STARTER_MEDICAL: Array[String] = ["medkit", "bandage"]
## 支援标记弹 id 全集。marker_smoke 是唯一默认送的，其余要解锁 + 买断。
const SUPPORT_MARKER_IDS := [
	"marker_smoke", "marker_ir", "marker_ir_recon", "marker_supply", "marker_heli",
	"marker_jammer", "marker_chaff",
]
## 每带一枚支援标记弹额外收的部署费。标记弹是叫一次支援的入场券，
## 收得比手雷狠得多——不然带满四枚等于白嫖四轮炮火支援。
const SUPPORT_CARRY_DEPLOY_FEE := 600
## F1 调试面板「解锁全部物品」：临时绕过解锁与买断（训练场也走这条）。
var unlock_all := false
var owned_weapons: Array[String] = []
var owned_medical: Array[String] = []
var owned_throwables: Array[String] = []
## ---- 生涯统计（跨局持久，存 armory.cfg）
## 只做累计，不做解释；生涯页直接读这些字段。
var career_kills := 0
var career_kills_taliban := 0
var career_kills_blackfox := 0
var career_best_distance := 0.0
var career_missions := 0
var career_special_found := 0
var career_by_weapon: Dictionary = {}
var career_maps: Dictionary = {}
## 通用累计计数器（键 → 数值）。成就系统读这里，新增指标只需 career_bump，
## 不必每加一项就在这个文件里加一个字段。
var career_stats: Dictionary = {}

## 打一枪/命中一次/爆头一次这类高频计数，读起来都是整数。
func career_bump(key: String, amount: int = 1) -> void:
	if amount == 0:
		return
	career_stats[key] = int(career_stats.get(key, 0)) + amount

## 最大记录类（最远击杀、挑战最高分）。
func career_best(key: String, value: float) -> void:
	if value > float(career_stats.get(key, 0.0)):
		career_stats[key] = value

func career_stat(key: String) -> float:
	return float(career_stats.get(key, 0.0))

func career_stat_int(key: String) -> int:
	return int(career_stats.get(key, 0))

## 特殊武器保底：每累计 100 个塔利班/暗影击杀掷一次对应掉率，
## 命中就写 special_drop_pending，下一局开局在地图上刷一把。
const SPECIAL_DROP_CHANCE := {"taliban": 0.01, "blackfox": 0.05}
const SPECIAL_DROP_EVERY := 100
var special_kill_progress: Dictionary = {"taliban": 0, "blackfox": 0}
var special_drop_pending := false

const ProgressStoreScript := preload("res://scripts/game/progress_store.gd")


## 军械库按存档槽分开：换槽就是另一套买断与战绩。
func _armory_path() -> String:
	return ProgressStoreScript.path_for("armory")

# 本局统计。mission_reward 记录已经实时入账的击杀奖励，结算时不再重复加钱。
var kills := 0
var mission_reward := 0
## 任务目标奖金（可选目标当场入账）。和击杀奖一样是即时入账，结算只做汇总展示。
var objective_bonus := 0
# 任务开始时间（毫秒），留给以后的时间奖励结算。
var mission_started_msec := 0

## 每日任务「限时 3 分钟」词条的判定线（秒）。
const DAILY_TIMED_LIMIT := 180.0

## 每日任务词条用的本局过程量：begin_mission() 清零，各触发点打标。
## 这里记的是"这一局有没有做过"，不是某一帧的瞬时状态。
var daily_reload_used := false      # 按过 R 换弹
var daily_support_used := false     # 叫过支援
var daily_nvg_used := false         # 开过夜视仪
## 最近一次开火的武器位与射击条件，击杀 / 爆头结算时读。
var daily_shot_pistol := false      # 手枪位开火
var daily_shot_moving := false      # 开火瞬间在移动
var daily_shot_distance := -1.0     # 这一发到命中点的距离（米），没打中记 -1
## 死亡竞赛：昼夜轮换翻过面（无论换成白天还是黑夜）。每日任务的
## 「换天后击杀」按这个标记计数，只靠 night_mode 判断会把"从夜换到昼"漏掉。
var dm_cycle_flipped := false
## Boss 狂暴（三阶段）起点毫秒时间戳；0 表示还没进三阶段。每日任务
## 「狂暴下存活」按这个起点计秒，倒地/阵亡会清零重来。
var boss_enrage_msec := 0

## 单机局模式：联机看 Net.game_mode，单机在这里声明（coop / deathmatch）。
## 大厅每个入口在切场景前写一次，main._ready() 读它决定这局是不是死亡竞赛。
var session_mode := "coop"
## 单人死亡竞赛的本地比分：玩家击杀数 / 敌方小队击杀玩家的次数。
var dm_player_kills := 0
var dm_ai_kills := 0

## 已经结算过击杀的敌人实例 id。击杀有两条上报路径（敌人 _die 当场结算 +
## main._poll_kills 按帧补扫），同一具尸体只能计一次账。
var _settled_kill_ids: Dictionary = {}

## 击杀奖励按兵种区分：越难对付的敌人给得越多。
const KILL_REWARD := {
	"rifleman": 120,
	"rusher": 100,
	"sniper": 200,
	"grenadier": 140,
	"heavy": 180,
	"commander": 350,
	# 扩展兵种：按威胁度落在现有档位之间（缺省值是 100）。
	"shotgunner": 130,
	"scout": 120,
	"sapper": 150,
	"assassin": 240,
	"juggernaut": 300,
}

## 部署费：插板价格取自 Items.PLATES，头盔仍按 0~3 级。
## ARMOR_DEPLOY_COST 是被插板取代的旧等级费用，保留供旧代码参考。
const ARMOR_DEPLOY_COST := [0, 1000, 2000, 3200]
const HELMET_DEPLOY_COST := [0, 800, 1600, 2800]

## 画质 / 优化档位：0 性能、1 均衡、2 高、3 极高。
## 建图期生效的项（楼梯台阶、树木数量、室内灯阴影）要重开一局才看得到；
## 运行时项（体积雾、SSR、敌人可见距离）立即生效。
## 存在 user://settings.cfg 的 [video] 段，与暂停菜单的按键绑定各占一段，互不影响。
const QUALITY_LABELS := ["性能", "均衡", "高", "极高"]
## 默认高档细节（render scale 1.0、室内灯投影、敌人 140 米可见），
## 但不给 SDFGI：本机 6G 显存在极高档会因 SDFGI 级联纹理分配失败直接崩溃，
## 所以 gi_mode 默认停在 0，玩家想要间接光可在设置里单独打开。
var quality_level := 2

## 大厅背景：true = 实时实景（菜单后面真跑一局），false = 原来的 2D 矢量场景。
## 存在 user://settings.cfg 的 [video] lobby_live_bg；关掉实景能省下菜单期的显卡占用。
var lobby_live_bg := true

## ---- 高级画面选项（光影）----
## 画质档只是"一键预设"，下面这四项是用户可以单独微调的真正开关：
##   shadow_quality 0 关 / 1 中 / 2 高  —— 太阳阴影级联数、距离、半影模糊
##   gi_mode        0 关 / 1 SDFGI / 2 SDFGI + SSIL —— 程序化关卡唯一的间接光来源
##   fog_quality    0 关 / 1 薄雾 / 2 光柱 —— 体积雾，决定太阳斜射时能不能看见光柱
##   aa_mode        0 关 / 1 TAA / 2 TAA + MSAA —— 抗锯齿，直接影响边缘与阴影的干净程度
const SHADOW_LABELS := ["关", "中", "高"]
const GI_LABELS := ["关", "SDFGI", "SDFGI + SSIL"]
const FOG_LABELS := ["关", "薄雾", "光柱"]
const AA_LABELS := ["关", "TAA", "TAA + MSAA"]
## 显示模式：0 全屏 / 1 无边框窗口 / 2 窗口化。只改窗口，不影响渲染档位。
const DISPLAY_LABELS := ["全屏", "无边框窗口", "窗口化"]
## 默认窗口化：全屏时切窗口/截图容易顶满显存，也便于多开排查。
var display_mode := 2
## 帧率上限：0 表示跟随垂直同步/不限。只限制渲染帧率，不改画质。
## 分辨率：前四项是常见 16:9，第五项给 21:9 曲面/带鱼屏，最后一项跟随显示器。
## 游戏内部仍按 1600x900 的画布拉伸（stretch=canvas_items + aspect=expand），
## 所以这里改的是"窗口像素"，越高的分辨率越清晰，视野比例由 aspect 决定。
const RESOLUTION_LABELS := ["1280 × 720", "1600 × 900", "1920 × 1080", "2560 × 1440",
		"3440 × 1440（21:9）", "3840 × 2160", "跟随显示器"]
const RESOLUTION_SIZES := [Vector2i(1280, 720), Vector2i(1600, 900), Vector2i(1920, 1080),
		Vector2i(2560, 1440), Vector2i(3440, 1440), Vector2i(3840, 2160), Vector2i.ZERO]
var resolution_index := 2

const UI_SCALE_LABELS := ["80%", "90%", "100%", "110%", "125%"]
const UI_SCALE_VALUES := [0.8, 0.9, 1.0, 1.1, 1.25]
## 界面按 1600x900 设计；窗口小于它时自动缩小，大于它时自动放大，避免小屏看不清。
const UI_DESIGN_SIZE := Vector2(1600.0, 900.0)
const FPS_CAP_LABELS := ["30", "60", "120", "240", "无上限"]
const FPS_CAP_VALUES := [30, 60, 120, 240, 0]
var fps_cap_index := 4
var ui_scale_index := 2


var shadow_quality := 2
var gi_mode := 0
var fog_quality := 1
var aa_mode := 1
## 光线追踪模式（GPU 光线步进）：SDFGI 漫反射光线 + SSIL + 高步进 SSR。
## 说明：Godot 4.7 的 Forward+ 场景渲染器没有硬件 RT 核心（DXR/VK_KHR_ray_tracing）接入，
## 引擎只暴露了底层 RenderingDevice 的 BLAS/TLAS 接口，需要自写整套渲染器才能用。
## 这里用的是引擎内置、MIT 许可的 GPU 光线步进方案——全部效果都是"从像素发出一条射线去求交"，
## 属于软件光追路线，不是 RT 核心。打开后 GI/反射质量拉满，开销也最大。
var rt_mode := false
## GPU 加速总开关：关掉后停用 SDFGI / SSIL / 体积雾 / SSR 这些 GPU 重负载效果，
## 只保留 SSAO + 泛光。体积雾与 SSR 都挂在这个开关下，关掉等于把画面压回扁平。
## 显卡型号和驱动信息由 GpuBoot 在启动时探测并写在这里。
var gpu_accel := true

## 显卡选择：-1 自动（系统默认），>=0 对应 Vulkan/Godot 枚举到的设备序号，
## 通过命令行 --gpu-index N 在下次启动生效（笔记本双显卡时用来强制独显）。
## 提前加载：进入主菜单时先把四张地图与任务/Boss/训练场用到的着色器编译好，
## 只编译着色器、不编译光影；玩家点开模式选择后再补光影那一批。
## 默认开启，低配机或嫌主菜单等得久可以在设置里关掉。
var preload_enabled := true
var gpu_index := -1
var gpu_adapter := ""
var gpu_vendor := ""
var gpu_api := ""
## 启动时探测到软件渲染器（llvmpipe / SwiftShader）时为 true，设置页会红字提示。
var gpu_software := false

## 操作设置：鼠标灵敏度倍率（1.0 = 默认）与基础视野角度。
## 两者都只影响手感，不参与任何数值计算。
var mouse_sens_mult := 1.0
var fov_setting := 80.0

## 联机显示名：存在 user://settings.cfg 的 [player] name，最长 PLAYER_NAME_MAX 个字符。
## 只用于大厅房间列表 / 计分板 / 队友头顶标签，不参与任何结算。
const PLAYER_NAME_MAX := 12
const PLAYER_NAME_DEFAULT := "指挥官"
var player_name := PLAYER_NAME_DEFAULT


## 全局界面字体：霞鹜文楷 Screen（OFL 1.1），比引擎默认的 Open Sans 圆、像人写的。
## 走 ThemeDB.fallback_font 而不是 project.godot 的 gui/theme/custom_font：
## 那个文件有多人同时在改，且运行时设置能覆盖启动阶段已建的控件。
const UI_FONT_PATH := "res://assets/fonts/LXGWWenKaiScreen.ttf"


func _ready() -> void:
	_apply_ui_font()
	_load_armory()
	_grant_starting_kit()
	_ensure_ammo_stock()
	_ensure_medical_stock()
	_load_devices()
	load_quality()
	apply_display_mode()
	apply_ui_scale()
	if not get_tree().root.size_changed.is_connected(_on_root_size_changed):
		get_tree().root.size_changed.connect(_on_root_size_changed)
	load_player_name()
	load_bindings()
	profile.load_from_disk()
	daily.load_or_roll()
	campaign.load_from_disk()
	career.load_from_disk()


## 字体缺失时静默退回引擎默认，不能因此让启动失败。
func _apply_ui_font() -> void:
	if not ResourceLoader.exists(UI_FONT_PATH):
		push_warning("界面字体缺失：" + UI_FONT_PATH)
		return
	var f := load(UI_FONT_PATH) as Font
	if f == null:
		return
	ThemeDB.fallback_font = f


## 换存档槽后把按槽保存的成长数据整套重读一遍。
## 不重读的话，在大厅和部署台看到的还是上一档的等级、买断与生涯进度。
func reload_progress_for_slot() -> void:
	profile.load_from_disk()
	daily.load_or_roll()
	campaign.load_from_disk()
	career.load_from_disk()
	_load_armory()
	_load_devices()


## 删掉一档之后回到全新档：钱、等级、生涯、军械库、设备、本局临时状态全部清空。
## 调用前存档文件必须已经删掉，否则 load 会把旧值读回来。
## 这里不调 career_abort()：它会顺手 save()，把刚删掉的 career 文件又写回去。
func reset_slot_defaults() -> void:
	career_contract = {}
	career_deposit = 0
	career_deposit_paid = false
	career_setup_fee = 0
	insurance_clear()
	_run_loot.clear()
	_run_weapons.clear()
	_run_settling = false
	career_resuming = false
	career_pending = false
	career_auto_deploy = false
	continue_auto_deploy = false
	credits = 18000
	kills = 0
	mission_reward = 0
	inventory = {}
	_damaged_counts = {}
	deployed_weapon_ids.clear()
	deployed_slot_keys.clear()
	profile = ProgressionScript.new()
	daily = DailyTasksScript.new()
	campaign = CampaignScript.new()
	career = CareerStateScript.new()
	reload_progress_for_slot()
	# 把默认值落盘：这一档从此是一份干净的新进度，不再是"空槽"。
	profile.save()
	daily.save()
	campaign.save()
	career.save()
	_save_armory()
	_save_devices()


## 画质档位：读 user://settings.cfg 的 [video] quality。测试场景可跳读写。
func load_quality() -> void:
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		# 一次性迁移到"安全默认"：本机 6G 显存跑全屏 + 极高画质会在启动
		# 分配 SDFGI 级联时 VkResult -2（显存不足）直接崩溃。
		# 只做一次，之后玩家在设置里怎么调都尊重玩家。
		if not bool(cfg.get_value("video", "safe_defaults_v1", false)):
			cfg.set_value("video", "quality", 0)
			cfg.set_value("video", "display_mode", 2)
			cfg.set_value("video", "gpu_accel", false)
			cfg.set_value("video", "shadow", 0)
			cfg.set_value("video", "gi", 0)
			cfg.set_value("video", "fog", 0)
			cfg.set_value("video", "aa", 0)
			cfg.set_value("video", "rt", false)
			cfg.set_value("video", "safe_defaults_v1", true)
			cfg.save("user://settings.cfg")
		# 第二次迁移：v1 那套把一切压到最省，画面发平（无太阳阴影、无体积雾、无抗锯齿，
		# 渲染分辨率只有 0.67 倍）。这里只升级"玩家没动过"的 v1 存档——逐个字段比对
		# v1 写进去的指纹，任何一项不同就当作玩家自己调过，绝不覆盖他的选择。
		# 升级后的组合是"视觉优先"：高档细节 + 4 级联太阳阴影 + TAA + 薄雾，
		# 仍然不开 SDFGI 与光追，显存风险和 v1 一样。
		var untouched_v1 := not bool(cfg.get_value("video", "safe_defaults_v2", false)) \
				and int(cfg.get_value("video", "quality", -1)) == 0 \
				and int(cfg.get_value("video", "shadow", -1)) == 0 \
				and int(cfg.get_value("video", "gi", -1)) == 0 \
				and int(cfg.get_value("video", "fog", -1)) == 0 \
				and int(cfg.get_value("video", "aa", -1)) == 0 \
				and not bool(cfg.get_value("video", "gpu_accel", true)) \
				and not bool(cfg.get_value("video", "rt", true))
		if untouched_v1:
			cfg.set_value("video", "quality", 2)
			cfg.set_value("video", "shadow", 2)
			cfg.set_value("video", "gi", 0)
			cfg.set_value("video", "fog", 1)
			cfg.set_value("video", "aa", 1)
			cfg.set_value("video", "gpu_accel", true)
			cfg.set_value("video", "safe_defaults_v2", true)
			cfg.save("user://settings.cfg")
		quality_level = clampi(int(cfg.get_value("video", "quality", 2)), 0, 3)
		vsync_enabled = bool(cfg.get_value("video", "vsync", false))
		mouse_sens_mult = clampf(float(cfg.get_value("input", "sensitivity", 1.0)), 0.4, 2.5)
		fov_setting = clampf(float(cfg.get_value("video", "fov", 80.0)), 70.0, 100.0)
		# 高级选项缺省时按当前画质档推导：老存档没有这些键，不能直接落到 0。
		var defaults := _preset_defaults(quality_level)
		shadow_quality = clampi(int(cfg.get_value("video", "shadow", defaults["shadow"])), 0, 2)
		gi_mode = clampi(int(cfg.get_value("video", "gi", defaults["gi"])), 0, 2)
		fog_quality = clampi(int(cfg.get_value("video", "fog", defaults["fog"])), 0, 2)
		aa_mode = clampi(int(cfg.get_value("video", "aa", defaults["aa"])), 0, 2)
		# 老存档缺这一项时也落到窗口化：全屏 + 高画质在这台机器上会 OOM。
		display_mode = clampi(int(cfg.get_value("video", "display_mode", 2)), 0, 2)
		fps_cap_index = clampi(int(cfg.get_value("video", "fps_cap", 4)), 0, 4)
		ui_scale_index = clampi(int(cfg.get_value("video", "ui_scale", 2)), 0, UI_SCALE_VALUES.size() - 1)
		resolution_index = clampi(int(cfg.get_value("video", "resolution", 2)), 0,
				RESOLUTION_SIZES.size() - 1)
		rt_mode = bool(cfg.get_value("video", "rt", false))
		lobby_live_bg = bool(cfg.get_value("video", "lobby_live_bg", true))
		gpu_accel = bool(cfg.get_value("video", "gpu_accel", true))
		gpu_index = clampi(int(cfg.get_value("video", "gpu_index", -1)), -1, 15)
		preload_enabled = bool(cfg.get_value("video", "preload", true))


## 画质档 → 四项高级选项的预设值。改档时四项一起重置，避免"极高画质 + 关阴影"这种矛盾组合。
func _preset_defaults(level: int) -> Dictionary:
	match clampi(level, 0, 3):
		0:
			return {"shadow": 0, "gi": 0, "fog": 0, "aa": 0}
		1:
			return {"shadow": 1, "gi": 0, "fog": 1, "aa": 1}
		2:
			return {"shadow": 2, "gi": 1, "fog": 2, "aa": 1}
		_:
			return {"shadow": 2, "gi": 2, "fog": 2, "aa": 2}


## 大厅背景开关：大厅读这个值决定挂实时实景还是矢量背景。写盘走 _save_video。
func set_lobby_live_bg(on: bool) -> void:
	lobby_live_bg = on
	_save_video()


func set_quality(level: int) -> void:
	quality_level = clampi(level, 0, 3)
	var defaults := _preset_defaults(quality_level)
	shadow_quality = int(defaults["shadow"])
	gi_mode = int(defaults["gi"])
	fog_quality = int(defaults["fog"])
	aa_mode = int(defaults["aa"])
	_save_video()
	_refresh_graphics()


## 单项光影选项。key: shadow / gi / fog / aa / gpu_accel / gpu_index。
## 写完立刻让 LightControl 应用一次，不用等 1 秒轮询。
func set_graphics_option(key: String, value) -> void:
	match key:
		"shadow":
			shadow_quality = clampi(int(value), 0, 2)
		"gi":
			gi_mode = clampi(int(value), 0, 2)
		"fog":
			fog_quality = clampi(int(value), 0, 2)
		"aa":
			aa_mode = clampi(int(value), 0, 2)
		"rt":
			rt_mode = bool(value)
			# 光追模式至少要有 SDFGI + SSIL；反射由 LightControl 单独拉满。
			if rt_mode:
				gi_mode = 2
		"gpu_accel":
			gpu_accel = bool(value)
		"gpu_index":
			gpu_index = clampi(int(value), -1, 15)
		"preload":
			preload_enabled = bool(value)
		_:
			return
	_save_video()
	_refresh_graphics()


func _save_video() -> void:
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("video", "quality", quality_level)
	cfg.set_value("video", "shadow", shadow_quality)
	cfg.set_value("video", "gi", gi_mode)
	cfg.set_value("video", "fog", fog_quality)
	cfg.set_value("video", "aa", aa_mode)
	cfg.set_value("video", "rt", rt_mode)
	cfg.set_value("video", "lobby_live_bg", lobby_live_bg)
	cfg.set_value("video", "gpu_accel", gpu_accel)
	cfg.set_value("video", "gpu_index", gpu_index)
	cfg.set_value("video", "preload", preload_enabled)
	cfg.set_value("video", "vsync", vsync_enabled)
	cfg.set_value("video", "display_mode", display_mode)
	cfg.set_value("video", "fps_cap", fps_cap_index)
	cfg.set_value("video", "ui_scale", ui_scale_index)
	cfg.set_value("video", "resolution", resolution_index)
	cfg.save("user://settings.cfg")


func _refresh_graphics() -> void:
	var light := get_node_or_null("/root/LightControl")
	if light != null and light.has_method("apply_now"):
		light.apply_now()


## 垂直同步开关：切换后立刻生效，并写进 settings.cfg。
## 显示模式切换。无边框窗口 = 普通窗口去掉边框并铺满当前屏幕，
## 这样切出去不会像全屏那样把游戏挂起，也不会有标题栏挡住边。
## 帧率上限对应的实际值（0 = 不限）。
func fps_cap_value() -> int:
	return int(FPS_CAP_VALUES[clampi(fps_cap_index, 0, FPS_CAP_VALUES.size() - 1)])


## 界面大小：只放大/缩小 HUD 与菜单，不影响 3D 渲染分辨率。
func set_ui_scale(index: int) -> void:
	# 界面大小不闪窗口、也不可能把玩家坑死，改了就立刻生效并存盘（不走草稿）。
	ui_scale_index = clampi(index, 0, UI_SCALE_VALUES.size() - 1)
	apply_ui_scale()
	_save_video()


func apply_ui_scale() -> void:
	if DisplayServer.get_name() == "headless" or get_tree() == null:
		return
	var win := get_tree().root
	if win == null:
		return
	win.content_scale_factor = ui_scale_factor()


## 实际缩放系数 = 分辨率自适应 × 玩家手动倍率。
func ui_scale_factor() -> float:
	var px := DisplayServer.window_get_size()
	if px.x <= 0 or px.y <= 0:
		px = Vector2i(1600, 900)
	var auto := minf(float(px.x) / UI_DESIGN_SIZE.x, float(px.y) / UI_DESIGN_SIZE.y)
	auto = clampf(auto, 0.7, 1.8)
	return clampf(auto * float(UI_SCALE_VALUES[ui_scale_index]), 0.5, 2.4)


## 窗口尺寸变化时重新算界面缩放（分屏、拖窗口、改分辨率都会触发）。
func _on_root_size_changed() -> void:
	apply_ui_scale()


## 设置草稿：玩家在设置页里的修改先只改字段，点「应用」才真正生效并存盘。
## 主要防「改分辨率/显示模式后黑屏又改不回来」。
var settings_draft := false
var _draft_snapshot: Dictionary = {}


func begin_settings_draft() -> void:
	if settings_draft:
		return
	settings_draft = true
	_draft_snapshot = {
		"display_mode": display_mode,
		"resolution": resolution_index,
		"fps_cap": fps_cap_index,
		"ui_scale": ui_scale_index,
		"vsync": vsync_enabled,
	}


func commit_settings_draft() -> void:
	if not settings_draft:
		return
	settings_draft = false
	_draft_snapshot.clear()
	apply_display_mode()
	apply_ui_scale()
	_save_video()
	if not vsync_enabled:
		Engine.max_fps = fps_cap_value()


func revert_settings_draft() -> void:
	if _draft_snapshot.is_empty():
		settings_draft = false
		return
	display_mode = int(_draft_snapshot.get("display_mode", display_mode))
	resolution_index = int(_draft_snapshot.get("resolution", resolution_index))
	fps_cap_index = int(_draft_snapshot.get("fps_cap", fps_cap_index))
	ui_scale_index = int(_draft_snapshot.get("ui_scale", ui_scale_index))
	vsync_enabled = bool(_draft_snapshot.get("vsync", vsync_enabled))
	settings_draft = false
	_draft_snapshot.clear()
	apply_display_mode()
	apply_ui_scale()
	if not vsync_enabled:
		Engine.max_fps = fps_cap_value()


## 帧率上限：垂直同步开着时由 vsync 管，这里不改 max_fps；关着时直接写到引擎。
func set_fps_cap(index: int) -> void:
	# 帧率上限同样即时生效 + 存盘。
	fps_cap_index = clampi(index, 0, FPS_CAP_VALUES.size() - 1)
	_save_video()
	if not vsync_enabled:
		Engine.max_fps = fps_cap_value()


func set_display_mode(mode: int) -> void:
	display_mode = clampi(mode, 0, 2)
	if settings_draft:
		return
	apply_display_mode()
	_save_video()


## 当前选择的分辨率；"跟随显示器"直接用主屏尺寸。
func resolution_size() -> Vector2i:
	var preset: Vector2i = RESOLUTION_SIZES[clampi(resolution_index, 0, RESOLUTION_SIZES.size() - 1)]
	if preset == Vector2i.ZERO:
		return DisplayServer.screen_get_size(DisplayServer.window_get_current_screen())
	return preset


## 分辨率只影响窗口化/无边框；全屏永远铺满当前显示器（引擎自己处理缩放）。
func set_resolution(index: int) -> void:
	resolution_index = clampi(index, 0, RESOLUTION_SIZES.size() - 1)
	if settings_draft:
		return
	apply_display_mode()
	_save_video()


func apply_display_mode() -> void:
	if DisplayServer.get_name() == "headless":
		return
	var screen := DisplayServer.window_get_current_screen()
	var screen_size := DisplayServer.screen_get_size(screen)
	var screen_pos := DisplayServer.screen_get_position(screen)
	match display_mode:
		0:
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			# 选具体分辨率就用独占全屏：Godot 里独占全屏下改窗口尺寸才会真正切换显示分辨率。
			# 选「跟随显示器」则用普通全屏，保持桌面原生分辨率，避免来回切模式黑屏。
			# 全屏切独占会黑一下（这是玩家要的效果），但 Godot 没有"改显示器分辨率"的
			# API：window_set_size 在独占全屏里会被忽略。真正的"低分辨率"由
			# apply_render_resolution() 用视口缩放做，画面会按所选分辨率渲染再拉满。
			if resolution_index < RESOLUTION_SIZES.size() - 1:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
			else:
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		1:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, true)
			DisplayServer.window_set_position(screen_pos)
			DisplayServer.window_set_size(screen_size)
		_:
			DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			# 窗口化时用选好的分辨率；超过当前屏幕就等比缩到 90% 内，避免窗口伸出屏幕。
			var want := resolution_size()
			var limit := Vector2i(int(screen_size.x * 0.9), int(screen_size.y * 0.9))
			if want.x > limit.x or want.y > limit.y:
				var fit := minf(float(limit.x) / float(want.x), float(limit.y) / float(want.y))
				want = Vector2i(int(want.x * fit), int(want.y * fit))
			DisplayServer.window_set_size(want)
			DisplayServer.window_set_position(screen_pos + (screen_size - want) / 2)
	apply_render_resolution()


## 渲染分辨率：全屏/无边框下按所选分辨率渲染整帧再放大到窗口，
## 效果等同于"改分辨率"（画面更糊、GPU 更省），但显示器模式不变、不会黑屏。
func apply_render_resolution() -> void:
	if DisplayServer.get_name() == "headless" or get_tree() == null:
		return
	var win := get_tree().root
	if win == null:
		return
	var native := DisplayServer.screen_get_size()
	var target := resolution_size()
	var low_res := display_mode != 2 \
			and resolution_index < RESOLUTION_SIZES.size() - 1 \
			and (target.x < native.x or target.y < native.y)
	if low_res:
		win.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
		win.content_scale_size = target
		win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
		win.content_scale_factor = ui_scale_factor()
	else:
		win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
		win.content_scale_size = Vector2i.ZERO
		win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
		win.content_scale_factor = ui_scale_factor()


func set_vsync(enabled: bool) -> void:
	vsync_enabled = enabled
	if settings_draft:
		return
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("video", "vsync", vsync_enabled)
	cfg.save("user://settings.cfg")


## 显示名清洗：去掉首尾空白与换行/制表符，超长截断。
## 空名字回退默认名——房间列表里不允许出现空行。
static func sanitize_player_name(raw: String) -> String:
	var clean := raw.replace("\n", " ").replace("\r", " ").replace("\t", " ")
	clean = clean.strip_edges()
	if clean.length() > PLAYER_NAME_MAX:
		clean = clean.substr(0, PLAYER_NAME_MAX)
	if clean == "":
		return PLAYER_NAME_DEFAULT
	return clean


## 读 settings.cfg 里的 [player] name；没有就保持默认名。
func load_player_name() -> void:
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") == OK:
		player_name = sanitize_player_name(
				String(cfg.get_value("player", "name", PLAYER_NAME_DEFAULT)))


## 改显示名并落盘。联机时的广播由 Net.set_player_name 负责，这里只管本地状态。
func set_player_name(value: String) -> void:
	player_name = sanitize_player_name(value)
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("player", "name", player_name)
	cfg.save("user://settings.cfg")


func set_mouse_sens(value: float) -> void:
	mouse_sens_mult = clampf(value, 0.4, 2.5)
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("input", "sensitivity", mouse_sens_mult)
	cfg.save("user://settings.cfg")


func set_fov(value: float) -> void:
	fov_setting = clampf(value, 70.0, 100.0)
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("video", "fov", fov_setting)
	cfg.save("user://settings.cfg")


## 按键映射落盘：每个 action 存一行 "key:87" / "mouse:1"。
## 只存玩家改过的动作，没改过的继续用 project.godot 里的默认值。
func save_binding(action: String, binding: String) -> void:
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.load("user://settings.cfg")
	cfg.set_value("bindings", action, binding)
	cfg.save("user://settings.cfg")


## 启动时把存过的绑定盖回 InputMap。必须在任何读取输入的节点之前跑，
## 所以放在 autoload 的 _ready 里。
func load_bindings() -> void:
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	if cfg.load("user://settings.cfg") != OK:
		return
	if not cfg.has_section("bindings"):
		return
	for action in cfg.get_section_keys("bindings"):
		if not InputMap.has_action(action):
			continue
		var event := _decode_binding(String(cfg.get_value("bindings", action, "")))
		if event == null:
			continue
		InputMap.action_erase_events(action)
		InputMap.action_add_event(action, event)


func _decode_binding(raw: String) -> InputEvent:
	var parts := raw.split(":", true, 1)
	if parts.size() != 2:
		return null
	var value := int(parts[1])
	if parts[0] == "key":
		var key := InputEventKey.new()
		key.physical_keycode = value
		return key
	if parts[0] == "mouse":
		var button := InputEventMouseButton.new()
		button.button_index = value
		return button
	return null


## 当前档位是否允许"省细节"的简化（楼梯斜面、少树、无室内灯阴影）。
func quality_is_low() -> bool:
	return quality_level <= 1


## 旧存档里只有 ammo_556 / ammo_762 这类旧 id，_grant_starting_kit 因为 inventory
## 非空会直接返回，导致升级后玩家一把枪都没子弹。
## 只要背包里一件 ammo_* 都没有，就按口径补一份默认弹种。
func _ensure_ammo_stock() -> void:
	for raw_id in inventory:
		if String(raw_id).begins_with("ammo_"):
			return
	_grant_starter_ammo()


## 旧存档（医疗系统上线前创建）的背包里一件医疗品都没有，背包里点不到任何药。
## 和 _ensure_ammo_stock 同一套思路：只在四种医疗品全空时补一份最小配额。
## 代价是玩家把药全用光后重开一局会重新领到，属于刻意的保底，不当作漏洞修。
func _ensure_medical_stock() -> void:
	for id: String in ["medkit", "bandage", "splint", "painkiller"]:
		if item_count(id) > 0:
			return
	add_item("medkit", 1)
	add_item("bandage", 2)


## 按 STARTER_AMMO 发默认弹种。真实弹种 id 由 Items 负责，这里不写死型号。
func _grant_starter_ammo() -> void:
	for raw_caliber in STARTER_AMMO:
		var caliber_id: String = String(raw_caliber)
		var ammo_id: String = String(Items.default_ammo_for_caliber(caliber_id))
		if ammo_id == "":
			continue
		add_item(ammo_id, int(STARTER_AMMO[caliber_id]))


func can_afford(cost: int) -> bool:
	if not economy_enabled or infinite_funds:
		return true
	return credits >= cost


func spend(cost: int) -> bool:
	if not can_afford(cost):
		return false
	# 无限资金模式（PVP/死亡竞赛/训练场）只解锁不扣真实余额，
	# 否则 HUD 显示 $∞ 但账户在后台被扣空。
	if economy_enabled and not infinite_funds:
		credits -= cost
	return true


## 部署台买断后立刻落盘。读档发生在每次进入对局时（main._ready），
## 不落盘的话配件拥有权与余额会在下一次进部署台时回滚成上一局的值。
## 训练场 / PVP / 死亡竞赛是无限资金的临时对局，免费买断不写永久存档。
func persist_progress() -> bool:
	if infinite_funds or skip_save_load:
		return false
	if DisplayServer.get_name() == "headless":
		return false
	if Net.online():
		return false
	return SaveSystem.save()


func earn(amount: int) -> void:
	if economy_enabled:
		credits += amount


func equipment_cost() -> int:
	# 配置台在部署前调用 spend(equipment_cost())；装备费用改由
	# charge_deployment() 统一按最终配装收取，这里保持 0 避免重复扣款。
	return 0


# ================================================================ 任务与结算

## 新任务开始时清零本局统计，资金、库存和配装保留。
func begin_mission() -> void:
	kills = 0
	mission_reward = 0
	objective_bonus = 0
	mission_items.clear()
	# 整场/整任务重开：上一场残留的"下一小局配件覆盖"不能带进新一场。
	next_round_attachments.clear()
	mission_started_msec = Time.get_ticks_msec()
	# 每日任务的词条全部按"本局"算，新一局必须从零开始。
	daily_reload_used = false
	daily_support_used = false
	daily_nvg_used = false
	daily_shot_pistol = false
	daily_shot_moving = false
	daily_shot_distance = -1.0
	dm_cycle_flipped = false
	boss_enrage_msec = 0
	dm_player_kills = 0
	dm_ai_kills = 0
	_settled_kill_ids.clear()
	# 新一局重新领插板/面罩：上一局打碎的板和裂开的面罩不带进下一局。
	player_loadout.reset_durability()
	normalize_ammo_stacks()


## 死亡竞赛初始配装：只有一把手枪 + 两个弹匣，其余装备全部清空。
## 空投里的枪/甲/盔靠捡取获得，部署台不参与配装。
func reset_deathmatch_loadout() -> void:
	optic_device = ""
	equipped_device = ""
	carried_ammo_weight = 0.0
	player_loadout.ammo_type = ""
	dm_nvg_unlocked = false
	dm_thermal_unlocked = false
	inventory.clear()
	# 档位也要清：死斗塞进来的残破件记录若跨局留着，下次生涯买来的完好品会被当成残破件。
	_damaged_counts.clear()
	attachments_by_weapon.clear()
	equipped_attachments.clear()
	carried_optics.clear()
	player_loadout.set_carrier("carrier_none")
	player_loadout.set_helmet("helmet_none")
	player_loadout.set_mask("mask_none")
	player_loadout.set_headset("headset_none")
	player_loadout.set_plate_parts([])
	player_loadout.set_rig("rig_none")
	for id in THROWABLE_IDS:
		deployed_throwables[id] = 0
	for id in MEDICAL_IDS:
		deployed_medical[id] = 0
	deployed_weapon_ids = ["pistol"]
	deployed_slot_keys = ["sidearm"]
	ammo_per_slot = {
		"sidearm": {"type": Items.default_ammo_for_caliber("9mm"), "magazines": 1},
	}


## 当前这局是不是死亡竞赛：联机按房间模式，单机按 session_mode。
## 单人死亡竞赛跑在同一套 main.tscn 里，靠这个判定换开局配装、重生规则与胜负。
func is_deathmatch() -> bool:
	if Net.online():
		return Net.game_mode == "deathmatch"
	return session_mode == "deathmatch"


# ================================================================ 战役

## 战役只跑单机。联机房间不能把别人的章节进度卷进来。
func campaign_active() -> bool:
	return campaign != null and campaign.run_active and not Net.online()


func campaign_chapter() -> Dictionary:
	return campaign.active()


## 大厅点章节时调用：把章节的地图/时段/派系/人数钉进本局字段，
## 再套上固定配装。真正加载场景由大厅切 main.tscn。
func start_campaign_chapter(id: String) -> bool:
	if Net.online():
		return false
	if not campaign.start_chapter(id):
		return false
	var ch := campaign.active()
	training_range = false
	session_mode = "coop"
	pvp_spawn_chosen = false
	mission_op = true
	boss_wars = bool(ch.get("boss", false))
	map_id = String(ch.get("map_id", "ruined"))
	custom_map_name = "custom"
	map_size = String(ch.get("map_size", "medium"))
	time_mode = String(ch.get("time_mode", "day"))
	night_mode = bool(ch.get("night", false))
	lights_enabled = true
	faction_id = String(ch.get("faction", "irregular"))
	enemy_count_override = int(ch.get("enemy_count", -1))
	# 同一章重玩时废墟布局保持一致，和固定配装/固定目标一起做成"这一关"。
	LevelBuilder.forced_seed = 7300 + campaign.chapter_index(id) * 131
	apply_campaign_loadout()
	return true


## 把章节 loadout 写进本局配装字段。不写背包（弹药/医疗由部署台发），
## 只写护甲、武器槽、弹种配置和配件。
func apply_campaign_loadout() -> void:
	var ch := campaign.active()
	if ch.is_empty():
		return
	var lo: Dictionary = ch.get("loadout", {})
	var slots: Dictionary = lo.get("slots", {})
	player_loadout.set_carrier(String(lo.get("carrier", "carrier_light")))
	player_loadout.set_plate_material(String(lo.get("plate_material", "composite")))
	player_loadout.set_plate_level(int(lo.get("plate_level", 2)))
	var parts: Array[String] = []
	player_loadout.set_plate_parts(parts)
	player_loadout.fill_plates()
	player_loadout.set_helmet(String(lo.get("helmet", "helmet_none")))
	player_loadout.set_mask(String(lo.get("mask", "mask_none")))
	player_loadout.set_headset(String(lo.get("headset", "headset_none")))
	player_loadout.set_rig(String(lo.get("rig", "rig_light")))
	var device := String(lo.get("device", ""))
	equipped_device = device
	optic_device = device
	carried_optics.clear()
	attachments_by_weapon.clear()
	var fixed_atts: Dictionary = lo.get("attachments", {})
	for wid in fixed_atts:
		attachments_by_weapon[String(wid)] = (fixed_atts[wid] as Dictionary).duplicate(true)
	deployed_weapon_ids.clear()
	deployed_slot_keys.clear()
	for key in ["large1", "large2", "sidearm"]:
		var wid := String(slots.get(key, ""))
		if wid == "":
			continue
		deployed_weapon_ids.append(wid)
		deployed_slot_keys.append(key)
	var ammo: Dictionary = lo.get("ammo", {})
	ammo_per_slot = {}
	for key in ammo:
		var cfg: Dictionary = ammo[key]
		ammo_per_slot[String(key)] = {
			"type": String(cfg.get("type", "")),
			"magazines": int(cfg.get("magazines", 5)),
			"loose": int(cfg.get("loose", 0)),
		}
	for id in THROWABLE_IDS:
		deployed_throwables[id] = int(lo.get("throwables", {}).get(id, 0))
	for id in MEDICAL_IDS:
		deployed_medical[id] = int(lo.get("medical", {}).get(id, 0))


# ---- PVP 预设模式 ----

## 主机选定预设后落到这里（客户端由 _sync_world 写）；写完立刻裁剪当前配装，
## 免得界面上还挂着一把本局根本带不上的枪。
func set_match_rules(rules: Dictionary) -> void:
	match_rules = rules.duplicate(true) if typeof(rules) == TYPE_DICTIONARY else {}
	prune_loadout_to_match_rules()


## 这套预设允许这把枪吗。空规则 / 没写 weapons = 不限制。
func match_weapon_allowed(weapon_id: String) -> bool:
	var list: Array = match_rules.get("weapons", [])
	return true if list.is_empty() else list.has(weapon_id)


## 这套预设允许这个槽位吗。空规则 / 没写 slots = 三格都能填。
func match_slot_allowed(slot_key: String) -> bool:
	var list: Array = match_rules.get("slots", [])
	return true if list.is_empty() else list.has(slot_key)


func match_gear_allowed() -> bool:
	return bool(match_rules.get("allow_gear", true))


func match_throwables_allowed() -> bool:
	return bool(match_rules.get("allow_throwables", true))


func match_medical_allowed() -> bool:
	return bool(match_rules.get("allow_medical", true))


## 规则变了以后把已经配好的东西裁到合规：
## 不许的槽位/武器连着它的配件一起清，轻装对局直接脱掉全部护具，
## 不许的投掷物与医疗数量归零。重复调用是安全的（幂等）。
func prune_loadout_to_match_rules() -> void:
	var ids: Array[String] = []
	var keys: Array[String] = []
	for i in deployed_weapon_ids.size():
		var wid := String(deployed_weapon_ids[i])
		var key := String(deployed_slot_keys[i]) if i < deployed_slot_keys.size() else ""
		# 槽位和枪必须同时合规：手枪对局里把步枪塞进 sidearm 也要被挡掉。
		if not match_weapon_allowed(wid) or not match_slot_allowed(key):
			attachments_by_weapon.erase(wid)
			continue
		ids.append(wid)
		keys.append(key)
	deployed_weapon_ids = ids
	deployed_slot_keys = keys

	if not match_gear_allowed():
		var no_parts: Array[String] = []
		player_loadout.set_carrier("carrier_none")
		player_loadout.set_plate_parts(no_parts)
		player_loadout.set_helmet("helmet_none")
		player_loadout.set_mask("mask_none")
		player_loadout.set_headset("headset_none")
		player_loadout.set_rig("rig_none")
		equipped_device = ""
		optic_device = ""
		carried_optics.clear()
		equipped_equipment = ""
		carried_deployables.clear()
		support_carry_by_type.clear()

	if not match_throwables_allowed():
		for id in THROWABLE_IDS:
			deployed_throwables[id] = 0

	if not match_medical_allowed():
		for id in MEDICAL_IDS:
			deployed_medical[id] = 0


func campaign_loadout_ids() -> Array[String]:
	var out: Array[String] = []
	for wid in deployed_weapon_ids:
		out.append(String(wid))
	return out


## 章节通关：记录进度，四章全通时把一次性奖励加到资金。
## 技能点已删除，奖励全部折算进美金（见 Campaign.REWARD_CREDITS）。
## 返回 Campaign.complete_active() 的结果，main 用它决定 HUD 文案。
func complete_campaign_chapter() -> Dictionary:
	var res := campaign.complete_active()
	if res.is_empty():
		return {}
	var money := int(res.get("credits", 0))
	if money > 0:
		credits += money
	if money > 0:
		profile.save()
	return res


func abort_campaign_chapter() -> void:
	if campaign != null and campaign.run_active:
		campaign.end_run()


# ================================================================ 生涯合同

## 大厅接下合同 → 场景这边认领。存在 GameState 上是因为换场景会把大厅的节点销毁，
## 合同参数（地图/时段/人数）必须在 _ready 建图之前就位。
var career_pending := false
## 基地接下合同后直接进关：跳过部署台，配装用军火库那份。
## 由 MAIL 接单时置 true，部署台读到就自动出击并清掉，避免下一局被误跳。
var career_auto_deploy := false
## 大厅「继续游戏」选完槽后直接进关：跳过配置台，用存档里的配装。
## 由 _on_pick_save 置 true，部署台读到就自动出击并清掉。
var continue_auto_deploy := false
## 「继续游戏」恢复的是上次没打完的那一单：钱/押金上次已经扣过，这一局不能再收一次。
## 由 career_resume() 置 true，main._on_deployed 读到就不再走收费块。
var career_resuming := false


## 接单：把合同里的地图与时段写进本局设置，等部署完成再正式生效（career_begin）。
## 返回 false 表示当前不该接（训练场、联机房间）。
func career_plan(contract: Dictionary) -> bool:
	# 调用方可能直接把 const FIXED 里的只读合同行（或其它共享只读字典）传进来；
	# 本函数会写回 faction_id，先复制一份可写副本，避免 "Dictionary is in read-only state"。
	contract = contract.duplicate(true)
	if contract.is_empty():
		return false
	# 生涯已经走完（出结局或 60 张全完成）就不再受理，哪怕调用方手里还攥着旧合同。
	if career.is_finished():
		return false
	if training_range or Net.online():
		return false
	var scene: Dictionary = CareerContractsScript.scene_of(contract)
	map_id = String(scene.get("map_id", map_id))
	map_size = String(scene.get("map_size", map_size))
	night_mode = bool(scene.get("night", night_mode))
	career_contract = contract.duplicate(true)
	career_pending = true
	# 生涯合同按目标打，不走「杀光即赢」的清剿规则：开局就把任务行动打开，
	# 局内再由 main.gd 按合同 kind 钉死目标顺序（见 _request_mission_begin）。
	mission_op = true
	# Boss（含按节奏插入的额外遭遇）：普通 Boss 用 boss_squad，终局用 shadow_final 全阵容。
	# 普通合同：按幕赋派系（幕内固定、幕间变化），并清掉上一单的 Boss 战开关。
	var kind := String(career_contract.get("kind", ""))
	var slot := int(career_contract.get("slot", 0))
	if kind == "boss":
		faction_id = "shadow_final" if slot >= CareerContractsScript.CONTRACT_TOTAL else "boss_squad"
		boss_wars = true
	else:
		var act := clampi(CareerContractsScript.act_of(slot), 0, CAREER_ACT_FACTIONS.size() - 1)
		faction_id = String(CAREER_ACT_FACTIONS[act])
		boss_wars = false
	# 写回本局合同副本，供部署台 / 测试确认这一单的派系；调用方传入的只读表不回写。
	contract["faction_id"] = faction_id
	career_contract["faction_id"] = faction_id
	return true


## 出战前领合同：把「下一张」写进本局，并按当前配装估一份整备费与押金。
## setup_fee 由部署台传真实值；不传就按已选武器估价，保证 headless 自检也能跑通。
func career_begin(setup_fee := -1) -> Dictionary:
	# 新接的单不是"继续上一单"：收费要照常走。
	career_resuming = false
	# 射击场/死斗留下的佩戴记录不能带进生涯：不该拥有的设备当场摘掉。
	sanitize_equipped_device()
	# 上一局的拾取账本不跨局：这一局捡到的才算这一局的战利品。
	_run_loot.clear()
	_run_weapons.clear()
	_run_loadout_backup = {
		"ids": deployed_weapon_ids.duplicate(),
		"keys": deployed_slot_keys.duplicate(),
	}
	career_run_loot = 0
	career_run_intel = false
	career_deposit_paid = false
	_run_settling = false
	# 大厅已经 career_plan() 过就沿用那张合同，避免「大厅看到第 5 张、局内打第 6 张」。
	var planned := career_contract.duplicate(true)
	career.ensure_seed()
	var contract := planned if not planned.is_empty() else career.peek_contract()
	career_contract = contract
	career_pending = false
	career_auto_deploy = false
	# 部署台可能把「任务行动」关掉了：生涯合同必须有目标与撤离点，这里再兜一次。
	mission_op = true
	career_setup_fee = setup_fee if setup_fee >= 0 else _estimate_setup_fee()
	# 训练合同一律零成本：部署台可能已经按估价算过，这里再钉死一次。
	if career_training_planned():
		career_setup_fee = 0
	career_deposit = int(round(float(career_setup_fee) * CareerStateScript.deposit_rate(int(profile.level))))
	career.deposit = career_deposit
	# 保费与受保估值在出击那一刻锁死：局内再改配装不该影响理赔。
	career_gear_value = _estimate_gear_value()
	career_insurance_premium = insurance_premium()
	# 出击快照：关掉游戏后还能从这一单继续，而不是掉回清剿。
	career.run_contract = career_contract.duplicate(true)
	career.run_setup_fee = career_setup_fee
	career.run_deposit = career_deposit
	career.run_deposit_paid = career_deposit_paid
	career.run_insurance_ids = insurance_ids.duplicate()
	career.run_insurance_premium = career_insurance_premium
	career.run_gear_value = career_gear_value
	career.run_weapon_ids = deployed_weapon_ids.duplicate()
	career.run_slot_keys = deployed_slot_keys.duplicate()
	career.save()
	return contract


## 大厅展示用：按当前配装估这一单的成本与报酬。只读，不改任何状态，
## 真正扣钱在 career_begin()（部署完成那一刻）。
func career_preview(contract: Dictionary) -> Dictionary:
	var fee := _estimate_setup_fee()
	var rating := String(contract.get("rating", "D"))
	var pay: int = CareerContractsScript.settle_pay(fee, rating) if bool(contract.get("random", true)) else int(contract.get("pay", 0))
	if int(contract.get("slot", 0)) <= CareerContractsScript.TRAINING_COUNT:
		pay = 0
	return {
		"setup_fee": fee,
		"deposit": int(round(float(fee) * CareerStateScript.deposit_rate(int(profile.level)))),
		"pay": pay,
		"xp": int(contract.get("xp", 0)),
	}


## 没走部署台时（自检 / 命令行 / 大厅预览）的整备费：与真正扣款的 deployment_cost()
## 同一套算法，避免“预览一个价、出击另一个价”。
func _estimate_setup_fee() -> int:
	return deployment_setup_fee()


# ---- INS 保险 ----

## 幕一收尾（第 10 张主线合同完成）之后才解锁。
func insurance_unlocked() -> bool:
	return int(career.completed) >= InsuranceScript.UNLOCK_AFTER


## 本局受保的物资估值：自带的弹药 / 医疗 / 投掷物，不含租来的枪本体。
func _estimate_gear_value() -> int:
	var total := 0
	for raw_key in ammo_per_slot:
		var cfg := slot_ammo_config(String(raw_key))
		var magazines := int(cfg.get("magazines", 5))
		var loose := int(cfg.get("loose", 0))
		total += magazines * AMMO_DEPLOY_PRICE
		total += int(ceil(float(loose) / 30.0)) * AMMO_DEPLOY_PRICE
	for raw_id in MEDICAL_IDS:
		total += int(deployed_medical.get(String(raw_id), 0)) * medical_price_of(String(raw_id))
	for raw_id in THROWABLE_IDS:
		total += int(deployed_throwables.get(String(raw_id), 0)) * throwable_price_of(String(raw_id))
	return maxi(total, 0)


## 保单报价的计价基准：押金、受保物资、预计佣金。
func _insurance_basis() -> Dictionary:
	var fee := career_setup_fee if career_setup_fee > 0 else _estimate_setup_fee()
	var deposit := career_deposit if career_deposit > 0 else int(round(
		float(fee) * CareerStateScript.deposit_rate(int(profile.level))))
	var contract := career_contract if not career_contract.is_empty() else career.peek_contract()
	var rating := String(contract.get("rating", "D"))
	var pay: int = CareerContractsScript.settle_pay(fee, rating) if bool(contract.get("random", true)) else int(contract.get("pay", 0))
	if int(contract.get("slot", 0)) <= CareerContractsScript.TRAINING_COUNT:
		pay = 0
	return {"deposit": deposit, "gear_value": _estimate_gear_value(), "pay": pay}


## 六张保单当前报价：items 里每条都带 premium 与是否已选。
## equipment_value（被保枪械+配件估值）并入 basis，装备返还险按它计费。
func insurance_quote() -> Dictionary:
	var basis := _insurance_basis()
	basis["equipment_value"] = _equipment_insured_value()
	var streak := int(career.insurance_streak)
	var items: Array = []
	var total := 0
	for raw in InsuranceScript.POLICIES:
		var id := String(raw.get("id", ""))
		var amount := InsuranceScript.premium(id, int(basis["deposit"]),
			int(basis["gear_value"]), int(basis["pay"]), streak,
			int(basis["equipment_value"]))
		var selected := insurance_ids.has(id)
		items.append({
			"id": id, "name": String(raw.get("name", id)),
			"detail": String(raw.get("detail", "")),
			"premium": amount, "selected": selected,
		})
		if selected:
			total += amount
	return {
		"items": items, "total": total, "unlocked": insurance_unlocked(),
		"max": InsuranceScript.MAX_PER_RUN, "streak": streak,
		"streak_mult": InsuranceScript.streak_mult(streak), "basis": basis,
		"equipment_max": InsuranceScript.EQUIPMENT_MAX_PER_RUN,
		"equipment_items": _equipment_insured_items(),
	}


## 训练第 3 张：公司配发三卷便携铁丝网（单种上限正好 3 件）。
## 不配发的话闸门会按「带 0 件」直接放行，第 3 张刚进去就算完成。
func career_training_grant_kit() -> void:
	if not career_training_safe():
		return
	if int(career_contract.get("slot", 0)) != 3:
		return
	carried_deployables.clear()
	carried_deployables.append("wire_obstacle")
	carry_deployables = true
	equipped_deployable = "wire_obstacle"
	sync_carried_gear()


## 本局已选保单的保费合计。
func insurance_premium() -> int:
	if insurance_ids.is_empty():
		return 0
	return int(insurance_quote().get("total", 0))


## 部署实际要付的钱：整备费 + 保费。部署台显示与扣款都走这里。
func deploy_total_cost() -> int:
	return deployment_cost() + insurance_premium()


## 选 / 取消一张保单。返回 false = 没解锁、超上限或未知 id。
## 现金合同险沿用 MAX_PER_RUN=2；装备返还险单独限 EQUIPMENT_MAX_PER_RUN=1，
## 不占现金险名额（两类各算各的）。
func insurance_toggle(id: String) -> bool:
	if not InsuranceScript.has(id) or not insurance_unlocked():
		return false
	if insurance_ids.has(id):
		insurance_ids.erase(id)
		return true
	if id == "equipment":
		var eq_count := 0
		for raw_id in insurance_ids:
			if String(raw_id) == "equipment":
				eq_count += 1
		if eq_count >= InsuranceScript.EQUIPMENT_MAX_PER_RUN:
			return false
	else:
		var cash_count := 0
		for raw_id in insurance_ids:
			if String(raw_id) != "equipment":
				cash_count += 1
		if cash_count >= InsuranceScript.MAX_PER_RUN:
			return false
	insurance_ids.append(id)
	return true


func insurance_clear() -> void:
	insurance_ids.clear()
	career_insurance_premium = 0
	career_gear_value = 0


# ---- 装备返还险（塔科夫式）：阵亡后延迟 1 局原物返还 ----
# 队列独立于 save_system/career_state 存档，落在 user://insurance_return.json。
# 旧存档没有这份文件时按空队列处理，不影响任何旧字段。
const INSURANCE_RETURN_PATH := "user://insurance_return.json"
## 待返还队列：[{due_in: int, items: [{id, kind}]}]。due_in 每结算一局减 1，到 0 入库。
var insurance_returns: Array = []


## 被保标的估值：出击枪械按买断价、已装配件按标价（原厂 0 价件不计）。
func _equipment_insured_value() -> int:
	var total := 0
	for raw_wid in deployed_weapon_ids:
		total += weapon_price_of(String(raw_wid))
	for raw_wid in deployed_weapon_ids:
		var map: Dictionary = attachments_by_weapon.get(String(raw_wid), {})
		for slot in map:
			var aid := String(map[slot])
			if aid == "":
				continue
			total += maxi(0, int(Items.attachment(aid).get("price", 0)))
	return maxi(total, 0)


## 被保物品清单：枪 + 各枪已装的付费配件（去重），截断到 EQUIPMENT_ITEM_CAP。
func _equipment_insured_items() -> Array:
	var out: Array = []
	var seen: Dictionary = {}
	for raw_wid in deployed_weapon_ids:
		var wid := String(raw_wid)
		# 实物枪每一把都单独承保：两格带同款就赔两把（开局枪也照常列在清单里，
		# 与标的估值口径一致；阵亡时开局枪不扣实物，返还时不重复入库）。
		out.append({"id": wid, "kind": "weapon"})
		var map: Dictionary = attachments_by_weapon.get(wid, {})
		for slot in map:
			var aid := String(map[slot])
			if aid == "" or seen.has(aid):
				continue
			if int(Items.attachment(aid).get("price", 0)) <= 0:
				continue
			seen[aid] = true
			out.append({"id": aid, "kind": "attachment"})
	if out.size() > InsuranceScript.EQUIPMENT_ITEM_CAP:
		out.resize(InsuranceScript.EQUIPMENT_ITEM_CAP)
	return out


func _load_insurance_returns() -> void:
	insurance_returns = []
	if not FileAccess.file_exists(INSURANCE_RETURN_PATH):
		return
	var f := FileAccess.open(INSURANCE_RETURN_PATH, FileAccess.READ)
	if f == null:
		return
	var parsed: Variant = JSON.parse_string(f.get_as_text())
	f.close()
	if typeof(parsed) != TYPE_DICTIONARY:
		return
	var arr: Variant = (parsed as Dictionary).get("returns", [])
	if typeof(arr) != TYPE_ARRAY:
		return
	for raw in (arr as Array):
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var e: Dictionary = raw
		var items: Array = []
		for raw_item in (e.get("items", []) as Array):
			if typeof(raw_item) != TYPE_DICTIONARY:
				continue
			var it: Dictionary = raw_item
			var iid := String(it.get("id", ""))
			if iid != "":
				items.append({"id": iid, "kind": String(it.get("kind", "attachment"))})
		if not items.is_empty():
			insurance_returns.append({"due_in": maxi(0, int(e.get("due_in", 0))), "items": items})


func _save_insurance_returns() -> void:
	if skip_save_load or DisplayServer.get_name() == "headless":
		return
	var f := FileAccess.open(INSURANCE_RETURN_PATH, FileAccess.WRITE)
	if f == null:
		return
	f.store_string(JSON.stringify({"version": 1, "returns": insurance_returns}))
	f.close()


## 每次合同结算调用：队列倒计时减 1，到期的原物入物资库（库存计数）。
## 返回本次实际入库的件数，供结算面板显示。
func insurance_tick_returns() -> int:
	if insurance_returns.is_empty():
		_load_insurance_returns()
	var delivered := 0
	var kept: Array = []
	for raw in insurance_returns:
		var e: Dictionary = raw
		var due := int(e.get("due_in", 0)) - 1
		if due > 0:
			e["due_in"] = due
			kept.append(e)
			continue
		for raw_item in (e.get("items", []) as Array):
			var it: Dictionary = raw_item
			var iid := String(it.get("id", ""))
			if iid == "":
				continue
			if String(it.get("kind", "")) == "weapon":
				# 枪是实物：返还 = 补回一件（阵亡时扣掉的那份）。
				if WEAPON_IDS.has(iid) and not STARTER_WEAPONS.has(iid):
					owned_weapons.append(iid)
					_save_armory()
			elif String(it.get("kind", "")) == "gear":
				if gear_kind(iid) != "" and not STARTER_GEAR.has(iid):
					owned_gear.append(iid)
					_save_armory()
			else:
				add_item(iid, 1)
				if not equipped_attachments.has(iid):
					equipped_attachments.append(iid)
			delivered += 1
	insurance_returns = kept
	_save_insurance_returns()
	return delivered


func career_active() -> bool:
	return not career_contract.is_empty()


## 训练合同（1–4）正在准备或进行中：训练不收费、不扣押金，部署物由公司配发。
## career_pending 与 career_active 都算，部署台算钱和局内发装备共用这一条。
func career_training_planned() -> bool:
	return not career_contract.is_empty() \
		and String(career_contract.get("kind", "")) == "training"


## 上次退游戏时那一单还没结算：清剿存档里没有生涯信息，只能靠这份快照续上。
func career_has_live_run() -> bool:
	return career.has_active_run()


## 恢复快照里的那一单：地图、合同、押金、保险、带出去的枪全部还原。
## 押金与整备费在出击那一刻已经扣过，这里只还原状态，不碰钱。
func career_resume() -> bool:
	if not career_active() and not career.has_active_run():
		return false
	if training_range or Net.online():
		return false
	var contract: Dictionary = career.run_contract.duplicate(true)
	if contract.is_empty():
		return false
	var scene: Dictionary = CareerContractsScript.scene_of(contract)
	map_id = String(scene.get("map_id", map_id))
	map_size = String(scene.get("map_size", map_size))
	night_mode = bool(scene.get("night", night_mode))
	career_contract = contract
	career_setup_fee = career.run_setup_fee
	career_deposit = career.run_deposit
	career_deposit_paid = career.run_deposit_paid
	insurance_ids.clear()
	for policy in career.run_insurance_ids:
		insurance_ids.append(String(policy))
	career_insurance_premium = career.run_insurance_premium
	career_gear_value = career.run_gear_value
	deployed_weapon_ids.clear()
	for wid in career.run_weapon_ids:
		deployed_weapon_ids.append(String(wid))
	deployed_slot_keys.clear()
	for key in career.run_slot_keys:
		deployed_slot_keys.append(String(key))
	_run_loadout_backup = {
		"ids": deployed_weapon_ids.duplicate(),
		"keys": deployed_slot_keys.duplicate(),
	}
	_run_loot.clear()
	_run_weapons.clear()
	career_run_loot = 0
	career_run_intel = false
	_run_settling = false
	career_pending = false
	career_auto_deploy = false
	career_resuming = true
	mission_op = true
	# 续打同样要摘掉不归你的设备：快照不记佩戴记录，字段可能还停在射击场那件。
	sanitize_equipped_device()
	# 续打同样按合同重算派系：普通合同按幕固定，Boss 保留 boss_squad / 终局 shadow_final。
	var kind := String(career_contract.get("kind", ""))
	var slot := int(career_contract.get("slot", 0))
	if kind == "boss":
		faction_id = "shadow_final" if slot >= CareerContractsScript.CONTRACT_TOTAL else "boss_squad"
		boss_wars = true
	else:
		var act := clampi(CareerContractsScript.act_of(slot), 0, CAREER_ACT_FACTIONS.size() - 1)
		faction_id = String(CAREER_ACT_FACTIONS[act])
		boss_wars = false
	career_contract["faction_id"] = faction_id
	return true


## 训练合同（前 4 张）局内免伤：中弹有反馈但不掉血、不进倒地。
## 只免「战斗伤害」，不免疫越界判叛徒这类规则惩罚（player.take_damage 的 ignore_invincible）。
func career_training_safe() -> bool:
	if not career_active():
		return false
	return String(career_contract.get("kind", "")) == "training"


## 合同结算，唯一入口：钱、经验、情报、押金、责任账单、结局全在这里算。
## 成功：押金全退 + 佣金 + 经验；失败：押金没收 + 记一笔责任扣款（下次周结算划走）。
func career_settle(cleared: bool, setup_fee := -1, rating := "", stats: Dictionary = {}) -> Dictionary:
	var contract := career_contract.duplicate(true)
	if contract.is_empty():
		return {}
	_run_settling = true
	var fee := setup_fee if setup_fee >= 0 else career_setup_fee
	if rating == "":
		rating = String(contract.get("rating", "D"))
	var out := {
		"slot": int(contract.get("slot", 0)),
		"title": String(contract.get("title", "")),
		"cleared": cleared,
		"rating": rating,
		"mult": CareerContractsScript.rating_mult(rating),
		"setup_fee": fee,
		"pay": 0, "xp": 0, "deposit": career_deposit, "deposit_back": 0,
		"liability": 0, "bill_settled": 0, "intel": 0, "ending": "",
		"insurance_paid": career_insurance_premium, "insurance_claim": 0,
		"insurance": [], "loot_sold": 0, "weapons_sold": 0, "weapons": [],
		"story_found": career.story_found.size(),
		"injuries": [], "medical_cover": 0,
		# 本局战斗统计：由 main 结算时传入，career_result 直接读这四个固定字段。
		"kills": int(stats.get("kills", 0)),
		"elapsed": float(stats.get("elapsed", 0.0)),
		"shots": int(stats.get("shots", 0)),
		"hits": int(stats.get("hits", 0)),
	}
	if cleared:
		var pay: int = CareerContractsScript.settle_pay(fee, rating) if bool(contract.get("random", true)) else int(contract.get("pay", 0))
		# 训练合同照旧给经验、不给钱：教程期不该有现金流。
		if int(contract.get("slot", 0)) <= CareerContractsScript.TRAINING_COUNT:
			pay = 0
		var xp := int(contract.get("xp", 0))
		earn(pay)
		profile.add_xp(xp)
		out["pay"] = pay
		out["xp"] = xp
		# 带回来的战利品与缴获的枪当场变现，钱和佣金一起进账。
		out["loot_sold"] = _auto_sell_run_loot()
		out["weapons"] = _run_weapons.duplicate()
		out["weapons_sold"] = _sell_run_weapons()
		# 押金出击时已经实扣，成功原额退回；没扣过的（自检 / 直调）不凭空发钱。
		if career_deposit_paid:
			earn(career_deposit)
			out["deposit_back"] = career_deposit
		# 医疗险：只赔这一局新添的伤，老伤已经不赔了。
		if insurance_ids.has("medical") and not career_new_injuries.is_empty():
			var med_claim := InsuranceScript.claim("medical", MedicalCareScript.quote(career_new_injuries))
			if med_claim > 0:
				career.medical_cover += med_claim
				out["insurance"].append({"id": "medical",
					"name": InsuranceScript.policy_name("medical"), "amount": med_claim})
		career.note_contract_done(contract, true, false, career_run_intel)
		out["intel"] = career.intel_found
		# 活着回来：保费不退，但下一局开始享受无理赔折扣。
		career.insurance_streak += 1
	else:
		# 没带回来：本局捡到的战利品与缴获的枪一并丢失，配装还原成出击那套；
		# 带进场的武器与所穿装具按实物各掉一份（塔科夫式），开局配发件不掉。
		_discard_run_loot()
		var lost_gear := _lose_run_equipment()
		if not lost_gear.is_empty():
			out["lost_equipment"] = lost_gear
		_discard_run_weapons()
		# 训练合同零死亡，正常打不到这里；防御性处理成不罚。
		if int(contract.get("slot", 0)) > CareerContractsScript.TRAINING_COUNT:
			if insurance_ids.has("liability"):
				# 责任险：这次追责免掉，不改账单。
				out["insurance"].append({"id": "liability",
					"name": InsuranceScript.policy_name("liability"), "amount": 0})
			else:
				out["liability"] = career.late_liability_amount(career_deposit, int(profile.level))
				career.bill_owed += int(out["liability"])
		# 合同违约险：这次失败不计次数，同一张合同免费重打。
		var free_retry := insurance_ids.has("contract")
		career.note_contract_done(contract, false, free_retry)
		if free_retry:
			out["insurance"].append({"id": "contract",
				"name": InsuranceScript.policy_name("contract"), "amount": 0})
		# 现金理赔：押金按七成、装备按六成（单局上限 $3,000）。
		# 押金险只赔真的扣过的那笔：没走过 career_charge_deposit() 不能凭空赔。
		var claim := 0
		if insurance_ids.has("deposit") and career_deposit_paid:
			var deposit_claim := InsuranceScript.claim("deposit", career_deposit)
			if deposit_claim > 0:
				out["insurance"].append({"id": "deposit",
					"name": InsuranceScript.policy_name("deposit"), "amount": deposit_claim})
				claim += deposit_claim
		if insurance_ids.has("gear"):
			var gear_claim := InsuranceScript.claim("gear", career_gear_value)
			if gear_claim > 0:
				out["insurance"].append({"id": "gear",
					"name": InsuranceScript.policy_name("gear"), "amount": gear_claim})
				claim += gear_claim
		if claim > 0:
			earn(claim)
			out["insurance_claim"] = claim
		# 装备返还险：被保枪械/配件不折现，延迟 EQUIPMENT_RETURN_DELAY 局原物送回物资库。
		if insurance_ids.has("equipment"):
			var insured := _equipment_insured_items()
			if not insured.is_empty():
				# 本局结算末尾还会 tick 一次（无论生死都推进），入队时多算一局，
				# 保证「延迟 N 局」= 第 N 次后续结算才到货，而不是阵亡当局就返还。
				insurance_returns.append({
					"due_in": InsuranceScript.EQUIPMENT_RETURN_DELAY + 1,
					"items": insured,
				})
				_save_insurance_returns()
				out["insurance"].append({"id": "equipment",
					"name": InsuranceScript.policy_name("equipment"), "amount": 0,
					"return_items": insured.size(),
					"return_delay": InsuranceScript.EQUIPMENT_RETURN_DELAY})
		career.insurance_streak = 0
	var bill := career.settle_bill_if_due(credits)
	if bill > 0:
		credits = maxi(0, credits - bill)
		out["bill_settled"] = bill
	if cleared:
		var slot_now := int(out["slot"])
		if not career.a_window_met \
				and slot_now > CareerContractsScript.CONTRACT_TOTAL - CareerContractsScript.ENDING_A_WINDOW \
				and credits >= CareerContractsScript.ENDING_A_CASH:
			career.a_window_met = true
		out["ending"] = CareerContractsScript.ending_for({
			"intel_found": career.intel_found, "cash": credits,
			"story_found": career.story_found.size(),
			"a_window_met": 1 if career.a_window_met else 0}, slot_now, career_final_resolution)
		out["resolution"] = career_final_resolution
		career.last_resolution = career_final_resolution
		career_final_resolution = ""
		if String(out["ending"]) != "" and career.ending == "":
			career.ending = String(out["ending"])
			career.save()
	# 装备返还队列倒计时：无论本局生死都推进一局；到期的原物此刻入物资库。
	out["insurance_returned"] = insurance_tick_returns()
	# 带伤回基地：结算面板和大厅都读这两行。
	out["injuries"] = career.injuries.duplicate(true)
	out["medical_cover"] = career.medical_cover
	career_new_injuries.clear()
	career.last_summary = out.duplicate(true)
	career.save()
	profile.save()
	career_contract = {}
	career_deposit = 0
	career_deposit_paid = false
	career_setup_fee = 0
	insurance_clear()
	# 这一单打完了：快照清掉，「继续游戏」不会再把人塞回旧地图。
	career.clear_active_run()
	career.save()
	_run_settling = false
	return out


## 拾取一件剧情物品：只记进度，不进背包。重复拾取返回 false。
func career_collect_story(item_id: String) -> bool:
	if item_id == "" or StoryItemsScript.by_id(item_id).is_empty():
		return false
	if career.story_found.has(item_id):
		return false
	career.story_found.append(item_id)
	career.save()
	return true


## ---- 带伤回基地：撤离带伤、基地医疗室治疗 ----

func _has_injury(zone: String, kind: String) -> bool:
	for inj in career.injuries:
		if inj is Dictionary and String((inj as Dictionary).get("zone", "")) == zone \
				and String((inj as Dictionary).get("kind", "")) == kind:
			return true
	return false


## 撤离时把没处理的黑肢/骨折记进生涯，返回这一局新添的伤（医疗险按这个赔付）。
## 训练合同零伤害，不会走到这里；重伤当场死亡也带不回来。
func career_capture_injuries(player: Node) -> Array:
	career_new_injuries.clear()
	if player == null or not career_active() or career_training_safe():
		return career_new_injuries
	var parts: Variant = player.get("part_hp")
	for zone in ["arm_l", "arm_r", "leg_l", "leg_r", "abdomen"]:
		if parts is Dictionary and float((parts as Dictionary).get(zone, 100.0)) > 0.0:
			continue
		if career.injuries.size() >= MedicalCareScript.MAX_INJURIES:
			break
		if _has_injury(zone, "black"):
			continue
		career.injuries.append({"zone": zone, "kind": "black"})
		career_new_injuries.append({"zone": zone, "kind": "black"})
	# 骨折是全局标记，记在左腿上一条就够；治疗时一并清掉。
	if bool(player.get("fracture")) and career.injuries.size() < MedicalCareScript.MAX_INJURIES \
			and not _has_injury("leg_l", "fracture") and not _has_injury("leg_r", "fracture"):
		career.injuries.append({"zone": "leg_l", "kind": "fracture"})
		career_new_injuries.append({"zone": "leg_l", "kind": "fracture"})
	career.save()
	# 返回副本：career_new_injuries 是复用缓冲，直接交出去会被下一次 capture 清空。
	return career_new_injuries.duplicate(true)


## 开局把生涯里的战伤落到玩家身上：黑肢部位清零、骨折直接标记。
func career_apply_injuries(player: Node) -> void:
	if player == null or career == null or career.injuries.is_empty():
		return
	MedicalCareScript.apply_to(player, career.injuries)


func career_injuries() -> Array:
	return career.injuries.duplicate(true)


func career_medical_cover() -> int:
	return int(career.medical_cover)


## 治一条战伤：默认花钱当场治好（快节奏）；free_treatment 免费但占掉一个账单周期。
func career_treat_injury(index: int, free_treatment := false) -> Dictionary:
	var out := {"ok": false, "price": 0, "paid": 0, "covered": 0, "periods": 0}
	if career == null or index < 0 or index >= career.injuries.size():
		return out
	var inj: Dictionary = career.injuries[index]
	var price := MedicalCareScript.price_of(inj)
	out["price"] = price
	if free_treatment:
		career.injuries.remove_at(index)
		career.bill_period_index += MedicalCareScript.FREE_PERIODS
		out["periods"] = MedicalCareScript.FREE_PERIODS
		out["ok"] = true
		career.save()
		return out
	var covered := mini(price, maxi(0, int(career.medical_cover)))
	var pay := price - covered
	if pay > credits:
		return out
	if covered > 0:
		career.medical_cover = maxi(0, int(career.medical_cover) - covered)
	credits -= pay
	out["paid"] = pay
	out["covered"] = covered
	out["ok"] = true
	career.injuries.remove_at(index)
	career.save()
	persist_progress()
	return out

## 结束一局时清掉临时字段（中途退出、不结算的场景用）。
func career_abort() -> void:
	career_pending = false
	career_auto_deploy = false
	career_resuming = false
	career_contract = {}
	career_deposit = 0
	career_deposit_paid = false
	career_setup_fee = 0
	insurance_clear()
	# 中途退出按失败处理：局内捡的东西不带走，缴获的枪也不折现。
	# 押金已实扣、这里不退（退款会变成「快死了就退出」的免罚通道）。
	_discard_run_loot()
	_discard_run_weapons()
	_restore_run_loadout()
	career.clear_active_run()
	career.save()
	_run_settling = false


## 通关后「继续故事」：开第二周目。
## 继承只有三样：特殊武器、剧情档案（可读的那批）、战绩（成就在军械库存档里，本来就没动）。
## 等级/许可、钱、库存、配件、装具、情报、押金、伤全部归零；训练四张跳过，从第 5 张接单。
func career_new_game_plus() -> bool:
	if String(career.ending) == "":
		return false
	if Net.online():
		return false
	var next_ng: int = int(career.ng_plus) + 1
	var keep_specials: Array[String] = []
	for wid in owned_weapons:
		if WeaponDefs.is_special(wid):
			keep_specials.append(wid)
	var keep_story: Array[String] = []
	for sid in career.story_found:
		keep_story.append(sid)
	# 生涯进度整份重来，种子重掷：第二周目是另一批随机合同。
	career.roll_new()
	career.ng_plus = next_ng
	career.story_found = keep_story
	career.tutorial_done = true
	career.slot = CareerContractsScript.TRAINING_COUNT + 1
	career.save()
	# 军械库只留特殊武器，其余回到开局配置。
	owned_weapons = keep_specials
	equipped_attachments.clear()
	attachments_by_weapon.clear()
	owned_medical.clear()
	for id in STARTER_MEDICAL:
		if not owned_medical.has(id):
			owned_medical.append(id)
	owned_throwables.clear()
	owned_gear.clear()
	inventory.clear()
	_damaged_counts = {}
	equipped_device = ""
	optic_device = ""
	carried_optics.clear()
	credits = NG_START_CASH
	profile = ProgressionScript.new()
	profile.save()
	sanitize_gear()
	career_contract = {}
	career_deposit = 0
	career_deposit_paid = false
	career_setup_fee = 0
	career_final_resolution = ""
	insurance_clear()
	_save_armory()
	career.save()
	_save_devices()
	return true


## 本局已进行的秒数，留给以后的时间奖励。
func mission_elapsed() -> float:
	if mission_started_msec <= 0:
		return 0.0
	return (Time.get_ticks_msec() - mission_started_msec) / 1000.0


## 击杀一名敌人并按兵种发奖。奖励当场入账，结算时不再重复计算。
## 每日任务的击杀计数也挂在这里：所有击杀都走这一个入口，不会漏也不会重复。
## source_id 传敌人实例 id：敌人 _die 与 main._poll_kills 都会上报同一次死亡，
## 靠这个 id 去重；不需要去重的调用点可以不传（0 表示不参与去重）。
func on_enemy_killed(kind: String, at: Vector3 = Vector3.ZERO, source_id: int = 0) -> int:
	if source_id != 0:
		if _settled_kill_ids.has(source_id):
			return 0
		_settled_kill_ids[source_id] = true
	var reward := int(KILL_REWARD.get(kind, 100))
	kills += 1
	mission_reward += reward
	credits += reward
	var ctx := _daily_ctx()
	daily.report("kills", 1, ctx)
	# 细分统计：蹲姿击杀、未受伤击杀、远距离击杀。都从这一次击杀的上下文里取，
	# 不需要再加额外的事件通道。
	var p := get_tree().get_first_node_in_group("player")
	if p != null:
		if p.has_method("is_crouched") and p.is_crouched():
			daily.report("crouch_kills", 1, ctx)
		if not bool(p.get("took_damage_session")):
			daily.report("no_damage_kills", 1, ctx)
		if at != Vector3.ZERO and (p as Node3D).global_position.distance_to(at) >= 55.0:
			daily.report("long_range_kills", 1, ctx)
		# 夜战 / 夜视仪 / 8 米内裸眼：同样只看这一次击杀的现场状态。
		if night_mode:
			daily.report("night_kills", 1, ctx)
		var nvg_on := optic_device.begins_with("nvg_")
		if nvg_on:
			daily.report("nvg_kills", 1, ctx)
		elif at != Vector3.ZERO and (p as Node3D).global_position.distance_to(at) <= 8.0:
			daily.report("naked_close_kills", 1, ctx)
		# 手枪击杀：只看最后一枪的枪位（开火瞬间登记，切枪会跟着改）。
		if daily_shot_pistol:
			daily.report("pistol_kills", 1, ctx)
		# 死亡竞赛：昼夜轮换翻面之后的击杀才算。
		if dm_cycle_flipped:
			daily.report("dm_night_kills", 1, ctx)
	return reward


## 每日任务计数用的上下文：全部 14 条词条的判定都在这里一次算完。
## report() 的调用点只拿这个字典，不各自拼条件——以后加词条只扩这一个方法。
## 缺键的词条在 daily_tasks._entry_ok 里按不成立处理，任务不会被判定卡死。
func _daily_ctx() -> Dictionary:
	var p := get_tree().get_first_node_in_group("player")
	var took_damage := false
	if p != null:
		took_damage = bool(p.get("took_damage_session"))
	return {
		"night": night_mode,
		"low_hp": health_is_low(),
		# 无瑕：这一局到现在一次都没掉血。
		"no_damage": not took_damage,
		# 急令：开局到现在没超过 180 秒。
		"timed": mission_started_msec > 0 and mission_elapsed() <= DAILY_TIMED_LIMIT,
		# 冷枪：这一枪到命中点 ≥ 55 米，没打中按不够远算。
		"long_shot": daily_shot_distance >= 55.0,
		# 单手 / 行进：最近一次开火的枪位与移动状态。
		"pistol": daily_shot_pistol,
		"moving": daily_shot_moving,
		# 弹尽 / 孤军 / 盲行：本局有没有破过这些约束。
		"no_reload": not daily_reload_used,
		"no_support": not daily_support_used,
		"no_nvg": not daily_nvg_used,
		# 炼狱：项目只有简单 / 普通 / 困难三档，"极限"取最高档。
		"max_diff": difficulty >= DIFFICULTY_LABELS.size() - 1,
	}


## 供每日任务的"半血以下"修饰判定；玩家不存在时按 false。
func health_is_low() -> bool:
	var p := get_tree().get_first_node_in_group("player")
	if p == null:
		return false
	# 玩家现在没有 HP，只有血容量：低于一半算"半血以下"。
	if p.has_method("blood_ratio"):
		return float(p.call("blood_ratio")) < 0.5
	return false


## 可选目标的奖金：完成即入账，返回实际到账金额（0 表示没给）。
## 以前可选目标完成只弹一句"完成"，不给任何收益，玩家没有理由绕路去做。
func award_objective_bonus(amount: int) -> int:
	var reward := maxi(0, amount)
	if reward <= 0:
		return 0
	objective_bonus += reward
	credits += reward
	return reward


## 任务结算。击杀奖在战斗中已经入账，这里只补清剿奖励和时间奖励。
## total 是本局总收益（含已入账的击杀奖），供结算横幅展示。
func settle_mission(cleared: bool, time_bonus: float) -> Dictionary:
	var kill_reward := mission_reward
	var clear_bonus := 0
	if cleared:
		clear_bonus = 500 + kills * 50
	var time_reward := int(round(time_bonus))
	credits += clear_bonus + time_reward
	return {
		"kills": kills,
		"kill_reward": kill_reward,
		"clear_bonus": clear_bonus,
		"objective_bonus": objective_bonus,
		"total": kill_reward + clear_bonus + time_reward + objective_bonus,
		"credits_after": credits,
	}


## 部署费已取消：部署台按钮/界面一律按 0 显示，不再向玩家收取整备费。
func gear_deploy_fee(_price: int) -> int:
	return 0


## 生涯合同计价用的整备费估价（不实扣，只作押金/佣金/保险基准）。
func _upkeep_of(price: int) -> int:
	return int(round(float(maxi(price, 0)) * DEPLOY_UPKEEP_RATE))


## 一把枪本次部署的整备费。部署台武器按钮直接显示这个值，而不是买断标价。
func weapon_deploy_fee(weapon_id: String) -> int:
	return gear_deploy_fee(weapon_price_of(weapon_id))


## 部署费已取消：部署不再向玩家收取整备费（分项明细固定为 0）。
func deployment_cost() -> int:
	return 0


## 部署费分项明细（部署费已取消，全部为 0；保留键名供界面/测试读取）。
func deployment_cost_breakdown() -> Dictionary:
	return {"weapons": 0, "ammo": 0, "armor": 0, "gear": 0,
		"throwables": 0, "medical": 0, "support": 0, "optics": 0,
		"deployables": 0, "equipment": 0}


## 生涯合同计价用的整备费估价：不向玩家实扣，只用于押金/佣金/保险基准。
func deployment_setup_fee() -> int:
	if campaign_active() or career_training_planned():
		return 0
	var parts := _deployment_cost_breakdown_raw()
	var total := 0
	for raw_key in parts:
		total += int(parts[raw_key])
	return total


## 旧版整备费分项算法（保留作生涯合同计价基准，不再用于实际扣款）。
func _deployment_cost_breakdown_raw() -> Dictionary:
	if campaign_active():
		return {"weapons": 0, "ammo": 0, "armor": 0, "gear": 0,
			"throwables": 0, "medical": 0, "support": 0, "optics": 0,
			"deployables": 0, "equipment": 0}
	sync_armor_from_legacy()
	var lo := player_loadout
	var carrier_fee := _upkeep_of(
		int(Items.armor_carrier(lo.carrier_id).get("price", 0)))
	var plate_fee := _upkeep_of(
		Items.plate_price(lo.plate_material, lo.plate_level))
	var helmet_fee := _upkeep_of(
		int(Items.helmet_def(lo.helmet_id).get("price", 0)))
	var mask_fee := _upkeep_of(int(Items.mask_def(lo.mask_id).get("price", 0)))
	var headset_fee := _upkeep_of(
		int(Items.headset_def(lo.headset_id).get("price", 0)))
	var rig_fee := _upkeep_of(int(Items.rig(lo.rig_id).get("price", 0)))
	var weapon_fee := 0
	for wid in deployed_weapon_ids:
		weapon_fee += _upkeep_of(weapon_price_of(String(wid)))
	var ammo_price := 0
	for slot_key in deployed_slot_keys:
		var cfg := slot_ammo_config(String(slot_key))
		ammo_price += int(cfg.get("magazines", 5)) * AMMO_DEPLOY_PRICE
		# 散装弹药按每 30 发一箱计价，和弹匣整备同一个单价档。
		ammo_price += int(ceil(float(cfg.get("loose", 0)) / 30.0)) * AMMO_DEPLOY_PRICE
	# 投掷物按购买价单独结算，不享受装备整备折扣。
	var throwable_price := 0
	for id in THROWABLE_IDS:
		throwable_price += int(deployed_throwables.get(id, 0)) * throwable_price_of(String(id))
	# 医疗物资同样按购买价单独结算，不享受装备整备折扣。
	var medical_price := 0
	for id in MEDICAL_IDS:
		medical_price += int(deployed_medical.get(id, 0)) * medical_price_of(String(id))
	# 护甲归一类、防弹衣之外的装具（头盔/面罩/耳机）归另一类，
	# 总览里分别显示，玩家才分得清"板子贵"还是"头盔贵"。
	var armor_fee := carrier_fee + plate_fee * lo.plate_parts.size()
	var gear_fee := helmet_fee + mask_fee + headset_fee + rig_fee
	# 支援标记弹按枚收固定携带费；备用瞄具按标价一成整备。
	# 这两项以前完全不计价，等于白带——现在带得越多部署越贵。
	# 手持道具与部署物按标价整备：盾牌/断线钳/测距仪和地雷/铁丝网/摄像头都是
	# 每局消耗品，不带就是 0，带一件扣一件的钱。
	var deployable_fee := 0
	for item_id in GearDefs.deployable_ids():
		deployable_fee += item_count(String(item_id)) * GearDefs.price(String(item_id))
	var equipment_fee := 0
	for item_id in GearDefs.equipment_ids():
		equipment_fee += item_count(String(item_id)) * GearDefs.price(String(item_id))
	return {
		"weapons": weapon_fee,
		"ammo": ammo_price,
		"armor": armor_fee,
		"gear": gear_fee,
		"throwables": throwable_price,
		"medical": medical_price,
		"support": support_carry_total() * SUPPORT_CARRY_DEPLOY_FEE,
		"optics": _carried_optic_upkeep(),
		"deployables": deployable_fee,
		"equipment": equipment_fee,
	}


func _carried_optic_upkeep() -> int:
	var fee := 0
	for raw_id in carried_optics:
		fee += _upkeep_of(int(Items.attachment(String(raw_id)).get("price", 0)))
	return fee


## 投掷物单价。
func throwable_price_of(id: String) -> int:
	return int(THROWABLE_PRICES.get(id, 0))


## 医疗消耗品单价。Items 里没有这个 id 时返回 0，调用方不必再判空。
func medical_price_of(id: String) -> int:
	return int(Items.consumable(id).get("price", 0))


## 医疗消耗品单次可携带上限。数据缺失时回退 6，保证部署台加号总能按一个有限值禁用。
func medical_stack_max(id: String) -> int:
	var stack := int(Items.consumable(id).get("stack_max", 6))
	return stack if stack > 0 else 6


## 胸挂给的医疗携带总容量（按"占位格"算，不是件数）：无胸挂 14 / 轻型 32 / 重型 56。
func max_medical_carry() -> int:
	var rig := Items.rig(rig_id)
	return maxi(1, int(rig.get("max_medical", 6)))


## 单件医疗物资占几个位。按现实体积 + 实用度给：血袋最占地方，绷带/止痛药最省。
func medical_carry_size(id: String) -> int:
	var size := int(Items.consumable(id).get("carry_size", 1))
	return clampi(size, 1, 4)


## 当前已经占用的医疗容量。
func medical_carry_used() -> int:
	var used := 0
	for raw_id in MEDICAL_IDS:
		used += int(deployed_medical.get(raw_id, 0)) * medical_carry_size(String(raw_id))
	return used


func medical_carry_left() -> int:
	return maxi(0, max_medical_carry() - medical_carry_used())


## 这一件还塞不塞得下（delta<=0 永远算可以）。
func can_take_medical(id: String, delta: int = 1) -> bool:
	if not MEDICAL_IDS.has(id):
		return false
	if delta <= 0:
		return true
	return medical_carry_size(id) * delta <= medical_carry_left()


## 统一入口：夹在 [0, 单件上限] 与胸挂剩余容量之内；返回是否真的改了数量。
func set_medical_count(id: String, count: int) -> bool:
	if not MEDICAL_IDS.has(id):
		return false
	var current := int(deployed_medical.get(id, 0))
	var next := clampi(count, 0, medical_stack_max(id))
	if next > current:
		var size := medical_carry_size(id)
		var max_add := int(floor(float(medical_carry_left()) / float(size)))
		next = mini(next, current + max_add)
	if next == current:
		return false
	deployed_medical[id] = next
	return true


## 医疗物资总重量（kg）。进 Loadout.total_weight()，和弹药一样按件累加。
func medical_carry_weight() -> float:
	var weight := 0.0
	for raw_id in MEDICAL_IDS:
		var n := int(deployed_medical.get(raw_id, 0))
		if n > 0:
			weight += float(n) * float(Items.consumable(String(raw_id)).get("weight", 0.1))
	return weight


## 医疗带得越满越沉：按"占胸挂容量的比例"给移速/体力倍率，最低 0.80。
func medical_load_mult() -> float:
	var cap := max_medical_carry()
	if cap <= 0:
		return 1.0
	var ratio := clampf(float(medical_carry_used()) / float(cap), 0.0, 1.0)
	return maxf(0.80, 1.0 - 0.20 * ratio)


## 投掷物随身重量（kg）：手雷、烟雾弹都挂在胸挂上，带满八颗就沉得很明显。
## 数据缺 weight 时按 0.4kg 兜底，保证任何一种投掷物都不会白嫖负重。
func throwable_carry_weight() -> float:
	var weight := 0.0
	for raw_id in THROWABLE_IDS:
		var n := int(deployed_throwables.get(String(raw_id), 0))
		if n > 0:
			weight += float(n) * float(Items.consumable(String(raw_id)).get("weight", 0.4))
	return weight


## 胸挂能带的投掷物总数。
func max_throwables() -> int:
	var rig := Items.rig(rig_id)
	return int(rig.get("max_throwables", 2))


## 一局能同时布下的部署物总件数（地雷+铁丝网+摄像头合计）。
## 每件携带数量由 GearDefs.max_per_round 决定（雷 1 / 网 3 / 摄像头 2），
## 这里只给界面显示"已放 N / 上限 M"用，不再单独限制总数。
func max_deployables() -> int:
	var total := 0
	for item_id in GearDefs.deployable_ids():
		var id := String(item_id)
		if gear_available(id):
			total += GearDefs.max_per_round(id)
	return maxi(total, 1)


## 该部署物本局还剩几件可放：背包数量与单种上限取小。
func deployable_left(item_id: String) -> int:
	var stock := item_count(item_id)
	var cap := GearDefs.max_per_round(item_id)
	if cap <= 0:
		return 0
	return mini(stock, maxi(0, cap - DeployField.count_of(item_id, "player")))


## 本局可部署的 id 列表（背包里有货且未到单种上限）。
func deployable_ids() -> Array:
	var ids: Array = []
	for item_id in GearDefs.deployable_ids():
		if deployable_left(String(item_id)) > 0:
			ids.append(String(item_id))
	return ids


## 把本局携带的道具与部署物写进背包库存。
## 手持道具同时只能拿 1 件（equipped_equipment）；部署物按种类各自带满
## GearDefs.max_per_round（地雷 1 / 铁丝网 3 / 摄像头 2），不再互斥。
func sync_carried_gear() -> void:
	for item_id in GearDefs.equipment_ids():
		var id_str := String(item_id)
		var carry := 1 if id_str == equipped_equipment and gear_available(id_str) else 0
		set_item_count(id_str, carry)
	for item_id in GearDefs.deployable_ids():
		var id_str := String(item_id)
		var carry := 0
		if carry_deployables and carried_deployables.has(id_str) and gear_available(id_str):
			carry = GearDefs.max_per_round(id_str)
		set_item_count(id_str, carry)


## 切换某一种部署物是否随局携带。返回切换后的状态（true = 带上）。
## 部署物每局只带一种：点上另一件就是替换，点已带的那件就是取消。
func toggle_carried_deployable(id: String) -> bool:
	var carried := carried_deployables.has(id)
	carried_deployables.clear()
	if carried:
		carry_deployables = false
		equipped_deployable = ""
	else:
		carried_deployables.append(id)
		equipped_deployable = id
		carry_deployables = true
	sync_carried_gear()
	return not carried


## 背包里实际背着的道具与部署物总重量（kg）。丢出去、放下去就立刻变轻。
## 注意：负重只走 Loadout.total_weight() 这一条口径（它已经把这些件数算进去），
## 不要再另起一套倍率，否则同一件东西会被罚两次。
func gear_carry_weight() -> float:
	var total := 0.0
	for item_id in GearDefs.equipment_ids():
		var id := String(item_id)
		var n := item_count(id)
		if n > 0:
			total += GearDefs.weight(id) * float(n)
	for item_id in GearDefs.deployable_ids():
		var id := String(item_id)
		var m := item_count(id)
		if m > 0:
			total += GearDefs.weight(id) * float(m)
	return total



## 直接设定某件物品的数量（部署时按购买数量覆盖库存，不做累加）。
## 档位同时收口：数量降到 0 时残破记录一起清掉，不留残渣。
func set_item_count(id: String, count: int) -> void:
	_inv.set_count(id, count)


# ================================================================ 军械库：解锁与买断

## 训练场与 F1 调试开关跳过一切解锁/买断限制。
func _parse_dict(text: String) -> Dictionary:
	var out: Dictionary = {}
	if text.strip_edges() == "":
		return out
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		out = parsed
	return out


## 击杀记账：武器使用、阵营击杀、最远距离，以及特殊武器 100 杀保底。
func record_kill(faction: String, weapon_id: String, distance: float) -> void:
	career_kills += 1
	if distance > career_best_distance:
		career_best_distance = distance
	if weapon_id != "":
		career_by_weapon[weapon_id] = int(career_by_weapon.get(weapon_id, 0)) + 1
	if faction == "taliban":
		career_kills_taliban += 1
	elif faction == "blackfox":
		career_kills_blackfox += 1
	# 夜间击杀单独计数：成就「夜间作业」只认晚上打的（和每日任务同一个判定）。
	if night_mode:
		career_bump("night_kills", 1)
	if not SPECIAL_DROP_CHANCE.has(faction):
		_save_armory()
		return
	var progress := int(special_kill_progress.get(faction, 0)) + 1
	special_kill_progress[faction] = progress
	if progress >= SPECIAL_DROP_EVERY:
		special_kill_progress[faction] = 0
		if randf() < float(SPECIAL_DROP_CHANCE[faction]):
			special_drop_pending = true
	_save_armory()


func record_map_play(map_key: String) -> void:
	var entry: Dictionary = career_maps.get(map_key, {"plays": 0, "wins": 0})
	entry["plays"] = int(entry.get("plays", 0)) + 1
	career_maps[map_key] = entry
	_save_armory()


func record_map_win(map_key: String) -> void:
	var entry: Dictionary = career_maps.get(map_key, {"plays": 0, "wins": 0})
	entry["wins"] = int(entry.get("wins", 0)) + 1
	career_maps[map_key] = entry
	_save_armory()


func record_mission_done() -> void:
	career_missions += 1
	_save_armory()


## 生涯页：枪械使用榜 [{id, name, count}]，按次数降序。
func career_weapon_ranking(limit := 5) -> Array:
	var rows: Array = []
	for wid: String in career_by_weapon.keys():
		var def: WeaponDef = WeaponDefs.by_id(wid)
		rows.append({"id": wid, "name": def.display_name if def != null else wid,
				"count": int(career_by_weapon.get(wid, 0))})
	rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a["count"]) > int(b["count"]))
	if limit > 0 and rows.size() > limit:
		rows = rows.slice(0, limit)
	return rows


func career_favorite_weapon() -> Dictionary:
	var rows := career_weapon_ranking(1)
	return rows[0] if not rows.is_empty() else {}


## 下一局开局要刷的那把特殊武器（消费型：取出即清空并落盘）。
func take_pending_special_drop() -> String:
	if not special_drop_pending:
		return ""
	special_drop_pending = false
	var pool := WeaponDefs.special_ids()
	if pool.is_empty():
		return ""
	career_special_found += 1
	_save_armory()
	return pool[randi() % pool.size()]


## 玩家在局内真正捡起缴获武器后登记永久拥有，下一局起才能带出来。
func grant_special_weapon(weapon_id: String) -> void:
	if not WeaponDefs.is_special(weapon_id):
		return
	if owned_weapons.has(weapon_id):
		return
	owned_weapons.append(weapon_id)
	_save_armory()
	persist_progress()


func armory_active() -> bool:
	return unlock_all or training_range or campaign_active()


## 升级树门禁。required=false 表示这类物品没有对应节点（原厂枪、投掷物），
## 只要买断就行；ok=false 时 text 是给按钮 tooltip 的原因说明。
func tree_gate(kind: String, target: String) -> Dictionary:
	if armory_active():
		return {"required": false, "ok": true, "text": ""}
	var node := profile.unlock_node_for(kind, target)
	if node.is_empty():
		return {"required": false, "ok": true, "text": ""}
	var node_id := String(node["id"])
	if profile.has(node_id):
		return {"required": true, "ok": true, "text": ""}
	return {
		"required": true,
		"ok": false,
		"text": "升级树解锁：%s（%s）" % [
			String(node.get("name", node_id)),
			profile.unlock_requirement_text(node_id),
		],
	}


func weapon_unlocked(weapon_id: String) -> bool:
	return bool(tree_gate("weapon", weapon_id)["ok"])


## 实物份数：开局三把枪各自带 1 把，其余每买一次 owned_weapons 多一份。
## 全解锁模式（训练场 / 战役 / F1）视为无限份。
func weapon_copies(weapon_id: String) -> int:
	if armory_active():
		return 999
	var n := int(owned_weapons.count(weapon_id))
	if STARTER_WEAPONS.has(weapon_id):
		n += 1
	return n


## 是否拥有至少一份实物。特殊武器只有缴获一条路：捡起来才写进 owned_weapons，开局不能白用。
func weapon_owned(weapon_id: String) -> bool:
	return weapon_copies(weapon_id) > 0


## 部署台可以选它：升级树点过 + 已经买断。
func weapon_available(weapon_id: String) -> bool:
	return WEAPON_IDS.has(weapon_id) and weapon_unlocked(weapon_id) and weapon_owned(weapon_id)


## 成交记账：把「买了什么、几件、单价」写进商店账本，购买页的「记录」子页读它。
func _ledger(kind: String, id: String, name: String, qty: int, unit: int) -> void:
	ShopLedgerScript.note_buy(kind, id, name, qty, unit)


## 挂牌价记账：价格变化只在真的变了才落盘。
func _ledger_price(kind: String, id: String, price: int) -> void:
	if price > 0:
		ShopLedgerScript.note_price(kind, id, price)


## 买断一把枪。钱不够返回 false 且不扣款。
func buy_weapon(weapon_id: String) -> bool:
	# 缴获限定武器不进商店，只能靠拾取登记。
	if WeaponDefs.is_special(weapon_id):
		return false
	if not WEAPON_IDS.has(weapon_id):
		return false
	# 实物库存：已拥有也能再买一把（多份实物，阵亡掉一份不会清空全部）。
	# 全解锁模式下商店不卖，避免把免费解锁写进实物份数。
	if armory_active():
		return false
	if not weapon_unlocked(weapon_id):
		return false
	var price := weapon_price_of(weapon_id)
	if price <= 0:
		return false
	if not spend(price):
		return false
	var def := WeaponDefs.by_id(weapon_id)
	_ledger("weapon", weapon_id, def.display_name if def != null else weapon_id, 1, price)
	owned_weapons.append(weapon_id)
	_save_armory()
	persist_progress()
	return true


func medical_unlocked(id: String) -> bool:
	return bool(tree_gate("consumable", id)["ok"])


func medical_owned(id: String) -> bool:
	return armory_active() or STARTER_MEDICAL.has(id) or owned_medical.has(id)


func medical_available(id: String) -> bool:
	return MEDICAL_IDS.has(id) and medical_unlocked(id) and medical_owned(id)


## 买断一种医疗物资。买断后仍按件收部署费（背包里带几件算几件）。
func buy_medical(id: String) -> bool:
	if not MEDICAL_IDS.has(id) or medical_owned(id):
		return false
	if not medical_unlocked(id):
		return false
	var price := medical_price_of(id)
	if not spend(price):
		return false
	_ledger("medical", id, String(Items.consumable(id).get("name", id)), 1, price)
	owned_medical.append(id)
	_save_armory()
	persist_progress()
	return true


func throwable_owned(id: String) -> bool:
	return armory_active() or owned_throwables.has(id)


func throwable_available(id: String) -> bool:
	return THROWABLE_IDS.has(id) and throwable_owned(id)


## 买断一种投掷物。开局手上一颗都没有。
func buy_throwable(id: String) -> bool:
	if not THROWABLE_IDS.has(id) or throwable_owned(id):
		return false
	var price := throwable_price_of(id)
	if not spend(price):
		return false
	_ledger("throwable", id, String(Items.consumable(id).get("name", id)), 1, price)
	owned_throwables.append(id)
	_save_armory()
	persist_progress()
	return true


# ================================================================ 护甲与装具（解锁 + 买断）

## 开局自带的装具：一副轻型携板背心 + 一块复合 I 级插板 + 一顶老钢盔。
## 其余每一件都要先在升级树点开、再在购买页买断；买断只是购买权，部署费照收。
const STARTER_GEAR := ["carrier_light", "plate_composite_1", "helmet_steel"]

## 头盔按价位分四档，升级树每档一个节点；买断仍按具体型号逐件进行。
const HELMET_TIERS := {
	"helmet_steel": 1,
	"helmet_fast": 2, "helmet_uhmwpe": 3,
	"helmet_altyn": 4,
}

## 已买断的单件装具。插板按「材质 + 等级」逐块买断，id 形如 plate_ceramic_3。
var owned_gear: Array[String] = []


func plate_gear_id(material_id: String, level: int) -> String:
	return "plate_%s_%d" % [material_id, level]


## 是插板 id 就解析出材质与等级，否则返回空字典。
func parse_plate_gear_id(id: String) -> Dictionary:
	var parts := id.split("_")
	if parts.size() < 3 or String(parts[0]) != "plate":
		return {}
	var material_id := String(parts[1])
	var level := int(parts[2])
	if Items.plate_material(material_id).is_empty() or Items.plate_level(level).is_empty():
		return {}
	return {"material": material_id, "level": level}


## 装具 id 属于哪一类门禁：carrier / plate / helmet / mask / headset。
func gear_kind(id: String) -> String:
	if not Items.armor_carrier(id).is_empty():
		return "carrier"
	if not parse_plate_gear_id(id).is_empty():
		return "plate"
	if not Items.helmet_def(id).is_empty():
		return "helmet"
	if not Items.mask_def(id).is_empty():
		return "mask"
	if not Items.headset_def(id).is_empty():
		return "headset"
	if not Items.rig(id).is_empty():
		return "rig"
	# 手持道具 / 部署物：同样走"升级树解锁 + 一次性买断"，所以并进装备体系。
	if GearDefs.is_equipment(id):
		return "equipment"
	if GearDefs.is_deployable(id):
		return "deployable"
	return ""


## 升级树按什么 target 解锁这一类：插板按材质、头盔按档位、其余按自身 id。
func gear_unlock_target(id: String) -> String:
	var plate := parse_plate_gear_id(id)
	if not plate.is_empty():
		return String(plate["material"])
	if gear_kind(id) == "helmet":
		return "tier%d" % int(HELMET_TIERS.get(id, 0))
	return id


func gear_price(id: String) -> int:
	var plate := parse_plate_gear_id(id)
	if not plate.is_empty():
		return Items.plate_price(String(plate["material"]), int(plate["level"]))
	var def := Items.armor_carrier(id)
	if def.is_empty():
		def = Items.helmet_def(id)
	if def.is_empty():
		def = Items.mask_def(id)
	if def.is_empty():
		def = Items.headset_def(id)
	if def.is_empty():
		var rig_def := Items.rig(id)
		if not rig_def.is_empty():
			return int(rig_def.get("price", 0))
		# 手持道具 / 部署物：价格直接来自 GearDefs。
		return GearDefs.price(id)
	return int(def.get("price", 0))


func gear_label(id: String) -> String:
	var plate := parse_plate_gear_id(id)
	if not plate.is_empty():
		var material := Items.plate_material(String(plate["material"]))
		var level_def := Items.plate_level(int(plate["level"]))
		return "%s %s插板" % [String(material.get("name", "")), String(level_def.get("name", ""))]
	for def in [Items.armor_carrier(id), Items.helmet_def(id), Items.mask_def(id), Items.headset_def(id), Items.rig(id)]:
		if not def.is_empty():
			return String(def.get("name", id))
	if GearDefs.def(id) != {}:
		return GearDefs.display_name(id)
	return id


## 升级树点过才能用。开局配发的三件（轻型背心 / 复合 I 级板 / M1 钢盔）与"无"档直接放行，
## 否则 1 级新档连一件护具都穿不上。
func gear_unlocked(id: String) -> bool:
	var kind := gear_kind(id)
	if kind == "":
		return false
	if gear_price(id) <= 0 or STARTER_GEAR.has(id):
		return true
	return bool(tree_gate(kind, gear_unlock_target(id))["ok"])


## 实物份数：开局三件各 1 份，标价 0 的默认件视为无限份；全解锁视为无限份。
func gear_copies(id: String) -> int:
	if gear_kind(id) == "":
		return 0
	if armory_active() or gear_price(id) <= 0:
		return 999
	var n := int(owned_gear.count(id))
	if STARTER_GEAR.has(id):
		n += 1
	return n


## 是否拥有至少一份实物。标价 0 的东西（无甲 / 无盔 / 无面罩 / 无耳机）视为自带。
func gear_owned(id: String) -> bool:
	return gear_copies(id) > 0


func gear_available(id: String) -> bool:
	# 训练合同的公司配发件（部署物 / 手持道具）不看解锁与买断。
	if career_training_planned():
		var kind := gear_kind(id)
		if kind == "deployable" or kind == "equipment":
			return true
	return gear_kind(id) != "" and gear_unlocked(id) and gear_owned(id)


## 买断一件装具。钱不够或升级树没点返回 false 且不扣款。
func buy_gear(id: String) -> bool:
	# 实物库存：已拥有也可再买一件同款装具。
	if gear_kind(id) == "" or gear_price(id) <= 0:
		return false
	if armory_active():
		return false
	if not gear_unlocked(id):
		return false
	var price := gear_price(id)
	if not spend(price):
		return false
	_ledger("gear", id, String(Items.gear(id).get("name", id)), 1, price)
	owned_gear.append(id)
	_save_armory()
	persist_progress()
	return true


## 把当前配装里没买断 / 没解锁的件换成可用的最低配。
## 老存档、手改过升级树的档、以及 headless 直接进部署台都靠它兜底。
func sanitize_gear() -> void:
	var lo := player_loadout
	# 插板组合：当前这一块没买断就换最便宜的可用组合（部位与数量不动）。
	if not gear_available(plate_gear_id(lo.plate_material, lo.plate_level)):
		var best := {}
		for material_id in Items.plate_material_ids():
			for level_def: Dictionary in Items.plate_levels():
				var gid := plate_gear_id(material_id, int(level_def["level"]))
				if not gear_available(gid):
					continue
				if best.is_empty() or gear_price(gid) < int(best["price"]):
					best = {"price": gear_price(gid),
						"material": material_id, "level": int(level_def["level"])}
		if best.is_empty():
			lo.plate_parts.clear()
		else:
			lo.set_plate_material(String(best["material"]))
			lo.set_plate_level(int(best["level"]))
	# 载体：当前这身没买断就往下退；退到无甲时 set_carrier 会清掉插板。
	if not gear_available(lo.carrier_id):
		var fallback := "carrier_none"
		for cid in ["carrier_light", "carrier_assault", "carrier_heavy"]:
			if gear_available(cid):
				fallback = cid
				break
		lo.set_carrier(fallback)
	if not gear_available(lo.helmet_id):
		lo.set_helmet(_cheapest_gear(Items.helmet_ids(), "helmet_none"))
	if not gear_available(lo.mask_id):
		lo.set_mask(_cheapest_gear(Items.mask_ids(), "mask_none"))
	if not gear_available(lo.headset_id):
		lo.set_headset(_cheapest_gear(Items.headset_ids(), "headset_none"))
	if not gear_available(lo.rig_id):
		lo.set_rig(_cheapest_gear(Items.rig_ids(), "rig_none"))


## 全部可买断装具 id（载体 / 16 种插板 / 头盔 / 面罩 / 耳机），调试与探针共用。
func gear_catalog_ids() -> Array[String]:
	var out: Array[String] = []
	for def: Dictionary in Items.armor_carriers():
		if int(def.get("price", 0)) > 0:
			out.append(String(def.get("id", "")))
	for material_id in Items.plate_material_ids():
		for level_def: Dictionary in Items.plate_levels():
			out.append(plate_gear_id(material_id, int(level_def["level"])))
	for def: Dictionary in Items.helmets():
		if int(def.get("price", 0)) > 0:
			out.append(String(def.get("id", "")))
	for def: Dictionary in Items.masks():
		if int(def.get("price", 0)) > 0:
			out.append(String(def.get("id", "")))
	for def: Dictionary in Items.headsets():
		if int(def.get("price", 0)) > 0:
			out.append(String(def.get("id", "")))
	for def: Dictionary in Items.rigs():
		if int(def.get("price", 0)) > 0:
			out.append(String(def.get("id", "")))
	return out


## 在候选里挑一件已买断且最便宜的；一件都没有就返回 none_id。
func _cheapest_gear(ids: Array[String], none_id: String) -> String:
	var best := none_id
	var best_price := -1
	for raw in ids:
		var gid := String(raw)
		if not gear_available(gid):
			continue
		var price := gear_price(gid)
		if price <= 0:
			return gid
		if best_price < 0 or price < best_price:
			best = gid
			best_price = price
	return best


func device_unlocked(device_id: String) -> bool:
	return bool(tree_gate("device", device_id)["ok"])


func support_unlocked(marker_id: String) -> bool:
	return bool(tree_gate("support", marker_id)["ok"])


## 支援标记弹携带费：每枚固定 600，不分弹种。
func support_carry_deploy_fee() -> int:
	# 部署费已取消：界面显示为 0。
	return 0


## 背包里每件备用瞄具按标价一成收整备费，和枪/护甲同一个费率。
func carried_optic_deploy_fee() -> int:
	# 部署费已取消：界面显示为 0。
	return 0


## 枪的出厂瞄具都写的是付费镜（红点/4 倍），没买断就得退回机瞄，
## 否则升级树与买断形同虚设。部署装枪前调用。
func ensure_weapon_optic(weapon_id: String) -> void:
	var optic := effective_optic(weapon_id)
	if optic == "" or owned_attachment(optic):
		return
	# 出厂就是机瞄：直接落到槽里，不按枪型另猜一套。
	if optic.begins_with("iron"):
		_set_slot(weapon_id, "optic", optic)
		return
	# 兜底：出厂写着付费镜但玩家没买断 → 退回机瞄，别让枪白拿光学镜。
	var iron := "iron_pistol"
	if not weapon_id in ["pistol", "glock17", "m9", "m1911", "p320", "deagle"]:
		iron = "iron_ak" if weapon_id in ["akm", "ak74", "rpk", "ak47", "ak74m", "ak12", "m4s90", "spas12"] else "iron_ar"
	_set_slot(weapon_id, "optic", iron)


## F1 面板「解锁全部物品」：点亮全部升级树节点并买断全部商品。
## 只影响解锁与买断，部署费照收——买断给的是购买权，不是免费使用。
func debug_unlock_everything() -> void:
	unlock_all = true
	for n: Dictionary in ProgressionScript.NODES:
		var node_id := String(n["id"])
		if not profile.has(node_id):
			profile.unlocked.append(node_id)
	# 探针里 skip_save_load 为真，别把测试解锁写进真实成长存档。
	if not skip_save_load:
		profile.save()
	for id in WEAPON_IDS:
		if STARTER_WEAPONS.has(String(id)):
			continue
		if not owned_weapons.has(String(id)):
			owned_weapons.append(String(id))
	for id in MEDICAL_IDS:
		if not owned_medical.has(String(id)):
			owned_medical.append(String(id))
	for id in THROWABLE_IDS:
		if not owned_throwables.has(String(id)):
			owned_throwables.append(String(id))
	for id in DEVICE_PRICES:
		owned_devices[String(id)] = true
	for id in SUPPORT_PRICES:
		owned_supports[String(id)] = true
	for id: String in gear_catalog_ids():
		if not owned_gear.has(id):
			owned_gear.append(id)
	_save_armory()
	_save_devices()


## 军械库存档单独一个文件：删 user://profile.cfg 重置成长时，
## 不该把已经花钱买断的东西一起清掉。
func _save_armory() -> void:
	# PVP/死亡竞赛是无限资金的临时对局，免费买断不能写进永久解锁。
	if skip_save_load or infinite_funds:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("armory", "weapons", PackedStringArray(owned_weapons))
	cfg.set_value("armory", "medical", PackedStringArray(owned_medical))
	cfg.set_value("armory", "throwables", PackedStringArray(owned_throwables))
	cfg.set_value("armory", "gear", PackedStringArray(owned_gear))
	# v2 起 starter 也可额外买断，列表里的 starter 条目是真实购买件，必须保留；
	# 旧档没有这个标记，读档时仍按旧规则滤一次，避免复活旧版自动写入的 starter 条目。
	cfg.set_value("armory", "starter_copies_v2", true)
	cfg.set_value("armory", "unlock_all", unlock_all)
	cfg.set_value("armory", "career_kills", career_kills)
	cfg.set_value("armory", "career_kills_taliban", career_kills_taliban)
	cfg.set_value("armory", "career_kills_blackfox", career_kills_blackfox)
	cfg.set_value("armory", "career_best_distance", career_best_distance)
	cfg.set_value("armory", "career_missions", career_missions)
	cfg.set_value("armory", "career_special_found", career_special_found)
	cfg.set_value("armory", "career_by_weapon", JSON.stringify(career_by_weapon))
	cfg.set_value("armory", "career_maps", JSON.stringify(career_maps))
	cfg.set_value("armory", "career_stats", JSON.stringify(career_stats))
	cfg.set_value("armory", "special_kill_progress", JSON.stringify(special_kill_progress))
	cfg.set_value("armory", "special_drop_pending", special_drop_pending)
	cfg.save(_armory_path())


func _load_armory() -> void:
	owned_weapons.clear()
	owned_medical.clear()
	owned_throwables.clear()
	owned_gear.clear()
	for id in STARTER_MEDICAL:
		if not owned_medical.has(id):
			owned_medical.append(id)
	# 空槽/删档后这里也必须归零，否则上一档的击杀统计与特殊掉落会跟过来。
	career_kills = 0
	career_kills_taliban = 0
	career_kills_blackfox = 0
	career_best_distance = 0.0
	career_missions = 0
	career_special_found = 0
	career_by_weapon = {}
	career_maps = {}
	career_stats = {}
	special_kill_progress = {"taliban": 0, "blackfox": 0}
	special_drop_pending = false
	unlock_all = false
	if skip_save_load:
		return
	var cfg := ConfigFile.new()
	if cfg.load(_armory_path()) != OK:
		return
	career_kills = int(cfg.get_value("armory", "career_kills", 0))
	career_kills_taliban = int(cfg.get_value("armory", "career_kills_taliban", 0))
	career_kills_blackfox = int(cfg.get_value("armory", "career_kills_blackfox", 0))
	career_best_distance = float(cfg.get_value("armory", "career_best_distance", 0.0))
	career_missions = int(cfg.get_value("armory", "career_missions", 0))
	career_special_found = int(cfg.get_value("armory", "career_special_found", 0))
	career_by_weapon = _parse_dict(String(cfg.get_value("armory", "career_by_weapon", "{}")))
	career_maps = _parse_dict(String(cfg.get_value("armory", "career_maps", "{}")))
	career_stats = _parse_dict(String(cfg.get_value("armory", "career_stats", "{}")))
	special_kill_progress = _parse_dict(String(cfg.get_value("armory", "special_kill_progress", "{}")))
	if special_kill_progress.is_empty():
		special_kill_progress = {"taliban": 0, "blackfox": 0}
	special_drop_pending = bool(cfg.get_value("armory", "special_drop_pending", false))
	# v2 存档由本版本写出：starter 条目 = 玩家额外买断的实物，照单全收。
	# 无标记的旧档曾由旧版自动把 STARTER_WEAPONS 写进 owned_weapons（以及 NG+/调试写入
	# STARTER_GEAR），与现在隐式 +1 的自带份数会叠加成双份，因此旧档仍滤一次 starter。
	var keep_starter_copies := bool(cfg.get_value("armory", "starter_copies_v2", false))
	for raw in cfg.get_value("armory", "weapons", PackedStringArray()):
		var wid := String(raw)
		# 实物列表允许重复 id（多把同款）；starter 的隐式自带那份由 weapon_copies() 另加 1。
		if WEAPON_IDS.has(wid) and (keep_starter_copies or not STARTER_WEAPONS.has(wid)):
			owned_weapons.append(wid)
	for raw in cfg.get_value("armory", "medical", PackedStringArray()):
		var mid := String(raw)
		if MEDICAL_IDS.has(mid) and not owned_medical.has(mid):
			owned_medical.append(mid)
	for raw in cfg.get_value("armory", "throwables", PackedStringArray()):
		var tid := String(raw)
		if THROWABLE_IDS.has(tid) and not owned_throwables.has(tid):
			owned_throwables.append(tid)
	for raw in cfg.get_value("armory", "gear", PackedStringArray()):
		var gid := String(raw)
		if gear_kind(gid) != "" and (keep_starter_copies or not STARTER_GEAR.has(gid)):
			owned_gear.append(gid)
	unlock_all = bool(cfg.get_value("armory", "unlock_all", false))


# ================================================================ 光学设备

## 夜视仪与热成像属于"装备"，买断后永久拥有；部署时不再收费。
## 默认给一副最基础的双管夜视，热成像和两个高配型号要花钱。

const DEVICE_PRICES := {
	"nvg_standard": 2500,
	"nvg_mono": 3200,
	"nvg_highgain": 4500,
	"nvg_wide": 3800,
	"thermal": 9000,
}
const DEVICE_NAMES := {
	"nvg_standard": "夜视仪 · 标准 Gen2",
	"nvg_mono": "AN/PVS-14 单筒夜视仪",
	"nvg_highgain": "夜视仪 · 高拾光 Gen3",
	"nvg_wide": "夜视仪 · Gen2K",
	"thermal": "热成像仪",
}
var owned_devices := {
	"nvg_standard": true,
	"nvg_mono": false,
	"nvg_highgain": false,
	"nvg_wide": false,
	"thermal": false,
}
## 本局佩戴的光学设备："" / nvg_xxx（只能一种夜视）/ thermal。
## 买断只是解锁，真正戴哪一个由这里决定；N/T 也只看这个字段。
var equipped_device := ""


func device_owned(id: String) -> bool:
	# 战役配装是章节钉死的，不检查军械库买断；但也只放行本章指定的那一件。
	if campaign_active():
		var fixed := String(campaign.loadout().get("device", ""))
		if fixed != "" and fixed == id:
			return true
	# 训练场 / 死斗 / F1：夜视与热成像全部直接可用。
	if armory_active():
		return true
	return bool(owned_devices.get(id, false))


## 佩戴记录是内存字段：在射击场/死斗里（全部解锁）戴上的热成像会一直留在身上，
## 切回生涯就变成"开局自带"。进一局前把不属于你的设备摘掉。
func sanitize_equipped_device() -> void:
	if equipped_device == "":
		return
	if device_owned(equipped_device):
		return
	equipped_device = ""
	optic_device = ""


# ================================================================ 支援标记弹（买断）

## 七种支援标记弹：买断制，跟光学设备同一套逻辑——永久拥有、部署时自带、
## 不写整备费、不随局作废。价格只在这里改，部署台与 README 都读这张表。
const SUPPORT_NAMES := {
	"marker_smoke": "烟雾弹迫击炮标记（黄烟）",
	"marker_ir": "导弹标记弹（红外）",
	"marker_supply": "补给标记弹（绿烟）",
	"marker_heli": "直升机标记弹（蓝烟）",
	"marker_ir_recon": "侦察标记弹（红外）",
	"marker_jammer": "信号干扰器投放器（灰箱）",
	"marker_chaff": "铝箔烟雾投放器（银白）",
}
const SUPPORT_PRICES := {
	"marker_smoke": 900,
	"marker_ir": 1800,
	"marker_supply": 1500,
	"marker_heli": 2600,
	"marker_ir_recon": 1200,
	"marker_jammer": 2200,
	"marker_chaff": 2000,
}
## 黄烟迫击炮默认送，玩家一进游戏就有一种可用支援，不会“全灰以为没做”。
var owned_supports := {
	"marker_smoke": true,
	"marker_ir": false,
	"marker_supply": false,
	"marker_heli": false,
	"marker_ir_recon": false,
	"marker_jammer": false,
	"marker_chaff": false,
}


func support_owned(id: String) -> bool:
	# 训练场 / 死斗 / F1：七种支援标记弹全部直接可用。
	if armory_active():
		return true
	return bool(owned_supports.get(id, false))


## 本局真能投出去：买断过 + 升级树点过。
## 老存档在旧版本买过 ir / heli，但新门禁没点节点时不算数——这正是玩家
## 「一开局就能用支援」的原因，使用侧统一走这里。
func support_available(id: String) -> bool:
	return SUPPORT_PRICES.has(id) and support_owned(id) and support_unlocked(id)


func support_price(id: String) -> int:
	return int(SUPPORT_PRICES.get(id, 0))


func support_name(id: String) -> String:
	return String(SUPPORT_NAMES.get(id, id))


## 已买断的标记弹 id，按 SUPPORT_PRICES 的声明顺序返回。V 键循环就按这个顺序。
func owned_support_ids() -> Array[String]:
	var out: Array[String] = []
	for raw in SUPPORT_PRICES.keys():
		var id := String(raw)
		if support_available(id):
			out.append(id)
	return out


## 买断一枚标记弹。钱不够或升级树没点返回 false 且不扣款。
func buy_support(id: String) -> bool:
	if support_owned(id) or not SUPPORT_PRICES.has(id):
		return false
	if not support_unlocked(id):
		return false
	var price := support_price(id)
	if not spend(price):
		return false
	_ledger("support", id, support_name(id), 1, price)
	owned_supports[id] = true
	if not infinite_funds:
		_save_devices()
	persist_progress()
	return true


## ---- 本局携带枚数（按弹种分别计数）----
## 每种标记弹各记一份；合计受胸挂限制：无 1 / 轻 4 / 重 8。
## 多带一枚，移速、体力回复、体力上限按同一比例下降。
const SUPPORT_CARRY_BY_RIG := {"rig_none": 1, "rig_light": 4, "rig_assault": 6, "rig_heavy": 8}
const SUPPORT_CARRY_LOAD_STEP := 0.04
const SUPPORT_CARRY_LOAD_FLOOR := 0.62
## 本局携带：id → 枚数。部署台改，进图后由 Player 复制一份倒计数。
var support_carry_by_type: Dictionary = {}


## 当前胸挂的携带总上限。
func support_carry_limit() -> int:
	var rig := String(player_loadout.rig_id)
	return int(SUPPORT_CARRY_BY_RIG.get(rig, 1))


func support_carry_count(id: String) -> int:
	return maxi(0, int(support_carry_by_type.get(id, 0)))


func support_carry_total() -> int:
	var n := 0
	for raw_id in SUPPORT_MARKER_IDS:
		n += support_carry_count(String(raw_id))
	return n


## 移速 / 体力回复 / 体力上限的统一倍率：每多一枚 -4%，最低 62%。
func support_carry_load_mult() -> float:
	var n := support_carry_total()
	if n <= 1:
		return 1.0
	return maxf(SUPPORT_CARRY_LOAD_FLOOR, 1.0 - SUPPORT_CARRY_LOAD_STEP * float(n - 1))


func support_carry_speed_mult() -> float:
	return support_carry_load_mult()


## 改某一弹种的枚数；夹在「不超上限」的剩余配额内。
func set_support_carry_count(id: String, count: int) -> void:
	if not SUPPORT_PRICES.has(id):
		return
	var room := support_carry_limit() - (support_carry_total() - support_carry_count(id))
	var next := clampi(count, 0, maxi(0, room))
	if next <= 0:
		support_carry_by_type.erase(id)
	else:
		support_carry_by_type[id] = next


## 某一弹种 +1 / -1。总量满了返回 false，UI 用来禁用按钮。
func bump_support_carry(id: String, delta: int) -> bool:
	if delta > 0 and support_carry_total() >= support_carry_limit():
		return false
	set_support_carry_count(id, support_carry_count(id) + delta)
	return true


## 兼容旧接口：把总量按弹种顺序轮流铺开。读旧存档 / 旧预设时用。
func set_support_carry(count: int) -> void:
	support_carry_by_type.clear()
	var left := clampi(count, 0, support_carry_limit())
	var index := 0
	while left > 0 and not SUPPORT_MARKER_IDS.is_empty():
		var id := String(SUPPORT_MARKER_IDS[index % SUPPORT_MARKER_IDS.size()])
		support_carry_by_type[id] = support_carry_count(id) + 1
		left -= 1
		index += 1


## 换胸挂后收敛：每种不超过上限，合计超出部分从后往前削。
func clamp_support_carry() -> void:
	var limit := support_carry_limit()
	for raw_id in SUPPORT_MARKER_IDS:
		var id := String(raw_id)
		var n := int(support_carry_by_type.get(id, 0))
		if n <= 0:
			support_carry_by_type.erase(id)
		else:
			support_carry_by_type[id] = mini(n, limit)
	if support_carry_total() <= limit:
		return
	var order: Array = SUPPORT_MARKER_IDS.duplicate()
	order.reverse()
	while support_carry_total() > limit:
		var trimmed := false
		for raw_id in order:
			var id := String(raw_id)
			var n := support_carry_count(id)
			if n > 0:
				if n <= 1:
					support_carry_by_type.erase(id)
				else:
					support_carry_by_type[id] = n - 1
				trimmed = true
				break
		if not trimmed:
			break


## 选择本局佩戴的设备。没买过的不能选；空字符串表示不戴。
func set_equipped_device(id: String) -> bool:
	if id != "" and not DEVICE_PRICES.has(id):
		return false
	if id != "" and not device_owned(id):
		return false
	# 换/摘设备时强制关掉当前光学状态，保证场上永远只有一件设备生效。
	equipped_device = id
	optic_device = ""
	return true


func device_price(id: String) -> int:
	return int(DEVICE_PRICES.get(id, 0))


func device_name(id: String) -> String:
	return String(DEVICE_NAMES.get(id, id))


## 买断一件设备。钱不够或升级树没点返回 false 且不扣款。
func buy_device(id: String) -> bool:
	if device_owned(id) or not DEVICE_PRICES.has(id):
		return false
	if not device_unlocked(id):
		return false
	var price := device_price(id)
	if not spend(price):
		return false
	_ledger("device", id, device_name(id), 1, price)
	owned_devices[id] = true
	# PVP/死亡竞赛是无限资金的临时对局，不能把免费买到的设备写进单机永久解锁。
	if not infinite_funds:
		_save_devices()
	persist_progress()
	return true


## 佩戴的夜视型号：只返回当前选中的这一种，不再按 N 在多款之间轮换。
func owned_nvg_modes() -> Array[String]:
	var out: Array[String] = []
	if equipped_device.begins_with("nvg_") and device_owned(equipped_device):
		out.append(equipped_device)
	return out


func has_thermal() -> bool:
	return equipped_device == "thermal" and device_owned("thermal")


## 无头测试用独立的文件，避免冒烟测试买设备/存配装把玩家的真实数据覆盖掉。
func _devices_path() -> String:
	if DisplayServer.get_name() == "headless":
		return "user://devices_test.cfg"
	return ProgressStoreScript.path_for("devices")


func _save_devices() -> void:
	var cfg := ConfigFile.new()
	for id in DEVICE_PRICES:
		cfg.set_value("devices", String(id), device_owned(String(id)))
	# 支援标记弹的买断状态跟设备存在同一个文件里，两者都是“永久解锁”。
	for id in SUPPORT_PRICES:
		cfg.set_value("supports", String(id), support_owned(String(id)))
	cfg.save(_devices_path())


func _load_devices() -> void:
	# 先回到默认（只有基础夜视与黄烟），文件缺失时就停在这儿。
	owned_devices = {
		"nvg_standard": true,
		"nvg_mono": false,
		"nvg_highgain": false,
		"nvg_wide": false,
		"thermal": false,
	}
	owned_supports = {
		"marker_smoke": true,
		"marker_ir": false,
		"marker_supply": false,
		"marker_heli": false,
		"marker_ir_recon": false,
		"marker_jammer": false,
		"marker_chaff": false,
	}
	var cfg := ConfigFile.new()
	if cfg.load(_devices_path()) != OK:
		return
	for id in DEVICE_PRICES:
		var key := String(id)
		owned_devices[key] = bool(cfg.get_value("devices", key, device_owned(key)))
	for id in SUPPORT_PRICES:
		var skey := String(id)
		owned_supports[skey] = bool(cfg.get_value("supports", skey, support_owned(skey)))


# ================================================================ 配装预设

## 一键保存/读取当前配装：三格武器、每格弹药、护甲插板、头盔、胸挂、投掷物。
## 存在 user:// 下，和正式存档分开：玩家可以保存多套命名配装，不影响进度。
## 内置配装：写死在代码里，任何存档都能读到，不可删除、不可被同名覆盖。
## 只用初始武器（ar15 / smg / pistol）与常见配件：没买断的配件/护具在读取时会被
## equip_attachment / set_* 的资格校验静默跳过，不会白送装备。
const BUILTIN_LOADOUT_PRESETS: Array[Dictionary] = [
	{
		"name": "突击 · 均衡",
		"weapons": {"large1": "ar15", "large2": "smg", "sidearm": "pistol"},
		"ammo": {
			"large1": {"type": "M193", "magazines": 5, "loose": 3},
			"large2": {"type": "FMJ", "magazines": 4, "loose": 3},
			"sidearm": {"type": "FMJ", "magazines": 3, "loose": 0},
		},
		"attachments": {"ar15": {"optic": "reddot_micro", "muzzle": "flash_hider",
			"grip": "vertical", "mag": "extended"}},
		"carrier_id": "carrier_light", "plate_material": "ceramic", "plate_level": 3,
		"plate_parts": ["chest", "back"], "helmet_id": "helmet_fast",
		"mask_id": "mask_none", "headset_id": "headset_1", "rig_id": "rig_light",
		"throwables": {"grenade": 2, "smoke": 1},
		"medical": {"medkit": 2, "bandage": 4, "hemostatic": 1},
		"support_carry": 0, "device": "", "carried_optics": [],
	},
	{
		"name": "近战 · 清房",
		"weapons": {"large1": "smg", "large2": "smg", "sidearm": "pistol"},
		"ammo": {
			"large1": {"type": "FMJ", "magazines": 5, "loose": 4},
			"large2": {"type": "FMJ", "magazines": 4, "loose": 2},
			"sidearm": {"type": "FMJ", "magazines": 3, "loose": 0},
		},
		"attachments": {"smg": {"optic": "reddot_micro", "muzzle": "suppressor",
			"grip": "angled", "stock": "light"}},
		"carrier_id": "carrier_light", "plate_material": "ceramic", "plate_level": 2,
		"plate_parts": ["chest"], "helmet_id": "helmet_steel",
		"mask_id": "mask_none", "headset_id": "headset_1", "rig_id": "rig_light",
		"throwables": {"smoke": 2, "grenade": 1},
		"medical": {"bandage": 6, "painkiller": 2},
		"support_carry": 0, "device": "", "carried_optics": [],
	},
	{
		"name": "远射 · 精确",
		"weapons": {"large1": "ar15", "large2": "smg", "sidearm": "pistol"},
		"ammo": {
			"large1": {"type": "M193", "magazines": 6, "loose": 2},
			"large2": {"type": "FMJ", "magazines": 3, "loose": 2},
			"sidearm": {"type": "FMJ", "magazines": 3, "loose": 0},
		},
		"attachments": {"ar15": {"optic": "scope4x", "muzzle": "suppressor",
			"stock": "heavy", "barrel": "barrel_long", "grip": "vertical"}},
		"carrier_id": "carrier_light", "plate_material": "ceramic", "plate_level": 3,
		"plate_parts": ["chest", "back"], "helmet_id": "helmet_fast",
		"mask_id": "mask_none", "headset_id": "headset_1", "rig_id": "rig_light",
		"throwables": {"smoke": 2},
		"medical": {"medkit": 1, "bandage": 3, "splint": 1},
		"support_carry": 0, "device": "", "carried_optics": [],
	},
	{
		"name": "轻装 · 侦察",
		"weapons": {"large1": "smg", "large2": "smg", "sidearm": "pistol"},
		"ammo": {
			"large1": {"type": "FMJ", "magazines": 4, "loose": 2},
			"large2": {"type": "FMJ", "magazines": 2, "loose": 1},
			"sidearm": {"type": "FMJ", "magazines": 2, "loose": 0},
		},
		"attachments": {"smg": {"optic": "reddot_micro", "muzzle": "suppressor",
			"light": "light_tac"}},
		"carrier_id": "carrier_none", "plate_material": "", "plate_level": 0,
		"plate_parts": [], "helmet_id": "helmet_none",
		"mask_id": "mask_none", "headset_id": "headset_2", "rig_id": "rig_none",
		"throwables": {"smoke": 1},
		"medical": {"bandage": 3, "adrenaline": 1},
		"support_carry": 0, "device": "nvg_standard", "carried_optics": [],
	},
]


## 内置配装的名字（排在用户配装前面）。
func builtin_preset_names() -> Array[String]:
	var names: Array[String] = []
	for entry in BUILTIN_LOADOUT_PRESETS:
		names.append(String(entry.get("name", "")))
	return names


func is_builtin_preset(preset_name: String) -> bool:
	return preset_name in builtin_preset_names()


func builtin_preset_entry(preset_name: String) -> Dictionary:
	for entry in BUILTIN_LOADOUT_PRESETS:
		if String(entry.get("name", "")) == preset_name:
			return (entry as Dictionary).duplicate(true)
	return {}


const LOADOUT_PRESET_PATH := "user://loadout_presets.json"
## 旧版单套预设，只在第一次读不到新文件时迁移一次。
const LEGACY_LOADOUT_PRESET_PATH := "user://loadout_preset.cfg"


func _preset_path() -> String:
	if DisplayServer.get_name() == "headless":
		return "user://loadout_presets_test.json"
	return LOADOUT_PRESET_PATH


func _legacy_preset_path() -> String:
	if DisplayServer.get_name() == "headless":
		return "user://loadout_preset_test.cfg"
	return LEGACY_LOADOUT_PRESET_PATH


## 把当前配装写进一份字典。多套预设共用同一套字段，读取时逐项校验。
func _build_preset_entry(preset_name: String, weapons: Dictionary) -> Dictionary:
	return {
		"name": preset_name,
		# 来源标记：模组导入的写成 "mod"，部署台据此把它们收进可折叠的文件夹；
		# 自己存的是 "local"。老存档没有这个字段，读取时按 "local" 兜。
		"origin": "local",
		"weapons": weapons.duplicate(true),
		"ammo": ammo_per_slot.duplicate(true),
		"throwables": deployed_throwables.duplicate(true),
		"medical": deployed_medical.duplicate(true),
		"carrier_id": player_loadout.carrier_id,
		"plate_material": player_loadout.plate_material,
		"plate_level": player_loadout.plate_level,
		"plate_parts": player_loadout.plate_parts.duplicate(),
		"helmet_id": player_loadout.helmet_id,
		"mask_id": player_loadout.mask_id,
		"headset_id": player_loadout.headset_id,
		"rig_id": rig_id,
		# 每把枪的配件槽也存下来：只存枪名不存瞄具/枪口，读回来手感会变。
		"attachments": attachments_by_weapon.duplicate(true),
		# 下面是"配装"之外容易被漏掉的四件事：背包里额外带的瞄具、
		# 本局佩戴的光学设备、支援携带枚数——不存的话读回来和保存时不是同一套装备。
		# 散装弹药随 ammo 一起存（每格 cfg 的 loose 字段）。
		"carried_optics": carried_optics.duplicate(),
		"device": equipped_device,
		"support_carry": support_carry_total(),
		"support_carry_by_type": support_carry_by_type.duplicate(),
		# 手持道具与部署物也是配装的一部分：存"带哪件道具、默认哪种部署物"。
		# 件数不存 —— 部署物件数由 GearDefs.max_per_round 与解锁状态推出来。
		"equipment": equipped_equipment,
		"deployable": equipped_deployable,
		"carried_deployables": carried_deployables.duplicate(),
		"carry_deployables": carry_deployables,
	}


## 保存一套配装。同名会覆盖，新名字追加到列表末尾。
func save_loadout_preset(weapons: Dictionary, preset_name := "默认") -> bool:
	var clean_name := preset_name.strip_edges()
	if clean_name == "":
		clean_name = "默认"
	# 内置配装不可覆盖：同名保存直接拒绝，避免把写死的那套改掉又说不清来源。
	if is_builtin_preset(clean_name):
		return false
	var presets := _read_presets()
	var entry := _build_preset_entry(clean_name, weapons)
	var replaced := false
	for i in presets.size():
		var item: Variant = presets[i]
		if typeof(item) == TYPE_DICTIONARY and String(item.get("name", "")) == clean_name:
			presets[i] = entry
			replaced = true
			break
	if not replaced:
		presets.append(entry)
	return _write_presets(presets)


## 从模组文件导入一整套配装：直接追加到配装列表，不改当前手上这套。
## entry 的字段跟 _build_preset_entry() 一致；只有 weapons 是字典才算数。
## 名字与内置/已有配装撞了就自动加后缀（改名不覆盖别人存的那套），
## 返回最终存下的名字，失败返回空串。
func import_loadout_preset(entry: Dictionary) -> String:
	if typeof(entry.get("weapons", null)) != TYPE_DICTIONARY:
		return ""
	var presets := _read_presets()
	var base_name := String(entry.get("name", "")).strip_edges()
	if base_name == "":
		base_name = "导入配装"
	var final_name := _unique_preset_name(base_name, presets)
	var clean: Dictionary = entry.duplicate(true)
	clean["name"] = final_name
	# 模组来的配装打上来源标记：部署台把它们收进「模组配装」文件夹，不挤占自己存的。
	# 文件里自带的 origin 一律不要 —— 只有本地这条导入路径有权决定来源。
	clean["origin"] = "mod"
	presets.append(clean)
	if not _write_presets(presets):
		return ""
	return final_name


## 取一个不冲突的配装名：内置配装与已存配装都算占用，"名字 (2)" 依次往后试。
func _unique_preset_name(base_name: String, presets: Array) -> String:
	var taken := {}
	for builtin_name in builtin_preset_names():
		taken[builtin_name] = true
	for item in presets:
		if typeof(item) == TYPE_DICTIONARY:
			taken[String(item.get("name", ""))] = true
	if not taken.has(base_name):
		return base_name
	var index := 2
	while taken.has("%s (%d)" % [base_name, index]):
		index += 1
	return "%s (%d)" % [base_name, index]


## 是否已经有同名的配装：部署台保存前用它决定要不要弹"是否覆盖"。
func has_loadout_preset_named(preset_name: String) -> bool:
	return preset_name in list_loadout_presets()


## 重命名一套配装，位置不变。新名字为空、同名或与已有配装冲突时返回 false。
func rename_loadout_preset(old_name: String, new_name: String) -> bool:
	var clean_old := old_name.strip_edges()
	var clean_new := new_name.strip_edges()
	if clean_new == "" or clean_new == clean_old or is_builtin_preset(clean_old) \
			or is_builtin_preset(clean_new):
		return false
	var presets := _read_presets()
	for item in presets:
		if typeof(item) == TYPE_DICTIONARY and String(item.get("name", "")) == clean_new:
			return false
	var renamed := false
	for i in presets.size():
		var item: Variant = presets[i]
		if typeof(item) == TYPE_DICTIONARY and String(item.get("name", "")) == clean_old:
			var entry: Dictionary = item
			entry["name"] = clean_new
			presets[i] = entry
			renamed = true
			break
	if not renamed:
		return false
	return _write_presets(presets)


## 已保存的配装名，顺序稳定，供部署台列按钮。
func list_loadout_presets() -> Array[String]:
	var out: Array[String] = builtin_preset_names()
	for item in _read_presets():
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var name := String(item.get("name", ""))
		if name != "" and not name in out:
			out.append(name)
	return out


func has_loadout_preset() -> bool:
	return not list_loadout_presets().is_empty()


## 一套已存配装的来源：模组导入的返回 "mod"，其余返回 "local"。
## 内置配装不算在已存列表里，调用方自己用 is_builtin_preset() 判。
func preset_origin(preset_name: String) -> String:
	for item in _read_presets():
		if typeof(item) != TYPE_DICTIONARY:
			continue
		if String(item.get("name", "")) != preset_name:
			continue
		var origin := String(item.get("origin", "local"))
		return "mod" if origin == "mod" else "local"
	return "local"


## 取一套已存配装的原始条目（含全部字段），给"导出配装"用。找不到返回空字典。
func loadout_preset_entry(preset_name: String) -> Dictionary:
	for item in _read_presets():
		if typeof(item) == TYPE_DICTIONARY and String(item.get("name", "")) == preset_name:
			return item.duplicate(true)
	return {}


## 把当前手上的配装打包成可导出的条目。
## weapons 是三格槽位字典 {"large1":..,"large2":..,"sidearm":..}：制作配装页自己维护它，
## 其余字段（弹药/医疗/护甲/配件）全部取当前 GameState，和部署台"保存当前配装"是同一份数据。
func preset_entry_for_export(preset_name: String, weapons: Dictionary) -> Dictionary:
	var clean_name := preset_name.strip_edges()
	if clean_name == "":
		clean_name = "默认"
	var entry := _build_preset_entry(clean_name, weapons)
	entry["origin"] = "export"
	return entry


## 读取指定配装并立刻作用到全局状态，返回三格武器选择（部署台据此重建界面）。
## 名字为空时优先读"默认"那一套，没有才退回第一套；指定名字找不到返回空字典。
## 不能直接"空名字 = 第一套"：存档里可能先有别的命名配装，那样默认读出的
## 永远是别人那套，部署台"读配装"必点一下和预期不符（冒烟也因此在脏档上翻车）。
func load_loadout_preset(preset_name := "") -> Dictionary:
	var presets := _read_presets()
	var entry: Dictionary = builtin_preset_entry(preset_name)
	if preset_name == "":
		for item in presets:
			if typeof(item) != TYPE_DICTIONARY:
				continue
			var named: Dictionary = item
			if String(named.get("name", "")) == "默认":
				entry = named
				break
	for item in presets:
		if not entry.is_empty():
			break
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var item_dict: Dictionary = item
		if preset_name == "" or String(item_dict.get("name", "")) == preset_name:
			entry = item_dict
			break
	if entry.is_empty():
		return {}

	var weapons: Variant = entry.get("weapons", {})
	if typeof(weapons) != TYPE_DICTIONARY:
		return {}

	var ammo: Variant = entry.get("ammo", {})
	if typeof(ammo) == TYPE_DICTIONARY:
		ammo_per_slot = _ammo_slot_map(ammo)

	var throwables: Variant = entry.get("throwables", {})
	if typeof(throwables) == TYPE_DICTIONARY:
		for id in THROWABLE_IDS:
			deployed_throwables[id] = int(throwables.get(id, 0))

	var medical: Variant = entry.get("medical", {})
	if typeof(medical) == TYPE_DICTIONARY:
		for id in MEDICAL_IDS:
			deployed_medical[id] = int(medical.get(id, 0))

	set_rig(String(entry.get("rig_id", rig_id)))
	# 支援携带枚数的上限由胸挂决定，必须排在 set_rig 之后。
	# 新档存按弹种的明细；旧档只有总数，按弹种顺序铺开。
	var by_type: Variant = entry.get("support_carry_by_type", null)
	if typeof(by_type) == TYPE_DICTIONARY:
		support_carry_by_type.clear()
		for raw_id in SUPPORT_MARKER_IDS:
			var sid := String(raw_id)
			var n := int((by_type as Dictionary).get(sid, 0))
			if n > 0:
				support_carry_by_type[sid] = n
		clamp_support_carry()
	else:
		set_support_carry(int(entry.get("support_carry", 0)))
	set_carrier(String(entry.get("carrier_id", player_loadout.carrier_id)))
	set_plate_material(String(entry.get(
		"plate_material", player_loadout.plate_material)))
	set_plate_level(int(entry.get("plate_level", player_loadout.plate_level)))
	var parts: Array[String] = []
	var raw_parts: Variant = entry.get("plate_parts", [])
	if typeof(raw_parts) == TYPE_ARRAY:
		for part in raw_parts:
			parts.append(String(part))
	set_plate_parts(parts)
	set_helmet(String(entry.get("helmet_id", player_loadout.helmet_id)))
	set_mask(String(entry.get("mask_id", player_loadout.mask_id)))
	set_headset(String(entry.get("headset_id", player_loadout.headset_id)))
	sync_armor_from_legacy()

	# 背包里额外携带的瞄具。没买过/超限的条目由 sanitize 剔掉，不会白送。
	carried_optics.clear()
	var optics: Variant = entry.get("carried_optics", [])
	if typeof(optics) == TYPE_ARRAY:
		for raw_optic in optics:
			var oid := String(raw_optic)
			if oid != "" and not oid in carried_optics:
				carried_optics.append(oid)
	sanitize_carried_optics()

	# 佩戴的光学设备（夜视/热成像）。没买过的清空，不在这里白送。
	var device_id := String(entry.get("device", ""))
	if device_id != "" and not set_equipped_device(device_id):
		set_equipped_device("")

	# 手持道具与部署物：只恢复"带哪件"，件数交给 sync_carried_gear() 按上限重算。
	# 没解锁/没买断的条目直接清空，不在这里白送。
	equipped_equipment = ""
	var gear_id := String(entry.get("equipment", ""))
	if gear_id != "" and GearDefs.is_equipment(gear_id) and gear_available(gear_id):
		equipped_equipment = gear_id
	equipped_deployable = ""
	var dep_id := String(entry.get("deployable", ""))
	if dep_id != "" and GearDefs.is_deployable(dep_id) and gear_available(dep_id):
		equipped_deployable = dep_id
	# 部署物每局只带一种：优先读新档的列表，老档没有列表就退回上面的 deployable。
	carried_deployables.clear()
	var dep_list: Variant = entry.get("carried_deployables", [])
	if typeof(dep_list) == TYPE_ARRAY:
		for raw_dep in dep_list:
			var did := String(raw_dep)
			if did != "" and GearDefs.is_deployable(did) and gear_available(did):
				carried_deployables.append(did)
				break
	if carried_deployables.is_empty() and equipped_deployable != "":
		carried_deployables.append(equipped_deployable)
	carry_deployables = bool(entry.get("carry_deployables", not carried_deployables.is_empty()))
	if carried_deployables.is_empty():
		carry_deployables = false
	elif equipped_deployable == "":
		equipped_deployable = String(carried_deployables[0])
	sync_carried_gear()

	# 配件按存档覆盖；equip_attachment 会校验枪型兼容和是否已拥有，
	# 预设里引用了没买过的配件时直接跳过，不会白送。
	attachments_by_weapon.clear()
	var attachments: Variant = entry.get("attachments", {})
	if typeof(attachments) == TYPE_DICTIONARY:
		var attachment_map := _attachment_map(attachments)
		for raw_wid in attachment_map:
			var slots: Dictionary = attachment_map[raw_wid]
			for raw_slot in slots:
				equip_attachment(String(raw_wid), String(raw_slot), String(slots[raw_slot]))
	# 预设里写死了未解锁 / 未买断的护甲装具时，恢复完统一降级到可用件。
	sanitize_gear()
	return weapons.duplicate(true)


## 删除一套配装。名字不存在时返回 false，文件保持原样。
func delete_loadout_preset(preset_name: String) -> bool:
	if is_builtin_preset(preset_name):
		return false
	var presets := _read_presets()
	var kept: Array = []
	var removed := false
	for item in presets:
		if typeof(item) == TYPE_DICTIONARY \
				and String(item.get("name", "")) == preset_name:
			removed = true
			continue
		kept.append(item)
	if not removed:
		return false
	return _write_presets(kept)


func _read_presets() -> Array:
	var path := _preset_path()
	if not FileAccess.file_exists(path):
		return _migrate_legacy_presets()
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return []
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != TYPE_DICTIONARY:
		return []
	var raw: Variant = (parsed as Dictionary).get("presets", [])
	if typeof(raw) != TYPE_ARRAY:
		return []
	var out: Array = []
	for item in raw:
		if typeof(item) == TYPE_DICTIONARY:
			out.append(item)
	return out


func _write_presets(presets: Array) -> bool:
	var file := FileAccess.open(_preset_path(), FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify({"version": 1, "presets": presets}, "  "))
	return true


## 旧存档只有一套 loadout_preset.cfg：第一次读取新格式时搬成名为“默认”的配装。
func _migrate_legacy_presets() -> Array:
	var legacy := _legacy_preset_path()
	if not FileAccess.file_exists(legacy):
		return []
	var cfg := ConfigFile.new()
	if cfg.load(legacy) != OK:
		return []
	var weapons: Variant = cfg.get_value("kit", "weapons", {})
	if typeof(weapons) != TYPE_DICTIONARY:
		return []
	var entry := {
		"name": "默认",
		"weapons": (weapons as Dictionary).duplicate(true),
		"ammo": cfg.get_value("kit", "ammo", {}),
		"throwables": cfg.get_value("kit", "throwables", {}),
		"medical": cfg.get_value("kit", "medical", {}),
		"carrier_id": cfg.get_value("kit", "carrier_id", player_loadout.carrier_id),
		"plate_material": cfg.get_value(
			"kit", "plate_material", player_loadout.plate_material),
		"plate_level": cfg.get_value("kit", "plate_level", player_loadout.plate_level),
		"plate_parts": cfg.get_value("kit", "plate_parts", []),
		"helmet_id": cfg.get_value("kit", "helmet_id", player_loadout.helmet_id),
		"mask_id": cfg.get_value("kit", "mask_id", "mask_none"),
		"headset_id": cfg.get_value("kit", "headset_id", "headset_none"),
		"rig_id": cfg.get_value("kit", "rig_id", rig_id),
	}
	var migrated: Array = [entry]
	_write_presets(migrated)
	return migrated


## 一把枪的部署价。空串 / "无" / 未知 id 都算 0。
func weapon_price_of(weapon_id: String) -> int:
	if weapon_id == "":
		return 0
	for def: WeaponDef in WeaponDefs.all():
		if def.id == weapon_id:
			return def.price
	return 0


## 这一趟要交的押金：生涯局按当前配装估，非生涯或没接单为 0。
## 部署台显示与余额检查走这里，别让玩家看到 $800 结果扣 $1,300。
func career_deposit_due() -> int:
	# 训练合同不扣押金：新手第一课不该因为押金不够被挡在部署台。
	if career_training_planned():
		return 0
	if career_deposit > 0:
		return career_deposit
	if not career_pending and not career_active():
		return 0
	return int(round(float(deployment_setup_fee()) * CareerStateScript.deposit_rate(int(profile.level))))


## 押金：出击时收，成功全退，失败没收。钱不够返回 false 且不扣款。
func career_charge_deposit() -> bool:
	if not career_active() or career_deposit <= 0:
		return true
	if not spend(career_deposit):
		return false
	career_deposit_paid = true
	return true


## 收取部署费。钱不够返回 false 且不扣款，由调用方决定怎么提示。
func charge_deployment() -> bool:
	# 不在这里重算携带数量：_deploy() 已经同步过一次，
	# 再同步会把调用方先算好的预估费用改掉（SMOKE 报过差一份部署物的钱）。
	return spend(deploy_total_cost())


## 敌人对玩家的伤害倍率。难度不再靠 TTK 区分：高难度是"用更少的兵打出更复杂的战术"，
## 单发伤害保持 EnemyTypes 原值，这个接口留着只为不改所有调用点。
func enemy_damage_mult() -> float:
	return 1.0


func difficulty_label() -> String:
	return DIFFICULTY_LABELS[difficulty]


func cycle_difficulty() -> void:
	difficulty = (difficulty + 1) % DIFFICULTY_LABELS.size()


func armor_label() -> String:
	sync_armor_from_legacy()
	var lo := player_loadout
	var carrier_name := String(Items.armor_carrier(lo.carrier_id).get("name", "无防弹衣"))
	if lo.carrier_id == "carrier_none" or lo.plate_parts.is_empty():
		return carrier_name
	var material_name := String(Items.plate_material(lo.plate_material).get("name", ""))
	var level_name := String(Items.plate_level(lo.plate_level).get("name", ""))
	var parts: Array[String] = []
	for part in lo.plate_slots():
		var count := lo.part_count(part)
		if count > 0:
			parts.append("%s%d" % [Items.plate_part_label(part), count])
	return "%s %s ×%d（%s｜%s）" % [
		material_name, level_name, lo.plate_parts.size(), carrier_name,
		" ".join(parts)]


func helmet_label() -> String:
	if player_loadout.helmet_id != "helmet_none":
		var helmet := Items.helmet_def(player_loadout.helmet_id)
		if not helmet.is_empty():
			return String(helmet.get("name", "无头盔"))
	var legacy: int = clampi(player_loadout.helmet_level, 0, EQUIP_LABELS.size() - 1)
	return EQUIP_LABELS[legacy]


## 当前手持武器的弹种展示名，如 "5.56×45mm M855"。暂停菜单与结算用。
## 优先用 Loadout.AMMO_LABELS（口径 + 弹种全名），旧 id 再退回 Items 的短名。
func ammo_label() -> String:
	var ammo_id: String = String(player_loadout.ammo_type)
	if ammo_id == "":
		return "无"
	var label: String = String(Loadout.AMMO_LABELS.get(ammo_id, ""))
	if label != "":
		return label
	return String(Items.ammo_def(ammo_id).get("name", ammo_id))


## 暂停菜单用：按 ARMOR_CARRIERS 顺序切换防弹衣载体，并自动装满插板。
func cycle_armor() -> void:
	var ids := Items.armor_carrier_ids()
	var index := ids.find(player_loadout.carrier_id)
	var next_id: String = ids[(index + 1) % ids.size()] if index >= 0 else ids[0]
	player_loadout.set_carrier(next_id)
	if player_loadout.carrier_id != "carrier_none":
		player_loadout.fill_plates()


## 暂停菜单用：按 HELMETS 顺序切换头盔。
func cycle_helmet() -> void:
	var ids := Items.helmet_ids()
	var index := ids.find(player_loadout.helmet_id)
	var next_id: String = ids[(index + 1) % ids.size()] if index >= 0 else ids[0]
	player_loadout.set_helmet(next_id)


# ================================================================ 护甲 2.0 配置入口
# 部署台（deploy_screen.gd）请优先调用这些方法；直接改 player_loadout 字段
# 也可以，但要记得调用 player_loadout.sanitize() / refresh_legacy_mirrors()。

## 旧接口：按旧插板 id 设置护甲。转换成新系统的材质+等级+轻型载体。
func set_plate(id: String) -> void:
	if id == "" or id == "plate_none":
		player_loadout.carrier_id = "carrier_none"
		player_loadout.plate_parts.clear()
		player_loadout.armor_level = 0
		player_loadout.plate_id = "plate_none"
		player_loadout.armor_parts.clear()
		return
	var mapping := Items.plate_legacy_mapping(id)
	if mapping.is_empty():
		return
	player_loadout.plate_material = String(mapping.get("material", "composite"))
	player_loadout.plate_level = int(mapping.get("level", 3))
	player_loadout.carrier_id = "carrier_light"
	player_loadout.plate_parts.clear()
	player_loadout.plate_parts.append("chest")
	player_loadout.plate_parts.append("back")
	player_loadout.sanitize()
	player_loadout.refresh_legacy_mirrors()


func set_carrier(id: String) -> void:
	player_loadout.set_carrier(id)


func set_plate_material(id: String) -> void:
	player_loadout.set_plate_material(id)


func set_plate_level(level: int) -> void:
	player_loadout.set_plate_level(level)


func set_plate_parts(parts: Array[String]) -> void:
	player_loadout.set_plate_parts(parts)


func toggle_plate_part(part: String) -> void:
	player_loadout.toggle_plate_part(part)


func set_helmet(id: String) -> void:
	player_loadout.set_helmet(id)


func set_mask(id: String) -> void:
	player_loadout.set_mask(id)


func set_headset(id: String) -> void:
	player_loadout.set_headset(id)


func set_night(enabled: bool) -> void:
	night_mode = enabled


## 切换任务时段。cycle 固定从白天开始，之后由 main 每 10 分钟翻转。
func set_time_mode(mode: String) -> void:
	time_mode = mode if mode in TIME_MODES else "day"
	night_mode = time_mode == "night"


func set_rig(id: String) -> void:
	if Items.rig(id).is_empty():
		return
	rig_id = id


## 当前载体所有部位的插板总容量（各部位上限之和，不是必须装满）。
func max_plates() -> int:
	return player_loadout.max_plates()


func plate_slots() -> Array[String]:
	return player_loadout.plate_slots()


## 分部位插板：某部位的容量上限（胸 4 / 腹 2 / 背 4 / 左右肩各 1 / 左右侧各 1）。
func plate_part_capacity(part: String) -> int:
	return player_loadout.part_capacity(part)


## 某部位已经装了几块。
func plate_part_count(part: String) -> int:
	return player_loadout.part_count(part)


## 某部位还能不能再加一块；界面用它在按钮置灰前做判断。
func can_add_plate(part: String) -> bool:
	return player_loadout.can_add_plate(part)


## 往某部位加一块插板；部位不可用或已满返回 false。
## 不在这里写盘：部署台点击频率高，和 set_plate_material 等入口保持一致，
## 由部署确认 / 买断 / 任务结算统一落盘。
func add_plate(part: String) -> bool:
	return player_loadout.add_plate(part)


## 从某部位卸一块插板（先卸报废的板）；没有板可卸返回 false。
func remove_plate(part: String) -> bool:
	return player_loadout.remove_plate(part)


## 清空某部位的插板。
func clear_plate_part(part: String) -> void:
	player_loadout.clear_part(part)


func max_magazines() -> int:
	return player_loadout.max_magazines()


## 旧存档 / 旧部署台迁移：把 plate_id、armor_level、armor_parts 搬到新字段。
## 已经有新配置时不覆盖，只刷新兼容镜像。
func sync_plate_from_legacy() -> void:
	var lo := player_loadout
	if lo.carrier_id == "carrier_none" and not lo.plate_parts.is_empty():
		lo.carrier_id = Items.carrier_for_parts(lo.plate_parts)
	if lo.carrier_id != "carrier_none" or not lo.plate_parts.is_empty():
		lo.sanitize()
		lo.refresh_legacy_mirrors()
		return

	var legacy_plate := lo.plate_id
	if legacy_plate == "":
		legacy_plate = "plate_none"
	if legacy_plate == "plate_none" and lo.armor_level > 0:
		legacy_plate = Items.plate_from_legacy_level(lo.armor_level)
	if legacy_plate == "plate_none":
		lo.carrier_id = "carrier_none"
		lo.plate_parts.clear()
		lo.refresh_legacy_mirrors()
		return

	var mapping := Items.plate_legacy_mapping(legacy_plate)
	if mapping.is_empty():
		return
	lo.plate_material = String(mapping.get("material", "composite"))
	lo.plate_level = int(mapping.get("level", 3))
	# 旧存档没写部位时按前后两块板处理。
	var parts: Array[String] = []
	for raw_part in lo.armor_parts:
		parts.append(String(raw_part))
	if parts.is_empty():
		parts.append("chest")
		parts.append("back")
	lo.carrier_id = Items.carrier_for_parts(parts)
	lo.plate_parts.clear()
	for part in parts:
		lo.plate_parts.append(part)
	lo.sanitize()
	lo.refresh_legacy_mirrors()


## 新增：处理 carrier_id 与旧存档字段的兼容。
## - carrier_id 非法 → 无防弹衣；
## - 只有旧护甲字段时转成新配置；
## - 旧 helmet_level > 0 且 helmet_id 还是 none → 映射到对应头盔；
## - 最后裁剪 plate_parts 并刷新旧字段镜像。
func sync_armor_from_legacy() -> void:
	var lo := player_loadout
	if Items.armor_carrier(lo.carrier_id).is_empty():
		lo.carrier_id = "carrier_none"
	# 部署台直接写 plate_parts、忘了先设载体时，按部位推断一个载体，
	# 避免 sanitize() 把插板全部清掉。
	if lo.carrier_id == "carrier_none" and not lo.plate_parts.is_empty():
		lo.carrier_id = Items.carrier_for_parts(lo.plate_parts)
	if lo.carrier_id == "carrier_none" and lo.plate_parts.is_empty() \
			and (lo.armor_level > 0 or (lo.plate_id != "" and lo.plate_id != "plate_none")):
		sync_plate_from_legacy()
	if lo.helmet_id == "helmet_none" and lo.helmet_level > 0:
		lo.helmet_id = Items.helmet_from_legacy_level(lo.helmet_level)
	lo.sanitize()
	lo.refresh_legacy_mirrors()


func cycle_ammo() -> void:
	player_loadout.cycle_ammo()


# ================================================================ 物品与配件

## 开局配装：每把枪一个瞄具、几件通用配件和基础物资。
func _grant_starting_kit() -> void:
	if not inventory.is_empty():
		return
	for raw_wid in DEFAULT_OPTICS:
		var wid: String = String(raw_wid)
		var aid: String = String(DEFAULT_OPTICS[raw_wid])
		# 付费瞄具不白送：DEFAULT_OPTICS 里写的是"推荐配置"，
		# 开局没买断就退回机瞄（ensure_weapon_optic 负责兜底）。
		if int(Items.attachment(aid).get("price", 0)) <= 0:
			_grant_attachment(aid)
			attachments_by_weapon[wid] = {"optic": aid}
		else:
			ensure_weapon_optic(wid)
	for aid: String in STARTER_ATTACHMENTS:
		_grant_attachment(aid)
	# 开局弹药按口径发默认弹种：5.56/9mm 最通用给最多，狙击口径给最少。
	# 旧存档里的 ammo_556 等旧 id 会继续留在 inventory 里但不影响新配装。
	_grant_starter_ammo()
	# 开局只给急救包 1 + 绷带 2：其余医疗与全部投掷物都要在「购买」页解锁并买断。
	add_item("medkit", 1)
	add_item("bandage", 2)


func _grant_attachment(id: String) -> void:
	if Items.attachment(id).is_empty():
		return
	if not id in equipped_attachments:
		equipped_attachments.append(id)
	add_item(id, 1)


func add_item(id: String, count: int = 1) -> void:
	if id == "" or count <= 0:
		return
	var key := String(_inv.add(id, count))
	if key == "":
		return
	_note_run_loot(key, count)


## 局内进包记账：件数进「本局拾取」，可流通的东西另记到 _run_loot 等结算自动变现。
func _note_run_loot(key: String, count: int) -> void:
	if not career_active() or _run_settling:
		return
	career_run_loot += count
	# 生涯局内进包的东西默认算战利品：回来自动变现，不让局内拾取变成免费补给。
	if _auto_sellable(key):
		_run_loot[key] = int(_run_loot.get(key, 0)) + count


## 从敌人身上捡到的件数带损坏词条：按 40/40/20 抽一档记进 _damaged_counts。
## 用途是让「捡到的东西不如买的」这件事可见——医疗按档衰减药效，其它按档折价。
func add_loot_item(id: String, count: int = 1, rng: RandomNumberGenerator = null) -> String:
	if id == "" or count <= 0:
		return ""
	var tier: String = GearDamageScript.roll(rng)
	var key := String(_inv.add_with_tier(id, count, tier))
	if key == "":
		return ""
	_note_run_loot(key, count)
	return tier


## 局内捡到出击配装之外的枪时记账。已经在出击配装里的（自己的枪换手捡回）不算。
func career_note_weapon(id: String) -> void:
	if id == "" or not career_active():
		return
	if (_run_loadout_backup.get("ids", []) as Array).has(id):
		return
	if not _run_weapons.has(id):
		_run_weapons.append(id)


## 二手枪回收价：标价五折。敌人手里的枪不是新枪，不能按店面价折。
func weapon_resale_price(id: String) -> int:
	var def: WeaponDef = WeaponDefs.by_id(id)
	if def == null:
		return 0
	return maxi(1, int(round(float(def.price) * WEAPON_RESALE)))


## 成功撤离：把这一局捡来的枪按二手价卖掉，然后把配装还原成出击时那套。
func _sell_run_weapons() -> int:
	var total := 0
	for id in _run_weapons:
		total += weapon_resale_price(id)
	_run_weapons.clear()
	_restore_run_loadout()
	if total > 0:
		earn(total)
	return total


## 阵亡/任务失败结算时的实物掉落：带进场的武器与所穿装具各扣一份买来的实物。
## 注意：career_abort（中途退出）不走这里，只清战利品/缴获枪，不扣装具。
## 开局配发件是隐式份数、不写进 owned_* 列表，所以 find 找不到、天然不掉；
## 但玩家额外买断的同款 starter 实物在列表里，穿了/带了就照常扣一份。
## 返回被扣掉的 id 列表（结算面板/自检读）。
func _lose_run_equipment() -> Array[String]:
	var lost: Array[String] = []
	for raw in deployed_weapon_ids:
		var wid := String(raw)
		if wid == "":
			continue
		var wi := owned_weapons.find(wid)
		if wi >= 0:
			owned_weapons.remove_at(wi)
			lost.append(wid)
	var lo := player_loadout
	var wear: Array[String] = [String(lo.carrier_id), String(lo.helmet_id),
		String(lo.mask_id), String(lo.headset_id), String(lo.rig_id)]
	if not lo.plate_parts.is_empty():
		wear.append(plate_gear_id(lo.plate_material, lo.plate_level))
	for raw in wear:
		var gid := String(raw)
		if gid == "" or gear_kind(gid) == "":
			continue
		var gi := owned_gear.find(gid)
		if gi >= 0:
			owned_gear.remove_at(gi)
			lost.append(gid)
	if not lost.is_empty():
		sanitize_gear()
		_save_armory()
	return lost


## 失败/中止：捡来的枪不带走，配装照样还原。
func _discard_run_weapons() -> void:
	_run_weapons.clear()
	_restore_run_loadout()


## 还原出击配装。快照为空（非生涯局）时什么也不做。
func _restore_run_loadout() -> void:
	if _run_loadout_backup.is_empty():
		return
	deployed_weapon_ids.assign(_run_loadout_backup.get("ids", []))
	deployed_slot_keys.assign(_run_loadout_backup.get("keys", []))
	_run_loadout_backup = {}


## 从库存里拿走一件「最破的」：有残破先给残破，再磕碰，最后动完好品。
## 返回被拿走那一件的损坏档（"" = 完好）。敌人掉落的医疗品因此会先被消耗掉。
func take_item_for_use(id: String) -> String:
	return String(_inv.take_damaged_first(id))


## 某个 id 各损坏档还剩几件：{tier: count}，界面显示用。
func damaged_counts_of(id: String) -> Dictionary:
	return _inv.tier_counts_of(id)


func remove_item(id: String, count: int = 1) -> void:
	# 扣件同时收口档位（先扣最破的一档）：以前这里只改 inventory，档位记录留着，
	# 之后买来的完好品就会被 take_item_for_use 当成残破件扣掉。
	_inv.remove(id, count)


func item_count(id: String) -> int:
	return int(_inv.count(id))


# ---- 库存口径：容量 / 堆数 / 快照 ----
#
# 以前「背包有多重」分成三套口径各算各的：gear_carry_weight() 只算道具与部署物、
# 弹药走 carried_ammo_weight、医疗与投掷物走 deployed_* 计数，配件一件都不计。
# 这里补一个统一入口，只统计 inventory 里的堆，供界面与调试面板使用；
# 不接进 Loadout.total_weight()，否则会和上面那几套重复计重。

## 背包里所有东西的重量（kg）：消耗品按单件 weight、弹药按口径单发重量、配件按 weight。
func inventory_weight_kg() -> float:
	return float(_inv.weight_kg())


## 能显示在物品栏网格里的堆数（目录里查不到的孤儿 id 不算）。
func inventory_stack_count() -> int:
	return int(_inv.visible_stack_count())


## 库存口径快照：{stacks, visible_stacks, orphans, units, ammo_rounds, attachments, weight_kg}。
func inventory_report() -> Dictionary:
	return _inv.report()


## 读档恢复损坏档位：交给模型校验，孤儿 id / 超额档会被自然截掉。
func restore_damaged_counts(raw: Dictionary) -> void:
	_damaged_counts = raw

# ---- PAWN 寄卖：把库存里不要的消耗品挂出去卖 ----
#
# 报价 = 原价 × 损坏档折价 × 当日行情 ×（1 - 交易税）。
# 交易税定性为「钱从玩家流出去的一种」，和授权费、整备费同级（17.12），
# 所以出售本身不收费，只在成交价里扣这一笔，界面直接把税后金额写出来。

const PAWN_TAX := 0.12

## 敌人手里的枪回收价：标价五折（不是新枪，也不是寄卖行情）。
## 局内捡枪只影响这一局：撤离折现后配装还原成出击时那套（见 _sell_run_weapons）。
const WEAPON_RESALE := 0.5


## 当日行情系数：0.90–1.10，用日期哈希固定，同一天内反复进终端报价不变。
func pawn_market_mult() -> float:
	var d := Time.get_date_dict_from_system()
	var key := int(d.get("year", 2026)) * 10000 + int(d.get("month", 1)) * 100 + int(d.get("day", 1))
	var r := (key * 2654435761) % 21
	return 0.90 + float(r) * 0.01


## 一件物品的原价：投掷物表 → 消耗品表 → 通用条目，都没有就是 0（不可卖）。
func pawn_base_price(id: String) -> int:
	var p := int(THROWABLE_PRICES.get(id, 0))
	if p <= 0:
		p = int(Items.consumable(id).get("price", 0))
	if p <= 0:
		p = int(Items.item(id).get("price", 0))
	return p


## 报价（税后到账额）。tier 传 "" 视为完好。
func pawn_price(id: String, tier: String) -> int:
	var base := pawn_base_price(id)
	if base <= 0:
		return 0
	var t := tier if tier != "" else GearDamageScript.INTACT
	var raw := float(base) * GearDamageScript.price_mult(t) * pawn_market_mult()
	return maxi(1, int(round(raw * (1.0 - PAWN_TAX))))


## 可卖清单：[{id, name, count, tiers:{tier:count}, price:{tier:金额}}]。
## 买断制的配件/装备不回卖（它们走授权与配装，卖了会打乱 owned 状态），任务道具也不卖。
func pawn_listing() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for raw_id in inventory.keys():
		var id := String(raw_id)
		if int(inventory[id]) <= 0:
			continue
		if Items.is_attachment(id) or Items.is_gear(id) or Items.is_mission_item(id):
			continue
		var base := pawn_base_price(id)
		if base <= 0:
			continue
		var tiers := damaged_counts_of(id)
		var total := item_count(id)
		var intact := total
		for n in tiers.values():
			intact -= int(n)
		# 模型保证档位之和不超过件数，这里再兜一次，避免旧存档里算出负数完好件。
		intact = maxi(0, intact)
		if intact > 0:
			tiers[GearDamageScript.INTACT] = intact
		var prices := {}
		for t in tiers.keys():
			prices[String(t)] = pawn_price(id, String(t))
		out.append({
			"id": id,
			"name": String(Items.item(id).get("name", id)),
			"count": total,
			"tiers": tiers,
			"price": prices,
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var an := String(a.get("name", ""))
		var bn := String(b.get("name", ""))
		if an != bn:
			return an < bn
		# 同名并列时用 id 兜底：只按名字排序时，同价同名的两行顺序随字典插入顺序变，
		# 界面每刷新一次就换位。
		return String(a.get("id", "")) < String(b.get("id", "")))
	return out


## 卖一件：和医用品使用一样先动最破的那件。返回 {ok, tier, income}。
func pawn_sell(id: String) -> Dictionary:
	if item_count(id) <= 0:
		return {"ok": false, "tier": "", "income": 0}
	var tier := take_item_for_use(id)
	var income := pawn_price(id, tier)
	if income <= 0:
		return {"ok": false, "tier": tier, "income": 0}
	earn(income)
	persist_progress()
	return {"ok": true, "tier": tier, "income": income}


## 战利品自动出售：只收可流通的消耗品/弹药/投掷物，配件与买断装备是永久资产。
func _auto_sellable(id: String) -> bool:
	if Items.is_attachment(id) or Items.is_gear(id) or Items.is_mission_item(id):
		return false
	return pawn_base_price(id) > 0


## 成功撤离：本局捡到的东西按寄卖口径（原价 × 损坏折价 × 行情 × (1-税)）自动卖掉。
## Rick 的要求：武器/战利品带回来直接变现，桌面不再提供 PAWN 软件。
func _auto_sell_run_loot() -> int:
	if _run_loot.is_empty():
		return 0
	var total := 0
	for raw_id in _run_loot.keys():
		var id := String(raw_id)
		for i in int(_run_loot[id]):
			if item_count(id) <= 0:
				break
			var tier := take_item_for_use(id)
			total += pawn_price(id, tier)
	_run_loot.clear()
	if total > 0:
		earn(total)
	return total


## 失败：本局捡到的东西跟着这一次一起丢，不能留着下次再用。
func _discard_run_loot() -> void:
	for raw_id in _run_loot.keys():
		var id := String(raw_id)
		for i in int(_run_loot[id]):
			if item_count(id) <= 0:
				break
			take_item_for_use(id)
	_run_loot.clear()


# ---- 任务道具（只能局内拾取，不进商店/配装/存档）----

## 本局拿到的任务道具：id → 件数。换局清空，从不写存档。
func add_mission_item(id: String, count: int = 1) -> void:
	if not Items.is_mission_item(id) or count <= 0:
		return
	mission_items[id] = int(mission_items.get(id, 0)) + count


func remove_mission_item(id: String, count: int = 1) -> void:
	var left := int(mission_items.get(id, 0)) - count
	if left > 0:
		mission_items[id] = left
	else:
		mission_items.erase(id)


func mission_item_count(id: String) -> int:
	return int(mission_items.get(id, 0))


## 任务道具的总重量（kg）。情报箱 8kg 要压在移速上，不能"凭空自己走"。
func mission_carry_weight() -> float:
	var total := 0.0
	for id in mission_items.keys():
		total += Items.mission_item_weight(String(id)) * float(mission_items[id])
	return total


## 任务道具负重对移速的惩罚：情报箱 8kg 约 -18%，C4 1.6kg 约 -3.5%。
## 和护甲一样按"重量换速度"，任务道具不能凭空无重量地跟着你走。
func mission_carry_speed_mult() -> float:
	return clampf(1.0 - mission_carry_weight() * 0.022, 0.72, 1.0)


## 旧存档/旧掉落里的弹药键合并到真实弹种 id，避免同一种子弹分成两堆。
func normalize_ammo_stacks() -> void:
	# 件数与档位一起归一化，否则旧弹药 id 的档位会变成查不到件数的孤儿，
	# pawn_listing() 里「完好 = 总数 - 各档之和」就会算成负数。
	_inv.normalize()


## 部署会按配装重发满匣，上一趟退弹留下的散装弹不能带进新任务。
## 否则"退弹 → 重新部署"会在满匣之外再多出一套子弹。
func clear_loose_ammo() -> void:
	# 走 set_count(0) 而不是直接 erase：弹药上的损坏档位要一起清，不能留孤儿档位。
	for id in inventory.keys():
		if Items.is_ammo(String(id)):
			_inv.set_count(String(id), 0)


## 配件是否已拥有。价格为零的原厂配件恒可用。
func owned_attachment(id: String) -> bool:
	if campaign_active():
		var fixed: Dictionary = campaign.loadout().get("attachments", {})
		for wid in fixed:
			var slots: Dictionary = fixed[wid]
			if slots.values().has(id):
				return true
	# 训练场 / 死亡竞赛 / F1 全解锁：配件（含瞄具）直接算已拥有，不必再买。
	if armory_active():
		return true
	var a := Items.attachment(id)
	if a.is_empty():
		return false
	if int(a.get("price", 0)) <= 0:
		return true
	return equipped_attachments.has(id)


## 某把枪当前槽位上的配件 id；空串表示原厂状态。
## 弹匣槽没配过时按 standard 处理，WeaponController 的容量计算不需要再判空。
func get_attachment(weapon_id: String, slot: String) -> String:
	# 特殊武器（缴获限定）的配件是出厂的，玩家改不了：这里优先返回预设，
	# 覆盖存档里可能残留的旧配件配置。
	var preset: Dictionary = WeaponDefs.special_attachments(weapon_id)
	if preset.has(slot):
		return String(preset[slot])
	var map: Dictionary = attachments_by_weapon.get(weapon_id, {})
	var aid := String(map.get(slot, ""))
	if aid == "" and slot == "mag":
		return "standard"
	return aid


## 某把枪实际生效的瞄具：配件槽优先，没配过就回退出厂 optic。
## 部署台判断“这个镜是不是已经装在枪上”必须用它，不能只看配件槽——
## AKM/SCAR/M249 这类枪的原厂瞄具没有写进 attachments_by_weapon。
func effective_optic(weapon_id: String) -> String:
	var aid := String(get_attachment(weapon_id, "optic"))
	if aid != "":
		return aid
	var def: WeaponDef = WeaponDefs.by_id(weapon_id)
	return def.optic if def != null else ""


## 把配件装到武器的指定槽位。传 none 或空串表示卸下。
func equip_attachment(weapon_id: String, slot: String, attachment_id: String) -> bool:
	if not Items.SLOTS.has(slot) or not weapon_id in WEAPON_IDS:
		return false
	# 特殊武器锁死改装：配件由 WeaponDefs.SPECIAL_ATTACHMENTS 决定。
	if WeaponDefs.is_special(weapon_id):
		return false
	if attachment_id == "" or attachment_id == "none":
		var old_id := get_attachment(weapon_id, slot)
		_clear_slot(weapon_id, slot)
		_return_attachment_to_stock(old_id)
		return true

	var valid := false
	for a: Dictionary in Items.attachments_for_slot(slot):
		if String(a.get("id", "")) == attachment_id:
			valid = true
			break
	if not valid or not owned_attachment(attachment_id):
		return false
	# 枪型兼容性：霰弹枪不装 mag，手枪不装枪托/握把等，统一由 Items 裁决。
	if not Items.attachment_allowed(attachment_id, weapon_id, slot):
		return false
	var prev_id := get_attachment(weapon_id, slot)
	_set_slot(weapon_id, slot, attachment_id)
	# 塔科夫语义：装上枪的配件离开库存（有实体件才扣）；被替换下来的付费旧件回库存。
	if item_count(attachment_id) > 0:
		remove_item(attachment_id, 1)
	if prev_id != attachment_id:
		_return_attachment_to_stock(prev_id)
	return true


## 能否把某件瞄具放进背包：必须是已购买的付费瞄具。
## 原厂机瞄价格为零、也已经装在各枪上，不需要再占背包位。
func can_carry_optic(id: String) -> bool:
	var a := Items.attachment_in_slot("optic", id)
	if a.is_empty():
		return false
	if int(a.get("price", 0)) <= 0:
		return false
	return owned_attachment(id)


## 部署台/空投拾取时把瞄具放进背包。已带过返回 true。
## 塔科夫语义：库存里有实体件（item_count>0）时按实体携带，不受旧 3 件上限约束；
## 没有实体件的旧存档/预设通道仍走 CARRIED_OPTIC_LIMIT 兜底。
func carry_optic(id: String) -> bool:
	if not can_carry_optic(id):
		return false
	if carried_optics.has(id):
		return true
	if item_count(id) <= 0 and carried_optics.size() >= CARRIED_OPTIC_LIMIT:
		return false
	carried_optics.append(id)
	return true


func uncarry_optic(id: String) -> bool:
	var at := carried_optics.find(id)
	if at < 0:
		return false
	carried_optics.remove_at(at)
	return true


## 换镜完成后把拆下来的旧镜放回背包；原厂机瞄不回包，背包满了也不再塞。
## 从枪上拆下来的付费镜视为实体物品：即便玩家没单独买过（枪的原厂镜），
## 也一并记入已拥有，否则它会从枪上消失且之后再也装不回去。
func stash_optic(id: String) -> void:
	var a := Items.attachment_in_slot("optic", id)
	if a.is_empty() or int(a.get("price", 0)) <= 0:
		return
	if not equipped_attachments.has(id):
		equipped_attachments.append(id)
	# 拆下来的镜回到库存实体；equip_attachment 的替换路径已回过一次时不重复加。
	if item_count(id) <= 0:
		add_item(id, 1)
	if not carried_optics.has(id) and (item_count(id) > 0 or carried_optics.size() < CARRIED_OPTIC_LIMIT):
		carried_optics.append(id)


## 剔除已不再拥有/重复/超限的条目，读档与部署前各校验一次。
func sanitize_carried_optics() -> void:
	var kept: Array[String] = []
	for raw_id in carried_optics:
		var id := String(raw_id)
		if not can_carry_optic(id) or kept.has(id):
			continue
		# 有库存实体件的按实体保留；纯名单通道的仍受旧上限约束。
		if item_count(id) > 0 or kept.size() < CARRIED_OPTIC_LIMIT:
			kept.append(id)
	carried_optics = kept


func _set_slot(weapon_id: String, slot: String, attachment_id: String) -> void:
	if not attachments_by_weapon.has(weapon_id):
		attachments_by_weapon[weapon_id] = {}
	attachments_by_weapon[weapon_id][slot] = attachment_id


func _clear_slot(weapon_id: String, slot: String) -> void:
	var map: Dictionary = attachments_by_weapon.get(weapon_id, {})
	map.erase(slot)
	if not attachments_by_weapon.has(weapon_id):
		attachments_by_weapon[weapon_id] = map


## 从枪上拆下的付费配件回到库存实体（原厂默认件/免费机瞄不回包）。
## 买断权保留在 equipped_attachments；库存件数才是背包里那张卡的真相。
func _return_attachment_to_stock(id: String) -> void:
	if id == "":
		return
	var a := Items.attachment(id)
	if a.is_empty() or int(a.get("price", 0)) <= 0:
		return
	var slot := String(a.get("slot", ""))
	if id == Items.default_attachment(slot):
		return
	add_item(id, 1)


## 通用购买入口。经济未启用时 spend() 直接放行且不扣款。
func buy_item(id: String) -> bool:
	if id == "":
		return false
	var item := Items.item(id)
	if item.is_empty():
		return false
	# 配件与装备是买断制，重复点击不应重复计费。
	if Items.is_attachment(id) and owned_attachment(id):
		return true
	# 升级树门禁：未解锁的配件不允许买断（不扣款）。armory_active / 无树节点照常放行。
	if Items.is_attachment(id) and not bool(tree_gate("attachment", id)["ok"]):
		return false
	if Items.is_gear(id) and item_count(id) > 0:
		return true
	# 护甲/头盔只在配置台里选择，费用统一由 charge_deployment() 按最终配装收取。
	# 这里只记录选择结果，否则部署时和购买时会对同一件装备各扣一次。
	var gear_slot := String(item.get("slot", ""))
	if Items.is_gear(id) and (gear_slot == "armor" or gear_slot == "helmet"):
		add_item(id, 1)
		return true
	var price := int(item.get("price", 0))
	if not spend(price):
		return false
	_ledger("item", id, String(item.get("name", id)), 1, price)
	if Items.is_attachment(id) and not id in equipped_attachments:
		equipped_attachments.append(id)
	add_item(id, 1)
	persist_progress()
	return true


# ================================================================ 按武器位的弹药配置

## 取某个武器位的弹药配置；缺失或字段非法时补默认值并写回。
## 返回的 Dictionary 就是 ammo_per_slot 里的那一份，改它即改全局配置。
## type 不在这里校验口径：GameState 不知道槽位里是哪把枪，
## 由 resolve_slot_ammo() 带着武器口径做最终校验与换算。
## 弹匣数量白名单是 1..8（Loadout.MAGAZINES），1/2/4/6/8 不再被改回 5。
func slot_ammo_config(slot_key: String) -> Dictionary:
	var cfg_value: Variant = ammo_per_slot.get(slot_key, {})
	var cfg: Dictionary = {}
	if typeof(cfg_value) == TYPE_DICTIONARY:
		cfg = cfg_value
	if typeof(cfg.get("type", "")) != TYPE_STRING:
		cfg["type"] = ""
	if not (int(cfg.get("magazines", 5)) in Loadout.MAGAZINES):
		cfg["magazines"] = 5
	ammo_per_slot[slot_key] = cfg
	return cfg


## 把某个槽位的弹药配置解析成"该武器口径下真实存在的弹种 id"。
## 旧存档的 fmj/ap/hp/tracer/subsonic 会映射到最接近的真实弹种：
## ap → 穿甲最高，hp → 伤害倍率最高，tracer → 曳光弹，其余用口径默认弹。
## 换武器后口径变了，原来的弹种也会自动落到新口径的默认弹。
## 结果会写回 ammo_per_slot，重复调用没有副作用。
func resolve_slot_ammo(slot_key: String, caliber_id: String) -> String:
	var cfg := slot_ammo_config(slot_key)
	var current: String = String(cfg.get("type", ""))
	var current_def: Dictionary = Items.ammo_def(current)
	if not current_def.is_empty():
		# 旧按枪弹药 id 会映射到真实弹种，这里统一落成映射后的规范 id。
		var canonical: String = String(current_def.get("id", current))
		# 口径一致就保留，换了枪才重新选默认弹。
		if caliber_id == "" or String(current_def.get("caliber_id", "")) == caliber_id:
			cfg["type"] = canonical
			return canonical
		cfg["type"] = String(Items.default_ammo_for_caliber(caliber_id))
		return String(cfg.get("type", ""))
	# 空值 / 旧抽象类型 / 未知 id：按口径重新挑一个。
	var mapped: String = _legacy_ammo_id(current, caliber_id)
	if mapped == "":
		mapped = String(Items.default_ammo_for_caliber(caliber_id))
	cfg["type"] = mapped
	return mapped


## 旧抽象弹药类型 → 当前口径里最接近的真实弹种。找不到返回空串。
func _legacy_ammo_id(legacy_type: String, caliber_id: String) -> String:
	if caliber_id == "":
		return ""
	var options: Array[Dictionary] = []
	options.assign(Items.ammo_for_caliber(caliber_id))
	if options.is_empty():
		return ""
	match legacy_type:
		"ap":
			var ap_id: String = ""
			var ap_pen: float = -INF
			for option: Dictionary in options:
				var pen: float = float(option.get("armor_pen", 0.0))
				if pen > ap_pen:
					ap_pen = pen
					ap_id = String(option.get("id", ""))
			return ap_id
		"hp":
			var hp_id: String = ""
			var hp_dmg: float = -INF
			for option: Dictionary in options:
				var dmg: float = float(option.get("damage_mult", 1.0))
				if dmg > hp_dmg:
					hp_dmg = dmg
					hp_id = String(option.get("id", ""))
			return hp_id
		"tracer":
			for option: Dictionary in options:
				if bool(option.get("tracer", false)):
					return String(option.get("id", ""))
			return ""
	return ""


## 真实弹种 id 或旧抽象类型都算"认识的弹药"，供存档/联机状态校验用。
func _is_known_ammo(id: String) -> bool:
	if id == "":
		return false
	if not Items.ammo_def(id).is_empty():
		return true
	return id in LEGACY_AMMO_TYPES


func set_slot_ammo_type(slot_key: String, ammo_id: String) -> void:
	if not _is_known_ammo(ammo_id):
		return
	var cfg := slot_ammo_config(slot_key)
	cfg["type"] = ammo_id


func set_slot_magazines(slot_key: String, count: int) -> void:
	if not (count in Loadout.MAGAZINES):
		return
	var cfg := slot_ammo_config(slot_key)
	cfg["magazines"] = count


## 绕过"必须已购买"的校验，用于部署/测试直接写入配件槽。
## 枪型不兼容时返回 false，调用方据此给玩家反馈。
func force_attachment(weapon_id: String, slot: String, attachment_id: String) -> bool:
	if not Items.SLOTS.has(slot) or not weapon_id in WEAPON_IDS:
		return false
	if attachment_id == "":
		_clear_slot(weapon_id, slot)
		return true
	if not Items.attachment_allowed(attachment_id, weapon_id, slot):
		return false
	_set_slot(weapon_id, slot, attachment_id)
	return true


# ================================================================ 联机预留
# 主机权威模型：所有玩家状态由主机结算后广播。
# 序列化只包含"需要同步的玩家状态"，不含场景/敌人（由主机各自生成）。
#
# 接入点：
#   - 玩家位置/朝向：每 0.05 秒同步一次，客户端插值表现
#   - 射击事件：广播开火请求，命中判定在主机做，客户端只放枪口效果
#   - 敌人状态：由主机生成和结算，客户端只做表现
#   - 掉落物/商店：主机权威，客户端只展示主机下发的列表与结果

## 玩家状态版本号，用于检测不兼容。
const NET_STATE_VERSION := 1


## 导出可同步的玩家状态。联机时由主机收集后广播。
func serialize_player_state() -> Dictionary:
	return {
		"version": NET_STATE_VERSION,
		"credits": credits,
		"armor_level": player_loadout.armor_level,
		"plate_id": player_loadout.plate_id,
		"helmet_level": player_loadout.helmet_level,
		"armor_parts": player_loadout.armor_parts.duplicate(),
		"helmet_parts": player_loadout.helmet_parts.duplicate(),
		# 护甲系统 2.0 字段（旧字段仍一起写，兼容旧客户端）
		"carrier_id": player_loadout.carrier_id,
		"plate_material": player_loadout.plate_material,
		"plate_level": player_loadout.plate_level,
		"plate_parts": player_loadout.plate_parts.duplicate(),
		"plate_durability": player_loadout.plate_durability.duplicate(),
		"helmet_id": player_loadout.helmet_id,
		"mask_id": player_loadout.mask_id,
		"mask_hits": player_loadout.mask_hits,
		"headset_id": player_loadout.headset_id,
		"night_mode": night_mode,
		"time_mode": time_mode,
		"ammo_type": player_loadout.ammo_type,
		"ammo_per_slot": ammo_per_slot.duplicate(true),
		"inventory": inventory.duplicate(true),
		# 损坏档位必须跟着走过网：只传件数的话，客户端眼里全是完好品，
		# 报价、药效与「先消耗残破件」的规则全部对不上。
		"damaged_counts": _damaged_counts.duplicate(true),
		"attachments_by_weapon": attachments_by_weapon.duplicate(true),
		"carried_optics": carried_optics.duplicate(),
		"rig_id": rig_id,
	}


## 应用来自主机的玩家状态。客户端收到后调用。逐个字段容错，坏字段直接跳过。
func apply_player_state(data: Dictionary) -> void:
	if data.is_empty():
		return
	var version := int(data.get("version", NET_STATE_VERSION))
	if version != NET_STATE_VERSION:
		# 版本不同仍然尝试套用已知字段：新增字段会被忽略，缺少字段沿用本地值。
		push_warning("GameState: 玩家状态版本不一致（%d != %d）" % [version, NET_STATE_VERSION])

	if data.has("credits"):
		var credits_value: Variant = data["credits"]
		if typeof(credits_value) == TYPE_INT or typeof(credits_value) == TYPE_FLOAT:
			credits = int(credits_value)

	if data.has("armor_level"):
		var armor_value: Variant = data["armor_level"]
		if typeof(armor_value) == TYPE_INT or typeof(armor_value) == TYPE_FLOAT:
			player_loadout.armor_level = clampi(
				int(armor_value), 0, EQUIP_LABELS.size() - 1)
	if data.has("plate_id") and typeof(data["plate_id"]) == TYPE_STRING:
		var plate_value := String(data["plate_id"])
		if Items.is_plate(plate_value):
			set_plate(plate_value)
	if data.has("helmet_level"):
		var helmet_value: Variant = data["helmet_level"]
		if typeof(helmet_value) == TYPE_INT or typeof(helmet_value) == TYPE_FLOAT:
			player_loadout.helmet_level = clampi(
				int(helmet_value), 0, EQUIP_LABELS.size() - 1)

	if data.has("armor_parts") and typeof(data["armor_parts"]) == TYPE_ARRAY:
		player_loadout.armor_parts = _string_array(data["armor_parts"])
	if data.has("helmet_parts") and typeof(data["helmet_parts"]) == TYPE_ARRAY:
		player_loadout.helmet_parts = _string_array(data["helmet_parts"])

	# 护甲系统 2.0：新字段优先。缺失时保留上面读到的旧字段，由
	# sync_armor_from_legacy() 在后续调用中迁移。
	var has_new_armor := false
	if data.has("carrier_id") and typeof(data["carrier_id"]) == TYPE_STRING:
		var carrier_value := String(data["carrier_id"])
		if Items.is_armor_carrier(carrier_value):
			player_loadout.carrier_id = carrier_value
			has_new_armor = true
	if data.has("plate_material") and typeof(data["plate_material"]) == TYPE_STRING:
		var material_value := String(data["plate_material"])
		if not Items.plate_material(material_value).is_empty():
			player_loadout.plate_material = material_value
			has_new_armor = true
	if data.has("plate_level"):
		var plate_level_value: Variant = data["plate_level"]
		if typeof(plate_level_value) == TYPE_INT or typeof(plate_level_value) == TYPE_FLOAT:
			player_loadout.plate_level = clampi(int(plate_level_value), 1, 4)
			has_new_armor = true
	if data.has("plate_parts") and typeof(data["plate_parts"]) == TYPE_ARRAY:
		player_loadout.plate_parts = _string_array(data["plate_parts"])
		has_new_armor = true
	if data.has("helmet_id") and typeof(data["helmet_id"]) == TYPE_STRING:
		var helmet_id_value := String(data["helmet_id"])
		if Items.is_helmet(helmet_id_value):
			player_loadout.set_helmet(helmet_id_value)
			has_new_armor = true
	if data.has("mask_id") and typeof(data["mask_id"]) == TYPE_STRING:
		player_loadout.set_mask(String(data["mask_id"]))
	if data.has("headset_id") and typeof(data["headset_id"]) == TYPE_STRING:
		player_loadout.set_headset(String(data["headset_id"]))
	if data.has("mask_hits"):
		player_loadout.mask_hits = maxi(0, int(data["mask_hits"]))
	if data.has("plate_durability") and typeof(data["plate_durability"]) == TYPE_DICTIONARY:
		player_loadout.plate_durability = (data["plate_durability"] as Dictionary).duplicate()
		has_new_armor = true
	if data.has("night_mode"):
		night_mode = bool(data["night_mode"])
	if data.has("time_mode") and String(data["time_mode"]) in TIME_MODES:
		time_mode = String(data["time_mode"])
	elif data.has("night_mode"):
		# 旧客户端只发 night_mode：按当时时段还原成两态。
		time_mode = "night" if night_mode else "day"
	if has_new_armor:
		player_loadout.sanitize()
		player_loadout.refresh_legacy_mirrors()

	if data.has("ammo_type") and typeof(data["ammo_type"]) == TYPE_STRING:
		var ammo := String(data["ammo_type"])
		if _is_known_ammo(ammo):
			player_loadout.ammo_type = ammo

	if data.has("ammo_per_slot") and typeof(data["ammo_per_slot"]) == TYPE_DICTIONARY:
		ammo_per_slot = _ammo_slot_map(data["ammo_per_slot"])

	if data.has("inventory") and typeof(data["inventory"]) == TYPE_DICTIONARY:
		inventory = _int_dict(data["inventory"])
		if not data.has("damaged_counts"):
			# 早期版本的对端根本不发档位。整份库存既然被覆盖，档位就按「全是完好品」重算，
			# 不能把本机上上一把留下的残破记录贴到新库存上。
			_damaged_counts.clear()
	if data.has("damaged_counts") and typeof(data["damaged_counts"]) == TYPE_DICTIONARY:
		var raw_tiers: Dictionary = data["damaged_counts"]
		var tiers: Dictionary = {}
		for tier in raw_tiers.keys():
			var bucket: Dictionary = _int_dict(raw_tiers[tier])
			if not bucket.is_empty():
				tiers[String(tier)] = bucket
		_damaged_counts = tiers
	if data.has("attachments_by_weapon") \
			and typeof(data["attachments_by_weapon"]) == TYPE_DICTIONARY:
		attachments_by_weapon = _attachment_map(data["attachments_by_weapon"])

	if data.has("carried_optics") and typeof(data["carried_optics"]) == TYPE_ARRAY:
		carried_optics = _string_array(data["carried_optics"])
		sanitize_carried_optics()

	if data.has("rig_id") and typeof(data["rig_id"]) == TYPE_STRING:
		var new_rig := String(data["rig_id"])
		if new_rig != "":
			rig_id = new_rig


func _string_array(raw: Variant) -> Array[String]:
	var out: Array[String] = []
	if typeof(raw) != TYPE_ARRAY:
		return out
	for item in raw:
		if typeof(item) == TYPE_STRING:
			out.append(String(item))
	return out


func _int_dict(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if typeof(raw) != TYPE_DICTIONARY:
		return out
	var src: Dictionary = raw
	for key in src:
		if typeof(key) != TYPE_STRING:
			continue
		var value: Variant = src[key]
		if typeof(value) == TYPE_INT or typeof(value) == TYPE_FLOAT:
			out[String(key)] = int(value)
	return out


func _attachment_map(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if typeof(raw) != TYPE_DICTIONARY:
		return out
	var src: Dictionary = raw
	for raw_wid in src:
		if typeof(raw_wid) != TYPE_STRING:
			continue
		var slots_value: Variant = src[raw_wid]
		if typeof(slots_value) != TYPE_DICTIONARY:
			continue
		var slots: Dictionary = slots_value
		var clean: Dictionary = {}
		for raw_slot in slots:
			if typeof(raw_slot) != TYPE_STRING:
				continue
			var slot_name := String(raw_slot)
			# 旧存档的独立激光槽已并入 light（配件）槽，加载时迁移而不是丢弃。
			if slot_name == "laser":
				continue
			var aid: Variant = slots[raw_slot]
			if typeof(aid) == TYPE_STRING:
				clean[slot_name] = String(aid)
		if slots.has("laser"):
			var old_laser := String(slots["laser"])
			if old_laser != "" and old_laser != "laser_none":
				if not clean.has("light") or String(clean["light"]) == "light_none":
					clean["light"] = old_laser
		out[String(raw_wid)] = clean
	return out


## 校验并复制从主机/存档收到的按槽位弹药配置。
func _ammo_slot_map(raw: Variant) -> Dictionary:
	var out: Dictionary = {}
	if typeof(raw) != TYPE_DICTIONARY:
		return out
	var src: Dictionary = raw
	for raw_key in src:
		if typeof(raw_key) != TYPE_STRING:
			continue
		var raw_cfg: Variant = src[raw_key]
		if typeof(raw_cfg) != TYPE_DICTIONARY:
			continue
		var cfg: Dictionary = raw_cfg
		var clean: Dictionary = DEFAULT_SLOT_AMMO.duplicate()
		var ammo := String(cfg.get("type", ""))
		# 真实弹种 id 与旧抽象类型都保留，口径换算留给 resolve_slot_ammo()。
		if _is_known_ammo(ammo):
			clean["type"] = ammo
		var magazines := int(cfg.get("magazines", 5))
		if magazines in Loadout.MAGAZINES:
			clean["magazines"] = magazines
		# 散装弹药（额外携带的发数）属于配装的一部分，以前在这里被丢掉了。
		# 上限按部署台的胸挂规则（最多 8 个匣位 × 40 发），真正裁剪交给部署台。
		clean["loose"] = clampi(int(cfg.get("loose", 0)), 0, 320)
		# 旧存档/旧联机包里的 mag_type 直接丢弃：弹匣类型只认配件系统的 mag 槽。
		out[String(raw_key)] = clean
	return out
