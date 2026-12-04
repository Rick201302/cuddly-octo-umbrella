extends Node
## 模型/姿态/联机一致性自检（headless）：
##   godot --headless --path . res://dev/visual_sync_check.tscn
## 覆盖：所有枪的世界模型能建、不含画中画、握点齐全；换镜真的改变几何；
## 第一人称链路没被破坏；敌人替身与联机替身用同一套枪模；蹲姿角度三端一致；
## 玩家腿部 IK 在站立/蹲姿下脚掌都回到地面。

const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const WeaponModelScript := preload("res://scripts/weapons/weapon_model.gd")
const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")
const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const RemotePlayerScript := preload("res://scripts/net/remote_player.gd")
const PlayerScript := preload("res://scripts/player/player.gd")
const OpticsScript := preload("res://scripts/weapons/optics.gd")

var failures := 0


func _fail(text: String) -> void:
	failures += 1
	push_error("VISUAL_SYNC: " + text)


func _check(ok: bool, text: String) -> void:
	print("VISUAL_SYNC: %s %s" % ["OK" if ok else "失败", text])
	if not ok:
		_fail(text)


func _find(node: Node, node_name: String) -> Node:
	if node.name == node_name:
		return node
	for child in node.get_children():
		var found := _find(child, node_name)
		if found != null:
			return found
	return null


func _faces(node: Node) -> int:
	var total := 0
	if node is MeshInstance3D and (node as MeshInstance3D).mesh != null:
		total += (node as MeshInstance3D).mesh.get_faces().size()
	for child in node.get_children():
		total += _faces(child)
	return total


func _ready() -> void:
	_check_tables()
	_check_world_models()
	_check_optic_changes_geometry()
	_check_first_person_intact()
	_check_proxy_and_remote()
	_check_pose_contract()
	print("VISUAL_SYNC: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _check_tables() -> void:
	var optic_ids: Array[String] = []
	for optic in OpticsScript.all():
		optic_ids.append(String(optic["id"]))
	_check(optic_ids.has("iron_ar") and optic_ids.has("scope4x")
			and optic_ids.has("prism_thermal"),
		"瞄具表齐全（%d 种）" % optic_ids.size())
	var wid := WorldWeaponScript.weapon_id_for_kind("rusher")
	_check(wid == "smg", "兵种代表枪映射 rusher=%s" % wid)


func _check_world_models() -> void:
	var count := 0
	for def in WeaponDefsScript.all():
		var model := WeaponModelScript.build_world(def)
		count += 1
		_check(_find(model, "ScopeViewport") == null and _find(model, "ScopeCamera") == null,
			"%s 世界模型不建画中画" % def.id)
		_check(_find(model, "Muzzle") != null and _find(model, "GripRear") != null
				and _find(model, "GripFront") != null,
			"%s 枪口/握点标记齐全" % def.id)
		var visible_layers := 0
		for child in model.get_children():
			if child is GeometryInstance3D:
				visible_layers = (child as GeometryInstance3D).layers
				break
		_check(visible_layers == 1, "%s 世界模型在默认渲染层" % def.id)
		model.free()
	print("VISUAL_SYNC: 已检查 %d 把枪的世界模型" % count)


func _check_optic_changes_geometry() -> void:
	var iron := WorldWeaponScript.build("ar15", "iron_ar")
	var scope := WorldWeaponScript.build("ar15", "scope4x")
	var holo := WorldWeaponScript.build("ar15", "holo_sq")
	var f_iron := _faces(iron)
	var f_scope := _faces(scope)
	var f_holo := _faces(holo)
	_check(f_scope > f_iron and f_scope != f_holo,
		"换镜改变世界枪模几何 iron=%d holo=%d scope=%d" % [f_iron, f_holo, f_scope])
	_check(_find(scope, "ScopeView_World") != null, "倍镜在世界模型里有镜片")
	iron.free()
	scope.free()
	holo.free()


func _check_first_person_intact() -> void:
	var def := WeaponDefsScript.by_id("ar15").duplicate() as WeaponDef
	def.optic = "scope4x"
	def.sight_height = OpticsScript.sight_height_of("scope4x")
	var model := WeaponModelScript.build(def)
	_check(_find(model, "ScopeViewport") != null and _find(model, "ScopeView") != null,
		"第一人称倍镜画中画仍保留")
	model.free()


func _check_proxy_and_remote() -> void:
	var type_def: Dictionary = FactionsScript.apply_modifiers(
		"irregular", EnemyTypesScript.by_kind("rifleman"))
	var builder := EnemyAgentScript.new()
	var root := Node3D.new()
	# 骨架 attach() 要读 global_transform，建模节点必须先入树，否则刷一屏 ERROR。
	add_child(root)
	builder.build_proxy_visual(root, type_def)
	builder.free()
	remove_child(root)
	var gun := _find(root, "Gun")
	_check(gun != null and _find(gun, "GripFront") != null,
		"敌人/联机建模器使用统一世界枪模")
	root.free()

	var remote := RemotePlayerScript.new()
	add_child(remote)
	remote.apply_state(Vector3.ZERO, 0.0, 100.0, false, "ar15",
		0.0, 0.0, false, {}, "reddot_tube")
	var first_gun := remote.get("_gun") as Node3D
	var first_optic := String(remote.get("_built_optic"))
	_check(first_gun != null and first_optic == "reddot_tube", "替身首次建出红点枪模")
	remote.apply_state(Vector3.ZERO, 0.0, 100.0, false, "ar15",
		0.0, 0.0, false, {}, "scope4x")
	var second_gun := remote.get("_gun") as Node3D
	_check(second_gun != null and second_gun != first_gun
			and remote.get("_built_optic") == "scope4x", "替身换镜后重建枪模")
	_check(_find(second_gun, "GripFront") != null, "替身新枪模带握点")
	remote.queue_free()


func _check_pose_contract() -> void:
	var hip := 0.85
	var thigh := 0.425
	var shin := 0.425
	for drop in [0.0, 0.24, 0.48]:
		var pose: Vector3 = PlayerScript._solve_leg(-(hip - drop), 0.0, thigh, shin)
		var knee_y := -thigh * cos(pose.x)
		var knee_z := -thigh * sin(pose.x)
		var ankle_y := knee_y - shin * cos(pose.x + pose.y)
		_check(absf(ankle_y + hip - drop) < 0.02,
			"下蹲 %.2f 脚底贴地（误差 %.3f）" % [drop, absf(ankle_y + hip - drop)])
	var theta := acos(1.0 - 0.30 / (0.45 + 0.43))
	_check(absf(RemotePlayerScript.MAX_CROUCH_THETA - theta) < 0.02,
		"替身蹲角与 AI 一致（%.3f / %.3f）" % [RemotePlayerScript.MAX_CROUCH_THETA, theta])
