class_name OpticModels

## 组合瞄具（翻转式 / 叠装式）的模型装配点。
##
## **换模型的 AI 只需要改这个文件**：把 build() 里对 WeaponModel 现成部件的调用
## 换成你自己的几何即可，数据（几档、每档倍率、准星、光轴偏移）在 Optics.modes 里，
## 逻辑侧（WeaponController.adjust_zoom / effective_zoom / effective_reticle /
## effective_sight_dy）不用动。
##
## 每档需要的字段：
##   model     : 用哪套部件（holo / tube_dot / scope）
##   zoom      : 该档倍率（只有 scope 部件会用到）
##   sight_dy  : 相对主光轴的垂直偏移，>0 表示在光轴上方（叠装的红点 +0.055）
##   dz        : 沿枪管方向的前后偏移，用于把两套镜子错开避免互相穿插
##
## 坐标系：+Y 上、-Z 枪口方向、+X 枪右侧，单位米；镜筒轴线沿 Z。
## 尺寸全部按 r（镜片半径基准）等比缩放，不写死毫米数：
##   r=0.024 → 全息外框 26×22×6mm、内窗 16×12mm、3× 镜筒 34mm/95mm
##   r=0.026 → 叠装红点筒 30mm/70mm、4× 镜沿用 WeaponModel._scope 的比例
## 材质只取 WeaponModel._mat() 里已有的名字（steel / rubber / glass / tube_glass /
## holo_glass / port），不加贴图、不加新 shader。
## 面全部写进合批（b.cylinder / b.box / b.torus / b.quad），不新建节点；
## 只有玻璃与目镜镜片是独立节点（透明材质必须单独排序）。

## 翻盖镜里全息镜往前（枪口方向）让出的距离。
## 现成的 _holo_sq 机身长 60mm，而 3× 镜筒前端在 pos.z - 0.021（dz=+0.05、筒长 142mm），
## 不让的话 3× 档时物镜喇叭口会插进全息后窗框里。往前让 34mm 后两件之间留 13mm。
const HOLO_FWD := 0.034
const PIN_R := 0.003        # 铰链转轴半径（6mm 粗）
const PIN_LEN := 0.035      # 铰链转轴长度（35mm）
const RAIL_Y := 0.028       # 导轨夹座底面（机匣上沿，和 WeaponModel._rail_mount 一致）


static func build(b: WeaponModel.Batch, root: Node3D, def: WeaponDef, pos: Vector3, r: float, mode_index: int = 0) -> void:
	var modes: Array = Optics.modes_of(def.optic)
	if modes.is_empty():
		push_warning("OpticModels: %s 没有 modes 数据" % def.optic)
		return
	var hinge: Dictionary = Optics.hinge_of(def.optic)
	var build_all: bool = Optics.keeps_models(def.optic)
	var cur: int = clampi(mode_index, 0, modes.size() - 1)
	# 每档光轴在枪模局部坐标里的落点
	var centers: Array[Vector3] = []
	for m in modes:
		var mode: Dictionary = m
		centers.append(pos + Vector3(0.0, float(mode.get("sight_dy", 0.0)), float(mode.get("dz", 0.0))))
	if not hinge.is_empty():
		_build_flip(b, root, def, pos, r, modes, centers, cur, hinge)
		return
	if build_all and modes.size() >= 2:
		_build_stack(b, root, def, pos, r, modes, centers, cur)
		return
	# 兜底：没有铰链也没有叠装数据 → 只建当前档
	for idx in modes.size():
		if idx != cur:
			continue
		var mode: Dictionary = modes[idx]
		_build_part(b, root, def, centers[idx], r, String(mode.get("model", "")), false)


