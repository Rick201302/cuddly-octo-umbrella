# 枪械重做任务书（交给 MiniMax Code / 模型 MiniMax 4）

把 `TacticalStrike/assets/weapons/` 下的枪械模型按下面规格重做一遍，几何要更细、轮廓更准，但不要改游戏代码里的任何数值。

## 项目位置
- 工程根：`D:\deepseek\AI_NAS\TacticalStrike`
- 导出目录：`assets/weapons/<枪id>.glb`
- 建模脚本：`tools/blender/`（`gen_weapons.py` 是几何库 + 导出器，`guns_*.py` 是按家族拆的 BUILDERS 模块）
- Blender：`D:\software\Blender 5.3\blender.exe`，用 `blender.exe -b -P tools/blender/gen_all.py` 跑

## 必须遵守的导出契约
- 坐标：Godot 约定，枪口朝 `-Z`，单位米，原点在握把与机匣交界处。
- 每把枪必须导出这些节点：`Base`、`Mag_<variant>`、`Muzzle_<variant>`、`Stock_<variant>`、`Grip_<variant>`，以及锚点 `Anchor_Muzzle`、`Anchor_GripRear`、`Anchor_GripFront`、`Anchor_Optic`、`MuzzleTip_<variant>`。
- 允许的材质名只有：`steel`、`steel_dark`、`polymer`、`rubber`、`brass`、`port`、`wood`、`carbon`、`accent`、`od_green`。
- 单枪三角面上限 30000，导出前按材质合并（`join_by_material`），不要留 N 个碎网格。

## 需要重做的枪（id → 型号）
ak47 → AK47；ak74m → AK74M；ak12 → AK12；qbz95 → QBZ95-1；qjb95 → QJB95-1（95 平台班用机枪，75 发弹鼓 + 两脚架）；qbz191 → QBZ191；qbz192 → QBZ192（短管）；qbu191 → QBU191（精确射手型，长导轨 + 两脚架）；vector → KRISS Vector（.45，注意枪机偏置和短行程后坐结构）；ump45 → UMP45 量产型。

## 交付时要自证
1. 每个 GLB 的字节数与节点名清单（必须包含上面全部节点名）。
2. 每把枪的三角面数（Blender 里统计，别估算）。
3. 从 `dev/` 里留一张四分之三视角预览 PNG，命中问题自己修完再交。
4. 只改 `tools/blender/` 与 `assets/weapons/`，不要动 `scripts/` 下的数值、不要动 `project.godot`、不要 git commit。
