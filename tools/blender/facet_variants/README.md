# 折面角色资产（TacticalStrike）

全兵种改为硬朗折面遮脸风格，只遮脸部；三套造型按兵种分配，暗影小队换成黑甲红缝强化版，生涯第 60 章（`shadow_final`）终局 Boss 使用独立模型 `boss_body_elite.glb`（写实全遮脸防毒面具 + 战术头盔 + 干净的重型板甲，无发光件）。

## 兵种映射

| 兵种 kind | 普通兵体 | 面罩风格 | 暗影兵体（blackfox / shadow_final） |
|---|---|---|---|
| `rifleman` / `commander` / `medic` / `grenadier` / `rusher` 等默认 | `soldier_body.glb` | A：分体双镜折面护目镜 + 折面半脸壳 + 八边滤罐 | `soldier_body_shadow_std.glb` |
| `heavy` / `juggernaut` | `soldier_body_heavy.glb` | B：**保留原圆滑大护目镜** + 折面下颌壳 + 加大滤罐 | `soldier_body_shadow_heavy.glb` |
| `sniper` / `scout` / `assassin` | `soldier_body_scout.glb` | C：折面单片宽风镜 + 折痕面巾 | `soldier_body_shadow_scout.glb` |
| `boss`（普通 boss_squad） | `boss_body.glb`（旧模型原样保留） | — | — |
| `boss` + `elite_boss`（生涯 #60 shadow_final） | `boss_body_elite.glb` | **写实全遮脸重甲**：黑色橡胶全脸防毒面具（双圆镜片 + 金属压圈、口鼻呼气阀格栅、两侧圆柱滤毒罐、头带）+ 实用型战术头盔（圆顶、加强筋、NVG 底座、包耳与后颈护片）；内层深色战术服打底，外穿石墨/枪灰重型板甲：胸甲主板+腹板+背板、护喉、三层紧凑圆角护肩、护臂、腰带与大腿护板、护膝护胫、装甲靴。无任何人脸/皮肤/眼牙、尖冠、红发光、电台、天线、弹匣包、水袋、斜挎带、急救包、枪套等杂物；持 Boss 重机枪（枪由 `enemy.gd` 的 `_build_boss_gun` 另建，不属皮肤） |

普通兵体来自 `gen_facet_head.py` 的三套折面头与 `gen_facet_characters.py` 的蒙皮/装备；暗影变体在同一生成器里追加 `MatAccent` 自发光红缝、高立领、三层尖刺肩甲、红菱形胸核、脊柱甲、残破披肩与护胫。

**面部与身体分工**：暗影小队（`blackfox` / `shadow_final`）保持全遮脸——黑色折面面甲/风镜/工程面巾，不露皮肤，只保留红色眼缝与胸口红核作为暗场识别；A/C 红眼缝、B 保留原圆滑护目镜。终局 Boss（`gen_facet_boss.py`）在 2026-12 改为写实全遮脸重甲：① 头部——近黑哑光橡胶全脸面罩完整包住额头以下至下巴与两颊，一对带金属压圈与螺栓的圆形深色镜片、口鼻部前突的呼气阀格栅、两侧一对圆柱滤毒罐（带分段压环、盖与固定带）及绕到头盔后部的头带，上戴高切/全护战术头盔（圆顶、3 条细加强筋、NVG 底座、包耳与后颈护片、包边）；内部以 `BossHeadSeal`（面罩橡胶材质）封头、`BossHoodNeck`（布料）接护颈，脸窗（y 1.60–1.78）内无布料顶点、无皮肤/眼/牙/皮肤贴图。② 身体——只保留盔甲：深色内层战术服打底，外穿厚实胸甲（多面棱板 + 叠层胸骨盾板）、腹板、肋侧甲片、背板、护喉、三层紧凑圆角护肩、护臂、腰带扣、裙甲与大腿外侧护板、护膝、胫甲、装甲靴、战术手套；彻底删除多眼拟真人脸、尖冠、红宝石、翼状肩刺、披风，以及电台、天线、弹匣包、水袋、斜挎带、急救包、腰包、枪套等附件。③ 配色——深石墨/枪灰哑光金属 + 近黑橡胶，包边/滤罐盖用略亮的金属槽；全身无自发光。运行时由 `CharacterMaterials` 按槽位程序化覆写：`boss_cloth`（布料）、`boss_plate`（哑光板甲）、`boss_panel`（内衬板/胸骨盾板）、`metal()`（金属包边/滤罐盖/镜片压圈）、`boss_mask`（橡胶面罩/滤罐/镜片底/内衬）、`glove(0.0, true)`（手套，无发光）；暗影兵体仅使用 `shadow_accent()` 发光材质，不再挂载皮肤/眼球槽位。`boss_skin / boss_eye / boss_iris / boss_teeth / boss_gum / boss_socket / boss_scar / boss_accent` 等函数仍留在脚本中，但终局 Boss 模型与运行时都不再引用它们。

