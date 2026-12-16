class_name DailyTasks
extends RefCounted

## 每日任务。用系统日期做种子，每天 0 点自动换一批，不需要服务器。
##
## 设计稿：TacticalStrike_单人每日任务总表.docx（2026-11-27，36 模板 × 4 档名 = 144 标题 · 14 词条前缀）。
## 一条任务 = 模板 × 档位（小/中/大/极限）× 0–2 个词条。
## 标题 = 环境词条前缀 + 做法词条前缀 + 档名，例如「残血 · 夜枭 · 碎颅」。
## 奖励 = 目标数 × 单价 × 所有词条倍率连乘；数值档只改目标数，不再额外乘倍率。
## 存档只存 模板/档位/词条，名字和奖励每次现算，所以改价不会钉死旧存档。
##
## ready=false 的模板还没有 report() 事件源，当天不进池——玩家永远做不完的任务比没有更糟。
## 词条倍率文档只给了夜间 1.5 / 半血 1.6，其余 12 条未定，同样不进池，等设计给数。

const ProgressStoreScript := preload("res://scripts/game/progress_store.gd")

## 按存档槽分开存：换槽就是另一套进度。
func _path() -> String:
	return ProgressStoreScript.path_for("daily")

const SLOT_COUNT := 4
const TIER_NAMES := ["小", "中", "大", "极限"]

