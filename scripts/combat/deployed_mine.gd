class_name DeployedMine
extends DeployedObject

## 反步兵地雷：放下后有一小段武装时间，之后只对敌方阵营的踩踏者引爆。
## 引爆走本地 AoE 结算（不借 Grenade 的私有爆炸入口），伤害公式与手雷一致：
## falloff = 1 - dist / radius，隔墙再乘 0.4。

const TRIGGER_GROUP_PLAYER := "player"
const TRIGGER_GROUP_ENEMY := "enemies"
const TRIGGER_GROUP_REMOTE := "remote_players"

var _arm_left := 0.0
var _cut_accum := 0.0


func setup(id: String, owner_team: String) -> void:
	super.setup(id, owner_team)
	var entry := GearDefs.def(id)
	_arm_left = float(entry.get("arm_time", 1.0))
	armed = false
	extra["arm_left"] = _arm_left


func _build_collision() -> void:
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.34, 0.12, 0.34)
	shape.shape = box
	shape.position.y = 0.06
	add_child(shape)


func _build_visual() -> Node3D:
	var root := Node3D.new()
	var body := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.32, 0.1, 0.32)
	body.mesh = mesh
	body.material_override = _mat(Color(0.13, 0.14, 0.13), 0.85)
	body.position.y = 0.06
	root.add_child(body)
	# 顶上那根小天线是给玩家辨认"这是雷"的，不做贴图。
	var pin := MeshInstance3D.new()
	var pin_mesh := CylinderMesh.new()
	pin_mesh.top_radius = 0.015
	pin_mesh.bottom_radius = 0.03
	pin_mesh.height = 0.14
	pin.mesh = pin_mesh
	pin.material_override = _mat(Color(0.62, 0.62, 0.58), 0.5)
	pin.position.y = 0.17
	root.add_child(pin)
	return root


