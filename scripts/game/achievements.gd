class_name Achievements
extends RefCounted

## 生涯成就表：纯数据 + 进度计算，不持有状态。
## 未解锁/已解锁全部由 GameState 里的累计数推出来（career_* 与 career_stats），
## 所以读档、重装、换机器都不会把成就弄丢。
##
## 加成就的规矩：
## 1. 一条只考一个指标，别把「击杀 + 爆头 + 距离」揉进一条；
## 2. 指标尽量落在已经记录的计数上（kills / headshots / deployables …），
##    没记录就先去埋一个 career_bump，别在 UI 里现场推算；
## 3. 同一指标的不同档位最多 3 档，再多就同质化了。

## 分类顺序就是生涯页的显示顺序。
const CATEGORIES := [
	{"id": "combat", "title": "击杀"},
	{"id": "precision", "title": "精准"},
	{"id": "survival", "title": "生存"},
	{"id": "mission", "title": "任务"},
	{"id": "gear", "title": "装备"},
	{"id": "range", "title": "靶场"},
	{"id": "tactics", "title": "战术"},
	{"id": "map", "title": "地图"},
	{"id": "persist", "title": "坚持"},
]

## key 取 GameState 的累计指标，goal 是解锁线。
const ENTRIES := [
	# ---- 击杀
	{"id": "kill_1", "cat": "combat", "name": "第一次", "desc": "拿下第一个人头", "key": "kills", "goal": 1},
	{"id": "kill_10", "cat": "combat", "name": "上道了", "desc": "累计击杀 10", "key": "kills", "goal": 10},
	{"id": "kill_50", "cat": "combat", "name": "老练", "desc": "累计击杀 50", "key": "kills", "goal": 50},
	{"id": "kill_200", "cat": "combat", "name": "收割者", "desc": "累计击杀 200", "key": "kills", "goal": 200},
	{"id": "kill_500", "cat": "combat", "name": "清理工", "desc": "累计击杀 500", "key": "kills", "goal": 500},
	{"id": "kill_taliban_25", "cat": "combat", "name": "常客", "desc": "击杀 25 名曜石保安", "key": "taliban", "goal": 25},
	{"id": "kill_blackfox_5", "cat": "combat", "name": "私人恩怨", "desc": "击杀 5 名暗影队员", "key": "blackfox", "goal": 5},
	{"id": "kill_blackfox_20", "cat": "combat", "name": "黑名单", "desc": "击杀 20 名暗影队员", "key": "blackfox", "goal": 20},

	# ---- 精准
	{"id": "dist_100", "cat": "precision", "name": "百步", "desc": "100 米外击杀", "key": "best_distance", "goal": 100.0},
	{"id": "dist_200", "cat": "precision", "name": "望远镜", "desc": "200 米外击杀", "key": "best_distance", "goal": 200.0},
	{"id": "dist_300", "cat": "precision", "name": "跨街点杀", "desc": "300 米外击杀", "key": "best_distance", "goal": 300.0},
	{"id": "dist_500", "cat": "precision", "name": "半个地图", "desc": "500 米外击杀", "key": "best_distance", "goal": 500.0},
	{"id": "head_10", "cat": "precision", "name": "抬头", "desc": "累计爆头 10", "key": "headshots", "goal": 10},
	{"id": "head_50", "cat": "precision", "name": "开瓢", "desc": "累计爆头 50", "key": "headshots", "goal": 50},
	{"id": "head_150", "cat": "precision", "name": "颅骨档案", "desc": "累计爆头 150", "key": "headshots", "goal": 150},
	{"id": "acc_35", "cat": "precision", "name": "枪管不虚", "desc": "总命中率 35%（至少 300 发）", "key": "accuracy", "goal": 35.0},

	# ---- 生存
	{"id": "death_1", "cat": "survival", "name": "第一次阵亡", "desc": "死一次才算入行", "key": "deaths", "goal": 1},
	{"id": "death_25", "cat": "survival", "name": "易碎品", "desc": "累计阵亡 25", "key": "deaths", "goal": 25},
	{"id": "revive_5", "cat": "survival", "name": "自己来", "desc": "倒地自救 5 次", "key": "self_revives", "goal": 5},
	{"id": "survive_3", "cat": "survival", "name": "扛住", "desc": "倒地自救 20 次", "key": "self_revives", "goal": 20},
	{"id": "time_1h", "cat": "survival", "name": "热身结束", "desc": "累计游戏 1 小时", "key": "playtime", "goal": 3600.0},
	{"id": "time_10h", "cat": "survival", "name": "常驻", "desc": "累计游戏 10 小时", "key": "playtime", "goal": 36000.0},

	# ---- 任务
	{"id": "mission_1", "cat": "mission", "name": "接活", "desc": "完成 1 次任务", "key": "missions", "goal": 1},
	{"id": "mission_10", "cat": "mission", "name": "熟手", "desc": "完成 10 次任务", "key": "missions", "goal": 10},
	{"id": "mission_50", "cat": "mission", "name": "职业选手", "desc": "完成 50 次任务", "key": "missions", "goal": 50},

	# ---- 等级（老板要的 3–4 个）：只考等级，不叠其它指标
	{"id": "level_5", "cat": "mission", "name": "新兵", "desc": "升到 5 级", "key": "level", "goal": 5},
	{"id": "level_10", "cat": "mission", "name": "老兵", "desc": "升到 10 级", "key": "level", "goal": 10},
	{"id": "level_20", "cat": "mission", "name": "雇佣兵", "desc": "升到 20 级", "key": "level", "goal": 20},
	{"id": "level_max", "cat": "mission", "name": "活下来的人", "desc": "升到 30 级封顶", "key": "level", "goal": 30},
	{"id": "extract_10", "cat": "mission", "name": "按时撤离", "desc": "成功撤离 10 次", "key": "extractions", "goal": 10},
	{"id": "boss_1", "cat": "mission", "name": "斩首", "desc": "击杀 1 名指挥官", "key": "boss_kills", "goal": 1},
	{"id": "boss_5", "cat": "mission", "name": "头目克星", "desc": "击杀 5 名指挥官", "key": "boss_kills", "goal": 5},

	# ---- 装备
	{"id": "special_1", "cat": "gear", "name": "缴获", "desc": "获得第 1 把特殊武器", "key": "special_found", "goal": 1},
	{"id": "special_3", "cat": "gear", "name": "收藏家", "desc": "获得 3 把特殊武器", "key": "special_found", "goal": 3},
	{"id": "special_all", "cat": "gear", "name": "常客", "desc": "累计缴获 6 把特殊武器", "key": "special_found", "goal": 6},
	{"id": "weapon_5", "cat": "gear", "name": "换着用", "desc": "用过 5 把不同武器击杀", "key": "weapon_kinds", "goal": 5},
	{"id": "weapon_12", "cat": "gear", "name": "军械库", "desc": "用过 12 把不同武器击杀", "key": "weapon_kinds", "goal": 12},
	{"id": "weapon_20", "cat": "gear", "name": "样样通", "desc": "用过 20 把不同武器击杀", "key": "weapon_kinds", "goal": 20},

	# ---- 靶场
	{"id": "range_15", "cat": "range", "name": "及格线", "desc": "靶场挑战拿到 15 分", "key": "range_best", "goal": 15.0},
	{"id": "range_30", "cat": "range", "name": "手稳", "desc": "靶场挑战拿到 30 分", "key": "range_best", "goal": 30.0},
	{"id": "range_45", "cat": "range", "name": "机器", "desc": "靶场挑战拿到 45 分", "key": "range_best", "goal": 45.0},
	{"id": "range_10runs", "cat": "range", "name": "练到肌肉记忆", "desc": "打完 10 轮靶场挑战", "key": "range_runs", "goal": 10},

	# ---- 战术
	{"id": "deploy_10", "cat": "tactics", "name": "动手能力", "desc": "放置 10 个部署物", "key": "deployables", "goal": 10},
	{"id": "deploy_50", "cat": "tactics", "name": "工兵", "desc": "放置 50 个部署物", "key": "deployables", "goal": 50},
	{"id": "tool_30", "cat": "tactics", "name": "趁手", "desc": "使用手持道具 30 次", "key": "tools", "goal": 30},
	{"id": "med_20", "cat": "tactics", "name": "包扎达人", "desc": "使用医疗物资 20 次", "key": "medkit", "goal": 20},
	{"id": "grenade_5", "cat": "tactics", "name": "投掷课", "desc": "用手雷击杀 5 人", "key": "grenade_kills", "goal": 5},
	{"id": "night_10", "cat": "tactics", "name": "夜间作业", "desc": "夜间击杀 10 人", "key": "night_kills", "goal": 10},

	# ---- 地图
	{"id": "map_all", "cat": "map", "name": "跑遍", "desc": "4 张地图都打过", "key": "map_kinds", "goal": 4},
	{"id": "map_wins", "cat": "map", "name": "主场", "desc": "累计赢下 10 局", "key": "map_wins", "goal": 10},

	# ---- 坚持
	{"id": "daily_1", "cat": "persist", "name": "打卡", "desc": "清空 1 天每日任务", "key": "daily_clears", "goal": 1},
	{"id": "daily_10", "cat": "persist", "name": "连续上班", "desc": "清空 10 天每日任务", "key": "daily_clears", "goal": 10},
	{"id": "win_25", "cat": "persist", "name": "常胜", "desc": "累计赢下 25 局", "key": "map_wins", "goal": 25},
]


