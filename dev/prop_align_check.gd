extends Node3D

## 道具模型对齐自检：接了 glb 之后，可见网格必须落在碰撞外形之内，反过来碰撞也不能比
## 可见外形大太多——前者是"穿进看得见的铁皮"，后者是"卡在看不见的空气上"。
## 用法: godot --headless --path . --quit-after 3000 res://dev/prop_align_check.tscn

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const TilePropsScript := preload("res://scripts/game/tile_props.gd")

const IDS := ["oil_drum", "tire_stack", "sandbag", "container", "car_wreck", "bus_wreck",
	"crates", "barricade", "cable_spool", "generator"]

## 可见网格允许超出碰撞的最大距离（米）。
const VIS_TOL := 0.06
## 碰撞外形允许超出可见网格的最大距离（米）：倒角会把盒子的角削掉，角点离表面约 0.05-0.07。
const COL_TOL := 0.15
## 已知例外：发电机的排气管是纯装饰，程序化版本同样没有碰撞（细管，不挡人）。
const VIS_EXEMPT := {"generator": 0.45}


var _verbose := false


func _ready() -> void:
	_verbose = OS.get_cmdline_user_args().has("verbose")
	var kit = TileKitScript.new()
	var fails := 0
	for id in IDS:
		var root := Node3D.new()
		add_child(root)
		TilePropsScript.build(kit, root, id)
		var tris := _visual_tris(root)
		var shapes := _shapes(root)
		var meshes := _count_meshes(root)
		var modeled := _has_model_mesh(root)
		if _verbose:
			var va: AABB = _verts_aabb(tris["verts"])
			print("  tris=%d verts=%d vis_aabb=%s..%s" % [tris["tris"].size() / 3,
				tris["verts"].size(), str(va.position), str(va.end)])
			var names: Array = []
			for c in root.find_children("*", "MeshInstance3D", true, false):
				var mi2 := c as MeshInstance3D
				if mi2.mesh == null or mi2.material_override != null:
					continue
				for s2 in mi2.mesh.get_surface_count():
					var sm := mi2.mesh.surface_get_material(s2)
					var tex := ""
					if sm is StandardMaterial3D and (sm as StandardMaterial3D).albedo_texture != null:
						tex = "[tex]"
					names.append((sm.resource_name if sm != null else "<null>") + tex)
			print("  材质=", names)
		var vis_out := 0.0
		var vis_n := 0
		for v: Vector3 in tris["verts"]:
			var d := _outside_distance(v, shapes)
			if d > VIS_TOL:
				vis_n += 1
			vis_out = maxf(vis_out, d)
		var col_out := 0.0
		for s: Dictionary in shapes:
			var worst := 0.0
			var worst_pt := Vector3.ZERO
			for pt: Vector3 in s["samples"]:
				var dd := _dist_to_tris(pt, tris["tris"])
				if dd > worst:
					worst = dd
					worst_pt = pt
			col_out = maxf(col_out, worst)
			if _verbose:
				print("  shape %s half=%s r=%s h=%s worst=%.3f at %s" % [s["kind"],
					str(s.get("half", "")), str(s.get("r", "")), str(s.get("h", "")),
					worst, str(worst_pt)])
		var limit: float = VIS_EXEMPT.get(id, VIS_TOL)
		var ok := modeled and vis_out <= limit and col_out <= COL_TOL and meshes == 1
		if not ok:
			fails += 1
		print("PROP_ALIGN %-12s modeled=%s meshes=%d shapes=%d vis_out=%.3f(n=%d) col_out=%.3f %s"
			% [id, str(modeled), meshes, shapes.size(), vis_out, vis_n, col_out,
				"OK" if ok else "FAIL"])
		root.queue_free()
	print("PROP_ALIGN: fails=%d" % fails)
	get_tree().quit(0 if fails == 0 else 1)


func _verts_aabb(verts: PackedVector3Array) -> AABB:
	var a := AABB(Vector3.ZERO, Vector3.ZERO)
	var first := true
	for v in verts:
		if first:
			a = AABB(v, Vector3.ZERO)
			first = false
		else:
			a = a.expand(v)
	return a


func _count_meshes(root: Node) -> int:
	var n := 0
	for c in root.find_children("*", "MeshInstance3D", true, false):
		if (c as MeshInstance3D).mesh != null:
			n += 1
	return n


func _has_model_mesh(root: Node) -> bool:
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh != null and mi.material_override == null:
			return true
	return false


func _visual_tris(root: Node) -> Dictionary:
	var verts := PackedVector3Array()
	var tris := PackedVector3Array()
	for c in root.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null:
			continue
		var xf := mi.global_transform
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var vs: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			var idx_var: Variant = arr[Mesh.ARRAY_INDEX]
			var idx: PackedInt32Array = idx_var if idx_var != null else PackedInt32Array()
			var base := verts.size()
			for v in vs:
				verts.append(xf * v)
			if idx.size() >= 3:
				for i in range(0, idx.size() - 2, 3):
					tris.append(verts[base + idx[i]])
					tris.append(verts[base + idx[i + 1]])
					tris.append(verts[base + idx[i + 2]])
			else:
				for i in range(0, vs.size() - 2, 3):
					tris.append(verts[base + i])
					tris.append(verts[base + i + 1])
					tris.append(verts[base + i + 2])
	return {"verts": verts, "tris": tris}


