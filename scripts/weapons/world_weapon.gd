class_name WorldWeapon
extends RefCounted

## 世界枪模统一入口。
##
## 第一人称枪模（WeaponController）已经按瞄具重建，但敌人、联机替身和地上的
## 掉落枪以前各画各的：敌人是六块盒子，替身只按 model_len 拉长同一把枪，
## 掉落枪干脆是纸箱 —— 换镜之后全世界只有本地玩家看得出变化。
## 这里把三者统一到 WeaponModel.build_world()：同一套几何、同一个瞄具 id，
## 但跳过画中画 SubViewport 和第一人称渲染层。

const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const WeaponModelScript := preload("res://scripts/weapons/weapon_model.gd")
const OpticsScript := preload("res://scripts/weapons/optics.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")

## 敌人/替身的枪长参数以 0.55m 的步枪为基准，WorldModel 的基础步枪约 0.9m。
const REFERENCE_LENGTH := 0.55
const MIN_SCALE := 0.65
const MAX_SCALE := 1.45


## 按武器 id + 瞄具 id 生成生效定义。不读 GameState 的本地配件表：
## 远端玩家看到的是对方同步过来的 optic_id，用本地配装去补会把两个人搞混。
static func resolve_def(weapon_id: String, optic_id: String) -> WeaponDef:
	var base: WeaponDef = WeaponDefsScript.by_id(weapon_id)
	if base == null:
		base = WeaponDefsScript.by_id("ar15")
	var def := base.duplicate() as WeaponDef
	var oid := optic_id.strip_edges()
	if oid == "":
		oid = String(base.optic)
	var info: Dictionary = OpticsScript.by_id(oid)
	if String(info.get("id", "")) != oid:
		# Optics.by_id 对未知 id 会回退 AR 机瞄，必须像 WeaponController 那样再比一次。
		oid = String(base.optic)
	def.optic = oid
	def.sight_height = OpticsScript.sight_height_of(oid)
	def.ads_pos = Vector3(def.ads_pos.x, -def.sight_height, def.ads_pos.z)
	return def


static func build(weapon_id: String, optic_id: String, length := REFERENCE_LENGTH) -> Node3D:
	var def := resolve_def(weapon_id, optic_id)
	var model := WeaponModelScript.build_world(def)
	model.name = "Gun"
	# WeaponModel.build 已经按 model_len 拉过 z；这里再乘兵种/掉落物的长度比例。
	var s := clampf(length / REFERENCE_LENGTH, MIN_SCALE, MAX_SCALE)
	model.scale = Vector3(s, s, s * float(def.model_len))
	return model


## 原地换枪/换镜：保留父节点与姿态，旧模型立即从树上摘掉再释放，
## 避免同一帧里出现两把枪，也让 muzzle 引用立刻失效（调用方必须重新取）。
static func replace_gun(parent: Node3D, old_gun: Node3D, weapon_id: String,
		optic_id: String, length := REFERENCE_LENGTH) -> Node3D:
	var new_gun := build(weapon_id, optic_id, length)
	if old_gun != null and is_instance_valid(old_gun):
		new_gun.transform = old_gun.transform
		var p := old_gun.get_parent()
		if p != null:
			p.remove_child(old_gun)
		old_gun.queue_free()
	if parent != null:
		parent.add_child(new_gun)
	return new_gun


## 兵种对应的可视武器：沿用掉落表的代表枪，外观终于和掉落的枪是同一把。
static func weapon_id_for_kind(kind: String) -> String:
	var loot: Dictionary = EnemyTypesScript.loot_for_kind(kind)
	var wid := String(loot.get("weapon", ""))
	if WeaponDefsScript.by_id(wid) == null:
		return "ar15"
	return wid
