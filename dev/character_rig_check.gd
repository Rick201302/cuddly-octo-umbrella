extends Node

## 13 骨蒙皮人形与持枪 IK 自检（只读运行时状态，不写存档，不启动主场景）。
## 用法: godot --headless --path . res://dev/character_rig_check.tscn
## 最后一行固定是 "RIG_CHECK: 结果 失败=N 检查=N"。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")
const CharacterMaterialsScript := preload("res://scripts/ai/character_materials.gd")
const HumanoidMotionScript := preload("res://scripts/ai/humanoid_motion.gd")
const ARM_NAMES := ["upper_arm_l", "forearm_l", "hand_l", "upper_arm_r", "forearm_r", "hand_r"]

var failures := 0
var checks := 0


func _check(ok: bool, text: String) -> void:
	checks += 1
	print("RIG_CHECK: %s %s" % ["OK" if ok else "FAIL", text])
	if not ok:
		failures += 1
		push_error("RIG_CHECK: " + text)


func _ready() -> void:
	await _run()
	print("RIG_CHECK: 结果 失败=%d 检查=%d" % [failures, checks])
	get_tree().quit(0 if failures == 0 else 1)


func _run() -> void:
	await _test_skinned_agent()
	await _test_player_visual()
	_test_character_materials()
	_test_procedural_fallback()
	_test_nan_velocity_robustness()


func _new_agent(holder: Node3D, type_def: Dictionary) -> Dictionary:
	var agent = EnemyAgentScript.new()
	agent.kind = String(type_def.get("kind", "rifleman"))
	agent.faction_id = "bandit"
	agent.is_commander = false
	agent.duty = str(type_def.get("role", ""))
	var refs: Dictionary = agent.build_proxy_visual(holder, type_def)
	refs["agent"] = agent
	return refs


func _rel_to(root: Node3D, node: Node3D) -> Transform3D:
	var xf := Transform3D.IDENTITY
	var cur: Node3D = node
	while cur != null and cur != root:
		xf = cur.transform * xf
		cur = cur.get_parent() as Node3D
	return xf


func _marker_in_skeleton(rig, upper: Node3D, gun: Node3D, marker_name: String) -> Transform3D:
	var spine_xf: Transform3D = rig.skeleton.get_bone_global_pose(int(rig._idx["spine"]))
	var marker := gun.find_child(marker_name, true, false) as Node3D
	if marker == null:
		return Transform3D(Basis(), Vector3(999.0, 999.0, 999.0))
	return spine_xf * upper.transform * gun.transform * _rel_to(gun, marker)


func _palm_in_skeleton(rig, side: String) -> Transform3D:
	var hand_idx: int = int(rig._idx["hand_" + side])
	var hand_xf: Transform3D = rig.skeleton.get_bone_global_pose(hand_idx)
	return hand_xf * Transform3D(Basis(), rig._arm_palm_local[side])


func _pose_errors(rig, upper: Node3D, gun: Node3D) -> Dictionary:
	var out := {}
	for side in ["r", "l"]:
		var mname := "GripRear" if side == "r" else "GripFront"
		var marker_xf := _marker_in_skeleton(rig, upper, gun, mname)
		var target := marker_xf
		if side == "l" and float(rig.arm_support_slide) > 0.0:
			var spine_xf: Transform3D = rig.skeleton.get_bone_global_pose(int(rig._idx["spine"]))
			var axis := (spine_xf.basis * upper.transform.basis * gun.transform.basis * Vector3.BACK).normalized()
			target = Transform3D(marker_xf.basis, marker_xf.origin + axis * float(rig.arm_support_slide))
		var palm := _palm_in_skeleton(rig, side)
		out["err_" + side] = palm.origin.distance_to(target.origin)
		out["err_marker_" + side] = palm.origin.distance_to(marker_xf.origin)
		out["palm_" + side] = palm.origin
		out["elbow_" + side] = rig.skeleton.get_bone_global_pose(int(rig._idx["forearm_" + side])).origin
	return out


