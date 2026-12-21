class_name Player
extends CharacterBody3D

## 第一人称控制器。武器逻辑委托给 WeaponController。

const FPHandsScript := preload("res://scripts/player/fp_hands.gd")
## 第三人称身体：和敌人同一套骨架 + soldier_body.glb 蒙皮，外加玩家的盔/甲/背包层。
## 联机替身（RemotePlayer）复用同一个组件，外观字段两端共用。
const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
## 损坏词条：从敌人身上扒下来的医疗品按档衰减药效。
const GearDamageScript := preload("res://scripts/game/gear_damage.gd")
## 滑铲状态机（纯逻辑）：冲刺中按蹲下触发，见 _update_slide。
const SlideStateScript := preload("res://scripts/player/slide_state.gd")

signal died
signal damaged(amount: float)
# 医疗反馈：HUD 在治疗完成/被打断时给出短提示，玩家能立刻知道结果。
signal heal_used(item_name: String)
signal heal_failed(reason: String)
## 倒地状态进出。HUD 用它开关倒地压暗与救治提示。
signal downed_changed(active: bool)
# 起搏器自救失败原因：HUD 在屏幕下方给一句提示。
# 以前这里全是静默 return，玩家按 F 没反应、又不知道为什么，只能当成 bug 报。
signal defib_failed(reason: String)

const WALK_SPEED := 6.0
const SPRINT_SPEED := 9.0
# 蹲行 = 走路 ×0.55（6.0 × 0.55 = 3.3）：蹲着只是更稳、更难被打中，不是"慢一倍"。
const CROUCH_SPEED := 3.3
# 滑铲起步的一次性体力消耗（走 drain_stamina：非硬核/无限体力/肾上腺素自动免扣）。
const STAMINA_SLIDE_COST := 12.0

# ---- 站姿 / 蹲姿 ----
# 站立胶囊 1.8m、蹲下 1.2m。Godot 的 CapsuleShape3D.height 是整体高度（圆柱段 + 2×半径），
# 半径 0.4 → 圆柱段 1.0 / 0.4，形状节点位置始终取 height/2，脚底就永远踩在 y=0。
const STAND_HEIGHT := 1.8
const CROUCH_HEIGHT := 1.2
const CAPSULE_RADIUS := 0.4
# 眼高：站 1.6、蹲 1.12。联机同步直接读 crouch_amount（见 get_crouch_amount），
# 不再用眼高反推——那样满蹲只能算出 0.8，远端永远只摆八成蹲姿。
const STAND_EYE := 1.6
const CROUCH_EYE := 1.12
# 眼睛比身体中线前 20cm。旧版眼睛压在胸腔正上方，低头时 0.4×0.22 的胸甲
# 在 16cm 处铺满整个屏幕，腿全被挡住——这也是"蹲下侧身模型不动"的根因。
# 20cm 时从眼睛到腿的视线正好擦过胸甲前缘（差 7cm），低头能看到膝盖和鞋。
const EYE_FORWARD := 0.24
# 蹲下时上身还要弯一点腰，而不是整个人垂直矮一截。
const CROUCH_TORSO_LEAN := 0.10
# 蹲/起时长。crouch_amount 用 move_toward 线性走，两端能精确落在 0/1，
# 探头读到的胶囊高度才不会是"差了 0.01 的中间值"。
const CROUCH_TIME := 0.16
# 站起探测胶囊上下各收 5cm：贴地时不把地板当成"头顶障碍"。
const HEADROOM_INSET := 0.05
# 髋部随蹲下下沉的高度。和相机下沉量（1.6-1.12=0.48）取同值：
# 蹲下时胸甲相对眼睛的高度不变，画面里动的是折叠起来的腿和弯腰的角度。
const CROUCH_DROP := 0.48
const LEG_HIP_Y := 0.85
# 大腿/小腿等长：折叠后两段的横向位移正好抵消，脚掌仍落在髋部正下方。
const LEG_THIGH_LEN := 0.425
const LEG_SHIN_LEN := 0.425

# ---- 侧身 ----
# 头横移上限 = 胶囊半径：相机不跑出胶囊横截面，墙角处就不会看到墙后。
const LEAN_MAX := 0.4
# 侧身重心偏出支撑面：移速 ×0.8。
const LEAN_SPEED_MULT := 0.8
# 侧身是整个人从脚下往侧面倒：躯干 0.12rad（约 7°），再叠 0.06rad 让上半身探得更明显。
const LEAN_BODY_TILT := 0.12
const LEAN_TORSO_TILT := 0.06
# 蹲下时相机晃动打折（散布本身在 weapon_controller，禁改；这里用同等的"更稳"表现）。
const CROUCH_SWAY_MULT := 0.6
# 侧身开镜时枪身贴墙更稳一点点，幅度克制，不动平衡。
const LEAN_AIM_SWAY_MULT := 0.95
# 蹲下时枪托抵肩更实，后坐小幅压低（站姿恒为 1.0）。
const CROUCH_RECOIL_MULT := 0.88
# 自动登步：路缘/人行道 0.15~0.24 米，玩家不用跳。
# 楼梯踏步是 rise 0.276 米（tile_kit 的 12 级直跑梯），0.28 刚好卡在生死线上，
# 提到 0.35 才能一级级走上楼，又不会让玩家直接跨上 0.5 米矮墙。
const STEP_HEIGHT := 0.35
const STEP_PROBE := 0.62
const JUMP_VELOCITY := 5.2
const GRAVITY := 18.0
const MOUSE_SENS := 0.0022
## 后坐水平的固定摆动序列（左右交替，幅度由枪械 recoil_h 缩放）。
## 用固定序列而不是每发随机：玩家才能练出压枪肌肉记忆，而不是只能靠反应硬拉。
## 依然是"不回正"手感——停火后准星留在你压到的位置。
const RECOIL_SWING := [0.0, 0.9, -0.7, 1.3, -1.1, 0.6, -1.4, 1.0, -0.5, 1.25, -0.85, 0.75]
# 大倍率镜开镜灵敏度：只有 zoom >= 4 的两面镜子（4x ACOG、8x 长焦）下调鼠标速度，
# 红点/全息/2x 棱镜和腰射都保持 1.0。
# 系数用 1/sqrt(zoom) 而不是 1/zoom：8 倍按 1/zoom 只剩 12.5%，转身得把鼠标从桌垫
# 这头甩到那头，实战里根本挪不动；sqrt 下 4x=50%、8x=35.4%——画面放大 N 倍时同样的
# 鼠标行程扫过的角度缩到 1/N，开镜后"手指画多长、准星在屏幕上走多远"大致还成正比，
# 这是高分倍镜手感最常见的折中。
const SCOPE_SENS_MIN_ZOOM := 4.0
# 拟真血量只有一套：血容量（cc）。没有 HP，创伤直接换算成失血。
const MAX_BLOOD := 5000.0
# 一点伤害约等于 20cc 全血：5000cc 对应 250 点净伤害。
const BLOOD_PER_DAMAGE := 20.0
## 七个部位，各自 100 点耐久。头/胸归零直接死亡；腹归零只算重伤；四肢归零是黑肢。
const PART_MAX := 100.0
const PART_ZONES := ["head", "thorax", "abdomen", "arm_l", "arm_r", "leg_l", "leg_r"]
const PART_DAMAGE_MULT := {
	"head": 2.2, "thorax": 1.0, "abdomen": 1.2,
	"arm_l": 0.7, "arm_r": 0.7, "leg_l": 0.75, "leg_r": 0.75,
}
static func is_limb_zone(zone: String) -> bool:
	return zone == "arm_l" or zone == "arm_r" or zone == "leg_l" or zone == "leg_r"
## 血压由血容量、疼痛和肾上腺素推出来：满血 122/78，失血过半进入休克区。
const BP_SYS_FULL := 122.0
const BP_DIA_FULL := 78.0
const BP_DOWNED := 70.0
const BP_DEATH := 38.0
## 失血分级 0 无 / 1 渗血 / 2 喷血 / 3 动脉，数值是每秒失血量（cc）。
const BLEED_RATE_BY_TIER := [0.0, 14.0, 38.0, 95.0]
## 倒地：血压掉到临界以下、或血容量低于 52% 时有概率晕倒，而不是直接死。
const DOWNED_CHANCE := 0.35
const DOWNED_BLOOD_RATIO := 0.52
## 倒地后固定三十秒，走完就死。倒计时不显示给玩家。
const DOWNED_LIFE := 30.0
## 倒地时的视点高度与侧倾角：眼睛几乎贴地（0.18 米，比躺平的胸口再高一点），
## 只留一点点侧倾表示人歪在地上，不再像旧版那样整个画面侧翻 66 度。
const DOWNED_EYE_HEIGHT := 0.18
const DOWNED_ROLL := 0.12
## 倒地趴姿：身体绕 X 轴扑倒 90 度贴地。模型在建立时以脚底为原点，
## 前移 PRONE_FORWARD 之后头正好落在相机脚下、躯干与腿往后拖，第一人称低头就能看到自己趴着。
const DOWNED_PRONE_LIFT := 0.12
const DOWNED_PRONE_FORWARD := 1.55
## 独立的倒地血量：被打会掉，流干也会死。它和 HP/血容量分开，
## 所以"倒地瞬间血本来就不多"不会变成"立刻死"。
const DOWNED_HP_MAX := 100.0
const DOWNED_DRAIN := 100.0 / 30.0
## 失血越多倒地血量流得越快，最多再快 2.2/秒。
const DOWNED_DRAIN_BLEED := 2.2
## 心跳间隔：满血倒地时慢，接近零秒时快。
const HEART_BEAT_SLOW := 1.15
const HEART_BEAT_FAST := 0.38
## 队友救治：站到倒地的替身旁边按住 F 三秒。
const REVIVE_RANGE := 2.6
const REVIVE_TIME := 3.0
var blood := MAX_BLOOD
# 手感优先：满体力冲刺约 14.5 秒，停下不到 1 秒就开始回，约 7 秒回满。
# 轻装走路也能慢慢回（WALK_REGEN_RATIO），负重走路只掉不回。
const STAMINA_REGEN := 22.0
const STAMINA_SPRINT_COST := 11.0
const STAMINA_JUMP_COST := 11.0
const STAMINA_DELAY := 0.9
# 轻装边走边回的比例：站着 100%，走路 45%，冲刺不回。
const WALK_REGEN_RATIO := 0.45
# 体力见底时腿发沉：低于上限的两成后走路/蹲行降速，冲刺本身继续消耗到 0。
const LOW_STAMINA_RATIO := 0.2
const LOW_STAMINA_WALK_MULT := 0.8
# 摔落：落地竖直速度超过 8.5 m/s 开始受伤（约 2.5 米净落差），
# 每超出 1 m/s 扣 5 点；单次伤害达到 35 点直接骨折。
const FALL_SAFE_SPEED := 8.5
const FALL_DAMAGE_PER_SPEED := 5.0
const FALL_FRACTURE_DAMAGE := 35.0
const FALL_MAX_DAMAGE := 90.0
# 使用医疗品期间只能挪动：移动速度压到 25%。
const HEAL_MOVE_MULT := 0.25
# 任务目标交互（按住 F 走条）同样只能挪动，与治疗同档。
const MISSION_INTERACT_MOVE_MULT := 0.25
# 医疗品没配 use_time 时的兜底时长。
const HEAL_TIME := 2.0
# 压制：被火力覆盖时上升，停火 0.6 秒后按这个速度衰减（满值约 6 秒清空）。
const SUPPRESS_DECAY := 16.0
# F 拾取范围：脚边到两米半，约一个身位，避免隔着墙/远处误拾。
const PICKUP_RANGE := 2.5

# ---- 肢体血量 ----
# 左右手共用一条、左右腿共用一条，各 50 点。不显示在 HUD 上，只在调试面板可见。
# 归零不是「断肢」，而是手感残疾：手残端不稳枪，腿残走不快也扛不住。
const LIMB_MAX := 50.0
# 命中四肢时按伤害折算成肢体血：45 点伤害的步枪命中大约扣 16 点。
const LIMB_HIT_SCALE := 0.35
# 夹板刚固定完腿还是麻的：7 秒内小幅降速且不能冲刺（是使用之后，不是使用期间）。
const SPLINT_DEBUFF_TIME := 7.0
const SPLINT_DEBUFF_SPEED_MULT := 0.85
# 止血带扎紧后肢体被锁住 4 秒：不能开火、不能冲刺，移速降到 85%。
const LIMB_LOCK_SPEED_MULT := 0.85
# 吗啡：40 分钟窗口内打到第 3 支算过量——先心动过速，随后直接倒地并清空计数。
const MORPHINE_WINDOW_MSEC := 2400000
const MORPHINE_SAFE_DOSES := 2
const MORPHINE_OD_TIME := 6.0
# 腿伤：掉到一半就开始生效，归零后幅度加倍。
const LEG_LIMP_SPEED_MULT := 0.75
const LEG_WALK_STAMINA_COST := 3.0
const LEG_SPRINT_COST_MULT := 1.5
const LEG_REGEN_MULT := 0.6
const LEG_STEP_PAIN := 1.5
# 手伤：归零档的枪口抖动幅度（弧度），叠在体力/疼痛/压制三层之上。
const ARM_SWAY_AMP := 0.028

# ---- 投掷 ----
# 按住 G 蓄力，1 秒蓄满；松开出手。初速在 8~22 m/s 之间线性映射，
# 8 m/s 是脚下轻抛（近处封锁门口），22 m/s 是全力投（跨院子）。
const THROW_CHARGE_TIME := 1.0
const THROW_SPEED_MIN := 8.0
const THROW_SPEED_MAX := 22.0
const THROW_COOLDOWN := 1.0
# 槽位顺序与库存 id / Grenade.kind 一一对应，按 X 循环切换。
# 最后两个是呼叫式支援的标记弹：它们不占部署台投掷物格子，靠 Support 的冷却限次。
## 两套投掷池分开：V 键在「普通投掷物」与「支援标记弹」之间切模式，X 键只在
## 当前模式的池里轮换。否则玩家想在破片雷和烟雾之间切，得跳过五个标记弹。
const THROW_IDS := ["grenade", "smoke", "flash", "impact"]
const THROW_KINDS := ["frag", "smoke", "flash", "impact"]
const THROW_LABELS := ["M67 破片手雷", "M18 烟雾弹", "M84 闪光弹", "M68 碰炸手雷",
	"黄色烟标记（呼叫烟雾弹迫击炮）", "红外频闪标记（呼叫导弹）"]
## V 键切换的两套投掷池。两个池各自记住自己选中的项，来回切不会互相重置。
enum ThrowMode { THROWABLE, SUPPORT_MARKER }
# 蓄力时移动速度乘数：一只手握着拉环的雷，跑不快。
const THROW_MOVE_MULT := 0.7

## 七个部位耐久。头和胸归零直接死亡；四肢归零是黑肢（减益，不致死）。
var part_hp: Dictionary = {}
## 失血分级 0..3、受伤部位、抑制系数（1.0 = 伤口完整流血）。
var bleed_tier := 0
var bleed_zone := ""
## 每次挨打自增：换弹、切镜、占点这类读条靠它判断有没有被打断。
var damage_serial := 0
# HUD 只认 player.grenades，所以每帧把 GameState 库存同步到这个镜像变量。
var grenades := 3

# 当前投掷槽位：0=手雷 1=烟雾 2=闪光。HUD 禁改，切换反馈只能靠投出去的效果。
var throw_slot := 0
## 当前投掷模式：THROWABLE=手雷/烟雾/闪光/碰炸，SUPPORT_MARKER=支援标记弹。
var throw_mode := ThrowMode.THROWABLE
## 当前选中的支援标记弹 id（""=支援池里还没选出东西）。买断设备、本局无限，
## 只受 Support 的呼叫冷却限制；支援模式下按 X 在已买断的标记弹之间轮换。
var support_marker := "":
	set(value):
		support_marker = value
		# 外部直接写入非空标记弹（dev/smoke.gd、dev/ui_check.gd 就是这么用的）
		# 时顺带进入支援模式，否则 _current_throwable_id() 仍按手雷模式返回。
		if value != "":
			throw_mode = ThrowMode.SUPPORT_MARKER
## 本局剩余可投的标记弹：弹种 id → 剩余枚数。首次查询时从 GameState 抄一份，
## 之后投一枚扣对应弹种一枚，互不共用。
var _support_left: Dictionary = {}
var _support_init := false
# 公开给 HUD/其它系统查询："正在蓄力（手雷在手上）"。
var throwing := false
var _throw_charging := false
var _throw_charge := 0.0

# 闪光弹致盲：blinded 是剩余秒数，_blind_total 是本次致盲的起始时长。
var blinded := 0.0
var _blind_total := 0.0
# 夜视仪吃闪：强白闪阶段很短，但残余白幕拖得很长；热成像完全免疫。
const NVG_FLASH_BLIND_MULT := 2.2
const NVG_FLASH_PEAK := 0.2
var _blind_peak := 0.0
# 耳鸣重播计时与总时长：白屏很长，单段耳鸣只有 4 秒，中间要再接。
var _tinnitus_timer := 0.0
var _tinnitus_left := 0.0
var _blind_layer: CanvasLayer
var _blind_rect: ColorRect

# 体力是隐藏数值：只在低体力时通过瞄准晃动、喘息声和 HUD 暗角表现。
var stamina := 160.0
## 体力上限（用户 m03943：100 → 160）。冲刺/跳跃消耗不变，所以续航直接变长。
var max_stamina := 160.0
var _stamina_delay := 0.0
# 本次滞空达到过的最大下落速度，落地时结算摔落伤害。
var _fall_speed := 0.0

# 梯子攀爬：探针只检测 layer 32 的梯子 Area3D，靠近后按前进/跳跃向上爬。
const LADDER_CLIMB_SPEED := 3.0
var _ladder_probe: Area3D
var _climbing := false
var _ladder: Area3D = null
var _ladder_cooldown := 0.0

# 伤情同样不显示数字，全部靠视觉和听觉反馈。
var pain := 0.0
var bleeding := false
# 失血速率（点/秒）：不同部位/伤害打出不同严重度，绷带只能压掉一部分。
var bleed_rate := 1.0
# take_hit 已经在上面按部位滚过失血判定，take_damage 不再重复滚一次。
var _bleed_roll_done := false
var fracture := false
## 骨折的是哪一段（"leg_l"/"leg_r"/"arm_l"/"arm_r"）。夹板只固定这一处。
var fracture_zone := ""
var _leg_damage_total := 0.0
var _heartbeat_phase := 0.0

# 肢体血量：归零之前只有半档轻效，归零后才真正残疾。
## 兼容旧接口：手臂/腿部血量取左右两侧里更差的那一边，换算成 0..50 的老刻度。
var limb_arm: float:
	get:
		return minf(float(part_hp.get("arm_l", PART_MAX)), float(part_hp.get("arm_r", PART_MAX))) * 0.5
	set(value):
		var full := clampf(value * 2.0, 0.0, PART_MAX)
		part_hp["arm_l"] = full
		part_hp["arm_r"] = full
var limb_leg: float:
	get:
		return minf(float(part_hp.get("leg_l", PART_MAX)), float(part_hp.get("leg_r", PART_MAX))) * 0.5
	set(value):
		var full := clampf(value * 2.0, 0.0, PART_MAX)
		part_hp["leg_l"] = full
		part_hp["leg_r"] = full
# 夹板恢复期剩余秒数：>0 时不能冲刺、移速略降。
var splint_debuff := 0.0

# 本帧是否在冲刺：公开给 WeaponController 判断"收枪姿态 / 禁止开火"。
# 以前武器用「水平速度 > 5」反推冲刺，可走路速度是 6.0——正常走路也越过阈值，
# 于是走路就收枪、打不出子弹。冲刺与否是**意图**（按住 shift 且身体允许），
# 不是速度的副产品：负重、侧身、低体力、肾上腺素都会改速度，用速度反推必然误判。
var _sprinting := false
# 滑铲状态机：active 期间方向锁在起步瞬间、水平速度由它接管（见 _update_slide）。
var _slide = SlideStateScript.new()

# healing 公开给 WeaponController 在开火前检查；_healing 是剩余时间，_healing_total 是本次总时长。
var healing := false
# 任务目标按住 F 交互中：由 MissionDirector 每帧写入，只影响移速。
var mission_interacting := false
# 按住开空投箱时的移动倍率：箱子每帧写，玩家在算完速度后复位成 1.0。
var crate_speed_mult := 1.0
## 每日任务行进距离的累加器：攒够 10 米才上报一次。
var _walk_distance_pending := 0.0
## 自检开关：置真后不再随机倒地，免得冒烟测试被 35% 概率搅乱。
var downed_disabled := false
# 倒地状态：downed_life 剩余秒数，downed_hp 独立倒地血量。
var downed := false
var downed_life := 0.0
var downed_hp := 0.0
## 起搏器：六十秒冷却，充能次数按"这一趟带没带"算，都是临时变量，不进存档。
## 部署界面选 1 件（stack_max 1）就够——带一件给三次电击，不带就是 0 次。
const DEFIB_ITEM_ID := "defibrillator"
const DEFIB_CHARGES := 3
var defib_charges := 0
var defib_cooldown := 0.0
var _defib_layer: CanvasLayer