## 每条模板：id / 干啥 / 四档名 / 单位 / 四档目标 / 每单位奖励 / 模式 / 是否已接事件源 / 咋干 / 前置。
## 单价：老类型沿用 daily_tasks.gd 既有数值（设计稿明示「落地以 daily_tasks.gd 为准」），
## 新类型取设计稿第五节的类别单价；设计稿没列类别的（抢空投 / 侦察 / 防守阵地）按目标类 60/30，已在行内注明。
const KINDS := [
	# —— 单机清剿 9 项（事件源已接，可进池）——
	{"id": "kills", "name": "击杀敌人", "titles": ["点名", "清场", "收割", "无人区"], "unit": "人",
		"steps": [8, 15, 25, 40], "credits": 40, "xp": 30, "mode": "清剿", "ready": true, "shot_ctx": true,
		"tip": "任意武器击杀，倒地补枪算 1 个", "fail": "", "requires": {}},
	{"id": "headshots", "name": "爆头", "titles": ["抬头", "开瓢", "碎颅", "颅骨档案"], "unit": "次",
		"steps": [4, 8, 14, 22], "credits": 90, "xp": 60, "mode": "清剿", "ready": true, "shot_ctx": true,
		"tip": "子弹命中头部致死，爆头伤害 2.5 倍", "fail": "打身体、打中头但没死都不算", "requires": {}},
	{"id": "crouch_kills", "name": "蹲姿击杀", "titles": ["矮身", "蹲守", "地面清扫", "匍匐收割"], "unit": "人",
		"steps": [4, 8, 14, 22], "credits": 70, "xp": 50, "mode": "清剿", "ready": true, "shot_ctx": true,
		"tip": "开枪瞬间处于蹲下状态", "fail": "站着开的枪不计数", "requires": {}},
	{"id": "reloads", "name": "换弹", "titles": ["补弹", "轮转", "弹链不熄", "无限续火"], "unit": "次",
		"steps": [15, 30, 50, 80], "credits": 12, "xp": 10, "mode": "清剿", "ready": true,
		"tip": "打空弹夹后换弹，切枪不算", "fail": "切枪换弹夹不计数", "requires": {}},
	{"id": "heals", "name": "使用医疗品", "titles": ["止血", "缝合", "血包亏空", "不死处方"], "unit": "次",
		"steps": [5, 10, 18, 28], "credits": 45, "xp": 35, "mode": "清剿", "ready": true,
		"tip": "止血、固定、止痛或输血读完条各算 1 次", "fail": "读条被打断不计数", "requires": {}},
	{"id": "distance", "name": "行进距离", "titles": ["脚踏实地", "长线穿插", "铁脚板", "百里奔袭"], "unit": "米",
		"steps": [800, 1500, 2500, 4000], "credits": 0.25, "xp": 0.2, "mode": "清剿", "ready": true,
		"tip": "走路 + 冲刺累计，载具不计", "fail": "载具上移动的距离不算", "requires": {}},
	{"id": "downs_survived", "name": "从倒地中恢复", "titles": ["二次呼吸", "电击回魂", "心跳重启", "死囚越狱"], "unit": "次",
		"steps": [1, 2, 3, 5], "credits": 130, "xp": 90, "mode": "清剿", "ready": true,
		"tip": "心脏起搏器读条完成", "fail": "被队友拉起来不算", "requires": {"note": "带起搏器"}},
	{"id": "no_damage_kills", "name": "未受伤期间击杀", "titles": ["一尘不染", "零失误", "铁壁猎手", "完美通关"], "unit": "人",
		"steps": [5, 10, 16, 25], "credits": 110, "xp": 80, "mode": "清剿", "ready": true, "shot_ctx": true,
		"tip": "自上次受伤起连续击杀，中间不挨枪", "fail": "中弹一次即清零重算", "requires": {"min_level": 3}},
	{"id": "long_range_kills", "name": "远距离击杀", "titles": ["望远镜", "冷枪", "八百米外", "一枪一命"], "unit": "人",
		"steps": [3, 6, 10, 16], "credits": 130, "xp": 95, "mode": "清剿", "ready": true, "shot_ctx": true,
		"tip": "射击距离 ≥ 55 米且命中致死", "fail": "55 米内的击杀不计数", "requires": {"min_level": 5}},

	# —— 任务行动 11 项（等 mission 系统补 report()，先只建档）——
	{"id": "clear_area", "name": "清剿区域", "titles": ["收网", "区域清零", "逐屋清扫", "无人区划定"], "unit": "处",
		"steps": [1, 2, 3, 5], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "进入标记区域清空敌人后离开", "fail": "", "requires": {"objective": "clear_area"}},
	{"id": "intel", "name": "搜集情报", "titles": ["听说", "情报网", "纸面证据", "黑匣子"], "unit": "处",
		"steps": [2, 3, 5, 8], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "在标记点长按交互读完进度条", "fail": "交互中断要重读", "requires": {"objective": "intel"}},
	{"id": "destroy", "name": "摧毁目标", "titles": ["破拆", "定向爆破", "拆迁许可", "焦土"], "unit": "处",
		"steps": [1, 2, 4, 6], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "用炸药或重火力击毁标记物", "fail": "", "requires": {"objective": "destroy"}},
	{"id": "assassinate", "name": "定点清除", "titles": ["名单", "一颗子弹", "点名处决", "判决书"], "unit": "人",
		"steps": [1, 1, 2, 3], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "击杀带名条的敌方军官", "fail": "普通兵不算", "requires": {"objective": "assassinate"}},
	{"id": "sabotage", "name": "破坏设施", "titles": ["断路", "停电时刻", "基建回退", "瘫痪"], "unit": "处",
		"steps": [1, 2, 3, 5], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "击毁发电机 / 通信塔等设施", "fail": "", "requires": {"objective": "sabotage"}},
	{"id": "escort", "name": "营救", "titles": ["带他回家", "护送", "人质交接", "零伤亡"], "unit": "次",
		"steps": [1, 1, 2, 3], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "找到人质并护送到撤离点", "fail": "人质死亡则失败", "requires": {"min_level": 5}},
	{"id": "retrieve", "name": "取回", "titles": ["取件", "抢件", "战利品", "完整回收"], "unit": "件",
		"steps": [1, 2, 3, 4], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "拾取目标箱并带到撤离点", "fail": "箱子丢在半路不算", "requires": {"min_level": 5}},
	{"id": "recon", "name": "侦察", "titles": ["鹰眼", "高空测绘", "全图点亮", "单向透明"], "unit": "处",
		"steps": [1, 2, 3, 5], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "固定翼无人机或望远镜扫描标记点", "fail": "", "requires": {"min_level": 6}},
	{"id": "defuse", "name": "拆弹", "titles": ["剪红线", "倒计时", "静默拆除", "零秒"], "unit": "处",
		"steps": [1, 1, 2, 3], "credits": 3, "xp": 1.5, "mode": "任务行动", "ready": true,
		"tip": "在弹点完成拆弹读条", "fail": "读条被打断要重来", "requires": {"min_level": 7}},
	{"id": "hold", "name": "防守阵地", "titles": ["钉住", "寸土必争", "铁桶阵", "不动如山"], "unit": "次",
		"steps": [1, 2, 3, 4], "credits": 60, "xp": 30, "mode": "任务行动", "ready": true,
		"tip": "在防守点撑过 60–90 秒且点数不掉", "fail": "点数被夺走则失败", "requires": {"min_level": 4}},
	{"id": "extraction", "name": "成功撤离", "titles": ["回头路", "撤收", "安全带", "全身而退"], "unit": "次",
		"steps": [1, 2, 3, 4], "credits": 3, "xp": 1.5, "mode": "任务行动", "ready": true,
		"tip": "目标完成后从撤离点离开", "fail": "中途阵亡不算", "requires": {}},

	# —— Boss 战 5 项（单机专属，按血量阈值分三阶段，不写存档）——
	{"id": "boss_kill", "name": "击杀精英指挥官", "titles": ["斩首", "点杀", "枭首", "王座推翻"], "unit": "次",
		"steps": [1, 1, 2, 3], "credits": 120, "xp": 60, "mode": "Boss 战", "ready": true,
		"tip": "打空 Boss 血条，最后一击计入你", "fail": "", "requires": {"min_level": 5}},
	{"id": "boss_interrupt", "name": "打断二阶段召唤", "titles": ["掐断", "掐喉", "信号干扰", "闭嘴"], "unit": "次",
		"steps": [1, 2, 3, 5], "credits": 120, "xp": 60, "mode": "Boss 战", "ready": true,
		"tip": "Boss 抬手召唤时打够伤害打断读条", "fail": "读条读完了不算", "requires": {"boss_phase": 2}},
	{"id": "boss_adds", "name": "清空召唤支援", "titles": ["清扫后援", "援军坟场", "人海收割", "增援清零"], "unit": "人",
		"steps": [4, 8, 12, 20], "credits": 120, "xp": 60, "mode": "Boss 战", "ready": true,
		"tip": "击杀二阶段召来的 rusher / grenadier", "fail": "", "requires": {"boss_phase": 2}},
	{"id": "boss_survive", "name": "狂暴下存活", "titles": ["硬扛", "撑住", "狂暴一分钟", "与死亡共舞"], "unit": "秒",
		"steps": [30, 60, 90, 120], "credits": 120, "xp": 60, "mode": "Boss 战", "ready": true,
		"tip": "Boss 狂暴后不倒、不撤，撑够秒数", "fail": "中途撤退或倒地即中断", "requires": {"boss_phase": 3}},
	{"id": "boss_no_damage", "name": "无伤击杀 Boss", "titles": ["毫发无伤", "零伤", "完美猎杀", "无血之胜"], "unit": "次",
		"steps": [1, 1, 1, 2], "credits": 120, "xp": 60, "mode": "Boss 战", "ready": true,
		"tip": "整场 Boss 战不掉一滴血", "fail": "掉血一次即作废", "requires": {"min_level": 8}},

	# —— 死亡竞赛 4 项（单人对 AI，手枪 + 2 弹夹开局，300 秒昼夜轮换）——
	{"id": "pistol_kills", "name": "手枪击杀", "titles": ["单手", "左轮时间", "手枪月", "一枪一个"], "unit": "人",
		"steps": [5, 10, 16, 25], "credits": 12, "xp": 6, "mode": "死亡竞赛", "ready": true,
		"tip": "只用手枪击杀，换长枪不算", "fail": "长枪击杀不计数", "requires": {"mode": "dm"}},
	{"id": "kill_diff", "name": "击杀差拉开", "titles": ["拉开差距", "比分碾压", "五分优势", "统治"], "unit": "个",
		"steps": [3, 5, 8, 12], "credits": 12, "xp": 6, "mode": "死亡竞赛", "ready": true,
		"tip": "自己击杀数减对方，达到差值", "fail": "被反超后差值重算", "requires": {"mode": "dm"}},
	{"id": "crate_first", "name": "抢先打开空投", "titles": ["抢箱", "空投竞速", "先到先得", "箱前狙击"], "unit": "个",
		"steps": [1, 2, 3, 5], "credits": 60, "xp": 30, "mode": "死亡竞赛", "ready": true,
		"tip": "空投落地后第一个交互开启", "fail": "被 AI 先开走不算", "requires": {"mode": "dm"}},
	{"id": "dm_night_kills", "name": "昼夜轮换后击杀", "titles": ["换天", "昼夜交界", "夜班", "换班猎杀"], "unit": "人",
		"steps": [3, 6, 10, 16], "credits": 12, "xp": 6, "mode": "死亡竞赛", "ready": true,
		"tip": "第一次 300 秒换天后开始计数", "fail": "换天前的击杀不计数", "requires": {"mode": "dm"}},

	# —— 训练场 6 项（10 / 25 / 50 / 75 / 100 / 120 / 150 米靶、弹出靶与记分牌）——
	# sandbox：靶场没有昼夜、任务计时、支援这些东西，挂上对应词条就永远做不完，直接不抽。
	{"id": "range_100", "name": "100 米靶命中", "titles": ["百米", "定点", "百米连中", "百步穿杨"], "unit": "次",
		"steps": [10, 20, 35, 50], "credits": 4, "xp": 2, "mode": "训练场", "ready": true, "sandbox": true,
		"tip": "100 米靶位命中，脱靶不计", "fail": "脱靶不计数", "requires": {"mode": "range"}},
	{"id": "accuracy", "name": "精度达标", "titles": ["准头", "六成命中", "八成准星", "九成九"], "unit": "%",
		"steps": [60, 70, 80, 90], "credits": 4, "xp": 2, "mode": "训练场", "ready": true, "sandbox": true,
		"tip": "一弹夹打完，命中数 / 射击数 ≥ 百分比", "fail": "打出弹夹外不计数", "requires": {"mode": "range"}},
	{"id": "moving_target", "name": "移动靶命中", "titles": ["追靶", "移动靶场", "追踪射击", "不放过"], "unit": "次",
		"steps": [5, 10, 20, 35], "credits": 4, "xp": 2, "mode": "训练场", "ready": true, "sandbox": true,
		"tip": "50 米、75 米移动靶命中", "fail": "静止靶不计数", "requires": {"mode": "range"}},
	{"id": "range_headshots", "name": "连续爆头", "titles": ["三连爆", "连珠", "爆头连击", "头骨连击"], "unit": "轮",
		"steps": [2, 3, 5, 8], "credits": 4, "xp": 2, "mode": "训练场", "ready": true, "sandbox": true,
		"tip": "连续 3 发以上爆头，脱靶即断", "fail": "脱靶一次即中断", "requires": {"mode": "range"}},
	{"id": "range_challenge_runs", "name": "完成靶场挑战", "titles": ["开火许可", "挑战常客", "限时猎手", "一分钟战争"], "unit": "次",
		"steps": [1, 2, 3, 5], "credits": 120, "xp": 80, "mode": "训练场", "ready": true, "sandbox": true,
		"tip": "射击线西侧挑战台按 E，打完 60 秒", "fail": "中途退出不算", "requires": {"mode": "range"}},
	{"id": "range_challenge_score", "name": "靶场挑战得分", "titles": ["热身", "手感回暖", "枪枪到肉", "人枪合一"], "unit": "分",
		"steps": [15, 25, 40, 60], "credits": 12, "xp": 8, "mode": "训练场", "ready": true, "sandbox": true,
		"tip": "单次挑战得分：躯干 1 分、爆头 2 分", "fail": "只记单次最高分", "requires": {"mode": "range"}},

	# —— 夜战场景 3 项（可叠加在清剿 / 死亡竞赛上的夜间条件）——
	{"id": "night_kills", "name": "夜间击杀", "titles": ["夜色", "黑暗中", "夜枭", "无月之夜"], "unit": "人",
		"steps": [5, 10, 16, 25], "credits": 12, "xp": 6, "mode": "夜战", "ready": true,
		"tip": "对局处于夜晚时段时的击杀", "fail": "白天击杀不计数", "requires": {"mode": "night"}},
	{"id": "nvg_kills", "name": "夜视仪击杀", "titles": ["绿光", "热成像", "绿幕猎杀", "电子眼"], "unit": "人",
		"steps": [3, 6, 10, 16], "credits": 12, "xp": 6, "mode": "夜战", "ready": true,
		"tip": "按住 N 开夜视仪状态下击杀", "fail": "裸眼击杀不计数", "requires": {"mode": "night"}},
	{"id": "naked_close_kills", "name": "8 米内裸眼击杀", "titles": ["摸黑", "贴身", "黑暗一刀", "盲区"], "unit": "人",
		"steps": [1, 2, 3, 5], "credits": 12, "xp": 6, "mode": "夜战", "ready": true,
		"tip": "不开夜视仪、距离 8 米内击杀", "fail": "开夜视仪后击杀不计数", "requires": {"min_level": 6}},
]

