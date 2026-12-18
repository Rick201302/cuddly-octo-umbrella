extends Node

## 胸挂模板、隔断摆放、切换重排、升级解锁与悬停说明的回归。
## 运行：godot --headless --path . res://dev/rig_templates_check.tscn
const InventoryModelScript := preload("res://scripts/game/inventory_model.gd")
const UpgradeTreeViewScript := preload("res://scripts/ui/upgrade_tree_view.gd")
const RIG_IDS := ["rig_none", "rig_recon", "rig_light", "rig_assault", "rig_breacher", "rig_medic", "rig_heavy"]
const EXTRAS := [
	{"key": "mag:qa_big", "id": "qa_mag_big", "kind": "mag", "base_w": 4, "base_h": 2},
	{"key": "mag:qa_small", "id": "qa_mag_small", "kind": "mag", "base_w": 2, "base_h": 2},
	{"key": "qa:throw_big", "id": "qa_throw_big", "kind": "throwable", "base_w": 4, "base_h": 2},
	{"key": "qa:med_big", "id": "qa_med_big", "kind": "medical", "base_w": 4, "base_h": 2},
]
const SIZES := {
	"rig_none": Vector2i(6, 5), "rig_recon": Vector2i(6, 7), "rig_light": Vector2i(7, 6),
	"rig_assault": Vector2i(9, 6), "rig_breacher": Vector2i(8, 6), "rig_medic": Vector2i(8, 7), "rig_heavy": Vector2i(10, 7),
}
const NAMES := {"rig_none": "无胸挂", "rig_recon": "侦察腰封", "rig_light": "轻型胸挂", "rig_assault": "突击胸挂", "rig_breacher": "破门胸挂", "rig_medic": "战地救护胸挂", "rig_heavy": "重型胸挂"}
const QUICK_COUNTS := {"rig_none": 2, "rig_recon": 2, "rig_light": 2, "rig_assault": 3, "rig_breacher": 3, "rig_medic": 3, "rig_heavy": 3}
const QUOTAS := {
	"rig_none": [2, 2, 14], "rig_recon": [4, 3, 30], "rig_light": [4, 4, 32], "rig_assault": [6, 6, 44],
	"rig_breacher": [4, 10, 34], "rig_medic": [4, 4, 64], "rig_heavy": [8, 8, 56],
}
const QUICK_MAG := ["mag", "ammo"]
const QUICK_MED := ["medical", "consumable"]
const QUICK_THROW := ["shell", "deployable", "throwable"]
const BACKPACK := ["*"]

var _passed := 0
var _failed := 0

func _check(ok: bool, label: String, detail := "") -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("RIG_TEMPLATES: FAIL %s %s" % [label, str(detail)])

func _zone(w: int, h: int, x: int, y: int, quick: bool, accept: Array) -> Dictionary:
	return {"x": x, "y": y, "w": w, "h": h, "quick": quick, "accept": accept}

func _ready() -> void:
	GameState.skip_save_load = true
	_check_templates()
	_check_placement()
	_check_switching()
	_check_game_state()
	await _check_upgrade_and_tooltips()
	print("RIG_TEMPLATES: 通过=%d 失败=%d" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)

