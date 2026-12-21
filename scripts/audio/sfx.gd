extends Node

## 音效库（autoload）。
## 优先使用 audio/ 下的 CC0 实录音效；缺失时回退到启动时 PCM 合成的版本。

const RATE := 44100
const SETTINGS_PATH := "user://settings.cfg"
## 装了消音器的枪走这条总线，而不是把同一段录音音量拧小。

## 主音量（0.0-1.0），由暂停菜单的音量滑条控制，存 user://settings.cfg 的 audio/master_volume。
var master_volume := 1.0
## 背景世界静音：大厅实时背景里的枪声/脚步/爆炸一律不出声。
## 大厅自己不放音效，所以整段静音不会连带把菜单提示音吃掉。
var world_muted := false
## 世界音效（0.0-1.0）：只作用于 3D 空间里的声音（枪声、脚步、爆炸、载具）。
## 单独一个滑条是为了让玩家把"贴脸枪声"压下去又不牺牲界面提示音。
var world_volume := 0.85
## 枪械音效（0.0-1.0）：只作用于枪声，默认与世界音效分开调。
var gun_volume := 1.0
## 音乐音量（0.0-1.0）：只作用于 Music 总线上的背景音乐，界面音与枪声不受影响。
## 音乐本身由 music_director / lobby_music 播，它们每次同步总线音量时读这个值。
var music_volume := 0.8
# 闪光弹期间的总音量压低倍率；1.0 正常，0.1 = 其他声音只剩 10%。
# 这是最终生效值 = min(_flash_duck, _shock_duck)：两个声源各存一份，谁先结束都不会把另一方顶掉。
var duck_linear := 1.0
# 闪光弹那条来源（由 Player.blind()/_update_blind() 直接 set 和恢复）。
var _flash_duck := 1.0
# 冲击波那条来源：当前倍率 + 剩余时间 + 起始倍率，由 _process 线性恢复到 1.0。
var _shock_duck := 1.0
var _shock_from := 1.0
var _shock_left := 0.0
var _shock_total := 0.0

## 各枪械的基准音量（dB）。步枪类 -7、机枪 -6、狙击 -6、冲锋枪 -9、手枪 -10、霰弹 -5。
## 末尾是旧 id 与口径回退 id，保证 gunshot_volume() 对回退结果也能给出正确音量。
var _gunshot_db: Dictionary = {
	# weapon_defs.gd 当前全部 39 把枪（每把都有自己的音量，避免统一 -7 抹平枪型差异）
	"ar15": -7.0, "scar_l": -7.0, "g36c": -7.0, "hk416": -7.0, "hk416x": -7.0, "mcx": -7.0,
	"ak47": -7.0, "ak74m": -7.0, "ak74": -7.0, "ak12": -7.0, "akm": -7.0,
	"qbz95": -7.0, "qbz191": -7.0, "qbz192": -7.0, "qbu191": -7.0,
	"m249": -6.0, "rpk": -6.5, "qjb95": -6.5,
	"dmr": -6.5, "dmrx": -6.5, "m110": -6.5, "fal": -6.5, "ash12": -6.0,
	"m24": -6.0, "svd": -6.0, "m40a5": -6.0,
	"smg": -9.0, "mp7": -9.0, "ump45": -9.0, "ump45x": -9.0, "vector": -9.0,
	"m4s90": -5.0, "aa12": -5.0, "spas12": -5.0,
	"pistol": -10.0, "glock17": -10.0, "m1911": -10.0,
	"p320": -10.0, "deagle": -8.5,
	# 旧 id 与口径回退（_sfx_for() 找不到专属音效时用）
	"m4a1": -7.0, "scar": -7.0, "g36": -7.0,
	"m14": -6.0, "m870": -5.0, "m9": -10.0, "g17": -10.0, "mp5": -9.0,
	"rifle": -7.0, "shotgun": -5.0, "sniper": -6.0,
}

## 16 把枪的基准音高。真实录音的音色是固定的，靠 pitch 微调模拟口径/枪管长度差异：
## 同一种素材上，口径小、枪管短 → 音高更高；大口径、长枪管 → 更低沉。
## 只在 play()/play_at() 内部对枪声 id 叠乘，不改调用方的随机微调。
var _gunshot_pitch_base: Dictionary = {
	# 口径越小、枪管越短 → 音高越高；大威力长枪管更低沉。
	"ar15": 1.02, "scar_l": 0.96, "g36c": 1.06, "hk416": 1.03,
	"m249": 0.88, "rpk": 1.00,
	"akm": 0.90, "ak74": 1.08,
	"dmr": 0.97, "m110": 0.92, "m24": 0.88, "svd": 0.94, "fal": 0.93,
	"smg": 0.95, "mp7": 1.18, "ump45": 0.86,
	"m4s90": 0.94,
	"pistol": 1.0, "glock17": 1.05, "m1911": 0.90,
	"p320": 1.04, "deagle": 0.80,
	# 旧 id 兼容
	"m4a1": 1.02, "scar": 0.96, "g36": 1.06, "m14": 0.98, "m870": 0.94,
	"m9": 1.0, "g17": 1.05, "mp5": 0.92,
}

## ---- 真实枪声样本（res://assets/audio/guns/<名称>.wav）----
## 每把枪只对应一条录音：连发时听到的永远是同一个波形，音色稳定。
## 微差交给 play_shot/play_shot_at 里的 ±2.5% 音高、±1dB 音量，不再换另一条录音。
## 池子保留成数组只是为了让以后给同型号补第二条时不用改加载逻辑。
## 素材全部是可商用的 CC0 现场录音，逐条来源/许可见 tools/fetch_gun_sounds.md。
const GUN_SAMPLE_DIR := "res://assets/audio/guns/"
## 39 把枪各一条独立录音，文件名与枪 id 相同；每把枪的 weapon_defs.gd "sfx" 也等于自己的 id。
## 同一把枪永远只播这一条，不会出现前几发一个声、后几发另一个声。
const GUN_SAMPLE_POOLS := {
	"ar15": ["ar15"], "akm": ["akm"], "ak74": ["ak74"], "scar_l": ["scar_l"], "g36c": ["g36c"],
	"dmr": ["dmr"], "svd": ["svd"], "m110": ["m110"], "m24": ["m24"], "m249": ["m249"],
	"rpk": ["rpk"], "hk416": ["hk416"], "mcx": ["mcx"], "fal": ["fal"], "smg": ["smg"],
	"mp7": ["mp7"], "m4s90": ["m4s90"], "aa12": ["aa12"], "hk416x": ["hk416x"], "dmrx": ["dmrx"],
	"ump45x": ["ump45x"], "ash12": ["ash12"], "spas12": ["spas12"], "m40a5": ["m40a5"], "pistol": ["pistol"],
	"glock17": ["glock17"], "m1911": ["m1911"], "p320": ["p320"], "deagle": ["deagle"], "ak47": ["ak47"],
	"ak74m": ["ak74m"], "ak12": ["ak12"], "qbz95": ["qbz95"], "qjb95": ["qjb95"], "qbz191": ["qbz191"],
	"qbz192": ["qbz192"], "qbu191": ["qbu191"], "vector": ["vector"], "ump45": ["ump45"],
}
## 不再有共享别名：旧 id（m4a1/scar/g36/m14/mp5/m870/m9/g17）只保留给旧存档或回退逻辑，
## weapon_defs.gd 里已没有任何一把枪使用它们。
const GUN_SFX_ALIAS := {}

## 已载入真实样本的 sfx id：这些 id 直接使用素材原始音高，不再乘合成音的补偿系数。
var _gun_sample_ids: Dictionary = {}

var _streams: Dictionary = {}
var _real: Dictionary = {}
var _pool3d: Array[AudioStreamPlayer3D] = []
var _pool2d: Array[AudioStreamPlayer] = []
var _idx3d := 0
var _idx2d := 0

# ---- 脚步材质分层（新增接口，不改 play/play_at 的旧签名）----
# cloth：布鞋/草地/地毯；boot：混凝土/沥青/木地板/碎石；metal：钢板/格栅。
# 素材在 audio/raw/steps/footsteps/，每组 4 条轮播；缺失的材质回退到 _real["step"]。
const STEP_MATERIAL_DIR := "res://audio/raw/steps/footsteps/"
const STEP_MATERIAL_FILES: Dictionary = {
	"cloth": ["step_cloth1.ogg", "step_cloth2.ogg", "step_cloth3.ogg", "step_cloth4.ogg"],
	"boot": ["step_lth1.ogg", "step_lth2.ogg", "step_lth33.ogg", "step_lth4.ogg"],
	"metal": ["step_metal.ogg", "step_metal (2).ogg", "step_metal (3).ogg", "step_metal (4).ogg"],
}
# 地面材质名 → 上表的三组。地图脚本给什么名字都行，查不到就走通用脚步。
const STEP_MATERIAL_ALIASES: Dictionary = {
	"cloth": "cloth", "grass": "cloth", "dirt": "cloth", "sand": "cloth",
	"carpet": "cloth", "mud": "cloth", "foliage": "cloth",
	"boot": "boot", "leather": "boot", "concrete": "boot", "asphalt": "boot",
	"wood": "boot", "gravel": "boot", "stone": "boot", "tile": "boot",
	"water": "boot", "puddle": "boot",
	"metal": "metal", "steel": "metal", "grate": "metal", "iron": "metal",
	"container": "metal", "car": "metal",
}

