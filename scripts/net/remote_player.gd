class_name RemotePlayer
extends StaticBody3D

## 联机队友/对手替身：复用玩家的蒙皮视觉组件（骨架 + soldier_body.glb）+ layer 4 命中胶囊。
## 不实例化完整 Player，避免把相机、武器、输入和 AI 带进联机同步。
## 根节点本身就是被武器射线命中的 StaticBody3D，weapon_controller 直接 call take_hit。

# 用 preload 而不是全局类名：新脚本还没进编辑器类缓存时，headless 也能直接加载。
## 与本地玩家共用的视觉组件：同一个骨架/蒙皮方案 + 同一套装备字段。
const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")

## 命中层：武器射线/手雷靠 layer 4 找到替身，这一层不能动。
const HIT_LAYER := 4
## 玩家胶囊半径 0.4 + 替身胶囊 0.42 = 0.82 米，所以身体碰撞在 0.82 就把人挡住了。
## 低于 OVERLAP_DIST 说明网络同步把替身塞进了玩家身体（StaticBody 不会把角色顶开）。
const OVERLAP_DIST := 0.72
## 推开到这个距离才停：比接触距离 0.82 稍大一点，避免推一下又被碰撞顶回来来回抖。
const CLEAR_DIST := 0.86
## 脱困位移的速度：起步 0.9 m/s，嵌得越深越快，最多 3 m/s（走路是 6 m/s，推得动但不猛）。
const ESCAPE_MIN_SPEED := 0.9
const ESCAPE_SPEED := 3.0
const ESCAPE_MAX_STEP := 0.2
## 四面都是墙时的兜底：临时挂碰撞例外 0.3 秒，让玩家自己走出去。
## 例外只影响刚体与刚体之间的碰撞，不影响 layer 4 的射线命中。
const GHOST_TIME := 0.3
## 出生时和玩家重合：先给 0.5 秒免碰撞，别一进局就把人顶开。
const SPAWN_GRACE_TIME := 0.5
const SPAWN_GRACE_DIST := 0.95
## 推开方向：先直推，被墙挡住就往两侧斜推，顺着墙面滑出去。
const PUSH_TURNS := [0.0, 0.6, -0.6, 1.2, -1.2]
## 探针碰撞层：墙 1 / 玩家 2 / 替身 4，替身自己由 exclude 排除。
const PUSH_MASK := 1 | 2 | 4
## 比玩家胶囊（0.4/1.8）小一圈：贴着墙站时探针不该误判成"四面被堵"。
const PUSH_PROBE_RADIUS := 0.36
const PUSH_PROBE_HEIGHT := 1.74
const PUSH_PROBE_CENTER := 0.9
## 全蹲时的髋关节折叠角。AI 用 acos(1 - 0.30/(0.45+0.43)) ≈ 0.852 rad（49°），
## 旧值 1.309（75°）会让替身的头比命中胶囊低 15cm，蹲着几乎判不出爆头。
const MAX_CROUCH_THETA := 0.852
## 侧身到满时整具模型横向挪出的距离（米）。
const LEAN_SHIFT := 0.28
## 倒地趴姿：整具模型绕 X 轴几乎放平（-87 度，留一点肩背弧度），
## 再整体抬起一点，免得胸甲和枪埋进地面。旧版只压 73 度，看上去像斜插在地上。
const DOWNED_PRONE_TILT := -1.52
const DOWNED_PRONE_LIFT := 0.10

var peer_id := 0
var target_position := Vector3.ZERO
var target_yaw := 0.0
var target_lean := 0.0
var target_crouch := 0.0
## 0..100 的血量比例（不是 HP）：只用来做远端的受伤表现与死亡判定。
var health := 100.0
var dead := false
## 倒地（被放倒、等救）：模型扑倒、头顶显示救治进度。
var downed := false
var revive_progress := 0.0
var _revive_bar: MeshInstance3D
var weapon_id := ""
## 对方瞄具 id。跟着 15Hz 状态包走，变化时用世界枪模重建替手里的枪。
var _optic_id := ""
## 上一次实际建出来的枪/镜，避免每个状态包都重建模型。
var _built_weapon := ""
var _built_optic := ""

## 手持道具的联机可见状态。目前只渲染防弹盾牌：id 为空或没举盾时整块隐藏。
## 由主机权威广播，客户端不自己推断，避免两端对"举没举盾"判断不一致。
var gear_id := ""
var gear_shield_up := false
## 裂纹档：0 完好 / 1 中度裂纹 / 2 重度裂纹。
var gear_crack_stage := 0
var _gear_shield: Node3D
var _gear_plate_mat: StandardMaterial3D
var _gear_cracks: Array[MeshInstance3D] = []