## 词条前缀（设计稿第二节表格 7）。倍率 = 在单价上连乘。
## 设计稿只给了夜间 ×1.5、半血 ×1.6，其余 9 条是按"约束越狠倍率越高"排的暂定值
## （1.2–1.5），等设计确认后只改这里的 credits / xp 两列。
## 近战 / 无小地图 / 突发增援三条按用户指示暂不做：没有近战实现、没有小地图开关、
## 也没有"增援清完"的终态事件，挂上去玩家根本做不完。
## shot=true 的词条只在开火瞬间判得出来，只能挂到 shot_ctx 的击杀类模板上。
## exclude 列出"模板本身就是这件事"的类型，避免叠两遍同一条要求。
const ENTRIES := [
	# —— 做法类 5 条（近战不做）——
	{"id": "pistol", "name": "限定手枪", "prefix": "单手", "kind": "method", "credits": 1.35, "xp": 1.35,
		"ready": true, "shot": true, "exclude": ["pistol_kills"],
		"rule": "只用手枪", "fail": "长枪击杀不计数"},
	{"id": "no_damage", "name": "不受伤", "prefix": "无瑕", "kind": "method", "credits": 1.5, "xp": 1.5,
		"ready": true, "exclude": ["no_damage_kills", "boss_no_damage"],
		"rule": "中途掉血即作废", "fail": "掉血一次即作废"},
	{"id": "timed", "name": "限时 3 分钟", "prefix": "急令", "kind": "method", "credits": 1.25, "xp": 1.25,
		"ready": true, "rule": "180 秒内完成", "fail": "超时即作废"},
	{"id": "long_shot", "name": "远距 ≥ 55 米", "prefix": "冷枪", "kind": "method", "credits": 1.3, "xp": 1.3,
		"ready": true, "shot": true, "exclude": ["long_range_kills"],
		"rule": "每次击杀都要够远", "fail": "55 米内击杀不计数"},
	{"id": "moving", "name": "移动中击杀", "prefix": "行进", "kind": "method", "credits": 1.2, "xp": 1.2,
		"ready": true, "shot": true,
		"rule": "开枪时在移动", "fail": "站定开枪不计数"},
	{"id": "no_reload", "name": "不换弹", "prefix": "弹尽", "kind": "method", "credits": 1.25, "xp": 1.25,
		"ready": true, "rule": "全程不按 R", "fail": "按一次 R 即中断"},
	{"id": "no_support", "name": "无支援", "prefix": "孤军", "kind": "method", "credits": 1.2, "xp": 1.2,
		"ready": true, "rule": "不用任何支援", "fail": "叫一次支援即中断"},
	# —— 环境类 4 条（无小地图 / 突发增援不做）——
	{"id": "night", "name": "夜间", "prefix": "夜枭", "kind": "env", "credits": 1.5, "xp": 1.5,
		"ready": true, "exclude": ["night_kills", "dm_night_kills"],
		"rule": "对局处于夜晚", "fail": "白天击杀不计数"},
	{"id": "low_hp", "name": "半血以下", "prefix": "残血", "kind": "env", "credits": 1.6, "xp": 1.6,
		"ready": true, "rule": "生命低于 50% 才计数", "fail": "回满血后恢复计数"},
	{"id": "no_nvg", "name": "关夜视仪", "prefix": "盲行", "kind": "env", "credits": 1.3, "xp": 1.3,
		"ready": true, "exclude": ["nvg_kills"],
		"rule": "夜间也不开夜视", "fail": "开一次夜视即中断"},
	{"id": "max_diff", "name": "极限难度", "prefix": "炼狱", "kind": "env", "credits": 1.5, "xp": 1.5,
		"ready": true, "needs_max_difficulty": true,
		"rule": "难度调到最高档", "fail": "降难度即中断"},
]