# ================================================================ 生命体征测量
# 血压/血氧不是随时能读的仪表：把袖带/探头贴到七个部位里的任意一处，跑完一次测量。
# 徒手袖带只能读个大概（带 ±误差），带了便携监护仪才是精确读数。读数会随时间变旧。
const MEASURE_TIME_CUFF := 3.4
const MEASURE_TIME_DEVICE := 2.0
const VITALS_STALE_AFTER := 45.0
const CUFF_SYS_ERROR := 12.0
const CUFF_DIA_ERROR := 8.0
const CUFF_SPO2_ERROR := 5.0
const VITAL_DEVICE_ID := "vital_monitor"

var vitals_known := false
var vitals_exact := false
var vitals_sys := 0.0
var vitals_dia := 0.0
var vitals_spo2 := 0.0
## 上次测量贴在哪个部位（七部位之一，不再只限手臂）。
var vitals_site := ""
## 兼容别名：旧读数与自检仍按 vitals_arm 读写，落到同一个字段上，旧读数不会炸。
var vitals_arm: String:
	get:
		return vitals_site
	set(value):
		vitals_site = value
var vitals_age := 9999.0
var _measure_site := ""
var _measure_left := 0.0
var _measure_total := 0.0
var _measure_exact := false

# 药物副作用：血压/心率的短期偏移与失血加速，随时间衰减回零。
var _side_bp := 0.0
var _side_bpm := 0.0
var _side_bleed := 0.0
var _side_bp_left := 0.0
var _side_bpm_left := 0.0
var _side_bleed_left := 0.0
## 不写死类型：class_name 要等全局类缓存刷新，preload 出来的实例按 Variant 用。
const DownedMinigameScript := preload("res://scripts/ui/downed_minigame.gd")
var _defib_game
## 心跳间隔计时：倒地后从慢到快。
var _heart_beat_timer := 0.0
## 正在救治的目标替身与进度。
var revive_target: Node3D = null
var revive_progress := 0.0
var _downed_rect: ColorRect
var _healing := 0.0
var _healing_total := 0.0
## 本次用药期间的移速倍率：默认沿用包扎的 HEAL_MOVE_MULT，
## 能量饮料这类"边喝边走得慢一点"的药用自己的 use_move_mult 覆盖。
var _healing_move_mult := HEAL_MOVE_MULT
# 进度条走完才结算的药效。中途中弹会清空 pending，库存不扣除。
var _pending_medical: Dictionary = {}
var _pending_medical_id := ""
## 这一次治疗点在哪个部位上（""=旧的整体用药，auto_heal 与库存界面走这条）。
var _pending_medical_zone := ""

# 肾上腺素：15 秒内小幅加速且不消耗体力，药效结束时体力立刻清零。
const ADRENALINE_TIME := 15.0
const ADRENALINE_SPEED_MULT := 1.12
var adrenaline := 0.0

# 止血带的肢体锁定剩余秒数；吗啡的疼痛屏蔽剩余秒数（7 秒，不上 HUD）。
# 疼痛屏蔽期间任何来源的疼痛都不再累加，画面抖动与闷哼一起停。
var limb_lock := 0.0
var pain_block := 0.0
# 吗啡过量：40 分钟窗口内的注射时间戳（毫秒），以及心动过速倒计时。
var _morphine_hits: Array[int] = []
var _morphine_od := 0.0
var _morphine_beat := 0.0

# 压制 0..100：越高准星越飘、射击散布越大。HUD 只在 >5 时画边缘暗角和方位弧。
var suppression := 0.0
var _suppression_source := Vector3.ZERO
var _suppression_delay := 0.0

var head: Node3D
var camera: Camera3D
var weapon: WeaponController
## 手持道具（盾牌/断线钳/测距仪）与部署物（地雷/铁丝网/摄像头）的后端控制器。
## 界面层只读它们的 state()/can_place()，输入入口在 _unhandled_input 里分发。
var equipment: EquipmentController
var deployer: DeployController
## 测距仪模型的整体放大系数：机身太小在视野里只剩一个黑方块，
## 放大 1.35 倍后目镜屏和机身轮廓都清楚，取景画面也跟着变大。
const RF_VIEW_SCALE := 1.35
## 第一人称手持道具模型（举盾时挡在镜头前）。
var _gear_view: GearHoldView
## 测距仪画中画瞄准镜。
var _ranger_scope: RangefinderScope
## 基地这类和平场景里枪是收起来的：开火/换弹/切模式一律不响应。
var weapons_locked := false
## 举盾时枪与手臂被藏起来：记录是否是我们藏的，收盾后要还原。
var _gear_hiding_weapon := false
## 上次上报给联机的道具状态签名，避免每帧发 RPC。
var _gear_sync_sig := ""

## 当前携带的三把武器 id（大枪 1 / 大枪 2 / 手枪），部署台选择后写回这里。
var loadout_ids: Array[String] = []

var _step_timer := 0.0
var _grenade_cooldown := 0.0
var _pitch := 0.0
## 后坐水平摆动序列的游标，见 RECOIL_SWING。
var _recoil_swing_index := 0
var _lean := 0.0
## 0 = 站，1 = 蹲。胶囊尺寸、眼高、腿折叠、移速档位共用这一个连续值，
## 不再各自插值，避免"相机已经蹲下、胶囊还是站姿"这种错位。
var crouch_amount := 0.0
## 当前产生的噪音半径（米）。敌人靠这个"听"到脚步和枪声，判个大概位置。
var noise_radius := 0.0
## 本局是否挨过打。每日任务里的"未受伤击杀"要靠它，复活/重开时清掉。
var took_damage_session := false
## 头顶被挡住、松开按键也站不起来。HUD 禁改，这里只作为可查询状态。
var crouch_blocked := false
var _capsule: CapsuleShape3D
var _capsule_shape: CollisionShape3D
var _headroom_probe: CapsuleShape3D
var _headroom_query: PhysicsShapeQueryParameters3D

# 伤情/体力表现用的计时器。_fx_time 给正弦抖动做时间基准。
var _fx_time := 0.0
var _walk_phase := 0.0
var _breath_timer := 0.0
var _grunt_timer := 0.0
var _heartbeat_timer := 0.0

var body: Node3D
## 建身体时的布料材质：换枪后重建手臂要复用，不能每次 new 一份。
var _body_uniform: StandardMaterial3D
var _body_torso: Node3D
var _body_legs: Node3D
## 每条腿的髋/膝/脚关节：蹲下时绕这两处折叠，而不是压 scale.y。
var _body_hips: Array[Node3D] = []
var _body_knees: Array[Node3D] = []
var _body_feet: Array[Node3D] = []
## 第一人称手部（挂在武器控制器下，跟着枪走）：掌心/四指/拇指 + 两骨手臂 IK。
var _body_arms: Node3D
var _hands: FPHandsScript
var _body_timer := 0.0
var _body_signature := ""
## 第三人称蒙皮身体。第一人称下隐藏上半身、只留腿和躯干，避免方块穿帮。
var _pvis: Node3D
## 走路/蹲行的迈步相位：两腿交替，视觉上"腿在动"。
var _gait_phase := 0.0


func _ready() -> void:
	_reset_parts()
	collision_layer = 2
	collision_mask = 1 | 4
	add_to_group("player")

	var shape := CollisionShape3D.new()
	_capsule = CapsuleShape3D.new()
	_capsule.radius = CAPSULE_RADIUS
	_capsule.height = STAND_HEIGHT
	shape.shape = _capsule
	shape.position = Vector3(0, STAND_HEIGHT * 0.5, 0)
	add_child(shape)
	_capsule_shape = shape

	# 站起检测：按站立尺寸做一份探测胶囊 + 复用一份查询参数。
	# 只查询 layer 1（世界几何），不把敌人/拾取物当成天花板。
	_headroom_probe = CapsuleShape3D.new()
	_headroom_probe.radius = CAPSULE_RADIUS
	_headroom_probe.height = STAND_HEIGHT - HEADROOM_INSET * 2.0
	_headroom_query = PhysicsShapeQueryParameters3D.new()
	_headroom_query.shape = _headroom_probe
	_headroom_query.collision_mask = 1
	_headroom_query.collide_with_areas = false
	_headroom_query.exclude = [get_rid()]

	# 梯子探针：只监听 layer 32，不改变玩家原有的 1|4 碰撞。
	_ladder_probe = Area3D.new()
	_ladder_probe.name = "LadderProbe"
	_ladder_probe.collision_layer = 0
	_ladder_probe.collision_mask = 32
	_ladder_probe.monitoring = true
	var probe_shape := CollisionShape3D.new()
	var probe_box := BoxShape3D.new()
	probe_box.size = Vector3(1.1, 1.8, 1.1)
	probe_shape.shape = probe_box
	probe_shape.position = Vector3(0, 0.9, 0)
	_ladder_probe.add_child(probe_shape)
	add_child(_ladder_probe)

	head = Node3D.new()
	head.position = Vector3(0, STAND_EYE, -EYE_FORWARD)
	add_child(head)

	camera = Camera3D.new()
	camera.fov = GameState.fov_setting
	camera.near = 0.03
	head.add_child(camera)

	weapon = WeaponController.new()
	weapon.name = "Weapon"
	camera.add_child(weapon)
	# 先装默认三把，部署台确认后再用 equip_weapons() 覆盖成玩家选的枪。
	loadout_ids = WeaponDefs.default_loadout()
	weapon.setup_with(self, camera, loadout_ids)
	_build_view_fill()
	_mark_viewmodel(weapon)

	_build_body()
	# 手臂是 _build_body 里挂到武器下的，补完再标一次层，否则手臂还是吃不到补光。
	_mark_viewmodel(weapon)
	_build_blind_overlay()
	_build_downed_overlay()
	grenades = GameState.item_count("grenade")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _build_body() -> void:
	# 第一人称也能低头看到自己的身体和护甲；联机时直接复用这套模型。
	if body != null:
		body.queue_free()
	body = Node3D.new()
	body.name = "Body"
	add_child(body)
	move_child(body, 0)

	var uniform := StandardMaterial3D.new()
	# 低头能看到胸口，颜色压暗到接近战术背心，避免蹲下时一块亮色军绿占屏幕。
	uniform.albedo_color = Color(0.19, 0.20, 0.18)
	uniform.roughness = 0.85
	_body_uniform = uniform
	var gear := StandardMaterial3D.new()
	gear.albedo_color = Color(0.16, 0.17, 0.15)
	gear.roughness = 0.6

	var armor_mat := StandardMaterial3D.new()
	armor_mat.albedo_color = Color(0.22, 0.24, 0.22)
	armor_mat.metallic = 0.2
	armor_mat.roughness = 0.6

	# 身体不再用方块拼：换成和敌人一致的骨架 + soldier_body.glb 蒙皮，
	# 护甲/头盔/胸挂/背包由 PlayerVisual 按装备数据叠在骨挂点上。
	_build_player_visual()
	_build_first_person_arms(uniform)
	# 配装变化会走 _update_body_model → _build_body 重建手臂；新建网格默认在层 1，
	# 不在这里补标就会吃不到视角补光，还会被倍镜 SubViewport 拍进镜片。
	_mark_viewmodel(weapon)
	_build_shadow_proxy()
	_body_signature = _loadout_signature() + "|" + _look_signature()

	# 手持道具与部署物：两个纯逻辑节点，挂在玩家下面，界面层通过 player.equipment
	# / player.deployer 读状态，不直接碰它们的方法。
	equipment = EquipmentController.new()
	equipment.name = "EquipmentController"
	add_child(equipment)
	equipment.setup(self)
	deployer = DeployController.new()
	deployer.name = "DeployController"
	add_child(deployer)
	deployer.setup(self)

	# 手上拿着的东西：盾牌模型 + 观察窗裂纹。挂在相机下，只在举盾时显形。
	# 别的道具要接模型，只要在 GearHoldView.update_from() 里加分支。
	if camera != null:
		_gear_view = GearHoldView.new()
		_gear_view.name = "GearHoldView"
		camera.add_child(_gear_view)
	# 激光测距仪的画中画瞄准镜（只在按右键且手持测距仪时显示）。
	_ranger_scope = RangefinderScope.new()
	add_child(_ranger_scope)
	_ranger_scope.setup(self)


## 地面影子：第一人称网格开投影会让方块拼接的影子糊成一团，还会出现自阴影黑斑
## （玩家报的"影子显示错误"）。改成几个「只投影、不渲染」的方块拼出人形轮廓：
## 形状是干净的剪影，也不会和镜头前的身体网格互相自阴影。
func _build_shadow_proxy() -> void:
	_shadow_box(Vector3(0.0, 1.62, 0.0), Vector3(0.22, 0.24, 0.22))   # 头
	_shadow_box(Vector3(0.0, 1.20, 0.0), Vector3(0.44, 0.58, 0.26))   # 躯干
	_shadow_box(Vector3(-0.11, 0.48, 0.0), Vector3(0.17, 0.72, 0.18)) # 左腿
	_shadow_box(Vector3(0.11, 0.48, 0.0), Vector3(0.17, 0.72, 0.18))  # 右腿


func _shadow_box(pos: Vector3, size: Vector3) -> void:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.position = pos
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	body.add_child(mesh)


## 第一人称手部：挂在武器控制器下，跟着枪走。
## 手掌/手指/拇指 + 两骨手臂由 FPHands 统一生成；握点从枪模 Marker 读，
## 不为每把枪写姿势。换弹时同一只左手离开护木去弹匣井（见 _update_hands）。
func _build_first_person_arms(_uniform: StandardMaterial3D) -> void:
	# queue_free 是帧末才释放，_build_body 可能同帧调用两次；先立即摘旧再建新。
	if _body_arms != null and is_instance_valid(_body_arms):
		var old_parent := _body_arms.get_parent()
		if is_instance_valid(old_parent):
			old_parent.remove_child(_body_arms)
		_body_arms.free()
	_body_arms = FPHandsScript.new()
	_body_arms.name = "Arms"
	var arm_parent: Node3D = weapon if weapon != null else camera
	arm_parent.add_child(_body_arms)
	# 抵消 weapon 的腰射锚点：arms 局部坐标 ≈ 相机空间静止坐标，
	# 但整棵手臂仍随 weapon 的摆动/后坐/换弹一起动。
	if weapon != null and weapon.def != null:
		_body_arms.position = -weapon.def.hip_pos
	_hands = _body_arms as FPHandsScript
	_hands.setup()
	_update_hands(0.016)


## 每帧把两只手摆到枪的握点上；换弹时左手目标换成弹匣手。
## 所有坐标先换到 arms 局部：arms 与武器一起动，抵消后握点在手部空间是静止的。
func _update_hands(delta: float) -> void:
	if _hands == null or not is_instance_valid(_hands) or weapon == null \
			or not is_instance_valid(weapon):
		return
	var model: Node3D = null
	if weapon.index >= 0 and weapon.index < weapon.models.size():
		model = weapon.models[weapon.index]
	if model == null:
		return
	var rear: Node3D = model.find_child("GripRear", true, false) as Node3D
	var front: Node3D = model.find_child("GripFront", true, false) as Node3D
	if rear == null or front == null:
		return
	var arms_inv: Transform3D = _body_arms.global_transform.affine_inverse()
	var style := String(weapon.def.model_style)
	var right_pose: Transform3D = FPHandsScript.grip_pose(
			arms_inv * rear.global_transform, true, style)
	var left_pose: Transform3D = FPHandsScript.grip_pose(
			arms_inv * front.global_transform, false, style)
	var reloading := weapon.reloading and weapon.hand != null \
			and is_instance_valid(weapon.hand) and weapon.hand.visible
	var reload_pose := Transform3D.IDENTITY
	if reloading:
		# 武器控制器只负责弹匣几何与阶段位移，手由 FPHands 画同一只左手。
		reload_pose = arms_inv * weapon.hand.global_transform
	_hands.update(right_pose, left_pose, reload_pose, reloading, delta)


## 二维两骨 IK：给定脚相对髋的 (y,z)，解出髋角、膝相对角、脚掌补偿角。
## 腿长不够时先把目标收回到可达半径内，宁可少走一点也不让膝盖翻向后面。
static func _solve_leg(foot_y: float, foot_z: float, l1: float, l2: float) -> Vector3:
	var reach := l1 + l2
	var d := sqrt(foot_y * foot_y + foot_z * foot_z)
	if d < 0.02:
		d = 0.02
	if d > reach - 0.001:
		var k := (reach - 0.001) / d
		foot_y *= k
		foot_z *= k
		d = reach - 0.001
	var a := (l1 * l1 - l2 * l2 + d * d) / (2.0 * d)
	var h := sqrt(maxf(l1 * l1 - a * a, 0.0))
	var dy := foot_y / d
	var dz := foot_z / d
	# 垂直向下看时 perp.z = -1：膝盖朝前顶，蹲姿是「屈膝」而不是「反关节」。
	var ky := dy * a - dz * h
	var kz := dz * a + dy * h
	var thigh := atan2(-kz, -ky)
	var shin_abs := atan2(-(foot_z - kz), -(foot_y - ky))
	return Vector3(thigh, shin_abs - thigh, -shin_abs)


## 关节球：盖住两段胶囊在肘部的接缝，转身时不会看到两个半球互相穿。
func _joint(parent: Node3D, pos: Vector3, radius: float, mat: Material) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var sphere := SphereMesh.new()
	sphere.radius = radius
	sphere.height = radius * 2.0
	sphere.radial_segments = 8
	sphere.rings = 4
	mesh.mesh = sphere
	mesh.material_override = mat
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.position = pos
	parent.add_child(mesh)
	return mesh


## 闪光弹的全屏白幕。放在 CanvasLayer 100 而不是 HUD：HUD 是禁改文件，
## 玩家自己管理这层能保证致盲视觉随玩家状态（死亡、重生）一起走。
func _build_blind_overlay() -> void:
	_blind_layer = CanvasLayer.new()
	_blind_layer.layer = 100
	add_child(_blind_layer)

	_blind_rect = ColorRect.new()
	_blind_rect.color = Color(1, 1, 1, 0)
	# 白幕不能吃掉鼠标事件，否则暂停菜单/部署台会点不动。
	_blind_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_blind_rect.anchor_right = 1.0
	_blind_rect.anchor_bottom = 1.0
	_blind_rect.offset_left = 0.0
	_blind_rect.offset_top = 0.0
	_blind_rect.offset_right = 0.0
	_blind_rect.offset_bottom = 0.0
	_blind_layer.add_child(_blind_rect)


## 倒地时的全屏压暗。倒地不是黑暗，是视野收缩，所以只压到半透明，
## 越接近倒计时结束越黑（在 _update_downed 里推 alpha）。
func _build_downed_overlay() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 99
	add_child(layer)

	_downed_rect = ColorRect.new()
	_downed_rect.color = Color(0.02, 0.02, 0.03, 0.0)
	_downed_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_downed_rect.anchor_right = 1.0
	_downed_rect.anchor_bottom = 1.0
	_downed_rect.offset_left = 0.0
	_downed_rect.offset_top = 0.0
	_downed_rect.offset_right = 0.0
	_downed_rect.offset_bottom = 0.0
	layer.add_child(_downed_rect)


func _part(parent: Node3D, pos: Vector3, size: Vector3, mat: Material) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	mesh.position = pos
	# 第一人称网格一律不投影：它们离镜头只有几十厘米，方块拼接的影子会糊成一团、
	# 还会和镜头前的身体互相自阴影。地面影子交给 _build_shadow_proxy 的人形代理。
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mesh)
	return mesh


func _loadout_signature() -> String:
	var loadout := GameState.player_loadout
	# 分部位插板：部位有板还不够，叠了几块、还剩几块完好也要进签名，
	# 否则加板/打碎一块之后模型不会重建。
	var parts := ""
	for part in loadout.plate_slots():
		parts += "%s%d/%d," % [part, loadout.part_count(part), loadout.part_intact(part)]
	return "%d|%s|%s|%d|%s" % [
		loadout.armor_level,
		",".join(loadout.armor_parts),
		parts,
		loadout.helmet_level,
		",".join(loadout.helmet_parts),
	]


func _update_body_model(delta: float) -> void:
	# 暂停菜单里改了装备后，0.5 秒内重建身体模型。
	_body_timer -= delta
	if _body_timer > 0.0:
		return
	_body_timer = 0.5
	if _loadout_signature() + "|" + _look_signature() != _body_signature:
		_build_body()


## 第三人称身体：和敌人共享 rig + 蒙皮，所以蹲下、侧身、摆腿都由 HumanoidRig 算，
## 这里只把节点挂上去、把第一人称要藏的部分藏掉。
## 网格留在 layer 1：和原来的方块身体同一层，主相机看得见，倍镜 SubViewport
## 只拍 VIEWMODEL_LAYER_BIT(2)，不会把整具身体拍进镜片。
func _build_player_visual() -> void:
	if _pvis != null and is_instance_valid(_pvis):
		_pvis.queue_free()
	_pvis = PlayerVisualScript.new()
	_pvis.name = "PlayerVisual"
	body.add_child(_pvis)
	_pvis.build(_player_look())
	# 第一人称：上半身（手臂/枪/胸挂）隐藏，头骨缩到 2%，镜头不会钻进头里。
	_pvis.set_first_person(true)
	_pvis.set_layers(1)
	_pvis.set_cast_shadow(false)


## 联机下发的「外观包」。字段名与 RemotePlayer 共用一套，
## 缺字段的旧客户端在 PlayerVisual.normalize_cfg 里回退默认值。
func net_look() -> Dictionary:
	var loadout := GameState.player_loadout
	var backpack := ""
	# 玩家没有独立背包槽：重型胸挂带一个背包剪影，其它不带。
	if String(loadout.rig_id) == "rig_heavy":
		backpack = "backpack_small"
	return {
		"team": "blue",
		"faction": "player",
		"kind": "player",
		"body_color": PlayerVisualScript.PLAYER_BODY_COLOR,
		"gear_color": PlayerVisualScript.PLAYER_GEAR_COLOR,
		"armor_level": loadout.armor_level,
		"helmet_level": loadout.helmet_level,
		"armor_parts": loadout.armor_parts.duplicate(),
		"helmet_parts": loadout.helmet_parts.duplicate(),
		"rig_id": String(loadout.rig_id),
		"backpack": backpack,
	}


