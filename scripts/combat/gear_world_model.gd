class_name GearWorldModel
extends RefCounted

## 掉在地上的道具 / 部署物模型。
##
## 部署物不另建一套外形：直接借 DeployedObject 子类的 `_build_visual()`，
## 保证"地上看到的样子"和真正放下去的样子完全一致。
## 手持道具本来没有世界模型（只有第一人称），这里补三个简单外形。
## DroppedItem / 空投箱都用这一个入口，别在别处再写一份。

const PLATE_W := 0.5
const PLATE_H := 0.78
const PLATE_T := 0.045


static func build(def_id: String) -> Node3D:
	if GearDefs.is_deployable(def_id):
		var vis := _deployable_visual(def_id)
		if vis != null:
			return vis
	match def_id:
		"ballistic_shield":
			return _shield()
		"bolt_cutter":
			return _cutter()
		"laser_rangefinder":
			return _rangefinder()
	return _crate()


## 借部署物的建模函数：临时实例不进场景树，建完立刻释放，
## 免得一个纯展示模型把 DeployField 的放置计数也带脏。
static func _deployable_visual(def_id: String) -> Node3D:
	var holder: Node = null
	match def_id:
		"ap_mine":
			holder = DeployedMine.new()
		"wire_obstacle":
			holder = DeployedWire.new()
		"security_camera":
			holder = DeployedCamera.new()
	if holder == null:
		return null
	var vis: Variant = holder.call("_build_visual")
	holder.free()
	if vis is Node3D:
		return vis as Node3D
	return null


## 防弹盾牌：一块竖着的板 + 观察窗框。立在地上时底边贴地。
static func _shield() -> Node3D:
	var root := Node3D.new()
	var plate := MeshInstance3D.new()
	var plate_mesh := BoxMesh.new()
	plate_mesh.size = Vector3(PLATE_W, PLATE_H, PLATE_T)
	plate.mesh = plate_mesh
	plate.material_override = _mat(Color(0.16, 0.17, 0.19), 0.8)
	plate.position.y = PLATE_H * 0.5
	root.add_child(plate)

	var win_w := 0.24
	var win_h := 0.44
	var win_center := 0.13
	var rail := PLATE_W * 0.5 - win_w * 0.5
	for sign in [-1.0, 1.0]:
		var rail_mesh := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(0.02, win_h, PLATE_T * 1.2)
		rail_mesh.mesh = box
		rail_mesh.material_override = _mat(Color(0.34, 0.35, 0.37), 0.7)
		rail_mesh.position = Vector3(
			float(sign) * (win_w * 0.5 + 0.01), PLATE_H * 0.5 + win_center, 0)
		root.add_child(rail_mesh)
	for edge in [-1.0, 1.0]:
		var bar := MeshInstance3D.new()
		var bar_mesh := BoxMesh.new()
		bar_mesh.size = Vector3(win_w + 0.04, 0.02, PLATE_T * 1.2)
		bar.mesh = bar_mesh
		bar.material_override = _mat(Color(0.34, 0.35, 0.37), 0.7)
		bar.position = Vector3(0, PLATE_H * 0.5 + win_center + float(edge) * win_h * 0.5, 0)
		root.add_child(bar)
	# 观察窗玻璃：很淡，不至于把里面的东西挡住。
	var glass := MeshInstance3D.new()
	var glass_mesh := BoxMesh.new()
	glass_mesh.size = Vector3(win_w, win_h, 0.008)
	glass.mesh = glass_mesh
	glass.material_override = _mat(Color(0.55, 0.62, 0.66, 0.16), 0.1)
	glass.position = Vector3(0, PLATE_H * 0.5 + win_center, 0)
	root.add_child(glass)

	# 立不稳的盾靠这一点点倾斜看着才像被随手放下，不是摆拍。
	root.rotation.z = deg_to_rad(6.0)
	return root


## 断线钳：两根手柄 + 一对剪头，横躺在地上。
static func _cutter() -> Node3D:
	var root := Node3D.new()
	root.rotation.z = PI * 0.5
	root.position.y = 0.03
	var metal := _mat(Color(0.30, 0.31, 0.33), 0.45, 0.6)
	for sign in [-1.0, 1.0]:
		var arm := MeshInstance3D.new()
		var arm_mesh := BoxMesh.new()
		arm_mesh.size = Vector3(0.05, 0.42, 0.03)
		arm.mesh = arm_mesh
		arm.material_override = metal
		arm.position = Vector3(float(sign) * 0.06, -0.12, 0)
		arm.rotation.z = deg_to_rad(14.0) * float(sign)
		root.add_child(arm)
		var jaw := MeshInstance3D.new()
		var jaw_mesh := BoxMesh.new()
		jaw_mesh.size = Vector3(0.06, 0.3, 0.035)
		jaw.mesh = jaw_mesh
		jaw.material_override = metal
		jaw.position = Vector3(float(sign) * 0.12, 0.24, 0)
		jaw.rotation.z = deg_to_rad(-22.0) * float(sign)
		root.add_child(jaw)
	var hinge := MeshInstance3D.new()
	var hinge_mesh := CylinderMesh.new()
	hinge_mesh.top_radius = 0.035
	hinge_mesh.bottom_radius = 0.035
	hinge_mesh.height = 0.07
	hinge.mesh = hinge_mesh
	hinge.material_override = _mat(Color(0.42, 0.42, 0.40), 0.5, 0.7)
	hinge.rotation.y = PI * 0.5
	root.add_child(hinge)
	return root


