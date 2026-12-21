"""从 Free Firearm Sound Library (CC0) 的 Prepared SFX 轨里为每把枪切一条单发录音。

来源: https://github.com/buddingmonkey/FreeFirearmsSFXLibrary (CC0 1.0, Ben Jaszczak)
用法: python tools/build_gun_sounds_ffsl.py <prepared_dir> <out_dir>
  prepared_dir 里是 56 条 Prepared SFX wav，文件名把路径的 "/" 换成 "__"
  （如 "AK-47__C_28P.wav"）。脚本只读 wav，不执行任何外部内容。

规则:
- 一把枪只对应一条 take、只切其中一发（39 把枪的 (目录, take) 互不重复）。
- 2ms RMS 包络找发声簇；同一发后 0.5 秒内的次峰（回声/枪机）随首发一起保留，
  不会被当成第二发；auto 选电平最接近中位且尾音完整的一发；
  只有两把 AK（ak74m/ak12）取自点射的最后一发。
- 起音帧前留 4ms，尾音截到低于 max(噪声+12dB, 峰值-50dB) 后 35ms，最长 1.35s、最短 0.6s；
  40ms 淡出、2ms 淡入；自写带限 sinc 重采样 96kHz/24bit/stereo -> 44.1kHz/16bit/mono PCM；
  pitch<1 的枪在重采样时直接降调。
- 响度：前 200ms RMS 目标 -20 dBFS，把近距离/压缩过的过响轨压下来（gain 取
  min(RMS 增益, 峰值增益)）；峰值上限 -1 dBFS，本来就更轻的样本不硬抬。
"""
import math
import os
import sys
import wave

import numpy as np

SRC_SR = 96000
OUT_SR = 44100
PEAK_DBFS = -1.0
MAX_TAIL = 1.35
FADE_IN = 0.002
FADE_OUT = 0.040
TARGET_RMS_DB = -20.0  # 前 200ms RMS 目标（dBFS），仅用于压低过响的样本

# gun_id: (Prepared SFX 目录, take, 选发方式, 音高系数)
# 选发方式 auto=自动挑电平最接近中位且尾音完整的一发 / 数字=0 起的发簇序号 /
# "last_burst"=最后一个连发点射的最后一发。
MAP = {
    # ---- 步枪 / 精确射手 / 狙击 / 机枪 ----
    "ar15":   ("AR-15", "D_24P", "auto", 1.0),
    "akm":    ("AK-47", "C_31P", "auto", 1.0),
    "ak74":   ("AK-47", "C_34P", 2, 1.0),
    "scar_l": ("SKS", "U_19P", "auto", 1.0),
    "g36c":   ("Marlin 336", "I_17P", "auto", 1.0),
    "dmr":    ("1917", "B_16P", "auto", 1.0),
    "svd":    ("Mosin Nagant", "M_21P", "auto", 1.0),
    "m110":   ("Arisaka", "E_18P", "auto", 1.0),
    "m24":    ("Tikka", "W_24P", "auto", 0.94),
    "m249":   ("PPSh", "P_30P", "auto", 0.82),
    "rpk":    ("SKS", "U_14P", "auto", 1.0),
    "hk416":  ("AR-15", "D_32P", "auto", 1.0),
    "mcx":    ("Savage 10 .300 Blackout", "T_27P", "auto", 1.0),
    "fal":    ("Arisaka", "E_25P", "auto", 1.0),
    "smg":    ("Carl Gustav M45", "G_20P", "auto", 1.0),
    "mp7":    ("PPSh", "P_22P", "auto", 1.0),
    "m4s90":  ("Nova", "O_17P", "auto", 1.0),
    "aa12":   ("CD", "H_16P", "auto", 1.0),
    "hk416x": ("Savage 10 .300 Blackout", "T_17P", "auto", 1.0),
    "dmrx":   ("1917", "B_24P", "auto", 1.0),
    "ump45x": ("PPSh", "P_18P", "auto", 0.90),
    "ash12":  ("PPSh", "P_34P", "auto", 0.80),
    "spas12": ("Model 12", "K_17P", "auto", 1.0),
    "m40a5":  ("Tikka", "W_29P", "auto", 1.0),
    "pistol": ("Walther PPQ", "X_31P", "auto", 1.0),
    "glock17": ("Walther PPQ", "X_39P", "auto", 1.0),
    "m1911":  ("1911", "A_34P", "auto", 1.0),
    "p320":   ("Bersa", "F_41P", "auto", 0.95),
    "deagle": ("1911", "A_42P", "auto", 0.84),
    "ak47":   ("AK-47", "C_28P", "auto", 1.0),
    "ak74m":  ("AK-47", "C_27P", "last_burst", 0.98),
    "ak12":   ("AK-47", "C_36P", "last_burst", 0.97),
    "qbz95":  ("Marlin 336", "I_22P", "auto", 1.0),
    "qjb95":  ("PPSh", "P_32P", "auto", 0.86),
    "qbz191": ("Model 1894", "L_17P", "auto", 1.0),
    "qbz192": ("Model 1894", "L_23P", "auto", 1.0),
    "qbu191": ("Mosin Nagant", "M_26P", "auto", 1.0),
    "vector": ("PPSh", "P_16P", "auto", 0.95),
    "ump45":  ("Carl Gustav M45", "G_31P", "auto", 1.0),
}