func _player_look() -> Dictionary:
	return net_look()


## 外观签名：装备颜色/部位变了才重建，15Hz 状态包不会触发重建。
func _look_signature() -> String:
	return PlayerVisualScript.cfg_key(net_look())


func _input(event: InputEvent) -> void:
	# 视角放在 _input 而不是 _unhandled_input：GUI 控件不会拦截这里的事件。
	if event is InputEventMouseMotion and _look_enabled():
		_look(event.relative)
	# 倒地自救同样放在 _input：_unhandled_input 之前还有焦点控件/GUI 阶段，
	# 只要还有控件持有焦点，F 就会被吃掉，倒地后按 F 毫无反应。
	# 小游戏开着时不要在这里消费 F，否则小游戏的判定收不到按键。
	if downed:
		if _defib_game == null and event.is_action_pressed("interact"):
			_try_self_revive()
			get_viewport().set_input_as_handled()


## 倍率 → 灵敏度系数。zoom < 4 的镜（1x 机瞄/红点、2x 棱镜）一律 1.0。
## 写成 static 是为了 dev/scope_sens_check.gd 能脱离场景直接断言这条曲线。
static func look_sens_scale(zoom: float) -> float:
	if zoom < SCOPE_SENS_MIN_ZOOM:
		return 1.0
	return 1.0 / sqrt(zoom)


## 当前实际生效的开镜倍率，腰射返回 1.0。
## 开镜过渡期（fov 还在插值）直接取目标镜的倍率，不等画面放大到位——
## 否则开镜那零点几秒里灵敏度会突然跳一档，甩枪手感是断的。
func aim_zoom_now() -> float:
	if weapon == null or weapon.def == null or not weapon.is_aiming():
		return 1.0
	# 变倍镜取当前档位，否则 9 倍和 3 倍用同一个灵敏度会明显不对。
	return weapon.effective_zoom()


func _look(rel: Vector2) -> void:
	# 只有 4x/8x 大镜子开镜会乘上 <1 的系数；add_recoil 那条路径不走这里，后坐力不变。
	var sens := MOUSE_SENS * GameState.mouse_sens_mult * look_sens_scale(aim_zoom_now())
	rotate_y(-rel.x * sens)
	# 只累计俯仰，实际应用在 _process 里叠加后坐力偏移。
	_pitch = clampf(_pitch - rel.y * sens, -1.45, 1.45)


## amount 是这一发的后坐强度，horizontal_scale 是枪械自己的水平甩动系数。
## 后坐直接写进实际视角：垂直抬高永久留在 _pitch 上，水平偏转写进身体朝向，
## 停火后不会自动回正，需要玩家自己把准星压回去。
## 蹲下时枪托抵肩更实，后坐按 crouch_amount 小幅压低；站姿恒等原样（smoke 断言 0.1 → 0.105）。
func add_recoil(amount: float, horizontal_scale := 0.12) -> void:
	amount *= lerpf(1.0, CROUCH_RECOIL_MULT, crouch_amount)
	_pitch = clampf(_pitch + amount * 1.05, -1.45, 1.45)
	var swing := float(RECOIL_SWING[_recoil_swing_index % RECOIL_SWING.size()])
	_recoil_swing_index += 1
	rotate_y(swing * amount * horizontal_scale)


## 一串连发打完（或切枪/换弹）后把摆动序列归零，下一次连发从同一个起点开始。
func reset_recoil_pattern() -> void:
	_recoil_swing_index = 0


func _look_enabled() -> bool:
	return Input.mouse_mode == Input.MOUSE_MODE_CAPTURED or DisplayServer.get_name() == "headless"


## 当前胶囊半径。蹲下只改 height 不改 radius，这里读的就是物理真正在用的那份形状。
func _capsule_radius() -> float:
	return _capsule.radius if _capsule != null else CAPSULE_RADIUS


## 贴墙探头时把头部横移限制在墙内侧，避免相机穿过墙面看到墙后。
## 上限取胶囊半径而不是某个固定米数：相机跑到胶囊横截面之外时，
## 墙角处就能直接看到墙后，"探头"会变成"穿墙偷看"。
func _clamp_lean_offset(offset: float) -> float:
	if absf(offset) < 0.001 or head == null:
		return 0.0
	var radius := _capsule_radius()
	var wish := minf(absf(offset), radius)
	var from := global_position + Vector3(0.0, head.position.y, 0.0)
	var side_sign := signf(offset)
	# 墙面余量按胶囊半径折算（0.4 → 6cm），近裁剪面 0.03 之外再留一点。
	var wall_margin := radius * 0.15
	# 射线比实际横移再多打一个余量：贴墙站（胶囊正好抵住墙）时命中点可能
	# 恰好落在射线末端，短打一点点就查不到墙，探头会直接穿出去。
	var target := from + global_transform.basis.x * side_sign * (wish + wall_margin)
	var query := PhysicsRayQueryParameters3D.create(from, target, 1)
	query.exclude = [get_rid()]
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return side_sign * wish
	var allowed := maxf(0.0, from.distance_to(hit.position) - wall_margin)
	return side_sign * minf(wish, allowed)


# ================================================================ 滑铲

## 每物理帧推进滑铲：自动结束 / 保持条件 / 起步判定。
## 起步条件：上一帧确实在冲刺（_sprinting）、按住 Shift、此刻按下蹲下、贴地、
## 有移动输入且当前水平速度达到阈值、冷却已结束。
## 保持条件：仍按住 Shift、仍有方向输入、仍在地面、没有倒地/包扎/举盾/爬梯。
func _update_slide(delta: float, direction: Vector3, input_dir: Vector2) -> void:
	var was_active: bool = _slide.active
	var still_active: bool = _slide.tick(delta)
	if was_active and not still_active:
		# tick 里因减速到阈值以下或超时自动结束：本帧按普通移动走。
		_finish_slide()
		return
	if _slide.active:
		if not _slide_wants_keep(input_dir):
			_slide.stop()
			_finish_slide()
		return
	if not was_active and _sprinting and Input.is_action_just_pressed("crouch"):
		# 冲刺意图是上一帧的结论：起步当帧 is_crouched() 还没变成 true，不能用本帧重算。
		var flat_speed := Vector2(velocity.x, velocity.z).length()
		if Input.is_action_pressed("sprint") and input_dir != Vector2.ZERO \
				and _slide.can_start(flat_speed, is_on_floor(), true) \
				and _slide.start(direction, flat_speed):
			drain_stamina(STAMINA_SLIDE_COST)
			# 起步蹭地声：复用当前脚下材质，压低音高当“滑”的摩擦声。
			Sfx.play_step_at(_step_material(), global_position, -4.0, 0.78)


## 滑铲保持条件：松 Shift、松方向、离地、倒地、包扎、举盾、爬梯都会自然结束。
func _slide_wants_keep(input_dir: Vector2) -> bool:
	if downed or healing or _climbing:
		return false
	if not Input.is_action_pressed("sprint") or input_dir == Vector2.ZERO:
		return false
	if not is_on_floor():
		return false
	if equipment != null and equipment.shield_up:
		return false
	return true


## 滑铲结束收尾：本帧不再按冲刺记（下一帧由实际按键重新判定）。
func _finish_slide() -> void:
	_sprinting = false


# ================================================================ 站姿 / 蹲姿

## 每物理帧先定姿态：胶囊尺寸、眼高、腿折叠、移速档位全部由 crouch_amount 驱动。
## 蹲/起本身不 new 形状，只改同一个 CapsuleShape3D 的 height 和它的节点偏移。
func _update_stance(delta: float) -> void:
	# 滑铲期间强制保持蹲姿（胶囊/相机同步平滑压低）；结束后由下面的头顶探测决定能不能站起。
	var want_crouch: bool = Input.is_action_pressed("crouch") or _slide.active
	crouch_blocked = false
	if not want_crouch and crouch_amount > 0.001 and not _headroom_clear():
		# 头顶站不下：松开按键也保持蹲姿。相机一起留在低位，
		# 否则镜头会先把眼睛顶进天花板，再被物理推回来。
		want_crouch = true
		crouch_blocked = true
	crouch_amount = move_toward(
		crouch_amount, 1.0 if want_crouch else 0.0, delta / CROUCH_TIME)
	_apply_capsule_height(lerpf(STAND_HEIGHT, CROUCH_HEIGHT, crouch_amount))
	# 倒地时眼高由 _update_downed_pose 独占：这里再写会把镜头拉回 1.6 米，
	# 玩家看到的就是"人趴着、视角却还站着"。
	if head != null and not downed:
		head.position.y = lerpf(STAND_EYE, CROUCH_EYE, _stance_smooth())


## 只有身高真的变了才写回形状，站立/行走时不触发物理体重建。
## 形状位置始终取 height/2，脚底（胶囊底端）永远在 y=0，蹲下不会陷进地面。
func _apply_capsule_height(height: float) -> void:
	if _capsule == null or _capsule_shape == null:
		return
	if absf(_capsule.height - height) < 0.0005:
		return
	_capsule.height = height
	_capsule_shape.position.y = height * 0.5


## 0..1 的姿态曲线（两端导数为 0，蹲/起不会突然一顿）：
## 视觉用平滑值，胶囊用原始 crouch_amount，保证 1.2m 能精确到位。
func _stance_smooth() -> float:
	return crouch_amount * crouch_amount * (3.0 - 2.0 * crouch_amount)


## 实际是否算蹲着：起身被顶住时按键松开了也还是蹲姿，移速和冲刺都按这个判。
## 噪音半径：蹲着几乎无声、走路小声、冲刺大声。开枪时由开火逻辑临时抬高。
func _update_noise() -> void:
	var moving := Vector2(velocity.x, velocity.z).length()
	if moving < 0.7:
		noise_radius = 0.0
	elif is_crouched():
		noise_radius = 3.0
	elif moving > 5.0:
		noise_radius = 20.0
	else:
		noise_radius = 9.0


func is_crouched() -> bool:
	return crouch_amount > 0.5


## 联机蹲姿契约：0=站立 / 1=全蹲，直接用控制器值，别再从眼高反推。
func get_crouch_amount() -> float:
	return clampf(crouch_amount, 0.0, 1.0)


## 本帧是否在冲刺（= 上一物理帧算出的结论）。
## 武器层的收枪姿态与禁射判据都读这个，不要再按速度反推。
func is_sprinting() -> bool:
	return _sprinting


## 当前是否处于滑铲中（起步爆发 + 摩擦减速阶段）。
func is_sliding() -> bool:
	return _slide.active


## 滑铲冷却剩余秒数（0 = 可以再次触发）。
func slide_cooldown_left() -> float:
	return _slide.cooldown


## 当前侧身程度 0..1（abs(_lean)），移速与晃动判据共用。
func lean_ratio() -> float:
	return absf(_lean)


## 头顶到站立高度的空间是否够站起来。
## 探测体按站立胶囊尺寸、上下各收 HEADROOM_INSET，贴地时不会把地板当成障碍。
## 只查 layer 1（世界几何）：敌人/拾取物站在头顶不算天花板。
func _headroom_clear() -> bool:
	if _headroom_query == null or _headroom_probe == null:
		return true
	_headroom_query.transform = Transform3D(
		Basis(), global_position + Vector3(0.0, STAND_HEIGHT * 0.5, 0.0))
	var hits := get_world_3d().direct_space_state.intersect_shape(_headroom_query, 1)
	return hits.is_empty()


## 部署台调用：按 [大枪 1, 大枪 2, 手枪] 的顺序重建武器，对应数字键 1/2/3。
func equip_weapons(weapon_ids: Array[String]) -> void:
	if weapon == null:
		return
	loadout_ids.clear()
	for weapon_id: String in weapon_ids:
		loadout_ids.append(weapon_id)
	weapon.setup_with(self, camera, weapon_ids)
	refresh_first_person_arms()


## 换枪/换镜后重建手部锚点，并补标视角渲染层。
## 必须在 _build_first_person_arms 之后再 _mark_viewmodel：新建的网格默认在层 1，
## 先标后建会让手臂吃不到视角补光，还会被倍镜 SubViewport 拍进镜片里。
func refresh_first_person_arms() -> void:
	if weapon == null or _body_uniform == null:
		return
	_build_first_person_arms(_body_uniform)
	_mark_viewmodel(weapon)


## 第一人称补光：真实世界里枪身在阴影里靠天光和墙面反弹也能看出形体，
## 但纯实时光照下背光时整把枪会黑成剪影。这盏小范围灯只照 viewmodel 层（第 2 层），
## 不影响世界物体，也不投影——纯粹是把枪的棱线和高光提出来，读得清拿了什么枪。
const VIEWMODEL_LAYER_BIT := 2
## 第一人称手的独立渲染层（bit 3）：不吃枪的贴脸补光，只吃自己的弱补光。
const HAND_LAYER_BIT := 4
var _view_fill: OmniLight3D


func _build_view_fill() -> void:
	_view_fill = OmniLight3D.new()
	_view_fill.name = "ViewmodelFill"
	_view_fill.light_color = Color(0.88, 0.90, 0.94)
	# 视模型补光只负责把背光面从纯黑里拉回来。原来的灯挂在相机前 0.22 米，
	# 开镜时几乎贴着镜筒端面，衰减一乘就把金属环打成一条白边（瞄具四周那圈"白框"）。
	# 把灯推到枪身中段前方、压掉高光：近处的目镜环不再过曝，枪身照度反而更均匀。
	_view_fill.light_energy = 0.62
	_view_fill.omni_range = 2.2
	_view_fill.omni_attenuation = 1.8
	_view_fill.light_specular = 0.2
	_view_fill.shadow_enabled = false
	_view_fill.light_cull_mask = VIEWMODEL_LAYER_BIT
	_view_fill.position = Vector3(0.30, 0.16, -0.55)
	camera.add_child(_view_fill)


## 把枪放第 2 层吃贴脸补光；手留在默认层，用材质自发光保证逆光下也看得清。
## 手不能跟枪同层：ViewmodelFill 离枪只有 10cm，手在那一层会被打成石膏白。
## 也不给手单独加灯 —— 换枪时改 light_cull_mask 会触发引擎的
## "indexing did not unpair geometries from light" 告警，自发光没有这个问题。
func _mark_viewmodel(root: Node) -> void:
	if root == null:
		return
	for node in root.find_children("*", "MeshInstance3D", true, false):
		var mesh := node as MeshInstance3D
		if mesh == null:
			continue
		var in_hands := false
		var cursor: Node = mesh
		while cursor != null:
			if cursor == _hands:
				in_hands = true
				break
			cursor = cursor.get_parent()
		mesh.layers = 1 if in_hands else VIEWMODEL_LAYER_BIT


## 当前武器列表对应的槽位键。部署时选"无"会压缩槽位键，拾取时在这里补齐，
## 不然后加的大枪会落到下标 2 被背包当成手枪位。
func _loadout_slot_keys() -> Array[String]:
	var keys: Array[String] = []
	var large_count := 0
	for i in loadout_ids.size():
		if i < GameState.deployed_slot_keys.size():
			var key: String = String(GameState.deployed_slot_keys[i])
			keys.append(key)
			if key != "sidearm":
				large_count += 1
			continue
		var d := WeaponDefs.by_id(loadout_ids[i])
		if d != null and d.slot == "sidearm":
			keys.append("sidearm")
		else:
			keys.append("large1" if large_count == 0 else "large2")
			large_count += 1
	return keys


## 捡枪：大枪放进主武器位（最多两把），手枪只进手枪位；
## 槽位已满时替换当前手持的那把。保留其余枪的弹匣状态。
func pick_up_weapon(weapon_id: String) -> bool:
	var picked_def := WeaponDefs.by_id(weapon_id)
	if weapon == null or picked_def == null:
		return false
	if loadout_ids.has(weapon_id):
		return false
	var old_state: Dictionary = weapon.magazine_state()
	var old_by_id := {}
	for raw_key in old_state.keys():
		var entry: Dictionary = old_state[raw_key]
		var wid := String(entry.get("weapon_id", ""))
		if not old_by_id.has(wid):
			old_by_id[wid] = []
		(old_by_id[wid] as Array).append(entry)
	var new_ids: Array[String] = loadout_ids.duplicate()
	var new_keys := _loadout_slot_keys()
	var target_index := -1
	# 被换下来的那把要掉回地上，不能凭空消失。
	var replaced_id := ""
	if picked_def.slot == "sidearm":
		target_index = new_keys.find("sidearm")
		if target_index < 0:
			if new_ids.size() < 3:
				target_index = new_ids.size()
				new_ids.append(weapon_id)
				new_keys.append("sidearm")
			else:
				target_index = clampi(weapon.index, 0, 2)
				replaced_id = new_ids[target_index]
				new_ids[target_index] = weapon_id
				new_keys[target_index] = "sidearm"
		else:
			replaced_id = new_ids[target_index]
			new_ids[target_index] = weapon_id
	else:
		# 大枪只进 large1 / large2，不能落到第 3 位的 sidearm 槽。
		var free_key := ""
		if not new_keys.has("large1"):
			free_key = "large1"
		elif not new_keys.has("large2"):
			free_key = "large2"
		if free_key != "" and new_ids.size() < 3:
			# 插在手枪之前，保持 [主武器..., 手枪] 的顺序。
			var side_pos := new_keys.find("sidearm")
			target_index = side_pos if side_pos >= 0 else new_ids.size()
			new_ids.insert(target_index, weapon_id)
			new_keys.insert(target_index, free_key)
		else:
			# 两个主武器位都满了：只替换当前手持的那把大枪。
			# 手里拿着手枪时不能把大枪塞进手枪位，也不能悄悄顶掉某个没拿在手里的
			# 主武器位（原先会回退去换 large2 或 large1，玩家会莫名其妙少一把枪），
			# 直接拒绝拾取，箱子留在原地等玩家先丢枪。
			var cur := clampi(weapon.index, 0, new_ids.size() - 1)
			if cur >= new_keys.size() or new_keys[cur] == "sidearm":
				return false
			target_index = cur
			replaced_id = new_ids[target_index]
			new_ids[target_index] = weapon_id
	if target_index < 0 or target_index >= new_ids.size():
		return false
	# 先同步槽位键再重建武器：弹匣/备弹按槽位读出正确的配装。
	GameState.deployed_weapon_ids = new_ids.duplicate()
	GameState.deployed_slot_keys = new_keys
	equip_weapons(new_ids)
	var restored := {}
	for i in loadout_ids.size():
		var wid := loadout_ids[i]
		var bucket: Array = old_by_id.get(wid, [])
		if bucket.is_empty():
			continue
		restored[str(i)] = bucket.pop_front()
	weapon.apply_magazine_state(restored)
	weapon.switch_to(clampi(target_index, 0, loadout_ids.size() - 1))
	# 生涯：出击配装之外捡来的枪登记在案，撤离时自动折现，不能白拿成永久资产。
	GameState.career_note_weapon(weapon_id)
	# 缴获限定的特殊武器捡到手就永久登记，下次部署才带得出来。
	GameState.grant_special_weapon(weapon_id)
	# 换下来的枪放回地上：满槽捡枪只是"换手"，旧枪还在场里，还能捡回来。
	if replaced_id != "":
		_spawn_dropped_weapon(replaced_id)
	return true


## 把被替换下来的枪丢在玩家脚边（1.5 米前方贴地），沿用背包丢枪的掉落物写法。
func _spawn_dropped_weapon(weapon_id: String) -> void:
	var def: WeaponDef = WeaponDefs.by_id(weapon_id)
	var world := get_parent()
	if def == null or world == null:
		return
	var forward := -global_transform.basis.z
	forward.y = 0.0
	if forward.length() < 0.01:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var drop_pos := global_position + forward * 1.5
	var space := get_world_3d().direct_space_state
	if space != null:
		var query := PhysicsRayQueryParameters3D.create(
			drop_pos + Vector3.UP * 3.0, drop_pos + Vector3.DOWN * 6.0, 1)
		query.exclude = [get_rid()]
		var hit := space.intersect_ray(query)
		if not hit.is_empty():
			drop_pos = hit.position + Vector3.UP * 0.02
		else:
			drop_pos.y = global_position.y + 0.02
	var drop := DroppedItem.new()
	drop.setup(weapon_id, def.display_name, 1)
	world.add_child(drop)
	drop.global_position = drop_pos


