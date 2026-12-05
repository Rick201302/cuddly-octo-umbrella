class_name DeployedObject
extends StaticBody3D

## 部署物基类。骨架照 JammerDevice：程序化几何 + collision_layer=1 + 组 + 静态注册表。
## 三个子类只覆写 _build_collision() / _build_visual()，需要时再覆写 _on_triggered()。

var def_id := ""
var team := "player"
var hp := 1.0
var max_hp := 1.0
var armed := true
## 给界面层用的附加数据（地雷的武装倒计时、铁丝网的剩余节数等）。
var extra: Dictionary = {}
## 联机镜像：客户端上的纯表现副本。主机权威结算，镜像不自己触发/扣血。
var visual_only := false
## 主机分配的同步编号；0 表示单机，或还没登记进 Net 的映射。
var net_id := 0


func setup(id: String, owner_team: String) -> void:
	def_id = id
	team = owner_team
	var entry := GearDefs.def(id)
	max_hp = maxf(1.0, float(entry.get("max_hp", 1.0)))
	hp = max_hp
	collision_layer = GearDefs.COLLISION_LAYER
	collision_mask = 0
	_build_collision()


func _ready() -> void:
	add_to_group("deployed_objects")
	var visual := _build_visual()
	if visual != null:
		add_child(visual)
	DeployField.register(self)


## 子类覆写：加 CollisionShape3D。
func _build_collision() -> void:
	pass


## 子类覆写：返回一个 Node3D 视觉体，基类负责挂上去。
func _build_visual() -> Node3D:
	return null


## 子弹/爆炸打上来时由武器控制器调用；返回 true 表示这一下被吃掉。
func take_damage(amount: float) -> bool:
	# 客户端镜像不结算伤害：扣血、引爆都由主机算完再下发，
	# 否则本地子弹会把镜像打成"半血还站着"的样子。
	if visual_only:
		return false
	if amount <= 0.0 or hp <= 0.0:
		return false
	hp = maxf(0.0, hp - amount)
	extra["hp"] = hp
	if hp <= 0.0:
		_destroy()
	# 放在 _destroy() 之后：地雷要靠 _on_destroyed 标出的 detonated 一起上报，
	# 节点本身还要等 0.2 秒才真的释放，这时读字段仍然安全。
	_report_net_state()
	return true


## 把主机下发的状态写回本端实例。子类覆写处理各自的字段：
## 铁丝网按进度剪节、地雷收到引爆只播特效不重复结算伤害。
func apply_net_state(new_hp: float, new_armed: bool, cut_progress: float, detonated: bool,
		power := -1.0) -> void:
	var was_alive := is_alive()
	hp = clampf(new_hp, 0.0, max_hp)
	extra["hp"] = hp
	armed = new_armed
	extra["cut_progress"] = clampf(cut_progress, 0.0, 1.0)
	if power >= 0.0:
		apply_net_power(power)
	if detonated:
		# 只有"活着收到引爆"才播；主机本端已经销毁过的不再重播。
		if was_alive:
			play_net_detonation()
		return
	if hp <= 0.0 and was_alive:
		_destroy()


## 有电量概念的子类（摄像头）覆写；-1 表示这一类没有电量，状态包里就不带。
func net_power() -> float:
	return -1.0


## 客户端写回主机下发的电量比例；默认什么也不做。
func apply_net_power(_ratio: float) -> void:
	pass


## 联机收到"已引爆"时只播表现。基类没有爆炸特效，直接走自毁。
func play_net_detonation() -> void:
	_destroy()


## 给 Net 用的剪切进度。默认读 extra，铁丝网覆写成"已剪节数 / 总节数"。
func net_cut_progress() -> float:
	return clampf(float(extra.get("cut_progress", 0.0)), 0.0, 1.0)


## 主机本地结算后把状态发给所有端；客户端只把剪切/武装进度报给主机。
## 单机（net_id == 0 或没联机）直接返回，不产生任何 RPC。
func _report_net_state() -> void:
	if net_id <= 0 or not Net.online():
		return
	Net.report_deploy_state(net_id, hp, armed, net_cut_progress(),
		bool(extra.get("detonated", false)), net_power())


func is_alive() -> bool:
	return hp > 0.0


## 前端读这一个字典就够画血条/提示，不用认识子类。
func info() -> Dictionary:
	return {
		"id": def_id,
		"name": GearDefs.display_name(def_id),
		"team": team,
		"hp": hp,
		"max_hp": max_hp,
		"armed": armed,
		"extra": extra.duplicate(true),
	}


## 统一的自毁：先注销注册表，再让子类收尾，最后延迟释放（清理帧内还在读的引用）。
func _destroy() -> void:
	DeployField.unregister(self)
	_on_destroyed()
	visible = false
	collision_layer = 0
	var timer := get_tree().create_timer(0.2)
	timer.timeout.connect(queue_free)


## 子类覆写：爆炸、断线、掉电等收尾动作。
func _on_destroyed() -> void:
	pass


## 断线钳剪这一刀能剪吗？默认不可剪（地雷、摄像头都返回 false）。
func can_cut() -> bool:
	return false
