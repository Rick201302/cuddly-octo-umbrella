# TacticalStrike 交接文档

接手先读 [docs/游戏总览.md](docs/游戏总览.md)——它是现状、关键数值、验证范围与边界的唯一权威；本文只列接手时最需要知道的现状与约束，不重复历史流水账。

## 当前状态（2026-12-16 核对）

- **武器**：`scripts/weapons/weapon_defs.gd` 的 `DATA` 共 38 条；`UI_HIDDEN` 为 `hk416x`、`dmrx`、`ump45x`、`ash12` 4 把缴获限定，商店/常规部署 34 把。文件顶部“二十把”的注释是旧的；`SLOT_ORDER = ["large", "sidearm"]`。
- **任务目标**：13 种（`clear_area`、`intel`、`destroy`、`defend`、`assassinate`、`sabotage`、`rescue`、`recover`、`recon`、`defuse`、`sabotage_grid`、`destroy_radio`、`holdout`）。任务行动为单机玩法。
- **生涯**：`scripts/game/career_contracts.gd` 共 60 张合同，前 4 张为训练；四幕区间 1–10、11–28、29–48、49–60；固定 12 + 随机 48。第 60 张为 Boss + 180 秒死守 + 三选一（`escape→A`、`intel→C`、`kill→B`，主界面“继续打”为 `fight`）。A 线现金门槛 95000（末三张成功结算窗口）、C 线情报 ≥15 且剧情档案 ≥10。详见 [生涯模式说明](TacticalStrike-生涯模式说明.md) 与总览 4.1。
- **战役**：`scripts/game/campaign.gd` 四章（入城、断电、求救、清算）；全部首通后一次性发放 `REWARD_POINTS = 0`、`REWARD_CREDITS = 20000`，重玩不发。旧文档的“+5 技能点 / ¥10000”作废。
- **世界与终端**：13 兵种、6 派系（bandit 铁锈帮、irregular 亡命佣兵、taliban 曜石保安、blackfox 暗影小队、boss_squad 精英小队、shadow_final 终局暗影）；基地终端现为 MAIL / PERMIT / ARCHIVE / GIG / INS 五款。
- **环境**：`project.godot` 声明特性 4.7 / Forward Plus，默认 `msaa_3d=0` + TAA；本机实际用 Godot 4.8 运行，不要擅自改工程版本。项目已有真实外部 GLB、WAV/OGG/MP3 与 `assets/fonts/LXGWWenKaiScreen.ttf`，随附 `assets/fonts/OFL.txt`（LXGW 版权声明 + SIL OFL 1.1 全文），不要删。
- **DLC**：`DlcManager` 纯数据加载；离线校验器 `python tools/validate_dlc.py <dlc.json或目录...>`、模板 `dlc/templates/minimal/dlc.json`、自测 `dev/dlc_validator_check.py`（40 项通过）均已落地；规则见 [docs/DLC规范.md](docs/DLC规范.md) 与 [docs/DLC校验与模板.md](docs/DLC校验与模板.md)。
- **模型与角色**：`tools/blender/` 可重建 38 把枪、临街/厂房套件、基地与道具，五把旧手枪已重做为独立硬表面细节库；`tools/blender/pistol_review.py` 做专用 EEVEE 预览。`tools/gen_soldier_glb.py` 生成共享 `assets/characters/soldier_body.glb`（13 骨全身蒙皮、护目镜罩眼与呼吸面罩遮脸、布军服/弧形防弹板/胸挂/背板，38834 面、5 材质含 `MatGoggle`）与兼容的 `soldier_arms.glb` 静态臂回退；`tools/character_review.py` 为 Cycles 审查（加载真实 HK416 姿态，不导出审阅布纹）。`HumanoidRig` 的 13 骨、两臂 IK、肩带前伸 0.05m/支撑手沿枪回收 0.19m 上限、`character_rig_check.tscn` 真数据断言；`CharacterMaterials` 运行时 64×64 织纹法线；旧 7 骨/`procedural_body` 保留。`CharacterAppearance` + `PlayerVisual` 默认 `integrated`，`overlay` 旧方块回退；`appearance_profile/slot_tags` 只预留接口，未接实际装备。无指骨/内嵌动画/布料碰撞，偏风格化程序化军事人物，不能称商业 AAA。
- **建筑与音频**：`tile_kit.gd` 负责普通房/店面/楼层、逐窗空调/阳台与窗扇/真玻璃，新增 `house_shopflat`（两层商住）与 `house_cornerstore`（转角双入口）；`tile_props.gd` 新增售货机/电话亭/垃圾箱/变压器，`door_system.gd` 已补两房门扇。`building_kit.gd` 掩体、AABB 与高度随旋转修正。四张地图预设/生成器与废土城区容量已调整，数值与警告见总览 4.7。`music_synth.gd` 为 32 kHz 立体声四层独立编曲，`music_director.gd` 支持驻留切换、等功率淡变与并行后备合成；真实 stem 仍优先。