static func entries_of(cat_id: String) -> Array:
	var out: Array = []
	for raw in ENTRIES:
		var entry: Dictionary = raw
		if String(entry.get("cat", "")) == cat_id:
			out.append(entry)
	return out


## 一条成就的当前值、解锁线、是否解锁。
static func progress(entry: Dictionary) -> Dictionary:
	var key := String(entry.get("key", ""))
	var goal := float(entry.get("goal", 1.0))
	var value := value_of(key)
	# 命中率这条要够量才认，不然开一枪打中就有 100%。
	if key == "accuracy":
		var shots := GameState.career_stat_int("shots")
		if shots < 300:
			return {"value": 0.0, "goal": goal, "unlocked": false, "locked_by_volume": true}
	return {"value": value, "goal": goal, "unlocked": value >= goal, "locked_by_volume": false}


static func value_of(key: String) -> float:
	match key:
		"kills":
			return float(GameState.career_kills)
		"taliban":
			return float(GameState.career_kills_taliban)
		"blackfox":
			return float(GameState.career_kills_blackfox)
		"level":
			# 等级走实时值：这条不存累计，满级后也不会回退。
			return float(GameState.profile.level)
		"missions":
			return float(GameState.career_missions)
		"special_found":
			return float(GameState.career_special_found)
		"best_distance":
			return GameState.career_best_distance
		"weapon_kinds":
			return float(GameState.career_by_weapon.size())
		"map_kinds":
			return float(GameState.career_maps.size())
		"map_wins":
			var wins := 0
			for raw in GameState.career_maps.values():
				var rec: Dictionary = raw
				wins += int(rec.get("wins", 0))
			return float(wins)
		"accuracy":
			var shots := GameState.career_stat_int("shots")
			if shots <= 0:
				return 0.0
			return float(GameState.career_stat_int("hits")) * 100.0 / float(shots)
	return GameState.career_stat(key)


static func unlocked_count() -> int:
	var count := 0
	for raw in ENTRIES:
		var entry: Dictionary = raw
		if bool(progress(entry).get("unlocked", false)):
			count += 1
	return count


static func total() -> int:
	return ENTRIES.size()


## 进度条用的 0-1；已解锁固定 1。
static func ratio(entry: Dictionary) -> float:
	var info := progress(entry)
	var goal := maxf(0.001, float(info.get("goal", 1.0)))
	return clampf(float(info.get("value", 0.0)) / goal, 0.0, 1.0)