## 丢出一把随身武器，返回被丢的 id；只剩一把时拒绝，避免玩家空手。
## 重建武器列表会重置弹匣，所以先按 id 保存旧状态，再按新下标还原。
func drop_weapon(index: int) -> String:
	if weapon == null or index < 0 or index >= loadout_ids.size():
		return ""
	if loadout_ids.size() <= 1:
		return ""
	var old_state: Dictionary = weapon.magazine_state()
	var old_by_id: Dictionary = {}
	for raw_key in old_state.keys():
		var entry: Dictionary = old_state[raw_key]
		var wid := String(entry.get("weapon_id", ""))
		if not old_by_id.has(wid):
			old_by_id[wid] = []
		(old_by_id[wid] as Array).append(entry)

	var dropped_id: String = loadout_ids[index]
	var new_ids: Array[String] = loadout_ids.duplicate()
	new_ids.remove_at(index)
	equip_weapons(new_ids)

	var restored: Dictionary = {}
	for i in loadout_ids.size():
		var wid := loadout_ids[i]
		var bucket: Array = old_by_id.get(wid, [])
		if bucket.is_empty():
			continue
		restored[str(i)] = bucket.pop_front()
	weapon.apply_magazine_state(restored)
	weapon.weapon_changed.emit(weapon.def)
	weapon.ammo_changed.emit()
	return dropped_id


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.echo:
		return
	# 倒地时 F 只做一件事：尝试用起搏器自救。其它交互全部屏蔽。
	# F 的实际处理在 _input 里（GUI 阶段会吃掉未处理的按键），这里只负责屏蔽其余输入。
	if downed:
		return
	# 动作判定放在事件类型之外：暂停菜单允许把 B/F/L 重绑到鼠标键。
	if not weapons_locked and event.is_action_pressed("fire_mode"):
		weapon.toggle_fire_mode()
		return
	if event.is_action_pressed("interact"):
		# 道具使用统一走左键（2026-12 要求）。
		if _try_pick_up():
			get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("equip_gear"):
		_cycle_equipment()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("build_mode"):
		if deployer != null:
			deployer.toggle_build_mode()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("deploy_place"):
		# Z 在携带的几种部署物之间轮换；真正放下是左键读条。
		if deployer != null:
			deployer.cycle_selection()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("toggle_light") and _look_enabled():
		# L 循环 手电 → 激光 → 全开 → 全关；每把枪单独记忆。
		weapon.toggle_light()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventKey and event.pressed:
		var key: int = event.physical_keycode
		if key >= KEY_1 and key <= KEY_3:
			# 切枪时先把手里的道具放下，避免举盾/持钳状态跟枪械叠在一起。
			if equipment != null and equipment.is_holding():
				equipment.unequip()
			weapon.switch_to(key - KEY_1)
		elif key == KEY_4:
			_toggle_equipment()
			get_viewport().set_input_as_handled()
			return
	elif event is InputEventMouseButton and event.pressed:
		# 滚轮不再切枪：只在开镜、且瞄具可翻倍/翻档时改倍率，其余情况滚轮什么都不做。
		var gear_holds_now := equipment != null and equipment.is_holding()
		if weapon != null and weapon.is_zoomable() and Input.is_action_pressed("aim") 				and not gear_holds_now:
			if event.button_index == MOUSE_BUTTON_WHEEL_UP:
				if weapon.adjust_zoom(1):
					get_viewport().set_input_as_handled()
			elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				if weapon.adjust_zoom(-1):
					get_viewport().set_input_as_handled()


## 数字键 4：在武器与手持道具之间切换（再按一次收起来）。
func _toggle_equipment() -> void:
	if equipment == null:
		return
	if equipment.is_holding():
		equipment.unequip()
		return
	var ids := equipment.owned_ids()
	if ids.is_empty():
		return
	equipment.equip(String(ids[0]))


## Y 循环手持道具：空手 → 已拥有的第一件 → … → 空手。
## 断线钳/测距仪的按键统一走 F（interact），这里只负责换手。
func _cycle_equipment() -> void:
	if equipment == null:
		return
	var ids := equipment.owned_ids()
	if ids.is_empty():
		equipment.unequip()
		return
	if equipment.current_id == "":
		equipment.equip(String(ids[0]))
		return
	var index := ids.find(equipment.current_id)
	if index < 0 or index + 1 >= ids.size():
		equipment.unequip()
	else:
		equipment.equip(String(ids[index + 1]))


## HUD/武器层共用的"双手被占"判断：举盾或手持断线钳/测距仪、或建造模式时为真。
func _gear_blocks_weapon() -> bool:
	if deployer != null and deployer.build_mode:
		return true
	return equipment != null and equipment.blocks_fire()


## 找 PICKUP_RANGE 内最近的丢弃物并拾取。空 id 的占位物不参与，避免挡住旁边的真物品。
func _try_pick_up() -> bool:
	var nearest: DroppedItem = null
	var best := PICKUP_RANGE
	for node in get_tree().get_nodes_in_group("dropped_item"):
		var dropped := node as DroppedItem
		if dropped == null or dropped.item_id == "" or dropped.is_queued_for_deletion():
			continue
		var dist := global_position.distance_to(dropped.global_position)
		if dist <= best:
			best = dist
			nearest = dropped
	if nearest == null:
		return false
	var picked := nearest.pick_up()
	if picked:
		GamepadSupport.pulse("pickup")
	return picked


# ================================================================ 模式

## 当前是否硬核模式。默认关闭，由调试控制台 hardcore 指令切换。
func is_hardcore() -> bool:
	return GameState.hardcore_mode


## 切到普通模式时清掉所有硬核伤情与状态；切回硬核时从干净状态开始。
func apply_hardcore_mode(on := GameState.hardcore_mode) -> void:
	if not on:
		bleeding = false
		bleed_tier = 0
		bleed_zone = ""
		bleed_rate = 1.0
		_heartbeat_timer = 0.0
		_heartbeat_phase = 0.0
		pain = 0.0
		pain_block = 0.0
		fracture = false
		fracture_zone = ""
		_leg_damage_total = 0.0
		splint_debuff = 0.0
		limb_lock = 0.0
		limb_arm = LIMB_MAX
		limb_leg = LIMB_MAX
		_reset_parts()
		_morphine_od = 0.0
		_morphine_beat = 0.0
		_morphine_hits.clear()
		_side_bp = 0.0
		_side_bpm = 0.0
		_side_bleed = 0.0
		_side_bp_left = 0.0
		_side_bpm_left = 0.0
		_side_bleed_left = 0.0
		if downed and is_alive():
			_leave_downed(maxf(1.0, blood / BLOOD_PER_DAMAGE))
	stamina = stamina_cap() if not on else minf(stamina, stamina_cap())


func _physics_process(delta: float) -> void:
	if not is_alive():
		velocity = Vector3.ZERO
		_sprinting = false
		_slide.reset()
		return

	# 落地判定要用移动前的贴地状态：跳跃当帧不算落地。
	var was_on_floor := is_on_floor()
	_stamina_delay = maxf(0.0, _stamina_delay - delta)
	_update_wounds(delta)
	var input_dir := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var direction := (transform.basis * Vector3(input_dir.x, 0, input_dir.y)).normalized()
	# 滑铲先于姿态判定：起步帧立刻进入蹲姿压低胶囊/相机，结束帧交给 _update_stance 做头顶探测。
	_update_slide(delta, direction, input_dir)
	# 姿态先算：胶囊高度/眼高/蹲姿判定都在这帧移速之前定下来。
	_update_stance(delta)
	_update_noise()

	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	elif Input.is_action_just_pressed("jump"):
		# 滑铲中起跳：取消滑铲（进入冷却），按正常跳跃离地。
		if _slide.active:
			_slide.stop()
		velocity.y = JUMP_VELOCITY
		drain_stamina(STAMINA_JUMP_COST)
		GamepadSupport.pulse("jump")

	# 走路不耗体力；冲刺消耗，体力归零或包扎时只能走路。
	# 用 is_crouched() 而不是按键：头顶顶住时按键松了人也还是蹲着，不能趁机冲刺。
	# 滑铲期间沿用冲刺的收枪/禁射/体力消耗；蹲姿的冲刺禁令不挡滑铲自身。
	var sprinting: bool = _slide.active or (Input.is_action_pressed("sprint") \
			and not is_crouched() \
			and stamina > 0.0 and not healing and not sprint_blocked())
	# 本帧结论同时给武器层用：武器只在真冲刺时收枪、禁射。
	_sprinting = sprinting

	var speed := WALK_SPEED
	if sprinting:
		speed = SPRINT_SPEED
	elif is_crouched():
		speed = CROUCH_SPEED
	# 侧身把重心探出支撑面：移速 ×0.8，蹲着侧身就是两层叠着来。
	if lean_ratio() > 0.35:
		speed *= LEAN_SPEED_MULT
	# 体力见底时步子发沉：走路和蹲行都降速；冲刺已经在消耗，不再叠这一层。
	# 阈值按上限的两成取（负重压低上限后不会因为固定 30 而提前发沉）。
	if not sprinting and stamina < maxf(10.0, stamina_cap() * LOW_STAMINA_RATIO):
		speed *= LOW_STAMINA_WALK_MULT
	# 蓄力投掷时一只手握着雷，移动速度压到 70%。
	if throwing:
		speed *= THROW_MOVE_MULT
	# 骨折的腿撑不住体重，所有移动方式统一降速。
	if fracture:
		speed *= 0.55
	# 腿伤掉到一半就开始腿软，归零更明显；夹板固定后的 7 秒也还没缓过来。
	speed *= limb_speed_mult()
	# 举盾时整条手臂都挂在盾后，走不快也冲不起来（冲刺在 _update_stance 里被禁）。
	if equipment != null and equipment.shield_up:
		speed *= float(GearDefs.def("ballistic_shield").get("move_mult", 0.62))
	# 防弹插板越重跑得越慢：走路用较缓的系数，冲刺掉得更明显。
	# 硬核模式下才吃负重和搬运减速；普通模式轻装/重装都按基础速度走。
	if is_hardcore():
		speed *= GameState.player_loadout.sprint_penalty() if sprinting \
			else GameState.player_loadout.armor_penalty()
		# 任务道具也吃负重：情报箱 8kg 拿在手里就该跑不动，不能"自己跟着走"。
		speed *= GameState.mission_carry_speed_mult()
	# 肾上腺素只给一点速度，不改变蹲/冲刺的档位关系。
	if adrenaline > 0.0:
		speed *= ADRENALINE_SPEED_MULT
	# 包扎时双手离开武器，只能小步挪动；具体倍率由正在用的药决定。
	if healing:
		speed *= _healing_move_mult
	# 任务目标交互：手在操作设备/拷贝资料，同样只能挪动。
	if mission_interacting:
		speed *= MISSION_INTERACT_MOVE_MULT
	# 多带的支援标记弹压在胸挂里：每多一枚移速 -4%（见 GameState）。
	if is_hardcore():
		speed *= GameState.support_carry_speed_mult()
		speed *= GameState.medical_load_mult()
	# 换弹时一只手在压弹，移动明显放慢（换弹不能当免费的无敌跑动）。
	if weapon != null and weapon.reloading:
		speed *= 0.7
	# 局内换镜时双手都在镜座上，只能小步挪动。
	if weapon != null and weapon.is_swapping_optic():
		speed *= 0.55
	# 调试面板的移动速度倍率；正式游戏恒为 1.0。
	speed *= GameState.test_speed_mult
	# 按住开空投箱时只能挪动：箱子每帧写这个值，用完立刻复位，
	# 所以离开箱子后不需要谁再清它。
	speed *= crate_speed_mult
	crate_speed_mult = 1.0
	# 倒地后只能匍匐，移速压到三成半。
	if downed:
		# 倒地基本只能原地挪，1/10 速度。
		speed *= 0.1

	if _slide.active:
		# 滑铲：方向锁在起步瞬间，水平速度完全由滑铲状态机接管（爆发 + 摩擦减速）。
		velocity.x = _slide.dir.x * _slide.speed
		velocity.z = _slide.dir.z * _slide.speed
	elif direction != Vector3.ZERO:
		velocity.x = move_toward(velocity.x, direction.x * speed, speed * 8.0 * delta)
		velocity.z = move_toward(velocity.z, direction.z * speed, speed * 8.0 * delta)
	else:
		velocity.x = move_toward(velocity.x, 0.0, speed * 10.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, speed * 10.0 * delta)

	_update_ladder(delta)

	# 低台阶直接抬上去：路缘、人行道这种高度不应该逼玩家按空格。
	if is_on_floor() and direction != Vector3.ZERO:
		_try_step_up(direction)

	move_and_slide()
	_accumulate_walk_distance(delta)

	_update_fall_damage(was_on_floor)
	_update_stamina(delta, sprinting)

	_update_footsteps(delta)


## 每日任务的"行进距离"。每满 10 米报一次，避免每帧都去碰存档。
func _accumulate_walk_distance(delta: float) -> void:
	var flat := Vector2(velocity.x, velocity.z).length()
	if flat < 0.5:
		return
	_walk_distance_pending += flat * delta
	if _walk_distance_pending < 10.0:
		return
	var step := int(_walk_distance_pending / 10.0) * 10
	_walk_distance_pending -= float(step)
	GameState.daily.report("distance", step, GameState._daily_ctx())


## 自动登步：低处有障碍、抬高 STEP_HEIGHT 后前方畅通，就把身体抬上去。
## 0.7 米沙袋/车体会被高处探针挡住，不会被当成台阶爬过去。
func _try_step_up(direction: Vector3) -> void:
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length() < 0.1:
		return
	flat = flat.normalized()
	var low_from := global_position + Vector3(0.0, 0.12, 0.0)
	var low_query := PhysicsRayQueryParameters3D.create(
		low_from, low_from + flat * STEP_PROBE, 1)
	low_query.exclude = [get_rid()]
	var low_hit := get_world_3d().direct_space_state.intersect_ray(low_query)
	if low_hit.is_empty():
		return
	var high_from := low_from + Vector3(0.0, STEP_HEIGHT, 0.0)
	var high_query := PhysicsRayQueryParameters3D.create(
		high_from, high_from + flat * STEP_PROBE, 1)
	high_query.exclude = [get_rid()]
	if not get_world_3d().direct_space_state.intersect_ray(high_query).is_empty():
		return
	global_position.y += STEP_HEIGHT


## 梯子攀爬：靠近梯子 Area3D 后按 W/空格向上、S 向下；到顶自动向屋顶内侧翻上去。
func _update_ladder(delta: float) -> void:
	_ladder_cooldown = maxf(0.0, _ladder_cooldown - delta)
	if _climbing:
		if _ladder == null or not is_instance_valid(_ladder):
			_climbing = false
			return
		var top_y: float = float(_ladder.get_meta("top_y", 0.0))
		var bottom_y: float = float(_ladder.get_meta("bottom_y", 0.0))
		var up := Input.is_action_pressed("move_forward") or Input.is_action_pressed("jump")
		var down := Input.is_action_pressed("move_back")
		velocity.y = LADDER_CLIMB_SPEED if up else (-LADDER_CLIMB_SPEED if down else 0.0)
		# 吸附到梯子中线：玩家贴墙爬时胶囊不会被门楣/窗台顶住。
		var lane := _ladder.global_position
		velocity.x = clampf((lane.x - global_position.x) * 6.0, -4.0, 4.0)
		velocity.z = clampf((lane.z - global_position.z) * 6.0, -4.0, 4.0)
		if global_position.y >= top_y - 0.03:
			_exit_ladder(true)
		elif global_position.y <= bottom_y and not up:
			_exit_ladder(false)
		return
	if _ladder_cooldown > 0.0:
		return
	var ladder := _ladder_nearby()
	if ladder == null:
		return
	var top_limit: float = float(ladder.get_meta("top_y", 0.0))
	var bottom_limit: float = float(ladder.get_meta("bottom_y", 0.0))
	var want_up := (Input.is_action_pressed("move_forward")
		or Input.is_action_just_pressed("jump")) and global_position.y < top_limit - 0.2
	var want_down := Input.is_action_pressed("move_back") \
		and global_position.y > bottom_limit + 1.0
	if not want_up and not want_down:
		return
	_climbing = true
	_ladder = ladder
	velocity.y = LADDER_CLIMB_SPEED if want_up else -LADDER_CLIMB_SPEED


func _exit_ladder(at_top: bool) -> void:
	var ladder := _ladder
	_climbing = false
	_ladder = null
	_ladder_cooldown = 0.45
	if at_top and ladder != null and is_instance_valid(ladder):
		# 梯子挂在墙外，光给速度会来不及横移就摔下去；
		# 直接把人挪进女儿墙缺口内侧，再由重力落到屋面。
		var inward: Vector3 = ladder.get_meta("roof_dir", Vector3.ZERO)
		var flat := Vector3(inward.x, 0.0, inward.z).normalized()
		global_position += flat * 1.1
		velocity = flat * 2.0 + Vector3.UP * 0.5
	else:
		velocity.y = 0.0


func _ladder_nearby() -> Area3D:
	if _ladder_probe == null:
		return null
	for area in _ladder_probe.get_overlapping_areas():
		if area.is_in_group("ladder"):
			return area as Area3D
	return null


func _update_footsteps(delta: float) -> void:
	var flat_speed := Vector2(velocity.x, velocity.z).length()
	# 滑铲期间不播跑步脚步（起步时已播过一声蹭地），结束后按正常步频恢复。
	if flat_speed > 1.5 and is_on_floor() and not _slide.active:
		_step_timer -= delta * (flat_speed / WALK_SPEED)
		if _step_timer <= 0.0:
			_step_timer = 0.42 if flat_speed < WALK_SPEED else 0.3
			# 腿伤后每走一步都磨到伤处：一步涨一次疼痛，疼痛本身按 3/秒衰减。
			var leg_hurt := leg_severity()
			if leg_hurt > 0.0 and pain_block <= 0.0:
				pain = minf(100.0, pain + LEG_STEP_PAIN * leg_hurt)
			# 3D 播放：脚步要有方向感，敌我都是。
			# 材质跟着 AudioDirector 判定的空间走（街面=靴底、室内=布料、厂房=金属）。
			var step_mat := _step_material()
			if fracture:
				# 骨折时脚步更沉：音高压低、音量抬高，走路一听就知道腿有问题。
				Sfx.play_step_at(step_mat, global_position, -1.0, 0.75)
			else:
				Sfx.play_step_at(step_mat, global_position, -3.0, randf_range(0.88, 1.12))
	else:
		_step_timer = 0.0


## 脚下材质：读 AudioDirector 当前判定的空间；没有导演节点时退回靴底。
func _step_material() -> String:
	var director := get_tree().get_first_node_in_group("audio_director")
	if director == null or not director.has_method("current_space"):
		return "boot"
	match String(director.call("current_space")):
		"indoor":
			return "cloth"
		"factory":
			return "metal"
	return "boot"


func _process(delta: float) -> void:
	if not is_alive():
		return

	_grenade_cooldown = maxf(0.0, _grenade_cooldown - delta)
	_fx_time += delta
	_update_healing(delta)
	_update_adrenaline(delta)
	_update_splint_debuff(delta)
	_update_limb_lock(delta)
	_update_pain_block(delta)
	if is_hardcore():
		_update_morphine(delta)
	_update_vitals(delta)
	_update_blind(delta)
	# HUD 的"手雷 N [G]"只读 player.grenades，实际数量以库存为准。
	grenades = GameState.item_count("grenade")
	# 投掷输入先于开火处理：按住 G 的当帧就要置 throwing=true，
	# 后面的开火分支才会被拦住。
	_update_throw(delta)
	_update_weapon_input()

	var sway := _camera_sway()
	# 后坐已经直接写进 _pitch，不再叠加会衰减的临时偏移，所以准星不会自动回正。
	head.rotation.x = _pitch
	camera.rotation.x = sway.y
	camera.rotation.y = sway.x

	# 骨折走路时相机跟着步伐上下颠，停下后缓慢回正。
	var flat_speed := Vector2(velocity.x, velocity.z).length()
	if fracture and is_on_floor() and flat_speed > 0.5:
		_walk_phase += delta * flat_speed * 2.2
		camera.position.y = sin(_walk_phase) * 0.015
	else:
		camera.position.y = lerpf(camera.position.y, 0.0, delta * 8.0)

	# Q/E 探头：横移头部、相机侧倾，身体跟着整体往侧面倒。
	# 16 倍速插值保证跟手；横移上限由 _clamp_lean_offset 用胶囊半径和墙面一起裁。
	var lean_target := 0.0
	if Input.is_action_pressed("lean_left"):
		lean_target = -1.0
	elif Input.is_action_pressed("lean_right"):
		lean_target = 1.0
	_lean = lerpf(_lean, lean_target, delta * 16.0)
	if downed:
		# 倒地时头与身体的姿态全归 _update_downed_pose 管。这里再写探头位移、
		# 侧倾和站姿，会在"贴地趴着"和"站着探头"之间每帧互抢，画面就会抖。
		head.position.x = 0.0
		head.position.z = -EYE_FORWARD
		# 倒地前正在开镜的话，fov 还停在大镜的倍率上：枪已经收起来了，也不能继续放大。
		if weapon != null:
			weapon.set_aiming(false)
	else:
		head.position.x = _clamp_lean_offset(_lean * LEAN_MAX)
		# 侧身是整个身子倒过去（躯干 LEAN_BODY_TILT + LEAN_TORSO_TILT = 0.40），
		# 头只转 0.1 的话看起来就是"只有身子在动、头不动"。加到 0.22：跟一半以上，又不晕。
		# 用「实际探出比例」而不是按键意图：贴墙被裁住时相机已经停在墙内侧，
		# 肩膀不跟着停就会从墙里穿出去。
		var lean_visible := head.position.x / LEAN_MAX
		head.rotation.z = -lean_visible * 0.22
		# 蹲下时上身前倾，视线也要跟着往前探一点。只降高度不探头，头就像钉在原地。
		head.position.z = -EYE_FORWARD - _stance_smooth() * 0.10
		_update_body_pose(lean_visible, delta)

	_update_body_model(delta)
	_update_gear_view()
	_update_gamepad_look(delta)


