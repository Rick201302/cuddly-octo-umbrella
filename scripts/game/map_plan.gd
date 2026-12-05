extends RefCounted

## 地图尺寸与固定结构：纯数据层，不碰场景树，编辑器 / 构建器 / 自检共用。
##
## 坐标模型（关键）：新格式（version 2）在布局里存 origin —— 地图 (0,0) 格
## 左上角的世界坐标。格 (gx,gz) 的世界位置 = origin + (gx+0.5)*cell。
## 改尺寸时只改 origin / cols / rows，**所有幸存内容的世界坐标一动不动**：
##   - 固定结构永不位移、永不缩放（占格数会变，世界尺寸不变）；
##   - 普通瓦片、精细物件、出生点同理；
##   - 往负方向（西/北）扩展时格子编号整体平移，但世界位置保持不变。
## 旧格式（没有 origin）按居中公式现场推 origin，结果与旧版逐点一致，
## 所以 14 张预设图不需要任何迁移。
##
## 布局字段：
##   version / cell / cols / rows / origin / expand / player_spawn
##   tiles[]     普通瓦片（可随尺寸被裁掉）
##   fixed[]     固定结构 {uid, id|building|scene, x, y, w, d, rot}
##   buildings[] 旧版整栋建筑，按固定结构对待（不允许被缩图悄悄删掉）
##   fine[]      自由场景资产，米坐标，不强制占整格
##   rules[]     可扩展结构规则，见 expand_tiles()

const TileDefsScript := preload("res://scripts/game/tile_defs.gd")

const MIN_SIDE := 4
## 上限从 64 提到 128：远郊长街的「大」档是 96 行（384 米），
## 被 clamp 到 64 会静默截断南半张图、导航直接废掉。
const MAX_SIDE := 128
## 旧版布局缺 cell 时沿用 4 米，保证已有自定义图逐点不变。
const DEFAULT_CELL := 4.0
## 新地图默认 2.5 米基础网格；4 米保留给旧瓦片原尺寸与兼容模式。
const NEW_DEFAULT_CELL := 2.5
const CELL_CHOICES := [2.5, 4.0]


static func cols_of(layout: Dictionary) -> int:
	return clampi(int(layout.get("cols", 16)), MIN_SIDE, MAX_SIDE)


static func rows_of(layout: Dictionary) -> int:
	return clampi(int(layout.get("rows", 16)), MIN_SIDE, MAX_SIDE)


static func cell_of(layout: Dictionary) -> float:
	var fallback := NEW_DEFAULT_CELL if int(layout.get("version", 1)) >= 2 else DEFAULT_CELL
	var c := float(layout.get("cell", fallback))
	return c if c > 0.1 else fallback


static func has_origin(layout: Dictionary) -> bool:
	var o = layout.get("origin", null)
	return o is Array and (o as Array).size() >= 2


## 地图 (0,0) 格左上角的世界坐标。旧图没有 origin 时按居中公式推，与旧版一致。
static func origin_of(layout: Dictionary) -> Vector3:
	var o = layout.get("origin", null)
	if o is Array and (o as Array).size() >= 3:
		return Vector3(float(o[0]), 0.0, float(o[2]))
	if o is Array and (o as Array).size() == 2:
		return Vector3(float(o[0]), 0.0, float(o[1]))
	var cell := cell_of(layout)
	return Vector3(-float(cols_of(layout)) * cell * 0.5, 0.0,
		-float(rows_of(layout)) * cell * 0.5)


## 扩展方向：+1 往东侧/南侧（尾部）加，-1 往西侧/北侧（头部）加。缩图同方向裁。
static func expand_dir(layout: Dictionary) -> Vector2i:
	var raw: Dictionary = layout.get("expand", {})
	var dx := int(raw.get("x", 1))
	var dz := int(raw.get("z", 1))
	return Vector2i(-1 if dx < 0 else 1, -1 if dz < 0 else 1)


static func world_of_cell(layout: Dictionary, gx: int, gz: int) -> Vector3:
	var o := origin_of(layout)
	var cell := cell_of(layout)
	return o + Vector3((float(gx) + 0.5) * cell, 0.0, (float(gz) + 0.5) * cell)


