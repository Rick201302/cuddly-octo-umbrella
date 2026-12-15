extends RefCounted

## 程序化音乐合成器：按情绪现场算出一段 16 秒（8 小节 @120 BPM）的无缝循环。
##
## 设计取舍：
## - 不做「一段低频 drone 循环」，那是嗡鸣不是音乐；这里按 120 BPM 的 8 小节乐句
##   合成垫底和弦、贝斯、打击与点缀，四种情绪各有自己的和声与节奏型。
## - 循环长度取 16 秒 = 8 小节整，所有音符尾音按取模写回缓冲区，
##   循环点不会有断音，也不需要淡入淡出对齐。
## - 合成频率 22.05 kHz、单声道、16 位：16 秒约 700 KB，一层一段，
##   四层合计不到 3 MB，换来的是打开游戏就能听，不依赖任何外部素材。
## - 每层生成时用随机种子抖动音量与个别音符位置，所以每次进同一情绪，
##   乐句不完全一样；真正的换曲由 music_director 按玩家状态交叉淡入。

const RATE := 22050
const BPM := 120.0
const BEAT := 60.0 / BPM
const BAR := BEAT * 4.0
const BARS := 8
const LENGTH := BAR * float(BARS)
const FRAMES := int(RATE * LENGTH)
## 循环内的写法总幅度，留头顶空间给 director 的层间叠放。
const MASTER_GAIN := 0.62


## MIDI 音高转频率。
static func hz(midi: float) -> float:
	return 440.0 * pow(2.0, (midi - 69.0) / 12.0)


## 生成一层情绪的音乐循环。variant 只影响随机抖动，不影响调性与速度。
static func build(mood: String, variant: int = 0) -> AudioStreamWAV:
	var rng := RandomNumberGenerator.new()
	rng.seed = hash(mood) * 7919 + variant * 104729
	var buf := PackedFloat32Array()
	buf.resize(FRAMES)
	match mood:
		"combat":
			_render_combat(buf, rng)
		"critical":
			_render_critical(buf, rng)
		"result":
			_render_result(buf, rng)
		_:
			_render_explore(buf, rng)
	return _to_stream(buf)


## 探索：Am - F - C - G，慢垫底 + 零星贝斯 + 高音铃。没有鼓，适合潜行。
static func _render_explore(buf: PackedFloat32Array, rng: RandomNumberGenerator) -> void:
	var chords: Array = [
		[45.0, 57.0, 60.0, 64.0],
		[41.0, 53.0, 57.0, 60.0],
		[48.0, 55.0, 60.0, 64.0],
		[43.0, 55.0, 59.0, 62.0],
	]
	for bar: int in range(BARS):
		var chord: Array = chords[bar % chords.size()]
		var t0: float = float(bar) * BAR
		var swell: float = 0.85 + 0.15 * sin(float(bar) * 1.1)
		for note in chord:
			_add_tone(buf, t0, BAR * 1.05, hz(float(note) + 12.0), 0.085 * swell, 0.9, 1.6, 2, 0.0)
		_add_pluck(buf, t0, hz(float(chord[0])), 0.30, 0.55)
		_add_pluck(buf, t0 + BEAT * 2.5, hz(float(chord[0])), 0.24, 0.50)
		if bar % 2 == 0:
			var pick: float = float(chord[1 + int(rng.randi() % (chord.size() - 1))])
			_add_tone(buf, t0 + BEAT * 3.0, 2.2, hz(pick + 24.0), 0.075, 2.4, 1.2, 2, 0.0)