## 翻转式：全息在光轴上，倍镜绕右侧铰链翻出去（切档时重建模型，所以角度直接烘进几何）。
static func _build_flip(b: WeaponModel.Batch, root: Node3D, def: WeaponDef, pos: Vector3,
		r: float, modes: Array, centers: Array[Vector3], cur: int, hinge: Dictionary) -> void:
	var h_pos: Vector3 = pos + Vector3(float(hinge.get("dx", 0.0)), float(hinge.get("dy", 0.0)),
			float(hinge.get("dz", 0.0)))
	var h_ang: float = deg_to_rad(float(hinge.get("angle", -104.0)))
	# 铰链座（固定在枪上的那一半）：导轨底座 + 立柱 + 转轴
	_build_hinge_base(b, h_pos, r)
	var dims: Dictionary = _scope_dims(r, true)
	for idx in modes.size():
		var mode: Dictionary = modes[idx]
		var c: Vector3 = centers[idx]
		var mdl: String = String(mode.get("model", ""))
		if mdl == "scope":
			var is_cur: bool = idx == cur
			var spin: float = 0.0
			var center: Vector3 = c
			if not is_cur:
				# 翻出去：整支镜绕铰链转开，转轴位置不动
				spin = h_ang
				center = h_pos + _rot2(c - h_pos, h_ang)
			_scope_body(b, root, center, r, dims, spin)
			# 折叠臂：转轴 → 镜筒侧壁。两种状态都连着，翻出去才不会悬空
			_build_hinge_arm(b, h_pos, center, spin, r, float(dims["tube_r"]))
			if is_cur:
				_scope_view(root, center, dims)
			else:
				_scope_blind(b, root, center, dims)
		elif mdl == "holo":
			# 1× 档直接用 WeaponModel 现成的 EOTech 式全息（前窗大、后窗小一圈、
			# 斜置镜片、QD 扳手、电池仓），不再自己拼方框。
			# 窗中心仍在光轴上，只是整机往枪口方向让出 HOLO_FWD，给 3× 镜筒让位。
			# stack_1_6 的 1× 档不属于死亡镰刀，保持 steel 外壳；weapon_id 留空。
			WeaponModel._holo_sq(b, root, c + Vector3(0.0, 0.0, -HOLO_FWD), r, def.optic, "")
		elif mdl == "tube_dot":
			_build_tube_dot(b, root, def, c, r)
		else:
			push_warning("OpticModels: 未知部件 %s（%s）" % [mdl, def.optic])


## 上下叠装：红点在上（sight_dy>0），倍镜在下；两支镜同时挂枪上，共用一个导轨座。
static func _build_stack(b: WeaponModel.Batch, root: Node3D, def: WeaponDef, _pos: Vector3,
		r: float, modes: Array, centers: Array[Vector3], cur: int) -> void:
	var top_i: int = 0
	var bot_i: int = 1
	if float(modes[1].get("sight_dy", 0.0)) > float(modes[0].get("sight_dy", 0.0)):
		top_i = 1
		bot_i = 0
	var top_c: Vector3 = centers[top_i]
	var bot_c: Vector3 = centers[bot_i]
	var dims: Dictionary = _scope_dims(r, false)
	_build_stack_mount(b, top_c, bot_c, r, float(dims["tube_r"]))
	for idx in [top_i, bot_i]:
		var mode: Dictionary = modes[idx]
		var c: Vector3 = centers[idx]
		match String(mode.get("model", "")):
			"tube_dot":
				_build_tube_dot(b, root, def, c, r)
			"scope":
				_scope_body(b, root, c, r, dims, 0.0)
				if idx == cur:
					_scope_view(root, c, dims)
				else:
					_scope_blind(b, root, c, dims)
			"holo":
				_build_holo(b, root, def, c, r)
			_:
				push_warning("OpticModels: 未知部件 %s（%s）" % [String(mode.get("model", "")), def.optic])


## 兜底装配：单档瞄具。
static func _build_part(b: WeaponModel.Batch, root: Node3D, def: WeaponDef, c: Vector3,
		r: float, mdl: String, _scoped: bool) -> void:
	match mdl:
		"holo":
			_build_holo(b, root, def, c, r)
		"tube_dot":
			_build_tube_dot(b, root, def, c, r)
		"scope":
			var dims: Dictionary = _scope_dims(r, false)
			_scope_body(b, root, c, r, dims, 0.0)
			_scope_view(root, c, dims)
		_:
			push_warning("OpticModels: 未知部件 %s（%s）" % [mdl, def.optic])


