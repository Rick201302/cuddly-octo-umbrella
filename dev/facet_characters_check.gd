extends Node
## 折面全兵种 / 暗影小队 / 生涯终局 Boss（第 60 章）的视觉契约检查。
## 覆盖：兵种→兵体映射、暗影视觉替换、终局 Boss 专属 GLB（写实防毒面具 + 战术头盔 + 纯盔甲，无发光/旧脸部槽）、程序化部件不叠件、手臂/手套实例。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const CharacterMaterials := preload("res://scripts/ai/character_materials.gd")

const NORMAL_BODIES := [
	"res://assets/characters/soldier_body.glb",
	"res://assets/characters/soldier_body_heavy.glb",
	"res://assets/characters/soldier_body_scout.glb",
]
const SHADOW_BODIES := [
	"res://assets/characters/soldier_body_shadow_std.glb",
	"res://assets/characters/soldier_body_shadow_heavy.glb",
	"res://assets/characters/soldier_body_shadow_scout.glb",
]
const ELITE_BOSS := "res://assets/characters/boss_body_elite.glb"

var _fail := 0
var _checks := 0

func _ready() -> void:
	_check_assets()
	_check_mapping()
	await _check_runtime()
	if _fail == 0:
		print("FACET_CHARACTERS: ALL PASS (%d checks)" % _checks)
		get_tree().quit(0)
	else:
		push_error("FACET_CHARACTERS: FAIL %d / %d" % [_fail, _checks])
		get_tree().quit(1)

func _check(ok: bool, label: String) -> void:
	_checks += 1
	if ok:
		print("  [OK] " + label)
	else:
		_fail += 1
		push_error("  [FAIL] " + label)

func _surface_names(mesh: Mesh) -> Array:
	var names := []
	if mesh == null:
		return names
	for s in mesh.get_surface_count():
		var src := mesh.surface_get_material(s)
		names.append(src.resource_name if src != null else "")
	return names

func _has_surface(names: Array, prefix: String) -> bool:
	for n in names:
		if String(n).begins_with(prefix):
			return true
	return false

func _glb_soldier_mesh(path: String) -> Mesh:
	var ps := load(path) as PackedScene
	if ps == null:
		return null
	var inst := ps.instantiate()
	var mi := inst.find_child("SoldierMesh", true, false) as MeshInstance3D
	var mesh: Mesh = mi.mesh if mi != null else null
	inst.free()
	return mesh

func _surface_index(mi: MeshInstance3D, prefix: String) -> int:
	if mi == null or mi.mesh == null:
		return -1
	for s in mi.mesh.get_surface_count():
		var src := mi.mesh.surface_get_material(s)
		if src != null and String(src.resource_name).begins_with(prefix):
			return s
	return -1

func _mesh_triangles(mesh: Mesh) -> int:
	if mesh == null:
		return 0
	var total := 0
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var idx = arrays[Mesh.ARRAY_INDEX]
		if idx != null and idx.size() >= 3:
			total += int(idx.size() / 3)
		else:
			var verts = arrays[Mesh.ARRAY_VERTEX]
			if verts != null:
				total += int(verts.size() / 3)
	return total

## 头部脸部窗口（本地坐标：y 1.60..1.78，|x| <= 0.085，|z| >= 0.02 的前后脸区域）内的顶点按材质归类。
## mask_like = 面罩橡胶 / 镜片金属压圈与螺钉 / 滤罐金属盖；cloth = 内层头套布料；plate = 盔壳与护甲板。
func _face_region_coverage(mesh: Mesh) -> Dictionary:
	var out := {"mask_like": 0, "cloth": 0, "plate": 0, "other": 0}
	if mesh == null:
		return out
	for s in mesh.get_surface_count():
		var src := mesh.surface_get_material(s)
		var nm := String(src.resource_name) if src != null else ""
		var arrays := mesh.surface_get_arrays(s)
		var verts = arrays[Mesh.ARRAY_VERTEX]
		if verts == null:
			continue
		for v in verts:
			var p: Vector3 = v
			if abs(p.x) <= 0.085 and p.y >= 1.60 and p.y <= 1.78 and abs(p.z) >= 0.02:
				if nm.begins_with("MatBossMask") or nm.begins_with("MatBossMetal"):
					out["mask_like"] += 1
				elif nm.begins_with("MatBossCloth"):
					out["cloth"] += 1
				elif nm.begins_with("MatBossPlate") or nm.begins_with("MatBossPanel"):
					out["plate"] += 1
				else:
					out["other"] += 1
	return out