## 接入点

- `scripts/ai/enemy_types.gd`：`BODY_GLB_BY_KIND` 分配 heavy / scout 兵体；`_boss(elite)` 写入 `elite_boss`。
- `scripts/ai/factions.gd`：`blackfox` 与 `shadow_final` 带 `shadow_visual: true`，`apply_modifiers` 透传该键。
- `scripts/ai/enemy.gd`：`SHADOW_BODY_BY_KIND` 按兵种替换暗影兵体（保留 DLC 自定义 `body_glb`）；`BOSS_BODY_ELITE_GLB` 及独立的 `_boss_elite_body_scene` / `_boss_elite_arm_meshes` / `_boss_elite_glove_meshes` 缓存；终局 Boss 的手臂/手套为写实装备网格，逐表面走 `_override_boss_surfaces`（手套用 `CharacterMaterials.glove(0.0, true)`，无发光），并跳过普通 Boss 的程序化滤罐/电台/天线/弹链/红镜筒避免叠件；`_build_boss_armor` 在 `elite_boss` 下直接返回。缺失资产时依次回退普通 Boss / 方盒子。
- `scripts/ai/character_materials.gd`：终局 Boss 实际用到 `boss_cloth()`、`boss_plate()`、`boss_panel()`、`boss_mask()`、`metal()`、`glove(0.0, true)`（均无自发光）；`boss_accent()` 熔红自发光材质与拟真皮肤/眼白/牙齿/牙龈/疤/眼窝材质及 `_hash01/_vnoise2/_fbm2/skin_texture/skin_pore_normal/eye_texture` 等函数仍保留，但终局 Boss 不再引用。
- 暗影兵体的运行时材质槽（6 个）：`MatUniform / MatBoot / MatGear / MatMetal / MatGoggle / MatAccent`；终局 Boss 为 6 个无发光槽 `MatBossCloth / MatBossPlate / MatBossPanel / MatBossMetal / MatBossMask / MatBossGlove`（镜片与金属配件共用 `MatBossMetal` 前缀）。旧槽 `MatBossAccent / MatBossSkin / MatBossSocket / MatBossEye / MatBossIris / MatBossScar / MatBossGum / MatBossTeeth` 已从终局 Boss 模型移除。暗影不再走 `_build_kind_gear` 叠程序化面罩/滤罐，避免和折面全遮脸头重叠。

## 重新生成

```powershell
$blender = 'D:/software/Blender 5.3/blender.exe'
& $blender --background --factory-startup --python tools/blender/gen_facet_characters.py -- --out tools/blender/facet_variants/bodies
& $blender --background --factory-startup --python tools/blender/gen_facet_boss.py -- --out tools/blender/facet_variants/boss
```

产物复制到 `assets/characters/`（`*.import` 由 `.gitignore` 忽略，新机器需 Godot 重新导入：`godot --headless --path . --import`）。

## 预览与自检

- 实机组装预览：`godot --path . --resolution 1600x900 res://dev/facet_ingame_shot.tscn`，输出到 `tools/blender/facet_variants/review/ingame/`。
- 终局 Boss 专用审阅截图：`godot --path . --resolution 1600x900 res://dev/boss_elite_shot.tscn`（走真实 `EnemyAgent.build_proxy_visual` 的精英 Boss 路径），输出 `tools/blender/facet_variants/review/boss_elite_*.png`（正面/斜侧/背面/枪械实机/头部特写/暗场等 13 张），并同步到 `tools/blender/facet_variants/review/ingame/`。
- 头像/兵体原型预览：`dev/facet_showcase.tscn`；单头预览：`dev/facet_face_shot.tscn`。
- 契约与运行时自检：`godot --headless --path . res://dev/facet_characters_check.tscn`（204 项断言，含暗影全遮脸无皮肤槽、终局 Boss 全遮脸防毒面具与无发光契约：含 `MatBossMask` 且无 `MatBossAccent`/旧脸部槽、脸窗顶点被面罩类材质覆盖且无布料顶点、各槽位运行时覆写为无自发光材质、7 骨与 4 段手臂/手套节点齐全、AABB 肩宽 < 0.95 m 且身高 1.85–2.05 m、三角面预算 1.5–4 万、无程序化电台/弹链/天线叠件），已登记进 `dev/run_regression.ps1` 默认套件。
- 成品总览：`tools/blender/facet_variants/review/facet_final_sheet.png`（折面兵种/暗影/Boss 全身）与 `facet_real_sheet.png`（暗影三兵体全遮脸特写；其中的终局 Boss 拟真面部特写为改版前旧图）。
- 终局 Boss 改版总览：`tools/blender/facet_variants/review/boss_mask_sheet.png`（2×2：正面全身 / 斜侧全身 / 背面全身 / 头部特写，中文标注）。
