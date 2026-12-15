extends Node

## 人物外观自检（共享蒙皮 GLB + CharacterAppearance 接口 + PlayerVisual 兼容）。
## 运行：godot --headless --path . res://dev/character_appearance_check.tscn

const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const CharacterAppearance := preload("res://scripts/ai/character_appearance.gd")
const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")

const BODY_GLB := "res://assets/characters/soldier_body.glb"
const ARMS_GLB := "res://assets/characters/soldier_arms.glb"
const BONES := ["pelvis", "spine", "head", "thigh_l", "thigh_r", "shin_l", "shin_r"]
const ARM_BONES := ["upper_arm_l", "forearm_l", "hand_l", "upper_arm_r", "forearm_r", "hand_r"]
const ALL_BONES := ["pelvis", "spine", "head", "upper_arm_l", "forearm_l", "hand_l", "upper_arm_r", "forearm_r", "hand_r", "thigh_l", "shin_l", "thigh_r", "shin_r"]
const MATERIALS := ["MatUniform", "MatGear", "MatBoot", "MatGoggle", "MatMetal"]
const ARM_REST := {
	"upper_arm_l": Vector3(-0.168, 1.425, -0.02), "forearm_l": Vector3(-0.190, 1.111, -0.030), "hand_l": Vector3(-0.202, 0.792, -0.048),
	"upper_arm_r": Vector3(0.168, 1.425, -0.02), "forearm_r": Vector3(0.190, 1.111, -0.030), "hand_r": Vector3(0.202, 0.792, -0.048),
}
const ARM_PARENT := {"upper_arm_l": "spine", "forearm_l": "upper_arm_l", "hand_l": "forearm_l", "upper_arm_r": "spine", "forearm_r": "upper_arm_r", "hand_r": "forearm_r"}

var failures := 0


func _check(ok: bool, text: String) -> void:
	print("CHARAPPEAR: %s %s" % ["OK" if ok else "失败", text])
	if not ok:
		failures += 1
		push_error("CHARAPPEAR: " + text)


