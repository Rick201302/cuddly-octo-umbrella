extends Node

## 玩家蒙皮身体 / 联机外观自检。
## 覆盖：骨架存在、层掩码、装备层（头盔/胸挂/背包/插板）挂在骨上、
## 第一人称隐藏上半身、RemotePlayer 应用外观包、缺字段回退默认、整身尸体刚体。

const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const RemotePlayerScript := preload("res://scripts/net/remote_player.gd")

var failures := 0


func _check(ok: bool, text: String) -> void:
	print("PVIS: %s %s" % ["OK" if ok else "失败", text])
	if not ok:
		failures += 1
		push_error("PVIS: " + text)


func _ready() -> void:
	_test_player_visual()
	_test_remote_look()
	print("PVIS: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _test_player_visual() -> void:
	var host := Node3D.new()
	host.name = "PvisHost"
	add_child(host)
	var pv = PlayerVisualScript.new()
	pv.name = "PlayerVisual"
	host.add_child(pv)
	pv.build({
		"team": "blue",
		"faction": "player",
		"kind": "player",
		"armor_level": 2,
		"helmet_level": 2,
		"armor_parts": ["chest", "back", "thighs", "knees"],
		"helmet_parts": ["face", "ears"],
		"rig_id": "rig_light",
		"backpack": "backpack_small",
	})

	_check(pv.skeleton is Skeleton3D, "玩家身体有 Skeleton3D")
	if pv.skeleton is Skeleton3D:
		_check(pv.skeleton.get_bone_count() >= 7,
			"骨架至少 7 根核心骨（实际 %d）" % pv.skeleton.get_bone_count())
		_check(pv.skeleton.find_bone("head") >= 0, "骨架里有 head 骨")
	var meshes: Array = pv.find_children("*", "MeshInstance3D", true, false)
	_check(meshes.size() > 0, "身体有蒙皮/装备网格（%d 个）" % meshes.size())

	_check(pv.gear_node("helmet") != null, "helmet_level=2 生成头盔")
	_check(pv.gear_node("rig") != null, "rig_id 非空生成胸挂")
	_check(pv.gear_node("backpack") != null, "backpack 非空生成背包")
	_check(pv.gear_node("plates") != null, "armor_parts 生成插板")
	# 头盔挂在 head 挂点下，挂点再挂在 head 骨上：沿父链找 BoneAttachment3D。
	var bone_attach: BoneAttachment3D = null
	var walk: Node = pv.gear_node("helmet")
	while walk != null:
		if walk is BoneAttachment3D:
			bone_attach = walk as BoneAttachment3D
			break
		walk = walk.get_parent()
	_check(bone_attach != null and bone_attach.bone_name == "head",
		"头盔挂在 head 骨上（跟着骨架动）")
	var attaches: int = pv.skeleton.find_children("*", "BoneAttachment3D", true, false).size()
	_check(attaches >= 4, "腿甲挂到骨骼上（BoneAttachment3D = %d）" % attaches)

	# 层掩码：本地第一人称身体留在层 1，倍镜 SubViewport 只拍层 2。
	pv.set_layers(3)
	var wrong := 0
	for m in pv.find_children("*", "MeshInstance3D", true, false):
		if (m as MeshInstance3D).layers != 3:
			wrong += 1
	_check(wrong == 0, "set_layers 覆盖全部网格（错 %d 个）" % wrong)
	pv.set_layers(1)
	_check((meshes[0] as MeshInstance3D).layers == 1, "本地身体回到层 1")

	# 第一人称：上半身隐藏 + 头骨缩小，镜头不会钻进头/盔。
	pv.set_first_person(true)
	_check(pv.upper != null and not pv.upper.visible, "第一人称隐藏上半身（手臂/枪/胸挂）")
	_check(pv.head != null and not pv.head.visible, "第一人称隐藏头挂点（头盔不留原地穿帮）")
	var head_bone: int = pv.skeleton.find_bone("head")
	_check(pv.skeleton.get_bone_pose_scale(head_bone).x < 0.1,
		"第一人称头骨缩到 %0.2f" % pv.skeleton.get_bone_pose_scale(head_bone).x)
	pv.set_first_person(false)
	_check(pv.upper != null and pv.upper.visible, "第三人称恢复上半身")
	_check(pv.head != null and pv.head.visible, "第三人称恢复头挂点")
	_check(is_equal_approx(pv.skeleton.get_bone_pose_scale(head_bone).x, 1.0),
		"第三人称头骨恢复 1.0")

	# 缺装备：默认外观包不该长出盔/胸挂/背包。
	var bare = PlayerVisualScript.new()
	bare.name = "BareVisual"
	host.add_child(bare)
	bare.build(PlayerVisualScript.default_cfg())
	_check(bare.gear_node("helmet") == null, "无头盔装备时不生成头盔")
	_check(bare.gear_node("rig") == null, "无胸挂装备时不生成胸挂")
	_check(bare.gear_node("backpack") == null, "无背包装备时不生成背包")
	_check(bare.skeleton is Skeleton3D, "默认外观也有 Skeleton3D")

	# 蒙皮尸体：整身刚体降级（不能变碎块乱飞）。
	var corpse: RigidBody3D = bare.spawn_whole_body_ragdoll(host, Vector3.BACK, 1.0)
	_check(corpse is RigidBody3D, "蒙皮尸体降级为整身刚体")
	if corpse is RigidBody3D:
		_check(corpse.collision_layer == 8, "尸体刚体在 layer 8")
		_check(is_equal_approx(corpse.mass, 70.0), "尸体刚体质量 70")
		_check(bare.get_parent() == corpse, "整具蒙皮挂进刚体，没有拆碎块")


func _test_remote_look() -> void:
	var rp = RemotePlayerScript.new()
	rp.name = "PvisRemote"
	add_child(rp)
	rp.apply_state(Vector3(2.0, 0.0, 0.0), 1.0, 100.0, false, "", 0.0, 0.0, false, {}, "", {
		"team": "red",
		"faction": "taliban",
		"kind": "rifleman",
		"armor_level": 3,
		"helmet_level": 3,
		"armor_parts": ["chest", "back"],
		"helmet_parts": ["face", "jaw"],
		"rig_id": "rig_heavy",
		"backpack": "backpack_large",
	})
	var pv = rp._pvis
	_check(pv != null and is_instance_valid(pv), "RemotePlayer 收到外观包后建出蒙皮身体")
	if pv != null and is_instance_valid(pv):
		var cfg: Dictionary = pv.cfg()
		_check(cfg["faction"] == "taliban", "RemotePlayer 应用派系（%s）" % cfg["faction"])
		_check(cfg["team"] == "red", "RemotePlayer 应用队伍（%s）" % cfg["team"])
		_check(pv.skeleton is Skeleton3D, "RemotePlayer 身体有 Skeleton3D")
		_check(pv.gear_node("helmet") != null, "RemotePlayer 应用头盔")
		_check(pv.gear_node("rig") != null, "RemotePlayer 应用胸挂")
		_check(pv.gear_node("backpack") != null, "RemotePlayer 应用背包")
		var wrong := 0
		for m in rp._visual.find_children("*", "MeshInstance3D", true, false):
			if (m as MeshInstance3D).layers != 1:
				wrong += 1
		_check(wrong == 0, "RemotePlayer 网格都在层 1（错 %d 个）" % wrong)

	# 缺字段回退：只发 team，其余走默认值（旧客户端兼容）。
	rp.apply_state(Vector3(2.2, 0.0, 0.0), 1.0, 100.0, false, "", 0.0, 0.0, false, {}, "",
		{"team": "red"})
	var fallback = rp._pvis
	_check(fallback != null and is_instance_valid(fallback), "回退后仍有蒙皮身体")
	if fallback != null and is_instance_valid(fallback):
		var cfg2: Dictionary = fallback.cfg()
		_check(int(cfg2["armor_level"]) == 0, "缺 armor_level 回退 0")
		_check(int(cfg2["helmet_level"]) == 0, "缺 helmet_level 回退 0")
		_check(String(cfg2["rig_id"]) == "", "缺 rig_id 回退空")
		_check(String(cfg2["backpack"]) == "", "缺 backpack 回退空")
		_check(int(cfg2["armor_level"]) == 0 and fallback.gear_node("helmet") == null,
			"回退后不生成头盔")
		_check(fallback.gear_node("rig") == null, "回退后不生成胸挂")

	# 完全不发外观包的旧客户端：调用不崩，保持默认外观。
	var old_rp = RemotePlayerScript.new()
	old_rp.name = "PvisOld"
	add_child(old_rp)
	old_rp.apply_state(Vector3(4.0, 0.0, 0.0), 0.0, 100.0, false, "")
	var old_pv = old_rp._pvis
	_check(old_pv != null and is_instance_valid(old_pv), "旧客户端不带外观包也能显示身体")
	if old_pv != null and is_instance_valid(old_pv):
		_check(old_pv.skeleton is Skeleton3D, "旧客户端身体也有 Skeleton3D")
		_check(int(old_pv.cfg()["helmet_level"]) == 0, "旧客户端走默认外观")