## 倍镜筒体比例。compact = 翻转镜那支短放大镜（95mm 长、34mm 外径）；
## long = 4× ACOG 那种长镜（沿用 WeaponModel._scope 的比例）。
static func _scope_dims(r: float, compact: bool) -> Dictionary:
	# 尺寸按"开镜距离 26~37cm 时屏幕上读得出来"定：目镜镜片要接近 r（DATA 的
	# window_radius），HUD 的分划才会落在镜片里 —— 目镜圆太小，分划会捅出镜口。
	# rim = 目镜边框宽度。眼睛正对镜筒时只能看到目镜这一圈（筒身被目镜挡在后面），
	# 边框太薄整支镜就读成"一个浮在空中的细圈"，看着像镜筒是透明的。
	if compact:
		return {
			# 镜体整体放大：筒身外径 37mm → 46mm，喇叭口 48mm → 61mm，镜筒 132mm → 142mm。
			# 目镜镜片（eye_r）不动 —— 它牵着 HUD 分划落点，也是取景画面的边框。
			"tube_r": r * 0.95,     # 筒身半径 → 外径约 46mm
			"length": r * 5.9,      # 镜筒长约 142mm
			"bell_r": r * 1.27,     # 喇叭口 → 口径 61mm
			"eye_r": r * 0.92,      # 目镜镜片 → 口径 44mm（不动）
			"rim": r * 0.30,        # 目镜边框 7mm
			"ring_w": r * 0.50,     # 调焦环宽 12mm
		}
	return {
		"tube_r": r * 0.90,       # 比 _scope 的 1.06 收一圈：叠装时镜筒底要离导轨
		"length": r * 9.8,        # 255mm
		"bell_r": r * 1.30,       # 喇叭口 68mm，喇叭口不压导轨
		"eye_r": r * 0.98,        # 不动：镜片半径牵着 HUD 分划
		"rim": r * 0.26,          # 目镜边框 7mm
		"ring_w": r * 1.45,       # 38mm 调倍率环
	}


## 倍镜筒体：空心镜筒 + 喇叭口物镜 + 滚花调焦环 + 目镜眼罩 + 高低/风偏塔。
## spin = 整支镜绕自身轴的旋转角：翻出去时镜体跟着铰链转，塔的位置要跟着转位。
static func _scope_body(b: WeaponModel.Batch, root: Node3D, center: Vector3, r: float,
		dims: Dictionary, spin: float) -> void:
	var tube_r: float = dims["tube_r"]
	var length: float = dims["length"]
	var bell_r: float = dims["bell_r"]
	var eye_r: float = dims["eye_r"]
	var rim: float = dims["rim"]
	var ring_w: float = dims["ring_w"]
	var hz: float = length * 0.5
	var eye_out: float = eye_r + rim          # 目镜外缘半径
	var eye_flare: float = maxf(0.002, eye_out - tube_r)   # 筒身 → 目镜的 45° 扩口长度

	# 面数预算：现成的全息镜自己就占 ~960 面，翻盖镜这一支只剩 500 面左右。
	# 所以这里只留"从外面看得见"的东西：筒内衬、遮光片、锥体内衬这些平时
	# 根本看不到的内部件全部省掉（材质是双面渲染，内壁不会消失）。
	const SEG := 12
	# 目镜这一圈开镜时正对眼睛，占的像素最多，分段给到 16；其余部位 12 段足够。
	const SEG_EYE := 16

	# 镜筒本体：空心管，两端不封
	b.cylinder(center, tube_r, length, "steel", Vector3(90.0, 0.0, 0.0), SEG, false, false)

	# 物镜喇叭口：45° 扩到 bell_r（扩多少就长多少，正好 45°）
	var flare: float = maxf(0.002, bell_r - tube_r)
	# 喇叭口往前扩：-Z 端是 bell_r，往后收到 tube_r，扩口长度 = 半径差，正好 45°
	_cone(b, center + Vector3(0.0, 0.0, -hz + flare * 0.5), bell_r, tube_r, flare, "steel", SEG)
	# 物镜端金属圈：用一段套筒代替圆环（观感一样，三角面省 140 个）
	b.cylinder(center + Vector3(0.0, 0.0, -hz + 0.0022), bell_r, 0.0044, "steel",
			Vector3(90.0, 0.0, 0.0), SEG, false, false)
	# 物镜端面：一圈实心金属环 + 玻璃后面一片深色挡片。
	# 挡片不能省：没有它，从枪口方向能一眼看穿整根镜筒（中间只有一片半透明的玻璃）。
	_annulus(b, center + Vector3(0.0, 0.0, -hz), bell_r - 0.0040, bell_r, "steel", SEG, -1.0)
	b.cylinder(center + Vector3(0.0, 0.0, -hz + 0.0026), bell_r - 0.0040, 0.002,
			"port", Vector3(90.0, 0.0, 0.0), 6, true, true)
	WeaponModel._round_glass(root, center + Vector3(0.0, 0.0, -hz + 0.0006),
			bell_r - 0.0040, "scope_glass")

	# 目镜段：筒身向后 45° 扩成目镜，再套目镜筒和橡胶眼罩。
	# 眼睛正对时看得到的只有这一圈，所以边框必须够厚、端面必须是实心环。
	_cone(b, center + Vector3(0.0, 0.0, hz - 0.004 - eye_flare * 0.5),
			tube_r, eye_out, eye_flare, "steel", SEG_EYE)
	b.cylinder(center + Vector3(0.0, 0.0, hz + 0.001), eye_out, 0.012, "steel",
			Vector3(90.0, 0.0, 0.0), SEG_EYE, false, false)
	b.cylinder(center + Vector3(0.0, 0.0, hz + 0.005), eye_out + 0.0028, 0.008, "rubber",
			Vector3(90.0, 0.0, 0.0), SEG_EYE, false, false)
	_annulus(b, center + Vector3(0.0, 0.0, hz + 0.009), eye_r - 0.0006,
			eye_out + 0.0028, "rubber", SEG_EYE, 1.0)

	# 滚花调焦环：套在筒身上的一圈 + 6 条棱。位置贴着目镜扩口的前沿，
	# 再往后就会悬在目镜外面（那圈棱会像碎片一样飘在目镜四周）。
	var ring_z: float = hz - 0.004 - eye_flare - ring_w * 0.5 - 0.003
	b.cylinder(center + Vector3(0.0, 0.0, ring_z), tube_r + 0.0018, ring_w, "steel",
			Vector3(90.0, 0.0, 0.0), SEG, false, false)
	for i in 4:
		var ang: float = TAU * float(i) / 4.0
		b.box(center + Vector3(cos(ang), sin(ang), 0.0) * (tube_r + 0.0020)
				+ Vector3(0.0, 0.0, ring_z),
				Vector3(0.0030, 0.0030, ring_w * 0.78), "steel",
				Vector3(0.0, 0.0, rad_to_deg(ang)), 0.0)

	# 调节塔：顶部高低塔 + 侧面风偏塔（跟着 spin 转位）
	var t_z: float = minf(length * 0.22, ring_z - ring_w * 0.5 - r * 0.30)
	var top_off: Vector3 = _rot2(Vector3(0.0, tube_r + 0.004, 0.0), spin)
	b.cylinder(center + top_off + Vector3(0.0, 0.0, t_z), r * 0.30, r * 0.26,
			"steel", Vector3.ZERO, 8)
	var side_off: Vector3 = _rot2(Vector3(tube_r + 0.003, 0.0, 0.0), spin)
	b.cylinder(center + side_off + Vector3(0.0, 0.0, t_z), r * 0.26, r * 0.22,
			"steel", Vector3(0.0, 0.0, 90.0), 8)