var date_key := ""
var tasks: Array[Dictionary] = []
## 历史完成过的任务类型。前置条件里的 after 用它判断，跨天不清零。
var completed_kinds: Array = []


## 前置条件：min_level 看角色等级，after 看历史上有没有做完过某类任务。
## objective / boss_phase / mode 是"局内条件"，只做面板展示，不在这里卡抽取。
func _eligible(kind_def: Dictionary) -> bool:
	var req: Dictionary = kind_def.get("requires", {})
	var min_level := int(req.get("min_level", 0))
	if min_level > 0 and int(GameState.profile.level) < min_level:
		return false
	var after := String(req.get("after", ""))
	if after != "" and not completed_kinds.has(after):
		return false
	return true


## 当前是否已经在最高难度档。「炼狱」（max_diff）只在最高档判得成，
## 而难度没有局内切换入口，当前难度够不着时就不能把它发出来变成死任务。
func at_max_difficulty() -> bool:
	return int(GameState.difficulty) >= GameState.DIFFICULTY_LABELS.size() - 1


## 词条在当前难度/状态下能不能兑现。没达标的环境词条不进池，也顺手清掉旧存档里的。
func _entry_available(entry: Dictionary) -> bool:
	if bool(entry.get("needs_max_difficulty", false)) and not at_max_difficulty():
		return false
	return true


