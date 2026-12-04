class_name MarkerModels
extends RefCounted

## 七种支援标记弹的程序化模型。掉落在地上的物资与飞行中的投掷体共用这一套，
## 保证「地上捡到的和手里扔出去的是同一个东西」。
##
## 外形必须互相有区分度：只看剪影就能认出叫的是哪种支援。
##   marker_smoke   黄罐 + 头盖 + 拉环        ← 烟雾弹迫击炮
##   marker_ir      红色细长罐 + 两片天线翼    ← 导弹
##   marker_supply  绿色方箱 + 十字涂装        ← 物资增援
##   marker_heli    蓝色罐 + 白色 H 涂装       ← 直升机
##   marker_ir_recon   红色罐 + 碟形天线          ← 红外频闪侦察标记
##   marker_jammer     灰色方箱 + 鞭状天线        ← 信号干扰器
##   marker_chaff      银白罐 + 顶部箔条板        ← 铝箔烟雾
##
## 所有尺寸都按真实投掷物体量写：罐体直径 33mm、总高约 95mm。

const COLORS := {
	"marker_smoke": Color(0.78, 0.62, 0.16),
	"marker_ir": Color(0.42, 0.12, 0.14),
	"marker_supply": Color(0.24, 0.52, 0.26),
	"marker_heli": Color(0.16, 0.30, 0.62),
	"marker_ir_recon": Color(0.46, 0.13, 0.14),
	"marker_jammer": Color(0.52, 0.54, 0.50),
	"marker_chaff": Color(0.78, 0.80, 0.83),
}

const LABELS := {
	"marker_smoke": "烟雾弹迫击炮标记",
	"marker_ir": "导弹标记",
	"marker_supply": "补给标记",
	"marker_heli": "直升机标记",
	"marker_ir_recon": "侦察标记（红外）",
	"marker_jammer": "信号干扰器",
	"marker_chaff": "铝箔烟雾",
}


static func is_marker(kind: String) -> bool:
	return COLORS.has(kind)


static func tint(kind: String) -> Color:
	return COLORS.get(kind, Color(0.5, 0.5, 0.5))


static func label(kind: String) -> String:
	return String(LABELS.get(kind, kind))


static func build(kind: String) -> Node3D:
	var root := Node3D.new()
	root.name = "MarkerBody"
	if not is_marker(kind):
		return root
	var body_color := tint(kind)
	var shell := _mat(body_color, 0.55, 0.4)
	var cap := _mat(body_color.darkened(0.35), 0.8, 0.3)

	match kind:
		"marker_supply", "marker_jammer":
			_build_square(root, shell, cap)
		_:
			_build_canister(root, shell, cap)

	match kind:
		"marker_ir":
			# 两片小天线翼：尾翼造型，说明它是靠抛物镜/雷达引导的。
			_fin(root, Vector3(-0.032, 0.0, 0.0), 18.0, cap)
			_fin(root, Vector3(0.032, 0.0, 0.0), -18.0, cap)
		"marker_ir_recon":
			# 顶上一片碟形天线：侦察弹的特征，和导弹弹的尾翼正相反。
			var dish := MeshInstance3D.new()
			var dish_mesh := CylinderMesh.new()
			dish_mesh.top_radius = 0.045
			dish_mesh.bottom_radius = 0.02
			dish_mesh.height = 0.012
			dish_mesh.radial_segments = 16
			dish_mesh.rings = 1
			dish_mesh.material = cap
			dish.mesh = dish_mesh
			dish.position = Vector3(0, 0.062, 0)
			root.add_child(dish)
		"marker_heli":
			# 白色 H 涂装：两块竖条 + 一块横条，直升机坪的记号。
			for offset: Vector3 in [Vector3(-0.016, 0, -0.034), Vector3(0.016, 0, -0.034)]:
				_box(root, offset + Vector3(0, 0.004, 0), Vector3(0.008, 0.004, 0.036),
					_mat(Color(0.92, 0.94, 0.96), 0.5, 0.5))
			_box(root, Vector3(0, 0.004, -0.034), Vector3(0.04, 0.004, 0.008),
				_mat(Color(0.92, 0.94, 0.96), 0.5, 0.5))
		"marker_jammer":
			# 顶上一根小鞭状天线：这是"机器"不是"烟"，剪影一眼能分。
			_box(root, Vector3(0.0, 0.115, 0.0), Vector3(0.006, 0.09, 0.006), cap)
		"marker_chaff":
			# 顶部三片细箔条：铝箔干扰弹的识别特征。
			for offset: Vector3 in [Vector3(-0.02, 0, 0), Vector3(0.0, 0, 0.008), Vector3(0.02, 0, 0)]:
				_box(root, offset + Vector3(0, 0.106, 0), Vector3(0.012, 0.004, 0.03),
					_mat(Color(0.88, 0.90, 0.93), 0.35, 0.7))
	return root


