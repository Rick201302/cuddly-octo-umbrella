class_name DroppedItem
extends StaticBody3D

const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")

## 丢在地上的物品：一只纸箱 + 物品名浮标 + 碰撞体。
##
## 展示、阻挡，并支持玩家按 F 拾取后写回库存。由 InventoryUI 在玩家前方生成。

var item_id := ""
var display_name := ""
var count := 1
## 非空时表示箱子里是一只带子弹的弹夹，拾取后原样放回对应武器。
var mag_data: Dictionary = {}
## 非空时表示箱子里是霰弹枪的枪内备弹，拾取后补回同型号霰弹枪。
var shell_data: Dictionary = {}

var _built := false


## 先调 setup 再挂进场景树；箱子尺寸取决于是不是枪。count 用于弹药/消耗品叠放。
func setup(id: String, name_text: String, amount := 1) -> void:
	item_id = id
	display_name = name_text
	count = maxi(1, amount)
	mag_data = {}
	shell_data = {}
	_build()


## 丢在地上的弹夹：保留弹种、容量与余弹，拾取后接着用。
func setup_mag(data: Dictionary, name_text: String) -> void:
	item_id = "mag"
	display_name = name_text
	count = 1
	mag_data = data.duplicate(true)
	shell_data = {}
	_build()


## 丢在地上的霰弹备弹：拾取后补回同型号霰弹枪的枪内备弹。
func setup_shells(data: Dictionary, name_text: String) -> void:
	item_id = String(data.get("ammo_id", ""))
	display_name = name_text
	count = maxi(1, int(data.get("count", 1)))
	mag_data = {}
	shell_data = data.duplicate(true)
	_build()


## 拾取：枪直接装到随身武器栏，护甲/头盔/面罩/耳机/胸挂直接穿戴，
## 其余物品写回库存。空 id 只可能是占位/损坏数据，不能凭空加物品。
func pick_up() -> bool:
	if item_id == "":
		return false
	var player := get_tree().get_first_node_in_group("player")
	if player == null:
		return false
	# 霰弹备弹走专门路径：只有带着同型号霰弹枪才能补回枪内备弹，否则箱子留在原地。
	if not shell_data.is_empty():
		if player.weapon == null or not player.weapon.add_shells(shell_data):
			return false
		queue_free()
		return true
	# 弹夹走专门路径：先确认玩家带着对应武器，再原样放回弹匣清单。
	if not mag_data.is_empty():
		if player.weapon == null or not player.weapon.add_magazine(mag_data):
			return false
		queue_free()
		return true
	if WeaponDefs.by_id(item_id) != null:
		# 武器栏最多三把；已持有同名枪或栏位满时不能拾取，也不销毁箱子。
		if not player.has_method("pick_up_weapon") or not player.pick_up_weapon(item_id):
			return false
	elif Items.is_helmet(item_id):
		GameState.player_loadout.set_helmet(item_id)
	elif Items.is_mask(item_id):
		GameState.player_loadout.set_mask(item_id)
	elif Items.is_headset(item_id):
		GameState.player_loadout.set_headset(item_id)
	elif Items.is_armor_carrier(item_id):
		var loadout := GameState.player_loadout
		loadout.set_carrier(item_id)
		match item_id:
			"carrier_light":
				loadout.set_plate_material("composite")
				loadout.set_plate_level(3)
			"carrier_assault":
				loadout.set_plate_material("pe")
				loadout.set_plate_level(3)
			"carrier_heavy":
				loadout.set_plate_material("ceramic")
				loadout.set_plate_level(4)
		loadout.plate_durability.clear()
		loadout.fill_plates()
	elif Items.is_rig(item_id):
		if not GameState.gear_available(item_id):
			return false
		GameState.player_loadout.set_rig(item_id)
	elif item_id == "optic_nvg":
		# 死亡竞赛的夜视/热像只认空投，不继承仓库里的设备；一次只能戴一件。
		# 捡夜视会顶掉热成像，反之亦然。
		GameState.dm_nvg_unlocked = true
		GameState.dm_thermal_unlocked = false
		GameState.equipped_device = "nvg_standard"
		GameState.optic_device = "nvg_standard"
	elif item_id == "optic_thermal":
		GameState.dm_thermal_unlocked = true
		GameState.dm_nvg_unlocked = false
		GameState.equipped_device = "thermal"
		GameState.optic_device = "thermal"
	elif GearDefs.is_equipment(item_id):
		# 手持道具每人只带 1 件：捡起来就换成它，原来那件直接让位。
		# 不能在这里调 sync_carried_gear()：那会把已经放出去的部署物也补满，等于白送。
		GameState.equipped_equipment = item_id
		for other_id in GearDefs.equipment_ids():
			var oid := String(other_id)
			if oid != item_id:
				GameState.set_item_count(oid, 0)
		GameState.set_item_count(item_id, 1)
	elif GearDefs.is_deployable(item_id):
		# 部署物按种类有携带上限，捡到超过上限的部分直接不捡（箱子留在原地）。
		var cap := GearDefs.max_per_round(item_id)
		var have := GameState.item_count(item_id)
		if cap <= 0 or have >= cap:
			return false
		# 走 add_loot_item：地上捡到的可能是残破/磕碰件，别一律当完好品发。
		GameState.add_loot_item(item_id, mini(count, cap - have))
		if GameState.equipped_deployable == "":
			GameState.equipped_deployable = item_id
	elif Items.is_attachment(item_id):
		var is_optic := String(Items.attachment(item_id).get("slot", "")) == "optic"
		# 备用瞄具位满了就不让拾取，箱子留在原地；先判再写入，避免重复刷物品。
		if is_optic and not GameState.carried_optics.has(item_id) \
				and GameState.carried_optics.size() >= GameState.CARRIED_OPTIC_LIMIT:
			return false
		if not item_id in GameState.equipped_attachments:
			GameState.equipped_attachments.append(item_id)
		GameState.add_item(item_id, count)
		if is_optic:
			GameState.carry_optic(item_id)
	else:
		GameState.add_loot_item(item_id, count)
	queue_free()
	return true


