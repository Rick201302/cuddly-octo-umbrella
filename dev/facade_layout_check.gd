extends Node3D

## 逐窗立面布置自检：真的调用 TileKit.build 摆临城/远郊实际地图里的房屋，验证
##   1. 同位置同种子重建，立面件签名完全一致；
##   2. AC/阳台只挂在标准窗下，不碰店窗、不沉到楼面以下；
##   3. 逐窗散列 + 每层每立面共享预算真的生效，不是整栋统一全有/全无。
## 只读我们生成的 facade_id / facade_kind 元数据与网格包围盒，不依赖 GLB 内部
## 材质名、节点数或节点命名。用法：
##   godot --headless --path . res://dev/facade_layout_check.tscn

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const TileKitScript := preload("res://scripts/game/tile_kit.gd")

const MAP_NAMES: Array = ["临城街区_medium", "远郊长街"]
const HOUSE_IDS: Array = [
	"house_4x4", "house_8x4", "house_8x8", "house_2story", "house_3story", "house_awning",
]
const SAMPLE_PER_TYPE := 4
const GROUND_TOL := 0.02

var _failures := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var samples: Array = await _collect_samples()
	if samples.is_empty():
		_fail("没有收集到房屋样本")
		get_tree().quit(2)
		return
	print("FACADE: 收集 %d 栋真实地图房屋（临城 + 远郊，最多每图每型 %d 栋）" % [
		samples.size(), SAMPLE_PER_TYPE])
	var records: Array = []
	var kit_a = TileKitScript.new()
	var kit_b = TileKitScript.new()
	for sample: Dictionary in samples:
		var rec_a := _run_sample(kit_a, sample)
		if not rec_a.is_empty():
			records.append(rec_a)
		var rec_b := _run_sample(kit_b, sample)
		if rec_b.is_empty():
			continue
		if String(rec_a.get("signature", "")) != String(rec_b.get("signature", "")):
			_fail("%s 同位置同种子两次生成不一致" % String(sample["label"]))
	_check_aggregate(records)
	if _failures == 0:
		print("FACADE: 全部通过，失败 0")
	else:
		print("FACADE: 失败 %d（上面最多列前 40 条；同时重建也会失败）" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


func _fail(message: String) -> void:
	_failures += 1
	if _failures <= 40:
		push_error("FACADE: " + message)


func _walk(node: Node) -> Array:
	var out: Array = []
	var stack: Array = [node]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		out.append(n)
		for c in n.get_children():
			stack.append(c)
	return out


func _even_pick(entries: Array, limit: int) -> Array:
	var n := entries.size()
	if n <= limit:
		return entries.duplicate()
	var out: Array = []
	for i in limit:
		var idx := int(roundf(float(i) * float(n - 1) / float(maxi(limit - 1, 1))))
		out.append(entries[idx])
	return out


## 用建图器的真实朝向纠正结果从两个预设图取样本；位置公式与 grid_map_builder 一致。
func _collect_samples() -> Array:
	var samples: Array = []
	for map_name in MAP_NAMES:
		var data: Dictionary = MapStoreScript.load_named(map_name)
		if data.is_empty():
			_fail("读不到地图 %s" % map_name)
			continue
		var grid = GridMapBuilderScript.new()
		grid.name = "MapRef"
		add_child(grid)
		grid.configure(data)
		grid.build()
		for _i in 3:
			await get_tree().physics_frame
		var cell := float(data.get("cell", TileDefsScript.CELL))
		var cols := int(data.get("cols", 16))
		var rows := int(data.get("rows", 16))
		var origin := Vector3(-float(cols) * cell * 0.5, 0.0, -float(rows) * cell * 0.5)
		var by_id: Dictionary = {}
		var tiles: Array = data.get("tiles", [])
		for ti in tiles.size():
			var entry: Dictionary = tiles[ti]
			var hid := String(entry.get("id", ""))
			if not HOUSE_IDS.has(hid):
				continue
			if not by_id.has(hid):
				by_id[hid] = []
			var arr: Array = by_id[hid]
			arr.append({"ti": ti, "entry": entry})
		for hid in HOUSE_IDS:
			if not by_id.has(hid):
				continue
			var picks: Array = _even_pick(by_id[hid], SAMPLE_PER_TYPE)
			for pk: Dictionary in picks:
				var entry: Dictionary = pk["entry"]
				var gx := int(entry.get("x", 0))
				var gz := int(entry.get("y", 0))
				var rot := int(entry.get("rot", 0))
				rot = int(grid.call("_fix_front_rotation", hid, gx, gz, rot, int(pk["ti"])))
				var fp: Vector2i = TileDefsScript.footprint(hid)
				if rot % 2 == 1:
					fp = Vector2i(fp.y, fp.x)
				var pos := origin + Vector3(
					(float(gx) + float(fp.x) * 0.5) * cell, 0.0,
					(float(gz) + float(fp.y) * 0.5) * cell)
				samples.append({
					"id": hid,
					"map": map_name,
					"cell": Vector2i(gx, gz),
					"pos": pos,
					"rot": rot,
					"label": "%s/%s@%d,%d(rot%d)" % [map_name, hid, gx, gz, rot],
				})
		grid.free()
	return samples


func _run_sample(kit, sample: Dictionary) -> Dictionary:
	var holder := Node3D.new()
	holder.name = "FacadeSample"
	add_child(holder)
	var pos: Vector3 = sample["pos"]
	var meta: Dictionary = kit.build(holder, String(sample["id"]), pos, float(sample["rot"]) * PI * 0.5)
	var node := meta.get("node", null) as Node3D
	if node == null:
		_fail("%s TileKit.build 没有返回节点" % String(sample["label"]))
		holder.free()
		return {}
	var out := _analyze_house(kit, node, sample)
	out["signature"] = _facade_signature(node)
	holder.free()
	return out


## 立面件签名：只取我们打标签的窗/装饰件，量化局部位置与朝向；排序后与节点顺序无关。
func _facade_signature(house: Node) -> String:
	var parts: Array = []
	for n in _walk(house):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if not mi.has_meta("facade_id"):
			continue
		var fid := String(mi.get_meta("facade_id"))
		if fid != "window_surround" and fid != "shop_front" and fid != "ac_unit" and fid != "balcony":
			continue
		var p := mi.position
		var r := mi.rotation
		parts.append("%s/%s|%d|%d|%d|%d,%d,%d|%d,%d,%d" % [
			fid, String(mi.get_meta("facade_kind", "")),
			int(mi.get_meta("facade_side", -1)),
			int(mi.get_meta("facade_floor", -1)),
			int(mi.get_meta("facade_window_index", -1)),
			roundi(p.x * 1000.0), roundi(p.y * 1000.0), roundi(p.z * 1000.0),
			roundi(r.x * 1000.0), roundi(r.y * 1000.0), roundi(r.z * 1000.0),
		])
	parts.sort()
	var out := ""
	for part in parts:
		out += String(part) + "\n"
	return out


func _key(side: int, floor_i: int, window_index: int) -> String:
	return "%d:%d:%d" % [side, floor_i, window_index]


## 一栋房子的真实生成结果：检查元数据/几何/预算，返回可汇总的标量记录（不持有节点）。
func _analyze_house(kit, house: Node3D, sample: Dictionary) -> Dictionary:
	var label := String(sample["label"])
	var window_nodes: Dictionary = {}
	var shop_nodes: Dictionary = {}
	var decos: Array = []
	for n in _walk(house):
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if not mi.has_meta("facade_id"):
			continue
		var fid := String(mi.get_meta("facade_id"))
		if fid != "window_surround" and fid != "shop_front" and fid != "ac_unit" and fid != "balcony":
			continue
		if not mi.has_meta("facade_kind") or not mi.has_meta("facade_side") 				or not mi.has_meta("facade_floor") or not mi.has_meta("facade_window_index"):
			_fail("%s %s 缺少立面元数据" % [label, fid])
			continue
		var kind := String(mi.get_meta("facade_kind"))
		var side := int(mi.get_meta("facade_side"))
		var fl := int(mi.get_meta("facade_floor"))
		var idx := int(mi.get_meta("facade_window_index"))
		if side < 0 or side > 3 or fl < 0 or idx < 0:
			_fail("%s %s 元数据范围非法 side=%d floor=%d idx=%d" % [label, fid, side, fl, idx])
			continue
		var key := _key(side, fl, idx)
		if fid == "window_surround":
			if kind != "standard":
				_fail("%s 标准窗节点 facade_kind=%s" % [label, kind])
			if window_nodes.has(key):
				_fail("%s 标准窗键重复 %s" % [label, key])
			window_nodes[key] = mi
		elif fid == "shop_front":
			if kind != "shop":
				_fail("%s 店窗节点 facade_kind=%s" % [label, kind])
			if shop_nodes.has(key):
				_fail("%s 店窗键重复 %s" % [label, key])
			shop_nodes[key] = mi
		else:
			decos.append({"mi": mi, "id": fid, "key": key})
	# 店窗必须真的落地且原点贴墙段底（楼面 y=0），旧 bug 会挂到窗心中点。
	for key in shop_nodes:
		var smi: MeshInstance3D = shop_nodes[key]
		if absf(smi.position.y) > 0.02:
			_fail("%s shop_front 原点未贴楼面 y=%.3f" % [label, smi.position.y])
	if String(sample["id"]) == "house_awning" and shop_nodes.is_empty():
		_fail("%s house_awning 没有生成 shop_front（大橱窗仍不可达）" % label)

	var std_floor: Dictionary = {}
	var std_side_floor: Dictionary = {}
	var ac_floor: Dictionary = {}
	var bal_floor: Dictionary = {}
	var ac_side_floor: Dictionary = {}
	var bal_side_floor: Dictionary = {}
	var ac_total := 0
	var bal_total := 0
	var eligible_balcony := 0
	for key in window_nodes:
		var wmi: MeshInstance3D = window_nodes[key]
		var fl := int(wmi.get_meta("facade_floor"))
		var side := int(wmi.get_meta("facade_side"))
		std_floor[fl] = int(std_floor.get(fl, 0)) + 1
		var sf := "%d:%d" % [fl, side]
		std_side_floor[sf] = int(std_side_floor.get(sf, 0)) + 1
		if fl > 0:
			eligible_balcony += 1

	for d in decos:
		var mi: MeshInstance3D = d["mi"]
		var fid := String(d["id"])
		var key := String(d["key"])
		var kind := String(mi.get_meta("facade_kind", ""))
		var side := int(mi.get_meta("facade_side", -1))
		var fl := int(mi.get_meta("facade_floor", -1))
		if kind != "standard":
			_fail("%s %s 挂在 facade_kind=%s 的窗上" % [label, fid, kind])
		if shop_nodes.has(key):
			_fail("%s %s 侵入店窗键 %s" % [label, fid, key])
		if not window_nodes.has(key):
			_fail("%s %s 找不到同键的标准窗 %s" % [label, fid, key])
		if fid == "balcony" and fl <= 0:
			_fail("%s 底层出现了阳台（键 %s）" % [label, key])
		var base_y := 0.0
		if window_nodes.has(key):
			var wmi: MeshInstance3D = window_nodes[key]
			base_y = wmi.position.y - (float(TileKitScript.SILL_H) + float(TileKitScript.WIN_H) * 0.5)
		var box: AABB = mi.transform * mi.get_aabb()
		if box.position.y < base_y - GROUND_TOL:
			_fail("%s %s 沉到楼面以下：底部 %.3f，楼面 %.3f（键 %s）" % [
				label, fid, box.position.y, base_y, key])
		var sf := "%d:%d" % [fl, side]
		if fid == "ac_unit":
			ac_total += 1
			ac_floor[fl] = int(ac_floor.get(fl, 0)) + 1
			ac_side_floor[sf] = int(ac_side_floor.get(sf, 0)) + 1
		else:
			bal_total += 1
			bal_floor[fl] = int(bal_floor.get(fl, 0)) + 1
			bal_side_floor[sf] = int(bal_side_floor.get(sf, 0)) + 1

	# 预算是硬上限：每层合计与每层每个朝向都不能超 1。
	var ac_cap := int(TileKitScript.FACADE_FLOOR_AC_BUDGET)
	var bal_cap := int(TileKitScript.FACADE_FLOOR_BALCONY_BUDGET)
	for fl in std_floor:
		if int(ac_floor.get(fl, 0)) > ac_cap:
			_fail("%s 第 %d 层 AC 数超预算：%d > %d" % [label, fl, int(ac_floor.get(fl, 0)), ac_cap])
		if int(bal_floor.get(fl, 0)) > bal_cap:
			_fail("%s 第 %d 层阳台数超预算：%d > %d" % [label, fl, int(bal_floor.get(fl, 0)), bal_cap])
	for sf in ac_side_floor:
		if int(ac_side_floor[sf]) > ac_cap:
			_fail("%s AC 超出单立面预算 %s：%d" % [label, String(sf), int(ac_side_floor[sf])])
	for sf in bal_side_floor:
		if int(bal_side_floor[sf]) > bal_cap:
			_fail("%s 阳台超出单立面预算 %s：%d" % [label, String(sf), int(bal_side_floor[sf])])
	if int(bal_floor.get(0, 0)) > 0:
		_fail("%s 底层出现 AC/阳台预算计数的阳台" % label)

	# 用同一套公开散列输入复算「若没有预算会有几台」，确认预算确实削掉了超额落件。
	var variant := int(kit.house_variant(sample["pos"], 3))
	var want_ac: Dictionary = {}
	var want_bal: Dictionary = {}
	for key in window_nodes:
		var wmi: MeshInstance3D = window_nodes[key]
		var fl := int(wmi.get_meta("facade_floor"))
		var side := int(wmi.get_meta("facade_side"))
		var idx := int(wmi.get_meta("facade_window_index"))
		if int(kit.call("_facade_roll", variant, side, fl, idx, 0)) % 100 < int(TileKitScript.FACADE_AC_PCT):
			want_ac[fl] = int(want_ac.get(fl, 0)) + 1
		if fl > 0 and int(kit.call("_facade_roll", variant, side, fl, idx, 1)) % 100 < int(TileKitScript.FACADE_BALCONY_PCT):
			want_bal[fl] = int(want_bal.get(fl, 0)) + 1
	var ac_clip := 0
	var bal_clip := 0
	for fl in std_floor:
		var wa := int(want_ac.get(fl, 0))
		var got_a := int(ac_floor.get(fl, 0))
		if got_a != mini(wa, ac_cap):
			_fail("%s 第 %d 层 AC 落件数 %d 与散列/预算预期 %d 不符（原始想要 %d）" % [
				label, fl, got_a, mini(wa, ac_cap), wa])
		if wa > ac_cap:
			ac_clip += 1
		if fl > 0:
			var wb := int(want_bal.get(fl, 0))
			var got_b := int(bal_floor.get(fl, 0))
			if got_b != mini(wb, bal_cap):
				_fail("%s 第 %d 层阳台落件数 %d 与散列/预算预期 %d 不符（原始想要 %d）" % [
					label, fl, got_b, mini(wb, bal_cap), wb])
			if wb > bal_cap:
				bal_clip += 1

	var ac_side_mixed := 0
	var bal_side_mixed := 0
	for fl in std_floor:
		var nstd := int(std_floor[fl])
		var na := int(ac_floor.get(fl, 0))
		var nb := int(bal_floor.get(fl, 0))
		if nstd >= 2 and na > 0 and na < nstd:
			ac_side_mixed += 1
		if nstd >= 2 and nb > 0 and nb < nstd:
			bal_side_mixed += 1
	var ac_floor_diff := false
	var bal_floor_diff := false
	if std_floor.size() >= 2:
		var ac_yes := false
		var ac_no := false
		var bal_yes := false
		var bal_no := false
		for fl in std_floor:
			if int(ac_floor.get(fl, 0)) > 0:
				ac_yes = true
			else:
				ac_no = true
			if int(bal_floor.get(fl, 0)) > 0:
				bal_yes = true
			else:
				bal_no = true
		ac_floor_diff = ac_yes and ac_no
		bal_floor_diff = bal_yes and bal_no

	var std_total := window_nodes.size()
	return {
		"id": String(sample["id"]),
		"standard": std_total,
		"shop": shop_nodes.size(),
		"ac": ac_total,
		"balcony": bal_total,
		"eligible_balcony": eligible_balcony,
		"ac_side_mixed": ac_side_mixed,
		"bal_side_mixed": bal_side_mixed,
		"ac_floor_diff": ac_floor_diff,
		"bal_floor_diff": bal_floor_diff,
		"ac_clip": ac_clip,
		"bal_clip": bal_clip,
	}


func _check_aggregate(records: Array) -> void:
	var std_total := 0
	var shop_total := 0
	var ac_total := 0
	var bal_total := 0
	var ac_partial_houses := 0
	var bal_partial_houses := 0
	var ac_absent_std_houses := 0
	var bal_absent_eligible_houses := 0
	var ac_side_mixed_floors := 0
	var bal_side_mixed_floors := 0
	var ac_floor_diff_houses := 0
	var bal_floor_diff_houses := 0
	var ac_clip_floors := 0
	var bal_clip_floors := 0
	var ac_types_with: Dictionary = {}
	var bal_types_with: Dictionary = {}
	var std_types_with: Dictionary = {}
	var types: Dictionary = {}
	for r in records:
		var id := String(r["id"])
		var nstd := int(r["standard"])
		var nac := int(r["ac"])
		var nbal := int(r["balcony"])
		var nelig := int(r["eligible_balcony"])
		std_total += nstd
		shop_total += int(r["shop"])
		ac_total += nac
		bal_total += nbal
		ac_side_mixed_floors += int(r["ac_side_mixed"])
		bal_side_mixed_floors += int(r["bal_side_mixed"])
		ac_clip_floors += int(r["ac_clip"])
		bal_clip_floors += int(r["bal_clip"])
		if bool(r["ac_floor_diff"]):
			ac_floor_diff_houses += 1
		if bool(r["bal_floor_diff"]):
			bal_floor_diff_houses += 1
		if not types.has(id):
			types[id] = {"n": 0, "std": 0, "shop": 0, "ac": 0, "bal": 0, "ac_houses": 0}
		var t: Dictionary = types[id]
		t["n"] = int(t["n"]) + 1
		t["std"] = int(t["std"]) + nstd
		t["shop"] = int(t["shop"]) + int(r["shop"])
		t["ac"] = int(t["ac"]) + nac
		t["bal"] = int(t["bal"]) + nbal
		if nstd > 0:
			std_types_with[id] = true
			if nac > 0:
				ac_types_with[id] = true
				t["ac_houses"] = int(t["ac_houses"]) + 1
			else:
				ac_absent_std_houses += 1
			if nac > 0 and nac < nstd:
				ac_partial_houses += 1
		if nelig > 0:
			if nbal > 0:
				bal_types_with[id] = true
			else:
				bal_absent_eligible_houses += 1
			if nbal > 0 and nbal < nelig:
				bal_partial_houses += 1

	print("FACADE: 房屋=%d，标准窗=%d，店窗=%d，AC=%d，阳台=%d" % [
		records.size(), std_total, shop_total, ac_total, bal_total])
	print("FACADE: 标准窗房型=%d 种，AC 出现房型=%s，阳台出现房型=%s" % [
		std_types_with.size(), str(_sorted_keys(ac_types_with)), str(_sorted_keys(bal_types_with))])
	for id in HOUSE_IDS:
		if not types.has(id):
			continue
		var t: Dictionary = types[id]
		print("FACADE:   %-13s 屋=%2d 标准窗=%3d 店窗=%2d AC=%2d 阳台=%2d 有AC屋=%2d" % [
			id, int(t["n"]), int(t["std"]), int(t["shop"]), int(t["ac"]), int(t["bal"]), int(t["ac_houses"])])
	print("FACADE: 差异：AC 部分落件屋=%d，有标准窗却无 AC 屋=%d；阳台部分落件屋=%d，有资格却无阳台屋=%d" % [
		ac_partial_houses, ac_absent_std_houses, bal_partial_houses, bal_absent_eligible_houses])
	print("FACADE: 同层多立面部分布点楼层：AC=%d，阳台=%d；跨楼层有无 AC 差异屋=%d，有无阳台差异屋=%d" % [
		ac_side_mixed_floors, bal_side_mixed_floors, ac_floor_diff_houses, bal_floor_diff_houses])
	print("FACADE: 预算削掉超额候选的楼层：AC=%d，阳台=%d" % [ac_clip_floors, bal_clip_floors])

	if records.is_empty():
		_fail("没有任何房屋记录")
	if std_total <= 0:
		_fail("没有生成任何标准窗立面件")
	if ac_total <= 0 or bal_total <= 0:
		_fail("空调或阳台完全没出现")
	if ac_partial_houses <= 0:
		_fail("没有任何一栋楼出现部分窗有 AC、部分窗没有的差异")
	if bal_partial_houses <= 0:
		_fail("没有任何一栋楼出现部分窗有阳台、部分窗没有的差异")
	if ac_side_mixed_floors <= 0 or bal_side_mixed_floors <= 0:
		_fail("同一层没有出现多朝向之间部分布点的差异")
	if ac_floor_diff_houses <= 0 or bal_floor_diff_houses <= 0:
		_fail("多层住宅没有出现楼层之间的立面件有无差异")
	if ac_absent_std_houses <= 0 or bal_absent_eligible_houses <= 0:
		_fail("立面件出现在所有有标准窗的房屋上，仍然全栋统一")
	if ac_clip_floors <= 0 or bal_clip_floors <= 0:
		_fail("没有观察到预算削掉超额候选：AC=%d，阳台=%d" % [ac_clip_floors, bal_clip_floors])
	if ac_types_with.size() < 2:
		_fail("空调只在 %d 种房型上出现，未保持多房型可见" % ac_types_with.size())
	if shop_total <= 0:
		_fail("店窗模块完全没出现（shop_front 仍不可达）")


func _sorted_keys(d: Dictionary) -> Array:
	var keys: Array = d.keys()
	keys.sort()
	return keys
