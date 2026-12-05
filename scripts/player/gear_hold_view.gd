class_name GearHoldView
extends Node3D

## 第一人称"手上拿着的东西"。
##
## 防弹盾牌：一块带观察窗的板，举盾时挡在镜头前，耐久掉到分档后观察窗上出现裂纹。
## 激光测距仪：机身 + 目镜屏（屏面是 RangefinderScope 的 SubViewport 贴图），
## 拿起时垂在右下，按住右键抬起贴到眼前，屏里就是放大的画中画。
##
## 所有网格都放在 VIEWMODEL_LAYER(1<<2)：测距仪自己的 SubViewport 相机会剔除这一层，
## 否则机身和屏面会被"拍到画面里"叠成无限套娃。

const VIEWMODEL_LAYER_BIT := 2

const PLATE_W := 0.70
const PLATE_H := 1.02
const PLATE_T := 0.045
const WIN_W := 0.40
const WIN_H := 0.17
const WIN_CENTER_Y := 0.05

## 盾牌在相机空间里的锚点：略偏左下、伸到镜头前 0.34 米——几乎贴在模型上，
## 只留观察窗当视线。收起时往下沉出画面。
const REST_POS := Vector3(-0.01, -0.20, -0.34)
const RAISE_DROP := 0.60

## 测距仪：收起时垂在右下，举起时屏面正对镜头。
const RF_REST_POS := Vector3(0.19, -0.26, -0.42)
const RF_REST_ROT := Vector3(-0.25, -0.30, 0.12)
## 抬起后机身略低于视线中心：目镜屏在视野里占中间一块，四周还能看见前面。
const RF_ADS_POS := Vector3(0.0, -0.04, -0.26)
## 目镜屏：尺寸与它在模型里的局部位置。外部模型按这两个值做屏面即可。
const RF_SCREEN_SIZE := Vector2(0.15, 0.1125)
const RF_SCREEN_POS := Vector3(0.0, 0.0, -0.03)

## 断线钳：收在右下方，钳头朝左上。
const BC_REST_POS := Vector3(0.20, -0.19, -0.50)
## 侧着摆：钳头朝左上、两根手柄垂在右下，屏幕上能同时看见头和把。
const BC_REST_ROT := Vector3(0.20, 0.55, -0.35)
## 钳头开合角度（弧度）。
const BC_BITE_OPEN := 0.16
const BC_BITE_IDLE := 0.04

var _shield: Node3D
var _glass: MeshInstance3D
var _cracks: Array[MeshInstance3D] = []
var _shield_shown := false
var _stage := -1

var _rf: Node3D
var _rf_screen: MeshInstance3D

var _cutter: Node3D
var _cutter_jaw: Node3D


func _ready() -> void:
	_build_shield()
	_build_rangefinder()
	_build_bolt_cutter()
	set_gear_visible(false)
	_rf.visible = false
	_cutter.visible = false


## 每帧由玩家调用。raise_ratio 是 EquipmentController.shield_raise()（0~1）。
## ads 表示测距仪是否正按右键抬起。
func update_from(equip_state: Dictionary, raise_ratio: float, ads := false) -> void:
	var holding := String(equip_state.get("holding", ""))
	_update_shield(equip_state, raise_ratio, holding)
	_update_rangefinder(holding, ads)
	_update_bolt_cutter(holding, bool(equip_state.get("cutting", false)))


func _update_shield(state: Dictionary, raise_ratio: float, holding: String) -> void:
	var shield_up := bool(state.get("shield_up", false)) and holding == "ballistic_shield"
	if not shield_up:
		_set_shield_shown(false)
		return
	_set_shield_shown(true)
	# 抬手动画只动盾牌自己：根节点的变换要留给测距仪等其它手持物。
	var t := clampf(raise_ratio, 0.0, 1.0)
	_shield.position = REST_POS + Vector3(0.0, -RAISE_DROP * (1.0 - t), 0.0)
	_shield.rotation = Vector3(lerpf(-0.5, 0.0, t), 0.0, 0.0)
	_set_crack_stage(_crack_stage(state))


func _update_rangefinder(holding: String, ads: bool) -> void:
	var shown := holding == "laser_rangefinder"
	if _rf.visible != shown:
		_rf.visible = shown
		_refresh_visible()
	if not shown:
		return
	var target_pos := RF_ADS_POS if ads else RF_REST_POS
	var target_rot := Vector3.ZERO if ads else RF_REST_ROT
	# 抬起/放下用固定比例的插值，切枪和收放都不跳帧。
	var k := clampf(get_process_delta_time() * 14.0, 0.0, 1.0)
	_rf.position = _rf.position.lerp(target_pos, k)
	_rf.rotation = _rf.rotation.lerp(target_rot, k)
	# 屏面只在抬起时接画面：垂着的时候通电反而会漏光。
	_rf_screen.visible = ads