func _check_assets() -> void:
	print("FACET_CHARACTERS: assets")
	for p in NORMAL_BODIES:
		_check(ResourceLoader.exists(p) and load(p) is PackedScene, "普通兵体存在并可加载 " + p.get_file())
		var mesh := _glb_soldier_mesh(p)
		var names := _surface_names(mesh)
		_check(mesh != null and mesh.get_surface_count() == 5, p.get_file() + " 5 表面")
		_check(_has_surface(names, "MatGoggle") and not _has_surface(names, "MatAccent"), p.get_file() + " 无发光槽、护目镜槽存在")
	for p in SHADOW_BODIES:
		_check(ResourceLoader.exists(p) and load(p) is PackedScene, "暗影兵体存在并可加载 " + p.get_file())
		var mesh := _glb_soldier_mesh(p)
		var names := _surface_names(mesh)
		_check(mesh != null and mesh.get_surface_count() == 6, p.get_file() + " 6 表面（全遮脸 + 暗影发光槽）")
		_check(_has_surface(names, "MatAccent") and _has_surface(names, "MatGoggle"), p.get_file() + " MatAccent + MatGoggle")
		_check(not _has_surface(names, "MatShadowSkin") and not _has_surface(names, "MatShadowEye"), p.get_file() + " 恢复全遮脸，不露皮肤/眼球")
	_check(ResourceLoader.exists(ELITE_BOSS) and load(ELITE_BOSS) is PackedScene, "终局 Boss 专属 GLB 存在并可加载")
	var eps := load(ELITE_BOSS) as PackedScene
	if eps != null:
		var inst := eps.instantiate()
		var bm := inst.find_child("BossMesh", true, false) as MeshInstance3D
		var names := _surface_names(bm.mesh if bm != null else null)
		_check(bm != null and bm.mesh != null, "终局 Boss 含 BossMesh 蒙皮网格")
		_check(_has_surface(names, "MatBossMask"), "终局 Boss 含真实防毒面具槽 MatBossMask")
		_check(_has_surface(names, "MatBossPlate") and _has_surface(names, "MatBossMetal") and _has_surface(names, "MatBossPanel") and _has_surface(names, "MatBossCloth"), "终局 Boss 盔甲/内衬槽齐全（Plate/Metal/Panel/Cloth）")
		_check(not _has_surface(names, "MatBossAccent"), "终局 Boss 不再含 MatBossAccent 发光槽")
		_check(not _has_surface(names, "MatBossSkin") and not _has_surface(names, "MatBossSocket") and not _has_surface(names, "MatBossEye") and not _has_surface(names, "MatBossIris") and not _has_surface(names, "MatBossScar") and not _has_surface(names, "MatBossGum") and not _has_surface(names, "MatBossTeeth") and not _has_surface(names, "MatAccent"), "终局 Boss 无皮肤/眼/牙/疤/发光等旧脸部槽")
		var allowed := ["MatBossCloth", "MatBossPanel", "MatBossPlate", "MatBossMetal", "MatBossMask", "MatBossGlove"]
		var all_allowed := names.size() > 0
		for n in names:
			var ok_n := false
			for ap in allowed:
				if String(n).begins_with(ap):
					ok_n = true
			if not ok_n:
				all_allowed = false
		_check(all_allowed, "终局 Boss 所有表面只使用运行时已覆写的 6 个槽位（Cloth/Panel/Plate/Metal/Mask/Glove，均无自发光覆写）")
		var face_cov := _face_region_coverage(bm.mesh if bm != null else null)
		_check(int(face_cov["mask_like"]) >= 60, "防毒面具/镜片/滤罐顶点覆盖脸部区域（窗口内面罩类顶点 %d）" % int(face_cov["mask_like"]))
		_check(int(face_cov["cloth"]) == 0, "脸部窗口内无内层布料顶点（%d）" % int(face_cov["cloth"]))
		var tris_total := _mesh_triangles(bm.mesh if bm != null else null)
		for arm_name in ["BossUpperArm", "BossForeArm", "BossGloveR", "BossGloveL"]:
			var node := inst.find_child(arm_name, true, false)
			_check(node != null and node is MeshInstance3D, "终局 Boss 含手臂/手套网格 " + arm_name)
			if node != null and node is MeshInstance3D:
				var amesh: Mesh = (node as MeshInstance3D).mesh
				tris_total += _mesh_triangles(amesh)
				var anames := _surface_names(amesh)
				_check(not _has_surface(anames, "MatBossAccent") and not _has_surface(anames, "MatBossSkin"), arm_name + " 无发光/皮肤槽")
		_check(tris_total > 15000 and tris_total <= 40000, "终局 Boss 总三角面预算合理（%d 面）" % tris_total)
		if bm != null and bm.mesh != null:
			var ea := bm.mesh.get_aabb()
			_check(ea.size.x > 0.55 and ea.size.x < 0.95, "终局 Boss 肩宽合规（%.2f m）" % ea.size.x)
			_check(ea.size.y > 1.85 and ea.size.y < 2.05, "终局 Boss 身高保持高大（%.2f m）" % ea.size.y)
		inst.free()

