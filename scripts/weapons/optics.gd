class_name Optics

## 瞄具数据库。id 是武器定义、物品系统、HUD 共用的唯一键，改 id 必须全链路一起改。
##
## 倍率阶梯按地图尺度排，不按现实镜的标称值照抄：
##   1x 机瞄/红点/全息 → 小图与室内（0~40 米）
##   1.5x 棱镜         → 中图近段（30~70 米）
##   4x ACOG           → 中图远段 / 大图近段（70~150 米）
##   8x 长焦           → 大图远段（150~230 米，远郊长街的对穿射界就是 230 米）
## 倍率只作用在倍镜镜片的画中画相机上（weapon_controller：scope_fov 按
## "镜片屏幕直径 × 真实主视野角密度 ÷ 倍率"折算），主视野本身不随举镜缩放
## （2026-12 起），镜外画面始终是腰射视野，镜内物体会比裸眼正好大 zoom 倍。
## 因此同一面镜在任何枪上的有效倍率都等于它的标称倍率，不再随 ads_fov 变长。
##
## 光轴高度是这组数据的核心：模型几何、ADS 偏移（ads_pos.y = -sight_height）、
## HUD 分划必须用同一个数。任何一处单独改，举镜后枪口指向就和屏幕中心对不上。

const DATA := [
	{
		"id": "iron_ar",
		"name": "AR 觇孔机瞄",
		"kind": "iron",
		"zoom": 1.0,
		"sight_height": 0.075,
		"window_pos": Vector3(0.0, 0.085, -0.1),
		"window_radius": 0.0,
		"reticle": "iron",
		"hidden_gun": false,
	},
	{
		"id": "iron_ak",
		"name": "AK 缺口机瞄",
		"kind": "iron",
		"zoom": 1.0,
		"sight_height": 0.070,
		"window_pos": Vector3(0.0, 0.080, -0.05),
		"window_radius": 0.0,
		"reticle": "iron",
		"hidden_gun": false,
	},
	{
		"id": "iron_pistol",
		"name": "手枪三点瞄",
		"kind": "iron",
		"zoom": 1.0,
		"sight_height": 0.060,
		"window_pos": Vector3(0.0, 0.068, -0.02),
		"window_radius": 0.0,
		"reticle": "iron",
		"hidden_gun": false,
	},
	{
		"id": "reddot_micro",
		"name": "微型红点",
		"kind": "reflex",
		"zoom": 1.0,
		"sight_height": 0.082,
		"window_pos": Vector3(0.0, 0.095, -0.05),
		"window_radius": 0.018,
		"reticle": "dot",
		"hidden_gun": false,
	},
	{
		"id": "reddot_tube",
		"name": "管式红点",
		"kind": "reflex",
		"zoom": 1.0,
		"sight_height": 0.088,
		"window_pos": Vector3(0.0, 0.100, -0.05),
		"window_radius": 0.022,
		"reticle": "dot",
		"hidden_gun": false,
	},
	{
		"id": "holo_sq",
		"name": "方形全息",
		"kind": "holographic",
		"zoom": 1.0,
		"sight_height": 0.090,
		"window_pos": Vector3(0.0, 0.103, -0.05),
		"window_radius": 0.024,
		# 方形全息分划：只有大十字 + 交点小圈（无外框、无中心点）。
		# 外框交给镜体自己的方形窗，HUD 再画一层会叠成双框。
		"reticle": "holo_box",
		"hidden_gun": false,
	},
	{
		"id": "prism2x",
		"name": "2 倍棱镜",
		# kind 必须是 scope：只有 scope 才走画中画取景链路（SubViewport + 倍率相机）。
		# 但 hidden_gun=false —— 棱镜开镜保留枪身，放大画面铺在 HUD 画中画方窗里。
		"kind": "scope",
		# 2 倍：按需求从 1.5 提到 2.0（游戏内统一叫 2 倍棱镜）。
		"zoom": 2.0,
		"sight_height": 0.092,
		"window_pos": Vector3(0.0, 0.105, -0.06),
		"window_radius": 0.026,
		# ACOG 式 chevron 分划：顶点即瞄点，下面三个点做 BDC 落点。
		"reticle": "chevron_dots",
		"hidden_gun": false,
	},
	{
		"id": "scope4x",
		"name": "4 倍 ACOG",
		"kind": "scope",
		"zoom": 4.0,
		"sight_height": 0.105,
		"window_pos": Vector3(0.0, 0.120, -0.05),
		"window_radius": 0.026,
		"reticle": "cross",
		# 画中画取景：开镜保留枪身，放大画面显示在 HUD 方窗里。
		"hidden_gun": false,
	},
	{
		"id": "prism_thermal",
		# 热成像棱镜：方形棱镜壳 + 画中画，窗口里是白热画面（HUD 换 shader 做色键提白）。
		"name": "热成像棱镜",
		"kind": "scope",
		# 热像仪按 1.6 倍放大：视野收窄、玩家少看到镜片外的世界。
		"zoom": 1.6,
		"sight_height": 0.100,
		"window_pos": Vector3(0.0, 0.112, -0.06),
		"window_radius": 0.026,
		# 白热底上只有深色分划读得出来，浅色十字会直接糊进天空。
		"reticle": "hot_cross",
		"thermal": true,
		"hidden_gun": false,
	},
	{
		"id": "scope6x",
		"name": "8 倍长焦",
		"kind": "scope",
		# id 保留 scope6x：武器默认镜、存档、空投分档都按这个 id 索引，改名会断链。
		"zoom": 8.0,
		"sight_height": 0.115,
		"window_pos": Vector3(0.0, 0.132, -0.06),
		"window_radius": 0.026,
		"reticle": "mil_cross",
		"hidden_gun": false,
	},
	{
		"id": "flip_1_3",
		"name": "Sig Sauer ROMEO8T + Juliet3 3×",
		"kind": "scope",
		# 翻转式：1 倍全息 + 3 倍放大镜。kind 仍是 scope —— 开镜走倍镜管线
		# （画中画/灵敏度/收枪），具体哪套光路由 modes 里的当前档决定。
		"zoom": 3.0,
		"sight_height": 0.104,
		"window_pos": Vector3(0.0, 0.118, -0.06),
		"window_radius": 0.024,
		"reticle": "none",
		"hidden_gun": false,
		# 翻转镜：两支镜都挂枪上，切到 1× 时 3× 放大镜绕右侧铰链翻到画面外。
		"keep_models": true,
		"hinge": {"dx": 0.042, "dy": -0.004, "dz": 0.05, "angle": -104.0},
		"modes": [
			{"name": "全息 1×", "zoom": 1.0, "reticle": "holo_box", "model": "holo", "sight_dy": 0.0, "dz": -0.03},
			# 3 倍档不叠准星：全息分划在放大镜前面，镜内只该看到放大画面。
			{"name": "3× 翻转", "zoom": 3.0, "reticle": "holo_box", "model": "scope", "sight_dy": 0.0, "dz": 0.05},
		],
	},
	{
		"id": "stack_1_6",
		"name": "Aimpoint COMPM4 + 4× 叠装",
		"kind": "scope",
		# 上下叠装：上面筒状红点（1 倍）、下面 4 倍镜。红点比主光轴高 3cm，
		# 开镜到红点档时枪整体下压 3cm，红点才会落在屏幕中心。
		# 3cm 是上限：再大 4× 档举镜时整把枪要抬 5cm 以上，机匣会把下半屏全挡黑，
		# 而且 4× 镜筒会压进导轨里（光轴离导轨顶只剩 6mm）。
		"zoom": 4.0,
		"sight_height": 0.112,
		"window_pos": Vector3(0.0, 0.130, -0.06),
		"window_radius": 0.026,
		"reticle": "mil_cross",
		"hidden_gun": false,
		# 上下叠装是两支镜同时挂在枪上：两档模型都建出来，只有当前档参与成像。
		"keep_models": true,
		"modes": [
			{"name": "筒状红点 1×", "zoom": 1.0, "reticle": "dot", "model": "tube_dot", "sight_dy": 0.030, "dz": 0.04},
			{"name": "4× 镜", "zoom": 4.0, "reticle": "cross", "model": "scope", "sight_dy": -0.030, "dz": -0.05},
		],
	},
	# ---- 塔科夫扩编（2026-12）：与 items.gd ATTACHMENTS 的 optic 条目同 id ----
	{
		"id": "reddot_open",
		"name": "开放式微型红点",
		"kind": "reflex",
		"zoom": 1.0,
		"sight_height": 0.078,
		"window_pos": Vector3(0.0, 0.092, -0.05),
		"window_radius": 0.017,
		"reticle": "dot",
		"hidden_gun": false,
	},
	{
		"id": "lpvo_1_8",
		"name": "1-8× 低倍率可变镜",
		"kind": "scope",
		"zoom": 4.0,
		"zoom_min": 1.0,
		"zoom_max": 8.0,
		"sight_height": 0.108,
		"window_pos": Vector3(0.0, 0.118, -0.06),
		"window_radius": 0.027,
		"reticle": "mil_cross",
		"hidden_gun": false,
	},
]


