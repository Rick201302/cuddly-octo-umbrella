class_name Furniture
extends RefCounted

## 程序化室内家具：全部按真实尺寸与结构拼装。
##
## 一件家具 = 1 个 StaticBody3D（一个贴合视觉包围盒的碰撞体）+ 按材质合批的视觉网格。
## 几何全部是倒角盒 / 圆柱（倒角盒 44 面，圆柱 4×段数 面），没有纯 90° 的方盒。
## 缓存分三层，保证同屏几十件家具的 draw call 和内存不随摆放数量增长：
##   1) 材质：木/深木/布/亚麻/金属/深金属/白/橙/纸板/玻璃，全场景各一份；
##   2) 零件网格：按尺寸+倒角缓存，不同家具的同类零件共用；
##   3) 整件家具：按种类缓存"每材质一个 ArrayMesh + 包围盒"，同种家具只烘焙一次。
##
## 尺寸（米，宽 × 深 × 高，原点在占地中心、-z 为靠墙背面）：
##   单人床 2.0×1.0×0.5（床垫 0.2，床头板 0.9）  双人床 2.0×1.5×0.5
##   餐桌 1.2×0.7×0.75（桌面 0.035，腿 0.05 方）  办公桌 1.4×0.7×0.75
##   椅子 0.45×0.5×0.95（坐高 0.45，靠背顶 0.95）
##   衣柜 1.0×0.6×1.9（门缝 0.003，把手 0.12）
##   沙发 2.0×0.9×0.8（坐垫 0.18，扶手宽 0.2）
##   货架 1.8×0.5×2.0（4 层，层板 0.025）  纸箱 0.4×0.3×0.3 ~ 0.6×0.4×0.4
##   冰箱 0.7×0.7×1.8  灶台 0.6×0.6×0.9  水槽 0.8×0.5×0.9
##   柜台 2.4×0.6×0.98  铁皮柜 0.9×0.45×1.9  油桶 Φ0.6×0.88
##   洗衣机 0.6×0.6×0.86  托盘 1.2×0.8


# ---------- 对外接口 ----------
# 签名与调用方（LevelBuilder）保持一致：build_xxx(parent, pos, rot_y)。

static func build_table(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_table(), "table")


static func build_chair(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_chair(), "chair")


static func build_shelf(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_shelf(), "shelf")


static func build_sofa(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_sofa(), "sofa")


static func build_cabinet(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_cabinet(), "cabinet")


static func build_crates(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_crates(), "crates")


static func build_bed(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_bed(), "bed")


## 双人床 2.0×1.5×0.5：和单人床同一套结构，宽度换成 1.5、枕头放两只。
## LevelBuilder 目前只有 "bed" 一种摆放，这个接口留给需要双人床的场景直接调用。
static func build_bed_double(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_bed_of(1.5), "bed_double")


static func build_counter(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_counter(), "counter")


static func build_locker(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_locker(), "locker")


static func build_barrel(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_barrel(), "barrel")


static func build_fridge(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_fridge(), "fridge")


static func build_washer(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_washer(), "washer")


static func build_desk(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_desk(), "desk")


static func build_pallet(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_pallet(), "pallet")


## 灶台 / 水槽：LevelBuilder 目前没有对应的摆放分支（只改了 furniture.gd，
## 不能改调用方），按规格留出接口，厨房瓦片以后可以直接调用。
static func build_stove(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_stove(), "stove")


static func build_sink(parent: Node3D, pos: Vector3, rot_y: float = 0.0) -> StaticBody3D:
	return _build(parent, pos, rot_y, _parts_sink(), "sink")


# ---------- 各家具的零件表 ----------
# 约定：家具“背面”朝本地 -z，“正面/朝向”为 +z；y 从地面起算；旋转由 LevelBuilder 决定。

## 餐桌 1.2×0.7×0.75：桌面板 0.035 厚、0.05 方腿、四面围板。
static func _parts_table() -> Array[Dictionary]:
	var wood: StandardMaterial3D = _mat("wood")
	var parts: Array[Dictionary] = []
	var leg_h := 0.75 - 0.035
	parts.append(_p(Vector3(0.0, 0.75 - 0.0175, 0.0), Vector3(1.2, 0.035, 0.7), wood, 0.006))
	for sx: float in [-0.565, 0.565]:
		for sz: float in [-0.318, 0.318]:
			parts.append(_p(Vector3(sx, leg_h * 0.5, sz), Vector3(0.05, leg_h, 0.05), wood, 0.008))
	# 围板：把腿和桌面板连成一体，侧看不再是一张"浮空的板"。
	parts.append(_p(Vector3(0.0, 0.685, 0.322), Vector3(1.09, 0.06, 0.02), wood))
	parts.append(_p(Vector3(0.0, 0.685, -0.322), Vector3(1.09, 0.06, 0.02), wood))
	parts.append(_p(Vector3(-0.573, 0.685, 0.0), Vector3(0.02, 0.06, 0.62), wood))
	parts.append(_p(Vector3(0.573, 0.685, 0.0), Vector3(0.02, 0.06, 0.62), wood))
	return parts