func _check_templates() -> void:
	_check(Items.rig_ids() == RIG_IDS and RIG_IDS.size() == 7, "物品表七款胸挂顺序", str(Items.rig_ids()))
	var m = InventoryModelScript.new()
	_check(m.rig_ids() == RIG_IDS, "网格模板与物品表枚举一致", str(m.rig_ids()))
	var expected_zones := {
		"rig_recon": [
			["quick_mag", "弹匣槽", true, _zone(4, 2, 0, 0, true, QUICK_MAG)],
			["quick_med", "医疗槽", true, _zone(2, 2, 4, 0, true, QUICK_MED)],
			["backpack", "主仓", false, _zone(6, 5, 0, 2, false, BACKPACK)],
		],
		"rig_breacher": [
			["quick_throw", "投掷槽", true, _zone(4, 2, 0, 0, true, QUICK_THROW)],
			["quick_mag", "弹匣槽", true, _zone(2, 2, 4, 0, true, QUICK_MAG)],
			["quick_med", "医疗槽", true, _zone(2, 2, 6, 0, true, QUICK_MED)],
			["backpack", "主仓", false, _zone(8, 4, 0, 2, false, BACKPACK)],
		],
		"rig_medic": [
			["quick_med", "医疗槽", true, _zone(4, 2, 0, 0, true, QUICK_MED)],
			["quick_mag", "弹匣槽", true, _zone(2, 2, 4, 0, true, QUICK_MAG)],
			["quick_throw", "投掷槽", true, _zone(2, 2, 6, 0, true, QUICK_THROW)],
			["backpack", "主仓", false, _zone(8, 5, 0, 2, false, BACKPACK)],
		],
	}
	for rid in RIG_IDS:
		var tpl: Dictionary = m.rig_template(rid)
		var item: Dictionary = Items.rig(rid)
		var want: Vector2i = SIZES[rid]
		var cols := int(tpl.get("cols", 0))
		var rows := int(tpl.get("rows", 0))
		_check(String(tpl.get("name", "")) == String(NAMES[rid]) and String(item.get("name", "")) == String(NAMES[rid]), "胸挂 %s 名称双表一致" % rid, "%s / %s" % [tpl.get("name", ""), item.get("name", "")])
		_check(Vector2i(cols, rows) == want, "胸挂 %s 尺寸 %s" % [rid, str(want)], "%dx%d" % [cols, rows])
		var q: Array = QUOTAS[rid]
		_check(int(item.get("max_magazines", -1)) == int(q[0]) and int(item.get("max_throwables", -1)) == int(q[1]) and int(item.get("max_medical", -1)) == int(q[2]), "胸挂 %s 物品配额未漂移" % rid, str(item))
		var zones: Array = tpl.get("zones", [])
		var quicks := 0
		var seen := {}
		var by_id := {}
		for raw in zones:
			var z: Dictionary = raw
			var zid := String(z.get("id", ""))
			_check(not by_id.has(zid), "胸挂 %s 分区 id 唯一 %s" % [rid, zid])
			by_id[zid] = z
			if bool(z.get("quick", false)):
				quicks += 1
			var zx := int(z.get("x", -1))
			var zy := int(z.get("y", -1))
			var zw := int(z.get("w", 0))
			var zh := int(z.get("h", 0))
			_check(zx >= 0 and zy >= 0 and zw > 0 and zh > 0 and zx + zw <= cols and zy + zh <= rows, "胸挂 %s 分区 %s 在网格内" % [rid, zid], str(z))
			for yy in range(zy, zy + zh):
				for xx in range(zx, zx + zw):
					var cell := Vector2i(xx, yy)
					_check(not seen.has(cell), "胸挂 %s 格 %s 不重叠" % [rid, str(cell)], "%s vs %s" % [seen.get(cell, ""), zid])
					seen[cell] = zid
		_check(quicks == int(QUICK_COUNTS[rid]), "胸挂 %s 快速槽数量" % rid, str(quicks))
		_check(seen.size() == cols * rows and by_id.has("backpack"), "胸挂 %s 分区铺满全网格" % rid, "%d/%d" % [seen.size(), cols * rows])
		if expected_zones.has(rid):
			var specs: Array = expected_zones[rid]
			_check(by_id.size() == specs.size(), "胸挂 %s 分区数 %d" % [rid, specs.size()], str(by_id.keys()))
			for raw in specs:
				var row: Array = raw
				var zid := String(row[0])
				var got: Dictionary = by_id.get(zid, {})
				var details := {"x": int(got.get("x", -1)), "y": int(got.get("y", -1)), "w": int(got.get("w", 0)), "h": int(got.get("h", 0)), "quick": bool(got.get("quick", false)), "accept": got.get("accept", [])}
				_check(String(got.get("name", "")) == String(row[1]) and details == (row[3] as Dictionary), "胸挂 %s 分区 %s 几何/名称/类别" % [rid, zid], str(details))
		var setr: Dictionary = m.set_rig(rid)
		_check(bool(setr.get("ok", false)) and m.grid_size() == want and m.current_rig() == rid, "胸挂 %s set_rig 生效" % rid, str(setr))
	var recon: Dictionary = Items.rig("rig_recon")
	_check(is_equal_approx(float(recon.get("weight", 0.0)), 0.38) and int(recon.get("price", 0)) == 420 and is_equal_approx(float(recon.get("ergo_penalty", 0.0)), 0.01), "侦察腰封重量/价格/操控代价", str(recon))
	var breacher: Dictionary = Items.rig("rig_breacher")
	_check(is_equal_approx(float(breacher.get("weight", 0.0)), 0.92) and int(breacher.get("price", 0)) == 950 and is_equal_approx(float(breacher.get("ergo_penalty", 0.0)), 0.05), "破门胸挂重量/价格/操控代价", str(breacher))
	var medic: Dictionary = Items.rig("rig_medic")
	_check(is_equal_approx(float(medic.get("weight", 0.0)), 0.95) and int(medic.get("price", 0)) == 1000 and is_equal_approx(float(medic.get("ergo_penalty", 0.0)), 0.04), "战地救护胸挂重量/价格/操控代价", str(medic))