## 目镜画面的观感放大。
## 现实里眼睛贴在目镜后面看，视场是"装满"眼睛的；游戏相机离目镜 35cm，
## 按真实投影算，镜内画面只有屏幕高度的 16%（1600×900 上约 145 像素）——
## 8 倍镜在这种小圆里连 230 米的人形都只有十几像素，等于不可用。
## 这里把目镜投影整体放大：3D 镜片与 HUD 遮罩乘同一个系数，两者仍然严格重合。
const OCULAR_GAIN := 3.0
## 取景圆半径的上下限（UV，0.5 = 屏幕半高）：太小看不见，太大贴近全屏会失去"镜筒感"。
const OCULAR_RADIUS_MIN := 0.16
const OCULAR_RADIUS_MAX := 0.34


static func all() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for d: Dictionary in DATA:
		out.append(d)
	return out


## 未知 id 统一退回 AR 机瞄：宁可少一个瞄具，也不能让模型/HUD 拿不到数据而崩。
static func by_id(id: String) -> Dictionary:
	for d: Dictionary in DATA:
		if String(d["id"]) == id:
			return d
	var fallback: Dictionary = DATA[0]
	return fallback


static func zoom_of(id: String) -> float:
	var d: Dictionary = by_id(id)
	return float(d["zoom"])


