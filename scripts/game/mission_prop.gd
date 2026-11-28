extends StaticBody3D

## 任务目标实体：电台 / 通信设备 / 油罐 / 弹药箱 / 简易爆炸装置 / 观察点。
## 取代以前的"悬空光柱 + 黄圈"——目标就是场景里一个真实物件，
## 玩家走到跟前、面向它、按住 F 才推进进度；完成时物件本身变暗并打勾。
## 标签不开 no_depth_test：隔着墙看不见，找目标靠 HUD 的目标列表与距离提示。

const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")

const PROP_KINDS := ["intel", "destroy", "sabotage", "recover", "defuse", "recon", "outpost", "hostage", "grid", "radio", "cache"]

var kind := "intel"
var title := ""
## 任务类型（clear_area/intel/defuse…）：决定头顶挂哪张图标。空串表示不挂。
var objective_kind := ""
var done := false

var _label: Label3D
var _badge: Sprite3D
var _lamp: OmniLight3D
var _materials: Array[StandardMaterial3D] = []
## 完成后的冒烟位置（摧毁/拆除类用）。
var _smoke_anchor := Vector3.ZERO


## objective_kind 是任务类型（不是道具外观）：电台可能属于"摧毁无线电台"，
## 头顶就该挂天线图标，而不是按物件外观再猜一次。
func setup(prop_kind: String, text: String, objective := "") -> void:
	kind = prop_kind if prop_kind in PROP_KINDS else "intel"
	title = text
	objective_kind = objective if objective != "" else kind


func _ready() -> void:
	_build_body()
	_build_label()
	_build_badge()


## 交互半径：和 MissionDirector 的判定保持一致。
func interact_radius() -> float:
	if kind == "outpost":
		return 14.0        # 据点要守在片区里，不是贴着物件站
	if kind == "cache":
		return 2.2
	return 3.0 if kind == "recon" else 2.6


func complete() -> void:
	if done:
		return
	done = true
	# 人质不是"被处理掉"的物件：完成时保持原色（变暗会读成"人死了"），只打勾。
	if kind != "hostage":
		for mat in _materials:
			mat.albedo_color = Color(0.24, 0.23, 0.21)
			mat.emission_enabled = false
	if _lamp != null:
		_lamp.light_energy = 0.0
	if _label != null:
		_label.text = "%s ✓" % title
		_label.modulate = Color(0.62, 0.78, 0.62)
		_label.font_size = 28
	if _badge != null:
		_badge.modulate = Color(0.62, 0.85, 0.65)
	# 摧毁/拆除/破坏类完成后留一柱黑烟，远看能分辨"这个点已经处理过了"。
	if kind in ["destroy", "sabotage", "defuse"]:
		_spawn_smoke()


# ---------------------------------------------------------------- 建模

