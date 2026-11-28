class_name GoapAction
extends RefCounted

## GOAP 动作：前置条件 + 效果 + 成本。
## 规划器只做符号推演，真正的执行由 EnemyAgent 映射到行为。

var name: String
var preconditions: Dictionary
var effects: Dictionary
var cost: float


func _init(action_name: String, pre: Dictionary, eff: Dictionary, action_cost := 1.0) -> void:
	name = action_name
	preconditions = pre
	effects = eff
	cost = action_cost


func is_valid(state: Dictionary) -> bool:
	for key in preconditions:
		if state.get(key) != preconditions[key]:
			return false
	return true


func apply(state: Dictionary) -> Dictionary:
	var next := state.duplicate()
	for key in effects:
		next[key] = effects[key]
	return next


func _to_string() -> String:
	return "GoapAction(%s)" % name
