extends Node3D

## 只用枪 + 两只手套，检验握点朝向与手套贴合（无躯干遮挡）。

const WorldWeaponScript := preload("res://scripts/weapons/world_weapon.gd")
const FpHandsScript := preload("res://scripts/player/fp_hands.gd")
const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const CharacterMaterialsScript := preload("res://scripts/ai/character_materials.gd")


func _ready() -> void:
	_build_stage()
	var gun: Node3D = WorldWeaponScript.build("ak47", "", 0.9)
	var base := Node3D.new()
	base.position = Vector3(0, 1.2, 0)
	add_child(base)
	base.add_child(gun)
	var rear: Node3D = gun.find_child("GripRear", true, false)
	var front: Node3D = gun.find_child("GripFront", true, false)
	var rt: Transform3D = base.transform * gun.transform * rear.transform
	var ft: Transform3D = base.transform * gun.transform * front.transform
	var rh: Transform3D = FpHandsScript.grip_pose(rt, true, "rifle")
	var lh: Transform3D = FpHandsScript.grip_pose(ft, false, "rifle")
	FpHandsScript._ensure_fp_hand_glb()
	var host = EnemyAgentScript.new()
	add_child(host)
	var g := CharacterMaterialsScript.glove(0.0, true)
	var p := CharacterMaterialsScript.glove_pad(0.0, true)
	var s := CharacterMaterialsScript.glove_strap(0.0, true)
	host._mount_glove(base, rh, true, g, p, s)
	host._mount_glove(base, lh, false, g, p, s)
	host.free()
	for i in 10:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/shots/hand_test.png")
	print("HANDTEST saved")
	get_tree().quit(0)


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.07, 0.07, 0.08)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.6, 0.6, 0.65)
	env.ambient_light_energy = 1.4
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-40.0, 140.0, 0.0)
	key.light_energy = 3.2
	add_child(key)
	var cam := Camera3D.new()
	cam.position = Vector3(0.55, 1.34, 0.62)
	cam.fov = 32.0
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.14, -0.16))
