extends RefCounted

## 废土瓦片库：格子尺寸、分类、每块瓦片的占格与标记。
## 只描述数据，几何由 TileKit 构建；编辑器与 GridMapBuilder 共用这张表。
## 不写 class_name：新脚本首次 headless 运行时可能还没进类缓存。

## 单格边长（米）。所有瓦片按这个网格吸附。
const CELL := 4.0

# ---- 真实建筑规格（米）------------------------------------------------------
## 瓦片里的墙、门窗、女儿墙、楼梯全部按这张表建，TileKit 直接引用这里的常量，
## 改一处全图生效。数值与 level_builder 的同一套规格保持一致。
##   层高 3.0 = 净高 2.8 + 楼板 0.2；外墙 0.24、内墙 0.12
##   门洞 1.5×2.05（门扇 0.9×2.0）：0.9~1.2 米的洞口在 Recast agent_radius 0.5 下
##        被两侧各腐蚀 0.5 米、一格不剩（实测 1.2 米仍有整排 2story 的室内烘不出
##        导航面，AI 被堵在门口），引擎的导航半径又写死在 level_builder 里改不了。
##        结构洞口留 1.5 米：腐蚀后还剩 0.5 米（2 格）能连通室内外，净宽也满足
##        "通行净宽 ≥0.9"；门套、门扇仍按真实的 0.9 米画。
##   窗洞 1.2×1.5，窗台 0.9、窗顶 2.4、过梁 0.35（正好顶到 2.75 ≈ 净高）
##   踢脚线 0.12、女儿墙 0.9、檐口挑出 0.15、雨落管 φ0.1
const FLOOR_H := 3.0
const CLEAR_H := 2.8
const WALL_T := 0.24
const WALL_T_IN := 0.12
const SLAB_T := 0.2
const DOOR_W := 1.5
## 门洞净高必须是 0.25 的整数倍再高一格：导航烘焙按 0.25 米体素切层，
## 地面瓦片顶面在 +0.02（占掉第 0 层），agent_height 2.0 米又正好要 8 层，
## 过梁底面在 2.05 时门洞里只剩 7 层净空 —— 整扇门烘不出导航面，
## 临城街区 112 栋房的室内全部成了走不进去的孤岛（实测 12.6% 地面格不可达）。
## 2.25 米：过梁从第 9 层起算，门洞里正好 8 层，AI 能走进每一间房。
const DOOR_H := 2.25
const WIN_W := 1.2
const WIN_H := 1.5
const WIN_SILL := 0.9
const WIN_LINTEL := 0.35
const SKIRT_H := 0.12
const PARAPET_H := 0.9
const CORNICE_OUT := 0.15
const DOWNPIPE_D := 0.1
## 楼梯：踏步进深 0.28、高 0.175 是真实住宅尺寸；小楼进深塞不下 20 级直跑梯
## （20×0.28 = 5.6 米），所以瓦片房按"踏步 0.28 进深 + 尽可能低的踢面"落地，
## 真正的 0.175 只在有足够进深的楼体里才用得上。
const STAIR_RUN := 0.28
const STAIR_RISE := 0.175

const CATEGORIES := ["ground", "wall", "house", "roof", "prop", "interior", "street"]

const CATEGORY_LABELS := {
	"ground": "地面",
	"wall": "墙体",
	"house": "房屋",
	"roof": "屋顶",
	"prop": "道具",
	"interior": "室内",
	"street": "街道",
}

