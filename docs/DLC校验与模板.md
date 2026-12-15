# DLC 离线校验与最小模板

`tools/validate_dlc.py` 在不开 Godot 的情况下检查 `dlc.json` 的 JSON 语法、字段类型、取值与包内引用，并对照当前仓库的 GDScript 表校验内置 id 引用。Python 3.8+，只用标准库。

## 运行校验器

在 `D:\deepseek\AI_NAS\TacticalStrike` 目录下：

```powershell
& 'C:\Program Files\python\python.exe' tools/validate_dlc.py dlc/core_campaign/dlc.json dlc/templates/minimal/dlc.json
```

参数可以是一个或多个 `dlc.json`，也可以直接传包目录（自动找其中的 `dlc.json`）。PowerShell 里中文显示为乱码时，先执行 `$env:PYTHONIOENCODING='utf-8'`。

退出码：`0` 全部通过；`1` 有校验错误或路径不存在；`2` 仓库里的运行时约束脚本读不到或解析失败。错误逐条列成 `文件:字段: 原因`，位置如 `chapters[0].loadout.ammo.large1.type`。

## 检查范围

- JSON：UTF-8（可带 BOM）；拒绝重复键、`NaN`/`Infinity`、非对象根。
- 顶层：只认 `id`、`name`、`version`、`author`、`description`、`enabled`、`chapters`、`content`；`id`/`name` 必须是非空字符串，`enabled` 必须是布尔值。
- `content`：只认 `items`、`item_overrides`、`weapons`、`weapon_overrides`、`enemies`、`enemy_overrides`、`models`。物品 id 不与内置表冲突；`item_overrides` 只能改内置耗材、弹药、任务物品表，不能改本包新增物品或配件/护甲。
- 武器：只认 `WeaponDefs._make()` 读取的字段，必填 `id,name,caliber,slot,mode,style,fire_interval,mag,reserve,reload,range,optic,price,hip,ads`；旧字段名（如 `display_name`、`mag_size`）会报错并给出替换名。新增武器 id 不能与内置重复，覆盖层不能改 `id`。
- 敌人：新增条目要有 `id` 和 `kind`，`kind` 不能撞内置或包内重复；`enemy_overrides` 的键是 `kind`，覆盖层不能改 `kind`。
- `models`：键只能是 `weapon:<武器id>` 或 `character:<兵种kind>`，引用必须存在。路径须以 `res://dlc/<目录名>/`、`user://dlc/<目录名>/` 或 `user://mods/dlc/<目录名>/` 开头，正斜杠、无 `..`、扩展名 `.glb`。<目录名> 是 `dlc.json` 所在文件夹名。`res://` 文件会检查是否存在；`user://` 目录属于玩家数据目录，离线只检查结构。
- 章节：只认内置战役字段；`id` 必填、包内唯一，第三方包不能用内置章节 `01`–`04`。地图、尺寸、时段、派系、目标类型、配装装备都按运行时表校验；`tips` 每项只认 `at`（数值且 >= 0）和非空 `text`。
- 配装：`slots` 只认 `large1`、`large2`、`sidearm`；配件武器必须在 `slots` 中且 `(槽位, 配件id)` 在内置配件表；弹药配置的槽位必须有已配武器，`type` 必填且为已知弹药，数量为非负整数；医疗物资只认 `MEDICAL_IDS`（`vital_monitor` 不在其中）。

合法 id 直接从 `scripts/game/items.gd`、`scripts/weapons/weapon_defs.gd`、`scripts/ai/factions.gd`、`scripts/ai/enemy_types.gd`、`scripts/game/game_state.gd`、`scripts/game/mission_defs.gd`、`scripts/game/campaign.gd` 读取，脚本改表后校验器跟着更新。离线校验不启动游戏，不能代替实际载入测试；模型渲染、数值平衡等不在检查范围。

## 最小模板

模板在 `dlc/templates/minimal/dlc.json`：一个 `ruined`/`small`/`day` 的 `bandit` 清剿章节，配一把原版 `ar15` 和 `pistol`，`content` 为空，不覆盖任何原版内容。

运行时 `DlcManager._scan_dir()` 只扫描 `res://dlc`、`user://dlc`、`user://mods/dlc` 的直接子目录。`dlc/templates/minimal` 是 `dlc/templates` 的子目录，而 `dlc/templates/dlc.json` 不存在，所以模板不会被当成真实 DLC 加载；不要为了放模板而改扫描逻辑。

基于模板新建自己的 DLC：

1. 把模板复制到玩家数据目录的 `user://dlc/<文件夹名>/dlc.json`，或项目里的 `dlc/<文件夹名>/dlc.json`（`<文件夹名>` 换成自己的目录名，不要留在 `dlc/templates/` 下当成品）。
2. 修改 `id`（全仓库唯一）和 `chapters[0].id`（包内唯一，且不能是 `01`–`04`），再改名称、章节配置与配装。
3. 若添加 `models`，模型放在新包目录内，路径前缀里的 `<目录名>` 与实际文件夹名一致；`res://` 模型还可以先跑校验器确认文件存在。
4. 运行 `tools/validate_dlc.py <你的dlc.json>`，全部通过后再进游戏实测。

## 自测

```powershell
& 'C:\Program Files\python\python.exe' dev/dlc_validator_check.py
```

自包含 `unittest`，覆盖内置 `core_campaign` 与模板通过、CLI 退出码/输出格式、JSON 错误、字段类型、枚举、引用、覆盖层与模型路径等坏样本。当前 40 项全部通过，坏样本只写入系统临时目录并自动清理。
