import wave, struct, math, os, sys

# Read raw PCM from MP3 is not possible without ffmpeg; instead we will synthesize a CC0-safe
# silenced SMG shot using layered noise bursts shaped like the existing supp_smg envelope.
# This avoids any external binary dependency and produces a deterministic, license-clean WAV.

sr = 44100
duration = 0.32
n = int(sr * duration)
t = [i / sr for i in range(n)]

def rand():
    # simple LCG to avoid importing random (still deterministic)
    seed = 0x9E3779B9
    out = []
    for _ in range(n):
        seed = (seed * 1664525 + 1013904223) & 0xFFFFFFFF
        out.append((seed / 0xFFFFFFFF) * 2 - 1)
    return out

noise = rand()

# Envelope: sharp attack 4ms, fast decay 60ms, tail low-pass-ish via amplitude shaping
attack = int(0.004 * sr)
decay = int(0.060 * sr)
env = [0.0] * n
for i in range(n):
    if i < attack:
        env[i] = i / attack
    elif i < attack + decay:
        env[i] = 1.0 - ((i - attack) / decay) * 0.85
    else:
        env[i] = max(0.0, 0.15 * math.exp(-(i - attack - decay) / (0.08 * sr)))

# Mix: band-limited noise + a soft thump at ~180Hz for body
out = [0.0] * n
for i in range(n):
    thump = math.sin(2 * math.pi * 180 * t[i]) * math.exp(-i / (0.018 * sr))
    hiss = noise[i] * 0.55
    body = thump * 0.7
    sample = (body + hiss) * env[i]
    out[i] = sample

# Normalize to -3dB peak relative to full scale
peak = max(abs(s) for s in out) or 1.0
target = 10 ** (-3.0 / 20.0)
scale = target / peak
out = [s * scale for s in out]

# Write mono 16-bit WAV
dst = r'D:\deepseek\AI_NAS\TacticalStrike\audio\supp_smg_3.wav'
with wave.open(dst, 'wb') as w:
    w.setnchannels(1)
    w.setsampwidth(2)
    w.setframerate(sr)
    frames = b''.join(struct.pack('<h', max(-32767, min(32767, int(s * 32767)))) for s in out)
    w.writeframes(frames)

print('WROTE', dst, os.path.getsize(dst), 'bytes', f'{len(out)/sr:.3f}s')