## 验证边界（不要夸大）

- DLC 的 40 项是离线自测通过；离线校验不启动游戏，不替代真实载入、渲染与平衡验证。
- **生涯真实引擎代表集 4/4 已通过**（seed=7727，第 2、6、10、60 张；通过 4、失败 0、跳过 0）；**全量 60 张与真人手感/平衡验收尚未完成**。代表集用导演级 `_complete_objective`、跳过真实按键/战斗操作/终局 180 秒守点，细节见总览 2.2；不能写成全量通关。
- 统一回归默认十套（lint、DLC、AI 行为/战术、自建楼、立面分布、程序化音乐、新的 `character_rig_check`、生涯检查、生涯代表集）。最近一批结果、日志路径与警告以总览 2.2 为准；新瓦片/外观/booth/ruined/ind04 等仍登记为可选专项；地图既有警告与数据边界见 2.3、4.7。
- 模型 76/76、临街严格审查 14/14、音乐 97 项断言只是离线结构/数值/信号验证；`character_rig_check` 69 条断言验证真实 Skeleton 13 骨、手骨对齐握点、换枪后重解，以及 NaN 速度/朝向冲击下骨架不被毒化，不等于实机观感、全部动画或性能验收。Blender 成片为离线人工审阅，不等于 Godot 图形实机截图、GPU 帧耗时或真人听感/声卡验收。角色是风格化程序化人物而非商业 AAA；无指骨/内嵌动画，未做第一人称防穿帮、装备驱动换装、真人 GPU 性能或全图节奏验收。历史数字以各脚本最新输出为准。

## 关键数据真源

| 事实 | 文件 |
|---|---|
| 武器表、字段构造、隐藏名单 | `scripts/weapons/weapon_defs.gd`（`DATA`、`UI_HIDDEN`、`_make()`） |
| 生涯合同、结局常量与判定 | `scripts/game/career_contracts.gd`（`ENDING_A_CASH`、`INTEL_TOTAL`、`RESOLUTION_ENDINGS`、`ending_for` 等） |
| 结算、经济、保险等 | `scripts/game/game_state.gd` |
| 终局三选一交互 | `scripts/main.gd`（`_open_final_choice`） |
| 战役章节与奖励 | `scripts/game/campaign.gd`（`CHAPTERS`、`REWARD_POINTS`、`REWARD_CREDITS`） |
| DLC 运行时与校验 | `scripts/game/dlc_manager.gd`、`tools/validate_dlc.py` |

## 接手约束

1. 改代码或文档前先按根工作区的 `.ai_work` 协作规则报备认领；只提交自己声明的路径。
2. 设计红线见 [docs/DESIGN_RULES.md](docs/DESIGN_RULES.md)：禁屏幕 killfeed、hitmarker 未授权不做、烟内不加精度惩罚、直升机不可击落、升级只作用枪械物品、禁止角色身体属性成长。
3. 下一步计划看 [docs/PLAN.md](docs/PLAN.md)；[docs/ANIMATION_PLAN.md](docs/ANIMATION_PLAN.md) 是历史规划，都不代表已实现。
4. 关键数值变了先改 `docs/游戏总览.md`，再让其他文档引用；不要往旧文档末尾追加修订行。
