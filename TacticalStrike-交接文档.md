# TacticalStrike 交接文档（2026-11-17）

> 给接手的新对话用。先读这一份，再读 `TacticalStrike/README.md` 和 `TacticalStrike/操作说明.md`。
> 当前分支 `main`，最新提交以 `git log -1` 为准（本文正文写于功能提交 `38e9681` 之后；2026-11-19 由新接手会话增补，当时 HEAD 为 `d1923d0`）；项目在 `D:\deepseek\AI_NAS\TacticalStrike`。

---

## 0. 一句话状态

纯 GDScript、Godot 4.7.2 的程序化废墟城镇战术 FPS：单机清剿 / 合作 / PVP / 死亡竞赛 / 训练场 / 新手教程。当前 **25 把枪**（主武器 22 + 手枪 3；其中 3 把为缴获限定的特殊武器，2 把新枪数据已落地但暂未放进界面），插板/头盔/面罩/夜视/热成像/失血/隐藏血容量/负重/背包网格/局内换镜都已落地，能导出 Windows 单文件运行。

最近三轮改动（本轮交接重点）：

| 提交 | 内容 |
|---|---|
| `38e9681` | 后坐力改为 DATA 最终值并取消全局倍率；全枪价格按“单发伤害 + 后坐力”重排；新增 7.62×51 **FN FAL** 战斗步枪 |
| `74fcac8` | 修复换匣后丢弹夹下标不同步（可能丢到已装填弹夹/刷弹）；2 件档空投补保底瞄具；补回归断言 |
| `36d52af` | 备用瞄具携带 + 局内耗时换镜；弹夹装填关背包继续走条；弹夹/瞄具可丢弃；空投每箱保底瞄具 |

更早的关键节点：`f47ff5c` 夜视/热成像合并到 N 键并移除 T；`b8ab026` 窗户改真开口、换弹减速与进度、背包网格随胸挂；`cc563f0` 黑狐小队 + AI 热成像透烟 + 投掷物扩展。

---

## 1. 环境与验证命令

Godot：

```powershell
$godot = "D:\steam\steamapps\common\Godot Engine\godot.windows.opt.tools.64.exe"
```

**Godot 是 GUI 子系统程序，直接 `&` 调用不会等待，必须 `Start-Process -Wait`；开窗口前必须先跑 lint。** 解析失败时场景根节点没有脚本，Godot 会开一个空窗口，看起来像卡死。

### 必跑

```powershell
# 1) 编译/解析检查（秒级）
Start-Process $godot -ArgumentList "--headless","--path","D:\deepseek\AI_NAS\TacticalStrike",
  "--log-file","dev\lint.log","res://dev/lint.tscn" -Wait
# 预期：42 个脚本, 0 个失败

# 2) 冒烟（约 2 分钟）
Start-Process $godot -ArgumentList "--headless","--path","D:\deepseek\AI_NAS\TacticalStrike",
  "--log-file","dev\smoke.log","res://dev/smoke.tscn" -Wait
# 预期：SMOKE: 失败=0
```

注意：冒烟必须加载 `res://dev/smoke.tscn`，不是给主场景加 `--smoke`。项目没有处理 `--smoke` 参数，传错会一直运行主游戏（踩过）。

### 按改动类型加跑

```powershell
# 背包/装填/换镜/血量去饱和
Start-Process $godot -ArgumentList "--headless","--path","D:\deepseek\AI_NAS\TacticalStrike",
  "--log-file","dev\inventory_check.log","res://dev/inventory_check.tscn" -Wait
# 预期：INV: 通过

# 训练场（靶子/射线/复位）
... res://dev/training_check.tscn

# 教程、UI/夜视、爬梯、AI 爬梯
... res://dev/tutorial_check.tscn
... res://dev/ui_check.tscn
... res://dev/ladder_check.tscn
... res://dev/ai_ladder_check.tscn
```

### 截图 / 导出

```powershell
# 截图（约 1–3 分钟，需要窗口）
Start-Process $godot -ArgumentList "--path","D:\deepseek\AI_NAS\TacticalStrike",
  "--log-file","dev\shot.log","res://dev/shot.tscn" -Wait

# 导出（预设名带空格，整个参数必须加引号）
Start-Process $godot -ArgumentList '--headless --path "D:\deepseek\AI_NAS\TacticalStrike" --export-release "Windows Desktop" "C:\Users\Laptop\Desktop\TacticalStrike\TacticalStrike.exe"' -Wait
```

导出产物：`C:\Users\Laptop\Desktop\TacticalStrike\TacticalStrike.exe`（约 189 MB）。**最新一次导出早于 `38e9681`，桌面包尚未包含本轮后坐/价格/FAL 改动；需要时重新导出。**

---

## 2. 项目规模与当前状态

- `.gd` 文件：**56 个**（含 `dev/` 与 `.uid` 配对），约 **24,252 行**；lint 只扫项目脚本，当前 **42 个脚本，0 失败**。
- 武器：**27 把**（主武器 22、手枪 5）。其中 3 把「特殊武器」+ SPAS-12 + M40A5 是新增；特殊武器不进部署台/商店（`WeaponDefs.ui_hidden`），只在击杀塔利班/黑杰克后按 100 杀保底掉落。
- 已验证：lint 通过；smoke `失败=0`；inventory_check `通过`；工作区干净（提交 `38e9681`）。
- 未验证/未做：双端联机实测；最新导出的桌面 exe；可关闭窗户；完整实机一局（部署→交火→治疗打断→换弹→上楼→结算）。
- 已知非致命噪音：启动时 `settings.cfg` 缺 `[input]` 段会刷一串 `Couldn't find section "input"`，是暂停菜单读旧配置的正常回退，不用修。

---

## 3. 数值与平衡（当前口径）

### 伤害链

实战伤害在 `WeaponController._fire()`：

```
Items.caliber_damage(caliber_id)
× Loadout.ammo_damage_mult(ammo_type)
× 枪管配件倍率
× WeaponDef.damage_scale
```

`WeaponDef.damage` 只用于部署台展示，已按“单发合计”计算：霰弹 `12 × 1.2 × 9 = 129.6`，不是单颗 14。

口径基础：5.56=45、5.45=42、7.62×39=60、7.62×51=75、7.62×54R=80、12.99mm=175、9mm=35、.45=40、4.6=28、12ga 单颗=12。头部 ×2.5。

### 后坐力

**`WeaponDefs.DATA.recoil` 就是最终每发相机冲量，`_make()` 不再乘任何全局倍率。** 想调后坐直接改 DATA 的一个数；不要再引入 `RECOIL_SCALE` 之类的隐藏倍率。水平方向另有 `recoil_h`（默认 0.12），只有 MK14 设成 0.30；`player.add_recoil()` 用枪械自己的系数随机甩镜头。后坐直接写进 `_pitch` 与身体朝向（`rotate_y`），没有自动回正；不要再恢复临时的 `_recoil_offset/_recoil_yaw` 衰减逻辑。

| 类别 | 最终值 |
|---|---|
| 手枪 | 0.10~0.16（M9 0.12 / Glock 0.10 / M1911 0.16） |
| SMG | 0.07~0.11（MP7 0.07 / MP5 0.09 / UMP45 0.11） |
| 5.45/5.56 | 0.125~0.15（SCAR-L/G36C 0.125 / AK-74 0.13 / HK416 0.135 / M4A1 0.14 / M249 0.15） |
| 7.62×39/×51 | 0.17~0.20（RPK 0.17 / MK14 0.18 / AKM/FAL/M110 0.20） |
| 12ga | 0.32（Benelli M4） |
| 7.62×54R | 0.34（SVD） |
| 12.99mm | 0.42（AW50） |

### 价格

规则：先看单发总伤害（霰弹按 9 弹丸合计），伤害越高越贵；后坐越大越便宜；再按射程/4x/弹链/大弹匣/定位微调。规则注释在 `weapon_defs.gd` 顶部。

当前梯度：

```
MP5 1800 < MP7 2000 < UMP45 2300 < M4A1 3300 < AK-74 3500
< G36C 3700 < SCAR-L 3800 < M110 4600 < HK416/SVD 4800 < AKM 4900
< Benelli M4 5200 < RPK 5500 < MK14 6200 < FN FAL 6600 < M249 7000 < AW50 8200
```

手枪：Glock 17 免费、M9 350、M1911A1 650。

**改价格时同步检查 `airdrop_manager.gd` 的 `WEAPON_CHEAP_MAX=3500` / `WEAPON_MID_MAX=5000`**，否则空投 1/2/3 档的武器池会错位；smoke 的“空投时间解锁”用这两个常量做断言。

### FN FAL

| 字段 | 值 |
|---|---|
| id / 名称 | `fal` / FN FAL |
| 口径 / 弹药 | 7.62×51mm / `ammo_m80` |
| 伤害 | 120（75 × 1.60），自动 550 rpm |
| 后坐 | 0.20 |
| 弹匣 / 备弹 | 20 / 100 |
| 射程 / 人机工效 | 500m / 0.9 |
| 价格 | ¥6600 |
| 默认瞄具 | `reddot_tube` |
| 模型 | `style: rifle`，`len: 1.08`；`weapon_model.gd` 的 `_variant_details("fal")` 加长护木、提把、侧拉机柄、加长枪管/消焰器；枪口标记单独前移到 z=-0.62 |

