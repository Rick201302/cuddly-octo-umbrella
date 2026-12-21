# 音效素材授权记录

本项目 `audio/` 下及 `assets/audio/guns/` 下的全部随包音效均来自可免费商用的公共素材库或项目自合成，下载/核验日期见各节。

| 本地文件 | 原始页面 | 作者 | 许可 | 时长 | 备注 |
| --- | --- | --- | --- | --- | --- |
| `breath_heavy_real.wav` | https://opengameart.org/content/breathing-tired | mikeask | CC0 1.0 | 3.17 秒 | 原始 WAV（44.1 kHz / 16 bit / 立体声），单人跑后粗重喘息，无背景音乐与枪声。直链：https://opengameart.org/sites/default/files/breathing%20tired.wav |
| `bullet_whiz_real_1.ogg` | https://freesound.org/people/modusmogulus/sounds/789222/ | modusmogulus | CC0 1.0 | 1.33 秒 | Freesound 公开预览 OGG（原始文件为 32 bit WAV）。作者用甩鞭实录的 fly-by 破空声，单独一声，无枪声/爆炸。预览直链：https://cdn.freesound.org/previews/789/789222_15956618-lq.ogg |
| `heli_rotor_real.mp3` | https://freesound.org/people/qubodup/sounds/187681/ | qubodup | CC0 1.0 | 6.32 秒 | 军机旋翼循环声，作者从美国政府机构的公开视频提取（原视频属公有领域）。取的是 CDN HQ 预览 MP3（117 KB / 48 kHz 立体声），未取原始 FLAC（389 KB），随包体积增加约 0.12 MB。用于「直升机扫射」支援的掠过音，循环播放并跟随机体做距离衰减。下载日期 2026-11-22。 |

## 未消音枪声（2026-12-21 重制）

