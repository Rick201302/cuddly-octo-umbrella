extends RefCounted

## 任务行动的数据表：目标类型、数量、间距、交互与撤离参数。
## 全静态，不引用场景节点；MissionDirector 通过 preload 读取。
## 不写 class_name：新脚本首次 headless 运行时可能还没进类缓存。

## 目标类型 id。
const OBJECTIVE_CLEAR_AREA := "clear_area"
const OBJECTIVE_INTEL := "intel"
const OBJECTIVE_DESTROY := "destroy"
const OBJECTIVE_DEFEND := "defend"
const OBJECTIVE_ASSASSINATE := "assassinate"
const OBJECTIVE_SABOTAGE := "sabotage"
const OBJECTIVE_RESCUE := "rescue"
const OBJECTIVE_RECOVER := "recover"
const OBJECTIVE_RECON := "recon"
const OBJECTIVE_DEFUSE := "defuse"
## 终局死守：只在第 60 张 Boss 战里由 main.gd 强制指定，不进随机池（phase F）。
const OBJECTIVE_HOLDOUT := "holdout"

## 目标类型表。插入顺序即导演取用顺序。
## phase 是该类型开始可生成的阶段：B 单机闭环 / C 扩展目标 / F 打磨。
## mode 说明完成方式：
##   auto   自动判定（区域内敌人清空、目标死亡）
##   hold   按住 F 走条（中弹打断）
##   timer  在点位驻留计时
const OBJECTIVE_TYPES := {
	"clear_area": {
		"label": "清剿区域",
		"brief": "进入标记区域，清除全部敌对人员",
		"phase": "B",
		"mode": "auto",
		"hold_min": 0.0,
		"hold_max": 0.0,
		"optional_ok": true,
	},
	"intel": {
		"label": "搜集情报",
		"brief": "找到情报点，按住 F 拷贝资料",
		"phase": "B",
		"mode": "hold",
		"hold_min": 3.0,
		"hold_max": 4.0,
		"optional_ok": true,
	},
	"destroy": {
		"label": "摧毁目标",
		"brief": "摧毁指定通信设备或武器残骸",
		"phase": "B",
		"mode": "hold",
		"hold_min": 2.5,
		"hold_max": 3.0,
		"optional_ok": true,
	},
	"defend": {
		"label": "防守阵地",
		"brief": "在指定据点坚持到增援抵达",
		"phase": "B",
		"mode": "timer",
		"hold_min": 60.0,
		"hold_max": 90.0,
		"optional_ok": false,
	},
	"assassinate": {
		"label": "定点清除",
		"brief": "找到并消灭敌方指挥官",
		"phase": "B",
		"mode": "auto",
		"hold_min": 0.0,
		"hold_max": 0.0,
		"optional_ok": true,
	},
	"sabotage": {
		"label": "破坏设施",
		"brief": "在 2–3 处设备上安放炸药",
		"phase": "B",
		"mode": "hold",
		"hold_min": 2.5,
		"hold_max": 3.5,
		"optional_ok": true,
	},
	"rescue": {
		"label": "营救人质",
		# 以前是 C 阶段：导演只取 types_for_phase("B")，所以这一条永远抽不到。
		# 现在进 B 阶段，语义改成"按住 F 解开束缚"——没有实现人质跟随/护送，brief 不能写"带回"。
		"brief": "找到人质，按住 F 解开束缚",
		"phase": "B",
		"mode": "hold",
		"hold_min": 3.0,
		"hold_max": 4.0,
		"optional_ok": false,
	},
	"recover": {
		"label": "回收物资",
		"brief": "取回情报箱或装备箱，带回撤离区",
		"phase": "B",
		"mode": "hold",
		"hold_min": 2.0,
		"hold_max": 2.5,
		"optional_ok": true,
	},
	"recon": {
		"label": "侦察标记",
		"brief": "抵达观察点并记录目标区域",
		"phase": "B",
		"mode": "hold",
		"hold_min": 3.0,
		"hold_max": 3.5,
		"optional_ok": true,
	},
	"defuse": {
		"label": "拆除爆炸物",
		"brief": "在倒计时结束前剪断正确的引线",
		"phase": "B",
		"mode": "hold",
		"hold_min": 5.0,
		"hold_max": 6.0,
		"optional_ok": true,
	},
	"sabotage_grid": {
		"label": "破坏配电站",
		"brief": "用 C4 炸掉配电站，整片街区的路灯会一起灭",
		"phase": "B",
		"mode": "hold",
		"hold_min": 2.0,
		"hold_max": 2.0,
		"optional_ok": true,
	},
	"destroy_radio": {
		"label": "摧毁无线电台",
		"brief": "用 C4 炸掉无线电台，断掉敌方的通联",
		"phase": "B",
		"mode": "hold",
		"hold_min": 2.0,
		"hold_max": 2.0,
		"optional_ok": true,
	},
	# 终局死守：180 秒。phase 特意放 F，types_for_phase("B"/"C") 都不会抽到它。
	"holdout": {
		"label": "死守据点",
		"brief": "在据点里撑到接应的船靠岸",
		"phase": "F",
		"mode": "timer",
		"hold_min": 180.0,
		"hold_max": 180.0,
		"optional_ok": false,
	},
}