加新枪的完整清单见第 6 节。

---

## 4. 最近机制（避免重复实现）

### 背包 / 弹匣 / 瞄具

- 弹夹是背包网格物品卡，显示“枪型 + 余弹/容量”，已装填带 ●。
- **装填状态在 `WeaponController`，不在 `InventoryUI`**：`begin_mag_fill()` + `_process` 推进；关背包继续走，HUD 底部显示进度/结果；中弹、弹夹被丢出、死亡会中断。
- `_finish_reload()` 换匣后必须同步 `_loaded_mag_per_weapon[index]`；`drop_magazine()` 用这个下标保护“已装填的那只不能丢”。这是 `74fcac8` 修的高危问题，别再改回去。
- 弹夹可以按 G 丢出，纸箱保留弹种/容量/余弹，F 拾取后 `add_magazine()` 原样装回。
- 霰弹枪备弹存在 `WeaponController.reserve`，背包里由 `_refresh_grid()` 生成一张「散弹」卡；`drop_shells()` 整叠丢出、`add_shells()` 拾取后补回同型号枪，没带该枪时箱子留在原地。所有弹药掉落物共用小号长方形盒模型（`DroppedItem._build()` 的 `is_ammo` 分支）。
- 霰弹枪**不提供额外散装弹药**：部署台 `_loose_cap()` 对 `shell_reload` 返回 0，备弹只能由「备弹」挡位（挡数 × 每挡 7 发）携带，避免同一把枪多带 60 多发。
- 瞄具改为“部署台携带 + 局内更换”：`GameState.carried_optics`（最多 3 件、每件 0.35kg），部署台「装备」页勾选；打开背包点瞄具卡开始 2~4 秒更换，期间移速 ×0.55、不能开火/开镜；中弹、切枪、死亡或把目标镜丢出都会中断。换下的付费旧镜回包（`stash_optic()` 会把原厂付费镜补记为已拥有）。
- 判断“枪上现在是什么镜”用 `GameState.effective_optic(weapon_id)`，不能只看 `get_attachment()`——AKM/SCAR/M249 等原厂镜没有写进 `attachments_by_weapon`。
- 空投每箱保底一件瞄准镜，2 件档也一样；随机配件池已排除瞄具，避免重复。

### 弹药 id / 武器槽位 / 背包网格

- 弹药唯一来源是 `Items.AMMO_DEFS`；`Items.AMMO` 只剩旧 id 别名（`is_ammo`/`ammo_def` 兼容），`Items.all_ammo()` 不再返回别名。空投 `_ammo_loot()` 按穿甲/伤害分基础/进阶档，抽真实弹种；武器表、敌人掉落也已改用真实 id。
- 弹药库存与弹匣统一使用真实弹种 id：`Items.canonical_ammo_id()` 把旧 id（`ammo_m43`）映射成 `ammo_762x39_m43`。`GameState.add_item/remove_item/item_count/set_item_count`、`_build_mags_for_slot`、`add_magazine`、`begin_mag_fill/load_mag_rounds/unload_mag_rounds` 都会归一化；读档后 `normalize_ammo_stacks()` 合并旧堆叠。新增掉落/配置时不要绕过这些入口直接写 `inventory`。
- 捡枪时 `Player._loadout_slot_keys()` 会把压缩过的 `deployed_slot_keys` 补齐，大枪插入 large1/large2、手枪固定在 sidearm；`inventory_ui._slot_key_at()` 的兜底也按 `WeaponDef.slot` 判断。不要再用 `LOADOUT_KEYS[index]` 兜底，否则下标 2 的大枪会被显示成手枪。
- 背包网格按胸挂给基准行数，`_refresh_grid()` 放不下时自动加行，`_grid` 放在 `ScrollContainer` 里；不要用截断卡片的方式"修复溢出"。

### 任务时段 / 昼夜更替

- `GameState.time_mode` 三态：`day` / `night` / `cycle`；`night_mode` 只表示当前实际昼夜。`set_time_mode()` 会把 cycle 重置为白天。
- `cycle` 每 `main.TIME_CYCLE_SECONDS = 600` 秒切换一次；死亡竞赛默认 cycle，可在部署台改成固定时段。
- 过渡由 `main._start_time_transition()` 驱动：提示 → `GameState.world_frozen=true` → 黑屏淡入（HUD `fade_time_curtain()`）→ 切换光照/路灯/敌人夜视装备 → 淡出 → 解冻。
- 冻结由 `main._freeze_actors()` 统一处理：玩家 process/物理/输入、武器控制器、AI（客户端 AI 保持关闭）、空投计时、空中手雷的 `freeze` 与引信 Timer。不要改回 `get_tree().paused`，背包和部署台依赖暂停语义。
- 右上角倒计时由 `Hud.set_time_cycle_countdown()` 显示；cycle 之外传 -1 隐藏。
- 联机：主机在部署台改时段用 `Net.broadcast_world_time()`；轮换过渡用 `Net.broadcast_time_transition()` + 原有的 `broadcast_world_night()`。

### 死亡竞赛掉落与死亡修复

- 敌人 `_drop_loot()`：死亡竞赛固定保底少量散装弹（半梭左右），掉枪概率 `EnemyAgent.DM_LOOT_CHANCE = 0.08`，不可调；联机用世界种子 + `net_index` 做确定性判定，两端箱子一致。普通模式仍是必掉枪 + 两匣弹药。
- 空投 `_ammo_loot()`：2/3 档有 20%/35% 概率抽高价旧表散装弹（M80 / 7N1 / M118LR），其余仍按价格档抽取。
- **失血死亡必须把 `health` 归零**：`_die()` 现在同时清 `health/blood/bleeding`。否则 `is_alive()` 仍为真，下一帧 `_update_bleeding()` 会再次 `_die()`，造成每帧死亡、K/D 死亡数暴涨、每帧爆装复制随身枪（曾出现 100+ AKM）、复活计时被反复重置、鼠标停在 VISIBLE 导致能走不能转视角。
- `main._on_player_died()` 增加 `_dm_respawn_timer >= 0` 防抖，同一帧重复信号不会重复爆装/重置计时。

### 死亡竞赛敌对势力

- 部署台势力按钮只对客户端禁用（`Net.online() and not multiplayer.is_server()`），主机可选。
- 主机选择后写 `Net.world_faction`；部署确认时 `broadcast_world_params(..., faction)` 下发，客户端 `_on_world_params_changed()` 检测到派系变化后触发 `_rebuild_world()`，重新编敌人下标。单机仍走 `restart_squad()`。

### 光学设备

- 夜视/热成像一局只能佩戴一件；部署台买断 + 选择，运行时只有 **N** 键开关本局佩戴的那一件。T 键已删除。
- 热成像只标敌人/联机对手，不标本地玩家的枪；低血量去饱和层在 NVG/热成像滤镜下面。
- 部署台换/摘设备会清空 `optic_device`；不要恢复“按 N 自动换设备”的旧逻辑。

### HP / 隐藏血容量

- 左下角显示 HP；另有隐藏 `blood`（满 5000cc）。受伤 22cc/点，失血 110cc/秒，`blood<=0` 或 `health<=0` 死亡。
- 血容量不显示数字，只让屏幕逐渐去饱和；血袋 8 秒回 1600cc，不回 HP；绷带部分止血，止血粉 6 秒全止，止血带 2 秒全止但锁肢体 4 秒。
- 测试/调试用 `GameState.test_invincible`；`inventory_check` 会临时关掉无敌来触发“中弹打断”。

### 地图 / 房间

- 房屋二/三层窗户已改成真实开口（可向外射击），但**还没有“关窗/百叶窗”机制**；这是之前提出、目前仍未做的项。
- 玩家可爬外挂钢梯上屋顶；AI 也已支持爬梯（`ai_ladder_check`）。
- 换弹时移速 ×0.7；背包网格尺寸跟胸挂 `max_magazines()` 变化。

### AI / 性能

- 进楼/上楼统一走 `enemy._stair_climb_target(focus_pos)`：玩家同层在楼内时返回 `walk` 目标（走门进入），楼上走室内楼梯，屋顶走外挂钢梯（30m 内、3 秒冷却）。`_do_combat/_do_investigate/_do_search` 都按 `walk/ladder` 分派；搜索状态传 `last_seen_pos`，失去视线后也会进楼找人。

- 派系：bandit / irregular / taliban / blackfox（噩梦黑狐小队：黑色装备、热成像、透烟、中远距离散布惩罚、全套战术）。
- AI 会扔破片/烟雾/闪光/M68 碰炸，视情况选烟/闪/雷；热成像 AI 能穿烟但中远距离精度下降。
- 性能：70m 外感知/GOAP 降频、导航目标缓存、小部件关阴影 + 140m 淡出；超过 10 个敌人的卡顿已缓解，但不是完整重写。

