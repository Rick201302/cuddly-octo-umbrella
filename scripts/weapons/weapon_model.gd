class_name WeaponModel

## 程序化枪械模型：用基础几何体拼装机匣、枪管、护木、弹匣、枪托和瞄具。
## 每种 model_style 一套比例，瞄具由 optic 字段决定（数据见 Optics）。
##
## 造型分两层做：
##   1) 主体：SurfaceTool 生成的斜切盒（八边形截面 + 两端切平）。
##      原来的清一色 90° BoxMesh 在环境光下每条边都是一条死线，是"廉价感"的主要来源；
##      但四边全倒角的盒子首尾相接时，两个端面各内缩 bevel，接缝里会夹出一条
##      2*bevel 深、4*bevel 宽的 V 形黑缝 —— 所以倒角只做在长轴方向的 4 条棱上，
##      端面切平，相邻两件才是平面对平面；
##   2) 细节：导轨齿、护木槽、抛壳窗/挡壳板、拉机柄、快慢机、弹匣底板、枪托垫、
##      背带环、消焰器开槽、扳机护圈、黄铜弹壳……
##
## 所有静态件按材质合批进少量 MeshInstance3D（一把枪 5~8 个 draw call），
## 但 Mag / Muzzle / ScopeView / ScopeViewport 仍是独立节点 —— 那是控制器依赖的契约。

const COLLIMATOR_SHADER_PATH := "res://scripts/weapons/shaders/collimator.gdshader"
const SCOPE_LENS_SHADER_PATH := "res://scripts/weapons/shaders/scope_lens.gdshader"

## 画中画渲染分辨率。以前是 320×320：取景圆只占屏幕高度 16% 时够用，
## 但目镜放大到 48%（见 Optics.OCULAR_GAIN）再按 320 渲染就是块状糊图，8 倍镜尤其明显。
## 只在开镜期间渲染（UPDATE_ALWAYS），平时 UPDATE_DISABLED，不会常驻开销。
# 1024 对镜片实际占屏（约 400~500 像素）仍是 2 倍以上超采样，
# 而 2048 的像素量是主画面的近 3 倍，开镜时白白多渲一整个场景（实测 62 → 54 fps）。
const SCOPE_VIEWPORT_SIZE := 1024
# 热像仪单独给高分辨率（用户 m03275 / m03373 要求"提高不少"）：
# 它 1.6 倍放大 + 点阵/扫描线，低分辨率下格子边缘会互相吃掉；
# 热像按 SCOPE_THERMAL_FPS 降帧更新，提高像素不按帧率付费。
# 屏幕是横向长方形，视口也按 1.6:1 走，否则方形视口的画面贴到长方形镜片上会被压扁。
const SCOPE_VIEWPORT_THERMAL := Vector2i(2304, 1440)
# 热像目镜玻璃的宽高比：SubViewport、镜片四边形、shader 裁剪三者必须用同一个值。
const SCOPE_ASPECT_THERMAL := 1.6

# 渲染层约定：
#   bit 1（2 号层）= 倍镜目镜镜片，只有主相机能看到；
#   bit 2（3 号层）= 第一人称枪模，倍镜 SubViewport 相机必须剔除。
# 这样放大画面里不会出现枪自己，也不会把目镜画面再拍一遍形成无限回授。
const SCOPE_LAYER := 1 << 1
const VIEWMODEL_LAYER := 1 << 2

## 倒角宽度：主体 3mm，小件 1.5mm。真实枪械的边是 0.5~1mm 的倒角/圆角，
## 但游戏里第一人称枪离镜头 40~70cm，太细的倒角看不出来，3mm 才够吃高光。
const BEVEL_BODY := 0.003
const BEVEL_PART := 0.0015

static var _mats: Dictionary = {}
## 世界模型构建开关。build() 是一次同步调用，期间不会并发建第二把枪，
## 所以用静态标志把「跳过 SubViewport / 换成普通渲染层」传进瞄具的各个子函数，
## 避免把 world 参数一路穿透 _add_sight → _scope/_holo/_prism → _add_scope_window。
static var _build_world := false
# 分划纹理和 shader 只加载/生成一次，避免每把枪都跑一遍 128x128 的像素循环。
static var _reticle_textures: Dictionary = {}
static var _collimator_shader_res: Shader
static var _scope_lens_shader_res: Shader


## 同材质合批器：SurfaceTool 按材质缓存，零件顶点直接烘焙进模型局部空间，
## 最后每种材质产出一个 ArrayMesh。倒角盒/圆柱/圆环都在这里生成。
class Batch:
	var _tools: Dictionary = {}
	var tris: int = 0

	func _tool(mat_name: String) -> SurfaceTool:
		var st: SurfaceTool = _tools.get(mat_name) as SurfaceTool
		if st == null:
			st = SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			_tools[mat_name] = st
		return st

	## 单个三角形。顶点数据不保证绕序，这里按法线把背向的三角形翻正，
	## 否则某个零件的顶面/侧面会被背面剔除，从一侧看是个黑洞。
	func triangle(mat_name: String, a: Vector3, b: Vector3, c: Vector3,
			na: Vector3, nb: Vector3, nc: Vector3, xf: Transform3D) -> void:
		var pa: Vector3 = xf * a
		var pb: Vector3 = xf * b
		var pc: Vector3 = xf * c
		var tna: Vector3 = (xf.basis * na).normalized()
		var tnb: Vector3 = (xf.basis * nb).normalized()
		var tnc: Vector3 = (xf.basis * nc).normalized()
		if (pb - pa).cross(pc - pa).dot(tna) < 0.0:
			var swap_p: Vector3 = pb
			pb = pc
			pc = swap_p
			var swap_n: Vector3 = tnb
			tnb = tnc
			tnc = swap_n
		var st := _tool(mat_name)
		st.set_normal(tna)
		st.add_vertex(pa)
		st.set_normal(tnb)
		st.add_vertex(pb)
		st.set_normal(tnc)
		st.add_vertex(pc)
		tris += 1

	func quad(mat_name: String, a: Vector3, b: Vector3, c: Vector3, d: Vector3,
			n: Vector3, xf: Transform3D) -> void:
		triangle(mat_name, a, b, c, n, n, n, xf)
		triangle(mat_name, a, c, d, n, n, n, xf)

	## 斜切盒：八边形截面（4 个平面 + 4 条 45° 斜边）+ 两端切平 = 8 个侧面 + 2*8 个端面三角。
	##
	## 为什么端面必须切平：旧版是 12 条棱全倒角，端面在两条相邻边处内缩 bevel，
	## 两块首尾相接时接缝里就形成一个 2*bevel 深、4*bevel 宽的 V 形凹槽，
	## 环境光进不去 —— 玩家看到的就是"零件拼接处一条一条的缝/暗线"。
	## 端面平切后，相邻两件是平面对平面接触，外面只剩一条干净的硬边。
	## 倒角轴自动取最长边：枪械零件基本沿枪管（Z）方向长，只有握把、镜座、
	## 竖板这类竖向件才落到 Y 轴，横向件落到 X 轴。三角面顺带从 44 降到 32。
	##
	## 倒角宽度夹到截面短边的 85% 以内，薄片（比如 1mm 厚的贴片）不会翻面。
	func box(pos: Vector3, size: Vector3, mat_name: String,
			rot_deg := Vector3.ZERO, bevel := BEVEL_PART) -> void:
		var rad := Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z))
		var xf := Transform3D(Basis.from_euler(rad), pos)
		var h: Vector3 = size * 0.5
		# 长轴 = 最长的那一维；沿它的 4 条棱倒角，垂直于它的两个面切平
		var axis := 2
		if h.x >= h.y and h.x >= h.z:
			axis = 0
		elif h.y >= h.z:
			axis = 1
		var hu := h.x
		var hv := h.y
		var hw := h.z
		if axis == 0:
			hu = h.y
			hv = h.z
			hw = h.x
		elif axis == 1:
			hu = h.z
			hv = h.x
			hw = h.y
		var b := minf(bevel, minf(hu, hv) * 0.85)
		if b <= 0.0002:
			_sharp_box(mat_name, h, xf)
			return
		var iu := hu - b
		var iv := hv - b
		# 8 个截面点（横轴 u/v）与 8 条棱的外法线，一一对应
		var pts: Array = [
			Vector2(hu, -iv), Vector2(hu, iv), Vector2(iu, hv), Vector2(-iu, hv),
			Vector2(-hu, iv), Vector2(-hu, -iv), Vector2(-iu, -hv), Vector2(iu, -hv),
		]
		var d := 0.70710678
		var normals: Array = [
			Vector2(1.0, 0.0), Vector2(d, d), Vector2(0.0, 1.0), Vector2(-d, d),
			Vector2(-1.0, 0.0), Vector2(-d, -d), Vector2(0.0, -1.0), Vector2(d, -d),
		]
		# ---- 8 个侧面：沿长轴整条拉通，端面处是 90° 硬边
		for i in 8:
			var p0: Vector2 = pts[i]
			var p1: Vector2 = pts[(i + 1) % 8]
			var n: Vector2 = normals[i]
			quad(mat_name,
					_axis_vec(axis, p0.x, p0.y, -hw),
					_axis_vec(axis, p1.x, p1.y, -hw),
					_axis_vec(axis, p1.x, p1.y, hw),
					_axis_vec(axis, p0.x, p0.y, hw),
					_axis_vec(axis, n.x, n.y, 0.0), xf)
		# ---- 两端封口：八边形扇形三角化，整面朝长轴
		for sw in [-1.0, 1.0]:
			var n3 := _axis_vec(axis, 0.0, 0.0, sw)
			var c := _axis_vec(axis, 0.0, 0.0, sw * hw)
			for i in 8:
				var p0: Vector2 = pts[i]
				var p1: Vector2 = pts[(i + 1) % 8]
				triangle(mat_name, c,
						_axis_vec(axis, p0.x, p0.y, sw * hw),
						_axis_vec(axis, p1.x, p1.y, sw * hw),
						n3, n3, n3, xf)

	## 把 (横轴 u, 横轴 v, 长轴 w) 三个分量按长轴装回 Vector3。
	## axis=0(X) 时是 (y,z,x)，axis=1(Y) 时是 (z,x,y)，否则 (x,y,z)。
	func _axis_vec(axis: int, a: float, b: float, c: float) -> Vector3:
		if axis == 0:
			return Vector3(c, a, b)
		if axis == 1:
			return Vector3(b, c, a)
		return Vector3(a, b, c)

	## 无倒角盒：12 个三角面。导轨齿、贴片这种小件用它省三角形。
	func _sharp_box(mat_name: String, h: Vector3, xf: Transform3D) -> void:
		quad(mat_name, Vector3(h.x, -h.y, -h.z), Vector3(h.x, h.y, -h.z),
				Vector3(h.x, h.y, h.z), Vector3(h.x, -h.y, h.z), Vector3.RIGHT, xf)
		quad(mat_name, Vector3(-h.x, -h.y, h.z), Vector3(-h.x, h.y, h.z),
				Vector3(-h.x, h.y, -h.z), Vector3(-h.x, -h.y, -h.z), Vector3.LEFT, xf)
		quad(mat_name, Vector3(-h.x, h.y, -h.z), Vector3(-h.x, h.y, h.z),
				Vector3(h.x, h.y, h.z), Vector3(h.x, h.y, -h.z), Vector3.UP, xf)
		quad(mat_name, Vector3(-h.x, -h.y, h.z), Vector3(-h.x, -h.y, -h.z),
				Vector3(h.x, -h.y, -h.z), Vector3(h.x, -h.y, h.z), Vector3.DOWN, xf)
		quad(mat_name, Vector3(-h.x, -h.y, h.z), Vector3(h.x, -h.y, h.z),
				Vector3(h.x, h.y, h.z), Vector3(-h.x, h.y, h.z), Vector3.BACK, xf)
		quad(mat_name, Vector3(h.x, -h.y, -h.z), Vector3(-h.x, -h.y, -h.z),
				Vector3(-h.x, h.y, -h.z), Vector3(h.x, h.y, -h.z), Vector3.FORWARD, xf)

	## 圆柱：轴沿局部 Y，默认绕 X 转 90° 变成沿 -Z（枪管方向）。
	## 每段侧面两个三角，侧面法线按顶点径向插值，12 段以内足够圆。
	func cylinder(pos: Vector3, radius: float, height: float, mat_name: String,
			rot_deg := Vector3(90, 0, 0), segments := 12,
			cap_top := true, cap_bottom := true) -> void:
		var rad := Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z))
		var xf := Transform3D(Basis.from_euler(rad), pos)
		var seg := maxi(3, segments)
		var hy := height * 0.5
		var lo: Array[Vector3] = []
		var hi: Array[Vector3] = []
		var nrm: Array[Vector3] = []
		for i in seg + 1:
			var ang := TAU * float(i) / float(seg)
			var n := Vector3(cos(ang), 0.0, sin(ang))
			nrm.append(n)
			lo.append(n * radius + Vector3(0.0, -hy, 0.0))
			hi.append(n * radius + Vector3(0.0, hy, 0.0))
		for i in seg:
			triangle(mat_name, lo[i], lo[i + 1], hi[i + 1],
					nrm[i], nrm[i + 1], nrm[i + 1], xf)
			triangle(mat_name, lo[i], hi[i + 1], hi[i],
					nrm[i], nrm[i + 1], nrm[i], xf)
		if cap_bottom:
			var cb := Vector3(0.0, -hy, 0.0)
			for i in seg:
				triangle(mat_name, cb, lo[i + 1], lo[i],
						Vector3.DOWN, Vector3.DOWN, Vector3.DOWN, xf)
		if cap_top:
			var ct := Vector3(0.0, hy, 0.0)
			for i in seg:
				triangle(mat_name, ct, hi[i], hi[i + 1],
						Vector3.UP, Vector3.UP, Vector3.UP, xf)

	## 圆环（TorusMesh 的替代）：孔轴朝 Y，默认转成孔轴朝 Z。
	## 背带环/镜座端环用它，段数压到 8×6，单个 96 面。
	func torus(pos: Vector3, inner_r: float, outer_r: float, mat_name: String,
			rot_deg := Vector3(90, 0, 0), rings := 12, ring_segments := 6) -> void:
		var rad := Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z))
		var xf := Transform3D(Basis.from_euler(rad), pos)
		var major := (inner_r + outer_r) * 0.5
		var minor := (outer_r - inner_r) * 0.5
		if minor <= 0.0001:
			return
		for i in rings:
			var u0 := TAU * float(i) / float(rings)
			var u1 := TAU * float(i + 1) / float(rings)
			for j in ring_segments:
				var v0 := TAU * float(j) / float(ring_segments)
				var v1 := TAU * float(j + 1) / float(ring_segments)
				var p00 := _torus_point(u0, v0, major, minor)
				var p10 := _torus_point(u1, v0, major, minor)
				var p11 := _torus_point(u1, v1, major, minor)
				var p01 := _torus_point(u0, v1, major, minor)
				var n00 := _torus_normal(u0, v0)
				var n10 := _torus_normal(u1, v0)
				var n11 := _torus_normal(u1, v1)
				var n01 := _torus_normal(u0, v1)
				triangle(mat_name, p00, p10, p11, n00, n10, n11, xf)
				triangle(mat_name, p00, p11, p01, n00, n11, n01, xf)

	func _torus_point(u: float, v: float, major: float, minor: float) -> Vector3:
		var rr := major + minor * cos(v)
		return Vector3(rr * cos(u), minor * sin(v), rr * sin(u))

	func _torus_normal(u: float, v: float) -> Vector3:
		return Vector3(cos(v) * cos(u), sin(v), cos(v) * sin(u))

	## 收尾：每种材质一个 ArrayMesh。空批次（某把枪没用到的材质）不产出节点。
	func build_meshes() -> Dictionary:
		var out: Dictionary = {}
		for mat_name in _tools:
			var st: SurfaceTool = _tools[mat_name]
			var mesh: ArrayMesh = st.commit()
			if mesh != null and mesh.get_surface_count() > 0:
				out[mat_name] = mesh
		return out


## 世界模型入口：几何与第一人称完全一致（含按瞄具变化的镜体/准星），
## 但不建 ScopeViewport / ScopeCamera，也不放到 VIEWMODEL_LAYER。
## 敌人、联机替身、地上的掉落枪都走这条路径，保证「换镜 = 外观跟着变」。
static func build_world(def: WeaponDef, attachments := {}) -> Node3D:
	return build(def, true, attachments)


## attachments: {slot: 配件 id}，只对有 GLB 的枪生效（握把/枪口/弹匣/枪托）。
## 缺省时用原厂件；程序化模型忽略这个参数。
static func build(def: WeaponDef, world := false, attachments := {}) -> Node3D:
	if WeaponGlb.available(def.id):
		return _build_glb(def, world, attachments)
	var prev_world := _build_world
	_build_world = world
	var root := Node3D.new()
	root.name = "WeaponModel"
	var batch := Batch.new()
	match def.model_style:
		"rifle":
			_build_rifle(batch, root, def.id)
		"smg":
			_build_smg(batch, root, def.id)
		"shotgun":
			_build_shotgun(batch, root, def.id)
		"sniper":
			_build_sniper(batch, root, def.id)
		"pistol":
			_build_pistol(batch, root, def.id)
		"lmg":
			_build_lmg(batch, root, def.id)

	_add_sight(batch, root, def)

	# 静态件按材质合批；玻璃/镜片是独立节点（透明排序要单独排，不能合进不透明批次）。
	_commit_meshes(root, batch.build_meshes())

	# 同 style 的不同型号只差枪身长度：整根模型沿 z 拉伸，
	# 枪管、准星、枪口标记会一起跟着走，不会出现准星悬空。
	if not is_equal_approx(def.model_len, 1.0):
		root.scale = Vector3(1.0, 1.0, def.model_len)

	# 枪管末端标记：曳光弹从这里出发。
	# FAL 的专属加长枪管/消焰器比基础步枪更长，标记要跟着前移，否则火光从枪管中段喷出。
	var muzzle_z: float = _muzzle_z(def.model_style)
	if def.id == "fal":
		muzzle_z = -0.62
	# 沙漠之鹰的枪管罩比标准手枪前伸 4.5cm，枪口标记必须跟着走。
	if def.id == "deagle":
		muzzle_z = -0.215
	var muzzle := Marker3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = Vector3(0.0, 0.02, muzzle_z)
	root.add_child(muzzle)

	# 双手握点：第三人称/替身按这两个标记做两骨 IK，手会永远贴在枪上，
	# 不再靠「枪长 × 系数」猜位置（换枪、换镜后手会脱把就是猜出来的）。
	_add_grip_markers(root, def)

	# 枪模整体放独立渲染层，倍镜 SubViewport 相机靠 cull_mask 把它排除。
	# 世界模型必须留在默认层，否则主相机看不到枪。
	_assign_draw_layers(root)

	_build_world = prev_world
	# 三角面统计：设 WEAPON_MODEL_STATS=1 时打印，用来守住 3 万的预算。
	if OS.has_environment("WEAPON_MODEL_STATS"):
		print("WEAPON_STATS %s style=%s tris=%d" % [def.id, def.model_style, _count_tris(root)])
	return root


