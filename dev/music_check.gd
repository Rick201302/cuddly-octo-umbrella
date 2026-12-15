extends Node

## 程序化音乐回归：四层都能合成、不是静音、彼此不是同一段乐句，
## 并且 music_director 的换层被「驻留时间」压住（濒死例外）。
## 用法：godot --headless --path . res://dev/music_check.tscn

const SynthScript := preload("res://scripts/audio/music_synth.gd")
const DirectorScript := preload("res://scripts/audio/music_director.gd")

var _fail := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("  ok  ", label, "  ", detail)
	else:
		_fail += 1
		print("  FAIL ", label, "  ", detail)


func _samples(stream: AudioStreamWAV) -> PackedFloat32Array:
	var data: PackedByteArray = stream.data
	var count: int = data.size() / 2
	var out := PackedFloat32Array()
	out.resize(count)
	for i: int in range(count):
		var v: int = int(data[i * 2]) | (int(data[i * 2 + 1]) << 8)
		if v >= 32768:
			v -= 65536
		out[i] = float(v) / 32768.0
	return out


func _rms(buf: PackedFloat32Array) -> float:
	var sum: float = 0.0
	for v in buf:
		sum += v * v
	return sqrt(sum / maxf(1.0, float(buf.size())))


## 过零率：越低越偏低频垫底，越高说明有鼓/噪声（战斗、濒死）。
func _zcr(buf: PackedFloat32Array) -> float:
	var cross: int = 0
	var prev: float = buf[0]
	for i: int in range(1, buf.size()):
		var cur: float = buf[i]
		if (prev < 0.0 and cur >= 0.0) or (prev >= 0.0 and cur < 0.0):
			cross += 1
		prev = cur
	return float(cross) / maxf(1.0, float(buf.size()))


## 归一化内积：两段越接近越趋近 1，用来证明四层不是同一段乐句。
func _corr(a: PackedFloat32Array, b: PackedFloat32Array) -> float:
	var dot: float = 0.0
	var na: float = 0.0
	var nb: float = 0.0
	var n: int = mini(a.size(), b.size())
	for i: int in range(n):
		dot += a[i] * b[i]
		na += a[i] * a[i]
		nb += b[i] * b[i]
	return absf(dot) / sqrt(maxf(na * nb, 0.000001))