## 手柄右摇杆转视角：换算成和鼠标一样的位移量，走同一条 _look() 灵敏度曲线。
func _update_gamepad_look(delta: float) -> void:
	if not _look_enabled():
		return
	# 蓝牙手柄可能不在连接列表里，让 GamepadSupport 用最后一条事件的 device 兜底。
	var pad := GamepadSupport.active_pad()
	if pad < 0:
		return
	var rel := GamepadSupport.look_delta(pad, delta)
	if rel != Vector2.ZERO:
		_look(rel)


## 手持道具的视觉与测距仪瞄准镜：每帧从 equipment 的状态刷一次。
## 手里拿着任何道具（盾/钳/测距仪）时把枪连同第一人称手臂一起藏掉，按 4 切回空手再还原。
func _update_gear_view() -> void:
	if equipment == null:
		return
	var state := equipment.state()
	var crack_stage := equipment.shield_crack_stage()
	var holding := String(state.get("holding", "")) != ""
	var mouse_ready := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			or DisplayServer.get_name() == "headless"
	# 测距仪抬到眼前 = 手持它并按右键，画面从目镜屏里出。
	var ranger_ads := mouse_ready and equipment.can_ads() and Input.is_action_pressed("aim")
	if _gear_view != null and is_instance_valid(_gear_view):
		_gear_view.update_from(state, equipment.shield_raise(), ranger_ads)
		# 模型可以由别的模块整体替换，所以每帧把缩放补上（换模型后仍是同一个大小）。
		var rf_model := _gear_view.rangefinder_model()
		if rf_model != null and is_instance_valid(rf_model):
			rf_model.scale = Vector3.ONE * RF_VIEW_SCALE
		if _ranger_scope != null and is_instance_valid(_ranger_scope):
			_gear_view.set_rangefinder_feed(_ranger_scope.feed_texture())
		if weapon != null and is_instance_valid(weapon):
			if holding and not _gear_hiding_weapon:
				_gear_hiding_weapon = true
				weapon.visible = false
			elif not holding and _gear_hiding_weapon:
				_gear_hiding_weapon = false
				weapon.visible = true
	# 联机：手持道具 + 举盾 + 裂纹档位变化时才上报，避免每帧发 RPC。
	var sig := "%s|%s|%d" % [equipment.current_id, equipment.shield_up, crack_stage]
	if sig != _gear_sync_sig:
		_gear_sync_sig = sig
		Net.report_gear_state(equipment.current_id, equipment.shield_up, crack_stage)
	if _ranger_scope != null and is_instance_valid(_ranger_scope):
		_ranger_scope.set_active(ranger_ads)
		if ranger_ads:
			_ranger_scope.sync_camera()


## 蒙皮身体的姿势：骨架自己算髋下沉、腿折叠、迈步，
## 这里只喂「蹲了多少 / 侧了多少 / 走多快」，再把手部与第一人称可见性处理好。
func _update_visual_pose(lean_pose: float, delta: float) -> void:
	var crouch := _stance_smooth()
	# 侧身仍是整个人从脚下往侧面倒，只是现在由根节点转、骨架跟着倒。
	body.rotation.z = -lean_pose * LEAN_BODY_TILT
	_update_hands(delta)
	if _body_arms != null:
		# 开镜时枪移到画面正中，握把姿势对不上，直接收起（准镜里也看不到手）。
		_body_arms.visible = weapon == null \
				or not (weapon.is_aiming() or weapon.ads_blend() > 0.5)
	# 迈步相位：和方块版同一套算法，切模型时步频不会突然变。
	var flat_speed := Vector2(velocity.x, velocity.z).length()
	var gait := clampf(flat_speed / 3.0, 0.0, 1.0) if is_on_floor() else 0.0
	if gait > 0.01:
		_gait_phase = fmod(_gait_phase + delta * (3.0 + flat_speed * 2.2), TAU)
	else:
		_gait_phase = lerpf(_gait_phase, 0.0, clampf(delta * 8.0, 0.0, 1.0))
	_pvis.apply_pose(crouch, lean_pose)
	_pvis.animate_locomotion(delta, flat_speed, _gait_phase)
	# 骨架蹲下时骨盆往下走，把整体抬回去让鞋底贴地（和 RemotePlayer 一致）。
	_pvis.position = Vector3(0.0, -_pvis.ankle_lift(), 0.0)


## 第一人称身体姿势：侧身整体倾斜 + 蹲下弯腰折腿 + 走路迈步。
## lean_pose 是"实际探出比例"（已按墙裁过），crouch_amount 决定蹲姿，
## 头和身体不会各插各的值。
func _update_body_pose(lean_pose: float, delta: float) -> void:
	if body == null:
		return
	# 蒙皮身体：蹲/侧身/迈步交给骨架，方块那套开关式 IK 只在没建成视觉时兜底。
	if _pvis != null and is_instance_valid(_pvis):
		_update_visual_pose(lean_pose, delta)
		return
	var crouch := _stance_smooth()
	# 侧身不是只歪头：整个人从脚下往侧面倒（躯干再叠几度），
	# 视觉上像从墙角探出去。骨盆不额外转，脚掌才不会在地上滑。
	body.rotation.z = -lean_pose * LEAN_BODY_TILT
	if _body_torso != null:
		_body_torso.rotation.z = -lean_pose * LEAN_TORSO_TILT
		# 蹲下不只是矮一截：上身跟着弯腰前倾，画面里能看出胸甲在转。
		_body_torso.rotation.x = crouch * CROUCH_TORSO_LEAN
		_body_torso.position.y = -crouch * CROUCH_DROP
	# 手挂在武器控制器下，枪的摆动/后坐/换弹已经带着它走；
	# 这里只做每帧握点/换弹解算和可见性，不再叠侧身角（那会让手脱把）。
	_update_hands(delta)
	if _body_arms != null:
		# 开镜时枪移到画面正中，握把姿势对不上，直接收起（准镜里也看不到手）。
		_body_arms.visible = weapon == null \
				or not (weapon.is_aiming() or weapon.ads_blend() > 0.5)
	if _body_legs == null:
		return
	var drop := crouch * CROUCH_DROP
	_body_legs.position.y = -drop
	# 侧身时腿也要跟着倒一点，否则只有上半身在侧、下半身直挺挺站着。
	_body_legs.rotation.z = -lean_pose * 0.05
	# 迈步：两腿反相摆动，站定时迅速收回到 0，蹲着走也能看到腿交替。
	var flat_speed := Vector2(velocity.x, velocity.z).length()
	var gait := clampf(flat_speed / 3.0, 0.0, 1.0) if is_on_floor() else 0.0
	if gait > 0.01:
		_gait_phase = fmod(_gait_phase + delta * (3.0 + flat_speed * 2.2), TAU)
	else:
		_gait_phase = lerpf(_gait_phase, 0.0, clampf(delta * 8.0, 0.0, 1.0))
	var hip_y := LEG_HIP_Y - drop
	for i in _body_hips.size():
		# 脚底目标：y 固定回地面，z 随步态前后。用两骨 IK 解髋/膝角，
		# 旧的「蹲角 + 摆动量」是线性叠加，蹲着走时脚会浮起十几厘米。
		var step := sin(_gait_phase + (0.0 if i == 0 else PI)) * 0.16 * gait
		var foot_y := -hip_y
		var foot_z := -step
		# 向前摆的那条腿抬脚，避免超过两段腿长之和后被动悬空。
		if step < 0.0:
			foot_y += -step * 0.35
		var pose := _solve_leg(foot_y, foot_z, LEG_THIGH_LEN, LEG_SHIN_LEN)
		_body_hips[i].rotation.x = pose.x
		_body_knees[i].rotation.x = pose.y
		if i < _body_feet.size():
			_body_feet[i].rotation.x = pose.z
			# 身体绕 Z 倾了 LEAN_BODY_TILT、腿组又倾了 0.05，
			# 脚掌必须反向转回来，否则侧身时鞋跟着翘起来。
			_body_feet[i].rotation.z = lean_pose * (LEAN_BODY_TILT + 0.05)



func _update_weapon_input() -> void:
	# 倒地时双手按地，原来的实现就跳过整段开火输入（这段代码当时挂在身体姿态里、
	# 只在"没倒地"的分支里跑）。挪出来后要自己挡一次，否则趴在地上还能开枪。
	if downed:
		weapon.set_aiming(false)
		return
	# 鼠标可见时（背包/调试面板）点击 UI 不应该同时开枪或开镜。
	var mouse_ready := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED \
			or DisplayServer.get_name() == "headless"
	# 举盾/握钳/举测距仪时双手都被占住：既不能开镜，也不能开火。
	var gear_busy := _gear_blocks_weapon()
	# 手里拿着任何道具都不许用枪开镜：盾牌没举起来时右键只该是"准备举盾"，
	# 不能顺带把枪举到眼前——那样会冒出一号/二号枪的准星。
	var gear_holds := equipment != null and equipment.is_holding()
	# 激光测距仪走画中画 ADS；其它道具一律不许开镜（用户要求）。
	var gear_ads := equipment != null and equipment.can_ads()
	weapon.set_aiming(
		mouse_ready and Input.is_action_pressed("aim")
		and not weapon.is_reloading() and not weapon.is_swapping_optic()
		and not throwing and not gear_busy and not gear_ads and not gear_holds
	)

	# 建造模式：左键是"按住放置读条"，此时不开枪。
	var fire_consumed := false
	if mouse_ready and deployer != null and deployer.build_mode:
		fire_consumed = true
		if Input.is_action_just_pressed("fire"):
			deployer.press_place()
		elif not Input.is_action_pressed("fire"):
			deployer.release_place()
	elif mouse_ready and equipment != null and equipment.is_holding():
		# 手持道具时左键就是"使用"：盾=按住举起、钳=按住剪、测距=点一下测。
		# 手上拿着东西就不开枪（要打枪先按 Y 空手）。
		fire_consumed = true
		if Input.is_action_just_pressed("fire"):
			equipment.press_use()
		elif not Input.is_action_pressed("fire"):
			equipment.release_use()

	# 包扎的两秒里双手都在忙，不能开火；蓄力投掷同理（WeaponController 只查 healing）。
	if not fire_consumed and not weapons_locked and mouse_ready and not healing and not throwing \
			and not gear_busy and Input.is_action_pressed("fire"):
		if weapon.is_auto_mode():
			weapon.try_fire()
		elif Input.is_action_just_pressed("fire"):
			weapon.try_fire()

	if not weapons_locked and Input.is_action_just_pressed("reload"):
		weapon.start_reload()


# ================================================================ 投掷

## 按住 G 蓄力、松开投出。
## "提前拔插销"就体现在这里：按住期间 throwing=true，手雷已经在手上准备，
## 玩家不能开火、移速降到 70%，松手才真正出手。
## 蓄力 1 秒满，初速 8~22 m/s 线性映射，蓄力条不显示（HUD 禁改），
## 靠投掷距离本身反馈力度。
func _update_throw(delta: float) -> void:
	# 医疗读条中按 C 取消治疗：物品还没扣，取消后仍留在背包。
	if healing and Input.is_action_just_pressed("cancel_throw"):
		interrupt_healing("已取消治疗")
		return

	if Input.is_action_just_pressed("cycle_throwable") and not _throw_charging:
		_cycle_throwable()

	# V：切换投掷模式（手雷 ⇄ 支援标记弹）。蓄力中不让切，避免手里换成另一颗弹的尴尬。
	if Input.is_action_just_pressed("support_throw") and not _throw_charging:
		_toggle_throw_mode()

	# 蓄力途中按 C 取消：手雷收回，不消耗库存、不进冷却。
	if _throw_charging and Input.is_action_just_pressed("cancel_throw"):
		_cancel_throw()
		return

	if not _throw_charging:
		if Input.is_action_just_pressed("throw_grenade") and _can_start_throw():
			_throw_charging = true
			throwing = true
			_throw_charge = 0.0
			# 极快点按（按下和松开落在同一帧）也要能立刻投出去。
			if not Input.is_action_pressed("throw_grenade"):
				_release_throw()
		return

	# 松开（或焦点丢失导致按键状态消失）就出手，避免蓄力状态卡死。
	if not Input.is_action_pressed("throw_grenade"):
		_release_throw()
		return
	_throw_charge = minf(_throw_charge + delta / THROW_CHARGE_TIME, 1.0)


func _can_start_throw() -> bool:
	if not is_alive() or healing or _grenade_cooldown > 0.0:
		return false
	var item_id := _current_throwable_id()
	# 支援模式下一种标记弹都没买断：手里没有可投的东西。
	if item_id == "":
		return false
	if _is_marker_id(item_id):
		# 买断 + 升级树点过才允许投：老存档买过但没点树不算数。
		if not GameState.support_available(item_id):
			return false
		# 携带量按弹种各记一份：这一种投完就不能再投这一种。
		if support_left_for(item_id) <= 0:
			return false
		# 标记弹不看库存，看呼叫冷却：支援还在路上就投不出第二发。
		return Support.cooldown_left(_support_kind_for(item_id)) <= 0.0
	return GameState.item_count(item_id) > 0


func _is_marker_id(item_id: String) -> bool:
	return item_id.begins_with("marker_")


## 投掷物 id → 支援种类。名字能对上就不要再写第二份映射表。
func _support_kind_for(item_id: String) -> String:
	return Support.kind_of_marker(item_id)


## 取消蓄力：松开 G 不会出手，雷还在身上。装回保险的一声轻响作为反馈。
func _cancel_throw() -> void:
	_throw_charging = false
	throwing = false
	_throw_charge = 0.0
	Sfx.play("switch", -12.0, 0.9)


## 按 X 在当前模式的池里循环：手雷模式轮普通投掷物，支援模式轮已买断的标记弹。
## 两个池各自记住自己选中的项，从支援模式切回来还是原来那颗雷。
func _cycle_throwable() -> void:
	if throw_mode == ThrowMode.SUPPORT_MARKER:
		_cycle_support_marker()
		return
	throw_slot = (throw_slot + 1) % THROW_IDS.size()
	# 换投掷物的机械声，同时也是"按 X 有反应"的唯一反馈（HUD 禁改）。
	Sfx.play("switch", -10.0)


## HUD 蓄力条用：0..1，未蓄力时为 0。
func throw_charge_ratio() -> float:
	return _throw_charge if _throw_charging else 0.0


func _current_throwable_id() -> String:
	# 支援模式只投选中的标记弹；池空（一种都没买断）就返回空串，调用方都有空值防护。
	if throw_mode == ThrowMode.SUPPORT_MARKER:
		return support_marker
	return String(THROW_IDS[throw_slot])


## V 键：在普通投掷物与支援标记弹两套池之间切换。
## 首次切进支援模式（还没在支援池里轮过）时自动选中第一个已买断的标记弹。
func _toggle_throw_mode() -> void:
	if throw_mode == ThrowMode.THROWABLE:
		throw_mode = ThrowMode.SUPPORT_MARKER
		if support_marker == "":
			var owned := GameState.owned_support_ids()
			if not owned.is_empty():
				support_marker = owned[0]
		# 支援模式音高更高，一耳朵就能和手雷模式区分开。
		Sfx.play("switch", -8.0, 1.05)
	else:
		throw_mode = ThrowMode.THROWABLE
		Sfx.play("switch", -10.0, 0.9)


## 本局还剩几枚标记弹（全部弹种合计）。首次访问时按部署台选的携带量初始化。
func support_left() -> int:
	_ensure_support_left()
	var n := 0
	for id in _support_left:
		n += int(_support_left[id])
	return n


## 某一种标记弹还剩几枚。
func support_left_for(id: String) -> int:
	_ensure_support_left()
	return maxi(0, int(_support_left.get(id, 0)))


func _ensure_support_left() -> void:
	if _support_init:
		return
	_support_init = true
	_support_left.clear()
	for raw_id in GameState.SUPPORT_MARKER_IDS:
		var id := String(raw_id)
		var n := GameState.support_carry_count(id)
		if n > 0:
			_support_left[id] = n


## 投出一枚就少一枚；HUD 与投掷校验都读 support_left_for()。
func _consume_support(id: String) -> void:
	_ensure_support_left()
	_support_left[id] = maxi(0, int(_support_left.get(id, 0)) - 1)


## 当前选中标记弹的呼叫冷却剩余秒数；没选就是 0。
func support_cooldown_left() -> float:
	if support_marker == "":
		return 0.0
	return Support.cooldown_left(_support_kind_for(support_marker))


## 支援模式下按 X：只在已买断的标记弹里轮换，池空则只响一声、不动状态。
func _cycle_support_marker() -> void:
	var owned := GameState.owned_support_ids()
	if owned.is_empty():
		Sfx.play("switch", -18.0, 0.8)
		return
	# index = -1（还没选过）时加一正好落在第一个。
	var index := owned.find(support_marker)
	support_marker = owned[(index + 1) % owned.size()]
	Sfx.play("switch", -8.0, 1.05)


func _release_throw() -> void:
	_throw_charging = false
	throwing = false

	var item_id := _current_throwable_id()
	# 蓄力期间库存可能被其它系统改动，出手前再查一次；缺货就只取消，不进冷却。
	if healing:
		return
	# 支援池空（一种标记弹都没买断）时没有可投的东西，直接收回。
	if item_id == "":
		return
	if _is_marker_id(item_id):
		# 标记弹不扣库存，只受买断与呼叫冷却双重限制；支援是否真受理由 Support 再判一次。
		if not GameState.support_available(item_id):
			return
		if support_left_for(item_id) <= 0:
			return
		if Support.cooldown_left(_support_kind_for(item_id)) > 0.0:
			return
		_consume_support(item_id)
		grenades = GameState.item_count("grenade")
	else:
		if GameState.item_count(item_id) <= 0:
			return
		GameState.remove_item(item_id, 1)
		grenades = GameState.item_count("grenade")
	_grenade_cooldown = THROW_COOLDOWN

	var projectile := Grenade.new()
	# kind 必须在 add_child 之前设置：Grenade._ready() 会按 kind 选弹体颜色。
	# 标记弹的 kind 就是它的 id（Grenade 按 marker_* 分流去请对应支援）；
	# 普通投掷物查 THROW_KINDS 表。
	projectile.kind = item_id if _is_marker_id(item_id) else String(THROW_KINDS[throw_slot])
	projectile.from_player = true
	match projectile.kind:
		"smoke":
			projectile.damage = 0.0
			# 烟雾/闪光用 2 秒引信：出手后飞到落点附近正好展开。
			projectile.fuse = 2.0
		"flash":
			projectile.damage = 0.0
			projectile.fuse = 2.0
		"marker_smoke", "marker_ir", "marker_supply", "marker_heli", "marker_ir_recon", \
				"marker_jammer", "marker_chaff":
			# 标记弹落地即触发支援：引信 1.6 秒，比烟/闪短一点，落点更实。
			projectile.damage = 0.0
			projectile.fuse = 1.6
		"impact":
			# 碰炸：保险距离后第一次碰到墙/地面就炸；30 秒只是防止永远不炸的兜底。
			projectile.damage = 94.0
			projectile.radius = 6.0
			projectile.fuse = 30.0
		_:
			# 破片手雷 78 伤害 / 2.6 秒引信（原来 90，平衡复核下调）。
			projectile.damage = 78.0
	get_parent().add_child(projectile)

	var eye := camera.global_position
	projectile.global_position = eye + (-camera.global_basis.z) * 0.4
	var dir := (-camera.global_basis.z + Vector3.UP * 0.22).normalized()
	# 蓄力 0 → 8 m/s（脚下轻抛），蓄满 → 22 m/s（全力投）。
	var speed := lerpf(THROW_SPEED_MIN, THROW_SPEED_MAX, _throw_charge)
	projectile.linear_velocity = dir * speed + velocity * 0.5
	Sfx.play("switch", -10.0)


## 兼容旧调用点（dev/smoke.gd）：不经过蓄力，按满蓄力立刻投出当前投掷物。
## 正常玩法走 _update_throw() 的按住/松开流程，这个入口只给自动化测试用。
func _throw_grenade() -> void:
	if not is_alive() or healing or _grenade_cooldown > 0.0:
		return
	if GameState.item_count(_current_throwable_id()) <= 0:
		return
	_throw_charge = 1.0
	_release_throw()


# ================================================================ 闪光致盲

## 闪光弹调用：duration 秒内屏幕白幕线性退去，并播放一次高频耳鸣。
func blind(duration: float) -> void:
	if duration <= 0.0 or not is_alive():
		return
	var device := GameState.optic_device
	# 热成像只看热辐射，闪光弹的可见强光对它无效。
	if device == "thermal":
		return
	# 夜视仪会放大强光：强白闪一瞬间，残余白幕比裸眼长得多。
	# 例外：PVS-14 单筒的白屏固定 1 秒，比裸眼更短；其他夜视仪保持加倍惩罚。
	if device == "nvg_mono":
		duration = 1.0
		_blind_peak = NVG_FLASH_PEAK
	elif device.begins_with("nvg_"):
		duration *= NVG_FLASH_BLIND_MULT
		_blind_peak = NVG_FLASH_PEAK
	else:
		_blind_peak = 0.0
	blinded = maxf(blinded, duration)
	_blind_total = blinded
	# 耳机只缩短耳鸣，不缩短白屏。
	var headset_mult := float(Items.headset_def(
		GameState.player_loadout.headset_id).get("tinnitus_mult", 1.0))
	var was_silent := _tinnitus_left <= 0.0
	_tinnitus_left = maxf(_tinnitus_left, duration * headset_mult)
	# 耳鸣只播一次；已经在耳鸣中再吃闪只延长时间，不叠第二段。
	if was_silent:
		Sfx.play("tinnitus", -8.0)
		Sfx.set_duck(0.1)