func _can(m, key: String, cell: Vector2i, want: bool, label: String) -> void:
	var got: bool = m.can_place(key, cell, 0, "__occupied_probe__")
	_check(got == want, label, "key=%s cell=%s got=%s" % [key, str(cell), str(got)])

func _blank(rig: String, with_throw: bool):
	var m = InventoryModelScript.new()
	var extras: Array = EXTRAS.duplicate(true)
	if not with_throw:
		extras = extras.filter(func(e: Dictionary) -> bool: return String(e.get("key", "")) != "qa:throw_big")
	var res: Dictionary = m.set_rig(rig)
	m.set_extras(extras)
	m.replace_counts({"bloodbag": 3, "ammo_556_m855": 2, "wire_obstacle": 2, "c4_charge": 2, "medkit": 1})
	_check(bool(res.get("ok", false)) and m.current_rig() == rig and m.placed_keys().is_empty(), "%s 空网格与额外物资卡初始化" % rig, str(res))
	return m

func _check_placement() -> void:
	var r = _blank("rig_recon", false)
	_check(r.grid_size() == Vector2i(6, 7), "侦察腰封 6×7")
	_can(r, "mag:qa_big", Vector2i(0, 0), true, "侦察腰封弹匣快取可放 4×2")
	_can(r, "mag:qa_big", Vector2i(0, 1), false, "侦察腰封弹匣快取拒绝纵向跨入主仓")
	_can(r, "mag:qa_big", Vector2i(1, 0), false, "侦察腰封弹匣快取拒绝横向越界")
	_can(r, "bloodbag", Vector2i(4, 0), true, "侦察腰封 2×2 血袋放医疗快取 (4,0)")
	_can(r, "bloodbag", Vector2i(4, 1), false, "侦察腰封血袋拒绝纵向跨越医疗快取")
	_can(r, "bloodbag", Vector2i(5, 0), false, "侦察腰封血袋拒绝横向越界")
	_can(r, "bloodbag", Vector2i(0, 0), false, "侦察腰封血袋不能进弹匣快取")
	_can(r, "bloodbag", Vector2i(0, 2), true, "侦察腰封血袋可放主仓")
	_can(r, "ammo_556_m855", Vector2i(0, 0), true, "侦察腰封实弹可放弹匣快取")
	_can(r, "ammo_556_m855", Vector2i(0, 0), true, "侦察腰封空盘弹匣位可放")
	_can(r, "c4_charge", Vector2i(0, 0), false, "侦察腰封任务物品不可进弹匣快取")
	_can(r, "c4_charge", Vector2i(0, 2), true, "侦察腰封任务物品可进主仓")
	_check(r.place("mag:qa_big", Vector2i(0, 0)), "侦察腰封实际放下 4×2 弹匣")
	_can(r, "ammo_556_m855", Vector2i(0, 0), false, "侦察腰封已占用格拒绝再放")
	_check(r.place("bloodbag", Vector2i(4, 0)), "侦察腰封实际放下 2×2 血袋")
	var bp: Dictionary = r.piece("bloodbag")
	_check(int(bp.get("w", 0)) == 2 and int(bp.get("h", 0)) == 2 and bp.get("cell", Vector2i(-1, -1)) == Vector2i(4, 0), "侦察腰封血袋落格记录", str(bp))

	var b = _blank("rig_breacher", true)
	_check(b.grid_size() == Vector2i(8, 6), "破门胸挂 8×6")
	_can(b, "qa:throw_big", Vector2i(0, 0), true, "破门胸挂 4×2 投掷快取放满")
	_can(b, "qa:throw_big", Vector2i(1, 0), false, "破门胸挂投掷快取拒绝横向越界")
	_can(b, "qa:throw_big", Vector2i(0, 1), false, "破门胸挂投掷快取拒绝纵向跨入弹匣槽")
	_can(b, "qa:throw_big", Vector2i(4, 0), false, "破门胸挂投掷物不能进弹匣快取")
	_can(b, "qa:throw_big", Vector2i(0, 2), true, "破门胸挂投掷物可放主仓")
	_can(b, "wire_obstacle", Vector2i(0, 0), true, "破门胸挂部署物进投掷快取")
	_can(b, "wire_obstacle", Vector2i(3, 0), false, "破门胸挂部署物不可越界进相邻槽")
	_can(b, "wire_obstacle", Vector2i(0, 1), true, "破门胸挂 2×1 部署物占投掷槽第二行")
	_can(b, "mag:qa_big", Vector2i(4, 0), false, "破门胸挂 4×2 大弹匣放不下 2×2 槽")
	_can(b, "mag:qa_small", Vector2i(4, 0), true, "破门胸挂 2×2 弹匣放弹匣快取")
	_can(b, "mag:qa_small", Vector2i(6, 0), false, "破门胸挂弹匣不能进医疗快取")
	_can(b, "mag:qa_small", Vector2i(4, 1), false, "破门胸挂弹匣快取拒绝跨行")
	_can(b, "ammo_556_m855", Vector2i(4, 0), true, "破门胸挂实弹进弹匣快取")
	_can(b, "bloodbag", Vector2i(6, 0), true, "破门胸挂血袋进 2×2 医疗快取")
	_can(b, "bloodbag", Vector2i(4, 0), false, "破门胸挂血袋不能进弹匣快取")
	_can(b, "bloodbag", Vector2i(5, 0), false, "破门胸挂血袋拒绝医疗槽横向越界")
	_can(b, "c4_charge", Vector2i(0, 2), true, "破门胸挂任务物品进主仓")
	_can(b, "c4_charge", Vector2i(7, 1), false, "破门胸挂任务物品不可越界进主仓")
	_check(b.place("qa:throw_big", Vector2i(0, 0)), "破门胸挂实际放下 4×2 投掷快取物")
	_can(b, "wire_obstacle", Vector2i(0, 0), false, "破门胸挂大投掷物占格后拒绝重叠")
	_check(b.place("wire_obstacle", Vector2i(0, 2)), "破门胸挂主仓放部署物")
	_check(b.place("mag:qa_small", Vector2i(4, 0)) and b.place("bloodbag", Vector2i(6, 0)), "破门胸挂三个快取槽可同时装物")
	var pb: Dictionary = b.piece("qa:throw_big")
	_check(int(pb.get("w", 0)) == 4 and int(pb.get("h", 0)) == 2 and String(pb.get("kind", "")) == "throwable", "破门胸挂大投掷物实际尺寸与类别", str(pb))
	_check(b.placed_keys().size() == 4 and b.piece("bloodbag").has("cell") and b.piece("mag:qa_small").has("cell"), "破门胸挂四种物资全部落格", str(b.placed_keys()))

	var c = _blank("rig_medic", false)
	_check(c.grid_size() == Vector2i(8, 7), "战地救护胸挂 8×7")
	_can(c, "qa:med_big", Vector2i(0, 0), true, "战地救护胸挂 4×2 医疗快取放满")
	_can(c, "qa:med_big", Vector2i(1, 0), false, "战地救护胸挂医疗快取拒绝横向越界")
	_can(c, "qa:med_big", Vector2i(4, 0), false, "战地救护胸挂医疗物不能进弹匣快取")
	_can(c, "qa:med_big", Vector2i(0, 2), true, "战地救护胸挂大医疗物可放主仓")
	_can(c, "bloodbag", Vector2i(2, 0), true, "战地救护胸挂血袋放医疗快取右侧")
	_can(c, "bloodbag", Vector2i(3, 0), false, "战地救护胸挂血袋拒绝跨槽越界")
	_can(c, "mag:qa_small", Vector2i(4, 0), true, "战地救护胸挂 2×2 弹匣放弹匣快取")
	_can(c, "mag:qa_small", Vector2i(6, 0), false, "战地救护胸挂弹匣不能进投掷快取")
	_can(c, "mag:qa_small", Vector2i(4, 1), false, "战地救护胸挂弹匣快取拒绝跨行")
	_can(c, "wire_obstacle", Vector2i(6, 0), true, "战地救护胸挂部署物进投掷快取")
	_can(c, "wire_obstacle", Vector2i(6, 1), true, "战地救护胸挂 2×1 部署物占投掷快取第二行")
	_can(c, "wire_obstacle", Vector2i(7, 0), false, "战地救护胸挂部署物拒绝越出网格右缘")
	_can(c, "wire_obstacle", Vector2i(0, 1), false, "战地救护胸挂部署物不能进医疗快取")
	_can(c, "c4_charge", Vector2i(0, 2), true, "战地救护胸挂任务物品进主仓")
	_check(c.place("bloodbag", Vector2i(2, 0)) and c.place("mag:qa_small", Vector2i(4, 0)) and c.place("wire_obstacle", Vector2i(6, 0)) and c.place("c4_charge", Vector2i(0, 2)), "战地救护胸挂四槽同时实际摆放")
	_check(c.placed_keys().size() == 4, "战地救护胸挂四种物资全部落格", str(c.placed_keys()))