var _display_name := ""
var _label: Label3D
var _visual: Node3D
## 蒙皮身体（骨架 + 装备层）。外观包变了只重建它，不重建整个替身。
var _pvis: Node3D
## 最近一次生效的外观包与签名。
var _look: Dictionary = {}
var _look_key := ""
## 阵亡后留下的整身刚体尸体；重生时回收并重建蒙皮。
var _corpse: RigidBody3D
var _gun: Node3D
var _upper_body: Node3D
## 人形骨架（HumanoidRig）。蹲姿靠它做真屈膝。
var _rig
var _left_leg: Node3D
var _right_leg: Node3D
var _shape_node: CollisionShape3D
var _capsule: CapsuleShape3D
var _lean := 0.0
var _crouch := 0.0
var _has_state := false
var _last_label := ""
## 替身步态：网络位置差分算速度，驱动骨架摆腿，不再像以前那样滑行。
var _gait_phase := 0.0
var _last_pos := Vector3.ZERO

## 对方激光的最近一帧状态：{on, ir, origin, end}。可见激光画落点，红外画光束。
## 两者都不该由本地再射线算一次：落点必须和开枪的人看到的完全一致。
var _laser_state: Dictionary = {}
var _laser_beam: MeshInstance3D
var _laser_dot: MeshInstance3D

## 本地玩家（组 "player"）。重生会换节点，发现失效就重新取。
var _local_player: Node3D
## 是否正在把嵌进身体里的玩家往外推；只在重叠期间为真，避免每帧算距离。
var _pushing := false
var _ghost_time := 0.0
var _ghost_player: PhysicsBody3D
var _spawn_grace_checked := false
var _push_shape := CapsuleShape3D.new()
var _push_query := PhysicsShapeQueryParameters3D.new()
var _push_exclude: Array[RID] = []
## 脚步：按位置增量换算速度，累计走过一定距离放一次落地声。
var _last_step_pos := Vector3.ZERO
var _step_accum := 0.0
var _step_next := 0.0


func _ready() -> void:
	add_to_group("remote_players")
	# layer 4 是命中层：挡子弹/手雷，同时也参与玩家 CharacterBody3D 的移动碰撞。
	# 玩家 mask 含 4，所以这里不再对本地玩家 add_collision_exception_with——
	# 贴脸重叠（替身被网络同步塞进玩家身体）改由 _physics_process 的脱困逻辑处理。
	collision_layer = HIT_LAYER
	collision_mask = 0
	_push_shape.radius = PUSH_PROBE_RADIUS
	_push_shape.height = PUSH_PROBE_HEIGHT
	_shape_node = CollisionShape3D.new()
	_capsule = CapsuleShape3D.new()
	_capsule.radius = 0.42
	_capsule.height = 1.8
	_shape_node.shape = _capsule
	_shape_node.position = Vector3(0, 0.9, 0)
	add_child(_shape_node)

	_build_visual()
	_build_label()
	_build_laser()


## 视觉用玩家自己的组件（和本地第三人称身体同一套）：不再是写死的
## "亡命佣兵 · 步枪兵"，派系/体色/头盔/胸挂/背包/插板都来自对端发来的外观包。
func _build_visual() -> void:
	_visual = Node3D.new()
	_visual.name = "Visual"
	add_child(_visual)
	_pvis = PlayerVisualScript.new()
	_pvis.name = "PlayerVisual"
	_visual.add_child(_pvis)
	# 没收到外观包之前用默认玩家外观，收到后 apply_look 再重建。
	_pvis.build(PlayerVisualScript.default_cfg() if _look.is_empty() else _look)
	_pvis.set_first_person(false)
	_pvis.set_layers(1)
	_pvis.set_cast_shadow(true)
	_refresh_visual_refs()
	# 救治进度条：贴在倒地的替身头顶，只有有人按着 F 时才出现。
	_revive_bar = MeshInstance3D.new()
	var bar_mesh := BoxMesh.new()
	bar_mesh.size = Vector3(1.0, 0.06, 0.04)
	_revive_bar.mesh = bar_mesh
	var bar_mat := StandardMaterial3D.new()
	bar_mat.albedo_color = Color(0.95, 0.72, 0.25)
	bar_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_revive_bar.material_override = bar_mat
	_revive_bar.position = Vector3(-0.5, 1.9, 0.0)
	_revive_bar.visible = false
	_visual.add_child(_revive_bar)


## 把视觉引用指向新建好的蒙皮节点。重建枪模之前要把 _built_* 清掉，
## 否则 _rebuild_gun 会以为"枪没变"而跳过，新身体上就空着手。
func _refresh_visual_refs() -> void:
	if _pvis == null or not is_instance_valid(_pvis):
		return
	_rig = _pvis.rig
	_gun = _pvis.gun
	_upper_body = _pvis.upper
	_left_leg = _pvis.left_leg
	_right_leg = _pvis.right_leg
	_built_weapon = ""
	_built_optic = ""


