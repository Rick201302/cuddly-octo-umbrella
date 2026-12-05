"""一次性补丁：翻转式 / 叠装式组合瞄具（滚轮切倍率，模型留接口）。"""

import io

MISS = []


def patch(path, old, new, label):
    text = io.open(path, encoding="utf-8").read()
    if old not in text:
        MISS.append(label)
        print("MISS", label)
        return
    io.open(path, "w", encoding="utf-8", newline="\n").write(text.replace(old, new, 1))
    print("OK", label)


# ---------------- 1) Optics 数据：两把变倍镜换成翻转 / 叠装 ----------------
path_optics = "scripts/weapons/optics.gd"
text = io.open(path_optics, encoding="utf-8").read()
start = text.index('\t{\n\t\t"id": "lpvo_1_4",')
end = text.index("\n]\n", start) + 1  # 指向收尾的 ']'
new_entries = '''	{
		"id": "flip_1_3",
		"name": "Sig Sauer ROMEO8T + Juliet3 3×",
		"kind": "scope",
		# 翻转式：1 倍全息 + 3 倍放大镜。kind 仍是 scope —— 开镜走倍镜管线
		# （画中画/灵敏度/收枪），具体哪套光路由 modes 里的当前档决定。
		"zoom": 3.0,
		"sight_height": 0.104,
		"window_pos": Vector3(0.0, 0.118, -0.06),
		"window_radius": 0.024,
		"reticle": "none",
		"hidden_gun": false,
		"modes": [
			{"name": "全息 1×", "zoom": 1.0, "reticle": "holo_box", "model": "holo", "sight_dy": 0.0, "dz": -0.03},
			# 3 倍档不叠准星：全息分划在放大镜前面，镜内只该看到放大画面。
			{"name": "3× 翻转", "zoom": 3.0, "reticle": "none", "model": "scope", "sight_dy": 0.0, "dz": 0.05},
		],
	},
	{
		"id": "stack_1_6",
		"name": "Aimpoint COMPM4 + 6× 叠装",
		"kind": "scope",
		# 上下叠装：上面筒状红点（1 倍）、下面 6 倍镜。红点比主光轴高 5cm，
		# 开镜到红点档时枪整体下压 5cm，红点才会落在屏幕中心。
		"zoom": 6.0,
		"sight_height": 0.112,
		"window_pos": Vector3(0.0, 0.130, -0.06),
		"window_radius": 0.026,
		"reticle": "mil_cross",
		"hidden_gun": false,
		"modes": [
			{"name": "筒状红点 1×", "zoom": 1.0, "reticle": "dot", "model": "tube_dot", "sight_dy": 0.05, "dz": 0.0},
			{"name": "6× 镜", "zoom": 6.0, "reticle": "mil_cross", "model": "scope", "sight_dy": 0.0, "dz": 0.0},
		],
	},
'''
io.open(path_optics, "w", encoding="utf-8", newline="\n").write(
    text[:start] + new_entries + text[end:]
)
print("OK optics data")

patch(
    path_optics,
    '''static func is_zoomable(id: String) -> bool:
	var span: Vector2 = zoom_range(id)
	return span.y > span.x
''',
    '''static func is_zoomable(id: String) -> bool:
	var span: Vector2 = zoom_range(id)
	if span.y > span.x:
		return true
	return is_multi_mode(id)


## 组合瞄具（翻转 / 叠装）的档位表。没有 modes 的瞄具返回空数组。
static func modes_of(id: String) -> Array:
	var d: Dictionary = by_id(id)
	if not d.has("modes"):
		return []
	return d["modes"]


static func is_multi_mode(id: String) -> bool:
	return modes_of(id).size() >= 2


static func mode_count(id: String) -> int:
	return modes_of(id).size()


## 取第 index 档的数据；越界时夹到有效档位，空表返回空字典。
static func mode_of(id: String, index: int) -> Dictionary:
	var modes: Array = modes_of(id)
	if modes.is_empty():
		return {}
	return modes[clampi(index, 0, modes.size() - 1)]


static func mode_zoom(id: String, index: int) -> float:
	var mode: Dictionary = mode_of(id, index)
	if mode.is_empty():
		return zoom_of(id)
	return maxf(1.0, float(mode.get("zoom", 1.0)))


static func mode_reticle(id: String, index: int) -> String:
	var mode: Dictionary = mode_of(id, index)
	if mode.is_empty():
		return reticle_of(id)
	return String(mode.get("reticle", reticle_of(id)))


## 该档光轴相对主光轴的垂直偏移（>0 = 更高）。
static func mode_sight_dy(id: String, index: int) -> float:
	var mode: Dictionary = mode_of(id, index)
	if mode.is_empty():
		return 0.0
	return float(mode.get("sight_dy", 0.0))


## 该档是否走倍镜画中画（组合瞄具的 1 倍档不走）。
static func mode_is_scoped(id: String, index: int) -> bool:
	if not is_multi_mode(id):
		return true
	var mode: Dictionary = mode_of(id, index)
	return String(mode.get("model", "scope")) == "scope"
''',
    "optics mode api",
)

