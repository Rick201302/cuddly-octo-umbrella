extends RefCounted

## 程序化音乐合成器：按情绪生成 16 秒（8 小节 @120 BPM）的立体声无缝循环。
##
## 设计要点：
## - 四种情绪不是同一段音乐的换音色：探索是半拍感的 Am9 分解与轻刷音，战斗是 D 小调
##   16 分推进与铜管顿奏，濒死是 D 小调三全音簇 + 60 BPM 心跳，结算是 C 大调暖电钢。
## - 32 kHz / 双声道 / 16 位，所有音符尾巴按取模写回，循环里还包含环形混响尾音。
## - 弦乐垫底用双路失谐波表，贝斯/拨弦/钟琴/鼓组分别合成；软限幅后再量化为 16 位，不用外部素材。
## - 每个情绪有 8 小节的结构变化（铺底 → 旋律/脉冲 → 加层），variant 只改变乐句细节与
##   随机抖动，不改变调性、速度和长度。

const RATE := 32000
const CHANNELS := 2
const BPM := 120.0
const BEAT := 60.0 / BPM
const BAR := BEAT * 4.0
const BARS := 8
const LENGTH := BAR * float(BARS)
const FRAMES := int(RATE * LENGTH)
const MASTER_GAIN := 0.90
const TARGET_RMS := 0.135
const LIMIT_KNEE := 0.72
const TABLE_LEN := 1024
const TABLE_F := 1024.0
const TABLE_MASK := 1023
const TABLE_RAD := 1024.0 / TAU
const INV_RATE := 1.0 / float(RATE)
const TAU_RATE := TAU / float(RATE)
const TABLE_STEP := 1024.0 / float(RATE)


class Mix:
	var l: PackedFloat32Array
	var r: PackedFloat32Array
	var sl: PackedFloat32Array
	var sr: PackedFloat32Array


## MIDI 音高转频率。
static func hz(midi: float) -> float:
	return 440.0 * pow(2.0, (midi - 69.0) / 12.0)


## 生成一层情绪的音乐循环。variant 只影响乐句细节与人性化抖动，不影响调性、速度和长度。
static func build(mood: String, variant: int = 0) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(mood) * 7919 + variant * 104729
	var tables: Dictionary = _make_tables()
	var mix: Mix = _new_mix()
	var ambience: float = 0.46
	match mood:
		"combat":
			_render_combat(mix, tables, rng, variant)
			ambience = 0.27
		"critical":
			_render_critical(mix, tables, rng, variant)
			ambience = 0.48
		"result":
			_render_result(mix, tables, rng, variant)
			ambience = 0.43
		_:
			_render_explore(mix, tables, rng, variant)
	_apply_ambience(mix, ambience)
	return _to_stream(mix)


static func _new_mix() -> Mix:
	var mix := Mix.new()
	mix.l = PackedFloat32Array()
	mix.l.resize(FRAMES)
	mix.r = PackedFloat32Array()
	mix.r.resize(FRAMES)
	mix.sl = PackedFloat32Array()
	mix.sl.resize(FRAMES)
	mix.sr = PackedFloat32Array()
	mix.sr.resize(FRAMES)
	return mix


static func _idx(time: float) -> int:
	var i: int = int(time * RATE) % FRAMES
	if i < 0:
		i += FRAMES
	return i


static func _t8(bar: int, step: int, swing: float = 0.5) -> float:
	return float(bar) * BAR + (float(step >> 1) + float(step & 1) * swing) * BEAT


static func _t16(bar: int, step: int, swing: float = 0.5) -> float:
	return float(bar) * BAR + (float(step >> 1) * 0.5 + float(step & 1) * swing * 0.5) * BEAT


static func _make_tables() -> Dictionary:
	var tables: Dictionary = {}
	tables["sine"] = _wave_table(1, "sine")
	tables["tri"] = _wave_table(6, "tri")
	tables["warm"] = _wave_table(8, "warm")
	tables["saw_low"] = _wave_table(16, "saw")
	tables["saw_mid"] = _wave_table(8, "saw")
	tables["saw_hi"] = _wave_table(4, "saw")
	tables["brass_mid"] = _wave_table(10, "brass")
	tables["brass_hi"] = _wave_table(5, "brass")
	tables["bass_low"] = _wave_table(24, "saw")
	tables["bass_mid"] = _wave_table(12, "saw")
	tables["pluck_mid"] = _wave_table(8, "pluck")
	tables["pluck_hi"] = _wave_table(4, "pluck")
	return tables


## 波表里最多保留 24 个低次谐波，按音高选表，高音不会把泛音堆到奈奎斯特之外。
static func _wave_table(harmonics: int, kind: String) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(TABLE_LEN)
	var warm_amps: Array = [1.0, 0.36, 0.30, 0.16, 0.11, 0.07, 0.045, 0.03]
	var pluck_amps: Array = [1.0, 0.50, 0.32, 0.20, 0.12, 0.08, 0.05, 0.03]
	var peak: float = 0.0001
	for i: int in range(TABLE_LEN):
		var x: float = TAU * float(i) / float(TABLE_LEN)
		var v: float = 0.0
		if kind == "tri":
			for k: int in range(harmonics):
				var h: int = 2 * k + 1
				var sign: float = 1.0 if (k % 2) == 0 else -1.0
				v += sign * sin(x * float(h)) / float(h * h)
		elif kind == "saw":
			for h: int in range(1, harmonics + 1):
				var sign: float = 1.0 if (h % 2) == 1 else -1.0
				v += sign * sin(x * float(h)) / float(h)
		elif kind == "brass":
			for h: int in range(1, harmonics + 1):
				var sign: float = 1.0 if (h % 2) == 1 else -1.0
				var w: float = 1.0 if h == 1 else (0.80 / float(h))
				v += sign * sin(x * float(h)) * w
		elif kind == "warm":
			for h: int in range(1, mini(harmonics, warm_amps.size()) + 1):
				v += sin(x * float(h)) * float(warm_amps[h - 1])
		elif kind == "pluck":
			for h: int in range(1, mini(harmonics, pluck_amps.size()) + 1):
				v += sin(x * float(h)) * float(pluck_amps[h - 1])
		else:
			v = sin(x)
		out[i] = v
		peak = maxf(peak, absf(v))
	var inv: float = 1.0 / peak
	for i: int in range(TABLE_LEN):
		out[i] *= inv
	return out


static func _pick_table(tables: Dictionary, kind: String, freq: float) -> PackedFloat32Array:
	match kind:
		"warm", "tri":
			return tables[kind] as PackedFloat32Array
		"saw":
			if freq < 170.0:
				return tables["saw_low"] as PackedFloat32Array
			if freq < 420.0:
				return tables["saw_mid"] as PackedFloat32Array
			return tables["saw_hi"] as PackedFloat32Array
		"brass":
			if freq < 520.0:
				return tables["brass_mid"] as PackedFloat32Array
			return tables["brass_hi"] as PackedFloat32Array
		"bass":
			if freq < 95.0:
				return tables["bass_low"] as PackedFloat32Array
			return tables["bass_mid"] as PackedFloat32Array
		"pluck":
			if freq < 380.0:
				return tables["pluck_mid"] as PackedFloat32Array
			return tables["pluck_hi"] as PackedFloat32Array
	return tables["sine"] as PackedFloat32Array


