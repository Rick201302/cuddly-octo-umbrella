# 枪声素材来源与授权

全工程 26 把枪的真实单发音（上一轮换的 10 把 + 本轮新增的 16 把），来源只有两处，**都是 CC0 1.0**，可商用、免署名（仍在此记录作者以示出处）：

1. **Free Firearm Sound Library**（Ben Jaszczak，2014 Kickstarter 的实弹射击档案，CC0 1.0）。
   原站在线包 194 MB、到本机只有约 12 KB/s，改用 GitHub 上的完整镜像
   [buddingmonkey/FreeFirearmsSFXLibrary](https://github.com/buddingmonkey/FreeFirearmsSFXLibrary)
   （仓库 `LICENSE` 为 CC0 1.0 全文），只按需取 `Prepared SFX/` 下的单条音轨。
   镜像里每条都是**多发的连续录音**，本次从里面剪出单发。
2. **Freesound CC0 录音**（上一轮就在用，本轮保留两条，见下表）：ak74m 的 5.45 Saiga 实录、
   qjb95 的步枪重枪声。

下载/处理日期：2026-12-12。成品统一 **44.1 kHz / 单声道 / 16-bit PCM WAV**。

## 处理链

从整段录音里按短时 RMS 包络找起音 → 把 0.25 s 内的密集起音归并成一发（连发的枪口反射会被
误判成第二发）→ 取起音前 2 ms 起、截 ≤1.2 s → 去尾部静音（保留 30 ms 余量）→ 3 ms 淡入 /
30 ms 淡出 → 峰值归一到 **-1 dBFS** → 重采样到 44.1 kHz、单声道、16-bit PCM。
导入 Godot 时 `compress/mode=0`（PCM），保住瞬态。处理脚本是临时脚本，未入库。

## 逐枪对应表

| 枪 id | 口径 | 素材文件 | 素材来源 | 作者 | 许可 | 原录音时长 | 成品时长 | 成品峰值 |
|---|---|---|---|---|---|---|---|---|
| ak47 | 7.62x39 | ak47.wav | FFSL `Prepared SFX/AK-47/C_31P.wav`（第 1 发） | Ben Jaszczak | CC0 1.0 | 8.78 s | 1.200 s | -1.00 dBFS |
| ak74m | 5.45x39 | ak74m.wav | [Izhmash Saiga MK Ver. 030](https://freesound.org/people/areniporgen/sounds/698984/)（保留，未换） | areniporgen | CC0 1.0 | 11.265 s | 0.803 s | -1.00 dBFS |
| ak12 | 5.45x39 | ak12.wav | FFSL `Prepared SFX/AK-47/C_29P.wav`（第 2 发，起音 1.350 s） | Ben Jaszczak | CC0 1.0 | 8.66 s | 0.450 s | -1.00 dBFS |
| qbz95 | 5.8x42 | qbz95.wav | FFSL `Prepared SFX/AR-15/D_32P.wav`（第 1 发） | Ben Jaszczak | CC0 1.0 | 10.22 s | 0.685 s | -1.00 dBFS |
| qjb95 | 5.8x42 | qjb95.wav | [Rifle gunshot, one shot](https://freesound.org/people/felix.blume/sounds/710084/)（保留，未换） | felix.blume | CC0 1.0 | 4.264 s | 0.434 s | -1.00 dBFS |
| qbz191 | 5.8x42 | qbz191.wav | FFSL `Prepared SFX/AR-15/D_24P.wav`（第 1 发） | Ben Jaszczak | CC0 1.0 | 6.49 s | 1.200 s | -1.00 dBFS |
| qbz192 | 5.8x42 | qbz192.wav | FFSL `Prepared SFX/AR-15/D_32P.wav`（第 2 发，起音 5.650 s） | Ben Jaszczak | CC0 1.0 | 10.22 s | 0.466 s | -1.00 dBFS |
| qbu191 | 5.8x42 | qbu191.wav | FFSL `Prepared SFX/SKS/U_19P.wav`（第 1 发） | Ben Jaszczak | CC0 1.0 | 17.67 s | 1.200 s | -1.00 dBFS |
| vector | .45 ACP | vector.wav | FFSL `Prepared SFX/1911/A_42P.wav`（第 1 发） | Ben Jaszczak | CC0 1.0 | 9.52 s | 0.682 s | -1.00 dBFS |
| ump45 | .45 ACP | ump45.wav | FFSL `Prepared SFX/1911/A_34P.wav`（第 1 发） | Ben Jaszczak | CC0 1.0 | 9.93 s | 1.200 s | -1.00 dBFS |
| m4a1 | 5.56x45 | m4a1.wav | FFSL `Prepared SFX/AR-15/D_24P.wav`（第 2 发，起音 3.910 s） | Ben Jaszczak | CC0 1.0 | 6.49 s | 1.200 s | -1.00 dBFS |
| scar | 7.62x51 | scar.wav | FFSL `Prepared SFX/Savage 10 .300 Blackout/T_17P.wav`（第 1 发，起音 0.862 s） | Ben Jaszczak | CC0 1.0 | 7.63 s | 1.200 s | -1.00 dBFS |
| g36 | 5.56x45 | g36.wav | FFSL `Prepared SFX/AR-15/D_32P.wav`（第 1 发，起音 0.703 s） | Ben Jaszczak | CC0 1.0 | 10.22 s | 1.177 s | -1.00 dBFS |
| m14 | 7.62x51 | m14.wav | FFSL `Prepared SFX/SKS/U_14P.wav`（第 1 发，起音 3.576 s） | Ben Jaszczak | CC0 1.0 | 21.66 s | 1.140 s | -1.00 dBFS |
| svd | 7.62x54R | svd.wav | FFSL `Prepared SFX/Mosin Nagant/M_21P.wav`（第 2 发，起音 5.019 s） | Ben Jaszczak | CC0 1.0 | 17.12 s | 0.811 s | -1.00 dBFS |
| m24 | 7.62x51 | m24.wav | FFSL `Prepared SFX/Tikka/W_24P.wav`（第 1 发，起音 0.754 s） | Ben Jaszczak | CC0 1.0 | 9.27 s | 1.200 s | -1.00 dBFS |
| m249 | 5.56x45 | m249.wav | FFSL `Prepared SFX/SKS/U_19P.wav`（第 5 发，起音 12.785 s） | Ben Jaszczak | CC0 1.0 | 17.67 s | 1.200 s | -1.00 dBFS |
| akm | 7.62x39 | akm.wav | FFSL `Prepared SFX/AK-47/C_28P.wav`（第 2 发，起音 3.257 s） | Ben Jaszczak | CC0 1.0 | 12.47 s | 1.143 s | -1.00 dBFS |
| mp5 | 9x19 | mp5.wav | FFSL `Prepared SFX/PPSh/P_16P.wav`（第 7 发，起音 12.999 s） | Ben Jaszczak | CC0 1.0 | 16.36 s | 1.200 s | -1.00 dBFS |
| mp7 | 4.6x30 | mp7.wav | FFSL `Prepared SFX/PPSh/P_16P.wav`（第 1 发，起音 0.291 s） | Ben Jaszczak | CC0 1.0 | 16.36 s | 1.200 s | -1.00 dBFS |
| m870 | 12 号霰弹 | m870.wav | FFSL `Prepared SFX/Mossberg/N_26P.wav`（第 1 发，起音 0.786 s） | Ben Jaszczak | CC0 1.0 | 11.46 s | 1.200 s | -1.00 dBFS |
| m9 | 9x19 | m9.wav | FFSL `Prepared SFX/Walther PPQ/X_31P.wav`（第 1 发，起音 1.085 s） | Ben Jaszczak | CC0 1.0 | 9.47 s | 1.200 s | -1.00 dBFS |
| g17 | 9x19 | g17.wav | FFSL `Prepared SFX/Walther PPQ/X_31P.wav`（第 2 发，起音 5.242 s） | Ben Jaszczak | CC0 1.0 | 9.47 s | 1.200 s | -1.00 dBFS |
| m1911 | .45 ACP | m1911.wav | FFSL `Prepared SFX/1911/A_34P.wav`（第 5 发，起音 6.654 s） | Ben Jaszczak | CC0 1.0 | 9.93 s | 1.200 s | -1.00 dBFS |
| p320 | 9x19 | p320.wav | FFSL `Prepared SFX/Bersa/F_41P.wav`（第 1 发，起音 0.438 s） | Ben Jaszczak | CC0 1.0 | 8.37 s | 1.200 s | -1.00 dBFS |
| deagle | .50 AE | deagle.wav | FFSL `Prepared SFX/1917/B_16P.wav`（第 1 发，起音 0.606 s） | Ben Jaszczak | CC0 1.0 | 9.84 s | 1.200 s | -1.00 dBFS |

FFSL 文件路径都相对于镜像仓库根目录；单条文件页 =
`https://github.com/buddingmonkey/FreeFirearmsSFXLibrary/blob/main/Prepared%20SFX/<枪型>/<文件>.wav`。

保留下来的两条 Freesound 预览直链（上一轮下载用）：
- 698984: https://cdn.freesound.org/previews/698/698984_15072041-lq.ogg
- 710084: https://cdn.freesound.org/previews/710/710084_1661766-lq.ogg

## 音色差异（实测频谱重心，越低越闷）

| 枪 | 频谱重心 | 成品时长 | 听感取向 |
|---|---|---|---|
| ak47 | 1821 Hz | 1.200 s | 三把 AK 里最闷最重，低频占主导 |
| ak74m | 2997 Hz | 0.803 s | 5.45 的高频脆响，尾音短 |
| ak12 | 2805 Hz | 0.450 s | 同族的脆，但截得更短促 |
| qbz191 / qbz95 / qbz192 | 2528 / 2311 / 2266 Hz | 1.200 / 0.685 / 0.466 s | 5.56 AR 的中间威力音色，三段各取不同发 |
| qbu191 | 2127 Hz | 1.200 s | 7.62 半自动的厚尾音（精确射手） |
| ump45 | 2726 Hz | 1.200 s | .45 ACP 手枪弹的闷 thump |
| vector | 3098 Hz | 0.682 s | 同口径但更脆、更短，接近高射速冲锋枪 |
| m4a1 | 2504 Hz | 1.200 s | AR-15 第 2 发的中间威力，尾音完整 |
| g36 | 2412 Hz | 1.177 s | 与 qbz95 同一条起音，只把尾音留长（见下） |
| scar | 3113 Hz | 1.200 s | .300 BLK 的干脆高频，比 7.62 步枪更利 |
| m14 | 2583 Hz | 1.140 s | 7.62 半自动的厚尾，和 qbu191 分开取不同发 |
| svd | 2309 Hz | 0.811 s | 7.62x54R 栓动的低沉一击，尾音偏短 |
| m24 | 2587 Hz | 1.200 s | 栓动狙击，中频厚、尾音长 |
| m249 | 2071 Hz | 1.200 s | 全表最闷重，摆明是压制用的机枪声 |
| akm | 2715 Hz | 1.143 s | 真 AK-47 第 2 发，与 ak47.wav 不同一条 |
| mp5 | 1783 Hz | 1.200 s | 9mm 但录音位置偏远，闷 thump（见下） |
| mp7 | 4052 Hz | 1.200 s | 全表最尖，小口径高射速该有的脆 |
| m870 | 2675 Hz | 1.200 s | 12 号霰弹的低频推力 |
| m9 | 3481 Hz | 1.200 s | 9mm 手枪的高频 snap |
| g17 | 3344 Hz | 1.200 s | 同一支 PPQ 的另一发，比 m9 略沉 |
| m1911 | 2751 Hz | 1.200 s | .45 ACP 手枪弹的闷 thump |
| p320 | 2520 Hz | 1.200 s | .380 小口径手枪，比 m9/g17 闷 |
| deagle | 2602 Hz | 1.200 s | .45 左轮的厚重一击，代表 .50 AE 的体量 |

## 判断"没必要换"的两把

- **ak74m**：原本就是 5.45x39 的 Izhmash Saiga 实录，口径完全对得上，频谱重心 2997 Hz 也正好是
  "AK-74 那一口脆"，换掉只会更差。
- **qjb95**：班用机枪要的是长尾重枪声，原来这条（felix.blume）频谱重心 1775 Hz、0.434 s，重得够；
  FFSL 里没有机枪，拿步枪顶只会更薄。

## 口径上的取舍（如实说明）

1. **7.62x39（ak47 / ak12）**：FFSL 里就是真 AK-47 的实弹录音，同型号同口径。
2. **5.45x39（ak74m）**：Freesound 的 Saiga MK 030（5.45x39 民用 AK）实录，同口径保留。
3. **5.8x42（qbz95 / qjb95 / qbz191 / qbz192 / qbu191）**：公开可商用素材里仍然**没有** 5.8x42
   中国枪族的现场录音（Freesound、OpenGameArt、FFSL 都没有）。这四把换过素材的用的是
   **5.56x45 AR-15 与 7.62x39 SKS 的实弹录音**——同属中间威力步枪弹，没有拿手枪弹或霰弹顶替；
   精确射手位的 qbu191 特意选 SKS 那条厚尾音。qjb95 保留原有 5.8 机枪向样本。
4. **.45 ACP（vector / ump45）**：CC0 库里没有 UMP45 / Vector 本身的录音，改用 FFSL 的
   **1911 .45 ACP 实弹**，两条音轨分别取更闷（ump45）和更脆（vector）的一发。比上一轮的
   "Thompson 冲锋枪 + 1911 五发" 更接近 .45 的 thump，但仍不是冲锋枪本体的声音。
5. **7.62x39 / 7.62x51 / 7.62x54R（akm / scar / m14 / m24 / svd）**：FFSL 里没有 SCAR、M14、M24、
   SVD 本体，但同一口径级别的实弹录音够用：akm 直接用**真 AK-47**（C_28P，与 ak47.wav 用的
   C_31P 不是同一条录音）；scar 用 **Savage 10 .300 Blackout**（.300 BLK 是 7.62 级弹道）；
   m14 用 **SKS 7.62x39** 的厚尾音；m24 用 **Tikka 栓动**；svd 用 **Mosin Nagant 7.62x54R**——
   和 SVD 同弹种，是整张表里口径对得最准的一条。
6. **5.56x45（m4a1 / g36 / m249）**：FFSL 的 5.56 实弹只有 AR-15 的两个文件、共 4 发，
   其中 3 发已经被上一轮的 qbz95（D_32P 第 1 发）、qbz191（D_24P 第 1 发）、
   qbz192（D_32P 第 2 发）占用。本轮把第 4 发（D_24P 第 2 发）给了用得最多的 m4a1，
   **g36 只能复用 qbz95 那条起音**（同为 D_32P 第 1 发），靠更长的尾音（1.177 s vs 0.685 s）
   和更短促的成品时长来区分——这是全表唯一一处"两条成品来自同一发起音"，
   要彻底分开得等有新的 CC0 5.56 素材。m249 是班用机枪，要长尾重声，改用 **SKS 第 5 发**
   （7.62x39 的重尾），比拿 5.56 步枪顶更接近机枪的体量。
7. **9x19 / .380 / .45（mp5 / mp7 / m9 / g17 / p320 / m1911 / deagle）**：
   - m9、g17 用 **Walther PPQ** 的两发不同起音（1.085 s / 5.242 s），两支手枪听得出差别；
   - p320 用 **Bersa .380**（比 9mm 略闷，正好对上 P320 的定位）；
   - m1911 用 **1911 .45** 的第 5 发（与 ump45 / vector 用的第 1 发不是同一发）；
   - deagle 用 **1917 .45 左轮**，用大口径左轮的体量代表 .50 AE；
   - mp7 用 **PPSh 7.62x25** 第 1 发（小口径高射速的尖），mp5 用同一条录音的第 7 发。
     MP5 原本想用 **Carl Gustav M45（9mm）**，但那条录音的几发间隔只有 0.27 s，
     截 1.2 s 必然把相邻枪声卷进来，只能放弃（素材已下载，见"排除掉的素材"）。

## 排除掉的素材

- freesound 865984 `ak74m_fire`、865985 `m4carbine_fire`、865993 `mp5_fire`（作者 db465）：
  页面注明是**物理合成**的，不是现场录音，不符合要求。
- OpenGameArt "The Free Firearm Sound Library" 页面（同名整包 194 MB / 7z），到本机 12 KB/s，
  下载不现实；改用上面的 GitHub 镜像按文件取。
- OpenGameArt 其余 CC0 枪声（Tabasco 的 Mosin/SKS/CZ-52、kurt 的 .22 系列等）大多是栓动/小口径，
  已经有对应素材用于 `audio/` 下的其他枪，本次不重复占用。
- **FFSL `Carl Gustav M45/G_24P.wav`（9mm 冲锋枪，2.69 MB）**：已下载并分析，但这条录音里
  相邻枪声只隔 0.27 s，截 1.2 s 一定会把别的枪声卷进尾巴，而最后一发（第 5 发）离麦克风偏远、
  频谱重心只有 2558 Hz（其它候选都在 3300 Hz 以上），做出来是闷掉的一击。
   两条都不合格，最终 MP5 改用 PPSh 的第 7 发。
- **FFSL `AK-47/C_34P.wav`（16.9 MB）**：每两发一组、第二发低 8–13 dB 且频谱明显更闷，
   怀疑是两支枪/两次换位，剪出来的单发音色不稳定，未采用。

## 代码侧的接法

`scripts/audio/sfx.gd`：

- `GUN_SAMPLE_POOLS`：**枪名 → 该枪唯一的样本**（26 个键、每个池子只有 1 条），
  所以同一把枪每次开火放的都是同一条录音。
- `GUN_SFX_ALIAS`：weapon_defs.gd 里的 sfx 字符串 → 实际出声的枪名。
  weapon_defs 的 sfx 字段是共享的（ak74m / ak12 / qbz95 都是 `"ak74"`），声音层只拿得到这个字符串，
  所以共用同一个 id 的几把枪听的是同一把枪的录音：

| sfx id | 指向的枪 | 现在听到的素材 |
|---|---|---|
| ak74 | ak74m | ak74m.wav |
| ump45 | ump45 | ump45.wav |

  本轮之后 akm / m249 / m4a1 / m14 四条别名已经删掉，各自有了自己的录音。
  仍然"共用"的只剩三类，都是**刻意保留**的：
  1. 上面两条别名：ak74（ak74m / ak12 / qbz95 都传 `"ak74"`）、ump45；
  2. weapon_defs.gd 里本来就把同一个 sfx 字符串写给多把枪：m14 服务 MK14 / M110 / FN FAL，
     m24 服务 AW50 / M40A5，m870 服务 Benelli M4 / SPAS-12（按要求没有改 weapon_defs.gd）；
  3. g36 与 qbz95 共用 AR-15 D_32P 第 1 发的起音（5.56 素材只有 4 发，见口径取舍第 6 条）。

- 微差只有两项：音高 ±2.5%（调用方传的 ±6% 对真实样本夹窄）、音量 ±1 dB。
- 回退链一条没删：池子文件缺失 → `_load_real()` 的通用录音 → `_build_synth()` 的合成音；
  连 id 都没有时 `weapon_controller._sfx_for()` 按口径落到 `rifle/smg/sniper/pistol/shotgun`。