# ---------------- 2) Items：真实名字 ----------------
patch(
    "scripts/game/items.gd",
    '''	{"id": "lpvo_1_4", "name": "1-4 倍变倍镜", "slot": "optic", "price": 1180,
		"desc": "开镜 1 倍，滚轮推到 4 倍；近中距离都能打。"},
	{"id": "scope_3_9", "name": "3-9 倍变倍镜", "slot": "optic", "price": 1680,
		"desc": "开镜 3 倍，滚轮推到 9 倍；望远与覆盖都可调。"},''',
    '''	{"id": "flip_1_3", "name": "Sig Sauer ROMEO8T + Juliet3 3×", "slot": "optic", "price": 1580,
		"desc": "全息 + 3 倍翻转：开镜滚轮翻起/放倒放大镜，3 倍档不叠准星。"},
	{"id": "stack_1_6", "name": "Aimpoint COMPM4 + 6× 叠装", "slot": "optic", "price": 1980,
		"desc": "上面筒状红点、下面 6 倍镜；开镜滚轮切换两套光路。"},''',
    "items attachments",
)

# ---------------- 3) WeaponModel：组合瞄具先交给 OpticModels ----------------
patch(
    "scripts/weapons/weapon_model.gd",
    '''	var win: Vector3 = optic["window_pos"]
	var pos := Vector3(win.x + off.x, h, win.z + off.z)
	var r: float = optic["window_radius"]
''',
    '''	var win: Vector3 = optic["window_pos"]
	var pos := Vector3(win.x + off.x, h, win.z + off.z)
	var r: float = optic["window_radius"]

	# 翻转 / 叠装这类组合瞄具由 OpticModels 装配（模型要换的话只改那个文件）。
	if Optics.is_multi_mode(def.optic):
		OpticModels.build(b, root, def, pos, r)
		return
''',
    "wm composite hook",
)

# ---------------- 4) WeaponController：档位状态 + 倍率/准星/光轴 ----------------
path_wc = "scripts/weapons/weapon_controller.gd"
patch(
    path_wc,
    '''## 变倍镜当前的倍率。定倍镜不用它（每次走 Optics.zoom_of），换镜时按新镜重置。
var zoom_level := 0.0''',
    '''## 变倍镜当前的倍率。定倍镜不用它（每次走 Optics.zoom_of），换镜时按新镜重置。
var zoom_level := 0.0
## 组合瞄具（翻转 / 叠装）当前档位：0 = 1 倍那套，1 = 放大镜那套。
var mode_index := 0''',
    "wc mode field",
)

patch(
    path_wc,
    '''func is_zoomable() -> bool:
	var span := optic_zoom_range()
	return span.y > span.x
''',
    '''func is_zoomable() -> bool:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return false
	return Optics.is_zoomable(String(defs[index].optic))


func mode_count() -> int:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return 0
	return Optics.mode_count(String(defs[index].optic))


## 当前档位是否走倍镜画中画（组合瞄具的 1 倍档不走）。
func scope_mode_active() -> bool:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return true
	if not Optics.is_multi_mode(String(defs[index].optic)):
		return true
	return Optics.mode_is_scoped(String(defs[index].optic), mode_index)


func effective_reticle() -> String:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return "dot"
	var optic_id := String(defs[index].optic)
	if Optics.is_multi_mode(optic_id):
		return Optics.mode_reticle(optic_id, mode_index)
	return Optics.reticle_of(optic_id)


## 当前档位相对主光轴的高度偏移（叠装的红点比 6 倍镜高）。
func effective_sight_dy() -> float:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return 0.0
	var optic_id := String(defs[index].optic)
	if not Optics.is_multi_mode(optic_id):
		return 0.0
	return Optics.mode_sight_dy(optic_id, mode_index)
''',
    "wc mode api",
)

patch(
    path_wc,
    '''func effective_zoom() -> float:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return 1.0
	var span := optic_zoom_range()
	if span == Vector2.ZERO:
		return maxf(1.0, Optics.zoom_of(String(defs[index].optic)))
	return clampf(zoom_level, span.x, span.y)
''',
    '''func effective_zoom() -> float:
	if defs.is_empty() or index < 0 or index >= defs.size():
		return 1.0
	var optic_id := String(defs[index].optic)
	if Optics.is_multi_mode(optic_id):
		return Optics.mode_zoom(optic_id, mode_index)
	var span := optic_zoom_range()
	if span == Vector2.ZERO:
		return maxf(1.0, Optics.zoom_of(optic_id))
	return clampf(zoom_level, span.x, span.y)
''',
    "wc effective zoom",
)

