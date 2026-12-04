class_name GoapPlanner

## 精简 GOAP 规划器：从当前世界状态正向搜索到目标状态的最小成本动作序列。
## 动作规模很小（<10），状态键都是 bool，状态空间可控，用 Dijkstra + 去重即可。


## 单目标规划：返回动作序列（GoapAction 数组），无解返回空数组。
## cost_scale 按动作名给成本倍率（缺省 1.0）。让同一套动作表在不同局势下算不同的账，
## 又不必每次重规划都重建动作对象——动作表是静态缓存，重建等于每帧造垃圾。
static func plan(current: Dictionary, goal: Dictionary, actions: Array,
		cost_scale: Dictionary = {}) -> Array:
	var open: Array = [{"state": current, "plan": [], "cost": 0.0}]
	var seen: Dictionary = {}

	while not open.is_empty():
		var best_index := 0
		for i in range(1, open.size()):
			if open[i]["cost"] < open[best_index]["cost"]:
				best_index = i
		var node = open[best_index]
		open.remove_at(best_index)

		if _satisfies(node["state"], goal):
			return node["plan"]

		var key := _state_key(node["state"])
		if seen.has(key) and seen[key] <= node["cost"]:
			continue
		seen[key] = node["cost"]

		for action in actions:
			if not action.is_valid(node["state"]):
				continue
			var next_state: Dictionary = action.apply(node["state"])
			var next_key := _state_key(next_state)
			var step_cost: float = float(action.cost) * float(cost_scale.get(action.name, 1.0))
			if seen.has(next_key) and seen[next_key] <= node["cost"] + step_cost:
				continue
			open.append({
				"state": next_state,
				"plan": node["plan"] + [action],
				"cost": node["cost"] + step_cost,
			})

	return []


## 多目标规划：每个 goal 各搜一次，取总成本最小的一组。
## 返回 {"index": 目标下标, "plan": 动作数组, "cost": 总成本}；
## 全部无解时 index = -1、plan 为空。
##
## 权衡就发生在这一层：残血时"撤"便宜、"对枪"贵，所以先撤；但要是场上没有掩体可撤
## （retreat 的前置不满足），这个目标直接无解，规划器自然落到"打"上，
## 而不是像单目标那样返回空计划、让执行层掉回巡逻。
static func plan_best(current: Dictionary, goals: Array, actions: Array,
		cost_scale: Dictionary = {}) -> Dictionary:
	var best := {"index": -1, "plan": [], "cost": INF}
	for i in goals.size():
		var goal: Dictionary = goals[i]
		var candidate := plan(current, goal, actions, cost_scale)
		if candidate.is_empty():
			continue
		var total := 0.0
		for action in candidate:
			total += float(action.cost) * float(cost_scale.get(action.name, 1.0))
		if total < float(best["cost"]):
			best = {"index": i, "plan": candidate, "cost": total}
	return best


static func _satisfies(state: Dictionary, goal: Dictionary) -> bool:
	for key in goal:
		if state.get(key) != goal[key]:
			return false
	return true


static func _state_key(state: Dictionary) -> String:
	var keys := state.keys()
	keys.sort()
	var parts: Array[String] = []
	for key in keys:
		parts.append("%s=%s" % [key, str(state[key])])
	return "|".join(parts)