## 收到对端的外观包：派系/队伍、体色、头盔、胸挂、背包、插板。
## 字段名和本地玩家 Player.net_look() 完全一致；缺字段（旧客户端）由
## PlayerVisual.normalize_cfg 逐个回退默认值，不会因为少一个键就报错。
func apply_look(look: Dictionary) -> void:
	if look.is_empty():
		return
	var key: String = PlayerVisualScript.cfg_key(look)
	if key == _look_key:
		return
	_look_key = key
	_look = look.duplicate(true)
	# 已经躺成尸体：只记住外观，等重生时再套上，别在尸体旁边立一具新的。
	if _corpse != null and is_instance_valid(_corpse):
		return
	_rebuild_visual()


## 外观变了就地重建蒙皮（保留标签/激光/盾牌这些外壳）。
func _rebuild_visual() -> void:
	if _visual == null or not is_instance_valid(_visual):
		_build_visual()
		return
	if _pvis == null or not is_instance_valid(_pvis):
		_pvis = PlayerVisualScript.new()
		_pvis.name = "PlayerVisual"
		_visual.add_child(_pvis)
	_pvis.build(_look if not _look.is_empty() else PlayerVisualScript.default_cfg())
	_pvis.set_first_person(false)
	_pvis.set_layers(1)
	_pvis.set_cast_shadow(true)
	_refresh_visual_refs()
	_rebuild_gun()
	_refresh_gear_visual()


## 阵亡：留一具整身刚体尸体，而不是整具模型凭空消失。
## 蒙皮网格进不了碎块 ragdoll（Ragdoll._collect_chunks 复制 MeshInstance3D 时不带
## Skeleton3D，整具身体会变成一块刚体乱飞），所以这里明确降级为整体刚体，
## 细节说明见 PlayerVisual.spawn_whole_body_ragdoll。
func _spawn_corpse() -> void:
	if _pvis == null or not is_instance_valid(_pvis):
		return
	var push_dir := -global_transform.basis.z
	_corpse = _pvis.spawn_whole_body_ragdoll(self, push_dir, 1.0)
	_pvis = null
	_rig = null
	_gun = null
	_built_weapon = ""


## 重生/被救回来：收掉尸体，按最新外观包重建蒙皮。
func _revive_visual() -> void:
	if _corpse != null and is_instance_valid(_corpse):
		_corpse.queue_free()
	_corpse = null
	_pvis = null
	_rig = null
	_gun = null
	_built_weapon = ""
	_rebuild_visual()


## 替身看到的对方激光：可见激光只有准星落点的一个亮点（和本人一致，不画线）；
## 红外激光画整条光束，而且只有本地戴着夜视仪时才可见。
func _build_laser() -> void:
	var laser_mat := StandardMaterial3D.new()
	laser_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	laser_mat.albedo_color = Color(1.0, 0.12, 0.12)
	laser_mat.emission_enabled = true
	laser_mat.emission = Color(1.0, 0.1, 0.1)
	laser_mat.emission_energy_multiplier = 3.0

	var beam_mesh := BoxMesh.new()
	beam_mesh.size = Vector3(0.018, 0.018, 1.0)
	_laser_beam = MeshInstance3D.new()
	_laser_beam.mesh = beam_mesh
	_laser_beam.material_override = laser_mat
	_laser_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_laser_beam.top_level = true
	_laser_beam.visible = false
	add_child(_laser_beam)

	var dot_mat := StandardMaterial3D.new()
	dot_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	dot_mat.albedo_color = Color(1.0, 0.16, 0.14)
	dot_mat.emission_enabled = true
	dot_mat.emission = Color(1.0, 0.12, 0.10)
	dot_mat.emission_energy_multiplier = 4.0
	var dot_mesh := SphereMesh.new()
	dot_mesh.radius = 1.0
	dot_mesh.height = 2.0
	dot_mesh.radial_segments = 12
	dot_mesh.rings = 6
	_laser_dot = MeshInstance3D.new()
	_laser_dot.mesh = dot_mesh
	_laser_dot.material_override = dot_mat
	_laser_dot.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_laser_dot.top_level = true
	_laser_dot.visible = false
	add_child(_laser_dot)


func _build_label() -> void:
	_label = Label3D.new()
	_label.position = Vector3(0, 2.08, 0)
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.font_size = 64
	_label.pixel_size = 0.0035
	# PVP 里替身是敌人，标签用暖红色；合作模式保持队友绿。
	_label.modulate = Color(1.0, 0.45, 0.4) if _is_pvp() else Color(0.82, 1.0, 0.86)
	_label.outline_size = 10
	_label.no_depth_test = true
	add_child(_label)
	_refresh_label()


func _is_pvp() -> bool:
	return Net.online() and (Net.game_mode == "pvp" or Net.game_mode == "deathmatch")


func setup(id: int, display_name: String) -> void:
	peer_id = id
	_display_name = display_name
	_refresh_label()