## 办公桌 1.4×0.7×0.75：左侧两腿 + 右侧三抽屉柜，抽屉面 / 把手齐全。
static func _parts_desk() -> Array[Dictionary]:
	var wood: StandardMaterial3D = _mat("wood")
	var dark: StandardMaterial3D = _mat("wood_dark")
	var metal: StandardMaterial3D = _mat("metal_dark")
	var parts: Array[Dictionary] = []
	var leg_h := 0.75 - 0.035
	parts.append(_p(Vector3(0.0, 0.75 - 0.0175, 0.0), Vector3(1.4, 0.035, 0.7), wood, 0.006))
	for sz: float in [-0.315, 0.315]:
		parts.append(_p(Vector3(-0.665, leg_h * 0.5, sz), Vector3(0.05, leg_h, 0.05), dark, 0.008))
	# 抽屉柜（0.46 宽 × 0.66 高）顶到桌面下沿，靠右侧两条腿由柜体代替。
	parts.append(_p(Vector3(0.44, 0.3725, 0.0), Vector3(0.46, 0.685, 0.64), dark, 0.008))
	for y: float in [0.17, 0.37, 0.57]:
		parts.append(_p(Vector3(0.44, y, 0.329), Vector3(0.4, 0.18, 0.018), wood, 0.004))
		parts.append(_p(Vector3(0.44, y, 0.34), Vector3(0.12, 0.018, 0.02), metal, 0.004))
	parts.append(_p(Vector3(-0.19, 0.685, 0.322), Vector3(0.94, 0.06, 0.02), wood))
	return parts


## 椅子 0.45×0.5×0.95：坐高 0.45、四腿、两根后立柱 + 靠背板、两侧横撑。
static func _parts_chair() -> Array[Dictionary]:
	var wood: StandardMaterial3D = _mat("wood")
	var dark: StandardMaterial3D = _mat("wood_dark")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.45 - 0.0225, 0.0), Vector3(0.45, 0.045, 0.45), wood, 0.01))
	var leg_h := 0.45 - 0.045
	for sx: float in [-0.19, 0.19]:
		for sz: float in [-0.19, 0.19]:
			parts.append(_p(Vector3(sx, leg_h * 0.5, sz), Vector3(0.04, leg_h, 0.04), dark, 0.006))
	# 后立柱从坐面一直顶到 0.95，靠背板夹在两根立柱之间。
	for sx: float in [-0.19, 0.19]:
		parts.append(_p(Vector3(sx, 0.675, -0.2), Vector3(0.035, 0.55, 0.035), wood, 0.006))
	parts.append(_p(Vector3(0.0, 0.79, -0.205), Vector3(0.42, 0.26, 0.03), wood, 0.008))
	for sx: float in [-0.19, 0.19]:
		parts.append(_p(Vector3(sx, 0.15, 0.0), Vector3(0.02, 0.03, 0.35), dark))
	return parts


## 货架 1.8×0.5×2.0：4 层 0.025 层板，四根立柱 + 背面横撑。
## 原点在 LevelBuilder 给的位置（距墙 0.175），零件整体后缘贴墙，不再吃进墙里。
static func _parts_shelf() -> Array[Dictionary]:
	var frame: StandardMaterial3D = _mat("metal_dark")
	var board: StandardMaterial3D = _mat("wood")
	var parts: Array[Dictionary] = []
	for sx: float in [-0.875, 0.875]:
		for sz: float in [-0.15, 0.3]:
			parts.append(_p(Vector3(sx, 1.0, sz), Vector3(0.05, 2.0, 0.05), frame, 0.006))
	# 4 层：底层离地 0.1，往上 0.62 一层，顶层板面正好 2.0。
	for y: float in [0.1, 0.72, 1.34, 1.9875]:
		parts.append(_p(Vector3(0.0, y, 0.075), Vector3(1.8, 0.025, 0.5), board, 0.004))
	for y: float in [0.42, 1.6]:
		parts.append(_p(Vector3(0.0, y, -0.16), Vector3(1.7, 0.04, 0.02), frame))
	return parts


## 沙发 2.0×0.9×0.8：坐垫 0.18 厚、扶手 0.2 宽、靠背 0.8 高。
static func _parts_sofa() -> Array[Dictionary]:
	var fabric: StandardMaterial3D = _mat("fabric")
	var dark: StandardMaterial3D = _mat("wood_dark")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.07, 0.0), Vector3(1.9, 0.14, 0.82), dark, 0.01))
	parts.append(_p(Vector3(0.0, 0.26, 0.0), Vector3(2.0, 0.24, 0.9), fabric, 0.018))
	# 两块坐垫，中间留 2cm 缝；倒角放大到 0.035 才有软包的圆边。
	for sx: float in [-0.4, 0.4]:
		parts.append(_p(Vector3(sx, 0.47, 0.06), Vector3(0.78, 0.18, 0.7), fabric, 0.035))
	parts.append(_p(Vector3(0.0, 0.58, -0.36), Vector3(2.0, 0.44, 0.18), fabric, 0.018))
	for sx: float in [-0.4, 0.4]:
		parts.append(_p(Vector3(sx, 0.55, -0.19), Vector3(0.78, 0.34, 0.16), fabric, 0.035))
	for sx: float in [-0.9, 0.9]:
		parts.append(_p(Vector3(sx, 0.47, 0.0), Vector3(0.2, 0.42, 0.9), fabric, 0.03))
	return parts