## 碰撞外形：[{xf, kind, half/半径高, aabb, samples}]，剔除导航塞板（它整个被别的盒子包住）。
func _shapes(root: Node) -> Array:
	var out: Array = []
	for c in root.find_children("*", "CollisionShape3D", true, false):
		var cs := c as CollisionShape3D
		var xf := cs.global_transform
		if cs.shape is BoxShape3D:
			var sz: Vector3 = (cs.shape as BoxShape3D).size
			out.append({"xf": xf, "kind": "box", "half": sz * 0.5,
				"aabb": xf * AABB(-sz * 0.5, sz)})
		elif cs.shape is CylinderShape3D:
			var cy := cs.shape as CylinderShape3D
			var sz2 := Vector3(cy.radius * 2.0, cy.height, cy.radius * 2.0)
			out.append({"xf": xf, "kind": "cyl", "r": cy.radius, "h": cy.height,
				"aabb": xf * AABB(-sz2 * 0.5, sz2)})
	var keep: Array = []
	for i in out.size():
		var inner: bool = false
		var a: AABB = out[i]["aabb"]
		for j in out.size():
			if i == j:
				continue
			var b: AABB = out[j]["aabb"]
			if a.position.x >= b.position.x + 0.1 and a.end.x <= b.end.x - 0.1 \
					and a.position.y >= b.position.y + 0.1 and a.end.y <= b.end.y - 0.1 \
					and a.position.z >= b.position.z + 0.1 and a.end.z <= b.end.z - 0.1:
				inner = true
				break
		if not inner:
			keep.append(out[i])
	for s: Dictionary in keep:
		var samples := PackedVector3Array()
		var xf2: Transform3D = s["xf"]
		if s["kind"] == "box":
			# 只采表面点（六个面各 3x3）：实心盒的中心点离表面很远，采进去会误报。
			var h: Vector3 = s["half"]
			for axis in 3:
				for sgn in [-1.0, 1.0]:
					for u in [-1.0, 0.0, 1.0]:
						for v in [-1.0, 0.0, 1.0]:
							var local := Vector3.ZERO
							if axis == 0:
								local = Vector3(h.x * sgn, h.y * u, h.z * v)
							elif axis == 1:
								local = Vector3(h.x * u, h.y * sgn, h.z * v)
							else:
								local = Vector3(h.x * u, h.y * v, h.z * sgn)
							samples.append(xf2 * local)
		else:
			var r: float = s["r"]
			var hh: float = float(s["h"]) * 0.5
			for k in 8:
				var ang := TAU * float(k) / 8.0
				for sy in [-1.0, 1.0]:
					samples.append(xf2 * Vector3(cos(ang) * r, hh * sy, sin(ang) * r))
		s["samples"] = samples
	return keep


## 点到所有碰撞外形的"外侧距离"（负数 = 在某个外形里面）。
func _outside_distance(p: Vector3, shapes: Array) -> float:
	var best := 1e9
	for s: Dictionary in shapes:
		var local: Vector3 = (s["xf"] as Transform3D).affine_inverse() * p
		var d: float
		if s["kind"] == "box":
			var h: Vector3 = s["half"]
			d = maxf(maxf(absf(local.x) - h.x, absf(local.y) - h.y), absf(local.z) - h.z)
		else:
			var dr := Vector2(local.x, local.z).length() - float(s["r"])
			d = maxf(dr, absf(local.y) - float(s["h"]) * 0.5)
		best = minf(best, d)
	return best


func _dist_to_tris(p: Vector3, tris: PackedVector3Array) -> float:
	var best := 1e9
	var n := tris.size()
	for i in range(0, n - 2, 3):
		var q := _closest_on_tri(p, tris[i], tris[i + 1], tris[i + 2])
		best = minf(best, p.distance_to(q))
		if best < 0.001:
			break
	return best


func _closest_on_tri(p: Vector3, a: Vector3, b: Vector3, c: Vector3) -> Vector3:
	var ab := b - a
	var ac := c - a
	var ap := p - a
	var d1 := ab.dot(ap)
	var d2 := ac.dot(ap)
	if d1 <= 0.0 and d2 <= 0.0:
		return a
	var bp := p - b
	var d3 := ab.dot(bp)
	var d4 := ac.dot(bp)
	if d3 >= 0.0 and d4 <= d3:
		return b
	var vc := d1 * d4 - d3 * d2
	if vc <= 0.0 and d1 >= 0.0 and d3 <= 0.0:
		return a + ab * (d1 / (d1 - d3))
	var cp := p - c
	var d5 := ab.dot(cp)
	var d6 := ac.dot(cp)
	if d6 >= 0.0 and d5 <= d6:
		return c
	var vb := d5 * d2 - d1 * d6
	if vb <= 0.0 and d2 >= 0.0 and d6 <= 0.0:
		return a + ac * (d2 / (d2 - d6))
	var va := d3 * d6 - d5 * d4
	if va <= 0.0 and (d4 - d3) >= 0.0 and (d5 - d6) >= 0.0:
		return b + (c - b) * ((d4 - d3) / ((d4 - d3) + (d5 - d6)))
	var denom := 1.0 / (va + vb + vc)
	return a + ab * (vb * denom) + ac * (vc * denom)