## 圆柱罐体：烟弹/红外弹/侦察弹共用外形，颜色区分。
static func _build_canister(root: Node3D, shell: Material, cap: Material) -> void:
	var can := MeshInstance3D.new()
	var cylinder := CylinderMesh.new()
	cylinder.top_radius = 0.033
	cylinder.bottom_radius = 0.033
	cylinder.height = 0.082
	cylinder.radial_segments = 12
	cylinder.rings = 1
	cylinder.material = shell
	can.mesh = cylinder
	can.position = Vector3(0, 0.041, 0)
	root.add_child(can)

	var head := MeshInstance3D.new()
	var head_mesh := CylinderMesh.new()
	head_mesh.top_radius = 0.028
	head_mesh.bottom_radius = 0.033
	head_mesh.height = 0.022
	head_mesh.radial_segments = 12
	head_mesh.rings = 1
	head_mesh.material = cap
	head.mesh = head_mesh
	head.position = Vector3(0, 0.093, 0)
	root.add_child(head)

	# 拉环：一枚小圆环挂在头盖上，投掷物该有的细节。
	var ring := MeshInstance3D.new()
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.008
	ring_mesh.outer_radius = 0.014
	ring_mesh.rings = 8
	ring_mesh.ring_segments = 6
	ring_mesh.material = cap
	ring.mesh = ring_mesh
	ring.position = Vector3(0.028, 0.104, 0)
	ring.rotation_degrees = Vector3(90, 0, 0)
	root.add_child(ring)


## 方形补给弹：比罐体大一圈的方盒，正反面一块深色涂装，一看就不是烟弹。
static func _build_square(root: Node3D, shell: Material, cap: Material) -> void:
	_box(root, Vector3(0, 0.045, 0), Vector3(0.085, 0.09, 0.085), shell)
	_box(root, Vector3(0, 0.095, 0), Vector3(0.07, 0.02, 0.07), cap)
	# 正面白十字：医疗/补给通用的识别色块。
	_box(root, Vector3(0, 0.045, -0.045), Vector3(0.05, 0.014, 0.004),
		_mat(Color(0.92, 0.94, 0.92), 0.5, 0.5))
	_box(root, Vector3(0, 0.045, -0.045), Vector3(0.014, 0.05, 0.004),
		_mat(Color(0.92, 0.94, 0.92), 0.5, 0.5))


static func _fin(root: Node3D, pos: Vector3, tilt_degrees: float, mat: Material) -> void:
	var fin := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.004, 0.034, 0.05)
	mesh.material = mat
	fin.mesh = mesh
	fin.position = pos + Vector3(0, 0.09, 0.028)
	fin.rotation_degrees = Vector3(0, 0, tilt_degrees)
	root.add_child(fin)


static func _box(root: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mesh.material = mat
	mi.mesh = mesh
	mi.position = pos
	root.add_child(mi)
	return mi


static func _mat(color: Color, roughness: float, metallic: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	return mat