## 目镜镜片（倍镜画中画）。只有当前档挂在枪模根节点下，控制器才认得到 ScopeView。
static func _scope_view(root: Node3D, center: Vector3, dims: Dictionary) -> void:
	# 镜片半径取目镜内壁半径（不是 0.92 倍）：圆和筒壁之间不留缝，
	# 否则从那圈缝里能直接看穿镜筒，看着像目镜边框是透明的。
	WeaponModel._add_scope_window(root,
			center + Vector3(0.0, 0.0, float(dims["length"]) * 0.5 + 0.007),
			float(dims["eye_r"]), true)


## 不是当前档的倍镜：目镜里塞一片深色挡片 + 一片蓝膜玻璃。
## 不建 ScopeView —— 那会多一整套 SubViewport + 第二台相机，
## 而且没在用的镜筒本来就不该透光（透光的话从目镜能直接看到物镜那片蓝玻璃）。
static func _scope_blind(b: WeaponModel.Batch, root: Node3D, center: Vector3, dims: Dictionary) -> void:
	var eye_z: float = float(dims["length"]) * 0.5
	b.cylinder(center + Vector3(0.0, 0.0, eye_z + 0.0045),
			float(dims["eye_r"]) - 0.0008, 0.002, "port",
			Vector3(90.0, 0.0, 0.0), 8, true, true)
	WeaponModel._round_glass(root, center + Vector3(0.0, 0.0, eye_z + 0.0070),
			float(dims["eye_r"]) - 0.0012, "scope_glass")