func _check_mapping() -> void:
	print("FACET_CHARACTERS: mapping")
	var t = EnemyTypesScript
	_check(str(t.by_kind("heavy").get("body_glb", "")).ends_with("soldier_body_heavy.glb"), "heavy → 重装折面兵体")
	_check(str(t.by_kind("juggernaut").get("body_glb", "")).ends_with("soldier_body_heavy.glb"), "juggernaut → 重装折面兵体")
	_check(str(t.by_kind("sniper").get("body_glb", "")).ends_with("soldier_body_scout.glb"), "sniper → 侦察折面兵体")
	_check(str(t.by_kind("scout").get("body_glb", "")).ends_with("soldier_body_scout.glb"), "scout → 侦察折面兵体")
	_check(str(t.by_kind("assassin").get("body_glb", "")).ends_with("soldier_body_scout.glb"), "assassin → 侦察折面兵体")
	_check(str(t.by_kind("rifleman").get("body_glb", "")) == "", "rifleman 走默认折面兵体")
	_check(str(t.by_kind("boss").get("body_glb", "")) == "", "普通 Boss 不套兵体")
	_check(not bool(t.by_kind("boss", false).get("elite_boss", false)) and bool(t.by_kind("boss", true).get("elite_boss", true)), "只有 elite_boss 才标记终局 Boss")
	_check(t.by_kind("boss", true).get("kind", "") == "boss", "elite 模式仍返回 boss 类型")
	for fac in ["blackfox", "shadow_final"]:
		var fdef: Dictionary = FactionsScript.apply_modifiers(fac, t.by_kind("rifleman"))
		_check(bool(fdef.get("shadow_visual", false)), fac + " 带 shadow_visual")
	for fac in ["bandit", "boss_squad", "taliban"]:
		var fdef2: Dictionary = FactionsScript.apply_modifiers(fac, t.by_kind("rifleman"))
		_check(not bool(fdef2.get("shadow_visual", false)), fac + " 不带 shadow_visual")
	_check(EnemyAgentScript._shadow_body_path({"kind": "heavy"}).ends_with("soldier_body_shadow_heavy.glb"), "暗影 heavy → shadow_heavy")
	_check(EnemyAgentScript._shadow_body_path({"kind": "juggernaut"}).ends_with("soldier_body_shadow_heavy.glb"), "暗影 juggernaut → shadow_heavy")
	_check(EnemyAgentScript._shadow_body_path({"kind": "sniper"}).ends_with("soldier_body_shadow_scout.glb"), "暗影 sniper → shadow_scout")
	_check(EnemyAgentScript._shadow_body_path({"kind": "assassin"}).ends_with("soldier_body_shadow_scout.glb"), "暗影 assassin → shadow_scout")
	_check(EnemyAgentScript._shadow_body_path({"kind": "medic"}).ends_with("soldier_body_shadow_std.glb"), "暗影 medic → shadow_std")
	_check(EnemyAgentScript._shadow_body_path({"kind": "commander"}).ends_with("soldier_body_shadow_std.glb"), "暗影 commander → shadow_std")
	_check(EnemyAgentScript._shadow_body_path({"kind": "heavy", "body_glb": "res://dlc/custom_heavy.glb"}) == "", "DLC 自定义兵体不被暗影覆盖")
	_check(EnemyAgentScript._shadow_body_path({"kind": "heavy", "body_glb": "res://assets/characters/soldier_body_heavy.glb"}).ends_with("soldier_body_shadow_heavy.glb"), "标准重装路径可被替换为暗影版")

