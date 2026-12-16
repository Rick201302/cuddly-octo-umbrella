extends RefCounted

## 程序化音乐合成器：按情绪生成 16 秒（8 小节 @120 BPM）的立体声无缝循环。
##
## 设计要点：
## - 四种情绪不是同一段音乐的换音色：探索是 Am9 半拍感分解与刷音，战斗是 D 小调
##   16 分推进与铜管顿奏，濒死是 D 小调三全音簇 + 60 BPM 心跳，结算是 C 大调暖垫底。
## - 和声：每层每小节两个和弦，前四小节按预定功能进行走，后四小节是上半段的变奏；
##   铺底走「保留共同音、每个声部就近移动」的 voiced leading，不叠七和弦堆。
## - 配器：每层用不同的声部清单（垫底/贝斯/拨弦/钟琴/铜管/弦乐/鼓），乐句有前导音、
##   切分长音与渐变力度，不是平均节奏的循环。
## - 节奏：底鼓、军鼓、踩镲、钟琴各自带人声化的时间抖动，探索/结算用 swing，
##   战斗/濒死用直拍，四种 groove 的瞬间密度与低频支点都不同。
## - 动态：每层有各自的力度包络（整体增厚、段落起伏、后段渐强），最后一小节
##   留出半拍空档再切回第一小节，循环点两侧的包袱相同。
## - 32 kHz / 双声道 / 16 位，所有音符尾巴按取模写回，循环里还包含环形混响尾音。

const RATE := 32000
const CHANNELS := 2
const BPM := 120.0
const BEAT := 60.0 / BPM
const BAR := BEAT * 4.0
const BARS := 8
const LENGTH := BAR * float(BARS)
const FRAMES := int(RATE * LENGTH)
const MASTER_GAIN := 0.94
const TARGET_RMS := 0.135
const LIMIT_KNEE := 0.70
const TABLE_LEN := 1024
const TABLE_F := 1024.0
const TABLE_MASK := 1023
const TABLE_RAD := 1024.0 / TAU
const INV_RATE := 1.0 / float(RATE)
const TAU_RATE := TAU / float(RATE)
const TABLE_STEP := 1024.0 / float(RATE)
## 乐句前导音的默认提前量（秒）：和弦音抢在拍点前一点点落，groove 不会呆板地齐平。
const PUSH := 0.012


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
			ambience = 0.24
		"critical":
			_render_critical(mix, tables, rng, variant)
			ambience = 0.50
		"result":
			_render_result(mix, tables, rng, variant)
			ambience = 0.44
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
	tables["sine"] = _make_sine_only()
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
	tables["organ"] = _wave_table(9, "organ")
	tables["glass"] = _wave_table(6, "glass")
	tables["bowed"] = _wave_table(9, "bowed")
	return tables


## 波表里最多保留 24 个低次谐波，按音高选表，高音不会把泛音堆到奈奎斯特之外。
## organ 是拉杆风的奇数泛音叠加，glass 是高频偏置的玻璃感，bowed 是近距离的弦乐弓擦。
static func _wave_table(harmonics: int, kind: String) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(TABLE_LEN)
	var warm_amps: Array = [1.0, 0.36, 0.30, 0.16, 0.11, 0.07, 0.045, 0.03]
	var pluck_amps: Array = [1.0, 0.50, 0.32, 0.20, 0.12, 0.08, 0.05, 0.03]
	var organ_amps: Array = [1.0, 0.0, 0.52, 0.0, 0.30, 0.0, 0.16, 0.0, 0.08]
	var glass_amps: Array = [1.0, 0.22, 0.42, 0.12, 0.26, 0.09]
	var bowed_amps: Array = [1.0, 0.58, 0.40, 0.26, 0.18, 0.12, 0.085, 0.06, 0.04]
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
		elif kind == "organ":
			for h: int in range(1, mini(harmonics, organ_amps.size()) + 1):
				v += sin(x * float(h)) * float(organ_amps[h - 1])
		elif kind == "glass":
			for h: int in range(1, mini(harmonics, glass_amps.size()) + 1):
				v += sin(x * float(h)) * float(glass_amps[h - 1])
		elif kind == "bowed":
			for h: int in range(1, mini(harmonics, bowed_amps.size()) + 1):
				v += sin(x * float(h)) * float(bowed_amps[h - 1])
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
		"warm", "tri", "organ", "glass", "bowed", "sine":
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


static func _make_sine_only() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(TABLE_LEN)
	for i: int in range(TABLE_LEN):
		out[i] = sin(TAU * float(i) / TABLE_F)
	return out


## 声部就近排列：把和弦音折进 lo..hi 的音域，优先保留与上一个和弦的共同音，
## 其次让声部移动最短，避免每个和弦都跳一次大跨度。
static func _voicing(root: float, tones: Array, lo: float, hi: float, prev: Array) -> Array:
	var picked: Array = []
	for t in tones:
		var best: float = float(t)
		var best_cost: float = 999.0
		for octave: int in range(-2, 3):
			var c: float = float(t) + 12.0 * float(octave)
			if c < lo or c > hi:
				continue
			var cost: float = absf(c - (lo + hi) * 0.5)
			for p in prev:
				var pf: float = float(p)
				if absf(pf - c) < 0.5:
					cost -= 4.0
				else:
					cost += 0.30 * absf(pf - c)
			if cost < best_cost:
				best_cost = cost
				best = c
		picked.append(best)
	picked.sort()
	return picked


## 力度：每层一条 8 小节的包络，由段落起伏（峰在 3-5 小节）与整体渐强叠加，
## 最后一小节回收，让循环听起来是一次呼吸而不是八次重复。
static func _arc(bar: int, lift: float, back: float) -> float:
	var shape: Array = [0.82, 0.88, 0.95, 1.0, 1.0, 0.97, 0.93, 0.88]
	var base: float = float(shape[clampi(bar, 0, 7)])
	if bar == 7:
		base -= back
	return base + lift * float(bar) / 7.0


