# TacticalStrike

以单人战术射击为主、带局域网对抗的 3D 战术 FPS 个人项目（Godot）。定位是自己玩、验证 AI 与战术系统，不计划发售。

现状、关键数值、验证范围与边界一律以 [docs/游戏总览.md](docs/游戏总览.md) 为唯一权威；本文只是项目门面与导航。

## 当前速览

- 武器 39 把，其中 4 把为缴获限定、AA12 获取方式待定，共 5 把界面隐藏，商店/常规部署可见 34 把；数据真源是 `scripts/weapons/weapon_defs.gd`。
- 任务目标 13 种，敌人 13 兵种、6 派系；生涯 60 张合同，战役 4 章。
- 已含真实外部 GLB 模型、WAV/OGG/MP3 音频与霞鹜文楷字体；不再是“纯程序化、无外部素材”。
- `project.godot` 声明的引擎特性为 Godot 4.7、Forward Plus；本机实际用 4.8 引擎运行，不擅自改工程特性版本。
- 最近一轮（2026-12-19 晚）：配装网格升级塔科夫式拖放体验——仓库与出战盘共用绿/红落点预览、随抓取位置对齐的上层浮框；同盘取放/旋转与单件邻物原子互换，跨盘保留旋转落位，冲突时拒绝并保留原物。生涯终端军需处升级采购工作台——多词搜索、八类货架与装具二级筛选、悬停/点选详情、右侧待购清单；加购/调整不扣款，确认购买才逐项重验权限/余额/库存并结算，部分失败保留余量。同日此前已完成：军需处武器/装具按份实物术语（普通部署台与军需处可购买，基地军火库只配装）、终端保留 TREE 并移除重复 PERMIT 图标、改枪台详情与真实参数、护具读档/配装守恒修复；配装原六护具槽、真实检视、不新增胸挂预设。更早的枪械/建筑/音乐/人物/Boss/地图资产升级见总览 2.1、2.2、4.6。
- 真实引擎生涯代表集 4/4（第 2、6、10、60 张，seed=7727）通过，不代表全量 60 张；GLB 结构校验 77/77、临街构件审查 14/14、程序化音乐与 DLC 离线校验器及 40 项自测为此前专项记录。以上均为 headless/离线验证，不是图形实机试玩或真人操作手感验收，人物仍是风格化程序化模型、非商业 AAA。统一回归默认 29 套于 2026-12-19 17:02 批全过（pass=29 fail=0 timeout=0 total=378.53s exit=0；`lint` 165 脚本 0 失败、`loadout_menu_check` 78/78、`supply_app_check` 288/288、`shop_check` 140/140、`mcode_supply_gear_check` 42/42、`career_live` 代表集 4/4；退出时引擎资源清理提示见总览 2.2），详见总览 2.2。

## 运行与校验

用 Godot 打开项目根目录的 `project.godot` 运行（本机引擎在 `D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`）。智能体默认只做 headless 回归，非必要不主动启动图形前端；经授权的离线取证也优先用 Blender 串行渲染，避免并发 Godot 渲染实例，动手前先读根工作区协作规则。

在项目根执行：

```powershell
# 默认真实引擎回归 29 套：lint、dlc_check、ai_behavior_check、ai_tactics_check、ai_command_check、building_kit_check、facade_layout_check、music_check、character_rig_check、loadout_check、career_tree_check、medical_menu_check、weapon_grid_check、shop_check、deploy_grid_check、aa12_check、training_check、tree_graph_check、upgrade_tree_check、tarkov_loadout_check、loadout_menu_check、insurance_gear_check、mcode_supply_gear_check、supply_app_check、gear_conservation_check、weapon_bench_check、product_fixes_check、career_check、career_live
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dev\run_regression.ps1
# 单独跑完整冒烟等（日志写到 TEMP，超限自动终止子进程；-Suite all 跑全部）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dev\run_regression.ps1 -Suite smoke
# 人物外观/渲染接线、新瓦片与地图专项（已登记为可选套件）
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\dev\run_regression.ps1 -Suite character_appearance_check,pvis_check,character_booth_check,new_tiles_check,ruined_map_check,ind04_map_check
# DLC 离线校验（不启动游戏）
& 'C:\Program Files\python\python.exe' tools/validate_dlc.py dlc/core_campaign/dlc.json dlc/templates/minimal/dlc.json
& 'C:\Program Files\python\python.exe' dev/dlc_validator_check.py
# GLB 结构、面数预算与退化面校验
& 'C:\Program Files\python\python.exe' tools/check_glb.py --quiet
# 临街套件合同：无假玻璃、洞口留空、材质前缀与退化面
& 'C:\Program Files\python\python.exe' tools/blender/facade_review.py
# 手枪/人物离线审阅渲染与结构校验（输出到 TEMP，不写仓库；非图形实机截图）
& 'D:\software\Blender 5.3\blender.exe' --background --python tools/blender/pistol_review.py -- assets/weapons/p320.glb "$env:TEMP\p320_review" side,hero
& 'D:\software\Blender 5.3\blender.exe' --background --python tools/blender/character_review.py -- --glb assets/characters/soldier_body.glb --out "$env:TEMP\ts_char_review\review" --tag review --views front,face --samples 16
```

## 目录

| 路径 | 说明 |
|---|---|
| `scripts/` | 游戏逻辑：生涯/战役/状态/武器/AI/玩家/UI 等 |
| `dlc/core_campaign/` | 原版战役的数据包 |
| `dlc/templates/minimal/` | 最小 DLC 模板（仅模板，不会被当作真实 DLC 一级目录扫描） |
| `tools/validate_dlc.py` | DLC 离线校验器 |
| `tools/check_glb.py` | GLB 结构、退化面、面数与节点预算校验器 |
| `tools/blender/` | 枪械、建筑套件、基地与道具的 Blender 生成源和离线审阅脚本 |
| `dev/run_regression.ps1` | 统一回归入口：显式子进程、超时与 UTF-8 日志 |
| `dev/` | 开发场景、自检脚本（含 AI 战术、DLC、生涯真实引擎检查）等 |
| `assets/` | 外部模型、音频、字体（`fonts/OFL.txt` 保留） |
| `docs/` | 权威总览、规范与规划 |

## 文档导航

| 想做/想查 | 看哪里 |
|---|---|
| 现状、数值口径、验证边界、未实现 | [docs/游戏总览.md](docs/游戏总览.md)（唯一权威） |
| 接手开发 | [TacticalStrike-交接文档.md](TacticalStrike-交接文档.md) |
| 生涯玩法与边界 | [TacticalStrike-生涯模式说明.md](TacticalStrike-生涯模式说明.md) |
| 按键与局内操作 | [操作说明.md](操作说明.md) |
| 设计红线 | [docs/DESIGN_RULES.md](docs/DESIGN_RULES.md) |
| DLC 制作与校验 | [docs/DLC规范.md](docs/DLC规范.md)、[docs/DLC校验与模板.md](docs/DLC校验与模板.md) |
| 后续计划 / 历史动画规划 | [docs/PLAN.md](docs/PLAN.md)、[docs/ANIMATION_PLAN.md](docs/ANIMATION_PLAN.md)（均不代表已实现） |
| IND-04 地图专项 | [docs/IND-04-废弃工厂.md](docs/IND-04-废弃工厂.md) |