## 多格结构的锚点取占格区域中心。
static func world_of_span(layout: Dictionary, gx: int, gz: int, fp: Vector2i) -> Vector3:
	var o := origin_of(layout)
	var cell := cell_of(layout)
	return o + Vector3((float(gx) + float(fp.x) * 0.5) * cell, 0.0,
		(float(gz) + float(fp.y) * 0.5) * cell)


static func cell_at(layout: Dictionary, pos: Vector3) -> Vector2i:
	var o := origin_of(layout)
	var cell := cell_of(layout)
	return Vector2i(int(floor((pos.x - o.x) / cell)), int(floor((pos.z - o.z) / cell)))


## 地图边界（世界 XZ 矩形）。
static func bounds_of(layout: Dictionary) -> Rect2:
	var o := origin_of(layout)
	var cell := cell_of(layout)
	return Rect2(o.x, o.z, float(cols_of(layout)) * cell, float(rows_of(layout)) * cell)


static func spawn_of(layout: Dictionary) -> Vector3:
	var raw = layout.get("player_spawn", null)
	if raw is Array and (raw as Array).size() >= 3:
		return Vector3(float(raw[0]), float(raw[1]), float(raw[2]))
	var b := bounds_of(layout)
	return Vector3(b.get_center().x, 0.1, b.end.y - 2.0)


## 一个布局项的占格数。固定结构可以显式写 w/d（与瓦片原生尺寸无关），
## 普通瓦片按 TileDefs 的 footprint，rot 为奇数时交换长宽。
static func footprint_of(entry: Dictionary) -> Vector2i:
	if entry.has("w") or entry.has("d"):
		return Vector2i(maxi(1, int(entry.get("w", 1))), maxi(1, int(entry.get("d", 1))))
	var id := String(entry.get("id", ""))
	var fp := TileDefsScript.footprint(id)
	if int(entry.get("rot", 0)) % 2 == 1:
		fp = Vector2i(fp.y, fp.x)
	return fp


static func rect_of(entry: Dictionary, shift := Vector2i.ZERO) -> Rect2i:
	return Rect2i(Vector2i(int(entry.get("x", 0)), int(entry.get("y", 0))) + shift,
		footprint_of(entry))


static func fixed_uid(entry: Dictionary) -> String:
	var uid := String(entry.get("uid", ""))
	if uid != "":
		return uid
	return "%s@%d,%d" % [String(entry.get("id", entry.get("building", "fix"))),
		int(entry.get("x", 0)), int(entry.get("y", 0))]


## 生成一个不重复的结构 uid。
static func make_uid(layout: Dictionary) -> String:
	var used := {}
	for e: Dictionary in layout.get("fixed", []):
		used[fixed_uid(e)] = true
	var i := 1
	while used.has("fix_%03d" % i):
		i += 1
	return "fix_%03d" % i


static func _inside(rc: Rect2i, cols: int, rows: int) -> bool:
	return rc.position.x >= 0 and rc.position.y >= 0 \
		and rc.position.x + rc.size.x <= cols and rc.position.y + rc.size.y <= rows


static func _overlaps(a: Rect2i, b: Rect2i) -> bool:
	return a.position.x < b.position.x + b.size.x and a.position.x + a.size.x > b.position.x \
		and a.position.y < b.position.y + b.size.y and a.position.y + a.size.y > b.position.y


## 精细物件的世界占位矩形（墙段按长度展开），用于判断缩图后是否还留在图内。
static func fine_rect(entry: Dictionary) -> Rect2:
	var x := float(entry.get("x", 0.0))
	var z := float(entry.get("z", 0.0))
	var half := Vector2(0.5, 0.5)
	var kind := String(entry.get("kind", ""))
	if kind == "wall" or kind == "marking":
		var length := float(entry.get("len", 2.0))
		if int(entry.get("rot", 0)) % 2 == 0:
			half = Vector2(length * 0.5, 0.25)
		else:
			half = Vector2(0.25, length * 0.5)
	return Rect2(Vector2(x, z) - half, half * 2.0)


# ---------------------------------------------------------------- 尺寸预览