## 方形全息镜（翻转镜的 1× 档）：外框 26×22×6mm，内窗 16×12mm，窗面朝 +Z（眼睛一侧）。
static func _build_holo(b: WeaponModel.Batch, root: Node3D, _def: WeaponDef, c: Vector3, r: float) -> void:
	# 比例按真品全息（外框 26×22、内窗 16×12）放大到能在开镜距离读得出准星：
	# 开镜时相机离窗 37cm，16mm 的窗在 900p 上只有 33px，准星比窗还大。
	var hw: float = r * 1.10      # 外框半宽 → 53mm
	var hh: float = r * 0.90      # 外框半高 → 43mm
	var iw: float = r * 0.72      # 内窗半宽 → 35mm
	var ih: float = r * 0.54      # 内窗半高 → 26mm
	var thick: float = r * 0.42   # 10mm 厚
	# 外壳：外框四角切角，内窗同样切角，中间中空
	_chamfer_frame(b, c, hw, hh, iw, ih, thick, r * 0.22, r * 0.11, "steel")
	# 窗面：内嵌一片全息玻璃（材质已调好透明度，这里不再动 alpha）
	WeaponModel._glass(root, c + Vector3(0.0, 0.0, thick * 0.5 - 0.0012),
			iw * 2.0 - 0.0016, ih * 2.0 - 0.0016, "holo_glass")
	# 底部皮卡汀尼卡爪（宽 20mm、高 5mm）
	var lug_w: float = r * 0.833
	var lug_h: float = r * 0.208
	var lug_len: float = thick * 5.0
	b.box(c + Vector3(0.0, -hh - lug_h * 0.5, 0.0), Vector3(lug_w, lug_h, lug_len),
			"steel", Vector3.ZERO, 0.0008)
	for i in 4:
		var tz: float = -lug_len * 0.5 + lug_len * (float(i) + 0.5) / 4.0
		b.box(c + Vector3(0.0, -hh - lug_h - 0.0009, tz),
				Vector3(lug_w * 0.92, 0.0018, lug_len * 0.13), "steel", Vector3.ZERO, 0.0)
	# 导轨夹座：卡爪底一路落到机匣上沿，中间不能悬空
	var mount_top: float = c.y - hh - lug_h
	if mount_top > RAIL_Y:
		b.box(Vector3(c.x, (mount_top + RAIL_Y) * 0.5, c.z),
				Vector3(lug_w * 0.92, mount_top - RAIL_Y, lug_len * 0.8),
				"steel", Vector3.ZERO, 0.0012)
	# 左侧快拆扳手
	b.box(c + Vector3(-hw - r * 0.25, -hh - r * 0.17, 0.004),
			Vector3(r * 0.33, r * 0.22, lug_len * 0.7), "steel", Vector3(0.0, -16.0, 0.0), 0.0008)


## 筒状红点：镜筒外径 30mm、长 70mm，三段筒身 + 橡胶眼罩 + 高低/风偏旋钮。
static func _build_tube_dot(b: WeaponModel.Batch, root: Node3D, _def: WeaponDef, c: Vector3, r: float) -> void:
	var tube_r: float = r * 0.577   # 15mm → 外径 30mm
	var length: float = r * 2.692   # 70mm
	var hz: float = length * 0.5
	# 中段筒身：空心，正对眼能看穿（红点就是要透过筒看目标，所以不加遮光片）
	b.cylinder(c, tube_r, length * 0.72, "steel", Vector3(90.0, 0.0, 0.0), 14, false, false)
	# 内衬：筒内壁贴一层吸光深色，不然内壁被太阳照亮，看着像透明玻璃管
	b.cylinder(c, tube_r - 0.0014, length * 0.70, "port", Vector3(90.0, 0.0, 0.0),
			14, false, false)
	# 前段物镜筒（粗一圈）+ 段间收口环
	b.cylinder(c + Vector3(0.0, 0.0, -hz + length * 0.18), tube_r + 0.0016, length * 0.30,
			"steel", Vector3(90.0, 0.0, 0.0), 14, false, false)
	b.cylinder(c + Vector3(0.0, 0.0, -hz + length * 0.40), tube_r + 0.0022, 0.0032,
			"steel", Vector3(90.0, 0.0, 0.0), 14, false, false)
	# 后段目镜筒 + 橡胶眼罩
	b.cylinder(c + Vector3(0.0, 0.0, hz - length * 0.16), tube_r + 0.0012, length * 0.26,
			"steel", Vector3(90.0, 0.0, 0.0), 14, false, false)
	b.cylinder(c + Vector3(0.0, 0.0, hz - 0.002), tube_r + 0.0060, 0.008, "rubber",
			Vector3(90.0, 0.0, 0.0), 14, false, false)
	# 目镜端面：一圈实心橡胶环。筒口正对眼睛时只看得到这一圈，
	# 没有端面的话整只红点筒读成"一根没有厚度的细圈"。
	_annulus(b, c + Vector3(0.0, 0.0, hz + 0.002), tube_r - 0.0014, tube_r + 0.0060,
			"rubber", 14, 1.0)
	# 前口金属端环
	b.cylinder(c + Vector3(0.0, 0.0, -hz + 0.0016), tube_r + 0.0038, 0.0042,
			"steel", Vector3(90.0, 0.0, 0.0), 14, false, false)
	# 顶部高低旋钮 + 右侧风偏旋钮 + 电池盖
	b.cylinder(c + Vector3(0.0, tube_r + 0.0035, length * 0.08), r * 0.30, r * 0.26,
			"steel", Vector3.ZERO, 10)
	b.cylinder(c + Vector3(0.0, tube_r + 0.0062, length * 0.08), r * 0.34, r * 0.08,
			"steel", Vector3.ZERO, 10)
	b.cylinder(c + Vector3(0.0, tube_r + 0.0078, length * 0.08), r * 0.16, r * 0.05,
			"port", Vector3.ZERO, 8)
	b.cylinder(c + Vector3(tube_r + 0.003, -0.001, length * 0.02), r * 0.26, r * 0.22,
			"steel", Vector3(0.0, 0.0, 90.0), 10)
	b.cylinder(c + Vector3(tube_r + 0.0058, -0.001, length * 0.02), r * 0.16, r * 0.06,
			"port", Vector3(0.0, 0.0, 90.0), 8)
	b.box(c + Vector3(tube_r + 0.0012, -0.004, length * 0.26),
			Vector3(r * 0.22, r * 0.22, r * 0.34), "steel", Vector3.ZERO, 0.0006)
	# 圆形镜片：正对眼是一整片通透的膜
	WeaponModel._round_glass(root, c, tube_r * 0.90, "tube_glass")