## w/d 是占格数（沿本地 X / Z）。rot90 表示允许旋转 90°。
## cover 为 true 时，GridMapBuilder 会在瓦片周围登记 AI 掩体点。
## building 为 true 时，写入 level.buildings，供 AI 进楼/上屋顶。
const TILES := {
	# ---- 地面 ----
	"ground_asphalt": {"cat": "ground", "label": "沥青地面", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"ground_concrete": {"cat": "ground", "label": "混凝土地面", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"ground_dirt": {"cat": "ground", "label": "泥土地面", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"ground_sidewalk": {"cat": "ground", "label": "人行道", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"ground_rubble": {"cat": "ground", "label": "碎石地面", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"ground_cracked": {"cat": "ground", "label": "裂开路面", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"ground_sand": {"cat": "ground", "label": "沙土地面", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},

	# ---- 沙丘（有高度的地形；8× 号是坡度件，靠 rot90 拼出各个朝向） ----
	# 2 米高、4 米进深 ≈ 平均 25°、最陡 36°：能走上去、能趴着架枪，
	# 又不至于做成台阶或悬崖。dune_crest 是脊顶平台，只放在两条坡之间。
	"dune_slope": {"cat": "ground", "label": "沙丘坡", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"dune_crest": {"cat": "ground", "label": "沙丘脊", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	# 三档高度（1.2 / 2.0 / 2.8 米）：一张图上的沙丘要"有高有低"，不能全是一样高。
	"dune_slope_low": {"cat": "ground", "label": "矮沙丘坡", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"dune_crest_low": {"cat": "ground", "label": "矮沙丘脊", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"dune_slope_high": {"cat": "ground", "label": "高沙丘坡", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"dune_crest_high": {"cat": "ground", "label": "高沙丘脊", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	# 收口件：土坎末端的脊背收平用，收口方向朝本地 -X（生成器用 rot 区分两端）。
	"dune_crest_cap": {"cat": "ground", "label": "沙丘脊收口", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"dune_crest_cap_low": {"cat": "ground", "label": "矮沙丘脊收口", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"dune_crest_cap_high": {"cat": "ground", "label": "高沙丘脊收口", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},

	# ---- 墙体（默认沿 X 方向铺 4 米） ----
	"wall_brick": {"cat": "wall", "label": "焦黑砖墙", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_corrugated": {"cat": "wall", "label": "瓦楞铁皮墙", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_concrete": {"cat": "wall", "label": "混凝土墙", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_door": {"cat": "wall", "label": "门洞墙", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"wall_window": {"cat": "wall", "label": "窗洞墙", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_broken": {"cat": "wall", "label": "残墙缺口", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_corner": {"cat": "wall", "label": "转角墙", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_fence": {"cat": "wall", "label": "铁丝网围栏", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"wall_low": {"cat": "wall", "label": "矮墙 0.5m", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_half": {"cat": "wall", "label": "半高墙 1.2m", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_curb": {"cat": "wall", "label": "路缘 0.2m", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"wall_corrugated_half": {"cat": "wall", "label": "瓦楞半高墙", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_brick_low": {"cat": "wall", "label": "砖矮墙", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wall_pier": {"cat": "wall", "label": "墙垛/立柱", "w": 1, "d": 1, "rot90": false, "cover": true, "building": false},
	"wall_gate": {"cat": "wall", "label": "铁栅门", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},

	# ---- 房屋（自带地面/屋顶） ----
	"house_4x4": {"cat": "house", "label": "单间棚屋", "w": 1, "d": 1, "rot90": true, "cover": false, "building": true},
	"house_8x4": {"cat": "house", "label": "双间长屋", "w": 2, "d": 1, "rot90": true, "cover": false, "building": true},
	"house_8x8": {"cat": "house", "label": "废弃仓库", "w": 2, "d": 2, "rot90": true, "cover": false, "building": true},
	"house_2story": {"cat": "house", "label": "两层民居", "w": 1, "d": 1, "rot90": true, "cover": false, "building": true},
	"house_3story": {"cat": "house", "label": "三层公寓", "w": 2, "d": 2, "rot90": true, "cover": false, "building": true},
	"house_awning": {"cat": "house", "label": "雨棚店铺", "w": 2, "d": 1, "rot90": true, "cover": false, "building": true},
	"house_shopflat": {"cat": "house", "label": "商住骑楼", "w": 2, "d": 1, "rot90": true, "cover": false, "building": true},
	"house_cornerstore": {"cat": "house", "label": "转角便利店", "w": 2, "d": 1, "rot90": true, "cover": false, "building": true},

	# ---- 屋顶 ----
	"roof_flat": {"cat": "roof", "label": "平顶", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"roof_slope": {"cat": "roof", "label": "单坡顶", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"roof_damaged": {"cat": "roof", "label": "破损屋顶", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"roof_awning": {"cat": "roof", "label": "铁皮雨棚", "w": 2, "d": 1, "rot90": true, "cover": false, "building": false},

	# ---- 道具（可当掩体） ----
	"sandbag": {"cat": "prop", "label": "沙袋掩体", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"container": {"cat": "prop", "label": "集装箱", "w": 2, "d": 1, "rot90": true, "cover": true, "building": false},
	"car_wreck": {"cat": "prop", "label": "烧毁轿车", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"bus_wreck": {"cat": "prop", "label": "公交车残骸", "w": 2, "d": 1, "rot90": true, "cover": true, "building": false},
	"barricade": {"cat": "prop", "label": "混凝土路障", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"barrel_fire": {"cat": "prop", "label": "燃烧油桶", "w": 1, "d": 1, "rot90": false, "cover": true, "building": false},
	"rubble_pile": {"cat": "prop", "label": "废墟堆", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"light_pole": {"cat": "prop", "label": "路灯杆", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"billboard": {"cat": "prop", "label": "废弃广告牌", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"tire_stack": {"cat": "prop", "label": "轮胎堆", "w": 1, "d": 1, "rot90": false, "cover": true, "building": false},
	"crates": {"cat": "prop", "label": "木箱堆", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"wire_fence": {"cat": "prop", "label": "矮铁丝网", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},

	# ---- 室内小物件 ----
	"table_ruined": {"cat": "interior", "label": "破桌子", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"chair_ruined": {"cat": "interior", "label": "破椅子", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"locker": {"cat": "interior", "label": "铁皮柜", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"fridge": {"cat": "interior", "label": "废旧冰箱", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"mattress": {"cat": "interior", "label": "脏床垫", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"trash_bin": {"cat": "interior", "label": "垃圾桶", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"pallet": {"cat": "interior", "label": "木托盘", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"oil_drum": {"cat": "interior", "label": "油桶", "w": 1, "d": 1, "rot90": false, "cover": true, "building": false},
	"ammo_crate": {"cat": "interior", "label": "弹药箱", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"generator": {"cat": "interior", "label": "发电机", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"plant_dead": {"cat": "interior", "label": "枯盆栽", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},

	# ---- 街道小件 ----
	"street_sign": {"cat": "street", "label": "路牌", "w": 1, "d": 1, "rot90": true, "cover": false, "building": false},
	"hydrant": {"cat": "street", "label": "消防栓", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"concrete_block": {"cat": "street", "label": "水泥墩", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"cable_spool": {"cat": "street", "label": "电缆盘", "w": 1, "d": 1, "rot90": false, "cover": true, "building": false},
	"tire_single": {"cat": "street", "label": "单只轮胎", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"dead_tree": {"cat": "street", "label": "枯树", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"traffic_cone": {"cat": "street", "label": "交通锥", "w": 1, "d": 1, "rot90": false, "cover": false, "building": false},
	"vending_machine": {"cat": "prop", "label": "自动售货机", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"phone_booth": {"cat": "street", "label": "公用电话亭", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"dumpster": {"cat": "prop", "label": "废料垃圾斗", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
	"utility_transformer": {"cat": "street", "label": "箱式变压器", "w": 1, "d": 1, "rot90": true, "cover": true, "building": false},
}


## AI 掩体点站位离依托面的距离（米）。敌人胶囊半径 0.42、导航腐蚀 0.45：
## 0.9 米既留出站人空间，又保证站位落在导航面上（离面 0.45 米那条线以内）。
const COVER_STANDOFF := 0.9

## 掩体外形表：按每块瓦片的真实碰撞外形登记 AI 掩体点。
## 旧版是"格中心 ±3.2 米"四向撒点，不看占格也不看旋转：
##   - 2 格长的集装箱/公交车有两个点直接落在物体内部，AI 走过去会卡住；
##   - 薄墙的点离墙 3 米，面前根本没有依托物；
##   - 沙丘每格 4 点（远郊长街一张图 2440 个），其中大半在坡面上走不到。
## 字段（瓦片本地坐标，未旋转，单位米）：
##   hx / hz      碰撞体沿本地 X / Z 的半宽；站位 = 面 + COVER_STANDOFF
##   sides        出掩体点的面：x/X = -X/+X 端面，z/Z = -Z/+Z 侧面
##   along        侧面（z/Z）上沿 X 的站位偏移；缺省 1 个居中，nx=2 时两个
##   along_end    端面（x/X）上沿 Z 的站位偏移；缺省 1 个居中，nz=2 时两个
##   nx / nz      侧面 / 端面上放几个点（长条物体给 2 个，AI 才不会全挤在一个角）
##   points       显式站位 [[x, z], ...]（转角墙、沙丘坡这类不规则件）
##   blocks       显式站位正对着的依托点 [[x, z], ...]（缺省取站位本身）
##   top          依托物顶面高度（米），写进掩体点的 height 字段
const COVER_SHAPES := {
	# ---- 墙体：默认沿 X 铺 4 米，厚度在 Z；只有两个大面能挡人 ----
	"wall_brick": {"hx": 2.0, "hz": 0.12, "sides": "zZ", "top": 2.1},
	"wall_corrugated": {"hx": 2.0, "hz": 0.15, "sides": "zZ", "top": 3.0},
	"wall_concrete": {"hx": 2.0, "hz": 0.12, "sides": "zZ", "top": 3.0},
	# 窗洞墙：站在窗洞两侧的实墙后（各 1.4 米宽），别站在窗洞正后方——那儿挡不住人。
	"wall_window": {"hx": 2.0, "hz": 0.12, "sides": "zZ", "along": [-1.3, 1.3], "top": 3.0},
	"wall_broken": {"hx": 2.0, "hz": 0.12, "sides": "zZ", "top": 1.3},
	# 转角墙：一面沿 X 贴 -Z 边，一面沿 Z 贴 -X 边。里侧角位 + 两个外侧各一个。
	"wall_corner": {
		"points": [[-0.86, -0.86], [0.3, -2.9], [-2.9, 0.3]],
		"blocks": [[-1.76, -1.76], [0.3, -1.88], [-1.88, 0.3]],
		"top": 3.0,
	},
	"wall_low": {"hx": 2.0, "hz": 0.25, "sides": "zZ", "top": 0.5},
	"wall_half": {"hx": 2.0, "hz": 0.15, "sides": "zZ", "top": 1.2},
	"wall_corrugated_half": {"hx": 2.0, "hz": 0.14, "sides": "zZ", "top": 1.2},
	"wall_brick_low": {"hx": 2.0, "hz": 0.25, "sides": "zZ", "top": 0.5},
	"wall_pier": {"hx": 0.3, "hz": 0.3, "sides": "xXzZ", "top": 3.0},
	# ---- 道具 ----
	"sandbag": {"hx": 1.25, "hz": 0.31, "sides": "zZ", "top": 0.98},
	"container": {"hx": 3.8, "hz": 1.25, "sides": "xXzZ", "nx": 2, "top": 2.6},
	"car_wreck": {"hx": 1.9, "hz": 0.85, "sides": "xXzZ", "top": 0.93},
	"bus_wreck": {"hx": 3.8, "hz": 1.2, "sides": "xXzZ", "nx": 2, "top": 2.2},
	"barricade": {"hx": 1.3, "hz": 0.4, "sides": "zZ", "top": 1.05},
	# 两只油桶并排：侧面站位要正对每只桶（x=±0.5），正中间是 0.32 米的缝。
	"barrel_fire": {"hx": 0.84, "hz": 0.34, "sides": "xXzZ", "along": [-0.5, 0.5], "top": 0.95},
	# 废墟堆是不规则的一堆：只有南北两面正对主块（1.2 米高），两端是空的。
	"rubble_pile": {"hx": 1.5, "hz": 1.25, "sides": "zZ", "top": 1.2},
	"tire_stack": {"hx": 0.9, "hz": 0.46, "sides": "zZ", "top": 0.91},
	"crates": {"hx": 1.15, "hz": 0.6, "sides": "xXzZ", "top": 2.1},
	# ---- 室内小件 ----
	"locker": {"hx": 0.45, "hz": 0.25, "sides": "zZ", "top": 2.0},
	"fridge": {"hx": 0.5, "hz": 0.35, "sides": "zZ", "top": 1.8},
	"oil_drum": {"hx": 0.34, "hz": 0.34, "sides": "xXzZ", "top": 0.95},
	"generator": {"hx": 0.55, "hz": 0.3, "sides": "zZ", "top": 0.95},
	# ---- 街道小件 ----
	"concrete_block": {"hx": 0.8, "hz": 0.55, "sides": "xXzZ", "top": 1.25},
	"cable_spool": {"hx": 0.32, "hz": 0.55, "sides": "zZ", "top": 1.1},
	"vending_machine": {"hx": 0.52, "hz": 0.4, "sides": "xXzZ", "top": 1.95},
	"phone_booth": {"hx": 0.48, "hz": 0.48, "sides": "xXzZ", "top": 2.3},
	"dumpster": {"hx": 0.98, "hz": 0.55, "sides": "xXzZ", "top": 1.25},
	"utility_transformer": {"hx": 0.8, "hz": 0.62, "sides": "xXzZ", "top": 2.05},
	# ---- 沙丘坡：本地 +Z 是坡脚、-Z 是坡顶；陡坎从 z=-0.4 起 ----
	# 只在坡脚给一个点：站在平沙上、被整条沙坎挡住；坡顶和脊顶是制高点，不给点。
	"dune_slope": {"points": [[0.0, 0.5]], "blocks": [[0.0, -0.4]], "top": 2.0},
	"dune_slope_low": {"points": [[0.0, 0.5]], "blocks": [[0.0, -0.4]], "top": 1.2},
	"dune_slope_high": {"points": [[0.0, 0.5]], "blocks": [[0.0, -0.4]], "top": 2.8},
}


static func cover_shape(id: String) -> Dictionary:
	return COVER_SHAPES.get(id, {})


static func has_tile(id: String) -> bool:
	return TILES.has(id)


static func tile(id: String) -> Dictionary:
	return TILES.get(id, {})


static func label(id: String) -> String:
	return String(TILES.get(id, {}).get("label", id))


## 某一分类下的瓦片 id，按表内顺序。
static func in_category(cat: String) -> Array[String]:
	var out: Array[String] = []
	for id in TILES:
		if String(TILES[id].get("cat", "")) == cat:
			out.append(String(id))
	return out


## 占格尺寸（沿本地 X / Z 的格数）。
static func footprint(id: String) -> Vector2i:
	var t: Dictionary = TILES.get(id, {})
	return Vector2i(int(t.get("w", 1)), int(t.get("d", 1)))


static func can_rotate(id: String) -> bool:
	return bool(TILES.get(id, {}).get("rot90", false))


static func is_building(id: String) -> bool:
	return bool(TILES.get(id, {}).get("building", false))