func _check_switching() -> void:
	var m = InventoryModelScript.new()
	m.replace_counts({"bloodbag": 1, "medkit": 1})
	var r1: Dictionary = m.reconcile("rig_recon")
	var bp: Dictionary = m.piece("bloodbag")
	var mk: Dictionary = m.piece("medkit")
	_check(bool(r1.get("ok", false)) and m.grid_size() == Vector2i(6, 7), "换侦察腰封重排成功", str(r1))
	_check(bp.get("cell", Vector2i(-1, -1)) == Vector2i(4, 0) and mk.get("cell", Vector2i(-1, -1)) == Vector2i(0, 2), "换侦察腰封血袋进医疗快取、急救包进主仓", "%s / %s" % [str(bp), str(mk)])
	var r2: Dictionary = m.set_rig("rig_breacher")
	bp = m.piece("bloodbag")
	mk = m.piece("medkit")
	_check(bool(r2.get("ok", false)) and m.grid_size() == Vector2i(8, 6) and m.unfit_keys().is_empty(), "侦察腰封换破门胸挂全部保留", str(r2))
	_check(bp.get("cell", Vector2i(-1, -1)) == Vector2i(6, 0) and int(mk.get("cell", Vector2i(-1, -1)).y) >= 2, "换破门胸挂血袋重排到医疗快取、急救包留主仓", "%s / %s" % [str(bp), str(mk)])
	var r3: Dictionary = m.set_rig("rig_medic")
	bp = m.piece("bloodbag")
	mk = m.piece("medkit")
	_check(bool(r3.get("ok", false)) and m.grid_size() == Vector2i(8, 7) and m.unfit_keys().is_empty(), "破门胸挂换战地救护胸挂全部保留", str(r3))
	_check(bp.get("cell", Vector2i(-1, -1)) == Vector2i(0, 0) and int(mk.get("cell", Vector2i(-1, -1)).y) >= 2, "换战地救护胸挂血袋重排到医疗快取、急救包留主仓", "%s / %s" % [str(bp), str(mk)])