func _ready() -> void:
	var moods: Array[String] = ["explore", "combat", "critical", "result"]
	var streams: Dictionary = {}
	var bufs: Dictionary = {}
	for mood: String in moods:
		var started: int = Time.get_ticks_msec()
		var stream: AudioStreamWAV = SynthScript.build(mood, 0)
		var cost: int = Time.get_ticks_msec() - started
		streams[mood] = stream
		_check(mood + " 生成出流", stream != null, "%d ms" % cost)
		if stream == null:
			continue
		_check(mood + " 格式", stream.format == AudioStreamWAV.FORMAT_16_BITS and stream.mix_rate == 22050,
				"rate=" + str(stream.mix_rate))
		_check(mood + " 循环点铺满整段", stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and stream.loop_end == 352800,
				"loop_end=" + str(stream.loop_end))
		var length: float = stream.get_length()
		_check(mood + " 时长 16 秒", absf(length - 16.0) < 0.05, "%.2f s" % length)
		var buf: PackedFloat32Array = _samples(stream)
		bufs[mood] = buf
		var peak: float = 0.0
		for v in buf:
			peak = maxf(peak, absf(v))
		_check(mood + " 有声音且不削顶", peak > 0.25 and peak <= 1.0,
				"峰值=%.3f RMS=%.3f" % [peak, _rms(buf)])
		var seam: float = absf(buf[0] - buf[buf.size() - 1])
		_check(mood + " 循环接缝连续", seam < 0.15, "%.4f" % seam)

	if bufs.size() == 4:
		var worst: float = 0.0
		var worst_pair: String = ""
		for i: int in range(moods.size()):
			for j: int in range(i + 1, moods.size()):
				var c: float = _corr(bufs[moods[i]], bufs[moods[j]])
				if c > worst:
					worst = c
					worst_pair = moods[i] + " vs " + moods[j]
		_check("四层彼此不是同一段乐句", worst < 0.75, "最像的一对 %s 相关=%.2f" % [worst_pair, worst])
		# 战斗层有军鼓和踩镲的噪声，过零率必然远高于只有垫底和弦的探索层。
		var zc_explore: float = _zcr(bufs["explore"])
		var zc_combat: float = _zcr(bufs["combat"])
		_check("战斗层比探索层更亮更密", zc_combat > zc_explore * 1.5,
				"过零率 探索=%.4f 战斗=%.4f" % [zc_explore, zc_combat])
		# 同一个情绪换个种子，抖动过的音符应该让波形不完全一样。
		var alt: PackedFloat32Array = _samples(SynthScript.build("combat", 2))
		_check("换种子后乐句不同", _corr(bufs["combat"], alt) < 0.999,
				"相关=%.4f" % _corr(bufs["combat"], alt))

	await _check_director()
	print("MUSIC: 失败=", _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check_director() -> void:
	var director: Node = DirectorScript.new()
	director.name = "MusicDirector"
	add_child(director)
	# 后台线程合成四层，等它算完（正常进图也是这段等待，只是玩家看不见）。
	for i: int in range(200):
		if bool(director.get("_synth_done")):
			break
		await get_tree().create_timer(0.1).timeout
	_check("后台合成完成", bool(director.get("_synth_done")))
	var cache: Dictionary = director.get("_synth_cache")
	_check("四层都进了缓存", cache.size() == 4, "层数=" + str(cache.size()))
	var players: Dictionary = director.get("_players")
	# 只有当前层的玩家会被接流，其余三层是懒加载：换层时才 _ensure_layer。
	var explore_player: AudioStreamPlayer = players.get("explore", null)
	_check("开场探索层已经接上流",
			explore_player != null and explore_player.stream != null and explore_player.playing)
	var layer: Array = [""]
	director.connect("layer_changed", func(name: String) -> void: layer[0] = name)

	# 开局驻留已满：一交火就该切到战斗。
	director.call("set_state", 4, 1.0, true)
	await get_tree().create_timer(3.4).timeout
	_check("交火后切到战斗层", String(director.call("current_layer")) == "combat",
			"当前=" + String(director.call("current_layer")))

	# 升层是快的（2.5 秒），降层是慢的（15 秒）：刚打完不能立刻退回探索。
	director.call("set_state", 0, 1.0, false)
	await get_tree().create_timer(0.6).timeout
	_check("驻留不足时不换层", String(director.call("current_layer")) == "combat",
			"当前=" + String(director.call("current_layer")))

	# 驻留够了（把计时器推到 25 秒，等价于玩家已经清场半分钟）。
	director.set("_dwell", 25.0)
	director.call("set_state", 0, 1.0, false)
	await get_tree().create_timer(3.4).timeout
	_check("驻留够后回到探索层", String(director.call("current_layer")) == "explore",
			"当前=" + String(director.call("current_layer")))

	# 往紧张的方向只需 2.5 秒：掉血到危险区要立刻听见心跳。
	director.set("_dwell", 2.6)
	director.call("set_state", 2, 0.15, true)
	await get_tree().create_timer(1.8).timeout
	_check("濒死在 2.5 秒驻留后即刻切入", String(director.call("current_layer")) == "critical",
			"当前=" + String(director.call("current_layer")))

	# 反过来：从濒死回落到战斗是降层，只待了 10 秒就不许换。
	director.set("_dwell", 10.0)
	director.call("set_state", 4, 1.0, true)
	await get_tree().create_timer(0.6).timeout
	_check("降层要等满 15 秒", String(director.call("current_layer")) == "critical",
			"当前=" + String(director.call("current_layer")))

	director.call("play_result", true)
	await get_tree().create_timer(2.0).timeout
	_check("胜利结算切到 result 层", String(director.call("current_layer")) == "result",
			"当前=" + String(director.call("current_layer")))
	director.queue_free()
	await get_tree().process_frame
	await _check_main_scene()

## 端到端：真实主场景里导演要挂上、合成要算完、探索层要真的在播。
## 这一步覆盖「代码能生成」和「游戏里能听见」之间的接线（组名、总线、音量）。
func _check_main_scene() -> void:
	GameState.skip_save_load = true
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	var director: Node = null
	for i: int in range(200):
		await get_tree().create_timer(0.1).timeout
		director = get_tree().get_first_node_in_group("music_director")
		if director != null and bool(director.get("_synth_done")):
			break
	_check("主场景里挂上了音乐导演", director != null)
	if director == null:
		main.queue_free()
		return
	_check("主场景里合成已算完（后台线程）", bool(director.get("_synth_done")))
	var players: Dictionary = director.get("_players")
	var explore_player: AudioStreamPlayer = players.get("explore", null)
	var db: float = explore_player.volume_db if explore_player != null else -999.0
	# 主场景开局：没有敌人咬着玩家，必须是探索层、音量 -4 dB（MUSIC_TRIM_DB）。
	_check("主场景探索层正在播放", explore_player != null and explore_player.stream != null
			and explore_player.playing and db > -30.0, "音量=%.1f dB" % db)
	var bus: int = AudioServer.get_bus_index("Music")
	_check("Music 总线已建好且未静音", bus >= 0 and not AudioServer.is_bus_mute(bus))
	main.queue_free()
	await get_tree().process_frame
