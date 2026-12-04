extends Node

## 热像棱镜"有时不显示敌人"探针：反复开镜/关镜、移动敌人部件、给敌人新增部件，
## 检查镜片相机看到的热源副本是否始终存在、跟得上本体、关镜后是否清理干净。
## 用法: godot --path . --resolution 1280x720 res://dev/thermal_probe.tscn

const ROUNDS := 12

var _fails: Dictionary = {}
var _dbg_count := 0
var _dbg_off := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(1.5).timeout

	var player = main.get_node_or_null("Player")
	var hud = main.get_node_or_null("HUD")
	if player == null or hud == null:
		push_error("THPROBE: 场景缺 Player 或 HUD")
		get_tree().quit(1)
		return
	var squad = main.get_node_or_null("Squad")
	if squad != null:
		for e in squad.enemies:
			e.set_physics_process(false)
	player._pitch = 0.0
	player.rotation.y = 0.0
	player.weapon.switch_to(0)
	await get_tree().create_timer(0.4).timeout
	var wid: String = player.weapon.def.id

	var foes: Array = []
	if squad != null:
		for i in min(3, squad.enemies.size()):
			var foe = squad.enemies[i]
			foes.append(foe)
			foe.global_position = player.global_position 					+ -player.global_basis.z * (22.0 + 4.0 * float(i)) 					+ player.global_basis.x * (1.2 * float(i)) 					+ Vector3(0.0, 0.1, 0.0)
			foe.rotation.y = player.rotation.y + PI
	if foes.is_empty():
		push_error("THPROBE: 场景里没有敌人")
		get_tree().quit(1)
		return
	await get_tree().create_timer(0.3).timeout

	if not GameState.force_attachment(wid, "optic", "prism_thermal"):
		push_error("THPROBE: 热像棱镜装不上")
		get_tree().quit(1)
		return
	player.weapon.refresh_optic()
	await get_tree().create_timer(0.6).timeout

	for round in ROUNDS:
		Input.action_press("aim")
		await get_tree().create_timer(1.2).timeout
		if not player.weapon.is_scoped():
			_bump("开镜失败")
		_check_cams(player, hud)
		if round == 0:
			_diag(player, hud, foes)
		for foe in foes:
			_check_clones(foe)
		# 模拟动画/换装：挪一个部件的局部位置，白热副本必须跟着走。
		var victim: MeshInstance3D = _pick_mesh(foes[round % foes.size()])
		if victim != null and is_instance_valid(victim):
			var old_pos: Vector3 = victim.position
			victim.position = old_pos + Vector3(0.0, 0.25, 0.0)
			await get_tree().create_timer(0.12).timeout
			_check_clones(foes[round % foes.size()])
			victim.position = old_pos
		# 模拟换装：给敌人补一块新网格，补扫之后必须被热像化。
		if round % 3 == 0:
			await _check_new_part(foes[round % foes.size()])
		Input.action_release("aim")
		await get_tree().create_timer(0.5).timeout
		_check_clean(foes)

	var total := 0
	for k in _fails:
		print("THPROBE: %s ×%d" % [k, _fails[k]])
		total += int(_fails[k])
	print("THPROBE: 完成，轮次=%d 异常=%d" % [ROUNDS, total])
	get_tree().quit(0 if total == 0 else 1)


func _diag(player: Player, hud: Node, foes: Array) -> void:
	var group: Array = get_tree().get_nodes_in_group("enemies")
	print("THPROBE: 组内敌人=%d 记录数=%d thermal_view=%s scope_thermal_ok=%s" % [
		group.size(), int(hud._thermal_restore.size()), str(hud._thermal_applied),
		str(Optics.is_thermal(player.weapon.current_optic()))])
	var body: Array = []
	var hot: Array = []
	_gather_body(foes[0], body)
	_gather_hot(foes[0], hot)
	print("THPROBE: foes[0] 网格=%d 副本=%d" % [body.size(), hot.size()])
	if body.size() > 0:
		var m0: MeshInstance3D = body[0]
		print("THPROBE: 首网格 layers=%d 父=%s 父类型=%s" % [
			m0.layers, str(m0.get_parent().name), m0.get_parent().get_class()])
		var hit := 0
		var same_mesh := 0
		var same_parent := 0
		for h in hot:
			if h.mesh == m0.mesh:
				same_mesh += 1
			if h.get_parent() == m0.get_parent():
				same_parent += 1
			if h.mesh == m0.mesh and h.get_parent() == m0.get_parent():
				hit += 1
		print("THPROBE: 同 mesh=%d 同父=%d 同时满足=%d 副本名=%s" % [
			same_mesh, same_parent, hit, str(hot[0].name) if hot.size() > 0 else "-"])


func _bump(key: String) -> void:
	_fails[key] = int(_fails.get(key, 0)) + 1