`assets/audio/guns/` 下的 39 条枪声（每把枪一条固定单发音）全部来自 **Free Firearm Sound Library**（Ben Jaszczak，CC0 1.0），经 GitHub 镜像 [buddingmonkey/FreeFirearmsSFXLibrary](https://github.com/buddingmonkey/FreeFirearmsSFXLibrary) 获取，许可全文见该仓库 `LICENSE`。逐枪源录音、选发、重采样/降调与响度处理见 `tools/fetch_gun_sounds.md`，重建脚本为 `tools/build_gun_sounds_ffsl.py`。

## 消音器枪声（2026-12-07 新增）

装消音器的枪不再把原枪录音拧小音量，而是换成真实消音枪的现场录音。原始素材取自 Freesound 的 **CC0 1.0** 条目（作者放弃全部权利，可商用、可修改、无需署名），下面是溯源记录。

| 本地文件 | 原始页面 | 作者 | 来源描述 |
| --- | --- | --- | --- |
| `supp_rifle_1.wav` `supp_rifle_2.wav` | https://freesound.org/people/YannSauvin/sounds/779237/ | YannSauvin | 「Gunshots machine gun with silencer in a shooting range」，射击场实录，取连发中的两个单发 |
| `supp_smg_1.wav` `supp_smg_2.wav` | https://freesound.org/people/Kodack/sounds/257364/ | Kodack | 「Silenced Submachine gun」，作者自录的装消音器制式冲锋枪 |
| `supp_pistol_1.wav` | https://freesound.org/people/craigsmith/sounds/675677/ | craigsmith | 「S20-30 Pistol shots with silencer.wav」 |
| `supp_pistol_2.wav` | https://freesound.org/people/areniporgen/sounds/828790/ | areniporgen | 「SIG Sauer P226 (Suppressed)」，室外实录，9×19mm |
| `supp_pistol_3.wav` | https://freesound.org/people/areniporgen/sounds/827945/ | areniporgen | 「Springfield Armory 1911 Operator (Suppressed)」，室外实录 |
| `supp_sniper_1.wav` | https://freesound.org/people/qubodup/sounds/182815/ | qubodup | 「Silenced Sniper Rifle.flac」 |
| `supp_sniper_2.wav` | https://freesound.org/people/areniporgen/sounds/737570/ | areniporgen | 「MacMillan Tac-50A1-R2 Suppressed」，消音 .50 狙击枪 |
| `supp_shotgun_1.wav` | https://freesound.org/people/UnderlinedDesigns/sounds/188499/ | UnderlinedDesigns | 「Silenced shotgun gunshot」 |
| `supp_smg_3.wav` | (procedurally generated, CC0) | lead | 「Synthesized Silenced SMG」，由 dev/convert_smg.py 以确定性噪声+180Hz thump 合成，44.1kHz/16bit/mono，RMS 归一化至 -3dB；无外部采样、无第三方版权素材，作者放弃全部权利。 |

处理方式：从 CDN HQ 预览 MP3（44.1 kHz）解码，按包络自动定位单发起点、截到衰减结束，统一转成 44.1 kHz / 16 bit / 单声道 WAV，并按 RMS 归一化到同一响度基准（比未消音枪声低约 7.5 dB）。除裁剪与响度归一化外没有做任何音色合成或效果器处理，音色就是原始录音。


## 装填、上膛与枪机（2026-12-21 补充核验）

以下 3 条原本就在仓库 `audio/` 下，本轮核对了来源与许可，确认可商用；并补上了 `shotgun_cock.wav` 的加载逻辑。

| 本地文件 | 原始页面 | 作者 | 许可 | 原始文件名 | 备注 |
| --- | --- | --- | --- | --- | --- |
| `rifle_reload.wav` | https://opengameart.org/content/gun-reload-sounds | SpringySpringo | CC0 1.0 | `assaultriflereload1_0.wav` | 步枪换弹 |
| `pistol_reload.wav` | https://opengameart.org/content/gun-reload-sounds | SpringySpringo | CC0 1.0 | `gunreload1.wav` | 手枪换弹 |
| `shotgun_cock.wav` | https://opengameart.org/content/gun-reload-sounds | SpringySpringo | CC0 1.0 | `shotguncock_0.wav` | 霰弹枪上膛 |

核对方式：原始压缩包内文件名与本机文件大小（274476 / 278572 / 83628 字节）逐一对应。

## 脚步（2026-12-21 迁移并补记）

- 来源：OpenGameArt LPC「Footsteps Leather, Cloth, Armor」— https://lpc.opengameart.org/content/footsteps-leather-cloth-armor
- 作者：HaelDB；双许可 **CC0 1.0 / OGA-BY 3.0**，本项目取 CC0 1.0，可商用。
- 本地文件位于 `audio/footsteps/`，共 12 条 OGG：`step_cloth1..4.ogg`、`step_lth1.ogg`、`step_lth2.ogg`、`step_lth33.ogg`、`step_lth4.ogg`、`step_metal.ogg`、`step_metal (2..4).ogg`。
- 核对方式：原始压缩包 `steps.zip`（87827 字节）与页面 `footsteps.zip`（约 87.8 KB）文件名、大小一致；旧 `audio/footstep_1..4.ogg` 是其中 4 条皮革脚步的改名副本，已删除，改由 `_load_real()` 直接读取 `audio/footsteps/step_lth*.ogg` 作为默认脚步，材质脚步由 `STEP_MATERIAL_DIR = res://audio/footsteps/` 读取，均随包导出。

## 已移除的未核实/署名不全遗留音频（2026-12-21）

以下文件没有可用的商用授权凭证，已从 `audio/` 删除，`scripts/audio/sfx.gd` 也不再引用；对应玩法改为使用本记录中已核实的 CC0 素材或项目自合成音：

- **Tabasco 组 10 条**（`bolt_shot_1..3.wav`、`sks_shot_1..3.wav`、`cz52_shot_1..3.wav`、`shotgun_real_1.wav`）：原包 `creativecommons.txt` 写的是 CC-BY 3.0（Vincent Sevedge），但项目缺少署名与许可链接；为避免发布合规争议直接移除。
- **旧通用枪声 13 条**（`rifle_shot_1..4.wav`、`pistol_shot_1..4.wav`、`sniper_shot_1..4.wav`、`shotgun_shot_1.wav`）：仓库内没有来源与许可记录，无法确认可商用，移除。
- 旧 `audio/footstep_1..4.ogg`：与 `audio/footsteps/step_lth*.ogg` 重复，移除避免重复随包。
- `audio/raw/` 开发中间目录已移出仓库，不参与导出。

## 许可说明

- **CC0 1.0**（Creative Commons Zero）：作者放弃全部版权及相关权利，可商用、修改、再分发，无需署名。上表署名仅为来源追溯与致谢。
- 以上文件均未从 YouTube、游戏拆包或影视片段提取，来源页面与许可在下载/补记时已核对。

## 未采用的候选

- Freesound "Bullet_whiz.wav"（CGEffex，CC-BY 4.0）：2.54 秒，且由枪声/跳弹素材混合而成，含枪声，不符合“单独破空声”要求。
- Freesound "Real Bullet Flyby Sound"（qubodup，CC0）：仅 0.08 秒，低于 0.2 秒下限，且描述含可闻人声。
- Freesound "Futuristic Bullet Flyby - 5"（LiamG_SFX）：CC-BY-NC，禁止商用。
- Pixabay "Bullet Flyby (5)"（FilmmakersManual / freesound_community）：许可合格，但页面直链受 403 保护、无法在无浏览器环境下取得文件，故未采用。
