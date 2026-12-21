# 折面角色资产（TacticalStrike）

全兵种改为硬朗折面遮脸风格，只遮脸部；三套造型按兵种分配，暗影小队换成黑甲红缝强化版，生涯第 60 章（`shadow_final`）终局 Boss 使用独立模型 `boss_body_elite.glb`。

## 兵种映射

| 兵种 kind | 普通兵体 | 面罩风格 | 暗影兵体（blackfox / shadow_final） |
|---|---|---|---|
| `rifleman` / `commander` / `medic` / `grenadier` / `rusher` 等默认 | `soldier_body.glb` | A：分体双镜折面护目镜 + 折面半脸壳 + 八边滤罐 | `soldier_body_shadow_std.glb` |
| `heavy` / `juggernaut` | `soldier_body_heavy.glb` | B：**保留原圆滑大护目镜** + 折面下颌壳 + 加大滤罐 | `soldier_body_shadow_heavy.glb` |
| `sniper` / `scout` / `assassin` | `soldier_body_scout.glb` | C：折面单片宽风镜 + 折痕面巾 | `soldier_body_shadow_scout.glb` |
| `boss`（普通 boss_squad） | `boss_body.glb`（旧模型原样保留） | — | — |
| `boss` + `elite_boss`（生涯 #60 shadow_final） | `boss_body_elite.glb` | 尖冠双角、苍灰病态皮肤的面部（深眼窝/颧骨/旧伤疤）、六只熔红眼 + 额头竖眼、无唇咧口 + 上下两排牙齿（含尖犬齿）与牙龈、前伸獠牙滤罐、三层肋骨甲+胸骨刃+红核、不对称肩刺+残刃、披风与背脊刃；持 Boss 重机枪 |

普通兵体来自 `gen_facet_head.py` 的三套折面头与 `gen_facet_characters.py` 的蒙皮/装备；暗影变体在同一生成器里追加 `MatAccent` 自发光红缝、高立领、三层尖刺肩甲、红菱形胸核、脊柱甲、残破披肩与护胫。

**拟真面部（`gen_facet_face_real.py`）**：暗影三兵体不再是全黑壳面甲——上半脸改为露肤的真实头部网格（眉脊、眼窝、鼻梁、颧骨、脸颊），带真实眼球（眼白/虹膜/瞳孔）、上下眼睑、睫毛、加粗皱眉、右脸刀疤，只保留鼻梁以下的半脸呼吸器/面巾；终局 Boss 不再是骷髅盔，改为直接建在头骨上的苍灰病态人脸 + 7 只眼（2 主眼、2 颞副眼、2 颧副眼、1 额头竖眼）、鼻孔、裂口、牙龈与牙齿、面部旧伤疤，外层保留尖冠、獠牙滤罐与肩甲。运行时材质由 `CharacterMaterials` 程序化生成：`shadow_skin/boss_skin`（可平铺色斑贴图 + 毛孔法线 + 三平面投影）、`shadow_eye/boss_eye`（血丝眼白贴图）、`boss_iris`（熔红发光虹膜）、`boss_teeth/gum/socket/scar` 等，`enemy.gd` 按槽位覆写。

## 接入点

- `scripts/ai/enemy_types.gd`：`BODY_GLB_BY_KIND` 分配 heavy / scout 兵体；`_boss(elite)` 写入 `elite_boss`。
- `scripts/ai/factions.gd`：`blackfox` 与 `shadow_final` 带 `shadow_visual: true`，`apply_modifiers` 透传该键。
- `scripts/ai/enemy.gd`：`SHADOW_BODY_BY_KIND` 按兵种替换暗影兵体（保留 DLC 自定义 `body_glb`）；`BOSS_BODY_ELITE_GLB` 及独立的 `_boss_elite_body_scene` / `_boss_elite_arm_meshes` / `_boss_elite_glove_meshes` 缓存；终局 Boss 的臂甲/手甲保留表面材质走 `_override_boss_surfaces`，并跳过普通 Boss 的程序化滤罐/电台/天线/弹链/红镜筒避免叠件。缺失资产时依次回退普通 Boss / 方盒子。
- `scripts/ai/character_materials.gd`：`boss_accent()` 熔红自发光材质（眼、胸核、腕缝）；拟真皮肤/眼白/牙齿/牙龈/疤/眼窝材质与 `_hash01/_vnoise2/_fbm2/skin_texture/skin_pore_normal/eye_texture` 程序化贴图函数。
- 暗影兵体的运行时材质槽：`MatUniform / MatBoot / MatGear / MatMetal / MatShadowSkin / MatShadowEye / MatShadowIris / MatShadowPupil / MatShadowBrow / MatShadowScar / MatAccent`；终端 Boss 为 `MatBossCloth / MatBossPlate / MatBossPanel / MatBossMetal / MatBossAccent / MatBossGlove / MatBossSkin / MatBossSocket / MatBossEye / MatBossIris / MatBossScar / MatBossGum / MatBossTeeth`。暗影不再走 `_build_kind_gear` 叠程序化面罩/滤罐，避免和露肤半脸重叠。

## 重新生成

```powershell
$blender = 'D:/software/Blender 5.3/blender.exe'
& $blender --background --factory-startup --python tools/blender/gen_facet_characters.py -- --out tools/blender/facet_variants/bodies
& $blender --background --factory-startup --python tools/blender/gen_facet_boss.py -- --out tools/blender/facet_variants/boss
```

产物复制到 `assets/characters/`（`*.import` 由 `.gitignore` 忽略，新机器需 Godot 重新导入：`godot --headless --path . --import`）。

## 预览与自检

- 实机组装预览：`godot --path . --resolution 1600x900 res://dev/facet_ingame_shot.tscn`，输出到 `tools/blender/facet_variants/review/ingame/`。
- 头像/兵体原型预览：`dev/facet_showcase.tscn`；单头预览：`dev/facet_face_shot.tscn`。
- 契约与运行时自检：`godot --headless --path . res://dev/facet_characters_check.tscn`（200 项断言，含拟真皮肤/眼牙材质槽覆写），已登记进 `dev/run_regression.ps1` 默认套件。
- 成品总览：`tools/blender/facet_variants/review/facet_final_sheet.png`（折面兵种/暗影/Boss 全身）与 `facet_real_sheet.png`（暗影三兵体面部特写 + 终局 Boss 拟真面部特写）。