## 铰链座（固定在枪上的那一半）：导轨底座 + 立柱 + 转轴。
static func _build_hinge_base(b: WeaponModel.Batch, h_pos: Vector3, r: float) -> void:
	# 转轴：6mm 粗、35mm 长，沿 Z
	b.cylinder(h_pos, PIN_R, PIN_LEN, "steel", Vector3(90.0, 0.0, 0.0), 8)
	# 立柱：从底座顶到转轴
	var post_top: float = h_pos.y - PIN_R
	var post_bottom: float = RAIL_Y + 0.020
	if post_top > post_bottom:
		b.box(Vector3(h_pos.x, (post_top + post_bottom) * 0.5, h_pos.z),
				Vector3(r * 0.42, post_top - post_bottom, r * 0.50),
				"steel", Vector3.ZERO, 0.0)
	# 导轨底座 + 左侧快拆螺母
	b.box(Vector3(h_pos.x, RAIL_Y + 0.011, h_pos.z),
			Vector3(r * 1.08, 0.022, r * 1.25), "steel", Vector3.ZERO, 0.0012)
	b.cylinder(Vector3(h_pos.x - r * 0.62, RAIL_Y + 0.011, h_pos.z + r * 0.20),
			r * 0.29, r * 0.42, "steel", Vector3(0.0, 0.0, 90.0), 8)


## 折叠臂：从铰链转轴连到倍镜筒侧壁。
## 镜体在光轴上时臂收在镜下方；翻出去时臂跟着镜体一起绕转轴转，两种状态都不脱开。
static func _build_hinge_arm(b: WeaponModel.Batch, h_pos: Vector3, scope_center: Vector3,
		spin: float, r: float, tube_r: float) -> void:
	# 臂在镜体本地系里的落点：筒身右下 45°，往里埋一点，避免和筒壁之间露出缝。
	# 臂整体往前错开 12mm（转轴有 35mm 长，错开后臂是一块立在前面的钢板，
	# 不会和后面的立柱连成一根柱）；两个状态用同一个 z 偏移，臂长才不会变。
	var z_off := -0.012
	var a_local := Vector3(tube_r * 0.707 * 0.82, -tube_r * 0.707 * 0.82, z_off)
	var attach: Vector3 = scope_center + _rot2(a_local, spin)
	# 轴端落在转轴轴心上（不做额外偏移，否则臂长在两个状态会有 2mm 差）
	var pin_end: Vector3 = h_pos + Vector3(0.0, 0.0, z_off)
	_bar(b, pin_end, attach, r * 0.30, r * 0.55, "steel")
	# 转轴处的铰链套筒：一眼就能看出这里是转轴，不是普通立柱
	b.cylinder(h_pos + Vector3(0.0, 0.0, z_off), r * 0.32, r * 0.55, "steel",
			Vector3(90.0, 0.0, 0.0), 8, false, false)


