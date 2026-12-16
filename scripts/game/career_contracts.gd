class_name CareerContracts
extends RefCounted

## 合同目标在简报里是玩家看得懂的中文，不是导演用的内部 id。
const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")

## 生涯合同：固定的 12 张骨架 + 48 张随机 + 三结局判定。
##
## 设计口径全部来自 TacticalStrike-生涯模式说明.md 第 17 节，本文件只做数据与规则，
## 不碰界面、不碰存档（存档在 GameState.career 里）。几条硬约定：
##   - 一档只有一个种子：`seed` 决定随机那 48 张的模板/地图/时段/天气/敌人构成，
##     重开新档必不同，读档不变（种子写进存档）。
##   - 主线给经验多、美金中等；支线（GIG，见 daily_tasks.gd）给美金多、经验少。
##     这里只算合同给的那一份。
##   - 评级、地图、时段、天气是全表统一口径：同一张合同不论谁生成，字段名都一样。

## 一张合同的位置（1 起的第几张）、幕、是否训练、kinds。
## 固定骨架必须落在这些序号上，随机合同填其余序号。
const TRAINING_COUNT := 4
const CONTRACT_TOTAL := 60
const ACT_BREAKS := [0, 10, 28, 48, 60]      # 每幕结束的序号（幕号 0 起算）
const ACT_NAMES := ["幕一 · 入队", "幕二 · 两份简报", "幕三 · 知道太多", "幕四 · 收网"]
## 兑换率：经验只决定「有没有资格买」，钱才是真正流通的东西。
const CASH_VALUE_BASE := 1200.0
const CASH_VALUE_PER_LEVEL := 180.0

## 合同类型（kind）→ 中文名与目标组合方式。
const KINDS := {
	"training": {"name": "训练", "objectives": ["move", "shoot"]},
	"clear": {"name": "清剿", "objectives": ["clear_area"]},
	"intel": {"name": "情报", "objectives": ["intel"]},
	"assassinate": {"name": "定点清除", "objectives": ["assassinate"]},
	"sabotage": {"name": "破坏设施", "objectives": ["sabotage"]},
	"rescue": {"name": "营救", "objectives": ["rescue"]},
	"recover": {"name": "取回", "objectives": ["recover"]},
	"recon": {"name": "侦察", "objectives": ["recon"]},
	"defend": {"name": "防守", "objectives": ["defend"]},
	"extract": {"name": "撤离", "objectives": ["extract"]},
	"boss": {"name": "斩首", "objectives": ["assassinate"], "boss": true},
}
## 随机池：训练与 boss 不进随机池（boss 只出现在幕三之后，由 FIXED 指定）。
const RANDOM_KINDS := ["clear", "intel", "assassinate", "sabotage", "rescue",
	"recover", "recon", "defend", "extract"]

## 地图 / 时段 / 天气。
const MAPS := ["district_small", "district_medium", "district_large", "factory",
	"town", "night_street"]
const MAP_NAMES := {
	"district_small": "临城街区 · 小",
	"district_medium": "临城街区 · 中",
	"district_large": "临城街区 · 大",
	"factory": "废弃工厂",
	"town": "城镇",
	"night_street": "远郊长街",
	"range": "训练场",
}
## 合同里的地图名 → 建图用的 (map_id, map_size)。合同只关心「街区多大」，
## 场景那边认的是另一套 id，这一层负责对表，别在 UI 里各自硬编码。
const MAP_SCENE := {
	"district_small": {"map_id": "district", "map_size": "small"},
	"district_medium": {"map_id": "district", "map_size": "medium"},
	"district_large": {"map_id": "district", "map_size": "large"},
	"factory": {"map_id": "ind04", "map_size": "medium"},
	"town": {"map_id": "ruined", "map_size": "medium"},
	"night_street": {"map_id": "longstreet", "map_size": "medium"},
	# 训练单不进城区：main.gd 认到 training 合同就直接建靶场，这里的值只作占位。
	"range": {"map_id": "range", "map_size": "medium"},
}