## 战斗：Am - F - G - Am，八分贝斯推进 + 4/4 鼓 + 短促铜管和弦。
static func _render_combat(buf: PackedFloat32Array, rng: RandomNumberGenerator) -> void:
	var chords: Array = [
		[45.0, 57.0, 60.0, 64.0],
		[41.0, 53.0, 57.0, 60.0],
		[43.0, 55.0, 59.0, 62.0],
		[45.0, 57.0, 60.0, 64.0],
	]
	for bar: int in range(BARS):
		var chord: Array = chords[bar % chords.size()]
		var t0: float = float(bar) * BAR
		for note in chord:
			_add_tone(buf, t0, BEAT * 0.9, hz(float(note) + 12.0), 0.075, 3.2, 1.1, 3, 0.35)
		for step: int in range(8):
			var octave: float = 0.0 if step % 2 == 0 else 12.0
			var amp: float = 0.20 if step % 4 == 0 else 0.13
			_add_pluck(buf, t0 + BEAT * 0.5 * float(step), hz(float(chord[0]) + octave), amp, 0.24)
		_add_kick(buf, t0 + BAR * 0.0, 0.55)
		_add_kick(buf, t0 + BAR * 0.5, 0.42)
		_add_snare(buf, t0 + BEAT * 1.0, 0.26, rng)
		_add_snare(buf, t0 + BEAT * 3.0, 0.30, rng)
		for step: int in range(8):
			_add_hat(buf, t0 + BEAT * 0.5 * float(step), 0.055 if step % 2 == 0 else 0.035, rng)


## 濒死：Am 加三全音簇，心跳底鼓 + 高频颤音弦，没有和声推进，稳在原地。
static func _render_critical(buf: PackedFloat32Array, rng: RandomNumberGenerator) -> void:
	for bar: int in range(BARS):
		var t0: float = float(bar) * BAR
		_add_tone(buf, t0, BAR * 1.02, hz(45.0), 0.16, 0.35, 1.0, 1, 0.0)
		_add_tone(buf, t0, BAR * 1.02, hz(58.0), 0.085, 0.30, 1.0, 2, 0.0)
		_add_tone(buf, t0, BAR * 1.02, hz(64.0), 0.070, 0.30, 1.0, 2, 0.0)
		_add_kick(buf, t0, 0.60)
		_add_kick(buf, t0 + BEAT * 0.62, 0.34)
		for step: int in range(16):
			var amp: float = (0.030 + 0.020 * float(step % 4 == 0)) * (0.8 + 0.2 * rng.randf())
			_add_tone(buf, t0 + BEAT * 0.25 * float(step), BEAT * 0.22,
					hz(76.0), amp, 14.0, 1.0, 1, 0.0)


## 结算：C - F - G - C 大调，暖垫底 + 铃铛分解，不给鼓，听感是放松下来。
static func _render_result(buf: PackedFloat32Array, rng: RandomNumberGenerator) -> void:
	var chords: Array = [
		[48.0, 60.0, 64.0, 67.0],
		[41.0, 53.0, 57.0, 60.0],
		[43.0, 55.0, 59.0, 62.0],
		[48.0, 60.0, 64.0, 67.0],
	]
	for bar: int in range(BARS):
		var chord: Array = chords[bar % chords.size()]
		var t0: float = float(bar) * BAR
		for note in chord:
			_add_tone(buf, t0, BAR * 1.02, hz(float(note) + 12.0), 0.075, 0.55, 1.4, 2, 0.0)
		for step: int in range(4):
			var note: float = float(chord[step % chord.size()])
			var lift: float = 12.0 if bar == BARS - 1 else 0.0
			_add_tone(buf, t0 + BEAT * float(step), 1.6,
					hz(note + 24.0 + lift), 0.055 * (0.85 + 0.15 * rng.randf()), 2.2, 1.0, 2, 0.0)


## 一段带包络的音：harmonics 决定音色（1=正弦，2-3 加泛音）。
## decay 是衰减系数，越大越短；drive 大于 0 时给泛音加软削顶，做铜管质感。
static func _add_tone(buf: PackedFloat32Array, start: float, dur: float, freq: float,
		amp: float, decay: float, attack: float, harmonics: int, drive: float) -> void:
	var begin: int = int(start * RATE)
	var count: int = int(dur * RATE)
	if count <= 0 or amp <= 0.0:
		return
	var attack_frames: float = maxf(attack * RATE, 1.0)
	var norm: float = 1.0
	for h: int in range(2, harmonics + 1):
		norm += 1.0 / float(h * h)
	norm = 1.0 / norm
	for i: int in range(count):
		var t: float = float(i) / RATE
		var env: float = exp(-decay * t)
		var att: float = clampf(float(i) / attack_frames, 0.0, 1.0)
		var tail: float = clampf((dur - t) / 0.06, 0.0, 1.0)
		var v: float = 0.0
		for h: int in range(1, harmonics + 1):
			v += sin(TAU * freq * float(h) * t) / float(h * h)
		v *= norm * env * att * tail * amp
		if drive > 0.0:
			v = v / (1.0 + drive) + drive * 0.25 * sin(TAU * freq * t)
		_write(buf, begin + i, v)