## 给界面看的难度说明：当前难度 + 炼狱词条今天是否进池。
func difficulty_note() -> String:
	var label := String(GameState.difficulty_label())
	if at_max_difficulty():
		return "当前难度：%s（最高档，「炼狱」词条可用）" % label
	var top := String(GameState.DIFFICULTY_LABELS[GameState.DIFFICULTY_LABELS.size() - 1])
	return "当前难度：%s（最高档 %s；「炼狱」词条当前难度做不了，已过滤）" % [label, top]


func today_key() -> String:
	return Time.get_date_string_from_system()


## 读存档；日期对不上就按新日期重抽一批。首次进游戏直接生成。
func load_or_roll() -> void:
	date_key = today_key()
	# 测试场景不读盘：skip 只挡了写，读回来的可能是上一次跑的旧任务，
	# 那样"同一天同一批"就验不出来了。
	if GameState.skip_save_load:
		roll(date_key)
		return
	var cfg := ConfigFile.new()
	if cfg.load(_path()) == OK:
		# 历史完成类型跨天保留，跟日期无关，先读回来再决定要不要重抽。
		var ck := String(cfg.get_value("daily", "completed_kinds", ""))
		if ck != "":
			completed_kinds = Array(ck.split(",", false))
		var saved_date := String(cfg.get_value("daily", "date", ""))
		if saved_date == date_key:
			var raw := String(cfg.get_value("daily", "tasks", ""))
			var parsed: Variant = JSON.parse_string(raw)
			if parsed is Array:
				var loaded: Array[Dictionary] = []
				for item in parsed:
					if item is Dictionary:
						var normalized := _normalize_task(item)
						if not normalized.is_empty():
							loaded.append(normalized)
				if loaded.size() == SLOT_COUNT:
					tasks = loaded
					return
	roll(date_key)


