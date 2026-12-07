class_name WeaponDef
extends Resource

## 单把武器的数据定义。数值直接决定手感，改这里不用碰逻辑。

@export var id := ""
@export var display_name := ""
@export var caliber := ""          # 口径，如 "5.56x45mm"，部署台与弹药条目共用
# 口径 id 对应 Items.CALIBERS 的键。展示用 caliber 要写 "7.62x51mm"，
# 伤害表要的是 "762x51" 这种紧凑键，两者不能混用。
@export var caliber_id := ""
# 专属弹药 id，见 Items.AMMO。决定这把枪吃哪种口径的弹药。
@export var ammo_id := ""
@export var slot := "large"        # large（步枪/冲锋枪/霰弹枪/轻机枪） / sidearm（手枪）
@export var firing_mode := "auto"  # auto / semi / burst / pump / bolt
@export var price := 0             # 经济未启用，目前只用于界面展示
# 仅用于界面展示的基准伤害：口径基础伤害 × damage_scale × 弹丸数。
# 实战伤害在 WeaponController._fire() 里重新按口径表 × 弹药类型 × 枪管 × damage_scale 计算。
@export var damage := 24.0
# 狙击/DMR 的倍率修正：同样口径下更长的枪管与更强的装药，保持一枪一个的手感。
@export var damage_scale := 1.0
@export var fire_interval := 0.105
@export var mag_size := 30
@export var reserve := 180
@export var reload_time := 1.9
@export var spread_hip := 0.022
@export var spread_ads := 0.003
@export var max_range := 150.0
@export var automatic := true
@export var pellets := 1
@export var ads_fov := 50.0
@export var shell_reload := false   # 霰弹枪逐发装填
# 人机功效：1.0 为基准；越高切枪与举镜越快，重型机枪/反器材枪明显更低。
@export var ergonomics := 1.0
# 空枪含默认配件的公斤数。枪越重，背着它走路越费体力、站定回体力也越慢，
# 负重与体力结算统一走 Loadout.total_weight() / weapon_weight()。
@export var weight := 3.0
@export var optic := "iron_ar"
## 组合瞄具当前档位（0 = 第一档）。只建当前档，避免大镜挡在小镜后面。
@export var optic_mode := 0      # 瞄具 id，见 Optics 数据库
@export var model_style := "rifle"  # rifle / smg / shotgun / sniper / pistol / lmg
# 同一套 style 模型按型号微调枪身长度：只缩放 z 轴，准星/枪管/枪口会一起跟着变。
@export var model_len := 1.0
## 特殊武器：只能从敌人身上缴获，属性高于量产型，配件锁死在 WEAPON 数据里
## （WeaponDefs.special_attachments()），玩家不能改装。
@export var special := false
@export var sfx := "rifle"
@export var hip_pos := Vector3(0.3, -0.26, -0.6)
# ads_pos.y 必须等于 -sight_height：举镜时把光轴压到相机中心线上，
# 模型、HUD 分划用的都是这同一个高度，改一个就得同步改另外两处。
@export var ads_pos := Vector3(0, -0.075, -0.28)
@export var sight_height := 0.075
# 个别枪导轨高度不同时的微调。改了 y 就必须同步改 ads_pos.y，否则光轴偏掉。
@export var optic_offset := Vector3.ZERO