## 情绪表：{根音, 和弦音}。每层 8 小节、每小节两个和弦（上半 / 下半），
## 前四小节是功能进行（主 → 下属 → 属 → 回主），后四小节沿用同一套和声换写法与转位。
static func _harmony(mood: String) -> Array:
	match mood:
		"combat":
			# Dm - Bb - C - Dm - Gm - A7 - Dm：16 分推进的主循环，属七解决回主。
			return [
				[50.0, [50.0, 53.0, 57.0]], [50.0, [50.0, 55.0, 57.0]],
				[46.0, [46.0, 50.0, 53.0]], [46.0, [46.0, 49.0, 53.0]],
				[48.0, [48.0, 52.0, 55.0]], [48.0, [48.0, 53.0, 57.0]],
				[50.0, [50.0, 53.0, 57.0]], [50.0, [50.0, 54.0, 57.0]],
				[43.0, [43.0, 46.0, 50.0]], [43.0, [43.0, 48.0, 50.0]],
				[45.0, [45.0, 49.0, 52.0]], [45.0, [45.0, 51.0, 57.0]],
				[50.0, [50.0, 53.0, 57.0]], [50.0, [50.0, 56.0, 57.0]],
				[46.0, [46.0, 50.0, 53.0]], [45.0, [45.0, 49.0, 52.0]],
			]
		"critical":
			# 低音线在 D 小调里下沉：Dm - Bb - Gm - Dm - Bb - Gm - A - A7。
			# 每首歌都往下压一格，到第 7 小节的 A（属）再逼回 D，八小节不是同一个音钉死在原地。
			return [
				[50.0, [50.0, 53.0, 57.0]], [50.0, [50.0, 53.0, 56.0]],
				[46.0, [46.0, 53.0, 57.0]], [46.0, [46.0, 53.0, 56.0]],
				[43.0, [43.0, 50.0, 55.0]], [43.0, [43.0, 50.0, 54.0]],
				[50.0, [50.0, 53.0, 57.0]], [50.0, [50.0, 52.0, 57.0]],
				[46.0, [46.0, 53.0, 57.0]], [46.0, [46.0, 53.0, 56.0]],
				[43.0, [43.0, 50.0, 55.0]], [43.0, [43.0, 49.0, 55.0]],
				[45.0, [45.0, 52.0, 57.0]], [45.0, [45.0, 52.0, 58.0]],
				[45.0, [45.0, 49.0, 52.0]], [45.0, [45.0, 49.0, 55.0]],
			]
		"result":
			# C - F - G - C - Am - F - Gsus4 → G：I-IV-V-I 的胜负结算。
			return [
				[48.0, [48.0, 52.0, 55.0]], [48.0, [48.0, 55.0, 59.0]],
				[41.0, [41.0, 48.0, 53.0]], [41.0, [41.0, 45.0, 48.0]],
				[43.0, [43.0, 50.0, 55.0]], [43.0, [43.0, 47.0, 50.0]],
				[48.0, [48.0, 52.0, 55.0]], [48.0, [48.0, 55.0, 60.0]],
				[45.0, [45.0, 48.0, 52.0]], [45.0, [45.0, 52.0, 57.0]],
				[41.0, [41.0, 48.0, 53.0]], [41.0, [41.0, 43.0, 48.0]],
				[48.0, [48.0, 55.0, 59.0]], [48.0, [48.0, 52.0, 57.0]],
				[36.0, [36.0, 43.0, 48.0]], [43.0, [43.0, 50.0, 55.0]],
			]
		_:
			# Am - F - C - G - Am - F - Dm - G：自然小调上的四和弦循环，属七回主。
			return [
				[45.0, [45.0, 48.0, 52.0]], [45.0, [45.0, 52.0, 57.0]],
				[41.0, [41.0, 48.0, 53.0]], [41.0, [41.0, 45.0, 48.0]],
				[48.0, [48.0, 52.0, 55.0]], [48.0, [48.0, 55.0, 59.0]],
				[43.0, [43.0, 47.0, 50.0]], [43.0, [43.0, 50.0, 55.0]],
				[45.0, [45.0, 48.0, 52.0]], [45.0, [45.0, 52.0, 57.0]],
				[41.0, [41.0, 48.0, 53.0]], [41.0, [41.0, 45.0, 52.0]],
				[50.0, [50.0, 53.0, 57.0]], [50.0, [50.0, 55.0, 60.0]],
				[43.0, [43.0, 47.0, 50.0]], [43.0, [43.0, 49.0, 52.0]],
			]


## 把 16 个和弦排成每小节上半 / 下半两个垫底音堆。
## 垫底走两轮：上一节的声部位置交给下一节，所以八小节是一条连贯的声部线。
static func _pad_voicings(harmony: Array, lo: float, hi: float) -> Array:
	var out: Array = []
	var prev: Array = []
	for bar: int in range(BARS):
		var half: Array = []
		for k: int in range(2):
			var chord: Array = harmony[bar * 2 + k]
			var voiced: Array = _voicing(float(chord[0]), chord[1], lo, hi, prev)
			prev = voiced
			half.append(voiced)
		out.append(half)
	return out


## 探索：Am - F - C - G 的四和弦循环，后半段 Am - F - Dm - G 回主。
## 乐器依次进入：持续底 → 钟琴主题（3-6 小节）→ 分解拨弦与钟琴对答（5 小节起）→
## 低音区玻璃音（7 小节起）。鼓只有刷子、软底鼓与一记轻拍手，留给安静感。
static func _render_explore(mix: Mix, tables: Dictionary, rng: RandomNumberGenerator, variant: int) -> void:
	var harmony: Array = _harmony("explore")
	var pads: Array = _pad_voicings(harmony, 52.0, 74.0)
	var swing: float = 0.585
	var lift: float = 0.10
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		var level: float = _arc(bar, lift, 0.06 if bar == 7 else 0.0)
		var half_a: Array = pads[bar][0]
		var half_b: Array = pads[bar][1]
		var root_a: float = float(harmony[bar * 2][0])
		var root_b: float = float(harmony[bar * 2 + 1][0])
		# 垫底：每半小节一个和弦，保留共同音，起音有 60 ms 的软起。
		_add_ensemble(mix, tables, t0 - 0.03, 1.06, half_a, 0.082 * level,
				0.55, 0.42, 0.10, "warm", 5.0, 0.56, rng, null, 0.26)
		_add_ensemble(mix, tables, t0 + 2.0 * BEAT - 0.02, 1.06, half_b, 0.074 * level,
				0.48, 0.46, 0.10, "warm", 5.0, 0.56, rng, null, 0.28)
		# 长音铺陈：只有根音的五度，比垫底再低八度一点点，托住整个和弦。
		_add_ensemble(mix, tables, t0 + 0.002, 1.92, [root_a + 12.0, root_a + 19.0],
				0.030 * level, 0.70, 0.80, 0.04, "organ", 3.0, 0.42, rng, null, 0.34)
		_add_air(mix, t0, 2.0, 0.024 * level, 640.0 + 90.0 * float(posmod(bar, 3)),
				0.85, 0.75, rng, 0.20)
		# 贝斯：根音 + 五度，后半小节抬起一个八度接下一小节。
		_add_bass(mix, tables, t0 + 0.006 + rng.randf_range(-0.004, 0.004), 0.94,
				root_a, 0.205 * level, "soft")
		var approach: float = root_b + (7.0 if bar % 4 == 3 else 0.0)
		_add_bass(mix, tables, t0 + 2.5 * BEAT + rng.randf_range(-0.004, 0.004), 0.58,
				approach, 0.128 * level, "soft")
		if bar >= 6:
			_add_bass(mix, tables, _t8(bar, 7, swing), 0.26, root_b + 12.0, 0.070 * level, "soft")
		# 钟琴主题：3-6 小节用固定乐句，7-8 小节换变奏。
		var phrase: Array = []
		if bar >= 2 and bar <= 5:
			phrase = _explore_phrase_a(bar - 2, half_a, half_b)
		elif bar >= 6:
			phrase = _explore_phrase_b(bar, variant, half_a, half_b)
		for e: int in range(phrase.size()):
			var ev: Array = phrase[e]
			var st: float = t0 + float(ev[0]) * BEAT - PUSH + rng.randf_range(-0.004, 0.004)
			_add_bell(mix, tables, st, 1.35, hz(float(ev[1])), 0.108 * level,
					(-0.30 if (e % 2) == 0 else 0.30), 2.0, 1.05, 2.1, 0.40)
			# 每句最后一个音再叠一个高八度的玻璃泛音，钟琴才有“落地”的感觉。
			if e == phrase.size() - 1 and bar % 2 == 1:
				_add_bell(mix, tables, st + 0.012, 1.1, hz(float(ev[1]) + 12.0), 0.026 * level,
						0.22, 3.0, 1.7, 2.4, 0.46)
		# 5 小节起：8 分分解拨弦，琴音与钟琴错开在反拍。
		if bar >= 4:
			var steps: Array = [0, 1, 2, 3, 4, 5, 7]
			for e: int in range(steps.size()):
				var step: int = int(steps[e])
				var src: Array = half_a if step < 4 else half_b
				var note: float = float(src[(step * 2 + bar + variant) % src.size()]) + 12.0
				var st: float = _t8(bar, step, swing) + rng.randf_range(-0.003, 0.003)
				_add_pluck(mix, tables, st, hz(note), 0.050 * level,
						(0.36 if (e % 2) == 0 else -0.36), 4.6, 0.60, 0.26)
		# 7 小节：低音区玻璃音从垫底里浮出来，把下半段撑厚。
		if bar >= 6:
			var glass_note: float = float(half_b[half_b.size() - 2])
			_add_ensemble(mix, tables, _t8(bar, 4, swing), 1.02, [glass_note - 12.0, glass_note],
					0.040, 0.10, 0.22, 0.9, "glass", 6.0, 0.50, rng, null, 0.40)
		# 鼓：3 小节起刷子，4 小节起软底鼓，6 小节悄悄补一记轻拍手。
		if bar >= 2:
			for step: int in [1, 3, 5, 7]:
				var st: float = _t8(bar, step, swing) + rng.randf_range(-0.005, 0.004)
				_add_hat(mix, st, (0.030 if step in [3, 7] else 0.021) * level, false, 0.24,
						0.14, rng, 0.016)
		if bar >= 4:
			_add_kick(mix, t0 + 0.014, 0.098 * level, 0.86, rng, true, 0.05)
			_add_kick(mix, t0 + 2.5 * BEAT - 0.006, 0.066 * level, 0.86, rng, true, 0.05)
		if bar >= 6:
			_add_clap(mix, _t8(bar, 6, swing), 0.016 * level, rng)
		# 循环接缝前：7 小节的刷子留一个空拍，再一记镲把耳朵带回第一小节。
		if bar == 7:
			_add_crash(mix, t0, 0.020, rng, 0.42, 2.6)