---

## 5. 代码地图

| 文件 | 职责 |
|---|---|
| `scripts/main.gd` | 主场景组装、部署→任务切换、结算 |
| `scripts/game/game_state.gd` | 全局状态：资金/库存/配件/携带瞄具/设备/部署配置/存档与联机状态 |
| `scripts/game/items.gd` | 数据表：口径伤害、弹药、配件、头盔/面罩/耳机/胸挂、消耗品、弹匣容量、重量 |
| `scripts/game/level_builder.gd` / `ruined_city_builder.gd` | 程序化房屋/街道/窗户/掩体/导航烘焙 |
| `scripts/weapons/weapon_defs.gd` | 25 把枪的 DATA、最终后坐、价格、ERGO、默认瞄具、特殊武器固定配件（`SPECIAL_ATTACHMENTS`）与隐藏名单（`UI_HIDDEN`） |
| `scripts/weapons/weapon_controller.gd` | 开火/伤害、弹匣、换弹、ADS、倍镜、背包装填、局内换镜、丢弹夹 |
| `scripts/weapons/weapon_model.gd` | 程序化枪模；`_variant_details()` 是各型号专属外形 |
| `scripts/weapons/optics.gd` | 瞄具高度/倍率/窗口参数 |
| `scripts/player/player.gd` | 移动/体力/失血/血容量/治疗/骨折/镜头后坐/拾取 |
| `scripts/ui/inventory_ui.gd` | 背包网格、拖拽、弹夹卡、装填显示、瞄具卡、G 丢弃 |
| `scripts/ui/deploy_screen.gd` | 部署台五页、武器/配件/护甲/设备/物资/备用瞄具/价格 |
| `scripts/ui/hud.gd` | HP、隐藏血容量去饱和、夜视/热成像滤镜、装填/换镜条、设备 N |
| `scripts/ui/tutorial.gd` / `pause_menu.gd` | 6 步教程 / 暂停与按键重绑 |
| `scripts/ai/enemy.gd` / `squad.gd` / `factions.gd` | 敌人感知/GOAP/状态机/派系/黑狐/投掷/爬梯 |
| `scripts/game/airdrop_manager.gd` | 死亡竞赛空投、保底瞄具、3500/5000 价格分档 |
| `scripts/items/dropped_item.gd` | 地面纸箱：枪/弹夹/瞄具/物资拾取 |
| `scripts/game/save_system.gd` | `user://save.json`，含弹匣/携带瞄具 |
| `scripts/net/*` | ENet 双人局域网 MVP（未双端实测） |
| `dev/*.tscn` | lint / smoke / inventory_check / training_check / ui_check / tutorial_check / ladder_check / ai_ladder_check / range_shot / shot |

---

## 6. 加枪 / 调平衡的步骤

### 新增一把枪

1. `weapon_defs.gd` 的 `DATA` 加条目（id、name、caliber、caliber_id、ammo、scale、rpm、fire_interval、mag、reserve、reload、hip、ads、**最终 recoil**、range、optic、style、len、sfx、price）。缴获限定的特殊武器再加 `"special": true`（见第 14 节）；暂时不想让它出现在部署台/商店列表里的枪，把 id 加进 `UI_HIDDEN`。
2. `ERGO` 加人机工效。
3. `game_state.gd` 的 `DEFAULT_OPTICS` 加默认瞄具（如果希望开局就有）。
4. `game_state.gd` 的 `WEAPON_IDS` 加 id（否则配件 `equip_attachment` 不认）。
5. 新口径/新弹种：`items.gd` 的 `CALIBERS` / `AMMO` / `MAG_CAPS` / `ROUND_WEIGHT` 补表；`Loadout` 的弹种映射也要检查。
6. 外形：`weapon_model.gd` 的 `_variant_details()` 加分支；如果是全新 style 才需要改 `_build_*`。
7. `dev/smoke.gd` 加数值/模型断言；如果加的是新机制，补对应 `dev/*_check.tscn`。
8. 文档：`README.md` 武器表、`操作说明.md`（如有新操作）、`TacticalStrike-开发现状与待办.txt` 或本文件。

### 调后坐 / 价格

- 后坐：垂直改 `DATA.recoil`，水平改 `DATA.recoil_h`（不写默认 0.12）；两者都是最终值。改完跑 smoke（M14/FAL 有断言）。
- 价格：改 `DATA.price`；跨过 3500/5000 时同步 `airdrop_manager.gd` 的两个常量；更新 `weapon_defs.gd` 顶部价格注释、README/操作说明；如果 smoke 有价格断言，一起改。
- 霰弹展示伤害自动按 pellets 合计，不要再改成单颗。

---

## 7. 未完成 / 下一步（按优先级）

### P0 — 最影响“像个完整游戏”

1. **给玩家一个“为什么打”的目标**：撤离点 / 任务目标 / 战利品 / 局外成长。当前只有清剿和击杀奖励，这是最大内容缺口。
2. **可关闭窗户**：现在窗户是真开口，但没有百叶窗/窗扇交互与碰撞切换。之前明确提过，尚未实现。
3. **实机跑一局完整流程**：部署 → 交火 → 治疗被打断 → 背包填弹 → 上楼 → 结算；重点看碰炸雷、AI 上楼、换镜中断、丢弹夹拾回。
4. **双端联机实测**：主机 + 客户端，验证地图/敌人数同步、击杀差判胜、死亡掉包。

### P1 — 补齐与打磨

5. 自动测试：双人探头、连发节奏、弹匣交换边界、换镜/填弹死亡中断。
6. AI 更“像真人”的深水区：当前是派系/战术/投掷/热成像/降频，不是完整行为重写；可继续补掩体协同、听觉、房间清理。
7. 模型/骨骼动画/命中材质音效/环境音；当前全是程序化几何体 + 分段动画。
8. 旧存档兼容：`extended_40/50/60` 已删除，旧档读到时回退标准容量；可做 id 映射到 `drum_45/60`。
9. 最新提交后的 Windows 导出包（当前桌面包早于 `38e9681`）。

### P2 — 可选

10. 外部 CC0 模型/音效试点（先 1 个角色或 1 把枪，不做全量）。
11. 联机/死亡竞赛更多边界（复活、无限资金、空投同步）。

---

## 8. 已知坑（改代码前先看）

- **PowerShell 5.1 没有 `&&`**：用 `; if ($?) { ... }`。
- **Godot 不等待**：必须 `Start-Process -Wait`；lint 不过不要开窗口。
- **冒烟场景**：`res://dev/smoke.tscn`，不是 `--smoke` 参数。
- **测试隔离**：`GameState.skip_save_load = true`；`inventory_check` 用 `test_invincible` 防止敌人枪击让装填/换镜随机中断；显式扣血前临时关无敌。
- **后坐双倍缩放**：全局 `RECOIL_SCALE` 已删除；再加一层会让 DATA 数字和实战不符。
- **弹匣下标**：`_finish_reload()` 换匣后同步 `_loaded_mag_per_weapon`；`drop_magazine()` 用这把下标保护已装填弹夹；非当前武器的下标删除后也要前移。
- **原厂瞄具**：用 `effective_optic()`，不要只查配件槽。
- **死亡状态**：`WeaponController._process` 在玩家死亡时会取消装填/换镜；否则 PVP 复活后会继续走条或卡在“正在换镜”。
- **HUD 绘制顺序**：去饱和层在 NVG/热成像滤镜下面；热成像扫描组是 `enemies` + `remote_players`，不要加 `player`。
- **经济**：先校验余额再应用装备；部署费由 `charge_deployment()` 统一收；部署时清散装弹，避免“退弹→重部署”刷弹。
- **存档**：弹匣状态和 `carried_optics` 都要进存档；`reset_deathmatch_loadout()` 会清 `carried_optics`。
- **测试污染**：测试写设备/存档要隔离，别把 `thermal=true` 写进本机 `devices.cfg`。
- **配置噪音**：`settings.cfg` 的 `[input]` 缺失警告是旧配置回退，非致命；不要为此改输入系统。

---

## 9. 协作约定

- 每次改动 commit + push；提交信息中文、一次改动一次提交。
- 禁止 `git push --force`、禁止 `git reset --hard` 丢弃用户改动；改错用 `git revert`。
- 大范围检索/独立排查优先交子代理并行，主会话只收结论。
- 能复用现有系统就复用，不做无关重构；新增功能先给最小可验证版本。
- 用户偏好：先给方案再动手；让 AI 自己选时直接决策并说明依据，不反复反问。

---

## 10. 文档索引

- 系统总览与命令：`TacticalStrike/README.md`
- 按键与玩法：`TacticalStrike/操作说明.md`
- 本文件：`TacticalStrike-交接文档.md`（**当前接手以此为准**）
- 历史详细记录：`TacticalStrike-开发现状与待办.txt`（保留历史，部分数字已过期）
- 桌面历史整理：`C:\Users\Laptop\Desktop\TacticalStrike_对话整理\01_对话整理与项目全貌.md`
- 原始对话：`...\02_对话原文（已去工具日志）.md`；不要打开原始 Cherry Studio 会话（约 52 MB 工具日志，客户端会卡死）。