## GLB 枪：固定件与配件变体来自 Blender（WeaponGlb 负责挑配件、换材质、做 Mag 节点），
## 瞄具仍在这里按 Optics 数据建 —— 画中画、分划投影、镜片标记都在这条链路上，不能挪。
static func _build_glb(def: WeaponDef, world: bool, attachments: Dictionary) -> Node3D:
	var prev_world := _build_world
	_build_world = world
	var info := WeaponGlb.build(def, attachments)
	var root := info["root"] as Node3D
	root.name = "WeaponModel"

	var batch := Batch.new()
	_add_sight(batch, root, def)
	_commit_meshes(root, batch.build_meshes())

	if not is_equal_approx(def.model_len, 1.0):
		root.scale = Vector3(1.0, 1.0, def.model_len)

	var muzzle := Marker3D.new()
	muzzle.name = "Muzzle"
	muzzle.position = info["muzzle"]
	root.add_child(muzzle)
	for entry: Array in [["GripRear", info["grip_rear"]], ["GripFront", info["grip_front"]]]:
		var marker := Marker3D.new()
		marker.name = String(entry[0])
		marker.position = entry[1]
		root.add_child(marker)

	_assign_draw_layers(root)
	_build_world = prev_world
	if OS.has_environment("WEAPON_MODEL_STATS"):
		print("WEAPON_STATS %s style=%s tris=%d" % [def.id, def.model_style, _count_tris(root)])
	return root


static func _commit_meshes(root: Node3D, meshes: Dictionary) -> void:
	for mat_name in meshes:
		var mi := MeshInstance3D.new()
		mi.name = "Static_" + String(mat_name)
		mi.mesh = meshes[mat_name] as Mesh
		mi.material_override = _mat(String(mat_name))
		root.add_child(mi)


static func _count_tris(node: Node) -> int:
	var total := 0
	for child in node.get_children():
		if child is MeshInstance3D and (child as MeshInstance3D).mesh != null:
			total += int((child as MeshInstance3D).mesh.get_faces().size() / 3.0)
		total += _count_tris(child)
	return total


## 握点标记：坐标取各 style 建模函数里的真实握把/护木位置。
## 这些点是模型局部坐标，会跟着 root.scale（含 model_len 与世界缩放）一起走。
static func _add_grip_markers(root: Node3D, def: WeaponDef) -> void:
	var rear := Vector3(0.0, -0.09, 0.10)
	var front := Vector3(0.0, -0.04, -0.26)
	match def.model_style:
		"pistol":
			rear = Vector3(0.0, -0.075, 0.055)
			front = Vector3(0.0, -0.035, -0.09)
		"smg":
			rear = Vector3(0.0, -0.085, 0.075)
			front = Vector3(0.0, -0.04, -0.19)
		"shotgun":
			front = Vector3(0.0, -0.035, -0.24)
		"sniper":
			front = Vector3(0.0, -0.04, -0.34)
		"lmg":
			rear = Vector3(0.0, -0.10, 0.08)
			front = Vector3(0.0, -0.05, -0.30)
	for entry: Array in [[ "GripRear", rear ], [ "GripFront", front ]]:
		var marker := Marker3D.new()
		marker.name = String(entry[0])
		marker.position = entry[1]
		root.add_child(marker)


static func _muzzle_z(style: String) -> float:
	match style:
		"rifle":
			return -0.55
		"smg":
			return -0.32
		"shotgun":
			return -0.58
		"sniper":
			return -0.75
		"pistol":
			return -0.17
		"lmg":
			return -0.70
	return -0.5


# ================================================================ 通用细节件
## 皮卡汀尼导轨：底座 + 等距齿。齿距 10.5mm（MIL-STD-1913 是 10mm），
## 齿用无倒角盒 —— 这个尺寸下倒角一个像素都占不到。
## 底座往下多埋 6mm：导轨是最后一个贴到机匣顶上的件，底边埋在机匣实体里，
## 就不会在导轨两侧露出一条"悬空"的暗缝（顶面高度不变，瞄准基线不受影响）。
static func _rail(b: Batch, z_a: float, z_b: float, y: float,
		width := 0.024, teeth := true) -> void:
	var z0 := minf(z_a, z_b)
	var z1 := maxf(z_a, z_b)
	var length := z1 - z0
	if length <= 0.006:
		return
	var sink := 0.006
	var thick := 0.008 + sink
	b.box(Vector3(0.0, y + 0.004 - thick * 0.5, (z0 + z1) * 0.5),
			Vector3(width, thick, length), "steel", Vector3.ZERO, 0.0008)
	if not teeth:
		return
	var step := 0.0105
	var count := int(floor((length - 0.012) / step))
	if count <= 0:
		return
	var start := z0 + (length - step * float(count - 1)) * 0.5
	for i in count:
		b.box(Vector3(0.0, y + 0.0055, start + step * float(i)),
				Vector3(width + 0.003, 0.0035, 0.0055), "steel", Vector3.ZERO, 0.0)


## 手枪握把：本体 + 底盖 + 三道橡胶指槽。angle 是相对竖直的后倾角，
## 握把顶部朝前、底部朝后（真实握把的倾角方向），用 -angle 的 X 轴旋转实现。
## reach：沿握把轴线把本体继续往上顶进机匣的深度。握把顶面是斜的，
## 和后倾的机匣底面直接对接会在前侧张开一个三角形缝，必须顶进去埋掉。
## 底盖位置按 size 算，不受 reach 影响。
static func _grip(b: Batch, pos: Vector3, size: Vector3, angle: float,
		mat_name := "polymer", reach := 0.0) -> void:
	var rad := deg_to_rad(angle)
	var axis := Vector3(0.0, cos(rad), -sin(rad))
	var body_size := size
	body_size.y += reach
	b.box(pos + axis * (reach * 0.5), body_size, mat_name,
			Vector3(-angle, 0.0, 0.0), 0.004)
	var base := pos - axis * (size.y * 0.5)
	b.box(base, Vector3(size.x + 0.004, 0.008, size.z + 0.005), "steel",
			Vector3(-angle, 0.0, 0.0), 0.0012)
	for i in 3:
		var t := -0.24 + float(i) * 0.22
		b.box(pos + axis * (size.y * t),
				Vector3(size.x + 0.0012, 0.005, size.z + 0.0012), "rubber",
				Vector3(-angle, 0.0, 0.0), 0.0006)


## 扳机 + 扳机护圈：底横梁、前立板、扳机片，三段拼出方形护圈（不做 CSG）。
static func _trigger_group(b: Batch, front_z: float, rear_z: float,
		top_y: float, bottom_y: float) -> void:
	var mid_z := (front_z + rear_z) * 0.5
	b.box(Vector3(0.0, bottom_y, mid_z),
			Vector3(0.007, 0.006, rear_z - front_z), "steel", Vector3.ZERO, 0.0012)
	# 前立板比底横梁宽 0.4mm：两者截面原来一样宽，倒角去掉平切之后
	# 侧面会共面打架（z-fighting），错开一点就没事。
	b.box(Vector3(0.0, (top_y + bottom_y) * 0.5, front_z),
			Vector3(0.0074, top_y - bottom_y, 0.006), "steel", Vector3.ZERO, 0.0012)
	b.box(Vector3(0.0, bottom_y + 0.023, front_z + 0.026),
			Vector3(0.006, 0.038, 0.008), "steel", Vector3(12.0, 0.0, 0.0), 0.0008)


## 背带环：竖着挂的圆环，孔轴朝 X。
static func _sling(b: Batch, pos: Vector3, radius := 0.007) -> void:
	b.torus(pos, radius * 0.55, radius, "steel", Vector3(0.0, 0.0, 90.0), 8, 6)