patch(
    path_wc,
    '''func adjust_zoom(dir: int) -> bool:
	var span := optic_zoom_range()
	if span.y <= span.x or dir == 0:
		return false
	var next := clampf(zoom_level + float(dir), span.x, span.y)
	if is_equal_approx(next, zoom_level):
		return false
	zoom_level = next
	return true
''',
    '''func adjust_zoom(dir: int) -> bool:
	if dir == 0 or defs.is_empty() or index < 0 or index >= defs.size():
		return false
	var optic_id := String(defs[index].optic)
	if Optics.is_multi_mode(optic_id):
		var count := Optics.mode_count(optic_id)
		mode_index = posmod(mode_index + dir, count)
		return true
	var span := optic_zoom_range()
	if span.y <= span.x:
		return false
	var next := clampf(zoom_level + float(dir), span.x, span.y)
	if is_equal_approx(next, zoom_level):
		return false
	zoom_level = next
	return true
''',
    "wc adjust zoom",
)

patch(
    path_wc,
    '''func _reset_zoom(optic_id: String) -> void:
	var span: Vector2 = Optics.zoom_range(optic_id)
	zoom_level = span.x if span.y > span.x else maxf(1.0, Optics.zoom_of(optic_id))
''',
    '''func _reset_zoom(optic_id: String) -> void:
	mode_index = 0
	var span: Vector2 = Optics.zoom_range(optic_id)
	zoom_level = span.x if span.y > span.x else maxf(1.0, Optics.zoom_of(optic_id))
''',
    "wc reset zoom",
)

patch(
    path_wc,
    '''	var target_pos: Vector3 = def.hip_pos.lerp(def.ads_pos, _ads_blend)''',
    '''	var target_pos: Vector3 = def.hip_pos.lerp(def.ads_pos, _ads_blend)
	# 叠装瞄具的红点比主光轴高：开镜到那一档时把枪整体下压，红点才落在屏幕中心。
	target_pos.y -= effective_sight_dy() * _ads_blend''',
    "wc pose sight offset",
)

patch(
    path_wc,
    '''func is_scoped() -> bool:''',
    '''func is_scoped() -> bool:
	# 组合瞄具的 1 倍档不算"镜内"：那里走红点/全息，不遮挡视野。
''',
    "wc is_scoped marker",
)

patch(
    path_wc,
    '''	return _ads_blend > SCOPE_BLEND and Optics.is_scope_optic(def.optic)''',
    '''	return _ads_blend > SCOPE_BLEND and Optics.is_scope_optic(def.optic) and scope_mode_active()''',
    "wc is_scoped body",
)

# ADS 的 fov：1 倍档不要按倍镜收窄
patch(
    path_wc,
    '''		if Optics.is_scope_optic(def.optic):''',
    '''		if Optics.is_scope_optic(def.optic) and scope_mode_active():''',
    "wc ads fov condition",
)

# ---------------- 5) HUD：分划按当前档位 ----------------
patch(
    "scripts/ui/hud.gd",
    '''		style = Optics.reticle_of(optic)''',
    '''		# 组合瞄具的每一档准星不同（3 倍档无分划、叠装切红点/密位），取当前档。
		style = w.effective_reticle()''',
    "hud reticle",
)

# ---------------- 6) 滚轮：不再切枪，只切倍率 ----------------
patch(
    "scripts/player/player.gd",
    '''		# 开镜且装的是变倍镜时，滚轮推倍率；其它情况（含定倍镜）仍然是切枪。
		var zooming := weapon != null and weapon.is_zoomable() and Input.is_action_pressed("aim")
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			if zooming and weapon.adjust_zoom(1):
				get_viewport().set_input_as_handled()
			else:
				weapon.cycle(-1)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			if zooming and weapon.adjust_zoom(-1):
				get_viewport().set_input_as_handled()
			else:
				weapon.cycle(1)''',
    '''		# 滚轮不再切枪：只在开镜、且瞄具可翻倍/翻档时改倍率，其余情况滚轮什么都不做。
		if weapon != null and weapon.is_zoomable() and Input.is_action_pressed("aim"):
			if event.button_index == MOUSE_BUTTON_WHEEL_UP:
				if weapon.adjust_zoom(1):
					get_viewport().set_input_as_handled()
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				if weapon.adjust_zoom(-1):
					get_viewport().set_input_as_handled()''',
    "player wheel",
)

# ---------------- 7) 升级树：两把组合瞄具 ----------------
patch(
    "scripts/game/progression.gd",
    '''	{"id": "opt_scope6x", "name": "8 倍镜", "desc": "解锁 Vortex Razor 8 倍镜", "cost": 3, "needs": "opt_scope4x", "tier": 4,
		"kind": "attachment", "target": "scope6x"},''',
    '''	{"id": "opt_scope6x", "name": "8 倍镜", "desc": "解锁 Vortex Razor 8 倍镜", "cost": 3, "needs": "opt_scope4x", "tier": 4,
		"kind": "attachment", "target": "scope6x"},
	{"id": "opt_flip", "name": "翻转瞄具", "desc": "解锁全息 + 3 倍翻转瞄具", "cost": 3, "needs": "opt_holo", "tier": 4,
		"kind": "attachment", "target": "flip_1_3"},
	{"id": "opt_stack", "name": "叠装瞄具", "desc": "解锁红点 + 6 倍上下叠装瞄具", "cost": 4, "needs": "opt_scope4x", "tier": 5,
		"kind": "attachment", "target": "stack_1_6"},''',
    "progression nodes",
)

print("MISSES:", MISS)