## 改尺寸前先算一遍：新尺寸、新增/删除格数、受影响的结构与物品、冲突。
## 只读不写。ok=false 时禁止提交（固定结构越界 / 尺寸非法 / 结构冲突）。
static func preview_resize(layout: Dictionary, new_cols: int, new_rows: int,
		dir := Vector2i.ZERO) -> Dictionary:
	var old_cols := cols_of(layout)
	var old_rows := rows_of(layout)
	var cell := cell_of(layout)
	if dir == Vector2i.ZERO:
		dir = expand_dir(layout)
	dir = Vector2i(-1 if dir.x < 0 else 1, -1 if dir.y < 0 else 1)
	var p := {
		"ok": true, "errors": [], "warnings": [], "conflicts": [],
		"old_cols": old_cols, "old_rows": old_rows, "cols": new_cols, "rows": new_rows,
		"cell": cell, "dir": dir,
		"old_size": Vector2(old_cols, old_rows) * cell,
		"new_size": Vector2(new_cols, new_rows) * cell,
		"added": 0, "removed": 0,
		"removed_tiles": [], "removed_fine": [],
		"affected_fixed": [], "affected_buildings": [],
		"spawn_outside": false, "spawn_to": spawn_of(layout),
	}
	if new_cols < MIN_SIDE or new_cols > MAX_SIDE or new_rows < MIN_SIDE or new_rows > MAX_SIDE:
		p["errors"].append("尺寸必须在 %d~%d 格之间（收到 %d×%d）" % [
			MIN_SIDE, MAX_SIDE, new_cols, new_rows])
		p["ok"] = false
		return p
	# 格子编号平移量：往负方向扩展/裁剪时才非零。
	var shift := Vector2i(new_cols - old_cols if dir.x < 0 else 0,
		new_rows - old_rows if dir.y < 0 else 0)
	p["shift"] = shift
	p["origin"] = origin_of(layout) - Vector3(float(shift.x) * cell, 0.0, float(shift.y) * cell)

	# 新增/删除格数 = 新旧矩形面积减去交集。
	var old_rect := Rect2i(shift, Vector2i(old_cols, old_rows))
	var new_rect := Rect2i(Vector2i.ZERO, Vector2i(new_cols, new_rows))
	var inter := old_rect.intersection(new_rect)
	var overlap := maxi(0, inter.size.x) * maxi(0, inter.size.y)
	p["added"] = new_cols * new_rows - overlap
	p["removed"] = old_cols * old_rows - overlap

	for e: Dictionary in layout.get("fixed", []):
		var rc := rect_of(e, shift)
		if not _inside(rc, new_cols, new_rows):
			p["affected_fixed"].append(fixed_uid(e))
			p["errors"].append("固定结构 %s 会越界，禁止缩小到这里" % fixed_uid(e))
	for e: Dictionary in layout.get("buildings", []):
		var rc := rect_of(e, shift)
		if not _inside(rc, new_cols, new_rows):
			var label := String(e.get("name", "建筑"))
			p["affected_buildings"].append(label)
			p["errors"].append("建筑 %s 在裁剪区里，先在编辑器里删掉它" % label)
	for e: Dictionary in layout.get("tiles", []):
		var rc := rect_of(e, shift)
		if not _inside(rc, new_cols, new_rows):
			p["removed_tiles"].append("%s @%d,%d" % [
				TileDefsScript.label(String(e.get("id", ""))), int(e.get("x", 0)), int(e.get("y", 0))])
	var new_bounds := Rect2(Vector2(p["origin"].x, p["origin"].z), p["new_size"])
	for e: Dictionary in layout.get("fine", []):
		var rc := fine_rect(e)
		if not new_bounds.encloses(rc):
			p["removed_fine"].append("%s @%.1f,%.1f" % [
				String(e.get("id", "墙段")), float(e.get("x", 0.0)), float(e.get("z", 0.0))])
	var spawn := spawn_of(layout)
	if not new_bounds.has_point(Vector2(spawn.x, spawn.z)):
		p["spawn_outside"] = true
		p["warnings"].append("玩家出生点在裁剪区里，确认后自动挪回图内")
		var clamped := Vector2(
			clampf(spawn.x, new_bounds.position.x + 1.0, new_bounds.end.x - 1.0),
			clampf(spawn.z, new_bounds.position.y + 1.0, new_bounds.end.y - 1.0))
		p["spawn_to"] = Vector3(clamped.x, spawn.y, clamped.y)

	# 结构冲突：固定结构之间、固定结构与整栋建筑之间不允许重叠。
	var pinned: Array = []
	for e: Dictionary in layout.get("fixed", []):
		var rc := rect_of(e, shift)
		if _inside(rc, new_cols, new_rows):
			pinned.append({"rect": rc, "label": fixed_uid(e)})
	for e: Dictionary in layout.get("buildings", []):
		var rc := rect_of(e, shift)
		if _inside(rc, new_cols, new_rows):
			pinned.append({"rect": rc, "label": String(e.get("name", "建筑"))})
	for i in pinned.size():
		for j in range(i + 1, pinned.size()):
			if _overlaps(pinned[i]["rect"], pinned[j]["rect"]):
				p["conflicts"].append("%s 与 %s 占格重叠" % [pinned[i]["label"], pinned[j]["label"]])
	p["ok"] = (p["errors"] as Array).is_empty() and (p["conflicts"] as Array).is_empty()
	return p