## 探索：Am9 - Fmaj9 - Cmaj7 - G6 - Am9 - Fmaj7 - Dm7 - G7，半拍感 + 轻摆动，
## 前两小节只有垫底与低音，随后才进玻璃钟琴、分解拨弦与轻刷音。
static func _render_explore(mix: Mix, tables: Dictionary, rng: RandomNumberGenerator, variant: int) -> void:
	var chords: Array = [
		[45.0, [57.0, 60.0, 64.0, 71.0]],
		[41.0, [57.0, 60.0, 64.0, 67.0]],
		[48.0, [55.0, 59.0, 64.0, 71.0]],
		[43.0, [55.0, 59.0, 62.0, 64.0]],
		[45.0, [57.0, 60.0, 64.0, 71.0]],
		[41.0, [53.0, 57.0, 60.0, 64.0]],
		[50.0, [57.0, 60.0, 65.0, 69.0]],
		[43.0, [55.0, 59.0, 62.0, 65.0]],
	]
	var arc: Array = [0.78, 0.84, 0.90, 0.94, 1.0, 1.0, 0.96, 0.92]
	var swing: float = 0.57
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		var root: float = float(chords[bar][0])
		var tones: Array = chords[bar][1]
		var level: float = float(arc[bar])
		_add_ensemble(mix, tables, t0 - 0.02, 2.16, tones, 0.074 * level,
				0.50, 0.62, 0.08, "warm", 4.0, 0.55, rng, null, 0.22)
		_add_air(mix, t0, 2.04, 0.028 * level, 620.0 + 110.0 * float(bar % 3),
				0.85, 0.75, rng, 0.18)
		_add_bass(mix, tables, t0 + 0.004 + rng.randf_range(-0.004, 0.004), 0.95,
				root, 0.21 * level, "soft")
		var second_note: float = root + (7.0 if bar % 4 == 3 else 0.0)
		_add_bass(mix, tables, t0 + 2.5 * BEAT + rng.randf_range(-0.004, 0.004), 0.60,
				second_note, 0.125 * level, "soft")
		# 第三小节开始进入钟琴主题。
		if bar >= 2 and bar <= 5:
			var phrase: Array = _explore_phrase_a(bar - 2)
			for e: int in range(phrase.size()):
				var ev: Array = phrase[e]
				var st: float = bar * BAR + float(ev[0]) * BEAT + rng.randf_range(-0.004, 0.004)
				_add_bell(mix, tables, st, 1.35, hz(float(ev[1])), 0.115 * level,
						(-0.28 if (e % 2) == 0 else 0.28), 2.0, 1.05, 2.0, 0.38)
		elif bar >= 6:
			var phrase_b: Array = _explore_phrase_b(bar, variant)
			for e: int in range(phrase_b.size()):
				var ev: Array = phrase_b[e]
				var st: float = bar * BAR + float(ev[0]) * BEAT + rng.randf_range(-0.004, 0.004)
				_add_bell(mix, tables, st, 1.40, hz(float(ev[1])), 0.112 * level,
						(-0.28 if (e % 2) == 0 else 0.28), 2.0, 1.05, 2.0, 0.40)
		# 第五小节起加入 8 分分解拨弦。
		if bar >= 4:
			var steps: Array = [0, 1, 2, 3, 4, 5, 7]
			for e: int in range(steps.size()):
				var step: int = int(steps[e])
				var idx_note: int = (step * 2 + bar + variant) % tones.size()
				var freq: float = hz(float(tones[idx_note]) + 12.0)
				var st: float = _t8(bar, step, swing) + rng.randf_range(-0.003, 0.003)
				_add_pluck(mix, tables, st, freq, 0.060 * level,
						(0.34 if (e % 2) == 0 else -0.34), 3.8, 0.58, 0.22)
		# 轻刷音与软底鼓只负责推动，不抢探索的安静感。
		if bar >= 3:
			for step: int in [1, 3, 5, 7]:
				var st: float = _t8(bar, step, swing) + rng.randf_range(-0.004, 0.004)
				_add_hat(mix, st, 0.026 * level, false, 0.25, 0.12, rng, 0.014)
		if bar >= 4:
			_add_kick(mix, t0 + 0.012, 0.105, 0.82, rng, true, 0.05)
			_add_kick(mix, t0 + 2.5 * BEAT, 0.072, 0.82, rng, true, 0.05)


static func _explore_phrase_a(i: int) -> Array:
	match i:
		0: return [[1.5, 76.0], [2.5, 72.0], [3.5, 74.0]]
		1: return [[0.5, 76.0], [1.5, 72.0], [3.0, 69.0]]
		2: return [[1.5, 79.0], [2.5, 76.0], [3.5, 74.0]]
		_: return [[0.5, 72.0], [1.5, 74.0], [3.0, 76.0]]


static func _explore_phrase_b(bar: int, variant: int) -> Array:
	var idx: int = posmod(variant, 3)
	if bar == 6:
		if idx == 0: return [[0.5, 72.0], [1.5, 74.0], [2.75, 76.0]]
		if idx == 1: return [[0.5, 76.0], [1.25, 74.0], [2.5, 72.0]]
		return [[0.5, 69.0], [1.5, 72.0], [2.5, 76.0]]
	if idx == 0: return [[0.5, 79.0], [1.5, 76.0], [2.5, 72.0], [3.5, 69.0]]
	if idx == 1: return [[0.5, 74.0], [1.5, 69.0], [2.5, 72.0], [3.5, 76.0]]
	return [[0.5, 74.0], [1.5, 79.0], [2.5, 76.0], [3.25, 72.0]]


## 战斗：Dm - Dm - Bb - C - Dm - Dm - Gm - A7，16 分贝斯、切分底鼓、军鼓/拍手、
## 上半段加分解拨弦，下半段加弦乐主旋律与最后一小节过门。
static func _render_combat(mix: Mix, tables: Dictionary, rng: RandomNumberGenerator, variant: int) -> void:
	var roots: Array = [38.0, 38.0, 34.0, 36.0, 38.0, 38.0, 31.0, 33.0]
	var chords: Array = [
		[50.0, 53.0, 57.0, 62.0], [50.0, 53.0, 57.0, 65.0],
		[46.0, 50.0, 53.0, 58.0], [48.0, 52.0, 55.0, 60.0],
		[50.0, 53.0, 57.0, 62.0], [50.0, 53.0, 57.0, 65.0],
		[43.0, 46.0, 50.0, 55.0], [45.0, 49.0, 52.0, 55.0],
	]
	var swing: float = 0.515
	# 先排底鼓与 sidechain 包络，垫底/贝斯按包络让位，低频不会糊在一起。
	var kick_info: Array = []
	for bar: int in range(BARS):
		var steps: Array = [0, 6, 8, 11] if bar < 4 else [0, 3, 6, 8, 11, 14]
		for k: int in range(steps.size()):
			var step: int = int(steps[k])
			var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
			var ka: float = 0.33 if step == 0 else (0.27 if step == 8 else 0.22)
			kick_info.append([st, ka])
	var duck_times: Array = []
	for ki in kick_info:
		duck_times.append(float(ki[0]))
	var duck: PackedFloat32Array = _make_duck(duck_times, 0.26, 0.105)
	# 铺底 + 铜管顿奏。
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		var tones: Array = chords[bar]
		_add_ensemble(mix, tables, t0, 1.98, tones, 0.042, 0.06, 0.20, 0.20,
				"warm", 6.0, 0.52, rng, duck, 0.16)
		var stab_steps: Array = [0, 3, 10]
		for s_i: int in range(stab_steps.size()):
			var step: int = int(stab_steps[s_i])
			var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
			# 铜管和弦整体上移八度：把顿奏放在中频，别和低音/底鼓抢 250 Hz 以下。
			var stab_notes: Array = []
			for tone in tones:
				stab_notes.append(float(tone) + 12.0)
			if bar >= 4:
				stab_notes.append(float(tones[1]) + 24.0)
				stab_notes.append(float(tones[3]) + 12.0)
			_add_ensemble(mix, tables, st, 0.16, stab_notes, 0.062,
					0.008, 0.050, 9.0, "brass", 6.0, 0.35, rng, duck, 0.14)
		var total_arc: float = 0.88 + 0.12 * float(bar) / 7.0
		_add_bass(mix, tables, t0, 1.94, float(roots[bar]), 0.125 * total_arc, "sub", duck)
		# 16 分推进贝斯。
		var b_steps: Array = [0, 2, 3, 6, 8, 10, 11, 14]
		var b_offs: Array = [0.0, 0.0, 12.0, 0.0, 0.0, 0.0, 12.0, 7.0]
		if bar >= 4:
			b_steps = [0, 1, 2, 3, 6, 8, 9, 10, 11, 14]
			b_offs = [0.0, 0.0, 12.0, 0.0, 0.0, 0.0, 0.0, 12.0, 7.0, 7.0]
		for bi: int in range(b_steps.size()):
			var step: int = int(b_steps[bi])
			var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
			var ba: float = 0.165 if step == 0 else (0.140 if (step == 8 or step == 6 or step == 14) else 0.110)
			_add_bass(mix, tables, st, 0.145 + (0.025 if step == 0 else 0.0),
					float(roots[bar]) + float(b_offs[bi]), ba * total_arc, "drive", duck)
		# 鼓组。
		for step: int in range(16):
			if bar < 2 and (step % 2) == 1:
				continue
			if bar == 7 and step >= 12:
				continue
			var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
			var ha: float = 0.125 if (step % 4) == 0 else (0.085 if (step % 2) == 0 else 0.055)
			var is_open: bool = step == 14 and (bar == 3 or bar == 6)
			_add_hat(mix, st, ha * total_arc, is_open, 0.24, 0.08, rng, 0.001)
		if bar != 7:
			_add_snare(mix, _t16(bar, 4, swing), 0.18 * total_arc, -0.03, 0.16, rng, false)
			_add_snare(mix, _t16(bar, 12, swing), 0.19 * total_arc, 0.03, 0.16, rng, false)
			_add_snare(mix, _t16(bar, 7, swing) + rng.randf_range(-0.003, 0.003), 0.055, 0.12, 0.08, rng, false)
			if bar >= 4:
				_add_clap(mix, _t16(bar, 12, swing), 0.090, rng)
				_add_snare(mix, _t16(bar, 15, swing) + rng.randf_range(-0.003, 0.003), 0.065, -0.10, 0.10, rng, false)
		else:
			_add_snare(mix, _t16(bar, 4, swing), 0.18, -0.03, 0.16, rng, false)
			# 最后一小节后半段：滚奏 + 下行筒鼓，接回循环开头。
			for step: int in [8, 9, 10, 11]:
				_add_snare(mix, _t16(bar, step, swing), 0.050 + 0.016 * float(step - 8),
						0.08, 0.10, rng, false)
			_add_snare(mix, _t16(bar, 12, swing), 0.16, 0.0, 0.16, rng, false)
			var toms: Array = [155.0, 132.0, 110.0, 88.0]
			for ti: int in range(toms.size()):
				_add_tom(mix, _t16(bar, 13 + ti, swing), 0.105 + 0.012 * float(ti),
						float(toms[ti]), (-0.25 + 0.17 * float(ti)), rng)
		# 分解拨弦，下半段进入 16 分。
		if bar >= 2:
			if bar < 4:
				var pat8: Array = [0, 1, 2, 1, 3, 1, 2, 1]
				for step: int in range(8):
					var nt: float = float(tones[int(pat8[step]) % tones.size()]) + 12.0
					var st: float = _t8(bar, step, swing) + rng.randf_range(-0.003, 0.003)
					_add_pluck(mix, tables, st, hz(nt), 0.075, (0.30 if (step % 2) == 0 else -0.30),
							11.0, 0.24, 0.14)
			else:
				var pat16: Array = [0, 1, 2, 1, 3, 1, 2, 1, 0, 1, 2, 1, 3, 2, 1, 2]
				for step: int in range(16):
					var nt: float = float(tones[int(pat16[step]) % tones.size()]) + 12.0
					var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
					_add_pluck(mix, tables, st, hz(nt), 0.068,
							(0.32 if (step % 2) == 0 else -0.32), 12.0, 0.20, 0.13)
		# 主旋律只在后半段进入。
		if bar >= 4:
			var lead_events: Array = _combat_lead(bar, variant)
			for ev_i in range(lead_events.size()):
				var ev: Array = lead_events[ev_i]
				var st: float = bar * BAR + float(ev[0]) * BEAT + rng.randf_range(-0.003, 0.003)
				_add_lead(mix, tables, st, float(ev[2]) * BEAT * 0.92, float(ev[1]), 0.105,
						-0.10, 0.28, true, "brass", rng)
		# 上升噪声 + 强拍镲片。
		if bar == 0 or bar == 4:
			_add_crash(mix, t0, 0.09 if bar == 0 else 0.10, rng, 0.26)
	_add_riser(mix, _t16(3, 8, swing), 1.0, 0.10, rng, 0.24, 240.0, 6400.0)
	_add_riser(mix, _t16(7, 8, swing), 1.0, 0.13, rng, 0.26, 260.0, 7200.0)


