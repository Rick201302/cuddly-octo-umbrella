extends RefCounted

## 把 GLB 里烘死的机械瞄具（照门/准星）从 Base 网格上整块摘掉。
##
## Blender 生成的枪把机瞄烘进 Base 这一个网格，没有独立节点可以隐藏；装上光学瞄具后
## 它就落在镜窗前或镜体两侧（qbz95 / qjb95 实测有 140~166 个顶点挡在眼睛与镜片之间），
## 开镜视野变成"从机瞄缺口里看红点镜"的双层影子。
##
## 剔除粒度是连通块（岛）而不是单个三角面：Base 的小件都是焊接好的独立方块
## （8 顶点一块），整块删不会在枪身上切出破口。判定三件套：
##   · 块顶至少高出导轨 4mm —— 贴着导轨顶的那一面是导轨本身，不能删
##   · 块底不深于导轨顶 16mm —— 立在导轨上的才是瞄具，机匣/护木连着大块
##   · 单块宽度 <= 9cm 且左右居中 —— 再宽就是机匣
##   · 位置在瞄具安装点后方 30cm、前方 18cm 之内 —— 真正挡视线的是照门这一圈；
##     AK 系那个标志性的前准星座在枪口端（安装点前 40cm），留着不影响镜窗
## 导轨高度取 GLB 的 Anchor_Optic 附近中线最高点，每把枪不一样（实测 0.053~0.082），
## 用固定常数会把 qbz191 那条贴着导轨的机瞄也算进去。
const BAND_HALF_Z := 0.050
const BAND_HALF_X := 0.030
const MIN_ABOVE := 0.004
const MIN_BASE_DROP := -0.016
const MAX_WIDTH := 0.09
const MAX_CENTER_X := 0.05
const REAR_BAND := 0.30    # 安装点后方（+z）多远以内算"照门这一圈"
const FRONT_BAND := 0.18   # 安装点前方（-z）多远以内；再往前是前准星座，不删


## 摘掉 root 下 Base 网格里导轨以上的机瞄块，返回删掉的三角面数。
## mount_z 是 GLB 的瞄具安装点（WeaponGlb.build 的 info["optic"].z）。
static func strip(root: Node3D, mount_z: float) -> int:
	var rail := rail_top(root, mount_z)
	if rail < -1.0:
		return 0
	var cut := 0
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		if not String(mi.name).begins_with("Base"):
			continue
		var res: Dictionary = _trim_mesh(mi.mesh, mi.transform, rail, mount_z)
		var n: int = res["cut"]
		if OS.has_environment("GLB_IRONS_DEBUG"):
			print("GLB_IRONS:   %s rail=%.4f cut_tris=%d" % [mi.name, rail, n])
		if n <= 0:
			continue
		mi.mesh = res["mesh"] as ArrayMesh
		cut += n
	return cut


## 导轨顶面：瞄具安装点前后各 5cm、左右 3cm 内的最高点。
## 窄带（±2cm）会探不到 AK 系那条细表尺，返回 -9 会把整枪当瞄具删光，所以用宽带。
static func rail_top(root: Node3D, mount_z: float) -> float:
	var top := -9.0
	for node: Node in root.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		if not String(mi.name).begins_with("Base"):
			continue
		var xf: Transform3D = mi.transform
		for s in mi.mesh.get_surface_count():
			var arrays: Array = mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
			for v: Vector3 in verts:
				var w: Vector3 = xf * v
				if absf(w.z - mount_z) > BAND_HALF_Z or absf(w.x) > BAND_HALF_X:
					continue
				top = maxf(top, w.y)
	return top