## 拨弦：正弦 + 快速指数衰减，用于贝斯。
static func _add_pluck(buf: PackedFloat32Array, start: float, freq: float, amp: float, decay: float) -> void:
	var count: int = int(0.45 * RATE)
	var begin: int = int(start * RATE)
	for i: int in range(count):
		var t: float = float(i) / RATE
		var env: float = exp(-decay * t * 8.0) * clampf(t / 0.004, 0.0, 1.0)
		var v: float = sin(TAU * freq * t) + 0.30 * sin(TAU * freq * 2.0 * t)
		_write(buf, begin + i, v * env * amp * 0.6)


## 底鼓：频率从 110 Hz 快速滑落到 48 Hz，配合短包络。
static func _add_kick(buf: PackedFloat32Array, start: float, amp: float) -> void:
	var count: int = int(0.30 * RATE)
	var begin: int = int(start * RATE)
	var phase: float = 0.0
	for i: int in range(count):
		var t: float = float(i) / RATE
		var f: float = lerpf(110.0, 48.0, clampf(t / 0.05, 0.0, 1.0))
		phase += TAU * f / RATE
		var env: float = exp(-10.0 * t) * clampf(t / 0.002, 0.0, 1.0)
		_write(buf, begin + i, sin(phase) * env * amp)


## 军鼓：白噪声 + 一点 190 Hz 鼓身，衰减快。
static func _add_snare(buf: PackedFloat32Array, start: float, amp: float, rng: RandomNumberGenerator) -> void:
	var count: int = int(0.22 * RATE)
	var begin: int = int(start * RATE)
	for i: int in range(count):
		var t: float = float(i) / RATE
		var env: float = exp(-18.0 * t)
		var noise: float = rng.randf_range(-1.0, 1.0)
		var body: float = sin(TAU * 190.0 * t) * 0.35
		_write(buf, begin + i, (noise * 0.7 + body) * env * amp)


## 踩镲：高频噪声，极短。
static func _add_hat(buf: PackedFloat32Array, start: float, amp: float, rng: RandomNumberGenerator) -> void:
	var count: int = int(0.07 * RATE)
	var begin: int = int(start * RATE)
	var prev: float = 0.0
	for i: int in range(count):
		var t: float = float(i) / RATE
		var noise: float = rng.randf_range(-1.0, 1.0)
		var hp: float = noise - prev
		prev = noise
		_write(buf, begin + i, hp * exp(-60.0 * t) * amp)


## 写入并取模：音符尾巴绕回缓冲区开头，循环点自然衔接。
static func _write(buf: PackedFloat32Array, index: int, value: float) -> void:
	var i: int = index % FRAMES
	if i < 0:
		i += FRAMES
	buf[i] += value


## 归一化到固定响度并转成 AudioStreamWAV；超峰做软削顶，避免削出方波。
static func _to_stream(buf: PackedFloat32Array) -> AudioStreamWAV:
	var peak: float = 0.0001
	for i: int in range(FRAMES):
		peak = maxf(peak, absf(buf[i]))
	var gain: float = MASTER_GAIN / peak
	var bytes: PackedByteArray = PackedByteArray()
	bytes.resize(FRAMES * 2)
	for i: int in range(FRAMES):
		var v: float = buf[i] * gain
		v = v / (1.0 + absf(v))
		var sample: int = int(clampf(v, -1.0, 1.0) * 32767.0)
		bytes[i * 2] = sample & 0xFF
		bytes[i * 2 + 1] = (sample >> 8) & 0xFF
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.stereo = false
	stream.data = bytes
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_begin = 0
	stream.loop_end = FRAMES
	return stream