---

### 新对话开场可直接这样说

> 接手 D:\deepseek\AI_NAS\TacticalStrike，先读 `TacticalStrike-交接文档.md` 和 `README.md`，跑 lint + smoke 确认环境，然后按待办继续。最新提交以 `git log -1` 为准，最近功能提交是 38e9681。

---

## 11. 2026-11-19 接手增补（HEAD `d1923d0`）

### 11.1 基线实测

接手时实际执行了这两条（不是读旧日志）：

```powershell
Start-Process $godot -ArgumentList "--headless","--path","D:\deepseek\AI_NAS\TacticalStrike","--log-file","dev\lint.log","res://dev/lint.tscn" -Wait
Start-Process $godot -ArgumentList "--headless","--path","D:\deepseek\AI_NAS\TacticalStrike","--log-file","dev\smoke.log","res://dev/smoke.tscn" -Wait
```

结果：`LINT: 51 个脚本, 0 个失败`、`SMOKE: 失败=0`。工作区干净（仅未跟踪 `MAP_EDITOR.bat.lnk`），`main` 与 `origin/main` 同步，无未推送提交。

桌面包已按 `38e9681` 之后的代码重新导出：`C:\Users\Laptop\Desktop\TacticalStrike\TacticalStrike.exe`（189,724,376 字节，导出耗时约 5 秒，走缓存）。

### 11.2 本文正文遗漏的提交（11-17 之后，共 32 个）

| 分组 | 提交 |
|---|---|
| 弹药/武器重构 | `b43f5d6` 弹药改为真实弹种单一来源；`8c8fa0e` 新增每枪 `recoil_h`；`a158aba` 后坐不再回正 |
| 修 bug | `30612f6` 失血死亡无限循环/爆装复制；`1972884` 捡枪占手枪位、背包溢出扩行 |
| 瓦片地图体系 | `6b6160f` 瓦片库 + 地图存储；`3e9a838` main 接入 GridMapBuilder；`06a893c` 编辑器；`d1b7afe` bat；`bcc5d43` 矮墙/共面闪烁；`ba45fb0` 多存档命名删除；`9e75f8a` 小物件 + 墙体变体（60 种）；`ed7fefe` 三张预设图 + 锚点改占格中心 |
| 建筑预制件 | `ddc386a` 建筑工坊；`8e31054` 两段式删除 + 室内物件；`a89e7d4` 0.5 米精细模式 |
| 肢体血量 | `d79f87e` 玩家隐藏肢体血；`b101928` 摔落扣腿血；`b15f793` 敌人接入 |
| 调试/协作 | `21f5aaa` 无限体力/移速/隐身；`d1923d0` commit 后不自动 push；`6183fc1` revert 掉 Kenney GLB 枪模试点 |

### 11.3 文档现状

- `README.md` 已新增「## 地图编辑器与建筑工坊」整节（60 种瓦片分类、两个编辑器的完整键位、多格瓦片锚点规则、建筑工坊产出与引用限制、三张预设图、游戏内选用路径、8 条编辑器已知限制），并在「已知限制」补了 3 条。
- `操作说明.md` 已新增「## 自定义地图」（玩家视角，无编辑器键位）。
- 桌面目录里那份 `操作说明.md` 曾经是 11-16 的旧版（3.4 KB），已用工程内版本覆盖。

### 11.4 导演模式（本轮已把 Phase B 落地）

**现在：任务行动可玩、有界面开关、有冒烟断言。** 本轮改动：

| 文件 | 改了什么 |
|---|---|
| `scripts/game/mission_director.gd` | Phase B 实现：目标落地（play_bounds 采样 + 向下射线 + 拒 `y>2` 与头顶无净空）、`clear_area` 自动判定、`intel` 按住 F 走条（中弹/松手/走开重来）、必做完成→撤离区、驻留 12.5 秒→`mission_ended(true)`、标记物（地面圆盘 + 细光柱；撤离区用 16 根短立柱围圈） |
| `scripts/ui/deploy_screen.gd` | 「任务」页新增「任务行动」开关（清剿模式 / 任务行动），联机·PVP·死亡竞赛·训练场锁死 |
| `scripts/ui/hud.gd` | 新增 `set_mission_panel()`（左上目标列表）、`set_mission_hint()`（准星下方交互提示）、`set_mission_timer()`（撤离倒计时） |
| `scripts/player/player.gd` | 新增 `mission_interacting`，交互时移速 ×0.25 |
| `scripts/main.gd` | 接 `mission_ended` → `_settle(true, time_bonus, "撤离成功")`；任务进行中 `_on_squad_cleared` 直接返回（杀光不再抢先结算） |
| `dev/smoke.gd` | 新增 5 条断言：目标类型表 / 启动与目标落地 / 遭遇导演接线 / 撤离闭环 / 中止复位 |
| `dev/mission_shot.tscn` + `.gd` | 新增视觉检查：部署台、光柱、按住 F 提示、撤离区四张图 |

本轮自检：lint `51 个脚本, 0 个失败`；smoke `失败=0`（含新增 5 条）；截图 `dev/mission_*.png` 实看确认。

**已知缺口（Phase C/D）**：另外 8 种目标类型（防守/拆除/营救/侦察……）只声明未取用；遭遇导演仍不派兵；任务行动不存档（每次进部署台自己选）；目标点只在 `play_bounds` 内采样，可能落在空地中央而缺少掩体上下文。

<details><summary>接手时的情况（历史记录）</summary>

Phase A 的四次提交（`995978c` / `314beef` / `a504be5` / `db53775`）只搭了骨架：

- `mission_director.start()` 第一道门是 `if not GameState.mission_op: return false`（`mission_director.gd:43`），而 `GameState.mission_op` 声明为 `false` 后**全仓没有任何赋值点**，部署台也没有入口 → `mission_director._process()`（空实现）与 `encounter_director._process()`（空实现）从未跑过。
- 但 `main.gd` 侧的门控链已经通了：`_on_deployed`(`:496`) → `_request_mission_begin`(`:620`) → `mission_director.start()` → `mission_started` 信号 → `encounter_director._on_mission_started`。导演的 `level/player/squad/hud` 引用由 `main.gd:203,208,591-595` 全程维护。
- 也就是说：**在部署台加一个开关把 `mission_op` 置 true，启动链就活了**，剩下的缺口全在目标落地/交互/撤离/结算这些「玩法侧」。

落地需要的现成 API（已核实，可直接用）：

| 需求 | 现成实现 |
|---|---|
| 补刷敌人 | 无公开 API，需照抄 `squad.gd:219-235`（先设 `faction_id` 再 `add_child`，然后 `configure`）；注意 `Squad._cleared` 是锁存的（`squad.gd:1428-1433`），补刷不会二次触发 `cleared`；`all_dead()` 在空列表时返回 false |
| 击杀/清空通知 | Enemy 无 signal，靠 `main._poll_kills()`（`main.gd:394-405`）轮询；Squad 只有 `cleared` / `leader_killed` |
| 选合法地面点 | 照抄 `airdrop_manager._find_drop_point()`（`airdrop_manager.gd:83-117`）：play_bounds 采样 + 从 y=60 打射线 + 拒绝 y>2 |
| 按住走条 | 照抄 `weapon_controller._update_mag_fill()`（`:1942-1969`）的三条中断条件（目标消失/死亡/掉血） |
| 交互键 | `project.godot` 已有 `interact` = F，暂停菜单可重绑（`pause_menu.gd:22`），目前只有 `player._try_pick_up()` 在用 |
| 结算 | `main._settle(cleared)`（`main.gd:995`）→ `GameState.settle_mission(cleared, time_bonus)`（`:349`，`time_bonus` 目前写死 0）；`_settled` 锁存，整局只跑一次 |
| 部署台开关 | 照抄 `_build_faction_section`（`deploy_screen.gd:537`）+ `_on_faction`，插在 `match _tab` 的 `"mission"` 分支 |

</details>


### 11.5 冒烟测试审查结论

`dev/smoke.gd` 是一条 1870 行的单函数、119 处手写 `failures += 1`、`assert(` 零次，主要问题：

1. **失败只能在最后一行看到**（`smoke.gd:1863`）。`_ready()` 是协程，中途任何运行时错误会静默终止，`失败=0` 不打印、`quit()` 不执行。
2. **守卫缺 else，断言会静默跳过**：29 处 `if player` / `if squad` / `if level`，例：`smoke.gd:231` 一旦为假，紧邻的 4 条弹匣断言全部不执行且不计失败。
3. **状态互相污染**：`test_invincible` 在 `:1246` 关掉后，后 600 行都在非无敌下跑；`:1622` 把 34 种弹药灌进库存且从不清空（日志里「阵亡爆装备 5 -> 32 件」就是残留）；`:1645` 把玩家配装永久改成 akm/ar15/pistol；`:1560` 直接写本机教程标记。
4. **随机性未固定**：`LevelBuilder.forced_seed`（`level_builder.gd:84`）存在但 smoke 从不设置；空投断言带概率成分。