func set_rangefinder_feed(tex: Texture2D) -> void:
	if _rf_screen == null or tex == null:
		return
	var mat := _rf_screen.material_override as StandardMaterial3D
	if mat != null and mat.albedo_texture != tex:
		mat.albedo_texture = tex


# ================================================================ 测距仪模型接口

## 给做模型的人看的接口：想换掉这个临时模型，构造好自己的模型后调
## set_rangefinder_model(root, screen)，画面接线的其余部分不用动。
##
## 约定（照着做就不会错位、也不会出现"屏里拍到机身自己"）：
## 1. root 挂在相机下（本节点就是相机子节点），本地 +Z 朝镜头，机身往 -Z 方向长。
## 2. screen 是贴在 root 上、面向镜头的 MeshInstance3D，网格尺寸 RF_SCREEN_SIZE，
##    局部位置 RF_SCREEN_POS；材质务必 SHADING_MODE_UNSHADED，albedo_color 留白
##    （albedo_color 会和贴图相乘，涂黑就是一块黑板）。
## 3. root 里所有可见网格的 layers 必须是 1 << VIEWMODEL_LAYER_BIT，
##    否则画中画相机拍到机身，屏里会套娃。
## 4. 屏面贴图由 set_rangefinder_feed() 注入，模型侧不需要自己建 SubViewport/相机。
## 5. 收起/抬起只改 root 的 position/rotation（RF_REST_POS / RF_REST_ROT / RF_ADS_POS），
##    屏面在本地的相对位置不要改，否则换弹/收放动画会漂。
func set_rangefinder_model(root: Node3D, screen: MeshInstance3D) -> void:
	if root == null or screen == null:
		return
	if _rf != null and is_instance_valid(_rf):
		_rf.queue_free()
	_rf = root
	_rf.name = "Rangefinder"
	_rf.position = RF_REST_POS
	_rf.rotation = RF_REST_ROT
	_rf_screen = screen
	add_child(_rf)
	# 屏面跟着模型走，抬起时才亮。
	_rf_screen.visible = false


func rangefinder_model() -> Node3D:
	return _rf


func rangefinder_screen() -> MeshInstance3D:
	return _rf_screen


## 屏面贴图的目标网格：外部模型照着这个尺寸做屏面就能用。
static func rangefinder_screen_size() -> Vector2:
	return RF_SCREEN_SIZE


static func rangefinder_screen_offset() -> Vector3:
	return RF_SCREEN_POS


# ================================================================ 断线钳

## 收起时抱在右下方，剪的时候钳头小幅咬合——只是"手里真有东西"的程度，
## 不追求结构正确。
func _update_bolt_cutter(holding: String, cutting: bool) -> void:
	var shown := holding == "bolt_cutter"
	if _cutter.visible != shown:
		_cutter.visible = shown
		_refresh_visible()
	if not shown:
		return
	var k := clampf(get_process_delta_time() * 14.0, 0.0, 1.0)
	_cutter.position = _cutter.position.lerp(BC_REST_POS, k)
	_cutter.rotation = _cutter.rotation.lerp(BC_REST_ROT, k)
	# 咬合角度：没剪时微张，剪的时候开合，玩家一眼知道在施力。
	var target := BC_BITE_OPEN if cutting else BC_BITE_IDLE
	_cutter_jaw.rotation.x = lerpf(_cutter_jaw.rotation.x, target, k)


func _crack_stage(state: Dictionary) -> int:
	var max_dur := maxf(1.0, float(GearDefs.def("ballistic_shield").get("durability", 900.0)))
	var dur := float(state.get("shield_durability", max_dur))
	if bool(state.get("shield_cracked", false)) or dur <= max_dur * 0.33:
		return 2
	if dur <= max_dur * 0.66:
		return 1
	return 0


func _set_crack_stage(stage: int) -> void:
	if stage == _stage:
		return
	_stage = stage
	for i in _cracks.size():
		_cracks[i].visible = i < stage * 2


func _set_shield_shown(shown: bool) -> void:
	_shield.visible = shown
	if shown == _shield_shown:
		return
	_shield_shown = shown
	_refresh_visible()


func set_gear_visible(visible_now: bool) -> void:
	_shield.visible = visible_now
	_shield_shown = visible_now
	_refresh_visible()


## 三件手持物共用这个根节点：任何一件露出来就要可见。
func _refresh_visible() -> void:
	visible = _shield_shown \
			or (_rf != null and _rf.visible) \
			or (_cutter != null and _cutter.visible)


## 是否正挡在镜头前（玩家用它决定要不要藏手/藏枪）。
func is_showing() -> bool:
	return _shield_shown or _rf.visible or _cutter.visible