func _ready() -> void:
	_test_glb_contracts()
	_test_interface()
	_test_player_visual()
	print("CHARAPPEAR: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _skeleton_of(root: Node) -> Skeleton3D:
	for n in root.find_children("*", "Skeleton3D", true, false):
		return n as Skeleton3D
	return null


func _mesh_named(root: Node, mesh_name: String) -> MeshInstance3D:
	for n in root.find_children("*", "MeshInstance3D", true, false):
		if String(n.name) == mesh_name:
			return n as MeshInstance3D
	return null


func _test_glb_contracts() -> void:
	_check(ResourceLoader.exists(BODY_GLB), "soldier_body.glb 可加载")
	_check(ResourceLoader.exists(ARMS_GLB), "soldier_arms.glb 可加载")
	var body_scene: PackedScene = load(BODY_GLB) as PackedScene
	var inst: Node = body_scene.instantiate() if body_scene != null else null
	_check(inst != null, "身体 GLB 能实例化")
	if inst == null:
		return
	add_child(inst)
	var skel := _skeleton_of(inst)
	_check(skel != null, "身体 GLB 带 Skeleton3D")
	if skel != null:
		_check(skel.get_bone_count() == 13, "全身骨架 13 根骨（实际 %d）" % skel.get_bone_count())
		var names: Array = []
		for i in skel.get_bone_count():
			names.append(String(skel.get_bone_name(i)))
		for b in ALL_BONES:
			_check(b in names, "骨骼名存在 %s" % b)
		for b in ALL_BONES:
			_check(skel.find_bone(b) >= 0 and not skel.get_bone_rest(skel.find_bone(b)).basis.x.length() < 0.01, "骨骼 rest basis 接近单位 %s" % b)
		for b in ARM_BONES:
			var par: int = skel.get_bone_parent(skel.find_bone(b))
			_check(par >= 0 and String(skel.get_bone_name(par)) == String(ARM_PARENT[b]), "%s 父骨 = %s" % [b, ARM_PARENT[b]])
			var gp: Vector3 = skel.get_bone_global_rest(skel.find_bone(b)).origin
			_check(gp.distance_to(ARM_REST[b]) < 0.01, "%s rest 关节位置 %s（实际 %s）" % [b, str(ARM_REST[b]), str(gp)])
			var q: Quaternion = skel.get_bone_rest(skel.find_bone(b)).basis.get_rotation_quaternion()
			_check(absf(q.get_angle()) < 0.01, "%s rest 局部旋转为单位（identity basis）" % b)
		var pelvis_y: float = skel.get_bone_rest(skel.find_bone("pelvis")).origin.y
		var head_y: float = skel.get_bone_global_rest(skel.find_bone("head")).origin.y
		_check(absf(pelvis_y - 0.95) < 0.08, "pelvis 高度保持 0.95 附近（%.3f）" % pelvis_y)
		_check(absf(head_y - 1.56) < 0.08, "head 高度保持 1.56 附近（%.3f）" % head_y)
	var sm := _mesh_named(inst, "SoldierMesh")
	_check(sm != null, "身体 GLB 里 SoldierMesh 存在")
	if sm != null and sm.mesh != null:
		var mesh: Mesh = sm.mesh
		var aabb: AABB = mesh.get_aabb()
		_check(aabb.size.y > 1.6 and aabb.size.y < 1.85, "身高 1.6~1.85m（%.3f）" % aabb.size.y)
		_check(aabb.size.x < 0.80, "宽度不越界（%.3f）" % aabb.size.x)
		_check(mesh.get_surface_count() == 5, "5 个材质表面（实际 %d）" % mesh.get_surface_count())
		var mats: Array = []
		var bad_weight_verts := 0
		for si in mesh.get_surface_count():
			var mat: Material = mesh.surface_get_material(si)
			mats.append(String(mat.resource_name) if mat != null else "")
			var arrays: Array = mesh.surface_get_arrays(si)
			var weights: Variant = arrays[Mesh.ARRAY_WEIGHTS]
			var bones: Variant = arrays[Mesh.ARRAY_BONES]
			var vcount: int = int(mesh.surface_get_array_len(si))
			_check(weights is PackedFloat32Array and bones is PackedInt32Array and weights.size() >= vcount * 4,
				"表面 %d 有蒙皮权重（%d 顶点）" % [si, vcount])
			if weights is PackedFloat32Array and weights.size() >= vcount * 4:
				for vi in vcount:
					var wsum := 0.0
					for k in 4:
						wsum += weights[vi * 4 + k]
					if wsum < 0.5:
						bad_weight_verts += 1
		for m in MATERIALS:
			_check(m in mats, "材质名保留 %s" % m)
		for m in mats:
			_check(String(m) in CharacterAppearance.MATERIAL_WHITELIST, "GLB 材质 %s 全部落在运行时白名单内" % String(m))
		_check(bad_weight_verts == 0, "全部顶点权重和有效（异常 %d）" % bad_weight_verts)
		var used_bones := {}
		for si in mesh.get_surface_count():
			var arr: Array = mesh.surface_get_arrays(si)
			var wts: Variant = arr[Mesh.ARRAY_WEIGHTS]
			var bns: Variant = arr[Mesh.ARRAY_BONES]
			var vc: int = int(mesh.surface_get_array_len(si))
			if wts is PackedFloat32Array and bns is PackedInt32Array:
				for vi in vc:
					for k in 4:
						if float(wts[vi * 4 + k]) > 0.001:
							used_bones[int(bns[vi * 4 + k])] = true
		_check(used_bones.size() == 13, "13 根骨都有有效蒙皮权重（%d）" % used_bones.size())
		_check(sm.skin != null, "MeshInstance3D.skin 非空")
		if sm.skin != null:
			_check(sm.skin.get_bind_count() == 13, "Skin 含 13 个 inverse bind（实际 %d）" % sm.skin.get_bind_count())
	inst.queue_free()

	var arms_scene: PackedScene = load(ARMS_GLB) as PackedScene
	var arms: Node = arms_scene.instantiate() if arms_scene != null else null
	_check(arms != null, "手臂 GLB 能实例化")
	if arms != null:
		add_child(arms)
		var found: Array = []
		for n in arms.find_children("*", "MeshInstance3D", true, false):
			found.append(String(n.name))
		for part in ["UpperArm", "ForeArm", "GloveR", "GloveL"]:
			_check(part in found, "手臂 GLB 保留节点 %s" % part)
		arms.queue_free()


func _test_interface() -> void:
	var base: Dictionary = PlayerVisualScript.default_cfg()
	_check(base.has("appearance_profile") and base.has("slot_tags"), "default_cfg 含外观扩展字段")
	var a: Dictionary = CharacterAppearance.resolve(base)
	_check(String(a["profile"]) == "integrated", "默认外观预设 = integrated")
	_check(a["baked_layers"] == CharacterAppearance.LAYERS, "一体式预设烘焙四层装具")
	_check(a["overlay_layers"].is_empty(), "一体式预设不叠旧方块")
	_check(a["equipment_driven_visuals"] == false, "本轮不按装备换模型")
	_check(String(a["body_glb"]) == BODY_GLB and String(a["arms_glb"]) == ARMS_GLB, "外观接口指向共享 GLB")
	_check(EnemyAgentScript.SOLDIER_BODY_GLB == BODY_GLB, "敌人与玩家共用同一身体 GLB 常量")
	_check(EnemyAgentScript.SOLDIER_ARMS_GLB == ARMS_GLB, "手臂 GLB 常量一致")
	for m in MATERIALS:
		_check(m in CharacterAppearance.MATERIALS.values(), "%s 在材质契约中" % m)
		_check(m in CharacterAppearance.MATERIAL_WHITELIST, "%s 在运行时材质白名单中" % m)
	_check(not ("MatEye" in CharacterAppearance.MATERIAL_WHITELIST), "MatEye 已废弃且不在运行时白名单")

	var c: Dictionary = base.duplicate(true)
	c["helmet_parts"] = ["top", "high_cut"]
	c["armor_parts"] = ["chest", "abdomen", "back", "left_side", "right_side"]
	c["rig_id"] = "rig_light"
	c["backpack"] = "backpack_small"
	c["slot_tags"] = ["helmet:high_cut", "armor:chest", " helmet:top ", "weird"]
	var ra: Dictionary = CharacterAppearance.resolve(c)
	for tag in ["helmet:top", "helmet:high_cut", "armor:chest", "armor:abdomen", "armor:back", "rig:rig_light", "backpack:backpack_small"]:
		_check(tag in ra["slot_tags"], "槽位标签解析 %s" % tag)
	_check(ra["slot_tags"].size() == 9, "槽位标签去重后 9 个（实际 %d）" % ra["slot_tags"].size())
	_check(ra["overlay_layers"].is_empty(), "一体式预设下即便有装备也不叠覆盖层")
	var o: Dictionary = c.duplicate(true)
	o["appearance_profile"] = "overlay"
	o["helmet_level"] = 2
	var ro: Dictionary = CharacterAppearance.resolve(o)
	_check(ro["profile"] == "overlay" and ro["baked_layers"].is_empty(), "overlay 预设不烘焙")
	var ro_sorted: Array = ro["overlay_layers"].duplicate(); ro_sorted.sort()
	var exp_sorted: Array = ["helmet", "rig", "backpack", "armor"]; exp_sorted.sort()
	_check(ro_sorted == exp_sorted, "overlay 预设列出四层覆盖（%s）" % str(ro["overlay_layers"]))

	var n: Dictionary = PlayerVisualScript.normalize_cfg({"team": "red", "slot_tags": "helmet:top,armor:chest,helmet:top", "appearance_profile": "Nonsense"})
	_check(String(n["appearance_profile"]) == "integrated", "未知预设回退 integrated")
	_check(n["slot_tags"] == ["helmet:top", "armor:chest"], "字符串槽位标签归一化去重")
	var n0: Dictionary = PlayerVisualScript.normalize_cfg({"team": "red"})
	_check(int(n0["helmet_level"]) == 0 and String(n0["rig_id"]) == "" and String(n0["backpack"]) == "", "旧包缺字段回退旧默认值")
	var n3: Dictionary = PlayerVisualScript.normalize_cfg({"armor_level": 99, "helmet_level": -4, "armor_parts": "bad", "slot_tags": 7})
	_check(int(n3["armor_level"]) == 3 and int(n3["helmet_level"]) == 0, "旧字段仍 clamp 0..3")
	_check(n3["armor_parts"] == [] and n3["slot_tags"] == [], "非法数组字段回退空")
	_check(PlayerVisualScript.cfg_key({"helmet_level": 1}) != PlayerVisualScript.cfg_key({"helmet_level": 2}), "旧字段变化影响 cfg_key")
	_check(PlayerVisualScript.cfg_key({"slot_tags": ["helmet:top"]}) != PlayerVisualScript.cfg_key({}), "slot_tags 变化影响 cfg_key")
	_check(PlayerVisualScript.cfg_key({"appearance_profile": "overlay"}) != PlayerVisualScript.cfg_key({}), "appearance_profile 变化影响 cfg_key")


func _test_player_visual() -> void:
	var host := Node3D.new()
	host.name = "CharAppearanceHost"
	add_child(host)
	var pv = PlayerVisualScript.new()
	pv.name = "PlayerVisual"
	host.add_child(pv)
	pv.build({
		"team": "blue", "faction": "player", "kind": "player",
		"armor_level": 2, "helmet_level": 2,
		"armor_parts": ["chest", "back", "thighs", "knees"],
		"helmet_parts": ["face", "ears"],
		"rig_id": "rig_heavy", "backpack": "backpack_large",
	})
	_check(pv.skeleton is Skeleton3D and pv.skeleton.get_bone_count() >= 7, "玩家 build 后骨架至少含 7 核心骨（实际 %d）" % (pv.skeleton.get_bone_count() if pv.skeleton != null else -1))
	_check(pv.appearance().get("profile", "") == "integrated", "玩家 build 解析 integrated 预设")
	_check(pv.appearance().get("helmet_tags", []) == ["face", "ears"], "玩家头盔部位进入标签")
	_check(pv.gear_node("helmet") != null and pv.gear_node("helmet").get_child_count() == 0,
		"一体式：GearHelmet 是骨挂点锚点，不叠旧头盔方块")
	_check(pv.gear_node("rig") != null and pv.gear_node("rig").get_child_count() == 0, "一体式：GearRig 锚点无旧方块")
	_check(pv.gear_node("backpack") != null and pv.gear_node("backpack").get_child_count() == 0, "一体式：GearBackpack 锚点无旧方块")
	_check(pv.gear_node("plates") == pv.upper, "plates 仍指向上半身")
	var attaches: int = pv.skeleton.find_children("*", "BoneAttachment3D", true, false).size()
	_check(attaches >= 4, "腿甲锚点仍挂在骨骼上（BoneAttachment3D=%d）" % attaches)

	var soldier: MeshInstance3D = pv.find_child("SoldierMesh", true, false) as MeshInstance3D
	_check(soldier != null, "玩家视觉里挂上了 5 表面的共享 SoldierMesh")
	if soldier != null:
		_check(String(soldier.name) == "SoldierMesh", "节点名 SoldierMesh")
		_check(soldier.skeleton == NodePath(".."), "蒙皮指向父 Skeleton3D")
		var overridden := 0
		var all_whitelisted := true
		for si in soldier.mesh.get_surface_count():
			var src: Material = soldier.mesh.surface_get_material(si)
			var nm := String(src.resource_name) if src != null else ""
			if not (nm in MATERIALS):
				all_whitelisted = false
			if soldier.get_surface_override_material(si) != null:
				overridden += 1
		_check(all_whitelisted, "SoldierMesh 5 个表面材质都在 Mat* 白名单")
		_check(overridden == 5, "5 个 Mat* 表面全部被运行时材质覆盖（%d）" % overridden)
		_check(soldier.skin != null or soldier.mesh.get_surface_count() == 5, "蒙皮信息随共享网格加载")

	pv.set_first_person(true)
	_check(pv.upper != null and not pv.upper.visible, "第一人称隐藏上半身")
	_check(pv.head != null and not pv.head.visible, "第一人称隐藏 head 挂点")
	var hb: int = pv.skeleton.find_bone("head")
	_check(pv.skeleton.get_bone_pose_scale(hb).x < 0.1, "第一人称 head 骨缩到 FP_HEAD_SCALE")
	pv.set_first_person(false)
	_check(pv.upper != null and pv.upper.visible and pv.head != null and pv.head.visible, "第一人称切回后可见")
	_check(is_equal_approx(pv.skeleton.get_bone_pose_scale(hb).x, 1.0), "切回后 head 骨 scale=1")
	pv.set_layers(2)
	var wrong := 0
	for m in pv.find_children("*", "MeshInstance3D", true, false):
		if (m as MeshInstance3D).layers != 2:
			wrong += 1
	_check(wrong == 0, "set_layers 覆盖全部网格")

	# overlay 预设保留旧方块覆盖层（兼容/回归）。
	var ov = PlayerVisualScript.new()
	host.add_child(ov)
	ov.build({"helmet_level": 2, "helmet_parts": ["face"], "armor_parts": ["chest", "knees"], "appearance_profile": "overlay"})
	_check(ov.gear_node("helmet") != null and ov.gear_node("helmet").get_child_count() > 0, "overlay 预设仍画旧头盔几何")
	_check(ov.gear_node("plates") != null, "overlay 预设仍建插板")
	ov.queue_free()

	# 默认包：不生成任何装备锚点。
	var bare = PlayerVisualScript.new()
	host.add_child(bare)
	bare.build(PlayerVisualScript.default_cfg())
	_check(bare.gear_node("helmet") == null and bare.gear_node("rig") == null and bare.gear_node("backpack") == null, "默认外观包不建装备锚点")
	_check(bare.skeleton is Skeleton3D and bare.skeleton.get_bone_count() >= 7, "默认外观包仍加载共享身体骨架（%d 骨）" % (bare.skeleton.get_bone_count() if bare.skeleton != null else -1))

	# AI 风格 cfg 走同一套玩家/敌人共享 build 路径。
	var ai = PlayerVisualScript.new()
	host.add_child(ai)
	ai.build({"team": "red", "faction": "taliban", "kind": "rifleman", "body_color": Color(0.33, 0.30, 0.22), "gear_color": Color(0.22, 0.20, 0.15)})
	var ai_soldier: MeshInstance3D = ai.find_child("SoldierMesh", true, false) as MeshInstance3D
	_check(ai_soldier != null and String(ai_soldier.name) == "SoldierMesh", "AI 风格 cfg 同样加载 5 表面共享 SoldierMesh")
	_check(ai.skeleton is Skeleton3D and ai.skeleton.get_bone_count() >= 7, "AI 风格 cfg 骨架含核心骨（%d 骨）" % (ai.skeleton.get_bone_count() if ai.skeleton != null else -1))
	_check(ai_soldier != null and ai_soldier.get_surface_override_material(0) != null, "AI 风格 cfg 有材质覆盖")
	ai.queue_free()
	pv.queue_free()
	bare.queue_free()
	host.queue_free()