## 每局必做目标数量：大型图取 3，其余取 2。
const REQUIRED_MIN := 2
const REQUIRED_MAX := 3
## 可选目标数量；完成与否不影响撤离解锁。
const OPTIONAL_COUNT := 1
## 目标点之间的最小间距（米）。
const OBJECTIVE_MIN_SEPARATION := 60.0

## 撤离区半径与停留时长范围（秒）；停留期间刷最后一波增援。
const EXTRACTION_RADIUS := 12.0
const EXTRACTION_HOLD_MIN := 10.0
const EXTRACTION_HOLD_MAX := 15.0

## 遭遇导演：刷兵离玩家最小距离、玩家死亡后的宽限秒数。
const ENCOUNTER_SPAWN_MIN_DISTANCE := 45.0
const ENCOUNTER_DEATH_GRACE := 8.0

const PHASE_ORDER := ["B", "C", "F"]


## 当前阶段可生成的类型，按 OBJECTIVE_TYPES 插入顺序返回。
static func types_for_phase(phase: String) -> Array[String]:
	var out: Array[String] = []
	var max_index := PHASE_ORDER.find(phase)
	if max_index < 0:
		return out
	for kind in OBJECTIVE_TYPES:
		var t: Dictionary = OBJECTIVE_TYPES[kind]
		var idx := PHASE_ORDER.find(String(t.get("phase", "B")))
		if idx >= 0 and idx <= max_index:
			out.append(String(kind))
	return out


## 目标类型的中文标签；未知类型原样返回。
static func label(kind: String) -> String:
	var t: Dictionary = OBJECTIVE_TYPES.get(kind, {})
	return String(t.get("label", kind))


## 目标类型的一句话说明；未知类型返回空串。
static func brief(kind: String) -> String:
	var t: Dictionary = OBJECTIVE_TYPES.get(kind, {})
	return String(t.get("brief", ""))


# ---------------------------------------------------------------- 任务类型图标
#
# 程序化画 32×32 的图标：不依赖任何美术资源，HUD 目标列表和场景里的目标徽标共用同一张图。
# 每种类型一个能一眼分开的轮廓（圈 / 文件 / 叉 / 盾 / 准星 / 警告 / 人 / 箱 / 眼 / 炸弹 / 闪 / 天线 / 门）。

const ICON_SIZE := 32

static var _icon_cache: Dictionary = {}


## 每种类型的识别色。同色系相邻的类型刻意拉开（例如配电站黄、电台紫）。
static func icon_color(kind: String) -> Color:
	match kind:
		"clear_area":
			return Color(1.0, 0.78, 0.25)
		"intel":
			return Color(0.45, 0.82, 1.0)
		"destroy":
			return Color(1.0, 0.35, 0.3)
		"defend":
			return Color(0.4, 0.75, 1.0)
		"assassinate":
			return Color(1.0, 0.28, 0.45)
		"sabotage":
			return Color(1.0, 0.62, 0.2)
		"rescue":
			return Color(0.45, 1.0, 0.55)
		"recover":
			return Color(1.0, 0.88, 0.4)
		"recon":
			return Color(0.4, 1.0, 0.95)
		"defuse":
			return Color(1.0, 0.45, 0.2)
		"sabotage_grid":
			return Color(1.0, 0.95, 0.35)
		"destroy_radio":
			return Color(0.85, 0.55, 1.0)
		"holdout":
			return Color(1.0, 0.42, 0.25)
		"extraction":
			return Color(0.4, 0.95, 1.0)
		_:
			return Color(0.9, 0.9, 0.85)