## 逐个 surface 重建；没删块的 surface 原样带走（省一次顶点拷贝）。
static func _trim_mesh(mesh: Mesh, xf: Transform3D, rail: float, mount_z: float) -> Dictionary:
	var out := ArrayMesh.new()
	var cut := 0
	for s in mesh.get_surface_count():
		var arrays: Array = mesh.surface_get_arrays(s)
		var mat: Material = mesh.surface_get_material(s)
		var raw: Variant = arrays[Mesh.ARRAY_INDEX]
		if raw == null:
			_add_surface(out, arrays, mat)
			continue
		var idx: PackedInt32Array = raw
		if idx.is_empty():
			# 非索引网格：顶点互不共享，按块剔会把方块切成破洞，整面保留。
			_add_surface(out, arrays, mat)
			continue
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var kept := _cut_islands(verts, idx, xf, rail, mount_z)
		if kept.size() == idx.size():
			_add_surface(out, arrays, mat)
			continue
		cut += int(float(idx.size() - kept.size()) / 3.0)
		if kept.is_empty():
			# 整面都是瞄具（个别枪的照门独占一个 surface），这一面直接不要。
			continue
		var rebuilt: Array = arrays.duplicate()
		rebuilt[Mesh.ARRAY_INDEX] = kept
		_add_surface(out, rebuilt, mat)
	# 兜底：整把枪都被判定成瞄具时宁可不删，也不能交出一张空网格（枪会整个消失）。
	if out.get_surface_count() == 0:
		return {"mesh": out, "cut": 0}
	return {"mesh": out, "cut": cut}


static func _add_surface(out: ArrayMesh, arrays: Array, mat: Material) -> void:
	out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	if mat != null:
		out.surface_set_material(out.get_surface_count() - 1, mat)


## 并查集求连通块，整块判定的结果落到三角面上。
## 返回值与传入的 idx 等长 = 一块没删（调用方据此走快速路径）。
static func _cut_islands(verts: PackedVector3Array, idx: PackedInt32Array,
		xf: Transform3D, rail: float, mount_z: float) -> PackedInt32Array:
	var n := verts.size()
	if n == 0:
		return idx
	var parent := PackedInt32Array()
	parent.resize(n)
	for i in n:
		parent[i] = i
	for k in range(0, idx.size() - 2, 3):
		_link(parent, idx[k], idx[k + 1])
		_link(parent, idx[k + 1], idx[k + 2])

	# 每个连通块的包围盒（世界坐标）
	var lo := PackedVector3Array()
	var hi := PackedVector3Array()
	var has := PackedByteArray()
	lo.resize(n)
	hi.resize(n)
	has.resize(n)
	for i in n:
		var r := _root(parent, i)
		var w: Vector3 = xf * verts[i]
		if has[r] == 0:
			has[r] = 1
			lo[r] = w
			hi[r] = w
		else:
			lo[r] = lo[r].min(w)
			hi[r] = hi[r].max(w)

	# 块顶高于导轨、块底贴着导轨、够窄又居中 —— 这是机瞄，整块不要。
	var bad := PackedByteArray()
	bad.resize(n)
	for i in n:
		if parent[i] != i:
			continue
		if has[i] == 0:
			continue
		if hi[i].y <= rail + MIN_ABOVE:
			continue
		if lo[i].y <= rail + MIN_BASE_DROP:
			continue
		if hi[i].x - lo[i].x > MAX_WIDTH:
			continue
		if absf((lo[i].x + hi[i].x) * 0.5) > MAX_CENTER_X:
			continue
		var cz := (lo[i].z + hi[i].z) * 0.5
		if cz < mount_z - FRONT_BAND or cz > mount_z + REAR_BAND:
			continue
		bad[i] = 1

	var kept := PackedInt32Array()
	for k in range(0, idx.size() - 2, 3):
		if bad[_root(parent, idx[k])] != 0:
			continue
		kept.append(idx[k])
		kept.append(idx[k + 1])
		kept.append(idx[k + 2])
	return kept


static func _root(parent: PackedInt32Array, v: int) -> int:
	var r := v
	while parent[r] != r:
		r = parent[r]
	while parent[v] != r:
		var next := parent[v]
		parent[v] = r
		v = next
	return r


static func _link(parent: PackedInt32Array, a: int, b: int) -> void:
	var ra := _root(parent, a)
	var rb := _root(parent, b)
	if ra != rb:
		parent[rb] = ra