func _check_game_state() -> void:
	var old := String(GameState.rig_id)
	for raw in [["rig_recon", 4, 3, 30, 3, 420, "侦察腰封"], ["rig_breacher", 4, 10, 34, 8, 950, "破门胸挂"], ["rig_medic", 4, 4, 64, 4, 1000, "战地救护胸挂"]]:
		var spec: Array = raw
		var rid := String(spec[0])
		GameState.set_rig(rid)
		_check(String(GameState.rig_id) == rid and String(GameState.player_loadout.rig_id) == rid, "GameState.set_rig 接受 %s" % rid, String(GameState.rig_id))
		_check(GameState.max_magazines() == int(spec[1]) and GameState.max_throwables() == int(spec[2]) and GameState.max_medical_carry() == int(spec[3]) and GameState.support_carry_limit() == int(spec[4]), "%s GameState 四项配额" % rid, "%d/%d/%d/%d" % [GameState.max_magazines(), GameState.max_throwables(), GameState.max_medical_carry(), GameState.support_carry_limit()])
		_check(GameState.gear_kind(rid) == "rig" and int(GameState.gear_price(rid)) == int(spec[5]) and GameState.gear_label(rid) == String(spec[6]), "%s 门禁类别/买断价/名称" % rid, "%s/%d/%s" % [GameState.gear_kind(rid), int(GameState.gear_price(rid)), GameState.gear_label(rid)])
	GameState.set_rig("rig_nope")
	_check(String(GameState.rig_id) == "rig_medic", "未知胸挂被 GameState 拒绝且保持原值", String(GameState.rig_id))
	GameState.set_rig(old)