## 应用一次已经通过预览的尺寸修改。失败返回空字典，原布局不被改动。
static func apply_resize(layout: Dictionary, preview: Dictionary) -> Dictionary:
	if not bool(preview.get("ok", false)):
		return {}
	var out := layout.duplicate(true)
	var cols := int(preview.get("cols", cols_of(layout)))
	var rows := int(preview.get("rows", rows_of(layout)))
	var shift: Vector2i = preview.get("shift", Vector2i.ZERO)
	var origin: Vector3 = preview.get("origin", origin_of(layout))
	out["version"] = 2
	out["cell"] = cell_of(layout)
	out["cols"] = cols
	out["rows"] = rows
	out["origin"] = [origin.x, 0.0, origin.z]
	var dir: Vector2i = preview.get("dir", expand_dir(layout))
	out["expand"] = {"x": dir.x, "z": dir.y}

	var tiles: Array = []
	for e: Dictionary in layout.get("tiles", []):
		var rc := rect_of(e, shift)
		if not _inside(rc, cols, rows):
			continue
		var copy := e.duplicate(true)
		copy["x"] = rc.position.x
		copy["y"] = rc.position.y
		tiles.append(copy)
	out["tiles"] = tiles

	var fixed: Array = []
	for e: Dictionary in layout.get("fixed", []):
		var rc := rect_of(e, shift)
		var copy := e.duplicate(true)
		copy["x"] = rc.position.x
		copy["y"] = rc.position.y
		copy["w"] = rc.size.x
		copy["d"] = rc.size.y
		fixed.append(copy)
	out["fixed"] = fixed

	var buildings: Array = []
	for e: Dictionary in layout.get("buildings", []):
		var rc := rect_of(e, shift)
		if not _inside(rc, cols, rows):
			continue
		var copy := e.duplicate(true)
		copy["x"] = rc.position.x
		copy["y"] = rc.position.y
		buildings.append(copy)
	out["buildings"] = buildings

	var new_bounds := Rect2(Vector2(origin.x, origin.z), Vector2(cols, rows) * cell_of(layout))
	var fine: Array = []
	for e: Dictionary in layout.get("fine", []):
		if new_bounds.encloses(fine_rect(e)):
			fine.append(e.duplicate(true))
	out["fine"] = fine
	var spawn: Vector3 = preview.get("spawn_to", spawn_of(layout))
	out["player_spawn"] = [spawn.x, spawn.y, spawn.z]
	return out


# ---------------------------------------------------------------- 可扩展结构规则

## 基础地面材质：rules 里第一条 ground 规则说了算，缺省沥青。
static func ground_id(layout: Dictionary) -> String:
	for r: Dictionary in layout.get("rules", []):
		if String(r.get("type", "")) == "ground":
			var id := String(r.get("id", "ground_asphalt"))
			if TileDefsScript.has_tile(id):
				return id
	return "ground_asphalt"