## 消焰器：后座圈 + 主体 + 前环，侧上方三条黑色开槽 + 左右两条。
## 鸟笼式消焰器在这个距离看主要就是"一圈金属 + 几道暗缝"，几何上够用。
static func _flash_hider(b: Batch, z_end: float, y: float, radius: float) -> void:
	b.cylinder(Vector3(0.0, y, z_end + 0.024), radius, 0.036, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(0.0, y, z_end + 0.021), radius * 1.12, 0.010, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(0.0, y, z_end + 0.003), radius * 1.12, 0.007, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	for i in 3:
		b.box(Vector3(0.0, y + radius * 0.92, z_end + 0.017 + 0.010 * float(i)),
				Vector3(radius * 2.1, 0.003, 0.005), "port", Vector3.ZERO, 0.0)
	b.box(Vector3(radius * 0.92, y, z_end + 0.021), Vector3(0.003, radius * 1.8, 0.005),
			"port", Vector3.ZERO, 0.0)
	b.box(Vector3(-radius * 0.92, y, z_end + 0.021), Vector3(0.003, radius * 1.8, 0.005),
			"port", Vector3.ZERO, 0.0)


## 弹匣：单独成一个 MeshInstance3D（换弹动画会移动/淡出它，不能并进静态批次）。
## 沿弧线扫掠成一整个匣体：顶面插进弹匣井，越往下越朝枪口方向弯。
## curve 是总弯角：AK/MP5 这类弯匣给 10~14°，AR 直匣给 0。
## 材质只用一种 —— 控制器淡出时只改这个节点的 material_override。
##
## insert：匣口往弹匣井里多插多深。匣体是斜的、弹匣井底面是水平的，
## 顶面对接会在前侧张开一个楔形缝（AR 直匣也有 6° 倾角，缝宽 3~4mm），
## 所以匣口要顶进井里十几毫米，让斜顶面整体埋在井的实体里。
## 匣底位置按 size 算，不受 insert 影响。
static func _add_mag(root: Node3D, pos: Vector3, size: Vector3,
		angle: float, curve := 0.0, insert := 0.016) -> void:
	var b := Batch.new()
	var sections := 5
	var seg_h := (size.y + insert) / float(sections)
	var half_w := size.x * 0.5
	var half_d := size.z * 0.5
	var right := Vector3.RIGHT
	var pts: Array[Vector3] = []
	var ups: Array[Vector3] = []
	# 从匣口（顶面）往下扫：顶面埋进弹匣井，弯的是匣底。
	var p := Vector3(0.0, size.y * 0.5 + insert, 0.0)
	for i in sections + 1:
		var a := deg_to_rad(angle + curve * float(i) / float(sections))
		var up := Vector3(0.0, cos(a), sin(a))
		ups.append(up)
		pts.append(p)
		p -= up * seg_h
	for i in sections:
		var u0: Vector3 = ups[i]
		var u1: Vector3 = ups[i + 1]
		var f0 := right.cross(u0).normalized()
		var f1 := right.cross(u1).normalized()
		var o0: Vector3 = pts[i]
		var o1: Vector3 = pts[i + 1]
		var a0 := o0 + right * half_w + f0 * half_d
		var b0 := o0 - right * half_w + f0 * half_d
		var c0 := o0 - right * half_w - f0 * half_d
		var d0 := o0 + right * half_w - f0 * half_d
		var a1 := o1 + right * half_w + f1 * half_d
		var b1 := o1 - right * half_w + f1 * half_d
		var c1 := o1 - right * half_w - f1 * half_d
		var d1 := o1 + right * half_w - f1 * half_d
		var xf := Transform3D.IDENTITY
		b.quad("metal", a0, b0, b1, a1, f0, xf)
		b.quad("metal", b0, c0, c1, b1, -right, xf)
		b.quad("metal", c0, d0, d1, c1, -f0, xf)
		b.quad("metal", d0, a0, a1, d1, right, xf)
	# 顶盖 / 底盖
	var u_top: Vector3 = ups[0]
	var f_top := right.cross(u_top).normalized()
	var o_top: Vector3 = pts[0]
	b.quad("metal", o_top + right * half_w + f_top * half_d,
			o_top - right * half_w + f_top * half_d,
			o_top - right * half_w - f_top * half_d,
			o_top + right * half_w - f_top * half_d, u_top, Transform3D.IDENTITY)
	var u_bot: Vector3 = ups[ups.size() - 1]
	var f_bot := right.cross(u_bot).normalized()
	var o_bot: Vector3 = pts[pts.size() - 1]
	b.quad("metal", o_bot + right * half_w + f_bot * half_d,
			o_bot - right * half_w + f_bot * half_d,
			o_bot - right * half_w - f_bot * half_d,
			o_bot + right * half_w - f_bot * half_d, -u_bot, Transform3D.IDENTITY)
	# 底板：压在匣底，比匣体略宽一点，是弹匣最容易认出来的特征
	b.box(o_bot - u_bot * 0.002,
			Vector3(size.x + 0.005, 0.008, size.z + 0.005), "metal",
			Vector3(angle, 0.0, 0.0), 0.0012)
	var meshes := b.build_meshes()
	if meshes.is_empty():
		return
	var mi := MeshInstance3D.new()
	mi.name = "Mag"
	mi.mesh = meshes.values()[0] as Mesh
	mi.material_override = _mat("metal")
	mi.position = pos
	mi.set_meta("base_y", pos.y)
	root.add_child(mi)


## 弹鼓（RPK）：鼓身 + 两侧盖板 + 供弹塔。同样必须是单个 MeshInstance3D。
static func _add_drum(root: Node3D, pos: Vector3, radius: float, width: float) -> void:
	var b := Batch.new()
	b.cylinder(Vector3.ZERO, radius, width, "metal", Vector3(0.0, 0.0, 90.0), 12)
	for s in [-1.0, 1.0]:
		b.cylinder(Vector3(s * (width * 0.5 + 0.002), 0.0, 0.0), radius * 0.86,
				0.004, "metal", Vector3(0.0, 0.0, 90.0), 12)
		b.cylinder(Vector3(s * (width * 0.5 + 0.005), 0.0, 0.0), radius * 0.22,
				0.004, "steel", Vector3(0.0, 0.0, 90.0), 10)
	b.box(Vector3(0.0, radius * 0.78, 0.0), Vector3(0.042, radius * 0.55, 0.062),
			"metal", Vector3.ZERO, 0.002)
	var meshes := b.build_meshes()
	if meshes.is_empty():
		return
	var mi := MeshInstance3D.new()
	mi.name = "Mag"
	mi.mesh = meshes.values()[0] as Mesh
	mi.material_override = _mat("metal")
	mi.position = pos
	mi.set_meta("base_y", pos.y)
	root.add_child(mi)


# ================================================================ 步枪
## 同一套 style 按 id 分四种骨架：AR / AK / FAL / G36。
## 不是"拉伸同一把枪"，枪托、护木、拉机柄位置都不一样。
static func _build_rifle(b: Batch, root: Node3D, id: String) -> void:
	match id:
		"akm", "ak74":
			_build_ak(b, root)
		"fal":
			_build_fal(b, root)
		"g36c":
			_build_g36(b, root)
		_:
			_build_ar(b, root, id)


## AR 系（M4A1 / HK416 / SCAR-L）：上下机匣、缓冲管伸缩托、直弹匣。
static func _build_ar(b: Batch, root: Node3D, id: String) -> void:
	# ---- 机匣
	b.box(Vector3(0.0, 0.018, -0.020), Vector3(0.056, 0.048, 0.300),
			"steel", Vector3.ZERO, BEVEL_BODY)
	b.box(Vector3(0.0, -0.024, 0.005), Vector3(0.050, 0.042, 0.260),
			"steel", Vector3.ZERO, BEVEL_BODY)
	# 上下机匣接缝：两侧各一条深色细线，比在几何上真开缝便宜得多
	b.box(Vector3(0.0284, -0.006, 0.000), Vector3(0.0015, 0.002, 0.240),
			"port", Vector3.ZERO, 0.0)
	b.box(Vector3(-0.0284, -0.006, 0.000), Vector3(0.0015, 0.002, 0.240),
			"port", Vector3.ZERO, 0.0)
	# 弹匣井：比下机匣只宽 0.4mm。原来宽 2mm，侧面和下机匣平面差 1mm ——
	# 1mm 是"看得见、又薄得不像设计"的台阶，接缝里正好卡出一条暗线；压到 0.4mm 就等于齐平。
	b.box(Vector3(0.0, -0.050, 0.030), Vector3(0.0504, 0.024, 0.105),
			"steel", Vector3.ZERO, 0.0025)

	# ---- 右侧：抛壳窗 + 挡壳板 + 辅助推机柄 + 露半截的黄铜弹壳
	b.box(Vector3(0.0282, 0.020, 0.000), Vector3(0.0012, 0.016, 0.055),
			"port", Vector3.ZERO, 0.0)
	b.box(Vector3(0.0305, 0.028, 0.049), Vector3(0.010, 0.010, 0.018),
			"steel", Vector3(0.0, -22.0, 0.0), 0.0012)
	b.cylinder(Vector3(0.0290, 0.020, -0.006), 0.0042, 0.030, "brass",
			Vector3(90.0, 0.0, 0.0), 8)
	b.cylinder(Vector3(0.0300, 0.030, 0.100), 0.007, 0.016, "steel",
			Vector3(90.0, 0.0, 0.0), 10)
	# ---- 后上方拉机柄（压在机匣尾、导轨下沿之间，不能悬到缓冲管上方）
	b.box(Vector3(0.0, 0.040, 0.118), Vector3(0.026, 0.010, 0.022),
			"steel", Vector3.ZERO, 0.0012)
	b.box(Vector3(-0.024, 0.040, 0.118), Vector3(0.020, 0.008, 0.010),
			"steel", Vector3.ZERO, 0.001)

	# ---- 顶部导轨：从机匣尾一直到护木
	# 机匣段停在 -0.176，护木段从 -0.176 起：两段原来有 10mm 重叠，
	# 端面切平后重叠区的侧面会共面打架，改成一刀切成两段的连续导轨。
	# ---- 顶部导轨：一整条，从机匣尾一直通到护木前端。
	# 原来是机匣段 + 护木段两条各自算齿距，接缝处不但错位，端面切平后还会互相打架；
	# 合成一条以后侧壁是同一个平面，齿距也连续，中间不再有断口。
	# 导轨前端伸到 -0.362：原来停在 -0.355，和护木前端面（也是 -0.355）共面，
	# 24×5mm 那条端面会闪。现在伸进前端钢箍里，端面被箍挡掉。
	_rail(b, 0.128, -0.362, 0.044)

	# ---- 左侧：快慢机 + 空仓挂机 + 弹匣释放
	b.cylinder(Vector3(-0.0295, -0.008, 0.072), 0.007, 0.008, "steel",
			Vector3(0.0, 0.0, 90.0), 10)
	b.box(Vector3(-0.032, -0.016, 0.081), Vector3(0.005, 0.012, 0.020),
			"steel", Vector3.ZERO, 0.001)
	b.box(Vector3(-0.030, -0.026, 0.022), Vector3(0.006, 0.010, 0.020),
			"steel", Vector3.ZERO, 0.001)
	b.cylinder(Vector3(-0.0295, -0.032, 0.048), 0.006, 0.008, "steel",
			Vector3(0.0, 0.0, 90.0), 10)

	# ---- 扳机组 + 握把
	# 握把往前挪 12mm 并往上顶 12mm：握把顶面是 17° 斜的，
	# 原来顶面后角正好落在机匣尾面之外，露出一块"平台"。
	_trigger_group(b, 0.013, 0.078, -0.045, -0.080)
	_grip(b, Vector3(0.0, -0.086, 0.100), Vector3(0.036, 0.098, 0.046), 17.0,
			"polymer", 0.012)

	# ---- 缓冲管 + 伸缩托（贴腮板顶面 0.052，比光轴 0.075~0.088 低 3cm 左右）
	# 管子后段插进机匣 14mm：原来管子的后端盖和机匣尾面正好共面，接缝一条硬线。
	b.cylinder(Vector3(0.0, 0.010, 0.188), 0.0155, 0.144, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	# 缓冲管根部的卡环：内孔 26mm 比管子（31mm）细，孔整个埋在管子里，
	# 从侧后方看只多一圈 1.5mm 的凸起 —— 不是洞。（曾试过把内径收到 16mm，
	# 特写下外观没有区别：那团黑是管身背光面，不是穿孔，所以保持原参数。）
	b.torus(Vector3(0.0, 0.010, 0.136), 0.013, 0.017, "steel",
			Vector3(90.0, 0.0, 0.0), 8, 6)
	b.box(Vector3(0.0, 0.002, 0.272), Vector3(0.044, 0.070, 0.120),
			"polymer", Vector3.ZERO, 0.004)
	# 托底斜板：原来 0.042 宽、90mm 长，绕 X 转 14° 以后后上角正好顶到托体尾面
	# （只差 0.08mm，等于共面），侧面又只比托体窄 1mm —— 站在托体侧后方能看到
	# 一片薄"鳍"从托里探出来。缩窄到 0.040、缩短到 82mm 并前移 4mm，整块埋进托体。
	b.box(Vector3(0.0, -0.032, 0.282), Vector3(0.040, 0.020, 0.082),
			"polymer", Vector3(-14.0, 0.0, 0.0), 0.003)
	b.box(Vector3(0.0, 0.042, 0.278), Vector3(0.038, 0.020, 0.100),
			"polymer", Vector3.ZERO, 0.003)
	# 托垫往前吃进托体 10mm：两块平头盒对接时不能只是"贴着"，要互相咬进去
	# 托垫：四周各比托体大 2mm（原来 1mm）。1mm 的差量既不够当"设计台阶"，
	# 又粗到会在侧面留下一圈暗缝；2mm 才读成一块独立的橡胶垫。
	b.box(Vector3(0.0, 0.000, 0.331), Vector3(0.048, 0.080, 0.024),
			"rubber", Vector3.ZERO, 0.003)
	_sling(b, Vector3(-0.018, -0.033, 0.318))

	# ---- 护木 + M-LOK 槽 + 前握把
	# 顶面抬到 0.0415：机匣顶面是 0.042。原来护木顶面低 4mm，导轨基座两侧在
	# 机匣/护木交界处露出一级 4mm 高的台阶（玩家看到的就是"错位"）。
	# 现在只差 0.5mm —— 小于一个像素，但又不是共面，不会 z-fighting。
	# 底面位置不动（-0.018），所以 M-LOK 槽和垂直前握把的贴合关系不受影响。
	b.box(Vector3(0.0, 0.01175, -0.255), Vector3(0.052, 0.0595, 0.200),
			"polymer", Vector3.ZERO, 0.005)
	# 前端钢箍：四周各比护木大 2mm（原来 1mm，正好落在"薄台阶"的坏区间）；
	# z 向压住护木前端面 5mm，端面藏在箍里。
	b.box(Vector3(0.0, 0.01175, -0.358), Vector3(0.056, 0.062, 0.016),
			"steel", Vector3.ZERO, 0.002)
	for i in 3:
		b.box(Vector3(-0.0265, 0.006, -0.215 - 0.045 * float(i)),
				Vector3(0.0015, 0.010, 0.030), "port", Vector3.ZERO, 0.0)
	for i in 2:
		b.box(Vector3(0.0, -0.0185, -0.235 - 0.050 * float(i)),
				Vector3(0.020, 0.0015, 0.028), "port", Vector3.ZERO, 0.0)
	b.box(Vector3(0.0, -0.032, -0.290), Vector3(0.022, 0.030, 0.022),
			"polymer", Vector3(14.0, 0.0, 0.0), 0.003)

	# ---- 枪管 / 导气箍
	b.cylinder(Vector3(0.0, 0.016, -0.170), 0.020, 0.024, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	# 枪管后端延长到 -0.145：原来停在 -0.160，只比枪管螺母的后端盖深 2mm，
	# 换个角度看就能看到枪管后盖从螺母里露出来；现在整段穿过螺母、埋进机匣 25mm。
	b.cylinder(Vector3(0.0, 0.016, -0.3475), 0.0095, 0.405, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.box(Vector3(0.0, 0.016, -0.440), Vector3(0.030, 0.030, 0.034),
			"steel", Vector3.ZERO, 0.002)
	b.cylinder(Vector3(0.0, 0.036, -0.310), 0.0035, 0.260, "steel",
			Vector3(90.0, 0.0, 0.0), 8)
	_flash_hider(b, -0.552, 0.016, 0.012)
	_sling(b, Vector3(0.0, -0.004, -0.455), 0.006)

	# ---- 型号细节
	if id == "hk416":
		# 四面导轨 + 垂直前握把
		for s in [-1.0, 1.0]:
			b.box(Vector3(s * 0.028, 0.010, -0.255), Vector3(0.008, 0.046, 0.190),
					"steel", Vector3.ZERO, 0.001)
			for i in 7:
				b.box(Vector3(s * 0.0335, 0.010, -0.180 - 0.020 * float(i)),
						Vector3(0.004, 0.012, 0.006), "steel", Vector3.ZERO, 0.0)
		b.box(Vector3(0.0, -0.026, -0.255), Vector3(0.024, 0.014, 0.190),
				"steel", Vector3.ZERO, 0.001)
		# 垂直前握把：顶面顶进下导轨 5mm（原来只差 0.5mm 就悬空）
		b.box(Vector3(0.0, -0.065, -0.285), Vector3(0.026, 0.075, 0.030),
				"polymer", Vector3(6.0, 0.0, 0.0), 0.004)
	elif id == "scar_l":
		# 侧向导轨 + 三段散热槽
		for s in [-1.0, 1.0]:
			b.box(Vector3(s * 0.0285, 0.010, -0.250), Vector3(0.006, 0.030, 0.170),
					"steel", Vector3.ZERO, 0.001)
		for i in 3:
			b.box(Vector3(-0.0265, 0.020, -0.200 - 0.050 * float(i)),
					Vector3(0.0015, 0.012, 0.034), "port", Vector3.ZERO, 0.0)

	_add_mag(root, Vector3(0.0, -0.1545, 0.032), Vector3(0.041, 0.185, 0.082), 6.0)


## AK 系（AKM / AK-74）：平直机匣 + 防尘盖 + 弯弹匣 + 右侧长快慢机。
static func _build_ak(b: Batch, root: Node3D) -> void:
	b.box(Vector3(0.0, 0.006, 0.000), Vector3(0.050, 0.062, 0.320),
			"steel", Vector3.ZERO, BEVEL_BODY)
	# 防尘盖：比机匣略窄、边倒得更圆，正好是一道弧形高光
	b.box(Vector3(0.0, 0.042, 0.010), Vector3(0.046, 0.014, 0.280),
			"steel", Vector3.ZERO, 0.005)
	# 弹匣井 + 扳机组 + 握把
	# 井口 z 向加长到 -0.029..0.086：弹匣插进去以后，斜匣口必须整块落在井的实体里，
	# 否则匣口前沿会从井壁前面露出一小块。
	b.box(Vector3(0.0, -0.030, 0.0285), Vector3(0.046, 0.030, 0.115),
			"steel", Vector3.ZERO, 0.0025)
	_trigger_group(b, 0.012, 0.082, -0.045, -0.082)
	# 机匣底面在 -0.025，握把顶面原来在 -0.044，中间整整空 19mm —— 补 reach 顶进去
	_grip(b, Vector3(0.0, -0.088, 0.115), Vector3(0.034, 0.094, 0.046), 20.0,
			"polymer", 0.032)

	# 右侧：长条快慢机 + 拉机柄
	# 快慢机片原来是"贴"在机匣侧面（内表面和机匣侧壁共面），零重叠等于一条缝；
	# 往机匣里压 1mm。
	b.box(Vector3(0.0265, 0.004, 0.055), Vector3(0.005, 0.016, 0.120),
			"steel", Vector3.ZERO, 0.001)
	b.cylinder(Vector3(0.033, 0.030, 0.010), 0.006, 0.024, "steel",
			Vector3(0.0, 0.0, 90.0), 8)
	b.box(Vector3(0.046, 0.030, 0.010), Vector3(0.012, 0.012, 0.014),
			"steel", Vector3.ZERO, 0.001)
	_rail(b, 0.100, -0.180, 0.052)

	# 护木：上下两片，中间露出导气管
	# 上片比下片窄 0.8mm：两片等宽且 y 向重叠 1mm，端面切平后侧壁会共面打架。
	# 两片后端原来停在 -0.170 / -0.180，机匣前端面在 -0.160 —— 中间是一道
	# 10~20mm 宽的**透光缝**，从侧面能直接看穿枪身，这是最像"接缝"的一个洞。
	# 现在两片各往后延长，插进机匣 10~20mm，后端盖整块埋进机匣实体。
	b.box(Vector3(0.0, 0.030, -0.270), Vector3(0.0432, 0.030, 0.240),
			"polymer", Vector3.ZERO, 0.004)
	b.box(Vector3(0.0, -0.004, -0.265), Vector3(0.044, 0.040, 0.230),
			"polymer", Vector3.ZERO, 0.004)
	for i in 3:
		b.box(Vector3(-0.0235, -0.004, -0.220 - 0.045 * float(i)),
				Vector3(0.0015, 0.014, 0.026), "port", Vector3.ZERO, 0.0)
	b.cylinder(Vector3(0.0, 0.046, -0.270), 0.008, 0.260, "steel",
			Vector3(90.0, 0.0, 0.0), 10)
	b.box(Vector3(0.0, 0.022, -0.420), Vector3(0.030, 0.034, 0.034),
			"steel", Vector3.ZERO, 0.002)
	# 枪管后端延长到 -0.145：原来停在 -0.300，离机匣前端面 140mm，中间那段枪身
	# 只有护木两片包着；护木一插进机匣，这段空管就正对着机匣开口。
	# 现在枪管直接穿进机匣 15mm，后端盖被机匣挡住。
	b.cylinder(Vector3(0.0, 0.016, -0.3425), 0.010, 0.395, "steel",
			Vector3(90.0, 0.0, 0.0), 12)

	# 斜切枪口制退器 + 顶部开槽
	b.cylinder(Vector3(0.0, 0.016, -0.540), 0.015, 0.030, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.box(Vector3(0.0, 0.030, -0.545), Vector3(0.034, 0.004, 0.018),
			"port", Vector3.ZERO, 0.0)
	_sling(b, Vector3(0.0, 0.002, -0.360), 0.006)

	# 固定托：整块聚合物，后倾 4°，带贴腮与橡胶托垫
	b.box(Vector3(0.0, 0.004, 0.265), Vector3(0.040, 0.072, 0.210),
			"polymer", Vector3(-4.0, 0.0, 0.0), 0.004)
	# 托垫：托体是后倾 4° 的，平头托垫直接贴上去会在下缘张开楔形缝，
	# 所以托垫往前吃进托体 8mm（托体尾面 0.3675~0.3725，托垫前缘 0.3595）。
	b.box(Vector3(0.0, 0.002, 0.371), Vector3(0.042, 0.078, 0.024),
			"rubber", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, 0.042, 0.280), Vector3(0.034, 0.016, 0.120),
			"polymer", Vector3.ZERO, 0.003)
	_sling(b, Vector3(-0.020, -0.024, 0.330))

	_add_mag(root, Vector3(0.0, -0.120, 0.012), Vector3(0.039, 0.150, 0.074),
			8.0, 14.0)


## FAL：长护木 + 提把 + 左侧拉机柄 + 加长枪管（枪口标记在 build() 里单独特判到 -0.62）。
static func _build_fal(b: Batch, root: Node3D) -> void:
	b.box(Vector3(0.0, 0.012, 0.000), Vector3(0.054, 0.070, 0.320),
			"steel", Vector3.ZERO, BEVEL_BODY)
	b.box(Vector3(0.0, 0.049, 0.000), Vector3(0.050, 0.014, 0.300),
			"steel", Vector3.ZERO, 0.004)
	# 下机匣缩到 276mm：原来和上机匣一样长，两者后端面都落在 z=0.160，
	# 同向平面完全重合（816mm²），只是被托颈挡住才没整片闪。
	b.box(Vector3(0.0, -0.026, 0.020), Vector3(0.048, 0.040, 0.276),
			"steel", Vector3.ZERO, BEVEL_BODY)
	b.box(Vector3(0.0, -0.052, 0.050), Vector3(0.050, 0.022, 0.100),
			"steel", Vector3.ZERO, 0.0025)
	_trigger_group(b, 0.020, 0.095, -0.048, -0.084)
	# 握把前移 11mm 并顶上 12mm：原来顶面后角落在下机匣尾面之外，
	# 从侧面能看到握把顶面那块"平台"。
	# 再前移 2mm：后倾 16° 的握把顶面后角原来正好顶穿下机匣后端面 0.6mm，
	# 从机匣背面能看到粘着一小片聚合物。
	_grip(b, Vector3(0.0, -0.090, 0.120), Vector3(0.034, 0.096, 0.046), 16.0,
			"polymer", 0.012)

	# 左侧拉机柄：FAL 最容易被认出来的特征之一
	b.cylinder(Vector3(-0.031, 0.012, 0.000), 0.008, 0.024, "steel",
			Vector3(0.0, 0.0, 90.0), 10)
	b.box(Vector3(-0.046, 0.012, 0.000), Vector3(0.014, 0.014, 0.016),
			"steel", Vector3.ZERO, 0.001)
	_rail(b, 0.120, -0.170, 0.055)

	# 护木 + 提把
	b.box(Vector3(0.0, 0.004, -0.260), Vector3(0.050, 0.062, 0.220),
			"polymer", Vector3.ZERO, 0.005)
	for i in 3:
		b.box(Vector3(-0.0255, 0.004, -0.200 - 0.055 * float(i)),
				Vector3(0.0015, 0.018, 0.032), "port", Vector3.ZERO, 0.0)
	b.box(Vector3(0.0, 0.062, -0.160), Vector3(0.014, 0.008, 0.140),
			"steel", Vector3.ZERO, 0.002)
	b.box(Vector3(0.0, 0.048, -0.095), Vector3(0.010, 0.026, 0.010),
			"steel", Vector3.ZERO, 0.001)
	b.box(Vector3(0.0, 0.048, -0.225), Vector3(0.010, 0.026, 0.010),
			"steel", Vector3.ZERO, 0.001)

	# 枪管 / 消焰器（-0.62 = FAL 专属枪口标记）
	b.cylinder(Vector3(0.0, 0.016, -0.485), 0.010, 0.230, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	_flash_hider(b, -0.618, 0.016, 0.011)
	_sling(b, Vector3(0.0, -0.016, -0.350), 0.006)

	# 枪托：颈托 + 托体 + 贴腮 + 橡胶托垫
	b.box(Vector3(0.0, 0.008, 0.195), Vector3(0.042, 0.058, 0.100),
			"steel", Vector3.ZERO, 0.002)
	b.box(Vector3(0.0, 0.000, 0.315), Vector3(0.044, 0.078, 0.160),
			"polymer", Vector3.ZERO, 0.004)
	b.box(Vector3(0.0, 0.046, 0.320), Vector3(0.036, 0.020, 0.120),
			"polymer", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, 0.000, 0.393), Vector3(0.046, 0.080, 0.026),
			"rubber", Vector3.ZERO, 0.003)
	_sling(b, Vector3(-0.020, -0.030, 0.360))

	_add_mag(root, Vector3(0.0, -0.146, 0.045), Vector3(0.042, 0.168, 0.078), 6.0)


## G36C：聚合物外壳 + 提把式导轨 + 短枪管 + 折叠托。
static func _build_g36(b: Batch, root: Node3D) -> void:
	b.box(Vector3(0.0, 0.010, 0.000), Vector3(0.056, 0.076, 0.300),
			"polymer", Vector3.ZERO, 0.006)
	# 下机匣缩到 250mm：原来 260mm，后端面和上机匣后端面都落在 z=0.150 ——
	# 两个同向平面完全重合，侧后方看就是一条会闪的竖线。
	b.box(Vector3(0.0, -0.036, 0.020), Vector3(0.050, 0.036, 0.250),
			"steel", Vector3.ZERO, 0.003)
	# 弹匣井 z 向加长到 -0.0225..0.0925：兜住插进去的斜匣口
	b.box(Vector3(0.0, -0.054, 0.035), Vector3(0.048, 0.022, 0.115),
			"steel", Vector3.ZERO, 0.0025)
	_trigger_group(b, 0.010, 0.080, -0.054, -0.086)
	# 前移 2mm：下机匣缩短后，15° 握把的顶面后角会从新的机匣后端面探出来。
	_grip(b, Vector3(0.0, -0.095, 0.110), Vector3(0.034, 0.094, 0.044), 15.0,
			"polymer", 0.012)

	# 提把：底座 + 两根立柱 + 顶部导轨
	# 底座原来也是 24mm 宽，和导轨基座同宽同向 —— 两条侧壁完全共面（各 2625mm²，
	# 整条提把侧面都在闪）。收窄到 20mm，导轨两侧各悬出 2mm，变成正常的"轨压座"。
	b.box(Vector3(0.0, 0.054, -0.020), Vector3(0.020, 0.014, 0.230),
			"steel", Vector3.ZERO, 0.002)
	b.box(Vector3(0.0, 0.042, 0.070), Vector3(0.014, 0.020, 0.014),
			"steel", Vector3.ZERO, 0.001)
	b.box(Vector3(0.0, 0.042, -0.115), Vector3(0.014, 0.020, 0.014),
			"steel", Vector3.ZERO, 0.001)
	_rail(b, 0.085, -0.125, 0.0555)

	# 护木 + 散热槽
	# 后端延长到 -0.140（机匣尾面 -0.150 之前 10mm 埋进机匣），前端 -0.345 包住枪管后端
	b.box(Vector3(0.0, 0.006, -0.2425), Vector3(0.048, 0.062, 0.205),
			"polymer", Vector3.ZERO, 0.005)
	for i in 4:
		b.box(Vector3(-0.0245, 0.004, -0.190 - 0.040 * float(i)),
				Vector3(0.0015, 0.016, 0.026), "port", Vector3.ZERO, 0.0)
	b.cylinder(Vector3(0.0, 0.016, -0.445), 0.010, 0.210, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	_flash_hider(b, -0.548, 0.016, 0.011)

	# 折叠托
	b.box(Vector3(0.0, 0.012, 0.170), Vector3(0.040, 0.050, 0.060),
			"steel", Vector3.ZERO, 0.002)
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * 0.014, 0.016, 0.272), Vector3(0.008, 0.012, 0.150),
				"steel", Vector3.ZERO, 0.001)
	b.box(Vector3(0.0, 0.016, 0.350), Vector3(0.042, 0.074, 0.014),
			"polymer", Vector3.ZERO, 0.003)
	# 托垫比托板大 2mm（原来 1mm：0.5mm 的台阶比一个像素还细，只会显成一条暗缝）
	b.box(Vector3(0.0, 0.016, 0.352), Vector3(0.048, 0.080, 0.024),
			"rubber", Vector3.ZERO, 0.002)
	_add_mag(root, Vector3(0.0, -0.145, 0.020), Vector3(0.038, 0.160, 0.072), 4.0)


# ================================================================ 冲锋枪
## MP5 / MP7 / UMP45：管状机匣 + 左侧拉机柄套管 + 伸缩托 + 弯弹匣。
static func _build_smg(b: Batch, root: Node3D, id: String) -> void:
	b.box(Vector3(0.0, 0.010, -0.005), Vector3(0.048, 0.070, 0.250),
			"steel", Vector3.ZERO, 0.007)
	b.box(Vector3(0.0, -0.026, 0.005), Vector3(0.044, 0.038, 0.200),
			"steel", Vector3.ZERO, 0.003)
	# 弹匣井比下机匣窄 1.4mm：两者原来等宽且 y 向重叠 5mm，端面切平后侧壁共面
	b.box(Vector3(0.0, -0.050, 0.020), Vector3(0.0426, 0.020, 0.080),
			"steel", Vector3.ZERO, 0.002)
	_trigger_group(b, -0.005, 0.062, -0.046, -0.078)
	# 握把前移 20mm、顶上 12mm：原来握把顶面后角露在枪托座前面
	_grip(b, Vector3(0.0, -0.082, 0.075), Vector3(0.032, 0.092, 0.042), 14.0,
			"polymer", 0.012)

	# 左侧拉机柄套管（MP5 的标志）
	b.cylinder(Vector3(-0.026, 0.032, -0.100), 0.009, 0.150, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(-0.030, 0.036, -0.178), 0.008, 0.022, "steel",
			Vector3(90.0, 0.0, 0.0), 10)
	b.box(Vector3(-0.033, 0.036, -0.188), Vector3(0.014, 0.012, 0.014),
			"steel", Vector3.ZERO, 0.001)

	# 顶部导轨（全息/红点都落在这条线上）
	_rail(b, 0.100, -0.100, 0.046)
	# 抛壳窗 + 快慢机
	b.box(Vector3(0.0245, 0.020, 0.000), Vector3(0.0012, 0.014, 0.040),
			"port", Vector3.ZERO, 0.0)
	b.cylinder(Vector3(-0.0245, -0.008, 0.055), 0.006, 0.008, "steel",
			Vector3(0.0, 0.0, 90.0), 8)
	b.box(Vector3(-0.027, -0.014, 0.062), Vector3(0.005, 0.010, 0.016),
			"steel", Vector3.ZERO, 0.001)

	# 护木 + 散热槽
	# 后端延长到 -0.110（插进机匣 20mm）：原来正好停在机匣前端面 -0.130 上，
	# 两个端面互为镜像、零重叠，交界处就是一条切不干净的硬缝。
	b.box(Vector3(0.0, 0.004, -0.190), Vector3(0.046, 0.056, 0.160),
			"polymer", Vector3.ZERO, 0.004)
	for i in 3:
		b.box(Vector3(-0.0245, 0.004, -0.165 - 0.035 * float(i)),
				Vector3(0.0015, 0.014, 0.022), "port", Vector3.ZERO, 0.0)
	b.cylinder(Vector3(0.0, 0.016, -0.280), 0.008, 0.100, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(0.0, 0.016, -0.312), 0.011, 0.014, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	_sling(b, Vector3(-0.020, -0.010, -0.180), 0.005)

	# 枪托：MP7/MP5 是细钢杆，UMP45 是折叠实心托
	b.box(Vector3(0.0, 0.016, 0.128), Vector3(0.042, 0.056, 0.040),
			"steel", Vector3.ZERO, 0.002)
	if id == "ump45":
		# UMP 的实心折叠托：原来托体前端停在 0.160，枪托座后端在 0.148 ——
		# 中间 12mm 是空的，侧面能看穿；而且托体长 150mm，把托垫整块埋进了自己体内。
		# 现在前端插进托座 5mm、后端退到 0.257，正好压住托垫 2mm。
		b.box(Vector3(0.0, 0.014, 0.200), Vector3(0.040, 0.062, 0.114),
				"polymer", Vector3.ZERO, 0.004)
	else:
		for s in [-1.0, 1.0]:
			# 钢杆后端原来停在 0.250，托板前缘 0.255 —— 中间 5mm 是空的，托板看着像悬空
			b.box(Vector3(s * 0.012, 0.016, 0.199), Vector3(0.006, 0.010, 0.118),
					"steel", Vector3.ZERO, 0.001)
	b.box(Vector3(0.0, 0.016, 0.262), Vector3(0.040, 0.070, 0.014),
			"polymer", Vector3.ZERO, 0.003)
	# 托垫比托板大 2mm，避免 1mm 的"薄台阶"
	b.box(Vector3(0.0, 0.016, 0.267), Vector3(0.046, 0.076, 0.016),
			"rubber", Vector3.ZERO, 0.002)
	_add_mag(root, Vector3(0.0, -0.1375, 0.018), Vector3(0.034, 0.155, 0.066),
			4.0, 10.0)


# ================================================================ 霰弹枪
## Benelli M4：长枪管 + 下挂弹管 + 泵动护木 + 侧面黄铜弹壳。
## 机匣顶部架一小段托桥：iron_ak 的后照门底座在 y=0.058，没有它就会悬空。
static func _build_shotgun(b: Batch, root: Node3D, _id: String) -> void:
	b.box(Vector3(0.0, 0.012, 0.020), Vector3(0.058, 0.072, 0.300),
			"steel", Vector3.ZERO, BEVEL_BODY)
	b.box(Vector3(0.0, -0.028, 0.030), Vector3(0.052, 0.040, 0.260),
			"steel", Vector3.ZERO, 0.003)
	# 后照门托桥
	b.box(Vector3(0.0, 0.055, 0.085), Vector3(0.030, 0.020, 0.120),
			"steel", Vector3.ZERO, 0.002)
	_trigger_group(b, 0.005, 0.085, -0.048, -0.082)
	_grip(b, Vector3(0.0, -0.090, 0.118), Vector3(0.034, 0.095, 0.044), 16.0,
			"polymer", 0.012)

	# 枪管（顶部正好托住前准星座）+ 下挂弹管 + 枪管箍
	# 枪管后端延长到 -0.110、弹管后端到 -0.120：两根管原来都停在机匣前端面
	# 之外（-0.160 / -0.150），中间 20~30mm 完全空着，是另一个"看穿枪身"的洞。
	# 现在两根都插进机匣，后端盖被机匣挡住。
	b.cylinder(Vector3(0.0, 0.020, -0.335), 0.017, 0.450, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(0.0, -0.024, -0.320), 0.013, 0.400, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	# 枪管箍：y 向加高到 80mm，上下各包住枪管/弹管 3mm ——
	# 原来箍顶面 y=0.037 正好等于枪管顶面，圆柱和平面相切，交界处一条亮线在闪。
	b.box(Vector3(0.0, 0.000, -0.440), Vector3(0.048, 0.080, 0.018),
			"steel", Vector3.ZERO, 0.002)
	# 枪口套环往前挪 4mm 咬住枪管：原来环的后端盖和枪管前端盖正好共面
	b.cylinder(Vector3(0.0, 0.020, -0.566), 0.019, 0.020, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(0.0, 0.020, -0.566), 0.006, 0.024, "steel",
			Vector3(90.0, 0.0, 0.0), 8)

	# 泵动护木 + 竖向散热槽
	b.box(Vector3(0.0, -0.004, -0.290), Vector3(0.052, 0.058, 0.180),
			"polymer", Vector3.ZERO, 0.005)
	for i in 7:
		b.box(Vector3(-0.0265, -0.010, -0.215 - 0.024 * float(i)),
				Vector3(0.0015, 0.038, 0.008), "port", Vector3.ZERO, 0.0)
	for i in 7:
		b.box(Vector3(0.0, -0.0335, -0.215 - 0.024 * float(i)),
				Vector3(0.036, 0.0015, 0.008), "port", Vector3.ZERO, 0.0)

	# 右侧抛壳窗 + 底部装填口
	b.box(Vector3(0.0292, 0.020, 0.020), Vector3(0.0012, 0.020, 0.070),
			"port", Vector3.ZERO, 0.0)
	b.box(Vector3(0.0, -0.049, 0.030), Vector3(0.026, 0.0015, 0.080),
			"port", Vector3.ZERO, 0.0)

	# 左侧弹壳桥：四发黄铜弹壳 + 底板
	b.box(Vector3(-0.033, -0.001, 0.030), Vector3(0.006, 0.030, 0.150),
			"polymer", Vector3.ZERO, 0.001)
	for i in 4:
		b.cylinder(Vector3(-0.036, 0.002, -0.025 + 0.036 * float(i)),
				0.0075, 0.034, "brass", Vector3(90.0, 0.0, 0.0), 10)

	# 枪托
	b.box(Vector3(0.0, 0.010, 0.180), Vector3(0.040, 0.060, 0.050),
			"steel", Vector3.ZERO, 0.002)
	b.box(Vector3(0.0, 0.005, 0.280), Vector3(0.044, 0.075, 0.170),
			"polymer", Vector3.ZERO, 0.004)
	b.box(Vector3(0.0, 0.045, 0.300), Vector3(0.036, 0.018, 0.110),
			"polymer", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, 0.002, 0.366), Vector3(0.045, 0.078, 0.024),
			"rubber", Vector3.ZERO, 0.003)
	_sling(b, Vector3(-0.020, -0.028, 0.335))


# ================================================================ 精确射手 / 狙击
## 长机匣 + 重型枪管 + 枪口制退器 + 可调枪托 + 脚架。
static func _build_sniper(b: Batch, root: Node3D, id: String) -> void:
	var heavy := id == "m24"
	b.box(Vector3(0.0, 0.008, 0.000), Vector3(0.050, 0.068, 0.360),
			"steel", Vector3.ZERO, BEVEL_BODY)
	b.box(Vector3(0.0, -0.028, 0.020), Vector3(0.048, 0.044, 0.300),
			"steel", Vector3.ZERO, BEVEL_BODY)
	b.box(Vector3(0.0, -0.054, 0.045), Vector3(0.050, 0.022, 0.090),
			"steel", Vector3.ZERO, 0.0025)
	_trigger_group(b, 0.030, 0.100, -0.048, -0.084)
	_grip(b, Vector3(0.0, -0.090, 0.140), Vector3(0.034, 0.095, 0.046), 14.0,
			"polymer", 0.012)
	_rail(b, 0.145, -0.220, 0.046)

	# 枪管：机匣段粗、前段细
	# 机匣段后端原来停在 -0.190，机匣前面是 -0.180 —— 中间 10mm 是空的；
	# 加长到 0.250 让后端插进机匣 10mm。
	b.cylinder(Vector3(0.0, 0.016, -0.295), 0.0140, 0.250, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(0.0, 0.016, -0.500), 0.0105, 0.420, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	# 枪口制退器：粗一圈 + 三条开槽 + 两侧泄气孔
	var brake_r := 0.018 if heavy else 0.015
	b.cylinder(Vector3(0.0, 0.016, -0.722), brake_r, 0.055, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(0.0, 0.016, -0.744), brake_r * 1.08, 0.012, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	for i in 3:
		b.box(Vector3(0.0, 0.016 + brake_r * 0.92, -0.736 + 0.016 * float(i)),
				Vector3(brake_r * 2.1, 0.003, 0.006), "port", Vector3.ZERO, 0.0)
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * brake_r * 0.92, 0.016, -0.710),
				Vector3(0.003, brake_r * 1.6, 0.010), "port", Vector3.ZERO, 0.0)

	# 机匣左侧的空仓挂机 / 弹匣释放 / QD 背带座
	b.box(Vector3(-0.0265, -0.020, 0.055), Vector3(0.006, 0.010, 0.022),
			"steel", Vector3.ZERO, 0.001)
	b.cylinder(Vector3(-0.0265, -0.030, 0.020), 0.0055, 0.008, "steel",
			Vector3(0.0, 0.0, 90.0), 8)
	_sling(b, Vector3(-0.026, -0.014, 0.160), 0.006)

	# 右侧拉栓：圆柱 + 球头（这里用倒角很重的方头近似）
	b.cylinder(Vector3(0.030, 0.026, 0.100), 0.006, 0.026, "steel",
			Vector3(0.0, 0.0, 90.0), 8)
	b.box(Vector3(0.046, 0.026, 0.100), Vector3(0.014, 0.014, 0.014),
			"steel", Vector3.ZERO, 0.005)

	# 枪托：颈托 + 托体 + 贴腮 + 橡胶托垫 + 单脚架
	b.box(Vector3(0.0, 0.008, 0.195), Vector3(0.046, 0.066, 0.060),
			"steel", Vector3.ZERO, 0.002)
	b.box(Vector3(0.0, 0.000, 0.315), Vector3(0.048, 0.085, 0.200),
			"polymer", Vector3.ZERO, 0.004)
	b.box(Vector3(0.0, 0.050, 0.320), Vector3(0.040, 0.022, 0.120),
			"polymer", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, 0.000, 0.417), Vector3(0.050, 0.088, 0.024),
			"rubber", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, -0.052, 0.330), Vector3(0.020, 0.040, 0.020),
			"steel", Vector3.ZERO, 0.002)
	_sling(b, Vector3(-0.022, -0.030, 0.380))

	# 脚架：腿顶插进枪管下方，脚垫接在腿底
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * 0.024, -0.040, -0.400), Vector3(0.007, 0.150, 0.007),
				"steel", Vector3(0.0, 0.0, s * 20.0), 0.001)
		b.box(Vector3(s * 0.050, -0.113, -0.400), Vector3(0.014, 0.008, 0.020),
				"rubber", Vector3.ZERO, 0.002)

	_add_mag(root, Vector3(0.0, -0.128, 0.045), Vector3(0.040, 0.125, 0.072), 4.0)


