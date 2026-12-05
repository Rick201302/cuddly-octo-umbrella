"""一次性补丁：内置配装（不可删除/覆盖）+ 部署台配装页标注。"""

import io


def patch(path, old, new):
    text = io.open(path, encoding="utf-8").read()
    if old not in text:
        print("MISS", path, repr(old.splitlines()[0][:70]))
        return False
    io.open(path, "w", encoding="utf-8", newline="\n").write(text.replace(old, new, 1))
    print("OK", path)
    return True


BUILTIN = '''## 内置配装：写死在代码里，任何存档都能读到，不可删除、不可被同名覆盖。
## 只用初始武器（ar15 / smg / pistol）与常见配件：没买断的配件/护具在读取时会被
## equip_attachment / set_* 的资格校验静默跳过，不会白送装备。
const BUILTIN_LOADOUT_PRESETS: Array[Dictionary] = [
	{
		"name": "突击 · 均衡",
		"weapons": {"large1": "ar15", "large2": "smg", "sidearm": "pistol"},
		"ammo": {
			"large1": {"type": "M193", "magazines": 5, "loose": 3},
			"large2": {"type": "FMJ", "magazines": 4, "loose": 3},
			"sidearm": {"type": "FMJ", "magazines": 3, "loose": 0},
		},
		"attachments": {"ar15": {"optic": "reddot_micro", "muzzle": "flash_hider",
			"grip": "vertical", "mag": "extended"}},
		"carrier_id": "carrier_light", "plate_material": "ceramic", "plate_level": 3,
		"plate_parts": ["chest", "back"], "helmet_id": "helmet_2",
		"mask_id": "mask_none", "headset_id": "headset_1", "rig_id": "rig_light",
		"throwables": {"grenade": 2, "smoke": 1},
		"medical": {"medkit": 2, "bandage": 4, "hemostatic": 1},
		"support_carry": 0, "device": "", "carried_optics": [],
	},
	{
		"name": "近战 · 清房",
		"weapons": {"large1": "smg", "large2": "smg", "sidearm": "pistol"},
		"ammo": {
			"large1": {"type": "FMJ", "magazines": 5, "loose": 4},
			"large2": {"type": "FMJ", "magazines": 4, "loose": 2},
			"sidearm": {"type": "FMJ", "magazines": 3, "loose": 0},
		},
		"attachments": {"smg": {"optic": "reddot_micro", "muzzle": "suppressor",
			"grip": "angled", "stock": "light"}},
		"carrier_id": "carrier_light", "plate_material": "ceramic", "plate_level": 2,
		"plate_parts": ["chest"], "helmet_id": "helmet_1",
		"mask_id": "mask_none", "headset_id": "headset_1", "rig_id": "rig_light",
		"throwables": {"smoke": 2, "grenade": 1},
		"medical": {"bandage": 6, "painkiller": 2},
		"support_carry": 0, "device": "", "carried_optics": [],
	},
	{
		"name": "远射 · 精确",
		"weapons": {"large1": "ar15", "large2": "smg", "sidearm": "pistol"},
		"ammo": {
			"large1": {"type": "M193", "magazines": 6, "loose": 2},
			"large2": {"type": "FMJ", "magazines": 3, "loose": 2},
			"sidearm": {"type": "FMJ", "magazines": 3, "loose": 0},
		},
		"attachments": {"ar15": {"optic": "scope4x", "muzzle": "suppressor",
			"stock": "heavy", "barrel": "barrel_long", "grip": "vertical"}},
		"carrier_id": "carrier_light", "plate_material": "ceramic", "plate_level": 3,
		"plate_parts": ["chest", "back"], "helmet_id": "helmet_2",
		"mask_id": "mask_none", "headset_id": "headset_1", "rig_id": "rig_light",
		"throwables": {"smoke": 2},
		"medical": {"medkit": 1, "bandage": 3, "splint": 1},
		"support_carry": 0, "device": "", "carried_optics": [],
	},
	{
		"name": "轻装 · 侦察",
		"weapons": {"large1": "smg", "large2": "smg", "sidearm": "pistol"},
		"ammo": {
			"large1": {"type": "FMJ", "magazines": 4, "loose": 2},
			"large2": {"type": "FMJ", "magazines": 2, "loose": 1},
			"sidearm": {"type": "FMJ", "magazines": 2, "loose": 0},
		},
		"attachments": {"smg": {"optic": "reddot_micro", "muzzle": "suppressor",
			"light": "light_tac"}},
		"carrier_id": "carrier_none", "plate_material": "", "plate_level": 0,
		"plate_parts": [], "helmet_id": "helmet_none",
		"mask_id": "mask_none", "headset_id": "headset_2", "rig_id": "rig_none",
		"throwables": {"smoke": 1},
		"medical": {"bandage": 3, "adrenaline": 1},
		"support_carry": 0, "device": "nvg_standard", "carried_optics": [],
	},
]


## 内置配装的名字（排在用户配装前面）。
func builtin_preset_names() -> Array[String]:
	var names: Array[String] = []
	for entry in BUILTIN_LOADOUT_PRESETS:
		names.append(String(entry.get("name", "")))
	return names


func is_builtin_preset(preset_name: String) -> bool:
	return preset_name in builtin_preset_names()


func builtin_preset_entry(preset_name: String) -> Dictionary:
	for entry in BUILTIN_LOADOUT_PRESETS:
		if String(entry.get("name", "")) == preset_name:
			return (entry as Dictionary).duplicate(true)
	return {}


'''