const TIMES := ["day", "night"]
const TIME_NAMES := {"day": "昼", "night": "夜"}
const WEATHERS := ["clear", "fog", "rain"]
const WEATHER_NAMES := {"clear": "晴", "fog": "雾", "rain": "雨"}
const ENEMY_MIXES := ["grunts", "elite", "mixed"]
const ENEMY_MIX_NAMES := {"grunts": "杂兵", "elite": "精锐", "mixed": "混合"}
## 五档难度 D–A，每幕只放该幕允许的档位。
const RATINGS := ["D", "C", "B", "A"]
const RATING_NAMES := {"D": "D 级", "C": "C 级", "B": "B 级", "A": "A 级", "S": "S 级"}
const RATING_MULT := {"D": 1.0, "C": 1.25, "B": 1.55, "A": 1.9, "S": 2.3}
## 幕 → 该幕允许的评级池。
const ACT_RATINGS := [
	["D"], ["D", "C"], ["C", "B"], ["B", "A"],
]
## 幕 → 主线基础经验（× 难度系数后入账）。
const ACT_XP := [4000, 8000, 12000, 16000]

## 随机合同的简报是委托人递过来的一页纸：地点、时机、要办的事，
## 外加一句"听说"来的敌情——没人会把对方编制写在纸上。
const KIND_BRIEF := {
	"clear": "把楼里的人清走。里头多半是替暗影看场子的，别指望他们讲道理。",
	"intel": "档案室里有一份东西，公司要原件，别问上面写了什么，看完也别记。",
	"assassinate": "名单上有个名字，是暗影在这片的说话人，去把它划掉，别留尾巴。",
	"sabotage": "有台设备还在替暗影盯着这片，让它停下来，手法无所谓。",
	"rescue": "有人被暗影扣在那边，带出来，别听他说太多。",
	"recover": "有只箱子从矿上流出来了，拿回来，里面的东西不归发现它的人。",
	"recon": "先摸清那边的情况：暗影的人什么时候换班，回来说清楚。",
	"defend": "占住那个点，等公司的人来接手，撑到他们到。",
	"extract": "进去拿件东西，拿到就走，别贪。",
}
## 敌情只说个大概：杂兵多、有硬手、还是看不透，这三种说法对面都能听懂。
const MIX_HINT := {
	"grunts": "听说那边人多半是本地雇的，拿钱办事，枪法一般。",
	"elite": "听说里头有几个暗影的正式队员，装备比我们好，别正面硬顶。",
	"mixed": "听说暗影的人和本地雇的混在一起，别按一种打法准备。",
}
const TIME_LINE := {
	"day": "白天动手，街上人多眼杂，动作要快。",
	"night": "天黑之后进去，灯照不到的地方最稳妥。",
}
const WEATHER_LINE := {
	"clear": "",
	"fog": "那天有雾，远近都看不真切。",
	"rain": "那天有雨，天色压得很低。",
}
## 收尾一句按序号轮换，48 张不至于读起来像同一份模板。
const BRIEF_CLOSERS := [
	"公司只给了这一页纸，剩下的自己判断。",
	"联系不上就自己撤，别在原地等命令。",
	"钱在撤离之后才结，半路上别停。",
	"出了事别找公司，公司不认识你。",
	"这一单做干净，下一单才轮得到你。",
]
## 目标类型里没有对应条目的，补一句玩家能读懂的说法。
const OBJECTIVE_EXTRA := {"extract": "撤离"}