## 用日期字符串做种子，保证同一天在任何机器上抽出的任务完全一致。
func roll(key: String) -> void:
	date_key = key
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(key)
	var pool: Array = []
	# 前置条件：没达到门槛、还没有事件源的类型当天根本不会出现，而不是出现后做不了。
	for kind_def: Dictionary in KINDS:
		if bool(kind_def.get("ready", false)) and _eligible(kind_def):
			pool.append(kind_def)
	# 同一条词条一天最多出现一次。
	var used_entries: Dictionary = {}
	tasks.clear()
	for i in SLOT_COUNT:
		if pool.is_empty():
			break
		var kind: Dictionary = pool.pop_at(rng.randi_range(0, pool.size() - 1))
		var tier := rng.randi_range(0, TIER_NAMES.size() - 1)
		var entries := _draw_entries(kind, rng, used_entries)
		var target := int((kind["steps"] as Array)[tier])
		tasks.append(_make_task(kind, tier, entries, target, 0, false))
	save()


## 抽 0–2 个词条：35% 不带，45% 带 1 个，20% 带 2 个。
## 与模板同源的词条不重复挂（夜间模板 + 夜间词条只留一个）。
func _draw_entries(kind_def: Dictionary, rng: RandomNumberGenerator, used: Dictionary) -> Array:
	# 靶场这类"沙盒"模板不挂词条：它没有昼夜、任务计时、支援可判，挂上去等于给个做不完的任务。
	if bool(kind_def.get("sandbox", false)):
		return []
	var avail: Array = []
	for entry: Dictionary in ENTRIES:
		if not bool(entry.get("ready", false)) or float(entry.get("credits", 0.0)) <= 0.0:
			continue
		if not _entry_available(entry):
			continue
		var entry_id := String(entry["id"])
		if used.has(entry_id):
			continue
		# 单手 / 冷枪 / 行进只能从开火瞬间取数，挂到换弹、医疗、跑路这类任务上永远凑不齐。
		if bool(entry.get("shot", false)) and not bool(kind_def.get("shot_ctx", false)):
			continue
		# 模板本身就是这条词条要做的事（远距击杀 + 冷枪）时只留模板，不叠两遍要求。
		if (entry.get("exclude", []) as Array).has(String(kind_def["id"])):
			continue
		avail.append(entry)
	var want := 0
	var roll_value := rng.randf()
	if roll_value < 0.35:
		want = 0
	elif roll_value < 0.8:
		want = 1
	else:
		want = 2
	var picked: Array = []
	while picked.size() < want and not avail.is_empty():
		var entry: Dictionary = avail.pop_at(rng.randi_range(0, avail.size() - 1))
		var entry_id := String(entry["id"])
		used[entry_id] = true
		picked.append(entry_id)
	return picked


## 任务字典：只存"能现算"的原料（模板/档位/词条/目标），名字与奖励每次取用时重算。
func _make_task(kind_def: Dictionary, tier: int, entries: Array, target: int, progress: int, done: bool, delivered: bool = false) -> Dictionary:
	var title := _compose_title(kind_def, tier, entries)
	return {
		"kind": String(kind_def["id"]),
		"tier": tier,
		"entries": entries,
		"title": title,
		# 列表行用 name：标题 + 干啥，光看「蹲守」猜不出是蹲姿击杀；悬停面板再把两者拆开显示。
		"name": "%s · %s" % [title, String(kind_def["name"])],
		"what": String(kind_def["name"]),
		"unit": String(kind_def["unit"]),
		"target": target,
		"progress": progress,
		"done": done,
		# 局完后把行动记录抵押给买家算「已交付」，只影响 GIG 界面，不再给第二份钱。
		"delivered": delivered,
		# 老界面（lobby._task_row）会在奖励前拼 modifier_name；标题里已经带词条前缀，
		# 这里留空，避免「夜枭 · 点名 · 夜间」这种重复。
		"modifier": String(entries[0]) if not entries.is_empty() else "",
		"modifier_name": "",
	}


## 标题 = 环境词条前缀 + 做法词条前缀 + 档名，例如「残血 · 夜枭 · 碎颅」。
func _compose_title(kind_def: Dictionary, tier: int, entries: Array) -> String:
	var parts: Array = []
	for want_kind in ["env", "method"]:
		for entry: Dictionary in ENTRIES:
			if String(entry.get("kind", "")) != String(want_kind):
				continue
			if not entries.has(String(entry["id"])):
				continue
			parts.append(String(entry["prefix"]))
	var titles: Array = kind_def.get("titles", [])
	if tier >= 0 and tier < titles.size():
		parts.append(String(titles[tier]))
	return " · ".join(parts)


