# TacticalStrike

以单人战术射击为主、带局域网对抗的 3D 战术 FPS 个人项目（Godot）。定位是自己玩、验证 AI 与战术系统，不计划发售。

现状、关键数值、验证范围与边界一律以 [docs/游戏总览.md](docs/游戏总览.md) 为唯一权威；本文只是项目门面与导航。

## 当前速览

- 武器 38 把，其中 4 把为缴获限定、界面隐藏，商店/常规部署可见 34 把；数据真源是 `scripts/weapons/weapon_defs.gd`。
- 任务目标 13 种，敌人 13 兵种、6 派系；生涯 60 张合同，战役 4 章。
- 已含真实外部 GLB 模型、WAV/OGG/MP3 音频与霞鹜文楷字体；不再是“纯程序化、无外部素材”。
- `project.godot` 声明的引擎特性为 Godot 4.7、Forward Plus；本机实际用 4.8 引擎运行，不擅自改工程特性版本。
- 生涯在真实引擎上的全量验证尚未完成；DLC 离线校验器与 40 项自测已通过，详见总览。

## 运行与校验

用 Godot 打开项目根目录的 `project.godot` 运行（本机引擎在 `D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe`；智能体不要主动运行游戏）。

DLC 离线校验（在项目根执行，不启动游戏）：

```powershell
& 'C:\Program Files\python\python.exe' tools/validate_dlc.py dlc/core_campaign/dlc.json dlc/templates/minimal/dlc.json
& 'C:\Program Files\python\python.exe' dev/dlc_validator_check.py
```

## 目录

| 路径 | 说明 |
|---|---|
| `scripts/` | 游戏逻辑：生涯/战役/状态/武器/AI/玩家/UI 等 |
| `dlc/core_campaign/` | 原版战役的数据包 |
| `dlc/templates/minimal/` | 最小 DLC 模板（仅模板，不会被当作真实 DLC 一级目录扫描） |
| `tools/validate_dlc.py` | DLC 离线校验器 |
| `dev/` | 开发场景、自检脚本 `dlc_validator_check.py` 等 |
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