func _assert_alignment(rig, upper: Node3D, gun: Node3D, label: String, max_err: float = 0.001) -> void:
	var e: Dictionary = _pose_errors(rig, upper, gun)
	var worst := maxf(float(e["err_r"]), float(e["err_l"]))
	_check(worst <= max_err, "%s 双掌中心贴握点 err_r=%.5f err_l=%.5f (<=%.3f)" % [label, e["err_r"], e["err_l"], max_err])
	_check(float(rig.arm_ik_reach_shortfall) <= 0.003, "%s 双腕未被臂长极限拉离握点 shortfall=%.5f" % [label, rig.arm_ik_reach_shortfall])
	_check(float(e["err_marker_r"]) <= max_err, "%s 右掌仍对齐 GripRear Marker" % label)
	var slide := float(rig.arm_support_slide)
	_check(slide <= float(rig.SUPPORT_SLIDE_MAX) + 0.0001 and absf(float(e["err_marker_l"]) - slide) <= max_err + 0.0005,
		"%s 左支撑手沿护木回收 %.4f m，腕心不悬空（原 Marker 距离=%.4f）" % [label, slide, e["err_marker_l"]])


func _test_skinned_agent() -> void:
	var holder := Node3D.new()
	holder.name = "RigAgentHost"
	add_child(holder)
	var type_def: Dictionary = FactionsScript.apply_modifiers("bandit", EnemyTypesScript.by_kind("rifleman"))
	var refs: Dictionary = _new_agent(holder, type_def)
	var agent = refs["agent"]
	var rig = refs["rig"]
	var gun: Node3D = refs["gun"] as Node3D
	var skeleton: Skeleton3D = rig.skeleton if rig != null else null
	_check(skeleton != null, "EnemyAgent.build_proxy_visual 建出 Skeleton3D")
	if skeleton == null:
		return
	_check(bool(agent._skinned_arms), "默认兵体走 13 骨蒙皮手臂路径")
	_check(skeleton.get_bone_count() == 13, "骨架恰好 13 骨（实际 %d）" % skeleton.get_bone_count())
	var missing := []
	for bone_name in ARM_NAMES:
		if skeleton.find_bone(bone_name) < 0:
			missing.append(bone_name)
	_check(missing.is_empty(), "六根手臂骨齐全 %s" % str(missing))
	var upper := holder.find_child("UpperBody", true, false) as Node3D
	var soldier := holder.find_child("SoldierMesh", true, false) as MeshInstance3D
	_check(soldier != null and soldier.skin != null, "SoldierMesh 带非空 Skin")
	if soldier != null and soldier.skin != null:
		_check(soldier.skin.get_bind_count() >= 13, "Skin bind >= 13（%d）" % soldier.skin.get_bind_count())
		_check(soldier.get_parent() == skeleton, "SoldierMesh 直接挂在 Skeleton3D 下")
		var hand_bound := false
		for bi in soldier.skin.get_bind_count():
			if String(soldier.skin.get_bind_name(bi)) == "hand_r" \
					or soldier.skin.get_bind_bone(bi) == skeleton.find_bone("hand_r"):
				hand_bound = true
		_check(hand_bound, "Skin 的 bind 含 hand_r（骨骼旋转能变形腕部顶点）")
		var override_count := 0
		for si in soldier.mesh.get_surface_count():
			if soldier.get_surface_override_material(si) != null:
				override_count += 1
		_check(override_count == 5, "SoldierMesh 的 5 个 Mat* 表面都由运行时材质覆盖（%d）" % override_count)
	_check(agent._arm_joints.is_empty(), "旧静态臂关节表为空（_arm_joints 未生成）")
	var old_arm: Mesh = agent._soldier_arms_meshes.get("UpperArm", null)
	var duplicate_arm := 0
	if old_arm != null:
		for mi in holder.find_children("*", "MeshInstance3D", true, false):
			if mi is MeshInstance3D and (mi as MeshInstance3D).mesh == old_arm:
				duplicate_arm += 1
	_check(duplicate_arm == 0, "新蒙皮路径无旧 UpperArm 静态网格重复（%d）" % duplicate_arm)
	_check(gun != null and gun.get_parent() == upper, "枪仍是 UpperBody 的唯一 Gun 子节点")
	if gun == null or upper == null:
		return
	var marker_r := gun.find_child("GripRear", true, false)
	var marker_l := gun.find_child("GripFront", true, false)
	_check(marker_r != null and marker_l != null, "枪模型有 GripRear/GripFront Marker")
	_check(bool(rig.arm_ik_ready), "建完即可用 arm_ik_ready=true")
	_assert_alignment(rig, upper, gun, "初建站姿")
	print("RIG_CHECK: 初建 肘R=%s 肘L=%s" % [str(_pose_errors(rig, upper, gun)["elbow_r"]), str(_pose_errors(rig, upper, gun)["elbow_l"])])
	var rest_hand_r: Vector3 = skeleton.get_bone_global_pose(skeleton.find_bone("hand_r")).origin

	# 1) 等一帧，验证 BoneAttachment/蒙皮骨骼世界矩阵与刚写的 pose 同步，握点不漂。
	await get_tree().process_frame
	var mnode := gun.find_child("GripRear", true, false) as Node3D
	if mnode != null:
		var got_world: Vector3 = mnode.global_transform.origin
		var want_world: Vector3 = (skeleton.global_transform * _marker_in_skeleton(rig, upper, gun, "GripRear")).origin
		_check(got_world.distance_to(want_world) <= 0.002, "主循环后 GripRear 世界坐标与骨架一致（%s ~ %s）" % [str(got_world), str(want_world)])
	_assert_alignment(rig, upper, gun, "主循环一帧后")

	# 2) 躯干旋转 + 换弹下沉：枪随 spine 走，双腕应重解而不是停在上一个姿势。
	rig.set_spine(0.12, 0.16, 0.22)
	rig.set_reload_pose(0.65)
	_check(skeleton.get_bone_global_pose(skeleton.find_bone("hand_r")).origin.distance_to(rest_hand_r) > 0.01, "躯干/换弹后 hand_r 骨位置随姿态改变")
	_assert_alignment(rig, upper, gun, "躯干转向+换弹")
	rig.set_reload_pose(0.0)
	rig.set_spine(0.0, 0.0, 0.0)

	# 3) 抬枪：枪绕自身 X 上抬 20°，Marker 变目标，双腕继续贴握把。
	var gun_rest := gun.transform
	gun.transform = Transform3D(Basis(Vector3.RIGHT, -0.35) * gun_rest.basis, gun_rest.origin)
	rig.solve_weapon_arms()
	_assert_alignment(rig, upper, gun, "抬枪 20 度")
	var raised_hand_r: Vector3 = skeleton.get_bone_global_pose(skeleton.find_bone("hand_r")).origin
	_check(raised_hand_r.distance_to(rest_hand_r) > 0.01, "抬枪后 hand_r 握点随枪移动（%.4f m）" % raised_hand_r.distance_to(rest_hand_r))
	# 4) 行走/奔跑：Agent 未入树（只做建模探针），直接喂与 _update_walk_animation 相同的
	# motion.update/apply_to 输入，避免读 global_basis 触发 !is_inside_tree 错误。
	agent.velocity = Vector3(0.0, 0.0, -3.2)
	for i in 24:
		agent.motion.update(1.0 / 60.0, agent.velocity, Vector3(0.0, 0.0, -1.0),
			float(agent._crouch), 0.0, false, 0.0, false)
		agent.motion.apply_to(rig)
		rig.solve_weapon_arms()
	_assert_alignment(rig, upper, gun, "行走动画 24 帧（抬枪姿态）")
	# 5) 蹲伏 + 前倾 + 换弹。
	rig.set_crouch(0.852)
	rig.set_spine(-0.16, 0.10, 0.08)
	rig.set_reload_pose(0.5)
	_assert_alignment(rig, upper, gun, "蹲伏前倾")
	rig.set_reload_pose(0.0)
	rig.set_spine(0.0, 0.0, 0.0)
	rig.set_crouch(0.0)
	gun.transform = gun_rest
	rig.solve_weapon_arms()
	_assert_alignment(rig, upper, gun, "恢复站姿")

	# 6) 倒地：脊柱大幅改向，不应报错；若臂长够不到可记录 shortfall，但仍须是有效握持或明确受限。
	rig.set_death_collapse(0.6)
	var death_e: Dictionary = _pose_errors(rig, upper, gun)
	var death_err := maxf(float(death_e["err_r"]), float(death_e["err_l"]))
	print("RIG_CHECK: 倒地 0.6 err=%.5f shortfall=%.5f" % [death_err, rig.arm_ik_reach_shortfall])
	_check(death_err < 0.25, "倒地姿态仍给出有效手臂姿态（err=%.4f）" % death_err)
	rig.set_death_collapse(0.0)
	rig.solve_weapon_arms()

	# 7) 实际换枪：WorldWeapon.replace_gun 换掉 Gun，IK 不缓存旧枪。
	var other_id := WorldWeaponScript.weapon_id_for_kind("sniper")
	var new_gun := WorldWeaponScript.replace_gun(upper, gun, other_id, "", 0.58)
	_check(new_gun != null and new_gun.name == "Gun", "WorldWeapon.replace_gun 换成 %s" % other_id)
	if new_gun != null:
		gun = new_gun
		rig.solve_weapon_arms()
		_check(gun.find_child("GripRear", true, false) != null and gun.find_child("GripFront", true, false) != null, "新枪自带 GripRear/GripFront")
		_assert_alignment(rig, upper, gun, "换枪后")
	# 保留给换枪的旧引用不 free（agent 未入树）；场景随 holder 退出时释放。
	holder.queue_free()
	agent.free()
	await get_tree().process_frame


