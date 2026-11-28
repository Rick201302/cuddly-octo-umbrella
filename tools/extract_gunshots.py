"""把连续枪声录音切成单发。

用法: python -I extract_gunshots.py <源目录> <输出目录>
只读取 wav 数据，不执行任何外部内容。
"""

import array
import os
import sys
import wave

SOURCES = {
    "cz": "pistol",
    "sks": "rifle",
    "mosin": "sniper",
    "shotty": "shotgun",
}

# 自动武器射速快，单发必须截短，否则会叠成噪音。
MAX_SECONDS = 0.35
FADE_SECONDS = 0.12


def read_mono(path):
    with wave.open(path, "rb") as w:
        channels = w.getnchannels()
        width = w.getsampwidth()
        rate = w.getframerate()
        raw = w.readframes(w.getnframes())
    if width != 2:
        raise ValueError("only 16-bit wav supported: %s" % path)
    data = array.array("h")
    data.frombytes(raw)
    if channels > 1:
        mono = array.array("h", [0]) * (len(data) // channels)
        for i in range(len(mono)):
            total = 0
            base = i * channels
            for c in range(channels):
                total += data[base + c]
            mono[i] = int(total / channels)
        data = mono
    return data, rate


def find_segments(data, rate):
    peak = 0
    for x in data:
        ax = abs(x)
        if ax > peak:
            peak = ax
    if peak == 0:
        return []
    threshold = peak * 0.12
    gap = int(rate * 0.18)
    segments = []
    start = None
    silence = 0
    for i, x in enumerate(data):
        if abs(x) > threshold:
            if start is None:
                start = i
            silence = 0
        elif start is not None:
            silence += 1
            if silence > gap:
                segments.append((start, i - silence))
                start = None
                silence = 0
    if start is not None:
        segments.append((start, len(data) - 1))
    return segments


def trim_and_fade(seg, rate):
    limit = int(rate * MAX_SECONDS)
    if len(seg) > limit:
        seg = seg[:limit]
    fade = min(len(seg), int(rate * FADE_SECONDS))
    total = len(seg)
    for i in range(fade):
        idx = total - fade + i
        seg[idx] = int(seg[idx] * (1.0 - i / fade))
    return seg


def write_wav(path, data, rate):
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(data.tobytes())


def main():
    if len(sys.argv) != 3:
        print("usage: extract_gunshots.py <src_dir> <out_dir>")
        return 1
    src_dir, out_dir = sys.argv[1], sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)

    for base, out_name in SOURCES.items():
        path = os.path.join(src_dir, base + ".wav")
        if not os.path.exists(path):
            print("missing:", path)
            continue
        data, rate = read_mono(path)
        segments = find_segments(data, rate)
        print("%s: %d segments, %d Hz, %.1fs" % (base, len(segments), rate, len(data) / rate))

        used = 0
        for start, end in segments:
            length = end - start
            # 太短的是噪声，太长的是混响尾巴，都跳过。
            if length < rate * 0.03 or length > rate * 1.5:
                continue
            if used >= 4:
                break
            pad = int(rate * 0.05)
            a = max(0, start - pad)
            b = min(len(data) - 1, end + pad)
            seg = data[a:b + 1]

            seg = trim_and_fade(seg, rate)
            out_path = os.path.join(out_dir, "%s_shot_%d.wav" % (out_name, used + 1))
            write_wav(out_path, seg, rate)
            print("  %s  %.2fs" % (out_path, len(seg) / rate))
            used += 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
