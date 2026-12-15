# TacticalStrike DLC 规范

> 校验与模板的操作说明以 [DLC校验与模板](DLC校验与模板.md) 为准；本文只讲数据规范。DLC 是**纯数据包**，不执行脚本，不能改引擎/工程版本，也不能改结算、经济与 AI 决策。

## 1. 包结构与加载

- 一个 DLC 是文件夹，至少包含 `dlc.json`，可选包内资源（GLB 模型等）。
- 运行时搜索目录：`res://dlc/<名>/dlc.json`、`user://dlc/<名>/dlc.json`、`user://mods/dlc/<名>/dlc.json`；只扫描这些目录的直接子目录，不递归到 `templates/` 下的模板。
- 按上述顺序扫描；后扫描的同 `id` 包会整包替换先扫描到的。坏包被隔离，不影响其它包。
- 启用状态保存在 `user://dlc_state.cfg` 的 `[dlc]` 段，`<id>=true/false`；未写配置时默认启用。顶层 `enabled` 也参与加载判断。
- 原版战役自身以 `dlc/core_campaign/dlc.json` 作为数据包表达；新包不得复用原版章节 id。

## 2. 顶层字段

只认以下 8 个字段：

| 字段 | 要求 |
|---|---|
| `id` | 非空字符串，全局唯一 |
| `name` | 非空字符串 |
| `version` | 版本字符串 |
| `author` | 作者字符串 |
| `description` | 说明字符串 |
| `enabled` | 布尔值 |
| `chapters` | 章节数组，可为空（空章节包回退内置战役） |
| `content` | 内容对象，只认下节列出的键 |

## 3. 内容覆盖（`content`）

`content` 只认 `items`、`item_overrides`、`weapons`、`weapon_overrides`、`enemies`、`enemy_overrides`、`models`。

- `items`：新增消耗品/弹药/任务物品（`consumable` / `ammo` / `mission_item`），`id` 不得与内置表冲突。
- `item_overrides`：只用于修改内置的耗材、弹药、任务物品表，浅合并且只能覆盖已有条目；不能改本包新增物品、配件或护甲。
- `weapons`：新增武器，字段只能使用 `WeaponDefs._make()` 读取的名字，见下节。`id` 不能与内置或包内已有武器重复。
- `weapon_overrides`：按武器 id 覆盖内置武器或本包新增武器；允许改数值字段，**不能改 `id`**。
- `enemies`：新增兵种条目，必须有 `id` 和 `kind`，`kind` 不能撞内置或包内重复。新 kind 只有兜底 AI，不建议在 DLC 里造新兵种。
- `enemy_overrides`：键是兵种 `kind`，只能覆盖已有 kind 的数值，**不能改 `kind`**。
- `models`：见第 5 节。

## 4. 武器字段（以 `WeaponDefs._make()` 为准）

必填：`id, name, caliber, slot, mode, style, fire_interval, mag, reserve, reload, range, optic, price, hip, ads`。
可选：`ammo, caliber_id, scale, pellets, shell, len, special, weight, sfx`。

- `id`：字符串，唯一；覆盖层不可改。
- `name`：显示名。`caliber`：口径字符串，如 `"5.56x45mm"`、`"9x19mm"`。
- `slot`：`large` 或 `sidearm`（旧文档里的 `primary` 已不存在）。
- `style`：`rifle` / `smg` / `shotgun` / `sniper` / `pistol` / `lmg`；`mode`：`auto` / `semi` / `bolt`，只有 `auto` 会推导为全自动。
- `fire_interval`、`reload`、`range`、`hip`、`ads` 为正数；`mag`、`reserve` 为非负整数；`price` 为正整数。
- `optic` 必须是内置配件表 `optic` 槽中的已有 id（模板示例用 `reddot_tube`；无瞄具可用机瞄 id，以 `weapon_defs.gd` 与配件表为准）。
- 旧字段名 `display_name`、`firing_mode`、`mag_size`、`max_range` 等不是合法 JSON 字段，会报错并提示正确字段；可选的 `caliber_id` 是合法字段。