func _update_blind(delta: float) -> void:
	blinded = maxf(0.0, blinded - delta)
	var was_tinnitus := _tinnitus_left > 0.0
	_tinnitus_left = maxf(0.0, _tinnitus_left - delta)
	# 耳鸣结束恢复其他声音；耳机只决定持续多久，不再重复播放。
	if was_tinnitus and _tinnitus_left <= 0.0:
		Sfx.set_duck(1.0)
	if _blind_rect == null:
		return
	# 按剩余时间线性衰减：blinded/_blind_total 从 1 落到 0，
	# 不用额外缓动，退白速度在眯眼挣扎时也读得出来。
	var alpha := 0.0
	if blinded > 0.0 and _blind_total > 0.0:
		if _blind_peak > 0.0:
			# 夜视仪的强白闪只持续一小会，之后压到 55% 的残余白幕慢慢退。
			_blind_peak = maxf(0.0, _blind_peak - delta)
			if _blind_peak > 0.0:
				alpha = 1.0
			else:
				alpha = 0.55 * clampf(blinded / _blind_total, 0.0, 1.0)
		else:
			alpha = clampf(blinded / _blind_total, 0.0, 1.0)
	_blind_rect.visible = alpha > 0.001
	_blind_rect.color = Color(1, 1, 1, alpha)


# ================================================================ 摔落

## 滞空时记录最大下落速度，落地那一帧按速度结算伤害。
func _update_fall_damage(was_on_floor: bool) -> void:
	if is_on_floor():
		if not was_on_floor:
			# 落地给一次短促重振：脚先着地，玩家的手也会跟着"顿"一下。
			GamepadSupport.pulse("land")
		if not was_on_floor and _fall_speed > FALL_SAFE_SPEED:
			_apply_fall_damage(_fall_speed)
		_fall_speed = 0.0
		return
	_fall_speed = maxf(_fall_speed, -velocity.y)


## 摔落伤害不走护甲：插板挡不住砸在地上的冲击。
## 单次伤害达到 FALL_FRACTURE_DAMAGE 时腿部直接骨折，需要用夹板固定。
func _apply_fall_damage(speed: float) -> void:
	if GameState.test_invincible:
		return
	var damage := minf((speed - FALL_SAFE_SPEED) * FALL_DAMAGE_PER_SPEED, FALL_MAX_DAMAGE)
	if damage <= 0.0:
		return
	if not is_hardcore():
		# 普通模式摔落只扣单一血条，不产生疼痛和骨折。
		take_damage(damage, false, "")
		return
	if pain_block <= 0.0:
		pain = minf(100.0, pain + damage * 0.6)
	# 落地是双腿承重：直接扣一条腿的耐久，连续高处落地会把腿踩黑。
	var fall_zone := "leg_l" if randf() < 0.5 else "leg_r"
	if damage >= FALL_FRACTURE_DAMAGE:
		fracture = true
		fracture_zone = fall_zone
		_leg_damage_total = maxf(_leg_damage_total, 80.0)
	take_damage(damage, false, fall_zone)


# ================================================================ 体力

## 当前体力上限：基础上限 × 支援标记弹携带量 × 装备重量（超重会压低上限）。
func stamina_cap() -> float:
	if not is_hardcore():
		return max_stamina
	return max_stamina * GameState.support_carry_load_mult() * GameState.medical_load_mult() \
			* GameState.player_loadout.stamina_cap_mult()


func _update_stamina(delta: float, sprinting: bool) -> void:
	# 普通模式体力恒满：不扣体力、不限制冲刺/跳跃。
	if not is_hardcore():
		stamina = max_stamina
		return
	# 调试面板的无限体力：每帧回满，覆盖跳跃/开枪等瞬时消耗。
	if GameState.test_infinite_stamina:
		stamina = stamina_cap()
		return
	var flat_speed := Vector2(velocity.x, velocity.z).length()
	# 腿伤程度：0 = 完好，0.5 = 掉到一半以下，1.0 = 归零。
	var leg_hurt := leg_severity()
	if sprinting and flat_speed > 0.5:
		# 腿伤后冲刺更费体力：半伤 ×1.25，归零 ×1.5。
		# 插板越重，冲刺每秒掉的体力越多（见 Loadout.stamina_drain_mult）。
		var drain := STAMINA_SPRINT_COST * delta * (1.0 + (LEG_SPRINT_COST_MULT - 1.0) * leg_hurt)
		drain *= GameState.player_loadout.stamina_drain_mult()
		drain_stamina(drain)
	elif flat_speed > 0.5 and is_on_floor():
		# 走路本来不消耗，但两种情况例外：腿伤硬撑，或者背着一身重装备。
		# 负重惩罚的主要出口就在这——越沉，走路每秒掉得越多（轻装为 0）。
		var walk_drain := LEG_WALK_STAMINA_COST * leg_hurt
		walk_drain += GameState.player_loadout.walk_drain_per_sec()
		if walk_drain > 0.0:
			drain_stamina(walk_drain * delta)
		elif _stamina_delay <= 0.0:
			# 轻装走路不扣体力，还按站定的一部分速度慢慢回：不用停下来等条，
			# 边转移边回血才是快节奏。负重/腿伤走路是净支出，不给这一份回复。
			var walk_regen := STAMINA_REGEN * WALK_REGEN_RATIO
			walk_regen *= GameState.player_loadout.stamina_regen_mult()
			walk_regen *= GameState.support_carry_load_mult()
			walk_regen *= GameState.medical_load_mult()
			walk_regen *= 1.0 - (1.0 - LEG_REGEN_MULT) * leg_hurt
			stamina = minf(stamina_cap(), stamina + walk_regen * delta)
	elif flat_speed < 0.5 and is_on_floor():
		# 站定才回体力：走路只在负重/腿伤时扣，冲刺是持续支出。
		# 负重越大回得越慢：头盔、胸挂、每块插板和三把枪都算在内。
		if _stamina_delay <= 0.0:
			var regen := STAMINA_REGEN * GameState.player_loadout.stamina_regen_mult()
			# 多带标记弹同样拖慢回复，与移速、体力上限同一个倍率。
			regen *= GameState.support_carry_load_mult()
			regen *= GameState.medical_load_mult()
			# 腿伤同样拖慢恢复：半伤 ×0.8，归零 ×0.6。
			regen *= 1.0 - (1.0 - LEG_REGEN_MULT) * leg_hurt
			stamina = minf(stamina_cap(), stamina + regen * delta)


func drain_stamina(amount: float) -> void:
	# 体力由冲刺、跳跃、开枪、负重行走和肾上腺素药效结束消耗；轻装走路不扣。
	# 肾上腺素期间完全不掉体力；调试面板的无限体力同样直接跳过。
	if not is_hardcore():
		return
	if amount <= 0.0 or adrenaline > 0.0 or GameState.test_infinite_stamina:
		return
	stamina = maxf(0.0, stamina - amount)
	_stamina_delay = STAMINA_DELAY


## 药效结束时把体力清空：15 秒的透支要在结束那一刻一次性还回来。
## 夹板恢复期倒计时：到点自动解除冲刺禁令，不需要玩家再操作。
func _update_splint_debuff(delta: float) -> void:
	splint_debuff = maxf(0.0, splint_debuff - delta)


## 夹板刚绑上、或止血带还锁着肢体，这段时间不能冲刺。
func sprint_blocked() -> bool:
	if not is_hardcore():
		return false
	return splint_debuff > 0.0 or limb_lock > 0.0


## 肢体制约带来的移速倍率：腿伤（半伤 0.875 / 归零 0.75）与夹板恢复期（×0.85）。
## 单独成函数是为了能被 smoke 断言，否则这层只能靠手感验。
func limb_speed_mult() -> float:
	if not is_hardcore():
		return 1.0
	var mult := lerpf(1.0, LEG_LIMP_SPEED_MULT, leg_severity())
	if splint_debuff > 0.0:
		mult *= SPLINT_DEBUFF_SPEED_MULT
	if limb_lock > 0.0:
		mult *= LIMB_LOCK_SPEED_MULT
	return mult


## 止血带锁住肢体的剩余秒数倒计时。
func _update_limb_lock(delta: float) -> void:
	limb_lock = maxf(0.0, limb_lock - delta)


## 吗啡的 7 秒无痛窗口。
func _update_pain_block(delta: float) -> void:
	pain_block = maxf(0.0, pain_block - delta)


## 吗啡是否还在镇痛窗口内（疼痛系统读取）。
func pain_blocked() -> bool:
	return pain_block > 0.0


## 40 分钟窗口内已经打了几支吗啡。
func morphine_doses() -> int:
	_prune_morphine_window()
	return _morphine_hits.size()


## 是否处于吗啡过量（心动过速 → 倒地）阶段。
func morphine_overdosing() -> bool:
	return _morphine_od > 0.0


func _prune_morphine_window() -> void:
	var now := Time.get_ticks_msec()
	var kept: Array[int] = []
	for t in _morphine_hits:
		if now - t <= MORPHINE_WINDOW_MSEC:
			kept.append(t)
	_morphine_hits = kept


## 记一支吗啡。窗口内超过 2 支（第 3 支）立刻进入过量：先心跳加速，再倒地。
func _register_morphine_dose() -> void:
	_prune_morphine_window()
	_morphine_hits.append(Time.get_ticks_msec())
	if _morphine_hits.size() <= MORPHINE_SAFE_DOSES:
		return
	_morphine_od = MORPHINE_OD_TIME
	_morphine_beat = 0.0
	Sfx.play("heartbeat", -5.0, 1.2)
	heal_failed.emit("吗啡过量：心跳失控")


## 过量倒计时：心跳间隔从 0.95 秒一路压到 0.32 秒，走完直接倒地。
func _update_morphine(delta: float) -> void:
	if _morphine_od <= 0.0:
		return
	_morphine_od = maxf(0.0, _morphine_od - delta)
	var t := 1.0 - _morphine_od / MORPHINE_OD_TIME
	_morphine_beat -= delta
	if _morphine_beat <= 0.0:
		_morphine_beat = lerpf(0.95, 0.32, clampf(t, 0.0, 1.0))
		Sfx.play("heartbeat", lerpf(-9.0, -4.0, t), randf_range(0.98, 1.04))
	if _morphine_od <= 0.0:
		_morphine_hits.clear()
		_enter_downed()


func _update_adrenaline(delta: float) -> void:
	if adrenaline <= 0.0:
		return
	adrenaline = maxf(0.0, adrenaline - delta)
	if adrenaline <= 0.0:
		stamina = 0.0
		_stamina_delay = STAMINA_DELAY


func stamina_ratio() -> float:
	return clampf(stamina / stamina_cap(), 0.0, 1.0)


# ================================================================ 伤情

func _update_wounds(delta: float) -> void:
	_update_suppression(delta)
	if not is_hardcore():
		return
	# 吗啡窗口内疼痛直接归零，不吃下方的持续衰减。
	if pain_block > 0.0:
		pain = 0.0
	else:
		pain = maxf(0.0, pain - 3.0 * delta)

	# 剧痛时每隔 6 秒漏出一声闷哼；不痛时把计时清零，下次受伤能立刻出声。
	if pain > 60.0:
		_grunt_timer -= delta
		if _grunt_timer <= 0.0:
			_grunt_timer = 6.0
	else:
		_grunt_timer = 0.0

	# 体力见底时每 4 秒沉重喘息一次（阈值同移速：上限的两成）。
	if stamina < maxf(10.0, stamina_cap() * LOW_STAMINA_RATIO):
		_breath_timer -= delta
		if _breath_timer <= 0.0:
			_breath_timer = 4.0
			# 实录音比合成音动态大，稍微提一点音量；缺素材时仍用原来的 -11dB。
			var breath_db := -8.0 if Sfx.has_real("breath_heavy") else -11.0
			Sfx.play("breath_heavy", breath_db, randf_range(0.94, 1.06))
	else:
		_breath_timer = 0.0

	_update_bleeding(delta)
	_update_downed(delta)
	_update_revive(delta)


func _update_bleeding(delta: float) -> void:
	if not is_hardcore():
		bleeding = false
		bleed_tier = 0
		_heartbeat_timer = 0.0
		_heartbeat_phase = 0.0
		return
	if not bleeding:
		_heartbeat_timer = 0.0
		_heartbeat_phase = 0.0
		return

	# 血越少跳得越快：满血 1.2 秒一次，空血 0.55 秒一次。
	var ratio := blood_ratio()
	var interval := lerpf(1.2, 0.55, 1.0 - ratio)
	_heartbeat_phase += delta * TAU / interval
	_heartbeat_timer -= delta
	if _heartbeat_timer <= 0.0:
		_heartbeat_timer = interval
		Sfx.play("heartbeat", -7.0, randf_range(0.98, 1.04))

	# 失血直接扣血容量：渗血 14 / 喷血 38 / 动脉 95 cc/秒，再乘医疗品的抑制系数。
	# 有些药的副作用是加快失血（肾上腺素/高剂量止痛），临时加成算在这里。
	blood = maxf(0.0, blood - bleed_rate_of_tier() * bleed_rate * (1.0 + _side_bleed) * delta)
	if blood <= 0.0:
		_die()

## 当前失血速度（cc/秒）：分级表 × 抑制系数。
func bleed_rate_of_tier() -> float:
	var idx: int = clampi(bleed_tier, 0, BLEED_RATE_BY_TIER.size() - 1)
	return float(BLEED_RATE_BY_TIER[idx])


# ================================================================ 血压与部位

## 血容量比例 0..1。
func blood_ratio() -> float:
	return clampf(blood / MAX_BLOOD, 0.0, 1.0)


## 收缩压：血容量是主项，疼痛往下压、肾上腺素往上顶。
func systolic_bp() -> float:
	var ratio := blood_ratio()
	var base: float = BP_SYS_FULL * pow(clampf(ratio, 0.10, 1.05), 1.15)
	base += 14.0 if adrenaline > 0.0 else 0.0
	base -= pain * 0.22
	base += _side_bp
	return clampf(base, 20.0, 210.0)


## 舒张压：跟着收缩压同比例走。
func diastolic_bp() -> float:
	return clampf(systolic_bp() * 0.64, 12.0, 130.0)


## 血压文本：HUD 与结算面板共用。
func blood_pressure_text() -> String:
	return "%d/%d" % [int(round(systolic_bp())), int(round(diastolic_bp()))]


## 血氧饱和度（%）：跟血容量、失血急缓、疼痛走同一条曲线，不外接仪表数据。
func spo2_value() -> float:
	var v := 97.0 - (1.0 - blood_ratio()) * 22.0 - pain * 0.05
	if bleeding:
		v -= float(bleed_tier) * 2.2
	return clampf(v, 50.0, 99.0)


# ---------------------------------------------------------------- 测量

## 部位能不能测脉搏：能测返回 ""，不能则返回原因。
## 脉搏只在手臂（腕部/袖带）测；胸、腹、腿不是测脉搏的位置。
const MEASURE_ZONES := ["arm_l", "arm_r"]
func can_measure(zone: String) -> String:
	if not is_alive() or downed:
		return "当前无法测量"
	if measuring():
		return "正在测量"
	if not (zone in MEASURE_ZONES):
		return "仅限手臂"
	if part_ratio(zone) <= 0.15:
		return "这一部位已废"
	if bleeding and bleed_zone == zone and bleed_tier >= 3:
		return "先止住这一部位的动脉出血"
	return ""


## 开始一次测量（会在 _process 里推进，被打断就作废）。
func start_measure(zone: String) -> bool:
	var why := can_measure(zone)
	if why != "":
		heal_failed.emit(why)
		return false
	_measure_site = zone
	_measure_exact = device_owned()
	_measure_total = MEASURE_TIME_DEVICE if _measure_exact else MEASURE_TIME_CUFF
	_measure_left = _measure_total
	Sfx.play("reload_in", -9.0, 1.3)
	return true


func measuring() -> bool:
	return _measure_site != ""


## 当前测量部位（七部位之一）。
func measure_site() -> String:
	return _measure_site


## 旧名保留：医疗菜单的手臂按钮仍按这个名字读当前袖带位置。
func measure_arm() -> String:
	return _measure_site


## 测量进度 0..1，医疗菜单画在按钮上。
func measure_progress() -> float:
	if not measuring() or _measure_total <= 0.0:
		return 0.0
	return clampf(1.0 - _measure_left / _measure_total, 0.0, 1.0)


func cancel_measure() -> void:
	_measure_site = ""
	_measure_left = 0.0
	_measure_total = 0.0


## 背包里有没有便携监护仪：决定读数是精确值还是估算值。
func device_owned() -> bool:
	return GameState.item_count(VITAL_DEVICE_ID) > 0


func vitals_available() -> bool:
	return vitals_known


func vitals_stale() -> bool:
	return vitals_age > VITALS_STALE_AFTER


## 一次读数：sys/dia/spo2 是按测量精度取整后的值，exact 表示用了监护仪。
func vitals_reading() -> Dictionary:
	return {
		"sys": int(round(vitals_sys)),
		"dia": int(round(vitals_dia)),
		"spo2": int(round(vitals_spo2)),
		"exact": vitals_exact,
		"age": vitals_age,
		"stale": vitals_stale(),
		"site": vitals_site,
		"arm": vitals_site,
	}


func _finish_measure() -> void:
	var site := _measure_site
	var exact := _measure_exact
	_measure_site = ""
	_measure_left = 0.0
	_measure_total = 0.0
	vitals_sys = systolic_bp()
	vitals_dia = diastolic_bp()
	vitals_spo2 = spo2_value()
	if not exact:
		# 徒手袖带读数有误差：每次测量重新滚一遍，读数会比真值高或低一截。
		vitals_sys += randf_range(-CUFF_SYS_ERROR, CUFF_SYS_ERROR)
		vitals_dia += randf_range(-CUFF_DIA_ERROR, CUFF_DIA_ERROR)
		vitals_spo2 += randf_range(-CUFF_SPO2_ERROR, CUFF_SPO2_ERROR)
	vitals_sys = clampf(vitals_sys, 20.0, 210.0)
	vitals_dia = clampf(vitals_dia, 12.0, 130.0)
	vitals_spo2 = clampf(vitals_spo2, 40.0, 100.0)
	vitals_exact = exact
	vitals_site = site
	vitals_known = true
	vitals_age = 0.0
	Sfx.play("heartbeat", -14.0, 1.0)


func _update_vitals(delta: float) -> void:
	if vitals_known:
		vitals_age += delta
	if measuring():
		_measure_left = maxf(0.0, _measure_left - delta)
		# 挨打/换手直接作废：读条没走完就不出数。
		if not is_alive() or downed or healing:
			cancel_measure()
		elif _measure_left <= 0.0:
			_finish_measure()
	_side_bp_left = maxf(0.0, _side_bp_left - delta)
	_side_bpm_left = maxf(0.0, _side_bpm_left - delta)
	_side_bleed_left = maxf(0.0, _side_bleed_left - delta)
	if _side_bp_left <= 0.0:
		_side_bp = 0.0
	if _side_bpm_left <= 0.0:
		_side_bpm = 0.0
	if _side_bleed_left <= 0.0:
		_side_bleed = 0.0


## 部位耐久比例 0..1。
func part_ratio(zone: String) -> float:
	return clampf(float(part_hp.get(zone, PART_MAX)) / PART_MAX, 0.0, 1.0)


## 黑肢：耐久归零的四肢。只给减益，不致死。
func is_black_limb(kind: String) -> bool:
	if kind == "arm":
		return limb_arm <= 0.0
	if kind == "leg":
		return limb_leg <= 0.0
	return false


## 部位名（敌人/武器控制器两套命名）归到七个部位之一。
func _zone_for_part(part: String) -> String:
	if _is_head_part(part):
		return "head"
	if _is_leg_part(part):
		return "leg_l" if randf() < 0.5 else "leg_r"
	if _is_arm_part(part):
		return "arm_l" if randf() < 0.5 else "arm_r"
	if part in ["stomach", "abdomen", "pelvis"]:
		return "abdomen"
	return "thorax"


## 爆炸/摔落这类没有部位信息的伤害按人体投影随机落点。
func _random_zone() -> String:
	var roll := randf()
	if roll < 0.05:
		return "head"
	if roll < 0.45:
		return "thorax"
	if roll < 0.62:
		return "abdomen"
	if roll < 0.80:
		return "arm_l" if randf() < 0.5 else "arm_r"
	return "leg_l" if randf() < 0.5 else "leg_r"


## 扣某个部位的耐久；头和胸归零直接死亡。
func _damage_part(zone: String, amount: float) -> void:
	if not is_hardcore():
		return
	if zone == "" or amount <= 0.0:
		return
	var left: float = maxf(0.0, float(part_hp.get(zone, PART_MAX)) - amount)
	part_hp[zone] = left
	if left > 0.0:
		return
	if zone == "head" or zone == "thorax":
		_die()
	elif zone == "abdomen":
		# 腹部重伤：内脏出血，立刻顶到动脉级，必须马上处理。
		bleed_tier = maxi(bleed_tier, 3)
		bleeding = true
		bleed_zone = zone
		bleed_rate = 1.0


func _reset_parts() -> void:
	for zone: String in PART_ZONES:
		part_hp[zone] = PART_MAX


## 心率（次/分）：血容量越低、疼痛越重、肾上腺素越高、失血越急，跳得越快。
## 医疗菜单的心电波形用它当扫描频率；这是唯一的心率来源，别在 UI 里另算一套。
func pulse_bpm() -> float:
	var bpm := 58.0 + (1.0 - blood_ratio()) * 82.0 + pain * 0.35
	if adrenaline > 0.0:
		bpm += 22.0
	if bleeding:
		bpm += float(bleed_tier) * 9.0
	bpm += _side_bpm
	return clampf(bpm, 42.0, 178.0)