static func _combat_lead(bar: int, variant: int) -> Array:
	if bar == 4:
		return [[0.0, 74.0, 1.3], [1.5, 77.0, 0.5], [2.25, 76.0, 0.6], [3.0, 74.0, 0.9]]
	if bar == 5:
		return [[0.0, 69.0, 0.9], [1.25, 72.0, 0.5], [2.0, 74.0, 1.3], [3.5, 76.0, 0.45]]
	var idx: int = posmod(variant, 3)
	if bar == 6:
		if idx == 0: return [[0.0, 79.0, 1.2], [1.5, 77.0, 0.5], [2.25, 76.0, 0.5], [3.0, 72.0, 1.0]]
		if idx == 1: return [[0.0, 82.0, 1.2], [1.5, 81.0, 0.5], [2.25, 79.0, 0.5], [3.0, 76.0, 1.0]]
		return [[0.0, 79.0, 0.7], [0.75, 77.0, 0.45], [1.5, 76.0, 0.7], [2.5, 74.0, 0.7], [3.25, 76.0, 0.6]]
	if idx == 2:
		return [[0.0, 77.0, 0.9], [1.5, 76.0, 0.5], [2.5, 73.0, 0.7], [3.25, 69.0, 0.6]]
	return [[0.0, 74.0, 0.9], [1.5, 73.0, 0.5], [2.5, 69.0, 0.7], [3.25, 73.0, 0.6]]


## 濒死：D 小调持续低音 + A-D# 三全音弦簇，每拍半（2 拍）一次 lub-dub 心跳，
## 滴答钟与玻璃钟琴逐段叠加，下半段加入 3+3+2 重音的低音弦乐脉冲。
static func _render_critical(mix: Mix, tables: Dictionary, rng: RandomNumberGenerator, variant: int) -> void:
	var low_notes: Array = [38.0, 45.0, 51.0, 53.0]
	var high_arc: Array = [0.0, 0.0, 0.0, 0.020, 0.034, 0.044, 0.056, 0.068]
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		_add_ensemble(mix, tables, t0 - 0.02, 2.16, low_notes, 0.082,
				0.55, 0.66, 0.13, "warm", 7.0, 0.60, rng, null, 0.34)
		_add_bass(mix, tables, t0, 1.98, 38.0, 0.18, "sub")
		if float(high_arc[bar]) > 0.0:
			_add_ensemble(mix, tables, t0, 2.10, [74.0, 75.0, 81.0], float(high_arc[bar]),
					0.68, 0.62, 0.04, "saw", 8.0, 0.66, rng, null, 0.46)
		# 60 BPM 心跳：每个 bar 两次，每 1 秒一次 lub-dub。
		for beat: float in [0.0, 2.0]:
			var ht: float = t0 + beat * BEAT + rng.randf_range(-0.005, 0.005)
			var strong: float = 1.0 if beat == 0.0 else 0.92
			_add_kick(mix, ht, 0.33 * strong, 0.60, rng, false, 0.16)
			_add_kick(mix, ht + 0.245, 0.195 * strong, 0.58, rng, false, 0.16)
		# 下半段 3+3+2 重音脉冲弦乐。
		if bar >= 4:
			for step: int in range(16):
				var accent: bool = step in [0, 3, 6, 8, 11, 14]
				var pa: float = (0.092 if accent else 0.038) * (0.78 + 0.06 * float(bar - 4))
				var st: float = _t16(bar, step, 0.5) + rng.randf_range(-0.003, 0.003)
				var pn: float = 50.0 if accent else (45.0 if (step % 2) == 0 else 50.0)
				_add_lead(mix, tables, st, 0.17, pn, pa, (-0.18 if accent else 0.16),
						0.16, false, "saw", rng, 0.012, 0.045, 2.4)
	# 八分滴答钟：第一小节留空，后半段更密并加少量 16 分错拍。
	for bar: int in range(1, BARS):
		for step: int in [1, 3, 5, 7]:
			var st: float = _t8(bar, step, 0.5) + rng.randf_range(-0.002, 0.002)
			var ta: float = 0.024 + (0.012 if bar >= 4 else 0.0)
			var tf: float = 1174.66 if (step % 4) == 1 else 880.0
			_add_tick(mix, st, tf, ta, (0.30 if step == 1 else (-0.30 if step == 3 else 0.30)),
					0.30, rng)
	for step: int in [7, 9, 15]:
		_add_tick(mix, _t16(5, step, 0.5), 1396.9, 0.017, (0.36 if (step % 2) == 1 else -0.36), 0.34, rng)
	# 玻璃钟琴的扭曲旋律。
	var fixed_bells: Array = [
		[2, 2.5, 74.0, 0.10], [3, 1.5, 75.0, 0.085], [3, 3.25, 81.0, 0.08],
		[4, 2.0, 77.0, 0.09], [4, 3.25, 76.0, 0.07], [5, 1.5, 74.0, 0.085], [5, 3.0, 69.0, 0.075],
	]
	for bi in range(fixed_bells.size()):
		var ev: Array = fixed_bells[bi]
		var st: float = float(ev[0]) * BAR + float(ev[1]) * BEAT + rng.randf_range(-0.004, 0.004)
		_add_bell(mix, tables, st, 1.75, hz(float(ev[2])), float(ev[3]),
				(0.34 if (bi % 2) == 0 else -0.34), 3.5, 2.05, 2.0, 0.52)
	for ev in _critical_bells(variant):
		var st: float = float(ev[0]) * BAR + float(ev[1]) * BEAT + rng.randf_range(-0.004, 0.004)
		_add_bell(mix, tables, st, 1.75, hz(float(ev[2])), float(ev[3]),
				(-0.36 if int(ev[0]) % 2 == 0 else 0.36), 3.5, 2.05, 2.0, 0.52)
	_add_riser(mix, _t16(3, 8, 0.5), 1.0, 0.052, rng, 0.32, 180.0, 3800.0)
	_add_riser(mix, _t16(7, 8, 0.5), 1.0, 0.095, rng, 0.34, 200.0, 5600.0)
	_add_crash(mix, 0.0, 0.045, rng, 0.40, 0.95)


