class_name Optics

## 瞄具数据库。id 是武器定义、物品系统、HUD 共用的唯一键，改 id 必须全链路一起改。
##
## 倍率阶梯按地图尺度排，不按现实镜的标称值照抄：
##   1x 机瞄/红点/全息 → 小图与室内（0~40 米）
##   2x 棱镜           → 中图近段（30~70 米）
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
		"reticle": "ring_dot",
		"hidden_gun": false,
	},
	{
		"id": "prism2x",
		"name": "2 倍棱镜",
		# 以前是 kind=prism + hidden_gun=false：枪身不隐藏就走不到画中画那条路，
		# zoom=2.0 实际上从来没生效过（2 倍棱镜一直是 1 倍画面）。
		# 现在跟高倍镜共用同一条取景链路：隐藏枪身、SubViewport 放大、圆形遮罩。
		"kind": "scope",
		"zoom": 2.0,
		"sight_height": 0.092,
		"window_pos": Vector3(0.0, 0.105, -0.06),
		"window_radius": 0.026,
		"reticle": "cross",
		"hidden_gun": true,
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
		"hidden_gun": true,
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
		"hidden_gun": true,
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


## 只有高倍镜开镜时隐藏枪模：低倍镜的镜筒做成了中空，不挡视野，留着枪身更有代入感。
static func hides_gun(id: String) -> bool:
	var d: Dictionary = by_id(id)
	return bool(d["hidden_gun"])


static func is_iron(id: String) -> bool:
	var d: Dictionary = by_id(id)
	return String(d["kind"]) == "iron"
