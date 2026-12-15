extends Node3D

## 扩展兵种外形自检：让五个新 kind 真的建一遍模型（含 _build_kind_gear），
## 确认没有运行时报错、枪挂上了、重装比刺客多出胸板与肩甲。
## 用法: gml_engine.exe --headless --path . res://dev/enemy_kinds_build_check.tscn
## 最后一行固定是 "KINDS_BUILD: 失败=N"。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")

## kind -> 用它出场的派系（刺客与重装只有暗影有）。
const CASES := {
	"shotgunner": "bandit",
	"scout": "bandit",
	"sapper": "irregular",
	"assassin": "shadow_final",
	"juggernaut": "shadow_final",
}

var _failed := 0


func _ready() -> void:
	var counts := {}
	for kind in CASES.keys():
		var fid: String = CASES[kind]
		var type_def: Dictionary = FactionsScript.apply_modifiers(
			fid, EnemyTypesScript.by_kind(kind))
		var holder := Node3D.new()
		holder.name = "Try_%s" % kind
		add_child(holder)
		var agent = EnemyAgentScript.new()
		agent.kind = kind
		agent.faction_id = fid
		agent.is_commander = false
		agent.duty = str(type_def.get("role", ""))
		var refs: Dictionary = agent.build_proxy_visual(holder, type_def)
		var meshes := _count_meshes(holder)
		counts[kind] = meshes
		_expect("%s 建出网格" % kind, meshes > 12, meshes)
		_expect("%s 挂上了枪" % kind, refs.get("gun") != null, refs.get("gun"))
		_expect("%s 有枪口标记" % kind, refs.get("muzzle") != null, refs.get("muzzle"))
		agent.free()
	_expect("重装零件多于刺客（多胸板与肩甲）",
		int(counts["juggernaut"]) > int(counts["assassin"]),
		[counts["juggernaut"], counts["assassin"]])
	_expect("霰弹兵与侦察兵零件数不同（弹带 vs 织带）",
		int(counts["shotgunner"]) != int(counts["scout"]),
		[counts["shotgunner"], counts["scout"]])
	print("KINDS_BUILD: 失败=%d" % _failed)
	get_tree().quit(0)


func _expect(label: String, ok: bool, actual: Variant = null) -> void:
	if ok:
		print("[OK] %s" % label)
	else:
		_failed += 1
		if actual == null:
			print("[FAIL] %s" % label)
		else:
			print("[FAIL] %s -> %s" % [label, str(actual)])


func _count_meshes(node: Node) -> int:
	var n := 0
	for child in node.get_children():
		if child is MeshInstance3D:
			n += 1
		n += _count_meshes(child)
	return n