static func _critical_bells(variant: int) -> Array:
	var idx: int = posmod(variant, 3)
	if idx == 0:
		return [[6, 0.5, 75.0, 0.09], [6, 2.0, 81.0, 0.085], [6, 3.25, 77.0, 0.075],
				[7, 0.5, 76.0, 0.08], [7, 1.75, 74.0, 0.075], [7, 3.0, 69.0, 0.07]]
	if idx == 1:
		return [[6, 0.5, 74.0, 0.09], [6, 1.5, 81.0, 0.085], [6, 3.0, 75.0, 0.075],
				[7, 0.5, 77.0, 0.08], [7, 1.5, 76.0, 0.075], [7, 2.75, 74.0, 0.075], [7, 3.5, 69.0, 0.06]]
	return [[6, 0.5, 81.0, 0.09], [6, 1.75, 75.0, 0.085], [6, 3.0, 74.0, 0.075],
			[7, 0.5, 69.0, 0.08], [7, 1.25, 74.0, 0.075], [7, 2.25, 75.0, 0.08], [7, 3.25, 76.0, 0.07]]


## 结算：C - Am7 - Fmaj7 - G6 - Cadd9 - Em7 - Fmaj7 - Gsus4→G，暖垫底 + 电钢钟琴，
## 前两小节不敲鼓，第三小节起进分解拨弦，第四小节起才加入很轻的刷子与软底鼓。
static func _render_result(mix: Mix, tables: Dictionary, rng: RandomNumberGenerator, variant: int) -> void:
	var roots: Array = [48.0, 45.0, 41.0, 43.0, 48.0, 40.0, 41.0, 43.0]
	var chords: Array = [
		[55.0, 59.0, 62.0, 64.0], [52.0, 55.0, 60.0, 64.0],
		[53.0, 57.0, 60.0, 64.0], [50.0, 55.0, 59.0, 64.0],
		[55.0, 60.0, 64.0, 67.0], [52.0, 55.0, 59.0, 62.0],
		[53.0, 57.0, 60.0, 64.0], [50.0, 55.0, 59.0, 62.0],
	]
	var swing: float = 0.57
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		var root: float = float(roots[bar])
		var tones: Array = chords[bar]
		var level: float = 0.84 + 0.16 * minf(1.0, float(bar) / 4.0)
		if bar == 7:
			_add_ensemble(mix, tables, t0 - 0.02, 1.38, [50.0, 55.0, 60.0, 62.0], 0.082,
					0.35, 0.32, 0.06, "warm", 4.5, 0.58, rng, null, 0.25)
			_add_ensemble(mix, tables, t0 + 1.0, 1.20, [50.0, 55.0, 59.0, 62.0], 0.088,
					0.26, 0.38, 0.06, "warm", 4.5, 0.58, rng, null, 0.27)
		else:
			_add_ensemble(mix, tables, t0 - 0.02, 2.16, tones, 0.080 * level,
					0.48, 0.64, 0.07, "warm", 4.5, 0.58, rng, null, 0.24)
		_add_air(mix, t0, 2.02, 0.018 * level, 1400.0 + 160.0 * float(bar % 3),
				0.8, 0.7, rng, 0.16)
		_add_bass(mix, tables, t0 + 0.004 + rng.randf_range(-0.004, 0.004), 0.92,
				root, 0.19 * level, "soft")
		_add_bass(mix, tables, t0 + 2.5 * BEAT + rng.randf_range(-0.004, 0.004), 0.55,
				root + (7.0 if bar % 4 == 3 else 0.0), 0.12 * level, "soft")
		if bar == 7:
			_add_bass(mix, tables, t0 + 3.5 * BEAT, 0.32, 47.0, 0.10, "soft")
		if bar >= 4:
			_add_ensemble(mix, tables, t0 - 0.02, 2.12, [float(tones[1]) + 12.0, float(tones[2]) + 12.0],
					0.026 * level, 0.65, 0.66, 0.05, "warm", 5.0, 0.70, rng, null, 0.42)
		# 电钢钟琴旋律。
		var melody: Array = _result_melody(bar, variant)
		for ev_i in range(melody.size()):
			var ev: Array = melody[ev_i]
			var st: float = bar * BAR + float(ev[0]) * BEAT + rng.randf_range(-0.004, 0.004)
			var dur_s: float = clampf(float(ev[2]) * BEAT * 2.0, 0.70, 1.45)
			var midi_note: float = float(ev[1])
			_add_bell(mix, tables, st, dur_s, hz(midi_note), 0.074 * level,
					(-0.16 + 0.10 * float(ev_i % 3)), 2.0, 1.10, 3.2, 0.32)
			if (bar % 2 == 0) and ev_i == 1:
				_add_bell(mix, tables, st + 0.015, 1.25, hz(midi_note + 12.0), 0.027,
						0.28, 3.0, 1.60, 2.1, 0.42)
		# 分解拨弦。
		if bar >= 2:
			var pat: Array = [0, 1, 2, 3, 2, 1, 2, 3]
			var arp_tones: Array = tones
			if bar == 7:
				arp_tones = [50.0, 55.0, 59.0, 62.0]
			for step: int in range(8):
				var ai: int = (int(pat[step]) + bar + variant) % arp_tones.size()
				var nt: float = float(arp_tones[ai]) + 12.0
				var st: float = _t8(bar, step, swing) + rng.randf_range(-0.003, 0.003)
				_add_pluck(mix, tables, st, hz(nt), 0.042 * level,
						(0.32 if (step % 2) == 0 else -0.32), 4.6, 0.55, 0.25)
		# 轻刷子、军鼓刷与软底鼓从第五小节进入。
		if bar >= 2:
			for step: int in range(8):
				if bar < 4 and (step % 2) == 0:
					continue
				var ha: float = 0.028 if (step % 2) == 0 else 0.019
				var st: float = _t8(bar, step, swing) + rng.randf_range(-0.004, 0.004)
				_add_hat(mix, st, ha, false, 0.28, 0.10, rng, 0.012)
		if bar >= 4:
			_add_kick(mix, t0 + 0.010, 0.10, 0.84, rng, true, 0.05)
			_add_kick(mix, t0 + 2.5 * BEAT, 0.060, 0.84, rng, true, 0.05)
			_add_snare(mix, _t8(bar, 2, swing), 0.035, -0.12, 0.20, rng, true)
			_add_snare(mix, _t8(bar, 6, swing), 0.038, 0.12, 0.20, rng, true)
		if bar == 0 or bar == 4:
			_add_crash(mix, t0, 0.035, rng, 0.36, 1.1)
	_add_riser(mix, float(BARS - 1) * BAR + 1.1, 0.9, 0.035, rng, 0.32, 300.0, 4200.0)