## 心跳相位（0..1），HUD 用它让红色边缘和心跳声同拍。
func heartbeat_pulse() -> float:
	if not bleeding:
		return 0.0
	return clampf(cos(_heartbeat_phase), 0.0, 1.0)


# ================================================================ 生理状态快照

## 生理状态快照：医疗菜单的心电波形和 HUD 的七部位人形都读这一份，UI 不再各自算一套。
## 除 bpm 外全部归一化到 0..1；工程里没有来源的量一律给 0。
func physio_state() -> Dictionary:
	# 出血强度：当前档位速率 × 抑制系数，再除以最高一档（动脉 95 cc/s）。
	var bleed := 0.0
	if bleeding:
		var top: float = float(BLEED_RATE_BY_TIER[BLEED_RATE_BY_TIER.size() - 1])
		bleed = clampf(bleed_rate_of_tier() * bleed_rate / top, 0.0, 1.0)
	# 呼吸幅度：体力见底时每 4 秒一声粗喘，剧痛时再叠六成。
	var breath := clampf(maxf(1.0 - stamina_ratio(), pain * 0.006), 0.0, 1.0)
	return {
		"bpm": pulse_bpm(),
		"pulse": heartbeat_pulse(),
		"pain": clampf(pain / 100.0, 0.0, 1.0),
		"stamina": stamina_ratio(),
		"speed": clampf(velocity.length() / 8.0, 0.0, 1.0),
		"bleed": bleed,
		# adrenaline 存的是剩余秒数（最多 ADRENALINE_TIME 秒），按窗口长度归一才落进 0..1。
		"adrenaline": clampf(adrenaline / ADRENALINE_TIME, 0.0, 1.0),
		"breath": breath,
	}


# ================================================================ 压制

## 子弹掠过、命中或爆炸震到时调用。from_pos 是火力来源，HUD 据此画威胁方位。
func add_suppression(amount: float, from_pos := Vector3.ZERO) -> void:
	if amount <= 0.0 or not is_alive():
		return
	suppression = minf(100.0, suppression + amount)
	_suppression_delay = 0.6
	if from_pos != Vector3.ZERO:
		_suppression_source = from_pos


func _update_suppression(delta: float) -> void:
	_suppression_delay = maxf(0.0, _suppression_delay - delta)
	if _suppression_delay <= 0.0:
		suppression = maxf(0.0, suppression - SUPPRESS_DECAY * delta)


func suppression_source() -> Vector3:
	return _suppression_source


func suppression_ratio() -> float:
	return clampf(suppression / 100.0, 0.0, 1.0)


func _camera_sway() -> Vector2:
	var sway := Vector2.ZERO
	if stamina < 40.0:
		# 体力越低晃幅越大，频率压得很低，像举枪久了手臂发飘。
		var low := clampf((40.0 - stamina) / 40.0, 0.0, 1.0)
		var amp := 0.006 + low * 0.026
		sway.x += sin(_fx_time * TAU * 0.55) * amp
		sway.y += cos(_fx_time * TAU * 0.37) * amp * 0.8
	if pain > 30.0:
		# 疼痛抖动频率略高于体力晃动，幅度再叠一层。
		var hurt := clampf((pain - 30.0) / 70.0, 0.0, 1.0)
		var amp := 0.003 + hurt * 0.017
		sway.x += sin(_fx_time * TAU * 0.7) * amp
		sway.y += sin(_fx_time * TAU * 0.9 + 1.3) * amp * 0.7
	var arm_hurt := arm_severity()
	if arm_hurt > 0.0:
		# 手臂失力后枪口端不住：频率比疼痛低、幅度更大，像手在发抖。
		var amp := ARM_SWAY_AMP * arm_hurt
		sway.x += sin(_fx_time * TAU * 0.45) * amp
		sway.y += sin(_fx_time * TAU * 0.33 + 0.9) * amp * 0.85
	if suppression > 10.0:
		# 被火力压住时的高频抖动：频率明显高于疼痛，越压制越端不稳枪。
		var pressed := clampf((suppression - 10.0) / 90.0, 0.0, 1.0)
		var amp := 0.004 + pressed * 0.022
		sway.x += sin(_fx_time * TAU * 7.0) * amp
		sway.y += sin(_fx_time * TAU * 9.3 + 0.7) * amp * 0.7
	# 姿态对精度的影响走这里：散布本身在 weapon_controller.gd（禁改），
	# 玩家侧能改的是相机晃动——蹲下按 crouch_amount 平滑压到 0.6，
	# 侧身开镜时枪身贴墙略稳一点（0.95）。站姿、腰射侧身保持 1.0，不碰原有平衡。
	var stance_mult := lerpf(1.0, CROUCH_SWAY_MULT, crouch_amount)
	if weapon != null and weapon.is_aiming() and lean_ratio() > 0.5:
		stance_mult *= LEAN_AIM_SWAY_MULT
	return sway * stance_mult


# ================================================================ 医疗

## 这一支药能不能用在这个部位上：能用返回 ""，不能用返回给玩家看的那句话。
## 医疗菜单把它直接写在药名后面，玩家不用点了才知道白费。
func medical_blocked_reason(item_id: String, zone := "") -> String:
	if not is_alive() or downed:
		return "当前无法治疗"
	if healing:
		return "正在治疗"
	var item := Items.consumable(item_id)
	if item.is_empty():
		return "不是医疗品"
	if GameState.item_count(item_id) <= 0:
		return "没有库存"
	if not is_hardcore():
		return ""
	if bool(item.get("morphine", false)) and _morphine_od > 0.0:
		return "心跳已失控 — 这时不能再打吗啡"
	var stop_bleed := bool(item.get("stop_bleed", false))
	var fix := bool(item.get("fix_fracture", false))
	# 止血类不拦「没有出血」：没伤口照样能包扎，只是白花一件物品（收益在 _finish_medical 结算）。
	# 这里只剩「出血在别的部位」这条选错部位的提示，不是「不能用药」。
	if stop_bleed and bleeding and zone != "" and bleed_zone != "" and zone != bleed_zone:
		return "出血不在此部位"
	# 纯固定类（夹板）同样不拦「没有骨折」：无伤也能固定，只是没有收益。
	# 剩下的只有一条结构性限制——夹板只能绑四肢。急救包不接骨，不在此列。
	var pure_fix := fix and not item.has("heal") and not item.has("blood") \
			and not item.has("stop_pain") and not item.has("stop_bleed")
	if pure_fix:
		if zone != "" and not is_limb_zone(zone):
			return "夹板只能固定四肢"
		if zone != "" and fracture_zone != "" and zone != fracture_zone:
			return "骨折不在此部位"
	return ""


## 结算一次医疗物品。库存不足、已死亡、倒地或正在治疗时返回 false。
## zone 是医疗菜单选中的部位：给了就只治这一段（出血点、骨折点要对得上）。
## 没有伤也能用：无出血/无骨折照样走完读条、扣掉物品，只是拿不到收益，不报错。
func use_medical(item_id: String, zone := "") -> bool:
	# 倒地时 is_alive() 仍为真（HP 被抬到 1 以上给 HUD 用），所以倒地要单独挡：
	# 否则倒地状态下还能吃药，吗啡过量判定会被重新播种一轮计数。
	if not is_alive() or downed or healing:
		return false
	var item := Items.consumable(item_id)
	if item.is_empty():
		return false
	# 手雷/烟雾弹也在消耗品表里，但没有医疗字段，不能当药吃。
	if not (item.has("heal") or item.has("blood") or item.has("stop_bleed")
			or item.has("fix_fracture") or item.has("stop_pain")
			or item.has("adrenaline") or item.has("pain_block")
			or item.has("stamina")):
		return false
	if GameState.item_count(item_id) <= 0:
		return false
	if not is_hardcore():
		if _non_hardcore_heal_gain(item_id, item) <= 0.0:
			heal_failed.emit("当前模式不需要这个")
			return false

	# 已经心动过速时再打一支吗啡，只会把 6 秒倒计时重新拉满，
	# 变成"越打越久才倒地"的僵持——直接拒绝，过量必须要么倒地要么等窗口清空。
	if bool(item.get("morphine", false)) and _morphine_od > 0.0:
		heal_failed.emit("心跳已失控 — 这时不能再打吗啡")
		return false
	# 部位对不上就别浪费这支药：菜单会把同样的原因写在按钮上。
	var blocked := medical_blocked_reason(item_id, zone)
	if blocked != "":
		heal_failed.emit(blocked)
		return false

	# 只登记 pending，库存等进度条走完才在 _finish_medical 里扣除：
	# 被打断或取消时物品仍留在背包。
	_pending_medical = item.duplicate(true)
	_pending_medical_id = item_id
	_pending_medical_zone = zone
	healing = true
	# 每种药有自己的使用时长：止痛药最快，夹板最慢。数据没配就退回默认 2 秒。
	_healing_total = maxf(0.1, float(item.get("use_time", HEAL_TIME)))
	_healing = _healing_total
	# 每种药可以自带用药期移速：能量饮料边灌边走，比包扎（0.25）快但明显拖沓。
	_healing_move_mult = float(item.get("use_move_mult", HEAL_MOVE_MULT))
	Sfx.play("reload_in", -7.0, 1.15)
	return true


## 按"先止血、再固定、再止痛"的优先级自动用药。
## 包扎/接骨都只是处置伤口，不补血容量，所以这里没有「补血」一档。
func auto_heal() -> bool:
	if not is_alive():
		return false
	if downed:
		heal_failed.emit("倒地中不能包扎")
		return false
	if healing:
		heal_failed.emit("正在包扎")
		return false
	if not is_hardcore():
		if blood >= MAX_BLOOD:
			heal_failed.emit("生命已满")
			return false
		if use_medical("medkit") or use_medical("bloodbag") or use_medical("bandage"):
			return true
		heal_failed.emit("没有可用的医疗品")
		return false

	if bleeding:
		if use_medical("bandage") or use_medical("medkit"):
			return true
	if fracture:
		if use_medical("splint"):
			return true
	if pain > 50.0 and use_medical("painkiller"):
		return true

	if bleeding or fracture or pain > 50.0:
		heal_failed.emit("没有可用的医疗品")
	else:
		heal_failed.emit("没有需要处理的伤")
	return false


func _update_healing(delta: float) -> void:
	if not healing:
		return
	_healing = maxf(0.0, _healing - delta)
	if _healing <= 0.0:
		_finish_medical()


## 普通模式下这笔医疗品能回多少血容量（cc）。
func _non_hardcore_heal_gain(item_id: String, item: Dictionary) -> float:
	var gain := float(item.get("heal", 0.0)) + float(item.get("blood", 0.0))
	match item_id:
		"medkit":
			gain += 2000.0
		"bandage":
			gain += 800.0
	return gain


## 进度条走完才把药效真正应用到玩家身上。
func _finish_medical() -> void:
	healing = false
	_healing = 0.0
	_healing_total = 0.0
	_healing_move_mult = HEAL_MOVE_MULT
	# 拷一份再改：库存表里的条目是 const 字典，直接写它会报只读。
	var item: Dictionary = _pending_medical.duplicate(true)
	var item_id := _pending_medical_id
	var zone := _pending_medical_zone
	_pending_medical = {}
	_pending_medical_id = ""
	_pending_medical_zone = ""
	if item.is_empty():
		return
	# 读条期间库存可能被其它系统改动；没货就不结算药效。
	if GameState.item_count(item_id) <= 0:
		heal_failed.emit("医疗品已不在背包")
		return
	# 从库存里挑「最破」的那一件：敌人掉落的残破品会先被用掉，不用玩家自己分辨。
	var dmg_tier: String = GameState.take_item_for_use(item_id)
	# 读条前登记的那份副本没有词条，这里补上：实际生效的是这一次拿出来的那一件。
	item["damage_tier"] = dmg_tier
	# 读条走完、物品真的扣掉了才算"使用医疗品"；中途取消的不记。
	GameState.daily.report("heals", 1, GameState._daily_ctx())
	GameState.career_bump("medkit", 1)
	# 从敌人身上扒下来的医疗品带损坏词条：完好/磕碰/残破按 1.0/0.55/0.2 衰减药效。
	# 出发前在部署台买的都是完好品，没有词条，倍率 1.0，行为不变。
	var effect: float = GearDamageScript.effect_mult(String(item.get("damage_tier", "")))
	if not is_hardcore():
		# 普通模式只补血：急救包/绷带也按固定量回复，血袋按自带血量回复。
		var simple_gain := _non_hardcore_heal_gain(item_id, item) * effect
		blood = minf(MAX_BLOOD, blood + simple_gain)
		heal_used.emit(String(item.get("name", item_id)))
		return
	# 血袋补的是大剂量血容量。
	var blood_gain: float = float(item.get("blood", 0)) * effect
	if blood_gain > 0.0:
		blood = minf(MAX_BLOOD, blood + blood_gain)
	# 止血按分级：绷带只能处理渗血、把喷血压弱；止血粉压到喷血；止血带/急救包连动脉一起止。
	# 标了部位时只认那一段的伤口：左腿在喷血，对右臂撒止血粉没有意义。
	var wound_here := zone == "" or bleed_zone == "" or zone == bleed_zone
	if bool(item.get("stop_bleed", false)) and bleeding and wound_here:
		var stop_tier := int(item.get("stop_tier", 1))
		# 止血比例也按损坏档打折：残破绷带压不住那么干净的伤口。
		var stop_ratio := float(item.get("bleed_stop_ratio", 1.0)) * effect
		if bleed_tier <= stop_tier:
			bleeding = false
			bleed_tier = 0
			bleed_zone = ""
			bleed_rate = 1.0
		else:
			bleed_rate = maxf(0.0, bleed_rate * (1.0 - stop_ratio))
			# 压到 0.25 以下视为已止住，免得玩家被一条几乎不掉血的伤口永久拖着。
			if bleed_rate <= 0.25:
				bleeding = false
				bleed_tier = 0
				bleed_zone = ""
				bleed_rate = 1.0
	# 夹板只固定点中的那条腿/那只手。
	var bone_here := zone == "" or fracture_zone == "" or zone == fracture_zone
	if bool(item.get("fix_fracture", false)) and fracture and bone_here:
		fracture = false
		fracture_zone = ""
		# 夹板固定后清零累计腿伤，否则下次擦伤会立刻再次骨折。
		_leg_damage_total = 0.0
	# 夹板刚绑好腿还发麻：7 秒内降速且不能冲刺（使用结束后才开始计时）。
	var recovery := float(item.get("splint_recovery", 0.0)) * effect
	if recovery > 0.0:
		splint_debuff = maxf(splint_debuff, recovery)
	if bool(item.get("stop_pain", false)):
		pain = 0.0
	# 止血带：彻底止血之外还锁住肢体 4 秒（开火/冲刺禁用，移速略降）。
	var lock := float(item.get("limb_lock", 0.0)) * effect
	if lock > 0.0:
		limb_lock = maxf(limb_lock, lock)
	# 吗啡：7 秒完全无痛，且不进 HUD。记账在窗口内超过两支就过量。
	var block := float(item.get("pain_block", 0.0)) * effect
	if block > 0.0:
		pain_block = maxf(pain_block, block)
		pain = 0.0
	if bool(item.get("morphine", false)):
		_register_morphine_dose()
	# 肾上腺素不治病，只开一个 15 秒的加速窗口；重复使用只刷新时长，不叠加。
	if bool(item.get("adrenaline", false)):
		adrenaline = ADRENALINE_TIME
	# 能量饮料：直接补体力，不碰生命/流血，也没有药效后遗症。
	var stamina_gain := float(item.get("stamina", 0.0))
	if stamina_gain > 0.0:
		stamina = minf(max_stamina, stamina + stamina_gain)
		_stamina_delay = STAMINA_DELAY
	# 副作用：真实药品不是纯增益。血压/心率的短期偏移与失血加速各自按秒衰减，
	# 药效越猛副作用越明显（数据在 items.gd 的医疗条目里配）。
	var side_bp := float(item.get("side_bp", 0.0))
	if not is_zero_approx(side_bp):
		_side_bp = clampf(_side_bp + side_bp, -60.0, 60.0)
		_side_bp_left = maxf(_side_bp_left, float(item.get("side_time", 40.0)))
	var side_bpm := float(item.get("side_bpm", 0.0))
	if not is_zero_approx(side_bpm):
		_side_bpm = clampf(_side_bpm + side_bpm, -50.0, 70.0)
		_side_bpm_left = maxf(_side_bpm_left, float(item.get("side_time", 40.0)))
	var side_bleed := float(item.get("side_bleed", 0.0))
	if side_bleed > 0.0:
		_side_bleed = clampf(_side_bleed + side_bleed, 0.0, 2.0)
		_side_bleed_left = maxf(_side_bleed_left, float(item.get("side_bleed_time", 25.0)))
	# 药物过量的钝痛：有些药停药后反而更疼，pain 会回弹到这一截。
	var rebound := float(item.get("side_rebound_pain", 0.0))
	if rebound > 0.0:
		pain = clampf(pain + rebound, 0.0, 100.0)
	heal_used.emit(String(item.get("name", item_id)))


## 中弹/爆炸/主动取消会打断治疗：进度条清空、药效不结算，库存未扣除所以物品还在。
func interrupt_healing(reason := "治疗被打断") -> void:
	if not healing:
		return
	healing = false
	_healing = 0.0
	_healing_total = 0.0
	_healing_move_mult = HEAL_MOVE_MULT
	_pending_medical = {}
	_pending_medical_id = ""
	_pending_medical_zone = ""
	heal_failed.emit(reason)


## 治疗进度 0..1，HUD 只在 healing 期间画进度条。
func heal_progress() -> float:
	if not healing or _healing_total <= 0.0:
		return 0.0
	return clampf(1.0 - _healing / _healing_total, 0.0, 1.0)


# ================================================================ 受击

## 玩家受击的唯一入口：先打断包扎，再走盾牌与插板的概率格挡，没挡下才累计疼痛、
## 断腿判定与出血，最后把伤害交给 take_damage。
## 被挡下的命中提前返回，不产生疼痛和出血；from_dir 是子弹来向，缺省按挡不住处理。
func take_hit(amount: float, part: String, ammo_id := "", armor_part := "", from_dir := Vector3.ZERO) -> void:
	# 被命中（哪怕被护甲挡下）都会打断包扎，玩家不能边挨打边打药。
	interrupt_healing()
	# 盾牌挡在护甲前面：正面锥角内整发吃掉并扣盾耐久，侧后照常走护甲流程。
	# from_dir 是"子弹来的方向"（击中点指向射手）；调用方不传时按挡不住处理。
	if equipment != null and equipment.try_block_shield(from_dir, ammo_id, amount):
		return
	# 护甲不是减伤，而是按概率整发挡下。PVP 会带上真实弹种和精确插板部位，
	# 让穿甲弹/空尖弹的 armor_pen 以及胸/背/侧板真正参与判定。
	var loadout := GameState.player_loadout
	var cover_part := armor_part if armor_part != "" else part
	if loadout.covers(cover_part):
		if randf() < Loadout.block_chance(loadout.level_for(cover_part), ammo_id):
			# 挡下也会消耗插板耐久；面罩挡脸会累积裂痕。
			loadout.register_block(cover_part, amount)
			return

	if not is_hardcore():
		# 普通模式跳过疼痛/骨折/随机出血，护甲挡完直接进单一血条结算。
		# 传原始部位名，让 take_damage 能复用 _is_head_part 识别头与头盔别名。
		_bleed_roll_done = true
		take_damage(amount, false, part)
		_bleed_roll_done = false
		return

	# 只有真正打穿的命中才留下疼痛和后遗症。
	var on_head := _is_head_part(part)
	var zone := _zone_for_part(part)
	if pain_block <= 0.0:
		pain = minf(100.0, pain + amount * 0.8 * (1.5 if on_head else 1.0))

	# 敌人走 Loadout.resolve_part，传进来的是胸/大腿/膝等细部位；
	# 武器控制器也可能传 head/legs/torso，两套命名都要认。
	var on_legs := _is_leg_part(part)
	if on_legs:
		_leg_damage_total += amount
		if amount > 40.0 or _leg_damage_total > 80.0:
			fracture = true
			fracture_zone = zone

	# 任何部位被打穿都可能出血，头部/躯干概率更高、四肢低一些；
	# 伤害越大越容易打穿血管。被护甲挡下的那发在上面已经 return，不会触发。
	if amount > 0.0:
		var bleed_chance := 0.11
		if on_head:
			bleed_chance = 0.30
		elif part == "torso" or cover_part == "torso" \
				or part in Loadout.TORSO_PLATE_PARTS \
				or cover_part in Loadout.TORSO_PLATE_PARTS:
			# 躯干整体（胸/腹/背/肩/侧）都是大血管密集区；分部位后不能只认胸背。
			bleed_chance = 0.22
		elif on_legs:
			bleed_chance = 0.14
		bleed_chance = clampf(bleed_chance * (0.55 + amount / 45.0), 0.05, 0.62)
		if randf() < bleed_chance:
			_start_bleeding(amount, zone)

	_bleed_roll_done = true
	take_damage(amount, false, zone)
	_bleed_roll_done = false