func _build() -> void:
	if _built:
		return
	_built = true

	collision_layer = 1
	collision_mask = 0
	add_to_group("dropped_item")
	# 枪摆真模型（含瞄具），弹药装成小号长方形盒，其它物品用正方体纸箱。
	# 支援标记弹例外：地上捡到的必须和手里掷出去的是同一个东西，
	# 所以直接用 MarkerModels 的五套模型（见 scripts/items/marker_models.gd）。
	if MarkerModels.is_marker(item_id):
		var marker := MarkerModels.build(item_id)
		marker.name = "MarkerItem"
		add_child(marker)
		_build_marker_extras(marker)
		return

	# 道具 / 部署物也走下面的纸箱：地上这些补给统一是"快递盒 + 名字标签"，
	# 玩家先看名字再决定捡不捡，不必为每件东西维护一套掉落外形。
	var is_gun := WeaponDefs.by_id(item_id) != null
	var is_ammo := not is_gun and Items.is_ammo(item_id)
	var dims := Vector3(0.5, 0.5, 0.5)
	if is_gun:
		dims = Vector3(1.1, 0.3, 0.35)
	elif is_ammo:
		dims = Vector3(0.36, 0.16, 0.24)

	if is_gun:
		# 地上的枪直接摆真模型（连瞄具一起），不再用长条纸箱代替：
		# 捡起来之前就能看清是哪把枪、装了什么镜。侧放后枪管仍朝水平方向。
		var gun_model := WorldWeaponScript.build(item_id,
			GameState.get_attachment(item_id, "optic"), 1.0)
		gun_model.rotation.z = PI * 0.5
		gun_model.position = Vector3(0, 0.095, 0)
		add_child(gun_model)
	else:
		var cardboard := StandardMaterial3D.new()
		cardboard.albedo_color = Color(0.52, 0.38, 0.24)
		cardboard.roughness = 0.92

		var box := MeshInstance3D.new()
		var box_mesh := BoxMesh.new()
		box_mesh.size = dims
		box.mesh = box_mesh
		box.material_override = cardboard
		box.position = Vector3(0, dims.y * 0.5, 0)
		add_child(box)

		# 顶面一条浅色胶带，快递盒的辨识特征。
		var tape := MeshInstance3D.new()
		var tape_mesh := BoxMesh.new()
		var tape_width := 0.08 if is_ammo else 0.12
		tape_mesh.size = Vector3(tape_width, 0.012, dims.z + 0.012)
		tape.mesh = tape_mesh
		var tape_mat := StandardMaterial3D.new()
		tape_mat.albedo_color = Color(0.82, 0.78, 0.64)
		tape_mat.roughness = 0.8
		tape.material_override = tape_mat
		tape.position = Vector3(0, dims.y + 0.006, 0)
		add_child(tape)

	var label := Label3D.new()
	label.text = display_name if count <= 1 else "%s ×%d" % [display_name, count]
	label.font_size = 32
	label.pixel_size = 0.0035
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.outline_size = 8
	label.modulate = Color(0.95, 0.93, 0.85)
	label.outline_modulate = Color(0, 0, 0, 0.85)
	label.position = Vector3(0, dims.y + 0.3, 0)
	add_child(label)

	# 不建碰撞体：地上的物品只靠"组 + 距离"拾取（见 player.gd:_try_pick_up），
	# 不需要物理形状，否则会挡人走路、挡子弹、把手雷弹回来。


## 标记弹的标签与碰撞：模型自带外观，这里只补「能看到名字」和「能捡起来」两件事。
## 名字带上剩余发数，平地上几个标记弹堆在一起时也能分清楚哪个是哪种支援。
func _build_marker_extras(model: Node3D) -> void:
	var label := Label3D.new()
	var title := MarkerModels.label(item_id)
	label.text = title if count <= 1 else "%s ×%d" % [title, count]
	label.font_size = 28
	label.pixel_size = 0.0032
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.outline_size = 8
	label.modulate = Color(0.96, 0.94, 0.86)
	label.outline_modulate = Color(0, 0, 0, 0.85)
	label.position = Vector3(0, 0.26, 0)
	model.add_child(label)

	# 同上：标记弹实体也不带碰撞体，只参与按距离拾取。