## 探索主题（3-6 小节）：从和弦音里挑旋律音，A 句两小节高、两小节低，B 句是变奏。
static func _explore_phrase_a(i: int, half_a: Array, half_b: Array) -> Array:
	var hi_a: float = _top_note(half_a)
	var mid_a: float = _inner_note(half_a, 1)
	var hi_b: float = _top_note(half_b)
	var mid_b: float = _inner_note(half_b, 1)
	match i:
		0: return [[1.5, hi_a], [2.5, mid_b], [3.5, hi_b - 2.0]]
		1: return [[0.5, hi_a], [1.5, mid_a], [3.0, mid_b]]
		2: return [[1.5, hi_b], [2.5, hi_a + 2.0], [3.5, mid_b]]
		_: return [[0.5, mid_a], [1.5, mid_b], [3.0, hi_a]]


static func _explore_phrase_b(bar: int, variant: int, half_a: Array, half_b: Array) -> Array:
	var hi_a: float = _top_note(half_a)
	var mid_b: float = _inner_note(half_b, 0)
	var idx: int = posmod(variant, 3)
	if bar == 6:
		if idx == 0: return [[0.5, mid_b], [1.5, mid_b + 2.0], [2.75, hi_a]]
		if idx == 1: return [[0.5, hi_a], [1.25, mid_b], [2.5, mid_b - 3.0]]
		return [[0.5, mid_b - 3.0], [1.5, mid_b], [2.5, hi_a]]
	if idx == 0: return [[0.5, hi_a], [1.5, mid_b], [2.5, mid_b - 3.0], [3.5, hi_a - 5.0]]
	if idx == 1: return [[0.5, mid_b + 2.0], [1.5, hi_a], [2.5, mid_b], [3.5, hi_a]]
	return [[0.5, mid_b], [1.5, mid_b + 5.0], [2.5, mid_b], [3.25, hi_a - 3.0]]


## 声部工具：取一个音堆的最高音、最低音与内部某个音，旋律直接从和弦里长出来。
static func _top_note(notes: Array) -> float:
	var best: float = -999.0
	for n in notes:
		best = maxf(best, float(n))
	return best


static func _bottom_note(notes: Array) -> float:
	var best: float = 999.0
	for n in notes:
		best = minf(best, float(n))
	return best


static func _inner_note(notes: Array, index: int) -> float:
	if notes.is_empty():
		return 60.0
	return float(notes[clampi(index, 0, notes.size() - 1)])