## 开始/加重失血。分级由伤害量和部位决定：渗血 14、喷血 38、动脉 95 cc/秒。
func _start_bleeding(amount: float, zone := "") -> void:
	var tier := 1
	if amount >= 40.0 or zone == "thorax" or zone == "abdomen":
		tier = 2
	if amount >= 60.0 and (zone == "thorax" or zone == "abdomen") and randf() < 0.35:
		tier = 3
	if tier < bleed_tier:
		return
	if tier > bleed_tier:
		bleed_rate = 1.0
	bleed_tier = tier
	bleed_zone = zone
	bleeding = true


func _is_head_part(part: String) -> bool:
	return part == "head" or part in Loadout.HELMET_PARTS


func _is_leg_part(part: String) -> bool:
	return part == "legs" or part == "thighs" or part == "knees"


func _is_arm_part(part: String) -> bool:
	# 武器控制器传 {"arms"}，敌人按插板体系传 {"upper_arms"}；肩部算躯干不算手。
	return part == "arms" or part == "upper_arms"


## 部位名归到哪条肢体：手/腿各一条，左右共用；头和躯干不吃这一层。
func limb_kind_for(part: String) -> String:
	if _is_arm_part(part):
		return "arm"
	if _is_leg_part(part):
		return "leg"
	return ""


## 0 = 完好，0.5 = 掉到一半以下，1.0 = 归零。
## 分两档而不是一刀切，否则 49 点和 1 点手感完全一样，玩家看不出自己在恶化。
func limb_severity(value: float) -> float:
	if value <= 0.0:
		return 1.0
	if value <= LIMB_MAX * 0.5:
		return 0.5
	return 0.0


func arm_severity() -> float:
	return limb_severity(limb_arm)


func leg_severity() -> float:
	return limb_severity(limb_leg)


## 扣肢体血：按伤害折算。被插板挡下的命中在 take_hit 里已经提前 return，不会走到这里。
func damage_limb(kind: String, amount: float) -> void:
	if not is_hardcore():
		return
	if kind == "" or amount <= 0.0:
		return
	var loss := amount * LIMB_HIT_SCALE
	if kind == "arm":
		limb_arm = maxf(0.0, limb_arm - loss)
	elif kind == "leg":
		limb_leg = maxf(0.0, limb_leg - loss)


## ignore_invincible：越界判叛徒这类"规则惩罚"必须无视无敌/作弊面板，
## 否则计时读完玩家还活着，看起来就是"越界不死"的 bug。
func take_damage(amount: float, ignore_invincible := false, zone := "") -> void:
	if not is_alive():
		return
	took_damage_session = true
	if GameState.test_invincible and not ignore_invincible:
		return
	# 训练合同（前 4 张）零死亡：给受击反馈，但不扣血、不流血、不进倒地。
	if GameState.career_training_safe() and not ignore_invincible:
		damaged.emit(amount)
		GamepadSupport.pulse("hurt")
		return
	# 手雷等直接走 take_damage 的伤害同样打断治疗。
	interrupt_healing()
	# 挨打也会震掉测距仪的读条：被打断的测距仪没有新读数。
	if equipment != null:
		equipment.interrupt_measure("hit")
	if not is_hardcore():
		# 普通模式：单一血条，仅头部命中额外 ×0.3（最终 ×1.3），其余部位 ×1.0。
		var hit_mult := 1.3 if _is_head_part(zone) else 1.0
		GamepadSupport.pulse("hurt")
		Sfx.play_hurt(clampf(amount / 60.0, 0.15, 1.0))
		blood = maxf(0.0, blood - amount * BLOOD_PER_DAMAGE * hit_mult)
		damage_serial += 1
		damaged.emit(amount)
		if blood <= 0.0:
			_die()
		return
	if downed:
		# 已经倒地：只掉倒地血量，不碰 HP 和血容量。
		# 否则倒下的瞬间血就流干，"刚晕就死"，救治和三十秒倒计时都没意义。
		damaged.emit(amount)
		downed_hp = maxf(0.0, downed_hp - amount * 1.6)
		if downed_hp <= 0.0:
			_die()
		return
	# 伤害落点：没传部位（爆炸/摔落）就按人体投影随机。
	var hit_zone := zone if zone != "" else _random_zone()
	# 爆炸/摔落没有部位信息，按伤害量单独滚一次失血。
	if not _bleed_roll_done and amount >= 18.0 and not bleeding:
		if randf() < clampf(0.08 + amount / 160.0, 0.08, 0.45):
			_start_bleeding(amount, hit_zone)
	# 挨打给一次重振：护甲挡下来的也会震（挡下的那一瞬间才是最重要的反馈）。
	GamepadSupport.pulse("hurt")
	# 受击音：按伤害量给轻重，重伤才叠闷哼。走 take_damage 这一个出口，不会和 take_hit 双播。
	Sfx.play_hurt(clampf(amount / 60.0, 0.15, 1.0))
	# 唯一的伤害出口：先扣部位耐久，再按部位倍率换算成失血。
	var zone_mult: float = float(PART_DAMAGE_MULT.get(hit_zone, 1.0))
	_damage_part(hit_zone, amount * zone_mult)
	if not is_alive():
		damaged.emit(amount)
		return
	blood = maxf(0.0, blood - amount * BLOOD_PER_DAMAGE * zone_mult)
	damage_serial += 1
	damaged.emit(amount)
	# 休克判定：血压掉到临界以下（或血容量低于 52%）时再挨打有概率晕倒。
	var shock := systolic_bp() < BP_DOWNED or blood < MAX_BLOOD * DOWNED_BLOOD_RATIO
	if shock:
		# downed_disabled 只给自检用：冒烟测试里会被反复打伤，
		# 35% 的随机倒地会把"肢体血量"这类断言搅成随机失败。
		if not downed_disabled and randf() < DOWNED_CHANCE:
			_enter_downed()
			return
	if blood <= 0.0 or systolic_bp() < BP_DEATH:
		_die()


## 进入倒地：转为独立倒地血量 + 三十秒倒计时，画面压暗并起近景模糊。
func _enter_downed() -> void:
	if downed:
		return
	# 倒地即清空吗啡记账：醒过来是"新的一轮"，不会因为上一轮的两支继续算过量。
	_morphine_hits.clear()
	_morphine_od = 0.0
	_morphine_beat = 0.0
	downed = true
	_slide.stop()
	downed_hp = DOWNED_HP_MAX
	downed_life = DOWNED_LIFE
	# 倒地时血容量不能归零：is_alive() 还要为真，否则 HUD 会按死亡结算。
	blood = maxf(1.0, blood)
	healing = false
	_healing = 0.0
	_pending_medical = {}
	_pending_medical_id = ""
	_pending_medical_zone = ""
	throwing = false
	_throw_charging = false
	if _downed_rect != null:
		_downed_rect.color = Color(0.02, 0.02, 0.03, 0.34)
	# 近景景深全糊：不写 shader 也能得到"眼睛对不上焦"的效果。
	_set_downed_blur(true)
	downed_changed.emit(true)
	# 进倒地就先把"救不了自己"的原因说清楚：等玩家按了 F 才提示太晚。
	if Net.online():
		defib_failed.emit("倒地 — 多人模式不能自救，等队友拉你")
	elif _defib_capacity() <= 0:
		defib_failed.emit("倒地 — 没有心脏起搏器，倒地时间耗尽就阵亡")


## 倒地模糊的开关。Camera3D.attributes 默认是 null，必须先补一个实例，
## 否则每一处 dof_blur_near_* 赋值都会报 "on a base object of type 'null instance'"。
func _set_downed_blur(active: bool) -> void:
	if camera == null:
		return
	if camera.attributes == null:
		camera.attributes = CameraAttributesPractical.new()
	camera.attributes.dof_blur_near_enabled = active
	if active:
		camera.attributes.dof_blur_near_distance = 0.9
		camera.attributes.dof_blur_near_transition = 2.4
		camera.attributes.dof_blur_amount = 0.12


## 退出倒地（被救起或自救）。revive_health 是爬起来后的血量。
func _leave_downed(revive_health := 30.0) -> void:
	if not downed:
		return
	downed = false
	downed_life = 0.0
	downed_hp = 0.0
	# 旧参数是"起来后多少 HP"，换算成血容量：30 HP ≈ 1500cc。
	blood = clampf(revive_health * BLOOD_PER_DAMAGE, 1.0, MAX_BLOOD)
	# 血容量给个下限，否则刚爬起来又立刻满足倒地条件。
	blood = maxf(blood, MAX_BLOOD * 0.34)
	if _downed_rect != null:
		_downed_rect.color = Color(0.02, 0.02, 0.03, 0.0)
	_set_downed_blur(false)
	# 还原倒地姿态：眼高、俯仰、趴地的身体和收起的枪都要一起复原。
	_restore_downed_pose()
	downed_changed.emit(false)
	# "从倒地中恢复"：不管是被队友拉起还是自己用电击器，都算一次。
	GameState.daily.report("downs_survived", 1, GameState._daily_ctx())


## 由外部（队友救治、起搏器自救）调用。
func revive_from_downed(revive_health := 30.0) -> void:
	_close_defib_minigame()
	_leave_downed(revive_health)


## 倒地时按 F 尝试用电击器自救。只在单机（清剿 / 死亡竞赛 / 训练场）生效：
## 带了一件就这一趟三次电击、六十秒冷却；没带就等倒地时间耗尽。
## 联机（合作 / PVP）不给自救——多人里自救会让"队友拉人"失去意义。
func _try_self_revive() -> void:
	GameState.career_bump("self_revives", 1)
	if not downed or _defib_game != null:
		return
	# 多人（合作 / PVP）一律不给自救：否则四个人各带一件起搏器，
	# 倒地等于无敌三十秒，队友救治这条玩法直接被废掉。
	if Net.online():
		defib_failed.emit("多人模式不能自救 — 等队友过来拉你")
		return
	if _defib_capacity() <= 0:
		defib_failed.emit("没有心脏起搏器")
		return
	if defib_charges <= 0:
		defib_failed.emit("起搏器电量用尽 — 这趟已经电过 %d 次" % DEFIB_CHARGES)
		return
	if defib_cooldown > 0.0:
		defib_failed.emit("起搏器冷却中 %.0f 秒" % defib_cooldown)
		return
	_open_defib_minigame()


## 这一趟最多能电几次：背包里没有起搏器就是 0。
func _defib_capacity() -> int:
	return DEFIB_CHARGES if GameState.item_count(DEFIB_ITEM_ID) > 0 else 0


## 部署/开局时按最终库存刷满充能。换枪、捡枪这类中途动作不会调用它，
## 所以救过一次之后不会因为换枪白白补回次数。
func refresh_defib() -> void:
	defib_charges = _defib_capacity()
	defib_cooldown = 0.0


## 新小局/重生时按当前结算面板选好的携带量刷新投掷物与支援标记弹。
## 结算面板只改 GameState.deployed_throwables / support_carry_by_type，
## 不重读一次的话上一局花掉的支援弹和手雷计数会一直是旧的。
func reset_round_supplies() -> void:
	_support_init = false
	_support_left.clear()
	grenades = GameState.item_count("grenade")
	_ensure_support_left()


func _open_defib_minigame() -> void:
	_defib_layer = CanvasLayer.new()
	_defib_layer.layer = 101
	add_child(_defib_layer)
	_defib_game = DownedMinigameScript.new()
	_defib_layer.add_child(_defib_game)
	_defib_game.connect("succeeded", _on_defib_success)


func _on_defib_success() -> void:
	defib_charges = maxi(0, defib_charges - 1)
	defib_cooldown = 60.0
	revive_from_downed(35.0)


func _close_defib_minigame() -> void:
	if _defib_game != null and is_instance_valid(_defib_game):
		_defib_game.queue_free()
	_defib_game = null
	if _defib_layer != null and is_instance_valid(_defib_layer):
		_defib_layer.queue_free()
	_defib_layer = null


func _update_downed(delta: float) -> void:
	if not downed:
		return
	defib_cooldown = maxf(0.0, defib_cooldown - delta)
	downed_life = maxf(0.0, downed_life - delta)
	# 倒地血量：基础值保证三十秒走完，失血越多流得越快。
	var lost := clampf(1.0 - blood / MAX_BLOOD, 0.0, 1.0)
	downed_hp = maxf(0.0, downed_hp - (DOWNED_DRAIN + lost * DOWNED_DRAIN_BLEED) * delta)
	if _downed_rect != null:
		var t := 1.0 - downed_life / DOWNED_LIFE
		_downed_rect.color.a = lerpf(0.34, 0.64, clampf(t, 0.0, 1.0))
	_update_heartbeat(delta)
	_update_downed_pose(delta)
	if downed_life <= 0.0 or downed_hp <= 0.0:
		_die()


## 倒地不是"站着不能动"：眼睛压到贴地高度（0.18 米），身体整个扑倒趴在
## 地面上。只在倒地期间写，起身时由 _restore_downed_pose 还原。
func _update_downed_pose(delta: float) -> void:
	if camera == null:
		return
	var k := clampf(delta * 6.0, 0.0, 1.0)
	head.position.y = lerpf(head.position.y, DOWNED_EYE_HEIGHT, k)
	head.rotation.z = lerpf(head.rotation.z, DOWNED_ROLL, k)
	camera.rotation.z = lerpf(camera.rotation.z, -DOWNED_ROLL * 0.45, k)
	# 枪已经脱手：不收起的话，贴地的镜头里会横着一杆枪，还能挡住地面。
	if weapon != null and weapon.visible:
		weapon.visible = false
	_update_downed_body(k)


## 身体扑倒：绕 X 轴 -90 度把人放平，再整体前移让头落在相机脚下，
## 这样第一人称低头看到的是自己趴在地上的躯干和腿，而不是一个立着的方块。
## 蹲姿时留下的折叠腿在这里一并摊平。
func _update_downed_body(k: float) -> void:
	if body == null:
		return
	body.rotation.x = lerpf(body.rotation.x, -PI * 0.5, k)
	body.rotation.z = lerpf(body.rotation.z, 0.0, k)
	body.position.y = lerpf(body.position.y, DOWNED_PRONE_LIFT, k)
	body.position.z = lerpf(body.position.z, DOWNED_PRONE_FORWARD, k)
	if _body_torso != null:
		_body_torso.rotation.x = lerpf(_body_torso.rotation.x, 0.0, k)
		_body_torso.rotation.z = lerpf(_body_torso.rotation.z, 0.0, k)
		_body_torso.position.y = lerpf(_body_torso.position.y, 0.0, k)
	if _body_legs != null:
		_body_legs.position.y = lerpf(_body_legs.position.y, 0.0, k)
		_body_legs.rotation.z = lerpf(_body_legs.rotation.z, 0.0, k)
	for hip in _body_hips:
		hip.rotation.x = lerpf(hip.rotation.x, 0.0, k)
	for knee in _body_knees:
		knee.rotation.x = lerpf(knee.rotation.x, 0.0, k)
	for foot in _body_feet:
		foot.rotation.x = lerpf(foot.rotation.x, 0.0, k)


## 起身时把倒地改过的东西一次性还原。重复调用是安全的。
func _restore_downed_pose() -> void:
	if head != null:
		head.position.y = STAND_EYE
		head.rotation.z = 0.0
	if camera != null:
		camera.rotation.z = 0.0
	if body != null:
		body.rotation = Vector3.ZERO
		body.position = Vector3.ZERO
		if _body_torso != null:
			_body_torso.rotation = Vector3.ZERO
			_body_torso.position = Vector3.ZERO
		if _body_legs != null:
			_body_legs.rotation = Vector3.ZERO
			_body_legs.position = Vector3.ZERO
		for hip in _body_hips:
			hip.rotation = Vector3.ZERO
		for knee in _body_knees:
			knee.rotation = Vector3.ZERO
		for foot in _body_feet:
			foot.rotation = Vector3.ZERO
	if weapon != null:
		weapon.visible = true


## 心跳：倒计时越少跳得越快越响。玩家看不到秒数，只能靠这个判断还剩多久。
func _update_heartbeat(delta: float) -> void:
	_heart_beat_timer -= delta
	if _heart_beat_timer > 0.0:
		return
	var t := clampf(1.0 - downed_life / DOWNED_LIFE, 0.0, 1.0)
	_heart_beat_timer = lerpf(HEART_BEAT_SLOW, HEART_BEAT_FAST, t)
	Sfx.play("heartbeat", lerpf(-15.0, -5.0, t), 1.0)


## 队友救治：靠近倒地的替身、按住 F 三秒把人拉起来。
## 进度写在替身身上，队友和对手都能看到"有人在救"。
func _update_revive(delta: float) -> void:
	if downed or not Net.online():
		_clear_revive()
		return
	var target := _find_downed_teammate()
	if target == null or not Input.is_action_pressed("interact") or not is_on_floor():
		_clear_revive()
		return
	revive_target = target
	revive_progress = minf(REVIVE_TIME, revive_progress + delta)
	target.set("revive_progress", revive_progress / REVIVE_TIME)
	if revive_progress >= REVIVE_TIME:
		var peer := int(target.get("peer_id"))
		_clear_revive()
		_request_revive(peer)


## 救治请求要走联机运行时；Net 这个 autoload 是管理器，运行时是场景里的节点。
func _request_revive(peer: int) -> void:
	var runtime := get_tree().get_first_node_in_group("net_runtime")
	if runtime != null and runtime.has_method("request_revive"):
		runtime.call("request_revive", peer)
		GameState.daily.report("revives", 1, GameState._daily_ctx())


func _find_downed_teammate() -> Node3D:
	# PVP/死亡竞赛是个人对抗，没有队友：不能把倒地对手当队友救起（纯 PvP 无阵营）。
	if Net.online() and (Net.game_mode == "pvp" or Net.game_mode == "deathmatch"):
		return null
	for node in get_tree().get_nodes_in_group("remote_players"):
		if not is_instance_valid(node):
			continue
		if node.get("downed") != true or node.get("dead") == true:
			continue
		var body := node as Node3D
		if body == null:
			continue
		if global_position.distance_to(body.global_position) <= REVIVE_RANGE:
			return body
	return null


func _clear_revive() -> void:
	if revive_target != null and is_instance_valid(revive_target):
		revive_target.set("revive_progress", 0.0)
	revive_target = null
	revive_progress = 0.0


## 死亡竞赛重生：清掉全部伤情/失血/致盲并回到指定点，不重建玩家对象。
func revive_at(pos: Vector3) -> void:
	took_damage_session = false
	blood = MAX_BLOOD
	bleeding = false
	bleed_tier = 0
	bleed_zone = ""
	bleed_rate = 1.0
	damage_serial = 0
	_reset_parts()
	downed = false
	downed_life = 0.0
	downed_hp = 0.0
	# 起搏器是每局限量的临时资源，重生就补满；带没带仍然看背包。
	defib_charges = _defib_capacity()
	defib_cooldown = 0.0
	_close_defib_minigame()
	if _downed_rect != null:
		_downed_rect.color = Color(0.02, 0.02, 0.03, 0.0)
	_set_downed_blur(false)
	# 重生可能直接从倒地状态跳过来（没有走 _leave_downed），姿态也要复位。
	_restore_downed_pose()
	fracture = false
	fracture_zone = ""
	_leg_damage_total = 0.0
	_reset_parts()
	bleeding = false
	bleed_tier = 0
	bleed_zone = ""
	bleed_rate = 1.0
	splint_debuff = 0.0
	limb_lock = 0.0
	pain_block = 0.0
	_morphine_hits.clear()
	_morphine_od = 0.0
	_morphine_beat = 0.0
	pain = 0.0
	stamina = stamina_cap()
	suppression = 0.0
	_suppression_source = Vector3.ZERO
	blinded = 0.0
	_blind_total = 0.0
	_tinnitus_left = 0.0
	adrenaline = 0.0
	healing = false
	_healing = 0.0
	_pending_medical = {}
	_pending_medical_id = ""
	_pending_medical_zone = ""
	velocity = Vector3.ZERO
	_slide.reset()
	global_position = pos
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	Sfx.set_duck(1.0)
	if _blind_rect != null:
		_blind_rect.visible = false


func _die() -> void:
	GameState.career_bump("deaths", 1)
	# 血容量必须归零：否则 is_alive() 继续为真，下一帧又触发一次 _die()。
	blood = 0.0
	bleeding = false
	bleed_tier = 0
	bleed_zone = ""
	bleed_rate = 1.0
	# 倒地中死亡（倒计时走完或被补掉）要一并清掉倒地态。
	downed = false
	downed_life = 0.0
	downed_hp = 0.0
	_close_defib_minigame()
	if _downed_rect != null:
		_downed_rect.color = Color(0.02, 0.02, 0.03, 0.0)
	_set_downed_blur(false)
	_restore_downed_pose()
	velocity = Vector3.ZERO
	_slide.reset()
	healing = false
	_healing = 0.0
	_healing_total = 0.0
	_healing_move_mult = HEAL_MOVE_MULT
	_pending_medical = {}
	_pending_medical_id = ""
	_pending_medical_zone = ""
	adrenaline = 0.0
	limb_lock = 0.0
	pain_block = 0.0
	_morphine_hits.clear()
	_morphine_od = 0.0
	_morphine_beat = 0.0
	# 死亡时取消蓄力/致盲，否则白幕会永远盖在结算界面上。
	_throw_charging = false
	throwing = false
	suppression = 0.0
	_suppression_source = Vector3.ZERO
	blinded = 0.0
	_blind_total = 0.0
	_tinnitus_left = 0.0
	Sfx.set_duck(1.0)
	if _blind_rect != null:
		_blind_rect.visible = false
		_blind_rect.color = Color(1, 1, 1, 0)
	died.emit()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func is_alive() -> bool:
	return blood > 0.0