## 变倍范围（x = 最小倍率, y = 最大倍率）。不留 zoom_min/zoom_max 的是定倍镜，
## 返回 Vector2.ZERO 让调用方走 zoom_of() 的老路径。
static func zoom_range(id: String) -> Vector2:
	var d: Dictionary = by_id(id)
	if not d.has("zoom_min") or not d.has("zoom_max"):
		return Vector2.ZERO
	var lo := maxf(1.0, float(d["zoom_min"]))
	var hi := maxf(lo, float(d["zoom_max"]))
	return Vector2(lo, hi)


static func is_zoomable(id: String) -> bool:
	var span: Vector2 = zoom_range(id)
	if span.y > span.x:
		return true
	return is_multi_mode(id)


## 组合瞄具（翻转 / 叠装）的档位表。没有 modes 的瞄具返回空数组。
static func modes_of(id: String) -> Array:
	var d: Dictionary = by_id(id)
	if not d.has("modes"):
		return []
	return d["modes"]


## 是否两档模型同时保留（上下叠装镜是两支实物镜挂在一起）。
## 翻转镜的铰链（相对瞄具光轴基准点的偏移与翻起角度），没有铰链返回空字典。
static func hinge_of(id: String) -> Dictionary:
	return by_id(id).get("hinge", {})


static func keeps_models(id: String) -> bool:
	var info: Dictionary = by_id(id)
	return bool(info.get("keep_models", false))


static func is_multi_mode(id: String) -> bool:
	return modes_of(id).size() >= 2


static func mode_count(id: String) -> int:
	return modes_of(id).size()


