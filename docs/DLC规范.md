# DLC 规范

TacticalStrike 的 DLC 是**纯数据包**：只有一个 `dlc.json` 加若干资源文件（模型、贴图、音频），
不执行任何脚本，不允许 `res://` 之外的绝对路径。加载器在 `scripts/game/dlc_manager.gd`，
原版四章战役本身就是第一个 DLC：`res://dlc/core_campaign/dlc.json`。

## 目录与搜索顺序

| 目录 | 用途 |
|---|---|
| `res://dlc/<任意名>/dlc.json` | 随游戏分发的内置 DLC |
| `user://dlc/<任意名>/dlc.json` | 玩家安装的 DLC |
| `user://mods/dlc/<任意名>/dlc.json` | 模组页目录下的 DLC |

每层只认一级子目录，包自身的目录名不作要求。按上表顺序扫描；**同一个 `id` 出现在多处时，后扫描到的整个包替换先扫描到的**。
启用状态存在 `user://dlc_state.cfg`（`[dlc]` 段，`id=true/false`），与存档槽无关，换槽依然生效；
没写过的包默认启用（`dlc_manager.gd:284`）。

## dlc.json 结构

```json
{
  "id": "core_campaign",
  "name": "原版战役",
  "version": "1.0.0",
  "author": "TacticalStrike",
  "description": "原版四章战役：入城、断电、求救、清算。",
  "enabled": true,
  "chapters": [],
  "content": {
    "items": [],
    "item_overrides": {},
    "weapons": [],
    "weapon_overrides": {},
    "enemies": [],
    "enemy_overrides": {},
    "models": {}
  }
}
```

顶层键只有这 8 个会被读取（`dlc_manager.gd:17`），其余忽略。全部可省略：
缺 `id` 时用目录名兜底，缺 `name` 时同样用目录名。

- `enabled`：默认启用状态，会被 `user://dlc_state.cfg` 里的用户选择覆盖。
- **坏包不会让游戏崩**：`dlc.json` 不是合法 JSON 对象时，该包装载失败、`error` 字段记原因、
  强制停用，其它包照常工作。字段类型不对一律当没写。

## chapters：剧情章节

数组，每项是一章，字段与 `scripts/game/campaign.gd` 的 `CHAPTERS` 完全一致：

```json
{
  "id": "01", "name": "入城", "subtitle": "...",
  "map_id": "ruined", "map_size": "small", "time_mode": "day", "night": false,
  "faction": "bandit", "enemy_count": 6,
  "objectives": ["clear_area", "intel"], "extraction": true,
  "boss": false, "allies": 2, "reward_points": 0, "reward_credits": 1500,
  "loadout": {}, "tips": []
}
```

- 只校验 `id` 非空（`name` 缺失时用 `id` 填）；其余字段原样透传给 `campaign.gd`。
- **章节 id 全局唯一**：多个已启用 DLC 声明同一 id 时，以扫描顺序靠前的包为准，后面的静默丢弃
  （`dlc_manager.gd:313-318`，避免同名章节把玩家存档指向另一章）。
- 所有已启用包的章节按包顺序拼接，大厅「剧情」页按包分组显示，解锁顺序沿用 `campaign.gd`
  （第一章恒开，其余要前一章通关）。
- 一个 `chapters` 为空的包不影响原版战役：`campaign.gd` 在 `chapters()` 返回空时退回内置 `CHAPTERS`。

## content.items / content.item_overrides：物品

`items` 是**新增物品**，每项必须带 `id` 与 `kind`，否则整条丢弃（`dlc_manager.gd:342-346`）。
`kind` 决定它进哪张表：`consumable` / `ammo` / `mission_item`（其它 kind 目前不会被查询到）。

`item_overrides` 是 `{ "物品id": { 要覆盖的字段 } }`，只能改**已存在**的 id，
未命中的新 id 被忽略（新增请用 `items`）。合并方式是字典浅合并：给出的键覆盖原值，
没给出的键保持原值（`Items._dlc_patch` 用 `duplicate()` 后 `merge(extra, true)`）。

```json
{
  "item_overrides": {
    "bandage": { "name": "战地绷带", "price": 320 }
  },
  "items": [
    { "id": "test_stim", "kind": "consumable", "name": "试验兴奋剂", "price": 260,
      "heal": 10, "adrenaline": 6 }
  ]
}
```

生效位置：`Items.consumable()` / `all_consumables()` / `ammo_def()` / `ammo()` / `mission_item()`，
以及统一入口 `Items.item(id)`（`scripts/game/items.gd`）。