覆盖缺口（全部零断言）：瓦片地图 / `grid_map_builder` / `map_store` / 三张预设图 / 建筑预制件 / 任务导演 / 遭遇导演 / `mission_defs` / 调试面板三个开关。另外 `dev/*.gd` 本身不被 lint 扫描（`lint.gd:20` 只扫 `res://scripts`）。

### 11.6 新发现的两个缺陷（未修，已记档）

1. **自定义建筑的楼梯元数据恒为零点**：`tile_kit.building_meta()` 对所有瓦片恒返回 `stair`/`stair_top = Vector3.ZERO`（`tile_kit.gd:104-105`），`building_kit.build()` 同样（`building_kit.gd:63-64`），尽管 `house_2story` 真的建了 8 级楼梯（`tile_kit.gd:650-661`）。后果：AI 不会爬这两类建筑里的楼梯，smoke 的楼梯/AI 上楼循环遇到 ZERO 就 `continue`（`smoke.gd:1155-1158`）。
2. **精细物件掩体点重复**：`grid_map_builder._build_fine()` 对所有墙/门/窗无条件追加 4 个掩体点（`grid_map_builder.gd:167-190`），道具还会被 `_kit.build()` 再追加一次，导致掩体点重复计数、AI 掩体评分被抬高。

### 11.7 下一步（按本次接手确定的顺序）

1. 冒烟补断言：已落地任务/遭遇导演的 5 条；剩下未覆盖：瓦片地图 / `grid_map_builder` / `map_store` / 三张预设图 / 建筑预制件 / 调试面板三开关。修 11.6 的两条缺陷。
2. 导演模式 Phase C：按 `mission_defs.gd` 的 `phase: "C"` 逐步放开另外 8 种目标（先做 `destroy` / `sabotage`，它们只需要一个可破坏标记物）。
3. 导演模式 Phase D：遭遇导演按任务进度补刷增援（新增敌人不定胜负，胜负仍由任务目标决定）。

三个已定的取舍：`mission_op` **不写存档**（与 `time_mode`/`map_size` 一致，避免上次开了忘关）；目标点用**射线选点**（照抄 `_find_drop_point`）；遭遇导演增援**不定胜负**（不动 `Squad._cleared` 的锁存语义）。

### 11.7.1 预设地图扩充（2026-11-19 第二轮）

新增 4 张现实原型预设，共 7 张：

| 文件 | 原型 | 尺寸 | 空间逻辑 |
|---|---|---|---|
| `摩加迪沙巷战.json` | 1993 索马里街区 | 80×80 m | 窄巷迷宫（三纵两横）+ 密集 4×4 棚屋，路口全部有车堆 |
| `普里皮亚季板楼.json` | 切尔诺贝利疏散城 | 104×104 m | 4 排 24 m 长板楼行列对齐，广场完全开阔 |
| `港口集装箱堆场.json` | 吉布提/鹿特丹码头 | 88×88 m | 「2 格箱 + 1 格通道」周期格网，无垂直空间 |
| `中西部主街.json` | 美国小镇 Main Street | 104×72 m | 线性主街 + 连续店面立面 + 人行道 |

工程化配套：

- `tools/gen_presets.py`：四张图的生成器。**所有坐标都用格坐标表达**（fine 层由 `world()` 换算），手写米数会被 `_check()` 抦下来（已抦过两次越界）。街道/广场/玩家出生格走 `no_build` 强制禁建；生成后自动复刻敌人出生点算法并打印可刷点数与距离。想调密度改脚本重跑，不要手改 JSON。
- `dev/map_check.tscn`：逐张构建全部预设，断言导航面 > 0、掩体点非空、敌出生点 ≥ 8、玩家出生点在图内且未被占、瓦片 id 全部合法。补上了「预设图零断言」的缺口。
- `dev/map_shot.tscn`：俯视截图，每张图一张 `dev/map_shot_<序号>.png`。

顺手修的真 bug（单独提交）：`grid_map_builder._set_enemy_spawns()` 以前只算距离，**不检查格子上有没有建筑**，敌人会生成在墙里卡住（旧三张预设同样中招）。现在 build() 时用 `_mark_blocked()` / `_mark_fine_blocked()` 记录禁刷格，取样时跳过；小图四角兜底也会先检查。

### 11.7.2 自定义地图的围墙 / 配色 / 路灯（2026-11-19 第三轮）

- **边界围墙**：`GridMapBuilder._add_boundary_walls(half_x, half_z)` 在 `play_bounds` 外圈围 8 m 一段的墙，三种材质交替、高度 3.6/4.2/4.6 m 错落。墙不占布局格，不影响敌人出生点与 `_bake()`；段宽不整除时用 `offset_x/offset_z` 居中，避免最后一段探出地图角。屋顶高度可能高于墙，跳出去靠 `BoundaryGuard` 的 15 秒越界惩罚兜底。
- **房屋配色**：`TileKit.HOUSE_WALL_COLORS`（6 色）+ `house_wall_color(pos)` 按格坐标哈希取色，`_house_shell()` 的墙/地坪/顶板、`house_8x4` 隔墙、`house_awning` 橱窗墙都走这条路。确定性、无随机数。注意 `var h := abs(...)` 会被 `absi` 之外的类型推断成 Variant —— lint 把这条警告当错误，必须写 `var h: int = absi(...)`。
- **路灯接入昼夜**：`tile_props._light_pole()` 以前给 `OmniLight3D` 写死 `light_energy = 1.2` 且不进组，所以自定义图的路灯白天也亮、夜里不受 `apply_time_of_day()` 管理。现在灯与灯头分别进 `street_lights` / `street_light_heads` 组，`night_energy` meta = 1.2，初始灭。
- **夜视诊断**：新增 `dev/night_check.tscn`。实测自定义图夜间 `ambient=0.09 / sun=0.08 / exposure=0.98`，设 `GameState.optic_device` 后变 `ambient=0.9 / sun=1.2 / exposure=1.08` —— **环境重渲染本身在自定义图上是生效的**，若玩家反馈"夜视没用"要先分清是「按 N 无反应（没佩戴设备）」还是「画面没变亮」。

开发坑：同一进程内 `queue_free()` 一张 GridMapBuilder 地图后立刻建下一张，TileKit 加载 `textures/hq/*.jpg` 会报 `Parameter "mem" is null`。批量拍图时改为隐藏而不是释放。

### 11.8 测试污染注意

`dev/*.log` 和 `dev/*.png` 是每次自检/截图的产物，会被 `git status` 看到但已在 `.gitignore` 里；不要为了「干净」去提交它们。

## 12. 手持道具与部署物（2026-12-04 加，2026-12-05 补联机同步）

### 12.1 六件东西与代码位置

| 类别 | 道具 | id | 代码 |
|---|---|---|---|
| 手持 | 防弹盾牌 | `ballistic_shield` | `scripts/player/gear_hold_view.gd`（第一人称盾）+ `scripts/combat/equipment_controller.gd`（举盾/挡弹/耐久） |
| 手持 | 断线钳 | `bolt_cutter` | `equipment_controller.begin_cut()` + `deployed_wire.apply_cut()` / `deployed_mine.apply_cut()` |
| 手持 | 激光测距仪 | `laser_rangefinder` | `equipment_controller.measure()` + `scripts/ui/rangefinder_scope.gd`（画中画镜） |
| 部署 | 反步兵地雷 | `ap_mine` | `scripts/combat/deployed_mine.gd`（只打敌方，armed 之后才触发） |
| 部署 | 铁丝网 | `wire_obstacle` | `scripts/combat/deployed_wire.gd`（4 节，可被钳子逐节剪断） |
| 部署 | 监控摄像头 | `security_camera` | `scripts/combat/deployed_camera.gd` + `scripts/ui/gear_camera_monitor.gd`（小窗看画面） |

数据表在 `scripts/combat/gear_defs.gd`（价格/重量/单局上限/读条时长/触发半径/伤害），
运行时注册表是 `DeployField`（autoload，`scripts/combat/deploy_field.gd`）。

### 12.2 解锁 / 购买 / 携带