## 名字后来才同步到时（改名/晚加入）换上新的，头顶标签不用重建整个替身。
func set_display_name(display_name: String) -> void:
	if _display_name == display_name:
		return
	_display_name = display_name
	_refresh_label()


## pos/yaw 每 66ms 到一次，这里只记目标值，_process 做插值。
## health/dead/weapon_id/lean/crouch 随同一个包下发；旧调用缺少新参数时保留当前状态。
## look 是外观包（team/faction/kind/体色/头盔/胸挂/背包/插板），字段缺失按默认值回退。
func apply_state(pos: Vector3, yaw: float, new_health := -1.0,
		is_dead := false, new_weapon := "", new_lean := 0.0,
		new_crouch := 0.0, new_downed := false, laser := {}, new_optic := "",
		look := {}) -> void:
	# 第一个状态包直接落位，避免替身从世界原点滑过来。
	if not _has_state:
		global_position = pos
		rotation.y = yaw
		_last_pos = pos
	target_position = pos
	target_yaw = yaw
	target_lean = clampf(new_lean, -1.0, 1.0)
	target_crouch = clampf(new_crouch, 0.0, 1.0)
	if new_health >= 0.0:
		health = new_health
	dead = is_dead or health <= 0.0
	downed = new_downed and not dead
	_refresh_prone_hitbox()
	if new_optic != "":
		_optic_id = new_optic
	if new_weapon != weapon_id or _gun == null or not is_instance_valid(_gun):
		set_weapon(new_weapon)
	elif new_optic != "":
		# 只换镜不换枪：重建世界枪模，替手里的红点/倍镜立刻跟着变。
		_rebuild_gun()
	# 外观包（派系/体色/头盔/胸挂/背包/插板）。旧客户端的包没有这个键，
	# 这里就是空字典，apply_look 直接跳过，替身保持上一次成功套用的外观。
	if look is Dictionary and not (look as Dictionary).is_empty():
		apply_look(look as Dictionary)
	if laser is Dictionary:
		_laser_state = laser
	_refresh_death()
	_refresh_label()
	_has_state = true
	# 只在第一个状态包落位后判一次：两个人生在同一个点时先免碰撞 0.5 秒。
	if not _spawn_grace_checked:
		_spawn_grace_checked = true
		_grant_spawn_grace()


## 头顶标签：名字 · 武器 · 血量/阵亡。
func set_weapon(id: String) -> void:
	weapon_id = id
	_rebuild_gun()
	_refresh_label()


## 用世界枪模重建替手里的枪。15Hz 的状态包每秒到 15 次，
## 只有 weapon_id / optic_id 真的变了才重建，否则会把替身变成碎纸机。
func _rebuild_gun() -> void:
	if _built_weapon == weapon_id and _built_optic == _optic_id \
			and _gun != null and is_instance_valid(_gun):
		return
	var parent: Node3D = _upper_body if _upper_body != null else _visual
	if parent == null:
		return
	_gun = WorldWeaponScript.replace_gun(parent, _gun, weapon_id, _optic_id,
		WorldWeaponScript.REFERENCE_LENGTH)
	_built_weapon = weapon_id
	_built_optic = _optic_id
	# 换枪会新建节点，把"手持道具时藏枪"的状态重新盖上去。
	_refresh_gear_visual()


## 其它端看到的手持盾牌：id / 举盾 / 裂纹档都来自主机广播。
## 只有防弹盾牌且举盾、活着、没倒地时显示；模型懒建一次，之后只切显隐和裂纹档。
func apply_gear_state(id: String, shield_up: bool, crack_stage: int) -> void:
	gear_id = id
	gear_shield_up = shield_up
	gear_crack_stage = clampi(crack_stage, 0, 2)
	if gear_id == "ballistic_shield" and gear_shield_up and not dead and not downed \
			and _gear_shield == null:
		_build_gear_shield()
	_refresh_gear_visual()


## 显隐和 Model 同步：死亡/倒地时盾牌也收起来，否则会有一块板浮在趴下的人身上。
## 手里拿着任何道具时把枪收掉（第一人称也是这么做的），远处看才像"换了手里的东西"。
func _refresh_gear_visual() -> void:
	var holding := gear_id != "" and not dead and not downed
	if _gun != null and is_instance_valid(_gun):
		_gun.visible = not holding
	if _gear_shield == null:
		return
	var shown := gear_id == "ballistic_shield" and gear_shield_up \
		and not dead and not downed
	_gear_shield.visible = shown
	if shown:
		_apply_gear_cracks()