# ================================================================ 轻机枪
## M249：宽机匣 + 弹链箱（Mag 节点）+ 散热罩 + 两脚架；RPK：AK 骨架 + 弹鼓 + 长枪管。
static func _build_lmg(b: Batch, root: Node3D, id: String) -> void:
	if id == "rpk":
		_build_rpk(b, root)
		return

	b.box(Vector3(0.0, 0.000, 0.000), Vector3(0.070, 0.100, 0.400),
			"steel", Vector3.ZERO, 0.004)
	# 受弹机盖（压到 y=0.055，给管式红点留出光路）
	b.box(Vector3(0.0, 0.045, 0.010), Vector3(0.064, 0.020, 0.240),
			"steel", Vector3.ZERO, 0.003)
	# 提把护条：原来 y=0.045、半径 5mm，顶面正好等于机匣顶面 0.050，
	# 整根圆柱和机匣顶面相切 —— 一条 250mm 长的亮线在闪。抬高 1.5mm 让杆露出来。
	b.cylinder(Vector3(-0.033, 0.0465, 0.010), 0.005, 0.250, "steel",
			Vector3(90.0, 0.0, 0.0), 8)
	b.box(Vector3(0.0, -0.028, 0.020), Vector3(0.066, 0.040, 0.320),
			"steel", Vector3.ZERO, 0.003)
	# 供弹座：把弹箱和机匣连起来
	b.box(Vector3(0.0, -0.060, -0.020), Vector3(0.060, 0.045, 0.140),
			"steel", Vector3.ZERO, 0.002)
	_trigger_group(b, 0.030, 0.095, -0.050, -0.086)
	_grip(b, Vector3(0.0, -0.090, 0.130), Vector3(0.036, 0.100, 0.048), 18.0,
			"polymer", 0.010)

	# 顶部导轨：红点镜座从这里夹上去
	_rail(b, 0.100, -0.120, 0.058, 0.030)
	# 提把兼护条：压在镜座下沿以下
	b.box(Vector3(0.0, 0.052, 0.130), Vector3(0.018, 0.012, 0.070),
			"steel", Vector3.ZERO, 0.002)

	# 散热罩 + 散热槽 + 枪管
	b.box(Vector3(0.0, 0.010, -0.300), Vector3(0.060, 0.060, 0.240),
			"steel", Vector3.ZERO, 0.004)
	for s in [-1.0, 1.0]:
		for i in 5:
			b.box(Vector3(s * 0.0305, 0.010, -0.230 - 0.035 * float(i)),
					Vector3(0.0015, 0.016, 0.022), "port", Vector3.ZERO, 0.0)
	b.box(Vector3(0.0, 0.036, -0.430), Vector3(0.036, 0.036, 0.032),
			"steel", Vector3.ZERO, 0.002)
	b.cylinder(Vector3(0.0, 0.016, -0.530), 0.011, 0.300, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	_flash_hider(b, -0.698, 0.016, 0.014)
	_sling(b, Vector3(0.0, -0.004, -0.450), 0.006)

	# 两脚架
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * 0.040, -0.078, -0.400), Vector3(0.008, 0.150, 0.008),
				"steel", Vector3(0.0, 0.0, s * 22.0), 0.001)
		b.box(Vector3(s * 0.068, -0.148, -0.400), Vector3(0.016, 0.008, 0.022),
				"rubber", Vector3.ZERO, 0.002)

	# 枪托
	# 托体前端插进机匣 3mm：原来正好停在机匣后端面 z=0.200 上，两个端面
	# 零重叠，且托体比机匣小一圈 —— 交界处是"台阶 + 一圈暗缝"。
	b.box(Vector3(0.0, -0.005, 0.297), Vector3(0.055, 0.085, 0.200),
			"polymer", Vector3.ZERO, 0.004)
	b.box(Vector3(0.0, 0.045, 0.310), Vector3(0.044, 0.020, 0.140),
			"polymer", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, -0.002, 0.403), Vector3(0.056, 0.088, 0.024),
			"rubber", Vector3.ZERO, 0.003)
	_sling(b, Vector3(-0.025, -0.035, 0.370))

	# 弹链箱比受弹机宽，往上插 2mm 就够（再多会在供弹座两侧露出一圈箱壁）
	_add_mag(root, Vector3(0.0, -0.150, -0.020), Vector3(0.100, 0.135, 0.160),
			0.0, 0.0, 0.002)


