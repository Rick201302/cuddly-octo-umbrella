"""一次性数据补丁：胸挂加医疗容量、医疗消耗品加占位与重量。"""

import io

PATH = "scripts/game/items.gd"

RIG_PATCHES = [
    ('"id": "rig_none", "name": "无胸挂", "max_magazines": 2, "max_throwables": 2,',
     '"id": "rig_none", "name": "无胸挂", "max_magazines": 2, "max_throwables": 2, "max_medical": 4,'),
    ('"id": "rig_light", "name": "轻型胸挂", "max_magazines": 4, "max_throwables": 4,',
     '"id": "rig_light", "name": "轻型胸挂", "max_magazines": 4, "max_throwables": 4, "max_medical": 10,'),
    ('"id": "rig_heavy", "name": "重型胸挂", "max_magazines": 8, "max_throwables": 8,',
     '"id": "rig_heavy", "name": "重型胸挂", "max_magazines": 8, "max_throwables": 8, "max_medical": 18,'),
]

# id -> (占位格数, 重量 kg)。占位按"现实体积 + 实用性"给：
# 急救包能一次治全套所以贵占位，绷带/止血粉/止痛药小而便宜，血袋最占地方，起搏器按盒子算。
MEDICAL_PATCHES = [
    ('"id": "medkit", "name": "IFAK 单兵急救包", "price": 350, "stack_max": 6,',
     '"id": "medkit", "name": "IFAK 单兵急救包", "price": 350, "stack_max": 6, "carry_size": 3, "weight": 0.35,'),
    ('"id": "bandage", "name": "压缩绷带", "price": 120, "stack_max": 8,',
     '"id": "bandage", "name": "压缩绷带", "price": 120, "stack_max": 8, "carry_size": 1, "weight": 0.12,'),
    ('"id": "hemostatic", "name": "止血粉", "price": 180, "stack_max": 6,',
     '"id": "hemostatic", "name": "止血粉", "price": 180, "stack_max": 6, "carry_size": 1, "weight": 0.10,'),
    ('"id": "tourniquet", "name": "止血带", "price": 140, "stack_max": 4,',
     '"id": "tourniquet", "name": "止血带", "price": 140, "stack_max": 4, "carry_size": 1, "weight": 0.10,'),
    ('"id": "morphine", "name": "吗啡", "price": 260, "stack_max": 4,',
     '"id": "morphine", "name": "吗啡", "price": 260, "stack_max": 4, "carry_size": 1, "weight": 0.12,'),
    ('"id": "bloodbag", "name": "血袋", "price": 420, "stack_max": 2,',
     '"id": "bloodbag", "name": "血袋", "price": 420, "stack_max": 2, "carry_size": 4, "weight": 1.20,'),
    ('"id": "painkiller", "name": "止痛药", "price": 90, "stack_max": 6,',
     '"id": "painkiller", "name": "止痛药", "price": 90, "stack_max": 6, "carry_size": 1, "weight": 0.08,'),
    ('"id": "splint", "name": "夹板", "price": 150, "stack_max": 4,',
     '"id": "splint", "name": "夹板", "price": 150, "stack_max": 4, "carry_size": 2, "weight": 0.30,'),
    ('"id": "adrenaline", "name": "肾上腺素", "price": 220, "stack_max": 4,',
     '"id": "adrenaline", "name": "肾上腺素", "price": 220, "stack_max": 4, "carry_size": 1, "weight": 0.10,'),
    ('"id": "defibrillator", "name": "心脏起搏器", "price": 900, "stack_max": 1,',
     '"id": "defibrillator", "name": "心脏起搏器", "price": 900, "stack_max": 1, "carry_size": 3, "weight": 0.90,'),
]


def main() -> int:
    text = io.open(PATH, encoding="utf-8").read()
    missed = []
    for old, new in RIG_PATCHES + MEDICAL_PATCHES:
        if old not in text:
            missed.append(old.split(",")[0])
            continue
        text = text.replace(old, new, 1)
    io.open(PATH, "w", encoding="utf-8", newline="\n").write(text)
    print("missed:", missed)
    return 0


raise SystemExit(main())
