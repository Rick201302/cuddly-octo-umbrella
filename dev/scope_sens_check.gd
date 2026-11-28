extends Node

## 大倍率镜开镜灵敏度自检（headless）。
## 用法: godot --headless --path . res://dev/scope_sens_check.tscn
##
## 测两层：
##   1. 曲线层：Player.look_sens_scale(zoom) 的返回值（含真实镜表接线）；
##   2. 应用层：真正调用 Player._look() 之后写进 rotation.y / _pitch 的角度。
##      这里用不建树的 Player 子类实例（不跑 _ready、不需要整张场景），把 aim_zoom_now()
##      固定成 4x / 8x / 1.0，绕开只有开镜时才存在的 ADS 状态；
##      被验证的是 _look() 里乘系数、写角度的那段代码本身。

class StubPlayer extends Player:
	var zoom_now := 1.0

	func aim_zoom_now() -> float:
		return zoom_now


## 期望值按 1/sqrt(zoom)，阈值外算失败。
const CASES := [
	{"zoom": 0.0, "want": 1.0},
	{"zoom": 1.0, "want": 1.0},
	{"zoom": 2.0, "want": 1.0},
	{"zoom": 3.9, "want": 1.0},
	{"zoom": 4.0, "want": 0.5},
	{"zoom": 8.0, "want": 0.3535534},
]

const EPS := 0.001


func _ready() -> void:
	var failures := 0

	for c in CASES:
		var zoom := float(c["zoom"])
		var want := float(c["want"])
		var got: float = Player.look_sens_scale(zoom)
		var ok: bool = absf(got - want) <= EPS
		print("SCOPESENS: zoom=%.1f scale=%.4f 期望=%.4f %s" % [zoom, got, want, "OK" if ok else "FAIL"])
		if not ok:
			failures += 1

	# 真实镜表接线：只有 scope4x(4x) 和 8x 长焦（id 仍是 scope6x）会被下调。
	var optic_cases := [
		{"id": "reddot_tube", "want": 1.0},
		{"id": "holo_sq", "want": 1.0},
		{"id": "prism2x", "want": 1.0},
		{"id": "scope4x", "want": 0.5},
		{"id": "scope6x", "want": 0.3535534},
	]
	for c in optic_cases:
		var id := String(c["id"])
		var zoom: float = Optics.zoom_of(id)
		var got: float = Player.look_sens_scale(zoom)
		var want := float(c["want"])
		var ok: bool = absf(got - want) <= EPS
		print("SCOPESENS: 镜 %s zoom=%.1f scale=%.4f 期望=%.4f %s" % [id, zoom, got, want, "OK" if ok else "FAIL"])
		if not ok:
			failures += 1

	# 应用层：同样 120/60 的鼠标位移，4x 开镜产生的偏航/俯仰必须正好是腰射的一半。
	var hip := StubPlayer.new()
	var ads := StubPlayer.new()
	ads.zoom_now = 4.0
	var rel := Vector2(120.0, 60.0)
	hip._look(rel)
	ads._look(rel)
	var hip_yaw := absf(hip.rotation.y)
	var ads_yaw := absf(ads.rotation.y)
	var hip_pitch := absf(hip._pitch)
	var ads_pitch := absf(ads._pitch)
	var yaw_ratio := 0.0
	var pitch_ratio := 0.0
	if hip_yaw > 0.0:
		yaw_ratio = ads_yaw / hip_yaw
	if hip_pitch > 0.0:
		pitch_ratio = ads_pitch / hip_pitch
	print("SCOPESENS: _look 腰射 yaw=%.5f pitch=%.5f；4x yaw=%.5f pitch=%.5f；比值 yaw=%.3f pitch=%.3f" % [
		hip_yaw, hip_pitch, ads_yaw, ads_pitch, yaw_ratio, pitch_ratio])
	if absf(yaw_ratio - 0.5) > EPS or absf(pitch_ratio - 0.5) > EPS:
		failures += 1
		print("SCOPESENS: 4x 开镜的鼠标位移没有降到腰射的一半")

	# 8x 也核一次：系数 1/sqrt(8)=0.354。
	var ads8 := StubPlayer.new()
	ads8.zoom_now = 8.0
	ads8._look(rel)
	var ratio8 := 0.0
	if hip_yaw > 0.0:
		ratio8 = absf(ads8.rotation.y) / hip_yaw
	print("SCOPESENS: _look 8x 开镜 yaw 比值=%.4f（期望 0.354）" % ratio8)
	if absf(ratio8 - 0.3535534) > EPS:
		failures += 1
		print("SCOPESENS: 8x 开镜灵敏度不是 1/sqrt(8)")

	hip.free()
	ads.free()
	ads8.free()

	print("SCOPESENS: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)