func _build_body() -> void:
	match kind:
		"intel":
			# 野战电台：机箱 + 鞭状天线 + 绿色工作灯
			_box(Vector3(0, 0.35, 0), Vector3(0.78, 0.7, 0.5), Color(0.24, 0.27, 0.22))
			_box(Vector3(0.28, 0.88, 0), Vector3(0.06, 1.1, 0.06), Color(0.16, 0.16, 0.17))
			_box(Vector3(-0.18, 0.74, 0.16), Vector3(0.22, 0.1, 0.14), Color(0.1, 0.14, 0.1))
			_glow(Vector3(-0.18, 0.79, 0.16), Color(0.35, 1.0, 0.45), 0.5)
		"destroy":
			# 通信机柜：立式柜体 + 顶部天线 + 排气管
			_box(Vector3(0, 0.9, 0), Vector3(1.1, 1.8, 0.7), Color(0.3, 0.32, 0.33))
			_box(Vector3(0, 1.95, 0), Vector3(0.9, 0.14, 0.55), Color(0.22, 0.23, 0.24))
			_box(Vector3(0.4, 2.5, 0), Vector3(0.05, 1.0, 0.05), Color(0.18, 0.18, 0.19))
			_glow(Vector3(0, 1.2, 0.37), Color(1.0, 0.35, 0.2), 0.4)
		"sabotage":
			# 储油罐：圆柱 + 顶部阀门
			_cylinder(Vector3(0, 0.95, 0), 0.85, 1.9, Color(0.42, 0.4, 0.33))
			_cylinder(Vector3(0, 2.0, 0), 0.3, 0.25, Color(0.3, 0.3, 0.28))
			_box(Vector3(0, 0.5, 0.86), Vector3(0.5, 0.14, 0.1), Color(0.5, 0.16, 0.12))
		"recover":
			# 补给/情报箱：木箱 + 金属包角
			_box(Vector3(0, 0.32, 0), Vector3(0.95, 0.62, 0.62), Color(0.42, 0.34, 0.24))
			_box(Vector3(0, 0.66, 0), Vector3(0.99, 0.08, 0.66), Color(0.3, 0.3, 0.31))
			_box(Vector3(0.42, 0.32, 0), Vector3(0.06, 0.6, 0.6), Color(0.34, 0.35, 0.36))
			_glow(Vector3(0, 0.72, 0), Color(1.0, 0.85, 0.3), 0.35)
		"defuse":
			# 简易爆炸装置：捆在一起的药柱 + 定时器
			for i in 3:
				_cylinder(Vector3(-0.16 + float(i) * 0.16, 0.22, 0), 0.11, 0.44,
					Color(0.55, 0.2, 0.16))
			_box(Vector3(0, 0.5, 0), Vector3(0.42, 0.16, 0.24), Color(0.18, 0.18, 0.2))
			_glow(Vector3(0.14, 0.58, 0.1), Color(1.0, 0.15, 0.1), 0.45)
		"outpost":
			# 据点：半圈沙袋 + 旗杆，守圈用的地标
			for i in 10:
				var a := PI * float(i) / 9.0
				_box(Vector3(cos(a) * 2.2, 0.3, sin(a) * 2.2),
					Vector3(0.7, 0.6, 0.4), Color(0.42, 0.38, 0.28))
			_box(Vector3(0, 1.6, 0), Vector3(0.1, 3.2, 0.1), Color(0.28, 0.28, 0.3))
			_box(Vector3(0.45, 3.05, 0), Vector3(0.9, 0.55, 0.05), Color(0.55, 0.2, 0.16))
			_glow(Vector3(0, 3.25, 0), Color(1.0, 0.8, 0.3), 0.4)
		"grid":
			# 配电站：变压器铁箱 + 三只绝缘子 + 侧面散热片，顶部一只电弧指示灯。
			_box(Vector3(0, 0.85, 0), Vector3(1.3, 1.7, 0.85), Color(0.28, 0.3, 0.28))
			_box(Vector3(0, 1.76, 0), Vector3(1.36, 0.12, 0.9), Color(0.2, 0.21, 0.2))
			for i in 3:
				_cylinder(Vector3(-0.42 + float(i) * 0.42, 1.95, 0), 0.09, 0.26,
					Color(0.55, 0.5, 0.4))
			for i in 4:
				_box(Vector3(-0.56 + float(i) * 0.12, 0.85, 0.45),
					Vector3(0.07, 1.3, 0.06), Color(0.22, 0.23, 0.22))
			_glow(Vector3(0, 2.12, 0), Color(0.45, 0.85, 1.0), 0.6)
		"radio":
			# 无线电台：机柜 + 3 米鞭状天线 + 红色发射灯，是主要的远距识别特征。
			_box(Vector3(0, 0.55, 0), Vector3(0.8, 1.1, 0.6), Color(0.26, 0.28, 0.25))
			_box(Vector3(0, 1.15, 0), Vector3(0.84, 0.1, 0.64), Color(0.18, 0.19, 0.18))
			_box(Vector3(0.26, 2.6, 0), Vector3(0.05, 2.9, 0.05), Color(0.14, 0.14, 0.15))
			_box(Vector3(0, 1.4, 0.31), Vector3(0.4, 0.28, 0.04), Color(0.12, 0.12, 0.13))
			_glow(Vector3(-0.2, 1.42, 0.32), Color(1.0, 0.3, 0.2), 0.5)
		"cache":
			# 装备箱：破坏/侦察类目标旁边放工具的地方（C4 / 侦察相机）。
			_box(Vector3(0, 0.28, 0), Vector3(0.9, 0.56, 0.55), Color(0.35, 0.32, 0.24))
			_box(Vector3(0, 0.58, 0), Vector3(0.94, 0.06, 0.59), Color(0.24, 0.24, 0.25))
			_box(Vector3(0, 0.62, 0), Vector3(0.34, 0.05, 0.1), Color(0.2, 0.2, 0.21))
			_glow(Vector3(0, 0.62, 0.22), Color(1.0, 0.82, 0.3), 0.4)
		"hostage":
			# 人质：跪姿、双手反绑在背后、头套遮眼。身高约 1.2 米（跪着），
			# 和装备箱区分开——玩家一眼能看出这是人，不是一个箱子。
			_box(Vector3(-0.13, 0.24, 0), Vector3(0.17, 0.48, 0.2), Color(0.4, 0.38, 0.36))
			_box(Vector3(0.13, 0.24, 0), Vector3(0.17, 0.48, 0.2), Color(0.4, 0.38, 0.36))
			_box(Vector3(0, 0.72, 0), Vector3(0.36, 0.5, 0.23), Color(0.5, 0.47, 0.42))
			# 反绑在背后的手臂
			_box(Vector3(0, 0.72, 0.17), Vector3(0.3, 0.11, 0.11), Color(0.46, 0.43, 0.39))
			# 头 + 头套（下沿盖住眼睛）
			_box(Vector3(0, 1.06, 0), Vector3(0.2, 0.22, 0.2), Color(0.64, 0.49, 0.37))
			_box(Vector3(0, 1.12, 0.01), Vector3(0.21, 0.1, 0.21), Color(0.16, 0.16, 0.17))
			_glow(Vector3(0, 1.26, 0), Color(1.0, 0.72, 0.28), 0.3)
		_:
			# 观察点：三脚架 + 望远镜
			for i in 3:
				var angle := TAU * float(i) / 3.0
				_box(Vector3(cos(angle) * 0.35, 0.55, sin(angle) * 0.35),
					Vector3(0.06, 1.1, 0.06), Color(0.25, 0.25, 0.26))
			_box(Vector3(0, 1.15, 0), Vector3(0.7, 0.16, 0.16), Color(0.2, 0.2, 0.21))
			_glow(Vector3(0.36, 1.15, 0), Color(0.5, 0.8, 1.0), 0.3)