## 衣柜 1.0×0.6×1.9：背板 / 两侧板 / 顶底板 / 隔板 / 两扇门（门缝 0.003）/ 0.12 把手。
static func _parts_cabinet() -> Array[Dictionary]:
	var body: StandardMaterial3D = _mat("wood_dark")
	var door: StandardMaterial3D = _mat("wood")
	var metal: StandardMaterial3D = _mat("metal_dark")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.04, 0.0), Vector3(0.96, 0.08, 0.56), body, 0.008))
	parts.append(_p(Vector3(0.0, 0.97, -0.29), Vector3(0.96, 1.78, 0.02), body, 0.004))
	for sx: float in [-0.49, 0.49]:
		parts.append(_p(Vector3(sx, 0.97, 0.0), Vector3(0.02, 1.78, 0.6), body, 0.004))
	parts.append(_p(Vector3(0.0, 1.88, 0.0), Vector3(1.0, 0.04, 0.6), body, 0.008))
	parts.append(_p(Vector3(0.0, 0.095, 0.0), Vector3(0.96, 0.03, 0.56), body, 0.004))
	parts.append(_p(Vector3(0.0, 1.15, 0.0), Vector3(0.94, 0.025, 0.54), body, 0.004))
	# 两扇门：门缝 0.003，两侧各留 0.0045 的边缝，贴着 0.6 深的柜体正面。
	for sx: float in [-0.2485, 0.2485]:
		parts.append(_p(Vector3(sx, 0.98, 0.29), Vector3(0.494, 1.76, 0.02), door, 0.004))
		parts.append(_c(Vector3(sx * 0.241, 1.05, 0.305), 0.01, 0.12, metal, Vector3.ZERO, 8))
	return parts


## 纸箱：0.6×0.4×0.4、0.5×0.35×0.35 两只落地，0.4×0.3×0.3 一只压在上面，带封箱胶带。
static func _parts_crates() -> Array[Dictionary]:
	var card: StandardMaterial3D = _mat("cardboard")
	var tape: StandardMaterial3D = _mat("wood_dark")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(-0.25, 0.2, 0.0), Vector3(0.6, 0.4, 0.4), card, 0.012))
	parts.append(_p(Vector3(0.3, 0.17, 0.02), Vector3(0.5, 0.34, 0.36), card, 0.012))
	parts.append(_p(Vector3(-0.22, 0.55, 0.0), Vector3(0.4, 0.3, 0.3), card, 0.012))
	parts.append(_p(Vector3(-0.25, 0.402, 0.0), Vector3(0.1, 0.004, 0.4), tape, 0.002))
	parts.append(_p(Vector3(0.3, 0.342, 0.02), Vector3(0.08, 0.004, 0.36), tape, 0.002))
	parts.append(_p(Vector3(-0.22, 0.702, 0.0), Vector3(0.08, 0.004, 0.3), tape, 0.002))
	return parts


## 单人床 2.0×1.0×0.5：床架 0.3 高 + 0.2 厚床垫，床头板 0.9 高，另一头矮挡板。
static func _parts_bed() -> Array[Dictionary]:
	return _parts_bed_of(1.0)


static func _parts_bed_of(width: float) -> Array[Dictionary]:
	var dark: StandardMaterial3D = _mat("wood_dark")
	var linen: StandardMaterial3D = _mat("linen")
	var fabric: StandardMaterial3D = _mat("fabric")
	var parts: Array[Dictionary] = []
	var leg_x := width * 0.5 - 0.07
	for sx: float in [-leg_x, leg_x]:
		for sz: float in [-0.9, 0.9]:
			parts.append(_p(Vector3(sx, 0.06, sz), Vector3(0.07, 0.12, 0.07), dark, 0.008))
	parts.append(_p(Vector3(0.0, 0.21, 0.0), Vector3(width, 0.18, 2.0), dark, 0.012))
	parts.append(_p(Vector3(0.0, 0.4, 0.0), Vector3(width - 0.06, 0.2, 1.94), linen, 0.03))
	parts.append(_p(Vector3(0.0, 0.46, -0.97), Vector3(width, 0.88, 0.06), dark, 0.012))
	parts.append(_p(Vector3(0.0, 0.86, -0.96), Vector3(width, 0.08, 0.08), dark, 0.01))
	parts.append(_p(Vector3(0.0, 0.26, 0.975), Vector3(width, 0.28, 0.05), dark, 0.01))
	if width > 1.2:
		for sx: float in [-width * 0.22, width * 0.22]:
			parts.append(_p(Vector3(sx, 0.56, -0.72), Vector3(0.6, 0.12, 0.34), linen, 0.03))
	else:
		parts.append(_p(Vector3(0.0, 0.56, -0.72), Vector3(0.58, 0.12, 0.34), linen, 0.03))
	parts.append(_p(Vector3(0.0, 0.525, 0.42), Vector3(width - 0.06, 0.05, 1.0), fabric, 0.02))
	return parts