static func _build_rpk(b: Batch, root: Node3D) -> void:
	b.box(Vector3(0.0, 0.006, 0.000), Vector3(0.052, 0.070, 0.360),
			"steel", Vector3.ZERO, BEVEL_BODY)
	b.box(Vector3(0.0, 0.044, 0.010), Vector3(0.048, 0.014, 0.300),
			"steel", Vector3.ZERO, 0.005)
	b.box(Vector3(0.0, -0.030, 0.030), Vector3(0.048, 0.030, 0.100),
			"steel", Vector3.ZERO, 0.0025)
	_trigger_group(b, 0.012, 0.082, -0.045, -0.082)
	# 枪身底面 -0.025、握把顶面 -0.044：和 AK 一样空 19mm
	_grip(b, Vector3(0.0, -0.088, 0.115), Vector3(0.034, 0.094, 0.046), 20.0,
			"polymer", 0.032)
	_rail(b, 0.110, -0.190, 0.055)

	# 护木 + 导气管
	b.box(Vector3(0.0, 0.005, -0.285), Vector3(0.048, 0.060, 0.230),
			"polymer", Vector3.ZERO, 0.004)
	for i in 3:
		b.box(Vector3(-0.0255, 0.005, -0.230 - 0.045 * float(i)),
				Vector3(0.0015, 0.016, 0.026), "port", Vector3.ZERO, 0.0)
	b.cylinder(Vector3(0.0, 0.044, -0.300), 0.008, 0.280, "steel",
			Vector3(90.0, 0.0, 0.0), 10)
	b.box(Vector3(0.0, 0.020, -0.450), Vector3(0.030, 0.032, 0.034),
			"steel", Vector3.ZERO, 0.002)
	b.cylinder(Vector3(0.0, 0.016, -0.510), 0.011, 0.340, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.cylinder(Vector3(0.0, 0.016, -0.690), 0.016, 0.030, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.box(Vector3(0.0, 0.030, -0.695), Vector3(0.036, 0.004, 0.018),
			"port", Vector3.ZERO, 0.0)

	# 两脚架
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * 0.042, -0.038, -0.480), Vector3(0.008, 0.150, 0.008),
				"steel", Vector3(0.0, 0.0, s * 22.0), 0.001)
		b.box(Vector3(s * 0.070, -0.108, -0.480), Vector3(0.016, 0.008, 0.022),
				"rubber", Vector3.ZERO, 0.002)

	# 固定托
	b.box(Vector3(0.0, 0.004, 0.285), Vector3(0.042, 0.074, 0.220),
			"polymer", Vector3.ZERO, 0.004)
	b.box(Vector3(0.0, 0.042, 0.295), Vector3(0.036, 0.016, 0.120),
			"polymer", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, 0.002, 0.393), Vector3(0.044, 0.078, 0.024),
			"rubber", Vector3.ZERO, 0.003)
	_sling(b, Vector3(-0.020, -0.026, 0.350))

	# 供弹塔 + 弹鼓
	# 塔顶原来停在 -0.030，机匣底面 -0.025 —— 中间 5mm 悬空；
	# 加高到 -0.020 顶进机匣，塔底埋进弹鼓 15mm。
	b.box(Vector3(0.0, -0.050, 0.030), Vector3(0.050, 0.060, 0.070),
			"steel", Vector3.ZERO, 0.002)
	_add_drum(root, Vector3(0.0, -0.135, 0.030), 0.070, 0.075)


# ================================================================ 手枪
## 套筒 + 聚合物套筒座 + 三点机瞄；套筒后段切防滑纹，握把做橡胶护板。
static func _build_pistol(b: Batch, root: Node3D, _id: String) -> void:
	# 型号差异不能只靠沿 Z 拉伸：P320 是短套筒 + 导轨的聚合物枪，
	# 沙漠之鹰是更宽更厚的导气式大枪，两种轮廓单独建，其余沿用 M9 布局。
	if _id == "p320":
		_build_p320(b)
		return
	if _id == "deagle":
		_build_deagle(b)
		return
	b.box(Vector3(0.0, 0.030, -0.020), Vector3(0.030, 0.034, 0.190),
			"steel", Vector3.ZERO, 0.002)
	b.box(Vector3(0.0, 0.000, 0.010), Vector3(0.026, 0.030, 0.140),
			"polymer", Vector3.ZERO, 0.003)
	# 套筒防滑纹：两侧各五道深色细槽
	for s in [-1.0, 1.0]:
		for i in 5:
			b.box(Vector3(s * 0.0152, 0.030, 0.052 - 0.007 * float(i)),
					Vector3(0.0012, 0.026, 0.003), "port", Vector3.ZERO, 0.0)
	# 右侧抛壳窗 / 左侧空仓挂机
	b.box(Vector3(0.0152, 0.038, -0.010), Vector3(0.0012, 0.012, 0.035),
			"port", Vector3.ZERO, 0.0)
	b.box(Vector3(-0.0148, 0.020, 0.030), Vector3(0.0015, 0.008, 0.020),
			"steel", Vector3.ZERO, 0.001)
	b.box(Vector3(-0.0148, 0.006, 0.050), Vector3(0.0015, 0.008, 0.016),
			"steel", Vector3.ZERO, 0.001)
	# 后部防咬手护尾 + 击锤：都从套筒座尾端长出来，不能悬在套筒后面
	# 护尾比套筒座宽 0.6mm：两者等宽且 z 向重叠 13mm，端面切平后侧壁会共面
	b.box(Vector3(0.0, 0.012, 0.082), Vector3(0.0266, 0.040, 0.030),
			"polymer", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, 0.033, 0.090), Vector3(0.008, 0.014, 0.010),
			"steel", Vector3(-25.0, 0.0, 0.0), 0.001)
	b.box(Vector3(0.0, 0.014, -0.098), Vector3(0.026, 0.020, 0.030),
			"steel", Vector3.ZERO, 0.002)
	# 枪管 + 枪口套环
	b.cylinder(Vector3(0.0, 0.026, -0.135), 0.0075, 0.075, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.torus(Vector3(0.0, 0.026, -0.100), 0.006, 0.010, "steel",
			Vector3(90.0, 0.0, 0.0), 8, 6)
	# 扳机组 + 握把（握把底盖就是弹匣底板）
	_trigger_group(b, -0.030, 0.036, -0.015, -0.060)
	_grip(b, Vector3(0.0, -0.062, 0.056), Vector3(0.028, 0.098, 0.044), 12.0,
			"polymer", 0.010)
	# 握把侧面护板
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * 0.0145, -0.070, 0.052), Vector3(0.0012, 0.070, 0.032),
				"rubber", Vector3(-12.0, 0.0, 0.0), 0.001)


## P320：方正短套筒 + 前后防滑纹 + 皮卡汀尼导轨，聚合物套筒座，
## 握把角比 M9 直一档（10° vs 12°），辨识点是套筒前段的斜切与导轨。
static func _build_p320(b: Batch) -> void:
	b.box(Vector3(0.0, 0.031, -0.018), Vector3(0.031, 0.034, 0.176),
			"steel", Vector3.ZERO, 0.0025)
	# 套筒前段下沉的斜切：P320 枪口端比后段矮一截
	b.box(Vector3(0.0, 0.026, -0.100), Vector3(0.029, 0.026, 0.022),
			"steel", Vector3(6.0, 0.0, 0.0), 0.002)
	# 前后防滑纹：每侧前四道、后四道
	for s in [-1.0, 1.0]:
		for i in 4:
			b.box(Vector3(s * 0.0158, 0.031, 0.050 - 0.008 * float(i)),
					Vector3(0.0012, 0.028, 0.0035), "port", Vector3.ZERO, 0.0)
			b.box(Vector3(s * 0.0158, 0.031, -0.064 - 0.008 * float(i)),
					Vector3(0.0012, 0.026, 0.0035), "port", Vector3.ZERO, 0.0)
	# 抛壳窗（右）+ 抽壳钩（左）
	b.box(Vector3(0.0158, 0.039, -0.008), Vector3(0.0012, 0.012, 0.032),
			"port", Vector3.ZERO, 0.0)
	b.box(Vector3(-0.0155, 0.024, 0.022), Vector3(0.0015, 0.008, 0.018),
			"steel", Vector3.ZERO, 0.001)
	# 套筒座：短防尘盖 + 三段皮卡汀尼导轨齿
	b.box(Vector3(0.0, 0.002, 0.008), Vector3(0.027, 0.032, 0.146),
			"polymer", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, -0.014, -0.058), Vector3(0.024, 0.010, 0.056),
			"polymer", Vector3.ZERO, 0.002)
	for i in 3:
		b.box(Vector3(0.0, -0.0195, -0.040 - 0.014 * float(i)),
				Vector3(0.020, 0.004, 0.006), "polymer", Vector3.ZERO, 0.0008)
	# 枪管 + 枪口套环
	b.cylinder(Vector3(0.0, 0.026, -0.130), 0.0078, 0.078, "steel",
			Vector3(90.0, 0.0, 0.0), 12)
	b.torus(Vector3(0.0, 0.026, -0.096), 0.0062, 0.010, "steel",
			Vector3(90.0, 0.0, 0.0), 8, 6)
	# 扳机组 + 握把 + 侧护板
	_trigger_group(b, -0.034, 0.040, -0.016, -0.062)
	_grip(b, Vector3(0.0, -0.064, 0.058), Vector3(0.028, 0.100, 0.045), 10.0,
			"polymer", 0.012)
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * 0.0146, -0.072, 0.054), Vector3(0.0012, 0.074, 0.033),
				"rubber", Vector3(-10.0, 0.0, 0.0), 0.001)


## 沙漠之鹰：军绿涂装的 .50 AE 导气式手枪。宽套筒、顶部加强筋、
## 枪管罩与双侧导气管是它和常见手枪最大的外形差别；握把比 M9 厚 6mm。
static func _build_deagle(b: Batch) -> void:
	# 套筒：宽 38mm，顶面 0.048 —— 正好压在机瞄光轴 0.060 下面
	b.box(Vector3(0.0, 0.030, -0.026), Vector3(0.038, 0.036, 0.232),
			"od_green", Vector3.ZERO, 0.003)
	# 顶部纵向加强筋：德鹰标志性的方棱顶面
	b.box(Vector3(0.0, 0.0465, -0.030), Vector3(0.030, 0.005, 0.206),
			"od_green", Vector3.ZERO, 0.0012)
	# 前段枪管罩：比套筒窄、比套筒高，一直伸到枪口
	b.box(Vector3(0.0, 0.034, -0.156), Vector3(0.030, 0.028, 0.062),
			"od_green", Vector3.ZERO, 0.0025)
	# 双侧导气管：机头两块方形凸起
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * 0.0198, 0.022, -0.116), Vector3(0.011, 0.016, 0.066),
				"steel", Vector3.ZERO, 0.0015)
	# 套筒防滑纹（后段两侧各五道）
	for s in [-1.0, 1.0]:
		for i in 5:
			b.box(Vector3(s * 0.0195, 0.030, 0.052 - 0.009 * float(i)),
					Vector3(0.0014, 0.030, 0.004), "port", Vector3.ZERO, 0.0)
	# 抛壳窗 + 外露击锤 + 套筒后端板
	b.box(Vector3(0.0195, 0.040, -0.010), Vector3(0.0012, 0.013, 0.038),
			"port", Vector3.ZERO, 0.0)
	b.box(Vector3(0.0, 0.036, 0.104), Vector3(0.008, 0.018, 0.012),
			"steel", Vector3(-22.0, 0.0, 0.0), 0.001)
	b.box(Vector3(0.0, 0.028, 0.104), Vector3(0.032, 0.030, 0.012),
			"od_green", Vector3.ZERO, 0.0015)
	# 枪口：粗枪管 + 枪口制退器 + 三道泄压槽
	b.cylinder(Vector3(0.0, 0.030, -0.196), 0.0115, 0.040, "steel",
			Vector3(90.0, 0.0, 0.0), 14)
	b.cylinder(Vector3(0.0, 0.030, -0.214), 0.0128, 0.020, "steel",
			Vector3(90.0, 0.0, 0.0), 14)
	for i in 3:
		b.box(Vector3(0.0, 0.0455, -0.204 - 0.008 * float(i)),
				Vector3(0.016, 0.004, 0.005), "port", Vector3.ZERO, 0.0)
	# 套筒座：大号聚合物/钢混合框架 + 防尘盖
	b.box(Vector3(0.0, 0.000, 0.014), Vector3(0.034, 0.034, 0.180),
			"od_green", Vector3.ZERO, 0.003)
	b.box(Vector3(0.0, -0.014, -0.070), Vector3(0.030, 0.012, 0.062),
			"od_green", Vector3.ZERO, 0.002)
	# 加大的扳机护圈（.50 AE 的后坐需要更深的护圈）
	_trigger_group(b, -0.030, 0.048, -0.010, -0.078)
	# 握把：比 M9 厚 6mm、长 10mm，15° 后倾
	_grip(b, Vector3(0.0, -0.070, 0.066), Vector3(0.034, 0.108, 0.052), 15.0,
			"od_green", 0.014)
	for s in [-1.0, 1.0]:
		b.box(Vector3(s * 0.0178, -0.078, 0.062), Vector3(0.0014, 0.080, 0.038),
				"rubber", Vector3(-15.0, 0.0, 0.0), 0.001)
	# 弹匣底板（比常规手枪更宽）
	b.box(Vector3(0.0, -0.126, 0.094), Vector3(0.038, 0.010, 0.058),
			"steel", Vector3(-15.0, 0.0, 0.0), 0.0015)


# ================================================================ 瞄具
static func _add_sight(b: Batch, root: Node3D, def: WeaponDef) -> void:
	var optic: Dictionary = Optics.by_id(def.optic)
	var off: Vector3 = def.optic_offset

	# 光轴高度只认 WeaponDef.sight_height（weapon_defs 按 Optics 填好），
	# 模型的镜片/准星、ads_pos.y、HUD 分划全部围绕这同一个数摆放。
	# 落到某个具体瞄具上时，模型自己会把几何摆到这条线上，而不是反过来去改数。
	var h: float = def.sight_height
	if h <= 0.0:
		h = Optics.sight_height_of(def.optic)
	h += off.y
	var lat := Vector3(off.x, 0.0, off.z)

	# 镜片中心的 y 必须落在光轴上，所以用 h，不用 window_pos.y
	#（那是镜座高度的参考值，比光轴高 1cm 量级；照它建模型开镜会看着镜筒上沿）。
	var win: Vector3 = optic["window_pos"]
	var pos := Vector3(win.x + off.x, h, win.z + off.z)
	var r: float = optic["window_radius"]

	# 翻转 / 叠装这类组合瞄具由 OpticModels 装配（模型要换的话只改那个文件）。
	if Optics.is_multi_mode(def.optic):
		OpticModels.build(b, root, def, pos, r, def.optic_mode)
		return

	match String(optic["kind"]):
		"iron":
			match String(optic["id"]):
				"iron_ak":
					_iron_ak(b, h, lat)
				"iron_pistol":
					_iron_pistol(b, h, lat)
				_:
					_iron_ar(b, h, lat)
		"reflex":
			match String(optic["id"]):
				"reddot_micro":
					_reddot_micro(b, root, pos, r, def.optic)
				_:
					_reddot_tube(b, root, pos, r, def.optic)
		"holographic":
			_holo_sq(b, root, pos, r, def.optic)
		"prism":
			_prism(b, root, pos, r)
		"scope":
			if def.optic == "prism2x":
				_prism2x(b, root, pos, r)
			elif def.optic == "prism_thermal":
				_prism_square(b, root, pos, r)
			else:
				_scope(b, root, pos, r, Optics.zoom_of(def.optic))


## AR 觇孔：后照门是圆环，前准星柱顶、圆环中心都在 h 上，举镜才在一条光轴上。
## BoxMesh 以中心定位，所以柱心要下移半个柱高，柱顶才落在 h。
static func _iron_ar(b: Batch, h: float, lat: Vector3) -> void:
	var rear_z: float = 0.10 + lat.z
	var front_z: float = -0.44 + lat.z

	# Torus 默认躺在 XZ 平面（孔轴朝上），绕 X 转 90° 让孔轴对准枪管方向。
	b.torus(Vector3(lat.x, h, rear_z), 0.0035, 0.0075, "iron_rear",
			Vector3(90.0, 0.0, 0.0), 12, 8)

	# 支架：从机匣顶面托到圆环下沿，不能从圆环中间穿过去，否则挡光路。
	var post_top: float = h - 0.0075
	var post_bottom := 0.038
	if post_top > post_bottom:
		b.box(Vector3(lat.x, (post_bottom + post_top) * 0.5, rear_z),
				Vector3(0.006, post_top - post_bottom, 0.006), "iron_rear",
				Vector3.ZERO, 0.0)

	# 前准星柱 3x30x3mm，柱顶 = h；外侧两片 A2 护翼比柱高，只护两侧。
	b.box(Vector3(lat.x, h - 0.015, front_z), Vector3(0.003, 0.030, 0.003),
			"iron_front", Vector3.ZERO, 0.0)
	# 准星座：从枪管托到护翼根部，护翼才不会悬空。
	b.box(Vector3(lat.x, h - 0.030, front_z), Vector3(0.030, 0.036, 0.014),
			"iron_front", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x - 0.016, h, front_z), Vector3(0.004, 0.036, 0.006),
			"iron_front", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x + 0.016, h, front_z), Vector3(0.004, 0.036, 0.006),
			"iron_front", Vector3.ZERO, 0.0)


## AK 缺口：后照门是两块"耳朵"中间留缺口，缺口的底边落在 h 上；
## 前准星柱顶也是 h，瞄准时柱顶正好落进缺口。
static func _iron_ak(b: Batch, h: float, lat: Vector3) -> void:
	var rear_z: float = 0.08 + lat.z
	var front_z: float = -0.40 + lat.z

	b.box(Vector3(lat.x - 0.008, h + 0.006, rear_z), Vector3(0.005, 0.012, 0.006),
			"iron_rear", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x + 0.008, h + 0.006, rear_z), Vector3(0.005, 0.012, 0.006),
			"iron_rear", Vector3.ZERO, 0.0)
	# 缺口底板把两耳连起来，顶面压在 h 下方，保证缺口是通的。
	b.box(Vector3(lat.x, h - 0.008, rear_z), Vector3(0.026, 0.008, 0.008),
			"iron_rear", Vector3.ZERO, 0.0)
	var post_top: float = h - 0.012
	var post_bottom := 0.036
	if post_top > post_bottom:
		b.box(Vector3(lat.x, (post_bottom + post_top) * 0.5, rear_z),
				Vector3(0.007, post_top - post_bottom, 0.007), "iron_rear",
				Vector3.ZERO, 0.0)

	# 前准星：柱顶 = h，两侧护耳比柱略高，底下用准星座托住。
	b.box(Vector3(lat.x, h - 0.015, front_z), Vector3(0.003, 0.030, 0.003),
			"iron_front", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x, h - 0.026, front_z), Vector3(0.026, 0.016, 0.014),
			"iron_front", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x - 0.012, h, front_z), Vector3(0.004, 0.034, 0.006),
			"iron_front", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x + 0.012, h, front_z), Vector3(0.004, 0.034, 0.006),
			"iron_front", Vector3.ZERO, 0.0)


## 手枪三点：后缺口两块方块的顶面 = h，前点方块顶面 = h，三点一线。
static func _iron_pistol(b: Batch, h: float, lat: Vector3) -> void:
	var rear_z: float = 0.03 + lat.z
	var front_z: float = -0.10 + lat.z

	b.box(Vector3(lat.x - 0.006, h - 0.004, rear_z), Vector3(0.004, 0.008, 0.004),
			"iron_rear", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x + 0.006, h - 0.004, rear_z), Vector3(0.004, 0.008, 0.004),
			"iron_rear", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x, h - 0.012, rear_z), Vector3(0.020, 0.008, 0.006),
			"iron_rear", Vector3.ZERO, 0.0)

	b.box(Vector3(lat.x, h - 0.003, front_z), Vector3(0.003, 0.006, 0.003),
			"iron_front", Vector3.ZERO, 0.0)
	b.box(Vector3(lat.x, h - 0.011, front_z), Vector3(0.006, 0.012, 0.006),
			"iron_front", Vector3.ZERO, 0.0)