func _mat(color: Color, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	return mat


func _physics_process(delta: float) -> void:
	# 客户端镜像不跑引信：起爆时机会由主机广播，避免两端各引爆一次。
	if visual_only:
		return
	if not armed:
		_arm_left = maxf(0.0, _arm_left - delta)
		extra["arm_left"] = _arm_left
		if _arm_left <= 0.0:
			armed = true
			extra["arm_left"] = 0.0
			# 武装是状态机的一次跳变，不是每帧数据，只在这里同步一次。
			_report_net_state()
		return
	if not is_alive():
		return
	var target := _find_trigger()
	if target != null:
		_detonate()


## 只在触发半径内找敌方。同队踩上去不炸：表格要求队友协同，友军不会误踩。
func _find_trigger() -> Node3D:
	var entry := GearDefs.def(def_id)
	var radius := float(entry.get("trigger_radius", 2.0))
	var groups: Array = []
	if team == "player":
		groups = [TRIGGER_GROUP_ENEMY]
	else:
		groups = [TRIGGER_GROUP_PLAYER, TRIGGER_GROUP_REMOTE]
	for group in groups:
		for node in get_tree().get_nodes_in_group(group):
			if is_instance_valid(node) and node is Node3D:
				if global_position.distance_to(node.global_position) <= radius:
					return node
	return null


## 引爆：先算伤害再自毁，触发即消耗。
func _detonate() -> void:
	var body := get_tree().get_first_node_in_group("player") as Node3D
	if body != null and body.global_position.distance_to(global_position) > 18.0:
		GamepadSupport.pulse("explosion_far")
	else:
		GamepadSupport.pulse("explosion")
	var entry := GearDefs.def(def_id)
	var radius := float(entry.get("blast_radius", 6.0))
	var damage := float(entry.get("damage", 100.0))
	var targets: Array = []
	if team == "player":
		targets = [TRIGGER_GROUP_ENEMY]
	else:
		targets = [TRIGGER_GROUP_PLAYER, TRIGGER_GROUP_REMOTE]
	for group in targets:
		for node in get_tree().get_nodes_in_group(group):
			if not is_instance_valid(node) or not (node is Node3D):
				continue
			var dist := global_position.distance_to(node.global_position)
			if dist > radius:
				continue
			var falloff := 1.0 - dist / radius
			var dmg := damage * falloff
			if _blocked(global_position, node.global_position):
				dmg *= 0.4
			if node.has_method("add_suppression"):
				node.add_suppression(55.0 * falloff, global_position)
			if node.has_method("take_damage"):
				node.take_damage(dmg)
			elif node.has_method("take_hit"):
				node.take_hit(dmg, "torso")
	_spawn_blast_effect(radius)
	hp = 0.0
	_destroy()
	# 先置 detonated 再上报（_on_destroyed 里标），客户端收到只播特效不结算伤害。
	_report_net_state()


## 爆炸表现：白光一闪 + 橙火球 + 两团慢扩的烟。坑位很小，就地写，
## 不复用 Grenade——那东西 _ready() 会自己点引信，借来做特效会二次爆炸。
func _spawn_blast_effect(radius: float) -> void:
	var scene := get_tree().current_scene
	if scene == null:
		return
	var pos := global_position + Vector3(0.0, 0.12, 0.0)
	var scale := clampf(radius / 6.0, 0.7, 1.6)

	var flash := MeshInstance3D.new()
	var flash_mesh := SphereMesh.new()
	flash_mesh.radius = 0.7
	flash_mesh.height = 1.4
	flash.mesh = flash_mesh
	var flash_mat := _blast_material(Color(1.0, 0.96, 0.85, 1.0), Color(1.0, 0.9, 0.7), 9.0)
	flash.material_override = flash_mat
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(flash)
	flash.global_position = pos
	var t1 := flash.create_tween()
	t1.tween_property(flash, "scale", Vector3(2.2, 2.2, 2.2) * scale, 0.06)
	t1.parallel().tween_property(flash_mat, "albedo_color:a", 0.0, 0.15)
	t1.tween_callback(flash.queue_free)

	var fireball := MeshInstance3D.new()
	var ball := SphereMesh.new()
	ball.radius = 1.0
	ball.height = 2.0
	fireball.mesh = ball
	fireball.scale = Vector3(0.3, 0.3, 0.3)
	fireball.material_override = _blast_material(Color(1.0, 0.45, 0.12, 0.55), Color(1.0, 0.36, 0.06), 2.4)
	fireball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	scene.add_child(fireball)
	fireball.global_position = pos
	var fire_mat := fireball.material_override as StandardMaterial3D
	var t2 := fireball.create_tween()
	# 火球是从中心鼓起来的一层薄壳：直径压在爆炸半径的一倍以内，
	# 半透明到 0.55 就够看，再实就会把站在附近的玩家整个糊住。
	t2.tween_property(fireball, "scale", Vector3(2.0, 1.4, 2.0) * scale, 0.24)
	t2.parallel().tween_property(fire_mat, "albedo_color:a", 0.0, 0.30)
	t2.tween_callback(fireball.queue_free)

	# 两团烟：往上飘、慢慢变淡，比火球活得久，收尾不至于"啪一下子就没了"。
	for i in 2:
		var smoke := MeshInstance3D.new()
		var puff := SphereMesh.new()
		puff.radius = 0.6
		puff.height = 1.2
		smoke.mesh = puff
		var smoke_mat := _blast_material(Color(0.20, 0.19, 0.18, 0.40), Color(0, 0, 0), 0.0)
		smoke.material_override = smoke_mat
		smoke.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		scene.add_child(smoke)
		smoke.global_position = pos + Vector3(randf_range(-0.6, 0.6), 0.3 + i * 0.4, randf_range(-0.6, 0.6))
		var t3 := smoke.create_tween()
		t3.tween_property(smoke, "scale", Vector3(1.9, 1.6, 1.9) * scale, 1.0)
		t3.parallel().tween_property(smoke_mat, "albedo_color:a", 0.0, 1.3)
		t3.parallel().tween_property(smoke, "position:y", smoke.position.y + 1.6, 1.3)
		t3.tween_callback(smoke.queue_free)

	Sfx.play_at("explosion", pos, 1.6)


func _blast_material(color: Color, emission: Color, energy: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.emission_enabled = energy > 0.0
	if energy > 0.0:
		mat.emission = emission
		mat.emission_energy_multiplier = energy
	return mat


## 被子弹/爆炸打掉耐久同样起爆：表格要求"可被破坏"，而地雷被破坏的表现就是炸。
func take_damage(amount: float) -> bool:
	# 客户端镜像不结算：本地子弹不能替主机决定引爆。
	if visual_only:
		return false
	if amount <= 0.0 or hp <= 0.0:
		return false
	hp = maxf(0.0, hp - amount)
	extra["hp"] = hp
	if hp <= 0.0:
		_detonate()
	else:
		_report_net_state()
	return true


## 联机收到主机广播的"已引爆"：只放特效，不再对本地节点结算 AoE。
func play_net_detonation() -> void:
	var radius := float(GearDefs.def(def_id).get("blast_radius", 6.0))
	_spawn_blast_effect(radius)
	hp = 0.0
	_destroy()


## 联机状态回写：主机把"剪到底"当作拆雷处理，不走引爆；
## 客户端的 detonated 分支由 play_net_detonation 负责。
func apply_net_state(new_hp: float, new_armed: bool, cut_progress: float, detonated: bool,
		power := -1.0) -> void:
	var was_alive := is_alive()
	super.apply_net_state(new_hp, new_armed, cut_progress, detonated, power)
	if not was_alive or not is_alive():
		return
	if not detonated and cut_progress >= 1.0:
		# 断线钳剪到底：拆掉而不是引爆，主机端只让地雷失效。
		hp = 0.0
		_destroy()


func _blocked(from: Vector3, to: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(from, to, GearDefs.COLLISION_LAYER)
	query.exclude = [get_rid()]
	var hit := space.intersect_ray(query)
	return not hit.is_empty()


func _on_destroyed() -> void:
	extra["detonated"] = true


# ================================================================ 断线钳拆雷

## 地雷可以被断线钳拆掉（2026-12 玩法要求）：比铁丝网一节慢得多，
## 且拆到一半松手进度清零——排雷要一次按住到底。
func can_cut() -> bool:
	return is_alive()


func apply_cut(delta: float) -> bool:
	if not is_alive():
		return true
	var total := GearDefs.cut_time(def_id)
	if total <= 0.0:
		return false
	_cut_accum += delta
	extra["cut_progress"] = clampf(_cut_accum / total, 0.0, 1.0)
	if _cut_accum < total:
		return false
	hp = 0.0
	_destroy()
	_report_net_state()
	return true
