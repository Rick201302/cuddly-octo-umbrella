extends Node3D

## 生涯基地：一间小办公室，一台 RAVEN 终端。所有功能都在这台电脑上（画中画）。
## 场景只服务生涯模式：大厅「生涯」页点出发进这里，MAIL 接下合同才切 main.tscn。

const TerminalPropScript := preload("res://scripts/game/terminal_prop.gd")
const RavenDesktopScript := preload("res://scripts/ui/terminal/terminal_desktop.gd")
const RavenMonitorScript := preload("res://scripts/ui/terminal/raven_monitor.gd")
const BaseArmoryScript := preload("res://scripts/ui/base_armory.gd")
const MedicalCarePanelScript := preload("res://scripts/ui/medical_care_panel.gd")
const PauseMenuScript := preload("res://scripts/ui/pause_menu.gd")

## 房间视觉全部来自 Blender：tools/blender/gen_base_room.py 生成，碰撞仍在本文件。
const ROOM_MODEL := "res://assets/maps/models/base_room.glb"

## 扩大初始房间：原来 8×6 太挤，终端前转身都蹭墙；12×9 给足走位与家具摆放空间。
const ROOM := Vector2(12.0, 9.0)
const WALL_H := 3.2
const SPAWN := Vector3(0.0, 0.0, 3.4)

## 坐下位置：椅子坐垫中心 z=-0.55，人往前挪 0.05 贴近桌面，眼睛往 -Z 看显示器。
## 玩家原点在脚下，站姿眼高 1.6；坐着时把眼高降到 1.29（屏幕中心），
## 同时把 FOV 收到 48°：脸基本贴到屏幕上，屏幕画面正好铺满视野，鼠标点哪都是那一点。
const SEAT_POS := Vector3(0.0, 0.0, -0.50)
const SEAT_EYE := 1.44
const SEAT_FOV := 56.0

## 军火库立柜位置：贴着左墙，正面朝 +X。
const ARMORY_POS := Vector3(-5.70, 0.0, -2.6)
const MEDICAL_POS := Vector3(5.70, 0.0, -2.6)
const MEDICAL_REACH := 2.4
const ARMORY_REACH := 2.4

var player: Node3D
var desktop: Node
var armory: Node
var medical: Node
var _medical_hint: Label3D
var pause_menu: Node
var _armory_hint: Label3D
var _seated := false
var _stand_pos := Vector3.ZERO
var _stand_rot := 0.0
var _stand_head_y := 1.6
var _stand_pitch := 0.0


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_build_environment()
	_spawn_room_model()
	_build_room()
	_build_furniture()

	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.global_position = SPAWN
	player.rotation.y = 0.0
	# 基地里不背枪：枪模挂在相机下，站着不动也会怼在视野正中。
	var weapon_node := player.get("weapon") as Node3D
	if weapon_node != null:
		weapon_node.visible = false
	# 收枪不只是藏模型：基地里左键只用来点界面，不能真打出子弹。
	player.set("weapons_locked", true)

	desktop = RavenDesktopScript.new()
	desktop.name = "RavenDesktop"
	add_child(desktop)
	desktop.setup(player)
	# 按 F 打开终端就坐进椅子，退出终端站回原处。
	desktop.connect("opened", _on_desktop_opened)
	desktop.connect("closed", _on_desktop_closed)

	var prop: Node3D = TerminalPropScript.new()
	prop.name = "RavenTerminal"
	prop.call("setup", "RAVEN 终端", "[F] 使用 · 终端")
	add_child(prop)
	prop.global_position = Vector3(0.0, 0.0, -1.6)
	prop.call("bind", player, desktop)

	# 真屏幕与 GLB 桌子接管：机柜自带的假显示器、代码桌子全部藏掉。
	prop.call("hide_own_display")
	prop.call("hide_builtin_models")
	var monitor: Node3D = RavenMonitorScript.new()
	monitor.name = "RavenMonitor"
	add_child(monitor)
	monitor.global_position = prop.global_position + Vector3(0.0, 1.44, -0.06)
	monitor.call("face", player.global_position + Vector3(0.0, 1.44, 0.0))
	monitor.call("bind_desktop", desktop)

	# 带伤回基地：撤离时没处理的黑肢/骨折，从走进基地这一秒就带着。
	GameState.career_apply_injuries(player)

	_build_armory()
	_build_medical()

	# ESC 不再直接退大厅：和局内同一套暂停菜单（继续 / 存档 / 设置 / 回主菜单 / 退出）。
	pause_menu = PauseMenuScript.new()
	pause_menu.name = "PauseMenu"
	add_child(pause_menu)
	pause_menu.set("open_guard", Callable(self, "_pause_allowed"))