func _mat(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.85
	mat.emission_enabled = false
	_materials.append(mat)
	return mat


func _box(pos: Vector3, size: Vector3, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = _mat(color)
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(mi)


func _cylinder(pos: Vector3, radius: float, height: float, color: Color) -> void:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 12
	mi.mesh = mesh
	mi.material_override = _mat(color)
	mi.position = pos
	add_child(mi)


## 小面积自发光（工作灯/指示灯）：不写进 _materials，完成时单独关掉。
func _glow(pos: Vector3, color: Color, energy: float) -> void:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.12, 0.06, 0.12)
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = energy * 3.0
	mi.material_override = mat
	mi.position = pos
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	_lamp = null
	# 记一份材质，完成时统一变暗
	_materials.append(mat)


func _build_label() -> void:
	_label = Label3D.new()
	_label.text = title
	_label.font_size = 34
	_label.pixel_size = 0.006
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.outline_size = 8
	_label.modulate = Color(0.95, 0.9, 0.78)
	_label.position = Vector3(0, 2.3, 0)
	# 不开 no_depth_test：隔着墙就不该看见，找目标看 HUD 列表。
	add_child(_label)
	# 物件本体要有碰撞，子弹能打中、玩家撞不进去。
	# 人质是跪姿，盒子比设备矮一截，否则头顶会多出一堵看不见的墙。
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(0.9, 1.3, 0.9) if kind == "hostage" else Vector3(1.2, 2.2, 1.2)
	shape.shape = box
	shape.position = Vector3(0, box.size.y * 0.5, 0)
	add_child(shape)


## 头顶的类型徽标：和 HUD 目标列表用同一张图标，街对面也能认出这是拆弹还是收情报。
func _build_badge() -> void:
	if objective_kind == "":
		return
	_badge = Sprite3D.new()
	_badge.texture = MissionDefsScript.icon_texture(objective_kind)
	_badge.pixel_size = 0.045
	_badge.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_badge.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_badge.position = Vector3(0, 3.15, 0)
	_badge.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_badge)


func _spawn_smoke() -> void:
	var smoke := CPUParticles3D.new()
	smoke.amount = 24
	smoke.lifetime = 3.5
	smoke.direction = Vector3(0, 1, 0)
	smoke.spread = 18.0
	smoke.initial_velocity_min = 0.8
	smoke.initial_velocity_max = 1.8
	smoke.gravity = Vector3(0, 0.4, 0)
	smoke.scale_amount_min = 0.4
	smoke.scale_amount_max = 1.1
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.5, 0.5, 0.5)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.12, 0.12, 0.12, 0.45)
	mesh.material = mat
	smoke.mesh = mesh
	smoke.position = Vector3(0, 1.6, 0)
	add_child(smoke)
	smoke.emitting = true