# 3D 池的统一衰减基线：audio_director 按空间（街道/室内/厂房）改写，默认值 = 旧硬编码。
var _world_bus: String = "Master"
var _atten_unit_size: float = 8.0
var _atten_max_distance: float = 80.0
var _atten_model: int = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
var _step_materials: Dictionary = {}
# 濒死心跳：_heartbeat_intensity > 0 时才按 BPM 定时重播；由 set_vitals 或
# start_near_death_heartbeat 开启，stop_near_death_heartbeat 关闭。
var _heartbeat_left: float = 0.0
var _heartbeat_intensity: float = 0.0


func _ready() -> void:
	_load_master_volume()
	_build_synth()
	_load_real()
	_load_gun_samples()
	_load_suppressed()
	_load_step_materials()


func has_real(name: String) -> bool:
	return _real.has(name)


## 取一条音效流，交给调用方自己控制播放器。
## 用于需要跟着物体移动/渐强的音源：迫击炮炮弹下落的呼啸（音量随下落升）、
## 直升机旋翼循环（音源跟着机体飞）。
func stream_for(name: String) -> AudioStream:
	return _pick(name)


func _process(delta: float) -> void:
	# 心跳必须在下面那个 return 之前：冲击波恢复结束时 _shock_left 归零，
	# 若把心跳放在后面，濒死玩家在闪光/爆炸之后心跳就永远不再触发。
	_update_near_death_heartbeat(delta)
	# 冲击波压低音量后的线性恢复。用 _process 而不是 await：sfx 是 autoload，
	# await 会把调用方协程挂起来，而且节点被释放时协程定时器没人收。
	if _shock_left <= 0.0:
		return
	_shock_left = maxf(0.0, _shock_left - delta)
	var p := 1.0 - clampf(_shock_left / maxf(_shock_total, 0.001), 0.0, 1.0)
	_shock_duck = lerpf(_shock_from, 1.0, p)
	_apply_duck()


## 直升机旋翼循环音。直升机节点自己建一个 AudioStreamPlayer3D 播它：
## 音源跟着机体飞，距离衰减和多普勒都是引擎算的，比 play_at 固定点再手动追位置可靠。
func heli_rotor_stream() -> AudioStream:
	var arr: Array = _real.get("heli_rotor", [])
	if arr.is_empty():
		return null
	return arr[0]


func play(name: String, volume_db := 0.0, pitch := 1.0) -> void:
	if world_muted:
		return
	var stream := _pick(name)
	if stream == null:
		return
	var p := _get_player2d()
	p.stream = stream
	# 记录本次的基础音量：调主音量时用 meta 重新叠加，不会把相对音量越调越偏。
	p.set_meta("base_db", volume_db)
	p.set_meta("sfx_name", name)
	p.volume_db = _volume_for(p, name)
	# 枪声叠乘基准音高；非枪声 id（脚步/换弹/爆炸等）查不到，乘 1.0 不产生影响。
	var base_pitch: float = _pitch_for(name)
	p.pitch_scale = pitch * base_pitch
	p.play()


func play_at(name: String, world_pos: Vector3, volume_db := 0.0, pitch := 1.0) -> void:
	if world_muted:
		return
	var stream := _pick(name)
	if stream == null:
		return
	var p := _get_player3d()
	p.stream = stream
	p.set_meta("base_db", volume_db)
	p.set_meta("sfx_name", name)
	p.volume_db = _volume_for(p, name)
	var base_pitch: float = _pitch_for(name)
	p.pitch_scale = pitch * base_pitch
	p.global_position = world_pos
	p.play()


## 单发枪声。装消音器时换成消音器的现场录音（见 _load_suppressed），不再把原枪
## 录音拧小音量：真实消音枪的高频爆音基本没有，只留低频气体声和枪机声。
func play_shot(name: String, volume_db := 0.0, pitch := 1.0, suppressed := false) -> void:
	if world_muted:
		return
	var stream: AudioStream = _pick_suppressed(name) if suppressed else _pick(name)
	if stream == null:
		return
	var p := _get_player2d()
	p.stream = stream
	p.set_meta("base_db", volume_db)
	p.set_meta("sfx_name", name)
	p.volume_db = _volume_for(p, name) + _shot_db_jitter(name)
	var base_pitch: float = _pitch_for(name)
	p.pitch_scale = _shot_pitch(name, pitch) * base_pitch
	p.play()


## 3D 版枪声：给联机对手用，远处的消音枪放的也是消音器录音。
func play_shot_at(name: String, world_pos: Vector3, volume_db := 0.0,
		pitch := 1.0, suppressed := false) -> void:
	if world_muted:
		return
	var stream: AudioStream = _pick_suppressed(name) if suppressed else _pick(name)
	if stream == null:
		return
	var p := _get_player3d()
	p.stream = stream
	p.set_meta("base_db", volume_db)
	p.set_meta("sfx_name", name)
	p.volume_db = _volume_for(p, name) + _shot_db_jitter(name)
	var base_pitch: float = _pitch_for(name)
	p.pitch_scale = _shot_pitch(name, pitch) * base_pitch
	p.global_position = world_pos
	p.play()


## ---- 消音器实录（CC0，见 audio/CREDITS.md） ----
## 每一类都是真实枪械装上消音器的现场录音，不是用代码合成的：
##   rifle   射击场里装消音器的机枪（连发中的单发）
##   smg     装消音器的冲锋枪
##   pistol  SIG P226 / 1911 / 另一把消音手枪，三条轮换
##   sniper  消音狙击枪 与 消音 .50
##   shotgun 消音霰弹枪
## 同一类里随机取一条，再叠上 _gunshot_pitch_base 的逐枪音高，
## 于是每把枪的消音声都不完全一样。
var _supp_real: Dictionary = {}
var _supp_of: Dictionary = {}


func _load_suppressed() -> void:
	var buckets := {
		"rifle": ["supp_rifle_1", "supp_rifle_2"],
		"smg": ["supp_smg_1", "supp_smg_2", "supp_smg_3"],
		"pistol": ["supp_pistol_1", "supp_pistol_2", "supp_pistol_3"],
		"sniper": ["supp_sniper_1", "supp_sniper_2"],
		"shotgun": ["supp_shotgun_1"],
	}
	var guns := {
		"rifle": ["ar15", "scar_l", "g36c", "hk416", "hk416x", "mcx", "ak47", "ak74m", "ak74", "ak12", "akm",
			"qbz95", "qbz191", "qbz192", "qbu191", "fal", "dmr", "dmrx", "m110", "ash12", "m249", "rpk", "qjb95",
			"m4a1", "scar", "g36", "m14"],
		"smg": ["smg", "mp7", "ump45", "ump45x", "vector", "mp5"],
		"pistol": ["pistol", "glock17", "m1911", "p320", "deagle", "m9", "g17"],
		"sniper": ["m24", "svd", "m40a5"],
		"shotgun": ["m4s90", "aa12", "spas12", "m870"],
	}
	for key: String in buckets:
		var arr: Array = []
		for base_name: String in buckets[key]:
			var path := "res://audio/%s.wav" % base_name
			if ResourceLoader.exists(path):
				arr.append(load(path))
		if arr.is_empty():
			continue
		_supp_real[key] = arr
		for id: String in guns.get(key, []):
			_supp_of[id] = key


## 取一条消音实录。查不到这把枪的类别时按步枪走，绝不再退回未消音的原声。
func _pick_suppressed(name: String) -> AudioStream:
	var key: String = String(_supp_of.get(name, "rifle"))
	var arr: Array = _supp_real.get(key, _supp_real.get("rifle", []))
	if arr.is_empty():
		return null
	return arr[randi() % arr.size()]


## 某把枪的基准音量（dB）。weapon_controller 应用它替代写死的 -7.0。
func gunshot_volume(id: String) -> float:
	return float(_gunshot_db.get(id, -7.0))


# ============================ 演出与音频层新增接口 ============================
# 以下函数只做新增，不改变 play()/play_at() 等既有签名，旧调用方无需改动。

## 该材质是否有真实分层样本（false 时 play_step 会走通用脚步）。
func has_step_material(material: String) -> bool:
	return not _material_streams(material).is_empty()


## 按地面材质放一声脚步（2D/近场），material 见 STEP_MATERIAL_ALIASES。
## 找不到材质样本时退回 _real["step"] 的通用脚步，绝不静默丢失声音。
func play_step(material: String, volume_db: float = 0.0, pitch: float = 1.0) -> void:
	if world_muted:
		return
	var arr: Array = _material_streams(material)
	if arr.is_empty():
		play("step", volume_db, pitch)
		return
	var p: AudioStreamPlayer = _get_player2d()
	p.stream = arr[randi() % arr.size()] as AudioStream
	p.set_meta("base_db", volume_db)
	p.set_meta("sfx_name", "step")
	p.volume_db = _volume_for(p, "step")
	p.pitch_scale = pitch
	p.play()