## 取第 index 档的数据；越界时夹到有效档位，空表返回空字典。
static func mode_of(id: String, index: int) -> Dictionary:
	var modes: Array = modes_of(id)
	if modes.is_empty():
		return {}
	return modes[clampi(index, 0, modes.size() - 1)]


static func mode_zoom(id: String, index: int) -> float:
	var mode: Dictionary = mode_of(id, index)
	if mode.is_empty():
		return zoom_of(id)
	return maxf(1.0, float(mode.get("zoom", 1.0)))


static func mode_reticle(id: String, index: int) -> String:
	var mode: Dictionary = mode_of(id, index)
	if mode.is_empty():
		return reticle_of(id)
	return String(mode.get("reticle", reticle_of(id)))


## 该档光轴相对主光轴的垂直偏移（>0 = 更高）。
static func mode_sight_dy(id: String, index: int) -> float:
	var mode: Dictionary = mode_of(id, index)
	if mode.is_empty():
		return 0.0
	return float(mode.get("sight_dy", 0.0))


## 该档是否走倍镜画中画（组合瞄具的 1 倍档不走）。
static func mode_is_scoped(id: String, index: int) -> bool:
	if not is_multi_mode(id):
		return true
	var mode: Dictionary = mode_of(id, index)
	return String(mode.get("model", "scope")) == "scope"


## 目镜取景圆的屏幕半径（UV 单位，0.5 = 屏幕半高）。
## projected 是按镜片物理位置算出来的原始投影半径；这里统一乘观感放大并夹到可用区间。
## 3D 镜片与 HUD 遮罩必须都走这一个函数，否则两边会错位。
static func ocular_radius(projected: float) -> float:
	return clampf(projected * OCULAR_GAIN, OCULAR_RADIUS_MIN, OCULAR_RADIUS_MAX)


## 准星亮度：反射式瞄具的亮点受环境光影响很大。
## 微型红点最廉价（0.45，正对天空就淡掉）、筒式 0.75、方形全息 1.0（对着太阳也能看见）。
static func reticle_brightness(id: String) -> float:
	match id:
		"reddot_micro":
			return 0.45
		"reddot_tube":
			return 0.75
		"holo_sq":
			return 1.0
	return 0.85


static func reticle_of(id: String) -> String:
	var d: Dictionary = by_id(id)
	return String(d["reticle"])


static func sight_height_of(id: String) -> float:
	var d: Dictionary = by_id(id)
	return float(d["sight_height"])


## 瞄具在模型里的光轴高度。模型几何（后照门中心、前准星顶部）、
## ads_pos.y（= -光轴高度）和 HUD 分划都必须落在这条线上。
## 这里单独暴露出来，方便调试时对照三者是否一致：
##   Optics.model_axis_height(id) == -WeaponDef.ads_pos.y == 模型准星基准 y
static func model_axis_height(id: String) -> float:
	return sight_height_of(id)


## 镜片中心与半径。HUD 用它在真实镜片位置画遮罩/分划。
static func window_of(id: String) -> Dictionary:
	var d: Dictionary = by_id(id)
	return {"pos": d["window_pos"], "radius": d["window_radius"]}


## 是否倍镜（走画中画取景链路）。这和「开镜是否隐藏枪身」是两回事：
## 1.5 倍棱镜是倍镜但要保留枪身，所以 is_scoped 不能再看 hidden_gun。
static func is_scope_optic(id: String) -> bool:
	var d: Dictionary = by_id(id)
	return String(d["kind"]) == "scope"


## 只有高倍镜开镜时隐藏枪模：1.5 倍棱镜保留枪身，高倍镜的长镜筒必须让开。
static func hides_gun(id: String) -> bool:
	var d: Dictionary = by_id(id)
	return bool(d["hidden_gun"])


## 是否热成像瞄具：只有它需要把画中画画面换成白热后处理。
static func is_thermal(id: String) -> bool:
	var d: Dictionary = by_id(id)
	return bool(d.get("thermal", false))


static func is_iron(id: String) -> bool:
	var d: Dictionary = by_id(id)
	return String(d["kind"]) == "iron"
