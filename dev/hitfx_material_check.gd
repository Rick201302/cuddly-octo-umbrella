extends Node

## 材质命中自检（无头）：验证弹孔贴图/尺寸按表面材质区分、贴花池复用、
## 碎屑路由不报错、命中音 wood_hit/metal_hit/concrete_hit 已合成、surface_kind_of 判定正确。

var failures := 0


func _check(ok: bool, text: String) -> void:
	print("HITMAT: %s %s" % ["OK" if ok else "失败", text])
	if not ok:
		failures += 1
		push_error("HITMAT: " + text)


func _ready() -> void:
	_test_surface_kind()
	_test_hole_textures()
	_test_pool_reuse()
	_test_sounds()
	print("HITMAT: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _test_surface_kind() -> void:
	var wood := Node3D.new()
	wood.name = "WoodPlank"
	add_child(wood)
	var crate := Node3D.new()
	crate.name = "Crate_A"
	add_child(crate)
	var metal := Node3D.new()
	metal.name = "MetalBarrel"
	add_child(metal)
	var wall := Node3D.new()
	wall.name = "Wall_01"
	add_child(wall)
	var dummy := Node3D.new()
	dummy.name = "Dummy"
	add_child(dummy)
	dummy.add_to_group("target_dummies")
	var target := Node3D.new()
	target.name = "Target"
	add_child(target)
	target.add_to_group("training_targets")
	var glass := BreakableGlass.new()
	add_child(glass)
	_check(HitFx.surface_kind_of(wood) == "wood", "节点名 WoodPlank → wood")
	_check(HitFx.surface_kind_of(crate) == "wood", "节点名 Crate_A → wood")
	_check(HitFx.surface_kind_of(metal) == "metal", "节点名 MetalBarrel → metal")
	_check(HitFx.surface_kind_of(wall) == "concrete", "节点名 Wall_01 → concrete")
	_check(HitFx.surface_kind_of(dummy) == "wood", "target_dummies → wood")
	_check(HitFx.surface_kind_of(target) == "metal", "training_targets → metal")
	_check(HitFx.surface_kind_of(glass) == "glass", "BreakableGlass → glass")
	_check(HitFx.surface_kind_of(null) == "concrete", "null → concrete")


func _shot(kind: String) -> Decal:
	HitFx.bullet_hole(Vector3(0.0, 1.0, -2.0), Vector3(0.0, 0.0, 1.0), kind)
	return HitFx._holes[HitFx._holes.size() - 1] if HitFx._holes.size() > 0 else null


func _test_hole_textures() -> void:
	_check(HitFx.MAX_HOLES == 180, "贴花池上限仍是 180（实际 %d）" % HitFx.MAX_HOLES)
	for kind in ["concrete", "wood", "metal", "glass"]:
		_check(HitFx.HOLE_SIZES.has(kind), "HOLE_SIZES 有 %s" % kind)
		var decal := _shot(kind)
		if decal == null:
			_check(false, "%s 弹孔未创建" % kind)
			continue
		var expect_tex: Texture2D = HitFx._get_texture(kind)
		_check(decal.texture_albedo == expect_tex, "%s 弹孔用了对应材质的贴图" % kind)
		_check(decal.get_parent() == get_tree().current_scene, "%s 弹孔挂在当前场景下" % kind)
		var base_size: Vector3 = HitFx.HOLE_SIZES[kind]
		var ratio: float = decal.size.x / base_size.x
		_check(ratio >= 0.849 and ratio <= 1.151, "%s 弹孔尺寸随机 ±15%% 以内（%.2f）" % [kind, ratio])
		_check(absf(decal.size.y - base_size.y * ratio) < 0.001 and absf(decal.size.z - base_size.z * ratio) < 0.001,
			"%s 弹孔三轴等比缩放" % kind)
	# 缺省调用（旧的两参写法）仍按混凝土处理。
	HitFx.bullet_hole(Vector3(0.0, 1.0, -2.0), Vector3(0.0, 0.0, 1.0))
	var dflt: Decal = HitFx._holes[HitFx._holes.size() - 1]
	_check(dflt.texture_albedo == HitFx._get_texture("concrete"), "两参调用缺省贴混凝土弹孔")
	var unk := _shot("plastic")
	_check(unk != null and unk.texture_albedo == HitFx._get_texture("concrete"), "未知材质回退混凝土")
	# 贴图确实各不相同（尺寸与像素都不一样）。
	var tex_ids := {}
	var sigs := {}
	for kind in ["concrete", "wood", "metal", "glass"]:
		var tex: ImageTexture = HitFx._get_texture(kind)
		tex_ids[tex.get_instance_id()] = kind
		var img: Image = tex.get_image()
		if img != null and not img.is_empty():
			var sig := _image_signature(img)
			sigs[sig] = kind
	_check(tex_ids.size() == 4, "四种材质各有一张独立贴图（%d 张）" % tex_ids.size())
	_check(sigs.size() == 4, "四张弹孔贴图像素统计互不相同（%d 种）" % sigs.size())
	# 木头裂口比混凝土大，金属弹孔比混凝土小。
	_check(float(HitFx.HOLE_SIZES["wood"].x) > float(HitFx.HOLE_SIZES["concrete"].x), "木弹孔比混凝土大")
	_check(float(HitFx.HOLE_SIZES["metal"].x) < float(HitFx.HOLE_SIZES["concrete"].x), "金属弹孔比混凝土小")


## 把整张图压成几个数字（不透明像素数 / 亮像素数 / RGB 加权和），用来证明四张贴图不是同一张。
func _image_signature(img: Image) -> String:
	var opaque := 0
	var bright := 0
	var acc := 0.0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var c := img.get_pixel(x, y)
			if c.a > 0.05:
				opaque += 1
				acc += c.r * 3.0 + c.g * 5.0 + c.b * 7.0
				if c.a > 0.5 and c.r + c.g + c.b > 1.5:
					bright += 1
	return "%d:%d:%.0f" % [opaque, bright, acc]


func _test_pool_reuse() -> void:
	var kinds := ["concrete", "wood", "metal", "glass"]
	HitFx._holes.clear()
	var children_before: int = HitFx.get_child_count()
	for i in 400:
		_shot(kinds[i % kinds.size()])
	_check(HitFx._holes.size() == HitFx.MAX_HOLES, "连续 400 次弹孔后贴花数封顶在 %d" % HitFx.MAX_HOLES)
	_check(HitFx.get_child_count() == children_before, "弹孔/碎屑不新建子节点（%d → %d）" % [children_before, HitFx.get_child_count()])
	var last_decal: Decal = HitFx._holes[(HitFx._cursor - 1 + HitFx.MAX_HOLES) % HitFx.MAX_HOLES]
	_check(is_instance_valid(last_decal), "复用的贴花实例有效")
	# 再打一发木头：占用的那一格（_cursor 回退一格）贴图必须切到木头，不能残留旧材质。
	_shot("wood")
	last_decal = HitFx._holes[(HitFx._cursor - 1 + HitFx.MAX_HOLES) % HitFx.MAX_HOLES]
	_check(last_decal.texture_albedo == HitFx._get_texture("wood"), "复用的贴花材质随新命中切换")
	var all_tex := true
	for d in HitFx._holes:
		if not is_instance_valid(d) or d.texture_albedo == null:
			all_tex = false
	_check(all_tex, "180 个贴花都带贴图")


func _test_sounds() -> void:
	var seen := {}
	for k in ["wood_hit", "metal_hit", "concrete_hit"]:
		_check(Sfx._streams.has(k), "音效表有 %s" % k)
		if not Sfx._streams.has(k):
			continue
		var s: AudioStreamWAV = Sfx._streams[k]
		_check(s != null and s.get_length() > 0.08, "%s 已合成（%.2f 秒）" % [k, s.get_length() if s != null else 0.0])
		_check(s != null and s.data.size() > 4000, "%s 有实际采样数据" % k)
		if s != null:
			seen[s.get_instance_id()] = k
	_check(seen.size() == 3, "三个新命中音是三条独立音色（%d）" % seen.size())
	# 旧的命中音仍在，装甲/头盔继续复用 armor_hit。
	_check(Sfx._streams.has("armor_hit") and Sfx._streams.has("flesh_hit") and Sfx._streams.has("glass_break"),
		"原有 flesh_hit / glass_break / armor_hit 保留")
