extends DroppedItem

## 剧情物品的实体：一只超小手提箱，靠近按 F 拾取。
## 外形不沿用纸箱，玩家隔着房间也能一眼认出「这箱子和补给不是一个东西」。

const StoryItemsScript := preload("res://scripts/game/story_items.gd")

const BODY_SIZE := Vector3(0.30, 0.10, 0.22)


func _build() -> void:
	if _built:
		return
	_built = true

	collision_layer = 1
	collision_mask = 0
	add_to_group("dropped_item")

	# 箱体：哑光黑皮革，比补给纸箱暗得多。
	var shell := StandardMaterial3D.new()
	shell.albedo_color = Color(0.045, 0.047, 0.055)
	shell.metallic = 0.35
	shell.roughness = 0.62

	var body := MeshInstance3D.new()
	var body_mesh := BoxMesh.new()
	body_mesh.size = BODY_SIZE
	body.mesh = body_mesh
	body.material_override = shell
	body.position = Vector3(0, BODY_SIZE.y * 0.5, 0)
	add_child(body)

	# 金属包边：上下各一道细条，让黑箱子在暗处仍有轮廓。
	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color(0.32, 0.30, 0.27)
	trim_mat.metallic = 0.85
	trim_mat.roughness = 0.34
	for y in [0.012, BODY_SIZE.y - 0.012]:
		var trim := MeshInstance3D.new()
		var trim_mesh := BoxMesh.new()
		trim_mesh.size = Vector3(BODY_SIZE.x + 0.012, 0.012, BODY_SIZE.z + 0.012)
		trim.mesh = trim_mesh
		trim.material_override = trim_mat
		trim.position = Vector3(0, y, 0)
		add_child(trim)

	# 提手：横跨箱体中间的一根细梁加两侧立柱。
	for x in [-0.06, 0.06]:
		var post := MeshInstance3D.new()
		var post_mesh := BoxMesh.new()
		post_mesh.size = Vector3(0.012, 0.04, 0.012)
		post.mesh = post_mesh
		post.material_override = trim_mat
		post.position = Vector3(x, BODY_SIZE.y + 0.02, 0)
		add_child(post)
	var handle := MeshInstance3D.new()
	var handle_mesh := BoxMesh.new()
	handle_mesh.size = Vector3(0.14, 0.014, 0.014)
	handle.mesh = handle_mesh
	handle.material_override = trim_mat
	handle.position = Vector3(0, BODY_SIZE.y + 0.04, 0)
	add_child(handle)

	# 两个锁扣：正面一排，拾取物的小特征。
	for x in [-0.07, 0.07]:
		var latch := MeshInstance3D.new()
		var latch_mesh := BoxMesh.new()
		latch_mesh.size = Vector3(0.03, 0.022, 0.008)
		latch.mesh = latch_mesh
		latch.material_override = trim_mat
		latch.position = Vector3(x, BODY_SIZE.y * 0.62, BODY_SIZE.z * 0.5 + 0.004)
		add_child(latch)

	var label := Label3D.new()
	# 可阅读的档案在提示里点一句，玩家才知道拾取后要回终端看全文。
	label.text = "F 拾取 · %s" % display_name if not StoryItemsScript.is_readable(String(item_id)) else "F 拾取 · %s（档案）" % display_name
	label.font_size = 30
	label.pixel_size = 0.0032
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.outline_size = 8
	label.modulate = Color(0.98, 0.94, 0.80)
	label.outline_modulate = Color(0, 0, 0, 0.88)
	label.position = Vector3(0, BODY_SIZE.y + 0.30, 0)
	add_child(label)


## 拾取：只记生涯进度，不进背包、不占负重。
func pick_up() -> bool:
	if item_id == "":
		return false
	GameState.career_collect_story(String(item_id))
	_show_pickup_feedback()
	queue_free()
	return true


## 拾取反馈：在玩家头顶浮一行字再淡出，屋子暗、箱子小，不提示容易以为没捡到。
## 场景树里的临时标签，不依赖 HUD 是否存在（自检 / 无头环境也不会崩）。
func _show_pickup_feedback() -> void:
	var player := get_tree().get_first_node_in_group("player")
	if player == null:
		return
	var host := player.get_parent()
	if host == null:
		return
	var tag := Label3D.new()
	# 第二行写这件东西是什么，不然玩家只看到一个名字，不知道它讲了什么。
	var desc := String(StoryItemsScript.by_id(String(item_id)).get("desc", ""))
	if StoryItemsScript.is_readable(String(item_id)):
		desc += "\n全文见终端 ARCHIVE · 剧情档案" if desc != "" else "全文见终端 ARCHIVE · 剧情档案"
	tag.text = "已收取 · %s" % display_name if desc == "" else "已收取 · %s\n%s" % [display_name, desc]
	tag.font_size = 28
	tag.pixel_size = 0.0034
	tag.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	tag.outline_size = 8
	tag.modulate = Color(0.98, 0.94, 0.80)
	tag.outline_modulate = Color(0, 0, 0, 0.88)
	host.add_child(tag)
	tag.global_position = player.global_position + Vector3(0, 1.95, 0)
	var tw := tag.create_tween()
	tw.tween_property(tag, "position", tag.position + Vector3(0, 0.45, 0), 1.2)
	tw.parallel().tween_property(tag, "modulate:a", 0.0, 1.2)
	tw.tween_callback(tag.queue_free)
