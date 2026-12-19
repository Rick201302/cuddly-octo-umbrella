# TacticalStrike 交接文档

接手先读 [docs/游戏总览.md](docs/游戏总览.md)——它是现状、关键数值、验证范围与边界的唯一权威；本文只列接手时最需要知道的现状与约束，不重复历史流水账。

## 当前状态（2026-12-19 核对）

- **武器**：`scripts/weapons/weapon_defs.gd` 的 `DATA` 共 39 条；`UI_HIDDEN` 为 `hk416x`、`dmrx`、`ump45x`、`ash12`、`aa12` 5 把界面隐藏：前 4 把为缴获限定，AA12 获取方式待定（暂不掉落/不进商店/不进配装）；商店/常规部署可见 34 把。文件顶部“二十把”的注释是旧的；`SLOT_ORDER = ["large", "sidearm"]`。
- **任务目标**：13 种（`clear_area`、`intel`、`destroy`、`defend`、`assassinate`、`sabotage`、`rescue`、`recover`、`recon`、`defuse`、`sabotage_grid`、`destroy_radio`、`holdout`）。任务行动为单机玩法。
- **生涯**：`scripts/game/career_contracts.gd` 共 60 张合同，前 4 张为训练；四幕区间 1–10、11–28、29–48、49–60；固定 12 + 随机 48。第 60 张为 Boss + 180 秒死守 + 三选一（`escape→A`、`intel→C`、`kill→B`，主界面“继续打”为 `fight`）。A 线现金门槛 95000（末三张成功结算窗口）、C 线情报 ≥15 且剧情档案 ≥10。详见 [生涯模式说明](TacticalStrike-生涯模式说明.md) 与总览 4.1。
- **战役**：`scripts/game/campaign.gd` 四章（入城、断电、求救、清算）；全部首通后一次性发放 `REWARD_POINTS = 0`、`REWARD_CREDITS = 20000`，重玩不发。旧文档的“+5 技能点 / ¥10000”作废。
- **世界与终端**：13 兵种、6 派系（bandit 铁锈帮、irregular 亡命佣兵、taliban 曜石保安、blackfox 暗影小队、boss_squad 精英小队、shadow_final 终局暗影）；基地终端现有 MAIL / ARCHIVE / GIG / INS / SUPPLY（军需处，八分区货架）/ TREE（升级树）六款，重复的 PERMIT 许可图标已移除；许可/解锁数据、大厅生涯授权表与树门禁仍保留，不能删 `permit_app.gd`/`permit_table.gd` 的共享实现。大厅「DLC 行动模式」页按启用 DLC 列出战役；每日任务唯一入口为 GIG；基地军火库只做配装，不再提供购买（点选未拥有装具只提示去终端军需处，相关回调也有硬闸），普通部署台与终端军需处购买不受影响。
- **训练场**：钢靶全部替换为穿真实护甲的人形试炼靶 `scripts/game/trial_dummy.gd`（`StaticBody3D` layer 4，胶囊镜像 `enemy`，护甲走 `Loadout` 的 `covers`/`block_chance`：挡下不倒、未挡下一发倒、1.6 秒复位，移动/弹出保留）；展示台 `scripts/game/character_stand.gd` 改为可直接射击试甲的 `StaticBody3D` 并新增护甲等级牌；训练合同局仍无展示台。
- **升级树**：终端新增 TREE 应用（`scripts/ui/terminal/apps/upgrade_app.gd` + 共享视图 `scripts/ui/upgrade_tree_view.gd`），大厅树页复用同一视图，升级后返回生涯页；`GameState.buy_item` 对配件补 `tree_gate` 门禁（`scripts/game/game_state.gd:4854`），未解锁配件不可买断。
- **配装与保险**：军需处武器/装具按份购买实物：每次购买新增一份，阵亡/任务失败结算只扣带进场/穿进场的那一份，开局隐式配发件不扣，额外买来的开局同款则照扣；`armory/starter_copies_v2` 标记让读档保留这些实物副本，无标记旧档首次读仍过滤历史 starter 条目。护板份数仍按 id 展示、首次装板可填满胸挂插槽，未扩成逐板实物经济。配件/瞄具为背包实体物品（`att:`/`optic:` 卡以 `item_count` 为真相源，旧档 `open()` 一次性补发防无限复活）；拖拽到枪卡安装（`_install_attachment_on_gun`），当前手持枪的瞄具走耗时换镜通道，配件可丢弃。保险第六条装备返还险：每局限 1 张、保费 = 被保枪 + 配件总值 × 10%、单局最多 12 件、阵亡延迟 1 局原物返还物资库、不占现金险 2 张名额。配装菜单有仓库搜索/五类筛选/稳定整理/六护具槽/真实参数检视；2026-12-19 晚网格拖拽升级为顶层随抓取位置对齐浮框与正常尺寸/朝向的绿/红目标预览，同盘取放/旋转与单件邻物原子互换，跨盘保留旋转落位、冲突拒收不吞卡（`inventory_grid_view.gd`、`inventory_model.gd`、`deploy_screen.gd`）。生涯终端军需处（`supply_app.gd`）为待购清单式采购台：多词搜索/八类与装具二级筛选、悬停/点选真实详情、拖入/双击/按钮加购不扣款，确认购买才逐项重验结算并保留失败余量；`purchase(cat,id)` 直接购买仍保留。武器页右侧详情为改枪台：悬停或点选只切换预览，只有当前编辑位已装备且可用的枪可改装，数值用真实 `WeaponController` 配件乘区，预览提示区分 GLB 与程序化枪身，原厂还原把付费件退回库存；面板伤害是基准×配件，不是加弹种/距离衰减后的实战单发。
- **环境**：`project.godot` 声明特性 4.7 / Forward Plus，默认 `msaa_3d=0` + TAA；本机实际用 Godot 4.8 运行，不要擅自改工程版本。项目已有真实外部 GLB、WAV/OGG/MP3 与 `assets/fonts/LXGWWenKaiScreen.ttf`，随附 `assets/fonts/OFL.txt`（LXGW 版权声明 + SIL OFL 1.1 全文），不要删。
- **DLC**：`DlcManager` 纯数据加载；离线校验器 `python tools/validate_dlc.py <dlc.json或目录...>`、模板 `dlc/templates/minimal/dlc.json`、自测 `dev/dlc_validator_check.py`（40 项通过）均已落地；规则见 [docs/DLC规范.md](docs/DLC规范.md) 与 [docs/DLC校验与模板.md](docs/DLC校验与模板.md)。
- **模型与角色**：`tools/blender/` 可重建 39 把枪、临街/厂房套件、基地与道具，五把旧手枪已重做为独立硬表面细节库；`tools/blender/pistol_review.py` 做专用 EEVEE 预览。`tools/gen_soldier_glb.py` 生成共享 `assets/characters/soldier_body.glb`（13 骨全身蒙皮、护目镜罩眼与呼吸面罩遮脸、布军服/弧形防弹板/胸挂/背板，38834 面、5 材质含 `MatGoggle`）与兼容的 `soldier_arms.glb` 静态臂回退；`tools/character_review.py` 为 Cycles 审查（加载真实 HK416 姿态，不导出审阅布纹）。`HumanoidRig` 的 13 骨、两臂 IK、肩带前伸 0.05m/支撑手沿枪回收 0.19m 上限、`character_rig_check.tscn` 真数据断言；`CharacterMaterials` 运行时 64×64 织纹法线；旧 7 骨/`procedural_body` 保留。`CharacterAppearance` + `PlayerVisual` 默认 `integrated`，`overlay` 旧方块回退；`appearance_profile/slot_tags` 只预留接口，未接实际装备。无指骨/内嵌动画/布料碰撞，偏风格化程序化军事人物，不能称商业 AAA。
- **建筑与音频**：`tile_kit.gd` 负责普通房/店面/楼层、逐窗空调/阳台与窗扇/真玻璃，新增 `house_shopflat`（两层商住）与 `house_cornerstore`（转角双入口）；`tile_props.gd` 新增售货机/电话亭/垃圾箱/变压器，`door_system.gd` 已补两房门扇。`building_kit.gd` 掩体、AABB 与高度随旋转修正。四张地图预设/生成器与废土城区容量已调整，数值与警告见总览 4.7。`music_synth.gd` 为 32 kHz 立体声四层独立编曲，`music_director.gd` 支持驻留切换、等功率淡变与并行后备合成；真实 stem 仍优先。