## 世界坐标里的材质脚步：地面是什么就播什么，衰减走统一的 3D 池基线。
func play_step_at(material: String, world_pos: Vector3, volume_db: float = 0.0,
		pitch: float = 1.0) -> void:
	if world_muted:
		return
	var arr: Array = _material_streams(material)
	if arr.is_empty():
		play_at("step", world_pos, volume_db, pitch)
		return
	var p: AudioStreamPlayer3D = _get_player3d()
	p.stream = arr[randi() % arr.size()] as AudioStream
	p.set_meta("base_db", volume_db)
	p.set_meta("sfx_name", "step")
	p.volume_db = _volume_for(p, "step")
	p.pitch_scale = pitch
	p.global_position = world_pos
	p.play()


## 受击音：severity 0..1（0=擦伤，1=致命）。轻伤只有肉声，重伤叠一声闷哼。
func play_hurt(severity: float = 0.5) -> void:
	if world_muted:
		return
	var sev: float = clampf(severity, 0.0, 1.0)
	play("flesh_hit", lerpf(-11.0, -5.0, sev), lerpf(1.08, 0.92, sev))
	if sev >= 0.55:
		play("grunt", lerpf(-19.0, -11.0, sev), randf_range(0.94, 1.04))


## 世界坐标版受击音（敌人中弹，让声音从弹着点方向来）。
func play_hurt_at(world_pos: Vector3, severity: float = 0.5) -> void:
	if world_muted:
		return
	var sev: float = clampf(severity, 0.0, 1.0)
	play_at("flesh_hit", world_pos, lerpf(-11.0, -5.0, sev), lerpf(1.08, 0.92, sev))
	if sev >= 0.55:
		play_at("grunt", world_pos, lerpf(-19.0, -11.0, sev), randf_range(0.94, 1.04))


## 濒死心跳入口：intensity 0..1，越接近 1 心跳越快越响。
## 与 player.gd 里倒地状态的 _update_heartbeat 是两条路径，接线时只选一条。
func start_near_death_heartbeat(intensity: float = 0.5) -> void:
	_heartbeat_intensity = clampf(intensity, 0.0, 1.0)
	if _heartbeat_left <= 0.0:
		_heartbeat_left = 0.01  # 下一帧立刻打第一下，不用等一个完整周期


func stop_near_death_heartbeat() -> void:
	_heartbeat_intensity = 0.0
	_heartbeat_left = 0.0


## 血量驱动：blood_ratio 小于 0.3 才起心跳，downed 交给 player.gd 原有的倒地心跳，
## 避免两条心跳叠在一起。hud 每 0.25 秒调一次即可。
func set_vitals(blood_ratio: float, downed: bool = false) -> void:
	var blood: float = clampf(blood_ratio, 0.0, 1.0)
	if downed or blood >= 0.3:
		stop_near_death_heartbeat()
		return
	start_near_death_heartbeat(clampf((0.3 - blood) / 0.3, 0.15, 1.0))


## 3D 池的统一衰减基线。audio_director 在空间切换时调一次，不逐帧写。
func set_world_attenuation(unit_size: float, max_distance: float,
		model: int = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE) -> void:
	_atten_unit_size = clampf(unit_size, 0.1, 64.0)
	_atten_max_distance = clampf(max_distance, 5.0, 500.0)
	_atten_model = model
	for p: AudioStreamPlayer3D in _pool3d:
		_configure_world_player(p)


## 把 3D 池整体切到某条总线（audio_director 建好混响总线后调用）。
## 总线不存在时退回 Master，避免声音发到不存在的总线上直接消失。
func set_world_bus(bus_name: String) -> void:
	var wanted: String = bus_name.strip_edges()
	if wanted.is_empty() or AudioServer.get_bus_index(wanted) < 0:
		wanted = "Master"
	if wanted == _world_bus:
		return
	_world_bus = wanted
	for p: AudioStreamPlayer3D in _pool3d:
		p.bus = _world_bus


func _configure_world_player(p: AudioStreamPlayer3D) -> void:
	p.bus = _world_bus
	p.unit_size = _atten_unit_size
	p.max_distance = _atten_max_distance
	p.attenuation_model = _atten_model


func _load_step_materials() -> void:
	_step_materials.clear()
	for key: Variant in STEP_MATERIAL_FILES.keys():
		var material: String = String(key)
		var names: Array = STEP_MATERIAL_FILES[material]
		var arr: Array = []
		for file_name: Variant in names:
			var path: String = STEP_MATERIAL_DIR + String(file_name)
			if ResourceLoader.exists(path):
				var stream: Resource = load(path)
				if stream != null:
					arr.append(stream)
		if not arr.is_empty():
			_step_materials[material] = arr


func _material_streams(material: String) -> Array:
	var id: String = String(STEP_MATERIAL_ALIASES.get(material.to_lower(), ""))
	if id.is_empty():
		return []
	var arr: Array = _step_materials.get(id, [])
	return arr


func _update_near_death_heartbeat(delta: float) -> void:
	if _heartbeat_intensity <= 0.0:
		return
	_heartbeat_left = maxf(0.0, _heartbeat_left - delta)
	if _heartbeat_left > 0.0:
		return
	var bpm: float = lerpf(62.0, 118.0, _heartbeat_intensity)
	_heartbeat_left = 60.0 / bpm
	play("heartbeat", lerpf(-19.0, -9.0, _heartbeat_intensity),
			lerpf(0.92, 1.06, _heartbeat_intensity))


## 设置主音量并实时作用到所有正在播放的 2D/3D 播放器。
func set_master_volume(v: float) -> void:
	master_volume = clampf(v, 0.0, 1.0)
	_refresh_all_volumes()
	_save_volumes()


## 世界音效音量：3D 声源额外叠加的 dB 偏移，2D 界面音不受影响。
func set_world_volume(v: float) -> void:
	world_volume = clampf(v, 0.0, 1.0)
	_refresh_all_volumes()
	_save_volumes()


## 音乐音量：音乐总线由 music_director / lobby_music 自己按这个值同步，这里只存不改。
func set_music_volume(v: float) -> void:
	music_volume = clampf(v, 0.0, 1.0)
	_save_volumes()


## 闪光弹耳鸣期间把其他声音压到 10%。tinnitus 本身豁免，保持能听见。
## 只改"闪光弹这一条"的来源，不直接写 duck_linear，否则会把冲击波的压低效果一起抹掉。
func set_duck(linear: float) -> void:
	_flash_duck = clampf(linear, 0.0, 1.0)
	_apply_duck()


## 把总音量压到 linear（0..1），duration 秒后线性恢复。重复调用取「更强的一次 + 更长的结束时间」。
## 为什么取更强的那次：导弹连爆时音量应该一直压在同一个最低点、直到最后一发之后才回升；
## 后一发较弱的冲击波把音量抬起来，听感就是被顶回去了一次，像一个 bug。
func duck_for(linear: float, duration: float) -> void:
	if duration <= 0.0:
		return
	# 当前瞬时值也参与比较，否则中途来个更轻的调用会直接把已经压下去的音量抬起来。
	var start := minf(clampf(linear, 0.0, 1.0), _shock_duck)
	_shock_total = maxf(duration, _shock_left)
	_shock_left = _shock_total
	_shock_from = start
	_shock_duck = start
	_apply_duck()


## 两个来源取最小值后再写入 duck_linear：值没变就不重算全部播放器。
func _apply_duck() -> void:
	var target := minf(_flash_duck, _shock_duck)
	if is_equal_approx(target, duck_linear):
		return
	duck_linear = target
	_refresh_all_volumes()


func _refresh_all_volumes() -> void:
	for p in _pool2d:
		if p.has_meta("base_db"):
			p.volume_db = _volume_for(p, String(p.get_meta("sfx_name", "")))
	for p in _pool3d:
		if p.has_meta("base_db"):
			p.volume_db = _volume_for(p, String(p.get_meta("sfx_name", "")))


func _volume_for(player_node: Node, sfx_name: String) -> float:
	var base := float(player_node.get_meta("base_db", 0.0))
	var ducked := 0.0
	if sfx_name != "tinnitus":
		ducked = _duck_db()
	# 世界音效只压 3D 声源：界面提示音（2D）保持在主音量下，不然调小枪声会连按钮音一起听不见。
	var world_db := _world_db() if player_node is AudioStreamPlayer3D else 0.0
	var gun_db := _gun_db() if _gunshot_db.has(sfx_name) else 0.0
	return base + _master_db() + world_db + gun_db + ducked


func _world_db() -> float:
	if world_volume <= 0.001:
		return -80.0
	return linear_to_db(world_volume)


func set_gun_volume(v: float) -> void:
	gun_volume = clampf(v, 0.0, 1.0)
	_save_volumes()


func _gun_db() -> float:
	if gun_volume <= 0.001:
		return -80.0
	if is_equal_approx(gun_volume, 1.0):
		return 0.0
	return linear_to_db(gun_volume)