func _check_upgrade_and_tooltips() -> void:
	var old_unlock_all := bool(GameState.unlock_all)
	GameState.unlock_all = false
	_check(not GameState.armory_active(), "升级门禁回归处于非全解锁模式")
	var p = GameState.profile
	p.level = 1
	p.xp = 0
	p.unlocked.clear()
	p.quests.clear()
	for raw in [["gear_rig_recon", "侦察腰封", 1, "", "rig_recon"], ["gear_rig_breacher", "破门胸挂", 2, "gear_rig_light", "rig_breacher"], ["gear_rig_medic", "战地救护胸挂", 2, "gear_rig_light", "rig_medic"]]:
		var spec: Array = raw
		var n: Dictionary = p.node_def(String(spec[0]))
		_check(not n.is_empty() and String(n.get("name", "")) == String(spec[1]) and int(n.get("cost", 0)) == int(spec[2]) and String(n.get("needs", "")) == String(spec[3]) and String(n.get("kind", "")) == "rig" and String(n.get("target", "")) == String(spec[4]), "升级树节点 %s 定义" % spec[0], str(n))
		_check(p.node_price(String(spec[0])) == int(spec[2]) * 1500, "节点 %s 美金标价" % spec[0], str(p.node_price(String(spec[0]))))
	GameState.credits = 0
	_check(not p.can_unlock("gear_rig_recon") and not p.unlock("gear_rig_recon"), "零美金不能解锁侦察腰封")
	GameState.credits = 1500
	_check(p.can_unlock("gear_rig_recon") and p.unlock("gear_rig_recon") and p.has("gear_rig_recon") and int(GameState.credits) == 0, "解锁侦察腰封扣 $1500", "credits=%d unlocked=%s" % [int(GameState.credits), str(p.unlocked)])
	GameState.credits = 7000
	_check(not p.can_unlock("gear_rig_breacher") and not p.unlock("gear_rig_breacher") and int(GameState.credits) == 7000, "未解锁轻型胸挂时不能跳级解锁破门胸挂", "credits=%d" % int(GameState.credits))
	_check(p.unlock("gear_rig_light") and p.has("gear_rig_light") and int(GameState.credits) == 5500, "解锁轻型胸挂扣 $1500", "credits=%d" % int(GameState.credits))
	_check(p.can_unlock("gear_rig_breacher") and p.unlock("gear_rig_breacher") and p.has("gear_rig_breacher") and int(GameState.credits) == 2500, "轻型前置完成后解锁破门胸挂扣 $3000", "credits=%d unlocked=%s" % [int(GameState.credits), str(p.unlocked)])
	_check(not p.can_unlock("gear_rig_medic") and not p.unlock("gear_rig_medic") and int(GameState.credits) == 2500, "余额不足不能解锁战地救护胸挂")
	GameState.credits = 8000
	_check(p.can_unlock("gear_rig_medic") and p.unlock("gear_rig_medic") and p.has("gear_rig_medic") and int(GameState.credits) == 5000, "解锁战地救护胸挂扣 $3000", "credits=%d" % int(GameState.credits))
	GameState.owned_gear.clear()
	GameState.credits = 10000
	_check(GameState.gear_unlocked("rig_recon") and not GameState.gear_available("rig_recon") and not GameState.buy_gear("rig_nope"), "新胸挂解锁后仍需买断，未知胸挂拒绝")
	var buy_recon_ok: bool = GameState.buy_gear("rig_recon")
	_check(buy_recon_ok and GameState.gear_available("rig_recon") and GameState.owned_gear.has("rig_recon") and int(GameState.credits) == 9580, "买断侦察腰封扣 $420 并可用", "credits=%d" % int(GameState.credits))
	var buy_breacher_ok: bool = GameState.buy_gear("rig_breacher")
	_check(buy_breacher_ok and GameState.gear_available("rig_breacher") and GameState.owned_gear.has("rig_breacher") and int(GameState.credits) == 8630, "买断破门胸挂扣 $950 并可用", "credits=%d" % int(GameState.credits))
	var buy_medic_ok: bool = GameState.buy_gear("rig_medic")
	_check(buy_medic_ok and GameState.gear_available("rig_medic") and GameState.owned_gear.has("rig_medic") and int(GameState.credits) == 7630, "买断战地救护胸挂扣 $1000 并可用", "credits=%d" % int(GameState.credits))

	p.unlocked.clear()
	GameState.credits = 0
	var view = UpgradeTreeViewScript.new()
	add_child(view)
	await get_tree().process_frame
	view.refresh()
	var btn_recon := view.node_button("gear_rig_recon") as Button
	var btn_breacher := view.node_button("gear_rig_breacher") as Button
	var btn_medic := view.node_button("gear_rig_medic") as Button
	var btn_light := view.node_button("gear_rig_light") as Button
	_check(btn_recon != null and btn_breacher != null and btn_medic != null and btn_light != null, "升级树实际渲染三款新胸挂按钮")
	if btn_recon != null and btn_breacher != null and btn_medic != null and btn_light != null:
		var desc_recon := "解锁侦察腰封（整件 6×7 网格、6×5 主仓，贴腰低轮廓）"
		var desc_breacher := "解锁破门胸挂（8×6 网格、4×2 投掷快取，投掷上限 10）"
		var desc_medic := "解锁战地救护胸挂（8×7 网格、4×2 医疗快取，医疗上限 64 格）"
		var desc_light := "解锁轻型胸挂（4 个弹匣位、32 格医疗位）"
		_check(btn_recon.disabled and btn_recon.tooltip_text.contains(desc_recon) and btn_recon.tooltip_text.contains("缺少：") and btn_recon.tooltip_text.contains("$1500"), "零美金时侦察腰封禁用且悬停说明缺 $1500", btn_recon.tooltip_text)
		_check(btn_breacher.disabled and btn_breacher.tooltip_text.contains("缺少：") and btn_breacher.tooltip_text.contains("$3000") and btn_breacher.tooltip_text.contains("前置 轻型胸挂"), "零美金时破门胸挂悬停列出价格与轻型前置", btn_breacher.tooltip_text)
		GameState.credits = 5000
		view.refresh()
		_check(not btn_recon.disabled and btn_recon.tooltip_text == desc_recon, "可解锁时侦察腰封按钮启用并悬停显示说明", "%s / %s" % [str(btn_recon.disabled), btn_recon.tooltip_text])
		_check(btn_breacher.disabled and btn_breacher.tooltip_text.contains("缺少：") and btn_breacher.tooltip_text.contains("前置 轻型胸挂") and not btn_breacher.tooltip_text.contains("$3000"), "美金足够但缺前置时破门胸挂只提示轻型胸挂", btn_breacher.tooltip_text)
		_check(btn_medic.disabled and btn_medic.tooltip_text.contains("缺少：") and btn_medic.tooltip_text.contains("前置 轻型胸挂") and not btn_medic.tooltip_text.contains("$3000"), "美金足够但缺前置时战地救护胸挂只提示轻型胸挂", btn_medic.tooltip_text)
		_check(p.unlock("gear_rig_light"), "UI验证前解锁轻型胸挂")
		view.refresh()
		_check(btn_light.disabled and btn_light.text.begins_with("✓") and btn_light.tooltip_text == desc_light, "已解锁轻型胸挂悬停仍显示节点说明", btn_light.tooltip_text)
		_check(not btn_breacher.disabled and btn_breacher.tooltip_text == desc_breacher, "解锁轻型后破门胸挂可购买并悬停显示说明", "%s / %s" % [str(btn_breacher.disabled), btn_breacher.tooltip_text])
		_check(not btn_medic.disabled and btn_medic.tooltip_text == desc_medic, "解锁轻型且余额足够时战地救护胸挂可购买并悬停显示说明", "%s / %s" % [str(btn_medic.disabled), btn_medic.tooltip_text])
		_check(p.unlock("gear_rig_medic"), "UI验证前解锁战地救护胸挂")
		view.refresh()
		_check(btn_medic.disabled and btn_medic.tooltip_text == desc_medic, "已解锁战地救护胸挂悬停仍显示节点说明", btn_medic.tooltip_text)
		_check(btn_breacher.disabled and btn_breacher.tooltip_text.contains("缺少：") and btn_breacher.tooltip_text.contains("$3000") and not btn_breacher.tooltip_text.contains("前置"), "余额不足时破门胸挂悬停只提示还差 $3000", btn_breacher.tooltip_text)
	view.queue_free()
	await get_tree().process_frame
	GameState.unlock_all = old_unlock_all