## 一块 0.62×0.9×0.05 的深灰板 + 观察窗 + 四道深色裂纹。
## 挂在模型下随身体朝向；位置略前偏左，远看就能认出是面盾。
func _build_gear_shield() -> void:
	var parent: Node3D = self
	if _visual != null:
		parent = _visual
	_gear_shield = Node3D.new()
	_gear_shield.name = "GearShield"
	_gear_shield.position = Vector3(-0.26, 1.25, -0.34)
	parent.add_child(_gear_shield)

	_gear_plate_mat = StandardMaterial3D.new()
	_gear_plate_mat.albedo_color = Color(0.10, 0.10, 0.11)
	_gear_plate_mat.roughness = 0.7
	_gear_plate_mat.metallic = 0.35
	var plate := MeshInstance3D.new()
	var plate_mesh := BoxMesh.new()
	plate_mesh.size = Vector3(0.62, 0.9, 0.05)
	plate.mesh = plate_mesh
	plate.material_override = _gear_plate_mat
	_gear_shield.add_child(plate)

	# 观察窗：贴在板面前方的浅色透明片。不挖真洞，远看足够分辨是带窗的盾。
	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.55, 0.62, 0.68, 0.18)
	glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	glass_mat.roughness = 0.12
	glass_mat.metallic = 0.2
	glass_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	var glass := MeshInstance3D.new()
	var glass_mesh := BoxMesh.new()
	glass_mesh.size = Vector3(0.28, 0.2, 0.012)
	glass.mesh = glass_mesh
	glass.material_override = glass_mat
	glass.position = Vector3(0.0, 0.25, -0.032)
	_gear_shield.add_child(glass)

	# 裂纹：两档各多露两道；颜色比板面更深，近看能看出被打裂了。
	var crack_mat := StandardMaterial3D.new()
	crack_mat.albedo_color = Color(0.02, 0.02, 0.025)
	crack_mat.roughness = 0.9
	_add_gear_crack(Vector3(0.006, 0.30, 0.006), Vector3(-0.13, 0.05, -0.029), 0.5, crack_mat)
	_add_gear_crack(Vector3(0.006, 0.22, 0.006), Vector3(0.07, -0.05, -0.029), -0.65, crack_mat)
	_add_gear_crack(Vector3(0.16, 0.006, 0.006), Vector3(0.02, 0.20, -0.029), 0.15, crack_mat)
	_add_gear_crack(Vector3(0.006, 0.18, 0.006), Vector3(0.14, -0.22, -0.029), 1.05, crack_mat)
	_apply_gear_cracks()


func _add_gear_crack(mesh_size: Vector3, pos: Vector3, angle: float,
		mat: StandardMaterial3D) -> void:
	var crack := MeshInstance3D.new()
	var crack_mesh := BoxMesh.new()
	crack_mesh.size = mesh_size
	crack.mesh = crack_mesh
	crack.material_override = mat
	crack.position = pos
	crack.rotation.z = angle
	crack.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_gear_shield.add_child(crack)
	_gear_cracks.append(crack)


## 0 档不露裂纹；1 档露前两道并让板面略深；2 档四道全露、板面更深。
func _apply_gear_cracks() -> void:
	if _gear_plate_mat != null:
		var shade := 0.10
		if gear_crack_stage >= 2:
			shade = 0.065
		elif gear_crack_stage == 1:
			shade = 0.085
		_gear_plate_mat.albedo_color = Color(shade, shade, shade * 1.08)
	for i in _gear_cracks.size():
		_gear_cracks[i].visible = i < gear_crack_stage * 2


## 受击端按“真正打过来的弹种”算穿甲概率：优先用开枪端传来的弹种
## （多口径/换弹匣时各枪不同），没传才退回本机配装弹种。
func _hit_ammo(ammo_id: String) -> String:
	if ammo_id != "":
		return ammo_id
	return String(GameState.player_loadout.ammo_type)


## 武器射线走到这里：把伤害可靠地发给替身所属玩家，由目标本地 Player 结算护甲/死亡。
## ammo_id：这一发实际使用的弹种（weapon_controller 的 _active_ammo_type()）。
func take_hit(amount: float, part: String, hit_dir := Vector3.ZERO, ammo_id := "") -> void:
	if dead or peer_id == 0:
		return
	if Net.online():
		Net.rpc_id(peer_id, "apply_player_damage", amount, part,
			_hit_ammo(ammo_id), "", false, hit_dir)


## AI 射线命中替身：弹种由开枪的 AI 决定（不是本地配装的弹种），
## 否则远距离衰减/穿甲修正会按玩家自己的子弹算。
func take_hit_from_ai(amount: float, part: String, ammo_id: String,
		from_dir := Vector3.ZERO) -> void:
	if dead or peer_id == 0:
		return
	if Net.online():
		Net.rpc_id(peer_id, "apply_player_damage", amount, part, ammo_id, "", true, from_dir)


