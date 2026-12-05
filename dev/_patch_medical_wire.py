"""一次性补丁：医疗携带系统（胸挂容量 + 占位 + 重量 + 负重倍率）。"""

import io


def patch(path, old, new):
    text = io.open(path, encoding="utf-8").read()
    if old not in text:
        print("MISS", path, old.splitlines()[0][:60])
        return
    io.open(path, "w", encoding="utf-8", newline="\n").write(text.replace(old, new, 1))
    print("OK", path)


# 1) GameState：容量、占位、重量、倍率
patch(
    "scripts/game/game_state.gd",
    '''## 医疗消耗品单次可携带上限。数据缺失时回退 6，保证部署台加号总能按一个有限值禁用。
func medical_stack_max(id: String) -> int:
	var stack := int(Items.consumable(id).get("stack_max", 6))
	return stack if stack > 0 else 6
''',
    '''## 医疗消耗品单次可携带上限。数据缺失时回退 6，保证部署台加号总能按一个有限值禁用。
func medical_stack_max(id: String) -> int:
	var stack := int(Items.consumable(id).get("stack_max", 6))
	return stack if stack > 0 else 6


## 胸挂给的医疗携带总容量（按"占位格"算，不是件数）：无胸挂 4 / 轻型 10 / 重型 18。
func max_medical_carry() -> int:
	var rig := Items.rig(rig_id)
	return maxi(1, int(rig.get("max_medical", 6)))


## 单件医疗物资占几个位。按现实体积 + 实用度给：血袋最占地方，绷带/止痛药最省。
func medical_carry_size(id: String) -> int:
	var size := int(Items.consumable(id).get("carry_size", 1))
	return clampi(size, 1, 4)


## 当前已经占用的医疗容量。
func medical_carry_used() -> int:
	var used := 0
	for raw_id in MEDICAL_IDS:
		used += int(deployed_medical.get(raw_id, 0)) * medical_carry_size(String(raw_id))
	return used


func medical_carry_left() -> int:
	return maxi(0, max_medical_carry() - medical_carry_used())


## 这一件还塞不塞得下（delta<=0 永远算可以）。
func can_take_medical(id: String, delta: int = 1) -> bool:
	if not MEDICAL_IDS.has(id):
		return false
	if delta <= 0:
		return true
	return medical_carry_size(id) * delta <= medical_carry_left()


## 统一入口：夹在 [0, 单件上限] 与胸挂剩余容量之内；返回是否真的改了数量。
func set_medical_count(id: String, count: int) -> bool:
	if not MEDICAL_IDS.has(id):
		return false
	var current := int(deployed_medical.get(id, 0))
	var next := clampi(count, 0, medical_stack_max(id))
	if next > current:
		var size := medical_carry_size(id)
		var max_add := int(floor(float(medical_carry_left()) / float(size)))
		next = mini(next, current + max_add)
	if next == current:
		return false
	deployed_medical[id] = next
	return true


## 医疗物资总重量（kg）。进 Loadout.total_weight()，和弹药一样按件累加。
func medical_carry_weight() -> float:
	var weight := 0.0
	for raw_id in MEDICAL_IDS:
		var n := int(deployed_medical.get(raw_id, 0))
		if n > 0:
			weight += float(n) * float(Items.consumable(String(raw_id)).get("weight", 0.1))
	return weight


## 医疗带得越满越沉：按"占胸挂容量的比例"给移速/体力倍率，最低 0.80。
func medical_load_mult() -> float:
	var cap := max_medical_carry()
	if cap <= 0:
		return 1.0
	var ratio := clampf(float(medical_carry_used()) / float(cap), 0.0, 1.0)
	return maxf(0.80, 1.0 - 0.20 * ratio)
''',
)

# 2) Loadout：医疗重量
patch(
    "scripts/combat/loadout.gd",
    '''		for item_id in GearDefs.deployable_ids():
			weight += float(GameState.item_count(String(item_id))) * GearDefs.weight(String(item_id))
	return weight''',
    '''		for item_id in GearDefs.deployable_ids():
			weight += float(GameState.item_count(String(item_id))) * GearDefs.weight(String(item_id))
		# 医疗物资也压在身上：血袋 1.2kg、急救包 0.35kg，带满胸挂明显变沉。
		weight += GameState.medical_carry_weight()
	return weight''',
)

# 3) Player：移速 / 体力上限 / 体力回复 各乘一次医疗负重倍率
patch(
    "scripts/player/player.gd",
    '''	speed *= GameState.support_carry_speed_mult()''',
    '''	speed *= GameState.support_carry_speed_mult()
	speed *= GameState.medical_load_mult()''',
)
patch(
    "scripts/player/player.gd",
    '''	return max_stamina * GameState.support_carry_load_mult()''',
    '''	return max_stamina * GameState.support_carry_load_mult() * GameState.medical_load_mult()''',
)
patch(
    "scripts/player/player.gd",
    '''			regen *= GameState.support_carry_load_mult()''',
    '''			regen *= GameState.support_carry_load_mult()
			regen *= GameState.medical_load_mult()''',
)

# 4) 部署台医疗页：显示占用 + 加号受胸挂容量限制
patch(
    "scripts/ui/deploy_screen.gd",
    '''func _build_medical_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("医疗物资"))
	for id: String in GameState.MEDICAL_IDS:''',
    '''func _build_medical_section(parent: VBoxContainer) -> void:
	parent.add_child(_section_label("医疗物资"))
	parent.add_child(_small_label("携带 %d / %d　（每件按体积占位）" % [
		GameState.medical_carry_used(), GameState.max_medical_carry()]))
	for id: String in GameState.MEDICAL_IDS:''',
)
patch(
    "scripts/ui/deploy_screen.gd",
    '''		plus.disabled = count >= GameState.medical_stack_max(id) or not available''',
    '''		plus.disabled = count >= GameState.medical_stack_max(id) or not available \\
				or not GameState.can_take_medical(id)''',
)
patch(
    "scripts/ui/deploy_screen.gd",
    '''	var next: int = clampi(int(GameState.deployed_medical.get(id, 0)) + delta,
		0, GameState.medical_stack_max(id))
	GameState.deployed_medical[id] = next
	_rebuild_content()''',
    '''	GameState.set_medical_count(id, int(GameState.deployed_medical.get(id, 0)) + delta)
	_rebuild_content()''',
)