func _master_db() -> float:
	# linear_to_db(0) 是负无穷，静音时直接给 -80dB。
	if master_volume <= 0.001:
		return -80.0
	return linear_to_db(master_volume)


func _duck_db() -> float:
	if duck_linear <= 0.001:
		return -80.0
	if is_equal_approx(duck_linear, 1.0):
		return 0.0
	return linear_to_db(duck_linear)


func _load_master_volume() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	master_volume = clampf(float(cfg.get_value("audio", "master_volume", 1.0)), 0.0, 1.0)
	world_volume = clampf(float(cfg.get_value("audio", "world_volume", 0.85)), 0.0, 1.0)
	gun_volume = clampf(float(cfg.get_value("audio", "gun_volume", 1.0)), 0.0, 1.0)
	music_volume = clampf(float(cfg.get_value("audio", "music_volume", 0.8)), 0.0, 1.0)


func _save_volumes() -> void:
	# 先读取已有配置，只改 audio 分区，保留暂停菜单写入的 input 按键绑定。
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("audio", "world_volume", world_volume)
	cfg.set_value("audio", "gun_volume", gun_volume)
	cfg.set_value("audio", "music_volume", music_volume)
	cfg.save(SETTINGS_PATH)


func _pick(name: String) -> AudioStream:
	if _real.has(name):
		var arr: Array = _real[name]
		if arr.is_empty():
			return _streams.get(name)
		# 一把枪一条录音：单元素池直接取第 0 条，不再随机轮换（连发音色才稳定）。
		if arr.size() == 1:
			return arr[0]
		return arr[randi() % arr.size()]
	return _streams.get(name)


## 载入 assets/audio/guns/ 下的真实单发音。文件缺失就跳过，对应 id 保留
## _load_real() 里的通用录音、再缺就退回 _build_synth() 的合成音。
func _load_gun_samples() -> void:
	for gun: String in GUN_SAMPLE_POOLS:
		var names: Variant = GUN_SAMPLE_POOLS[gun]
		var paths: Array[String] = []
		for n: Variant in names:
			paths.append(GUN_SAMPLE_DIR + str(n) + ".wav")
		var arr: Array = _load_streams(paths)
		if arr.is_empty():
			continue
		_real[gun] = arr
		_gun_sample_ids[gun] = true
	# sfx 字符串直接指向那把枪的同一条录音（引用同一个数组，不复制、不额外占内存）。
	for id: String in GUN_SFX_ALIAS:
		var gun := str(GUN_SFX_ALIAS[id])
		if not _real.has(gun):
			continue
		_real[id] = _real[gun]
		_gun_sample_ids[id] = true


## 真实样本已经是实录音高，直接用 1.0；只有合成音才用查表补偿口径差异。
func _pitch_for(name: String) -> float:
	if _gun_sample_ids.has(name):
		return 1.0
	return float(_gunshot_pitch_base.get(name, 1.0))


## 同一把枪反复开火时用的都是同一条录音，听感微差只靠这两项：
## 音高收窄到 ±2.5%、音量 ±1dB。调用方（weapon_controller）传的是 ±6% 音高，
## 对真实样本在这里夹一下，避免同一波形被拉得太离谱听出破绽。
const GUN_SAMPLE_PITCH_RANGE := 0.025
const GUN_SAMPLE_DB_RANGE := 1.0


func _shot_pitch(name: String, pitch: float) -> float:
	if not _gun_sample_ids.has(name):
		return pitch
	return clampf(pitch, 1.0 - GUN_SAMPLE_PITCH_RANGE, 1.0 + GUN_SAMPLE_PITCH_RANGE)


func _shot_db_jitter(name: String) -> float:
	if not _gun_sample_ids.has(name):
		return 0.0
	return randf_range(-GUN_SAMPLE_DB_RANGE, GUN_SAMPLE_DB_RANGE)


func _load_real() -> void:
	var mapping := {
		"rifle": _paths("rifle", 4),
		"smg": _paths("rifle", 4),
		"pistol": _paths("pistol", 4),
		"sniper": _paths("sniper", 4),
		"shotgun": _paths("shotgun", 1),
		"enemy_shot": _paths("rifle", 4),
	}
	for key in mapping:
		var arr: Array = []
		for path in mapping[key]:
			if ResourceLoader.exists(path):
				var stream = load(path)
				if stream != null:
					arr.append(stream)
		if not arr.is_empty():
			_real[key] = arr

	# ---- 16 把枪改用真实现场录音 ----
	# bolt/sks/cz52 是从 Tabasco 的实弹射击录音（Mosin Nagant / SKS / CZ-52）里逐发截出的单发音，
	# 每段 0.58 秒、保留原始混响尾音；shotgun_real_1 是同一套素材里的霰弹枪单发。
	# 素材来源：OpenGameArt "Gunshot Sounds"（作者 Tabasco，页面标注 CC0；
	# 压缩包内 creativecommons.txt 标注 CC-BY 3.0 / Vincent Sevedge，按更严格的一条署名）。
	# 每类 3 个变体轮播，避免全自动射击时听出同一个波形在机械重复。
	var bolt: Array = _load_streams(_paths("bolt", 3))
	var sks: Array = _load_streams(_paths("sks", 3))
	var cz52: Array = _load_streams(_paths("cz52", 3))
	var shotgun_real: Array = _load_streams(["res://audio/shotgun_real_1.wav"])

	# 素材缺失时的回退：用上面已加载的通用实录音；再缺失就留空，_pick() 会退回合成音。
	var rifle_real: Array = _real.get("rifle", [])
	var pistol_real: Array = _real.get("pistol", [])
	var sniper_real: Array = _real.get("sniper", [])
	var shotgun_base: Array = _real.get("shotgun", [])

	# 霰弹枪把新截的 0.58 秒长版本和旧的 0.35 秒版本混在一起轮换，增加连发变化。
	var shotgun_variants: Array = shotgun_real.duplicate()
	shotgun_variants.append_array(shotgun_base)

	# 按真实口径分配素材；同类枪之间的音色差异交给 _gunshot_pitch_base 微调。
	# 按 weapon_defs.gd 的现行 id 逐把分配素材：新材料缺哪个就退回同口径的通用录音。
	var bolt_fb: Array = bolt if not bolt.is_empty() else sniper_real
	var sks_fb: Array = sks if not sks.is_empty() else rifle_real
	var cz_fb: Array = cz52 if not cz52.is_empty() else pistol_real
	var shot_fb: Array = shotgun_variants if not shotgun_variants.is_empty() else shotgun_base
	var gun_mapping := {
		"ar15": rifle_real, "scar_l": rifle_real, "g36c": rifle_real,
		"hk416": rifle_real, "m249": rifle_real, "rpk": rifle_real,
		"ak74": rifle_real, "fal": rifle_real,
		"akm": sks_fb, "dmr": sks_fb, "m110": sks_fb,
		"m24": bolt_fb, "svd": bolt_fb,
		"smg": pistol_real, "mp7": pistol_real, "ump45": pistol_real,
		"pistol": pistol_real, "glock17": pistol_real, "p320": pistol_real,
		"m1911": cz_fb, "deagle": cz_fb,
		"m4s90": shot_fb,
		# 旧 id（老存档里的配装）保持可用
		"m4a1": rifle_real, "scar": rifle_real, "g36": rifle_real,
		"m14": bolt_fb, "m870": shot_fb,
		"m9": pistol_real, "g17": pistol_real, "mp5": pistol_real,
	}
	for id in gun_mapping:
		var list: Array = gun_mapping[id]
		if not list.is_empty():
			_real[id] = list

	var reload_arr: Array = []
	for path in ["res://audio/rifle_reload.wav", "res://audio/pistol_reload.wav"]:
		if ResourceLoader.exists(path):
			reload_arr.append(load(path))
	if not reload_arr.is_empty():
		_real["reload"] = reload_arr

	var step_arr: Array = []
	for i in range(1, 5):
		var path := "res://audio/footstep_%d.ogg" % i
		if ResourceLoader.exists(path):
			step_arr.append(load(path))
	if not step_arr.is_empty():
		_real["step"] = step_arr

	# ---- 体力耗尽粗喘息 / 子弹掠空 ----
	# breath_heavy：OpenGameArt "Breathing Tired"（mikeask，CC0）的原始 WAV，
	# 单人跑后粗重呼吸，无音乐/枪声；玩家体力 <30 时每 4 秒播放一次。
	# whiz：Freesound "Fly-by whiz SFX (subsonic)"（modusmogulus，CC0）的预览 OGG，
	# 真实甩鞭录制的破空声，1.33 秒单声、无枪声/爆炸。
	# 素材缺失时数组为空，_pick() 自动回退到 _build_synth() 的合成版本。
	var breath_arr := _load_streams(["res://audio/breath_heavy_real.wav"])
	if not breath_arr.is_empty():
		_real["breath_heavy"] = breath_arr
	var whiz_arr := _load_streams([
		"res://audio/bullet_whiz_real_1.ogg",
		"res://audio/bullet_whiz_real_2.ogg",
	])
	if not whiz_arr.is_empty():
		_real["whiz"] = whiz_arr


	# ---- 直升机旋翼（真实录音，不是合成）----
	# Freesound "Helicopter Rotor Loop.flac"（qubodup，CC0 1.0）：作者从美国政府机构的
	# 公开视频里提取，原视频属公有领域；6.3 秒，可无缝循环。
	# 出处与许可见 audio/CREDITS.md。用 MP3 HQ 预览（117 KB），不上原始 FLAC（389 KB）。
	var heli_arr := _load_streams(["res://audio/heli_rotor_real.mp3"])
	if not heli_arr.is_empty():
		for stream in heli_arr:
			# 旋翼是持续噪声：必须循环，否则掠过 6 秒就断。
			if stream is AudioStreamMP3:
				(stream as AudioStreamMP3).loop = true
		_real["heli_rotor"] = heli_arr