## 精确护甲部位版本：chest/back/left_side 等由开枪端射线算好，
## 目标端按真实插板和真实弹种挡弹，避免 PVP 里 torso 永远打不中插板。
func take_hit_with_armor_part(amount: float, part: String, armor_part: String,
		from_dir := Vector3.ZERO, ammo_id := "") -> void:
	if dead or peer_id == 0:
		return
	if Net.online():
		Net.rpc_id(peer_id, "apply_player_damage", amount, part,
			_hit_ammo(ammo_id), armor_part, false, from_dir)


## 手雷等直接伤害的兜底：没有部位信息，一律按躯干转给所属玩家。
func take_damage(amount: float, hit_dir := Vector3.ZERO) -> void:
	take_hit(amount, "torso", hit_dir)


## 供命中判定换算蹲姿用（0=站立，1=全蹲）。
func get_crouch() -> float:
	return _crouch


func is_dead() -> bool:
	return dead


func is_alive() -> bool:
	return not dead


## 倒地时替身是趴着的，但胶囊体还是站姿的高度——子弹会从趴着的身体上方飞过去，
## 表现就是"倒地敌人打不死"。这里把胶囊压成横躺高度并下移，视觉和命中框对齐。
func _refresh_prone_hitbox() -> void:
	if _capsule == null or _shape_node == null:
		return
	var want_h := 0.92 if downed else 1.8
	var want_r := 0.46 if downed else 0.42
	if not is_equal_approx(_capsule.height, want_h) or not is_equal_approx(_capsule.radius, want_r):
		_capsule.height = want_h
		_capsule.radius = want_r
	_shape_node.position = Vector3(0, want_h * 0.5, 0)


## 远端玩家的脚步声：只在局域网里由替身自己算，主机/客户端各听各的。
func _tick_footsteps(delta: float) -> void:
	if not _has_state or delta <= 0.0:
		return
	var moved := global_position.distance_to(_last_step_pos)
	_last_step_pos = global_position
	var speed := moved / delta
	if dead or downed or speed < 0.8:
		_step_accum = 0.0
		return
	# 跑步一步约 1.1 米，走路约 0.8 米；按速度给间隔，踏频才不会像机器人。
	_step_next = 1.15 if speed > 3.4 else 0.85
	_step_accum += moved
	if _step_accum < _step_next:
		return
	_step_accum = 0.0
	Sfx.play_at("step", global_position + Vector3(0, 0.1, 0), -13.0 if speed > 3.4 else -17.0, randf_range(0.92, 1.08))


func _refresh_death() -> void:
	if _visual != null:
		# 尸体要留在场上（整身刚体），所以死亡不再把模型藏起来。
		_visual.visible = true
	if dead and _corpse == null:
		_spawn_corpse()
	elif not dead and _corpse != null:
		_revive_visual()
	var want_layer := 0 if dead else HIT_LAYER
	if collision_layer != want_layer:
		collision_layer = want_layer
	# 死了就不再挡人，临时例外也没必要留着。
	if dead and _ghost_time > 0.0:
		_end_ghost()
	# 阵亡/倒地时把盾牌一起收掉，别让一块板浮在趴下的人身上。
	_refresh_gear_visual()


func _refresh_label() -> void:
	if _label == null:
		return
	var bits := PackedStringArray()
	bits.append(_display_name if _display_name != "" else "队友")
	if weapon_id != "":
		var def = WeaponDefsScript.by_id(weapon_id)
		if def != null:
			bits.append(def.display_name)
	# 血量不显示数字：只给"受伤/重伤"的粗略状态，和本地隐藏血量保持一致。
	if dead:
		bits.append("阵亡")
	elif health < 30.0:
		bits.append("重伤")
	elif health < 70.0:
		bits.append("受伤")
	var text := " · ".join(bits)
	if text != _last_label:
		_last_label = text
		_label.text = text


## 15Hz 的粗同步 + 插值：对手看到的是连续移动而不是每帧跳一格。
func _process(delta: float) -> void:
	if not _has_state:
		return
	# 尸体是刚体自己滚，替身本体停在原地等重生，不再插值/摆姿势。
	if _corpse != null and is_instance_valid(_corpse):
		return
	var weight := clampf(delta * 12.0, 0.0, 1.0)
	global_position = global_position.lerp(target_position, weight)
	rotation.y = lerp_angle(rotation.y, target_yaw, weight)
	_lean = lerpf(_lean, target_lean, weight)
	_crouch = lerpf(_crouch, target_crouch, weight)
	# 网络位置差分 → 步态速度：骨架自己会把站定时的摆幅平滑收回，
	# 不再出现「人停了腿还定格在迈步中间」。
	var speed := global_position.distance_to(_last_pos) / maxf(delta, 0.001)
	_last_pos = global_position
	if _rig != null:
		if speed > 0.4:
			_gait_phase += delta * (3.0 + speed * 1.6)
		_rig.animate_locomotion(delta, speed, _gait_phase)
	_apply_pose()
	_refresh_laser()