func _test_player_visual() -> void:
	var host := Node3D.new()
	host.name = "RigPvHost"
	add_child(host)
	var pv = PlayerVisualScript.new()
	host.add_child(pv)
	pv.build({"team": "blue", "faction": "player", "kind": "player", "armor_level": 2})
	_check(pv.skeleton is Skeleton3D and pv.skeleton.get_bone_count() == 13, "PlayerVisual 的玩家也是 13 骨蒙皮（%d）" % (pv.skeleton.get_bone_count() if pv.skeleton is Skeleton3D else -1))
	var soldier := pv.find_child("SoldierMesh", true, false) as MeshInstance3D
	_check(soldier != null and soldier.skin != null, "PlayerVisual SoldierMesh 有非空 Skin")
	if pv.rig != null and pv.skeleton is Skeleton3D:
		var arm_indices: Array[int] = []
		for bname in ["upper_arm_l", "upper_arm_r"]:
			arm_indices.append(pv.skeleton.find_bone(bname))
		pv.set_first_person(true)
		var shown_arms := 0
		for bi in arm_indices:
			if pv.skeleton.get_bone_pose_scale(bi).x > 0.01:
				shown_arms += 1
		_check(shown_arms == 0, "第一人称把两条蒙皮手臂骨缩成点（可见 %d）" % shown_arms)
		pv.set_first_person(false)
		var restored_arms := 0
		for bi in arm_indices:
			if is_equal_approx(pv.skeleton.get_bone_pose_scale(bi).x, 1.0):
				restored_arms += 1
		_check(restored_arms == 2, "第三人称恢复两条蒙皮手臂骨 scale=1（%d/2）" % restored_arms)
	host.queue_free()
	await get_tree().process_frame