# ---------- 店铺 / 仓库 / 公寓补充家具 ----------

## 柜台 2.4×0.6×0.98：台面比柜体宽一圈，正面两扇门 + 把手，底部踢脚内收。
static func _parts_counter() -> Array[Dictionary]:
	var body: StandardMaterial3D = _mat("wood_dark")
	var top: StandardMaterial3D = _mat("wood")
	var metal: StandardMaterial3D = _mat("metal_dark")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.05, 0.0), Vector3(2.2, 0.1, 0.5), body, 0.008))
	parts.append(_p(Vector3(0.0, 0.52, 0.0), Vector3(2.4, 0.84, 0.56), body, 0.01))
	parts.append(_p(Vector3(0.0, 0.9625, 0.0), Vector3(2.44, 0.045, 0.6), top, 0.006))
	for sx: float in [-0.56, 0.56]:
		parts.append(_p(Vector3(sx, 0.56, 0.29), Vector3(1.05, 0.62, 0.02), top, 0.004))
		parts.append(_p(Vector3(sx, 0.84, 0.305), Vector3(0.12, 0.02, 0.02), metal, 0.004))
	return parts


## 铁皮柜 0.9×0.45×1.9：两扇门 + 把手 + 每扇三道通风槽。
static func _parts_locker() -> Array[Dictionary]:
	var metal: StandardMaterial3D = _mat("metal")
	var dark: StandardMaterial3D = _mat("metal_dark")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.95, 0.0), Vector3(0.9, 1.9, 0.45), metal, 0.008))
	for sx: float in [-0.2225, 0.2225]:
		parts.append(_p(Vector3(sx, 0.99, 0.226), Vector3(0.44, 1.78, 0.018), metal, 0.004))
		parts.append(_p(Vector3(sx * 0.135, 1.05, 0.24), Vector3(0.03, 0.12, 0.025), dark, 0.004))
		for y: float in [1.55, 1.62, 1.69]:
			parts.append(_p(Vector3(sx, y, 0.236), Vector3(0.26, 0.012, 0.006), dark, 0.0015))
	return parts


## 油桶 Φ0.6×0.88：桶身 + 两道箍 + 桶盖 + 两个桶塞。
static func _parts_barrel() -> Array[Dictionary]:
	var orange: StandardMaterial3D = _mat("orange")
	var dark: StandardMaterial3D = _mat("metal_dark")
	var parts: Array[Dictionary] = []
	parts.append(_c(Vector3(0.0, 0.43, 0.0), 0.3, 0.86, orange, Vector3.ZERO, 16))
	for y: float in [0.3, 0.62]:
		parts.append(_c(Vector3(0.0, y, 0.0), 0.303, 0.014, dark, Vector3.ZERO, 12))
	parts.append(_c(Vector3(0.0, 0.87, 0.0), 0.285, 0.02, orange, Vector3.ZERO, 16))
	for sx: float in [-0.12, 0.12]:
		parts.append(_c(Vector3(sx, 0.882, 0.08), 0.03, 0.025, dark, Vector3.ZERO, 6))
	return parts


## 冰箱 0.7×0.7×1.8：上下两扇门（冷冻在上），门缝 0.015，竖把手。
static func _parts_fridge() -> Array[Dictionary]:
	var white: StandardMaterial3D = _mat("white")
	var dark: StandardMaterial3D = _mat("metal_dark")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.9, 0.0), Vector3(0.7, 1.8, 0.7), white, 0.012))
	parts.append(_p(Vector3(0.0, 0.601, 0.355), Vector3(0.68, 1.172, 0.03), white, 0.006))
	parts.append(_p(Vector3(0.0, 1.489, 0.355), Vector3(0.68, 0.578, 0.03), white, 0.006))
	parts.append(_c(Vector3(0.28, 0.95, 0.375), 0.012, 0.5, dark, Vector3.ZERO, 8))
	parts.append(_c(Vector3(0.28, 1.49, 0.375), 0.012, 0.28, dark, Vector3.ZERO, 8))
	return parts