func _check_cams(player: Player, hud: Node) -> void:
	var main_cam: Camera3D = player.camera
	var sc: Camera3D = player.weapon._scope_camera
	if main_cam != null:
		if (main_cam.cull_mask & hud.ENEMY_LAYER) == 0:
			_bump("主相机看不到敌人本体")
		if (main_cam.cull_mask & hud.HOT_LAYER) != 0:
			_bump("主相机渲染到品红副本（敌人变紫）")
	if sc != null:
		if (sc.cull_mask & hud.HOT_LAYER) == 0:
			_bump("镜片相机看不到热源副本")
		if (sc.cull_mask & hud.ENEMY_LAYER) != 0:
			_bump("镜片相机同时渲染敌人本体")


## 每个敌人网格都必须有一个同父、同 mesh 的白热副本，且世界位置与本体一致。
func _check_clones(foe: Node) -> void:
	var body: Array = []
	var hot: Array = []
	_gather_body(foe, body)
	_gather_hot(foe, hot)
	var miss := 0
	for mesh in body:
		# 按 HUD 写在网格上的 meta 精确取副本：同一父下常有多个网格共用同一 mesh 资源
		# （左右手、弹匣、护甲板），按"同 mesh 同父"匹配会串到别人的副本上。
		var found: MeshInstance3D = null
		var linked: Variant = null
		if mesh.has_meta("thermal_clone"):
			linked = mesh.get_meta("thermal_clone")
		if is_instance_valid(linked):
			found = linked as MeshInstance3D
		if found == null:
			miss += 1
			_bump("敌人网格没有白热副本")
		elif found.global_position.distance_to(mesh.global_position) > 0.05:
			if _dbg_off < 4:
				_dbg_off += 1
				print("THPROBE-DBG5: mesh=%s diff=%.3f m=%s c=%s layers=%d/%d" % [
					str(mesh.name),
					found.global_position.distance_to(mesh.global_position),
					str(mesh.global_position), str(found.global_position),
					mesh.layers, found.layers])
			_bump("白热副本没有跟随本体")
	if _dbg_count < 20:
		_dbg_count += 1
		print("THPROBE-DBG3: foe=%s body=%d hot=%d miss=%d" % [
			str(foe.name), body.size(), hot.size(), miss])
		if hot.is_empty():
			var main: Node = null
			for c in get_children():
				if c.has_node("HUD"):
					main = c
					break
			var hud = main.get_node_or_null("HUD") if main != null else null
			if hud != null:
				var n: int = int(hud._thermal_restore.size())
				var sample := "无"
				for id in hud._thermal_restore:
					var rec: Dictionary = hud._thermal_restore[id]
					var cl = rec.get("clone")
					var me = rec.get("mesh")
					sample = "clone=%s valid=%s queued=%s | mesh=%s valid=%s" % [
						str(cl), str(is_instance_valid(cl)),
						str(cl.is_queued_for_deletion()) if is_instance_valid(cl) else "-",
						str(me), str(is_instance_valid(me))]
					break
				print("THPROBE-DBG4: 记录=%d applied=%s 样本: %s" % [
					n, str(hud._thermal_applied), sample])


func _check_clean(foes: Array) -> void:
	for foe in foes:
		var hot: Array = []
		_gather_hot(foe, hot)
		if not hot.is_empty():
			_bump("关镜后白热副本残留")
		var body: Array = []
		_gather_body(foe, body)
		for mesh in body:
			if mesh.layers == 16:
				_bump("关镜后敌人本体层没还原")


func _check_new_part(foe: Node) -> void:
	var probe := MeshInstance3D.new()
	probe.name = "ProbePart"
	var bm := BoxMesh.new()
	bm.size = Vector3(0.12, 0.12, 0.12)
	probe.mesh = bm
	var host: Node3D = foe as Node3D
	host.add_child(probe)
	probe.position = Vector3(0.0, 1.2, 0.0)
	await get_tree().create_timer(0.35).timeout
	var hot: Array = []
	_gather_hot(foe, hot)
	var found := false
	for h in hot:
		if h.mesh == bm:
			found = true
			break
	if not found:
		_bump("新增部件没有被热像化（补扫太慢）")
	probe.queue_free()
	await get_tree().create_timer(0.05).timeout


func _pick_mesh(foe: Node) -> MeshInstance3D:
	var body: Array = []
	_gather_body(foe, body)
	if body.is_empty():
		return null
	return body[0]


func _gather_body(node: Node, out: Array) -> void:
	if node is MeshInstance3D:
		var mesh := node as MeshInstance3D
		if mesh.name == "ScopeView":
			return
		if mesh.layers != 8 and not _is_hot_mat(mesh):
			out.append(mesh)
	for child in node.get_children():
		_gather_body(child, out)


func _gather_hot(node: Node, out: Array) -> void:
	if node is MeshInstance3D and (node as MeshInstance3D).layers == 8:
		out.append(node)
	for child in node.get_children():
		_gather_hot(child, out)


func _is_hot_mat(mesh: MeshInstance3D) -> bool:
	var mat := mesh.material_override
	if mat == null:
		return false
	var std := mat as StandardMaterial3D
	if std == null:
		return false
	return std.albedo_color.is_equal_approx(Color(0.5, 0.0, 0.5))