## 老存档迁移：只有 kind/target/modifier，没有 tier/entries，且名字可能已经变过。
func _normalize_task(raw: Dictionary) -> Dictionary:
	var kind_def := _kind_def(String(raw.get("kind", "")))
	if kind_def.is_empty():
		return {}
	var target := int(raw.get("target", 0))
	if target <= 0:
		return {}
	var tier := int(raw.get("tier", -1))
	if tier < 0:
		tier = _tier_of_target(kind_def, target)
	tier = clampi(tier, 0, TIER_NAMES.size() - 1)
	var entries: Array = []
	for entry_id in raw.get("entries", []):
		var entry_def := _entry_def(String(entry_id))
		if not entry_def.is_empty() and not entries.has(String(entry_id)) and _entry_available(entry_def):
			entries.append(String(entry_id))
	# 旧版本把修饰存在 modifier 里（"" / night / lowhp）。
	match String(raw.get("modifier", "")):
		"night":
			if not entries.has("night"):
				entries.append("night")
		"lowhp":
			if not entries.has("low_hp"):
				entries.append("low_hp")
	return _make_task(kind_def, tier, entries, target,
		clampi(int(raw.get("progress", 0)), 0, target), bool(raw.get("done", false)),
		bool(raw.get("delivered", false)))


func _tier_of_target(kind_def: Dictionary, target: int) -> int:
	var steps: Array = kind_def.get("steps", [])
	var best := 0
	for i in steps.size():
		if target >= int(steps[i]):
			best = i
	return best


func _kind_def(kind_id: String) -> Dictionary:
	for k: Dictionary in KINDS:
		if String(k["id"]) == kind_id:
			return k
	return {}


func _entry_def(entry_id: String) -> Dictionary:
	for e: Dictionary in ENTRIES:
		if String(e["id"]) == entry_id:
			return e
	return {}


## 词条倍率连乘；没有词条时是 1.0。
func _entry_mult(task: Dictionary, key: String) -> float:
	var mult := 1.0
	for entry_id in task.get("entries", []):
		var entry := _entry_def(String(entry_id))
		if entry.is_empty():
			continue
		mult *= float(entry.get(key, 1.0))
	return mult


func reward_credits(task: Dictionary) -> int:
	var k := _kind_def(String(task["kind"]))
	if k.is_empty():
		return 0
	return int(round(float(k["credits"]) * float(task["target"]) * _entry_mult(task, "credits")))


func reward_xp(task: Dictionary) -> int:
	var k := _kind_def(String(task["kind"]))
	if k.is_empty():
		return 0
	return int(round(float(k["xp"]) * float(task["target"]) * _entry_mult(task, "xp")))


func save() -> void:
	if GameState.skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.load(_path())
	cfg.set_value("daily", "date", date_key)
	cfg.set_value("daily", "tasks", JSON.stringify(tasks))
	cfg.set_value("daily", "completed_kinds", ",".join(completed_kinds))
	cfg.save(_path())


## 推进所有同类型任务。ctx 可选 night / low_hp，带词条的任务要在这些条件下才计数。
## 完成即结算：加钱、加经验，不需要玩家再点一次领取。
func report(kind: String, amount: int = 1, ctx: Dictionary = {}) -> void:
	if amount <= 0:
		return
	var changed := false
	for task: Dictionary in tasks:
		if String(task["kind"]) != kind or bool(task["done"]):
			continue
		if not _matches(task, ctx):
			continue
		var progress := int(task["progress"]) + amount
		task["progress"] = mini(progress, int(task["target"]))
		changed = true
		if int(task["progress"]) >= int(task["target"]):
			task["done"] = true
			_settle(task)
	if changed:
		save()


## 只记最好成绩的任务用它：progress 取历史最大值，不做累加。
## 精度这类读数是百分比，累加会把两次 60% 算成 120%。
func report_best(kind: String, value: int, ctx: Dictionary = {}) -> void:
	if value <= 0:
		return
	var changed := false
	for task: Dictionary in tasks:
		if String(task["kind"]) != kind or bool(task["done"]):
			continue
		if not _matches(task, ctx):
			continue
		if value <= int(task["progress"]):
			continue
		task["progress"] = mini(value, int(task["target"]))
		changed = true
		if int(task["progress"]) >= int(task["target"]):
			task["done"] = true
			_settle(task)
	if changed:
		save()


## 一条任务上挂的每个词条都得成立才计数。
## 没接判定的词条一律返回 false：挂着却做不完，比不挂更糟。
func _matches(task: Dictionary, ctx: Dictionary) -> bool:
	for entry_id in task.get("entries", []):
		if not _entry_ok(String(entry_id), ctx):
			return false
	return true


func _entry_ok(entry_id: String, ctx: Dictionary) -> bool:
	match entry_id:
		"night":
			return bool(ctx.get("night", false))
		"low_hp":
			return bool(ctx.get("low_hp", false))
		"no_damage":
			return bool(ctx.get("no_damage", false))
		"timed":
			return bool(ctx.get("timed", false))
		"long_shot":
			return bool(ctx.get("long_shot", false))
		"pistol":
			return bool(ctx.get("pistol", false))
		"moving":
			return bool(ctx.get("moving", false))
		"no_reload":
			return bool(ctx.get("no_reload", false))
		"no_support":
			return bool(ctx.get("no_support", false))
		"no_nvg":
			return bool(ctx.get("no_nvg", false))
		"max_diff":
			return bool(ctx.get("max_diff", false))
	return false