## 战斗：Dm - Bb - C - Dm - Gm - A7 - Dm 的 16 分推进。切分底鼓 + 反拍军鼓 +
## 铜管顿奏 + 驱动贝斯；下半段进弦乐主旋律、拍手与过门，最后一小节前半做滚奏
## 后半留白，把循环接缝交给上升噪声与一记镲。
static func _render_combat(mix: Mix, tables: Dictionary, rng: RandomNumberGenerator, variant: int) -> void:
	var harmony: Array = _harmony("combat")
	var pads: Array = _pad_voicings(harmony, 50.0, 70.0)
	var swing: float = 0.515
	# 先排底鼓：4 小节一个变体，第 8 小节只留前半，sidechain 包络跟着它走。
	var kick_info: Array = []
	for bar: int in range(BARS):
		var steps: Array = [0, 6, 8, 11]
		if bar >= 2:
			steps = [0, 3, 6, 8, 11, 14]
		if bar == 7:
			steps = [0, 3, 6, 8]
		for k: int in range(steps.size()):
			var step: int = int(steps[k])
			var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
			var ka: float = 0.34 if step == 0 else (0.27 if step == 8 else 0.21)
			kick_info.append([st, ka])
	var duck_times: Array = []
	for ki in kick_info:
		duck_times.append(float(ki[0]))
	var duck: PackedFloat32Array = _make_duck(duck_times, 0.30, 0.10)
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		var level: float = _arc(bar, 0.14, 0.10 if bar == 7 else 0.0)
		var half_a: Array = pads[bar][0]
		var half_b: Array = pads[bar][1]
		var root: float = float(harmony[bar * 2][0])
		var root_next: float = float(harmony[posmod(bar * 2 + 2, 16)][0])
		# 长音弦乐铺底（每小节一个），弱点音让底鼓和贝斯有空隙。
		_add_ensemble(mix, tables, t0, 1.98, half_a, 0.017, 0.10, 0.26, 0.35,
				"warm", 7.0, 0.54, rng, duck, 0.18)
		# 铜管顿奏：强拍、反拍与切分各一记，下半小节抬高八度补一记。
		var stab_steps: Array = [0, 3, 10]
		if bar >= 4:
			stab_steps = [0, 3, 6, 10, 14]
		for s_i: int in range(stab_steps.size()):
			var step: int = int(stab_steps[s_i])
			var src: Array = half_a if step < 8 else half_b
			# 顿奏：和弦音上一层 + 根音上一层 + 根音加五度，五个声部同时咬下去。
			# 铜管的"厚度"来自同刻叠几层，不是把音量拧大。
			var stab_notes: Array = []
			for tone in src:
				stab_notes.append(float(tone) + 12.0)
			stab_notes.append(float(root) + 12.0)
			stab_notes.append(float(root) + 19.0)
			var st: float = _t16(bar, step, swing) - PUSH + rng.randf_range(-0.002, 0.002)
			var sa: float = (0.064 if step == 0 else 0.050) * level
			_add_ensemble(mix, tables, st, 0.15, stab_notes, sa * 0.72,
					0.006, 0.055, 9.0, "brass", 7.0, 0.38, rng, duck, 0.16)
		# 16 分拨弦琶音：不跟着和弦走，而是每个 16 分都在上一圈声部，最厚的一拍因此有
		# "弦乐 + 铜管 + 拨弦"三层同时说话，而结算层只有钟琴与零星拨弦。
		for step: int in range(16):
			if bar == 7 and step >= 12:
				continue
			var src_arp: Array = half_a if step < 8 else half_b
			var arp_tone: int = step % src_arp.size()
			var arp_midi: float = float(src_arp[arp_tone]) + (24.0 if (step % 8) >= 6 else 12.0)
			var at: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
			var aa: float = (0.040 if (step % 4) == 0 else 0.030) * level
			var pan: float = -0.20 if (step % 2) == 0 else 0.20
			_add_pluck(mix, tables, at, hz(arp_midi), aa, pan, 0.16, 0.13, 0.0)
		# 低音炮根音 + 16 分驱动贝斯，八度与五度交替，偶尔靠下一个和弦的根音前导。
		# 末小节把根音交给下一循环的 D，接缝处低音有方向而不是漂着。
		var sub_root: float = root if bar < 7 else float(harmony[0][0])
		_add_bass(mix, tables, t0, 1.94, sub_root, 0.098 * level, "sub", duck)
		var b_steps: Array = [0, 2, 3, 6, 8, 10, 11, 14]
		var b_offs: Array = [0.0, 0.0, 12.0, 0.0, 0.0, 0.0, 12.0, 7.0]
		if bar >= 4:
			b_steps = [0, 1, 2, 3, 6, 8, 9, 10, 11, 14]
			b_offs = [0.0, 0.0, 12.0, 0.0, 0.0, 0.0, 0.0, 12.0, 7.0, 7.0]
		if bar == 7:
			b_steps = [0, 2, 3, 6, 8]
			b_offs = [0.0, 12.0, 0.0, 7.0, 0.0]
		for bi: int in range(b_steps.size()):
			var step: int = int(b_steps[bi])
			var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
			var ba: float = 0.160 if step == 0 else (0.134 if (step == 8 or step == 6 or step == 14) else 0.104)
			_add_bass(mix, tables, st, 0.142 + (0.026 if step == 0 else 0.0),
					root + float(b_offs[bi]), ba * level, "drive", duck)
		# 最后一拍靠下一个和弦的根音前导，接回循环第一小节听得见方向。
		if bar % 2 == 1:
			_add_bass(mix, tables, _t16(bar, 15, swing), 0.11, root_next + 12.0, 0.085 * level, "drive", duck)
		# 鼓：踩镲 16 分（重音在正拍），反拍军鼓，下半段加拍手。
		for step: int in range(16):
			if bar < 2 and (step % 2) == 1:
				continue
			if bar == 7 and step >= 8:
				continue
			var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
			var ha: float = 0.082 if (step % 4) == 0 else (0.066 if (step % 2) == 0 else 0.052)
			var is_open: bool = step == 14 and (bar == 3 or bar == 6)
			_add_hat(mix, st, ha * level, is_open, 0.24, 0.10, rng, 0.001)
		if bar == 7:
			_add_snare(mix, _t16(bar, 4, swing), 0.175, -0.03, 0.16, rng, false)
			for step: int in [6, 7, 8, 9, 10, 11]:
				_add_snare(mix, _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002),
						0.045 + 0.020 * float(step - 6), 0.08, 0.10, rng, false)
			_add_tom(mix, _t16(bar, 12, swing), 0.115, 150.0, -0.28, rng)
			_add_tom(mix, _t16(bar, 13, swing), 0.125, 118.0, 0.10, rng)
			_add_tom(mix, _t16(bar, 14, swing), 0.135, 88.0, 0.30, rng)
		else:
			_add_snare(mix, _t16(bar, 4, swing), 0.175 * level, -0.03, 0.16, rng, false)
			_add_snare(mix, _t16(bar, 12, swing), 0.185 * level, 0.03, 0.16, rng, false)
			_add_snare(mix, _t16(bar, 7, swing) + rng.randf_range(-0.003, 0.003), 0.052, 0.12, 0.08, rng, false)
			if bar >= 4:
				_add_clap(mix, _t16(bar, 12, swing), 0.085, rng)
				_add_snare(mix, _t16(bar, 15, swing) + rng.randf_range(-0.003, 0.003), 0.062, -0.10, 0.10, rng, false)
		# 分解拨弦：2-3 小节 8 分，4 小节起 16 分，音符从和弦里取。
		if bar >= 2:
			if bar < 4:
				var pat8: Array = [0, 1, 2, 1, 3, 1, 2, 1]
				for step: int in range(8):
					var src: Array = half_a if step < 4 else half_b
					var nt: float = float(src[int(pat8[step]) % src.size()]) + 12.0
					var st: float = _t8(bar, step, swing) + rng.randf_range(-0.003, 0.003)
					_add_pluck(mix, tables, st, hz(nt), 0.066 * level, (0.30 if (step % 2) == 0 else -0.30),
							11.0, 0.24, 0.14)
			else:
				var pat16: Array = [0, 1, 2, 1, 3, 1, 2, 1, 0, 1, 2, 1, 3, 2, 1, 2]
				for step: int in range(16):
					var src: Array = half_a if step < 8 else half_b
					var nt: float = float(src[int(pat16[step]) % src.size()]) + 12.0
					var st: float = _t16(bar, step, swing) + rng.randf_range(-0.002, 0.002)
					_add_pluck(mix, tables, st, hz(nt), 0.060 * level, (0.32 if (step % 2) == 0 else -0.32),
							12.0, 0.20, 0.13)
		# 弦乐主旋律只在后半段进入，与顿奏错开在弱位。
		if bar >= 4 and bar < 7:
			var lead_events: Array = _combat_lead(bar, variant)
			for ev in lead_events:
				var st: float = t0 + float(ev[0]) * BEAT - PUSH + rng.randf_range(-0.003, 0.003)
				_add_lead(mix, tables, st, float(ev[2]) * BEAT * 0.92, float(ev[1]), 0.100 * level,
						-0.10, 0.30, true, "bowed", rng)
				_add_lead(mix, tables, st + 0.014, float(ev[2]) * BEAT * 0.86, float(ev[1]) + 12.0,
						0.030 * level, 0.26, 0.34, false, "saw", rng, 0.02, 0.10, 1.6)
		if bar == 0 or bar == 4:
			_add_crash(mix, t0, 0.085, rng, 0.26)
	_add_riser(mix, _t16(3, 8, swing), 1.0, 0.095, rng, 0.24, 240.0, 6400.0)
	# 最后一小节后半是空的：上升噪声把人推回第一小节，不靠整体断掉来提示循环。
	_add_riser(mix, _t16(7, 8, swing), 1.0, 0.115, rng, 0.28, 260.0, 7200.0)
	_add_crash(mix, _t16(7, 8, swing) + 0.02, 0.060, rng, 0.30, 3.4)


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


