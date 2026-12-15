extends Node

## 动态音乐导演：探索 / 战斗 / 濒死 / 结算四层，等功率交叉淡入淡出。
##
## 资源策略：优先扫 res://audio/music 下的真实 stem（按文件名关键词分层：
## explore/ambient、combat/fight、critical/danger、result/win）。
## 当前项目没有任何音乐素材，所以默认走 music_synth.gd 的程序化合成：
## 每层是一段 16 秒（8 小节 @120 BPM）的乐句——垫底和弦、贝斯、鼓按情绪编排，
## 不是循环 drone。合成在后台线程一次算完，主线程不卡顿。
## 真实 stem 放进去后自动优先使用，不需要改代码。
##
## 换层节奏：玩家状态驱动（敌人数量 / 交火 / 血量），方向不对等——
## 变紧张 2.5 秒内响应，变平静至少等 15 秒。打两枪就换一次曲、清场立刻掉层，两头都不对。
##
## 本脚本不持有任何游戏节点引用：状态由外部 set_state()/play_result() 驱动，
## 由 main.gd 或 hud.gd 添加即可。

signal layer_changed(layer: String)

const MUSIC_BUS := "Music"
const MUSIC_DIRS: Array[String] = ["res://audio/music", "res://assets/audio/music"]
const LAYERS: Array[String] = ["explore", "combat", "critical", "result"]
const LAYER_KEYWORDS: Dictionary = {
	"explore": ["explore", "ambient", "calm", "stealth", "tense"],
	"combat": ["combat", "fight", "battle", "action", "assault"],
	"critical": ["critical", "danger", "low", "wounded", "panic"],
	"result": ["result", "win", "victory", "settle", "debrief", "extract"],
}
const AUDIO_EXTENSIONS: Array[String] = ["ogg", "wav", "mp3"]
const MUSIC_TRIM_DB := -4.0
const SILENT_DB := -80.0
const SYNC_INTERVAL := 0.15

## 程序化合成：music_synth.gd 按情绪生成 16 秒乐句，后台线程一次算完。
## 想换成真人录制的 stem，把 ogg 丢进 res://audio/music/ 即可自动接管。
const SYNTH_FALLBACK := true
const MusicSynthScript := preload("res://scripts/audio/music_synth.gd")
## 换层节奏：往紧张的方向（探索→战斗→濒死）2.5 秒内就响应，
## 打起来立刻有音乐；往平静的方向至少要等 15 秒，清场后不会一停下就掉层。
const RISE_DWELL := 2.5
const FALL_DWELL := 15.0
## 层之间的强弱次序，只用它判断这次换层是升还是降。
const LAYER_RANK: Dictionary = {"explore": 0, "combat": 1, "critical": 2, "result": 3}
const FADE_RISE := 1.1
const FADE_NORMAL := 2.6
const FADE_RESULT := 1.6

var _players: Dictionary = {}
var _weights: Dictionary = {}
var _real_audio: Dictionary = {}
var _synth_cache: Dictionary = {}
var _tween: Tween = null
## 合成线程：四层共用一次后台任务，算完用 call_deferred 交回主线程。
var _synth_task: int = -1
var _synth_done: bool = false
## 当前层已经待了多久；每次换层归零，用来压住过于频繁的切换。
var _dwell: float = 0.0
## 合成抖动种子：同一情绪每局乐句略有不同，靠它区分，不影响调性与速度。
var _variant: int = 0
var _bus_index: int = -1
var _bus_db: float = 0.0
var _result_active: bool = false
var _victory: bool = false
var _last_enemy_count: int = 0
var _last_health: float = 1.0
var _last_in_combat: bool = false
var _sync_left: float = 0.0