func _build_holder(kind: String, faction: String, elite: bool) -> Dictionary:
	var holder := Node3D.new()
	add_child(holder)
	var type_def: Dictionary = FactionsScript.apply_modifiers(faction, EnemyTypesScript.by_kind(kind, elite)).duplicate(true)
	var agent = EnemyAgentScript.new()
	agent.kind = kind
	agent.faction_id = faction
	agent.is_commander = false
	agent.duty = str(type_def.get("role", ""))
	agent.build_proxy_visual(holder, type_def)
	agent.free()
	return {"holder": holder, "def": type_def}

func _bone_count(holder: Node3D) -> int:
	var skels := holder.find_children("*", "Skeleton3D", true, false)
	return (skels[0] as Skeleton3D).get_bone_count() if skels.size() > 0 else -1

func _surfaces_overridden(mi: MeshInstance3D) -> bool:
	if mi == null or mi.mesh == null:
		return false
	for s in mi.mesh.get_surface_count():
		if mi.get_surface_override_material(s) == null:
			return false
	return true

func _check_runtime() -> void:
	print("FACET_CHARACTERS: runtime assembly")
	# --- 普通兵种 ---
	var normals := [
		{"fac": "bandit", "kind": "rifleman", "file": "soldier_body.glb"},
		{"fac": "bandit", "kind": "heavy", "file": "soldier_body_heavy.glb"},
		{"fac": "bandit", "kind": "sniper", "file": "soldier_body_scout.glb"},
	]
	for d in normals:
		var r := _build_holder(String(d["kind"]), String(d["fac"]), false)
		var holder: Node3D = r["holder"]
		var sm := holder.find_child("SoldierMesh", true, false) as MeshInstance3D
		var names := _surface_names(sm.mesh if sm != null else null)
		_check(sm != null and sm.mesh.resource_path.find(String(d["file"])) >= 0, "%s/%s 使用折面兵体 %s" % [d["fac"], d["kind"], d["file"]])
		_check(sm != null and sm.mesh.get_surface_count() == 5 and not _has_surface(names, "MatAccent"), "%s/%s 普通版 5 表面、无暗影发光" % [d["fac"], d["kind"]])
		_check(_bone_count(holder) == 13, "%s/%s 13 骨" % [d["fac"], d["kind"]])
		_check(_surfaces_overridden(sm), "%s/%s 运行时材质槽全部覆写" % [d["fac"], d["kind"]])
		holder.queue_free()
		await get_tree().process_frame
	# --- 暗影小队 / 暗影·终局 各兵种 ---
	var shadows := [
		{"fac": "blackfox", "kind": "commander", "file": "soldier_body_shadow_std.glb"},
		{"fac": "blackfox", "kind": "heavy", "file": "soldier_body_shadow_heavy.glb"},
		{"fac": "blackfox", "kind": "sniper", "file": "soldier_body_shadow_scout.glb"},
		{"fac": "blackfox", "kind": "rifleman", "file": "soldier_body_shadow_std.glb"},
		{"fac": "shadow_final", "kind": "commander", "file": "soldier_body_shadow_std.glb"},
		{"fac": "shadow_final", "kind": "heavy", "file": "soldier_body_shadow_heavy.glb"},
		{"fac": "shadow_final", "kind": "juggernaut", "file": "soldier_body_shadow_heavy.glb"},
		{"fac": "shadow_final", "kind": "sniper", "file": "soldier_body_shadow_scout.glb"},
		{"fac": "shadow_final", "kind": "assassin", "file": "soldier_body_shadow_scout.glb"},
		{"fac": "shadow_final", "kind": "medic", "file": "soldier_body_shadow_std.glb"},
		{"fac": "shadow_final", "kind": "rifleman", "file": "soldier_body_shadow_std.glb"},
	]
	for d in shadows:
		var r2 := _build_holder(String(d["kind"]), String(d["fac"]), false)
		var holder2: Node3D = r2["holder"]
		var sm2 := holder2.find_child("SoldierMesh", true, false) as MeshInstance3D
		var names2 := _surface_names(sm2.mesh if sm2 != null else null)
		_check(sm2 != null and sm2.mesh.resource_path.find(String(d["file"])) >= 0, "%s/%s 使用暗影兵体 %s" % [d["fac"], d["kind"], d["file"]])
		_check(sm2 != null and sm2.mesh.get_surface_count() == 6 and _has_surface(names2, "MatAccent"), "%s/%s 暗影版 6 表面（全遮脸）、含红缝发光槽" % [d["fac"], d["kind"]])
		_check(not _has_surface(names2, "MatShadowSkin"), "%s/%s 全遮脸，无露肤/眼球材质槽" % [d["fac"], d["kind"]])
		_check(_bone_count(holder2) == 13, "%s/%s 13 骨" % [d["fac"], d["kind"]])
		_check(_surfaces_overridden(sm2), "%s/%s 运行时材质槽全部覆写" % [d["fac"], d["kind"]])
		var accent_idx2 := _surface_index(sm2, "MatAccent")
		var accent_mat := sm2.get_active_material(accent_idx2) if accent_idx2 >= 0 else null
		_check(accent_mat is StandardMaterial3D and (accent_mat as StandardMaterial3D).emission_enabled, "%s/%s 发光槽启用自发光" % [d["fac"], d["kind"]])
		_check(sm2.get_surface_override_material(accent_idx2) == CharacterMaterials.shadow_accent(), "%s/%s 发光槽覆写为 shadow_accent" % [d["fac"], d["kind"]])
		holder2.queue_free()
		await get_tree().process_frame
	# --- 普通 Boss 不受影响 ---
	var rn := _build_holder("boss", "boss_squad", false)
	var hn: Node3D = rn["holder"]
	var bmn := hn.find_child("BossMesh", true, false) as MeshInstance3D
	var nnames := _surface_names(bmn.mesh if bmn != null else null)
	_check(bmn != null and not _has_surface(nnames, "MatBossAccent"), "普通 Boss 不使用终局发光槽")
	_check(hn.find_child("BossRadio", true, false) != null and hn.find_child("BossBandolier", true, false) != null and hn.find_child("BossAntennaL", true, false) != null, "普通 Boss 保留电台/弹链/天线程序化件")
	_check(_bone_count(hn) == 7, "普通 Boss 7 骨")
	hn.queue_free()
	await get_tree().process_frame
	# --- 生涯第 60 章终局 Boss：写实防毒面具 + 战术头盔 + 纯盔甲，无发光/旧脸部材质 ---
	var re := _build_holder("boss", "shadow_final", true)
	var he: Node3D = re["holder"]
	var bme := he.find_child("BossMesh", true, false) as MeshInstance3D
	var enames := _surface_names(bme.mesh if bme != null else null)
	_check(bool((re["def"] as Dictionary).get("elite_boss", false)), "shadow_final 的 Boss 标记 elite_boss")
	_check(bme != null and bme.mesh.resource_path.find("boss_body_elite.glb") >= 0, "终局 Boss 使用 boss_body_elite.glb")
	_check(_has_surface(enames, "MatBossMask") and not _has_surface(enames, "MatBossAccent"), "终局 Boss 使用 MatBossMask 全遮脸面罩，且不再使用 MatBossAccent")
	_check(bme != null and bme.mesh.resource_path.find("boss_body.glb") == -1, "终局 Boss 未退回普通 Boss 网格")
	if bme != null and bme.mesh != null:
		var elite_aabb := bme.mesh.get_aabb()
		_check(elite_aabb.size.x < 0.95, "终局 Boss 无翼状肩刺/宽大装饰（主体宽 %.2f m）" % elite_aabb.size.x)
		_check(elite_aabb.size.y > 1.85 and elite_aabb.size.y < 2.05, "终局 Boss 保持高大厚重（%.2f m）" % elite_aabb.size.y)
		var expect_slots := {
			"MatBossCloth": CharacterMaterials.boss_cloth(true),
			"MatBossPanel": CharacterMaterials.boss_panel(),
			"MatBossPlate": CharacterMaterials.boss_plate(),
			"MatBossMetal": CharacterMaterials.metal(),
			"MatBossMask": CharacterMaterials.boss_mask(),
			"MatBossGlove": CharacterMaterials.glove(0.0, true),
		}
		for part_prefix in expect_slots.keys():
			var pidx := _surface_index(bme, String(part_prefix))
			if pidx >= 0:
				_check(bme.get_surface_override_material(pidx) == expect_slots[part_prefix], "终局 Boss %s 覆写为运行时材质" % str(part_prefix))
		for dead_prefix in ["MatBossAccent", "MatBossSkin", "MatBossSocket", "MatBossEye", "MatBossIris", "MatBossScar", "MatBossGum", "MatBossTeeth"]:
			_check(_surface_index(bme, String(dead_prefix)) < 0, "终局 Boss 已移除旧槽 " + str(dead_prefix))
		var emissive_surfs := 0
		for s in bme.mesh.get_surface_count():
			var am := bme.get_active_material(s) as StandardMaterial3D
			if am != null and am.emission_enabled:
				emissive_surfs += 1
		_check(emissive_surfs == 0, "终局 Boss 身体网格无任何自发光表面")
		var cov := _face_region_coverage(bme.mesh)
		_check(int(cov["mask_like"]) >= 60, "运行时网格：防毒面具/镜片/滤罐覆盖脸部区域（%d 顶点）" % int(cov["mask_like"]))
	for pn in ["BossRadio", "BossBandolier", "BossAntennaL", "BossAntennaR"]:
		_check(he.find_child(pn, true, false) == null, "终局 Boss 不叠程序化件 " + pn)
	_check(_bone_count(he) == 7, "终局 Boss 7 骨")
	# 手臂 / 手套使用专属网格：逐表面覆写、无发光、无皮肤槽
	var arm_cache: Dictionary = EnemyAgentScript._boss_elite_arm_meshes
	var glove_cache: Dictionary = EnemyAgentScript._boss_elite_glove_meshes
	_check(arm_cache.has("BossUpperArm") and arm_cache.has("BossForeArm"), "终局手臂网格已收集")
	_check(glove_cache.has("BossGloveR") and glove_cache.has("BossGloveL"), "终局手套网格已收集")
	var counts := {"upper": 0, "fore": 0, "gloveR": 0, "gloveL": 0}
	var emissive_arms := 0
	for n in he.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi == bme or mi.mesh == null:
			continue
		if arm_cache.has("BossUpperArm") and mi.mesh == arm_cache["BossUpperArm"]:
			counts["upper"] += 1
		elif arm_cache.has("BossForeArm") and mi.mesh == arm_cache["BossForeArm"]:
			counts["fore"] += 1
		elif glove_cache.has("BossGloveR") and mi.mesh == glove_cache["BossGloveR"]:
			counts["gloveR"] += 1
		elif glove_cache.has("BossGloveL") and mi.mesh == glove_cache["BossGloveL"]:
			counts["gloveL"] += 1
		else:
			continue
		_check(mi.material_override == null, "终局 Boss 手臂/手套不使用单材质覆盖")
		_check(_surfaces_overridden(mi), "终局 Boss 手臂/手套逐表面覆写材质")
		var dead_slot := false
		for s in mi.mesh.get_surface_count():
			var src2 := mi.mesh.surface_get_material(s)
			var nm2 := String(src2.resource_name) if src2 != null else ""
			if nm2.begins_with("MatBossAccent") or nm2.begins_with("MatBossSkin") or nm2.begins_with("MatBossEye") or nm2.begins_with("MatBossIris"):
				dead_slot = true
			var am2 := mi.get_active_material(s) as StandardMaterial3D
			if am2 != null and am2.emission_enabled:
				emissive_arms += 1
		_check(not dead_slot, "终局 Boss 手臂/手套无发光/皮肤槽")
	_check(counts["upper"] == 2 and counts["fore"] == 2, "终局 Boss 四段手臂实例齐全（上臂2+前臂2）")
	_check(counts["gloveR"] == 1 and counts["gloveL"] == 1, "终局 Boss 左右手套实例齐全")
	_check(emissive_arms == 0, "终局 Boss 手臂/手套无任何自发光表面")
	he.queue_free()
	await get_tree().process_frame