- **升级树节点**在 `scripts/game/progression.gd` 的 `NODES` 末尾：`eq_cutter` → `eq_rangefinder` → `eq_shield`，`dep_mine` → `dep_wire` → `dep_camera`（kind 分别是 `equipment` / `deployable`，target 直接是道具 id）。大厅升级树页的 `TREE_BRANCHES`（`scripts/ui/lobby.gd:1169`）已加「手持道具 / 部署物」两条支线。
- 判定链：`GameState.gear_kind()`（识别 equipment/deployable）→ `gear_unlock_target()`（非插板/头盔时返回道具 id）→ `tree_gate()`；买断走 `GameState.buy_gear()`，和护甲装具同一套存档。
- **进局携带规则**（2026-12-05 改过，旧的"1 件道具 + 1 件部署物"已废）：
  - 手持道具：`GameState.equipped_equipment` 单选，每局只带 1 件；部署台「物资 → 道具与部署物」页点选，进局 `GameState.sync_carried_gear()` 把选中件写进背包库存、其余道具清零。
  - 部署物：**不再单选**。只要已解锁且已购买，三种都进背包，数量由 `GearDefs.max_per_round` 决定（地雷 1 / 铁丝网 3 / 监控摄像头 2）；`equipped_deployable` 只表示"建造模式默认选中哪一种"。
  - `GameState.max_deployables()` 现在是"本局可用部署物件数之和"（默认 1+3+2=6），**只给界面显示用**，不再当作全局上限；真正的限次按每件物品的 `deployable_left()` 卡。
- 反步兵地雷的"全队最多两颗"已删除（`max_per_round: 1`，每人每局一颗）。

### 12.3 键位与操作

| 操作 | 键 | 备注 |
|---|---|---|
| 举盾 / 剪网 / 测距 | 鼠标左键 | 盾是按住；剪网按住读条；测距点一下 |
| 举镜（只有测距仪） | 鼠标右键 | 画中画，镜内有准星，距离红字显示在镜内 |
| 循环手持道具 | Y | `equip_gear` |
| 开/关建造模式 | T | `build_mode`，面板只在建造模式显示 |
| 选部署物 | Z | `deploy_place`，有多个候选时轮换 |
| 放置 | 鼠标左键按住 | 有放置读条（`GearDefs.place_time`） |

键位都进了 `project.godot` 的 `[input]`，大厅「按键映射」页可重绑。

### 12.4 部署物的多人联机同步（2026-12-05 已完成）

**结论**：地雷 / 铁丝网 / 摄像头已经走"主机权威 + 客户端镜像"，不再是纯本地物件。
沿用项目现有的手写 `@rpc` 套路，没有引入 `MultiplayerSynchronizer`。

放置链路（`scripts/net/net_manager.gd`）：

| 函数 | 行号（2026-12-05） | 职责 |
|---|---|---|
| `request_deploy_on_host(def_id, pos, yaw, length)` | 724 | 客户端放置后上报；主机自己放置走同一入口认领本地节点；返回 >0 已分配 id、-1 等广播、0 未联机 |
| `_host_deploy_request(...)` | 750 | 主机校验：发送者替身存在、6 米内、def_id 合法、按放置者计件数；失败走 `_deny_deploy` |
| `broadcast_deploy(...)` / `_recv_deploy(...)` | 779 / 791 | 主机先本地落镜像再广播；客户端走同一条 `_apply_deploy_mirror` |
| `_apply_deploy_mirror(...)` | 798 | 幂等：同 net_id 只建一次；本端刚放下的节点直接认领，避免双模型 |
| `report_deploy_state(...)` / `_recv_deploy_object_state(...)` | 893 / 933 | 状态包：hp / armed / 剪切进度 / detonated / **电量** |
| `_deny_deploy(...)` / `_recv_deploy_denied(...)` | 988 / 995 | 主机拒绝时让客户端撤掉本地那个 net_id 还是 0 的实例，不留孤儿 |
| `_sync_deploy_mirrors_to(peer)` | 1004 | 中途加入的玩家补建已有部署物（生成参数 + 当前状态各发一遍） |
| `clear_deploy_mirrors(team)` | 969 | 映射、生成参数、自增号一起清；`DeployField.clear_all()` 会调它 |

物体侧（`scripts/combat/`）：

- `deployed_object.gd`：`visual_only` 镜像不本地扣血、`net_id` 由主机分配、`take_damage()` 后 `_report_net_state()` 上报；`apply_net_state()` 统一写回（子类覆写处理剪切/引爆/电量）。
- `deployed_mine.gd`：客户端镜像不跑引信；主机算完 AoE 后发 `detonated`，客户端只 `play_net_detonation()` 播特效；剪到底按"拆雷"处理，不走引爆。
- `deployed_wire.gd`：每剪一节上报一次，`apply_net_state()` 只把节数往前推，不重播计时、不回环。
- `deployed_camera.gd`：**电量主机权威** —— 客户端镜像的 `_physics_process` 直接 return，读数只认状态包；主机每变 1% 上报一次 `net_power()`，到点断电由主机的 `powered=false` 驱动。
- `deploy_controller.gd`：`place()` 之后 `_sync_deploy()`，只有 `Net.online()` 才上报；单机路径完全不变。

仍然存在的边界（不是 bug，但下一个人要知道）：

- 客户端镜像**不本地结算伤害**，子弹/AI 打上去要等主机广播；主机不认可的位置，客户端在收到拒绝包之前会短暂看到自己放下的模型。
- 电量、剪切进度、引爆都没有做插值，只按可靠包到达即更新。
- 迟到补建依赖 `match_running`；开局前的加入靠部署页自己的就绪名单同步。
- 双端验证只在 localhost 跑过，没测高延迟/丢包/断线重连。

### 12.4.1 盾牌同步（仍然只同步档位）

盾的状态走 `Net.report_gear_state(id, shield_up, crack_stage)`（`net_manager.gd` 的 `_host_gear_state` / `_broadcast_gear_state` / `remote_player.apply_gear_state`）。
**盾耐久仍是各端各算**，只同步"裂纹档位"；要做"盾被打爆"的一致表现，得把 `shield_durability` 也塞进这个参数。

### 12.5 自检与截图

```bash
godot --headless --path . --log-file dev/lint.log res://dev/lint.tscn             # 预期 98 个脚本, 0 个失败
godot --headless --path . --log-file dev/gear_check.log res://dev/gear_check.tscn # 预期 GEAR: 失败=0（含 6 件的升级树门槛断言）
godot --path . --resolution 1600x900 --log-file dev/gear_state_shot.log res://dev/gear_state_shot.tscn
# → dev/gear_shield.png / gear_shield_cracked.png / gear_scope.png / gear_build.png
godot --headless --path . --log-file dev/net_deploy_check.log res://dev/net_deploy_check.tscn
# 预期 NET_DEPLOY: 失败=0（7 条：离线空转 / 镜像幂等 / 状态回写 / 清场 / 电量同步 / 迟到补建参数 / 拒绝撤孤）
godot --headless --path . --log-file dev/net_host.log res://dev/net_two_peer.tscn -- --host
godot --headless --path . --log-file dev/net_client.log res://dev/net_two_peer.tscn -- --join
# 双进程真联机：主机打印 mine_id/cam_id + peers=1，客户端打印 TWO_PEER: mirrors=2 失败=0（摄像头电量应为 0.50）
```

`dev/ind04_perimeter_shot.tscn` 拍废弃工厂外围（注意主场景的 CanvasLayer 必须先 `visible = false`，否则拍出来是部署台）。

## 13. 组合瞄具与准星（2026-12-05 加，交给建模 AI）

### 13.1 边界
- 模型装配只改 `scripts/weapons/optic_models.gd`（现 33 行，只是把现成部件按档位摆位）。
- 准星只改 `scripts/ui/hud.gd` 里的 `class ReticleCanvas`。
- **不要动**：`Optics.DATA` 的字段名、`Optics.modes_*` 静态函数、`WeaponController.mode_index / effective_zoom / effective_reticle / effective_sight_dy / effective_reticle_brightness / adjust_zoom`。这些是逻辑层，改了会连带坏掉开镜、滚轮换档、画中画。

### 13.2 模型装配契约
```gdscript
static func build(b, root: Node3D, def: WeaponDef, pos: Vector3, r: float) -> void
```
- `b`：`WeaponModel.Batch`，照着 `WeaponModel._holo_sq / _reddot_tube / _scope` 的调用方式画部件。
- `root`：父节点（坐标系与枪模一致：+X 右、+Y 上、−Z 枪口）。
- `pos`：光轴基准点（米）；`r`：镜筒半径基准（0.022–0.026 m），做尺寸参照。
- 每档都要挂一份，数据来自 `Optics.modes_of(def.optic)`。

### 13.3 档位字段（optics.gd 已定义，别改名）
| 字段 | 含义 |
| --- | --- |
| `model` | 该档几何：`holo` / `tube_dot` / `scope`（可新增自己的值，但要在 `build()` 的 match 加分支） |
| `zoom` | 该档倍率，只有 scope 档用 |
| `reticle` | 该档准星 id，`none` 表示不画分划 |
| `sight_dy` | 相对主光轴的垂直偏移（米），>0 在光轴上方 |
| `dz` | 沿枪管的前后偏移（米），把两套镜子错开避免穿插 |

现数据：`flip_1_3` 档0 = holo / holo_box / dz -0.03，档1 = scope / 3.0 / none / dz 0.05；`stack_1_6` 档0 = tube_dot / dot / sight_dy 0.05，档1 = scope / 6.0 / mil_cross。