## 洗衣机 0.6×0.6×0.86：前开门滚筒（金属圈 + 深玻璃）、顶部控制面板和旋钮。
static func _parts_washer() -> Array[Dictionary]:
	var white: StandardMaterial3D = _mat("white")
	var dark: StandardMaterial3D = _mat("metal_dark")
	var glass: StandardMaterial3D = _mat("glass")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.42, 0.0), Vector3(0.6, 0.82, 0.6), white, 0.01))
	parts.append(_p(Vector3(0.0, 0.845, 0.0), Vector3(0.62, 0.03, 0.62), white, 0.008))
	parts.append(_c(Vector3(0.0, 0.42, 0.305), 0.17, 0.04, dark, Vector3(PI * 0.5, 0.0, 0.0), 12))
	parts.append(_c(Vector3(0.0, 0.42, 0.328), 0.135, 0.03, glass, Vector3(PI * 0.5, 0.0, 0.0), 12))
	parts.append(_p(Vector3(0.0, 0.73, 0.305), Vector3(0.5, 0.12, 0.02), dark, 0.004))
	parts.append(_c(Vector3(0.19, 0.73, 0.32), 0.025, 0.02, dark, Vector3(PI * 0.5, 0.0, 0.0), 8))
	parts.append(_p(Vector3(-0.15, 0.73, 0.312), Vector3(0.18, 0.06, 0.015), white, 0.003))
	return parts


## 托盘 1.2×0.8：三根纵梁 + 上下铺板，上面一箱货 + 一只帆布包。
static func _parts_pallet() -> Array[Dictionary]:
	var dark: StandardMaterial3D = _mat("wood_dark")
	var wood: StandardMaterial3D = _mat("wood")
	var card: StandardMaterial3D = _mat("cardboard")
	var fabric: StandardMaterial3D = _mat("fabric")
	var parts: Array[Dictionary] = []
	for z: float in [-0.32, 0.0, 0.32]:
		parts.append(_p(Vector3(0.0, 0.011, z), Vector3(1.2, 0.022, 0.12), dark, 0.004))
		parts.append(_p(Vector3(0.0, 0.067, z), Vector3(1.2, 0.09, 0.09), dark, 0.006))
	for z: float in [-0.32, -0.11, 0.11, 0.32]:
		parts.append(_p(Vector3(0.0, 0.123, z), Vector3(1.2, 0.022, 0.14), wood, 0.004))
	parts.append(_p(Vector3(0.0, 0.334, 0.0), Vector3(0.6, 0.4, 0.5), card, 0.012))
	parts.append(_p(Vector3(0.0, 0.65, 0.02), Vector3(0.5, 0.24, 0.44), fabric, 0.03))
	return parts


## 灶台 0.6×0.6×0.9：灶体 + 灶面板 0.03 + 四个灶眼 + 烤箱门（玻璃窗）+ 拉手 + 旋钮。
static func _parts_stove() -> Array[Dictionary]:
	var white: StandardMaterial3D = _mat("white")
	var dark: StandardMaterial3D = _mat("metal_dark")
	var metal: StandardMaterial3D = _mat("metal")
	var glass: StandardMaterial3D = _mat("glass")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.435, 0.0), Vector3(0.58, 0.87, 0.56), white, 0.01))
	parts.append(_p(Vector3(0.0, 0.885, 0.0), Vector3(0.6, 0.03, 0.6), dark, 0.006))
	parts.append(_p(Vector3(0.0, 0.4, 0.285), Vector3(0.52, 0.52, 0.025), dark, 0.006))
	parts.append(_p(Vector3(0.0, 0.4, 0.3), Vector3(0.34, 0.28, 0.012), glass, 0.004))
	parts.append(_p(Vector3(0.0, 0.7, 0.32), Vector3(0.46, 0.025, 0.025), metal, 0.005))
	for sx: float in [-0.15, 0.15]:
		for sz: float in [-0.14, 0.14]:
			parts.append(_c(Vector3(sx, 0.906, sz), 0.075, 0.012, dark, Vector3.ZERO, 8))
	for x: float in [-0.18, -0.06, 0.06, 0.18]:
		parts.append(_p(Vector3(x, 0.78, 0.295), Vector3(0.03, 0.03, 0.02), dark, 0.004))
	return parts