func _load_streams(paths: Array) -> Array:
	# 批量加载真实音频；文件缺失或导入失败就跳过，调用方拿到空数组后走回退逻辑。
	var out: Array = []
	for path in paths:
		if ResourceLoader.exists(path):
			var stream = load(path)
			if stream != null:
				out.append(stream)
	return out


func _paths(base: String, count: int) -> Array[String]:
	var out: Array[String] = []
	for i in range(1, count + 1):
		out.append("res://audio/%s_shot_%d.wav" % [base, i])
	return out


func _build_synth() -> void:
	_streams["rifle"] = _make_gunshot(0.18, 120.0, 0.62)
	_streams["smg"] = _make_gunshot(0.12, 165.0, 0.58)
	_streams["shotgun"] = _make_gunshot(0.28, 82.0, 0.72)
	_streams["sniper"] = _make_gunshot(0.38, 68.0, 0.66)
	_streams["pistol"] = _make_gunshot(0.13, 190.0, 0.5)
	_streams["enemy_shot"] = _make_gunshot(0.2, 140.0, 0.6)

	# ---- 16 把枪的独立枪声 ----
	# 参数：duration / base_freq / noise_mix / crack_freq / body_decay / tail。
	# 口径越小、枪管越短 → base_freq 和 crack 越高、衰减越快；
	# 装药越多 → 时长更长、噪声更重、body_decay 更大（低频轰得更久）。
	# crack 是枪口冲击波的高频爆音，tail 是环境反射尾音（0 表示不加）。
	_streams["m4a1"] = _make_gunshot(0.16, 128.0, 0.60, 2400.0, 0.18, 0.0)
	_streams["scar"] = _make_gunshot(0.18, 120.0, 0.62, 2200.0, 0.20, 0.0)
	_streams["g36"] = _make_gunshot(0.17, 132.0, 0.58, 2500.0, 0.17, 0.0)
	_streams["m249"] = _make_gunshot(0.22, 110.0, 0.66, 2000.0, 0.24, 0.08)
	_streams["akm"] = _make_gunshot(0.22, 95.0, 0.70, 1800.0, 0.22, 0.0)
	_streams["ak74"] = _make_gunshot(0.17, 135.0, 0.60, 2600.0, 0.16, 0.0)
	_streams["m14"] = _make_gunshot(0.26, 82.0, 0.72, 1700.0, 0.26, 0.0)
	_streams["m24"] = _make_gunshot(0.34, 70.0, 0.70, 1500.0, 0.30, 0.15)
	_streams["svd"] = _make_gunshot(0.28, 78.0, 0.70, 1600.0, 0.26, 0.0)
	_streams["mp5"] = _make_gunshot(0.11, 165.0, 0.55, 2800.0, 0.13, 0.0)
	_streams["mp7"] = _make_gunshot(0.09, 190.0, 0.50, 3200.0, 0.11, 0.0)
	_streams["ump45"] = _make_gunshot(0.14, 120.0, 0.65, 2000.0, 0.15, 0.0)
	_streams["m870"] = _make_gunshot(0.30, 72.0, 0.78, 1400.0, 0.28, 0.12)
	_streams["m9"] = _make_gunshot(0.11, 175.0, 0.52, 2700.0, 0.12, 0.0)
	_streams["g17"] = _make_gunshot(0.10, 185.0, 0.50, 2800.0, 0.11, 0.0)
	_streams["m1911"] = _make_gunshot(0.14, 130.0, 0.62, 2100.0, 0.15, 0.0)
	# P320 与 Glock 同口径，但枪管短、膛压低，声音更干、更脆。
	_streams["p320"] = _make_gunshot(0.10, 182.0, 0.50, 2850.0, 0.11, 0.0)
	# 沙漠之鹰：大口径导气式，冲击感长、尾音低，比 .45 更闷更沉。
	_streams["deagle"] = _make_gunshot(0.20, 96.0, 0.74, 1650.0, 0.24, 0.10)
	_streams["hit"] = _make_click(900.0, 0.05, 0.5)
	_streams["armor_hit"] = _make_click(340.0, 0.09, 0.75)
	_streams["empty"] = _make_click(1400.0, 0.045, 0.35)
	_streams["reload_out"] = _make_click(520.0, 0.09, 0.45)
	_streams["reload_in"] = _make_click(380.0, 0.12, 0.55)
	_streams["switch"] = _make_switch()
	_streams["step"] = _make_step()
	_streams["explosion"] = _make_explosion()
	_streams["kill_confirm"] = _make_kill_confirm()
	_streams["body_fall"] = _make_body_fall()
	_streams["enemy_death"] = _make_enemy_death()
	_streams["breath_heavy"] = _make_breath_heavy()
	_streams["heartbeat"] = _make_heartbeat()
	_streams["grunt"] = _make_grunt()
	# 闪光弹：爆响 + 爆后耳鸣。耳鸣单独成一条，由 Player.blind() 触发，
	# 这样多个闪光叠加时只延长屏幕白幕，不会把耳鸣声重复叠成噪音。
	_streams["flash"] = _make_flash()
	_streams["tinnitus"] = _make_tinnitus()
	# 子弹掠过：高频多普勒"嗖"，敌人近失弹时在弹道旁 3D 播放。
	_streams["whiz"] = _make_whiz()
	# 命中音效分层（P1 击中特效）：肉体的湿闷"噗"和玻璃的清脆"哗啦"。
	# 护甲/头盔复用上面的 armor_hit 换音高；木头/金属/混凝土各有独立合成音色。
	_streams["flesh_hit"] = _make_flesh_hit()
	_streams["glass_break"] = _make_glass_break()
	_streams["wood_hit"] = _make_wood_hit()
	_streams["metal_hit"] = _make_metal_hit()
	_streams["concrete_hit"] = _make_concrete_hit()


func _get_player2d() -> AudioStreamPlayer:
	if _pool2d.size() < 6:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_pool2d.append(p)
		return p
	var p := _pool2d[_idx2d]
	_idx2d = (_idx2d + 1) % _pool2d.size()
	return p


func _get_player3d() -> AudioStreamPlayer3D:
	if _pool3d.size() < 16:
		var p: AudioStreamPlayer3D = AudioStreamPlayer3D.new()
		_configure_world_player(p)
		add_child(p)
		_pool3d.append(p)
		return p
	var p: AudioStreamPlayer3D = _pool3d[_idx3d]
	_idx3d = (_idx3d + 1) % _pool3d.size()
	# 池里旧播放器可能是在改总线/衰减之前建的，复用前统一对齐当前基线。
	_configure_world_player(p)
	return p


func _make_gunshot(duration: float, base_freq: float, noise_mix: float,
		crack_freq: float = 0.0, body_decay: float = 0.2, tail: float = 0.0) -> AudioStreamWAV:
	# body_decay 是"主体衰减时间常数占 duration 的比例"，默认 0.2 与旧版完全一致。
	# crack_freq > 0 时叠一层高频枪口冲击波（6ms 收完），给不同枪管长度各自的"脆度"。
	# tail > 0 时在结尾叠几层错开的环境反射，模拟室外回响；0.15 秒约等于空旷场地。
	var count := int(duration * RATE)
	var mix := PackedFloat32Array()
	mix.resize(count)

	for i in count:
		var t := float(i) / RATE
		var env := exp(-t / (duration * body_decay))
		var noise := randf_range(-1.0, 1.0)
		var tone := sin(t * base_freq * TAU) * 0.6 + sin(t * base_freq * 2.3 * TAU) * 0.4
		var body := noise * noise_mix + tone * (1.0 - noise_mix)
		if i < 64:
			body += randf_range(-1.0, 1.0) * 0.8
		if crack_freq > 0.0:
			# 高频瞬态 + 噪声边缘：纯正弦像口哨，混噪声才有"啪"的空气感。
			body += ((sin(t * crack_freq * TAU) * 0.6 + randf_range(-1.0, 1.0) * 0.4)
					* exp(-t / 0.006) * 0.9)
		mix[i] = body * env * 0.9

	if tail > 0.0:
		# 三层错开的反射（30/68/110ms），增益按 tail 长度缩放。
		# 就地累加形成自然的多次回响，总增益 < 1 所以不会发散。
		var tail_scale := clampf(tail / 0.15, 0.0, 1.0)
		var offsets := [0.03, 0.068, 0.11]
		var gains := [0.30, 0.16, 0.08]
		for k in offsets.size():
			var off := int(float(offsets[k]) * RATE)
			var g := float(gains[k]) * tail_scale
			for i in range(off, count):
				mix[i] += mix[i - off] * g
		# 叠加回响后峰值会超过 1，用软削波压住，比硬 clamp 更像真实枪声的饱和。
		for i in count:
			mix[i] = _soft_clip(mix[i], 0.7)

	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	for i in count:
		_write(bytes, i, clampf(mix[i], -1.0, 1.0))

	return _make_wav(bytes)