## 圆角矩形筒：沿"圆角矩形"路径生成外壁 + 内壁 + 前后端环。
## 用途是微型红点的"（  ）"外壳：左右圆角半径取半宽 ⇒ 左右各一个半圆、
## 上下留直边，从后面看窗口就是一个竖椭圆/括号形，而不是四四方方的窗。
## 只做壳、不做窗面：玻璃单独放，视线要能从中穿过去。
static func _rounded_rect_tube(b: Batch, center: Vector3, half_w: float, half_h: float,
		corner: float, length: float, thickness: float, mat_name: String) -> void:
	var c: float = clampf(corner, 0.0005, minf(half_w, half_h))
	var steps := 6
	var pts: Array[Vector2] = []
	var nrms: Array[Vector2] = []
	# 顺序：上直边 → 右上弧(90°→0°) → 右直边 → 右下弧(0°→-90°)
	#       → 下直边 → 左下弧(-90°→-180°) → 左直边 → 左上弧(180°→90°)，首尾相接。
	for i in steps + 1:
		var x := lerpf(-(half_w - c), half_w - c, float(i) / float(steps))
		pts.append(Vector2(x, half_h))
		nrms.append(Vector2(0.0, 1.0))
	for i in steps + 1:
		var a := PI * 0.5 - PI * 0.5 * float(i) / float(steps)
		pts.append(Vector2(half_w - c + cos(a) * c, half_h - c + sin(a) * c))
		nrms.append(Vector2(cos(a), sin(a)))
	for i in steps + 1:
		var y := lerpf(half_h - c, -(half_h - c), float(i) / float(steps))
		pts.append(Vector2(half_w, y))
		nrms.append(Vector2(1.0, 0.0))
	for i in steps + 1:
		var a := -PI * 0.5 * float(i) / float(steps)
		pts.append(Vector2(half_w - c + cos(a) * c, -(half_h - c) + sin(a) * c))
		nrms.append(Vector2(cos(a), sin(a)))
	for i in steps + 1:
		var x := lerpf(half_w - c, -(half_w - c), float(i) / float(steps))
		pts.append(Vector2(x, -half_h))
		nrms.append(Vector2(0.0, -1.0))
	for i in steps + 1:
		var a := -PI * 0.5 - PI * 0.5 * float(i) / float(steps)
		pts.append(Vector2(-(half_w - c) + cos(a) * c, -(half_h - c) + sin(a) * c))
		nrms.append(Vector2(cos(a), sin(a)))
	for i in steps + 1:
		var y := lerpf(-(half_h - c), half_h - c, float(i) / float(steps))
		pts.append(Vector2(-half_w, y))
		nrms.append(Vector2(-1.0, 0.0))
	for i in steps + 1:
		var a := PI - PI * 0.5 * float(i) / float(steps)
		pts.append(Vector2(-(half_w - c) + cos(a) * c, half_h - c + sin(a) * c))
		nrms.append(Vector2(cos(a), sin(a)))

	var hz := length * 0.5
	var half_t := thickness * 0.5
	var count := pts.size()
	var ident := Transform3D.IDENTITY
	var zaxis := Vector3(0.0, 0.0, 1.0)
	for i in count:
		var j := (i + 1) % count
		var p0 := pts[i]
		var p1 := pts[j]
		if p0.distance_squared_to(p1) < 1e-10:
			continue
		var n0 := nrms[i]
		var n1 := nrms[j]
		var nm := n0 + n1
		if nm.length_squared() < 1e-8:
			nm = n0
		nm = nm.normalized()
		var o0 := Vector3(center.x + p0.x + n0.x * half_t, center.y + p0.y + n0.y * half_t, center.z)
		var o1 := Vector3(center.x + p1.x + n1.x * half_t, center.y + p1.y + n1.y * half_t, center.z)
		var q0 := Vector3(center.x + p0.x - n0.x * half_t, center.y + p0.y - n0.y * half_t, center.z)
		var q1 := Vector3(center.x + p1.x - n1.x * half_t, center.y + p1.y - n1.y * half_t, center.z)
		var out_n := Vector3(nm.x, nm.y, 0.0)
		b.quad(mat_name, o0 - zaxis * hz, o1 - zaxis * hz, o1 + zaxis * hz, o0 + zaxis * hz, out_n, ident)
		b.quad(mat_name, q1 - zaxis * hz, q0 - zaxis * hz, q0 + zaxis * hz, q1 + zaxis * hz, -out_n, ident)
		b.quad(mat_name, q0 - zaxis * hz, q1 - zaxis * hz, o1 - zaxis * hz, o0 - zaxis * hz, -zaxis, ident)
		b.quad(mat_name, o0 + zaxis * hz, o1 + zaxis * hz, q1 + zaxis * hz, q0 + zaxis * hz, zaxis, ident)


## 半圆拱：把一段圆弧切成若干小方条拼出来。
## 不能直接用 torus —— 它只能画整圈，下半圈会穿进镜窗里挡住视线。
## 段长按弧长的 1.35 倍取，相邻两段互相压住，弧外侧不会露缝。
static func _arch(b: Batch, center: Vector3, radius: float, tube: float,
		mat_name: String, from_deg: float, to_deg: float, segments: int) -> void:
	var seg := maxi(3, segments)
	var a0 := deg_to_rad(from_deg)
	var a1 := deg_to_rad(to_deg)
	var step := (a1 - a0) / float(seg)
	var seg_len: float = absf(step) * radius * 1.35
	for i in seg:
		var mid: float = a0 + step * (float(i) + 0.5)
		var p := center + Vector3(cos(mid) * radius, sin(mid) * radius, 0.0)
		b.box(p, Vector3(seg_len, tube * 2.0, tube * 2.0), mat_name,
				Vector3(0.0, 0.0, rad_to_deg(mid) + 90.0), tube * 0.45)


## 微型红点（开放式方形，方形细边框 + 上下各一段小半圆护弧）。
## 用户 m03943 给了一张真品照片当参考：一个大方框（细边、整块通透）；
## m04276 定案：框顶、框底各一段细半弧，左右两侧不加东西。框里仍然只有
## 一个红点（HUD 的 dot 分划）。护弧都在框外，不挡光轴，也不会糊住 HUD 的点。
static func _reddot_micro(b: Batch, root: Node3D, pos: Vector3, r: float,
		optic_id: String) -> void:
	# 窗口比旧版更大、更方（旧版 1.78:1.02 横躺，参考图约 1.5:1），
	# 边框反而更薄：大窗口 + 细边才像开放式红点，粗边会显得像铁盒。
	var hw: float = r * 2.02
	var hh: float = r * 1.36
	var length := 0.040
	var thickness := 0.0018
	var front_z: float = pos.z - length * 0.5

	# 底座：导轨夹块 + 底壳 + 左侧大号快拆螺母（参考图左下角那个圆盘）。
	_rail_mount(b, Vector3(pos.x, pos.y, pos.z + 0.002), r * 0.86, 0.042)
	# 底壳比镜体窄：真品底座不跟着窗口一起放大，否则头重脚轻。
	var base_hw: float = maxf(0.012, hw * 0.62)
	b.box(Vector3(pos.x, pos.y - hh - 0.0055, pos.z),
			Vector3(base_hw * 2.0, 0.012, 0.044), "steel", Vector3.ZERO, 0.0012)
	b.box(Vector3(pos.x, pos.y - hh - 0.0150, pos.z),
			Vector3(0.024, 0.009, 0.034), "steel", Vector3.ZERO, 0.0010)
	b.cylinder(Vector3(pos.x - base_hw - 0.0048, pos.y - hh - 0.0075, pos.z + 0.004),
			0.0072, 0.010, "steel", Vector3(0.0, 0.0, 90.0), 12)
	b.cylinder(Vector3(pos.x - base_hw - 0.0102, pos.y - hh - 0.0075, pos.z + 0.004),
			0.0040, 0.0028, "port", Vector3(0.0, 0.0, 90.0), 10)

	# 主框（用户 m04324）：左右两条竖框封住，顶部敞开不封，底部保留 ——
	# 正面是一个 U 形开口窗（上沿没有横框），也没有任何圆弧护环。
	var edge: float = thickness * 1.6
	for sx in [-1.0, 1.0]:
		b.box(Vector3(pos.x + float(sx) * hw, pos.y, pos.z),
				Vector3(edge, hh * 2.0, length), "steel", Vector3.ZERO, edge * 0.35)
	b.box(Vector3(pos.x, pos.y - hh, pos.z),
			Vector3(hw * 2.0, edge, length), "steel", Vector3.ZERO, edge * 0.35)

	# 右侧电池盖：只保留这一处凸起，顶部让给护环，不再放调节旋钮。
	b.cylinder(Vector3(pos.x + hw + 0.0018, pos.y - hh * 0.30, pos.z + 0.004),
			0.0058, 0.0036, "steel", Vector3(0.0, 0.0, 90.0), 14)

	# 前窗镜片：方窗配方玻璃，整块淡色镀膜铺满窗口（参考图里框内是一整片通透的膜）。
	# 这里不能用圆盘 —— 圆盘在方框里会显出一圈椭圆边，看起来像贴了张纸。
	_glass(root, Vector3(pos.x, pos.y, front_z + 0.008), hw * 1.94, hh * 1.94, "glass")
	# 分划仍走 HUD 的 dot（一个红点），这里不放 3D 准星。
	_collimator(root, pos, r, optic_id)


## Aimpoint CompM 式管式红点。真品辨识点按顺序补齐，不再是"一根等径圆筒 + 两个圈"：
##   · 三段镜筒：物镜筒/目镜筒比中段粗一圈，段间用收口环断开；
##   · 前口金属端环 + 后口橡胶眼罩（软胶外翻，贴合眉骨）；
##   · 顶部高低旋钮、右侧风偏旋钮（都带端盖）、右侧电池盖；
##   · 底座鞍座把圆筒托住 + 左侧快拆螺母；
##   · 光路前后口中心不放实体，开镜视线直穿；玻璃是圆形镜片，藏在筒内。
## pos 仍是镜筒中心 = 光轴，HUD 分划按它投影，不能挪。
static func _reddot_tube(b: Batch, root: Node3D, pos: Vector3, r: float,
		optic_id: String) -> void:
	var length := 0.080
	var front_z: float = pos.z - length * 0.5
	var rear_z: float = pos.z + length * 0.5

	# 底座：导轨夹块 + 鞍座 + 左侧快拆螺母。
	_rail_mount(b, Vector3(pos.x, pos.y - 0.012, pos.z), r * 0.86, length * 0.70)
	b.box(Vector3(pos.x, pos.y - r - 0.0055, pos.z),
			Vector3(0.030, 0.013, length * 0.72), "steel", Vector3.ZERO, 0.0012)
	b.cylinder(Vector3(pos.x - 0.0205, pos.y - r - 0.0060, pos.z + 0.006),
			0.0070, 0.010, "steel", Vector3(0.0, 0.0, 90.0), 12)
	b.cylinder(Vector3(pos.x - 0.0260, pos.y - r - 0.0060, pos.z + 0.006),
			0.0040, 0.0028, "port", Vector3(0.0, 0.0, 90.0), 10)

	# 中段筒身 + 前后加粗的物镜/目镜筒（直径不同才有"镜筒"的层次）。
	_tube(b, pos, r, length * 0.84, "steel", 14)
	_tube(b, Vector3(pos.x, pos.y, front_z + 0.0100), r + 0.0018, 0.026, "steel", 14)
	_tube(b, Vector3(pos.x, pos.y, rear_z - 0.0130), r + 0.0014, 0.028, "steel", 14)
	# 段间收口环。
	_ring(b, Vector3(pos.x, pos.y, front_z + 0.0232), r + 0.0022, 0.0034)
	_ring(b, Vector3(pos.x, pos.y, rear_z - 0.0272), r + 0.0018, 0.0030)
	# 前口金属端环 + 后口橡胶眼罩（软胶比金属外圈再大一圈）。
	_ring(b, Vector3(pos.x, pos.y, front_z + 0.0008), r + 0.0026, 0.0038)
	b.torus(Vector3(pos.x, pos.y, rear_z - 0.0010), r + 0.0004, r + 0.0074, "rubber",
			Vector3(90.0, 0.0, 0.0), 14, 8)

	# 顶部高低旋钮（柱身 + 盖帽 + 端盖）+ 右侧风偏旋钮 + 右侧电池盖。
	b.cylinder(Vector3(pos.x, pos.y + r + 0.0040, pos.z + 0.008),
			0.0088, 0.0078, "steel", Vector3.ZERO, 14)
	b.cylinder(Vector3(pos.x, pos.y + r + 0.0082, pos.z + 0.008),
			0.0102, 0.0024, "steel", Vector3.ZERO, 14)
	b.cylinder(Vector3(pos.x, pos.y + r + 0.0098, pos.z + 0.008),
			0.0052, 0.0016, "port", Vector3.ZERO, 12)
	b.cylinder(Vector3(pos.x + r + 0.0032, pos.y - 0.0010, pos.z + 0.004),
			0.0080, 0.0070, "steel", Vector3(0.0, 0.0, 90.0), 14)
	b.cylinder(Vector3(pos.x + r + 0.0070, pos.y - 0.0010, pos.z + 0.004),
			0.0048, 0.0016, "port", Vector3(0.0, 0.0, 90.0), 12)
	b.cylinder(Vector3(pos.x + r + 0.0016, pos.y - 0.0060, pos.z + 0.026),
			0.0070, 0.0032, "steel", Vector3(0.0, 0.0, 90.0), 14)

	# 圆形镜片（用户 m03054：方板会在筒口露出四个角）；透明度按用户 m03265 回档。
	_round_glass(root, pos, r * 0.92, "tube_glass")
	_collimator(root, pos, r, optic_id)


## EOTech 式方形全息。真品的辨识特征全在这里，不再是"四条边拼一个方窗"：
##   · 一体外壳：前窗大方、后窗小一圈，两个框之间由左右侧板和顶盖连成实心壳；
##   · 斜置镜片：前窗玻璃向后倾约 8°（真品是把准直光折向眼睛的反射镜）；
##   · QD 快拆扳手在底座左侧，左右各一个调节旋钮（风偏/高低），后部顶上一块电池仓；
##   · 光路（前后窗中心）不放任何实体，开镜视线直穿，只看到玻璃与深色内衬。
## pos 是准直窗中心，也是 HUD 分划镜片投影的基准点，不能随便挪。
static func _holo_sq(b: Batch, root: Node3D, pos: Vector3, r: float,
		optic_id: String) -> void:
	var fw: float = r + 0.006     # 前窗半宽
	var fh: float = r + 0.002     # 前窗半高
	var rw: float = r - 0.001     # 后窗半宽（真品后窗明显比前窗窄一圈）
	var rh: float = r - 0.006     # 后窗半高
	var front_z: float = pos.z - 0.030
	var rear_z: float = pos.z + 0.030
	var bar := 0.005

	# 底座：导轨夹块 + 底壳。顶住镜体下沿，不会悬空。
	_rail_mount(b, Vector3(pos.x, pos.y, pos.z + 0.004), r * 0.9, 0.050)
	b.box(Vector3(pos.x, pos.y - rh - 0.006, pos.z),
			Vector3(rw * 2.0 + 0.010, 0.014, 0.060), "steel", Vector3.ZERO, 0.0012)
	b.box(Vector3(pos.x, pos.y - rh - 0.019, pos.z),
			Vector3(0.030, 0.012, 0.044), "steel", Vector3.ZERO, 0.0010)

	# 前窗框：四条实心框条，围出一个大方窗。
	b.box(Vector3(pos.x, pos.y + fh + bar * 0.5, front_z),
			Vector3(fw * 2.0 + bar * 2.0, bar, 0.012), "steel", Vector3.ZERO, 0.001)
	b.box(Vector3(pos.x, pos.y - fh - bar * 0.5, front_z),
			Vector3(fw * 2.0 + bar * 2.0, bar, 0.012), "steel", Vector3.ZERO, 0.001)
	b.box(Vector3(pos.x - fw - bar * 0.5, pos.y, front_z),
			Vector3(bar, fh * 2.0, 0.012), "steel", Vector3.ZERO, 0.001)
	b.box(Vector3(pos.x + fw + bar * 0.5, pos.y, front_z),
			Vector3(bar, fh * 2.0, 0.012), "steel", Vector3.ZERO, 0.001)

	# 后窗框：比前窗小，眼睛侧看到的是"窄框 + 大窗"的透视，全息的经典侧面轮廓。
	b.box(Vector3(pos.x, pos.y + rh + bar * 0.5, rear_z),
			Vector3(rw * 2.0 + bar * 2.0, bar, 0.010), "steel", Vector3.ZERO, 0.001)
	b.box(Vector3(pos.x, pos.y - rh - bar * 0.5, rear_z),
			Vector3(rw * 2.0 + bar * 2.0, bar, 0.010), "steel", Vector3.ZERO, 0.001)
	b.box(Vector3(pos.x - rw - bar * 0.5, pos.y, rear_z),
			Vector3(bar, rh * 2.0, 0.010), "steel", Vector3.ZERO, 0.001)
	b.box(Vector3(pos.x + rw + bar * 0.5, pos.y, rear_z),
			Vector3(bar, rh * 2.0, 0.010), "steel", Vector3.ZERO, 0.001)

	# 一体外壳：左右侧板 + 顶盖把前后框连起来。侧板只在外侧，不挡光路。
	var body_len: float = rear_z - front_z + 0.012
	var body_z: float = pos.z
	b.box(Vector3(pos.x - fw - bar * 0.5, pos.y, body_z),
			Vector3(bar, fh * 2.0, body_len), "steel", Vector3.ZERO, 0.001)
	b.box(Vector3(pos.x + fw + bar * 0.5, pos.y, body_z),
			Vector3(bar, fh * 2.0, body_len), "steel", Vector3.ZERO, 0.001)
	# 侧面分模凹槽：真品侧壳中上部有一道水平压线，光下有明暗过渡，
	# 有这一道侧面才不像一整块塑料。
	for sx in [-1.0, 1.0]:
		b.box(Vector3(pos.x + sx * (fw + bar * 0.5 + 0.0004), pos.y + fh * 0.30,
				body_z), Vector3(0.0014, 0.0034, body_len * 0.82),
				"port", Vector3.ZERO, 0.0003)
	b.box(Vector3(pos.x, pos.y + fh + bar * 0.5, body_z),
			Vector3(fw * 2.0, bar, body_len), "steel", Vector3.ZERO, 0.001)
	# 内衬：窗框内壁贴一层吸光深色，开镜贴近看不会是一圈被天空照亮的灰边。
	b.box(Vector3(pos.x, pos.y + fh - 0.0015, front_z + 0.006),
			Vector3(fw * 2.0 - 0.004, 0.003, 0.002), "port", Vector3.ZERO, 0.0004)
	b.box(Vector3(pos.x, pos.y - fh + 0.0015, front_z + 0.006),
			Vector3(fw * 2.0 - 0.004, 0.003, 0.002), "port", Vector3.ZERO, 0.0004)

	# 顶盖后段抬高的"肩线"：真品侧面是前低后高，不是一整块等高的砖。
	b.box(Vector3(pos.x, pos.y + fh + bar + 0.0025, rear_z - 0.014),
			Vector3(fw * 2.0 - 0.004, 0.005, 0.030), "steel", Vector3.ZERO, 0.0010)
	# 顶部电池仓：真品只是后段一块扁盖，凸起 3~4mm，压太低会像塔。
	b.box(Vector3(pos.x, pos.y + fh + bar + 0.0065, rear_z - 0.010),
			Vector3(0.020, 0.004, 0.026), "polymer", Vector3.ZERO, 0.0008)
	b.box(Vector3(pos.x, pos.y + fh + bar + 0.0092, rear_z - 0.010),
			Vector3(0.012, 0.0016, 0.016), "steel", Vector3.ZERO, 0.0004)

	# 调节旋钮：右侧两个短圆柱（轴沿 X），一前一后分别是风偏与高低。
	# 圆柱整部落到侧板外面，只留一个略小的接触面，别让侧板把它削成半圆。
	for kz in [pos.z - 0.012, pos.z + 0.012]:
		b.cylinder(Vector3(pos.x + fw + bar + 0.008, pos.y, kz),
				0.0062, 0.010, "steel", Vector3(0.0, 0.0, 90.0), 12)
		b.cylinder(Vector3(pos.x + fw + bar + 0.0135, pos.y, kz),
				0.0044, 0.0022, "port", Vector3(0.0, 0.0, 90.0), 12)

	# QD 快拆扳手：底座左侧一段摆臂 + 端头旋钮。真品靠它整只镜不用工具就拆下来。
	b.box(Vector3(pos.x - rw - 0.008, pos.y - rh - 0.010, pos.z + 0.016),
			Vector3(0.008, 0.008, 0.034), "steel", Vector3(0.0, -14.0, 0.0), 0.0010)
	b.cylinder(Vector3(pos.x - rw - 0.012, pos.y - rh - 0.010, pos.z - 0.002),
			0.0070, 0.010, "steel", Vector3(0.0, 0.0, 90.0), 10)

	# 前窗斜置镜片（后倾 8°）。只在前窗装一片：真品后窗是空的开口，
	# 后窗再放玻璃会让侧视/后视变成两块蓝板。
	var front_glass := _glass(root, Vector3(pos.x, pos.y, front_z + 0.009),
			fw * 1.5, fh * 1.62, "holo_glass")
	if front_glass != null:
		# 真品是斜放的反射镜：上沿靠后、下沿靠前，开镜时能看到一点玻璃边。
		front_glass.rotation_degrees.x = 8.0