## 叠装支架：一条压在导轨上的长底座，下方倍镜坐在夹座 + 抬高座上，
## 上方红点由两根立柱托在鞍座上。高度全部从两支镜的光轴反推，
## DATA 里 sight_height / sight_dy 怎么改，支架都跟着长，不会悬空也不会插进镜筒。
static func _build_stack_mount(b: WeaponModel.Batch, top_c: Vector3, bot_c: Vector3,
		r: float, scope_r: float) -> void:
	var dot_r: float = r * 0.577   # 红点筒半径
	# 导轨座：前后盖住两支镜的落点（两支镜 dz 不同，底座必须两处都托住）
	var z0: float = minf(top_c.z, bot_c.z) - r * 0.62
	var z1: float = maxf(top_c.z, bot_c.z) + r * 0.62
	b.box(Vector3(0.0, RAIL_Y + 0.011, (z0 + z1) * 0.5),
			Vector3(r * 1.08, 0.022, z1 - z0), "steel", Vector3.ZERO, 0.0012)
	# 下方倍镜的夹座 + 快拆螺母
	b.box(Vector3(0.0, RAIL_Y + 0.010, bot_c.z), Vector3(r * 1.08, 0.020, r * 1.30),
			"steel", Vector3.ZERO, 0.0012)
	b.cylinder(Vector3(-r * 0.62, RAIL_Y + 0.010, bot_c.z + r * 0.30), r * 0.29, r * 0.42,
			"steel", Vector3(0.0, 0.0, 90.0), 10)
	# 抬高座：从夹座顶一路托到倍镜筒底。光轴抬得越高这块越长。
	var riser_top: float = bot_c.y - scope_r + 0.0015
	var riser_bottom: float = RAIL_Y + 0.018
	if riser_top > riser_bottom + 0.001:
		b.box(Vector3(0.0, (riser_top + riser_bottom) * 0.5, bot_c.z),
				Vector3(r * 0.86, riser_top - riser_bottom, r * 1.10),
				"steel", Vector3.ZERO, 0.0012)
	# 两根立柱：底座顶 → 红点鞍座。立柱走在倍镜筒身两侧（往里会插进镜筒）。
	var post_top: float = top_c.y - dot_r - 0.012
	var post_bottom: float = RAIL_Y + 0.020
	if post_top > post_bottom:
		for sx in [-1.0, 1.0]:
			b.box(Vector3(float(sx) * r * 1.0, (post_top + post_bottom) * 0.5, top_c.z),
					Vector3(r * 0.31, post_top - post_bottom, r * 0.31),
					"steel", Vector3.ZERO, 0.0)
	# 红点鞍座
	b.box(Vector3(0.0, top_c.y - dot_r - 0.006, top_c.z),
			Vector3(r * 1.85, 0.012, r * 1.30), "steel", Vector3.ZERO, 0.0010)


## 两点之间的钢条：沿连线摆一根方料（绕 Z 转）。
static func _bar(b: WeaponModel.Batch, p0: Vector3, p1: Vector3, thick: float,
		width: float, mat: String) -> void:
	var d: Vector3 = p1 - p0
	var length: float = d.length()
	if length < 0.001:
		return
	var ang: float = rad_to_deg(atan2(d.y, d.x))
	b.box((p0 + p1) * 0.5, Vector3(length, thick, width), mat, Vector3(0.0, 0.0, ang), 0.0)


## 沿 Z 的空心截锥（喇叭口）：r0 在 -len/2，r1 在 +len/2，两端不封。
static func _cone(b: WeaponModel.Batch, center: Vector3, r0: float, r1: float,
		length: float, mat: String, seg: int) -> void:
	var hz: float = length * 0.5
	var slope: float = clampf((r1 - r0) / maxf(length, 0.0001), -1.0, 1.0)
	for i in seg:
		var a0: float = TAU * float(i) / float(seg)
		var a1: float = TAU * float(i + 1) / float(seg)
		var c0 := Vector3(cos(a0), sin(a0), 0.0)
		var c1 := Vector3(cos(a1), sin(a1), 0.0)
		var p0: Vector3 = center + Vector3(c0.x * r0, c0.y * r0, -hz)
		var p1: Vector3 = center + Vector3(c1.x * r1, c1.y * r1, -hz)
		var p2: Vector3 = center + Vector3(c1.x * r1, c1.y * r1, hz)
		var p3: Vector3 = center + Vector3(c0.x * r0, c0.y * r0, hz)
		var n0: Vector3 = (c0 + Vector3(0.0, 0.0, slope)).normalized()
		var n1: Vector3 = (c1 + Vector3(0.0, 0.0, slope)).normalized()
		b.triangle(mat, p0, p1, p2, n0, n1, n1, Transform3D.IDENTITY)
		b.triangle(mat, p0, p2, p3, n0, n1, n0, Transform3D.IDENTITY)