func _ready() -> void:
	add_to_group("music_director")
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_setup_bus()
	_scan_real_audio()
	for layer: String in LAYERS:
		var player: AudioStreamPlayer = AudioStreamPlayer.new()
		player.name = "Music_" + layer
		player.bus = MUSIC_BUS
		player.volume_db = SILENT_DB
		add_child(player)
		_players[layer] = player
		_weights[layer] = 0.0
	# 每局进图用不同的抖动种子，同一个情绪的乐句不会每把一模一样。
	_variant = randi() % 3
	_start_synth_build()
	_ensure_layer("explore")
	_weights["explore"] = 1.0
	_apply_weights()
	# 开局直接就是探索层，没有淡入过程；把驻留时间置满，第一枪打响就该切战斗。
	_dwell = FALL_DWELL


func _process(delta: float) -> void:
	_dwell += delta
	# 主音量可能被暂停菜单改动，每 0.25 秒同步一次总线音量；不是逐帧写 AudioServer。
	_sync_left -= delta
	if _sync_left > 0.0:
		return
	_sync_left = SYNC_INTERVAL
	# 合成在后台线程，算完之前 _ensure_layer 拿不到流；每次同步时补一次。
	_retry_pending_layers()
	var target_db: float = _target_bus_db()
	if not is_equal_approx(target_db, _bus_db):
		_bus_db = target_db
		if _bus_index >= 0:
			AudioServer.set_bus_volume_db(_bus_index, _bus_db)


func _setup_bus() -> void:
	_bus_index = AudioServer.get_bus_index(MUSIC_BUS)
	if _bus_index < 0:
		AudioServer.add_bus()
		_bus_index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(_bus_index, MUSIC_BUS)
		AudioServer.set_bus_send(_bus_index, "Master")
	_bus_db = _target_bus_db()
	AudioServer.set_bus_volume_db(_bus_index, _bus_db)
	AudioServer.set_bus_mute(_bus_index, false)


## 主音量跟随 Sfx.master_volume（如果 Sfx 不在，音乐独立按 0 dB）。
## 用 get_node_or_null 而不是硬依赖，本脚本可以被单独 add 到任何场景。
func _target_bus_db() -> float:
	var sfx: Node = get_node_or_null("/root/Sfx")
	if sfx == null:
		return 0.0
	var master: float = float(sfx.get("master_volume"))
	var music: float = float(sfx.get("music_volume"))
	return linear_to_db(clampf(master * music, 0.0001, 1.0))


func _scan_real_audio() -> void:
	_real_audio.clear()
	for layer: String in LAYERS:
		_real_audio[layer] = []
	for dir_path: String in MUSIC_DIRS:
		if not DirAccess.dir_exists_absolute(dir_path):
			continue
		var files: PackedStringArray = DirAccess.get_files_at(dir_path)
		for file_name: String in files:
			var ext: String = file_name.get_extension().to_lower()
			if not AUDIO_EXTENSIONS.has(ext):
				continue
			var full_path: String = dir_path.path_join(file_name)
			if not ResourceLoader.exists(full_path):
				continue
			var stream: Resource = load(full_path)
			if stream == null:
				continue
			_enable_loop(stream)
			var base_name: String = file_name.get_basename().to_lower()
			for layer: String in LAYERS:
				var keywords: Array = LAYER_KEYWORDS[layer]
				if _matches_keyword(base_name, keywords):
					var arr: Array = _real_audio[layer]
					arr.append(stream)
					break


func _matches_keyword(base_name: String, keywords: Array) -> bool:
	for word in keywords:
		if base_name.contains(String(word)):
			return true
	return false


func _enable_loop(stream: Resource) -> void:
	if stream is AudioStreamOggVorbis:
		(stream as AudioStreamOggVorbis).loop = true
	elif stream is AudioStreamMP3:
		(stream as AudioStreamMP3).loop = true
	elif stream is AudioStreamWAV:
		var wav: AudioStreamWAV = stream as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = int(wav.get_length() * float(wav.mix_rate))