## 3D 准直分划已停用。
## collimator shader 在 unshaded + blend_add 下输出不稳定，实测会在镜片中央
## 留一块不透明黑点挡住视线（M249 的管式红点最明显）。红点与全息分划改由
## HUD 按镜片世界坐标投影绘制，位置跟随枪身摆动，效果等价且没有遮挡问题。
static func _collimator(_root: Node3D, _pos: Vector3, _r: float,
		_optic_id: String) -> MeshInstance3D:
	return null


## 棱镜：短而粗的镜身。相机开镜后离它只有二十几厘米，
## 镜筒一细就会戳进窄视锥里，所以直径放大、长度压到 6cm。
static func _prism(b: Batch, root: Node3D, pos: Vector3, r: float) -> void:
	var length := 0.06
	var tube_r: float = r + 0.004
	_rail_mount(b, pos, r, length)
	_tube(b, pos, tube_r, length)
	_ring(b, pos + Vector3(0.0, 0.0, -length * 0.5), tube_r, 0.006)
	_ring(b, pos + Vector3(0.0, 0.0, length * 0.5), tube_r, 0.006)
	_glass(root, pos - Vector3(0.0, 0.0, 0.015), r * 2.0, r * 1.8)


## 棱镜（ACOG 式）：粗短圆柱镜体 —— 一整根粗管 + 大口径物镜 + 目镜端橡胶眼罩 +
## 顶面一段斜放的红色光纤（真品靠采光/氚点亮准星）。
##
## 镜体尺寸和倍率是两回事：倍率决定取景画面放大多少（用户 m00412：视野放大、
## 镜子不放大），这里放大的正是「镜体」本身 —— 旧版外径 66mm / 长 112mm，
## 现在外径 76mm / 长 145mm，镜体在屏幕上的体量明显大一圈。
##
## **目镜端（金属目镜筒 + 橡胶眼罩 + 镜片）保持旧版尺寸**：那一圈正对眼睛，
## 它就是取景画面的边框，边框一粗镜内画面立刻被挤小；镜片半径还牵着 HUD
## 分划的落点（hud.gd 用镜片投影半径算 mil 刻度），动了要连 HUD 一起改。
static func _prism2x(b: Batch, root: Node3D, pos: Vector3, r: float) -> void:
	var length := 0.145
	var tube_r: float = r + 0.012
	var bell_r: float = tube_r + 0.008
	var front_z: float = pos.z - length * 0.5
	var rear_z: float = pos.z + length * 0.5

	_rail_mount(b, Vector3(pos.x, pos.y, pos.z - length * 0.20), r * 0.95, 0.030)
	_scope_ring(b, Vector3(pos.x, pos.y, pos.z - length * 0.22), tube_r, r)
	# 圆柱镜身：ACOG 的轮廓就是一整根粗管，和 4/8 倍的长镜筒靠长度与眼罩区分。
	_tube(b, pos, tube_r, length, "steel", 16)
	# 物镜端：喇叭口 + 遮光罩 + 金属圈 + 圆形镜片（圆片嵌在管口里，不会露边）。
	_cone_tube(b, Vector3(pos.x, pos.y, front_z + 0.022), bell_r, tube_r, 0.044, "steel", 16)
	_tube(b, Vector3(pos.x, pos.y, front_z + 0.006), bell_r + 0.005, 0.014, "steel", 16)
	_ring(b, Vector3(pos.x, pos.y, front_z + 0.014), bell_r + 0.001, 0.005)
	# 物镜后面一片深色挡片：没有它，从枪口方向能一眼看穿整根镜筒。
	b.cylinder(Vector3(pos.x, pos.y, front_z + 0.012), bell_r * 0.84, 0.002, "port",
		Vector3(90.0, 0.0, 0.0), 14, true, true)
	_round_glass(root, Vector3(pos.x, pos.y, front_z + 0.014), bell_r * 0.84, "scope_glass")
	# 目镜端：橡胶眼罩比管身粗一圈，挡杂光、也让轮廓一眼认出是 ACOG。
	# 这一段沿用旧版尺寸（目镜筒 r*1.14、眼罩 r*1.42），见上面那段说明。
	_ring(b, Vector3(pos.x, pos.y, rear_z - 0.004), r * 1.42, 0.018)
	_tube(b, Vector3(pos.x, pos.y, rear_z + 0.008), r * 1.14, 0.020, "steel", 16)
	# 顶面加强脊。
	b.box(Vector3(pos.x, pos.y + tube_r - 0.002, pos.z),
		Vector3(tube_r * 0.9, 0.010, length * 0.86),
		"steel", Vector3.ZERO, 0.0015)
	# 红色光纤：一段略粗的红线斜放在镜身顶上（绕 Y 轴 16°），迎光时自己发亮。
	b.box(Vector3(pos.x + 0.005, pos.y + tube_r + 0.007, pos.z + 0.006),
		Vector3(0.016, 0.008, length * 0.54),
		"fiber", Vector3(0.0, 16.0, 0.0), 0.0015)
	# 顶部 BDC 塔 + 侧面风偏塔：塔身带滚花盖，不再是一根光圆柱。
	_turret(b, Vector3(pos.x, pos.y + tube_r + 0.008, pos.z + 0.036),
		r * 0.40, r * 0.78, Vector3.ZERO)
	_turret(b, Vector3(pos.x + tube_r + 0.006, pos.y - 0.002, pos.z + 0.034),
		r * 0.32, r * 0.62, Vector3(0.0, 0.0, 90.0))

	# 目镜镜片：物理尺寸的真玻璃，圆口外透明，露出后面的橡胶眼罩环和枪身。
	# 镜片放到橡胶眼罩的最外端面：相机贴近时先看到镜片，不会看穿到镜筒内壁（低模内表面很脏）。
	_add_scope_window(root, Vector3(pos.x, pos.y, rear_z + 0.032), r * 0.92, true)


## 方形棱镜壳：热成像棱镜用它。ACOG 那套圆柱造型留给 prism2x，
## 两者摆在一起一眼能分辨"光学棱镜"和"电子热像仪"。
## 热成像棱镜：横向长方形机身（用户 m03265：改成横着的长方形），
## 左侧下角带一块模拟电池指示窗（绿框 + 3 个小绿格）。
## 圆镜片仍居中：真实热像仪也是"长方形机身 + 圆形目镜"，机身拉宽不改光轴。
static func _prism_square(b: Batch, root: Node3D, pos: Vector3, r: float) -> void:
	# 机身横向长方形，比旧版大一圈：宽 1.85r、高 1.25r、长 0.140（旧版 1.40/1.00/0.104）。
	# 目镜是横向长方屏（宽高比 SCOPE_ASPECT_THERMAL），所以眼罩也做成圆角矩形框，
	# 圆环套在长方镜片外面会露出四个角。
	var length := 0.140
	var half_w: float = r * 1.85
	var half_h: float = r * 1.25
	# 目镜镜片尺寸保持旧版不动（镜片大小牵着 HUD 取景圈与热像画面的裁剪）。
	var lens_h: float = r * 0.60
	var lens_w: float = lens_h * SCOPE_ASPECT_THERMAL
	var front_z: float = pos.z - length * 0.5
	var rear_z: float = pos.z + length * 0.5
	# 目镜中心略高于机身中线：真实热像仪的目镜偏上，机身下方留出握持与接口区。
	var eye_y: float = pos.y + 0.0055

	_rail_mount(b, Vector3(pos.x, pos.y, pos.z - length * 0.20), r * 0.95, 0.024)
	# 机身：横向长方形壳，顶面一条加强脊。
	b.box(pos, Vector3(half_w * 2.0, half_h * 2.0, length), "steel", Vector3.ZERO, 0.0025)
	b.box(Vector3(pos.x, pos.y + half_h - 0.001, pos.z),
		Vector3(half_w * 1.62, 0.009, length * 0.70),
		"steel", Vector3.ZERO, 0.0015)
	# 四角橡胶护角：机身变大以后，尖角不包一下会显得像一块裸铁皮。
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			b.box(Vector3(pos.x + sx * (half_w - 0.008), pos.y - half_h + 0.008,
					pos.z + sz * (length * 0.5 - 0.012)),
				Vector3(0.018, 0.018, 0.022), "rubber", Vector3.ZERO, 0.0020)
	# 物镜端护罩：机身里嵌圆形物镜，避免整块方形玻璃板露边。
	b.box(Vector3(pos.x, pos.y, front_z - 0.011),
		Vector3(half_h * 2.10, half_h * 1.90, 0.022),
		"steel", Vector3.ZERO, 0.0015)
	_ring(b, Vector3(pos.x, pos.y, front_z - 0.023), half_h * 0.70, 0.008)
	# 物镜后面一片深色挡片：没有它，从枪口方向能一眼看穿机身。
	b.cylinder(Vector3(pos.x, pos.y, front_z - 0.022), half_h * 0.62, 0.002, "port",
		Vector3(90.0, 0.0, 0.0), 14, true, true)
	_round_glass(root, Vector3(pos.x, pos.y, front_z - 0.024),
		half_h * 0.62, "scope_glass")
	# 目镜：圆角矩形橡胶眼罩框，镜片由 _add_scope_window 建。
	_rounded_rect_tube(b, Vector3(pos.x, eye_y, rear_z + 0.008),
		lens_w + 0.0038, lens_h + 0.0038, 0.005, 0.014, 0.0045, "rubber")
	# 两侧防滑纹（只放在机身中段，避开电池窗）。
	for side in [-1.0, 1.0]:
		b.box(Vector3(pos.x + side * (half_w + 0.002), pos.y + 0.003, pos.z + 0.008),
			Vector3(0.005, half_h * 0.80, length * 0.42),
			"port", Vector3.ZERO, 0.0008)
	# 顶部调焦旋钮（带滚花盖）+ 左右两颗侧键。
	_turret(b, Vector3(pos.x + half_w * 0.30, pos.y + half_h + 0.010, pos.z + 0.024),
		r * 0.30, r * 0.52, Vector3.ZERO)
	b.cylinder(Vector3(pos.x + half_w + 0.002, pos.y + 0.003, pos.z + 0.026),
		0.007, 0.013, "steel", Vector3(0.0, 0.0, 90.0), 10)
	b.cylinder(Vector3(pos.x - half_w - 0.002, pos.y + 0.003, pos.z + 0.026),
		0.007, 0.013, "steel", Vector3(0.0, 0.0, 90.0), 10)

	# 电池指示不再做在机身上（用户 m03592：更小、放进热像画面里）：
	# 由 scope_lens.gdshader 画在镜内画面左下角，随画面一起被目镜框裁剪。

	# 镜片放到橡胶眼罩的最外端面：相机贴近时先看到镜片，不会看穿到镜筒内壁（低模内表面很脏）。
	# 长方形目镜：r 传竖直半高，宽高比交给 _add_scope_window 的 aspect。
	_add_scope_window(root, Vector3(pos.x, eye_y, rear_z + 0.012), lens_h, true, SCOPE_ASPECT_THERMAL)


## 画中画倍镜的公共部分：SubViewport + 第二台相机 + 目镜镜片。
## 默认 UPDATE_DISABLED，只有真正开镜时控制器才打开，避免常驻相机拖性能。
static func _add_scope_window(root: Node3D, lens_pos: Vector3, r: float,
		physical := false, aspect := 1.0) -> void:
	if _build_world:
		# 世界模型不需要画中画：一台 SubViewport + 一台相机每把枪都建一份，
		# 敌人多的时候等于额外渲几十遍场景。这里只留一片玻璃表现镜片反光。
		var world_lens := MeshInstance3D.new()
		world_lens.name = "ScopeView_World"
		var world_quad := QuadMesh.new()
		world_quad.size = Vector2(r * 2.0 * aspect, r * 2.0)
		world_lens.mesh = world_quad
		world_lens.material_override = _mat("scope_glass")
		world_lens.position = lens_pos
		world_lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(world_lens)
		return
	var sub := SubViewport.new()
	sub.name = "ScopeViewport"
	sub.size = Vector2i(SCOPE_VIEWPORT_SIZE, SCOPE_VIEWPORT_SIZE)
	sub.render_target_update_mode = SubViewport.UPDATE_DISABLED
	# 镜内画面只占屏幕 400px，不需要独立 AA 与全尺寸阴影图集：
	# 这个 SubViewport 会每帧额外渲一整套场景，继承主项目的 MSAA/TAA/AA 等于把
	# 抗锯齿和 2048 阴影贴图再算一遍，开销翻倍但画面上根本看不出来。
	sub.msaa_3d = Viewport.MSAA_DISABLED
	sub.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	sub.use_taa = false
	sub.positional_shadow_atlas_size = 1024
	# 镜内只有几米的近景画面，遮挡剔除和去色带在这个尺寸下没有收益，只会多花 CPU/GPU。
	sub.use_occlusion_culling = false
	sub.use_debanding = false
	sub.gui_disable_input = true
	sub.handle_input_locally = false
	root.add_child(sub)

	var sub_cam := Camera3D.new()
	sub_cam.name = "ScopeCamera"
	sub_cam.fov = 20.0
	sub_cam.current = true
	# 剔除镜片层和枪模层：不剔除镜片会把目镜画面再拍一遍（无限回授），
	# 不剔除枪模层则会在放大画面里看到自己的枪身。
	sub_cam.cull_mask = 0xFFFFF & ~SCOPE_LAYER & ~VIEWMODEL_LAYER
	sub.add_child(sub_cam)

	# 目镜镜片：显示 SubViewport 纹理，shader 做圆形裁剪。
	# physical=true（保留枪身的棱镜）：按镜片真实尺寸建四边形，圆外透明，靠真实目镜环当边框；
	# physical=false（隐藏枪身的高倍镜）：四边形按观感放大盖住取景圆，圆外纯黑代替镜筒内壁。
	var lens := MeshInstance3D.new()
	lens.name = "ScopeView"
	lens.set_meta("scope_view", true)
	var lens_quad := QuadMesh.new()
	# 保留枪身的镜片按目镜口径 1:1 建，放大镜片就会盖到镜体外面（透明边缘露出镜筒内壁）。
	var lens_scale: float = 1.0 if physical else Optics.OCULAR_GAIN
	# aspect > 1 时是横向长方镜片（热像仪），宽度按比例放大，高度不变。
	lens_quad.size = Vector2(r * 2.0 * lens_scale * aspect, r * 2.0 * lens_scale)
	lens.mesh = lens_quad
	var lens_mat := ShaderMaterial.new()
	lens_mat.shader = _scope_lens_shader()
	# aperture 是 UV 半径：0.5 正好内切四边形，>0.5 会把圆撑满整个方形（镜片变方玻璃）。
	lens_mat.set_shader_parameter("aperture", 0.50 if physical else 0.48)
	lens_mat.set_shader_parameter("edge_softness", 0.02)
	lens_mat.set_shader_parameter("rim_opaque", 0.0 if physical else 1.0)
	lens_mat.set_shader_parameter("lens_aspect", aspect)
	lens.material_override = lens_mat
	lens.position = lens_pos
	lens.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	lens.visible = false
	root.add_child(lens)