static func _result_melody(bar: int, variant: int) -> Array:
	var idx: int = posmod(variant, 3)
	match bar:
		0: return [[1.0, 76.0, 1.0], [2.25, 79.0, 0.75], [3.5, 76.0, 0.5]]
		1: return [[0.5, 81.0, 1.0], [1.75, 79.0, 0.75], [2.75, 76.0, 0.75], [3.5, 72.0, 0.5]]
		2: return [[0.5, 81.0, 0.75], [1.25, 84.0, 0.75], [2.25, 81.0, 0.75], [3.0, 76.0, 0.75]]
		3: return [[0.5, 74.0, 0.75], [1.25, 79.0, 0.75], [2.25, 83.0, 1.0], [3.5, 86.0, 0.5]]
		4:
			if idx == 1: return [[1.0, 72.0, 0.75], [2.0, 76.0, 0.75], [2.75, 79.0, 1.0]]
			if idx == 2: return [[1.0, 79.0, 0.75], [2.0, 84.0, 0.75], [2.75, 88.0, 1.0]]
			return [[1.0, 76.0, 0.75], [2.0, 79.0, 0.75], [2.75, 84.0, 1.0]]
		5: return [[0.5, 83.0, 0.75], [1.25, 79.0, 0.75], [2.25, 76.0, 0.75], [3.0, 79.0, 0.75]]
		6: return [[0.5, 81.0, 0.75], [1.25, 84.0, 0.75], [2.25, 81.0, 0.75], [3.25, 77.0, 0.75]]
		_:
			if idx == 1: return [[0.5, 83.0, 0.75], [1.5, 79.0, 0.75], [2.5, 81.0, 0.5], [3.0, 83.0, 0.5], [3.5, 86.0, 0.5]]
			if idx == 2: return [[0.5, 79.0, 0.75], [1.5, 83.0, 0.75], [2.25, 81.0, 0.75], [3.0, 79.0, 0.75]]
			return [[0.5, 74.0, 0.75], [1.25, 79.0, 0.75], [2.25, 83.0, 0.75], [3.25, 86.0, 0.5]]


## 双路失谐波表合奏：用于弦乐/暖垫底/铜管顿奏。包络平滑起落，尾巴循环回绕。
static func _add_ensemble(mix: Mix, tables: Dictionary, start: float, dur: float, notes: Array,
		amp: float, attack: float, release: float, decay: float, kind: String, detune_cents: float,
		pan_spread: float, rng: RandomNumberGenerator, duck = null, send: float = 0.0) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0 or notes.is_empty():
		return
	var ai: int = maxi(1, int(attack * RATE))
	var ri: int = maxi(1, int(release * RATE))
	if ai + ri > count:
		ai = maxi(1, count / 4)
		ri = maxi(1, count / 4)
	var decay_step: float = exp(-decay * INV_RATE)
	var has_duck: bool = duck != null
	var head: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	for ni: int in range(notes.size()):
		var f: float = hz(float(notes[ni]))
		var table: PackedFloat32Array = _pick_table(tables, kind, f)
		var pan: float = pan_spread * (1.0 if (ni % 2) == 0 else -1.0) * (0.65 + 0.12 * float(ni % 3))
		var ang: float = (pan + 1.0) * PI * 0.25
		var gl: float = cos(ang) * 1.41421356
		var gr: float = sin(ang) * 1.41421356
		var inc_l: float = f * pow(2.0, -detune_cents / 1200.0) * TABLE_STEP
		var inc_r: float = f * pow(2.0, detune_cents / 1200.0) * TABLE_STEP
		var ph_l: float = fposmod(float(ni) * 137.7 + rng.randf() * TABLE_F, TABLE_F)
		var ph_r: float = fposmod(ph_l + rng.randf_range(10.0, 80.0), TABLE_F)
		var idx: int = head
		var decay_env: float = 1.0
		var rel_start: int = count - ri
		for i: int in range(count):
			var env: float = 1.0
			if i < ai:
				var a: float = float(i) / float(ai)
				env = a * a * (3.0 - 2.0 * a)
			if decay > 0.0:
				env *= decay_env
				decay_env *= decay_step
			if i >= rel_start:
				var r: float = float(count - i) / float(ri)
				env *= r * r * (3.0 - 2.0 * r)
			if has_duck:
				env *= float(duck[idx])
			var ip: int = int(ph_l)
			var i0: int = ip & TABLE_MASK
			var i1: int = (i0 + 1) & TABLE_MASK
			var frac: float = ph_l - float(ip)
			var wl: float = table[i0] + (table[i1] - table[i0]) * frac
			ip = int(ph_r)
			i0 = ip & TABLE_MASK
			i1 = (i0 + 1) & TABLE_MASK
			frac = ph_r - float(ip)
			var wr: float = table[i0] + (table[i1] - table[i0]) * frac
			var vl: float = wl * env * amp * gl
			var vr: float = wr * env * amp * gr
			larr[idx] += vl
			rarr[idx] += vr
			if send > 0.0:
				slarr[idx] += vl * send
				srarr[idx] += vr * send
			ph_l += inc_l
			if ph_l >= TABLE_F:
				ph_l -= TABLE_F
			ph_r += inc_r
			if ph_r >= TABLE_F:
				ph_r -= TABLE_F
			idx += 1
			if idx == FRAMES:
				idx = 0


## 低音：sub 是持续正弦托底，soft 是三角波+正弦根音，drive 是带软饱和的锯齿推进。
static func _add_bass(mix: Mix, tables: Dictionary, start: float, dur: float, midi: float,
		amp: float, style: String, duck = null) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var freq: float = hz(midi)
	var kind: String = "tri"
	var decay_rate: float = 0.0
	var sustain: float = 1.0
	var attack: float = 0.045
	var rel_sec: float = 0.20
	if style == "drive":
		kind = "bass"
		decay_rate = 4.5
		sustain = 0.36
		attack = 0.004
		rel_sec = 0.05
	elif style == "soft":
		kind = "tri"
		decay_rate = 2.4
		sustain = 0.45
		attack = 0.012
		rel_sec = 0.10
	var table: PackedFloat32Array = _pick_table(tables, kind, freq)
	var sine: PackedFloat32Array = tables["sine"] as PackedFloat32Array
	var sub_mix: float = 0.0 if style == "sub" else (0.55 if style == "soft" else 0.35)
	var ai: int = maxi(1, int(attack * RATE))
	var ri: int = mini(count - 1, maxi(1, int(rel_sec * RATE)))
	var rel_start: int = count - ri
	var dec_step: float = exp(-decay_rate * INV_RATE)
	var dec_env: float = 1.0
	var inc: float = freq * TABLE_STEP
	var ph: float = 0.0
	var idx: int = _idx(start)
	var has_duck: bool = duck != null
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	for i: int in range(count):
		var env: float = 1.0
		if i < ai:
			var a: float = float(i) / float(ai)
			env = a * a * (3.0 - 2.0 * a)
		if decay_rate > 0.0:
			env *= sustain + (1.0 - sustain) * dec_env
			dec_env *= dec_step
		if i >= rel_start:
			var r: float = float(count - i) / float(ri)
			env *= r * r * (3.0 - 2.0 * r)
		if has_duck:
			env *= float(duck[idx])
		var ip: int = int(ph)
		var i0: int = ip & TABLE_MASK
		var i1: int = (i0 + 1) & TABLE_MASK
		var frac: float = ph - float(ip)
		var wt: float = table[i0] + (table[i1] - table[i0]) * frac
		var sub: float = sine[int(ph) & TABLE_MASK] * sub_mix
		var v: float = (wt + sub) * env * amp
		if style == "drive":
			v = v / (1.0 + 0.35 * absf(v))
		larr[idx] += v
		rarr[idx] += v
		ph += inc
		if ph >= TABLE_F:
			ph -= TABLE_F
		idx += 1
		if idx == FRAMES:
			idx = 0


## 拨弦：高次泛音滚降波表 + 指数衰减，左右按交替声像摆放。
static func _add_pluck(mix: Mix, tables: Dictionary, start: float, freq: float, amp: float,
		pan: float, decay: float, dur: float = 0.5, send: float = 0.0) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var table: PackedFloat32Array = _pick_table(tables, "pluck", freq)
	var ai: int = maxi(1, int(0.0025 * RATE))
	var ri: int = maxi(1, mini(int(0.035 * RATE), count / 3))
	var rel_start: int = count - ri
	var dec_step: float = exp(-decay * INV_RATE)
	var dec_env: float = 1.0
	var inc: float = freq * TABLE_STEP
	var ph: float = 0.0
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	for i: int in range(count):
		var env: float = 1.0
		if i < ai:
			env = float(i) / float(ai)
		env *= dec_env
		dec_env *= dec_step
		if i >= rel_start:
			var r: float = float(count - i) / float(ri)
			env *= r * r * (3.0 - 2.0 * r)
		var ip: int = int(ph)
		var i0: int = ip & TABLE_MASK
		var i1: int = (i0 + 1) & TABLE_MASK
		var frac: float = ph - float(ip)
		var w: float = table[i0] + (table[i1] - table[i0]) * frac
		var v: float = w * env * amp
		var vl: float = v * gl
		var vr: float = v * gr
		larr[idx] += vl
		rarr[idx] += vr
		if send > 0.0:
			slarr[idx] += vl * send
			srarr[idx] += vr * send
		ph += inc
		if ph >= TABLE_F:
			ph -= TABLE_F
		idx += 1
		if idx == FRAMES:
			idx = 0


