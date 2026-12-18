extends Node

## 人物展示台自检：无头下建人偶 + 面板，反复开关、缺素材降级、无玩家套用都不许崩。

const CharacterBoothScript := preload("res://scripts/ui/character_booth.gd")
const CharacterStandScript := preload("res://scripts/game/character_stand.gd")
const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")

var _fail := 0


func _expect(cond: bool, msg: String) -> void:
	if cond:
		return
	_fail += 1
	print("BOOTH: 失败 ", msg)


func _ready() -> void:
	var stand: Node3D = CharacterStandScript.new()
	stand.name = "CharacterStand"
	add_child(stand)
	stand.setup(PlayerVisualScript.default_cfg())
	_expect(stand.current_cfg() is Dictionary, "人偶初始 cfg")

	var booth: CanvasLayer = CharacterBoothScript.new()
	booth.name = "Booth"
	add_child(booth)
	booth.setup(null, stand)
	_expect(not booth.is_open(), "建好后默认关闭")

	var closed_count := [0]
	booth.closed.connect(func() -> void: closed_count[0] += 1)

	booth.open()
	_expect(booth.is_open(), "第一次 open")
	_expect(booth.get_child_count() > 0, "open 后 UI 有子节点")
	booth.close()
	_expect(not booth.is_open(), "close 后关闭")
	_expect(closed_count[0] == 1, "close 发 closed 信号")

	booth.open()
	_expect(booth.is_open(), "第二次 open 仍能打开")
	booth.close()
	_expect(not booth.is_open(), "第二次 close")
	_expect(closed_count[0] == 2, "closed 每次关闭都发")

	_expect(stand.set_body_mode("real"), "切真人（写实蒙皮兵）")
	_expect(String(stand.get("body_mode")) == "real", "模式记录为 real")
	_expect(stand.set_body_mode("classic"), "切原版（程序化方盒兵）")
	_expect(String(stand.get("body_mode")) == "classic", "模式记录为 classic")
	_expect(not stand.set_body_mode("nonsense"), "未知模式被拒绝")
	_expect(stand.set_body_mode("real"), "切回真人")

	booth.open()
	booth.apply_current_character()
	_expect(booth.is_open(), "无玩家时套用当前角色不崩")
	booth.bind_stand(stand)
	booth.close()

	# 面板不绑人偶也不能崩：main 里重建地图时才可能拿到空引用。
	var bare: CanvasLayer = CharacterBoothScript.new()
	add_child(bare)
	bare.setup(null, null)
	bare.open()
	bare.close()
	_expect(not bare.is_open(), "空人偶也能开关")


	# ---- 射击命中断言：展示台现在是可打靶的 StaticBody 碰撞体 ----
	var shoot_stand: Node3D = CharacterStandScript.new()
	shoot_stand.name = "ShootStand"
	add_child(shoot_stand)
	shoot_stand.setup(CharacterStandScript.default_showcase_cfg())
	# 碰撞体要等一个物理帧才进物理空间，射线查询前必须等 physics_frame。
	await get_tree().physics_frame
	await get_tree().physics_frame
	_expect(shoot_stand is StaticBody3D, "展示台是 StaticBody3D")
	_expect(int(shoot_stand.collision_layer) == 4, "碰撞层=4（敌人层）")
	_expect(shoot_stand.has_method("take_hit") and shoot_stand.has_method("take_damage_at") \
		and shoot_stand.has_method("get_loadout"), "受击/护甲接口齐全")
	var slo = shoot_stand.get_loadout()
	_expect(slo.covers("chest") and slo.covers("head"), "默认 vest+helmet 覆盖胸/头")
	_expect(not slo.covers("legs"), "默认不护腿")

	# 真实射线必须打到展示台本体。
	var space: PhysicsDirectSpaceState3D = shoot_stand.get_world_3d().direct_space_state
	var from := shoot_stand.global_position + Vector3(0.0, 1.2, 6.0)
	var to := shoot_stand.global_position + Vector3(0.0, 1.2, 0.0)
	var ray := PhysicsRayQueryParameters3D.create(from, to, 1 | 4)
	var rhit: Dictionary = space.intersect_ray(ray)
	_expect(not rhit.is_empty() and rhit.get("collider") == shoot_stand, "射线命中展示台")

	# 命中即倒、1.6 秒复位；护甲挡下(amount=0)不倒。
	var hinge: Node3D = shoot_stand.get_node("Hinge")
	var hits := [0]
	shoot_stand.hit.connect(func(_head: bool) -> void: hits[0] += 1)
	shoot_stand.take_hit(0.0, "torso")
	await get_tree().create_timer(0.2).timeout
	_expect(absf(hinge.rotation.x) < 0.05 and hits[0] == 0, "挡下不倒不发信号")
	shoot_stand.take_damage_at(10.0, shoot_stand.global_position + Vector3(0.0, 1.6, 0.0))
	await get_tree().create_timer(0.3).timeout
	_expect(absf(hinge.rotation.x) > 1.0 and hits[0] == 1, "头部命中即倒")
	await get_tree().create_timer(1.9).timeout
	_expect(absf(hinge.rotation.x) < 0.05, "1.6 秒后复位")

	# _rebuild 不得删碰撞体：换装/切模式后碰撞与受击接口仍在。
	shoot_stand.apply_cfg(CharacterStandScript.default_showcase_cfg())
	_expect(shoot_stand.get_node_or_null("Hinge") != null, "换装后铰链仍在")
	var shapes := shoot_stand.find_children("*", "CollisionShape3D", true, false)
	_expect(not shapes.is_empty(), "换装后碰撞形状仍在")
	_expect(shoot_stand.has_method("take_hit"), "换装后受击接口仍在")
	print("BOOTH: 完成，异常=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)
