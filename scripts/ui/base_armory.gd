extends CanvasLayer

## 基地军火库：直接复用清剿模式那套部署配置台，不再另做一套配装界面。
## open() 时实例化 DeployScreen 并以军火库模式启动：没有任务页、没有部署按钮，
## 关窗即返回基地，配装照常写回 GameState。

signal closed

const DeployScreenScript := preload("res://scripts/ui/deploy_screen.gd")

var _open := false
var _player: Node
var _screen: Node = null


func open(_path := "") -> void:
	if _open:
		return
	_open = true
	visible = true
	var screen: Node = DeployScreenScript.new()
	screen.name = "ArmoryScreen"
	add_child(screen)
	screen.connect("armory_closed", _on_screen_closed)
	_screen = screen
	screen.call("setup_armory", _player)


func is_open() -> bool:
	return _open


func close() -> void:
	if not _open:
		return
	if _screen != null and is_instance_valid(_screen):
		_screen.call("close_armory")
		return
	_on_screen_closed()


func _on_screen_closed() -> void:
	if not _open:
		return
	_open = false
	visible = false
	if _screen != null and is_instance_valid(_screen):
		_screen.queue_free()
		_screen = null
	closed.emit()