## 对方激光：可见光谁都能看见落点，红外光只有本地戴夜视仪时才画。
## 落点和方向都来自对方本机的射线结果，这里只负责画，不重新求交。
func _refresh_laser() -> void:
	if _laser_beam == null or _laser_dot == null:
		return
	var on := bool(_laser_state.get("on", false)) and not dead and not downed
	if not on:
		_laser_beam.visible = false
		_laser_dot.visible = false
		return
	var ir := bool(_laser_state.get("ir", false))
	if ir and not GameState.optic_device.begins_with("nvg_"):
		_laser_beam.visible = false
		_laser_dot.visible = false
		return
	var origin: Vector3 = _laser_state.get("origin", Vector3.ZERO)
	var end: Vector3 = _laser_state.get("end", Vector3.ZERO)
	var offset := end - origin
	var dist := offset.length()
	if dist < 0.05:
		_laser_beam.visible = false
		_laser_dot.visible = false
		return
	if ir:
		# 红外只画光束：夜视里看红外激光就是一条亮线，没有明显落点。
		var dir := offset / dist
		var up := Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
		var basis := Basis.looking_at(dir, up)
		_laser_beam.global_transform = Transform3D(
			basis.scaled_local(Vector3(1.0, 1.0, dist)), origin + offset * 0.5)
		_laser_beam.visible = true
		_laser_dot.visible = false
	else:
		var size := clampf(dist * 0.0024, 0.008, 0.26)
		_laser_dot.scale = Vector3(size, size, size)
		_laser_dot.global_position = end
		_laser_dot.visible = true
		_laser_beam.visible = false


## 联机时替身是真实碰撞体（玩家 mask 含 layer 4），但替身位置由网络同步驱动：
## 别人走到你身上时两个胶囊会重叠，StaticBody 不会把角色顶开，玩家就被卡在替身里。
## 这里每帧检查一次水平间距：重叠期间沿"替身→玩家"方向把玩家温和推出去；
## 四面都是墙（墙角）时临时挂 0.3 秒碰撞例外，让玩家自己走出去。
func _physics_process(delta: float) -> void:
	_tick_footsteps(delta)
	# 出生/兜底免碰撞窗口：只跳过推人，命中层没动，子弹照样能打中替身。
	if _ghost_time > 0.0:
		_ghost_time = maxf(0.0, _ghost_time - delta)
		if _ghost_time <= 0.0:
			_end_ghost()
		return
	if dead or not _has_state:
		_pushing = false
		return
	var player := _resolve_player()
	if player == null or not _player_alive(player):
		_pushing = false
		return
	# 楼上下（不同层）不算重叠，不能把人往上/往下推。
	if absf(player.global_position.y - global_position.y) > 1.8:
		_pushing = false
		return
	var to_player := player.global_position - global_position
	to_player.y = 0.0
	var dist := to_player.length()
	# 迟滞：0.72 以下开始推，推到 0.86 才停；否则刚推出接触面就被碰撞顶回来会来回抖。
	if not _pushing:
		if dist >= OVERLAP_DIST:
			return
		_pushing = true
	elif dist >= CLEAR_DIST:
		_pushing = false
		return
	_escape_player(player, to_player, dist, delta)


func _resolve_player() -> Node3D:
	if _local_player != null and is_instance_valid(_local_player) \
			and _local_player.is_inside_tree():
		return _local_player
	_local_player = get_tree().get_first_node_in_group("player") as Node3D
	return _local_player


func _player_alive(player: Node3D) -> bool:
	# player.gd 有自己的 is_alive()；不硬依赖类名，免得和 player.gd 的改动互相绑死。
	if not player.has_method("is_alive"):
		return true
	return bool(player.call("is_alive"))


func _flat_gap(player: Node3D) -> float:
	var d := player.global_position - global_position
	return Vector2(d.x, d.z).length()


## 出生时和本地玩家重合：先免碰撞 0.5 秒，别一进局就把人顶开。
func _grant_spawn_grace() -> void:
	var player := _resolve_player()
	if player == null or not (player is PhysicsBody3D):
		return
	if _flat_gap(player) < SPAWN_GRACE_DIST:
		_start_ghost(player as PhysicsBody3D, SPAWN_GRACE_TIME)


## 把玩家沿"替身 → 玩家"方向推出去。每一步先用胶囊探针确认落得下，
## 避免把人推进墙里；正前被挡就往两侧斜推顺着墙面滑出去，四面都堵才退回免碰撞。
func _escape_player(player: Node3D, to_player: Vector3, dist: float, delta: float) -> void:
	var body := player as PhysicsBody3D
	if body == null:
		return
	var dir: Vector3
	if dist > 0.05:
		dir = to_player / dist
	else:
		# 完全重合：沿替身背后推。固定方向、不用随机数，重放结果一致。
		dir = global_transform.basis.z
		dir.y = 0.0
		dir = dir.normalized() if dir.length() > 0.01 else Vector3.BACK
	var depth := clampf((CLEAR_DIST - dist) / CLEAR_DIST, 0.0, 1.0)
	var step := dir * minf(lerpf(ESCAPE_MIN_SPEED, ESCAPE_SPEED, depth) * delta,
		ESCAPE_MAX_STEP)
	for angle in PUSH_TURNS:
		var motion: Vector3 = step.rotated(Vector3.UP, float(angle))
		if _can_step(body, motion):
			body.global_position += motion
			return
	_start_ghost(body, GHOST_TIME)