def load_96k(path):
    with wave.open(path, "rb") as w:
        ch, sw, sr, n = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        raw = w.readframes(n)
    if sr != SRC_SR or sw != 3:
        raise ValueError("expected 96kHz 24-bit: %s (sr=%d sw=%d)" % (path, sr, sw))
    b = np.frombuffer(raw, dtype=np.uint8).reshape(-1, 3).astype(np.int32)
    v = b[:, 0] | (b[:, 1] << 8) | (b[:, 2] << 16)
    v = np.where(v >= 0x800000, v - 0x1000000, v).astype(np.float32) / 8388608.0
    if ch > 1:
        v = v.reshape(-1, ch).mean(axis=1)
    return v


def frame_env(x, sr, hop_s=0.002):
    hop = int(sr * hop_s)
    nb = len(x) // hop
    blocks = x[: nb * hop].reshape(nb, hop)
    env = np.sqrt((blocks.astype(np.float64) ** 2).mean(axis=1)).astype(np.float32)
    db = 20.0 * np.log10(np.maximum(env, 1e-7))
    return env, db, hop


def detect_clusters(x, sr):
    env, db, hop = frame_env(x, sr)
    nb = len(db)
    noise = float(np.percentile(db, 20))
    thr = max(noise + 22.0, -22.0)
    above = db > thr
    groups = []  # (start_frame, end_frame, peak_frame, peak_db)
    i = 0
    merge_gap = int(0.05 / (hop / sr))
    while i < nb:
        if not above[i]:
            i += 1
            continue
        j = i
        while j < nb and (above[j] or (j + 1 < nb and above[j + 1])):
            j += 1
        if j - i >= 3:
            k = i + int(np.argmax(env[i:j]))
            groups.append([i, j, k, float(20.0 * np.log10(max(env[k], 1e-7)))])
        i = j
    merged = []
    for g in groups:
        if merged and g[0] - merged[-1][1] < merge_gap:
            merged[-1][1] = g[1]
            if g[2] > merged[-1][2]:
                merged[-1][2], merged[-1][3] = g[2], g[3]
        else:
            merged.append(list(g))
    # 0.5s 内的起音归为同一发（首发+回声/枪机），超过 0.5s 才算下一发
    clusters = []
    split_gap = int(0.5 / (hop / sr))
    for g in merged:
        if clusters and g[0] - clusters[-1][-1][1] < split_gap:
            clusters[-1].append(g)
        else:
            clusters.append([g])
    return clusters, env, db, hop, noise


def group_onset_sample(x, g, env, hop, sr):
    """起音帧是 RMS 首次越过阈值的 2ms 帧，往前留 4ms pre-roll。"""
    return max(0, g[0] * hop - int(0.004 * sr))


def resample_pitch(x, sr_in, sr_out, pitch):
    """带限窗函数 sinc 重采样，并把 pitch<1 的枪压低（时长相应变长）。"""
    if len(x) < 8:
        return x.astype(np.float32)
    step = (sr_in / sr_out) / pitch
    n_out = int(math.floor((len(x) - 1) / step))
    pos = np.arange(n_out, dtype=np.float64) * step
    i0 = np.floor(pos).astype(np.int64)
    frac = pos - i0
    half = 24
    fc = 0.5 * (sr_out / sr_in) * 0.94  # 相对输入采样率的截止（cycles/sample）
    ks = np.arange(-half, half + 1, dtype=np.float64)
    acc = np.zeros(n_out, dtype=np.float64)
    for k in ks:
        idx = i0 + int(k)
        valid = (idx >= 0) & (idx < len(x))
        d = k - frac
        h = np.sinc(2.0 * fc * d) * (2.0 * fc)
        w = np.i0(8.0 * np.sqrt(np.clip(1.0 - (d / (half + 1)) ** 2, 0.0, 1.0))) / np.i0(8.0)
        acc[valid] += x[idx[valid]] * (h * w)[valid]
    return acc.astype(np.float32)