## ESC 什么时候能弹菜单：终端和军火库打开时，ESC 归它们关窗。
func _pause_allowed() -> bool:
	if desktop != null and is_instance_valid(desktop) and bool(desktop.call("is_open")):
		return false
	if armory != null and is_instance_valid(armory) and bool(armory.call("is_open")):
		return false
	if medical != null and is_instance_valid(medical) and bool(medical.call("is_open")):
		return false
	return true


## 军火库：左墙立柜 + 靠近提示，按 F 打开配装面板（隐藏枪后这里就是唯一的装备入口）。
func _build_armory() -> void:
	armory = BaseArmoryScript.new()
	armory.name = "BaseArmory"
	add_child(armory)
	armory.set("_player", player)

	var base := ARMORY_POS
	# 柜体外观在 base_room.glb 里，这里只保留外框碰撞，玩家不能穿过去。
	_collider(base + Vector3(-0.22, 1.05, 0.0), Vector3(0.10, 2.10, 2.20))
	_collider(base + Vector3(0.0, 2.07, 0.0), Vector3(0.55, 0.06, 2.20))
	_collider(base + Vector3(0.0, 0.03, 0.0), Vector3(0.55, 0.06, 2.20))
	_collider(base + Vector3(0.0, 1.05, -1.10), Vector3(0.55, 2.10, 0.08))
	_collider(base + Vector3(0.0, 1.05, 1.10), Vector3(0.55, 2.10, 0.08))

	_armory_hint = Label3D.new()
	_armory_hint.text = "[F] 配装 · 军火库"
	_armory_hint.font_size = 40
	_armory_hint.pixel_size = 0.004
	_armory_hint.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_armory_hint.outline_size = 8
	_armory_hint.modulate = Color(0.45, 1.0, 0.55)
	_armory_hint.position = Vector3(base.x + 0.5, 2.35, base.z)
	_armory_hint.visible = false
	add_child(_armory_hint)


## 医疗室：右墙的药柜 + 红十字灯条，靠近按 F 打开治疗面板。
func _build_medical() -> void:
	medical = MedicalCarePanelScript.new()
	medical.name = "BaseMedical"
	add_child(medical)
	medical.call("setup", player)

	var base := MEDICAL_POS
	_collider(base + Vector3(0.22, 1.05, 0.0), Vector3(0.10, 2.10, 1.60))
	_collider(base + Vector3(0.0, 2.07, 0.0), Vector3(0.55, 0.06, 1.60))
	_collider(base + Vector3(0.0, 0.03, 0.0), Vector3(0.55, 0.06, 1.60))
	_collider(base + Vector3(0.0, 1.05, -0.78), Vector3(0.55, 2.10, 0.08))
	_collider(base + Vector3(0.0, 1.05, 0.78), Vector3(0.55, 2.10, 0.08))

	_medical_hint = Label3D.new()
	_medical_hint.text = "[F] 治疗 · 医疗室"
	_medical_hint.font_size = 40
	_medical_hint.pixel_size = 0.004
	_medical_hint.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_medical_hint.outline_size = 8
	_medical_hint.modulate = Color(0.92, 0.95, 1.0)
	_medical_hint.position = Vector3(base.x - 0.5, 2.35, base.z)
	_medical_hint.visible = false
	add_child(_medical_hint)