### 13.4 两把镜的目标外形
1. **翻转式 1–3×**：方形全息（窗口约 40×32 mm）在导轨上，后面拖一个可翻开的 3× 放大镜筒（φ≈30 mm、长≈70 mm），默认翻在一边不挡视窗；用 `dz` 错开，放大镜与全息共光轴。
2. **叠装式 1–6×**：上面筒状红点（φ≈30 mm、长≈65 mm，`sight_dy 0.05`），下面 6× 镜筒（φ≈30 mm、长≈180 mm）；红点在上、镜筒在下，镜筒不能挡红点视窗。

硬约束：
- 不得进入 `pos` 前后 ±60 mm 的视窗柱体。
- 镜片走 `WeaponModel._add_scope_window(...)`，材质用 `glass`（alpha 0.012）/ `holo_glass`（0.055）；`tube_glass` 现为 0.026。
- 全部部件用 `b` 批处理画，不要每个小件建 `MeshInstance3D`（视模型每帧可见，节点数直接吃帧）。
- 不开 `cast_shadow`。
- 3× / 6× 档必须走 `_scope(...)` 的镜内视口路径，否则开镜没有画中画。

### 13.5 光轴与开镜对齐（逻辑已实现）
- 开镜时枪下压 `target_pos.y -= effective_sight_dy() * _ads_blend`，`sight_dy > 0` 的镜子会自动落到屏幕中心，建模不用额外平移。
- 镜内视场 `fov = ADS_FLAT_FOV * ADS_SCOPE_PULL / effective_zoom()`，倍率由数据驱动；模型只负责镜片在屏幕上的大小（`window_radius` 决定遮罩半径）。
- 镜内相机的 `cull_mask` 已排除 `VIEWMODEL_LAYER`(bit2) 与 `SCOPE_LAYER`(bit1)，新部件挂在枪模下即可自动排除；别放到默认 layer 1。

### 13.6 准星（含"3 倍档没有准星"）
- 位置：`hud.gd` 的 `class ReticleCanvas extends Control`，`_draw()` 按 `style` 分支画；`c` 中心像素、`mil_scale` 每 mil 像素、`zoom_scale`、`lens_limit` 镜片半径像素。
- 颜色：`RED`（发光分划）、`INK`（黑描边）；所有线先画 2.6–3.0 宽描边再画 1.1–1.4 主线，避免亮天空下糊掉。
- 现有 style：`dot / holo_box / mil_cross / chevron_dots`（2 倍棱镜的 BDC 三条横杠 + 100/200/300 米数字）以及 `none`（`_reticle.visible = style != ""`）。
- `style` 来源 `WeaponController.effective_reticle()`；新增准星就在 `_draw()` 加 match 分支，并把 id 写进对应档的 `Optics.modes[].reticle`。
- 亮度：`Optics.reticle_brightness(id)`（微型红点 0.45 / 管式 0.75 / 方形全息 1.0 / 其余 0.85），HUD 乘到 `ReticleCanvas.modulate.a`，不要写死在分划颜色里。
- 3× 档 `reticle` 是 `none`，翻到 3 倍不画分划是需求。
- 分划必须与 `mil_scale` 成比例，中心不得偏离 `c`。

### 13.7 验收
1. `godot --headless --path . --log-file dev\lint.log res://dev/lint.tscn` → 失败必须 0。
2. 实机：部署台装 `flip_1_3` / `stack_1_6` → 开镜看档0 → 滚轮换档 → 3× 无分划 / 6× 有密位，镜内倍率对得上。
3. 截图 `dev/optic_flip_m0/m1.png`、`dev/optic_stack_m0/m1.png`；注意 `dev/optic_mode_shot.tscn` 注入瞄具会被 `refresh_optic()` 还原，实机验证更可靠。

---

## 14. 特殊武器（缴获限定，2026-12-06）

### 14.1 规则
- **来源**：只有打 **塔利班（`taliban`）掉 1%**、**黑杰克小队（`blackfox`）掉 5%** 才有几率缴获，其它兵种不掉。掉在地上是一个普通武器箱，按 F 拾取。
- **不卖、不配**：`WeaponDefs.by_slot()` 会跳过所有 `special: true` 的枪，所以部署台/商店/配装界面都不会出现它们。
- **改装锁死**：配件由 `WeaponDefs.SPECIAL_ATTACHMENTS` 写死；`GameState.equip_attachment()` 对特殊武器直接返回 `false`，`GameState.get_attachment()` 优先返回预设（旧存档里残留的配件配置也会被覆盖）。要看预设，读 `WeaponDefs.special_attachments(id)`。
- **联机**：掉落判定用 `Net.world_seed + net_index` 的确定性随机（与死亡竞赛掉枪同一套），主机与客户端生成同一个箱子，不需要额外 RPC。
- **数值定位**：同型量产枪的基础上「更轻/更稳/更快」中的两项，不堆到无脑强；价格字段填 0（不参与整备费与商店）。

### 14.2 三把特殊武器

**HK416 · 破晓**（`hk416x`，5.56×45mm，自动）
> 黑杰克小队指挥官的自购枪。短行程活塞 + 竞技扳机组，30 发加长弹匣与全枪黑化的夜战套件，枪声在夜里比量产 HK416 更闷。

属性取向量产 HK416：射速 820 rpm、人机工效 1.0、后坐更小、射程 380 米；固定配件是重型消音器 + 战术握把 + 加长弹匣 + 精密枪托 + 红外组合灯 + 长枪管。开镜用叠装瞄具 `stack_1_6`（筒状红点 / 4 倍镜两档）。

**MK14 · 猎手**（`dmrx`，7.62×51mm，半自动）
> 黑杰克小队神枪手用的 MK14 EBR。加重枪管、竞赛级扳机与 118LR 弹，半自动点射几乎不抬枪；代价是自重比原版还重半公斤。

半自动 320 rpm、单发伤害高于量产 MK14、射程 420 米；固定配件为枪口制退器 + 战术握把 + 加长弹匣 + 狙击枪托 + 红外激光 + 长枪管，瞄具 `scope6x`。

**UMP45 · 寒鸦**（`ump45x`，.45 ACP，自动）
> 黑杰克小队的静音近战枪。一体式消音枪管 + 30 发加长弹匣，弹速慢但单发重，室内清房时几乎听不到方位。

700 rpm、30 发、射程 130 米；固定配件为消音器 + 短握把 + 加长弹匣 + 轻枪托 + 战术灯 + 标准枪管，瞄具 `reddot_micro`。

### 14.3 两把新枪（数据已落地，界面暂不放出）
- **SPAS-12**（`spas12`，12 Gauge，半自动霰弹）：6 发管仓、逐发压弹，比 Benelli M4 更重、弹容更小，但弹丸更集中、单发伤害更高，定位是巷战一发换一个。价格 5600。
- **M40A5**（`m40a5`，7.62×51mm，栓动）：5 发弹仓、拉栓 1.2 秒一发，单发伤害高于 MK14，射程 800 米，适合大图找射击位。价格 6400。

两把都先写进 `UI_HIDDEN`，武器界面那边改完后把 id 从名单里删掉，就会自动出现在 `by_slot()` 列表里。

### 14.5 生涯页与保底

- 大厅「单人游戏 → 生涯」：击杀、塔利班/黑杰克分项、最远击杀、完成任务、缴获特殊武器、塔利班/黑杰克 100 杀计数、枪械使用 TOP5、最常用枪、各地图局数与胜场。存档字段在 `user://armory.cfg`（`career_*`、`special_kill_progress`、`special_drop_pending`）。
- 保底规则：塔利班每 100 杀掷一次 1%，黑杰克每 100 杀掷一次 5%；命中置 `special_drop_pending`，**下一局开局**在玩家正前方 3 米刷一把随机特殊武器（`GameState.take_pending_special_drop()`，消费后清零并 +1 缴获数）。
- 联机同样生效：主机与客户端各记自己的击杀，刷枪走各自的开局流程。
- 手枪瞄具白名单：`Items.PISTOL_OPTICS`（`iron_pistol`、`iron_ar`、`iron_ak`、`reddot_micro`）。`Items.attachment_allowed()` 用 `WeaponDef.slot == "sidearm"` 判断，4 倍/6 倍/棱镜/热像/组合镜一律装不上；白名单只对 `optic` 槽生效，枪口/握把/弹匣等不受影响。
- 图鉴每把枪的说明来自 `scripts/weapons/weapon_lore.gd` 的 `WeaponLore.text()`（27 条背景），改文案只动这个文件。

### 14.4 新增一把特殊武器的步骤
1. `weapon_defs.gd` 的 `DATA` 加条目，`"special": true`、`"price": 0`，并把 id 加进 `UI_HIDDEN`。
2. 同文件 `SPECIAL_ATTACHMENTS` 加 `{id: {muzzle/grip/mag/stock/light/barrel: 配件 id}}`（配件必须是 `items.gd` 里已存在的 id，且要过 `Items.attachment_allowed()`）。
3. `ERGO` 表加人机工效。
4. 掉率不用改：`enemy.gd` 的 `SPECIAL_DROP_CHANCE` 已按阵营配置，池子取自 `WeaponDefs.special_ids()`。
5. 自检：`dev/lint.tscn` 0 失败；实机 `help` 不放，直接跑一场塔利班图反复击杀看掉落（掉率低，可用 `dev/` 里的探针临时把 `SPECIAL_DROP_CHANCE` 调 1.0，验完改回）。