## 濒死：同一个 D 小调和声在低音区反复，但每小节都被半音滑移与三全音蚀刻：
## Dm - Dm(b5) - Dm(b2) - Dm，末小节 A7 逼回主。60 BPM 的 lub-dub 心跳、
## 秒针滴答、玻璃钟琴的扭曲旋律；下半段进 3+3+2 重音的脉冲弦乐与高音簇。
static func _render_critical(mix: Mix, tables: Dictionary, rng: RandomNumberGenerator, variant: int) -> void:
	var harmony: Array = _harmony("critical")
	var pads: Array = _pad_voicings(harmony, 50.0, 68.0)
	var cluster_tops: Array = [74.0, 75.0, 81.0]
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		var level: float = _arc(bar, 0.16, 0.12 if bar == 7 else 0.0)
		var half_a: Array = pads[bar][0]
		var half_b: Array = pads[bar][1]
		# 低音簇垫底：两半小节各自排列，半音移动听得出“移位”而不是重复。
		_add_ensemble(mix, tables, t0 - 0.02, 1.06, half_a, 0.084 * level, 0.55, 0.44, 0.14,
				"warm", 8.0, 0.60, rng, null, 0.36)
		_add_ensemble(mix, tables, t0 + 2.0 * BEAT - 0.01, 1.06, half_b, 0.078 * level, 0.50, 0.46, 0.14,
				"warm", 8.0, 0.60, rng, null, 0.38)
		# 濒死的低音留在 55-110 Hz 的低音区，不再整段掉进 30 Hz 的次声：
		# 那里既听不清（手机喇叭直接没有），也会把所有能量压到低频、把心跳吃掉。
		var root_note: float = float(harmony[bar * 2][0])
		_add_bass(mix, tables, t0, 1.98, root_note - (12.0 if root_note > 48.0 else 0.0), 0.118 * level, "soft")
		# 中音区压迫层：根音 + 五度 + 小调三度在三八度上叠开，从第 2 小节起把
		# 垫底和弦"压"成一层厚饼（这是濒死层的和声商标，结算层与探索层都没有）。
		if bar >= 2:
			var press: Array = [root_note, root_note + 7.0, root_note + 15.0,
					root_note + 12.0, root_note + 19.0]
			var pl: float = (0.026 + 0.006 * float(bar - 2)) * level
			_add_ensemble(mix, tables, t0 - 0.01, 1.98, press, pl, 0.45, 0.40, 0.20,
					"bowed", 8.0, 0.62, rng, null, 0.42)
		# 高音簇从第 4 小节起一格格顶上来。
		if bar >= 3:
			var amount: float = 0.016 + 0.010 * float(bar - 3)
			# 高音簇往下补一个八度与根音：簇音越挤越像压迫感，只堆高音会变成刺耳的细线。
			var cluster: Array = cluster_tops.duplicate()
			cluster.append(62.0)
			cluster.append(float(harmony[bar * 2][0]) + 24.0)
			_add_ensemble(mix, tables, t0, 2.06, cluster, amount, 0.70, 0.64, 0.05,
					"saw", 9.0, 0.66, rng, null, 0.48)
		# 60 BPM 心跳：每小节两次 lub-dub。
		for beat: float in [0.0, 2.0]:
			var ht: float = t0 + beat * BEAT + rng.randf_range(-0.006, 0.004)
			var strong: float = 1.0 if beat == 0.0 else 0.92
			_add_kick(mix, ht, 0.32 * strong, 0.60, rng, false, 0.16)
			_add_kick(mix, ht + 0.245, 0.185 * strong, 0.58, rng, false, 0.16)
		# 下半段 3+3+2 重音脉冲弦乐：重音落在 0/3/6/8，弱音填满，第六小节后加切分。
		if bar >= 3:
			var accent_steps: Array = [0, 3, 6, 8, 11, 14]
			for step: int in range(16):
				var accent: bool = accent_steps.has(step)
				if not accent and step % 2 == 1 and bar < 6:
					continue
				var pa: float = (0.090 if accent else 0.034) * level
				var st: float = _t16(bar, step, 0.5) + rng.randf_range(-0.003, 0.003)
				var pn: float = float(half_a[0]) if accent else float(half_b[0])
				_add_lead(mix, tables, st, 0.16, pn, pa, (-0.20 if accent else 0.18),
						0.18, false, "bowed", rng, 0.010, 0.045, 2.6)
		# 秒针：1 小节起 8 分滴答，5 小节起夹 16 分，逼近感逐小节增加。
		if bar >= 1:
			for step: int in [1, 3, 5, 7]:
				var st: float = _t8(bar, step, 0.5) + rng.randf_range(-0.002, 0.002)
				var ta: float = 0.022 + (0.010 if bar >= 4 else 0.0)
				var tf: float = 1174.66 if (step % 4) == 1 else 880.0
				_add_tick(mix, st, tf, ta, (0.30 if step == 1 else (-0.30 if step == 3 else 0.30)), 0.30, rng)
		if bar >= 4:
			for step: int in [7, 9, 15]:
				_add_tick(mix, _t16(bar, step, 0.5), 1396.9, 0.014, (0.36 if (step % 2) == 1 else -0.36), 0.34, rng)
		# 玻璃钟琴：5-8 小节的扭曲旋律，变体换后半句。
		if bar >= 4:
			var bells: Array = _critical_bells(bar, variant)
			for bi in range(bells.size()):
				var ev: Array = bells[bi]
				var st: float = t0 + float(ev[0]) * BEAT - PUSH + rng.randf_range(-0.004, 0.004)
				_add_bell(mix, tables, st, 1.75, hz(float(ev[1])), float(ev[2]) * level,
						(0.34 if (bi % 2) == 0 else -0.34), 3.5, 2.05, 2.0, 0.54)
	_add_riser(mix, _t16(3, 8, 0.5), 1.0, 0.050, rng, 0.32, 180.0, 3800.0)
	_add_riser(mix, _t16(7, 8, 0.5), 1.0, 0.090, rng, 0.34, 200.0, 5600.0)
	# 循环尾不断档：最后一小节的簇垫一直吊到 16 秒，再补一记高频气声与敲击，
	# 让尾部 50 ms 仍有能量，接回开头的镲与心跳时不会出现一段空白。
	var tail_t: float = float(BARS * BAR) - 0.62
	_add_ensemble(mix, tables, tail_t, 0.70, [74.0, 75.0, 81.0], 0.030, 0.62, 0.58, 0.04,
			"saw", 9.0, 0.70, rng, null, 0.50)
	_add_air(mix, float(BARS * BAR) - 0.90, 0.95, 0.020, 2350.0, 0.6, 0.9, rng, 0.30)
	_add_tick(mix, float(BARS * BAR) - 0.42, 1174.66, 0.026, 0.22, 0.30, rng)
	_add_tick(mix, float(BARS * BAR) - 0.19, 880.0, 0.020, -0.22, 0.30, rng)
	_add_crash(mix, 0.0, 0.040, rng, 0.40, 0.95)


