extends Node
## AA-12 特殊武器集成自检：数值/弹鼓/全息/极重后坐/武器负重上限/可选弹种。
## 模型几何契约由 tools/check_glb.py 单独验收；这里只在模型已落盘时抽查节点名。

const RecoilModel := preload("res://scripts/weapons/recoil_model.gd")

var _ok := 0
var _fail := 0

func _check(cond: bool, label: String) -> void:
	if cond:
		_ok += 1
		print("AA12: OK ", label)
	else:
		_fail += 1
		print("AA12: FAIL ", label)

func _ready() -> void:
	var def: WeaponDef = WeaponDefs.by_id("aa12")
	_check(def != null, "aa12 定义存在")
	if def == null:
		_finish()
		return
	_check(def.firing_mode == "auto", "全自动 firing_mode=auto")
	_check(int(round(60.0 / def.fire_interval)) == 330, "射速 330 发/分")
	_check(def.mag_size == 20, "弹鼓 20 发")
	_check(def.reserve == 56, "备弹 56 与普通枪同口径携带")
	_check(is_equal_approx(def.weight, 22.0), "极重 22kg")
	_check(def.optic == "holo_sq", "全息瞄具 holo_sq")
	_check(def.caliber_id == "12ga", "12 Gauge 口径")
	_check(WeaponDefs.is_special("aa12"), "标记特殊武器")
	_check(WeaponDefs.ui_hidden("aa12"), "获取方式待定：不进商店/配装/掉落")
	_check(GameState.WEAPON_IDS.has("aa12"), "GameState.WEAPON_IDS 白名单含 aa12")
	_check(not bool(GameState.tree_gate("weapon", "aa12").get("required", true)), "aa12 无升级树节点（登记即可用）")
	_check(String(WeaponDefs.special_attachments("aa12").get("mag", "")) == "standard", "弹鼓锁死原厂 Mag_standard")
	# 后坐：极重枪身把抬枪角压到「中偏小」，明显低于同口径半自动 m4s90。
	var m4: WeaponDef = WeaponDefs.by_id("m4s90")
	_check(is_equal_approx(RecoilModel.gun_mass(def), 22.0), "GUN_MASS 登记 22kg（不回退 3.5）")
	var pa := RecoilModel.pitch_deg(def)
	var pm := RecoilModel.pitch_deg(m4)
	_check(pa > 0.0 and pa < 3.5, "抬枪角中偏小 (%.2f 度)" % pa)
	_check(pa < pm, "AA-12 抬枪角低于 m4s90 (%.2f < %.2f)" % [pa, pm])
	# 负重上限：AA-12 单独可行；再带任何一把枪超预算；现有最重组合不受影响。
	_check(is_equal_approx(Loadout.weapon_weight_of(["aa12"]), 22.0), "AA-12 单枪 22kg")
	_check(not Loadout.weapon_overweight(["aa12"]), "AA-12 单独不超上限")
	_check(Loadout.weapon_overweight(["aa12", "pistol"]), "AA-12+手枪 超上限被拦")
	_check(Loadout.weapon_overweight(["aa12", "m4s90"]), "AA-12+霰弹 超上限被拦")
	_check(not Loadout.weapon_overweight(["m249", "rpk", "pistol"]), "现有最重组合仍可行")
	_check(Loadout.weapon_weight_of(["m249", "rpk", "pistol"]) <= Loadout.WEAPON_WEIGHT_CAP, "最重组合<=上限")
	# 可选弹种：12ga 四种（含新增 FRAG-12）都在可选表里且口径匹配。
	for aid in ["ammo_12ga_buck", "ammo_12ga_slug", "ammo_12ga_bird", "ammo_12ga_frag"]:
		_check(Loadout.AMMO_TYPES.has(aid), "可选弹种 " + aid)
		_check(String(Items.item(aid).get("caliber_id", "")) == "12ga", aid + " 口径 12ga")
	# 模型节点契约（仅当 GLB 已落盘）。
	if FileAccess.file_exists("res://assets/weapons/aa12.glb"):
		var sc: PackedScene = load("res://assets/weapons/aa12.glb")
		_check(sc != null, "aa12.glb 可加载")
		if sc != null:
			var inst: Node = sc.instantiate()
			add_child(inst)
			var names: Array[String] = []
			_collect(inst, names)
			for want in ["Base", "Mag_standard", "Anchor_Muzzle", "Anchor_GripRear", "Anchor_GripFront", "Anchor_Optic"]:
				_check(names.has(want), "模型节点 " + want)
			inst.queue_free()
	else:
		print("AA12: SKIP 模型未落盘（由 check_glb 验收）")
	_finish()

func _collect(n: Node, out: Array[String]) -> void:
	out.append(n.name)
	for c in n.get_children():
		_collect(c, out)

func _finish() -> void:
	print("AA12: 通过=%d 失败=%d" % [_ok, _fail])
	get_tree().quit(1 if _fail > 0 else 0)