func _make_whiz() -> AudioStreamWAV:
	# 0.16 秒高频扫频：相位连续积分，频率从 3200 Hz 落到 900 Hz，
	# 听感是子弹从耳边掠过；叠一点噪声，避免纯正弦像口哨。
	var duration := 0.16
	var count := int(duration * RATE)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	var phase := 0.0
	for i in count:
		var t := float(i) / RATE
		var freq := lerpf(3200.0, 900.0, t / duration)
		phase += freq / RATE * TAU
		var env := exp(-t / 0.055)
		var tone := sin(phase) * 0.65 + randf_range(-1.0, 1.0) * 0.35
		_write(bytes, i, clampf(tone * env * 0.8, -1.0, 1.0))
	return _make_wav(bytes)


## 肉体命中：湿闷的"噗"。没有高频，只有 95Hz 的低频冲击 + 低通噪声（肉/衣服的钝响）。
## 0.16 秒收完，全自动扫射时相邻两发不会糊成一片。
func _make_flesh_hit() -> AudioStreamWAV:
	var duration := 0.16
	var count := int(duration * RATE)
	var body := _lowpass(_white(count), 0.08)
	var mix := PackedFloat32Array()
	mix.resize(count)
	for i in count:
		var t := float(i) / RATE
		var thump := sin(t * 95.0 * TAU) * exp(-t / 0.028) * 0.7
		var squelch := body[i] * exp(-t / 0.045) * 2.2
		mix[i] = thump + squelch
	return _finalize(mix, 0.5)


## 玻璃命中：四片高频碎响错开 0~41ms，每片 30ms 衰减，再叠一层 4.2kHz 的短嘶。
## 四片用非整数比（2600/3900/5200/3100Hz），听不出音高，只有"哗啦"的碎感。
func _make_glass_break() -> AudioStreamWAV:
	var duration := 0.45
	var count := int(duration * RATE)
	var hiss := _bandpass(_white(count), 4200.0, 0.7)
	var starts := [0.0, 0.012, 0.027, 0.041]
	var freqs := [2600.0, 3900.0, 5200.0, 3100.0]
	var mix := PackedFloat32Array()
	mix.resize(count)
	for i in count:
		var t := float(i) / RATE
		var v := 0.0
		for k in starts.size():
			var t0: float = starts[k]
			if t < t0:
				continue
			var dt := t - t0
			v += sin(dt * float(freqs[k]) * TAU) * exp(-dt / 0.03) * 0.3
		if t < 0.08:
			v += hiss[i] * exp(-t / 0.02) * 1.2
		mix[i] = v
	return _finalize(mix, 0.45)


## 木头命中：低中频的"咚" + 短促木纤维"啪"。0.18 秒收完，扫射不会糊成一片。
func _make_wood_hit() -> AudioStreamWAV:
	var duration := 0.18
	var count := int(duration * RATE)
	var knock := _bandpass(_white(count), 780.0, 0.6)
	var mix := PackedFloat32Array()
	mix.resize(count)
	for i in count:
		var t := float(i) / RATE
		var body := sin(t * 165.0 * TAU) * exp(-t / 0.035) * 0.7
		var crack := knock[i] * exp(-t / 0.016) * 1.6
		mix[i] = body + crack
	return _finalize(mix, 0.45)


## 金属命中：非整数比的高频泛音（1780/2690/4130Hz）错开衰减，像弹头打铁皮的脆响。
## 和 armor_hit 的短促"叮"不同，金属有更长的余振尾巴。
func _make_metal_hit() -> AudioStreamWAV:
	var duration := 0.3
	var count := int(duration * RATE)
	var click := _bandpass(_white(count), 5200.0, 0.8)
	var freqs := [1780.0, 2690.0, 4130.0]
	var decays := [0.085, 0.055, 0.03]
	var mix := PackedFloat32Array()
	mix.resize(count)
	for i in count:
		var t := float(i) / RATE
		var v := 0.0
		for k in freqs.size():
			v += sin(t * float(freqs[k]) * TAU) * exp(-t / float(decays[k])) * 0.34
		v += click[i] * exp(-t / 0.006) * 1.4
		mix[i] = v
	return _finalize(mix, 0.5)


## 混凝土命中：干燥的碎砂"沙" + 低频闷震。没有金属的泛音，一听就是墙灰。
func _make_concrete_hit() -> AudioStreamWAV:
	var duration := 0.16
	var count := int(duration * RATE)
	var grit := _bandpass(_white(count), 1350.0, 0.5)
	var mix := PackedFloat32Array()
	mix.resize(count)
	for i in count:
		var t := float(i) / RATE
		var thump := sin(t * 96.0 * TAU) * exp(-t / 0.03) * 0.5
		var sand := grit[i] * exp(-t / 0.03) * 1.8
		mix[i] = thump + sand
	return _finalize(mix, 0.45)


func _make_click(freq: float, duration: float, noise_mix: float) -> AudioStreamWAV:
	var count := int(duration * RATE)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)

	for i in count:
		var t := float(i) / RATE
		var env := exp(-t / (duration * 0.12))
		var noise := randf_range(-1.0, 1.0) * noise_mix
		var tone := sin(t * freq * TAU) * (1.0 - noise_mix)
		_write(bytes, i, clampf((tone + noise) * env, -1.0, 1.0))

	return _make_wav(bytes)


func _make_explosion() -> AudioStreamWAV:
	# 四层叠加，时长从 0.9 秒拉到 1.6 秒，尾巴才有"爆炸之后的余响"：
	#   亚低频冲击（胸口那一下） + 低通噪声轰鸣 + 起爆裂响 + 砖石碎屑尾音。
	var duration := 1.6
	var count := int(duration * RATE)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	# 两个一阶低通：low 做厚实的 body，rumble 做更长更低的余震。
	var low := 0.0
	var rumble := 0.0
	var debris := 0.0

	for i in count:
		var t := float(i) / RATE
		var raw := randf_range(-1.0, 1.0)
		low = low * 0.92 + raw * 0.08
		rumble = rumble * 0.997 + raw * 0.003
		var sub := sin(t * 42.0 * TAU) * exp(-t / 0.42) * 0.85
		var body := low * exp(-t / 0.30) * 3.4
		var crack := raw * exp(-t / 0.018) * 0.95
		# 碎屑：随机稀疏的短促脉冲，衰减比本体慢，像碎石落地。
		debris = maxf(0.0, debris - 0.00004)
		if randf() < 0.0018 * exp(-t / 0.8):
			debris = randf_range(0.25, 0.6)
		var tail := (rumble * 6.0 + debris * raw) * exp(-t / 0.9) * 0.55
		_write(bytes, i, clampf(sub + body + crack + tail, -1.0, 1.0))

	return _make_wav(bytes)


func _make_step() -> AudioStreamWAV:
	# 三层混合：脚掌低频 + 鞋底摩擦 + 碎石高频，各自独立衰减。
	var duration := 0.16
	var count := int(duration * RATE)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)

	for i in count:
		var t := float(i) / RATE
		var thump := sin(t * 62.0 * TAU) * exp(-t / 0.04) * 0.55
		var body := randf_range(-1.0, 1.0) * exp(-t / 0.05) * 0.33
		var scrape := randf_range(-1.0, 1.0) * exp(-t / 0.1) * 0.16
		_write(bytes, i, clampf(thump + body + scrape, -1.0, 1.0))

	return _make_wav(bytes)


func _make_switch() -> AudioStreamWAV:
	# 两次机械咔哒叠加一点弹簧余音。
	var duration := 0.2
	var count := int(duration * RATE)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)

	for i in count:
		var t := float(i) / RATE
		var click_a := sin(t * 920.0 * TAU) * exp(-t / 0.012) * 0.5
		var click_b := 0.0
		if t > 0.07:
			var t2 := t - 0.07
			click_b = sin(t2 * 640.0 * TAU) * exp(-t2 / 0.016) * 0.45
		var rattle := randf_range(-1.0, 1.0) * exp(-t / 0.02) * 0.22
		_write(bytes, i, clampf(click_a + click_b + rattle, -1.0, 1.0))

	return _make_wav(bytes)


