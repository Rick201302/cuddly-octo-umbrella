class_name GearHoldView
extends Node3D

## 第一人称"手上拿着的东西"。
##
## 现在只做防弹盾牌：一块带观察窗的板，举盾时挡在镜头前，耐久掉到分档后
## 观察窗上出现裂纹（三档，与 HUD/联机档位一致）。
## 其它道具占位：id 不是 ballistic_shield 时整块隐藏——留给后续接模型的地方，
## 只需要在 update_from() 里加一个分支，调用方不用改。

const PLATE_W := 0.58
const PLATE_H := 0.92
const PLATE_T := 0.045

## 盾牌在相机空间里的锚点：略偏左下、伸到镜头前 0.50 米。
## 更近 = 挡住的视线更多、看起来更"顶在脸前"，观察窗做成横条放上半部分才看得见前面。
const REST_POS := Vector3(-0.02, -0.16, -0.50)
## 举起时再往前一点，收起来往下沉出画面。
const RAISE_DROP := 0.55

var _shield: Node3D
var _glass: MeshInstance3D
var _cracks: Array[MeshInstance3D] = []
var _shown := false
var _stage := -1


func _ready() -> void:
	_build_shield()
	_shown = true
	set_gear_visible(false)


## 每帧由玩家调用。raise_ratio 是 EquipmentController.shield_raise()（0~1）。
## hidden_hands 由玩家自己处理（举盾时把手臂/枪藏掉），这里只管盾。
func update_from(equip_state: Dictionary, raise_ratio: float) -> void:
	var holding := String(equip_state.get("holding", ""))
	var shield_up := bool(equip_state.get("shield_up", false)) and holding == "ballistic_shield"
	if not shield_up:
		set_gear_visible(false)
		return
	set_gear_visible(true)
	var t := clampf(raise_ratio, 0.0, 1.0)
	position = REST_POS + Vector3(0.0, -RAISE_DROP * (1.0 - t), 0.0)
	rotation = Vector3(lerpf(-0.5, 0.0, t), 0.0, 0.0)
	_set_crack_stage(_crack_stage(equip_state))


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


func set_gear_visible(visible_now: bool) -> void:
	if visible_now == _shown:
		return
	_shown = visible_now
	visible = visible_now


## 是否正挡在镜头前（玩家用它决定要不要藏手/藏枪）。
func is_showing() -> bool:
	return _shown


# ================================================================ 模型

func _build_shield() -> void:
	_shield = Node3D.new()
	_shield.name = "Shield"
	add_child(_shield)
	# 观察窗：横向长条，开在板子上半部——盾挡在脸前，视线主要看窗口上沿以上和窗口本身。
	var win_w := 0.34
	var win_h := 0.16
	var win_top := PLATE_H * 0.5 - 0.08
	var win_center := win_top - win_h * 0.5
	var win_bottom := win_top - win_h
	var rail_w := (PLATE_W - win_w) * 0.5
	var metal := _mat(Color(0.16, 0.17, 0.19), 0.55)
	# 两侧竖板 + 上下两块板围出观察窗，比整块板加贴图更像"带窗的盾"。
	_box(Vector3(rail_w, PLATE_H, PLATE_T),
			Vector3(-(win_w * 0.5 + rail_w * 0.5), 0.0, 0.0), metal)
	_box(Vector3(rail_w, PLATE_H, PLATE_T),
			Vector3(win_w * 0.5 + rail_w * 0.5, 0.0, 0.0), metal)
	_box(Vector3(win_w, win_bottom - (-PLATE_H * 0.5), PLATE_T),
			Vector3(0.0, (win_bottom + (-PLATE_H * 0.5)) * 0.5, 0.0), metal)
	_box(Vector3(win_w, PLATE_H * 0.5 - win_top, PLATE_T),
			Vector3(0.0, (PLATE_H * 0.5 + win_top) * 0.5, 0.0), metal)
	# 窗框：一圈浅一档的窄条，暗色场景里也能看出这里有块玻璃。
	var trim := _mat(Color(0.34, 0.35, 0.37), 0.4)
	var t := 0.014
	for spec in [
		[Vector3(win_w + t * 2.0, t, PLATE_T + 0.004), Vector3(0.0, win_top, 0.0)],
		[Vector3(win_w + t * 2.0, t, PLATE_T + 0.004), Vector3(0.0, win_bottom, 0.0)],
		[Vector3(t, win_h, PLATE_T + 0.004),
				Vector3(-(win_w * 0.5 + t * 0.5), win_center, 0.0)],
		[Vector3(t, win_h, PLATE_T + 0.004),
				Vector3(win_w * 0.5 + t * 0.5, win_center, 0.0)],
	]:
		_box(spec[0], spec[1], trim)
	# 观察窗：一点淡淡的玻璃，透过去能看见前面。
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.55, 0.62, 0.68, 0.06)
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass_mat.roughness = 0.12
	glass_mat.metallic = 0.2
	glass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_glass = _box(Vector3(win_w, win_h, 0.008), Vector3(0.0, win_center, 0.001), glass_mat)
	# 裂纹：两条斜线 + 一条横线，档位越高露得越多。
	var crack_mat := StandardMaterial3D.new()
	crack_mat.albedo_color = Color(0.86, 0.88, 0.9, 0.85)
	crack_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	crack_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	for spec in [
		[Vector3(0.004, win_h * 0.85, 0.006), Vector3(-win_w * 0.28, win_center + win_h * 0.18, 0.012), 0.5],
		[Vector3(0.004, win_h * 0.62, 0.006), Vector3(win_w * 0.30, win_center - win_h * 0.12, 0.012), -0.7],
		[Vector3(win_w * 0.55, 0.004, 0.006), Vector3(0.0, win_center + win_h * 0.32, 0.012), 0.0],
		[Vector3(0.004, win_h * 0.48, 0.006), Vector3(win_w * 0.16, win_center - win_h * 0.30, 0.012), 1.1],
	]:
		var line := _box(spec[0], spec[1], crack_mat)
		line.rotation.z = float(spec[2])
		line.visible = false
		_cracks.append(line)


func _box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mesh_inst := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh_inst.mesh = box
	mesh_inst.material_override = mat
	mesh_inst.position = pos
	_shield.add_child(mesh_inst)
	return mesh_inst


func _mat(color: Color, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = 0.35
	return mat