## 用比玩家胶囊小一圈的胶囊探针检查这一步是否落得下（墙角/车体前面就是失败）。
func _can_step(body: PhysicsBody3D, motion: Vector3) -> bool:
	var space := get_world_3d().direct_space_state
	if space == null:
		return true
	_push_exclude.resize(2)
	_push_exclude[0] = get_rid()
	_push_exclude[1] = body.get_rid()
	_push_query.shape = _push_shape
	_push_query.transform = Transform3D(Basis(),
		body.global_position + motion + Vector3(0.0, PUSH_PROBE_CENTER, 0.0))
	_push_query.collision_mask = PUSH_MASK
	_push_query.exclude = _push_exclude
	_push_query.collide_with_bodies = true
	_push_query.collide_with_areas = false
	return space.intersect_shape(_push_query, 1).is_empty()


## 临时免碰撞：只影响刚体之间的碰撞，layer 4 的射线命中不受影响，子弹照样打中。
func _start_ghost(player: PhysicsBody3D, duration: float) -> void:
	if _ghost_time <= 0.0 or _ghost_player != player:
		_end_ghost()
		_ghost_player = player
		add_collision_exception_with(player)
	_ghost_time = maxf(_ghost_time, duration)


func _end_ghost() -> void:
	_ghost_time = 0.0
	if _ghost_player != null and is_instance_valid(_ghost_player):
		remove_collision_exception_with(_ghost_player)
	_ghost_player = null


## 把同步来的 lean/crouch 还原到模型和碰撞胶囊上：
## 上半身横移/下沉、腿弯曲、胶囊缩短并跟着探头方向偏移。
## 把同步来的 lean/crouch 还原到模型和碰撞胶囊上。
## 有骨架时蹲姿走真屈膝（股骨/胫骨折起来、整具模型按踝部抬升量下沉），
## 没有骨架才退回"上身下沉 + 整条腿前摆"的旧摆法。
func _apply_pose() -> void:
	var prone_lift := DOWNED_PRONE_LIFT if downed else 0.0
	if _rig != null and is_instance_valid(_rig.skeleton):
		# 上半身的下沉交给骨架；侧身改成整具模型横移（探头时头和身子一起出去），
		# 只写 UpperBody 的局部偏移的话，头挂在 spine 骨上不会跟着动。
		_rig.set_crouch(_crouch * MAX_CROUCH_THETA)
		_rig.set_lean(0.0, -_lean * 0.22)
		_visual.position = Vector3(_lean * LEAN_SHIFT, -_rig.ankle_lift() + prone_lift, 0.0)
		if _upper_body != null:
			_upper_body.position = Vector3.ZERO
			_upper_body.rotation.z = 0.0
	else:
		_visual.position = Vector3(0.0, prone_lift, 0.0)
		if _upper_body != null:
			# UpperBody 挂在脑椎骨上，局部原点就在 1.15 米高处，
			# 这里只能写"相对骨头"的偏移，再叠一个 1.15 会让整个人形向上飘。
			_upper_body.position = Vector3(_lean * 0.42, -_crouch * 0.42, 0.0)
			_upper_body.rotation.z = -_lean * 0.1
		if _left_leg != null:
			_left_leg.rotation.x = _crouch * 1.15
		if _right_leg != null:
			_right_leg.rotation.x = _crouch * 1.15
	# 倒地就整个模型向前扑平贴地，别人一眼能看出这个人趴下了、能救。
	_visual.rotation.x = DOWNED_PRONE_TILT if downed else 0.0
	if _revive_bar != null:
		_revive_bar.visible = downed and revive_progress > 0.001
		if _revive_bar.visible:
			var t := clampf(revive_progress, 0.0, 1.0)
			_revive_bar.scale = Vector3(maxf(t, 0.001), 1.0, 1.0)
			# 人已经趴下：救治进度条也跟着落回地面附近，别浮在半空。
			_revive_bar.position = Vector3(-0.5 + 0.5 * t, 0.55 if downed else 1.9, 0.0)
	if _capsule != null and _shape_node != null:
		_capsule.height = lerpf(1.8, 1.3, _crouch)
		_shape_node.position = Vector3(_lean * 0.18, _capsule.height * 0.5, 0)
	if _label != null:
		_label.position.y = 2.08 - _crouch * 0.55