## 12 张固定骨架：位置固定、内容固定，保证剧情、教学、解锁节点都能推进。
## pay 与 xp 是「基础值」，实际结算乘评级系数（见 settle_pay / settle_xp）。
const FIXED := [
	{"slot": 1, "act": 0, "kind": "training", "rating": "D", "map": "range",
		"title": "入职 · 移动与射击",
		"briefing": "靶场在旧矿区边上，灰隼的人入队都先在这儿练一遍。\n走到射击线，把 25 米和 50 米的靶都放倒。场上没人，打坏了不用赔。",
		"objectives": ["走到射击线", "击倒全部训练靶"],
		"training": ["move", "shoot"], "pay": 0, "xp": 4000, "intel": false},
	{"slot": 2, "act": 0, "kind": "training", "rating": "D", "map": "range",
		"title": "入职 · 拾取与撤离",
		"briefing": "射击线两侧各有一组物资，拣上，然后往靶场尽头走。\n接应点会亮灯，站进去等。东西带回去要过秤，少一件自己补。",
		"objectives": ["拾取物资", "从撤离点离场"],
		"training": ["loot", "extract"], "pay": 0, "xp": 4000, "intel": false},
	{"slot": 3, "act": 0, "kind": "training", "rating": "D", "map": "range",
		"title": "入职 · 部署物与防守",
		"briefing": "在射击线附近布三件部署物，把 25 米和 75 米的靶清掉，再从靶场尽头撤离。\n守点的活以后常有，先在这儿把位置站熟。",
		"objectives": ["布置三件部署物", "从撤离点离场"],
		"training": ["deploy", "defend"], "pay": 0, "xp": 4000, "intel": false},
	{"slot": 4, "act": 0, "kind": "training", "rating": "D", "map": "range",
		"title": "入职 · 综合演练",
		"briefing": "把靶场里所有靶清一遍：远处固定靶、两排移动靶，还有三块会弹起来的靶。\n清完往靶场尽头走，从撤离点离场。",
		"objectives": ["击倒全部训练靶", "从撤离点离场"],
		"training": ["multi", "targets", "extract"], "pay": 0, "xp": 4000, "intel": false},
	{"slot": 10, "act": 0, "kind": "boss", "rating": "C", "map": "district_medium",
		"title": "幕一收尾 · 第一次见面",
		"briefing": "公司要一个人：暗影的「技术顾问」，常在街区深处活动，身边总跟着人。\n他身上可能带着三号井的记录——看到就带走，别拍照。",
		"objectives": ["击毙目标", "取走情报"], "pay": 1500, "xp": 4400, "intel": true},
	{"slot": 11, "act": 1, "kind": "clear", "rating": "C", "map": "town",
		"title": "幕二 · 清理一栋楼",
		"briefing": "那栋楼里住着替暗影收账的人，公司要他们今晚之前搬走。\n搬不动的部分，你负责搬。",
		"objectives": ["清空建筑", "不留活口"], "pay": 1700, "xp": 8400, "intel": false},
	{"slot": 28, "act": 1, "kind": "intel", "rating": "C", "map": "district_large",
		"title": "幕二收尾 · 被抹掉的那一页",
		"briefing": "两份简报说的是同一件事，三号井那晚的时间却对不上——一份是曜石给的，一份是从暗影手上拿的。\n档案室最近被人打扫过，还能剩下什么，靠自己翻。",
		"objectives": ["进入档案室", "取走夹层里的文件"], "pay": 1900, "xp": 8800, "intel": true},
	{"slot": 29, "act": 2, "kind": "assassinate", "rating": "B", "map": "factory",
		"title": "幕三 · 评级上调",
		"briefing": "从这一单起，公司给你换更好的货，也派更难的活。\n目标管着暗影在厂区的现场，护卫不少，而且很警觉。",
		"objectives": ["击毙目标", "脱离交战区"], "pay": 2600, "xp": 13000, "intel": false},
	{"slot": 48, "act": 2, "kind": "sabotage", "rating": "B", "map": "night_street", "time": "night",
		"title": "幕三收尾 · 第四份文件",
		"briefing": "长街尽头有台中继设备，暗影靠它盯着井区的封控，炸掉它。\n设备旁边的档案袋一起带走，别让第二个人看到里面的东西。",
		"objectives": ["摧毁设施", "取走档案袋"], "pay": 3000, "xp": 13600, "intel": true},
	{"slot": 49, "act": 3, "kind": "rescue", "rating": "A", "map": "town",
		"title": "幕四 · 捞一个人出来",
		"briefing": "老周的人被扣在城东，他知道三号井那晚是谁下的令。\n公司嘴上说救，派来的支援却一直慢半拍——你得自己判断该信谁。",
		"objectives": ["找到目标", "护送目标撤离"], "pay": 3600, "xp": 17000, "intel": false},
	{"slot": 59, "act": 3, "kind": "recover", "rating": "A", "map": "district_large",
		"title": "幕四 · 最后一份常规活",
		"briefing": "取回一只从矿上流出来的箱子，别开它。\n这是最后一张按规矩出的活，之后就没有下一张了。",
		"objectives": ["取回箱子", "撤离"], "pay": 3800, "xp": 17600, "intel": true},
	{"slot": 60, "act": 3, "kind": "boss", "rating": "A", "map": "district_large", "time": "night",
		"title": "幕四 · 结清（终局）",
		"briefing": "灰隼在城里的最后一个据点被围了，带队的不是普通指挥官，是暗影自己的头。\n守住据点三分钟，接应的船才靠得上岸；想走、想留、想把人交出去，都在这三分钟之后。",
		"objectives": ["坚守据点 3 分钟", "击毙暗影指挥官"], "pay": 9000, "xp": 30000, "intel": false},
]
## Boss 遭遇节奏（可配置）：数组每一项是一幕（0 起算），该幕末尾的随机位会改成额外 Boss 战。
## 默认幕二（#27）与幕三（#47）各加一场，加上固定 #10 与终局 #60 共四场，间隔 1~3 幕。
## 想改成「每三幕一场」就删掉 1（只留 [2]）；想更密就加 0/3；终局 #60 永远保留。
const BOSS_CADENCE_ACTS := [1, 2]
## 结局 A 的资金阈值：幕四最后三张内钱到线就能走（见 doc 17.6）。
## 三个结局的显示名与一句话说明。ending_for 只回 "A"/"B"/"C"，文案在这里。
const ENDING_NAMES := {"A": "收网", "B": "留在里面", "C": "知道太多"}
const ENDING_DESC := {
	"A": "钱够了。你把整条线连同三号井的记录一起交出去，换一张干净的身份，从此没人再派活给你。",
	"B": "你没走。暗影撤完，码头空出来，活还在——只是你开始替自己留后手。",
	"C": "你查到了不该查的名字，名单上有暗影，也有灰隼。下一张合同写着的是你自己的地址。",
}
## 结局正文：结算面板与大厅的结局页逐段显示。ENDING_DESC 保留成一句话给窄行用。
const ENDING_EPILOGUE := {
	"A": [
		"钱够了。第 60 单结清那天，你把三号井的记录、清剿令和撤军名单一起交出去，换一张新身份。",
		"收网是双向的：船位上有你的名字，也有灰隼的名字。你走之后，灰隼在城里的据点和暗影的封控点在同一个夜里被清掉，对外只说矿区治安事件，没有俘虏。",
		"你最后一次回头，看见有人把灰隼的旗子从墙上撕下来。没有人拦你，也没有人送你。",
	],
	"B": [
		"第 60 单结清，本票进了账，船位只留到天亮。你没上船。",
		"暗影撤完，码头空出来，灰隼的人走得比暗影还干净。城里的活还在，合同照样往板上贴，只是委托方换了名字。",
		"你把三号井的东西留在身上，没交给任何人。从这一单起，你开始替自己留后手。",
	],
	"C": [
		"十五份情报、十件档案，拼出完整的一晚：谁下的令，谁开的枪，谁在名单上签了字。名单上有暗影，也有灰隼。",
		"第 60 单结算后，你的合同被作废。不是阵亡，是「查无此人」——编号注销，档案封存，连佣金都无人来领。",
		"那天夜里，有人在你门口放了一份新调令：名字被划掉，下面写着下一个人的。调令背面盖着灰隼的章。",
	],
}