def build_one(gun, src_dir, out_dir):
    folder, take, mode, pitch = MAP[gun]
    path = os.path.join(src_dir, folder + "__" + take + ".wav")
    x = load_96k(path)
    sr = SRC_SR
    clusters, env, db, hop, noise = detect_clusters(x, sr)
    if not clusters:
        raise ValueError("no shot in " + path)
    info = []
    for ci, cl in enumerate(clusters):
        cond = cl[0]
        onset = group_onset_sample(x, cond, env, hop, sr) / sr
        info.append({"i": ci, "n": len(cl), "t": onset, "peak": max(g[3] for g in cl)})
    # 选择发簇 / 发内最后一个起音
    if mode == "last_burst":
        cl = clusters[-1]
        g = cl[-1]
        onset = group_onset_sample(x, g, env, hop, sr)
        s0 = onset
        onset_t = s0 / sr
        end_limit = len(x)
        picked_desc = "cluster%d(last of %d)" % (len(clusters) - 1, len(cl))
    else:
        if isinstance(mode, int):
            ci = min(mode, len(clusters) - 1)
        else:
            peaks = np.array([it["peak"] for it in info])
            med = float(np.median(peaks))
            best, best_score = None, None
            for ci, it in enumerate(info):
                nxt = info[ci + 1]["t"] if ci + 1 < len(info) else (len(x) / sr)
                gap = nxt - it["t"]
                if gap < 0.70:
                    continue
                score = abs(it["peak"] - med) * 0.5 - min(gap, 3.0) * 0.3
                if best_score is None or score < best_score:
                    best, best_score = ci, score
            if best is None:
                best = len(info) - 1
            ci = best
        cl = clusters[ci]
        g = cl[0]
        onset = group_onset_sample(x, g, env, hop, sr)
        s0 = max(0, onset - int(0.003 * sr))
        onset_t = onset / sr
        if ci + 1 < len(clusters):
            nxt_g = clusters[ci + 1][0]
            nxt = group_onset_sample(x, nxt_g, env, hop, sr)
            end_limit = max(s0, nxt - int(0.015 * sr))
        else:
            end_limit = len(x)
        picked_desc = "cluster%d" % ci
    # 尾音裁剪：在 [onset+0.18s, end_limit] 内找最后一次高于 noise+12dB 或 peak-50dB 的位置
    peak_db = max(g[3] for g in cl)
    f0 = int(onset_t * sr * 1.0)
    a = min(len(db) - 1, max(0, int((onset_t + 0.18) * sr / hop)))
    b = min(len(db), max(a + 1, int(end_limit / hop)))
    tail_floor = max(noise + 12.0, peak_db - 50.0)
    idx = np.where(db[a:b] > tail_floor)[0]
    if len(idx):
        last = a + int(idx[-1])
        end = min(end_limit, (last + 1) * hop + int(0.035 * sr))
    else:
        end = min(end_limit, s0 + int(0.55 * sr))
    end = min(end, s0 + int(MAX_TAIL * sr))
    if end - s0 < int(0.60 * sr):
        end = min(end_limit, len(x), s0 + int(0.60 * sr))
    seg = x[s0:end].astype(np.float32).copy()
    # 先重采样/变调，再做淡入淡出与归一，避免重采样把端点突变扩散成咔哒声
    seg = resample_pitch(seg, sr, OUT_SR, pitch)
    n = len(seg)
    fi = min(n, int(FADE_IN * OUT_SR))
    fo = min(n, int(FADE_OUT * OUT_SR))
    if fi > 1:
        seg[:fi] *= (0.5 - 0.5 * np.cos(np.linspace(0.0, math.pi, fi))).astype(np.float32)
    if fo > 1:
        seg[-fo:] *= (0.5 + 0.5 * np.cos(np.linspace(0.0, math.pi, fo))).astype(np.float32)
    peak = float(np.max(np.abs(seg)))
    peak_db = 20.0 * math.log10(max(peak, 1e-9))
    head = seg[: min(n, int(0.2 * OUT_SR))].astype(np.float64)
    rms_db = 20.0 * math.log10(max(float(np.sqrt((head ** 2).mean())), 1e-9))
    # 用前 200ms 的 RMS 拉平各条录音的响度差异（近距离/压缩过的轨 RMS 会高十几 dB），
    # 峰值不超过 -1 dBFS；本来就更轻的样本不硬抬，保持原动态。
    gain_db = min(TARGET_RMS_DB - rms_db, PEAK_DBFS - peak_db)
    seg *= 10.0 ** (gain_db / 20.0)
    pcm = np.clip(np.round(seg * 32767.0), -32768, 32767).astype("<i2")
    out_path = os.path.join(out_dir, gun + ".wav")
    with wave.open(out_path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(OUT_SR)
        w.writeframes(pcm.tobytes())
    return {"gun": gun, "src": folder + "/" + take, "picked": picked_desc, "clusters": len(clusters), "cluster_n": len(cl), "onset": onset_t, "dur": len(pcm) / OUT_SR, "pitch": pitch, "end": (end - s0) / sr}


def main():
    if len(sys.argv) != 3:
        print("usage: build_gun_sounds_ffsl.py <prepared_dir> <out_dir>")
        return 2
    src_dir, out_dir = sys.argv[1], sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)
    # take 不能重复：一把枪一条独立录音
    takes = [(v[0], v[1]) for v in MAP.values()]
    if len(set(takes)) != len(takes):
        raise SystemExit("duplicate take in MAP")
    for gun in MAP:
        info = build_one(gun, src_dir, out_dir)
        print("%-8s <- %-34s %-12s clusters=%2d n=%d onset=%5.2fs dur=%.3fs pitch=%.2f" % (
            info["gun"], info["src"], info["picked"], info["clusters"], info["cluster_n"], info["onset"], info["dur"], info["pitch"]))
    print("DONE %d files -> %s" % (len(MAP), out_dir))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