static func _critical_bells(bar: int, variant: int) -> Array:
	var idx: int = posmod(variant, 3)
	if bar == 4:
		return [[2.0, 77.0, 0.088], [3.25, 76.0, 0.070]]
	if bar == 5:
		return [[1.5, 74.0, 0.082], [3.0, 69.0, 0.074]]
	if bar == 6:
		if idx == 1: return [[0.5, 74.0, 0.088], [1.5, 81.0, 0.082], [3.0, 75.0, 0.074]]
		return [[0.5, 75.0, 0.088], [2.0, 81.0, 0.082], [3.25, 77.0, 0.074]]
	if idx == 2:
		return [[0.5, 69.0, 0.078], [1.25, 74.0, 0.072], [2.25, 75.0, 0.076], [3.25, 76.0, 0.066]]
	return [[0.5, 76.0, 0.078], [1.75, 74.0, 0.072], [3.0, 69.0, 0.068]]


## 结算：C - F - G - C - Am - F - Gsus4 → G，I-IV-V-I 的收束。
## 前两小节只有垫底与低音，3 小节起进分解拨弦，4 小节起刷子与软底鼓，
## 6 小节起高音对位线，最后一小节停在一拍长的 G 上，留一拍空白再回循环。
static func _render_result(mix: Mix, tables: Dictionary, rng: RandomNumberGenerator, variant: int) -> void:
	var harmony: Array = _harmony("result")
	var pads: Array = _pad_voicings(harmony, 52.0, 76.0)
	var swing: float = 0.575
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		var level: float = _arc(bar, 0.12, 0.08 if bar == 7 else 0.0)
		var half_a: Array = pads[bar][0]
		var half_b: Array = pads[bar][1]
		var root: float = float(harmony[bar * 2][0])
		if bar == 7:
			# 最后一小节：前半是 Gsus4，后半落到 G，一拍长音收住。
			_add_ensemble(mix, tables, t0 - 0.02, 1.02, half_a, 0.088 * level, 0.30, 0.30, 0.06,
					"warm", 4.5, 0.58, rng, null, 0.26)
			# 后半小节的和声一直铺到循环点，收束不等于断掉。
			_add_ensemble(mix, tables, t0 + 1.0, 1.06, half_b, 0.094 * level, 0.26, 0.34, 0.06,
					"warm", 4.5, 0.58, rng, null, 0.28)
		else:
			_add_ensemble(mix, tables, t0 - 0.02, 1.06, half_a, 0.086 * level, 0.46, 0.42, 0.08,
					"warm", 4.5, 0.58, rng, null, 0.24)
			_add_ensemble(mix, tables, t0 + 2.0 * BEAT - 0.02, 1.08, half_b, 0.078 * level, 0.40, 0.46, 0.08,
					"warm", 4.5, 0.58, rng, null, 0.26)
		_add_air(mix, t0, 2.0, 0.016 * level, 1500.0 + 140.0 * float(posmod(bar, 3)), 0.8, 0.7, rng, 0.16)
		_add_bass(mix, tables, t0 + 0.006 + rng.randf_range(-0.004, 0.004), 0.94, root, 0.195 * level, "soft")
		_add_bass(mix, tables, t0 + 2.5 * BEAT + rng.randf_range(-0.004, 0.004), 0.56,
				root + (7.0 if bar % 4 == 3 else 0.0), 0.122 * level, "soft")
		if bar == 7:
			_add_bass(mix, tables, t0 + 3.0 * BEAT, 0.72, root, 0.100, "soft")
			_add_pluck(mix, tables, t0 + 4.0 * BEAT - 0.58, hz(root + 24.0), 0.044, 0.24, 3.4, 0.62, 0.40)
			_add_pluck(mix, tables, t0 + 4.0 * BEAT - 0.30, hz(root + 19.0), 0.034, -0.26, 3.4, 0.62, 0.40)
		# 高音对位线：6 小节起用弓弦声部在垫底之上唱一条长音线。
		if bar >= 5 and bar < 7:
			var top: float = _top_note(half_b)
			_add_ensemble(mix, tables, t0 + 0.5 * BEAT, 1.42, [top, top + 4.0], 0.030 * level,
					0.24, 0.30, 0.5, "bowed", 6.0, 0.60, rng, null, 0.42)
		# 电钢钟琴旋律：每小节一句，末音带一个高八度泛音。
		var melody: Array = _result_melody(bar, variant, half_a, half_b)
		for ev_i in range(melody.size()):
			var ev: Array = melody[ev_i]
			var st: float = t0 + float(ev[0]) * BEAT - PUSH + rng.randf_range(-0.004, 0.004)
			var dur_s: float = clampf(float(ev[2]) * BEAT * 2.0, 0.66, 1.45) if ev.size() > 2 else 1.1
			var midi_note: float = float(ev[1])
			_add_bell(mix, tables, st, dur_s, hz(midi_note), 0.070 * level,
					(-0.16 + 0.10 * float(ev_i % 3)), 2.0, 1.10, 3.2, 0.34)
			if ev_i == melody.size() - 1 and bar % 2 == 0:
				_add_bell(mix, tables, st + 0.015, 1.25, hz(midi_note + 12.0), 0.024,
						0.28, 3.0, 1.60, 2.1, 0.44)
		# 分解拨弦：3 小节起，八分音符，音符取当前半小节的和弦音。
		if bar >= 2:
			var pat: Array = [0, 1, 2, 3, 2, 1, 2, 3]
			for step: int in range(8):
				var src: Array = half_a if step < 4 else half_b
				var ai: int = (int(pat[step]) + bar + variant) % src.size()
				var nt: float = float(src[ai]) + 12.0
				var st: float = _t8(bar, step, swing) + rng.randf_range(-0.003, 0.003)
				_add_pluck(mix, tables, st, hz(nt), 0.038 * level,
						(0.32 if (step % 2) == 0 else -0.32), 4.6, 0.55, 0.26)
		# 刷子推进：3 小节起八分刷，4 小节起软底鼓，5 小节起刷军鼓。
		if bar >= 2:
			for step: int in range(8):
				if bar < 4 and (step % 2) == 0:
					continue
				var ha: float = 0.026 if (step % 2) == 0 else 0.017
				var st: float = _t8(bar, step, swing) + rng.randf_range(-0.005, 0.004)
				_add_hat(mix, st, ha * level, false, 0.28, 0.10, rng, 0.012)
		if bar >= 4:
			_add_kick(mix, t0 + 0.012, 0.096 * level, 0.86, rng, true, 0.05)
			_add_kick(mix, t0 + 2.5 * BEAT - 0.006, 0.058 * level, 0.86, rng, true, 0.05)
		if bar >= 4 and bar < 7:
			_add_snare(mix, _t8(bar, 2, swing), 0.033, -0.12, 0.20, rng, true)
			_add_snare(mix, _t8(bar, 6, swing), 0.036, 0.12, 0.20, rng, true)
		if bar == 0 or bar == 4:
			_add_crash(mix, t0, 0.030, rng, 0.36, 1.2)
	_add_riser(mix, float(BARS - 1) * BAR + 1.05, 0.9, 0.038, rng, 0.32, 300.0, 4200.0)
	# 循环末尾的呼吸声：从 15.2 秒一直淡到 16 秒，与开头的气垫自然衔接。
	_add_air(mix, float(BARS * BAR) - 0.85, 0.95, 0.020, 1900.0, 0.7, 0.9, rng, 0.26)


