# 枪声素材来源与授权（2026-12-21 重制）

项目里 39 把枪的**未消音单发音**全部来自同一个来源，**CC0 1.0**，可商用、可修改、免署名（此处记录作者与出处以示追溯）：

- **Free Firearm Sound Library**（Ben Jaszczak，2014 Kickstarter 的实弹射击档案，许可 CC0 1.0）。
  原站在线包到本机很慢，改用 GitHub 完整镜像
  [buddingmonkey/FreeFirearmsSFXLibrary](https://github.com/buddingmonkey/FreeFirearmsSFXLibrary)
  （仓库 `LICENSE` 为 CC0 1.0 全文），下载 `Prepared SFX/` 下 56 条录音轨用于筛选与切分。
- 下载与切分日期：2026-12-21。不再沿用旧版的 Freesound 两条样本（698984 / 710084）与 26 条旧成品。

成品统一放在 `assets/audio/guns/<gun_id>.wav`：**44.1 kHz / 单声道 / 16-bit PCM WAV**，共 39 条。

## 为什么不会再出现“前几发一个声、后几发另一个声”

- 每把枪只对应**一条**成品（单元素样本池），`weapon_defs.gd` 的 `"sfx"` 就是该枪自己的 id（39 把枪 39 个不同 id）；
- 同一把枪每次开火播的都是同一条波形，只在音量与音高上做 ±2.5% / ±1 dB 的随机微差（`sfx.gd` 的 `play_shot` / `play_shot_at`）；
- 39 把枪的源录音 `(目录, take)` **互不重复**，且每条成品只切**一发**（不是从连发录音里各取不同发拼成多元素轮换池）；
- 连发/点射录音（C_27P、C_29P、C_36P 等）默认不用；只有 ak74m、ak12 取了点射的最后一发，取的是单发本身而非把连发段带进成品；切完逐条检查过发声簇数量为 1。

## 处理链（已入库脚本 `tools/build_gun_sounds_ffsl.py`）

```
python tools/build_gun_sounds_ffsl.py <prepared_dir> <out_dir>
```

1. 读 FFSL 的 96 kHz / 24-bit / stereo WAV，解码并混为单声道。
2. 2 ms RMS 包络找发声簇：阈值 `max(噪声20分位+22dB, -22dB)`，50 ms 内间隙合并，**0.5 s 内的次峰归为同一发**（枪口反射、枪机声随首发一起保留，不会被误剪成“第二发”，也不会被截掉）。
3. 选发：`auto` 在单发簇里挑电平接近中位、尾音余量足够的一发；`last_burst` 取点射最后一发。每个 take 只出现一次。
4. 起点 = 起音帧前 4 ms；尾音截到低于 `max(噪声+12dB, 峰值-50dB)` 后 35 ms；成品时长限制在 0.6–1.35 s；40 ms 余弦淡出、2 ms 淡入。
5. 自写带限 sinc 重采样到 44.1 kHz；`pitch < 1` 的枪在同一步直接降调，保持口径/定位差异（见下表 pitch 列）。
6. 响度：以**前 200 ms 的 RMS** 为目标（-20 dBFS），增益取 `min(RMS 增益, 峰值上限增益)`：近距离录音或压缩过的过响轨被压下来，峰值不超过 -1 dBFS；本来就偏轻的样本不硬抬，保留原始动态。
7. 输出 44.1 kHz / 16-bit / mono PCM WAV。Godot 导入参数 `compress/mode=0`（PCM），保住瞬态。

## 逐枪对应表

“取发”列编号按该 take 自动检测到的发声簇顺序，括号里是源录音内的起音时间；“成品峰值 / 前200ms RMS”单位 dBFS。

| 枪 id | 名称 | 口径 | FFSL 源录音（实录枪型） | 取发 | 成品时长 s | pitch | 峰值 dBFS | 前200ms RMS dBFS |
|---|---|---|---|---|---|---|---|---|
| ar15 | M4A1 | 5.56x45mm | FFSL `Prepared SFX/AR-15/D_24P.wav`（AR-15（5.56x45）） | 第 1 发（起音 0.58s） | 1.350 | 1.00 | -1.0 | -20.3 |
| akm | AKM | 7.62x39mm | FFSL `Prepared SFX/AK-47/C_31P.wav`（AK-47（7.62x39）） | 第 1 发（起音 0.35s） | 1.350 | 1.00 | -1.0 | -23.2 |
| ak74 | AK-74 | 5.45x39mm | FFSL `Prepared SFX/AK-47/C_34P.wav`（AK-47（7.62x39）） | 第 3 发（起音 9.11s） | 1.350 | 1.00 | -1.3 | -20.0 |
| scar_l | SCAR-L | 5.56x45mm | FFSL `Prepared SFX/SKS/U_19P.wav`（SKS（7.62x39）） | 第 3 发（起音 12.78s） | 1.350 | 1.00 | -1.0 | -21.2 |
| g36c | G36C | 5.56x45mm | FFSL `Prepared SFX/Marlin 336/I_17P.wav`（Marlin 336 杠杆（.30-30）） | 第 1 发（起音 0.61s） | 1.350 | 1.00 | -1.0 | -21.0 |
| dmr | MK14 | 7.62x51mm | FFSL `Prepared SFX/1917/B_16P.wav`（Springfield 1917 栓动（.30-06）） | 第 1 发（起音 0.63s） | 1.350 | 1.00 | -1.0 | -20.7 |
| svd | SVD | 7.62x54R | FFSL `Prepared SFX/Mosin Nagant/M_21P.wav`（Mosin Nagant（7.62x54R）） | 第 2 发（起音 5.01s） | 0.600 | 1.00 | -1.0 | -20.8 |
| m110 | M110 SASS | 7.62x51mm | FFSL `Prepared SFX/Arisaka/E_18P.wav`（Arisaka 栓动） | 第 1 发（起音 0.38s） | 1.350 | 1.00 | -1.0 | -20.2 |
| m24 | AW50 | 12.99mm | FFSL `Prepared SFX/Tikka/W_24P.wav`（Tikka 栓动） | 第 1 发（起音 0.77s） | 1.269 | 0.94 | -2.1 | -20.0 |
| m249 | M249 SAW | 5.56x45mm | FFSL `Prepared SFX/PPSh/P_30P.wav`（PPSh-41（7.62x25 冲锋枪）） | 第 3 发（起音 8.24s） | 1.107 | 0.82 | -1.0 | -21.7 |
| rpk | RPK | 7.62x39mm | FFSL `Prepared SFX/SKS/U_14P.wav`（SKS（7.62x39）） | 第 4 发（起音 13.29s） | 0.822 | 1.00 | -1.0 | -22.0 |
| hk416 | HK416 | 5.56x45mm | FFSL `Prepared SFX/AR-15/D_32P.wav`（AR-15（5.56x45）） | 第 1 发（起音 0.70s） | 1.350 | 1.00 | -1.0 | -22.9 |
| mcx | MCX | 5.56x45mm | FFSL `Prepared SFX/Savage 10 .300 Blackout/T_27P.wav`（Savage 10（.300 BLK）） | 第 1 发（起音 0.95s） | 0.600 | 1.00 | -1.0 | -22.3 |
| fal | FN FAL | 7.62x51mm | FFSL `Prepared SFX/Arisaka/E_25P.wav`（Arisaka 栓动） | 第 1 发（起音 0.52s） | 1.350 | 1.00 | -2.2 | -20.0 |
| smg | MP5A3 | 9x19mm | FFSL `Prepared SFX/Carl Gustav M45/G_20P.wav`（Carl Gustav M45（9mm 冲锋枪）） | 第 2 发（起音 2.25s） | 1.350 | 1.00 | -1.0 | -23.8 |
| mp7 | MP7A1 | 4.6x30mm | FFSL `Prepared SFX/PPSh/P_22P.wav`（PPSh-41（7.62x25 冲锋枪）） | 第 1 发（起音 1.14s） | 1.350 | 1.00 | -3.1 | -20.0 |
| m4s90 | Benelli M4 | 12 Gauge | FFSL `Prepared SFX/Nova/O_17P.wav`（Benelli Nova（12 号泵动）） | 第 1 发（起音 0.69s） | 1.350 | 1.00 | -1.0 | -20.9 |
| aa12 | AA-12 | 12 Gauge | FFSL `Prepared SFX/CD/H_16P.wav`（Charles Daly（12 号半自动）） | 第 1 发（起音 0.60s） | 1.350 | 1.00 | -2.2 | -20.0 |
| hk416x | HK416 · 破晓 | 5.56x45mm | FFSL `Prepared SFX/Savage 10 .300 Blackout/T_17P.wav`（Savage 10（.300 BLK）） | 第 1 发（起音 0.86s） | 1.350 | 1.00 | -1.0 | -22.4 |
| dmrx | MK14 · 猎手 | 7.62x51mm | FFSL `Prepared SFX/1917/B_24P.wav`（Springfield 1917 栓动（.30-06）） | 第 1 发（起音 1.30s） | 1.042 | 1.00 | -3.4 | -20.0 |
| ump45x | UMP45 · 玄鸦 | .45 ACP | FFSL `Prepared SFX/PPSh/P_18P.wav`（PPSh-41（7.62x25 冲锋枪）） | 第 4 发（起音 11.72s） | 1.215 | 0.90 | -2.5 | -20.0 |
| ash12 | ASH-12 · 铁砧 | 12.7x55mm | FFSL `Prepared SFX/PPSh/P_34P.wav`（PPSh-41（7.62x25 冲锋枪）） | 第 1 发（起音 0.72s） | 1.080 | 0.80 | -3.2 | -20.0 |
| spas12 | SPAS-12 | 12 Gauge | FFSL `Prepared SFX/Model 12/K_17P.wav`（Winchester Model 12（12 号泵动）） | 第 1 发（起音 0.90s） | 1.350 | 1.00 | -1.0 | -20.4 |
| m40a5 | M40A5 | 7.62x51mm | FFSL `Prepared SFX/Tikka/W_29P.wav`（Tikka 栓动） | 第 1 发（起音 0.57s） | 1.080 | 1.00 | -4.6 | -20.0 |
| pistol | M9 | 9x19mm | FFSL `Prepared SFX/Walther PPQ/X_31P.wav`（Walther PPQ（9mm 手枪）） | 第 1 发（起音 1.08s） | 1.350 | 1.00 | -1.0 | -22.7 |
| glock17 | Glock 17 | 9x19mm | FFSL `Prepared SFX/Walther PPQ/X_39P.wav`（Walther PPQ（9mm 手枪）） | 第 2 发（起音 6.44s） | 0.600 | 1.00 | -1.0 | -22.3 |
| m1911 | M1911A1 | .45 ACP | FFSL `Prepared SFX/1911/A_34P.wav`（1911（.45 手枪）） | 第 1 发（起音 1.54s） | 1.350 | 1.00 | -3.1 | -20.0 |
| p320 | P320 | 9x19mm | FFSL `Prepared SFX/Bersa/F_41P.wav`（Bersa（.380 手枪）） | 第 1 发（起音 0.43s） | 1.282 | 0.95 | -1.0 | -21.8 |
| deagle | 沙漠之鹰 | .50 AE | FFSL `Prepared SFX/1911/A_42P.wav`（1911（.45 手枪）） | 第 1 发（起音 0.94s） | 0.714 | 0.84 | -1.0 | -22.2 |
| ak47 | AK-47 | 7.62x39mm | FFSL `Prepared SFX/AK-47/C_28P.wav`（AK-47（7.62x39）） | 第 4 发（起音 9.15s） | 0.658 | 1.00 | -1.0 | -20.7 |
| ak74m | AK-74M | 5.45x39mm | FFSL `Prepared SFX/AK-47/C_27P.wav`（AK-47（7.62x39）） | 点射最后一发（起音 6.65s） | 0.588 | 0.98 | -1.0 | -22.2 |
| ak12 | AK-12 | 5.45x39mm | FFSL `Prepared SFX/AK-47/C_36P.wav`（AK-47（7.62x39）） | 点射最后一发（起音 9.09s） | 1.309 | 0.97 | -7.6 | -20.0 |
| qbz95 | QBZ95-1 | 5.8x42mm | FFSL `Prepared SFX/Marlin 336/I_22P.wav`（Marlin 336 杠杆（.30-30）） | 第 1 发（起音 0.74s） | 0.600 | 1.00 | -1.0 | -21.2 |
| qjb95 | QJB95-1 | 5.8x42mm | FFSL `Prepared SFX/PPSh/P_32P.wav`（PPSh-41（7.62x25 冲锋枪）） | 第 1 发（起音 0.80s） | 1.161 | 0.86 | -1.5 | -20.0 |
| qbz191 | QBZ191 | 5.8x42mm | FFSL `Prepared SFX/Model 1894/L_17P.wav`（Winchester Model 1894 杠杆（.32）） | 第 1 发（起音 0.59s） | 1.350 | 1.00 | -1.3 | -20.0 |
| qbz192 | QBZ192 | 5.8x42mm | FFSL `Prepared SFX/Model 1894/L_23P.wav`（Winchester Model 1894 杠杆（.32）） | 第 1 发（起音 0.57s） | 0.700 | 1.00 | -1.0 | -21.0 |
| qbu191 | QBU191 | 5.8x42mm | FFSL `Prepared SFX/Mosin Nagant/M_26P.wav`（Mosin Nagant（7.62x54R）） | 第 3 发（起音 10.74s） | 1.350 | 1.00 | -2.6 | -20.0 |
| vector | Vector | .45 ACP | FFSL `Prepared SFX/PPSh/P_16P.wav`（PPSh-41（7.62x25 冲锋枪）） | 第 2 发（起音 5.25s） | 1.282 | 0.95 | -1.0 | -20.2 |
| ump45 | UMP45 | .45 ACP | FFSL `Prepared SFX/Carl Gustav M45/G_31P.wav`（Carl Gustav M45（9mm 冲锋枪）） | 第 1 发（起音 0.31s） | 0.600 | 1.00 | -1.0 | -23.1 |

FFSL 文件页 = `https://github.com/buddingmonkey/FreeFirearmsSFXLibrary/blob/main/Prepared%20SFX/<目录>/<take>.wav`。

## 与真实型号的对应关系（如实说明）

FFSL 只录了 20 余种枪，公开可商用素材里也没有 5.8x42 中国枪族、SCAR、G36、M4、M14、M110、SVD、M249、Vector、UMP45 等全部本体。本表按**枪型/弹药级别最接近**的实录分配，并且保证同一把枪独占一条 take：

| FFSL 实录 | 分配给的枪（游戏内 id） |
|---|---|
| AK-47（7.62x39） | akm、ak47、ak74、ak74m、ak12（AK 家族；5.45/5.56 衍生型用 AK-47 实录近似） |
| AR-15（5.56x45） | ar15(M4A1)、hk416（同口径直接对应） |
| SKS（7.62x39） | scar_l、rpk（中间威力步枪/班用支援，近似） |
| Marlin 336 杠杆（.30-30） | g36c、qbz95（5.56 / 5.8 步枪的近似，不用手枪或霰弹顶替） |
| Model 1894 杠杆（.32） | qbz191、qbz192 |
| Springfield 1917 栓动（.30-06） | dmr(MK14)、dmrx(MK14·猎手)（大口径步枪近似） |
| Arisaka 栓动 | m110、fal |
| Mosin Nagant（7.62x54R） | svd（同弹种）、qbu191 |
| Tikka 栓动 | m24(AW50)、m40a5（降调 0.94） |
| Savage 10（.300 BLK） | mcx、hk416x |
| PPSh-41（7.62x25 冲锋枪） | mp7、vector（降调 0.95）、ump45x（0.90）、ash12（0.80）、qjb95（0.86）、m249（0.82，重机枪用降调拉低沉） |
| Carl Gustav M45（9mm 冲锋枪） | smg(MP5A3)、ump45（.45 ACP 用冲锋枪体量近似） |
| Benelli Nova / Charles Daly / Winchester Model 12（12 号霰弹） | m4s90、aa12、spas12 |
| Walther PPQ（9mm） | pistol(M9)、glock17 |
| Bersa（.380） | p320（降调 0.95） |
| 1911（.45） | m1911、deagle（降调 0.84，用大口径手枪体量代表 .50 AE） |

- **5.8x42（qbz95 / qbz191 / qbz192 / qbu191 / qjb95）**：公开素材仍无该口径实录，用步枪/精确射手/班用机枪级别的实录近似，未用手枪弹或霰弹顶替。
- **.45 ACP（ump45 / ump45x / vector）**：FFSL 没有这三把枪本体，改用 1911 与瑞典 K 冲锋枪的 .45/9mm 级实录并降调接近。
- 以上“近似”只影响**听感像哪一类枪**，不影响“每把枪一条固定录音”的稳定性；如需更贴近真实型号，只能补充可商用的对应实录并另开一条 take。

## 代码侧的接法

`scripts/audio/sfx.gd`：

- `GUN_SAMPLE_POOLS`：**39 个枪 id → 该枪唯一的同名样本**（每个池子 1 条），文件在 `assets/audio/guns/<id>.wav`。
- `GUN_SFX_ALIAS`：旧 id（m4a1 / scar / g36 / m14 / mp5 / m870 / m9 / g17）映射到现有的 CC0 枪声 id（分别为 ar15 / scar_l / g36c / dmr / m4s90 / pistol / glock17 / smg），不再有武器定义使用这些旧 id；`weapon_defs.gd` 的 39 把枪 `"sfx"` 仍是自身 id。
- `_gunshot_db`：补齐 39 个枪 id 的基准音量（步枪 -7、机枪 -6～-6.5、狙击 -6、冲锋枪 -9、手枪 -10、霰弹 -5、ash12 -6、deagle -8.5）。
- `_load_suppressed()` 的分类表补全全部 39 个枪 id（rifle / smg / pistol / sniper / shotgun），带消音器时仍走 `audio/supp_*.wav`，不会因缺映射误落到别的桶。
- `scripts/weapons/weapon_defs.gd`：39 把枪的 `"sfx"` 全部改为自身 id。
- `dev/probe_gun_samples.gd`：检查列表扩到 39 个 id，断言每个 id 的样本池大小 = 1，且连续 `_pick()` 返回同一 `AudioStream`。

- `_load_gun_samples()`：按 39 个枪池加载后，用已加载的 CC0 枪声池构建通用回退桶：`rifle`→[ar15, hk416, scar_l]、`smg`→[smg, mp7, ump45]、`pistol`→[pistol, glock17, p320]、`sniper`→[m24, svd, m40a5]、`shotgun`→[m4s90, aa12, spas12]、`enemy_shot`→[akm, ak74, scar_l, ar15]；`_sfx_for()` 口径回退和敌方开火都改用这些 CC0 录音，不再读旧通用 wav。

## 旧遗留枪声清理（2026-12-21）

为商业发布合规，已从 `audio/` 移除所有无可靠商用授权凭证的旧枪声，并同步修改 `scripts/audio/sfx.gd`：

- 旧通用枪声 13 条：`rifle_shot_1..4.wav`、`pistol_shot_1..4.wav`、`sniper_shot_1..4.wav`、`shotgun_shot_1.wav`（无来源/许可记录）——已删除。
- Tabasco 组 10 条：`bolt_shot_1..3.wav`、`sks_shot_1..3.wav`、`cz52_shot_1..3.wav`、`shotgun_real_1.wav`（原包为 CC-BY 3.0，需署名，旧记录缺失）——已删除。
- `_load_real()` 不再加载任何旧枪声/通用枪声，只加载有明确 CC0 记录的换弹、上膛、脚步、喘息、破空与直升机旋翼样本；枪声全部由 `_load_gun_samples()` 从 39 条 FFSL 池及其 CC0 回退桶提供。
- 消音器枪声（`audio/supp_*.wav`）与装填/上膛/脚步/氛围音的来源见 `audio/CREDITS.md`，全部为 CC0 或项目自合成。