## 水槽 0.8×0.5×0.9：柜体 + 开孔台面 + 内嵌水槽盆 + 龙头。
static func _parts_sink() -> Array[Dictionary]:
	var body: StandardMaterial3D = _mat("wood_dark")
	var metal: StandardMaterial3D = _mat("metal")
	var dark: StandardMaterial3D = _mat("metal_dark")
	var parts: Array[Dictionary] = []
	parts.append(_p(Vector3(0.0, 0.41, 0.0), Vector3(0.76, 0.82, 0.46), body, 0.01))
	# 台面四块拼出 0.56×0.34 的开口，中间才看得见水槽盆。
	parts.append(_p(Vector3(-0.34, 0.88, 0.0), Vector3(0.12, 0.04, 0.5), metal, 0.005))
	parts.append(_p(Vector3(0.34, 0.88, 0.0), Vector3(0.12, 0.04, 0.5), metal, 0.005))
	parts.append(_p(Vector3(0.0, 0.88, -0.21), Vector3(0.56, 0.04, 0.08), metal, 0.005))
	parts.append(_p(Vector3(0.0, 0.88, 0.21), Vector3(0.56, 0.04, 0.08), metal, 0.005))
	parts.append(_p(Vector3(0.0, 0.7, 0.0), Vector3(0.52, 0.02, 0.32), dark, 0.004))
	parts.append(_p(Vector3(0.0, 0.79, 0.16), Vector3(0.52, 0.18, 0.02), dark, 0.004))
	parts.append(_p(Vector3(0.0, 0.79, -0.16), Vector3(0.52, 0.18, 0.02), dark, 0.004))
	parts.append(_p(Vector3(-0.26, 0.79, 0.0), Vector3(0.02, 0.18, 0.32), dark, 0.004))
	parts.append(_p(Vector3(0.26, 0.79, 0.0), Vector3(0.02, 0.18, 0.32), dark, 0.004))
	parts.append(_c(Vector3(0.0, 0.99, -0.2), 0.012, 0.18, metal, Vector3.ZERO, 8))
	parts.append(_c(Vector3(0.0, 1.06, -0.13), 0.011, 0.14, metal, Vector3(PI * 0.5, 0.0, 0.0), 8))
	return parts


# ---------- 材质缓存 ----------
# 粗糙度分层：木 0.62 / 金属 0.42 / 织物 0.9 / 玻璃 0.05。
# 有 albedo 的材质走三平面（缩放 0.5，比墙面 0.25 细一档），贴图直接复用房里的 HQ 资源。

static func _mat(kind: String) -> StandardMaterial3D:
	var cached: StandardMaterial3D = _materials.get(kind)
	if cached != null:
		return cached
	var mat: StandardMaterial3D
	match kind:
		"wood":
			mat = _textured_mat(Color(0.62, 0.5, 0.38), "wood", 0.62)
		"wood_dark":
			mat = _textured_mat(Color(0.3, 0.22, 0.16), "wood", 0.62)
		"fabric":
			mat = _textured_mat(Color(0.5, 0.54, 0.6), "fabric", 0.9)
		"linen":
			mat = _textured_mat(Color(0.78, 0.78, 0.76), "fabric", 0.9)
		"metal":
			# HQ 金属贴图本身偏暗，再乘 0.5 的调制色会黑成一块；提亮到镀锌钢。
			mat = _textured_mat(Color(0.82, 0.83, 0.86), "metal", 0.42)
			mat.metallic = 0.3
		"metal_dark":
			mat = _textured_mat(Color(0.34, 0.34, 0.37), "metal", 0.42)
			mat.metallic = 0.3
		"white":
			# 冰箱 / 洗衣机 / 灶台外壳：搪瓷感，不要强金属反射。
			mat = _simple_mat(Color(0.8, 0.81, 0.83), 0.42, 0.08)
		"orange":
			# 油桶的警示橙，漆面金属。
			mat = _simple_mat(Color(0.72, 0.32, 0.12), 0.42, 0.15)
		"cardboard":
			# 纸箱：没有对应贴图，纯色 + 高粗糙度，避免和木箱混淆。
			mat = _simple_mat(Color(0.56, 0.44, 0.3), 0.9, 0.0)
		"glass":
			# 洗衣机观察窗 / 烤箱窗：深色玻璃，几乎没有漫反射。
			mat = _simple_mat(Color(0.08, 0.11, 0.14), 0.05, 0.0)
		_:
			mat = _simple_mat(Color(0.6, 0.58, 0.55), 0.72, 0.0)
	_materials[kind] = mat
	return mat