func _make_kill_confirm() -> AudioStreamWAV:
	# 金属撞击 + 短促上扬音：0.03 秒内的高频瞬态（2500/3800Hz、8ms 衰减）给"叮"的锐度，
	# 10ms 后 980Hz 主音（叠 2 次谐波）撑住厚度，50ms 再叠 1480Hz 第二音上扬收尾。
	# 最后过 tanh(x*1.5)：轻度饱和给两层正弦加上奇次谐波，去掉"手机提示音"那种纯净电子味。
	var duration := 0.18
	var count := int(duration * RATE)
	var mix := PackedFloat32Array()
	mix.resize(count)

	for i in count:
		var t := float(i) / RATE
		var v := 0.0
		if t < 0.03:
			# 高频瞬态：两片金属的非整数比（2500:3800）避免听出音高，只留下"铛"的质感。
			v += (sin(t * 2500.0 * TAU) * 0.6 + sin(t * 3800.0 * TAU) * 0.4) * exp(-t / 0.008)
		if t >= 0.01:
			var t1 := t - 0.01
			v += (sin(t1 * 980.0 * TAU) + sin(t1 * 1960.0 * TAU) * 0.35) * exp(-t1 / 0.045)
		if t >= 0.05:
			var t2 := t - 0.05
			v += sin(t2 * 1480.0 * TAU) * exp(-t2 / 0.05) * 0.6
		mix[i] = tanh(v * 1.5)

	return _finalize(mix, 0.45)


func _make_body_fall() -> AudioStreamWAV:
	# 三段叠成一次倒地的完整过程，每段起止时间错开，才不会听成一个大"咚"：
	#   0-0.08s   撞击：55Hz + 90Hz，衰减 0.03，给躯干砸地的重量和硬度
	#   0.08-0.35s 滚动：300Hz 带通噪声，衰减 0.18，身体在地面滑/滚
	#   0.2-0.45s  衣料：1800Hz 带通噪声 + 3ms 随机幅度调制，布料抖动的细碎声
	# 同一段白噪声分两路带通，两层的颗粒感同源，叠起来更像"同一个身体"而不是三个人。
	var duration := 0.5
	var count := int(duration * RATE)
	var white := _white(count)
	var roll := _bandpass(white, 300.0, 0.55)
	var cloth := _bandpass(white, 1800.0, 0.5)

	var mix := PackedFloat32Array()
	mix.resize(count)
	var cloth_amp := 1.0
	var cloth_block := int(RATE * 0.003)

	for i in count:
		var t := float(i) / RATE
		var v := 0.0
		if t < 0.08:
			# 撞击：55Hz 是躯干基频，90Hz 补"骨头/装备"的硬度；衰减极快，只留冲击的形。
			v += (sin(t * 55.0 * TAU) * 0.65 + sin(t * 90.0 * TAU) * 0.35) * exp(-t / 0.03)
		if t >= 0.08 and t < 0.35:
			var tr := t - 0.08
			# 20ms 冲起，避免滚动层被撞击声完全盖住；之后按 0.18 衰减。
			v += roll[i] * minf(tr / 0.02, 1.0) * exp(-tr / 0.18) * 0.8
		if t >= 0.2 and t < 0.45:
			# 每 3ms 换一次随机增益：布料摩擦是断续的细响，用慢速随机包络比白噪声更"窸窣"。
			if i % cloth_block == 0:
				cloth_amp = randf_range(0.35, 1.0)
			var tc := t - 0.2
			v += cloth[i] * cloth_amp * minf(tc / 0.03, 1.0) * exp(-tc / 0.12) * 0.5
		mix[i] = v

	return _finalize(mix, 0.75)


func _make_enemy_death() -> AudioStreamWAV:
	# 死亡低吼：基频 165→95Hz 线性下滑（声带松弛），叠 2/3 次谐波保住人声厚度。
	# 气声占比从 30% 一路涨到 70%：越到后面声带越闭合不住、只剩漏气，
	# 这比整体音量衰减更像"断气"。超过 0.6 的部分走 tanh 软削波，制造声带失控的破音。
	var duration := 0.45
	var count := int(duration * RATE)
	var white := _white(count)
	# 气声层用 alpha 0.35 的低通：太闷不像"嘶"，太亮又盖过人声。
	var air := _lowpass(white, 0.35)

	var phase := 0.0
	var mix := PackedFloat32Array()
	mix.resize(count)

	for i in count:
		var t := float(i) / RATE
		var p := clampf(t / duration, 0.0, 1.0)
		var freq := lerpf(165.0, 95.0, p)
		# 按瞬时频率累加相位，滑音全程连续，不会出现旧版随机跳频的"电音跳跃"。
		phase += TAU * freq / RATE
		var voice := _harmonics(phase, 3)
		var noise_mix := lerpf(0.3, 0.7, p)
		var env := minf(t / 0.02, 1.0) * pow(1.0 - p, 1.2)
		var v := (voice * (1.0 - noise_mix) + air[i] * noise_mix * 1.4) * env
		v = _soft_clip(v, 0.6)
		# 末尾 0.08 秒强制淡出：波形不在零点截断，循环/重播时不会有"啪"的爆音。
		v *= minf((duration - t) / 0.08, 1.0)
		mix[i] = v

	return _finalize(mix, 0.55)


func _make_breath_heavy() -> AudioStreamWAV:
	# 三个"共鸣腔"叠成一次完整呼吸：鼻腔(1000Hz)负责吸气的高频嘶声，
	# 喉咙(300Hz)给中频厚度，胸腔(115Hz)给呼气的低频重量。
	# 三层取自同一段白噪声再分别带通，颗粒感同源，不会像三台合成器各响各的。
	var duration := 0.9
	var count := int(duration * RATE)
	var white := _white(count)
	var nasal := _bandpass(white, 1000.0, 0.55)
	var throat := _bandpass(white, 300.0, 0.6)
	var chest := _bandpass(white, 115.0, 0.55)
	# "呼"声是纯低通噪声（alpha 0.05 即 y=y*0.95+x*0.05），只留气团感、不带高频嘶声。
	var husk := _lowpass(white, 0.05)

	var inhale_end := 0.35
	var pause_end := 0.40
	var exhale_end := 0.85

	var mix := PackedFloat32Array()
	mix.resize(count)
	for i in count:
		var t := float(i) / RATE
		var v := 0.0
		if t < inhale_end:
			# 吸气用半正弦包络：从零渐强再收口，鼻道权重最高——真实吸气是"嘶"不是"呼"。
			var env := sin(t / inhale_end * PI)
			v = nasal[i] * env + throat[i] * env * 0.45 + chest[i] * env * 0.12
		elif t < pause_end:
			# 换气停顿留 50ms 真空白，比任何淡入淡出都更像人。
			v = 0.0
		elif t < exhale_end:
			var p := (t - pause_end) / (exhale_end - pause_end)
			# 呼气前 10% 冲起再线性回落，胸腔权重最大，喉咙次之。
			var env := minf(p / 0.1, 1.0) * (1.0 - p)
			v = chest[i] * env + throat[i] * env * 0.7 + nasal[i] * env * 0.3
			if p > 0.7:
				# 呼气末尾补一点"呼"：半正弦鼓一下低通气流，模拟气流冲过嘴唇的松垮感。
				v += husk[i] * sin((p - 0.7) / 0.3 * PI) * 0.5
		mix[i] = v

	# 整体再过一次一阶低通（alpha 0.3），磨掉带通滤波器残留的颗粒感。
	return _finalize(_lowpass(mix, 0.3), 0.32)


func _make_heartbeat() -> AudioStreamWAV:
	# 真实心音是瓣膜先后关闭的两声：S1（房室瓣，低频钝而长）和 S2（主动脉瓣，稍高更短更轻）。
	# 每声用两个正弦叠出"噗"的钝感，再混一点低通噪声做胸腔共鸣——纯正弦就是电子鼓机。
	var duration := 0.5
	var count := int(duration * RATE)
	var white := _white(count)
	# alpha 0.02 只剩 100Hz 以下的隆隆声，正好是胸腔壁被心音带着震的那部分。
	var rumble := _lowpass(white, 0.02)

	var s2_start := 0.26
	var mix := PackedFloat32Array()
	mix.resize(count)
	for i in count:
		var t := float(i) / RATE
		var v := 0.0
		if t < 0.12:
			# S1：55Hz 是心肌收缩的低频主体，80Hz 补瓣膜关闭的硬度；0.12 秒内收完。
			var env := minf(t / 0.004, 1.0) * exp(-t / 0.05)
			env *= clampf((0.12 - t) / 0.02, 0.0, 1.0)
			v += (sin(t * 55.0 * TAU) * 0.62 + sin(t * 80.0 * TAU) * 0.38) * env
			v += rumble[i] * env * 0.35
		if t >= s2_start and t < s2_start + 0.09:
			# S2：停顿 0.14 秒后，75+110Hz、衰减 0.035，整体音量压到 S1 的 70%（约低 30%）。
			var t2 := t - s2_start
			var env2 := minf(t2 / 0.004, 1.0) * exp(-t2 / 0.035)
			v += (sin(t2 * 75.0 * TAU) * 0.6 + sin(t2 * 110.0 * TAU) * 0.4) * env2 * 0.7
			v += rumble[i] * env2 * 0.2
		mix[i] = v

	return _finalize(mix, 0.5)