## 结算旋律：从当前和声里挑音，前半段向上收束，后半段落回主和弦。
static func _result_melody(bar: int, variant: int, half_a: Array, half_b: Array) -> Array:
	var top_a: float = _top_note(half_a)
	var top_b: float = _top_note(half_b)
	var mid_a: float = _inner_note(half_a, 1)
	var low_b: float = _bottom_note(half_b) + 12.0
	var idx: int = posmod(variant, 3)
	match bar:
		0: return [[1.0, top_a], [2.25, top_b], [3.5, top_a]]
		1: return [[0.5, top_a + 2.0], [1.75, top_a], [2.75, mid_a], [3.5, low_b]]
		2: return [[0.5, top_a], [1.25, top_b], [2.25, top_a + 2.0], [3.0, top_b]]
		3: return [[0.5, top_a], [1.25, top_b], [2.25, top_b + 2.0], [3.5, top_a + 5.0]]
		4:
			if idx == 1: return [[1.0, top_b], [2.0, top_a], [2.75, top_b + 2.0]]
			if idx == 2: return [[1.0, top_a + 2.0], [2.0, top_b], [2.75, top_b + 5.0]]
			return [[1.0, top_a], [2.0, top_b], [2.75, top_b + 2.0]]
		5: return [[0.5, top_a], [1.25, mid_a], [2.25, top_a - 2.0], [3.0, top_a + 3.0]]
		6: return [[0.5, top_a], [1.25, top_b], [2.25, top_a], [3.25, top_a - 2.0]]
		_:
			if idx == 1: return [[0.5, top_a + 2.0], [2.0, top_b + 2.0]]
			if idx == 2: return [[0.5, top_a], [2.0, top_b + 3.0]]
			return [[0.5, top_b], [2.0, top_a + 2.0]]


## 双路失谐波表合奏：用于垫底/铜管顿奏/高音簇。每个音一个双相位失谐对，
## 包络平滑起落，尾巴按取模回绕，所以循环点两侧的尾巴是连着的。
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


## 单音乐句：可带轻微颤音，左右轻微失谐。用于战斗弦乐主题、濒死脉冲与结算对位。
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