func _ensure_layer(layer: String) -> void:
	if not _players.has(layer):
		return
	var player: AudioStreamPlayer = _players[layer]
	if player.stream != null:
		return
	var real: Array = _real_audio.get(layer, [])
	if not real.is_empty():
		player.stream = real[randi() % real.size()] as AudioStream
		return
	if not SYNTH_FALLBACK or not _synth_cache.has(layer):
		# 合成还在后台算：先空着，_retry_pending_layers 会补上。
		return
	player.stream = _synth_cache[layer] as AudioStream


## 外部驱动入口：敌人数量、玩家血量比例（0..1）、是否交火。
## 每帧调也可以，内部有 0.15 秒节流；变化不大时不重启动画，避免淡入淡出被反复打断。
func set_state(enemy_count: int, health_ratio: float, in_combat: bool) -> void:
	_last_enemy_count = maxi(0, enemy_count)
	_last_health = clampf(health_ratio, 0.0, 1.0)
	_last_in_combat = in_combat
	if _result_active:
		return
	var target: Dictionary = compute_weights(enemy_count, health_ratio, in_combat)
	# 权重变化太小就不动：状态在阈值附近抖动时不该反复重启淡化。
	if _max_delta(target, _weights) < 0.10:
		return
	var rising: bool = int(LAYER_RANK.get(_dominant(target), 0)) \
			> int(LAYER_RANK.get(current_layer(), 0))
	# 升层快、降层慢：紧张的音乐必须马上到，放松的音乐不急着回。
	if _dwell < (RISE_DWELL if rising else FALL_DWELL):
		return
	_fade_to(target, FADE_RISE if rising else FADE_NORMAL)


## 结算层：撤离成功给大三和弦，阵亡延续濒死层。
func play_result(victory: bool) -> void:
	_result_active = true
	_victory = victory
	if victory:
		_fade_to({"explore": 0.0, "combat": 0.0, "critical": 0.0, "result": 1.0}, FADE_RESULT)
	else:
		_fade_to({"explore": 0.0, "combat": 0.0, "critical": 1.0, "result": 0.0}, FADE_RESULT)


func stop(fade_seconds: float = 1.5) -> void:
	_result_active = false
	_fade_to({"explore": 0.0, "combat": 0.0, "critical": 0.0, "result": 0.0}, fade_seconds)


## 纯函数：把「敌人数量 / 血量 / 交火」换算成四层权重（未归一化）。
func compute_weights(enemy_count: int, health_ratio: float, in_combat: bool) -> Dictionary:
	var count: int = maxi(0, enemy_count)
	var health: float = clampf(health_ratio, 0.0, 1.0)
	var tension: float = clampf(float(count) / 5.0, 0.0, 1.0)
	if in_combat:
		tension = maxf(tension, 0.55) + 0.20
	tension = clampf(tension, 0.0, 1.0)
	var critical: float = clampf((0.35 - health) / 0.25, 0.0, 1.0)
	if health <= 0.10:
		critical = 1.0
	var explore: float = (1.0 - tension) * (1.0 - critical)
	var combat: float = tension * (1.0 - critical)
	return {
		"explore": explore,
		"combat": combat,
		"critical": critical,
		"result": 0.0,
	}


## 当前权重最大的一层，供 HUD 调试显示。
func current_layer() -> String:
	return _dominant(_weights)


## 一组权重里最突出的层；current_layer 与换层判断共用，避免两处排序逻辑不一致。
func _dominant(weights: Dictionary) -> String:
	var best: String = "explore"
	var best_weight: float = -1.0
	for layer: String in LAYERS:
		var weight: float = float(weights.get(layer, 0.0))
		if weight > best_weight:
			best_weight = weight
			best = layer
	return best


func _fade_to(target: Dictionary, seconds: float) -> void:
	if not is_inside_tree():
		return
	var normalized: Dictionary = _normalize(target)
	for layer: String in LAYERS:
		if float(normalized.get(layer, 0.0)) > 0.001:
			_ensure_layer(layer)
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_dwell = 0.0
	var from: Dictionary = _weights.duplicate()
	_tween = create_tween()
	_tween.set_trans(Tween.TRANS_SINE)
	_tween.set_ease(Tween.EASE_IN_OUT)
	_tween.tween_method(_apply_blend.bind(from, normalized), 0.0, 1.0, seconds)