## C-130 的涡桨循环音，3 秒无缝循环。
## 用合成而不是采样：飞越要靠实时改 pitch 做多普勒、靠 3D 衰减做远近，
## 采样只能原样播放，"从我头顶掠过去"的连续感做不出来；也完全没有版权问题。
## 所有频率都取 3 秒的整数倍周期（68Hz=204 周、34Hz=102 周、2400Hz=7200 周），
## 首尾相接不会出现咔哒声。
func c130_loop() -> AudioStream:
	if not _streams.has("c130_loop"):
		var wav := _make_c130_loop()
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = wav.data.size() / 2
		_streams["c130_loop"] = wav
	return _streams["c130_loop"]


func _make_c130_loop() -> AudioStreamWAV:
	var duration := 3.0
	var count := int(duration * RATE)
	var white := _white(count)
	# 气流：alpha 0.08 低通后是一层"呼呼"的宽带底噪。太亮会盖掉桨叶拍频。
	var air := _lowpass(white, 0.08)
	# 四台 T56 的转速不会完全一致，只在千分之几上差开，
	# 混在一起就是那种缓慢起伏的"嗡嗡"——单台发动机做不出这个。
	var rates := [1.0, 1.004, 0.997, 1.001]
	var mix := PackedFloat32Array()
	mix.resize(count)
	for i in count:
		var t := float(i) / RATE
		var v := 0.0
		# 桨叶通过频率：四叶桨在 1020rpm 下是 68Hz，二次谐波给"啪"的硬度。
		for r in rates:
			v += sin(t * 68.0 * r * TAU) * 0.12
			v += sin(t * 136.0 * r * TAU) * 0.045
		# 涡轮燃烧的低频轰鸣。
		v += sin(t * 34.0 * TAU) * 0.20
		# 涡轮啸叫：很轻，但它才是"涡桨"而不是"风扇"的区别。
		v += sin(t * 2400.0 * TAU) * 0.018
		v += sin(t * 3610.0 * TAU) * 0.010
		v += air[i] * 1.6
		mix[i] = v
	return _finalize(mix, 0.38)


func _make_grunt() -> AudioStreamWAV:	# 人声不是锯齿波，而是一串整数倍谐波、振幅按 1/k 递减（见 _harmonics）。
	# 基频 130→95Hz 线性下滑模拟声带松弛；每 5ms 给频率加 ±2% 抖动，
	# 模拟声带振动的不完美——这点"毛边"正是合成音最缺的人味。
	var duration := 0.34
	var count := int(duration * RATE)
	var white := _white(count)
	# 气声用 alpha 0.15 的低通：保留一点"呵"的粗糙感，但不能盖过泛音主体。
	var breath := _lowpass(white, 0.15)

	var phase := 0.0
	var jitter := 1.0
	var jitter_step := int(RATE * 0.005)
	var mix := PackedFloat32Array()
	mix.resize(count)

	for i in count:
		var t := float(i) / RATE
		if i % jitter_step == 0:
			jitter = 1.0 + randf_range(-0.02, 0.02)
		var freq := lerpf(130.0, 95.0, clampf(t / duration, 0.0, 1.0)) * jitter
		# 相位按瞬时频率累加：直接写 sin(t*freq) 在频率变化时会产生相位跳变，听起来"打嗝"。
		phase += TAU * freq / RATE
		var voice := _harmonics(phase, 4)
		# 包络：20ms 快速起音 → 持续到 0.24 秒 → 0.1 秒衰减（时间常数 0.045，收得干净）。
		var env := minf(t / 0.02, 1.0)
		if t > 0.24:
			env *= exp(-(t - 0.24) / 0.045)
		# 末尾 20ms 软收尾，防止波形在非零点被截断。
		env *= minf((duration - t) / 0.02, 1.0)
		mix[i] = voice * env * 0.7 + breath[i] * env * 0.15

	return _finalize(mix, 0.45)


func _make_flash() -> AudioStreamWAV:
	# 闪光弹爆响：高频爆裂（20ms）+ 低频轰响（160ms）+ 一点 3.2kHz 金属余音。
	# 耳鸣不放在这里：致盲可能只命中近处、也可能延迟触发，单独由 tinnitus 表现。
	var duration := 0.55
	var count := int(duration * RATE)
	var bytes := PackedByteArray()
	bytes.resize(count * 2)

	for i in count:
		var t := float(i) / RATE
		var crack := randf_range(-1.0, 1.0) * exp(-t / 0.02) * 0.9
		var boom := sin(t * 70.0 * TAU) * exp(-t / 0.16) * 0.55
		var ring := sin(t * 3200.0 * TAU) * exp(-t / 0.35) * 0.12
		_write(bytes, i, clampf(crack + boom + ring, -1.0, 1.0))

	return _make_wav(bytes)


func _make_tinnitus() -> AudioStreamWAV:
	# 耳鸣：4000Hz 纯正弦 + 缓慢指数衰减，总长 4 秒（原来 2 秒，配合更长的白屏）。
	# 起音 30ms 淡入、末尾 120ms 淡出，避免波形在非零点截断产生"啪"声；
	# 峰值压到 0.3，只做持续刺激，不能盖过枪声和脚步。
	var duration := 4.0
	var count := int(duration * RATE)
	var mix := PackedFloat32Array()
	mix.resize(count)

	for i in count:
		var t := float(i) / RATE
		var env := exp(-t / 2.0)
		env *= minf(t / 0.03, 1.0)
		env *= minf((duration - t) / 0.12, 1.0)
		# 高频耳鸣叠一层低八度的"嗡嗡"，长时间听不刺耳。
		mix[i] = (sin(t * 4000.0 * TAU) * 0.8 + sin(t * 2000.0 * TAU) * 0.25) * env

	return _finalize(mix, 0.3)


func _white(count: int) -> PackedFloat32Array:
	# 整段音效共用一段白噪声再分路滤波：各层颗粒同源，叠起来才像"同一个声源"。
	var out := PackedFloat32Array()
	out.resize(count)
	for i in count:
		out[i] = randf_range(-1.0, 1.0)
	return out


func _lowpass(samples: PackedFloat32Array, alpha: float) -> PackedFloat32Array:
	# 一阶低通 y[i] = y[i-1]*(1-alpha) + x[i]*alpha。alpha 越小越闷，用来削白噪声的"刺"。
	var out := PackedFloat32Array()
	out.resize(samples.size())
	var y := 0.0
	for i in samples.size():
		y = y * (1.0 - alpha) + samples[i] * alpha
		out[i] = y
	return out


func _bandpass(samples: PackedFloat32Array, center_freq: float, damping: float) -> PackedFloat32Array:
	# Chamberlin 状态变量滤波器，取 band 输出即带通。
	# damping 越小带宽越窄、越"嗡"；0.5-0.6 正好模拟鼻腔/喉咙这类有阻尼的腔体共鸣。
	# 中心频率上限卡在 0.16*RATE 以内，保证二阶滤波器的稳定性。
	var out := PackedFloat32Array()
	out.resize(samples.size())
	var f := 2.0 * sin(PI * clampf(center_freq, 20.0, RATE * 0.16) / RATE)
	var low := 0.0
	var band := 0.0
	for i in samples.size():
		var high := samples[i] - low - damping * band
		band += f * high
		low += f * band
		out[i] = band
	return out


func _harmonics(phase: float, count: int) -> float:
	# 自然泛音分布是基频 + 整数倍谐波、振幅按 1/k 递减，这是人声/管乐器的共同特征，
	# 比锯齿波（各次谐波等幅）更接近真实声带。phase 由调用方按瞬时频率累加，
	# 所以滑音和抖动都不会造成相位跳变。
	var s := 0.0
	for k in range(1, count + 1):
		s += sin(phase * float(k)) / float(k)
	return s


func _soft_clip(x: float, threshold: float) -> float:
	# 软削波：threshold 以下原样通过，以上用 tanh 压向 1.0。
	# 和直接 tanh(x) 不同，这里在阈值处连续，破音是"挤"出来的而不是"断"出来的。
	var a := absf(x)
	if a <= threshold:
		return x
	var room := 1.0 - threshold
	return signf(x) * (threshold + tanh((a - threshold) / room) * room)


func _finalize(samples: PackedFloat32Array, peak: float) -> AudioStreamWAV:
	# 统一按实际最大绝对值归一化到目标峰值：多层叠加后的理论峰值很难手算，
	# 归一化既保证绝不超出 -1..1，又让每个音效的响度可控（peak 参数就是听觉音量），
	# 同时保留各层之间的相对比例。最后再 clampf 兜底防浮点误差。
	var top := 0.0001
	for i in samples.size():
		top = maxf(top, absf(samples[i]))
	var gain := peak / top
	var bytes := PackedByteArray()
	bytes.resize(samples.size() * 2)
	for i in samples.size():
		_write(bytes, i, clampf(samples[i] * gain, -1.0, 1.0))
	return _make_wav(bytes)


func _write(bytes: PackedByteArray, index: int, sample: float) -> void:
	var v := int(sample * 32767.0)
	bytes[index * 2] = v & 0xFF
	bytes[index * 2 + 1] = (v >> 8) & 0xFF


func _make_wav(bytes: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.stereo = false
	stream.data = bytes
	return stream