## 平面圆环（垂直于 Z 的端面）：r_in → r_out 一圈，朝 facing_z 那一侧。
## 筒口正对眼睛时只看得到端面，没有它筒壁就是一张没有厚度的纸。
static func _annulus(b: WeaponModel.Batch, center: Vector3, r_in: float, r_out: float,
		mat: String, seg: int, facing_z: float) -> void:
	var n := Vector3(0.0, 0.0, 1.0 if facing_z >= 0.0 else -1.0)
	for i in seg:
		var a0: float = TAU * float(i) / float(seg)
		var a1: float = TAU * float(i + 1) / float(seg)
		var c0 := Vector3(cos(a0), sin(a0), 0.0)
		var c1 := Vector3(cos(a1), sin(a1), 0.0)
		b.quad(mat, center + c0 * r_in, center + c1 * r_in,
				center + c1 * r_out, center + c0 * r_out, n, Transform3D.IDENTITY)


## 方形边框：外轮廓与内窗都是四角切角的八边形，中间中空，沿 Z 有厚度。
static func _chamfer_frame(b: WeaponModel.Batch, center: Vector3, hw: float, hh: float,
		iw: float, ih: float, thick: float, co: float, ci: float, mat: String) -> void:
	var outer: Array[Vector2] = _chamfer_rect(hw, hh, co)
	var inner: Array[Vector2] = _chamfer_rect(iw, ih, ci)
	var hz: float = thick * 0.5
	for i in outer.size():
		var j: int = (i + 1) % outer.size()
		var o0: Vector2 = outer[i]
		var o1: Vector2 = outer[j]
		var i0: Vector2 = inner[i]
		var i1: Vector2 = inner[j]
		var eo: Vector2 = (o1 - o0).normalized()
		var ei: Vector2 = (i1 - i0).normalized()
		var no := Vector3(eo.y, -eo.x, 0.0)     # 外壁法线（轮廓逆时针 → 指向外侧）
		var ni := Vector3(-ei.y, ei.x, 0.0)     # 内壁法线（指向窗口中心）
		var o0w: Vector3 = center + Vector3(o0.x, o0.y, 0.0)
		var o1w: Vector3 = center + Vector3(o1.x, o1.y, 0.0)
		var i0w: Vector3 = center + Vector3(i0.x, i0.y, 0.0)
		var i1w: Vector3 = center + Vector3(i1.x, i1.y, 0.0)
		var zb := Vector3(0.0, 0.0, hz)
		b.quad(mat, o0w - zb, o1w - zb, o1w + zb, o0w + zb, no, Transform3D.IDENTITY)
		b.quad(mat, i1w - zb, i0w - zb, i0w + zb, i1w + zb, ni, Transform3D.IDENTITY)
		b.quad(mat, o1w - zb, o0w - zb, i0w - zb, i1w - zb, Vector3(0.0, 0.0, -1.0),
				Transform3D.IDENTITY)
		b.quad(mat, o0w + zb, o1w + zb, i1w + zb, i0w + zb, Vector3(0.0, 0.0, 1.0),
				Transform3D.IDENTITY)


## 切角矩形轮廓（逆时针），四个角各切掉 co。
static func _chamfer_rect(hw: float, hh: float, co: float) -> Array[Vector2]:
	var c: float = clampf(co, 0.0, minf(hw, hh) * 0.9)
	var out: Array[Vector2] = []
	out.append(Vector2(-hw + c, -hh))
	out.append(Vector2(hw - c, -hh))
	out.append(Vector2(hw, -hh + c))
	out.append(Vector2(hw, hh - c))
	out.append(Vector2(hw - c, hh))
	out.append(Vector2(-hw + c, hh))
	out.append(Vector2(-hw, hh - c))
	out.append(Vector2(-hw, -hh + c))
	return out


## 绕 Z 轴旋转一个向量（镜体翻出时用）。
static func _rot2(v: Vector3, ang: float) -> Vector3:
	var c: float = cos(ang)
	var s: float = sin(ang)
	return Vector3(v.x * c - v.y * s, v.x * s + v.y * c, v.z)