## FM 钟琴：调制指数随时间衰减，得到起音亮、尾音柔和的玻璃/电钢质感。
static func _add_bell(mix: Mix, tables: Dictionary, start: float, dur: float, freq: float,
		amp: float, pan: float, ratio: float, index: float, decay: float, send: float = 0.0) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var sine: PackedFloat32Array = tables["sine"] as PackedFloat32Array
	var ai: int = maxi(1, int(0.004 * RATE))
	var ri: int = maxi(1, mini(int(0.085 * RATE), count / 4))
	var rel_start: int = count - ri
	var inc: float = freq * TABLE_STEP
	var mod_inc: float = inc * ratio
	var dec_step: float = exp(-decay * INV_RATE)
	var mod_dec_step: float = exp(-decay * 2.2 * INV_RATE)
	var dec_env: float = 1.0
	var mod_env: float = 1.0
	var car_ph: float = 0.0
	var mod_ph: float = 0.0
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	for i: int in range(count):
		var env: float = 1.0
		if i < ai:
			env = float(i) / float(ai)
		env *= dec_env * dec_env
		if i >= rel_start:
			var r: float = float(count - i) / float(ri)
			env *= r * r * (3.0 - 2.0 * r)
		var mi: int = int(mod_ph)
		var m0: int = mi & TABLE_MASK
		var m1: int = (m0 + 1) & TABLE_MASK
		var mf: float = mod_ph - float(mi)
		var mval: float = sine[m0] + (sine[m1] - sine[m0]) * mf
		var cp: float = car_ph + mval * index * TABLE_RAD * mod_env
		while cp >= TABLE_F:
			cp -= TABLE_F
		while cp < 0.0:
			cp += TABLE_F
		var ci: int = int(cp)
		var c0: int = ci & TABLE_MASK
		var c1: int = (c0 + 1) & TABLE_MASK
		var cf: float = cp - float(ci)
		var w: float = sine[c0] + (sine[c1] - sine[c0]) * cf
		var v: float = w * env * amp
		var vl: float = v * gl
		var vr: float = v * gr
		larr[idx] += vl
		rarr[idx] += vr
		if send > 0.0:
			slarr[idx] += vl * send
			srarr[idx] += vr * send
		car_ph += inc
		if car_ph >= TABLE_F:
			car_ph -= TABLE_F
		mod_ph += mod_inc
		if mod_ph >= TABLE_F:
			mod_ph -= TABLE_F
		dec_env *= dec_step
		mod_env *= mod_dec_step
		idx += 1
		if idx == FRAMES:
			idx = 0


## 单音乐句：可带轻微颤音，左右轻微失谐。用于战斗弦乐主题与濒死脉冲。
static func _add_lead(mix: Mix, tables: Dictionary, start: float, dur: float, midi: float,
		amp: float, pan: float, send: float, vibrato: bool, kind: String, rng: RandomNumberGenerator,
		attack: float = 0.032, release: float = 0.085, decay: float = 1.2) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var freq: float = hz(midi)
	var table: PackedFloat32Array = _pick_table(tables, kind, freq)
	var sine: PackedFloat32Array = tables["sine"] as PackedFloat32Array
	var ai: int = maxi(1, int(attack * RATE))
	var ri: int = maxi(1, mini(int(release * RATE), count / 3))
	if ai + ri > count:
		ai = maxi(1, count / 4)
		ri = maxi(1, count / 4)
	var rel_start: int = count - ri
	var dec_step: float = exp(-decay * INV_RATE)
	var dec_env: float = 1.0
	var base_inc: float = freq * TABLE_STEP
	var inc_l: float = base_inc * pow(2.0, -3.0 / 1200.0)
	var inc_r: float = base_inc * pow(2.0, 3.0 / 1200.0)
	var ph_l: float = 0.0
	var ph_r: float = rng.randf() * 24.0
	var lfo_ph: float = rng.randf() * TABLE_F
	var lfo_inc: float = 5.2 * TABLE_STEP
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	for i: int in range(count):
		var env: float = 1.0
		if i < ai:
			var a: float = float(i) / float(ai)
			env = a * a * (3.0 - 2.0 * a)
		env *= 0.60 + 0.40 * dec_env
		dec_env *= dec_step
		if i >= rel_start:
			var r: float = float(count - i) / float(ri)
			env *= r * r * (3.0 - 2.0 * r)
		var vib: float = 1.0
		if vibrato:
			vib = 1.0 + 0.006 * sine[int(lfo_ph) & TABLE_MASK] * minf(1.0, float(i) / float(int(0.16 * RATE) + 1))
		var ip: int = int(ph_l)
		var i0: int = ip & TABLE_MASK
		var i1: int = (i0 + 1) & TABLE_MASK
		var frac: float = ph_l - float(ip)
		var wl: float = table[i0] + (table[i1] - table[i0]) * frac
		ip = int(ph_r)
		i0 = ip & TABLE_MASK
		i1 = (i0 + 1) & TABLE_MASK
		frac = ph_r - float(ip)
		var wr: float = table[i0] + (table[i1] - table[i0]) * frac
		var vl: float = wl * env * amp * gl
		var vr: float = wr * env * amp * gr
		larr[idx] += vl
		rarr[idx] += vr
		if send > 0.0:
			slarr[idx] += vl * send
			srarr[idx] += vr * send
		ph_l += inc_l * vib
		if ph_l >= TABLE_F:
			ph_l -= TABLE_F
		ph_r += inc_r * vib
		if ph_r >= TABLE_F:
			ph_r -= TABLE_F
		lfo_ph += lfo_inc
		if lfo_ph >= TABLE_F:
			lfo_ph -= TABLE_F
		idx += 1
		if idx == FRAMES:
			idx = 0


