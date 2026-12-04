class_name TargetDummy
extends CharacterBody3D

## 测试靶子：不会移动、不会还手，命中时在头顶显示部位和伤害数值。
## 血量归零后自动重置，方便连续测试武器和护甲。

const PART_NAMES := {
	"head": "头",
	"torso": "躯干",
	"legs": "腿",
	"arms": "臂",
}

var health := 500.0
var loadout := Loadout.new()

var _label: Label3D
var _label_timer := 0.0


func _ready() -> void:
	collision_layer = 4
	collision_mask = 1
	add_to_group("enemies")
	add_to_group("target_dummies")

	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.4
	capsule.height = 1.8
	shape.shape = capsule
	shape.position = Vector3(0, 0.9, 0)
	add_child(shape)

	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.62, 0.46, 0.2)
	mat.roughness = 0.8
	_part(Vector3(0, 1.15, 0), Vector3(0.42, 0.6, 0.24), mat)
	_part(Vector3(0, 1.56, 0), Vector3(0.19, 0.21, 0.19), mat)
	_part(Vector3(-0.13, 0.4, 0), Vector3(0.16, 0.8, 0.18), mat)
	_part(Vector3(0.13, 0.4, 0), Vector3(0.16, 0.8, 0.18), mat)

	_label = Label3D.new()
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.font_size = 64
	_label.outline_size = 12
	_label.position = Vector3(0, 2.1, 0)
	_label.text = ""
	add_child(_label)


func _part(pos: Vector3, size: Vector3, mat: Material) -> void:
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.material_override = mat
	mesh.position = pos
	add_child(mesh)


func _process(delta: float) -> void:
	if _label_timer > 0.0:
		_label_timer -= delta
		if _label_timer <= 0.0:
			_label.text = ""


func get_loadout() -> Loadout:
	return loadout


## 第三个参数是命中方向：玩家 / 敌人 / 联机替身的 take_hit 都有它，
## 靶子这边也必须收下，否则 AI 对空还击或支援武器打到靶子时会抛
## "Invalid call to function 'take_hit' ... Expected 2 argument(s)"。
func take_hit(amount: float, part: String, _dir: Vector3 = Vector3.ZERO) -> void:
	health -= amount
	var part_name: String = PART_NAMES.get(part, part)
	_label.text = "%s  -%d" % [part_name, int(round(amount))]
	_label.modulate = Color(1.0, 0.25, 0.2) if part == "head" else Color(1.0, 1.0, 0.6)
	_label_timer = 1.2
	if health <= 0.0:
		health = 500.0
		_label.text = "重置"


func take_damage(amount: float) -> void:
	take_hit(amount, "torso")


func is_dead() -> bool:
	return false