## 15. 本机运行约束（硬性，2026-12-07）

这台机器是 **GTX 1660 Ti（6 GB 显存）**，桌面/浏览器常年占掉 4~5 GB，显存余量只有 1 GB 左右。游戏用 Forward+ 渲染，画质到「高 / 极高」时会分配 SDFGI 级联、SSIL、体积雾、光追探针，直接把这 1 GB 吃穿。

**症状**：启动或进图后崩，日志里是一串

```
ERROR: Couldn't create Vulkan image in memory ... (VkResult error -2).
ERROR: Cannot create texture: SDFGI Cascade Light Data
CrashHandlerException: Program crashed with signal 11
```

`-2` 就是 `VK_ERROR_OUT_OF_DEVICE_MEMORY`，不是代码 bug、不是驱动 bug。

### 15.1 必须遵守

1. **只窗口化，不要全屏。** 全屏会把窗口撑到 3440×1440，SDFGI 级联按视口尺寸分配，显存直接翻倍。
2. **画质开最低（性能档）。** 性能档等价于：阴影关、全局光照关、体积光关、抗锯齿关、GPU 加速关、光追关。
3. 想开高画质时，一次只抬一项（先阴影，再全局光照），抬完进图看是否崩；顺序反了很容易一次吃掉全部余量。
4. 截图/探针脚本一律先压画质再加载主场景，否则探针自己就能把游戏跑崩：

```gdscript
GameState.skip_save_load = true
GameState.set_quality(0)
GameState.set_graphics_option("gpu_accel", false)
var main: Node = load("res://scenes/main.tscn").instantiate()
```

5. 不要同时开多个游戏实例做联机测试；每个实例都要独立分配 SDFGI 与阴影缓冲。

### 15.2 代码里已经做的兜底

- `GameState` 的默认值改为：`quality_level = 0`、`display_mode = 2`（窗口化）、`gpu_accel = false`、`shadow/gi/fog = 0`。
- `load_quality()` 首次读取旧 `user://settings.cfg` 时会做一次 `safe_defaults_v1` 迁移，把上面这些值写回存档；迁移只做一次，之后玩家在设置里动了就听玩家的。
- 存档位置：`%APPDATA%\Godot\app_userdata\Tactical Strike\settings.cfg`（删除后重进会重新生成安全默认）。

## 16. 靶场与靶场挑战（2026-12-07）

### 16.1 靶位

`scripts/game/training_range_builder.gd` 的 `TARGET_LINES` 决定靶位，距离按射击线 `z = 78` 折算（`range_m = 78 - z`）：

| 距离 | 数量 | 说明 |
|---|---|---|
| 10 m | 3 | 速射小靶，挑战热身用 |
| 25 m | 3 | 固定靶 |
| 50 m | 2 | 固定 + 1 个左右移动靶 |
| 75 m | 2 | 移动靶 |
| 100 m | 3 | 每日任务「100 米靶命中」只认这一排 |
| 120 m | 2 | 远距离补位（150 m 前的过渡） |
| 150 m | 2 | 大号远靶 |

另有 6 个**弹出靶**（`POPUP_SPOTS`）：平时压在 `y = -2.4` 以下、不可见也不可打，只在挑战期间升起。

### 16.2 靶场挑战

- 射击线西侧 `CONSOLE_POS = (-19, 0, 76)` 有挑战台，**靠近 3.4 米内按 E** 开始/结束。
- 限时 60 秒；躯干 1 分、爆头 2 分；记分牌实时显示「挑战 N 秒 · X 分 · 命中 Y（爆头 Z）」，上方 `Label3D` 只显示倒计时秒数。
- 结束时弹出靶收回地下，成绩按两条每日任务上报：
  - `range_challenge_runs`（完成次数，`report`）
  - `range_challenge_score`（单次最高分，`report_best`）
- 中途离开靶场不结算，也不扣任何东西；挑战不影响经济，不生成敌人。

### 16.3 每日任务的 sandbox 标记

靶场相关模板（`range_100 / accuracy / moving_target / range_headshots / range_challenge_runs / range_challenge_score`）都带 `"sandbox": true`：

`_draw_entries()` 遇到 sandbox 直接返回空数组，不挂词条。原因是靶场没有昼夜、任务计时、支援这些可判条件，挂上「夜枭 / 急令 / 孤军」这类词条，任务永远做不完。

新增靶场任务时记得同样加 `sandbox` 与 `"requires": {"mode": "range"}`。

### 16.4 自检

`godot --headless --path . res://dev/training_check.tscn`，通过时打印：

```
RANGE: level=res://scripts/game/training_range_builder.gd targets=24 enemies=0
RANGE: ray_hit=true
RANGE: down=true up=true
RANGE: popups=6 up=true score=3 stowed=true
RANGE: 通过
```

`targets=24` = 13 个常驻靶 + 6 个弹出靶 + 5 个新增靶位（3×10 m、2×120 m）。改靶位数量时同步改这个断言。

## 17. 雇佣兵生涯（规划，2026-12-07 定方向，未开工）

> 状态：**只写计划，不写代码。** 等塔防 / 搜打撤等前置做完再启动。

### 17.1 定位

合同制雇佣兵生涯 = **唯一主线玩法**。做完之后，大厅里的「清剿」「任务行动」「Boss 战」不再作为独立入口存在，而是被合同参数组合出来：合同类型决定目标组合、敌人配置与结算方式。

### 17.2 核心循环

大厅合同板 → 读简报（目标 / 时限 / 附加条款 / 敌情 / 报酬）→ 自费配装 → 进场执行 → 撤离结算 → 声望与评级。

结算口径：`佣金 + 撤离带出的拾取 − 弹药消耗 − 装备损失`。

三条数值线：

| 线 | 作用 | 复用 |
|---|---|---|
| 佣金 | 弹药、装备、保险 | 现有 `GameState.credits` |
| 声望 | 决定能接的合同评级（D→S） | 新建，不复用 `progression.level` |
| 信誉 | 违约 / 平民伤亡 / 丢装备时下降，影响报酬与黑市价 | 新建 |

### 17.3 新手导入（合同 1–4）

前 2–4 张合同固定为教学链，不打乱随机，教完才放开自由接单：

1. **合同 1**：基础移动、射击、撤离读条——单点目标，敌人极少。
2. **合同 2**：清剿目标 + 战利品拾取，教结算与背包。
3. **合同 3**：部署物（铁丝网 / 地雷 / 摄像头）+ 据点防守，接塔防切片。
4. **合同 4**：综合——多目标 + 敌人波次 + 撤离，教保险与失败代价。

教学用现有 `campaign_tutorial.gd` 那套提示机制，不新做教程系统。

### 17.4 剧情

轻叙事，不做对话树。载体三样：合同简报文本、行动中的无线电播报、结案后的简短信件/报告。剧情只用来交代"为什么去这个地方"，不承担分支选择。

### 17.5 模式合并方式

| 原入口 | 合并后 |
|---|---|
| 清剿 | 合同类型「肃清」：`clear_area` + 击杀配额 |
| 任务行动 | 合同类型「行动」：`intel/destroy/rescue/recover/sabotage` 随机 2–3 个 |
| Boss 战 | 高评级合同的终局目标：`assassinate` + 多阶段 Boss |
| 死亡竞赛 / 训练场 | 保留为独立训练入口，不进合同 |

### 17.6 失败惩罚（已定）

**失败 = 丢失全部携带装备**：带入的武器、护甲、弹药、部署物，以及局内拾取，全部清空。局外仓库里没带进来的东西不受影响。

代价很硬，配套两条兜底（**待定，需拍板**）：

- 保险条款：额外付保费，失败返还一部分装备（或按比例折成佣金）。
- 新手保护：合同 1–4 期间失败不清空，只扣佣金。

### 17.7 里程碑

- **M1 合同板 + 结算**：3 张合同、佣金/声望/信誉三条线、结算面板。验收：接单→执行→撤离→数字正确。
- **M2 教学链**：合同 1–4 固定教学，`campaign_tutorial` 复用。验收：新号按顺序能走完。
- **M3 模式合并**：清剿 / 任务 / Boss 入口下线，改由合同参数生成。验收：原三种玩法都能从合同板进入且结算一致。
- **M4 剧情与雇主**：简报文本、无线电、结案信；3 个虚构雇主各给一套装备渠道。

### 17.8 风险

- 失败丢全部装备，对新手挫败感极强，必须有 17.6 的兜底，否则留存会被第一张合同劝退。
- 声望与信誉两条线容易互相打架，实现时只让信誉影响价格，不让它影响能否接单。
- 合并入口会动 `lobby.gd` 的单人页与 `main.gd` 的模式分支，属于跨文件改动，M3 要单独排期。