# 1) 插入内置配装常量与辅助函数（放在配装路径常量之前）
patch(
    "scripts/game/game_state.gd",
    'const LOADOUT_PRESET_PATH := "user://loadout_presets.json"',
    BUILTIN + 'const LOADOUT_PRESET_PATH := "user://loadout_presets.json"',
)

# 2) 保存：内置名字拒绝覆盖
patch(
    "scripts/game/game_state.gd",
    '''	var clean_name := preset_name.strip_edges()
	if clean_name == "":
		clean_name = "默认"
	var presets := _read_presets()''',
    '''	var clean_name := preset_name.strip_edges()
	if clean_name == "":
		clean_name = "默认"
	# 内置配装不可覆盖：同名保存直接拒绝，避免把写死的那套改掉又说不清来源。
	if is_builtin_preset(clean_name):
		return false
	var presets := _read_presets()''',
)

# 3) 列表：内置排前面
patch(
    "scripts/game/game_state.gd",
    '''func list_loadout_presets() -> Array[String]:
	var out: Array[String] = []
	for item in _read_presets():''',
    '''func list_loadout_presets() -> Array[String]:
	var out: Array[String] = builtin_preset_names()
	for item in _read_presets():''',
)

# 4) 读取：内置优先，直接喂给同一套应用逻辑
patch(
    "scripts/game/game_state.gd",
    '''func load_loadout_preset(preset_name := "") -> Dictionary:
	var presets := _read_presets()
	var entry: Dictionary = {}''',
    '''func load_loadout_preset(preset_name := "") -> Dictionary:
	var presets := _read_presets()
	var entry: Dictionary = builtin_preset_entry(preset_name)''',
)

# 5) 删除/重命名：内置拒绝
patch(
    "scripts/game/game_state.gd",
    '''func delete_loadout_preset(preset_name: String) -> bool:
	var presets := _read_presets()''',
    '''func delete_loadout_preset(preset_name: String) -> bool:
	if is_builtin_preset(preset_name):
		return false
	var presets := _read_presets()''',
)
patch(
    "scripts/game/game_state.gd",
    '''	var clean_old := old_name.strip_edges()
	var clean_new := new_name.strip_edges()
	if clean_new == "" or clean_new == clean_old:
		return false''',
    '''	var clean_old := old_name.strip_edges()
	var clean_new := new_name.strip_edges()
	if clean_new == "" or clean_new == clean_old or is_builtin_preset(clean_old) \\
			or is_builtin_preset(clean_new):
		return false''',
)