const ENDING_A_CASH := 95000
const ENDING_A_WINDOW := 3
## 结局 C（知道太多）的门槛：情报要几乎一张不漏，剧情档案也要自己翻出来。
## 情报保底每幕 4 张（共 16 张），要求 15 份 = 只允许漏 1 张；档案 15 件要求 10 件。
const INTEL_TOTAL := 15
const INTEL_PER_ACT := 4
const STORY_REQUIRED := 10

## 终局：坚守时长（秒）。倒计时走完才开放三条收场路线。
const HOLD_OUT_SECONDS := 180
## 终局撤离协调费：三分钟后掏得出这笔钱，就能让船靠岸走人；掏不出只能继续打。
const ESCAPE_COST := 25000
## 收场方式 → 结局。escape = 付钱离场（A 收网），intel = 亮情报逼退（C 知道太多），
## kill = 斩首收场（B 留在里面）。三条路都只在第 60 张结算时生效。
const RESOLUTION_ENDINGS := {"escape": "A", "intel": "C", "kill": "B"}

## 二周目开场白：结局之后为什么还能接着干。与 ENDING_EPILOGUE 分开写，
## 结局讲这一单怎么收场，这里讲公司为什么还在、下一轮从哪儿开始。
const NG_EPILOGUE := [
	"公司没有倒。这一单的账结清之后，灰隼的牌子还在墙上，只是换了个接头人。",
	"三天后，终端又亮了：同一套编号，同一批活，种子换了一组。合同板从第 5 张起——训练那四张，他们替你签了。",
	"枪还挂在军械库里，档案还锁在终端上，战绩没人抹掉。别的都没带过来：钱、证、关系，一样不剩。",
]