## 类型图标；同一类型只画一次，之后走缓存。
static func icon_texture(kind: String) -> ImageTexture:
	if _icon_cache.has(kind):
		return _icon_cache[kind]
	var img := Image.create(ICON_SIZE, ICON_SIZE, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var c := icon_color(kind)
	var dark := Color(0.06, 0.06, 0.07, 0.9)
	match kind:
		"clear_area":
			# 圈：清剿区域就是这个圈
			_icon_ring(img, 16.0, 16.0, 11.0, 2.8, c)
			_icon_disc(img, 16.0, 16.0, 2.2, c)
		"intel":
			# 文件：右上折角 + 三行字
			_icon_rect(img, 8, 4, 23, 27, c)
			for y in range(4, 11):
				_icon_erase(img, 25 - (y - 3), y)
				_icon_erase(img, 26 - (y - 3), y)
			_icon_rect(img, 11, 13, 20, 14, dark)
			_icon_rect(img, 11, 17, 20, 18, dark)
			_icon_rect(img, 11, 21, 17, 22, dark)
		"destroy":
			# 叉：拆掉/炸掉
			_icon_line(img, Vector2(8, 8), Vector2(23, 23), 4.2, c)
			_icon_line(img, Vector2(23, 8), Vector2(8, 23), 4.2, c)
		"defend":
			# 盾：守住阵地
			for y in range(6, 26):
				var half := 8.0
				if y > 11:
					half = maxf(1.0, 8.0 - float(y - 11) * 0.62)
				_icon_rect(img, int(16.0 - half), y, int(16.0 + half), y, c)
			_icon_rect(img, 15, 9, 16, 21, dark)
		"assassinate":
			# 准星：锁定一个人
			_icon_ring(img, 16.0, 16.0, 10.0, 2.2, c)
			_icon_rect(img, 15, 2, 16, 30, c)
			_icon_rect(img, 2, 15, 30, 16, c)
			_icon_disc(img, 16.0, 16.0, 2.4, c)
		"sabotage":
			# 警告三角 + 感叹号：要破坏的东西在闪
			for y in range(5, 29):
				var half := maxf(1.0, float(y - 5) * 0.56)
				_icon_rect(img, int(16.0 - half), y, int(16.0 + half), y, c)
			_icon_rect(img, 15, 12, 16, 20, dark)
			_icon_rect(img, 15, 23, 16, 25, dark)
		"rescue":
			# 人：头和肩
			_icon_disc(img, 16.0, 9.0, 4.4, c)
			for y in range(15, 28):
				var half := minf(7.0, 3.0 + float(y - 15) * 0.62)
				_icon_rect(img, int(16.0 - half), y, int(16.0 + half), y, c)
		"recover":
			# 箱子：盖 + 箱体 + 中缝
			_icon_rect(img, 4, 8, 27, 12, c)
			_icon_rect(img, 6, 13, 25, 27, c)
			_icon_rect(img, 15, 8, 16, 27, dark)
		"recon":
			# 眼睛：看得见才算侦察到
			_icon_ellipse_ring(img, 16.0, 16.0, 12.0, 6.5, 2.2, c)
			_icon_disc(img, 16.0, 16.0, 3.4, c)
		"defuse":
			# 炸弹 + 引线
			_icon_disc(img, 14.0, 19.0, 8.0, c)
			_icon_line(img, Vector2(19, 13), Vector2(25, 6), 2.2, c)
			_icon_rect(img, 24, 3, 26, 5, c)
			_icon_rect(img, 16, 16, 18, 18, dark)
		"sabotage_grid":
			# 闪电：打掉配电站
			_icon_line(img, Vector2(20, 3), Vector2(11, 16), 3.6, c)
			_icon_line(img, Vector2(11, 16), Vector2(18, 16), 3.6, c)
			_icon_line(img, Vector2(18, 16), Vector2(12, 28), 3.6, c)
		"destroy_radio":
			# 天线 + 两道电波
			_icon_rect(img, 15, 6, 16, 25, c)
			_icon_rect(img, 9, 25, 22, 28, c)
			_icon_line(img, Vector2(19, 10), Vector2(24, 6), 2.0, c)
			_icon_line(img, Vector2(20, 16), Vector2(26, 12), 2.0, c)
		"holdout":
			# 盾 + 中间一道竖线：死守
			_icon_ring(img, 16.0, 16.0, 10.0, 2.6, c)
			_icon_line(img, Vector2(16, 9), Vector2(16, 23), 2.6, c)
			_icon_line(img, Vector2(16, 23), Vector2(11, 19), 2.6, c)
			_icon_line(img, Vector2(16, 23), Vector2(21, 19), 2.6, c)
		"extraction":
			# 门 + 向右的箭头：撤离口
			_icon_rect(img, 5, 6, 8, 26, c)
			_icon_rect(img, 5, 6, 24, 8, c)
			_icon_rect(img, 5, 24, 24, 26, c)
			_icon_line(img, Vector2(14, 16), Vector2(28, 16), 3.2, c)
			_icon_line(img, Vector2(23, 11), Vector2(28, 16), 3.2, c)
			_icon_line(img, Vector2(23, 21), Vector2(28, 16), 3.2, c)
		_:
			_icon_disc(img, 16.0, 16.0, 9.0, c)
	_icon_outline(img, Color(0.03, 0.03, 0.04, 0.92))
	var tex := ImageTexture.create_from_image(img)
	_icon_cache[kind] = tex
	return tex


static func _icon_plot(img: Image, x: int, y: int, col: Color) -> void:
	if x < 0 or y < 0 or x >= ICON_SIZE or y >= ICON_SIZE:
		return
	var under := img.get_pixel(x, y)
	if under.a > 0.05:
		img.set_pixel(x, y, under.blend(col))
	else:
		img.set_pixel(x, y, col)


static func _icon_erase(img: Image, x: int, y: int) -> void:
	if x < 0 or y < 0 or x >= ICON_SIZE or y >= ICON_SIZE:
		return
	img.set_pixel(x, y, Color(0, 0, 0, 0))


static func _icon_rect(img: Image, x0: int, y0: int, x1: int, y1: int, col: Color) -> void:
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			_icon_plot(img, x, y, col)


static func _icon_disc(img: Image, cx: float, cy: float, r: float, col: Color) -> void:
	var r2 := r * r
	for y in ICON_SIZE:
		for x in ICON_SIZE:
			var dx := float(x) + 0.5 - cx
			var dy := float(y) + 0.5 - cy
			if dx * dx + dy * dy <= r2:
				_icon_plot(img, x, y, col)


static func _icon_ring(img: Image, cx: float, cy: float, r: float, thick: float, col: Color) -> void:
	var outer := r + thick * 0.5
	var inner := maxf(0.0, r - thick * 0.5)
	for y in ICON_SIZE:
		for x in ICON_SIZE:
			var dx := float(x) + 0.5 - cx
			var dy := float(y) + 0.5 - cy
			var d := sqrt(dx * dx + dy * dy)
			if d <= outer and d >= inner:
				_icon_plot(img, x, y, col)


static func _icon_ellipse_ring(img: Image, cx: float, cy: float,
		rx: float, ry: float, thick: float, col: Color) -> void:
	for y in ICON_SIZE:
		for x in ICON_SIZE:
			var dx := (float(x) + 0.5 - cx) / rx
			var dy := (float(y) + 0.5 - cy) / ry
			var d := sqrt(dx * dx + dy * dy)
			var edge := thick / maxf(1.0, minf(rx, ry))
			if d <= 1.0 and d >= 1.0 - edge:
				_icon_plot(img, x, y, col)


static func _icon_line(img: Image, a: Vector2, b: Vector2, thick: float, col: Color) -> void:
	var steps := int(maxf(absf(b.x - a.x), absf(b.y - a.y)) * 2.0) + 1
	for i in steps + 1:
		var t := float(i) / float(steps)
		var p := a.lerp(b, t)
		_icon_disc(img, p.x, p.y, thick * 0.5, col)


## 描一圈深色边：白天亮街道和夜里暗巷都能看清轮廓。
static func _icon_outline(img: Image, col: Color) -> void:
	var src := img.duplicate()
	for y in ICON_SIZE:
		for x in ICON_SIZE:
			if src.get_pixel(x, y).a > 0.08:
				continue
			var near := false
			for dy in [-1, 0, 1]:
				if near:
					break
				for dx in [-1, 0, 1]:
					var nx: int = x + dx
					var ny: int = y + dy
					if nx < 0 or ny < 0 or nx >= ICON_SIZE or ny >= ICON_SIZE:
						continue
					if src.get_pixel(nx, ny).a > 0.6:
						near = true
						break
			if near:
				img.set_pixel(x, y, col)
