class_name GoapPlanner

## 精简 GOAP 规划器：从当前世界状态正向搜索到目标状态的最小成本动作序列。
## 动作规模很小（<10），状态键都是 bool，状态空间可控，用 Dijkstra + 去重即可。


static func plan(current: Dictionary, goal: Dictionary, actions: Array) -> Array:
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
			if seen.has(next_key) and seen[next_key] <= node["cost"] + action.cost:
				continue
			open.append({
				"state": next_state,
				"plan": node["plan"] + [action],
				"cost": node["cost"] + action.cost,
			})

	return []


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