## 第 slot 张（1 起）是第几幕（0 起）。
static func act_of(slot: int) -> int:
	for i in range(ACT_BREAKS.size() - 1):
		if slot > ACT_BREAKS[i] and slot <= ACT_BREAKS[i + 1]:
			return i
	return 3


## 前期压制：从 0.55 线性升到 1.0，逐张合同微调，不按幕跳档。
## 只作用在生涯局：开局人数、增援额度、敌人反应与散布都按它缩放，
## 新档第一张真单子不会被十几个满编敌人围殴。
const THREAT_START := 0.55
const THREAT_END := 1.0
const THREAT_SPAN := 59.0


## 这一张合同的敌人强度系数：第 1 张 0.55，第 60 张 1.0，中间线性。
## 非生涯/取不到序号时按 1.0。
static func threat_for(slot: int) -> float:
	if slot <= 0:
		return 1.0
	var t := clampf(float(slot - 1) / THREAT_SPAN, 0.0, 1.0)
	return lerpf(THREAT_START, THREAT_END, t)


static func act_name(act: int) -> String:
	if act < 0 or act >= ACT_NAMES.size():
		return "—"
	return ACT_NAMES[act]


static func rating_name(id: String) -> String:
	return String(RATING_NAMES.get(id, id))


## 合同 → 本局的建图参数。合同里写了什么就用什么，缺字段回落到废墟街区。
static func scene_of(contract: Dictionary) -> Dictionary:
	var row: Dictionary = MAP_SCENE.get(String(contract.get("map", "")), {})
	return {
		"map_id": String(row.get("map_id", "ruined")),
		"map_size": String(row.get("map_size", "medium")),
		"night": String(contract.get("time", "day")) == "night",
	}


static func map_name(id: String) -> String:
	return String(MAP_NAMES.get(id, id))


static func kind_name(id: String) -> String:
	var def: Dictionary = KINDS.get(id, {})
	return String(def.get("name", id))


static func weather_name(id: String) -> String:
	return String(WEATHER_NAMES.get(id, id))


static func time_name(id: String) -> String:
	return String(TIME_NAMES.get(id, id))


## 目标类型 id → 玩家能读懂的中文。导演表里有就用它的 label，没有就补一句。
static func objective_text(id: String) -> String:
	var def: Dictionary = MissionDefsScript.OBJECTIVE_TYPES.get(id, {})
	if not def.is_empty():
		return String(def.get("label", id))
	return String(OBJECTIVE_EXTRA.get(id, id))


## 固定骨架的 slot → 定义。找不到返回空字典。
static func fixed_def(slot: int) -> Dictionary:
	for row in FIXED:
		if int(row["slot"]) == slot:
			return row
	return {}


## 本幕的额外 Boss 位：取该幕末尾最后一个非固定位。默认幕二 #27、幕三 #47；终局 #60 另有固定项。
static func extra_boss_slot(act: int) -> int:
	if act < 0 or act >= ACT_BREAKS.size() - 1:
		return 0
	var slot: int = ACT_BREAKS[act + 1] - 1
	while slot > ACT_BREAKS[act]:
		if fixed_def(slot).is_empty():
			return slot
		slot -= 1
	return 0