func _process(_delta: float) -> void:
	if _armory_hint == null or not is_instance_valid(player):
		return
	if armory == null or not is_instance_valid(armory):
		return
	var flat := player.global_position - ARMORY_POS
	flat.y = 0.0
	var busy := bool(desktop.call("is_open")) or bool(armory.call("is_open")) 			or bool(medical.call("is_open"))
	var near := not busy and flat.length() <= ARMORY_REACH
	_armory_hint.visible = near
	if near and Input.is_action_just_pressed("interact"):
		armory.call("open", "")

	if _medical_hint != null and is_instance_valid(_medical_hint) 			and medical != null and is_instance_valid(medical):
		var mflat := player.global_position - MEDICAL_POS
		mflat.y = 0.0
		var mnear := not busy and mflat.length() <= MEDICAL_REACH
		_medical_hint.visible = mnear
		if mnear and Input.is_action_just_pressed("interact"):
			medical.call("open", "")


## 进入终端：记下站位，把玩家摆到椅子上（桌面打开期间玩家处理被冻结，不会掉下去）。
func _on_desktop_opened() -> void:
	if not is_instance_valid(player):
		return
	if not _seated:
		_stand_pos = player.global_position
		_stand_rot = player.rotation.y
		var head_now: Node = player.get("head")
		if head_now != null:
			_stand_head_y = head_now.position.y
		# 按 F 前低着头的话，坐姿视野会把屏幕上沿切掉：坐下的瞬间把俯仰归零。
		_stand_pitch = float(player.get("_pitch"))
		_seated = true
	player.global_position = SEAT_POS
	player.rotation.y = 0.0
	player.set("_pitch", 0.0)
	var head: Node = player.get("head")
	if head != null:
		head.position.y = SEAT_EYE
		head.rotation.x = 0.0
	# 脸贴屏幕：桌面开着时收窄视角，整块显示器正好铺满视野。
	var cam := player.get("camera") as Camera3D
	if cam != null:
		cam.fov = SEAT_FOV


## 退出终端：站回按 F 之前的位置与朝向。
func _on_desktop_closed() -> void:
	if not _seated or not is_instance_valid(player):
		return
	_seated = false
	player.global_position = _stand_pos
	player.rotation.y = _stand_rot
	player.set("_pitch", _stand_pitch)
	var head: Node = player.get("head")
	if head != null:
		head.position.y = _stand_head_y
		head.rotation.x = _stand_pitch
	var cam := player.get("camera") as Camera3D
	if cam != null:
		cam.fov = GameState.fov_setting


func _build_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.062, 0.068, 0.080)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.76, 0.85)
	env.ambient_light_energy = 0.78
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.22
	env.glow_enabled = true
	env.glow_intensity = 0.32
	env.glow_hdr_threshold = 1.18
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.08
	env.fog_enabled = true
	env.fog_light_color = Color(0.18, 0.19, 0.22)
	env.fog_density = 0.0016
	env.fog_aerial_perspective = 0.18
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# 主顶灯：暖白，照亮桌面与终端区。
	var lamp := OmniLight3D.new()
	lamp.position = Vector3(0.0, WALL_H - 0.35, 0.4)
	lamp.omni_range = 9.0
	lamp.light_energy = 1.45
	lamp.light_color = Color(1.0, 0.94, 0.84)
	lamp.shadow_enabled = true
	add_child(lamp)

	# 显示器补光：冷色微光，让屏幕附近不至于死黑，也强化"设备在工作"的感觉。
	var monitor_fill := OmniLight3D.new()
	monitor_fill.position = Vector3(0.0, 1.35, -1.0)
	monitor_fill.omni_range = 3.6
	monitor_fill.light_energy = 0.70
	monitor_fill.light_color = Color(0.70, 0.82, 0.95)
	monitor_fill.shadow_enabled = false
	add_child(monitor_fill)

	# 墙角低位补光：消除纯黑死角，让房间更有体积感。
	var rim := OmniLight3D.new()
	rim.position = Vector3(-ROOM.x * 0.45, 0.35, ROOM.y * 0.45)
	rim.omni_range = 6.0
	rim.light_energy = 0.50
	rim.light_color = Color(0.85, 0.80, 0.72)
	rim.shadow_enabled = false
	add_child(rim)

	# 军火库侧吊灯：左墙一带原本只有一台顶灯的边缘光，柜子正面发灰。
	var armory_lamp := OmniLight3D.new()
	armory_lamp.position = Vector3(-3.2, WALL_H - 0.35, -1.4)
	armory_lamp.omni_range = 7.5
	armory_lamp.light_energy = 1.25
	armory_lamp.light_color = Color(1.0, 0.95, 0.86)
	armory_lamp.shadow_enabled = false
	add_child(armory_lamp)

	# 天花板三套荧光灯必须真的发光，否则整个房间只有桌面一圈亮。
	for fz in [-1.4, 1.6, 3.4]:
		var tube := OmniLight3D.new()
		tube.position = Vector3(0.0, WALL_H - 0.62, fz)
		tube.omni_range = 7.0
		tube.light_energy = 1.75
		tube.light_color = Color(0.92, 0.96, 1.0)
		tube.shadow_enabled = fz < 0.0
		add_child(tube)


