class_name Optics

## 瞄具数据库。id 是武器定义、物品系统、HUD 共用的唯一键，改 id 必须全链路一起改。
##
## 倍率阶梯按地图尺度排，不按现实镜的标称值照抄：
##   1x 机瞄/红点/全息 → 小图与室内（0~40 米）
##   1.5x 棱镜         → 中图近段（30~70 米）
##   4x ACOG           → 中图远段 / 大图近段（70~150 米）
##   8x 长焦           → 大图远段（150~230 米，远郊长街的对穿射界就是 230 米）
## 倍率作用在开镜后的相机 fov 上（weapon_controller：scope_fov = camera.fov / zoom），
## 所以同一面镜装在狙击枪（ads_fov 26°）上比装在步枪（50°）上更"长"，
## 这条阶梯是按 50° 的步枪口径定的，狙击枪只会更宽松。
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
		"name": "1.5 倍棱镜",
		# kind 必须是 scope：只有 scope 才走画中画取景链路（SubViewport + 倍率相机）。
		# 但 hidden_gun=false —— 棱镜开镜保留枪身，放大画面铺在 HUD 画中画方窗里。
		"kind": "scope",
		# 1.5 倍：真实 ACOG 1.5x16（TA44）就是这个档位。2.0 在小图上太贴脸，
		# 1.8 仍然偏近，1.5 才同时保住"比肉眼近一点"和步枪手感。
		"zoom": 1.5,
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


## 目镜取景圆的屏幕半径（UV 单位，0.5 = 屏幕半高）。
## projected 是按镜片物理位置算出来的原始投影半径；这里统一乘观感放大并夹到可用区间。
## 3D 镜片与 HUD 遮罩必须都走这一个函数，否则两边会错位。
static func ocular_radius(projected: float) -> float:
	return clampf(projected * OCULAR_GAIN, OCULAR_RADIUS_MIN, OCULAR_RADIUS_MAX)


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