## 全生涯所有 Boss 槽（升序）：固定 Boss（#10、终局 #60）+ BOSS_CADENCE_ACTS 配置的额外遭遇。
static func boss_slots() -> Array:
	var slots: Array = []
	for row in FIXED:
		if String(row.get("kind", "")) == "boss":
			slots.append(int(row["slot"]))
	for raw_act in BOSS_CADENCE_ACTS:
		var slot: int = extra_boss_slot(int(raw_act))
		if slot > 0 and not slots.has(slot):
			slots.append(slot)
	slots.sort()
	return slots


## 额外插入（非 FIXED 骨架）的 Boss 位。
static func is_extra_boss_slot(slot: int) -> bool:
	if not fixed_def(slot).is_empty():
		return false
	for raw_act in BOSS_CADENCE_ACTS:
		if extra_boss_slot(int(raw_act)) == slot:
			return true
	return false


static func is_boss_slot(slot: int) -> bool:
	var fixed := fixed_def(slot)
	if not fixed.is_empty():
		return String(fixed.get("kind", "")) == "boss"
	return is_extra_boss_slot(slot)


## 额外 Boss 合同：类型固定为 boss（复用现有斩首关与 Boss 实体生成路径），
## 评级 / 地图 / 天气 / 敌情仍由该槽原有的 (seed, slot) 随机源决定；
## 佣金与经验沿用随机合同公式（pay=0 → settle_pay），不破坏 60 张合同的经济与结局阈值。
static func _extra_boss_contract(seed: int, slot: int, act: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = _slot_seed(seed, slot)
	var rating_pool: Array = ACT_RATINGS[act]
	var rating := String(rating_pool[rng.randi_range(0, rating_pool.size() - 1)])
	var map_id := String(MAPS[rng.randi_range(0, MAPS.size() - 1)])
	var time_id := "night" if map_id == "night_street" else String(TIMES[rng.randi_range(0, TIMES.size() - 1)])
	var weather := String(WEATHERS[rng.randi_range(0, WEATHERS.size() - 1)])
	var mix := String(ENEMY_MIXES[rng.randi_range(0, ENEMY_MIXES.size() - 1)])
	var intel := _intel_slot(act, slot)
	var words: Array = [
		"地点：%s。%s%s" % [map_name(map_id), String(TIME_LINE.get(time_id, "")), String(WEATHER_LINE.get(weather, ""))],
		"暗影不再只派本地雇的人了：一名「暗影处决者」带着亲卫守在这片。",
		"击毙他，剩下的护卫就失去指挥。别指望他会一个人来。",
	]
	if intel:
		words.append("他身上还带着三号井的一页记录，击毙后把情报取走。")
	words.append(String(BRIEF_CLOSERS[_slot_seed(seed, slot) % BRIEF_CLOSERS.size()]))
	var objectives: Array = []
	for obj_id in KINDS["boss"].get("objectives", []):
		objectives.append(String(obj_id))
	var short_act := String(ACT_NAMES[act]).split(" · ")[0]
	return _decorate({
		"slot": slot, "act": act, "kind": "boss", "rating": rating,
		"map": map_id, "time": time_id, "weather": weather, "enemy_mix": mix,
		"title": "%s · 斩首 · 暗影处决者" % short_act,
		"briefing": "\n".join(words), "objectives": objectives,
		"pay": 0, "xp": 0, "intel": intel, "random": true, "boss_cadence": true,
	}, slot)


## 合同序列完全由种子与序号决定：`hash(seed, slot)` 唯一的随机源。
## 同一份存档读多少次都是同一张合同；换种子就是另一整套 48 张。
static func contract_at(seed: int, slot: int) -> Dictionary:
	var fixed := fixed_def(slot)
	if not fixed.is_empty():
		return _decorate(fixed.duplicate(true), slot)
	var act := act_of(slot)
	if is_extra_boss_slot(slot):
		return _extra_boss_contract(seed, slot, act)
	var prev: Dictionary = {} if slot <= 1 else contract_at(seed, slot - 1)
	var kind := ""
	var rating := ""
	var map_id := ""
	var time_id := ""
	var weather := ""
	var mix := ""
	var intel := false
	# 相邻两张不派同一类型、同一张地图：尝试几个不同的种子，撞满了就用最后一个。
	for attempt in 8:
		var rng := RandomNumberGenerator.new()
		rng.seed = _slot_seed(seed, slot) + attempt * 7919
		var kinds := RANDOM_KINDS.duplicate()
		# 幕一不派斩首与防守：这是训练期，公司还不会把守点的活交给新人。
		if act == 0:
			kinds.erase("defend")
		kind = kinds[rng.randi_range(0, kinds.size() - 1)]
		var rating_pool: Array = ACT_RATINGS[act]
		rating = rating_pool[rng.randi_range(0, rating_pool.size() - 1)]
		map_id = MAPS[rng.randi_range(0, MAPS.size() - 1)]
		time_id = "night" if map_id == "night_street" else TIMES[rng.randi_range(0, 1)]
		weather = WEATHERS[rng.randi_range(0, WEATHERS.size() - 1)]
		mix = ENEMY_MIXES[rng.randi_range(0, ENEMY_MIXES.size() - 1)]
		# 情报保底：每幕 4 张带情报（共 16 张），用序号模数挑，不写死位置。
		intel = _intel_slot(act, slot) or (kind == "intel" and int(rng.randf() * 100.0) < 55)
		if prev.is_empty():
			break
		if kind != String(prev.get("kind", "")) and map_id != String(prev.get("map", "")):
			break
	var kdef: Dictionary = KINDS[kind]
	var objectives: Array = []
	for obj_id in kdef.get("objectives", []):
		objectives.append(String(obj_id))
	var xp_base := int(ACT_XP[act])
	# 简报是委托人写的一页纸：地点 + 时机 + 要办的事 + 听来的敌情，
	# 不报对方编制、不剧透流程，也不写"判定顺序"这类只有设计者知道的东西。
	var words: Array = [
		"地点：%s。%s%s" % [map_name(map_id), String(TIME_LINE.get(time_id, "")),
			String(WEATHER_LINE.get(weather, ""))],
		String(KIND_BRIEF.get(kind, "公司给的活。")),
		String(MIX_HINT.get(mix, "")),
	]
	if intel:
		words.append("那边可能还留着三号井的记录，看到就带回来。")
	words.append(String(BRIEF_CLOSERS[_slot_seed(seed, slot) % BRIEF_CLOSERS.size()]))
	return _decorate({
		"slot": slot, "act": act, "kind": kind, "rating": rating,
		"map": map_id, "time": time_id, "weather": weather, "enemy_mix": mix,
		"title": "%s · %s" % [kind_name(kind), map_name(map_id)],
		"briefing": "\n".join(words),
		"objectives": objectives, "pay": 0, "xp": int(round(xp_base * RATING_MULT[rating])),
		"intel": intel, "random": true,
	}, slot)

## 编号 → 唯一的随机种子：同一 seed 同一个 slot 永远同一张牌。
static func _slot_seed(seed: int, slot: int) -> int:
	return absi(hash("%d:%d" % [seed, slot]))


## 每幕的 4 个情报保底位：把这一幕等分成四段，各取一个随机位。
## 落在固定合同上就往后挪；挪出来的位置也不能撞前面已经定下的，否则一幕会少一个保底。
static func _intel_slot(act: int, slot: int) -> bool:
	var start: int = ACT_BREAKS[act] + 1
	var end: int = ACT_BREAKS[act + 1]
	var taken := {}
	for i in INTEL_PER_ACT:
		var target: int = start + int(round(float(end - start) * float(i) / float(INTEL_PER_ACT)))
		while target < end and (not fixed_def(target).is_empty() or taken.has(target)):
			target += 1
		if target >= end:
			continue
		taken[target] = true
		if slot == target:
			return true
	return false


## 补齐派生字段：佣金（固定骨架自带 pay）、经验、总览文字。
static func _decorate(row: Dictionary, slot: int) -> Dictionary:
	row["slot"] = slot
	row["act"] = int(row.get("act", act_of(slot)))
	var rating := String(row.get("rating", "D"))
	row["rating"] = rating
	row["rating_name"] = rating_name(rating)
	row["act_name"] = act_name(int(row["act"]))
	row["kind_name"] = kind_name(String(row.get("kind", "clear")))
	row["map"] = String(row.get("map", "district_medium"))
	row["map_name"] = map_name(String(row["map"]))
	row["time"] = String(row.get("time", "day"))
	row["weather"] = String(row.get("weather", "clear"))
	row["enemy_mix"] = String(row.get("enemy_mix", "grunts"))
	var is_fixed := not fixed_def(slot).is_empty()
	if is_fixed:
		row["pay"] = int(row.get("pay", 0))
		row["xp"] = int(row.get("xp", 0))
		row["random"] = false
	else:
		if int(row.get("pay", 0)) <= 0:
			row["pay"] = settle_pay(0, rating)
		row["xp"] = int(round(float(ACT_XP[int(row["act"])]) * float(RATING_MULT.get(rating, 1.0))))
		row["random"] = true
	row["intel"] = bool(row.get("intel", false))
	# 目标只给玩家看的说法：内部 id（clear_area 之类）不出合同。
	var labels: Array = []
	for obj_id in row.get("objectives", []):
		labels.append(objective_text(String(obj_id)))
	row["objectives"] = labels
	row["label"] = "#%02d %s" % [slot, String(row.get("title", ""))]
	# 敌情不进表头：编制是导演才知道的东西，简报里只说"听说"。
	row["meta"] = "%s ｜ %s ｜ %s ｜ %s" % [
		String(row["act_name"]), rating_name(rating), map_name(String(row["map"])),
		"%s / %s" % [time_name(String(row["time"])), weather_name(String(row["weather"]))]]
	return row


## 佣金口径：整备费 × 0.9 + 500 × 难度系数；不传整备费时按 1000 估一个中位，
## 真正结算时用这一局的实际整备费（GameState.career_settle）。
static func settle_pay(setup_fee: int, rating: String) -> int:
	var fee := float(setup_fee) if setup_fee > 0 else 1000.0
	return int(round((fee * 0.9 + 500.0) * rating_mult(rating)))


## 难度系数单独暴露：结算面板要显示「佣金 × 1.55（B）」这种拆解。
static func rating_mult(rating: String) -> float:
	return float(RATING_MULT.get(rating, 1.0))


## 三结局判定，唯一入口：C > A > B。状态全部来自 GameState.career。
## C 的门槛是双重的：情报几乎不漏（15/16 张）+ 剧情档案自己翻出 10 件。
## 只看情报的话，把每张标了情报的合同打完就够了，谁都能拿，结局就不算结局。
## resolution 非空时直接按终局收场方式定结局（见 RESOLUTION_ENDINGS）；
## 空串时退回旧算法，保证老存档与自检脚本不用改。
static func ending_for(state: Dictionary, slot: int, resolution := "") -> String:
	if slot < CONTRACT_TOTAL:
		return ""
	var fixed := String(RESOLUTION_ENDINGS.get(resolution, ""))
	if fixed != "":
		return fixed
	# 三个结局都只在第 60 张结算时判：C 的中途提前触发会把生涯腰斩，
	# 让想走 A 线的玩家因为顺手捡了情报而被判结局。
	if int(state.get("intel_found", 0)) >= INTEL_TOTAL 			and int(state.get("story_found", 0)) >= STORY_REQUIRED:
		return "C"
	# A 线看「末三张里有没有摸到过 9.5 万（ENDING_A_CASH = 95000）」，由 GameState.career_settle 记进 a_window_met；
	# 不在窗口内直接判，否则第 58 张就出结局，最后两张（含第 60 张结清局）会被吞掉。
	if int(state.get("a_window_met", 0)) == 1 \
			or int(state.get("cash", 0)) >= ENDING_A_CASH:
		return "A"
	return "B"
	return ""


## 结局正文段落；未知 id 回空数组，UI 用 ENDING_DESC 兜底。
static func epilogue_of(eid: String) -> Array:
	return ENDING_EPILOGUE.get(eid, [])


## 二周目开场白；结局页把它接在 ENDING_EPILOGUE 后面。
static func ng_epilogue() -> Array:
	return NG_EPILOGUE
