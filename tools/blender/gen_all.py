"""批量导出全部枪械 GLB。

各枪族模块 guns_ar / guns_ak / guns_dmr / guns_pistol / guns_smg / guns_shotgun /
guns_cn 各自暴露一个 BUILDERS 字典；gen_ash12 是独立脚本，这里包装成 ash12 的
builder。全部注册进 gen_weapons.BUILDERS 后再调用它的 main()。

用法：
    blender.exe --background --python tools/blender/gen_all.py                 # 全部 38 把
    blender.exe --background --python tools/blender/gen_all.py -- hk416 fal   # 指定几把
    blender.exe --background --python tools/blender/gen_all.py -- --drum-debug # 弹鼓朝向对照

只重导出模型；导出后请运行 python tools/check_glb.py 检查面数预算、材质白名单和退化面。
"""

import importlib
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import gen_weapons as L

GUN_MODULES = ("guns_ar", "guns_ak", "guns_dmr", "guns_pistol", "guns_smg", "guns_shotgun", "guns_cn")

for _name in GUN_MODULES:
    try:
        _mod = importlib.import_module(_name)
    except ModuleNotFoundError as exc:
        if exc.name != _name:
            raise
        print("SKIP 模块缺失：%s" % _name)
        continue
    L.BUILDERS.update(_mod.BUILDERS)
    print("MODULE %s -> %s" % (_name, ", ".join(sorted(_mod.BUILDERS.keys()))))

try:
    import gen_ash12 as _ash12
except ModuleNotFoundError as exc:
    if exc.name != "gen_ash12":
        raise
    print("SKIP 模块缺失：gen_ash12")
else:
    def _build_ash12():
        # export_weapon 会重置场景并清空 _MATS，皮肤材质必须在 build 前重建。
        _ash12._blood_material()
        return _ash12.build()

    L.BUILDERS["ash12"] = _build_ash12
    print("MODULE gen_ash12 -> ash12")

L.main()