func _settle(task: Dictionary) -> void:
	GameState.credits += reward_credits(task)
	GameState.profile.add_xp(reward_xp(task))
	# 记下这一类做过，后面出现更难的类型时才有前置依据。
	var k := String(task["kind"])
	if not completed_kinds.has(k):
		completed_kinds.append(k)
		save()


## 买家人设：同一天同一条任务固定，换个日子就换人。
const BUYERS := ["香港收藏家 罗先生", "战地文物商 鲁迪", "私人博物馆 梅女士", "匿名买家"]


func buyer_of(task: Dictionary) -> String:
	var key := "%s/%s/%d" % [date_key, String(task.get("kind", "")), int(task.get("tier", 0))]
	return String(BUYERS[hash(key) % BUYERS.size()])


func delivered_count() -> int:
	var n := 0
	for task: Dictionary in tasks:
		if bool(task.get("delivered", false)):
			n += 1
	return n


## 把已完成的行动记录交给买家。只认一次，重复调用返回 false。
func deliver(task: Dictionary) -> bool:
	if not bool(task.get("done", false)) or bool(task.get("delivered", false)):
		return false
	task["delivered"] = true
	# 当天全部任务「做完且交付」才算清空，只记一次：读档、重进、重复调用都不会重复加。
	_grant_daily_clear_once()
	save()
	return true


func _grant_daily_clear_once() -> void:
	if not all_done():
		return
	if String(GameState.career_stats.get("daily_clear_day", "")) == date_key:
		return
	GameState.career_stats["daily_clear_day"] = date_key
	GameState.career_bump("daily_clears", 1)


func done_count() -> int:
	var n := 0
	for task: Dictionary in tasks:
		if bool(task["done"]):
			n += 1
	return n


func all_done() -> bool:
	return not tasks.is_empty() and done_count() == tasks.size() and delivered_count() == tasks.size()


## 给界面用的一行文字，例如 "残血 · 碎颅 3/14 次 · 半血以下 · $N · N 经验"。
func describe(task: Dictionary) -> String:
	var head := "%s %d/%d %s" % [
		String(task["name"]), int(task["progress"]), int(task["target"]), String(task["unit"])]
	var mod := String(task["modifier_name"])
	if mod != "":
		head += " · " + mod
	return "%s · $%d · %d 经验" % [head, reward_credits(task), reward_xp(task)]


# —— 以下为悬停面板（设计稿第三节八行）预留的取数接口，全部从存档现算。——

## 面板第 1 行「标题」右侧的模式标签：清剿 / 任务行动 / Boss 战 / 死亡竞赛 / 训练场 / 夜战。
func mode_text(task: Dictionary) -> String:
	return String(_kind_def(String(task["kind"])).get("mode", ""))


## 面板第 3 行「咋干」+ 第 8 行「失败提示」。
func how_text(task: Dictionary) -> String:
	return String(_kind_def(String(task["kind"])).get("tip", ""))


func fail_text(task: Dictionary) -> String:
	var k := _kind_def(String(task["kind"]))
	var tips: Array = []
	var base := String(k.get("fail", ""))
	if base != "":
		tips.append(base)
	for entry_id in task.get("entries", []):
		var entry := _entry_def(String(entry_id))
		var rule := String(entry.get("fail", ""))
		if rule != "" and not tips.has(rule):
			tips.append(rule)
	return " · ".join(tips)


## 面板第 4 行「进度」：3 / 14（21%）
func progress_text(task: Dictionary) -> String:
	var target := maxi(1, int(task["target"]))
	var pct := int(round(float(task["progress"]) * 100.0 / float(target)))
	return "%d / %d（%d%%）" % [int(task["progress"]), int(task["target"]), pct]


## 面板第 6 行「报酬」：目标 × 单价 × 修正倍率 = 出勤费 $ · 经验。
## 写成算式而不是直接给结果，玩家能自己核对倍率有没有生效。
func reward_text(task: Dictionary) -> String:
	var k := _kind_def(String(task["kind"]))
	if k.is_empty():
		return ""
	var factors: Array = [str(int(task["target"]))]
	var credits_factor := float(k["credits"])
	factors.append(_trim_num(credits_factor))
	for entry_id in task.get("entries", []):
		var entry := _entry_def(String(entry_id))
		if not entry.is_empty():
			factors.append(_trim_num(float(entry.get("credits", 1.0))))
	return "%s = $%d · %d 经验" % [
		" × ".join(factors), reward_credits(task), reward_xp(task)]


func _trim_num(value: float) -> String:
	if is_equal_approx(value, round(value)):
		return str(int(round(value)))
	return "%.2f" % value
