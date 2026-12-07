"""批量导出全部枪械 GLB。

gen_weapons.py 是几何库 + 试点四把枪；其余枪的建模代码按家族拆在
guns_ar.py / guns_ak.py / guns_small.py 里，各自暴露一个 BUILDERS 字典，
这里把它们注册进 gen_weapons.BUILDERS 后再调用它的 main()。

用法：
    blender.exe --background --python tools/blender/gen_all.py                 # 全部
    blender.exe --background --python tools/blender/gen_all.py -- hk416 fal   # 指定几把
    blender.exe --background --python tools/blender/gen_all.py -- --drum-debug # 弹鼓朝向对照
"""

import importlib
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import gen_weapons as L

GUN_MODULES = ("guns_ar", "guns_ak", "guns_dmr", "guns_pistol", "guns_smg", "guns_shotgun")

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

L.main()
