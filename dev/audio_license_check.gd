extends Node

## 随包音频授权自检：旧遗留枪声已移除、39 把枪声池稳定、回退桶/消音/装填/脚步全部落在已核实的 CC0 素材上。
## 用法: godot --headless --path . res://dev/audio_license_check.tscn

var _pass := 0
var _fail := 0

const GUN_IDS := ["ar15", "akm", "ak74", "scar_l", "g36c", "dmr", "svd", "m110", "m24", "m249", "rpk", "hk416", "mcx", "fal", "smg", "mp7", "m4s90", "aa12", "hk416x", "dmrx", "ump45x", "ash12", "spas12", "m40a5", "pistol", "glock17", "m1911", "p320", "deagle", "ak47", "ak74m", "ak12", "qbz95", "qjb95", "qbz191", "qbz192", "qbu191", "vector", "ump45"]
const LEGACY_FILES := [
	"bolt_shot_1.wav", "bolt_shot_2.wav", "bolt_shot_3.wav",
	"sks_shot_1.wav", "sks_shot_2.wav", "sks_shot_3.wav",
	"cz52_shot_1.wav", "cz52_shot_2.wav", "cz52_shot_3.wav", "shotgun_real_1.wav",
	"rifle_shot_1.wav", "rifle_shot_2.wav", "rifle_shot_3.wav", "rifle_shot_4.wav",
	"pistol_shot_1.wav", "pistol_shot_2.wav", "pistol_shot_3.wav", "pistol_shot_4.wav",
	"sniper_shot_1.wav", "sniper_shot_2.wav", "sniper_shot_3.wav", "sniper_shot_4.wav",
	"shotgun_shot_1.wav",
	"footstep_1.ogg", "footstep_2.ogg", "footstep_3.ogg", "footstep_4.ogg",
]
const ALIASES := {
	"m4a1": "ar15", "scar": "scar_l", "g36": "g36c", "m14": "dmr",
	"m870": "m4s90", "m9": "pistol", "g17": "glock17", "mp5": "smg",
}
## smg / pistol 同时是正式枪 id，保留各自唯一枪声（1 条）；其余为通用/敌方回退桶。
const FALLBACK_SIZES := {
	"rifle": 3, "smg": 1, "pistol": 1, "sniper": 3, "shotgun": 3, "enemy_shot": 4,
}
const SUPP_SIZES := {"rifle": 2, "smg": 3, "pistol": 3, "sniper": 2, "shotgun": 1}

func _ready() -> void:
	for f: String in LEGACY_FILES:
		_check("已移除遗留 " + f, not FileAccess.file_exists("res://audio/" + f))
	_check("audio/raw 已移出项目", not DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("res://audio/raw")))

	var sfx: Node = load("res://scripts/audio/sfx.gd").new()
	add_child(sfx)

	# 1) 39 把枪各自唯一且为真实样本，连续取 3 次同一条。
	var gun_bad := 0
	for id: String in GUN_IDS:
		var arr: Array = sfx._real.get(id, [])
		var st: AudioStream = sfx._pick(id)
		var ok: bool = arr.size() == 1 and st != null and is_same(st, arr[0]) and sfx._gun_sample_ids.has(id)
		for i in 3:
			if not is_same(st, sfx._pick(id)):
				ok = false
		if not ok:
			gun_bad += 1
			print("AUDIO_LICENSE: FAIL gun %s pool=%d" % [id, arr.size()])
	_check("39 把枪各有唯一条 CC0 单发音 (%d/39)" % (GUN_IDS.size() - gun_bad), gun_bad == 0)

	# 2) 旧 id 只作为映射存在，指向 CC0 池的真实流。
	for old_id: String in ALIASES:
		var target: String = str(ALIASES[old_id])
		var a: Array = sfx._real.get(old_id, [])
		var b: Array = sfx._real.get(target, [])
		var ok: bool = a.size() == 1 and b.size() == 1 and is_same(a[0], b[0]) and sfx._gun_sample_ids.has(old_id)
		_check("旧 id %s 映射到 CC0 %s" % [old_id, target], ok)

	# 3) 通用/敌方回退桶全部来自已加载的 CC0 枪声池，不能再落回合成音或旧 wav。
	for bucket: String in FALLBACK_SIZES:
		var arr: Array = sfx._real.get(bucket, [])
		var ok: bool = arr.size() == int(FALLBACK_SIZES[bucket])
		if ok:
			for st: Variant in arr:
				if not _from_gun_pool(sfx, st):
					ok = false
		_check("回退桶 %s 来自 CC0 枪声池" % bucket, ok)
	var enemy_st: AudioStream = sfx._pick("enemy_shot")
	_check("enemy_shot 用实录而非合成", enemy_st != null and not is_same(enemy_st, sfx._streams.get("enemy_shot")) and _from_gun_pool(sfx, enemy_st))

	# 4) 装填/上膛/消音/脚步/氛围实录都在且来自已核实素材。
	_check("reload 载入 2 条实录", _arr_size(sfx, "reload") == 2)
	_check("shotgun_cock 载入 1 条实录", _arr_size(sfx, "shotgun_cock") == 1)
	_check("默认皮革脚步 4 条实录", _arr_size(sfx, "step") == 4)
	for mat: String in ["cloth", "boot", "metal"]:
		_check("材质脚步 %s 有 4 条实录" % mat, sfx.has_step_material(mat) and sfx._material_streams(mat).size() == 4)
	for bucket: String in SUPP_SIZES:
		var arr: Array = sfx._supp_real.get(bucket, [])
		_check("消音桶 %s 有 %d 条实录" % [bucket, int(SUPP_SIZES[bucket])], arr.size() == int(SUPP_SIZES[bucket]))
	_check("喘息实录已加载", _arr_size(sfx, "breath_heavy") == 1)
	_check("破空实录已加载", _arr_size(sfx, "whiz") == 1)
	var heli: Array = sfx._real.get("heli_rotor", [])
	_check("旋翼实录已加载并循环", heli.size() == 1 and heli[0] is AudioStreamMP3 and (heli[0] as AudioStreamMP3).loop)

	# 5) 授权记录覆盖新增来源。
	var credits: String = FileAccess.get_file_as_string("res://audio/CREDITS.md")
	_check("CREDITS 记录 SpringySpringo 换弹/上膛 CC0", credits.contains("SpringySpringo") and credits.contains("gun-reload-sounds"))
	_check("CREDITS 记录 HaelDB 脚步 CC0", credits.contains("HaelDB") and credits.contains("footsteps-leather-cloth-armor"))
	_check("CREDITS 记录已移除遗留音频", credits.contains("已移除的未核实/署名不全遗留音频"))

	print("AUDIO_LICENSE: 通过=%d 失败=%d" % [_pass, _fail])
	get_tree().quit(0 if _fail == 0 else 1)

func _arr_size(sfx: Node, key: String) -> int:
	var arr: Array = sfx._real.get(key, [])
	return arr.size()

func _from_gun_pool(sfx: Node, st: Variant) -> bool:
	if st == null:
		return false
	for id: String in GUN_IDS:
		var arr: Array = sfx._real.get(id, [])
		if arr.size() == 1 and is_same(arr[0], st):
			return true
	return false

func _check(label: String, ok: bool) -> void:
	if ok:
		_pass += 1
	else:
		_fail += 1
		print("AUDIO_LICENSE: FAIL " + label)