## 高倍镜：粗壮镜筒 + 大口径物镜喇叭口 + 遮光罩 + 调倍率滚花环 + 橡胶眼罩 +
## 三座调节塔 + 带耳镜环。
##
## 4 倍镜长 30cm、8 倍镜长 40cm（旧版 24/32cm），筒身外径约 55mm（旧版 42mm），
## 物镜口径约 77mm（旧版 64mm）。比例按真实战术镜来：镜筒比镜片粗，
## 物镜比筒身粗，倍率环是全镜最粗的一段。
##
## **目镜端（金属目镜筒 + 橡胶眼罩 + 镜片）保持旧版尺寸**：开镜时正对眼睛的就是
## 那一圈，它是取景画面的边框，边框一粗镜内画面就被挤小；镜片半径还牵着 HUD
## 分划的落点（hud.gd 用镜片投影半径算 mil 刻度），动了要连 HUD 一起改。
static func _scope(b: Batch, root: Node3D, pos: Vector3, r: float, zoom: float) -> void:
	var length: float = 0.30 if zoom <= 4.5 else 0.40
	var tube_r: float = r * 1.06
	var bell_len: float = 0.080
	var bell_r: float = r * 1.48
	var hood_r: float = bell_r + 0.005
	var eye_r: float = r * 0.98
	var eye_cup_r: float = r * 1.06
	var front_z: float = pos.z - length * 0.5
	var rear_z: float = pos.z + length * 0.5

	# 两圈带耳镜环把镜筒架在导轨上（间距按真实镜环位置：前后各 26%）。
	_rail_mount(b, Vector3(pos.x, pos.y, pos.z - length * 0.26), tube_r, 0.026)
	_rail_mount(b, Vector3(pos.x, pos.y, pos.z + length * 0.26), tube_r, 0.026)
	_scope_ring(b, Vector3(pos.x, pos.y, pos.z - length * 0.26), tube_r, r)
	_scope_ring(b, Vector3(pos.x, pos.y, pos.z + length * 0.26), tube_r, r)

	# 镜筒本体：空心管，从目镜端能直接看穿到物镜。
	_tube(b, pos, tube_r, length, "steel", 16)
	# 筒身防滑棱：四条绕轴分布，镜筒不再是一根光管。
	for i in 4:
		var ang: float = TAU * float(i) / 4.0 + PI * 0.25
		b.box(pos + Vector3(cos(ang), sin(ang), 0.0) * (tube_r + 0.0015),
			Vector3(0.0032, 0.0032, length * 0.50), "steel",
			Vector3(0.0, 0.0, rad_to_deg(ang)), 0.0008)

	# 物镜：喇叭口从筒身扩到 bell_r，外面再套一圈遮光罩。
	_cone_tube(b, Vector3(pos.x, pos.y, front_z + bell_len * 0.5), bell_r, tube_r, bell_len, "steel", 16)
	_tube(b, Vector3(pos.x, pos.y, front_z + 0.008), hood_r, 0.014, "steel", 16)
	_ring(b, Vector3(pos.x, pos.y, front_z + 0.016), bell_r + 0.0015, 0.005)
	# 物镜玻璃 + 后面一片深色挡片：没有挡片，从枪口方向能一眼看穿整根镜筒。
	b.cylinder(Vector3(pos.x, pos.y, front_z + 0.010), bell_r * 0.86, 0.002, "port",
		Vector3(90.0, 0.0, 0.0), 14, true, true)
	_round_glass(root, Vector3(pos.x, pos.y, front_z + 0.012), bell_r * 0.86, "scope_glass")

	# 目镜段：金属目镜筒 + 橡胶眼罩（尺寸沿用旧版，见上面那段说明）。
	_tube(b, Vector3(pos.x, pos.y, rear_z - 0.018), eye_r, 0.034, "steel", 16)
	_tube(b, Vector3(pos.x, pos.y, rear_z - 0.002), eye_cup_r, 0.022, "rubber", 16)
	# 目镜端面：一圈实心橡胶唇。少了它，筒口正对眼睛时只剩一张没有厚度的纸。
	_ring(b, Vector3(pos.x, pos.y, rear_z + 0.009), eye_cup_r, 0.007)

	# 调倍率滚花环 + 12 条棱。棱压在环的外圆上：压在环里面的话全被埋住，
	# 看上去还是一根光滑的管子（旧版就是这样，12 条棱一条都看不见）。
	var mag_z: float = rear_z - length * 0.20
	_ring(b, Vector3(pos.x, pos.y, mag_z), tube_r + 0.006, 0.024)
	for i in 12:
		var ang: float = TAU * float(i) / 12.0
		b.box(Vector3(pos.x + cos(ang) * (tube_r + 0.0185),
			pos.y + sin(ang) * (tube_r + 0.0185), mag_z),
			Vector3(0.005, 0.005, 0.026), "steel", Vector3(0.0, 0.0, rad_to_deg(ang)), 0.0)

	# 顶部弹道塔 + 两侧风偏/视差塔：塔身带滚花盖，不再是一根光圆柱。
	var t_z: float = pos.z + length * 0.10
	_turret(b, Vector3(pos.x, pos.y + tube_r + 0.008, t_z), r * 0.40, r * 0.80, Vector3.ZERO)
	_turret(b, Vector3(pos.x + tube_r + 0.006, pos.y, t_z), r * 0.32, r * 0.62, Vector3(0.0, 0.0, 90.0))
	_turret(b, Vector3(pos.x - tube_r - 0.006, pos.y, t_z), r * 0.32, r * 0.62, Vector3(0.0, 0.0, 90.0))

	# 镜片贴在橡胶眼罩外端面：相机贴近时先看到镜片，不会穿过眼罩看到镜筒内壁。
	_add_scope_window(root, Vector3(pos.x, pos.y, rear_z + 0.024), r * 0.92, true)


## 带耳镜环：抱住镜筒的两道金属箍 + 两侧吊耳 + 顶面压紧螺钉。
## 箍只能用空心环（torus），不能用实心圆柱：实心圆柱的端面正好挡在光路上，
## 开镜时镜内会黑掉一块。镜环的存在也让"镜筒压在导轨上"这件事画出来，
## 少了它镜筒就是一根浮在导轨上方的管子。
static func _scope_ring(b: Batch, pos: Vector3, tube_r: float, r: float) -> void:
	_ring(b, pos + Vector3(0.0, 0.0, -0.007), tube_r + 0.0045, 0.009)
	_ring(b, pos + Vector3(0.0, 0.0, 0.007), tube_r + 0.0045, 0.009)
	# 两侧吊耳：从箍上落到导轨那一层
	b.box(Vector3(pos.x, pos.y - tube_r - 0.011, pos.z),
		Vector3(r * 0.30, 0.024, 0.016), "steel", Vector3.ZERO, 0.0012)
	# 顶面压紧螺钉
	b.cylinder(Vector3(pos.x, pos.y + tube_r + 0.008, pos.z),
		r * 0.22, r * 0.26, "steel", Vector3.ZERO, 8)


## 调节塔：塔身 + 滚花盖 + 顶面一颗小螺钉。
## 盖沿塔的轴线摆，所以侧面塔（绕 Z 转 90°）的盖也长在侧面，不会歪。
static func _turret(b: Batch, pos: Vector3, radius: float, height: float,
		rot_deg: Vector3) -> void:
	var rad := Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z))
	var axis: Vector3 = Basis.from_euler(rad) * Vector3(0.0, 1.0, 0.0)
	b.cylinder(pos, radius, height, "steel", rot_deg, 12)
	# 盖：比塔身粗一圈的短圆柱，模拟滚花旋钮。
	b.cylinder(pos + axis * (height * 0.46), radius * 1.18, height * 0.20, "steel", rot_deg, 12)
	# 顶面小螺钉（深色）
	b.cylinder(pos + axis * (height * 0.58), radius * 0.45, height * 0.08, "port", rot_deg, 8)


## 空心截锥（喇叭口）：r0 在 -Z 端、r1 在 +Z 端，两端不封口。
## 镜筒接物镜那一段渐扩的锥面用两个同心圆柱拼不出来：拼出来是一圈台阶，
## 看着像两个零件怼在一起，而不是一根连续的镜子。
static func _cone_tube(b: Batch, pos: Vector3, r0: float, r1: float,
		length: float, mat_name: String, segments := 16) -> void:
	var hz: float = length * 0.5
	var slope: float = clampf((r1 - r0) / maxf(length, 0.0001), -1.0, 1.0)
	for i in segments:
		var a0: float = TAU * float(i) / float(segments)
		var a1: float = TAU * float(i + 1) / float(segments)
		var c0 := Vector3(cos(a0), sin(a0), 0.0)
		var c1 := Vector3(cos(a1), sin(a1), 0.0)
		var p0: Vector3 = pos + Vector3(c0.x * r0, c0.y * r0, -hz)
		var p1: Vector3 = pos + Vector3(c1.x * r1, c1.y * r1, -hz)
		var p2: Vector3 = pos + Vector3(c1.x * r1, c1.y * r1, hz)
		var p3: Vector3 = pos + Vector3(c0.x * r0, c0.y * r0, hz)
		var n0: Vector3 = (c0 + Vector3(0.0, 0.0, slope)).normalized()
		var n1: Vector3 = (c1 + Vector3(0.0, 0.0, slope)).normalized()
		b.triangle(mat_name, p0, p1, p2, n0, n1, n1, Transform3D.IDENTITY)
		b.triangle(mat_name, p0, p2, p3, n0, n1, n0, Transform3D.IDENTITY)


## 镜座：从机匣一路托到镜筒下方。顶端顶住镜筒外缘，底端伸进机匣，不会悬空。
static func _rail_mount(b: Batch, pos: Vector3, r: float, length: float) -> void:
	var top: float = pos.y - r
	var bottom := 0.028
	if top > bottom:
		b.box(Vector3(pos.x, (top + bottom) * 0.5, pos.z),
				Vector3(0.026, top - bottom, length), "steel", Vector3.ZERO, 0.0012)


## 镜片：高倍镜用 scope_glass，其余用 glass。关掉投影，免得地上出现一块方形影子。
static func _glass(root: Node3D, pos: Vector3, width: float, height: float,
		mat_name := "glass") -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var quad := BoxMesh.new()
	quad.size = Vector3(width, height, 0.002)
	mesh.mesh = quad
	mesh.material_override = _mat(mat_name)
	mesh.position = pos
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mesh)
	return mesh


## 圆形镜片：Prism 2x 的方形壳体里嵌圆形物镜/目镜，避免方形玻璃板露出四边。
static func _round_glass(root: Node3D, pos: Vector3, radius: float,
		mat_name := "scope_glass") -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius
	cyl.bottom_radius = radius
	cyl.height = 0.002
	cyl.radial_segments = 20
	cyl.rings = 1
	mesh.mesh = cyl
	mesh.material_override = _mat(mat_name)
	mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	mesh.position = pos
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mesh)
	return mesh


## 端环：以半径为中心线的一圈金属，厚度沿径向。
static func _ring(b: Batch, pos: Vector3, radius: float, thickness: float) -> void:
	b.torus(pos, radius - thickness * 0.5, radius + thickness * 0.5, "steel",
			Vector3(90.0, 0.0, 0.0), 12, 6)


## 空心管：没有端盖，内壁是背面、默认被剔除，
## 所以从筒后往前看能直接看穿 —— 镜筒绝不能是实心的，否则开镜画面正中会被自己堵死。
## 段数按性能预算压到 12：镜筒只在腰射/低倍 ADS 下可见，12 段在这个尺寸够圆。
static func _tube(b: Batch, pos: Vector3, radius: float, length: float,
		mat_name := "steel", segments := 12) -> void:
	b.cylinder(pos, radius, length, mat_name, Vector3(90.0, 0.0, 0.0),
			segments, false, false)


## 把枪模所有可见网格分到两个渲染层：普通部件用 VIEWMODEL_LAYER，
## 带 scope_view 标记的倍镜目镜用 SCOPE_LAYER。倍镜相机据此只拍世界、不拍枪。
static func _assign_draw_layers(node: Node) -> void:
	for child in node.get_children():
		if child is GeometryInstance3D:
			var gi := child as GeometryInstance3D
			# 世界模型留在默认渲染层；只有第一人称才拆成 SCOPE/VIEWMODEL 两层。
			gi.layers = 1 if _build_world else (
				SCOPE_LAYER if gi.has_meta("scope_view") else VIEWMODEL_LAYER)
		_assign_draw_layers(child)


static func _collimator_shader() -> Shader:
	if _collimator_shader_res == null:
		_collimator_shader_res = load(COLLIMATOR_SHADER_PATH) as Shader
	return _collimator_shader_res


static func _scope_lens_shader() -> Shader:
	if _scope_lens_shader_res == null:
		_scope_lens_shader_res = load(SCOPE_LENS_SHADER_PATH) as Shader
	return _scope_lens_shader_res


## 程序化生成 128x128 分划纹理。只用到 alpha 通道，颜色由 shader 的 dot_color 决定。
##   dot      —— 中心实心圆（半径 5px，边缘 1px 羽化）
##   ring_dot —— 外环（半径 42px、线宽 3px）+ 中心点（半径 4px）
##   cross    —— 十字线（半长 35px、线宽 1.5px）+ 中心点
static func _reticle_texture(key: String) -> ImageTexture:
	if _reticle_textures.has(key):
		return _reticle_textures[key] as ImageTexture

	const SIZE = 128
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0.0, 0.0, 0.0, 0.0))
	var center := Vector2(SIZE * 0.5, SIZE * 0.5)
	for y in SIZE:
		for x in SIZE:
			var p := Vector2(float(x) + 0.5, float(y) + 0.5)
			var alpha := 0.0
			match key:
				"ring_dot":
					alpha = maxf(_ring_alpha(p, center, 42.0, 1.5, 1.0),
							_disc_alpha(p, center, 4.0, 1.0))
				"cross":
					alpha = maxf(_cross_alpha(p, center, 35.0, 0.75, 1.0),
							_disc_alpha(p, center, 3.0, 1.0))
				_:
					alpha = _disc_alpha(p, center, 5.0, 1.0)
			if alpha > 0.0:
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, alpha))

	var tex := ImageTexture.create_from_image(img)
	_reticle_textures[key] = tex
	return tex


static func _disc_alpha(p: Vector2, center: Vector2, radius: float, feather: float) -> float:
	return clampf((radius + feather * 0.5 - p.distance_to(center)) / feather, 0.0, 1.0)


static func _ring_alpha(p: Vector2, center: Vector2, radius: float, half_width: float,
		feather: float) -> float:
	var d := absf(p.distance_to(center) - radius)
	return clampf((half_width + feather * 0.5 - d) / feather, 0.0, 1.0)


static func _cross_alpha(p: Vector2, center: Vector2, half_len: float, half_width: float,
		feather: float) -> float:
	var dx := absf(p.x - center.x)
	var dy := absf(p.y - center.y)
	var alpha := 0.0
	if dx <= half_len:
		alpha = maxf(alpha, clampf((half_width + feather * 0.5 - dy) / feather, 0.0, 1.0))
	if dy <= half_len:
		alpha = maxf(alpha, clampf((half_width + feather * 0.5 - dx) / feather, 0.0, 1.0))
	return alpha


static func _mat(name: String) -> StandardMaterial3D:
	if _mats.has(name):
		return _mats[name]

	var m := StandardMaterial3D.new()
	match name:
		"steel":
			# 枪身金属：发黑的钢/铝合金。metallic 压在 0.20 —— 没有反射贴图时，
			# 金属度越高越把天空整片反射进来，对着太阳就是"枪身被洗白、像半透"。
			# roughness 0.62 太哑，整把枪读成磨砂塑料，落回 0.44 才有金属的柔和高光。
			m.albedo_color = Color(0.190, 0.194, 0.200)
			m.metallic = 0.20
			m.roughness = 0.44
		"metal":
			# 旧 key：弹匣等仍用它（换弹淡出会复制这个材质，保持 StandardMaterial3D）
			m.albedo_color = Color(0.180, 0.184, 0.190)
			m.metallic = 0.35
			m.roughness = 0.45
		"polymer":
			m.albedo_color = Color(0.170, 0.173, 0.180)
			m.metallic = 0.02
			m.roughness = 0.50
		"od_green":
			# 沙漠之鹰专属军绿涂装：低饱和的橄榄绿，带一点金属漆的漫反射。
			# metallic 压到 0.18，否则整块大面积绿色会把天空反射成灰白。
			m.albedo_color = Color(0.255, 0.286, 0.170)
			m.metallic = 0.18
			m.roughness = 0.52
		"rubber":
			# 枪托垫/握把护板：几乎不反光
			m.albedo_color = Color(0.065, 0.065, 0.068)
			m.metallic = 0.0
			m.roughness = 0.95
		"brass":
			m.albedo_color = Color(0.72, 0.55, 0.24)
			m.metallic = 1.0
			m.roughness = 0.25
		"port":
			# 抛壳窗/散热槽/开槽：不是洞，是一块吸光的深色面
			m.albedo_color = Color(0.020, 0.020, 0.022)
			m.metallic = 0.15
			m.roughness = 0.8
		"accent":
			m.albedo_color = Color(0.35, 0.33, 0.3)
			m.metallic = 0.8
			m.roughness = 0.3
		"iron_rear":
			# 后照门离眼睛只有十几厘米，人眼会虚焦 —— 但**不能用 alpha 做虚焦**。
			# Forward+ 里透明材质排在所有不透明件之后、走混合通道且不写深度：
			# 对着太阳/亮天空时天空会从照门本体和它周围的缝隙里透出来，
			# 照门被读成一张半透明的薄片，整把枪跟着像"片片拼的"。
			# 虚焦改用纯不透明 + 低对比度（比枪身更暗、几乎不反光）近似：
			# 眼睛仍然会忽略它，视线落在远处的前准星上。
			m.albedo_color = Color(0.075, 0.075, 0.085)
			m.metallic = 0.0
			m.roughness = 0.95
		"iron_front":
			m.albedo_color = Color(0.22, 0.22, 0.24)
			m.metallic = 0.5
			m.roughness = 0.6
		"glass":
			# 微型红点镜片：m03235 已经调过一轮，这次再要"极高"透明——
			# alpha 0.055→0.018，只留一层极淡的冷反光，开镜时几乎看不见膜。
			m.albedo_color = Color(0.56, 0.58, 0.60, 0.012)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.metallic = 0.1
			m.roughness = 0.04
		"tube_glass":
			# 筒式红点玻璃：中等透明——0.12→0.055，比微型红点更实一点，
			# 筒内还能看出玻璃边界，但不至于把目标压暗。
			m.albedo_color = Color(0.52, 0.56, 0.60, 0.026)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.metallic = 0.2
			m.roughness = 0.05
		"holo_glass":
			# 全息窗是镀膜反射镜：几乎无色、只在斜看时有一层极淡的冷反光。
			# 做成深蓝半透明的话，从外面看整块镜片像一块蓝塑料板。
			m.albedo_color = Color(0.66, 0.66, 0.62, 0.055)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.metallic = 0.55
			m.roughness = 0.04
		"scope_glass":
			m.albedo_color = Color(0.30, 0.33, 0.37, 0.35)
			m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			m.metallic = 0.4
			m.roughness = 0.02
		"fiber":
			# ACOG 顶部光纤：真品是一根靠采光/氚自己发亮的红色玻璃管。
			# 这里用低强度自发光近似，逆光下管子本体也还是鲜红的一条，不会糊成黑线。
			m.albedo_color = Color(0.92, 0.09, 0.06)
			m.emission_enabled = true
			m.emission = Color(1.0, 0.14, 0.08)
			m.emission_energy_multiplier = 0.8
			m.metallic = 0.0
			m.roughness = 0.15
		"reticle":
			m.albedo_color = Color(1.0, 0.15, 0.12)
			m.emission_enabled = true
			m.emission = Color(1.0, 0.12, 0.1)
			m.emission_energy_multiplier = 3.0
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# 枪模全部双面渲染。Batch 生成的五万多个三角里只要有一片绕序翻反，
	# 背面剔除就会在那个面上开一个洞 —— 平时是暗的看不出来，一旦对着太阳/手电筒
	# 强光照到背面，洞后面明亮的天空就从枪身里透出来，玩家看到的就是"枪变透明"。
	# 双面渲染让任何朝向的面都画出来，代价只是多一倍的片元（枪总共才两千多面）。
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	# 关键：第一人称武器不吃环境光。
	# 背对太阳时朝向玩家的那些面本来没有任何直接光照，全靠天空环境光点亮；
	# 环境光一强，深灰枪身就被抬成浅灰白，看起来又薄又透，像磨砂塑料。
	# 关掉环境光后这些面回到接近纯黑，迎光面仍然由太阳照亮，逆光轮廓就正常了。
	if name not in ["glass", "tube_glass", "holo_glass", "scope_glass", "reticle"]:
		m.disable_ambient_light = true
	_mats[name] = m
	return m