## 验证边界（不要夸大）

- **2026-12-19 晚本轮专项（headless）**：`loadout_menu_check` 78/78 验证浮框不裁剪/抓取偏移与绿红目标框、同盘取放、单件原子互换、旋转扩大占地冲突拒收与布局不变、合法旋转换位、跨盘旋转预览/落位/拒收保值、拖回仓库保留实物；`supply_app_check` 288/288 验证搜索不清空待购、拖入/双击/按钮加购与合并/增减/清空不扣款、总价、确认购买逐项重验与部分失败余量、既有配额/权限沿用；本批 `shop_check` 140/140、`mcode_supply_gear_check` 42/42、`gear_conservation_check` 44/44、`weapon_bench_check` 106/106、`deploy_grid_check` 64/64、`tarkov_loadout_check` 123/123、`upgrade_tree_check` 62/62 全过；`lint` 165 个脚本 0 失败。同日较早前 `shop_check` 124/124、`mcode_supply_gear_check` 33/33 为旧断言数。这些是真实节点/数据逻辑的 headless 断言，不是图形实机手感、真实 OS 鼠标操作或排版目检。
- **统一回归**：2026-12-19 17:02 批 `pass=29 fail=0 timeout=0 total=378.53s exit=0`，日志 `%TEMP%\ts_regression_round15_final\20261219-170212`；29 份引擎 `.log` 无真实 ERROR/WARNING/FAIL，`.err.txt` 仍有退出期资源清理提示（本批 `ai_behavior_check` WARNING 24 ObjectDB / ERROR 9 resources still in use，计数随运行波动；`training_check` 与 `weapon_bench_check` 各 WARNING 2 ObjectDB；均退出码 0、断言通过，未冒称全通道零告警）。默认清单共 29 套：`lint`、`dlc_check`、`ai_behavior_check`、`ai_tactics_check`、`ai_command_check`、`building_kit_check`、`facade_layout_check`、`music_check`、`character_rig_check`、`loadout_check`、`career_tree_check`、`medical_menu_check`、`weapon_grid_check`、`shop_check`、`deploy_grid_check`、`aa12_check`、`training_check`、`tree_graph_check`、`upgrade_tree_check`、`tarkov_loadout_check`、`loadout_menu_check`、`insurance_gear_check`、`mcode_supply_gear_check`、`supply_app_check`、`gear_conservation_check`、`weapon_bench_check`、`product_fixes_check`、`career_check`、`career_live`。
- **生涯真实引擎代表集**：本批 `career_live` 74.87s 通过，seed=7727 的 #02/#06/#10/#60 代表集通过 4、失败 0、跳过 0，`career_check` 66.51s 通过。 边界：用导演级 `_complete_objective` 推进目标，跳过真实按键、瞄准射击、按住 F 终端拷贝与终局 180 秒守点；全量 60 张与真人手感/平衡验收尚未完成，不能写成全量通关。
- **历史离线基线**：DLC 40 项为离线自测通过（不启动游戏，不替代真实载入、渲染与平衡验证）；GLB 结构校验 77/77、临街严格审查 14/14、程序化音乐 109 项断言、`character_rig_check` 69 条断言是 2026-12-17/16 历史批次记录，不等于图形实机观感、全部动画或 GPU 性能验收。Blender 成片为离线人工审阅，不是 Godot 图形实机截图；人物为程序化风格化模型、非商业 AAA，无指骨/内嵌动画/布料碰撞，未做第一人称防穿帮或装备驱动换装。新瓦片/外观/pvis/ruined/ind04 等仍登记为可选专项（`character_booth_check` 本轮已单独跑过并通过）；地图既有警告与数据边界见总览 2.3、4.7。

