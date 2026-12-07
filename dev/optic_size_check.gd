extends Node

## 瞄具模型尺寸自检：确认「镜体确实变大了」，同时「取景画面没被牵连」。
## 用法: godot --headless --path . res://dev/optic_size_check.tscn
##
## 四组断言：
##   1) 镜体外廓（长 / 粗）不小于放大前的基线 —— 基线是放大前各瞄具的实测值。
##   2) 目镜镜片半径与放大前完全一致 —— 镜片大小牵着 HUD 分划落点（hud.gd 用
##      镜片投影半径算 mil 刻度），也是取景画面的边框；这一条变了就等于把取景
##      画面也改了，违反「别的不变」。
##   3) 镜片中心仍落在光轴上（热像棱镜的目镜按设计比光轴高 5.5mm，属例外）。
##   4) 组合瞄具的 3× / 4× 镜筒比放大前粗，且不与另一支镜互相穿插。

## 放大前的基线：镜体外廓实测值（长 = Z 向尺寸，粗 = X 向宽度，单位米）。
const BASE := {
	"prism2x": {"len": 0.146, "wid": 0.092},
	"scope4x": {"len": 0.254, "wid": 0.087},
	"prism_thermal": {"len": 0.134, "wid": 0.073},
	"scope6x": {"len": 0.334, "wid": 0.087},
}

const CASES := [
	{"optic": "prism2x", "mode": 0},
	{"optic": "scope4x", "mode": 0},
	{"optic": "prism_thermal", "mode": 0},
	{"optic": "scope6x", "mode": 0},
]

## 组合瞄具镜筒参数的放大前基线（_scope_dims 里那些乘 r 的系数）。
const BASE_COMBO := {
	"flip_1_3": {"tube": 0.78, "len": 5.5, "bell": 1.00, "eye": 0.92},
	"stack_1_6": {"tube": 0.74, "len": 9.23, "bell": 1.05, "eye": 0.98},
}

## 镜体三角形预算：一支镜的三角面超过这个数就没必要了（会拖合批与首帧）。
const MAX_TRIS := 20000

## 热像棱镜的目镜中心按设计比光轴高这么多（机身居中、目镜偏上）。
const THERMAL_EYE_DY := 0.0055


func _ready() -> void:
	var failed := 0
	for c in CASES:
		failed += _check_one(String(c["optic"]), int(c["mode"]))
	failed += _check_combo("flip_1_3", true)
	failed += _check_combo("stack_1_6", false)
	print("OPTICSIZE: 失败=%d" % failed)
	get_tree().quit(0 if failed == 0 else 1)


## 建一支枪的瞄具部分，量它的外廓，并核对镜片半径与光轴。
func _check_one(optic_id: String, mode: int) -> int:
	var failed := 0
	var info: Dictionary = _measure(optic_id, mode)
	var mn: Vector3 = info["min"]
	var mx: Vector3 = info["max"]
	var length: float = mx.z - mn.z
	var width: float = mx.x - mn.x
	var base: Dictionary = BASE[optic_id]
	var r: float = float(Optics.window_of(optic_id)["radius"])
	var expect_lens: float = r * 0.60 if Optics.is_thermal(optic_id) else r * 0.92
	var expect_y: float = Optics.sight_height_of(optic_id)
	if Optics.is_thermal(optic_id):
		expect_y += THERMAL_EYE_DY
	print("OPTICSIZE: %s 长=%.3f(基线%.3f) 宽=%.3f(基线%.3f) 镜片半径=%.4f(应为%.4f) 三角=%d" % [
		optic_id, length, float(base["len"]), width, float(base["wid"]),
		float(info["lens_r"]), expect_lens, int(info["tris"])])
	if length < float(base["len"]):
		failed += 1
		print("OPTICSIZE: 失败 %s 镜体没有变长（%.3f < %.3f）" % [optic_id, length, float(base["len"])])
	if width < float(base["wid"]) - 0.0005:
		failed += 1
		print("OPTICSIZE: 失败 %s 镜体没有变粗（%.3f < %.3f）" % [optic_id, width, float(base["wid"])])
	if absf(float(info["lens_r"]) - expect_lens) > 0.0002:
		failed += 1
		print("OPTICSIZE: 失败 %s 镜片半径被改了（%.4f != %.4f）——取景画面会跟着变" % [
			optic_id, float(info["lens_r"]), expect_lens])
	if absf(float(info["lens_y"]) - expect_y) > 0.0015:
		failed += 1
		print("OPTICSIZE: 失败 %s 镜片中心偏离光轴（%.4f != %.4f）" % [
			optic_id, float(info["lens_y"]), expect_y])
	if int(info["tris"]) > MAX_TRIS:
		failed += 1
		print("OPTICSIZE: 失败 %s 三角面过多（%d > %d）" % [optic_id, int(info["tris"]), MAX_TRIS])
	return failed