## 按当前地图尺寸展开可扩展规则，返回普通瓦片条目 [{id,x,y,rot}]。
## 这些瓦片不写回布局：每次建图按当时的 cols/rows 现算，扩图自动延长。
## 调用方负责避开固定结构与手动瓦片。
static func expand_tiles(layout: Dictionary) -> Array:
	var out: Array = []
	var cols := cols_of(layout)
	var rows := rows_of(layout)
	for r: Dictionary in layout.get("rules", []):
		var kind := String(r.get("type", ""))
		var id := String(r.get("id", ""))
		if not TileDefsScript.has_tile(id):
			continue
		match kind:
			"road":
				# 沿一条轴铺满整个地图长度；at<0 表示居中。
				var span := maxi(1, int(r.get("span", 2)))
				var axis := String(r.get("axis", "x"))
				if axis == "x":
					var at := int(r.get("at", -1))
					if at < 0:
						at = int((rows - span) * 0.5)
					for gz in range(maxi(0, at), mini(rows, at + span)):
						for gx in cols:
							out.append({"id": id, "x": gx, "y": gz, "rot": 0})
				else:
					var at := int(r.get("at", -1))
					if at < 0:
						at = int((cols - span) * 0.5)
					for gx in range(maxi(0, at), mini(cols, at + span)):
						for gz in rows:
							out.append({"id": id, "x": gx, "y": gz, "rot": 0})
			"perimeter":
				# 沿四周边界一圈围墙；gate=true 时每边中间留 2 格缺口。
				var gate := bool(r.get("gate", true))
				var mid_x := int(cols * 0.5)
				var mid_z := int(rows * 0.5)
				for gx in cols:
					for gz in [0, rows - 1]:
						if gate and absi(gx - mid_x) <= 1:
							continue
						out.append({"id": id, "x": gx, "y": gz, "rot": 0})
				for gz in range(1, rows - 1):
					for gx in [0, cols - 1]:
						if gate and absi(gz - mid_z) <= 1:
							continue
						out.append({"id": id, "x": gx, "y": gz, "rot": 1})
			"lot":
				# 矩形区内按步长重复同一模块：普通仓库 / 停车区域 / 普通建筑模块。
				var raw: Array = r.get("rect", [0, 0, cols, rows])
				if raw.size() < 4:
					continue
				var rx := int(raw[0])
				var ry := int(raw[1])
				var rw := int(raw[2])
				var rd := int(raw[3])
				if bool(r.get("to_end", false)):
					rw = cols - rx
					rd = rows - ry
				var fp := footprint_of({"id": id, "rot": int(r.get("rot", 0))})
				var step_raw: Array = r.get("step", [])
				var step := Vector2i(fp.x, fp.y)
				if step_raw.size() >= 2:
					step = Vector2i(maxi(1, int(step_raw[0])), maxi(1, int(step_raw[1])))
				var rot := int(r.get("rot", 0))
				var gz := ry
				while gz + fp.y <= ry + rd and gz + fp.y <= rows:
					var gx := rx
					while gx + fp.x <= rx + rw and gx + fp.x <= cols:
						if gx >= 0 and gz >= 0:
							out.append({"id": id, "x": gx, "y": gz, "rot": rot})
						gx += step.x
					gz += step.y
	return out


## 建图前的整体自检：尺寸、未知瓦片、固定结构越界/重叠、出生点。
static func validate(layout: Dictionary) -> Array[String]:
	var problems: Array[String] = []
	var cols := cols_of(layout)
	var rows := rows_of(layout)
	for e: Dictionary in layout.get("tiles", []):
		var id := String(e.get("id", ""))
		if not TileDefsScript.has_tile(id):
			problems.append("未知瓦片 %s" % id)
		elif not _inside(rect_of(e), cols, rows):
			problems.append("瓦片 %s 越界" % id)
	for e: Dictionary in layout.get("fixed", []):
		if not _inside(rect_of(e), cols, rows):
			problems.append("固定结构 %s 越界" % fixed_uid(e))
	var p := preview_resize(layout, cols, rows)
	problems.append_array(p["conflicts"])
	var b := bounds_of(layout)
	var spawn := spawn_of(layout)
	if not b.has_point(Vector2(spawn.x, spawn.z)):
		problems.append("出生点在地图外")
	return problems