# ================================================================ 盾牌模型

func _build_shield() -> void:
	_shield = Node3D.new()
	_shield.name = "Shield"
	add_child(_shield)
	# 观察窗：横向长条，略高于板中心——视线从窗口穿过去看前面。
	var win_top := WIN_CENTER_Y + WIN_H * 0.5
	var win_bottom := WIN_CENTER_Y - WIN_H * 0.5
	var win_center := WIN_CENTER_Y
	var rail_w := (PLATE_W - WIN_W) * 0.5
	var metal := _mat(Color(0.16, 0.17, 0.19), 0.55)
	# 两侧竖板 + 上下两块板围出观察窗，比整块板加贴图更像"带窗的盾"。
	_box(_shield, Vector3(rail_w, PLATE_H, PLATE_T),
			Vector3(-(WIN_W * 0.5 + rail_w * 0.5), 0.0, 0.0), metal)
	_box(_shield, Vector3(rail_w, PLATE_H, PLATE_T),
			Vector3(WIN_W * 0.5 + rail_w * 0.5, 0.0, 0.0), metal)
	_box(_shield, Vector3(WIN_W, win_bottom - (-PLATE_H * 0.5), PLATE_T),
			Vector3(0.0, (win_bottom + (-PLATE_H * 0.5)) * 0.5, 0.0), metal)
	_box(_shield, Vector3(WIN_W, PLATE_H * 0.5 - win_top, PLATE_T),
			Vector3(0.0, (PLATE_H * 0.5 + win_top) * 0.5, 0.0), metal)
	# 窗框：一圈浅一档的窄条，暗色场景里也能看出这里有块玻璃。
	var trim := _mat(Color(0.34, 0.35, 0.37), 0.4)
	var t := 0.014
	for spec in [
		[Vector3(WIN_W + t * 2.0, t, PLATE_T + 0.004), Vector3(0.0, win_top, 0.0)],
		[Vector3(WIN_W + t * 2.0, t, PLATE_T + 0.004), Vector3(0.0, win_bottom, 0.0)],
		[Vector3(t, WIN_H, PLATE_T + 0.004),
				Vector3(-(WIN_W * 0.5 + t * 0.5), win_center, 0.0)],
		[Vector3(t, WIN_H, PLATE_T + 0.004),
				Vector3(WIN_W * 0.5 + t * 0.5, win_center, 0.0)],
	]:
		_box(_shield, spec[0], spec[1], trim)
	# 观察窗：一点淡淡的玻璃，透过去能看见前面。
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.55, 0.62, 0.68, 0.06)
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass_mat.roughness = 0.12
	glass_mat.metallic = 0.2
	glass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glass = _box(_shield, Vector3(WIN_W, WIN_H, 0.008), Vector3(0.0, win_center, 0.001), glass_mat)
	# 裂纹：两条斜线 + 一条横线，档位越高露得越多。
	var crack_mat := StandardMaterial3D.new()
	crack_mat.albedo_color = Color(0.86, 0.88, 0.9, 0.85)
	crack_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	crack_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for spec in [
		[Vector3(0.004, WIN_H * 0.85, 0.006), Vector3(-WIN_W * 0.28, win_center + WIN_H * 0.18, 0.012), 0.5],
		[Vector3(0.004, WIN_H * 0.62, 0.006), Vector3(WIN_W * 0.30, win_center - WIN_H * 0.12, 0.012), -0.7],
		[Vector3(WIN_W * 0.55, 0.004, 0.006), Vector3(0.0, win_center + WIN_H * 0.32, 0.012), 0.0],
		[Vector3(0.004, WIN_H * 0.48, 0.006), Vector3(WIN_W * 0.16, win_center - WIN_H * 0.30, 0.012), 1.1],
	]:
		var line := _box(_shield, spec[0], spec[1], crack_mat)
		line.rotation.z = float(spec[2])
		line.visible = false
		_cracks.append(line)


# ================================================================ 测距仪模型