## 激光测距仪：地上的那台也要看得出是测距仪 —— 厚壳机身 + 大物镜 +
## 激光发射窗 + 顶部按键 + 背带环。尺寸比原来的小方盒大一圈
## （机身 0.22×0.13×0.08，原 0.16×0.10×0.06）。
static func _rangefinder() -> Node3D:
	var root := Node3D.new()
	var shell := _mat(Color(0.13, 0.14, 0.15), 0.62)
	var panel := _mat(Color(0.21, 0.22, 0.24), 0.48)
	var rubber := _mat(Color(0.07, 0.07, 0.08), 0.9)
	var amber := _mat(Color(0.40, 0.28, 0.09), 0.50)
	var body_size := Vector3(0.22, 0.13, 0.08)
	var body := MeshInstance3D.new()
	var body_mesh := BoxMesh.new()
	body_mesh.size = body_size
	body.mesh = body_mesh
	body.material_override = shell
	body.position.y = body_size.y * 0.5
	root.add_child(body)
	# 两侧包胶 + 顶脊
	for sign in [-1.0, 1.0]:
		var side := MeshInstance3D.new()
		var side_mesh := BoxMesh.new()
		side_mesh.size = Vector3(0.012, 0.10, 0.062)
		side.mesh = side_mesh
		side.material_override = rubber
		side.position = Vector3(float(sign) * (body_size.x * 0.5), body_size.y * 0.5, 0.0)
		root.add_child(side)
	var spine := MeshInstance3D.new()
	var spine_mesh := BoxMesh.new()
	spine_mesh.size = Vector3(0.10, 0.010, 0.062)
	spine.mesh = spine_mesh
	spine.material_override = panel
	spine.position = Vector3(0.0, body_size.y, 0.0)
	root.add_child(spine)
	# 前端：大物镜 + 激光发射窗
	var lens := MeshInstance3D.new()
	var lens_mesh := CylinderMesh.new()
	lens_mesh.top_radius = 0.034
	lens_mesh.bottom_radius = 0.034
	lens_mesh.height = 0.026
	lens_mesh.radial_segments = 16
	lens.mesh = lens_mesh
	lens.material_override = _mat(Color(0.16, 0.34, 0.48, 0.72), 0.10, 0.25)
	lens.rotation.x = PI * 0.5
	lens.position = Vector3(-0.055, body_size.y * 0.55, -body_size.z * 0.5 - 0.008)
	root.add_child(lens)
	var emitter := MeshInstance3D.new()
	var emitter_mesh := CylinderMesh.new()
	emitter_mesh.top_radius = 0.010
	emitter_mesh.bottom_radius = 0.010
	emitter_mesh.height = 0.010
	emitter_mesh.radial_segments = 12
	emitter.mesh = emitter_mesh
	emitter.material_override = _mat(Color(0.30, 0.04, 0.04), 0.4)
	emitter.rotation.x = PI * 0.5
	emitter.position = Vector3(0.055, body_size.y * 0.55, -body_size.z * 0.5 - 0.004)
	root.add_child(emitter)
	# 顶部按键 + 背带环
	for i in 2:
		var button := MeshInstance3D.new()
		var button_mesh := BoxMesh.new()
		button_mesh.size = Vector3(0.026, 0.010, 0.018)
		button.mesh = button_mesh
		button.material_override = amber
		button.position = Vector3(-0.03 + 0.06 * float(i), body_size.y + 0.005, 0.012)
		root.add_child(button)
	var lug := MeshInstance3D.new()
	var lug_mesh := TorusMesh.new()
	lug_mesh.inner_radius = 0.008
	lug_mesh.outer_radius = 0.013
	lug_mesh.rings = 8
	lug_mesh.ring_segments = 6
	lug.mesh = lug_mesh
	lug.material_override = panel
	lug.position = Vector3(0.085, body_size.y * 0.5, 0.045)
	root.add_child(lug)
	return root


static func _crate() -> Node3D:
	var root := Node3D.new()
	var box := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.22, 0.16, 0.22)
	box.mesh = mesh
	box.material_override = _mat(Color(0.34, 0.35, 0.33), 0.85)
	box.position.y = 0.08
	root.add_child(box)
	return root


static func _mat(color: Color, roughness: float, metallic := 0.0) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	if color.a < 1.0:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	return mat