## 房间视觉全在 base_room.glb 里，这里只建碰撞：地板 + 四面墙。
func _build_room() -> void:
	_collider(Vector3(0.0, -0.1, 0.0), Vector3(ROOM.x, 0.2, ROOM.y))
	_collider(Vector3(-ROOM.x * 0.5 - 0.1, WALL_H * 0.5, 0.0), Vector3(0.2, WALL_H, ROOM.y))
	_collider(Vector3(ROOM.x * 0.5 + 0.1, WALL_H * 0.5, 0.0), Vector3(0.2, WALL_H, ROOM.y))
	_collider(Vector3(0.0, WALL_H * 0.5, -ROOM.y * 0.5 - 0.1), Vector3(ROOM.x, WALL_H, 0.2))
	_collider(Vector3(0.0, WALL_H * 0.5, ROOM.y * 0.5 + 0.1), Vector3(ROOM.x, WALL_H, 0.2))


## 把 Blender 导出的整套室内模型挂进来。
func _spawn_room_model() -> void:
	var packed := load(ROOM_MODEL) as PackedScene
	if packed == null:
		push_warning("基地房间模型缺失：" + ROOM_MODEL)
		return
	var model := packed.instantiate()
	model.name = "RoomModel"
	add_child(model)


## 只建碰撞，不出网格：可见部分由 GLB 负责。
func _collider(pos: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)


func _build_furniture() -> void:
	# 桌椅、柜子、货架、地毯、杂物全在 base_room.glb 里，这里只补碰撞。
	# 椅子拆三块：坐姿切换时把人摆到椅子上，单块大碰撞会把人顶进桌子里。
	_collider(Vector3(0.0, 0.46, -0.55), Vector3(0.56, 0.08, 0.54))
	_collider(Vector3(0.0, 0.76, -0.22), Vector3(0.56, 0.60, 0.08))
	_collider(Vector3(0.0, 0.22, -0.55), Vector3(0.08, 0.44, 0.08))
	# 咖啡台与货架
	_collider(Vector3(4.35, 0.6, -4.15), Vector3(1.1, 1.2, 0.6))
	_collider(Vector3(-1.6, 0.48, 4.14), Vector3(2.04, 0.96, 0.74))
	_collider(Vector3(-3.6, 0.9, -1.2), Vector3(0.9, 1.8, 0.45))
	# 墙角木箱堆：三只落地 + 一只叠在上面
	for crate_pos in [Vector3(-4.40, 0.16, 3.20), Vector3(-3.60, 0.16, 3.26),
			Vector3(-4.05, 0.16, 2.55), Vector3(-4.02, 0.48, 2.98)]:
		_collider(crate_pos, Vector3(0.62, 0.32, 0.62))
	# 废纸篓
	_collider(Vector3(4.2, 0.18, 2.8), Vector3(0.28, 0.36, 0.28))


## ESC 由 PauseMenu 接管（见 _ready）：这里不再直接退回大厅。