## 机身是个带手柄的盒子，目镜屏装在靠近镜头的那一面，四周一圈橡胶目镜罩；
## 机身在屏后面、屏与镜头之间没有遮挡，屏面尺寸决定画中画在视野里的大小
## （0.13 x 0.10，离镜头 0.31 米）。
func _build_rangefinder() -> void:
	_rf = Node3D.new()
	_rf.name = "Rangefinder"
	_rf.position = RF_REST_POS
	_rf.rotation = RF_REST_ROT
	add_child(_rf)
	var shell := _mat(Color(0.13, 0.14, 0.15), 0.62)
	var rubber := _mat(Color(0.07, 0.07, 0.08), 0.9)
	# 机身在屏后面：靠近镜头的一侧（-Z 侧是机身远端，+Z 侧朝眼睛）。
	_box(_rf, Vector3(0.20, 0.15, 0.16), Vector3(0.0, 0.0, -0.13), shell)
	# 远端的激光窗与物镜小筒，侧看能认出是测距仪而不是手机。
	_box(_rf, Vector3(0.05, 0.05, 0.02), Vector3(-0.05, 0.02, -0.215), _mat(Color(0.05, 0.05, 0.06), 0.3))
	_box(_rf, Vector3(0.04, 0.04, 0.02), Vector3(0.05, 0.02, -0.215), _mat(Color(0.05, 0.05, 0.06), 0.3))
	# 手柄：右手握着机身下缘。
	_box(_rf, Vector3(0.07, 0.13, 0.09), Vector3(-0.055, -0.13, -0.12), rubber)
	# 目镜橡胶罩：一圈厚边围住屏面，全部落在屏的同一平面上，不挡画面。
	_box(_rf, Vector3(0.19, 0.018, 0.05), Vector3(0.0, 0.074, -0.035), rubber)
	_box(_rf, Vector3(0.19, 0.018, 0.05), Vector3(0.0, -0.074, -0.035), rubber)
	_box(_rf, Vector3(0.018, 0.15, 0.05), Vector3(-0.084, 0.0, -0.035), rubber)
	_box(_rf, Vector3(0.018, 0.15, 0.05), Vector3(0.084, 0.0, -0.035), rubber)

	_rf_screen = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = RF_SCREEN_SIZE
	_rf_screen.mesh = quad
	_rf_screen.position = RF_SCREEN_POS
	_rf_screen.layers = 1 << VIEWMODEL_LAYER_BIT
	var screen_mat := StandardMaterial3D.new()
	screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	# albedo_color 会和贴图相乘：留白才会照原样显示画面，涂黑就是一块黑板。
	# SubViewport 的画面在主相机里会再走一次色调映射，偏暗，这里补一点亮度。
	screen_mat.albedo_color = Color(1.45, 1.45, 1.45, 1.0)
	screen_mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR
	_rf_screen.material_override = screen_mat
	_rf.add_child(_rf_screen)


func _build_bolt_cutter() -> void:
	_cutter = Node3D.new()
	_cutter.name = "BoltCutter"
	_cutter.position = BC_REST_POS
	_cutter.rotation = BC_REST_ROT
	add_child(_cutter)
	var steel := _mat(Color(0.22, 0.23, 0.25), 0.45)
	var rubber := _mat(Color(0.09, 0.09, 0.10), 0.9)
	var accent := _mat(Color(0.55, 0.16, 0.13), 0.5)
	# 两根手柄从铰点往下岔开，末端套红胶。
	for side in [-1.0, 1.0]:
		var handle := _box(_cutter, Vector3(0.032, 0.30, 0.032),
				Vector3(0.028 * side, -0.16, 0.0), steel)
		handle.rotation.z = -0.10 * side
		var grip := _box(_cutter, Vector3(0.040, 0.10, 0.040),
				Vector3(0.055 * side, -0.28, 0.0), accent)
		grip.rotation.z = -0.10 * side
	# 铰点与钳头。
	_box(_cutter, Vector3(0.075, 0.05, 0.045), Vector3(0.0, -0.01, 0.0), rubber)
	_cutter_jaw = Node3D.new()
	_cutter_jaw.name = "Jaw"
	_cutter_jaw.position = Vector3(0.0, 0.01, 0.0)
	_cutter_jaw.rotation.x = BC_BITE_IDLE
	_cutter.add_child(_cutter_jaw)
	# 上下两片钳刃往 -Z 伸出，前端收窄成剪口，刃口之间留一道缝。
	_box(_cutter_jaw, Vector3(0.055, 0.020, 0.15), Vector3(0.0, 0.022, -0.075), steel)
	_box(_cutter_jaw, Vector3(0.055, 0.020, 0.15), Vector3(0.0, -0.022, -0.075), steel)
	_box(_cutter_jaw, Vector3(0.030, 0.024, 0.05), Vector3(0.0, 0.036, -0.135), rubber)
	_box(_cutter_jaw, Vector3(0.030, 0.024, 0.05), Vector3(0.0, -0.036, -0.135), rubber)


func _box(parent: Node3D, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	mesh_inst.material_override = mat
	mesh_inst.position = pos
	# 与枪模同层：测距仪的画中画相机剔除这一层，机身不会被拍进屏里。
	mesh_inst.layers = 1 << VIEWMODEL_LAYER_BIT
	parent.add_child(mesh_inst)
	return mesh_inst


func _mat(color: Color, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = 0.35
	return mat