static func _textured_mat(tint: Color, prefix: String, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	# 家具尺寸小，0.5 的三平面缩放让纹理比墙体（0.25）更细。
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3.ONE * 0.5
	mat.roughness = roughness
	# 只用 albedo + normal：粗糙度贴图会乘在常数上，把分层的 0.62 / 0.42 压低，
	# 这里要的是可预期的粗糙度，细节交给法线。
	var color_tex: Texture2D = _load_tex("res://textures/hq/%s_color.jpg" % prefix)
	var normal_tex: Texture2D = _load_tex("res://textures/hq/%s_normal.jpg" % prefix)
	if color_tex != null:
		mat.albedo_texture = color_tex
	if normal_tex != null:
		mat.normal_enabled = true
		mat.normal_texture = normal_tex
	return mat


static func _simple_mat(tint: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = tint
	mat.roughness = roughness
	mat.metallic = metallic
	return mat


static func _load_tex(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		return load(path)
	return null


# ---------- 零件描述 ----------

## 倒角盒零件：center / size / material，倒角默认按最小边自动取（0.0025~0.02）。
static func _p(center: Vector3, size: Vector3, mat: StandardMaterial3D,
		bevel := -1.0) -> Dictionary:
	if bevel < 0.0:
		bevel = clampf(minf(size.x, minf(size.y, size.z)) * 0.16, 0.0025, 0.02)
	return {"c": center, "s": size, "m": mat, "b": bevel}


## 圆柱零件：center / 半径 / 高 / material / 欧拉旋转 / 分段。
## 用旋转而不是另做一套"横躺圆柱"，洗衣机观察窗、龙头出水嘴都能复用同一份网格缓存。
static func _c(center: Vector3, radius: float, height: float, mat: StandardMaterial3D,
		rot := Vector3.ZERO, segments := 12) -> Dictionary:
	var part := {
		"c": center,
		"s": Vector3(radius * 2.0, height, radius * 2.0),
		"m": mat,
		"k": "cyl",
		"seg": segments,
	}
	if rot != Vector3.ZERO:
		part["r"] = rot
	return part


# ---------- 网格生成（倒角盒 / 圆柱） ----------

static func _part_mesh(p: Dictionary) -> ArrayMesh:
	var size: Vector3 = p["s"]
	if String(p.get("k", "box")) == "cyl":
		var radius := size.x * 0.5
		var height := size.y
		var segments := int(p.get("seg", 12))
		var key_cyl := "cyl|%.4f|%.4f|%d" % [radius, height, segments]
		var mesh_cyl: ArrayMesh = _mesh_cache.get(key_cyl)
		if mesh_cyl == null:
			mesh_cyl = _build_cylinder_mesh(radius, height, segments)
			_mesh_cache[key_cyl] = mesh_cyl
		return mesh_cyl
	var bevel: float = p.get("b", 0.008)
	var key_box := "box|%.4f|%.4f|%.4f|%.4f" % [size.x, size.y, size.z, bevel]
	var mesh_box: ArrayMesh = _mesh_cache.get(key_box)
	if mesh_box == null:
		mesh_box = _build_bevel_mesh(size, bevel)
		_mesh_cache[key_box] = mesh_box
	return mesh_box


## 三角面直接写进 SurfaceTool：法线按面算（低模硬折线），
## 绕序用"重心 - 内部点"判定后自动翻正；Godot 正面是顺时针，所以按 (a, c, b) 写入。
static func _add_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3,
		inside: Vector3) -> void:
	var n := (b - a).cross(c - a)
	if n.length_squared() < 1e-10:
		return
	if n.dot((a + b + c) / 3.0 - inside) < 0.0:
		var tmp := b
		b = c
		c = tmp
		n = -n
	n = n.normalized()
	st.set_normal(n)
	st.add_vertex(a)
	st.set_normal(n)
	st.add_vertex(c)
	st.set_normal(n)
	st.add_vertex(b)


static func _add_quad(st: SurfaceTool, pts: Array, inside: Vector3) -> void:
	_add_tri(st, pts[0], pts[1], pts[2], inside)
	_add_tri(st, pts[0], pts[2], pts[3], inside)


## 倒角盒：8 个角各切一刀，得到 6 个面 + 12 条棱斜面 + 8 个角片 = 44 个三角面。
## 顶点规则：某个轴的面上的点在该轴保留满尺寸，另两轴各内缩 bevel。
static func _build_bevel_mesh(size: Vector3, bevel: float) -> ArrayMesh:
	var h := size * 0.5
	var b: float = maxf(0.0005, minf(bevel, minf(h.x, minf(h.y, h.z)) * 0.85))
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var corner := func(c: Vector3, axis: int) -> Vector3:
		var p := Vector3(c.x * h.x, c.y * h.y, c.z * h.z)
		for i in 3:
			if i != axis:
				p[i] = c[i] * (h[i] - b)
		return p
	var signs := [-1.0, 1.0]
	# 6 个面
	for axis in 3:
		var u := (axis + 1) % 3
		var v := (axis + 2) % 3
		for s: float in signs:
			var quad: Array = []
			for k in 4:
				var c := Vector3.ZERO
				c[axis] = s
				c[u] = -1.0 if (k == 0 or k == 3) else 1.0
				c[v] = -1.0 if k < 2 else 1.0
				quad.append(corner.call(c, axis))
			_add_quad(st, quad, Vector3.ZERO)
	# 12 条棱斜面
	for pair: Array in [[0, 1], [0, 2], [1, 2]]:
		var a: int = pair[0]
		var bb: int = pair[1]
		var t := 3 - a - bb
		for sa: float in signs:
			for sb: float in signs:
				var c1 := Vector3.ZERO
				var c2 := Vector3.ZERO
				c1[a] = sa
				c1[bb] = sb
				c1[t] = -1.0
				c2[a] = sa
				c2[bb] = sb
				c2[t] = 1.0
				_add_quad(st, [corner.call(c1, a), corner.call(c2, a),
					corner.call(c2, bb), corner.call(c1, bb)], Vector3.ZERO)
	# 8 个角片
	for sx: float in signs:
		for sy: float in signs:
			for sz: float in signs:
				var c := Vector3(sx, sy, sz)
				_add_tri(st, corner.call(c, 0), corner.call(c, 1), corner.call(c, 2),
					Vector3.ZERO)
	return st.commit()


## 圆柱：侧面 + 上下封盖，共 4×段数 个三角面。段数小的（桶塞/旋钮）用 6~8 段。
static func _build_cylinder_mesh(radius: float, height: float,
		segments: int) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var seg := maxi(segments, 4)
	var h := height * 0.5
	for i in seg:
		var a0 := TAU * float(i) / float(seg)
		var a1 := TAU * float(i + 1) / float(seg)
		var p0 := Vector3(cos(a0) * radius, -h, sin(a0) * radius)
		var p1 := Vector3(cos(a1) * radius, -h, sin(a1) * radius)
		var q0 := Vector3(p0.x, h, p0.z)
		var q1 := Vector3(p1.x, h, p1.z)
		_add_quad(st, [p0, p1, q1, q0], Vector3.ZERO)
		_add_tri(st, Vector3(0.0, h, 0.0), q0, q1, Vector3.ZERO)
		_add_tri(st, Vector3(0.0, -h, 0.0), p1, p0, Vector3.ZERO)
	return st.commit()


# ---------- 缓存与拼装 ----------

## 材质缓存：整套场景几十件家具只保留木/布/金属等十来份 StandardMaterial3D。
static var _materials: Dictionary = {}
## 零件网格缓存：键 = 尺寸 + 倒角（或 半径/高/段数）。
static var _mesh_cache: Dictionary = {}
## 整件家具缓存：键 = 种类，值 = {meshes: [[ArrayMesh, Material], ...], aabb: AABB}。
static var _kind_cache: Dictionary = {}


## 局部 AABB：旋转零件把 8 个角变换后取包围盒（比按最长边放大的 AABB 更贴）。
static func _part_bounds(p: Dictionary) -> AABB:
	var size: Vector3 = p["s"]
	var center: Vector3 = p["c"]
	if not p.has("r"):
		return AABB(center - size * 0.5, size)
	var basis := Basis.from_euler(p["r"])
	var half := size * 0.5
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for i in 8:
		var c := Vector3(
			half.x if (i & 1) != 0 else -half.x,
			half.y if (i & 2) != 0 else -half.y,
			half.z if (i & 4) != 0 else -half.z)
		var w := basis * c + center
		mn = Vector3(minf(mn.x, w.x), minf(mn.y, w.y), minf(mn.z, w.z))
		mx = Vector3(maxf(mx.x, w.x), maxf(mx.y, w.y), maxf(mx.z, w.z))
	return AABB(mn, mx - mn)


## 把零件表烘焙成"每材质一个 ArrayMesh + 总包围盒"。同种类只做一次。
static func _bake(parts: Array[Dictionary], kind: String) -> Dictionary:
	if not kind.is_empty() and _kind_cache.has(kind):
		return _kind_cache[kind]
	var groups: Dictionary = {}
	var bounds := AABB()
	var has_bounds := false
	for raw in parts:
		var p: Dictionary = raw
		var mat: StandardMaterial3D = p["m"]
		var xform := Transform3D(Basis.IDENTITY, p["c"])
		if p.has("r"):
			xform = Transform3D(Basis.from_euler(p["r"]), p["c"])
		var st: SurfaceTool = groups.get(mat)
		if st == null:
			st = SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			groups[mat] = st
		st.append_from(_part_mesh(p), 0, xform)
		var pb := _part_bounds(p)
		bounds = pb if not has_bounds else bounds.merge(pb)
		has_bounds = true
	var meshes: Array = []
	for mat: StandardMaterial3D in groups:
		var merged: ArrayMesh = groups[mat].commit()
		if merged != null:
			meshes.append([merged, mat])
	var baked := {"meshes": meshes, "aabb": bounds}
	if not kind.is_empty():
		_kind_cache[kind] = baked
	return baked


static func _build(parent: Node3D, pos: Vector3, rot_y: float,
		parts: Array[Dictionary], kind := "") -> StaticBody3D:
	var body := StaticBody3D.new()
	body.position = pos
	body.rotation.y = rot_y
	body.collision_layer = 1
	body.collision_mask = 0

	var baked := _bake(parts, kind)
	# 一个材质一个 MeshInstance3D：draw call = 材质种类数（1~4），不再是零件数。
	for entry: Array in baked["meshes"]:
		var mesh := MeshInstance3D.new()
		mesh.mesh = entry[0]
		mesh.material_override = entry[1]
		body.add_child(mesh)

	# 碰撞体用零件的总包围盒：和视觉尺寸一致，不额外加 padding。
	# 家具零件多而小，逐件碰撞体会让物理查询和导航烘焙成本成倍上升。
	var box: AABB = baked["aabb"]
	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = box.size
	shape.shape = box_shape
	shape.position = box.get_center()
	body.add_child(shape)

	parent.add_child(body)
	return body