修正后的新增武器示例（放进 `content.weapons` 数组；字段名以 `_make()` 为准，数值仅为示例）：

```json
{
  "id": "example_carbine_556",
  "name": "示例卡宾枪",
  "caliber": "5.56x45mm",
  "slot": "large",
  "mode": "auto",
  "style": "rifle",
  "fire_interval": 0.1,
  "mag": 30,
  "reserve": 120,
  "reload": 2.4,
  "range": 300,
  "optic": "reddot_tube",
  "price": 1800,
  "hip": 2.2,
  "ads": 0.25
}
```

覆盖内置武器时只写要改的字段，且不写 `id`：

```json
"weapon_overrides": {
  "ar15": { "price": 1900 }
}
```

注意：`id`/`name` 等对象属性名与 JSON 字段名不同；以本节的 `_make()` 字段为准，不要把旧的 `display_name`、`mag_size`、`firing_mode` 写进 DLC。

## 5. 模型映射（`models`）

- 键只能是 `weapon:<武器id>` 或 `character:<兵种kind>`，被引用的武器或兵种必须在原版或本包中存在。
- 路径必须使用正斜杠、以 `.glb` 结尾，且位于下列前缀之一：`res://dlc/<目录名>/`、`user://dlc/<目录名>/`、`user://mods/dlc/<目录名>/`；`<目录名>` 必须等于 `dlc.json` 所在文件夹名，不允许 `..` 跳出。
- `res://` 前缀会检查文件是否实际存在；`user://` 属于玩家数据目录，离线只检查路径结构。模型缺失或非法时回退默认模型。

## 6. 章节字段

章节字段与内置战役 `campaign.gd` 的 `CHAPTERS` 一致，常用字段如 `id, name, subtitle, map_id, map_size, time_mode, night, faction, enemy_count, objectives, extraction, boss, allies, reward_points, reward_credits, loadout, tips`；具体合法值与类型由校验器对照运行时表检查。

- `id` 必填、包内唯一，第三方包不能使用内置章节 id `01`–`04`。
- `tips` 每项只认 `at`（数值且 ≥ 0）和非空 `text`。
- `loadout.slots` 只认 `large1`、`large2`、`sidearm`；`attachments` 里的武器必须在 `slots` 中且配件 id 属于内置配件表；`ammo` 的槽位必须有已配武器且 `type` 为已知弹药；医疗只认内置 `MEDICAL_IDS`（`vital_monitor` 不在其中）。
- 可直接以 [最小模板](../dlc/templates/minimal/dlc.json) 为起点：一个 `ruined`/`small`/`day` 的 `bandit` 清剿章节，配原版 `ar15`、`pistol`，`content` 为空，不覆盖任何原版内容。模板位于 `dlc/templates/minimal/`，不会被运行时当成真实 DLC 加载；制作时复制到 `dlc/<目录名>/` 或 `user://dlc/<目录名>/` 后再改。

## 7. 校验流程

在项目根目录执行：

```powershell
& 'C:\Program Files\python\python.exe' tools/validate_dlc.py dlc/core_campaign/dlc.json dlc/templates/minimal/dlc.json
& 'C:\Program Files\python\python.exe' dev/dlc_validator_check.py
```

- 第一个命令是离线校验器：可传一个或多个 `dlc.json`，也可直接传包目录；退出码 0 通过、1 校验错误/路径不存在、2 运行时约束表读取失败。
- 第二个命令是校验器自测：当前 40 项全部通过（离线测试，不启动游戏）。
- 校验器是离线静态检查，不检查模型渲染、手感与数值平衡，也不能替代真机实际加载测试；通过后仍需进游戏实测自己的 DLC。完整校验范围见 [DLC校验与模板](DLC校验与模板.md)。