## 等功率交叉：对「逐层线性插值后的权重」再做 L2 归一化，
## 两层各 0.5 时总功率仍是 1，听感上不会在中间掉一块音量。
func _apply_blend(t: float, from: Dictionary, to: Dictionary) -> void:
	var blended: Dictionary = {}
	var power: float = 0.0
	for layer: String in LAYERS:
		var value: float = lerpf(float(from.get(layer, 0.0)), float(to.get(layer, 0.0)), t)
		blended[layer] = value
		power += value * value
	var inv: float = 1.0 / sqrt(maxf(power, 0.000001))
	for layer: String in LAYERS:
		blended[layer] = float(blended[layer]) * inv
	_weights = blended
	_apply_weights()
	emit_signal("layer_changed", current_layer())


func _normalize(source: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	var power: float = 0.0
	for layer: String in LAYERS:
		var value: float = maxf(0.0, float(source.get(layer, 0.0)))
		out[layer] = value
		power += value * value
	if power <= 0.000001:
		return out
	var inv: float = 1.0 / sqrt(power)
	for layer: String in LAYERS:
		out[layer] = float(out[layer]) * inv
	return out


func _max_delta(a: Dictionary, b: Dictionary) -> float:
	var delta: float = 0.0
	for layer: String in LAYERS:
		delta = maxf(delta, absf(float(a.get(layer, 0.0)) - float(b.get(layer, 0.0))))
	return delta


func _apply_weights() -> void:
	for layer: String in LAYERS:
		var player: AudioStreamPlayer = _players[layer]
		var weight: float = float(_weights.get(layer, 0.0))
		if weight <= 0.001:
			player.volume_db = SILENT_DB
			continue
		player.volume_db = linear_to_db(weight) + MUSIC_TRIM_DB
		if not player.playing and player.stream != null:
			player.play()


## 后台线程里一次算完四层。合成一段 16 秒乐句要几十万个采样点，
## 放主线程会在进图时卡一下；线程算完再用 call_deferred 把结果交回来。
func _start_synth_build() -> void:
	if not SYNTH_FALLBACK or _synth_task >= 0:
		return
	_synth_task = WorkerThreadPool.add_task(_build_synth_all, false, "music_synth")


func _build_synth_all() -> void:
	# 注意：这里是后台线程，不要碰节点、节点属性或 emit 信号，只用局部变量。
	var out: Dictionary = {}
	for layer: String in LAYERS:
		out[layer] = MusicSynthScript.build(layer, _variant)
	_publish_synth.call_deferred(out)


func _publish_synth(out: Dictionary) -> void:
	if not is_inside_tree():
		return
	_synth_done = true
	for layer: String in LAYERS:
		if out.has(layer):
			_synth_cache[layer] = out[layer]
	_retry_pending_layers()


## 合成还没回来时，当前层没有流可播；每次同步检查一次，回来了立刻接上。
func _retry_pending_layers() -> void:
	for layer: String in LAYERS:
		var player: AudioStreamPlayer = _players[layer]
		if player == null or player.stream != null:
			continue
		if float(_weights.get(layer, 0.0)) <= 0.001:
			continue
		_ensure_layer(layer)
		if player.stream != null:
			player.volume_db = linear_to_db(maxf(float(_weights.get(layer, 0.0)), 0.001)) + MUSIC_TRIM_DB
			player.play()


func _exit_tree() -> void:
	# 退出场景时合成线程可能还在跑：先等它结束，否则节点被释放后 call_deferred 会抛。
	if _synth_task >= 0 and not _synth_done:
		WorkerThreadPool.wait_for_task_completion(_synth_task)
	_synth_task = -1
	if _tween != null and _tween.is_valid():
		_tween.kill()
	for layer: String in LAYERS:
		var player: AudioStreamPlayer = _players.get(layer, null)
		if player != null:
			player.stop()