func _test_character_materials() -> void:
	var cloth := CharacterMaterialsScript.cloth_normal()
	_check(cloth is ImageTexture and cloth.get_width() == 64 and cloth.get_height() == 64,
		"布料织纹法线是运行时生成的 64×64 ImageTexture")
	var img: Image = cloth.get_image()
	var distinct := {}
	for y in range(1, 64, 5):
		for x in range(1, 64, 5):
			distinct[img.get_pixel(x, y).to_html(false)] = true
	_check(distinct.size() >= 12, "运行时布料法线含经纬交替起伏（采样色值 %d 种）" % distinct.size())
	var uniform_mat: StandardMaterial3D = CharacterMaterialsScript.uniform(Color(0.22, 0.25, 0.20), true)
	_check(uniform_mat.albedo_texture != null and uniform_mat.normal_texture == cloth,
		"制服材质带运行时迷彩 albedo 与织纹法线，不依赖 GLB 烘焙图")
	_check(uniform_mat.uv1_triplanar and uniform_mat.vertex_color_use_as_albedo,
		"制服材质启用三平面织纹与顶点 AO 通道")
	_check(CharacterMaterialsScript.uniform(Color(0.22, 0.25, 0.20), true) == uniform_mat,
		"制服材质仍走 CharacterMaterials 缓存（重复调用同一实例）")