## 关键数据真源

| 事实 | 文件 |
|---|---|
| 武器表、字段构造、隐藏名单 | `scripts/weapons/weapon_defs.gd`（`DATA`、`UI_HIDDEN`、`_make()`） |
| 生涯合同、结局常量与判定 | `scripts/game/career_contracts.gd`（`ENDING_A_CASH`、`INTEL_TOTAL`、`RESOLUTION_ENDINGS`、`ending_for` 等） |
| 结算、经济、商店与配件真源 | `scripts/game/game_state.gd`、`scripts/game/items.gd` |
| 保险与第六条装备返还险 | `scripts/game/insurance.gd`、`scripts/ui/terminal/apps/insurance_app.gd` |
| 终局三选一交互 | `scripts/main.gd`（`_open_final_choice`） |
| 战役章节与奖励 | `scripts/game/campaign.gd`（`CHAPTERS`、`REWARD_POINTS`、`REWARD_CREDITS`） |
| 训练场试炼靶与展示台 | `scripts/game/trial_dummy.gd`、`scripts/game/character_stand.gd` |
| 终端应用与升级树共享视图 | `scripts/ui/terminal/apps/`、`scripts/ui/upgrade_tree_view.gd` |
| DLC 运行时与校验 | `scripts/game/dlc_manager.gd`、`tools/validate_dlc.py` |

## 接手约束

1. 改代码或文档前先按根工作区的 `.ai_work` 协作规则报备认领；只提交自己声明的路径。
2. 设计红线见 [docs/DESIGN_RULES.md](docs/DESIGN_RULES.md)：禁屏幕 killfeed、hitmarker 未授权不做、烟内不加精度惩罚、直升机不可击落、升级只作用于枪械与物品、禁止角色身体属性成长。
3. 下一步计划看 [docs/PLAN.md](docs/PLAN.md)；[docs/ANIMATION_PLAN.md](docs/ANIMATION_PLAN.md) 是历史规划，都不代表已实现。
4. 关键数值变了先改 `docs/游戏总览.md`，再让其他文档引用；不要往旧文档末尾追加修订流水账。