## 底鼓：相位累加的 130→44 Hz 下滑，叠一个很短的噪声 click；soft 更轻更慢。
static func _add_kick(mix: Mix, start: float, amp: float, tune: float, rng: RandomNumberGenerator,
		soft: bool = false, send: float = 0.0) -> void:
	var count: int = int(0.32 * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var p0: float = 130.0 * tune
	var p1: float = 44.0 * tune
	var p_env: float = 1.0
	var p_step: float = exp(-32.0 * INV_RATE)
	var env_step: float = exp((-6.5 if soft else -9.5) * INV_RATE)
	var cl_step: float = exp(-85.0 * INV_RATE)
	var env: float = 1.0
	var cl_env: float = 1.0
	var phase: float = 0.0
	var ai: int = maxi(1, int(0.002 * RATE))
	var ri: int = maxi(1, int(0.020 * RATE))
	var rel_start: int = count - ri
	var cl_gain: float = 0.11 if soft else 0.30
	for i: int in range(count):
		var f: float = p1 + (p0 - p1) * p_env
		phase += TAU_RATE * f
		var att: float = 1.0 if i >= ai else float(i) / float(ai)
		var v: float = sin(phase) * env * att
		var cl: float = rng.randf_range(-1.0, 1.0) * cl_env * att * cl_gain
		v = (v + cl) * amp
		if i >= rel_start:
			v *= float(count - i) / float(ri)
		larr[idx] += v
		rarr[idx] += v
		if send > 0.0:
			slarr[idx] += v * send
			srarr[idx] += v * send
		p_env *= p_step
		env *= env_step
		cl_env *= cl_step
		idx += 1
		if idx == FRAMES:
			idx = 0


## 军鼓：带通噪声 + 185/330 Hz 鼓身；brush 模式噪声更软、鼓身更弱，用于轻刷。
static func _add_snare(mix: Mix, start: float, amp: float, pan: float, send: float,
		rng: RandomNumberGenerator, brush: bool = false) -> void:
	var count: int = int((0.32 if brush else 0.24) * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var n_env: float = 1.0
	var n_step: float = exp((-11.0 if brush else -20.0) * INV_RATE)
	var b_env: float = 1.0
	var b_step: float = exp((-16.0 if brush else -26.0) * INV_RATE)
	var ai: int = maxi(1, int(0.0015 * RATE))
	var ri: int = maxi(1, int(0.018 * RATE))
	var rel_start: int = count - ri
	var prev_l: float = 0.0
	var prev_r: float = 0.0
	var lp_l: float = 0.0
	var lp_r: float = 0.0
	for i: int in range(count):
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		var hl: float = nl - prev_l
		prev_l = nl
		var hr: float = nr - prev_r
		prev_r = nr
		lp_l += (hl - lp_l) * 0.32
		lp_r += (hr - lp_r) * 0.32
		var att: float = 1.0 if i >= ai else float(i) / float(ai)
		var t: float = float(i) * INV_RATE
		var body: float = 0.0
		if not brush:
			body = (sin(TAU * 185.0 * t) * 0.36 + sin(TAU * 330.0 * t) * 0.16) * b_env
		else:
			body = sin(TAU * 185.0 * t) * 0.16 * b_env
		var no_l: float = (lp_l * 0.78 + lp_r * 0.22) * n_env
		var no_r: float = (lp_r * 0.78 + lp_l * 0.22) * n_env
		var v: float = amp * att
		if i >= rel_start:
			v *= float(count - i) / float(ri)
		var vl: float = (no_l * 1.65 + body * 0.55) * v * gl
		var vr: float = (no_r * 1.65 + body * 0.55) * v * gr
		larr[idx] += vl
		rarr[idx] += vr
		if send > 0.0:
			var sv: float = (vl + vr) * 0.5 * send
			slarr[idx] += sv
			srarr[idx] += sv
		n_env *= n_step
		b_env *= b_step
		idx += 1
		if idx == FRAMES:
			idx = 0


## 拍手：四层错开的带通噪声短脉冲，中高频为主，左右独立噪声产生宽度。
static func _add_clap(mix: Mix, start: float, amp: float, rng: RandomNumberGenerator) -> void:
	var count: int = int(0.25 * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var offsets: Array = [0, 330, 660, 990]
	var envs: Array = [0.0, 0.0, 0.0, 0.0]
	var steps: Array = [exp(-85.0 * INV_RATE), exp(-42.0 * INV_RATE), exp(-42.0 * INV_RATE), exp(-34.0 * INV_RATE)]
	var prev_l: float = 0.0
	var prev_r: float = 0.0
	var lp_l: float = 0.0
	var lp_r: float = 0.0
	var ri: int = maxi(1, int(0.025 * RATE))
	var rel_start: int = count - ri
	for i: int in range(count):
		for k: int in range(offsets.size()):
			if i == int(offsets[k]):
				envs[k] = 1.0 if k == 0 else 0.85
		var ns: float = 0.0
		for k: int in range(envs.size()):
			ns += float(envs[k])
			if i >= int(offsets[k]):
				envs[k] = float(envs[k]) * float(steps[k])
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		var hl: float = nl - prev_l
		prev_l = nl
		var hr: float = nr - prev_r
		prev_r = nr
		lp_l += (hl - lp_l) * 0.36
		lp_r += (hr - lp_r) * 0.36
		var sv: float = amp * ns * 1.6
		if i >= rel_start:
			sv *= float(count - i) / float(ri)
		var vl: float = (lp_l * 0.8 + lp_r * 0.2) * sv
		var vr: float = (lp_r * 0.8 + lp_l * 0.2) * sv
		larr[idx] += vl
		rarr[idx] += vr
		slarr[idx] += (vl + vr) * 0.5 * 0.20
		srarr[idx] += (vl + vr) * 0.5 * 0.20
		idx += 1
		if idx == FRAMES:
			idx = 0


## 踩镲/轻刷：一阶差分后的噪声，单声道声像摆放，开放镲衰减更慢。
static func _add_hat(mix: Mix, start: float, amp: float, is_open: bool, pan: float,
		send: float, rng: RandomNumberGenerator, attack_sec: float = 0.001) -> void:
	var count: int = int((0.30 if is_open else 0.065) * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var env: float = 1.0
	var env_step: float = exp((-10.0 if is_open else -58.0) * INV_RATE)
	var ai: int = maxi(1, int(attack_sec * RATE))
	var ri: int = maxi(1, minf(int(0.012 * RATE), count / 4))
	var rel_start: int = count - ri
	var prev_l: float = 0.0
	var prev_r: float = 0.0
	for i: int in range(count):
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		var hl: float = nl - prev_l
		prev_l = nl
		var hr: float = nr - prev_r
		prev_r = nr
		var env_now: float = env
		if i < ai:
			var a: float = float(i) / float(ai)
			env_now *= a * a * (3.0 - 2.0 * a)
		if i >= rel_start:
			var r: float = float(count - i) / float(ri)
			env_now *= r * r * (3.0 - 2.0 * r)
		var sv: float = amp * env_now
		var vl: float = (hl * 0.82 + hr * 0.18) * sv * gl
		var vr: float = (hr * 0.82 + hl * 0.18) * sv * gr
		larr[idx] += vl
		rarr[idx] += vr
		if send > 0.0:
			slarr[idx] += vl * send
			srarr[idx] += vr * send
		env *= env_step
		idx += 1
		if idx == FRAMES:
			idx = 0


## 筒鼓：带下滑音高的正弦 + 短噪声鼓皮，做最后一小节的过门。
static func _add_tom(mix: Mix, start: float, amp: float, freq: float, pan: float,
		rng: RandomNumberGenerator) -> void:
	var count: int = int(0.34 * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var p_env: float = 1.0
	var p_step: float = exp(-22.0 * INV_RATE)
	var env: float = 1.0
	var env_step: float = exp(-10.5 * INV_RATE)
	var phase: float = 0.0
	var ai: int = maxi(1, int(0.0015 * RATE))
	var ri: int = maxi(1, int(0.025 * RATE))
	var rel_start: int = count - ri
	for i: int in range(count):
		phase += TAU_RATE * (freq * (1.0 + 0.55 * p_env))
		var att: float = 1.0 if i >= ai else float(i) / float(ai)
		var skin: float = rng.randf_range(-1.0, 1.0) * 0.25 * exp(-40.0 * float(i) * INV_RATE)
		var v: float = (sin(phase) * env + skin) * amp * att
		if i >= rel_start:
			v *= float(count - i) / float(ri)
		larr[idx] += v * gl
		rarr[idx] += v * gr
		p_env *= p_step
		env *= env_step
		idx += 1
		if idx == FRAMES:
			idx = 0


## 高频钟表滴答：短正弦 ping + 很短的噪声 click。
static func _add_tick(mix: Mix, start: float, freq: float, amp: float, pan: float,
		send: float, rng: RandomNumberGenerator) -> void:
	var count: int = int(0.085 * RATE)
	var idx: int = _idx(start)
	var sine: PackedFloat32Array = _make_sine_only()
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var inc: float = freq * TABLE_STEP
	var ph: float = 0.0
	var env: float = 1.0
	var dec_step: float = exp(-62.0 * INV_RATE)
	var click: float = 1.0
	var click_step: float = exp(-260.0 * INV_RATE)
	for i: int in range(count):
		var ip: int = int(ph)
		var i0: int = ip & TABLE_MASK
		var i1: int = (i0 + 1) & TABLE_MASK
		var frac: float = ph - float(ip)
		var w: float = sine[i0] + (sine[i1] - sine[i0]) * frac
		var v: float = (w * env + rng.randf_range(-1.0, 1.0) * click * 0.45) * amp
		var vl: float = v * gl
		var vr: float = v * gr
		larr[idx] += vl
		rarr[idx] += vr
		slarr[idx] += vl * send
		srarr[idx] += vr * send
		ph += inc
		if ph >= TABLE_F:
			ph -= TABLE_F
		env *= dec_step
		click *= click_step
		idx += 1
		if idx == FRAMES:
			idx = 0


static func _make_sine_only() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(TABLE_LEN)
	for i: int in range(TABLE_LEN):
		out[i] = sin(TAU * float(i) / TABLE_F)
	return out


## 带通噪声垫层：柔和的空气感/空间感，不抢和弦。
static func _add_air(mix: Mix, start: float, dur: float, amp: float, cutoff: float,
		attack: float, release: float, rng: RandomNumberGenerator, send: float = 0.0) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var alpha: float = 1.0 - exp(-TAU * cutoff * INV_RATE)
	var ai: int = maxi(1, int(attack * RATE))
	var ri: int = maxi(1, int(release * RATE))
	var rel_start: int = count - ri
	var lp_l: float = 0.0
	var lp_r: float = 0.0
	var prev_l: float = 0.0
	var prev_r: float = 0.0
	for i: int in range(count):
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		var hl: float = nl - prev_l * 0.94
		prev_l = nl
		var hr: float = nr - prev_r * 0.94
		prev_r = nr
		lp_l += (hl - lp_l) * alpha
		lp_r += (hr - lp_r) * alpha
		var env: float = 1.0
		if i < ai:
			var a: float = float(i) / float(ai)
			env = a * a * (3.0 - 2.0 * a)
		if i >= rel_start:
			var r: float = float(count - i) / float(ri)
			env *= r * r * (3.0 - 2.0 * r)
		var sv: float = env * amp * 1.5
		var vl: float = lp_l * sv
		var vr: float = lp_r * sv
		larr[idx] += vl
		rarr[idx] += vr
		if send > 0.0:
			slarr[idx] += vl * send
			srarr[idx] += vr * send
		idx += 1
		if idx == FRAMES:
			idx = 0


## 上升噪声过渡：截止从 f0 扫到 f1，振幅二次上升到循环接缝前，衔接下一小节。
static func _add_riser(mix: Mix, start: float, dur: float, amp: float, rng: RandomNumberGenerator,
		send: float, f0: float, f1: float) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var a0: float = 1.0 - exp(-TAU * f0 * INV_RATE)
	var a1: float = 1.0 - exp(-TAU * f1 * INV_RATE)
	var ri: int = maxi(1, int(0.025 * RATE))
	var rel_start: int = count - ri
	var lp_l: float = 0.0
	var lp_r: float = 0.0
	var prev_l: float = 0.0
	var prev_r: float = 0.0
	for i: int in range(count):
		var p: float = float(i) / float(count)
		var alpha: float = a0 + (a1 - a0) * p
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		var hl: float = nl - prev_l
		prev_l = nl
		var hr: float = nr - prev_r
		prev_r = nr
		lp_l += (hl - lp_l) * alpha
		lp_r += (hr - lp_r) * alpha
		var env: float = p * p
		if i >= rel_start:
			env *= float(count - i) / float(ri)
		var sv: float = env * amp * 2.1
		var vl: float = lp_l * sv
		var vr: float = lp_r * sv
		larr[idx] += vl
		rarr[idx] += vr
		slarr[idx] += vl * send
		srarr[idx] += vr * send
		idx += 1
		if idx == FRAMES:
			idx = 0


## 宽幅镲片/噪声冲击：小节开头的重音，尾巴也会环形回绕。
static func _add_crash(mix: Mix, start: float, amp: float, rng: RandomNumberGenerator,
		send: float, decay: float = 6.2) -> void:
	var count: int = int(1.25 * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var env: float = 1.0
	var env_step: float = exp(-decay * INV_RATE)
	var ai: int = maxi(1, int(0.006 * RATE))
	var ri: int = maxi(1, int(0.06 * RATE))
	var rel_start: int = count - ri
	var prev_l: float = 0.0
	var prev_r: float = 0.0
	for i: int in range(count):
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		var hl: float = nl - prev_l
		prev_l = nl
		var hr: float = nr - prev_r
		prev_r = nr
		var env_now: float = env
		if i < ai:
			env_now *= float(i) / float(ai)
		if i >= rel_start:
			var r: float = float(count - i) / float(ri)
			env_now *= r * r * (3.0 - 2.0 * r)
		var sv: float = env_now * amp * 0.8
		var vl: float = (hl + nl * 0.25) * sv
		var vr: float = (hr + nr * 0.25) * sv
		larr[idx] += vl
		rarr[idx] += vr
		slarr[idx] += vl * send
		srarr[idx] += vr * send
		env *= env_step
		idx += 1
		if idx == FRAMES:
			idx = 0


## 按底鼓时间表生成 sidechain 包络，下标是采样帧（1=不衰减，最低约 1-depth）。
static func _make_duck(times: Array, depth: float, release: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(FRAMES)
	out.fill(1.0)
	var tail: int = int(release * 4.0 * RATE)
	var step: float = exp(-INV_RATE / release)
	var af: int = maxi(1, int(0.004 * RATE))
	for tm in times:
		var idx: int = _idx(float(tm))
		var amt: float = depth
		for i: int in range(tail):
			var att: float = 1.0 if i >= af else float(i) / float(af)
			var val: float = 1.0 - amt * att
			if val < out[idx]:
				out[idx] = val
			amt *= step
			idx += 1
			if idx == FRAMES:
				idx = 0
	return out


## 环形双延迟反馈混响：第一遍预热延迟线，第二遍才把湿声写回左右声道，
## 所以循环点两侧的混响尾音也是连续的。
static func _apply_ambience(mix: Mix, amount: float) -> void:
	if amount <= 0.0:
		return
	var dl: int = int(0.083 * RATE)
	var dr: int = int(0.127 * RATE)
	var bl := PackedFloat32Array()
	bl.resize(dl)
	var br := PackedFloat32Array()
	br.resize(dr)
	var pos_l: int = 0
	var pos_r: int = 0
	var lp_l: float = 0.0
	var lp_r: float = 0.0
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	for pass_i: int in range(2):
		for i: int in range(FRAMES):
			var a: float = bl[pos_l]
			var b: float = br[pos_r]
			var nl: float = slarr[i] + a * 0.66 + b * 0.22
			var nr: float = srarr[i] + b * 0.66 + a * 0.22
			lp_l += (nl - lp_l) * 0.45
			lp_r += (nr - lp_r) * 0.45
			bl[pos_l] = lp_l
			br[pos_r] = lp_r
			pos_l += 1
			if pos_l == dl:
				pos_l = 0
			pos_r += 1
			if pos_r == dr:
				pos_r = 0
			if pass_i == 1:
				larr[i] += a * amount
				rarr[i] += b * amount


## 直流去除、按 RMS 归一、软限幅后量化为 16 位立体声 WAV 并设置整段循环。
static func _to_stream(mix: Mix) -> AudioStreamWAV:
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	# 环形一阶高通去直流（两遍，让首尾状态也连续）。
	var prev_l: float = 0.0
	var prev_r: float = 0.0
	var prev_hp_l: float = 0.0
	var prev_hp_r: float = 0.0
	for pass_i: int in range(2):
		for i: int in range(FRAMES):
			var xl: float = larr[i]
			var xr: float = rarr[i]
			var yl: float = xl - prev_l + 0.9945 * prev_hp_l
			var yr: float = xr - prev_r + 0.9945 * prev_hp_r
			prev_l = xl
			prev_r = xr
			prev_hp_l = yl
			prev_hp_r = yr
			if pass_i == 1:
				larr[i] = yl
				rarr[i] = yr
	var sum_sq: float = 0.0
	for i: int in range(FRAMES):
		var vl: float = larr[i]
		var vr: float = rarr[i]
		sum_sq += vl * vl + vr * vr
	var rms: float = sqrt(sum_sq / float(FRAMES * 2))
	var gain: float = TARGET_RMS / maxf(rms, 0.000001)
	var knee: float = LIMIT_KNEE
	var span: float = MASTER_GAIN - LIMIT_KNEE
	var peak: float = 0.0
	var bytes := PackedByteArray()
	bytes.resize(FRAMES * CHANNELS * 2)
	for i: int in range(FRAMES):
		var vl: float = larr[i] * gain
		var vr: float = rarr[i] * gain
		if vl > knee:
			vl = knee + span * tanh((vl - knee) / span)
		elif vl < -knee:
			vl = -knee - span * tanh((-vl - knee) / span)
		if vr > knee:
			vr = knee + span * tanh((vr - knee) / span)
		elif vr < -knee:
			vr = -knee - span * tanh((-vr - knee) / span)
		peak = maxf(peak, maxf(absf(vl), absf(vr)))
		var sl_i: int = int(roundf(clampf(vl, -1.0, 1.0) * 32767.0))
		var sr_i: int = int(roundf(clampf(vr, -1.0, 1.0) * 32767.0))
		var o: int = i * 4
		bytes[o] = sl_i & 0xFF
		bytes[o + 1] = (sl_i >> 8) & 0xFF
		bytes[o + 2] = sr_i & 0xFF
		bytes[o + 3] = (sr_i >> 8) & 0xFF
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.stereo = true
	stream.data = bytes
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = FRAMES
	return stream