func _test_procedural_fallback() -> void:
	var holder := Node3D.new()
	holder.name = "RigLegacyHost"
	add_child(holder)
	var type_def: Dictionary = EnemyTypesScript.by_kind("rifleman").duplicate(true)
	type_def["procedural_body"] = true
	var refs: Dictionary = _new_agent(holder, type_def)
	var agent = refs["agent"]
	var rig = refs["rig"]
	_check(not bool(agent._skinned_arms), "procedural_body=true 回退旧路径（_skinned_arms=false）")
	_check(rig != null and rig.skeleton != null and rig.skeleton.get_bone_count() == 7, "旧路径仍只有 7 骨（%d）" % (rig.skeleton.get_bone_count() if rig != null and rig.skeleton != null else -1))
	_check(refs.get("gun") != null, "旧路径也有枪")
	holder.queue_free()
	agent.free()


## 回归：物理过渡态可能瞬时给出 NaN/INF 的速度/朝向。motion 弹簧是积分器，
## 旧版会把 NaN 积进状态永久中毒，逐帧污染整副骨架并刷屏几十万行（生涯 slot10
## 实测 335862 行告警、career_live FAIL）。这里连续喂 NaN 输入，断言每帧全部
## 13 骨的全局 pose 仍有限，且恢复正常输入后握姿重新对齐——证明 NaN 被挡在弹簧外。
func _test_nan_velocity_robustness() -> void:
	var holder := Node3D.new()
	holder.name = "RigNanHost"
	add_child(holder)
	var type_def: Dictionary = FactionsScript.apply_modifiers("bandit", EnemyTypesScript.by_kind("rifleman"))
	var refs: Dictionary = _new_agent(holder, type_def)
	var agent = refs["agent"]
	var rig = refs["rig"]
	var gun: Node3D = refs["gun"] as Node3D
	var upper := holder.find_child("UpperBody", true, false) as Node3D
	var skeleton: Skeleton3D = rig.skeleton if rig != null else null
	if skeleton == null or gun == null or upper == null:
		_check(false, "NaN 回归：蒙皮 agent 建骨架/枪/上半身")
		return
	var motion = HumanoidMotionScript.new()
	var nan := Vector3(NAN, NAN, NAN)
	var all_finite := true
	var worst_frame := -1
	for f in 40:
		# 速度/朝向全 NaN，叠加换弹权重——正是生涯 boss 战触发中毒的过渡态。
		motion.update(1.0 / 60.0, nan, nan, 0.3, 0.2, false, 0.7, false)
		motion.apply_to(rig)
		for bi in skeleton.get_bone_count():
			var xf: Transform3D = skeleton.get_bone_global_pose(bi)
			if not xf.origin.is_finite() or not xf.basis.x.is_finite() \
					or not xf.basis.y.is_finite() or not xf.basis.z.is_finite():
				all_finite = false
				worst_frame = f
	_check(all_finite, "连续 40 帧 NaN 速度/朝向+换弹，13 骨全局 pose 始终有限（首个中毒帧=%d）" % worst_frame)
	# 恢复正常输入：弹簧未被毒化，握姿应重新精确对齐握点。
	for f in 30:
		motion.update(1.0 / 60.0, Vector3(0.0, 0.0, -2.0), Vector3(0.0, 0.0, -1.0), 0.0, 0.0, false, 0.0, false)
		motion.apply_to(rig)
	_assert_alignment(rig, upper, gun, "NaN 冲击后恢复正常输入")
	holder.queue_free()
	agent.free()