## 通鼓：相位累加的下滑正弦 + 极短噪声，用于战斗过门。
static func _add_tom(mix: Mix, start: float, amp: float, freq: float, pan: float,
		rng: RandomNumberGenerator) -> void:
	var count: int = int(0.26 * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var env: float = 1.0
	var env_step: float = exp(-13.0 * INV_RATE)
	var p_env: float = 1.0
	var p_step: float = exp(-18.0 * INV_RATE)
	var phase: float = 0.0
	var ri: int = maxi(1, int(0.018 * RATE))
	var rel_start: int = count - ri
	var prev: float = 0.0
	for i: int in range(count):
		var f: float = freq * (0.55 + 0.45 * p_env)
		phase += TAU_RATE * f
		var n: float = rng.randf_range(-1.0, 1.0)
		var hp: float = n - prev
		prev = n
		var v: float = (sin(phase) + hp * 0.20 * p_env) * env * amp
		if i >= rel_start:
			v *= float(count - i) / float(ri)
		var vl: float = v * gl
		var vr: float = v * gr
		larr[idx] += vl
		rarr[idx] += vr
		p_env *= p_step
		env *= env_step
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
	var ri: int = maxi(1, mini(int(0.012 * RATE), count / 4))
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


## 秒针滴答：高频正弦 + 极短包络，濒死层用来催迫。
static func _add_tick(mix: Mix, start: float, freq: float, amp: float, pan: float,
		send: float, rng: RandomNumberGenerator) -> void:
	var count: int = int(0.05 * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var phase: float = 0.0
	var inc: float = freq * TAU_RATE
	var env: float = 1.0
	var env_step: float = exp(-130.0 * INV_RATE)
	var prev: float = 0.0
	for i: int in range(count):
		phase += inc
		var n: float = rng.randf_range(-1.0, 1.0)
		var hp: float = n - prev
		prev = n
		var v: float = (sin(phase) * 0.8 + hp * 0.35) * env * amp
		var vl: float = v * gl
		var vr: float = v * gr
		larr[idx] += vl
		rarr[idx] += vr
		if send > 0.0:
			slarr[idx] += vl * send
			srarr[idx] += vr * send
		env *= env_step
		idx += 1
		if idx == FRAMES:
			idx = 0


## 空气感：带通噪声铺一层极低电平的“房间”，中心频率决定色调。
static func _add_air(mix: Mix, start: float, dur: float, amp: float, center: float,
		pan: float, send: float, rng: RandomNumberGenerator, click: float = 0.15) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var a1: float = 1.0 - exp(-TAU * center / float(RATE))
	var lp_l: float = 0.0
	var lp_r: float = 0.0
	var band_l: float = 0.0
	var band_r: float = 0.0
	var ai: int = maxi(1, int(click * RATE))
	var ri: int = maxi(1, int(click * 1.6 * RATE))
	var rel_start: int = count - ri
	for i: int in range(count):
		var env: float = 1.0
		if i < ai:
			env = float(i) / float(ai)
		if i >= rel_start:
			var r: float = float(count - i) / float(ri)
			env *= r * r * (3.0 - 2.0 * r)
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		lp_l += (nl - lp_l) * a1
		lp_r += (nr - lp_r) * a1
		band_l += (nl - lp_l - band_l) * 0.24
		band_r += (nr - lp_r - band_r) * 0.24
		var v_l: float = (lp_l * 0.6 + band_l * 0.9) * env * amp * gl
		var v_r: float = (lp_r * 0.6 + band_r * 0.9) * env * amp * gr
		larr[idx] += v_l
		rarr[idx] += v_r
		if send > 0.0:
			slarr[idx] += v_l * send
			srarr[idx] += v_r * send
		idx += 1
		if idx == FRAMES:
			idx = 0

## 上升噪声：带通中心从 lo 扫到 hi，线性升调 + 线性升幅，用来把循环接缝推回开头。
static func _add_riser(mix: Mix, start: float, dur: float, amp: float, rng: RandomNumberGenerator,
		pan: float, lo: float, hi: float) -> void:
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var lp_l: float = 0.0
	var lp_r: float = 0.0
	var band_l: float = 0.0
	var band_r: float = 0.0
	var ri: int = maxi(1, int(0.05 * RATE))
	var rel_start: int = count - ri
	for i: int in range(count):
		var t: float = float(i) / float(count)
		var center: float = lo * pow(hi / lo, t)
		var a1: float = 1.0 - exp(-TAU * center / float(RATE))
		var env: float = t * t
		if i >= rel_start:
			env *= float(count - i) / float(ri)
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		lp_l += (nl - lp_l) * a1
		lp_r += (nr - lp_r) * a1
		band_l += (nl - lp_l - band_l) * 0.22
		band_r += (nr - lp_r - band_r) * 0.22
		var v_l: float = band_l * env * amp * gl
		var v_r: float = band_r * env * amp * gr
		larr[idx] += v_l
		rarr[idx] += v_r
		slarr[idx] += v_l * 0.6
		srarr[idx] += v_r * 0.6
		idx += 1
		if idx == FRAMES:
			idx = 0


## 镲片：多路失谐高频正弦叠噪声，衰减长，是循环接缝的落点。
static func _add_crash(mix: Mix, start: float, amp: float, rng: RandomNumberGenerator,
		pan: float, decay: float = 2.2) -> void:
	var count: int = int((0.15 + 1.75 / decay) * RATE)
	var idx: int = _idx(start)
	var larr: PackedFloat32Array = mix.l
	var rarr: PackedFloat32Array = mix.r
	var slarr: PackedFloat32Array = mix.sl
	var srarr: PackedFloat32Array = mix.sr
	var ang: float = (pan + 1.0) * PI * 0.25
	var gl: float = cos(ang) * 1.41421356
	var gr: float = sin(ang) * 1.41421356
	var env: float = 1.0
	var env_step: float = exp(-decay * INV_RATE)
	var parts: Array = [744.0, 1108.0, 1481.0, 2217.0, 2963.0, 4441.0, 5905.0]
	var phases: Array = []
	for k: int in range(parts.size()):
		phases.append(rng.randf() * TAU)
	var ri: int = maxi(1, int(0.12 * RATE))
	var rel_start: int = count - ri
	var prev_l: float = 0.0
	var prev_r: float = 0.0
	for i: int in range(count):
		var s: float = 0.0
		for k: int in range(parts.size()):
			var f: float = float(parts[k])
			var ph: float = float(phases[k]) + TAU * f * float(i) * INV_RATE
			s += sin(ph) * (1.0 / (1.0 + 0.35 * float(k)))
		var nl: float = rng.randf_range(-1.0, 1.0)
		var nr: float = rng.randf_range(-1.0, 1.0)
		var hl: float = nl - prev_l
		prev_l = nl
		var hr: float = nr - prev_r
		prev_r = nr
		var e: float = env
		if i >= rel_start:
			e *= float(count - i) / float(ri)
		var v_l: float = (s * 0.10 + hl * 0.55) * e * amp * gl
		var v_r: float = (s * 0.10 + hr * 0.55) * e * amp * gr
		larr[idx] += v_l
		rarr[idx] += v_r
		slarr[idx] += (v_l + v_r) * 0.5 * 0.35
		srarr[idx] += (v_l + v_r) * 0.5 * 0.35
		env *= env_step
		idx += 1
		if idx == FRAMES:
			idx = 0


## 侧链包络：每个底鼓时间点给出一次下压，再指数回弹，回到 1.0 为止。
## 返回的数组与整段等长，所以任何音符都能按帧索引查表。
static func _make_duck(times: Array, depth: float, release: float) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(FRAMES)
	for i: int in range(FRAMES):
		out[i] = 1.0
	if times.is_empty() or depth <= 0.0:
		return out
	var step: float = exp(-INV_RATE / maxf(release, 0.005))
	var floor_level: float = 1.0 - depth
	for t in times:
		var head: int = _idx(float(t))
		var level: float = floor_level
		var tail: int = int(release * 5.0 * RATE)
		for k: int in range(tail):
			var i: int = (head + k) % FRAMES
			if level > out[i]:
				out[i] = level
			level = 1.0 - (1.0 - level) * step
			if level >= 0.999:
				break
	return out


## 环形混响：两组互补延迟线交叉反馈，尾巴按取模回绕，所以循环点两侧的音尾相同。
static func _apply_ambience(mix: Mix, amount: float) -> void:
	if amount <= 0.0:
		return
	var d1: int = int(0.083 * RATE)
	var d2: int = int(0.127 * RATE)
	var d3: int = int(0.211 * RATE)
	var l: PackedFloat32Array = mix.l
	var r: PackedFloat32Array = mix.r
	var sl: PackedFloat32Array = mix.sl
	var sr: PackedFloat32Array = mix.sr
	for i: int in range(FRAMES):
		var i1: int = (i - d1 + FRAMES) % FRAMES
		var i2: int = (i - d2 + FRAMES) % FRAMES
		var i3: int = (i - d3 + FRAMES) % FRAMES
		var wet_l: float = (sl[i1] * 0.34 + sr[i3] * 0.26 + sl[i] * 0.12)
		var wet_r: float = (sr[i2] * 0.34 + sl[i3] * 0.26 + sr[i] * 0.12)
		l[i] += wet_l * amount
		r[i] += wet_r * amount


## 输出：环形一阶高通去直流，按 TARGET_RMS 归一，软拐限幅后转 16 位双声道。
static func _to_stream(mix: Mix) -> AudioStreamWAV:
	var l: PackedFloat32Array = mix.l
	var r: PackedFloat32Array = mix.r
	var a: float = 1.0 - exp(-TAU * 26.0 / float(RATE))
	var px: float = 0.0
	var py: float = 0.0
	for i: int in range(FRAMES):
		var x: float = l[i]
		var y: float = x - px + 0.9995 * py
		px = x
		py = y
		l[i] = y
		x = r[i]
		y = x - px + 0.9995 * py
		px = x
		py = y
		r[i] = y
	var sum: float = 0.0
	for i: int in range(FRAMES):
		sum += l[i] * l[i] + r[i] * r[i]
	var rms: float = sqrt(sum / float(FRAMES * 2))
	var gain: float = MASTER_GAIN * (TARGET_RMS / maxf(rms, 0.000001))
	var data := PackedByteArray()
	data.resize(FRAMES * CHANNELS * 2)
	var knee: float = LIMIT_KNEE
	var span: float = 1.0 - knee
	var w: int = 0
	for i: int in range(FRAMES):
		var vl: float = l[i] * gain
		var vr: float = r[i] * gain
		var al: float = absf(vl)
		if al > knee:
			vl = signf(vl) * (knee + span * tanh((al - knee) / span))
		var ar: float = absf(vr)
		if ar > knee:
			vr = signf(vr) * (knee + span * tanh((ar - knee) / span))
		data.encode_s16(w, clampi(int(vl * 32767.0), -32768, 32767))
		w += 2
		data.encode_s16(w, clampi(int(vr * 32767.0), -32768, 32767))
		w += 2
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.stereo = CHANNELS == 2
	stream.data = data
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = FRAMES
	return stream