**能改的字段就是这些查询函数返回字典里本来就有的键**，例如耗材的 `name`/`price`/`desc`/`heal`/
`blood`/`stop_bleed`/`pain`/`stamina`/`weight`，弹药的 `name`/`price`/`damage`/`pen` 等。
**物品效果的计算写死在 `scripts/player/player.gd` 的 `use_medical()` / `_finish_medical()`**，
DLC 只能改这些字段的数值，改不了效果逻辑（要新效果就得改代码，不在 DLC 范围内）。

## content.weapons / content.weapon_overrides：武器

`weapons` 新增武器，`id` 必填。数值走 `WeaponDefs._make()` 同一条构造链，
合法键与 `scripts/weapons/weapon_defs.gd` 的 `DATA` 表一致：`id`/`display_name`/`caliber`/
`slot`/`firing_mode`/`ammo_id`/`caliber_id`/`damage_scale`/`fire_interval`/`mag_size`/
`reserve`/`reload`/`shell_reload`/`max_range`/`pellets`/`automatic`/`optic`/`price` 等。

`weapon_overrides` 是 `{ "武器id": { 覆盖字段 } }`，在 `_make()` 第一行合并，所以**任何 DATA 表里的
武器都能改**（伤害系数、射速、弹匣、后坐、价格、显示名）。

```json
{
  "weapon_overrides": { "ar15": { "display_name": "测试 M4", "price": 12345 } },
  "weapons": [ { "id": "test_smg", "display_name": "试验冲锋枪", "caliber": "9mm",
                 "slot": "primary", "mag_size": 30, "fire_interval": 0.06 } ]
}
```

新武器会自动进 `all()` / `by_id()` / `by_slot()`，因而军械库、商店、配装都能看到；
是否算「特殊武器」由 `is_special()` 的既有规则决定，DLC 不额外开洞。

## content.enemies / content.enemy_overrides：敌人

`enemy_overrides` 形状照抄 `scripts/ai/factions.gd:121` 的 `apply_modifiers()`：
`{ "兵种kind": { 覆盖字段 } }`，用 `duplicate(true)` 后 `merge` 进 `EnemyTypes.by_kind()` 的返回值。
可以改 `health`/`speed`/`damage_scale`/`accuracy`/`reaction`/`fov`/`armor`/`weapon`/`loot` 等
`enemy_types.gd` 里各 `_kind()` 返回的键。

`enemies` 新增兵种：`id` 必填，会追加进 `EnemyTypes.all()`。**但 AI 行为、赏金、提前量、
武器分支在代码里按 kind 硬编码**（`scripts/ai/enemy.gd:3486-3511` 的提前量 match、`game_state.gd:451-462`
的赏金表、`squad.gd` 的角色分配），所以新 kind 目前只能继承 `by_kind()` 的兜底行为，
**不建议在 DLC 里造新兵种**；改数值请用 `enemy_overrides`。

## content.models：模型路径覆盖

`{ "键": "res://路径.glb" }`，键的格式：

| 键 | 影响 |
|---|---|
| `weapon:<武器id>` | 该武器用的 GLB（`WeaponGlb.model_path()`） |
| `character:<兵种kind>` | 该兵种的士兵模型（`EnemyTypes._dlc_apply()` 写入 `body_glb`） |

**资源不存在时静默回退**：`model_path()` 检查 `ResourceLoader.exists()`，不通过就返回空串，
武器回到 `res://assets/weapons/<id>.glb`、兵种回到默认 `soldier_body.glb`（`dlc_manager.gd:212-220`）。
模型文件必须随包放在 `res://dlc/<包名>/` 或 `user://dlc/<包名>/` 下，
GDScript 侧只认 `.glb`（Godot 导入后的 `.glb.import` 由引擎自己生成，不要手写）。

## 编写与验证流程

1. 建目录 `user://dlc/<你的包名>/`，写 `dlc.json`（Windows 下 `user://` 是 `%APPDATA%\Godot\app_userdata\Tactical Strike\`）。
2. 游戏里打开大厅 →「模组」页，能看到「剧情 DLC」列表和该包；点「启用/停用」立刻重载覆盖层，不用重启。
3. 大厅「剧情」页看章节是否出现；军械库/商店看物品与武器；训练场开一局看敌人血量与模型。
4. 自检：`godot --headless --path . res://dev/dlc_check.tscn`，末行 `DLC: 失败=0`。
   该场景会造临时包与坏包，验证覆盖、回退、坏包隔离，跑完自己清理。

## 明确不支持

- 执行脚本、注册回调、改结算/经济/AI 决策逻辑（需要用代码改，不走 DLC）。
- 覆盖地图几何与关卡布局（地图走 `user://maps` 与 `building_kit`，不是 DLC 机制）。
- 加新 `kind` 的 AI 兵种行为（见上）。
- 依赖其它 DLC 或声明版本要求（没有依赖解析，只有扫描顺序）。