## 组合瞄具：镜筒系数比放大前粗，镜片系数保持不变，两支镜不互相穿插。
func _check_combo(optic_id: String, compact: bool) -> int:
	var failed := 0
	var r: float = float(Optics.window_of(optic_id)["radius"])
	var dims: Dictionary = OpticModels._scope_dims(r, compact)
	var base: Dictionary = BASE_COMBO[optic_id]
	print("OPTICSIZE: %s 筒径系数=%.2f(基线%.2f) 长度系数=%.2f(基线%.2f) 口径系数=%.2f(基线%.2f) 镜片系数=%.2f" % [
		optic_id, float(dims["tube_r"]) / r, float(base["tube"]),
		float(dims["length"]) / r, float(base["len"]),
		float(dims["bell_r"]) / r, float(base["bell"]),
		float(dims["eye_r"]) / r])
	if float(dims["tube_r"]) <= float(base["tube"]) * r:
		failed += 1
		print("OPTICSIZE: 失败 %s 镜筒没有变粗" % optic_id)
	if float(dims["length"]) <= float(base["len"]) * r:
		failed += 1
		print("OPTICSIZE: 失败 %s 镜筒没有变长" % optic_id)
	if float(dims["bell_r"]) <= float(base["bell"]) * r:
		failed += 1
		print("OPTICSIZE: 失败 %s 喇叭口没有变大" % optic_id)
	if absf(float(dims["eye_r"]) - float(base["eye"]) * r) > 0.0002:
		failed += 1
		print("OPTICSIZE: 失败 %s 镜片半径被改了（%.4f != %.4f）" % [
			optic_id, float(dims["eye_r"]), float(base["eye"]) * r])
	failed += _check_combo_clearance(optic_id, dims, r)
	return failed


## 两支镜之间不能穿插：
##   翻转镜 —— 全息镜在前面、倍镜在后面，比的是前后间距；
##   叠装镜 —— 红点在上、倍镜在下，比的是上下间隙（倍镜的调节塔不能顶到红点鞍座）。
func _check_combo_clearance(optic_id: String, dims: Dictionary, r: float) -> int:
	var failed := 0
	var modes: Array = Optics.modes_of(optic_id)
	var pos: Vector3 = Optics.window_of(optic_id)["pos"]
	var base_y: float = Optics.sight_height_of(optic_id)
	var small_dy := 0.0
	var small_dz := 0.0
	var scope_dy := 0.0
	var scope_dz := 0.0
	for m in modes:
		var mode: Dictionary = m
		var mdl: String = String(mode.get("model", ""))
		if mdl == "scope":
			scope_dy = float(mode.get("sight_dy", 0.0))
			scope_dz = float(mode.get("dz", 0.0))
		else:
			small_dy = float(mode.get("sight_dy", 0.0))
			small_dz = float(mode.get("dz", 0.0))
	if optic_id == "flip_1_3":
		# 全息镜整机往前让 HOLO_FWD，机身长 60mm；倍镜前端不能再往前插进去。
		var holo_rear: float = pos.z + small_dz - OpticModels.HOLO_FWD + 0.030
		var scope_front: float = pos.z + scope_dz - float(dims["length"]) * 0.5
		if scope_front < holo_rear:
			failed += 1
			print("OPTICSIZE: 失败 %s 倍镜前端(%.4f)插进全息镜(%.4f)" % [
				optic_id, scope_front, holo_rear])
		else:
			print("OPTICSIZE: %s 两镜前后间隙=%.1fmm" % [optic_id, (scope_front - holo_rear) * 1000.0])
	else:
		# 叠装镜：倍镜顶（含调节塔）必须低于红点鞍座底。
		var dot_r: float = r * 0.577
		var saddle_bottom: float = base_y + small_dy - dot_r - 0.012
		var scope_top: float = base_y + scope_dy + float(dims["tube_r"]) + 0.004 + r * 0.13
		if scope_top > saddle_bottom:
			failed += 1
			print("OPTICSIZE: 失败 %s 倍镜调节塔(%.4f)顶到红点鞍座(%.4f)" % [
				optic_id, scope_top, saddle_bottom])
		else:
			print("OPTICSIZE: %s 两镜上下间隙=%.1fmm" % [optic_id, (saddle_bottom - scope_top) * 1000.0])
	return failed


## 只建瞄具部分（不建枪身），量它的外廓 + 镜片尺寸。
func _measure(optic_id: String, mode: int) -> Dictionary:
	var def: WeaponDef = WeaponDefs.by_id("ar15").duplicate()
	def.optic = optic_id
	def.sight_height = Optics.sight_height_of(optic_id)
	def.optic_mode = mode
	var batch := WeaponModel.Batch.new()
	var root := Node3D.new()
	add_child(root)
	WeaponModel._add_sight(batch, root, def)
	var meshes: Dictionary = batch.build_meshes()
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	var tris := 0
	for key in meshes:
		var mesh: ArrayMesh = meshes[key]
		var ab: AABB = mesh.get_aabb()
		mn = mn.min(ab.position)
		mx = mx.max(ab.position + ab.size)
		tris += mesh.get_faces().size() / 3
	var lens_r := 0.0
	var lens_y := 0.0
	var lens: MeshInstance3D = root.get_node_or_null("ScopeView") as MeshInstance3D
	if lens != null:
		var quad: QuadMesh = lens.mesh as QuadMesh
		if quad != null:
			lens_r = quad.size.y * 0.5
		lens_y = lens.position.y
	root.queue_free()
	return {"min": mn, "max": mx, "tris": tris, "lens_r": lens_r, "lens_y": lens_y}
